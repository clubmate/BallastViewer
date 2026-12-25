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
    /// Click on the left (-1) or right (+1) half; returns whether
    /// there was a photo to step to.
    var onStep: (Int) -> Bool = { _ in false }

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
            // would lose the mouse-up of a click in progress (U66).
            SingleImageSurface(
                image: image,
                orientation: path == photo.path ? photo.orientation : orientation,
                onDoubleClick: onDoubleClick, onStep: onStep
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
/// magnifies the photo around the pointer (U65); a click on its left or right
/// half steps (U66). Shared with the Picker.
struct SingleImageSurface: NSViewRepresentable {
    let image: CGImage
    let orientation: Int
    /// nil (Picker): a quick second click is just another click.
    var onDoubleClick: (() -> Void)?
    var onStep: (Int) -> Bool = { _ in false }
    @Environment(AppearanceStore.self) private var appearance

    func makeNSView(context: Context) -> SingleImageNSView {
        SingleImageNSView()
    }

    func updateNSView(_ view: SingleImageNSView, context: Context) {
        view.display(image: image, orientation: orientation)
        view.onDoubleClick = onDoubleClick
        view.onStep = onStep
        view.zoomScale = appearance.holdZoomScale
    }
}

final class SingleImageNSView: NSView {
    var onDoubleClick: (() -> Void)?
    var onStep: ((Int) -> Bool)?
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
    private var pressTime: TimeInterval = 0
    /// A click waiting out a possible second one, so a double-click does not
    /// flash the neighbouring photo.
    private var pendingStep: (delta: Int, timer: Task<Void, Never>)?
    /// Measured from the press. Covers a brisk double-click; the system's own
    /// limit (0.5 s by default) would make every step feel slow.
    private static let stepDelay: TimeInterval = 0.22
    /// Clicks this soon after a step are clicking through photos: no wait.
    private static let steppingPause: TimeInterval = 1
    private var lastStepTime: TimeInterval = 0
    /// What the last click stepped by (0 = nothing): a double-click slower
    /// than `stepDelay` takes back the step its first click made.
    private var lastStep = 0
    /// Short, so magnifying feels immediate; an unhurried click may outlast it…
    private static let holdDelay: Duration = .milliseconds(120)
    /// …and still steps when released this soon without having been dragged.
    private static let longestClick: TimeInterval = 0.22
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
        if event.clickCount >= 2, let onDoubleClick {
            endZoom()
            cancelPendingStep()
            // Back to the photo that was double-clicked.
            if lastStep != 0 { _ = onStep?(-lastStep) }
            lastStep = 0
            onDoubleClick()
        } else {
            // A separate click elsewhere: the waiting one was no double-click.
            performPendingStep()
            lastStep = 0
            super.mouseDown(with: event)
            pressStart = pointer
            pressTime = event.timestamp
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
        let isStill = hypot(lastDrag.x - pressStart.x, lastDrag.y - pressStart.y)
            <= Self.dragThreshold
        let wasClick = pendingZoom != nil && (zoomSpot == nil
            || (isStill && event.timestamp - pressTime <= Self.longestClick))
        endZoom()
        guard wasClick else { return }
        // The photo is centred, so the view's middle is the photo's.
        let step = pressStart.x < bounds.midX ? -1 : 1
        guard onDoubleClick != nil else {  // Picker: nothing to wait for
            _ = onStep?(step)
            return
        }
        guard pressTime - lastStepTime > Self.steppingPause else {
            self.step(step)
            return
        }
        let delay = min(NSEvent.doubleClickInterval, Self.stepDelay)
            - (ProcessInfo.processInfo.systemUptime - pressTime)
        pendingStep = (step, Task { [weak self] in
            try? await Task.sleep(for: .seconds(max(delay, 0)))
            guard !Task.isCancelled else { return }
            self?.performPendingStep()
        })
    }

    private func performPendingStep() {
        guard let step = pendingStep?.delta else { return }
        cancelPendingStep()
        self.step(step)
    }

    private func step(_ delta: Int) {
        lastStepTime = ProcessInfo.processInfo.systemUptime
        if onStep?(delta) == true { lastStep = delta }
    }

    private func cancelPendingStep() {
        pendingStep?.timer.cancel()
        pendingStep = nil
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        // Taken off screen mid-press: the mouse-up never arrives.
        if window == nil {
            endZoom()
            cancelPendingStep()
        }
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
