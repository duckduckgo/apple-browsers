//
//  Tab+WKUIDelegateTests.swift
//
//  Copyright © 2024 DuckDuckGo. All rights reserved.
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

import FeatureFlags_macOS
import PrivacyConfig
import UniformTypeIdentifiers
import WebKit
import XCTest

@testable import DuckDuckGo_Privacy_Browser

final class TabWKUIDelegateTests: XCTestCase {
    private var testData: Data!
    private var originatingURL: URL!
    private let filename = "Document.pdf"
    private var testDirectory: URL!

    override func setUpWithError() throws {
        try super.setUpWithError()
        testData = try XCTUnwrap("test".data(using: .utf8))
        originatingURL = URL(string: "https://www.duckduckgo.com")!
    }

    override func tearDown() {
        testData = nil
        originatingURL = nil
    }

    @MainActor
    func testWebViewDownloadDataThenShouldAskDownloadsTabExtensionToSaveData() throws {
        // GIVEN
        let downloadExtensionMock = DownloadsTabExtensionMock()
        let extensionBuilder = TestTabExtensionsBuilder(load: [DownloadsTabExtensionMock.self]) { builder in { _, _ in
            builder.override {
                downloadExtensionMock
            }
        }}
        let sut = Tab(content: .none, extensionsBuilder: extensionBuilder)
        let filename = "Test Document.pdf"
        XCTAssertFalse(downloadExtensionMock.didCallSaveDownloadedData)
        XCTAssertNil(downloadExtensionMock.capturedSavedDownloadData)
        XCTAssertNil(downloadExtensionMock.capturedMimeType)

        let eDidCallSaveDownloadedData = expectation(description: "didCallSaveDownloadedData")
        let c = downloadExtensionMock.$didCallSaveDownloadedData.sink { didCall in
            if didCall {
                eDidCallSaveDownloadedData.fulfill()
            }
        }

        // WHEN
        sut.webView(WKWebView(), saveDataToFile: testData, suggestedFilename: filename, mimeType: "application/pdf", originatingURL: originatingURL)

        // THEN
        waitForExpectations(timeout: 1)
        XCTAssertEqual(downloadExtensionMock.capturedSavedDownloadData, testData)
        XCTAssertEqual(downloadExtensionMock.capturedMimeType, "application/pdf")

        withExtendedLifetime(c) {}
    }

    // MARK: - Pointer Lock

    @MainActor
    private func pointerLockDecisions(for tab: Tab, from webView: WKWebView, activeTab: Tab, isKeyWindow: Bool) -> [Bool] {
        var decisions = [Bool]()
        tab.handlePointerLockRequest(from: webView, activeTab: activeTab, isKeyWindow: isKeyWindow) { decisions.append($0) }
        return decisions
    }

    @MainActor
    func testPointerLockForActiveTabRespondsToFlagChanges() {
        let flagger = MockFeatureFlagger(featuresStub: [FeatureFlag.pointerLock.rawValue: true])
        let tab = Tab(content: .none, featureFlagger: flagger)

        XCTAssertEqual(pointerLockDecisions(for: tab, from: tab.webView, activeTab: tab, isKeyWindow: true), [true])
        XCTAssertTrue(tab.webView.isPointerLocked)

        flagger.featuresStub[FeatureFlag.pointerLock.rawValue] = false
        tab.webViewDidLosePointerLock(tab.webView)
        XCTAssertFalse(tab.webView.isPointerLocked)

        XCTAssertEqual(pointerLockDecisions(for: tab, from: tab.webView, activeTab: tab, isKeyWindow: true), [false])
        XCTAssertFalse(tab.webView.isPointerLocked)
    }

    @MainActor
    func testPointerLockDeniesBackgroundTabInactiveWindowAndUnrelatedWebView() {
        let flagger = MockFeatureFlagger(featuresStub: [FeatureFlag.pointerLock.rawValue: true])
        let tab = Tab(content: .none, featureFlagger: flagger)
        let otherTab = Tab(content: .none, featureFlagger: flagger)

        XCTAssertEqual(pointerLockDecisions(for: tab, from: tab.webView, activeTab: otherTab, isKeyWindow: true), [false])
        XCTAssertEqual(pointerLockDecisions(for: tab, from: tab.webView, activeTab: tab, isKeyWindow: false), [false])
        XCTAssertEqual(pointerLockDecisions(for: tab, from: otherTab.webView, activeTab: tab, isKeyWindow: true), [false])
        XCTAssertFalse(tab.webView.isPointerLocked)
    }

    @MainActor
    func testPointerLockDelegateDeniesDetachedWebViewExactlyOnce() {
        let flagger = MockFeatureFlagger(featuresStub: [FeatureFlag.pointerLock.rawValue: true])
        let tab = Tab(content: .none, featureFlagger: flagger)
        var decisions = [Bool]()

        tab.webViewDidRequestPointerLock(tab.webView) { decisions.append($0) }

        XCTAssertEqual(decisions, [false])
        XCTAssertFalse(tab.webView.isPointerLocked)
    }

    @MainActor
    func testPointerLockSurvivesWebViewDetachAndReattachAndBannerFollowsIt() {
        let flagger = MockFeatureFlagger(featuresStub: [FeatureFlag.pointerLock.rawValue: true])
        let tab = Tab(content: .none, featureFlagger: flagger)
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 800, height: 600), styleMask: [.titled], backing: .buffered, defer: true)
        window.contentView?.addSubview(tab.webView)

        XCTAssertEqual(pointerLockDecisions(for: tab, from: tab.webView, activeTab: tab, isKeyWindow: true), [true])
        XCTAssertTrue(tab.webView.isShowingPointerLockBanner)

        // Element fullscreen detaches the web view from its window and reattaches it while WebKit keeps the lock.
        tab.webView.removeFromSuperview()
        XCTAssertTrue(tab.webView.isPointerLocked)
        XCTAssertFalse(tab.webView.isShowingPointerLockBanner)

        window.contentView?.addSubview(tab.webView)
        XCTAssertTrue(tab.webView.isShowingPointerLockBanner)

        tab.webViewDidLosePointerLock(tab.webView)
        XCTAssertFalse(tab.webView.isPointerLocked)
        XCTAssertFalse(tab.webView.isShowingPointerLockBanner)
    }

    @MainActor
    func testPointerLockBannerFadesOutWhileLockStaysAndReturnsForNextLock() {
        let flagger = MockFeatureFlagger(featuresStub: [FeatureFlag.pointerLock.rawValue: true])
        let tab = Tab(content: .none, featureFlagger: flagger)
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 800, height: 600), styleMask: [.titled], backing: .buffered, defer: true)
        window.contentView?.addSubview(tab.webView)
        tab.webView.pointerLockBannerDuration = 0.05

        XCTAssertEqual(pointerLockDecisions(for: tab, from: tab.webView, activeTab: tab, isKeyWindow: true), [true])
        XCTAssertTrue(tab.webView.isShowingPointerLockBanner)

        let deadline = Date().addingTimeInterval(2)
        while tab.webView.isShowingPointerLockBanner && Date() < deadline {
            RunLoop.current.run(until: Date().addingTimeInterval(0.01))
        }
        XCTAssertFalse(tab.webView.isShowingPointerLockBanner)
        XCTAssertTrue(tab.webView.isPointerLocked)

        // Moving to another window during the same lock, as element fullscreen does, does not bring the message back.
        tab.webView.removeFromSuperview()
        window.contentView?.addSubview(tab.webView)
        XCTAssertFalse(tab.webView.isShowingPointerLockBanner)

        tab.webViewDidLosePointerLock(tab.webView)
        XCTAssertEqual(pointerLockDecisions(for: tab, from: tab.webView, activeTab: tab, isKeyWindow: true), [true])
        XCTAssertTrue(tab.webView.isShowingPointerLockBanner)
    }

}
