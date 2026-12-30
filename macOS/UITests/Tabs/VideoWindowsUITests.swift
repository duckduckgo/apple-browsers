//
//  VideoWindowsUITests.swift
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

/// Closing or changing tabs and windows that play video, including video in full screen, must leave the rest of the browser working.
///
/// The video page plays a canvas stream, so it needs no network or media files, and writes its state into its title
/// ("<name> paused", "<name> playing", "<name> fullscreen playing"). The web view's label is the page title, so the tests wait on it.
final class VideoWindowsUITests: UITestCase {

    /// Entering or leaving element full screen moves the page to its own Space, which takes a few seconds on CI.
    private static let fullScreenTimeout: TimeInterval = 30

    override func setUpWithError() throws {
        try super.setUpWithError()
        app = XCUIApplication.setUp()
        app.enforceSingleWindow()
    }

    override func tearDownWithError() throws {
        app?.terminate()
        try super.tearDownWithError()
    }

    // MARK: - Full screen

    func testClosingFullScreenVideoTabWithKeyboardShortcutKeepsBrowserWorking() {
        let videos = openPlayingVideoTabs(count: 3)
        let closed = videos[2]
        enterFullScreen(closed)

        app.closeCurrentTab()

        assertFullScreenTabClosed(closed, remaining: Array(videos.prefix(2)))
    }

    func testClosingFullScreenVideoTabFromFileMenuKeepsBrowserWorking() {
        let videos = openPlayingVideoTabs(count: 3)
        let closed = videos[2]
        enterFullScreen(closed)

        let fileMenu = app.menuBars.menuBarItems["File"]
        XCTAssertTrue(fileMenu.waitForExistence(timeout: UITests.Timeouts.elementExistence), "The File menu should exist in full screen")
        // The menu bar is hidden in a full screen Space until the pointer reaches the top of the screen.
        fileMenu.hover()
        fileMenu.click()
        app.menuItems["Close Tab"].firstMatch.clickAfterExistenceTestSucceeds()

        assertFullScreenTabClosed(closed, remaining: Array(videos.prefix(2)))
    }

    func testLeavingFullScreenWithEscapeKeepsPageUsable() {
        let videos = openPlayingVideoTabs(count: 2)
        let video = videos[1]
        enterFullScreen(video)

        app.typeKey(.escape, modifierFlags: [])

        XCTAssertTrue(webView(video, state: "playing").waitForExistence(timeout: Self.fullScreenTimeout),
                      "Escape should leave full screen with the video still playing")
        XCTAssertTrue(app.tabs.wait(for: \.count, equals: 2, timeout: UITests.Timeouts.elementExistence),
                      "Both tabs should still be open, found \(app.tabs.count)")
        click("Pause", in: video, state: "playing")
        assertState("paused", of: video, "The page should still respond after leaving full screen")
        assertNewTabLoadsPage()
    }

    // MARK: - Windows

    func testClosingWindowWithPlayingVideoKeepsOtherWindowWorking() {
        let firstWindowVideo = openPlayingVideoTabs(count: 2)[1]

        app.openNewWindow()
        XCTAssertTrue(app.windows.wait(for: \.count, equals: 2, timeout: UITests.Timeouts.elementExistence), "A second window should open")
        let secondWindowVideo = VideoPage(name: "Second window video \(UITests.randomPageTitle(length: 6))")
        openPlayingVideo(secondWindowVideo)

        app.closeWindow()

        XCTAssertTrue(app.windows.wait(for: \.count, equals: 1, timeout: UITests.Timeouts.elementExistence),
                      "Only the first window should remain, found \(app.windows.count)")
        XCTAssertTrue(webView(secondWindowVideo, state: "playing").waitForNonExistence(timeout: UITests.Timeouts.elementExistence),
                      "The closed window's video page should be gone")
        click("Pause", in: firstWindowVideo, state: "playing")
        assertState("paused", of: firstWindowVideo, "The first window's video should still respond")
        assertNewTabLoadsPage()
    }

    func testClosingWindowAfterPinningAndUnpinningVideoTabKeepsBrowserWorking() {
        let video = openPlayingVideoTabs(count: 2)[1]

        app.pinCurrentTab()
        XCTAssertTrue(app.pinnedTabs.wait(for: \.count, equals: 1, timeout: UITests.Timeouts.elementExistence), "The video tab should be pinned")
        XCTAssertTrue(webView(video, state: "playing").waitForExistence(timeout: UITests.Timeouts.elementExistence),
                      "The video should keep playing in the pinned tab")

        app.unpinCurrentTab()
        XCTAssertTrue(app.pinnedTabs.wait(for: \.count, equals: 0, timeout: UITests.Timeouts.elementExistence), "The video tab should be unpinned")
        XCTAssertTrue(app.tabs.wait(for: \.count, equals: 2, timeout: UITests.Timeouts.elementExistence),
                      "The unpinned tab should be back among the tabs, found \(app.tabs.count)")
        XCTAssertTrue(webView(video, state: "playing").waitForExistence(timeout: UITests.Timeouts.elementExistence),
                      "The video should keep playing after unpinning")

        app.closeWindow()
        XCTAssertTrue(app.windows.wait(for: \.count, equals: 0, timeout: UITests.Timeouts.elementExistence), "The window should close")

        app.openNewWindow()
        XCTAssertTrue(app.windows.firstMatch.waitForExistence(timeout: UITests.Timeouts.elementExistence), "A new window should open")
        app.openSite(pageTitle: "After closing \(UITests.randomPageTitle(length: 6))")
    }

    // MARK: - Utilities

    private struct VideoPage {
        let name: String

        func title(state: String) -> String {
            "\(name) \(state)"
        }

        var url: URL {
            UITests.simpleServedPage(titled: title(state: "paused"), body: """
                <div id="player" style="background: black; width: 320px; height: 180px">
                <video id="video" muted playsinline width="320" height="180"></video>
                </div>
                <button onclick="document.getElementById('video').play()">Play</button>
                <button onclick="document.getElementById('video').pause()">Pause</button>
                <button onclick="const p = document.getElementById('player'); (p.requestFullscreen || p.webkitRequestFullscreen).call(p)">Full screen</button>
                <script>
                const video = document.getElementById('video');
                const canvas = document.createElement('canvas');
                canvas.width = 320;
                canvas.height = 180;
                const context = canvas.getContext('2d');
                let frame = 0;
                setInterval(() => {
                    context.fillStyle = 'hsl(' + (frame++ % 360) + ', 80%, 50%)';
                    context.fillRect(0, 0, 320, 180);
                }, 33);
                video.srcObject = canvas.captureStream(30);
                function showState() {
                    const fullscreen = document.fullscreenElement || document.webkitFullscreenElement;
                    document.title = '\(name)' + (fullscreen ? ' fullscreen' : '') + (video.paused ? ' paused' : ' playing');
                }
                ['playing', 'pause'].forEach(name => video.addEventListener(name, showState));
                ['fullscreenchange', 'webkitfullscreenchange'].forEach(name => document.addEventListener(name, showState));
                </script>
                """)
        }
    }

    /// Searches every window: in full screen the page lives in its own window.
    private func webView(_ video: VideoPage, state: String) -> XCUIElement {
        app.webViews.matching(NSPredicate(format: "label == %@", video.title(state: state))).firstMatch
    }

    private func openPlayingVideoTabs(count: Int) -> [VideoPage] {
        (1...count).map { index in
            if index > 1 {
                app.openNewTab()
            }
            let video = VideoPage(name: "Video \(index) \(UITests.randomPageTitle(length: 6))")
            openPlayingVideo(video)
            return video
        }
    }

    private func openPlayingVideo(_ video: VideoPage) {
        app.openURL(video.url, waitForWebViewAccessibilityLabel: video.title(state: "paused"))
        click("Play", in: video, state: "paused")
        assertState("playing", of: video, "The video should start playing")
    }

    private func enterFullScreen(_ video: VideoPage) {
        click("Full screen", in: video, state: "playing")
        assertState("fullscreen playing", of: video, "The video should enter full screen and keep playing", timeout: Self.fullScreenTimeout)
    }

    private func click(_ buttonTitle: String, in video: VideoPage, state: String, file: StaticString = #filePath, line: UInt = #line) {
        let button = webView(video, state: state).buttons[buttonTitle]
        XCTAssertTrue(button.waitForExistence(timeout: UITests.Timeouts.elementExistence),
                      "The \(buttonTitle) button of '\(video.title(state: state))' should exist", file: file, line: line)
        button.click()
    }

    private func assertState(_ state: String,
                             of video: VideoPage,
                             _ message: String,
                             timeout: TimeInterval = UITests.Timeouts.elementExistence,
                             file: StaticString = #filePath,
                             line: UInt = #line) {
        XCTAssertTrue(webView(video, state: state).waitForExistence(timeout: timeout),
                      "\(message): expected the title '\(video.title(state: state))'", file: file, line: line)
    }

    /// The closed tab's full screen window goes away, each other tab still responds, and a new tab loads a page.
    private func assertFullScreenTabClosed(_ closed: VideoPage, remaining: [VideoPage], file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(webView(closed, state: "fullscreen playing").waitForNonExistence(timeout: Self.fullScreenTimeout),
                      "The closed tab's full screen page should go away", file: file, line: line)
        XCTAssertTrue(app.tabs.wait(for: \.count, equals: remaining.count, timeout: Self.fullScreenTimeout),
                      "Only the other tabs should remain, found \(app.tabs.count)", file: file, line: line)
        for video in remaining {
            app.tabs.matching(NSPredicate(format: "title BEGINSWITH %@", video.name + " ")).firstMatch.clickAfterExistenceTestSucceeds()
            assertVideoResponds(video, file: file, line: line)
        }
        assertNewTabLoadsPage(file: file, line: line)
    }

    /// A background tab can come back with its video paused, so this toggles whichever state the video is in.
    private func assertVideoResponds(_ video: VideoPage, file: StaticString = #filePath, line: UInt = #line) {
        let page = app.windows.firstMatch.webViews.matching(NSPredicate(format: "label BEGINSWITH %@", video.name + " ")).firstMatch
        XCTAssertTrue(page.waitForExistence(timeout: UITests.Timeouts.elementExistence), "'\(video.name)' should show its page", file: file, line: line)
        let state = page.label.hasSuffix(" playing") ? "playing" : "paused"
        let toggled = state == "playing" ? "paused" : "playing"
        click(state == "playing" ? "Pause" : "Play", in: video, state: state, file: file, line: line)
        assertState(toggled, of: video, "'\(video.name)' should still respond", file: file, line: line)
    }

    private func assertNewTabLoadsPage(file: StaticString = #filePath, line: UInt = #line) {
        let tabCount = app.tabs.count
        app.openNewTab()
        XCTAssertTrue(app.tabs.wait(for: \.count, equals: tabCount + 1, timeout: UITests.Timeouts.elementExistence),
                      "A new tab should open", file: file, line: line)
        app.openSite(pageTitle: "After video \(UITests.randomPageTitle(length: 6))")
    }
}
