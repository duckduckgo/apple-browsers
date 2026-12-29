//
//  AIChatContextualFloatingInputViewControllerTests.swift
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

import AIChat
import Combine
import UIKit
import XCTest
@testable import DuckDuckGo

@MainActor
final class AIChatContextualFloatingInputViewControllerTests: XCTestCase {

    private final class DelegateSpy: AIChatContextualFloatingInputViewControllerDelegate {
        var dismissRequestCount = 0
        func aiChatContextualFloatingInputViewControllerDidRequestDismiss(_ viewController: AIChatContextualFloatingInputViewController) {
            dismissRequestCount += 1
        }
    }

    /// Stands in for the real host so the exit's two levers — resigning the input and pinning it — can be
    /// observed. Mounts a plain view, which is all the surface needs for layout.
    private final class HostSpy: AIChatContextualFloatingInputHosting {
        let inputView = UIView()
        var deactivateInputCount = 0
        var freezeInputPositionCount = 0
        var unmountCount = 0

        var inputCardTopAnchor: NSLayoutYAxisAnchor { inputView.topAnchor }
        var inputCardLeadingAnchor: NSLayoutXAxisAnchor { inputView.leadingAnchor }
        var inputCardTrailingAnchor: NSLayoutXAxisAnchor { inputView.trailingAnchor }

        func mount(in parent: UIViewController) -> UIView {
            inputView.translatesAutoresizingMaskIntoConstraints = false
            parent.view.addSubview(inputView)
            NSLayoutConstraint.activate([
                inputView.leadingAnchor.constraint(equalTo: parent.view.leadingAnchor),
                inputView.trailingAnchor.constraint(equalTo: parent.view.trailingAnchor),
                inputView.bottomAnchor.constraint(equalTo: parent.view.keyboardLayoutGuide.topAnchor),
                inputView.heightAnchor.constraint(equalToConstant: 56),
            ])
            return inputView
        }

        func unmount(from parent: UIViewController) {
            guard inputView.superview === parent.view else { return }
            unmountCount += 1
            inputView.removeFromSuperview()
        }

        func deactivateInput() { deactivateInputCount += 1 }
        func freezeInputPosition() { freezeInputPositionCount += 1 }

        /// Set by tests: focus still held on a keyboard hide means it is only churning.
        var isInputFirstResponder = false
        var dictatedQueries: [String] = []
        func applyDictatedQuery(_ query: String) { dictatedQueries.append(query) }
    }

    private var originatingURL: CurrentValueSubject<URL?, Never>!

    override func setUp() async throws {
        try await super.setUp()
        originatingURL = .init(nil)
    }

    override func tearDown() async throws {
        originatingURL = nil
        try await super.tearDown()
    }

    // MARK: - Helpers

    private func makeHost() -> AIChatContextualUTIHost {
        AIChatContextualUTIHost(
            originatingURLPublisher: originatingURL.eraseToAnyPublisher(),
            initialAttachedContext: nil,
            initialAttachmentDeliveryState: .delivered,
            hasActiveChat: { false },
            isAutoAttachEnabled: { false },
            isFireTab: false,
            featureFlagger: AppDependencyProvider.shared.featureFlagger
        )
    }

    private func makeChips() -> AIChatContextualInputViewController {
        AIChatContextualInputViewController(
            voiceSearchHelper: MockVoiceSearchHelper(),
            showsBasicNativeInput: false,
            showsWelcomeMessage: false
        )
    }

    /// The surface only reacts to a keyboard going away once one has arrived for it.
    private func postKeyboardAppeared() {
        NotificationCenter.default.post(name: UIResponder.keyboardWillShowNotification, object: nil)
    }

    private func makeSubjectWithHostSpy() -> (AIChatContextualFloatingInputViewController, HostSpy, DelegateSpy, UIViewController) {
        let host = HostSpy()
        let subject = AIChatContextualFloatingInputViewController(utiHost: host, chipsViewController: makeChips())
        let spy = DelegateSpy()
        subject.delegate = spy

        let parent = UIViewController()
        parent.view.frame = CGRect(x: 0, y: 0, width: 390, height: 844)
        subject.install(in: parent)
        parent.view.layoutIfNeeded()

        return (subject, host, spy, parent)
    }

    private func makeSubject() -> (AIChatContextualFloatingInputViewController, DelegateSpy, UIViewController) {
        let subject = AIChatContextualFloatingInputViewController(utiHost: makeHost(), chipsViewController: makeChips())
        let spy = DelegateSpy()
        subject.delegate = spy

        let parent = UIViewController()
        parent.view.frame = CGRect(x: 0, y: 0, width: 390, height: 844)
        subject.install(in: parent)
        parent.view.layoutIfNeeded()

        return (subject, spy, parent)
    }

    // MARK: - Install

    func testInstallAddsItAsAChildOfThePresenter() {
        let (subject, _, parent) = makeSubject()

        XCTAssertTrue(parent.children.contains(subject))
        XCTAssertTrue(subject.view.isDescendant(of: parent.view))
    }

    func testInstallMountsBothTheChipsAndTheInput() {
        let (subject, _, _) = makeSubject()

        XCTAssertEqual(subject.children.count, 2)
        XCTAssertTrue(subject.children.contains(subject.chipsViewController))
    }

    func testInstallingTwiceInTheSameParentDoesNotDuplicate() {
        let (subject, _, parent) = makeSubject()

        subject.install(in: parent)

        XCTAssertEqual(parent.children.filter { $0 === subject }.count, 1)
    }

    // MARK: - Dismissal

    func testTappingThePageRequestsDismissal() {
        let (subject, spy, _) = makeSubject()

        subject.simulatePageTapForTesting()

        XCTAssertEqual(spy.dismissRequestCount, 1)
    }

    /// Consumption is decided per touch, so only the delay behaviour is fixed at construction.
    func testThePageTapRecognizerDoesNotDelayTouches() throws {
        let (_, _, parent) = makeSubject()
        let recognizer = try XCTUnwrap(parent.view.gestureRecognizers?.compactMap { $0 as? UITapGestureRecognizer }.first)

        XCTAssertFalse(recognizer.delaysTouchesBegan)
        XCTAssertFalse(recognizer.delaysTouchesEnded)
    }

    func testRemoveDetachesThePageTapRecognizerFromThePresenter() {
        let (subject, _, parent) = makeSubject()
        XCTAssertFalse(parent.view.gestureRecognizers?.isEmpty ?? true)

        subject.remove()

        XCTAssertTrue(parent.view.gestureRecognizers?.isEmpty ?? true)
    }

    /// The page stays scrollable underneath, so the surface must only claim touches on its own controls.
    func testTouchesOutsideTheControlsPassThroughToThePage() {
        let (subject, _, _) = makeSubject()
        let emptyArea = CGPoint(x: subject.view.bounds.midX, y: subject.view.bounds.minY + 1)

        XCTAssertNil(subject.view.hitTest(emptyArea, with: nil))
    }

    func testAccessibilityEscapeRequestsDismissal() {
        let (subject, spy, _) = makeSubject()

        XCTAssertTrue(subject.accessibilityPerformEscape())

        XCTAssertEqual(spy.dismissRequestCount, 1)
    }

    func testRemoveDetachesEverything() {
        let (subject, _, parent) = makeSubject()

        subject.remove()

        XCTAssertFalse(parent.children.contains(subject))
        XCTAssertNil(subject.view.superview)
        XCTAssertTrue(subject.children.isEmpty)
    }

    /// The host reuses its input view, so a dismissal must hand it back untouched.
    func testRemoveRestoresTheInputViewItBorrowed() {
        let host = makeHost()
        let subject = AIChatContextualFloatingInputViewController(utiHost: host, chipsViewController: makeChips())
        let parent = UIViewController()
        parent.view.frame = CGRect(x: 0, y: 0, width: 390, height: 844)
        subject.install(in: parent)
        let inputView = host.mount(in: subject)

        subject.remove()

        XCTAssertEqual(inputView.alpha, 1)
        XCTAssertEqual(inputView.transform, .identity)
    }

    // MARK: - Keyboard handover

    /// The keyboard is leaving with the surface, so resigning up front is what starts it down alongside the
    /// slide rather than after it.
    func testADismissalTheKeyboardLeavesWithResignsTheInputUpFront() async {
        let (subject, host, _, _) = makeSubjectWithHostSpy()

        let slideFinished = expectation(description: "slide finished")
        subject.dismiss { slideFinished.fulfill() }

        XCTAssertEqual(host.deactivateInputCount, 1)
        await fulfillment(of: [slideFinished], timeout: 3)
        XCTAssertEqual(host.deactivateInputCount, 1, "resigning happens once per dismissal, not on both sides")
    }

    /// Deferring the resign left the keyboard up for the whole slide, so the surface sank behind it and the
    /// keyboard only dropped afterwards. It goes down with the surface instead.
    func testAPageTapResignsTheInputAsTheSlideStarts() async {
        let (subject, host, _, _) = makeSubjectWithHostSpy()

        subject.simulatePageTapForTesting()
        let slideFinished = expectation(description: "slide finished")
        subject.dismiss { slideFinished.fulfill() }

        XCTAssertEqual(host.deactivateInputCount, 1, "the keyboard has to travel with the surface, not after it")
        await fulfillment(of: [slideFinished], timeout: 3)
        XCTAssertEqual(host.deactivateInputCount, 1, "resigning happens once per dismissal, not on both sides")
    }

    /// Pinned before it moves, so a keyboard that stays put or changes height cannot drag the surface
    /// mid-slide — the page's own field raises a taller one than ours.
    func testEveryDismissalPinsTheInputBeforeItSlides() {
        let (subject, host, _, _) = makeSubjectWithHostSpy()

        subject.dismiss { }

        XCTAssertEqual(host.freezeInputPositionCount, 1)
    }

    func testAPageTapPinsTheInputToo() {
        let (subject, host, _, _) = makeSubjectWithHostSpy()

        subject.simulatePageTapForTesting()
        subject.dismiss { }

        XCTAssertEqual(host.freezeInputPositionCount, 1)
    }

    /// This surface only makes sense above a keyboard. Something else took it — a long press starting a text
    /// selection, the page blurring its own field — so the surface goes too.
    func testAKeyboardTakenAwayByAnythingElseRequestsDismissal() {
        let (_, _, spy, _) = makeSubjectWithHostSpy()

        postKeyboardAppeared()
        NotificationCenter.default.post(name: UIResponder.keyboardWillHideNotification, object: nil)

        XCTAssertEqual(spy.dismissRequestCount, 1)
    }

    /// A handover reports a hide of its own, and a hardware keyboard means no software one ever appears.
    func testAKeyboardHideBeforeOneHasAppearedIsIgnored() {
        let (_, _, spy, _) = makeSubjectWithHostSpy()

        NotificationCenter.default.post(name: UIResponder.keyboardWillHideNotification, object: nil)

        XCTAssertEqual(spy.dismissRequestCount, 0)
    }

    /// Our own dismissal resigns the input, which reports a keyboard hide. That must not come back around as
    /// a second dismissal request.
    func testAKeyboardHideDuringOurOwnDismissalDoesNotRequestAnother() {
        let (subject, _, spy, _) = makeSubjectWithHostSpy()

        postKeyboardAppeared()
        subject.dismiss { }
        NotificationCenter.default.post(name: UIResponder.keyboardWillHideNotification, object: nil)

        XCTAssertEqual(spy.dismissRequestCount, 0)
    }

    /// A removed surface has no business reacting to a keyboard it no longer sits above.
    func testAKeyboardHideAfterRemovalRequestsNothing() {
        let (subject, _, spy, _) = makeSubjectWithHostSpy()

        postKeyboardAppeared()
        subject.remove()
        NotificationCenter.default.post(name: UIResponder.keyboardWillHideNotification, object: nil)

        XCTAssertEqual(spy.dismissRequestCount, 0)
    }

    func testClearingPromptsHiddenByMentionsRemovesThemBeforeMentionsDismiss() {
        let (subject, _, _, parent) = makeSubjectWithHostSpy()
        let window = UIWindow(frame: parent.view.bounds)
        window.rootViewController = parent
        window.isHidden = false
        defer { window.isHidden = true }

        subject.chipsViewController.updateStartActions(suggestions: [], quickActions: [.summarize])
        subject.showChipsIfNeeded()
        subject.setTabMentionSuggestionsVisible(true)

        subject.clearChipsFadingOut()

        XCTAssertEqual(subject.chipsViewController.startActionCount, 0)
        XCTAssertTrue(subject.chipsViewController.view.isHidden)
        subject.setTabMentionSuggestionsVisible(false)
        XCTAssertEqual(subject.chipsViewController.startActionCount, 0)

        subject.chipsViewController.updateStartActions(suggestions: [], quickActions: [.askAboutPage])
        subject.showChipsIfNeeded()
        XCTAssertEqual(subject.chipsViewController.startActionCount, 1)
        XCTAssertFalse(subject.chipsViewController.view.isHidden)
    }

    func testDismissingMentionsKeepsPromptsWhenTheyAreStillApplicable() {
        let (subject, _, _, _) = makeSubjectWithHostSpy()
        subject.chipsViewController.updateStartActions(suggestions: [], quickActions: [.summarize])
        subject.showChipsIfNeeded()

        subject.setTabMentionSuggestionsVisible(true)
        subject.setTabMentionSuggestionsVisible(false)

        XCTAssertEqual(subject.chipsViewController.startActionCount, 1)
        XCTAssertFalse(subject.chipsViewController.view.isHidden)
    }

    // MARK: - Chips entrance

    /// An empty batch must not consume the entrance: page context attaches before suggestions
    /// resolve, so the first batches legitimately carry nothing to animate.
    func testAnEmptyBatchDoesNotConsumeTheEntrance() {
        let (subject, _, _) = makeSubject()

        subject.showChipsIfNeeded()
        XCTAssertFalse(subject.hasShownChipsForTesting)

        subject.chipsViewController.updateStartActions(suggestions: [], quickActions: [.summarize])
        subject.showChipsIfNeeded()
        XCTAssertTrue(subject.hasShownChipsForTesting)
    }

    func testEntranceIsConsumedByTheFirstBatchWithChips() {
        let (subject, _, _) = makeSubject()
        subject.chipsViewController.updateStartActions(suggestions: [], quickActions: [.summarize])

        subject.showChipsIfNeeded()
        XCTAssertTrue(subject.hasShownChipsForTesting)

        subject.chipsViewController.updateStartActions(suggestions: [], quickActions: [.summarize, .askAboutPage])
        subject.showChipsIfNeeded()

        XCTAssertTrue(subject.hasShownChipsForTesting)
        XCTAssertEqual(subject.chipsViewController.startActionCount, 2)
    }

    /// Suggestions can resolve while the keyboard is still coming up. They show straight away and ride it
    /// up, rather than waiting for it to stop and landing afterwards.
    func testABatchArrivingBeforeTheKeyboardSettlesShowsImmediately() {
        let (subject, _, _) = makeSubject()
        subject.chipsViewController.updateStartActions(suggestions: [], quickActions: [.summarize])

        subject.showChipsIfNeeded()

        XCTAssertTrue(subject.hasShownChipsForTesting)
    }
}
