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

    /// Centre of the magnified photo. A pointer outside the photo (letterbox
    /// area, or dragged out of the view) counts as its nearest edge point.
    public static func center(pointer: CGPoint, photo: CGRect, scale: CGFloat) -> CGPoint {
        let x = min(max(pointer.x, photo.minX), photo.maxX)
        let y = min(max(pointer.y, photo.minY), photo.maxY)
        return CGPoint(
            x: x + (photo.midX - x) * scale,
            y: y + (photo.midY - y) * scale
        )
    }
}
