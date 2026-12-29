//
//  SegmentSkipSubfeatureTests.swift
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

import BrowserServicesKitTestsUtils
@_spi(Testing) import Persistence
import WebKit
import XCTest
@testable import BrowserServicesKit
@testable import UserScript

@MainActor
final class SegmentSkipSubfeatureTests: XCTestCase {

    private typealias Subfeature = SegmentSkipSubfeature

    private var preferences: SegmentSkipPreferences!
    private var isFeatureFlagOn = true
    private var mayHaveSegments: (String) -> Bool = { _ in true }

    override func setUp() async throws {
        try await super.setUp()
        preferences = SegmentSkipPreferences(store: InMemoryKeyValueStore(), notificationCenter: NotificationCenter())
        // The setting defaults to off, which would skip every lookup.
        preferences.setting = .askToSkip
    }

    private func makeSubfeature(provider: SegmentSkipSegmentsProvider = SegmentSkipSegmentsProvider(load: { _ in
        XCTFail("Unexpected lookup")
        throw URLError(.badURL)
    })) -> Subfeature {
        Subfeature(segmentsProvider: provider, preferences: preferences, isFeatureFlagOn: { self.isFeatureFlagOn }, mayHaveSegments: { self.mayHaveSegments($0) })
    }

    private func getSegments(_ subfeature: Subfeature, params: [String: any Sendable]) async throws -> [SegmentSkipSegmentsProvider.Segment] {
        let handler = try XCTUnwrap(subfeature.handler(forMethodNamed: "getSegments"))
        let response = try await handler(params, WKScriptMessage.mock(name: "getSegments", body: [:]))
        return try XCTUnwrap(response as? Subfeature.GetSegmentsResponse).segments
    }

    private func getConfig(_ subfeature: Subfeature, webView: WKWebView? = nil) async throws -> Subfeature.ConfigResponse {
        let handler = try XCTUnwrap(subfeature.handler(forMethodNamed: "getConfig"))
        let response = try await handler([:], WKScriptMessage.mock(name: "getConfig", body: [:], webView: webView))
        return try XCTUnwrap(response as? Subfeature.ConfigResponse)
    }

    func testFeatureNameMatchesContentScopeScriptsFeature() {
        XCTAssertEqual(makeSubfeature().featureName, "segmentSkip")
    }

    func testMessageOriginPolicyAllowsOnlyYouTubeAndDuckPlayerEmbed() {
        let policy = makeSubfeature().messageOriginPolicy
        XCTAssertTrue(policy.isAllowed("youtube.com"))
        XCTAssertTrue(policy.isAllowed("www.youtube.com"))
        XCTAssertTrue(policy.isAllowed("m.youtube.com"))
        XCTAssertTrue(policy.isAllowed("youtube-nocookie.com"))
        XCTAssertTrue(policy.isAllowed("www.youtube-nocookie.com"))
        XCTAssertFalse(policy.isAllowed("music.youtube.com"))
        XCTAssertFalse(policy.isAllowed("notyoutube.com"))
        XCTAssertFalse(policy.isAllowed("example.com"))
    }

    func testHandlerRouting() {
        let subfeature = makeSubfeature()
        XCTAssertNotNil(subfeature.handler(forMethodNamed: "getSegments"))
        XCTAssertNotNil(subfeature.handler(forMethodNamed: "getConfig"))
        XCTAssertNil(subfeature.handler(forMethodNamed: "log"))
        XCTAssertNil(subfeature.handler(forMethodNamed: "unknownMethod"))
    }

    // MARK: - getSegments

    func testGetSegmentsResolvesToEmptyWhenLookupFails() async throws {
        let lookedUp = expectation(description: "Lookup attempted")
        let provider = SegmentSkipSegmentsProvider(load: { _ in
            lookedUp.fulfill()
            throw URLError(.notConnectedToInternet)
        })
        let segments = try await getSegments(makeSubfeature(provider: provider), params: ["videoID": "dQw4w9WgXcQ"])
        await fulfillment(of: [lookedUp], timeout: 1)
        XCTAssertEqual(segments, [])
    }

    func testGetSegmentsAnswersEmptyWithoutLookupWhenFlagIsOff() async throws {
        isFeatureFlagOn = false
        let segments = try await getSegments(makeSubfeature(), params: ["videoID": "dQw4w9WgXcQ"])
        XCTAssertEqual(segments, [])
    }

    func testGetSegmentsAnswersEmptyWithoutLookupWhenSettingIsOff() async throws {
        preferences.setting = .off
        let segments = try await getSegments(makeSubfeature(), params: ["videoID": "dQw4w9WgXcQ"])
        XCTAssertEqual(segments, [])
    }

    func testGetSegmentsAnswersEmptyWithoutLookupWhenVideoIsNotInPrefixList() async throws {
        preferences.setting = .always
        var checkedVideoIDs: [String] = []
        mayHaveSegments = { checkedVideoIDs.append($0); return false }
        let segments = try await getSegments(makeSubfeature(), params: ["videoID": "dQw4w9WgXcQ"])
        XCTAssertEqual(segments, [])
        XCTAssertEqual(checkedVideoIDs, ["dQw4w9WgXcQ"])
    }

    func testGetSegmentsIgnoresCategoriesSentByThePage() async throws {
        let body = """
        [{"videoID": "dQw4w9WgXcQ", "segments": [
          {"segment": [1, 2], "UUID": "sponsor", "category": "sponsor", "actionType": "skip"},
          {"segment": [3, 4], "UUID": "selfpromo", "category": "selfpromo", "actionType": "skip"}
        ]}]
        """
        let provider = SegmentSkipSegmentsProvider(load: { request in
            (Data(body.utf8), HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!)
        })
        let segments = try await getSegments(makeSubfeature(provider: provider), params: ["videoID": "dQw4w9WgXcQ", "categories": ["selfpromo"]])
        XCTAssertEqual(segments.map(\.uuid), ["sponsor"])
    }

    func testGetSegmentsWithBadParamsThrowsSoBrokerRepliesWithError() async throws {
        do {
            _ = try await getSegments(makeSubfeature(), params: ["videoID": "too-short"])
            XCTFail("Expected an error")
        } catch {
            XCTAssertEqual(error.localizedDescription, "Invalid getSegments param: videoID")
        }
    }

    // MARK: - getConfig

    func testGetConfigReflectsFlagSettingAndSkipMode() async throws {
        let subfeature = makeSubfeature()
        preferences.setting = .askToSkip
        let enabled = try await getConfig(subfeature)
        XCTAssertEqual(enabled, .init(enabled: true, skipMode: "manual", version: 1))

        preferences.setting = .always
        let auto = try await getConfig(subfeature)
        XCTAssertEqual(auto, .init(enabled: true, skipMode: "auto", version: 1))

        preferences.setting = .off
        let settingOff = try await getConfig(subfeature)
        XCTAssertEqual(settingOff, .init(enabled: false, skipMode: "manual", version: 1))

        preferences.setting = .askToSkip
        isFeatureFlagOn = false
        let flagOff = try await getConfig(subfeature)
        XCTAssertFalse(flagOff.enabled)
    }

    // MARK: - onConfigChanged

    func testPreferenceChangePushesOneConfigUpdateToThePageThatAskedForConfig() async throws {
        let webView = PushCapturingWebView()
        let broker = UserScriptMessageBroker(context: "test")
        let subfeature = makeSubfeature()
        subfeature.with(broker: broker)
        _ = try await getConfig(subfeature, webView: webView)

        let pushed = expectation(description: "onConfigChanged pushed")
        webView.onEvaluate = { js in
            XCTAssertTrue(js.contains("onConfigChanged"), js)
            XCTAssertTrue(js.contains(#""skipMode":"auto""#), js)
            XCTAssertFalse(js.contains(#""version""#), js)
            pushed.fulfill()
        }
        preferences.setting = .always

        await fulfillment(of: [pushed], timeout: 1)
    }

    func testGetSegmentsDoesNotSubscribeToPreferenceUpdates() async throws {
        let webView = PushCapturingWebView()
        let broker = UserScriptMessageBroker(context: "test")
        let provider = SegmentSkipSegmentsProvider(load: { _ in throw URLError(.notConnectedToInternet) })
        let subfeature = makeSubfeature(provider: provider)
        subfeature.with(broker: broker)
        defer { withExtendedLifetime((subfeature, broker, webView)) {} }

        let unexpectedPush = expectation(description: "No update before getConfig")
        unexpectedPush.isInverted = true
        webView.onEvaluate = { _ in unexpectedPush.fulfill() }

        let handler = try XCTUnwrap(subfeature.handler(forMethodNamed: "getSegments"))
        _ = try await handler(["videoID": "dQw4w9WgXcQ"], WKScriptMessage.mock(name: "getSegments", body: [:], webView: webView))

        preferences.setting = .always

        await fulfillment(of: [unexpectedPush], timeout: 1)
    }
}

private final class PushCapturingWebView: WKWebView {
    var onEvaluate: ((String) -> Void)?

    convenience init() {
        _ = WKWebView.swizzleEvaluateJavaScriptInContentWorldOnce
        self.init(frame: .zero, configuration: WKWebViewConfiguration())
    }
}

// `evaluateJavaScript:inFrame:inContentWorld:completionHandler:` is refined for Swift, so it cannot be overridden; swizzle it instead.
private extension WKWebView {

    static let swizzleEvaluateJavaScriptInContentWorldOnce: () = {
        let originalSelector = NSSelectorFromString("evaluateJavaScript:inFrame:inContentWorld:completionHandler:")
        guard let originalMethod = class_getInstanceMethod(WKWebView.self, originalSelector),
              let swizzledMethod = class_getInstanceMethod(WKWebView.self, #selector(swizzled_evaluateJavaScript(_:inFrame:inContentWorld:completionHandler:))) else {
            assertionFailure("Methods not available")
            return
        }
        method_exchangeImplementations(originalMethod, swizzledMethod)
    }()

    @objc(swizzled_evaluateJavaScript:inFrame:inContentWorld:completionHandler:)
    dynamic func swizzled_evaluateJavaScript(_ javaScript: String,
                                             inFrame frame: WKFrameInfo?,
                                             inContentWorld contentWorld: WKContentWorld,
                                             completionHandler: ((Any?, Error?) -> Void)?) {
        if let capturing = self as? PushCapturingWebView {
            capturing.onEvaluate?(javaScript)
            return
        }
        swizzled_evaluateJavaScript(javaScript, inFrame: frame, inContentWorld: contentWorld, completionHandler: completionHandler) // original
    }
}
