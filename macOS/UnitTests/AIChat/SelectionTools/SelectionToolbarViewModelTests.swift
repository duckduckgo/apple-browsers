//
//  SelectionToolbarViewModelTests.swift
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
import Foundation
import Testing
@testable import DuckDuckGo_Privacy_Browser

@MainActor
@Suite("Selection toolbar view model")
final class SelectionToolbarViewModelTests {

    private static let skills = [
        skill("explain-selection", label: "Explain", prompt: "Explain the selected text."),
        skill("summarize-selection", label: "Summarize", prompt: "Summarize the selected text."),
        skill("define-selection", label: "Define", prompt: "Define the selected word."),
        skill("translate-selection", label: "Translate", prompt: "Translate the selected text into {language}."),
    ]
    private nonisolated static let reported = ["explain-selection", "summarize-selection", "define-selection", "translate-selection"]
        .map { SelectionAction(id: $0, options: nil) }

    private let config = MockAIChatConfig()
    private lazy var skillActions = SelectionSkillActions(skills: Self.skills, aiChatMenuConfiguration: config, userLanguage: { "en-US" })
    private var now: TimeInterval = 100
    private lazy var clickGuard = SelectionToolbarClickGuard(now: { [unowned self] in now })
    private var ran: [String] = []
    private var dismissed = 0
    private var hidden = 0
    private var settingsOpened = 0
    private var scheduled: [(delay: TimeInterval, action: @MainActor () -> Void)] = []

    init() {
        config.shouldDisplayAnyAIChatFeature = true
        config.shouldDisplaySummarizationMenuItem = true
        config.shouldDisplayTranslationMenuItem = true
        config.shouldDisplaySelectionContextMenuItem = true
    }

    // Ask takes one of the slots, whether or not it's a button.
    @available(macOS 13, *)
    @Test(.timeLimit(.minutes(1)), arguments: [true, false])
    func splitsTheActionsBetweenTheToolbarAndItsMenu(askAvailable: Bool) {
        let viewModel = makeViewModel(maxVisibleActions: 3, askAvailable: askAvailable)

        #expect(viewModel.visibleActions.map(\.title) == ["Explain", "Summarize"])
        #expect(viewModel.overflowActions.map(\.title) == ["Define", "Translate"])
        #expect(viewModel.isAskAvailable == askAvailable)
    }

    @available(macOS 13, *)
    @Test(.timeLimit(.minutes(1)))
    func offersTheReportedChoices() {
        let viewModel = makeViewModel(actions: [SelectionAction(id: "translate-selection", options: ["es"])])

        #expect(viewModel.visibleActions.first?.choices.map(\.parameter) == ["es"])
    }

    // The page runs a different-language skill straight into the user's language.
    @available(macOS 13, *)
    @Test(.timeLimit(.minutes(1)))
    func runsAReportedParameterStraightAway() throws {
        let viewModel = makeViewModel(actions: [SelectionAction(id: "translate-selection", options: nil, parameter: "en-US")])

        let translate = try #require(viewModel.visibleActions.first)
        #expect(translate.choices.isEmpty)
        viewModel.run(translate)

        #expect(ran == ["translate-selection:en-US"])
    }

    // An item with nothing left to choose would open an empty submenu and do nothing.
    @available(macOS 13, *)
    @Test(.timeLimit(.minutes(1)))
    func leavesOutAnActionWithNoChoiceLeft() {
        let viewModel = makeViewModel(actions: [SelectionAction(id: "translate-selection", options: []), SelectionAction(id: "unknown-selection", options: nil)])

        #expect(viewModel.visibleActions.isEmpty)
        #expect(viewModel.overflowActions.isEmpty)
    }

    @available(macOS 13, *)
    @Test(.timeLimit(.minutes(1)))
    func runsAnActionAndConfirmsIt_ThenLeavesTheChip() throws {
        let viewModel = makeViewModel()

        viewModel.run(viewModel.visibleActions[0])

        #expect(ran == ["explain-selection"])
        #expect(viewModel.isCollapsed)
        #expect(viewModel.isSentShown)

        let timer = try #require(scheduled.last)
        #expect(timer.delay == SelectionToolbarViewModel.sentVisibleFor)
        timer.action()
        #expect(!viewModel.isSentShown)
        #expect(viewModel.isCollapsed)
    }

    @available(macOS 13, *)
    @Test(.timeLimit(.minutes(1)))
    func runsAChoice_NotItsParent() throws {
        let viewModel = makeViewModel(actions: [SelectionAction(id: "translate-selection", options: nil)])
        let translate = try #require(viewModel.visibleActions.first)

        viewModel.run(translate)
        #expect(ran.isEmpty)

        viewModel.run(try #require(translate.choices.first { $0.parameter == "fr" }))
        #expect(ran == ["translate-selection:fr"])
    }

    // Every action waits out the click guard, so a toolbar the page just moved under the pointer can't take a click.
    @available(macOS 13, *)
    @Test(.timeLimit(.minutes(1)))
    func ignoresClicks_UntilTheGuardAllowsThem() {
        let viewModel = makeViewModel()
        clickGuard.restart()

        viewModel.ask()
        viewModel.run(viewModel.visibleActions[0])
        viewModel.dismiss()
        viewModel.hideTools()
        viewModel.openSettings()
        #expect(ran.isEmpty)
        #expect(dismissed == 0)
        #expect(hidden == 0)
        #expect(settingsOpened == 0)
        #expect(!viewModel.isSentShown)

        now += SelectionToolbarClickGuard.delay
        viewModel.run(viewModel.visibleActions[0])
        viewModel.dismiss()
        viewModel.hideTools()
        viewModel.openSettings()
        #expect(ran == ["explain-selection"])
        #expect(dismissed == 1)
        #expect(hidden == 1)
        #expect(settingsOpened == 1)
    }

    @available(macOS 13, *)
    @Test(.timeLimit(.minutes(1)))
    func asksWithoutAParameter() {
        let viewModel = makeViewModel()

        viewModel.ask()

        #expect(ran == [SelectionAction.askID])
    }

    @available(macOS 13, *)
    @Test(.timeLimit(.minutes(1)))
    func expandsFromTheChip() {
        let viewModel = makeViewModel(collapsed: true)

        viewModel.expand()

        #expect(!viewModel.isCollapsed)
    }

    @available(macOS 13, *)
    @Test(.timeLimit(.minutes(1)), arguments: [
        (action: "explain-selection", expected: false),
        (action: "translate-selection", expected: true),
        (action: SelectionAction.askID, expected: false),
    ])
    func tellsWhereAnActionSits(action: String, expected: Bool) {
        #expect(makeViewModel(maxVisibleActions: 3).isInOverflow(action) == expected)
    }

    // How the toolbar looked when the user came to it, which an action collapsing it behind it changes.
    @available(macOS 13, *)
    @Test(.timeLimit(.minutes(1)), arguments: [
        // Shown expanded
        (collapsed: false, ranBefore: false, expected: false),
        // Expanded from the chip
        (collapsed: true, ranBefore: false, expected: true),
        // Expanded from the chip after an action
        (collapsed: false, ranBefore: true, expected: true),
    ])
    func tellsWhetherTheUserCameThroughTheChip(collapsed: Bool, ranBefore: Bool, expected: Bool) {
        let viewModel = makeViewModel(collapsed: collapsed)
        if ranBefore {
            viewModel.run(viewModel.visibleActions[0])
        }

        viewModel.expand()

        #expect(viewModel.reachedFromChip == expected)
    }

    @available(macOS 13, *)
    @Test(.timeLimit(.minutes(1)), arguments: [
        // Ask alone
        (askAvailable: true, actionCount: 0, maxVisibleActions: 5, expected: true),
        // An action alone
        (askAvailable: false, actionCount: 1, maxVisibleActions: 5, expected: true),
        // An action in the "More" menu alone
        (askAvailable: false, actionCount: 1, maxVisibleActions: 1, expected: true),
        // Neither
        (askAvailable: false, actionCount: 0, maxVisibleActions: 5, expected: false),
    ])
    func hasContent_OnlyWithAskOrAnAction(askAvailable: Bool, actionCount: Int, maxVisibleActions: Int, expected: Bool) {
        let viewModel = makeViewModel(maxVisibleActions: maxVisibleActions, askAvailable: askAvailable,
                                      actions: Array(Self.reported.prefix(actionCount)))

        #expect(viewModel.hasContent == expected)
    }

    private func makeViewModel(maxVisibleActions: Int = 5,
                               askAvailable: Bool = true,
                               collapsed: Bool = false,
                               actions: [SelectionAction] = SelectionToolbarViewModelTests.reported) -> SelectionToolbarViewModel {
        let selection = SelectionToolbarSelection(text: "Some text", editable: false, sourceLanguage: nil, actions: actions,
                                                  rect: SelectionRect(left: 0, top: 0, right: 10, bottom: 10), devicePixelRatio: 1,
                                                  maxVisibleActions: maxVisibleActions, selectionType: .text, pageURL: nil, selectionID: nil)
        return SelectionToolbarViewModel(selection: selection,
                                         askAvailable: askAvailable,
                                         collapsed: collapsed,
                                         item: skillActions.item(for:),
                                         clickGuard: clickGuard,
                                         schedule: { [unowned self] delay, action in
                                             scheduled.append((delay, action))
                                             return AnyCancellable {}
                                         },
                                         perform: { [unowned self] action, parameter in
                                             ran.append(parameter.map { "\(action):\($0)" } ?? action)
                                         },
                                         dismiss: { [unowned self] in dismissed += 1 },
                                         hideTools: { [unowned self] in hidden += 1 },
                                         openSettings: { [unowned self] in settingsOpened += 1 })
    }

    private static func skill(_ name: String, label: String, prompt: String) -> AIChatSkill {
        AIChatSkill(name: name, label: label, order: 90000, scope: .selection, prompt: prompt)
    }
}
