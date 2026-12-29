//
//  AIChatEntryPointSourceTests.swift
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

import AppExtensionTelemetry
import BrowserPrivacy
import Foundation
import Testing
import AppRouting
@testable import AppStatistics
@testable import AppTelemetry
@testable import DuckDuckGo
@_spi(Testing) import PixelKit

@Suite("AI Chat Entry Point Source")
struct AIChatEntryPointSourceTests {

    private func deepLink(source: String?) -> URL {
        let url = AppDeepLinkSchemes.openAIChat.url
        guard let source else { return url }
        return url.appendingParameter(name: WidgetSourceType.sourceKey, value: source)
    }

    @available(iOS 16, *)
    @Test("Every widget source resolves to its own entry point", .timeLimit(.minutes(1)))
    func widgetSourcesResolve() {
        let expected: [WidgetSourceType: AIChatEntryPointSource] = [
            .quickActions: .widgetQuickActions,
            .quickActionsMedium: .widgetQuickActionsMedium,
            .favorite: .widgetFavorite,
            .lockscreenComplication: .widgetLockScreen,
            .controlCenter: .widgetControlCenter,
            .recentChats: .widgetRecentChats
        ]

        for (widgetSource, entryPoint) in expected {
            #expect(AIChatEntryPointSource.forDeepLink(deepLink(source: widgetSource.rawValue)) == entryPoint)
        }
    }

    /// `AIVoiceChatIntent` writes this source and it is not a `WidgetSourceType`, so it needs
    /// its own branch or Siri chats fall into the unattributed bucket.
    @available(iOS 16, *)
    @Test("Siri shortcut resolves to siri", .timeLimit(.minutes(1)))
    func siriSourceResolves() {
        let url = AppDeepLinkSchemes.openAIVoiceChat.url
            .appendingParameter(name: WidgetSourceType.sourceKey, value: VoiceEntryPointSource.siri.rawValue)

        #expect(AIChatEntryPointSource.forDeepLink(url) == .siri)
    }

    @available(iOS 16, *)
    @Test("The subscription Duck.ai link resolves to paid_settings", .timeLimit(.minutes(1)))
    func paidSettingsSourceResolves() {
        #expect(AIChatEntryPointSource.forDeepLink(AIChatEntryPointSource.paidSettingsDeepLink) == .paidSettings)
    }

    @available(iOS 16, *)
    @Test("The Ask Duck.ai share sheet link resolves to share_sheet", .timeLimit(.minutes(1)))
    func shareSheetSourceResolves() {
        let url = AIChatShareDeepLink.url(contentID: UUID(), appBundleIdentifier: "com.duckduckgo.mobile.ios")
        #expect(AIChatEntryPointSource.forDeepLink(AIChatShareDeepLink.normalized(url, appBundleIdentifier: "com.duckduckgo.mobile.ios")) == .shareSheet)
    }

    @available(iOS 16, *)
    @Test("A deep link with no source falls back to deep_link_other", .timeLimit(.minutes(1)))
    func missingSourceFallsBack() {
        #expect(AIChatEntryPointSource.forDeepLink(deepLink(source: nil)) == .deepLinkOther)
    }

    @available(iOS 16, *)
    @Test("An unrecognised source falls back to deep_link_other", .timeLimit(.minutes(1)))
    func unknownSourceFallsBack() {
        #expect(AIChatEntryPointSource.forDeepLink(deepLink(source: "widget.something.new")) == .deepLinkOther)
    }

    @available(iOS 16, *)
    @Test("A front-end open request from the search results page resolves to serp", .timeLimit(.minutes(1)))
    func serpOpenRequestResolves() {
        let serp = URL(string: "https://duckduckgo.com/?q=test&ia=web")!
        #expect(AIChatEntryPointSource.forFrontEndOpenRequest(messageHost: URL.ddg.host, pageURL: serp) == .serp)
        #expect(AIChatEntryPointSource.forFrontEndOpenRequest(messageHost: URL.ddg.host, pageURL: nil) == .serp)
    }

    @available(iOS 16, *)
    @Test("A front-end open request from the homepage resolves to ddg_homepage", .timeLimit(.minutes(1)))
    func homepageOpenRequestResolves() {
        #expect(AIChatEntryPointSource.forFrontEndOpenRequest(messageHost: URL.ddg.host, pageURL: homepage) == .ddgHomepage)
    }

    /// `duckduckgo.com/?ia=chat` has the homepage's shape but is a Duck.ai page, so it keeps the host mapping.
    @available(iOS 16, *)
    @Test("A front-end open request from a duckduckgo.com chat page is not a homepage entry", .timeLimit(.minutes(1)))
    func chatPageOpenRequestIsNotHomepage() {
        let chatOnDDG = URL(string: "https://duckduckgo.com/?ia=chat")!
        #expect(AIChatEntryPointSource.forFrontEndOpenRequest(messageHost: URL.ddg.host, pageURL: chatOnDDG) == .serp)
    }

    /// Returning nil leaves the caller's own fallback in place rather than mislabelling the entry.
    @available(iOS 16, *)
    @Test("Other hosts have no front-end open request source", .timeLimit(.minutes(1)))
    func otherHostsResolveToNil() {
        #expect(AIChatEntryPointSource.forFrontEndOpenRequest(messageHost: URL.duckAi.host, pageURL: URL.duckAi) == nil)
        #expect(AIChatEntryPointSource.forFrontEndOpenRequest(messageHost: "localhost:8080", pageURL: nil) == nil)
        #expect(AIChatEntryPointSource.forFrontEndOpenRequest(messageHost: nil, pageURL: nil) == nil)
    }

    /// The raw values are a dashboard contract: renaming one silently breaks its series.
    @available(iOS 16, *)
    @Test("Entry point raw values are stable", .timeLimit(.minutes(1)))
    func rawValues() {
        #expect(AIChatEntryPointSource.widgetQuickActions.rawValue == "widget_quick_actions")
        #expect(AIChatEntryPointSource.widgetQuickActionsMedium.rawValue == "widget_quick_actions_medium")
        #expect(AIChatEntryPointSource.widgetFavorite.rawValue == "widget_favorite")
        #expect(AIChatEntryPointSource.widgetLockScreen.rawValue == "widget_lock_screen")
        #expect(AIChatEntryPointSource.widgetControlCenter.rawValue == "widget_control_center")
        #expect(AIChatEntryPointSource.siri.rawValue == "siri")
        #expect(AIChatEntryPointSource.deepLinkOther.rawValue == "deep_link_other")
        #expect(AIChatEntryPointSource.serp.rawValue == "serp")
        #expect(AIChatEntryPointSource.directURL.rawValue == "direct_url")
        #expect(AIChatEntryPointSource.returnToChatCard.rawValue == "return_to_chat_card")
        #expect(AIChatEntryPointSource.tabSwitcherExistingChat.rawValue == "tab_switcher_existing_chat")
        #expect(AIChatEntryPointSource.ddgHomepage.rawValue == "ddg_homepage")
        #expect(AIChatEntryPointSource.shareSheet.rawValue == "share_sheet")
        #expect(AIChatEntryPointSource.browsingMenuNTP.rawValue == "browsing_menu_ntp")
        #expect(AIChatEntryPointSource.browsingMenuWebpage.rawValue == "browsing_menu_webpage")
        #expect(AIChatEntryPointSource.browsingMenuDuckAI.rawValue == "browsing_menu_duckai")
        #expect(AIChatEntryPointSource.duckAINewChat.rawValue == "duck_ai_new_chat")
        #expect(AIChatEntryPointSource.swipeUpNewChat.rawValue == "swipe_up_new_chat")
        #expect(AIChatEntryPointSource.imageLongPress.rawValue == "image_long_press")
        #expect(AIChatEntryPointSource.linkLongPress.rawValue == "link_long_press")
        #expect(AIChatEntryPointSource.tabSwitcherLongPress.rawValue == "tab_switcher_long_press")
        #expect(AIChatEntryPointSource.tabSwitcherSelectMode.rawValue == "tab_switcher_select_mode")
    }

    // MARK: - In-page navigations

    private let homepage = URL(string: "https://duckduckgo.com/")!
    private let duckAIChat = URL(string: "https://duck.ai/chat?ia=chat&origin=funnel_home_website&q=hello&prompt=1")!

    @available(iOS 16, *)
    @Test("A navigation the DuckDuckGo homepage starts into Duck.ai resolves to ddg_homepage", .timeLimit(.minutes(1)))
    func homepageNavigationResolves() {
        let homepageWithParams = URL(string: "https://duckduckgo.com/?atb=v550-1")!
        #expect(AIChatEntryPointSource.forInPageNavigation(from: homepage, to: duckAIChat, isLinkActivation: false) == .ddgHomepage)
        #expect(AIChatEntryPointSource.forInPageNavigation(from: homepageWithParams, to: duckAIChat, isLinkActivation: false) == .ddgHomepage)
    }

    /// Pages other than the homepage are attributed only when the user follows a link.
    @available(iOS 16, *)
    @Test("Navigations other pages start without a link have no in-page source", .timeLimit(.minutes(1)))
    func otherPagesResolveToNil() {
        #expect(AIChatEntryPointSource.forInPageNavigation(from: URL(string: "https://duckduckgo.com/?q=test")!, to: duckAIChat, isLinkActivation: false) == nil)
        #expect(AIChatEntryPointSource.forInPageNavigation(from: URL(string: "https://example.com/")!, to: duckAIChat, isLinkActivation: false) == nil)
        #expect(AIChatEntryPointSource.forInPageNavigation(from: URL(string: "https://duckduckgo.com/?ia=chat")!, to: duckAIChat, isLinkActivation: false) == nil)
        #expect(AIChatEntryPointSource.forInPageNavigation(from: nil, to: duckAIChat, isLinkActivation: false) == nil)
    }

    @available(iOS 16, *)
    @Test("Homepage navigations that do not reach Duck.ai have no in-page source", .timeLimit(.minutes(1)))
    func homepageToWebResolvesToNil() {
        #expect(AIChatEntryPointSource.forInPageNavigation(from: homepage, to: URL(string: "https://example.com/")!, isLinkActivation: false) == nil)
        #expect(AIChatEntryPointSource.forInPageNavigation(from: homepage, to: URL(string: "https://duckduckgo.com/?q=test")!, isLinkActivation: false) == nil)
    }

    @available(iOS 16, *)
    @Test("A followed link into Duck.ai resolves to serp from the search results page and direct_url elsewhere",
          .timeLimit(.minutes(1)))
    func followedLinkResolves() {
        let serp = URL(string: "https://duckduckgo.com/?q=test")!
        #expect(AIChatEntryPointSource.forInPageNavigation(from: serp, to: duckAIChat, isLinkActivation: true) == .serp)
        #expect(AIChatEntryPointSource.forInPageNavigation(from: URL(string: "https://example.com/")!, to: duckAIChat,
                                                           isLinkActivation: true) == .directURL)
        #expect(AIChatEntryPointSource.forInPageNavigation(from: duckAIChat, to: duckAIChat, isLinkActivation: true) == nil)
    }

    // MARK: - Definition drift

    private static let generatedSchemasDirectory = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent()
        .appendingPathComponent("../../../PixelDefinitions/wide_events/generated_schemas")

    private static func schemaEnum(metaType: String, version: String, path: [String]) throws -> Set<String> {
        let url = generatedSchemasDirectory.appendingPathComponent("\(metaType)-\(version).json")
        var node = try #require(try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
        for key in path {
            let properties = try #require(node["properties"] as? [String: Any])
            node = try #require(properties[key] as? [String: Any])
        }
        return Set(try #require(node["enum"] as? [String]))
    }

    private static let entrySourceValues = Set(AIChatEntryPointSource.allCases.map(\.rawValue))

    @available(iOS 16, *)
    @Test("Every entry source is in the ios-return-session source enum", .timeLimit(.minutes(1)))
    func returnSessionSourceEnumCoversEveryEntrySource() throws {
        let values = try Self.schemaEnum(metaType: "ios-return-session",
                                         version: ReturnSessionWideEventData.metadata.version,
                                         path: ["feature", "data", "ext", "source"])
        #expect(Self.entrySourceValues.subtracting(values).isEmpty)
    }

    @available(iOS 16, *)
    @Test("Every entry source is in the ios-duckai-entry source enum", .timeLimit(.minutes(1)))
    func duckAIEntrySourceEnumCoversEveryEntrySource() throws {
        let values = try Self.schemaEnum(metaType: "ios-duckai-entry",
                                         version: DuckAIEntryWideEventData.metadata.version,
                                         path: ["feature", "data", "ext", "source"])
        #expect(Self.entrySourceValues.subtracting(values).isEmpty)
    }

    @available(iOS 16, *)
    @Test("Every entry source is in the ios-duckai-prompt origin enum", .timeLimit(.minutes(1)))
    func duckAIPromptOriginEnumCoversEveryEntrySource() throws {
        let values = try Self.schemaEnum(metaType: "ios-duckai-prompt",
                                         version: DuckAIPromptWideEventData.metadata.version,
                                         path: ["feature", "data", "ext", "prompt", "origin"])
        #expect(Self.entrySourceValues.subtracting(values).isEmpty)
    }

    // MARK: - Entry pixel

    @available(iOS 16, *)
    @Test("The entry pixel adds extra parameters without overriding its own", .timeLimit(.minutes(1)))
    func entryPixelMergesAdditionalParameters() throws {
        let pixelFiring = PixelKitMock()

        AIChatEntryPointPixel.fire(source: .swipeUpNewChat, duckAIEnabled: true, toggleEnabled: false,
                                   opensNewTab: true, hasPrompt: false, voice: false,
                                   additionalParameters: ["was_used_before": "1", PixelParameters.source: "other"],
                                   pixelFiring: pixelFiring)

        let call = try #require(pixelFiring.actualFireCalls.first)
        #expect(pixelFiring.actualFireCalls.count == 1)
        #expect(call.pixel.name == "aichat_entry_point")
        #expect(call.frequency == .dailyAndCount)
        #expect(call.additionalParameters?[PixelParameters.source] == "swipe_up_new_chat")
        #expect(call.additionalParameters?["was_used_before"] == "1")
        #expect(call.additionalParameters?["opens_new_tab"] == "true")
    }
}
