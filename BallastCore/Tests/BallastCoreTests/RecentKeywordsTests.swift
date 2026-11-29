import Foundation
import Testing
@testable import BallastCore

@Suite struct RecentKeywordsTests {
    @Test func recordingMovesToTheFrontWithoutDuplicates() {
        var recent = RecentKeywords()
        for id in [1, 2, 3, 2] as [Int64] { recent.record(id) }
        #expect(recent.ids == [2, 3, 1])
        recent.record(2)
        #expect(recent.ids == [2, 3, 1])
    }

    @Test func theOldestFallsOutBeyondTen() {
        var recent = RecentKeywords()
        for id in 1...12 { recent.record(Int64(id)) }
        #expect(recent.ids == Array((3...12).reversed()).map(Int64.init))
        // A stored list is cleaned the same way.
        #expect(RecentKeywords(ids: [5, 5, 4] + Array(10...30).map(Int64.init)).ids.count == 10)
        #expect(RecentKeywords(ids: [5, 5, 4]).ids == [5, 4])
    }

    @Test func deletedKeywordsAreDroppedAndChipsAreAlphabetical() {
        let group = KeywordGroupRecord(id: 1, name: "PEOPLE", color: "#FF0000", sortOrder: 0)
        let tree = KeywordTree(records: [
            KeywordRecord(id: 1, parentId: nil, groupId: nil, name: "ZOO"),
            KeywordRecord(id: 2, parentId: nil, groupId: 1, name: "PEOPLE"),
            KeywordRecord(id: 3, parentId: 2, groupId: nil, name: "ANNA"),
            KeywordRecord(id: 4, parentId: nil, groupId: nil, name: "BERLIN"),
        ])
        var recent = RecentKeywords(ids: [1, 99, 3, 4])
        recent.prune { tree.node($0) != nil }
        #expect(recent.ids == [1, 3, 4])
        // By path, not by group order and not by recency; group colour kept.
        let chips = recent.chips(tree: tree, groups: [group])
        #expect(chips.map(\.path) == ["BERLIN", "PEOPLE > ANNA", "ZOO"])
        #expect(chips.map(\.colorHex) == [nil, "#FF0000", nil])
    }
}
