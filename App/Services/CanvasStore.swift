import AppKit
import BallastCore
import ImageIO

/// The canvases of the open library (U61), in memory on the MainActor — the
/// authority, per the mutation contract: every change lands here first
/// (instant UI) and is persisted as a small delta through the controller's
/// write pipeline. Loaded once per opened library; nothing here ever touches
/// an image file.
@MainActor @Observable
final class CanvasStore {
    @ObservationIgnored private unowned let controller: LibraryController

    /// In creation order.
    private(set) var canvases: [CanvasRecord] = []
    /// Back to front per canvas.
    private(set) var itemsByCanvas: [String: [CanvasItemRecord]] = [:]
    /// The canvas the window shows and "Add to Canvas" targets — the one
    /// opened last.
    private(set) var currentCanvasId: String?
    /// Bumped to ask the surface to show everything.
    private(set) var fitRequest = 0
    /// Bumped when a photo that sits on a canvas changed (rotation) — the
    /// surface re-reads orientations without observing the whole snapshot.
    private(set) var photosVersion = 0

    /// The canvas window's undo manager (its own stack — the library
    /// window's ⌘Z never undoes a canvas move and vice versa).
    @ObservationIgnored weak var undoManager: UndoManager?
    @ObservationIgnored private var loadedLibraryURL: URL?
    /// Viewports change at scroll rate; they live outside Observation and
    /// reach the record (and the database) debounced.
    @ObservationIgnored private var liveViewports: [String: CanvasViewport] = [:]
    @ObservationIgnored private var viewportSaves: [String: Task<Void, Never>] = [:]

    init(controller: LibraryController) {
        self.controller = controller
        controller.addCatalogObserver { [weak self] event in
            switch event {
            case .catalogReplaced: self?.catalogReplaced()
            case .photosUpdated(let ids): self?.photosUpdated(ids)
            default: break
            }
        }
        catalogReplaced()
    }

    var hasLibrary: Bool { controller.libraryURL != nil }

    var currentCanvas: CanvasRecord? {
        currentCanvasId.flatMap { id in canvases.first { $0.id == id } }
    }

    func items(for canvasId: String) -> [CanvasItemRecord] {
        itemsByCanvas[canvasId] ?? []
    }

    // MARK: Loading

    private func catalogReplaced() {
        let url = controller.libraryURL
        guard url != loadedLibraryURL else {
            // Same library, new snapshot (import, folder removal): photos may
            // be gone — the database dropped their items by FK cascade.
            pruneMissingPhotos()
            return
        }
        loadedLibraryURL = url
        flushViewportSaves(persist: false)
        canvases = []
        itemsByCanvas = [:]
        currentCanvasId = nil
        liveViewports = [:]
        undoManager?.removeAllActions(withTarget: self)
        guard let url, let pool = controller.library?.pool else { return }
        Task { [weak self] in
            let loaded = try? await pool.read { db in
                (try CanvasDAO.fetchCanvases(db), try CanvasDAO.fetchItems(db))
            }
            guard let self, let loaded, self.loadedLibraryURL == url,
                  // Something created before the read returned wins.
                  self.canvases.isEmpty
            else { return }
            self.canvases = loaded.0
            self.itemsByCanvas = Dictionary(grouping: loaded.1, by: \.canvasId)
            self.currentCanvasId = loaded.0.max { $0.lastOpenedAt < $1.lastOpenedAt }?.id
            self.pruneMissingPhotos()
        }
    }

    private func pruneMissingPhotos() {
        for (canvasId, items) in itemsByCanvas {
            let kept = items.filter { controller.photo(withId: $0.photoId) != nil }
            if kept.count != items.count { itemsByCanvas[canvasId] = kept }
        }
    }

    private func photosUpdated(_ ids: [Int64]) {
        let changed = Set(ids)
        let onCanvas = itemsByCanvas.values.contains { items in
            items.contains { changed.contains($0.photoId) }
        }
        if onCanvas { photosVersion += 1 }
    }

    // MARK: Canvases

    @discardableResult
    func createCanvas() -> CanvasRecord? {
        guard hasLibrary else { return nil }
        // "Canvas 3" after "Canvas 1", "Canvas 2" — the first free number.
        let names = Set(canvases.map(\.name))
        var number = canvases.count + 1
        while names.contains("Canvas \(number)") { number += 1 }
        let canvas = CanvasRecord(name: "Canvas \(number)")
        canvases.append(canvas)
        itemsByCanvas[canvas.id] = []
        currentCanvasId = canvas.id
        persist(canvas)
        return canvas
    }

    func select(_ id: String?) {
        guard id != currentCanvasId else { return }
        currentCanvasId = id
        updateCanvas(id) { $0.lastOpenedAt = Date() }
    }

    func rename(_ id: String, to rawName: String) {
        let name = rawName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return }
        updateCanvas(id) { $0.name = name }
    }

    func setBackground(_ background: CanvasRecord.Background, for id: String) {
        updateCanvas(id) { $0.background = background }
    }

    func duplicateCanvas(_ id: String) {
        guard hasLibrary, let source = canvases.first(where: { $0.id == id }) else { return }
        var copy = CanvasRecord(name: "\(source.name) Copy", background: source.background)
        copy.viewport = viewport(for: id)
        let items = items(for: id).map { item in
            CanvasItemRecord(
                canvasId: copy.id, photoId: item.photoId,
                x: item.x, y: item.y, width: item.width, height: item.height, z: item.z
            )
        }
        canvases.append(copy)
        itemsByCanvas[copy.id] = items
        currentCanvasId = copy.id
        let record = copy
        controller.persist { db in
            try CanvasDAO.save(record, in: db)
            try CanvasDAO.save(items, in: db)
        }
    }

    /// Not undoable (the window asks first). The photos are untouched.
    func deleteCanvas(_ id: String) {
        guard hasLibrary, let index = canvases.firstIndex(where: { $0.id == id }) else { return }
        viewportSaves.removeValue(forKey: id)?.cancel()
        liveViewports[id] = nil
        canvases.remove(at: index)
        itemsByCanvas[id] = nil
        if currentCanvasId == id {
            currentCanvasId = canvases.max { $0.lastOpenedAt < $1.lastOpenedAt }?.id
        }
        controller.persist { db in try CanvasDAO.deleteCanvas(id: id, in: db) }
    }

    private func updateCanvas(_ id: String?, _ change: (inout CanvasRecord) -> Void) {
        guard hasLibrary, let id, let index = canvases.firstIndex(where: { $0.id == id }) else { return }
        var record = canvases[index]
        change(&record)
        guard record != canvases[index] else { return }
        canvases[index] = record
        persist(record)
    }

    private func persist(_ canvas: CanvasRecord) {
        var current = canvas
        // Never write a stale viewport over a newer debounced one.
        if let live = liveViewports[canvas.id] { current.viewport = live }
        let record = current
        controller.persist { db in try CanvasDAO.save(record, in: db) }
    }

    // MARK: Items

    /// The one way items change: replaces a canvas's items, persists the
    /// difference, and registers the previous state for undo.
    func setItems(_ newItems: [CanvasItemRecord], for canvasId: String, actionName: String) {
        guard hasLibrary, canvases.contains(where: { $0.id == canvasId }) else { return }
        // An undo may bring back an item whose photo left the library since.
        let valid = newItems
            .filter { controller.photo(withId: $0.photoId) != nil }
            .sorted { ($0.z, $0.id) < ($1.z, $1.id) }
        let old = items(for: canvasId)
        guard valid != old else { return }
        itemsByCanvas[canvasId] = valid

        let oldById = Dictionary(old.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let changed = valid.filter { oldById[$0.id] != $0 }
        let keptIds = Set(valid.map(\.id))
        let removed = old.map(\.id).filter { !keptIds.contains($0) }
        controller.persist { db in
            try CanvasDAO.deleteItems(ids: removed, in: db)
            try CanvasDAO.save(changed, in: db)
        }

        if let undoManager {
            undoManager.registerUndo(withTarget: self) { store in
                MainActor.assumeIsolated {
                    store.setItems(old, for: canvasId, actionName: actionName)
                }
            }
            undoManager.setActionName(actionName)
        }
    }

    /// "Add to Canvas": puts the photo on the current canvas (creating the
    /// first one when there is none), centred in what that canvas shows.
    /// The file's header is read off the main thread for the aspect.
    @discardableResult
    func addPhoto(id photoId: Int64) async -> Bool {
        guard hasLibrary, let path = controller.photo(withId: photoId)?.path else { return false }
        let library = loadedLibraryURL
        let size = await Task.detached(priority: .userInitiated) {
            Self.pixelSize(atPath: path)
        }.value
        // The library may have been closed or the photo removed meanwhile.
        guard loadedLibraryURL == library, let photo = controller.photo(withId: photoId),
              let canvasId = currentCanvasId ?? createCanvas()?.id
        else { return false }
        var aspect = size.map { Double($0.width) / Double($0.height) } ?? 1.5
        if OrientationTransform.forEXIF(photo.orientation).swapsDimensions { aspect = 1 / aspect }
        let viewport = viewport(for: canvasId)
        let existing = items(for: canvasId)
        // Sized for the current zoom: the new photo always arrives at a
        // comfortable size on screen, wherever the canvas is zoomed to.
        let frame = CanvasGeometry.placement(
            aspect: aspect, centerX: viewport.centerX, centerY: viewport.centerY,
            longEdge: 360 / viewport.zoom, step: 30 / viewport.zoom,
            existing: existing.map(\.frame)
        )
        let item = CanvasItemRecord(
            canvasId: canvasId, photoId: photoId,
            x: frame.x, y: frame.y, width: frame.width, height: frame.height,
            z: (existing.map(\.z).max() ?? 0) + 1
        )
        setItems(existing + [item], for: canvasId, actionName: "Add to Canvas")
        return true
    }

    /// Stored (unrotated) pixel size from the file header — read-only.
    nonisolated private static func pixelSize(atPath path: String) -> (width: Int, height: Int)? {
        let options = [kCGImageSourceShouldCache: false] as CFDictionary
        guard let source = CGImageSourceCreateWithURL(URL(fileURLWithPath: path) as CFURL, options),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, options) as? [CFString: Any],
              let width = properties[kCGImagePropertyPixelWidth] as? Int,
              let height = properties[kCGImagePropertyPixelHeight] as? Int,
              width > 0, height > 0
        else { return nil }
        return (width, height)
    }

    // MARK: Viewport

    func viewport(for canvasId: String) -> CanvasViewport {
        liveViewports[canvasId] ?? canvases.first { $0.id == canvasId }?.viewport ?? CanvasViewport()
    }

    /// Called at scroll rate by the surface: memory now, database half a
    /// second after the last change.
    func setViewport(_ viewport: CanvasViewport, for canvasId: String) {
        guard hasLibrary, viewport != self.viewport(for: canvasId) else { return }
        liveViewports[canvasId] = viewport
        viewportSaves[canvasId]?.cancel()
        viewportSaves[canvasId] = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(500))
            guard !Task.isCancelled else { return }
            self?.commitViewport(canvasId)
        }
    }

    private func commitViewport(_ canvasId: String) {
        viewportSaves[canvasId] = nil
        guard hasLibrary, let viewport = liveViewports[canvasId],
              let index = canvases.firstIndex(where: { $0.id == canvasId }),
              canvases[index].viewport != viewport
        else { return }
        canvases[index].viewport = viewport
        let record = canvases[index]
        controller.persist { db in try CanvasDAO.save(record, in: db) }
    }

    private func flushViewportSaves(persist: Bool) {
        let pending = Array(viewportSaves.keys)
        for task in viewportSaves.values { task.cancel() }
        viewportSaves = [:]
        if persist { pending.forEach(commitViewport) }
    }

    func requestFit() {
        fitRequest += 1
    }
}
