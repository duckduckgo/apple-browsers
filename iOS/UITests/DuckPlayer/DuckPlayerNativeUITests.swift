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

    private var welcomePill: XCUIElement {
        app.descendants(matching: .any).matching(identifier: "duckPlayerWelcomePill").firstMatch
    }

    private var playerTitle: XCUIElement {
        app.staticTexts.matching(identifier: "Duck Player").firstMatch
    }

    private var playerCloseButton: XCUIElement {
        app.buttons.matching(identifier: "xmark").firstMatch
    }

    private var playerChevron: XCUIElement {
        app.buttons.matching(identifier: "chevron.up").firstMatch
    }

    private var watchOnYouTubeButton: XCUIElement {
        app.buttons.matching(identifier: watchOnYouTubeIdentifier).firstMatch
    }

    private var playerPill: XCUIElement {
        app.descendants(matching: .any).matching(identifier: "Resume in Duck Player").firstMatch
    }

    override var launchesAppInSetUp: Bool { false }

    override func setUpWithError() throws {
        try super.setUpWithError()
        app.launchArguments += ["-config.rollout.duckPlayer.enableDuckPlayer", "true"]
        app.launch()
    }

    override var additionalLaunchProfile: [String: Any] {
        super.additionalLaunchProfile.merging([
            "debug.disableAnimations": true,
            "settings.keyboard.onNewTab": false,
            "featureFlags.slideToDelete": false,
            "featureFlags.adBlockingExtensionEnabledByDefault": false,
            "featureFlags.duckPlayerNativeUI": true,
        ]) { _, featureValue in featureValue }
    }

    func testSerpOffOrganicResultOpensYouTube() {
        setNativeSerpEnabled(false)
        openSerp()
        openSerpWatchResult()
        assertYouTubeAndCheckPillVisibility()
    }

    func testSerpOffVideosResultOpensYouTube() {
        setNativeSerpEnabled(false)
        openSerp()
        openSerpVideosResult()
        assertYouTubeAndCheckPillVisibility()
    }

    func testSerpOnOrganicResultOpensDuckPlayerAndCloses() {
        setNativeSerpEnabled(true)
        openSerp()
        openSerpWatchResult()
        assertPlayerVisible()
        assertWatchOnYouTubeActionVisible()
        closePlayer()
    }

    func testSerpOnVideosResultOpensDuckPlayerAndCloses() {
        setNativeSerpEnabled(true)
        openSerp()
        openSerpVideosResult()
        assertPlayerVisible()
        assertWatchOnYouTubeActionVisible()
        closePlayer()
    }

    func testYouTubeDontShowSuppressesDuckPlayerPill() {
        setYouTubeMode("Don't Show")
        openYouTubeSearch()
        openYouTubeVideo()
        assertYouTubeVideoPage()
        XCTAssertFalse(welcomePill.exists)
        XCTAssertFalse(playerPill.exists)
        // The pinned “Play in Duck Player” string has no app identifier; the actual entry pill exposes this identifier.
        XCTAssertFalse(app.buttons[entryPillIdentifier].exists)
    }

    func testYouTubeLetMeChooseCanOpenAndResumeDuckPlayer() {
        setYouTubeMode("Let me choose")
        openYouTubeSearch()
        openYouTubeVideo()
        assertYouTubeVideoPage()
        let welcomePillVisible = welcomePill.waitForExistence(timeout: timeout)
        XCTAssertTrue(welcomePillVisible, "Duck Player welcome pill did not appear on the YouTube page.")
        XCTAssertFalse(playerPill.exists, "The welcome pill and Duck Player resume pill should not appear together.")
        app.buttons.matching(identifier: "duckPlayerWelcomeButton").firstMatch.tapWhenHittable(in: app)
        assertPlayerVisible()
        XCTAssertTrue(app.switches.matching(identifier: watchInYouTubeIdentifier).firstMatch.waitForExistence(timeout: timeout))
        closePlayer()
        playerPill.tapWhenHittable(in: app)
        assertPlayerVisible()
        closePlayer()
        playerPill.tapWhenHittable(in: app)
        assertPlayerVisible()
        closePlayer()
        useFireButton()
        openDuckPlayerSettings()
        let youtubeMode = app.buttons[youtubeModeIdentifier]
        XCTAssertTrue(youtubeMode.waitForExistence(timeout: timeout), "YouTube mode was not exposed after Fire.")
        XCTAssertTrue(youtubeMode.wait(for: \.label, equals: "Let me choose", timeout: timeout), "Fire did not preserve the selected YouTube mode.")
        closeSettings()
        openYouTubeSearch()
        openYouTubeVideo()
        assertYouTubeVideoPage()
        let entryPill = app.buttons[entryPillIdentifier]
        XCTAssertTrue(entryPill.waitForExistence(timeout: timeout), "Duck Player entry pill did not appear after Fire.")
        entryPill.tapWhenHittable(in: app)
        assertPlayerVisible()
    }

    func testYouTubeAutoOpensDuckPlayerAndLeavesResumePill() {
        setYouTubeMode("Open Automatically")
        openYouTubeSearch()
        openYouTubeVideo()
        assertPlayerVisible()
        closePlayer()
        XCTAssertTrue(playerPill.waitForExistence(timeout: timeout))
    }

    func testYouTubeAutoDuckPlayerSettingsOpensSettings() {
        setYouTubeMode("Open Automatically")
        openYouTubeSearch()
        openYouTubeVideo()
        assertPlayerVisible()
        let settingsButton = app.buttons.matching(identifier: "DuckPlayerOpenSettings").firstMatch
        settingsButton.tapWhenHittable(in: app)
        XCTAssertTrue(app.images["SettingsDuckPlayerHero"].waitForExistence(timeout: timeout))
    }

    func testSerpWatchOnYouTubeExpandsPlayerAndOpensYouTube() {
        setNativeSerpEnabled(true)
        openSerp()
        openSerpWatchResult()
        assertPlayerVisible()
        assertWatchOnYouTubeActionVisible()
        let chevron = playerChevron
        chevron.tapWhenHittable(in: app)
        XCTAssertTrue(
            watchOnYouTubeButton.wait(
                for: NSPredicate(format: "exists == false"), timeout: timeout
            ),
            "The watch-on-YouTube action remained visible after collapsing Duck Player."
        )
        chevron.tapWhenHittable(in: app)
        XCTAssertTrue(watchOnYouTubeButton.waitForExistence(timeout: timeout))
        watchOnYouTubeButton.tapWhenHittable(in: app)
        assertYouTubeVideoPage()
        XCTAssertFalse(app.buttons[entryPillIdentifier].exists)
    }

    func testYouTubeWatchInYouTubeOptionOpensYouTubeAndPreservesAutoSetting() {
        setYouTubeMode("Let me choose")
        openYouTubeSearch()
        openYouTubeVideo()
        assertYouTubeVideoPage()
        let welcomePillVisible = welcomePill.waitForExistence(timeout: timeout)
        XCTAssertTrue(welcomePillVisible, "Duck Player welcome pill did not appear on YouTube.")
        app.buttons.matching(identifier: "duckPlayerWelcomeButton").firstMatch.tapWhenHittable(in: app)
        assertPlayerVisible()
        let watchInYouTubeSwitch = app.switches.matching(identifier: watchInYouTubeIdentifier).firstMatch
        XCTAssertTrue(watchInYouTubeSwitch.waitForExistence(timeout: timeout))
        let chevron = playerChevron
        chevron.tapWhenHittable(in: app)
        XCTAssertTrue(
            watchInYouTubeSwitch.wait(
                for: NSPredicate(format: "exists == false"), timeout: timeout
            ),
            "The watch-on-YouTube option remained visible after collapsing Duck Player."
        )
        chevron.tapWhenHittable(in: app)
        app.switches.matching(identifier: watchInYouTubeIdentifier).firstMatch.tapWhenHittable(in: app)
        closePlayer()
        assertYouTubeVideoPage()
        openDuckPlayerSettings()
        let youtubeMode = app.buttons[youtubeModeIdentifier]
        XCTAssertTrue(youtubeMode.wait(for: \.label, equals: "Open Automatically", timeout: timeout))
    }

    private func openDuckPlayerSettings() {
        app.dismissAddressBarEditing()
        app.buttons["Browser.Toolbar.Button.Menu"].tapWhenHittable(in: app)
        app.buttons["Browser.Menu.Settings"].tapWhenHittable(in: app)
        app.buttons["Settings.YouTubeAdBlocking"].tapWhenHittable(in: app)
        app.buttons["Settings.DuckPlayer.Entry"].tapWhenHittable(in: app)
    }

    private func closeSettings() {
        // SwiftUI's system back buttons expose the previous settings screen title instead of an app identifier.
        app.navigationBars.buttons["Ad Blocking"].tapWhenHittable(in: app)
        app.navigationBars.buttons["Settings"].tapWhenHittable(in: app)
        app.buttons["Settings.Button.Done"].tapWhenHittable(in: app)
    }

    private func setNativeSerpEnabled(_ enabled: Bool) {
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
        openDuckPlayerSettings()
        let mode = app.buttons[youtubeModeIdentifier].firstMatch
        XCTAssertTrue(mode.waitForExistence(timeout: timeout), "YouTube mode picker was not exposed.")
        if mode.label != label {
            mode.tapWhenHittable(in: app)
            // SwiftUI's Menu exposes its system-rendered options as buttons in a collection view without app identifiers.
            let option = app.collectionViews.descendants(matching: .button)
                .matching(NSPredicate(format: "label == %@", label)).firstMatch
            XCTAssertTrue(option.waitForExistence(timeout: timeout), "YouTube mode option was not exposed in the picker menu.")
            option.tapWhenHittable(in: app)
        }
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

    private func assertYouTubeAndCheckPillVisibility() {
        assertYouTubeVideoPage()
        // The pinned shared flow checks mutual exclusion only when either pill is visible; neither visible is allowed.
        if welcomePill.exists {
            XCTAssertFalse(playerPill.exists, "The welcome pill and Duck Player pill should not appear together.")
        } else if playerPill.exists {
            XCTAssertFalse(welcomePill.exists, "The Duck Player pill and welcome pill should not appear together.")
        }
    }

    private func assertYouTubeVideoPage() {
        // YouTube's embedded video player is external page content without an app-owned accessibility identifier.
        assertYouTubeMobileDomainVisible()
        let backButton = app.buttons.matching(identifier: "Browser.Toolbar.Button.Back").firstMatch
        XCTAssertTrue(
            backButton.wait(for: NSPredicate(format: "isEnabled == true"), timeout: timeout),
            "The selected YouTube result did not navigate away from its search results page."
        )
        XCTAssertTrue(app.webViews.otherElements["YouTube Video Player"].waitForExistence(timeout: timeout))
    }

    private func assertWatchOnYouTubeActionVisible() {
        XCTAssertTrue(watchOnYouTubeButton.waitForExistence(timeout: timeout))
    }

    private func assertYouTubeMobileDomainVisible() {
        let addressBar = app.browserWindow.descendants(matching: .any)
            .matching(identifier: "searchEntry").firstMatch
        XCTAssertTrue(addressBar.waitForExistence(timeout: timeout), "Browser address bar was not visible on YouTube.")
        XCTAssertTrue(
            addressBar.wait(for: \.value, equals: youtubeMobileDomain, timeout: timeout),
            "Expected the pinned YouTube mobile domain."
        )
    }

    private func assertPlayerVisible() {
        XCTAssertTrue(playerTitle.waitForExistence(timeout: timeout))
        XCTAssertEqual(playerTitle.label, "Duck Player", "The visible Duck Player title did not match the pinned shared flow.")
        XCTAssertTrue(playerCloseButton.waitForExistence(timeout: timeout))
        let settingsButton = app.buttons.matching(identifier: "DuckPlayerOpenSettings").firstMatch
        XCTAssertTrue(
            settingsButton.waitForHittableInAppWindow(in: app, timeout: timeout),
            "Duck Player settings control was missing or unavailable."
        )
        XCTAssertTrue(playerChevron.waitForExistence(timeout: timeout))
    }

    private func closePlayer() {
        let closeButton = playerCloseButton
        closeButton.tapWhenHittable(in: app)
        XCTAssertTrue(
            closeButton.wait(for: NSPredicate(format: "exists == false"), timeout: timeout),
            "Duck Player remained visible after tapping its close button."
        )
    }

    private func useFireButton() {
        app.buttons["Browser.Toolbar.Button.Fire"].tapWhenHittable(in: app)
        let confirmButton = app.buttons["alert.forget-data.confirm"]
        confirmButton.tapWhenHittable(in: app)
        XCTAssertTrue(
            confirmButton.wait(for: NSPredicate(format: "exists == false"), timeout: timeout),
            "Fire confirmation did not dismiss."
        )
    }
}
