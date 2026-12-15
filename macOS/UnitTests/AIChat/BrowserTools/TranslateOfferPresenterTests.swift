//
//  TranslateOfferPresenterTests.swift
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
@_spi(Testing) import PixelKit
import PrivacyConfig
import PrivacyConfigTestsUtils
import SharedTestUtilities
import Testing
import WebKit
@testable import DuckDuckGo_Privacy_Browser

@MainActor
@Suite("Translate dot and menu item in the browser tool prompt presenter")
struct TranslateDotPresenterTests {

    private let collection: TabCollectionViewModel
    private let presenter: BrowserToolPermissionPromptPresenter
    private let pixels = PixelKitMock()

    init() {
        collection = Self.collection(urls: ["https://a.example", "https://b.example"])
        presenter = Self.presenter(collections: [collection], pixelFiring: pixels)
    }

    private static func collection(urls: [String], burnerMode: BurnerMode = .regular) -> TabCollectionViewModel {
        let tabs: [AnyTab] = urls.map { .loaded(Tab(content: .url(URL(string: $0)!, credential: nil, source: .ui), burnerMode: burnerMode)) }
        return TabCollectionViewModel(tabCollection: TabCollection(tabs: tabs), pinnedTabsManagerProvider: nil, burnerMode: burnerMode)
    }

    private static func presenter(collections: [TabCollectionViewModel], pixelFiring: PixelFiring? = nil) -> BrowserToolPermissionPromptPresenter {
        let manager = WindowControllersManagerMock()
        manager.customAllTabCollectionViewModels = collections
        return BrowserToolPermissionPromptPresenter(windowControllersManager: manager, pixelFiring: pixelFiring) { _, _, _ in }
    }

    private func tabID(_ index: Int) -> TabIdentifier { collection.tabCollection.tabs[index].uuid }

    private func showsDot(_ index: Int) -> Bool { presenter.showsTranslateDot(for: tabID(index), in: collection) }

    @available(iOS 16, macOS 13, *)
    @Test("A foreign page shows the dot and offers the menu item in its language", .timeLimit(.minutes(1)))
    func foreignPage() {
        presenter.offerTranslation(languageCode: "es", tabID: tabID(0))

        #expect(showsDot(0))
        #expect(presenter.translateOfferLanguageCode(for: tabID(0)) == "es")
    }

    @available(iOS 16, macOS 13, *)
    @Test("A later foreign page replaces the language, and a page in the user's language shows neither", .timeLimit(.minutes(1)))
    func laterLoads() {
        presenter.offerTranslation(languageCode: "es", tabID: tabID(0))
        presenter.offerTranslation(languageCode: "fr", tabID: tabID(0))
        #expect(presenter.translateOfferLanguageCode(for: tabID(0)) == "fr")

        presenter.offerTranslation(languageCode: nil, tabID: tabID(0))
        #expect(presenter.translateOfferLanguageCode(for: tabID(0)) == nil)
        #expect(!showsDot(0))
    }

    @available(iOS 16, macOS 13, *)
    @Test("Translating clears the dot but keeps the menu item, also when the page is checked again", .timeLimit(.minutes(1)))
    func translateClearsDot() {
        presenter.offerTranslation(languageCode: "es", tabID: tabID(0))

        presenter.translate(tabID: tabID(0), in: collection)
        #expect(!showsDot(0))
        #expect(presenter.translateOfferLanguageCode(for: tabID(0)) == "es")

        presenter.offerTranslation(languageCode: "es", tabID: tabID(0))
        #expect(!showsDot(0))
    }

    @available(iOS 16, macOS 13, *)
    @Test("Opening the menu clears the dot, keeps the menu item, and the next foreign page shows the dot again", .timeLimit(.minutes(1)))
    func menuOpenClearsDot() {
        presenter.offerTranslation(languageCode: "es", tabID: tabID(0))
        presenter.offerTranslation(languageCode: "es", tabID: tabID(1))

        presenter.translateMenuWillOpen(for: tabID(0), dotShowing: true)
        #expect(!showsDot(0))
        #expect(showsDot(1))
        #expect(presenter.showsTranslateItem(for: tabID(0), in: collection))

        presenter.offerTranslation(languageCode: "es", tabID: tabID(0))
        #expect(!showsDot(0))

        presenter.offerTranslation(languageCode: nil, tabID: tabID(0))
        presenter.offerTranslation(languageCode: "fr", tabID: tabID(0))
        #expect(showsDot(0))
    }

    @available(iOS 16, macOS 13, *)
    @Test("The translate pixel's badge is whether the dot showed when the menu opened", .timeLimit(.minutes(1)), arguments: [false, true])
    func translateBadgeIsCapturedAtMenuOpen(dotShowedAtOpen: Bool) {
        presenter.offerTranslation(languageCode: "es", tabID: tabID(0))
        presenter.translateMenuWillOpen(for: tabID(0), dotShowing: dotShowedAtOpen)
        presenter.translate(tabID: tabID(0), in: collection)

        let fired = pixels.actualFireCalls.map(\.pixel).first { $0.name == "aichat_translate_offer_translate_clicked_macos" }
        #expect(fired?.parameters?["badge"] == String(dotShowedAtOpen))
    }

    @available(iOS 16, macOS 13, *)
    @Test("Opening the menu while the dot isn't drawn leaves it uncleared", .timeLimit(.minutes(1)))
    func menuOpenWithoutDrawnDotKeepsDot() {
        presenter.offerTranslation(languageCode: "es", tabID: tabID(0))

        presenter.translateMenuWillOpen(for: tabID(0), dotShowing: false)
        #expect(showsDot(0))
    }

    @available(iOS 16, macOS 13, *)
    @Test("Clearing on menu open doesn't refire the dot pixel", .timeLimit(.minutes(1)))
    func menuOpenDoesNotRefireDotShown() {
        presenter.offerTranslation(languageCode: "es", tabID: tabID(0))
        presenter.translateDotDidShow(for: tabID(0))
        presenter.translateMenuWillOpen(for: tabID(0), dotShowing: true)
        presenter.translateDotDidShow(for: tabID(0))

        #expect(pixels.actualFireCalls.map(\.pixel.name) == ["aichat_translate_offer_badge_shown_macos"])
    }

    @available(iOS 16, macOS 13, *)
    @Test("The dot pixel fires once per page and again for the next page", .timeLimit(.minutes(1)))
    func dotShownPixel() {
        presenter.translateDotDidShow(for: tabID(0))
        #expect(pixels.actualFireCalls.isEmpty)

        presenter.offerTranslation(languageCode: "es", tabID: tabID(0))
        presenter.translateDotDidShow(for: tabID(0))
        presenter.translateDotDidShow(for: tabID(0))
        #expect(pixels.actualFireCalls.map(\.pixel.name) == ["aichat_translate_offer_badge_shown_macos"])
        #expect(pixels.actualFireCalls.map(\.frequency) == [.dailyAndCount])

        presenter.offerTranslation(languageCode: nil, tabID: tabID(0))
        presenter.offerTranslation(languageCode: "es", tabID: tabID(0))
        presenter.translateDotDidShow(for: tabID(0))
        #expect(pixels.actualFireCalls.count == 2)
    }

    @available(iOS 16, macOS 13, *)
    @Test("The menu pixel fires when Translate runs, not when it is refused", .timeLimit(.minutes(1)))
    func menuTappedPixel() {
        presenter.translate(tabID: tabID(0), in: collection)
        #expect(pixels.actualFireCalls.isEmpty)

        presenter.offerTranslation(languageCode: "es", tabID: tabID(0))
        presenter.translate(tabID: tabID(0), in: collection)
        #expect(pixels.actualFireCalls.map(\.pixel.name) == ["aichat_translate_offer_translate_clicked_macos"])
        #expect(pixels.actualFireCalls.map(\.frequency) == [.dailyAndCount])
        #expect(pixels.actualFireCalls.first?.pixel.parameters == ["badge": "true"])
    }

    @available(iOS 16, macOS 13, *)
    @Test("The menu pixel reports badge false once the dot is gone", .timeLimit(.minutes(1)))
    func menuTappedPixelWithoutDot() {
        presenter.offerTranslation(languageCode: "es", tabID: tabID(0))
        presenter.translate(tabID: tabID(0), in: collection)
        presenter.translate(tabID: tabID(0), in: collection)
        #expect(pixels.actualFireCalls.map { $0.pixel.parameters?["badge"] } == ["true", "false"])
    }

    @available(iOS 16, macOS 13, *)
    @Test("The next foreign page shows the dot again", .timeLimit(.minutes(1)))
    func nextPageShowsDotAgain() {
        presenter.offerTranslation(languageCode: "es", tabID: tabID(0))
        presenter.translate(tabID: tabID(0), in: collection)

        presenter.offerTranslation(languageCode: nil, tabID: tabID(0))
        presenter.offerTranslation(languageCode: "es", tabID: tabID(0))
        #expect(showsDot(0))

        presenter.translate(tabID: tabID(0), in: collection)
        presenter.offerTranslation(languageCode: "de", tabID: tabID(0))
        #expect(showsDot(0))
    }

    @available(iOS 16, macOS 13, *)
    @Test("Another tab has no dot or item until its own foreign page", .timeLimit(.minutes(1)))
    func otherTabStartsFresh() {
        presenter.offerTranslation(languageCode: "es", tabID: tabID(0))

        #expect(!showsDot(1))
        #expect(presenter.translateOfferLanguageCode(for: tabID(1)) == nil)

        presenter.offerTranslation(languageCode: "fr", tabID: tabID(1))
        #expect(showsDot(1))
    }

    @available(iOS 16, macOS 13, *)
    @Test("Translating a tab without a foreign page changes nothing", .timeLimit(.minutes(1)))
    func translateWithoutForeignPage() {
        presenter.translate(tabID: tabID(0), in: collection)
        presenter.offerTranslation(languageCode: "es", tabID: tabID(0))

        #expect(showsDot(0))
    }

    @available(iOS 16, macOS 13, *)
    @Test("Translating a tab that is no longer selected keeps its dot", .timeLimit(.minutes(1)))
    func translateUnselectedTab() {
        presenter.offerTranslation(languageCode: "es", tabID: tabID(1))
        collection.select(at: .unpinned(0))

        presenter.translate(tabID: tabID(1), in: collection)

        #expect(showsDot(1))
    }

    @available(iOS 16, macOS 13, *)
    @Test("A closed tab's page goes away", .timeLimit(.minutes(1)))
    func closedTab() {
        let closedTabID = tabID(1)
        presenter.offerTranslation(languageCode: "es", tabID: closedTabID)
        collection.remove(at: .unpinned(1))
        presenter.offerTranslation(languageCode: "fr", tabID: tabID(0))

        #expect(presenter.translateOfferLanguageCode(for: closedTabID) == nil)
    }

    @available(iOS 16, macOS 13, *)
    @Test("A Fire Window never shows the dot or item", .timeLimit(.minutes(1)))
    func burner() {
        let burner = Self.collection(urls: ["https://a.example"], burnerMode: BurnerMode(isBurner: true))
        let presenter = Self.presenter(collections: [burner])
        let tabID = burner.tabCollection.tabs[0].uuid

        presenter.offerTranslation(languageCode: "es", tabID: tabID)

        #expect(!presenter.showsTranslateDot(for: tabID, in: burner))
        #expect(presenter.translateOfferLanguageCode(for: tabID) == nil)
    }
}

@MainActor
@Suite("Browser tool and local-model prompts take the Duck.ai button from the translate dot")
struct TranslateDotPriorityTests {

    private let tabs: [Tab]
    private let collection: TabCollectionViewModel
    private let windowController: MainWindowController
    private let presenter: BrowserToolPermissionPromptPresenter
    private let coordinator = ClientToolPermissionCoordinator(permissions: BrowserToolSitePermissions(permissionManager: PermissionManagerMock()))
    private let prompter = CapturingPrompter()

    init() {
        tabs = ["https://a.example", "https://b.example", "https://c.example"].map { Tab(content: .url(URL(string: $0)!, credential: nil, source: .ui)) }
        collection = TabCollectionViewModel(tabCollection: TabCollection(tabs: tabs), windowControllersManager: WindowControllersManagerMock())
        let mainViewController = MainViewController(tabCollectionViewModel: collection,
                                                    autofillPopoverPresenter: DefaultAutofillPopoverPresenter(pinningManager: MockPinningManager()),
                                                    aiChatSessionStore: AIChatSessionStore(featureFlagger: MockFeatureFlagger()))
        let windows = WindowControllersManagerMock()
        windowController = MainWindowController(window: MockWindow(isVisible: false), mainViewController: mainViewController,
                                                fireViewModel: Application.appDelegate.fireCoordinator.fireViewModel,
                                                themeManager: MockThemeManager())
        windows.mainWindowControllers = [windowController]
        presenter = BrowserToolPermissionPromptPresenter(windowControllersManager: windows) { _, _, _ in }
    }

    private func tab(_ index: Int) -> Tab { tabs[index] }

    private func showsDot(_ index: Int) -> Bool { presenter.showsTranslateDot(for: tab(index).uuid, in: collection) }

    /// Shows a tool prompt for the chat on `tab`, as Duck.ai asking to run a tool.
    private func showToolPrompt(for tab: Tab) async throws -> ClientToolPermissionPrompt {
        let coordinator = coordinator
        let prompter = prompter
        prompter.prompt = nil
        Task { _ = await coordinator.authorize(callID: UUID().uuidString, tool: SearchDownloadsBrowserTool(), prompter: prompter) }
        for _ in 0..<1000 where prompter.prompt == nil { await Task.yield() }
        let prompt = try #require(prompter.prompt)
        #expect(presenter.present(prompt, chatWebView: tab.webView, prompter: prompter))
        return prompt
    }

    /// Closes the prompt the way its chat does, so the call's authorization ends too.
    private func closeToolPrompt(_ prompt: ClientToolPermissionPrompt) {
        presenter.withdraw(requestID: prompt.requestID)
        coordinator.respond(to: prompt, decision: .dismiss, from: prompter)
    }

    private func select(_ index: Int) async {
        collection.select(at: .unpinned(index))
        for _ in 0..<20 { await Task.yield() }
    }

    @available(iOS 16, macOS 13, *)
    @Test("A tool prompt on the tab hides its dot and keeps its menu item, and the dot returns when the prompt closes",
          .timeLimit(.minutes(1)))
    func toolPromptOnTab() async throws {
        presenter.offerTranslation(languageCode: "es", tabID: tab(0).uuid)

        let prompt = try await showToolPrompt(for: tab(0))
        #expect(!showsDot(0))
        #expect(presenter.translateOfferLanguageCode(for: tab(0).uuid) == "es")

        closeToolPrompt(prompt)
        #expect(showsDot(0))
    }

    @available(iOS 16, macOS 13, *)
    @Test("A tool prompt showing in the window hides every tab's dot; hidden by a tab switch, it hides only its own tab's",
          .timeLimit(.minutes(1)))
    func toolPromptInWindow() async throws {
        presenter.offerTranslation(languageCode: "es", tabID: tab(0).uuid)
        presenter.offerTranslation(languageCode: "fr", tabID: tab(1).uuid)

        let prompt = try await showToolPrompt(for: tab(1))
        #expect(!showsDot(0))

        await select(0)
        #expect(showsDot(0))
        #expect(!showsDot(1))

        closeToolPrompt(prompt)
        #expect(showsDot(1))
    }

    @available(iOS 16, macOS 13, *)
    @Test("A page that turns foreign while a tool prompt shows gets its dot once the prompt closes", .timeLimit(.minutes(1)))
    func foreignPageDuringToolPrompt() async throws {
        let prompt = try await showToolPrompt(for: tab(0))
        presenter.offerTranslation(languageCode: "es", tabID: tab(0).uuid)
        #expect(!showsDot(0))

        closeToolPrompt(prompt)
        #expect(showsDot(0))
    }

    @available(iOS 16, macOS 13, *)
    @Test("The local-model prompt hides the dot in its window until it closes", .timeLimit(.minutes(1)))
    func localModelPrompt() {
        presenter.offerTranslation(languageCode: "es", tabID: tab(0).uuid)

        presenter.localModelPromptWillShow(in: windowController.window)
        #expect(!showsDot(0))
        #expect(presenter.translateOfferLanguageCode(for: tab(0).uuid) == "es")

        presenter.localModelPromptDidClose()
        #expect(showsDot(0))
    }

    @available(iOS 16, macOS 13, *)
    @Test("A local-model prompt in another window leaves the dot alone", .timeLimit(.minutes(1)))
    func localModelPromptElsewhere() {
        presenter.offerTranslation(languageCode: "es", tabID: tab(0).uuid)

        presenter.localModelPromptWillShow(in: NSWindow())

        #expect(showsDot(0))
    }
}

@MainActor
private final class CapturingPrompter: ClientToolPermissionPrompting {
    var prompt: ClientToolPermissionPrompt?
    func presentClientToolPermissionPrompt(_ prompt: ClientToolPermissionPrompt) -> Bool {
        self.prompt = prompt
        return true
    }
    func withdrawClientToolPermissionPrompt(requestID: String) {}
}

@MainActor
@Suite("Whether a tab may offer to translate its page")
struct TranslateOfferEligibilityTests {

    private static func canOffer(isFeatureOn: Bool = true, isWebPage: Bool = true, showsTranslationMenuItem: Bool = true,
                                 isPageAttachable: Bool = true, isSidebarOpen: Bool = false) -> Bool {
        PageContextTabExtension.canOfferTranslation(isFeatureOn: isFeatureOn, isWebPage: isWebPage, showsTranslationMenuItem: showsTranslationMenuItem,
                                                    isPageAttachable: isPageAttachable, isSidebarOpen: isSidebarOpen)
    }

    @available(iOS 16, macOS 13, *)
    @Test("An attachable web page offers while the flag and the translate setting are on and no sidebar is open", .timeLimit(.minutes(1)))
    func eligible() {
        #expect(Self.canOffer())
    }

    @available(iOS 16, macOS 13, *)
    @Test("Any failing condition stops the offer", .timeLimit(.minutes(1)))
    func ineligible() {
        #expect(!Self.canOffer(isFeatureOn: false))
        #expect(!Self.canOffer(isWebPage: false))
        #expect(!Self.canOffer(showsTranslationMenuItem: false))
        #expect(!Self.canOffer(isPageAttachable: false))
        #expect(!Self.canOffer(isSidebarOpen: true))
    }

    @available(iOS 16, macOS 13, *)
    @Test("Turning the flag off while an offer waits withdraws it", .timeLimit(.minutes(1)))
    func flagTurnsOff() async {
        let tab = Tab(content: .url(URL(string: "https://es.example")!, credential: nil, source: .ui))
        let windows = WindowControllersManagerMock()
        windows.customAllTabCollectionViewModels = [TabCollectionViewModel(tabCollection: TabCollection(tabs: [.loaded(tab)]), pinnedTabsManagerProvider: nil)]
        let flags = MockFeatureFlagger(featuresStub: [FeatureFlag.aiChatOfferTranslationAndSummarize.rawValue: true])
        let browserTools = AIChatBrowserToolsService(featureFlagger: flags, windowControllersManager: windows, historyCoordinator: HistoryCoordinatingMock(),
                                                     bookmarkManager: MockBookmarkManager(), permissionManager: PermissionManagerMock())
        let pageContext = PageContextTabExtension(scriptsPublisher: Empty<UserScripts, Never>(),
                                                  webViewPublisher: Empty<WKWebView, Never>(),
                                                  contentPublisher: Empty<Tab.TabContent, Never>(),
                                                  tabID: tab.uuid,
                                                  featureFlagger: flags,
                                                  privacyConfigurationManager: MockPrivacyConfigurationManager(),
                                                  extractionPixelHandler: PageContextExtractionPixelHandler(firePixel: { _ in }),
                                                  aiChatSessionStore: MockAIChatSessionStore(),
                                                  aiChatMenuConfiguration: MockAIChatConfig(),
                                                  isLoadedInSidebar: false,
                                                  faviconManagement: FaviconManagerMock(),
                                                  linkedPageLoader: NoLinkedPageLoader(),
                                                  browserTools: browserTools)
        browserTools.permissionPrompts.offerTranslation(languageCode: "es", tabID: tab.uuid)
        #expect(browserTools.permissionPrompts.translateOfferLanguageCode(for: tab.uuid) == "es")

        flags.featuresStub[FeatureFlag.aiChatOfferTranslationAndSummarize.rawValue] = false
        flags.triggerUpdate()
        for _ in 0..<20 { await Task.yield() }

        #expect(browserTools.permissionPrompts.translateOfferLanguageCode(for: tab.uuid) == nil)
        withExtendedLifetime(pageContext) {}
    }
}

private final class NoLinkedPageLoader: LinkedPageContextLoading {
    var sessionReadDomains = Set<String>()
    func load(_ url: URL) async -> LinkedPageContextLoadResult { .prevented("") }
}
