//
//  AIChatTabExtensionTests.swift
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
import BrowserServicesKitTestsUtils
import Combine
import DDGNavigation
@_spi(Testing) import PixelKit
import PrivacyConfig
import WebKit
import XCTest

@testable import DuckDuckGo_Privacy_Browser

private struct MockAIChatScriptsProvider: AIChatUserScriptProvider {
    var aiChatUserScript: AIChatUserScript?
    var duckAiNativeStorageUserScript: DuckAiNativeStorageUserScript?
}

@MainActor
final class AIChatTabExtensionTests: XCTestCase {

    private var tabExtension: AIChatTabExtension!
    private var content: CurrentValueSubject<TabContent, Never>!
    private var scripts: PassthroughSubject<MockAIChatScriptsProvider, Never>!
    private var preferencesStorage: MockAIChatPreferencesStorage!
    private var pixelFiring: PixelKitMock!
    /// The tab extension holds its user script weakly.
    private var chatUserScript: AIChatUserScript?

    private let duckAIURL = URL(string: "https://duck.ai/")!

    override func setUp() {
        super.setUp()
        content = CurrentValueSubject(.newtab)
        scripts = PassthroughSubject()
        preferencesStorage = MockAIChatPreferencesStorage()
        pixelFiring = PixelKitMock()
        tabExtension = makeTabExtension()
    }

    override func tearDown() {
        tabExtension = nil
        content = nil
        scripts = nil
        preferencesStorage = nil
        pixelFiring = nil
        chatUserScript = nil
        super.tearDown()
    }

    private func makeTabExtension(isLoadedInSidebar: Bool = false) -> AIChatTabExtension {
        AIChatTabExtension(scriptsPublisher: scripts,
                           webViewPublisher: Empty<WKWebView, Never>(),
                           contentPublisher: content,
                           isLoadedInSidebar: isLoadedInSidebar,
                           isTabBurner: false,
                           featureDiscovery: MockFeatureDiscovery(),
                           featureFlagger: MockFeatureFlagger(),
                           duckAiNativeStorageHandler: nil,
                           burnerDuckAiStorageRegistry: nil,
                           preferencesStorage: preferencesStorage,
                           pixelFiring: pixelFiring)
    }

    private func makeNavigation(to url: URL,
                                type navigationType: NavigationType,
                                isUserInitiated: Bool = false,
                                from sourceURL: URL = URL(string: "https://example.com/")!) -> Navigation {
        let targetFrame = FrameInfo(webView: nil, handle: FrameHandle(rawValue: 1 as UInt64)!, isMainFrame: true, url: url, securityOrigin: .empty)
        let sourceFrame = FrameInfo(webView: nil, handle: FrameHandle(rawValue: 2 as UInt64)!, isMainFrame: true, url: sourceURL, securityOrigin: .empty)
        let action = NavigationAction(request: URLRequest(url: url), navigationType: navigationType, currentHistoryItemIdentity: nil,
                                      redirectHistory: [], isUserInitiated: isUserInitiated, sourceFrame: sourceFrame,
                                      targetFrame: targetFrame, shouldDownload: false, mainFrameNavigation: nil)
        return Navigation(identity: NavigationIdentity(nil), responders: ResponderChain(responderRefs: []), state: .started,
                          redirectHistory: [action], isCurrent: true, isCommitted: false)
    }

    private func perform(_ navigation: Navigation) {
        tabExtension.willStart(navigation)
        tabExtension.didCommit(navigation)
    }

    private var firedVias: [String?] {
        firedPixels.map { $0?["via"] }
    }

    private var firedPixels: [[String: String]?] {
        pixelFiring.actualFireCalls
            .filter { $0.pixel.name == "aichat_duck_ai_direct_navigation_macos" }
            .map { $0.pixel.parameters }
    }

    // MARK: - Via

    func testWhenDuckAIIsTypedThenViaIsTyped() {
        content.send(.aiChat(duckAIURL, source: .userEntered("duck.ai")))
        perform(makeNavigation(to: duckAIURL, type: .custom(.userEnteredUrl)))

        XCTAssertEqual(firedVias, ["typed"])
    }

    func testWhenDuckAIIsTypedIntoANewTabThenViaIsTyped() {
        // ⌘↩ opens the typed URL as plain `.url` content.
        content.send(.url(duckAIURL, source: .userEntered("duck.ai")))
        perform(makeNavigation(to: duckAIURL, type: .custom(.userEnteredUrl)))

        XCTAssertEqual(firedVias, ["typed"])
    }

    func testWhenAnAddressBarSuggestionForDuckAIIsPickedThenViaIsSuggestion() {
        tabExtension.noteAddressBarSuggestionNavigation(to: duckAIURL)
        content.send(.aiChat(duckAIURL, source: .userEntered("duck")))
        perform(makeNavigation(to: duckAIURL, type: .custom(.userEnteredUrl)))

        XCTAssertEqual(firedVias, ["suggestion"])
    }

    func testWhenTheSuggestionWasForAnotherURLThenViaIsTyped() {
        tabExtension.noteAddressBarSuggestionNavigation(to: URL(string: "https://example.com/")!)
        content.send(.aiChat(duckAIURL, source: .userEntered("duck.ai")))
        perform(makeNavigation(to: duckAIURL, type: .custom(.userEnteredUrl)))

        XCTAssertEqual(firedVias, ["typed"])
    }

    func testThatASuggestionCountsForOneNavigationOnly() {
        tabExtension.noteAddressBarSuggestionNavigation(to: duckAIURL)
        content.send(.aiChat(duckAIURL, source: .userEntered("duck")))
        perform(makeNavigation(to: duckAIURL, type: .custom(.userEnteredUrl)))
        perform(makeNavigation(to: duckAIURL, type: .custom(.userEnteredUrl)))

        XCTAssertEqual(firedVias, ["suggestion", "typed"])
    }

    func testWhenABookmarkOrFavoriteOpensDuckAIThenViaNamesWhichOne() {
        content.send(.aiChat(duckAIURL, source: .bookmark(isFavorite: false)))
        perform(makeNavigation(to: duckAIURL, type: .custom(.bookmark)))
        content.send(.aiChat(duckAIURL, source: .bookmark(isFavorite: true)))
        perform(makeNavigation(to: duckAIURL, type: .custom(.bookmark)))

        XCTAssertEqual(firedVias, ["bookmark", "favorite"])
    }

    func testWhenHistoryOrAnotherAppOpensDuckAIThenViaNamesIt() {
        perform(makeNavigation(to: duckAIURL, type: .custom(.historyEntry)))
        perform(makeNavigation(to: duckAIURL, type: .custom(.appOpenUrl)))

        XCTAssertEqual(firedVias, ["history", "external"])
    }

    func testWhenALinkOpensDuckAIThenViaIsLink() {
        perform(makeNavigation(to: duckAIURL, type: .custom(.link)))
        perform(makeNavigation(to: duckAIURL, type: .linkActivated(isMiddleClick: false)))
        perform(makeNavigation(to: duckAIURL, type: .other, isUserInitiated: true))

        XCTAssertEqual(firedVias, ["link", "link", "link"])
    }

    // MARK: - Tabs a page opens for a link

    func testWhenAPageOpensANewTabForALinkThenItsFirstLoadIsALink() {
        // WebKit's first load in a new tab doesn't reliably carry the click or the opener page.
        tabExtension.noteOpenedForLink(from: URL(string: "https://www.w3schools.com/")!)
        perform(makeNavigation(to: duckAIURL, type: .other, from: duckAIURL))

        XCTAssertEqual(firedVias, ["link"])
    }

    func testWhenTheOpenerPageIsUnknownThenTheNewTabStillCountsAsALink() {
        tabExtension.noteOpenedForLink(from: nil)
        perform(makeNavigation(to: duckAIURL, type: .other))

        XCTAssertEqual(firedVias, ["link"])
    }

    func testWhenDuckAIOrDuckDuckGoOpensANewTabThenNothingIsReported() {
        tabExtension.noteOpenedForLink(from: URL(string: "https://duck.ai/chat")!)
        perform(makeNavigation(to: duckAIURL, type: .other))
        tabExtension.noteOpenedForLink(from: URL(string: "https://duckduckgo.com/?q=test")!)
        perform(makeNavigation(to: duckAIURL, type: .other))

        XCTAssertEqual(firedVias, [])
    }

    func testThatTheLinkOpenerOnlyAppliesToTheNewTabsFirstLoad() {
        tabExtension.noteOpenedForLink(from: URL(string: "https://www.w3schools.com/")!)
        perform(makeNavigation(to: duckAIURL, type: .other))
        perform(makeNavigation(to: duckAIURL, type: .other))

        XCTAssertEqual(firedVias, ["link"])
    }

    // MARK: - Redirect pages

    func testWhenALinkGoesThroughALinkWrapperThenTheRedirectToDuckAIIsALink() {
        let wrapperURL = URL(string: "https://www.google.com/url?q=https://duck.ai/")!
        perform(makeNavigation(to: wrapperURL, type: .linkActivated(isMiddleClick: false), from: URL(string: "https://www.google.com/search?q=duck.ai")!))
        perform(makeNavigation(to: duckAIURL, type: .redirect(.client(delay: 0)), from: wrapperURL))

        XCTAssertEqual(firedVias, ["link"])
    }

    func testThatAChainOfRedirectPagesKeepsTheOriginalVia() {
        let firstWrapperURL = URL(string: "https://t.co/abc")!
        let secondWrapperURL = URL(string: "https://bit.ly/abc")!
        perform(makeNavigation(to: firstWrapperURL, type: .linkActivated(isMiddleClick: false)))
        perform(makeNavigation(to: secondWrapperURL, type: .redirect(.client(delay: 0)), from: firstWrapperURL))
        perform(makeNavigation(to: duckAIURL, type: .redirect(.client(delay: 0)), from: secondWrapperURL))

        XCTAssertEqual(firedVias, ["link"])
    }

    func testThatAClientRedirectAfterDuckAILoadedDoesNotCountAgain() {
        content.send(.aiChat(duckAIURL, source: .userEntered("duck.ai")))
        perform(makeNavigation(to: duckAIURL, type: .custom(.userEnteredUrl)))
        perform(makeNavigation(to: URL(string: "https://duck.ai/chat")!, type: .redirect(.client(delay: 0)), from: duckAIURL))

        XCTAssertEqual(firedVias, ["typed"])
    }

    func testThatAnotherNavigationDropsTheViaARedirectPageWouldHaveCarried() {
        let wrapperURL = URL(string: "https://www.google.com/url?q=https://duck.ai/")!
        perform(makeNavigation(to: wrapperURL, type: .linkActivated(isMiddleClick: false)))
        perform(makeNavigation(to: URL(string: "https://example.com/")!, type: .custom(.ui)))
        perform(makeNavigation(to: duckAIURL, type: .redirect(.client(delay: 0))))

        XCTAssertEqual(firedVias, [])
    }

    // MARK: - Attributed sources

    func testWhenDuckAIIsTypedInTheNewTabPageSearchBoxThenItIsADirectNavigation() {
        let handler = attachChatUserScript()

        content.send(.aiChat(duckAIURL, source: .attributedUI(.directNewTabPage)))
        perform(makeNavigation(to: duckAIURL, type: .custom(.ui)))

        XCTAssertEqual(firedVias, ["new_tab_page"])
        XCTAssertEqual(handler.directNavigationFallback, .directNewTabPage)
    }

    func testWhenDuckAIOrDuckDuckGoLinksToDuckAIThenTheChatIsAttributedToTheLinkWithoutAPixel() {
        let cases: [(sourceURL: URL, expected: AIChatConversationSource)] = [
            (URL(string: "https://duck.ai/chat")!, .duckAILink),
            (URL(string: "https://duckduckgo.com/?q=test&ia=chat")!, .duckAILink),
            (URL(string: "https://duckduckgo.com/?q=test")!, .duckDuckGoLink),
        ]
        for (sourceURL, expected) in cases {
            tabExtension = makeTabExtension()
            let handler = attachChatUserScript()

            perform(makeNavigation(to: duckAIURL, type: .linkActivated(isMiddleClick: false), from: sourceURL))

            XCTAssertEqual(handler.directNavigationFallback, expected, "\(sourceURL)")
        }
        XCTAssertEqual(firedVias, [])
    }

    func testWhenDuckAIOrDuckDuckGoOpensANewTabThenTheChatIsAttributedToTheLink() {
        let cases: [(sourceURL: URL, expected: AIChatConversationSource)] = [
            (URL(string: "https://duck.ai/chat")!, .duckAILink),
            (URL(string: "https://duckduckgo.com/?q=test")!, .duckDuckGoLink),
        ]
        for (sourceURL, expected) in cases {
            tabExtension = makeTabExtension()
            let handler = attachChatUserScript()

            tabExtension.noteOpenedForLink(from: sourceURL)
            perform(makeNavigation(to: duckAIURL, type: .other))

            XCTAssertEqual(handler.directNavigationFallback, expected, "\(sourceURL)")
        }
        XCTAssertEqual(firedVias, [])
    }

    func testWhenDuckAIOpensItsOwnLinkFromNativeUIThenTheChatIsAttributedToTheLink() {
        let handler = attachChatUserScript()

        content.send(.aiChat(duckAIURL, source: .attributedUI(.duckAILink)))
        perform(makeNavigation(to: duckAIURL, type: .custom(.ui)))

        XCTAssertEqual(handler.directNavigationFallback, .duckAILink)
        XCTAssertEqual(firedVias, [])
    }

    func testThatAThirdPartyLinkIsStillADirectLink() {
        let handler = attachChatUserScript()

        perform(makeNavigation(to: duckAIURL, type: .linkActivated(isMiddleClick: false)))

        XCTAssertEqual(handler.directNavigationFallback, .directLink)
        XCTAssertEqual(firedVias, ["link"])
    }

    func testThatALinkThroughARedirectPageKeepsItsAttribution() {
        let handler = attachChatUserScript()
        let redirectPage = URL(string: "https://example.com/redirect")!

        perform(makeNavigation(to: redirectPage, type: .linkActivated(isMiddleClick: false), from: URL(string: "https://duckduckgo.com/?q=test")!))
        perform(makeNavigation(to: duckAIURL, type: .redirect(.client(delay: 0))))

        XCTAssertEqual(handler.directNavigationFallback, .duckDuckGoLink)
        XCTAssertEqual(firedVias, [])
    }

    func testThatTheHomepageHandoffKeepsItsOwnSource() {
        let handler = attachChatUserScript()
        let homepageFunnelURL = URL(string: "https://duck.ai/chat?ia=chat&duckai=1&home=1&prompt=1&origin=funnel_home_website&t=h_")!

        perform(makeNavigation(to: homepageFunnelURL, type: .linkActivated(isMiddleClick: false), from: URL(string: "https://duckduckgo.com/")!))

        XCTAssertNil(handler.directNavigationFallback)
    }

    func testThatANativeSurfaceLoadWithoutAnOriginIsNotAttributed() {
        let handler = attachChatUserScript()

        content.send(.aiChat(duckAIURL, source: .ui))
        perform(makeNavigation(to: duckAIURL, type: .custom(.ui)))

        XCTAssertNil(handler.directNavigationFallback)
        XCTAssertEqual(firedVias, [])
    }

    // MARK: - No pixel

    func testThatLoadsTheUserDidNotStartTowardDuckAIReportNothing() {
        let navigationTypes: [NavigationType] = [
            .custom(.ui),
            .reload,
            .backForward(distance: -1),
            .sessionRestoration,
            .redirect(.client(delay: 0)),
            .other,
            .formSubmitted,
        ]
        for navigationType in navigationTypes {
            perform(makeNavigation(to: duckAIURL, type: navigationType))
        }

        XCTAssertEqual(firedVias, [])
    }

    func testWhenTheContentWasNotTypedThenAUserEnteredNavigationReportsNothing() {
        content.send(.aiChat(duckAIURL, source: .ui))
        perform(makeNavigation(to: duckAIURL, type: .custom(.userEnteredUrl)))

        XCTAssertEqual(firedVias, [])
    }

    func testThatTheSidebarReportsNothing() {
        tabExtension = makeTabExtension(isLoadedInSidebar: true)
        content.send(.aiChat(duckAIURL, source: .userEntered("duck.ai")))
        perform(makeNavigation(to: duckAIURL, type: .custom(.userEnteredUrl)))

        XCTAssertEqual(firedVias, [])
    }

    func testThatLinksFromDuckAIOrDuckDuckGoReportNothing() {
        perform(makeNavigation(to: duckAIURL, type: .linkActivated(isMiddleClick: false), from: URL(string: "https://duck.ai/chat")!))
        perform(makeNavigation(to: duckAIURL, type: .linkActivated(isMiddleClick: false), from: URL(string: "https://duckduckgo.com/?q=test")!))

        XCTAssertEqual(firedVias, [])
    }

    func testThatAChatTheHomepageHandsOverReportsNothing() {
        let homepageFunnelURL = URL(string: "https://duck.ai/chat?ia=chat&duckai=1&home=1&prompt=1&origin=funnel_home_website&t=h_")!
        perform(makeNavigation(to: homepageFunnelURL, type: .linkActivated(isMiddleClick: false)))

        XCTAssertEqual(firedVias, [])
    }

    func testThatANavigationThatDoesNotLandOnDuckAIReportsNothing() {
        let url = URL(string: "https://example.com/")!
        content.send(.url(url, source: .userEntered("example.com")))
        perform(makeNavigation(to: url, type: .custom(.userEnteredUrl)))

        XCTAssertEqual(firedVias, [])
    }

    func testThatReloadingAfterADirectNavigationReportsNothingMore() {
        content.send(.aiChat(duckAIURL, source: .userEntered("duck.ai")))
        perform(makeNavigation(to: duckAIURL, type: .custom(.userEnteredUrl)))
        perform(makeNavigation(to: duckAIURL, type: .reload))

        XCTAssertEqual(firedVias, ["typed"])
    }

    // MARK: - Parameters

    func testThatTheSettingsAreReported() {
        let combinations: [(enabled: Bool, toggle: Bool)] = [(true, true), (true, false), (false, true), (false, false)]
        for combination in combinations {
            preferencesStorage.isAIFeaturesEnabled = combination.enabled
            preferencesStorage.showSearchAndDuckAIToggle = combination.toggle
            perform(makeNavigation(to: duckAIURL, type: .custom(.historyEntry)))
        }

        XCTAssertEqual(firedPixels.map { $0?["duckai_enabled"] }, ["true", "true", "false", "false"])
        XCTAssertEqual(firedPixels.map { $0?["toggle_enabled"] }, ["true", "false", "false", "false"])
    }

    func testThatThePixelFiresDailyAndCounted() {
        perform(makeNavigation(to: duckAIURL, type: .custom(.historyEntry)))

        XCTAssertEqual(pixelFiring.actualFireCalls.map(\.frequency), [.dailyAndCount])
    }

    // MARK: - Script replacement

    /// Content-blocking updates replace the script while a local summary runs. Its output reaches the
    /// page through the script that has the page's web view, so the new one needs it straight away.
    func testWhenScriptsAreReplacedThenTheNewScriptGetsTheWebViewStraightAway() {
        let webViews = PassthroughSubject<WKWebView, Never>()
        tabExtension = AIChatTabExtension(scriptsPublisher: scripts,
                                          webViewPublisher: webViews,
                                          contentPublisher: content,
                                          isLoadedInSidebar: false,
                                          isTabBurner: false,
                                          featureDiscovery: MockFeatureDiscovery(),
                                          featureFlagger: MockFeatureFlagger(),
                                          duckAiNativeStorageHandler: nil,
                                          burnerDuckAiStorageRegistry: nil,
                                          preferencesStorage: preferencesStorage,
                                          pixelFiring: pixelFiring)
        let webView = WKWebView()
        webViews.send(webView)
        let userScript = AIChatUserScript(handler: MockAIChatUserScriptHandler(), urlSettings: AIChatMockDebugSettings())

        scripts.send(MockAIChatScriptsProvider(aiChatUserScript: userScript))

        XCTAssertTrue(userScript.webView === webView)
    }

    // MARK: - Chat source fallback

    func testThatTheChatGetsTheDirectNavigationAsItsFallbackSource() {
        let handler = MockAIChatUserScriptHandler()
        let userScript = AIChatUserScript(handler: handler, urlSettings: AIChatMockDebugSettings())
        scripts.send(MockAIChatScriptsProvider(aiChatUserScript: userScript))
        wait(until: self.tabExtension.aiChatUserScript === userScript)

        perform(makeNavigation(to: duckAIURL, type: .custom(.historyEntry)))

        XCTAssertEqual(handler.directNavigationFallback, .directHistory)
    }

    func testThatTheFallbackWaitsForTheChatsUserScript() {
        let handler = MockAIChatUserScriptHandler()
        let userScript = AIChatUserScript(handler: handler, urlSettings: AIChatMockDebugSettings())

        perform(makeNavigation(to: duckAIURL, type: .custom(.appOpenUrl)))
        scripts.send(MockAIChatScriptsProvider(aiChatUserScript: userScript))
        wait(until: handler.directNavigationFallback != nil)

        XCTAssertEqual(handler.directNavigationFallback, .directExternal)
    }

    // MARK: - Re-created tabs

    func testWhenARecreatedTabLoadsDuckAIThenTheChatGetsTheRecreationAsItsFallbackSource() {
        let cases: [(AIChatConversationSource, NavigationType)] = [
            (.sessionRestore, .sessionRestoration),
            (.sessionRestore, .custom(.ui)),
            (.reopenedTab, .sessionRestoration),
            (.tabCopy, .sessionRestoration),
        ]
        for (source, navigationType) in cases {
            tabExtension = makeTabExtension()
            let handler = attachChatUserScript()

            tabExtension.noteRecreated(as: source)
            perform(makeNavigation(to: duckAIURL, type: navigationType))

            XCTAssertEqual(handler.directNavigationFallback, source, "\(source) via \(navigationType)")
        }
        XCTAssertEqual(firedVias, [])
    }

    func testThatOnlyTheRecreatedTabsFirstLoadIsLabelled() {
        let handler = attachChatUserScript()

        tabExtension.noteRecreated(as: .reopenedTab)
        perform(makeNavigation(to: duckAIURL, type: .sessionRestoration))
        perform(makeNavigation(to: duckAIURL, type: .reload))

        XCTAssertNil(handler.directNavigationFallback)
    }

    func testWhenTheFirstLoadIsNotDuckAIThenTheRecreationIsUsedUp() {
        let handler = attachChatUserScript()

        tabExtension.noteRecreated(as: .sessionRestore)
        perform(makeNavigation(to: URL(string: "https://example.com/")!, type: .sessionRestoration))
        perform(makeNavigation(to: duckAIURL, type: .custom(.ui)))

        XCTAssertNil(handler.directNavigationFallback)
    }

    func testThatARecreatedHomepageHandoffKeepsItsOwnSource() {
        let handler = attachChatUserScript()
        let homepageFunnelURL = URL(string: "https://duck.ai/chat?ia=chat&duckai=1&home=1&prompt=1&origin=funnel_home_website&t=h_")!

        tabExtension.noteRecreated(as: .sessionRestore)
        perform(makeNavigation(to: homepageFunnelURL, type: .sessionRestoration))

        XCTAssertNil(handler.directNavigationFallback)
    }

    func testThatARecreatedSidebarChatIsLabelled() {
        tabExtension = makeTabExtension(isLoadedInSidebar: true)
        let handler = attachChatUserScript()

        tabExtension.noteRecreated(as: .sessionRestore)
        perform(makeNavigation(to: duckAIURL, type: .custom(.ui)))

        XCTAssertEqual(handler.directNavigationFallback, .sessionRestore)
    }

    func testThatTheRecreationWaitsForTheChatsUserScript() {
        let handler = MockAIChatUserScriptHandler()
        let userScript = AIChatUserScript(handler: handler, urlSettings: AIChatMockDebugSettings())

        tabExtension.noteRecreated(as: .tabCopy)
        perform(makeNavigation(to: duckAIURL, type: .sessionRestoration))
        scripts.send(MockAIChatScriptsProvider(aiChatUserScript: userScript))
        wait(until: handler.directNavigationFallback != nil)

        XCTAssertEqual(handler.directNavigationFallback, .tabCopy)
    }

    func testThatADirectNavigationBeatsTheRecreation() {
        let handler = attachChatUserScript()

        tabExtension.noteRecreated(as: .tabCopy)
        perform(makeNavigation(to: duckAIURL, type: .custom(.historyEntry)))

        XCTAssertEqual(handler.directNavigationFallback, .directHistory)
        XCTAssertEqual(firedVias, ["history"])
    }

    // MARK: - Sidebar links

    func testWhenALinkIsClickedInTheSidebarThenItOpensInASelectedTab() {
        for switchToNewTabWhenOpened in [false, true] {
            let behavior = AIChatTabExtension.sidebarLinkOpenBehavior(isMiddleButtonClick: false, modifierFlags: [],
                                                                      switchToNewTabWhenOpened: switchToNewTabWhenOpened)
            XCTAssertEqual(behavior, .newTab(selected: true))
        }
    }

    func testWhenALinkIsCommandClickedInTheSidebarThenItOpensInABackgroundTab() {
        let behavior = AIChatTabExtension.sidebarLinkOpenBehavior(isMiddleButtonClick: false, modifierFlags: .command,
                                                                  switchToNewTabWhenOpened: false)
        XCTAssertEqual(behavior, .newTab(selected: false))
    }

    func testWhenALinkIsMiddleClickedInTheSidebarThenItOpensInABackgroundTab() {
        let behavior = AIChatTabExtension.sidebarLinkOpenBehavior(isMiddleButtonClick: true, modifierFlags: [],
                                                                  switchToNewTabWhenOpened: false)
        XCTAssertEqual(behavior, .newTab(selected: false))
    }

    func testWhenALinkIsCommandShiftClickedInTheSidebarThenItOpensInASelectedTab() {
        let behavior = AIChatTabExtension.sidebarLinkOpenBehavior(isMiddleButtonClick: false, modifierFlags: [.command, .shift],
                                                                  switchToNewTabWhenOpened: false)
        XCTAssertEqual(behavior, .newTab(selected: true))
    }

    func testWhenNewTabsAreSelectedOnOpenThenACommandClickInTheSidebarSelectsTheTab() {
        let behavior = AIChatTabExtension.sidebarLinkOpenBehavior(isMiddleButtonClick: false, modifierFlags: .command,
                                                                  switchToNewTabWhenOpened: true)
        XCTAssertEqual(behavior, .newTab(selected: true))
    }

    func testWhenALinkIsCommandOptionClickedInTheSidebarThenItOpensInANewWindow() {
        let behavior = AIChatTabExtension.sidebarLinkOpenBehavior(isMiddleButtonClick: false, modifierFlags: [.command, .option],
                                                                  switchToNewTabWhenOpened: false)
        XCTAssertEqual(behavior, .newWindow(selected: false))
    }

    private func attachChatUserScript() -> MockAIChatUserScriptHandler {
        let handler = MockAIChatUserScriptHandler()
        let userScript = AIChatUserScript(handler: handler, urlSettings: AIChatMockDebugSettings())
        chatUserScript = userScript
        scripts.send(MockAIChatScriptsProvider(aiChatUserScript: userScript))
        wait(until: self.tabExtension.aiChatUserScript === userScript)
        return handler
    }

    private func wait(until condition: @escaping @autoclosure () -> Bool) {
        let predicate = NSPredicate { _, _ in condition() }
        wait(for: [XCTNSPredicateExpectation(predicate: predicate, object: nil)], timeout: 3)
    }
}

/// Records what the browser notes on a tab's Duck.ai extension, for tests that build real tabs.
final class AIChatTabExtensionMock: TabExtension, AIChatProtocol {

    private(set) var recreationSources: [AIChatConversationSource] = []

    var aiChatUserScript: AIChatUserScript? { nil }

    func noteRecreated(as source: AIChatConversationSource) {
        recreationSources.append(source)
    }

    func setAIChatNativeHandoffData(payload: AIChatPayload) {}
    func setAIChatRestorationData(_ data: AIChatRestorationData?) {}
    func submitAIChatNativePrompt(_ prompt: AIChatNativePrompt) {}
    func submitAIChatPageContext(_ pageContext: PageContextResponse) {}
    func submitAIChatSelectionContext(_ selection: AIChatSelectionContextData) {}
    func requestOpenSettings(params: AIChatOpenSettingsParams?) {}
    func noteAddressBarSuggestionNavigation(to url: URL) {}
    func noteOpenedForLink(from sourceURL: URL?) {}

    var pageContextRequestedPublisher: AnyPublisher<Void, Never> { Empty().eraseToAnyPublisher() }
    var pageContextConsumedPublisher: AnyPublisher<Void, Never> { Empty().eraseToAnyPublisher() }
    var pageContextRemovedPublisher: AnyPublisher<Void, Never> { Empty().eraseToAnyPublisher() }
    var pageContextAddedPublisher: AnyPublisher<Void, Never> { Empty().eraseToAnyPublisher() }
    var chatRestorationDataPublisher: AnyPublisher<AIChatRestorationData?, Never> { Empty().eraseToAnyPublisher() }
    var responseReceivedPublisher: AnyPublisher<Void, Never> { Empty().eraseToAnyPublisher() }

    func getPublicProtocol() -> AIChatProtocol { self }

    /// Swaps in a mock for every tab built with the default builder. Set
    /// `TestTabExtensionsBuilder.shared` back to `.default` when done.
    static func installForAllTabs() -> Recorder {
        let recorder = Recorder()
        TestTabExtensionsBuilder.shared = TestTabExtensionsBuilder(load: [AIChatTabExtensionMock.self]) { builder in { _, _ in
            builder.override {
                let mock = AIChatTabExtensionMock()
                recorder.mocks.append(mock)
                return mock
            }
        }}
        return recorder
    }

    final class Recorder {
        fileprivate(set) var mocks: [AIChatTabExtensionMock] = []
        var recreationSources: [AIChatConversationSource] { mocks.flatMap(\.recreationSources) }
    }
}
