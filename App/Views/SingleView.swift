import AppKit
import BallastCore
import SwiftUI

/// Centre pane in single mode (spec §9.4): the anchor photo scaled to fit,
/// centred; spinner while decoding, warning triangle on failure, "No Photo
/// Selected" without an anchor. Displays the original file at full resolution
/// (U15) — the user's libraries hold modest-sized images, so a display-bucket
/// thumbnail tier is unnecessary.
struct SingleView: View {
    let photo: GridPhoto?
    /// Display-order neighbours of `photo` (previous/next) — prefetched after
    /// the anchor is shown, so stepping hits the originals cache instead of
    /// paying a cold full decode with a spinner per step.
    var neighbors: [GridPhoto] = []
    let pipeline: ThumbnailPipeline
    /// Double-click anywhere on the photo surface — MainWindow wires this to
    /// switch back to grid mode (mirror of the grid's double-click into
    /// single mode).
    var onDoubleClick: () -> Void = {}

    /// Results carry the path AND orientation they were loaded for: when
    /// stepping quickly, the body renders for the NEW photo while the state
    /// still holds the OLD decode — the old image stays visible (with its own
    /// orientation, never the new photo's) until the new decode lands.
    private enum LoadState {
        case loading
        case loaded(CGImage, path: String, orientation: Int)
        case failed(path: String)
    }

    @State private var state: LoadState = .loading

    var body: some View {
        Group {
            if let photo {
                content(for: photo)
                    .task(id: photo.path) {
                        if let hit = pipeline.cachedOriginal(forPath: photo.path) {
                            state = .loaded(hit.image, path: photo.path, orientation: photo.orientation)
                        } else {
                            let box = await pipeline.originalImage(forPath: photo.path)
                            guard !Task.isCancelled else { return }
                            state = box.map {
                                .loaded($0.image, path: photo.path, orientation: photo.orientation)
                            } ?? .failed(path: photo.path)
                        }
                        // Neighbour warm-up as child tasks: stepping on
                        // cancels them with this `.task`, so rapid stepping
                        // cannot pile up 2N decodes behind the one the user
                        // is waiting for. The pipeline's coalescing still
                        // dedups against a real request for the same path.
                        let paths = neighbors.map(\.path).filter { $0 != photo.path }
                        await withTaskGroup(of: Void.self) { group in
                            for path in paths {
                                group.addTask { _ = await pipeline.originalImage(forPath: path) }
                            }
                        }
                    }
            } else {
                Text("No Photo Selected")
                    .font(.title)
                    .foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    @ViewBuilder
    private func content(for photo: GridPhoto) -> some View {
        switch state {
        case .loaded(let image, let path, let orientation):
            // Decoded unrotated; the stored orientation is applied at the
            // layer level so the rotate action is instant (Q5). Stale (other
            // path): the previous photo bridges the gap while the new decode
            // runs — with ITS orientation, so nothing flashes mis-rotated.
            // One branch for both: swapping the view when the decode lands
            // would end a magnification in progress (U65).
            SingleImageSurface(
                image: image,
                orientation: path == photo.path ? photo.orientation : orientation,
                onDoubleClick: onDoubleClick
            )
        case .failed(let path) where path == photo.path:
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.largeTitle)
                .foregroundStyle(.red)
        default:
            ProgressView()
        }
    }
}

/// Layer-backed fit-scaled image with the EXIF transform applied on top —
/// same display convention as the grid cells. Holding the left button
/// magnifies the photo around the pointer (U65). Shared with the Picker.
struct SingleImageSurface: NSViewRepresentable {
    let image: CGImage
    let orientation: Int
    var onDoubleClick: () -> Void = {}
    @Environment(AppearanceStore.self) private var appearance

    func makeNSView(context: Context) -> SingleImageNSView {
        SingleImageNSView()
    }

    func updateNSView(_ view: SingleImageNSView, context: Context) {
        view.display(image: image, orientation: orientation)
        view.onDoubleClick = onDoubleClick
        view.zoomScale = appearance.holdZoomScale
    }
}

final class SingleImageNSView: NSView {
    var onDoubleClick: (() -> Void)?
    /// Hold-to-magnify factor (Settings ▸ Appearance).
    var zoomScale: CGFloat = HoldZoom.defaultScale
    private let imageLayer = CALayer()
    private var transform = OrientationTransform.forEXIF(1)
    private var pixelSize = CGSize.zero
    /// The spot (view coordinates) the photo is magnified around, while it is.
    private var zoomSpot: CGPoint?
    private var lastDrag = CGPoint.zero
    /// Starts the magnification once the button has been held for a moment,
    /// so a click or double-click never makes the photo jump. Non-nil from
    /// mouse-down to mouse-up.
    private var pendingZoom: Task<Void, Never>?
    private var pressStart = CGPoint.zero
    /// Short, so magnifying feels immediate.
    private static let holdDelay: Duration = .milliseconds(120)
    /// Movement that starts the magnification before the delay is over; less
    /// is the jitter of a click.
    private static let dragThreshold: CGFloat = 4

    init() {
        super.init(frame: .zero)
        wantsLayer = true
        // The magnified photo is larger than the view.
        layer?.masksToBounds = true
        imageLayer.contentsGravity = .resizeAspect
        layer?.addSublayer(imageLayer)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    func display(image: CGImage, orientation: Int) {
        transform = OrientationTransform.forEXIF(orientation)
        pixelSize = CGSize(width: image.width, height: image.height)
        CATransaction.withoutAnimation {
            imageLayer.contents = image
            applyLayout()
        }
    }

    override func mouseDown(with event: NSEvent) {
        let pointer = convert(event.locationInWindow, from: nil)
        if event.clickCount >= 2 {
            endZoom()
            onDoubleClick?()
        } else {
            super.mouseDown(with: event)
            pressStart = pointer
            lastDrag = pointer
            pendingZoom?.cancel()
            pendingZoom = Task { [weak self] in
                try? await Task.sleep(for: Self.holdDelay)
                guard !Task.isCancelled else { return }
                self?.zoom(at: pointer)
            }
        }
    }

    override func mouseDragged(with event: NSEvent) {
        super.mouseDragged(with: event)
        // nil: this press already ended (or was a double-click).
        guard pendingZoom != nil else { return }
        let pointer = convert(event.locationInWindow, from: nil)
        guard zoomSpot != nil
            || hypot(pointer.x - pressStart.x, pointer.y - pressStart.y) > Self.dragThreshold
        else { return }
        let delta = CGVector(dx: pointer.x - lastDrag.x, dy: pointer.y - lastDrag.y)
        lastDrag = pointer
        zoom(at: HoldZoom.pan(zoomSpot ?? pressStart, by: delta, photo: fittedPhoto))
    }

    override func mouseUp(with event: NSEvent) {
        super.mouseUp(with: event)
        endZoom()
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        // Taken off screen mid-press: the mouse-up never arrives.
        if window == nil { endZoom() }
    }

    private var fittedPhoto: CGRect {
        HoldZoom.fittedRect(size: displayedSize, in: bounds)
    }

    private func zoom(at spot: CGPoint) {
        zoomSpot = spot
        CATransaction.withoutAnimation { applyLayout() }
    }

    private func endZoom() {
        pendingZoom?.cancel()
        pendingZoom = nil
        guard zoomSpot != nil else { return }
        zoomSpot = nil
        CATransaction.withoutAnimation { applyLayout() }
    }

    override func layout() {
        super.layout()
        CATransaction.withoutAnimation { applyLayout() }
    }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        imageLayer.contentsScale = window?.backingScaleFactor ?? 2
    }

    private var displayedSize: CGSize {
        transform.swapsDimensions
            ? CGSize(width: pixelSize.height, height: pixelSize.width) : pixelSize
    }

    /// For 90°/270° the layer gets swapped bounds so the aspect-fit happens in
    /// the rotated frame — the rendered footprint then matches the view again.
    private func applyLayout() {
        let size = transform.swapsDimensions
            ? CGSize(width: bounds.height, height: bounds.width)
            : bounds.size
        imageLayer.bounds = CGRect(origin: .zero, size: size)
        guard let zoomSpot else {
            imageLayer.position = CGPoint(x: bounds.midX, y: bounds.midY)
            imageLayer.setAffineTransform(transform.affineTransform)
            return
        }
        imageLayer.position = HoldZoom.center(
            spot: zoomSpot, photo: fittedPhoto, scale: zoomScale
        )
        // A uniform scale commutes with the orientation's rotation/mirroring.
        imageLayer.setAffineTransform(
            transform.affineTransform.scaledBy(x: zoomScale, y: zoomScale)
        )
    }
}
