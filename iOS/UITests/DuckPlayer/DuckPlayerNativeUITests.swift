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
    private let videoID = "3ml7yeKBUhc"
    private let serpURL = "https://duckduckgo.com/?q=%22DuckDuckGo+vs+Google%3A+5+Reasons+You+Should+Switch%E2%80%9D+site%3Ayoutube.com&atb=v469-1-wb&ia=web"
    private let youtubeURL = "https://www.youtube.com/results?search_query=%22DuckDuckGo+vs+Google%3A+5+Reasons+You+Should+Switch%22&sp=EgIQAQ%253D%253D"
    private let youtubeMobileDomain = "m.youtube.com"
    private let timeout = UITestTimeouts.navigation
    private let serpToggleIdentifier = "Settings.DuckPlayer.SearchResults.Toggle"
    private let youtubeModeIdentifier = "Settings.DuckPlayer.YouTubeMode"
    private let watchOnYouTubeIdentifier = "Watch on YouTube"
    private let watchInYouTubeIdentifier = "Open YouTube videos here"
    private let entryPillIdentifier = "Play this video in Duck Player"
    // The pinned flow also forbids this identifier, although no current app control uses it.
    private let legacyEntryPillIdentifier = "Play in Duck Player"
    private let resumePillIdentifier = "Resume in Duck Player"
    private let welcomePillIdentifier = "duckPlayerWelcomePill"
    private let playerCloseIdentifier = "xmark"
    private let playerSettingsIdentifier = "DuckPlayerOpenSettings"
    private let playerChevronIdentifier = "chevron.up"

    private struct PlayerControls {
        let settings: XCUIElement
        let close: XCUIElement
        let chevron: XCUIElement
    }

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

    private var allPills: XCUIElementQuery {
        app.descendants(matching: .any).matching(NSPredicate(
            format: "identifier IN %@", [welcomePillIdentifier, resumePillIdentifier, entryPillIdentifier, legacyEntryPillIdentifier] as NSArray))
    }

    override var additionalLaunchProfile: [String: Any] {
        super.additionalLaunchProfile.merging([
            "debug.disableAnimations": true,
            "settings.keyboard.onNewTab": false,
            "featureFlags.slideToDelete": false,
            "featureFlags.adBlockingExtensionEnabledByDefault": false,
            "featureFlags.duckPlayerNativeUI": true,
            // This feature's "Hide the toolbars" tip is a popover. While it's open, the app can't present the player sheet.
            "featureFlags.hideToolbarsMenuItem": false,
            // On a reused device, the App Store rating dialog can open over search results.
            "featureFlags.appRatingPrompt": false,
            "privacyConfig.features": ["duckPlayer": "enabled"],
        ]) { _, featureValue in featureValue }
    }

    func testSerpOffOrganicResultOpensYouTube() throws {
        setNativeSerpEnabled(false)
        openSerp()
        try bindBrowserControls()
        openSerpWatchResult()
        try assertNavigatedToYouTube()
        try assertPillsAreMutuallyExclusive()
        try assertAddressBarShowsVideoURL()
    }

    func testSerpOffVideosResultOpensYouTube() throws {
        setNativeSerpEnabled(false)
        openSerp()
        try bindBrowserControls()
        openSerpVideosResult()
        try assertNavigatedToYouTube()
        try assertPillsAreMutuallyExclusive()
        try assertAddressBarShowsVideoURL()
    }

    func testSerpOnOrganicResultOpensDuckPlayerAndCloses() throws {
        setNativeSerpEnabled(true)
        openSerp()
        openSerpWatchResult()
        let player = try assertPlayerVisible(alsoShowing: [watchOnYouTubeIdentifier])
        closePlayer(with: player.close)
    }

    func testSerpOnVideosResultOpensDuckPlayerAndCloses() throws {
        setNativeSerpEnabled(true)
        openSerp()
        openSerpVideosResult()
        let player = try assertPlayerVisible(alsoShowing: [watchOnYouTubeIdentifier])
        closePlayer(with: player.close)
    }

    func testYouTubeDontShowSuppressesDuckPlayerPill() throws {
        setYouTubeMode("Don't Show")
        openYouTubeSearch()
        try bindBrowserControls()
        openYouTubeVideo()
        try assertNavigatedToYouTube()
        assertNoPillAppears(in: allPills, "A Duck Player pill appeared although the YouTube mode is Don't Show.")
        try assertAddressBarShowsVideoURL()
    }

    func testYouTubeLetMeChooseCanOpenAndResumeDuckPlayer() throws {
        setYouTubeMode("Let me choose")
        openYouTubeSearch()
        try bindBrowserControls()
        openYouTubeVideo()
        try assertNavigatedToYouTube()
        let welcomePillVisible = welcomePill.waitForExistence(timeout: timeout)
        XCTAssertTrue(welcomePillVisible, "Duck Player welcome pill did not appear on the YouTube page.")
        try assertPillsAreMutuallyExclusive()
        try tapControl("duckPlayerWelcomeButton")
        let player = try assertPlayerVisible()
        XCTAssertTrue(app.switches.matching(identifier: watchInYouTubeIdentifier).firstMatch.waitForExistence(timeout: timeout))
        closePlayer(with: player.close)
        try tapControl(resumePillIdentifier, from: app.descendants(matching: .any))
        try closePlayer(with: assertPlayerVisible().close)
        try tapControl(resumePillIdentifier, from: app.descendants(matching: .any))
        try closePlayer(with: assertPlayerVisible().close)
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
        try assertNavigatedToYouTube()
        try tapControl(entryPillIdentifier)
        try assertPlayerVisible()
    }

    func testYouTubeAutoOpensDuckPlayerAndLeavesResumePill() throws {
        setYouTubeMode("Open Automatically")
        openYouTubeSearch()
        openYouTubeVideo()
        try closePlayer(with: assertPlayerVisible().close)
        XCTAssertTrue(playerPill.waitForExistence(timeout: timeout))
    }

    func testYouTubeAutoDuckPlayerSettingsOpensSettings() throws {
        setYouTubeMode("Open Automatically")
        openYouTubeSearch()
        openYouTubeVideo()
        try assertPlayerVisible().settings.tapWhenHittable(in: app)
        XCTAssertTrue(app.images["SettingsDuckPlayerHero"].waitForExistence(timeout: timeout))
    }

    func testSerpWatchOnYouTubeExpandsPlayerAndOpensYouTube() throws {
        setNativeSerpEnabled(true)
        openSerp()
        try bindBrowserControls()
        openSerpWatchResult()
        let player = try assertPlayerVisible(alsoShowing: [watchOnYouTubeIdentifier])
        player.chevron.tapWhenHittable(in: app)
        XCTAssertTrue(
            watchOnYouTubeButton.wait(
                for: NSPredicate(format: "exists == false"), timeout: timeout
            ),
            "The watch-on-YouTube action remained visible after collapsing Duck Player."
        )
        try tapControl(playerChevronIdentifier)
        try tapControl(watchOnYouTubeIdentifier)
        try assertNavigatedToYouTube()
        // The pinned flow forbids both entry pill identifiers but doesn't mention the welcome pill, so record that one.
        // It must not end the check early, so keep waiting for the forbidden pills until the same deadline.
        let message = "A Duck Player pill appeared after choosing to watch on YouTube."
        let deadline = ProcessInfo.processInfo.systemUptime + UITestTimeouts.elementExistence
        if allPills.firstMatch.waitForExistence(timeout: UITestTimeouts.elementExistence) {
            let visiblePills = try allPills.allElementsBoundByAccessibilityElement.map { try $0.snapshot().identifier }
            XCTAssertEqual(Set(visiblePills), [welcomePillIdentifier], "\(message) Identifier: \(visiblePills.joined(separator: ", "))")
            recordObservation("OBSERVED: Duck Player welcome pill after Watch on YouTube")
            let forbiddenPills = app.descendants(matching: .any).matching(NSPredicate(
                format: "identifier IN %@", [entryPillIdentifier, legacyEntryPillIdentifier, resumePillIdentifier] as NSArray))
            assertNoPillAppears(in: forbiddenPills, timeout: max(0, deadline - ProcessInfo.processInfo.systemUptime), message)
        }
        try assertAddressBarShowsVideoURL()
    }

    func testYouTubeWatchInYouTubeOptionOpensYouTubeAndPreservesAutoSetting() throws {
        setYouTubeMode("Let me choose")
        openYouTubeSearch()
        try bindBrowserControls()
        openYouTubeVideo()
        try assertNavigatedToYouTube()
        let welcomePillVisible = welcomePill.waitForExistence(timeout: timeout)
        XCTAssertTrue(welcomePillVisible, "Duck Player welcome pill did not appear on YouTube.")
        try tapControl("duckPlayerWelcomeButton")
        let player = try assertPlayerVisible()
        let watchInYouTubeSwitch = app.switches.matching(identifier: watchInYouTubeIdentifier).firstMatch
        XCTAssertTrue(watchInYouTubeSwitch.waitForExistence(timeout: timeout))
        player.chevron.tapWhenHittable(in: app)
        XCTAssertTrue(
            watchInYouTubeSwitch.wait(
                for: NSPredicate(format: "exists == false"), timeout: timeout
            ),
            "The watch-on-YouTube option remained visible after collapsing Duck Player."
        )
        try tapControl(playerChevronIdentifier)
        try tapControl(watchInYouTubeIdentifier, from: app.switches)
        try closePlayer(with: boundControls([playerCloseIdentifier], from: app.buttons)[0])
        try assertNavigatedToYouTube()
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
        var snapshotError: Error?
        repeat {
            snapshotError = nil
            // A snapshot throws if the element has gone, where reading `identifier` directly would fail the test.
            let candidates = matches.allElementsBoundByAccessibilityElement.map { element -> (identifier: String?, element: XCUIElement) in
                do {
                    return (try element.snapshot().identifier, element)
                } catch {
                    snapshotError = error
                    return (nil, element)
                }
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
        return try XCTUnwrap(
            controls,
            "Controls were not all exposed: \(identifiers). Last lookup's snapshot error: \(String(describing: snapshotError))",
            file: file, line: line)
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
        let deadline = ProcessInfo.processInfo.systemUptime + timeout
        var remaining: TimeInterval { max(0, deadline - ProcessInfo.processInfo.systemUptime) }
        // Like the pinned pattern, the label must end with the video ID. Other page text can mention the same URL.
        let resultURL = app.webViews.links.matching(NSPredicate(format: "label ENDSWITH %@", "watch?v=\(videoID)")).firstMatch
        let retryLink = app.webViews.otherElements["Retry search without quotes:"].links["\(videoTitle) site:youtube.com"].firstMatch

        // A result counts only if its lookup finishes in time. Keep that answer, because looking it up again could finish too late.
        func findsVideoInTime() -> Bool { resultURL.exists && remaining > 0 }
        // `isHittable` can fail the test if the link has an empty or off-screen frame, so check its frame first.
        // The link or window can disappear at any moment. Reading a frame directly would then fail the test, but a snapshot only throws.
        func canRetry() -> Bool {
            func isValid(_ frame: CGRect) -> Bool {
                !frame.isEmpty && !frame.isInfinite && [frame.minX, frame.minY, frame.width, frame.height].allSatisfy(\.isFinite)
            }
            guard retryLink.exists,
                  let window = try? app.windows.firstMatch.snapshot(), isValid(window.frame),
                  let link = try? retryLink.snapshot(), link.isEnabled, isValid(link.frame),
                  window.frame.intersects(link.frame) else { return false }
            return retryLink.isHittable
        }
        var listsVideo = findsVideoInTime()
        var hasRetried = false
        while !listsVideo, remaining > 0 {
            // Search sometimes finishes with no results for this query. Follow that page's own retry link once, within the same time limit.
            if !hasRetried, canRetry() {
                let noResultsPage = app.screenshot()
                // The page can change during the screenshot, so check again right before tapping.
                listsVideo = findsVideoInTime()
                if listsVideo { break }
                if canRetry(), remaining > 0 {
                    retryLink.tap()
                    hasRetried = true
                    recordObservation("OBSERVED: Retrying the No results found search once without quotes", screenshot: noResultsPage)
                }
            } else {
                RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.1))
            }
            listsVideo = findsVideoInTime()
        }
        XCTAssertTrue(listsVideo, "Search did not list watch?v=\(videoID) within \(timeout)s.")
        let titleLinks = app.webViews.staticTexts.matching(NSPredicate(format: "label BEGINSWITH %@", videoTitle)).allElementsBoundByIndex
        let titleBelowWatchURL = titleLinks
            .filter { $0.frame.minY >= resultURL.frame.maxY }
            .min { $0.frame.minY < $1.frame.minY }
        XCTAssertNotNil(titleBelowWatchURL, "Could not find the fixture title below its /watch URL, as selected by Maestro.")
        titleBelowWatchURL?.tapWhenHittable(in: app)
    }

    private func assertPillsAreMutuallyExclusive() throws {
        // The pinned shared flow checks mutual exclusion only when either pill is visible; neither visible is allowed.
        // The app waits a second before it shows a pill, so give one time to appear.
        _ = allPills.firstMatch.waitForExistence(timeout: UITestTimeouts.elementExistence)
        // One lookup finds every pill, then each match is read separately. A match that can't be read fails the test.
        let visiblePills = try allPills
            .allElementsBoundByAccessibilityElement
            .map { try $0.snapshot().identifier }
        XCTAssertFalse(
            visiblePills.contains(welcomePillIdentifier) && visiblePills.contains { $0 != welcomePillIdentifier },
            "The welcome pill and another Duck Player pill should not appear together: \(visiblePills)"
        )
    }

    private func assertNoPillAppears(in pills: XCUIElementQuery,
                                     timeout: TimeInterval = UITestTimeouts.elementExistence,
                                     _ message: String,
                                     file: StaticString = #filePath,
                                     line: UInt = #line) {
        let pill = pills.firstMatch
        // The app waits a second before it shows a pill, so give an unwanted one time to appear.
        XCTAssertFalse(
            pill.waitForExistence(timeout: timeout),
            "\(message) Identifier: \((try? pill.snapshot().identifier) ?? "unreadable")",
            file: file, line: line)
    }

    /// Keeps a named screenshot in the test results, even when the test passes.
    private func recordObservation(_ name: String, screenshot earlierScreenshot: XCUIScreenshot? = nil) {
        XCTContext.runActivity(named: name) { activity in
            let screenshot = XCTAttachment(screenshot: earlierScreenshot ?? app.screenshot())
            screenshot.name = name
            screenshot.lifetime = .keepAlways
            activity.add(screenshot)
        }
    }

    /// Checks the app's own controls, because YouTube can replace its video player with a sign-in page.
    /// A YouTube search page can also pass, so each test also needs a pill or `assertAddressBarShowsVideoURL()` to prove
    /// that the video page opened.
    private func assertNavigatedToYouTube() throws {
        try assertYouTubeMobileDomainVisible()
        let backButton = try XCTUnwrap(backButton, "Bind the browser controls before opening the video.")
        XCTAssertTrue(
            backButton.wait(for: NSPredicate(format: "isEnabled == true"), timeout: timeout),
            "The selected YouTube result did not navigate away from its search results page."
        )
    }

    /// Focuses the address bar, which then shows the page's full URL. The keyboard hides Duck Player pills, so check those first.
    private func assertAddressBarShowsVideoURL() throws {
        try XCTUnwrap(addressBar, "Bind the browser controls before opening the video.").tapWhenHittable(in: app)
        // Editing can move to a different field, so find it again instead of using the bound address bar.
        let editingField = app.browserWindow.descendants(matching: .any).matching(identifier: "searchEntry")
            .matching(NSPredicate(format: "value CONTAINS %@", "://")).firstMatch
        XCTAssertTrue(editingField.waitForExistence(timeout: timeout), "The focused address bar did not show a full URL.")
        let address = try XCTUnwrap(editingField.value as? String)
        let url = try XCTUnwrap(URLComponents(string: address), "The address bar did not contain a valid URL: \(address)")
        XCTAssertEqual(url.scheme, "https", "Unexpected scheme in \(address)")
        XCTAssertEqual(url.host, youtubeMobileDomain, "Unexpected host in \(address)")
        XCTAssertEqual(url.path, "/watch", "Unexpected path in \(address)")
        // YouTube can add its own query items.
        XCTAssertEqual(url.queryItems?.filter { $0.name == "v" }.map(\.value), [videoID], "Unexpected video in \(address)")
    }

    private func assertYouTubeMobileDomainVisible() throws {
        let addressBar = try XCTUnwrap(addressBar, "Bind the browser controls before opening the video.")
        XCTAssertTrue(addressBar.waitForExistence(timeout: timeout), "Browser address bar was not visible on YouTube.")
        XCTAssertTrue(
            addressBar.wait(for: \.value, equals: youtubeMobileDomain, timeout: timeout),
            "Expected the pinned YouTube mobile domain."
        )
    }

    /// Returns the controls it found, so the next tap doesn't have to look them up again.
    /// Use them only until the player's controls change.
    @discardableResult
    private func assertPlayerVisible(alsoShowing extraIdentifiers: [String] = []) throws -> PlayerControls {
        XCTAssertTrue(playerTitle.waitForExistence(timeout: timeout))
        XCTAssertEqual(playerTitle.label, "Duck Player", "The visible Duck Player title did not match the pinned shared flow.")
        let controls = try boundControls(
            [playerSettingsIdentifier, playerCloseIdentifier, playerChevronIdentifier] + extraIdentifiers, from: app.buttons)
        XCTAssertTrue(
            controls[0].waitForHittableInAppWindow(in: app, timeout: timeout),
            "Duck Player settings control was missing or unavailable."
        )
        return PlayerControls(settings: controls[0], close: controls[1], chevron: controls[2])
    }

    private func closePlayer(with closeButton: XCUIElement) {
        closeButton.tapWhenHittable(in: app)
        // Search again, because a reference to the old button could look absent while the player is still open.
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
