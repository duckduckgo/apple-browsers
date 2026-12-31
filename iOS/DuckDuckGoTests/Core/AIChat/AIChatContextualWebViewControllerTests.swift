//
//  AIChatContextualWebViewControllerTests.swift
//  DuckDuckGo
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
import AIChat
import BrowserServicesKit
import BrowserServicesKitTestsUtils
import Combine
import JavaScriptCore
import UserScript
import WebKit
@_spi(Testing) import WideEvent
@testable import AppEnvironment
@testable import BrowserPrivacy
@testable import BrowserUtilities
@testable import DuckDuckGo

final class AIChatContextualWebViewControllerTests: XCTestCase {

    @MainActor
    func testBrowserToolsConfiguredWithParentFlagDisabledBecomeAvailableWithoutReplacingScript() async {
        let fixture = BrowserToolsBridgeFixture(enabledFlags: [.aiChatBrowserToolListOpenTabs])
        defer { fixture.cleanUp() }
        let sut = makeAttachmentSubmissionController()
        defer { sut.detachBrowserTools() }
        sut.browserToolsOwner = fixture.owner
        sut.browserToolsService = fixture.service
        sut.browserToolsPermissionPresenter = fixture.presenter
        var scopeCreations = 0
        sut.browserToolScopeFactory = { [weak fixture] in
            scopeCreations += 1
            return fixture?.makeScope()
        }
        let script = AIChatUserScript(handler: fixture.handler, debugSettings: AIChatDebugSettings(userDefault: fixture.defaults))
        sut.configureContentHandler(with: script)
        XCTAssertNotNil(script.webView)
        XCTAssertEqual(fixture.handler.displayMode, .contextual)
        XCTAssertTrue(script.browserToolsService === fixture.service)
        XCTAssertEqual(scopeCreations, 1)
        script.webView = fixture.webView
        XCTAssertNil(fixture.service.configuration(for: script))
        let unavailable = await fixture.handler.executeClientTool(params: fixture.params(), source: script)
        XCTAssertEqual(unavailable, .failure(callId: "call", error: .unavailable))
        XCTAssertTrue(fixture.webView.permissionPrompts.isEmpty)
        XCTAssertEqual(fixture.listings, 0)

        fixture.flags.enabledFeatureFlags = [.aiChatBrowserTools, .aiChatBrowserToolListOpenTabs]
        fixture.flags.triggerUpdate()
        XCTAssertEqual(fixture.service.configuration(for: script)?.capabilities, [.listOpenTabs])
        let allowed = await fixture.handler.executeClientTool(params: fixture.params(), source: script)
        XCTAssertEqual(allowed, fixture.success)
        XCTAssertEqual(fixture.listings, 1)
        XCTAssertTrue(fixture.webView.permissionPrompts.isEmpty)
    }

    @MainActor
    func testReconfiguringWithParentFlagDisabledDetachesPreviousBrowserToolsSource() async {
        let fixture = BrowserToolsBridgeFixture()
        defer { fixture.cleanUp() }
        let sut = makeAttachmentSubmissionController()
        defer { sut.detachBrowserTools() }
        sut.browserToolsOwner = fixture.owner
        sut.browserToolsService = fixture.service
        sut.browserToolsPermissionPresenter = fixture.presenter
        var scopeCreations = 0
        sut.browserToolScopeFactory = { [weak fixture] in
            scopeCreations += 1
            return fixture?.makeScope()
        }
        let enabledScript = AIChatUserScript(handler: fixture.handler, debugSettings: AIChatDebugSettings(userDefault: fixture.defaults))
        sut.configureContentHandler(with: enabledScript)
        XCTAssertTrue(enabledScript.browserToolsService === fixture.service)
        XCTAssertEqual(scopeCreations, 1)

        fixture.flags.enabledFeatureFlags = [.aiChatBrowserToolListOpenTabs]
        let disabledScript = AIChatUserScript(handler: fixture.handler, debugSettings: AIChatDebugSettings(userDefault: fixture.defaults))
        sut.configureContentHandler(with: disabledScript)
        XCTAssertNil(enabledScript.browserToolsService)
        XCTAssertTrue(disabledScript.browserToolsService === fixture.service)
        XCTAssertNotNil(disabledScript.webView)
        XCTAssertEqual(fixture.handler.displayMode, .contextual)
        XCTAssertEqual(scopeCreations, 2)
        enabledScript.webView = fixture.webView
        disabledScript.webView = fixture.webView
        for script in [enabledScript, disabledScript] {
            XCTAssertNil(fixture.service.configuration(for: script))
            let unavailable = await fixture.handler.executeClientTool(params: fixture.params(), source: script)
            XCTAssertEqual(unavailable, .failure(callId: "call", error: .unavailable))
        }
        XCTAssertTrue(fixture.webView.permissionPrompts.isEmpty)
        XCTAssertEqual(fixture.listings, 0)
    }

    @MainActor
    func testBrowserToolsCancelOnSurfaceDepartureButKeepDocumentAfterFailedNavigation() async throws {
        let fixture = BrowserToolsBridgeFixture()
        defer { fixture.cleanUp() }
        let sut = makeAttachmentSubmissionController()
        sut.browserToolsOwner = fixture.owner
        sut.browserToolsService = fixture.service
        sut.browserToolsPermissionPresenter = fixture.presenter
        sut.browserToolScopeFactory = { [weak fixture] in fixture?.makeScope() }
        sut.configureContentHandler(with: fixture.script)
        let actualWebView = try XCTUnwrap(fixture.script.webView)
        fixture.script.webView = fixture.webView
        guard case .granted(_, let performExecution) = try await fixture.authorizeListing() else {
            return XCTFail("Expected native authorization")
        }
        sut.viewWillDisappear(false)
        sut.webView(actualWebView, didStartProvisionalNavigation: nil)
        sut.webView(actualWebView, didFailProvisionalNavigation: nil, withError: NSError(domain: NSURLErrorDomain, code: NSURLErrorCancelled))
        let retained = await performExecution { .success([:]) }
        XCTAssertNil(retained)
        let result = await fixture.invoke()
        XCTAssertEqual(result, fixture.success)
        XCTAssertEqual(fixture.listings, 1)
    }

    @MainActor
    func testNavigationDelegateDoesNotHandleProcessTerminationWithBrowserToolsEnabledOrDisabled() throws {
        for enabled in [false, true] {
            let fixture = BrowserToolsBridgeFixture()
            defer { fixture.cleanUp() }
            fixture.flags.enabledFeatureFlags = enabled ? [.aiChatBrowserTools, .aiChatBrowserToolListOpenTabs] : [.aiChatBrowserToolListOpenTabs]
            let sut = makeAttachmentSubmissionController()
            defer { sut.detachBrowserTools() }
            sut.browserToolsOwner = fixture.owner
            sut.browserToolsService = fixture.service
            sut.browserToolsPermissionPresenter = fixture.presenter
            sut.browserToolScopeFactory = { [weak fixture] in fixture?.makeScope() }
            sut.configureContentHandler(with: fixture.script)
            let navigationDelegate = try XCTUnwrap(fixture.script.webView?.navigationDelegate)
            XCTAssertFalse(navigationDelegate.responds(to: #selector(WKNavigationDelegate.webViewWebContentProcessDidTerminate(_:))))
        }
    }

    @MainActor
    func testBrowserToolsCancelGrantedListingOnlyForOwnCommitAndDetach() async throws {
        let fixture = BrowserToolsBridgeFixture()
        defer { fixture.cleanUp() }
        let sut = makeAttachmentSubmissionController()
        sut.browserToolsOwner = fixture.owner
        sut.browserToolsService = fixture.service
        sut.browserToolsPermissionPresenter = fixture.presenter
        sut.browserToolScopeFactory = { [weak fixture] in fixture?.makeScope() }
        sut.configureContentHandler(with: fixture.script)
        let actualWebView = try XCTUnwrap(fixture.script.webView)
        fixture.script.webView = fixture.webView
        guard case .granted(_, let performAfterForeignCommit) = try await fixture.authorizeListing() else {
            return XCTFail("Expected native authorization")
        }
        sut.webView(WKWebView(), didCommit: nil)
        let retained = await performAfterForeignCommit { .success([:]) }
        XCTAssertEqual(retained, .success([:]))
        let unaffected = await fixture.invoke()
        XCTAssertEqual(unaffected, fixture.success)
        guard case .granted(_, let performAfterOwnCommit) = try await fixture.authorizeListing() else {
            return XCTFail("Expected native authorization")
        }
        sut.webView(actualWebView, didCommit: nil)
        let cancelled = await performAfterOwnCommit {
            XCTFail("Replaced document must not execute")
            return .success([:])
        }
        XCTAssertNil(cancelled)
        XCTAssertEqual(fixture.listings, 1)
        let restored = await fixture.invoke()
        XCTAssertEqual(restored, fixture.success)
        sut.detachBrowserTools()
        let detached = await fixture.invoke()
        XCTAssertEqual(detached, .failure(callId: "call", error: .unavailable))
        let lateScript = AIChatUserScript(handler: fixture.handler, debugSettings: AIChatDebugSettings(userDefault: fixture.defaults))
        sut.configureContentHandler(with: lateScript)
        lateScript.webView = fixture.webView
        XCTAssertNil(fixture.service.configuration(for: lateScript))
        let lateInvocation = await fixture.handler.executeClientTool(params: fixture.params(), source: lateScript)
        XCTAssertEqual(lateInvocation, .failure(callId: "call", error: .unavailable))

        let freshController = makeAttachmentSubmissionController()
        freshController.browserToolsOwner = fixture.owner
        freshController.browserToolsService = fixture.service
        freshController.browserToolsPermissionPresenter = fixture.presenter
        freshController.browserToolScopeFactory = { [weak fixture] in fixture?.makeScope() }
        let freshScript = AIChatUserScript(handler: fixture.handler, debugSettings: AIChatDebugSettings(userDefault: fixture.defaults))
        freshController.configureContentHandler(with: freshScript)
        freshScript.webView = fixture.webView
        let freshInvocation = await fixture.handler.executeClientTool(params: fixture.params(), source: freshScript)
        XCTAssertEqual(freshInvocation, fixture.success)
        freshController.detachBrowserTools()
    }

    /// New Chat loads a new document in the same web view. The old chat's last state must not reach the input that binds
    /// for the first prompt: it would show the stop button and end that prompt's wide event before the answer arrives.
    @MainActor
    func testNewDocumentDoesNotHandTheOldChatsStateToTheNextPrompt() async throws {
        let fixture = BrowserToolsBridgeFixture(enabledFlags: [])
        defer { fixture.cleanUp() }
        let wideEvent = WideEventMock()
        let instrumentation = DefaultDuckAIWideEventInstrumentation(wideEvent: wideEvent, usageContextProvider: UsageContextProvider(),
                                                                    addressBarPosition: { nil })
        let scope = DuckAIWideEventFlowScope.contextual(UUID())
        let input = UnifiedToggleInputCoordinator(host: .contextualChat, isToggleEnabled: false,
                                                  preferences: StubInputPreferences(), toggleModeStorage: StubToggleModeStorage(),
                                                  duckAIWideEventInstrumentation: instrumentation, duckAIWideEventFlowScope: scope,
                                                  contextualStart: .expandedPreSubmit, featureFlagger: fixture.flags)
        let sut = makeAttachmentSubmissionController()
        let script = AIChatUserScript(handler: fixture.handler, debugSettings: AIChatDebugSettings(userDefault: fixture.defaults))
        sut.configureContentHandler(with: script)
        let webView = try XCTUnwrap(script.webView)
        input.bindToTab(script)
        fixture.handler.isAIChatPromoVisible = true
        _ = await fixture.handler.getResponseState(params: ["status": "streaming"], message: MockUserScriptMessage(name: "test", body: [:]))
        XCTAssertTrue(input.viewController.isGenerating)

        input.unbind()
        sut.webView(webView, didCommit: nil)
        instrumentation.submissionStarted(scope: scope, modelId: nil, userTier: .free, reasoningEffort: nil, entryPoint: .contextualChat,
                                          inputMode: .keyboard, fireMode: false, isFirstPrompt: true,
                                          frontendDeliveryPath: .contextualNativeInput, hasPageContext: false,
                                          toolsSelected: false, attachmentsSelected: false)
        input.bindToTab(script)
        XCTAssertFalse(input.viewController.isGenerating)
        XCTAssertNil(input.isAIChatPromoVisible)

        _ = await fixture.handler.getResponseState(params: ["status": "ready"], message: MockUserScriptMessage(name: "test", body: [:]))
        XCTAssertTrue(wideEvent.completions.isEmpty)
    }

    @MainActor
    func testSheetScrollInsetsFollowItsSiblingInputDuringLayout() async throws {
        guard #available(iOS 26, *) else { throw XCTSkip("Requires WebKit obscured content insets") }
        for usesLiquidGlass in [false, true] {
            let webController = makeAttachmentSubmissionController()
            webController.loadViewIfNeeded()
            let webView = try XCTUnwrap(webController.view.subviews.compactMap { $0 as? WKWebView }.first)
            guard webView.responds(to: #selector(setter: WKWebView.obscuredContentInsets)) else {
                throw XCTSkip("Runtime lacks obscured content insets")
            }
            let settings = MockAIChatSettingsProvider(aiChatURL: URL(string: "about:blank")!)
            let pixels = StubContextualModePixelHandler()
            let flagger = MockFeatureFlagger(enabledFeatureFlags: [.aiChatContextualFloatingInput])
            let floatingInputFeature = AIChatContextualFloatingInputFeature(featureFlagger: flagger)
            let host = AIChatContextualUTIHost(originatingURLPublisher: Empty<URL?, Never>().eraseToAnyPublisher(),
                                               initialAttachedContext: nil, hasActiveChat: { true },
                                               isAutoAttachEnabled: { false }, isFireTab: false,
                                               unifiedToggleInputFeature: MockUnifiedToggleInputFeatureProvider(isAvailable: true),
                                               floatingInputFeature: floatingInputFeature,
                                               featureFlagger: AppDependencyProvider.shared.featureFlagger)
            let state = AIChatContextualChatSessionState(aiChatSettings: settings, pixelHandler: pixels, featureFlagger: flagger,
                                                        floatingInputFeature: floatingInputFeature)
            state.restoreChat(with: settings.aiChatURL)
            let sheet = AIChatContextualSheetViewController(
                sessionState: state,
                aiChatSettings: settings, voiceSearchHelper: MockVoiceSearchHelper(),
                webViewControllerFactory: { webController }, pixelHandler: pixels, featureFlagger: flagger,
                persistentUTIHost: host, floatingInputFeature: floatingInputFeature, usesLiquidGlassHeader: usesLiquidGlass
            )
            let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 800))
            defer { window.isHidden = true }
            window.rootViewController = sheet
            window.makeKeyAndVisible()
            await withCheckedContinuation { continuation in
                DispatchQueue.main.async { continuation.resume() }
            }
            sheet.view.setNeedsLayout()
            sheet.view.layoutIfNeeded()
            webController.view.layoutIfNeeded()
            let header = try XCTUnwrap(sheet.view.subviews.first { $0.firstSubview(ofType: AIChatHeaderGlassPill.self) != nil })
            let content = try XCTUnwrap(webController.view.superview)
            let headerIndex = try XCTUnwrap(sheet.view.subviews.firstIndex(of: header))
            let contentIndex = try XCTUnwrap(sheet.view.subviews.firstIndex(of: content))
            XCTAssertEqual(headerIndex > contentIndex, usesLiquidGlass)
            let editHeader = try XCTUnwrap(sheet.view.firstSubview(ofType: AIChatEditHeaderView.self))
            let cancelPill = try XCTUnwrap(editHeader.firstSubview(ofType: AIChatHeaderGlassPill.self))
            let glass = try XCTUnwrap(cancelPill.firstSubview(ofType: UIVisualEffectView.self))
            XCTAssertEqual(cancelPill.layer.shadowOpacity, usesLiquidGlass ? 0 : 0.16)
            XCTAssertEqual(glass.clipsToBounds, !usesLiquidGlass)
            let input = host.mount(in: sheet)
            let restingInset = webView.obscuredContentInsets.bottom
            if usesLiquidGlass { XCTAssertGreaterThan(restingInset, 0) }
            XCTAssertEqual(restingInset, usesLiquidGlass ? webController.view.bounds.maxY - input.convert(.zero, to: webController.view).y : 0,
                           accuracy: 0.5)

            input.transform = CGAffineTransform(translationX: 0, y: -120)
            sheet.view.setNeedsLayout()
            sheet.view.layoutIfNeeded()
            XCTAssertEqual(webView.obscuredContentInsets.bottom, restingInset + (usesLiquidGlass ? 120 : 0), accuracy: 0.5)
        }
    }

    @MainActor
    func testNativeQuickActionsEndAboveInputUntilConversationIsVisible() async throws {
        for usesLiquidGlass in [false, true] {
            let webController = makeAttachmentSubmissionController()
            let settings = MockAIChatSettingsProvider(aiChatURL: URL(string: "about:blank")!)
            let pixels = StubContextualModePixelHandler()
            let flagger = MockFeatureFlagger()
            let floatingInputFeature = AIChatContextualFloatingInputFeature(featureFlagger: flagger)
            let host = AIChatContextualUTIHost(originatingURLPublisher: Empty<URL?, Never>().eraseToAnyPublisher(),
                                             initialAttachedContext: nil, hasActiveChat: { false },
                                             isAutoAttachEnabled: { false }, isFireTab: false,
                                             unifiedToggleInputFeature: MockUnifiedToggleInputFeatureProvider(isAvailable: true),
                                             floatingInputFeature: floatingInputFeature,
                                             featureFlagger: AppDependencyProvider.shared.featureFlagger)
            let state = AIChatContextualChatSessionState(aiChatSettings: settings, pixelHandler: pixels, featureFlagger: flagger,
                                                        floatingInputFeature: floatingInputFeature)
            state.updateUnifiedToggleInputActive(true, isImmediateContextual: true)
            let sheet = AIChatContextualSheetViewController(
                sessionState: state,
                aiChatSettings: settings, voiceSearchHelper: MockVoiceSearchHelper(),
                webViewControllerFactory: { webController }, pixelHandler: pixels, featureFlagger: flagger,
                persistentUTIHost: host, floatingInputFeature: floatingInputFeature, usesLiquidGlassHeader: usesLiquidGlass
            )
            let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 800))
            defer { window.isHidden = true }
            window.rootViewController = sheet
            window.makeKeyAndVisible()
            await withCheckedContinuation { continuation in
                DispatchQueue.main.async { continuation.resume() }
            }
            sheet.view.layoutIfNeeded()
            let input = host.mount(in: sheet)
            let nativeInput = try XCTUnwrap(sheet.children.first { $0 is AIChatContextualInputViewController })
            XCTAssertEqual(nativeInput.view.convert(nativeInput.view.bounds, to: sheet.view).maxY, input.frame.minY, accuracy: 0.5)

            state.restoreChat(with: settings.aiChatURL)
            await withCheckedContinuation { continuation in
                DispatchQueue.main.async { continuation.resume() }
            }
            sheet.view.layoutIfNeeded()
            let extendsUnderInput = if #available(iOS 26, *) { usesLiquidGlass } else { false }
            XCTAssertEqual(webController.view.convert(webController.view.bounds, to: sheet.view).maxY,
                           extendsUnderInput ? sheet.view.bounds.maxY : input.frame.minY, accuracy: 0.5)
        }
    }

    @MainActor
    func testQueuedFirstPromptKeepsItsRequestUntilFrontendIsReady() async {
        let sut = makeAttachmentSubmissionController()
        let script = makeTestUserScript()
        let collected = expectation(description: "Captured request collected")
        var collectionCount = 0
        script.attachedTabContextsProvider = { XCTFail("Queued prompt must not read a later draft"); return nil }
        sut.submitPrompt("first", attachments: .none, modelId: nil, tools: nil, reasoningEffort: nil,
                         tabAttachmentRequest: .init(contexts: {
            collectionCount += 1
            collected.fulfill()
            return []
        }, didConsume: {}))
        sut.configureContentHandler(with: script)
        sut.webView(WKWebView(), didFinish: nil)
        XCTAssertEqual(collectionCount, 0)
        sut.markFrontendAsReady()
        await fulfillment(of: [collected], timeout: 1)
        XCTAssertEqual(collectionCount, 1)
        sut.cancelPendingTabAttachmentPrompt()
    }

    @MainActor
    func testCancelledQueuedPromptCannotCollectAfterReadiness() async {
        let sut = makeAttachmentSubmissionController()
        var cancelled = false
        sut.submitPrompt("first", attachments: .none, modelId: nil, tools: nil, reasoningEffort: nil,
                         tabAttachmentRequest: .init(contexts: { XCTFail("Cancelled prompt must not collect"); return [] },
                                                     didConsume: {}, cancel: { cancelled = true }))
        sut.cancelPendingTabAttachmentPrompt()
        XCTAssertTrue(cancelled)
        let script = makeTestUserScript()
        script.attachedTabContextsProvider = { XCTFail("Cancelled prompt must not read draft"); return nil }
        sut.configureContentHandler(with: script)
        sut.webView(WKWebView(), didFinish: nil)
        sut.markFrontendAsReady()
        await Task.yield()
    }

    @MainActor
    func testQueuedRequestIsReleasedOnControllerTeardown() async {
        var sut: AIChatContextualWebViewController? = makeAttachmentSubmissionController()
        let released = expectation(description: "Queued request released")
        sut?.submitPrompt("first", attachments: .none, modelId: nil, tools: nil, reasoningEffort: nil,
                          tabAttachmentRequest: .init(contexts: { XCTFail("Discarded request must not collect"); return [] },
                                                      didConsume: {}, cancel: { released.fulfill() }))
        sut = nil
        await fulfillment(of: [released], timeout: 1)
    }

    // MARK: - Suggestion id

    /// The user script reads the id only while a prompt is being sent, so a queued prompt has to carry it.
    @MainActor
    func testWhenARichSummaryIsQueuedBeforeTheFrontendIsReadyThenItIsDeliveredAsALocalTask() async {
        let harness = makeRecordingHarness()
        let delivered = expectation(description: "Summary delivered")
        harness.webView.onPrompt = { _ in delivered.fulfill() }

        harness.sut.submitting(suggestionId: "summarize-page") {
            harness.sut.submitPrompt("Summarize this page.", attachments: .none, modelId: nil, tools: nil, reasoningEffort: nil)
        }
        XCTAssertTrue(harness.webView.prompts.isEmpty)
        harness.sut.markFrontendAsReady()
        await fulfillment(of: [delivered], timeout: 1)

        XCTAssertEqual(harness.webView.suggestionIds, ["summarize-page"])
        XCTAssertEqual(harness.webView.localTasks, [.summarize])
        withExtendedLifetime(harness) {}
    }

    @MainActor
    func testWhenASimpleSummaryIsQueuedBeforeTheFrontendIsReadyThenItIsDeliveredAsALocalTask() async {
        let harness = makeRecordingHarness()
        let delivered = expectation(description: "Summary delivered")
        harness.webView.onPrompt = { _ in delivered.fulfill() }

        harness.sut.submitPrompt("Summarize this page.", suggestionId: "summarize-page")
        XCTAssertTrue(harness.webView.prompts.isEmpty)
        harness.sut.markFrontendAsReady()
        await fulfillment(of: [delivered], timeout: 1)

        XCTAssertEqual(harness.webView.suggestionIds, ["summarize-page"])
        XCTAssertEqual(harness.webView.localTasks, [.summarize])
        withExtendedLifetime(harness) {}
    }

    @MainActor
    func testWhenASimpleSummaryIsSubmittedAfterTheFrontendIsReadyThenItIsDeliveredAsALocalTask() async {
        let harness = makeRecordingHarness()
        harness.sut.markFrontendAsReady()
        let delivered = expectation(description: "Summary delivered")
        harness.webView.onPrompt = { _ in delivered.fulfill() }

        harness.sut.submitPrompt("Summarize this page.", suggestionId: "summarize-page")
        await fulfillment(of: [delivered], timeout: 1)

        XCTAssertEqual(harness.webView.suggestionIds, ["summarize-page"])
        XCTAssertEqual(harness.webView.localTasks, [.summarize])
        withExtendedLifetime(harness) {}
    }

    @MainActor
    func testWhenAnotherChipIsQueuedBeforeTheFrontendIsReadyThenItIsDeliveredWithItsId() async {
        let harness = makeRecordingHarness()
        let delivered = expectation(description: "Chip prompt delivered")
        harness.webView.onPrompt = { _ in delivered.fulfill() }

        harness.sut.submitting(suggestionId: "key-takeaways") {
            harness.sut.submitPrompt("What are the key takeaways?", attachments: .none, modelId: nil, tools: nil, reasoningEffort: nil)
        }
        harness.sut.markFrontendAsReady()
        await fulfillment(of: [delivered], timeout: 1)

        XCTAssertEqual(harness.webView.suggestionIds, ["key-takeaways"])
        XCTAssertEqual(harness.webView.localTasks, [nil])
        withExtendedLifetime(harness) {}
    }

    /// A summary leaves no id behind for the prompt that follows it, queued or not.
    @MainActor
    func testWhenAPromptFollowsASummaryThenItIsNotMarkedAsALocalTask() async {
        let harness = makeRecordingHarness()
        let summaryDelivered = expectation(description: "Summary delivered")
        harness.webView.onPrompt = { _ in summaryDelivered.fulfill() }
        harness.sut.submitting(suggestionId: "summarize-page") {
            harness.sut.submitPrompt("Summarize this page.", attachments: .none, modelId: nil, tools: nil, reasoningEffort: nil)
        }
        harness.sut.markFrontendAsReady()
        await fulfillment(of: [summaryDelivered], timeout: 1)

        let typedDelivered = expectation(description: "Typed prompt delivered")
        harness.webView.onPrompt = { _ in typedDelivered.fulfill() }
        harness.sut.submitPrompt("Summarize this page.", attachments: .none, modelId: nil, tools: nil, reasoningEffort: nil)
        await fulfillment(of: [typedDelivered], timeout: 1)

        XCTAssertEqual(harness.webView.suggestionIds, ["summarize-page", nil])
        XCTAssertEqual(harness.webView.localTasks, [.summarize, nil])
        withExtendedLifetime(harness) {}
    }

    @MainActor
    func testWhenATypedPromptIsQueuedBeforeTheFrontendIsReadyThenItIsNotMarkedAsALocalTask() async {
        let harness = makeRecordingHarness()
        let delivered = expectation(description: "Prompt delivered")
        harness.webView.onPrompt = { _ in delivered.fulfill() }

        harness.sut.submitPrompt("Summarize this page.", attachments: .none, modelId: nil, tools: nil, reasoningEffort: nil)
        harness.sut.markFrontendAsReady()
        await fulfillment(of: [delivered], timeout: 1)

        XCTAssertEqual(harness.webView.suggestionIds, [nil])
        XCTAssertEqual(harness.webView.localTasks, [nil])
        withExtendedLifetime(harness) {}
    }

    private struct RecordingHarness {
        let sut: AIChatContextualWebViewController
        let script: AIChatUserScript
        let webView: LocalTaskRecordingWebView
        let broker: UserScriptMessageBroker
    }

    @MainActor
    private func makeRecordingHarness() -> RecordingHarness {
        let sut = makeAttachmentSubmissionController()
        let script = makeTestUserScript()
        let webView = LocalTaskRecordingWebView()
        let broker = UserScriptMessageBroker(context: "aiChat", requiresRunInPageContentWorld: true)
        sut.configureContentHandler(with: script)
        script.with(broker: broker)
        script.webView = webView
        sut.webView(WKWebView(), didFinish: nil)
        return RecordingHarness(sut: sut, script: script, webView: webView, broker: broker)
    }

    @MainActor
    private func makeAttachmentSubmissionController(utiHost: AIChatContextualUTIHost? = nil) -> AIChatContextualWebViewController {
        AIChatContextualWebViewController(aiChatSettings: MockAIChatSettingsProvider(aiChatURL: URL(string: "about:blank")!),
                                          privacyConfigurationManager: MockPrivacyConfigurationManager(),
                                          contentBlockingAssetsPublisher: Empty().eraseToAnyPublisher(),
                                          featureDiscovery: MockFeatureDiscovery(), featureFlagger: MockFeatureFlagger(),
                                          unifiedToggleInputFeature: MockUnifiedToggleInputFeatureProvider(isAvailable: utiHost != nil),
                                          usageContextProvider: UsageContextProvider(),
                                          downloadHandler: StubDownloadHandler(), getPageContext: nil,
                                          pixelHandler: StubContextualModePixelHandler(),
                                          onboardingActivationRecorder: NullSubscriptionOnboardingActivationRecorder(),
                                          onboardingExperimentMetricStore: MockSubscriptionOnboardingExperimentMetricStore(),
                                          utiHostInstaller: { _ in utiHost })
    }

    @MainActor
    func testWhenTabContextIsPendingThenRichPromptDeliveryIsReportedOnlyAfterDispatch() async {
        for queued in [false, true] {
            await assertRichPromptDelivery(queued: queued, outcome: .dispatched)
        }
    }

    @MainActor
    func testWhenPendingTabContextSubmissionIsCancelledThenRichPromptDeliveryIsNotReported() async {
        for queued in [false, true] {
            await assertRichPromptDelivery(queued: queued, outcome: .cancelled)
        }
    }

    @MainActor
    func testWhenBridgeIsUnavailableThenRichPromptDeliveryIsNotReported() async {
        for queued in [false, true] {
            await assertRichPromptDelivery(queued: queued, outcome: .unavailableBridge)
        }
    }

    private enum SubmissionOutcome {
        case dispatched, cancelled, unavailableBridge
    }

    @MainActor
    private func assertRichPromptDelivery(queued: Bool, outcome: SubmissionOutcome,
                                          file: StaticString = #filePath, line: UInt = #line) async {
        let instrumentation = MockDuckAIWideEventInstrumentation()
        let host = AIChatContextualUTIHost(originatingURLPublisher: Empty<URL?, Never>().eraseToAnyPublisher(),
                                           initialAttachedContext: nil, hasActiveChat: { true },
                                           isAutoAttachEnabled: { false }, isFireTab: false,
                                           duckAIWideEventInstrumentation: instrumentation,
                                           featureFlagger: AppDependencyProvider.shared.featureFlagger)
        let sut = makeAttachmentSubmissionController(utiHost: host)
        sut.loadViewIfNeeded()
        let script = makeTestUserScript()
        let broker = UserScriptMessageBroker(context: "test", requiresRunInPageContentWorld: true)
        script.with(broker: broker)
        sut.configureContentHandler(with: script)
        sut.webView(WKWebView(), didFinish: nil)
        if !queued {
            sut.markFrontendAsReady()
        }

        let collecting = expectation(description: "Collecting tab context")
        let finished = expectation(description: "Pending submission finished")
        if outcome == .cancelled {
            finished.isInverted = true
            instrumentation.onPromptDeliveryUpdated = { didSendBridgeMessage in
                if didSendBridgeMessage == true { finished.fulfill() }
            }
        }
        var continuation: CheckedContinuation<[AIChatPageContextData], Never>?
        var consumed = false
        let request = MultiTabAttachmentRequest(contexts: {
            await withCheckedContinuation {
                continuation = $0
                collecting.fulfill()
            }
        }, didConsume: { consumed = true }, cancel: {
            // Cancellation also releases the request before its suspended task finishes.
            if outcome != .cancelled { finished.fulfill() }
        })
        sut.submitPrompt("prompt", attachments: .none, modelId: nil, tools: nil,
                         reasoningEffort: nil, tabAttachmentRequest: request)
        if queued {
            XCTAssertEqual(instrumentation.promptDeliveryUpdates.count, 1, file: file, line: line)
            XCTAssertEqual(instrumentation.promptDeliveryUpdates.first?.wasQueued, true, file: file, line: line)
            XCTAssertNil(instrumentation.promptDeliveryUpdates.first?.didSendBridgeMessage, file: file, line: line)
            sut.markFrontendAsReady()
        }
        await fulfillment(of: [collecting], timeout: 1)
        XCTAssertEqual(instrumentation.promptDeliveryUpdates.count, queued ? 1 : 0, file: file, line: line)

        switch outcome {
        case .dispatched: break
        case .cancelled: sut.cancelPendingTabAttachmentPrompt()
        case .unavailableBridge: script.broker = nil
        }
        continuation?.resume(returning: [])
        await fulfillment(of: [finished], timeout: outcome == .cancelled ? 0.1 : 1)

        let dispatched = outcome == .dispatched
        XCTAssertEqual(consumed, dispatched, file: file, line: line)
        XCTAssertEqual(instrumentation.promptDeliveryUpdates.count, (queued ? 1 : 0) + (dispatched ? 1 : 0), file: file, line: line)
        if dispatched {
            XCTAssertEqual(instrumentation.promptDeliveryUpdates.last?.didSendBridgeMessage, true, file: file, line: line)
            XCTAssertEqual(instrumentation.promptDeliveryUpdates.last?.wasQueued, queued ? nil : false, file: file, line: line)
        }
        withExtendedLifetime(broker) {}
    }

    // MARK: - Tests

    @MainActor
    func testWhenFrontendReadinessIsMarkedThenWaitingSucceeds() async {
        let readinessGate = AIChatFrontendReadinessGate()
        let resultTask = await makePendingReadinessTask(for: readinessGate)

        readinessGate.markReady()

        let result = await resultTask.value
        XCTAssertTrue(result)
    }

    @MainActor
    func testWhenFrontendIsAlreadyReadyThenWaitingSucceedsImmediately() async {
        let readinessGate = AIChatFrontendReadinessGate()
        readinessGate.markReady()

        let result = await readinessGate.waitUntilReady(timeout: 0)

        XCTAssertTrue(result)
    }

    @MainActor
    func testWhenFrontendReadinessIsResetThenPendingWaitFails() async {
        let readinessGate = AIChatFrontendReadinessGate()
        let resultTask = await makePendingReadinessTask(for: readinessGate)

        readinessGate.reset()

        let result = await resultTask.value
        XCTAssertFalse(result)
    }

    @MainActor
    func testWhenFrontendReadinessWaitIsCancelledThenReplacementCanSucceed() async {
        let readinessGate = AIChatFrontendReadinessGate()
        let cancelledTask = await makePendingReadinessTask(for: readinessGate)

        cancelledTask.cancel()
        let replacementTask = await makePendingReadinessTask(for: readinessGate)
        readinessGate.markReady()

        let cancelledResult = await cancelledTask.value
        let replacementResult = await replacementTask.value
        XCTAssertFalse(cancelledResult)
        XCTAssertTrue(replacementResult)
    }

    @MainActor
    func testWhenFrontendReadinessTimesOutThenWaitingFails() async {
        let readinessGate = AIChatFrontendReadinessGate()

        let result = await readinessGate.waitUntilReady(timeout: 0)

        XCTAssertFalse(result)
    }

    @MainActor
    private func makePendingReadinessTask(for readinessGate: AIChatFrontendReadinessGate) async -> Task<Bool, Never> {
        let readinessWaitStarted = expectation(description: "Frontend readiness wait started")
        let resultTask = Task { @MainActor in
            await readinessGate.waitUntilReady(timeout: 1) {
                readinessWaitStarted.fulfill()
            }
        }
        await fulfillment(of: [readinessWaitStarted], timeout: 1)
        return resultTask
    }

    @MainActor
    func testWebViewUsesCustomUserAgent() {
        let expectedURL = URL(string: "https://duck.ai/chat")!
        let stubUserAgent = StubUserAgentManager(stubbedUserAgent: "ddg_ios/7.100.0 (com.duckduckgo; iOS 17.0)")

        let sut = AIChatContextualWebViewController(
            aiChatSettings: MockAIChatSettingsProvider(aiChatURL: expectedURL),
            privacyConfigurationManager: MockPrivacyConfigurationManager(),
            contentBlockingAssetsPublisher: Empty().eraseToAnyPublisher(),
            featureDiscovery: MockFeatureDiscovery(),
            featureFlagger: MockFeatureFlagger(),
            usageContextProvider: UsageContextProvider(),
            downloadHandler: StubDownloadHandler(),
            getPageContext: nil,
            pixelHandler: StubContextualModePixelHandler(),
            userAgentManager: stubUserAgent,
            onboardingActivationRecorder: NullSubscriptionOnboardingActivationRecorder(),
            onboardingExperimentMetricStore: MockSubscriptionOnboardingExperimentMetricStore()
        )

        sut.loadViewIfNeeded()

        let webView = sut.view.firstSubview(ofType: WKWebView.self)
        XCTAssertNotNil(webView)
        XCTAssertEqual(webView?.customUserAgent, "ddg_ios/7.100.0 (com.duckduckgo; iOS 17.0)")
        XCTAssertEqual(stubUserAgent.capturedURL, expectedURL)
        XCTAssertEqual(stubUserAgent.capturedIsDesktop, false)
    }

    @MainActor
    func testWebViewUsesDefaultUserAgentManagerWhenNoneProvided() {
        let sut = AIChatContextualWebViewController(
            aiChatSettings: MockAIChatSettingsProvider(),
            privacyConfigurationManager: MockPrivacyConfigurationManager(),
            contentBlockingAssetsPublisher: Empty().eraseToAnyPublisher(),
            featureDiscovery: MockFeatureDiscovery(),
            featureFlagger: MockFeatureFlagger(),
            usageContextProvider: UsageContextProvider(),
            downloadHandler: StubDownloadHandler(),
            getPageContext: nil,
            pixelHandler: StubContextualModePixelHandler(),
            onboardingActivationRecorder: NullSubscriptionOnboardingActivationRecorder(),
            onboardingExperimentMetricStore: MockSubscriptionOnboardingExperimentMetricStore()
        )

        sut.loadViewIfNeeded()

        let webView = sut.view.firstSubview(ofType: WKWebView.self)
        XCTAssertNotNil(webView)
        XCTAssertNotNil(webView?.customUserAgent)
        XCTAssertFalse(webView?.customUserAgent?.isEmpty ?? true)
    }

    @MainActor
    func testChatURLForLoadingWhenNativeInputUnavailableRemovesStaleNativeInputParameter() {
        let sut = AIChatContextualWebViewController(
            aiChatSettings: MockAIChatSettingsProvider(),
            privacyConfigurationManager: MockPrivacyConfigurationManager(),
            contentBlockingAssetsPublisher: Empty().eraseToAnyPublisher(),
            featureDiscovery: MockFeatureDiscovery(),
            featureFlagger: MockFeatureFlagger(),
            unifiedToggleInputFeature: MockUnifiedToggleInputFeatureProvider(isAvailable: false),
            usageContextProvider: UsageContextProvider(),
            downloadHandler: StubDownloadHandler(),
            getPageContext: nil,
            pixelHandler: StubContextualModePixelHandler(),
            onboardingActivationRecorder: NullSubscriptionOnboardingActivationRecorder(),
            onboardingExperimentMetricStore: MockSubscriptionOnboardingExperimentMetricStore()
        )
        let restoreURL = URL(string: "https://duck.ai/chat?native-input=true")!

        let url = sut.chatURLForLoading(restoreURL)

        XCTAssertEqual(url.absoluteString, "https://duck.ai/chat")
    }

    @MainActor
    func testChatURLForLoadingDoesNotRewriteNonDuckAIURL() {
        let sut = AIChatContextualWebViewController(
            aiChatSettings: MockAIChatSettingsProvider(),
            privacyConfigurationManager: MockPrivacyConfigurationManager(),
            contentBlockingAssetsPublisher: Empty().eraseToAnyPublisher(),
            featureDiscovery: MockFeatureDiscovery(),
            featureFlagger: MockFeatureFlagger(),
            unifiedToggleInputFeature: MockUnifiedToggleInputFeatureProvider(isAvailable: true),
            usageContextProvider: UsageContextProvider(),
            downloadHandler: StubDownloadHandler(),
            getPageContext: nil,
            pixelHandler: StubContextualModePixelHandler(),
            onboardingActivationRecorder: NullSubscriptionOnboardingActivationRecorder(),
            onboardingExperimentMetricStore: MockSubscriptionOnboardingExperimentMetricStore()
        )
        let url = URL(string: "https://example.com/path")!

        let result = sut.chatURLForLoading(url)

        XCTAssertEqual(result, url)
    }
}

// MARK: - Helpers

private extension UIView {
    func firstSubview<T: UIView>(ofType type: T.Type) -> T? {
        for subview in subviews {
            if let match = subview as? T {
                return match
            }
            if let match = subview.firstSubview(ofType: type) {
                return match
            }
        }
        return nil
    }
}

// MARK: - Stubs

private final class StubUserAgentManager: UserAgentManaging {
    let stubbedUserAgent: String
    var capturedURL: URL?
    var capturedIsDesktop: Bool?

    init(stubbedUserAgent: String) {
        self.stubbedUserAgent = stubbedUserAgent
    }

    func extractAndSetDefaultUserAgent() async throws -> String { stubbedUserAgent }
    func setDefaultUserAgent(_ userAgent: String) {}
    func userAgent(isDesktop: Bool) -> String { stubbedUserAgent }

    func userAgent(isDesktop: Bool, url: URL?) -> String {
        capturedIsDesktop = isDesktop
        capturedURL = url
        return stubbedUserAgent
    }

    func safariOnlyUserAgent(isDesktop: Bool) -> String {
        stubbedUserAgent
    }

    func update(request: inout URLRequest, isDesktop: Bool) {}
    func update(webView: WKWebView, isDesktop: Bool, url: URL?) {}

    var applicationNameForUserAgent: String { "" }
}

private final class LocalTaskRecordingWebView: WKWebView {
    private(set) var prompts: [AIChatNativePrompt] = []
    var onPrompt: ((AIChatNativePrompt) -> Void)?
    private let javaScriptContext = JSContext()!

    var suggestionIds: [String?] {
        prompts.map { prompt in
            guard case .query(let query) = prompt.tool else { return nil }
            return query.suggestionId
        }
    }

    var localTasks: [AIChatLocalModelTask?] {
        prompts.map { prompt in
            guard case .query(let query) = prompt.tool else { return nil }
            return query.localTask
        }
    }

    override func evaluateJavaScript(_ javaScriptString: String, completionHandler: (@MainActor @Sendable (Any?, Error?) -> Void)? = nil) {
        javaScriptContext.evaluateScript("""
            var capturedPrompt = null;
            var navigator = { duckduckgo: { messageHandlers: {
                submitAIChatNativePrompt: function(event) { capturedPrompt = event.params; }
            } } };
            """)
        javaScriptContext.evaluateScript(javaScriptString)
        if let error = javaScriptContext.exception {
            XCTFail("Bridge JavaScript failed: \(error)")
        }
        if let object = javaScriptContext.objectForKeyedSubscript("capturedPrompt")?.toDictionary() as? [String: Any] {
            do {
                let data = try JSONSerialization.data(withJSONObject: object)
                let prompt = try JSONDecoder().decode(AIChatNativePrompt.self, from: data)
                prompts.append(prompt)
                onPrompt?(prompt)
            } catch {
                XCTFail("Invalid native prompt: \(error)")
            }
        }
        completionHandler?(nil, nil)
    }
}

private final class StubInputPreferences: AIChatPreferencesPersisting {
    var selectedReasoningEffort: String?
    var selectedModelId: String?
    var selectedModelShortName: String?
    var selectedReasoningMode: AIChatReasoningMode?
    var selectedTool: AIChatRAGTool?
    var selectedModelIdPublisher: AnyPublisher<String?, Never> { Empty().eraseToAnyPublisher() }
    var selectedReasoningEffortPublisher: AnyPublisher<String?, Never> { Empty().eraseToAnyPublisher() }
}

private final class StubToggleModeStorage: ToggleModeStoring {
    func save(_ mode: TextEntryMode) {}
    func restore() -> TextEntryMode? { nil }
}

private final class StubDownloadHandler: NSObject, DownloadHandling {
    var onDownloadComplete: DownloadCompletionHandler?

    func download(_ download: WKDownload, decideDestinationUsing response: URLResponse, suggestedFilename: String) async -> URL? {
        return nil
    }
}

private final class StubContextualModePixelHandler: AIChatContextualModePixelFiring {
    func fireSheetOpened() {}
    func fireSheetDismissed(hadUnsubmittedSelections: Bool) {}
    func fireSessionRestored() {}
    func fireSheetOpenedOnDeletedChat() {}
    func fireSidebarOpened() {}
    func fireSidebarClosed() {}
    func firePromptDepth(_ bucket: AIChatContextualPromptDepthBucket) {}
    func firePageContextOfferShown(reason: AIChatContextualPageContextOfferReason) {}
    func firePageContextOfferAccepted(reason: AIChatContextualPageContextOfferReason) {}
    func fireSelectionAttached() {}
    func fireSelectionLimitReached() {}
    func fireSelectionRemoved() {}
    func firePromptSubmittedWithSelections(count: Int) {}
    func fireSelectionToolDeliveryTimedOut() {}
    func fireExpandButtonTapped() {}
    func fireHeaderTitleTapped() {}
    func fireNewChatButtonTapped() {}
    func fireQuickActionSummarizeSelected() {}
    func fireQuickActionAskAboutPageShown() {}
    func fireQuickActionAskAboutPageSelected() {}
    func fireAskAboutPageSuggestionSelected(pageType: SuggestionsPageType) {}
    func fireSuggestionSelected(suggestionId: String, pageType: SuggestionsPageType) {}
    func fireSuggestionsViewed(isSmart: Bool,
                               pageType: SuggestionsPageType,
                               scope: ResolvePageSuggestionsInput.Scope,
                               surface: AIChatContextualSuggestionsSurface) {}
    func fireSuggestionsContextCollectionTimedOut() {}
    func fireRecentChatsMenuDisplayed() {}
    func fireRecentChatSelected() {}
    func fireViewAllChatsTapped() {}
    func fireFireButtonTapped() {}
    func fireFireButtonConfirmed() {}
    func fireAddressBarMenuShown(context: DuckAIMenuContext) {}
    func fireAddressBarMenuNewChatSelected(context: DuckAIMenuContext) {}
    func fireAddressBarMenuAskAboutPageSelected(context: DuckAIMenuContext) {}
    func fireAddressBarMenuAskAboutSearchSelected(context: DuckAIMenuContext) {}
    func fireAddressBarMenuRecentChatsSelected(context: DuckAIMenuContext) {}
    func fireFloatingInputDismissedWithoutSubmission(hadUnsubmittedSelections: Bool) {}
    func fireFloatingInputPromotedToSheet() {}
    func firePageContextAutoAttached() {}
    func firePageContextUpdatedOnNavigation(url: String) {}
    func firePageContextManuallyAttachedNative() {}
    func firePageContextManuallyAttachedFrontend() {}
    func firePageContextRemovedNative() {}
    func firePageContextRemovedFrontend() {}
    func firePageContextCollectionEmpty() {}
    func fireTabAttachmentCollectionWaitTimedOut(reason: MultiTabCollectionWaitTimeoutPixel.Reason) {}
    func firePageContextCollectionUnavailable() {}
    func firePromptSubmittedWithContext() {}
    func firePromptSubmittedWithoutContext() {}
    func beginManualAttach() {}
    func endManualAttach() {}
    var isManualAttachInProgress: Bool { false }
    func reset() {}
}
