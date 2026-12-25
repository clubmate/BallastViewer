import AppKit
import BallastCore
import ImageIO

/// State of the Picker utility window — a first-pass selection tool
/// for freshly developed scans. Deliberately decoupled from the library: no
/// database, no catalog, no key map, no MIDI. It works straight on the file
/// system: folders inside a chosen root, one photo at a time, Enter moves the
/// file into `_auswahl`, Space rotates (metadata-only, lossless).
@MainActor
@Observable
final class PhotoPickerModel {
    private(set) var rootURL: URL?
    private(set) var folders: [PickerFolder] = []
    var selectedFolderID: PickerFolder.ID? {
        didSet { if selectedFolderID != oldValue { loadSelectedFolder() } }
    }
    private(set) var photos: [URL] = []
    private(set) var index = 0
    private(set) var currentImage: CGImageBox?
    private(set) var currentOrientation = 1
    private(set) var decodeFailed = false
    var errorMessage: String?
    /// Non-blocking inline notice (U16 guard): the chosen folder belongs to
    /// the open library and was refused. Cleared on the next successful load.
    private(set) var blockedMessage: String?
    /// Injected by the app: asks the open library whether it catalogs `url`
    /// (a registered folder or a subfolder of a recursive one). The picker
    /// stays decoupled from the controller — it only sees this predicate.
    var isFolderInOpenLibrary: (URL) -> Bool = { _ in false }

    private static let libraryFolderNotice =
        "This folder is part of the open library — Picker moves files and would break the catalog."

    /// The window whose key events drive the picker (registered by the view),
    /// mirroring the ShortcutMonitor whitelist pattern for the main window.
    weak var window: NSWindow?

    /// The folder list is shown. Lives here (not in the view) so View ▸ Hide
    /// Left Panel can reach it.
    var showFolders = true
    /// Observable mirror of the window's key state, kept by the view: decides
    /// whether View ▸ Hide Left Panel means the picker or the main window.
    var isKeyWindow = false

    private var orientations: [String: Int] = [:]
    private var imageCache: [String: CGImageBox] = [:]
    private var cacheOrder: [String] = []
    private var decodeGeneration = 0
    /// Bumped per root/folder scan so a scan that returns after the user
    /// moved on (new root, other folder) is dropped instead of installed.
    private var scanGeneration = 0
    /// Photo to land on once the selected folder's scan returns (undoPick
    /// across folders).
    private var revealAfterLoad: URL?
    /// Undo stack of picks: (original location, location inside _auswahl).
    private var picks: [(from: URL, to: URL)] = []
    /// `nonisolated(unsafe)`: written once in init, read once in deinit (which
    /// is nonisolated) — never touched concurrently.
    @ObservationIgnored nonisolated(unsafe) private var monitor: Any?
    /// Rotation write-back runs strictly in order (one file, one writer):
    /// independent detached writes for two quick Space presses raced and the
    /// last *finisher* won, so file and memory could disagree.
    private let orientationWrites = TaskQueue()
    /// Orientation not yet written per path; a queued job writes whatever is
    /// latest when it runs, so rapid presses coalesce into one write.
    private var pendingOrientationWrites: [String: Int] = [:]

    var currentPhoto: URL? {
        photos.indices.contains(index) ? photos[index] : nil
    }

    var selectedFolder: PickerFolder? {
        folders.first { $0.id == selectedFolderID }
    }

    var canUndo: Bool { !picks.isEmpty }

    init() {
        monitor = LocalKeyDownMonitor.install { [weak self] event in
            self?.consume(event) ?? false
        }
    }

    deinit {
        if let monitor { NSEvent.removeMonitor(monitor) }
    }

    // MARK: Root & folders

    func chooseRoot() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.prompt = "Choose"
        panel.message = "Choose the folder that contains the photo folders."
        guard panel.runModal() == .OK, let url = panel.url else { return }
        setRoot(url)
    }

    /// Directory scans are disk I/O (a slow or sleeping volume) — off the
    /// MainActor, installed on return unless the root changed meanwhile.
    /// A refused folder leaves the current root (and its undo stack) alone.
    func setRoot(_ url: URL) {
        guard !isFolderInOpenLibrary(url) else {
            blockedMessage = Self.libraryFolderNotice
            return
        }
        picks.removeAll()
        folders = []
        selectedFolderID = nil
        scanGeneration += 1
        blockedMessage = nil
        rootURL = url
        let generation = scanGeneration
        Task {
            // Moves still queued from the previous root land first: choosing
            // the same (or an overlapping) root must not count them twice.
            await self.drainFileOperations()
            let found = await Task.detached(priority: .userInitiated) {
                PhotoPickerScanner.folders(in: url)
            }.value
            guard generation == self.scanGeneration else { return }
            self.folders = found
            self.selectedFolderID = found.first?.id
        }
    }

    private func loadSelectedFolder() {
        imageCache.removeAll()
        cacheOrder.removeAll()
        orientations.removeAll()
        scanGeneration += 1
        photos = []
        index = 0
        // Blank now and bump the decode generation, so a decode still in
        // flight for the previous folder cannot land in the cleared cache.
        showCurrent()
        guard let folder = selectedFolder else {
            revealAfterLoad = nil
            return
        }
        // A root outside the library can still contain registered folders.
        guard !isFolderInOpenLibrary(folder.url) else {
            revealAfterLoad = nil
            blockedMessage = Self.libraryFolderNotice
            return
        }
        blockedMessage = nil
        let generation = scanGeneration
        let folderURL = folder.url
        Task {
            let found = await Task.detached(priority: .userInitiated) {
                PhotoPickerScanner.photos(in: folderURL)
            }.value
            guard generation == self.scanGeneration else { return }
            self.photos = found
            let reveal = self.revealAfterLoad
            self.revealAfterLoad = nil
            self.index = reveal.flatMap { url in found.firstIndex { $0.path == url.path } } ?? 0
            self.showCurrent()
        }
    }

    // MARK: Navigation

    func step(_ delta: Int) {
        guard !photos.isEmpty else { return }
        // Photos are showing, so a notice can only be about a refused root.
        blockedMessage = nil
        let next = min(max(index + delta, 0), photos.count - 1)
        guard next != index else { return }
        index = next
        showCurrent()
    }

    /// ↑ / ↓: the folder above / below the selected one (clamped at the ends).
    func stepFolder(_ delta: Int) {
        guard !folders.isEmpty else { return }
        let current = folders.firstIndex { $0.id == selectedFolderID }
        let next = min(max((current ?? (delta > 0 ? -1 : folders.count)) + delta, 0), folders.count - 1)
        guard next != current else { return }
        selectedFolderID = folders[next].id
    }

    /// Waits until every queued rotation write and move has reached the disk
    /// (quit must not cut off a pick whose move is still queued).
    func drainFileOperations() async {
        await orientationWrites.run {}
    }

    private func showCurrent() {
        decodeGeneration += 1
        let generation = decodeGeneration
        guard let url = currentPhoto else {
            currentImage = nil
            currentOrientation = 1
            decodeFailed = false
            return
        }
        decodeFailed = false
        if let hit = imageCache[url.path] {
            // Orientation rides with the decode (prefetched or shown before),
            // so a cache hit never reads metadata on the main thread.
            currentImage = hit
            currentOrientation = orientations[url.path] ?? 1
        } else {
            Task {
                let decoded = await Self.decode(url)
                guard generation == self.decodeGeneration else { return }
                if let decoded {
                    self.remember(decoded, for: url)
                    self.currentImage = decoded.image
                    self.currentOrientation = self.orientations[url.path] ?? 1
                }
                self.decodeFailed = decoded == nil
            }
        }
        prefetchNeighbours()
    }

    private func prefetchNeighbours() {
        // A prefetch that returns after a folder/root change must not land in
        // the cleared cache (or carry a stale orientation into `orientations`).
        let generation = scanGeneration
        for offset in [1, -1, 2] {
            let i = index + offset
            guard photos.indices.contains(i) else { continue }
            let url = photos[i]
            guard imageCache[url.path] == nil else { continue }
            Task {
                guard let decoded = await Self.decode(url),
                      generation == self.scanGeneration
                else { return }
                self.remember(decoded, for: url)
            }
        }
    }

    private func remember(_ decoded: Decoded, for url: URL) {
        // A rotation pressed while the decode was in flight is newer than the
        // file's value — never overwrite a known orientation.
        if orientations[url.path] == nil { orientations[url.path] = decoded.orientation }
        guard imageCache[url.path] == nil else { return }
        imageCache[url.path] = decoded.image
        cacheOrder.append(url.path)
        while cacheOrder.count > 8 {
            imageCache.removeValue(forKey: cacheOrder.removeFirst())
        }
    }

    private struct Decoded: Sendable {
        var image: CGImageBox
        var orientation: Int
    }

    /// Q5 convention: decoded without the EXIF transform; rotation is applied
    /// by the view layer from the stored orientation, which is read here —
    /// off the MainActor, alongside the pixels.
    nonisolated private static func decode(_ url: URL) async -> Decoded? {
        let sourceOptions = [kCGImageSourceShouldCache: false] as CFDictionary
        guard let source = CGImageSourceCreateWithURL(url as CFURL, sourceOptions),
              let image = CGImageSourceCreateImageAtIndex(
                source, 0, [kCGImageSourceShouldCacheImmediately: true] as CFDictionary
              )
        else { return nil }
        let orientation = MetadataReader.readIfReadable(from: url)?.orientation ?? 1
        return Decoded(image: CGImageBox(image: image), orientation: orientation)
    }

    // MARK: Actions

    /// Space: advance the EXIF cycle in memory (instant), then persist it into
    /// the file's metadata — image bytes untouched.
    func rotate() {
        guard let url = currentPhoto else { return }
        let next = RotationCycle.next(after: currentOrientation)
        currentOrientation = next
        orientations[url.path] = next
        let path = url.path
        pendingOrientationWrites[path] = next
        orientationWrites.enqueue { [weak self] in
            // Latest value at execution time; nil means an earlier queued
            // job already wrote it (presses coalesced).
            guard let self, let latest = self.pendingOrientationWrites.removeValue(forKey: path)
            else { return }
            let outcome: Result<Void, any Error> = await Task.detached {
                Result { try MetadataWriter.writeOrientation(latest, to: url) }
            }.value
            if case .failure(let error) = outcome {
                self.errorMessage = "Could not save rotation for \(url.lastPathComponent): \(error.localizedDescription)"
            }
        }
    }

    /// Enter: move the current file into `_auswahl` next to it and show the
    /// next photo. Memory updates instantly; the move itself runs as a job on
    /// the same serial queue as the rotation writes, so a Space still queued
    /// for this file reaches it BEFORE it moves (a write after the move would
    /// hit a dead path). A failed move puts the photo back where it was.
    func pick() {
        guard let url = currentPhoto, let folder = selectedFolder else { return }
        let target = PhotoPickerScanner.selectionFolder(for: folder.url)
        let destination = target.appendingPathComponent(url.lastPathComponent)
        let removedIndex = index
        picks.append((from: url, to: destination))
        photos.remove(at: index)
        imageCache.removeValue(forKey: url.path)
        adjustCounts(for: folder.id, photos: -1, picked: 1)
        if index >= photos.count { index = max(photos.count - 1, 0) }
        showCurrent()
        orientationWrites.enqueue { [weak self] in
            guard let self else { return }
            let outcome: Result<Void, any Error> = await Task.detached {
                Result {
                    // A folder copied off a CD is read-only: see ReadOnlyOverride.
                    try ReadOnlyOverride.retrying(lifting: [folder.url, target]) {
                        try FileManager.default.createDirectory(
                            at: target, withIntermediateDirectories: true
                        )
                        guard !FileManager.default.fileExists(atPath: destination.path) else {
                            throw PickError.alreadyExists
                        }
                        try FileManager.default.moveItem(at: url, to: destination)
                    }
                }
            }.value
            guard case .failure(let error) = outcome else { return }
            if case PickError.alreadyExists = error {
                self.errorMessage = "\(url.lastPathComponent) already exists in \(PhotoPickerScanner.selectionFolderName)."
            } else {
                self.errorMessage = "Could not move \(url.lastPathComponent): \(error.localizedDescription)"
            }
            self.revertPick(of: url, folderID: folder.id, at: removedIndex)
        }
    }

    private enum PickError: Error { case alreadyExists }

    /// Undoes the optimistic memory update of a pick whose move failed.
    private func revertPick(of url: URL, folderID: PickerFolder.ID, at removedIndex: Int) {
        if let i = picks.lastIndex(where: { $0.from.path == url.path }) { picks.remove(at: i) }
        adjustCounts(for: folderID, photos: 1, picked: -1)
        if selectedFolder?.id == folderID, !photos.contains(where: { $0.path == url.path }) {
            let at = min(removedIndex, photos.count)
            photos.insert(url, at: at)
            index = at
            showCurrent()
        }
    }

    /// Backspace: move the most recently picked file back and show it again.
    /// Queued behind any pending pick move / rotation write for ordering.
    func undoPick() {
        guard let last = picks.popLast() else { return }
        orientationWrites.enqueue { [weak self] in
            guard let self else { return }
            let outcome: Result<Void, any Error> = await Task.detached {
                Result {
                    try ReadOnlyOverride.retrying(lifting: [
                        last.from.deletingLastPathComponent(), last.to.deletingLastPathComponent(),
                    ]) {
                        try FileManager.default.moveItem(at: last.to, to: last.from)
                    }
                }
            }.value
            if case .failure(let error) = outcome {
                self.errorMessage = "Could not move \(last.from.lastPathComponent) back: \(error.localizedDescription)"
                return
            }
            let folderURL = last.from.deletingLastPathComponent()
            self.adjustCounts(for: folderURL.path, photos: 1, picked: -1)
            if self.selectedFolder?.url.path == folderURL.path {
                let insertAt = self.photos.firstIndex {
                    $0.lastPathComponent.localizedStandardCompare(last.from.lastPathComponent)
                        == .orderedDescending
                } ?? self.photos.count
                self.photos.insert(last.from, at: insertAt)
                self.index = insertAt
                self.showCurrent()
            } else if self.folders.contains(where: { $0.id == folderURL.path }) {
                // (Not listed any more = the root changed while the move was
                // queued: the file is back, there is nothing to show.)
                // The folder scan is asynchronous — the model lands on the
                // file once the scan returns.
                self.revealAfterLoad = last.from
                self.selectedFolderID = folderURL.path
            }
        }
    }

    private func adjustCounts(for folderID: PickerFolder.ID, photos: Int, picked: Int) {
        guard let i = folders.firstIndex(where: { $0.id == folderID }) else { return }
        folders[i].photoCount += photos
        folders[i].pickedCount += picked
    }

    // MARK: Keys

    /// Fixed picker shortcuts, only while the picker window is key and no
    /// sheet/text field has focus. Consumed events never reach the main
    /// window's menu key equivalents.
    private func consume(_ event: NSEvent) -> Bool {
        guard let window, event.window === window, window.attachedSheet == nil,
              !(window.firstResponder is NSText)
        else { return false }
        guard event.modifierFlags.intersection([.command, .control, .option]).isEmpty else {
            return false
        }
        switch event.keyCode {
        case 123: step(-1)          // ←
        case 124: step(1)           // →
        case 126: stepFolder(-1)    // ↑
        case 125: stepFolder(1)     // ↓
        case 49: rotate()           // Space
        case 36, 76: pick()         // Return / Enter
        case 51: undoPick()         // Backspace
        default: return false
        }
        return true
    }
}
