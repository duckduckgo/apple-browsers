//
//  SelectionToolsTabExtensionTests.swift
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
import DDGNavigation
import FeatureFlags_macOS
import Foundation
import PrivacyConfig
import PrivacyConfigTestsUtils
import Testing
@_spi(Testing) import UserScript
import WebKit
@testable import DuckDuckGo_Privacy_Browser

@MainActor
@Suite("Selection tools tab extension")
final class SelectionToolsTabExtensionTests {

    private let featureFlagger = MockFeatureFlagger()
    private let aiChatConfig = MockAIChatConfig()
    private let preferences = MockAIChatPreferencesStorage()
    private let configs: SelectionToolsConfigs
    private let skillActions: SelectionSkillActions
    private let subfeatureSubject: CurrentValueSubject<SelectionToolsSubfeature?, Never>
    private let webView = PushCapturingWebView()
    // Run in the page's content world only so pushes reach the overload the web view above records.
    private let broker = UserScriptMessageBroker(context: "contentScopeScriptsIsolated", requiresRunInPageContentWorld: true)
    private let contentSubject = CurrentValueSubject<Tab.TabContent, Never>(.url(URL(string: "https://example.com/article")!, source: .link))
    private let tabExtension: SelectionToolsTabExtension
    private var events: [SelectionToolsEvent] = []
    private var cancellable: AnyCancellable?

    init() {
        featureFlagger.featuresStub[FeatureFlag.aiChatSelectionTools.rawValue] = true
        aiChatConfig.shouldDisplayAnyAIChatFeature = true
        skillActions = SelectionSkillActions(skills: [], aiChatMenuConfiguration: aiChatConfig, userLanguage: { "en-US" })
        configs = SelectionToolsConfigs(featureFlagger: featureFlagger,
                                        aiChatMenuConfiguration: aiChatConfig,
                                        preferences: preferences,
                                        privacyConfigurationManager: MockPrivacyConfigurationManager(),
                                        skillActions: skillActions)
        subfeatureSubject = CurrentValueSubject(SelectionToolsSubfeature(configs: configs, skillActions: skillActions))
        subfeatureSubject.value?.with(broker: broker)
        tabExtension = SelectionToolsTabExtension(subfeaturePublisher: subfeatureSubject,
                                                  availabilityPublisher: configs.availabilityPublisher,
                                                  contentPublisher: contentSubject,
                                                  webViewPublisher: Just(webView))
        cancellable = tabExtension.eventPublisher.sink { [unowned self] in events.append($0) }
    }

    private func send(_ message: String, _ json: String) async throws {
        let handler = try #require(subfeatureSubject.value?.handler(forMethodNamed: message))
        let params = try JSONSerialization.jsonObject(with: Data(json.utf8))
        _ = try await handler(params, WKScriptMessage.mock(name: message, body: params))
    }

    private nonisolated static let someTextReport = #"{ "text": "Some text", "rect": { "left": 10, "top": 20, "right": 110, "bottom": 40 }, "devicePixelRatio": 1 }"#

    private func selectText() async throws {
        try await send("selectionChanged", Self.someTextReport)
    }

    /// Lets main-queue deliveries queued so far run.
    private func drainMainQueue() async {
        await withCheckedContinuation { continuation in DispatchQueue.main.async { continuation.resume() } }
    }

    private static func navigation(committed: Bool) -> Navigation {
        Navigation(identity: .init(nil), responders: .init(), state: .started, isCurrent: true, isCommitted: committed)
    }

    @available(macOS 13, *)
    @Test(.timeLimit(.minutes(1)))
    func keepsTheReportedSelectionWhereItLastWas_UntilItsCleared() async throws {
        try await selectText()
        try await send("selectionMoved", #"{ "rect": { "left": 15, "top": 25, "right": 115, "bottom": 45 }, "devicePixelRatio": 2 }"#)

        #expect(tabExtension.selection?.text == "Some text")
        #expect(tabExtension.selection?.rect == SelectionRect(left: 15, top: 25, right: 115, bottom: 45))
        #expect(tabExtension.selection?.devicePixelRatio == 2)

        try await send("selectionCleared", "{}")

        #expect(tabExtension.selection == nil)
        #expect(events.count == 3)
        #expect(events.last == .cleared)
    }

    // Reports from the page's user scripts after a rebuild keep arriving.
    @available(macOS 13, *)
    @Test(.timeLimit(.minutes(1)))
    func followsTheTabsCurrentUserScripts() async throws {
        let configs = SelectionToolsConfigs(featureFlagger: featureFlagger, aiChatMenuConfiguration: aiChatConfig, preferences: preferences,
                                            privacyConfigurationManager: MockPrivacyConfigurationManager(),
                                            skillActions: SelectionSkillActions(skills: [], aiChatMenuConfiguration: aiChatConfig))
        subfeatureSubject.send(SelectionToolsSubfeature(configs: configs, skillActions: SelectionSkillActions(skills: [], aiChatMenuConfiguration: aiChatConfig)))

        try await selectText()

        #expect(tabExtension.selection?.text == "Some text")
    }

    // The toolbar doesn't come back for a selection once the user hid it.
    @available(macOS 13, *)
    @Test(.timeLimit(.minutes(1)))
    func clearsTheSelection_WhenTheToolbarIsTurnedOff() async throws {
        try await selectText()

        preferences.showSelectionTools = false
        await drainMainQueue()

        #expect(tabExtension.selection == nil)
        #expect(events.last == .cleared)
    }

    // Open pages hear of each change: the toolbar hidden, then the feature turned off.
    @available(macOS 13, *)
    @Test(.timeLimit(.minutes(1)))
    func tellsTheOpenPage_WhenTheToolsChange() async throws {
        preferences.showSelectionTools = false
        await drainMainQueue()
        await drainMainQueue()
        featureFlagger.featuresStub[FeatureFlag.aiChatSelectionTools.rawValue] = false
        featureFlagger.triggerUpdate()
        await drainMainQueue()
        await drainMainQueue()

        #expect(webView.pushedConfigs == [["enabled": true, "showToolbar": false], ["enabled": false, "showToolbar": false]])
    }

    // Only the push to the page needs its user scripts; the tab drops the selection either way.
    @available(macOS 13, *)
    @Test(.timeLimit(.minutes(1)))
    func clearsTheSelection_WhenTheToolbarIsTurnedOff_EvenWithoutUserScripts() async throws {
        try await selectText()
        subfeatureSubject.send(nil)

        preferences.showSelectionTools = false
        await drainMainQueue()

        #expect(tabExtension.selection == nil)
    }

    // Turning the toolbar off rebuilds the user scripts; a change after a rebuild still reaches the tab.
    @available(macOS 13, *)
    @Test(.timeLimit(.minutes(1)))
    func hearsOfChanges_AfterItsUserScriptsAreRebuilt() async throws {
        subfeatureSubject.send(SelectionToolsSubfeature(configs: configs, skillActions: skillActions))
        try await selectText()

        preferences.showSelectionTools = false
        await drainMainQueue()

        #expect(tabExtension.selection == nil)
    }

    // The selection belonged to the document the navigation replaced, even when the new page took long to arrive.
    @available(macOS 13, *)
    @Test(.timeLimit(.minutes(1)))
    func clearsTheSelection_WhenANewDocumentCommits() async throws {
        try await selectText()
        let navigation = Self.navigation(committed: true)

        tabExtension.willStart(navigation)
        #expect(tabExtension.selection?.text == "Some text")

        tabExtension.didCommit(navigation)
        #expect(tabExtension.selection == nil)
        #expect(events.last == .cleared)
    }

    // A toolbar a tab switch hid comes back only for the selection it was showing.
    @available(macOS 13, *)
    @Test(.timeLimit(.minutes(1)), arguments: [true, false])
    func forgetsTheToolbarATabSwitchHid_WhenTheSelectionGoes(byNavigating: Bool) async throws {
        try await selectText()
        tabExtension.toolbarHiddenForTab = true

        if byNavigating {
            tabExtension.didCommit(Self.navigation(committed: true))
        } else {
            try await send("selectionCleared", "{}")
        }

        #expect(tabExtension.toolbarHiddenForTab == nil)
    }

    // Selecting the same text again is a new showing for the pixel.
    @available(macOS 13, *)
    @Test(.timeLimit(.minutes(1)), arguments: [true, false])
    func forgetsTheCountedSelection_WhenTheSelectionGoes(byNavigating: Bool) async throws {
        try await selectText()
        tabExtension.countedSelection = tabExtension.selection
        #expect(tabExtension.countedSelection != nil)

        if byNavigating {
            tabExtension.didCommit(Self.navigation(committed: true))
        } else {
            try await send("selectionCleared", "{}")
        }

        #expect(tabExtension.countedSelection == nil)
    }

    // The page clears its report on any click, even one that keeps the selection.
    @available(macOS 13, *)
    @Test(.timeLimit(.minutes(1)))
    func keepsTheDismissal_WhenThePageClearsTheSelection() async throws {
        try await selectText()
        tabExtension.dismissedSelectionID = 1

        try await send("selectionCleared", "{}")

        #expect(tabExtension.dismissedSelectionID == 1)
    }

    @available(macOS 13, *)
    @Test(.timeLimit(.minutes(1)))
    func tellsEveryToolbar_WhenOneIsDismissed() async throws {
        try await selectText()
        tabExtension.toolbarHiddenForTab = false

        tabExtension.dismissToolbar(forSelectionID: 1)

        #expect(events.last == .dismissed)
        #expect(tabExtension.dismissedSelectionID == 1)
        #expect(tabExtension.toolbarHiddenForTab == nil)
    }

    // The page has usually cleared the selection by then.
    @available(macOS 13, *)
    @Test(.timeLimit(.minutes(1)), arguments: [true, false])
    func forgetsTheDismissal_WhenAnotherPageCommitsOrTheToolbarIsTurnedOff(byNavigating: Bool) async throws {
        try await selectText()
        tabExtension.dismissedSelectionID = 1
        try await send("selectionCleared", "{}")

        if byNavigating {
            tabExtension.didCommit(Self.navigation(committed: true))
        } else {
            preferences.showSelectionTools = false
            await drainMainQueue()
        }

        #expect(tabExtension.dismissedSelectionID == nil)
    }

    // A right-click makes the page clear the selection just before the context menu reports it again.
    @available(macOS 13, *)
    @Test(.timeLimit(.minutes(1)))
    func keepsTheCountedSelection_WhenTheContextMenuReportsItRightAfterAClear() async throws {
        try await selectText()
        tabExtension.countedSelection = tabExtension.selection

        try await send("selectionCleared", "{}")
        try await send("contextMenuOpened", Self.someTextReport)

        #expect(tabExtension.countedSelection?.text == "Some text")
    }

    // Selecting the same text again after a real clear, or right-clicking other text, is a new showing.
    @available(macOS 13, *)
    @Test(.timeLimit(.minutes(1)), arguments: [
        ("selectionChanged", SelectionToolsTabExtensionTests.someTextReport),
        ("contextMenuOpened", #"{ "text": "Other text", "rect": { "left": 10, "top": 20, "right": 110, "bottom": 40 }, "devicePixelRatio": 1 }"#),
    ])
    func forgetsTheCountedSelection_WhenTheReportAfterAClearIsntTheContextMenusForIt(message: String, report: String) async throws {
        try await selectText()
        tabExtension.countedSelection = tabExtension.selection

        try await send("selectionCleared", "{}")
        try await send(message, report)

        #expect(tabExtension.countedSelection == nil)
    }

    // A download, a 204 or a stopped load leaves the page, and the selection on it, where they were.
    @available(macOS 13, *)
    @Test(.timeLimit(.minutes(1)))
    func keepsTheSelection_WhenANavigationNeverCommits() async throws {
        try await selectText()
        let navigation = Self.navigation(committed: false)

        tabExtension.willStart(navigation)
        tabExtension.navigation(navigation, didFailWith: WKError(.webContentProcessTerminated))

        #expect(tabExtension.selection?.text == "Some text")
        #expect(events.last != .cleared)
    }

    // Duck.ai asks about text its own way, also at a custom debug URL that isn't one of DuckDuckGo's own sites.
    @available(macOS 13, *)
    @Test(.timeLimit(.minutes(1)))
    func dropsReports_InADuckAITab() async throws {
        contentSubject.send(.aiChat(URL(string: "https://duck-ai.debug.example/chat")!))

        try await selectText()
        try await send("contextMenuOpened", #"{ "text": "Some text" }"#)

        #expect(tabExtension.selection == nil)
        #expect(events.isEmpty)
    }
}

/// Records the selection tools configs the broker pushes into the page.
@MainActor
private final class PushCapturingWebView: WKWebView {
    private(set) var pushedConfigs: [[String: Bool]] = []

    override var url: URL? { URL(string: "https://example.com/article") }

    override func evaluateJavaScript(_ javaScriptString: String, completionHandler: (@MainActor @Sendable (Any?, (any Error)?) -> Void)? = nil) {
        defer { completionHandler?(nil, nil) }
        guard let call = try? NSRegularExpression(pattern: #"messageHandlers\?\.\[[^\]]*\]\?\.\((.*)\);"#),
              let match = call.firstMatch(in: javaScriptString, range: NSRange(javaScriptString.startIndex..., in: javaScriptString)),
              let range = Range(match.range(at: 1), in: javaScriptString),
              let event = try? JSONSerialization.jsonObject(with: Data(javaScriptString[range].utf8)) as? [String: Any],
              event["featureName"] as? String == "selectionTools",
              event["subscriptionName"] as? String == "selectionToolsConfigChanged",
              let params = event["params"] as? [String: Bool] else {
            return
        }
        pushedConfigs.append(params)
    }
}
