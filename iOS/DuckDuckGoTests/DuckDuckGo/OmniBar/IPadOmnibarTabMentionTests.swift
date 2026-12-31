//
//  IPadOmnibarTabMentionTests.swift
//  DuckDuckGo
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
import AppStatistics
import Combine
import FeatureFlags_iOS
import UIKit
import XCTest
@testable import DuckDuckGo

@MainActor
final class IPadOmnibarTabMentionTests: XCTestCase {

    private var controller: DefaultOmniBarViewController!
    private var view: DefaultOmniBarView!
    private var window: UIWindow!
    private var delegate: MockOmniBarDelegate!
    private var newTab: Tab!
    private var openTabs: [Tab] = []
    private var tabsChanged: PassthroughSubject<[Tab], Never>!
    private var suggestions: [MultiTabMentionController.Suggestion]?

    override func setUp() async throws {
        try await super.setUp()
        tabsChanged = PassthroughSubject()
        openTabs = [page("Wikipedia"), page("Weather"), page("Secret", fire: true)]
        try makeController()
    }

    override func tearDown() async throws {
        window.isHidden = true
        window = nil
        controller = nil
        view = nil
        delegate = nil
        newTab = nil
        openTabs = []
        tabsChanged = nil
        suggestions = nil
        UnifiedToggleInputFeature.resolve(using: MockFeatureFlagger())
        try await super.tearDown()
    }

    // MARK: - Opening and choosing

    func testTypingAnAtSignListsTabsAndMoreTextFiltersThem() async {
        await type("Compare @")
        XCTAssertEqual(titles, ["Wikipedia", "Weather"])
        XCTAssertTrue(controller.isTabMentionListOpen)

        await type("Compare @wiki")
        XCTAssertEqual(titles, ["Wikipedia"])

        await type("Compare @nothing")
        XCTAssertNil(suggestions)
        XCTAssertFalse(controller.isTabMentionListOpen)
    }

    func testChoosingATabAddsItsChipRemovesTheMentionAndKeepsTheInputOpen() async throws {
        await type("Compare @wiki")

        controller.selectTabMention(try XCTUnwrap(suggestions?.first?.candidate))

        XCTAssertEqual(attachedTitles, ["Wikipedia"])
        XCTAssertEqual(view.aiChatTextView.text, "Compare ")
        XCTAssertEqual(newTab.iPadOmnibarDraft.text, "Compare ")
        XCTAssertNil(suggestions)
        XCTAssertTrue(view.isSearchAreaExpanded)
        XCTAssertTrue(view.aiChatTextView.isFirstResponder)

        await type("Compare @")
        XCTAssertEqual(titles, ["Weather"])
    }

    func testReachingTheLimitDisablesTheRemainingTabs() async throws {
        let limit = AIChatSettings().aiChatAttachMoreTabsLimit
        openTabs = (0...limit).map { page("Page \($0)") }
        for _ in 0..<limit {
            await type("@")
            XCTAssertEqual(suggestions?.first?.isEnabled, true)
            controller.selectTabMention(try XCTUnwrap(suggestions?.first?.candidate))
        }

        await type("@")

        XCTAssertEqual(suggestions?.map(\.isEnabled), [false])
        controller.selectTabMention(try XCTUnwrap(suggestions?.first?.candidate))
        XCTAssertEqual(attachedTitles.count, limit)
    }

    func testFireNewTabListsOnlyFireTabs() async {
        bind(Tab(fireTab: true))

        await type("@")

        XCTAssertEqual(titles, ["Secret"])
    }

    func testLoadedPageListsItsOwnTabFirst() async {
        let current = page("Current")
        openTabs.append(current)
        bind(current)

        await type("@")

        XCTAssertEqual(titles, ["Current", "Wikipedia", "Weather"])
        XCTAssertEqual(suggestions?.first?.candidate.isCurrentTab, true)
    }

    // MARK: - Staying closed

    func testEmailAddressDoesNotOpenTheList() async {
        await type("Write to me@wiki")

        XCTAssertNil(suggestions)
    }

    func testSearchModeDoesNotOpenTheList() async {
        controller.setSelectedTextEntryMode(.search)

        await type("@wiki")

        XCTAssertNil(suggestions)
    }

    func testListStaysClosedWhenTabAttachmentsAreOff() async throws {
        try makeController(flags: [])

        await type("@wiki")

        XCTAssertNil(suggestions)
        XCTAssertFalse(controller.isTabMentionListOpen)
    }

    // MARK: - Closing

    func testSendingClosesTheList() async {
        await type("Hello @wiki")
        XCTAssertNotNil(suggestions)

        controller.onAIChatSendPressed()

        XCTAssertTrue(delegate.wasOnPromptSubmittedCalled)
        assertListClosed()
    }

    func testSwitchingToSearchClosesTheList() async {
        await type("@wiki")
        XCTAssertNotNil(suggestions)

        controller.setSelectedTextEntryMode(.search)

        assertListClosed()
    }

    func testSwitchingTabsClosesTheListAndKeepsTheText() async {
        await type("@wiki")
        XCTAssertNotNil(suggestions)

        controller.bindIPadDraft(to: Tab())

        assertListClosed()
        XCTAssertEqual(newTab.iPadOmnibarDraft.text, "@wiki")
    }

    func testCollapsingTheInputClosesTheList() async {
        await type("@wiki")
        XCTAssertNotNil(suggestions)

        controller.endEditing()

        XCTAssertFalse(view.isSearchAreaExpanded)
        assertListClosed()
    }

    func testClearingTheTextClosesTheList() async {
        await type("@wiki")
        XCTAssertNotNil(suggestions)

        controller.onClearButtonPressed()

        assertListClosed()
    }

    func testClosingTheOnlyMatchingTabClosesTheList() async {
        await type("@wiki")
        XCTAssertNotNil(suggestions)

        openTabs.removeFirst()
        tabsChanged.send(openTabs)
        await settle()

        assertListClosed()
    }

    // MARK: - Helpers

    private var titles: [String]? { suggestions?.map(\.candidate.title) }

    private var attachedTitles: [String] { view.attachmentsStripView.attachments.compactMap(\.tabAttachment?.title) }

    private func assertListClosed(file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertNil(suggestions, file: file, line: line)
        XCTAssertFalse(controller.isTabMentionListOpen, file: file, line: line)
    }

    private func makeController(flags: [FeatureFlag] = [.aiChatContextualAttachMoreTabs, .aiChatTabSwitcherMenus, .aiChatNativeInputIPad]) throws {
        let featureFlagger = MockFeatureFlagger()
        featureFlagger.enabledFeatureFlags = flags
        UnifiedToggleInputFeature.resolve(using: featureFlagger)
        controller = DefaultOmniBarViewController(
            dependencies: MockOmnibarDependency(
                featureFlagger: featureFlagger,
                aiChatSettings: MockAIChatSettingsProvider(isAIChatSearchInputUserSettingsEnabled: true),
                userInterfaceIdiomProvider: PadIdiomProvider()
            ),
            isFloatingUIEnabled: false
        )
        delegate = MockOmniBarDelegate()
        delegate.tabAttachmentSourceProvider = { [weak self] tab in
            MultiTabAttachmentSource(currentTabID: tab.uid, mode: tab.mode, tabsProvider: { self?.openTabs ?? [] },
                                     tabsPublisher: self?.tabsChanged.eraseToAnyPublisher())
        }
        delegate.onTabMentionSuggestionsChangedAction = { [weak self] in self?.suggestions = $0 }
        controller.omniDelegate = delegate
        controller.loadViewIfNeeded()
        controller.enterPadState()
        view = try XCTUnwrap(controller.view as? DefaultOmniBarView)
        view.setLayoutMode(.expandedPad)
        window?.isHidden = true
        window = UIWindow(frame: CGRect(x: 0, y: 0, width: 1024, height: 768))
        window.rootViewController = controller
        window.makeKeyAndVisible()
        bind(Tab())
    }

    private func bind(_ tab: Tab) {
        newTab = tab
        controller.bindIPadDraft(to: tab)
        controller.setSelectedTextEntryMode(.aiChat)
        view.setSearchAreaExpanded(true, animated: false)
        view.aiChatTextView.becomeFirstResponder()
    }

    /// Types into the Duck.ai input, then lets the mention controller's deferred update run.
    private func type(_ text: String) async {
        view.aiChatTextView.text = text
        view.aiChatTextView.selectedRange = NSRange(location: (text as NSString).length, length: 0)
        controller.textViewDidChange(view.aiChatTextView)
        await settle()
    }

    private func settle() async {
        let settled = expectation(description: "Mention update")
        Task { @MainActor in settled.fulfill() }
        await fulfillment(of: [settled], timeout: 1)
    }

    private func page(_ title: String, fire: Bool = false) -> Tab {
        Tab(link: Link(title: title, url: URL(string: "https://example.com/\(title.filter { $0 != " " })")!), fireTab: fire)
    }
}

private struct PadIdiomProvider: UserInterfaceIdiomProviding {
    let userInterfaceIdiom: UIUserInterfaceIdiom = .pad
}
