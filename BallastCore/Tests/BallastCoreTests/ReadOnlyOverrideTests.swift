import Foundation
import Testing
@testable import BallastCore

@Suite struct ReadOnlyOverrideTests {
    private func mode(_ url: URL) throws -> Int {
        let value = try FileManager.default.attributesOfItem(atPath: url.path)[.posixPermissions]
        return try #require(value as? NSNumber).intValue & 0o777
    }

    /// The picker's move out of a CD-copied folder: creating `_auswahl` and
    /// moving the file both need the folder writable.
    @Test func moveOutOfAReadOnlyFolderWorksAndRestoresTheMode() throws {
        let fm = FileManager.default
        let folder = fm.temporaryDirectory.appendingPathComponent("ro-\(UUID().uuidString)")
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        defer {
            try? fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: folder.path)
            try? fm.removeItem(at: folder)
        }
        let file = folder.appendingPathComponent("a.jpg")
        try Data("x".utf8).write(to: file)
        try fm.setAttributes([.posixPermissions: 0o444], ofItemAtPath: file.path)
        try fm.setAttributes([.posixPermissions: 0o555], ofItemAtPath: folder.path)

        let target = PhotoPickerScanner.selectionFolder(for: folder)
        let destination = target.appendingPathComponent("a.jpg")
        try ReadOnlyOverride.retrying(lifting: [folder, target]) {
            try fm.createDirectory(at: target, withIntermediateDirectories: true)
            try fm.moveItem(at: file, to: destination)
        }
        #expect(fm.fileExists(atPath: destination.path))
        #expect(try mode(folder) == 0o555)

        // …and back (undo).
        try ReadOnlyOverride.retrying(lifting: [folder, target]) {
            try fm.moveItem(at: destination, to: file)
        }
        #expect(fm.fileExists(atPath: file.path))
        #expect(try mode(folder) == 0o555)
        #expect(try mode(file) == 0o444)
    }

    /// Nothing to lift → the original error comes back, the body runs once.
    @Test func unrelatedFailureIsRethrownWithoutARetry() throws {
        struct Boom: Error {}
        var runs = 0
        #expect(throws: Boom.self) {
            try ReadOnlyOverride.retrying(lifting: [FileManager.default.temporaryDirectory]) {
                runs += 1
                throw Boom()
            }
        }
        #expect(runs == 1)
    }
}
