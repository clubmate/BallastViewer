import Foundation
import GRDB
import Testing
@testable import BallastCore

@Suite struct CanvasTests {
    private func makeDatabase() throws -> (DatabaseQueue, Int64, Int64) {
        var configuration = Configuration()
        configuration.foreignKeysEnabled = true
        let queue = try DatabaseQueue(configuration: configuration)
        try LibrarySchema.migrator.migrate(queue)
        let ids = try queue.write { db -> (Int64, Int64) in
            try LibrarySchema.seed(db)
            var folder = FolderRecord(path: "/f")
            try folder.insert(db)
            var a = PhotoRecord(folderId: folder.id!, path: "/f/a.jpg")
            try a.insert(db)
            var b = PhotoRecord(folderId: folder.id!, path: "/f/b.jpg")
            try b.insert(db)
            return (a.id!, b.id!)
        }
        return (queue, ids.0, ids.1)
    }

    @Test func canvasAndItemsRoundTripAndUpdateInPlace() throws {
        let (queue, a, b) = try makeDatabase()
        try queue.write { db in
            // Whole seconds: SQLite stores dates with millisecond precision.
            let date = Date(timeIntervalSince1970: 1_800_000_000)
            var canvas = CanvasRecord(name: "Wall", background: .black, createdAt: date, lastOpenedAt: date)
            try CanvasDAO.save(canvas, in: db)
            var item = CanvasItemRecord(canvasId: canvas.id, photoId: a, x: 10, y: 20, width: 300, height: 200, z: 1)
            let second = CanvasItemRecord(canvasId: canvas.id, photoId: b, x: 0, y: 0, width: 200, height: 300, z: 0)
            // The same photo twice is allowed.
            let third = CanvasItemRecord(canvasId: canvas.id, photoId: a, x: 5, y: 5, width: 30, height: 20, z: 2)
            try CanvasDAO.save([item, second, third], in: db)

            canvas.name = "Wall 2"
            canvas.viewport = CanvasViewport(centerX: 50, centerY: -60, zoom: 0.5)
            try CanvasDAO.save(canvas, in: db)
            item.frame = CanvasRect(x: 1, y: 2, width: 600, height: 400)
            try CanvasDAO.save([item], in: db)

            #expect(try CanvasDAO.fetchCanvases(db) == [canvas])
            // Ordered back to front.
            #expect(try CanvasDAO.fetchItems(db) == [second, item, third])

            try CanvasDAO.deleteItems(ids: [second.id], in: db)
            #expect(try CanvasDAO.fetchItems(db).map(\.id) == [item.id, third.id])
        }
    }

    @Test func deletingACanvasOrAPhotoTakesItsItems() throws {
        let (queue, a, b) = try makeDatabase()
        try queue.write { db in
            let first = CanvasRecord(name: "One")
            let second = CanvasRecord(name: "Two")
            try CanvasDAO.save(first, in: db)
            try CanvasDAO.save(second, in: db)
            try CanvasDAO.save([
                CanvasItemRecord(canvasId: first.id, photoId: a, x: 0, y: 0, width: 3, height: 2, z: 0),
                CanvasItemRecord(canvasId: first.id, photoId: b, x: 0, y: 0, width: 3, height: 2, z: 1),
                CanvasItemRecord(canvasId: second.id, photoId: a, x: 0, y: 0, width: 3, height: 2, z: 0),
            ], in: db)

            try PhotoRecord.deleteOne(db, key: a)
            #expect(try CanvasDAO.fetchItems(db).map(\.photoId) == [b])

            try CanvasDAO.deleteCanvas(id: first.id, in: db)
            #expect(try CanvasDAO.fetchItems(db).isEmpty)
            #expect(try CanvasDAO.fetchCanvases(db).map(\.name) == ["Two"])
        }
    }

    @Test func viewportConvertsBothWaysAndZoomsAboutThePointer() {
        let viewport = CanvasViewport(centerX: 100, centerY: 50, zoom: 2)
        let view = viewport.viewPoint(x: 110, y: 40, viewWidth: 800, viewHeight: 600)
        #expect(view.x == 420 && view.y == 280)
        let back = viewport.canvasPoint(x: view.x, y: view.y, viewWidth: 800, viewHeight: 600)
        #expect(back.x == 110 && back.y == 40)

        // The canvas point under the pointer stays under the pointer.
        let zoomed = viewport.zoomed(by: 1.5, aboutViewX: 700, viewY: 100, viewWidth: 800, viewHeight: 600)
        #expect(zoomed.zoom == 3)
        let before = viewport.canvasPoint(x: 700, y: 100, viewWidth: 800, viewHeight: 600)
        let after = zoomed.canvasPoint(x: 700, y: 100, viewWidth: 800, viewHeight: 600)
        #expect(abs(before.x - after.x) < 1e-9 && abs(before.y - after.y) < 1e-9)

        // Clamped at both ends.
        #expect(viewport.zoomed(by: 1000, aboutViewX: 0, viewY: 0, viewWidth: 800, viewHeight: 600).zoom == CanvasViewport.maxZoom)
        #expect(viewport.zoomed(by: 0.00001, aboutViewX: 0, viewY: 0, viewWidth: 800, viewHeight: 600).zoom == CanvasViewport.minZoom)

        // Panning moves the content with the fingers.
        let panned = viewport.panned(byViewDeltaX: 20, deltaY: -10)
        #expect(panned.centerX == 90 && panned.centerY == 55)
    }

    @Test func fittingShowsEverythingButNeverMagnifies() {
        let big = CanvasViewport.fitting(
            CanvasRect(x: -1000, y: 0, width: 4000, height: 1000), viewWidth: 880, viewHeight: 680, padding: 40
        )
        #expect(big.zoom == 0.2)
        #expect(big.centerX == 1000 && big.centerY == 500)
        let small = CanvasViewport.fitting(
            CanvasRect(x: 0, y: 0, width: 100, height: 50), viewWidth: 880, viewHeight: 680
        )
        #expect(small.zoom == 1)
    }

    @Test func resizeKeepsAspectAndTheOppositeCorner() {
        let frame = CanvasRect(x: 100, y: 100, width: 300, height: 200)
        // Bottom-right pulled outward along x: width leads.
        let grown = CanvasGeometry.resized(frame, dragging: .bottomRight, toX: 700, y: 310, minLongEdge: 20)
        #expect(grown == CanvasRect(x: 100, y: 100, width: 600, height: 400))
        // Top-left pulled outward: bottom-right stays at (400, 300).
        let fromTopLeft = CanvasGeometry.resized(frame, dragging: .topLeft, toX: 250, y: 0, minLongEdge: 20)
        #expect(fromTopLeft.maxX == 400 && fromTopLeft.maxY == 300)
        #expect(fromTopLeft.height == 300 && fromTopLeft.width == 450)
        // Top-right: bottom-left stays.
        let fromTopRight = CanvasGeometry.resized(frame, dragging: .topRight, toX: 250, y: 250, minLongEdge: 20)
        #expect(fromTopRight.x == 100 && fromTopRight.maxY == 300)
        #expect(abs(fromTopRight.width / fromTopRight.height - 1.5) < 1e-9)
        // Past the fixed corner: minimum size, no flip.
        let collapsed = CanvasGeometry.resized(frame, dragging: .bottomRight, toX: -500, y: -500, minLongEdge: 30)
        #expect(collapsed == CanvasRect(x: 100, y: 100, width: 30, height: 20))
    }

    @Test func placementCentresAndStepsAwayFromAnOccupiedSpot() {
        let landscape = CanvasGeometry.placement(
            aspect: 1.5, centerX: 0, centerY: 0, longEdge: 300, step: 30, existing: []
        )
        #expect(landscape == CanvasRect(x: -150, y: -100, width: 300, height: 200))
        let portrait = CanvasGeometry.placement(
            aspect: 2.0 / 3.0, centerX: 0, centerY: 0, longEdge: 300, step: 30, existing: []
        )
        #expect(portrait.width == 200 && portrait.height == 300)
        let third = CanvasGeometry.placement(
            aspect: 1.5, centerX: 0, centerY: 0, longEdge: 300, step: 30,
            existing: [landscape, CanvasRect(x: -120, y: -70, width: 300, height: 200)]
        )
        #expect(third.x == -90 && third.y == -40)
        // Another shape around the same centre counts as occupied too.
        let onPortrait = CanvasGeometry.placement(
            aspect: 1.5, centerX: 0, centerY: 0, longEdge: 300, step: 30, existing: [portrait]
        )
        #expect(onPortrait.midX == 30 && onPortrait.midY == 30)
        // A broken aspect falls back instead of producing a zero-size frame.
        let fallback = CanvasGeometry.placement(
            aspect: 0, centerX: 0, centerY: 0, longEdge: 300, step: 30, existing: []
        )
        #expect(fallback.width == 300 && fallback.height == 200)
    }

    @Test func hitTestPicksTheFrontMostItem() {
        let back = CanvasItemRecord(canvasId: "c", photoId: 1, x: 0, y: 0, width: 100, height: 100, z: 0)
        let front = CanvasItemRecord(canvasId: "c", photoId: 2, x: 50, y: 50, width: 100, height: 100, z: 5)
        #expect(CanvasGeometry.topItem(at: 75, y: 75, in: [front, back])?.id == front.id)
        #expect(CanvasGeometry.topItem(at: 10, y: 10, in: [front, back])?.id == back.id)
        #expect(CanvasGeometry.topItem(at: 500, y: 500, in: [front, back]) == nil)
        #expect(CanvasGeometry.bounds(of: [back.frame, front.frame]) == CanvasRect(x: 0, y: 0, width: 150, height: 150))
        #expect(CanvasGeometry.bounds(of: []) == nil)
    }
}
