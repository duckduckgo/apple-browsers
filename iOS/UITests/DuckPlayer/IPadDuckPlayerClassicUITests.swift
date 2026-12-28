//
//  IPadDuckPlayerClassicUITests.swift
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

final class IPadDuckPlayerClassicUITests: UITestCase {

    override var additionalLaunchProfile: [String: Any] {
        ["debug.disableAnimations": true]
    }

    private let videoTitle = "DuckDuckGo vs Google: 5 Reasons You Should Switch"
    private let duckPlayerURL = "duck://player/3ml7yeKBUhc"
    private let youtubeVideoURL = "https://www.youtube.com/watch?v=3ml7yeKBUhc"
    private let serpURL = "https://duckduckgo.com/?q=%22DuckDuckGo+vs+Google%3A+5+Reasons+You+Should+Switch%E2%80%9D"
        + "+site%3Ayoutube.com&atb=v469-1-wb&ia=web"
    private let youtubeSearchURL = "https://www.youtube.com/results?search_query="
        + "%22DuckDuckGo+vs+Google%3A+5+Reasons+You+Should+Switch%22&sp=EgIQAQ%253D%253D"

    func testDirectDuckPlayerAlwaysOpensClassicPlayer() {
        setDuckPlayerMode("Always")
        app.openURL(duckPlayerURL, expecting: videoTitle)
        assertClassicPlayerVisible()
    }

    func testAlwaysModeOpensClassicPlayerFromOrganicSearchResult() {
        setDuckPlayerMode("Always")
        openSerpWatchResult()
        assertClassicPlayerVisible()
    }

    func testAlwaysModeOpensClassicPlayerFromVideosTab() {
        setDuckPlayerMode("Always")
        openSerpVideosResult()
        assertClassicPlayerVisible()
    }

    func testAlwaysModeOpensClassicPlayerFromYouTube() {
        setDuckPlayerMode("Always")
        app.openURL(youtubeVideoURL, expecting: videoTitle)
        assertClassicPlayerVisible()
    }

    func testAskModeOpensClassicPlayerAfterChoosingItFromVideosTab() {
        setDuckPlayerMode("Ask every time")
        openSerpVideosResult()
        app.webViews.links["Watch in Duck Player"].tapWhenHittable(in: app)
        assertClassicPlayerVisible()
    }

    func testAskModeOffersClassicPlayerForYouTubeWhenOverlayAppears() {
        setDuckPlayerMode("Ask every time")
        app.openURL(youtubeSearchURL, expecting: videoTitle)
        let enableOverlay = app.webViews.buttons["Turn On Duck Player"]
        if enableOverlay.waitForExistence(timeout: UITestTimeouts.navigation) {
            app.webViews.staticTexts[videoTitle].tapWhenHittable(in: app)
            enableOverlay.tapWhenHittable(in: app)
            assertClassicPlayerVisible()
        }
    }

    func testNeverModeLeavesOrganicSearchResultOnYouTube() {
        setDuckPlayerMode("Never")
        openSerpWatchResult()
        assertYouTubeVisible()
    }

    func testNeverModeLeavesVideosTabResultOnYouTube() {
        setDuckPlayerMode("Never")
        openSerpVideosResult()
        assertYouTubeVisible()
    }

    func testNeverModeLeavesDirectYouTubeNavigationOnYouTube() {
        setDuckPlayerMode("Never")
        app.openURL(youtubeVideoURL, expecting: videoTitle)
        assertYouTubeVisible()
    }

    func testWatchOnYouTubeFromClassicPlayerOpensYouTube() {
        setDuckPlayerMode("Always")
        app.openURL(duckPlayerURL, expecting: videoTitle)
        assertClassicPlayerVisible()
        // Match the pinned flow's focus-mode tap immediately before the control interaction.
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.15)).tap()
        // The player page exposes the same external link at nested WebView levels.
        // XCTest reports its visible iframe link as non-hittable, so tap its observed center.
        let youtubeLink = app.webViews.links.matching(identifier: "Watch on YouTube").firstMatch
        XCTAssertTrue(youtubeLink.exists)
        youtubeLink.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        assertYouTubeVisible()
    }

    private func setDuckPlayerMode(_ mode: String) {
        app.dismissLaunchKeyboard()
        app.browserWindow.buttons["Browser.OmniBar.Button.BrowsingMenu"].tapWhenHittable(in: app)
        let browsingMenu = app.descendants(matching: .any)["Browser.Menu.List"]
        // The system-rendered Settings menu action exposes no stable identifier.
        browsingMenu.buttons["Settings"].tapWhenHittable(in: app)
        let settings = app.navigationBars["Settings"]
        if #available(iOS 18.4, *) {
            let adBlocking = app.buttons["Settings.YouTubeAdBlocking"]
            settingsSheetList(under: settings).swipeUpToReveal(adBlocking, timeout: UITestTimeouts.navigation)
            adBlocking.tapWhenHittable(in: app)
            app.buttons["Settings.DuckPlayer.Entry"].tapWhenHittable(in: app)
        } else {
            let duckPlayer = app.descendants(matching: .any)["Settings.DuckPlayer"]
            settingsSheetList(under: settings).swipeUpToReveal(duckPlayer, timeout: UITestTimeouts.navigation)
            duckPlayer.tapWhenHittable(in: app)
        }
        app.buttons["Settings.DuckPlayer.Classic.Mode"].tapWhenHittable(in: app)
        // SwiftUI presents this choice as a system menu action without a stable identifier.
        // Exclude the app-owned picker value, which repeats the selected option's label.
        let modeOption = app.buttons.matching(
            NSPredicate(format: "label == %@ AND identifier != %@", mode, "Settings.DuckPlayer.Classic.Mode")
        ).firstMatch
        modeOption.tapWhenHittable(in: app)
        // SwiftUI generates these navigation back buttons using the previous page titles.
        if #available(iOS 18.4, *) {
            app.navigationBars["Duck Player"].buttons["Ad Blocking"].tapWhenHittable(in: app)
            app.navigationBars["Ad Blocking"].buttons["Settings"].tapWhenHittable(in: app)
        } else {
            app.navigationBars["Duck Player"].buttons["Settings"].tapWhenHittable(in: app)
        }
        settings.buttons["Settings.Button.Done"].tapWhenHittable(in: app)
    }

    private func settingsSheetList(under navigationBar: XCUIElement) -> XCUIElement {
        XCTAssertTrue(navigationBar.waitForExistence(timeout: UITestTimeouts.navigation))
        let frame = app.frame
        let center = CGPoint(x: frame.midX, y: frame.midY)
        guard let list = app.collectionViews.allElementsBoundByIndex.first(where: { $0.frame.contains(center) }) else {
            XCTFail("The Settings sheet list was not found.")
            return app.collectionViews.firstMatch
        }
        return list
    }

    private func openSerpWatchResult() {
        app.openURL(serpURL, expecting: videoTitle)
        let result = app.webViews.staticTexts.matching(NSPredicate(format: "label == %@", videoTitle)).firstMatch
        result.tapWhenHittable(in: app)
    }

    private func openSerpVideosResult() {
        app.openURL(serpURL, expecting: videoTitle)
        // DuckDuckGo renders the SERP tabs as links inside its WebView.
        app.webViews.links["Videos"].tapWhenHittable(in: app)
        app.webViews.staticTexts[videoTitle].tapWhenHittable(in: app)
    }

    private func assertClassicPlayerVisible() {
        let playerTitle = app.webViews.descendants(matching: .any)
            .matching(NSPredicate(format: "label BEGINSWITH[c] %@", "Duck Player -")).firstMatch
        XCTAssertTrue(playerTitle.waitForExistence(timeout: UITestTimeouts.navigation))
        // Classic Player and this external page link are inside the WebView, without app-owned identifiers.
        XCTAssertTrue(app.webViews.links["Watch on YouTube"].waitForExistence(timeout: UITestTimeouts.navigation))
        assertOpenInfoContentVisible()
    }

    private func assertOpenInfoContentVisible() {
        // Duck Player focus mode hides the controls after two seconds without pointer or touch input.
        // Match the pinned Maestro flow's top-center tap to keep the controls visible for this assertion.
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.15)).tap()
        let openInfo = app.webViews.descendants(matching: .any)
            .matching(NSPredicate(format: "label CONTAINS[c] %@", "Open Info")).firstMatch
        guard openInfo.waitForExistence(timeout: UITestTimeouts.navigation) else {
            let hierarchy = app.debugDescription
            print("Duck Player Classic Open Info hierarchy:\n\(hierarchy)")
            let attachment = XCTAttachment(string: hierarchy)
            attachment.name = "Duck Player Classic Open Info accessibility hierarchy"
            attachment.lifetime = .keepAlways
            add(attachment)
            XCTFail("Expected the Duck Player Classic page to expose its Open Info control.")
            return
        }
    }

    private func assertYouTubeVisible() {
        // On iPad the collapsed omnibar hides searchEntry; the active tab label carries its hostname.
        let tabTitle = app.browserWindow.collectionViews["Browser.TabsBar.Collection"]
            .buttons["Browser.TabsBar.Tab.Current"]
        XCTAssertTrue(tabTitle.wait(
            for: NSPredicate(format: "label CONTAINS[c] %@", "youtube.com"),
            timeout: UITestTimeouts.navigation
        ))
        XCTAssertTrue(app.webViews.links["YouTube Home"].waitForExistence(timeout: UITestTimeouts.navigation))
        app.assertPageContains(videoTitle)
        let playerTitle = app.webViews.descendants(matching: .any)
            .matching(NSPredicate(format: "label BEGINSWITH[c] %@", "Duck Player -")).firstMatch
        XCTAssertFalse(playerTitle.exists)
    }
}
