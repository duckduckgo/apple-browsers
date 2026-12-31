//
//  SelectionToolsPixels.swift
//
//  Copyright © 2026 DuckDuckGo. All rights reserved.
//
//  Licensed under the Apache License, Version 2.0 (the "License");
//  you may not use this file except in compliance with the License.
//  You may obtain a copy of the License at
//
//  http://www.apache.org/licenses/LICENSE-2.0
//
//  Unless required by applicable law or agreed to in writing, software
//  distributed under the License is distributed on an "AS IS" BASIS,
//  WITHOUT WARRANTIES OR CONDITIONS OF ANY KIND, either express or implied.
//  See the License for the specific language governing permissions and
//  limitations under the License.
//

import AIChat
import Foundation
import PixelKit

/// Where the user picked a selection action.
enum SelectionToolsActionSurface: Equatable {
    /// - Parameters:
    ///   - reachedFromChip: The toolbar was the collapsed chip when the user reached the action.
    ///   - inOverflow: The action sat in the toolbar's "More" menu.
    case toolbar(reachedFromChip: Bool, inOverflow: Bool)
    /// The context menu's Duck.ai submenu, which holds every action there.
    case contextMenu
}

/// The toolbar's own items in its "More" menu, rather than actions.
enum SelectionToolsOverflowItem: String {
    case hide
    case settings
}

/// A selection tools toggle in Settings > AI Features.
enum SelectionToolsSetting: String {
    /// Show text selection tools.
    case show
    /// Show them expanded rather than as the collapsed chip.
    case expanded
}

/// Whether a translation went into the user's language, not which language it was: most go into the user's own, so
/// the language itself would put speakers of less common ones in small groups.
enum SelectionToolsTargetLanguage: String {
    case userLanguage = "user-language"
    case other
}

/// The selection tools usage pixels, named like the Windows browser's with the platform as a suffix.
enum SelectionToolsPixel: PixelKit.Event {

    /// Event Trigger: The toolbar showed for a new selection. Not again for the same selection reported again, the
    /// chip expanding, or the toolbar coming back after the context menu or a tab switch. At most once a second per tab.
    case shown(collapsed: Bool, selectionType: SelectionType?, editable: Bool)

    /// Event Trigger: The user ran a selection action from the toolbar or the context menu's Duck.ai submenu, and the
    /// browser accepted it. `name` is Ask's or a bundled skill's, else `custom`.
    case action(name: String, surface: SelectionToolsActionSurface, selectionType: SelectionType?, editable: Bool?,
                targetLanguage: SelectionToolsTargetLanguage?)

    /// Event Trigger: A context menu opened offering the Duck.ai submenu. Once per menu, even when the page's report
    /// lands after it opened.
    case contextMenuOpened

    /// Event Trigger: The user picked one of the toolbar's own items in its "More" menu.
    case overflowItem(SelectionToolsOverflowItem)

    /// Event Trigger: The user closed the toolbar with its close button, which hides it until the next selection.
    case dismissed(reachedFromChip: Bool, selectionType: SelectionType?, editable: Bool)

    /// Event Trigger: The user turned a toggle on or off in Settings, or turned Show off with "Always hide selection tools".
    case settingChanged(SelectionToolsSetting, enabled: Bool)

    var name: String {
        switch self {
        case .shown: "aichat_selection-tools_shown_macos"
        case .action: "aichat_selection-tools_action_macos"
        case .contextMenuOpened: "aichat_selection-tools_context-menu_opened_macos"
        case .overflowItem: "aichat_selection-tools_overflow_item_macos"
        case .dismissed: "aichat_selection-tools_dismissed_macos"
        case .settingChanged: "aichat_selection-tools_setting_changed_macos"
        }
    }

    var namePrefix: PixelKitNamePrefix { .none }

    var parameters: [String: String]? {
        switch self {
        case .shown(let collapsed, let selectionType, let editable),
             .dismissed(let collapsed, let selectionType, let editable):
            var parameters = ["state": Self.state(collapsed: collapsed), "editable": String(editable)]
            parameters["selection_type"] = selectionType?.rawValue
            return parameters
        case .action(let name, let surface, let selectionType, let editable, let targetLanguage):
            var parameters = ["action": name]
            switch surface {
            case .toolbar(let reachedFromChip, let inOverflow):
                parameters["surface"] = "toolbar"
                parameters["placement"] = inOverflow ? "overflow" : "toolbar"
                parameters["state"] = Self.state(collapsed: reachedFromChip)
            case .contextMenu:
                parameters["surface"] = "context-menu"
                parameters["placement"] = "submenu"
            }
            parameters["selection_type"] = selectionType?.rawValue
            parameters["editable"] = editable.map { String($0) }
            parameters["target_language"] = targetLanguage?.rawValue
            return parameters
        case .contextMenuOpened:
            return nil
        case .overflowItem(let item):
            return ["item": item.rawValue]
        case .settingChanged(let setting, let enabled):
            return ["setting": setting.rawValue, "enabled": String(enabled)]
        }
    }

    var standardParameters: [PixelKitStandardParameter]? { [.pixelSource] }

    private static func state(collapsed: Bool) -> String {
        collapsed ? "collapsed" : "expanded"
    }
}

/// The selection tools usage pixels, for the toolbar, the context menu and Settings.
protocol SelectionToolsInstrumentation {

    /// The toolbar showed for a selection it wasn't yet counted for in `tab`. Counted at most once a second per tab,
    /// however often the page reports selections.
    func toolbarShown(inTab tab: ObjectIdentifier, collapsed: Bool, selectionType: SelectionType?, editable: Bool)

    /// The user ran `actionID` with `parameter`. Call it only for an action the browser accepted, so the parameter is
    /// one it offered.
    func actionPicked(_ actionID: String, parameter: String?, surface: SelectionToolsActionSurface, selectionType: SelectionType?,
                      editable: Bool?)

    /// A context menu opened offering the Duck.ai submenu.
    func contextMenuOpened()

    func overflowItemPicked(_ item: SelectionToolsOverflowItem)

    /// The user closed the toolbar for the selection it showed for.
    func toolbarDismissed(reachedFromChip: Bool, selectionType: SelectionType?, editable: Bool)

    /// The user turned a toggle on or off in Settings, or turned Show off from the toolbar.
    func settingChanged(_ setting: SelectionToolsSetting, enabled: Bool)
}

/// Each owner keeps its own: only the toolbar's presenter counts showings.
final class SelectionToolsPixels: SelectionToolsInstrumentation {

    /// The page script shares the page's world, so a page could report new selections in a loop. A person can't make
    /// new selections faster than this.
    static let minShownInterval: TimeInterval = 1

    private let pixelFiring: PixelFiring?
    private let userLanguage: () -> String
    private let now: () -> TimeInterval
    /// When each tab last counted a showing, kept for the last second only.
    private var lastShown: [ObjectIdentifier: TimeInterval] = [:]

    /// - Parameters:
    ///   - userLanguage: The language the translate choices offer first, by its full tag.
    ///   - now: Seconds on a monotonic clock.
    init(pixelFiring: PixelFiring? = PixelKit.shared,
         userLanguage: @escaping () -> String = AIChatTranslator.userLanguage,
         now: @escaping () -> TimeInterval = { ProcessInfo.processInfo.systemUptime }) {
        self.pixelFiring = pixelFiring
        self.userLanguage = userLanguage
        self.now = now
    }

    func toolbarShown(inTab tab: ObjectIdentifier, collapsed: Bool, selectionType: SelectionType?, editable: Bool) {
        guard countsShowing(inTab: tab) else { return }
        let pixel = SelectionToolsPixel.shown(collapsed: collapsed, selectionType: selectionType, editable: editable)
        pixelFiring?.fire(pixel, frequency: .daily)
        // The toolbar shows on almost every selection, so only 1 in 100 showings is counted. The daily copy still
        // comes from every user.
        pixelFiring?.fire(pixel, frequency: .sample(percentage: 1))
    }

    func actionPicked(_ actionID: String, parameter: String?, surface: SelectionToolsActionSurface, selectionType: SelectionType?,
                      editable: Bool?) {
        let pixel = SelectionToolsPixel.action(name: reportedName(of: actionID),
                                               surface: surface,
                                               selectionType: selectionType,
                                               editable: editable,
                                               targetLanguage: targetLanguage(of: actionID, parameter: parameter))
        pixelFiring?.fire(pixel, frequency: .dailyAndCount)
    }

    func contextMenuOpened() {
        pixelFiring?.fire(SelectionToolsPixel.contextMenuOpened, frequency: .dailyAndCount)
    }

    func overflowItemPicked(_ item: SelectionToolsOverflowItem) {
        pixelFiring?.fire(SelectionToolsPixel.overflowItem(item), frequency: .dailyAndCount)
    }

    func toolbarDismissed(reachedFromChip: Bool, selectionType: SelectionType?, editable: Bool) {
        pixelFiring?.fire(SelectionToolsPixel.dismissed(reachedFromChip: reachedFromChip, selectionType: selectionType, editable: editable),
                          frequency: .dailyAndCount)
    }

    func settingChanged(_ setting: SelectionToolsSetting, enabled: Bool) {
        pixelFiring?.fire(SelectionToolsPixel.settingChanged(setting, enabled: enabled), frequency: .standard)
    }

    private func countsShowing(inTab tab: ObjectIdentifier) -> Bool {
        let now = now()
        if let last = lastShown[tab], now - last < Self.minShownInterval {
            return false
        }
        // Only the last second matters, so older entries go, closed tabs' among them.
        lastShown = lastShown.filter { now - $0.value < Self.minShownInterval }
        lastShown[tab] = now
        return true
    }

    /// The pixel definition lists Ask and the bundled skills by name, so the user's own skills report `custom`. A user
    /// skill that replaces a bundled one reports the bundled name, whatever its case, as on Windows.
    private func reportedName(of actionID: String) -> String {
        let name = actionID.lowercased()
        let isListed = name == SelectionAction.askID || AIChatBundledSkills.selectionSkills.contains { $0.name == name }
        return isListed ? name : "custom"
    }

    /// The translate choices offer the user's language by its full tag, such as en-US, and every other one by its
    /// primary tag.
    private func targetLanguage(of actionID: String, parameter: String?) -> SelectionToolsTargetLanguage? {
        guard actionID.lowercased() == AIChatBundledSkills.translateSelection, let parameter, !parameter.isEmpty else { return nil }
        return parameter.caseInsensitiveCompare(userLanguage()) == .orderedSame ? .userLanguage : .other
    }
}
