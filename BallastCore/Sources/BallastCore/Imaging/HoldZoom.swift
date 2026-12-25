import CoreGraphics

/// Press-and-hold magnification of a fit-scaled photo (U65): the spot that
/// was pressed moves to the middle of the view, and dragging pans across the
/// whole photo.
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

    /// The spot shown in the middle after the mouse moved by `delta`: moving
    /// across a tenth of the fitted photo goes a tenth further, so the photo
    /// travels `scale` times as far as the mouse. Kept on the photo at every
    /// step, so turning back at an edge responds at once.
    public static func pan(_ spot: CGPoint, by delta: CGVector, photo: CGRect) -> CGPoint {
        clamp(CGPoint(x: spot.x + delta.dx, y: spot.y + delta.dy), to: photo)
    }

    /// Centre of the magnified photo that puts `spot` into the middle of the
    /// view — also near an edge, where the area beyond the photo stays empty.
    /// `photo` is the fitted photo, centred in the view. Outside it (letterbox
    /// area) its nearest edge point counts.
    public static func center(spot: CGPoint, photo: CGRect, scale: CGFloat) -> CGPoint {
        let spot = clamp(spot, to: photo)
        return CGPoint(
            x: photo.midX + (photo.midX - spot.x) * scale,
            y: photo.midY + (photo.midY - spot.y) * scale
        )
    }

    private static func clamp(_ point: CGPoint, to photo: CGRect) -> CGPoint {
        CGPoint(
            x: min(max(point.x, photo.minX), photo.maxX),
            y: min(max(point.y, photo.minY), photo.maxY)
        )
    }
}
