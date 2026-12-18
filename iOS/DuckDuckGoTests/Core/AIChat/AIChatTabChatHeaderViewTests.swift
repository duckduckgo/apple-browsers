//
//  AIChatTabChatHeaderViewTests.swift
//  DuckDuckGoTests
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

import FeatureFlags_iOS
import Testing
import UIKit
import XCTest
@testable import DuckDuckGo

final class AIChatTabChatHeaderViewTests: XCTestCase {

    private var header: AIChatTabChatHeaderView!

    override func setUp() {
        super.setUp()
        header = AIChatTabChatHeaderView(frame: CGRect(x: 0, y: 0, width: 390, height: 60))
        header.configure(isSubscriptionActive: true)
    }

    override func tearDown() {
        header = nil
        super.tearDown()
    }

    func testVoiceSessionActive_hidesCloseButtonChatListPillAndTitle() {
        header.setVoiceSessionActive(true, backgroundColor: .black)

        XCTAssertTrue(header.leadingButtonPill.isHidden, "Close button pill must hide while voice session is active")
        XCTAssertTrue(header.chatListButtonPill.isHidden, "Chat-list pill must hide while voice session is active")
        XCTAssertTrue(header.titleHolder.isHidden, "Title holder must hide while voice session is active")
    }

    func testVoiceSessionInactive_restoresCloseButtonChatListPillAndTitle() {
        header.setVoiceSessionActive(true, backgroundColor: .black)
        header.setVoiceSessionActive(false)

        XCTAssertFalse(header.leadingButtonPill.isHidden, "Close button pill must reappear when voice session ends")
        XCTAssertFalse(header.chatListButtonPill.isHidden, "Chat-list pill must reappear when voice session ends")
        XCTAssertFalse(header.titleHolder.isHidden, "Title holder must reappear when voice session ends")
    }

    func testWhenVerticalBarHostsButtons_thenBarTopGetsCloseAndChatsEachAloneAndHeaderHidesThem() {
        header.hostsButtonsInVerticalBar = true

        XCTAssertEqual(header.verticalBarTopButtonGroups.map { $0.buttons.map(\.accessibilityLabel) }, [
            [UserText.aiChatHeaderCloseTabAccessibilityLabel],
            [UserText.aiChatHeaderRecentChatsAccessibilityLabel],
        ])
        XCTAssertEqual(header.verticalBarTabSwitcher.accessibilityLabel, UserText.tabSwitcherAccessibilityLabel)
        XCTAssertEqual(header.leadingButtonPill.superview?.isHidden, true)
        XCTAssertFalse(header.titleHolder.isHidden, "The title stays in the header")
    }

    func testWhenVerticalBarStopsHostingButtons_thenHeaderShowsThemAgain() {
        header.hostsButtonsInVerticalBar = true
        header.hostsButtonsInVerticalBar = false

        XCTAssertEqual(header.leadingButtonPill.superview?.isHidden, false)
    }

    func testWhenVoiceSessionStartsWhileVerticalBarHostsButtons_thenBarDropsCloseAndChatsAndIsToldOfIt() {
        var changeCount = 0
        header.hostsButtonsInVerticalBar = true
        header.verticalBarButtonsDidChange = { changeCount += 1 }

        header.setVoiceSessionActive(true, backgroundColor: .black)

        XCTAssertTrue(header.verticalBarTopButtonGroups.isEmpty)
        XCTAssertEqual(changeCount, 1)
    }

    func testWhenVerticalBarDoesNotHostButtons_thenVoiceSessionDoesNotReportAChange() {
        var changeCount = 0
        header.verticalBarButtonsDidChange = { changeCount += 1 }

        header.setVoiceSessionActive(true, backgroundColor: .black)

        XCTAssertEqual(changeCount, 0)
    }

    func testSetTabIconState_updatesVerticalBarTabSwitcher() {
        header.setTabIconState(count: 12, hasUnread: false, isFireMode: false)

        let tabSwitcher = header.verticalBarTabSwitcher as? TabSwitcherStaticButton
        XCTAssertEqual(tabSwitcher?.text, "12")
    }

    func testSetTabIconState_zeroCount_clearsLabel() {
        header.setTabIconState(count: 0, hasUnread: false, isFireMode: false)
        XCTAssertNil(header.tabSwitcherView.label.text, "Count zero must render as a blank label")
    }

    func testSetTabIconState_countBelowThreshold_rendersAsNumber() {
        header.setTabIconState(count: 12, hasUnread: false, isFireMode: false)
        XCTAssertEqual(header.tabSwitcherView.label.text, "12")
    }

    func testSetTabIconState_countAtThreshold_rendersAsInfinitySymbol() {
        header.setTabIconState(count: TabSwitcherStaticView.maxTextTabs, hasUnread: false, isFireMode: false)
        XCTAssertEqual(header.tabSwitcherView.label.text, "∞")
    }

    func testSetTabIconState_hasUnread_propagatesToRenderer() {
        header.setTabIconState(count: 3, hasUnread: true, isFireMode: false)
        XCTAssertTrue(header.tabSwitcherView.hasUnread, "Unread state must flow through to the renderer")
    }

    func testSetTabIconState_fireMode_propagatesToRenderer() {
        header.setTabIconState(count: 3, hasUnread: false, isFireMode: true)
        XCTAssertTrue(header.tabSwitcherView.isFireMode, "Fire-mode state must flow through to the renderer")
    }

    func testSetOnboardingLocked_true_dimsTheEnclosingPills() {
        header.setOnboardingLocked(true)

        XCTAssertEqual(header.leadingButtonPill.alpha, 0.5, accuracy: 0.001,
                       "Close button pill (not just the icon) must dim when locked so the glass background fades too")
        XCTAssertEqual(header.chatListButtonPill.alpha, 0.5, accuracy: 0.001,
                       "Chat-list pill (not just the icon) must dim when locked so the glass background fades too")
    }

    func testSetOnboardingLocked_false_restoresPillAlpha() {
        header.setOnboardingLocked(true)
        header.setOnboardingLocked(false)

        XCTAssertEqual(header.leadingButtonPill.alpha, 1, accuracy: 0.001)
        XCTAssertEqual(header.chatListButtonPill.alpha, 1, accuracy: 0.001)
    }

    func testNewTabActionsLayout_hasNoCloseButton() {
        let header = AIChatTabChatHeaderView(isFireModeEnabled: true, shouldShowImageGeneration: true, layout: .newTabActions)

        XCTAssertNil(header.leadingButtonPill.superview)
        XCTAssertNotNil(header.chatListButtonPill.superview)
    }

    func testStandardLayout_keepsCloseButton() {
        let header = AIChatTabChatHeaderView(isFireModeEnabled: true, shouldShowImageGeneration: true, layout: .standard)

        XCTAssertNotNil(header.leadingButtonPill.superview)
    }

    func testNewTabActionsLayout_plusMenuListsNewTabSectionThenSearch() throws {
        let header = AIChatTabChatHeaderView(isFireModeEnabled: true, shouldShowImageGeneration: true, layout: .newTabActions)

        let sections = try XCTUnwrap(header.plusMenu?.children as? [UIMenu])

        XCTAssertEqual(sections.map(\.title), [UserText.aiChatHeaderNewTabSectionTitle, ""])
        XCTAssertEqual(sections.map { $0.children.compactMap { ($0 as? UIAction)?.title } }, [
            [UserText.aiChatHeaderNewTabChatTitle, UserText.aiChatHeaderNewTabVoiceChatTitle, UserText.aiChatHeaderNewTabImageTitle],
            [UserText.aiChatHeaderNewTabSearchTitle],
        ])
    }

    func testNewTabActionsLayout_plusMenuOmitsImageWhenImageGenerationIsHidden() throws {
        let header = AIChatTabChatHeaderView(isFireModeEnabled: true, shouldShowImageGeneration: false, layout: .newTabActions)

        let sections = try XCTUnwrap(header.plusMenu?.children as? [UIMenu])

        XCTAssertEqual(sections.first?.children.compactMap { ($0 as? UIAction)?.title },
                       [UserText.aiChatHeaderNewTabChatTitle, UserText.aiChatHeaderNewTabVoiceChatTitle])
    }

    func testFreeIneligibleHeaderShowsNeutralTitleWithoutUpgradeImpressionOrAction() throws {
        let (header, delegate) = makeHeaderWithSpyDelegate()
        header.setContainerVisible(true)
        header.configure(isSubscriptionActive: false, allowsSubscriptionUpsell: false)
        let plate = try XCTUnwrap(header.titleHolder.subviews.compactMap { $0 as? UIControl }.first)
        let titleLabel = try XCTUnwrap(header.titleHolder.subviews.compactMap { $0 as? UILabel }.first)

        XCTAssertTrue(plate.isHidden)
        XCTAssertTrue(plate.accessibilityElementsHidden)
        XCTAssertFalse(titleLabel.isHidden)
        XCTAssertEqual(titleLabel.text, UserText.aiChatHeaderPaidTitle)
        // The title shows on its own; only the upgrade plate (chevron) may hold an image.
        XCTAssertTrue(imageViews(in: header.titleHolder, excluding: plate).isEmpty)
        XCTAssertEqual(delegate.upgradePlateDidBecomeVisibleCount, 0)

        plate.sendActions(for: .touchUpInside)
        let freeTitleStack = try XCTUnwrap(plate.subviews.compactMap { $0 as? UIStackView }.first)
        let upgradeLabel = try XCTUnwrap(freeTitleStack.arrangedSubviews.compactMap { $0 as? UILabel }.first)
        let accessibilityAction = try XCTUnwrap(upgradeLabel.accessibilityCustomActions?.first)
        XCTAssertEqual(accessibilityAction.actionHandler?(accessibilityAction), false)
        XCTAssertEqual(delegate.upgradeTappedCount, 0)

        header.setAllowsSubscriptionUpsell(true)
        XCTAssertEqual(accessibilityAction.actionHandler?(accessibilityAction), true)
        XCTAssertEqual(delegate.upgradeTappedCount, 1)
    }

    func testAvailabilityChangesRestoreUpgradePlateAndItsImpression() throws {
        let (header, delegate) = makeHeaderWithSpyDelegate()
        header.setContainerVisible(true)
        header.configure(isSubscriptionActive: false, allowsSubscriptionUpsell: false)
        header.setAllowsSubscriptionUpsell(true)
        let plate = try XCTUnwrap(header.titleHolder.subviews.compactMap { $0 as? UIControl }.first)
        XCTAssertFalse(plate.isHidden)
        XCTAssertEqual(delegate.upgradePlateDidBecomeVisibleCount, 1)
        plate.sendActions(for: .touchUpInside)
        XCTAssertEqual(delegate.upgradeTappedCount, 1)

        header.setAllowsSubscriptionUpsell(false)
        plate.sendActions(for: .touchUpInside)
        XCTAssertTrue(plate.isHidden)
        XCTAssertEqual(delegate.upgradeTappedCount, 1)
        XCTAssertEqual(delegate.upgradePlateDidBecomeVisibleCount, 1)
    }

    func testNeutralHeaderPreservesVoiceAndOnboardingVisibility() throws {
        header.configure(isSubscriptionActive: false, allowsSubscriptionUpsell: false)
        let titleLabel = try XCTUnwrap(header.titleHolder.subviews.compactMap { $0 as? UILabel }.first)
        header.setVoiceSessionActive(true)
        XCTAssertTrue(header.titleHolder.isHidden)
        header.setVoiceSessionActive(false)
        XCTAssertFalse(header.titleHolder.isHidden)

        header.setOnboardingLocked(true)
        XCTAssertTrue(titleLabel.isHidden)
        header.setOnboardingLocked(false)
        XCTAssertFalse(titleLabel.isHidden)
    }

    func testPaidHeaderRetainsTitleWhenPurchaseIsUnavailable() throws {
        let (header, delegate) = makeHeaderWithSpyDelegate()
        header.setContainerVisible(true)
        header.configure(isSubscriptionActive: true, allowsSubscriptionUpsell: false)
        let titleLabel = try XCTUnwrap(header.titleHolder.subviews.compactMap { $0 as? UILabel }.first)
        XCTAssertFalse(titleLabel.isHidden)
        XCTAssertEqual(delegate.upgradePlateDidBecomeVisibleCount, 0)
    }

    func testPaidHeaderShowsTitleWithoutIcon() throws {
        header.configure(isSubscriptionActive: true, allowsSubscriptionUpsell: false)
        let plate = try XCTUnwrap(header.titleHolder.subviews.compactMap { $0 as? UIControl }.first)
        XCTAssertTrue(imageViews(in: header.titleHolder, excluding: plate).isEmpty)
    }

    private func imageViews(in view: UIView, excluding excluded: UIView) -> [UIImageView] {
        view.subviews.filter { $0 !== excluded }.flatMap { subview in
            [subview as? UIImageView].compactMap { $0 } + imageViews(in: subview, excluding: excluded)
        }
    }

    // MARK: - Upgrade plate impressions

    /// Fresh header with an unresolved subscription state and a hidden container — the state the view is
    /// in right after construction, before either the coordinator or the feature check has said anything.
    private func makeHeaderWithSpyDelegate() -> (AIChatTabChatHeaderView, SpyAIChatTabChatHeaderViewDelegate) {
        let header = AIChatTabChatHeaderView(frame: CGRect(x: 0, y: 0, width: 390, height: 60))
        let delegate = SpyAIChatTabChatHeaderViewDelegate()
        header.delegate = delegate
        return (header, delegate)
    }

    func testUpgradePlate_becomesVisible_notifiesDelegateOnce() {
        let (header, delegate) = makeHeaderWithSpyDelegate()

        header.setContainerVisible(true)
        header.configure(isSubscriptionActive: false)

        XCTAssertEqual(delegate.upgradePlateDidBecomeVisibleCount, 1)
    }

    func testUpgradePlate_repeatedStateRefreshes_doNotNotifyAgain() {
        let (header, delegate) = makeHeaderWithSpyDelegate()
        header.setContainerVisible(true)
        header.configure(isSubscriptionActive: false)

        // Stands in for what a session actually does: prompt submissions and navigations re-run the
        // subscription refresh and the tab-icon refresh without changing effective visibility.
        header.configure(isSubscriptionActive: false)
        header.setContainerVisible(true)
        header.setTabIconState(count: 4, hasUnread: true, isFireMode: false)
        header.configure(isSubscriptionActive: false)

        XCTAssertEqual(delegate.upgradePlateDidBecomeVisibleCount, 1,
                       "Repeated writes that leave effective visibility unchanged must not re-fire the impression")
    }

    func testUpgradePlate_stateChurnWhileContainerHidden_thenShown_notifiesOnce() {
        let (header, delegate) = makeHeaderWithSpyDelegate()

        // Each of these changes the view state while the plate stays off screen, so none of them is an
        // appearance. Only the container showing up is.
        header.configure(isSubscriptionActive: false)
        header.setVoiceSessionActive(true)
        header.setVoiceSessionActive(false)
        header.setOnboardingLocked(true)
        header.setOnboardingLocked(false)
        XCTAssertEqual(delegate.upgradePlateDidBecomeVisibleCount, 0)

        header.setContainerVisible(true)

        XCTAssertEqual(delegate.upgradePlateDidBecomeVisibleCount, 1)
    }

    func testUpgradePlate_containerHiddenThenShown_notifiesAgain() {
        let (header, delegate) = makeHeaderWithSpyDelegate()
        header.setContainerVisible(true)
        header.configure(isSubscriptionActive: false)

        header.setContainerVisible(false)
        header.setContainerVisible(true)

        XCTAssertEqual(delegate.upgradePlateDidBecomeVisibleCount, 2,
                       "Leaving and re-entering the Duck.ai tab is a second appearance")
    }

    func testUpgradePlate_voiceSession_suppressesThenReNotifiesOnExit() {
        let (header, delegate) = makeHeaderWithSpyDelegate()
        header.setContainerVisible(true)
        header.configure(isSubscriptionActive: false)

        header.setVoiceSessionActive(true)
        XCTAssertEqual(delegate.upgradePlateDidBecomeVisibleCount, 1, "Entering voice must not fire")

        header.setVoiceSessionActive(false)
        XCTAssertEqual(delegate.upgradePlateDidBecomeVisibleCount, 2, "Leaving voice re-shows the plate")
    }

    func testUpgradePlate_titleHolderHidden_neverNotifiesEvenWhenContainerVisible() {
        let (header, delegate) = makeHeaderWithSpyDelegate()

        header.setVoiceSessionActive(true)
        header.setContainerVisible(true)
        header.configure(isSubscriptionActive: false)

        XCTAssertTrue(header.titleHolder.isHidden)
        XCTAssertEqual(delegate.upgradePlateDidBecomeVisibleCount, 0,
                       "The container flag alone must not fire while nothing is on screen")
    }

    func testUpgradePlate_unresolvedSubscriptionState_doesNotNotify_thenNotifiesOnceOnResolvingInactive() {
        let (header, delegate) = makeHeaderWithSpyDelegate()

        header.setContainerVisible(true)
        XCTAssertEqual(delegate.upgradePlateDidBecomeVisibleCount, 0,
                       "An unresolved subscription state renders a blank slot, not the plate")

        header.configure(isSubscriptionActive: false)

        XCTAssertEqual(delegate.upgradePlateDidBecomeVisibleCount, 1)
    }

    func testUpgradePlate_subscriptionResolvesActive_doesNotNotify() {
        let (header, delegate) = makeHeaderWithSpyDelegate()

        header.setContainerVisible(true)
        header.configure(isSubscriptionActive: true)

        XCTAssertEqual(delegate.upgradePlateDidBecomeVisibleCount, 0)
    }

    func testUpgradePlate_onboardingLocked_doesNotNotify_thenNotifiesOnceOnUnlock() {
        let (header, delegate) = makeHeaderWithSpyDelegate()

        header.setOnboardingLocked(true)
        header.setContainerVisible(true)
        header.configure(isSubscriptionActive: false)
        XCTAssertEqual(delegate.upgradePlateDidBecomeVisibleCount, 0,
                       "The fire onboarding step hides the plate, so there is nothing to count")

        header.setOnboardingLocked(false)

        XCTAssertEqual(delegate.upgradePlateDidBecomeVisibleCount, 1,
                       "Finishing onboarding reveals the plate — that is its first appearance")
    }

    func testUpgradePlate_subscriptionResolvesBeforeContainerAppears_notifiesOnce() {
        let (header, delegate) = makeHeaderWithSpyDelegate()

        header.configure(isSubscriptionActive: false)
        header.setContainerVisible(true)

        XCTAssertEqual(delegate.upgradePlateDidBecomeVisibleCount, 1,
                       "Which of the two arrives first must not change the count — the subscription check is async")
    }
}

@MainActor
@Suite("Duck.ai tab header home button")
struct AIChatTabChatHeaderViewHomeButtonTests {

    private enum IPhone: DevicePlatformProviding { static let isIphone = true }
    private enum IPad: DevicePlatformProviding { static let isIphone = false }

    struct LayoutCase: CustomTestStringConvertible {
        let homeButtonOn: Bool
        let handoffOn: Bool
        let isPhone: Bool
        let expected: AIChatTabChatHeaderView.Layout

        var testDescription: String { "home \(homeButtonOn), handoff \(handoffOn), \(isPhone ? "iPhone" : "iPad") → \(expected)" }
    }

    static let layoutCases: [LayoutCase] = [
        LayoutCase(homeButtonOn: true, handoffOn: true, isPhone: true, expected: .newTabActionsWithHomeButton),
        LayoutCase(homeButtonOn: true, handoffOn: true, isPhone: false, expected: .newTabActions),
        LayoutCase(homeButtonOn: true, handoffOn: false, isPhone: true, expected: .standard),
        LayoutCase(homeButtonOn: true, handoffOn: false, isPhone: false, expected: .standard),
        LayoutCase(homeButtonOn: false, handoffOn: true, isPhone: true, expected: .newTabActions),
        LayoutCase(homeButtonOn: false, handoffOn: true, isPhone: false, expected: .newTabActions),
        LayoutCase(homeButtonOn: false, handoffOn: false, isPhone: true, expected: .standard),
        LayoutCase(homeButtonOn: false, handoffOn: false, isPhone: false, expected: .standard),
    ]

    @available(iOS 16, macOS 13, *)
    @Test("Layout follows the home button flag, the handoff flag and the device", .timeLimit(.minutes(1)), arguments: layoutCases)
    func layoutSelection(_ testCase: LayoutCase) {
        var flags: [FeatureFlag] = []
        if testCase.homeButtonOn { flags.append(.aiChatTabHomeButton) }
        if testCase.handoffOn { flags.append(.aiChatTabHandoffImprovements) }

        let featureFlagger = MockFeatureFlagger(enabledFeatureFlags: flags)
        let homeButton = AIChatTabHomeButtonFeature(featureFlagger: featureFlagger, devicePlatform: testCase.isPhone ? IPhone.self : IPad.self)

        let layout = AIChatTabChatHeaderView.Layout(featureFlagger: featureFlagger, homeButton: homeButton)

        #expect(layout == testCase.expected)
    }

    @available(iOS 16, macOS 13, *)
    @Test("Home layout shows a home button in the left pill, next to chat history", .timeLimit(.minutes(1)))
    func homeLayoutShowsHomeButton() throws {
        let header = AIChatTabChatHeaderView(isFireModeEnabled: true, shouldShowImageGeneration: true, layout: .newTabActionsWithHomeButton)

        let homeButton = try #require(Self.leadingButton(in: header))
        #expect(homeButton.accessibilityLabel == UserText.homeTabTitle)
        #expect(homeButton.accessibilityIdentifier == AIChatTabChatHeaderView.chevronButtonAccessibilityIdentifier)
        #expect(header.leadingButtonPill.superview === header.chatListButtonPill.superview)
    }

    @available(iOS 16, macOS 13, *)
    @Test("Home layout keeps the new-tab Plus menu", .timeLimit(.minutes(1)))
    func homeLayoutKeepsPlusMenu() {
        let home = AIChatTabChatHeaderView(isFireModeEnabled: true, shouldShowImageGeneration: true, layout: .newTabActionsWithHomeButton)
        let newTabActions = AIChatTabChatHeaderView(isFireModeEnabled: true, shouldShowImageGeneration: true, layout: .newTabActions)

        #expect(Self.titles(of: home.plusMenu) == Self.titles(of: newTabActions.plusMenu))
    }

    @available(iOS 16, macOS 13, *)
    @Test("Tapping home tells the delegate", .timeLimit(.minutes(1)))
    func tappingHomeCallsDelegate() throws {
        let header = AIChatTabChatHeaderView(isFireModeEnabled: true, shouldShowImageGeneration: true, layout: .newTabActionsWithHomeButton)
        let delegate = SpyAIChatTabChatHeaderViewDelegate()
        header.delegate = delegate

        try #require(Self.leadingButton(in: header)).sendActions(for: .touchUpInside)

        #expect(delegate.homeTappedCount == 1)
        #expect(delegate.newSearchTappedCount == 0)
    }

    private static func leadingButton(in header: AIChatTabChatHeaderView) -> UIButton? {
        header.leadingButtonPill.contentView.subviews.compactMap { $0 as? UIButton }.first
    }

    private static func titles(of menu: UIMenu?) -> [[String]] {
        (menu?.children ?? []).map { ($0 as? UIMenu)?.children.map(\.title) ?? [$0.title] }
    }
}

private final class SpyAIChatTabChatHeaderViewDelegate: AIChatTabChatHeaderViewDelegate {

    private(set) var upgradePlateDidBecomeVisibleCount = 0
    private(set) var upgradeTappedCount = 0
    private(set) var homeTappedCount = 0
    private(set) var newSearchTappedCount = 0

    func aiChatTabChatHeaderUpgradePlateDidBecomeVisible() {
        upgradePlateDidBecomeVisibleCount += 1
    }

    func aiChatTabChatHeaderDidTapChatList() {}
    func aiChatTabChatHeaderDidTapUpgrade() { upgradeTappedCount += 1 }
    func aiChatTabChatHeaderDidTapClose() {}
    func aiChatTabChatHeaderDidTapHome() { homeTappedCount += 1 }
    func aiChatTabChatHeaderDidTapNewChat() {}
    func aiChatTabChatHeaderDidTapNewVoiceChat() {}
    func aiChatTabChatHeaderDidTapNewImage() {}
    func aiChatTabChatHeaderDidTapNewTab() {}
    func aiChatTabChatHeaderDidTapNewSearch() { newSearchTappedCount += 1 }
    func aiChatTabChatHeaderDidTapNewFireTab() {}
    func aiChatTabChatHeaderDidTapTabSwitcher() {}
    func aiChatTabChatHeaderPlusMenuWillOpen() {}
    func aiChatTabChatHeaderPlusMenuWillCloseInPlace() {}
}

@MainActor
@Suite("Duck.ai tab header while iPhone Duo's vertical bar hosts its buttons")
struct AIChatTabChatHeaderViewVerticalBarTests {

    private static let width: CGFloat = 390

    private func makeHeader(hostsButtonsInVerticalBar: Bool) -> AIChatTabChatHeaderView {
        let header = AIChatTabChatHeaderView(frame: CGRect(x: 0, y: 0, width: Self.width, height: 60))
        header.configure(isSubscriptionActive: false)
        header.hostsButtonsInVerticalBar = hostsButtonsInVerticalBar
        header.layoutIfNeeded()
        return header
    }

    private func isShown(_ view: UIView, in header: UIView) -> Bool {
        var current: UIView? = view
        while let candidate = current, candidate !== header {
            if candidate.isHidden || candidate.alpha == 0 { return false }
            current = candidate.superview
        }
        return current === header
    }

    private func headerButton(labelled label: String, in header: UIView) -> UIView? {
        func find(_ view: UIView) -> UIView? {
            if view is UIControl, view.accessibilityLabel == label { return view }
            return view.subviews.lazy.compactMap(find).first
        }
        return find(header)
    }

    @available(iOS 16, macOS 13, *)
    @Test("New Chat stays in the header and tabs leave it", .timeLimit(.minutes(1)))
    func newChatStaysAndTabsLeave() throws {
        let header = makeHeader(hostsButtonsInVerticalBar: true)

        let newChat = try #require(headerButton(labelled: UserText.aiChatHeaderPlusMenuAccessibilityLabel, in: header))
        let tabs = try #require(headerButton(labelled: UserText.tabSwitcherAccessibilityLabel, in: header))
        #expect(isShown(newChat, in: header))
        #expect(!isShown(tabs, in: header))
        #expect(!isShown(header.leadingButtonPill, in: header))
        #expect(!isShown(header.chatListButtonPill, in: header))
        #expect(newChat.convert(newChat.bounds, to: header).minX > header.titleHolder.frame.maxX, "New Chat sits right of the title")
    }

    @available(iOS 16, macOS 13, *)
    @Test("The title leads the header instead of centring", .timeLimit(.minutes(1)))
    func titleLeads() {
        let header = makeHeader(hostsButtonsInVerticalBar: true)

        #expect(header.titleHolder.frame.minX < 16)
        #expect(header.titleHolder.frame.midX < Self.width / 2)
    }

    @available(iOS 16, macOS 13, *)
    @Test("Without the vertical bar, the header keeps its buttons and centres the title", .timeLimit(.minutes(1)), arguments: [false, true])
    func headerRestoresWhenBarStopsHosting(hostedFirst: Bool) throws {
        let header = makeHeader(hostsButtonsInVerticalBar: hostedFirst)
        header.hostsButtonsInVerticalBar = false
        header.setNeedsLayout()
        header.layoutIfNeeded()

        let tabs = try #require(headerButton(labelled: UserText.tabSwitcherAccessibilityLabel, in: header))
        #expect(isShown(tabs, in: header))
        #expect(isShown(header.chatListButtonPill, in: header))
        #expect(abs(header.titleHolder.frame.midX - Self.width / 2) < 1)
    }
}
