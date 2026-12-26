//
//  NewTabPageOmnibarActionsHandlerTests.swift
//
//  Copyright © 2025 DuckDuckGo. All rights reserved.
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

import XCTest
@testable import DuckDuckGo_Privacy_Browser
import NewTabPage
import AIChat
import Common
import FoundationExtensions
import Combine
import PixelKit
import PrivacyConfig

final class NewTabPageOmnibarActionsHandlerTests: XCTestCase {

    private var handler: NewTabPageOmnibarActionsHandler!
    private var promptHandler: AIChatPromptHandler!
    private var windowControllersManager: WindowControllersManager!
    private var tabsPreferences: TabsPreferences!
    private var tab: Tab!
    private var window: NSWindow!
    private var termsUserDefaults: UserDefaults!
    private var featureFlagger: MockFeatureFlagger!

    private var firedPixels: [String] = []
    private var firedEvents: [PixelKit.Event] = []

    @MainActor
    override func setUp() {
        autoreleasepool {
            firedPixels = []
            firedEvents = []
            featureFlagger = MockFeatureFlagger(featuresStub: ["aiChatNativeTermsOfService": true])
            termsUserDefaults = UserDefaults(suiteName: String(describing: Self.self))
            termsUserDefaults.removePersistentDomain(forName: String(describing: Self.self))
            promptHandler = AIChatPromptHandler.shared
            windowControllersManager = Application.appDelegate.windowControllersManager
            tabsPreferences = TabsPreferences(persistor: MockTabsPreferencesPersistor(), windowControllersManager: windowControllersManager)
            handler = NewTabPageOmnibarActionsHandler(
                promptHandler: promptHandler,
                windowControllersManager: windowControllersManager,
                tabsPreferences: tabsPreferences,
                historyCoordinator: Application.appDelegate.historyCoordinator,
                aiChatDeleter: AIChatDeleter(historyCleaner: HistoryCleaner(
                    featureFlagger: Application.appDelegate.featureFlagger,
                    privacyConfig: Application.appDelegate.privacyFeatures.contentBlocking.privacyConfigurationManager,
                    nativeStorageHandler: Application.appDelegate.duckAiNativeStorageHandler,
                    featureFlagProvider: AIChatFeatureFlagProvider(featureFlagger: Application.appDelegate.featureFlagger)
                )),
                termsOfServiceDisclaimer: DuckAiTermsOfServiceDisclaimer(
                    featureFlagger: featureFlagger,
                    store: DuckAiTermsOfServiceStore(keyValueStore: termsUserDefaults, notificationCenter: NotificationCenter())
                ),
                isShiftPressed: { false },
                isCommandPressed: { false },
                firePixel: { [weak self] event in
                    self?.firedPixels.append(event.name)
                    self?.firedEvents.append(event)
                },
                isPageContextErrorsEnabled: { false }
            )
            tab = Tab(content: .none)
            window = WindowsManager.openNewWindow(with: tab)!
        }
    }

    override func tearDown() {
        autoreleasepool {
            firedPixels = []
            firedEvents = []
            promptHandler = nil
            windowControllersManager = nil
            tabsPreferences = nil
            termsUserDefaults.removePersistentDomain(forName: String(describing: Self.self))
            termsUserDefaults = nil
            featureFlagger = nil
            handler = nil
            tab = nil
            window?.close()
            window = nil
        }
    }

    /// Parameters of the one `new-tab-page_prompt_submitted` fired so far.
    private func promptSubmittedParameters() -> [String: String]? {
        let submitted = firedEvents.filter { $0.name == NewTabPagePixel.promptSubmitted(hasPastedText: false, newChatModel: nil).name }
        XCTAssertEqual(submitted.count, 1)
        return submitted.first?.parameters
    }

    @MainActor
    func testWhenSubmitSearchOnSameTab_ThenSearchURLOpens() {
        let target: NewTabPageDataModel.OpenTarget = .sameTab

        handler.submitSearch("duckduckgo", target: target)

        XCTAssertEqual(windowControllersManager.lastKeyMainWindowController?.activeTab?.url?.absoluteString, "https://duckduckgo.com/?q=duckduckgo")
    }

    @MainActor
    func testWhenSubmitSearchOnNewTab_ThenNewTabOpensWithSearchURL() {
        let target: NewTabPageDataModel.OpenTarget = .newTab

        handler.submitSearch("duckduckgo", target: target)

        XCTAssertEqual(windowControllersManager.lastKeyMainWindowController?.mainViewController.tabCollectionViewModel.tabs.last?.url?.absoluteString, "https://duckduckgo.com/?q=duckduckgo")
        XCTAssertEqual(windowControllersManager.lastKeyMainWindowController?.mainViewController.tabCollectionViewModel.tabs.count, 2)
    }

    @MainActor
    func testWhenSubmitSearchContainsURL_ThenTabNavigatesDirectlyURL() {
        let target: NewTabPageDataModel.OpenTarget = .sameTab

        handler.submitSearch("wikipedia.org", target: target)

        XCTAssertEqual(windowControllersManager.lastKeyMainWindowController?.mainViewController.tabCollectionViewModel.tabs.last?.url?.absoluteString, "http://wikipedia.org/")
        XCTAssertEqual(windowControllersManager.lastKeyMainWindowController?.mainViewController.tabCollectionViewModel.tabs.count, 1)
    }

    @MainActor
    func testWhenSubmitAIChatOnSameTab_ThenAIChatOpens() {
        let target: NewTabPageDataModel.OpenTarget = .sameTab

        handler.submitChat("duckduckgo", target: target, modelId: nil, images: nil, mode: nil, toolChoice: nil, reasoningEffort: nil, pageContexts: nil, files: nil, textPasted: nil, aiTermsAccepted: false)

        XCTAssert(windowControllersManager.lastKeyMainWindowController?.mainViewController.tabCollectionViewModel.tabs.last?.url?.isDuckAIURL ?? false)
        XCTAssertEqual(windowControllersManager.lastKeyMainWindowController?.mainViewController.tabCollectionViewModel.tabs.count, 1)
        XCTAssertEqual(promptSubmittedParameters(), ["has_pasted_text": "false"])
    }

    @MainActor
    func testWhenSubmitAIChatOnNewTab_ThenNewTabOpensWithAIChat() {
        let target: NewTabPageDataModel.OpenTarget = .newTab

        handler.submitChat("duckduckgo", target: target, modelId: nil, images: nil, mode: nil, toolChoice: nil, reasoningEffort: nil, pageContexts: nil, files: nil, textPasted: nil, aiTermsAccepted: false)

        XCTAssert(windowControllersManager.lastKeyMainWindowController?.mainViewController.tabCollectionViewModel.tabs.last?.url?.isDuckAIURL ?? false)
        XCTAssertEqual(windowControllersManager.lastKeyMainWindowController?.mainViewController.tabCollectionViewModel.tabs.count, 2)
    }

    @MainActor
    func testWhenSubmitAIChatWithReasoningEffort_ThenPromptUsesTypedReasoningEffort() {
        handler.submitChat("duckduckgo",
                           target: .sameTab,
                           modelId: "gpt-5.2",
                           images: nil,
                           mode: nil,
                           toolChoice: nil,
                           reasoningEffort: "low",
                           pageContexts: nil,
                           files: nil,
                           textPasted: nil,
                           aiTermsAccepted: false)

        let prompt = promptHandler.consumeData()
        let expectedPrompt = AIChatNativePrompt.queryPrompt("duckduckgo",
                                                           autoSubmit: true,
                                                           modelId: "gpt-5.2",
                                                           reasoningEffort: .low).withTermsAccepted(false)
        XCTAssertEqual(prompt, expectedPrompt)
    }

    @MainActor
    func testWhenSubmitAIChatWithAttachments_ThenPromptCarriesPageContextsAndFiles() {
        let context = NewTabPageDataModel.OmnibarPageContext(tabId: "tab-1", title: "Apple", url: "https://apple.com", favicon: NewTabPageDataModel.OmnibarTabFavicon(src: "data:image/png;base64,AAAA"), content: "## Apple", truncated: false, fullContentLength: 8)
        let file = NewTabPageDataModel.OmnibarPromptFile(data: "base64", fileName: "doc.pdf", mimeType: "application/pdf")

        handler.submitChat("compare",
                           target: .sameTab,
                           modelId: nil,
                           images: nil,
                           mode: nil,
                           toolChoice: nil,
                           reasoningEffort: nil,
                           pageContexts: [context],
                           files: [file],
                           textPasted: nil,
                           aiTermsAccepted: false)

        let prompt = promptHandler.consumeData()
        guard case .multiple(let contexts) = prompt?.pageContext else {
            return XCTFail("Expected multiple page contexts on the prompt")
        }
        XCTAssertEqual(contexts.count, 1)
        XCTAssertEqual(contexts.first?.tabId, "tab-1")
        XCTAssertEqual(contexts.first?.content, "## Apple")
        XCTAssertEqual(contexts.first?.favicon.first?.href, "data:image/png;base64,AAAA")

        guard case .query(let query) = prompt?.tool else {
            return XCTFail("Expected a query prompt")
        }
        XCTAssertEqual(query.files?.first?.fileName, "doc.pdf")
        XCTAssertEqual(query.files?.first?.mimeType, "application/pdf")
    }

    @MainActor
    func testWhenSubmitAIChatWithPDFTabContext_ThenPromptCarriesPDFTypeAndData() {
        let context = NewTabPageDataModel.OmnibarPageContext(tabId: "tab-1", title: "Report", url: "https://example.com/report.pdf", favicon: nil, content: "", truncated: false, fullContentLength: 0, mimeType: "application/pdf", data: "JVBERi0=")

        handler.submitChat("summarize", target: .sameTab, modelId: nil, images: nil, mode: nil, toolChoice: nil, reasoningEffort: nil, pageContexts: [context], files: nil, textPasted: nil, aiTermsAccepted: false)

        guard case .multiple(let contexts) = promptHandler.consumeData()?.pageContext else {
            return XCTFail("Expected multiple page contexts on the prompt")
        }
        XCTAssertEqual(contexts.first?.mimeType, "application/pdf")
        XCTAssertEqual(contexts.first?.data, "JVBERi0=")
    }

    @MainActor
    func testWhenSubmitAIChatWithHTMLTabContext_ThenPromptDefaultsToHTML() {
        let context = NewTabPageDataModel.OmnibarPageContext(tabId: "tab-1", title: "Apple", url: "https://apple.com", favicon: nil, content: "## Apple", truncated: false, fullContentLength: 8)

        handler.submitChat("summarize", target: .sameTab, modelId: nil, images: nil, mode: nil, toolChoice: nil, reasoningEffort: nil, pageContexts: [context], files: nil, textPasted: nil, aiTermsAccepted: false)

        guard case .multiple(let contexts) = promptHandler.consumeData()?.pageContext else {
            return XCTFail("Expected multiple page contexts on the prompt")
        }
        XCTAssertEqual(contexts.first?.mimeType, "text/html")
        XCTAssertNil(contexts.first?.data)
    }

    @MainActor
    func testWhenSubmitAIChatWithPastedText_ThenPromptCarriesIt() {
        handler.submitChat("summarize",
                           target: .sameTab,
                           modelId: nil,
                           images: nil,
                           mode: nil,
                           toolChoice: nil,
                           reasoningEffort: nil,
                           pageContexts: nil,
                           files: nil,
                           textPasted: [NewTabPageDataModel.OmnibarPromptPastedText(content: "long paste")],
                           aiTermsAccepted: false)

        guard case .query(let query) = promptHandler.consumeData()?.tool else {
            return XCTFail("Expected a query prompt")
        }
        XCTAssertEqual(query.attachments.textPasted, [AIChatNativePrompt.NativePromptPastedText(content: "long paste")])
        XCTAssertEqual(promptSubmittedParameters(), ["has_pasted_text": "true"])
    }

    @MainActor
    func testWhenSubmitAIChatWithEmptyPastedText_ThenPromptOmitsIt() {
        handler.submitChat("summarize", target: .sameTab, modelId: nil, images: nil, mode: nil, toolChoice: nil, reasoningEffort: nil, pageContexts: nil, files: nil, textPasted: [], aiTermsAccepted: false)

        guard case .query(let query) = promptHandler.consumeData()?.tool else {
            return XCTFail("Expected a query prompt")
        }
        XCTAssertNil(query.attachments.textPasted)
        XCTAssertEqual(promptSubmittedParameters(), ["has_pasted_text": "false"])
    }

    // MARK: - Terms of Service

    @MainActor
    func testWhenSubmitAIChatAcceptingTerms_ThenPromptCarriesTermsAcceptedAndAcceptanceIsRecorded() {
        submitChat(aiTermsAccepted: true)

        XCTAssertEqual(promptHandler.consumeData()?.termsAccepted, true)
        XCTAssertTrue(termsStore.hasAccepted)
    }

    @MainActor
    func testWhenSubmitAIChatWithoutAcceptingTerms_ThenPromptIsNotMarkedAsSentWithAsk() {
        submitChat(aiTermsAccepted: false)

        XCTAssertEqual(promptHandler.consumeData()?.termsAccepted, false)
        XCTAssertFalse(termsStore.hasAccepted)
    }

    @MainActor
    /// The bridge drops the marker while the feature is off, so only the record matters here.
    func testWhenSubmitAIChatAcceptingTermsWithFeatureOff_ThenNothingIsAccepted() {
        featureFlagger.featuresStub = ["aiChatNativeTermsOfService": false]

        submitChat(aiTermsAccepted: true)

        XCTAssertFalse(termsStore.hasAccepted)
    }

    @MainActor
    private func submitChat(aiTermsAccepted: Bool) {
        handler.submitChat("duckduckgo", target: .sameTab, modelId: nil, images: nil, mode: nil, toolChoice: nil, reasoningEffort: nil, pageContexts: nil, files: nil, textPasted: nil, aiTermsAccepted: aiTermsAccepted)
    }

    private var termsStore: DuckAiTermsOfServiceStore {
        DuckAiTermsOfServiceStore(keyValueStore: termsUserDefaults)
    }

    // MARK: - openAiChat pixels

    @MainActor
    func testOpenAiChatPinnedMouseFiresCorrectPixel() {
        handler.openAiChat("chat-1", isPinned: true, trigger: .mouse, target: .sameTab)
        XCTAssertEqual(firedPixels, ["new-tab-page_aichat_recent_chat_selected_pinned_mouse"])
    }

    @MainActor
    func testOpenAiChatPinnedKeyboardFiresCorrectPixel() {
        handler.openAiChat("chat-1", isPinned: true, trigger: .keyboard, target: .sameTab)
        XCTAssertEqual(firedPixels, ["new-tab-page_aichat_recent_chat_selected_pinned_keyboard"])
    }

    @MainActor
    func testOpenAiChatUnpinnedMouseFiresCorrectPixel() {
        handler.openAiChat("chat-1", isPinned: false, trigger: .mouse, target: .sameTab)
        XCTAssertEqual(firedPixels, ["new-tab-page_aichat_recent_chat_selected_mouse"])
    }

    @MainActor
    func testOpenAiChatUnpinnedKeyboardFiresCorrectPixel() {
        handler.openAiChat("chat-1", isPinned: false, trigger: .keyboard, target: .sameTab)
        XCTAssertEqual(firedPixels, ["new-tab-page_aichat_recent_chat_selected_keyboard"])
    }

    // MARK: - viewAllAiChats

    @MainActor
    func testViewAllAiChats_opensNewAIChatTab() {
        handler.viewAllAiChats(target: .newTab)

        XCTAssert(windowControllersManager.lastKeyMainWindowController?.mainViewController.tabCollectionViewModel.tabs.last?.url?.isDuckAIURL ?? false)
        XCTAssertEqual(windowControllersManager.lastKeyMainWindowController?.mainViewController.tabCollectionViewModel.tabs.count, 2)
    }

 }
