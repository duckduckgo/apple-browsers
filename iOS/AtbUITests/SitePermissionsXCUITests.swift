//
//  SitePermissionsXCUITests.swift
//  AtbUITests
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

import CoreLocation
import Swifter
import XCTest

/// Part of the "iOS ATB UI Tests" scheme. Run only this class with
/// -only-testing:AtbUITests/SitePermissionsXCUITests.
/// The local fixture uses real WebKit media capture and the app's geolocation bridge.
final class SitePermissionsXCUITests: XCTestCase {
    private let app = XCUIApplication()
    private let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
    private let server = HttpServer()
    /// Serves cross-origin frames: a different port is a different origin.
    private let frameServer = HttpServer()
    private let timeout: TimeInterval = 20
    private var port = 0

    override func setUpWithError() throws {
        try super.setUpWithError()
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait
        app.resetAuthorizationStatus(for: .camera)
        app.resetAuthorizationStatus(for: .microphone)
        app.resetAuthorizationStatus(for: .location)
        server["/camera"] = { _ in .ok(.html(Self.permissionsHTML)) }
        server["/permissions.svg"] = { _ in .ok(.data(Data(Self.permissionsSVG.utf8), contentType: "image/svg+xml")) }
        server["/permissions-svg"] = { _ in .ok(.data(Data(Self.permissionsSVG.utf8), contentType: "image/svg+xml")) }
        server["/iframe-svg"] = { _ in .ok(.html(Self.svgFrameHTML)) }
        server["/permissions-html.svg"] = { _ in .ok(.html(Self.permissionsHTML)) }
        server["/history"] = { _ in .ok(.html(Self.historyHTML)) }
        server["/history-next"] = { _ in .ok(.html(Self.historyHTML)) }
        server["/atb.js"] = { _ in .ok(.json(["version": "v1-1", "majorVersion": 1, "minorVersion": 1])) }
        server["/exti/"] = { _ in .accepted }
        server["/t/:pixelName"] = { _ in .accepted }
        server["/geolocation-frame"] = { _ in .ok(.html(Self.geolocationFrameHTML)) }
        frameServer["/geolocation-frame"] = { _ in .ok(.html(Self.geolocationFrameHTML)) }
        frameServer["/camera-frame"] = { _ in .ok(.html(Self.cameraFrameHTML)) }
        frameServer["/camera-frame-tampered"] = { _ in .ok(.html(Self.tamperedCameraFrameHTML)) }
        try frameServer.start(0, forceIPv4: true, priority: .userInitiated)
        let framePort = try frameServer.port()
        server["/iframe-same-origin"] = { _ in
            .ok(.html(Self.iframeHTML(src: "/geolocation-frame", sandbox: "allow-scripts allow-same-origin allow-forms allow-popups")))
        }
        server["/iframe-opaque-sandbox"] = { _ in .ok(.html(Self.iframeHTML(src: "/geolocation-frame", sandbox: "allow-scripts"))) }
        server["/iframe-cross-origin"] = { _ in
            .ok(.html(Self.iframeHTML(src: "http://127.0.0.1:\(framePort)/geolocation-frame")))
        }
        server["/iframe-blank"] = { _ in .ok(.html(Self.blankFrameHTML)) }
        server["/camera-frame"] = { _ in .ok(.html(Self.cameraFrameHTML)) }
        server["/iframe-camera"] = { _ in .ok(.html(Self.iframeHTML(src: "/camera-frame", allow: "camera"))) }
        server["/iframe-camera-blocked"] = { _ in .ok(.html(Self.iframeHTML(src: "/camera-frame", allow: "camera 'none'"))) }
        server["/iframe-camera-cross-origin"] = { _ in
            .ok(.html(Self.iframeHTML(src: "http://127.0.0.1:\(framePort)/camera-frame", allow: "camera")))
        }
        server["/iframe-camera-cross-origin-not-delegated"] = { _ in
            .ok(.html(Self.iframeHTML(src: "http://127.0.0.1:\(framePort)/camera-frame")))
        }
        server["/iframe-camera-cross-origin-not-delegated-tampered"] = { _ in
            .ok(.html(Self.iframeHTML(src: "http://127.0.0.1:\(framePort)/camera-frame-tampered")))
        }
        // Top page → cross-origin frame → frame back on the top page's origin.
        server["/iframe-camera-nested-same-origin"] = { _ in
            .ok(.html(Self.iframeHTML(src: "http://127.0.0.1:\(framePort)/relay-camera", allow: "camera *")))
        }
        server["/iframe-camera-nested-same-origin-not-delegated"] = { _ in
            .ok(.html(Self.iframeHTML(src: "http://127.0.0.1:\(framePort)/relay-camera-not-delegated", allow: "camera *")))
        }
        try server.start(0, forceIPv4: true, priority: .userInitiated)
        port = try server.port()
        let topPort = port
        frameServer["/relay-camera"] = { _ in
            .ok(.html(Self.iframeHTML(src: "http://127.0.0.1:\(topPort)/camera-frame", allow: "camera")))
        }
        frameServer["/relay-camera-not-delegated"] = { _ in
            .ok(.html(Self.iframeHTML(src: "http://127.0.0.1:\(topPort)/camera-frame")))
        }
    }

    override func tearDownWithError() throws {
        app.terminate()
        server.stop()
        frameServer.stop()
        try super.tearDownWithError()
    }

    func testWhenOrdinaryTabRunsOnIOS15ThenItUsesLegacyPermissions() throws {
        try assertIOS15UsesLegacyPermissions(fireMode: false)
    }

    func testWhenFireTabRunsOnIOS15ThenItUsesLegacyPermissions() throws {
        try assertIOS15UsesLegacyPermissions(fireMode: true)
    }

    func testWhenCameraIsAllowedThenSiteDialogPrecedesSystemPromptAndDecisionPersists() {
        launchApp()
        openPermissionPage()
        request("camera")
        assertSiteDialog()

        tap(element("SitePermissions.Dialog.AllowWhileUsingSite"))
        answerSystemAlert(for: "camera", allow: true)
        assertResult("success 1")
        openPermissionsSheet()
        assertSheetDecision("Camera", contains: "Always Allow")
        tap(element("SitePermissions.Sheet.Close"))
        openPermissionSettings()
        XCTAssertTrue(element("Settings.SitePermissions.Site.127.0.0.1").exists)
        closeSettings()

        reloadPermissionPage()
        request("camera")
        assertResult("success 1")
        assertNoPermissionPrompt()
    }

    func testWhenSavedCameraAllowHasUndecidedSystemAccessThenSiteDialogPrecedesSystemPromptAndAllowPersists() {
        launchApp(seedPermissions: "{ \"127.0.0.1\" = { camera = allow; }; }")
        openPermissionPage()
        request("camera")
        assertSiteDialog(permission: "camera")
        tap(element("SitePermissions.Dialog.AllowWhileUsingSite"))
        answerSystemAlert(for: "camera", allow: true)
        assertResult("success 1")
        assertResult("tracks video=1 audio=0")
        openPermissionsSheet()
        assertSheetDecision("Camera", contains: "Always Allow")
        tap(element("SitePermissions.Sheet.Close"))

        reloadPermissionPage()
        request("camera")
        assertResult("success 1")
        assertResult("tracks video=1 audio=0")
        assertNoPermissionPrompt()
    }

    func testWhenNeverAllowIsSavedThenRequestsAreDeniedUntilResetInSheet() {
        assertReloadCaptionAfterResettingPermission("camera", row: "Camera")
    }

    func testWhenMicrophoneChangesInSheetThenReloadCaptionAppearsAndReloadUsesNewDecision() {
        assertReloadCaptionAfterResettingPermission("microphone", row: "Microphone")
    }

    func testWhenLocationChangesInSheetThenReloadCaptionAppearsAndReloadUsesNewDecision() {
        assertReloadCaptionAfterResettingPermission("location", row: "Geolocation")
    }

    func testWhenAllowOnceIsChosenThenGrantEndsOnReloadAndSiteIsNotListed() {
        launchApp()
        openPermissionPage()
        request("camera")
        tap(element("SitePermissions.Dialog.AllowOnce"))
        answerSystemAlert(for: "camera", allow: true)
        assertResult("success 1")

        // Begin a fresh browsing session with camera already authorized by iOS.
        app.terminate()
        launchApp()
        openPermissionPage()
        request("camera")
        tap(element("SitePermissions.Dialog.AllowOnce"))
        assertResult("success 1")
        assertNoSystemAlert()
        request("camera")
        assertResult("success 2")
        assertNoPermissionPrompt()
        reloadPermissionPage()
        request("camera")
        assertSiteDialog()
        tap(element("SitePermissions.Dialog.AllowOnce"))
        assertResult("success 1")
        assertNoSystemAlert()
        openPermissionSettings()
        XCTAssertFalse(element("Settings.SitePermissions.Site.127.0.0.1").exists)
    }

    func testWhenSystemCameraIsDeniedThenReminderAppearsAndSiteAllowIsKept() {
        openPermissionsSheetAfterSystemDenial(of: "camera", expectedError: "NotAllowedError 1")
        XCTAssertTrue(element("SitePermissions.Sheet.Reminder").exists)
        XCTAssertTrue(element("SitePermissions.Sheet.GoToSystemSettings").exists)
        assertSheetDecision("Camera", contains: "Always Allow")
    }

    func testWhenMicrophoneIsAllowedThenSiteDialogPrecedesSystemPromptAndOnlyAudioIsGranted() {
        launchApp()
        openPermissionPage()
        request("microphone")
        assertSiteDialog(permission: "microphone")
        tap(element("SitePermissions.Dialog.AllowWhileUsingSite"))
        answerSystemAlert(for: "microphone", allow: true)
        assertResult("success 1")
        assertResult("tracks video=0 audio=1")
        openPermissionsSheet()
        assertSheetDecision("Microphone", contains: "Always Allow")
        XCTAssertFalse(element("SitePermissions.Sheet.Camera").exists)
        tap(element("SitePermissions.Sheet.Close"))

        reloadPermissionPage()
        request("microphone")
        assertResult("success 1")
        assertResult("tracks video=0 audio=1")
        assertNoPermissionPrompt()
        request("camera")
        assertSiteDialog(permission: "camera")
        tap(element("SitePermissions.Dialog.AllowOnce"))
        answerSystemAlert(for: "camera", allow: true)
        assertResult("success 2")
        assertResult("tracks video=1 audio=0")
    }

    func testWhenSystemMicrophoneIsDeniedThenReminderKeepsSiteAllowAndCameraStillWorks() {
        openPermissionsSheetAfterSystemDenial(of: "microphone", expectedError: "NotAllowedError 1")
        assertSheetDecision("Microphone", contains: "Always Allow")
        XCTAssertFalse(element("SitePermissions.Sheet.Camera").exists)
        tap(element("SitePermissions.Sheet.Close"))
        request("camera")
        assertSiteDialog(permission: "camera")
        tap(element("SitePermissions.Dialog.AllowOnce"))
        answerSystemAlert(for: "camera", allow: true)
        assertResult("success 2")
        assertResult("tracks video=1 audio=0")
    }

    func testWhenPrivateVoiceSearchLosesMicrophoneAccessThenReminderCanCancelOrHideVoiceSearch() {
        showAndCancelVoicePermissionReminder(duckAI: false, isVoiceChat: false)
        tap(element("Browser.OmniBar.Button.VoiceSearch"))
        assertVoicePermissionReminder(isVoiceChat: false)
        tap(element("SitePermissions.Reminder.HideVoiceSearch"))
        XCTAssertTrue(element("SitePermissions.Reminder").waitForNonExistence(timeout: timeout))
        XCTAssertTrue(element("Browser.OmniBar.Button.VoiceSearch").waitForNonExistence(timeout: timeout))
        tap(element("UnifiedToggleInput.Button.Dismiss"))
        assertResult("tracks video=0 audio=0")
        openVoiceSearchSettings()
        XCTAssertEqual(voiceSearchSwitch.value as? String, "0")
    }

    func testWhenDuckAIDictationLosesMicrophoneAccessThenPrivateVoiceSearchReminderAppears() {
        showAndCancelVoicePermissionReminder(duckAI: true, isVoiceChat: false)
        tap(element("UnifiedToggleInput.Button.Dismiss"))
        assertResult("NotAllowedError 1")
        assertResult("tracks video=0 audio=0")
    }

    func testWhenDuckAIVoiceChatLosesMicrophoneAccessThenVoiceChatReminderAppearsWithoutOpeningChat() {
        showAndCancelVoicePermissionReminder(duckAI: true, isVoiceChat: true)
        tap(element("UnifiedToggleInput.Button.Dismiss"))
        assertResult("NotAllowedError 1")
        assertResult("tracks video=0 audio=0")
    }

    func testWhenCombinedMediaIsAllowedThenBothSystemPromptsAppearAndBothDecisionsPersist() {
        launchApp()
        openPermissionPage()
        request("camera and microphone")
        assertSiteDialog(permission: "camera and microphone")
        tap(element("SitePermissions.Dialog.AllowWhileUsingSite"))
        answerSystemAlert(for: "camera", allow: true)
        answerSystemAlert(for: "microphone", allow: true)
        assertResult("success 1")
        assertResult("tracks video=1 audio=1")
        openPermissionsSheet()
        assertSheetDecision("Camera", contains: "Always Allow")
        assertSheetDecision("Microphone", contains: "Always Allow")
        tap(element("SitePermissions.Sheet.Close"))

        reloadPermissionPage()
        request("camera and microphone")
        assertResult("success 1")
        assertResult("tracks video=1 audio=1")
        assertNoPermissionPrompt()
    }

    func testWhenSavedCombinedAllowHasUndecidedMicrophoneThenSiteDialogPrecedesOnlyMicrophoneSystemPrompt() {
        launchApp()
        openPermissionPage()
        request("camera")
        assertSiteDialog(permission: "camera")
        tap(element("SitePermissions.Dialog.AllowWhileUsingSite"))
        answerSystemAlert(for: "camera", allow: true)
        assertResult("success 1")

        app.terminate()
        launchApp(seedPermissions: "{ \"127.0.0.1\" = { camera = allow; microphone = allow; }; }")
        openPermissionPage()
        request("camera and microphone")
        assertSiteDialog(permission: "camera and microphone")
        tap(element("SitePermissions.Dialog.AllowWhileUsingSite"))
        answerSystemAlert(for: "microphone", allow: true)
        assertResult("success 1")
        assertResult("tracks video=1 audio=1")
        assertNoSystemAlert()
    }

    func testWhenSavedCombinedAllowHasSystemCameraDenialThenReminderAppearsWithoutSiteOrSystemPrompt() {
        launchApp()
        openPermissionPage()
        request("camera")
        assertSiteDialog(permission: "camera")
        tap(element("SitePermissions.Dialog.AllowOnce"))
        answerSystemAlert(for: "camera", allow: false)
        assertResult("NotAllowedError 1")

        reloadPermissionPage()
        request("camera and microphone")
        assertSiteDialog(permission: "camera and microphone")
        tap(element("SitePermissions.Dialog.AllowWhileUsingSite"))
        dismissReminder(for: "camera")
        assertResult("NotAllowedError 1")

        reloadPermissionPage()
        request("camera and microphone")
        XCTAssertTrue(element("SitePermissions.Reminder").waitForExistence(timeout: timeout))
        XCTAssertFalse(element("SitePermissions.Dialog").exists)
        assertNoSystemAlert()
        dismissReminder(for: "camera")
        assertResult("NotAllowedError 1")
    }

    func testWhenCombinedMediaHasSystemCameraDenialThenNeitherTrackIsGrantedAndMicrophoneWorksIndependently() {
        assertCombinedMediaFailsAfterSystemDenial(of: "camera")
    }

    func testWhenCombinedMediaHasSystemMicrophoneDenialThenNeitherTrackIsGrantedAndCameraWorksIndependently() {
        assertCombinedMediaFailsAfterSystemDenial(of: "microphone")
    }

    func testWhenCombinedPromptIsNeverAllowedThenRunningAllowOnceCameraStops() {
        launchApp()
        openPermissionPage()
        request("camera")
        tap(element("SitePermissions.Dialog.AllowOnce"))
        answerSystemAlert(for: "camera", allow: true)
        assertResult("success 1")
        assertResult("live video=1 audio=0")

        // The running Allow Once camera passes the site check, so only the microphone asks, as a combined prompt.
        request("camera and microphone")
        assertSiteDialog(permission: "camera and microphone")
        tap(element("SitePermissions.Dialog.NeverAllow"))
        assertResult("NotAllowedError 2")
        assertResult("live video=0 audio=0")
        openPermissionsSheet()
        XCTAssertEqual(element("SitePermissions.Sheet.Camera").value as? String, "Never Allow")
        XCTAssertEqual(element("SitePermissions.Sheet.Microphone").value as? String, "Never Allow")
    }

    func testWhenLocationIsAllowedThenSiteDialogPrecedesSystemPromptAndCoordinatesSurviveReload() throws {
        try simulateLocation(latitude: 37.3317, longitude: -122.0301)
        launchApp()
        openPermissionPage()
        request("location")
        assertSiteDialog(permission: "location")
        tap(element("SitePermissions.Dialog.AllowWhileUsingSite"))
        answerSystemAlert(for: "location", allow: true)
        try assertLocationResult("location success 1", latitude: 37.3317, longitude: -122.0301)
        openPermissionsSheet()
        assertSheetDecision("Geolocation", contains: "Always Allow")
        tap(element("SitePermissions.Sheet.Close"))

        request("location")
        try assertLocationResult("location success 2", latitude: 37.3317, longitude: -122.0301)
        assertNoPermissionPrompt()
        reloadPermissionPage()
        request("location")
        try assertLocationResult("location success 1", latitude: 37.3317, longitude: -122.0301)
        assertNoPermissionPrompt()
    }

    func testWhenSavedLocationAllowHasUndecidedSystemAccessThenSiteDialogPrecedesSystemPromptAndAllowPersists() throws {
        try simulateLocation(latitude: 37.3317, longitude: -122.0301)
        launchApp(seedPermissions: "{ \"127.0.0.1\" = { geolocation = allow; }; }")
        openPermissionPage()
        request("location")
        assertSiteDialog(permission: "location")
        tap(element("SitePermissions.Dialog.AllowWhileUsingSite"))
        answerSystemAlert(for: "location", allow: true)
        try assertLocationResult("location success 1", latitude: 37.3317, longitude: -122.0301)
        openPermissionsSheet()
        assertSheetDecision("Geolocation", contains: "Always Allow")
        tap(element("SitePermissions.Sheet.Close"))

        reloadPermissionPage()
        request("location")
        try assertLocationResult("location success 1", latitude: 37.3317, longitude: -122.0301)
        assertNoPermissionPrompt()
    }

    func testWhenSavedLocationAllowSiteDialogIsDismissedThenRequestsAreDeniedUntilReload() throws {
        try simulateLocation(latitude: 37.3317, longitude: -122.0301)
        launchApp(seedPermissions: "{ \"127.0.0.1\" = { geolocation = allow; }; }")
        openPermissionPage()
        request("location")
        assertSiteDialog(permission: "location")
        dismissSiteDialog()
        assertResult("location error 1 1")
        assertNoSystemAlert()

        request("location")
        assertResult("location error 2 1")
        assertNoPermissionPrompt()

        reloadPermissionPage()
        request("location")
        assertSiteDialog(permission: "location")
    }

    func testWhenSystemLocationIsDeniedThenReminderKeepsSavedSiteAllow() {
        openPermissionsSheetAfterSystemDenial(of: "location", expectedError: "location error 1 1")
        assertSheetDecision("Geolocation", contains: "Always Allow")
        XCTAssertTrue(element("SitePermissions.Sheet.GoToSystemSettings").exists)
    }

    func testWhenSavedLocationAllowWaitsForSystemAccessThenPermissionStatusFollowsTheSystemAnswer() throws {
        try simulateLocation(latitude: 37.3317, longitude: -122.0301)
        launchApp(seedPermissions: "{ \"127.0.0.1\" = { geolocation = allow; }; }")
        openPermissionPage()
        queryLocationPermission()
        assertResult("permission prompt")

        request("location")
        assertSiteDialog(permission: "location")
        tap(element("SitePermissions.Dialog.AllowWhileUsingSite"))
        answerSystemAlert(for: "location", allow: true)
        try simulateLocation(latitude: 37.3317, longitude: -122.0301)
        assertResult("location success 1 37.3317,-122.0301")
        assertResult("permission granted")

        openPermissionsSheet()
        tap(element("SitePermissions.Sheet.Geolocation"))
        tap(app.buttons["Never Allow"])
        tap(element("SitePermissions.Sheet.Close"))
        assertResult("permission denied")
    }

    func testWhenSystemLocationPromptIsDeniedThenPermissionStatusBecomesDenied() {
        launchApp(seedPermissions: "{ \"127.0.0.1\" = { geolocation = allow; }; }")
        openPermissionPage()
        queryLocationPermission()
        assertResult("permission prompt")

        request("location")
        assertSiteDialog(permission: "location")
        tap(element("SitePermissions.Dialog.AllowWhileUsingSite"))
        answerSystemAlert(for: "location", allow: false)
        assertResult("location error 1 1")
        assertResult("permission denied")
    }

    func testWhenTabIsSwitchedOrAppIsBackgroundedThenActiveWatchResumesWithoutPrompt() throws {
        try simulateLocation(latitude: 37.3317, longitude: -122.0301)
        launchApp()
        openPermissionPage()
        tap(app.webViews.buttons["Watch location"])
        tap(element("SitePermissions.Dialog.AllowWhileUsingSite"))
        answerSystemAlert(for: "location", allow: true)
        try simulateLocation(latitude: 37.3317, longitude: -122.0301)
        assertResult("watch success 37.3317,-122.0301")

        // Both returns resume the watch; neither may wait on Core Location or ask again.
        openNewPermissionTab(fireMode: false)
        tap(element("Browser.Toolbar.Button.TabSwitcher"))
        // Both tabs show the fixture, and the switcher lists the original tab first.
        tap(app.descendants(matching: .any)
            .matching(NSPredicate(format: "label == %@", "Open \"Permissions fixture\" at 127.0.0.1"))
            .element(boundBy: 0))
        try simulateLocation(latitude: 51.5007, longitude: -0.1246)
        assertResult("watch success 51.5007,-0.1246")
        assertNoPermissionPrompt()

        XCUIDevice.shared.press(.home)
        XCTAssertTrue(springboard.wait(for: .runningForeground, timeout: timeout))
        app.activate()
        XCTAssertTrue(app.wait(for: .runningForeground, timeout: timeout))
        // The watch drops readings from before it resumes. A query reply means the page runs again, so the
        // resume, queued when the app became active, has happened.
        queryLocationPermission()
        assertResult("permission granted")
        try simulateLocation(latitude: 48.8566, longitude: 2.3522)
        assertResult("watch success 48.8566,2.3522")
        assertNoPermissionPrompt()
    }

    func testWhenLocationIsAllowedOnceThenCompletedRequestsAndWatchShareGrantUntilNewDocument() throws {
        try assertLocationAllowOnceLastsUntilNewDocument(fireMode: false)
    }

    func testWhenFireTabAllowsLocationOnceThenCompletedRequestsAndWatchShareGrantUntilNewDocument() throws {
        try assertLocationAllowOnceLastsUntilNewDocument(fireMode: true)
    }

    func testWhenFireTabRequestsPermissionsThenWebsiteAlertOffersExactlyDenyAndAllowOnce() {
        launchApp(additionalArguments: ["-ff.fireMode", "true"])
        openNewPermissionTab(fireMode: true)

        for (index, permission) in ["camera", "microphone", "location"].enumerated() {
            request(permission)
            assertSiteDialog(permission: permission, fireMode: true)
            let dialog = element("SitePermissions.Dialog")
            XCTAssertEqual(Set(dialog.buttons.allElementsBoundByIndex.map(\.label)), ["Deny", "Allow Once"])
            XCTAssertFalse(dialog.buttons["Allow While Using Site"].exists)
            XCTAssertFalse(dialog.buttons["Always Allow"].exists)
            XCTAssertFalse(dialog.buttons["Never Allow"].exists)
            tap(dialog.buttons["Deny"])
            assertResult(permission == "location" ? "location error 1 1" : "NotAllowedError \(index + 1)")
        }
        openPermissionSettings()
        XCTAssertFalse(element("Settings.SitePermissions.Site.127.0.0.1").exists)
    }

    func testWhenFireTabRemovesPermissionsThenSettingsAndOrdinaryTabsSeeRemoval() {
        let decisions = "{ camera = deny; microphone = deny; geolocation = deny; }"
        launchApp(seedPermissions: "{ \"127.0.0.1\" = \(decisions); \"other.example\" = \(decisions); }",
                  additionalArguments: ["-ff.fireMode", "true"])
        openPermissionPage()
        request("camera and microphone")
        assertResult("NotAllowedError 1")
        assertNoPermissionPrompt()
        openNewPermissionTab(fireMode: true)
        openPermissionsSheet()
        tap(element("SitePermissions.Sheet.RemovePermissions"))
        XCTAssertTrue(element("SitePermissions.Sheet").waitForNonExistence(timeout: timeout))

        openPermissionSettings()
        XCTAssertFalse(element("Settings.SitePermissions.Site.127.0.0.1").exists)
        XCTAssertTrue(element("Settings.SitePermissions.Site.other.example").exists)
        for permission in ["camera", "microphone", "geolocation"] {
            XCTAssertEqual(element("Settings.SitePermissions.Global.\(permission)").value as? String, "Ask Each Time")
        }
        closeSettings()
        openNewPermissionTab(fireMode: false)
        request("camera and microphone")
        assertSiteDialog(permission: "camera and microphone")
        tap(element("SitePermissions.Dialog.NeverAllow"))
        assertResult("NotAllowedError 1")
        request("location")
        assertSiteDialog(permission: "location")
        tap(element("SitePermissions.Dialog.NeverAllow"))
        assertResult("location error 1 1")
    }

    func testWhenFireSheetHasDurableDecisionsThenEachMenuKeepsPersistentOptionsWithoutChangingStorage() {
        launchApp(seedPermissions: "{ \"127.0.0.1\" = { camera = allow; microphone = deny; geolocation = ask; }; }",
                  additionalArguments: ["-ff.fireMode", "true"])
        openNewPermissionTab(fireMode: true)
        openPermissionsSheet()
        let options = ["Never Allow", "Always Allow", "Ask Each Time"]
        for (row, initial) in [("Camera", "Always Allow"), ("Microphone", "Never Allow"), ("Geolocation", "Ask Each Time")] {
            var selected = initial
            for choice in options {
                assertSheetMenu(row, options: options, selected: selected, choosing: choice)
                selected = choice
            }
            assertSheetMenu(row, options: options, selected: selected, choosing: selected)
        }
        tap(element("SitePermissions.Sheet.Close"))
        openPermissionSettings()
        tap(element("Settings.SitePermissions.Site.127.0.0.1"))
        XCTAssertEqual(element("Settings.SitePermissions.Site.camera").value as? String, "Always Allow")
        XCTAssertEqual(element("Settings.SitePermissions.Site.microphone").value as? String, "Never Allow")
        XCTAssertEqual(element("Settings.SitePermissions.Site.geolocation").value as? String, "Ask Each Time")
    }

    func testWhenFireSheetHasNoDurableDecisionsThenEachMenuOffersOnlyDenyAndAskEachTime() {
        launchApp(additionalArguments: ["-ff.fireMode", "true"])
        openNewPermissionTab(fireMode: true)
        for (index, permission) in ["camera", "microphone", "location"].enumerated() {
            request(permission)
            assertSiteDialog(permission: permission, fireMode: true)
            tap(element("SitePermissions.Dialog.NeverAllow"))
            assertResult(permission == "location" ? "location error 1 1" : "NotAllowedError \(index + 1)")
        }
        openPermissionsSheet()
        for row in ["Camera", "Microphone", "Geolocation"] {
            assertSheetMenu(row, options: ["Deny", "Ask Each Time"], selected: "Deny", choosing: "Ask Each Time")
            assertSheetMenu(row, options: ["Deny", "Ask Each Time"], selected: "Ask Each Time", choosing: "Deny")
            assertSheetMenu(row, options: ["Deny", "Ask Each Time"], selected: "Deny", choosing: "Ask Each Time")
            assertSheetMenu(row, options: ["Deny", "Ask Each Time"], selected: "Ask Each Time", choosing: "Ask Each Time")
        }
        tap(element("SitePermissions.Sheet.Close"))
        openPermissionSettings()
        XCTAssertFalse(element("Settings.SitePermissions.Site.127.0.0.1").exists)
    }

    func testWhenFireSheetHasSavedCameraOnlyThenMicrophoneMenuDoesNotInheritPersistentOptions() {
        launchApp(seedPermissions: "{ \"127.0.0.1\" = { camera = deny; }; }", additionalArguments: ["-ff.fireMode", "true"])
        openNewPermissionTab(fireMode: true)
        request("microphone")
        assertSiteDialog(permission: "microphone", fireMode: true)
        tap(element("SitePermissions.Dialog.NeverAllow"))
        assertResult("NotAllowedError 1")
        openPermissionsSheet()
        assertSheetMenu("Camera", options: ["Never Allow", "Always Allow", "Ask Each Time"],
                        selected: "Never Allow", choosing: "Ask Each Time")
        assertSheetMenu("Microphone", options: ["Deny", "Ask Each Time"], selected: "Deny", choosing: "Ask Each Time")
        assertSheetMenu("Microphone", options: ["Deny", "Ask Each Time"], selected: "Ask Each Time", choosing: "Deny")
        assertSheetMenu("Microphone", options: ["Deny", "Ask Each Time"], selected: "Deny", choosing: "Deny")
        assertSheetMenu("Camera", options: ["Never Allow", "Always Allow", "Ask Each Time"],
                        selected: "Ask Each Time", choosing: "Ask Each Time")
        XCTAssertFalse(element("SitePermissions.Sheet.Geolocation").exists)
        tap(element("SitePermissions.Sheet.Close"))
        openPermissionSettings()
        tap(element("Settings.SitePermissions.Site.127.0.0.1"))
        XCTAssertEqual(element("Settings.SitePermissions.Site.camera").value as? String, "Never Allow")
        XCTAssertFalse(element("Settings.SitePermissions.Site.microphone").exists)
        XCTAssertFalse(element("Settings.SitePermissions.Site.geolocation").exists)
    }

    func testWhenFireTabSetsAlwaysAllowInSheetThenDecisionSurvivesReloadAndStaysInThatTab() throws {
        try simulateLocation(latitude: 37.3317, longitude: -122.0301)
        launchApp(seedPermissions: "{ \"127.0.0.1\" = { geolocation = ask; }; }", additionalArguments: ["-ff.fireMode", "true"])
        openNewPermissionTab(fireMode: true)
        request("location")
        assertSiteDialog(permission: "location", fireMode: true)
        tap(element("SitePermissions.Dialog.AllowOnce"))
        answerSystemAlert(for: "location", allow: true)
        try assertLocationResult("location success 1", latitude: 37.3317, longitude: -122.0301)
        openPermissionsSheet()
        tap(element("SitePermissions.Sheet.Geolocation"))
        tap(app.buttons["Always Allow"])
        assertSheetDecision("Geolocation", contains: "Always Allow")
        tap(element("SitePermissions.Sheet.Close"))

        // A completed one-shot location must not turn Always Allow into Allow Once.
        request("location")
        try assertLocationResult("location success 2", latitude: 37.3317, longitude: -122.0301)
        assertNoPermissionPrompt()
        reloadPermissionPage()
        openPermissionsSheet()
        assertSheetDecision("Geolocation", contains: "Always Allow")
        tap(element("SitePermissions.Sheet.Close"))
        request("location")
        try assertLocationResult("location success 1", latitude: 37.3317, longitude: -122.0301)
        assertNoPermissionPrompt()
        openPermissionSettings()
        tap(element("Settings.SitePermissions.Site.127.0.0.1"))
        XCTAssertEqual(element("Settings.SitePermissions.Site.geolocation").value as? String, "Ask Each Time")
        tap(app.navigationBars.buttons["Site Permissions"])
        closeSettings()

        // Neither a normal tab nor another Fire tab inherits the session-only choice.
        for fireMode in [false, true] {
            openNewPermissionTab(fireMode: fireMode)
            request("location")
            assertSiteDialog(permission: "location", fireMode: fireMode)
            tap(element("SitePermissions.Dialog.AllowOnce"))
            try assertLocationResult("location success 1", latitude: 37.3317, longitude: -122.0301)
        }
    }

    func testWhenFireTabSetsAlwaysAllowInSheetThenReloadAndRemovalUndoKeepSessionDecision() throws {
        try simulateLocation(latitude: 37.3317, longitude: -122.0301)
        launchApp(seedPermissions: "{ \"127.0.0.1\" = { geolocation = ask; }; }", additionalArguments: ["-ff.fireMode", "true"])
        openNewPermissionTab(fireMode: true)
        request("location")
        assertSiteDialog(permission: "location", fireMode: true)
        tap(element("SitePermissions.Dialog.AllowOnce"))
        answerSystemAlert(for: "location", allow: true)
        try assertLocationResult("location success 1", latitude: 37.3317, longitude: -122.0301)
        openPermissionsSheet()
        tap(element("SitePermissions.Sheet.Geolocation"))
        tap(app.buttons["Never Allow"])
        tap(element("SitePermissions.Sheet.Close"))
        request("location")
        assertResult("location error 2 1")
        assertNoPermissionPrompt()
        openPermissionsSheet()
        assertSheetDecision("Geolocation", contains: "Never Allow")
        tap(element("SitePermissions.Sheet.Geolocation"))
        tap(app.buttons["Always Allow"])
        assertSheetDecision("Geolocation", contains: "Always Allow")
        XCTAssertTrue(element("SitePermissions.Sheet.ReloadCaption").exists)
        tap(element("SitePermissions.Sheet.Close"))
        assertResult("location error 2 1")
        assertNoPermissionPrompt()

        reloadPermissionPage()
        openPermissionsSheet()
        assertSheetDecision("Geolocation", contains: "Always Allow")
        XCTAssertFalse(element("SitePermissions.Sheet.ReloadCaption").exists)
        tap(element("SitePermissions.Sheet.Close"))
        request("location")
        try assertLocationResult("location success 1", latitude: 37.3317, longitude: -122.0301)
        assertNoPermissionPrompt()

        openPermissionsSheet()
        tap(element("SitePermissions.Sheet.RemovePermissions"))
        XCTAssertTrue(element("SitePermissions.Sheet").waitForNonExistence(timeout: timeout))
        tap(element("SitePermissions.Toast.Undo"))
        XCTAssertTrue(element("SitePermissions.Sheet").waitForExistence(timeout: timeout))
        assertSheetDecision("Geolocation", contains: "Always Allow")
        tap(element("SitePermissions.Sheet.Close"))
        // Undo restores the choice without replaying the completed location request.
        assertResult("location success 1 37.3317,-122.0301")
        assertNoPermissionPrompt()
        request("location")
        try assertLocationResult("location success 2", latitude: 51.5007, longitude: -0.1246)
        assertNoPermissionPrompt()
        openPermissionSettings()
        tap(element("Settings.SitePermissions.Site.127.0.0.1"))
        XCTAssertEqual(element("Settings.SitePermissions.Site.geolocation").value as? String, "Ask Each Time")
        tap(app.navigationBars.buttons["Site Permissions"])
    }

    func testWhenSameOriginIframeRequestsLocationThenSiteDialogPrecedesSystemPromptAndFrameGetsCoordinates() throws {
        try simulateLocation(latitude: 37.3317, longitude: -122.0301)
        launchApp()
        openPermissionPage(path: "/iframe-same-origin")
        assertResult("Frame result: ready")
        tap(app.webViews.buttons["Frame location"])
        assertSiteDialog(permission: "location")
        tap(element("SitePermissions.Dialog.AllowWhileUsingSite"))
        answerSystemAlert(for: "location", allow: true)
        try assertLocationResult("Frame result: success", latitude: 37.3317, longitude: -122.0301)
    }

    func testWhenCrossOriginIframeRequestsLocationThenItIsDeniedWithoutSiteOrSystemPrompt() {
        assertIframeIsDeniedWithoutSiteOrSystemPrompt(path: "/iframe-cross-origin")
    }

    func testWhenOpaqueSandboxedIframeRequestsLocationThenItIsDeniedWithoutSiteOrSystemPrompt() {
        assertIframeIsDeniedWithoutSiteOrSystemPrompt(path: "/iframe-opaque-sandbox")
    }

    func testWhenBlankIframeRequestsLocationThenItIsDeniedWithoutSiteWebKitOrSystemPrompt() {
        // A frame left with WebKit's own API would reach WebKit's location prompt instead of the site's decision.
        assertIframeIsDeniedWithoutSiteOrSystemPrompt(path: "/iframe-blank")
    }

    func testWhenSameOriginIframeRequestsCameraThenSiteDialogPrecedesSystemPromptAndFrameGetsVideo() {
        launchApp()
        openPermissionPage(path: "/iframe-camera")
        assertResult("Frame result: ready")
        tap(app.webViews.buttons["Frame camera"])
        assertSiteDialog(permission: "camera")
        tap(element("SitePermissions.Dialog.AllowOnce"))
        answerSystemAlert(for: "camera", allow: true)
        assertResult("Frame result: success video=1")
    }

    func testWhenCrossOriginIframeIsDelegatedCameraThenSiteDialogPrecedesSystemPromptAndFrameGetsVideo() {
        launchApp()
        openPermissionPage(path: "/iframe-camera-cross-origin")
        assertResult("Frame result: ready")
        tap(app.webViews.buttons["Frame camera"])
        assertSiteDialog(permission: "camera")
        tap(element("SitePermissions.Dialog.AllowOnce"))
        answerSystemAlert(for: "camera", allow: true)
        assertResult("Frame result: success video=1")
    }

    func testWhenCrossOriginIframeIsNotDelegatedCameraThenItIsDeniedWithoutSiteOrSystemPrompt() {
        assertIframeIsDeniedWithoutSiteOrSystemPrompt(path: "/iframe-camera-cross-origin-not-delegated",
                                                      button: "Frame camera",
                                                      result: "Frame result: NotAllowedError")
    }

    func testWhenSameOriginIframeInsideCrossOriginIframeIsDelegatedCameraThenSiteDialogPrecedesSystemPromptAndFrameGetsVideo() {
        launchApp()
        openPermissionPage(path: "/iframe-camera-nested-same-origin")
        assertResult("Frame result: ready")
        tap(app.webViews.buttons["Frame camera"])
        assertSiteDialog(permission: "camera")
        tap(element("SitePermissions.Dialog.AllowOnce"))
        answerSystemAlert(for: "camera", allow: true)
        assertResult("Frame result: success video=1")
    }

    func testWhenSameOriginIframeInsideCrossOriginIframeIsNotDelegatedCameraThenItIsDeniedWithoutSiteOrSystemPrompt() {
        assertIframeIsDeniedWithoutSiteOrSystemPrompt(path: "/iframe-camera-nested-same-origin-not-delegated",
                                                      button: "Frame camera",
                                                      result: "Frame result: NotAllowedError")
    }

    func testWhenNotDelegatedCrossOriginIframeTampersWithPromisesThenItIsStillDeniedWithoutSiteOrSystemPrompt() {
        assertIframeIsDeniedWithoutSiteOrSystemPrompt(path: "/iframe-camera-cross-origin-not-delegated-tampered",
                                                      button: "Frame camera",
                                                      result: "Frame result: NotAllowedError")
    }

    func testWhenIframeAllowAttributeBlocksCameraThenItIsDeniedWithoutSiteOrSystemPrompt() {
        assertIframeIsDeniedWithoutSiteOrSystemPrompt(path: "/iframe-camera-blocked",
                                                      button: "Frame camera",
                                                      result: "Frame result: NotAllowedError")
    }

    func testWhenActiveLocationWatchIsDeniedThenItStopsAndReallowDoesNotRestartIt() throws {
        try simulateLocation(latitude: 37.3317, longitude: -122.0301)
        launchApp()
        openPermissionPage()
        tap(app.webViews.buttons["Watch location"])
        tap(element("SitePermissions.Dialog.AllowWhileUsingSite"))
        answerSystemAlert(for: "location", allow: true)
        try assertLocationResult("watch success", latitude: 37.3317, longitude: -122.0301)

        openPermissionsSheet()
        tap(element("SitePermissions.Sheet.Geolocation"))
        tap(app.buttons["Never Allow"])
        tap(element("SitePermissions.Sheet.Close"))
        assertResult("watch error 1")
        openPermissionsSheet()
        tap(element("SitePermissions.Sheet.Geolocation"))
        tap(app.buttons["Always Allow"])
        tap(element("SitePermissions.Sheet.Close"))
        request("location")
        try assertLocationResult("location success 1", latitude: 51.5007, longitude: -0.1246)
        assertNoPermissionPrompt()
        // A new request proves delivery resumed; the old watch must remain terminated.
        let restartedWatch = app.webViews.staticTexts.containing(NSPredicate(format: "label BEGINSWITH 'watch success'")).firstMatch
        XCTAssertFalse(restartedWatch.waitForExistence(timeout: 2))
        assertResult("watch error 1")
    }

    func testWhenPageQueriesLocationPermissionThenStatusFollowsEachDecisionWithoutReload() throws {
        try simulateLocation(latitude: 37.3317, longitude: -122.0301)
        launchApp()
        openPermissionPage()
        tap(app.webViews.buttons["Query location"])
        assertResult("permission prompt")

        request("location")
        assertSiteDialog(permission: "location")
        tap(element("SitePermissions.Dialog.AllowWhileUsingSite"))
        answerSystemAlert(for: "location", allow: true)
        try assertLocationResult("location success 1", latitude: 37.3317, longitude: -122.0301)
        // The status from the first query changes without the page querying again.
        assertResult("permission change granted")

        openPermissionsSheet()
        tap(element("SitePermissions.Sheet.Geolocation"))
        tap(app.buttons["Never Allow"])
        tap(element("SitePermissions.Sheet.Close"))
        assertResult("permission change denied")
        tap(app.webViews.buttons["Query location"])
        assertResult("permission denied")
    }

    func testWhenPageClearsLocationWatchBeforeItStartsThenNoPromptAppears() {
        launchApp()
        openPermissionPage()
        tap(app.webViews.buttons["Watch and clear location"])
        assertResult("watch cleared")
        // The site has no saved decision, so a watch that started would show the site dialog.
        XCTAssertFalse(element("SitePermissions.Dialog").waitForExistence(timeout: 2))
        assertNoPermissionPrompt()
        assertResult("watch cleared")

        request("location")
        assertSiteDialog(permission: "location")
    }

    func testWhenCameraSettingsChangeThenMicrophoneAndLocationSettingsAreUnchanged() {
        launchApp(seedPermissions: "{ \"127.0.0.1\" = { camera = allow; microphone = deny; geolocation = allow; }; }")
        openPermissionPage()
        openPermissionsSheet()
        let sheetScreenshot = XCTAttachment(screenshot: app.screenshot())
        sheetScreenshot.name = "Permissions sheet"
        sheetScreenshot.lifetime = .keepAlways
        add(sheetScreenshot)
        var selectedOption = "Always Allow"
        for option in ["Never Allow", "Ask Each Time"] {
            tap(element("SitePermissions.Sheet.Camera"))
            XCTAssertTrue(app.buttons[selectedOption].waitForExistence(timeout: timeout))
            XCTAssertTrue(app.buttons[selectedOption].isSelected)
            let pickerScreenshot = XCTAttachment(screenshot: app.screenshot())
            pickerScreenshot.name = "Permission picker - \(selectedOption)"
            pickerScreenshot.lifetime = .keepAlways
            add(pickerScreenshot)
            tap(app.buttons[option])
            assertSheetDecision("Camera", contains: option)
            assertSheetDecision("Microphone", contains: "Never Allow")
            assertSheetDecision("Geolocation", contains: "Always Allow")
            selectedOption = option
        }
        tap(element("SitePermissions.Sheet.Close"))
        openPermissionSettings()
        for decision in ["deny", "ask"] {
            setGlobalDefault("camera", decision: decision)
            XCTAssertEqual(element("Settings.SitePermissions.Global.camera").value as? String,
                           decision == "deny" ? "Never Allow" : "Ask Each Time")
            XCTAssertEqual(element("Settings.SitePermissions.Global.microphone").value as? String, "Ask Each Time")
            XCTAssertEqual(element("Settings.SitePermissions.Global.geolocation").value as? String, "Ask Each Time")
        }
    }

    func testWhenRemovalIsUndoneThenPermissionsSheetReopensForTheSite() {
        launchApp(seedPermissions: "{ \"127.0.0.1\" = { camera = allow; microphone = deny; }; }")
        openPermissionPage()
        openPermissionsSheet()
        tap(element("SitePermissions.Sheet.RemovePermissions"))
        XCTAssertTrue(element("SitePermissions.Sheet").waitForNonExistence(timeout: timeout))

        tap(element("SitePermissions.Toast.Undo"))

        XCTAssertTrue(element("SitePermissions.Sheet").waitForExistence(timeout: timeout))
        XCTAssertEqual(element("SitePermissions.Sheet.Title").label, "Permissions for “127.0.0.1”")
        assertSheetDecision("Camera", contains: "Always Allow")
        assertSheetDecision("Microphone", contains: "Never Allow")
        tap(element("SitePermissions.Sheet.Close"))
        assertResult("tracks video=0 audio=0")
    }

    func testWhenSavedPermissionsAreResetToAskThenSettingsKeepsExplicitDecisions() {
        launchApp(seedPermissions: "{ \"127.0.0.1\" = { camera = allow; microphone = deny; }; }")
        openPermissionPage()
        openPermissionsSheet()
        assertSheetDecision("Camera", contains: "Always Allow")
        assertSheetDecision("Microphone", contains: "Never Allow")
        tap(element("SitePermissions.Sheet.Microphone"))
        tap(app.buttons["Ask Each Time"])
        assertSheetDecision("Microphone", contains: "Ask Each Time")
        tap(element("SitePermissions.Sheet.Close"))
        openPermissionSettings()
        tap(element("Settings.SitePermissions.Site.127.0.0.1"))

        XCTAssertTrue(element("Settings.SitePermissions.Site.camera").waitForExistence(timeout: timeout))
        XCTAssertEqual(element("Settings.SitePermissions.Site.camera").value as? String, "Always Allow")
        XCTAssertEqual(element("Settings.SitePermissions.Site.microphone").value as? String, "Ask Each Time")
        XCTAssertFalse(element("Settings.SitePermissions.Site.geolocation").exists)

        let cameraPicker = element("Settings.SitePermissions.Site.camera").buttons.firstMatch
        XCTAssertTrue(cameraPicker.waitForExistence(timeout: timeout))
        cameraPicker.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        tap(app.buttons["Ask Each Time"])
        XCTAssertEqual(element("Settings.SitePermissions.Site.camera").value as? String, "Ask Each Time")
        tap(app.navigationBars.buttons["Site Permissions"])
        tap(element("Settings.SitePermissions.Site.127.0.0.1"))
        XCTAssertEqual(element("Settings.SitePermissions.Site.camera").value as? String, "Ask Each Time")
        XCTAssertEqual(element("Settings.SitePermissions.Site.microphone").value as? String, "Ask Each Time")
        XCTAssertFalse(element("Settings.SitePermissions.Site.geolocation").exists)
        tap(app.navigationBars.buttons["Site Permissions"])
        closeSettings()
        openPermissionsSheet()
        assertSheetDecision("Camera", contains: "Ask Each Time")
        assertSheetDecision("Microphone", contains: "Ask Each Time")
        XCTAssertFalse(element("SitePermissions.Sheet.Geolocation").exists)
    }

    func testWhenSVGRequestsPermissionsThenSavedDenialsAreReusedWithoutPrompts() {
        assertSVGSavedDenialsAreReused(path: "/permissions.svg")
    }

    func testWhenSameOriginSVGFrameRequestsPermissionsThenSavedDenialsAreReusedWithoutPrompts() {
        assertSVGSavedDenialsAreReused(path: "/iframe-svg")
    }

    func testWhenExtensionlessSVGRequestsPermissionsThenCustomFlowGrantsLocationAndCamera() throws {
        try assertSVGCustomPermissionFlows(path: "/permissions-svg")
    }

    func testWhenSameOriginSVGFrameRequestsPermissionsThenCustomFlowGrantsLocationAndCamera() throws {
        try assertSVGCustomPermissionFlows(path: "/iframe-svg")
    }

    func testWhenHTMLHasSVGExtensionThenSavedDenialAndCustomPromptStillApply() {
        launchApp(seedPermissions: "{ \"127.0.0.1\" = { camera = deny; }; }")
        openPermissionPage(path: "/permissions-html.svg")
        request("camera")
        assertResult("NotAllowedError 1")
        assertResult("tracks video=0 audio=0")
        assertNoPermissionPrompt()

        app.terminate()
        launchApp()
        openPermissionPage(path: "/permissions-html.svg")
        request("camera")
        assertSiteDialog(permission: "camera")
        tap(element("SitePermissions.Dialog.NeverAllow"))
        assertResult("NotAllowedError 1")
        assertResult("tracks video=0 audio=0")
        assertNoPermissionPrompt()
    }

    func testWhenFireClearsDataThenFireproofPermissionsAndGlobalDefaultsAreKept() {
        // These public DNS aliases resolve to loopback; all page content comes from our server.
        // For fully offline runs, map fireproof.lvh.me and clear.localtest.me to 127.0.0.1 in /etc/hosts.
        // ponytail: seed Fire setup; creating these decisions via prompts requires trusted local HTTPS.
        // Camera prompting and persistence are exercised separately without seeded state.
        let fireproofHost = "fireproof.lvh.me"
        let clearedHost = "clear.localtest.me"
        let decisions = "{ camera = allow; microphone = deny; geolocation = allow; }"
        launchApp(seedPermissions: "{ \"\(fireproofHost)\" = \(decisions); \"\(clearedHost)\" = \(decisions); }")
        openPermissionPage(host: fireproofHost)
        openMenu()
        let fireproofButton = app.buttons["Fireproof This Site"]
        scrollTo(fireproofButton)
        tap(fireproofButton)
        tap(app.sheets.buttons["Fireproof"])
        openPermissionSettings()
        XCTAssertTrue(element("Settings.SitePermissions.Site.\(fireproofHost)").waitForExistence(timeout: timeout))
        XCTAssertTrue(element("Settings.SitePermissions.Site.\(clearedHost)").exists)
        setGlobalDefault("camera", decision: "deny")
        setGlobalDefault("geolocation", decision: "deny")
        XCTAssertEqual(element("Settings.SitePermissions.Global.camera").value as? String, "Never Allow")
        closeSettings()

        tap(element("Browser.Toolbar.Button.Fire"))
        let confirm = app.descendants(matching: .any).matching(NSPredicate(
            format: "identifier IN %@", ["alert.forget-data.confirm", "Fire.Confirmation.Button.Delete"])).firstMatch
        tap(confirm)
        XCTAssertTrue(confirm.waitForNonExistence(timeout: timeout))
        // Fire does not always focus the search field; enter editing before dismissing it.
        tap(element("searchEntry"))
        tap(element("UnifiedToggleInput.Button.Dismiss"))
        openPermissionSettings()
        XCTAssertTrue(element("Settings.SitePermissions.Site.\(fireproofHost)").exists)
        XCTAssertFalse(element("Settings.SitePermissions.Site.\(clearedHost)").exists)
        XCTAssertEqual(element("Settings.SitePermissions.Global.camera").value as? String, "Never Allow")
        XCTAssertEqual(element("Settings.SitePermissions.Global.microphone").value as? String, "Ask Each Time")
        XCTAssertEqual(element("Settings.SitePermissions.Global.geolocation").value as? String, "Never Allow")
    }

    func testWhenSettingsVoiceSearchMicrophoneIsDeniedThenReminderDismissesAndOpensSystemSettings() {
        launchApp()
        openVoiceSearchSettings()
        enablePrivateVoiceSearch()
        answerSystemAlert(for: "microphone", allow: false)

        let reminder = element("SitePermissions.Reminder")
        XCTAssertTrue(reminder.waitForExistence(timeout: timeout))
        XCTAssertEqual(element("SitePermissions.Reminder.Title").label, "DuckDuckGo needs to access your microphone")
        XCTAssertTrue(app.staticTexts["Microphone permissions are needed if you want to use our private voice features."].exists)
        XCTAssertFalse(element("SitePermissions.Reminder.HideVoiceSearch").exists)
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.85)).tap()
        XCTAssertTrue(reminder.waitForNonExistence(timeout: timeout))

        enablePrivateVoiceSearch()
        tap(element("SitePermissions.Reminder.Cancel"))
        XCTAssertTrue(reminder.waitForNonExistence(timeout: timeout))
        assertNoSystemAlert()

        enablePrivateVoiceSearch()
        tap(element("SitePermissions.Reminder.ChangePermissions"))
        XCTAssertTrue(XCUIApplication(bundleIdentifier: "com.apple.Preferences").wait(for: .runningForeground, timeout: timeout))
    }

    private func showAndCancelVoicePermissionReminder(duckAI: Bool, isVoiceChat: Bool) {
        prepareVoiceSearchWithDeniedMicrophone()
        openEmptyVoiceSearchInput(duckAI: duckAI)
        tap(element(isVoiceChat ? "AIChat.Toolbar.Button.Submit" : "Browser.OmniBar.Button.VoiceSearch"))
        assertVoicePermissionReminder(isVoiceChat: isVoiceChat)

        tap(element("SitePermissions.Reminder.Cancel"))
        XCTAssertTrue(element("SitePermissions.Reminder").waitForNonExistence(timeout: timeout))
        XCTAssertTrue(element("Browser.OmniBar.Button.VoiceSearch").waitForHittable(timeout: timeout))
        assertNoPermissionPrompt()
    }

    private func prepareVoiceSearchWithDeniedMicrophone() {
        launchApp(additionalArguments: ["-ff.utiDuckAIWarnings", "false", "-ff.duckAINativeTermsOfService", "false"])
        enableDuckAIInput()
        openVoiceSearchSettings()
        XCTAssertEqual(voiceSearchSwitch.value as? String, "0")
        enablePrivateVoiceSearch()
        answerSystemAlert(for: "microphone", allow: true)
        let voiceSearchEnabled = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == '1'"), object: voiceSearchSwitch)
        XCTAssertEqual(XCTWaiter.wait(for: [voiceSearchEnabled], timeout: timeout), .completed)
        closeSettings()

        // Keep the enabled preference while arranging the same iOS denial as revoking access in Settings.
        app.terminate()
        app.resetAuthorizationStatus(for: .microphone)
        app.launchArguments.removeAll { $0 == "-clearAllDefaults" }
        app.launch()
        XCTAssertTrue(element("searchEntry").waitForHittable(timeout: timeout))
        openPermissionPage()
        request("microphone")
        tap(element("SitePermissions.Dialog.AllowOnce"))
        answerSystemAlert(for: "microphone", allow: false)
        assertResult("NotAllowedError 1")
        assertResult("tracks video=0 audio=0")
        openVoiceSearchSettings()
        XCTAssertEqual(voiceSearchSwitch.value as? String, "1")
        closeSettings()
    }

    private func enableDuckAIInput() {
        openSettings()
        let aiFeatures = app.staticTexts["AI Features"]
        scrollTo(aiFeatures)
        tap(aiFeatures)
        XCTAssertTrue(app.navigationBars["AI Features"].waitForExistence(timeout: timeout))
        let enableToggle = element("Settings.AIFeatures.EnableToggle")
        scrollTo(enableToggle)
        XCTAssertTrue(enableToggle.waitForHittable(timeout: timeout))
        if enableToggle.value as? String == "0" {
            tap(enableToggle)
        }
        XCTAssertEqual(enableToggle.value as? String, "1")
        let searchAndDuckAI = element("Settings.AIFeatures.Picker.SearchAndDuckAI")
        scrollTo(searchAndDuckAI)
        tap(searchAndDuckAI)
        closeSettings()
        tap(element("searchEntry"))
        XCTAssertTrue(element("AddressBar.Button.DuckAI").waitForHittable(timeout: timeout))
        tap(element("UnifiedToggleInput.Button.Dismiss"))
    }

    private func openVoiceSearchSettings() {
        openSettings()
        let accessibility = app.buttons.matching(identifier: "Accessibility").firstMatch
        // Use overlapping viewports: a full-screen swipe can jump past this row near the top of Main Settings.
        for _ in 0..<12 {
            if accessibility.exists && accessibility.isHittable && app.frame.contains(accessibility.frame) { break }
            app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.75))
                .press(forDuration: 0.1, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)))
        }
        tap(accessibility)
        XCTAssertTrue(app.navigationBars["Accessibility"].waitForExistence(timeout: timeout))
        XCTAssertTrue(app.staticTexts["Private Voice Search"].exists)
        XCTAssertTrue(voiceSearchSwitch.waitForHittable(timeout: timeout))
    }

    private func enablePrivateVoiceSearch() {
        let row = app.cells.containing(.staticText, identifier: "Private Voice Search").firstMatch
        XCTAssertTrue(row.waitForHittable(timeout: timeout), app.debugDescription)
        let toggle = row.switches.firstMatch
        XCTAssertTrue(toggle.waitForHittable(timeout: timeout), row.debugDescription)
        XCTAssertTrue(["0", "1"].contains(toggle.value as? String ?? ""), toggle.debugDescription)
        // SwiftUI exposes a nested switch whose frame iOS 26 reports away from the drawn toggle,
        // so tap the trailing edge of the row's switch instead.
        let switchControl = toggle.coordinate(withNormalizedOffset: CGVector(dx: 0.9, dy: 0.5))
        if toggle.value as? String == "1" {
            switchControl.tap()
            XCTAssertEqual(toggle.value as? String, "0")
        }
        switchControl.tap()
    }

    private var voiceSearchSwitch: XCUIElement {
        // The labeled row also has the switch trait, but only its nested control handles taps.
        app.switches["Private Voice Search"].switches.firstMatch
    }

    private func openEmptyVoiceSearchInput(duckAI: Bool) {
        tap(element("searchEntry"))
        tap(element("Browser.OmniBar.Button.ClearText"))
        tap(element(duckAI ? "AddressBar.Button.DuckAI" : "AddressBar.Button.Search"))
        let placeholder = duckAI ? "Ask anything privately" : "Search or enter address"
        XCTAssertTrue(app.staticTexts[placeholder].waitForExistence(timeout: timeout))
        XCTAssertTrue(element("Browser.OmniBar.Button.VoiceSearch").waitForHittable(timeout: timeout))
    }

    private func assertVoicePermissionReminder(isVoiceChat: Bool) {
        XCTAssertTrue(element("SitePermissions.Reminder").waitForExistence(timeout: timeout))
        XCTAssertEqual(element("SitePermissions.Reminder.Title").label, "DuckDuckGo needs to access your microphone")
        let body = isVoiceChat
            ? "Microphone permissions are needed if you want to use Voice Chat in Duck.ai."
            : "Microphone permissions are needed if you want to use our Private Voice Search."
        XCTAssertTrue(app.staticTexts[body].exists)
        XCTAssertEqual(element("SitePermissions.Reminder.ChangePermissions").label, "Change Permissions")
        XCTAssertEqual(element("SitePermissions.Reminder.Cancel").label, "Cancel")
        if isVoiceChat {
            XCTAssertFalse(element("SitePermissions.Reminder.HideVoiceSearch").exists)
        } else {
            XCTAssertEqual(element("SitePermissions.Reminder.HideVoiceSearch").label, "Hide Voice Search")
        }
        assertNoPermissionPrompt()
    }

    private func launchApp(seedPermissions: String? = nil, additionalArguments: [String] = []) {
        app.launchArguments = [
            "-clearAllDefaults", "isRunningUITests",
            "-isOnboardingCompleted", "true",
            "-ff.floatingUIiOS26", "true",
            "-ff.floatingUIiOS27", "true",
            // These tests don't cover the keyboard; keep the New Tab page's launch keyboard from covering the toolbar.
            "-com.duckduckgo.ios.keyboard.newtab", "<false/>",
            "-AppleLanguages", "(en)", "-AppleLocale", "en_GB"
        ]
        if ProcessInfo.processInfo.environment["INTERNAL_USER_MODE"] == "true" {
            app.launchArguments += ["-isInternalUser", "true"]
        }
        if let seedPermissions {
            app.launchArguments += ["-sitePermissionsTestSeed", seedPermissions]
        }
        app.launchArguments += additionalArguments
        app.launchEnvironment = [
            "UITEST_MODE": "1", "BASE_URL": "http://127.0.0.1:\(port)", "PIXEL_BASE_URL": "http://127.0.0.1:\(port)"
        ]
        app.launch()
        XCTAssertTrue(element("searchEntry").waitForHittable(timeout: timeout))
    }

    private func openPermissionPage(host: String = "127.0.0.1", path: String = "/camera") {
        tap(element("searchEntry"))
        let searchField = app.textFields.matching(identifier: "searchEntry").firstMatch
        XCTAssertTrue(searchField.waitForHittable(timeout: timeout))
        searchField.typeText("http://\(host):\(port)\(path)\r")
        XCTAssertTrue(app.staticTexts["Permissions fixture"].waitForExistence(timeout: timeout), app.debugDescription)
        assertResult("ready")
    }

    private func reloadPermissionPage() {
        tap(app.webViews.buttons["Reload fixture"])
        assertResult("ready")
    }

    private func openSVGPermissionPage(path: String) {
        openPermissionPage(path: path)
        assertResult("SVG ready")
    }

    private func assertSVGSavedDenialsAreReused(path: String) {
        launchApp(seedPermissions: "{ \"127.0.0.1\" = { camera = deny; geolocation = deny; }; }")
        openSVGPermissionPage(path: path)

        for requestNumber in 1...2 {
            request("location")
            assertResult("location error \(requestNumber) 1")
            assertNoPermissionPrompt()
            request("camera")
            assertResult("NotAllowedError \(requestNumber)")
            assertResult("tracks video=0 audio=0")
            assertNoPermissionPrompt()
        }
    }

    private func assertSVGCustomPermissionFlows(path: String) throws {
        try simulateLocation(latitude: 37.3317, longitude: -122.0301)
        launchApp()
        openSVGPermissionPage(path: path)
        request("location")
        assertSiteDialog(permission: "location")
        tap(element("SitePermissions.Dialog.AllowWhileUsingSite"))
        answerSystemAlert(for: "location", allow: true)
        try assertLocationResult("location success 1", latitude: 37.3317, longitude: -122.0301)
        request("location")
        try assertLocationResult("location success 2", latitude: 37.3317, longitude: -122.0301)
        assertNoPermissionPrompt()

        request("camera")
        assertSiteDialog(permission: "camera")
        tap(element("SitePermissions.Dialog.AllowOnce"))
        answerSystemAlert(for: "camera", allow: true)
        assertResult("success 1")
        assertResult("tracks video=1 audio=0")
        assertNoPermissionPrompt()
    }

    private func openPermissionsSheetAfterSystemDenial(of permission: String, expectedError: String) {
        launchApp()
        openPermissionPage()
        request(permission)
        tap(element("SitePermissions.Dialog.AllowOnce"))
        answerSystemAlert(for: permission, allow: false)
        assertResult(expectedError)
        reloadPermissionPage()

        request(permission)
        tap(element("SitePermissions.Dialog.AllowWhileUsingSite"))
        dismissReminder(for: permission)
        assertResult(expectedError)
        openPermissionsSheet()
    }

    private func openNewPermissionTab(fireMode: Bool, path: String = "/camera") {
        let tabSwitcher = element("Browser.Toolbar.Button.TabSwitcher")
        XCTAssertTrue(tabSwitcher.waitForHittable(timeout: timeout), app.debugDescription)
        tabSwitcher.press(forDuration: 0.8)
        tap(app.buttons[fireMode ? "New Fire Tab" : "New Tab"])
        openPermissionPage(path: path)
    }

    private func assertReloadCaptionAfterResettingPermission(_ permission: String, row: String) {
        launchApp()
        openPermissionPage()
        let deniedResult = permission == "location" ? "location error 1 1" : "NotAllowedError 1"
        request(permission)
        assertSiteDialog(permission: permission)
        tap(element("SitePermissions.Dialog.NeverAllow"))
        assertResult(deniedResult)

        reloadPermissionPage()
        request(permission)
        assertResult(deniedResult)
        assertNoPermissionPrompt()
        openPermissionsSheet()
        let caption = element("SitePermissions.Sheet.ReloadCaption")
        XCTAssertFalse(caption.exists)
        assertSheetDecision(row, contains: "Never Allow")
        tap(element("SitePermissions.Sheet.\(row)"))
        tap(app.buttons["Never Allow"])
        XCTAssertFalse(caption.exists)

        tap(element("SitePermissions.Sheet.\(row)"))
        tap(app.buttons["Ask Each Time"])
        assertSheetDecision(row, contains: "Ask Each Time")
        XCTAssertTrue(caption.waitForHittable(timeout: timeout))
        XCTAssertEqual(caption.label, "Reload the page for changes to take effect.")
        tap(element("SitePermissions.Sheet.Close"))
        // Changing the saved choice does not automatically retry the old request.
        assertResult(deniedResult)
        assertNoPermissionPrompt()

        reloadPermissionPage()
        openPermissionsSheet()
        assertSheetDecision(row, contains: "Ask Each Time")
        XCTAssertFalse(caption.exists)
        tap(element("SitePermissions.Sheet.Close"))
        request(permission)
        assertSiteDialog(permission: permission)
        tap(element("SitePermissions.Dialog.NeverAllow"))
        assertResult(deniedResult)
        assertResult("tracks video=0 audio=0")
    }

    private func assertCombinedMediaFailsAfterSystemDenial(of deniedPermission: String) {
        let allowedPermission = deniedPermission == "camera" ? "microphone" : "camera"
        launchApp()
        openPermissionPage()
        request("camera and microphone")
        assertSiteDialog(permission: "camera and microphone")
        tap(element("SitePermissions.Dialog.AllowWhileUsingSite"))
        answerSystemAlert(for: "camera", allow: deniedPermission != "camera")
        // The toast hides after 3 seconds, so look for it before waiting for the system alert to dismiss.
        answerSystemAlert(for: "microphone", allow: deniedPermission != "microphone", waitForDismissal: false)
        XCTAssertTrue(element("SitePermissions.Toast").staticTexts[
            "DuckDuckGo couldn’t give \(deniedPermission) access to this site"].waitForExistence(timeout: timeout))
        XCTAssertTrue(springboard.alerts.firstMatch.waitForNonExistence(timeout: timeout))
        assertResult("NotAllowedError 1")
        assertResult("tracks video=0 audio=0")
        reloadPermissionPage()

        request("camera and microphone")
        dismissReminder(for: deniedPermission)
        assertResult("NotAllowedError 1")
        assertResult("tracks video=0 audio=0")
        openPermissionsSheet()
        assertSheetDecision("Camera", contains: "Always Allow")
        assertSheetDecision("Microphone", contains: "Always Allow")
        tap(element("SitePermissions.Sheet.Close"))
        request(allowedPermission)
        assertResult("success 2")
        assertResult(allowedPermission == "camera" ? "tracks video=1 audio=0" : "tracks video=0 audio=1")
        assertNoPermissionPrompt()
    }

    private func request(_ permission: String) {
        tap(app.webViews.buttons["Request \(permission)"])
    }

    private func queryLocationPermission() {
        tap(app.webViews.buttons["Query location permission"])
    }

    private func assertLocationAllowOnceLastsUntilNewDocument(fireMode: Bool) throws {
        try simulateLocation(latitude: 37.3317, longitude: -122.0301)
        launchApp(additionalArguments: ["-ff.fireMode", String(fireMode)])
        if fireMode {
            openNewPermissionTab(fireMode: true, path: "/history")
        } else {
            openPermissionPage(path: "/history")
        }
        request("location")
        assertSiteDialog(permission: "location", fireMode: fireMode)
        tap(element("SitePermissions.Dialog.AllowOnce"))
        answerSystemAlert(for: "location", allow: true)
        try assertLocationResult("location success 1", latitude: 37.3317, longitude: -122.0301)

        // Each one-shot completes before the next request; no active capture keeps the grant alive.
        request("location")
        try assertLocationResult("location success 2", latitude: 37.3317, longitude: -122.0301)
        assertNoPermissionPrompt()
        tap(app.webViews.buttons["Change hash"])
        assertResult("history hash")
        request("location")
        try assertLocationResult("location success 3", latitude: 37.3317, longitude: -122.0301)
        assertNoPermissionPrompt()
        tap(app.webViews.buttons["Push history state"])
        assertResult("history pushState")
        request("location")
        try assertLocationResult("location success 4", latitude: 37.3317, longitude: -122.0301)
        assertNoPermissionPrompt()
        tap(app.webViews.buttons["Watch location"])
        try assertLocationResult("watch success", latitude: 37.3317, longitude: -122.0301)
        assertNoPermissionPrompt()
        try assertLocationResult("watch success", latitude: 51.5007, longitude: -0.1246)
        assertNoPermissionPrompt()
        openPermissionSettings()
        XCTAssertFalse(element("Settings.SitePermissions.Site.127.0.0.1").exists)
        closeSettings()

        reloadPermissionPage()
        request("location")
        assertSiteDialog(permission: "location", fireMode: fireMode)
        tap(element("SitePermissions.Dialog.AllowOnce"))
        try assertLocationResult("location success 1", latitude: 37.3317, longitude: -122.0301)

        tap(app.webViews.links["Leave document"])
        assertResult("Next permissions document")
        assertResult("location ready")
        request("location")
        assertSiteDialog(permission: "location", fireMode: fireMode)
        tap(element("SitePermissions.Dialog.AllowOnce"))
        try assertLocationResult("location success 1", latitude: 37.3317, longitude: -122.0301)

        tap(element("Browser.Toolbar.Button.Back"))
        assertResult("Original permissions document")
        request("location")
        assertSiteDialog(permission: "location", fireMode: fireMode)
        tap(element("SitePermissions.Dialog.NeverAllow"))
        // Back may restore the old counter or load a fresh document; both must complete the denial.
        let denied = app.webViews.staticTexts.matching(NSPredicate(format: "label MATCHES %@", "location error [0-9]+ 1")).firstMatch
        XCTAssertTrue(denied.waitForExistence(timeout: timeout), app.debugDescription)
        assertNoPermissionPrompt()
    }

    private func assertIframeIsDeniedWithoutSiteOrSystemPrompt(path: String,
                                                               button: String = "Frame location",
                                                               result: String = "Frame result: error 1") {
        launchApp()
        openPermissionPage(path: path)
        assertResult("Frame result: ready")
        tap(app.webViews.buttons[button])
        assertResult(result)
        // Authorization is reset in setUp, so a native request would still show the iOS alert.
        XCTAssertFalse(element("SitePermissions.Dialog").waitForExistence(timeout: 2))
        XCTAssertFalse(springboard.alerts.firstMatch.waitForExistence(timeout: 2))
        assertNoPermissionPrompt()
    }

    private func simulateLocation(latitude: Double, longitude: Double) throws {
        guard #available(iOS 16.4, *) else {
            throw XCTSkip("Deterministic device location requires iOS 16.4 or later")
        }
        let originalLocation = XCUIDevice.shared.location
        addTeardownBlock { XCUIDevice.shared.location = originalLocation }
        XCUIDevice.shared.location = XCUILocation(location: CLLocation(latitude: latitude, longitude: longitude))
    }

    /// Sends fixes until the page shows `result` followed by these coordinates. Requests ask for a fresh fix
    /// (maximumAge: 0), so a fix sent before native acquisition starts doesn't count, and the simulator sends
    /// a new fix only when the location moves. A nudge smaller than the page's rounding keeps fixes coming,
    /// however long a tap takes to reach the page.
    private func assertLocationResult(_ result: String, latitude: Double, longitude: Double,
                                      file: StaticString = #filePath, line: UInt = #line) throws {
        try simulateLocation(latitude: latitude, longitude: longitude)
        guard #available(iOS 16.4, *) else { return }
        let expected = "\(result) \(String(format: "%.4f,%.4f", latitude, longitude))"
        let deadline = Date().addingTimeInterval(timeout)
        var nudge = 0.0
        while !app.webViews.staticTexts[expected].waitForExistence(timeout: 1) {
            guard Date() < deadline else {
                XCTFail("Missing \(expected)\n\(app.debugDescription)", file: file, line: line)
                return
            }
            nudge = nudge == 0 ? 0.000_01 : 0
            XCUIDevice.shared.location = XCUILocation(location: CLLocation(latitude: latitude + nudge, longitude: longitude))
        }
    }

    private func assertResult(_ result: String, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(app.webViews.staticTexts[result].waitForExistence(timeout: timeout), app.debugDescription, file: file, line: line)
    }

    private func assertSiteDialog(permission: String = "camera", fireMode: Bool = false,
                                  file: StaticString = #filePath, line: UInt = #line) {
        let dialog = element("SitePermissions.Dialog")
        XCTAssertTrue(dialog.waitForExistence(timeout: timeout), file: file, line: line)
        XCTAssertEqual(element("SitePermissions.Dialog.Title").label, "“127.0.0.1” website wants to access your \(permission)",
                       file: file, line: line)
        let expectedActions = fireMode
            ? [("AllowOnce", "Allow Once"), ("NeverAllow", "Deny")]
            : [("AllowOnce", "Allow Once"), ("AllowWhileUsingSite", "Allow While Using Site"), ("NeverAllow", "Never Allow")]
        XCTAssertEqual(dialog.buttons.count, expectedActions.count, file: file, line: line)
        for (identifier, label) in expectedActions {
            let button = dialog.buttons.matching(identifier: "SitePermissions.Dialog.\(identifier)").firstMatch
            XCTAssertTrue(button.exists, file: file, line: line)
            XCTAssertEqual(button.label, label, file: file, line: line)
        }
        assertNoSystemAlert(file: file, line: line)
    }

    private func dismissSiteDialog() {
        // The side scrim avoids the floating browser controls above the tab.
        let backdrop = element("SitePermissions.Dialog").coordinate(withNormalizedOffset: CGVector(dx: 0.05, dy: 0.5))
        backdrop.tap()
        XCTAssertTrue(element("SitePermissions.Dialog").waitForNonExistence(timeout: timeout))
    }

    private func answerSystemAlert(for permission: String, allow: Bool, waitForDismissal: Bool = true) {
        // Match the permission so consecutive camera/microphone prompts do not share an element query.
        let systemAlert = springboard.alerts.containing(NSPredicate(format: "label CONTAINS[c] %@", permission)).firstMatch
        XCTAssertTrue(systemAlert.waitForExistence(timeout: timeout), springboard.debugDescription)
        let allowLabels = permission == "location" ? ["Allow While Using App", "Allow While Using the App"] : ["Allow", "OK"]
        let button = systemAlert.buttons.matching(NSPredicate(
            format: "label IN %@", allow ? allowLabels : Self.dontAllowLabels)).firstMatch
        tap(button)
        if waitForDismissal {
            XCTAssertTrue(systemAlert.waitForNonExistence(timeout: timeout))
        }
    }

    private func dismissReminder(for permission: String) {
        XCTAssertTrue(element("SitePermissions.Reminder").waitForExistence(timeout: timeout))
        XCTAssertEqual(element("SitePermissions.Reminder.Title").label, "DuckDuckGo needs to access your \(permission)")
        XCTAssertTrue(element("SitePermissions.Reminder.ChangePermissions").exists)
        assertNoSystemAlert()
        tap(element("SitePermissions.Reminder.Cancel"))
    }

    private func assertSheetDecision(_ permission: String, contains value: String,
                                     file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue((element("SitePermissions.Sheet.\(permission)").value as? String)?.contains(value) == true,
                      app.debugDescription, file: file, line: line)
    }

    private func assertSheetMenu(_ permission: String, options: [String], selected: String, choosing choice: String,
                                 file: StaticString = #filePath, line: UInt = #line) {
        let row = element("SitePermissions.Sheet.\(permission)")
        XCTAssertEqual(row.label, permission == "Geolocation" ? "Location" : permission, file: file, line: line)
        XCTAssertEqual(row.value as? String, selected, file: file, line: line)
        tap(row, file: file, line: line)
        // SwiftUI's native picker presents its actions as buttons in a collection view.
        let menu = app.collectionViews.containing(.button, identifier: selected).firstMatch
        XCTAssertTrue(menu.waitForExistence(timeout: timeout), app.debugDescription, file: file, line: line)
        let actions = menu.buttons.allElementsBoundByIndex
        XCTAssertEqual(actions.map(\.label).sorted(), options.sorted(), app.debugDescription, file: file, line: line)
        for action in actions {
            XCTAssertEqual(action.isSelected, action.label == selected, file: file, line: line)
        }
        tap(menu.buttons[choice], file: file, line: line)
        XCTAssertEqual(row.value as? String, choice, file: file, line: line)
    }

    private func setGlobalDefault(_ permission: String, decision: String) {
        // SwiftUI exposes a row-wide button, but only the trailing Menu label accepts taps.
        let menu = element("Settings.SitePermissions.Global.\(permission)").buttons.firstMatch
        XCTAssertTrue(menu.waitForExistence(timeout: timeout))
        menu.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        // System menu options expose their labels without the SwiftUI identifiers on iOS 27.
        tap(app.buttons[decision == "deny" ? "Never Allow" : "Ask Each Time"])
    }

    private func denyWebKitPrompt(for permission: String) {
        let alert = app.alerts.containing(NSPredicate(format: "label CONTAINS[c] %@", "127.0.0.1")).firstMatch
        XCTAssertTrue(alert.waitForExistence(timeout: timeout), app.debugDescription)
        for name in permission.components(separatedBy: " and ") {
            XCTAssertTrue(alert.staticTexts.containing(NSPredicate(format: "label CONTAINS[c] %@", name)).firstMatch.exists)
        }
        XCTAssertFalse(element("SitePermissions.Dialog").exists)
        tap(alert.buttons.matching(NSPredicate(format: "label IN %@", Self.dontAllowLabels)).firstMatch)
    }

    private func assertNoSystemAlert(file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertFalse(springboard.alerts.firstMatch.exists, file: file, line: line)
    }

    private func assertNoPermissionPrompt(file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertFalse(element("SitePermissions.Dialog").exists, file: file, line: line)
        XCTAssertFalse(app.alerts.firstMatch.exists, file: file, line: line)
        assertNoSystemAlert(file: file, line: line)
    }

    private func openMenu() {
        tap(element("Browser.Toolbar.Button.Menu"))
        XCTAssertTrue(app.buttons["Settings"].waitForExistence(timeout: timeout))
    }

    private func openPermissionsSheet() {
        openMenu()
        tap(element("BrowsingMenu.SitePermissions"))
        XCTAssertTrue(element("SitePermissions.Sheet").waitForExistence(timeout: timeout))
        XCTAssertEqual(element("SitePermissions.Sheet.Title").label, "Permissions for “127.0.0.1”")
    }

    private func openSettings() {
        openMenu()
        tap(app.buttons["Settings"])
        XCTAssertTrue(app.navigationBars["Settings"].waitForExistence(timeout: timeout))
    }

    private func assertIOS15UsesLegacyPermissions(fireMode: Bool) throws {
        if #available(iOS 16.0, *) {
            throw XCTSkip("Legacy permissions require iOS 15")
        }
        launchApp(seedPermissions: "{ \"127.0.0.1\" = { camera = ask; }; }",
                  additionalArguments: ["-ff.fireMode", String(fireMode)])
        if fireMode {
            openNewPermissionTab(fireMode: true)
        } else {
            openPermissionPage()
        }
        request("camera")
        denyWebKitPrompt(for: "camera")
        assertResult("NotAllowedError 1")
        openMenu()
        XCTAssertFalse(element("BrowsingMenu.SitePermissions").exists)
        XCTAssertFalse(element("SitePermissions.Sheet").exists)
        assertSitePermissionSettingsHidden()
    }

    private func assertSitePermissionSettingsHidden() {
        tap(app.buttons["Settings"])
        XCTAssertTrue(app.navigationBars["Settings"].waitForExistence(timeout: timeout))
        // Settings uses lazy list cells; inspect each viewport instead of only the initial screen.
        for _ in 0..<6 {
            XCTAssertFalse(element("Settings.SitePermissions").exists)
            app.swipeUp()
        }
        XCTAssertFalse(element("Settings.SitePermissions").exists)
    }

    private func openPermissionSettings() {
        openSettings()
        let entry = element("Settings.SitePermissions")
        scrollTo(entry)
        tap(entry)
        XCTAssertTrue(element("Settings.SitePermissions.Global.camera").waitForExistence(timeout: timeout))
    }

    private func scrollTo(_ element: XCUIElement) {
        for _ in 0..<6 {
            // A clipped row can be hittable even when its tap target is offscreen.
            if element.isHittable && app.frame.contains(element.frame) { return }
            app.swipeUp()
        }
    }

    private func closeSettings() {
        tap(app.navigationBars.buttons["Settings"])
        tap(app.buttons["Settings.Button.Done"])
        XCTAssertTrue(element("searchEntry").waitForHittable(timeout: timeout))
    }

    private func element(_ identifier: String) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: identifier).firstMatch
    }

    private func tap(_ element: XCUIElement, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(element.waitForHittable(timeout: timeout), app.debugDescription, file: file, line: line)
        element.tap()
    }

    private static let dontAllowLabels = ["Don’t Allow", "Don't Allow"]

    private static let permissionsHTML = """
    <!doctype html>
    <html lang="en">
    <head><meta name="viewport" content="width=device-width, initial-scale=1"><title>Permissions fixture</title></head>
    <body>
      <h1>Permissions fixture</h1>
      <button onclick="requestMedia({video: true})">Request camera</button>
      <button onclick="requestMedia({audio: true})">Request microphone</button>
      <button onclick="requestMedia({video: true, audio: true})">Request camera and microphone</button>
      <button onclick="requestLocation()">Request location</button>
      <button onclick="watchLocation()">Watch location</button>
      <button onclick="queryLocationPermission()">Query location permission</button>
      <button onclick="watchAndClearLocation()">Watch and clear location</button>
      <button onclick="queryLocation()">Query location</button>
      <button onclick="document.getElementById('result').textContent = 'reloading'; location.reload()">Reload fixture</button>
      <p id="result" role="status">ready</p>
      <p id="tracks" role="status">tracks video=0 audio=0</p>
      <p id="liveTracks" role="status">live video=0 audio=0</p>
      <p id="locationResult" role="status">location ready</p>
      <p id="watchResult" role="status">watch ready</p>
      <p id="permissionResult" role="status">permission ready</p>
      <script>
        let requestCount = 0;
        let locationRequestCount = 0;
        const streams = [];
        async function requestMedia(constraints) {
          const count = ++requestCount;
          const result = document.getElementById('result');
          const tracks = document.getElementById('tracks');
          tracks.textContent = 'tracks video=0 audio=0';
          result.textContent = 'pending ' + count;
          try {
            const stream = await navigator.mediaDevices.getUserMedia(constraints);
            // Keep capture active for same-page Allow Once reuse; reload ends these streams.
            streams.push(stream);
            stream.getTracks().forEach(track => track.addEventListener('ended', updateLiveTracks));
            updateLiveTracks();
            tracks.textContent = 'tracks video=' + stream.getVideoTracks().length + ' audio=' + stream.getAudioTracks().length;
            result.textContent = 'success ' + count;
          } catch (error) {
            result.textContent = error.name + ' ' + count;
          }
        }
        function updateLiveTracks() {
          const live = streams.flatMap(stream => stream.getTracks()).filter(track => track.readyState === 'live');
          document.getElementById('liveTracks').textContent = 'live video=' + live.filter(track => track.kind === 'video').length
            + ' audio=' + live.filter(track => track.kind === 'audio').length;
        }
        function coordinates(position) {
          return position.coords.latitude.toFixed(4) + ',' + position.coords.longitude.toFixed(4);
        }
        function requestLocation() {
          const count = ++locationRequestCount;
          const result = document.getElementById('locationResult');
          result.textContent = 'location pending ' + count;
          navigator.geolocation.getCurrentPosition(
            position => result.textContent = 'location success ' + count + ' ' + coordinates(position),
            error => result.textContent = 'location error ' + count + ' ' + error.code,
            {maximumAge: 0, enableHighAccuracy: true});
        }
        function watchLocation() {
          const result = document.getElementById('watchResult');
          result.textContent = 'watch pending';
          navigator.geolocation.watchPosition(
            position => result.textContent = 'watch success ' + coordinates(position),
            error => result.textContent = 'watch error ' + error.code,
            {maximumAge: 0, enableHighAccuracy: true});
        }
        async function queryLocationPermission() {
          const result = document.getElementById('permissionResult');
          const status = await navigator.permissions.query({name: 'geolocation'});
          result.textContent = 'permission ' + status.state;
          status.onchange = () => result.textContent = 'permission ' + status.state;
        }
        function watchAndClearLocation() {
          const result = document.getElementById('watchResult');
          const watchID = navigator.geolocation.watchPosition(
            position => result.textContent = 'watch success ' + coordinates(position),
            error => result.textContent = 'watch error ' + error.code);
          navigator.geolocation.clearWatch(watchID);
          result.textContent = 'watch cleared';
        }
        // Keep the status so that its change events keep updating the page.
        let permissionStatus;
        async function queryLocation() {
          const result = document.getElementById('permissionResult');
          permissionStatus = await navigator.permissions.query({name: 'geolocation'});
          result.textContent = 'permission ' + permissionStatus.state;
          permissionStatus.onchange = () => result.textContent = 'permission change ' + permissionStatus.state;
        }
      </script>
    </body>
    </html>
    """

    private static let historyHTML = permissionsHTML.replacingOccurrences(of: "<h1>Permissions fixture</h1>", with: """
      <h1>Permissions fixture</h1>
      <button onclick="location.hash = 'same-document';
        document.getElementById('historyResult').textContent = 'history hash'">Change hash</button>
      <button onclick="history.pushState({}, '', '?history=same-document#same-document');
        document.getElementById('historyResult').textContent = 'history pushState'">Push history state</button>
      <a href="/history-next">Leave document</a>
      <p id="documentResult" role="status"></p>
      <p id="historyResult" role="status">history ready</p>
      <script>
        document.getElementById('documentResult').textContent = location.pathname === '/history-next'
          ? 'Next permissions document' : 'Original permissions document';
      </script>
    """)

    private static let permissionsSVG = """
    <svg xmlns="http://www.w3.org/2000/svg" width="100%" height="100%" viewBox="0 0 400 700" preserveAspectRatio="xMinYMin meet">
      <foreignObject width="400" height="700">
        <body xmlns="http://www.w3.org/1999/xhtml" style="font:18px sans-serif; margin:12px">
          <h1>Permissions fixture</h1>
          <p role="status">SVG ready</p>
          <button style="font:inherit" onclick="requestMedia()">Request camera</button>
          <button style="font:inherit" onclick="requestLocation()">Request location</button>
          <p id="result" role="status">ready</p>
          <p id="tracks" role="status">tracks video=0 audio=0</p>
          <p id="locationResult" role="status">location ready</p>
        </body>
      </foreignObject>
      <script><![CDATA[
        let mediaRequestCount = 0;
        let locationRequestCount = 0;
        async function requestMedia() {
          const requestNumber = ++mediaRequestCount;
          const result = document.getElementById('result');
          result.textContent = 'pending ' + requestNumber;
          try {
            const stream = await navigator.mediaDevices.getUserMedia({video: true});
            document.getElementById('tracks').textContent = 'tracks video=' + stream.getVideoTracks().length + ' audio=0';
            result.textContent = 'success ' + requestNumber;
            stream.getTracks().forEach(track => track.stop());
          } catch (error) {
            result.textContent = error.name + ' ' + requestNumber;
          }
        }
        function requestLocation() {
          const requestNumber = ++locationRequestCount;
          const result = document.getElementById('locationResult');
          result.textContent = 'location pending ' + requestNumber;
          navigator.geolocation.getCurrentPosition(
            position => result.textContent = 'location success ' + requestNumber + ' '
              + position.coords.latitude.toFixed(4) + ',' + position.coords.longitude.toFixed(4),
            error => result.textContent = 'location error ' + requestNumber + ' ' + error.code,
            {maximumAge: 0, enableHighAccuracy: true});
        }
      ]]></script>
    </svg>
    """

    private static let svgFrameHTML = """
    <!doctype html>
    <html lang="en">
    <head><meta name="viewport" content="width=device-width, initial-scale=1"><title>SVG frame host</title></head>
    <body style="margin:0">
      <iframe src="/permissions.svg" allow="geolocation; camera" sandbox="allow-scripts allow-same-origin"
        title="SVG permissions" style="border:0; width:100%; height:700px"></iframe>
    </body>
    </html>
    """

    private static func iframeHTML(src: String, allow: String = "geolocation", sandbox: String? = nil) -> String {
        let sandboxAttribute = sandbox.map { " sandbox=\"\($0)\"" } ?? ""
        return """
        <!doctype html>
        <html lang="en">
        <head><meta name="viewport" content="width=device-width, initial-scale=1"><title>Permissions fixture</title></head>
        <body>
          <h1>Permissions fixture</h1>
          <p role="status">ready</p>
          <iframe src="\(src)" allow="\(allow)"\(sandboxAttribute)></iframe>
        </body>
        </html>
        """
    }

    private static let geolocationFrameHTML = """
    <!doctype html>
    <html lang="en">
    <body>
      <button onclick="requestFrameLocation()">Frame location</button>
      <p id="frameResult" role="status">Frame result: ready</p>
      <script>
        function requestFrameLocation() {
          const result = document.getElementById('frameResult');
          result.textContent = 'Frame result: pending';
          navigator.geolocation.getCurrentPosition(
            position => result.textContent = 'Frame result: success '
              + position.coords.latitude.toFixed(4) + ',' + position.coords.longitude.toFixed(4),
            error => result.textContent = 'Frame result: error ' + error.code,
            {maximumAge: 0});
        }
      </script>
    </body>
    </html>
    """

    /// A script-created iframe stays on about:blank: it shares this page's origin but has no URL of its own.
    private static let blankFrameHTML = """
    <!doctype html>
    <html lang="en">
    <head><meta name="viewport" content="width=device-width, initial-scale=1"><title>Permissions fixture</title></head>
    <body>
      <h1>Permissions fixture</h1>
      <p role="status">ready</p>
      <button onclick="requestFrameLocation()">Frame location</button>
      <p id="frameResult" role="status">Frame result: ready</p>
      <script>
        const blankFrame = document.body.appendChild(document.createElement('iframe'));
        function requestFrameLocation() {
          const result = document.getElementById('frameResult');
          result.textContent = 'Frame result: pending';
          blankFrame.contentWindow.navigator.geolocation.getCurrentPosition(
            () => result.textContent = 'Frame result: success',
            error => result.textContent = 'Frame result: error ' + error.code,
            {maximumAge: 0});
        }
      </script>
    </body>
    </html>
    """

    private static let cameraFrameHTML = """
    <!doctype html>
    <html lang="en">
    <body>
      <button onclick="requestFrameCamera()">Frame camera</button>
      <p id="frameResult" role="status">Frame result: ready</p>
      <script>
        async function requestFrameCamera() {
          const result = document.getElementById('frameResult');
          result.textContent = 'Frame result: pending';
          try {
            const stream = await navigator.mediaDevices.getUserMedia({video: true});
            result.textContent = 'Frame result: success video=' + stream.getVideoTracks().length;
          } catch (error) {
            result.textContent = 'Frame result: ' + error.name;
          }
        }
      </script>
    </body>
    </html>
    """

    /// Makes the next promise built by `then` resolve `true` before the request, which fakes a
    /// "delegated" result unless the delegation check ignores promises the page can build.
    private static let tamperedCameraFrameHTML = cameraFrameHTML.replacingOccurrences(
        of: "const stream = await",
        with: """
        const nativeSpecies = Object.getOwnPropertyDescriptor(Promise, Symbol.species);
                class AlwaysTrue extends Promise {
                  constructor(executor) {
                    Object.defineProperty(Promise, Symbol.species, nativeSpecies);
                    super(resolve => resolve(true));
                    executor(() => {}, () => {});
                  }
                }
                Object.defineProperty(Promise, Symbol.species, { configurable: true, get: () => AlwaysTrue });
                const stream = await
        """
    )
}
