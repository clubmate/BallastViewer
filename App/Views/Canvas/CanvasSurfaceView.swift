import AppKit
import BallastCore
import SwiftUI

/// The drawing surface of a canvas (U61): an unbounded plane of photos that
/// pans and zooms like a design tool.
///
/// - Two-finger scroll pans, pinch zooms, ⌘-scroll and a plain mouse wheel
///   zoom (towards the pointer); dragging the empty background pans too.
/// - Click selects (⇧/⌘ adds or removes), drag moves the selection, the
///   corner handles resize proportionally (the photo is never cropped or
///   distorted), ⌫ removes from the canvas, arrow keys nudge, ⌘A selects all.
/// - Double-click shows the photo in the library window.
///
/// The view keeps a working copy of the items while a drag is in flight and
/// hands the result to the store once, on mouse-up — one drag, one write, one
/// undo step.
struct CanvasSurface: NSViewRepresentable {
    let store: CanvasStore
    let controller: LibraryController
    let canvas: CanvasRecord
    let items: [CanvasItemRecord]
    let pipeline: ThumbnailPipeline?
    let selectionColor: NSColor
    let fitRequest: Int
    /// Read so a rotation in the library re-runs `updateNSView`.
    let photosVersion: Int
    let onReveal: (Int64) -> Void

    func makeNSView(context: Context) -> CanvasSurfaceView {
        CanvasSurfaceView()
    }

    func updateNSView(_ view: CanvasSurfaceView, context: Context) {
        let store = store
        let controller = controller
        let canvasId = canvas.id
        view.photoInfo = { [weak controller] id in
            controller?.photo(withId: id).map { ($0.path, $0.orientation) }
        }
        view.onCommit = { [weak store] items, name in
            store?.setItems(items, for: canvasId, actionName: name)
        }
        view.onViewportChange = { [weak store] viewport in
            store?.setViewport(viewport, for: canvasId)
        }
        view.onReveal = onReveal
        view.apply(
            canvasId: canvasId,
            background: canvas.background,
            items: items,
            storedViewport: store.viewport(for: canvasId),
            pipeline: pipeline,
            selectionColor: selectionColor,
            fitRequest: fitRequest
        )
    }
}

final class CanvasSurfaceView: NSView {
    var photoInfo: ((Int64) -> (path: String, orientation: Int)?)?
    var onCommit: (([CanvasItemRecord], String) -> Void)?
    var onViewportChange: ((CanvasViewport) -> Void)?
    var onReveal: ((Int64) -> Void)?

    private var canvasId: String?
    /// Working copy, back to front.
    private var items: [CanvasItemRecord] = []
    private var viewport = CanvasViewport()
    private var selection: Set<String> = []
    private var pipeline: ThumbnailPipeline?
    private var selectionColor: NSColor = .controlAccentColor
    private var background: CanvasRecord.Background = .white
    private var lastFitRequest = 0

    private var itemLayers: [String: ItemLayer] = [:]
    private let itemsLayer = CALayer()
    private let outlineLayer = CAShapeLayer()
    private let handleLayer = CAShapeLayer()

    private enum Drag {
        case none
        case pan(last: CGPoint)
        case move(start: CGPoint, originals: [String: CanvasRect], moved: Bool)
        case resize(id: String, corner: CanvasGeometry.Corner, changed: Bool)
    }
    private var drag = Drag.none

    private static let handleSize: CGFloat = 9
    private static let handleHitRadius: CGFloat = 9

    init() {
        super.init(frame: .zero)
        wantsLayer = true
        layer?.masksToBounds = true
        layer?.addSublayer(itemsLayer)
        outlineLayer.fillColor = nil
        outlineLayer.lineWidth = 2
        handleLayer.fillColor = NSColor.white.cgColor
        handleLayer.lineWidth = 1
        layer?.addSublayer(outlineLayer)
        layer?.addSublayer(handleLayer)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    // MARK: State from the store

    func apply(
        canvasId newCanvasId: String,
        background newBackground: CanvasRecord.Background,
        items newItems: [CanvasItemRecord],
        storedViewport: CanvasViewport,
        pipeline newPipeline: ThumbnailPipeline?,
        selectionColor newSelectionColor: NSColor,
        fitRequest: Int
    ) {
        if pipeline !== newPipeline {
            // Another library: every cached bitmap belongs to the old one.
            pipeline = newPipeline
            removeAllItemLayers()
        }
        selectionColor = newSelectionColor
        background = newBackground
        if canvasId != newCanvasId {
            canvasId = newCanvasId
            viewport = storedViewport
            selection = []
            drag = .none
            lastFitRequest = fitRequest
            removeAllItemLayers()
        }
        // Mid-drag the working copy is ahead of the store; the store's echo
        // of an older state must not snap the photo back under the pointer.
        if case .move = drag {} else if case .resize = drag {} else {
            items = newItems
            selection.formIntersection(Set(newItems.map(\.id)))
        }
        if fitRequest != lastFitRequest {
            lastFitRequest = fitRequest
            zoomToFit()
        }
        syncLayers()
        layoutAll()
    }

    private func removeAllItemLayers() {
        for layer in itemLayers.values { layer.remove() }
        itemLayers = [:]
    }

    private func syncLayers() {
        let ids = Set(items.map(\.id))
        for (id, layer) in itemLayers where !ids.contains(id) {
            layer.remove()
            itemLayers[id] = nil
        }
        for item in items where itemLayers[item.id] == nil {
            let layer = ItemLayer()
            itemsLayer.addSublayer(layer.container)
            itemLayers[item.id] = layer
        }
    }

    // MARK: Geometry (top-left view coordinates ⇄ the unflipped layer tree)

    private var viewSize: (width: Double, height: Double) {
        (Double(bounds.width), Double(bounds.height))
    }

    /// Pointer position in top-left view coordinates.
    private func topLeftPoint(_ event: NSEvent) -> CGPoint {
        let point = convert(event.locationInWindow, from: nil)
        return CGPoint(x: point.x, y: bounds.height - point.y)
    }

    private func canvasPoint(_ point: CGPoint) -> (x: Double, y: Double) {
        viewport.canvasPoint(
            x: Double(point.x), y: Double(point.y),
            viewWidth: viewSize.width, viewHeight: viewSize.height
        )
    }

    /// The item's frame on screen, in top-left view coordinates.
    private func viewFrame(_ item: CanvasItemRecord) -> CGRect {
        let rect = viewport.viewRect(item.frame, viewWidth: viewSize.width, viewHeight: viewSize.height)
        return CGRect(x: rect.x, y: rect.y, width: rect.width, height: rect.height)
    }

    /// Top-left view rect → the layer tree's bottom-left coordinates.
    private func layerRect(_ rect: CGRect) -> CGRect {
        CGRect(x: rect.minX, y: bounds.height - rect.maxY, width: rect.width, height: rect.height)
    }

    override func layout() {
        super.layout()
        layoutAll()
    }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        layoutAll()
    }

    private func layoutAll() {
        let scale = window?.backingScaleFactor ?? 2
        CATransaction.withoutAnimation {
            layer?.backgroundColor = (background == .white ? NSColor.white : NSColor.black).cgColor
            itemsLayer.frame = bounds
            outlineLayer.frame = bounds
            handleLayer.frame = bounds
            let outlines = CGMutablePath()
            let handles = CGMutablePath()
            for (index, item) in items.enumerated() {
                guard let itemLayer = itemLayers[item.id] else { continue }
                let frame = viewFrame(item)
                itemLayer.container.zPosition = CGFloat(index)
                itemLayer.layout(
                    frame: layerRect(frame), scale: scale,
                    orientation: photoInfo?(item.photoId)?.orientation ?? 1,
                    placeholderIsLight: background == .black
                )
                if selection.contains(item.id) {
                    let outline = layerRect(frame)
                    outlines.addRect(outline)
                    for corner in [
                        CGPoint(x: outline.minX, y: outline.minY), CGPoint(x: outline.maxX, y: outline.minY),
                        CGPoint(x: outline.minX, y: outline.maxY), CGPoint(x: outline.maxX, y: outline.maxY),
                    ] {
                        handles.addRect(CGRect(
                            x: corner.x - Self.handleSize / 2, y: corner.y - Self.handleSize / 2,
                            width: Self.handleSize, height: Self.handleSize
                        ))
                    }
                }
            }
            outlineLayer.strokeColor = selectionColor.cgColor
            outlineLayer.path = outlines
            handleLayer.strokeColor = selectionColor.cgColor
            handleLayer.path = handles
        }
        refreshImages(scale: scale)
    }

    // MARK: Images

    /// Loads, for every item on screen, a bitmap that covers its current
    /// size: a thumbnail bucket while that is enough, the original beyond.
    /// Never downgrades — zooming out keeps the sharper bitmap.
    private func refreshImages(scale: CGFloat) {
        guard let pipeline, bounds.width > 0 else { return }
        let visible = bounds.insetBy(dx: -200, dy: -200)
        let largestBucket = ThumbnailBuckets.all[ThumbnailBuckets.all.count - 1]
        for item in items {
            guard let itemLayer = itemLayers[item.id], let info = photoInfo?(item.photoId) else { continue }
            let frame = viewFrame(item)
            guard frame.intersects(CGRect(x: visible.minX, y: visible.minY, width: visible.width, height: visible.height))
            else { continue }
            let pixels = Int((max(frame.width, frame.height) * scale).rounded(.up))
            // Int.max stands for "the original file".
            let wanted = pixels > largestBucket ? Int.max : ThumbnailBuckets.bucket(forPixelSize: pixels)
            guard wanted > max(itemLayer.loadedQuality, itemLayer.requestedQuality) else { continue }

            let cached = wanted == Int.max
                ? pipeline.cachedOriginal(forPath: info.path)
                : pipeline.cachedThumbnail(forPath: info.path, longEdge: wanted)
            if let cached {
                itemLayer.setImage(cached.image, quality: wanted)
                itemLayer.layoutImage(orientation: info.orientation)
                continue
            }
            itemLayer.requestedQuality = wanted
            let path = info.path
            let id = item.id
            itemLayer.task?.cancel()
            itemLayer.task = Task { [weak self] in
                let box = wanted == Int.max
                    ? await pipeline.originalImage(forPath: path)
                    : await pipeline.thumbnail(forPath: path, longEdge: wanted)
                guard !Task.isCancelled, let self, let layer = self.itemLayers[id] else { return }
                layer.requestedQuality = 0
                guard let box, wanted > layer.loadedQuality else { return }
                layer.setImage(box.image, quality: wanted)
                self.layoutAll()
            }
        }
    }

    // MARK: Viewport

    private func setViewport(_ newViewport: CanvasViewport) {
        guard newViewport != viewport else { return }
        viewport = newViewport
        layoutAll()
        onViewportChange?(newViewport)
    }

    private func zoomToFit() {
        guard let bounds = CanvasGeometry.bounds(of: items.map(\.frame)) else {
            setViewport(CanvasViewport())
            return
        }
        setViewport(.fitting(bounds, viewWidth: viewSize.width, viewHeight: viewSize.height))
    }

    override func scrollWheel(with event: NSEvent) {
        let point = topLeftPoint(event)
        if event.modifierFlags.contains(.command) || !event.hasPreciseScrollingDeltas {
            // ⌘-scroll, or a mouse wheel (which has no second axis to pan with).
            let step = event.hasPreciseScrollingDeltas ? 0.01 : 0.08
            let factor = exp(Double(event.scrollingDeltaY) * step)
            setViewport(viewport.zoomed(
                by: factor, aboutViewX: Double(point.x), viewY: Double(point.y),
                viewWidth: viewSize.width, viewHeight: viewSize.height
            ))
        } else {
            setViewport(viewport.panned(
                byViewDeltaX: Double(event.scrollingDeltaX), deltaY: Double(event.scrollingDeltaY)
            ))
        }
    }

    override func magnify(with event: NSEvent) {
        let point = topLeftPoint(event)
        setViewport(viewport.zoomed(
            by: 1 + Double(event.magnification), aboutViewX: Double(point.x), viewY: Double(point.y),
            viewWidth: viewSize.width, viewHeight: viewSize.height
        ))
    }

    // MARK: Mouse

    /// The resize handle under the pointer, front-most item first.
    private func handle(at point: CGPoint) -> (id: String, corner: CanvasGeometry.Corner)? {
        for item in items.reversed() where selection.contains(item.id) {
            let frame = viewFrame(item)
            let corners: [(CanvasGeometry.Corner, CGPoint)] = [
                (.topLeft, CGPoint(x: frame.minX, y: frame.minY)),
                (.topRight, CGPoint(x: frame.maxX, y: frame.minY)),
                (.bottomLeft, CGPoint(x: frame.minX, y: frame.maxY)),
                (.bottomRight, CGPoint(x: frame.maxX, y: frame.maxY)),
            ]
            for (corner, position) in corners
            where abs(position.x - point.x) <= Self.handleHitRadius
                && abs(position.y - point.y) <= Self.handleHitRadius {
                return (item.id, corner)
            }
        }
        return nil
    }

    private func item(at point: CGPoint) -> CanvasItemRecord? {
        let position = canvasPoint(point)
        return CanvasGeometry.topItem(at: position.x, y: position.y, in: items)
    }

    override func mouseDown(with event: NSEvent) {
        window?.makeFirstResponder(self)
        let point = topLeftPoint(event)
        let extends = !event.modifierFlags.intersection([.shift, .command]).isEmpty

        if let handle = handle(at: point) {
            drag = .resize(id: handle.id, corner: handle.corner, changed: false)
            return
        }
        guard let hit = item(at: point) else {
            if !extends { selection = [] }
            drag = .pan(last: point)
            layoutAll()
            return
        }
        if extends {
            // Add to / take out of the selection; no drag from this click.
            if selection.contains(hit.id) { selection.remove(hit.id) } else { selection.insert(hit.id) }
            drag = .none
            layoutAll()
            return
        }
        if !selection.contains(hit.id) { selection = [hit.id] }
        layoutAll()
        if event.clickCount >= 2 {
            drag = .none
            onReveal?(hit.photoId)
            return
        }
        let originals = Dictionary(
            items.filter { selection.contains($0.id) }.map { ($0.id, $0.frame) },
            uniquingKeysWith: { first, _ in first }
        )
        drag = .move(start: point, originals: originals, moved: false)
    }

    override func mouseDragged(with event: NSEvent) {
        let point = topLeftPoint(event)
        switch drag {
        case .none:
            return
        case .pan(let last):
            drag = .pan(last: point)
            setViewport(viewport.panned(
                byViewDeltaX: Double(point.x - last.x), deltaY: Double(point.y - last.y)
            ))
        case .move(let start, let originals, let moved):
            let dx = Double(point.x - start.x)
            let dy = Double(point.y - start.y)
            // A click with a trembling hand is not a move.
            guard moved || abs(dx) >= 3 || abs(dy) >= 3 else { return }
            for index in items.indices {
                guard let original = originals[items[index].id] else { continue }
                items[index].x = original.x + dx / viewport.zoom
                items[index].y = original.y + dy / viewport.zoom
            }
            drag = .move(start: start, originals: originals, moved: true)
            layoutAll()
        case .resize(let id, let corner, _):
            guard let index = items.firstIndex(where: { $0.id == id }) else { return }
            let position = canvasPoint(point)
            items[index].frame = CanvasGeometry.resized(
                items[index].frame, dragging: corner, toX: position.x, y: position.y,
                // Never smaller than something the pointer can still grab.
                minLongEdge: 24 / viewport.zoom
            )
            drag = .resize(id: id, corner: corner, changed: true)
            layoutAll()
        }
    }

    override func mouseUp(with event: NSEvent) {
        let finished = drag
        drag = .none
        switch finished {
        case .move(_, _, let moved) where moved:
            onCommit?(items, "Move")
        case .resize(_, _, let changed) where changed:
            onCommit?(items, "Resize")
        default:
            break
        }
    }

    // MARK: Keyboard

    override func keyDown(with event: NSEvent) {
        let command = event.modifierFlags.contains(.command)
        switch event.keyCode {
        case 51, 117:  // ⌫ / ⌦
            removeSelection()
        case 53:  // Escape
            selection = []
            layoutAll()
        case 123, 124, 125, 126:  // arrows: nudge one screen point (⇧: ten)
            guard !selection.isEmpty else { return }
            let distance = (event.modifierFlags.contains(.shift) ? 10 : 1) / viewport.zoom
            let dx = event.keyCode == 123 ? -distance : event.keyCode == 124 ? distance : 0
            let dy = event.keyCode == 126 ? -distance : event.keyCode == 125 ? distance : 0
            for index in items.indices where selection.contains(items[index].id) {
                items[index].x += dx
                items[index].y += dy
            }
            layoutAll()
            onCommit?(items, "Move")
        default:
            if command, event.charactersIgnoringModifiers == "a" {
                selection = Set(items.map(\.id))
                layoutAll()
            } else if command, event.charactersIgnoringModifiers == "0" {
                zoomToFit()
            } else {
                super.keyDown(with: event)
            }
        }
    }

    private func removeSelection() {
        guard !selection.isEmpty else { return }
        items.removeAll { selection.contains($0.id) }
        selection = []
        syncLayers()
        layoutAll()
        onCommit?(items, "Remove from Canvas")
    }

    // MARK: Context menu

    override func menu(for event: NSEvent) -> NSMenu? {
        let point = topLeftPoint(event)
        guard let hit = item(at: point) else { return nil }
        if !selection.contains(hit.id) {
            selection = [hit.id]
            layoutAll()
        }
        let menu = NSMenu()
        menu.addItem(withTitle: "Bring to Front", action: #selector(bringToFront), keyEquivalent: "").target = self
        menu.addItem(withTitle: "Send to Back", action: #selector(sendToBack), keyEquivalent: "").target = self
        menu.addItem(.separator())
        let reveal = menu.addItem(withTitle: "Show in Library", action: #selector(revealSelected), keyEquivalent: "")
        reveal.target = self
        reveal.representedObject = hit.photoId
        menu.addItem(.separator())
        menu.addItem(
            withTitle: "Remove from Canvas", action: #selector(removeSelectedFromMenu), keyEquivalent: ""
        ).target = self
        return menu
    }

    @objc private func bringToFront() {
        restack(toFront: true)
    }

    @objc private func sendToBack() {
        restack(toFront: false)
    }

    /// Moves the selection in front of / behind everything else, keeping the
    /// order inside the selection.
    private func restack(toFront: Bool) {
        let selected = items.filter { selection.contains($0.id) }
        let others = items.filter { !selection.contains($0.id) }
        guard !selected.isEmpty, !others.isEmpty else { return }
        var reordered = toFront ? others + selected : selected + others
        for index in reordered.indices { reordered[index].z = index }
        items = reordered
        layoutAll()
        onCommit?(items, toFront ? "Bring to Front" : "Send to Back")
    }

    @objc private func revealSelected(_ sender: NSMenuItem) {
        if let photoId = sender.representedObject as? Int64 { onReveal?(photoId) }
    }

    @objc private func removeSelectedFromMenu() {
        removeSelection()
    }
}

/// One photo on the surface: a container at the item's frame and the bitmap
/// inside, decoded unrotated and turned by the layer transform (Q5) — a
/// rotation in the library shows here without a re-decode.
@MainActor
private final class ItemLayer {
    let container = CALayer()
    private let imageLayer = CALayer()
    private var imageSize = CGSize.zero
    /// Long edge of the bitmap shown / being loaded (Int.max = the original).
    private(set) var loadedQuality = 0
    var requestedQuality = 0
    var task: Task<Void, Never>?

    init() {
        imageLayer.contentsGravity = .resize
        // Trilinear: a 2K original shown small must not shimmer while panning.
        imageLayer.minificationFilter = .trilinear
        container.addSublayer(imageLayer)
    }

    func remove() {
        task?.cancel()
        container.removeFromSuperlayer()
    }

    func setImage(_ image: CGImage, quality: Int) {
        imageSize = CGSize(width: image.width, height: image.height)
        loadedQuality = quality
        CATransaction.withoutAnimation {
            imageLayer.contents = image
            container.backgroundColor = nil
        }
    }

    func layout(frame: CGRect, scale: CGFloat, orientation: Int, placeholderIsLight: Bool) {
        container.frame = frame
        imageLayer.contentsScale = scale
        if imageLayer.contents == nil {
            // Until the bitmap arrives (or when the file is missing).
            container.backgroundColor = (placeholderIsLight
                ? NSColor(white: 1, alpha: 0.18) : NSColor(white: 0, alpha: 0.12)).cgColor
        }
        layoutImage(orientation: orientation)
    }

    /// Aspect fit inside the container, sized in the stored bitmap's space
    /// (sides swapped for 90°/270°). The frame was made with the photo's
    /// aspect, so this fills it — unless the photo was rotated in the library
    /// afterwards, in which case it shows whole inside the old frame.
    func layoutImage(orientation: Int) {
        let transform = OrientationTransform.forEXIF(orientation)
        let bounds = container.bounds
        guard imageSize.width > 0, imageSize.height > 0, bounds.width > 0, bounds.height > 0 else { return }
        let displayed = transform.swapsDimensions
            ? CGSize(width: imageSize.height, height: imageSize.width) : imageSize
        let scale = min(bounds.width / displayed.width, bounds.height / displayed.height)
        imageLayer.bounds = CGRect(
            x: 0, y: 0, width: imageSize.width * scale, height: imageSize.height * scale
        )
        imageLayer.position = CGPoint(x: bounds.midX, y: bounds.midY)
        imageLayer.setAffineTransform(transform.affineTransform)
    }
}
