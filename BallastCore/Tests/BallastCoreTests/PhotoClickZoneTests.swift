import CoreGraphics
import Testing
@testable import BallastCore

@Suite struct PhotoClickZoneTests {
    /// A portrait photo in a wide pane (0…1000).
    private let photo = CGRect(x: 350, y: 0, width: 300, height: 600)

    @Test(arguments: [(0, PhotoClickZone.previous), (360, .previous), (449, .previous),
                      (451, .middle), (500, .middle), (549, .middle),
                      (551, .next), (640, .next), (1000, .next)])
    func thirdsOfThePhoto(x: Int, zone: PhotoClickZone) {
        #expect(PhotoClickZone(x: CGFloat(x), photo: photo) == zone)
    }
}
