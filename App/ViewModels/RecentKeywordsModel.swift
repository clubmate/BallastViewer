import BallastCore
import Foundation
import Observation

/// State behind the inspector's RECENT KEYWORDS block (U63): the ten
/// keywords assigned last in the open library, and whether the block is
/// shown. The list is kept per library (keyword ids mean nothing in another
/// one) in UserDefaults — view state, not library content.
@MainActor @Observable
final class RecentKeywordsModel {
    @ObservationIgnored private unowned let controller: LibraryController
    @ObservationIgnored private var libraryUUID: String?

    private(set) var recent = RecentKeywords()

    /// View ▸ Hide/Show Recent Keywords; persisted app-wide, default shown.
    var isSectionVisible: Bool {
        didSet {
            guard oldValue != isSectionVisible else { return }
            UserDefaults.standard.set(isSectionVisible, forKey: Self.visibleKey)
        }
    }

    /// Click on the header folds the block down to the header, like the
    /// keyword browser. Persisted app-wide; default expanded.
    var isExpanded: Bool {
        didSet {
            guard oldValue != isExpanded else { return }
            UserDefaults.standard.set(isExpanded, forKey: Self.expandedKey)
        }
    }

    /// Height of the list in points, set by dragging the block's top edge;
    /// 0 = unset → as tall as its rows (capped). Persisted app-wide.
    var sectionHeight: Double {
        didSet {
            guard oldValue != sectionHeight else { return }
            UserDefaults.standard.set(sectionHeight, forKey: Self.heightKey)
        }
    }

    private static let expandedKey = "recentKeywordsExpanded"
    private static let heightKey = "recentKeywordsHeight"
    private static let visibleKey = "recentKeywordsVisible"
    private static func storageKey(_ uuid: String) -> String { "recentKeywords.\(uuid)" }

    init(controller: LibraryController) {
        self.controller = controller
        isSectionVisible = UserDefaults.standard.object(forKey: Self.visibleKey) as? Bool ?? true
        isExpanded = UserDefaults.standard.object(forKey: Self.expandedKey) as? Bool ?? true
        sectionHeight = UserDefaults.standard.double(forKey: Self.heightKey)
        controller.keywordAssigned = { [weak self] id in self?.record(id) }
        controller.addCatalogObserver { [weak self] event in
            if case .catalogReplaced = event { self?.catalogReplaced() }
        }
        catalogReplaced()
    }

    /// The chips to show, alphabetical. Keywords deleted or merged away
    /// since simply do not resolve — the stored list is cleaned on the next
    /// assignment.
    func chips() -> [KeywordChip] {
        recent.chips(tree: controller.vocabulary.tree, groups: controller.vocabulary.groups)
    }

    private func catalogReplaced() {
        let uuid = controller.snapshot?.meta.libraryUUID
        guard uuid != libraryUUID else { return }
        libraryUUID = uuid
        let stored = uuid.flatMap {
            UserDefaults.standard.array(forKey: Self.storageKey($0)) as? [NSNumber]
        } ?? []
        recent = RecentKeywords(ids: stored.map(\.int64Value))
    }

    private func record(_ id: Int64) {
        guard let libraryUUID, let tree = controller.snapshot?.keywordTree else { return }
        var updated = recent
        updated.record(id)
        updated.prune { tree.node($0) != nil }
        guard updated != recent else { return }
        recent = updated
        UserDefaults.standard.set(
            updated.ids.map { NSNumber(value: $0) }, forKey: Self.storageKey(libraryUUID)
        )
    }
}
