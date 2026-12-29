//
//  LongPressLinkAttachmentManagerTests.swift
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

import WebKit
import XCTest
@testable import DuckDuckGo

@MainActor
final class LongPressLinkAttachmentManagerTests: XCTestCase {

    func testFireWithDataCancelsOperationsInBothBrowsingModes() async {
        let manager = LongPressLinkAttachmentManager()
        let normalTab = Tab(fireTab: false)
        let fireTab = Tab(fireTab: true)
        let page = makeAttachmentPage()
        let normalOperation = startOperation("Normal tab", from: normalTab, page: page, using: manager)
        let fireOperation = startOperation("Fire tab", from: fireTab, using: manager)
        await fulfillment(of: [normalOperation.started, fireOperation.started], timeout: 1)

        manager.willStartBurning(fireRequest: FireRequest(options: .data, trigger: .manualFire, scope: .all, source: .browsing))

        await fulfillment(of: [normalOperation.finished, fireOperation.finished], timeout: 1)
        XCTAssertEqual(normalOperation.wasCancelled, true)
        XCTAssertEqual(fireOperation.wasCancelled, true)
        XCTAssertNil(page.webView.navigationDelegate)
    }

    func testFireWithoutDataLeavesOperationRunning() async {
        let manager = LongPressLinkAttachmentManager()
        let source = Tab(fireTab: false)
        let operation = startOperation("Source tab", from: source, using: manager)
        await fulfillment(of: [operation.started], timeout: 1)

        manager.willStartBurning(fireRequest: FireRequest(options: .tabs, trigger: .manualFire, scope: .all, source: .browsing))

        operation.finish()
        await fulfillment(of: [operation.finished], timeout: 1)
        XCTAssertEqual(operation.wasCancelled, false)
    }

    func testFireForSingleTabCancelsOnlyOperationsInItsBrowsingMode() async {
        let manager = LongPressLinkAttachmentManager()
        let source = Tab(fireTab: false)
        let fireTab = Tab(fireTab: true)
        let tabToBurn = TabViewModel(tab: Tab(fireTab: false), historyManager: MockHistoryManager())
        let normalOperation = startOperation("Normal tab", from: source, using: manager)
        let fireOperation = startOperation("Fire tab", from: fireTab, using: manager)
        await fulfillment(of: [normalOperation.started, fireOperation.started], timeout: 1)

        manager.willStartBurning(fireRequest: FireRequest(options: .data, trigger: .manualFire,
                                                        scope: .tab(viewModel: tabToBurn), source: .browsing))

        fireOperation.finish()
        await fulfillment(of: [normalOperation.finished, fireOperation.finished], timeout: 1)
        XCTAssertEqual(normalOperation.wasCancelled, true)
        XCTAssertEqual(fireOperation.wasCancelled, false)
    }

    func testCancellingClosedSourceTabLeavesOtherTabOperationRunning() async {
        let manager = LongPressLinkAttachmentManager()
        let closedTab = Tab(fireTab: false)
        let otherTab = Tab(fireTab: false)
        let closedOperation = startOperation("Closed tab", from: closedTab, using: manager)
        let otherOperation = startOperation("Other tab", from: otherTab, using: manager)
        await fulfillment(of: [closedOperation.started, otherOperation.started], timeout: 1)

        manager.cancel(from: closedTab)

        otherOperation.finish()
        await fulfillment(of: [closedOperation.finished, otherOperation.finished], timeout: 1)
        XCTAssertEqual(closedOperation.wasCancelled, true)
        XCTAssertEqual(otherOperation.wasCancelled, false)
    }

    func testReplacingOperationCancelsPreviousTaskButKeepsReusedPageAndReplacementActive() async {
        let manager = LongPressLinkAttachmentManager()
        let source = Tab(fireTab: false)
        let page = makeAttachmentPage()
        let original = startOperation("Original operation", from: source, page: page, using: manager)
        await fulfillment(of: [original.started], timeout: 1)

        let replacement = startOperation("Replacement operation", from: source, page: page, using: manager)

        await fulfillment(of: [original.finished, replacement.started], timeout: 1)
        XCTAssertEqual(original.wasCancelled, true)
        XCTAssertNil(replacement.wasCancelled)
        XCTAssertTrue(page.webView.navigationDelegate === page)

        manager.cancel(from: source)

        await fulfillment(of: [replacement.finished], timeout: 1)
        XCTAssertEqual(replacement.wasCancelled, true)
        XCTAssertNil(page.webView.navigationDelegate)
    }

    private func startOperation(_ name: String,
                                from source: Tab,
                                page: TabViewController? = nil,
                                using manager: LongPressLinkAttachmentManager) -> PendingOperation {
        let operation = PendingOperation(name: name)
        addTeardownBlock { operation.finish() }
        manager.start(from: source, page: page) {
            await operation.run()
        }
        return operation
    }

    private func makeAttachmentPage() -> TabViewController {
        let page = TabViewController.fake(customWebView: { MockWebView(frame: .zero, configuration: $0) })
        page.isLinkAttachmentPreview = true
        XCTAssertTrue(page.webView.navigationDelegate === page)
        addTeardownBlock { page.retireLinkAttachmentPage() }
        return page
    }

    @MainActor
    private final class PendingOperation {
        let started: XCTestExpectation
        let finished: XCTestExpectation
        private(set) var wasCancelled: Bool?
        private let gate: AsyncStream<Void>
        private let release: AsyncStream<Void>.Continuation

        init(name: String) {
            started = XCTestExpectation(description: "\(name) started")
            finished = XCTestExpectation(description: "\(name) finished")
            let (gate, release) = AsyncStream<Void>.makeStream()
            self.gate = gate
            self.release = release
        }

        func run() async {
            var iterator = gate.makeAsyncIterator()
            started.fulfill()
            _ = await iterator.next()
            wasCancelled = Task.isCancelled
            finished.fulfill()
        }

        func finish() {
            release.finish()
        }
    }
}
