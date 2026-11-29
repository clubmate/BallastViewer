import Foundation
import GRDB

/// A free-form board of photos (U61): the user arranges and resizes photos of
/// the library on an unbounded white or black surface, for looking and
/// sorting only. Lives in the library, so it travels with it and its backup.
///
/// Ids are UUID strings generated in memory: the mutation contract updates
/// memory first and persists asynchronously, and a row id handed out by
/// SQLite would force every "new canvas"/"new item" to wait for the write.
public struct CanvasRecord: Codable, Hashable, Sendable, Identifiable, FetchableRecord, PersistableRecord {
    public static let databaseTableName = "canvas"

    public enum Background: String, Codable, Sendable, CaseIterable {
        case white, black
    }

    public var id: String
    public var name: String
    public var background: Background
    /// Viewport: the canvas point shown in the middle of the view, and the
    /// zoom (view points per canvas unit). Stored as a centre — not an
    /// offset — so it means the same at any window size.
    public var centerX: Double
    public var centerY: Double
    public var zoom: Double
    public var createdAt: Date
    /// The most recent one is the canvas "Add to Canvas" targets.
    public var lastOpenedAt: Date

    public init(
        id: String = UUID().uuidString,
        name: String,
        background: Background = .white,
        centerX: Double = 0,
        centerY: Double = 0,
        zoom: Double = 1,
        createdAt: Date = Date(),
        lastOpenedAt: Date = Date()
    ) {
        self.id = id
        self.name = name
        self.background = background
        self.centerX = centerX
        self.centerY = centerY
        self.zoom = zoom
        self.createdAt = createdAt
        self.lastOpenedAt = lastOpenedAt
    }

    public var viewport: CanvasViewport {
        get { CanvasViewport(centerX: centerX, centerY: centerY, zoom: zoom) }
        set {
            centerX = newValue.centerX
            centerY = newValue.centerY
            zoom = newValue.zoom
        }
    }
}

/// One photo placed on a canvas. The same photo may sit on a canvas more
/// than once. The frame is in canvas units, top-left origin, y downward; its
/// aspect is the photo's displayed aspect at the time it was placed.
public struct CanvasItemRecord: Codable, Hashable, Sendable, Identifiable, FetchableRecord, PersistableRecord {
    public static let databaseTableName = "canvasItem"

    public var id: String
    public var canvasId: String
    public var photoId: Int64
    public var x: Double
    public var y: Double
    public var width: Double
    public var height: Double
    /// Stacking order, higher is in front.
    public var z: Int

    public init(
        id: String = UUID().uuidString,
        canvasId: String,
        photoId: Int64,
        x: Double,
        y: Double,
        width: Double,
        height: Double,
        z: Int
    ) {
        self.id = id
        self.canvasId = canvasId
        self.photoId = photoId
        self.x = x
        self.y = y
        self.width = width
        self.height = height
        self.z = z
    }

    public var frame: CanvasRect {
        get { CanvasRect(x: x, y: y, width: width, height: height) }
        set {
            x = newValue.x
            y = newValue.y
            width = newValue.width
            height = newValue.height
        }
    }
}

/// Row-level canvas operations, each inside a caller-provided transaction.
public enum CanvasDAO {
    public static func fetchCanvases(_ db: Database) throws -> [CanvasRecord] {
        try CanvasRecord.order(Column("createdAt"), Column("id")).fetchAll(db)
    }

    public static func fetchItems(_ db: Database) throws -> [CanvasItemRecord] {
        try CanvasItemRecord.order(Column("canvasId"), Column("z"), Column("id")).fetchAll(db)
    }

    /// Insert or update (name, background, viewport, last opened).
    public static func save(_ canvas: CanvasRecord, in db: Database) throws {
        try canvas.save(db)
    }

    /// Items go with it (FK cascade).
    public static func deleteCanvas(id: String, in db: Database) throws {
        try CanvasRecord.deleteOne(db, key: id)
    }

    public static func save(_ items: [CanvasItemRecord], in db: Database) throws {
        for item in items { try item.save(db) }
    }

    public static func deleteItems(ids: [String], in db: Database) throws {
        for id in ids { try CanvasItemRecord.deleteOne(db, key: id) }
    }
}
