//
//  TabManagerTests.swift
//  DuckDuckGo
//
//  Copyright © 2025 DuckDuckGo. All rights reserved.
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
import BrowserServicesKit
@_spi(Testing) import Persistence
import BrowserServicesKitTestsUtils
import Combine
import Common
import ConcurrencyExtensions
import FeatureFlags_iOS
import Core
@_spi(Testing) import PixelKit
import PrivacyConfig
@testable import PrivacyDashboard
@_spi(Testing) import Subscription
import XCTest
import WebExtensions
import WebExtensionsTestSupport
import WebKit
@testable import DuckDuckGo

@MainActor
final class TabManagerTests: XCTestCase {

    func testOwnerRemovalDetachesSourcesEvenWithoutCachedController() throws {
        let fixture = BrowserToolsBridgeFixture()
        fixture.flags.enabledFeatureFlags.append(.aiChatBrowserToolSwitchToTab)
        defer { fixture.cleanUp() }
        let model = TabsModel(tabs: [fixture.owner], desktop: false)
        let manager = try makeManager(model, featureFlagger: fixture.flags)
        fixture.script.bindBrowserTools(to: manager.browserToolsService, owner: fixture.owner) { [weak manager, weak owner = fixture.owner] in
            guard let manager, let owner else { return nil }
            return manager.makeBrowserToolScope(for: owner)
        }
        XCTAssertNil(manager.controller(for: fixture.owner))
        XCTAssertNotNil(manager.browserToolsService.configuration(for: fixture.script))
        manager.remove(tab: fixture.owner)
        XCTAssertNil(fixture.script.browserToolsService)
        XCTAssertNil(manager.browserToolsService.configuration(for: fixture.script))
    }

    func testNormalControllerReceivesSharedServiceAndWeakOwnerScopeBeforeUse() throws {
        let fixture = BrowserToolsBridgeFixture()
        fixture.flags.enabledFeatureFlags.append(.aiChatBrowserToolSwitchToTab)
        defer { fixture.cleanUp() }
        let model = TabsModel(tabs: [fixture.owner], desktop: false)
        let manager = try makeManager(model, featureFlagger: fixture.flags)
        let controller = try XCTUnwrap(manager.current(createIfNeeded: true))
        XCTAssertTrue(controller.browserToolsService === manager.browserToolsService)
        XCTAssertEqual(controller.browserToolScopeFactory?()?.ownerTabID, fixture.owner.uid)
        fixture.script.bindBrowserTools(to: manager.browserToolsService, owner: fixture.owner, makeScope: try XCTUnwrap(controller.browserToolScopeFactory))
        XCTAssertNotNil(manager.browserToolsService.configuration(for: fixture.script))
        controller.prepareForDataClearing()
        XCTAssertNil(fixture.script.browserToolsService)
        XCTAssertNil(manager.browserToolsService.configuration(for: fixture.script))
        XCTAssertNil(controller.browserToolScopeFactory)
        XCTAssertNil(controller.browserToolsService)
        XCTAssertNil(controller.aiChatContextualSheetCoordinator.browserToolScopeFactory)
    }

    func testControllerCreatedWithParentFlagDisabledReceivesServiceThatEnablesWithoutReplacement() throws {
        let fixture = BrowserToolsBridgeFixture(enabledFlags: [.aiChatBrowserToolListOpenTabs])
        defer { fixture.cleanUp() }
        let model = TabsModel(tabs: [fixture.owner], desktop: false)
        let manager = try makeManager(model, featureFlagger: fixture.flags)
        let controller = try XCTUnwrap(manager.current(createIfNeeded: true))
        defer { controller.prepareForDataClearing() }
        XCTAssertTrue(controller.browserToolsService === manager.browserToolsService)
        XCTAssertEqual(controller.browserToolScopeFactory?()?.ownerTabID, fixture.owner.uid)
        fixture.script.bindBrowserTools(to: manager.browserToolsService, owner: fixture.owner,
                                       makeScope: try XCTUnwrap(controller.browserToolScopeFactory))
        XCTAssertNil(manager.browserToolsService.configuration(for: fixture.script))

        fixture.flags.enabledFeatureFlags = [.aiChatBrowserTools, .aiChatBrowserToolListOpenTabs]
        fixture.flags.triggerUpdate()
        XCTAssertTrue(manager.current(createIfNeeded: true) === controller)
        XCTAssertEqual(manager.browserToolsService.configuration(for: fixture.script)?.capabilities, [.listOpenTabs])
    }

    override func tearDown() {
        UserDefaults.app.removeObject(forKey: FireModeCapability.isFireModeEnabledKey)
        UserDefaults.app.removeObject(forKey: UserDefaultsWrapper<Bool>.Key.faviconTabsCacheNeedsCleanup.rawValue)
        super.tearDown()
    }

    func testWhenClosingOnlyOpenTabThenASingleEmptyTabIsAdded() async throws {

        let tabsModel = TabsModel(desktop: false)
        XCTAssertEqual(1, tabsModel.count)

        let originalTab = try XCTUnwrap(tabsModel.get(tabAt: 0))
        XCTAssertTrue(originalTab === tabsModel.get(tabAt: 0))

        let manager = try makeManager(tabsModel)
        manager.remove(tab: originalTab)

        XCTAssertEqual(1, tabsModel.count)
        XCTAssertFalse(originalTab === tabsModel.get(tabAt: 0))
    }

    func testWhenTabOpenedFromOtherTabThenRemovingTabSetsIndexToPreviousTab() async throws {
        let tabsModel = TabsModel(desktop: false)
        let exampleTab = Tab(link: Link(title: "example", url: URL(string: "https://example.com")!))
        tabsModel.insert(tab: exampleTab, placement: .atEnd, selectNewTab: true)
        tabsModel.insert(tab: Tab(), placement: .atEnd, selectNewTab: true)
        XCTAssertEqual(3, tabsModel.count)

        tabsModel.select(tab: exampleTab)

        let manager = try makeManager(tabsModel)

        // We expect the new tab to be the index after whatever was current (ie zero)
        XCTAssertEqual(1, tabsModel.currentIndex)
        XCTAssertEqual("https://example.com", tabsModel.tabs[1].link?.url.absoluteString)

        XCTAssertEqual(3, tabsModel.count)

        manager.remove(tab: exampleTab)
        // We expect the new current index to be the previous index
        XCTAssertEqual(0, tabsModel.currentIndex)
    }

    func testBackgroundTabsShowingDeletedChatsExcludeSelectedTabAndOtherChats() throws {
        func chatTab(_ chatID: String) -> Tab {
            Tab(link: Link(title: "chat", url: URL(string: "https://duckduckgo.com/?q=DuckDuckGo+AI+Chat&ia=chat&duckai=4&chatID=\(chatID)")!))
        }
        let deletedInBackground = chatTab("deleted")
        let otherChat = chatTab("other")
        let website = Tab(link: Link(title: "example", url: URL(string: "https://example.com")!))
        let deletedSelected = chatTab("deleted")
        let tabsModel = TabsModel(tabs: [deletedInBackground, otherChat, website, deletedSelected], desktop: false)
        tabsModel.select(tab: deletedSelected)
        let manager = try makeManager(tabsModel)

        let tabs = manager.backgroundTabs(showing: .ids(["deleted"]), in: .normal)

        XCTAssertEqual(tabs, [deletedInBackground])
    }

    func testBackgroundTabsShowingAllDeletedChatsIncludeEveryOtherChatTab() throws {
        func chatTab(_ chatID: String) -> Tab {
            Tab(link: Link(title: "chat", url: URL(string: "https://duckduckgo.com/?q=DuckDuckGo+AI+Chat&ia=chat&duckai=4&chatID=\(chatID)")!))
        }
        let firstChat = chatTab("first")
        let secondChat = chatTab("second")
        let newChat = Tab(link: Link(title: "chat", url: URL(string: "https://duckduckgo.com/?q=DuckDuckGo+AI+Chat&ia=chat&duckai=4")!))
        let website = Tab(link: Link(title: "example", url: URL(string: "https://example.com")!))
        let selectedChat = chatTab("selected")
        let tabsModel = TabsModel(tabs: [firstChat, secondChat, newChat, website, selectedChat], desktop: false)
        tabsModel.select(tab: selectedChat)
        let manager = try makeManager(tabsModel)

        let tabs = manager.backgroundTabs(showing: .all, in: .normal)

        XCTAssertEqual(tabs, [firstChat, secondChat])
    }

    func testWhenTabRemovedThenAppSwitcherSnapshotsAreCleared() async throws {
        let tabsModel = TabsModel(desktop: false)
        let tab = try XCTUnwrap(tabsModel.tabs.first)
        let snapshotsCleared = expectation(description: "App switcher snapshots cleared")
        let manager = try makeManager(tabsModel,
                                      clearAppSwitcherSnapshots: { snapshotsCleared.fulfill() })

        manager.remove(tab: tab)

        await fulfillment(of: [snapshotsCleared], timeout: 1.0)
    }

    func testWhenAppBecomesActiveAndExcessPreviewsThenCleanUpHappens() async throws {
        let mock = MockTabPreviewsSource(totalStoredPreviews: 5)
        let tabsModel = TabsModel(desktop: false)
        let fireModel = TabsModel(desktop: false, mode: .fire)
        tabsModel.insert(tab: Tab(), placement: .atEnd, selectNewTab: false)
        fireModel.insert(tab: Tab(fireTab: true), placement: .atEnd, selectNewTab: false)
        let manager = try makeManager(tabsModel, fireModel: fireModel, previewsSource: mock)
        let previewsCleanedUp = expectation(description: "Excess tab previews cleaned up")
        mock.onRemovePreviewsWithIdNotIn = { previewsCleanedUp.fulfill() }

        NotificationCenter.default.post(name: UIApplication.didBecomeActiveNotification, object: nil)
        // Only this post may find excess previews: the host app's own first activation can land while we await.
        mock.totalStoredPreviewsReturnValue = nil
        await fulfillment(of: [previewsCleanedUp], timeout: 5.0)
        XCTAssertEqual(1, mock.removePreviewsWithIdNotInCalls.count)
        mock.onRemovePreviewsWithIdNotIn = nil

        // This is just to keep a reference to the manager to supress the unused warning and keep it from being deinit
        _ = manager.removeAll()
    }

    // MARK: - Tab History Cleanup Tests
    
    func testWhenTabRemoved_ThenTabHistoryIsCleared() async throws {
        let tabsModel = TabsModel(desktop: false)
        let tabToRemove = Tab(link: Link(title: "example", url: URL(string: "https://example.com")!))
        tabsModel.insert(tab: tabToRemove, placement: .atEnd, selectNewTab: true)
        let tabID = tabToRemove.uid
        
        let mockHistoryManager = MockHistoryManager()
        mockHistoryManager.removeTabHistoryExpectation = expectation(description: "removeTabHistory called")
        let manager = try makeManager(tabsModel, historyManager: mockHistoryManager)
        
        manager.remove(tab: tabToRemove)
        
        await fulfillment(of: [mockHistoryManager.removeTabHistoryExpectation!], timeout: 5.0)
        
        XCTAssertEqual(mockHistoryManager.removeTabHistoryCalls.count, 1)
        XCTAssertEqual(mockHistoryManager.removeTabHistoryCalls.first, [tabID])
    }
    
    func testWhenAllTabsRemoved_ThenTabHistoryIsCleared() async throws {
        let tabsModel = TabsModel(desktop: false)
        let initialTab = try XCTUnwrap(tabsModel.tabs.first)
        let tab1 = Tab(link: Link(title: "example1", url: URL(string: "https://example1.com")!))
        tabsModel.insert(tab: tab1, placement: .atEnd, selectNewTab: true)
        let tabIDs = [initialTab.uid, tab1.uid]
        
        let mockHistoryManager = MockHistoryManager()
        mockHistoryManager.removeTabHistoryExpectation = expectation(description: "removeTabHistory called")
        let manager = try makeManager(tabsModel, historyManager: mockHistoryManager)
        
        _ = manager.removeAll()
        
        await fulfillment(of: [mockHistoryManager.removeTabHistoryExpectation!], timeout: 5.0)
        
        XCTAssertEqual(mockHistoryManager.removeTabHistoryCalls.count, 1)
        XCTAssertEqual(Set(mockHistoryManager.removeTabHistoryCalls.first ?? []), Set(tabIDs))
    }

    func testWhenTabRemoved_ThenTabsFaviconCacheMarkedForCleanup() throws {
        let tabsModel = TabsModel(desktop: false)
        let tabToRemove = Tab(link: Link(title: "example", url: URL(string: "https://example.com")!))
        tabsModel.insert(tab: tabToRemove, placement: .atEnd, selectNewTab: true)

        let manager = try makeManager(tabsModel)

        manager.tabsCacheNeedsCleanup = false

        manager.remove(tab: tabToRemove)

        XCTAssertTrue(manager.tabsCacheNeedsCleanup,
                      "Removing a tab should flag the tabs favicon cache for cleanup so orphaned favicons are swept on next launch")
    }

    func testWhenViewModelRequested_ThenReturnsViewModelForTab() throws {
        let tabsModel = TabsModel(desktop: false)
        let tab = try XCTUnwrap(tabsModel.get(tabAt: 0))
        
        let mockHistoryManager = MockHistoryManager()
        let manager = try makeManager(tabsModel, historyManager: mockHistoryManager)
        
        let viewModel = manager.viewModel(for: tab)

        XCTAssertEqual(viewModel.tab.uid, tab.uid)
    }

    func testWhenPageReplacedWithNewTabPageThenTabShowsNewTabPageAndReturnsPage() throws {
        let url = URL(string: "https://example.com/page")!
        let tab = Tab(link: Link(title: "Page", url: url))
        let manager = try makeManager(TabsModel(tabs: [tab], desktop: false))
        _ = try XCTUnwrap(manager.current(createIfNeeded: true))

        let page = manager.replacePageWithNewTabPage(in: tab)

        XCTAssertNil(tab.link)
        XCTAssertNil(manager.controller(for: tab))
        XCTAssertEqual(page?.link.url, url)
    }

    func testWhenTabShowsNewTabPageThenReplacingItReturnsNoPage() throws {
        let tabsModel = TabsModel(desktop: false)
        let tab = try XCTUnwrap(tabsModel.get(tabAt: 0))
        let manager = try makeManager(tabsModel)
        _ = try XCTUnwrap(manager.current(createIfNeeded: true))

        XCTAssertNil(manager.replacePageWithNewTabPage(in: tab))
    }

    func testWhenNewTabPageControllerExistsThenRestoringPageReplacesIt() throws {
        let url = URL(string: "https://example.com/page")!
        let tab = Tab(link: Link(title: "Page", url: url))
        let manager = try makeManager(TabsModel(tabs: [tab], desktop: false))
        _ = try XCTUnwrap(manager.current(createIfNeeded: true))
        let page = try XCTUnwrap(manager.replacePageWithNewTabPage(in: tab))
        let newTabPageController = try XCTUnwrap(manager.current(createIfNeeded: true))

        let controller = manager.restorePage(page, in: tab)

        XCTAssertEqual(tab.link?.url, url)
        XCTAssertFalse(controller === newTabPageController)
        XCTAssertTrue(manager.controller(for: tab) === controller)
    }

    func testWhenPageRestoredThenItKeepsItsOpenerAndReopenableTab() throws {
        let openerTab = Tab(link: Link(title: "Opener", url: URL(string: "https://example.com/opener")!))
        let openedTab = Tab(link: Link(title: "Opened", url: URL(string: "https://example.com/opened")!))
        let manager = try makeManager(TabsModel(tabs: [openerTab, openedTab], desktop: false))
        let openerController = try XCTUnwrap(manager.current(createIfNeeded: true))
        let openedController = try XCTUnwrap(manager.select(openedTab))
        let reopenableURL = URL(string: "https://example.com/closed")!
        openedController.openingTab = openerController
        openedController.reopenableClosedTabURL = reopenableURL
        let page = try XCTUnwrap(manager.replacePageWithNewTabPage(in: openedTab))

        let controller = manager.restorePage(page, in: openedTab)

        XCTAssertTrue(controller.openingTab === openerController)
        XCTAssertEqual(controller.reopenableClosedTabURL, reopenableURL)
    }

    func testWhenNewTabPageWasOpenedWithHomeThenItIsNotReusedAsAnEmptyTab() throws {
        let homeTab = Tab(link: Link(title: "Page", url: URL(string: "https://example.com/page")!))
        let emptyTab = Tab()
        let manager = try makeManager(TabsModel(tabs: [homeTab, emptyTab], desktop: false))
        _ = try XCTUnwrap(manager.current(createIfNeeded: true))
        let page = try XCTUnwrap(manager.replacePageWithNewTabPage(in: homeTab))
        homeTab.homeButtonHistory.navigate(leaving: .page(page))

        XCTAssertTrue(manager.firstHomeTab() === emptyTab)
    }

    func testWhenFireModeResolvedAtLaunchThenMidSessionFlagChangeDoesNotAffectBrowsingMode() throws {
        let tabsModel = TabsModel(desktop: false)
        let flagger = MockFeatureFlagger()
        flagger.enabledFeatureFlags = [.fireMode]
        let manager = try makeManager(tabsModel, featureFlagger: flagger)

        manager.setBrowsingMode(.fire, source: .tabSelection)
        XCTAssertEqual(manager.currentBrowsingMode, .fire)

        // Simulate the feature flag source changing mid-session;
        // the resolved value in UserDefaults should remain unchanged.
        flagger.enabledFeatureFlags = []

        XCTAssertEqual(manager.currentBrowsingMode, .fire,
                       "Browsing mode should remain .fire because the capability was resolved at launch")
    }

    // MARK: - Fire Mode Zero Tabs

    func testWhenFireModeRemoveAllThenTabsIsEmpty() throws {
        let fireModel = TabsModel(tabs: [
            Tab(link: Link(title: "url1", url: URL(string: "https://url1.com")!), fireTab: true),
            Tab(link: Link(title: "url2", url: URL(string: "https://url2.com")!), fireTab: true)
        ], desktop: false, mode: .fire)
        let normalModel = TabsModel(desktop: false)
        let flagger = MockFeatureFlagger()
        flagger.enabledFeatureFlags = [.fireMode]
        let manager = try makeManager(normalModel, fireModel: fireModel, featureFlagger: flagger)
        manager.setBrowsingMode(.fire, source: .tabSelection)

        XCTAssertEqual(manager.currentTabsModel.count, 2)

        _ = manager.removeAll()

        XCTAssertEqual(manager.currentTabsModel.count, 0)
        XCTAssertNil(manager.currentTabsModel.currentTab)
    }

    func testWhenFireModeCurrentWithCreateIfNeededFalseAndNoTabsThenReturnsNil() throws {
        let fireModel = TabsModel(desktop: false, mode: .fire)
        let normalModel = TabsModel(desktop: false)
        let flagger = MockFeatureFlagger()
        flagger.enabledFeatureFlags = [.fireMode]
        let manager = try makeManager(normalModel, fireModel: fireModel, featureFlagger: flagger)
        manager.setBrowsingMode(.fire, source: .tabSelection)

        XCTAssertEqual(manager.currentTabsModel.count, 0)
        XCTAssertNil(manager.current(createIfNeeded: false))
    }

    func testWhenFireModeRemoveOnlyTabThenTabsIsEmpty() throws {
        let tab = Tab(link: Link(title: "url1", url: URL(string: "https://url1.com")!), fireTab: true)
        let fireModel = TabsModel(tabs: [tab], desktop: false, mode: .fire)
        let normalModel = TabsModel(desktop: false)
        let flagger = MockFeatureFlagger()
        flagger.enabledFeatureFlags = [.fireMode]
        let manager = try makeManager(normalModel, fireModel: fireModel, featureFlagger: flagger)
        manager.setBrowsingMode(.fire, source: .tabSelection)

        XCTAssertEqual(manager.currentTabsModel.count, 1)

        manager.remove(tab: tab)

        XCTAssertEqual(manager.currentTabsModel.count, 0)
        XCTAssertNil(manager.currentTabsModel.currentTab)
    }

    func testWhenFireModeReplaceOnlyTabThenNewTabIsInserted() throws {
        let oldTab = Tab(link: Link(title: "old", url: URL(string: "https://old.com")!), fireTab: true)
        let fireModel = TabsModel(tabs: [oldTab], desktop: false, mode: .fire)
        let normalModel = TabsModel(desktop: false)
        let flagger = MockFeatureFlagger()
        flagger.enabledFeatureFlags = [.fireMode]
        let manager = try makeManager(normalModel, fireModel: fireModel, featureFlagger: flagger)
        manager.setBrowsingMode(.fire, source: .tabSelection)

        let newTab = Tab(fireTab: true)
        manager.replace(tab: oldTab, withNewTab: newTab)

        XCTAssertEqual(manager.currentTabsModel.count, 1)
        XCTAssertTrue(manager.currentTabsModel.tabs[0] === newTab)
    }

    func testWhenRemovingFireTabWhileCurrentModeIsNormalThenFireTabIsRemovedFromFireModel() throws {
        // Guards the escape-hatch burn-immediate crash: `remove(tab:)` must target
        // the tab's own `tab.mode` model, not `currentTabsModel`, or
        // `TabsModel.validateTabMode` asserts when burning a fire tab from normal mode.
        let fireTab = Tab(link: Link(title: "fire-target", url: URL(string: "https://fire-target.com")!), fireTab: true)
        let normalTab = Tab(link: Link(title: "normal-current", url: URL(string: "https://normal-current.com")!))
        let fireModel = TabsModel(tabs: [fireTab], desktop: false, mode: .fire)
        let normalModel = TabsModel(tabs: [normalTab], desktop: false)
        let flagger = MockFeatureFlagger()
        flagger.enabledFeatureFlags = [.fireMode]
        let manager = try makeManager(normalModel, fireModel: fireModel, featureFlagger: flagger)
        manager.setBrowsingMode(.normal, source: .tabSelection)

        XCTAssertEqual(manager.tabsModel(for: .fire).count, 1)
        XCTAssertEqual(manager.tabsModel(for: .normal).count, 1)
        XCTAssertEqual(manager.currentBrowsingMode, .normal)

        manager.remove(tab: fireTab)

        XCTAssertEqual(manager.tabsModel(for: .fire).count, 0, "Fire tab should be removed from the fire model")
        XCTAssertEqual(manager.tabsModel(for: .normal).count, 1, "Normal model should be untouched")
        XCTAssertTrue(manager.tabsModel(for: .normal).tabs.first === normalTab, "Normal model should still contain the original tab instance")
    }

    // MARK: - removeAll(browsingMode:) Isolation

    func testWhenRemoveAllWithFireMode() throws {
        let normalTab = Tab(link: Link(title: "normal", url: URL(string: "https://normal.com")!))
        let fireTab = Tab(link: Link(title: "fire", url: URL(string: "https://fire.com")!), fireTab: true)
        let normalModel = TabsModel(tabs: [normalTab], desktop: false)
        let fireModel = TabsModel(tabs: [fireTab], desktop: false, mode: .fire)
        let mockPreviews = MockTabPreviewsSource()

        let manager = try makeManager(normalModel, fireModel: fireModel, previewsSource: mockPreviews)

        _ = manager.removeAll(browsingMode: .fire)

        // Previews preserved
        XCTAssertEqual(mockPreviews.removePreviewsWithIdNotInCalls.count, 1)
        let preservedIDs = mockPreviews.removePreviewsWithIdNotInCalls.first
        XCTAssertEqual(preservedIDs, Set([normalTab.uid]))
        
        // Normal tabs untouched
        XCTAssertEqual(fireModel.count, 0)
        XCTAssertEqual(normalModel.count, 1)
        XCTAssertEqual(normalModel.tabs.first?.link?.url.absoluteString, "https://normal.com")
    }

    func testWhenRemoveAllWithNilPreserveNothing() throws {
        let normalTab = Tab(link: Link(title: "normal", url: URL(string: "https://normal.com")!))
        let fireTab = Tab(link: Link(title: "fire", url: URL(string: "https://fire.com")!), fireTab: true)
        let normalModel = TabsModel(tabs: [normalTab], desktop: false)
        let fireModel = TabsModel(tabs: [fireTab], desktop: false, mode: .fire)
        let mockPreviews = MockTabPreviewsSource()

        let manager = try makeManager(normalModel, fireModel: fireModel, previewsSource: mockPreviews)

        _ = manager.removeAll(browsingMode: nil)

        // Previews removed
        XCTAssertEqual(mockPreviews.removePreviewsWithIdNotInCalls.count, 1)
        let preservedIDs = mockPreviews.removePreviewsWithIdNotInCalls.first
        XCTAssertTrue(preservedIDs?.isEmpty ?? false)
        
        // All tabs removed
        XCTAssertEqual(fireModel.count, 0)
        XCTAssertEqual(normalModel.count, 1)
        XCTAssertNil(normalModel.tabs.first?.link?.url.absoluteString)
    }

    // MARK: - Save debouncing

    func testSave_coalescesBurst_writesOnce() throws {
        let countingStore = CountingThrowingKeyValueStore()
        let tabsModel = TabsModel(desktop: false)
        tabsModel.insert(tab: Tab(link: Link(title: "a", url: URL(string: "https://a.com")!)),
                         placement: .atEnd, selectNewTab: false)
        let manager = try makeManager(tabsModel, normalStore: countingStore)

        for _ in 0..<10 {
            manager.save()
        }

        // Wait for the debounce window (300 ms) + persist queue.
        let debounceWindow = expectation(description: "debounce settle")
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { debounceWindow.fulfill() }
        wait(for: [debounceWindow], timeout: 2.0)

        XCTAssertEqual(countingStore.setCount, 1, "10 rapid save() calls should coalesce into 1 disk write")
    }

    func testSave_firesWithinMaxWaitUnderSustainedActivity() throws {
        let countingStore = CountingThrowingKeyValueStore()
        let tabsModel = TabsModel(desktop: false)
        tabsModel.insert(tab: Tab(link: Link(title: "a", url: URL(string: "https://a.com")!)),
                         placement: .atEnd, selectNewTab: false)
        let manager = try makeManager(tabsModel, normalStore: countingStore)

        // Drive save() faster than the debounce window for ~1.5 s.
        let start = Date()
        let firingDone = expectation(description: "sustained activity loop")
        func keepCalling() {
            manager.save()
            if Date().timeIntervalSince(start) < 1.5 {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.1, execute: keepCalling)
            } else {
                firingDone.fulfill()
            }
        }
        keepCalling()
        wait(for: [firingDone], timeout: 3.0)

        // Allow the persist queue to drain.
        let drain = expectation(description: "queue drain")
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { drain.fulfill() }
        wait(for: [drain], timeout: 2.0)

        XCTAssertGreaterThanOrEqual(countingStore.setCount, 1,
                                    "max-wait should force at least one write within ~1 s of sustained saves")
    }

    func testFlushPendingSave_writesImmediately() throws {
        let countingStore = CountingThrowingKeyValueStore()
        let tabsModel = TabsModel(desktop: false)
        tabsModel.insert(tab: Tab(link: Link(title: "a", url: URL(string: "https://a.com")!)),
                         placement: .atEnd, selectNewTab: false)
        let manager = try makeManager(tabsModel, normalStore: countingStore)

        manager.save()
        // No wait. flushPendingSave should drain synchronously.
        _ = manager.flushPendingSave()

        XCTAssertGreaterThanOrEqual(countingStore.setCount, 1,
                                    "flushPendingSave should write synchronously without waiting for debounce")
    }

    func testWhenMemoryWarningIsReceivedInBackgroundThenNonCurrentControllersAreEvicted() throws {
        let tabs = (0..<3).map {
            Tab(link: Link(title: "tab-\($0)", url: URL(string: "https://example.com/\($0)")!))
        }
        let model = TabsModel(tabs: tabs, desktop: false)
        let featureFlagger = MockFeatureFlagger(enabledFeatureFlags: [.tabEvictionOnMemoryWarning])
        let cacheDelegate = MockTabControllerCacheDelegate()
        let manager = try makeManager(model,
                                      featureFlagger: featureFlagger,
                                      applicationState: { .background })
        manager.cacheDelegate = cacheDelegate

        _ = manager.current(createIfNeeded: true)
        _ = manager.select(tabs[1])
        _ = manager.select(tabs[2])
        _ = manager.select(tabs[0])

        NotificationCenter.default.post(name: UIApplication.didReceiveMemoryWarningNotification, object: nil)

        XCTAssertNotNil(manager.controller(for: tabs[0]))
        XCTAssertNil(manager.controller(for: tabs[1]))
        XCTAssertNil(manager.controller(for: tabs[2]))
        XCTAssertEqual(cacheDelegate.evictionReasons, [.memoryWarning, .memoryWarning])
        XCTAssertEqual(model.tabs.count, 3)
        XCTAssertTrue(model.currentTab === tabs[0])
    }

    func testWhenMemoryWarningIsReceivedInBackgroundThenReservedControllerIsPreservedUntilRelease() throws {
        let tabs = (0..<3).map {
            Tab(link: Link(title: "tab-\($0)", url: URL(string: "https://example.com/\($0)")!))
        }
        let model = TabsModel(tabs: tabs, desktop: false)
        let featureFlagger = MockFeatureFlagger(enabledFeatureFlags: [.tabEvictionOnMemoryWarning])
        let manager = try makeManager(model,
                                      featureFlagger: featureFlagger,
                                      applicationState: { .background })
        let currentController = try XCTUnwrap(manager.current(createIfNeeded: true))
        let source = try XCTUnwrap(currentController.tabAttachmentSource)
        let reservation = try XCTUnwrap(source.acquirePage(tabs[1]))
        defer { reservation.release() }
        let reservedController = try XCTUnwrap(manager.controller(for: tabs[1]))
        _ = try XCTUnwrap(manager.controller(for: tabs[2], createIfNeeded: true))

        NotificationCenter.default.post(name: UIApplication.didReceiveMemoryWarningNotification, object: nil)

        XCTAssertTrue(manager.controller(for: tabs[0]) === currentController)
        XCTAssertTrue(manager.controller(for: tabs[1]) === reservedController)
        XCTAssertNil(manager.controller(for: tabs[2]))
        XCTAssertEqual(model.tabs.count, 3)

        reservation.release()
        NotificationCenter.default.post(name: UIApplication.didReceiveMemoryWarningNotification, object: nil)

        XCTAssertNil(manager.controller(for: tabs[1]))
        XCTAssertTrue(manager.controller(for: tabs[0]) === currentController)
        XCTAssertEqual(model.tabs.count, 3)
    }

    func testWhenMemoryWarningIsReceivedInBackgroundThenTabHoldingUnconsumedInitialAIChatPromptIsPreservedUntilConsumed() throws {
        let currentTab = Tab(link: Link(title: "current", url: URL(string: "https://example.com/current")!))
        let model = TabsModel(tabs: [currentTab], desktop: false)
        let featureFlagger = MockFeatureFlagger(enabledFeatureFlags: [.tabEvictionOnMemoryWarning])
        let manager = try makeManager(model,
                                      featureFlagger: featureFlagger,
                                      applicationState: { .background })
        _ = manager.current(createIfNeeded: true)
        let delivery = AIChatInitialPromptDelivery(prompt: .queryPrompt("prompt", autoSubmit: true)) {}
        let recipient = manager.add(url: URL(string: "https://example.com/chat")!, inBackground: true, inheritedAttribution: nil) {
            $0.setInitialAIChatTabAttachmentPrompt(delivery)
        }

        NotificationCenter.default.post(name: UIApplication.didReceiveMemoryWarningNotification, object: nil)

        XCTAssertTrue(manager.controller(for: recipient.tabModel) === recipient)

        _ = delivery.consume()
        NotificationCenter.default.post(name: UIApplication.didReceiveMemoryWarningNotification, object: nil)

        XCTAssertNil(manager.controller(for: recipient.tabModel))
    }

    func testWhenMemoryWarningEvictionFlagIsDisabledThenControllersRemainCached() throws {
        let tabs = (0..<2).map {
            Tab(link: Link(title: "tab-\($0)", url: URL(string: "https://example.com/\($0)")!))
        }
        let model = TabsModel(tabs: tabs, desktop: false)
        let manager = try makeManager(model, applicationState: { .background })

        _ = manager.current(createIfNeeded: true)
        _ = manager.select(tabs[1])
        NotificationCenter.default.post(name: UIApplication.didReceiveMemoryWarningNotification, object: nil)

        XCTAssertNotNil(manager.controller(for: tabs[0]))
        XCTAssertNotNil(manager.controller(for: tabs[1]))
    }

    func testWhenMemoryWarningIsReceivedInForegroundThenControllersRemainCached() throws {
        let tabs = (0..<2).map {
            Tab(link: Link(title: "tab-\($0)", url: URL(string: "https://example.com/\($0)")!))
        }
        let model = TabsModel(tabs: tabs, desktop: false)
        let featureFlagger = MockFeatureFlagger(enabledFeatureFlags: [.tabEvictionOnMemoryWarning])
        let manager = try makeManager(model,
                                      featureFlagger: featureFlagger,
                                      applicationState: { .active })

        _ = manager.current(createIfNeeded: true)
        _ = manager.select(tabs[1])
        NotificationCenter.default.post(name: UIApplication.didReceiveMemoryWarningNotification, object: nil)

        XCTAssertNotNil(manager.controller(for: tabs[0]))
        XCTAssertNotNil(manager.controller(for: tabs[1]))
    }

    func testWhenLRUCapacityIsExceededThenLeastRecentlyViewedControllerIsEvicted() throws {
        let tabs = (0..<3).map {
            Tab(link: Link(title: "tab-\($0)", url: URL(string: "https://example.com/\($0)")!))
        }
        let model = TabsModel(tabs: tabs, desktop: false)
        let featureFlagger = MockFeatureFlagger(enabledFeatureFlags: [.tabLRUEviction])
        let privacyConfigurationManager = makePrivacyConfigurationManager(settings: "{\"maxCapacityPhone\": 2}")
        let cacheDelegate = MockTabControllerCacheDelegate()
        let manager = try makeManager(model,
                                      featureFlagger: featureFlagger,
                                      privacyConfigurationManager: privacyConfigurationManager,
                                      isPad: false)
        manager.cacheDelegate = cacheDelegate

        _ = manager.current(createIfNeeded: true)
        _ = manager.select(tabs[1])
        _ = manager.select(tabs[0])
        _ = manager.select(tabs[2])

        XCTAssertNotNil(manager.controller(for: tabs[0]))
        XCTAssertNil(manager.controller(for: tabs[1]))
        XCTAssertNotNil(manager.controller(for: tabs[2]))
        XCTAssertEqual(cacheDelegate.evictionReasons, [.lruCapacity])
        XCTAssertEqual(model.tabs.count, 3)
        XCTAssertTrue(model.currentTab === tabs[2])
    }

    func testWhenIPadLRUCapacityIsExceededThenConfiguredPadCapacityIsUsed() throws {
        let tabs = (0..<3).map {
            Tab(link: Link(title: "tab-\($0)", url: URL(string: "https://example.com/\($0)")!))
        }
        let model = TabsModel(tabs: tabs, desktop: true)
        let featureFlagger = MockFeatureFlagger(enabledFeatureFlags: [.tabLRUEviction])
        let privacyConfigurationManager = makePrivacyConfigurationManager(settings: "{\"maxCapacityPhone\": 3, \"maxCapacityPad\": 2}")
        let manager = try makeManager(model,
                                      featureFlagger: featureFlagger,
                                      privacyConfigurationManager: privacyConfigurationManager,
                                      isPad: true)

        _ = manager.current(createIfNeeded: true)
        _ = manager.select(tabs[1])
        _ = manager.select(tabs[2])

        XCTAssertNil(manager.controller(for: tabs[0]))
        XCTAssertNotNil(manager.controller(for: tabs[1]))
        XCTAssertNotNil(manager.controller(for: tabs[2]))
    }

    func testWhenNewTabPagesExceedLRUCapacityThenLoadedTabsArePreserved() throws {
        let loadedTabs = (0..<2).map {
            Tab(link: Link(title: "tab-\($0)", url: URL(string: "https://example.com/\($0)")!))
        }
        let newTabPages = [Tab(), Tab()]
        let model = TabsModel(tabs: loadedTabs + newTabPages, desktop: false)
        let featureFlagger = MockFeatureFlagger(enabledFeatureFlags: [.tabLRUEviction])
        let privacyConfigurationManager = makePrivacyConfigurationManager(settings: "{\"maxCapacityPhone\": 2}")
        let cacheDelegate = MockTabControllerCacheDelegate()
        let manager = try makeManager(model,
                                      featureFlagger: featureFlagger,
                                      privacyConfigurationManager: privacyConfigurationManager,
                                      isPad: false)
        manager.cacheDelegate = cacheDelegate

        _ = manager.current(createIfNeeded: true)
        _ = manager.select(loadedTabs[1])
        _ = manager.select(newTabPages[0])
        _ = manager.select(newTabPages[1])

        XCTAssertNotNil(manager.controller(for: loadedTabs[0]))
        XCTAssertNotNil(manager.controller(for: loadedTabs[1]))
        XCTAssertNil(manager.controller(for: newTabPages[0]))
        XCTAssertNotNil(manager.controller(for: newTabPages[1]))

        _ = manager.select(loadedTabs[0])

        XCTAssertNotNil(manager.controller(for: loadedTabs[0]))
        XCTAssertNotNil(manager.controller(for: loadedTabs[1]))
        XCTAssertNil(manager.controller(for: newTabPages[1]))
        XCTAssertEqual(cacheDelegate.evictionReasons, [.lruCapacity, .lruCapacity])
    }

    func testWhenCurrentControllerIsMissingThenLRUCapacityIsNotIncreased() throws {
        let model = TabsModel(desktop: false)
        let featureFlagger = MockFeatureFlagger(enabledFeatureFlags: [.tabLRUEviction])
        let privacyConfigurationManager = makePrivacyConfigurationManager(settings: "{\"maxCapacityPhone\": 2}")
        let manager = try makeManager(model,
                                      featureFlagger: featureFlagger,
                                      privacyConfigurationManager: privacyConfigurationManager,
                                      isPad: false)

        let controllers = (0..<3).map {
            manager.add(url: URL(string: "https://example.com/\($0)")!, inBackground: true, inheritedAttribution: nil)
        }

        XCTAssertNil(manager.controller(for: controllers[0].tabModel))
        XCTAssertNotNil(manager.controller(for: controllers[1].tabModel))
        XCTAssertNotNil(manager.controller(for: controllers[2].tabModel))
    }

    func testWhenBackgroundTabHoldsUnconsumedInitialAIChatPromptThenLRUCapacityDoesNotEvictIt() throws {
        let manager = try makeManagerWithLoadedCurrentTab()
        let firstDelivery = AIChatInitialPromptDelivery(prompt: .queryPrompt("first", autoSubmit: true)) {}
        let secondDelivery = AIChatInitialPromptDelivery(prompt: .queryPrompt("second", autoSubmit: true)) {}
        let firstRecipient = manager.add(url: URL(string: "https://example.com/chat-1")!, inBackground: true, inheritedAttribution: nil) {
            $0.setInitialAIChatTabAttachmentPrompt(firstDelivery)
        }

        // Exceeds capacity on insertion with every other candidate protected, so only the recipient itself could go.
        let secondRecipient = manager.add(url: URL(string: "https://example.com/chat-2")!, inBackground: true, inheritedAttribution: nil) {
            $0.setInitialAIChatTabAttachmentPrompt(secondDelivery)
        }
        let laterTab = manager.add(url: URL(string: "https://example.com/later")!, inBackground: true, inheritedAttribution: nil)

        XCTAssertTrue(manager.controller(for: firstRecipient.tabModel) === firstRecipient)
        XCTAssertTrue(manager.controller(for: secondRecipient.tabModel) === secondRecipient)
        XCTAssertNil(manager.controller(for: laterTab.tabModel))
    }

    func testWhenPageOpenedTabWaitsInTheBackgroundThenLRUCapacityDoesNotEvictIt() throws {
        let manager = try makeManagerWithLoadedCurrentTab()
        let popup = manager.addURLRequest(nil, with: WKWebViewConfiguration(), inheritedAttribution: nil, inBackground: true)

        let laterTab = manager.add(url: URL(string: "https://example.com/later")!, inBackground: true, inheritedAttribution: nil)

        XCTAssertTrue(manager.controller(for: popup.tabModel) === popup)
        XCTAssertNil(manager.controller(for: laterTab.tabModel))
    }

    func testWhenPageOpenedTabHasBeenSelectedThenLRUCapacityCanEvictIt() throws {
        let manager = try makeManagerWithLoadedCurrentTab()
        let currentTab = try XCTUnwrap(manager.current()?.tabModel)
        let popup = manager.addURLRequest(nil, with: WKWebViewConfiguration(), inheritedAttribution: nil, inBackground: true)
        _ = manager.select(popup.tabModel)
        _ = manager.select(currentTab)

        _ = manager.add(url: URL(string: "https://example.com/later")!, inBackground: true, inheritedAttribution: nil)

        XCTAssertNil(manager.controller(for: popup.tabModel))
    }

    func testWhenInitialAIChatPromptIsConsumedThenLRUCapacityEvictsItsTab() throws {
        let manager = try makeManagerWithLoadedCurrentTab()
        let delivery = AIChatInitialPromptDelivery(prompt: .queryPrompt("prompt", autoSubmit: true)) {}
        let recipient = manager.add(url: URL(string: "https://example.com/chat")!, inBackground: true, inheritedAttribution: nil) {
            $0.setInitialAIChatTabAttachmentPrompt(delivery)
        }

        _ = delivery.consume()
        _ = manager.add(url: URL(string: "https://example.com/later")!, inBackground: true, inheritedAttribution: nil)

        XCTAssertNil(manager.controller(for: recipient.tabModel))
    }

    func testWhenInitialAIChatPromptProtectionExpiresThenLRUCapacityEvictsItsTab() throws {
        let manager = try makeManagerWithLoadedCurrentTab()
        var now = Date()
        let delivery = AIChatInitialPromptDelivery(prompt: .queryPrompt("prompt", autoSubmit: true),
                                                   evictionProtectionDuration: 30,
                                                   now: { now }) {}
        let recipient = manager.add(url: URL(string: "https://example.com/chat")!, inBackground: true, inheritedAttribution: nil) {
            $0.setInitialAIChatTabAttachmentPrompt(delivery)
        }

        now = now.addingTimeInterval(30)
        _ = manager.add(url: URL(string: "https://example.com/later")!, inBackground: true, inheritedAttribution: nil)

        XCTAssertNil(manager.controller(for: recipient.tabModel))
    }

    func testPreparationProtectsBackgroundSourceFromCapacityAndMemoryWarningUntilCancelled() async throws {
        let currentTab = Tab(link: Link(title: "current", url: URL(string: "https://example.com/current")!))
        let manager = try makeManager(TabsModel(tabs: [currentTab], desktop: false),
                                      featureFlagger: MockFeatureFlagger(enabledFeatureFlags: [.tabLRUEviction, .tabEvictionOnMemoryWarning]),
                                      privacyConfigurationManager: makePrivacyConfigurationManager(settings: "{\"maxCapacityPhone\": 2}"),
                                      applicationState: { .background })
        _ = manager.current(createIfNeeded: true)
        let source = manager.add(url: nil, inBackground: true, inheritedAttribution: nil)
        let started = expectation(description: "Source preparation started")
        var contextsContinuation: CheckedContinuation<[AIChatPageContextData], Never>?
        var completions = 0
        source.prepareInitialAIChatPrompt(.queryPrompt("initial", autoSubmit: true), request: .init(contexts: {
            await withCheckedContinuation {
                contextsContinuation = $0
                started.fulfill()
            }
        }, didConsume: { XCTFail("Cancelled source must not consume contexts") })) {
            XCTAssertNil($0)
            completions += 1
        }
        await fulfillment(of: [started], timeout: 1)

        let later = manager.add(url: nil, inBackground: true, inheritedAttribution: nil)
        XCTAssertNil(manager.controller(for: later.tabModel))
        NotificationCenter.default.post(name: UIApplication.didReceiveMemoryWarningNotification, object: nil)
        XCTAssertTrue(manager.controller(for: source.tabModel) === source)

        source.cancelPendingAIChatTabAttachmentPrompt()
        XCTAssertEqual(completions, 1)
        contextsContinuation?.resume(returning: [])
        contextsContinuation = nil
        NotificationCenter.default.post(name: UIApplication.didReceiveMemoryWarningNotification, object: nil)
        XCTAssertNil(manager.controller(for: source.tabModel))
    }

    func testControllerForwardsExpectedAndUnexpectedNavigationStartsToSession() throws {
        let manager = try makeManager(TabsModel(desktop: false),
                                      featureFlagger: MockFeatureFlagger(enabledFeatureFlags: [.aiChatContextualAttachMoreTabs]))
        let controller = try XCTUnwrap(manager.current(createIfNeeded: true))
        guard controller.devicePlatform.isIphone else { throw XCTSkip("Tab attachments require iPhone") }
        let webView = try XCTUnwrap(controller.webView)
        let navigationSource = WKWebView()
        let delivery = AIChatInitialPromptDelivery(prompt: .queryPrompt("initial", autoSubmit: true)) {}
        controller.setInitialAIChatTabAttachmentPrompt(delivery)

        controller.webView(webView, didStartProvisionalNavigation: try makeNavigation(using: navigationSource))
        XCTAssertTrue(controller.isProtectedFromCacheEviction)
        controller.webView(webView, didStartProvisionalNavigation: try makeNavigation(using: navigationSource))

        XCTAssertFalse(controller.isProtectedFromCacheEviction)
        XCTAssertNil(delivery.consume())
        guard case .sharedHandler = controller.initialAIChatPromptSession.consumeInitialPrompt() else {
            return XCTFail("Unexpected navigation must reset prompt routing")
        }
    }

    func testControllerFiltersForeignViewsAndStaleFailuresForBothFailureCallbacks() throws {
        let manager = try makeManager(TabsModel(desktop: false),
                                      featureFlagger: MockFeatureFlagger(enabledFeatureFlags: [.aiChatContextualAttachMoreTabs]))
        let controller = try XCTUnwrap(manager.current(createIfNeeded: true))
        guard controller.devicePlatform.isIphone else { throw XCTSkip("Tab attachments require iPhone") }
        let webView = try XCTUnwrap(controller.webView)
        let foreignView = WKWebView()
        let error = NSError(domain: NSURLErrorDomain, code: NSURLErrorCancelled)
        for isProvisional in [true, false] {
            let delivery = AIChatInitialPromptDelivery(prompt: .queryPrompt("initial", autoSubmit: true)) {}
            controller.setInitialAIChatTabAttachmentPrompt(delivery)
            let current = try makeNavigation(using: foreignView)
            let stale = try makeNavigation(using: foreignView)
            controller.webView(foreignView, didStartProvisionalNavigation: stale)
            controller.webView(webView, didStartProvisionalNavigation: current)
            XCTAssertTrue(controller.isProtectedFromCacheEviction)
            if isProvisional {
                controller.webView(foreignView, didFailProvisionalNavigation: current, withError: error)
                controller.webView(webView, didFailProvisionalNavigation: stale, withError: error)
                controller.webView(webView, didFailProvisionalNavigation: nil, withError: error)
            } else {
                controller.webView(foreignView, didFail: current, withError: error)
                controller.webView(webView, didFail: stale, withError: error)
                controller.webView(webView, didFail: nil, withError: error)
            }
            XCTAssertTrue(controller.isProtectedFromCacheEviction)
            if isProvisional {
                controller.webView(webView, didFailProvisionalNavigation: current, withError: error)
            } else {
                controller.webView(webView, didFail: current, withError: error)
            }
            XCTAssertTrue(controller.isProtectedFromCacheEviction)
            controller.cancelPendingAIChatTabAttachmentPrompt()
            XCTAssertNil(delivery.consume())
        }
    }

    func testControllerForwardsRefreshAndReloadRetryIntentAfterFailure() async throws {
        let retryCases = [(refresh: true, hasURL: true), (refresh: true, hasURL: false),
                          (refresh: false, hasURL: true), (refresh: false, hasURL: false)]
        for retryCase in retryCases {
            let webViewReleased = expectation(description: "Retry web view released")
            try autoreleasepool {
                let controller = TabViewController.fake(
                    customWebView: { InitialPromptRetryWebView(frame: .zero, configuration: $0) },
                    featureFlagger: MockFeatureFlagger(enabledFeatureFlags: [.aiChatContextualAttachMoreTabs]),
                    specialErrorPageNavigationHandler: SpecialErrorPageNavigationHandler(
                        maliciousSiteProtectionNavigationHandler: MaliciousSiteProtectionNavigationHandler(
                            maliciousSiteProtectionManager: MockMaliciousSiteProtectionManager()
                        )
                    )
                )
                guard controller.devicePlatform.isIphone else { throw XCTSkip("Tab attachments require iPhone") }
                let webView = try XCTUnwrap(controller.webView as? InitialPromptRetryWebView)
                webView.onDeinit { webViewReleased.fulfill() }
                let navigationSource = WKWebView()
                let url = URL(string: "https://duck.ai/chat")!
                webView.currentURL = retryCase.hasURL ? url : nil
                var consumptionCount = 0
                let prompt = makeInitialPromptWithTwoTabContexts("Retry-A: compare Earth and Moon")
                let delivery = AIChatInitialPromptDelivery(prompt: prompt) { consumptionCount += 1 }
                controller.setInitialAIChatTabAttachmentPrompt(delivery)
                let navigation = try makeNavigation(using: navigationSource)
                controller.webView(webView, didStartProvisionalNavigation: navigation)
                let error = NSError(domain: NSURLErrorDomain, code: NSURLErrorCancelled)
                controller.webView(webView, didFailProvisionalNavigation: navigation, withError: error)
                controller.url = url
                controller.error.isHidden = false

                if retryCase.refresh {
                    controller.refresh()
                } else {
                    controller.reload()
                    XCTAssertEqual(webView.reloadCount, 1)
                }
                controller.webView(webView, didStartProvisionalNavigation: try makeNavigation(using: navigationSource))

                XCTAssertTrue(controller.isProtectedFromCacheEviction)
                guard case .tabSession(let received) = controller.initialAIChatPromptSession.consumeInitialPrompt() else {
                    return XCTFail("Retry must preserve recipient routing")
                }
                XCTAssertEqual(received, prompt)
                XCTAssertNil(delivery.consume())
                XCTAssertEqual(consumptionCount, 1)
                XCTAssertFalse(controller.isProtectedFromCacheEviction)

                webView.currentURL = url
                controller.error.isHidden = true
                let reloadCount = webView.reloadCount
                controller.refresh()
                XCTAssertEqual(webView.reloadCount, reloadCount + 1)
                controller.webView(webView, didStartProvisionalNavigation: try makeNavigation(using: navigationSource))

                guard case .sharedHandler = controller.initialAIChatPromptSession.consumeInitialPrompt() else {
                    return XCTFail("Refreshing the consumed chat must not restore its initial prompt")
                }
                XCTAssertNil(delivery.consume())
                XCTAssertEqual(consumptionCount, 1)
                XCTAssertFalse(controller.isProtectedFromCacheEviction)
            }
            await fulfillment(of: [webViewReleased], timeout: 3.0)
        }
    }

    func testControllerReleaseCancelsContentBlockingSubscriptionAndRemovesUserScripts() async throws {
        let assetsSubject = PassthroughSubject<ContentBlockingUpdating.NewContent, Never>()
        var subscriptionCount = 0
        var cancellationCount = 0
        let assetsPublisher = assetsSubject.handleEvents(
            receiveSubscription: { _ in subscriptionCount += 1 },
            receiveCancel: { cancellationCount += 1 }
        ).eraseToAnyPublisher()
        let webViewReleased = expectation(description: "Closed tab web view released")
        var controller: TabViewController? = TabViewController.fake(
            customWebView: { InitialPromptRetryWebView(frame: .zero, configuration: $0) },
            specialErrorPageNavigationHandler: SpecialErrorPageNavigationHandler(
                maliciousSiteProtectionNavigationHandler: MaliciousSiteProtectionNavigationHandler(
                    maliciousSiteProtectionManager: MockMaliciousSiteProtectionManager()
                )
            ),
            contentBlockingAssetsPublisher: assetsPublisher
        )
        weak var releasedController = controller
        let contentController = try XCTUnwrap(controller?.webView.configuration.userContentController as? UserContentController)
        controller?.webView.onDeinit { webViewReleased.fulfill() }

        // Site permission scripts arrive with the content-blocking assets, so install them before closing the tab.
        let installed = expectation(description: "User scripts installed")
        let installation = contentController.$contentBlockingAssets.compactMap { $0 }.first().sink { _ in installed.fulfill() }
        assetsSubject.send(.init(rulesUpdate: .init(rules: [], changes: [:], completionTokens: []),
                                 sourceProvider: DefaultScriptSourceProvider(dependencies: .makeMock()),
                                 duckAiNativeStorageHandler: nil,
                                 segmentSkipPreferences: SegmentSkipPreferences(store: InMemoryKeyValueStore())))
        await fulfillment(of: [installed], timeout: 10)
        installation.cancel()
        XCTAssertFalse(contentController.userScripts.isEmpty)
        XCTAssertEqual(subscriptionCount, 1)
        XCTAssertEqual(cancellationCount, 0)

        autoreleasepool {
            controller = nil
        }

        XCTAssertNil(releasedController)
        XCTAssertEqual(cancellationCount, 1)
        XCTAssertTrue(contentController.userScripts.isEmpty)
        await fulfillment(of: [webViewReleased], timeout: 3.0)
    }

    func testControllerLeavingFailedChatDiscardsInitialPromptBeforeReturningToChat() async throws {
        for isProvisional in [true, false] {
            let webViewReleased = expectation(description: "Abandoned chat web view released")
            let contentControllerReleased = expectation(description: "Abandoned chat content controller released")
            try autoreleasepool {
                let controller = TabViewController.fake(
                    customWebView: { InitialPromptRetryWebView(frame: .zero, configuration: $0) },
                    featureFlagger: MockFeatureFlagger(enabledFeatureFlags: [.aiChatContextualAttachMoreTabs]),
                    specialErrorPageNavigationHandler: SpecialErrorPageNavigationHandler(
                        maliciousSiteProtectionNavigationHandler: MaliciousSiteProtectionNavigationHandler(
                            maliciousSiteProtectionManager: MockMaliciousSiteProtectionManager()
                        )
                    )
                )
                guard controller.devicePlatform.isIphone else { throw XCTSkip("Tab attachments require iPhone") }
                let webView = try XCTUnwrap(controller.webView as? InitialPromptRetryWebView)
                let contentController = webView.configuration.userContentController
                webView.onDeinit { webViewReleased.fulfill() }
                contentController.onDeinit { contentControllerReleased.fulfill() }
                let navigationSource = WKWebView()
                let chatURL = URL(string: "https://duck.ai/chat")!
                let otherURL = URL(string: "https://example.com")!
                let prompt = makeInitialPromptWithTwoTabContexts("Retry-B: summarize these pages")
                var consumptionCount = 0
                let delivery = AIChatInitialPromptDelivery(prompt: prompt) { consumptionCount += 1 }
                controller.setInitialAIChatTabAttachmentPrompt(delivery)
                let navigation = try makeNavigation(using: navigationSource)
                controller.webView(webView, didStartProvisionalNavigation: navigation)
                // Exercise failure handling without scheduling delayed error-page presentation.
                let error = NSError(domain: NSURLErrorDomain, code: NSURLErrorCancelled)
                if isProvisional {
                    controller.webView(webView, didFailProvisionalNavigation: navigation, withError: error)
                } else {
                    controller.webView(webView, didFail: navigation, withError: error)
                }
                controller.url = chatURL
                controller.error.isHidden = false
                XCTAssertTrue(delivery.hasPendingPrompt)
                XCTAssertTrue(controller.isProtectedFromCacheEviction)
                XCTAssertEqual(consumptionCount, 0)

                controller.load(url: otherURL)

                XCTAssertFalse(delivery.hasPendingPrompt)
                XCTAssertFalse(controller.isProtectedFromCacheEviction)
                controller.webView(webView, didStartProvisionalNavigation: try makeNavigation(using: navigationSource))
                webView.currentURL = otherURL
                controller.load(url: chatURL)
                controller.webView(webView, didStartProvisionalNavigation: try makeNavigation(using: navigationSource))

                guard case .sharedHandler = controller.initialAIChatPromptSession.consumeInitialPrompt() else {
                    return XCTFail("Returning to Duck.ai must not restore the abandoned tab-session prompt")
                }
                XCTAssertNil(delivery.consume())
                XCTAssertEqual(consumptionCount, 0)
                XCTAssertFalse(controller.isProtectedFromCacheEviction)
            }
            await fulfillment(of: [webViewReleased, contentControllerReleased], timeout: 3.0)
        }
    }

    func testControllerRefreshBeforeFirstURLPreservesPromptButExplicitLoadCancels() throws {
        let manager = try makeManager(TabsModel(desktop: false),
                                      featureFlagger: MockFeatureFlagger(enabledFeatureFlags: [.aiChatContextualAttachMoreTabs]))
        let controller = try XCTUnwrap(manager.current(createIfNeeded: true))
        guard controller.devicePlatform.isIphone else { throw XCTSkip("Tab attachments require iPhone") }
        XCTAssertNil(controller.webView.url)
        controller.url = URL(string: "about:blank")!
        let delivery = AIChatInitialPromptDelivery(prompt: .queryPrompt("initial", autoSubmit: true)) {}
        controller.setInitialAIChatTabAttachmentPrompt(delivery)

        controller.refresh()
        XCTAssertTrue(controller.isProtectedFromCacheEviction)
        controller.load(url: URL(string: "about:blank")!)

        XCTAssertFalse(controller.isProtectedFromCacheEviction)
        XCTAssertNil(delivery.consume())
    }

    func testControllerStopAndProcessTerminationCancelOnlyOwnSession() throws {
        let manager = try makeManager(TabsModel(desktop: false))
        let controller = try XCTUnwrap(manager.current(createIfNeeded: true))
        let webView = try XCTUnwrap(controller.webView)
        for terminatesProcess in [true, false] {
            let delivery = AIChatInitialPromptDelivery(prompt: .queryPrompt("initial", autoSubmit: true)) {}
            controller.setInitialAIChatTabAttachmentPrompt(delivery)
            if terminatesProcess {
                controller.webViewWebContentProcessDidTerminate(WKWebView())
                XCTAssertTrue(controller.isProtectedFromCacheEviction)
                controller.webViewWebContentProcessDidTerminate(webView)
            } else {
                controller.stopLoading()
            }
            XCTAssertFalse(controller.isProtectedFromCacheEviction)
            XCTAssertNil(delivery.consume())
        }
    }

    func testEvictionCancelsSessionEvenWhenControllerIsRetainedElsewhere() throws {
        let model = TabsModel(desktop: false)
        let manager = try makeManager(model)
        let controller = try XCTUnwrap(manager.current(createIfNeeded: true))
        let delivery = AIChatInitialPromptDelivery(prompt: .queryPrompt("initial", autoSubmit: true)) {}
        controller.setInitialAIChatTabAttachmentPrompt(delivery)

        manager.remove(tab: controller.tabModel)

        XCTAssertFalse(controller.isProtectedFromCacheEviction)
        XCTAssertNil(delivery.consume())
    }

    // WebKit must create navigation objects; direct initialization crashes during their deallocation.
    private func makeNavigation(using webView: WKWebView) throws -> WKNavigation {
        try XCTUnwrap(webView.loadHTMLString("", baseURL: nil))
    }

    private func makeInitialPromptWithTwoTabContexts(_ text: String) -> AIChatNativePrompt {
        let contexts = ["Earth", "Moon"].map { name in
            let content = "\(name) page context"
            return AIChatPageContextData(title: name, favicon: [], url: "https://example.com/\(name.lowercased())",
                                        content: content, truncated: false, fullContentLength: content.count, tabId: name)
        }
        return .queryPrompt(text, autoSubmit: true, pageContext: .multiple(contexts))
    }

    func testDuplicateInsertsAfterSourceAndKeepsBrowsingMode() throws {
        let fireModel = TabsModel(tabs: [], desktop: false, mode: .fire)
        let flagger = MockFeatureFlagger()
        flagger.enabledFeatureFlags = [.fireMode]
        let manager = try makeManager(TabsModel(desktop: false), fireModel: fireModel, featureFlagger: flagger)
        manager.setBrowsingMode(.fire, source: .tabSelection)
        let source = manager.add(url: try XCTUnwrap(URL(string: "https://example.com/source")), inheritedAttribution: nil)
        let sourceIndex = try XCTUnwrap(fireModel.currentIndex)
        let duplicate = manager.duplicate(source)
        XCTAssertTrue(duplicate.tabModel.fireTab)
        XCTAssertTrue(fireModel.tabs[sourceIndex + 1] === duplicate.tabModel)
    }

    /// Capacity 2 holds the current tab plus one background tab, so a second background tab forces eviction.
    private func makeManagerWithLoadedCurrentTab() throws -> TabManager {
        let currentTab = Tab(link: Link(title: "current", url: URL(string: "https://example.com/current")!))
        let model = TabsModel(tabs: [currentTab], desktop: false)
        let manager = try makeManager(model,
                                      featureFlagger: MockFeatureFlagger(enabledFeatureFlags: [.tabLRUEviction]),
                                      privacyConfigurationManager: makePrivacyConfigurationManager(settings: "{\"maxCapacityPhone\": 2}"),
                                      isPad: false)
        _ = manager.current(createIfNeeded: true)
        return manager
    }

    func testLRUCapacityIsSharedAcrossNormalAndFireTabs() throws {
        let normalTabs = (0..<2).map {
            Tab(link: Link(title: "normal-\($0)", url: URL(string: "https://example.com/normal-\($0)")!))
        }
        let fireTab = Tab(link: Link(title: "fire", url: URL(string: "https://example.com/fire")!), fireTab: true)
        let normalModel = TabsModel(tabs: normalTabs, desktop: false)
        let fireModel = TabsModel(tabs: [fireTab], desktop: false, mode: .fire)
        let featureFlagger = MockFeatureFlagger(enabledFeatureFlags: [.fireMode, .tabLRUEviction])
        let privacyConfigurationManager = makePrivacyConfigurationManager(settings: "{\"maxCapacityPhone\": 2}")
        let manager = try makeManager(normalModel,
                                      fireModel: fireModel,
                                      featureFlagger: featureFlagger,
                                      privacyConfigurationManager: privacyConfigurationManager)

        _ = manager.current(createIfNeeded: true)
        _ = manager.select(normalTabs[1])
        _ = manager.select(fireTab)

        XCTAssertNil(manager.controller(for: normalTabs[0]))
        XCTAssertNotNil(manager.controller(for: normalTabs[1]))
        XCTAssertNotNil(manager.controller(for: fireTab))
    }

    func testWebContentTerminationUsesDedicatedCacheEvictionReason() throws {
        let tabs = (0..<2).map {
            Tab(link: Link(title: "tab-\($0)", url: URL(string: "https://example.com/\($0)")!))
        }
        let model = TabsModel(tabs: tabs, desktop: false)
        let cacheDelegate = MockTabControllerCacheDelegate()
        let manager = try makeManager(model)
        manager.cacheDelegate = cacheDelegate

        let firstController = try XCTUnwrap(manager.current(createIfNeeded: true))
        _ = manager.select(tabs[1])
        manager.invalidateCache(forController: firstController, reloadCurrent: false)

        XCTAssertEqual(cacheDelegate.evictionReasons, [.webContentProcessTermination])
        XCTAssertNil(manager.controller(for: tabs[0]))
        XCTAssertEqual(model.tabs.count, 2)
    }

    func testAttachmentReservationProtectsControllerDuringCreationAndUntilRelease() throws {
        let (manager, tabs) = try makeAttachmentManager()
        let source = try XCTUnwrap(manager.current()?.tabAttachmentSource)
        let capacityReservation = try XCTUnwrap(source.acquirePage(tabs[2]))
        defer { capacityReservation.release() }
        let current = manager.current()
        XCTAssertNil(manager.controller(for: tabs[1]))
        let reservation = try XCTUnwrap(source.acquirePage(tabs[1]))
        XCTAssertNotNil(manager.controller(for: tabs[1]))
        XCTAssertTrue(manager.current() === current)
        XCTAssertTrue(manager.currentTabsModel.currentTab === tabs[0])

        reservation.release()
        XCTAssertNil(manager.controller(for: tabs[1]))
        XCTAssertNotNil(manager.controller(for: tabs[0]))
    }

    func testMultipleAttachmentReservationsReleaseIndependently() throws {
        let (manager, tabs) = try makeAttachmentManager()
        let source = try XCTUnwrap(manager.current()?.tabAttachmentSource)
        let capacityReservation = try XCTUnwrap(source.acquirePage(tabs[2]))
        defer { capacityReservation.release() }
        let first = try XCTUnwrap(source.acquirePage(tabs[1]))
        let controller = try XCTUnwrap(manager.controller(for: tabs[1]))
        let second = try XCTUnwrap(source.acquirePage(tabs[1]))
        XCTAssertTrue(manager.controller(for: tabs[1]) === controller)

        first.release()
        first.release()
        XCTAssertTrue(manager.controller(for: tabs[1]) === controller)
        second.release()
        XCTAssertNil(manager.controller(for: tabs[1]))
    }

    func testControllerRemovalInvalidatesOldReservationsWithoutAffectingReplacement() throws {
        let (manager, tabs) = try makeAttachmentManager()
        let source = try XCTUnwrap(manager.current()?.tabAttachmentSource)
        let capacityReservation = try XCTUnwrap(source.acquirePage(tabs[2]))
        defer { capacityReservation.release() }
        let old = try XCTUnwrap(source.acquirePage(tabs[1]))
        let controller = try XCTUnwrap(manager.controller(for: tabs[1]))
        manager.invalidateCache(forController: controller, reloadCurrent: false)
        XCTAssertNil(manager.controller(for: tabs[1]))

        let replacement = try XCTUnwrap(source.acquirePage(tabs[1]))
        let replacementController = try XCTUnwrap(manager.controller(for: tabs[1]))
        XCTAssertFalse(replacementController === controller)
        old.release()
        XCTAssertTrue(manager.controller(for: tabs[1]) === replacementController)
        replacement.release()
        XCTAssertNil(manager.controller(for: tabs[1]))
    }

    func testClosingProtectedTabRemovesControllerAndPreventsReacquisition() throws {
        let (manager, tabs) = try makeAttachmentManager()
        let source = try XCTUnwrap(manager.current()?.tabAttachmentSource)
        let reservation = try XCTUnwrap(source.acquirePage(tabs[1]))
        manager.remove(tab: tabs[1])
        XCTAssertNil(manager.controller(for: tabs[1]))
        XCTAssertNil(source.acquirePage(tabs[1]))
        reservation.release()
    }

    func testBurningProtectedTabsRemovesControllers() throws {
        let (manager, tabs) = try makeAttachmentManager()
        let source = try XCTUnwrap(manager.current()?.tabAttachmentSource)
        let reservation = try XCTUnwrap(source.acquirePage(tabs[1]))
        _ = manager.removeAll(browsingMode: .normal)
        XCTAssertNil(manager.controller(for: tabs[1]))
        XCTAssertNil(source.acquirePage(tabs[1]))
        reservation.release()
    }

    func testAttachmentAcquisitionRejectsWrongModeAndUnlistedTab() throws {
        let (manager, tabs) = try makeAttachmentManager()
        let source = try XCTUnwrap(manager.current()?.tabAttachmentSource)
        let fire = Tab(link: tabs[1].link, fireTab: true)
        manager.tabsModel(for: .fire).insert(tab: fire, placement: .atEnd, selectNewTab: false)
        XCTAssertNil(source.acquirePage(fire))
        XCTAssertNil(manager.controller(for: fire))
        let other = Tab(link: tabs[1].link)
        XCTAssertNil(source.acquirePage(other))
        XCTAssertNil(manager.controller(for: other))
    }

    func testAttachmentUsesSourceModeWithoutChangingSelectedMode() throws {
        let normal = Tab(link: Link(title: "Normal", url: URL(string: "https://example.com")!))
        let fire = Tab(link: normal.link, fireTab: true)
        let origin = Tab(link: normal.link, fireTab: true)
        let manager = try makeManager(TabsModel(tabs: [normal], desktop: false),
                                      fireModel: TabsModel(tabs: [origin, fire], desktop: false, mode: .fire),
                                      featureFlagger: MockFeatureFlagger(enabledFeatureFlags: [.fireMode]))
        let source = try XCTUnwrap(manager.controller(for: origin, createIfNeeded: true)?.tabAttachmentSource)
        XCTAssertNil(manager.controller(for: fire))
        let reservation = try XCTUnwrap(source.acquirePage(fire))
        defer { reservation.release() }
        let controller = try XCTUnwrap(manager.controller(for: fire))
        XCTAssertTrue(controller.tabModel === fire)
        XCTAssertEqual(manager.currentBrowsingMode, .normal)
        if #available(iOS 17, *) {
            XCTAssertEqual(controller.webView.configuration.websiteDataStore.identifier,
                           WKWebViewConfiguration.persistent(fireMode: true).websiteDataStore.identifier)
        }
    }

    func testBrowserToolServiceHasStableManagerOwnership() throws {
        let manager = try makeManager(TabsModel(desktop: false))
        XCTAssertTrue(manager.browserToolsService === manager.browserToolsService)
    }

    func testBrowserToolScopeUsesActualOwnerAndLiveNormalModelSelection() throws {
        let owner = Tab(uid: "owner", fireTab: false)
        let selected = Tab(uid: "selected", fireTab: false)
        let fire = Tab(uid: "fire", fireTab: true)
        let model = TabsModel(tabs: [owner, selected], currentIndex: 1, desktop: false)
        let manager = try makeManager(model,
                                      fireModel: TabsModel(tabs: [fire], desktop: false, mode: .fire),
                                      featureFlagger: MockFeatureFlagger(enabledFeatureFlags: [.fireMode]))
        let scope = try XCTUnwrap(manager.makeBrowserToolScope(for: owner))
        XCTAssertTrue(scope.isValid)
        XCTAssertEqual(scope.selectedTabID(), selected.uid)
        XCTAssertEqual(scope.source.tabsProvider().map(\.uid), [owner.uid, selected.uid])
        XCTAssertNil(manager.makeBrowserToolScope(for: Tab(uid: owner.uid, fireTab: false)))
        model.select(tab: owner)
        XCTAssertEqual(scope.selectedTabID(), owner.uid)
        let added = Tab(fireTab: false)
        model.insert(tab: added, placement: .atEnd, selectNewTab: true)
        XCTAssertEqual(scope.selectedTabID(), added.uid)
        XCTAssertEqual(scope.source.tabsProvider().map(\.uid), [owner.uid, selected.uid, added.uid])
        XCTAssertEqual(manager.currentBrowsingMode, .normal)
        let fireScope = try XCTUnwrap(manager.makeBrowserToolScope(for: fire))
        XCTAssertFalse(fireScope.isValid)
        manager.remove(tab: owner)
        XCTAssertFalse(scope.isValid)
    }

    func testBrowserToolScopeRejectsSelectionWithoutMainController() throws {
        let owner = Tab(uid: "owner", fireTab: false)
        let target = Tab(uid: "target", fireTab: false)
        let model = TabsModel(tabs: [owner, target], desktop: false)
        let manager = try makeManager(model)
        let scope = try XCTUnwrap(manager.makeBrowserToolScope(for: owner))
        XCTAssertFalse(scope.selectTab(target))
        XCTAssertEqual(model.currentTab?.uid, owner.uid)
    }

    func testOpenTabAddsAnHTTPAddressToTheOwnersModelInTheBackground() async throws {
        let owner = Tab(uid: "owner", fireTab: false)
        let selected = Tab(uid: "selected", fireTab: false)
        let fireTab = Tab(uid: "fire", fireTab: true)
        let normalModel = TabsModel(tabs: [owner, selected], currentIndex: 1, desktop: false)
        let fireModel = TabsModel(tabs: [fireTab], desktop: false, mode: .fire)
        let manager = try makeManager(normalModel, fireModel: fireModel,
                                      featureFlagger: MockFeatureFlagger(enabledFeatureFlags: [.fireMode]))
        let scope = try XCTUnwrap(manager.makeBrowserToolScope(for: owner))
        let tool = OpenTabBrowserTool(scopeProvider: { _ in scope })
        let context = BrowserToolCallContext(ownerTabID: owner.uid, ownerWindowToken: scope.token, isBurner: false)
        let address = "http://kyoto.example/wiki/Kyoto?test=manual#History"

        let result = await tool.execute(arguments: ["url": .string(address)], context: context)

        XCTAssertEqual(normalModel.tabs.count, 3)
        let opened = try XCTUnwrap(normalModel.tabs.first { $0 !== owner && $0 !== selected })
        XCTAssertEqual(result, .success(["tabId": .string(opened.uid)]))
        XCTAssertEqual(opened.link?.url.absoluteString, address)
        XCTAssertTrue(manager.currentTabsModel.currentTab === selected)
        XCTAssertEqual(fireModel.tabs.map(\.uid), [fireTab.uid])
    }

    func testOpenTabRejectsAnEarlierScopeForTheSameOwner() async throws {
        let owner = Tab(uid: "owner", fireTab: false)
        let model = TabsModel(tabs: [owner], desktop: false)
        let manager = try makeManager(model)
        let previousScope = try XCTUnwrap(manager.makeBrowserToolScope(for: owner))
        let currentScope = try XCTUnwrap(manager.makeBrowserToolScope(for: owner))
        let tool = OpenTabBrowserTool(scopeProvider: { _ in currentScope })
        let context = BrowserToolCallContext(ownerTabID: owner.uid, ownerWindowToken: previousScope.token, isBurner: false)

        let result = await tool.execute(arguments: ["url": "https://kyoto.example"], context: context)

        XCTAssertTrue(currentScope.isValid)
        XCTAssertEqual(result, .failure(.unavailable))
        XCTAssertEqual(model.tabs.map(\.uid), [owner.uid])
        XCTAssertTrue(manager.currentTabsModel.currentTab === owner)
    }

    func testOpenTabRejectsANormalScopeWhileViewingFireTabs() async throws {
        let owner = Tab(uid: "owner", fireTab: false)
        let fireTab = Tab(uid: "fire", fireTab: true)
        let normalModel = TabsModel(tabs: [owner], desktop: false)
        let fireModel = TabsModel(tabs: [fireTab], desktop: false, mode: .fire)
        let manager = try makeManager(normalModel, fireModel: fireModel,
                                      featureFlagger: MockFeatureFlagger(enabledFeatureFlags: [.fireMode]))
        let scope = try XCTUnwrap(manager.makeBrowserToolScope(for: owner))
        let tool = OpenTabBrowserTool(scopeProvider: { _ in scope })
        let context = BrowserToolCallContext(ownerTabID: owner.uid, ownerWindowToken: scope.token, isBurner: false)
        manager.setBrowsingMode(.fire, source: .tabSelection)
        XCTAssertTrue(scope.accepts(context))

        let result = await tool.execute(arguments: ["url": "https://kyoto.example"], context: context)

        XCTAssertEqual(result, .failure(.unavailable))
        XCTAssertEqual(normalModel.tabs.map(\.uid), [owner.uid])
        XCTAssertEqual(fireModel.tabs.map(\.uid), [fireTab.uid])
        XCTAssertEqual(manager.currentBrowsingMode, .fire)
    }

    func testCloseTabsRejectsTheWholeRequestWhenAnyTabBelongsToFire() async throws {
        let owner = Tab(uid: "owner", fireTab: false)
        let target = Tab(link: Link(title: "Kyoto", url: URL(string: "https://example.com/kyoto")!))
        let fireTab = Tab(link: Link(title: "Osaka", url: URL(string: "https://example.com/osaka")!), fireTab: true)
        let normalModel = TabsModel(tabs: [owner, target], desktop: false)
        let fireModel = TabsModel(tabs: [fireTab], desktop: false, mode: .fire)
        let manager = try makeManager(normalModel, fireModel: fireModel,
                                      featureFlagger: MockFeatureFlagger(enabledFeatureFlags: [.fireMode]))
        let scope = try XCTUnwrap(manager.makeBrowserToolScope(for: owner))
        let tool = CloseTabsBrowserTool(scopeProvider: { _ in scope })
        let context = BrowserToolCallContext(ownerTabID: owner.uid, ownerWindowToken: scope.token, isBurner: false)

        let result = await tool.execute(arguments: ["tabIds": [.string(target.uid), .string(fireTab.uid)]], context: context)

        XCTAssertEqual(result, .failure(.notFound))
        XCTAssertEqual(normalModel.tabs.map(\.uid), [owner.uid, target.uid])
        XCTAssertEqual(fireModel.tabs.map(\.uid), [fireTab.uid])
    }

    private func makeAttachmentManager() throws -> (TabManager, [Tab]) {
        let tabs = (0..<3).map {
            Tab(link: Link(title: "Page \($0)", url: URL(string: "https://example.com/\($0)")!))
        }
        let manager = try makeManager(TabsModel(tabs: tabs, desktop: false),
                                      featureFlagger: MockFeatureFlagger(enabledFeatureFlags: [.tabLRUEviction]),
                                      privacyConfigurationManager: makePrivacyConfigurationManager(settings: "{\"maxCapacityPhone\": 2}"))
        _ = manager.current(createIfNeeded: true)
        return (manager, tabs)
    }

    func testWhenTerminationThresholdIsReachedThenCurrentTabShowsErrorPage() throws {
        let detector = MockTabTerminationErrorPageDetector(action: .errorPage)
        let tabsModel = TabsModel(desktop: false)
        tabsModel.insert(
            tab: Tab(link: Link(title: "example", url: URL(string: "https://example.com")!)),
            placement: .atEnd,
            selectNewTab: true)
        let manager = try makeManager(
            tabsModel,
            tabTerminationErrorPageDetector: detector)
        let controller = try XCTUnwrap(manager.current(createIfNeeded: true))
        controller.url = URL(string: "https://example.com")!

        XCTAssertFalse(try XCTUnwrap(controller.makeBreakageAdditionalInfo()).isAfterTabTermination)

        manager.invalidateCache(forController: controller, reloadCurrent: true)

        XCTAssertEqual(detector.checkedTabIDs, [controller.tabModel.uid])
        XCTAssertFalse(controller.error.isHidden)
        XCTAssertEqual(controller.errorHeader.text, UserText.tabTerminationErrorPageTitle)
        XCTAssertTrue(try XCTUnwrap(controller.makeBreakageAdditionalInfo()).isAfterTabTermination)

        // The web view outlives its controller until WebKit's pending main run loop work finishes. Wait for it here,
        // or its 4s dealloc assertion can fire in a later suite that does not spin the run loop in time.
        let webViewReleased = XCTestExpectation(description: "Web view released")
        controller.webView.onDeinit { webViewReleased.fulfill() }
        addTeardownBlock { self.wait(for: [webViewReleased], timeout: 3.0) }
    }

    func testWhenReportingFromTabTerminationErrorPageThenDirectFeedbackFormEntryPointIsUsed() throws {
        let manager = try makeManager(TabsModel(desktop: false))
        let controller = try XCTUnwrap(manager.current(createIfNeeded: true))
        let delegate = MockTabDelegate()
        controller.delegate = delegate
        controller.showTabTerminationErrorPage(recovery: .immediate, termination: .second)

        controller.onReportBrokenSiteFromErrorPage()

        XCTAssertEqual(delegate.reportBrokenSiteEntryPoints, [.webKitTerminationErrorPage])
    }

    func testWhenReportingFromSafariRedirectErrorPageThenStandardErrorPageEntryPointIsUsed() throws {
        let manager = try makeManager(TabsModel(desktop: false))
        let controller = try XCTUnwrap(manager.current(createIfNeeded: true))
        let delegate = MockTabDelegate()
        controller.delegate = delegate
        controller.safariRedirectHandler(
            SafariRedirectHandler(tld: TLD()),
            didRequestShowSafariRedirectLoopErrorForURL: URL(string: "x-safari-https://example.com")!
        )

        controller.onReportBrokenSiteFromErrorPage()

        XCTAssertEqual(delegate.reportBrokenSiteEntryPoints, [.errorPage])
    }

    func testWhenDetectorAsksForReducedReloadThenSubframeUserScriptsAreReducedUntilTheUserLoadsAnotherPage() throws {
        let detector = MockTabTerminationErrorPageDetector(action: .reducedReload)
        detector.terminationCount = 2
        let tabsModel = TabsModel(desktop: false)
        tabsModel.insert(
            tab: Tab(link: Link(title: "example", url: URL(string: "https://example.com")!)),
            placement: .atEnd,
            selectNewTab: true)
        let manager = try makeManager(
            tabsModel,
            tabTerminationErrorPageDetector: detector)
        let controller = try XCTUnwrap(manager.current(createIfNeeded: true))
        let userContentController = try XCTUnwrap(controller.webView.configuration.userContentController as? UserContentController)

        manager.invalidateCache(forController: controller, reloadCurrent: true)
        XCTAssertEqual(controller.terminationReloadMonitor.pendingAttempt,
                       .init(recovery: .immediate, mode: .reduced, termination: .second))
        XCTAssertEqual(userContentController.userScriptFrameScope, .allFrames, "The limit waits for the reload's policy decision")
        allowReload(in: controller)

        XCTAssertTrue(controller.error.isHidden)
        XCTAssertEqual(userContentController.userScriptFrameScope, .essentialInSubframes)

        controller.load(url: URL(string: "https://example.com/other")!)
        allowMainFrameNavigation(in: controller, type: .other, to: "https://example.com/other")

        XCTAssertEqual(userContentController.userScriptFrameScope, .allFrames)
    }

    func testWhenReloadIsSelectedOnTheErrorPageAfterAReducedReloadThenUserScriptsRunInAllFramesAgain() throws {
        let detector = MockTabTerminationErrorPageDetector(action: .reducedReload)
        let tabsModel = TabsModel(desktop: false)
        tabsModel.insert(
            tab: Tab(link: Link(title: "example", url: URL(string: "https://example.com")!)),
            placement: .atEnd,
            selectNewTab: true)
        let manager = try makeManager(
            tabsModel,
            tabTerminationErrorPageDetector: detector)
        let controller = try XCTUnwrap(manager.current(createIfNeeded: true))
        let userContentController = try XCTUnwrap(controller.webView.configuration.userContentController as? UserContentController)
        manager.invalidateCache(forController: controller, reloadCurrent: true)
        allowReload(in: controller)
        XCTAssertEqual(userContentController.userScriptFrameScope, .essentialInSubframes)
        detector.action = .errorPage
        manager.invalidateCache(forController: controller, reloadCurrent: true)
        XCTAssertFalse(controller.error.isHidden)

        controller.onErrorPagePrimaryAction()
        allowReload(in: controller, type: .other)

        XCTAssertEqual(userContentController.userScriptFrameScope, .allFrames)
    }

    func testWhenDetectorAsksForNormalReloadThenTheReloadIsReportedAsNormalWithTheTerminationCount() throws {
        let detector = MockTabTerminationErrorPageDetector(action: .reload)
        detector.terminationCount = 3
        let tabsModel = TabsModel(desktop: false)
        tabsModel.insert(
            tab: Tab(link: Link(title: "example", url: URL(string: "https://example.com")!)),
            placement: .atEnd,
            selectNewTab: true)
        let manager = try makeManager(
            tabsModel,
            tabTerminationErrorPageDetector: detector)
        let controller = try XCTUnwrap(manager.current(createIfNeeded: true))
        let userContentController = try XCTUnwrap(controller.webView.configuration.userContentController as? UserContentController)

        manager.invalidateCache(forController: controller, reloadCurrent: true)

        XCTAssertEqual(controller.terminationReloadMonitor.pendingAttempt,
                       .init(recovery: .immediate, mode: .normal, termination: .thirdOrLater))
        allowReload(in: controller)
        XCTAssertEqual(userContentController.userScriptFrameScope, .allFrames)
    }

    func testWhenReducedReloadIsOffThenTheSecondTerminationShowsTheErrorPage() throws {
        let (manager, controller) = try makeManagerForTerminations(featureFlagger: MockFeatureFlagger(), settings: thresholdTwo)
        let userContentController = try XCTUnwrap(controller.webView.configuration.userContentController as? UserContentController)

        manager.invalidateCache(forController: controller, reloadCurrent: true)
        XCTAssertTrue(controller.error.isHidden)
        manager.invalidateCache(forController: controller, reloadCurrent: true)

        XCTAssertFalse(controller.error.isHidden)
        XCTAssertEqual(userContentController.userScriptFrameScope, .allFrames)
    }

    func testWhenTheUserReloadsAfterTheReducedReloadThenUserScriptsRunInAllFramesAgain() throws {
        let featureFlagger = MockFeatureFlagger(enabledFeatureFlags: [.tabTerminationReducedReload])
        let (manager, controller) = try makeManagerForTerminations(featureFlagger: featureFlagger, settings: thresholdTwo)
        let userContentController = try XCTUnwrap(controller.webView.configuration.userContentController as? UserContentController)
        manager.invalidateCache(forController: controller, reloadCurrent: true)
        manager.invalidateCache(forController: controller, reloadCurrent: true)
        allowReload(in: controller)
        XCTAssertEqual(userContentController.userScriptFrameScope, .essentialInSubframes)

        controller.refresh()
        allowReload(in: controller, type: .reload)

        XCTAssertEqual(userContentController.userScriptFrameScope, .allFrames)
    }

    func testWhenTheTabGetsTheReducedReloadThenTheErrorPageWaitsForTheNextTermination() throws {
        let featureFlagger = MockFeatureFlagger(enabledFeatureFlags: [.tabTerminationReducedReload])
        let (manager, controller) = try makeManagerForTerminations(featureFlagger: featureFlagger, settings: thresholdTwo)

        manager.invalidateCache(forController: controller, reloadCurrent: true)
        manager.invalidateCache(forController: controller, reloadCurrent: true)
        XCTAssertTrue(controller.error.isHidden)

        manager.invalidateCache(forController: controller, reloadCurrent: true)
        XCTAssertFalse(controller.error.isHidden)
    }

    func testWhenTheSiteIsUnprotectedThenTheKillAfterTheReducedReloadOffersTryReloadingPageWithoutTheTrackerBlockingNote() throws {
        let featureFlagger = MockFeatureFlagger(enabledFeatureFlags: [.tabTerminationReducedReload])
        let (manager, controller) = try makeManagerForTerminations(featureFlagger: featureFlagger,
                                                                   settings: thresholdTwo,
                                                                   isSiteProtected: false)
        let userContentController = try XCTUnwrap(controller.webView.configuration.userContentController as? UserContentController)
        manager.invalidateCache(forController: controller, reloadCurrent: true)
        manager.invalidateCache(forController: controller, reloadCurrent: true)
        allowReload(in: controller)
        controller.userScriptScope.navigationCommitted(item: controller.webView.backForwardList.currentItem)
        XCTAssertEqual(userContentController.userScriptFrameScope, .essentialInSubframes)

        manager.invalidateCache(forController: controller, reloadCurrent: true)
        XCTAssertFalse(controller.error.isHidden)
        XCTAssertEqual(controller.errorHeader.text, UserText.tabTerminationErrorPageKeepsCrashingTitle)
        XCTAssertEqual(controller.errorMessage.text, UserText.tabTerminationErrorPageTryReloadingMessage)
        XCTAssertFalse(controller.errorReloadWithoutProtectionsButton.isHidden)
        XCTAssertTrue(controller.errorActionButton.isHidden)
        XCTAssertNotEqual(userContentController.userScriptFrameScope, .mainFrameOnly)
        XCTAssertEqual(controller.terminationReloadMonitor.pendingAttempt?.mode, .reduced, "No main-frame-only reload starts")
    }

    func testWhenTheProtectionsToggleChangesForThePageAfterTheReducedReloadThenUserScriptsRunInAllFramesAgain() async throws {
        let (controller, userContentController) = try await makeReducedReloadTabViewController()
        defer { controller.prepareForDataClearing() }
        let privacyConfig = try XCTUnwrap(controller.privacyConfigurationManager.privacyConfig as? PrivacyConfigurationMock)
        privacyConfig.protectedDomains = []
        privacyConfig.userUnprotected = ["example.com"]

        try await installUnprotectedSitesUpdate(in: controller, userContentController)
        try await allowNavigation(in: controller, to: "https://example.com/page", type: .reload, isMainFrame: true)

        XCTAssertEqual(userContentController.userScriptFrameScope, .allFrames)
    }

    func testWhenProtectionsChangeForAnotherSiteAfterTheReducedReloadThenThePageReloadsWithItsLimit() async throws {
        let (controller, userContentController) = try await makeReducedReloadTabViewController()
        defer { controller.prepareForDataClearing() }

        try await installUnprotectedSitesUpdate(in: controller, userContentController)
        try await allowNavigation(in: controller, to: "https://example.com/page", type: .reload, isMainFrame: true)

        XCTAssertEqual(userContentController.userScriptFrameScope, .essentialInSubframes)
    }

    func testWhenTheUserReloadsFromTheMenuAfterTheReducedReloadThenUserScriptsRunInAllFramesAgain() async throws {
        let (controller, userContentController) = try await makeReducedReloadTabViewController()
        defer { controller.prepareForDataClearing() }
        let appSettings = try XCTUnwrap(controller.appSettings as? AppSettingsMock)
        appSettings.currentRefreshButtonPosition = .menu
        let entry = try XCTUnwrap(controller.makeReloadEntry())
        guard case .regular(_, _, _, _, _, _, _, _, _, _, _, let action) = entry else { return XCTFail("Not a regular entry") }

        action()
        try await allowNavigation(in: controller, to: "https://example.com/page", type: .reload, isMainFrame: true)

        XCTAssertEqual(userContentController.userScriptFrameScope, .allFrames)
    }

    func testWhenTheMainFrameNavigatesToAnotherPageAfterTheReducedReloadThenUserScriptsRunInAllFramesAgain() async throws {
        let (controller, userContentController) = try await makeReducedReloadTabViewController()
        defer { controller.prepareForDataClearing() }

        try await allowNavigation(in: controller, to: "https://example.com/other", type: .linkActivated, isMainFrame: true)

        XCTAssertEqual(userContentController.userScriptFrameScope, .allFrames)
    }

    func testWhenASubframeNavigatesAfterTheReducedReloadThenSubframeUserScriptsStayReducedButAMainFrameRedirectGetsThemAll() async throws {
        let (controller, userContentController) = try await makeReducedReloadTabViewController()
        defer { controller.prepareForDataClearing() }

        try await allowNavigation(in: controller, to: "https://ads.other.com/frame", type: .linkActivated, isMainFrame: false)
        XCTAssertEqual(userContentController.userScriptFrameScope, .essentialInSubframes)
        try await allowNavigation(in: controller, to: "https://www.example.com/next", type: .other, isMainFrame: true)
        XCTAssertEqual(userContentController.userScriptFrameScope, .allFrames)
    }

    func testWhenALinkIsReissuedWithAModifiedRequestAfterTheReducedReloadThenUserScriptsRunInAllFramesAgain() async throws {
        let (controller, userContentController) = try await makeReducedReloadTabViewController()
        defer { controller.prepareForDataClearing() }
        var request = URLRequest(url: try XCTUnwrap(URL(string: "https://example.com/other")))
        // a GPC header for a site without GPC headers makes the tab cancel the link and load it again without the header
        request.setValue("1", forHTTPHeaderField: GPCRequestFactory.Constants.secGPCHeader)

        let policy = try await decidePolicy(in: controller, for: request, type: .linkActivated, isMainFrame: true)

        XCTAssertEqual(policy?.rawValue, WKNavigationActionPolicy.cancel.rawValue)
        XCTAssertEqual(userContentController.userScriptFrameScope, .essentialInSubframes, "The displayed page is still the limited one")
        // the tab loads the request again, which reaches the delegate as `.other`
        try await allowNavigation(in: controller, to: "https://example.com/other", type: .other, isMainFrame: true)
        XCTAssertEqual(userContentController.userScriptFrameScope, .allFrames)
    }

    func testWhenAReducedTerminationReloadRunsThenOnlyTheContentScopeScriptStaysInSubframes() async throws {
        let (controller, userContentController) = try await makeReducedReloadTabViewController()
        defer { controller.prepareForDataClearing() }
        let assets = try XCTUnwrap(userContentController.contentBlockingAssets)
        let userScripts = try XCTUnwrap(assets.userScripts as? UserScripts)
        // Tabs share this `WKUserScript`, so it can't point back at one tab's script; the script hands out the shared one
        let contentScope = userScripts.contentScopeUserScript.makeWKUserScriptSync()
        XCTAssertTrue(assets.wkUserScripts.contains { $0 === contentScope })

        let inSubframes = userContentController.userScripts.filter { !$0.isForMainFrameOnly }

        XCTAssertEqual(userContentController.userScripts.count, assets.wkUserScripts.count)
        XCTAssertEqual(inSubframes.map(\.source), [contentScope.source])
    }

    func testWhenUserScriptsAreLimitedToTheMainFrameThenNoUserScriptStaysInSubframesUntilTheNextNavigation() async throws {
        let (controller, userContentController) = try await makeReducedReloadTabViewController()
        defer { controller.prepareForDataClearing() }

        try await loadLimitedPage(.mainFrameOnly, in: controller)

        XCTAssertEqual(userContentController.userScriptFrameScope, .mainFrameOnly)
        XCTAssertTrue(userContentController.userScripts.allSatisfy(\.isForMainFrameOnly))
        try await allowNavigation(in: controller, to: "https://example.com/other", type: .linkActivated, isMainFrame: true)
        XCTAssertEqual(userContentController.userScriptFrameScope, .allFrames)
    }

    func testWhenANavigationFromALimitedPageFailsThenThePageKeepsItsLimit() async throws {
        let (controller, userContentController) = try await makeReducedReloadTabViewController()
        defer { controller.prepareForDataClearing() }
        try await loadLimitedPage(.mainFrameOnly, in: controller)
        try await allowNavigation(in: controller, to: "https://unreachable.example/", type: .other, isMainFrame: true)
        XCTAssertEqual(userContentController.userScriptFrameScope, .allFrames)

        controller.webView(controller.webView, didFailProvisionalNavigation: nil, withError: NSError(domain: NSURLErrorDomain, code: NSURLErrorCancelled))

        XCTAssertEqual(userContentController.userScriptFrameScope, .mainFrameOnly)
        XCTAssertEqual(try protectionStatusJSON(of: controller)["userScriptsMainFrameOnly"] as? Bool, true)
        controller.showTabTerminationErrorPage(recovery: .immediate, termination: .thirdOrLater)
        XCTAssertTrue(controller.errorReloadWithoutProtectionsButton.isHidden, "Not offered again for a page that crashed without subframe scripts")
    }

    func testWhenTheWebContentProcessTerminatesDuringANavigationFromALimitedPageThenThePageKeepsItsLimit() async throws {
        let (controller, userContentController) = try await makeReducedReloadTabViewController()
        defer { controller.prepareForDataClearing() }
        try await allowNavigation(in: controller, to: "https://example.com/other", type: .linkActivated, isMainFrame: true)
        XCTAssertEqual(userContentController.userScriptFrameScope, .allFrames)

        controller.webViewWebContentProcessDidTerminate(controller.webView)

        XCTAssertEqual(userContentController.userScriptFrameScope, .essentialInSubframes)
    }

    func testWhenReloadWithoutProtectionsIsTappedOnTheErrorPageThenUserScriptsRunInTheMainFrameOnly() async throws {
        let pixelFiring = PixelKitMock()
        let (controller, userContentController) = try await makeReducedReloadTabViewController(pixelFiring: pixelFiring)
        defer { controller.prepareForDataClearing() }
        controller.showTabTerminationErrorPage(recovery: .immediate, termination: .second)
        XCTAssertEqual(controller.errorHeader.text, UserText.tabTerminationErrorPageKeepsCrashingTitle)
        XCTAssertEqual(controller.errorMessage.text,
                       UserText.tabTerminationErrorPageTryReloadingMessage + " " + UserText.tabTerminationErrorPageTrackerBlockingWillStayOn)
        XCTAssertTrue(controller.errorActionButton.isHidden)
        XCTAssertFalse(controller.errorReloadWithoutProtectionsButton.isHidden)
        XCTAssertEqual(controller.errorReloadWithoutProtectionsButton.title(for: .normal), UserText.tabTerminationErrorPageReloadPageButton)
        XCTAssertNotNil(controller.errorReloadWithoutProtectionsButton.configuration?.image)
        XCTAssertEqual(controller.errorReportBrokenSiteButton.title(for: .normal), UserText.tabTerminationErrorPageShareFeedbackButton)

        controller.onReloadWithoutProtectionsFromErrorPage()
        // the error page loads the page again
        try await allowNavigation(in: controller, to: "https://example.com/page", type: .other, isMainFrame: true)

        XCTAssertEqual(userContentController.userScriptFrameScope, .mainFrameOnly)
        XCTAssertEqual(controller.terminationReloadMonitor.pendingAttempt, .init(recovery: .immediate, mode: .mainFrameOnly, termination: .second))
        let calls = pixelFiring.actualFireCalls.filter { $0.pixel is TabTerminationErrorPagePixel }
        let shown = TabTerminationErrorPagePixel.shown(reducedReload: true, blankFrameOptimizations: .notEnrolled, lastReload: .reduced)
        XCTAssertEqual(calls.first, ExpectedFireCall(pixel: shown, frequency: .dailyAndCount))
        XCTAssertEqual(calls.last, ExpectedFireCall(pixel: TabTerminationErrorPagePixel.reloadWithoutProtections, frequency: .dailyAndCount))
    }

    func testTheErrorPagePixelReportsHowThePageWasLastReloaded() async throws {
        let pixelFiring = PixelKitMock()
        let (controller, _) = try await makeReducedReloadTabViewController(pixelFiring: pixelFiring)
        defer { controller.prepareForDataClearing() }

        controller.beginTerminationReload(.init(recovery: .immediate, mode: .reduced, termination: .second))
        controller.showTabTerminationErrorPage(recovery: .immediate, termination: .thirdOrLater)
        controller.onReloadWithoutProtectionsFromErrorPage()
        controller.showTabTerminationErrorPage(recovery: .immediate, termination: .thirdOrLater)
        controller.onErrorPagePrimaryAction()
        controller.showTabTerminationErrorPage(recovery: .immediate, termination: .thirdOrLater)
        controller.showTabTerminationErrorPage(recovery: .immediate, termination: .thirdOrLater)

        let modes = pixelFiring.actualFireCalls
            .filter { $0.pixel.name == "tab-termination_error-page_shown" }
            .map { $0.pixel.parameters?["mode"] }
        XCTAssertEqual(modes, ["reduced", "main_frame_only", "error_page_reload", "none"])
        let reload = pixelFiring.actualFireCalls.first { $0.pixel.name == "tab-termination_error-page_reload" }
        XCTAssertEqual(reload?.pixel.parameters, ["reduced_reload": "true"])
    }

    func testWhenTheReducedReloadIsOffThenTheErrorPageOffersNoReloadWithoutProtections() async throws {
        let pixelFiring = PixelKitMock()
        let (controller, userContentController) = try await makeReducedReloadTabViewController(pixelFiring: pixelFiring,
                                                                                               featureFlagger: MockFeatureFlagger())
        defer { controller.prepareForDataClearing() }

        controller.showTabTerminationErrorPage(recovery: .immediate, termination: .second)
        XCTAssertEqual(controller.errorHeader.text, UserText.tabTerminationErrorPageTitle)
        XCTAssertEqual(controller.errorMessage.text, UserText.tabTerminationErrorPageMessage)
        controller.onErrorPagePrimaryAction()
        try await allowNavigation(in: controller, to: "https://example.com/page", type: .reload, isMainFrame: true)

        XCTAssertEqual(userContentController.userScriptFrameScope, .allFrames)
        let reload = pixelFiring.actualFireCalls.first { $0.pixel.name == "tab-termination_error-page_reload" }
        XCTAssertEqual(reload?.pixel.parameters, ["reduced_reload": "false"])
    }

    func testWhenTheErrorPageAfterReloadWithoutProtectionsIsReplacedThenTheNextPageKeepsItsOwnTextStyle() async throws {
        let (controller, _) = try await makeReducedReloadTabViewController()
        defer { controller.prepareForDataClearing() }
        let traits = UITraitCollection(userInterfaceStyle: .light)
        let designColor = UIColor(designSystemColor: .textPrimary).resolvedColor(with: traits)
        let themeColor = ThemeManager.shared.currentTheme.barTintColor.resolvedColor(with: traits)
        XCTAssertNotEqual(designColor, themeColor)

        controller.showTabTerminationErrorPage(recovery: .immediate, termination: .second)
        XCTAssertEqual(controller.errorHeader.textColor.resolvedColor(with: traits), designColor)
        XCTAssertEqual(controller.errorMessage.font, TabViewController.Constants.ErrorPage.KeepsCrashing.messageFont)
        try await loadLimitedPage(.mainFrameOnly, in: controller)
        controller.showTabTerminationErrorPage(recovery: .immediate, termination: .thirdOrLater)

        XCTAssertEqual(controller.errorHeader.text, UserText.tabTerminationErrorPageTitle)
        XCTAssertEqual(controller.errorHeader.textColor.resolvedColor(with: traits), themeColor)
        XCTAssertEqual(controller.errorMessage.textColor.resolvedColor(with: traits), themeColor)
        XCTAssertEqual(controller.errorMessage.font, TabViewController.Constants.ErrorPage.Standard.messageFont)
    }

    func testWhenTryReloadingPageIsTappedOnAnUnprotectedSiteThenUserScriptsRunInTheMainFrameOnlyAndThePrivacyDashboardSaysSo() async throws {
        let (controller, userContentController) = try await makeReducedReloadTabViewController(isSiteProtected: false)
        defer { controller.prepareForDataClearing() }

        controller.showTabTerminationErrorPage(recovery: .immediate, termination: .second)
        controller.onReloadWithoutProtectionsFromErrorPage()

        try await allowNavigation(in: controller, to: "https://example.com/page", type: .other, isMainFrame: true)
        XCTAssertEqual(userContentController.userScriptFrameScope, .mainFrameOnly)
        XCTAssertEqual(controller.terminationReloadMonitor.pendingAttempt?.mode, .mainFrameOnly)
        controller.webView(controller.webView, didCommit: nil)
        let status = try protectionStatusJSON(of: controller)
        XCTAssertEqual(status["userScriptsMainFrameOnly"] as? Bool, true, "The dashboard leaves out the tracker blocking sentence itself")
        XCTAssertEqual(status["allowlisted"] as? Bool, true)
    }

    func testWhenAPageWithUserScriptsInTheMainFrameOnlyIsTerminatedAgainThenItsReloadKeepsThem() async throws {
        let (controller, userContentController) = try await makeReducedReloadTabViewController()
        defer { controller.prepareForDataClearing() }
        try await loadLimitedPage(.mainFrameOnly, in: controller)

        controller.beginTerminationReload(.init(recovery: .immediate, mode: .normal, termination: .first))
        try await allowNavigation(in: controller, to: "https://example.com/page", type: .backForward, isMainFrame: true)
        XCTAssertEqual(userContentController.userScriptFrameScope, .mainFrameOnly)
        XCTAssertEqual(controller.terminationReloadMonitor.pendingAttempt, .init(recovery: .immediate, mode: .mainFrameOnly, termination: .first))
        controller.beginTerminationReload(.init(recovery: .deferred, mode: .reduced, termination: .second))
        try await allowNavigation(in: controller, to: "https://example.com/page", type: .backForward, isMainFrame: true)
        XCTAssertEqual(userContentController.userScriptFrameScope, .mainFrameOnly)
        XCTAssertEqual(controller.terminationReloadMonitor.pendingAttempt, .init(recovery: .deferred, mode: .mainFrameOnly, termination: .second))
    }

    func testWhenUserScriptsRunInTheMainFrameOnlyThenThePrivacyDashboardSaysSoAndKeepsTheToggleUntilTheTabLeavesThePage() async throws {
        let (controller, _) = try await makeReducedReloadTabViewController()
        defer { controller.prepareForDataClearing() }
        let reducedReloadStatus = try protectionStatusJSON(of: controller)
        XCTAssertEqual(reducedReloadStatus["userScriptsMainFrameOnly"] as? Bool, false)

        try await loadLimitedPage(.mainFrameOnly, in: controller)

        let mainFrameOnlyStatus = try protectionStatusJSON(of: controller)
        XCTAssertEqual(mainFrameOnlyStatus["userScriptsMainFrameOnly"] as? Bool, true)
        XCTAssertEqual(mainFrameOnlyStatus["allowlisted"] as? Bool, false)
        XCTAssertEqual(mainFrameOnlyStatus["unprotectedTemporary"] as? Bool, false)
        XCTAssertEqual(mainFrameOnlyStatus["denylisted"] as? Bool, false)
        try await allowNavigation(in: controller, to: "https://example.com/other", type: .linkActivated, isMainFrame: true)
        XCTAssertEqual(try protectionStatusJSON(of: controller)["userScriptsMainFrameOnly"] as? Bool, true,
                       "The limited page stays displayed until the next page commits")
        controller.webView(controller.webView, didCommit: nil)
        XCTAssertEqual(try protectionStatusJSON(of: controller)["userScriptsMainFrameOnly"] as? Bool, false)
    }

    func testWhenTheTabGoesBackToAPageLoadedWithUserScriptsInTheMainFrameOnlyThenItsNewLoadGetsAllUserScriptsWithoutTheDashboardNote() async throws {
        let (controller, userContentController) = try await makeReducedReloadTabViewController()
        defer { controller.prepareForDataClearing() }
        let page = try XCTUnwrap(URL(string: "https://example.com/page"))
        let other = try XCTUnwrap(URL(string: "https://example.com/other"))
        let webView = try XCTUnwrap(controller.webView as? MockWebView)
        try await loadLimitedPage(.mainFrameOnly, in: controller)
        XCTAssertEqual(controller.privacyInfo?.protectionStatus.userScriptsMainFrameOnly, true)

        try await allowNavigation(in: controller, to: other.absoluteString, type: .linkActivated, isMainFrame: true)
        webView.setCurrentURL(other)
        controller.webView(controller.webView, didCommit: nil)
        try await allowNavigation(in: controller, to: page.absoluteString, type: .backForward, isMainFrame: true)
        XCTAssertEqual(userContentController.userScriptFrameScope, .allFrames)
        webView.setCurrentURL(page)
        controller.webView(controller.webView, didCommit: nil)

        XCTAssertEqual(controller.privacyInfo?.protectionStatus.userScriptsMainFrameOnly, false)
    }

    func testWhenAPageAfterTheReducedReloadOpensATabThenTheNewTabRunsUserScriptsInAllFrames() async throws {
        let (opener, openerUserContentController) = try await makeReducedReloadTabViewController()
        defer { opener.prepareForDataClearing() }
        let manager = try makeManagerWithLoadedCurrentTab()
        // WebKit passes window.open a copy of the opener's configuration, which keeps the opener's user content controller.
        let openerConfiguration = opener.webView.configuration
        XCTAssertTrue(openerConfiguration.userContentController === openerUserContentController)

        let popup = manager.addURLRequest(nil, with: openerConfiguration, inheritedAttribution: nil, inBackground: true)

        let popupUserContentController = try XCTUnwrap(popup.webView.configuration.userContentController as? UserContentController)
        XCTAssertFalse(popupUserContentController === openerUserContentController)
        XCTAssertEqual(popupUserContentController.userScriptFrameScope, .allFrames)
        XCTAssertEqual(popup.userScriptScope.committed, .allFrames)
        XCTAssertEqual(openerUserContentController.userScriptFrameScope, .essentialInSubframes)
    }

    func testWhenAPageCrashesWithUserScriptsInTheMainFrameOnlyThenTheErrorPageReloadsWithAllUserScripts() async throws {
        let (controller, userContentController) = try await makeReducedReloadTabViewController()
        defer { controller.prepareForDataClearing() }
        try await loadLimitedPage(.mainFrameOnly, in: controller)

        controller.showTabTerminationErrorPage(recovery: .immediate, termination: .thirdOrLater)
        XCTAssertEqual(controller.errorHeader.text, UserText.tabTerminationErrorPageTitle)
        controller.onErrorPagePrimaryAction()
        try await allowNavigation(in: controller, to: "https://example.com/page", type: .other, isMainFrame: true)

        XCTAssertEqual(userContentController.userScriptFrameScope, .allFrames)
    }

    func testWhenANormalTerminationReloadFollowsTheReducedReloadThenWebKitsBackForwardReloadKeepsUserScriptsInAllFrames() async throws {
        let (controller, userContentController) = try await makeReducedReloadTabViewController()
        defer { controller.prepareForDataClearing() }

        controller.beginTerminationReload(.init(recovery: .immediate, mode: .normal, termination: .first))
        try await allowNavigation(in: controller, to: "https://example.com/page", type: .backForward, isMainFrame: true)

        XCTAssertEqual(userContentController.userScriptFrameScope, .allFrames)
        XCTAssertEqual(controller.terminationReloadMonitor.pendingAttempt?.mode, .normal)
    }

    private func protectionStatusJSON(of controller: TabViewController) throws -> [String: Any] {
        let data = try JSONEncoder().encode(controller.makeProtectionStatus(for: "example.com"))
        return try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
    }

    private let thresholdTwo = #"{"terminationCount": 2}"#

    /// A tab on https://example.com/page with content blocking assets installed, right after a reduced termination reload.
    private func makeReducedReloadTabViewController(
        pixelFiring: any PixelKitFiring = PixelKitMock(),
        featureFlagger: FeatureFlagger = MockFeatureFlagger(enabledFeatureFlags: [.tabTerminationReducedReload]),
        isSiteProtected: Bool = true
    ) async throws -> (TabViewController, UserContentController) {
        let assets = PassthroughSubject<ContentBlockingUpdating.NewContent, Never>()
        let link = Link(title: "example", url: try XCTUnwrap(URL(string: "https://example.com/page")))
        let controller = TabViewController.fake(customWebView: { MockWebView(frame: .zero, configuration: $0) },
                                                featureFlagger: featureFlagger,
                                                contentBlockingAssetsPublisher: assets.eraseToAnyPublisher(),
                                                link: link,
                                                pixelFiring: pixelFiring)
        controller.specialErrorPageNavigationHandler.delegate = nil
        let privacyConfig = try XCTUnwrap(controller.privacyConfigurationManager.privacyConfig as? PrivacyConfigurationMock)
        if isSiteProtected {
            privacyConfig.protectedDomains = ["example.com"]
        } else {
            privacyConfig.userUnprotected = ["example.com"]
        }
        let userContentController = try XCTUnwrap(controller.webView.configuration.userContentController as? UserContentController)
        try await installContentBlockingAssets(assets, in: userContentController)
        // The mock web view loads nothing, so set the page the reduced reload is for; commits keep it.
        try XCTUnwrap(controller.webView as? MockWebView).setCurrentURL(link.url)
        controller.url = link.url
        controller.beginTerminationReload(.init(recovery: .immediate, mode: .reduced, termination: .second))
        // WebKit reloads a terminated page as back/forward to it.
        try await allowNavigation(in: controller, to: "https://example.com/page", type: .backForward, isMainFrame: true)
        controller.webView(controller.webView, didCommit: nil)
        XCTAssertEqual(userContentController.userScriptFrameScope, .essentialInSubframes)
        return (controller, userContentController)
    }

    /// Reloads the tab's page with `frameScope` and commits it.
    private func loadLimitedPage(_ frameScope: UserContentController.UserScriptFrameScope, in controller: TabViewController) async throws {
        controller.limitNextReload(to: frameScope)
        try await allowNavigation(in: controller, to: "https://example.com/page", type: .reload, isMainFrame: true)
        controller.webView(controller.webView, didCommit: nil)
    }

    private func installUnprotectedSitesUpdate(in controller: TabViewController, _ userContentController: UserContentController) async throws {
        let userScripts = try XCTUnwrap(userContentController.contentBlockingAssets?.userScripts)
        let tdsKey = DefaultContentBlockerRulesListsSource.Constants.trackerDataSetRulesListName
        let updateEvent = ContentBlockerRulesManager.UpdateEvent(rules: [], changes: [tdsKey: .unprotectedSites], completionTokens: [])
        controller.userContentController(userContentController,
                                         didInstallContentRuleLists: [:],
                                         userScripts: userScripts,
                                         updateEvent: updateEvent)
    }

    /// The policy decision of the termination reload a `TabManager` test starts. Its web view waits for content blocking.
    private func allowReload(in controller: TabViewController, type: WKNavigationType = .backForward) {
        allowMainFrameNavigation(in: controller, type: type, to: controller.url?.absoluteString ?? "")
    }

    private func allowMainFrameNavigation(in controller: TabViewController, type: WKNavigationType, to urlString: String) {
        let scope = controller.userScriptScope
        scope.navigationAllowed(decision: scope.beginDecision(),
                                type: type,
                                isSameDocument: false,
                                targetItem: controller.webView.backForwardList.currentItem,
                                url: URL(string: urlString))
    }

    private func installContentBlockingAssets(_ assets: PassthroughSubject<ContentBlockingUpdating.NewContent, Never>,
                                              in userContentController: UserContentController) async throws {
        let installed = expectation(description: "Content blocking assets installed")
        let subscription = userContentController.$contentBlockingAssets.compactMap { $0 }.first().sink { _ in installed.fulfill() }
        defer { subscription.cancel() }
        assets.send(.init(rulesUpdate: .init(rules: [], changes: [:], completionTokens: []),
                          sourceProvider: DefaultScriptSourceProvider(dependencies: .makeMock()),
                          duckAiNativeStorageHandler: nil,
                          segmentSkipPreferences: SegmentSkipPreferences(store: InMemoryKeyValueStore())))
        await fulfillment(of: [installed], timeout: 10)
    }

    private func allowNavigation(in controller: TabViewController,
                                 to urlString: String,
                                 type: WKNavigationType,
                                 isMainFrame: Bool) async throws {
        let request = URLRequest(url: try XCTUnwrap(URL(string: urlString)))
        let policy = try await decidePolicy(in: controller, for: request, type: type, isMainFrame: isMainFrame)
        XCTAssertEqual(policy?.rawValue, WKNavigationActionPolicy.allow.rawValue, urlString)
    }

    private func decidePolicy(in controller: TabViewController,
                              for request: URLRequest,
                              type: WKNavigationType,
                              isMainFrame: Bool) async throws -> WKNavigationActionPolicy? {
        let host = try XCTUnwrap(request.url?.host)
        let frame = WKFrameInfo.mock(isMainFrame: isMainFrame, securityOriginHost: host, request: request)
        let action = MockNavigationAction(request: request, navigationType: type, targetFrame: frame)
        let decided = expectation(description: "Navigation policy decided")
        var policy: WKNavigationActionPolicy?
        controller.webView(controller.webView, decidePolicyFor: action) {
            policy = $0
            decided.fulfill()
        }
        await fulfillment(of: [decided], timeout: 5)
        return policy
    }

    private func makeManagerForTerminations(featureFlagger: MockFeatureFlagger,
                                            settings: String,
                                            isSiteProtected: Bool = true) throws -> (TabManager, TabViewController) {
        let url = try XCTUnwrap(URL(string: "https://example.com"))
        let tabsModel = TabsModel(desktop: false)
        tabsModel.insert(tab: Tab(link: Link(title: "example", url: url)), placement: .atEnd, selectNewTab: true)
        let config = PrivacyConfigurationMock()
        config.subfeatureSettings = [iOSBrowserConfigSubfeature.tabTerminationErrorPage.rawValue: settings]
        config.protectedDomains = isSiteProtected ? ["example.com"] : []
        let privacyConfigurationManager = PrivacyConfigurationManagerMock()
        privacyConfigurationManager.privacyConfig = config
        let manager = try makeManager(tabsModel,
                                      featureFlagger: featureFlagger,
                                      privacyConfigurationManager: privacyConfigurationManager)
        let controller = try XCTUnwrap(manager.current(createIfNeeded: true))
        controller.url = url
        return (manager, controller)
    }

    func testWhenCurrentTabTerminatesInBackgroundThenItReloadsOnceAfterBecomingActive() throws {
        let detector = MockTabTerminationErrorPageDetector(action: .reload)
        let tabsModel = TabsModel(desktop: false)
        tabsModel.insert(
            tab: Tab(link: Link(title: "example", url: URL(string: "https://example.com")!)),
            placement: .atEnd,
            selectNewTab: true)
        let manager = try makeManager(
            tabsModel,
            tabTerminationErrorPageDetector: detector)
        let controller = try XCTUnwrap(manager.current(createIfNeeded: true))

        manager.invalidateCache(forController: controller, reloadCurrent: false)

        XCTAssertTrue(detector.checkedTabIDs.isEmpty)

        NotificationCenter.default.post(name: UIApplication.didBecomeActiveNotification, object: nil)
        NotificationCenter.default.post(name: UIApplication.didBecomeActiveNotification, object: nil)

        XCTAssertEqual(detector.checkedTabIDs, [controller.tabModel.uid])
    }

    func testWhenCurrentTabTerminatesInBackgroundAndIsNoLongerCurrentThenItIsEvictedAfterBecomingActive() throws {
        let tabs = (0..<2).map {
            Tab(link: Link(title: "tab-\($0)", url: URL(string: "https://example.com/\($0)")!))
        }
        let tabsModel = TabsModel(tabs: tabs, desktop: false)
        let cacheDelegate = MockTabControllerCacheDelegate()
        let manager = try makeManager(tabsModel)
        manager.cacheDelegate = cacheDelegate
        let controller = try XCTUnwrap(manager.current(createIfNeeded: true))

        manager.invalidateCache(forController: controller, reloadCurrent: false)
        _ = manager.select(tabs[1])
        NotificationCenter.default.post(name: UIApplication.didBecomeActiveNotification, object: nil)

        XCTAssertNil(manager.controller(for: tabs[0]))
        XCTAssertEqual(cacheDelegate.evictionReasons, [.webContentProcessTermination])
    }

    func testWhenControllerPendingTerminationRecoveryIsRemovedThenItDoesNotReloadAfterBecomingActive() throws {
        let detector = MockTabTerminationErrorPageDetector(action: .reload)
        let tab = Tab(link: Link(title: "example", url: URL(string: "https://example.com")!))
        let tabsModel = TabsModel(tabs: [tab], desktop: false)
        let manager = try makeManager(
            tabsModel,
            tabTerminationErrorPageDetector: detector)
        let controller = try XCTUnwrap(manager.current(createIfNeeded: true))

        manager.invalidateCache(forController: controller, reloadCurrent: false)
        manager.remove(tab: tab)
        NotificationCenter.default.post(name: UIApplication.didBecomeActiveNotification, object: nil)

        XCTAssertTrue(detector.checkedTabIDs.isEmpty)
    }

    func testWhenCurrentTabTerminatesInBackgroundThenTerminationThresholdIsCheckedAfterBecomingActive() throws {
        let detector = MockTabTerminationErrorPageDetector(action: .errorPage)
        let tabsModel = TabsModel(desktop: false)
        tabsModel.insert(
            tab: Tab(link: Link(title: "example", url: URL(string: "https://example.com")!)),
            placement: .atEnd,
            selectNewTab: true)
        let manager = try makeManager(
            tabsModel,
            tabTerminationErrorPageDetector: detector)
        let controller = try XCTUnwrap(manager.current(createIfNeeded: true))
        controller.url = URL(string: "https://example.com")!

        manager.invalidateCache(forController: controller, reloadCurrent: false)

        XCTAssertTrue(detector.checkedTabIDs.isEmpty)
        XCTAssertTrue(controller.error.isHidden)
        XCTAssertFalse(try XCTUnwrap(controller.makeBreakageAdditionalInfo()).isAfterTabTermination)

        NotificationCenter.default.post(name: UIApplication.didBecomeActiveNotification, object: nil)

        XCTAssertEqual(detector.checkedTabIDs, [controller.tabModel.uid])
        XCTAssertFalse(controller.error.isHidden)
        XCTAssertTrue(try XCTUnwrap(controller.makeBreakageAdditionalInfo()).isAfterTabTermination)
    }

    func testKeptNewTabPageRestoresPersistedFireTargetOnlyOnColdStart() throws {
        let fireTab = Tab(link: Link(title: "Private page", url: URL(string: "https://example.com")!), fireTab: true)
        let data = try NSKeyedArchiver.archivedData(withRootObject: [Tab(), Tab(), fireTab], requiringSecureCoding: false)
        let restored = try XCTUnwrap(NSKeyedUnarchiver.unarchiveTopLevelObjectWithData(data) as? [Tab])
        let store = MockKeyValueStore()
        LastActiveTabStore(store: store).recordActiveTab(uid: fireTab.uid)
        let manager = try makeManager(TabsModel(tabs: [restored[0], restored[1]], currentIndex: 1, desktop: false),
                                      fireModel: TabsModel(tabs: [restored[2]], desktop: false, mode: .fire),
                                      featureFlagger: MockFeatureFlagger(enabledFeatureFlags: [.fireMode]))
        let eligibility = MockIdleReturnEligibilityManager()
        eligibility.isFeatureAvailableResult = true
        eligibility.isEligibleForNTPAfterIdleResult = true
        let builder = EscapeHatchModelBuilder(
            previewsSource: MockTabPreviewsSource(),
            tabManager: manager,
            lastActiveTabStore: LastActiveTabStore(store: store),
            idleReturnEligibilityManager: eligibility,
            afterInactivityOptionAdapter: AfterInactivityOptionAdapter(initialOption: .newTab, keyValueStore: MockKeyValueFileStore()),
            lastTabShortcutAdapter: LastTabShortcutAdapter(keyValueStore: MockKeyValueFileStore()),
            instrumentation: DefaultNTPAfterIdleInstrumentation(eligibilityManager: eligibility, firePixel: { _ in }))
        let router = EscapeHatchRouterStub()

        XCTAssertNil(builder.makeAfterIdleHatchForKeptNewTabPage(isFirstForeground: false, router: router))
        let hatch = try XCTUnwrap(builder.makeAfterIdleHatchForKeptNewTabPage(isFirstForeground: true, router: router))

        XCTAssertTrue(hatch.targetTab === restored[2])
        XCTAssertEqual(hatch.tabType, .fire)
        XCTAssertEqual(hatch.title, UserText.escapeHatchFireTabTitle)
        XCTAssertTrue(hatch.isReturnToTabCardVisible)
        XCTAssertTrue(manager.currentTabsModel.currentTab === restored[1])
        XCTAssertEqual(manager.currentTabsModel.count, 2)
        XCTAssertEqual(manager.currentBrowsingMode, .normal)
        XCTAssertFalse(restored[1].openedAfterIdle)
    }

    private final class EscapeHatchRouterStub: EscapeHatchActionRouter {
        func escapeHatchDidRequestSwitch(to tab: Tab) {}
        func escapeHatchDidRequestClose(_ tab: Tab) {}
        func escapeHatchDidRequestBurnWithConfirmation(_ tab: Tab, sourceRect: CGRect) {}
        func escapeHatchDidRequestBurnImmediately(_ tab: Tab) {}
        func escapeHatchDidRequestTabSwitcher() {}
        func escapeHatchDidRequestAfterInactivitySettings() {}
    }

    /// The escape hatch and the Duck.ai onboarding remove tabs through these two overloads and rely on the
    /// controller's release to end the CPM wait when they do not report the close themselves.
    @available(iOS 18.4, *)
    func testWhenATabIsRemovedThenTheCPMMonitorStopsWaitingForIt() async throws {
        // A tab reports its close to the CPM monitor only where web extensions run.
        guard #available(iOS 18.4, *) else { throw XCTSkip("CPM tab close reporting needs iOS 18.4") }
        let tabs = (0..<3).map {
            Tab(link: Link(title: "tab-\($0)", url: URL(string: "https://example.com/\($0)")!))
        }
        let model = TabsModel(tabs: tabs, desktop: false)
        let manager = try makeManager(model)
        let monitor = CapturingCPMMonitor()
        let extensionManager = MockWebExtensionManaging()
        extensionManager.cpmMessagingHealthMonitor = monitor
        manager.setWebExtensionManager(extensionManager)
        _ = manager.current(createIfNeeded: true)
        _ = manager.select(tabs[1])
        _ = manager.select(tabs[2])
        _ = manager.select(tabs[0])

        manager.remove(tab: tabs[1], in: model)
        manager.remove(tab: tabs[2], clearTabHistory: false)

        let expected = Set([tabs[1].uid, tabs[2].uid])
        for _ in 0..<40 where Set(monitor.closedTabIdentifiers) != expected {
            try await Task.sleep(nanoseconds: 50_000_000)
        }
        XCTAssertEqual(Set(monitor.closedTabIdentifiers), expected)
        XCTAssertFalse(monitor.closedTabIdentifiers.contains(tabs[0].uid))
    }

    func makeManager(_ model: TabsModel,
                     fireModel: TabsModel? = nil,
                     previewsSource: TabPreviewsSource = MockTabPreviewsSource(),
                     historyManager: MockHistoryManager = MockHistoryManager(),
                     featureFlagger: MockFeatureFlagger = MockFeatureFlagger(),
                     launchSourceManager: LaunchSourceManaging = MockLaunchSourceManager(),
                     normalStore: ThrowingKeyValueStoring? = nil,
                     tabTerminationErrorPageDetector: (any TabTerminationErrorPageDetecting)? = nil,
                     privacyConfigurationManager: PrivacyConfigurationManaging = MockPrivacyConfigurationManager(),
                     applicationState: (@MainActor () -> UIApplication.State)? = nil,
                     isPad: Bool = false,
                     clearAppSwitcherSnapshots: @escaping @MainActor () async -> Void = {}) throws -> TabManager {
        FireModeCapability.resolve(using: featureFlagger)
        let normalStore = try normalStore ?? MockKeyValueFileStore(throwOnInit: nil)
        let tabsPersistence = TabsModelPersistence(normalStore: normalStore,
                                                   fireStore: MockKeyValueFileStore(),
                                                   legacyStore: MockKeyValueStore())
        let fireModel = fireModel ?? TabsModel(tabs: [], desktop: false, mode: .fire)
        let modelProvider = TabsModelProvider(normalTabsModel: model, fireModeTabsModel: fireModel, persistence: tabsPersistence)
        return TabManager(tabsModelProvider: modelProvider,
                          previewsSource: previewsSource,
                          interactionStateSource: TabInteractionStateDiskSource(),
                          privacyConfigurationManager: privacyConfigurationManager,
                          bookmarksDatabase: MockBookmarksDatabase.make(prepareFolderStructure: false),
                          historyManager: historyManager,
                          syncService: MockDDGSyncing(),
                          userScriptsDependencies: DefaultScriptSourceProvider.Dependencies.makeMock(),
                          contentBlockingAssetsPublisher: PassthroughSubject<ContentBlockingUpdating.NewContent, Never>().eraseToAnyPublisher(),
                          subscriptionDataReporter: MockSubscriptionDataReporter(),
                          contextualOnboardingPresenter: ContextualOnboardingPresenterMock(),
                          contextualOnboardingLogic: ContextualOnboardingLogicMock(),
                          onboardingPixelReporter: OnboardingPixelReporterMock(),
                          featureFlagger: featureFlagger,
                          contentScopeExperimentManager: MockContentScopeExperimentManager(),
                          appSettings: AppSettingsMock(),
                          textZoomCoordinatorProvider: MockTextZoomCoordinatorProvider(),
                          autoconsentManagementProvider: MockAutoconsentManagementProvider(),
                          websiteDataManager: MockWebsiteDataManager(),
                          fireproofing: MockFireproofing(),
                          favicons: Favicons(),
                          maliciousSiteProtectionManager: MockMaliciousSiteProtectionManager(),
                          maliciousSiteProtectionPreferencesManager: MockMaliciousSiteProtectionPreferencesManager(),
                          featureDiscovery: MockFeatureDiscovery(),
                          keyValueStore: MockKeyValueFileStore(),
                          daxDialogsManager: MockDaxDialogsManager(),
                          aiChatSettings: MockAIChatSettingsProvider(),
                          productSurfaceTelemetry: MockProductSurfaceTelemetry(),
                          privacyStats: MockPrivacyStats(),
                          voiceSearchHelper: MockVoiceSearchHelper(),
                          launchSourceManager: launchSourceManager,
                          darkReaderFeatureSettings: MockDarkReaderFeatureSettings(),
                          usageContextProvider: UsageContextProvider(),
                          adBlockingAvailability: StubAdBlockingAvailability(),
                          eventHub: StubEventHub(),
                          tabTerminationErrorPageDetector: tabTerminationErrorPageDetector,
                          applicationState: applicationState,
                          isPad: isPad,
                          clearAppSwitcherSnapshots: clearAppSwitcherSnapshots)
    }

    private func makePrivacyConfigurationManager(settings: String) -> MockPrivacyConfigurationManager {
        let config = MockPrivacyConfiguration()
        config.subfeatureSettings = settings
        let manager = MockPrivacyConfigurationManager()
        manager.privacyConfig = config
        return manager
    }

}

@MainActor
private final class InitialPromptRetryWebView: WKWebView {
    var currentURL: URL?
    private(set) var reloadCount = 0

    override var url: URL? { currentURL }

    override func load(_ request: URLRequest) -> WKNavigation? {
        nil
    }

    override func reload() -> WKNavigation? {
        reloadCount += 1
        return nil
    }
}

/// Counts `set` calls so tests can assert how many disk writes actually landed.
private final class CountingThrowingKeyValueStore: ThrowingKeyValueStoring, @unchecked Sendable {
    private(set) var setCount = 0
    private(set) var storedValue: Any?
    private let lock = NSLock()

    func object(forKey defaultName: String) throws -> Any? {
        lock.lock()
        defer { lock.unlock() }
        return storedValue
    }

    func set(_ value: Any?, forKey defaultName: String) throws {
        lock.lock()
        setCount += 1
        storedValue = value
        lock.unlock()
    }

    func removeObject(forKey defaultName: String) throws {
        lock.lock()
        storedValue = nil
        lock.unlock()
    }
}

@available(iOS 18.4, *)
private final class CapturingCPMMonitor: CPMMessagingHealthMonitoring, @unchecked Sendable {
    private(set) var closedTabIdentifiers: [String] = []

    @MainActor
    func handle(_ event: CPMMessagingHealthEvent) {
        guard case .tabClosed(let tabIdentifier) = event else { return }
        closedTabIdentifiers.append(tabIdentifier)
    }
}

@MainActor
private final class MockTabControllerCacheDelegate: TabControllerCacheDelegate {
    private(set) var evictionReasons = [TabControllerCacheEvictionReason]()

    func tabManager(_ tabManager: TabManager, didCreateController controller: TabViewController) {}

    func tabManager(_ tabManager: TabManager,
                    didEvictController controller: TabViewController,
                    reason: TabControllerCacheEvictionReason) {
        evictionReasons.append(reason)
    }
}

private final class MockTabTerminationErrorPageDetector: TabTerminationErrorPageDetecting {

    var action: TabTerminationRecoveryAction
    var terminationCount = 1
    private(set) var checkedTabIDs: [String] = []
    private(set) var removedTabIDs: [String] = []

    init(action: TabTerminationRecoveryAction) {
        self.action = action
    }

    func recordTermination(forTabID tabID: String) -> TabTerminationRecovery {
        checkedTabIDs.append(tabID)
        return TabTerminationRecovery(action: action, terminationCount: terminationCount)
    }

    func removeHistory(forTabID tabID: String) {
        removedTabIDs.append(tabID)
    }
}
