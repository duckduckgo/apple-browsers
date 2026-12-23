//
//  WebViewTests.swift
//
//  Copyright © 2022 DuckDuckGo. All rights reserved.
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

import FeatureFlags_macOS
import PrivacyConfig
import SharedTestUtilities
import WebKit
import XCTest
@testable import DuckDuckGo_Privacy_Browser

final class WebViewTests: XCTestCase {

    typealias WebView = DuckDuckGo_Privacy_Browser.WebView

    var window: NSWindow!
    var webView: WebView!
    var capturingZoomLevelDelegate: CapturingZoomLevelDelegate!

    override func setUp() {
        autoreleasepool {
            window = MockWindow(isVisible: true)
            webView = .init(frame: .zero, featureFlagger: MockFeatureFlagger())
            window.contentView = webView
            capturingZoomLevelDelegate = CapturingZoomLevelDelegate()
        }
    }

    override func tearDown() {
        autoreleasepool {
            webView = nil
            window = nil
            capturingZoomLevelDelegate = nil
        }
    }

    func testInitialZoomLevelAndMagnification() {
        XCTAssertEqual(webView.zoomLevel, DefaultZoomValue.percent100)
        XCTAssertEqual(webView.magnification, DefaultZoomValue.percent100.rawValue)
    }

    func testThatZoomInIncreasesZoomLevel() {
        let zoomLevel = webView.zoomLevel
        webView.zoomIn()
        XCTAssertGreaterThan(webView.zoomLevel.rawValue, zoomLevel.rawValue)
    }

    func testThatZoomIncreaesUsingDefaultSteps() {
        var increasableDefaultValue = DefaultZoomValue.allCases
        increasableDefaultValue.removeLast()
        let randomZoomLevel = increasableDefaultValue.randomElement()!
        webView.zoomLevel = randomZoomLevel

        webView.zoomIn()

        XCTAssertEqual(randomZoomLevel.index + 1, webView.zoomLevel.index)
    }

    func testThatZoomDecreasesUsingDefaultSteps() {
        var decreasableDefaultValue = DefaultZoomValue.allCases
        decreasableDefaultValue.removeFirst()
        let randomZoomLevel = decreasableDefaultValue.randomElement()!
        webView.zoomLevel = randomZoomLevel

        webView.zoomOut()

        XCTAssertEqual(randomZoomLevel.index - 1, webView.zoomLevel.index)
    }

    func testThatItIsNotPossibleToZoomInFromLastDefaultValue() {
        webView.zoomLevel = DefaultZoomValue.allCases.last!

        webView.zoomIn()

        XCTAssertEqual(webView.zoomLevel, DefaultZoomValue.allCases.last!)
    }

    func testThatItIsNotPossibleToZoomOutFromFirstDefaultValue() {
        webView.zoomLevel = DefaultZoomValue.allCases.first!

        webView.zoomOut()

        XCTAssertEqual(webView.zoomLevel, DefaultZoomValue.allCases.first!)
    }

    func testThatZoomOutDecreasesZoomLevel() {
        let zoomLevel = webView.zoomLevel
        webView.zoomOut()
        XCTAssertLessThan(webView.zoomLevel.rawValue, zoomLevel.rawValue)
    }

    func testThatWebViewCannotBeZoomedInWhenAtMaxZoomLevel() {
        XCTAssertTrue(webView.canZoomIn)
        XCTAssertTrue(webView.canZoomOut)
        webView.zoomLevel = DefaultZoomValue.allCases[ DefaultZoomValue.allCases.count - 1]
        XCTAssertFalse(webView.canZoomIn)
        XCTAssertTrue(webView.canZoomOut)
    }

    func testThatWebViewCannotBeZoomedOutWhenAtMaxZoomLevel() {
        XCTAssertTrue(webView.canZoomIn)
        XCTAssertTrue(webView.canZoomOut)
        webView.zoomLevel = DefaultZoomValue.allCases[0]
        XCTAssertTrue(webView.canZoomIn)
        XCTAssertFalse(webView.canZoomOut)
    }

    func testThatFreshWebViewInstanceCannotBeZoomedToActualSize() {
        XCTAssertFalse(webView.canZoomToActualSize)
    }

    func testThatFreshWebViewInstanceCannotResetMagnification() {
        XCTAssertFalse(webView.canResetMagnification)
    }

    func testWhenZoomLevelChangesThenWebViewCanBeZoomedToActualSize() {
        webView.zoomLevel = .percent150
        XCTAssertTrue(webView.canZoomToActualSize)
    }

    func testWhenMagnificationLevelChangesThenWebViewCanResetMagnification() {
        webView.magnification = 2.0
        XCTAssertTrue(webView.canResetMagnification)
    }

    func testWhenMagnificationChangesThenWebViewCanBeZoomedToActualSize() {
        webView.zoomLevel = DefaultZoomValue.percent150
        XCTAssertTrue(webView.canZoomToActualSize)
    }

    @MainActor
    func testThatResetZoomLevelResetsZoom() {
        let accessibilityPreferences = AccessibilityPreferences()
        let tabVM = TabViewModel(tab: Tab(content: .none), accessibilityPreferences: accessibilityPreferences)
        let randomZoomLevel = DefaultZoomValue.percent300
        // Select Default zoom
        accessibilityPreferences.defaultPageZoom = randomZoomLevel

        // Zooming out
        tabVM.tab.webView.zoomOut()
        tabVM.tab.webView.zoomOut()
        tabVM.tab.webView.zoomOut()

        // Reset
        tabVM.tab.webView.resetZoomLevel()

        XCTAssertEqual(tabVM.tab.webView.zoomLevel, randomZoomLevel)

        // Set new default zoom
        accessibilityPreferences.defaultPageZoom = .percent75
        XCTAssertEqual(tabVM.tab.webView.zoomLevel, .percent75)
    }

    @MainActor
    func testThatResetZoomLevelResetsMagnification() {
        let tabVM = TabViewModel(tab: Tab(content: .none))

        // Set MAgnification
        tabVM.tab.webView.magnification = 3.0

        // Reset
        tabVM.tab.webView.resetZoomLevel()

        XCTAssertEqual(tabVM.tab.webView.magnification, 1)
    }

    func test_WhenZoomingIn_ThenZoomDelegateZoomWasSetIsCalled() {
        // GIVEN
        var increasableDefaultValue = DefaultZoomValue.allCases
        increasableDefaultValue.removeLast()
        let randomZoomLevel = increasableDefaultValue.randomElement()!
        webView.zoomLevel = randomZoomLevel
        webView.zoomLevelDelegate = capturingZoomLevelDelegate

        // WHEN
        webView.zoomIn()

        // THEN
        XCTAssertEqual(capturingZoomLevelDelegate.setLevel, DefaultZoomValue.allCases[randomZoomLevel.index + 1])
    }

    func test_WhenZoomingOut_ThenZoomDelegateZoomWasSetIsCalled() {
        // GIVEN
        var decreasableDefaultValue = DefaultZoomValue.allCases
        decreasableDefaultValue.removeFirst()
        let randomZoomLevel = decreasableDefaultValue.randomElement()!
        webView.zoomLevel = randomZoomLevel
        webView.zoomLevelDelegate = capturingZoomLevelDelegate

        // WHEN
        webView.zoomOut()

        // THEN
        XCTAssertEqual(capturingZoomLevelDelegate.setLevel, DefaultZoomValue.allCases[randomZoomLevel.index - 1])
    }

    func testWhenResettingZoomThenZoomDelegateZoomWasSetIsCalled() {
        // GIVEN
        let randomZoomLevel = DefaultZoomValue.allCases.randomElement()!
        webView.zoomLevel = randomZoomLevel
        webView.zoomLevelDelegate = capturingZoomLevelDelegate

        // WHEN
        webView.resetZoomLevel()

        // THEN
        XCTAssertEqual(capturingZoomLevelDelegate.setLevel, .percent100)
    }

    // MARK: - Picture in Picture

    func testAppStorePictureInPictureRequiresRemoteOptIn() {
        let flag = FeatureFlag.appStorePictureInPicture
        guard case .disabled = flag.defaultValue, case .remoteReleasable(let subfeature) = flag.source else {
            return XCTFail("App Store Picture in Picture must default to off and be remotely configurable")
        }
        XCTAssertEqual(subfeature.parent, .macOSBrowserConfig)
        XCTAssertEqual(subfeature.rawValue, "appStorePictureInPicture")
        XCTAssertFalse(flag.supportsLocalOverriding)
    }

    @MainActor
    func testAppStorePictureInPictureChangesInOpenWebView() async {
        let flagger = MockFeatureFlagger()
        let view = WebView(featureFlagger: flagger, isSandboxed: true)
        let configuration = view.configuration
        XCTAssertFalse(configuration.preferences[.allowsPictureInPictureMediaPlayback])
        XCTAssertTrue(configuration.userContentController.userScripts.isEmpty)

        for enabled in [true, false, true] {
            flagger.featuresStub[FeatureFlag.appStorePictureInPicture.rawValue] = enabled
            flagger.triggerUpdate()
            await withCheckedContinuation { continuation in
                DispatchQueue.main.async { continuation.resume() }
            }
            XCTAssertEqual(view.configuration.preferences[.allowsPictureInPictureMediaPlayback], enabled)
            XCTAssertEqual(view.configuration.userContentController.userScripts.count, 1)
        }
    }

    @MainActor
    func testAppStorePictureInPictureOnlyConfiguresUnsharedWebViewsWhenEnabled() {
        let flagger = MockFeatureFlagger(featuresStub: [FeatureFlag.appStorePictureInPicture.rawValue: true])
        let view = WebView(featureFlagger: flagger, isSandboxed: true)
        XCTAssertTrue(view.configuration.preferences[.allowsPictureInPictureMediaPlayback])
        XCTAssertEqual(view.configuration.userContentController.userScripts.count, 1)

        let shared = WebView(featureFlagger: flagger, sharesUserScripts: true, isSandboxed: true)
        XCTAssertFalse(shared.configuration.preferences[.allowsPictureInPictureMediaPlayback])
        XCTAssertTrue(shared.configuration.userContentController.userScripts.isEmpty)
    }

    @MainActor
    func testDirectDownloadPictureInPictureStaysEnabledRegardlessOfAppStoreFlag() async {
        let flagger = MockFeatureFlagger()
        let configuration = WKWebViewConfiguration()
        configuration.preferences[.allowsPictureInPictureMediaPlayback] = true
        let view = WebView(configuration: configuration, featureFlagger: flagger, isSandboxed: false)
        XCTAssertEqual(view.configuration.userContentController.userScripts.count, 1)

        for enabled in [true, false] {
            flagger.featuresStub[FeatureFlag.appStorePictureInPicture.rawValue] = enabled
            flagger.triggerUpdate()
            await withCheckedContinuation { continuation in
                DispatchQueue.main.async { continuation.resume() }
            }
            XCTAssertTrue(view.configuration.preferences[.allowsPictureInPictureMediaPlayback])
            XCTAssertEqual(view.configuration.userContentController.userScripts.count, 1)
        }
    }

    // MARK: - User scripts on deinit

    func testWhenWebViewIsDeallocatedThenItsUserScriptsAreRemoved() {
        let userContentController = makeUserContentControllerWithScript()
        let configuration = WKWebViewConfiguration()
        configuration.userContentController = userContentController

        autoreleasepool {
            _ = WebView(frame: .zero, configuration: configuration, featureFlagger: MockFeatureFlagger())
        }

        XCTAssertTrue(userContentController.userScripts.isEmpty)
    }

    func testWhenWebViewSharingUserScriptsIsDeallocatedThenUserScriptsAreKept() {
        let userContentController = makeUserContentControllerWithScript()
        let configuration = WKWebViewConfiguration()
        configuration.userContentController = userContentController

        autoreleasepool {
            _ = WebView(frame: .zero, configuration: configuration, featureFlagger: MockFeatureFlagger(), sharesUserScripts: true)
        }

        XCTAssertEqual(userContentController.userScripts.count, 1)
    }

    private func makeUserContentControllerWithScript() -> WKUserContentController {
        let userContentController = WKUserContentController()
        userContentController.addUserScript(WKUserScript(source: "void 0;", injectionTime: .atDocumentStart, forMainFrameOnly: true))
        return userContentController
    }
}

class CapturingZoomLevelDelegate: WebViewZoomLevelDelegate {
     var setLevel: DefaultZoomValue?

     func zoomWasSet(to level: DefaultZoomValue) {
         setLevel = level
     }
 }
