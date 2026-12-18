//
//  AIChatUserScriptTests.swift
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

import AIChat
import BrowserServicesKitTestsUtils
import Combine
import FeatureFlags_macOS
import PrivacyConfig
import UserScript
import WebKit
@_spi(Testing) import Persistence
@_spi(Testing) import PixelKit
import XCTest

@testable import DuckDuckGo_Privacy_Browser

final class AIChatUserScriptTests: XCTestCase {
    var mockHandler: MockAIChatUserScriptHandler!
    var userScript: AIChatUserScript!

    override func setUp() {
        super.setUp()
        mockHandler = MockAIChatUserScriptHandler()
        userScript = AIChatUserScript(handler: mockHandler, urlSettings: AIChatMockDebugSettings())
    }

    override func tearDown() {
        mockHandler = nil
        userScript = nil
        super.tearDown()
    }

    func testMessagesAreOnlyAcceptedFromHTTPSMainFrame() {
        XCTAssertEqual(userScript.messageFramePolicy, .secureMainFrame)
    }

    func testWhenCustomURLIsSetThenHTTPMainFrameIsAccepted() {
        var urlSettings = AIChatMockDebugSettings()
        urlSettings.customURL = "http://localhost:3000"

        let script = AIChatUserScript(handler: mockHandler, urlSettings: urlSettings)

        XCTAssertEqual(script.messageFramePolicy, .mainFrame)
    }

    func testPageContextIsOnlyAcceptedFromMainFrame() {
        XCTAssertEqual(PageContextUserScript().messageFramePolicy, .mainFrame)
    }

    @MainActor func testOpenSettingsMessageTriggersOpenSettingsMethod() async throws {
        let handler = try XCTUnwrap(userScript.handler(forMethodNamed: AIChatUserScriptMessages.openAIChatSettings.rawValue))
        _ = try await handler([""], WKScriptMessage.mock())

        XCTAssertTrue(mockHandler.didOpenSettings, "openSettings should be called")
    }

    @MainActor func testResponseReceivedMessageReachesHandler() async throws {
        let handler = try XCTUnwrap(userScript.handler(forMethodNamed: AIChatUserScriptMessages.responseReceived.rawValue))
        _ = try await handler([:], WKScriptMessage.mock())

        XCTAssertTrue(mockHandler.didReceiveResponse)
    }

    @MainActor func testGetAIChatNativeConfigValues() async throws {
        let handler = try XCTUnwrap(userScript.handler(forMethodNamed: AIChatUserScriptMessages.getAIChatNativeConfigValues.rawValue))
        let result = try await handler([""], WKScriptMessage.mock())

        XCTAssertTrue(mockHandler.didGetConfigValues, "getAIChatNativeConfigValues should be called")
        XCTAssertNil(result, "Expected result to be nil")
    }

    @MainActor func testCaptureScreenshotMessageRoutesToHandler() async throws {
        let handler = try XCTUnwrap(userScript.handler(forMethodNamed: AIChatUserScriptMessages.captureScreenshot.rawValue))
        _ = try await handler(["mode": "dragToSelect"], WKScriptMessage.mock())

        XCTAssertTrue(mockHandler.didCaptureScreenshot, "captureScreenshot should be called")
    }

    @MainActor func testNativeConfigDispatcherAddsEnabledClientToolsAndPreservesOtherValues() async throws {
        let service = makeBrowserToolsService()
        let pixels = PixelKitMock()
        userScript = AIChatUserScript(handler: mockHandler, urlSettings: AIChatMockDebugSettings(), browserTools: service, pixelFiring: pixels)
        var baseConfig = AIChatNativeConfigValues.defaultValues
        baseConfig.supportsResponseStateReporting = true
        mockHandler.configResponse = baseConfig
        let webView = ClientToolsDocumentWebView()
        webView.documentURL = URL(string: "https://duck.ai/chat")

        let config = try await nativeConfig(from: webView)

        let clientTools = try XCTUnwrap(config.clientTools)
        XCTAssertEqual(clientTools.protocolVersion, 1)
        XCTAssertEqual(clientTools.capabilities.map(\.name), ["listOpenTabs"])
        XCTAssertEqual(clientTools.capabilities.map(\.version), [1])
        XCTAssertTrue(config.supportsBrowserToolsAnswerMetrics)
        var remainingConfig = config
        remainingConfig.clientTools = nil
        remainingConfig.supportsBrowserToolsAnswerMetrics = false
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        XCTAssertEqual(try encoder.encode(remainingConfig), try encoder.encode(baseConfig))
        XCTAssertEqual(pixels.actualFireCalls.map(\.pixel.name), ["aichat_tools_enabled_macos"])
        XCTAssertEqual(pixels.actualFireCalls.map(\.frequency), [.daily])
    }

    @MainActor func testNativeConfigOmitsClientToolsInFireAndOutsideChat() async throws {
        let service = makeBrowserToolsService()
        let pixels = PixelKitMock()
        userScript = AIChatUserScript(handler: mockHandler, urlSettings: AIChatMockDebugSettings(), browserTools: service, pixelFiring: pixels)
        var baseConfig = AIChatNativeConfigValues.defaultValues
        baseConfig.clientTools = try ClientToolsConfiguration(capabilities: [.listOpenTabs])
        mockHandler.configResponse = baseConfig
        let webView = ClientToolsDocumentWebView()
        webView.documentURL = URL(string: "https://duck.ai/chat")
        mockHandler.isFireWindowProvider = { true }

        let fireConfig = try await nativeConfig(from: webView)
        XCTAssertNil(fireConfig.clientTools)
        XCTAssertFalse(fireConfig.supportsBrowserToolsAnswerMetrics)

        mockHandler.isFireWindowProvider = { false }
        webView.documentURL = URL(string: "https://example.com")
        let unrelatedPageConfig = try await nativeConfig(from: webView)
        XCTAssertNil(unrelatedPageConfig.clientTools)
        XCTAssertFalse(unrelatedPageConfig.supportsBrowserToolsAnswerMetrics)

        webView.documentURL = nil
        let missingURLConfig = try await nativeConfig(from: webView)
        XCTAssertNil(missingURLConfig.clientTools)
        XCTAssertTrue(pixels.actualFireCalls.isEmpty)
    }

    @MainActor func testLocalModelIsOfferedOnlyToPagesThatGetItsPushes() async throws {
        var baseConfig = AIChatNativeConfigValues.defaultValues
        baseConfig.localModel = AIChatLocalModelConfig(state: .ready, tasks: [.summarize],
                                                       model: AIChatLocalModelInfo(id: "m", name: "M"))
        mockHandler.configResponse = baseConfig
        let webView = ClientToolsDocumentWebView()

        webView.documentURL = URL(string: "https://duck.ai/chat")
        let duckAIConfig = try await nativeConfig(from: webView)
        XCTAssertEqual(duckAIConfig.localModel?.state, .ready)

        webView.documentURL = URL(string: "https://duckduckgo.com/?q=hi&ia=chat")
        let serpChatConfig = try await nativeConfig(from: webView)
        XCTAssertNil(serpChatConfig.localModel)
    }

    @MainActor func testLocalRunIsRefusedOnPagesThatDontGetItsPushes() async throws {
        let service = RecordingLocalModelService()
        userScript = AIChatUserScript(handler: mockHandler, urlSettings: AIChatMockDebugSettings(), browserTools: nil, localModelService: service)
        let handler = try XCTUnwrap(userScript.handler(forMethodNamed: AIChatUserScriptMessages.startAIChatLocalRun.rawValue))
        let params: [String: Any] = ["requestId": "r1", "task": "summarize", "instruction": "Summarize", "content": "Page text"]
        let webView = ClientToolsDocumentWebView()

        webView.documentURL = URL(string: "https://duckduckgo.com/?q=hi&ia=chat")
        do {
            _ = try await handler(params, WKScriptMessage.mock(webView: webView))
            XCTFail("The run should be refused")
        } catch {
            XCTAssertEqual(error as? AIChatLocalModelRequestError, .unavailable)
        }
        XCTAssertEqual(service.startedRequestIds, [])

        webView.documentURL = URL(string: "https://duck.ai/chat")
        _ = try await handler(params, WKScriptMessage.mock(webView: webView))
        XCTAssertEqual(service.startedRequestIds, ["r1"])
    }

    /// Content-blocking updates replace the script while the page stays open.
    @MainActor func testReplacingTheScriptKeepsThePagesRunGoing() async throws {
        let service = RecordingLocalModelService()
        let webView = ClientToolsDocumentWebView()
        webView.documentURL = URL(string: "https://duck.ai/chat")
        var script: AIChatUserScript? = AIChatUserScript(handler: mockHandler, urlSettings: AIChatMockDebugSettings(), browserTools: nil, localModelService: service)
        script?.webView = webView
        let handler = try XCTUnwrap(script?.handler(forMethodNamed: AIChatUserScriptMessages.startAIChatLocalRun.rawValue))
        let params: [String: Any] = ["requestId": "r1", "task": "summarize", "instruction": "Summarize", "content": "Page text"]
        _ = try await handler(params, WKScriptMessage.mock(webView: webView))

        script = nil
        try await Task.sleep(nanoseconds: 50_000_000)

        XCTAssertEqual(service.cancelledOwnerIDs, [])
    }

    @MainActor func testClosingThePageEndsItsRuns() async throws {
        let service = RecordingLocalModelService()
        let webView = ClientToolsDocumentWebView()
        webView.documentURL = URL(string: "https://duck.ai/chat")
        var script: AIChatUserScript? = AIChatUserScript(handler: mockHandler, urlSettings: AIChatMockDebugSettings(), browserTools: nil, localModelService: service)
        script?.webView = webView
        let handler = try XCTUnwrap(script?.handler(forMethodNamed: AIChatUserScriptMessages.startAIChatLocalRun.rawValue))
        let params: [String: Any] = ["requestId": "r1", "task": "summarize", "instruction": "Summarize", "content": "Page text"]
        _ = try await handler(params, WKScriptMessage.mock(webView: webView))

        // The web view goes first when its tab closes.
        script?.webView = nil
        script = nil
        for _ in 0..<50 where service.cancelledOwnerIDs.isEmpty {
            try await Task.sleep(nanoseconds: 10_000_000)
        }

        XCTAssertEqual(service.cancelledOwnerIDs, [ObjectIdentifier(webView)])
    }

    /// The run may have been started by the script this one replaced.
    @MainActor func testClosingThePageEndsItsRunsThroughTheScriptThatServesItNow() async throws {
        let service = RecordingLocalModelService()
        let webView = ClientToolsDocumentWebView()
        var script: AIChatUserScript? = AIChatUserScript(handler: mockHandler, urlSettings: AIChatMockDebugSettings(), browserTools: nil, localModelService: service)
        script?.webView = webView

        script?.webView = nil
        script = nil
        for _ in 0..<50 where service.cancelledOwnerIDs.isEmpty {
            try await Task.sleep(nanoseconds: 10_000_000)
        }

        XCTAssertEqual(service.cancelledOwnerIDs, [ObjectIdentifier(webView)])
    }

    @MainActor func testLocalModelAccessIsAskedOnlyOnPagesThatGetItsPushes() async throws {
        let prompt = StubLocalModelAccessPrompt(answer: .allowed)
        userScript = AIChatUserScript(handler: mockHandler, urlSettings: AIChatMockDebugSettings(), browserTools: nil,
                                      localModelService: RecordingLocalModelService(), localModelAccessPrompt: prompt)
        let handler = try XCTUnwrap(userScript.handler(forMethodNamed: AIChatUserScriptMessages.requestAIChatLocalModelAccess.rawValue))
        let webView = ClientToolsDocumentWebView()

        webView.documentURL = URL(string: "https://duckduckgo.com/?q=hi&ia=chat")
        do {
            _ = try await handler([String: String](), WKScriptMessage.mock(webView: webView))
            XCTFail("The request should be refused")
        } catch {
            XCTAssertEqual(error as? AIChatLocalModelRequestError, .unavailable)
        }
        XCTAssertEqual(prompt.askedRequests, [])

        webView.documentURL = URL(string: "https://duck.ai/chat")
        let reply = try await handler([String: String](), WKScriptMessage.mock(webView: webView)) as? AIChatLocalModelAccessReply
        XCTAssertEqual(reply, AIChatLocalModelAccessReply(result: .allowed))
        XCTAssertEqual(prompt.askedRequests, [.connect(AIChatLocalModelInfo(id: "m", name: "M"))])
    }

    @MainActor func testNativeConfigIncludesClientToolsForCustomChatHost() async throws {
        let service = makeBrowserToolsService()
        let settings = AIChatMockDebugSettings()
        settings.customURL = "https://chat.example.com"
        userScript = AIChatUserScript(handler: mockHandler, urlSettings: settings, browserTools: service)
        mockHandler.configResponse = AIChatNativeConfigValues.defaultValues
        let webView = ClientToolsDocumentWebView()
        webView.documentURL = URL(string: "https://chat.example.com/conversation")

        let config = try await nativeConfig(from: webView)

        XCTAssertEqual(config.clientTools?.capabilities, [.listOpenTabs])
    }

    @MainActor func testNativeConfigReflectsParentAndIndividualFlagChanges() async throws {
        let flags = browserToolsFlags()
        let service = makeBrowserToolsService(featureFlagger: flags)
        userScript = AIChatUserScript(handler: mockHandler, urlSettings: AIChatMockDebugSettings(), browserTools: service)
        mockHandler.configResponse = AIChatNativeConfigValues.defaultValues
        let webView = ClientToolsDocumentWebView()
        webView.documentURL = URL(string: "https://duck.ai/chat")

        let enabledConfig = try await nativeConfig(from: webView)
        XCTAssertEqual(enabledConfig.clientTools?.capabilities, [.listOpenTabs])

        flags.featuresStub[FeatureFlag.aiChatBrowserTools.rawValue] = false
        let parentDisabledConfig = try await nativeConfig(from: webView)
        XCTAssertNil(parentDisabledConfig.clientTools)

        flags.featuresStub[FeatureFlag.aiChatBrowserTools.rawValue] = true
        flags.featuresStub[FeatureFlag.aiChatBrowserToolListOpenTabs.rawValue] = false
        let toolDisabledConfig = try await nativeConfig(from: webView)
        XCTAssertNil(toolDisabledConfig.clientTools)

        flags.featuresStub[FeatureFlag.aiChatBrowserToolListOpenTabs.rawValue] = true
        let reenabledConfig = try await nativeConfig(from: webView)
        XCTAssertEqual(reenabledConfig.clientTools?.capabilities, [.listOpenTabs])
    }

    @MainActor func testFeatureFlagChangesPushUpdatedClientToolsConfiguration() async {
        let flags = browserToolsFlags()
        let service = makeBrowserToolsService(featureFlagger: flags)
        let pusher = ClientToolsChangePusherSpy()
        service.register(pusher)

        flags.triggerUpdate()
        await settleFeatureFlagUpdate()
        XCTAssertTrue(pusher.configurations.isEmpty)

        flags.featuresStub[FeatureFlag.aiChatBrowserTools.rawValue] = false
        flags.triggerUpdate()
        await settleFeatureFlagUpdate()
        XCTAssertEqual(pusher.configurations.count, 1)
        XCTAssertNil(pusher.configurations[0])

        flags.featuresStub[FeatureFlag.aiChatBrowserTools.rawValue] = true
        flags.featuresStub[FeatureFlag.aiChatBrowserToolListOpenTabs.rawValue] = true
        flags.triggerUpdate()
        await settleFeatureFlagUpdate()
        XCTAssertEqual(pusher.configurations.count, 2)
        XCTAssertEqual(pusher.configurations[1]?.capabilities, [.listOpenTabs])

        flags.featuresStub[FeatureFlag.aiChatBrowserToolListOpenTabs.rawValue] = false
        flags.triggerUpdate()
        await settleFeatureFlagUpdate()
        XCTAssertEqual(pusher.configurations.count, 3)
        XCTAssertNil(pusher.configurations[2])
    }

    func testClientToolsChangedDataEncodesDisabledConfigurationAsNull() throws {
        let data = try JSONEncoder().encode(ClientToolsChangedData(clientTools: nil))
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])

        XCTAssertTrue(object["clientTools"] is NSNull)
    }

    @MainActor func testClientToolsChangedUsesTheClientToolsPagePolicyAndExcludesFire() async throws {
        let settings = AIChatMockDebugSettings()
        settings.customURL = "https://chat.example.com"
        userScript = AIChatUserScript(handler: mockHandler, urlSettings: settings, browserTools: nil)
        let broker = UserScriptMessageBroker(context: "client-tools-tests", requiresRunInPageContentWorld: true)
        userScript.broker = broker
        let webView = ClientToolsDocumentWebView()
        userScript.webView = webView
        let cases: [(url: String?, isFire: Bool, shouldPush: Bool)] = [
            ("https://duck.ai/chat", false, true),
            ("https://duckduckgo.com/?ia=chat", false, true),
            ("https://chat.example.com/conversation", false, true),
            ("https://duckduckgo.com/?q=search", false, false),
            ("https://example.com", false, false),
            (nil, false, false),
            ("https://duck.ai/chat", true, false),
            ("https://duckduckgo.com/?ia=chat", true, false),
            ("https://chat.example.com/conversation", true, false)
        ]
        let configurations: [ClientToolsConfiguration?] = [try ClientToolsConfiguration(capabilities: [.listOpenTabs]), nil]

        for testCase in cases {
            webView.documentURL = testCase.url.flatMap(URL.init(string:))
            mockHandler.isFireWindowProvider = { testCase.isFire }
            for configuration in configurations {
                webView.evaluatedScripts.removeAll()
                withExtendedLifetime(broker) {
                    userScript.pushClientToolsChanged(ClientToolsChangedData(clientTools: configuration))
                }
                await withCheckedContinuation { continuation in
                    DispatchQueue.main.async { continuation.resume() }
                }

                XCTAssertEqual(webView.evaluatedScripts.count, testCase.shouldPush ? 1 : 0,
                               "URL: \(testCase.url ?? "nil"), Fire: \(testCase.isFire)")
                if testCase.shouldPush {
                    let script = try XCTUnwrap(webView.evaluatedScripts.first)
                    XCTAssertTrue(script.contains("clientToolsChanged"))
                }
            }
        }
    }

    @MainActor func testNativeConfigDispatcherPreservesNonConfigResponse() async throws {
        mockHandler.configResponse = ["message": "unchanged"]
        let handler = try XCTUnwrap(userScript.handler(forMethodNamed: AIChatUserScriptMessages.getAIChatNativeConfigValues.rawValue))

        let result = try await handler(["request": "config"], WKScriptMessage.mock())

        XCTAssertEqual(result as? [String: String], ["message": "unchanged"])
    }

    @MainActor func testCancellationInvokesAllRegisteredSourcesOnceAndAllowsNextCycle() {
        let firstSource = ClientToolCancellationSpy()
        let secondSource = ClientToolCancellationSpy()
        userScript.registerClientToolPermissionCancellation(firstSource)
        userScript.registerClientToolPermissionCancellation(secondSource)
        userScript.registerClientToolPermissionCancellation(firstSource)

        userScript.cancelClientToolPermissionRequests()
        XCTAssertEqual(firstSource.cancellationCount, 1)
        XCTAssertEqual(secondSource.cancellationCount, 1)

        userScript.cancelClientToolPermissionRequests()
        XCTAssertEqual(firstSource.cancellationCount, 1)
        XCTAssertEqual(secondSource.cancellationCount, 1)

        userScript.registerClientToolPermissionCancellation(firstSource)
        userScript.cancelClientToolPermissionRequests()
        XCTAssertEqual(firstSource.cancellationCount, 2)
        XCTAssertEqual(secondSource.cancellationCount, 1)
    }

    @MainActor func testRegisteredCancellationSourceIsNotRetained() throws {
        var source: ClientToolCancellationSpy? = ClientToolCancellationSpy()
        weak var weakSource = source
        userScript.registerClientToolPermissionCancellation(try XCTUnwrap(source))

        source = nil

        XCTAssertNil(weakSource)
        userScript.cancelClientToolPermissionRequests()
    }

    @MainActor func testCancellationRevokesScriptAuthorizationAndCancelsAdditionalSource() async throws {
        let service = makeBrowserToolsService()
        userScript = AIChatUserScript(handler: mockHandler, urlSettings: AIChatMockDebugSettings(), browserTools: service)
        let tool = try XCTUnwrap(service.catalog.tool(named: "listOpenTabs"))
        service.permissions.setState(.allow, forToolNamed: tool.name)
        let control = await service.clientToolPermissions.authorize(callID: "control", tool: tool, prompter: userScript)
        guard case .granted(_, let confirmControl) = control else {
            return XCTFail("Stored permission should authorize script source")
        }
        let controlResult = await confirmControl { .success(.null) }
        XCTAssertNotNil(controlResult)
        let authorization = await service.clientToolPermissions.authorize(callID: "cancelled", tool: tool, prompter: userScript)
        guard case .granted(_, let confirmExecution) = authorization else {
            return XCTFail("Stored permission should authorize script source")
        }
        let additionalSource = ClientToolCancellationSpy()
        userScript.registerClientToolPermissionCancellation(additionalSource)

        userScript.cancelClientToolPermissionRequests()

        let cancelledResult = await confirmExecution {
            XCTFail("Cancelled authorization must not start execution")
            return .success(.null)
        }
        XCTAssertNil(cancelledResult)
        XCTAssertEqual(additionalSource.cancellationCount, 1)
        XCTAssertEqual(service.permissions.state(forToolNamed: tool.name), .allow)
    }

    @MainActor func testClientToolsDocumentReadinessRequiresCurrentLoadedAllowedDocument() {
        let settings = AIChatMockDebugSettings()
        settings.customURL = "https://chat.example.com"
        userScript = AIChatUserScript(handler: mockHandler, urlSettings: settings, browserTools: nil)
        let webView = ClientToolsDocumentWebView()
        webView.documentURL = URL(string: "https://duck.ai/chat")
        userScript.webView = webView
        XCTAssertTrue(userScript.isClientToolsDocumentReady(webView))

        webView.documentIsLoading = true
        XCTAssertFalse(userScript.isClientToolsDocumentReady(webView))
        webView.documentIsLoading = false
        webView.documentURL = nil
        XCTAssertFalse(userScript.isClientToolsDocumentReady(webView))
        webView.documentURL = URL(string: "https://example.com")
        XCTAssertFalse(userScript.isClientToolsDocumentReady(webView))
        webView.documentURL = URL(string: "https://chat.example.com/conversation")
        XCTAssertTrue(userScript.isClientToolsDocumentReady(webView))

        let otherWebView = ClientToolsDocumentWebView()
        otherWebView.documentURL = webView.documentURL
        XCTAssertFalse(userScript.isClientToolsDocumentReady(otherWebView))
        userScript.webView = nil
        XCTAssertFalse(userScript.isClientToolsDocumentReady(webView))
    }

    @MainActor private func nativeConfig(from webView: WKWebView) async throws -> AIChatNativeConfigValues {
        let handler = try XCTUnwrap(userScript.handler(forMethodNamed: AIChatUserScriptMessages.getAIChatNativeConfigValues.rawValue))
        let response = try await handler([""], WKScriptMessage.mock(webView: webView))
        return try XCTUnwrap(response as? AIChatNativeConfigValues)
    }

    @MainActor private func browserToolsFlags() -> MockFeatureFlagger {
        MockFeatureFlagger(featuresStub: [
            FeatureFlag.aiChatBrowserTools.rawValue: true,
            FeatureFlag.websitePermissionsPrompts.rawValue: true,
            FeatureFlag.aiChatBrowserToolListOpenTabs.rawValue: true,
            FeatureFlag.aiChatBrowserToolSearchHistory.rawValue: false,
            FeatureFlag.aiChatBrowserToolSwitchToTab.rawValue: false,
            FeatureFlag.aiChatBrowserToolReadTabContent.rawValue: false,
            FeatureFlag.aiChatBrowserToolFindInPage.rawValue: false,
            FeatureFlag.aiChatBrowserToolHighlightInPage.rawValue: false,
            FeatureFlag.aiChatBrowserToolPinTab.rawValue: false,
            FeatureFlag.aiChatBrowserToolOpenTab.rawValue: false,
            FeatureFlag.aiChatBrowserToolCloseTabs.rawValue: false,
            FeatureFlag.aiChatBrowserToolBookmarkTab.rawValue: false,
            FeatureFlag.aiChatBrowserToolSearchDownloads.rawValue: false,
            FeatureFlag.aiChatBrowserToolSearchBookmarks.rawValue: false
        ])
    }

    @MainActor func testWhenThePermissionPromptsFlagIsOffThenToolsThatAskAreNotAdvertised() {
        let flags = browserToolsFlags()
        flags.featuresStub[FeatureFlag.websitePermissionsPrompts.rawValue] = false

        let service = makeBrowserToolsService(featureFlagger: flags)

        XCTAssertNil(service.clientToolsConfiguration)
    }

    @MainActor private func makeBrowserToolsService(featureFlagger: MockFeatureFlagger? = nil,
                                                    skillStore: (any AIChatSkillProviding)? = nil) -> AIChatBrowserToolsService {
        AIChatBrowserToolsService(featureFlagger: featureFlagger ?? browserToolsFlags(),
                                 windowControllersManager: WindowControllersManagerMock(),
                                 historyCoordinator: HistoryCoordinatingMock(),
                                 bookmarkManager: MockBookmarkManager(),
                                 permissionManager: PermissionManagerMock(),
                                 skillStore: skillStore)
    }

    // MARK: - Skills

    @MainActor func testSkillsAreOfferedOnlyToADuckAIChatOutsideFireWithTheFlagOn() async throws {
        let cases: [(flag: Bool, isFire: Bool, url: String, offered: Bool)] = [
            (false, false, "https://duck.ai/chat", false),
            (true, true, "https://duck.ai/chat", false),
            (true, false, "https://example.com", false),
            (true, false, "https://duck.ai/chat", true)
        ]
        for testCase in cases {
            let flags = browserToolsFlags()
            flags.featuresStub[FeatureFlag.aiChatSidebarSkills.rawValue] = testCase.flag
            let service = makeBrowserToolsService(featureFlagger: flags, skillStore: SkillStoreFake(skills: [Self.userSkill]))
            userScript = AIChatUserScript(handler: mockHandler, urlSettings: AIChatMockDebugSettings(), browserTools: service, pixelFiring: nil)
            mockHandler.configResponse = AIChatNativeConfigValues.defaultValues
            mockHandler.isFireWindowProvider = { testCase.isFire }
            let webView = ClientToolsDocumentWebView()
            webView.documentURL = URL(string: testCase.url)
            let label = "flag: \(testCase.flag), Fire: \(testCase.isFire), \(testCase.url)"

            let config = try await nativeConfig(from: webView)
            let skills = try await skillsList(from: webView)
            let userSkills = try await userSkillsList(from: webView)

            XCTAssertEqual(config.supportsSkills, testCase.offered ? true : nil, label)
            XCTAssertEqual(skills.skills.map(\.name), testCase.offered ? ["page-poem"] : [], label)
            XCTAssertEqual(userSkills.skills.map(\.name), testCase.offered ? ["page-poem"] : [], label)
            XCTAssertEqual(config.clientTools?.capabilities.contains(.loadUserSkill) == true, testCase.offered, label)
        }
    }

    @MainActor func testWhenBrowserToolsAreOffThenOnlyLoadUserSkillIsOfferedAndNoBrowserToolsPixelFires() async throws {
        let flags = browserToolsFlags()
        flags.featuresStub[FeatureFlag.aiChatBrowserTools.rawValue] = false
        flags.featuresStub[FeatureFlag.aiChatBrowserToolRequestAccess.rawValue] = true
        flags.featuresStub[FeatureFlag.aiChatSidebarSkills.rawValue] = true
        let pixels = PixelKitMock()
        let service = makeBrowserToolsService(featureFlagger: flags, skillStore: SkillStoreFake(skills: []))
        userScript = AIChatUserScript(handler: mockHandler, urlSettings: AIChatMockDebugSettings(), browserTools: service, pixelFiring: pixels)
        mockHandler.configResponse = AIChatNativeConfigValues.defaultValues
        let webView = ClientToolsDocumentWebView()
        webView.documentURL = URL(string: "https://duck.ai/chat")

        let config = try await nativeConfig(from: webView)

        XCTAssertEqual(config.clientTools?.capabilities, [.loadUserSkill])
        XCTAssertFalse(config.supportsBrowserToolsAnswerMetrics)
        XCTAssertTrue(pixels.actualFireCalls.isEmpty)
    }

    @MainActor func testSkillsListChangedIsPushedWhenTheSkillsChangeOrTheFlagFlips() async {
        let flags = browserToolsFlags()
        flags.featuresStub[FeatureFlag.aiChatSidebarSkills.rawValue] = true
        let store = SkillStoreFake(skills: [])
        let service = makeBrowserToolsService(featureFlagger: flags, skillStore: store)
        let pusher = ClientToolsChangePusherSpy()
        service.register(pusher)

        store.skills = [Self.userSkill]
        XCTAssertEqual(pusher.skillsListChanges, 1)

        flags.triggerUpdate()
        await settleFeatureFlagUpdate()
        XCTAssertEqual(pusher.skillsListChanges, 1, "An unrelated flag update changes nothing")

        flags.featuresStub[FeatureFlag.aiChatSidebarSkills.rawValue] = false
        flags.triggerUpdate()
        await settleFeatureFlagUpdate()
        XCTAssertEqual(pusher.skillsListChanges, 2)
        XCTAssertEqual(pusher.configurations.last??.capabilities, [.listOpenTabs], "loadUserSkill leaves clientTools")

        store.skills = []
        XCTAssertEqual(pusher.skillsListChanges, 2, "No pushes while the flag is off")

        flags.featuresStub[FeatureFlag.aiChatSidebarSkills.rawValue] = true
        flags.triggerUpdate()
        await settleFeatureFlagUpdate()
        XCTAssertEqual(pusher.skillsListChanges, 3)
        XCTAssertEqual(pusher.configurations.last??.capabilities, [.listOpenTabs, .loadUserSkill])
    }

    @MainActor func testSkillsListChangedReachesOnlyADuckAIChatOutsideFire() async throws {
        userScript = AIChatUserScript(handler: mockHandler, urlSettings: AIChatMockDebugSettings(), browserTools: nil)
        let broker = UserScriptMessageBroker(context: "skills-tests", requiresRunInPageContentWorld: true)
        userScript.broker = broker
        let webView = ClientToolsDocumentWebView()
        userScript.webView = webView
        let cases: [(url: String, isFire: Bool, shouldPush: Bool)] = [
            ("https://duck.ai/chat", false, true),
            ("https://duck.ai/chat", true, false),
            ("https://example.com", false, false)
        ]

        for testCase in cases {
            webView.documentURL = URL(string: testCase.url)
            mockHandler.isFireWindowProvider = { testCase.isFire }
            webView.evaluatedScripts.removeAll()
            withExtendedLifetime(broker) {
                userScript.pushSkillsListChanged()
            }
            await withCheckedContinuation { continuation in
                DispatchQueue.main.async { continuation.resume() }
            }

            XCTAssertEqual(webView.evaluatedScripts.count, testCase.shouldPush ? 1 : 0, "\(testCase.url), Fire: \(testCase.isFire)")
            if testCase.shouldPush {
                XCTAssertTrue(try XCTUnwrap(webView.evaluatedScripts.first).contains("notifications/skills/list_changed"))
            }
        }
    }

    func testSuggestionIDsWeOrDuckAIShipArePassedThrough() {
        XCTAssertEqual(AIChatPixel.suggestionPixelID("ask-about-page"), "ask-about-page")
        XCTAssertEqual(AIChatPixel.suggestionPixelID("summarize-page"), "summarize-page")
        XCTAssertEqual(AIChatPixel.suggestionPixelID("Explain-Simply"), "explain-simply")
        XCTAssertEqual(AIChatPixel.suggestionPixelID("who-is-this"), "who-is-this")
    }

    func testEveryBundledSkillNameIsPassedThrough() {
        XCTAssertFalse(AIChatBundledSkills.all.isEmpty)
        for skill in AIChatBundledSkills.all {
            XCTAssertEqual(AIChatPixel.suggestionPixelID(skill.name), skill.name.lowercased())
        }
    }

    /// A deleted or renamed user skill is no longer in any store, so only failing closed keeps its name out of the pixel.
    func testAnyOtherSuggestionIDIsReportedAsCustomAndAMissingOneStaysEmpty() {
        XCTAssertEqual(AIChatPixel.suggestionPixelID("my-secret-project"), "custom")
        XCTAssertEqual(AIChatPixel.suggestionPixelID("My-Secret-Project"), "custom")
        XCTAssertEqual(AIChatPixel.suggestionPixelID(""), "")
    }

    private static let userSkill = AIChatSkill(name: "page-poem", label: "Poem", description: "Writes a poem", order: 1, scope: .page,
                                               prompt: "Write a poem about the page.", origin: .user)

    @MainActor private func skillsList(from webView: WKWebView) async throws -> AIChatSkillsListResponse {
        let handler = try XCTUnwrap(userScript.handler(forMethodNamed: AIChatUserScriptMessages.skillsList.rawValue))
        let response = try await handler([:], WKScriptMessage.mock(webView: webView))
        return try XCTUnwrap(response as? AIChatSkillsListResponse)
    }

    @MainActor private func userSkillsList(from webView: WKWebView) async throws -> AIChatUserSkillsListResponse {
        let handler = try XCTUnwrap(userScript.handler(forMethodNamed: AIChatUserScriptMessages.userSkillsList.rawValue))
        let response = try await handler([:], WKScriptMessage.mock(webView: webView))
        return try XCTUnwrap(response as? AIChatUserSkillsListResponse)
    }

    @MainActor private func settleFeatureFlagUpdate() async {
        for _ in 0..<20 {
            await Task.yield()
        }
    }

    @MainActor func testCloseAIChat() async throws {
        let handler = try XCTUnwrap(userScript.handler(forMethodNamed: AIChatUserScriptMessages.closeAIChat.rawValue))
        let result = try await handler([""], WKScriptMessage.mock())

        XCTAssertTrue(mockHandler.didCloseChat, "closeAIChat should be called")
        XCTAssertNil(result, "Expected result to be nil")
    }

    @MainActor func testGetAIChatNativePrompt() async throws {
        let handler = try XCTUnwrap(userScript.handler(forMethodNamed: AIChatUserScriptMessages.getAIChatNativePrompt.rawValue))
        let result = try await handler([""], WKScriptMessage.mock())

        XCTAssertTrue(mockHandler.didGetPrompt, "getAIChatNativePrompt should be called")
        XCTAssertNil(result, "Expected result to be nil")
    }

    @MainActor func testOpenAIChat() async throws {
        let handler = try XCTUnwrap(userScript.handler(forMethodNamed: AIChatUserScriptMessages.openAIChat.rawValue))
        let result = try await handler([""], WKScriptMessage.mock())

        XCTAssertTrue(mockHandler.didOpenChat, "openAIChat should be called")
        XCTAssertNil(result, "Expected result to be nil")
    }

    @MainActor func testGetAIChatNativeHandoffData() async throws {
        let handler = try XCTUnwrap(userScript.handler(forMethodNamed: AIChatUserScriptMessages.getAIChatNativeHandoffData.rawValue))
        let result = try await handler([""], WKScriptMessage.mock())

        XCTAssertTrue(mockHandler.didGetHandoffData, "getAIChatNativeHandoffData should be called")
        XCTAssertNil(result, "Expected result to be nil")
    }

    @MainActor func testGetAIChatPageContext() async throws {
        let handler = try XCTUnwrap(userScript.handler(forMethodNamed: AIChatUserScriptMessages.getAIChatPageContext.rawValue))
        let result = try await handler([""], WKScriptMessage.mock())

        XCTAssertTrue(mockHandler.didGetAIChatPageContext, "getAIChatPageContext should be called")
        XCTAssertNil(result, "Expected result to be nil")
    }

    @MainActor func testAskAboutPage() async throws {
        let handler = try XCTUnwrap(userScript.handler(forMethodNamed: AIChatUserScriptMessages.askAboutPage.rawValue))
        let result = try await handler(["url": "https://example.com/"], WKScriptMessage.mock())

        XCTAssertTrue(mockHandler.didAskAboutPage, "askAboutPage should be called")
        XCTAssertNil(result, "Expected result to be nil")
    }

    @MainActor func testStoreMigrationData() async throws {
        let handler = try XCTUnwrap(userScript.handler(forMethodNamed: AIChatUserScriptMessages.storeMigrationData.rawValue))
        let result = try await handler([""], WKScriptMessage.mock())

        XCTAssertTrue(mockHandler.didStoreMigrationData, "storeMigrationData should be called")
        XCTAssertNil(result, "Expected result to be nil")
    }

    @MainActor func testGetMigrationDataByIndex() async throws {
        let handler = try XCTUnwrap(userScript.handler(forMethodNamed: AIChatUserScriptMessages.getMigrationDataByIndex.rawValue))
        let result = try await handler([""], WKScriptMessage.mock())

        XCTAssertTrue(mockHandler.didGetMigrationDataByIndex, "getMigrationDataByIndex should be called")
        XCTAssertNil(result, "Expected result to be nil")
    }

    @MainActor func testGetMigrationInfo() async throws {
        let handler = try XCTUnwrap(userScript.handler(forMethodNamed: AIChatUserScriptMessages.getMigrationInfo.rawValue))
        let result = try await handler([""], WKScriptMessage.mock())

        XCTAssertTrue(mockHandler.didGetMigrationInfo, "getMigrationInfo should be called")
        XCTAssertNil(result, "Expected result to be nil")
    }

    @MainActor func testClearMigrationData() async throws {
        let handler = try XCTUnwrap(userScript.handler(forMethodNamed: AIChatUserScriptMessages.clearMigrationData.rawValue))
        let result = try await handler([""], WKScriptMessage.mock())

        XCTAssertTrue(mockHandler.didClearMigrationData, "clearMigrationData should be called")
        XCTAssertNil(result, "Expected result to be nil")
    }

    @MainActor func testGetAIChatOpenTabs() async throws {
        let handler = try XCTUnwrap(userScript.handler(forMethodNamed: AIChatUserScriptMessages.getAIChatOpenTabs.rawValue))
        _ = try await handler([""], WKScriptMessage.mock())

        XCTAssertTrue(mockHandler.didGetAIChatOpenTabs, "getAIChatOpenTabs should be called")
    }

    @MainActor func testGetAIChatTabContent() async throws {
        let handler = try XCTUnwrap(userScript.handler(forMethodNamed: AIChatUserScriptMessages.getAIChatTabContent.rawValue))
        _ = try await handler([""], WKScriptMessage.mock())

        XCTAssertTrue(mockHandler.didGetAIChatTabContent, "getAIChatTabContent should be called")
    }

    // MARK: - Browser tools

    @MainActor func testWhenLegacyBrowserToolMethodIsRequestedThenNoHandlerIsReturned() {
        let methods = ["initialize", "notifications/initialized", "tools/list", "tools/call", "elicitation/response"]

        for method in methods {
            XCTAssertNil(userScript.handler(forMethodNamed: method), method)
        }
    }

    /// Client tools are only for a Duck.ai chat; a call from any other page gets no permission prompter.
    @MainActor func testWhenExecuteClientToolComesFromAPageOutsideDuckAIThenThereIsNoPermissionPrompter() async throws {
        let handler = try XCTUnwrap(userScript.handler(forMethodNamed: AIChatUserScriptMessages.executeClientTool.rawValue))
        _ = try await handler([""], WKScriptMessage.mock())

        XCTAssertTrue(mockHandler.didCallExecuteClientTool)
        XCTAssertNil(mockHandler.receivedClientToolPermissionPrompter)
    }

    /// The browser asks natively, so a page, or a script injected into it, cannot answer a prompt.
    @MainActor func testWhenThePageSendsAPermissionAnswerThenNoHandlerIsReturned() {
        XCTAssertNil(userScript.handler(forMethodNamed: "respondToClientToolPermission"))
    }

    // MARK: - Open Settings handshake

    @MainActor func testRequestOpenSettingsActionArmsHandshake() {
        XCTAssertFalse(userScript.pendingOpenSettingsAction, "Handshake should not be armed by default")

        userScript.requestOpenSettingsAction()

        XCTAssertTrue(userScript.pendingOpenSettingsAction, "requestOpenSettingsAction should arm the handshake")
    }

    @MainActor func testOpenSettingsHandshakeStaysPendingAfterFirstMessage() {
        userScript.requestOpenSettingsAction()

        _ = userScript.handler(forMethodNamed: AIChatUserScriptMessages.getAIChatNativeConfigValues.rawValue)

        XCTAssertTrue(userScript.pendingOpenSettingsAction,
                      "Single page message must not fire the push — JS subscriptions are not guaranteed wired yet")
    }

    @MainActor func testOpenSettingsHandshakeFiresAfterSecondMessage() {
        userScript.requestOpenSettingsAction()

        _ = userScript.handler(forMethodNamed: AIChatUserScriptMessages.getAIChatNativeConfigValues.rawValue)
        _ = userScript.handler(forMethodNamed: AIChatUserScriptMessages.getAIChatNativePrompt.rawValue)

        XCTAssertFalse(userScript.pendingOpenSettingsAction,
                       "Second page message must clear the pending flag (push fired)")
    }

    @MainActor func testOpenSettingsHandshakeIgnoresUnknownMethods() {
        userScript.requestOpenSettingsAction()

        // Two unknown method names — resolveHandler returns nil, so neither should count.
        _ = userScript.handler(forMethodNamed: "definitelyNotAKnownMethod")
        _ = userScript.handler(forMethodNamed: "stillNotKnown")

        XCTAssertTrue(userScript.pendingOpenSettingsAction,
                      "Unknown methods must not count toward the readiness handshake")
    }

    @MainActor func testMessagesWithoutRequestDoNotArmHandshake() {
        // Two known messages, but no requestOpenSettingsAction() — the handshake must stay unarmed
        // so the next time it IS armed, it starts fresh from zero.
        _ = userScript.handler(forMethodNamed: AIChatUserScriptMessages.getAIChatNativeConfigValues.rawValue)
        _ = userScript.handler(forMethodNamed: AIChatUserScriptMessages.getAIChatNativePrompt.rawValue)

        XCTAssertFalse(userScript.pendingOpenSettingsAction)

        userScript.requestOpenSettingsAction()
        _ = userScript.handler(forMethodNamed: AIChatUserScriptMessages.getAIChatNativeConfigValues.rawValue)

        XCTAssertTrue(userScript.pendingOpenSettingsAction,
                      "Pre-arm messages must not be counted: one post-arm message should still leave the handshake pending")
    }

    @MainActor func testOpenSettingsHandshakePushesTheRequestedParams() async throws {
        let webView = try await pushOpenSettings(params: .defaultModelPicker)

        let script = try XCTUnwrap(webView.evaluatedScripts.first)
        XCTAssertEqual(webView.evaluatedScripts.count, 1)
        XCTAssertTrue(script.contains(AIChatUserScriptMessages.submitOpenSettingsAction.rawValue))
        XCTAssertTrue(script.contains("\"section\":\"chats\""), script)
        XCTAssertTrue(script.contains("\"action\":\"openDefaultModelPicker\""), script)
    }

    @MainActor func testOpenSettingsHandshakeWithoutParamsPushesNone() async throws {
        let webView = try await pushOpenSettings(params: nil)

        let script = try XCTUnwrap(webView.evaluatedScripts.first)
        XCTAssertTrue(script.contains(AIChatUserScriptMessages.submitOpenSettingsAction.rawValue))
        XCTAssertFalse(script.contains("openDefaultModelPicker"), script)
    }

    /// Arms the handshake and lets the page's two messages through, as a freshly loaded Duck.ai tab would.
    @MainActor private func pushOpenSettings(params: AIChatOpenSettingsParams?) async throws -> ClientToolsDocumentWebView {
        let broker = UserScriptMessageBroker(context: "open-settings-tests", requiresRunInPageContentWorld: true)
        userScript.broker = broker
        let webView = ClientToolsDocumentWebView()
        webView.documentURL = URL(string: "https://duck.ai/chat")
        userScript.webView = webView

        userScript.requestOpenSettingsAction(params: params)
        withExtendedLifetime(broker) {
            _ = userScript.handler(forMethodNamed: AIChatUserScriptMessages.getAIChatNativeConfigValues.rawValue)
            _ = userScript.handler(forMethodNamed: AIChatUserScriptMessages.getAIChatNativePrompt.rawValue)
        }
        await withCheckedContinuation { continuation in
            DispatchQueue.main.async { continuation.resume() }
        }
        return webView
    }

    @MainActor func testWhenTheDuckAIPageIsLoadedThenOpenSettingsIsPushedStraightAway() async {
        let pushes = await pushOpenSettingsIfLoaded(url: URL(string: "https://duck.ai/chat"), isLoading: false)

        XCTAssertEqual(pushes.didPush, true)
        XCTAssertEqual(pushes.scripts.count, 1)
        XCTAssertTrue(pushes.scripts.first?.contains("openDefaultModelPicker") == true)
    }

    @MainActor func testWhenThePageIsLoadingOrNotDuckAIThenOpenSettingsIsNotPushed() async {
        for (url, isLoading) in [(URL(string: "https://duck.ai/chat"), true), (URL(string: "https://example.com"), false), (nil, false)] {
            let pushes = await pushOpenSettingsIfLoaded(url: url, isLoading: isLoading)

            XCTAssertEqual(pushes.didPush, false, "\(String(describing: url)), loading: \(isLoading)")
            XCTAssertTrue(pushes.scripts.isEmpty)
        }
    }

    @MainActor private func pushOpenSettingsIfLoaded(url: URL?, isLoading: Bool) async -> (didPush: Bool, scripts: [String]) {
        let broker = UserScriptMessageBroker(context: "open-settings-tests", requiresRunInPageContentWorld: true)
        userScript.broker = broker
        let webView = ClientToolsDocumentWebView()
        webView.documentURL = url
        webView.documentIsLoading = isLoading
        userScript.webView = webView

        let didPush = withExtendedLifetime(broker) {
            userScript.submitOpenSettingsActionIfPageIsLoaded(params: .defaultModelPicker)
        }
        await withCheckedContinuation { continuation in
            DispatchQueue.main.async { continuation.resume() }
        }
        return (didPush, webView.evaluatedScripts)
    }

    @MainActor func testOpenSettingsHandshakeIsOneShot() {
        userScript.requestOpenSettingsAction()
        _ = userScript.handler(forMethodNamed: AIChatUserScriptMessages.getAIChatNativeConfigValues.rawValue)
        _ = userScript.handler(forMethodNamed: AIChatUserScriptMessages.getAIChatNativePrompt.rawValue)
        XCTAssertFalse(userScript.pendingOpenSettingsAction)

        // Subsequent messages must not re-fire — the next request must be explicitly armed.
        _ = userScript.handler(forMethodNamed: AIChatUserScriptMessages.getAIChatNativeConfigValues.rawValue)
        _ = userScript.handler(forMethodNamed: AIChatUserScriptMessages.getAIChatNativePrompt.rawValue)

        XCTAssertFalse(userScript.pendingOpenSettingsAction,
                       "Handshake must not re-arm itself after firing")
    }

    // MARK: - Sync handlers sender check

    @MainActor func testSyncHandlersRunForDuckAIMainFrame() async throws {
        let message = syncMessage(webViewURL: "https://duck.ai/chat", frameOrigin: "https://duck.ai", isMainFrame: true)

        let encrypt = try XCTUnwrap(userScript.handler(forMethodNamed: AIChatUserScriptMessages.encryptWithSyncMasterKey.rawValue))
        _ = try await encrypt(["data": "x"], message)
        let token = try XCTUnwrap(userScript.handler(forMethodNamed: AIChatUserScriptMessages.getScopedSyncAuthToken.rawValue))
        _ = try await token([:], message)

        XCTAssertTrue(mockHandler.didEncryptWithSyncMasterKey)
        XCTAssertTrue(mockHandler.didGetScopedSyncAuthToken)
    }

    @MainActor func testSyncHandlersRefuseDuckDuckGoChatURL() async throws {
        // duckduckgo.com/?ia=chat redirects to duck.ai, and any duckduckgo.com page can set this URL
        // on itself with history.replaceState, so it must not unlock sync.
        let message = syncMessage(webViewURL: "https://duckduckgo.com/?ia=chat", frameOrigin: "https://duckduckgo.com", isMainFrame: true)

        try await assertSyncHandlersRefuse(message)
    }

    @MainActor func testSyncHandlersRefuseWhenOnlyTheWebViewURLIsDuckAI() async throws {
        // While duck.ai loads, the web view URL can already read duck.ai as the old page sends a message.
        let message = syncMessage(webViewURL: "https://duck.ai/chat", frameOrigin: "https://duckduckgo.com", isMainFrame: true)

        try await assertSyncHandlersRefuse(message)
    }

    @MainActor func testSyncHandlersRefuseNonDuckAIPage() async throws {
        let message = syncMessage(webViewURL: "https://duckduckgo.com/some-other-page", frameOrigin: "https://duckduckgo.com", isMainFrame: true)

        try await assertSyncHandlersRefuse(message)
    }

    @MainActor func testSyncHandlersRefuseSubframe() async throws {
        let message = syncMessage(webViewURL: "https://duck.ai/chat", frameOrigin: "https://duck.ai", isMainFrame: false)

        try await assertSyncHandlersRefuse(message)
    }

    @MainActor func testSyncHandlersRefuseNonHTTPS() async throws {
        let message = syncMessage(webViewURL: "http://duck.ai/chat", frameOrigin: "http://duck.ai", isMainFrame: true)

        try await assertSyncHandlersRefuse(message)
    }

    @MainActor func testSyncHandlersRunForHTTPDebugHostname() async throws {
        var urlSettings = AIChatMockDebugSettings()
        urlSettings.customURL = "http://localhost:3000"
        userScript = AIChatUserScript(handler: mockHandler, urlSettings: urlSettings)
        let message = syncMessage(webViewURL: "http://localhost:3000/chat", frameOrigin: "http://localhost:3000", isMainFrame: true)

        let status = try XCTUnwrap(userScript.handler(forMethodNamed: AIChatUserScriptMessages.getSyncStatus.rawValue))
        _ = try await status([:], message)

        XCTAssertTrue(mockHandler.didGetSyncStatus)
    }

    @MainActor private func syncMessage(webViewURL: String, frameOrigin: String, isMainFrame: Bool) -> WKScriptMessage {
        let webView = WebViewMock(frame: .zero, configuration: WKWebViewConfiguration())
        webView.urlValue = URL(string: webViewURL)
        let securityOrigin = MockWKSecurityOrigin.new(url: URL(string: frameOrigin)!)
        let frameInfo = WKFrameInfo.mock(isMainFrame: isMainFrame, securityOrigin: securityOrigin, webView: webView)
        return WKScriptMessage.mock(webView: webView, frameInfo: frameInfo)
    }

    @MainActor private func assertSyncHandlersRefuse(_ message: WKScriptMessage, file: StaticString = #filePath, line: UInt = #line) async throws {
        let methods: [AIChatUserScriptMessages] = [
            .getSyncStatus, .getScopedSyncAuthToken, .encryptWithSyncMasterKey, .decryptWithSyncMasterKey,
            .sendToSetupSync, .sendToSyncSettings, .setAIChatHistoryEnabled
        ]
        for method in methods {
            let handler = try XCTUnwrap(userScript.handler(forMethodNamed: method.rawValue), file: file, line: line)
            let result = try await handler(["data": "x", "enabled": true], message)
            XCTAssertEqual(result as? AIChatErrorResponse, AIChatErrorResponse(reason: "sync unavailable"), "\(method)", file: file, line: line)
        }
        XCTAssertFalse(mockHandler.didGetSyncStatus, file: file, line: line)
        XCTAssertFalse(mockHandler.didGetScopedSyncAuthToken, file: file, line: line)
        XCTAssertFalse(mockHandler.didEncryptWithSyncMasterKey, file: file, line: line)
        XCTAssertFalse(mockHandler.didDecryptWithSyncMasterKey, file: file, line: line)
        XCTAssertFalse(mockHandler.didSendToSetupSync, file: file, line: line)
        XCTAssertFalse(mockHandler.didSendToSyncSettings, file: file, line: line)
        XCTAssertFalse(mockHandler.didSetAIChatHistoryEnabled, file: file, line: line)
    }
}

// swiftlint:disable inclusive_language
final class MockAIChatUserScriptHandler: AIChatUserScriptHandling {
    var didOpenSettings = false
    var didGetConfigValues = false
    var configResponse: (any Encodable)?
    var didCloseChat = false
    var didGetPrompt = false
    var didOpenChat = false
    var didGetHandoffData = false

    var didRecordChat = false
    var didRestoreChat = false
    var didRemoveChat = false
    var didOpenSummarizationSourceLink = false
    var didOpenTranslationSourceLink = false
    var didOpenAIChatLink = false

    var didSubmitAIChatNativePrompt = false
    var aiChatNativePromptSubject = PassthroughSubject<AIChatNativePrompt, Never>()

    var didGetAIChatPageContext = false
    var didSubmitAIChatPageContext = false
    var didGetAIChatSelectionContext = false
    var didSubmitAIChatSelectionContext = false
    var didTogglePageContextTelemetry = false
    var didReceiveResponse = false
    var pageContextSubject = PassthroughSubject<PageContextResponse, Never>()
    var selectionContextSubject = PassthroughSubject<AIChatSelectionContextData, Never>()
    var pageContextRequestedSubject = PassthroughSubject<Void, Never>()
    var chatRestorationDataSubject = PassthroughSubject<AIChatRestorationData?, Never>()
    var syncStatusSubject = PassthroughSubject<AIChatSyncHandler.SyncStatus, Never>()
    var bonusRecordPayloadSubject = PassthroughSubject<AIChatBonusRecordPayload, Never>()
    private(set) var receivedBonusMessages: [String] = []

    var didReportMetric = false

    // Migration tracking flags
    var didStoreMigrationData = false
    var didGetMigrationDataByIndex = false
    var didGetMigrationInfo = false
    var didClearMigrationData = false

    // Sync tracking flags
    var didGetSyncStatus = false
    var didGetScopedSyncAuthToken = false
    var didEncryptWithSyncMasterKey = false
    var didDecryptWithSyncMasterKey = false
    var didSendToSyncSettings = false
    var didSendToSetupSync = false
    var didSetAIChatHistoryEnabled = false

    var messageHandling: any DuckDuckGo_Privacy_Browser.AIChatMessageHandling
    var isFireWindowProvider: (() -> Bool)?
    var isSidebarProvider: (() -> Bool)?
    var attachmentPrivacyDisclosureProvider: (() -> AttachmentPrivacyDisclosure)?
    var isLinkedPageLoadingProvider: (() -> Bool)?
    var directNavigationFallback: AIChatConversationSource?

    init(messageHandling: any AIChatMessageHandling = MockAIChatMessageHandling()) {
        self.messageHandling = messageHandling
    }

    func openAIChatSettings(params: Any, message: UserScriptMessage) async -> (any Encodable)? {
        didOpenSettings = true
        return nil
    }

    @MainActor
    func attachmentPrivacyShouldDisplay(params: Any, message: UserScriptMessage) async -> (any Encodable)? {
        nil
    }

    var didCaptureScreenshot = false

    @MainActor
    func captureScreenshot(params: Any, message: UserScriptMessage) async -> (any Encodable)? {
        didCaptureScreenshot = true
        return nil
    }

    func getAIChatNativeConfigValues(params: Any, message: UserScriptMessage) -> (any Encodable)? {
        didGetConfigValues = true
        return configResponse
    }

    func closeAIChat(params: Any, message: UserScriptMessage) -> (any Encodable)? {
        didCloseChat = true
        return nil
    }

    func getAIChatNativePrompt(params: Any, message: UserScriptMessage) -> (any Encodable)? {
        didGetPrompt = true
        return nil
    }

    func openAIChat(params: Any, message: any UserScriptMessage) async -> (any Encodable)? {
        didOpenChat = true
        return nil
    }

    func getAIChatNativeHandoffData(params: Any, message: any UserScriptMessage) -> (any Encodable)? {
        didGetHandoffData = true
        return nil
    }

    func recordChat(params: Any, message: any UserScriptMessage) -> (any Encodable)? {
        didRecordChat = true
        return nil
    }

    func restoreChat(params: Any, message: any UserScriptMessage) -> (any Encodable)? {
        didRestoreChat = true
        return nil
    }

    func removeChat(params: Any, message: any UserScriptMessage) -> (any Encodable)? {
        didRemoveChat = true
        return nil
    }

    func submitAIChatNativePrompt(_ prompt: AIChatNativePrompt) {
        didSubmitAIChatNativePrompt = true
    }

    var aiChatNativePromptPublisher: AnyPublisher<AIChatNativePrompt, Never> {
        aiChatNativePromptSubject.eraseToAnyPublisher()
    }

    func openSummarizationSourceLink(params: Any, message: any UserScriptMessage) async -> (any Encodable)? {
        didOpenSummarizationSourceLink = true
        return nil
    }

    func openTranslationSourceLink(params: Any, message: any UserScriptMessage) async -> (any Encodable)? {
        didOpenTranslationSourceLink = true
        return nil
    }

    func openAIChatLink(params: Any, message: any UserScriptMessage) async -> (any Encodable)? {
        didOpenAIChatLink = true
        return nil
    }

    func getAIChatPageContext(params: Any, message: any UserScriptMessage) async -> (any Encodable)? {
        didGetAIChatPageContext = true
        return nil
    }

    func getAIChatSelectionContext(params: Any, message: any UserScriptMessage) -> (any Encodable)? {
        didGetAIChatSelectionContext = true
        return nil
    }

    var pageContextPublisher: AnyPublisher<PageContextResponse, Never> {
        pageContextSubject.eraseToAnyPublisher()
    }

    var selectionContextPublisher: AnyPublisher<AIChatSelectionContextData, Never> {
        selectionContextSubject.eraseToAnyPublisher()
    }

    var pageContextRequestedPublisher: AnyPublisher<Void, Never> {
        pageContextRequestedSubject.eraseToAnyPublisher()
    }

    var pageContextConsumedPublisher: AnyPublisher<Void, Never> {
        PassthroughSubject<Void, Never>().eraseToAnyPublisher()
    }

    var pageContextRemovedPublisher: AnyPublisher<Void, Never> {
        PassthroughSubject<Void, Never>().eraseToAnyPublisher()
    }

    var pageContextAddedPublisher: AnyPublisher<Void, Never> {
        PassthroughSubject<Void, Never>().eraseToAnyPublisher()
    }

    var didGetAIChatOpenTabs = false
    var didGetAIChatTabContent = false

    func getAIChatOpenTabs(params: Any, message: UserScriptMessage) async -> Encodable? {
        didGetAIChatOpenTabs = true
        return nil
    }

    func getAIChatTabContent(params: Any, message: UserScriptMessage) async -> Encodable? {
        didGetAIChatTabContent = true
        return nil
    }

    var receivedClientToolPermissionPrompter: (any ClientToolPermissionPrompting)?
    var didCallExecuteClientTool = false

    func executeClientTool(params: Any, message: UserScriptMessage, permissionPrompter: (any ClientToolPermissionPrompting)?) async -> Encodable? {
        didCallExecuteClientTool = true
        receivedClientToolPermissionPrompter = permissionPrompter
        return nil
    }

    var chatRestorationDataPublisher: AnyPublisher<AIChatRestorationData?, Never> {
        chatRestorationDataSubject.eraseToAnyPublisher()
    }

    var syncStatusPublisher: AnyPublisher<AIChatSyncHandler.SyncStatus, Never> {
        syncStatusSubject.eraseToAnyPublisher()
    }

    func submitAIChatPageContext(_ response: PageContextResponse) {
        didSubmitAIChatPageContext = true
    }

    func resetConversationSourceForNewDocument() {
        directNavigationFallback = nil
    }

    func submitAIChatSelectionContext(_ selection: AIChatSelectionContextData) {
        didSubmitAIChatSelectionContext = true
    }

    func reportMetric(params: Any, message: UserScriptMessage) async -> Encodable? {
        didReportMetric = true
        return nil
    }

    func togglePageContextTelemetry(params: Any, message: any UserScriptMessage) -> (any Encodable)? {
        didTogglePageContextTelemetry = true
        return nil
    }

    func responseReceived(params: Any, message: UserScriptMessage) -> Encodable? {
        didReceiveResponse = true
        return nil
    }

    var responseReceivedPublisher: AnyPublisher<Void, Never> { Empty().eraseToAnyPublisher() }

    // MARK: - Sync stubs

    func getSyncStatus(params: Any, message: UserScriptMessage) -> Encodable? {
        didGetSyncStatus = true
        return nil
    }

    func getScopedSyncAuthToken(params: Any, message: UserScriptMessage) async -> Encodable? {
        didGetScopedSyncAuthToken = true
        return nil
    }

    func encryptWithSyncMasterKey(params: Any, message: UserScriptMessage) -> Encodable? {
        didEncryptWithSyncMasterKey = true
        return nil
    }

    func decryptWithSyncMasterKey(params: Any, message: UserScriptMessage) -> Encodable? {
        didDecryptWithSyncMasterKey = true
        return nil
    }

    func sendToSyncSettings(params: Any, message: UserScriptMessage) -> Encodable? {
        didSendToSyncSettings = true
        return nil
    }

    func sendToSetupSync(params: Any, message: UserScriptMessage) -> Encodable? {
        didSendToSetupSync = true
        return nil
    }

    func setAIChatHistoryEnabled(params: Any, message: any UserScriptMessage) -> (any Encodable)? {
        didSetAIChatHistoryEnabled = true
        return nil
    }

    func voiceSessionStarted(params: Any, message: any UserScriptMessage) async -> (any Encodable)? {
        return nil
    }

    func voiceSessionEnded(params: Any, message: any UserScriptMessage) async -> (any Encodable)? {
        return nil
    }

    func voiceChatStartFailed(params: Any, message: any UserScriptMessage) async -> (any Encodable)? {
        return nil
    }

    func dictationStartFailed(params: Any, message: any UserScriptMessage) async -> (any Encodable)? {
        return nil
    }

    // Migration data mocks
    func storeMigrationData(params: Any, message: UserScriptMessage) -> Encodable? {
        didStoreMigrationData = true
        return nil
    }
    func getMigrationDataByIndex(params: Any, message: UserScriptMessage) -> Encodable? {
        didGetMigrationDataByIndex = true
        return nil
    }
    func getMigrationInfo(params: Any, message: UserScriptMessage) -> Encodable? {
        didGetMigrationInfo = true
        return nil
    }
    func clearMigrationData(params: Any, message: UserScriptMessage) -> Encodable? {
        didClearMigrationData = true
        return nil
    }
    func customizeResponsesModalClosed(params: Any, message: any UserScriptMessage) async -> (any Encodable)? {
        return nil
    }

    func getAIChats(params: Any, message: any UserScriptMessage) async -> (any Encodable)? {
        return nil
    }

    var didAskAboutPage = false
    func askAboutPage(params: Any, message: any UserScriptMessage) async -> (any Encodable)? {
        didAskAboutPage = true
        return nil
    }

    var bonusRecordPayloadPublisher: AnyPublisher<AIChatBonusRecordPayload, Never> {
        bonusRecordPayloadSubject.eraseToAnyPublisher()
    }

    func getAIChatBonusRecord(params: Any, message: UserScriptMessage) -> Encodable? {
        receivedBonusMessages.append("getAIChatBonusRecord")
        return nil
    }

    func getAIChatNewBonusRecord(params: Any, message: UserScriptMessage) -> Encodable? {
        receivedBonusMessages.append("getAIChatNewBonusRecord")
        return nil
    }

    func aiChatBonusRedeemOutcome(params: Any, message: UserScriptMessage) -> Encodable? {
        receivedBonusMessages.append("aiChatBonusRedeemOutcome")
        return nil
    }

    func aiChatBonusDismiss(params: Any, message: UserScriptMessage) -> Encodable? {
        receivedBonusMessages.append("aiChatBonusDismiss")
        return nil
    }

    func aiChatBonusEnd(params: Any, message: UserScriptMessage) -> Encodable? {
        receivedBonusMessages.append("aiChatBonusEnd")
        return nil
    }
}
// swiftlint:enable inclusive_language

func AIChatMockDebugSettings() -> any KeyedStoring<AIChatDebugURLSettings> {
    return MockKeyValueStore().keyedStoring()
}

private final class MockAIChatMessageHandling: AIChatMessageHandling {
    func getNativeConfigValues(isFireWindow: Bool) -> AIChatNativeConfigValues {
        .defaultValues
    }

    func getDataForMessageType(_ type: DuckDuckGo_Privacy_Browser.AIChatMessageType) -> (any Encodable)? {
        nil
    }

    func setData(_ data: Any?, forMessageType type: DuckDuckGo_Privacy_Browser.AIChatMessageType) {}

    func appendSelectionContext(_ selection: AIChatSelectionContextData) {}
    func getSelectionContexts() -> [AIChatSelectionContextData] { [] }
    func clearSelectionContexts() {}
}

@MainActor
private final class ClientToolCancellationSpy: AIChatClientToolPermissionCancellation {
    private(set) var cancellationCount = 0

    func cancelClientToolPermissionRequests() {
        cancellationCount += 1
    }
}

@MainActor
private final class ClientToolsDocumentWebView: WKWebView {
    var documentURL: URL?
    var documentIsLoading = false
    var evaluatedScripts: [String] = []

    override var url: URL? { documentURL }
    override var isLoading: Bool { documentIsLoading }

    override func evaluateJavaScript(_ javaScriptString: String, completionHandler: ((Any?, (any Error)?) -> Void)? = nil) {
        evaluatedScripts.append(javaScriptString)
        completionHandler?(nil, nil)
    }
}

@MainActor
private final class ClientToolsChangePusherSpy: AIChatBrowserToolsPushing {
    let pushTargetWebView: WKWebView? = nil
    private(set) var configurations: [ClientToolsConfiguration?] = []

    private(set) var skillsListChanges = 0

    func pushClientToolsChanged(_ data: ClientToolsChangedData) {
        configurations.append(data.clientTools)
    }

    func pushTabChanged(_ data: AIChatTabChangedData) {}

    func pushSkillsListChanged() {
        skillsListChanges += 1
    }
}

@MainActor
private final class SkillStoreFake: AIChatSkillProviding {
    private let changes = PassthroughSubject<Void, Never>()
    var skills: [AIChatSkill] {
        didSet { changes.send() }
    }

    init(skills: [AIChatSkill]) {
        self.skills = skills
    }

    var skillsDidChange: AnyPublisher<Void, Never> { changes.eraseToAnyPublisher() }

    func skill(named name: String) -> AIChatSkill? {
        skills.first { $0.name.caseInsensitiveCompare(name) == .orderedSame }
    }
}

@MainActor
private final class RecordingLocalModelService: AIChatLocalModelServing {
    private(set) var startedRequestIds: [String] = []
    let model = AIChatLocalModelInfo(id: "m", name: "M")

    func config() -> AIChatLocalModelConfig? { nil }
    func register(_ pusher: AIChatLocalModelPushing) {}

    func startRun(_ request: AIChatLocalRunRequest, for pusher: AIChatLocalModelPushing) throws -> AIChatLocalRunStartReply {
        startedRequestIds.append(request.requestId)
        return AIChatLocalRunStartReply(model: AIChatLocalModelInfo(id: "m", name: "M"))
    }

    private(set) var cancelledOwnerIDs: [ObjectIdentifier] = []

    func cancelRun(requestId: String, for pusher: AIChatLocalModelPushing) {}

    func cancelRuns(ownerID: ObjectIdentifier) {
        cancelledOwnerIDs.append(ownerID)
    }

    func requestAccess(ask: @MainActor (AIChatLocalModelAccessRequest) async -> AIChatLocalModelAccessReply.Result) async throws -> AIChatLocalModelAccessReply.Result {
        await ask(.connect(model))
    }
}

@MainActor
private final class StubLocalModelAccessPrompt: LocalModelAccessAsking {
    let answer: AIChatLocalModelAccessReply.Result
    private(set) var askedRequests: [AIChatLocalModelAccessRequest] = []

    init(answer: AIChatLocalModelAccessReply.Result) {
        self.answer = answer
    }

    func ask(from webView: WKWebView?, request: AIChatLocalModelAccessRequest) async -> AIChatLocalModelAccessReply.Result {
        askedRequests.append(request)
        return answer
    }
}
