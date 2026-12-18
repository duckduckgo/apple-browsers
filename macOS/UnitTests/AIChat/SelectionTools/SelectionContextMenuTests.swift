//
//  SelectionContextMenuTests.swift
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
import Testing
@testable import DuckDuckGo_Privacy_Browser

@Suite("Pairing a context menu with the page's report of its selection")
struct SelectionMenuReportPairingTests {

    private static func report(_ text: String = "Some text", key: String? = nil, actions: [String] = []) -> SelectionMenuActionsReport {
        SelectionMenuActionsReport(text: text, sourceLanguage: nil, actions: actions.map { SelectionAction(id: $0, options: nil) },
                                   selectionType: .text, editable: false, selectedTextKey: key)
    }

    // The page's text leaves out what the user can't see, so the key of the browser's text pairs them.
    @available(macOS 13, *)
    @Test(.timeLimit(.minutes(1)))
    func pairsAReport_ByTheKeyOfTheMenusText() {
        var pairing = SelectionMenuReportPairing()
        let report = Self.report("Some text", key: SelectedTextKey.of("Some hidden text"))

        pairing.received(report, at: 100)
        pairing.menuOpened(selectedText: "Some hidden text", at: 100.1)

        #expect(pairing.report == report)
    }

    @available(macOS 13, *)
    @Test(.timeLimit(.minutes(1)))
    func doesNotPairAReport_WhoseKeyIsForOtherText() {
        var pairing = SelectionMenuReportPairing()

        pairing.received(Self.report("Some text", key: SelectedTextKey.of("Other text")), at: 100)
        pairing.menuOpened(selectedText: "Some text", at: 100.1)

        #expect(pairing.report == nil)
    }

    // The page and the browser space the same selection differently.
    @available(macOS 13, *)
    @Test(.timeLimit(.minutes(1)))
    func pairsAReportWithoutAKey_ByItsText() {
        var pairing = SelectionMenuReportPairing()
        let report = Self.report("Some text here")

        pairing.received(report, at: 100)
        pairing.menuOpened(selectedText: " Some  text\n here ", at: 100.1)

        #expect(pairing.report == report)
    }

    @available(macOS 13, *)
    @Test(.timeLimit(.minutes(1)))
    func doesNotPairAReportWithoutAKey_ForOtherText() {
        var pairing = SelectionMenuReportPairing()

        pairing.received(Self.report("Other text"), at: 100)
        pairing.menuOpened(selectedText: "Some text", at: 100.1)

        #expect(pairing.report == nil)
    }

    // A report for a menu that never opened, such as on a page with its own right-click menu, mustn't turn up later.
    @available(macOS 13, *)
    @Test(.timeLimit(.minutes(1)), arguments: [(1.9, true), (2, true), (2.1, false)] as [(TimeInterval, Bool)])
    func pairsAReportThatCameBeforeTheMenu_OnlyWithinTwoSeconds(_ gap: TimeInterval, _ pairs: Bool) {
        var pairing = SelectionMenuReportPairing()

        pairing.received(Self.report(), at: 100)
        pairing.menuOpened(selectedText: "Some text", at: 100 + gap)

        #expect((pairing.report != nil) == pairs)
    }

    @available(macOS 13, *)
    @Test(.timeLimit(.minutes(1)), arguments: [(1.9, true), (2, true), (2.1, false)] as [(TimeInterval, Bool)])
    func joinsTheOpenMenu_WithAReportWithinTwoSecondsOfIt(_ gap: TimeInterval, _ joins: Bool) {
        var pairing = SelectionMenuReportPairing()

        pairing.menuOpened(selectedText: "Some text", at: 100)
        pairing.received(Self.report(), at: 100 + gap)

        #expect((pairing.report != nil) == joins)
    }

    // A later menu on the same text that the page sent nothing for, such as after a reload, gets no report.
    @available(macOS 13, *)
    @Test(.timeLimit(.minutes(1)))
    func doesNotReuseAReport_ForALaterMenu() {
        var pairing = SelectionMenuReportPairing()

        pairing.received(Self.report(), at: 100)
        pairing.menuOpened(selectedText: "Some text", at: 100.1)
        pairing.menuOpened(selectedText: "Some text", at: 100.2)

        #expect(pairing.report == nil)
    }

    // The report for a second right-click on the same text can land while the first menu is still the latest.
    @available(macOS 13, *)
    @Test(.timeLimit(.minutes(1)))
    func servesTheNextMenuOnTheSameText_WithAReportThatLandedAfterTheFirst() {
        var pairing = SelectionMenuReportPairing()
        let report = Self.report(actions: ["explain-selection"])

        pairing.menuOpened(selectedText: "Some text", at: 100)
        pairing.received(report, at: 100.5)
        pairing.menuOpened(selectedText: "Some text", at: 101)

        #expect(pairing.report == report)
    }

    @available(macOS 13, *)
    @Test(.timeLimit(.minutes(1)))
    func prefersAMenusOwnReport_ToOneBorrowedFromTheMenuBefore() {
        var pairing = SelectionMenuReportPairing()
        let own = Self.report(actions: [])

        pairing.menuOpened(selectedText: "Some text", at: 100)
        pairing.received(Self.report(actions: ["explain-selection"]), at: 100.5)
        pairing.menuOpened(selectedText: "Some text", at: 101)
        pairing.received(own, at: 101.1)

        #expect(pairing.report == own)
    }

    // Whether the menu's own report came before it or after.
    @available(macOS 13, *)
    @Test(.timeLimit(.minutes(1)), arguments: [true, false])
    func keepsAMenusOwnReport_WhenAnotherLands(_ ownCameFirst: Bool) {
        var pairing = SelectionMenuReportPairing()
        let own = Self.report(actions: ["explain-selection"])

        if ownCameFirst {
            pairing.received(own, at: 100)
            pairing.menuOpened(selectedText: "Some text", at: 100.1)
        } else {
            pairing.menuOpened(selectedText: "Some text", at: 100)
            pairing.received(own, at: 100.1)
        }
        pairing.received(Self.report(actions: []), at: 100.2)

        #expect(pairing.report == own)
    }
}

@Suite("The context menu's Duck.ai submenu")
struct SelectionContextMenuTests {

    fileprivate static let ask = UserText.selectionToolbarAsk
    private static let selectedText = "Some text"

    private let config = MockAIChatConfig()

    init() {
        config.shouldDisplayAnyAIChatFeature = true
        config.shouldDisplaySummarizationMenuItem = true
        config.shouldDisplayTranslationMenuItem = true
        config.shouldDisplaySelectionContextMenuItem = true
    }

    private func makeActions(summarizeLengths: ClosedRange<Int>? = nil) -> SelectionSkillActions {
        let skills = [
            AIChatSkill(name: AIChatBundledSkills.summarizeSelection, label: "Summarize", order: 1, scope: .selection,
                        minLength: summarizeLengths?.lowerBound, maxLength: summarizeLengths?.upperBound, prompt: "Summarize the selected text."),
            AIChatSkill(name: AIChatBundledSkills.translateSelection, label: "Translate", order: 2, scope: .selection,
                        prompt: "Translate the selected text into {language}."),
            AIChatSkill(name: "change-tone-selection", label: "Tone", order: 3, scope: .selection, editable: true, prompt: "Rewrite it in a {tone} tone."),
            AIChatSkill(name: "explain-selection", label: "Explain", order: 4, scope: .selection, prompt: "Explain the selected text."),
        ]
        return SelectionSkillActions(skills: skills, aiChatMenuConfiguration: config, userLanguage: { "en-US" })
    }

    private static func report(_ text: String = selectedText, sourceLanguage: String? = nil, actions: [SelectionAction]) -> SelectionMenuActionsReport {
        SelectionMenuActionsReport(text: text, sourceLanguage: sourceLanguage, actions: actions, selectionType: .text, editable: false, selectedTextKey: nil)
    }

    private func menu(selectedText: String? = selectedText, isOnDuckAI: Bool = false, report: SelectionMenuActionsReport? = nil,
                      actions: SelectionSkillActions? = nil) -> SelectionContextMenu {
        (actions ?? makeActions()).contextMenu(selectedText: selectedText, isOnDuckAI: isOnDuckAI, report: report)
    }

    // The page narrowed Translate's languages: translating into the selection's own isn't offered.
    @available(macOS 13, *)
    @Test(.timeLimit(.minutes(1)))
    func offersAskThenTheReportedActions() {
        let menu = menu(report: Self.report(actions: [
            SelectionAction(id: "explain-selection", options: nil),
            SelectionAction(id: AIChatBundledSkills.translateSelection, options: ["fr", "es"]),
        ]))

        #expect(menu.items.map(\.title) == [Self.ask, "Explain", "Translate"])
        #expect(menu.items.last?.choices.map(\.parameter) == ["es", "fr"])
    }

    @available(macOS 13, *)
    @Test(.timeLimit(.minutes(1)))
    func offersOnlyAsk_WhenThePageReportsNothingFits() {
        #expect(menu(report: Self.report(actions: [])).items.map(\.title) == [Self.ask])
    }

    @available(macOS 13, *)
    @Test(.timeLimit(.minutes(1)))
    func offersNothing_WhenThePagesTextIsAllHidden() {
        #expect(menu(report: Self.report(" \n", actions: [SelectionAction(id: "explain-selection", options: nil)])).items.isEmpty)
    }

    // Without a report, the submenu offers what the separate items did, Translate with every language.
    @available(macOS 13, *)
    @Test(.timeLimit(.minutes(1)))
    func offersTheUsualActions_WithoutAReport() {
        let menu = menu()

        #expect(menu.items.map(\.title) == [Self.ask, "Summarize", "Translate"])
        #expect(menu.items.last?.choices.first?.parameter == "en-US")
        #expect(menu.items.last?.choices.count == 9)
    }

    // Measured on the trimmed text, as the page measures it.
    @available(macOS 13, *)
    @Test(.timeLimit(.minutes(1)), arguments: [
        (499, [SelectionContextMenuTests.ask, "Translate"]),
        (500, [SelectionContextMenuTests.ask, "Summarize", "Translate"]),
        (1499, [SelectionContextMenuTests.ask, "Summarize", "Translate"]),
        (1500, [SelectionContextMenuTests.ask, "Translate"]),
    ] as [(Int, [String])])
    func offersSummarizeWithoutAReport_OnlyWithinItsLengths(_ length: Int, _ expected: [String]) {
        let text = "  \(String(repeating: "x", count: length))\n "

        let menu = menu(selectedText: text, actions: makeActions(summarizeLengths: 500...1499))

        #expect(menu.items.map(\.title) == expected)
    }

    enum Gate: CaseIterable {
        case ask, summarize, translate
    }

    // Reported or not, each action keeps the setting it had as a separate context menu item.
    @available(macOS 13, *)
    @Test(.timeLimit(.minutes(1)), arguments: Gate.allCases)
    func leavesOutAnAction_WhoseSettingIsOff(_ gate: Gate) {
        let removed: String
        switch gate {
        case .ask:
            config.shouldDisplaySelectionContextMenuItem = false
            removed = Self.ask
        case .summarize:
            config.shouldDisplaySummarizationMenuItem = false
            removed = "Summarize"
        case .translate:
            config.shouldDisplayTranslationMenuItem = false
            removed = "Translate"
        }
        let report = Self.report(actions: [
            SelectionAction(id: AIChatBundledSkills.summarizeSelection, options: nil),
            SelectionAction(id: AIChatBundledSkills.translateSelection, options: nil),
            SelectionAction(id: "explain-selection", options: nil),
        ])

        #expect(menu().items.map(\.title) == [Self.ask, "Summarize", "Translate"].filter { $0 != removed })
        #expect(menu(report: report).items.map(\.title) == [Self.ask, "Summarize", "Translate", "Explain"].filter { $0 != removed })
    }

    @available(macOS 13, *)
    @Test(.timeLimit(.minutes(1)))
    func runsOnThePagesText_WhenItReported() {
        let reported = menu(selectedText: "Some hidden text", report: Self.report("Some text", sourceLanguage: "fr", actions: []))
        let unreported = menu(selectedText: "Some hidden text")

        #expect(reported.text == "Some text")
        #expect(reported.sourceLanguage == "fr")
        #expect(unreported.text == "Some hidden text")
        #expect(unreported.sourceLanguage == nil)
    }

    // Duck.ai asks about text its own way.
    @available(macOS 13, *)
    @Test(.timeLimit(.minutes(1)))
    func offersNothing_OnDuckAI() {
        #expect(menu(isOnDuckAI: true).items.isEmpty)
        #expect(menu(isOnDuckAI: true, report: Self.report(actions: [])).items.isEmpty)
    }

    @available(macOS 13, *)
    @Test(.timeLimit(.minutes(1)), arguments: [nil, "", " \n "] as [String?])
    func offersNothing_WithoutASelection(_ selectedText: String?) {
        #expect(menu(selectedText: selectedText).items.isEmpty)
        #expect(menu(selectedText: selectedText, report: Self.report(actions: [])).items.isEmpty)
    }

    // Text in another language has one obvious target, which the page decided.
    @available(macOS 13, *)
    @Test(.timeLimit(.minutes(1)))
    func runsADecidedTranslationStraightAway() throws {
        let menu = menu(report: Self.report(actions: [SelectionAction(id: AIChatBundledSkills.translateSelection, options: nil, parameter: "en-US")]))

        let translate = try #require(menu.items.last)
        #expect(translate.title == "Translate")
        #expect(translate.parameter == "en-US")
        #expect(translate.choices.isEmpty)
    }

    @available(macOS 13, *)
    @Test(.timeLimit(.minutes(1)))
    func nestsAnActionsChoices() throws {
        let menu = menu(report: Self.report(actions: [SelectionAction(id: "change-tone-selection", options: ["Professional", "Casual"])]))

        let tone = try #require(menu.items.last)
        #expect(tone.title == "Tone")
        #expect(tone.choices.map(\.parameter) == ["Professional", "Casual"])
    }

    // An item whose choices the page narrowed to none would open an empty submenu.
    @available(macOS 13, *)
    @Test(.timeLimit(.minutes(1)))
    func leavesOutAnAction_WithNoChoicesLeft() {
        let menu = menu(report: Self.report(actions: [
            SelectionAction(id: "explain-selection", options: nil),
            SelectionAction(id: AIChatBundledSkills.translateSelection, options: ["xx-XX"]),
        ]))

        #expect(menu.items.map(\.title) == [Self.ask, "Explain"])
    }
}
