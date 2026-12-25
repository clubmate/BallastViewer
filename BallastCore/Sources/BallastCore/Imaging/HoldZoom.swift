import CoreGraphics

/// Press-and-hold magnification of a fit-scaled photo (U65): the photo is
/// scaled around the pointer, so the spot under the pointer stays put and
/// moving the pointer pans across the whole photo.
public enum HoldZoom {
    /// The factors offered in Settings ▸ Appearance, relative to the fitted
    /// photo.
    public static let scales: [Double] = [1.5, 2, 2.5, 3, 4]
    public static let defaultScale: Double = 2

    /// A stored factor, or the default for anything that is not on offer
    /// (never set, or a hand-edited preference).
    public static func validScale(_ stored: Double) -> Double {
        scales.contains(stored) ? stored : defaultScale
    }

    /// Rect an aspect-fitted photo covers inside `bounds`. `size` is the
    /// photo's size as displayed (after its orientation is applied).
    public static func fittedRect(size: CGSize, in bounds: CGRect) -> CGRect {
        guard size.width > 0, size.height > 0 else { return bounds }
        let factor = min(bounds.width / size.width, bounds.height / size.height)
        let fitted = CGSize(width: size.width * factor, height: size.height * factor)
        return CGRect(
            x: bounds.midX - fitted.width / 2, y: bounds.midY - fitted.height / 2,
            width: fitted.width, height: fitted.height
        )
    }

    /// How much further than the mouse the magnified spot travels while
    /// dragging, so the photo's edges are reached with less movement.
    public static let panSpeed: CGFloat = 2

    /// The magnified spot after the mouse moved by `delta`. Kept on the photo
    /// at every step, so turning back at an edge responds at once.
    public static func pan(_ spot: CGPoint, by delta: CGVector, photo: CGRect) -> CGPoint {
        clamp(
            CGPoint(x: spot.x + delta.dx * panSpeed, y: spot.y + delta.dy * panSpeed),
            to: photo
        )
    }

    /// Centre of the magnified photo: `spot` stays where it is. Outside the
    /// photo (letterbox area) its nearest edge point counts.
    public static func center(spot: CGPoint, photo: CGRect, scale: CGFloat) -> CGPoint {
        let spot = clamp(spot, to: photo)
        return CGPoint(
            x: spot.x + (photo.midX - spot.x) * scale,
            y: spot.y + (photo.midY - spot.y) * scale
        )
    }

    private static func clamp(_ point: CGPoint, to photo: CGRect) -> CGPoint {
        CGPoint(
            x: min(max(point.x, photo.minX), photo.maxX),
            y: min(max(point.y, photo.minY), photo.maxY)
        )
    }
}
