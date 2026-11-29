import Foundation

/// The keywords assigned most recently (U63), most recent first, without
/// duplicates and capped — the inspector offers them for one-click
/// assignment while mass-tagging.
public struct RecentKeywords: Equatable, Sendable {
    public static let capacity = 10

    /// Most recent first.
    public private(set) var ids: [Int64]

    public init(ids: [Int64] = []) {
        var seen = Set<Int64>()
        self.ids = Array(ids.filter { seen.insert($0).inserted }.prefix(Self.capacity))
    }

    /// Moves the keyword to the front; the oldest falls out beyond capacity.
    public mutating func record(_ id: Int64) {
        guard ids.first != id else { return }
        ids.removeAll { $0 == id }
        ids.insert(id, at: 0)
        if ids.count > Self.capacity { ids.removeLast(ids.count - Self.capacity) }
    }

    /// Drops keywords that no longer exist (deleted, merged away).
    public mutating func prune(keeping exists: (Int64) -> Bool) {
        let kept = ids.filter(exists)
        if kept.count != ids.count { ids = kept }
    }

    /// The chips to show: ALPHABETICAL by path (not by recency — a list that
    /// reorders under the pointer with every click is useless for tagging in
    /// a row), coloured by effective group like every other chip.
    public func chips(tree: KeywordTree, groups: [KeywordGroupRecord]) -> [KeywordChip] {
        KeywordChipBuilder.chips(forKeywordIds: ids, tree: tree, groups: groups)
            .sorted { a, b in
                switch a.path.localizedStandardCompare(b.path) {
                case .orderedAscending: return true
                case .orderedDescending: return false
                case .orderedSame: return a.id < b.id
                }
            }
    }
}
