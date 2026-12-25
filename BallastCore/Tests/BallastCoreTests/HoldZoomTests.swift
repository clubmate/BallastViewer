import CoreGraphics
import Testing
@testable import BallastCore

@Suite struct HoldZoomTests {
    private let bounds = CGRect(x: 0, y: 0, width: 1000, height: 600)

    /// Where a point of the fitted photo ends up once magnified.
    private func magnified(_ point: CGPoint, pointer: CGPoint, photo: CGRect) -> CGPoint {
        let center = HoldZoom.center(pointer: pointer, photo: photo)
        return CGPoint(
            x: center.x + (point.x - photo.midX) * HoldZoom.scale,
            y: center.y + (point.y - photo.midY) * HoldZoom.scale
        )
    }

    @Test func fitsPortraitAndLandscape() {
        #expect(HoldZoom.fittedRect(size: CGSize(width: 300, height: 600), in: bounds)
            == CGRect(x: 350, y: 0, width: 300, height: 600))
        #expect(HoldZoom.fittedRect(size: CGSize(width: 4000, height: 2000), in: bounds)
            == CGRect(x: 0, y: 50, width: 1000, height: 500))
        #expect(HoldZoom.fittedRect(size: .zero, in: bounds) == bounds)
    }

    @Test(arguments: [CGPoint(x: 500, y: 300), CGPoint(x: 360, y: 10), CGPoint(x: 640, y: 590)])
    func spotUnderThePointerStaysPut(pointer: CGPoint) {
        let photo = CGRect(x: 350, y: 0, width: 300, height: 600)
        let moved = magnified(pointer, pointer: pointer, photo: photo)
        #expect(abs(moved.x - pointer.x) < 0.001 && abs(moved.y - pointer.y) < 0.001)
    }

    @Test func pointerOutsideThePhotoCountsAsItsEdge() {
        let photo = CGRect(x: 350, y: 0, width: 300, height: 600)
        #expect(HoldZoom.center(pointer: CGPoint(x: -80, y: 900), photo: photo)
            == HoldZoom.center(pointer: CGPoint(x: 350, y: 600), photo: photo))
    }
}
