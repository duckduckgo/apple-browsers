//
//  BarsAnimatorTests.swift
//  DuckDuckGo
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

import XCTest
import PrivacyDashboard

@testable import DuckDuckGo

class BarsAnimatorTests: XCTestCase {

    func testChromeManagerDetachDisconnectsScrollView() {
        let manager = BrowserChromeManager()
        let delegate = BrowserChromeDelegateMock()
        delegate.isFloatingChromeEnabled = true
        manager.delegate = delegate
        let scrollView = mockScrollView()
        manager.attach(to: scrollView)
        XCTAssertTrue(scrollView.delegate === manager)

        manager.detach()

        XCTAssertNil(scrollView.delegate)
    }

    func testChromeManagerDetachPreservesReplacementDelegate() {
        let manager = BrowserChromeManager()
        let delegate = BrowserChromeDelegateMock()
        delegate.isFloatingChromeEnabled = true
        manager.delegate = delegate
        let replacement = BrowserChromeManager()
        let scrollView = mockScrollView()
        manager.attach(to: scrollView)
        scrollView.delegate = replacement

        manager.detach()

        XCTAssertTrue(scrollView.delegate === replacement)
    }

    func testChromeManagerIgnoresScrollEndAfterDetach() {
        let manager = BrowserChromeManager()
        let delegate = BrowserChromeDelegateMock()
        delegate.isFloatingChromeEnabled = true
        delegate.canHideBars = true
        manager.delegate = delegate
        let scrollView = mockTallScrollView()
        manager.attach(to: scrollView)
        manager.detach()
        var targetOffset = CGPoint.zero

        manager.scrollViewWillEndDragging(scrollView, withVelocity: CGPoint(x: 0, y: -1), targetContentOffset: &targetOffset)

        XCTAssertTrue(delegate.receivedMessages.isEmpty)
    }

    func testChromeManagerIgnoresOldScrollViewAfterReattach() {
        let manager = BrowserChromeManager()
        let delegate = BrowserChromeDelegateMock()
        delegate.isFloatingChromeEnabled = true
        delegate.canHideBars = true
        manager.delegate = delegate
        let oldScrollView = mockTallScrollView()
        let newScrollView = mockTallScrollView()
        manager.attach(to: oldScrollView)
        manager.attach(to: newScrollView)
        var targetOffset = CGPoint.zero

        manager.scrollViewWillEndDragging(oldScrollView, withVelocity: CGPoint(x: 0, y: -1), targetContentOffset: &targetOffset)

        XCTAssertNil(oldScrollView.delegate)
        XCTAssertTrue(delegate.receivedMessages.isEmpty)

        manager.scrollViewWillEndDragging(newScrollView, withVelocity: CGPoint(x: 0, y: -1), targetContentOffset: &targetOffset)
        manager.scrollViewDidEndDecelerating(newScrollView)

        XCTAssertEqual(delegate.receivedMessages, [.setBarsVisibility(1)])
        XCTAssertTrue(delegate.lastVisibilityUpdateWasAnimated)
    }

    func testChromeManagerIgnoresOldDecelerationAfterReattach() {
        let manager = BrowserChromeManager()
        let delegate = BrowserChromeDelegateMock()
        delegate.canHideBars = true
        delegate.isFloatingChromeEnabled = true
        manager.delegate = delegate
        let oldScrollView = mockTallScrollView()
        let newScrollView = mockTallScrollView()
        manager.attach(to: oldScrollView)
        manager.attach(to: newScrollView)
        var targetOffset = CGPoint.zero
        manager.scrollViewWillBeginDragging(newScrollView)
        manager.scrollViewWillEndDragging(newScrollView, withVelocity: CGPoint(x: 0, y: -1), targetContentOffset: &targetOffset)

        manager.scrollViewDidEndDecelerating(oldScrollView)

        XCTAssertTrue(delegate.receivedMessages.isEmpty)

        manager.scrollViewDidEndDecelerating(newScrollView)

        XCTAssertEqual(delegate.receivedMessages, [.setBarsVisibility(1)])
    }

    func testChromeManagerRevealsHiddenFloatingBarsWhenThePageJumpsToItsRoundedTop() {
        let (manager, delegate, scrollView) = makeChromeManagerWithHiddenFloatingBars(topInset: 44.0005)
        let top = -scrollView.adjustedContentInset.top

        scrollView.contentOffset.y = top + 20
        manager.scrollViewDidScroll(scrollView)
        XCTAssertTrue(delegate.receivedMessages.isEmpty)

        scrollView.contentOffset.y = -44
        XCTAssertGreaterThan(scrollView.contentOffset.y, top)
        manager.scrollViewDidScroll(scrollView)

        XCTAssertEqual(delegate.receivedMessages, [.setBarsVisibility(1)])
    }

    func testChromeManagerRevealsHiddenFloatingBarsWhenDraggingStartsAtTheTopWithoutBounce() {
        let (manager, delegate, scrollView) = makeChromeManagerWithHiddenFloatingBars()
        scrollView.bounces = false
        scrollView.delegate = nil
        scrollView.contentOffset.y = -scrollView.adjustedContentInset.top
        scrollView.delegate = manager

        manager.scrollViewWillBeginDragging(scrollView)

        XCTAssertEqual(delegate.receivedMessages, [.setBarsVisibility(1)])
    }

    func testChromeManagerCapturesPageTopRevealBeforeToolbarBecomesVisible() {
        let (manager, delegate, scrollView) = makeChromeManagerWithHiddenFloatingBars()
        scrollView.delegate = nil
        scrollView.contentOffset.y = -scrollView.adjustedContentInset.top
        scrollView.delegate = manager
        var captures = 0
        var didReport = false
        manager.makeToolbarRevealScrollAttempt = {
            XCTAssertTrue(delegate.receivedMessages.isEmpty)
            captures += 1
            return { didReport = true }
        }

        manager.scrollViewWillBeginDragging(scrollView)

        XCTAssertEqual(captures, 1)
        XCTAssertEqual(delegate.receivedMessages, [.setBarsVisibility(1)])
        XCTAssertFalse(didReport)
    }

    func testChromeManagerKeepsFloatingBarsHiddenAtTheTopWhenScrollInteractionIsDisabled() {
        let (manager, delegate, scrollView) = makeChromeManagerWithHiddenFloatingBars()
        delegate.isChromeScrollInteractionDisabled = true

        scrollView.contentOffset.y = -scrollView.adjustedContentInset.top
        manager.scrollViewDidScroll(scrollView)
        manager.scrollViewWillBeginDragging(scrollView)

        XCTAssertTrue(delegate.receivedMessages.isEmpty)
    }

    func testChromeManagerKeepsFloatingBarsHiddenAtTheTopInMinimalChromeLayout() {
        let (manager, delegate, scrollView) = makeChromeManagerWithHiddenFloatingBars()
        delegate.isInMinimalChromeLayout = true

        scrollView.contentOffset.y = -scrollView.adjustedContentInset.top
        manager.scrollViewDidScroll(scrollView)
        manager.scrollViewWillBeginDragging(scrollView)

        XCTAssertTrue(delegate.receivedMessages.isEmpty)
    }

    private func makeChromeManagerWithHiddenFloatingBars(topInset: CGFloat = 44) -> (BrowserChromeManager, BrowserChromeDelegateMock, UIScrollView) {
        let manager = BrowserChromeManager()
        let delegate = BrowserChromeDelegateMock()
        delegate.isFloatingChromeEnabled = true
        delegate.canHideBars = true
        manager.delegate = delegate
        let scrollView = mockTallScrollView()
        scrollView.contentInsetAdjustmentBehavior = .never
        scrollView.contentInset.top = topInset
        scrollView.contentOffset.y = 300
        manager.attach(to: scrollView)

        manager.scrollViewWillBeginDragging(scrollView)
        var targetOffset = scrollView.contentOffset
        manager.scrollViewWillEndDragging(scrollView, withVelocity: CGPoint(x: 0, y: 1), targetContentOffset: &targetOffset)
        manager.scrollViewDidEndDecelerating(scrollView)
        XCTAssertEqual(delegate.receivedMessages, [.setBarsVisibility(0)])
        delegate.currentBarsVisibility = 0
        delegate.isToolbarHidden = true
        delegate.receivedMessages.removeAll()
        manager.scrollViewDidScroll(scrollView)
        return (manager, delegate, scrollView)
    }

    func testClassicChromeKeepsScrollDelegateAfterDetach() {
        let manager = BrowserChromeManager()
        let delegate = BrowserChromeDelegateMock()
        delegate.isFloatingChromeEnabled = false
        manager.delegate = delegate
        let scrollView = mockScrollView()
        manager.attach(to: scrollView)

        manager.detach()

        XCTAssertTrue(scrollView.delegate === manager)
    }

    func testClassicChromeHandlesScrollCallbacksAfterReattachmentAndDetach() {
        let manager = BrowserChromeManager()
        let delegate = BrowserChromeDelegateMock()
        delegate.isFloatingChromeEnabled = false
        delegate.canHideBars = true
        manager.delegate = delegate
        let scrollView = mockTallScrollView()
        let replacement = mockTallScrollView()
        manager.attach(to: scrollView)
        manager.attach(to: replacement)
        var targetOffset = CGPoint.zero

        manager.scrollViewWillEndDragging(scrollView, withVelocity: CGPoint(x: 0, y: -1), targetContentOffset: &targetOffset)
        XCTAssertEqual(delegate.receivedMessages, [.setBarsVisibility(1)])
        XCTAssertTrue(scrollView.delegate === manager)

        manager.detach()
        manager.scrollViewWillEndDragging(replacement, withVelocity: CGPoint(x: 0, y: -1), targetContentOffset: &targetOffset)
        XCTAssertEqual(delegate.receivedMessages, [.setBarsVisibility(1), .setBarsVisibility(1)])
    }

    func testScheduledInsetRetryStopsWhenFloatingChromeIsDisabled() {
        let manager = BrowserChromeManager()
        let delegate = BrowserChromeDelegateMock()
        delegate.isFloatingChromeEnabled = true
        manager.delegate = delegate
        let scrollView = mockTallScrollView()
        manager.attach(to: scrollView)
        var retries = 0
        manager.onScrollStateChanged = { retries += 1 }

        manager.scrollViewDidEndDragging(scrollView, willDecelerate: false)
        delegate.isFloatingChromeEnabled = false
        manager.scrollViewDidScroll(scrollView)
        manager.scrollViewDidEndDecelerating(scrollView)
        let queueDrained = expectation(description: "Scheduled retry processed")
        DispatchQueue.main.async { queueDrained.fulfill() }
        wait(for: [queueDrained], timeout: 1)

        XCTAssertEqual(retries, 0)
    }

    func testFloatingScrollEndRetriesInsetsWhenChromeUpdatesAreBlocked() {
        for (canHideBars, isDisabled) in [(false, false), (true, true)] {
            let manager = BrowserChromeManager()
            let delegate = BrowserChromeDelegateMock()
            delegate.isFloatingChromeEnabled = true
            delegate.canHideBars = canHideBars
            delegate.isChromeScrollInteractionDisabled = isDisabled
            manager.delegate = delegate
            let scrollView = mockTallScrollView()
            manager.attach(to: scrollView)
            var retries = 0
            manager.onScrollStateChanged = { retries += 1 }

            manager.scrollViewDidEndDecelerating(scrollView)

            XCTAssertEqual(retries, 1)
            XCTAssertTrue(delegate.receivedMessages.isEmpty)
        }
    }

    func testScrollStateCallbacksIgnoreOldScrollViewAndClassicUI() {
        for isFloating in [false, true] {
            let manager = BrowserChromeManager()
            let delegate = BrowserChromeDelegateMock()
            delegate.isFloatingChromeEnabled = isFloating
            manager.delegate = delegate
            let oldScrollView = mockTallScrollView()
            let currentScrollView = mockTallScrollView()
            manager.attach(to: oldScrollView)
            manager.attach(to: currentScrollView)
            var retries = 0
            manager.onScrollStateChanged = { retries += 1 }

            manager.scrollViewDidScroll(oldScrollView)
            manager.scrollViewDidEndDragging(oldScrollView, willDecelerate: false)
            manager.scrollViewDidEndDecelerating(oldScrollView)
            XCTAssertEqual(retries, 0)

            manager.scrollViewDidScroll(currentScrollView)
            manager.scrollViewDidEndDecelerating(currentScrollView)
            if !isFloating {
                manager.scrollViewDidEndDragging(currentScrollView, willDecelerate: false)
                let queueDrained = expectation(description: "Classic drag callback processed")
                DispatchQueue.main.async { queueDrained.fulfill() }
                wait(for: [queueDrained], timeout: 1)
            }
            XCTAssertEqual(retries, isFloating ? 2 : 0)
        }
    }

    func testFloatingDragWithoutDecelerationRetriesInsetsAfterCallbackReturns() {
        let manager = BrowserChromeManager()
        let delegate = BrowserChromeDelegateMock()
        delegate.isFloatingChromeEnabled = true
        delegate.isChromeScrollInteractionDisabled = true
        manager.delegate = delegate
        let scrollView = mockTallScrollView()
        manager.attach(to: scrollView)
        let retried = expectation(description: "Insets retried after dragging state clears")
        var callbackReturned = false
        manager.onScrollStateChanged = {
            XCTAssertTrue(callbackReturned)
            retried.fulfill()
        }

        manager.scrollViewDidEndDragging(scrollView, willDecelerate: false)
        callbackReturned = true

        wait(for: [retried], timeout: 1)
    }

    func testScheduledInsetRetryIgnoresReattachmentAndNewDrag() {
        for reattach in [false, true] {
            let manager = BrowserChromeManager()
            let delegate = BrowserChromeDelegateMock()
            delegate.isFloatingChromeEnabled = true
            manager.delegate = delegate
            let scrollView = mockTallScrollView()
            let replacement = mockTallScrollView()
            manager.attach(to: scrollView)
            var retries = 0
            manager.onScrollStateChanged = { retries += 1 }

            manager.scrollViewDidEndDragging(scrollView, willDecelerate: false)
            if reattach {
                manager.attach(to: replacement)
            } else {
                manager.scrollViewWillBeginDragging(scrollView)
            }
            let queueDrained = expectation(description: "Scheduled retry processed")
            DispatchQueue.main.async { queueDrained.fulfill() }
            wait(for: [queueDrained], timeout: 1)

            XCTAssertEqual(retries, 0)
        }
    }

    func testDidStartScrollingUpdatesPositionCorrectly() {
        let (sut, delegate) = makeSUT()
        let scrollView = mockScrollView()
        let initialYposition = sut.draggingStartPosY

        scrollView.contentOffset.y = -100
        sut.didStartScrolling(in: scrollView)

        XCTAssertEqual(initialYposition, 0.0)
        XCTAssertEqual(sut.draggingStartPosY, -100)

        XCTAssertEqual(delegate.receivedMessages, [])
    }

    func testBarStateRevealedWhenScrollDownUpdatesToHiddenState() {
        let (sut, delegate) = makeSUT()
        let scrollView = mockScrollView()

        scrollView.contentOffset.y = 100
        sut.didStartScrolling(in: scrollView)
        XCTAssertEqual(sut.barsState, .revealed)

        scrollView.contentOffset.y = 200
        sut.didScroll(in: scrollView)
        XCTAssertEqual(sut.barsState, .transitioning)

        scrollView.contentOffset.y = 300
        sut.didScroll(in: scrollView)
        XCTAssertEqual(sut.barsState, .hidden)
        XCTAssertEqual(delegate.receivedMessages.last, .setBarsVisibility(0.0))

    }

    func testBarStateHiddenWhenScrollDownKeepsHiddenState() {
        let (sut, delegate) = makeSUT()
        let scrollView = mockScrollView()

        scrollView.contentOffset.y = 100
        sut.didStartScrolling(in: scrollView)
        XCTAssertEqual(sut.barsState, .revealed)

        scrollView.contentOffset.y = 200
        sut.didScroll(in: scrollView)
        XCTAssertEqual(sut.barsState, .transitioning)

        scrollView.contentOffset.y = 300
        sut.didScroll(in: scrollView)
        XCTAssertEqual(sut.barsState, .hidden)

        scrollView.contentOffset.y = 100
        sut.didScroll(in: scrollView)
        XCTAssertEqual(sut.barsState, .hidden)

        XCTAssertEqual(delegate.receivedMessages.count, 2)
        XCTAssertLessThan(delegate.receivedMessages.first?.percent ?? 2.0, 1.0, "Message should be .setBarsVisibility(< 1.0), got \(delegate.receivedMessages)")
        XCTAssertEqual(delegate.receivedMessages.last, .setBarsVisibility(0.0), "Message should be .setBarsVisibility(0.0), got \(delegate.receivedMessages)")
    }

    func testBarStateHiddenWhenScrollUpUpdatesToRevealedState() throws {
        let (sut, delegate) = makeSUT()
        let scrollView = mockScrollView()

        scrollView.contentOffset.y = 100
        sut.didStartScrolling(in: scrollView)
        XCTAssertEqual(sut.barsState, .revealed)

        scrollView.contentOffset.y = 200
        sut.didScroll(in: scrollView)
        XCTAssertEqual(sut.barsState, .transitioning)

        scrollView.contentOffset.y = 400
        sut.didScroll(in: scrollView)
        XCTAssertEqual(sut.barsState, .hidden)

        scrollView.contentOffset.y = -100
        sut.didStartScrolling(in: scrollView)
        sut.didScroll(in: scrollView)
        XCTAssertEqual(sut.barsState, .transitioning)

        scrollView.contentOffset.y = -150
        sut.didScroll(in: scrollView)
        XCTAssertEqual(sut.barsState, .revealed)

        // Verify message pattern: first some 0.0 values, then some 1.0 values
        XCTAssertTrue(delegate.receivedMessages.count >= 4, "Expected at least 4 messages, got \(delegate.receivedMessages.count)")

        // Find where the transition from 0.0 to 1.0 happens
        let transitionIndex = delegate.receivedMessages.firstIndex {
            if case .setBarsVisibility(1.0) = $0 { return true } else { return false }
        }

        let index = try XCTUnwrap(transitionIndex, "Expected to find at least one .setBarsVisibility(1.0) message")

        // Check that all messages before transition are 0.0
        let beforeTransition = delegate.receivedMessages[0..<index]
        XCTAssertTrue(beforeTransition.allSatisfy { $0.percent ?? 2.0 <= 1 },
                      "All messages before transition should be .setBarsVisibility(<= 1), got \(beforeTransition)")

        // Check that all messages after and including transition are 1.0
        let afterTransition = delegate.receivedMessages[index...]
        XCTAssertTrue(afterTransition.allSatisfy { $0 == .setBarsVisibility(1.0) },
                      "All messages after transition should be .setBarsVisibility(1.0), got \(afterTransition)")
    }

    func testBarStateRevealedWhenScrollUpDoNotChangeCurrentState() {
        let (sut, delegate) = makeSUT()
        let scrollView = mockScrollView()

        scrollView.contentOffset.y = 100
        sut.didStartScrolling(in: scrollView)
        XCTAssertEqual(sut.barsState, .revealed)

        scrollView.contentOffset.y = 50
        sut.didScroll(in: scrollView)
        XCTAssertEqual(sut.barsState, .revealed)

        scrollView.contentOffset.y = -50
        sut.didScroll(in: scrollView)
        XCTAssertEqual(sut.barsState, .revealed)

        XCTAssertEqual(delegate.receivedMessages, [])
    }

    // Force-revealing must reset the state from .hidden back to .revealed. The error-page reveal
    // relies on this (routed through chromeManager.reset) so the bars can't get stuck hidden.
    func testRevealBarsResetsHiddenStateToRevealed() {
        let (sut, delegate) = makeSUT()
        let scrollView = mockScrollView()

        scrollView.contentOffset.y = 100
        sut.didStartScrolling(in: scrollView)
        scrollView.contentOffset.y = 200
        sut.didScroll(in: scrollView)
        scrollView.contentOffset.y = 300
        sut.didScroll(in: scrollView)
        XCTAssertEqual(sut.barsState, .hidden)

        sut.revealBars(animated: true)

        XCTAssertEqual(sut.barsState, .revealed)
        XCTAssertEqual(delegate.receivedMessages.last, .setBarsVisibility(1.0))
    }

    // After a force-reveal a trailing scroll-end must not re-hide the bars (the stuck "no buttons" bug).
    func testRevealedBarsAreNotReHiddenByTrailingScrollEnd() {
        let (sut, delegate) = makeSUT()
        let scrollView = mockScrollView()

        scrollView.contentOffset.y = 100
        sut.didStartScrolling(in: scrollView)
        scrollView.contentOffset.y = 200
        sut.didScroll(in: scrollView)
        scrollView.contentOffset.y = 300
        sut.didScroll(in: scrollView)
        XCTAssertEqual(sut.barsState, .hidden)

        sut.revealBars(animated: true)
        XCTAssertEqual(sut.barsState, .revealed)

        scrollView.contentOffset.y = 100
        sut.didFinishScrolling(in: scrollView, velocity: 0)

        XCTAssertEqual(sut.barsState, .revealed)
        XCTAssertEqual(delegate.receivedMessages.last, .setBarsVisibility(1.0))
    }

    // The fast-step/catch-up animation logic added for floating chrome is gated on
    // `isFloatingChromeEnabled`; legacy (non-floating) chrome must keep tracking scroll 1:1 with no
    // animation regardless of how large a single jump is.
    func testWhenLegacyChromeThenMidRangeJumpsAreNotAnimated() {
        let (sut, delegate) = makeSUT()
        let scrollView = mockScrollView()

        scrollView.contentOffset.y = 100
        sut.didStartScrolling(in: scrollView)
        XCTAssertEqual(sut.barsState, .revealed)

        scrollView.contentOffset.y = 100 + delegate.toolbarHeight + delegate.omniBar.barView.expectedHeight
        sut.didScroll(in: scrollView)

        XCTAssertEqual(sut.barsState, .transitioning)
        XCTAssertFalse(delegate.lastVisibilityUpdateWasAnimated, "legacy chrome must not use the floating fast-step/catch-up logic")
    }
}

class BarsAnimatorFloatingTests: XCTestCase {

    private let travel = BarsAnimator.Metrics.floatingTransitionTravel

    func testWhenScrollingTheFullTravelDistanceThenBarsAreFullyHidden() {
        let (sut, delegate, clock) = makeFloatingSUT()
        let scrollView = mockTallScrollView()

        scrollView.contentOffset.y = 0
        sut.didStartScrolling(in: scrollView)

        scroll(sut, scrollView, clock, to: stride(from: 10.0, through: travel, by: 10.0))

        XCTAssertEqual(sut.barsState, .hidden)
        XCTAssertEqual(delegate.receivedMessages.last, .setBarsVisibility(0.0))
    }

    func testWhenScrollingHalfTheTravelDistanceThenBarsAreHalfVisible() throws {
        let (sut, delegate, clock) = makeFloatingSUT()
        let scrollView = mockTallScrollView()
        let halfTravel = travel / 2

        scrollView.contentOffset.y = 0
        sut.didStartScrolling(in: scrollView)
        scroll(sut, scrollView, clock, to: stride(from: halfTravel / 4, through: halfTravel, by: halfTravel / 4))

        XCTAssertEqual(sut.barsState, .transitioning)
        XCTAssertEqual(try XCTUnwrap(delegate.receivedMessages.last?.percent), 0.5, accuracy: 0.001)
    }

    func testWhenBarHeightDiffersThenTravelDistanceIsUnchanged() throws {
        var finalPercents: [CGFloat] = []
        let halfTravel = travel / 2

        for toolbarHeight in [CGFloat(128), CGFloat(62)] {
            let (sut, delegate, clock) = makeFloatingSUT()
            delegate.toolbarHeight = toolbarHeight
            let scrollView = mockTallScrollView()

            scrollView.contentOffset.y = 0
            sut.didStartScrolling(in: scrollView)
            scroll(sut, scrollView, clock, to: stride(from: halfTravel / 4, through: halfTravel, by: halfTravel / 4))

            finalPercents.append(try XCTUnwrap(delegate.receivedMessages.last?.percent))
        }

        XCTAssertEqual(finalPercents[0], finalPercents[1], accuracy: 0.001)
    }

    func testWhenFrameStepSizeDiffersThenFinalProgressIsUnchanged() throws {
        var finalPercents: [CGFloat] = []
        let halfTravel = travel / 2

        for step in [CGFloat(2), CGFloat(4)] {
            let (sut, delegate, clock) = makeFloatingSUT()
            let scrollView = mockTallScrollView()

            scrollView.contentOffset.y = 0
            sut.didStartScrolling(in: scrollView)
            scroll(sut, scrollView, clock, to: stride(from: step, through: halfTravel, by: step))

            finalPercents.append(try XCTUnwrap(delegate.receivedMessages.last?.percent))
        }

        XCTAssertEqual(finalPercents[0], finalPercents[1], accuracy: 0.001)
    }

    func testWhenDragIsInterruptedThenProgressResumesWhereItLeftOff() throws {
        let (sut, delegate, clock) = makeFloatingSUT()
        let scrollView = mockTallScrollView()
        let halfTravel = travel / 2

        scrollView.contentOffset.y = 0
        sut.didStartScrolling(in: scrollView)
        scroll(sut, scrollView, clock, to: stride(from: halfTravel / 4, through: halfTravel, by: halfTravel / 4))
        let interruptedPercent = try XCTUnwrap(delegate.receivedMessages.last?.percent)

        sut.didStartScrolling(in: scrollView)
        clock.advance(by: 1.0 / 60.0)
        sut.didScroll(in: scrollView)

        XCTAssertEqual(try XCTUnwrap(delegate.receivedMessages.last?.percent), interruptedPercent, accuracy: 0.001)
    }

    func testWhenRevealingFromHiddenThenChromeDoesNotJumpToHalfVisible() throws {
        let (sut, delegate, clock) = makeFloatingSUT()
        let scrollView = mockTallScrollView()

        sut.hideBars(animated: false)
        XCTAssertEqual(sut.barsState, .hidden)

        scrollView.contentOffset.y = 0
        sut.didStartScrolling(in: scrollView)
        scrollView.contentOffset.y = -1
        clock.advance(by: 1.0 / 60.0)
        sut.didScroll(in: scrollView)

        let percent = try XCTUnwrap(delegate.receivedMessages.last?.percent)
        XCTAssertEqual(percent, 1.0 / travel, accuracy: 0.001)
        XCTAssertLessThan(percent, 0.1, "1pt of overscroll must not reveal a large slice of the chrome")
    }

    func testWhenScrollOffsetAdvancesFullTravelInOneUpdateThenBarsAnimateToHidden() {
        let (sut, delegate, clock) = makeFloatingSUT()
        let scrollView = mockTallScrollView()

        scrollView.contentOffset.y = 0
        sut.didStartScrolling(in: scrollView)

        scrollView.contentOffset.y = 1000
        clock.advance(by: 1.0 / 60.0)
        sut.didScroll(in: scrollView)

        XCTAssertEqual(sut.barsState, .hidden)
        XCTAssertEqual(delegate.receivedMessages.last, .setBarsVisibility(0))
        XCTAssertTrue(delegate.lastVisibilityUpdateWasAnimated)
        // No explicit duration override: the delegate scales the morph duration itself from how
        // much of the transition this jump skipped, so a full-travel jump gets the full morph.
        XCTAssertNil(delegate.lastAnimationDuration)

        let visibilityUpdateCount = delegate.receivedMessages.count
        sut.didScroll(in: scrollView)
        XCTAssertEqual(delegate.receivedMessages.count, visibilityUpdateCount)
    }

    // A jump that lands mid-travel (not settled at 0/1) but still skips a large slice of the
    // transition must animate too — the old fast-step check only fired for jumps landing exactly
    // on an extreme, so a fling that stopped mid-fade used to snap instead of morph.
    func testWhenScrollJumpsToMidTravelInOneUpdateThenBarsAnimateToThatFraction() throws {
        let (sut, delegate, clock) = makeFloatingSUT()
        let scrollView = mockTallScrollView()

        scrollView.contentOffset.y = 0
        sut.didStartScrolling(in: scrollView)

        scrollView.contentOffset.y = travel * 0.6
        clock.advance(by: 1.0 / 60.0)
        sut.didScroll(in: scrollView)

        XCTAssertEqual(sut.barsState, .transitioning)
        XCTAssertEqual(try XCTUnwrap(delegate.receivedMessages.last?.percent), 0.4, accuracy: 0.001)
        XCTAssertTrue(delegate.lastVisibilityUpdateWasAnimated)
        XCTAssertNil(delegate.lastAnimationDuration)
    }

    // The animator's speed limit decides pacing now, so every floating scroll update simply hands
    // over a target. Nothing in the scroll path may reintroduce an unanimated fast path: that is
    // what let a fast flick apply a large step in one frame and skip the morph entirely.
    func testWhenFloatingChromeScrollsThenEveryUpdateIsHandedOverAsAnAnimatedTarget() {
        let (sut, delegate, _) = makeFloatingSUT()
        let scrollView = mockTallScrollView()

        scrollView.contentOffset.y = 0
        sut.didStartScrolling(in: scrollView)

        // A tiny step, a mid-travel step and a full-travel jump must all take the same path.
        for offset in [travel * 0.02, travel * 0.5, travel] {
            scrollView.contentOffset.y = offset
            sut.didScroll(in: scrollView)
            XCTAssertTrue(delegate.lastVisibilityUpdateWasAnimated, "offset \(offset) must be animated")
            XCTAssertNil(delegate.lastAnimationDuration, "the animator owns pacing, not the caller")
        }
    }

    func testWhenNewDragInterruptsSettlingThenProgressStartsFromRenderedVisibility() throws {
        let (sut, delegate, clock) = makeFloatingSUT()
        let scrollView = mockTallScrollView()

        scrollView.contentOffset.y = 0
        sut.didStartScrolling(in: scrollView)
        advanceOffset(sut, scrollView, clock, to: travel * 0.2)
        sut.didFinishScrolling(in: scrollView, velocity: BarsAnimator.Metrics.floatingVelocityCommitThreshold + 0.1)

        delegate.currentBarsVisibility = 0.6
        delegate.receivedMessages.removeAll()
        sut.didStartScrolling(in: scrollView)

        // Settled/non-morphing pin is a no-op: do not re-fire setBarsVisibility on drag start.
        XCTAssertTrue(delegate.receivedMessages.isEmpty)

        advanceOffset(sut, scrollView, clock, to: scrollView.contentOffset.y + travel * 0.1)

        XCTAssertEqual(try XCTUnwrap(delegate.receivedMessages.last?.percent), 0.5, accuracy: 0.001)
        XCTAssertEqual(sut.barsState, .transitioning)
    }

    func testWhenReversingDirectionMultipleTimesWithinOneDragThenTrackingNeverStalls() throws {
        let (sut, delegate, clock) = makeFloatingSUT()
        let scrollView = mockTallScrollView()

        scrollView.contentOffset.y = 0
        sut.didStartScrolling(in: scrollView)

        advanceOffset(sut, scrollView, clock, to: travel * 0.3)
        let firstCollapsePercent = try XCTUnwrap(delegate.receivedMessages.last?.percent)
        advanceOffset(sut, scrollView, clock, to: travel * 0.1)
        let revealPercent = try XCTUnwrap(delegate.receivedMessages.last?.percent)
        advanceOffset(sut, scrollView, clock, to: travel * 0.5)
        let secondCollapsePercent = try XCTUnwrap(delegate.receivedMessages.last?.percent)

        XCTAssertGreaterThan(revealPercent, firstCollapsePercent)
        XCTAssertLessThan(secondCollapsePercent, revealPercent)
        XCTAssertEqual(sut.barsState, .transitioning)
    }

    func testWhenReleaseVelocityIsBelowCommitThresholdThenOutcomeIsDecidedByProgress() {
        for (progress, expectedState): (CGFloat, BarsAnimator.State) in [(0.4, .revealed), (0.6, .hidden)] {
            let (sut, delegate, clock) = makeFloatingSUT()
            let scrollView = mockTallScrollView()

            scrollView.contentOffset.y = 0
            sut.didStartScrolling(in: scrollView)
            advanceOffset(sut, scrollView, clock, to: travel * progress)
            XCTAssertEqual(sut.barsState, .transitioning)

            sut.didFinishScrolling(in: scrollView, velocity: BarsAnimator.Metrics.floatingVelocityCommitThreshold - 0.01)

            XCTAssertEqual(sut.barsState, expectedState, "progress \(progress)")
            XCTAssertEqual(delegate.receivedMessages.last, .setBarsVisibility(expectedState == .hidden ? 0 : 1))
        }
    }

    func testWhenReleaseVelocityIsAboveCommitThresholdThenDirectionWins() {
        let (sut, delegate, clock) = makeFloatingSUT()
        let scrollView = mockTallScrollView()
        let initialProgress = travel * 0.2

        scrollView.contentOffset.y = 0
        sut.didStartScrolling(in: scrollView)
        sut.didScroll(in: scrollView)
        scrollView.contentOffset.y = initialProgress
        clock.advance(by: 1.0)
        sut.didScroll(in: scrollView)
        XCTAssertEqual(sut.barsState, .transitioning)

        sut.didFinishScrolling(in: scrollView, velocity: BarsAnimator.Metrics.floatingVelocityCommitThreshold + 0.1)

        XCTAssertEqual(sut.barsState, .hidden)
        XCTAssertEqual(delegate.receivedMessages.last, .setBarsVisibility(0.0))
    }

    func testWhenFastReleaseThenSettlingDoesNotOverrideTheMorphDuration() {
        let (sut, delegate, clock) = makeFloatingSUT()
        let scrollView = mockTallScrollView()
        let initialProgress = travel * 0.2

        scrollView.contentOffset.y = 0
        sut.didStartScrolling(in: scrollView)
        sut.didScroll(in: scrollView)
        scrollView.contentOffset.y = initialProgress
        clock.advance(by: 1.0)
        sut.didScroll(in: scrollView)

        sut.didFinishScrolling(in: scrollView, velocity: BarsAnimator.Metrics.floatingVelocityCommitThreshold + 5)

        XCTAssertNil(delegate.lastAnimationDuration)
    }

    func testWhenDraggingUpFromHiddenThenChromeStartsRevealingImmediately() throws {
        let (sut, delegate, clock) = makeFloatingSUT()
        let scrollView = mockTallScrollView()
        let travel = BarsAnimator.Metrics.floatingTransitionTravel

        sut.hideBars(animated: false)
        delegate.receivedMessages.removeAll()
        scrollView.contentOffset.y = 500
        sut.didStartScrolling(in: scrollView)

        scrollView.contentOffset.y = 500 - (travel * 0.1)
        clock.advance(by: 1.0 / 60.0)
        sut.didScroll(in: scrollView)

        let percent = try XCTUnwrap(delegate.receivedMessages.last?.percent)
        XCTAssertEqual(percent, 0.1, accuracy: 0.01, "10% of the travel back up should show ~10% revealed")
        XCTAssertEqual(sut.barsState, .transitioning)
    }

    func testWhenDraggingUpTheFullTravelThenChromeEndsFullyRevealed() {
        let (sut, delegate, clock) = makeFloatingSUT()
        let scrollView = mockTallScrollView()
        let travel = BarsAnimator.Metrics.floatingTransitionTravel

        sut.hideBars(animated: false)
        scrollView.contentOffset.y = 500
        sut.didStartScrolling(in: scrollView)

        scrollView.contentOffset.y = 500 - travel
        clock.advance(by: 1.0 / 60.0)
        sut.didScroll(in: scrollView)

        XCTAssertEqual(sut.barsState, .revealed)
        XCTAssertEqual(delegate.receivedMessages.last, .setBarsVisibility(1.0))
    }

    func testWhenReversingDirectionThenTrackingNeverStalls() throws {
        let (sut, delegate, clock) = makeFloatingSUT()
        let scrollView = mockTallScrollView()

        scrollView.contentOffset.y = 0
        sut.didStartScrolling(in: scrollView)

        advanceOffset(sut, scrollView, clock, to: travel * 0.3)
        XCTAssertEqual(sut.barsState, .transitioning)
        let collapsingPercent = try XCTUnwrap(delegate.receivedMessages.last?.percent)

        advanceOffset(sut, scrollView, clock, to: travel * 0.1)
        let revealingPercent = try XCTUnwrap(delegate.receivedMessages.last?.percent)

        XCTAssertGreaterThan(revealingPercent, collapsingPercent, "Must keep tracking after the reversal, not stall")
        XCTAssertEqual(sut.barsState, .transitioning)
    }

    func testWhenLegacyChromeThenMidPageDragUpFromHiddenDoesNothing() {
        let (sut, delegate, clock) = makeFloatingSUT()
        delegate.isFloatingChromeEnabled = false
        let scrollView = mockTallScrollView()

        sut.hideBars(animated: false)
        delegate.receivedMessages.removeAll()
        scrollView.contentOffset.y = 500
        sut.didStartScrolling(in: scrollView)

        scrollView.contentOffset.y = 0
        clock.advance(by: 1.0 / 60.0)
        sut.didScroll(in: scrollView)

        XCTAssertEqual(sut.barsState, .hidden, "Legacy chrome keeps its historical behaviour: only top overscroll reveals")
        XCTAssertTrue(delegate.receivedMessages.isEmpty)
    }

    func testWhenRubberBandingAtTopThenChromeStaysRevealed() {
        let (sut, delegate, clock) = makeFloatingSUT()
        let scrollView = mockTallScrollView()

        scrollView.contentOffset.y = 0
        sut.didStartScrolling(in: scrollView)
        advanceOffset(sut, scrollView, clock, to: -travel * 0.25)

        XCTAssertEqual(sut.barsState, .revealed)

        advanceOffset(sut, scrollView, clock, to: 0)

        XCTAssertEqual(sut.barsState, .revealed)
        XCTAssertTrue(delegate.receivedMessages.isEmpty)
    }

    func testWhenPageTopInterruptsPartialMorphThenNextCollapseStartsFullyRevealed() throws {
        let (sut, delegate, clock) = makeFloatingSUT()
        let scrollView = mockTallScrollView()

        delegate.currentBarsVisibility = 0.6
        scrollView.contentOffset.y = 0
        sut.didStartScrolling(in: scrollView)
        sut.didScroll(in: scrollView)

        XCTAssertEqual(delegate.receivedMessages.last, .setBarsVisibility(1))

        delegate.receivedMessages.removeAll()
        scrollView.contentOffset.y = travel * 0.1
        clock.advance(by: 1.0 / 30.0)
        sut.didScroll(in: scrollView)

        XCTAssertEqual(try XCTUnwrap(delegate.receivedMessages.last?.percent), 0.9, accuracy: 0.001)
        XCTAssertEqual(sut.barsState, .transitioning)
    }

    private func scroll<Offsets: Sequence>(_ sut: BarsAnimator,
                                           _ scrollView: UIScrollView,
                                           _ clock: TestClock,
                                           to offsets: Offsets) where Offsets.Element == CGFloat {
        for offset in offsets {
            scrollView.contentOffset.y = offset
            clock.advance(by: 1.0 / 30.0)
            sut.didScroll(in: scrollView)
        }
    }

    private func advanceOffset(_ sut: BarsAnimator,
                               _ scrollView: UIScrollView,
                               _ clock: TestClock,
                               to targetOffset: CGFloat,
                               steps: Int = 20) {
        let start = scrollView.contentOffset.y
        for step in 1...steps {
            scrollView.contentOffset.y = start + (targetOffset - start) * CGFloat(step) / CGFloat(steps)
            clock.advance(by: 1.0 / 30.0)
            sut.didScroll(in: scrollView)
        }
    }
}

// MARK: - Helpers

private func mockTallScrollView() -> UIScrollView {
    let scrollView = UIScrollView()
    scrollView.contentSize = .init(width: 300, height: 5000)
    scrollView.bounds = .init(x: 0, y: 0, width: 300, height: 300)

    return scrollView
}

private final class TestClock {
    private(set) var now: CFTimeInterval = 1_000

    func advance(by interval: CFTimeInterval) {
        now += interval
    }
}

private func makeFloatingSUT() -> (sut: BarsAnimator, delegate: BrowserChromeDelegateMock, clock: TestClock) {
    let clock = TestClock()
    let sut = BarsAnimator()
    let delegate = BrowserChromeDelegateMock()
    delegate.isFloatingChromeEnabled = true
    delegate.toolbarHeight = 128
    sut.delegate = delegate

    return (sut, delegate, clock)
}

private func makeSUT() -> (sut: BarsAnimator, delegate: BrowserChromeDelegateMock) {
    let sut = BarsAnimator()
    let delegate = BrowserChromeDelegateMock()
    sut.delegate = delegate

    return (sut, delegate)
}

private func mockScrollView() -> UIScrollView {
    let scrollView = UIScrollView()
    scrollView.contentSize = .init(width: 300, height: 600)
    scrollView.bounds = .init(x: 0, y: 0, width: 300, height: 300)

    return scrollView
}

private class BrowserChromeDelegateMock: BrowserChromeDelegate {
    func setBarsHidden(_ hidden: Bool, animated: Bool, customAnimationDuration: CGFloat?) {
        setBarsHidden(hidden, animated: animated)
    }

    var lastAnimationDuration: CGFloat?
    var lastVisibilityUpdateWasAnimated = false

    func setBarsVisibility(_ percent: CGFloat, animated: Bool, animationDuration: CGFloat?) {
        lastAnimationDuration = animationDuration
        lastVisibilityUpdateWasAnimated = animated
        setBarsVisibility(percent, animated: animated)
    }

    enum Message: Equatable {
        case setBarsHidden(Bool)
        case resetBars
        case setNavigationBarHidden(Bool)
        case setBarsVisibility(CGFloat)
        case setRefreshControlEnabled(Bool)

        var percent: CGFloat? {
            switch self {
            case .setBarsVisibility(let value):
                return value
            default:
                return nil
            }
        }
    }

    var receivedMessages: [Message] = []

    func setBarsHidden(_ hidden: Bool, animated: Bool) {
        receivedMessages.append(.setBarsHidden(hidden))
    }

    func resetBars(animated: Bool) {
        receivedMessages.append(.resetBars)
    }

    func setNavigationBarHidden(_ hidden: Bool) {
        receivedMessages.append(.setNavigationBarHidden(hidden))
    }

    func setBarsVisibility(_ percent: CGFloat, animated: Bool) {
        receivedMessages.append(.setBarsVisibility(percent))
        if !animated {
            currentBarsVisibility = percent
        }
    }

    func setRefreshControlEnabled(_ isEnabled: Bool) {
        receivedMessages.append(.setRefreshControlEnabled(isEnabled))
    }

    func setUnifiedInputContentOverlaySuppressed(_ suppressed: Bool) {
        // no-op
    }

    var canHideBars: Bool = false

    var isChromeScrollInteractionDisabled: Bool = false

    var isToolbarHidden: Bool = false

    var currentBarsVisibility: CGFloat = 1

    var toolbarHeight: CGFloat = 0

    var isToolbarParked: Bool = false

    var barsMaxHeight: CGFloat = 0

    var isInMinimalChromeLayout: Bool = false

    var isFloatingChromeEnabled: Bool = false


    func floatingWebViewBottomObscuredHeight(for barsVisibilityPercent: CGFloat) -> CGFloat { 0 }

    var floatingObscuredInsets: (CGFloat) -> UIEdgeInsets = { _ in .zero }

    func floatingWebViewObscuredInsets(for barsVisibilityPercent: CGFloat) -> UIEdgeInsets {
        floatingObscuredInsets(barsVisibilityPercent)
    }

    var floatingNewTabPageTopObscuredHeight: CGFloat = 0

    var omniBar: OmniBar = {
        let omniBar = MockOmniBar()
        omniBar.mockBarView.expectedHeight = 52
        return omniBar
    }()

    var tabBarContainer: UIView = UIView()
}

// MARK: - Short pages

class BarsAnimatorShortPageTests: XCTestCase {

    /// Combined bars height with the mock omnibar (52pt) and a typical toolbar.
    private let toolbarHeight: CGFloat = 49

    func testWhenFloatingChromeScrollsToTheEndOfAShortPageThenBarsAreFullyHidden() {
        let (sut, delegate, clock) = makeFloatingSUT()
        let scrollableHeight = BarsAnimator.Metrics.floatingTransitionTravel / 2
        let scrollView = mockShortScrollView(scrollableHeight: scrollableHeight)

        scrollView.contentOffset.y = 0
        sut.didStartScrolling(in: scrollView)
        for offset in stride(from: CGFloat(5), through: scrollableHeight, by: 5) {
            scrollView.contentOffset.y = offset
            clock.advance(by: 1.0 / 30.0)
            sut.didScroll(in: scrollView)
        }

        XCTAssertEqual(sut.barsState, .hidden)
        XCTAssertEqual(delegate.receivedMessages.last, .setBarsVisibility(0.0))
    }

    func testWhenFloatingChromePageIsShortThenItCollapsesWithinHalfTheHiddenRange() throws {
        let (sut, delegate, clock) = makeFloatingSUT()
        // Revealed chrome holds 100pt the page gets back once it hides, leaving 92pt to scroll.
        delegate.floatingObscuredInsets = { UIEdgeInsets(top: 0, left: 0, bottom: 60 + 100 * $0, right: 0) }
        let scrollView = mockShortScrollView(scrollableHeight: 192)
        scrollView.contentInsetAdjustmentBehavior = .never
        scrollView.contentInset.bottom = 160
        scrollView.contentSize.height -= 160

        scrollView.contentOffset.y = 0
        sut.didStartScrolling(in: scrollView)
        scrollView.contentOffset.y = 23
        clock.advance(by: 1.0 / 30.0)
        sut.didScroll(in: scrollView)
        let halfway = try XCTUnwrap(delegate.receivedMessages.last?.percent)
        XCTAssertEqual(halfway, 0.5, accuracy: 0.001)

        scrollView.contentOffset.y = 46
        clock.advance(by: 1.0 / 30.0)
        sut.didScroll(in: scrollView)
        XCTAssertEqual(sut.barsState, .hidden)
    }

    func testWhenFloatingChromePageIsLongThenCollapseTravelIsUnchanged() throws {
        let (sut, delegate, clock) = makeFloatingSUT()
        let scrollView = mockShortScrollView(scrollableHeight: 1_000)

        scrollView.contentOffset.y = 0
        sut.didStartScrolling(in: scrollView)
        scrollView.contentOffset.y = BarsAnimator.Metrics.floatingTransitionTravel / 2
        clock.advance(by: 1.0 / 30.0)
        sut.didScroll(in: scrollView)

        let percent = try XCTUnwrap(delegate.receivedMessages.last?.percent)
        XCTAssertEqual(percent, 0.5, accuracy: 0.001)
    }

    func testWhenFloatingChromePageIsTinyThenCollapseTravelHasAFloor() throws {
        let (sut, delegate, clock) = makeFloatingSUT()
        let scrollView = mockShortScrollView(scrollableHeight: 4)

        scrollView.contentOffset.y = 0
        sut.didStartScrolling(in: scrollView)
        scrollView.contentOffset.y = 4
        clock.advance(by: 1.0 / 30.0)
        sut.didScroll(in: scrollView)

        let percent = try XCTUnwrap(delegate.receivedMessages.last?.percent)
        XCTAssertEqual(percent, 1 - 4 / BarsAnimator.Metrics.minimumShortPageTravel, accuracy: 0.001)
    }

    func testWhenLegacyChromeScrollsToTheEndOfAShortPageThenBarsHideOnRelease() {
        let (sut, delegate) = makeLegacySUT()
        let scrollableHeight: CGFloat = 60
        let scrollView = mockShortScrollView(scrollableHeight: scrollableHeight)

        scrollView.contentOffset.y = 0
        sut.didStartScrolling(in: scrollView)
        for offset in stride(from: CGFloat(5), through: scrollableHeight, by: 5) {
            scrollView.contentOffset.y = offset
            sut.didScroll(in: scrollView)
        }
        XCTAssertNotEqual(sut.barsState, .revealed)

        sut.didFinishScrolling(in: scrollView, velocity: 0)

        XCTAssertEqual(sut.barsState, .hidden)
        XCTAssertEqual(delegate.receivedMessages.last, .setBarsVisibility(0.0))
    }

    func testWhenLegacyChromeScrollsALongPageThenTravelIsUnchanged() throws {
        let (sut, delegate) = makeLegacySUT()
        let scrollView = mockTallScrollView()

        scrollView.contentOffset.y = 0
        sut.didStartScrolling(in: scrollView)
        scrollView.contentOffset.y = 10
        sut.didScroll(in: scrollView)

        let combinedBarsHeight = toolbarHeight + 52
        let expectedRatio = 10 / combinedBarsHeight * BarsAnimator.Metrics.legacyTransitionSpeed
        XCTAssertEqual(try XCTUnwrap(delegate.receivedMessages.last?.percent), 1 - expectedRatio, accuracy: 0.001)
    }

    func testWhenAShortPageStillScrollsWithBarsHiddenThenFlickingDownHidesThem() {
        let manager = BrowserChromeManager()
        let delegate = makeLegacyDelegate()
        manager.delegate = delegate
        let scrollView = mockShortScrollView(scrollableHeight: delegate.barsMaxHeight + 60)
        manager.attach(to: scrollView)
        var targetOffset = CGPoint.zero

        manager.scrollViewWillBeginDragging(scrollView)
        manager.scrollViewWillEndDragging(scrollView, withVelocity: CGPoint(x: 0, y: 1), targetContentOffset: &targetOffset)

        XCTAssertEqual(delegate.receivedMessages.last, .setBarsVisibility(0.0))
    }

    func testWhenTheToolbarIsParkedThenAPageThatStillScrollsWithoutTheOmnibarHidesTheBars() {
        let manager = BrowserChromeManager()
        let delegate = makeLegacyDelegate()
        delegate.isToolbarParked = true
        manager.delegate = delegate
        // Taller than the omnibar the page gets back, shorter than the omnibar and toolbar together.
        let scrollView = mockShortScrollView(scrollableHeight: 52 + 20)
        manager.attach(to: scrollView)
        var targetOffset = CGPoint.zero

        manager.scrollViewWillBeginDragging(scrollView)
        manager.scrollViewWillEndDragging(scrollView, withVelocity: CGPoint(x: 0, y: 1), targetContentOffset: &targetOffset)

        XCTAssertEqual(delegate.receivedMessages.last, .setBarsVisibility(0.0))
    }

    func testWhenAPageWouldFitOnceBarsHideThenNoCollapseStarts() {
        let slidingChromeHeight = toolbarHeight + 52
        for scrollableHeight in [CGFloat(0), 10, 40, 80, slidingChromeHeight] {
            let manager = BrowserChromeManager()
            let delegate = makeLegacyDelegate()
            manager.delegate = delegate
            let scrollView = mockShortScrollView(scrollableHeight: scrollableHeight)
            manager.attach(to: scrollView)
            var targetOffset = CGPoint.zero

            manager.scrollViewWillBeginDragging(scrollView)
            manager.scrollViewWillEndDragging(scrollView, withVelocity: CGPoint(x: 0, y: 1), targetContentOffset: &targetOffset)

            XCTAssertTrue(delegate.receivedMessages.isEmpty, "scrollable height \(scrollableHeight)")
        }
    }

    func testWhenHidingTheChromeMakesAShortPageFitThenTheSameDragDoesNotRevealIt() {
        let (sut, delegate, clock) = makeFloatingSUT()
        let scrollView = mockShortScrollView(scrollableHeight: 40)

        scrollView.contentOffset.y = 0
        sut.didStartScrolling(in: scrollView)
        scrollView.contentOffset.y = 40
        clock.advance(by: 1.0 / 30.0)
        sut.didScroll(in: scrollView)
        XCTAssertEqual(sut.barsState, .hidden)

        // The chrome's space goes back to the page, which now fits; the finger keeps rubber-banding.
        scrollView.bounds.size.height += 108
        scrollView.contentOffset.y = 50
        clock.advance(by: 1.0 / 30.0)
        sut.didScroll(in: scrollView)

        XCTAssertEqual(sut.barsState, .hidden)
        XCTAssertEqual(delegate.receivedMessages.last, .setBarsVisibility(0.0))
    }

    func testWhenFloatingChromeHasATopInsetThenDraggingFromTheTopOfAShortPageHidesBars() {
        let (sut, delegate, clock) = makeFloatingSUT()
        let scrollView = mockShortScrollView(scrollableHeight: 40)
        scrollView.contentInset = UIEdgeInsets(top: 62, left: 0, bottom: 0, right: 0)
        scrollView.contentSize.height -= 62

        scrollView.contentOffset.y = -62
        sut.didStartScrolling(in: scrollView)
        for offset in stride(from: CGFloat(-57), through: -22, by: 5) {
            scrollView.contentOffset.y = offset
            clock.advance(by: 1.0 / 30.0)
            sut.didScroll(in: scrollView)
        }

        XCTAssertEqual(sut.barsState, .hidden)
        XCTAssertEqual(delegate.receivedMessages.last, .setBarsVisibility(0.0))
    }

    func testWhenBarsHideOnAShortPageThenTheGrownViewportDoesNotRevealThem() {
        let (manager, delegate, scrollView) = makeManagerWithHiddenBars(scrollableHeight: 160)

        scrollView.contentSize.height += 1

        XCTAssertTrue(delegate.receivedMessages.isEmpty)
        withExtendedLifetime(manager) {}
    }

    func testWhenFloatingChromeIsPartRevealedOnAShortPageThenItIsNotSnappedOpen() {
        let (manager, delegate, scrollView) = makeManagerWithHiddenBars(scrollableHeight: 160)
        // Floating chrome keeps the scroll view's hidden insets until a transition ends.
        delegate.isFloatingChromeEnabled = true
        delegate.floatingObscuredInsets = { UIEdgeInsets(top: 62 * $0, left: 0, bottom: 100 * $0, right: 0) }
        delegate.currentBarsVisibility = 0.5

        scrollView.contentSize.height += 1

        XCTAssertTrue(delegate.receivedMessages.isEmpty)
        withExtendedLifetime(manager) {}
    }

    func testWhenFloatingChromeHidesAtThePageBottomThenThePageFollowsTheBarDown() {
        let (manager, delegate, scrollView) = makeFloatingManagerAtPageBottom(contentInsetBottom: 100)

        manager.followFloatingChromeBottom { 70 }
        XCTAssertEqual(scrollView.contentOffset.y, 170)

        manager.followFloatingChromeBottom { 40 }
        XCTAssertEqual(scrollView.contentOffset.y, 140)
        withExtendedLifetime(delegate) {}
    }

    func testWhenAFloatingCollapseReversesThenThePageFollowsTheBarBackToTheBottom() {
        let (manager, delegate, scrollView) = makeFloatingManagerAtPageBottom(contentInsetBottom: 100)
        manager.followFloatingChromeBottom { 70 }
        manager.followFloatingChromeBottom { 40 }
        XCTAssertEqual(scrollView.contentOffset.y, 140)

        manager.followFloatingChromeBottom { 70 }
        XCTAssertEqual(scrollView.contentOffset.y, 170)

        manager.followFloatingChromeBottom { 100 }
        XCTAssertEqual(scrollView.contentOffset.y, 200)

        // Fully revealed, so following is over and a later reveal leaves the user's offset alone.
        scrollView.contentOffset.y = 150
        manager.followFloatingChromeBottom { 100 }
        XCTAssertEqual(scrollView.contentOffset.y, 150)
        withExtendedLifetime(delegate) {}
    }

    func testWhenTheUserScrollsAwayMidCollapseThenAReversalLeavesThePageWhereTheyPutIt() {
        let (manager, delegate, scrollView) = makeFloatingManagerAtPageBottom(contentInsetBottom: 100)
        manager.followFloatingChromeBottom { 40 }
        XCTAssertEqual(scrollView.contentOffset.y, 140)

        scrollView.contentOffset.y = 60
        manager.followFloatingChromeBottom { 70 }
        manager.followFloatingChromeBottom { 100 }

        XCTAssertEqual(scrollView.contentOffset.y, 60)
        withExtendedLifetime(delegate) {}
    }

    func testWhenFloatingChromeIsRevealingThenThePageIsNotMoved() {
        let (manager, delegate, scrollView) = makeFloatingManagerAtPageBottom(contentInsetBottom: 40)

        manager.followFloatingChromeBottom { 100 }

        XCTAssertEqual(scrollView.contentOffset.y, 140)
        withExtendedLifetime(delegate) {}
    }

    func testWhenThePageIsAboveTheBottomTheHidingBarLeavesThenItIsNotMoved() {
        let (manager, delegate, scrollView) = makeFloatingManagerAtPageBottom(contentInsetBottom: 100)
        scrollView.contentOffset.y = 50

        manager.followFloatingChromeBottom { 40 }

        XCTAssertEqual(scrollView.contentOffset.y, 50)
        withExtendedLifetime(delegate) {}
    }

    func testWhenTheOffsetShiftsUnderTheDragThenTheFloatingBarsKeepTheirProgress() {
        let (sut, delegate, _) = makeFloatingSUT()
        let scrollView = mockShortScrollView(scrollableHeight: 400)
        scrollView.contentOffset.y = 0
        sut.didStartScrolling(in: scrollView)
        scrollView.contentOffset.y = 100
        sut.didScroll(in: scrollView)
        XCTAssertEqual(sut.barsState, .hidden)
        delegate.receivedMessages = []

        sut.contentOffsetWillShift(by: -60)
        scrollView.contentOffset.y = 40
        sut.didScroll(in: scrollView)

        XCTAssertEqual(sut.barsState, .hidden)
        XCTAssertTrue(delegate.receivedMessages.isEmpty)
    }

    func testWhenContentShrinksUntilThePageFitsWithBarsHiddenThenBarsAreRevealed() {
        let (manager, delegate, scrollView) = makeManagerWithHiddenBars(scrollableHeight: 160)

        scrollView.contentSize.height -= 100

        XCTAssertEqual(delegate.receivedMessages, [.setBarsVisibility(1)])
        withExtendedLifetime(manager) {}
    }

    /// Hides the bars by flicking down, then grows the web view by the chrome height as the app does.
    private func makeManagerWithHiddenBars(scrollableHeight: CGFloat)
    -> (manager: BrowserChromeManager, delegate: BrowserChromeDelegateMock, scrollView: UIScrollView) {
        let manager = BrowserChromeManager()
        let delegate = makeLegacyDelegate()
        manager.delegate = delegate
        let scrollView = mockShortScrollView(scrollableHeight: scrollableHeight)
        manager.attach(to: scrollView)
        var targetOffset = CGPoint.zero
        manager.scrollViewWillBeginDragging(scrollView)
        manager.scrollViewWillEndDragging(scrollView, withVelocity: CGPoint(x: 0, y: 1), targetContentOffset: &targetOffset)
        XCTAssertEqual(delegate.receivedMessages.last, .setBarsVisibility(0.0))
        scrollView.bounds.size.height += toolbarHeight + 52
        delegate.currentBarsVisibility = 0
        delegate.receivedMessages = []
        return (manager, delegate, scrollView)
    }

    /// A page scrolled to the bottom its revealed floating chrome allows.
    /// The manager holds its delegate weakly, so callers keep the returned delegate alive for the test.
    private func makeFloatingManagerAtPageBottom(
        contentInsetBottom: CGFloat
    ) -> (manager: BrowserChromeManager, delegate: BrowserChromeDelegateMock, scrollView: UIScrollView) {
        let manager = BrowserChromeManager()
        let delegate = BrowserChromeDelegateMock()
        delegate.isFloatingChromeEnabled = true
        manager.delegate = delegate
        let scrollView = UIScrollView()
        scrollView.contentInsetAdjustmentBehavior = .never
        scrollView.bounds = .init(x: 0, y: 0, width: 300, height: 600)
        scrollView.contentSize = .init(width: 300, height: 700)
        scrollView.contentInset.bottom = contentInsetBottom
        scrollView.contentOffset.y = 100 + contentInsetBottom
        manager.attach(to: scrollView)
        return (manager, delegate, scrollView)
    }

    private func makeLegacyDelegate() -> BrowserChromeDelegateMock {
        let delegate = BrowserChromeDelegateMock()
        delegate.canHideBars = true
        delegate.toolbarHeight = toolbarHeight
        // As in the app: only the taller bar, though hiding gives the page both bars' space.
        delegate.barsMaxHeight = max(toolbarHeight, 52)
        return delegate
    }

    private func makeLegacySUT() -> (sut: BarsAnimator, delegate: BrowserChromeDelegateMock) {
        let sut = BarsAnimator()
        let delegate = makeLegacyDelegate()
        sut.delegate = delegate
        return (sut, delegate)
    }
}

private func mockShortScrollView(scrollableHeight: CGFloat) -> UIScrollView {
    let scrollView = UIScrollView()
    scrollView.contentSize = .init(width: 300, height: 300 + scrollableHeight)
    scrollView.bounds = .init(x: 0, y: 0, width: 300, height: 300)

    return scrollView
}
