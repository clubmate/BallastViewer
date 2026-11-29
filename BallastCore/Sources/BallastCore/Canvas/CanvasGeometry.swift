import Foundation

/// A rectangle in canvas units (top-left origin, y downward). Its own type so
/// the canvas maths stays free of CoreGraphics and runs under `swift test`.
public struct CanvasRect: Equatable, Hashable, Sendable {
    public var x: Double
    public var y: Double
    public var width: Double
    public var height: Double

    public init(x: Double, y: Double, width: Double, height: Double) {
        self.x = x
        self.y = y
        self.width = width
        self.height = height
    }

    public var maxX: Double { x + width }
    public var maxY: Double { y + height }
    public var midX: Double { x + width / 2 }
    public var midY: Double { y + height / 2 }

    public func contains(x px: Double, y py: Double) -> Bool {
        px >= x && px <= maxX && py >= y && py <= maxY
    }

    public func union(_ other: CanvasRect) -> CanvasRect {
        let minX = min(x, other.x)
        let minY = min(y, other.y)
        return CanvasRect(
            x: minX, y: minY,
            width: max(maxX, other.maxX) - minX,
            height: max(maxY, other.maxY) - minY
        )
    }
}

/// What part of the unbounded canvas a view shows: `center` is the canvas
/// point in the middle of the view, `zoom` the view points per canvas unit.
public struct CanvasViewport: Equatable, Sendable {
    public static let minZoom = 0.02
    public static let maxZoom = 8.0

    public var centerX: Double
    public var centerY: Double
    public var zoom: Double

    public init(centerX: Double = 0, centerY: Double = 0, zoom: Double = 1) {
        self.centerX = centerX
        self.centerY = centerY
        self.zoom = min(Self.maxZoom, max(Self.minZoom, zoom))
    }

    /// Canvas → view (top-left origin view of the given size).
    public func viewPoint(x: Double, y: Double, viewWidth: Double, viewHeight: Double) -> (x: Double, y: Double) {
        ((x - centerX) * zoom + viewWidth / 2, (y - centerY) * zoom + viewHeight / 2)
    }

    /// View → canvas.
    public func canvasPoint(x: Double, y: Double, viewWidth: Double, viewHeight: Double) -> (x: Double, y: Double) {
        ((x - viewWidth / 2) / zoom + centerX, (y - viewHeight / 2) / zoom + centerY)
    }

    public func viewRect(_ rect: CanvasRect, viewWidth: Double, viewHeight: Double) -> CanvasRect {
        let origin = viewPoint(x: rect.x, y: rect.y, viewWidth: viewWidth, viewHeight: viewHeight)
        return CanvasRect(x: origin.x, y: origin.y, width: rect.width * zoom, height: rect.height * zoom)
    }

    /// Scrolling: the content follows the fingers by this many view points.
    public func panned(byViewDeltaX dx: Double, deltaY dy: Double) -> CanvasViewport {
        CanvasViewport(centerX: centerX - dx / zoom, centerY: centerY - dy / zoom, zoom: zoom)
    }

    /// Zooms by `factor` keeping the canvas point under the given view point
    /// where it is (zoom towards the cursor). Clamped to the zoom range.
    public func zoomed(
        by factor: Double, aboutViewX vx: Double, viewY vy: Double,
        viewWidth: Double, viewHeight: Double
    ) -> CanvasViewport {
        let anchor = canvasPoint(x: vx, y: vy, viewWidth: viewWidth, viewHeight: viewHeight)
        let newZoom = min(Self.maxZoom, max(Self.minZoom, zoom * factor))
        return CanvasViewport(
            centerX: anchor.x - (vx - viewWidth / 2) / newZoom,
            centerY: anchor.y - (vy - viewHeight / 2) / newZoom,
            zoom: newZoom
        )
    }

    /// The viewport that shows `rect` whole with `padding` view points around
    /// it — never zoomed in beyond 1:1 for small content.
    public static func fitting(
        _ rect: CanvasRect, viewWidth: Double, viewHeight: Double, padding: Double = 40
    ) -> CanvasViewport {
        let availableWidth = max(1, viewWidth - 2 * padding)
        let availableHeight = max(1, viewHeight - 2 * padding)
        guard rect.width > 0, rect.height > 0 else {
            return CanvasViewport(centerX: rect.midX, centerY: rect.midY, zoom: 1)
        }
        let zoom = min(1, min(availableWidth / rect.width, availableHeight / rect.height))
        return CanvasViewport(centerX: rect.midX, centerY: rect.midY, zoom: zoom)
    }
}

public enum CanvasGeometry {
    public enum Corner: CaseIterable, Sendable {
        case topLeft, topRight, bottomLeft, bottomRight

        var isLeft: Bool { self == .topLeft || self == .bottomLeft }
        var isTop: Bool { self == .topLeft || self == .topRight }
    }

    /// Bounding box of all frames; nil when empty.
    public static func bounds(of frames: [CanvasRect]) -> CanvasRect? {
        guard var result = frames.first else { return nil }
        for frame in frames.dropFirst() { result = result.union(frame) }
        return result
    }

    /// Dragging a corner: the OPPOSITE corner stays put and the frame keeps
    /// its aspect — the photo is never distorted or cropped. The new size is
    /// the larger of what the pointer's horizontal and vertical distance from
    /// the fixed corner ask for, so the dragged corner follows the pointer
    /// along whichever axis it leads; dragging past the fixed corner stops at
    /// the minimum size instead of flipping.
    public static func resized(
        _ frame: CanvasRect, dragging corner: Corner, toX px: Double, y py: Double,
        minLongEdge: Double
    ) -> CanvasRect {
        guard frame.width > 0, frame.height > 0 else { return frame }
        let fixedX = corner.isLeft ? frame.maxX : frame.x
        let fixedY = corner.isTop ? frame.maxY : frame.y
        let reachX = corner.isLeft ? fixedX - px : px - fixedX
        let reachY = corner.isTop ? fixedY - py : py - fixedY
        let minScale = minLongEdge / max(frame.width, frame.height)
        let scale = max(minScale, max(reachX / frame.width, reachY / frame.height))
        let width = frame.width * scale
        let height = frame.height * scale
        return CanvasRect(
            x: corner.isLeft ? fixedX - width : fixedX,
            y: corner.isTop ? fixedY - height : fixedY,
            width: width,
            height: height
        )
    }

    /// Where "Add to Canvas" puts a photo: centred on the viewport's centre,
    /// `longEdge` canvas units on its long side; when a photo is already
    /// centred on exactly that spot (the button pressed several times without
    /// looking at the canvas) the new one steps down-right by `step` until
    /// its centre is free, so photos fan out instead of hiding one another —
    /// centres, not origins: a portrait and a landscape photo have different
    /// origins around the same centre.
    public static func placement(
        aspect: Double, centerX: Double, centerY: Double, longEdge: Double, step: Double,
        existing: [CanvasRect]
    ) -> CanvasRect {
        let aspect = aspect > 0 && aspect.isFinite ? aspect : 1.5
        let width = aspect >= 1 ? longEdge : longEdge * aspect
        let height = aspect >= 1 ? longEdge / aspect : longEdge
        var frame = CanvasRect(x: centerX - width / 2, y: centerY - height / 2, width: width, height: height)
        var attempts = 0
        while attempts < 200,
              existing.contains(where: { abs($0.midX - frame.midX) < 0.5 && abs($0.midY - frame.midY) < 0.5 }) {
            frame.x += step
            frame.y += step
            attempts += 1
        }
        return frame
    }

    /// The front-most item under a canvas point: highest `z`, later in the
    /// array on a tie (the drawing order).
    public static func topItem(at x: Double, y: Double, in items: [CanvasItemRecord]) -> CanvasItemRecord? {
        var hit: CanvasItemRecord?
        for item in items where item.frame.contains(x: x, y: y) {
            if hit == nil || item.z >= hit!.z { hit = item }
        }
        return hit
    }
}
