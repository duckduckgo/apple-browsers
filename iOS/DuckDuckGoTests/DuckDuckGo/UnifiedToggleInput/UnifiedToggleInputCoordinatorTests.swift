//
//  UnifiedToggleInputCoordinatorTests.swift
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
import AIChatTestingUtilities
import BrowserServicesKit
import BrowserServicesKitTestsUtils
import Combine
import AppStatistics
import AppTelemetry
import BrowserUtilities
import JavaScriptCore
@_spi(Testing) import PixelKit
@_spi(Testing) import Subscription
import UIKit
import UserScript
import WebKit
import XCTest
@testable import DuckDuckGo

@MainActor
final class UnifiedToggleInputCoordinatorTests: XCTestCase {

    private var sut: UnifiedToggleInputCoordinator!
    private var mockDelegate: MockUnifiedToggleInputDelegate!
    private var mockPreferences: MockAIChatPreferences!
    private var mockToggleModeStorage: MockToggleModeStorage!
    private var mockSubmissionMetrics: MockSwitchBarSubmissionMetrics!
    private var mockFeatureDiscovery: MockFeatureDiscovery!
    private var subscriptionManager: SubscriptionManagerMock!
    private var retainedBridgeReadyWebView: WKWebView?
    private var retainedBridgeReadyBroker: UserScriptMessageBroker?
    private var appOpenWindow: UIWindow?
    private weak var previousAppOpenKeyWindow: UIWindow?
    private var cancellables = Set<AnyCancellable>()

    override func setUp() {
        super.setUp()
        mockPreferences = MockAIChatPreferences()
        mockToggleModeStorage = MockToggleModeStorage()
        mockSubmissionMetrics = MockSwitchBarSubmissionMetrics()
        mockFeatureDiscovery = MockFeatureDiscovery()
        subscriptionManager = SubscriptionManagerMock()
        sut = UnifiedToggleInputCoordinator(
            host: .omnibar,
            isToggleEnabled: true,
            preferences: mockPreferences,
            subscriptionManager: subscriptionManager,
            toggleModeStorage: mockToggleModeStorage,
            switchBarSubmissionMetrics: mockSubmissionMetrics,
            featureDiscovery: mockFeatureDiscovery,
            updatedModelPickerFeature: MockUpdatedModelPickerFeature(isAvailable: false)
        )
        mockDelegate = MockUnifiedToggleInputDelegate()
        sut.delegate = mockDelegate
    }

    override func tearDown() {
        cancellables.removeAll()
        mockDelegate?.pendingInitialPromptRequest?.cancel()
        if appOpenWindow != nil {
            sut.viewController.deactivateInput()
            appOpenWindow?.isHidden = true
            appOpenWindow?.rootViewController = nil
            appOpenWindow = nil
            previousAppOpenKeyWindow?.makeKey()
            previousAppOpenKeyWindow = nil
        }
        sut = nil
        subscriptionManager = nil
        mockDelegate = nil
        mockPreferences = nil
        mockToggleModeStorage = nil
        mockSubmissionMetrics = nil
        mockFeatureDiscovery = nil
        retainedBridgeReadyWebView = nil
        retainedBridgeReadyBroker = nil
        super.tearDown()
    }

    func testTabSwitcherDraftRestoresItsPagesWithoutTheAttachmentPickerFlag() throws {
        let flags = MockFeatureFlagger(enabledFeatureFlags: [])
        let coordinator = UnifiedToggleInputCoordinator(host: .omnibar, isToggleEnabled: true,
                                                        preferences: mockPreferences, subscriptionManager: subscriptionManager,
                                                        featureFlagger: flags)
        coordinator.viewController.loadViewIfNeeded()
        let url = try XCTUnwrap(URL(string: "https://example.com"))
        let page = Tab(uid: "page", link: Link(title: nil, url: url), fireTab: false)
        coordinator.browserTabAttachmentSourceProvider = { tabID in
            MultiTabAttachmentSource(currentTabID: tabID, mode: .normal, tabsProvider: { [page] })
        }
        let attachment = UnifiedToggleInputTabAttachment(tabId: "page", title: "Example", url: url,
                                                         source: .tabPicker, isFromTabSwitcher: true)
        coordinator.stagePageAttachmentDraft([attachment], for: "disabled")
        coordinator.activateForTab("disabled")
        XCTAssertTrue(coordinator.viewController.currentAttachments.isEmpty)

        flags.enabledFeatureFlags = [.aiChatTabSwitcherMenus]
        coordinator.stagePageAttachmentDraft([attachment], for: "draft")
        coordinator.activateForTab("draft")
        XCTAssertEqual(coordinator.viewController.currentAttachments.compactMap(\.tabAttachment).map(\.tabId), ["page"])
        XCTAssertNotNil(coordinator.takeTabAttachmentRequest())
    }

    func testTabSwitcherDraftDropsUnavailablePagesWhenRestored() throws {
        for closesSource in [true, false] {
            let flags = MockFeatureFlagger(enabledFeatureFlags: [.aiChatTabSwitcherMenus])
            let coordinator = UnifiedToggleInputCoordinator(host: .omnibar, isToggleEnabled: true,
                                                            preferences: mockPreferences, subscriptionManager: subscriptionManager,
                                                            featureFlagger: flags)
            coordinator.viewController.loadViewIfNeeded()
            let url = try XCTUnwrap(URL(string: "https://example.com"))
            let page = Tab(uid: "page", link: Link(title: nil, url: url), fireTab: false)
            var sourceTabs = [page]
            coordinator.browserTabAttachmentSourceProvider = { tabID in
                MultiTabAttachmentSource(currentTabID: tabID, mode: .normal, tabsProvider: { sourceTabs })
            }
            let attachment = UnifiedToggleInputTabAttachment(tabId: "page", title: "Example", url: url,
                                                             source: .tabPicker, isFromTabSwitcher: true)
            coordinator.stagePageAttachmentDraft([attachment], for: "draft")
            coordinator.activateForTab("draft")
            coordinator.setText("retained draft")
            XCTAssertEqual(coordinator.viewController.currentAttachments.compactMap(\.tabAttachment).map(\.tabId), ["page"])
            coordinator.activateForTab("other")

            if closesSource {
                sourceTabs.removeAll()
            } else {
                flags.enabledFeatureFlags = []
            }

            coordinator.activateForTab("draft")
            XCTAssertTrue(coordinator.viewController.currentAttachments.isEmpty, closesSource ? "Source closed" : "Feature disabled")
            XCTAssertEqual(coordinator.currentText, "retained draft")
            XCTAssertNil(coordinator.takeTabAttachmentRequest())
        }
    }

    func testLinkPreviewDraftDeliversCapturedPageOnlyAfterSend() async throws {
        let flags = MockFeatureFlagger(enabledFeatureFlags: [.aiChatTabSwitcherMenus])
        let coordinator = UnifiedToggleInputCoordinator(host: .omnibar, isToggleEnabled: true,
                                                        preferences: mockPreferences, subscriptionManager: subscriptionManager,
                                                        featureFlagger: flags)
        coordinator.delegate = mockDelegate
        coordinator.viewController.loadViewIfNeeded()
        let page = AIChatPageContextData(title: "Example", favicon: [], url: "https://example.com/article",
                                         content: "Article text", truncated: false, fullContentLength: 12, tabId: "preview")
        coordinator.stagePageAttachmentDraft([try XCTUnwrap(UnifiedToggleInputTabAttachment(linkPreview: page))], for: "draft")
        coordinator.activateForTab("draft")

        XCTAssertEqual(coordinator.viewController.currentAttachments.map(\.fileName), ["Example"])
        XCTAssertNil(mockDelegate.pendingInitialPromptRequest)

        coordinator.unifiedToggleInputVC(coordinator.viewController, didSubmitText: " ", mode: .aiChat, trigger: .sendButton)
        XCTAssertNil(mockDelegate.pendingInitialPromptRequest)
        XCTAssertEqual(coordinator.viewController.currentAttachments.map(\.fileName), ["Example"])

        coordinator.unifiedToggleInputVC(coordinator.viewController, didSubmitText: "Summarize", mode: .aiChat, trigger: .sendButton)

        let request = try XCTUnwrap(mockDelegate.pendingInitialPromptRequest)
        let contexts = await request.contexts()
        XCTAssertEqual(request.validate(contexts), [page])

        flags.enabledFeatureFlags = []
        XCTAssertTrue(request.validate(contexts).isEmpty)
    }

    func testAttachmentLayoutUsesAttachMoreTabsFlagOnEveryHost() throws {
        func findStrip(in view: UIView) -> UnifiedToggleInputAttachmentsStripView? {
            if let strip = view as? UnifiedToggleInputAttachmentsStripView { return strip }
            return view.subviews.lazy.compactMap { findStrip(in: $0) }.first
        }

        for isEnabled in [false, true] {
            let featureFlagger = MockFeatureFlagger()
            featureFlagger.enabledFeatureFlags = isEnabled ? [.aiChatContextualAttachMoreTabs] : []
            for host: UnifiedToggleInputHost in [.omnibar, .contextualChat] {
                let coordinator = UnifiedToggleInputCoordinator(
                    host: host,
                    isToggleEnabled: host == .omnibar,
                    preferences: mockPreferences,
                    subscriptionManager: subscriptionManager,
                    featureFlagger: featureFlagger)
                coordinator.viewController.loadViewIfNeeded()
                let strip = try XCTUnwrap(findStrip(in: coordinator.viewController.view))
                let scrollView = try XCTUnwrap(strip.subviews.compactMap { $0 as? UIScrollView }.first)
                let stack = try XCTUnwrap(scrollView.subviews.compactMap { $0 as? UIStackView }.first)
                XCTAssertEqual(stack.spacing, isEnabled ? 4 : 10)
                XCTAssertEqual(scrollView.alwaysBounceHorizontal, !isEnabled)
            }
        }
    }

    func testRejectedStaleModelSelectionDoesNotCreatePendingChoice() {
        mockPreferences.selectedModelId = "free"
        sut.modelStore.models = [makeModel(id: "free", access: true, accessTier: ["free"]),
                                 makeModel(id: "paid", access: false, accessTier: ["plus"])]
        subscriptionManager.hasAppStoreProductsAvailable = false

        sut.handleModelSelection("paid")
        sut.modelStore.models = [makeModel(id: "free", access: true), makeModel(id: "paid", access: true)]
        sut.modelStore.onModelsUpdated?()

        XCTAssertEqual(sut.persistedModelId, "free")
        XCTAssertEqual(mockPreferences.selectedModelId, "free")
    }

    func testAvailabilityRefreshUpdatesPickerAndHeaderWithoutChangingSelection() async throws {
        mockPreferences.selectedModelId = "free"
        sut.modelStore.models = [makeModel(id: "free", access: true, accessTier: ["free"]),
                                 makeModel(id: "paid", access: false, accessTier: ["plus"])]
        for available in [false, true] {
            let refreshed = expectation(description: "header availability refreshed")
            sut.onSubscriptionUpsellAvailabilityChanged = { refreshed.fulfill() }
            subscriptionManager.hasAppStoreProductsAvailable = available
            await fulfillment(of: [refreshed], timeout: 1)

            let menu = try XCTUnwrap(sut.viewController.modelPickerMenu)
            XCTAssertEqual(menu.children.compactMap { $0 as? UIMenu }.flatMap(\.children).count, available ? 2 : 1)
            XCTAssertEqual(sut.persistedModelId, "free")
        }
    }

    // MARK: - Paste handler wiring

    func test_attachmentPasteHandlerWiredWhenEnabled() {
        let coordinator = UnifiedToggleInputCoordinator(
            host: .omnibar,
            isToggleEnabled: true,
            preferences: mockPreferences,
            attachmentPasteEnabled: true
        )
        XCTAssertNotNil(coordinator.viewController.attachmentPasteHandler)
    }

    // MARK: - Initial State

    func test_initialState() {
        XCTAssertEqual(sut.displayState, .hidden)
        XCTAssertEqual(sut.textState, .empty)
        XCTAssertEqual(sut.inputMode, .aiChat)
        XCTAssertFalse(sut.hasActiveChat)
    }

    func test_contextualChat_pixelSurfaceIsContextualChatNotAITab() {
        sut = UnifiedToggleInputCoordinator(
            host: .contextualChat,
            isToggleEnabled: false,
            preferences: mockPreferences,
            toggleModeStorage: mockToggleModeStorage,
            contextualStart: .expandedPreSubmit
        )

        XCTAssertFalse(sut.isAITabState)
        XCTAssertEqual(sut.pixelSurface, .contextualChat)
    }

    // MARK: - Tab mentions

    func testWhenSurfaceChangesBeforeMentionDismissalThenReportsOriginalSurfaceUnlessFeatureWasDisabled() async throws {
        let targetStates: [UnifiedToggleInputDisplayState] = [.omnibar(.active), .aiTab(.expanded)]
        for targetState in targetStates {
            for disablesFeature in [false, true] {
                let pixelKitMock = PixelKitMock()
                sut = makeMentionCoordinator(host: .contextualChat, pixelFiring: UTIPixelFiring(pixelKit: { pixelKitMock }))
                let feature = MentionAttachmentFeature()
                feature.state = .available(maximumTabAttachmentCount: 3)
                let tab = Tab(uid: "wiki", link: Link(title: "Wikipedia", url: URL(string: "https://wikipedia.org")!), fireTab: false)
                let source = MultiTabAttachmentSource(currentTabID: "wiki", mode: .normal, tabsProvider: { [tab] })
                sut.configureTabAttachments(source: source, feature: feature)
                let handler = try XCTUnwrap(sut.viewController.mentionHandler)
                let textView = MentionTestTextView()
                let window = UIWindow()
                window.addSubview(textView)
                defer { window.subviews.forEach { $0.removeFromSuperview() } }
                textView.text = "@wiki"
                textView.selectedRange = NSRange(location: 5, length: 0)
                let presented = expectation(description: "Mention shown before surface change")
                sut.onTabMentionSuggestionsChanged = { if $0 != nil { presented.fulfill() } }

                handler.textDidChange(in: textView)
                await fulfillment(of: [presented], timeout: 1)
                if disablesFeature {
                    feature.state = .unavailable
                }
                sut.displayState = targetState
                XCTAssertNotEqual(sut.pixelSurface, .contextualChat)
                sut.dismissTabMentions()
                sut.dismissTabMentions()
                if disablesFeature {
                    feature.state = .available(maximumTabAttachmentCount: 3)
                    sut.dismissTabMentions()
                }

                let calls = pixelKitMock.actualFireCalls.filter { $0.pixel.name.hasPrefix("aichat_unified_input_tab_picker_") }
                let expectedNames = disablesFeature
                    ? ["aichat_unified_input_tab_picker_shown"]
                    : ["aichat_unified_input_tab_picker_shown", "aichat_unified_input_tab_picker_canceled"]
                XCTAssertEqual(calls.map(\.pixel.name), expectedNames)
                for call in calls {
                    XCTAssertEqual(call.pixel.parameters, ["surface": "contextual_chat", "page_type": "contextual", "source": "mention"])
                    XCTAssertEqual(call.frequency, .dailyAndCount)
                }
            }
        }
    }

    func testWhenContextualMentionsAreEnabledThenShowsSuggestionsAndRejectsSelectionAfterDisabling() async throws {
        sut = makeMentionCoordinator(host: .contextualChat)
        let feature = MentionAttachmentFeature()
        let tab = Tab(uid: "wiki", link: Link(title: "Wikipedia", url: URL(string: "https://wikipedia.org")!), fireTab: false)
        let source = MultiTabAttachmentSource(currentTabID: "wiki", mode: .normal, tabsProvider: { [tab] })
        var attachCount = 0
        sut.onPageContextAttachRequested = { attachCount += 1 }
        sut.configureTabAttachments(source: source, feature: feature)
        let handler = try XCTUnwrap(sut.viewController.mentionHandler)
        let textView = MentionTestTextView()
        let window = UIWindow()
        window.addSubview(textView)
        defer { window.subviews.forEach { $0.removeFromSuperview() } }
        textView.text = "@wiki"
        textView.selectedRange = NSRange(location: 5, length: 0)
        let presented = expectation(description: "Contextual mention suggestions")
        var suggestions: [MultiTabMentionController.Suggestion]?
        sut.onTabMentionSuggestionsChanged = {
            suggestions = $0
            if $0 != nil { presented.fulfill() }
        }

        handler.textDidChange(in: textView)
        await fulfillment(of: [presented], timeout: 1)
        let candidate = try XCTUnwrap(suggestions?.first?.candidate)
        XCTAssertEqual(candidate.tabId, "wiki")

        feature.state = .unavailable
        sut.selectTabMention(candidate)

        XCTAssertNil(suggestions)
        XCTAssertEqual(attachCount, 0)
        XCTAssertTrue(sut.viewController.currentAttachments.isEmpty)
        XCTAssertEqual(textView.text, "@wiki")
    }

    func testWhenContextualMentionsAreDisabledThenDoesNotReadTabsOrPresentSuggestions() async {
        let pixelKitMock = PixelKitMock()
        sut = makeMentionCoordinator(host: .contextualChat, pixelFiring: UTIPixelFiring(pixelKit: { pixelKitMock }))
        let feature = MentionAttachmentFeature()
        feature.state = .unavailable
        var candidateReadCount = 0
        let source = MultiTabAttachmentSource(currentTabID: "wiki", mode: .normal, tabsProvider: {
            candidateReadCount += 1
            return []
        })
        let presented = expectation(description: "Disabled feature must not present suggestions")
        presented.isInverted = true
        sut.onTabMentionSuggestionsChanged = { if $0 != nil { presented.fulfill() } }
        sut.configureTabAttachments(source: source, feature: feature)
        let textView = MentionTestTextView()
        let window = UIWindow()
        window.addSubview(textView)
        defer { window.subviews.forEach { $0.removeFromSuperview() } }
        textView.text = "@wiki"
        textView.selectedRange = NSRange(location: 5, length: 0)

        sut.viewController.mentionHandler?.textDidChange(in: textView)
        sut.viewController.mentionHandler?.selectionDidChange(in: textView)

        await fulfillment(of: [presented], timeout: 0.1)
        XCTAssertNil(sut.viewController.mentionHandler)
        XCTAssertEqual(candidateReadCount, 0)
        XCTAssertEqual(textView.text, "@wiki")
        XCTAssertTrue(sut.viewController.currentAttachments.isEmpty)
        XCTAssertFalse(pixelKitMock.actualFireCalls.contains { $0.pixel.name.hasPrefix("aichat_unified_input_tab_picker_") })
    }

    func testWhenMentionsAreConfiguredOutsideContextualThenSearchStaysInactive() async throws {
        sut = makeMentionCoordinator(host: .omnibar)
        sut.displayState = .omnibar(.active)
        sut.syncInputModeFromExternalSource(.search)
        let tab = Tab(uid: "wiki", link: Link(title: "Wikipedia", url: URL(string: "https://wikipedia.org")!), fireTab: false)
        var candidateReadCount = 0
        let source = MultiTabAttachmentSource(currentTabID: "wiki", mode: .normal, tabsProvider: {
            candidateReadCount += 1
            return [tab]
        })
        sut.configureTabAttachments(source: source, feature: MentionAttachmentFeature())
        let handler = try XCTUnwrap(sut.viewController.mentionHandler)
        let textView = MentionTestTextView()
        let window = UIWindow()
        window.addSubview(textView)
        defer { window.subviews.forEach { $0.removeFromSuperview() } }
        textView.text = "@wiki"
        textView.selectedRange = NSRange(location: 5, length: 0)
        let presented = expectation(description: "No mention suggestions in search mode")
        presented.isInverted = true
        sut.onTabMentionSuggestionsChanged = { if $0 != nil { presented.fulfill() } }

        handler.textDidChange(in: textView)
        handler.selectionDidChange(in: textView)

        await fulfillment(of: [presented], timeout: 0.1)
        XCTAssertEqual(sut.inputMode, .search)
        XCTAssertEqual(candidateReadCount, 0)
        XCTAssertEqual(textView.text, "@wiki")
        XCTAssertTrue(sut.viewController.currentAttachments.isEmpty)
    }

    func testWhenMentionsAreConfiguredOutsideContextualThenDuckAISurfacesShowSuggestions() async throws {
        let states: [UnifiedToggleInputDisplayState] = [.omnibar(.active), .aiTab(.expanded)]
        for state in states {
            sut = makeMentionCoordinator(host: .omnibar)
            sut.displayState = state
            sut.syncInputModeFromExternalSource(.aiChat)
            let feature = MentionAttachmentFeature()
            let tab = Tab(uid: "wiki", link: Link(title: "Wikipedia", url: URL(string: "https://wikipedia.org")!), fireTab: false)
            let source = MultiTabAttachmentSource(currentTabID: "source", mode: .normal, tabsProvider: { [tab] })
            sut.configureTabAttachments(source: source, feature: feature)
            let handler = try XCTUnwrap(sut.viewController.mentionHandler)
            let textView = MentionTestTextView()
            let window = UIWindow()
            window.addSubview(textView)
            defer { window.subviews.forEach { $0.removeFromSuperview() } }
            textView.text = "@wiki"
            textView.selectedRange = NSRange(location: 5, length: 0)
            let presented = expectation(description: "Duck.ai mention suggestions in \(state)")
            var suggestions: [MultiTabMentionController.Suggestion]?
            sut.onTabMentionSuggestionsChanged = {
                suggestions = $0
                if $0 != nil { presented.fulfill() }
            }

            handler.textDidChange(in: textView)
            handler.selectionDidChange(in: textView)
            await fulfillment(of: [presented], timeout: 1)

            XCTAssertEqual(sut.inputMode, .aiChat)
            XCTAssertEqual(suggestions?.map { $0.candidate.tabId }, ["wiki"])
            XCTAssertEqual(suggestions?.first?.isEnabled, true)
            let candidate = try XCTUnwrap(suggestions?.first?.candidate)
            feature.state = .unavailable
            sut.selectTabMention(candidate)

            XCTAssertNil(suggestions)
            XCTAssertEqual(textView.text, "@wiki")
            XCTAssertTrue(sut.viewController.currentAttachments.isEmpty)
        }
    }

    private func makeMentionCoordinator(host: UnifiedToggleInputHost, pixelFiring: UTIPixelFiring = .live) -> UnifiedToggleInputCoordinator {
        UnifiedToggleInputCoordinator(host: host, isToggleEnabled: host == .omnibar,
                                      preferences: mockPreferences, subscriptionManager: subscriptionManager,
                                      toggleModeStorage: mockToggleModeStorage, featureDiscovery: mockFeatureDiscovery,
                                      pixelFiring: pixelFiring,
                                      contextualStart: .expandedPreSubmit,
                                      updatedModelPickerFeature: MockUpdatedModelPickerFeature(isAvailable: false),
                                      updatedCreateImageFeature: MockUpdatedCreateImageFeature(isAvailable: false))
    }

    // MARK: - Display State: contextual boot

    /// A sheet the user is about to type into brings a keyboard, so its input starts expanded.
    func test_contextualChat_bootsExpandedPreSubmit() {
        sut = UnifiedToggleInputCoordinator(
            host: .contextualChat,
            isToggleEnabled: false,
            preferences: mockPreferences,
            toggleModeStorage: mockToggleModeStorage,
            contextualStart: .expandedPreSubmit
        )

        XCTAssertEqual(sut.displayState, .contextualChat(.expanded))
    }

    /// No keyboard on an existing chat, so expanding would leave the toolbar row over nothing.
    func test_contextualChat_bootsCollapsed_whenOpeningOntoAnExistingChat() {
        sut = UnifiedToggleInputCoordinator(
            host: .contextualChat,
            isToggleEnabled: false,
            preferences: mockPreferences,
            toggleModeStorage: mockToggleModeStorage,
            contextualStart: .collapsedOnExistingChat
        )

        XCTAssertEqual(sut.displayState, .contextualChat(.collapsed))
        XCTAssertFalse(sut.isInputPaneExpanded)
    }

    /// The legacy input opens on an existing chat yet still takes focus: the two facts stay separate.
    func test_contextualChat_bootsExpanded_onAnExistingChatThatTakesFocus() {
        sut = UnifiedToggleInputCoordinator(
            host: .contextualChat,
            isToggleEnabled: false,
            preferences: mockPreferences,
            toggleModeStorage: mockToggleModeStorage,
            contextualStart: .expandedOnExistingChat
        )

        XCTAssertEqual(sut.displayState, .contextualChat(.expanded))
        XCTAssertTrue(sut.hasSubmittedPrompt, "an existing chat has a prompt in it already")
    }

    func test_contextualChat_submittingPrompt_clearsToolbarVoiceChatActive() {
        sut = UnifiedToggleInputCoordinator(
            host: .contextualChat,
            isToggleEnabled: false,
            preferences: mockPreferences,
            toggleModeStorage: mockToggleModeStorage,
            switchBarSubmissionMetrics: mockSubmissionMetrics,
            contextualStart: .expandedPreSubmit
        )
        sut.delegate = mockDelegate

        sut.unifiedToggleInputVC(sut.viewController, didSubmitText: "hello", mode: .aiChat, trigger: .sendButton)

        XCTAssertEqual(sut.viewController.toolbarVoiceButton, .hidden)
    }

    // MARK: - Display State: showCollapsed

    func test_showCollapsed_setsDisplayState() {
        sut.showCollapsed()
        XCTAssertEqual(sut.displayState, .aiTab(.collapsed))
    }

    func test_showCollapsed_setsInputModeToAIChat() {
        sut.showExpanded(inputMode: .search)
        sut.showCollapsed()
        XCTAssertEqual(sut.inputMode, .aiChat)
    }

    func test_showCollapsed_deactivatesInput() {
        sut.showExpanded()
        sut.showCollapsed()
        XCTAssertFalse(sut.viewController.isInputExpanded)
    }

    func test_showCollapsed_emitsIntent() {
        let exp = expectation(description: "showCollapsed intent emitted")
        sut.intentPublisher
            .sink { if case .showCollapsed = $0 { exp.fulfill() } }
            .store(in: &cancellables)

        sut.showCollapsed()
        waitForExpectations(timeout: 1)
    }

    // MARK: - Display State: showExpanded

    func test_showExpanded_setsDisplayState() {
        sut.showExpanded()
        XCTAssertEqual(sut.displayState, .aiTab(.expanded))
    }

    func test_showExpanded_emitsIntent() {
        let exp = expectation(description: "showExpanded intent emitted")
        sut.intentPublisher
            .sink { if case .showExpanded = $0 { exp.fulfill() } }
            .store(in: &cancellables)

        sut.showExpanded()
        waitForExpectations(timeout: 1)
    }

    func test_showExpanded_setsInputMode() {
        sut.showExpanded(inputMode: .search)
        XCTAssertEqual(sut.inputMode, .search)
    }

    func test_showExpanded_withPrefilledText_setsTextStateToPrefilledSelected() {
        sut.showExpanded(prefilledText: "hello")
        XCTAssertEqual(sut.textState, .prefilledSelected)
    }

    func test_showExpanded_withEmptyPrefilledText_doesNotSetPrefilledState() {
        sut.showExpanded(prefilledText: "")
        XCTAssertEqual(sut.textState, .empty)
    }

    // MARK: - Model Picker (showModelPicker)

    func testWhenUpdatedModelPickerIsAvailableThenCoordinatorBuildsUpdatedMenu() {
        subscriptionManager.hasAppStoreProductsAvailable = true
        subscriptionManager.isEligibleForFreeTrialResult = true

        let coordinator = UnifiedToggleInputCoordinator(
            host: .omnibar,
            isToggleEnabled: true,
            preferences: mockPreferences,
            subscriptionManager: subscriptionManager,
            updatedModelPickerFeature: MockUpdatedModelPickerFeature(isAvailable: true)
        )
        coordinator.modelStore.models = [
            makeModel(id: "free", access: true, accessTier: ["free"]),
            makeModel(id: "plus", access: false, accessTier: ["plus"]),
        ]
        coordinator.modelStore.onModelsUpdated?()

        let menu = coordinator.viewController.modelPickerMenu
        XCTAssertTrue(menu?.children.first is UIAction)
        XCTAssertEqual(menu?.children.compactMap { $0 as? UIMenu }.first?.title, UserText.aiChatModelPickerTryFree)
    }

    func testWhenUpdatedModelPickerIsUnavailableThenCoordinatorBuildsLegacyMenu() {
        subscriptionManager.hasAppStoreProductsAvailable = true

        let coordinator = UnifiedToggleInputCoordinator(
            host: .omnibar,
            isToggleEnabled: true,
            preferences: mockPreferences,
            subscriptionManager: subscriptionManager,
            updatedModelPickerFeature: MockUpdatedModelPickerFeature(isAvailable: false)
        )
        coordinator.modelStore.models = [
            makeModel(id: "free", access: true, accessTier: ["free"]),
            makeModel(id: "plus", access: false, accessTier: ["plus"]),
        ]
        coordinator.modelStore.onModelsUpdated?()

        let sections = coordinator.viewController.modelPickerMenu?.children.compactMap { $0 as? UIMenu }
        XCTAssertEqual(sections?.count, 2)
        XCTAssertEqual(sections?.last?.title, UserText.aiChatPlusModelsSectionHeader)
    }

    func test_modelChip_isHidden_duringActiveChat_byDefault() {
        _ = sut.prepareExternalPromptSubmission()

        XCTAssertTrue(sut.hasSubmittedPrompt)
        XCTAssertTrue(sut.viewController.isModelChipHidden)
    }

    func test_presentModelPickerForActiveChat_revealsModelChip_duringActiveChat() {
        _ = sut.prepareExternalPromptSubmission()
        XCTAssertTrue(sut.viewController.isModelChipHidden)

        sut.presentModelPickerForActiveChat()

        XCTAssertTrue(sut.hasSubmittedPrompt) // still an active chat — no new chat started
        XCTAssertFalse(sut.viewController.isModelChipHidden)
    }

    func test_selectingSupportedModel_afterPresentingModelPicker_keepsModelChipVisible() {
        _ = sut.prepareExternalPromptSubmission()
        sut.presentModelPickerForActiveChat()
        XCTAssertFalse(sut.viewController.isModelChipHidden)

        sut.modelStore.models = [
            AIChatModel(id: "gpt-5", name: "GPT-5", shortName: "G5", provider: .openAI, supportsImageUpload: false, entityHasAccess: true)
        ]
        sut.handleModelSelection("gpt-5")

        XCTAssertFalse(sut.viewController.isModelChipHidden)
    }

    func test_submittingPrompt_afterPresentingModelPickerAndSelectingModel_hidesModelChip() {
        _ = sut.prepareExternalPromptSubmission()
        sut.presentModelPickerForActiveChat()
        sut.modelStore.models = [
            AIChatModel(id: "gpt-5", name: "GPT-5", shortName: "G5", provider: .openAI, supportsImageUpload: false, entityHasAccess: true)
        ]
        sut.handleModelSelection("gpt-5")
        XCTAssertFalse(sut.viewController.isModelChipHidden)

        sut.unifiedToggleInputVC(sut.viewController, didSubmitText: "follow-up", mode: .aiChat, trigger: .sendButton)

        XCTAssertTrue(sut.viewController.isModelChipHidden)
    }

    // MARK: - Prompt editing

    @MainActor
    func test_editPrompt_holdsUntilSubmit_thenResolvesWithEditedContent() async {
        let request = EditPromptRequest(prompt: "original", attachments: .none, hasResponsesToLose: false)

        let editTask = Task { await sut.editPrompt(request) }
        await Task.yield() // let editPrompt reach its suspension

        sut.unifiedToggleInputVC(sut.viewController, didSubmitText: "edited", mode: .aiChat, trigger: .sendButton)

        let reply = await editTask.value
        guard case let .submit(prompt, _) = reply else {
            return XCTFail("Expected .submit, got \(reply)")
        }
        XCTAssertEqual(prompt, "edited", "Submitting during an edit resolves the held reply with the edited content")
    }

    @MainActor
    func test_editPrompt_tabSwitch_cancelsEdit_andNextPromptIsNotAnEdit() async {
        sut.activateForTab("tab-A")
        let editTask = Task { await sut.editPrompt(EditPromptRequest(prompt: "original", attachments: .none, hasResponsesToLose: true)) }
        await Task.yield()
        guard sut.isEditing else { return XCTFail("The edit started before the tab switch") }

        sut.activateForTab("tab-B")

        guard case .cancelled = await editTask.value else {
            return XCTFail("Switching tabs resolves the held edit as cancelled")
        }
        XCTAssertFalse(sut.isEditing)
        sut.unifiedToggleInputVC(sut.viewController, didSubmitText: "new chat", mode: .aiChat, trigger: .sendButton)
        XCTAssertEqual(mockDelegate.submittedPrompt, "new chat", "A prompt sent after the switch starts a chat instead of replacing the edited message")

        sut.activateForTab("tab-A")
        XCTAssertEqual(sut.currentText, "", "The edited prompt isn't kept as the outgoing tab's draft")
    }

    @MainActor
    func test_editPrompt_hide_cancelsEdit() async {
        let editTask = Task { await sut.editPrompt(EditPromptRequest(prompt: "original", attachments: .none, hasResponsesToLose: false)) }
        await Task.yield()
        guard sut.isEditing else { return XCTFail("The edit started before hiding") }

        sut.hide()

        guard case .cancelled = await editTask.value else {
            return XCTFail("Hiding the input resolves the held edit as cancelled")
        }
        XCTAssertFalse(sut.isEditing)
        XCTAssertEqual(sut.displayState, .hidden, "Ending the edit doesn't override the hidden state")
    }

    @MainActor
    func test_editPrompt_bindingAnotherChat_cancelsEdit() async {
        // Held here: the coordinator keeps scripts weakly and compares them by identity, so a freed first
        // script could share its address with the second, read as the same chat and leave the edit waiting forever.
        let firstChatScript = makeBridgeReadyUserScript()
        sut.bindToTab(firstChatScript, hasExistingChat: true)
        let editTask = Task { await sut.editPrompt(EditPromptRequest(prompt: "original", attachments: .none, hasResponsesToLose: false)) }
        await Task.yield()
        guard sut.isEditing else { return XCTFail("The edit started before rebinding") }

        let otherChatScript = makeTestUserScript()
        withExtendedLifetime(firstChatScript) {
            sut.bindToTab(otherChatScript, hasExistingChat: true)
        }

        guard case .cancelled = await editTask.value else {
            return XCTFail("Binding another chat's script resolves the held edit as cancelled")
        }
        XCTAssertFalse(sut.isEditing)
    }

    @MainActor
    func test_editPrompt_modelSupportsImagesAndFiles_repliesWithEmptyArraysWhenNothingIsAttached() async throws {
        selectAttachmentModel(supportsImages: true, supportsFiles: true)

        let json = try await submitEditAndEncodeReply()

        XCTAssertEqual(json, #"{"files":[],"images":[],"prompt":"edited"}"#)
    }

    @MainActor
    func test_editPrompt_modelSupportsNeither_omitsAttachmentKeys() async throws {
        selectAttachmentModel(supportsImages: false, supportsFiles: false)

        let json = try await submitEditAndEncodeReply()

        XCTAssertEqual(json, #"{"prompt":"edited"}"#)
    }

    @MainActor
    func test_editPrompt_modelSupportsFilesOnly_sendsAttachedFileAndOmitsImages() async throws {
        selectAttachmentModel(supportsImages: false, supportsFiles: true)

        let json = try await submitEditAndEncodeReply(attaching: makeFileAttachment())

        let expectedData = Data(repeating: 0, count: 1_000).base64EncodedString()
        XCTAssertEqual(json, #"{"files":[{"data":"\#(expectedData)","fileName":"test.pdf","mimeType":"application\/pdf"}],"prompt":"edited"}"#)
    }

    func test_submitAIChat_modelSupportsImagesAndFiles_nothingAttached_sendsNoAttachmentArrays() {
        selectAttachmentModel(supportsImages: true, supportsFiles: true)

        sut.unifiedToggleInputVC(sut.viewController, didSubmitText: "hello", mode: .aiChat, trigger: .sendButton)

        XCTAssertEqual(mockDelegate.submittedPrompt, "hello")
        XCTAssertNil(mockDelegate.submittedAttachments?.images)
        XCTAssertNil(mockDelegate.submittedAttachments?.files)
    }

    private func selectAttachmentModel(supportsImages: Bool, supportsFiles: Bool) {
        mockPreferences.selectedModelId = "attachment-model"
        sut.modelStore.models = [
            AIChatModel(id: "attachment-model", name: "Attachment model", provider: .unknown,
                        supportsImageUpload: supportsImages,
                        supportedFileTypes: supportsFiles ? ["application/pdf"] : [],
                        entityHasAccess: true)
        ]
        sut.modelStore.attachmentLimits = makeLimits()
    }

    @MainActor
    private func submitEditAndEncodeReply(attaching file: AIChatFileAttachment? = nil) async throws -> String {
        let request = EditPromptRequest(prompt: "original", attachments: .none, hasResponsesToLose: false)
        let editTask = Task { await sut.editPrompt(request) }
        await Task.yield()
        if let file {
            sut.addFileAttachment(file)
        }

        sut.unifiedToggleInputVC(sut.viewController, didSubmitText: "edited", mode: .aiChat, trigger: .sendButton)

        let reply = await editTask.value
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        return try XCTUnwrap(String(bytes: try encoder.encode(reply), encoding: .utf8))
    }

    // MARK: - Recovery-Card Submit Block

    func test_recoveryCardBlock_propagatesToViewController() {
        sut.isSubmitBlockedByRecoveryCard = true
        XCTAssertTrue(sut.viewController.isSubmitBlockedByRecoveryCard)

        sut.isSubmitBlockedByRecoveryCard = false
        XCTAssertFalse(sut.viewController.isSubmitBlockedByRecoveryCard)
    }

    func test_handleModelSelection_supportedModel_clearsRecoveryBlock() {
        sut.modelStore.models = [makeModel(id: "gpt-5", access: true)]
        sut.isSubmitBlockedByRecoveryCard = true

        sut.handleModelSelection("gpt-5")

        XCTAssertFalse(sut.isSubmitBlockedByRecoveryCard)
    }

    func test_handleModelSelection_gatedModel_keepsRecoveryBlock() {
        sut.modelStore.models = [makeModel(id: "gated", access: false)]
        sut.isSubmitBlockedByRecoveryCard = true

        sut.handleModelSelection("gated")

        XCTAssertTrue(sut.isSubmitBlockedByRecoveryCard, "A gated selection routes to the upsell — the recovery block must remain")
    }

    func test_presentModelPickerForActiveChat_withSupportedModel_clearsRecoveryBlock() {
        sut.modelStore.models = [makeModel(id: "gpt-5", access: true)]
        sut.isSubmitBlockedByRecoveryCard = true

        sut.presentModelPickerForActiveChat()

        XCTAssertFalse(sut.isSubmitBlockedByRecoveryCard, "Entering Switch Model with a supported model already selected reconciles and unblocks submit")
    }

    func test_presentModelPickerForActiveChat_withNoSupportedModel_keepsRecoveryBlock() {
        mockPreferences.selectedModelId = nil
        sut.modelStore.models = [makeModel(id: "gated", access: false)]
        sut.isSubmitBlockedByRecoveryCard = true

        sut.presentModelPickerForActiveChat()

        XCTAssertTrue(sut.isSubmitBlockedByRecoveryCard,
                      "With no accessible model there is nothing to adopt — the block (and recovery card) must remain")
    }

    func test_presentModelPickerForActiveChat_withEmptyModelList_keepsRecoveryBlock() {
        sut.modelStore.updateSelectedModel("gated", isNewChatContext: false)
        sut.modelStore.models = []
        sut.isSubmitBlockedByRecoveryCard = true

        sut.presentModelPickerForActiveChat()

        XCTAssertTrue(sut.isSubmitBlockedByRecoveryCard,
                      "Empty model list ⇒ no access-checked selectedModel ⇒ block must remain")
    }

    // MARK: - Bound-chat prompt submission reporting

    func testWhenPromptGoesToBoundChatThenTheSubmissionIsReportedOnce() {
        let instrumentation = MockDuckAIWideEventInstrumentation()
        sut = UnifiedToggleInputCoordinator(host: .omnibar, isToggleEnabled: true,
                                            duckAIWideEventInstrumentation: instrumentation)
        sut.delegate = mockDelegate
        sut.activateForTab("tab-A")
        sut.duckAIEntrySourceProvider = { .addressBarIcon }
        let userScript = makeBridgeReadyUserScript()
        sut.bindToTab(userScript, hasExistingChat: true)

        sut.unifiedToggleInputVC(sut.viewController, didSubmitText: "follow-up", mode: .aiChat, trigger: .sendButton)

        XCTAssertEqual(mockDelegate.duckAIPromptSubmissionOrigins, [.addressBarIcon])
        XCTAssertNil(mockDelegate.submittedPrompt, "A bound chat takes the prompt directly, without navigation")
        XCTAssertEqual(instrumentation.promptDeliveryUpdates.count, 1)
        XCTAssertEqual(instrumentation.promptDeliveryUpdates.first?.scope, .tab("tab-A"))
        XCTAssertEqual(instrumentation.promptDeliveryUpdates.first?.wasQueued, false)
        XCTAssertEqual(instrumentation.promptDeliveryUpdates.first?.didSendBridgeMessage, true)
    }

    func testWhenNoChatIsBoundThenTheSubmissionIsNotReportedAsBoundChat() {
        sut.unifiedToggleInputVC(sut.viewController, didSubmitText: "a new prompt", mode: .aiChat, trigger: .sendButton)

        XCTAssertTrue(mockDelegate.duckAIPromptSubmissionOrigins.isEmpty)
        XCTAssertEqual(mockDelegate.submittedPrompt, "a new prompt")
    }

    func testWhenTabContextIsPendingThenDeliveryIsReportedOnlyAfterDispatch() async {
        await assertDeferredPromptReporting(expectedDelivery: true)
    }

    func testWhenPendingPromptIsStoppedThenDeliveryIsNotReported() async {
        await assertDeferredPromptReporting(expectedDelivery: false) { _ in
            self.sut.didPressStopGeneratingButton.send()
        }
    }

    func testWhenNewChatCancelsPendingPromptThenDeliveryIsNotReported() async {
        await assertDeferredPromptReporting(expectedDelivery: false) { script in
            script.submitStartChatAction()
        }
    }

    func testWhenWebViewChangesBeforeDispatchThenDeliveryIsNotReported() async {
        let replacement = WKWebView()
        await assertDeferredPromptReporting(expectedDelivery: false) { script in
            script.webView = replacement
        }
    }

    func testWhenBrokerIsRemovedBeforeDispatchThenDeliveryIsNotReported() async {
        await assertDeferredPromptReporting(expectedDelivery: false) { script in
            script.broker = nil
        }
    }

    func testWhenImmediatePromptCannotDispatchThenDeliveryIsNotReported() {
        let instrumentation = MockDuckAIWideEventInstrumentation()
        sut = UnifiedToggleInputCoordinator(host: .omnibar, isToggleEnabled: true,
                                            duckAIWideEventInstrumentation: instrumentation)
        sut.delegate = mockDelegate
        sut.activateForTab("tab-A")
        let userScript = makeBridgeReadyUserScript()
        userScript.broker = nil
        sut.bindToTab(userScript, hasExistingChat: true)

        sut.unifiedToggleInputVC(sut.viewController, didSubmitText: "follow-up", mode: .aiChat, trigger: .sendButton)

        XCTAssertEqual(instrumentation.submissionStartedScopes, [.tab("tab-A")])
        XCTAssertTrue(mockDelegate.duckAIPromptSubmissionOrigins.isEmpty)
        XCTAssertTrue(instrumentation.promptDeliveryUpdates.isEmpty)
    }

    func testWhenTheFirstContextualPromptIsSubmittedThenTheChipStateReportsPageContext() {
        for isAttached in [true, false] {
            let instrumentation = MockDuckAIWideEventInstrumentation()
            sut = UnifiedToggleInputCoordinator(host: .contextualChat, isToggleEnabled: false,
                                                duckAIWideEventInstrumentation: instrumentation,
                                                duckAIWideEventFlowScope: .contextual(UUID()))
            sut.delegate = mockDelegate
            sut.hasPendingPageContextProvider = { isAttached }

            sut.unifiedToggleInputVC(sut.viewController, didSubmitText: "first prompt", mode: .aiChat, trigger: .sendButton)

            XCTAssertEqual(instrumentation.submissionStartedPageContextFlags, [isAttached])
        }
    }

    private func assertDeferredPromptReporting(expectedDelivery: Bool,
                                               invalidate: (AIChatUserScript) -> Void = { _ in }) async {
        let instrumentation = MockDuckAIWideEventInstrumentation()
        let scope = DuckAIWideEventFlowScope.contextual(UUID())
        sut = UnifiedToggleInputCoordinator(host: .contextualChat, isToggleEnabled: false,
                                            duckAIWideEventInstrumentation: instrumentation,
                                            duckAIWideEventFlowScope: scope)
        sut.delegate = mockDelegate
        let userScript = makeBridgeReadyUserScript()
        sut.bindToTab(userScript, hasExistingChat: true)
        let started = expectation(description: "Waiting for tab context")
        let submitted = expectation(description: "Existing submission callback")
        submitted.isInverted = !expectedDelivery
        var continuation: CheckedContinuation<[AIChatPageContextData], Never>?
        userScript.attachedTabContextsProvider = {
            MultiTabAttachmentRequest(contexts: {
                await withCheckedContinuation {
                    continuation = $0
                    started.fulfill()
                }
            }, didConsume: {})
        }
        userScript.onPromptSubmitted = { submitted.fulfill() }

        sut.unifiedToggleInputVC(sut.viewController, didSubmitText: "follow-up", mode: .aiChat, trigger: .sendButton)
        await fulfillment(of: [started], timeout: 1)

        XCTAssertEqual(instrumentation.submissionStartedScopes, [scope])
        XCTAssertTrue(mockDelegate.duckAIPromptSubmissionOrigins.isEmpty)
        XCTAssertTrue(instrumentation.promptDeliveryUpdates.isEmpty)

        invalidate(userScript)
        continuation?.resume(returning: [])
        await fulfillment(of: [submitted], timeout: expectedDelivery ? 1 : 0.1)

        XCTAssertEqual(mockDelegate.duckAIPromptSubmissionOrigins, expectedDelivery ? [.contextualChat] : [])
        XCTAssertEqual(instrumentation.promptDeliveryUpdates.count, expectedDelivery ? 1 : 0)
        if expectedDelivery {
            XCTAssertEqual(instrumentation.promptDeliveryUpdates.first?.scope, scope)
            XCTAssertEqual(instrumentation.promptDeliveryUpdates.first?.wasQueued, false)
            XCTAssertEqual(instrumentation.promptDeliveryUpdates.first?.didSendBridgeMessage, true)
        }
    }

    // MARK: - Recovery Picker Session Pixels

    func test_recoveryPickerSession_fullFunnel_smokeTest() {

        _ = sut.prepareExternalPromptSubmission()
        let userScript = makeBridgeReadyUserScript()
        sut.bindToTab(userScript, hasExistingChat: true)
        sut.modelStore.models = [makeModel(id: "gpt-5", access: true)]

        sut.presentModelPickerForActiveChat()
        sut.handleModelSelection("gpt-5")
        sut.unifiedToggleInputVC(sut.viewController, didSubmitText: "follow-up", mode: .aiChat, trigger: .sendButton)

        XCTAssertTrue(sut.viewController.isModelChipHidden)
    }

    func test_recoveryPickerSession_submitChangeModelPixel_smokeTest_withoutRecoveryPin() {

        _ = sut.prepareExternalPromptSubmission()
        let userScript = makeBridgeReadyUserScript()
        sut.bindToTab(userScript, hasExistingChat: true)
        sut.modelStore.models = [
            makeModel(id: "haiku", access: true),
            makeModel(id: "gpt-5", access: true)
        ]
        sut.updateSelectedModel("haiku")

        sut.handleModelSelection("gpt-5")
    }

    func test_recoveryPickerSession_promptSentPixel_notFiredWithoutRecoveryPin() {

        sut.modelStore.models = [makeModel(id: "gpt-5", access: true)]
        sut.unifiedToggleInputVC(sut.viewController, didSubmitText: "first prompt", mode: .aiChat, trigger: .sendButton)
        sut.unifiedToggleInputVC(sut.viewController, didSubmitText: "follow-up", mode: .aiChat, trigger: .sendButton)
    }

    func test_duckAIWideEvent_recordsEffectiveModelId_onFollowUpPrompts() {
        // Follow-ups previously dropped model_id by reusing the submission-config value.
        let instrumentation = MockDuckAIWideEventInstrumentation()
        let coordinator = UnifiedToggleInputCoordinator(
            host: .omnibar,
            isToggleEnabled: true,
            preferences: mockPreferences,
            toggleModeStorage: mockToggleModeStorage,
            switchBarSubmissionMetrics: mockSubmissionMetrics,
            duckAIWideEventInstrumentation: instrumentation
        )
        coordinator.activateForTab("tab-A")
        coordinator.modelStore.models = [makeModel(id: "gpt-5", access: true)]

        coordinator.unifiedToggleInputVC(coordinator.viewController, didSubmitText: "first prompt", mode: .aiChat, trigger: .sendButton)
        coordinator.unifiedToggleInputVC(coordinator.viewController, didSubmitText: "follow-up", mode: .aiChat, trigger: .sendButton)

        XCTAssertEqual(instrumentation.submissionStartedModelIds, ["gpt-5", "gpt-5"],
                       "Both the first and follow-up prompts should record the effective model id in the wide event")
    }

    func test_hide_clearsRecoveryBlock() {
        sut.isSubmitBlockedByRecoveryCard = true
        sut.hide()
        XCTAssertFalse(sut.isSubmitBlockedByRecoveryCard)
    }

    func test_startNewChat_clearsRecoveryBlock() {
        sut.isSubmitBlockedByRecoveryCard = true
        sut.startNewChat()
        XCTAssertFalse(sut.isSubmitBlockedByRecoveryCard)
    }

    func test_showExpanded_withNilPrefilledText_doesNotSetPrefilledState() {
        sut.showExpanded(prefilledText: nil)
        XCTAssertEqual(sut.textState, .empty)
    }

    // MARK: - Onboarding Lock

    func test_showExpanded_whenOnboardingLocked_doesNotChangeDisplayState() {
        sut.setOnboardingControlsLocked(true)
        sut.showExpanded()
        XCTAssertNotEqual(sut.displayState, .aiTab(.expanded),
                          "showExpanded must be a no-op while the onboarding lock is active")
    }

    func test_showExpanded_whenOnboardingLocked_doesNotEmitIntent() {
        let exp = expectation(description: "showExpanded intent must not be emitted when locked")
        exp.isInverted = true
        sut.intentPublisher
            .sink { if case .showExpanded = $0 { exp.fulfill() } }
            .store(in: &cancellables)

        sut.setOnboardingControlsLocked(true)
        sut.showExpanded()

        waitForExpectations(timeout: 0.3)
    }

    func test_showExpanded_afterUnlocking_changesDisplayState() {
        sut.setOnboardingControlsLocked(true)
        sut.showExpanded()
        XCTAssertNotEqual(sut.displayState, .aiTab(.expanded))

        sut.setOnboardingControlsLocked(false)
        sut.showExpanded()
        XCTAssertEqual(sut.displayState, .aiTab(.expanded),
                       "Unlocking must restore normal showExpanded behaviour")
    }

    func test_setOnboardingControlsLocked_disablesTheChatsButtonUntilUnlocked() {
        sut.setOnboardingControlsLocked(true)
        XCTAssertFalse(sut.viewController.aiTabChatsButton.isEnabled,
                       "The iPad Chats button must not open the chats list while the onboarding lock is active")

        sut.setOnboardingControlsLocked(false)
        XCTAssertTrue(sut.viewController.aiTabChatsButton.isEnabled)
    }

    // MARK: - Display State: hide

    func test_hide_setsDisplayState() {
        sut.showExpanded()
        sut.hide()
        XCTAssertEqual(sut.displayState, .hidden)
    }

    func test_hide_collapsesVC() {
        sut.showExpanded()
        sut.hide()
        XCTAssertFalse(sut.viewController.isInputExpanded)
    }

    func test_hide_emitsIntent() {
        let exp = expectation(description: "hide intent emitted")
        sut.intentPublisher
            .sink { if $0 == .hide { exp.fulfill() } }
            .store(in: &cancellables)

        sut.hide()
        waitForExpectations(timeout: 1)
    }

    // MARK: - Tab Binding

    func test_bindToTab_setsHasActiveChat() {
        let userScript = makeTestUserScript()
        sut.bindToTab(userScript)
        XCTAssertTrue(sut.hasActiveChat)
    }

    func test_unbind_clearsHasActiveChat() {
        let userScript = makeTestUserScript()
        sut.bindToTab(userScript)
        sut.unbind()
        XCTAssertFalse(sut.hasActiveChat)
    }

    func test_bindToTab_sameScript_remainsActive() {
        let userScript = makeTestUserScript()
        sut.bindToTab(userScript)
        sut.bindToTab(userScript)
        XCTAssertTrue(sut.hasActiveChat)
    }

    func test_unbind_resetsAIChatStatus() {
        sut.aiChatStatus = .streaming
        sut.unbind()
        XCTAssertEqual(sut.aiChatStatus, .unknown)
    }

    func test_unbind_preservesAIChatInputBoxVisibility() {
        // Visibility is owned per-tab by `TabInputState`; resetting on unbind would clobber the
        // value that `applyState` just restored for the incoming tab.
        sut.aiChatInputBoxVisibility = .hidden
        sut.unbind()
        XCTAssertEqual(sut.aiChatInputBoxVisibility, .hidden)
    }

    func test_unbind_preservesVoiceSessionActive() {
        sut.isVoiceSessionActive = true
        sut.unbind()
        XCTAssertTrue(sut.isVoiceSessionActive)
    }

    // MARK: - VC Delegate: Collapsed Tap

    func test_collapsedTap_setsExpandedState() {
        sut.unifiedToggleInputVCDidTapWhileCollapsed(sut.viewController)
        XCTAssertEqual(sut.displayState, .aiTab(.expanded))
    }

    func test_collapsedTap_usesAIChatMode() {
        sut.unifiedToggleInputVCDidTapWhileCollapsed(sut.viewController)
        XCTAssertEqual(sut.inputMode, .aiChat)
    }

    // MARK: - VC Delegate: Text Change

    func test_didChangeText_nonEmpty_setsUserTyped() {
        sut.unifiedToggleInputVC(sut.viewController, didChangeText: "hello")
        XCTAssertEqual(sut.textState, .userTyped)
    }

    func test_didChangeText_empty_setsEmpty() {
        sut.unifiedToggleInputVC(sut.viewController, didChangeText: "hello")
        sut.unifiedToggleInputVC(sut.viewController, didChangeText: "")
        XCTAssertEqual(sut.textState, .empty)
    }

    func test_didChangeText_publishesText() {
        let exp = expectation(description: "textChangePublisher emits text")
        sut.textChangePublisher
            .sink { XCTAssertEqual($0, "hello"); exp.fulfill() }
            .store(in: &cancellables)

        sut.unifiedToggleInputVC(sut.viewController, didChangeText: "hello")
        waitForExpectations(timeout: 1)
    }

    func test_didChangeMode_updatesInputMode() {
        sut.unifiedToggleInputVC(sut.viewController, didChangeMode: .search)
        XCTAssertEqual(sut.inputMode, .search)
    }

    func testModePickedOnTheRestingCardIsReportedOnceAndStartsTheSessionInThatMode() {
        let pixelKit = PixelKitMock()
        sut = makeVoiceInChatCoordinator(flagOn: false, pixelKit: pixelKit)
        sut.parkOnNewTabPage(inputMode: .search)
        var published: [TextEntryMode] = []
        var userPicks: [TextEntryMode] = []
        sut.modeChangePublisher.sink { published.append($0) }.store(in: &cancellables)
        sut.userModeChangePublisher.sink { userPicks.append($0) }.store(in: &cancellables)

        sut.unifiedToggleInputVC(sut.viewController, didChangeMode: .aiChat)
        sut.activateFromOmnibar(inputMode: sut.inputMode, placement: .top)

        let switches = pixelKit.actualFireCalls.filter { $0.pixel.name == Pixel.Event.aiChatExperimentalOmnibarModeSwitched.name }
        XCTAssertEqual(switches.count, 1)
        XCTAssertEqual(switches.first?.additionalParameters?["direction"], "to_duckai")
        XCTAssertEqual(published, [.aiChat])
        XCTAssertEqual(userPicks, [.aiChat])
        XCTAssertEqual(sut.inputMode, .aiChat)
    }

    func testModePickedOnTheRestingCardIsTheCoordinatorsModeEvenWhenNoSessionStarts() {
        sut.parkOnNewTabPage(inputMode: .search)

        sut.unifiedToggleInputVC(sut.viewController, didChangeMode: .aiChat)

        XCTAssertTrue(sut.isParkedOnNewTabPage)
        XCTAssertEqual(sut.inputMode, .aiChat)
    }

    func testContentKeepsTheSessionsPlacementWhileItFadesAndTakesTheNextSessions() {
        sut.activateFromOmnibar(inputMode: .aiChat, placement: .aboveKeyboardUnderTopBar)
        XCTAssertEqual(sut.contentViewController.inputPlacement, .aboveKeyboardUnderTopBar)

        _ = sut.completeOmnibarDeactivation(resetView: false)
        XCTAssertEqual(sut.contentViewController.inputPlacement, .aboveKeyboardUnderTopBar)

        sut.activateFromOmnibar(inputMode: .search, placement: .top)
        XCTAssertEqual(sut.contentViewController.inputPlacement, .top)
    }

    func testWhenInactiveSearchSwitchesToDuckAIThenOnlyTheDestinationInputGainsFocus() throws {
        func findToggle(in view: UIView) -> UnifiedToggleInputToggleView? {
            if let toggle = view as? UnifiedToggleInputToggleView { return toggle }
            return view.subviews.lazy.compactMap { findToggle(in: $0) }.first
        }

        var scheduledFocus: [() -> Void] = []
        sut = makeAppOpenCoordinator(schedule: { scheduledFocus.append($0) })
        showAppOpenInput()
        sut.activateFromOmnibar(inputMode: .search, placement: .bottom)
        try XCTUnwrap(scheduledFocus.first)()
        sut.viewController.deactivateInput()
        sut.updateOmnibarInputVisibility(false)
        XCTAssertFalse(sut.viewController.isInputFirstResponder)
        XCTAssertEqual(sut.displayState, .omnibar(.inactive))
        let handler = sut.viewController.handler
        var focusedModes: [TextEntryMode] = []
        handler.textInputFocusChangedPublisher.sink { isFocused in
            if isFocused { focusedModes.append(handler.currentToggleState) }
        }.store(in: &cancellables)
        let toggle = try XCTUnwrap(findToggle(in: sut.viewController.view))

        toggle.onModeChanged?(.aiChat)

        XCTAssertEqual(focusedModes, [.aiChat])
        XCTAssertTrue(sut.viewController.isInputFirstResponder)
        XCTAssertEqual(sut.inputMode, .aiChat)
    }

    // MARK: - VC Delegate: Submit — Search Mode

    func test_submitSearch_callsDelegateQueryMethod() {
        sut.unifiedToggleInputVC(sut.viewController, didSubmitText: "ducks", mode: .search, trigger: .sendButton)
        XCTAssertEqual(mockDelegate.submittedQuery, "ducks")
    }

    func test_submitSearch_publishesToDidSubmitQuery() {
        let exp = expectation(description: "didSubmitQuery fires")
        sut.didSubmitQuery
            .sink { XCTAssertEqual($0, "ducks"); exp.fulfill() }
            .store(in: &cancellables)

        sut.unifiedToggleInputVC(sut.viewController, didSubmitText: "ducks", mode: .search, trigger: .sendButton)
        waitForExpectations(timeout: 1)
    }

    func test_submitSearch_doesNotCallDelegatePromptMethod() {
        sut.unifiedToggleInputVC(sut.viewController, didSubmitText: "ducks", mode: .search, trigger: .sendButton)
        XCTAssertNil(mockDelegate.submittedPrompt)
    }

    // MARK: - VC Delegate: Submit — AI Chat Mode, No Bound Script

    func test_submitAIChat_noBoundScript_callsDelegatePromptMethod() {
        sut.unifiedToggleInputVC(sut.viewController, didSubmitText: "hello AI", mode: .aiChat, trigger: .sendButton)
        XCTAssertEqual(mockDelegate.submittedPrompt, "hello AI")
    }

    func test_submitAIChat_noBoundScript_collapses() {
        sut.showExpanded()
        sut.unifiedToggleInputVC(sut.viewController, didSubmitText: "hello", mode: .aiChat, trigger: .sendButton)
        XCTAssertEqual(sut.displayState, .aiTab(.collapsed))
    }

    func test_submitAIChat_noBoundScript_clearsTextState() {
        sut.unifiedToggleInputVC(sut.viewController, didChangeText: "hello")
        sut.unifiedToggleInputVC(sut.viewController, didSubmitText: "hello", mode: .aiChat, trigger: .sendButton)
        XCTAssertEqual(sut.textState, .empty)
    }

    // MARK: - VC Delegate: Submit — first-prompt flag

    func test_submitAIChat_marksFirstDuckAIPromptSubmitted() {
        sut.unifiedToggleInputVC(sut.viewController, didSubmitText: "hello", mode: .aiChat, trigger: .sendButton)
        XCTAssertTrue(mockFeatureDiscovery.wasSetWasUsedBeforeCalled(for: .duckAIPrompt))
    }

    /// Every pixel of the submission must read the pre-submission state, so the mark
    /// may only land after the prompt has been delivered.
    func test_submitAIChat_marksFirstPromptOnlyAfterDelivery() {
        var markedAtDeliveryTime: Bool?
        mockDelegate.onPromptSubmit = { [mockFeatureDiscovery] in
            markedAtDeliveryTime = mockFeatureDiscovery?.wasSetWasUsedBeforeCalled(for: .duckAIPrompt)
        }

        sut.unifiedToggleInputVC(sut.viewController, didSubmitText: "hello", mode: .aiChat, trigger: .sendButton)

        XCTAssertEqual(markedAtDeliveryTime, false)
        XCTAssertTrue(mockFeatureDiscovery.wasSetWasUsedBeforeCalled(for: .duckAIPrompt))
    }

    func test_submitSearch_doesNotMarkFirstDuckAIPrompt() {
        sut.unifiedToggleInputVC(sut.viewController, didSubmitText: "ducks", mode: .search, trigger: .sendButton)
        XCTAssertFalse(mockFeatureDiscovery.wasSetWasUsedBeforeCalled(for: .duckAIPrompt))
    }

    func test_submitProgrammatic_contextualNoBoundScript_passesAttachmentsBeforeClearing() {
        sut = UnifiedToggleInputCoordinator(
            host: .contextualChat,
            isToggleEnabled: true,
            preferences: mockPreferences,
            toggleModeStorage: mockToggleModeStorage,
            switchBarSubmissionMetrics: mockSubmissionMetrics,
            contextualStart: .expandedPreSubmit
        )
        sut.delegate = mockDelegate
        mockPreferences.selectedModelId = "file-model"
        sut.modelStore.models = [
            AIChatModel(
                id: "file-model",
                name: "File model",
                provider: .unknown,
                supportsImageUpload: false,
                supportedFileTypes: ["application/pdf"],
                entityHasAccess: true
            )
        ]
        sut.modelStore.attachmentLimits = makeLimits()
        sut.addFileAttachment(makeFileAttachment())

        var attachmentCountAtSubmit: Int?
        mockDelegate.onPromptSubmit = { [weak sut] in
            attachmentCountAtSubmit = sut?.viewController.currentAttachments.count
        }

        sut.submitProgrammatic(text: "Summarize This Page")

        XCTAssertEqual(mockDelegate.submittedPrompt, "Summarize This Page")
        XCTAssertEqual(mockDelegate.submittedAttachments?.files?.count, 1)
        XCTAssertEqual(mockDelegate.submittedAttachments?.files?.first?.fileName, "test.pdf")
        XCTAssertEqual(attachmentCountAtSubmit, 1)
        XCTAssertTrue(sut.viewController.currentAttachments.isEmpty)
    }

    // MARK: - VC Delegate: Submit — Submission Metrics

    func test_submitAIChat_processesSubmissionMetricsForAIChat() {
        sut.unifiedToggleInputVC(sut.viewController, didSubmitText: "hello AI", mode: .aiChat, trigger: .sendButton)

        XCTAssertEqual(mockSubmissionMetrics.processedSubmissions.count, 1)
        XCTAssertEqual(mockSubmissionMetrics.processedSubmissions.first?.text, "hello AI")
        XCTAssertEqual(mockSubmissionMetrics.processedSubmissions.first?.mode, .aiChat)
    }

    func test_submitSearch_nonURL_processesSubmissionMetricsForSearch() {
        sut.unifiedToggleInputVC(sut.viewController, didSubmitText: "best privacy browser", mode: .search, trigger: .sendButton)

        XCTAssertEqual(mockSubmissionMetrics.processedSubmissions.count, 1)
        XCTAssertEqual(mockSubmissionMetrics.processedSubmissions.first?.text, "best privacy browser")
        XCTAssertEqual(mockSubmissionMetrics.processedSubmissions.first?.mode, .search)
    }

    func test_submitSearch_validURL_doesNotProcessSubmissionMetrics() {
        sut.unifiedToggleInputVC(sut.viewController, didSubmitText: "https://duckduckgo.com", mode: .search, trigger: .sendButton)

        XCTAssertTrue(mockSubmissionMetrics.processedSubmissions.isEmpty)
    }

    // MARK: - VC Delegate: Submit — AI Chat Mode, With Bound Script

    func test_submitAIChat_withBoundScript_doesNotCallDelegatePromptMethod() {
        let userScript = makeTestUserScript()
        sut.bindToTab(userScript)

        sut.unifiedToggleInputVC(sut.viewController, didSubmitText: "hello", mode: .aiChat, trigger: .sendButton)
        XCTAssertNil(mockDelegate.submittedPrompt)
    }

    func test_submitAIChat_withBoundScript_collapses() {
        let userScript = makeTestUserScript()
        sut.bindToTab(userScript)
        sut.showExpanded()

        sut.unifiedToggleInputVC(sut.viewController, didSubmitText: "hello", mode: .aiChat, trigger: .sendButton)
        XCTAssertEqual(sut.displayState, .aiTab(.collapsed))
    }

    // MARK: - Omnibar Editing Lifecycle

    func testWhenAppOpenFindsFocusedOmnibarThenDraftModeAndToolArePreserved() {
        var scheduledFocus: [() -> Void] = []
        sut = makeAppOpenCoordinator(schedule: { scheduledFocus.append($0) })
        showAppOpenInput()
        var intents: [UnifiedToggleInputIntent] = []
        sut.intentPublisher.sink { intents.append($0) }.store(in: &cancellables)
        sut.activateFromOmnibar(inputMode: .aiChat, placement: .bottom)
        seedAppOpenDraftAndTool()
        XCTAssertEqual(scheduledFocus.count, 1)
        scheduledFocus.removeFirst()()
        XCTAssertTrue(sut.viewController.isInputFirstResponder)
        let intentCount = intents.count
        var completions: [Bool] = []

        sut.restoreOmnibarInputOnAppOpen { completions.append($0) }

        XCTAssertEqual(completions, [true])
        XCTAssertTrue(scheduledFocus.isEmpty)
        XCTAssertEqual(intents.count, intentCount)
        assertAppOpenDraftAndToolArePreserved()
        XCTAssertTrue(sut.viewController.isInputFirstResponder)
    }

    func testWhenAppOpenRestoresDismissedOmnibarThenDraftModeAndToolArePreserved() {
        for isFloatingUIEnabled in [false, true] {
            for becomesInactive in [false, true] {
                var scheduledFocus: [() -> Void] = []
                sut = makeAppOpenCoordinator(isFloatingUIEnabled: isFloatingUIEnabled, schedule: { scheduledFocus.append($0) })
                showAppOpenInput()
                sut.activateFromOmnibar(inputMode: .aiChat, placement: .bottom)
                seedAppOpenDraftAndTool()
                scheduledFocus.removeFirst()()
                XCTAssertTrue(sut.viewController.isInputFirstResponder)
                sut.viewController.deactivateInput()
                if becomesInactive {
                    sut.updateOmnibarInputVisibility(false)
                }
                XCTAssertFalse(sut.viewController.isInputFirstResponder)
                XCTAssertEqual(sut.displayState, .omnibar(becomesInactive ? .inactive : .active))
                var showIntentCount = 0
                sut.intentPublisher.sink { intent in
                    if case .showOmnibarEditing = intent { showIntentCount += 1 }
                }.store(in: &cancellables)
                var completions: [Bool] = []

                sut.restoreOmnibarInputOnAppOpen { completions.append($0) }

                XCTAssertTrue(completions.isEmpty)
                XCTAssertEqual(scheduledFocus.count, 1)
                scheduledFocus.removeFirst()()
                XCTAssertEqual(completions, [true])
                XCTAssertTrue(sut.viewController.isInputFirstResponder)
                XCTAssertEqual(showIntentCount, 0)
                assertAppOpenDraftAndToolArePreserved()
            }
        }
    }

    func testWhenAppOpenArrivesDuringQueuedActivationThenOnlyOneFocusIsScheduled() {
        var scheduledFocus: [() -> Void] = []
        sut = makeAppOpenCoordinator(schedule: { scheduledFocus.append($0) })
        showAppOpenInput()
        var showIntentCount = 0
        sut.intentPublisher.sink { intent in
            if case .showOmnibarEditing = intent { showIntentCount += 1 }
        }.store(in: &cancellables)
        var completions: [Bool] = []
        sut.activateFromOmnibar(inputMode: .aiChat, placement: .bottom, onFocus: { completions.append($0) })
        seedAppOpenDraftAndTool()
        XCTAssertFalse(sut.viewController.isInputFirstResponder)

        sut.restoreOmnibarInputOnAppOpen { completions.append($0) }
        sut.restoreOmnibarInputOnAppOpen { completions.append($0) }

        XCTAssertEqual(scheduledFocus.count, 1)
        XCTAssertTrue(completions.isEmpty)
        XCTAssertEqual(showIntentCount, 1)
        scheduledFocus.removeFirst()()
        XCTAssertEqual(completions, [true, true, true])
        XCTAssertTrue(sut.viewController.isInputFirstResponder)
        assertAppOpenDraftAndToolArePreserved()
    }

    func testWhenAppOpenRequestIsCancelledThenCoalescedManualActivationStillFocuses() {
        var scheduledFocus: [() -> Void] = []
        sut = makeAppOpenCoordinator(schedule: { scheduledFocus.append($0) })
        showAppOpenInput()
        sut.activateFromOmnibar(inputMode: .aiChat, placement: .bottom)
        seedAppOpenDraftAndTool()
        XCTAssertFalse(sut.viewController.isInputFirstResponder)
        var isRequestValid = true
        var completions: [Bool] = []

        sut.restoreOmnibarInputOnAppOpen(isRequestValid: { isRequestValid }, completion: { completions.append($0) })
        isRequestValid = false

        XCTAssertEqual(scheduledFocus.count, 1)
        scheduledFocus.removeFirst()()
        XCTAssertEqual(completions, [false])
        XCTAssertTrue(sut.viewController.isInputFirstResponder)
        assertAppOpenDraftAndToolArePreserved()
    }

    func testWhenFirstAppOpenFocusCompletionEndsSessionThenNextCompletionFails() {
        var scheduledFocus: [() -> Void] = []
        sut = makeAppOpenCoordinator(schedule: { scheduledFocus.append($0) })
        showAppOpenInput()
        sut.activateFromOmnibar(inputMode: .aiChat, placement: .bottom)
        scheduledFocus.removeFirst()()
        XCTAssertTrue(sut.viewController.isInputFirstResponder)
        sut.viewController.deactivateInput()
        XCTAssertFalse(sut.viewController.isInputFirstResponder)
        var completions: [Bool] = []

        sut.restoreOmnibarInputOnAppOpen { didFocus in
            completions.append(didFocus)
            self.sut.completeOmnibarDeactivation()
        }
        sut.restoreOmnibarInputOnAppOpen { completions.append($0) }

        XCTAssertEqual(scheduledFocus.count, 1)
        scheduledFocus.removeFirst()()
        XCTAssertEqual(completions, [true, false])
        XCTAssertEqual(sut.displayState, .hidden)
    }

    func testWhenAppOpenRequestIsInvalidatedBeforeFocusThenKeyboardRemainsDismissed() {
        var scheduledFocus: [() -> Void] = []
        sut = makeAppOpenCoordinator(schedule: { scheduledFocus.append($0) })
        showAppOpenInput()
        sut.activateFromOmnibar(inputMode: .aiChat, placement: .bottom)
        seedAppOpenDraftAndTool()
        scheduledFocus.removeFirst()()
        XCTAssertTrue(sut.viewController.isInputFirstResponder)
        sut.viewController.deactivateInput()
        var isRequestValid = true
        var completions: [Bool] = []

        sut.restoreOmnibarInputOnAppOpen(isRequestValid: { isRequestValid }, completion: { completions.append($0) })
        isRequestValid = false
        scheduledFocus.removeFirst()()

        XCTAssertEqual(completions, [false])
        XCTAssertFalse(sut.viewController.isInputFirstResponder)
        assertAppOpenDraftAndToolArePreserved()
    }

    func testWhenOnboardingLocksQueuedAutomaticFocusThenKeyboardDoesNotActivate() {
        for allowsInactiveFocus in [false, true] {
            var scheduledFocus: [() -> Void] = []
            sut = makeAppOpenCoordinator(schedule: { scheduledFocus.append($0) })
            showAppOpenInput()
            var completions: [Bool] = []
            sut.activateFromOmnibar(inputMode: .aiChat, placement: .bottom,
                                    allowsInactiveFocus: allowsInactiveFocus, onFocus: { completions.append($0) })
            XCTAssertTrue(sut.isOmnibarEditing)
            XCTAssertFalse(sut.viewController.isInputFirstResponder)
            XCTAssertTrue(completions.isEmpty)
            sut.setOnboardingControlsLocked(true)

            scheduledFocus.removeFirst()()

            XCTAssertEqual(completions, [false])
            XCTAssertFalse(sut.viewController.isInputFirstResponder)
        }
    }

    func testWhenOrdinaryActivationBecomesInactiveBeforeFocusThenKeyboardStaysDismissed() {
        var scheduledFocus: [() -> Void] = []
        sut = makeAppOpenCoordinator(schedule: { scheduledFocus.append($0) })
        showAppOpenInput()
        var completions: [Bool] = []
        sut.activateFromOmnibar(inputMode: .aiChat, placement: .bottom, onFocus: { completions.append($0) })
        sut.updateOmnibarInputVisibility(false)
        XCTAssertEqual(sut.displayState, .omnibar(.inactive))

        scheduledFocus.removeFirst()()

        XCTAssertEqual(completions, [false])
        XCTAssertEqual(sut.displayState, .omnibar(.inactive))
        XCTAssertFalse(sut.viewController.isInputFirstResponder)
    }

    func testWhenAutomaticLandingBecomesInactiveBeforeFocusThenInputStillFocuses() {
        for isFloatingUIEnabled in [false, true] {
            var scheduledFocus: [() -> Void] = []
            sut = makeAppOpenCoordinator(isFloatingUIEnabled: isFloatingUIEnabled, schedule: { scheduledFocus.append($0) })
            showAppOpenInput()
            var completions: [Bool] = []
            sut.activateFromOmnibar(inputMode: .aiChat, placement: .bottom,
                                    allowsInactiveFocus: true, onFocus: { completions.append($0) })
            seedAppOpenDraftAndTool()
            sut.updateOmnibarInputVisibility(false)
            XCTAssertEqual(sut.displayState, .omnibar(.inactive))
            XCTAssertFalse(sut.viewController.isInputFirstResponder)

            scheduledFocus.removeFirst()()

            XCTAssertEqual(completions, [true])
            XCTAssertEqual(sut.displayState, .omnibar(.active))
            XCTAssertTrue(sut.viewController.isInputFirstResponder)
            assertAppOpenDraftAndToolArePreserved()
        }
    }

    func testWhenAutomaticLandingIsCancelledBeforeFocusThenInputStaysInactive() {
        var scheduledFocus: [() -> Void] = []
        sut = makeAppOpenCoordinator(schedule: { scheduledFocus.append($0) })
        showAppOpenInput()
        var isRequestValid = true
        var completions: [Bool] = []
        sut.activateFromOmnibar(inputMode: .aiChat, placement: .bottom,
                                allowsInactiveFocus: true,
                                isFocusRequestValid: { isRequestValid }, onFocus: { completions.append($0) })
        sut.updateOmnibarInputVisibility(false)
        isRequestValid = false

        scheduledFocus.removeFirst()()

        XCTAssertEqual(completions, [false])
        XCTAssertEqual(sut.displayState, .omnibar(.inactive))
        XCTAssertFalse(sut.viewController.isInputFirstResponder)
    }

    func testWhenOmnibarSessionEndsBeforeQueuedFocusThenPendingCompletionsFail() {
        var scheduledFocus: [() -> Void] = []
        sut = makeAppOpenCoordinator(schedule: { scheduledFocus.append($0) })
        showAppOpenInput()
        var completions: [Bool] = []
        sut.activateFromOmnibar(inputMode: .aiChat, placement: .bottom, onFocus: { completions.append($0) })
        sut.restoreOmnibarInputOnAppOpen { completions.append($0) }

        sut.completeOmnibarDeactivation()
        XCTAssertEqual(completions, [false, false])
        scheduledFocus.removeFirst()()

        XCTAssertEqual(completions, [false, false])
        XCTAssertEqual(sut.displayState, .hidden)
        XCTAssertFalse(sut.viewController.isInputFirstResponder)
    }

    func testWhenNoOmnibarSessionExistsThenAppOpenRestoreDoesNotCreateOne() {
        var scheduledFocus: [() -> Void] = []
        sut = makeAppOpenCoordinator(schedule: { scheduledFocus.append($0) })
        showAppOpenInput()
        var completions: [Bool] = []

        sut.restoreOmnibarInputOnAppOpen { completions.append($0) }

        XCTAssertEqual(completions, [false])
        XCTAssertTrue(scheduledFocus.isEmpty)
        XCTAssertEqual(sut.displayState, .hidden)
        XCTAssertFalse(sut.viewController.isInputFirstResponder)
    }

    func test_submitAIChat_whenTabSwitcherMenusAreOff_sendsFromTextEntryAndToolbar() async {
        let flags = MockFeatureFlagger(enabledFeatureFlags: [])
        sut = UnifiedToggleInputCoordinator(host: .omnibar, isToggleEnabled: true,
                                            preferences: mockPreferences, subscriptionManager: subscriptionManager,
                                            featureFlagger: flags)
        sut.delegate = mockDelegate
        sut.viewController.loadViewIfNeeded()
        sut.activateForTab("tab-A")
        sut.updateInputMode(.aiChat, animated: false)
        configureImageAttachments()

        sut.unifiedToggleInputVC(sut.viewController, didSubmitText: "Text entry prompt", mode: .aiChat, trigger: .textEntry)
        XCTAssertEqual(mockDelegate.submittedPrompt, "Text entry prompt")

        let submitted = expectation(description: "Toolbar prompt is delivered")
        mockDelegate.onPromptSubmit = { submitted.fulfill() }
        sut.setText("Toolbar prompt")
        sut.unifiedToggleInputVCDidRequestSubmitCurrentInput(sut.viewController)

        await fulfillment(of: [submitted], timeout: 1)
        XCTAssertEqual(mockDelegate.submittedPrompt, "Toolbar prompt")
    }

    func test_submitAIChat_whenContextualImageIsLoading_blocksTextEntryAndToolbarUntilItAttaches() async {
        let flags = MockFeatureFlagger(enabledFeatureFlags: [.aiChatTabSwitcherMenus])
        sut = UnifiedToggleInputCoordinator(host: .contextualChat, isToggleEnabled: false,
                                            preferences: mockPreferences, subscriptionManager: subscriptionManager,
                                            contextualStart: .expandedPreSubmit, featureFlagger: flags)
        sut.delegate = mockDelegate
        sut.viewController.loadViewIfNeeded()
        sut.beginContextualInputPresentation()
        configureImageAttachments()
        let limits = makeLimits()
        let files = AIChatAttachmentFileLimits(maxPerConversation: limits.files.maxPerConversation, maxFileSizeMB: 9,
                                               maxTotalFileSizeBytes: limits.files.maxTotalFileSizeBytes, maxPagesPerFile: limits.files.maxPagesPerFile)
        sut.modelStore.attachmentLimits = AIChatAttachmentTierLimits(files: files, images: limits.images)
        sut.setText("Prompt with image")
        XCTAssertNil(sut.currentTabUID)

        let (downloadFinished, completeDownload) = AsyncStream<Void>.makeStream()
        defer { completeDownload.finish() }
        let bounds = CGRect(x: 0, y: 0, width: 10, height: 10)
        let image = UIGraphicsImageRenderer(bounds: bounds).image { context in
            UIColor.red.setFill()
            context.fill(bounds)
        }
        sut.prepareLongPressImage { fileLimits in
            XCTAssertEqual(fileLimits?.maxFileSizeMB, 9)
            var pendingDownload = downloadFinished.makeAsyncIterator()
            guard await pendingDownload.next() != nil else { return nil }
            return image
        }

        var toolbarSubmissions: [String] = []
        sut.viewController.handler.textSubmissionPublisher
            .sink { toolbarSubmissions.append($0.text) }
            .store(in: &cancellables)

        sut.unifiedToggleInputVC(sut.viewController, didSubmitText: "Text entry prompt", mode: .aiChat, trigger: .textEntry)
        sut.unifiedToggleInputVCDidRequestSubmitCurrentInput(sut.viewController)
        XCTAssertNil(mockDelegate.submittedPrompt)
        XCTAssertTrue(toolbarSubmissions.isEmpty)

        let imageAttached = expectation(description: "Downloaded image is attached")
        sut.attachmentsChangePublisher
            .filter { [weak coordinator = sut] in
                coordinator?.viewController.currentAttachments.contains(where: \.isImage) == true
            }
            .prefix(1)
            .sink { imageAttached.fulfill() }
            .store(in: &cancellables)
        completeDownload.yield(())
        await fulfillment(of: [imageAttached], timeout: 1)

        let submitted = expectation(description: "Prompt with image is delivered")
        mockDelegate.onPromptSubmit = { submitted.fulfill() }
        sut.unifiedToggleInputVCDidRequestSubmitCurrentInput(sut.viewController)

        await fulfillment(of: [submitted], timeout: 1)
        XCTAssertEqual(toolbarSubmissions, ["Prompt with image"])
        XCTAssertEqual(mockDelegate.submittedPrompt, "Prompt with image")
        XCTAssertEqual(mockDelegate.submittedAttachments?.images?.count, 1)
    }

    func test_contextualImageLoadingIsClearedWhenTheInputIsDismissedAndReopened() throws {
        let flags = MockFeatureFlagger(enabledFeatureFlags: [.aiChatTabSwitcherMenus])
        sut = UnifiedToggleInputCoordinator(host: .contextualChat, isToggleEnabled: false,
                                            preferences: mockPreferences, subscriptionManager: subscriptionManager,
                                            contextualStart: .expandedPreSubmit, featureFlagger: flags)
        sut.viewController.loadViewIfNeeded()
        sut.beginContextualInputPresentation()
        let strip = try XCTUnwrap(firstDescendant(of: UnifiedToggleInputAttachmentsStripView.self, in: sut.viewController.view))

        sut.prepareLongPressImage { _ in nil }
        XCTAssertTrue(strip.showsLongPressImageLoading)

        sut.endContextualInputPresentation()
        sut.beginContextualInputPresentation()

        XCTAssertFalse(strip.showsLongPressImageLoading)
    }

    func test_longPressImageLoadingIsClearedWhenADifferentExistingChatOpens() throws {
        sut.activateForTab("tab-A")
        sut.activateFromOmnibar(inputMode: .aiChat)
        let strip = try XCTUnwrap(firstDescendant(of: UnifiedToggleInputAttachmentsStripView.self, in: sut.viewController.view))

        sut.prepareLongPressImage(for: "tab-A") { _ in nil }
        XCTAssertTrue(strip.showsLongPressImageLoading)

        sut.handleNavigationCommit(tabUID: "tab-A", didChangeChat: false, isExistingChat: true)
        XCTAssertTrue(strip.showsLongPressImageLoading)

        sut.handleNavigationCommit(tabUID: "tab-A", didChangeChat: true, isExistingChat: false)
        XCTAssertTrue(strip.showsLongPressImageLoading)

        sut.handleNavigationCommit(tabUID: "tab-A", didChangeChat: true, isExistingChat: true)
        XCTAssertFalse(strip.showsLongPressImageLoading)
    }

    // MARK: - New chats start on the default (flag on)

    func test_newChatDefault_whenChatChanges_userPickResetsToDefault() {
        let coordinator = makeNewChatDefaultCoordinator()
        coordinator.modelStore.updateSelectedModel("gpt-5.6-terra", isNewChatContext: true)

        coordinator.handleNavigationCommit(tabUID: "tab-A", didChangeChat: true)

        XCTAssertEqual(coordinator.persistedModelId, "gpt-6-luna")
    }

    func test_newChatDefault_whenOpenedWithExplicitModel_thatChatStartsOnIt() {
        let coordinator = makeNewChatDefaultCoordinator()
        coordinator.updateSelectedModel("gpt-5.6-terra")

        coordinator.handleNavigationCommit(tabUID: "tab-A", didChangeChat: true)

        XCTAssertEqual(coordinator.persistedModelId, "gpt-5.6-terra")
        XCTAssertNil(mockPreferences.selectedModelId)
    }

    func test_newChatDefault_explicitModelAppliesToTheOpenedChatOnly() {
        let coordinator = makeNewChatDefaultCoordinator()
        coordinator.updateSelectedModel("gpt-5.6-terra")
        coordinator.handleNavigationCommit(tabUID: "tab-A", didChangeChat: true)

        coordinator.handleNavigationCommit(tabUID: "tab-A", didChangeChat: true)

        XCTAssertEqual(coordinator.persistedModelId, "gpt-6-luna")
    }

    func test_newChatModelSource_whenAnEntryPointOpenedTheChatOnTheSentModel_isNotOnboarding() {
        let pixelKit = PixelKitMock()
        let coordinator = makeNewChatDefaultCoordinator(pixelKit: pixelKit)
        coordinator.updateSelectedModel("gpt-5.6-terra")
        coordinator.handleNavigationCommit(tabUID: "tab-A", didChangeChat: true)

        coordinator.unifiedToggleInputVC(coordinator.viewController, didSubmitText: "hello", mode: .aiChat, trigger: .sendButton)

        XCTAssertEqual(promptSubmittedModelSource(in: pixelKit), "picked")
    }

    func test_newChatModelSource_whenOnboardingOpenedTheChatOnTheSentModel_isOnboarding() {
        let pixelKit = PixelKitMock()
        let coordinator = makeNewChatDefaultCoordinator(pixelKit: pixelKit)
        coordinator.updateSelectedModel("gpt-5.6-terra", origin: .onboarding)
        coordinator.handleNavigationCommit(tabUID: "tab-A", didChangeChat: true)

        coordinator.unifiedToggleInputVC(coordinator.viewController, didSubmitText: "hello", mode: .aiChat, trigger: .sendButton)

        XCTAssertEqual(promptSubmittedModelSource(in: pixelKit), "onboarding")
    }

    func test_newChatDefault_whenOnlyAStorageHandlerIsPassed_overLimitDefaultStillApplies() {
        let storage = DuckAiNativeMemoryStorageHandler()
        try? storage.putEntry(key: DuckAiNativeStorageReservedEntryKeys.usageLimits.rawValue, value: """
        {"notice": {"id": "weeklyReachedDegraded", "window": "weekly", "resetsAt": "2030-01-01T00:00:00Z"}, \
        "newChatDefault": {"modelId": "gpt-5.6-terra"}}
        """)

        let coordinator = makeNewChatDefaultCoordinator(duckAiNativeStorageHandler: storage)

        XCTAssertEqual(coordinator.persistedModelId, "gpt-5.6-terra")
    }

    func test_newChatDefault_whenBuiltLikeTheAddressBar_tierAppliesBeforeModelsLoadAndServerDefaultAfter() async {
        subscriptionManager.resultSubscription = .success(SubscriptionMockFactory.subscription(status: .autoRenewable, tier: .plus))
        let modelsService = NewChatDefaultModelsService()
        modelsService.result = .failure(URLError(.notConnectedToInternet))
        let coordinator = makeLoadingNewChatDefaultCoordinator(host: .omnibar,
                                                               duckAiNativeStorageHandler: DuckAiNativeMemoryStorageHandler(),
                                                               modelsService: modelsService)

        await fetchModelsAndWait(coordinator)
        XCTAssertEqual(coordinator.persistedModelId, "gpt-5.6-terra")

        modelsService.result = .success(AIChatModelsResponse(models: newChatDefaultRemoteModels,
                                                             newChatDefault: .model(id: "gpt-6-luna", reasoningEffort: nil)))
        await fetchModelsAndWait(coordinator)
        XCTAssertEqual(coordinator.persistedModelId, "gpt-6-luna")
    }

    func test_newChatDefault_whenBuiltLikeTheContextualSheet_overLimitDefaultApplies() async throws {
        let storage = DuckAiNativeMemoryStorageHandler()
        try storage.putEntry(key: DuckAiNativeStorageReservedEntryKeys.usageLimits.rawValue, value: """
        {"notice": {"id": "weeklyReachedDegraded", "window": "weekly", "resetsAt": "2030-01-01T00:00:00Z"}, \
        "newChatDefault": {"modelId": "gpt-5.6-terra"}}
        """)
        let modelsService = NewChatDefaultModelsService()
        modelsService.result = .success(AIChatModelsResponse(models: newChatDefaultRemoteModels,
                                                             newChatDefault: .model(id: "gpt-6-luna", reasoningEffort: nil)))
        let coordinator = makeLoadingNewChatDefaultCoordinator(host: .contextualChat,
                                                               usageLimitsStore: DuckAiUsageLimitsStore(storageHandler: storage),
                                                               modelsService: modelsService)

        await fetchModelsAndWait(coordinator)

        XCTAssertEqual(coordinator.persistedModelId, "gpt-5.6-terra")
    }

    func test_newChatDefault_whenBuiltLikeTheAddressBar_userDefaultModelApplies() async throws {
        try await assertUserDefaultModelApplies { storage, modelsService in
            self.makeLoadingNewChatDefaultCoordinator(host: .omnibar, userDefaultModelStorage: { _ in storage }, modelsService: modelsService)
        }
    }

    func test_newChatDefault_whenBuiltLikeTheContextualSheet_userDefaultModelApplies() async throws {
        try await assertUserDefaultModelApplies { storage, modelsService in
            self.makeLoadingNewChatDefaultCoordinator(host: .contextualChat, userDefaultModelStorage: { _ in storage }, modelsService: modelsService)
        }
    }

    func test_newChatDefault_userDefaultComesFromTheStorageOfTheTabsFireState() async throws {
        let normalStorage = DuckAiNativeMemoryStorageHandler()
        try normalStorage.putUserDefaultModel("gpt-5.6-terra")
        let fireStorage = DuckAiNativeMemoryStorageHandler()
        let modelsService = NewChatDefaultModelsService()
        modelsService.result = .success(AIChatModelsResponse(models: newChatDefaultRemoteModels,
                                                             newChatDefault: .model(id: "gpt-6-luna", reasoningEffort: nil)))
        let coordinator = makeLoadingNewChatDefaultCoordinator(host: .omnibar,
                                                               isFireTab: true,
                                                               userDefaultModelStorage: { $0 ? fireStorage : normalStorage },
                                                               modelsService: modelsService)
        await fetchModelsAndWait(coordinator)
        XCTAssertEqual(coordinator.persistedModelId, "gpt-6-luna")

        coordinator.updateIsFireTab(false)
        XCTAssertEqual(coordinator.persistedModelId, "gpt-5.6-terra")

        coordinator.updateIsFireTab(true)
        XCTAssertEqual(coordinator.persistedModelId, "gpt-6-luna")
    }

    func test_newChatDefault_whenTabHasNoPick_itFollowsADefaultChangeAfterATabSwitch() {
        let coordinator = makeNewChatDefaultCoordinator()
        coordinator.activateForTab("tab-B")

        coordinator.modelStore.newChatDefaults?.overLimitDefault = AIChatOverLimitNewChatDefault(.model(id: "gpt-5.6-terra", reasoningEffort: nil),
                                                                                                  resetsAt: .distantFuture)
        coordinator.activateForTab("tab-A")

        XCTAssertEqual(coordinator.persistedModelId, "gpt-5.6-terra")
        XCTAssertNil(coordinator.modelStore.currentModelId)
    }

    func test_newChatDefault_whenTabHasAPick_itSurvivesATabSwitch() {
        let coordinator = makeNewChatDefaultCoordinator()
        coordinator.modelStore.updateSelectedModel("gpt-5.6-terra", isNewChatContext: true)
        coordinator.activateForTab("tab-B")
        XCTAssertEqual(coordinator.persistedModelId, "gpt-6-luna")

        coordinator.activateForTab("tab-A")

        XCTAssertEqual(coordinator.persistedModelId, "gpt-5.6-terra")
    }

    func test_newChatDefault_voicePromptInExistingChat_sendsNeitherModelNorEffort() {
        let coordinator = makeNewChatDefaultCoordinator(supportedReasoningEffort: [.none, .low, .high])
        XCTAssertNotNil(coordinator.voicePromptSubmissionConfiguration.reasoningEffort)

        coordinator.bindToTab(makeTestUserScript(), hasExistingChat: true)

        XCTAssertNil(coordinator.voicePromptSubmissionConfiguration.modelId)
        XCTAssertNil(coordinator.voicePromptSubmissionConfiguration.reasoningEffort)
    }

    private func promptSubmittedModelSource(in pixelKit: PixelKitMock) -> String? {
        pixelKit.actualFireCalls.last { $0.pixel.name == "m_aichat_unified_input_prompt_submitted" }?.additionalParameters?["model_source"]
    }

    private func makeNewChatDefaultCoordinator(supportedReasoningEffort: [AIChatReasoningEffort] = [],
                                               pixelKit: PixelKitMock? = nil,
                                               duckAiNativeStorageHandler: DuckAiNativeStorageHandling? = nil) -> UnifiedToggleInputCoordinator {
        let models = ["gpt-6-luna", "gpt-5.6-terra"].map {
            AIChatModel(id: $0, name: $0, provider: .openAI, supportsImageUpload: false, entityHasAccess: true,
                        supportedReasoningEffort: supportedReasoningEffort)
        }
        let coordinator = UnifiedToggleInputCoordinator(
            host: .omnibar,
            isToggleEnabled: true,
            duckAiNativeStorageHandler: duckAiNativeStorageHandler,
            modelsService: AppOpenModelsService(models: []),
            preferences: mockPreferences,
            subscriptionManager: subscriptionManager,
            toggleModeStorage: mockToggleModeStorage,
            pixelFiring: UTIPixelFiring(pixelKit: { pixelKit }),
            updatedModelPickerFeature: MockUpdatedModelPickerFeature(isAvailable: false),
            featureFlagger: MockFeatureFlagger(enabledFeatureFlags: [.aiChatNewChatDefaultModel]),
            scheduleInputFocus: { _ in })
        coordinator.modelStore.subscriptionState = .free
        coordinator.modelStore.models = models
        coordinator.activateForTab("tab-A")
        return coordinator
    }

    private var newChatDefaultRemoteModels: [AIChatRemoteModel] {
        ["gpt-6-luna", "gpt-5.6-terra"].map {
            AIChatRemoteModel(id: $0, name: $0, provider: "openai", entityHasAccess: true, supportsImageUpload: false,
                              supportedTools: [], accessTier: [])
        }
    }

    /// Leaves tier and models to the coordinator's own `/models` fetch, as production does.
    private func assertUserDefaultModelApplies(
        whenBuilt makeCoordinator: (DuckAiNativeStorageHandling, AIChatModelsProviding) -> UnifiedToggleInputCoordinator,
        file: StaticString = #filePath,
        line: UInt = #line
    ) async throws {
        let storage = DuckAiNativeMemoryStorageHandler()
        try storage.putUserDefaultModel("gpt-5.6-terra")
        let modelsService = NewChatDefaultModelsService()
        modelsService.result = .success(AIChatModelsResponse(models: newChatDefaultRemoteModels,
                                                             newChatDefault: .model(id: "gpt-6-luna", reasoningEffort: nil)))
        let coordinator = makeCoordinator(storage, modelsService)

        await fetchModelsAndWait(coordinator)

        XCTAssertEqual(coordinator.persistedModelId, "gpt-5.6-terra", file: file, line: line)
    }

    private func makeLoadingNewChatDefaultCoordinator(host: UnifiedToggleInputHost,
                                                      isFireTab: Bool = false,
                                                      duckAiNativeStorageHandler: DuckAiNativeStorageHandling? = nil,
                                                      usageLimitsStore: DuckAiUsageLimitsStore? = nil,
                                                      userDefaultModelStorage: @escaping (Bool) -> DuckAiNativeStorageHandling? = { _ in nil },
                                                      modelsService: AIChatModelsProviding) -> UnifiedToggleInputCoordinator {
        UnifiedToggleInputCoordinator(
            host: host,
            isToggleEnabled: host == .omnibar,
            isFireTab: isFireTab,
            duckAiNativeStorageHandler: duckAiNativeStorageHandler,
            modelsService: modelsService,
            preferences: mockPreferences,
            subscriptionManager: subscriptionManager,
            toggleModeStorage: mockToggleModeStorage,
            updatedModelPickerFeature: MockUpdatedModelPickerFeature(isAvailable: false),
            usageLimitsStore: usageLimitsStore,
            userDefaultModelStorage: userDefaultModelStorage,
            featureFlagger: MockFeatureFlagger(enabledFeatureFlags: [.aiChatNewChatDefaultModel]),
            scheduleInputFocus: { _ in })
    }

    private func fetchModelsAndWait(_ coordinator: UnifiedToggleInputCoordinator) async {
        let updated = expectation(description: "models updated")
        let forward = coordinator.modelStore.onModelsUpdated
        coordinator.modelStore.onModelsUpdated = {
            forward?()
            updated.fulfill()
        }
        coordinator.fetchModels()
        await fulfillment(of: [updated], timeout: 1)
        coordinator.modelStore.onModelsUpdated = forward
    }

    private func makeAppOpenCoordinator(isFloatingUIEnabled: Bool = false,
                                        schedule: @escaping (@escaping () -> Void) -> Void) -> UnifiedToggleInputCoordinator {
        let remoteModel = AIChatRemoteModel(id: "app-open-model", name: "App Open Model", provider: "openai",
                                           entityHasAccess: true, supportsImageUpload: false,
                                           supportedTools: [AIChatRAGTool.webSearch.rawValue], accessTier: ["free"])
        let model = AIChatModel(remoteModel: remoteModel, userTier: .free)
        mockPreferences.selectedModelId = model.id
        let coordinator = UnifiedToggleInputCoordinator(
            host: .omnibar,
            isToggleEnabled: true,
            modelsService: AppOpenModelsService(models: [remoteModel]),
            preferences: mockPreferences,
            subscriptionManager: subscriptionManager,
            toggleModeStorage: mockToggleModeStorage,
            updatedModelPickerFeature: MockUpdatedModelPickerFeature(isAvailable: false),
            featureFlagger: MockFeatureFlagger(enabledFeatureFlags: isFloatingUIEnabled ? [.floatingUIiOS26, .floatingUIiOS27] : []),
            scheduleInputFocus: schedule)
        coordinator.modelStore.models = [model]
        coordinator.intentPublisher.sink { [weak coordinator] intent in
            if case .showOmnibarEditing = intent {
                coordinator?.viewController.applyOmnibarEditingShowPose()
            }
        }.store(in: &cancellables)
        return coordinator
    }

    private func showAppOpenInput() {
        if appOpenWindow == nil {
            previousAppOpenKeyWindow = UIApplication.shared.firstKeyWindow
        } else {
            appOpenWindow?.isHidden = true
            appOpenWindow?.rootViewController = nil
        }
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 844))
        window.rootViewController = sut.viewController
        window.makeKeyAndVisible()
        sut.viewController.view.layoutIfNeeded()
        appOpenWindow = window
        XCTAssertNotNil(sut.viewController.view.window)
    }

    private func seedAppOpenDraftAndTool() {
        sut.setText("retained draft")
        sut.handleToolsMenuSelection(.webSearch)
        assertAppOpenDraftAndToolArePreserved()
    }

    private func assertAppOpenDraftAndToolArePreserved(file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(sut.currentText, "retained draft", file: file, line: line)
        XCTAssertEqual(sut.inputMode, .aiChat, file: file, line: line)
        XCTAssertEqual(sut.viewController.inputMode, .aiChat, file: file, line: line)
        XCTAssertEqual(sut.selectedTool, .webSearch, file: file, line: line)
        XCTAssertEqual(sut.viewController.selectedTool, .webSearch, file: file, line: line)
    }

    func test_activateFromOmnibar_setsDisplayState() {
        sut.activateFromOmnibar()
        XCTAssertEqual(sut.displayState, .omnibar(.active))
        XCTAssertTrue(sut.isOmnibarSession)
    }

    func test_activateFromOmnibar_emitsIntent() {
        let exp = expectation(description: "showOmnibarEditing intent emitted")
        sut.intentPublisher
            .sink { intent in
                if case .showOmnibarEditing = intent { exp.fulfill() }
            }
            .store(in: &cancellables)

        sut.activateFromOmnibar()
        waitForExpectations(timeout: 1)
    }

    func test_activateFromOmnibar_defaultsToSearchMode() {
        sut.activateFromOmnibar()
        XCTAssertEqual(sut.inputMode, .search)
    }

    func test_activateFromOmnibar_respectsRequestedMode() {
        sut.syncInputModeFromExternalSource(.search)
        var publishedModes: [TextEntryMode] = []
        sut.modeChangePublisher
            .sink { publishedModes.append($0) }
            .store(in: &cancellables)

        sut.activateFromOmnibar(inputMode: .aiChat)

        XCTAssertEqual(sut.inputMode, .aiChat)
        XCTAssertTrue(publishedModes.isEmpty)
    }

    func test_activateFromOmnibar_withPrefilledText_setsPrefilledState() {
        sut.activateFromOmnibar(prefilledText: "test query")
        XCTAssertEqual(sut.textState, .prefilledSelected)
    }

    func test_activateFromOmnibar_withPrefilledTextAndToggleEnabled_selectsAllText() throws {
        let text = "test query"
        let sut = makeSynchronousFocusCoordinator()
        sut.updateToggleEnabled(true)
        sut.activateFromOmnibar(prefilledText: text)
        let textField = try XCTUnwrap(firstDescendant(of: UITextField.self, in: sut.viewController.view))

        XCTAssertFalse(textField.isHidden)
        assertAllTextIsSelected(in: textField, expectedLength: text.utf16.count)
    }

    func test_activateFromOmnibar_withPrefilledAIChatText_selectsAllText() throws {
        let text = "test prompt"
        let sut = makeSynchronousFocusCoordinator()
        sut.activateFromOmnibar(prefilledText: text, inputMode: .aiChat)
        // Scoped to the text entry: the footer card carries a text view of its own.
        let textEntry = try XCTUnwrap(firstDescendant(of: SwitchBarTextEntryView.self, in: sut.viewController.view))
        let textView = try XCTUnwrap(firstDescendant(of: UITextView.self, in: textEntry))

        XCTAssertFalse(textView.isHidden)
        assertAllTextIsSelected(in: textView, expectedLength: text.utf16.count)
    }

    func test_activateFromOmnibar_withPrefilledTextAndToggleDisabled_selectsAllText() throws {
        let text = "test query"
        let sut = makeSynchronousFocusCoordinator()
        sut.updateToggleEnabled(false)
        sut.activateFromOmnibar(prefilledText: text)
        let textField = try XCTUnwrap(firstDescendant(of: UITextField.self, in: sut.viewController.view))

        XCTAssertFalse(textField.isHidden)
        assertAllTextIsSelected(in: textField, expectedLength: text.utf16.count)
    }

    private func makeSynchronousFocusCoordinator() -> UnifiedToggleInputCoordinator {
        let coordinator = UnifiedToggleInputCoordinator(
            host: .omnibar,
            isToggleEnabled: true,
            preferences: mockPreferences,
            subscriptionManager: subscriptionManager,
            toggleModeStorage: mockToggleModeStorage,
            switchBarSubmissionMetrics: mockSubmissionMetrics,
            featureDiscovery: mockFeatureDiscovery,
            updatedModelPickerFeature: MockUpdatedModelPickerFeature(isAvailable: false),
            scheduleInputFocus: { $0() }
        )
        coordinator.delegate = mockDelegate
        return coordinator
    }

    func test_activateFromOmnibar_toggleDisabled_forcesSearchMode() {
        sut.updateToggleEnabled(false)
        sut.activateFromOmnibar(inputMode: .aiChat)
        XCTAssertEqual(sut.inputMode, .search)
    }

    func test_activateFromOmnibar_topPosition_setsVCProperties() {
        sut.activateFromOmnibar(placement: .top)
        XCTAssertEqual(sut.viewController.cardPosition, .top)
        XCTAssertTrue(sut.viewController.usesOmnibarMargins)
    }

    func test_activateFromOmnibar_bottomPosition_setsVCProperties() {
        sut.activateFromOmnibar(placement: .bottom)
        XCTAssertEqual(sut.viewController.cardPosition, .bottom)
        XCTAssertFalse(sut.viewController.usesOmnibarMargins)
    }

    func test_activateFromSearchTopPosition_withVoiceSearchDisabled_hidesInlineVoiceButton() {
        sut.updateVoiceSearchAvailability(false)

        sut.activateFromOmnibar(inputMode: .search, placement: .top)

        XCTAssertEqual(sut.viewController.handler.buttonState, .noButtons)
    }

    func test_activateFromSearchBottomPosition_withVoiceSearchDisabled_hidesInlineVoiceButton() {
        sut.updateVoiceSearchAvailability(false)

        sut.activateFromOmnibar(inputMode: .search, placement: .bottom)

        XCTAssertEqual(sut.viewController.handler.buttonState, .noButtons)
    }

    func test_activateFromSearchTopPosition_withVoiceSearchEnabled_showsInlineVoiceButton() {
        sut.updateVoiceSearchAvailability(true)

        sut.activateFromOmnibar(inputMode: .search, placement: .top)

        XCTAssertEqual(sut.viewController.handler.buttonState, .voiceOnly)
    }

    func test_activateFromSearchBottomPosition_withVoiceSearchEnabled_showsInlineVoiceButton() {
        sut.updateVoiceSearchAvailability(true)

        sut.activateFromOmnibar(inputMode: .search, placement: .bottom)

        XCTAssertEqual(sut.viewController.handler.buttonState, .voiceOnly)
    }

    func test_activateFromOmnibar_setsExpandedTrue() {
        sut.activateFromOmnibar()
        XCTAssertTrue(sut.viewController.isInputExpanded)
    }

    func test_computeRenderState_whenContentOverlayNotSuppressed_keepsContentVisibleForPrefilledText() {
        sut.activateFromOmnibar(prefilledText: "example.com")

        XCTAssertTrue(sut.computeRenderState().isContentVisible)
        XCTAssertEqual(sut.textState, .prefilledSelected)
    }

    func test_setContentOverlaySuppressed_whenOmnibarActive_hidesContentButKeepsInputVisible() {
        sut.activateFromOmnibar()

        sut.setContentOverlaySuppressed(true)

        let renderState = sut.computeRenderState()
        XCTAssertTrue(renderState.isInputVisible)
        XCTAssertFalse(renderState.isContentVisible)
        XCTAssertTrue(sut.isOmnibarSession)
    }

    func test_setContentOverlaySuppressed_whenOmnibarActiveWithPrefilledText_hidesContentButKeepsInputVisible() {
        sut.activateFromOmnibar(prefilledText: "example.com")

        sut.setContentOverlaySuppressed(true)

        let renderState = sut.computeRenderState()
        XCTAssertTrue(renderState.isInputVisible)
        XCTAssertFalse(renderState.isContentVisible)
        XCTAssertEqual(sut.textState, .prefilledSelected)
    }

    func test_setContentOverlaySuppressed_whenOmnibarActiveAndTextEntered_keepsContentVisible() {
        sut.activateFromOmnibar()
        sut.setContentOverlaySuppressed(true)

        sut.unifiedToggleInputVC(sut.viewController, didChangeText: "duck")

        XCTAssertTrue(sut.computeRenderState().isContentVisible)
    }

    func test_activateFromOmnibar_bottomPosition_leavesBarInCollapsedStartPose() {
        sut.activateFromOmnibar(placement: .bottom)
        // Bottom pre-stages to collapsed; the show animation expands it.
        XCTAssertFalse(sut.viewController.isInputExpanded)
    }

    func test_activateFromOmnibar_emitsIntentWithBothHeights() {
        let exp = expectation(description: "showOmnibarEditing emitted with pending height")
        sut.intentPublisher
            .sink { intent in
                if case .showOmnibarEditing(let height, let pending) = intent {
                    XCTAssertGreaterThan(height, 0)
                    XCTAssertNotNil(pending)
                    exp.fulfill()
                }
            }
            .store(in: &cancellables)

        sut.activateFromOmnibar(placement: .bottom)
        waitForExpectations(timeout: 1)
    }

    func test_deactivateToOmnibar_resetsVCProperties() {
        sut.activateFromOmnibar(placement: .top)
        sut.deactivateToOmnibar()

        XCTAssertEqual(sut.viewController.cardPosition, .bottom)
        XCTAssertFalse(sut.viewController.usesOmnibarMargins)
        XCTAssertFalse(sut.viewController.isInputExpanded)
    }

    func test_deactivateToOmnibar_resetsState() {
        sut.activateFromOmnibar(prefilledText: "test")
        sut.deactivateToOmnibar()

        XCTAssertEqual(sut.displayState, .hidden)
        // Text is preserved through deactivate; the dismiss completion handler clears it after the animation.
        XCTAssertEqual(sut.textState, .prefilledSelected)
        XCTAssertFalse(sut.isOmnibarSession)
    }

    func test_deactivateToOmnibar_emitsIntent() {
        sut.activateFromOmnibar()

        let exp = expectation(description: "hideOmnibarEditing intent emitted")
        sut.intentPublisher
            .sink {
                if $0 == .hideOmnibarEditing(animated: true, reattachingOmnibar: true) {
                    exp.fulfill()
                }
            }
            .store(in: &cancellables)

        sut.deactivateToOmnibar()
        waitForExpectations(timeout: 1)
    }

    func test_deactivateToOmnibar_whenKeepingOmnibarDetached_emitsIntentWithoutReattachment() {
        sut.activateFromOmnibar()

        let exp = expectation(description: "hideOmnibarEditing intent emitted without reattachment")
        sut.intentPublisher
            .sink {
                if $0 == .hideOmnibarEditing(animated: false, reattachingOmnibar: false) {
                    exp.fulfill()
                }
            }
            .store(in: &cancellables)

        sut.deactivateToOmnibar(animateDismiss: false, reattachingOmnibar: false)
        waitForExpectations(timeout: 1)
    }

    func testWhenCompletingOmnibarDeactivationThenStateResetsWithoutAnotherDismissIntent() {
        sut.activateFromOmnibar(prefilledText: "test")

        let exp = expectation(description: "no duplicate dismiss intent emitted")
        exp.isInverted = true
        sut.intentPublisher
            .sink { _ in exp.fulfill() }
            .store(in: &cancellables)

        XCTAssertTrue(sut.completeOmnibarDeactivation(resetView: false))
        XCTAssertEqual(sut.displayState, .hidden)
        XCTAssertFalse(sut.isOmnibarSession)
        waitForExpectations(timeout: 0.1)
    }

    func test_deactivateToOmnibar_guardsWhenNotActive() {
        let exp = expectation(description: "no intent emitted")
        exp.isInverted = true
        sut.intentPublisher
            .sink { _ in exp.fulfill() }
            .store(in: &cancellables)

        sut.deactivateToOmnibar()
        waitForExpectations(timeout: 0.1)
    }

    // MARK: - Omnibar Editing Input Visibility

    func test_updateOmnibarInputVisibility_activeToInactive() {
        sut.activateFromOmnibar(placement: .bottom)

        sut.updateOmnibarInputVisibility(false)

        XCTAssertEqual(sut.displayState, .omnibar(.inactive))
    }

    func testKeyboardHideDuringOmnibarDismissKeepsDismissalInControl() {
        sut.activateFromOmnibar(placement: .bottom)
        var intents: [UnifiedToggleInputIntent] = []
        sut.intentPublisher.sink { intents.append($0) }.store(in: &cancellables)

        sut.updateOmnibarInputVisibility(false, isDismissingOmnibar: true)

        XCTAssertEqual(sut.displayState, .omnibar(.active))
        XCTAssertTrue(intents.isEmpty)
        XCTAssertTrue(sut.completeOmnibarDeactivation(resetView: false))
        XCTAssertEqual(sut.displayState, .hidden)
    }

    func test_updateOmnibarInputVisibility_topOmnibarAwaitFallbackTransitionsToInactive() {
        sut.activateFromOmnibar(placement: .top)

        sut.updateOmnibarInputVisibility(false)

        XCTAssertEqual(sut.displayState, .omnibar(.active))

        let exp = expectation(description: "top omnibar keyboard await fallback transitions to inactive")
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in
            XCTAssertEqual(self?.sut.displayState, .omnibar(.inactive))
            exp.fulfill()
        }

        waitForExpectations(timeout: 1)
    }

    func test_updateOmnibarInputVisibility_inactiveToActive() {
        sut.activateFromOmnibar(placement: .bottom)
        sut.updateOmnibarInputVisibility(false)

        sut.updateOmnibarInputVisibility(true)

        XCTAssertEqual(sut.displayState, .omnibar(.active))
    }

    func test_updateOmnibarInputVisibility_emitsInactiveIntent() {
        sut.activateFromOmnibar(placement: .bottom)
        let exp = expectation(description: "showOmnibarInactive intent emitted")
        sut.intentPublisher
            .sink { if $0 == .showOmnibarInactive { exp.fulfill() } }
            .store(in: &cancellables)

        sut.updateOmnibarInputVisibility(false)

        waitForExpectations(timeout: 1)
    }

    func test_updateOmnibarInputVisibility_emitsActiveIntent() {
        sut.activateFromOmnibar(placement: .bottom)
        sut.updateOmnibarInputVisibility(false)
        let exp = expectation(description: "showOmnibarActive intent emitted")
        sut.intentPublisher
            .sink { if $0 == .showOmnibarActive { exp.fulfill() } }
            .store(in: &cancellables)

        sut.updateOmnibarInputVisibility(true)

        waitForExpectations(timeout: 1)
    }

    func test_updateOmnibarInputVisibility_ignoresWhenNotOmnibar() {
        sut.showExpanded()
        let exp = expectation(description: "no intent emitted")
        exp.isInverted = true
        sut.intentPublisher
            .sink { _ in exp.fulfill() }
            .store(in: &cancellables)

        sut.updateOmnibarInputVisibility(false)

        waitForExpectations(timeout: 0.1)
    }

    func test_deactivateToOmnibar_fromInactive_hidesOmnibarEditing() {
        sut.activateFromOmnibar(placement: .bottom)
        sut.updateOmnibarInputVisibility(false)

        sut.deactivateToOmnibar()

        XCTAssertEqual(sut.displayState, .hidden)
    }

    func test_isOmnibarSession_trueForInactiveState() {
        sut.activateFromOmnibar(placement: .bottom)
        sut.updateOmnibarInputVisibility(false)

        XCTAssertEqual(sut.displayState, .omnibar(.inactive))
        XCTAssertTrue(sut.isOmnibarSession)
    }

    func test_dismissOmnibarKeyboard_guardsWhenNotOmnibarActive() {
        sut.showExpanded()
        sut.dismissOmnibarKeyboard()
        XCTAssertEqual(sut.displayState, .aiTab(.expanded))
    }

    func test_dismissOmnibarKeyboard_guardsWhenOmnibarInactive() {
        sut.activateFromOmnibar(placement: .bottom)
        sut.updateOmnibarInputVisibility(false)
        sut.dismissOmnibarKeyboard()
        XCTAssertEqual(sut.displayState, .omnibar(.inactive))
    }

    func test_submitSearch_fromOmnibarInactive_deactivates() {
        sut.activateFromOmnibar(inputMode: .search, placement: .bottom)
        sut.updateOmnibarInputVisibility(false)

        sut.unifiedToggleInputVC(sut.viewController, didSubmitText: "query", mode: .search, trigger: .sendButton)

        XCTAssertEqual(sut.displayState, .hidden)
    }

    // MARK: - Content View Controller Ownership

    func test_contentViewController_createdOnInit() {
        XCTAssertNotNil(sut.contentViewController)
    }

    // MARK: - Input Mode Management

    func test_updateInputMode_setsMode() {
        sut.updateInputMode(.search, animated: false)
        XCTAssertEqual(sut.inputMode, .search)
    }

    func test_updateInputMode_onlyUpdatesInputMode_doesNotApplyFullConfig() {
        sut.showExpanded(inputMode: .aiChat)
        let expandedBefore = sut.viewController.isInputExpanded
        let modeBefore = sut.viewController.inputMode

        sut.updateInputMode(.search, animated: false)

        XCTAssertEqual(sut.viewController.inputMode, .search, "inputMode should update")
        XCTAssertNotEqual(modeBefore, .search, "precondition: mode was different before")
        XCTAssertEqual(sut.viewController.isInputExpanded, expandedBefore, "expansion state should not change")
    }

    func test_syncInputModeFromExternalSource_onlyUpdatesInputMode_doesNotApplyFullConfig() {
        sut.showExpanded(inputMode: .aiChat)
        let expandedBefore = sut.viewController.isInputExpanded

        sut.syncInputModeFromExternalSource(.search)

        XCTAssertEqual(sut.viewController.inputMode, .search, "inputMode should update")
        XCTAssertEqual(sut.viewController.isInputExpanded, expandedBefore, "expansion state should not change")
    }

    func test_updateInputMode_firstModeChangeFromBottomOmnibar_keepsActivePresentation() {
        sut.activateFromOmnibar(inputMode: .search, placement: .bottom)

        sut.updateInputMode(.aiChat, animated: false)

        XCTAssertEqual(sut.displayState, .omnibar(.active))
        XCTAssertEqual(sut.viewController.inputMode, .aiChat)
        // Bottom bar sits in show-animation start pose here; expansion runs in the intent handler.

        let renderState = sut.computeRenderState()
        XCTAssertEqual(renderState.cardPosition, .bottom)
        XCTAssertTrue(renderState.isInputVisible)
        XCTAssertTrue(renderState.isContentVisible)
        XCTAssertTrue(renderState.isExpanded)
        XCTAssertFalse(renderState.inactiveAppearance)
    }

    func test_updateInputMode_emitsMode() {
        let exp = expectation(description: "modeChangePublisher emits")
        sut.modeChangePublisher
            .sink { XCTAssertEqual($0, .search); exp.fulfill() }
            .store(in: &cancellables)

        sut.updateInputMode(.search, animated: false)
        waitForExpectations(timeout: 1)
    }

    func test_updateInputMode_emitsUserModeChange() {
        var userModes: [TextEntryMode] = []
        sut.userModeChangePublisher
            .sink { userModes.append($0) }
            .store(in: &cancellables)

        sut.updateInputMode(.search, animated: false)

        XCTAssertEqual(userModes, [.search])
    }

    func test_syncInputModeFromExternalSource_emitsModeChangeButNotUserModeChange() {
        sut.syncInputModeFromExternalSource(.aiChat)
        var modes: [TextEntryMode] = []
        var userModes: [TextEntryMode] = []
        sut.modeChangePublisher
            .sink { modes.append($0) }
            .store(in: &cancellables)
        sut.userModeChangePublisher
            .sink { userModes.append($0) }
            .store(in: &cancellables)

        sut.syncInputModeFromExternalSource(.search)

        XCTAssertEqual(modes, [.search])
        XCTAssertTrue(userModes.isEmpty)
    }

    func test_updateInputMode_toggleDisabled_forcesSearchInOmnibarSession() {
        sut.activateFromOmnibar()
        sut.updateToggleEnabled(false)
        sut.updateInputMode(.aiChat, animated: false)
        XCTAssertEqual(sut.inputMode, .search)
    }

    func test_syncInputModeFromExternalSource_setsMode() {
        sut.syncInputModeFromExternalSource(.search)
        XCTAssertEqual(sut.inputMode, .search)
    }

    func test_syncInputModeFromExternalSource_toggleDisabled_forcesSearchInOmnibarSession() {
        sut.activateFromOmnibar()
        sut.updateToggleEnabled(false)
        sut.syncInputModeFromExternalSource(.aiChat)
        XCTAssertEqual(sut.inputMode, .search)
    }

    // MARK: - Toggle Enabled

    func test_updateToggleEnabled_setsFlag() {
        sut.updateToggleEnabled(false)
        XCTAssertFalse(sut.isToggleEnabled)
    }

    func test_updateToggleEnabled_false_forcesSearchModeWhenOmnibar() {
        sut.activateFromOmnibar(inputMode: .aiChat)
        sut.updateToggleEnabled(false)
        XCTAssertEqual(sut.inputMode, .search)
    }

    func test_updateToggleEnabled_false_forcesAIChatModeWhenAITab() {
        sut.showExpanded(inputMode: .search)
        sut.updateToggleEnabled(false)
        XCTAssertEqual(sut.inputMode, .aiChat)
    }

    func test_updateInputMode_toggleDisabled_forcesAIChatInAITabSession() {
        sut.showExpanded()
        sut.updateToggleEnabled(false)
        sut.updateInputMode(.search, animated: false)
        XCTAssertEqual(sut.inputMode, .aiChat)
    }

    func test_syncInputModeFromExternalSource_toggleDisabled_forcesAIChatInAITabSession() {
        sut.showExpanded()
        sut.updateToggleEnabled(false)
        sut.syncInputModeFromExternalSource(.search)
        XCTAssertEqual(sut.inputMode, .aiChat)
    }

    func test_updateToggleEnabled_false_clearsAttachmentErrorBannerWhenOmnibar() {
        let validationMessage = UserText.aiChatAttachmentFileTooManyPages(maxPagesPerFile: 8)
        sut.activateFromOmnibar(inputMode: .aiChat)
        sut.viewController.addAttachment(.invalidFile(UnifiedToggleInputInvalidFileAttachment(
            fileName: "too-many-pages.pdf",
            mimeType: "application/pdf",
            fileSizeBytes: 1_000,
            validationMessage: validationMessage
        )))
        sut.viewController.showAttachmentValidationError(validationMessage)
        XCTAssertEqual(sut.viewController.attachmentValidationMessage, validationMessage)

        sut.updateToggleEnabled(false)

        XCTAssertEqual(sut.inputMode, .search)
        XCTAssertNil(sut.viewController.attachmentValidationMessage)
    }

    func test_updateToggleEnabled_noChangeIsNoOp() {
        let exp = expectation(description: "no mode change emitted")
        exp.isInverted = true
        sut.modeChangePublisher
            .sink { _ in exp.fulfill() }
            .store(in: &cancellables)

        sut.updateToggleEnabled(true)
        waitForExpectations(timeout: 0.1)
    }

    // MARK: - Fire Tab

    func test_updateIsFireTab_true_updatesHandler() {
        XCTAssertFalse(sut.viewController.handler.isFireTab)
        sut.updateIsFireTab(true)
        XCTAssertTrue(sut.viewController.handler.isFireTab)
    }

    func test_updateIsFireTab_falseAfterTrue_updatesHandler() {
        sut.updateIsFireTab(true)
        sut.updateIsFireTab(false)
        XCTAssertFalse(sut.viewController.handler.isFireTab)
    }

    // MARK: - Submit From Omnibar Editing

    func test_submitSearch_fromOmnibarEditing_deactivates() {
        sut.activateFromOmnibar(inputMode: .search)
        sut.unifiedToggleInputVC(sut.viewController, didSubmitText: "query", mode: .search, trigger: .sendButton)
        XCTAssertEqual(sut.displayState, .hidden)
        XCTAssertFalse(sut.isOmnibarSession)
    }

    func test_submitAIChat_fromOmnibarEditing_deactivates() {
        sut.activateFromOmnibar(inputMode: .aiChat)
        sut.unifiedToggleInputVC(sut.viewController, didSubmitText: "prompt", mode: .aiChat, trigger: .sendButton)
        XCTAssertEqual(sut.displayState, .hidden)
        XCTAssertFalse(sut.isOmnibarSession)
    }

    // MARK: - External Submission Handlers

    func test_handleExternalQuerySubmission_deactivatesOmnibarEditing() {
        sut.activateFromOmnibar()
        sut.handleExternalSubmission(.query)
        XCTAssertEqual(sut.displayState, .hidden)
    }

    func test_handleExternalQuerySubmission_hidesAITab() {
        sut.showExpanded()
        sut.handleExternalSubmission(.query)
        XCTAssertEqual(sut.displayState, .hidden)
    }

    func test_handleExternalQuerySubmission_noOpWhenHidden() {
        sut.handleExternalSubmission(.query)
        XCTAssertEqual(sut.displayState, .hidden)
    }

    func test_handleExternalPromptSubmission_deactivatesOmnibarEditing() {
        sut.activateFromOmnibar()
        sut.handleExternalSubmission(.prompt)
        XCTAssertEqual(sut.displayState, .hidden)
    }

    func test_handleExternalPromptSubmission_collapsesAITab() {
        sut.showExpanded()
        sut.handleExternalSubmission(.prompt)
        XCTAssertEqual(sut.displayState, .aiTab(.collapsed))
    }

    func test_handleExternalPromptSubmission_fromAITab_clearsPendingAttachments() {
        sut.showExpanded()
        sut.viewController.addAttachment(.image(AIChatImageAttachment(image: UIImage(), fileName: "test.png")))

        sut.handleExternalSubmission(.prompt)

        XCTAssertTrue(sut.viewController.currentAttachments.isEmpty)
    }

    func test_handleExternalPromptSubmission_noOpWhenHidden() {
        sut.handleExternalSubmission(.prompt)
        XCTAssertEqual(sut.displayState, .hidden)
    }

    // MARK: - Clear Text

    func test_clearText_resetsTextState() {
        sut.unifiedToggleInputVC(sut.viewController, didChangeText: "hello")
        sut.clearText()
        XCTAssertEqual(sut.textState, .empty)
    }

    // MARK: - showCollapsed Resets Input Mode

    func test_showCollapsed_resetsInputModeToAIChat() {
        sut.showExpanded(inputMode: .search)
        XCTAssertEqual(sut.inputMode, .search)

        sut.showCollapsed()
        XCTAssertEqual(sut.inputMode, .aiChat)
    }

    // MARK: - AI Tab Search Inactive State

    func test_updateOmnibarInputVisibility_aiTabSearch_becomesInactiveOnHide() {
        sut.showExpanded(inputMode: .search)

        sut.updateOmnibarInputVisibility(false)

        XCTAssertEqual(sut.displayState, .aiTab(.expanded))
    }

    func test_updateOmnibarInputVisibility_aiTabSearch_becomesActiveOnShow() {
        sut.showExpanded(inputMode: .search)
        sut.updateOmnibarInputVisibility(false)

        sut.updateOmnibarInputVisibility(true)

        XCTAssertEqual(sut.displayState, .aiTab(.expanded))
    }

    func test_updateOmnibarInputVisibility_aiTabAIChat_isIgnored() {
        sut.showExpanded(inputMode: .aiChat)

        let exp = expectation(description: "no intent emitted")
        exp.isInverted = true
        sut.intentPublisher
            .sink { _ in exp.fulfill() }
            .store(in: &cancellables)

        sut.updateOmnibarInputVisibility(false)
        waitForExpectations(timeout: 0.1)
    }
    // MARK: - Stop Generating State

    func test_aiChatStatus_loading_setsIsGenerating() {
        sut.aiChatStatus = .loading
        let handler = sut.viewController.handler
        XCTAssertTrue(handler.isGenerating)
    }

    func test_aiChatStatus_streaming_setsIsGenerating() {
        sut.aiChatStatus = .streaming
        let handler = sut.viewController.handler
        XCTAssertTrue(handler.isGenerating)
    }

    func test_aiChatStatus_startStreamNewPrompt_setsIsGenerating() {
        sut.aiChatStatus = .startStreamNewPrompt
        let handler = sut.viewController.handler
        XCTAssertTrue(handler.isGenerating)
    }

    func test_aiChatStatus_ready_clearsIsGenerating() {
        sut.aiChatStatus = .streaming
        sut.aiChatStatus = .ready
        let handler = sut.viewController.handler
        XCTAssertFalse(handler.isGenerating)
    }

    func test_aiChatStatus_ready_restoresAttachmentButtonAndMenuAfterGenerating() {
        configureImageAttachments()
        sut.updateImageButtonVisibility()
        XCTAssertTrue(sut.viewController.isImageButtonEnabled)
        XCTAssertNotNil(sut.viewController.attachmentMenu)

        sut.aiChatStatus = .streaming
        XCTAssertFalse(sut.viewController.isImageButtonEnabled)
        XCTAssertNil(sut.viewController.attachmentMenu)

        sut.aiChatStatus = .ready
        XCTAssertTrue(sut.viewController.isImageButtonEnabled)
        XCTAssertNotNil(sut.viewController.attachmentMenu)
    }

    func test_unbind_whileGenerating_clearsIsGenerating() {
        let userScript = makeTestUserScript()
        sut.bindToTab(userScript)
        sut.aiChatStatus = .streaming
        sut.unbind()
        XCTAssertEqual(sut.aiChatStatus, .unknown)
    }

    func test_stopGeneratingTap_forwardsToDidPressStopGeneratingButton() {
        let exp = expectation(description: "didPressStopGeneratingButton fires")
        sut.didPressStopGeneratingButton
            .sink { exp.fulfill() }
            .store(in: &cancellables)

        sut.viewController.handler.stopGeneratingButtonTapped()
        waitForExpectations(timeout: 1)
    }

    // MARK: - Customize Responses Button

    func test_customizeResponsesTap_forwardsPublisher() {
        let exp = expectation(description: "didPressCustomizeResponsesButton fires")
        sut.didPressCustomizeResponsesButton
            .sink { exp.fulfill() }
            .store(in: &cancellables)

        sut.viewController.handler.customizeResponsesButtonTapped()
        waitForExpectations(timeout: 1)
    }

    func testWhenTextInputFocusChangesThenEachChangeIsForwardedToTheChat() {
        var received: [Bool] = []
        sut.didChangeInputFocus
            .sink { received.append($0) }
            .store(in: &cancellables)

        sut.viewController.handler.textInputFocusChanged(true)
        sut.viewController.handler.textInputFocusChanged(false)

        XCTAssertEqual(received, [true, false])
    }

    func test_customizeResponsesTap_collapsesInput() {
        sut.showExpanded()
        XCTAssertEqual(sut.displayState, .aiTab(.expanded))

        sut.viewController.handler.customizeResponsesButtonTapped()
        XCTAssertEqual(sut.displayState, .aiTab(.collapsed))
    }

    func test_customizeResponsesTap_preservesSelectedTool() {
        mockPreferences.selectedModelId = "gpt-5"
        sut.modelStore.models = [makeModel(id: "gpt-5", access: true, supportedTools: [.webSearch])]
        sut.showExpanded()
        sut.handleToolsMenuSelection(.webSearch)
        XCTAssertEqual(sut.selectedTool, .webSearch)

        sut.handleToolsMenuSelection(.customizeResponses)

        XCTAssertEqual(sut.selectedTool, .webSearch)
        XCTAssertEqual(sut.viewController.selectedTool, .webSearch)
    }

    func test_toolsMenu_containsCustomizeResponsesAction_onAITab() {
        sut.showExpanded()

        let actionTitles = toolsMenuActions().map(\.title)

        XCTAssertTrue(actionTitles.contains(UserText.aiChatToolbarCustomizeResponsesMenuTitle))
    }

    func test_toolsMenu_customizeResponsesHasNoIcon_onAITab() {
        sut.showExpanded()

        let customize = toolsMenuActions().first { $0.title == UserText.aiChatToolbarCustomizeResponsesMenuTitle }

        XCTAssertNotNil(customize)
        XCTAssertNil(customize?.image)
    }

    func test_toolsMenu_separatesCustomizeResponsesFromToolsWithDivider_onAITab() {
        sut.showExpanded()

        let children = sut.viewController.toolsMenu?.children ?? []
        let topLevelActionTitles = children.compactMap { ($0 as? UIAction)?.title }
        let inlineMenus = children.compactMap { $0 as? UIMenu }.filter { $0.options.contains(.displayInline) }

        // Customize Responses stays a top-level action; the tools live in their own inline
        // (divider-separated) section.
        XCTAssertEqual(topLevelActionTitles, [UserText.aiChatToolbarCustomizeResponsesMenuTitle])
        XCTAssertEqual(inlineMenus.count, 1)
        let inlineTitles = inlineMenus.first?.children.compactMap { ($0 as? UIAction)?.title } ?? []
        XCTAssertTrue(inlineTitles.contains(UserText.aiChatToolbarWebSearchToolTitle))
        XCTAssertTrue(inlineTitles.contains(UserText.aiChatToolbarImageGenerationToolTitle))
    }

    // MARK: - Simplified prompt box

    func test_simplifiedPromptBox_movesToolsIntoTheAttachMenuAndHidesTheToolsButton() {
        sut = makeSimplifiedPromptBoxSUT()
        configureSimplifiedPromptBoxModel(supportsImageUpload: true)
        sut.activateFromOmnibar(inputMode: .aiChat)

        XCTAssertTrue(sut.viewController.isToolsButtonHidden)
        XCTAssertNil(sut.viewController.toolsMenu)
        let children = sut.viewController.attachmentMenu?.children ?? []
        let toolsSection = children.last as? UIMenu
        XCTAssertEqual(toolsSection?.options.contains(.displayInline), true, "The tools sit in their own section below a divider")
        XCTAssertEqual(toolsSection?.children.compactMap { ($0 as? UIAction)?.title },
                       [UserText.aiChatToolbarImageGenerationToolTitle, UserText.aiChatToolbarWebSearchToolTitle])
    }

    func test_simplifiedPromptBox_attachMenuToolRowsNeverShowACheckmark() {
        sut = makeSimplifiedPromptBoxSUT()
        configureSimplifiedPromptBoxModel(supportsImageUpload: true)
        sut.activateFromOmnibar(inputMode: .aiChat)

        sut.handleAttachMenuToolSelection(.webSearch)

        let toolActions = (sut.viewController.attachmentMenu?.children.last as? UIMenu)?.children.compactMap { $0 as? UIAction } ?? []
        XCTAssertFalse(toolActions.isEmpty)
        XCTAssertTrue(toolActions.allSatisfy { $0.state == .off })
        XCTAssertEqual(sut.viewController.selectedTool, .webSearch, "The chip carries the selection")
    }

    func test_simplifiedPromptBox_pickingTheActiveToolAgainKeepsItOn() {
        sut = makeSimplifiedPromptBoxSUT()
        configureSimplifiedPromptBoxModel()
        sut.activateFromOmnibar(inputMode: .aiChat)

        sut.handleAttachMenuToolSelection(.webSearch)
        sut.handleAttachMenuToolSelection(.webSearch)

        XCTAssertEqual(sut.selectedTool, .webSearch)
        XCTAssertEqual(sut.viewController.selectedTool, .webSearch)
    }

    func test_simplifiedPromptBox_pickingTheOtherToolSwapsTheChip() {
        sut = makeSimplifiedPromptBoxSUT()
        configureSimplifiedPromptBoxModel()
        sut.activateFromOmnibar(inputMode: .aiChat)
        sut.handleAttachMenuToolSelection(.webSearch)

        sut.handleAttachMenuToolSelection(.imageGeneration)

        XCTAssertEqual(sut.selectedTool, .imageGeneration)
        XCTAssertEqual(sut.viewController.selectedTool, .imageGeneration)
    }

    func test_simplifiedPromptBox_chipClearTurnsTheToolOff() {
        sut = makeSimplifiedPromptBoxSUT()
        configureSimplifiedPromptBoxModel()
        sut.activateFromOmnibar(inputMode: .aiChat)
        sut.handleAttachMenuToolSelection(.webSearch)

        sut.clearSelectedTool()

        XCTAssertNil(sut.selectedTool)
        XCTAssertNil(sut.viewController.selectedTool)
    }

    func test_simplifiedPromptBox_keepsTheAttachButtonForAModelThatOnlySupportsATool() {
        sut = makeSimplifiedPromptBoxSUT()
        configureSimplifiedPromptBoxModel(supportsImageUpload: false, supportedTools: [.webSearch])
        sut.activateFromOmnibar(inputMode: .aiChat)

        XCTAssertFalse(sut.viewController.isImageButtonHidden)
        XCTAssertTrue(sut.viewController.isImageButtonEnabled)
        XCTAssertNotNil(sut.viewController.attachmentMenu)
    }

    func test_simplifiedPromptBox_dropsCustomizeResponsesFromTheInput_onAITab() {
        sut = makeSimplifiedPromptBoxSUT()
        configureSimplifiedPromptBoxModel(supportsImageUpload: true)
        sut.showExpanded()

        let titles = flattenedActions(sut.viewController.attachmentMenu?.children ?? []).map(\.title)
            + toolsMenuActions().map(\.title)

        XCTAssertFalse(titles.contains(UserText.aiChatToolbarCustomizeResponsesMenuTitle))
    }

    func test_simplifiedPromptBoxOff_keepsTheToolsButtonAndTheAttachMenuWithoutTools() {
        sut = UnifiedToggleInputCoordinator(
            host: .omnibar,
            isToggleEnabled: true,
            preferences: mockPreferences,
            subscriptionManager: subscriptionManager,
            toggleModeStorage: mockToggleModeStorage,
            updatedModelPickerFeature: MockUpdatedModelPickerFeature(isAvailable: false),
            featureFlagger: MockFeatureFlagger(enabledFeatureFlags: [])
        )
        configureSimplifiedPromptBoxModel(supportsImageUpload: true)
        sut.activateFromOmnibar(inputMode: .aiChat)

        XCTAssertFalse(sut.viewController.isToolsButtonHidden)
        XCTAssertNotNil(sut.viewController.toolsMenu)
        let attachTitles = flattenedActions(sut.viewController.attachmentMenu?.children ?? []).map(\.title)
        XCTAssertFalse(attachTitles.contains(UserText.aiChatToolbarWebSearchToolTitle))
    }

    func test_simplifiedPromptBox_followsTheFlagWhenItChangesWhileTheAppRuns() {
        let featureFlagger = MockFeatureFlagger(enabledFeatureFlags: [])
        sut = UnifiedToggleInputCoordinator(
            host: .omnibar,
            isToggleEnabled: true,
            preferences: mockPreferences,
            subscriptionManager: subscriptionManager,
            toggleModeStorage: mockToggleModeStorage,
            updatedModelPickerFeature: MockUpdatedModelPickerFeature(isAvailable: false),
            featureFlagger: featureFlagger
        )
        configureSimplifiedPromptBoxModel(supportsImageUpload: true)
        sut.showExpanded()
        XCTAssertFalse(sut.viewController.isToolsButtonHidden, "Flag off: today's tools button")
        XCTAssertTrue(toolsMenuActions().map(\.title).contains(UserText.aiChatToolbarCustomizeResponsesMenuTitle))

        featureFlagger.enabledFeatureFlags = [.unifiedToggleInputSimplifiedPromptBox]
        sut.showExpanded()
        XCTAssertTrue(sut.viewController.isToolsButtonHidden, "Flag turned on: the tools move into the attach menu")
        let attachTitles = flattenedActions(sut.viewController.attachmentMenu?.children ?? []).map(\.title)
        XCTAssertTrue(attachTitles.contains(UserText.aiChatToolbarWebSearchToolTitle))
        XCTAssertFalse(attachTitles.contains(UserText.aiChatToolbarCustomizeResponsesMenuTitle))

        featureFlagger.enabledFeatureFlags = []
        sut.showExpanded()
        XCTAssertFalse(sut.viewController.isToolsButtonHidden, "Flag turned off again: the tools button is back")
        XCTAssertTrue(toolsMenuActions().map(\.title).contains(UserText.aiChatToolbarCustomizeResponsesMenuTitle))
        let attachTitlesAfter = flattenedActions(sut.viewController.attachmentMenu?.children ?? []).map(\.title)
        XCTAssertFalse(attachTitlesAfter.contains(UserText.aiChatToolbarWebSearchToolTitle))
    }

    func test_simplifiedPromptBoxPixels_reportTheToolRowsAndFollowTheFlagWhileTheAppRuns() throws {
        guard #available(iOS 16.0, *) else {
            throw XCTSkip("UIAction.performWithSender requires iOS 16")
        }
        let featureFlagger = MockFeatureFlagger(enabledFeatureFlags: [])
        let pixelKitMock = PixelKitMock()
        sut = UnifiedToggleInputCoordinator(
            host: .omnibar,
            isToggleEnabled: true,
            preferences: mockPreferences,
            subscriptionManager: subscriptionManager,
            toggleModeStorage: mockToggleModeStorage,
            pixelFiring: UTIPixelFiring(pixelKit: { pixelKitMock }),
            updatedModelPickerFeature: MockUpdatedModelPickerFeature(isAvailable: false),
            featureFlagger: featureFlagger
        )
        configureSimplifiedPromptBoxModel(supportsImageUpload: true)
        sut.showExpanded()

        sut.handleToolsMenuSelection(.webSearch)
        XCTAssertEqual(firedParameters(pixelKitMock, "m_aichat_unified_input_web_search_selected").last?["simplified_prompt_box"], "off")

        featureFlagger.enabledFeatureFlags = [.unifiedToggleInputSimplifiedPromptBox]
        sut.clearSelectedTool()
        sut.showExpanded()
        let toolRows = (sut.viewController.attachmentMenu?.children.last as? UIMenu)?.children.compactMap { $0 as? UIAction } ?? []
        try XCTUnwrap(toolRows.first { $0.title == UserText.aiChatToolbarWebSearchToolTitle }).performWithSender(nil, target: nil)
        try XCTUnwrap(toolRows.first { $0.title == UserText.aiChatToolbarImageGenerationToolTitle }).performWithSender(nil, target: nil)

        let picks = firedParameters(pixelKitMock, "m_aichat_unified_input_attach_menu_item_selected")
        XCTAssertEqual(picks.map { $0["item"] }, ["web_search", "create_image"],
                       "Each tool pick counts as a pick, so the open-without-pick guardrail doesn't trip")
        XCTAssertEqual(picks.map { $0["simplified_prompt_box"] }, ["on", "on"])
        XCTAssertEqual(firedParameters(pixelKitMock, "m_aichat_unified_input_web_search_selected").last?["simplified_prompt_box"], "on")
        XCTAssertEqual(firedParameters(pixelKitMock, "m_aichat_unified_input_image_generation_selected").last?["simplified_prompt_box"], "on")
    }

    /// Parameters of each fire of `name`, whether the event carries them or the call passes them.
    private func firedParameters(_ pixelKitMock: PixelKitMock, _ name: String) -> [[String: String]] {
        pixelKitMock.actualFireCalls
            .filter { $0.pixel.name == name }
            .map { ($0.pixel.parameters ?? [:]).merging($0.additionalParameters ?? [:]) { $1 } }
    }

    func test_handleToolsMenuSelection_customizeResponses_forwardsToHandler() {
        let exp = expectation(description: "didPressCustomizeResponsesButton fires")
        sut.didPressCustomizeResponsesButton
            .sink { exp.fulfill() }
            .store(in: &cancellables)

        sut.handleToolsMenuSelection(.customizeResponses)

        waitForExpectations(timeout: 1)
    }

    func test_toolsMenu_doesNotContainCustomizeResponsesAction_inOmnibar() {
        sut.activateFromOmnibar(inputMode: .aiChat)
        sut.updateInputMode(.aiChat, animated: false)

        let actionTitles = toolsMenuActions().map(\.title)

        XCTAssertFalse(actionTitles.contains(UserText.aiChatToolbarCustomizeResponsesMenuTitle))
    }

    func test_toolsMenu_doesNotContainCustomizeResponsesAction_contextualPreSubmit() {
        sut = UnifiedToggleInputCoordinator(
            host: .contextualChat,
            isToggleEnabled: false,
            preferences: mockPreferences,
            toggleModeStorage: mockToggleModeStorage,
            contextualStart: .expandedPreSubmit
        )
        sut.modelStore.models = [makeModel(id: "gpt-5", access: true, supportedTools: [.webSearch])]

        let actionTitles = toolsMenuActions().map(\.title)

        XCTAssertFalse(actionTitles.contains(UserText.aiChatToolbarCustomizeResponsesMenuTitle))
    }

    func test_toolsMenu_doesNotContainCustomizeResponsesAction_contextualPostSubmitBeforeScriptBinds() {
        sut = UnifiedToggleInputCoordinator(
            host: .contextualChat,
            isToggleEnabled: false,
            preferences: mockPreferences,
            toggleModeStorage: mockToggleModeStorage,
            contextualStart: .expandedPreSubmit
        )
        sut.modelStore.models = [makeModel(id: "gpt-5", access: true, supportedTools: [.webSearch])]

        _ = sut.prepareExternalPromptSubmission()

        let actionTitles = toolsMenuActions().map(\.title)

        XCTAssertFalse(actionTitles.contains(UserText.aiChatToolbarCustomizeResponsesMenuTitle))
    }

    func test_toolsMenu_containsCustomizeResponsesAction_contextualPostSubmitAfterScriptBinds() {
        sut = UnifiedToggleInputCoordinator(
            host: .contextualChat,
            isToggleEnabled: false,
            preferences: mockPreferences,
            toggleModeStorage: mockToggleModeStorage,
            contextualStart: .expandedPreSubmit
        )
        sut.modelStore.models = [makeModel(id: "gpt-5", access: true, supportedTools: [.webSearch])]

        _ = sut.prepareExternalPromptSubmission()
        XCTAssertFalse(toolsMenuActions().map(\.title).contains(UserText.aiChatToolbarCustomizeResponsesMenuTitle))
        sut.bindToTab(makeBridgeReadyUserScript(), hasExistingChat: true)

        let actionTitles = toolsMenuActions().map(\.title)

        XCTAssertTrue(actionTitles.contains(UserText.aiChatToolbarCustomizeResponsesMenuTitle))
    }

    // MARK: - Web Search Tools

    func test_toolsButton_visibleOnAITabWhenModelSupportsTools() {
        mockPreferences.selectedModelId = "gpt-5"
        sut.modelStore.models = [makeModel(id: "gpt-5", access: true, supportedTools: [.webSearch])]

        sut.showExpanded()

        XCTAssertFalse(sut.viewController.isToolsButtonHidden)
    }

    func test_toolsButton_hiddenWhenModelDoesNotSupportAnyTool() {
        mockPreferences.selectedModelId = "mistral"
        sut.modelStore.models = [makeModel(id: "mistral", access: true, supportedTools: [])]

        sut.activateFromOmnibar(inputMode: .aiChat)
        sut.updateInputMode(.aiChat, animated: false)

        XCTAssertTrue(sut.viewController.isToolsButtonHidden)
    }

    func test_toolsButton_visibleInOmnibarAIChatWhenModelSupportsWebSearch() {
        mockPreferences.selectedModelId = "gpt-5"
        sut.modelStore.models = [makeModel(id: "gpt-5", access: true, supportedTools: [.webSearch])]

        sut.activateFromOmnibar(inputMode: .aiChat)
        sut.updateInputMode(.aiChat, animated: false)

        XCTAssertFalse(sut.viewController.isToolsButtonHidden)
    }

    func test_toolsButton_staysUnhiddenAcrossSwitchToSearchMode_soItFadesWithTheToolbar() {
        mockPreferences.selectedModelId = "gpt-5"
        sut.modelStore.models = [makeModel(id: "gpt-5", access: true, supportedTools: [.webSearch])]

        sut.showExpanded()
        XCTAssertFalse(sut.viewController.isToolsButtonHidden)

        sut.updateInputMode(.search, animated: true)

        XCTAssertFalse(sut.viewController.isToolsButtonHidden)
    }

    func test_toolsMenu_disablesWebSearchActionWhenModelDoesNotSupportIt() {
        mockPreferences.selectedModelId = "gpt-5"
        sut.modelStore.models = [makeModel(id: "gpt-5", access: true, supportedTools: [.imageGeneration])]

        sut.showExpanded()

        let webSearchAction = toolsMenuActions().first { $0.title == UserText.aiChatToolbarWebSearchToolTitle }

        XCTAssertEqual(webSearchAction?.attributes, .disabled)
    }

    func test_toolsMenu_enablesWebSearchActionWhenModelSupportsIt() {
        mockPreferences.selectedModelId = "gpt-5"
        sut.modelStore.models = [makeModel(id: "gpt-5", access: true, supportedTools: [.webSearch])]

        sut.showExpanded()

        let webSearchAction = toolsMenuActions().first { $0.title == UserText.aiChatToolbarWebSearchToolTitle }

        XCTAssertEqual(webSearchAction?.attributes, [])
    }

    func test_selectTool_setsSelectedTool() {
        mockPreferences.selectedModelId = "gpt-5"
        sut.modelStore.models = [makeModel(id: "gpt-5", access: true, supportedTools: [.webSearch])]
        sut.activateFromOmnibar(inputMode: .aiChat)

        sut.selectTool(.webSearch)

        XCTAssertEqual(sut.selectedTool, .webSearch)
        XCTAssertEqual(sut.viewController.selectedTool, .webSearch)
    }

    func test_toolsController_toggleSelection_togglesOffSelectedWebSearchTool() {
        let toolsController = UTIToolsController()
        mockPreferences.selectedModelId = "gpt-5"
        sut.modelStore.models = [makeModel(id: "gpt-5", access: true, supportedTools: [.webSearch])]
        toolsController.select(.webSearch, for: sut.modelStore)

        toolsController.toggleSelection(for: .webSearch, modelStore: sut.modelStore)

        XCTAssertNil(toolsController.selectedTool)
    }

    func test_handleToolsMenuSelection_selectsWebSearchTool() {
        mockPreferences.selectedModelId = "gpt-5"
        sut.modelStore.models = [makeModel(id: "gpt-5", access: true, supportedTools: [.webSearch])]
        sut.activateFromOmnibar(inputMode: .aiChat)

        sut.handleToolsMenuSelection(.webSearch)

        XCTAssertEqual(sut.selectedTool, .webSearch)
        XCTAssertEqual(sut.viewController.selectedTool, .webSearch)
    }

    func test_handleToolsMenuSelection_togglesOffSelectedWebSearchTool() {
        mockPreferences.selectedModelId = "gpt-5"
        sut.modelStore.models = [makeModel(id: "gpt-5", access: true, supportedTools: [.webSearch])]
        sut.activateFromOmnibar(inputMode: .aiChat)
        sut.handleToolsMenuSelection(.webSearch)

        sut.handleToolsMenuSelection(.webSearch)

        XCTAssertNil(sut.selectedTool)
        XCTAssertNil(sut.viewController.selectedTool)
    }

    func test_handleToolsMenuSelection_replacesPreviousToolSelection() {
        mockPreferences.selectedModelId = "gpt-5"
        sut.modelStore.models = [makeModel(id: "gpt-5", access: true, supportedTools: [.webSearch, .imageGeneration])]
        sut.activateFromOmnibar(inputMode: .aiChat)
        sut.handleToolsMenuSelection(.webSearch)

        sut.handleToolsMenuSelection(.imageGeneration)

        XCTAssertEqual(sut.selectedTool, .imageGeneration)
        XCTAssertEqual(sut.viewController.selectedTool, .imageGeneration)
    }

    func test_updateSelectedModel_clearsSelectedToolWhenNewModelDoesNotSupportIt() {
        mockPreferences.selectedModelId = "gpt-5"
        sut.modelStore.models = [
            makeModel(id: "gpt-5", access: true, supportedTools: [.webSearch]),
            makeModel(id: "claude", access: true)
        ]
        sut.activateFromOmnibar(inputMode: .aiChat)
        sut.selectTool(.webSearch)

        sut.updateSelectedModel("claude")

        XCTAssertNil(sut.selectedTool)
        XCTAssertNil(sut.viewController.selectedTool)
    }

    func test_submitAIChat_noBoundScript_passesSelectedToolToDelegate() {
        mockPreferences.selectedModelId = "gpt-5"
        sut.modelStore.models = [makeModel(id: "gpt-5", access: true, supportedTools: [.webSearch])]
        sut.activateFromOmnibar(inputMode: .aiChat)
        sut.selectTool(.webSearch)

        sut.unifiedToggleInputVC(sut.viewController, didSubmitText: "hello AI", mode: .aiChat, trigger: .sendButton)

        XCTAssertEqual(mockDelegate.submittedTools, [.webSearch])
    }

    func test_showCollapsed_doesNotClearSelectedToolBeforeSubmission() {
        mockPreferences.selectedModelId = "gpt-5"
        sut.modelStore.models = [makeModel(id: "gpt-5", access: true, supportedTools: [.webSearch])]
        sut.showExpanded()
        sut.selectTool(.webSearch)

        sut.showCollapsed()

        XCTAssertEqual(sut.selectedTool, .webSearch)
    }

    func test_submitAIChat_clearsSelectedToolAfterSubmission() {
        mockPreferences.selectedModelId = "gpt-5"
        sut.modelStore.models = [makeModel(id: "gpt-5", access: true, supportedTools: [.webSearch])]
        sut.showExpanded()
        sut.selectTool(.webSearch)

        sut.unifiedToggleInputVC(sut.viewController, didSubmitText: "hello AI", mode: .aiChat, trigger: .sendButton)

        XCTAssertNil(sut.selectedTool)
        XCTAssertNil(sut.viewController.selectedTool)
    }

    // MARK: - Image Generation Tool

    func test_toolsMenu_containsImageGenerationAction() {
        mockPreferences.selectedModelId = "gpt-5"
        sut.modelStore.models = [makeModel(id: "gpt-5", access: true, supportedTools: [.imageGeneration])]

        sut.showExpanded()

        let actionTitles = toolsMenuActions().map(\.title)

        XCTAssertTrue(actionTitles.contains(UserText.aiChatToolbarImageGenerationToolTitle))
    }

    func test_toolsMenu_disablesImageGenerationActionWhenModelDoesNotSupportIt() {
        mockPreferences.selectedModelId = "gpt-5"
        sut.modelStore.models = [makeModel(id: "gpt-5", access: true, supportedTools: [.webSearch])]

        sut.showExpanded()

        let imageGenAction = toolsMenuActions().first { $0.title == UserText.aiChatToolbarImageGenerationToolTitle }

        XCTAssertEqual(imageGenAction?.attributes, .disabled)
    }

    func test_toolsMenu_enablesImageGenerationActionWhenModelSupportsIt() {
        mockPreferences.selectedModelId = "gpt-5"
        sut.modelStore.models = [makeModel(id: "gpt-5", access: true, supportedTools: [.imageGeneration])]

        sut.showExpanded()

        let imageGenAction = toolsMenuActions().first { $0.title == UserText.aiChatToolbarImageGenerationToolTitle }

        XCTAssertEqual(imageGenAction?.attributes, [])
    }

    func test_selectTool_imageGeneration_setsSelectedTool() {
        mockPreferences.selectedModelId = "gpt-5"
        sut.modelStore.models = [makeModel(id: "gpt-5", access: true, supportedTools: [.imageGeneration])]
        sut.activateFromOmnibar(inputMode: .aiChat)

        sut.selectTool(.imageGeneration)

        XCTAssertEqual(sut.selectedTool, .imageGeneration)
        XCTAssertEqual(sut.viewController.selectedTool, .imageGeneration)
    }

    func test_selectTool_imageGeneration_isIgnoredWhenModelDoesNotSupportIt() {
        mockPreferences.selectedModelId = "gpt-5"
        sut.modelStore.models = [makeModel(id: "gpt-5", access: true, supportedTools: [])]
        sut.activateFromOmnibar(inputMode: .aiChat)

        sut.selectTool(.imageGeneration)

        XCTAssertNil(sut.selectedTool)
    }

    func testWhenImageGenerationIsSelectedBeforeModelsLoadThenItIsSelectedOnceTheyArrive() {
        mockPreferences.selectedModelId = "gpt-5"
        sut.activateFromOmnibar(inputMode: .aiChat)

        sut.selectTool(.imageGeneration)
        XCTAssertNil(sut.selectedTool)

        sut.modelStore.models = [makeModel(id: "gpt-5", access: true, supportedTools: [.imageGeneration])]
        sut.modelStore.onModelsUpdated?()

        XCTAssertEqual(sut.selectedTool, .imageGeneration)
        XCTAssertEqual(sut.viewController.selectedTool, .imageGeneration)
    }

    func testWhenANewChatStartsBeforeModelsLoadThenAnEarlierImageGenerationRequestIsDropped() {
        mockPreferences.selectedModelId = "gpt-5"
        sut.activateFromOmnibar(inputMode: .aiChat)
        sut.selectTool(.imageGeneration)

        sut.startNewChat()
        sut.modelStore.models = [makeModel(id: "gpt-5", access: true, supportedTools: [.imageGeneration])]
        sut.modelStore.onModelsUpdated?()

        XCTAssertNil(sut.selectedTool)
    }

    func testWhenAnotherChatOpensBeforeModelsLoadThenAnEarlierImageGenerationRequestIsDropped() {
        mockPreferences.selectedModelId = "gpt-5"
        sut.activateForTab("tab-A")
        sut.activateFromOmnibar(inputMode: .aiChat)
        sut.selectTool(.imageGeneration)

        sut.handleNavigationCommit(tabUID: "tab-A", didChangeChat: true)
        sut.modelStore.models = [makeModel(id: "gpt-5", access: true, supportedTools: [.imageGeneration])]
        sut.modelStore.onModelsUpdated?()

        XCTAssertNil(sut.selectedTool)
    }

    /// Mirrors `handleNewImageGenerationChatStarted` on the host: the FE message must leave
    /// the UTI expanded with the image-generation tool selected so the user lands in an
    /// editing pose ready to type their prompt. `selectTool` sits between `startNewChat`
    /// (which resets tools) and `showExpanded`.
    func test_startNewChat_selectTool_imageGeneration_thenShowExpanded_endsExpandedWithToolSelected() {
        mockPreferences.selectedModelId = "gpt-5"
        sut.modelStore.models = [makeModel(id: "gpt-5", access: true, supportedTools: [.imageGeneration])]

        sut.startNewChat()
        sut.selectTool(.imageGeneration)
        sut.showExpanded(inputMode: .aiChat)

        XCTAssertEqual(sut.displayState, .aiTab(.expanded))
        XCTAssertEqual(sut.selectedTool, .imageGeneration)
        XCTAssertEqual(sut.viewController.selectedTool, .imageGeneration)
    }

    func test_toolsController_toggleSelection_togglesOffSelectedImageGenerationTool() {
        let toolsController = UTIToolsController()
        mockPreferences.selectedModelId = "gpt-5"
        sut.modelStore.models = [makeModel(id: "gpt-5", access: true, supportedTools: [.imageGeneration])]
        toolsController.select(.imageGeneration, for: sut.modelStore)

        toolsController.toggleSelection(for: .imageGeneration, modelStore: sut.modelStore)

        XCTAssertNil(toolsController.selectedTool)
    }

    func test_toolsController_selectingImageGeneration_replacesPreviousWebSearchSelection() {
        let toolsController = UTIToolsController()
        mockPreferences.selectedModelId = "gpt-5"
        sut.modelStore.models = [makeModel(id: "gpt-5", access: true, supportedTools: [.webSearch, .imageGeneration])]
        toolsController.select(.webSearch, for: sut.modelStore)
        XCTAssertEqual(toolsController.selectedTool, .webSearch)

        toolsController.select(.imageGeneration, for: sut.modelStore)

        XCTAssertEqual(toolsController.selectedTool, .imageGeneration)
    }

    func test_updateSelectedModel_clearsImageGenerationSelectionWhenNewModelDoesNotSupportIt() {
        mockPreferences.selectedModelId = "gpt-5"
        sut.modelStore.models = [
            makeModel(id: "gpt-5", access: true, supportedTools: [.imageGeneration]),
            makeModel(id: "claude", access: true, supportedTools: [])
        ]
        sut.activateFromOmnibar(inputMode: .aiChat)
        sut.selectTool(.imageGeneration)

        sut.updateSelectedModel("claude")

        XCTAssertNil(sut.selectedTool)
        XCTAssertNil(sut.viewController.selectedTool)
    }

    func test_submitAIChat_imageGenerationSelected_forwardsToolChoice() {
        mockPreferences.selectedModelId = "gpt-5"
        sut.modelStore.models = [makeModel(id: "gpt-5", access: true, supportedTools: [.imageGeneration])]
        sut.activateFromOmnibar(inputMode: .aiChat)
        sut.selectTool(.imageGeneration)

        sut.unifiedToggleInputVC(sut.viewController, didSubmitText: "draw a cat", mode: .aiChat, trigger: .sendButton)

        XCTAssertEqual(mockDelegate.submittedTools, [.imageGeneration])
    }

    // MARK: - Image Generation: Model & Reasoning Visibility

    func test_selectImageGeneration_hidesModelChip() {
        mockPreferences.selectedModelId = "gpt-5"
        sut.modelStore.models = [makeModel(id: "gpt-5", access: true, supportedTools: [.imageGeneration])]
        sut.activateFromOmnibar(inputMode: .aiChat)

        sut.selectTool(.imageGeneration)

        XCTAssertTrue(sut.viewController.isModelChipHidden)
    }

    func test_selectImageGeneration_hidesReasoningButton() {
        mockPreferences.selectedModelId = "gpt-5"
        sut.modelStore.models = [makeModel(
            id: "gpt-5", access: true, supportedTools: [.imageGeneration],
            supportedReasoningEffort: [.low, .medium, .high]
        )]
        sut.activateFromOmnibar(inputMode: .aiChat)
        XCTAssertFalse(sut.viewController.isReasoningButtonHidden)

        sut.selectTool(.imageGeneration)

        XCTAssertTrue(sut.viewController.isReasoningButtonHidden)
    }

    func test_clearImageGeneration_restoresModelChip() {
        mockPreferences.selectedModelId = "gpt-5"
        sut.modelStore.models = [makeModel(id: "gpt-5", access: true, supportedTools: [.imageGeneration])]
        sut.activateFromOmnibar(inputMode: .aiChat)
        sut.selectTool(.imageGeneration)
        XCTAssertTrue(sut.viewController.isModelChipHidden)

        sut.clearSelectedTool()

        XCTAssertFalse(sut.viewController.isModelChipHidden)
    }

    func test_clearImageGeneration_restoresReasoningButton() {
        mockPreferences.selectedModelId = "gpt-5"
        sut.modelStore.models = [makeModel(
            id: "gpt-5", access: true, supportedTools: [.imageGeneration],
            supportedReasoningEffort: [.low, .medium, .high]
        )]
        sut.activateFromOmnibar(inputMode: .aiChat)
        sut.selectTool(.imageGeneration)
        XCTAssertTrue(sut.viewController.isReasoningButtonHidden)

        sut.clearSelectedTool()

        XCTAssertFalse(sut.viewController.isReasoningButtonHidden)
    }

    func test_selectWebSearch_doesNotHideModelChip() {
        mockPreferences.selectedModelId = "gpt-5"
        sut.modelStore.models = [makeModel(id: "gpt-5", access: true, supportedTools: [.webSearch])]
        sut.activateFromOmnibar(inputMode: .aiChat)

        sut.selectTool(.webSearch)

        XCTAssertFalse(sut.viewController.isModelChipHidden)
    }

    // MARK: - Model Selection: persistedModelId

    func test_persistedModelId_returnsPreferencesValue() {
        mockPreferences.selectedModelId = "gpt-5"
        sut.modelStore.models = [makeModel(id: "gpt-5", access: true)]
        XCTAssertEqual(sut.persistedModelId, "gpt-5")
    }

    func test_persistedModelId_fallsBackToFirstAccessibleModel() {
        mockPreferences.selectedModelId = nil
        sut.modelStore.models = [
            makeModel(id: "premium", access: false),
            makeModel(id: "free", access: true)
        ]
        XCTAssertEqual(sut.persistedModelId, "free")
    }

    func test_persistedModelId_fallsBackToNil() {
        mockPreferences.selectedModelId = nil
        sut.modelStore.models = []
        XCTAssertNil(sut.persistedModelId)
    }

    // MARK: - Model Selection: updateSelectedModel

    func test_updateSelectedModel_persistsToPreferences() {
        sut.updateSelectedModel("gpt-5")
        XCTAssertEqual(mockPreferences.selectedModelId, "gpt-5")
    }

    // MARK: - Model Selection: new-chat vs ongoing-chat picks

    func test_updateSelectedModel_onNewChat_writesPreferredModelToPreferences() {
        sut.modelStore.models = [makeModel(id: "haiku", access: true)]
        XCTAssertFalse(sut.hasSubmittedPrompt)

        sut.updateSelectedModel("haiku")

        XCTAssertEqual(mockPreferences.selectedModelId, "haiku")
    }

    func test_updateSelectedModel_afterPromptSubmitted_doesNotChangePreferredModel() {
        sut.modelStore.models = [
            makeModel(id: "haiku", access: true),
            makeModel(id: "mistral", access: true)
        ]
        sut.updateSelectedModel("haiku")
        XCTAssertEqual(mockPreferences.selectedModelId, "haiku")
        sut.unifiedToggleInputVC(sut.viewController, didSubmitText: "hello", mode: .aiChat, trigger: .sendButton)
        XCTAssertTrue(sut.hasSubmittedPrompt)

        sut.updateSelectedModel("mistral")

        XCTAssertEqual(mockPreferences.selectedModelId, "haiku",
                       "ongoing-chat picks must not retarget the cross-platform new-chat default")
        XCTAssertEqual(sut.modelStore.currentModelId, "mistral",
                       "ongoing-chat pick still updates the live current-tab model")
    }

    func test_updateSelectedModel_onExistingChatBoundTab_doesNotChangePreferredModel() {
        sut.modelStore.models = [
            makeModel(id: "haiku", access: true),
            makeModel(id: "mistral", access: true)
        ]
        sut.updateSelectedModel("haiku")
        let userScript = makeTestUserScript()
        sut.bindToTab(userScript, hasExistingChat: true)
        XCTAssertTrue(sut.hasSubmittedPrompt)

        sut.updateSelectedModel("mistral")

        XCTAssertEqual(mockPreferences.selectedModelId, "haiku")
    }

    func test_updateSelectedModel_fromOnboarding_onNewChat_doesNotChangePreferredModel() {
        sut.modelStore.models = [
            makeModel(id: "haiku", access: true),
            makeModel(id: "mistral", access: true)
        ]
        sut.updateSelectedModel("haiku")
        XCTAssertFalse(sut.hasSubmittedPrompt)

        sut.updateSelectedModel("mistral", origin: .onboarding)

        XCTAssertEqual(mockPreferences.selectedModelId, "haiku",
                       "a chat-only pick must not retarget the new-chat default")
        XCTAssertEqual(sut.modelStore.currentModelId, "mistral",
                       "a chat-only pick still updates the live current-tab model")
    }

    func test_persistedModelId_fallsBackToPreferredModel_onFreshTabActivation() {
        sut.modelStore.models = [
            makeModel(id: "gpt-5", access: true),
            makeModel(id: "haiku", access: true)
        ]
        sut.updateSelectedModel("haiku")
        sut.unifiedToggleInputVC(sut.viewController, didSubmitText: "hello", mode: .aiChat, trigger: .sendButton)

        sut.modelStore.applyPersistedSelection(modelID: nil, reasoningMode: nil)

        XCTAssertEqual(sut.persistedModelId, "haiku",
                       "opening a new tab should return to the user's last new-chat pick")
    }

    func test_handleModelSelection_whenModelHasAccess_persistsToPreferences() {
        sut.modelStore.models = [makeModel(id: "plus-model", access: true, accessTier: ["plus"])]

        sut.handleModelSelection("plus-model")

        XCTAssertEqual(mockPreferences.selectedModelId, "plus-model")
    }

    func test_handleModelSelection_whenAddressBarFreeUserSelectsPlusGatedModel_routesPurchaseFlowWithoutChangingSelection() {
        mockPreferences.selectedModelId = "free-model"
        sut.modelStore.models = [
            makeModel(id: "free-model", access: true, accessTier: ["free"]),
            makeModel(id: "plus-model", access: false, accessTier: ["plus"])
        ]
        let notificationExpectation = expectation(forNotification: .settingsDeepLinkNotification, object: nil) { notification in
            guard let deepLink = notification.object as? SettingsViewModel.SettingsDeepLinkSection,
                  case .subscriptionFlow(let components) = deepLink else {
                return false
            }
            return Self.hasQueryItem(in: components, name: "featurePage", value: "duckai")
                && Self.hasQueryItem(in: components, name: "origin", value: "funnel_addressbar_ios__modelpicker")
        }

        sut.handleModelSelection("plus-model")

        wait(for: [notificationExpectation], timeout: 1.0)
        XCTAssertEqual(mockPreferences.selectedModelId, "free-model")
    }

    func test_handleModelSelection_whenAddressBarPlusUserSelectsProGatedModel_routesUpgradeFlowWithoutChangingSelection() {
        mockPreferences.selectedModelId = "plus-model"
        sut.modelStore.subscriptionState = SubscriptionState(userTier: .plus, hasActiveSubscription: true)
        sut.modelStore.models = [
            makeModel(id: "plus-model", access: true, accessTier: ["plus"]),
            makeModel(id: "pro-model", access: false, accessTier: ["pro"])
        ]
        let notificationExpectation = expectation(forNotification: .settingsDeepLinkNotification, object: nil) { notification in
            guard let deepLink = notification.object as? SettingsViewModel.SettingsDeepLinkSection,
                  case .subscriptionPlanChangeFlow(let components) = deepLink else {
                return false
            }
            return Self.hasQueryItem(in: components, name: "featurePage", value: "duckai")
                && Self.hasQueryItem(in: components, name: "origin", value: "funnel_addressbar_ios__modelpicker")
        }

        sut.handleModelSelection("pro-model")

        wait(for: [notificationExpectation], timeout: 1.0)
        XCTAssertEqual(mockPreferences.selectedModelId, "plus-model")
    }

    func test_handleModelSelection_whenGatedModelBecomesAccessibleAfterSubscriptionRefresh_selectsPendingModel() {
        mockPreferences.selectedModelId = "plus-model"
        sut.modelStore.subscriptionState = SubscriptionState(userTier: .plus, hasActiveSubscription: true)
        sut.modelStore.models = [
            makeModel(id: "plus-model", access: true, accessTier: ["plus"]),
            makeModel(id: "pro-model", access: false, accessTier: ["pro"])
        ]
        let notificationExpectation = expectation(forNotification: .settingsDeepLinkNotification, object: nil) { notification in
            guard let deepLink = notification.object as? SettingsViewModel.SettingsDeepLinkSection,
                  case .subscriptionPlanChangeFlow = deepLink else {
                return false
            }
            return true
        }

        sut.handleModelSelection("pro-model")
        wait(for: [notificationExpectation], timeout: 1.0)
        XCTAssertEqual(mockPreferences.selectedModelId, "plus-model")

        sut.modelStore.subscriptionState = SubscriptionState(userTier: .pro, hasActiveSubscription: true)
        sut.modelStore.models = [
            makeModel(id: "plus-model", access: true, accessTier: ["plus"]),
            makeModel(id: "pro-model", access: true, accessTier: ["pro"])
        ]
        sut.modelStore.onModelsUpdated?()

        XCTAssertEqual(mockPreferences.selectedModelId, "pro-model")
    }

    func test_handleModelSelection_whenAddressBarFreeUserSelectsProGatedModel_routesPurchaseFlowWithoutChangingSelection() {
        mockPreferences.selectedModelId = "free-model"
        sut.modelStore.models = [
            makeModel(id: "free-model", access: true, accessTier: ["free"]),
            makeModel(id: "pro-model", access: false, accessTier: ["pro"])
        ]
        let notificationExpectation = expectation(forNotification: .settingsDeepLinkNotification, object: nil) { notification in
            guard let deepLink = notification.object as? SettingsViewModel.SettingsDeepLinkSection,
                  case .subscriptionFlow(let components) = deepLink else {
                return false
            }
            return Self.hasQueryItem(in: components, name: "featurePage", value: "duckai")
                && Self.hasQueryItem(in: components, name: "origin", value: "funnel_addressbar_ios__modelpicker")
        }

        sut.handleModelSelection("pro-model")

        wait(for: [notificationExpectation], timeout: 1.0)
        XCTAssertEqual(mockPreferences.selectedModelId, "free-model")
    }

    func test_handleModelSelection_whenGatedModelHasNoPublicTier_doesNotChangeSelectionOrRouteToSubscriptionFlow() {
        mockPreferences.selectedModelId = "free-model"
        sut.modelStore.models = [
            makeModel(id: "free-model", access: true, accessTier: ["free"]),
            makeModel(id: "internal-model", access: false, accessTier: ["internal"])
        ]
        let notificationExpectation = expectation(forNotification: .settingsDeepLinkNotification, object: nil)
        notificationExpectation.isInverted = true

        sut.handleModelSelection("internal-model")

        wait(for: [notificationExpectation], timeout: 1.0)
        XCTAssertEqual(mockPreferences.selectedModelId, "free-model")
    }

    func test_handleModelSelection_whenDuckAITabFreeUserSelectsPlusGatedModel_routesPurchaseFlowWithDuckAIOrigin() {
        mockPreferences.selectedModelId = "free-model"
        sut.modelStore.models = [
            makeModel(id: "free-model", access: true, accessTier: ["free"]),
            makeModel(id: "plus-model", access: false, accessTier: ["plus"])
        ]
        sut.showCollapsed()
        let notificationExpectation = expectation(forNotification: .settingsDeepLinkNotification, object: nil) { notification in
            guard let deepLink = notification.object as? SettingsViewModel.SettingsDeepLinkSection,
                  case .subscriptionFlow(let components) = deepLink else {
                return false
            }
            return Self.hasQueryItem(in: components, name: "featurePage", value: "duckai")
                && Self.hasQueryItem(in: components, name: "origin", value: "funnel_duckai_ios__modelpicker")
        }

        sut.handleModelSelection("plus-model")

        wait(for: [notificationExpectation], timeout: 1.0)
        XCTAssertEqual(mockPreferences.selectedModelId, "free-model")
    }

    func test_handleModelSelection_whenDuckAITabPlusUserSelectsProGatedModel_routesUpgradeFlowWithDuckAIOrigin() {
        mockPreferences.selectedModelId = "plus-model"
        sut.modelStore.subscriptionState = SubscriptionState(userTier: .plus, hasActiveSubscription: true)
        sut.modelStore.models = [
            makeModel(id: "plus-model", access: true, accessTier: ["plus"]),
            makeModel(id: "pro-model", access: false, accessTier: ["pro"])
        ]
        sut.showCollapsed()
        let notificationExpectation = expectation(forNotification: .settingsDeepLinkNotification, object: nil) { notification in
            guard let deepLink = notification.object as? SettingsViewModel.SettingsDeepLinkSection,
                  case .subscriptionPlanChangeFlow(let components) = deepLink else {
                return false
            }
            return Self.hasQueryItem(in: components, name: "featurePage", value: "duckai")
                && Self.hasQueryItem(in: components, name: "origin", value: "funnel_duckai_ios__modelpicker")
        }

        sut.handleModelSelection("pro-model")

        wait(for: [notificationExpectation], timeout: 1.0)
        XCTAssertEqual(mockPreferences.selectedModelId, "plus-model")
    }

    // MARK: - Model Selection: supportsImageUpload

    func test_selectedModelSupportsImageUpload_returnsFalse_whenModelsEmpty() {
        sut.modelStore.models = []
        XCTAssertFalse(sut.selectedModelSupportsImageUpload)
    }

    func test_selectedModelSupportsImageUpload_returnsFalse_whenSelectedModelDoesNot() {
        mockPreferences.selectedModelId = "no-images"
        sut.modelStore.models = [makeModel(id: "no-images", access: true, supportsImageUpload: false)]
        XCTAssertFalse(sut.selectedModelSupportsImageUpload)
    }

    func test_selectedModelSupportsImageUpload_returnsTrue_whenSelectedModelDoes() {
        mockPreferences.selectedModelId = "has-images"
        sut.modelStore.models = [makeModel(id: "has-images", access: true, supportsImageUpload: true)]
        XCTAssertTrue(sut.selectedModelSupportsImageUpload)
    }

    // MARK: - Submit passes modelId

    func test_submitAIChat_noBoundScript_passesModelIdToDelegate() {
        mockPreferences.selectedModelId = "gpt-5"
        sut.unifiedToggleInputVC(sut.viewController, didSubmitText: "hello", mode: .aiChat, trigger: .sendButton)
        XCTAssertEqual(mockDelegate.submittedModelId, "gpt-5")
    }

    func test_submitAIChat_noBoundScript_fallsBackToFirstAccessibleModel() {
        mockPreferences.selectedModelId = nil
        sut.modelStore.models = [
            makeModel(id: "premium", access: false),
            makeModel(id: "free", access: true)
        ]
        sut.unifiedToggleInputVC(sut.viewController, didSubmitText: "hello", mode: .aiChat, trigger: .sendButton)
        XCTAssertEqual(mockDelegate.submittedModelId, "free")
    }

    func test_prepareExternalPromptSubmission_passesModelIdForFirstPrompt() {
        mockPreferences.selectedModelId = "gpt-5"

        let submission = sut.prepareExternalPromptSubmission()

        XCTAssertEqual(submission.modelId, "gpt-5")
    }

    func test_prepareExternalPromptSubmission_omitsModelIdAfterFirstPrompt() {
        mockPreferences.selectedModelId = "gpt-5"
        _ = sut.prepareExternalPromptSubmission()

        let submission = sut.prepareExternalPromptSubmission()

        XCTAssertNil(submission.modelId)
    }

    // MARK: - Model Chip Visibility

    func test_modelChip_visibleByDefault() {
        XCTAssertFalse(sut.hasSubmittedPrompt)
        XCTAssertFalse(sut.viewController.isModelChipHidden)
    }

    func test_modelChip_hiddenAfterPromptSubmit() {
        sut.unifiedToggleInputVC(sut.viewController, didSubmitText: "hello", mode: .aiChat, trigger: .sendButton)
        XCTAssertTrue(sut.hasSubmittedPrompt)
        XCTAssertTrue(sut.viewController.isModelChipHidden)
    }

    func test_modelChip_hiddenAfterPreparingExternalPromptSubmission() {
        _ = sut.prepareExternalPromptSubmission()
        XCTAssertTrue(sut.hasSubmittedPrompt)
        XCTAssertTrue(sut.viewController.isModelChipHidden)
    }

    func test_modelChip_visibleAfterNewChat() {
        sut.unifiedToggleInputVC(sut.viewController, didSubmitText: "hello", mode: .aiChat, trigger: .sendButton)
        sut.startNewChat()
        XCTAssertFalse(sut.hasSubmittedPrompt)
        XCTAssertFalse(sut.viewController.isModelChipHidden)
    }

    func test_modelChip_hiddenWhenBindingWithExistingChat() {
        let userScript = makeTestUserScript()
        sut.bindToTab(userScript, hasExistingChat: true)
        XCTAssertTrue(sut.hasSubmittedPrompt)
        XCTAssertTrue(sut.viewController.isModelChipHidden)
    }

    func test_modelChip_visibleWhenBindingWithNewChat() {
        let userScript = makeTestUserScript()
        sut.bindToTab(userScript, hasExistingChat: false)
        XCTAssertFalse(sut.hasSubmittedPrompt)
        XCTAssertFalse(sut.viewController.isModelChipHidden)
    }

    func test_modelChip_visibleAfterUnbind() {
        sut.unifiedToggleInputVC(sut.viewController, didSubmitText: "hello", mode: .aiChat, trigger: .sendButton)
        XCTAssertTrue(sut.viewController.isModelChipHidden)
        sut.unbind()
        XCTAssertFalse(sut.viewController.isModelChipHidden)
    }

    func test_modelChip_visibleAfterNewChatFollowingRestore() {
        let userScript = makeTestUserScript()
        sut.bindToTab(userScript, hasExistingChat: true)
        XCTAssertTrue(sut.viewController.isModelChipHidden)
        sut.startNewChat()
        XCTAssertFalse(sut.viewController.isModelChipHidden)
    }

    func test_contextualChatPreSubmit_modelChipVisible() {
        sut = UnifiedToggleInputCoordinator(
            host: .contextualChat,
            isToggleEnabled: false,
            preferences: mockPreferences,
            toggleModeStorage: mockToggleModeStorage,
            contextualStart: .expandedPreSubmit
        )

        XCTAssertFalse(sut.hasSubmittedPrompt)
        XCTAssertFalse(sut.viewController.isModelChipHidden)
    }

    func test_contextualChatPostSubmit_modelChipHidden() {
        sut = UnifiedToggleInputCoordinator(
            host: .contextualChat,
            isToggleEnabled: false,
            preferences: mockPreferences,
            toggleModeStorage: mockToggleModeStorage,
            contextualStart: .expandedPreSubmit
        )

        _ = sut.prepareExternalPromptSubmission()

        XCTAssertTrue(sut.hasSubmittedPrompt)
        XCTAssertTrue(sut.viewController.isModelChipHidden)
    }

    func test_modelChip_notAffectedBySearchSubmit() {
        sut.unifiedToggleInputVC(sut.viewController, didSubmitText: "query", mode: .search, trigger: .sendButton)
        XCTAssertFalse(sut.hasSubmittedPrompt)
        XCTAssertFalse(sut.viewController.isModelChipHidden)
    }

    func test_modelChip_hiddenWhileImageGenerationSelected_andRestoredAfterDeselect_inNewChat() {
        mockPreferences.selectedModelId = "gpt-5"
        sut.modelStore.models = [makeModel(id: "gpt-5", access: true, supportedTools: [.imageGeneration])]
        sut.activateFromOmnibar(inputMode: .aiChat)
        XCTAssertFalse(sut.viewController.isModelChipHidden)

        sut.selectTool(.imageGeneration)
        XCTAssertTrue(sut.viewController.isModelChipHidden)

        sut.clearSelectedTool()
        XCTAssertFalse(sut.viewController.isModelChipHidden)
    }

    func test_modelChip_remainsHiddenAfterDeselectingImageGeneration_inExistingChat() {
        // Regression: deselecting the image-gen tool used to clobber the chip's hidden state to false,
        // making the chip reappear inside an existing chat (where `hasSubmittedPrompt` should keep it hidden).
        mockPreferences.selectedModelId = "gpt-5"
        sut.modelStore.models = [makeModel(id: "gpt-5", access: true, supportedTools: [.imageGeneration])]
        let userScript = makeTestUserScript()
        sut.bindToTab(userScript, hasExistingChat: true)
        XCTAssertTrue(sut.hasSubmittedPrompt)
        XCTAssertTrue(sut.viewController.isModelChipHidden)

        sut.selectTool(.imageGeneration)
        XCTAssertTrue(sut.viewController.isModelChipHidden)

        sut.clearSelectedTool()
        XCTAssertTrue(sut.hasSubmittedPrompt)
        XCTAssertTrue(sut.viewController.isModelChipHidden)
    }

    // MARK: - Stale Model Selection

    func test_persistedModelId_clearedWhenModelRemoved() {
        mockPreferences.selectedModelId = "removed-model"
        mockPreferences.selectedModelShortName = "Removed"
        sut.modelStore.models = [makeModel(id: "gpt-5", access: true), makeModel(id: "claude", access: true)]

        XCTAssertEqual(sut.persistedModelId, "gpt-5")
    }

    func test_persistedModelId_clearedWhenAccessLost() {
        mockPreferences.selectedModelId = "premium"
        sut.modelStore.models = [makeModel(id: "premium", access: false), makeModel(id: "free", access: true)]

        XCTAssertEqual(sut.persistedModelId, "free")
    }

    func test_persistedModelId_noAccessibleModels_returnsNil() {
        mockPreferences.selectedModelId = "locked"
        sut.modelStore.models = [makeModel(id: "locked", access: false)]

        XCTAssertNil(sut.persistedModelId)
    }

    // MARK: - Chip Label Persistence

    func test_updateSelectedModel_persistsShortName() {
        sut.modelStore.models = [AIChatModel(id: "gpt-5", name: "GPT-5", shortName: "G5", provider: .openAI, supportsImageUpload: false, entityHasAccess: true)]
        sut.updateSelectedModel("gpt-5")

        XCTAssertEqual(mockPreferences.selectedModelShortName, "G5")
    }

    func test_resolveModels_emptyAccessTier_fallsBackToEntityHasAccess() {
        let remote = AIChatRemoteModel(
            id: "gpt-4o-mini",
            name: "GPT-4o mini",
            provider: "openai",
            entityHasAccess: true,
            supportsImageUpload: false,
            supportedTools: [],
            accessTier: []
        )
        let models = UTIModelStore.resolveModels(from: [remote], userTier: .free)

        XCTAssertTrue(models[0].entityHasAccess)
    }

    func test_resolveModels_nonEmptyAccessTier_usesLocalResolution() {
        let remote = AIChatRemoteModel(
            id: "gpt-5",
            name: "GPT-5",
            provider: "openai",
            entityHasAccess: true,
            supportsImageUpload: false,
            supportedTools: [],
            accessTier: ["plus", "pro"]
        )
        let models = UTIModelStore.resolveModels(from: [remote], userTier: .free)

        XCTAssertFalse(models[0].entityHasAccess)
    }

    func test_resolveModels_mapsSupportedTools() {
        let remote = AIChatRemoteModel(
            id: "gpt-5",
            name: "GPT-5",
            provider: "openai",
            entityHasAccess: true,
            supportsImageUpload: false,
            supportedTools: ["WebSearch"],
            accessTier: []
        )
        let models = UTIModelStore.resolveModels(from: [remote], userTier: .free)

        XCTAssertEqual(models[0].supportedTools, [.webSearch])
    }

    func test_chipLabel_shownFromCacheBeforeFetch() {
        mockPreferences.selectedModelShortName = "Cached Model"
        let coordinator = UnifiedToggleInputCoordinator(host: .omnibar, isToggleEnabled: true, preferences: mockPreferences)

        XCTAssertEqual(coordinator.viewController.modelName, "Cached Model")
        XCTAssertNil(coordinator.viewController.modelPickerMenu)
    }

    // MARK: - Model ID Suppression on Follow-up Prompts

    func test_submitAIChat_firstPrompt_sendsModelId() {
        mockPreferences.selectedModelId = "gpt-5"
        sut.unifiedToggleInputVC(sut.viewController, didSubmitText: "first", mode: .aiChat, trigger: .sendButton)
        XCTAssertEqual(mockDelegate.submittedModelId, "gpt-5")
    }

    func test_submitAIChat_secondPrompt_sendsNilModelId() {
        mockPreferences.selectedModelId = "gpt-5"
        sut.unifiedToggleInputVC(sut.viewController, didSubmitText: "first", mode: .aiChat, trigger: .sendButton)
        mockDelegate.submittedModelId = nil
        sut.showExpanded()
        sut.unifiedToggleInputVC(sut.viewController, didSubmitText: "follow-up", mode: .aiChat, trigger: .sendButton)
        XCTAssertNil(mockDelegate.submittedModelId)
    }

    func test_submitAIChat_afterNewChat_sendsModelIdAgain() {
        mockPreferences.selectedModelId = "gpt-5"
        sut.unifiedToggleInputVC(sut.viewController, didSubmitText: "first", mode: .aiChat, trigger: .sendButton)
        sut.startNewChat()
        sut.showExpanded()
        sut.unifiedToggleInputVC(sut.viewController, didSubmitText: "new chat prompt", mode: .aiChat, trigger: .sendButton)
        XCTAssertEqual(mockDelegate.submittedModelId, "gpt-5")
    }

    func test_submitAIChat_emptyPersistedModelId_sendsNilModelId() {
        mockPreferences.selectedModelId = nil
        sut.unifiedToggleInputVC(sut.viewController, didSubmitText: "hello", mode: .aiChat, trigger: .sendButton)
        XCTAssertNil(mockDelegate.submittedModelId)
    }

    func testInitialPromptPreparationIgnoresRepeatedSendAndReturn() {
        configureInitialPromptTabAttachment()

        sut.unifiedToggleInputVC(sut.viewController, didSubmitText: "first", mode: .aiChat, trigger: .sendButton)
        XCTAssertTrue(sut.viewController.isPreparingInitialPrompt)
        XCTAssertTrue(sut.viewController.isInputFrozenForInitialPromptPreparation)

        sut.unifiedToggleInputVC(sut.viewController, didSubmitText: "first", mode: .aiChat, trigger: .sendButton)
        sut.unifiedToggleInputVC(sut.viewController, didSubmitText: "first", mode: .aiChat, trigger: .textEntry)

        XCTAssertEqual(mockDelegate.initialPromptPreparationCount, 1)
        XCTAssertNil(mockDelegate.submittedPrompt)
        XCTAssertEqual(mockSubmissionMetrics.processedSubmissions.map(\.text), ["first"])
    }

    func testCancelledInitialPromptPreparationKeepsDraftAndAllowsRetry() {
        configureInitialPromptTabAttachment()
        sut.unifiedToggleInputVC(sut.viewController, didSubmitText: "first", mode: .aiChat, trigger: .sendButton)

        mockDelegate.completeInitialPromptPreparation(false)

        XCTAssertFalse(sut.viewController.isPreparingInitialPrompt)
        XCTAssertFalse(sut.viewController.isInputFrozenForInitialPromptPreparation)
        XCTAssertEqual(sut.currentText, "first")
        XCTAssertEqual(sut.viewController.currentAttachments.count, 1)

        sut.unifiedToggleInputVC(sut.viewController, didSubmitText: "first", mode: .aiChat, trigger: .sendButton)
        XCTAssertEqual(mockDelegate.initialPromptPreparationCount, 2)
        XCTAssertTrue(sut.viewController.isPreparingInitialPrompt)
        XCTAssertTrue(sut.viewController.isInputFrozenForInitialPromptPreparation)
    }

    func testCompletedInitialPromptPreparationClearsDraft() {
        configureInitialPromptTabAttachment()
        sut.unifiedToggleInputVC(sut.viewController, didSubmitText: "first", mode: .aiChat, trigger: .sendButton)

        mockDelegate.completeInitialPromptPreparation(true)

        XCTAssertFalse(sut.viewController.isPreparingInitialPrompt)
        XCTAssertFalse(sut.viewController.isInputFrozenForInitialPromptPreparation)
        XCTAssertEqual(sut.currentText, "")
        XCTAssertTrue(sut.viewController.currentAttachments.isEmpty)
    }

    func testInitialPromptPreparationFollowsSourceTabAndClearsDraftAfterSuccess() {
        configureInitialPromptTabAttachment()
        sut.unifiedToggleInputVC(sut.viewController, didSubmitText: "first", mode: .aiChat, trigger: .sendButton)
        XCTAssertTrue(sut.viewController.isInputFrozenForInitialPromptPreparation)

        sut.activateForTab("other")
        sut.updateInputMode(.aiChat, animated: false)
        XCTAssertFalse(sut.viewController.isPreparingInitialPrompt)
        XCTAssertFalse(sut.viewController.isInputFrozenForInitialPromptPreparation)
        sut.setText("from other tab")
        sut.unifiedToggleInputVC(sut.viewController, didSubmitText: "from other tab", mode: .aiChat, trigger: .sendButton)
        XCTAssertEqual(mockDelegate.submittedPrompt, "from other tab")

        sut.activateForTab("source")
        XCTAssertTrue(sut.viewController.isPreparingInitialPrompt)
        XCTAssertTrue(sut.viewController.isInputFrozenForInitialPromptPreparation)
        XCTAssertEqual(sut.currentText, "first")

        sut.activateForTab("other")
        sut.setText("other draft")
        mockDelegate.completeInitialPromptPreparation(true)

        XCTAssertFalse(sut.viewController.isPreparingInitialPrompt)
        XCTAssertFalse(sut.viewController.isInputFrozenForInitialPromptPreparation)
        XCTAssertEqual(sut.currentText, "other draft")
        sut.activateForTab("source")
        XCTAssertFalse(sut.viewController.isPreparingInitialPrompt)
        XCTAssertFalse(sut.viewController.isInputFrozenForInitialPromptPreparation)
        XCTAssertEqual(sut.currentText, "")
        XCTAssertTrue(sut.viewController.currentAttachments.isEmpty)
    }

    func testSwitchingBackToWaitingSourceDoesNotPrepareItsTabsAgain() {
        var acquisitionCount = 0
        configureInitialPromptTabAttachment { acquisitionCount += 1 }
        XCTAssertEqual(acquisitionCount, 1)
        sut.unifiedToggleInputVC(sut.viewController, didSubmitText: "first", mode: .aiChat, trigger: .sendButton)

        sut.activateForTab("other")
        sut.activateForTab("source")

        XCTAssertTrue(sut.viewController.isPreparingInitialPrompt)
        XCTAssertTrue(sut.viewController.isInputFrozenForInitialPromptPreparation)
        XCTAssertEqual(acquisitionCount, 1)
    }

    func testUnavailableTabAttachmentFeatureKeepsOrdinarySubmission() {
        let feature = MentionAttachmentFeature()
        feature.state = .unavailable
        sut.activateForTab("source")
        sut.configureTabAttachments(source: nil, feature: feature)
        sut.updateInputMode(.aiChat, animated: false)
        sut.setText("ordinary prompt")

        sut.unifiedToggleInputVC(sut.viewController, didSubmitText: "ordinary prompt", mode: .aiChat, trigger: .sendButton)

        XCTAssertEqual(mockDelegate.submittedPrompt, "ordinary prompt")
        XCTAssertEqual(mockDelegate.initialPromptPreparationCount, 0)
        XCTAssertFalse(sut.viewController.isPreparingInitialPrompt)
        XCTAssertFalse(sut.viewController.isInputFrozenForInitialPromptPreparation)
    }

    private func configureInitialPromptTabAttachment(onAcquire: (() -> Void)? = nil) {
        let url = URL(string: "https://example.com/page")!
        let tab = Tab(uid: "attached", link: Link(title: "Page", url: url), fireTab: false)
        var source = MultiTabAttachmentSource(currentTabID: "source", mode: .normal, tabsProvider: { [tab] })
        source.acquirePage = { _ in
            onAcquire?()
            return nil
        }
        sut.activateForTab("source")
        sut.configureTabAttachments(source: source, feature: MentionAttachmentFeature())
        sut.updateInputMode(.aiChat, animated: false)
        let attachment = UnifiedToggleInputTabAttachment(tabId: tab.uid, title: "Page", url: url, source: .recentTabs)
        sut.viewController.addAttachment(.tab(attachment))
        sut.setText("first")
    }

    // MARK: - Attachments Change Publisher

    func test_addImageAttachment_publishesAttachmentsChange() {
        configureImageAttachments()
        let exp = expectation(description: "attachmentsChange fires")
        sut.attachmentsChangePublisher
            .sink { exp.fulfill() }
            .store(in: &cancellables)

        let image = UIGraphicsImageRenderer(size: CGSize(width: 10, height: 10)).image { ctx in
            UIColor.red.setFill()
            ctx.fill(CGRect(origin: .zero, size: CGSize(width: 10, height: 10)))
        }
        sut.addImageAttachment(image: image, fileName: "test.png")
        waitForExpectations(timeout: 1)
    }

    func test_clearAttachments_publishesAttachmentsChange() {
        configureImageAttachments()
        let image = UIGraphicsImageRenderer(size: CGSize(width: 10, height: 10)).image { ctx in
            UIColor.red.setFill()
            ctx.fill(CGRect(origin: .zero, size: CGSize(width: 10, height: 10)))
        }
        sut.addImageAttachment(image: image, fileName: "test.png")

        let exp = expectation(description: "attachmentsChange fires on clear")
        var fired = false
        sut.attachmentsChangePublisher
            .sink { if !fired { fired = true; exp.fulfill() } }
            .store(in: &cancellables)

        sut.clearAttachments()
        waitForExpectations(timeout: 1)
    }

    // MARK: - Handler hasSubmittedPrompt Sync

    func test_handlerHasSubmittedPrompt_syncedAfterPromptSubmit() {
        sut.unifiedToggleInputVC(sut.viewController, didSubmitText: "hello", mode: .aiChat, trigger: .sendButton)
        XCTAssertTrue(sut.viewController.handler.hasSubmittedPrompt)
    }

    func test_handlerHasSubmittedPrompt_syncedAfterStartNewChat() {
        sut.unifiedToggleInputVC(sut.viewController, didSubmitText: "hello", mode: .aiChat, trigger: .sendButton)
        sut.startNewChat()
        XCTAssertFalse(sut.viewController.handler.hasSubmittedPrompt)
    }

    func test_handlerHasSubmittedPrompt_syncedAfterBindWithExistingChat() {
        let userScript = makeTestUserScript()
        sut.bindToTab(userScript, hasExistingChat: true)
        XCTAssertTrue(sut.viewController.handler.hasSubmittedPrompt)
    }

    func test_handlerHasSubmittedPrompt_syncedAfterUnbind() {
        sut.unifiedToggleInputVC(sut.viewController, didSubmitText: "hello", mode: .aiChat, trigger: .sendButton)
        sut.unbind()
        XCTAssertFalse(sut.viewController.handler.hasSubmittedPrompt)
    }

    // MARK: - startNewChat Text Clearing

    func test_startNewChat_clearsText() {
        sut.showExpanded()
        sut.viewController.text = "draft message"
        sut.startNewChat()
        XCTAssertEqual(sut.viewController.text, "")
    }

    func test_startNewChat_resetsTextState() {
        sut.showExpanded()
        sut.viewController.text = "draft message"
        sut.startNewChat()
        XCTAssertEqual(sut.textState, .empty)
    }

    func test_startNewChat_resetsVoiceSessionActive() {
        sut.showExpanded()
        sut.isVoiceSessionActive = true
        sut.startNewChat()
        XCTAssertFalse(sut.isVoiceSessionActive)
    }

    // MARK: - Toggle State Persistence

    func test_submitSearch_commitsInputModeToStorage() {
        sut.activateFromOmnibar(inputMode: .search)
        sut.unifiedToggleInputVC(sut.viewController, didSubmitText: "query", mode: .search, trigger: .sendButton)
        XCTAssertEqual(mockToggleModeStorage.restore(), .search)
    }

    func test_submitAIChat_commitsInputModeToStorage() {
        sut.activateFromOmnibar(inputMode: .aiChat)
        sut.unifiedToggleInputVC(sut.viewController, didSubmitText: "prompt", mode: .aiChat, trigger: .sendButton)
        XCTAssertEqual(mockToggleModeStorage.restore(), .aiChat)
    }

    func test_submitSearch_notifiesDelegateOfCommit() {
        sut.activateFromOmnibar(inputMode: .search)
        sut.unifiedToggleInputVC(sut.viewController, didSubmitText: "query", mode: .search, trigger: .sendButton)
        XCTAssertEqual(mockDelegate.committedMode, .search)
    }

    func test_submitAIChat_notifiesDelegateOfCommit() {
        sut.activateFromOmnibar(inputMode: .aiChat)
        sut.unifiedToggleInputVC(sut.viewController, didSubmitText: "prompt", mode: .aiChat, trigger: .sendButton)
        XCTAssertEqual(mockDelegate.committedMode, .aiChat)
    }

    func test_activateFromOmnibar_setsCommittedInputMode() {
        sut.activateFromOmnibar(inputMode: .aiChat)
        XCTAssertEqual(sut.committedInputMode, .aiChat)
    }

    func test_toggleWithoutSubmit_doesNotCommit() {
        sut.activateFromOmnibar(inputMode: .search)
        sut.updateInputMode(.aiChat, animated: false)
        XCTAssertNil(mockToggleModeStorage.restore(), "Toggling without submitting should not persist")
        XCTAssertEqual(sut.committedInputMode, .search, "Committed mode should not change on toggle")
    }

    func test_deactivateToOmnibar_revertsToCommittedMode() {
        sut.activateFromOmnibar(inputMode: .search)
        sut.updateInputMode(.aiChat, animated: false)
        sut.deactivateToOmnibar()
        XCTAssertEqual(sut.inputMode, .search)
    }

    func test_externalSubmission_commitsCurrentMode() {
        sut.activateFromOmnibar(inputMode: .aiChat)
        mockDelegate.committedMode = nil
        sut.handleExternalSubmission(.prompt)
        XCTAssertEqual(mockToggleModeStorage.restore(), .aiChat)
        XCTAssertEqual(mockDelegate.committedMode, .aiChat)
    }

    func test_inlineVoiceSearchTap_inSearchMode_requestsVoiceSearch() {
        sut.updateVoiceSearchAvailability(true)
        sut.activateFromOmnibar(inputMode: .search)

        sut.viewController.handler.microphoneButtonTapped()

        XCTAssertEqual(mockDelegate.didRequestVoiceSearchCount, 1)
        XCTAssertEqual(mockDelegate.didRequestAIVoiceChatCount, 0)
    }

    func test_collapsedAIVoiceChatButtonTap_requestsAIVoiceChat() {
        sut.showCollapsed()

        sut.viewController.handler.microphoneButtonTapped()

        XCTAssertEqual(mockDelegate.didRequestAIVoiceChatCount, 1)
        XCTAssertEqual(mockDelegate.didRequestVoiceSearchCount, 0)
    }

    func test_initialCollapsedAIVoiceChatButton_usesPlainWaveformStyle() {
        sut.showCollapsed()

        let voiceButton = findButton(accessibilityIdentifier: "Browser.OmniBar.Button.VoiceSearch", in: sut.viewController.view)

        XCTAssertEqual(voiceButton?.backgroundColor, .clear)
        XCTAssertEqual(voiceButton?.layer.cornerRadius, 0)
    }

    func test_expandedAIChatInlineVoiceSearchTap_requestsVoiceSearch() {
        sut.updateVoiceSearchAvailability(true)
        sut.showExpanded(inputMode: .aiChat)

        sut.viewController.handler.microphoneButtonTapped()

        XCTAssertEqual(mockDelegate.didRequestVoiceSearchCount, 1)
        XCTAssertEqual(mockDelegate.didRequestAIVoiceChatCount, 0)
    }

    func test_expandedAIChatInlineVoiceSearchTap_whenVoiceSearchDisabled_ignoresStaleTap() {
        sut.updateVoiceSearchAvailability(false)
        sut.showExpanded(inputMode: .aiChat)

        sut.viewController.handler.microphoneButtonTapped()

        XCTAssertEqual(mockDelegate.didRequestVoiceSearchCount, 0)
        XCTAssertEqual(mockDelegate.didRequestAIVoiceChatCount, 0)
    }

    func test_aiVoiceChatTap_requestsAIVoiceChat() {
        sut.viewController.handler.aiVoiceChatButtonTapped()
        XCTAssertEqual(mockDelegate.didRequestAIVoiceChatCount, 1)
        XCTAssertEqual(mockDelegate.didRequestVoiceSearchCount, 0)
    }

    // MARK: - Toolbar Voice Chat State Sync

    func test_showCollapsed_setsToolbarVoiceChatActive() {
        sut.showCollapsed()
        XCTAssertEqual(sut.viewController.toolbarVoiceButton, .available)
    }

    func test_submittingPrompt_clearsToolbarVoiceChatActive() {
        sut.showExpanded(inputMode: .aiChat)

        sut.unifiedToggleInputVC(sut.viewController, didSubmitText: "hello", mode: .aiChat, trigger: .sendButton)

        XCTAssertEqual(sut.viewController.toolbarVoiceButton, .hidden)
    }

    func test_startNewChat_restoresToolbarVoiceChatActive() {
        sut.showExpanded(inputMode: .aiChat)
        sut.unifiedToggleInputVC(sut.viewController, didSubmitText: "hello", mode: .aiChat, trigger: .sendButton)

        sut.startNewChat()

        XCTAssertEqual(sut.viewController.toolbarVoiceButton, .available)
    }

    func test_showExpanded_inSearchMode_clearsToolbarVoiceChatActive() {
        sut.showExpanded(inputMode: .search)
        XCTAssertEqual(sut.viewController.toolbarVoiceButton, .hidden)
    }

    func test_deactivateToOmnibar_refreshesToolbarVoiceChatFlag() {
        sut.activateFromOmnibar(inputMode: .aiChat)
        XCTAssertEqual(sut.viewController.toolbarVoiceButton, .available)

        sut.updateInputMode(.search, animated: false)
        XCTAssertEqual(sut.viewController.toolbarVoiceButton, .hidden)

        sut.deactivateToOmnibar()
        XCTAssertEqual(sut.viewController.toolbarVoiceButton, .available)
    }

    // MARK: - AI Chat Shortcut

    func test_updateAIChatShortcutAvailability_propagatesToHandler() {
        sut.updateAIChatShortcutAvailability(true)
        XCTAssertTrue(sut.viewController.handler.isAIChatShortcutAvailable)

        sut.updateAIChatShortcutAvailability(false)
        XCTAssertFalse(sut.viewController.handler.isAIChatShortcutAvailable)
    }

    func test_unifiedToggleInputVCDidTapAIChatShortcut_invokesDelegate() {
        XCTAssertEqual(mockDelegate.didRequestAIChatCount, 0)

        sut.unifiedToggleInputVCDidTapAIChatShortcut(sut.viewController)

        XCTAssertEqual(mockDelegate.didRequestAIChatCount, 1)
        XCTAssertEqual(mockDelegate.didRequestAIChatPrefilledText, "")
    }

    func test_unifiedToggleInputVCDidTapAIChatShortcut_forwardsCurrentText() {
        sut.unifiedToggleInputVC(sut.viewController, didChangeText: "hello")

        sut.unifiedToggleInputVCDidTapAIChatShortcut(sut.viewController)

        XCTAssertEqual(mockDelegate.didRequestAIChatPrefilledText, "hello")
    }

    func test_unifiedToggleInputVCDidTapAIChatShortcut_afterReplacingPrefilledOmnibarTextForwardsTypedText() {
        sut.activateFromOmnibar(prefilledText: "https://privacy-test-pages.site", inputMode: .search)
        sut.onAnimatedDismissToOmnibar = { completion in completion?() }
        sut.unifiedToggleInputVC(sut.viewController, didChangeText: "What is a duck?")

        sut.unifiedToggleInputVCDidTapAIChatShortcut(sut.viewController)

        XCTAssertEqual(mockDelegate.didRequestAIChatPrefilledText, "What is a duck?")
    }

    func test_unifiedToggleInputVCDidTapAIChatShortcut_withUntouchedPrefilledURL_forwardsEmpty() {
        // Untouched prefill (the page URL shown for convenience) must NOT be sent as a prompt.
        let url = "https://privacy-test-pages.site"
        sut.activateFromOmnibar(prefilledText: url, inputMode: .search)
        sut.onAnimatedDismissToOmnibar = { completion in completion?() }
        // Reproduce the on-device async flip of textState to .userTyped; currentText stays the URL.
        sut.unifiedToggleInputVC(sut.viewController, didChangeText: url)
        XCTAssertEqual(sut.textState, .userTyped)

        sut.unifiedToggleInputVCDidTapAIChatShortcut(sut.viewController)

        XCTAssertEqual(mockDelegate.didRequestAIChatPrefilledText, "")
    }

    func test_unifiedToggleInputVCDidTapAIChatShortcut_afterEditingPrefilledURLToDifferentURL_forwardsEditedURL() {
        // A user-edited URL is submitted as the prompt, not treated as an untouched prefill.
        sut.activateFromOmnibar(prefilledText: "https://privacy-test-pages.site", inputMode: .search)
        sut.onAnimatedDismissToOmnibar = { completion in completion?() }
        sut.unifiedToggleInputVC(sut.viewController, didChangeText: "https://example.com")

        sut.unifiedToggleInputVCDidTapAIChatShortcut(sut.viewController)

        XCTAssertEqual(mockDelegate.didRequestAIChatPrefilledText, "https://example.com")
    }

    // MARK: - Create Image model switch (updatedCreateImage)

    func test_updatedCreateImage_whenSelectedModelDoesNotSupportAttachments_showsDisabledAttachmentButtonWithoutMenu() {
        let coordinator = makeCreateImageCoordinator()
        seedModels(coordinator, selecting: "mistral")

        XCTAssertFalse(coordinator.viewController.isImageButtonHidden)
        XCTAssertFalse(coordinator.viewController.isImageButtonEnabled)
        XCTAssertNil(coordinator.viewController.attachmentMenu)
    }

    func test_updatedCreateImageDisabled_whenSelectedModelDoesNotSupportAttachments_hidesAttachmentButton() {
        let coordinator = makeCreateImageCoordinator(isEnabled: false)
        seedModels(coordinator, selecting: "mistral")

        XCTAssertTrue(coordinator.viewController.isImageButtonHidden)
    }

    func test_selectingCreateImage_onAModelWithoutImageSupport_switchesToTheFallbackModel() {
        let coordinator = makeCreateImageCoordinator()
        seedModels(coordinator, selecting: "mistral")

        coordinator.handleToolsMenuSelection(.imageGeneration)

        XCTAssertEqual(coordinator.modelStore.persistedModelId, "image-capable")
        XCTAssertEqual(coordinator.selectedTool, .imageGeneration)
    }

    func test_selectingCreateImage_landsOnExactlyTheModelTheResolverProposed() {
        let coordinator = makeCreateImageCoordinator()
        seedModels(coordinator, selecting: "mistral")
        let proposed = coordinator.modelStore.imageGenerationFallbackModel?.id
        XCTAssertNotNil(proposed)

        coordinator.handleToolsMenuSelection(.imageGeneration)

        XCTAssertEqual(coordinator.modelStore.persistedModelId, proposed)
    }

    func test_selectingCreateImage_prefersTheEndorsedImageCapableModel() {
        let coordinator = makeCreateImageCoordinator()
        coordinator.modelStore.models = [
            makeModel(id: "mistral", access: true),
            makeModel(id: "unlabelled-image-model", access: true, supportedTools: [.imageGeneration]),
            makeModel(id: "endorsed-image-model", access: true, supportedTools: [.imageGeneration], label: .everydayUse)
        ]
        coordinator.modelStore.updateSelectedModel("mistral", isNewChatContext: true)

        coordinator.handleToolsMenuSelection(.imageGeneration)

        XCTAssertEqual(coordinator.modelStore.persistedModelId, "endorsed-image-model")
        XCTAssertEqual(coordinator.selectedTool, .imageGeneration)
    }

    func test_selectingCreateImage_onAModelThatAlreadySupportsImages_leavesTheModelAlone() {
        let coordinator = makeCreateImageCoordinator()
        seedModels(coordinator, selecting: "image-capable")

        coordinator.handleToolsMenuSelection(.imageGeneration)

        XCTAssertEqual(coordinator.modelStore.persistedModelId, "image-capable")
        XCTAssertEqual(coordinator.selectedTool, .imageGeneration)
    }

    /// An ongoing chat stays on the model it started with, so Create Image is simply unavailable —
    /// the same no-op as before the flag.
    func test_selectingCreateImage_duringAnOngoingChat_neitherSwitchesNorSelects() {
        let coordinator = makeCreateImageCoordinator()
        seedModels(coordinator, selecting: "mistral")
        _ = coordinator.prepareExternalPromptSubmission()
        XCTAssertTrue(coordinator.hasSubmittedPrompt)

        coordinator.handleToolsMenuSelection(.imageGeneration)

        XCTAssertEqual(coordinator.modelStore.persistedModelId, "mistral")
        XCTAssertNil(coordinator.selectedTool)
    }

    func test_selectingCreateImage_withoutTheFallbackModelOnTheList_neitherSwitchesNorSelects() {
        let coordinator = makeCreateImageCoordinator()
        coordinator.modelStore.models = [makeModel(id: "mistral", access: true)]
        coordinator.modelStore.updateSelectedModel("mistral", isNewChatContext: true)

        coordinator.handleToolsMenuSelection(.imageGeneration)

        XCTAssertEqual(coordinator.modelStore.persistedModelId, "mistral")
        XCTAssertNil(coordinator.selectedTool)
    }

    /// Switching to a model the user has no access to would land them on a third model, while the
    /// footer card named this one.
    func test_selectingCreateImage_withAnInaccessibleFallbackModel_doesNotSwitch() {
        let coordinator = makeCreateImageCoordinator()
        coordinator.modelStore.models = [
            makeModel(id: "mistral", access: true),
            makeModel(id: "image-capable", access: false, supportedTools: [.imageGeneration])
        ]
        coordinator.modelStore.updateSelectedModel("mistral", isNewChatContext: true)

        coordinator.handleToolsMenuSelection(.imageGeneration)

        XCTAssertEqual(coordinator.modelStore.persistedModelId, "mistral")
        XCTAssertNil(coordinator.selectedTool)
    }

    func test_selectingCreateImage_withTheFlagOff_keepsTheOldSilentNoOp() {
        let coordinator = makeCreateImageCoordinator(isEnabled: false)
        seedModels(coordinator, selecting: "mistral")

        coordinator.handleToolsMenuSelection(.imageGeneration)

        XCTAssertEqual(coordinator.modelStore.persistedModelId, "mistral")
        XCTAssertNil(coordinator.selectedTool)
    }

    /// The second tap deselects. Switching the model there would be the exact opposite of what the
    /// user asked for.
    func test_deselectingCreateImage_doesNotSwitchTheModel() {
        let coordinator = makeCreateImageCoordinator()
        seedModels(coordinator, selecting: "mistral")
        coordinator.handleToolsMenuSelection(.imageGeneration)
        XCTAssertEqual(coordinator.modelStore.persistedModelId, "image-capable")

        coordinator.handleToolsMenuSelection(.imageGeneration)

        XCTAssertNil(coordinator.selectedTool)
        XCTAssertEqual(coordinator.modelStore.persistedModelId, "image-capable")
    }

    func testPreparingImageEditKeepsImageAndWaitsForTextBeforeSending() throws {
        let coordinator = makeContextualImageEditCoordinator()
        let imageID = try XCTUnwrap(coordinator.singleImageAttachmentID)

        coordinator.prepareImageEdit(attachmentID: imageID)

        XCTAssertEqual(coordinator.selectedTool, .imageGeneration)
        XCTAssertEqual(coordinator.viewController.placeholderState.imageMode, .edit)
        XCTAssertEqual(coordinator.singleImageAttachmentID, imageID)
        XCTAssertTrue(coordinator.currentText.isEmpty)
        XCTAssertNil(mockDelegate.submittedPrompt)

        coordinator.unifiedToggleInputVC(coordinator.viewController, didSubmitText: "Make it blue", mode: .aiChat, trigger: .sendButton)

        XCTAssertEqual(mockDelegate.submittedPrompt, "Make it blue")
        XCTAssertEqual(mockDelegate.submittedTools, [.imageGeneration])
        XCTAssertEqual(mockDelegate.submittedModelId, "edit-capable")
        XCTAssertEqual(mockDelegate.submittedAttachments?.images?.count, 1)
        XCTAssertEqual(coordinator.viewController.placeholderState.imageMode, .none)
    }

    func testSubmittingImageDescriptionDuringImageEditSendsTheImageWithoutTools() throws {
        let coordinator = makeContextualImageEditCoordinator()
        let imageID = try XCTUnwrap(coordinator.singleImageAttachmentID)
        guard case .image(let attachment)? = coordinator.viewController.currentAttachments.first else {
            return XCTFail("Expected an attached image")
        }
        let imageData = try XCTUnwrap(attachment.image.jpegData(compressionQuality: 0.85))
        let prompt = UserText.aiChatSuggestionDescribeImagePrompt

        coordinator.prepareImageEdit(attachmentID: imageID)
        XCTAssertEqual(coordinator.selectedTool, .imageGeneration)
        XCTAssertEqual(coordinator.viewController.placeholderState.imageMode, .edit)

        coordinator.submitProgrammatic(text: prompt, trigger: .suggestedPrompt)

        XCTAssertEqual(mockDelegate.submittedPrompt, prompt)
        XCTAssertEqual(mockDelegate.submittedAttachments?.images, [.init(data: imageData.base64EncodedString(), format: "jpeg")])
        XCTAssertNil(mockDelegate.submittedTools)
        XCTAssertNil(coordinator.selectedTool)
        XCTAssertEqual(coordinator.viewController.placeholderState.imageMode, .none)
    }

    func testContextualImageEditWithLegacyCreateImageRequiresCompatibleSelection() throws {
        let coordinator = makeContextualImageEditCoordinator(isUpdatedCreateImageEnabled: false)
        let imageID = try XCTUnwrap(coordinator.singleImageAttachmentID)
        XCTAssertFalse(coordinator.canEditAttachedImage)

        coordinator.updateSelectedModel("edit-capable")

        XCTAssertTrue(coordinator.canEditAttachedImage)
        coordinator.prepareImageEdit(attachmentID: imageID)
        XCTAssertEqual(coordinator.viewController.placeholderState.imageMode, .edit)
    }

    func testContextualImageEditRequiresAnAccessibleFallbackWithBothCapabilities() {
        let coordinator = makeContextualImageEditCoordinator()
        XCTAssertTrue(coordinator.canEditAttachedImage)

        coordinator.modelStore.models.removeAll { $0.id == "edit-capable" }
        coordinator.modelStore.models.append(
            makeModel(id: "paid-edit", access: false, supportsImageUpload: true, supportedTools: [.imageGeneration])
        )

        XCTAssertFalse(coordinator.canEditAttachedImage)
    }

    func testRemovingImageOrToolClearsEditingPlaceholder() throws {
        let coordinator = makeContextualImageEditCoordinator()
        let imageID = try XCTUnwrap(coordinator.singleImageAttachmentID)
        coordinator.prepareImageEdit(attachmentID: imageID)

        coordinator.unifiedToggleInputVCDidClearSelectedTool(coordinator.viewController)

        XCTAssertNil(coordinator.selectedTool)
        XCTAssertEqual(coordinator.viewController.placeholderState.imageMode, .none)
        XCTAssertEqual(coordinator.singleImageAttachmentID, imageID)

        coordinator.prepareImageEdit(attachmentID: imageID)
        coordinator.removeAttachment(id: imageID)

        XCTAssertNil(coordinator.selectedTool)
        XCTAssertEqual(coordinator.viewController.placeholderState.imageMode, .none)
        XCTAssertNil(coordinator.singleImageAttachmentID)
    }

    private func makeContextualImageEditCoordinator(isUpdatedCreateImageEnabled: Bool = true) -> UnifiedToggleInputCoordinator {
        let coordinator = UnifiedToggleInputCoordinator(
            host: .contextualChat,
            isToggleEnabled: false,
            preferences: MockAIChatPreferences(),
            toggleModeStorage: mockToggleModeStorage,
            contextualStart: .expandedPreSubmit,
            updatedCreateImageFeature: MockUpdatedCreateImageFeature(isAvailable: isUpdatedCreateImageEnabled)
        )
        coordinator.delegate = mockDelegate
        coordinator.modelStore.models = [
            makeModel(id: "original", access: true, supportsImageUpload: true),
            makeModel(id: "generation-only", access: true, supportedTools: [.imageGeneration], label: .everydayUse),
            makeModel(id: "edit-capable", access: true, supportsImageUpload: true, supportedTools: [.imageGeneration])
        ]
        coordinator.modelStore.updateSelectedModel("original", isNewChatContext: true)
        coordinator.modelStore.attachmentLimits = makeLimits()
        coordinator.viewController.loadViewIfNeeded()
        coordinator.beginContextualInputPresentation()
        let bounds = CGRect(x: 0, y: 0, width: 10, height: 10)
        let image = UIGraphicsImageRenderer(bounds: bounds).image { context in
            UIColor.red.setFill()
            context.fill(bounds)
        }
        coordinator.addImageAttachment(image: image, fileName: "Image")
        return coordinator
    }

    // MARK: - "New Image" from the chat header

    func test_newImageEntryPoint_onAModelWithoutImageSupport_switchesTheModelAndSelectsTheTool() {
        let coordinator = makeCreateImageCoordinator()
        seedModels(coordinator, selecting: "mistral")

        coordinator.selectTool(.imageGeneration)

        XCTAssertEqual(coordinator.modelStore.persistedModelId, "image-capable")
        XCTAssertEqual(coordinator.selectedTool, .imageGeneration)
    }

    /// `selectTool` is a select, not a toggle — "New Image" must never turn image generation off.
    func test_newImageEntryPoint_onAnAlreadySelectedTool_keepsItSelected() {
        let coordinator = makeCreateImageCoordinator()
        seedModels(coordinator, selecting: "mistral")
        coordinator.selectTool(.imageGeneration)

        coordinator.selectTool(.imageGeneration)

        XCTAssertEqual(coordinator.selectedTool, .imageGeneration)
    }

    func test_newImageEntryPoint_withTheFlagOff_keepsTheOldSilentNoOp() {
        let coordinator = makeCreateImageCoordinator(isEnabled: false)
        seedModels(coordinator, selecting: "mistral")

        coordinator.selectTool(.imageGeneration)

        XCTAssertEqual(coordinator.modelStore.persistedModelId, "mistral")
        XCTAssertNil(coordinator.selectedTool)
    }

    // MARK: - Model chip during Create Image

    /// The chip reports the pinned model as a plain label: visible, no chevron, no menu to open.
    func test_createImageSelected_leavesTheModelChipVisibleAsAReadOnlyLabel() {
        let coordinator = makeCreateImageCoordinator()
        seedModels(coordinator, selecting: "mistral")

        coordinator.handleToolsMenuSelection(.imageGeneration)

        XCTAssertFalse(coordinator.viewController.isModelChipHidden)
        XCTAssertTrue(coordinator.viewController.isModelChipMenuIndicatorHidden)
        XCTAssertNil(coordinator.viewController.modelPickerMenu)
    }

    func test_createImageSelected_withTheFlagOff_hidesTheModelChipEntirely() {
        let coordinator = makeCreateImageCoordinator(isEnabled: false)
        seedModels(coordinator, selecting: "image-capable")

        coordinator.handleToolsMenuSelection(.imageGeneration)

        XCTAssertEqual(coordinator.selectedTool, .imageGeneration)
        XCTAssertTrue(coordinator.viewController.isModelChipHidden)
    }

    func test_deselectingCreateImage_restoresTheModelPicker() {
        let coordinator = makeCreateImageCoordinator()
        seedModels(coordinator, selecting: "mistral")
        coordinator.handleToolsMenuSelection(.imageGeneration)

        coordinator.handleToolsMenuSelection(.imageGeneration)

        XCTAssertFalse(coordinator.viewController.isModelChipHidden)
        XCTAssertFalse(coordinator.viewController.isModelChipMenuIndicatorHidden)
        XCTAssertNotNil(coordinator.viewController.modelPickerMenu)
    }

    // MARK: - Helpers

    private func configureImageAttachments() {
        mockPreferences.selectedModelId = "image-model"
        sut.modelStore.models = [makeModel(id: "image-model", access: true, supportsImageUpload: true)]
        sut.modelStore.attachmentLimits = makeLimits()
    }

    private func makeBridgeReadyUserScript() -> AIChatUserScript {
        let userScript = makeTestUserScript()
        let webView = WKWebView()
        let broker = UserScriptMessageBroker(context: "test", requiresRunInPageContentWorld: true)
        retainedBridgeReadyWebView = webView
        retainedBridgeReadyBroker = broker
        userScript.with(broker: broker)
        userScript.webView = webView
        return userScript
    }

    /// The `updatedCreateImage` flag must be explicit: the production default reads the live feature
    /// flagger, which would make these tests depend on remote config.
    private func makeCreateImageCoordinator(isEnabled: Bool = true) -> UnifiedToggleInputCoordinator {
        UnifiedToggleInputCoordinator(
            host: .omnibar,
            isToggleEnabled: true,
            preferences: MockAIChatPreferences(),
            toggleModeStorage: mockToggleModeStorage,
            updatedCreateImageFeature: MockUpdatedCreateImageFeature(isAvailable: isEnabled)
        )
    }

    private func seedModels(_ coordinator: UnifiedToggleInputCoordinator, selecting id: String) {
        coordinator.modelStore.models = [
            makeModel(id: "mistral", access: true),
            makeModel(id: "image-capable", access: true, supportedTools: [.imageGeneration]),
            makeModel(id: "second-image-capable", access: true, supportedTools: [.imageGeneration])
        ]
        coordinator.modelStore.updateSelectedModel(id, isNewChatContext: true)
        coordinator.modelStore.onModelsUpdated?()
    }

    private func makeModel(id: String,
                           access: Bool,
                           supportsImageUpload: Bool = false,
                           supportedTools: [AIChatRAGTool] = [],
                           accessTier: [String] = [],
                           supportedReasoningEffort: [AIChatReasoningEffort] = [],
                           label: AIChatModelLabel? = nil) -> AIChatModel {
        AIChatModel(id: id, name: id, provider: .unknown, supportsImageUpload: supportsImageUpload,
                    supportedTools: supportedTools, entityHasAccess: access,
                    accessTier: accessTier, supportedReasoningEffort: supportedReasoningEffort,
                    label: label)
    }

    private nonisolated static func hasQueryItem(in components: URLComponents?, name: String, value: String) -> Bool {
        components?.queryItems?.contains { $0.name == name && $0.value == value } == true
    }

    private func makeFileAttachment(fileName: String = "test.pdf", pageCount: Int? = 1) -> AIChatFileAttachment {
        let data = Data(repeating: 0, count: 1_000)
        return AIChatFileAttachment(
            data: data,
            fileName: fileName,
            mimeType: "application/pdf",
            fileSizeBytes: data.count,
            pageCount: pageCount
        )
    }

    private func makeLimits() -> AIChatAttachmentTierLimits {
        AIChatAttachmentTierLimits(
            files: AIChatAttachmentFileLimits(maxPerConversation: 3, maxFileSizeMB: 5, maxTotalFileSizeBytes: 5_242_880, maxPagesPerFile: 8),
            images: AIChatAttachmentImageLimits(maxPerTurn: 3, maxPerConversation: 5, maxInputCharsWithAttachments: 4500)
        )
    }

    private func makeSimplifiedPromptBoxSUT() -> UnifiedToggleInputCoordinator {
        let coordinator = UnifiedToggleInputCoordinator(
            host: .omnibar,
            isToggleEnabled: true,
            preferences: mockPreferences,
            subscriptionManager: subscriptionManager,
            toggleModeStorage: mockToggleModeStorage,
            updatedModelPickerFeature: MockUpdatedModelPickerFeature(isAvailable: false),
            featureFlagger: MockFeatureFlagger(enabledFeatureFlags: [.unifiedToggleInputSimplifiedPromptBox])
        )
        coordinator.delegate = mockDelegate
        return coordinator
    }

    private func configureSimplifiedPromptBoxModel(supportsImageUpload: Bool = false,
                                                   supportedTools: [AIChatRAGTool] = [.webSearch, .imageGeneration]) {
        mockPreferences.selectedModelId = "tools-model"
        sut.modelStore.models = [makeModel(id: "tools-model", access: true,
                                           supportsImageUpload: supportsImageUpload, supportedTools: supportedTools)]
        sut.modelStore.attachmentLimits = makeLimits()
    }

    private func flattenedActions(_ elements: [UIMenuElement]) -> [UIAction] {
        elements.flatMap { element -> [UIAction] in
            if let action = element as? UIAction { return [action] }
            if let submenu = element as? UIMenu { return flattenedActions(submenu.children) }
            return []
        }
    }

    private func toolsMenuActions() -> [UIAction] {
        // Tools are grouped into an inline submenu (for the divider), so flatten recursively.
        func flatten(_ elements: [UIMenuElement]) -> [UIAction] {
            elements.flatMap { element -> [UIAction] in
                if let action = element as? UIAction {
                    return [action]
                } else if let submenu = element as? UIMenu {
                    return flatten(submenu.children)
                }
                return []
            }
        }
        return flatten(sut.viewController.toolsMenu?.children ?? [])
    }

    private func findButton(accessibilityIdentifier: String, in view: UIView) -> UIButton? {
        for subview in view.subviews {
            if let button = subview as? UIButton, button.accessibilityIdentifier == accessibilityIdentifier {
                return button
            }
            if let button = findButton(accessibilityIdentifier: accessibilityIdentifier, in: subview) {
                return button
            }
        }
        return nil
    }

    // MARK: - App-menu forwarding (Duck.ai tab UTI bottom-right)

    func test_appMenuTap_forwardsThroughChainToDelegate() {
        XCTAssertEqual(mockDelegate.didRequestAppMenuCount, 0)
        sut.unifiedToggleInputVCDidTapAppMenu(sut.viewController)
        XCTAssertEqual(mockDelegate.didRequestAppMenuCount, 1)
    }

    func test_appMenuTap_suppressedWhileOnboardingLocked() {
        sut.setOnboardingControlsLocked(true)
        sut.unifiedToggleInputVCDidTapAppMenu(sut.viewController)
        XCTAssertEqual(mockDelegate.didRequestAppMenuCount, 0)
    }

    func test_appMenuLongPress_forwardsThroughChainToDelegate() {
        XCTAssertEqual(mockDelegate.didRequestAppMenuLongPressCount, 0)
        sut.unifiedToggleInputVCDidLongPressAppMenu(sut.viewController)
        XCTAssertEqual(mockDelegate.didRequestAppMenuLongPressCount, 1)
        XCTAssertEqual(mockDelegate.didRequestAppMenuCount, 0)
    }

    func test_appMenuLongPress_suppressedWhileOnboardingLocked() {
        sut.setOnboardingControlsLocked(true)
        sut.unifiedToggleInputVCDidLongPressAppMenu(sut.viewController)
        XCTAssertEqual(mockDelegate.didRequestAppMenuLongPressCount, 0)
    }

    // MARK: - aiChatTabHideToggle truth table

    func test_aiChatTabHideToggle_off_onAITab_togglesShowsAccordingToUserSetting() {
        let coord = UnifiedToggleInputCoordinator(
            host: .omnibar,
            isToggleEnabled: true,
            hidesToggleOnDuckAITab: false,
            preferences: MockAIChatPreferences()
        )
        coord.showExpanded(inputMode: .aiChat)
        XCTAssertTrue(coord.isAITabState)
        XCTAssertTrue(coord.computeRenderState().cardLayout.showsToggle)
    }

    func test_aiChatTabHideToggle_on_onAITab_hidesToggleRegardlessOfUserSetting() {
        let coord = UnifiedToggleInputCoordinator(
            host: .omnibar,
            isToggleEnabled: true,
            hidesToggleOnDuckAITab: true,
            preferences: MockAIChatPreferences()
        )
        coord.showExpanded(inputMode: .aiChat)
        XCTAssertTrue(coord.isAITabState)
        XCTAssertFalse(coord.computeRenderState().cardLayout.showsToggle)
    }

    func test_aiChatTabHideToggle_on_offAITab_doesNotAffectToggleVisibility() {
        let coord = UnifiedToggleInputCoordinator(
            host: .omnibar,
            isToggleEnabled: true,
            hidesToggleOnDuckAITab: true,
            preferences: MockAIChatPreferences()
        )
        coord.activateFromOmnibar(inputMode: .aiChat)
        XCTAssertFalse(coord.isAITabState)
        XCTAssertTrue(coord.computeRenderState().cardLayout.showsToggle)
    }

    // MARK: - isToggleVisible (drives swipe-between-modes gating alongside the toggle row)

    func test_isToggleVisible_returnsFalse_whenUserSettingOff() {
        let coord = UnifiedToggleInputCoordinator(
            host: .omnibar,
            isToggleEnabled: false,
            hidesToggleOnDuckAITab: false,
            preferences: MockAIChatPreferences()
        )
        coord.showExpanded(inputMode: .aiChat)
        XCTAssertFalse(coord.isToggleVisible, "Swipe must follow the user setting when off")
    }

    func test_isToggleVisible_returnsTrue_onAITab_whenKillSwitchOff() {
        let coord = UnifiedToggleInputCoordinator(
            host: .omnibar,
            isToggleEnabled: true,
            hidesToggleOnDuckAITab: false,
            preferences: MockAIChatPreferences()
        )
        coord.showExpanded(inputMode: .aiChat)
        XCTAssertTrue(coord.isAITabState)
        XCTAssertTrue(coord.isToggleVisible, "AI tab with kill-switch off must keep swipe enabled when user setting is on")
    }

    func test_isToggleVisible_returnsFalse_onAITab_whenKillSwitchOn() {
        let coord = UnifiedToggleInputCoordinator(
            host: .omnibar,
            isToggleEnabled: true,
            hidesToggleOnDuckAITab: true,
            preferences: MockAIChatPreferences()
        )
        coord.showExpanded(inputMode: .aiChat)
        XCTAssertTrue(coord.isAITabState)
        XCTAssertFalse(coord.isToggleVisible, "Kill-switch on an AI tab must also disable the swipe gesture, not just the toggle row")
    }

    func test_isToggleVisible_returnsTrue_offAITab_whenKillSwitchOn() {
        let coord = UnifiedToggleInputCoordinator(
            host: .omnibar,
            isToggleEnabled: true,
            hidesToggleOnDuckAITab: true,
            preferences: MockAIChatPreferences()
        )
        coord.activateFromOmnibar(inputMode: .aiChat)
        XCTAssertFalse(coord.isAITabState)
        XCTAssertTrue(coord.isToggleVisible, "Kill-switch only applies on Duck.ai tabs — non-AI tabs follow the user setting")
    }

    // MARK: - Content swipe suppression while the toggle pill is being dragged

    func test_draggingToggle_disablesContentSwipe_soTheTwoGesturesDoNotGlitchEachOther() {
        let coord = UnifiedToggleInputCoordinator(
            host: .omnibar,
            isToggleEnabled: true,
            hidesToggleOnDuckAITab: false,
            preferences: MockAIChatPreferences()
        )
        coord.showExpanded(inputMode: .aiChat)
        XCTAssertTrue(coord.contentViewController.isSwipeEnabled, "Precondition: content swipe is enabled when the toggle is visible")

        coord.unifiedToggleInputVC(coord.viewController, isDraggingToggle: true)

        XCTAssertFalse(coord.contentViewController.isSwipeEnabled, "Content swipe must be suppressed while the toggle pill is being dragged")
    }

    func test_endingToggleDrag_restoresContentSwipeToToggleVisibility() {
        let coord = UnifiedToggleInputCoordinator(
            host: .omnibar,
            isToggleEnabled: true,
            hidesToggleOnDuckAITab: false,
            preferences: MockAIChatPreferences()
        )
        coord.showExpanded(inputMode: .aiChat)

        coord.unifiedToggleInputVC(coord.viewController, isDraggingToggle: true)
        coord.unifiedToggleInputVC(coord.viewController, isDraggingToggle: false)

        XCTAssertEqual(coord.contentViewController.isSwipeEnabled, coord.isToggleVisible, "Once the drag ends, content swipe must return to following toggle visibility")
        XCTAssertTrue(coord.contentViewController.isSwipeEnabled)
    }

    func test_endingToggleDrag_keepsContentSwipeDisabled_whenToggleIsNotVisible() {
        let coord = UnifiedToggleInputCoordinator(
            host: .omnibar,
            isToggleEnabled: false,
            hidesToggleOnDuckAITab: false,
            preferences: MockAIChatPreferences()
        )
        coord.showExpanded(inputMode: .aiChat)
        XCTAssertFalse(coord.isToggleVisible)

        coord.unifiedToggleInputVC(coord.viewController, isDraggingToggle: true)
        coord.unifiedToggleInputVC(coord.viewController, isDraggingToggle: false)

        XCTAssertFalse(coord.contentViewController.isSwipeEnabled, "Restoring after a drag must not enable swipe when the toggle is hidden")
    }

    private func assertAllTextIsSelected(in textInput: UIView & UITextInput, expectedLength: Int, file: StaticString = #filePath, line: UInt = #line) {
        guard let selectedRange = textInput.selectedTextRange else {
            XCTFail("Expected a selected text range", file: file, line: line)
            return
        }
        XCTAssertEqual(textInput.offset(from: textInput.beginningOfDocument, to: selectedRange.start), 0, file: file, line: line)
        XCTAssertEqual(textInput.offset(from: selectedRange.start, to: selectedRange.end), expectedLength, file: file, line: line)
    }

    private func firstDescendant<View: UIView>(of type: View.Type, in view: UIView) -> View? {
        for subview in view.subviews {
            if let match = subview as? View {
                return match
            }
            if let match = firstDescendant(of: type, in: subview) {
                return match
            }
        }
        return nil
    }

    /// Mirrors `test_syncInputModeFromExternalSource_toggleDisabled_forcesAIChatInAITabSession`
    /// for the kill-switch path: the toggle row is hidden by the remote flag (not by the user
    /// setting), so the user has no way to flip back — `effectiveInputMode` must clamp.
    func test_syncInputModeFromExternalSource_killSwitchOn_forcesAIChatOnAITab() {
        let coord = UnifiedToggleInputCoordinator(
            host: .omnibar,
            isToggleEnabled: true,
            hidesToggleOnDuckAITab: true,
            preferences: MockAIChatPreferences()
        )
        coord.showExpanded(inputMode: .aiChat)
        XCTAssertTrue(coord.isAITabState)
        coord.syncInputModeFromExternalSource(.search)
        XCTAssertEqual(coord.inputMode, .aiChat, "Programmatic .search on a kill-switched Duck.ai tab must clamp to .aiChat")
    }
}

@MainActor
private final class AppOpenModelsService: AIChatModelsProviding {
    private let models: [AIChatRemoteModel]

    init(models: [AIChatRemoteModel]) {
        self.models = models
    }

    func fetchModels() async throws -> AIChatModelsResponse {
        AIChatModelsResponse(models: models)
    }
}

@MainActor
private final class NewChatDefaultModelsService: AIChatModelsProviding {
    var result: Result<AIChatModelsResponse, Error> = .success(AIChatModelsResponse(models: []))

    func fetchModels() async throws -> AIChatModelsResponse { try result.get() }
}

// MARK: - Mock Delegate

@MainActor
private final class MockUnifiedToggleInputDelegate: UnifiedToggleInputDelegate {
    var submittedPrompt: String?
    var initialPromptPreparationCount = 0
    var pendingInitialPromptRequest: MultiTabAttachmentRequest?
    private var initialPromptCompletion: ((Bool) -> Void)?
    var submittedModelId: String?
    var submittedTools: [AIChatRAGTool]?
    var submittedReasoningEffort: AIChatReasoningEffort?
    var submittedAttachments: AIChatPromptAttachments?
    var submittedQuery: String?
    var committedMode: TextEntryMode?
    var onPromptSubmit: (() -> Void)?
    var didRequestVoiceSearchCount = 0
    var didRequestAIVoiceChatCount = 0
    var didRequestAIChatCount = 0
    var didRequestAppMenuCount = 0
    var didRequestAppMenuLongPressCount = 0

    func unifiedToggleInputDidSubmitPrompt(_ prompt: String, modelId: String?, tools: [AIChatRAGTool]?, reasoningEffort: AIChatReasoningEffort?, attachments: AIChatPromptAttachments, termsAccepted: Bool) {
        submittedPrompt = prompt
        submittedModelId = modelId
        submittedTools = tools
        submittedReasoningEffort = reasoningEffort
        submittedAttachments = attachments
        onPromptSubmit?()
    }
    func unifiedToggleInputPrepareInitialPrompt(_ prompt: AIChatNativePrompt, request: MultiTabAttachmentRequest,
                                                completion: @escaping (Bool) -> Void) {
        initialPromptPreparationCount += 1
        pendingInitialPromptRequest = request
        initialPromptCompletion = completion
    }
    func completeInitialPromptPreparation(_ prepared: Bool) {
        pendingInitialPromptRequest?.cancel()
        pendingInitialPromptRequest = nil
        let completion = initialPromptCompletion
        initialPromptCompletion = nil
        completion?(prepared)
    }
    func unifiedToggleInputDidSubmitQuery(_ query: String) { submittedQuery = query }
    func unifiedToggleInputDidRequestVoiceSearch() { didRequestVoiceSearchCount += 1 }
    func unifiedToggleInputDidRequestAIVoiceChat() { didRequestAIVoiceChatCount += 1 }
    var didRequestAIVoiceChatInCurrentChatCount = 0
    func unifiedToggleInputDidRequestAIVoiceChatInCurrentChat() { didRequestAIVoiceChatInCurrentChatCount += 1 }
    var didRequestAIChatPrefilledText: String?
    func unifiedToggleInputDidRequestAIChat(prefilledText: String) {
        didRequestAIChatCount += 1
        didRequestAIChatPrefilledText = prefilledText
    }
    func unifiedToggleInputDidChangeHeight() {}
    func unifiedToggleInputDidCommitMode(_ mode: TextEntryMode) {
        committedMode = mode
    }
    func unifiedToggleInputDidRequestFire() {}
    func unifiedToggleInputDidRequestAppMenu() { didRequestAppMenuCount += 1 }
    func unifiedToggleInputDidRequestAppMenuLongPress() { didRequestAppMenuLongPressCount += 1 }
    var duckAIPromptSubmissionOrigins: [AIChatEntryPointSource?] = []
    func unifiedToggleInputDidSubmitDuckAIPrompt(origin: AIChatEntryPointSource?) {
        duckAIPromptSubmissionOrigins.append(origin)
    }
}

// MARK: - Voice in an existing chat

@MainActor
extension UnifiedToggleInputCoordinatorTests {

    private static let filesMessage = UserText.aiChatVoiceUnavailableFiles

    private func makeVoiceInChatCoordinator(flagOn: Bool = true,
                                            host: UnifiedToggleInputHost = .omnibar,
                                            pixelKit: PixelKitMock = PixelKitMock(),
                                            featureFlagger: MockFeatureFlagger? = nil) -> UnifiedToggleInputCoordinator {
        let coordinator = UnifiedToggleInputCoordinator(
            host: host,
            isToggleEnabled: host == .omnibar,
            preferences: mockPreferences,
            subscriptionManager: subscriptionManager,
            toggleModeStorage: mockToggleModeStorage,
            switchBarSubmissionMetrics: mockSubmissionMetrics,
            featureDiscovery: mockFeatureDiscovery,
            pixelFiring: UTIPixelFiring(pixelKit: { pixelKit }),
            updatedModelPickerFeature: MockUpdatedModelPickerFeature(isAvailable: false),
            featureFlagger: featureFlagger ?? MockFeatureFlagger(enabledFeatureFlags: flagOn ? [.aiChatVoiceInExistingChat] : [])
        )
        coordinator.delegate = mockDelegate
        return coordinator
    }

    /// Shows `script`'s chat with messages in Duck.ai mode, as the Duck.ai tab does on selection.
    private func showChat(_ script: AIChatUserScript, tab: TabUID, in coordinator: UnifiedToggleInputCoordinator) {
        coordinator.activateForTab(tab)
        coordinator.bindToTab(script, hasExistingChat: true)
        coordinator.updateInputMode(.aiChat, animated: false)
    }

    private func voiceButton(in coordinator: UnifiedToggleInputCoordinator) -> UnifiedToggleInputVoiceButton {
        coordinator.viewController.toolbarVoiceButton
    }

    // MARK: Button state

    func testVoiceButtonForEachAvailabilityInAChatWithMessages() {
        let cases: [(AIChatVoiceInChatAvailability?, UnifiedToggleInputVoiceButton)] = [
            (nil, .hidden),
            (.available, .available),
            (.unavailable(.files), .unavailable(message: UserText.aiChatVoiceUnavailableFiles)),
            (.unavailable(.encryptedModel), .unavailable(message: UserText.aiChatVoiceUnavailableEncryptedModel)),
            (.unavailable(.unsupportedContent), .unavailable(message: UserText.aiChatVoiceUnavailableUnsupportedContent)),
            (.unavailable(.unavailable), .hidden)
        ]
        for (availability, expected) in cases {
            let coordinator = makeVoiceInChatCoordinator()
            let script = makeTestUserScript()
            showChat(script, tab: "tab-A", in: coordinator)

            coordinator.voiceInChatAvailability = availability

            XCTAssertEqual(voiceButton(in: coordinator), expected, "\(String(describing: availability))")
        }
    }

    func testCreateImageHidesVoiceInAChatWithMessagesUntilItIsTurnedOff() {
        mockPreferences.selectedModelId = "gpt-5"
        let coordinator = makeVoiceInChatCoordinator()
        coordinator.modelStore.models = [makeModel(id: "gpt-5", access: true, supportedTools: [.imageGeneration])]
        let script = makeTestUserScript()
        showChat(script, tab: "tab-A", in: coordinator)
        coordinator.voiceInChatAvailability = .available

        coordinator.handleToolsMenuSelection(.imageGeneration)
        XCTAssertEqual(coordinator.selectedTool, .imageGeneration)
        XCTAssertEqual(voiceButton(in: coordinator), .hidden)

        coordinator.handleToolsMenuSelection(.imageGeneration)
        XCTAssertNil(coordinator.selectedTool)
        XCTAssertEqual(voiceButton(in: coordinator), .available)
    }

    func testTurningTheFlagOffWhileAChatIsOpenFallsBackToTodaysVoicePath() {
        let flagger = MockFeatureFlagger(enabledFeatureFlags: [.aiChatVoiceInExistingChat])
        let coordinator = makeVoiceInChatCoordinator(featureFlagger: flagger)
        let webView = VoicePushRecordingWebView()
        let script = makeVoicePushScript(webView: webView)
        showChat(script, tab: "tab-A", in: coordinator)
        coordinator.voiceInChatAvailability = .available
        XCTAssertEqual(voiceButton(in: coordinator), .available)

        flagger.enabledFeatureFlags = []
        coordinator.viewController.handler.aiVoiceChatButtonTapped()

        XCTAssertEqual(mockDelegate.didRequestAIVoiceChatCount, 1)
        XCTAssertEqual(mockDelegate.didRequestAIVoiceChatInCurrentChatCount, 0)
        coordinator.voiceInChatAvailability = .unavailable(.files)
        XCTAssertEqual(voiceButton(in: coordinator), .hidden)

        flagger.enabledFeatureFlags = [.aiChatVoiceInExistingChat]
        coordinator.voiceInChatAvailability = .available
        XCTAssertEqual(voiceButton(in: coordinator), .available)
        drainMainQueue()
        XCTAssertTrue(webView.voicePushes.isEmpty, "Nothing reaches the page while the flag is off")
    }

    func testFlagOffKeepsTodaysHiddenVoiceButtonInAChatWithMessages() {
        let coordinator = makeVoiceInChatCoordinator(flagOn: false)
        let script = makeTestUserScript()
        showChat(script, tab: "tab-A", in: coordinator)

        coordinator.voiceInChatAvailability = .available

        XCTAssertEqual(voiceButton(in: coordinator), .hidden)
    }

    func testANewChatOffersVoiceWhateverThePageSays() {
        for flagOn in [true, false] {
            let coordinator = makeVoiceInChatCoordinator(flagOn: flagOn)
            coordinator.showExpanded(inputMode: .aiChat)

            coordinator.voiceInChatAvailability = .unavailable(.unavailable)

            XCTAssertEqual(voiceButton(in: coordinator), .available, "flag on: \(flagOn)")
        }
    }

    func testSearchModeNeverShowsVoice() {
        let coordinator = makeVoiceInChatCoordinator()
        let script = makeTestUserScript()
        showChat(script, tab: "tab-A", in: coordinator)
        coordinator.voiceInChatAvailability = .available

        coordinator.updateInputMode(.search, animated: false)

        XCTAssertEqual(voiceButton(in: coordinator), .hidden)
    }

    func testTheContextualSheetKeepsTodaysVoiceButton() {
        let coordinator = makeVoiceInChatCoordinator(host: .contextualChat)
        coordinator.unifiedToggleInputVC(coordinator.viewController, didSubmitText: "hello", mode: .aiChat, trigger: .sendButton)

        coordinator.voiceInChatAvailability = .available

        XCTAssertEqual(voiceButton(in: coordinator), .hidden)
    }

    // MARK: Per tab

    func testEachTabKeepsItsOwnAvailabilityAcrossSwitches() {
        let coordinator = makeVoiceInChatCoordinator()
        let availableChat = makeTestUserScript()
        let filesChat = makeTestUserScript()
        showChat(availableChat, tab: "tab-A", in: coordinator)
        coordinator.voiceInChatAvailability = .available
        showChat(filesChat, tab: "tab-B", in: coordinator)
        XCTAssertEqual(voiceButton(in: coordinator), .hidden, "A tab the page hasn't spoken for yet doesn't borrow another tab's state")
        coordinator.voiceInChatAvailability = .unavailable(.files)

        for _ in 0..<3 {
            showChat(availableChat, tab: "tab-A", in: coordinator)
            XCTAssertEqual(voiceButton(in: coordinator), .available)
            showChat(filesChat, tab: "tab-B", in: coordinator)
            XCTAssertEqual(voiceButton(in: coordinator), .unavailable(message: Self.filesMessage))
        }
    }

    func testALaterMessageReplacesTheAvailability() {
        let coordinator = makeVoiceInChatCoordinator()
        let script = makeTestUserScript()
        showChat(script, tab: "tab-A", in: coordinator)
        coordinator.voiceInChatAvailability = .available

        coordinator.voiceInChatAvailability = .unavailable(.files)
        XCTAssertEqual(voiceButton(in: coordinator), .unavailable(message: Self.filesMessage))

        coordinator.voiceInChatAvailability = .available
        XCTAssertEqual(voiceButton(in: coordinator), .available)
    }

    func testANewChatForgetsTheAvailability() {
        let coordinator = makeVoiceInChatCoordinator()
        let script = makeTestUserScript()
        showChat(script, tab: "tab-A", in: coordinator)
        coordinator.voiceInChatAvailability = .available

        coordinator.startNewChat()
        coordinator.unifiedToggleInputVC(coordinator.viewController, didSubmitText: "hello", mode: .aiChat, trigger: .sendButton)

        XCTAssertNil(coordinator.voiceInChatAvailability)
        XCTAssertEqual(voiceButton(in: coordinator), .hidden)
    }

    func testANavigationForgetsTheAvailabilityOfThatTab() {
        let coordinator = makeVoiceInChatCoordinator()
        let script = makeTestUserScript()
        let otherScript = makeTestUserScript()
        showChat(script, tab: "tab-A", in: coordinator)
        coordinator.voiceInChatAvailability = .available
        showChat(otherScript, tab: "tab-B", in: coordinator)
        coordinator.voiceInChatAvailability = .available

        coordinator.handleNavigationCommit(tabUID: "tab-A", didChangeChat: true)
        coordinator.handleNavigationCommit(tabUID: "tab-B", didChangeChat: true)

        XCTAssertEqual(voiceButton(in: coordinator), .hidden, "The open tab forgets it at once")
        showChat(script, tab: "tab-A", in: coordinator)
        XCTAssertEqual(voiceButton(in: coordinator), .hidden, "A background tab forgets it too")
    }

    // MARK: Tap

    func testTapInAnAvailableChatContinuesItInsteadOfOpeningANewVoiceChat() {
        let pixelKit = PixelKitMock()
        let coordinator = makeVoiceInChatCoordinator(pixelKit: pixelKit)
        let script = makeTestUserScript()
        showChat(script, tab: "tab-A", in: coordinator)
        coordinator.voiceInChatAvailability = .available

        coordinator.viewController.handler.aiVoiceChatButtonTapped()

        XCTAssertEqual(mockDelegate.didRequestAIVoiceChatInCurrentChatCount, 1)
        XCTAssertEqual(mockDelegate.didRequestAIVoiceChatCount, 0)
        XCTAssertEqual(pixelKit.actualFireCalls.filter { $0.pixel.name == Pixel.Event.unifiedToggleInputVoiceTapped.name }.count, 1,
                       "An in-chat tap counts as a voice tap, as an empty-chat tap does")
    }

    func testTapInANewChatTakesTodaysPath() {
        for flagOn in [true, false] {
            mockDelegate.didRequestAIVoiceChatCount = 0
            let coordinator = makeVoiceInChatCoordinator(flagOn: flagOn)
            coordinator.showExpanded(inputMode: .aiChat)
            coordinator.voiceInChatAvailability = .available

            coordinator.viewController.handler.aiVoiceChatButtonTapped()

            XCTAssertEqual(mockDelegate.didRequestAIVoiceChatCount, 1, "flag on: \(flagOn)")
            XCTAssertEqual(mockDelegate.didRequestAIVoiceChatInCurrentChatCount, 0, "flag on: \(flagOn)")
        }
    }

    func testTapWhileUnavailableCountsTheTapAndStartsNothing() {
        let pixelKit = PixelKitMock()
        let coordinator = makeVoiceInChatCoordinator(pixelKit: pixelKit)
        let webView = VoicePushRecordingWebView()
        let script = makeVoicePushScript(webView: webView)
        showChat(script, tab: "tab-A", in: coordinator)
        coordinator.voiceInChatAvailability = .unavailable(.files)

        coordinator.viewController.handler.aiVoiceChatButtonTapped()
        coordinator.startVoiceSessionInCurrentChat()

        XCTAssertEqual(mockDelegate.didRequestAIVoiceChatCount, 0)
        XCTAssertEqual(mockDelegate.didRequestAIVoiceChatInCurrentChatCount, 0)
        XCTAssertTrue(pixelKit.actualFireCalls.filter { $0.pixel.name == Pixel.Event.unifiedToggleInputVoiceTapped.name }.isEmpty)
        let unavailableTaps = pixelKit.actualFireCalls.filter { $0.pixel.name == "aichat_voice_in_chat_unavailable_tapped" }
        XCTAssertEqual(unavailableTaps.map(\.frequency), [.dailyAndCount])
        XCTAssertEqual(unavailableTaps.first?.pixel.parameters?["reason"], "files")
        drainMainQueue()
        XCTAssertTrue(webView.voicePushes.isEmpty, "Nothing reaches the page")
    }

    // MARK: Unavailable reason in the footer

    private func shownVoiceReasons(in coordinator: UnifiedToggleInputCoordinator) -> [String] {
        coordinator.footerItems.filter { $0.id == .voiceUnavailable }.map(\.message.title)
    }

    private func unavailableTapCount(in pixelKit: PixelKitMock) -> Int {
        pixelKit.actualFireCalls.filter { $0.pixel.name == "aichat_voice_in_chat_unavailable_tapped" }.count
    }

    /// Shows a chat whose voice is greyed out for files, with the input open.
    private func makeFilesChatCoordinator(pixelKit: PixelKitMock = PixelKitMock(),
                                          flagOn: Bool = true,
                                          host: UnifiedToggleInputHost = .omnibar) -> UnifiedToggleInputCoordinator {
        let coordinator = makeVoiceInChatCoordinator(flagOn: flagOn, host: host, pixelKit: pixelKit)
        showChat(makeVoicePushScript(webView: VoicePushRecordingWebView()), tab: "tab-A", in: coordinator)
        coordinator.showExpanded(inputMode: .aiChat, activatesInput: false)
        coordinator.voiceInChatAvailability = .unavailable(.files)
        return coordinator
    }

    func testGreyedOutTapShowsThePageReasonAsAFooterErrorAndCountsEveryTap() {
        let pixelKit = PixelKitMock()
        let coordinator = makeFilesChatCoordinator(pixelKit: pixelKit)
        XCTAssertEqual(shownVoiceReasons(in: coordinator), [], "Nothing shows before a tap")

        coordinator.viewController.handler.aiVoiceChatButtonTapped()

        XCTAssertEqual(shownVoiceReasons(in: coordinator), [Self.filesMessage])
        let message = coordinator.footerItems.first { $0.id == .voiceUnavailable }?.message
        XCTAssertEqual(message?.icon, .alert)
        XCTAssertEqual(message?.titleStyle, .error)
        XCTAssertEqual(message?.isDismissible, false)
        XCTAssertEqual(unavailableTapCount(in: pixelKit), 1)

        coordinator.viewController.handler.aiVoiceChatButtonTapped()

        XCTAssertEqual(shownVoiceReasons(in: coordinator), [Self.filesMessage], "A second tap keeps the one message")
        XCTAssertEqual(unavailableTapCount(in: pixelKit), 2, "Every tap counts")
        XCTAssertEqual(mockDelegate.didRequestAIVoiceChatCount + mockDelegate.didRequestAIVoiceChatInCurrentChatCount, 0)
    }

    func testTypingHidesTheShownReason() {
        let coordinator = makeFilesChatCoordinator()
        coordinator.viewController.handler.aiVoiceChatButtonTapped()
        XCTAssertEqual(shownVoiceReasons(in: coordinator), [Self.filesMessage])

        coordinator.setText("h")

        XCTAssertTrue(shownVoiceReasons(in: coordinator).isEmpty)
    }

    func testShownReasonFollowsTheVoiceButton() {
        let coordinator = makeFilesChatCoordinator()
        coordinator.viewController.handler.aiVoiceChatButtonTapped()

        coordinator.voiceInChatAvailability = .unavailable(.encryptedModel)
        XCTAssertEqual(shownVoiceReasons(in: coordinator), [UserText.aiChatVoiceUnavailableEncryptedModel], "A new reason replaces the shown one")

        coordinator.voiceInChatAvailability = .available
        XCTAssertEqual(shownVoiceReasons(in: coordinator), [], "Gone once voice can continue the chat")

        coordinator.voiceInChatAvailability = .unavailable(.files)
        XCTAssertEqual(shownVoiceReasons(in: coordinator), [], "Comes back only on another tap")

        coordinator.viewController.handler.aiVoiceChatButtonTapped()
        coordinator.voiceInChatAvailability = nil
        XCTAssertEqual(shownVoiceReasons(in: coordinator), [], "Gone once the page's word is cleared, as on a new chat")
    }

    func testShownReasonGoesOnTabSwitchAndDoesNotFollowEitherTab() {
        let coordinator = makeFilesChatCoordinator()
        coordinator.viewController.handler.aiVoiceChatButtonTapped()

        showChat(makeVoicePushScript(webView: VoicePushRecordingWebView()), tab: "tab-B", in: coordinator)
        coordinator.voiceInChatAvailability = .unavailable(.files)
        XCTAssertEqual(shownVoiceReasons(in: coordinator), [], "Another tab's chat, even with the same reason")

        coordinator.activateForTab("tab-A")
        XCTAssertEqual(voiceButton(in: coordinator), .unavailable(message: Self.filesMessage))
        XCTAssertEqual(shownVoiceReasons(in: coordinator), [], "Coming back doesn't bring it back")
    }

    func testShownReasonGoesWhenTheInputCloses() {
        let closes: [(String, (UnifiedToggleInputCoordinator) -> Void)] = [
            ("keyboard dismissed", { $0.viewController.handler.textInputFocusChanged(false) }),
            ("input collapsed", { $0.showCollapsed() }),
            ("input hidden", { $0.hide() })
        ]
        for (name, close) in closes {
            let coordinator = makeFilesChatCoordinator()
            coordinator.viewController.handler.aiVoiceChatButtonTapped()
            XCTAssertEqual(shownVoiceReasons(in: coordinator), [Self.filesMessage], name)

            close(coordinator)

            XCTAssertEqual(shownVoiceReasons(in: coordinator), [], name)
        }
    }

    func testAvailableOrHiddenVoiceNeverShowsAReason() {
        let cases: [AIChatVoiceInChatAvailability?] = [nil, .available, .unavailable(.unavailable)]
        for availability in cases {
            let pixelKit = PixelKitMock()
            let coordinator = makeFilesChatCoordinator(pixelKit: pixelKit)
            coordinator.voiceInChatAvailability = availability

            coordinator.viewController.handler.aiVoiceChatButtonTapped()

            XCTAssertEqual(shownVoiceReasons(in: coordinator), [], "\(String(describing: availability))")
            XCTAssertEqual(unavailableTapCount(in: pixelKit), 0, "\(String(describing: availability))")
        }
    }

    func testFlagOffOrTheContextualSheetNeverShowsAReason() {
        let setups: [(String, Bool, UnifiedToggleInputHost)] = [("flag off", false, .omnibar), ("contextual sheet", true, .contextualChat)]
        for (name, flagOn, host) in setups {
            let pixelKit = PixelKitMock()
            let coordinator = makeFilesChatCoordinator(pixelKit: pixelKit, flagOn: flagOn, host: host)

            coordinator.viewController.handler.aiVoiceChatButtonTapped()

            XCTAssertNotEqual(voiceButton(in: coordinator), .unavailable(message: Self.filesMessage), name)
            XCTAssertEqual(shownVoiceReasons(in: coordinator), [], name)
            XCTAssertEqual(unavailableTapCount(in: pixelKit), 0, name)
        }
    }

    func testStartingVoiceInTheCurrentChatPushesItToThePage() {
        let coordinator = makeVoiceInChatCoordinator()
        let webView = VoicePushRecordingWebView()
        let script = makeVoicePushScript(webView: webView)
        showChat(script, tab: "tab-A", in: coordinator)
        coordinator.voiceInChatAvailability = .available
        let pushed = expectation(description: "startVoiceSession pushed")
        webView.onVoicePush = { _ in pushed.fulfill() }

        coordinator.startVoiceSessionInCurrentChat()

        wait(for: [pushed], timeout: 2)
        XCTAssertEqual(webView.voicePushes.map { $0["inCurrentChat"] as? Bool }, [true])
    }

    func testVoiceIsNotPushedOnceThePageStopsAllowingIt() {
        for availability: AIChatVoiceInChatAvailability? in [nil, .unavailable(.unavailable)] {
            let coordinator = makeVoiceInChatCoordinator()
            let webView = VoicePushRecordingWebView()
            let script = makeVoicePushScript(webView: webView)
            showChat(script, tab: "tab-A", in: coordinator)
            coordinator.voiceInChatAvailability = .available
            coordinator.voiceInChatAvailability = availability

            coordinator.startVoiceSessionInCurrentChat()

            drainMainQueue()
            XCTAssertTrue(webView.voicePushes.isEmpty, "\(String(describing: availability))")
        }
    }

    private func makeVoicePushScript(webView: VoicePushRecordingWebView) -> AIChatUserScript {
        let script = makeTestUserScript()
        let broker = UserScriptMessageBroker(context: "aiChat", requiresRunInPageContentWorld: true)
        retainedBridgeReadyWebView = webView
        retainedBridgeReadyBroker = broker
        script.webView = webView
        script.broker = broker
        return script
    }

    /// The broker dispatches pushes on the next main-queue turn.
    private func drainMainQueue() {
        let drained = expectation(description: "main queue drained")
        DispatchQueue.main.async { drained.fulfill() }
        wait(for: [drained], timeout: 2)
    }
}

/// Runs the bridge's push JavaScript against a stub page and records each `startVoiceSession`.
private final class VoicePushRecordingWebView: WKWebView {
    private(set) var voicePushes: [[String: Any]] = []
    var onVoicePush: (([String: Any]) -> Void)?
    private let javaScriptContext = JSContext()!

    override func evaluateJavaScript(_ javaScriptString: String, completionHandler: (@MainActor @Sendable (Any?, Error?) -> Void)? = nil) {
        javaScriptContext.evaluateScript("""
            var capturedVoice = null;
            var navigator = { duckduckgo: { messageHandlers: {
                startVoiceSession: function(event) { capturedVoice = event.params; }
            } } };
            """)
        javaScriptContext.evaluateScript(javaScriptString)
        if let params = javaScriptContext.objectForKeyedSubscript("capturedVoice")?.toDictionary() as? [String: Any] {
            voicePushes.append(params)
            onVoicePush?(params)
        }
        completionHandler?(nil, nil)
    }
}

private final class MockAIChatPreferences: AIChatPreferencesPersisting {
    var selectedReasoningEffort: String?
    var selectedModelId: String?
    var selectedModelShortName: String?
    var selectedReasoningMode: AIChatReasoningMode?
    var selectedTool: AIChatRAGTool?
    var selectedModelIdPublisher: AnyPublisher<String?, Never> { Empty().eraseToAnyPublisher() }
    var selectedReasoningEffortPublisher: AnyPublisher<String?, Never> { Empty().eraseToAnyPublisher() }
}

private final class MockToggleModeStorage: ToggleModeStoring {
    private var storedMode: TextEntryMode?
    func save(_ mode: TextEntryMode) { storedMode = mode }
    func restore() -> TextEntryMode? { storedMode }
}

private struct MockUpdatedModelPickerFeature: UpdatedModelPickerFeatureProviding {
    let isAvailable: Bool
}

private struct MockUpdatedCreateImageFeature: UpdatedCreateImageFeatureProviding {
    let isAvailable: Bool
}

final class MockSwitchBarSubmissionMetrics: SwitchBarSubmissionMetricsProviding {
    private(set) var processedSubmissions: [(text: String, mode: TextEntryMode)] = []

    func process(_ text: String, for submissionMode: TextEntryMode) {
        processedSubmissions.append((text, submissionMode))
    }
}

private final class MentionAttachmentFeature: AIChatContextualAttachMoreTabsFeatureProviding {
    func isDrawerPromoAvailable(isCurrentDisplay: Bool) -> Bool { false }
    func recordDrawerPromoDisplay() {}
    func dismissDrawerPromo() {}
    func recordTabAttachment() {}

    var state: AIChatContextualAttachMoreTabsState = .available(maximumTabAttachmentCount: 3)
}
