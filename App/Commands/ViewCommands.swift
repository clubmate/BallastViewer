import BallastCore
import SwiftUI

/// The View menu items (spec §14.3, plus the U62 keyword-browser toggle): three panel toggles whose titles reflect
/// the current state and whose shortcuts come live from the key map. Added to
/// the system View menu rather than a second custom one.
struct ViewCommands: Commands {
    let center: CenterViewModel
    let dispatcher: ActionDispatcher
    let keyMap: KeyMapStore
    let keywordPanel: KeywordPanelModel
    let recentKeywords: RecentKeywordsModel
    let picker: PhotoPickerModel

    var body: some Commands {
        CommandGroup(after: .sidebar) {
            Divider()
            // U64: with the Picker in front, the same item (and shortcut)
            // means its folder list.
            toggle(
                shown: picker.isKeyWindow ? picker.showFolders : center.showLeftPanel,
                name: "Left Panel", action: .toggleLeftPanel
            )
            toggle(shown: center.showRightPanel, name: "Right Panel", action: .toggleRightPanel)
            toggle(shown: center.showBottomPanel, name: "Bottom Panel", action: .toggleBottomPanel)
            Divider()
            // U63: the ten keywords assigned last, above the keyword browser.
            Button(recentKeywords.isSectionVisible ? "Hide Recent Keywords" : "Show Recent Keywords") {
                recentKeywords.isSectionVisible.toggle()
                if recentKeywords.isSectionVisible, !center.showRightPanel {
                    center.showRightPanel = true
                }
            }
            // U62: the keyword tree at the bottom of the right panel. No
            // shortcut — not an AppAction, so nothing to remap.
            Button(keywordPanel.isSectionVisible ? "Hide Keyword Browser" : "Show Keyword Browser") {
                keywordPanel.isSectionVisible.toggle()
                // Showing it inside a hidden panel would look like nothing happened.
                if keywordPanel.isSectionVisible, !center.showRightPanel {
                    center.showRightPanel = true
                }
            }
            // Keeps the system's Enter Full Screen in a group of its own.
            Divider()
        }
    }

    @ViewBuilder
    private func toggle(shown: Bool, name: String, action: AppAction) -> some View {
        let button = Button(shown ? "Hide \(name)" : "Show \(name)") {
            if action == .toggleLeftPanel, picker.isKeyWindow {
                picker.showFolders.toggle()
            } else {
                dispatcher.dispatch(.app(action), source: .menu)
            }
        }
        if let shortcut = menuShortcut(for: action, in: keyMap.map) {
            button.keyboardShortcut(shortcut)
        } else {
            button
        }
    }
}
