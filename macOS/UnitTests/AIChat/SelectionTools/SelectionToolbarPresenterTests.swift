//
//  SelectionToolbarPresenterTests.swift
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
import AppKit
import Combine
import DDGNavigation
import FeatureFlags_macOS
import Foundation
@_spi(Testing) import PixelKit
import PrivacyConfig
import PrivacyConfigTestsUtils
import SwiftUI
import Testing
import WebKit
@testable import DuckDuckGo_Privacy_Browser

/// Drives the presenter as the page and the user would, through an off-screen window it never orders front, and
/// checks what the toolbar shows and where.
@MainActor
@Suite("Selection toolbar presenter")
final class SelectionToolbarPresenterTests {

    private nonisolated static let page = URL(string: "https://example.com/article")!

    private let host = SelectionToolbarHostMock()
    private let tab = SelectionToolsTabExtensionMock()
    private let otherTab = SelectionToolsTabExtensionMock()
    private let window = DisplayScaleWindow(contentRect: NSRect(x: 0, y: 0, width: 800, height: 600), styleMask: [.titled], backing: .buffered,
                                            defer: true)
    private let webView = WebView(frame: NSRect(x: 0, y: 0, width: 800, height: 600), featureFlagger: MockFeatureFlagger(),
                                  privacyConfig: MockPrivacyConfiguration())
    private let aiChatConfig = MockAIChatConfig()
    private var config = SelectionToolsConfig(availability: .toolbar, askAvailable: true, startCollapsed: false, maxVisibleActions: 5)
    private var now: TimeInterval = 100
    private var performed: [(request: SelectionSkillRequest, text: String, url: URL?, title: String?)] = []
    private var hiddenEverywhere = 0
    private var settingsOpened = 0
    private let pixelKit = PixelKitMock()
    private lazy var presenter = makePresenter()

    init() {
        window.isReleasedWhenClosed = false
        window.contentView?.addSubview(webView)
        aiChatConfig.shouldDisplayAnyAIChatFeature = true
        aiChatConfig.shouldDisplaySummarizationMenuItem = true
        aiChatConfig.shouldDisplayTranslationMenuItem = true
        aiChatConfig.shouldDisplaySelectionContextMenuItem = true
    }

    deinit {
        // Swift Testing releases the suite off the main thread, and AppKit's objects must go on it.
        let appKitObjects: [AnyObject] = [window, webView]
        DispatchQueue.main.async { withExtendedLifetime(appKitObjects) {} }
    }

    // MARK: - Showing

    @available(macOS 13, *)
    @Test(.timeLimit(.minutes(1)))
    func showsTheToolbarAboveTheSelection() throws {
        bind()

        report(selection(top: 300))

        let model = try #require(host.shown.last)
        #expect(!model.isCollapsed)
        #expect(model.visibleActions.map(\.actionID) == ["explain-selection"])
        #expect(host.placements.last == .some(CGPoint(x: 100, y: 300 - 8 - 36)))
    }

    @available(macOS 13, *)
    @Test(.timeLimit(.minutes(1)))
    func showsTheChip_WhenTheExpandedSettingIsOff() throws {
        config = SelectionToolsConfig(availability: .toolbar, askAvailable: true, startCollapsed: true, maxVisibleActions: 5)
        bind()

        report(selection())

        #expect(try #require(host.shown.last).isCollapsed)
    }

    @available(macOS 13, *)
    @Test(.timeLimit(.minutes(1)))
    func showsNothing_WhenTheToolbarIsOff() {
        config = SelectionToolsConfig(availability: .contextMenuOnly, askAvailable: true, startCollapsed: false, maxVisibleActions: 5)
        bind()

        report(selection())

        #expect(host.shown.isEmpty)
    }

    @available(macOS 13, *)
    @Test(.timeLimit(.minutes(1)))
    func showsNothing_WithoutAskOrAnAction() {
        config = SelectionToolsConfig(availability: .toolbar, askAvailable: false, startCollapsed: false, maxVisibleActions: 5)
        bind()

        report(selection(actions: []))

        #expect(host.shown.isEmpty)
    }

    // The same selection reported again (a Shift key-up, say) keeps the toolbar as it is.
    @available(macOS 13, *)
    @Test(.timeLimit(.minutes(1)))
    func keepsTheToolbar_ForTheSameSelectionReportedAgain() throws {
        bind()
        report(selection(top: 300))
        let model = try #require(host.shown.last)
        model.expand()

        report(selection(top: 200))

        #expect(host.shown.count == 1)
        #expect(host.placements.last == .some(CGPoint(x: 100, y: 200 - 8 - 36)))
    }

    @available(macOS 13, *)
    @Test(.timeLimit(.minutes(1)))
    func replacesTheToolbar_ForAnotherSelection() {
        bind()
        report(selection(text: "First"))

        report(selection(text: "Second"))

        #expect(host.shown.map(\.text) == ["First", "Second"])
    }

    // MARK: - Moving

    @available(macOS 13, *)
    @Test(.timeLimit(.minutes(1)))
    func followsTheSelection_KeepingItsSide() {
        bind()
        report(selection(top: 300))

        // Above no longer fits, and the toolbar goes rather than jumping below the text.
        tab.send(.moved(SelectionRect(left: 100, top: 30, right: 200, bottom: 50), devicePixelRatio: 2, occluded: false))
        #expect(host.placements.last == .some(nil))

        tab.send(.moved(SelectionRect(left: 100, top: 200, right: 200, bottom: 220), devicePixelRatio: 2, occluded: false))
        #expect(host.placements.last == .some(CGPoint(x: 100, y: 200 - 8 - 36)))
    }

    @available(macOS 13, *)
    @Test(.timeLimit(.minutes(1)))
    func hidesWhileThePageCoversTheSelection() {
        bind()
        report(selection(top: 300))

        tab.send(.moved(SelectionRect(left: 100, top: 300, right: 200, bottom: 320), devicePixelRatio: 2, occluded: true))

        #expect(host.placements.last == .some(nil))
    }

    // Reports can arrive out of order: a move that lands after the selection went doesn't bring it back.
    @available(macOS 13, *)
    @Test(.timeLimit(.minutes(1)))
    func staysCleared_WhenALateMoveArrives() {
        bind()
        report(selection(top: 300))
        tab.send(.cleared)
        let placements = host.placements.count

        tab.send(.moved(SelectionRect(left: 100, top: 200, right: 200, bottom: 220), devicePixelRatio: 2, occluded: false))

        #expect(host.isHidden)
        #expect(host.placements.count == placements)
    }

    @available(macOS 13, *)
    @Test(.timeLimit(.minutes(1)))
    func hidesWhilePinchZoomed() {
        bind()
        report(selection(top: 300))

        webView.magnification = 2
        #expect(host.placements.last == .some(nil))

        webView.magnification = 1
        #expect(host.placements.last == .some(CGPoint(x: 100, y: 300 - 8 - 36)))
    }

    @available(macOS 13, *)
    @Test(.timeLimit(.minutes(1)))
    func scalesTheSelectionByThePageZoom() {
        webView.pageZoom = 1.5
        bind()

        report(selection(top: 200))

        #expect(host.placements.last == .some(CGPoint(x: 150, y: 300 - 8 - 36)))
    }

    // The page reports where its selection is only when it scrolls or resizes, and moving the window to a display of
    // another scale does neither. The chip growing on hover places the toolbar again before the page says anything.
    @available(macOS 13, *)
    @Test(.timeLimit(.minutes(1)))
    func staysOverTheSelection_WhenTheWindowMovesToADisplayOfAnotherScale() {
        bind()
        report(selection(top: 300))
        #expect(host.placements.last == .some(CGPoint(x: 100, y: 300 - 8 - 36)))

        window.scale = 1
        host.onSizeChange?()

        #expect(host.placements.last == .some(CGPoint(x: 100, y: 300 - 8 - 36)))
    }

    // MARK: - Context menu

    @available(macOS 13, *)
    @Test(.timeLimit(.minutes(1)))
    func stepsAsideForTheContextMenu_AndComesBackAsTheChip() throws {
        bind()
        report(selection())

        openContextMenu()
        #expect(host.isHidden)

        closeContextMenu()
        #expect(host.shown.count == 2)
        #expect(try #require(host.shown.last).isCollapsed)
        #expect(!host.isHidden)
    }

    @available(macOS 13, *)
    @Test(.timeLimit(.minutes(1)))
    func showsTheContextMenusSelection_OnceTheMenuCloses() throws {
        bind()

        report(selection(text: "Right-clicked"), forContextMenu: true)
        #expect(host.shown.isEmpty)
        openContextMenu()
        #expect(host.shown.isEmpty)

        closeContextMenu()
        let model = try #require(host.shown.last)
        #expect(model.text == "Right-clicked")
        #expect(model.isCollapsed)
    }

    @available(macOS 13, *)
    @Test(.timeLimit(.minutes(1)))
    func waitsForTheMenu_WhenASelectionIsReportedWhileItsOpen() {
        bind()
        openContextMenu()

        report(selection())

        #expect(host.shown.isEmpty)
    }

    // MARK: - Tabs

    @available(macOS 13, *)
    @Test(.timeLimit(.minutes(1)), arguments: [true, false])
    func hidesOnTabSwitch_AndComesBackAsItWas(collapsed: Bool) throws {
        bind()
        report(selection(text: "Kept"))
        if collapsed {
            try #require(host.shown.last).run(try #require(host.shown.last?.visibleActions.first))
        }
        #expect(try #require(host.shown.last).isCollapsed == collapsed)
        tab.selection = selection(text: "Kept")

        presenter.bind(selectionTools: otherTab, webView: webView, pageTitle: { "Other" })
        #expect(host.isHidden)

        bind()
        let model = try #require(host.shown.last)
        #expect(model.text == "Kept")
        #expect(model.isCollapsed == collapsed)
        #expect(!host.isHidden)
    }

    // Another tab can take over while the menu is open, and the presenter then never hears that menu close.
    @available(macOS 13, *)
    @Test(.timeLimit(.minutes(1)))
    func comesBackAsTheChip_AfterATabSwitchWhileWaitingForTheMenu() throws {
        bind()
        report(selection(text: "Kept"))
        tab.selection = selection(text: "Kept")
        openContextMenu()

        presenter.bind(selectionTools: otherTab, webView: webView, pageTitle: { "Other" })
        closeContextMenu()
        #expect(host.isHidden)

        bind()
        let model = try #require(host.shown.last)
        #expect(model.text == "Kept")
        #expect(model.isCollapsed)
        #expect(!host.isHidden)
    }

    @available(macOS 13, *)
    @Test(.timeLimit(.minutes(1)))
    func staysHidden_ForATabThatHadNoToolbar() {
        bind()
        presenter.bind(selectionTools: otherTab, webView: webView, pageTitle: { "Other" })
        otherTab.selection = selection()

        bind()
        presenter.bind(selectionTools: otherTab, webView: webView, pageTitle: { "Other" })

        #expect(host.shown.isEmpty)
    }

    @available(macOS 13, *)
    @Test(.timeLimit(.minutes(1)))
    func ignoresATabsReports_AfterAnotherTabTakesOver() {
        bind()
        presenter.bind(selectionTools: otherTab, webView: webView, pageTitle: { "Other" })

        report(selection())

        #expect(host.shown.isEmpty)
    }

    // MARK: - Actions

    @available(macOS 13, *)
    @Test(.timeLimit(.minutes(1)))
    func runsAnActionOnTheTabsPage_ThenShowsTheChip() throws {
        bind()
        report(selection(text: "Selected words"))
        let model = try #require(host.shown.last)

        model.run(try #require(model.visibleActions.first))

        #expect(performed.count == 1)
        #expect(performed.first?.request == .skill(name: "explain-selection", prompt: "Explain the selected text. Reply in English."))
        #expect(performed.first?.text == "Selected words")
        #expect(performed.first?.url == Self.page)
        #expect(performed.first?.title == "Example")
        #expect(model.isCollapsed)
        #expect(model.isSentShown)
    }

    // The tab's URL moves on as soon as a navigation starts, before the selection goes with the page.
    @available(macOS 13, *)
    @Test(.timeLimit(.minutes(1)))
    func citesThePageThatReportedTheSelection() throws {
        bind()
        let reportingPage = URL(string: "https://reporting.example/page")!
        report(selection(page: reportingPage))

        try #require(host.shown.last).ask()

        #expect(performed.map { $0.url } == [reportingPage])
    }

    @available(macOS 13, *)
    @Test(.timeLimit(.minutes(1)))
    func asks() throws {
        bind()
        report(selection())

        try #require(host.shown.last).ask()

        #expect(performed.map { $0.request } == [.ask])
    }

    // A page could slide the toolbar under a click the user meant for something else.
    @available(macOS 13, *)
    @Test(.timeLimit(.minutes(1)))
    func ignoresClicksRightAfterShowing() throws {
        bind()
        report(selection(), advancingPastClickGuard: false)

        try #require(host.shown.last).ask()

        #expect(performed.isEmpty)
    }

    @available(macOS 13, *)
    @Test(.timeLimit(.minutes(1)))
    func hidesTheToolsEverywhere() throws {
        bind()
        report(selection())

        try #require(host.shown.last).hideTools()

        #expect(hiddenEverywhere == 1)
        #expect(host.isHidden)
    }

    @available(macOS 13, *)
    @Test(.timeLimit(.minutes(1)))
    func opensAISettings() throws {
        bind()
        report(selection())

        try #require(host.shown.last).openSettings()

        #expect(settingsOpened == 1)
        #expect(host.isHidden)
    }

    // MARK: - Dismissing

    @available(macOS 13, *)
    @Test(.timeLimit(.minutes(1)))
    func hidesForTheSelectionOnly_WhenDismissed() throws {
        bind()
        report(selection(id: 1))

        try #require(host.shown.last).dismiss()

        #expect(host.isHidden)
        #expect(hiddenEverywhere == 0)
    }

    // The page clears its report on any click, even one that keeps the selection, then reports the selection again.
    @available(macOS 13, *)
    @Test(.timeLimit(.minutes(1)), arguments: [false, true])
    func staysHidden_WhenTheDismissedSelectionIsReportedAgain(afterAClear: Bool) throws {
        bind()
        report(selection(id: 1))
        try #require(host.shown.last).dismiss()
        if afterAClear {
            tab.send(.cleared)
        }

        report(selection(id: 1))

        #expect(host.shown.count == 1)
        #expect(host.isHidden)
    }

    @available(macOS 13, *)
    @Test(.timeLimit(.minutes(1)))
    func staysHidden_WhenTheContextMenuOpensOnTheDismissedSelection() throws {
        bind()
        report(selection(id: 1))
        try #require(host.shown.last).dismiss()

        report(selection(id: 1), forContextMenu: true)
        openContextMenu()
        closeContextMenu()

        #expect(host.shown.count == 1)
        #expect(host.isHidden)
    }

    @available(macOS 13, *)
    @Test(.timeLimit(.minutes(1)))
    func staysHiddenForTheDismissedSelection_AfterATabSwitch() throws {
        bind()
        report(selection(id: 1))
        tab.selection = selection(id: 1)
        try #require(host.shown.last).dismiss()

        presenter.bind(selectionTools: otherTab, webView: webView, pageTitle: { "Other" })
        bind()
        #expect(host.isHidden)

        report(selection(id: 1))
        #expect(host.shown.count == 1)
        #expect(host.isHidden)
    }

    @available(macOS 13, *)
    @Test(.timeLimit(.minutes(1)))
    func staysHidden_WhenTheDismissedSelectionHadMoved() throws {
        bind()
        report(selection(id: 1))
        tab.send(.moved(SelectionRect(left: 100, top: 200, right: 200, bottom: 220), devicePixelRatio: 2, occluded: false))
        now += SelectionToolbarClickGuard.delay
        try #require(host.shown.last).dismiss()

        report(selection(top: 200, id: 1))

        #expect(host.shown.count == 1)
        #expect(host.isHidden)
    }

    // The same text selected again gets a new id, and without an id the page can't say it's the same selection.
    @available(macOS 13, *)
    @Test(.timeLimit(.minutes(1)), arguments: [
        (dismissed: 1, reported: 2),
        (dismissed: 1, reported: nil),
        (dismissed: nil, reported: nil),
    ] as [(dismissed: Int?, reported: Int?)])
    func comesBack_UnlessThePageSaysItsTheDismissedSelection(dismissed: Int?, reported: Int?) throws {
        bind()
        report(selection(id: dismissed))
        try #require(host.shown.last).dismiss()

        report(selection(id: reported))

        #expect(host.shown.count == 2)
        #expect(!host.isHidden)
    }

    // Each page counts its ids on its own.
    @available(macOS 13, *)
    @Test(.timeLimit(.minutes(1)))
    func showsInAnotherTab_ForASelectionWithTheDismissedID() throws {
        bind()
        report(selection(id: 1))
        try #require(host.shown.last).dismiss()

        presenter.bind(selectionTools: otherTab, webView: webView, pageTitle: { "Other" })
        otherTab.send(.toolbarRequested(selection(id: 1), forContextMenu: false))

        #expect(host.shown.count == 2)
        #expect(!host.isHidden)
    }

    // A pinned tab can be selected in two windows, each with its own toolbar. A scroll places the toolbar again.
    @available(macOS 13, *)
    @Test(.timeLimit(.minutes(1)), arguments: [1, nil] as [Int?])
    func hidesInEveryWindowShowingTheTab(id: Int?) throws {
        let otherHost = SelectionToolbarHostMock()
        let otherPresenter = makePresenter(host: otherHost)
        bind()
        otherPresenter.bind(selectionTools: tab, webView: webView, pageTitle: { "Example" })
        report(selection(id: id))
        try #require(!otherHost.isHidden)

        try #require(host.shown.last).dismiss()
        tab.send(.moved(SelectionRect(left: 100, top: 200, right: 200, bottom: 220), devicePixelRatio: 2, occluded: false))

        #expect(host.isHidden)
        #expect(otherHost.isHidden)
        #expect(pixelKit.actualFireCalls.filter { $0.pixel.name.contains("dismissed") }.count == 1)
    }

    // MARK: - Pixels

    @available(macOS 13, *)
    @Test(.timeLimit(.minutes(1)))
    func countsANewSelectionOnce() {
        bind()

        report(selection())

        let parameters = ["state": "expanded", "selection_type": "text", "editable": "false"]
        #expect(sent == [Sent(Self.shown, parameters, .daily), Sent(Self.shown, parameters, .sample(percentage: 1))])
    }

    // Past the once-a-second limit, so only the selection being the same keeps it from counting.
    @available(macOS 13, *)
    @Test(.timeLimit(.minutes(1)))
    func doesNotCountTheSameSelectionReportedAgain() {
        bind()
        report(selection(top: 300))
        now += 1

        report(selection(top: 200))

        #expect(showings == 1)
    }

    @available(macOS 13, *)
    @Test(.timeLimit(.minutes(1)))
    func doesNotCountAgain_WhenTheChipExpands() throws {
        config = SelectionToolsConfig(availability: .toolbar, askAvailable: true, startCollapsed: true, maxVisibleActions: 5)
        bind()
        report(selection())
        now += 1

        try #require(host.shown.last).expand()

        #expect(showings == 1)
        #expect(sent.first?.parameters["state"] == "collapsed")
    }

    @available(macOS 13, *)
    @Test(.timeLimit(.minutes(1)))
    func doesNotCountAgain_WhenItComesBackAfterTheContextMenu() {
        bind()
        report(selection())
        now += 1

        openContextMenu()
        closeContextMenu()

        #expect(host.shown.count == 2)
        #expect(showings == 1)
    }

    @available(macOS 13, *)
    @Test(.timeLimit(.minutes(1)))
    func doesNotCountAgain_WhenItComesBackAfterATabSwitch() {
        bind()
        report(selection(text: "Kept"))
        tab.selection = selection(text: "Kept")
        now += 1

        presenter.bind(selectionTools: otherTab, webView: webView, pageTitle: { "Other" })
        bind()

        #expect(host.shown.count == 2)
        #expect(showings == 1)
    }

    // Without an id the toolbar comes back for the selection it was dismissed on.
    @available(macOS 13, *)
    @Test(.timeLimit(.minutes(1)))
    func doesNotCountAgain_WhenItComesBackAfterADismissal() throws {
        bind()
        report(selection())
        now += 1
        try #require(host.shown.last).dismiss()

        report(selection())

        #expect(host.shown.count == 2)
        #expect(showings == 1)
    }

    @available(macOS 13, *)
    @Test(.timeLimit(.minutes(1)))
    func countsAgain_AfterTheSelectionWasClearedAndMadeAgain() {
        bind()
        report(selection())
        tab.send(.cleared)
        now += 1

        report(selection())

        #expect(showings == 2)
    }

    @available(macOS 13, *)
    @Test(.timeLimit(.minutes(1)))
    func countsTheContextMenusSelection_AsCollapsed_WhenItFirstShowsAfterTheMenu() {
        bind()
        report(selection(), forContextMenu: true)
        openContextMenu()
        #expect(sent.isEmpty)

        closeContextMenu()

        #expect(showings == 1)
        #expect(sent.first?.parameters["state"] == "collapsed")
    }

    @available(macOS 13, *)
    @Test(.timeLimit(.minutes(1)))
    func sendsAToolbarAction() throws {
        bind()
        report(selection())
        let model = try #require(host.shown.last)

        model.run(try #require(model.visibleActions.first))

        #expect(sentAfterShowing == [Sent(Self.action, ["surface": "toolbar", "placement": "toolbar", "action": "explain-selection",
                                                         "state": "expanded", "selection_type": "text", "editable": "false"], .dailyAndCount)])
    }

    // Only Ask fits beside the chip, so the action is in the "More" menu.
    @available(macOS 13, *)
    @Test(.timeLimit(.minutes(1)))
    func sendsAnOverflowActionReachedThroughTheChip() throws {
        config = SelectionToolsConfig(availability: .toolbar, askAvailable: true, startCollapsed: true, maxVisibleActions: 1)
        bind()
        report(selection(maxVisibleActions: 1))
        let model = try #require(host.shown.last)
        model.expand()

        model.run(try #require(model.overflowActions.first))

        #expect(sentAfterShowing.map(\.parameters) == [["surface": "toolbar", "placement": "overflow", "action": "explain-selection",
                                                         "state": "collapsed", "selection_type": "text", "editable": "false"]])
    }

    @available(macOS 13, *)
    @Test(.timeLimit(.minutes(1)))
    func sendsAsk() throws {
        bind()
        report(selection())

        try #require(host.shown.last).ask()

        #expect(sentAfterShowing.map(\.parameters) == [["surface": "toolbar", "placement": "toolbar", "action": "ask", "state": "expanded",
                                                         "selection_type": "text", "editable": "false"]])
    }

    @available(macOS 13, *)
    @Test(.timeLimit(.minutes(1)))
    func sendsNothing_ForAClickTheGuardIgnores() throws {
        bind()
        report(selection(), advancingPastClickGuard: false)

        try #require(host.shown.last).ask()

        #expect(sentAfterShowing.isEmpty)
    }

    @available(macOS 13, *)
    @Test(.timeLimit(.minutes(1)), arguments: [
        (startCollapsed: false, state: "expanded"),
        (startCollapsed: true, state: "collapsed"),
    ])
    func sendsDismissed_WithHowTheUserReachedTheToolbar(startCollapsed: Bool, state: String) throws {
        config = SelectionToolsConfig(availability: .toolbar, askAvailable: true, startCollapsed: startCollapsed, maxVisibleActions: 5)
        bind()
        report(selection())
        let model = try #require(host.shown.last)
        model.expand()

        model.dismiss()

        #expect(sentAfterShowing == [Sent("aichat_selection-tools_dismissed_macos", ["state": state, "selection_type": "text", "editable": "false"],
                                          .dailyAndCount)])
    }

    // Hiding the tools turns the setting off, which the setting pixel counts too.
    @available(macOS 13, *)
    @Test(.timeLimit(.minutes(1)))
    func sendsHide_ThenTheSettingTurnedOff() throws {
        bind()
        report(selection())

        try #require(host.shown.last).hideTools()

        #expect(sentAfterShowing == [Sent("aichat_selection-tools_overflow_item_macos", ["item": "hide"], .dailyAndCount),
                                     Sent("aichat_selection-tools_setting_changed_macos", ["setting": "show", "enabled": "false"], .standard)])
    }

    @available(macOS 13, *)
    @Test(.timeLimit(.minutes(1)))
    func sendsOpenSettings() throws {
        bind()
        report(selection())

        try #require(host.shown.last).openSettings()

        #expect(sentAfterShowing == [Sent("aichat_selection-tools_overflow_item_macos", ["item": "settings"], .dailyAndCount)])
    }

    // MARK: - Helpers

    private static let shown = "aichat_selection-tools_shown_macos"
    private static let action = "aichat_selection-tools_action_macos"

    private struct Sent: Equatable {
        let name: String
        let parameters: [String: String]
        let frequency: PixelKit.Frequency

        init(_ name: String, _ parameters: [String: String], _ frequency: PixelKit.Frequency) {
            self.name = name
            self.parameters = parameters
            self.frequency = frequency
        }
    }

    private var sent: [Sent] {
        pixelKit.actualFireCalls.map { Sent($0.pixel.name, $0.pixel.parameters ?? [:], $0.frequency) }
    }

    private var sentAfterShowing: [Sent] {
        sent.filter { $0.name != Self.shown }
    }

    /// Each counted showing sends a daily and a sampled copy.
    private var showings: Int {
        sent.filter { $0.name == Self.shown && $0.frequency == .daily }.count
    }

    private func makePresenter(host: SelectionToolbarHostMock? = nil) -> SelectionToolbarPresenter {
        let host = host ?? self.host
        let skillActions = SelectionSkillActions(skills: [AIChatSkill(name: "explain-selection", label: "Explain", order: 1, scope: .selection,
                                                                      prompt: "Explain the selected text.")],
                                                 aiChatMenuConfiguration: aiChatConfig,
                                                 userLanguage: { "en-US" })
        return SelectionToolbarPresenter(makeHost: { [host] in host },
                                         config: { [unowned self] _ in config },
                                         skillActions: skillActions,
                                         perform: { [unowned self] request, text, url, title in performed.append((request, text, url, title)) },
                                         hideToolsEverywhere: { [unowned self] in hiddenEverywhere += 1 },
                                         openSettings: { [unowned self] in settingsOpened += 1 },
                                         hostWindow: { [window] in window },
                                         clickGuard: SelectionToolbarClickGuard(now: { [unowned self] in now }),
                                         schedule: { _, _ in AnyCancellable {} },
                                         pixels: SelectionToolsPixels(pixelFiring: pixelKit, userLanguage: { "en-US" }, now: { [unowned self] in now }))
    }

    private func bind() {
        presenter.bind(selectionTools: tab, webView: webView, pageTitle: { "Example" })
    }

    private func report(_ selection: SelectionToolbarSelection, forContextMenu: Bool = false, advancingPastClickGuard: Bool = true) {
        tab.send(.toolbarRequested(selection, forContextMenu: forContextMenu))
        if advancingPastClickGuard {
            now += SelectionToolbarClickGuard.delay
        }
    }

    private func openContextMenu() {
        let event = NSEvent.mouseEvent(with: .rightMouseDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0,
                                       context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!
        webView.willOpenMenu(NSMenu(), with: event)
    }

    private func closeContextMenu() {
        webView.didCloseMenu(NSMenu(), with: nil)
    }

    /// A selection at `top` CSS pixels, with the device pixel ratio the page reports for the window's display and zoom.
    private func selection(text: String = "Some text",
                           top: Double = 300,
                           actions: [SelectionAction] = [SelectionAction(id: "explain-selection", options: nil)],
                           maxVisibleActions: Int = 5,
                           page: URL = SelectionToolbarPresenterTests.page,
                           id: Int? = nil) -> SelectionToolbarSelection {
        SelectionToolbarSelection(text: text, editable: false, sourceLanguage: nil, actions: actions,
                                  rect: SelectionRect(left: 100, top: top, right: 200, bottom: top + 20),
                                  devicePixelRatio: window.backingScaleFactor * webView.pageZoom, maxVisibleActions: maxVisibleActions,
                                  selectionType: .text, pageURL: page, selectionID: id)
    }
}

/// Stands in for moving the window between displays, which a test can't do.
private final class DisplayScaleWindow: NSWindow {
    var scale: CGFloat = 2
    override var backingScaleFactor: CGFloat { scale }
}

@MainActor
private final class SelectionToolbarHostMock: SelectionToolbarHosting {
    var onSizeChange: (() -> Void)?
    let toolbarSize = CGSize(width: 200, height: 36)
    private(set) var shown: [SelectionToolbarViewModel] = []
    /// `nil` for a placement that hides the toolbar.
    private(set) var placements: [CGPoint?] = []
    private(set) var isHidden = true

    func show(_ model: SelectionToolbarViewModel) {
        shown.append(model)
    }

    func place(at topLeft: CGPoint?, in webView: NSView) {
        placements.append(topLeft)
        isHidden = topLeft == nil
    }

    func hide() {
        isHidden = true
    }
}

private final class SelectionToolsTabExtensionMock: SelectionToolsTabExtensionProtocol {
    var selection: SelectionToolbarSelection?
    var toolbarHiddenForTab: Bool?
    var countedSelection: SelectionToolbarSelection?
    var dismissedSelectionID: Int?
    private let subject = PassthroughSubject<SelectionToolsEvent, Never>()

    var eventPublisher: AnyPublisher<SelectionToolsEvent, Never> {
        subject.eraseToAnyPublisher()
    }

    func send(_ event: SelectionToolsEvent) {
        subject.send(event)
    }

    func dismissToolbar(forSelectionID selectionID: Int?) {
        dismissedSelectionID = selectionID
        toolbarHiddenForTab = nil
        subject.send(.dismissed)
    }
}

/// The panel host's conversion to screen coordinates, in a window it never orders front.
@MainActor
@Suite("Selection toolbar screen frame")
struct SelectionToolbarScreenFrameTests {

    private final class FlippedView: NSView {
        override var isFlipped: Bool { true }
    }

    @available(macOS 13, *)
    @Test(.timeLimit(.minutes(1)), arguments: [false, true])
    func placesTheToolbarFromTheViewsTopLeft(flipped: Bool) throws {
        let window = NSWindow(contentRect: NSRect(x: 100, y: 200, width: 800, height: 600), styleMask: [.borderless], backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        let view = flipped ? FlippedView(frame: NSRect(x: 0, y: 0, width: 800, height: 600)) : NSView(frame: NSRect(x: 0, y: 0, width: 800, height: 600))
        window.contentView?.addSubview(view)

        let frame = try #require(SelectionToolbarPanelHost.screenFrame(topLeft: CGPoint(x: 10, y: 20), size: CGSize(width: 200, height: 36), in: view))

        // y up: the window's top is at 800, the toolbar's top 20 below it.
        #expect(frame == NSRect(x: 110, y: 800 - 20 - 36, width: 200, height: 36))
        withExtendedLifetime(window) {}
    }
}

/// The view that reports the pointer over the toolbar, its buttons and its menu rows, in a window it never orders front.
@MainActor
@Suite("Selection toolbar hover area")
final class SelectionToolbarHoverAreaTests {

    private let window = NSWindow(contentRect: NSRect(x: 100, y: 200, width: 400, height: 36), styleMask: [.borderless], backing: .buffered, defer: true)
    private let view = SelectionToolbarHoverArea.HoverView(frame: NSRect(x: 0, y: 0, width: 366, height: 36))
    private var reports: [Bool] = []

    init() {
        window.isReleasedWhenClosed = false
        window.contentView?.addSubview(view)
        view.onHover = { [unowned self] in reports.append($0) }
    }

    // After an action the toolbar shrinks to the chip around the still pointer. A report of the pointer entering
    // there, as AppKit makes for a tracking area added under it, isn't the pointer coming back.
    @available(macOS 13, *)
    @Test(.timeLimit(.minutes(1)))
    func reportsAnEntry_OnlyAfterThePointerLeft() {
        view.mouseEntered(with: Self.event(.mouseEntered, at: NSPoint(x: 60, y: 18)))
        view.setFrameSize(NSSize(width: 152.5, height: 36))
        view.mouseEntered(with: Self.event(.mouseEntered, at: NSPoint(x: 60, y: 18)))

        #expect(reports == [true])

        view.mouseExited(with: Self.event(.mouseExited, at: NSPoint(x: 200, y: 18)))
        view.mouseEntered(with: Self.event(.mouseEntered, at: NSPoint(x: 60, y: 18)))

        #expect(reports == [true, false, true])
    }

    // Closing the toolbar hides its panel under the pointer, which AppKit doesn't report as the pointer leaving.
    @available(macOS 13, *)
    @Test(.timeLimit(.minutes(1)))
    func reportsThePointerLeavingOnce_WhenThePanelHidesUnderIt_AndItsNextEntry() {
        let hostingView = SelectionToolbarHostingView(rootView: EmptyView())
        hostingView.frame = NSRect(x: 0, y: 0, width: 400, height: 36)
        let container = NSView(frame: hostingView.bounds)
        hostingView.addSubview(container)
        container.addSubview(view)
        window.contentView?.addSubview(hostingView)
        view.mouseEntered(with: Self.event(.mouseEntered, at: NSPoint(x: 60, y: 18)))

        hostingView.pointerDidLeave()
        hostingView.pointerDidLeave()

        #expect(reports == [true, false])

        view.mouseEntered(with: Self.event(.mouseEntered, at: NSPoint(x: 60, y: 18)))

        #expect(reports == [true, false, true])
    }

    // A report of the pointer leaving from where it still is, and coming back.
    @available(macOS 13, *)
    @Test(.timeLimit(.minutes(1)))
    func ignoresALeaveWhileThePointerIsStillOver() {
        view.mouseEntered(with: Self.event(.mouseEntered, at: NSPoint(x: 60, y: 18)))
        view.mouseExited(with: Self.event(.mouseExited, at: NSPoint(x: 60, y: 18)))
        view.mouseEntered(with: Self.event(.mouseEntered, at: NSPoint(x: 60, y: 18)))

        #expect(reports == [true])
    }

    private static func event(_ type: NSEvent.EventType, at locationInWindow: NSPoint) -> NSEvent {
        NSEvent.enterExitEvent(with: type, location: locationInWindow, modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil,
                               eventNumber: 0, trackingNumber: 0, userData: nil)!
    }
}
