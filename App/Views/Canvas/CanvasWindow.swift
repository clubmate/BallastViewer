import AppKit
import BallastCore
import SwiftUI

/// The Canvas window (U61, Library ▸ Canvas): the library's canvases on the
/// left, the selected one's surface on the right. Everything autosaves.
struct CanvasWindow: View {
    static let id = "canvas"

    @Environment(LibraryController.self) private var controller
    @Environment(CenterViewModel.self) private var center
    @Environment(AppearanceStore.self) private var appearance
    @Environment(CanvasStore.self) private var store
    @Environment(\.undoManager) private var undoManager

    @State private var renameTarget: CanvasRecord?
    @State private var renameText = ""
    @State private var deleteTarget: CanvasRecord?

    var body: some View {
        HStack(spacing: 0) {
            sidebar
                .frame(width: 210)
            Divider()
            detail
        }
        .frame(minWidth: 720, minHeight: 460)
        .onAppear { store.undoManager = undoManager }
        .onChange(of: undoManager) { _, manager in store.undoManager = manager }
        .alert("Rename Canvas", isPresented: renameBinding, presenting: renameTarget) { canvas in
            TextField("Name", text: $renameText)
            Button("Rename") { store.rename(canvas.id, to: renameText) }
            Button("Cancel", role: .cancel) {}
        }
        .confirmationDialog(
            "Delete “\(deleteTarget?.name ?? "")”?",
            isPresented: deleteBinding, presenting: deleteTarget
        ) { canvas in
            Button("Delete Canvas", role: .destructive) { store.deleteCanvas(canvas.id) }
            Button("Cancel", role: .cancel) {}
        } message: { _ in
            Text("The arrangement is removed. The photos stay in the library.")
        }
    }

    private var renameBinding: Binding<Bool> {
        Binding(get: { renameTarget != nil }, set: { if !$0 { renameTarget = nil } })
    }

    private var deleteBinding: Binding<Bool> {
        Binding(get: { deleteTarget != nil }, set: { if !$0 { deleteTarget = nil } })
    }

    // MARK: Canvas list

    private var sidebar: some View {
        VStack(spacing: 0) {
            List(selection: Binding(
                get: { store.currentCanvasId },
                set: { if let id = $0 { store.select(id) } }
            )) {
                ForEach(store.canvases) { canvas in
                    HStack {
                        Text(canvas.name)
                            .lineLimit(1)
                        Spacer()
                        Text("\(store.items(for: canvas.id).count)")
                            .monospacedDigit()
                            .foregroundStyle(.secondary)
                    }
                    .tag(canvas.id)
                    .contextMenu {
                        Button("Rename…") {
                            renameText = canvas.name
                            renameTarget = canvas
                        }
                        Button("Duplicate") { store.duplicateCanvas(canvas.id) }
                        Divider()
                        Button("Delete…", role: .destructive) { deleteTarget = canvas }
                    }
                }
            }
            .listStyle(.sidebar)
            Divider()
            HStack {
                Button {
                    store.createCanvas()
                } label: {
                    Image(systemName: "plus")
                }
                .buttonStyle(.borderless)
                .help("New Canvas")
                .disabled(!store.hasLibrary)
                Spacer()
            }
            .padding(.horizontal, 10)
            .frame(height: PanelMetrics.footerHeight)
        }
    }

    // MARK: Surface

    @ViewBuilder
    private var detail: some View {
        if !store.hasLibrary {
            hint("Open a library to use canvases.")
        } else if let canvas = store.currentCanvas {
            let items = store.items(for: canvas.id)
            VStack(spacing: 0) {
                ZStack {
                    CanvasSurface(
                        store: store, controller: controller, canvas: canvas, items: items,
                        pipeline: controller.thumbnails,
                        selectionColor: NSColor(appearance.selectionColor),
                        fitRequest: store.fitRequest,
                        photosVersion: store.photosVersion,
                        onReveal: reveal
                    )
                    if items.isEmpty {
                        Text("Select a photo in the library and click Add to Canvas\nat the bottom of the right panel.")
                            .multilineTextAlignment(.center)
                            .foregroundStyle(canvas.background == .white ? Color.black.opacity(0.35) : Color.white.opacity(0.4))
                            .allowsHitTesting(false)
                    }
                }
                Divider()
                footer(canvas: canvas, count: items.count)
            }
        } else {
            VStack(spacing: 12) {
                Text("No canvas yet.")
                    .foregroundStyle(.secondary)
                Button("New Canvas") { store.createCanvas() }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private func hint(_ text: String) -> some View {
        Text(text)
            .foregroundStyle(.secondary)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func footer(canvas: CanvasRecord, count: Int) -> some View {
        HStack(spacing: 12) {
            Picker("Background", selection: Binding(
                get: { canvas.background },
                set: { store.setBackground($0, for: canvas.id) }
            )) {
                Text("White").tag(CanvasRecord.Background.white)
                Text("Black").tag(CanvasRecord.Background.black)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .fixedSize()
            Spacer()
            Text(count == 1 ? "1 photo" : "\(count) photos")
                .monospacedDigit()
                .foregroundStyle(.secondary)
            Button("Show All") { store.requestFit() }
                .help("Zoom so that every photo is visible (⌘0)")
                .disabled(count == 0)
        }
        .padding(.horizontal, 10)
        .frame(height: PanelMetrics.footerHeight)
    }

    /// Double-click on the canvas: select the photo in the library window.
    private func reveal(_ photoId: Int64) {
        center.reveal(photoId: photoId)
        ShortcutMonitor.mainWindow?.makeKeyAndOrderFront(nil)
    }
}
