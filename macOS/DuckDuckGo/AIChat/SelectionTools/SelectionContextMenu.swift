//
//  SelectionContextMenu.swift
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

/// What the context menu's Duck.ai submenu offers for the selection the menu opened on.
struct SelectionContextMenu: Equatable {
    /// What the actions run on: the page's text when it reported the selection, else the browser's.
    let text: String
    let sourceLanguage: String?
    /// As the page classified the selection; `nil` without a report.
    let selectionType: SelectionType?
    /// Whether the selection is in text being edited, as the page reported it; `nil` without a report.
    let editable: Bool?
    /// Ask first. Empty: no submenu.
    let items: [SelectionActionItem]

    static let nothing = SelectionContextMenu(text: "", sourceLanguage: nil, selectionType: nil, editable: nil, items: [])
}

extension SelectionSkillActions {

    /// Without a report (a frame, or a page the tools don't run on), the submenu offers the separate items' actions, within each skill's length limits.
    private static let unreportedActions = [
        SelectionAction(id: SelectionAction.askID, options: nil),
        SelectionAction(id: AIChatBundledSkills.summarizeSelection, options: nil),
        SelectionAction(id: AIChatBundledSkills.translateSelection, options: nil),
    ]

    /// The submenu for a menu opened on `selectedText`, the browser's own text, with the page's report for it if one
    /// paired with the menu.
    func contextMenu(selectedText: String?, isOnDuckAI: Bool, report: SelectionMenuActionsReport?) -> SelectionContextMenu {
        guard !isOnDuckAI, let selectedText, !Self.isBlank(selectedText) else { return .nothing }
        // The page's text leaves out what the user can't see, so a selection of hidden text only is offered nothing.
        let text = report?.text ?? selectedText
        guard !Self.isBlank(text) else { return .nothing }

        // A report with no actions still speaks for the selection: nothing but Ask fits it.
        let actions = report.map { Self.withAsk($0.actions) } ?? unreportedActions(fitting: selectedText)
        let items = actions
            .filter { isAvailable($0.id) }
            .compactMap { $0.id == SelectionAction.askID ? Self.askItem : item(for: $0) }
        return SelectionContextMenu(text: text, sourceLanguage: report?.sourceLanguage, selectionType: report?.selectionType,
                                    editable: report?.editable, items: items)
    }

    /// Named as on the toolbar, which offers the same actions.
    private static var askItem: SelectionActionItem {
        SelectionActionItem(actionID: SelectionAction.askID, parameter: nil, title: UserText.selectionToolbarAsk, iconName: nil, choices: [])
    }

    /// The page reports the skills only: Ask is the toolbar's own button, and leads here as it does there.
    private static func withAsk(_ reported: [SelectionAction]) -> [SelectionAction] {
        [SelectionAction(id: SelectionAction.askID, options: nil)] + reported.filter { $0.id != SelectionAction.askID }
    }

    /// Without the page to classify the selection, its length is the one limit a skill sets that can still be checked,
    /// measured as the page measures it.
    private func unreportedActions(fitting selectedText: String) -> [SelectionAction] {
        let length = SelectionActionRanking.trimmedLength(selectedText)
        return Self.unreportedActions.filter { action in
            guard let skill = skills.first(where: { Self.isNamed($0.name, action.id) }) else { return true }
            return (skill.minLength.map { length >= $0 } ?? true) && (skill.maxLength.map { length <= $0 } ?? true)
        }
    }

    private static func isBlank(_ text: String) -> Bool {
        text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }
}

/// Pairs a context menu with the page's report of the selection it opened on. The two race: the report usually
/// arrives first but can land after the menu opened. A report serves the menu opened on its text within moments of
/// it, before or after, and no other: a report for a menu that never opened (a page with its own right-click menu) or
/// from long ago (before a reload) would otherwise turn up in a later menu on the same text.
///
/// Times are seconds on a monotonic clock, such as `ProcessInfo.systemUptime`.
struct SelectionMenuReportPairing {

    static let window: TimeInterval = 2

    private struct Menu {
        let selectedText: String
        let openedAt: TimeInterval
        var report: SelectionMenuActionsReport?
        /// A report that already joined the menu before is only borrowed: this menu's own report replaces it.
        var reportIsOwn: Bool
    }

    private struct Latest {
        let report: SelectionMenuActionsReport
        let at: TimeInterval
        let joinedMenu: Bool
    }

    private var menu: Menu?
    /// The latest report, waiting for a menu opened next.
    private var latest: Latest?

    /// The report for the latest menu, if one paired with it.
    var report: SelectionMenuActionsReport? { menu?.report }

    mutating func menuOpened(selectedText: String, at time: TimeInterval) {
        let paired = latest.flatMap { Self.pairs($0.report, with: selectedText) && Self.isRecent($0.at, time) ? $0 : nil }
        menu = Menu(selectedText: selectedText, openedAt: time, report: paired?.report, reportIsOwn: paired.map { !$0.joinedMenu } ?? false)
        // A waiting report goes to the next menu only.
        latest = nil
    }

    mutating func received(_ report: SelectionMenuActionsReport, at time: TimeInterval) {
        var joined = false
        if var menu, !menu.reportIsOwn, Self.pairs(report, with: menu.selectedText), Self.isRecent(menu.openedAt, time) {
            menu.report = report
            menu.reportIsOwn = true
            self.menu = menu
            joined = true
        }
        // Even one that joined the open menu may be for the next one: a second right-click on the same text can
        // report while the first menu is still the latest.
        latest = Latest(report: report, at: time, joinedMenu: joined)
    }

    /// The report leaves out text the user can't see, so its key of the browser's text pairs them. Without a key the
    /// texts are compared, since the page and the browser space the same selection differently.
    private static func pairs(_ report: SelectionMenuActionsReport, with selectedText: String) -> Bool {
        if let key = report.selectedTextKey {
            return key == SelectedTextKey.of(selectedText)
        }
        return normalized(report.text) == normalized(selectedText)
    }

    private static func isRecent(_ earlier: TimeInterval, _ later: TimeInterval) -> Bool {
        abs(later - earlier) <= window
    }

    private static func normalized(_ text: String) -> String {
        text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }
}
