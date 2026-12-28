//
//  DuckPlayerNativeUITests.swift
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

import XCTest
import UITestingSupport

final class DuckPlayerNativeUITests: UITestCase {

    private let videoTitle = "DuckDuckGo vs Google: 5 Reasons You Should Switch"
    private let serpURL = "https://duckduckgo.com/?q=%22DuckDuckGo+vs+Google%3A+5+Reasons+You+Should+Switch%E2%80%9D+site%3Ayoutube.com&atb=v469-1-wb&ia=web"
    private let youtubeURL = "https://www.youtube.com/results?search_query=%22DuckDuckGo+vs+Google%3A+5+Reasons+You+Should+Switch%22&sp=EgIQAQ%253D%253D"
    private let youtubeMobileDomain = "m.youtube.com"
    private let timeout = UITestTimeouts.navigation
    private let serpToggleIdentifier = "Settings.DuckPlayer.SearchResults.Toggle"
    private let youtubeModeIdentifier = "Settings.DuckPlayer.YouTubeMode"
    private let watchOnYouTubeIdentifier = "Watch on YouTube"
    private let watchInYouTubeIdentifier = "Open YouTube videos here"
    private let entryPillIdentifier = "Play this video in Duck Player"
    private let resumePillIdentifier = "Resume in Duck Player"
    private let welcomePillIdentifier = "duckPlayerWelcomePill"
    private let playerCloseIdentifier = "xmark"
    private let playerSettingsIdentifier = "DuckPlayerOpenSettings"
    private let playerChevronIdentifier = "chevron.up"

    // Bound before a video opens, so checks on the YouTube watch page don't have to search it.
    private var addressBar: XCUIElement?
    private var backButton: XCUIElement?

    private var welcomePill: XCUIElement {
        app.descendants(matching: .any).matching(identifier: welcomePillIdentifier).firstMatch
    }

    private var playerTitle: XCUIElement {
        app.staticTexts.matching(identifier: "Duck Player").firstMatch
    }

    private var playerCloseButton: XCUIElement {
        app.buttons.matching(identifier: playerCloseIdentifier).firstMatch
    }

    private var watchOnYouTubeButton: XCUIElement {
        // `matching(identifier:)` also matches labels, which YouTube's embedded player can share.
        app.buttons.matching(NSPredicate(format: "identifier == %@", watchOnYouTubeIdentifier)).firstMatch
    }

    private var playerPill: XCUIElement {
        app.descendants(matching: .any).matching(identifier: resumePillIdentifier).firstMatch
    }

    override var additionalLaunchProfile: [String: Any] {
        super.additionalLaunchProfile.merging([
            "debug.disableAnimations": true,
            "settings.keyboard.onNewTab": false,
            "featureFlags.slideToDelete": false,
            "featureFlags.adBlockingExtensionEnabledByDefault": false,
            "featureFlags.duckPlayerNativeUI": true,
            "privacyConfig.features": ["duckPlayer": "enabled"],
        ]) { _, featureValue in featureValue }
    }

    func testSerpOffOrganicResultOpensYouTube() throws {
        setNativeSerpEnabled(false)
        openSerp()
        try bindBrowserControls()
        openSerpWatchResult()
        try assertYouTubeAndCheckPillVisibility()
    }

    func testSerpOffVideosResultOpensYouTube() throws {
        setNativeSerpEnabled(false)
        openSerp()
        try bindBrowserControls()
        openSerpVideosResult()
        try assertYouTubeAndCheckPillVisibility()
    }

    func testSerpOnOrganicResultOpensDuckPlayerAndCloses() throws {
        setNativeSerpEnabled(true)
        openSerp()
        openSerpWatchResult()
        try assertPlayerVisible()
        assertWatchOnYouTubeActionVisible()
        try closePlayer()
    }

    func testSerpOnVideosResultOpensDuckPlayerAndCloses() throws {
        setNativeSerpEnabled(true)
        openSerp()
        openSerpVideosResult()
        try assertPlayerVisible()
        assertWatchOnYouTubeActionVisible()
        try closePlayer()
    }

    func testYouTubeDontShowSuppressesDuckPlayerPill() throws {
        setYouTubeMode("Don't Show")
        openYouTubeSearch()
        try bindBrowserControls()
        openYouTubeVideo()
        try assertYouTubeVideoPage()
        // The pinned “Play in Duck Player” string has no app identifier; the actual entry pill exposes this identifier.
        let pills = app.descendants(matching: .any).matching(NSPredicate(
            format: "identifier IN %@", [welcomePillIdentifier, resumePillIdentifier, entryPillIdentifier] as NSArray))
        // The app waits a second before it shows a pill, so give an unwanted one time to appear.
        XCTAssertFalse(pills.firstMatch.waitForExistence(timeout: UITestTimeouts.elementExistence),
                       "A Duck Player pill appeared although the YouTube mode is Don't Show.")
    }

    func testYouTubeLetMeChooseCanOpenAndResumeDuckPlayer() throws {
        setYouTubeMode("Let me choose")
        openYouTubeSearch()
        try bindBrowserControls()
        openYouTubeVideo()
        try assertYouTubeVideoPage()
        let welcomePillVisible = welcomePill.waitForExistence(timeout: timeout)
        XCTAssertTrue(welcomePillVisible, "Duck Player welcome pill did not appear on the YouTube page.")
        XCTAssertFalse(playerPill.exists, "The welcome pill and Duck Player resume pill should not appear together.")
        try tapControl("duckPlayerWelcomeButton")
        try assertPlayerVisible()
        XCTAssertTrue(app.switches.matching(identifier: watchInYouTubeIdentifier).firstMatch.waitForExistence(timeout: timeout))
        try closePlayer()
        try tapControl(resumePillIdentifier, from: app.descendants(matching: .any))
        try assertPlayerVisible()
        try closePlayer()
        try tapControl(resumePillIdentifier, from: app.descendants(matching: .any))
        try assertPlayerVisible()
        try closePlayer()
        try useFireButton()
        app.dismissAddressBarEditing()
        openDuckPlayerSettings()
        let youtubeMode = app.buttons[youtubeModeIdentifier]
        XCTAssertTrue(youtubeMode.waitForExistence(timeout: timeout), "YouTube mode was not exposed after Fire.")
        XCTAssertTrue(youtubeMode.wait(for: \.label, equals: "Let me choose", timeout: timeout), "Fire did not preserve the selected YouTube mode.")
        closeSettings()
        openYouTubeSearch()
        try bindBrowserControls()
        openYouTubeVideo()
        try assertYouTubeVideoPage()
        try tapControl(entryPillIdentifier)
        try assertPlayerVisible()
    }

    func testYouTubeAutoOpensDuckPlayerAndLeavesResumePill() throws {
        setYouTubeMode("Open Automatically")
        openYouTubeSearch()
        openYouTubeVideo()
        try assertPlayerVisible()
        try closePlayer()
        XCTAssertTrue(playerPill.waitForExistence(timeout: timeout))
    }

    func testYouTubeAutoDuckPlayerSettingsOpensSettings() throws {
        setYouTubeMode("Open Automatically")
        openYouTubeSearch()
        openYouTubeVideo()
        try assertPlayerVisible()
        try tapControl(playerSettingsIdentifier)
        XCTAssertTrue(app.images["SettingsDuckPlayerHero"].waitForExistence(timeout: timeout))
    }

    func testSerpWatchOnYouTubeExpandsPlayerAndOpensYouTube() throws {
        setNativeSerpEnabled(true)
        openSerp()
        try bindBrowserControls()
        openSerpWatchResult()
        try assertPlayerVisible()
        assertWatchOnYouTubeActionVisible()
        try tapControl(playerChevronIdentifier)
        XCTAssertTrue(
            watchOnYouTubeButton.wait(
                for: NSPredicate(format: "exists == false"), timeout: timeout
            ),
            "The watch-on-YouTube action remained visible after collapsing Duck Player."
        )
        try tapControl(playerChevronIdentifier)
        try tapControl(watchOnYouTubeIdentifier)
        try assertYouTubeVideoPage()
        XCTAssertFalse(app.buttons[entryPillIdentifier].exists)
    }

    func testYouTubeWatchInYouTubeOptionOpensYouTubeAndPreservesAutoSetting() throws {
        setYouTubeMode("Let me choose")
        openYouTubeSearch()
        try bindBrowserControls()
        openYouTubeVideo()
        try assertYouTubeVideoPage()
        let welcomePillVisible = welcomePill.waitForExistence(timeout: timeout)
        XCTAssertTrue(welcomePillVisible, "Duck Player welcome pill did not appear on YouTube.")
        try tapControl("duckPlayerWelcomeButton")
        try assertPlayerVisible()
        let watchInYouTubeSwitch = app.switches.matching(identifier: watchInYouTubeIdentifier).firstMatch
        XCTAssertTrue(watchInYouTubeSwitch.waitForExistence(timeout: timeout))
        try tapControl(playerChevronIdentifier)
        XCTAssertTrue(
            watchInYouTubeSwitch.wait(
                for: NSPredicate(format: "exists == false"), timeout: timeout
            ),
            "The watch-on-YouTube option remained visible after collapsing Duck Player."
        )
        try tapControl(playerChevronIdentifier)
        try tapControl(watchInYouTubeIdentifier, from: app.switches)
        try closePlayer()
        try assertYouTubeVideoPage()
        // The YouTube page is still open here, so find the menu button once.
        try openDuckPlayerSettings(from: boundControls(["Browser.Toolbar.Button.Menu"], from: app.buttons)[0])
        let youtubeMode = app.buttons[youtubeModeIdentifier]
        XCTAssertTrue(youtubeMode.wait(for: \.label, equals: "Open Automatically", timeout: timeout))
    }

    /// Waits until every control is exposed, then returns elements bound to them in the requested order.
    ///
    /// An unbound element repeats its whole query each time one of its properties is read. On YouTube that can mean
    /// searching the page's web content again, and one search can outlast the wait it belongs to.
    private func boundControls(_ identifiers: [String],
                               from query: XCUIElementQuery,
                               file: StaticString = #filePath,
                               line: UInt = #line) throws -> [XCUIElement] {
        let matches = query.matching(NSPredicate(format: "identifier IN %@", identifiers as NSArray))
        let deadline = ProcessInfo.processInfo.systemUptime + timeout
        var controls: [XCUIElement]?
        repeat {
            // A snapshot throws if the element has gone, where reading `identifier` directly would fail the test.
            let candidates = matches.allElementsBoundByAccessibilityElement.map { element in
                (identifier: (try? element.snapshot())?.identifier, element: element)
            }
            let found = identifiers.compactMap { identifier in
                candidates.first { $0.identifier == identifier }?.element
            }
            if found.count == identifiers.count {
                controls = found
            } else {
                RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.1))
            }
        } while controls == nil && ProcessInfo.processInfo.systemUptime < deadline
        return try XCTUnwrap(controls, "Controls were not all exposed: \(identifiers)", file: file, line: line)
    }

    /// Taps a control shown with YouTube content, where `tapWhenHittable` alone would repeat a slow lookup.
    private func tapControl(_ identifier: String,
                            from query: XCUIElementQuery? = nil,
                            file: StaticString = #filePath,
                            line: UInt = #line) throws {
        try boundControls([identifier], from: query ?? app.buttons, file: file, line: line)[0]
            .tapWhenHittable(in: app, file: file, line: line)
    }

    private func bindBrowserControls() throws {
        let controls = try boundControls(["searchEntry", "Browser.Toolbar.Button.Back"],
                                         from: app.browserWindow.descendants(matching: .any))
        addressBar = controls[0]
        backButton = controls[1]
    }

    private func openDuckPlayerSettings(from menuButton: XCUIElement? = nil) {
        (menuButton ?? app.buttons["Browser.Toolbar.Button.Menu"]).tapWhenHittable(in: app)
        app.buttons["Browser.Menu.Settings"].tapWhenHittable(in: app)
        app.buttons["Settings.YouTubeAdBlocking"].tapWhenHittable(in: app)
        app.buttons["Settings.DuckPlayer.Entry"].tapWhenHittable(in: app)
    }

    private func closeSettings() {
        // The system back button has the same identifier on both screens: Duck Player, then Ad Blocking.
        app.navigationBars.buttons["BackButton"].firstMatch.tapWhenHittable(in: app)
        app.navigationBars.buttons["BackButton"].firstMatch.tapWhenHittable(in: app)
        app.buttons["Settings.Button.Done"].tapWhenHittable(in: app)
    }

    private func setNativeSerpEnabled(_ enabled: Bool) {
        app.dismissAddressBarEditing()
        openDuckPlayerSettings()
        let identifiedSwitch = app.switches[serpToggleIdentifier].firstMatch
        XCTAssertTrue(identifiedSwitch.waitForExistence(timeout: timeout), "Native SERP setting toggle was not exposed.")
        let accessory = identifiedSwitch.switches[serpToggleIdentifier].firstMatch
        let toggle = accessory.exists ? accessory : identifiedSwitch
        let value = enabled ? "1" : "0"
        let initialValue = toggle.value as? String
        XCTAssertEqual(initialValue, "1", "Pinned Native SERP flows start with the setting enabled.")
        if initialValue != value {
            toggle.tapWhenHittable(in: app)
        }
        XCTAssertTrue(
            toggle.wait(for: \.value, equals: value, timeout: timeout),
            "Native SERP setting did not reach the requested value."
        )
        closeSettings()
    }

    private func setYouTubeMode(_ label: String) {
        app.dismissAddressBarEditing()
        openDuckPlayerSettings()
        let mode = app.buttons[youtubeModeIdentifier].firstMatch
        XCTAssertTrue(mode.waitForExistence(timeout: timeout), "YouTube mode picker was not exposed.")
        mode.tapWhenHittable(in: app)
        // SwiftUI's Menu exposes its system-rendered options as buttons in a collection view without app identifiers.
        // The picker itself is excluded because it has the same label when this mode is already selected.
        let option = app.collectionViews.descendants(matching: .button)
            .matching(NSPredicate(format: "label == %@ AND identifier != %@", label, youtubeModeIdentifier)).firstMatch
        XCTAssertTrue(option.waitForExistence(timeout: timeout), "YouTube mode option was not exposed in the picker menu.")
        option.tapWhenHittable(in: app)
        XCTAssertTrue(mode.wait(for: \.label, equals: label, timeout: timeout), "YouTube mode did not reach the requested value.")
        closeSettings()
    }

    private func openSerp() {
        XCTAssertTrue(app.searchEntry.waitForExistence(timeout: timeout), "Browser UI did not appear after launch.")
        app.enterSearchText("\(serpURL)\r")
        XCTAssertTrue(app.webViews.links["Videos"].waitForExistence(timeout: timeout), "Search results did not render the Videos tab.")
    }

    private func openSerpVideosResult() {
        // The external Videos tab has no app-owned accessibility identifier.
        app.webViews.links["Videos"].tapWhenHittable(in: app)
        // The Videos-only resolution filter distinguishes this external route from All results.
        XCTAssertTrue(
            app.webViews.otherElements["Any resolution"].waitForExistence(timeout: timeout),
            "The Videos results surface was not selected."
        )
        let videoResult = app.webViews.staticTexts.matching(NSPredicate(format: "label BEGINSWITH %@", videoTitle)).firstMatch
        XCTAssertTrue(videoResult.waitForExistence(timeout: timeout), "The fixture title was not present on the Videos results surface.")
        videoResult.tapWhenHittable(in: app)
    }

    private func openYouTubeSearch() {
        XCTAssertTrue(app.searchEntry.waitForExistence(timeout: timeout), "Browser UI did not appear after launch.")
        app.enterSearchText("\(youtubeURL)\r")
        let refreshButton = app.buttons["Browser.OmniBar.Button.Refresh"]
        XCTAssertTrue(refreshButton.waitForExistence(timeout: timeout), "The YouTube search page did not finish loading before refresh.")
        refreshButton.tapWhenHittable(in: app)
    }

    private func openYouTubeVideo() {
        // YouTube is external UI without app-owned identifiers; tap its title link as the pinned flow does.
        let videoResult = app.webViews.staticTexts.matching(NSPredicate(format: "label BEGINSWITH %@", videoTitle)).firstMatch
        app.webViews.firstMatch.swipeUpToReveal(videoResult, timeout: 30)

        var previousFrame = CGRect.null
        var stableSamples = 0
        let frameIsStable = NSPredicate { object, _ in
            guard let element = object as? XCUIElement else { return false }
            let frame = element.frame
            guard !frame.isEmpty else { return false }
            if frame == previousFrame {
                stableSamples += 1
            } else {
                previousFrame = frame
                stableSamples = 0
            }
            return stableSamples >= 2
        }
        XCTAssertTrue(videoResult.wait(for: frameIsStable, timeout: timeout), "The selected YouTube result did not settle after scrolling.")
        videoResult.tapWhenHittable(in: app)
    }

    private func openSerpWatchResult() {
        let resultURL = app.webViews.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", "watch?v=3ml7yeKBUhc")).firstMatch
        XCTAssertTrue(resultURL.waitForExistence(timeout: timeout))
        let titleLinks = app.webViews.staticTexts.matching(NSPredicate(format: "label BEGINSWITH %@", videoTitle)).allElementsBoundByIndex
        let titleBelowWatchURL = titleLinks
            .filter { $0.frame.minY >= resultURL.frame.maxY }
            .min { $0.frame.minY < $1.frame.minY }
        XCTAssertNotNil(titleBelowWatchURL, "Could not find the fixture title below its /watch URL, as selected by Maestro.")
        titleBelowWatchURL?.tapWhenHittable(in: app)
    }

    private func assertYouTubeAndCheckPillVisibility() throws {
        try assertYouTubeVideoPage()
        // The pinned shared flow checks mutual exclusion only when either pill is visible; neither visible is allowed.
        // One lookup finds every pill, then each match is read separately. A match that can't be read fails the test.
        let visiblePills = try app.descendants(matching: .any)
            .matching(NSPredicate(
                format: "identifier IN %@", [welcomePillIdentifier, resumePillIdentifier, entryPillIdentifier] as NSArray))
            .allElementsBoundByAccessibilityElement
            .map { try $0.snapshot().identifier }
        XCTAssertFalse(
            visiblePills.contains(welcomePillIdentifier) && visiblePills.contains { $0 != welcomePillIdentifier },
            "The welcome pill and another Duck Player pill should not appear together: \(visiblePills)"
        )
    }

    private func assertYouTubeVideoPage() throws {
        try assertYouTubeMobileDomainVisible()
        let backButton = try XCTUnwrap(backButton, "Bind the browser controls before opening the video.")
        XCTAssertTrue(
            backButton.wait(for: NSPredicate(format: "isEnabled == true"), timeout: timeout),
            "The selected YouTube result did not navigate away from its search results page."
        )
        // YouTube's embedded video player is external page content without an app-owned accessibility identifier.
        let videoPlayer = app.webViews.otherElements.matching(identifier: "YouTube Video Player").firstMatch
        XCTAssertTrue(videoPlayer.waitForExistence(timeout: timeout))
    }

    private func assertWatchOnYouTubeActionVisible() {
        XCTAssertTrue(watchOnYouTubeButton.waitForExistence(timeout: timeout))
    }

    private func assertYouTubeMobileDomainVisible() throws {
        let addressBar = try XCTUnwrap(addressBar, "Bind the browser controls before opening the video.")
        XCTAssertTrue(addressBar.waitForExistence(timeout: timeout), "Browser address bar was not visible on YouTube.")
        XCTAssertTrue(
            addressBar.wait(for: \.value, equals: youtubeMobileDomain, timeout: timeout),
            "Expected the pinned YouTube mobile domain."
        )
    }

    private func assertPlayerVisible() throws {
        XCTAssertTrue(playerTitle.waitForExistence(timeout: timeout))
        XCTAssertEqual(playerTitle.label, "Duck Player", "The visible Duck Player title did not match the pinned shared flow.")
        let controls = try boundControls([playerSettingsIdentifier, playerCloseIdentifier, playerChevronIdentifier], from: app.buttons)
        XCTAssertTrue(
            controls[0].waitForHittableInAppWindow(in: app, timeout: timeout),
            "Duck Player settings control was missing or unavailable."
        )
    }

    private func closePlayer() throws {
        try tapControl(playerCloseIdentifier)
        XCTAssertTrue(
            playerCloseButton.wait(for: NSPredicate(format: "exists == false"), timeout: timeout),
            "Duck Player remained visible after tapping its close button."
        )
    }

    private func useFireButton() throws {
        try tapControl("Browser.Toolbar.Button.Fire")
        let confirmButton = app.buttons["alert.forget-data.confirm"]
        confirmButton.tapWhenHittable(in: app)
        XCTAssertTrue(
            confirmButton.wait(for: NSPredicate(format: "exists == false"), timeout: timeout),
            "Fire confirmation did not dismiss."
        )
        app.waitForFireOverlayToDisappear()
    }
}
