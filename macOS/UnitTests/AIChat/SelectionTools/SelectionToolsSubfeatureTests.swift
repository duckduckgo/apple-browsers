//
//  SelectionToolsSubfeatureTests.swift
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
import FeatureFlags_macOS
import Foundation
import PrivacyConfig
import PrivacyConfigTestsUtils
import Testing
@_spi(Testing) import UserScript
import WebKit
@testable import DuckDuckGo_Privacy_Browser

@MainActor
@Suite("Selection tools subfeature")
final class SelectionToolsSubfeatureTests {

    private static let selectionJSON = """
        { "text": "Some text", "editable": true, "selectionType": "text", "language": "es",
          "rect": { "left": 10, "top": 20, "right": 110, "bottom": 40 }, "devicePixelRatio": 1.5, "selectionId": 7 }
        """
    private static let explain = AIChatSkill(name: "explain-selection", label: "Explain", order: 1, scope: .selection, prompt: "Explain it.")

    private let featureFlagger = MockFeatureFlagger()
    private let aiChatConfig = MockAIChatConfig()
    private let preferences = MockAIChatPreferencesStorage()
    private let privacyConfig = MockPrivacyConfiguration()
    private let subfeature: SelectionToolsSubfeature
    private var events: [SelectionToolsEvent] = []
    private var cancellable: AnyCancellable?

    init() {
        featureFlagger.featuresStub[FeatureFlag.aiChatSelectionTools.rawValue] = true
        aiChatConfig.shouldDisplayAnyAIChatFeature = true
        privacyConfig.featureSettings = ["maxVisibleActions": 4]
        let skillActions = SelectionSkillActions(skills: [Self.explain], aiChatMenuConfiguration: aiChatConfig, userLanguage: { "en-US" })
        subfeature = SelectionToolsSubfeature(
            configs: SelectionToolsConfigs(featureFlagger: featureFlagger,
                                           aiChatMenuConfiguration: aiChatConfig,
                                           preferences: preferences,
                                           privacyConfigurationManager: MockPrivacyConfigurationManager(privacyConfig: privacyConfig),
                                           skillActions: skillActions),
            skillActions: skillActions)
        cancellable = subfeature.eventPublisher.sink { [unowned self] in events.append($0) }
    }

    private func send(_ message: String, _ json: String, page: String = "https://example.com/article") async throws {
        let handler = try #require(subfeature.handler(forMethodNamed: message))
        let params = try JSONSerialization.jsonObject(with: Data(json.utf8))
        let frame = WKFrameInfo.mock(isMainFrame: true, securityOriginHost: URL(string: page)?.host ?? "", request: URLRequest(url: URL(string: page)!))
        _ = try await handler(params, WKScriptMessage.mock(webView: nil, frameInfo: frame, name: message, body: params))
    }

    @available(macOS 13, *)
    @Test(.timeLimit(.minutes(1)))
    func acceptsMessagesFromTheTopFrameOnly() {
        #expect(subfeature.messageFramePolicy.isAllowed(WKFrameInfo.mock(isMainFrame: true, securityOriginHost: "example.com")))
        #expect(!subfeature.messageFramePolicy.isAllowed(WKFrameInfo.mock(isMainFrame: false, securityOriginHost: "example.com")))
        #expect(subfeature.handler(forMethodNamed: "somethingElse") == nil)
    }

    @available(macOS 13, *)
    @Test(.timeLimit(.minutes(1)))
    func relaysTheSelection_WithTheActionsNativePicks() async throws {
        try await send("selectionChanged", Self.selectionJSON)

        #expect(events == [.toolbarRequested(SelectionToolbarSelection(
            text: "Some text", editable: true, sourceLanguage: "es", actions: [SelectionAction(id: "explain-selection", options: nil)],
            rect: SelectionRect(left: 10, top: 20, right: 110, bottom: 40), devicePixelRatio: 1.5, maxVisibleActions: 4, selectionType: .text,
            pageURL: URL(string: "https://example.com/article"), selectionID: 7
        ), forContextMenu: false)])
    }

    enum Gate: CaseIterable {
        case toolbarHidden, flagOff, duckAIOff, duckAIPage, duckDuckGoPage
    }

    // A page that hasn't heard the toolbar was turned off yet must not bring it back.
    @available(macOS 13, *)
    @Test(.timeLimit(.minutes(1)), arguments: Gate.allCases)
    func ignoresSelections_WhenNoToolbarMayShow(_ gate: Gate) async throws {
        var page = "https://example.com/article"
        switch gate {
        case .toolbarHidden: preferences.showSelectionTools = false
        case .flagOff: featureFlagger.featuresStub[FeatureFlag.aiChatSelectionTools.rawValue] = false
        case .duckAIOff: aiChatConfig.shouldDisplayAnyAIChatFeature = false
        case .duckAIPage: page = "https://duck.ai/chat"
        case .duckDuckGoPage: page = "https://duckduckgo.com/?q=ducks"
        }

        try await send("selectionChanged", Self.selectionJSON, page: page)

        #expect(events.isEmpty)
    }

    // The page can't be trusted to send a rectangle or scale that can be placed.
    @available(macOS 13, *)
    @Test(.timeLimit(.minutes(1)), arguments: [
        #"{ "text": "Some text", "rect": { "left": 10, "top": 20, "right": 0, "bottom": 40 }, "devicePixelRatio": 1 }"#,
        #"{ "text": "Some text", "rect": { "left": 10, "top": 20, "right": 110, "bottom": 40 }, "devicePixelRatio": 0 }"#,
        #"{ "text": "Some text", "rect": { "left": 10, "top": 20, "right": 110, "bottom": 40 } }"#,
        #"{ "text": "Some text", "devicePixelRatio": 1 }"#,
        #"{ "text": " ", "rect": { "left": 10, "top": 20, "right": 110, "bottom": 40 }, "devicePixelRatio": 1 }"#,
        #"{ "text": 5, "rect": { "left": 10, "top": 20, "right": 110, "bottom": 40 }, "devicePixelRatio": 1 }"#,
    ])
    func dropsSelectionsThatCantBePlaced(_ json: String) async throws {
        try await send("selectionChanged", json)

        #expect(events.isEmpty)
    }

    @available(macOS 13, *)
    @Test(.timeLimit(.minutes(1)))
    func relaysMovesAndClears() async throws {
        try await send("selectionMoved", #"{ "rect": { "left": 1, "top": 2, "right": 3, "bottom": 4 }, "devicePixelRatio": 2 }"#)
        try await send("selectionMoved", #"{ "rect": { "left": 1, "top": 2, "right": 3, "bottom": 4 }, "devicePixelRatio": 2, "occluded": true }"#)
        try await send("selectionMoved", #"{ "rect": { "left": 1, "top": 2, "right": 0, "bottom": 4 }, "devicePixelRatio": 2 }"#)
        try await send("selectionCleared", "{}")

        let rect = SelectionRect(left: 1, top: 2, right: 3, bottom: 4)
        #expect(events == [.moved(rect, devicePixelRatio: 2, occluded: false), .moved(rect, devicePixelRatio: 2, occluded: true), .cleared])
    }

    // One message serves the menu's Duck.ai items, paired by key, and the chip that comes back once the menu closes.
    @available(macOS 13, *)
    @Test(.timeLimit(.minutes(1)))
    func relaysAContextMenuSelection_ToTheMenuAndTheToolbar() async throws {
        try await send("contextMenuOpened", """
            { "text": "Some text", "selectedTextKey": "0123abcd", "editable": true, "selectionType": "code", "language": "es",
              "rect": { "left": 10, "top": 20, "right": 110, "bottom": 40 }, "devicePixelRatio": 1, "selectionId": 7 }
            """)

        let actions = [SelectionAction(id: "explain-selection", options: nil)]
        #expect(events == [
            .menuActionsReported(SelectionMenuActionsReport(text: "Some text", sourceLanguage: "es", actions: actions, selectionType: .code, editable: true,
                                                            selectedTextKey: "0123abcd")),
            .toolbarRequested(SelectionToolbarSelection(text: "Some text", editable: true, sourceLanguage: "es", actions: actions,
                                                        rect: SelectionRect(left: 10, top: 20, right: 110, bottom: 40), devicePixelRatio: 1,
                                                        maxVisibleActions: 4, selectionType: .code,
                                                        pageURL: URL(string: "https://example.com/article"), selectionID: 7), forContextMenu: true),
        ])
    }

    // The menu's Duck.ai items keep working with the toolbar hidden; the page leaves the rect out when no toolbar would show.
    @available(macOS 13, *)
    @Test(.timeLimit(.minutes(1)), arguments: [
        (true, #"{ "text": "Some text", "selectedTextKey": "0123abcd" }"#),
        (false, #"{ "text": "Some text", "selectedTextKey": "0123abcd", "rect": { "left": 10, "top": 20, "right": 110, "bottom": 40 }, "devicePixelRatio": 1 }"#),
    ])
    func reportsOnlyToTheMenu_WhenNoToolbarWouldShow(_ showToolbar: Bool, _ json: String) async throws {
        preferences.showSelectionTools = showToolbar

        try await send("contextMenuOpened", json)

        #expect(events == [.menuActionsReported(SelectionMenuActionsReport(
            text: "Some text", sourceLanguage: nil, actions: [SelectionAction(id: "explain-selection", options: nil)], selectionType: nil, editable: false,
            selectedTextKey: "0123abcd"
        ))])
    }

    // The page says when it has nothing selected, so the menu offers nothing rather than guessing.
    @available(macOS 13, *)
    @Test(.timeLimit(.minutes(1)))
    func reportsAContextMenuWithoutASelection_WithNoActions() async throws {
        try await send("contextMenuOpened", #"{ "text": "" }"#)

        #expect(events == [.menuActionsReported(SelectionMenuActionsReport(text: "", sourceLanguage: nil, actions: [], selectionType: nil, editable: false,
                                                                           selectedTextKey: nil))])
    }

    @available(macOS 13, *)
    @Test(.timeLimit(.minutes(1)))
    func dropsContextMenuReports_WhereTheToolsDontRun() async throws {
        try await send("contextMenuOpened", #"{ "text": "Some text", "selectedTextKey": "0123abcd" }"#, page: "https://duck.ai/")
        featureFlagger.featuresStub[FeatureFlag.aiChatSelectionTools.rawValue] = false
        try await send("contextMenuOpened", #"{ "text": "Some text", "selectedTextKey": "0123abcd" }"#)

        #expect(events.isEmpty)
    }
}
