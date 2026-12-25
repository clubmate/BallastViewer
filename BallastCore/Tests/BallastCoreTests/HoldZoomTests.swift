import CoreGraphics
import Testing
@testable import BallastCore

@Suite struct HoldZoomTests {
    private let bounds = CGRect(x: 0, y: 0, width: 1000, height: 600)

    /// Where a point of the fitted photo ends up once magnified.
    private func magnified(
        _ point: CGPoint, pointer: CGPoint, photo: CGRect, scale: CGFloat
    ) -> CGPoint {
        let center = HoldZoom.center(spot: pointer, photo: photo, scale: scale)
        return CGPoint(
            x: center.x + (point.x - photo.midX) * scale,
            y: center.y + (point.y - photo.midY) * scale
        )
    }

    @Test func fitsPortraitAndLandscape() {
        #expect(HoldZoom.fittedRect(size: CGSize(width: 300, height: 600), in: bounds)
            == CGRect(x: 350, y: 0, width: 300, height: 600))
        #expect(HoldZoom.fittedRect(size: CGSize(width: 4000, height: 2000), in: bounds)
            == CGRect(x: 0, y: 50, width: 1000, height: 500))
        #expect(HoldZoom.fittedRect(size: .zero, in: bounds) == bounds)
    }

    @Test(arguments: [CGPoint(x: 500, y: 300), CGPoint(x: 360, y: 10), CGPoint(x: 640, y: 590)], HoldZoom.scales)
    func spotUnderThePointerStaysPut(pointer: CGPoint, scale: Double) {
        let photo = CGRect(x: 350, y: 0, width: 300, height: 600)
        let moved = magnified(pointer, pointer: pointer, photo: photo, scale: scale)
        #expect(abs(moved.x - pointer.x) < 0.001 && abs(moved.y - pointer.y) < 0.001)
    }

    @Test func pointerOutsideThePhotoCountsAsItsEdge() {
        let photo = CGRect(x: 350, y: 0, width: 300, height: 600)
        #expect(HoldZoom.center(spot: CGPoint(x: -80, y: 900), photo: photo, scale: 2)
            == HoldZoom.center(spot: CGPoint(x: 350, y: 600), photo: photo, scale: 2))
    }

    @Test func panningOutrunsTheMouseAndStopsAtTheEdge() {
        let photo = CGRect(x: 350, y: 0, width: 300, height: 600)
        let moved = HoldZoom.pan(CGPoint(x: 500, y: 300), by: CGVector(dx: 20, dy: -30), photo: photo)
        #expect(moved == CGPoint(x: 540, y: 240))
        let edge = HoldZoom.pan(moved, by: CGVector(dx: 500, dy: 0), photo: photo)
        #expect(edge == CGPoint(x: 650, y: 240))
        // Turning back responds at once, however far the mouse overshot.
        #expect(HoldZoom.pan(edge, by: CGVector(dx: -10, dy: 0), photo: photo).x == 630)
    }

    @Test func storedScaleFallsBackToTwice() {
        #expect(HoldZoom.validScale(3) == 3)
        // 0 = never set.
        for stored in [0, -1, 1.7, 900, .nan] { #expect(HoldZoom.validScale(stored) == 2) }
    }
}
