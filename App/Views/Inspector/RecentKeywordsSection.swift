import BallastCore
import SwiftUI

/// RECENT KEYWORDS block in the inspector, above the keyword browser (U63):
/// the ten keywords assigned last, alphabetical, each with a ✓ that assigns
/// it to the whole selection — mass-tagging without retyping. Drawn like the
/// AI suggestions (dashed outline, green ✓) but without ✗: there is nothing
/// to reject here.
struct RecentKeywordsSection: View {
    @Environment(LibraryController.self) private var controller
    @Environment(CenterViewModel.self) private var center
    @Environment(RecentKeywordsModel.self) private var model

    /// Full inspector height — the default cap and the drag range need it.
    let panelHeight: CGFloat

    private static let rowHeight: CGFloat = 40
    private static let rowSpacing: CGFloat = 6
    private static let topInset: CGFloat = 6

    var body: some View {
        let chips = model.chips()
        let summary = center.selectionSummary
        // Already on every selected photo: nothing left to assign.
        let assigned = Set(summary.chips.filter { !$0.isPending }.map(\.id))
        VStack(spacing: 0) {
            if model.isExpanded, !chips.isEmpty {
                // Like the keyword browser: drag the top edge to resize.
                SectionResizeHandle(
                    height: Binding(
                        get: { model.sectionHeight },
                        set: { model.sectionHeight = $0 }
                    ),
                    current: listHeight(rows: chips.count),
                    range: heightRange
                )
            } else {
                Divider()
            }
            // Click folds the block down to this header and back.
            Button {
                model.isExpanded.toggle()
            } label: {
                HStack(spacing: 4) {
                    Text("RECENT KEYWORDS")
                        .font(.caption.weight(.semibold))
                    Spacer(minLength: 0)
                }
                .foregroundStyle(.secondary)
                .padding(.horizontal, 8)
                .padding(.vertical, 6)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            if !model.isExpanded {
                EmptyView()
            } else if chips.isEmpty {
                Text("Keywords you assign appear here")
                    .font(.caption)
                    .italic()
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 10)
                    .padding(.bottom, 8)
            } else {
                ScrollView {
                    VStack(spacing: Self.rowSpacing) {
                        ForEach(chips) { chip in
                            row(chip, isAssigned: assigned.contains(chip.id), hasSelection: summary.count > 0)
                        }
                    }
                    .padding(.horizontal, 10)
                    // Same breathing room below the header as the keyword
                    // browser's first row has (its text sits 5–6 pt inside a
                    // 24 pt row; a chip's outline starts at its very top).
                    .padding(.top, Self.topInset)
                    .padding(.bottom, 8)
                }
                .frame(height: listHeight(rows: chips.count))
            }
        }
    }

    /// One row at least; at most what leaves the fields above usable.
    private var heightRange: ClosedRange<CGFloat> {
        let lower = Self.rowHeight + 8 + Self.topInset
        return lower...max(lower, panelHeight * 0.6)
    }

    /// The height the user dragged it to; until then as tall as its rows,
    /// capped at 40 % of the panel.
    private func listHeight(rows: Int) -> CGFloat {
        let stored = CGFloat(model.sectionHeight)
        if stored > 0 {
            return min(heightRange.upperBound, max(heightRange.lowerBound, stored))
        }
        let content = CGFloat(rows) * (Self.rowHeight + Self.rowSpacing) + 2 + Self.topInset
        return min(content, max(heightRange.lowerBound, panelHeight * 0.4))
    }

    private func row(_ chip: KeywordChip, isAssigned: Bool, hasSelection: Bool) -> some View {
        // Ungrouped keywords render grey (spec §8.5).
        let color = chip.colorHex.flatMap(Color.init(hex:)) ?? Color.gray
        return HStack {
            Text(chip.path)
                .font(.title3)
                .lineLimit(1)
                .truncationMode(.head)
                .opacity(isAssigned ? 0.45 : 0.85)
            Spacer()
            Button {
                guard !controller.isBusy else {
                    controller.errorMessage = LibraryController.busyMessage
                    return
                }
                controller.assignKeyword(id: chip.id, toPhotoIds: Array(center.selection.selectedIds))
            } label: {
                Image(systemName: "checkmark")
                    .font(.body.bold())
                    .frame(width: 28, height: 28)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .foregroundStyle(isAssigned || !hasSelection ? Color.secondary.opacity(0.5) : Color.green)
            .disabled(isAssigned || !hasSelection)
            .help(isAssigned ? "Already assigned" : "Assign to the selection")
        }
        .padding(.horizontal, 10)
        .frame(height: Self.rowHeight)
        .frame(maxWidth: .infinity)
        .background(color.opacity(0.08), in: RoundedRectangle(cornerRadius: 8))
        .overlay(
            RoundedRectangle(cornerRadius: 8)
                .strokeBorder(color, style: StrokeStyle(lineWidth: 1, dash: [4, 3]))
                .opacity(isAssigned ? 0.5 : 1)
        )
    }
}
