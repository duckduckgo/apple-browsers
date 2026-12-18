//
//  TabViewControllerOffScreenPreviewTests.swift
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

import UIKit
import WebKit
import XCTest
@testable import DuckDuckGo

@MainActor
final class TabViewControllerOffScreenPreviewTests: XCTestCase {

    func testWhenPreviewIsTakenOffScreenThenWebViewIsLentToHostAndReturnedWithPreview() throws {
        let tab = makeTab()
        loadPage(in: tab)
        let home = tab.webView.superview
        let host = makeHost()
        let finished = expectation(description: "Preview finished")
        var preview: UIImage?

        tab.preparePreviewOffScreen(in: host) { image in
            preview = image
            finished.fulfill()
        }

        XCTAssertTrue(tab.webView.accessibilityElementsHidden)
        wait(for: [finished], timeout: 5)
        let image = try XCTUnwrap(preview?.cgImage)
        let color = try XCTUnwrap(SearchPageColorMemory.marginColor(in: image))
        var red: CGFloat = 0, green: CGFloat = 0, blue: CGFloat = 0
        XCTAssertTrue(color.getRed(&red, green: &green, blue: &blue, alpha: nil))
        XCTAssertGreaterThan(red, 0.9)
        XCTAssertLessThan(max(green, blue), 0.1)
        XCTAssertFalse(tab.tabModel.viewed)
        XCTAssertTrue(tab.webView.superview === home)
        XCTAssertFalse(tab.webView.accessibilityElementsHidden)
    }

    func testWhenTabAppearsBeforePreviewIsTakenThenWebViewReturnsAtOnceAndPreviewIsDropped() {
        let tab = makeTab()
        let home = tab.webView.superview
        let host = makeHost()
        let finished = expectation(description: "Preview finished")
        var preview: UIImage?

        tab.preparePreviewOffScreen(in: host) { image in
            preview = image
            finished.fulfill()
        }
        tab.viewWillAppear(false)

        XCTAssertTrue(tab.webView.superview === home)
        wait(for: [finished], timeout: 5)
        XCTAssertNil(preview)
        XCTAssertTrue(tab.webView.superview === home)
    }

    func testWhenTabIsDismissedBeforePreviewIsTakenThenWebViewReturnsAtOnceAndPreviewIsDropped() {
        let tab = makeTab()
        let host = makeHost()
        let finished = expectation(description: "Preview finished")
        var preview: UIImage?

        tab.preparePreviewOffScreen(in: host) { image in
            preview = image
            finished.fulfill()
        }
        tab.dismiss()

        XCTAssertTrue(host.subviews.isEmpty)
        wait(for: [finished], timeout: 5)
        XCTAssertNil(preview)
    }

    func testWhenHostIsClearedBeforePreviewIsTakenThenWebViewReturnsAndPreviewIsDropped() {
        let tab = makeTab()
        let home = tab.webView.superview
        let host = makeHost()
        let finished = expectation(description: "Preview finished")
        var preview: UIImage?

        tab.preparePreviewOffScreen(in: host) { image in
            preview = image
            finished.fulfill()
        }
        host.subviews.forEach { $0.removeFromSuperview() }

        wait(for: [finished], timeout: 5)
        XCTAssertNil(preview)
        XCTAssertTrue(tab.webView.superview === home)
    }

    func testWhenPageDoesNotDrawThenWebViewReturnsAndPreviewIsDropped() {
        let tab = makeTab()
        loadPage(in: tab)
        let home = tab.webView.superview
        // Out of a window, as while a context menu covers the app, WebKit doesn't draw the page.
        let host = UIView(frame: CGRect(x: 0, y: 0, width: 400, height: 800))
        let finished = expectation(description: "Preview finished")
        var preview: UIImage?

        tab.preparePreviewOffScreen(in: host) { image in
            preview = image
            finished.fulfill()
        }

        XCTAssertTrue(tab.webView.superview === host)
        wait(for: [finished], timeout: 5)
        XCTAssertNil(preview)
        XCTAssertTrue(tab.webView.superview === home)
    }

    func testWhenFrameRequestFailsThenPreviewIsDropped() {
        let tab = makeTab()
        let script = WKUserScript(source: "window.requestAnimationFrame = null", injectionTime: .atDocumentStart,
                                  forMainFrameOnly: true, in: .defaultClient)
        tab.webView.configuration.userContentController.addUserScript(script)
        loadPage(in: tab)
        let home = tab.webView.superview
        let host = makeHost()
        let finished = expectation(description: "Preview finished")

        tab.preparePreviewOffScreen(in: host) { image in
            XCTAssertNil(image)
            finished.fulfill()
        }

        XCTAssertTrue(tab.webView.superview === host)
        wait(for: [finished], timeout: 5)
        XCTAssertTrue(tab.webView.superview === home)
    }

    private func makeTab() -> TabViewController {
        let tab = TabViewController.fake()
        tab.loadViewIfNeeded()
        addTeardownBlock { tab.prepareForDataClearing() }
        return tab
    }

    /// The preview is taken once a page has loaded, so there's something to draw.
    private func loadPage(in tab: TabViewController) {
        tab.webView.loadHTMLString("<body style='background: red'>Page</body>", baseURL: nil)
        let loaded = expectation(for: NSPredicate { _, _ in !tab.webView.isLoading && tab.webView.url != nil },
                                 evaluatedWith: nil)
        // The first page load also starts WebKit's processes on a cold simulator.
        wait(for: [loaded], timeout: 30)
    }

    /// In a window, as `MainViewController`'s content container is, so the web view can draw.
    private func makeHost() -> UIView {
        // Attached to the app's scene: WebKit doesn't draw in a window without one.
        let scene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
        let window = scene.map { UIWindow(windowScene: $0) } ?? UIWindow()
        window.frame = CGRect(x: 0, y: 0, width: 400, height: 800)
        let host = UIView(frame: window.bounds)
        window.addSubview(host)
        window.isHidden = false
        addTeardownBlock { window.isHidden = true }
        return host
    }
}
