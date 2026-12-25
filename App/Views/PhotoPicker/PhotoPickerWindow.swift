import AppKit
import BallastCore
import SwiftUI

/// The Picker utility window: folder list left (photos waiting, picks
/// in `_auswahl` highlighted; hidden and resized like the
/// panels of the main window: PaneDivider, View ▸ Hide Left Panel), current photo
/// right. The small folder icon below the list changes the
/// root. Keys: ← → step, ↑ ↓ previous/next folder, Space rotate, Return move to
/// `_auswahl`, Backspace undo the last pick. Full screen is the native one
/// (green button / ⌃⌘F); the title bar hides there like in any other app.
struct PhotoPickerWindow: View {
    @Bindable var model: PhotoPickerModel
    @State private var panelWidth: CGFloat = PanelMetrics.storedWidth(
        "pickerPanelWidth", range: Self.panelWidthRange, fallback: 260
    )
    @Environment(\.controlActiveState) private var controlActiveState

    /// Same range as the main window's left panel.
    private static let panelWidthRange: ClosedRange<CGFloat> = 200...300

    var body: some View {
        HStack(spacing: 0) {
            // The list stays in the hierarchy while collapsed (zero width,
            // clipped): removing it threw the scroll position away, and a
            // long folder list reopened at the top.
            folderList
                .frame(width: panelWidth)
                .background(Color(nsColor: .windowBackgroundColor))
                .frame(width: model.showFolders ? panelWidth : 0, alignment: .trailing)
                .clipped()
                .allowsHitTesting(model.showFolders)
            if model.showFolders {
                PaneDivider(width: $panelWidth, range: Self.panelWidthRange, direction: 1) {
                    UserDefaults.standard.set(Double(panelWidth), forKey: "pickerPanelWidth")
                } hide: {
                    model.showFolders = false
                }
                // The photo pane would cover the right half of the grab area.
                .zIndex(1)
            }
            photoPane
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        // U16 guard notice: inline, non-blocking — the user just picks
        // another folder.
        .overlay(alignment: .top) {
            if let notice = model.blockedMessage {
                Label(notice, systemImage: "exclamationmark.triangle.fill")
                    .font(.callout)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                    .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 8))
                    .padding(.top, 12)
                    .padding(.leading, model.showFolders ? panelWidth : 0)
                    .transition(.opacity)
            }
        }
        .frame(minWidth: 700, minHeight: 450)
        .background(PickerWindowRegistrar(model: model))
        .onChange(of: controlActiveState, initial: true) { _, state in
            model.isKeyWindow = state == .key
        }
        .onDisappear { model.isKeyWindow = false }
        .task {
            #if DEBUG
            // Headless check hook: pre-select a root so the picker can be
            // exercised without the (sandbox-only) open panel.
            if model.rootURL == nil,
               let path = ProcessInfo.processInfo.environment["BV_TEST_PICKER_ROOT"] {
                model.setRoot(URL(fileURLWithPath: path, isDirectory: true))
                // `BV_TEST_PICKER_PICK=<n>`: pick the first n photos of the
                // first folder, then print what a fresh scan of the disk says.
                if let n = ProcessInfo.processInfo.environment["BV_TEST_PICKER_PICK"].flatMap(Int.init) {
                    for _ in 0..<100 where model.currentPhoto == nil {
                        try? await Task.sleep(for: .milliseconds(50))
                    }
                    for _ in 0..<n { model.rotate(); model.pick() }
                    // `BV_TEST_PICKER_CHANGE=<dir>`: change the root while the
                    // moves are still queued, print the new list, then press
                    // undo (must not reach back into the old root).
                    if let other = ProcessInfo.processInfo.environment["BV_TEST_PICKER_CHANGE"] {
                        model.setRoot(URL(fileURLWithPath: other, isDirectory: true))
                        try? await Task.sleep(for: .seconds(2))
                        let list = model.folders.map { "\($0.name)=\($0.photoCount)/\($0.pickedCount)" }
                        FileHandle.standardError.write(Data(
                            "BV_TEST picker changed to \(model.rootURL?.lastPathComponent ?? "none"): \(list), \(model.photos.count) photos shown, undo \(model.canUndo)\n".utf8
                        ))
                        model.undoPick()
                    }
                    await model.drainFileOperations()
                    let root = URL(fileURLWithPath: path, isDirectory: true)
                    for folder in PhotoPickerScanner.folders(in: root) {
                        FileHandle.standardError.write(Data(
                            "BV_TEST picker \(folder.name): \(folder.photoCount) waiting, \(folder.pickedCount) picked; model error: \(model.errorMessage ?? "none")\n".utf8
                        ))
                    }
                }
            }
            #endif
        }
        .alert(
            "Picker",
            isPresented: Binding(
                get: { model.errorMessage != nil },
                set: { if !$0 { model.errorMessage = nil } }
            ),
            actions: { Button("OK") { model.errorMessage = nil } },
            message: { Text(model.errorMessage ?? "") }
        )
    }

    @ViewBuilder
    private var folderList: some View {
        if model.rootURL == nil {
            VStack(spacing: 12) {
                Text("No folder chosen")
                    .foregroundStyle(.secondary)
                Button("Choose Folder…") { model.chooseRoot() }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            VStack(spacing: 0) {
            ScrollViewReader { proxy in
            List(model.folders, selection: $model.selectedFolderID) { folder in
                HStack {
                    Text(folder.name)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Spacer()
                    Text("\(folder.photoCount)")
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                    if folder.pickedCount > 0 {
                        Text("\(folder.pickedCount)")
                            .monospacedDigit()
                            .foregroundStyle(.green)
                            .fontWeight(.semibold)
                    }
                }
                .tag(folder.id)
                .padding(.vertical, 2)
            }
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
            // ↑ / ↓ (also while the panel is collapsed) keep the selected
            // folder in view.
            .onChange(of: model.selectedFolderID) { _, id in
                if let id { proxy.scrollTo(id) }
            }
            }
            Divider()
            footer
            }
        }
    }

    /// Same footer as the library sidebar and the canvas list. The button
    /// swaps the root for another one — also the way out of a root without
    /// any photo folders.
    private var footer: some View {
        HStack {
            Button { model.chooseRoot() } label: {
                Image(systemName: "folder.badge.gearshape")
            }
            .buttonStyle(.borderless)
            .help("Change Folder…")
            .accessibilityLabel("Change Folder")
            Spacer()
        }
        .padding(.horizontal, 8)
        .frame(height: PanelMetrics.footerHeight)
    }

    @ViewBuilder
    private var photoPane: some View {
        ZStack {
            Color.black
            // Failure first: a broken file must show the indicator, not the
            // previous photo's still-cached image.
            if model.decodeFailed {
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(.largeTitle)
                    .foregroundStyle(.red)
            } else if let box = model.currentImage, model.currentPhoto != nil {
                SingleImageSurface(
                    image: box.image, orientation: model.currentOrientation,
                    onStep: { model.step($0); return true }
                )
            } else if model.currentPhoto == nil {
                Text(model.selectedFolder == nil ? "No Folder Selected" : "No Photos Left")
                    .font(.title)
                    .foregroundStyle(.secondary)
            } else {
                ProgressView()
            }
        }
    }
}

extension Scene {
    /// SwiftUI gives every `Window` scene but the first the auxiliary role —
    /// no full screen of its own — and rewrites the NSWindow's
    /// `collectionBehavior` on window updates (entering and leaving full
    /// screen included). Setting `.fullScreenPrimary` once on the window
    /// therefore got lost: after ESC the green button only zoomed until
    /// relaunch. The principal role makes SwiftUI itself keep the flag
    /// (`windowFullScreenBehavior(.enabled)` does not). macOS 14 has no such
    /// API: there the Picker keeps the one-shot flag from PickerWindowRegistrar
    /// and Canvas has no full screen of its own.
    func principalWindow() -> some Scene {
        if #available(macOS 15.0, *) {
            return windowManagerRole(.principal)
        }
        return self
    }
}

/// Hands the hosting NSWindow to the picker model's key monitor whitelist.
private struct PickerWindowRegistrar: NSViewRepresentable {
    let model: PhotoPickerModel

    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        DispatchQueue.main.async { [weak view] in
            model.window = view?.window
            view?.window?.collectionBehavior.insert(.fullScreenPrimary)
        }
        return view
    }

    func updateNSView(_ view: NSView, context: Context) {
        if let window = view.window, model.window !== window {
            DispatchQueue.main.async {
                model.window = window
                window.collectionBehavior.insert(.fullScreenPrimary)
            }
        }
    }
}
