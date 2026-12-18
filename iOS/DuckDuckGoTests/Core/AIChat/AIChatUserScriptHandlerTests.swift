//
//  AIChatUserScriptHandlerTests.swift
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


import Combine
import Common
import FoundationExtensions
import FeatureFlags_iOS
import Core
import JavaScriptCore
import DDGSync
import XCTest
@testable import DuckDuckGo
import UserScript
import WebKit
@testable import AIChat
import AIChatTestingUtilities
@_spi(Testing) import PixelKit

// swiftlint:disable inclusive_language
@MainActor
class AIChatUserScriptHandlerTests: XCTestCase {
    var aiChatUserScriptHandler: AIChatUserScriptHandler!
    var mockFeatureFlagger: MockFeatureFlagger!
    var mockPayloadHandler: AIChatPayloadHandler!
    var mockAIChatSyncHandler: MockAIChatSyncHandling!
    var mockBonusHandler: MockAIChatBonusHandling!
    var mockAIChatContextualModeFeature: MockAIChatContextualModeFeatureProviding!
    var mockUnifiedToggleInputFeature: MockUnifiedToggleInputFeatureProvider!
    var mockIPadDuckAIControlsFeature: MockIPadDuckAIControlsFeatureProvider!
    private var mockUserScriptErrorEventMapper: CapturingAIChatUserScriptErrorEventMapper!
    private var mockUserDefaults: UserDefaults!
    private var pixelKitMock: PixelKitMock!

    private static let bonusPayload = AIChatBonusRecordPayload(
        record: AIChatBonusRecord(campaignName: "launch", bonusId: "8a7b9c1d-2e3f-4a5b-8c6d-7e8f9a0b1c2d"),
        isNewInstall: true,
        aiChatEnabled: true
    )

    private var mockSuiteName: String {
        String(describing: self)
    }

    override func setUp() {
        super.setUp()
        mockFeatureFlagger = MockFeatureFlagger(enabledFeatureFlags: [])
        mockPayloadHandler = AIChatPayloadHandler()
        mockAIChatSyncHandler = MockAIChatSyncHandling()
        mockBonusHandler = MockAIChatBonusHandling()
        MockDevicePlatform.isIphone = false
        mockAIChatContextualModeFeature = MockAIChatContextualModeFeatureProviding()
        mockUnifiedToggleInputFeature = MockUnifiedToggleInputFeatureProvider()
        mockIPadDuckAIControlsFeature = MockIPadDuckAIControlsFeatureProvider()
        mockUserScriptErrorEventMapper = CapturingAIChatUserScriptErrorEventMapper()
        pixelKitMock = PixelKitMock()

        mockUserDefaults = UserDefaults(suiteName: mockSuiteName)
        mockUserDefaults.removePersistentDomain(forName: mockSuiteName)

        aiChatUserScriptHandler = makeAIChatUserScriptHandler()
        aiChatUserScriptHandler.setPayloadHandler(mockPayloadHandler)
    }

    override func tearDown() {
        aiChatUserScriptHandler = nil
        mockFeatureFlagger = nil
        mockPayloadHandler = nil
        mockAIChatSyncHandler = nil
        mockBonusHandler = nil
        mockAIChatContextualModeFeature = nil
        mockUnifiedToggleInputFeature = nil
        mockIPadDuckAIControlsFeature = nil
        mockUserScriptErrorEventMapper = nil
        pixelKitMock = nil
        super.tearDown()
    }

    func testScrollInsetsKeepClearanceAfterNewMessagesAreAppended() async throws {
        let (webView, window) = await makeChatScrollFixture()
        defer { window.isHidden = true }
        for bottomInset in [94.0, 180.0, 94.0] {
            DuckAIChatScrollInsetStyler.apply(UIEdgeInsets(top: 0, left: 0, bottom: bottomInset, right: 0), to: webView)
            let result = try await webView.callAsyncJavaScript("""
            const chat = document.getElementById('chat');
            const message = document.createElement('article');
            message.textContent = 'Another long response';
            chat.appendChild(message);
            await new Promise(resolve => requestAnimationFrame(() => requestAnimationFrame(resolve)));
            chat.scrollTop = chat.scrollHeight;
            const spacer = window.__ddgNativeScrollInsets.spacer;
            return {
                spacerIsLast: chat.lastElementChild === spacer,
                clearance: chat.getBoundingClientRect().bottom - message.getBoundingClientRect().bottom,
                spacerCount: [...chat.children].filter(child => child.getAttribute('aria-hidden') === 'true').length
            };
            """, arguments: [:], in: nil, contentWorld: .page)
            let metrics = try XCTUnwrap(result as? [String: Any])
            XCTAssertEqual(metrics["spacerIsLast"] as? Bool, true)
            XCTAssertEqual(try XCTUnwrap(metrics["clearance"] as? Double), bottomInset, accuracy: 0.5)
            XCTAssertEqual(metrics["spacerCount"] as? Int, 1)
        }

        let clearanceAfterResize = try await webView.callAsyncJavaScript("""
        const chat = document.getElementById('chat');
        const settle = () => new Promise(resolve => requestAnimationFrame(() => requestAnimationFrame(() => requestAnimationFrame(resolve))));
        for (const message of chat.querySelectorAll('article')) message.style.minHeight = '40px';
        await settle();
        const lastMessage = window.__ddgNativeScrollInsets.spacer.previousElementSibling;
        lastMessage.style.minHeight = '1200px';
        await settle();
        chat.scrollTop = chat.scrollHeight;
        return chat.getBoundingClientRect().bottom - lastMessage.getBoundingClientRect().bottom;
        """, arguments: [:], in: nil, contentWorld: .page)
        XCTAssertEqual(try XCTUnwrap(clearanceAfterResize as? Double), 94, accuracy: 0.5)

        let viewportClearance = try await webView.callAsyncJavaScript("""
        const chat = document.getElementById('chat');
        chat.style.height = '800px';
        await new Promise(resolve => requestAnimationFrame(() => requestAnimationFrame(() => requestAnimationFrame(resolve))));
        chat.scrollTop = chat.scrollHeight;
        return innerHeight - window.__ddgNativeScrollInsets.spacer.previousElementSibling.getBoundingClientRect().bottom;
        """, arguments: [:], in: nil, contentWorld: .page)
        XCTAssertEqual(try XCTUnwrap(viewportClearance as? Double), 0, accuracy: 0.5)

        let extraSpaceForShortReply = try await webView.callAsyncJavaScript("""
        const lastMessage = window.__ddgNativeScrollInsets.spacer.previousElementSibling;
        lastMessage.innerHTML = '<div style="height: 40px">Short reply</div>';
        await new Promise(resolve => requestAnimationFrame(() => requestAnimationFrame(() => requestAnimationFrame(resolve))));
        return window.__ddgNativeScrollInsets.spacer.getBoundingClientRect().height;
        """, arguments: [:], in: nil, contentWorld: .page)
        XCTAssertEqual(try XCTUnwrap(extraSpaceForShortReply as? Double), 0)

        let clearanceAfterStreaming = try await webView.callAsyncJavaScript("""
        const chat = document.getElementById('chat');
        const content = window.__ddgNativeScrollInsets.spacer.previousElementSibling.lastElementChild;
        content.style.height = '1200px';
        await new Promise(resolve => requestAnimationFrame(() => requestAnimationFrame(() => requestAnimationFrame(resolve))));
        chat.scrollTop = chat.scrollHeight;
        return innerHeight - content.getBoundingClientRect().bottom;
        """, arguments: [:], in: nil, contentWorld: .page)
        XCTAssertEqual(try XCTUnwrap(clearanceAfterStreaming as? Double), 0, accuracy: 0.5)
    }

    func testScrollInsetsStayStableAcrossViewportAndOuterScrollChanges() async throws {
        guard #available(iOS 26, *) else { throw XCTSkip("Requires WebKit obscured content insets") }
        let (webView, window) = await makeChatScrollFixture(height: 600)
        defer { window.isHidden = true }
        guard webView.responds(to: #selector(setter: WKWebView.obscuredContentInsets)) else {
            throw XCTSkip("Runtime lacks obscured content insets")
        }
        _ = WebViewScrollViewInsetUpdater.beginManaging(webView.scrollView)

        for bottomInset in [94.0, 260.0, 94.0, 260.0, 94.0] {
            let insets = UIEdgeInsets(top: 80, left: 0, bottom: bottomInset, right: 0)
            WebViewScrollViewInsetUpdater.update(webView.scrollView, insets: insets, isFloatingUIEnabled: true)
            DuckAIChatScrollInsetStyler.apply(insets, to: webView)
            _ = try await webView.callAsyncJavaScript("return innerHeight;", arguments: [:], in: nil, contentWorld: .page)
            webView.obscuredContentInsets = insets
            let result = try await webView.callAsyncJavaScript("""
            await new Promise(resolve => requestAnimationFrame(() => requestAnimationFrame(() => requestAnimationFrame(resolve))));
            const state = window.__ddgNativeScrollInsets;
            state.target.scrollTop = state.target.scrollHeight;
            return {
                gap: innerHeight - state.content.getBoundingClientRect().bottom,
                viewport: innerHeight,
                overscroll: getComputedStyle(state.target).overscrollBehaviorY
            };
            """, arguments: [:], in: nil, contentWorld: .page)
            let metrics = try XCTUnwrap(result as? [String: Any])
            XCTAssertEqual(try XCTUnwrap(metrics["gap"] as? Double), 0, accuracy: 0.5)
            XCTAssertEqual(try XCTUnwrap(metrics["viewport"] as? Double), 600 - 80 - bottomInset, accuracy: 0.5)
            XCTAssertEqual(metrics["overscroll"] as? String, "contain")
        }

        let result = try await webView.callAsyncJavaScript("""
        const state = window.__ddgNativeScrollInsets;
        const height = state.spacer.getBoundingClientRect().height;
        window.scrollTo(0, 80);
        state.apply();
        return { outerOffset: scrollY, heightChange: state.spacer.getBoundingClientRect().height - height };
        """, arguments: [:], in: nil, contentWorld: .page)
        let metrics = try XCTUnwrap(result as? [String: Any])
        XCTAssertGreaterThan(try XCTUnwrap(metrics["outerOffset"] as? Double), 0)
        XCTAssertEqual(try XCTUnwrap(metrics["heightChange"] as? Double), 0, accuracy: 0.5)

        DuckAIChatScrollInsetStyler.apply(.zero, to: webView)
        let restored = try await webView.callAsyncJavaScript("""
        const state = window.__ddgNativeScrollInsets;
        return !state.spacer.isConnected && getComputedStyle(state.target).overscrollBehaviorY === 'auto';
        """, arguments: [:], in: nil, contentWorld: .page)
        XCTAssertEqual(restored as? Bool, true)
    }

    func testNonOverflowingChatsKeepContentVisibleAcrossKeyboardChanges() async throws {
        guard #available(iOS 26, *) else { throw XCTSkip("Requires WebKit obscured content insets") }
        let (webView, window) = await makeChatScrollFixture(height: 600)
        defer { window.isHidden = true }
        _ = WebViewScrollViewInsetUpdater.beginManaging(webView.scrollView)
        webView.scrollView.isScrollEnabled = false
        _ = try await webView.callAsyncJavaScript("""
        const style = document.createElement('style');
        style.textContent = '#chat::after { display: none; }';
        document.head.appendChild(style);
        const chat = document.getElementById('chat');
        chat.style.gap = '0';
        chat.style.justifyContent = 'normal';
        chat.innerHTML = '<article style="min-height:144px;margin-top:auto">Dax</article>'
            + '<footer style="height:108px;flex-shrink:0;margin-top:auto">Privacy notice</footer>';
        """, arguments: [:], in: nil, contentWorld: .page)

        for bottom in [94.0, 260.0, 94.0, 260.0, 94.0] {
            let insets = UIEdgeInsets(top: 80, left: 0, bottom: bottom, right: 0)
            WebViewScrollViewInsetUpdater.update(webView.scrollView, insets: insets, isFloatingUIEnabled: true)
            webView.obscuredContentInsets = insets
            DuckAIChatScrollInsetStyler.apply(insets, to: webView)
            let result = try await webView.callAsyncJavaScript("""
            const chat = document.getElementById('chat');
            const deadline = performance.now() + 1000;
            while (performance.now() < deadline) {
                await new Promise(resolve => requestAnimationFrame(resolve));
                if (Math.abs(innerHeight - expectedHeight) < 0.5
                    && Math.abs(chat.querySelector('footer').getBoundingClientRect().bottom - expectedHeight) < 0.5) break;
            }
            return { hasTarget: window.__ddgNativeScrollInsets.target === chat,
                range: chat.scrollHeight - chat.clientHeight,
                logoTop: chat.firstElementChild.getBoundingClientRect().top,
                footerBottom: chat.querySelector('footer').getBoundingClientRect().bottom,
                viewport: innerHeight };
            """, arguments: ["expectedHeight": 600 - 80 - bottom], in: nil, contentWorld: .page)
            let metrics = try XCTUnwrap(result as? [String: Any])
            XCTAssertEqual(metrics["hasTarget"] as? Bool, true)
            XCTAssertEqual(try XCTUnwrap(metrics["range"] as? Double), 0, accuracy: 0.5)
            XCTAssertGreaterThanOrEqual(try XCTUnwrap(metrics["logoTop"] as? Double), 0)
            XCTAssertEqual(try XCTUnwrap(metrics["footerBottom"] as? Double), try XCTUnwrap(metrics["viewport"] as? Double), accuracy: 0.5)
        }

        _ = try await webView.callAsyncJavaScript("""
        document.getElementById('chat').innerHTML = '<article style="min-height:420px">Short conversation</article>';
        """, arguments: [:], in: nil, contentWorld: .page)
        let insets = UIEdgeInsets(top: 80, left: 0, bottom: 260, right: 0)
        WebViewScrollViewInsetUpdater.update(webView.scrollView, insets: insets, isFloatingUIEnabled: true)
        webView.obscuredContentInsets = insets
        DuckAIChatScrollInsetStyler.apply(insets, to: webView)
        let result = try await webView.callAsyncJavaScript("""
        await new Promise(resolve => requestAnimationFrame(() => requestAnimationFrame(() => requestAnimationFrame(resolve))));
        const chat = document.getElementById('chat');
        chat.scrollTop = chat.scrollHeight;
        return chat.querySelector('article').getBoundingClientRect().bottom - innerHeight;
        """, arguments: [:], in: nil, contentWorld: .page)
        XCTAssertEqual(try XCTUnwrap(result as? Double), 0, accuracy: 0.5)
    }

    func testCenteredWelcomeSettlesAboveKeyboardAfterConversationReset() async throws {
        guard #available(iOS 26, *) else { throw XCTSkip("Requires WebKit obscured content insets") }
        let (webView, window) = await makeChatScrollFixture(height: 600)
        defer { window.isHidden = true }
        _ = WebViewScrollViewInsetUpdater.beginManaging(webView.scrollView)
        webView.scrollView.isScrollEnabled = false
        let insets = UIEdgeInsets(top: 80, left: 0, bottom: 260, right: 0)
        WebViewScrollViewInsetUpdater.update(webView.scrollView, insets: insets, isFloatingUIEnabled: true)
        webView.obscuredContentInsets = insets
        DuckAIChatScrollInsetStyler.apply(insets, to: webView)
        _ = try await webView.callAsyncJavaScript("""
        const style = document.createElement('style');
        style.textContent = '#chat::after { display: none; }';
        document.head.appendChild(style);
        const chat = document.getElementById('chat');
        chat.style.gap = '0';
        chat.style.justifyContent = 'normal';
        chat.innerHTML = '<article style="margin-block:auto;min-height:236px;flex-shrink:0">'
            + '<div style="height:144px">Dax</div><div style="height:72px;margin-top:20px">Suggestions</div></article>';
        """, arguments: [:], in: nil, contentWorld: .page)

        for bottom in [260.0, 94.0, 260.0, 94.0] {
            let insets = UIEdgeInsets(top: 80, left: 0, bottom: bottom, right: 0)
            WebViewScrollViewInsetUpdater.update(webView.scrollView, insets: insets, isFloatingUIEnabled: true)
            webView.obscuredContentInsets = insets
            DuckAIChatScrollInsetStyler.apply(insets, to: webView)
            let result = try await webView.callAsyncJavaScript("""
            const chat = document.getElementById('chat');
            const deadline = performance.now() + 1000;
            while (performance.now() < deadline) {
                await new Promise(resolve => requestAnimationFrame(resolve));
                if (Math.abs(innerHeight - expectedHeight) < 0.5
                    && chat.querySelector('article').getBoundingClientRect().bottom <= innerHeight + 0.5) break;
            }
            chat.scrollTop = chat.scrollHeight;
            return { offset: chat.scrollTop, top: chat.querySelector('article').getBoundingClientRect().top,
                bottom: chat.querySelector('article').getBoundingClientRect().bottom, viewport: innerHeight };
            """, arguments: ["expectedHeight": 600 - 80 - bottom], in: nil, contentWorld: .page)
            let metrics = try XCTUnwrap(result as? [String: Any])
            XCTAssertEqual(try XCTUnwrap(metrics["offset"] as? Double), 0, accuracy: 0.5)
            XCTAssertGreaterThanOrEqual(try XCTUnwrap(metrics["top"] as? Double), 0)
            XCTAssertLessThanOrEqual(try XCTUnwrap(metrics["bottom"] as? Double), try XCTUnwrap(metrics["viewport"] as? Double) + 0.5)
        }
    }

    func testScrollInsetsUseConversationInsteadOfTallNestedAnswer() async throws {
        let (webView, window) = await makeChatScrollFixture(height: 600)
        defer { window.isHidden = true }
        _ = try await webView.callAsyncJavaScript("""
        document.querySelector('article').innerHTML = '<div style="overflow-y:auto;height:1200px">Long answer</div>';
        """, arguments: [:], in: nil, contentWorld: .page)
        DuckAIChatScrollInsetStyler.apply(UIEdgeInsets(top: 80, left: 0, bottom: 260, right: 0), to: webView)
        let result = try await webView.callAsyncJavaScript("""
        await new Promise(resolve => requestAnimationFrame(() => requestAnimationFrame(() => requestAnimationFrame(resolve))));
        const chat = document.getElementById('chat');
        const state = window.__ddgNativeScrollInsets;
        return { targetIsConversation: state.target === chat, spacerInConversation: state.spacer.parentElement === chat,
            spacerHeight: state.spacer.getBoundingClientRect().height };
        """, arguments: [:], in: nil, contentWorld: .page)
        let metrics = try XCTUnwrap(result as? [String: Any])
        XCTAssertEqual(metrics["targetIsConversation"] as? Bool, true)
        XCTAssertEqual(metrics["spacerInConversation"] as? Bool, true)
        XCTAssertLessThanOrEqual(try XCTUnwrap(metrics["spacerHeight"] as? Double), 260)
    }

    // MARK: - Shared chat scroller

    private func isAtBottom(_ webView: WKWebView) async throws -> Bool? {
        try await webView.callAsyncJavaScript("return \(DuckAIChatScroller.isAtBottomExpression);",
                                              arguments: [:], in: nil, contentWorld: .page) as? Bool
    }

    func testChatScrollerFindsAConversationTallerThanTheViewport() async throws {
        let (webView, window) = await makeChatScrollFixture(height: 800)
        defer { window.isHidden = true }
        let found = try await webView.callAsyncJavaScript("""
        return \(DuckAIChatScroller.expression) === document.getElementById('chat');
        """, arguments: [:], in: nil, contentWorld: .page)
        XCTAssertEqual(found as? Bool, true)
    }

    func testChatScrollerSkipsANonScrollingWrapperInsideTheConversation() async throws {
        let (webView, window) = await makeChatScrollFixture()
        defer { window.isHidden = true }
        let found = try await webView.callAsyncJavaScript("""
        document.querySelector('article').innerHTML = '<div style="overflow-y:auto;height:1286px">Opened from Recent chats</div>';
        return \(DuckAIChatScroller.expression) === document.getElementById('chat');
        """, arguments: [:], in: nil, contentWorld: .page)
        XCTAssertEqual(found as? Bool, true)
    }

    func testChatScrollerIsSharedWithTheScrollInsetStyler() async throws {
        let (webView, window) = await makeChatScrollFixture()
        defer { window.isHidden = true }
        DuckAIChatScrollInsetStyler.apply(UIEdgeInsets(top: 0, left: 0, bottom: 94, right: 0), to: webView)
        let shared = try await webView.callAsyncJavaScript("""
        return window.__ddgNativeScrollInsets.target === \(DuckAIChatScroller.expression);
        """, arguments: [:], in: nil, contentWorld: .page)
        XCTAssertEqual(shared as? Bool, true)
    }

    func testChatScrollerFindsTheNewConversationOnceTheOldOneLeavesThePage() async throws {
        let (webView, window) = await makeChatScrollFixture()
        defer { window.isHidden = true }
        let found = try await webView.callAsyncJavaScript("""
        const first = \(DuckAIChatScroller.expression);
        first.remove();
        const next = document.createElement('div');
        next.id = 'next';
        next.style.cssText = 'height: 500px; overflow-y: auto;';
        document.body.appendChild(next);
        return { first: first !== null, next: \(DuckAIChatScroller.expression) === next };
        """, arguments: [:], in: nil, contentWorld: .page)
        let result = try XCTUnwrap(found as? [String: Bool])
        XCTAssertEqual(result["first"], true)
        XCTAssertEqual(result["next"], true)
    }

    func testChatScrollerFindsTheVisibleConversationWhenThePageHidesTheOldOne() async throws {
        let (webView, window) = await makeChatScrollFixture()
        defer { window.isHidden = true }
        let found = try await webView.callAsyncJavaScript("""
        const first = \(DuckAIChatScroller.expression);
        first.style.display = 'none';
        const next = document.createElement('div');
        next.style.cssText = 'height: 500px; overflow-y: auto;';
        next.innerHTML = '<article>Visible conversation</article>';
        document.body.appendChild(next);
        return { next: \(DuckAIChatScroller.expression) === next, atBottom: \(DuckAIChatScroller.isAtBottomExpression) };
        """, arguments: [:], in: nil, contentWorld: .page)
        let result = try XCTUnwrap(found as? [String: Bool])
        XCTAssertEqual(result["next"], true)
        XCTAssertEqual(result["atBottom"], false)
    }

    func testIsAtBottomFollowsTheConversationsScrollPosition() async throws {
        let (webView, window) = await makeChatScrollFixture()
        defer { window.isHidden = true }
        _ = try await webView.callAsyncJavaScript("document.getElementById('chat').scrollTop = 0;",
                                                  arguments: [:], in: nil, contentWorld: .page)
        let atTop = try await isAtBottom(webView)
        XCTAssertEqual(atTop, false)

        _ = try await webView.callAsyncJavaScript("const chat = document.getElementById('chat'); chat.scrollTop = chat.scrollHeight;",
                                                  arguments: [:], in: nil, contentWorld: .page)
        let atEnd = try await isAtBottom(webView)
        XCTAssertEqual(atEnd, true)
    }

    func testIsAtBottomCountsTheScrollInsetSpacer() async throws {
        let (webView, window) = await makeChatScrollFixture()
        defer { window.isHidden = true }
        DuckAIChatScrollInsetStyler.apply(UIEdgeInsets(top: 0, left: 0, bottom: 180, right: 0), to: webView)
        _ = try await webView.callAsyncJavaScript("""
        await new Promise(resolve => requestAnimationFrame(() => requestAnimationFrame(() => requestAnimationFrame(resolve))));
        const chat = document.getElementById('chat');
        chat.scrollTop = chat.scrollHeight - chat.clientHeight - window.__ddgNativeScrollInsets.spacer.getBoundingClientRect().height;
        """, arguments: [:], in: nil, contentWorld: .page)
        let lastReplyAtEdge = try await isAtBottom(webView)
        XCTAssertEqual(lastReplyAtEdge, false)

        _ = try await webView.callAsyncJavaScript("const chat = document.getElementById('chat'); chat.scrollTop = chat.scrollHeight;",
                                                  arguments: [:], in: nil, contentWorld: .page)
        let spacerShowing = try await isAtBottom(webView)
        XCTAssertEqual(spacerShowing, true)
    }

    func testIsAtBottomWhenAScrollStopsShortButTheEndIsAboveTheInset() async throws {
        let (webView, window) = await makeChatScrollFixture(height: 800)
        defer { window.isHidden = true }
        DuckAIChatScrollInsetStyler.apply(UIEdgeInsets(top: 0, left: 0, bottom: 40, right: 0), to: webView)
        let spare = try await webView.callAsyncJavaScript("""
        await new Promise(resolve => requestAnimationFrame(() => requestAnimationFrame(() => requestAnimationFrame(resolve))));
        const chat = document.getElementById('chat');
        const spare = window.__ddgNativeScrollInsets.spacer.getBoundingClientRect().height - 40;
        chat.scrollTop = chat.scrollHeight - chat.clientHeight - spare / 2;
        return spare;
        """, arguments: [:], in: nil, contentWorld: .page)
        XCTAssertGreaterThan(try XCTUnwrap(spare as? Double), 8)
        let stoppedShort = try await isAtBottom(webView)
        XCTAssertEqual(stoppedShort, true)
    }

    func testConversationAtItsEndStaysThereWhenTheSpacerGrows() async throws {
        let atBottom = try await isAtBottomAfterTheSpacerGrows(keepsEndInView: true)
        XCTAssertEqual(atBottom, true)
    }

    func testConversationAtItsEndIsLeftWhereItIsWhenNotKeptInView() async throws {
        let atBottom = try await isAtBottomAfterTheSpacerGrows(keepsEndInView: false)
        XCTAssertEqual(atBottom, false)
    }

    private func isAtBottomAfterTheSpacerGrows(keepsEndInView: Bool) async throws -> Bool? {
        let (webView, window) = await makeChatScrollFixture()
        defer { window.isHidden = true }
        _ = try await webView.callAsyncJavaScript("const chat = document.getElementById('chat'); chat.scrollTop = chat.scrollHeight;",
                                                  arguments: [:], in: nil, contentWorld: .page)
        DuckAIChatScrollInsetStyler.apply(UIEdgeInsets(top: 0, left: 0, bottom: 180, right: 0),
                                          keepsEndInView: keepsEndInView,
                                          to: webView)
        _ = try await webView.callAsyncJavaScript("""
        await new Promise(resolve => requestAnimationFrame(() => requestAnimationFrame(() => requestAnimationFrame(resolve))));
        """, arguments: [:], in: nil, contentWorld: .page)
        return try await isAtBottom(webView)
    }

    func testConversationNearItsEndIsNotPulledBackWhenTheSpacerIsUnchanged() async throws {
        let (webView, window) = await makeChatScrollFixture()
        defer { window.isHidden = true }
        let insets = UIEdgeInsets(top: 0, left: 0, bottom: 180, right: 0)
        DuckAIChatScrollInsetStyler.apply(insets, keepsEndInView: true, to: webView)
        let offset = try await webView.callAsyncJavaScript("""
        await new Promise(resolve => requestAnimationFrame(() => requestAnimationFrame(() => requestAnimationFrame(resolve))));
        const chat = document.getElementById('chat');
        chat.scrollTop = chat.scrollHeight - chat.clientHeight - 2;
        const leaving = chat.scrollTop;
        window.__ddgNativeScrollInsets.apply();
        return chat.scrollTop - leaving;
        """, arguments: [:], in: nil, contentWorld: .page)
        XCTAssertEqual(try XCTUnwrap(offset as? Double), 0, accuracy: 0.5)
    }

    func testConversationScrolledUpKeepsItsPlaceWhenTheSpacerGrows() async throws {
        let (webView, window) = await makeChatScrollFixture()
        defer { window.isHidden = true }
        _ = try await webView.callAsyncJavaScript("document.getElementById('chat').scrollTop = 100;",
                                                  arguments: [:], in: nil, contentWorld: .page)
        DuckAIChatScrollInsetStyler.apply(UIEdgeInsets(top: 0, left: 0, bottom: 180, right: 0), keepsEndInView: true, to: webView)
        let offset = try await webView.callAsyncJavaScript("""
        await new Promise(resolve => requestAnimationFrame(() => requestAnimationFrame(() => requestAnimationFrame(resolve))));
        return document.getElementById('chat').scrollTop;
        """, arguments: [:], in: nil, contentWorld: .page)
        XCTAssertEqual(try XCTUnwrap(offset as? Double), 100, accuracy: 0.5)
    }

    func testIsAtBottomForAShortConversationAndForNone() async throws {
        let (webView, window) = await makeChatScrollFixture()
        defer { window.isHidden = true }
        _ = try await webView.callAsyncJavaScript("document.querySelector('article').style.minHeight = '100px';",
                                                  arguments: [:], in: nil, contentWorld: .page)
        let short = try await isAtBottom(webView)
        XCTAssertEqual(short, true)

        _ = try await webView.callAsyncJavaScript("document.getElementById('chat').remove();",
                                                  arguments: [:], in: nil, contentWorld: .page)
        let none = try await isAtBottom(webView)
        XCTAssertEqual(none, false)
    }

    private func makeChatScrollFixture(height: CGFloat = 500) async -> (WKWebView, UIWindow) {
        let webView = WKWebView(frame: CGRect(x: 0, y: 0, width: 390, height: 600))
        let window = UIWindow(frame: webView.frame)
        window.rootViewController = UIViewController()
        window.rootViewController?.view.addSubview(webView)
        window.makeKeyAndVisible()
        let navigationDelegate = MockWKNavigationDelegate()
        let loaded = expectation(description: "Chat fixture loaded")
        navigationDelegate.didFinishNavigation = { _, _ in loaded.fulfill() }
        webView.navigationDelegate = navigationDelegate
        webView.loadHTMLString("""
        <meta name="viewport" content="width=device-width, initial-scale=1">
        <style>
            body { margin: 0; }
            #chat { height: \(height)px; overflow-y: auto; display: flex; flex-direction: column; gap: 12px; }
            #chat::after { content: ''; flex: 0 0 57px; }
            article { min-height: 1200px; flex-shrink: 0; }
        </style>
        <div id="chat"><article>Initial response</article></div>
        """, baseURL: URL(string: "https://duck.ai"))
        await fulfillment(of: [loaded], timeout: 10)
        return (webView, window)
    }

    private func makeAIChatUserScriptHandler(isNativeStorageBridgeAvailable: Bool = false,
                                             aiChatUserScriptErrorEventMapper: EventMapping<AIChatUserScriptErrorEvent>? = nil,
                                             attachmentPrivacyWebKeySource: DuckAiNativeStorageHandling? = nil,
                                             termsOfServiceWebRecordSource: DuckAiNativeStorageHandling? = nil,
                                             installDateProvider: @escaping () -> Date? = { nil },
                                             installTypeProvider: @escaping () -> AIChatInstallType = { .new }) -> AIChatUserScriptHandler {
        let experimentalAIChatManager = ExperimentalAIChatManager(featureFlagger: mockFeatureFlagger)
        return AIChatUserScriptHandler(
            experimentalAIChatManager: experimentalAIChatManager,
            syncHandler: mockAIChatSyncHandler,
            bonusHandler: mockBonusHandler,
            featureFlagger: mockFeatureFlagger,
            keyValueStore: mockUserDefaults,
            devicePlatform: MockDevicePlatform.self,
            aichatContextualModeFeature: mockAIChatContextualModeFeature,
            unifiedToggleInputFeature: mockUnifiedToggleInputFeature,
            iPadDuckAIControlsFeature: mockIPadDuckAIControlsFeature,
            aiChatUserScriptErrorEventMapper: aiChatUserScriptErrorEventMapper ?? AIChatUserScriptErrorEventMapper(),
            isNativeStorageBridgeAvailable: isNativeStorageBridgeAvailable,
            attachmentPrivacyDisplayStore: AttachmentPrivacyDisclosureStore(keyValueStore: mockUserDefaults),
            attachmentPrivacyWebKeySource: attachmentPrivacyWebKeySource,
            termsOfServiceWebRecordSource: termsOfServiceWebRecordSource,
            pixelFiring: pixelKitMock,
            installDateProvider: installDateProvider,
            installTypeProvider: installTypeProvider
        )
    }

    @MainActor
    func testAttachmentPrivacyIsIPadOnlyAndIndependentOfUnifiedInputFlag() async {
        let flagStates: [([FeatureFlag], Bool)] = [
            ([], false),
            ([.unifiedToggleInputAttachmentPrivacy], false),
            ([.aiChatAttachmentPrivacyIPad], true),
            ([.unifiedToggleInputAttachmentPrivacy, .aiChatAttachmentPrivacyIPad], true)
        ]
        let store = AttachmentPrivacyDisclosureStore(keyValueStore: mockUserDefaults)
        let message = MockUserScriptMessage(name: "test", body: [:])

        for isIphone in [false, true] {
            MockDevicePlatform.isIphone = isIphone
            for (flags, enabledOnIPad) in flagStates {
                store.reset()
                mockFeatureFlagger.enabledFeatureFlags = flags
                aiChatUserScriptHandler = makeAIChatUserScriptHandler()
                let expected = !isIphone && enabledOnIPad
                let config = aiChatUserScriptHandler.getAIChatNativeConfigValues(params: [:], message: message) as? AIChatNativeConfigValues
                let response = await aiChatUserScriptHandler.attachmentPrivacyShouldDisplay(
                    params: [:], message: message
                ) as? AttachmentPrivacyShouldDisplayResponse

                XCTAssertEqual(config?.supportsAttachmentPrivacyDisplay, expected, "iPhone: \(isIphone), flags: \(flags)")
                XCTAssertEqual(response?.show, expected, "iPhone: \(isIphone), flags: \(flags)")
                XCTAssertEqual(store.hasShown, expected)
            }
        }
    }

    @MainActor
    func testCustomizeResponsesInSettingsIsSentOnlyOnIPhoneWithSimplifiedPromptBox() throws {
        let message = MockUserScriptMessage(name: "test", body: [:])
        for isIphone in [true, false] {
            MockDevicePlatform.isIphone = isIphone
            for isFlagOn in [false, true] {
                mockFeatureFlagger.enabledFeatureFlags = isFlagOn ? [.unifiedToggleInputSimplifiedPromptBox] : []
                aiChatUserScriptHandler = makeAIChatUserScriptHandler()
                let config = try XCTUnwrap(aiChatUserScriptHandler.getAIChatNativeConfigValues(params: [:], message: message) as? AIChatNativeConfigValues)
                let json = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(config)) as? [String: Any])

                let value = json["supportsCustomizeResponsesInSettings"] as? Bool
                XCTAssertEqual(value, isIphone && isFlagOn ? true : nil, "iPhone: \(isIphone), flag: \(isFlagOn)")
            }
        }
    }

    @MainActor
    func testCustomizeResponsesInSettingsFollowsTheFlagWhenItChangesWhileTheAppRuns() throws {
        MockDevicePlatform.isIphone = true
        aiChatUserScriptHandler = makeAIChatUserScriptHandler()
        let message = MockUserScriptMessage(name: "test", body: [:])
        func sentValue() throws -> Bool? {
            let config = try XCTUnwrap(aiChatUserScriptHandler.getAIChatNativeConfigValues(params: [:], message: message) as? AIChatNativeConfigValues)
            let json = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(config)) as? [String: Any])
            return json["supportsCustomizeResponsesInSettings"] as? Bool
        }

        mockFeatureFlagger.enabledFeatureFlags = []
        XCTAssertNil(try sentValue())
        mockFeatureFlagger.enabledFeatureFlags = [.unifiedToggleInputSimplifiedPromptBox]
        XCTAssertEqual(try sentValue(), true, "The next config Duck.ai asks for carries the capability")
        mockFeatureFlagger.enabledFeatureFlags = []
        XCTAssertNil(try sentValue(), "Turning the flag off takes it out again")
    }

    @MainActor
    func testAIChatMessagesAreOnlyAcceptedFromHTTPSMainFrame() {
        let script = AIChatUserScript(handler: aiChatUserScriptHandler, debugSettings: MockAIChatDebugSettingsForTests())

        XCTAssertEqual(script.messageFramePolicy, .secureMainFrame)
    }

    @MainActor
    func testWhenDebugHostnameIsSetThenAIChatAcceptsHTTPMainFrame() {
        let debugSettings = MockAIChatDebugSettingsForTests()
        debugSettings.messagePolicyHostname = "localhost"

        let script = AIChatUserScript(handler: aiChatUserScriptHandler, debugSettings: debugSettings)

        XCTAssertEqual(script.messageFramePolicy, .mainFrame)
    }

    @MainActor
    func testPageContextIsOnlyAcceptedFromMainFrame() {
        XCTAssertEqual(PageContextUserScript().messageFramePolicy, .mainFrame)
    }

    @MainActor
    func testAttachmentPrivacyBridgeHandlerRemainsAbsentOnIPhone() {
        let script = AIChatUserScript(handler: aiChatUserScriptHandler,
                                     debugSettings: MockAIChatDebugSettingsForTests(),
                                     devicePlatform: MockDevicePlatform.self)
        for isIphone in [true, false] {
            MockDevicePlatform.isIphone = isIphone
            let handler = script.handler(forMethodNamed: AIChatUserScriptMessages.attachmentPrivacyShouldDisplay.rawValue)
            XCTAssertEqual(handler == nil, isIphone)
        }
    }

    @MainActor
    func testAttachmentPrivacyRechecksDeviceFlagWithoutConsumingDisabledRequests() async {
        let store = AttachmentPrivacyDisclosureStore(keyValueStore: mockUserDefaults)
        let message = MockUserScriptMessage(name: "test", body: [:])

        for enabled in [false, true, false] {
            mockFeatureFlagger.enabledFeatureFlags = enabled ? [.aiChatAttachmentPrivacyIPad] : [.unifiedToggleInputAttachmentPrivacy]
            let config = aiChatUserScriptHandler.getAIChatNativeConfigValues(params: [:], message: message) as? AIChatNativeConfigValues
            let response = await aiChatUserScriptHandler.attachmentPrivacyShouldDisplay(
                params: [:], message: message
            ) as? AttachmentPrivacyShouldDisplayResponse

            XCTAssertEqual(config?.supportsAttachmentPrivacyDisplay, enabled)
            XCTAssertEqual(response?.show, enabled)
            XCTAssertEqual(store.hasShown, enabled)
            if enabled {
                store.reset()
            }
        }
    }

    @MainActor
    func testAttachmentPrivacyMessageClaimsOnceAndReturnsShowResponse() async throws {
        mockFeatureFlagger.enabledFeatureFlags = [.aiChatAttachmentPrivacyIPad]
        let script = AIChatUserScript(handler: aiChatUserScriptHandler,
                                     debugSettings: MockAIChatDebugSettingsForTests(),
                                     devicePlatform: MockDevicePlatform.self)
        XCTAssertNotNil(script.handler(forMethodNamed: AIChatUserScriptMessages.attachmentPrivacyShouldDisplay.rawValue))
        let message = MockUserScriptMessage(name: "test", body: [:])
        let firstResponse = await aiChatUserScriptHandler.attachmentPrivacyShouldDisplay(params: [:], message: message)
        let first = try XCTUnwrap(firstResponse)
        let json = try JSONSerialization.jsonObject(with: JSONEncoder().encode(first)) as? [String: Bool]
        XCTAssertEqual(json, ["show": true])
        let second = await aiChatUserScriptHandler.attachmentPrivacyShouldDisplay(params: [:], message: message) as? AttachmentPrivacyShouldDisplayResponse
        XCTAssertEqual(second?.show, false)
    }

    @MainActor
    func testAttachmentPrivacyMessageRechecksFlagAndAdoptsWebState() async throws {
        let webStorage = DuckAiNativeMemoryStorageHandler()
        try webStorage.putEntry(key: AttachmentPrivacyDisclosure.webEntryKey, value: "true")
        aiChatUserScriptHandler = makeAIChatUserScriptHandler(attachmentPrivacyWebKeySource: webStorage)
        let store = AttachmentPrivacyDisclosureStore(keyValueStore: mockUserDefaults)
        let message = MockUserScriptMessage(name: "test", body: [:])
        let disabled = await aiChatUserScriptHandler.attachmentPrivacyShouldDisplay(params: [:], message: message) as? AttachmentPrivacyShouldDisplayResponse
        XCTAssertEqual(disabled?.show, false)
        XCTAssertFalse(store.hasShown)
        mockFeatureFlagger.enabledFeatureFlags = [.aiChatAttachmentPrivacyIPad]
        let enabled = await aiChatUserScriptHandler.attachmentPrivacyShouldDisplay(params: [:], message: message) as? AttachmentPrivacyShouldDisplayResponse
        XCTAssertEqual(enabled?.show, false)
        XCTAssertTrue(store.hasShown)
    }

    @MainActor
    func testAttachmentPrivacyAdoptsWebStateDurablyAcrossHandlers() async throws {
        mockFeatureFlagger.enabledFeatureFlags = [.aiChatAttachmentPrivacyIPad]
        let webStorage = DuckAiNativeMemoryStorageHandler()
        let message = MockUserScriptMessage(name: "test", body: [:])
        let store = AttachmentPrivacyDisclosureStore(keyValueStore: mockUserDefaults)
        let shownValues: [Any] = [true, 1, 0.5, "true", "TRUE", "2"]

        for value in shownValues {
            store.reset()
            try webStorage.putEntry(key: AttachmentPrivacyDisclosure.webEntryKey, value: value)
            aiChatUserScriptHandler = makeAIChatUserScriptHandler(attachmentPrivacyWebKeySource: webStorage)
            let response = await aiChatUserScriptHandler.attachmentPrivacyShouldDisplay(
                params: [:], message: message
            ) as? AttachmentPrivacyShouldDisplayResponse
            XCTAssertEqual(response?.show, false)
            XCTAssertTrue(store.hasShown)

            try webStorage.deleteEntry(key: AttachmentPrivacyDisclosure.webEntryKey)
            aiChatUserScriptHandler = makeAIChatUserScriptHandler(attachmentPrivacyWebKeySource: webStorage)
            let subsequentResponse = await aiChatUserScriptHandler.attachmentPrivacyShouldDisplay(
                params: [:], message: message
            ) as? AttachmentPrivacyShouldDisplayResponse
            XCTAssertEqual(subsequentResponse?.show, false)
        }
    }

    @MainActor
    func testAttachmentPrivacyResetClearsIPadAndWebStateWithoutChangingIPhoneState() async throws {
        mockFeatureFlagger.enabledFeatureFlags = [.aiChatAttachmentPrivacyIPad]
        let store = AttachmentPrivacyDisclosureStore(keyValueStore: mockUserDefaults)
        let iphoneStore = UTIAttachmentPrivacyNoticeDisplayStore(keyValueStore: mockUserDefaults)
        let webStorage = DuckAiNativeMemoryStorageHandler()
        store.markShown()
        iphoneStore.markShown()
        try webStorage.putEntry(key: AttachmentPrivacyDisclosure.webEntryKey, value: true)
        let disclosure = AttachmentPrivacyDisclosure(store: store, webKeySource: webStorage, isEnabled: { true })

        disclosure.reset()

        XCTAssertFalse(store.hasShown)
        XCTAssertTrue(iphoneStore.hasShown)
        XCTAssertNil(try webStorage.getEntry(key: AttachmentPrivacyDisclosure.webEntryKey))
        aiChatUserScriptHandler = makeAIChatUserScriptHandler(attachmentPrivacyWebKeySource: webStorage)
        let response = await aiChatUserScriptHandler.attachmentPrivacyShouldDisplay(
            params: [:], message: MockUserScriptMessage(name: "test", body: [:])
        ) as? AttachmentPrivacyShouldDisplayResponse
        XCTAssertEqual(response?.show, true)
    }

    @MainActor
    func testTabSwitcherDraftAdvertisesPageContextsOnlyWithTheMenuFlag() throws {
        MockDevicePlatform.isIphone = true
        mockUnifiedToggleInputFeature = MockUnifiedToggleInputFeatureProvider(isAvailable: true)
        aiChatUserScriptHandler = makeAIChatUserScriptHandler()
        aiChatUserScriptHandler.displayMode = .fullTab
        let message = MockUserScriptMessage(name: "test", body: [:])
        mockFeatureFlagger.enabledFeatureFlags = [.aiChatTabSwitcherMenus]

        func config() throws -> AIChatNativeConfigValues {
            try XCTUnwrap(aiChatUserScriptHandler.getAIChatNativeConfigValues(params: [:], message: message) as? AIChatNativeConfigValues)
        }

        XCTAssertFalse(try config().supportsPageContext)

        aiChatUserScriptHandler.isTabSwitcherAttachmentChat = { true }
        XCTAssertTrue(try config().supportsPageContext)
        XCTAssertTrue(try config().supportsMultipleContexts)

        mockFeatureFlagger.enabledFeatureFlags = []
        XCTAssertFalse(try config().supportsPageContext)
        XCTAssertFalse(try config().supportsMultipleContexts)
    }

    func testWhenReturningUserThenInstallTypeIsReturning() {
        aiChatUserScriptHandler = makeAIChatUserScriptHandler(installTypeProvider: { .returning })

        let configValues = aiChatUserScriptHandler.getAIChatNativeConfigValues(params: [], message: MockUserScriptMessage(name: "test", body: [:])) as? AIChatNativeConfigValues

        XCTAssertEqual(configValues?.installType, .returning)
    }

    func testWhenNewUserThenInstallTypeIsNew() {
        aiChatUserScriptHandler = makeAIChatUserScriptHandler(installTypeProvider: { .new })

        let configValues = aiChatUserScriptHandler.getAIChatNativeConfigValues(params: [], message: MockUserScriptMessage(name: "test", body: [:])) as? AIChatNativeConfigValues

        XCTAssertEqual(configValues?.installType, .new)
    }

    func testInstallAgeIsBucketedFromInstallDate() {
        // Installed 10 days ago -> bucket 2 (8–14).
        let tenDaysAgo = Calendar.current.date(byAdding: .day, value: -10, to: Date())
        aiChatUserScriptHandler = makeAIChatUserScriptHandler(installDateProvider: { tenDaysAgo })

        let configValues = aiChatUserScriptHandler.getAIChatNativeConfigValues(params: [], message: MockUserScriptMessage(name: "test", body: [:])) as? AIChatNativeConfigValues

        XCTAssertEqual(configValues?.installAge, 2)
    }

    func testWhenInstallDateIsNilThenInstallAgeIsZero() {
        aiChatUserScriptHandler = makeAIChatUserScriptHandler(installDateProvider: { nil })

        let configValues = aiChatUserScriptHandler.getAIChatNativeConfigValues(params: [], message: MockUserScriptMessage(name: "test", body: [:])) as? AIChatNativeConfigValues

        XCTAssertEqual(configValues?.installAge, 0)
    }

    @MainActor
    func testWhenOpenAIChatIsRequestedThenNotificationCarriesTheRequestingPageURL() async {
        let homepage = URL(string: "https://duckduckgo.com/")!
        let webView = StubURLWebView(frame: .zero)
        webView.stubbedURL = homepage
        let message = MockUserScriptMessage(messageName: "openAIChat",
                                            messageBody: [:],
                                            messageHost: "duckduckgo.com",
                                            isMainFrame: true,
                                            messageWebView: webView)
        let notificationPosted = expectation(forNotification: .urlInterceptAIChat, object: nil) { notification in
            notification.userInfo?[TabURLInterceptorParameter.aiChatRequestURL] as? URL == homepage
                && notification.userInfo?[TabURLInterceptorParameter.aiChatRequestHost] as? String == "duckduckgo.com"
        }

        _ = await aiChatUserScriptHandler.openAIChat(params: [:], message: message)

        await fulfillment(of: [notificationPosted], timeout: 1)
    }

    func testGetAIChatNativeConfigValues() {
        // Given
        // MockFeatureFlagger is already initialized with .aiChatDeepLink enabled

        // When
        let configValues = aiChatUserScriptHandler.getAIChatNativeConfigValues(params: [], message: MockUserScriptMessage(name: "test", body: [:])) as? AIChatNativeConfigValues

        // Then
        XCTAssertNotNil(configValues)
        XCTAssertEqual(configValues?.isAIChatHandoffEnabled, true)
        XCTAssertEqual(configValues?.platform, "ios")
        XCTAssertEqual(configValues?.supportsHomePageEntryPoint, true)
        XCTAssertEqual(configValues?.supportsAIChatSync, false)
        XCTAssertEqual(configValues?.supportsCanonicalChatFormat, true)
        // Native prompt flows on iPad complete from `responseState`, which the page sends only on request.
        XCTAssertEqual(configValues?.supportsResponseStateReporting, true)
    }
    
    func testWhenNativeStorageFeatureIsOnAndBridgeIsAvailableAndNotInFireModeThenSupportsNativeStorageIsTrue() {
        // Given
        mockFeatureFlagger.enabledFeatureFlags = [.aiChatNativeStorage]
        aiChatUserScriptHandler = makeAIChatUserScriptHandler(isNativeStorageBridgeAvailable: true)
        aiChatUserScriptHandler.isFireModeProvider = { false }

        // When
        let configValues = aiChatUserScriptHandler.getAIChatNativeConfigValues(params: [], message: MockUserScriptMessage(name: "test", body: [:])) as? AIChatNativeConfigValues

        // Then
        XCTAssertEqual(configValues?.supportsNativeStorage, true)
    }

    func testWhenNativeStorageFeatureIsOnAndBridgeIsAvailableAndInFireModeThenSupportsNativeStorageIsTrue() {
        // Given
        mockFeatureFlagger.enabledFeatureFlags = [.aiChatNativeStorage]
        aiChatUserScriptHandler = makeAIChatUserScriptHandler(isNativeStorageBridgeAvailable: true)
        aiChatUserScriptHandler.isFireModeProvider = { true }

        // When
        let configValues = aiChatUserScriptHandler.getAIChatNativeConfigValues(params: [], message: MockUserScriptMessage(name: "test", body: [:])) as? AIChatNativeConfigValues

        // Then
        XCTAssertEqual(configValues?.supportsNativeStorage, true)
    }

    // MARK: - Native prompt editing

    func testWhenNativePromptEditingFlagIsOnAndNativeChatInputAvailableThenConfigAdvertisesSupport() {
        mockFeatureFlagger.enabledFeatureFlags = [.nativeAIPromptEditing]
        MockDevicePlatform.isIphone = true
        mockUnifiedToggleInputFeature.isAvailable = true
        aiChatUserScriptHandler = makeAIChatUserScriptHandler()

        let configValues = aiChatUserScriptHandler.getAIChatNativeConfigValues(params: [], message: MockUserScriptMessage(name: "test", body: [:])) as? AIChatNativeConfigValues

        XCTAssertEqual(configValues?.supportsNativePromptEditing, true)
    }

    func testWhenNativePromptEditingFlagIsOnButNativeChatInputUnavailableThenConfigDoesNotAdvertiseSupport() {
        mockFeatureFlagger.enabledFeatureFlags = [.nativeAIPromptEditing]
        mockUnifiedToggleInputFeature.isAvailable = false
        aiChatUserScriptHandler = makeAIChatUserScriptHandler()

        let configValues = aiChatUserScriptHandler.getAIChatNativeConfigValues(params: [], message: MockUserScriptMessage(name: "test", body: [:])) as? AIChatNativeConfigValues

        XCTAssertEqual(configValues?.supportsNativePromptEditing, false)
    }

    func testWhenNativePromptEditingFlagIsOffThenConfigDoesNotAdvertiseSupport() {
        mockFeatureFlagger.enabledFeatureFlags = []
        MockDevicePlatform.isIphone = true
        mockUnifiedToggleInputFeature.isAvailable = true
        aiChatUserScriptHandler = makeAIChatUserScriptHandler()

        let configValues = aiChatUserScriptHandler.getAIChatNativeConfigValues(params: [], message: MockUserScriptMessage(name: "test", body: [:])) as? AIChatNativeConfigValues

        XCTAssertEqual(configValues?.supportsNativePromptEditing, false)
    }

    func testDefaultModelSettingSupportFollowsTheNewChatDefaultFlag() {
        for isOn in [true, false] {
            mockFeatureFlagger.enabledFeatureFlags = isOn ? [.aiChatNewChatDefaultModel] : []
            aiChatUserScriptHandler = makeAIChatUserScriptHandler()

            let configValues = aiChatUserScriptHandler.getAIChatNativeConfigValues(params: [], message: MockUserScriptMessage(name: "test", body: [:])) as? AIChatNativeConfigValues

            XCTAssertEqual(configValues?.supportsDefaultModelSetting, isOn)
        }
    }

    func testWhenNativeChatInputAvailableThenPromoCardsConfigAdvertisesSupport() {
        MockDevicePlatform.isIphone = true
        mockUnifiedToggleInputFeature.isAvailable = true
        aiChatUserScriptHandler = makeAIChatUserScriptHandler()

        let configValues = aiChatUserScriptHandler.getAIChatNativeConfigValues(params: [], message: MockUserScriptMessage(name: "test", body: [:])) as? AIChatNativeConfigValues

        XCTAssertEqual(configValues?.supportsPromoCards, true)
    }

    func testWhenNativeChatInputUnavailableThenPromoCardsConfigDoesNotAdvertiseSupport() {
        mockUnifiedToggleInputFeature.isAvailable = false
        aiChatUserScriptHandler = makeAIChatUserScriptHandler()

        let configValues = aiChatUserScriptHandler.getAIChatNativeConfigValues(params: [], message: MockUserScriptMessage(name: "test", body: [:])) as? AIChatNativeConfigValues

        XCTAssertEqual(configValues?.supportsPromoCards, false)
    }

    func testWhenUsageWarningsFlagIsOnAndNativeChatInputAndBridgeAvailableThenConfigAdvertisesSupport() {
        mockFeatureFlagger.enabledFeatureFlags = [.utiDuckAIWarnings]
        MockDevicePlatform.isIphone = true
        mockUnifiedToggleInputFeature.isAvailable = true
        aiChatUserScriptHandler = makeAIChatUserScriptHandler(isNativeStorageBridgeAvailable: true)

        let configValues = aiChatUserScriptHandler.getAIChatNativeConfigValues(params: [], message: MockUserScriptMessage(name: "test", body: [:])) as? AIChatNativeConfigValues

        XCTAssertEqual(configValues?.supportsNativeUsageWarnings, true)
    }

    /// The card lives on the native input's footer, so without it the FE must keep its own banner.
    func testWhenUsageWarningsFlagIsOnButNativeChatInputUnavailableThenConfigDoesNotAdvertiseSupport() {
        mockFeatureFlagger.enabledFeatureFlags = [.utiDuckAIWarnings]
        MockDevicePlatform.isIphone = true
        mockUnifiedToggleInputFeature.isAvailable = false
        aiChatUserScriptHandler = makeAIChatUserScriptHandler(isNativeStorageBridgeAvailable: true)

        let configValues = aiChatUserScriptHandler.getAIChatNativeConfigValues(params: [], message: MockUserScriptMessage(name: "test", body: [:])) as? AIChatNativeConfigValues

        XCTAssertEqual(configValues?.supportsNativeUsageWarnings, false)
    }

    /// The usage snapshot is read from native storage, so without the bridge there is nothing to show.
    func testWhenUsageWarningsFlagIsOnButStorageBridgeUnavailableThenConfigDoesNotAdvertiseSupport() {
        mockFeatureFlagger.enabledFeatureFlags = [.utiDuckAIWarnings]
        MockDevicePlatform.isIphone = true
        mockUnifiedToggleInputFeature.isAvailable = true
        aiChatUserScriptHandler = makeAIChatUserScriptHandler(isNativeStorageBridgeAvailable: false)

        let configValues = aiChatUserScriptHandler.getAIChatNativeConfigValues(params: [], message: MockUserScriptMessage(name: "test", body: [:])) as? AIChatNativeConfigValues

        XCTAssertEqual(configValues?.supportsNativeUsageWarnings, false)
    }

    func testWhenUsageWarningsFlagIsOffThenConfigDoesNotAdvertiseSupport() {
        mockFeatureFlagger.enabledFeatureFlags = []
        MockDevicePlatform.isIphone = true
        mockUnifiedToggleInputFeature.isAvailable = true
        aiChatUserScriptHandler = makeAIChatUserScriptHandler(isNativeStorageBridgeAvailable: true)

        let configValues = aiChatUserScriptHandler.getAIChatNativeConfigValues(params: [], message: MockUserScriptMessage(name: "test", body: [:])) as? AIChatNativeConfigValues

        XCTAssertEqual(configValues?.supportsNativeUsageWarnings, false)
    }

    func testWhenNativePromptEditingFlagIsOffThenEditPromptReturnsCancelled() async throws {
        mockFeatureFlagger.enabledFeatureFlags = []
        let params: [String: Any] = ["prompt": "hi", "hasResponsesToLose": false]

        let result = await aiChatUserScriptHandler.editPrompt(params: params, message: MockUserScriptMessage(name: "test", body: [:]))
        let reply = try XCTUnwrap(result as? EditPromptReply)

        guard case .cancelled = reply else { return XCTFail("Expected .cancelled when the flag is off") }
    }

    func testWhenEditPromptParamsAreInvalidThenReturnsCancelled() async throws {
        mockFeatureFlagger.enabledFeatureFlags = [.nativeAIPromptEditing]

        let result = await aiChatUserScriptHandler.editPrompt(params: ["foo": "bar"], message: MockUserScriptMessage(name: "test", body: [:]))
        let reply = try XCTUnwrap(result as? EditPromptReply)

        guard case .cancelled = reply else { return XCTFail("Expected .cancelled for invalid params") }
    }

    func testWhenFlagOnAndParamsValidThenEditPromptForwardsDecodedRequestAndReturnsInputBoxReply() async throws {
        mockFeatureFlagger.enabledFeatureFlags = [.nativeAIPromptEditing]
        let inputBox = MockAIChatInputBox()
        inputBox.editPromptResult = .submit(prompt: "edited", attachments: .none)
        aiChatUserScriptHandler.setAIChatInputBoxHandler(inputBox)

        let params: [String: Any] = ["prompt": "original", "hasResponsesToLose": true]
        let result = await aiChatUserScriptHandler.editPrompt(params: params, message: MockUserScriptMessage(name: "test", body: [:]))
        let reply = try XCTUnwrap(result as? EditPromptReply)

        XCTAssertEqual(inputBox.receivedRequest?.prompt, "original")
        XCTAssertEqual(inputBox.receivedRequest?.hasResponsesToLose, true)
        guard case .submit(let prompt, _) = reply else { return XCTFail("Expected the input box's .submit reply") }
        XCTAssertEqual(prompt, "edited")
    }

    func testWhenFlagOnButNoInputBoxAttachedThenEditPromptReturnsCancelled() async throws {
        mockFeatureFlagger.enabledFeatureFlags = [.nativeAIPromptEditing]
        aiChatUserScriptHandler.setAIChatInputBoxHandler(nil)

        let params: [String: Any] = ["prompt": "original", "hasResponsesToLose": false]
        let result = await aiChatUserScriptHandler.editPrompt(params: params, message: MockUserScriptMessage(name: "test", body: [:]))
        let reply = try XCTUnwrap(result as? EditPromptReply)

        guard case .cancelled = reply else { return XCTFail("Expected .cancelled when no input box is attached") }
    }

    func testWhenCancelEditThenForwardsToInputBox() async {
        let inputBox = MockAIChatInputBox()
        aiChatUserScriptHandler.setAIChatInputBoxHandler(inputBox)

        _ = await aiChatUserScriptHandler.cancelEdit(params: [:], message: MockUserScriptMessage(name: "test", body: [:]))

        XCTAssertEqual(inputBox.cancelEditCallCount, 1)
    }

    func testWhenNativeStorageFeatureIsOnAndBridgeIsUnavailableThenSupportsNativeStorageIsFalse() {
        // Given
        mockFeatureFlagger.enabledFeatureFlags = [.aiChatNativeStorage]
        aiChatUserScriptHandler.isFireModeProvider = { false }

        // When
        let configValues = aiChatUserScriptHandler.getAIChatNativeConfigValues(params: [], message: MockUserScriptMessage(name: "test", body: [:])) as? AIChatNativeConfigValues

        // Then
        XCTAssertEqual(configValues?.supportsNativeStorage, false)
    }

    func testWhenNativeStorageFeatureIsOffAndBridgeIsAvailableThenSupportsNativeStorageIsFalse() {
        // Given
        mockFeatureFlagger.enabledFeatureFlags = []
        aiChatUserScriptHandler = makeAIChatUserScriptHandler(isNativeStorageBridgeAvailable: true)
        aiChatUserScriptHandler.isFireModeProvider = { false }

        // When
        let configValues = aiChatUserScriptHandler.getAIChatNativeConfigValues(params: [], message: MockUserScriptMessage(name: "test", body: [:])) as? AIChatNativeConfigValues

        // Then
        XCTAssertEqual(configValues?.supportsNativeStorage, false)
    }

    func testWhenNativeStorageFeatureIsOffAndNotInFireModeThenSupportsNativeStorageIsFalse() {
        // Given
        mockFeatureFlagger.enabledFeatureFlags = []
        aiChatUserScriptHandler.isFireModeProvider = { false }

        // When
        let configValues = aiChatUserScriptHandler.getAIChatNativeConfigValues(params: [], message: MockUserScriptMessage(name: "test", body: [:])) as? AIChatNativeConfigValues

        // Then
        XCTAssertEqual(configValues?.supportsNativeStorage, false)
    }

    func testGetAIChatNativeConfigValuesOnIPhoneSupportsFullMode() {
        // Given
        MockDevicePlatform.isIphone = true
        aiChatUserScriptHandler.displayMode = .fullTab

        // When
        let configValues = aiChatUserScriptHandler.getAIChatNativeConfigValues(params: [], message: MockUserScriptMessage(name: "test", body: [:])) as? AIChatNativeConfigValues

        // Then
        XCTAssertNotNil(configValues)
        XCTAssertEqual(configValues?.supportsURLChatIDRestoration, true)
        XCTAssertEqual(configValues?.supportsAIChatFullMode, true)
        XCTAssertEqual(configValues?.supportsHomePageEntryPoint, true)
    }
    
    func testGetAIChatNativeConfigValuesOffIPhoneDoesNotSupportFullMode() {
        // Given
        MockDevicePlatform.isIphone = false
        aiChatUserScriptHandler.displayMode = .fullTab

        // When
        let configValues = aiChatUserScriptHandler.getAIChatNativeConfigValues(params: [], message: MockUserScriptMessage(name: "test", body: [:])) as? AIChatNativeConfigValues

        // Then
        XCTAssertNotNil(configValues)
        XCTAssertEqual(configValues?.supportsURLChatIDRestoration, AIChatNativeConfigValues.defaultValues.supportsURLChatIDRestoration)
        XCTAssertEqual(configValues?.supportsAIChatFullMode, false)
        XCTAssertEqual(configValues?.supportsHomePageEntryPoint, AIChatNativeConfigValues.defaultValues.supportsHomePageEntryPoint)
    }

    func testGetAIChatNativeConfigValuesInContextualModeOnIPhoneDoesNotSupportFullMode() {
        MockDevicePlatform.isIphone = true
        mockAIChatContextualModeFeature.isAvailable = true
        aiChatUserScriptHandler.displayMode = .contextual

        let configValues = aiChatUserScriptHandler.getAIChatNativeConfigValues(params: [], message: MockUserScriptMessage(name: "test", body: [:])) as? AIChatNativeConfigValues

        XCTAssertEqual(configValues?.supportsAIChatFullMode, false)
        XCTAssertEqual(configValues?.supportsAIChatContextualMode, true)
        XCTAssertEqual(configValues?.supportsSuggestions, true)
    }

    func testWhenContextualModeOnIPadThenConfigDefersInputToNative() {
        MockDevicePlatform.isIphone = false
        mockAIChatContextualModeFeature.isAvailable = true
        mockUnifiedToggleInputFeature.isAvailable = false
        aiChatUserScriptHandler.displayMode = .contextual

        let configValues = aiChatUserScriptHandler.getAIChatNativeConfigValues(params: [], message: MockUserScriptMessage(name: "test", body: [:])) as? AIChatNativeConfigValues

        XCTAssertEqual(configValues?.supportsNativeChatInput, true)
    }

    func testWhenFullTabOnIPadThenConfigKeepsTheWebInput() {
        MockDevicePlatform.isIphone = false
        mockAIChatContextualModeFeature.isAvailable = true
        mockUnifiedToggleInputFeature.isAvailable = false
        aiChatUserScriptHandler.displayMode = .fullTab

        let configValues = aiChatUserScriptHandler.getAIChatNativeConfigValues(params: [], message: MockUserScriptMessage(name: "test", body: [:])) as? AIChatNativeConfigValues

        XCTAssertEqual(configValues?.supportsNativeChatInput, false)
    }

    func testWhenFullTabOnIPadWithNativeInputThenConfigHandsTheInputToNative() {
        MockDevicePlatform.isIphone = false
        mockUnifiedToggleInputFeature.isAvailable = false
        mockUnifiedToggleInputFeature.isFullTabChatInputAvailable = true
        aiChatUserScriptHandler.displayMode = .fullTab

        let configValues = aiChatUserScriptHandler.getAIChatNativeConfigValues(params: [], message: MockUserScriptMessage(name: "test", body: [:])) as? AIChatNativeConfigValues

        XCTAssertEqual(configValues?.supportsNativeChatInput, true)
        XCTAssertEqual(configValues?.supportsPromoCards, true)
        XCTAssertEqual(configValues?.supportsAIChatFullMode, true)
    }

    func testWhenIPadNativeInputIsOnThenEveryDisplayModeSupportsFullMode() {
        MockDevicePlatform.isIphone = false
        mockAIChatContextualModeFeature.isAvailable = true
        mockUnifiedToggleInputFeature.isAvailable = false
        mockUnifiedToggleInputFeature.isFullTabChatInputAvailable = true

        for displayMode in [AIChatDisplayMode.fullTab, .contextual, nil] {
            aiChatUserScriptHandler.displayMode = displayMode

            let configValues = aiChatUserScriptHandler.getAIChatNativeConfigValues(params: [], message: MockUserScriptMessage(name: "test", body: [:])) as? AIChatNativeConfigValues

            XCTAssertEqual(configValues?.supportsAIChatFullMode, true, "\(String(describing: displayMode))")
        }
    }

    func testWhenIPadNativeInputIsOffThenNoDisplayModeSupportsFullMode() {
        MockDevicePlatform.isIphone = false
        mockAIChatContextualModeFeature.isAvailable = true
        mockUnifiedToggleInputFeature.isAvailable = false
        mockUnifiedToggleInputFeature.isFullTabChatInputAvailable = false

        for displayMode in [AIChatDisplayMode.fullTab, .contextual] {
            aiChatUserScriptHandler.displayMode = displayMode

            let configValues = aiChatUserScriptHandler.getAIChatNativeConfigValues(params: [], message: MockUserScriptMessage(name: "test", body: [:])) as? AIChatNativeConfigValues

            XCTAssertEqual(configValues?.supportsAIChatFullMode, false, "\(displayMode)")
        }
    }

    func testWhenIPadNativeInputAndNativeStorageAreOnThenEveryDisplayModeSupportsTheIPadNativeChatList() {
        mockFeatureFlagger.enabledFeatureFlags = [.aiChatNativeStorage]
        MockDevicePlatform.isIphone = false
        mockUnifiedToggleInputFeature.isAvailable = false
        mockUnifiedToggleInputFeature.isFullTabChatInputAvailable = true

        for displayMode in [AIChatDisplayMode.fullTab, .contextual, nil] {
            aiChatUserScriptHandler.displayMode = displayMode

            let configValues = aiChatUserScriptHandler.getAIChatNativeConfigValues(params: [], message: MockUserScriptMessage(name: "test", body: [:])) as? AIChatNativeConfigValues

            XCTAssertEqual(configValues?.supportsiPadNativeChatList, true, "\(String(describing: displayMode))")
        }
    }

    func testWhenNativeStorageIsOffThenTheIPadNativeChatListIsNotSupported() {
        MockDevicePlatform.isIphone = false
        mockUnifiedToggleInputFeature.isAvailable = false
        mockUnifiedToggleInputFeature.isFullTabChatInputAvailable = true
        aiChatUserScriptHandler.displayMode = .fullTab

        let configValues = aiChatUserScriptHandler.getAIChatNativeConfigValues(params: [], message: MockUserScriptMessage(name: "test", body: [:])) as? AIChatNativeConfigValues

        XCTAssertEqual(configValues?.supportsiPadNativeChatList, false)
    }

    func testWhenIPadNativeInputIsOffThenTheIPadNativeChatListIsNotSupported() {
        mockFeatureFlagger.enabledFeatureFlags = [.aiChatNativeStorage]
        MockDevicePlatform.isIphone = false
        mockUnifiedToggleInputFeature.isAvailable = false
        mockUnifiedToggleInputFeature.isFullTabChatInputAvailable = false
        aiChatUserScriptHandler.displayMode = .fullTab

        let configValues = aiChatUserScriptHandler.getAIChatNativeConfigValues(params: [], message: MockUserScriptMessage(name: "test", body: [:])) as? AIChatNativeConfigValues

        XCTAssertEqual(configValues?.supportsiPadNativeChatList, false)
    }

    func testWhenOnIPhoneThenTheIPadNativeChatListIsNotSupported() {
        mockFeatureFlagger.enabledFeatureFlags = [.aiChatNativeStorage]
        MockDevicePlatform.isIphone = true
        mockUnifiedToggleInputFeature.isAvailable = true
        mockUnifiedToggleInputFeature.isFullTabChatInputAvailable = true
        aiChatUserScriptHandler.displayMode = .fullTab

        let configValues = aiChatUserScriptHandler.getAIChatNativeConfigValues(params: [], message: MockUserScriptMessage(name: "test", body: [:])) as? AIChatNativeConfigValues

        XCTAssertEqual(configValues?.supportsiPadNativeChatList, false)
    }

    func testWhenFullTabOnIPadWithNativeInputThenUsageWarningsMoveToTheNativeInput() {
        mockFeatureFlagger.enabledFeatureFlags = [.utiDuckAIWarnings]
        MockDevicePlatform.isIphone = false
        mockUnifiedToggleInputFeature.isAvailable = false
        mockUnifiedToggleInputFeature.isFullTabChatInputAvailable = true
        aiChatUserScriptHandler = makeAIChatUserScriptHandler(isNativeStorageBridgeAvailable: true)
        aiChatUserScriptHandler.displayMode = .fullTab

        let configValues = aiChatUserScriptHandler.getAIChatNativeConfigValues(params: [], message: MockUserScriptMessage(name: "test", body: [:])) as? AIChatNativeConfigValues

        XCTAssertEqual(configValues?.supportsNativeUsageWarnings, true)
    }

    /// The iPad sheet and sidebar show the native warning card, so the page must not draw its banner as well.
    func testWhenContextualOnIPadWithNativeInputThenUsageWarningsMoveToTheNativeInput() {
        mockFeatureFlagger.enabledFeatureFlags = [.utiDuckAIWarnings]
        MockDevicePlatform.isIphone = false
        mockAIChatContextualModeFeature.isAvailable = true
        mockUnifiedToggleInputFeature.isFullTabChatInputAvailable = true
        aiChatUserScriptHandler = makeAIChatUserScriptHandler(isNativeStorageBridgeAvailable: true)
        aiChatUserScriptHandler.displayMode = .contextual

        let configValues = aiChatUserScriptHandler.getAIChatNativeConfigValues(params: [], message: MockUserScriptMessage(name: "test", body: [:])) as? AIChatNativeConfigValues

        XCTAssertEqual(configValues?.supportsNativeChatInput, true)
        XCTAssertEqual(configValues?.supportsNativeUsageWarnings, true)
    }

    func testSuggestionsSupportFollowsContextualModeAvailabilityWhileRunning() {
        aiChatUserScriptHandler.displayMode = .contextual

        for isAvailable in [false, true, false] {
            mockAIChatContextualModeFeature.isAvailable = isAvailable

            let configValues = aiChatUserScriptHandler.getAIChatNativeConfigValues(
                params: [], message: MockUserScriptMessage(name: "test", body: [:])
            ) as? AIChatNativeConfigValues

            XCTAssertEqual(configValues?.supportsSuggestions, isAvailable)
        }
    }

    func testFullTabDoesNotSupportContextualSuggestions() {
        mockAIChatContextualModeFeature.isAvailable = true
        aiChatUserScriptHandler.displayMode = .fullTab

        let configValues = aiChatUserScriptHandler.getAIChatNativeConfigValues(
            params: [], message: MockUserScriptMessage(name: "test", body: [:])
        ) as? AIChatNativeConfigValues

        XCTAssertEqual(configValues?.supportsSuggestions, false)
    }

    func testGetAIChatNativeConfigValuesWithContextualModeFeatureAvailable() {
        // Given
        mockAIChatContextualModeFeature.isAvailable = true

        // When
        let configValues = aiChatUserScriptHandler.getAIChatNativeConfigValues(params: [], message: MockUserScriptMessage(name: "test", body: [:])) as? AIChatNativeConfigValues

        // Then
        XCTAssertNotNil(configValues)
        XCTAssertEqual(configValues?.supportsAIChatContextualMode, true)
        XCTAssertEqual(configValues?.supportsSuggestions, true)
    }

    func testGetAIChatNativeConfigValuesWithContextualModeFeatureUnavailable() {
        // Given
        mockAIChatContextualModeFeature.isAvailable = false

        // When
        let configValues = aiChatUserScriptHandler.getAIChatNativeConfigValues(params: [], message: MockUserScriptMessage(name: "test", body: [:])) as? AIChatNativeConfigValues

        // Then
        XCTAssertNotNil(configValues)
        XCTAssertEqual(configValues?.supportsAIChatContextualMode, false)
        XCTAssertEqual(configValues?.supportsSuggestions, false)
    }

    func testGetAIChatNativeHandoffData() {
        // Given
        let expectedPayload = ["key": "value"]
        mockPayloadHandler.setData(expectedPayload)

        // When
        let handoffData = aiChatUserScriptHandler.getAIChatNativeHandoffData(params: [], message: MockUserScriptMessage(name: "test", body: [:])) as? AIChatNativeHandoffData

        // Then
        XCTAssertNotNil(handoffData)
        XCTAssertEqual(handoffData?.isAIChatHandoffEnabled, true)
        XCTAssertEqual(handoffData?.platform, "ios")
        XCTAssertEqual(handoffData?.aiChatPayload as? [String: String], expectedPayload)
    }

    func testOpenAIChat() async {
        // Given
        let expectation = self.expectation(description: "Notification should be posted")
        let payload = ["key": "value"]
        let message = MockUserScriptMessage(name: "test", body: payload)

        // When
        let result = await aiChatUserScriptHandler.openAIChat(params: payload, message: message)

        // Then
        XCTAssertNil(result)
        // Wait for the notification to be posted
        DispatchQueue.main.async {
            expectation.fulfill()
        }
        await fulfillment(of: [expectation])
    }

    @MainActor
    func testOpenAIChatLinkCallsOpenLinkHandler() async {
        let urlString = "https://duckduckgo.com/?q=cat%20breeds&t=duck_ai"
        let params: [String: Any] = [
            "url": urlString
        ]
        var openedURL: URL?
        aiChatUserScriptHandler.setOpenLinkHandler { url in
            openedURL = url
        }

        let result = await aiChatUserScriptHandler.openAIChatLink(
            params: params,
            message: MockUserScriptMessage(name: "test", body: params)
        )

        XCTAssertNil(result)
        XCTAssertEqual(openedURL?.absoluteString, urlString)
    }

    @MainActor
    func testOpenAIChatLinkIgnoresUnusedTargetAndNameFields() async {
        let urlString = "https://duckduckgo.com/?q=cat%20breeds&t=duck_ai"
        let params: [String: Any] = [
            "url": urlString,
            "target": "external-app",
            "name": "future-source"
        ]
        var openedURL: URL?
        aiChatUserScriptHandler.setOpenLinkHandler { url in
            openedURL = url
        }

        let result = await aiChatUserScriptHandler.openAIChatLink(
            params: params,
            message: MockUserScriptMessage(name: "test", body: params)
        )

        XCTAssertNil(result)
        XCTAssertEqual(openedURL?.absoluteString, urlString)
    }

    @MainActor
    func testOpenSummarizationSourceLinkCallsOpenLinkHandler() async {
        let urlString = "https://example.com/source"
        let params: [String: Any] = [
            "url": urlString
        ]
        var openedURL: URL?
        aiChatUserScriptHandler.setOpenLinkHandler { url in
            openedURL = url
        }

        let result = await aiChatUserScriptHandler.openSummarizationSourceLink(
            params: params,
            message: MockUserScriptMessage(name: "test", body: params)
        )

        XCTAssertNil(result)
        XCTAssertEqual(openedURL?.absoluteString, urlString)
    }

    @MainActor
    func testOpenTranslationSourceLinkCallsOpenLinkHandler() async {
        let urlString = "https://example.com/source"
        let params: [String: Any] = [
            "url": urlString
        ]
        var openedURL: URL?
        aiChatUserScriptHandler.setOpenLinkHandler { url in
            openedURL = url
        }

        let result = await aiChatUserScriptHandler.openTranslationSourceLink(
            params: params,
            message: MockUserScriptMessage(name: "test", body: params)
        )

        XCTAssertNil(result)
        XCTAssertEqual(openedURL?.absoluteString, urlString)
    }

    @MainActor
    func testOpenAIChatLinkIgnoresInvalidURL() async {
        let params: [String: Any] = [
            "url": "invalid"
        ]
        var openedURL: URL?
        aiChatUserScriptHandler.setOpenLinkHandler { url in
            openedURL = url
        }

        let result = await aiChatUserScriptHandler.openAIChatLink(
            params: params,
            message: MockUserScriptMessage(name: "test", body: params)
        )

        XCTAssertNil(result)
        XCTAssertNil(openedURL)
    }

    @MainActor
    func testOpenAIChatLinkIgnoresNonHTTPURL() async {
        let params: [String: Any] = [
            "url": "intent://example.com/path"
        ]
        var openedURL: URL?
        aiChatUserScriptHandler.setOpenLinkHandler { url in
            openedURL = url
        }

        let result = await aiChatUserScriptHandler.openAIChatLink(
            params: params,
            message: MockUserScriptMessage(name: "test", body: params)
        )

        XCTAssertNil(result)
        XCTAssertNil(openedURL)
    }

    func testResponseReceivedPostsNotification() async {
        // Given
        let expectation = expectation(forNotification: .aiChatResponseReceived, object: nil)
        let message = MockUserScriptMessage(name: "test", body: [:])

        // When
        let result = await aiChatUserScriptHandler.responseReceived(params: [:], message: message)

        // Then
        XCTAssertNil(result)
        await fulfillment(of: [expectation])
    }

    @MainActor
    func testNewImageGenerationChatStartedPostsNotificationCarryingSourceWebView() async {
        // Given
        let webView = WKWebView()
        let expectation = expectation(forNotification: .aiChatNewImageGenerationChatStarted, object: webView)
        let message = MockUserScriptMessage(
            messageName: "test",
            messageBody: [:],
            messageHost: "duck.ai",
            isMainFrame: true,
            messageWebView: webView
        )

        // When
        let result = await aiChatUserScriptHandler.newImageGenerationChatStarted(params: [:], message: message)

        // Then
        XCTAssertNil(result)
        await fulfillment(of: [expectation])
    }

    func testResponseReceivedPostsPayloadInUserInfo() async {
        // Given
        let payload: [String: Any] = ["messageId": "123", "text": "hello"]
        let expectation = expectation(forNotification: .aiChatResponseReceived, object: nil) { notification in
            let userInfo = notification.userInfo
            return userInfo?["messageId"] as? String == "123"
                && userInfo?["text"] as? String == "hello"
        }
        let message = MockUserScriptMessage(name: "test", body: payload)

        // When
        let result = await aiChatUserScriptHandler.responseReceived(params: payload, message: message)

        // Then
        XCTAssertNil(result)
        await fulfillment(of: [expectation])
    }

    func testReportMetricDecodeFailureReportsEvent() async {
        aiChatUserScriptHandler = makeAIChatUserScriptHandler(aiChatUserScriptErrorEventMapper: mockUserScriptErrorEventMapper)

        _ = await aiChatUserScriptHandler.reportMetric(
            params: "not-a-dictionary",
            message: MockUserScriptMessage(name: "test", body: [:])
        )

        guard case .reportMetricDecodingFailed(let error, let failureReason) = mockUserScriptErrorEventMapper.events.first else {
            XCTFail("Expected reportMetricDecodingFailed event")
            return
        }
        XCTAssertNil(error)
        XCTAssertEqual(failureReason, .typeMismatch)
    }

    @MainActor
    func testGetResponseStateDecodeFailureReportsEvent() async {
        aiChatUserScriptHandler = makeAIChatUserScriptHandler(aiChatUserScriptErrorEventMapper: mockUserScriptErrorEventMapper)

        _ = await aiChatUserScriptHandler.getResponseState(
            params: ["status": 123],
            message: MockUserScriptMessage(name: "test", body: [:])
        )

        guard case .responseStateDecodingFailed(let error, let failureReason) = mockUserScriptErrorEventMapper.events.first else {
            XCTFail("Expected responseStateDecodingFailed event")
            return
        }
        XCTAssertNotNil(error)
        XCTAssertEqual(failureReason, .typeMismatch)
    }

    @MainActor
    func testGetResponseStateWithMissingStatusReportsEvent() async {
        aiChatUserScriptHandler = makeAIChatUserScriptHandler(aiChatUserScriptErrorEventMapper: mockUserScriptErrorEventMapper)

        _ = await aiChatUserScriptHandler.getResponseState(
            params: ["attachments": [:]],
            message: MockUserScriptMessage(name: "test", body: [:])
        )

        guard case .responseStateDecodingFailed(_, let failureReason) = mockUserScriptErrorEventMapper.events.first else {
            XCTFail("Expected responseStateDecodingFailed event")
            return
        }
        XCTAssertEqual(failureReason, .keyNotFound)
    }

    /// The page may add statuses before the app knows them; those are not decoding failures.
    @MainActor
    func testGetResponseStateWithUnrecognizedStatusDoesNotReportEvent() async {
        aiChatUserScriptHandler = makeAIChatUserScriptHandler(aiChatUserScriptErrorEventMapper: mockUserScriptErrorEventMapper)

        _ = await aiChatUserScriptHandler.getResponseState(
            params: ["status": "some_future_state"],
            message: MockUserScriptMessage(name: "test", body: [:])
        )

        XCTAssertTrue(mockUserScriptErrorEventMapper.events.isEmpty)
    }

    /// A status the app doesn't know says nothing about whether the input is ready, so the input keeps its state.
    @MainActor
    func testGetResponseStateWithUnrecognizedStatusLeavesTheInputBoxStatusUnchanged() async {
        let inputBox = MockAIChatInputBox()
        aiChatUserScriptHandler.setAIChatInputBoxHandler(inputBox)
        var reportedStatuses: [AIChatStatusValue] = []
        aiChatUserScriptHandler.setChatStatusHandler { reportedStatuses.append($0) }
        await reportStatus("ready")

        await reportStatus("some_future_state")

        XCTAssertEqual(inputBox.aiChatStatus, .ready)
        XCTAssertEqual(aiChatUserScriptHandler.aiChatStatusOnPage, .ready)
        XCTAssertEqual(reportedStatuses, [.ready])
    }

    /// Attachment usage arrives alongside the status and is still applied when the status is unrecognized.
    @MainActor
    func testGetResponseStateWithUnrecognizedStatusStillUpdatesAttachmentUsage() async {
        let inputBox = MockAIChatInputBox()
        aiChatUserScriptHandler.setAIChatInputBoxHandler(inputBox)

        _ = await aiChatUserScriptHandler.getResponseState(
            params: ["status": "some_future_state", "attachments": ["imagesUsed": 2, "filesUsed": 1, "fileSizeBytesUsed": 10]],
            message: MockUserScriptMessage(name: "test", body: [:])
        )

        XCTAssertEqual(inputBox.attachmentUsage, AIChatAttachmentUsage(imagesUsed: 2, filesUsed: 1, fileSizeBytesUsed: 10))
    }

    func testStatusValueDecodesEveryKnownStatus() throws {
        let known: [String: AIChatStatusValue] = [
            "start_stream:new_prompt": .startStreamNewPrompt,
            "start_stream:restart_stream": .startStreamRestartStream,
            "loading": .loading,
            "streaming": .streaming,
            "error": .error,
            "ready": .ready,
            "blocked": .blocked,
            "unknown": .unknown
        ]

        for (raw, expected) in known {
            let data = try JSONSerialization.data(withJSONObject: ["status": raw])
            XCTAssertEqual(try JSONDecoder().decode(AIChatStatus.self, from: data).status, expected, raw)
        }
    }

    func testStatusValueDecodesUnrecognizedStatusAsUnknown() throws {
        let data = Data(#"{"status":"some_future_state"}"#.utf8)

        XCTAssertEqual(try JSONDecoder().decode(AIChatStatus.self, from: data).status, .unknown)
    }

    func testStatusValueWithNonStringStatusThrows() {
        let data = Data(#"{"status":123}"#.utf8)

        XCTAssertThrowsError(try JSONDecoder().decode(AIChatStatus.self, from: data)) { error in
            guard case DecodingError.typeMismatch = error else {
                return XCTFail("Expected typeMismatch, got \(error)")
            }
        }
    }

    func testUserScriptErrorEventMapperMapsReportMetricDecodeFailureToPixel() {
        let error = DecodingError.typeMismatch(
            AIChatMetricName.self,
            DecodingError.Context(codingPath: [], debugDescription: "Expected metric name")
        )
        let mapper = AIChatUserScriptErrorEventMapper(pixelFiring: pixelKitMock)

        mapper.fire(.reportMetricDecodingFailed(error: error, failureReason: .typeMismatch))

        let fireCall = pixelKitMock.actualFireCalls.last
        XCTAssertEqual(fireCall?.pixel.name, Pixel.Event.aiChatReportMetricDecodeError.name)
        XCTAssertNotNil(fireCall?.pixel.error)
        XCTAssertEqual(fireCall?.additionalParameters, ["failureReason": "type_mismatch"])
    }

    func testUserScriptErrorEventMapperMapsResponseStateDecodeFailureToPixel() {
        let error = DecodingError.valueNotFound(
            AIChatStatusValue.self,
            DecodingError.Context(codingPath: [], debugDescription: "Expected status")
        )
        let mapper = AIChatUserScriptErrorEventMapper(pixelFiring: pixelKitMock)

        mapper.fire(.responseStateDecodingFailed(error: error, failureReason: .valueNotFound))

        let fireCall = pixelKitMock.actualFireCalls.last
        XCTAssertEqual(fireCall?.pixel.name, Pixel.Event.aiChatResponseStateDecodeError.name)
        XCTAssertEqual(fireCall?.additionalParameters, ["failureReason": "value_not_found"])
    }

    func testResponseReceivedPostsNilUserInfoWhenParamsAreNotDictionary() async {
        // Given
        let expectation = expectation(forNotification: .aiChatResponseReceived, object: nil) { notification in
            notification.userInfo == nil
        }
        let message = MockUserScriptMessage(name: "test", body: "not-a-dictionary")

        // When
        let result = await aiChatUserScriptHandler.responseReceived(params: "not-a-dictionary", message: message)

        // Then
        XCTAssertNil(result)
        await fulfillment(of: [expectation])
    }

    // MARK: - Sync

    func testGetSyncStatusPassesFeatureFlagToSyncHandler() {
        // Given
        mockFeatureFlagger.enabledFeatureFlags = []
        mockAIChatSyncHandler.syncStatus = AIChatSyncHandler.SyncStatus(syncAvailable: false)

        // When
        let response = aiChatUserScriptHandler.getSyncStatus(params: [], message: MockUserScriptMessage(name: "test", body: [:]))

        // Then
        XCTAssertEqual(mockAIChatSyncHandler.getSyncStatusFeatureAvailableCalls, [false])
        XCTAssertNotNil(response as? AIChatPayloadResponse)
    }

    func testGetSyncStatusReturnsPayloadFromSyncHandler() throws {
        // Given
        mockFeatureFlagger.enabledFeatureFlags = [.aiChatSync]
        mockAIChatSyncHandler.syncStatus = AIChatSyncHandler.SyncStatus(syncAvailable: true,
                                                                        userId: "user",
                                                                        deviceId: "device",
                                                                        deviceName: "My Device",
                                                                        deviceType: "iPhone")

        // When
        let response = aiChatUserScriptHandler.getSyncStatus(params: [], message: MockUserScriptMessage(name: "test", body: [:]))

        // Then
        XCTAssertEqual(mockAIChatSyncHandler.getSyncStatusFeatureAvailableCalls, [true])
        let payloadResponse = try XCTUnwrap(response as? AIChatPayloadResponse)
        let status = try XCTUnwrap(payloadResponse.payload as? AIChatSyncHandler.SyncStatus)
        XCTAssertTrue(payloadResponse.ok)
        XCTAssertTrue(status.syncAvailable)
        XCTAssertEqual(status.userId, "user")
        XCTAssertEqual(status.deviceId, "device")
        XCTAssertEqual(status.deviceName, "My Device")
        XCTAssertEqual(status.deviceType, "iPhone")
    }

    func testGetScopedSyncAuthTokenReturnsSyncUnavailableWhenFeatureOff() async throws {
        // Given
        mockFeatureFlagger.enabledFeatureFlags = []

        // When
        let response = await aiChatUserScriptHandler.getScopedSyncAuthToken(params: [], message: MockUserScriptMessage(name: "test", body: [:]))

        // Then
        let errorResponse = try XCTUnwrap(response as? AIChatErrorResponse)
        XCTAssertEqual(errorResponse.reason, "sync unavailable")
        XCTAssertEqual(mockAIChatSyncHandler.getScopedTokenCallCount, 0)
    }

    func testGetScopedSyncAuthTokenReturnsTokenPayloadWhenFeatureOn() async throws {
        // Given
        mockFeatureFlagger.enabledFeatureFlags = [.aiChatSync]
        mockAIChatSyncHandler.scopedToken = AIChatSyncHandler.SyncToken(token: "scoped-token")

        // When
        let response = await aiChatUserScriptHandler.getScopedSyncAuthToken(params: [], message: MockUserScriptMessage(name: "test", body: [:]))

        // Then
        XCTAssertEqual(mockAIChatSyncHandler.getScopedTokenCallCount, 1)
        let payloadResponse = try XCTUnwrap(response as? AIChatPayloadResponse)
        let tokenPayload = try XCTUnwrap(payloadResponse.payload as? AIChatSyncHandler.SyncToken)
        XCTAssertEqual(tokenPayload.token, "scoped-token")
    }

    func testGetScopedSyncAuthTokenReturnsSyncOffWhenRescopeReturnsUnauthenticatedWhileLoggedIn() async throws {
        // Given
        mockFeatureFlagger.enabledFeatureFlags = [.aiChatSync]
        mockAIChatSyncHandler.scopedTokenError = SyncError.unauthenticatedWhileLoggedIn

        // When
        let response = await aiChatUserScriptHandler.getScopedSyncAuthToken(params: [], message: MockUserScriptMessage(name: "test", body: [:]))

        // Then
        let errorResponse = try XCTUnwrap(response as? AIChatErrorResponse)
        XCTAssertEqual(errorResponse.reason, "sync off")
    }

    func testEncryptWithSyncMasterKeyReturnsSyncUnavailableWhenFeatureOff() throws {
        // Given
        mockFeatureFlagger.enabledFeatureFlags = []
        mockAIChatSyncHandler.syncTurnedOn = true

        // When
        let response = aiChatUserScriptHandler.encryptWithSyncMasterKey(
            params: ["data": "plain"],
            message: MockUserScriptMessage(name: "test", body: [:]))

        // Then
        let errorResponse = try XCTUnwrap(response as? AIChatErrorResponse)
        XCTAssertEqual(errorResponse.reason, "sync unavailable")
        XCTAssertTrue(mockAIChatSyncHandler.encryptCalls.isEmpty)
    }

    func testEncryptWithSyncMasterKeyReturnsSyncOffWhenSyncNotTurnedOn() throws {
        // Given
        mockFeatureFlagger.enabledFeatureFlags = [.aiChatSync]
        mockAIChatSyncHandler.syncTurnedOn = false

        // When
        let response = aiChatUserScriptHandler.encryptWithSyncMasterKey(
            params: ["data": "plain"],
            message: MockUserScriptMessage(name: "test", body: [:]))

        // Then
        let errorResponse = try XCTUnwrap(response as? AIChatErrorResponse)
        XCTAssertEqual(errorResponse.reason, "sync off")
        XCTAssertTrue(mockAIChatSyncHandler.encryptCalls.isEmpty)
    }

    func testEncryptWithSyncMasterKeyReturnsEncryptedPayloadWhenSyncOn() throws {
        // Given
        mockFeatureFlagger.enabledFeatureFlags = [.aiChatSync]
        mockAIChatSyncHandler.syncTurnedOn = true

        // When
        let response = aiChatUserScriptHandler.encryptWithSyncMasterKey(
            params: ["data": "plain"],
            message: MockUserScriptMessage(name: "test", body: [:]))

        // Then
        let payloadResponse = try XCTUnwrap(response as? AIChatPayloadResponse)
        let encryptedPayload = try XCTUnwrap(payloadResponse.payload as? AIChatSyncHandler.EncryptedData)
        XCTAssertEqual(encryptedPayload.encryptedData, "encrypted_plain")
        XCTAssertEqual(mockAIChatSyncHandler.encryptCalls, ["plain"])
    }

    func testDecryptWithSyncMasterKeyReturnsSyncUnavailableWhenFeatureOff() throws {
        // Given
        mockFeatureFlagger.enabledFeatureFlags = []
        mockAIChatSyncHandler.syncTurnedOn = true

        // When
        let response = aiChatUserScriptHandler.decryptWithSyncMasterKey(
            params: ["data": "encrypted_plain"],
            message: MockUserScriptMessage(name: "test", body: [:]))

        // Then
        let errorResponse = try XCTUnwrap(response as? AIChatErrorResponse)
        XCTAssertEqual(errorResponse.reason, "sync unavailable")
        XCTAssertTrue(mockAIChatSyncHandler.decryptCalls.isEmpty)
    }

    func testDecryptWithSyncMasterKeyReturnsSyncOffWhenSyncNotTurnedOn() throws {
        // Given
        mockFeatureFlagger.enabledFeatureFlags = [.aiChatSync]
        mockAIChatSyncHandler.syncTurnedOn = false

        // When
        let response = aiChatUserScriptHandler.decryptWithSyncMasterKey(
            params: ["data": "encrypted_plain"],
            message: MockUserScriptMessage(name: "test", body: [:]))

        // Then
        let errorResponse = try XCTUnwrap(response as? AIChatErrorResponse)
        XCTAssertEqual(errorResponse.reason, "sync off")
        XCTAssertTrue(mockAIChatSyncHandler.decryptCalls.isEmpty)
    }

    func testDecryptWithSyncMasterKeyReturnsDecryptedPayloadWhenSyncOn() throws {
        // Given
        mockFeatureFlagger.enabledFeatureFlags = [.aiChatSync]
        mockAIChatSyncHandler.syncTurnedOn = true

        // When
        let response = aiChatUserScriptHandler.decryptWithSyncMasterKey(
            params: ["data": "encrypted_plain"],
            message: MockUserScriptMessage(name: "test", body: [:]))

        // Then
        let payloadResponse = try XCTUnwrap(response as? AIChatPayloadResponse)
        let decryptedPayload = try XCTUnwrap(payloadResponse.payload as? AIChatSyncHandler.DecryptedData)
        XCTAssertEqual(decryptedPayload.decryptedData, "plain")
        XCTAssertEqual(mockAIChatSyncHandler.decryptCalls, ["encrypted_plain"])
    }

    func testSendToSyncSettingsReturnsOKResponse() throws {
        // When
        let response = aiChatUserScriptHandler.sendToSyncSettings(params: [], message: MockUserScriptMessage(name: "test", body: [:]))

        // Then
        let okResponse = try XCTUnwrap(response as? AIChatOKResponse)
        XCTAssertTrue(okResponse.ok)
    }

    func testSendToSetupSyncReturnsOKResponse() throws {
        // When
        let response = aiChatUserScriptHandler.sendToSetupSync(params: [], message: MockUserScriptMessage(name: "test", body: [:]))

        // Then
        let okResponse = try XCTUnwrap(response as? AIChatOKResponse)
        XCTAssertTrue(okResponse.ok)
    }

    func testSetAIChatHistoryEnabledCallsSyncHandler() throws {
        // Given
        XCTAssertTrue(mockAIChatSyncHandler.setAIChatHistoryEnabledCalls.isEmpty)

        // When
        let response = aiChatUserScriptHandler.setAIChatHistoryEnabled(
            params: ["enabled": true],
            message: MockUserScriptMessage(name: "test", body: [:]))

        // Then
        XCTAssertNil(response)
        XCTAssertEqual(mockAIChatSyncHandler.setAIChatHistoryEnabledCalls, [true])
    }

    // MARK: - Voice in an existing chat

    private func voiceInChatConfig(flagOn: Bool, displayMode: AIChatDisplayMode) -> AIChatNativeConfigValues? {
        MockDevicePlatform.isIphone = true
        mockUnifiedToggleInputFeature.isAvailable = true
        mockAIChatContextualModeFeature.isAvailable = true
        mockFeatureFlagger.enabledFeatureFlags = flagOn ? [.aiChatVoiceInExistingChat] : []
        aiChatUserScriptHandler.displayMode = displayMode
        return aiChatUserScriptHandler.getAIChatNativeConfigValues(params: [], message: MockUserScriptMessage(name: "test", body: [:])) as? AIChatNativeConfigValues
    }

    func testSupportsVoiceInChatFollowsTheFlagInTheFullTabChat() {
        XCTAssertEqual(voiceInChatConfig(flagOn: true, displayMode: .fullTab)?.supportsVoiceInChat, true)
        XCTAssertEqual(voiceInChatConfig(flagOn: false, displayMode: .fullTab)?.supportsVoiceInChat, false)
    }

    func testTheContextualSheetNeverSupportsVoiceInChat() {
        XCTAssertEqual(voiceInChatConfig(flagOn: true, displayMode: .contextual)?.supportsVoiceInChat, false)
    }

    func testVoiceInChatAvailabilityReachesTheInputBox() async {
        let cases: [([String: Any], AIChatVoiceInChatAvailability)] = [
            (["isAvailable": true], .available),
            (["isAvailable": false, "reason": "files", "message": "Unavailable in chats with files"],
             .unavailable(.files)),
            (["isAvailable": false, "reason": "encryptedModel", "message": "m"], .unavailable(.encryptedModel)),
            (["isAvailable": false, "reason": "unsupportedContent", "message": "m"], .unavailable(.unsupportedContent)),
            (["isAvailable": false, "reason": "unavailable"], .unavailable(.unavailable)),
            (["isAvailable": false, "reason": "somethingNew", "message": "m"], .unavailable(.unavailable)),
            (["isAvailable": false, "reason": "files"], .unavailable(.files)),
            (["isAvailable": false], .unavailable(.unavailable))
        ]
        for (params, expected) in cases {
            let inputBox = MockAIChatInputBox()
            aiChatUserScriptHandler.setAIChatInputBoxHandler(inputBox)

            _ = await aiChatUserScriptHandler.voiceInChatAvailability(params: params, message: MockUserScriptMessage(name: "test", body: params))

            XCTAssertEqual(inputBox.voiceInChatAvailability, expected, "\(params)")
        }
    }

    func testMalformedVoiceInChatAvailabilityKeepsTheLastKnownValue() async {
        let inputBox = MockAIChatInputBox()
        inputBox.voiceInChatAvailability = .available
        aiChatUserScriptHandler.setAIChatInputBoxHandler(inputBox)

        _ = await aiChatUserScriptHandler.voiceInChatAvailability(params: ["reason": "files"], message: MockUserScriptMessage(name: "test", body: [:]))

        XCTAssertEqual(inputBox.voiceInChatAvailability, .available)
    }

    private var voiceSessionStartedInCurrentChatValues: [String?] {
        pixelKitMock.actualFireCalls
            .filter { $0.pixel.name == Pixel.Event.voiceSessionStarted.name }
            .map { $0.additionalParameters?[PixelParameters.inCurrentChat] }
    }

    func testVoiceSessionStartedReportsWhetherItContinuesTheCurrentChatOncePerSession() async {
        let message = MockUserScriptMessage(name: "test", body: [:])
        aiChatUserScriptHandler.isVoiceRequestedInCurrentChat = true
        _ = await aiChatUserScriptHandler.voiceSessionStarted(params: [:], message: message)
        _ = await aiChatUserScriptHandler.voiceSessionStarted(params: [:], message: message)

        XCTAssertEqual(voiceSessionStartedInCurrentChatValues, ["true", "false"])
    }

    func testAnInCurrentChatRequestThatNeverStartsDoesNotMarkTheNextSession() async {
        let message = MockUserScriptMessage(name: "test", body: [:])
        aiChatUserScriptHandler.isVoiceRequestedInCurrentChat = true
        _ = await aiChatUserScriptHandler.voiceModeClosed(params: [:], message: message)
        _ = await aiChatUserScriptHandler.voiceSessionStarted(params: [:], message: message)

        aiChatUserScriptHandler.isVoiceRequestedInCurrentChat = true
        _ = aiChatUserScriptHandler.getAIChatNativeConfigValues(params: [], message: message)
        _ = await aiChatUserScriptHandler.voiceSessionStarted(params: [:], message: message)

        XCTAssertEqual(voiceSessionStartedInCurrentChatValues, ["false", "false"])
    }

    // MARK: - Bonus offer

    func testWhenBonusOfferFlagIsOnThenConfigSupportsBonusOffer() {
        // Given
        mockFeatureFlagger.enabledFeatureFlags = [.aiChatLimitExtensionPromo]

        // When
        let configValues = aiChatUserScriptHandler.getAIChatNativeConfigValues(params: [], message: MockUserScriptMessage(name: "test", body: [:])) as? AIChatNativeConfigValues

        // Then
        XCTAssertEqual(configValues?.supportsBonusOffer, true)
    }

    func testWhenBonusOfferFlagIsOffThenConfigDoesNotSupportBonusOffer() {
        // Given
        mockFeatureFlagger.enabledFeatureFlags = []

        // When
        let configValues = aiChatUserScriptHandler.getAIChatNativeConfigValues(params: [], message: MockUserScriptMessage(name: "test", body: [:])) as? AIChatNativeConfigValues

        // Then
        XCTAssertEqual(configValues?.supportsBonusOffer, false)
    }

    func testWhenBonusOfferFlagIsOnThenGetBonusRecordRepliesWithThePayload() throws {
        // Given
        mockFeatureFlagger.enabledFeatureFlags = [.aiChatLimitExtensionPromo]
        mockBonusHandler.payload = Self.bonusPayload

        // When
        let response = aiChatUserScriptHandler.getAIChatBonusRecord(params: [], message: MockUserScriptMessage(name: "test", body: [:]))

        // Then
        XCTAssertEqual(try XCTUnwrap(response as? AIChatBonusRecordPayload), Self.bonusPayload)
    }

    func testWhenTheBonusRecordCantBeReadThenGetBonusRecordRepliesNil() {
        // Given
        mockFeatureFlagger.enabledFeatureFlags = [.aiChatLimitExtensionPromo]
        mockBonusHandler.payload = nil

        // When
        let response = aiChatUserScriptHandler.getAIChatBonusRecord(params: [], message: MockUserScriptMessage(name: "test", body: [:]))

        // Then
        XCTAssertNil(response)
    }

    func testWhenTheClaimFailsThenGetNewBonusRecordRepliesNil() {
        // Given
        mockFeatureFlagger.enabledFeatureFlags = [.aiChatLimitExtensionPromo]
        mockBonusHandler.payload = nil

        // When
        let response = aiChatUserScriptHandler.getAIChatNewBonusRecord(params: ["campaignName": "launch"], message: MockUserScriptMessage(name: "test", body: [:]))

        // Then
        XCTAssertNil(response)
    }

    func testWhenBonusOfferFlagIsOffThenBonusRequestsReplyNilWithoutReachingTheHandler() {
        // Given
        mockFeatureFlagger.enabledFeatureFlags = []
        mockBonusHandler.payload = Self.bonusPayload
        let message = MockUserScriptMessage(name: "test", body: [:])

        // When
        let recordResponse = aiChatUserScriptHandler.getAIChatBonusRecord(params: [], message: message)
        let claimResponse = aiChatUserScriptHandler.getAIChatNewBonusRecord(params: ["campaignName": "launch"], message: message)

        // Then
        XCTAssertNil(recordResponse)
        XCTAssertNil(claimResponse)
        XCTAssertEqual(mockBonusHandler.getRecordCallCount, 0)
        XCTAssertEqual(mockBonusHandler.claimCallCount, 0)
    }

    func testWhenBonusOfferFlagIsOnThenClaimPassesTheParamsAndRepliesWithThePayload() throws {
        // Given
        mockFeatureFlagger.enabledFeatureFlags = [.aiChatLimitExtensionPromo]
        mockBonusHandler.payload = Self.bonusPayload

        // When
        let response = aiChatUserScriptHandler.getAIChatNewBonusRecord(params: ["campaignName": "launch"], message: MockUserScriptMessage(name: "test", body: [:]))

        // Then
        XCTAssertEqual(try XCTUnwrap(response as? AIChatBonusRecordPayload), Self.bonusPayload)
        XCTAssertEqual(mockBonusHandler.claimParams.first as? [String: String], ["campaignName": "launch"])
    }

    func testWhenBonusOfferFlagIsOnThenNotificationsReachTheHandler() {
        // Given
        mockFeatureFlagger.enabledFeatureFlags = [.aiChatLimitExtensionPromo]
        let message = MockUserScriptMessage(name: "test", body: [:])

        // When
        _ = aiChatUserScriptHandler.aiChatBonusRedeemOutcome(params: ["bonusId": "id"], message: message)
        _ = aiChatUserScriptHandler.aiChatBonusDismiss(params: ["campaignName": "launch"], message: message)
        _ = aiChatUserScriptHandler.aiChatBonusEnd(params: [], message: message)

        // Then
        XCTAssertEqual(mockBonusHandler.redeemOutcomeCallCount, 1)
        XCTAssertEqual(mockBonusHandler.dismissCallCount, 1)
        XCTAssertEqual(mockBonusHandler.dismissParams.first as? [String: String], ["campaignName": "launch"])
        XCTAssertEqual(mockBonusHandler.endCallCount, 1)
    }

    func testWhenBonusOfferFlagIsOffThenNotificationsStillReachTheHandler() {
        // Given
        mockFeatureFlagger.enabledFeatureFlags = []
        let message = MockUserScriptMessage(name: "test", body: [:])

        // When
        _ = aiChatUserScriptHandler.aiChatBonusRedeemOutcome(params: ["bonusId": "id"], message: message)
        _ = aiChatUserScriptHandler.aiChatBonusDismiss(params: ["campaignName": "launch"], message: message)
        _ = aiChatUserScriptHandler.aiChatBonusEnd(params: [], message: message)

        // Then
        XCTAssertEqual(mockBonusHandler.redeemOutcomeCallCount, 1)
        XCTAssertEqual(mockBonusHandler.dismissCallCount, 1)
        XCTAssertEqual(mockBonusHandler.dismissParams.first as? [String: String], ["campaignName": "launch"])
        XCTAssertEqual(mockBonusHandler.endCallCount, 1)
    }

    func testWhenBonusOfferFlagIsOnThenARecordChangeIsForwarded() {
        // Given
        mockFeatureFlagger.enabledFeatureFlags = [.aiChatLimitExtensionPromo]
        var received: [AIChatBonusRecordPayload] = []
        aiChatUserScriptHandler.setBonusRecordChangedHandler { received.append($0) }

        // When
        mockBonusHandler.payloadSubject.send(Self.bonusPayload)

        // Then
        XCTAssertEqual(received, [Self.bonusPayload])
    }

    func testWhenBonusOfferFlagIsOffThenARecordChangeIsNotForwarded() {
        // Given
        mockFeatureFlagger.enabledFeatureFlags = []
        var received: [AIChatBonusRecordPayload] = []
        aiChatUserScriptHandler.setBonusRecordChangedHandler { received.append($0) }

        // When
        mockBonusHandler.payloadSubject.send(Self.bonusPayload)

        // Then
        XCTAssertTrue(received.isEmpty)
    }

    // MARK: - Push Message: submitChangeModelAction (native → FE active-chat model change)

    func testChangeModelActionPushMessageUsesSubmitChangeModelActionMethodName() {
        let message = AIChatUserScript.AIChatPushMessage.changeModelAction(modelId: "claude-haiku-4-5")
        XCTAssertEqual(message.methodName, "submitChangeModelAction")
    }

    func testChangeModelActionPushMessageEncodesModelIdAsObject() throws {
        let message = AIChatUserScript.AIChatPushMessage.changeModelAction(modelId: "claude-haiku-4-5")

        let params = try XCTUnwrap(
            message.params as? AIChatUserScript.AIChatPushMessage.ChangeModelActionParams,
            "changeModelAction must carry a ChangeModelActionParams object, not a bare string"
        )
        let json = try XCTUnwrap(
            JSONSerialization.jsonObject(with: JSONEncoder().encode(params)) as? [String: String]
        )
        XCTAssertEqual(json, ["modelId": "claude-haiku-4-5"])
    }

    // MARK: - Push Message: submitOpenSettingsAction

    func testOpenSettingsActionWithoutParamsPushesNoParams() {
        let message = AIChatUserScript.AIChatPushMessage.openSettingsAction(nil)
        XCTAssertEqual(message.methodName, "submitOpenSettingsAction")
        XCTAssertNil(message.params)
    }

    func testOpenSettingsActionAtDefaultModelPickerPushesSectionAndAction() throws {
        let message = AIChatUserScript.AIChatPushMessage.openSettingsAction(.defaultModelPicker)

        let params = try XCTUnwrap(message.params as? AIChatOpenSettingsParams)
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(params)) as? [String: String])
        XCTAssertEqual(message.methodName, "submitOpenSettingsAction")
        XCTAssertEqual(json, ["section": "chats", "action": "openDefaultModelPicker"])
    }

    // MARK: - Push Message: submitNativeInputFocused (native input focus → FE closes its dialogs)

    @MainActor
    func testWhenNativeInputFocusChangesThenFocusedFlagIsPushedToFrontEnd() async {
        let webView = NativeInputFocusedRecordingWebView()
        let broker = UserScriptMessageBroker(context: "aiChat", requiresRunInPageContentWorld: true)
        let inputBox = MockAIChatInputBox()
        let script = makeTestUserScript()
        script.webView = webView
        script.broker = broker
        script.inputBoxHandler = inputBox
        var pushed: [Bool] = []
        let delivered = expectation(description: "Both focus changes reach the FE")
        delivered.expectedFulfillmentCount = 2
        webView.onFocused = { pushed.append($0); delivered.fulfill() }

        inputBox.didChangeInputFocus.send(true)
        inputBox.didChangeInputFocus.send(false)
        await fulfillment(of: [delivered], timeout: 1)

        XCTAssertEqual(pushed, [true, false])
        withExtendedLifetime(broker) {}
    }
}

@MainActor
private final class NativeInputFocusedRecordingWebView: WKWebView {
    var onFocused: ((Bool) -> Void)?
    private let javaScriptContext = JSContext()!

    override func evaluateJavaScript(_ javaScriptString: String, completionHandler: ((Any?, Error?) -> Void)? = nil) {
        javaScriptContext.evaluateScript("""
            var capturedFocused = null;
            var navigator = { duckduckgo: { messageHandlers: {
                submitNativeInputFocused: function(event) { capturedFocused = event.params.focused; }
            } } };
            """)
        javaScriptContext.evaluateScript(javaScriptString)
        if let value = javaScriptContext.objectForKeyedSubscript("capturedFocused"), value.isBoolean {
            onFocused?(value.toBool())
        }
        completionHandler?(nil, nil)
    }
}

private final class CapturingAIChatUserScriptErrorEventMapper: EventMapping<AIChatUserScriptErrorEvent> {

    private(set) var events: [AIChatUserScriptErrorEvent] = []

    init() {
        super.init { _, _, _, _ in }
        eventMapper = { [weak self] event, _, _, _ in
            self?.events.append(event)
        }
    }
}

struct MockUserScriptMessage: UserScriptMessage {
    public var messageName: String
    public var messageBody: Any
    public var messageHost: String
    public var isMainFrame: Bool
    public var messageWebView: WKWebView?

    // Initializer for the mock
    public init(messageName: String, messageBody: Any, messageHost: String, isMainFrame: Bool, messageWebView: WKWebView?) {
        self.messageName = messageName
        self.messageBody = messageBody
        self.messageHost = messageHost
        self.isMainFrame = isMainFrame
        self.messageWebView = messageWebView
    }

    // Convenience initializer
    public init(name: String, body: Any) {
        self.messageName = name
        self.messageBody = body
        self.messageHost = "localhost" // Default value
        self.isMainFrame = true // Default value
        self.messageWebView = nil // Default value
    }
}
// swiftlint: enable inclusive_language

private final class StubURLWebView: WKWebView {
    var stubbedURL: URL?
    override var url: URL? { stubbedURL }
}

private final class MockDevicePlatform: DevicePlatformProviding {
    static var isIphone = false
}

/// Mock implementation of AIChatContextualModeFeatureProviding for testing
final class MockAIChatContextualModeFeatureProviding: AIChatContextualModeFeatureProviding {
    var isAvailable: Bool = false
}

/// Mock implementation of AIChatSyncHandling for testing
final class MockAIChatSyncHandling: AIChatSyncHandling {

    var syncTurnedOn = false
    var authStatePublisher: AnyPublisher<SyncAuthState, Never> {
        Empty().eraseToAnyPublisher()
    }

    var syncStatus: AIChatSyncHandler.SyncStatus = AIChatSyncHandler.SyncStatus(syncAvailable: false)
    var scopedToken: AIChatSyncHandler.SyncToken = AIChatSyncHandler.SyncToken(token: "token")
    var scopedTokenError: Error?
    var encryptValue: (String) throws -> String = { "encrypted_\($0)" }
    var decryptValue: (String) throws -> String = { $0.dropping(prefix: "encrypted_") }

    private(set) var getSyncStatusFeatureAvailableCalls: [Bool] = []
    private(set) var getScopedTokenCallCount: Int = 0
    private(set) var encryptCalls: [String] = []
    private(set) var decryptCalls: [String] = []
    private(set) var setAIChatHistoryEnabledCalls: [Bool] = []

    func isSyncTurnedOn() -> Bool {
        syncTurnedOn
    }

    func getSyncStatus(featureAvailable: Bool) throws -> AIChatSyncHandler.SyncStatus {
        getSyncStatusFeatureAvailableCalls.append(featureAvailable)
        return syncStatus
    }

    func getScopedToken() async throws -> AIChatSyncHandler.SyncToken {
        getScopedTokenCallCount += 1
        if let scopedTokenError {
            throw scopedTokenError
        }
        return scopedToken
    }

    func encrypt(_ string: String) throws -> AIChatSyncHandler.EncryptedData {
        encryptCalls.append(string)
        return AIChatSyncHandler.EncryptedData(encryptedData: try encryptValue(string))
    }

    func decrypt(_ string: String) throws -> AIChatSyncHandler.DecryptedData {
        decryptCalls.append(string)
        return AIChatSyncHandler.DecryptedData(decryptedData: try decryptValue(string))
    }

    func setAIChatHistoryEnabled(_ enabled: Bool) {
        setAIChatHistoryEnabledCalls.append(enabled)
    }
}

// MARK: - getAIChatPageContext Tests

extension AIChatUserScriptHandlerTests {

    func testGetAIChatPageContextReturnsNilContextWhenNoHandler() async {
        let response = await aiChatUserScriptHandler.getAIChatPageContext(params: [], message: MockUserScriptMessage(name: "test", body: [:])) as? PageContextResponse

        XCTAssertNotNil(response)
        XCTAssertNil(response?.pageContext)
    }

    func testGetAIChatPageContextReturnsContextWhenProviderSet() async {
        let expectedContext = AIChatPageContextData(
            title: "Test Page",
            favicon: [],
            url: "https://example.com",
            content: "Test content",
            truncated: false,
            fullContentLength: 12
        )
        aiChatUserScriptHandler.setPageContextProvider { _ in expectedContext }

        let response = await aiChatUserScriptHandler.getAIChatPageContext(params: [], message: MockUserScriptMessage(name: "test", body: [:])) as? PageContextResponse

        XCTAssertNotNil(response)
        XCTAssertNotNil(response?.pageContext)
        XCTAssertEqual(response?.pageContext?.title, "Test Page")
        XCTAssertEqual(response?.pageContext?.url, "https://example.com")
        XCTAssertEqual(response?.pageContext?.content, "Test content")
    }

    func testGetAIChatPageContextReturnsNilContextWhenProviderReturnsNil() async {
        aiChatUserScriptHandler.setPageContextProvider { _ in nil }

        let response = await aiChatUserScriptHandler.getAIChatPageContext(params: [], message: MockUserScriptMessage(name: "test", body: [:])) as? PageContextResponse

        XCTAssertNotNil(response)
        XCTAssertNil(response?.pageContext)
    }
}

// MARK: - Terms of Service card on a handed-off prompt

extension AIChatUserScriptHandlerTests {

    /// What the SERP's Search Assist follow-up sends when it opens Duck.ai.
    private var searchAssistHandoffPayload: AIChatPayload {
        ["aiChatPrompt": "More bread recipes", "aiChatAutoPrompt": true, "aiChatMetadata": "{\"duckAssist\":{}}"]
    }

    private func requestHandoffData() {
        _ = aiChatUserScriptHandler.getAIChatNativeHandoffData(params: [], message: MockUserScriptMessage(name: "test", body: [:]))
    }

    func testWhenTheSERPHandsOffAnAutoSubmittedPromptBeforeTheTermsAreAcceptedThenTheInputBoxLearnsThePageAsksForThem() {
        let inputBox = MockAIChatInputBox()
        aiChatUserScriptHandler.setAIChatInputBoxHandler(inputBox)
        mockPayloadHandler.setData(searchAssistHandoffPayload)

        requestHandoffData()

        XCTAssertTrue(inputBox.isTermsOfServiceShownOnPage)
    }

    func testWhenTheTermsAreAlreadyAcceptedThenAHandedOffPromptLeavesTheTermsToTheInputBox() {
        mockUserDefaults.set(true, forKey: "aichat.hasAcceptedTermsAndConditions")
        let inputBox = MockAIChatInputBox()
        aiChatUserScriptHandler.setAIChatInputBoxHandler(inputBox)
        mockPayloadHandler.setData(searchAssistHandoffPayload)

        requestHandoffData()

        XCTAssertFalse(inputBox.isTermsOfServiceShownOnPage)
    }

    /// The page only holds a prompt behind its card when it would otherwise send it on its own.
    func testWhenTheHandedOffPayloadSendsNoPromptOnItsOwnThenThePageAsksForNothing() {
        let payloads: [AIChatPayload] = [
            ["aiChatPrompt": "More bread recipes", "aiChatAutoPrompt": false],
            ["aiChatPrompt": "More bread recipes"],
            ["aiChatPrompt": "", "aiChatAutoPrompt": true],
            ["aiChatAutoPrompt": true],
            ["key": "value"]
        ]
        let inputBox = MockAIChatInputBox()
        aiChatUserScriptHandler.setAIChatInputBoxHandler(inputBox)

        for payload in payloads {
            inputBox.isTermsOfServiceShownOnPage = true
            mockPayloadHandler.setData(payload)

            requestHandoffData()

            XCTAssertFalse(inputBox.isTermsOfServiceShownOnPage, "\(payload)")
        }
    }

    /// The payload is consumed once, so a reload brings the page back without its card.
    func testWhenThePageLoadsAgainWithoutAHandoffThenTheInputBoxLearnsTheCardIsGone() {
        let inputBox = MockAIChatInputBox()
        aiChatUserScriptHandler.setAIChatInputBoxHandler(inputBox)
        mockPayloadHandler.setData(searchAssistHandoffPayload)
        requestHandoffData()

        requestHandoffData()

        XCTAssertFalse(inputBox.isTermsOfServiceShownOnPage)
    }

    /// A new tab binds the input before it's given the payload, and the page loads after both.
    func testWhenAHandoffIsAnnouncedBeforeThePageLoadsThenTheInputBoxLearnsThePageWillAskForTheTerms() {
        let inputBox = MockAIChatInputBox()
        aiChatUserScriptHandler.setAIChatInputBoxHandler(inputBox)

        aiChatUserScriptHandler.willHandOff(searchAssistHandoffPayload)

        XCTAssertTrue(inputBox.isTermsOfServiceShownOnPage)
    }

    /// A replacement script takes over the page's state when it's rebuilt under a page that won't load again.
    func testWhenThePagesTermsCardIsCarriedOverThenTheBoundInputBoxLearnsIt() {
        let inputBox = MockAIChatInputBox()
        aiChatUserScriptHandler.setAIChatInputBoxHandler(inputBox)

        aiChatUserScriptHandler.isTermsOfServiceShownOnPage = true

        XCTAssertTrue(inputBox.isTermsOfServiceShownOnPage)
    }

    /// The input box binds to a tab whenever it comes on screen, which can be after the page asked for the handoff.
    func testWhenAnInputBoxAttachesAfterTheHandoffThenItLearnsThePageAsksForTheTerms() {
        mockPayloadHandler.setData(searchAssistHandoffPayload)
        requestHandoffData()
        let inputBox = MockAIChatInputBox()

        aiChatUserScriptHandler.setAIChatInputBoxHandler(inputBox)

        XCTAssertTrue(inputBox.isTermsOfServiceShownOnPage)
    }
}

// MARK: - aiChatPromoVisibility Tests

extension AIChatUserScriptHandlerTests {

    @MainActor
    private func reportPromo(_ params: Any) async {
        _ = await aiChatUserScriptHandler.aiChatPromoVisibility(params: params, message: MockUserScriptMessage(name: "test", body: [:]))
    }

    @MainActor
    func testWhenThePageHasNotReportedItsPromosThenTheInputBoxKnowsNothing() {
        let inputBox = MockAIChatInputBox()
        aiChatUserScriptHandler.displayMode = .fullTab

        aiChatUserScriptHandler.setAIChatInputBoxHandler(inputBox)

        XCTAssertNil(inputBox.isAIChatPromoVisible)
    }

    @MainActor
    func testWhenTheFullTabPageReportsItsPromosThenTheInputBoxLearnsTheLatestValue() async {
        let inputBox = MockAIChatInputBox()
        aiChatUserScriptHandler.displayMode = .fullTab
        aiChatUserScriptHandler.setAIChatInputBoxHandler(inputBox)

        await reportPromo(["visible": true])
        XCTAssertEqual(inputBox.isAIChatPromoVisible, true)

        await reportPromo(["visible": false])
        XCTAssertEqual(inputBox.isAIChatPromoVisible, false)
    }

    @MainActor
    func testWhenTheContextualSheetReportsItsPromosThenTheInputBoxIgnoresThem() async {
        let inputBox = MockAIChatInputBox()
        aiChatUserScriptHandler.displayMode = .contextual
        aiChatUserScriptHandler.setAIChatInputBoxHandler(inputBox)

        await reportPromo(["visible": false])

        XCTAssertNil(inputBox.isAIChatPromoVisible)
    }

    @MainActor
    func testWhenThePromoReportIsUnreadableThenTheLastValueStands() async {
        let inputBox = MockAIChatInputBox()
        aiChatUserScriptHandler.displayMode = .fullTab
        aiChatUserScriptHandler.setAIChatInputBoxHandler(inputBox)
        await reportPromo(["visible": false])

        await reportPromo(["visible": "no"])
        await reportPromo([String: Any]())

        XCTAssertEqual(inputBox.isAIChatPromoVisible, false)
    }

    /// The page doesn't repeat an unchanged value, so a new chat on it, or the input coming back to the tab, must keep it.
    @MainActor
    func testWhenTheInputBoxBindsAgainThenItLearnsThePagesLastPromoValue() async {
        aiChatUserScriptHandler.displayMode = .fullTab
        aiChatUserScriptHandler.setAIChatInputBoxHandler(MockAIChatInputBox())
        await reportPromo(["visible": false])
        let inputBox = MockAIChatInputBox()

        aiChatUserScriptHandler.setAIChatInputBoxHandler(inputBox)

        XCTAssertEqual(inputBox.isAIChatPromoVisible, false)
    }

    /// The page's load messages can arrive after its first promo report, so they must not clear it.
    @MainActor
    func testWhenThePageAsksForItsHandoffAfterReportingPromosThenTheReportStands() async {
        let inputBox = MockAIChatInputBox()
        aiChatUserScriptHandler.displayMode = .fullTab
        aiChatUserScriptHandler.setAIChatInputBoxHandler(inputBox)
        await reportPromo(["visible": false])

        requestHandoffData()

        XCTAssertEqual(inputBox.isAIChatPromoVisible, false)
    }

    /// The tab clears the value when a new document commits; the bound input box learns it at once.
    @MainActor
    func testWhenThePromoValueIsClearedThenTheInputBoxLearnsNothingIsKnown() async {
        let inputBox = MockAIChatInputBox()
        aiChatUserScriptHandler.displayMode = .fullTab
        aiChatUserScriptHandler.setAIChatInputBoxHandler(inputBox)
        await reportPromo(["visible": false])

        aiChatUserScriptHandler.isAIChatPromoVisible = nil

        XCTAssertNil(inputBox.isAIChatPromoVisible)
    }

    @MainActor
    private func reportStatus(_ status: String) async {
        _ = await aiChatUserScriptHandler.getResponseState(params: ["status": status], message: MockUserScriptMessage(name: "test", body: [:]))
    }

    /// The page reports its state only when it changes, so the input coming back to the tab must learn the last one.
    @MainActor
    func testWhenTheInputBoxBindsAgainThenItLearnsThePagesLastResponseState() async {
        aiChatUserScriptHandler.setAIChatInputBoxHandler(MockAIChatInputBox())
        await reportStatus("ready")
        let inputBox = MockAIChatInputBox()

        aiChatUserScriptHandler.setAIChatInputBoxHandler(inputBox)

        XCTAssertEqual(inputBox.aiChatStatus, .ready)
    }

    /// The tab clears the state when a new document commits, so a stale one never reaches the input.
    @MainActor
    func testWhenTheResponseStateIsClearedThenAnInputBoxThatBindsLearnsNothing() async {
        await reportStatus("ready")

        aiChatUserScriptHandler.aiChatStatusOnPage = nil
        let inputBox = MockAIChatInputBox()
        aiChatUserScriptHandler.setAIChatInputBoxHandler(inputBox)

        XCTAssertEqual(inputBox.aiChatStatus, .unknown)
    }
}

// MARK: - handleTermsAcceptedIfNeeded Tests

extension AIChatUserScriptHandlerTests {

    private var termsAcceptedKey: String { "aichat.hasAcceptedTermsAndConditions" }

    func testWhenMetricIsNotTermsAcceptedThenKeyValueStoreIsNotUpdated() async {
        // Given
        let params: [String: Any] = ["metricName": "userDidSubmitPrompt"]

        // When
        _ = await aiChatUserScriptHandler.reportMetric(params: params, message: MockUserScriptMessage(name: "test", body: [:]))

        // Then
        XCTAssertNil(mockUserDefaults.object(forKey: termsAcceptedKey))
    }

    func testWhenTermsAcceptedFirstTimeThenKeyValueStoreIsSetToTrue() async {
        // Given
        let params: [String: Any] = ["metricName": "userDidAcceptTermsAndConditions"]

        // When
        _ = await aiChatUserScriptHandler.reportMetric(params: params, message: MockUserScriptMessage(name: "test", body: [:]))

        // Then
        XCTAssertEqual(mockUserDefaults.object(forKey: termsAcceptedKey) as? Bool, true)
    }

    func testWhenTermsAcceptedAgainThenKeyValueStoreRemainsTrue() async {
        // Given
        mockUserDefaults.set(true, forKey: termsAcceptedKey)
        let params: [String: Any] = ["metricName": "userDidAcceptTermsAndConditions"]

        // When
        _ = await aiChatUserScriptHandler.reportMetric(params: params, message: MockUserScriptMessage(name: "test", body: [:]))

        // Then
        XCTAssertEqual(mockUserDefaults.object(forKey: termsAcceptedKey) as? Bool, true)
    }
}

// MARK: - Duplicate acceptance context Tests

extension AIChatUserScriptHandlerTests {

    private var duplicateContextPixelName: String { "aichat_terms_accepted_duplicate_context" }

    private func duplicateContextFireCalls() -> [ExpectedFireCall] {
        pixelKitMock.actualFireCalls.filter { $0.pixel.name == duplicateContextPixelName }
    }

    @MainActor
    private func loadPageAndReportAcceptance() async {
        let message = MockUserScriptMessage(name: "test", body: [:])
        _ = aiChatUserScriptHandler.getAIChatNativeConfigValues(params: [], message: message)
        _ = await aiChatUserScriptHandler.reportMetric(params: ["metricName": "userDidAcceptTermsAndConditions"], message: message)
    }

    @MainActor
    func testWhenWebAsksAnAcceptedUserAgainThenContextReportsThePageLoadState() async throws {
        mockUserDefaults.set(true, forKey: "aichat.hasAcceptedTermsAndConditions")
        let webStorage = DuckAiNativeMemoryStorageHandler()
        aiChatUserScriptHandler = makeAIChatUserScriptHandler(isNativeStorageBridgeAvailable: true,
                                                              termsOfServiceWebRecordSource: webStorage)

        await loadPageAndReportAcceptance()

        let fireCall = try XCTUnwrap(duplicateContextFireCalls().first)
        XCTAssertEqual(fireCall.frequency, .dailyAndCount)
        XCTAssertEqual(fireCall.pixel.parameters, [
            "native_storage": "available",
            "tab": "standard",
            "web_record_at_load": "missing",
            "entries_migration_at_load": "pending"
        ])
    }

    /// Read at load: the web app writes its own acceptance before it reports one.
    @MainActor
    func testWhenWebRecordIsWrittenAfterLoadThenContextKeepsTheValueReadAtLoad() async throws {
        mockUserDefaults.set(true, forKey: "aichat.hasAcceptedTermsAndConditions")
        let webStorage = DuckAiNativeMemoryStorageHandler()
        try webStorage.markMigrationDone(key: DuckAiMigrationKey.entries)
        aiChatUserScriptHandler = makeAIChatUserScriptHandler(isNativeStorageBridgeAvailable: true,
                                                              termsOfServiceWebRecordSource: webStorage)
        let message = MockUserScriptMessage(name: "test", body: [:])

        _ = aiChatUserScriptHandler.getAIChatNativeConfigValues(params: [], message: message)
        try webStorage.putEntry(key: DuckAiNativeStorageConsent.termsOfServiceEntryKey, value: "true")
        _ = await aiChatUserScriptHandler.reportMetric(params: ["metricName": "userDidAcceptTermsAndConditions"], message: message)

        let fireCall = try XCTUnwrap(duplicateContextFireCalls().first)
        XCTAssertEqual(fireCall.pixel.parameters?["web_record_at_load"], "missing")
        XCTAssertEqual(fireCall.pixel.parameters?["entries_migration_at_load"], "done")
    }

    @MainActor
    func testWhenPageHasNoNativeStorageBridgeThenContextReportsItUnavailableInAFireTab() async throws {
        mockUserDefaults.set(true, forKey: "aichat.hasAcceptedTermsAndConditions")
        aiChatUserScriptHandler = makeAIChatUserScriptHandler(isNativeStorageBridgeAvailable: false,
                                                              termsOfServiceWebRecordSource: DuckAiNativeMemoryStorageHandler())
        aiChatUserScriptHandler.isFireModeProvider = { true }

        await loadPageAndReportAcceptance()

        let fireCall = try XCTUnwrap(duplicateContextFireCalls().first)
        XCTAssertEqual(fireCall.pixel.parameters, [
            "native_storage": "unavailable",
            "tab": "fire",
            "web_record_at_load": "unknown",
            "entries_migration_at_load": "unknown"
        ])
    }

    @MainActor
    func testWhenFirstAcceptanceThenNoContextIsReported() async {
        aiChatUserScriptHandler = makeAIChatUserScriptHandler(isNativeStorageBridgeAvailable: true,
                                                              termsOfServiceWebRecordSource: DuckAiNativeMemoryStorageHandler())

        await loadPageAndReportAcceptance()

        XCTAssertTrue(duplicateContextFireCalls().isEmpty)
    }
}

// MARK: - Terms of Service record restore Tests

extension AIChatUserScriptHandlerTests {

    private var termsOfServiceEntryKey: String { DuckAiNativeStorageConsent.termsOfServiceEntryKey }

    @MainActor
    private func loadPage() {
        _ = aiChatUserScriptHandler.getAIChatNativeConfigValues(params: [], message: MockUserScriptMessage(name: "test", body: [:]))
    }

    @MainActor
    func testWhenAcceptedUserLoadsAPageWithoutAWebRecordThenTheRecordIsRestored() throws {
        mockFeatureFlagger.enabledFeatureFlags = [.duckAITermsOfServiceRecordRestore]
        mockUserDefaults.set(true, forKey: "aichat.hasAcceptedTermsAndConditions")
        let webStorage = DuckAiNativeMemoryStorageHandler()
        aiChatUserScriptHandler = makeAIChatUserScriptHandler(isNativeStorageBridgeAvailable: true,
                                                              termsOfServiceWebRecordSource: webStorage)

        loadPage()

        XCTAssertEqual(try webStorage.getEntry(key: termsOfServiceEntryKey) as? String, "true")
    }

    /// An acceptance made in a Fire tab lives only in the Fire store; Fire tabs read this record through from normal storage.
    @MainActor
    func testWhenRecordIsRestoredThenAFireStoreReadingThroughSeesTheAcceptance() throws {
        mockFeatureFlagger.enabledFeatureFlags = [.duckAITermsOfServiceRecordRestore]
        mockUserDefaults.set(true, forKey: "aichat.hasAcceptedTermsAndConditions")
        let normalStorage = DuckAiNativeMemoryStorageHandler()
        let fireStorage = DuckAiNativeMemoryStorageHandler(seedSource: normalStorage)
        aiChatUserScriptHandler = makeAIChatUserScriptHandler(isNativeStorageBridgeAvailable: true,
                                                              termsOfServiceWebRecordSource: normalStorage)
        aiChatUserScriptHandler.isFireModeProvider = { true }

        loadPage()

        XCTAssertEqual(try fireStorage.getAllEntries()[termsOfServiceEntryKey] as? String, "true")
    }

    @MainActor
    func testWhenRestoreFlagIsOffThenTheMissingRecordStaysMissing() throws {
        mockUserDefaults.set(true, forKey: "aichat.hasAcceptedTermsAndConditions")
        let webStorage = DuckAiNativeMemoryStorageHandler()
        aiChatUserScriptHandler = makeAIChatUserScriptHandler(isNativeStorageBridgeAvailable: true,
                                                              termsOfServiceWebRecordSource: webStorage)

        loadPage()

        XCTAssertNil(try webStorage.getEntry(key: termsOfServiceEntryKey))
    }

    @MainActor
    func testWhenUserHasNotAcceptedThenNoRecordIsWritten() throws {
        mockFeatureFlagger.enabledFeatureFlags = [.duckAITermsOfServiceRecordRestore]
        let webStorage = DuckAiNativeMemoryStorageHandler()
        aiChatUserScriptHandler = makeAIChatUserScriptHandler(isNativeStorageBridgeAvailable: true,
                                                              termsOfServiceWebRecordSource: webStorage)

        loadPage()

        XCTAssertNil(try webStorage.getEntry(key: termsOfServiceEntryKey))
    }

    /// Without the bridge the page reads WebView localStorage, which native can't reach.
    @MainActor
    func testWhenPageHasNoNativeStorageBridgeThenNoRecordIsWritten() throws {
        mockFeatureFlagger.enabledFeatureFlags = [.duckAITermsOfServiceRecordRestore]
        mockUserDefaults.set(true, forKey: "aichat.hasAcceptedTermsAndConditions")
        let webStorage = DuckAiNativeMemoryStorageHandler()
        aiChatUserScriptHandler = makeAIChatUserScriptHandler(isNativeStorageBridgeAvailable: false,
                                                              termsOfServiceWebRecordSource: webStorage)

        loadPage()

        XCTAssertNil(try webStorage.getEntry(key: termsOfServiceEntryKey))
    }

    /// A web record the app didn't write is the web app's own; leave its value untouched.
    @MainActor
    func testWhenWebRecordAlreadyHoldsAnAcceptanceThenItIsLeftAsIs() throws {
        mockFeatureFlagger.enabledFeatureFlags = [.duckAITermsOfServiceRecordRestore]
        mockUserDefaults.set(true, forKey: "aichat.hasAcceptedTermsAndConditions")
        let webStorage = DuckAiNativeMemoryStorageHandler()
        try webStorage.putEntry(key: termsOfServiceEntryKey, value: true)
        aiChatUserScriptHandler = makeAIChatUserScriptHandler(isNativeStorageBridgeAvailable: true,
                                                              termsOfServiceWebRecordSource: webStorage)

        loadPage()

        XCTAssertEqual(try webStorage.getEntry(key: termsOfServiceEntryKey) as? Bool, true)
    }

    /// A duplicate that still happens after a restore reads "accepted", which tells the restore didn't help.
    @MainActor
    func testWhenRecordIsRestoredThenContextReportsTheRecordTheWebAppReads() async throws {
        mockFeatureFlagger.enabledFeatureFlags = [.duckAITermsOfServiceRecordRestore]
        mockUserDefaults.set(true, forKey: "aichat.hasAcceptedTermsAndConditions")
        aiChatUserScriptHandler = makeAIChatUserScriptHandler(isNativeStorageBridgeAvailable: true,
                                                              termsOfServiceWebRecordSource: DuckAiNativeMemoryStorageHandler())

        await loadPageAndReportAcceptance()

        let fireCall = try XCTUnwrap(duplicateContextFireCalls().first)
        XCTAssertEqual(fireCall.pixel.parameters?["web_record_at_load"], "accepted")
    }
}

// MARK: - Native Terms of Service Tests

extension AIChatUserScriptHandlerTests {

    private var askPrompt: AIChatNativePrompt { AIChatNativePrompt.queryPrompt("hello", autoSubmit: true).withTermsAccepted(true) }
    private var promptSentWithoutAsk: AIChatNativePrompt { AIChatNativePrompt.queryPrompt("hello", autoSubmit: true) }

    private func enableNativeTermsOfService() {
        mockFeatureFlagger.enabledFeatureFlags = [.duckAINativeTermsOfService]
        MockDevicePlatform.isIphone = true
        mockUnifiedToggleInputFeature.isAvailable = true
        aiChatUserScriptHandler = makeAIChatUserScriptHandler()
    }

    private func recordAcceptedInNativeInput() {
        DuckAiTermsOfServiceStore(keyValueStore: mockUserDefaults).recordAcceptedInNativeInput()
    }

    @MainActor
    private func pullPrompt() -> AIChatNativePrompt? {
        aiChatUserScriptHandler.getAIChatNativePrompt(params: [], message: MockUserScriptMessage(name: "test", body: [:])) as? AIChatNativePrompt
    }

    func testWhenPromptIsSentWithAskAndTermsAreAcceptedThenMarkerIsTrue() {
        enableNativeTermsOfService()
        recordAcceptedInNativeInput()

        XCTAssertEqual(aiChatUserScriptHandler.termsAcceptedMarker(for: askPrompt), true)
    }

    /// A chip, Summarize or voice prompt never claims acceptance, even from a user who accepted.
    func testWhenPromptIsSentWithoutAskThenMarkerIsFalseEvenAfterAcceptance() {
        enableNativeTermsOfService()
        recordAcceptedInNativeInput()

        XCTAssertEqual(aiChatUserScriptHandler.termsAcceptedMarker(for: promptSentWithoutAsk), false)
    }

    func testWhenPromptIsSentWithAskButTermsAreNotAcceptedThenMarkerIsFalse() {
        enableNativeTermsOfService()

        XCTAssertEqual(aiChatUserScriptHandler.termsAcceptedMarker(for: askPrompt), false)
    }

    /// One acceptance state: accepting on the web also counts for prompts the user later sends with Ask.
    func testWhenWebReportsAcceptanceThenAskPromptMarkerIsTrue() async {
        enableNativeTermsOfService()

        _ = await aiChatUserScriptHandler.reportMetric(params: ["metricName": "userDidAcceptTermsAndConditions"],
                                                       message: MockUserScriptMessage(name: "test", body: [:]))

        XCTAssertEqual(aiChatUserScriptHandler.termsAcceptedMarker(for: askPrompt), true)
    }

    func testWhenNativeTermsOfServiceFlagIsOffThenPromptsCarryNoMarker() {
        mockFeatureFlagger.enabledFeatureFlags = []
        MockDevicePlatform.isIphone = true
        mockUnifiedToggleInputFeature.isAvailable = true
        aiChatUserScriptHandler = makeAIChatUserScriptHandler()
        recordAcceptedInNativeInput()

        XCTAssertNil(aiChatUserScriptHandler.termsAcceptedMarker(for: askPrompt))
    }

    /// The disclaimer lives on the native input, so without it the FE keeps its own card.
    func testWhenNativeChatInputIsUnavailableThenPromptsCarryNoMarker() {
        mockFeatureFlagger.enabledFeatureFlags = [.duckAINativeTermsOfService]
        MockDevicePlatform.isIphone = true
        mockUnifiedToggleInputFeature.isAvailable = false
        aiChatUserScriptHandler = makeAIChatUserScriptHandler()
        recordAcceptedInNativeInput()

        XCTAssertNil(aiChatUserScriptHandler.termsAcceptedMarker(for: askPrompt))
    }

    /// iPad's address bar sends into a full-tab chat, which has no native chat input, so the marker can't depend on one.
    func testWhenAcceptedInAnIPadInputThenAskPromptsCarryTheMarkerInAnyDisplayMode() {
        enableNativeTermsOfServiceOnIPad()
        recordAcceptedInNativeInput()

        for displayMode in [AIChatDisplayMode.fullTab, .contextual] {
            aiChatUserScriptHandler.displayMode = displayMode
            XCTAssertEqual(aiChatUserScriptHandler.termsAcceptedMarker(for: askPrompt), true, "\(displayMode)")
            XCTAssertEqual(aiChatUserScriptHandler.termsAcceptedMarker(for: promptSentWithoutAsk), false, "\(displayMode)")
        }
    }

    func testWhenNativeTermsOfServiceFlagIsOffOnIPadThenPromptsCarryNoMarker() {
        mockFeatureFlagger.enabledFeatureFlags = []
        MockDevicePlatform.isIphone = false
        aiChatUserScriptHandler = makeAIChatUserScriptHandler()
        recordAcceptedInNativeInput()

        XCTAssertNil(aiChatUserScriptHandler.termsAcceptedMarker(for: askPrompt))
    }

    private func enableNativeTermsOfServiceOnIPad() {
        mockFeatureFlagger.enabledFeatureFlags = [.duckAINativeTermsOfService]
        MockDevicePlatform.isIphone = false
        mockIPadDuckAIControlsFeature.isAvailable = true
        mockAIChatContextualModeFeature.isAvailable = true
        aiChatUserScriptHandler = makeAIChatUserScriptHandler()
    }

    /// The page-loading path: the FE pulls the prompt, so it is stamped on the way out.
    @MainActor
    func testWhenAskPromptIsPulledThenItCarriesTermsAccepted() {
        enableNativeTermsOfService()
        recordAcceptedInNativeInput()
        AIChatPromptHandler.shared.setData(askPrompt)

        XCTAssertEqual(pullPrompt()?.termsAccepted, true)
    }

    @MainActor
    func testWhenPromptSentWithoutAskIsPulledThenItCarriesTermsAcceptedFalse() {
        enableNativeTermsOfService()
        recordAcceptedInNativeInput()
        AIChatPromptHandler.shared.setData(promptSentWithoutAsk)

        XCTAssertEqual(pullPrompt()?.termsAccepted, false)
    }

    @MainActor
    func testWhenNativeTermsOfServiceIsOffThenPulledPromptCarriesNoMarker() {
        mockFeatureFlagger.enabledFeatureFlags = []
        AIChatPromptHandler.shared.setData(askPrompt)

        let prompt = pullPrompt()

        XCTAssertNotNil(prompt)
        XCTAssertNil(prompt?.termsAccepted)
    }
}

// MARK: - focusChatInput Tests

extension AIChatUserScriptHandlerTests {

    @MainActor
    func testWhenUnifiedToggleInputFeatureIsAvailableThenFocusChatInputCallsHandler() async {
        // Given
        mockUnifiedToggleInputFeature.isAvailable = true
        var handlerCallCount = 0
        aiChatUserScriptHandler.focusChatInputHandler = { handlerCallCount += 1 }

        // When
        let result = await aiChatUserScriptHandler.focusChatInput(
            params: [],
            message: MockUserScriptMessage(name: "test", body: [:])
        )

        // Then
        XCTAssertNil(result)
        XCTAssertEqual(handlerCallCount, 1)
    }

    @MainActor
    func testWhenUnifiedToggleInputFeatureIsUnavailableThenFocusChatInputDoesNotCallHandler() async {
        // Given
        mockUnifiedToggleInputFeature.isAvailable = false
        var handlerCallCount = 0
        aiChatUserScriptHandler.focusChatInputHandler = { handlerCallCount += 1 }

        // When
        let result = await aiChatUserScriptHandler.focusChatInput(
            params: [],
            message: MockUserScriptMessage(name: "test", body: [:])
        )

        // Then
        XCTAssertNil(result)
        XCTAssertEqual(handlerCallCount, 0)
    }

    @MainActor
    func testWhenContextualModeOnIPadThenFocusChatInputCallsHandler() async {
        mockUnifiedToggleInputFeature.isAvailable = false
        aiChatUserScriptHandler.displayMode = .contextual
        var handlerCallCount = 0
        aiChatUserScriptHandler.focusChatInputHandler = { handlerCallCount += 1 }

        _ = await aiChatUserScriptHandler.focusChatInput(params: [], message: MockUserScriptMessage(name: "test", body: [:]))

        XCTAssertEqual(handlerCallCount, 1)
    }

    @MainActor
    func testWhenFocusChatInputHandlerIsNotSetThenFocusChatInputReturnsNilWithoutCrashing() async {
        // Given
        mockUnifiedToggleInputFeature.isAvailable = true
        aiChatUserScriptHandler.focusChatInputHandler = nil

        // When
        let result = await aiChatUserScriptHandler.focusChatInput(
            params: [],
            message: MockUserScriptMessage(name: "test", body: [:])
        )

        // Then
        XCTAssertNil(result)
    }
}

// MARK: - openKeyboard Tests

extension AIChatUserScriptHandlerTests {

    @MainActor
    func testWhenOpenKeyboardSelectorMatchesThenElementIsFocused() async throws {
        // Given
        let webView = try await makeLoadedWebView(html: "<input id='prompt'>")

        // When
        let result = await aiChatUserScriptHandler.openKeyboard(
            params: ["selector": "#prompt"],
            message: MockUserScriptMessage(name: "test", body: [:]),
            webView: webView
        )

        // Then
        XCTAssertEqual((result as? OpenKeyboardResponse)?.success, true)
        let focusedID = try await webView.callAsyncJavaScript("return document.activeElement?.id", contentWorld: .page) as? String
        XCTAssertEqual(focusedID, "prompt")
    }

    @MainActor
    func testWhenOpenKeyboardSelectorContainsScriptThenScriptIsNotExecuted() async throws {
        // Given
        let webView = try await makeLoadedWebView(html: "<input id='prompt'>")

        // When
        _ = await aiChatUserScriptHandler.openKeyboard(
            params: ["selector": "#prompt'); window.injected = true; ('"],
            message: MockUserScriptMessage(name: "test", body: [:]),
            webView: webView
        )

        // Then
        let injected = try await webView.callAsyncJavaScript("return window.injected === true", contentWorld: .page) as? Bool
        XCTAssertEqual(injected, false)
    }

    @MainActor
    private func makeLoadedWebView(html: String) async throws -> WKWebView {
        let webView = WKWebView()
        let loadObserver = WebViewLoadObserver()
        webView.navigationDelegate = loadObserver
        webView.loadHTMLString(html, baseURL: URL(string: "https://duck.ai"))
        try await loadObserver.waitForLoad()
        return webView
    }
}

private final class WebViewLoadObserver: NSObject, WKNavigationDelegate {

    private var continuation: CheckedContinuation<Void, Error>?

    @MainActor
    func waitForLoad() async throws {
        try await withCheckedThrowingContinuation { continuation = $0 }
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        continuation?.resume()
        continuation = nil
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        continuation?.resume(throwing: error)
        continuation = nil
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        continuation?.resume(throwing: error)
        continuation = nil
    }
}

// MARK: - supportsNativePrompt (iPad Duck.ai bar controls)

extension AIChatUserScriptHandlerTests {

    func testWhenIPadDuckAIControlsAvailableThenSupportsNativePromptIsTrueButSupportsNativeChatInputIsFalse() {
        // Given the iPad model picker is active and UTI (iPhone) is not
        mockUnifiedToggleInputFeature.isAvailable = false
        mockIPadDuckAIControlsFeature.isAvailable = true

        // When
        let configValues = aiChatUserScriptHandler.getAIChatNativeConfigValues(params: [], message: MockUserScriptMessage(name: "test", body: [:])) as? AIChatNativeConfigValues

        // Then: the front end is told to read the native prompt (model), but input is not deferred to native
        XCTAssertEqual(configValues?.supportsNativePrompt, true)
        XCTAssertEqual(configValues?.supportsNativeChatInput, false)
    }

    func testWhenNoNativePromptSourceAvailableThenSupportsNativePromptIsFalse() {
        // Given neither the iPad picker nor UTI is active
        mockUnifiedToggleInputFeature.isAvailable = false
        mockIPadDuckAIControlsFeature.isAvailable = false

        // When
        let configValues = aiChatUserScriptHandler.getAIChatNativeConfigValues(params: [], message: MockUserScriptMessage(name: "test", body: [:])) as? AIChatNativeConfigValues

        // Then
        XCTAssertEqual(configValues?.supportsNativePrompt, false)
    }
}

// MARK: - Subscription Funnel Bridge Tests

/// Forwards decoded metrics into the real pixel metric handler, so a test can drive the whole path from the
/// frontend's raw `reportMetric` payload through to the fired pixel.
private final class MetricForwardingHandler: AIChatMetricReportingHandling {

    private let pixelMetricHandler: AIChatPixelMetricHandler

    init(pixelMetricHandler: AIChatPixelMetricHandler) {
        self.pixelMetricHandler = pixelMetricHandler
    }

    func didReportMetric(_ metric: AIChatMetric, message: UserScriptMessage) {
        pixelMetricHandler.firePixelWithMetric(metric)
    }
}

extension AIChatUserScriptHandlerTests {

    func testWhenFrontendReportsFunnelMetricThenFunnelPixelFiresWithOrigin() async {
        // Given
        let testCases: [(metricName: String, pixel: Pixel.Event, origin: String)] = [
            ("userDidViewAiSidebarUpgradeButton", .aiChatSubscriptionFunnelImpression, "funnel_duckai_ios__aisidebar"),
            ("userDidClickAiSidebarUpgradeButton", .aiChatSubscriptionFunnelClick, "funnel_duckai_ios__aisidebar"),
            ("userDidViewActivateSubscriptionBanner", .aiChatSubscriptionFunnelImpression, "funnel_duckai_ios__activatesubscription"),
            ("userDidClickActivateSubscriptionButton", .aiChatSubscriptionFunnelClick, "funnel_duckai_ios__activatesubscription"),
            ("userDidViewFreeLimitMessage", .aiChatSubscriptionFunnelImpression, "funnel_duckai_ios__freelimit"),
            ("userDidClickFreeLimitSubscribeLink", .aiChatSubscriptionFunnelClick, "funnel_duckai_ios__freelimit"),
            ("userDidViewImageGenerationLimitMessage", .aiChatSubscriptionFunnelImpression, "funnel_duckai_ios__imagegenerationlimit"),
            ("userDidClickImageGenerationLimitSubscribeButton", .aiChatSubscriptionFunnelClick, "funnel_duckai_ios__imagegenerationlimit"),
            ("userDidViewPlusLimitMessage", .aiChatSubscriptionFunnelImpression, "funnel_duckai_ios__pluslimit"),
            ("userDidClickPlusLimitUpgradeLink", .aiChatSubscriptionFunnelClick, "funnel_duckai_ios__pluslimit"),
            ("userDidViewPromotionCard", .aiChatSubscriptionFunnelImpression, "funnel_duckai_ios__promotioncard"),
            ("userDidClickPromotionCardButton", .aiChatSubscriptionFunnelClick, "funnel_duckai_ios__promotioncard"),
            ("userDidViewSettingsSubscribeButton", .aiChatSubscriptionFunnelImpression, "funnel_duckai_ios__settings"),
            ("userDidClickSettingsSubscribeButton", .aiChatSubscriptionFunnelClick, "funnel_duckai_ios__settings"),
            ("userDidViewSettingsResubscribeButton", .aiChatSubscriptionFunnelImpression, "funnel_duckai_ios__settings"),
            ("userDidClickSettingsResubscribeButton", .aiChatSubscriptionFunnelClick, "funnel_duckai_ios__settings"),
            ("userDidViewProUpgradeDisclaimerBanner", .aiChatSubscriptionFunnelImpression, "funnel_duckai_ios__disclaimerbanner"),
            ("userDidClickProUpgradeDisclaimerBannerButton", .aiChatSubscriptionFunnelClick, "funnel_duckai_ios__disclaimerbanner"),
            ("userDidViewVoiceChatLimitModal", .aiChatSubscriptionFunnelImpression, "funnel_duckai_ios__voicechatlimit"),
            ("userDidClickVoiceChatLimitModalSubscribeButton", .aiChatSubscriptionFunnelClick, "funnel_duckai_ios__voicechatlimit"),
            ("userDidViewVoiceChatDurationLimitModal", .aiChatSubscriptionFunnelImpression, "funnel_duckai_ios__voicechatdurationlimit"),
            ("userDidClickVoiceChatDurationLimitModalSubscribeButton", .aiChatSubscriptionFunnelClick, "funnel_duckai_ios__voicechatdurationlimit")
        ]
        XCTAssertEqual(testCases.count, AIChatPixelMetricHandler.funnelMetricToPixelMap.count,
                       "The funnel map gained or lost entries this test does not cover")

        // The injected mapper turns a decode failure into an observable event rather than a silent drop
        aiChatUserScriptHandler = makeAIChatUserScriptHandler(aiChatUserScriptErrorEventMapper: mockUserScriptErrorEventMapper)

        // A non-nil elapsed time proves the funnel path adds no timestamp parameter of its own
        let forwardingHandler = MetricForwardingHandler(
            pixelMetricHandler: AIChatPixelMetricHandler(timeElapsedInMinutes: 7, pixelFiring: pixelKitMock)
        )
        aiChatUserScriptHandler.setMetricReportingHandler(forwardingHandler)

        for testCase in testCases {
            let countBefore = pixelKitMock.actualFireCalls.count

            // When
            _ = await aiChatUserScriptHandler.reportMetric(params: ["metricName": testCase.metricName],
                                                           message: MockUserScriptMessage(name: "test", body: [:]))

            // Then
            XCTAssertTrue(mockUserScriptErrorEventMapper.events.isEmpty, "\(testCase.metricName) failed to decode")
            XCTAssertEqual(pixelKitMock.actualFireCalls.count, countBefore + 1, testCase.metricName)
            XCTAssertEqual(pixelKitMock.actualFireCalls.last?.pixel.name, testCase.pixel.name, testCase.metricName)
            XCTAssertEqual(pixelKitMock.actualFireCalls.last?.additionalParameters, ["origin": testCase.origin], testCase.metricName)
        }
    }

    func testWhenFrontendReportsModalClickWithSourceThenModalPixelFiresWithThatOrigin() async {
        // Given
        let testCases: [(metricName: String, pixelName: String)] = [
            ("userDidClickSubscribeOnSubscribeModal", "aichat_subscription-funnel_subscribe-modal_subscribe_click"),
            ("userDidClickUpgradeOnUpgradeToProModal", "aichat_subscription-funnel_upgrade-to-pro-modal_upgrade_click")
        ]

        // The injected mapper turns a decode failure into an observable event rather than a silent drop
        aiChatUserScriptHandler = makeAIChatUserScriptHandler(aiChatUserScriptErrorEventMapper: mockUserScriptErrorEventMapper)
        let forwardingHandler = MetricForwardingHandler(
            pixelMetricHandler: AIChatPixelMetricHandler(timeElapsedInMinutes: nil, pixelFiring: pixelKitMock)
        )
        aiChatUserScriptHandler.setMetricReportingHandler(forwardingHandler)

        for testCase in testCases {
            let countBefore = pixelKitMock.actualFireCalls.count

            // When
            _ = await aiChatUserScriptHandler.reportMetric(params: ["metricName": testCase.metricName, "source": "pluslimit"],
                                                           message: MockUserScriptMessage(name: "test", body: [:]))

            // Then
            XCTAssertTrue(mockUserScriptErrorEventMapper.events.isEmpty, "\(testCase.metricName) failed to decode")
            XCTAssertEqual(pixelKitMock.actualFireCalls.count, countBefore + 1, testCase.metricName)
            XCTAssertEqual(pixelKitMock.actualFireCalls.last?.pixel.name, testCase.pixelName, testCase.metricName)
            XCTAssertEqual(pixelKitMock.actualFireCalls.last?.pixel.parameters, ["origin": "funnel_duckai_ios__pluslimit"], testCase.metricName)
        }
    }
}

private final class MockAIChatInputBox: AIChatInputBoxHandling {
    let didPressFireButton = PassthroughSubject<Void, Never>()
    let didPressNewChatButton = PassthroughSubject<Void, Never>()
    let didSubmitPrompt = PassthroughSubject<String, Never>()
    let didSubmitQuery = PassthroughSubject<String, Never>()
    let didPressStopGeneratingButton = PassthroughSubject<Void, Never>()
    let didPressCustomizeResponsesButton = PassthroughSubject<Void, Never>()
    let didChangeInputFocus = PassthroughSubject<Bool, Never>()

    var persistedModelId: String?
    var persistedReasoningEffort: AIChatReasoningEffort?

    @Published var aiChatStatus: AIChatStatusValue = .unknown
    var aiChatStatusPublisher: Published<AIChatStatusValue>.Publisher { $aiChatStatus }
    @Published var aiChatInputBoxVisibility: AIChatInputBoxVisibility = .unknown
    var aiChatInputBoxVisibilityPublisher: Published<AIChatInputBoxVisibility>.Publisher { $aiChatInputBoxVisibility }

    var isSubmitBlockedByRecoveryCard = false
    var voiceInChatAvailability: AIChatVoiceInChatAvailability?
    var isTermsOfServiceShownOnPage = false
    var isAIChatPromoVisible: Bool?

    @Published var attachmentUsage: AIChatAttachmentUsage?
    var attachmentUsagePublisher: Published<AIChatAttachmentUsage?>.Publisher { $attachmentUsage }

    private(set) var receivedRequest: EditPromptRequest?
    var editPromptResult: EditPromptReply = .cancelled
    func editPrompt(_ request: EditPromptRequest) async -> EditPromptReply {
        receivedRequest = request
        return editPromptResult
    }

    private(set) var cancelEditCallCount = 0
    func cancelEdit() {
        cancelEditCallCount += 1
    }
}

@MainActor
extension AIChatUserScriptHandlerTests {
    func testOrdinaryPromptUsesSharedHandlerWithAttachmentFeatureOffAndOn() {
        let prompts: [(name: String, prompt: AIChatNativePrompt)] = [
            ("text", .queryPrompt("ordinary", autoSubmit: true)),
            ("draft with model and reasoning", .queryPrompt("Review before sending", autoSubmit: false,
                                                           modelId: "gpt-5.2", reasoningEffort: .medium)),
            ("image", .queryPrompt("Describe this image", autoSubmit: true,
                                   attachments: AIChatPromptAttachments(images: [.init(data: "image-data", format: "png")]))),
            ("file", .queryPrompt("Summarize this file", autoSubmit: true,
                                  attachments: AIChatPromptAttachments(files: [.init(data: "file-data", fileName: "document.pdf", mimeType: "application/pdf")])))
        ]
        defer { AIChatPromptHandler.shared.reset() }
        let flagStates: [[FeatureFlag]] = [[], [.aiChatContextualAttachMoreTabs]]
        for flags in flagStates {
            mockFeatureFlagger.enabledFeatureFlags = flags
            aiChatUserScriptHandler = makeAIChatUserScriptHandler()
            let session = AIChatInitialPromptSession()
            aiChatUserScriptHandler.connectInitialPromptSession(session)
            for (name, prompt) in prompts {
                AIChatPromptHandler.shared.reset()
                AIChatPromptHandler.shared.setData(prompt)

                XCTAssertEqual(pullPrompt(), prompt, "\(name) prompt must preserve its payload with flags: \(flags)")
                XCTAssertNil(pullPrompt(), "\(name) prompt must be consumed once with flags: \(flags)")
            }
        }
    }

    func testRecipientConsumptionNeverFallsBackToSharedPrompt() {
        mockFeatureFlagger.enabledFeatureFlags = [.aiChatContextualAttachMoreTabs]
        let session = AIChatInitialPromptSession()
        aiChatUserScriptHandler.connectInitialPromptSession(session)
        let recipient = AIChatNativePrompt.queryPrompt("recipient", autoSubmit: true)
        let ordinary = AIChatNativePrompt.queryPrompt("ordinary", autoSubmit: true)
        session.install(AIChatInitialPromptDelivery(prompt: recipient) {})
        AIChatPromptHandler.shared.setData(ordinary)

        XCTAssertEqual(pullPrompt(), recipient)
        XCTAssertNil(pullPrompt())
        XCTAssertEqual(AIChatPromptHandler.shared.consumeData(), ordinary)
    }

    func testRecipientCancellationNeverFallsBackToSharedPrompt() {
        let session = AIChatInitialPromptSession()
        aiChatUserScriptHandler.connectInitialPromptSession(session)
        session.install(AIChatInitialPromptDelivery(prompt: promptSentWithoutAsk) {})
        AIChatPromptHandler.shared.setData(askPrompt)

        aiChatUserScriptHandler.cancelInitialPrompt()

        XCTAssertNil(pullPrompt())
        XCTAssertEqual(AIChatPromptHandler.shared.consumeData(), askPrompt)
    }

    func testRecipientTimeoutNeverFallsBackToSharedPrompt() async throws {
        let session = AIChatInitialPromptSession()
        aiChatUserScriptHandler.connectInitialPromptSession(session)
        session.install(AIChatInitialPromptDelivery(prompt: promptSentWithoutAsk, consumptionTimeout: 0) {})
        AIChatPromptHandler.shared.setData(askPrompt)
        let wait = try XCTUnwrap(aiChatUserScriptHandler.captureInitialPromptWait())

        let maySubmit = await wait()

        XCTAssertTrue(maySubmit)
        XCTAssertNil(pullPrompt())
        XCTAssertEqual(AIChatPromptHandler.shared.consumeData(), askPrompt)
    }

    func testRecipientPromptStillUsesTermsAcceptedMarker() {
        enableNativeTermsOfService()
        recordAcceptedInNativeInput()
        let session = AIChatInitialPromptSession()
        aiChatUserScriptHandler.connectInitialPromptSession(session)
        session.install(AIChatInitialPromptDelivery(prompt: askPrompt) {})

        XCTAssertEqual(pullPrompt()?.termsAccepted, true)
    }

    func testReplacedHandlerCannotConsumeOrCancelRecipientOrSharedPrompt() {
        let session = AIChatInitialPromptSession()
        let old = aiChatUserScriptHandler!
        old.connectInitialPromptSession(session)
        let current = makeAIChatUserScriptHandler()
        current.connectInitialPromptSession(session)
        session.install(AIChatInitialPromptDelivery(prompt: promptSentWithoutAsk) {})
        AIChatPromptHandler.shared.setData(askPrompt)

        old.cancelInitialPrompt()
        old.disconnectInitialPromptSession()
        XCTAssertNil(old.getAIChatNativePrompt(params: [], message: MockUserScriptMessage(name: "test", body: [:])))
        let actual = current.getAIChatNativePrompt(params: [], message: MockUserScriptMessage(name: "test", body: [:]))
        XCTAssertEqual(actual as? AIChatNativePrompt, promptSentWithoutAsk)
        XCTAssertEqual(AIChatPromptHandler.shared.consumeData(), askPrompt)
    }

    func testNavigationResetAllowsOrdinaryPromptAgain() {
        let session = AIChatInitialPromptSession()
        aiChatUserScriptHandler.connectInitialPromptSession(session)
        session.install(AIChatInitialPromptDelivery(prompt: promptSentWithoutAsk) {})
        _ = pullPrompt()
        session.didStartNavigation(DummyWKNavigation())
        session.didStartNavigation(DummyWKNavigation())
        AIChatPromptHandler.shared.setData(promptSentWithoutAsk)

        XCTAssertEqual(pullPrompt(), promptSentWithoutAsk)
    }
}
