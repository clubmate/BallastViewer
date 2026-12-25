import CoreGraphics

/// What a click on the large photo means (U66): the outer thirds step like
/// the arrow keys, the middle third does nothing.
public enum PhotoClickZone: Sendable {
    case previous, middle, next

    /// Thirds of the photo, not of the pane: a portrait photo can fit into
    /// the pane's middle third entirely. The empty area beside the photo
    /// belongs to the zone next to it.
    public init(x: CGFloat, photo: CGRect) {
        if x < photo.minX + photo.width / 3 {
            self = .previous
        } else if x > photo.maxX - photo.width / 3 {
            self = .next
        } else {
            self = .middle
        }
    }
}
