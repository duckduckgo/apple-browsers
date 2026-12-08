//
//  EscapeHatchModelTests.swift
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

import Foundation
import Combine
import CoreGraphics
import struct SwiftUI.AnyView
import struct SwiftUI.Text
import Testing
import Core
import PrivacyConfig
@_spi(Testing) import Persistence
@testable import DuckDuckGo

@Suite("Escape Hatch Model")
@MainActor
struct EscapeHatchModelTests {

    private final class SpyRouter: EscapeHatchActionRouter {
        private(set) var burnImmediatelyCalls: [Tab] = []
        private(set) var closeCalls: [Tab] = []
        private(set) var settingsRequests = 0

        func escapeHatchDidRequestSwitch(to tab: Tab) {}
        func escapeHatchDidRequestClose(_ tab: Tab) { closeCalls.append(tab) }
        func escapeHatchDidRequestBurnWithConfirmation(_ tab: Tab, sourceRect: CGRect) {}
        func escapeHatchDidRequestTabSwitcher() {}

        func escapeHatchDidRequestBurnImmediately(_ tab: Tab) {
            burnImmediatelyCalls.append(tab)
        }

        func escapeHatchDidRequestAfterInactivitySettings() {
            settingsRequests += 1
        }
    }

    /// Records the surface-attributed events the view fires through the model wrappers; all other protocol methods are no-ops.
    private final class SpyInstrumentation: NTPAfterIdleInstrumentation {
        private(set) var firedEvents: [String] = []

        func ntpShown(afterIdle: Bool) {}
        func returnToPageTapped(afterIdle: Bool) {}
        func barUsedFromNTP(afterIdle: Bool) {}
        func toggleUsedFromNTP(afterIdle: Bool) {}
        func backButtonUsedFromNTP(afterIdle: Bool) {}
        func appBackgroundedFromNTP(afterIdle: Bool) {}
        func tabSwitcherSelectedFromNTP(afterIdle: Bool) {}
        func escapeHatchTabSwitcherTapped() {}
        func escapeHatchCloseTabTapped() {}
        func escapeHatchBurnTapped(requiredConfirmation: Bool) {}
        func escapeHatchAfterInactivitySettingsTappedFromMenu() { firedEvents.append("afterInactivitySettingsFromMenu") }
        func escapeHatchHiddenFromMenu() {}
        func escapeHatchShown() { firedEvents.append("shown") }
        func escapeHatchMenuShown() { firedEvents.append("menuShown") }
        func escapeHatchReturnToTabTappedFromMenu() { firedEvents.append("returnToTabFromMenu") }
        func escapeHatchCloseTabTappedFromMenu() { firedEvents.append("closeTabFromMenu") }
        func escapeHatchBurnTappedFromMenu(requiredConfirmation: Bool) { firedEvents.append(requiredConfirmation ? "burnWithConfirmationFromMenu" : "burnImmediatelyFromMenu") }
        func escapeHatchSwipeActionPerformed() { firedEvents.append("swipe") }
        func escapeHatchBurnTappedFromButton() { firedEvents.append("burnFromButton") }
    }

    private func makeSUT(targetTab: Tab,
                         router: EscapeHatchActionRouter,
                         lastTabShortcutAdapter: LastTabShortcutAdapter = LastTabShortcutAdapter(keyValueStore: MockKeyValueFileStore()),
                         onShortcutHidden: @escaping () -> Void = {},
                         instrumentation: NTPAfterIdleInstrumentation? = nil) -> EscapeHatchModel {
        EscapeHatchModel(
            title: "title",
            subtitle: "subtitle",
            tabType: .regular,
            domain: nil,
            targetTab: targetTab,
            tabsSource: StaticEscapeHatchTabsSource(tabs: [targetTab]),
            router: router,
            afterInactivityOptionAdapter: AfterInactivityOptionAdapter(
                initialOption: .lastUsedTab,
                keyValueStore: MockKeyValueFileStore()
            ),
            lastTabShortcutAdapter: lastTabShortcutAdapter,
            onShortcutHidden: onShortcutHidden,
            instrumentation: instrumentation
        )
    }

    @available(iOS 16, *)
    @Test("Redesigned resting page retains the supplied hatch and clears its idle context on removal")
    func redesignedPageUpdatesEscapeHatch() {
        let targetTab = Tab(uid: "target-tab")
        let router = SpyRouter()
        let hatch = makeSUT(targetTab: targetTab, router: router)
        let pageModel = NewTabPageViewModel(fireTab: false, pixelFiring: nil)
        let page = RedesignedNewTabPageViewController(blocks: [], pageModel: pageModel, returnSettings: .makeForTests())

        page.setEscapeHatch(hatch)
        #expect(pageModel.escapeHatch === hatch)
        #expect(pageModel.openedAfterIdle)
        pageModel.escapeHatch?.onCloseTab()
        #expect(router.closeCalls.count == 1)
        #expect(router.closeCalls.first === targetTab)

        page.setEscapeHatch(nil)
        #expect(pageModel.escapeHatch == nil)
        #expect(!pageModel.openedAfterIdle)
    }

    @available(iOS 16, macOS 13, *)
    @Test("Showing and dismissing the focused sync promo retains recent chats and the hatch", .timeLimit(.minutes(1)))
    func focusedSyncPromoChangesRetainRecentChats() {
        let hatch = makeSUT(targetTab: Tab(uid: "target-tab"), router: SpyRouter())
        let recents = SuggestionsListViewModel(source: EmptySuggestionsSource())
        let pageModel = NewTabPageViewModel(fireTab: false, pixelFiring: nil)
        let content = LegacyFocusedNewTabPageContent(recentChats: recents, isAddressBarAtBottom: true)
        pageModel.setFocusedContent(content, escapeHatch: hatch)

        var withPromo = content
        withPromo.syncPromo = AnyView(Text("Sync"))
        pageModel.setFocusedContent(withPromo, escapeHatch: hatch)
        #expect(pageModel.focusedContent?.syncPromo != nil)
        #expect(pageModel.focusedContent?.recentChats === recents)
        #expect(pageModel.escapeHatch === hatch)

        pageModel.setFocusedContent(content, escapeHatch: hatch)
        #expect(pageModel.focusedContent?.syncPromo == nil)
        #expect(pageModel.focusedContent?.recentChats === recents)
        #expect(pageModel.escapeHatch === hatch)
    }

    @available(iOS 16, *)
    @Test("Convenience init wires onBurnTabImmediately to the router's no-confirmation method", .timeLimit(.minutes(1)))
    func convenienceInitWiresBurnImmediatelyClosure() {
        let targetTab = Tab(uid: "target-tab")
        let router = SpyRouter()
        let sut = makeSUT(targetTab: targetTab, router: router)

        sut.onBurnTabImmediately()

        #expect(router.burnImmediatelyCalls.count == 1)
        #expect(router.burnImmediatelyCalls.first === targetTab)
    }

    @available(iOS 16, *)
    @Test("primarySwipeAction for a fire tab burns immediately with the burn label", .timeLimit(.minutes(1)))
    func primarySwipeActionForFireTabBurnsImmediately() {
        let targetTab = Tab(fireTab: true)
        let router = SpyRouter()
        let sut = makeSUT(targetTab: targetTab, router: router)

        sut.primarySwipeAction.perform()

        #expect(sut.primarySwipeAction.label == UserText.escapeHatchMenuDeleteTab)
        #expect(router.burnImmediatelyCalls.count == 1)
        #expect(router.burnImmediatelyCalls.first === targetTab)
        #expect(router.closeCalls.isEmpty)
    }

    @available(iOS 16, *)
    @Test("primarySwipeAction for a regular tab closes with the close label", .timeLimit(.minutes(1)))
    func primarySwipeActionForRegularTabCloses() {
        let targetTab = Tab(uid: "regular-tab")
        let router = SpyRouter()
        let sut = makeSUT(targetTab: targetTab, router: router)

        sut.primarySwipeAction.perform()

        #expect(sut.primarySwipeAction.label == UserText.escapeHatchSwipeActionCloseTab)
        #expect(router.closeCalls.count == 1)
        #expect(router.closeCalls.first === targetTab)
        #expect(router.burnImmediatelyCalls.isEmpty)
    }

    @available(iOS 16, macOS 13, *)
    @Test("Refreshing unchanged Duck.ai chat content publishes nothing", .timeLimit(.minutes(1)))
    func unchangedDuckAIGridItemDoesNotPublish() {
        let chatContent = DuckAIGridItem.text(title: "Chat", snippet: "Reply")
        let sut = makeAIChatSUT(duckAIGridItem: chatContent)
        var changeCount = 0
        let cancellable = sut.objectWillChange.sink { changeCount += 1 }

        sut.updateDuckAIGridItem(chatContent)

        #expect(changeCount == 0)
        cancellable.cancel()
    }

    @available(iOS 16, macOS 13, *)
    @Test("Deleting the target chat hides the Return to card", .timeLimit(.minutes(1)))
    func deletingTargetChatHidesCard() {
        let sut = makeAIChatSUT(duckAIGridItem: .text(title: "Chat", snippet: "Reply"))
        #expect(sut.isReturnToTabCardVisible == true)

        sut.updateDuckAIGridItem(nil)

        #expect(sut.duckAIGridItem == nil)
        #expect(sut.isReturnToTabCardVisible == false)
    }

    @available(iOS 16, macOS 13, *)
    @Test("A chat card that never had content stays visible", .timeLimit(.minutes(1)))
    func chatCardWithoutContentStaysVisible() {
        let sut = makeAIChatSUT(duckAIGridItem: nil)

        sut.updateDuckAIGridItem(nil)

        #expect(sut.isReturnToTabCardVisible == true)
    }

    private func makeAIChatSUT(duckAIGridItem: DuckAIGridItem?) -> EscapeHatchModel {
        let targetTab = Tab(uid: "chat-tab")
        return EscapeHatchModel(
            title: "Chat",
            subtitle: "Duck.ai",
            tabType: .aiChat,
            domain: nil,
            targetTab: targetTab,
            duckAIGridItem: duckAIGridItem,
            tabsSource: StaticEscapeHatchTabsSource(tabs: [targetTab]),
            router: SpyRouter(),
            afterInactivityOptionAdapter: AfterInactivityOptionAdapter(initialOption: .lastUsedTab, keyValueStore: MockKeyValueFileStore()),
            lastTabShortcutAdapter: LastTabShortcutAdapter(keyValueStore: MockKeyValueFileStore())
        )
    }

    @available(iOS 16, *)
    @Test("hideShortcut disables the setting and reports telemetry", .timeLimit(.minutes(1)))
    func hideShortcutDisablesAndReports() {
        let adapter = LastTabShortcutAdapter(keyValueStore: MockKeyValueFileStore())
        var hiddenReports = 0
        let sut = makeSUT(targetTab: Tab(uid: "tab"),
                          router: SpyRouter(),
                          lastTabShortcutAdapter: adapter,
                          onShortcutHidden: { hiddenReports += 1 })

        sut.hideShortcut()

        #expect(adapter.isEnabled == false)
        #expect(hiddenReports == 1)
    }

    @available(iOS 16, *)
    @Test("Card is hidden when the shortcut is disabled and the hide feature is available", .timeLimit(.minutes(1)))
    func cardHiddenWhenShortcutDisabled() {
        let adapter = LastTabShortcutAdapter(keyValueStore: MockKeyValueFileStore())
        let sut = makeSUT(targetTab: Tab(uid: "tab"),
                          router: SpyRouter(),
                          lastTabShortcutAdapter: adapter)

        // Target tab is present, so the card is visible while the shortcut is enabled.
        #expect(sut.isReturnToTabCardVisible == true)

        adapter.setEnabled(false)
        #expect(sut.isReturnToTabCardVisible == false)
    }

    // MARK: - Surface-attributed telemetry

    @available(iOS 16, *)
    @Test("menuDidAppear fires the menu shown pixel", .timeLimit(.minutes(1)))
    func menuDidAppearFiresMenuShown() {
        let spy = SpyInstrumentation()
        let sut = makeSUT(targetTab: Tab(uid: "tab"), router: SpyRouter(), instrumentation: spy)

        sut.menuDidAppear()

        #expect(spy.firedEvents == ["menuShown"])
    }

    @available(iOS 16, *)
    @Test("closeTabFromMenu fires the menu pixel and delegates to the close action", .timeLimit(.minutes(1)))
    func closeTabFromMenuFiresPixelAndDelegates() {
        let targetTab = Tab(uid: "tab")
        let router = SpyRouter()
        let spy = SpyInstrumentation()
        let sut = makeSUT(targetTab: targetTab, router: router, instrumentation: spy)

        sut.closeTabFromMenu()

        #expect(spy.firedEvents == ["closeTabFromMenu"])
        #expect(router.closeCalls.count == 1)
        #expect(router.closeCalls.first === targetTab)
    }

    @available(iOS 16, *)
    @Test("burnImmediatelyFromMenu fires the menu pixel and delegates to the burn action", .timeLimit(.minutes(1)))
    func burnImmediatelyFromMenuFiresPixelAndDelegates() {
        let targetTab = Tab(uid: "tab")
        let router = SpyRouter()
        let spy = SpyInstrumentation()
        let sut = makeSUT(targetTab: targetTab, router: router, instrumentation: spy)

        sut.burnImmediatelyFromMenu()

        #expect(spy.firedEvents == ["burnImmediatelyFromMenu"])
        #expect(router.burnImmediatelyCalls.count == 1)
        #expect(router.burnImmediatelyCalls.first === targetTab)
    }

    @available(iOS 16, *)
    @Test("performPrimarySwipeAction fires the swipe pixel and delegates to the primary action", .timeLimit(.minutes(1)))
    func performPrimarySwipeActionFiresPixelAndDelegates() {
        let targetTab = Tab(uid: "regular-tab")
        let router = SpyRouter()
        let spy = SpyInstrumentation()
        let sut = makeSUT(targetTab: targetTab, router: router, instrumentation: spy)

        sut.performPrimarySwipeAction()

        #expect(spy.firedEvents == ["swipe"])
        #expect(router.closeCalls.count == 1)
        #expect(router.closeCalls.first === targetTab)
    }

    @available(iOS 16, *)
    @Test("burnFromButton fires the button pixel and delegates with confirmation for a regular tab", .timeLimit(.minutes(1)))
    func burnFromButtonFiresPixelAndDelegates() {
        let targetTab = Tab(uid: "regular-tab")
        let router = SpyRouter()
        let spy = SpyInstrumentation()
        let sut = makeSUT(targetTab: targetTab, router: router, instrumentation: spy)

        sut.burnFromButton(.zero)

        #expect(spy.firedEvents == ["burnFromButton"])
        #expect(router.burnImmediatelyCalls.isEmpty) // regular tab → confirmation flow, not immediate
    }

    @available(iOS 16, *)
    @Test("Opening after-inactivity settings from the menu fires the menu pixel and routes to settings", .timeLimit(.minutes(1)))
    func openAfterInactivitySettingsFromMenuRoutesAndFiresPixel() {
        let router = SpyRouter()
        let spy = SpyInstrumentation()
        let sut = makeSUT(targetTab: Tab(uid: "target-tab"), router: router, instrumentation: spy)

        sut.openAfterInactivitySettingsFromMenu()

        #expect(router.settingsRequests == 1)
        #expect(spy.firedEvents == ["afterInactivitySettingsFromMenu"])
    }

    @available(iOS 16, *)
    @Test("Opening after-inactivity settings from a fire-tab hatch still routes to settings", .timeLimit(.minutes(1)))
    func openAfterInactivitySettingsFromFireTabHatchRoutesToSettings() {
        let router = SpyRouter()
        let sut = makeSUT(targetTab: Tab(fireTab: true), router: router)

        sut.openAfterInactivitySettingsFromMenu()

        #expect(router.settingsRequests == 1)
    }

    @available(iOS 16, *)
    @Test("Opening after-inactivity settings after the router is released is a no-op", .timeLimit(.minutes(1)))
    func openAfterInactivitySettingsWithReleasedRouterIsNoop() {
        var router: SpyRouter? = SpyRouter()
        let sut = makeSUT(targetTab: Tab(uid: "target-tab"), router: router!)
        router = nil

        sut.openAfterInactivitySettingsFromMenu() // must not crash
    }

    @available(iOS 16, *)
    @Test("afterInactivityOption reads through to the adapter's current value", .timeLimit(.minutes(1)))
    func afterInactivityOptionReadsThroughAdapter() {
        let router = SpyRouter()
        let adapter = AfterInactivityOptionAdapter(initialOption: .lastUsedTab, keyValueStore: MockKeyValueFileStore())
        let targetTab = Tab(uid: "target-tab")
        let sut = EscapeHatchModel(
            title: "title",
            subtitle: "subtitle",
            tabType: .regular,
            domain: nil,
            targetTab: targetTab,
            tabsSource: StaticEscapeHatchTabsSource(tabs: [targetTab]),
            router: router,
            afterInactivityOptionAdapter: adapter,
            lastTabShortcutAdapter: LastTabShortcutAdapter(keyValueStore: MockKeyValueFileStore())
        )
        #expect(sut.afterInactivityOption == .lastUsedTab)

        adapter.afterInactivityOption = .newTab // simulates a change made in Settings

        #expect(sut.afterInactivityOption == .newTab)
    }
}
