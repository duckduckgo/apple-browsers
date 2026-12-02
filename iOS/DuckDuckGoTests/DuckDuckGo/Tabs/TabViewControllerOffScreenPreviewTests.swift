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
import XCTest
@testable import DuckDuckGo

@MainActor
final class TabViewControllerOffScreenPreviewTests: XCTestCase {

    func testWhenPreviewIsTakenOffScreenThenWebViewIsLentToHostAndReturnedWithPreview() {
        let tab = makeTab()
        let home = tab.webView.superview
        let host = makeHost()
        let finished = expectation(description: "Preview finished")
        var preview: UIImage?

        tab.preparePreviewOffScreen(in: host) { image in
            preview = image
            finished.fulfill()
        }

        XCTAssertTrue(tab.webView.superview === host)
        XCTAssertTrue(tab.webView.accessibilityElementsHidden)
        wait(for: [finished], timeout: 5)
        XCTAssertNotNil(preview)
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
        let home = tab.webView.superview
        let host = makeHost()
        let finished = expectation(description: "Preview finished")
        var preview: UIImage?

        tab.preparePreviewOffScreen(in: host) { image in
            preview = image
            finished.fulfill()
        }
        tab.dismiss()

        XCTAssertTrue(tab.webView.superview === home)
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

    private func makeTab() -> TabViewController {
        let tab = TabViewController.fake()
        tab.loadViewIfNeeded()
        addTeardownBlock { tab.prepareForDataClearing() }
        return tab
    }

    /// In a window, as `MainViewController`'s content container is, so the web view can draw.
    private func makeHost() -> UIView {
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 400, height: 800))
        let host = UIView(frame: window.bounds)
        window.addSubview(host)
        window.isHidden = false
        addTeardownBlock { window.isHidden = true }
        return host
    }
}
