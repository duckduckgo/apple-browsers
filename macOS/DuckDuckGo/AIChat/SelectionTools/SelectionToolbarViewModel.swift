//
//  SelectionToolbarViewModel.swift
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
import Combine
import ConcurrencyExtensions
import Foundation

/// The selection toolbar for one selection: Ask, the actions that fit, and a "More" menu with the rest and the
/// toolbar's own options. It shows expanded, or as the collapsed Duck.ai chip that expands on hover.
@MainActor
final class SelectionToolbarViewModel: ObservableObject {

    static let sentVisibleFor: TimeInterval = 1.5

    typealias Schedule = (TimeInterval, @escaping @MainActor () -> Void) -> AnyCancellable

    /// The selected text this toolbar acts on.
    let text: String
    /// Without Ask the Duck.ai logo still leads, as a mark only.
    let isAskAvailable: Bool
    let visibleActions: [SelectionActionItem]
    let overflowActions: [SelectionActionItem]

    @Published private(set) var isCollapsed: Bool
    /// "Sent to Duck.ai" shows beside the chip, briefly, after an action.
    @Published private(set) var isSentShown = false

    private let clickGuard: SelectionToolbarClickGuard
    private let schedule: Schedule
    private let perform: (_ actionID: String, _ parameter: String?) -> Void
    private let dismissAction: () -> Void
    private let hideToolsAction: () -> Void
    private let openSettingsAction: () -> Void
    private var expandedFromChip = false
    private var sentTimer: AnyCancellable?

    /// - Parameters:
    ///   - item: Turns a reported action into what the toolbar shows, or `nil` to leave it out.
    ///   - perform: Runs an action with its parameter, or Ask with `SelectionAction.askID`.
    ///   - dismiss: Hides the toolbar for this selection only.
    ///   - hideTools: Turns the toolbar off everywhere.
    ///   - clickGuard: Says whether a click may act yet; every action checks it.
    init(selection: SelectionToolbarSelection,
         askAvailable: Bool,
         collapsed: Bool,
         item: (SelectionAction) -> SelectionActionItem?,
         clickGuard: SelectionToolbarClickGuard,
         schedule: @escaping Schedule = SelectionToolbarViewModel.scheduleOnMain,
         perform: @escaping (_ actionID: String, _ parameter: String?) -> Void,
         dismiss: @escaping () -> Void,
         hideTools: @escaping () -> Void,
         openSettings: @escaping () -> Void) {
        text = selection.text
        isAskAvailable = askAvailable
        isCollapsed = collapsed
        self.clickGuard = clickGuard
        self.schedule = schedule
        self.perform = perform
        dismissAction = dismiss
        hideToolsAction = hideTools
        openSettingsAction = openSettings

        let items = selection.actions.compactMap(item)
        // Ask takes one of the slots, whether or not it's a button.
        let slots = max(0, selection.maxVisibleActions - 1)
        visibleActions = Array(items.prefix(slots))
        overflowActions = Array(items.dropFirst(slots))
    }

    /// Whether a click now would act, rather than be ignored as one the page may have slid the toolbar under.
    var allowsClicks: Bool { clickGuard.allowsClicks }

    /// Without Ask or an action, only the toolbar's own options would be left. Actions that only fit in the "More"
    /// menu still count.
    var hasContent: Bool {
        isAskAvailable || !visibleActions.isEmpty || !overflowActions.isEmpty
    }

    /// Whether the user came to the toolbar's items through the chip: it was collapsed when they reached it, whether
    /// it showed that way or collapsed after an earlier action.
    var reachedFromChip: Bool { isCollapsed || expandedFromChip }

    func isInOverflow(_ actionID: String) -> Bool {
        overflowActions.contains { $0.actionID == actionID }
    }

    func ask() {
        guard isAskAvailable else { return }
        runAndConfirm(SelectionAction.askID, parameter: nil)
    }

    /// An item with choices doesn't run: its choices do.
    func run(_ item: SelectionActionItem) {
        guard item.choices.isEmpty else { return }
        runAndConfirm(item.actionID, parameter: item.parameter)
    }

    func dismiss() {
        guard allowsClicks else { return }
        dismissAction()
    }

    func hideTools() {
        guard allowsClicks else { return }
        hideToolsAction()
    }

    func openSettings() {
        guard allowsClicks else { return }
        openSettingsAction()
    }

    /// Pointing at the chip opens the full toolbar; nothing the user does collapses it again.
    func expand() {
        sentTimer = nil
        isSentShown = false
        expandedFromChip = expandedFromChip || isCollapsed
        isCollapsed = false
    }

    /// Shrinks the toolbar to the chip, so the selection keeps a way back to its actions.
    func collapse() {
        sentTimer = nil
        isSentShown = false
        isCollapsed = true
    }

    private func runAndConfirm(_ actionID: String, parameter: String?) {
        guard allowsClicks else { return }
        perform(actionID, parameter)
        collapse()
        isSentShown = true
        sentTimer = schedule(Self.sentVisibleFor) { [weak self] in
            self?.isSentShown = false
        }
    }

    nonisolated static func scheduleOnMain(after delay: TimeInterval, _ action: @escaping @MainActor () -> Void) -> AnyCancellable {
        let item = DispatchWorkItem { MainActor.assumeMainThread(action) }
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: item)
        return AnyCancellable { item.cancel() }
    }
}
