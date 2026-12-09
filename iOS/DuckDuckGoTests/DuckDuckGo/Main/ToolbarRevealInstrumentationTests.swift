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

        instrumentation.begin(.pill, state: initial) { nil }
        instrumentation.begin(.scroll, state: initial) { nil }
        instrumentation.didUpdate(state: state(pose: .visible, animating: true))
        instrumentation.didUpdate(state: state(pose: .visible, scrolling: true))

        XCTAssertTrue(pixels.actualFireCalls.isEmpty)

        instrumentation.didUpdate(state: state(pose: .visible))
        instrumentation.interrupt(state: nil)

        XCTAssertEqual(pixels.actualFireCalls.count, 1)
        let call = try XCTUnwrap(pixels.actualFireCalls.first)
        XCTAssertEqual(call.frequency, .standard)
        XCTAssertEqual(call.pixel.name, "toolbar_reveal_outcome")
        XCTAssertEqual(call.pixel.parameters, [
            "trigger": "pill",
            "outcome": "revealed",
            "position": "bottom",
            "startPose": "hidden",
            "pose": "visible",
            "startedDuringScroll": "true",
            "animating": "false",
            "scrolling": "false",
            "webKeyboard": "false",
            "interactionDisabled": "false",
            "delegateAttached": "true",
            "pillAvailable": "true",
            "interactiveInsets": "false",
            "deferredInsets": "false"
        ])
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

        instrumentation.begin(.scroll, state: state(scrolling: true, position: .top)) {
            reachedDeadline.fulfill()
            return self.state(
                pose: .partial,
                animating: true,
                delegateAttached: false,
                pillAvailable: false,
                interactiveInsets: true,
                deferredInsets: true,
                position: .top
            )
        }
        await fulfillment(of: [reachedDeadline], timeout: 1)

        XCTAssertEqual(intervals, [2_000_000_000, 3_000_000_000])
        XCTAssertEqual(pixels.actualFireCalls.count, 1)
        let parameters = try XCTUnwrap(pixels.actualFireCalls.first?.pixel.parameters)
        XCTAssertEqual(parameters["outcome"], "still_hidden")
        XCTAssertEqual(parameters["trigger"], "scroll")
        XCTAssertEqual(parameters["position"], "top")
        XCTAssertEqual(parameters["pose"], "partial")
        XCTAssertEqual(parameters["animating"], "true")
        XCTAssertEqual(parameters["delegateAttached"], "false")
        XCTAssertEqual(parameters["pillAvailable"], "false")
        XCTAssertEqual(parameters["interactiveInsets"], "true")
        XCTAssertEqual(parameters["deferredInsets"], "true")
    }

    func testReportsKeyboardSuppressionSeparatelyFromARevealFailure() async {
        let pixels = PixelKitMock()
        let checkedChrome = expectation(description: "checked chrome")
        let instrumentation = ToolbarRevealInstrumentation(isEnabled: { true }, pixelFiring: pixels, isSampled: true, sleep: { _ in })

        instrumentation.begin(.bottomTap, state: state()) {
            checkedChrome.fulfill()
            return self.state(webKeyboard: true, interactionDisabled: true)
        }
        await fulfillment(of: [checkedChrome], timeout: 1)

        XCTAssertEqual(pixels.actualFireCalls.count, 1)
        XCTAssertEqual(pixels.actualFireCalls.first?.pixel.parameters?["outcome"], "suppressed")
        XCTAssertEqual(pixels.actualFireCalls.first?.pixel.parameters?["trigger"], "bottom_tap")
    }

    func testActiveScrollingAtDeadlineDoesNotCountAsARevealFailure() async {
        let pixels = PixelKitMock()
        let reachedDeadline = expectation(description: "checked chrome twice")
        reachedDeadline.expectedFulfillmentCount = 2
        let instrumentation = ToolbarRevealInstrumentation(isEnabled: { true }, pixelFiring: pixels, isSampled: true, sleep: { _ in })
        let scrollingState = state(scrolling: true)

        instrumentation.begin(.scroll, state: scrollingState) {
            reachedDeadline.fulfill()
            return scrollingState
        }
        await fulfillment(of: [reachedDeadline], timeout: 1)

        XCTAssertEqual(pixels.actualFireCalls.count, 1)
        XCTAssertEqual(pixels.actualFireCalls.first?.pixel.parameters?["outcome"], "interrupted")
        XCTAssertEqual(pixels.actualFireCalls.first?.pixel.parameters?["scrolling"], "true")
    }

    func testContextChangeInterruptsPendingReveal() {
        let pixels = PixelKitMock()
        let instrumentation = ToolbarRevealInstrumentation(isEnabled: { true }, pixelFiring: pixels, isSampled: true)
        instrumentation.begin(.pill, state: state()) { nil }

        instrumentation.interrupt(state: state(pose: .partial))
        instrumentation.didUpdate(state: state(pose: .visible))

        XCTAssertEqual(pixels.actualFireCalls.count, 1)
        XCTAssertEqual(pixels.actualFireCalls.first?.pixel.parameters?["outcome"], "interrupted")
        XCTAssertEqual(pixels.actualFireCalls.first?.pixel.parameters?["pose"], "partial")
    }

    func testHonorsRuntimeFlagChangesAndCapsReportsInSampledSession() {
        let pixels = PixelKitMock()
        var enabled = false
        let instrumentation = ToolbarRevealInstrumentation(isEnabled: { enabled }, pixelFiring: pixels, isSampled: true)

        instrumentation.begin(.pill, state: state()) { nil }
        XCTAssertFalse(instrumentation.hasPendingAttempt)

        enabled = true
        instrumentation.begin(.pill, state: state()) { nil }
        enabled = false
        instrumentation.didUpdate(state: state(pose: .visible))

        XCTAssertFalse(instrumentation.hasPendingAttempt)
        XCTAssertTrue(pixels.actualFireCalls.isEmpty)

        enabled = true
        for _ in 0..<4 {
            instrumentation.begin(.pill, state: state()) { nil }
            instrumentation.didUpdate(state: state(pose: .visible))
        }

        XCTAssertEqual(pixels.actualFireCalls.count, 3)
        XCTAssertFalse(instrumentation.canBeginAttempt)
    }

    func testDoesNotTrackAnUnsampledSession() {
        let pixels = PixelKitMock()
        let instrumentation = ToolbarRevealInstrumentation(isEnabled: { true }, pixelFiring: pixels, isSampled: false)

        instrumentation.begin(.pill, state: state()) { nil }
        instrumentation.didUpdate(state: state(pose: .visible))

        XCTAssertFalse(instrumentation.hasPendingAttempt)
        XCTAssertTrue(pixels.actualFireCalls.isEmpty)
    }

    private func state(pose: ToolbarRevealInstrumentation.Pose = .hidden,
                       animating: Bool = false,
                       scrolling: Bool = false,
                       webKeyboard: Bool = false,
                       interactionDisabled: Bool = false,
                       delegateAttached: Bool = true,
                       pillAvailable: Bool = true,
                       interactiveInsets: Bool = false,
                       deferredInsets: Bool = false,
                       position: AddressBarPosition = .bottom) -> ToolbarRevealInstrumentation.State {
        ToolbarRevealInstrumentation.State(
            position: position,
            pose: pose,
            animating: animating,
            scrolling: scrolling,
            webKeyboard: webKeyboard,
            interactionDisabled: interactionDisabled,
            delegateAttached: delegateAttached,
            pillAvailable: pillAvailable,
            interactiveInsets: interactiveInsets,
            deferredInsets: deferredInsets
        )
    }
}
