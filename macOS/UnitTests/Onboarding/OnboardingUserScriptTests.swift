//
//  OnboardingUserScriptTests.swift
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

import BrowserServicesKitTestsUtils
import Onboarding
import WebKit
import XCTest

@testable import DuckDuckGo_Privacy_Browser

final class OnboardingUserScriptTests: XCTestCase {
    var script: OnboardingUserScript!
    var mockManager: CapturingOnboardingActionsManager!

    override func setUp() {
        super.setUp()
        mockManager = CapturingOnboardingActionsManager()
        script = OnboardingUserScript(onboardingActionsManager: mockManager)
    }

    override func tearDown() {
        mockManager = nil
        script = nil
        super.tearDown()
    }

    @MainActor
    func testSetInit_ReturnsExpectedParameters() async throws {
        let handler = try XCTUnwrap(script.handler(forMethodNamed: "init"))

        let result = try await handler([""], WKScriptMessage.mock())
        XCTAssertEqual(result as? OnboardingConfiguration, mockManager.configuration)
        XCTAssertTrue(mockManager.onboardingStartedCalled)
    }

    /// The configuration enrols in the segmented experiment; the welcome pixel fired on start must see that cohort.
    @MainActor
    func testSetInit_ReadsConfigurationBeforeFiringWelcomePixel() async throws {
        let handler = try XCTUnwrap(script.handler(forMethodNamed: "init"))

        _ = try await handler([""], WKScriptMessage.mock())

        XCTAssertEqual(mockManager.configurationReadBeforeOnboardingStarted, true)
    }

    @MainActor
    func testReportPageException_CallsGoToAddressBar() async throws {
        let params = ["sabrina": "awesome"]
        let handler = try XCTUnwrap(script.handler(forMethodNamed: "reportPageException"))

        let result = try await handler(params, WKScriptMessage.mock())
        XCTAssertTrue(mockManager.reportExceptionCalled)
        XCTAssertEqual(mockManager.exceptionParams, params)
        XCTAssertNil(result)
    }

    @MainActor
    func testDismissToAddressBar_CallsGoToAddressBar() async throws {
        let handler = try XCTUnwrap(script.handler(forMethodNamed: "dismissToAddressBar"))

        let result = try await handler([""], WKScriptMessage.mock())
        XCTAssertTrue(mockManager.goToAddressBarCalled)
        XCTAssertNil(result)
    }

    @MainActor
    func testDismissToSettings_CallsGoToSettings() async throws {
        let handler = try XCTUnwrap(script.handler(forMethodNamed: "dismissToSettings"))

        let result = try await handler([""], WKScriptMessage.mock())
        XCTAssertTrue(mockManager.goToSettingsCalled)
        XCTAssertNil(result)
    }

    @MainActor
    func testRequestDockOptIn_CallsAddToDock() async throws {
        let handler = try XCTUnwrap(script.handler(forMethodNamed: "requestDockOptIn"))

        let result = try await handler([""], WKScriptMessage.mock())
        XCTAssertTrue(mockManager.addToDockCalled)
        XCTAssertNotNil(result)
    }

    @MainActor
    func testRequestImport_CallsImportData() async throws {
        let handler = try XCTUnwrap(script.handler(forMethodNamed: "requestImport"))

        let result = try await handler([""], WKScriptMessage.mock())
        XCTAssertTrue(mockManager.importDataCalled)
        XCTAssertNotNil(result)
    }

    @MainActor
    func testRequestSetAsDefault_CallsSetAsDefault() async throws {
        let handler = try XCTUnwrap(script.handler(forMethodNamed: "requestSetAsDefault"))

        let result = try await handler([""], WKScriptMessage.mock())
        XCTAssertTrue(mockManager.setAsDefaultCalled)
        XCTAssertNotNil(result)
    }

    @MainActor
    func testRequestChromeExtensionInstall_CallsInstallChromeExtension() async throws {
        let handler = try XCTUnwrap(script.handler(forMethodNamed: "requestChromeExtensionInstall"))

        let result = try await handler([""], WKScriptMessage.mock())
        XCTAssertTrue(mockManager.installChromeExtensionCalled)
        XCTAssertNil(result)
    }

    @MainActor
    func testPersonalizationMessages_ChangeTheMatchingSetting() async throws {
        let messages: [String: OnboardingPersonalizationSetting] = [
            "setSearchAssist": .searchAssist,
            "setHideAIImages": .hideAIImages,
            "setDuckAiEnabled": .duckAI,
            "setNewTabOpensDuckAi": .newTabOpensDuckAI,
            "setAdBlocking": .youTubeAdBlocking,
            "setCookiePopUpProtection": .cookiePopUpProtection,
            "setAcceptSomeCookies": .acceptSomeCookies
        ]
        XCTAssertEqual(Set(messages.values), Set(OnboardingPersonalizationSetting.allCases))

        for (message, setting) in messages {
            for enabled in [true, false] {
                let handler = try XCTUnwrap(script.handler(forMethodNamed: message), message)

                let result = try await handler(["enabled": enabled], WKScriptMessage.mock())

                XCTAssertEqual(try encodedJSON(result), "{}", message)
                XCTAssertEqual(mockManager.personalizationChanges.last?.setting, setting, message)
                XCTAssertEqual(mockManager.personalizationChanges.last?.enabled, enabled, message)
            }
        }
    }

    @MainActor
    func testSetDownloadReason_PassesTheReason() async throws {
        let handler = try XCTUnwrap(script.handler(forMethodNamed: "setDownloadReason"))

        let result = try await handler(["reason": "noAI"], WKScriptMessage.mock())

        XCTAssertEqual(try encodedJSON(result), "{}")
        XCTAssertEqual(mockManager.downloadReasons, [.noAI])
    }

    @MainActor
    func testSetDownloadReason_WithUnknownReason_IsIgnored() async throws {
        let handler = try XCTUnwrap(script.handler(forMethodNamed: "setDownloadReason"))

        _ = try await handler(["reason": "somethingNew"], WKScriptMessage.mock())

        XCTAssertTrue(mockManager.downloadReasons.isEmpty)
    }

    @MainActor
    func testRequestAISearchSettings_ReturnsTheManagersValues() async throws {
        mockManager.aiSearchSettingsToReturn = .init(searchAssist: false, hideAIImages: true)
        let handler = try XCTUnwrap(script.handler(forMethodNamed: "requestAISearchSettings"))

        let result = try await handler([:], WKScriptMessage.mock())

        XCTAssertEqual(result as? OnboardingUserScript.AISearchSettings, .init(searchAssist: false, hideAIImages: true))
    }

    @MainActor
    func testRequestAdBlockingSettings_ReturnsTheManagersValues() async throws {
        mockManager.adBlockingSettingsToReturn = .init(youTubeAdBlocking: true, cookiePopUpProtection: false, acceptSomeCookies: false)
        let handler = try XCTUnwrap(script.handler(forMethodNamed: "requestAdBlockingSettings"))

        let result = try await handler([:], WKScriptMessage.mock())

        XCTAssertEqual(result as? OnboardingUserScript.AdBlockingSettings, .init(youTubeAdBlocking: true, cookiePopUpProtection: false, acceptSomeCookies: false))
    }

    @MainActor
    func testRequestSearchOrChatMode_ReturnsTheManagersMode() async throws {
        mockManager.searchOrChatModeToReturn = .init(mode: .duckAi)
        let handler = try XCTUnwrap(script.handler(forMethodNamed: "requestSearchOrChatMode"))

        let result = try await handler([:], WKScriptMessage.mock())

        XCTAssertEqual(result as? OnboardingUserScript.SearchOrChatMode, .init(mode: .duckAi))
    }

    @MainActor
    func testRequestAIModels_ReturnsTheManagersModels() async throws {
        let models = OnboardingUserScript.AIModels(models: [.init(id: "claude", name: "Claude"), .init(id: "chatgpt", name: "ChatGPT")])
        mockManager.aiModelsToReturn = models
        let handler = try XCTUnwrap(script.handler(forMethodNamed: "requestAIModels"))

        let result = try await handler([:], WKScriptMessage.mock())

        XCTAssertEqual(result as? OnboardingUserScript.AIModels, models)
    }

    @MainActor
    func testSetAiModel_PassesThePickedModel_AndIgnoresAMissingOne() async throws {
        let handler = try XCTUnwrap(script.handler(forMethodNamed: "setAiModel"))

        let picked = try await handler(["model": "gemma"], WKScriptMessage.mock())
        let missing = try await handler([String: String](), WKScriptMessage.mock())

        XCTAssertEqual(mockManager.pickedAIModels, ["gemma"])
        // The page awaits this request, so it needs a reply; nil would fail it.
        let reply = try XCTUnwrap(picked)
        XCTAssertEqual(String(data: try JSONEncoder().encode(reply), encoding: .utf8), "{}")
        XCTAssertNil(missing)
    }

    @MainActor
    func testPersonalizationMessage_WithoutEnabled_ChangesNothing() async throws {
        let handler = try XCTUnwrap(script.handler(forMethodNamed: "setSearchAssist"))

        _ = try await handler(["enabled": "yes"], WKScriptMessage.mock())

        XCTAssertTrue(mockManager.personalizationChanges.isEmpty)
    }

    @MainActor
    func testSetBookmarksBar_CallsSetBookmarkBar() async throws {
        let randomBool = Bool.random()
        let params = ["enabled": randomBool]
        let handler = try XCTUnwrap(script.handler(forMethodNamed: "setBookmarksBar"))

        let result = try await handler(params, WKScriptMessage.mock())
        XCTAssertTrue(mockManager.setBookmarkBarCalled)
        XCTAssertEqual(mockManager.bookmarkBarVisible, randomBool)
        XCTAssertNil(result)
    }

    @MainActor
    func testCustomizeRowTelemetryIsDecodedAndForwarded() async throws {
        let handler = try XCTUnwrap(script.handler(forMethodNamed: "telemetryEvent"))

        let rows: [(String, OnboardingRow)] = [
            ("theme", .theme), ("bookmarks", .bookmarks), ("session-restore", .sessionRestore), ("home-shortcut", .homeShortcut)
        ]
        for (value, row) in rows {
            let events: [(String, OnboardingUserScript.TelemetryEvent)] = [
                ("row_shown", .rowShown(row)), ("row_completed", .rowCompleted(row)), ("row_skipped", .rowSkipped(row))
            ]
            for (name, expected) in events {
                let result = try await handler(["attributes": ["name": name, "value": value]], WKScriptMessage.mock())

                XCTAssertNil(result)
                XCTAssertEqual(mockManager.reportedTelemetryEvent, expected)
            }
        }
    }

    @MainActor
    func testSetThemeVariant_AppliesEverySupportedColorAndReturnsNoReply() async throws {
        let handler = try XCTUnwrap(script.handler(forMethodNamed: "setThemeVariant"))

        for color in ThemeName.allCasesSorted {
            let result = try await handler(["themeVariant": color.rawValue], WKScriptMessage.mock())

            XCTAssertNil(result)
        }
        XCTAssertEqual(mockManager.themeVariants, ThemeName.allCasesSorted)
    }

    @MainActor
    func testSetThemeVariant_InvalidMessagesDoNotChangeTheColor() async throws {
        let handler = try XCTUnwrap(script.handler(forMethodNamed: "setThemeVariant"))
        let invalidMessages: [Any] = [
            [String: Any](), ["themeVariant": ""], ["themeVariant": "pink"], ["themeVariant": "Violet"],
            ["themeVariant": "light"], ["themeVariant": "dark"], ["themeVariant": "system"],
            ["themeVariant": 42], ["themeVariant": false], ["themeVariant": NSNull()], "violet", ["violet"]
        ]

        for message in invalidMessages {
            let result = try await handler(message, WKScriptMessage.mock())

            XCTAssertNil(result)
        }
        XCTAssertTrue(mockManager.themeVariants.isEmpty)
    }

    @MainActor
    func testSetThemeVariant_RepeatedPicksAndSkipAreAppliedInOrder() async throws {
        let handler = try XCTUnwrap(script.handler(forMethodNamed: "setThemeVariant"))

        for color in ["violet", "orange", "coolGray"] {
            _ = try await handler(["themeVariant": color], WKScriptMessage.mock())
        }

        XCTAssertEqual(mockManager.themeVariants, [.violet, .orange, .coolGray])
    }

    @MainActor
    func testSetSessionRestore_CallsSetSessionRestore() async throws {
        let randomBool = Bool.random()
        let params = ["enabled": randomBool]
        let handler = try XCTUnwrap(script.handler(forMethodNamed: "setSessionRestore"))

        let result = try? await handler(params, WKScriptMessage.mock())
        XCTAssertTrue(mockManager.setSessionRestoreCalled)
        XCTAssertEqual(mockManager.sessionRestoreEnabled, randomBool)
        XCTAssertNil(result)
    }

    @MainActor
    func testSetShowHome_CallsSetShowHomeButtonLeft() async throws {
        let randomBool = Bool.random()
        let params = ["enabled": randomBool]
        let handler = try XCTUnwrap(script.handler(forMethodNamed: "setShowHomeButton"))

        let result = try await handler(params, WKScriptMessage.mock())
        XCTAssertTrue(mockManager.setHomeButtonPositionCalled)
        XCTAssertEqual(mockManager.homeButtonVisible, randomBool)
        XCTAssertNil(result)
    }

    @MainActor
    func testStepCompleted_CallsStepCompleted() async throws {
        let randomStep = OnboardingSteps.allCases.randomElement()!
        let params = ["id": randomStep.rawValue]
        let handler = try XCTUnwrap(script.handler(forMethodNamed: "stepCompleted"))

        let result = try await handler(params, WKScriptMessage.mock())
        XCTAssertEqual(mockManager.completedStep, randomStep)
        XCTAssertNil(result)
    }

    @MainActor
    func testStepCompleted_CallsStepShown_ForNextStep() async throws {
        let randomStep = OnboardingSteps.allCases.randomElement()!
        let params = ["next": randomStep.rawValue]
        let handler = try XCTUnwrap(script.handler(forMethodNamed: "stepCompleted"))

        let result = try await handler(params, WKScriptMessage.mock())
        XCTAssertEqual(mockManager.shownStep, randomStep)
        XCTAssertNil(result)
    }

    @MainActor
    func testStepCompleted_PassesNextOn_IncludingTheEnd() async throws {
        let handler = try XCTUnwrap(script.handler(forMethodNamed: "stepCompleted"))

        _ = try await handler(["id": "downloadReason", "next": "aiModel"], WKScriptMessage.mock())
        _ = try await handler(["id": "searchOrChat", "next": NSNull()] as [String: Any], WKScriptMessage.mock())
        _ = try await handler(["id": "welcome"], WKScriptMessage.mock())

        XCTAssertEqual(mockManager.nextSteps, ["aiModel", nil])
    }

    @MainActor
    func testRowShownTelemetryEvent_CallsReportTelemetryEvent_WithExpectedEvent() async throws {
        let rowShown = OnboardingRow.dataImport
        let params = [
            "attributes": [
                "name": "row_shown",
                "value": rowShown.rawValue
            ]
        ]
        let handler = try XCTUnwrap(script.handler(forMethodNamed: "telemetryEvent"))

        let result = try await handler(params, WKScriptMessage.mock())
        XCTAssertEqual(mockManager.reportedTelemetryEvent, .rowShown(rowShown))
        XCTAssertNil(result)
    }

    @MainActor
    func testRowSkippedTelemetryEvent_CallsReportTelemetryEvent_WithExpectedEvent() async throws {
        let rowSkipped = OnboardingRow.dataImport
        let params = [
            "attributes": [
                "name": "row_skipped",
                "value": rowSkipped.rawValue
            ]
        ]
        let handler = try XCTUnwrap(script.handler(forMethodNamed: "telemetryEvent"))

        let result = try await handler(params, WKScriptMessage.mock())
        XCTAssertEqual(mockManager.reportedTelemetryEvent, .rowSkipped(rowSkipped))
        XCTAssertNil(result)
    }

    @MainActor
    func testDockInstructionsShownTelemetryEvent_CallsReportTelemetryEvent_WithExpectedEvent() async throws {
        let params = [
            "attributes": [
                "name": "dock_instructions_shown"
            ]
        ]
        let handler = try XCTUnwrap(script.handler(forMethodNamed: "telemetryEvent"))

        let result = try await handler(params, WKScriptMessage.mock())
        XCTAssertEqual(mockManager.reportedTelemetryEvent, .dockInstructionsShown)
        XCTAssertNil(result)
    }

    @MainActor
    func testDuckPlayerToggledTelemetryEvent_CallsReportTelemetryEvent_WithExpectedEvent() async throws {
        let params = [
            "attributes": [
                "name": "duck_player_toggled"
            ]
        ]
        let handler = try XCTUnwrap(script.handler(forMethodNamed: "telemetryEvent"))

        let result = try await handler(params, WKScriptMessage.mock())
        XCTAssertEqual(mockManager.reportedTelemetryEvent, .duckPlayerToggled)
        XCTAssertNil(result)
    }

    @MainActor
    func testSubmitQuery_Search_CallsSubmitQuery() async throws {
        let params = ["mode": "search", "query": "best pizza", "source": "typed"]
        let handler = try XCTUnwrap(script.handler(forMethodNamed: "submitQuery"))

        let result = try await handler(params, WKScriptMessage.mock())
        XCTAssertEqual(mockManager.submittedQuery, .init(mode: .search, query: "best pizza", source: .typed))
        XCTAssertNil(result)
    }

    @MainActor
    func testSubmitQuery_DuckAI_CallsSubmitQuery() async throws {
        let params = ["mode": "duckAi", "query": "Surprise me!", "source": "suggestion"]
        let handler = try XCTUnwrap(script.handler(forMethodNamed: "submitQuery"))

        _ = try await handler(params, WKScriptMessage.mock())
        XCTAssertEqual(mockManager.submittedQuery, .init(mode: .duckAi, query: "Surprise me!", source: .suggestion))
    }

    @MainActor
    func testSubmitQuery_UnknownMode_DoesNotCallSubmitQuery() async throws {
        let params = ["mode": "images", "query": "cats", "source": "typed"]
        let handler = try XCTUnwrap(script.handler(forMethodNamed: "submitQuery"))

        _ = try await handler(params, WKScriptMessage.mock())
        XCTAssertNil(mockManager.submittedQuery)
    }

    @MainActor
    func testShouldShowTopSitesPicker_ReturnsManagerAnswer() async throws {
        mockManager.topSitesPickerAnswerStub = TopSitesPickerAnswer(show: true)
        let handler = try XCTUnwrap(script.handler(forMethodNamed: "shouldShowTopSitesPicker"))

        let result = try await handler([:], WKScriptMessage.mock())

        XCTAssertEqual(result as? TopSitesPickerAnswer, TopSitesPickerAnswer(show: true))
    }

    @MainActor
    func testAddFavorites_CallsAddFavorites_WithPickedSites() async throws {
        let params = ["favorites": [["id": "youtube", "url": "https://www.youtube.com/", "title": "YouTube"]]]
        let handler = try XCTUnwrap(script.handler(forMethodNamed: "addFavorites"))

        _ = try await handler(params, WKScriptMessage.mock())

        XCTAssertEqual(mockManager.addedFavorites, [.init(id: "youtube", url: URL(string: "https://www.youtube.com/")!, title: "YouTube")])
    }

    @MainActor
    func testAddFavorites_DropsNonWebSites_AndFallsBackToHostForMissingTitles() async throws {
        let params = ["favorites": [
            ["id": "evil", "url": "javascript:alert(1)", "title": "Evil"],
            ["id": "broken", "url": "not a url", "title": "Broken"],
            ["id": "newSite", "url": "https://new.example/path"],
            ["url": "http://blank.example/", "title": " "]
        ]]
        let handler = try XCTUnwrap(script.handler(forMethodNamed: "addFavorites"))

        _ = try await handler(params, WKScriptMessage.mock())

        XCTAssertEqual(mockManager.addedFavorites, [
            .init(id: "newSite", url: URL(string: "https://new.example/path")!, title: "new.example"),
            .init(id: "", url: URL(string: "http://blank.example/")!, title: "blank.example")
        ])
    }

    /// The page awaits these, so each must reply with `{}`; a nil reply makes the broker fail the request.
    @MainActor
    func testSetMessagesThePageAwaits_ReplyWithAnEmptyObject_AndNilOnInvalidParams() async throws {
        let cases: [(message: String, valid: Any, invalid: Any)] = [
            ("setDownloadReason", ["reason": "noAI"], ["reason": "somethingNew"]),
            ("setDuckAiEnabled", ["enabled": true], ["enabled": "yes"]),
            ("setNewTabOpensDuckAi", ["enabled": false], [String: Bool]())
        ]

        for (message, valid, invalid) in cases {
            let handler = try XCTUnwrap(script.handler(forMethodNamed: message), message)

            let validResult = try await handler(valid, WKScriptMessage.mock())
            let invalidResult = try await handler(invalid, WKScriptMessage.mock())

            XCTAssertEqual(try encodedJSON(validResult), "{}", message)
            XCTAssertNil(invalidResult, message)
        }
    }

    private func encodedJSON(_ result: Encodable?) throws -> String {
        let value = try XCTUnwrap(result)
        let data = try JSONEncoder().encode(value)
        return try XCTUnwrap(String(data: data, encoding: .utf8))
    }

}
