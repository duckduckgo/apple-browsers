//
//  AIChatBrowserToolsBridgeTests.swift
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
import BrowserServicesKitTestsUtils
import AppEnvironment
import AppStatistics
import AppTelemetry
import BrowserDataMigration
import FeatureFlags_iOS
import JavaScriptCore
import Persistence
import PrivacyConfig
@_spi(Testing) import PixelKit
import SitePermissions
import UserScript
import WebKit
import XCTest
@testable import DuckDuckGo

@MainActor
final class AIChatBrowserToolsBridgeTests: XCTestCase {
    private func makeFixture(fire: Bool = false,
                             enabledFlags: [FeatureFlag] = [.aiChatBrowserTools, .aiChatBrowserToolListOpenTabs],
                             openBrowserAccessSettings: @escaping @MainActor (String) -> Bool = { _ in true }) -> BrowserToolsBridgeFixture {
        let fixture = BrowserToolsBridgeFixture(fire: fire, enabledFlags: enabledFlags, openBrowserAccessSettings: openBrowserAccessSettings)
        addTeardownBlock { @MainActor in fixture.cleanUp() }
        return fixture
    }

    private func publish(_ flags: [FeatureFlag], in fixture: BrowserToolsBridgeFixture) async {
        fixture.flags.enabledFeatureFlags = flags
        fixture.flags.triggerUpdate()
        await drainBridge()
    }

    private func drainBridge() async {
        let drained = expectation(description: "Feature update and broker delivery drained")
        Task { @MainActor in
            DispatchQueue.main.async { drained.fulfill() }
        }
        await fulfillment(of: [drained], timeout: 2)
    }

    private func assertEnabledConfiguration(_ payload: [String: Any]?, file: StaticString = #filePath, line: UInt = #line) throws {
        let payload = try XCTUnwrap(payload, file: file, line: line)
        let configuration = try XCTUnwrap(payload["clientTools"] as? [String: Any], file: file, line: line)
        let data = try JSONSerialization.data(withJSONObject: configuration)
        XCTAssertEqual(try JSONDecoder().decode(ClientToolsConfiguration.self, from: data).capabilities,
                       [.listOpenTabs], file: file, line: line)
    }

    func testConfigurationUpdatesDeduplicateEffectiveFlagsAndEncodeExplicitNull() async throws {
        let fixture = makeFixture()
        _ = fixture.script
        await publish([.aiChatBrowserTools, .aiChatBrowserToolListOpenTabs], in: fixture)
        XCTAssertTrue(fixture.webView.configurationPayloads.isEmpty)
        await publish([.aiChatBrowserToolListOpenTabs], in: fixture)
        XCTAssertEqual(fixture.webView.configurationPayloads.count, 1)
        XCTAssertTrue(fixture.webView.configurationPayloads.last?["clientTools"] is NSNull)
        await publish([], in: fixture)
        XCTAssertEqual(fixture.webView.configurationPayloads.count, 1)
        await publish([.aiChatBrowserTools, .aiChatBrowserToolListOpenTabs], in: fixture)
        XCTAssertEqual(fixture.webView.configurationPayloads.count, 2)
        try assertEnabledConfiguration(fixture.webView.configurationPayloads.last)
        await publish([.aiChatBrowserTools], in: fixture)
        XCTAssertEqual(fixture.webView.configurationPayloads.count, 3)
        XCTAssertTrue(fixture.webView.configurationPayloads.last?["clientTools"] is NSNull)
        await publish([.aiChatBrowserTools], in: fixture)
        XCTAssertEqual(fixture.webView.configurationPayloads.count, 3)
    }

    func testInitiallyDisabledToolCanEnableForFullAndContextualChat() async throws {
        for contextual in [false, true] {
            let fixture = makeFixture(enabledFlags: [.aiChatBrowserTools])
            fixture.script.setDisplayMode(contextual ? .contextual : .fullTab)
            await publish([.aiChatBrowserTools], in: fixture)
            XCTAssertTrue(fixture.webView.configurationPayloads.isEmpty)
            await publish([.aiChatBrowserTools, .aiChatBrowserToolListOpenTabs], in: fixture)
            XCTAssertEqual(fixture.webView.configurationPayloads.count, 1)
            try assertEnabledConfiguration(fixture.webView.configurationPayloads.last)
        }
    }

    func testInitiallyDisabledParentCanEnableForFullAndContextualChatWithoutReplacingSource() async throws {
        for contextual in [false, true] {
            let fixture = makeFixture(enabledFlags: [.aiChatBrowserToolListOpenTabs])
            let source = fixture.script
            source.setDisplayMode(contextual ? .contextual : .fullTab)
            await publish([.aiChatBrowserToolListOpenTabs], in: fixture)
            XCTAssertNil(fixture.service.configuration(for: source))
            let unavailable = await fixture.invoke()
            XCTAssertEqual(unavailable, .failure(callId: "call", error: .unavailable))
            XCTAssertTrue(fixture.webView.configurationPayloads.isEmpty)
            XCTAssertTrue(fixture.webView.permissionPrompts.isEmpty)
            XCTAssertEqual(fixture.listings, 0)

            await publish([.aiChatBrowserTools, .aiChatBrowserToolListOpenTabs], in: fixture)
            XCTAssertEqual(fixture.webView.configurationPayloads.count, 1)
            let payload = try XCTUnwrap(fixture.webView.configurationPayloads.first)
            let expected: [String: Any] = ["clientTools": ["protocolVersion": 1,
                                                        "capabilities": [["name": "listOpenTabs", "version": 1]]]]
            XCTAssertEqual(payload as NSDictionary, expected as NSDictionary)
            XCTAssertEqual(fixture.service.configuration(for: source)?.capabilities, [.listOpenTabs])
            let allowed = await fixture.invoke()
            XCTAssertEqual(allowed, fixture.success)
            XCTAssertEqual(fixture.listings, 1)
            XCTAssertTrue(fixture.webView.permissionPrompts.isEmpty)
        }
    }

    func testConfigurationUpdatesRejectUntrustedMissingAndHomepageDocuments() async {
        for url in [nil, URL(string: "https://untrusted.example/chat"), URL(string: "https://duckduckgo.com/")] {
            let fixture = makeFixture()
            _ = fixture.script
            fixture.webView.documentURL = url
            await publish([], in: fixture)
            XCTAssertTrue(fixture.webView.configurationPayloads.isEmpty)
            XCTAssertFalse(fixture.script.pushClientToolsChanged(ClientToolsChangedData(clientTools: nil)))
        }
    }

    func testConfigurationUpdatesHonorCustomDocumentPolicy() async {
        let fixture = makeFixture()
        let settings = AIChatDebugSettings(userDefault: fixture.defaults)
        settings.customURL = "https://dev.example/start"
        settings.messagePolicyHostname = "dev.example:8443"
        let source = fixture.makeScript()
        fixture.webView.documentURL = URL(string: "https://dev.example:8443/chat")
        await publish([], in: fixture)
        XCTAssertEqual(fixture.webView.configurationPayloads.count, 1)
        XCTAssertTrue(fixture.webView.configurationPayloads.last?["clientTools"] is NSNull)
        fixture.webView.documentURL = URL(string: "https://dev.example:9443/chat")
        await publish([.aiChatBrowserTools, .aiChatBrowserToolListOpenTabs], in: fixture)
        XCTAssertEqual(fixture.webView.configurationPayloads.count, 1)
        XCTAssertFalse(source.pushClientToolsChanged(ClientToolsChangedData(clientTools: nil)))
    }

    func testConfigurationUpdatesRejectFireOwnerRemovedOwnerAndProcessLoss() async {
        let fire = makeFixture(fire: true)
        _ = fire.script
        await publish([], in: fire)
        XCTAssertTrue(fire.webView.configurationPayloads.isEmpty)
        let removed = makeFixture()
        _ = removed.script
        removed.ownerPresent = false
        await publish([], in: removed)
        XCTAssertTrue(removed.webView.configurationPayloads.isEmpty)
        let terminated = makeFixture()
        terminated.script.browserToolsDocumentProcessDidTerminate()
        await publish([], in: terminated)
        XCTAssertTrue(terminated.webView.configurationPayloads.isEmpty)
        terminated.script.browserToolsDocumentDidCommit()
        await publish([.aiChatBrowserTools, .aiChatBrowserToolListOpenTabs], in: terminated)
        XCTAssertEqual(terminated.webView.configurationPayloads.count, 1)
    }

    func testConfigurationUpdatesRejectCleanedUpAndReleasedSourcesButReachReplacement() async throws {
        let fixture = makeFixture()
        let stale = fixture.script
        stale.cleanUpForReplacement()
        stale.webView = fixture.webView
        stale.broker = fixture.broker
        var released: AIChatUserScript? = fixture.makeScript()
        weak var weakSource = released
        released = nil
        XCTAssertNil(weakSource)
        await publish([], in: fixture)
        XCTAssertTrue(fixture.webView.configurationPayloads.isEmpty)
        XCTAssertFalse(stale.pushClientToolsChanged(ClientToolsChangedData(clientTools: nil)))
        let replacement = fixture.makeScript()
        await publish([.aiChatBrowserTools, .aiChatBrowserToolListOpenTabs], in: fixture)
        XCTAssertEqual(fixture.webView.configurationPayloads.count, 1)
        try assertEnabledConfiguration(fixture.webView.configurationPayloads.last)
        replacement.detachBrowserTools()
        replacement.browserToolsService = fixture.service
        XCTAssertFalse(replacement.pushClientToolsChanged(ClientToolsChangedData(clientTools: nil)))
        await publish([], in: fixture)
        XCTAssertEqual(fixture.webView.configurationPayloads.count, 1)
    }

    func testChatLoadedDuringClearingReceivesConfigurationWithoutFlagChanges() async throws {
        for contextual in [false, true] {
            let fixture = makeFixture()
            let token = fixture.service.beginClearing(.all)
            fixture.script.setDisplayMode(contextual ? .contextual : .fullTab)
            fixture.script.browserToolsDocumentDidCommit()
            XCTAssertNil(fixture.service.configuration(for: fixture.script))
            let blocked = await fixture.invoke()
            XCTAssertEqual(blocked, .failure(callId: "call", error: .unavailable))
            XCTAssertEqual(fixture.listings, 0)
            XCTAssertTrue(fixture.webView.configurationPayloads.isEmpty)

            fixture.service.endClearing(token)
            await drainBridge()

            XCTAssertEqual(fixture.webView.configurationPayloads.count, 1)
            try assertEnabledConfiguration(fixture.webView.configurationPayloads.last)
            let available = await fixture.invoke()
            XCTAssertEqual(available, fixture.success)
        }
    }

    func testConfigurationRequestedDuringClearingWaitsForFinalTokenAndPushesOnce() async throws {
        let fixture = makeFixture()
        let first = fixture.service.beginClearing(.all)
        XCTAssertNil(fixture.service.configuration(for: fixture.script))
        let second = fixture.service.beginClearing(.owner(tabID: fixture.owner.uid))
        XCTAssertNil(fixture.service.configuration(for: fixture.script))

        fixture.service.endClearing(first)
        await drainBridge()
        XCTAssertTrue(fixture.webView.configurationPayloads.isEmpty)

        fixture.service.endClearing(second)
        await drainBridge()
        XCTAssertEqual(fixture.webView.configurationPayloads.count, 1)
        try assertEnabledConfiguration(fixture.webView.configurationPayloads.last)

        fixture.service.endClearing(second)
        await drainBridge()
        XCTAssertEqual(fixture.webView.configurationPayloads.count, 1)
    }

    func testDeferredInitialConfigurationRejectsStaleSourcesAndInvalidOwnersOrDocuments() async {
        for transition in ["commit", "processLoss", "detach", "removeOwner", "untrustedDocument"] {
            let fixture = makeFixture()
            let token = fixture.service.beginClearing(.all)
            XCTAssertNil(fixture.service.configuration(for: fixture.script))
            switch transition {
            case "commit": fixture.script.browserToolsDocumentDidCommit()
            case "processLoss": fixture.script.browserToolsDocumentProcessDidTerminate()
            case "detach": fixture.script.detachBrowserTools()
            case "removeOwner": fixture.ownerPresent = false
            default: fixture.webView.documentURL = URL(string: "https://untrusted.example/chat")
            }

            fixture.service.endClearing(token)
            await drainBridge()

            XCTAssertTrue(fixture.webView.configurationPayloads.isEmpty, transition)
        }
    }

    func testConfigurationRequestedWhileDisabledDuringClearingDoesNotScheduleRefresh() async {
        let fixture = makeFixture(enabledFlags: [.aiChatBrowserToolListOpenTabs])
        let token = fixture.service.beginClearing(.all)
        XCTAssertNil(fixture.service.configuration(for: fixture.script))

        fixture.service.endClearing(token)
        await drainBridge()

        XCTAssertTrue(fixture.webView.configurationPayloads.isEmpty)
    }

    func testConfigurationRevocationWaitsForFinalOverlappingClearingToken() async {
        let fixture = makeFixture()
        _ = fixture.script
        let first = fixture.service.beginClearing(.owner(tabID: fixture.owner.uid))
        let second = fixture.service.beginClearing(.chats(ids: ["chat"]))
        await publish([], in: fixture)
        XCTAssertTrue(fixture.webView.configurationPayloads.isEmpty)
        fixture.service.endClearing(first)
        await drainBridge()
        XCTAssertTrue(fixture.webView.configurationPayloads.isEmpty)
        fixture.service.didClear(second)
        fixture.service.endClearing(second)
        await drainBridge()
        XCTAssertEqual(fixture.webView.configurationPayloads.count, 1)
        XCTAssertTrue(fixture.webView.configurationPayloads.last?["clientTools"] is NSNull)
        await publish([], in: fixture)
        XCTAssertEqual(fixture.webView.configurationPayloads.count, 1)
    }

    func testConfigurationRefreshCoalescesLatestValueDuringClearing() async throws {
        let fixture = makeFixture()
        _ = fixture.script
        let token = fixture.service.beginClearing(.all)
        await publish([], in: fixture)
        await publish([.aiChatBrowserTools, .aiChatBrowserToolListOpenTabs], in: fixture)
        await publish([.aiChatBrowserTools], in: fixture)
        await publish([.aiChatBrowserTools, .aiChatBrowserToolListOpenTabs], in: fixture)
        XCTAssertTrue(fixture.webView.configurationPayloads.isEmpty)
        fixture.service.endClearing(token)
        await drainBridge()
        XCTAssertEqual(fixture.webView.configurationPayloads.count, 1)
        try assertEnabledConfiguration(fixture.webView.configurationPayloads.last)
    }

    func testConfigurationPushRequiresBrokerAndSourceBindingEvenWhenDisabled() async {
        let fixture = makeFixture()
        let source = fixture.script
        source.broker = nil
        await publish([], in: fixture)
        XCTAssertFalse(source.pushClientToolsChanged(ClientToolsChangedData(clientTools: nil)))
        XCTAssertTrue(fixture.webView.configurationPayloads.isEmpty)
        source.broker = fixture.broker
        XCTAssertTrue(source.pushClientToolsChanged(ClientToolsChangedData(clientTools: nil)))
        await drainBridge()
        XCTAssertTrue(fixture.webView.configurationPayloads.last?["clientTools"] is NSNull)
        let foreign = AIChatUserScript(handler: fixture.handler, debugSettings: AIChatDebugSettings(userDefault: fixture.defaults))
        foreign.webView = fixture.webView
        foreign.broker = fixture.broker
        foreign.browserToolsService = fixture.service
        XCTAssertFalse(foreign.pushClientToolsChanged(ClientToolsChangedData(clientTools: nil)))
    }

    func testPendingConfigurationRechecksOwnerAndDocumentAfterClearing() async {
        for removeOwner in [false, true] {
            let fixture = makeFixture()
            _ = fixture.script
            let token = fixture.service.beginClearing(.all)
            await publish([], in: fixture)
            if removeOwner {
                fixture.ownerPresent = false
            } else {
                fixture.webView.documentURL = URL(string: "https://untrusted.example/chat")
            }
            fixture.service.endClearing(token)
            await drainBridge()
            XCTAssertTrue(fixture.webView.configurationPayloads.isEmpty)
        }
    }

    func testPendingConfigurationIsDiscardedOnCommitProcessLossAndDetach() async {
        for transition in ["commit", "processLoss", "detach"] {
            let fixture = makeFixture()
            _ = fixture.script
            let token = fixture.service.beginClearing(.all)
            await publish([], in: fixture)
            switch transition {
            case "commit": fixture.script.browserToolsDocumentDidCommit()
            case "processLoss": fixture.script.browserToolsDocumentProcessDidTerminate()
            default: fixture.script.detachBrowserTools()
            }
            fixture.service.endClearing(token)
            await drainBridge()
            XCTAssertTrue(fixture.webView.configurationPayloads.isEmpty, transition)
        }
    }

    func testHandlerParsesBeforeMissingSourceAndPreservesInvalidIdentifierEcho() async {
        let fixture = makeFixture()
        for identifier in ["readable", String(repeating: "é", count: 64), String(repeating: "é", count: 65)] {
            let result = await fixture.handler.executeClientTool(params: ["callId": identifier], source: nil)
            XCTAssertEqual(result, .failure(callId: identifier.utf8.count <= 128 ? identifier : "", error: .invalidArguments))
        }
        let unavailable = await fixture.handler.executeClientTool(params: fixture.params(), source: nil)
        XCTAssertEqual(unavailable, .failure(callId: "call", error: .unavailable))
    }

    func testConfigurationRoutePreservesExistingFieldsForUntrustedOrHomepageSource() async throws {
        let fixture = makeFixture()
        let message = WKScriptMessage.mock(webView: nil, frameInfo: .mock(isMainFrame: true, securityOriginHost: "duckduckgo.com"))
        let original = try XCTUnwrap(fixture.handler.getAIChatNativeConfigValues(params: [:], message: message) as? AIChatNativeConfigValues)
        let route = try XCTUnwrap(fixture.script.handler(forMethodNamed: "getAIChatNativeConfigValues"))
        fixture.webView.documentURL = URL(string: "https://duckduckgo.com/")
        let routed = try await route([:], message)
        let response = try XCTUnwrap(routed as? AIChatNativeConfigValues)
        XCTAssertNil(response.clientTools)
        let encoded = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(response)) as? [String: Any])
        XCTAssertEqual(encoded["supportsBrowserTools"] as? Bool, false)
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        XCTAssertEqual(try encoder.encode(response), try encoder.encode(original))
    }

    func testConfigurationRouteReturnsHandlerResponseUnchangedWhenToolsAreDisabledOrUnbound() async throws {
        let fixture = makeFixture()
        var original = AIChatNativeConfigValues.defaultValues
        original.clientTools = try ClientToolsConfiguration(capabilities: [.listOpenTabs])
        let handler = MockAIChatUserScriptHandling()
        handler.nativeConfigResponse = original
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        for bound in [true, false] {
            fixture.flags.enabledFeatureFlags = bound ? [.aiChatBrowserToolListOpenTabs] : [.aiChatBrowserTools, .aiChatBrowserToolListOpenTabs]
            let source = AIChatUserScript(handler: handler, debugSettings: AIChatDebugSettings(userDefault: fixture.defaults))
            source.browserToolsService = bound ? fixture.service : nil
            let route = try XCTUnwrap(source.handler(forMethodNamed: "getAIChatNativeConfigValues"))
            let routed = try await route([:], WKScriptMessage())
            let response = try XCTUnwrap(routed as? AIChatNativeConfigValues)
            XCTAssertEqual(try encoder.encode(response), try encoder.encode(original))
        }
    }

    func testConfigurationRouteStillReturnsHandlerResponseAfterSourceRelease() async throws {
        let fixture = makeFixture()
        var source: AIChatUserScript? = fixture.makeScript()
        weak var releasedSource = source
        let route = try XCTUnwrap(source?.handler(forMethodNamed: "getAIChatNativeConfigValues"))
        source?.detachBrowserTools()
        source = nil
        XCTAssertNil(releasedSource)
        let message = WKScriptMessage.mock(webView: nil, frameInfo: .mock(isMainFrame: true, securityOriginHost: "duck.ai"))
        let original = try XCTUnwrap(fixture.handler.getAIChatNativeConfigValues(params: [:], message: message) as? AIChatNativeConfigValues)
        let routed = try await route([:], message)
        let response = try XCTUnwrap(routed as? AIChatNativeConfigValues)
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        XCTAssertEqual(try encoder.encode(response), try encoder.encode(original))
    }

    func testRetainedRouteAfterSourceReleaseStillParsesValidRequestAsUnavailable() async throws {
        let fixture = makeFixture()
        var source: AIChatUserScript? = fixture.makeScript()
        let route = try XCTUnwrap(source?.handler(forMethodNamed: "executeClientTool"))
        source?.detachBrowserTools()
        source = nil
        let result = try await route(fixture.params(), WKScriptMessage()) as? ExecuteClientToolResponse
        XCTAssertEqual(result, .failure(callId: "call", error: .unavailable))
    }

    func testActualScriptRouteExecutesToolFromTrustedWebKitMessage() async throws {
        let fixture = makeFixture()
        let documentURL = try XCTUnwrap(fixture.webView.url)
        let message = BrowserToolsTrustedScriptMessage(
            webView: fixture.webView,
            frameInfo: .mock(isMainFrame: true, securityOrigin: MockWKSecurityOrigin.new(url: documentURL)))
        let route = try XCTUnwrap(fixture.script.handler(forMethodNamed: "executeClientTool"))

        let result = try await route(fixture.params(), message) as? ExecuteClientToolResponse

        XCTAssertEqual(result, fixture.success)
        XCTAssertEqual(fixture.listings, 1)
        XCTAssertEqual(fixture.presenter.prompts.count, 1)
        let calls = fixture.pixels.actualFireCalls
        XCTAssertEqual(calls.map(\.pixel.name), [
            "aichat_tools_prompt_answered", "aichat_tools_call", "aichat_tools_used", "aichat_tools_used_list_open_tabs"
        ])
        XCTAssertEqual(calls.map(\.frequency), [.standard, .standard, .daily, .daily])
        XCTAssertEqual(calls.first?.pixel.parameters?["answer"], "allow_once")
        let toolCall = try XCTUnwrap(calls.first { $0.pixel.name == "aichat_tools_call" }?.pixel.parameters)
        XCTAssertEqual(toolCall["result"], "success")
        XCTAssertEqual(toolCall["permission_path"], "prompt")
        XCTAssertEqual(toolCall["result_count"], "1-5")
        XCTAssertEqual(Set(toolCall.keys), ["tool", "result", "permission_path", "duration", "result_count"])
    }

    func testProtocolErrorPixelsKeepOnlyKnownNamesAndNeverFireInFireMode() async throws {
        for fire in [false, true] {
            let fixture = makeFixture(fire: fire)
            let documentURL = try XCTUnwrap(fixture.webView.url)
            let message = BrowserToolsTrustedScriptMessage(
                webView: fixture.webView,
                frameInfo: .mock(isMainFrame: true, securityOrigin: MockWKSecurityOrigin.new(url: documentURL)))
            let route = try XCTUnwrap(fixture.script.handler(forMethodNamed: "executeClientTool"))
            _ = try await route(["callId": "malformed", "capability": ["name": "listOpenTabs"]], message)
            _ = try await route(["callId": "unknown", "capability": ["name": "privatePageTitle", "version": 1], "input": [:]], message)

            let calls = fixture.pixels.actualFireCalls
            XCTAssertEqual(calls.map(\.pixel.name), fire ? [] : ["aichat_tools_protocol_error", "aichat_tools_protocol_error"])
            XCTAssertEqual(calls.compactMap(\.pixel.parameters), fire ? [] : [
                ["reason": "invalid_request", "tool": "list_open_tabs"],
                ["reason": "unknown_capability", "tool": "unknown"]
            ])
        }
    }

    func testAnswerMetricsRequireAnEligibleChatAndAllowlistedValues() async throws {
        for fire in [false, true] {
            let fixture = makeFixture(fire: fire)
            let documentURL = try XCTUnwrap(fixture.webView.url)
            let message = BrowserToolsTrustedScriptMessage(
                webView: fixture.webView,
                frameInfo: .mock(isMainFrame: true, securityOrigin: MockWKSecurityOrigin.new(url: documentURL)))
            let configRoute = try XCTUnwrap(fixture.script.handler(forMethodNamed: "getAIChatNativeConfigValues"))
            let config = try await configRoute([:], message) as? AIChatNativeConfigValues
            XCTAssertEqual(config?.supportsBrowserToolsAnswerMetrics, !fire)

            let route = try XCTUnwrap(fixture.script.handler(forMethodNamed: "reportMetric"))
            var params: [String: Any] = [
                "metricName": "browserToolsAnswerRated",
                "modelTier": "plus",
                "browserTools": [
                    ["name": "listOpenTabs", "result": "not_allowed"],
                    ["name": "listOpenTabs", "result": "success"],
                    ["name": "privatePageTitle", "result": "success"]
                ],
                "rating": "down"
            ]
            _ = try await route(params, WKScriptMessage())
            _ = try await route(params, message)
            params["rating"] = "privatePageTitle"
            _ = try await route(params, message)
            _ = try await route(["metricName": "browserToolsAnswerCompleted"], message)

            let calls = fixture.pixels.actualFireCalls
            XCTAssertEqual(calls.map(\.pixel.name), fire ? [] : [
                "aichat_tools_enabled", "aichat_tools_answer_rated", "aichat_tools_answer_rated", "aichat_tools_answer_completed"
            ])
            XCTAssertEqual(calls.compactMap(\.pixel.parameters), fire ? [] : [
                ["tool": "list_open_tabs", "tool_result": "success", "tools_in_answer": "1", "model_tier": "plus", "rating": "down"],
                ["tool": "any", "tool_result": "success", "tools_in_answer": "1", "model_tier": "plus", "rating": "down"],
                ["tool": "none", "tools_in_answer": "0", "model_tier": "unknown"]
            ])
        }
    }

    func testActualScriptRoutesRejectUntrustedWebKitMessageBeforePermission() async throws {
        let fixture = makeFixture()
        let route = try XCTUnwrap(fixture.script.handler(forMethodNamed: "executeClientTool"))
        let result = try await route(fixture.params(), WKScriptMessage()) as? ExecuteClientToolResponse
        XCTAssertEqual(result, .failure(callId: "call", error: .unavailable))
        let malformed = try await route(["callId": "echo"], WKScriptMessage()) as? ExecuteClientToolResponse
        XCTAssertEqual(malformed, .failure(callId: "echo", error: .invalidArguments))
        XCTAssertTrue(fixture.webView.permissionPrompts.isEmpty)
        XCTAssertEqual(fixture.listings, 0)
    }

    func testOpenSettingsRoutesOnlyBrowserPermissionsToBrowserTools() async throws {
        var browserAccessTabIDs: [String] = []
        let fixture = makeFixture(openBrowserAccessSettings: {
            browserAccessTabIDs.append($0)
            return true
        })
        let observer = SettingsMessageObserver()
        fixture.script.delegate = observer
        let documentURL = try XCTUnwrap(fixture.webView.url)
        let message = BrowserToolsTrustedScriptMessage(
            webView: fixture.webView,
            frameInfo: .mock(isMainFrame: true, securityOrigin: MockWKSecurityOrigin.new(url: documentURL)))
        let openSettings = try XCTUnwrap(fixture.script.handler(forMethodNamed: "openAIChatSettings"))

        _ = try await openSettings(["section": "browserPermissions"], message)
        _ = try await openSettings([String: String](), message)
        _ = try await openSettings(["section": "unknown"], message)

        XCTAssertEqual(browserAccessTabIDs, [fixture.owner.uid])
        XCTAssertEqual(observer.messages, [.openAIChatSettings, .openAIChatSettings])
    }

    func testOpenBrowserPermissionsUsesFallbackForBrokerAcceptedNonChatDocument() async throws {
        var browserAccessTabIDs: [String] = []
        let fixture = makeFixture(openBrowserAccessSettings: {
            browserAccessTabIDs.append($0)
            return true
        })
        let observer = SettingsMessageObserver()
        fixture.script.delegate = observer
        fixture.broker.registerSubfeature(delegate: fixture.script)
        let documentURL = try XCTUnwrap(URL(string: "https://duckduckgo.com/"))
        fixture.webView.documentURL = documentURL
        let body: [String: Any] = [
            "featureName": fixture.script.featureName,
            "context": fixture.broker.context,
            "method": "openAIChatSettings",
            "params": ["section": "browserPermissions"]
        ]
        let message = WKScriptMessage.mock(
            webView: fixture.webView,
            frameInfo: .mock(isMainFrame: true, securityOrigin: MockWKSecurityOrigin.new(url: documentURL)),
            body: body)
        let action = fixture.broker.messageHandlerFor(message)
        guard case .notify = action else {
            return XCTFail("Expected broker to accept settings notification from DuckDuckGo homepage")
        }
        _ = try await fixture.broker.execute(action: action, original: message)

        XCTAssertTrue(browserAccessTabIDs.isEmpty)
        XCTAssertEqual(observer.messages, [.openAIChatSettings])

        for (origin, isMainFrame) in [("https://untrusted.example/", true), (documentURL.absoluteString, false)] {
            let originURL = try XCTUnwrap(URL(string: origin))
            let rejectedMessage = WKScriptMessage.mock(
                webView: fixture.webView,
                frameInfo: .mock(isMainFrame: isMainFrame, securityOrigin: MockWKSecurityOrigin.new(url: originURL)),
                body: body)
            guard case .error(.policyRestriction) = fixture.broker.messageHandlerFor(rejectedMessage) else {
                return XCTFail("Expected broker to reject untrusted origin or subframe")
            }
        }
        XCTAssertTrue(browserAccessTabIDs.isEmpty)
        XCTAssertEqual(observer.messages, [.openAIChatSettings])
    }

    func testOpenBrowserPermissionsFallsBackOnlyWhenUnavailable() async throws {
        for fire in [false, true] {
            var browserAccessTabIDs: [String] = []
            let fixture = makeFixture(fire: fire, openBrowserAccessSettings: {
                browserAccessTabIDs.append($0)
                return false
            })
            let observer = SettingsMessageObserver()
            fixture.script.delegate = observer
            let documentURL = try XCTUnwrap(fixture.webView.url)
            let message = BrowserToolsTrustedScriptMessage(
                webView: fixture.webView,
                frameInfo: .mock(isMainFrame: true, securityOrigin: MockWKSecurityOrigin.new(url: documentURL)))
            let openSettings = try XCTUnwrap(fixture.script.handler(forMethodNamed: "openAIChatSettings"))

            _ = try await openSettings(["section": "browserPermissions"], message)

            XCTAssertEqual(browserAccessTabIDs, fire ? [] : [fixture.owner.uid])
            XCTAssertEqual(observer.messages, [.openAIChatSettings])

            fixture.script.detachBrowserTools()
            _ = try await openSettings(["section": "browserPermissions"], message)
            let expectedMessages: [AIChatUserScriptMessages] = [.openAIChatSettings, .openAIChatSettings]
            XCTAssertEqual(observer.messages, expectedMessages)

            fixture.script.browserToolsService = fixture.service
            _ = try await openSettings(["section": "browserPermissions"], message)

            XCTAssertEqual(browserAccessTabIDs, fire ? [] : [fixture.owner.uid])
            XCTAssertEqual(observer.messages, expectedMessages + [.openAIChatSettings])
        }
    }

    func testOriginRequiresActualCurrentSchemeHostAndEffectivePort() {
        let document = URL(string: "https://dev.example:8443/chat")!
        XCTAssertTrue(AIChatUserScript.browserToolsOriginMatches(scheme: "https", host: "dev.example", port: 8443, document: document))
        XCTAssertFalse(AIChatUserScript.browserToolsOriginMatches(scheme: "https", host: "dev.example", port: 443, document: document))
        XCTAssertFalse(AIChatUserScript.browserToolsOriginMatches(scheme: "http", host: "dev.example", port: 8443, document: document))
        XCTAssertFalse(AIChatUserScript.browserToolsOriginMatches(scheme: "https", host: "other.example", port: 8443, document: document))
        XCTAssertTrue(AIChatUserScript.browserToolsOriginMatches(
            scheme: "https", host: "duck.ai", port: 0, document: URL(string: "https://duck.ai/chat")!))
    }

    func testMessageBoundaryRejectsForeignViewSubframeAndHomepage() {
        let fixture = makeFixture()
        var message = BrowserToolsBoundaryMessage(webView: fixture.webView)
        XCTAssertTrue(fixture.script.acceptsBrowserToolsMessage(message, senderScheme: "https", senderHost: "duck.ai", senderPort: 443))
        message.mainFrame = false
        XCTAssertFalse(fixture.script.acceptsBrowserToolsMessage(message, senderScheme: "https", senderHost: "duck.ai", senderPort: 443))
        message.mainFrame = true
        message.webView = WKWebView()
        XCTAssertFalse(fixture.script.acceptsBrowserToolsMessage(message, senderScheme: "https", senderHost: "duck.ai", senderPort: 443))
        message.webView = fixture.webView
        fixture.webView.documentURL = URL(string: "https://duckduckgo.com/")
        XCTAssertFalse(fixture.script.acceptsBrowserToolsMessage(message, senderScheme: "https", senderHost: "duck.ai", senderPort: 443))
    }

    func testCustomDocumentPreservesMatcherPortSemanticsAndBrokerPolicy() {
        let fixture = makeFixture()
        let settings = AIChatDebugSettings(userDefault: fixture.defaults)
        settings.customURL = "https://dev.example/start"
        settings.messagePolicyHostname = "dev.example:8443"
        let script = fixture.makeScript()
        fixture.webView.documentURL = URL(string: "https://dev.example:8443/chat")
        let message = BrowserToolsBoundaryMessage(webView: fixture.webView, host: "dev.example:8443")
        XCTAssertNotNil(fixture.service.configuration(for: script))
        XCTAssertTrue(script.acceptsBrowserToolsMessage(message, senderScheme: "https", senderHost: "dev.example", senderPort: 8443))
        XCTAssertFalse(script.acceptsBrowserToolsMessage(message, senderScheme: "https", senderHost: "dev.example", senderPort: 443))
        fixture.webView.documentURL = URL(string: "https://other.example:8443/chat")
        XCTAssertNil(fixture.service.configuration(for: script))
    }

    func testBindingBeforeOwnerMembershipResolvesAfterInsertionButCleanupCannotRebind() async {
        let fixture = makeFixture()
        fixture.ownerPresent = false
        let source = fixture.script
        XCTAssertNil(fixture.service.configuration(for: source))
        fixture.ownerPresent = true
        XCTAssertNotNil(fixture.service.configuration(for: source))
        fixture.service.permissions.setState(.allow, forToolNamed: "listOpenTabs")
        let inserted = await fixture.invoke()
        XCTAssertEqual(inserted, fixture.success)
        source.cleanUpForReplacement()
        source.webView = fixture.webView
        let stale = await fixture.invoke()
        XCTAssertEqual(stale, .failure(callId: "call", error: .unavailable))
    }

    func testDiscoveryRequiresCurrentChatAndBothDynamicFlags() {
        let fixture = makeFixture()
        XCTAssertEqual(fixture.service.configuration(for: fixture.script)?.capabilities, [.listOpenTabs])
        fixture.webView.documentURL = URL(string: "https://duckduckgo.com/")
        XCTAssertNil(fixture.service.configuration(for: fixture.script))
        fixture.webView.documentURL = URL(string: "https://untrusted.example/chat")
        XCTAssertNil(fixture.service.configuration(for: fixture.script))
        fixture.webView.documentURL = URL(string: "https://duck.ai/chat")
        fixture.flags.enabledFeatureFlags = [.aiChatBrowserTools]
        XCTAssertNil(fixture.service.configuration(for: fixture.script))
        XCTAssertTrue(fixture.service.canPushMetadata(from: fixture.script))
        fixture.flags.enabledFeatureFlags = [.aiChatBrowserToolListOpenTabs]
        XCTAssertNil(fixture.service.configuration(for: fixture.script))
        XCTAssertFalse(fixture.service.canPushMetadata(from: fixture.script))
    }

    func testNativeAllowOnceReturnsOriginalExecutionResultWithoutWebPermissionPrompt() async {
        let fixture = makeFixture()
        let result = await fixture.invoke()
        XCTAssertEqual(result, fixture.success)
        XCTAssertEqual(fixture.listings, 1)
        XCTAssertEqual(fixture.presenter.prompts.map(\.toolName), ["listOpenTabs"])
        XCTAssertTrue(fixture.webView.permissionPrompts.isEmpty)
        XCTAssertNil(fixture.service.permissions.state(forToolNamed: "listOpenTabs"))
    }

    func testCleanupCancelsGrantedListingAndDoesNotReviveOldSource() async throws {
        let fixture = makeFixture()
        guard case .granted(_, let performExecution) = try await fixture.authorizeListing() else {
            return XCTFail("Expected native authorization")
        }
        fixture.script.cleanUpForReplacement()
        let result = await performExecution {
            XCTFail("Cleaned-up source must not execute")
            return .success([:])
        }
        XCTAssertNil(result)
        XCTAssertEqual(fixture.listings, 0)
        fixture.script.webView = fixture.webView
        let stale = await fixture.invoke()
        XCTAssertEqual(stale, .failure(callId: "call", error: .unavailable))
        let replacement = fixture.makeScript()
        let renewed = await fixture.handler.executeClientTool(params: fixture.params(), source: replacement)
        XCTAssertEqual(renewed, fixture.success)
    }

    func testDisabledFlagsRejectInvocationWithoutWritingOrListing() async {
        let states: [[FeatureFlag]] = [[.aiChatBrowserTools], [.aiChatBrowserToolListOpenTabs]]
        for enabled in states {
            let fixture = makeFixture(enabledFlags: enabled)
            let result = await fixture.invoke()
            XCTAssertEqual(result, .failure(callId: "call", error: .unavailable))
            XCTAssertNil(fixture.service.permissions.state(forToolNamed: "listOpenTabs"))
            XCTAssertEqual(fixture.listings, 0)
            XCTAssertTrue(fixture.webView.permissionPrompts.isEmpty)
        }
    }

    func testAskToolWithoutStoredDecisionIsCancelledWithoutExecuting() async {
        let fixture = makeFixture()
        let tool = BrowserToolsBridgeAskTool()
        let authorization = await fixture.service.clientToolPermissions.authorize(callID: "call", tool: tool, prompter: fixture.script)
        switch authorization {
        case .refused(let error, _, _):
            XCTAssertEqual(error, .cancelled)
        case .granted(_, let performExecution):
            XCTFail("A tool requiring a native prompt must be cancelled")
            _ = await performExecution {
                await tool.execute(arguments: [:], context: BrowserToolCallContext(ownerTabID: fixture.owner.uid, isBurner: false))
            }
        }
        XCTAssertEqual(tool.executions, 0)
        XCTAssertNil(fixture.service.permissions.state(forToolNamed: tool.name))
        XCTAssertTrue(fixture.webView.permissionPrompts.isEmpty)
    }

    func testOwnerRemovalCancelsGrantedListingWithoutPersistingPermission() async throws {
        let fixture = makeFixture()
        guard case .granted(_, let performExecution) = try await fixture.authorizeListing() else {
            return XCTFail("Expected native authorization")
        }
        fixture.service.detachSources(ownerTabID: fixture.owner.uid)
        let result = await performExecution {
            XCTFail("Removed owner must not execute")
            return .success([:])
        }
        XCTAssertNil(result)
        XCTAssertEqual(fixture.listings, 0)
        XCTAssertNil(fixture.service.permissions.state(forToolNamed: "listOpenTabs"))
    }

    func testCommitAndProcessLossCancelOnlyLocalSourceAndRequireRealCommit() async {
        let fixture = makeFixture()
        let contextual = fixture.makeScript()
        fixture.service.permissions.setState(.allow, forToolNamed: "listOpenTabs")
        fixture.script.browserToolsDocumentProcessDidTerminate()
        let lost = await fixture.invoke()
        XCTAssertEqual(lost, .failure(callId: "call", error: .unavailable))
        let actual1 = await fixture.handler.executeClientTool(params: fixture.params(), source: contextual)
        XCTAssertEqual(actual1, fixture.success)
        fixture.script.browserToolsDocumentDidCommit()
        let actual2 = await fixture.invoke()
        XCTAssertEqual(actual2, fixture.success)
        fixture.script.browserToolsDocumentDidCommit()
        let actual3 = await fixture.invoke()
        XCTAssertEqual(actual3, fixture.success)
    }

    func testDocumentLossCancelsGrantedListingButAnotherSourceSameOwnerStillWorks() async throws {
        for processLoss in [false, true] {
            let fixture = makeFixture()
            let contextual = fixture.makeScript()
            guard case .granted(_, let performExecution) = try await fixture.authorizeListing() else {
                return XCTFail("Expected native authorization")
            }
            if processLoss {
                fixture.script.browserToolsDocumentProcessDidTerminate()
            } else {
                fixture.script.browserToolsDocumentDidCommit()
            }
            let cancelled = await performExecution {
                XCTFail("Replaced or terminated document must not execute")
                return .success([:])
            }
            XCTAssertNil(cancelled)
            XCTAssertEqual(fixture.listings, 0)
            let contextualResult = await fixture.handler.executeClientTool(params: fixture.params(), source: contextual)
            XCTAssertEqual(contextualResult, fixture.success)
            let sourceResult = await fixture.invoke()
            XCTAssertEqual(sourceResult, processLoss ? .failure(callId: "call", error: .unavailable) : fixture.success)
        }
    }

    func testStoredAllowStillHonorsFireOwnerAndProcessLoss() async {
        let fixture = makeFixture()
        fixture.service.permissions.setState(.allow, forToolNamed: "listOpenTabs")
        let first = fixture.service.beginClearing(.all)
        let second = fixture.service.beginClearing(.chats(ids: ["chat"]))
        XCTAssertNil(fixture.service.configuration(for: fixture.script))
        let actual6 = await fixture.invoke()
        XCTAssertEqual(actual6, .failure(callId: "call", error: .unavailable))
        fixture.service.endClearing(first)
        let actual7 = await fixture.invoke()
        XCTAssertEqual(actual7, .failure(callId: "call", error: .unavailable))
        fixture.service.endClearing(second)
        let actual8 = await fixture.invoke()
        XCTAssertEqual(actual8, fixture.success)
        fixture.ownerPresent = false
        let actual9 = await fixture.invoke()
        XCTAssertEqual(actual9, .failure(callId: "call", error: .unavailable))
        XCTAssertEqual(fixture.service.permissions.state(forToolNamed: "listOpenTabs"), .allow)
    }

    func testFireCancelsGrantedBeforeExecutionAndFailureAllowsFreshRequest() async throws {
        let fixture = makeFixture()
        guard case .granted(_, let performExecution) = try await fixture.authorizeListing() else {
            return XCTFail("Expected native authorization")
        }
        let token = fixture.service.beginClearing(.chats(ids: ["chat"]))
        fixture.service.endClearing(token)
        let cancelled = await performExecution {
            XCTFail("Cleared document must not execute")
            return .success([:])
        }
        XCTAssertNil(cancelled)
        XCTAssertEqual(fixture.listings, 0)
        XCTAssertNil(fixture.service.permissions.state(forToolNamed: "listOpenTabs"))
        let actual11 = await fixture.invoke()
        XCTAssertEqual(actual11, fixture.success)
    }

    func testFireOwnerCannotDiscoverInvokeOrPersistPermission() async {
        let fixture = makeFixture(fire: true)
        fixture.service.permissions.setState(.allow, forToolNamed: "listOpenTabs")
        XCTAssertNil(fixture.service.configuration(for: fixture.script))
        let actual12 = await fixture.invoke()
        XCTAssertEqual(actual12, .failure(callId: "call", error: .unavailable))
        XCTAssertEqual(fixture.listings, 0)
        XCTAssertTrue(fixture.webView.permissionPrompts.isEmpty)
    }

    func testOwnerNavigationNotifiesOnlyItsContextualClient() async throws {
        let contextual = makeFixture()
        let otherContextual = makeFixture()
        let fullTab = makeFixture()
        let otherOwner = Tab(uid: "other-owner", link: Link(title: "Other", url: URL(string: "https://other.example")!), fireTab: false)
        contextual.script.setDisplayMode(.contextual)
        otherContextual.script.setDisplayMode(.contextual)
        fullTab.script.setDisplayMode(.fullTab)
        otherContextual.script.bindBrowserTools(to: contextual.service, owner: otherOwner) {
            let source = MultiTabAttachmentSource(currentTabID: otherOwner.uid, mode: .normal, tabsProvider: { [otherOwner] })
            return BrowserToolScope(owner: otherOwner, source: source, selectedTabID: { otherOwner.uid })
        }
        fullTab.script.bindBrowserTools(to: contextual.service, owner: contextual.owner) { [weak contextual] in
            contextual?.makeScope()
        }
        for client in [contextual, otherContextual, fullTab] {
            XCTAssertNotNil(contextual.service.configuration(for: client.script))
        }

        contextual.service.ownerDidNavigate(tabID: contextual.owner.uid, url: URL(string: "https://next.example"))
        await drainBridge()

        XCTAssertEqual(contextual.webView.metadataPayloads.count, 1)
        let payload = try XCTUnwrap(contextual.webView.metadataPayloads.first)
        XCTAssertEqual(payload["tabId"] as? String, contextual.owner.uid)
        XCTAssertEqual(payload["change"] as? String, "navigated")
        XCTAssertEqual(payload["url"] as? String, "https://next.example")
        XCTAssertEqual(payload["isAttachable"] as? Bool, true)
        XCTAssertTrue(otherContextual.webView.metadataPayloads.isEmpty)
        XCTAssertTrue(fullTab.webView.metadataPayloads.isEmpty)
    }

    func testContextualMetadataUsesOnlyMainFlagAndOwnerNavigationPreservesToolAvailability() async {
        let fixture = makeFixture()
        fixture.script.setDisplayMode(.contextual)
        let metadata = expectation(description: "Owner navigation metadata delivered")
        fixture.webView.onTabChanged = { params in
            XCTAssertEqual(params["tabId"] as? String, "owner")
            XCTAssertEqual(params["change"] as? String, "navigated")
            XCTAssertEqual(params["url"] as? String, "https://next.example")
            XCTAssertNil(params["title"])
            metadata.fulfill()
        }
        fixture.service.ownerDidNavigate(tabID: fixture.owner.uid, url: URL(string: "https://next.example"))
        let allowed = await fixture.invoke()
        XCTAssertEqual(allowed, fixture.success)
        await fulfillment(of: [metadata], timeout: 2)
        fixture.flags.enabledFeatureFlags = [.aiChatBrowserTools]
        let childDisabled = expectation(description: "Metadata independent of tool flag")
        let settings = AIChatDebugSettings(userDefault: fixture.defaults)
        settings.customURL = "https://dev.example/chat"
        fixture.webView.onTabChanged = { params in
            XCTAssertEqual(params["url"] as? String, "https://dev.example/chat")
            XCTAssertEqual(params["isAttachable"] as? Bool, false)
            childDisabled.fulfill()
        }
        fixture.service.ownerDidNavigate(tabID: fixture.owner.uid, url: URL(string: "https://dev.example/chat"))
        await fulfillment(of: [childDisabled], timeout: 2)
        fixture.flags.enabledFeatureFlags = []
        let deliveredCount = fixture.webView.metadataPayloads.count
        fixture.service.ownerDidNavigate(tabID: fixture.owner.uid, url: URL(string: "https://blocked.example"))
        let drained = expectation(description: "Queued bridge deliveries drained")
        DispatchQueue.main.async { drained.fulfill() }
        await fulfillment(of: [drained], timeout: 2)
        XCTAssertEqual(fixture.webView.metadataPayloads.count, deliveredCount)
    }
}

@MainActor
private final class BrowserToolsBridgeAskTool: BrowserTool {
    let name = "readTabContent"
    let permissionMode: BrowserToolPermissionMode = .ask
    let inputSchema: JSONValue = ["type": "object", "properties": [:]]
    private(set) var executions = 0

    func execute(arguments: JSONValue?, context: BrowserToolCallContext) async -> BrowserToolResult {
        executions += 1
        return .success([:])
    }
}

@MainActor
final class BrowserToolsBridgeFixture {
    let suiteName: String
    let defaults: UserDefaults
    let flags: MockFeatureFlagger
    let owner: Tab
    let service: AIChatBrowserToolsService
    let handler: AIChatUserScriptHandler
    let presenter = MockAIChatNativePermissionPresenter()
    let webView = BrowserToolsBridgeWebView()
    let pixels = PixelKitMock()
    let broker = UserScriptMessageBroker(context: "aiChat", requiresRunInPageContentWorld: true)
    var ownerPresent = true
    var listings = 0
    var sourceProvider: (() -> MultiTabAttachmentSource)?
    var pageAcquisitions = 0
    lazy var script = makeScript()

    init(fire: Bool = false, enabledFlags: [FeatureFlag] = [.aiChatBrowserTools, .aiChatBrowserToolListOpenTabs],
         capabilities: [ClientToolCapability]? = [.listOpenTabs], historyManager: HistoryManaging = MockHistoryManager(),
         openBrowserAccessSettings: @escaping @MainActor (String) -> Bool = { _ in true }) {
        let suiteName = UUID().uuidString
        let defaults = UserDefaults(suiteName: suiteName)!
        let flags = MockFeatureFlagger(internalUserDecider: MockInternalUserDecider(isInternalUser: true), enabledFeatureFlags: enabledFlags)
        self.suiteName = suiteName
        self.defaults = defaults
        self.flags = flags
        owner = Tab(uid: "owner", link: Link(title: "Owner", url: URL(string: "https://owner.example")!), fireTab: fire)
        service = AIChatBrowserToolsService(featureFlagger: flags, historyManager: historyManager, sitePermissionsStore: SitePermissionsStore(storage: defaults.keyedStoring()),
                                            openBrowserAccessSettings: openBrowserAccessSettings,
                                            capabilities: capabilities,
                                            pixelFiring: pixels)
        handler = AIChatUserScriptHandler(experimentalAIChatManager: ExperimentalAIChatManager(featureFlagger: flags),
                                          syncHandler: MockAIChatSyncHandling(), bonusHandler: MockAIChatBonusHandling(),
                                          featureFlagger: flags, keyValueStore: defaults)
    }

    func makeScript() -> AIChatUserScript {
        let script = AIChatUserScript(handler: handler, debugSettings: AIChatDebugSettings(userDefault: defaults))
        script.webView = webView
        script.broker = broker
        script.bindBrowserTools(to: service, owner: owner, presenter: presenter) { [weak self] in self?.makeScope() }
        return script
    }

    func makeScope() -> BrowserToolScope? {
        guard ownerPresent else { return nil }
        if let sourceProvider { return BrowserToolScope(owner: owner, source: sourceProvider(), selectedTabID: { [owner] in owner.uid }) }
        let source = MultiTabAttachmentSource(currentTabID: owner.uid, mode: owner.mode, tabsProvider: { [weak self] in
            guard let self, self.ownerPresent else { return [] }
            return [self.owner]
        })
        return BrowserToolScope(owner: owner, source: source, selectedTabID: { [weak self] in
            self?.listings += 1
            return self?.owner.uid
        })
    }

    func params() -> [String: Any] {
        ["callId": "call", "capability": ["name": "listOpenTabs", "version": 1], "input": [:]]
    }

    func authorizeListing() async throws -> ClientToolPermissionAuthorization {
        let tool = try XCTUnwrap(service.catalog.tool(for: .listOpenTabs))
        return await service.clientToolPermissions.authorize(callID: "call", tool: tool, prompter: script)
    }

    func invoke() async -> ExecuteClientToolResponse {
        await handler.executeClientTool(params: params(), source: script)
    }

    var success: ExecuteClientToolResponse {
        .success(callId: "call", value: ["tabs": [["tabId": "owner", "title": "Owner", "url": "https://owner.example",
                                                  "isCurrentTab": true, "isAttachable": true]]])
    }

    func cleanUp() {
        sourceProvider = nil
        webView.onTabChanged = nil
        script.detachBrowserTools()
        defaults.removePersistentDomain(forName: suiteName)
    }
}

@MainActor
final class BrowserToolsBridgeWebView: WKWebView {
    var documentURL: URL? = URL.duckAi.withChatID("chat")
    override var url: URL? { documentURL }
    var permissionPrompts: [[String: Any]] = []
    var configurationPayloads: [[String: Any]] = []
    var metadataPayloads: [[String: Any]] = []
    var onTabChanged: (([String: Any]) -> Void)?
    private let context = JSContext()!

    override func evaluateJavaScript(_ javaScriptString: String, completionHandler: (@MainActor @Sendable (Any?, Error?) -> Void)? = nil) {
        context.evaluateScript("""
            var capturedPermission = null;
            var capturedMetadata = null;
            var capturedConfiguration = null;
            var navigator = { duckduckgo: { messageHandlers: {
                clientToolsChanged: function(event) { capturedConfiguration = event.params; },
                clientToolPermissionRequested: function(event) { capturedPermission = event.params; },
                aiChatTabChanged: function(event) { capturedMetadata = event.params; }
            } } };
            """)
        context.evaluateScript(javaScriptString)
        if let error = context.exception { XCTFail("Bridge JavaScript failed: \(error)") }
        if let params = context.objectForKeyedSubscript("capturedPermission")?.toDictionary() as? [String: Any] {
            permissionPrompts.append(params)
        }
        if let params = context.objectForKeyedSubscript("capturedMetadata")?.toDictionary() as? [String: Any] {
            metadataPayloads.append(params)
            onTabChanged?(params)
        }
        if let params = context.objectForKeyedSubscript("capturedConfiguration")?.toDictionary() as? [String: Any] {
            configurationPayloads.append(params)
        }
        completionHandler?(nil, nil)
    }
}

private final class BrowserToolsTrustedScriptMessage: WKScriptMessage {
    private let sourceWebView: WKWebView
    private let sourceFrameInfo: WKFrameInfo

    override var webView: WKWebView? { sourceWebView }
    override var frameInfo: WKFrameInfo { sourceFrameInfo }

    init(webView: WKWebView, frameInfo: WKFrameInfo) {
        sourceWebView = webView
        sourceFrameInfo = frameInfo
        super.init()
    }
}

private final class SettingsMessageObserver: AIChatUserScriptDelegate {
    private(set) var messages: [AIChatUserScriptMessages] = []

    func aiChatUserScript(_ userScript: AIChatUserScript, didReceiveMessage message: AIChatUserScriptMessages) {
        messages.append(message)
    }

    func aiChatUserScript(_ userScript: AIChatUserScript, didReceiveMetric metric: AIChatMetric) {}
}

private struct BrowserToolsBoundaryMessage: UserScriptMessage {
    var webView: WKWebView?
    var host = "duck.ai"
    var mainFrame = true
    var messageName: String { "aiChat" }
    var messageBody: Any { [:] }
    var messageHost: String { host }
    var isMainFrame: Bool { mainFrame }
    var messageWebView: WKWebView? { webView }
}
