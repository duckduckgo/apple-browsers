//
//  ToolbarRevealInstrumentationTests.swift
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
@testable import DuckDuckGo
@_spi(Testing) import PixelKit

@MainActor
final class ToolbarRevealInstrumentationTests: XCTestCase {

    func testRecordsOneRevealAfterAnimationAndScrollingSettle() throws {
        let pixels = PixelKitMock()
        let instrumentation = ToolbarRevealInstrumentation(isEnabled: { true }, pixelFiring: pixels, isSampled: true)
        let initial = state(scrolling: true)

        instrumentation.begin(state: initial) { nil }
        instrumentation.begin(state: initial) { nil }
        instrumentation.didUpdate(state: state(isVisible: true, animating: true))
        instrumentation.didUpdate(state: state(isVisible: true, scrolling: true))

        XCTAssertTrue(pixels.actualFireCalls.isEmpty)

        instrumentation.didUpdate(state: state(isVisible: true))
        instrumentation.interrupt()

        XCTAssertEqual(pixels.actualFireCalls.count, 1)
        let call = try XCTUnwrap(pixels.actualFireCalls.first)
        XCTAssertEqual(call.frequency, .standard)
        XCTAssertEqual(call.pixel.name, "toolbar_reveal_succeeded")
        XCTAssertNil(call.pixel.parameters)
        XCTAssertNil(call.pixel.standardParameters)
    }

    func testReportsAPartialMorphThatNeverSettlesByTheDeadline() async throws {
        let pixels = PixelKitMock()
        let reachedDeadline = expectation(description: "checked chrome twice")
        reachedDeadline.expectedFulfillmentCount = 2
        var intervals: [UInt64] = []
        let instrumentation = ToolbarRevealInstrumentation(
            isEnabled: { true },
            pixelFiring: pixels,
            isSampled: true,
            sleep: { intervals.append($0) }
        )

        instrumentation.begin(state: state(scrolling: true, delegateAttached: true)) {
            reachedDeadline.fulfill()
            return self.state(animating: true, delegateAttached: false)
        }
        await fulfillment(of: [reachedDeadline], timeout: 1)

        XCTAssertEqual(intervals, [2_000_000_000, 3_000_000_000])
        XCTAssertEqual(pixels.actualFireCalls.count, 1)
        let call = try XCTUnwrap(pixels.actualFireCalls.first)
        XCTAssertEqual(call.frequency, .standard)
        XCTAssertEqual(call.pixel.name, "toolbar_reveal_missed")
        XCTAssertEqual(call.pixel.parameters, ["delegateAttached": "false"])
        XCTAssertNil(call.pixel.standardParameters)
        XCTAssertFalse(instrumentation.canBeginAttempt)
    }

    func testSettledMissReportsAnAttachedDelegateAtTheFirstCheck() async throws {
        let pixels = PixelKitMock()
        let checkedChrome = expectation(description: "checked chrome")
        var intervals: [UInt64] = []
        let instrumentation = ToolbarRevealInstrumentation(
            isEnabled: { true },
            pixelFiring: pixels,
            isSampled: true,
            sleep: { intervals.append($0) }
        )

        instrumentation.begin(state: state()) {
            checkedChrome.fulfill()
            return self.state()
        }
        await fulfillment(of: [checkedChrome], timeout: 1)

        XCTAssertEqual(intervals, [2_000_000_000])
        XCTAssertEqual(pixels.actualFireCalls.count, 1)
        let call = try XCTUnwrap(pixels.actualFireCalls.first)
        XCTAssertEqual(call.pixel.name, "toolbar_reveal_missed")
        XCTAssertEqual(call.pixel.parameters, ["delegateAttached": "true"])
    }

    func testMissingSnapshotDiscardsAttempt() async {
        let pixels = PixelKitMock()
        let checkedChrome = expectation(description: "checked chrome")
        let instrumentation = ToolbarRevealInstrumentation(isEnabled: { true }, pixelFiring: pixels, isSampled: true, sleep: { _ in })

        instrumentation.begin(state: state()) {
            checkedChrome.fulfill()
            return nil
        }
        await fulfillment(of: [checkedChrome], timeout: 1)

        XCTAssertTrue(pixels.actualFireCalls.isEmpty)
        XCTAssertTrue(instrumentation.canBeginAttempt)
    }

    func testActiveScrollingAtDeadlineDoesNotCountAsARevealFailure() async {
        let pixels = PixelKitMock()
        let reachedDeadline = expectation(description: "checked chrome twice")
        reachedDeadline.expectedFulfillmentCount = 2
        let instrumentation = ToolbarRevealInstrumentation(isEnabled: { true }, pixelFiring: pixels, isSampled: true, sleep: { _ in })
        let scrollingState = state(scrolling: true)

        instrumentation.begin(state: scrollingState) {
            reachedDeadline.fulfill()
            return scrollingState
        }
        await fulfillment(of: [reachedDeadline], timeout: 1)

        XCTAssertTrue(pixels.actualFireCalls.isEmpty)
        XCTAssertTrue(instrumentation.canBeginAttempt)
    }

    func testContextChangeInterruptsPendingReveal() {
        let pixels = PixelKitMock()
        let instrumentation = ToolbarRevealInstrumentation(isEnabled: { true }, pixelFiring: pixels, isSampled: true)
        instrumentation.begin(state: state()) { nil }

        instrumentation.interrupt()
        instrumentation.didUpdate(state: state(isVisible: true))

        XCTAssertTrue(pixels.actualFireCalls.isEmpty)
        XCTAssertTrue(instrumentation.canBeginAttempt)
    }

    func testHonorsRuntimeFlagChangesAndCapsReportsInSampledSession() {
        let pixels = PixelKitMock()
        var enabled = false
        let instrumentation = ToolbarRevealInstrumentation(isEnabled: { enabled }, pixelFiring: pixels, isSampled: true)

        instrumentation.begin(state: state()) { nil }
        XCTAssertFalse(instrumentation.hasPendingAttempt)

        enabled = true
        instrumentation.begin(state: state()) { nil }
        enabled = false
        instrumentation.didUpdate(state: state(isVisible: true))

        XCTAssertFalse(instrumentation.hasPendingAttempt)
        XCTAssertTrue(pixels.actualFireCalls.isEmpty)

        enabled = true
        for _ in 0..<2 {
            instrumentation.begin(state: state()) { nil }
            instrumentation.didUpdate(state: state(isVisible: true))
        }

        XCTAssertEqual(pixels.actualFireCalls.count, 1)
        XCTAssertFalse(instrumentation.canBeginAttempt)
    }

    func testDoesNotTrackAnUnsampledSession() {
        let pixels = PixelKitMock()
        let instrumentation = ToolbarRevealInstrumentation(isEnabled: { true }, pixelFiring: pixels, isSampled: false)

        instrumentation.begin(state: state()) { nil }
        instrumentation.didUpdate(state: state(isVisible: true))

        XCTAssertFalse(instrumentation.hasPendingAttempt)
        XCTAssertTrue(pixels.actualFireCalls.isEmpty)
    }

    private func state(isVisible: Bool = false,
                       animating: Bool = false,
                       scrolling: Bool = false,
                       delegateAttached: Bool = true) -> ToolbarRevealInstrumentation.State {
        ToolbarRevealInstrumentation.State(
            isVisible: isVisible,
            animating: animating,
            scrolling: scrolling,
            delegateAttached: delegateAttached
        )
    }
}
