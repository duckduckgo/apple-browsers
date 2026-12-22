//
//  FireDialogViewModelTests.swift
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

import Common
import FeatureFlags_macOS
import FoundationExtensions
import History
import HistoryView
@_spi(Testing) import Persistence
@_spi(Testing) import PixelKit
import PrivacyConfig
import SharedTestUtilities
import WebKit
import XCTest

@testable import DuckDuckGo_Privacy_Browser

final class FireDialogViewModelTests: XCTestCase {

    private var historyCoordinator: HistoryCoordinatingMock!
    private var tabCollectionVM: TabCollectionViewModel!
    private var onboardingContextualDialogsManager: CapturingContextualOnboardingStateUpdater!
    private var fireproofDomains: FireproofDomains!
    private var fire: Fire!
    private var fireViewModel: FireViewModel!
    private var fireCoordinator: FireCoordinator!
    private var windowControllersManager: WindowControllersManagerMock!
    private var dataClearingPreferences: DataClearingPreferences!
    private var aiChatHistoryCleaner: MockAIChatHistoryCleaner!
    private var pixelFiringMock: PixelKitMock!
    private var schemeHandler: TestSchemeHandler!

    private var fireDialogViewResponse: FireDialogView.Response!

    /// Keeps the made history entries alive, because `Visit` refers to its history entry weakly.
    ///
    /// An entry that the test does not hold is deallocated at once, and its visit then looks like
    /// a visit of an already burned tab, which is not what most of the tests here set up.
    private var historyEntries: [HistoryEntry] = []

    @MainActor
    override func setUp() {
        schemeHandler = TestSchemeHandler()
        fireproofDomains = FireproofDomains(store: FireproofDomainsStoreMock(), tld: TLD())
        historyCoordinator = HistoryCoordinatingMock()
        windowControllersManager = WindowControllersManagerMock()
        aiChatHistoryCleaner = MockAIChatHistoryCleaner()
        pixelFiringMock = PixelKitMock()
        let manager = WebCacheManagerMock()
        let permissionManager = PermissionManagerMock()
        let faviconManager = FaviconManagerMock()
        let featureFlagger = MockFeatureFlagger()

        dataClearingPreferences = DataClearingPreferences(fireproofDomains: fireproofDomains,
                                                          faviconManager: faviconManager,
                                                          windowControllersManager: windowControllersManager,
                                                          featureFlagger: featureFlagger,
                                                          aiChatHistoryCleaner: aiChatHistoryCleaner)

        fire = Fire(cacheManager: manager,
                    historyCoordinating: historyCoordinator,
                    permissionManager: permissionManager,
                    windowControllersManager: windowControllersManager,
                    faviconManagement: faviconManager,
                    tld: TLD(),
                    isAppActiveProvider: { true })

        fireViewModel = FireViewModel(fire: fire)

        tabCollectionVM = TabCollectionViewModel(isPopup: false)
        onboardingContextualDialogsManager = CapturingContextualOnboardingStateUpdater()
        fireCoordinator = FireCoordinator(tld: TLD(),
                                          featureFlagger: featureFlagger,
                                          historyCoordinating: historyCoordinator,
                                          visualizeFireAnimationDecider: nil,
                                          onboardingContextualDialogsManager: { [unowned self] in self.onboardingContextualDialogsManager },
                                          fireproofDomains: MockFireproofDomains(),
                                          faviconManagement: FaviconManagerMock(),
                                          windowControllersManager: windowControllersManager,
                                          dataClearingPreferences: Application.appDelegate.dataClearingPreferences,
                                          pixelFiring: nil,
                                          historyProvider: MockHistoryViewDataProvider(),
                                          fireViewModel: fireViewModel,
                                          tabViewModelGetter: { [tabCollectionVM] _ in
            tabCollectionVM
        },
                                          fireDialogViewFactory: { [unowned self] config in
            return TestPresenter { [unowned self] _, completion in
                config.onConfirm(self.fireDialogViewResponse)
                completion?()
            }
        })
    }

    override func tearDown() {
        schemeHandler = nil
        fire = nil
        fireViewModel = nil
        windowControllersManager = nil
        fireCoordinator = nil
        onboardingContextualDialogsManager = nil
        fireproofDomains = nil
        fireDialogViewResponse = nil
        tabCollectionVM = nil
        historyCoordinator = nil
        aiChatHistoryCleaner = nil
        dataClearingPreferences = nil
        pixelFiringMock = nil
        historyEntries = []
    }

    @MainActor func testOnBurn_OnboardingContextualDialogsManagerFireButtonUsedCalled() {
        // Scenario: Pressing Fire triggers onboarding context hook.
        // Action: Call burn() on the view model.
        // Expectation: Only fireButtonUsed is recorded; no other onboarding actions occur.

        // Add a tab so there's something to burn
        let tab = makeTab(url: .duckDuckGo)
        tabCollectionVM.append(tab: tab)

        let vm = makeViewModel(with: tabCollectionVM)
        XCTAssertNil(onboardingContextualDialogsManager.updatedForTab)
        XCTAssertFalse(onboardingContextualDialogsManager.gotItPressedCalled)
        XCTAssertFalse(onboardingContextualDialogsManager.fireButtonUsedCalled)
        registerMainWindow(with: tabCollectionVM)
        defer { windowControllersManager.mainWindowControllers = [] }

        // Validate openNewWindow NOT called (window is kept open by inserting new tab)
        let openNewWindowExp = XCTestExpectation(description: "openNewWindow should not be called")
        openNewWindowExp.isInverted = true
        windowControllersManager.onOpenNewWindow = { _ in
            openNewWindowExp.fulfill()
        }

        // When
        let result = FireDialogResult(clearingOption: vm.clearingOption,
                                      includeHistory: vm.includeHistory,
                                      includeTabsAndWindows: vm.includeTabsAndWindows,
                                      includeCookiesAndSiteData: vm.includeCookiesAndSiteData,
                                      includeChatHistory: vm.includeChatHistory)

        fireDialogViewResponse = .burn(options: result)

        let window = MockWindow()
        let presentExpectation = XCTestExpectation(description: "presentFireDialog completed")
        Task {
            _ = await fireCoordinator.presentFireDialog(mode: .fireButton, in: window)
            presentExpectation.fulfill()
        }

        // Then
        wait(for: [presentExpectation], timeout: 5.0)
        XCTAssertNil(onboardingContextualDialogsManager.updatedForTab)
        XCTAssertFalse(onboardingContextualDialogsManager.gotItPressedCalled)
        XCTAssertTrue(onboardingContextualDialogsManager.fireButtonUsedCalled)

        // Verify window still exists with a new tab (window was kept open)
        XCTAssertEqual(windowControllersManager.mainWindowControllers.count, 1, "Window should be kept open")
        XCTAssertEqual(tabCollectionVM.tabs.count, 1, "Should have 1 new tab after burning")

        wait(for: [openNewWindowExp], timeout: 0.5)
    }

    @MainActor func testOnBurn_WhenAppIsNotActive_DoesNotOpenNewWindow() {
        // Scenario: App is not active (e.g., in background)
        // Action: Burn with all options enabled (which would normally close windows)
        // Expectation: openNewWindow should NOT be called when app is inactive

        // Create Fire with isActiveProvider returning false
        let manager = WebCacheManagerMock()
        let permissionManager = PermissionManagerMock()
        let faviconManager = FaviconManagerMock()
        let inactiveFire = Fire(cacheManager: manager,
                                historyCoordinating: historyCoordinator,
                                permissionManager: permissionManager,
                                windowControllersManager: windowControllersManager,
                                faviconManagement: faviconManager,
                                tld: TLD(),
                                isAppActiveProvider: { false })  // App is NOT active
        registerMainWindow(with: tabCollectionVM)
        defer { windowControllersManager.mainWindowControllers = [] }

        let inactiveFireViewModel = FireViewModel(fire: inactiveFire)

        let openNewWindowExp = XCTestExpectation(description: "openNewWindow should NOT be called when app inactive")
        openNewWindowExp.isInverted = true
        windowControllersManager.onOpenNewWindow = { _ in
            openNewWindowExp.fulfill()
        }

        let result = FireDialogResult(clearingOption: .allData,
                                      includeHistory: true,
                                      includeTabsAndWindows: true,
                                      includeCookiesAndSiteData: true,
                                      includeChatHistory: false)

        fireDialogViewResponse = .burn(options: result)

        // Use the inactive fire coordinator
        let inactiveFireCoordinator = FireCoordinator(tld: TLD(),
                                                      featureFlagger: MockFeatureFlagger(),
                                                      historyCoordinating: historyCoordinator,
                                                      visualizeFireAnimationDecider: nil,
                                                      onboardingContextualDialogsManager: { [unowned self] in self.onboardingContextualDialogsManager },
                                                      fireproofDomains: MockFireproofDomains(),
                                                      faviconManagement: FaviconManagerMock(),
                                                      windowControllersManager: windowControllersManager,
                                                      dataClearingPreferences: Application.appDelegate.dataClearingPreferences,
                                                      pixelFiring: nil,
                                                      historyProvider: MockHistoryViewDataProvider(),
                                                      fireViewModel: inactiveFireViewModel,
                                                      tabViewModelGetter: { [tabCollectionVM] _ in tabCollectionVM },
                                                      fireDialogViewFactory: { [unowned self] config in
            return TestPresenter { [unowned self] _, completion in
                config.onConfirm(self.fireDialogViewResponse)
                completion?()
            }
        })

        let window = MockWindow()
        let presentExpectation = XCTestExpectation(description: "presentFireDialog completed")
        Task {
            _ = await inactiveFireCoordinator.presentFireDialog(mode: .fireButton, in: window)
            presentExpectation.fulfill()
        }

        wait(for: [presentExpectation], timeout: 5.0)

        // Validate openNewWindow was NOT called
        wait(for: [openNewWindowExp], timeout: 0.5)
    }

    @MainActor func testBurn_WithIncludeHistoryFalse_DoesNotCallBurnHistory() {
        // Scenario: User disables history clearing, tabs close enabled.
        // Action: Burn with includeHistory=false, includeTabsAndWindows=true.
        // Expectation: No history API is invoked; tabs are closed; window stays open with new tab.

        // Add tabs to burn
        let tab1 = makeTab(url: .duckDuckGo)
        let tab2 = makeTab(url: URL(string: "https://example.com")!)
        tabCollectionVM.append(tab: tab1)
        tabCollectionVM.append(tab: tab2)

        let manager = WebCacheManagerMock()
        let permissionManager = PermissionManagerMock()
        let faviconManager = FaviconManagerMock()
        let fire = Fire(cacheManager: manager,
                        historyCoordinating: historyCoordinator,
                        permissionManager: permissionManager,
                        windowControllersManager: windowControllersManager,
                        faviconManagement: faviconManager,
                        tld: TLD(),
                        isAppActiveProvider: { true })
        registerMainWindow(with: tabCollectionVM)
        defer { windowControllersManager.mainWindowControllers = [] }

        let viewModel = FireDialogViewModel(
            fireViewModel: .init(fire: fire),
            tabCollectionViewModel: tabCollectionVM,
            historyCoordinating: historyCoordinator,
            aiChatHistoryCleaner: aiChatHistoryCleaner,
            fireproofDomains: FireproofDomains(store: FireproofDomainsStoreMock(), tld: TLD()),
            faviconManagement: faviconManager,
            featureFlagger: MockFeatureFlagger(),
            tld: TLD(),
            windowControllersManager: windowControllersManager,
            dataClearingPreferences: dataClearingPreferences,
            pixelFiring: pixelFiringMock
        )

        // Validate openNewWindow NOT called (window is kept open with new tab)
        let openNewWindowExp = XCTestExpectation(description: "openNewWindow should not be called")
        openNewWindowExp.isInverted = true
        windowControllersManager.onOpenNewWindow = { _ in
            openNewWindowExp.fulfill()
        }

        viewModel.clearingOption = .allData
        viewModel.includeHistory = false
        viewModel.includeTabsAndWindows = true
        let result2 = FireDialogResult(clearingOption: viewModel.clearingOption,
                                       includeHistory: viewModel.includeHistory,
                                       includeTabsAndWindows: viewModel.includeTabsAndWindows,
                                       includeCookiesAndSiteData: viewModel.includeCookiesAndSiteData,
                                       includeChatHistory: viewModel.includeChatHistory)

        let handleExpectation = XCTestExpectation(description: "handleDialogResult completed")
        Task {
            let task = handle(viewModel, result2)
            await task.value
            handleExpectation.fulfill()
        }

        wait(for: [handleExpectation], timeout: 5)
        withExtendedLifetime(tabCollectionVM) {}

        XCTAssertFalse(historyCoordinator.burnAllCalled)
        XCTAssertFalse(historyCoordinator.burnVisitsCalled)
        XCTAssertFalse(historyCoordinator.burnDomainsCalled)

        // Verify window still exists with new tab
        XCTAssertEqual(windowControllersManager.mainWindowControllers.count, 1, "Window should be kept open")
        XCTAssertEqual(tabCollectionVM.tabs.count, 1, "Should have 1 new tab after burning")

        wait(for: [openNewWindowExp], timeout: 0.5)
    }

    @MainActor func testClearingOption_UpdatesSelectableAndFireproofed() {
        // Scenario: Changing scope updates sections.
        // Action: Set clearingOption to .currentWindow.
        // Expectation: Selectable first, fireproofed second; no crashes during refresh.
        // simulate local history domains
        let exampleTab = makeTab(url: .duckDuckGo)
        tabCollectionVM.append(tab: exampleTab)
        tabCollectionVM.select(at: .unpinned(1))

        let faviconManager = FaviconManagerMock()
        let fire = Fire(historyCoordinating: historyCoordinator,
                        windowControllersManager: windowControllersManager,
                        faviconManagement: faviconManager,
                        tld: TLD(),
                        isAppActiveProvider: { true })
        registerMainWindow(with: tabCollectionVM)
        defer { windowControllersManager.mainWindowControllers = [] }

        let fireproofDomains = FireproofDomains(store: FireproofDomainsStoreMock(), tld: TLD())
        fireproofDomains.add(domain: URL.duckduckgoDomain)

        let viewModel = FireDialogViewModel(
            fireViewModel: .init(fire: fire),
            tabCollectionViewModel: tabCollectionVM,
            historyCoordinating: historyCoordinator,
            aiChatHistoryCleaner: aiChatHistoryCleaner,
            fireproofDomains: fireproofDomains,
            faviconManagement: faviconManager,
            featureFlagger: MockFeatureFlagger(),
            tld: TLD(),
            windowControllersManager: windowControllersManager,
            dataClearingPreferences: dataClearingPreferences,
            pixelFiring: pixelFiringMock
        )

        viewModel.clearingOption = .currentWindow

        // Ensure data sources update without crashing and sections are consistent
        XCTAssertEqual(viewModel.selectableSectionIndex, 0)
        XCTAssertEqual(viewModel.fireproofedSectionIndex, 1)
    }

    @MainActor func testBurn_CurrentTab_WithIncludeHistoryTrue_BurnVisitsCalled() {
        // Scenario: Current Tab scope with history enabled and tabs close enabled.
        // Action: Burn with includeHistory=true and includeTabsAndWindows=true.
        // Expectation: burnVisits is called; current tab is closed; window stays open with new tab.
        // Ensure selected tab exists
        let exampleTab = makeTab(url: .duckDuckGo)
        tabCollectionVM.append(tab: exampleTab)
        tabCollectionVM.select(at: .unpinned(1))

        let fire = Fire(historyCoordinating: historyCoordinator,
                        windowControllersManager: windowControllersManager,
                        faviconManagement: FaviconManagerMock(),
                        tld: TLD(),
                        isAppActiveProvider: { true })
        registerMainWindow(with: tabCollectionVM)
        defer { windowControllersManager.mainWindowControllers = [] }

        let vm = FireDialogViewModel(
            fireViewModel: .init(fire: fire),
            tabCollectionViewModel: tabCollectionVM,
            historyCoordinating: historyCoordinator,
            aiChatHistoryCleaner: aiChatHistoryCleaner,
            fireproofDomains: FireproofDomains(store: FireproofDomainsStoreMock(), tld: TLD()),
            faviconManagement: FaviconManagerMock(),
            featureFlagger: MockFeatureFlagger(),
            tld: TLD(),
            windowControllersManager: windowControllersManager,
            dataClearingPreferences: dataClearingPreferences,
            pixelFiring: pixelFiringMock
        )
        vm.clearingOption = .currentTab

        // Set up expectations
        let exp = expectation(description: "burnVisits called")
        historyCoordinator.onBurnVisits = { exp.fulfill() }
        historyCoordinator.onBurnAll = { XCTFail("onBurnAll should not be called when expecting onBurnVisits") }
        historyCoordinator.onBurnDomains = { XCTFail("onBurnDomains should not be called when expecting onBurnVisits") }

        // Validate openNewWindow NOT called (window is kept open with new tab)
        let openNewWindowExp = XCTestExpectation(description: "openNewWindow should not be called")
        openNewWindowExp.isInverted = true
        windowControllersManager.onOpenNewWindow = { _ in
            openNewWindowExp.fulfill()
        }

        vm.includeHistory = true
        vm.includeTabsAndWindows = true
        let r1 = FireDialogResult(clearingOption: vm.clearingOption,
                                  includeHistory: vm.includeHistory,
                                  includeTabsAndWindows: vm.includeTabsAndWindows,
                                  includeCookiesAndSiteData: vm.includeCookiesAndSiteData,
                                  includeChatHistory: vm.includeChatHistory)
        _=handle(vm, r1)
        wait(for: [exp], timeout: 5)
        wait(for: [openNewWindowExp], timeout: 0.5)

        // Verify window still exists and old tab was removed, new tab was inserted
        XCTAssertEqual(windowControllersManager.mainWindowControllers.count, 1, "Window should be kept open")
        XCTAssertEqual(tabCollectionVM.tabs.count, 1, "Should have 1 new tab after burning (old tab removed)")
        XCTAssert(tabCollectionVM.tabs.first?.content.isExternalUrl != true || tabCollectionVM.tabs.first?.content.urlForWebView != .duckDuckGo, "New tab should not be the old burned tab")
    }

    @MainActor func testBurn_CurrentWindow_WithIncludeHistoryTrue_BurnVisitsCalled() {
        // Scenario: Current Window scope with history and tabs close enabled.
        // Action: Burn with includeHistory=true and includeTabsAndWindows=true.
        // Expectation: burnVisits is called; all tabs in window are removed; new tab is inserted; window stays open.
        // Add multiple tabs to populate local history structure
        let exampleTab1 = makeTab(url: .duckDuckGo)
        tabCollectionVM.append(tab: exampleTab1)
        let exampleTab2 = makeTab(url: URL(string: "https://example.com")!)
        tabCollectionVM.append(tab: exampleTab2)
        tabCollectionVM.select(at: .unpinned(1))

        let fire = Fire(historyCoordinating: historyCoordinator,
                        windowControllersManager: windowControllersManager,
                        faviconManagement: FaviconManagerMock(),
                        tld: TLD(),
                        isAppActiveProvider: { true })
        registerMainWindow(with: tabCollectionVM)
        defer { windowControllersManager.mainWindowControllers = [] }

        let vm = FireDialogViewModel(
            fireViewModel: .init(fire: fire),
            tabCollectionViewModel: tabCollectionVM,
            historyCoordinating: historyCoordinator,
            aiChatHistoryCleaner: aiChatHistoryCleaner,
            fireproofDomains: FireproofDomains(store: FireproofDomainsStoreMock(), tld: TLD()),
            faviconManagement: FaviconManagerMock(),
            featureFlagger: MockFeatureFlagger(),
            tld: TLD(),
            windowControllersManager: windowControllersManager,
            dataClearingPreferences: dataClearingPreferences,
            pixelFiring: pixelFiringMock
        )
        vm.clearingOption = .currentWindow

        // Set up expectations
        let exp = expectation(description: "burnVisits called")
        historyCoordinator.onBurnVisits = { exp.fulfill() }
        historyCoordinator.onBurnAll = { XCTFail("onBurnAll should not be called when expecting onBurnVisits") }
        historyCoordinator.onBurnDomains = { XCTFail("onBurnDomains should not be called when expecting onBurnVisits") }

        // Validate openNewWindow NOT called (window is kept open with new tab)
        let openNewWindowExp = XCTestExpectation(description: "openNewWindow should not be called")
        openNewWindowExp.isInverted = true
        windowControllersManager.onOpenNewWindow = { _ in
            openNewWindowExp.fulfill()
        }

        vm.includeHistory = true
        vm.includeTabsAndWindows = true
        let r2 = FireDialogResult(clearingOption: vm.clearingOption,
                                  includeHistory: vm.includeHistory,
                                  includeTabsAndWindows: vm.includeTabsAndWindows,
                                  includeCookiesAndSiteData: vm.includeCookiesAndSiteData,
                                  includeChatHistory: vm.includeChatHistory)
        _=handle(vm, r2)
        wait(for: [exp], timeout: 5)
        wait(for: [openNewWindowExp], timeout: 0.5)

        // Verify window still exists and all old tabs were removed, new tab was inserted
        XCTAssertEqual(windowControllersManager.mainWindowControllers.count, 1, "Window should be kept open")
        XCTAssertEqual(tabCollectionVM.tabs.count, 1, "Should have 1 new tab after burning (all old tabs removed)")
        // Verify the new tab is not one of the old tabs
        let newTabURL = tabCollectionVM.tabs.first?.content.urlForWebView
        XCTAssertNotEqual(newTabURL, .duckDuckGo, "New tab should not be the old burned tab 1")
        XCTAssertNotEqual(newTabURL, URL(string: "https://example.com")!, "New tab should not be the old burned tab 2")
    }

    @MainActor func testBurn_CurrentTab_WithIncludeHistoryTrue_AndDoNotCloseTabs_BurnVisitsCalled() {
        // Scenario: Current Tab, keep tabs open.
        // Action: Burn with includeTabsAndWindows=false.
        // Expectation: burnVisits still occurs; no tab/window closure required.

        // Ensure selected tab exists
        let exampleTab = makeTab(url: .duckDuckGo)
        tabCollectionVM.append(tab: exampleTab)
        tabCollectionVM.select(at: .unpinned(1))
        let fire = Fire(historyCoordinating: historyCoordinator,
                        windowControllersManager: windowControllersManager,
                        faviconManagement: FaviconManagerMock(),
                        tld: TLD(),
                        isAppActiveProvider: { true })
        registerMainWindow(with: tabCollectionVM)
        defer { windowControllersManager.mainWindowControllers = [] }

        let vm = FireDialogViewModel(
            fireViewModel: .init(fire: fire),
            tabCollectionViewModel: tabCollectionVM,
            historyCoordinating: historyCoordinator,
            aiChatHistoryCleaner: aiChatHistoryCleaner,
            fireproofDomains: FireproofDomains(store: FireproofDomainsStoreMock(), tld: TLD()),
            faviconManagement: FaviconManagerMock(),
            featureFlagger: MockFeatureFlagger(),
            tld: TLD(),
            windowControllersManager: windowControllersManager,
            dataClearingPreferences: dataClearingPreferences,
            pixelFiring: pixelFiringMock
        )
        vm.clearingOption = .currentTab

        // Set up expectations
        let exp = expectation(description: "burnVisits called")
        historyCoordinator.onBurnVisits = { exp.fulfill() }
        historyCoordinator.onBurnAll = { XCTFail("onBurnAll should not be called when expecting onBurnVisits") }
        historyCoordinator.onBurnDomains = { XCTFail("onBurnDomains should not be called when expecting onBurnVisits") }

        // Validate openNewWindow not called (tabs/windows not being closed)
        let openNewWindowExp = XCTestExpectation(description: "openNewWindow should not be called")
        // openNewWindow should not be called even with isAppActiveProvider: { true } when no Tabs closing performed
        openNewWindowExp.isInverted = true
        windowControllersManager.onOpenNewWindow = { _ in
            openNewWindowExp.fulfill()
        }

        vm.includeHistory = true
        vm.includeTabsAndWindows = false
        let r3 = FireDialogResult(clearingOption: vm.clearingOption,
                                  includeHistory: vm.includeHistory,
                                  includeTabsAndWindows: vm.includeTabsAndWindows,
                                  includeCookiesAndSiteData: vm.includeCookiesAndSiteData,
                                  includeChatHistory: vm.includeChatHistory)
        _=handle(vm, r3)
        wait(for: [exp], timeout: 5)
        wait(for: [openNewWindowExp], timeout: 0.5)
    }

    @MainActor func testBurn_CurrentWindow_WithIncludeHistoryTrue_AndDoNotCloseTabs_BurnVisitsCalled() {
        // Scenario: Current Window, keep tabs open.
        // Action: Burn with includeTabsAndWindows=false.
        // Expectation: burnVisits occurs; no other burn callbacks fire.
        let fire = Fire(historyCoordinating: historyCoordinator,
                        windowControllersManager: windowControllersManager,
                        faviconManagement: FaviconManagerMock(),
                        tld: TLD(),
                        isAppActiveProvider: { true })
        registerMainWindow(with: tabCollectionVM)
        defer { windowControllersManager.mainWindowControllers = [] }

        let vm = FireDialogViewModel(
            fireViewModel: .init(fire: fire),
            tabCollectionViewModel: tabCollectionVM,
            historyCoordinating: historyCoordinator,
            aiChatHistoryCleaner: aiChatHistoryCleaner,
            fireproofDomains: FireproofDomains(store: FireproofDomainsStoreMock(), tld: TLD()),
            faviconManagement: FaviconManagerMock(),
            featureFlagger: MockFeatureFlagger(),
            tld: TLD(),
            windowControllersManager: windowControllersManager,
            dataClearingPreferences: dataClearingPreferences,
            pixelFiring: pixelFiringMock
        )
        vm.clearingOption = .currentWindow

        // Set up expectations
        let exp = expectation(description: "burnVisits called")
        historyCoordinator.onBurnVisits = { exp.fulfill() }
        historyCoordinator.onBurnAll = { XCTFail("onBurnAll should not be called when expecting onBurnVisits") }
        historyCoordinator.onBurnDomains = { XCTFail("onBurnDomains should not be called when expecting onBurnVisits") }

        // Validate openNewWindow not called (tabs/windows not being closed)
        let openNewWindowExp = XCTestExpectation(description: "openNewWindow should not be called")
        openNewWindowExp.isInverted = true
        windowControllersManager.onOpenNewWindow = { _ in
            openNewWindowExp.fulfill()
        }

        vm.includeHistory = true
        vm.includeTabsAndWindows = false
        let r4 = FireDialogResult(clearingOption: vm.clearingOption,
                                  includeHistory: vm.includeHistory,
                                  includeTabsAndWindows: vm.includeTabsAndWindows,
                                  includeCookiesAndSiteData: vm.includeCookiesAndSiteData,
                                  includeChatHistory: vm.includeChatHistory)
        _=handle(vm, r4)
        wait(for: [exp], timeout: 5)
        wait(for: [openNewWindowExp], timeout: 0.5)
    }

    @MainActor func testBurn_AllData_WithIncludeHistoryTrue_AndDoNotCloseWindows_BurnAllCalled() {
        // Scenario: All Data scope, keep windows open.
        // Action: Burn with includeTabsAndWindows=false.
        // Expectation: burnAll is called; no visits/domains burns.
        let fire = Fire(historyCoordinating: historyCoordinator,
                        windowControllersManager: windowControllersManager,
                        faviconManagement: FaviconManagerMock(),
                        tld: TLD(),
                        isAppActiveProvider: { true })
        registerMainWindow(with: tabCollectionVM)
        defer { windowControllersManager.mainWindowControllers = [] }

        let vm = FireDialogViewModel(
            fireViewModel: .init(fire: fire),
            tabCollectionViewModel: tabCollectionVM,
            historyCoordinating: historyCoordinator,
            aiChatHistoryCleaner: aiChatHistoryCleaner,
            fireproofDomains: FireproofDomains(store: FireproofDomainsStoreMock(), tld: TLD()),
            faviconManagement: FaviconManagerMock(),
            featureFlagger: MockFeatureFlagger(),
            tld: TLD(),
            windowControllersManager: windowControllersManager,
            dataClearingPreferences: dataClearingPreferences,
            pixelFiring: pixelFiringMock
        )
        vm.clearingOption = .allData

        // Set up expectations
        let exp = expectation(description: "burnAll called")
        historyCoordinator.onBurnAll = { exp.fulfill() }
        historyCoordinator.onBurnVisits = { XCTFail("onBurnVisits should not be called when expecting onBurnAll") }
        historyCoordinator.onBurnDomains = { XCTFail("onBurnDomains should not be called when expecting onBurnAll") }

        // Validate openNewWindow not called (tabs/windows not being closed)
        let openNewWindowExp = XCTestExpectation(description: "openNewWindow should not be called")
        openNewWindowExp.isInverted = true
        windowControllersManager.onOpenNewWindow = { _ in
            openNewWindowExp.fulfill()
        }

        vm.includeHistory = true
        vm.includeTabsAndWindows = false
        let r5 = FireDialogResult(clearingOption: vm.clearingOption,
                                  includeHistory: vm.includeHistory,
                                  includeTabsAndWindows: vm.includeTabsAndWindows,
                                  includeCookiesAndSiteData: vm.includeCookiesAndSiteData,
                                  includeChatHistory: vm.includeChatHistory)
        _=handle(vm, r5)
        wait(for: [exp], timeout: 5)
        wait(for: [openNewWindowExp], timeout: 0.5)
    }

    @MainActor func testBurn_AllData_WithIncludeHistoryTrue_BurnAllCalled() {
        // Scenario: All Data scope with full clearing, window exists.
        // Action: Burn with includeHistory=true, includeTabsAndWindows=true.
        // Expectation: burnAll is called; window stays open with new tab inserted.

        // Add tabs to burn
        let tab1 = makeTab(url: .duckDuckGo)
        let tab2 = makeTab(url: URL(string: "https://example.com")!)
        tabCollectionVM.append(tab: tab1)
        tabCollectionVM.append(tab: tab2)

        let fire = Fire(historyCoordinating: historyCoordinator,
                        windowControllersManager: windowControllersManager,
                        faviconManagement: FaviconManagerMock(),
                        tld: TLD(),
                        isAppActiveProvider: { true })
        registerMainWindow(with: tabCollectionVM)
        defer { windowControllersManager.mainWindowControllers = [] }

        let vm = FireDialogViewModel(
            fireViewModel: .init(fire: fire),
            tabCollectionViewModel: tabCollectionVM,
            historyCoordinating: historyCoordinator,
            aiChatHistoryCleaner: aiChatHistoryCleaner,
            fireproofDomains: FireproofDomains(store: FireproofDomainsStoreMock(), tld: TLD()),
            faviconManagement: FaviconManagerMock(),
            featureFlagger: MockFeatureFlagger(),
            tld: TLD(),
            windowControllersManager: windowControllersManager,
            dataClearingPreferences: dataClearingPreferences,
            pixelFiring: pixelFiringMock
        )
        vm.clearingOption = .allData

        // Set up expectations
        let exp = expectation(description: "burnAll called")
        historyCoordinator.onBurnAll = { exp.fulfill() }
        historyCoordinator.onBurnVisits = { XCTFail("onBurnVisits should not be called when expecting onBurnAll") }
        historyCoordinator.onBurnDomains = { XCTFail("onBurnDomains should not be called when expecting onBurnAll") }

        // Validate openNewWindow NOT called (window is kept open with new tab)
        let openNewWindowExp = XCTestExpectation(description: "openNewWindow should not be called")
        openNewWindowExp.isInverted = true
        windowControllersManager.onOpenNewWindow = { _ in
            openNewWindowExp.fulfill()
        }

        vm.includeHistory = true
        vm.includeTabsAndWindows = true
        let r6 = FireDialogResult(clearingOption: vm.clearingOption,
                                  includeHistory: vm.includeHistory,
                                  includeTabsAndWindows: vm.includeTabsAndWindows,
                                  includeCookiesAndSiteData: vm.includeCookiesAndSiteData,
                                  includeChatHistory: vm.includeChatHistory)
        _=handle(vm, r6)
        wait(for: [exp], timeout: 5)
        wait(for: [openNewWindowExp], timeout: 0.5)

        // Verify window still exists with new tab
        XCTAssertEqual(windowControllersManager.mainWindowControllers.count, 1, "Window should be kept open")
        XCTAssertEqual(tabCollectionVM.tabs.count, 1, "Should have 1 new tab after burning all")
    }

    @MainActor func testBurn_CurrentTab_WithCookiesToggleOff_BurnVisitsCalled() {
        // Scenario: Current Tab, cookies/site data excluded, tab close enabled.
        // Action: Burn with includeCookiesAndSiteData=false, includeTabsAndWindows=true.
        // Expectation: burnVisits is called; tab is closed; window stays open with new tab.
        let exampleTab = makeTab(url: .duckDuckGo)
        tabCollectionVM.append(tab: exampleTab)
        tabCollectionVM.select(at: .unpinned(1))
        let fire = Fire(historyCoordinating: historyCoordinator,
                        windowControllersManager: windowControllersManager,
                        faviconManagement: FaviconManagerMock(),
                        tld: TLD(),
                        isAppActiveProvider: { true })
        registerMainWindow(with: tabCollectionVM)
        defer { windowControllersManager.mainWindowControllers = [] }

        let vm = FireDialogViewModel(
            fireViewModel: .init(fire: fire),
            tabCollectionViewModel: tabCollectionVM,
            historyCoordinating: historyCoordinator,
            aiChatHistoryCleaner: aiChatHistoryCleaner,
            fireproofDomains: FireproofDomains(store: FireproofDomainsStoreMock(), tld: TLD()),
            faviconManagement: FaviconManagerMock(),
            featureFlagger: MockFeatureFlagger(),
            tld: TLD(),
            windowControllersManager: windowControllersManager,
            dataClearingPreferences: dataClearingPreferences,
            pixelFiring: pixelFiringMock
        )
        vm.clearingOption = .currentTab

        // Set up expectations
        let exp = expectation(description: "burnVisits called")
        historyCoordinator.onBurnVisits = { exp.fulfill() }
        historyCoordinator.onBurnAll = { XCTFail("onBurnAll should not be called when expecting onBurnVisits") }
        historyCoordinator.onBurnDomains = { XCTFail("onBurnDomains should not be called when expecting onBurnVisits") }

        // Validate openNewWindow NOT called (window is kept open with new tab)
        let openNewWindowExp = XCTestExpectation(description: "openNewWindow should not be called")
        openNewWindowExp.isInverted = true
        windowControllersManager.onOpenNewWindow = { _ in
            openNewWindowExp.fulfill()
        }

        vm.includeHistory = true
        vm.includeTabsAndWindows = true
        vm.includeCookiesAndSiteData = false
        let r7 = FireDialogResult(clearingOption: vm.clearingOption,
                                  includeHistory: vm.includeHistory,
                                  includeTabsAndWindows: vm.includeTabsAndWindows,
                                  includeCookiesAndSiteData: vm.includeCookiesAndSiteData,
                                  includeChatHistory: vm.includeChatHistory)
        _=handle(vm, r7)
        wait(for: [exp], timeout: 5)
        wait(for: [openNewWindowExp], timeout: 0.5)

        // Verify window still exists with new tab
        XCTAssertEqual(windowControllersManager.mainWindowControllers.count, 1, "Window should be kept open")
        XCTAssertEqual(tabCollectionVM.tabs.count, 1, "Should have 1 new tab after burning")
    }

    @MainActor func testBurn_CurrentWindow_WithCookiesToggleOff_BurnVisitsCalled() {
        // Scenario: Current Window, cookies/site data excluded, tabs close enabled.
        // Action: Burn with includeCookiesAndSiteData=false, includeTabsAndWindows=true.
        // Expectation: burnVisits is called; all window tabs are closed; window stays open with new tab.
        let exampleTab1 = makeTab(url: .duckDuckGo)
        let exampleTab2 = makeTab(url: URL(string: "https://example.com")!)
        tabCollectionVM.append(tab: exampleTab1)
        tabCollectionVM.append(tab: exampleTab2)
        tabCollectionVM.select(at: .unpinned(1))

        let fire = Fire(historyCoordinating: historyCoordinator,
                        windowControllersManager: windowControllersManager,
                        faviconManagement: FaviconManagerMock(),
                        tld: TLD(),
                        isAppActiveProvider: { true })
        registerMainWindow(with: tabCollectionVM)
        defer { windowControllersManager.mainWindowControllers = [] }

        let vm = FireDialogViewModel(
            fireViewModel: .init(fire: fire),
            tabCollectionViewModel: tabCollectionVM,
            historyCoordinating: historyCoordinator,
            aiChatHistoryCleaner: aiChatHistoryCleaner,
            fireproofDomains: FireproofDomains(store: FireproofDomainsStoreMock(), tld: TLD()),
            faviconManagement: FaviconManagerMock(),
            featureFlagger: MockFeatureFlagger(),
            tld: TLD(),
            windowControllersManager: windowControllersManager,
            dataClearingPreferences: dataClearingPreferences,
            pixelFiring: pixelFiringMock
        )
        vm.clearingOption = .currentWindow

        // Set up expectations
        let exp = expectation(description: "burnVisits called")
        historyCoordinator.onBurnVisits = { exp.fulfill() }
        historyCoordinator.onBurnAll = { XCTFail("onBurnAll should not be called when expecting onBurnVisits") }
        historyCoordinator.onBurnDomains = { XCTFail("onBurnDomains should not be called when expecting onBurnVisits") }

        // Validate openNewWindow NOT called (window is kept open with new tab)
        let openNewWindowExp = XCTestExpectation(description: "openNewWindow should not be called")
        openNewWindowExp.isInverted = true
        windowControllersManager.onOpenNewWindow = { _ in
            openNewWindowExp.fulfill()
        }

        vm.includeHistory = true
        vm.includeTabsAndWindows = true
        vm.includeCookiesAndSiteData = false
        let r8 = FireDialogResult(clearingOption: vm.clearingOption,
                                  includeHistory: vm.includeHistory,
                                  includeTabsAndWindows: vm.includeTabsAndWindows,
                                  includeCookiesAndSiteData: vm.includeCookiesAndSiteData,
                                  includeChatHistory: vm.includeChatHistory)
        _=handle(vm, r8)
        wait(for: [exp], timeout: 5)
        wait(for: [openNewWindowExp], timeout: 0.5)

        // Verify window still exists with new tab
        XCTAssertEqual(windowControllersManager.mainWindowControllers.count, 1, "Window should be kept open")
        XCTAssertEqual(tabCollectionVM.tabs.count, 1, "Should have 1 new tab after burning")
    }

    @MainActor func testBurn_AllData_WithCookiesToggleOff_BurnAllCalled() {
        // Scenario: All Data, cookies/site data excluded, window exists, tabs close enabled.
        // Action: Burn with includeCookiesAndSiteData=false, includeTabsAndWindows=true.
        // Expectation: burnAll is called; window stays open with new tab inserted.

        // Add tabs to burn
        let tab1 = makeTab(url: .duckDuckGo)
        let tab2 = makeTab(url: URL(string: "https://example.com")!)
        tabCollectionVM.append(tab: tab1)
        tabCollectionVM.append(tab: tab2)

        let fire = Fire(historyCoordinating: historyCoordinator,
                        windowControllersManager: windowControllersManager,
                        faviconManagement: FaviconManagerMock(),
                        tld: TLD(),
                        isAppActiveProvider: { true })
        registerMainWindow(with: tabCollectionVM)
        defer { windowControllersManager.mainWindowControllers = [] }

        let vm = FireDialogViewModel(
            fireViewModel: .init(fire: fire),
            tabCollectionViewModel: tabCollectionVM,
            historyCoordinating: historyCoordinator,
            aiChatHistoryCleaner: aiChatHistoryCleaner,
            fireproofDomains: FireproofDomains(store: FireproofDomainsStoreMock(), tld: TLD()),
            faviconManagement: FaviconManagerMock(),
            featureFlagger: MockFeatureFlagger(),
            tld: TLD(),
            windowControllersManager: windowControllersManager,
            dataClearingPreferences: dataClearingPreferences,
            pixelFiring: pixelFiringMock
        )
        vm.clearingOption = .allData

        // Set up expectations
        let exp = expectation(description: "burnAll called")
        historyCoordinator.onBurnAll = { exp.fulfill() }
        historyCoordinator.onBurnVisits = { XCTFail("onBurnVisits should not be called when expecting onBurnAll") }
        historyCoordinator.onBurnDomains = { XCTFail("onBurnDomains should not be called when expecting onBurnAll") }

        // Validate openNewWindow NOT called (window is kept open with new tab)
        let openNewWindowExp = XCTestExpectation(description: "openNewWindow should not be called")
        openNewWindowExp.isInverted = true
        windowControllersManager.onOpenNewWindow = { _ in
            openNewWindowExp.fulfill()
        }

        // includeCookiesAndSiteData: false forces switch path (.allData, false)
        vm.includeHistory = true
        vm.includeTabsAndWindows = true
        vm.includeCookiesAndSiteData = false
        let r9 = FireDialogResult(clearingOption: vm.clearingOption,
                                  includeHistory: vm.includeHistory,
                                  includeTabsAndWindows: vm.includeTabsAndWindows,
                                  includeCookiesAndSiteData: vm.includeCookiesAndSiteData,
                                  includeChatHistory: vm.includeChatHistory)
        _=handle(vm, r9)
        wait(for: [exp], timeout: 5)
        wait(for: [openNewWindowExp], timeout: 0.5)

        // Verify window still exists with new tab
        XCTAssertEqual(windowControllersManager.mainWindowControllers.count, 1, "Window should be kept open")
        XCTAssertEqual(tabCollectionVM.tabs.count, 1, "Should have 1 new tab after burning all")
    }

    @MainActor func testBurn_CurrentTab_WithIncludeHistoryFalse_DoesNotBurnHistory() {
        // Scenario: Current Tab but history disabled, tabs close enabled.
        // Action: Burn with includeHistory=false, includeTabsAndWindows=true.
        // Expectation: No history clearing occurs; tab is closed; window stays open with new tab.
        let exampleTab = makeTab(url: .duckDuckGo)
        tabCollectionVM.append(tab: exampleTab)
        tabCollectionVM.select(at: .unpinned(1))

        let fire = Fire(historyCoordinating: historyCoordinator,
                        windowControllersManager: windowControllersManager,
                        faviconManagement: FaviconManagerMock(),
                        tld: TLD(),
                        isAppActiveProvider: { true })
        registerMainWindow(with: tabCollectionVM)
        defer { windowControllersManager.mainWindowControllers = [] }

        let vm = FireDialogViewModel(
            fireViewModel: .init(fire: fire),
            tabCollectionViewModel: tabCollectionVM,
            historyCoordinating: historyCoordinator,
            aiChatHistoryCleaner: aiChatHistoryCleaner,
            fireproofDomains: FireproofDomains(store: FireproofDomainsStoreMock(), tld: TLD()),
            faviconManagement: FaviconManagerMock(),
            featureFlagger: MockFeatureFlagger(),
            tld: TLD(),
            windowControllersManager: windowControllersManager,
            dataClearingPreferences: dataClearingPreferences,
            pixelFiring: pixelFiringMock
        )

        // Validate openNewWindow NOT called (window is kept open with new tab)
        let openNewWindowExp = XCTestExpectation(description: "openNewWindow should not be called")
        openNewWindowExp.isInverted = true
        windowControllersManager.onOpenNewWindow = { _ in
            openNewWindowExp.fulfill()
        }

        vm.clearingOption = .currentTab
        vm.includeHistory = false
        vm.includeTabsAndWindows = true
        let result = FireDialogResult(clearingOption: vm.clearingOption,
                                      includeHistory: vm.includeHistory,
                                      includeTabsAndWindows: vm.includeTabsAndWindows,
                                      includeCookiesAndSiteData: vm.includeCookiesAndSiteData,
                                      includeChatHistory: vm.includeChatHistory)

        let handleExpectation = XCTestExpectation(description: "handleDialogResult completed")
        Task {
            let task = handle(vm, result)
            await task.value
            handleExpectation.fulfill()
        }

        wait(for: [handleExpectation], timeout: 5)
        withExtendedLifetime(tabCollectionVM) {}

        XCTAssertFalse(historyCoordinator.burnAllCalled)
        XCTAssertFalse(historyCoordinator.burnVisitsCalled)
        XCTAssertFalse(historyCoordinator.burnDomainsCalled)

        // Verify window still exists with new tab
        XCTAssertEqual(windowControllersManager.mainWindowControllers.count, 1, "Window should be kept open")
        XCTAssertEqual(tabCollectionVM.tabs.count, 1, "Should have 1 new tab after burning")

        wait(for: [openNewWindowExp], timeout: 0.5)
    }

    @MainActor func testBurn_CurrentWindow_WithIncludeHistoryFalse_DoesNotBurnHistory() {
        // Scenario: Current Window but history disabled, tabs close enabled.
        // Action: Burn with includeHistory=false, includeTabsAndWindows=true.
        // Expectation: No history clearing occurs; all window tabs are closed; window stays open with new tab.
        let exampleTab1 = makeTab(url: .duckDuckGo)
        let exampleTab2 = makeTab(url: URL(string: "https://example.com")!)
        tabCollectionVM.append(tab: exampleTab1)
        tabCollectionVM.append(tab: exampleTab2)
        tabCollectionVM.select(at: .unpinned(1))

        let fire = Fire(historyCoordinating: historyCoordinator,
                        windowControllersManager: windowControllersManager,
                        faviconManagement: FaviconManagerMock(),
                        tld: TLD(),
                        isAppActiveProvider: { true })
        registerMainWindow(with: tabCollectionVM)
        defer { windowControllersManager.mainWindowControllers = [] }

        let vm = FireDialogViewModel(
            fireViewModel: .init(fire: fire),
            tabCollectionViewModel: tabCollectionVM,
            historyCoordinating: historyCoordinator,
            aiChatHistoryCleaner: aiChatHistoryCleaner,
            fireproofDomains: FireproofDomains(store: FireproofDomainsStoreMock(), tld: TLD()),
            faviconManagement: FaviconManagerMock(),
            featureFlagger: MockFeatureFlagger(),
            tld: TLD(),
            windowControllersManager: windowControllersManager,
            dataClearingPreferences: dataClearingPreferences,
            pixelFiring: pixelFiringMock
        )

        // Validate openNewWindow NOT called (window is kept open with new tab)
        let openNewWindowExp = XCTestExpectation(description: "openNewWindow should not be called")
        openNewWindowExp.isInverted = true
        windowControllersManager.onOpenNewWindow = { _ in
            openNewWindowExp.fulfill()
        }

        vm.clearingOption = .currentWindow
        vm.includeHistory = false
        vm.includeTabsAndWindows = true
        let resultB = FireDialogResult(clearingOption: vm.clearingOption,
                                       includeHistory: vm.includeHistory,
                                       includeTabsAndWindows: vm.includeTabsAndWindows,
                                       includeCookiesAndSiteData: vm.includeCookiesAndSiteData,
                                       includeChatHistory: vm.includeChatHistory)

        let handleExpectation = XCTestExpectation(description: "handleDialogResult completed")
        Task {
            let task = handle(vm, resultB)
            await task.value
            handleExpectation.fulfill()
        }

        wait(for: [handleExpectation], timeout: 5)
        withExtendedLifetime(tabCollectionVM) {}

        XCTAssertFalse(historyCoordinator.burnAllCalled)
        XCTAssertFalse(historyCoordinator.burnVisitsCalled)
        XCTAssertFalse(historyCoordinator.burnDomainsCalled)

        // Verify window still exists with new tab
        XCTAssertEqual(windowControllersManager.mainWindowControllers.count, 1, "Window should be kept open")
        XCTAssertEqual(tabCollectionVM.tabs.count, 1, "Should have 1 new tab after burning")

        wait(for: [openNewWindowExp], timeout: 0.5)
    }

    @MainActor func testUpdateItems_InitialAndOnChange_UpdatesHistoryVisitsAndSelection() {
        // Scenario: Items update on init and when scope changes.
        // Action: Initialize with .allData, then change to .currentWindow.
        // Expectations: history count reflects visits; cookiesSitesCount uses visitedDomains; selection stays valid when empty.

        // Two different domains to exercise BrowsingHistory.visitedDomains(tld:)
        let entry1 = HistoryEntry(identifier: UUID(), url: URL(string: "https://duckduckgo.com")!, failedToLoad: false, numberOfTotalVisits: 1, lastVisit: Date(), visits: [], numberOfTrackersBlocked: 0, blockedTrackingEntities: [], trackersFound: false)
        let entry2 = HistoryEntry(identifier: UUID(), url: URL(string: "https://example.com")!, failedToLoad: false, numberOfTotalVisits: 1, lastVisit: Date(), visits: [], numberOfTrackersBlocked: 0, blockedTrackingEntities: [], trackersFound: false)
        historyCoordinator.history = [entry1, entry2]
        historyCoordinator.allHistoryVisits = [
            Visit(date: Date(), identifier: nil, historyEntry: entry1),
            Visit(date: Date(), identifier: nil, historyEntry: entry2)
        ]
        let fire = Fire(historyCoordinating: historyCoordinator,
                        windowControllersManager: windowControllersManager,
                        faviconManagement: FaviconManagerMock(),
                        tld: TLD(),
                        isAppActiveProvider: { true })
        registerMainWindow(with: tabCollectionVM)
        defer { windowControllersManager.mainWindowControllers = [] }

        let vm = FireDialogViewModel(
            fireViewModel: .init(fire: fire),
            tabCollectionViewModel: tabCollectionVM,
            historyCoordinating: historyCoordinator,
            aiChatHistoryCleaner: aiChatHistoryCleaner,
            fireproofDomains: FireproofDomains(store: FireproofDomainsStoreMock(), tld: TLD()),
            faviconManagement: FaviconManagerMock(),
            featureFlagger: MockFeatureFlagger(),
            clearingOption: .allData,
            tld: TLD(),
            windowControllersManager: windowControllersManager,
            dataClearingPreferences: dataClearingPreferences,
            pixelFiring: pixelFiringMock
        )

        // Initial update done in init for .allData
        XCTAssertEqual(vm.historyItemsCountForCurrentScope, 2)
        // selectable should include both domains (none fireproofed in this test)
        XCTAssertEqual(vm.cookiesSitesCountForCurrentScope, 2)
        XCTAssertTrue(vm.areAllSelected)

        // Change scope triggers update
        vm.clearingOption = .currentWindow
        // With no tabs, expect 0 and selection to reset (still true for empty set)
        XCTAssertEqual(vm.historyItemsCountForCurrentScope, 0)
        XCTAssertTrue(vm.areAllSelected)
    }

    // MARK: - Domain Selection Tests

    @MainActor func testCurrentTab_SelectsOnlyCurrentTabDomains() {
        // Scenario: Window with multiple tabs, verify currentTab scope only selects current tab's domains
        // Setup: Window with 2 tabs, each visiting different domains

        // Tab 1 (current): visits example.com and test.com
        let historyMock1 = HistoryTabExtensionMock()
        let entry1 = makeHistoryEntry(url: "https://example.com")
        let entry2 = makeHistoryEntry(url: "https://test.com")
        historyMock1.localHistory = [
            Visit(date: Date(), identifier: entry1.url, historyEntry: entry1),
            Visit(date: Date(), identifier: entry2.url, historyEntry: entry2)
        ]
        let tab1 = makeTab(url: "https://example.com".url!, historyMock: historyMock1)

        // Tab 2: visits duckduckgo.com
        let historyMock2 = HistoryTabExtensionMock()
        let entry3 = makeHistoryEntry(url: "https://duckduckgo.com")
        historyMock2.localHistory = [
            Visit(date: Date(), identifier: entry3.url, historyEntry: entry3)
        ]
        let tab2 = makeTab(url: "https://duckduckgo.com".url!, historyMock: historyMock2)

        tabCollectionVM.append(tab: tab1)
        tabCollectionVM.append(tab: tab2)
        tabCollectionVM.select(at: .unpinned(1))  // Select tab1

        let viewModel = makeViewModel(with: tabCollectionVM, clearingOption: .currentTab)

        // Verify: Selectable should ONLY contain example.com and test.com
        let selectableDomains = Set(viewModel.selectable.map(\.domain))
        XCTAssertEqual(selectableDomains, Set(["example.com", "test.com"]),
                       "CurrentTab scope should only select domains from current tab")

        // Verify: Should NOT include duckduckgo.com from tab2
        XCTAssertFalse(selectableDomains.contains("duckduckgo.com"),
                       "CurrentTab scope should not include domains from other tabs")
    }

    @MainActor func testCurrentTab_ExcludesFireproofedDomains() {
        // Scenario: Current tab has both regular and fireproofed domains
        // Expectation: Fireproofed domains should be in separate list, not selectable
        makeFireproofDomains(["duckduckgo.com"])

        // Current tab visits both regular and fireproofed domains
        let historyMock = HistoryTabExtensionMock()
        let entry1 = makeHistoryEntry(url: "https://example.com")
        let entry2 = makeHistoryEntry(url: "https://duckduckgo.com")
        historyMock.localHistory = [
            Visit(date: Date(), identifier: entry1.url, historyEntry: entry1),
            Visit(date: Date(), identifier: entry2.url, historyEntry: entry2)
        ]
        let tab = makeTab(url: "https://example.com".url!, historyMock: historyMock)

        tabCollectionVM.append(tab: tab)
        tabCollectionVM.select(at: .unpinned(1))
        let viewModel = makeViewModel(with: tabCollectionVM, clearingOption: .currentTab)

        // Verify: Selectable should only contain example.com
        let selectableDomains = Set(viewModel.selectable.map(\.domain))
        XCTAssertEqual(selectableDomains, Set(["example.com"]),
                       "CurrentTab selectable should exclude fireproofed domains")

        // Verify: Fireproofed list should contain duckduckgo.com
        let fireproofedDomains = Set(viewModel.fireproofed.map(\.domain))
        XCTAssertEqual(fireproofedDomains, Set(["duckduckgo.com"]),
                       "Fireproofed list should contain fireproofed domains from current tab")
    }

    @MainActor func testCurrentWindow_SelectsAllWindowTabsDomains() {
        // Scenario: Window with multiple tabs, verify currentWindow scope includes all tabs
        // Setup: Window with 3 tabs visiting different domains

        // Tab 1: visits example.com
        let historyMock1 = HistoryTabExtensionMock()
        let entry1 = makeHistoryEntry(url: "https://example.com")
        historyMock1.localHistory = [Visit(date: Date(), identifier: entry1.url, historyEntry: entry1)]
        let tab1 = makeTab(url: "https://example.com".url!, historyMock: historyMock1)

        // Tab 2: visits test.com
        let historyMock2 = HistoryTabExtensionMock()
        let entry2 = makeHistoryEntry(url: "https://test.com")
        historyMock2.localHistory = [Visit(date: Date(), identifier: entry2.url, historyEntry: entry2)]
        let tab2 = makeTab(url: "https://test.com".url!, historyMock: historyMock2)

        // Tab 3: visits duck.com
        let historyMock3 = HistoryTabExtensionMock()
        let entry3 = makeHistoryEntry(url: "https://duck.com")
        historyMock3.localHistory = [Visit(date: Date(), identifier: entry3.url, historyEntry: entry3)]
        let tab3 = makeTab(url: "https://duck.com".url!, historyMock: historyMock3)

        tabCollectionVM.append(tab: tab1)
        tabCollectionVM.append(tab: tab2)
        tabCollectionVM.append(tab: tab3)
        tabCollectionVM.select(at: .unpinned(1))
        let viewModel = makeViewModel(with: tabCollectionVM, clearingOption: .currentWindow)

        // Verify: Selectable should contain ALL domains from all tabs in window
        let selectableDomains = Set(viewModel.selectable.map(\.domain))
        XCTAssertEqual(selectableDomains, Set(["example.com", "test.com", "duck.com"]),
                       "CurrentWindow scope should select domains from all tabs in window")
    }

    @MainActor func testCurrentWindow_ExcludesFireproofedDomains() {
        // Scenario: Window tabs have mix of regular and fireproofed domains
        // Expectation: Only non-fireproofed domains in selectable list
        makeFireproofDomains(["duckduckgo.com", "github.com"])

        // Tab 1: visits regular domains
        let historyMock1 = HistoryTabExtensionMock()
        let entry1 = makeHistoryEntry(url: "https://example.com")
        let entry2 = makeHistoryEntry(url: "https://test.com")
        historyMock1.localHistory = [
            Visit(date: Date(), identifier: entry1.url, historyEntry: entry1),
            Visit(date: Date(), identifier: entry2.url, historyEntry: entry2)
        ]
        let tab1 = makeTab(url: "https://example.com".url!, historyMock: historyMock1)

        // Tab 2: visits fireproofed domains
        let historyMock2 = HistoryTabExtensionMock()
        let entry3 = makeHistoryEntry(url: "https://duckduckgo.com")
        let entry4 = makeHistoryEntry(url: "https://github.com")
        historyMock2.localHistory = [
            Visit(date: Date(), identifier: entry3.url, historyEntry: entry3),
            Visit(date: Date(), identifier: entry4.url, historyEntry: entry4)
        ]
        let tab2 = makeTab(url: "https://duckduckgo.com".url!, historyMock: historyMock2)

        tabCollectionVM.append(tab: tab1)
        tabCollectionVM.append(tab: tab2)
        tabCollectionVM.select(at: .unpinned(1))
        let viewModel = makeViewModel(with: tabCollectionVM, clearingOption: .currentWindow)

        // Verify: Selectable should only contain non-fireproofed domains
        let selectableDomains = Set(viewModel.selectable.map(\.domain))
        XCTAssertEqual(selectableDomains, Set(["example.com", "test.com"]),
                       "CurrentWindow selectable should exclude fireproofed domains")

        // Verify: Fireproofed list should contain both fireproofed domains
        let fireproofedDomains = Set(viewModel.fireproofed.map(\.domain))
        XCTAssertEqual(fireproofedDomains, Set(["duckduckgo.com", "github.com"]),
                       "Fireproofed list should contain all fireproofed domains from window tabs")
    }

    @MainActor func testAllData_WithScopeCookieDomains_UsesProvidedDomains() { // <-- this
        // Scenario: AllData mode with explicit scopeCookieDomains provided
        // Expectation: Uses provided domains, not tab domains

        // Tab only has example.com
        let historyMock = HistoryTabExtensionMock()
        let entry1 = makeHistoryEntry(url: "https://example.com")
        historyMock.localHistory = [Visit(date: Date(), identifier: entry1.url, historyEntry: entry1)]
        let tab = makeTab(url: "https://example.com".url!, historyMock: historyMock)
        tabCollectionVM.append(tab: tab)
        tabCollectionVM.select(at: .unpinned(1))

        // But scopeCookieDomains provides a broader set
        let scopeCookieDomains = Set(["example.com", "test.com", "duck.com"])

        let viewModel = makeViewModel(with: tabCollectionVM,
                                      clearingOption: .allData,
                                      scopeCookieDomains: scopeCookieDomains)

        // Verify: Should use scopeCookieDomains, not tab domains
        let selectableDomains = Set(viewModel.selectable.map(\.domain))
        XCTAssertEqual(selectableDomains, scopeCookieDomains,
                       "AllData scope should use provided scopeCookieDomains")
    }

    @MainActor func testAllData_WithScopeCookieDomains_ExcludesFireproofed() {
        // Scenario: AllData with scopeCookieDomains including fireproofed domains
        // Expectation: Fireproofed domains separated from selectable
        makeFireproofDomains(["duckduckgo.com"])

        let scopeCookieDomains = Set(["example.com", "duckduckgo.com", "test.com"])

        let viewModel = makeViewModel(with: tabCollectionVM,
                                      clearingOption: .allData,
                                      scopeCookieDomains: scopeCookieDomains)

        // Verify: Selectable excludes fireproofed
        let selectableDomains = Set(viewModel.selectable.map(\.domain))
        XCTAssertEqual(selectableDomains, Set(["example.com", "test.com"]),
                       "AllData selectable should exclude fireproofed domains")

        // Verify: Fireproofed contains fireproofed domain
        let fireproofedDomains = Set(viewModel.fireproofed.map(\.domain))
        XCTAssertEqual(fireproofedDomains, Set(["duckduckgo.com"]),
                       "Fireproofed list should contain fireproofed domains from scope")
    }

    @MainActor func testAllData_WithoutScopeCookieDomains_FallsBackToGlobalHistory() {
        // Scenario: AllData mode without scopeCookieDomains
        // Expectation: Falls back to global history domains

        // Setup global history with multiple entries
        let entry1 = makeHistoryEntry(url: "https://example.com")
        let entry2 = makeHistoryEntry(url: "https://test.com")
        let entry3 = makeHistoryEntry(url: "https://duck.com")
        historyCoordinator.history = [entry1, entry2, entry3]

        let viewModel = makeViewModel(with: tabCollectionVM,
                                      clearingOption: .allData,
                                      scopeCookieDomains: nil)  // No scope provided

        // Verify: Should use global history domains
        let selectableDomains = Set(viewModel.selectable.map(\.domain))
        XCTAssertEqual(selectableDomains, Set(["example.com", "test.com", "duck.com"]),
                       "AllData without scopeCookieDomains should use global history")
    }

    @MainActor func testSwitchingScope_UpdatesDomainLists() {
        // Scenario: Switching between scopes updates domain lists correctly
        // Expectation: Domain lists reflect current scope
        makeFireproofDomains(["duckduckgo.com"])

        // Tab 1 (current): only example.com
        let historyMock1 = HistoryTabExtensionMock()
        let entry1 = makeHistoryEntry(url: "https://example.com")
        historyMock1.localHistory = [Visit(date: Date(), identifier: entry1.url, historyEntry: entry1)]
        let tab1 = makeTab(url: "https://example.com".url!, historyMock: historyMock1)

        // Tab 2: test.com and duckduckgo.com
        let historyMock2 = HistoryTabExtensionMock()
        let entry2 = makeHistoryEntry(url: "https://test.com")
        let entry3 = makeHistoryEntry(url: "https://duckduckgo.com")
        historyMock2.localHistory = [
            Visit(date: Date(), identifier: entry2.url, historyEntry: entry2),
            Visit(date: Date(), identifier: entry3.url, historyEntry: entry3)
        ]
        let tab2 = makeTab(url: "https://test.com".url!, historyMock: historyMock2)

        tabCollectionVM.append(tab: tab1)
        tabCollectionVM.append(tab: tab2)
        tabCollectionVM.select(at: .unpinned(1))  // Select tab1
        let viewModel = makeViewModel(with: tabCollectionVM, clearingOption: .currentTab)

        // Initially: CurrentTab should only have example.com
        var selectableDomains = Set(viewModel.selectable.map(\.domain))
        XCTAssertEqual(selectableDomains, Set(["example.com"]),
                       "CurrentTab should initially only show current tab's domain")

        // Switch to CurrentWindow
        viewModel.clearingOption = .currentWindow

        // Now: Should include all window domains except fireproofed
        selectableDomains = Set(viewModel.selectable.map(\.domain))
        XCTAssertEqual(selectableDomains, Set(["example.com", "test.com"]),
                       "CurrentWindow should show all window domains except fireproofed")

        // Verify fireproofed updated too
        let fireproofedDomains = Set(viewModel.fireproofed.map(\.domain))
        XCTAssertEqual(fireproofedDomains, Set(["duckduckgo.com"]),
                       "Fireproofed should update when scope changes")
    }

    @MainActor func testAllData_ScopeCookieDomainsRemainUnchanged_WhenScopeNotChanged() {
        // Scenario: When scopeCookieDomains are provided, they should not be altered unless scope changes
        // Expectation: Original scopeCookieDomains persist across operations

        // Tab only has example.com
        let historyMock = HistoryTabExtensionMock()
        let entry1 = makeHistoryEntry(url: "https://example.com")
        historyMock.localHistory = [Visit(date: Date(), identifier: entry1.url, historyEntry: entry1)]
        let tab = makeTab(url: "https://example.com".url!, historyMock: historyMock)
        tabCollectionVM.append(tab: tab)
        tabCollectionVM.select(at: .unpinned(1))

        // Coordinator provides broader scope from history query
        let originalScopeCookieDomains = Set(["example.com", "test.com", "duck.com", "github.com"])

        let viewModel = makeViewModel(with: tabCollectionVM,
                                      clearingOption: .allData,
                                      scopeCookieDomains: originalScopeCookieDomains)

        // Verify: Initial state uses provided scope
        var selectableDomains = Set(viewModel.selectable.map(\.domain))
        XCTAssertEqual(selectableDomains, originalScopeCookieDomains,
                       "AllData should use provided scopeCookieDomains initially")

        // Perform selection changes (should not affect scope domains)
        viewModel.deselect(index: 0)
        viewModel.select(index: 1)

        // Verify: Scope domains unchanged, still using original set
        selectableDomains = Set(viewModel.selectable.map(\.domain))
        XCTAssertEqual(selectableDomains, originalScopeCookieDomains,
                       "AllData scopeCookieDomains should not change when only selection changes")

        // Verify: Count is still from original scope, not tab
        XCTAssertEqual(viewModel.cookiesSitesCountForCurrentScope, 4,
                       "Count should reflect original scope, not tab domains")
    }

    @MainActor func testAllData_ScopeCookieDomainsPreserved_WhenSwitchingScopesAndBack() {
        // Scenario: When scopeCookieDomains provided, switching away and back to .allData should preserve them
        // Expectation: Original scopeCookieDomains are reused when returning to .allData

        // Tab has example.com
        let historyMock = HistoryTabExtensionMock()
        let entry1 = makeHistoryEntry(url: "https://example.com")
        historyMock.localHistory = [Visit(date: Date(), identifier: entry1.url, historyEntry: entry1)]
        let tab = makeTab(url: "https://example.com".url!, historyMock: historyMock)
        tabCollectionVM.append(tab: tab)
        tabCollectionVM.select(at: .unpinned(1))

        // Original scope from coordinator (broader than tab)
        let originalScopeCookieDomains = Set(["example.com", "test.com", "duck.com"])

        let viewModel = makeViewModel(with: tabCollectionVM,
                                      clearingOption: .allData,
                                      scopeCookieDomains: originalScopeCookieDomains)

        // Verify: Initially uses provided scope (3 domains)
        var selectableDomains = Set(viewModel.selectable.map(\.domain))
        XCTAssertEqual(selectableDomains, originalScopeCookieDomains,
                       "AllData should initially use provided scopeCookieDomains")
        XCTAssertEqual(viewModel.cookiesSitesCountForCurrentScope, 3)

        // Switch to CurrentTab (should use tab domains - only 1)
        viewModel.clearingOption = .currentTab
        selectableDomains = Set(viewModel.selectable.map(\.domain))
        XCTAssertEqual(selectableDomains, Set(["example.com"]),
                       "CurrentTab should use only tab domains")
        XCTAssertEqual(viewModel.cookiesSitesCountForCurrentScope, 1)

        // Switch back to AllData - should restore original scope, not tab scope!
        viewModel.clearingOption = .allData
        selectableDomains = Set(viewModel.selectable.map(\.domain))
        XCTAssertEqual(selectableDomains, originalScopeCookieDomains,
                       "AllData should restore original scopeCookieDomains, not use tab domains")
        XCTAssertEqual(viewModel.cookiesSitesCountForCurrentScope, 3,
                       "Count should be from original scope, proving scopeCookieDomains were preserved")
    }

    @MainActor func testAllData_ScopeVisitsRemainUnchanged_WhenScopeNotChanged() {
        // Scenario: When scopeVisits are provided, they should not be altered unless scope changes
        // Expectation: historyVisits reflects provided scopeVisits for .allData

        // Create scope visits from coordinator (representing history query results)
        let entry1 = makeHistoryEntry(url: "https://example.com")
        let entry2 = makeHistoryEntry(url: "https://test.com")
        let scopeVisits = [
            Visit(date: Date(), identifier: entry1.url, historyEntry: entry1),
            Visit(date: Date(), identifier: entry2.url, historyEntry: entry2)
        ]

        let manager = WebCacheManagerMock()
        let permissionManager = PermissionManagerMock()
        let faviconManager = FaviconManagerMock()
        let fire = Fire(cacheManager: manager,
                        historyCoordinating: historyCoordinator,
                        permissionManager: permissionManager,
                        windowControllersManager: windowControllersManager,
                        faviconManagement: faviconManager,
                        tld: TLD(),
                        isAppActiveProvider: { true })
        registerMainWindow(with: tabCollectionVM)
        defer { windowControllersManager.mainWindowControllers = [] }

        let viewModel = FireDialogViewModel(
            fireViewModel: .init(fire: fire),
            tabCollectionViewModel: tabCollectionVM,
            historyCoordinating: historyCoordinator,
            aiChatHistoryCleaner: aiChatHistoryCleaner,
            fireproofDomains: FireproofDomains(store: FireproofDomainsStoreMock(), tld: TLD()),
            faviconManagement: faviconManager,
            featureFlagger: MockFeatureFlagger(),
            clearingOption: .allData,
            scopeVisits: scopeVisits,  // Provided by coordinator
            tld: TLD(),
            windowControllersManager: windowControllersManager,
            dataClearingPreferences: dataClearingPreferences,
            pixelFiring: pixelFiringMock
        )

        // Verify: historyVisits uses provided scopeVisits
        XCTAssertNotNil(viewModel.historyVisits)
        XCTAssertEqual(viewModel.historyVisits.count, 2,
                       "AllData should use provided scopeVisits")
        XCTAssertEqual(viewModel.historyItemsCountForCurrentScope, 2)

        // Perform selection changes (should not affect visits)
        if !viewModel.selectable.isEmpty {
            viewModel.deselect(index: 0)
        }

        // Verify: historyVisits still uses provided scopeVisits
        XCTAssertEqual(viewModel.historyVisits.count, 2,
                       "AllData scopeVisits should not change when only selection changes")
        XCTAssertEqual(viewModel.historyItemsCountForCurrentScope, 2)
    }

    // MARK: - Clearing Chat History

    @MainActor func testIncludeChatHistory_OffByDefault() {
        // Scenario: ViewModel initialized with chat history toggle visible.
        // Expectation: Chat history toggle is off by default.
        let mockSettings = MockFireDialogViewSettings()

        let viewModel = FireDialogViewModel(
            fireViewModel: .init(fire: fire),
            tabCollectionViewModel: tabCollectionVM,
            historyCoordinating: historyCoordinator,
            aiChatHistoryCleaner: MockAIChatHistoryCleaner(showCleanOption: true),
            fireproofDomains: fireproofDomains,
            faviconManagement: fire.faviconManagement,
            featureFlagger: MockFeatureFlagger(),
            clearingOption: .allData,
            settings: mockSettings,
            tld: TLD(),
            windowControllersManager: windowControllersManager,
            dataClearingPreferences: dataClearingPreferences,
            pixelFiring: pixelFiringMock
        )

        XCTAssertTrue(viewModel.shouldShowChatHistoryToggle)
        XCTAssertFalse(viewModel.includeChatHistory)
        XCTAssertFalse(viewModel.includeChatHistorySetting)
    }

    @MainActor func testClearingOption_UpdatesIncludeChatHistory_AndPersistsUserSelection() {
        // Scenario: Changing scope updates when chat history is cleared while persisting the user selection.
        // Action: Set clearingOption from .allData to .currentWindow and back.
        // Expectation: includeChatHistory only true when scope is .allData and persists user choice.
        let historyCoordinator = HistoryCoordinatingMock()
        let faviconManager = FaviconManagerMock()
        let fire = Fire(historyCoordinating: historyCoordinator,
                        windowControllersManager: Application.appDelegate.windowControllersManager,
                        faviconManagement: faviconManager,
                        tld: Application.appDelegate.tld)
        let fireproofDomains = FireproofDomains(store: FireproofDomainsStoreMock(), tld: TLD())
        let aiChatHistoryCleaner = MockAIChatHistoryCleaner(showCleanOption: true)
        let mockSettings = MockFireDialogViewSettings()

        let viewModel = FireDialogViewModel(
            fireViewModel: .init(fire: fire),
            tabCollectionViewModel: TabCollectionViewModel(isPopup: false),
            historyCoordinating: historyCoordinator,
            aiChatHistoryCleaner: aiChatHistoryCleaner,
            fireproofDomains: fireproofDomains,
            faviconManagement: faviconManager,
            featureFlagger: MockFeatureFlagger(),
            clearingOption: .allData,
            settings: mockSettings,
            tld: Application.appDelegate.tld,
            windowControllersManager: windowControllersManager,
            dataClearingPreferences: dataClearingPreferences,
            pixelFiring: pixelFiringMock
        )

        // User makes selection to clear chat history.
        viewModel.includeChatHistorySetting = true
        XCTAssertTrue(viewModel.includeChatHistory)

        // User changes scope to .currentWindow, which disables chat history clearing.
        viewModel.clearingOption = .currentWindow
        XCTAssertFalse(viewModel.includeChatHistory)

        // User changes scope to .allData, which re-enables chat history clearing with previous selection.
        viewModel.clearingOption = .allData
        XCTAssertTrue(viewModel.includeChatHistory)
    }

    @MainActor func testHistoryCleaner_UpdatesChatHistoryToggleVisibility() {
        // Scenario: ViewModel initialized with History Cleaner not showing clean history option.
        // Action: History Cleaner enabled clean history option.
        // Expectation: Chat history toggle is now visible.
        let aiChatHistoryCleaner = MockAIChatHistoryCleaner(showCleanOption: false)
        let mockSettings = MockFireDialogViewSettings()

        let viewModel = FireDialogViewModel(
            fireViewModel: .init(fire: fire),
            tabCollectionViewModel: tabCollectionVM,
            historyCoordinating: historyCoordinator,
            aiChatHistoryCleaner: aiChatHistoryCleaner,
            fireproofDomains: fireproofDomains,
            faviconManagement: fire.faviconManagement,
            featureFlagger: MockFeatureFlagger(),
            clearingOption: .allData,
            settings: mockSettings,
            tld: TLD(),
            windowControllersManager: windowControllersManager,
            dataClearingPreferences: dataClearingPreferences,
            pixelFiring: pixelFiringMock
        )

        // Check precondition
        XCTAssertFalse(viewModel.shouldShowChatHistoryToggle)

        aiChatHistoryCleaner.shouldDisplayCleanAIChatHistoryOption = true

        XCTAssertTrue(viewModel.shouldShowChatHistoryToggle)
    }

    @MainActor func testClearingOption_UpdatesChatHistoryToggleVisibility() {
        // Scenario: Changing scope updates chat history toggle.
        // Action: Set clearingOption to each option.
        // Expectation: Chat history toggle is only visible for .allData.
        let mockSettings = MockFireDialogViewSettings()

        let viewModel = FireDialogViewModel(
            fireViewModel: .init(fire: fire),
            tabCollectionViewModel: tabCollectionVM,
            historyCoordinating: historyCoordinator,
            aiChatHistoryCleaner: MockAIChatHistoryCleaner(showCleanOption: true),
            fireproofDomains: fireproofDomains,
            faviconManagement: fire.faviconManagement,
            featureFlagger: MockFeatureFlagger(),
            clearingOption: .currentTab,
            settings: mockSettings,
            tld: TLD(),
            windowControllersManager: windowControllersManager,
            dataClearingPreferences: dataClearingPreferences,
            pixelFiring: pixelFiringMock
        )

        // Check precondition (false for current tab)
        XCTAssertFalse(viewModel.shouldShowChatHistoryToggle)

        viewModel.clearingOption = .currentWindow

        // Check still false for current window
        XCTAssertFalse(viewModel.shouldShowChatHistoryToggle)

        viewModel.clearingOption = .allData

        // Now true for all data
        XCTAssertTrue(viewModel.shouldShowChatHistoryToggle)
    }

    @MainActor func testInitWithLimitedScopeMode_DisablesChatHistoryToggleVisibility() {
        // Scenario: ViewModel initialized with limited scope mode.
        // Expectation: Chat history toggle is not visible.
        let mockSettings = MockFireDialogViewSettings()

        let viewModel = FireDialogViewModel(
            fireViewModel: .init(fire: fire),
            tabCollectionViewModel: tabCollectionVM,
            historyCoordinating: historyCoordinator,
            aiChatHistoryCleaner: MockAIChatHistoryCleaner(showCleanOption: true),
            fireproofDomains: fireproofDomains,
            faviconManagement: fire.faviconManagement,
            featureFlagger: MockFeatureFlagger(),
            clearingOption: .allData,
            mode: .historyView(query: .rangeFilter(.today)),
            settings: mockSettings,
            tld: TLD(),
            windowControllersManager: windowControllersManager,
            dataClearingPreferences: dataClearingPreferences,
            pixelFiring: pixelFiringMock
        )

        XCTAssertFalse(viewModel.shouldShowChatHistoryToggle)
    }

    // MARK: - Chat history toggle per mode

    /// History view entry points scoped to less than the whole history.
    private static let scopedHistoryViewModes: [FireDialogViewModel.Mode] = [
        .historyView(query: .rangeFilter(.allSites)),
        .historyView(query: .rangeFilter(.today)),
        .historyView(query: .rangeFilter(.yesterday)),
        .historyView(query: .rangeFilter(.monday)),
        .historyView(query: .rangeFilter(.older)),
        .historyView(query: .dateFilter(Date())),
        .historyView(query: .searchTerm("duck")),
        .historyView(query: .domainFilter(["example.com"])),
        .historyView(query: .visits([]))
    ]

    @MainActor func testFireButtonAndMainMenuAlwaysOfferTheChatHistoryToggle() {
        // Scenario: The dialog is opened from the fire button or the main menu.
        // Expectation: Both offer the chat history toggle, whichever dialog the flag selects.

        for isSimplified in [false, true] {
            let featureFlagger = MockFeatureFlagger(featuresStub: [FeatureFlag.fireDialogSimplified.rawValue: isSimplified])

            XCTAssertTrue(FireDialogViewModel.Mode.fireButton.shouldShowChatHistoryToggle(featureFlagger),
                          "fireButton, simplified: \(isSimplified)")
            XCTAssertTrue(FireDialogViewModel.Mode.mainMenuAll.shouldShowChatHistoryToggle(featureFlagger),
                          "mainMenuAll, simplified: \(isSimplified)")
        }
    }

    @MainActor func testWhenSimplifiedDialogIsOff_ThenDeletingAllHistoryOffersTheChatHistoryToggle() {
        // Scenario: The user deletes all history from the History view while the simplified dialog
        // is off.
        // Expectation: The legacy dialog keeps offering the chat history toggle for this entry point.

        let featureFlagger = MockFeatureFlagger(featuresStub: [FeatureFlag.fireDialogSimplified.rawValue: false])

        XCTAssertTrue(FireDialogViewModel.Mode.historyView(query: .rangeFilter(.all)).shouldShowChatHistoryToggle(featureFlagger))
    }

    @MainActor func testWhenSimplifiedDialogIsOn_ThenDeletingAllHistoryDoesNotOfferTheChatHistoryToggle() {
        // Scenario: The user deletes all history from the History view while the simplified dialog
        // is on. The History view now uses the compact dialog for every scope, and that dialog
        // deletes browsing data only.
        // Expectation: The mode does not offer the chat history toggle.

        let featureFlagger = MockFeatureFlagger(featuresStub: [FeatureFlag.fireDialogSimplified.rawValue: true])

        XCTAssertFalse(FireDialogViewModel.Mode.historyView(query: .rangeFilter(.all)).shouldShowChatHistoryToggle(featureFlagger))
    }

    @MainActor func testScopedHistoryViewModesNeverOfferTheChatHistoryToggle() {
        // Scenario: The user deletes a section, a site, or selected items in the History view.
        // Expectation: None of these modes offers the chat history toggle, whichever dialog the flag
        // selects. The chats cannot be narrowed to the same scope.

        for isSimplified in [false, true] {
            let featureFlagger = MockFeatureFlagger(featuresStub: [FeatureFlag.fireDialogSimplified.rawValue: isSimplified])

            for mode in Self.scopedHistoryViewModes {
                XCTAssertFalse(mode.shouldShowChatHistoryToggle(featureFlagger), "\(mode), simplified: \(isSimplified)")
            }
        }
    }

    @MainActor func testWhenSimplifiedDialogIsOn_ThenDeletingAllHistoryHidesTheChatHistoryToggleAndClearsNoChats() {
        // Scenario: Chats exist and the user turned the chat history setting on in an earlier dialog,
        // then deletes all history from the History view with the simplified dialog on.
        // Expectation: The dialog hides the toggle and clears no chats. The stored setting must not
        // delete the chats behind the user's back.

        let viewModel = makeViewModelWithChats(mode: .historyView(query: .rangeFilter(.all)),
                                               isFireDialogSimplified: true,
                                               settings: MockFireDialogViewSettings(lastIncludeChatHistoryState: true))

        XCTAssertFalse(viewModel.shouldShowChatHistoryToggle)
        XCTAssertFalse(viewModel.includeChatHistory, "A hidden toggle must not clear the chats")
    }

    @MainActor func testWhenSimplifiedDialogIsOff_ThenDeletingAllHistoryShowsTheChatHistoryToggleAndKeepsTheSetting() {
        // Scenario: The same dialog, with the simplified dialog off.
        // Expectation: The legacy dialog shows the toggle and honours the stored setting.

        let viewModel = makeViewModelWithChats(mode: .historyView(query: .rangeFilter(.all)),
                                               isFireDialogSimplified: false,
                                               settings: MockFireDialogViewSettings(lastIncludeChatHistoryState: true))

        XCTAssertTrue(viewModel.shouldShowChatHistoryToggle)
        XCTAssertTrue(viewModel.includeChatHistory)
    }

    // MARK: - Settings Persistence Tests

    @MainActor func testWhenClearingOptionChanged_ThenSettingIsPersisted() {
        // Scenario: User changes the clearing option (scope).
        // Action: Change clearingOption using mock settings.
        // Expectation: Mock settings are updated and used by subsequent ViewModel.

        let mockSettings = MockFireDialogViewSettings()

        let viewModel1 = FireDialogViewModel(
            fireViewModel: .init(fire: fire),
            tabCollectionViewModel: tabCollectionVM,
            historyCoordinating: historyCoordinator,
            aiChatHistoryCleaner: aiChatHistoryCleaner,
            fireproofDomains: fireproofDomains,
            faviconManagement: fire.faviconManagement,
            featureFlagger: MockFeatureFlagger(),
            settings: mockSettings,
            tld: TLD(),
            windowControllersManager: windowControllersManager,
            dataClearingPreferences: dataClearingPreferences,
            pixelFiring: pixelFiringMock
        )

        viewModel1.clearingOption = .allData

        XCTAssertEqual(mockSettings.lastSelectedClearingOption, .allData, "Mock settings should be updated")

        // Create new ViewModel with same mock settings
        let viewModel2 = FireDialogViewModel(
            fireViewModel: .init(fire: fire),
            tabCollectionViewModel: tabCollectionVM,
            historyCoordinating: historyCoordinator,
            aiChatHistoryCleaner: aiChatHistoryCleaner,
            fireproofDomains: fireproofDomains,
            faviconManagement: fire.faviconManagement,
            featureFlagger: MockFeatureFlagger(),
            settings: mockSettings,
            tld: TLD(),
            windowControllersManager: windowControllersManager,
            dataClearingPreferences: dataClearingPreferences,
            pixelFiring: pixelFiringMock
        )

        XCTAssertEqual(viewModel2.clearingOption, .allData, "clearingOption should be loaded from mock settings")

        // Change to different option
        viewModel2.clearingOption = .currentWindow

        XCTAssertEqual(mockSettings.lastSelectedClearingOption, .currentWindow, "Mock settings should reflect new value")

        // Create third ViewModel
        let viewModel3 = FireDialogViewModel(
            fireViewModel: .init(fire: fire),
            tabCollectionViewModel: tabCollectionVM,
            historyCoordinating: historyCoordinator,
            aiChatHistoryCleaner: aiChatHistoryCleaner,
            fireproofDomains: fireproofDomains,
            faviconManagement: fire.faviconManagement,
            featureFlagger: MockFeatureFlagger(),
            settings: mockSettings,
            tld: TLD(),
            windowControllersManager: windowControllersManager,
            dataClearingPreferences: dataClearingPreferences,
            pixelFiring: pixelFiringMock
        )

        XCTAssertEqual(viewModel3.clearingOption, .currentWindow, "Updated clearingOption should persist in mock settings")
    }

    @MainActor func testWhenIncludeTabsAndWindowsChanged_ThenSettingIsPersisted() {
        // Scenario: User toggles includeTabsAndWindows setting.
        // Action: Change includeTabsAndWindows value using mock settings.
        // Expectation: Mock settings are updated and used by subsequent ViewModel.

        let mockSettings = MockFireDialogViewSettings()

        let viewModel1 = FireDialogViewModel(
            fireViewModel: .init(fire: fire),
            tabCollectionViewModel: tabCollectionVM,
            historyCoordinating: historyCoordinator,
            aiChatHistoryCleaner: aiChatHistoryCleaner,
            fireproofDomains: fireproofDomains,
            faviconManagement: fire.faviconManagement,
            featureFlagger: MockFeatureFlagger(),
            settings: mockSettings,
            tld: TLD(),
            windowControllersManager: windowControllersManager,
            dataClearingPreferences: dataClearingPreferences,
            pixelFiring: pixelFiringMock
        )

        viewModel1.includeTabsAndWindows = false

        XCTAssertEqual(mockSettings.lastIncludeTabsAndWindowsState, false, "Mock settings should be updated")

        let viewModel2 = FireDialogViewModel(
            fireViewModel: .init(fire: fire),
            tabCollectionViewModel: tabCollectionVM,
            historyCoordinating: historyCoordinator,
            aiChatHistoryCleaner: aiChatHistoryCleaner,
            fireproofDomains: fireproofDomains,
            faviconManagement: fire.faviconManagement,
            featureFlagger: MockFeatureFlagger(),
            settings: mockSettings,
            tld: TLD(),
            windowControllersManager: windowControllersManager,
            dataClearingPreferences: dataClearingPreferences,
            pixelFiring: pixelFiringMock
        )

        XCTAssertFalse(viewModel2.includeTabsAndWindows, "includeTabsAndWindows should be loaded from mock settings")

        viewModel2.includeTabsAndWindows = true

        XCTAssertEqual(mockSettings.lastIncludeTabsAndWindowsState, true, "Mock settings should reflect new value")

        let viewModel3 = FireDialogViewModel(
            fireViewModel: .init(fire: fire),
            tabCollectionViewModel: tabCollectionVM,
            historyCoordinating: historyCoordinator,
            aiChatHistoryCleaner: aiChatHistoryCleaner,
            fireproofDomains: fireproofDomains,
            faviconManagement: fire.faviconManagement,
            featureFlagger: MockFeatureFlagger(),
            settings: mockSettings,
            tld: TLD(),
            windowControllersManager: windowControllersManager,
            dataClearingPreferences: dataClearingPreferences,
            pixelFiring: pixelFiringMock
        )

        XCTAssertTrue(viewModel3.includeTabsAndWindows, "Updated includeTabsAndWindows should persist in mock settings")
    }

    @MainActor func testWhenIncludeHistoryChanged_ThenSettingIsPersisted() {
        // Scenario: User toggles includeHistory setting.
        // Action: Change includeHistory value using mock settings.
        // Expectation: Mock settings are updated and used by subsequent ViewModel.

        let mockSettings = MockFireDialogViewSettings()

        let viewModel1 = FireDialogViewModel(
            fireViewModel: .init(fire: fire),
            tabCollectionViewModel: tabCollectionVM,
            historyCoordinating: historyCoordinator,
            aiChatHistoryCleaner: aiChatHistoryCleaner,
            fireproofDomains: fireproofDomains,
            faviconManagement: fire.faviconManagement,
            featureFlagger: MockFeatureFlagger(),
            settings: mockSettings,
            tld: TLD(),
            windowControllersManager: windowControllersManager,
            dataClearingPreferences: dataClearingPreferences,
            pixelFiring: pixelFiringMock
        )

        viewModel1.includeHistory = false

        XCTAssertEqual(mockSettings.lastIncludeHistoryState, false, "Mock settings should be updated")

        let viewModel2 = FireDialogViewModel(
            fireViewModel: .init(fire: fire),
            tabCollectionViewModel: tabCollectionVM,
            historyCoordinating: historyCoordinator,
            aiChatHistoryCleaner: aiChatHistoryCleaner,
            fireproofDomains: fireproofDomains,
            faviconManagement: fire.faviconManagement,
            featureFlagger: MockFeatureFlagger(),
            settings: mockSettings,
            tld: TLD(),
            windowControllersManager: windowControllersManager,
            dataClearingPreferences: dataClearingPreferences,
            pixelFiring: pixelFiringMock
        )

        XCTAssertFalse(viewModel2.includeHistory, "includeHistory should be loaded from mock settings")

        viewModel2.includeHistory = true

        XCTAssertEqual(mockSettings.lastIncludeHistoryState, true, "Mock settings should reflect new value")

        let viewModel3 = FireDialogViewModel(
            fireViewModel: .init(fire: fire),
            tabCollectionViewModel: tabCollectionVM,
            historyCoordinating: historyCoordinator,
            aiChatHistoryCleaner: aiChatHistoryCleaner,
            fireproofDomains: fireproofDomains,
            faviconManagement: fire.faviconManagement,
            featureFlagger: MockFeatureFlagger(),
            settings: mockSettings,
            tld: TLD(),
            windowControllersManager: windowControllersManager,
            dataClearingPreferences: dataClearingPreferences,
            pixelFiring: pixelFiringMock
        )

        XCTAssertTrue(viewModel3.includeHistory, "Updated includeHistory should persist in mock settings")
    }

    @MainActor func testWhenIncludeCookiesAndSiteDataChanged_ThenSettingIsPersisted() {
        // Scenario: User toggles includeCookiesAndSiteData setting.
        // Action: Change includeCookiesAndSiteData value using mock settings.
        // Expectation: Mock settings are updated and used by subsequent ViewModel.

        let mockSettings = MockFireDialogViewSettings()

        let viewModel1 = FireDialogViewModel(
            fireViewModel: .init(fire: fire),
            tabCollectionViewModel: tabCollectionVM,
            historyCoordinating: historyCoordinator,
            aiChatHistoryCleaner: aiChatHistoryCleaner,
            fireproofDomains: fireproofDomains,
            faviconManagement: fire.faviconManagement,
            featureFlagger: MockFeatureFlagger(),
            settings: mockSettings,
            tld: TLD(),
            windowControllersManager: windowControllersManager,
            dataClearingPreferences: dataClearingPreferences,
            pixelFiring: pixelFiringMock
        )

        viewModel1.includeCookiesAndSiteData = false

        XCTAssertEqual(mockSettings.lastIncludeCookiesAndSiteDataState, false, "Mock settings should be updated")

        let viewModel2 = FireDialogViewModel(
            fireViewModel: .init(fire: fire),
            tabCollectionViewModel: tabCollectionVM,
            historyCoordinating: historyCoordinator,
            aiChatHistoryCleaner: aiChatHistoryCleaner,
            fireproofDomains: fireproofDomains,
            faviconManagement: fire.faviconManagement,
            featureFlagger: MockFeatureFlagger(),
            settings: mockSettings,
            tld: TLD(),
            windowControllersManager: windowControllersManager,
            dataClearingPreferences: dataClearingPreferences,
            pixelFiring: pixelFiringMock
        )

        XCTAssertFalse(viewModel2.includeCookiesAndSiteData, "includeCookiesAndSiteData should be loaded from mock settings")

        viewModel2.includeCookiesAndSiteData = true

        XCTAssertEqual(mockSettings.lastIncludeCookiesAndSiteDataState, true, "Mock settings should reflect new value")

        let viewModel3 = FireDialogViewModel(
            fireViewModel: .init(fire: fire),
            tabCollectionViewModel: tabCollectionVM,
            historyCoordinating: historyCoordinator,
            aiChatHistoryCleaner: aiChatHistoryCleaner,
            fireproofDomains: fireproofDomains,
            faviconManagement: fire.faviconManagement,
            featureFlagger: MockFeatureFlagger(),
            settings: mockSettings,
            tld: TLD(),
            windowControllersManager: windowControllersManager,
            dataClearingPreferences: dataClearingPreferences,
            pixelFiring: pixelFiringMock
        )

        XCTAssertTrue(viewModel3.includeCookiesAndSiteData, "Updated includeCookiesAndSiteData should persist in mock settings")
    }

    @MainActor func testWhenIncludeChatHistoryChanged_ThenSettingIsPersisted() {
        // Scenario: User toggles includeChatHistory setting.
        // Action: Change includeChatHistorySetting value using mock settings.
        // Expectation: Mock settings are updated and used by subsequent ViewModel.

        let mockSettings = MockFireDialogViewSettings()

        let viewModel1 = FireDialogViewModel(
            fireViewModel: .init(fire: fire),
            tabCollectionViewModel: tabCollectionVM,
            historyCoordinating: historyCoordinator,
            aiChatHistoryCleaner: MockAIChatHistoryCleaner(showCleanOption: true),
            fireproofDomains: fireproofDomains,
            faviconManagement: fire.faviconManagement,
            featureFlagger: MockFeatureFlagger(),
            clearingOption: .allData,
            settings: mockSettings,
            tld: TLD(),
            windowControllersManager: windowControllersManager,
            dataClearingPreferences: dataClearingPreferences,
            pixelFiring: pixelFiringMock
        )

        viewModel1.includeChatHistorySetting = true

        XCTAssertEqual(mockSettings.lastIncludeChatHistoryState, true, "Mock settings should be updated")

        let viewModel2 = FireDialogViewModel(
            fireViewModel: .init(fire: fire),
            tabCollectionViewModel: tabCollectionVM,
            historyCoordinating: historyCoordinator,
            aiChatHistoryCleaner: MockAIChatHistoryCleaner(showCleanOption: true),
            fireproofDomains: fireproofDomains,
            faviconManagement: fire.faviconManagement,
            featureFlagger: MockFeatureFlagger(),
            clearingOption: .allData,
            settings: mockSettings,
            tld: TLD(),
            windowControllersManager: windowControllersManager,
            dataClearingPreferences: dataClearingPreferences,
            pixelFiring: pixelFiringMock
        )

        XCTAssertTrue(viewModel2.includeChatHistorySetting, "includeChatHistorySetting should be loaded from mock settings")

        viewModel2.includeChatHistorySetting = false

        XCTAssertEqual(mockSettings.lastIncludeChatHistoryState, false, "Mock settings should reflect new value")

        let viewModel3 = FireDialogViewModel(
            fireViewModel: .init(fire: fire),
            tabCollectionViewModel: tabCollectionVM,
            historyCoordinating: historyCoordinator,
            aiChatHistoryCleaner: MockAIChatHistoryCleaner(showCleanOption: true),
            fireproofDomains: fireproofDomains,
            faviconManagement: fire.faviconManagement,
            featureFlagger: MockFeatureFlagger(),
            clearingOption: .allData,
            settings: mockSettings,
            tld: TLD(),
            windowControllersManager: windowControllersManager,
            dataClearingPreferences: dataClearingPreferences,
            pixelFiring: pixelFiringMock
        )

        XCTAssertFalse(viewModel3.includeChatHistorySetting, "Updated includeChatHistorySetting should persist in mock settings")
    }

    @MainActor func testWhenAllSettingsChanged_ThenAllSettingsPersist() {
        // Scenario: User changes all settings at once.
        // Action: Modify all dialog settings using mock settings.
        // Expectation: All mock settings are updated and used by subsequent ViewModel.

        let mockSettings = MockFireDialogViewSettings()

        let viewModel1 = FireDialogViewModel(
            fireViewModel: .init(fire: fire),
            tabCollectionViewModel: tabCollectionVM,
            historyCoordinating: historyCoordinator,
            aiChatHistoryCleaner: MockAIChatHistoryCleaner(showCleanOption: true),
            fireproofDomains: fireproofDomains,
            faviconManagement: fire.faviconManagement,
            featureFlagger: MockFeatureFlagger(),
            settings: mockSettings,
            tld: TLD(),
            windowControllersManager: windowControllersManager,
            dataClearingPreferences: dataClearingPreferences,
            pixelFiring: pixelFiringMock
        )

        // Change all settings
        viewModel1.clearingOption = .currentWindow
        viewModel1.includeTabsAndWindows = false
        viewModel1.includeHistory = false
        viewModel1.includeCookiesAndSiteData = false
        viewModel1.includeChatHistorySetting = true

        // Verify all mock settings were updated
        XCTAssertEqual(mockSettings.lastSelectedClearingOption, .currentWindow)
        XCTAssertEqual(mockSettings.lastIncludeTabsAndWindowsState, false)
        XCTAssertEqual(mockSettings.lastIncludeHistoryState, false)
        XCTAssertEqual(mockSettings.lastIncludeCookiesAndSiteDataState, false)
        XCTAssertEqual(mockSettings.lastIncludeChatHistoryState, true)

        // Create new ViewModel with same mock settings
        let viewModel2 = FireDialogViewModel(
            fireViewModel: .init(fire: fire),
            tabCollectionViewModel: tabCollectionVM,
            historyCoordinating: historyCoordinator,
            aiChatHistoryCleaner: MockAIChatHistoryCleaner(showCleanOption: true),
            fireproofDomains: fireproofDomains,
            faviconManagement: fire.faviconManagement,
            featureFlagger: MockFeatureFlagger(),
            settings: mockSettings,
            tld: TLD(),
            windowControllersManager: windowControllersManager,
            dataClearingPreferences: dataClearingPreferences,
            pixelFiring: pixelFiringMock
        )

        // Verify all settings were loaded from mock settings
        XCTAssertEqual(viewModel2.clearingOption, .currentWindow, "clearingOption should be loaded from mock settings")
        XCTAssertFalse(viewModel2.includeTabsAndWindows, "includeTabsAndWindows should be loaded from mock settings")
        XCTAssertFalse(viewModel2.includeHistory, "includeHistory should be loaded from mock settings")
        XCTAssertFalse(viewModel2.includeCookiesAndSiteData, "includeCookiesAndSiteData should be loaded from mock settings")
        XCTAssertTrue(viewModel2.includeChatHistorySetting, "includeChatHistorySetting should be loaded from mock settings")
    }

    @MainActor func testWhenViewModelInitializedWithExplicitSettings_ThenExplicitSettingsOverridePersisted() {
        // Scenario: ViewModel initialized with explicit parameters should override mock settings values.
        // Action: Create ViewModel with mock settings, then create new one with explicit overrides.
        // Expectation: Explicit parameters take precedence over mock settings.

        let mockSettings = MockFireDialogViewSettings(
            lastSelectedClearingOption: .allData,
            lastIncludeTabsAndWindowsState: false,
            lastIncludeHistoryState: false,
            lastIncludeCookiesAndSiteDataState: false,
            lastIncludeChatHistoryState: true
        )

        // Create ViewModel with explicit overrides
        let viewModel = FireDialogViewModel(
            fireViewModel: .init(fire: fire),
            tabCollectionViewModel: tabCollectionVM,
            historyCoordinating: historyCoordinator,
            aiChatHistoryCleaner: MockAIChatHistoryCleaner(showCleanOption: true),
            fireproofDomains: fireproofDomains,
            faviconManagement: fire.faviconManagement,
            featureFlagger: MockFeatureFlagger(),
            clearingOption: .currentTab,
            includeTabsAndWindows: true,
            includeHistory: true,
            includeCookiesAndSiteData: true,
            includeChatHistory: false,
            settings: mockSettings,
            tld: TLD(),
            windowControllersManager: windowControllersManager,
            dataClearingPreferences: dataClearingPreferences,
            pixelFiring: pixelFiringMock
        )

        // Verify explicit parameters override mock settings
        XCTAssertEqual(viewModel.clearingOption, .currentTab, "Explicit clearingOption should override mock settings")
        XCTAssertTrue(viewModel.includeTabsAndWindows, "Explicit includeTabsAndWindows should override mock settings")
        XCTAssertTrue(viewModel.includeHistory, "Explicit includeHistory should override mock settings")
        XCTAssertTrue(viewModel.includeCookiesAndSiteData, "Explicit includeCookiesAndSiteData should override mock settings")
        XCTAssertFalse(viewModel.includeChatHistorySetting, "Explicit includeChatHistory should override mock settings")
    }

    @MainActor func testWhenSettingsPersisted_ThenDefaultsUsedWhenNoPersistedValues() {
        // Scenario: Fresh start with no persisted settings (empty mock).
        // Action: Create ViewModel with empty mock settings.
        // Expectation: Default values are used.

        let mockSettings = MockFireDialogViewSettings()

        let viewModel = FireDialogViewModel(
            fireViewModel: .init(fire: fire),
            tabCollectionViewModel: tabCollectionVM,
            historyCoordinating: historyCoordinator,
            aiChatHistoryCleaner: MockAIChatHistoryCleaner(showCleanOption: true),
            fireproofDomains: fireproofDomains,
            faviconManagement: fire.faviconManagement,
            featureFlagger: MockFeatureFlagger(),
            settings: mockSettings,
            tld: TLD(),
            windowControllersManager: windowControllersManager,
            dataClearingPreferences: dataClearingPreferences,
            pixelFiring: pixelFiringMock
        )

        // Verify default values
        XCTAssertEqual(viewModel.clearingOption, .currentTab, "Default clearingOption should be .currentTab")
        XCTAssertTrue(viewModel.includeTabsAndWindows, "Default includeTabsAndWindows should be true")
        XCTAssertTrue(viewModel.includeHistory, "Default includeHistory should be true")
        XCTAssertTrue(viewModel.includeCookiesAndSiteData, "Default includeCookiesAndSiteData should be true")
        XCTAssertFalse(viewModel.includeChatHistorySetting, "Default includeChatHistorySetting should be false")
        XCTAssertTrue(viewModel.isSectionsExpanded, "Default isSectionsExpanded should be true")
    }

    // MARK: - Sections expanded state

    @MainActor func testWhenNoPersistedSectionsExpandedState_ThenSectionsAreExpanded() {
        // Scenario: The user never used the expand/collapse button and never cleared data.
        // Action: Create ViewModel with empty mock settings.
        // Expectation: Sections are expanded, and nothing is stored yet.

        let mockSettings = MockFireDialogViewSettings()

        let viewModel = makeViewModel(settings: mockSettings)

        XCTAssertTrue(viewModel.isSectionsExpanded, "Sections should be expanded by default")
        XCTAssertNil(mockSettings.lastSectionsExpandedState, "Initialization should not store the default state")
    }

    @MainActor func testWhenSectionsExpandedChanged_ThenSettingIsPersistedAndUsedByNextDialog() {
        // Scenario: The user collapses the sections, then expands them again.
        // Action: Change isSectionsExpanded, creating a new ViewModel after each change.
        // Expectation: Mock settings hold the last value, and the next ViewModel uses it.

        let mockSettings = MockFireDialogViewSettings()

        let viewModel1 = makeViewModel(settings: mockSettings)
        viewModel1.isSectionsExpanded = false

        XCTAssertEqual(mockSettings.lastSectionsExpandedState, false, "Mock settings should be updated")

        let viewModel2 = makeViewModel(settings: mockSettings)

        XCTAssertFalse(viewModel2.isSectionsExpanded, "isSectionsExpanded should be loaded from mock settings")

        viewModel2.isSectionsExpanded = true

        XCTAssertEqual(mockSettings.lastSectionsExpandedState, true, "Mock settings should reflect new value")

        let viewModel3 = makeViewModel(settings: mockSettings)

        XCTAssertTrue(viewModel3.isSectionsExpanded, "Updated isSectionsExpanded should persist in mock settings")
    }

    @MainActor func testWhenDataClearingConfirmedAndUserNeverChangedSectionsState_ThenSectionsCollapseForNextDialog() {
        // Scenario: The user clears data for the first time without using the expand/collapse button.
        // Action: Confirm data clearing on a ViewModel with empty mock settings.
        // Expectation: The collapsed state is stored, and the next ViewModel is collapsed.

        let mockSettings = MockFireDialogViewSettings()

        let viewModel1 = makeViewModel(settings: mockSettings)
        XCTAssertTrue(viewModel1.isSectionsExpanded, "First dialog should be expanded")

        viewModel1.didConfirmDataClearing()

        XCTAssertEqual(mockSettings.lastSectionsExpandedState, false, "First data clearing should store the collapsed state")

        let viewModel2 = makeViewModel(settings: mockSettings)

        XCTAssertFalse(viewModel2.isSectionsExpanded, "Dialogs after the first data clearing should be collapsed")
    }

    @MainActor func testWhenDataClearingConfirmedAndUserExpandedSections_ThenExpandedStateIsKept() {
        // Scenario: The user keeps the sections expanded with the expand/collapse button, then clears data.
        // Action: Set isSectionsExpanded to true, then confirm data clearing.
        // Expectation: The user choice remains, and the next ViewModel is expanded.

        let mockSettings = MockFireDialogViewSettings()

        let viewModel1 = makeViewModel(settings: mockSettings)
        viewModel1.isSectionsExpanded = false
        viewModel1.isSectionsExpanded = true

        viewModel1.didConfirmDataClearing()

        XCTAssertEqual(mockSettings.lastSectionsExpandedState, true, "Data clearing should not overwrite the user choice")

        let viewModel2 = makeViewModel(settings: mockSettings)

        XCTAssertTrue(viewModel2.isSectionsExpanded, "Dialogs should keep the expanded state chosen by the user")
    }

    @MainActor func testWhenDataClearingConfirmedRepeatedlyAfterUserExpandedSections_ThenExpandedStateIsKept() {
        // Scenario: The user expands the sections after the first data clearing, then clears data again.
        // Action: Confirm data clearing, expand the sections, then confirm data clearing again.
        // Expectation: Later data clearings never overwrite the user choice.

        let mockSettings = MockFireDialogViewSettings()

        let viewModel1 = makeViewModel(settings: mockSettings)
        viewModel1.didConfirmDataClearing()

        let viewModel2 = makeViewModel(settings: mockSettings)
        XCTAssertFalse(viewModel2.isSectionsExpanded, "Second dialog should be collapsed")

        viewModel2.isSectionsExpanded = true
        viewModel2.didConfirmDataClearing()

        XCTAssertEqual(mockSettings.lastSectionsExpandedState, true, "Data clearing should not overwrite the user choice")

        let viewModel3 = makeViewModel(settings: mockSettings)

        XCTAssertTrue(viewModel3.isSectionsExpanded, "Third dialog should be expanded")
    }

    // MARK: - History (visits) toggle and details disclosure

    /// Modes where the user can choose whether the browsing history is deleted.
    private static let modesWithVisitsToggle: [FireDialogViewModel.Mode] = [
        .fireButton,
        .mainMenuAll
    ]

    /// Modes opened from the History view, where the records in scope are always deleted.
    private static let modesWithoutVisitsToggle: [FireDialogViewModel.Mode] = [
        .historyView(query: .rangeFilter(.all)),
        .historyView(query: .rangeFilter(.allSites)),
        .historyView(query: .rangeFilter(.today)),
        .historyView(query: .rangeFilter(.yesterday)),
        .historyView(query: .rangeFilter(.monday)),
        .historyView(query: .rangeFilter(.older)),
        .historyView(query: .dateFilter(Date())),
        .historyView(query: .searchTerm("duck")),
        .historyView(query: .domainFilter(["example.com"])),
        .historyView(query: .domainFilter(["example.com", "duckduckgo.com"])),
        .historyView(query: .visits([])),
        .historyView(query: .visits([VisitIdentifier(uuid: UUID().uuidString, url: URL(string: "https://example.com")!, date: Date())]))
    ]

    /// All modes the dialog supports.
    private static var allModes: [FireDialogViewModel.Mode] {
        modesWithVisitsToggle + modesWithoutVisitsToggle
    }

    @MainActor func testWhenModeIsFireButtonOrMainMenu_ThenVisitsToggleIsShown() {
        // Scenario: The dialog is opened from the fire button or the main menu, neither of which is
        // scoped to a part of the history.
        // Expectation: The History toggle is visible, so the user can exclude the browsing history
        // and delete only the site data.

        for mode in Self.modesWithVisitsToggle {
            XCTAssertTrue(mode.shouldShowVisitsToggle, "\(mode) should show the History toggle")
        }
    }

    @MainActor func testWhenModeComesFromTheHistoryView_ThenVisitsToggleIsHidden() {
        // Scenario: The user deletes a section, a site, or selected items in the History view.
        // Expectation: The History toggle is hidden. The records in scope are the subject of the
        // deletion, so the user cannot exclude them from it.

        for mode in Self.modesWithoutVisitsToggle {
            XCTAssertFalse(mode.shouldShowVisitsToggle, "\(mode) should not show the History toggle")
        }
    }

    @MainActor func testWhenVisitsToggleIsHidden_ThenHistoryIsDeletedRegardlessOfThePersistedSetting() {
        // Scenario: The user turned the History toggle off in an earlier dialog, then deletes
        // a section, a site, or selected items in the History view.
        // Expectation: The records in scope are deleted. The dialog shows no History toggle, so the
        // earlier choice must not silently reduce the deletion to the site data.

        let mockSettings = MockFireDialogViewSettings(lastIncludeHistoryState: false)

        for mode in Self.modesWithoutVisitsToggle {
            let viewModel = makeViewModel(settings: mockSettings, mode: mode)

            XCTAssertFalse(viewModel.includeHistory, "\(mode) should keep the persisted setting")
            XCTAssertTrue(viewModel.shouldDeleteHistory, "\(mode) should delete the records in scope anyway")
        }
    }

    @MainActor func testWhenVisitsToggleIsShown_ThenHistoryDeletionFollowsTheToggle() {
        // Scenario: The dialog has a History toggle.
        // Expectation: The history is deleted only when the toggle is on.

        for mode in Self.modesWithVisitsToggle {
            let excludingHistory = makeViewModel(settings: MockFireDialogViewSettings(lastIncludeHistoryState: false), mode: mode)
            XCTAssertFalse(excludingHistory.shouldDeleteHistory, "\(mode) should not delete the history")

            let includingHistory = makeViewModel(settings: MockFireDialogViewSettings(lastIncludeHistoryState: true), mode: mode)
            XCTAssertTrue(includingHistory.shouldDeleteHistory, "\(mode) should delete the history")
        }
    }

    @MainActor func testDetailsDisclosureFollowsVisitsToggle() {
        // Scenario: Any dialog mode.
        // Expectation: The "Choose what to delete" disclosure control appears only together with
        // the History toggle. Without it, too few rows remain to make the sections worth hiding.

        for mode in Self.allModes {
            XCTAssertEqual(mode.shouldShowDetailsDisclosure, mode.shouldShowVisitsToggle, "\(mode)")
        }
    }

    @MainActor func testWhenModeHidesDetailsDisclosure_ThenSectionsAreShownExpanded() {
        // Scenario: A collapsed state is persisted, then a scoped history dialog is opened.
        // Expectation: The sections are shown expanded. The dialog has no disclosure control,
        // so a collapsed state would leave the user with no way to expand them.

        let mockSettings = MockFireDialogViewSettings(lastSectionsExpandedState: false)

        for mode in Self.modesWithoutVisitsToggle {
            let viewModel = makeViewModel(settings: mockSettings, mode: mode)

            XCTAssertFalse(viewModel.isSectionsExpanded, "\(mode) should keep the persisted state")
            XCTAssertTrue(viewModel.shouldShowSectionsExpanded, "\(mode) should still show the sections expanded")
        }
    }

    @MainActor func testWhenModeShowsDetailsDisclosure_ThenSectionsFollowPersistedState() {
        // Scenario: The dialog has a disclosure control.
        // Expectation: The sections follow the persisted expanded state.

        for mode in Self.modesWithVisitsToggle {
            let collapsedViewModel = makeViewModel(settings: MockFireDialogViewSettings(lastSectionsExpandedState: false), mode: mode)
            XCTAssertFalse(collapsedViewModel.shouldShowSectionsExpanded, "\(mode) should stay collapsed")

            let expandedViewModel = makeViewModel(settings: MockFireDialogViewSettings(lastSectionsExpandedState: true), mode: mode)
            XCTAssertTrue(expandedViewModel.shouldShowSectionsExpanded, "\(mode) should stay expanded")
        }
    }

    // MARK: - Delete button enablement

    @MainActor func testWhenVisitsToggleIsHiddenAndHistoryWasTurnedOffEarlier_ThenDeleteStaysEnabled() {
        // Scenario: An earlier dialog left both History and Cookies off. The user then selects
        // history items in the History view and deletes them.
        // Expectation: Delete stays enabled. The dialog shows no History toggle, so deleting the
        // selected items is exactly what the button confirms, and the earlier choice must not
        // leave the user unable to delete them.

        let mockSettings = MockFireDialogViewSettings(lastIncludeHistoryState: false,
                                                      lastIncludeCookiesAndSiteDataState: false)
        let entry = makeHistoryEntry(url: "https://example.com")
        let visits = [Visit(date: Date(), identifier: entry.url, historyEntry: entry)]

        let viewModel = makeViewModel(settings: mockSettings,
                                      mode: .historyView(query: .visits([makeVisitIdentifier(url: "https://example.com")])),
                                      clearingOption: .allData,
                                      scopeVisits: visits,
                                      isFireDialogSimplified: true)

        XCTAssertFalse(viewModel.includeHistory, "The persisted setting should stay off")
        XCTAssertFalse(viewModel.includeCookiesAndSiteData, "The persisted setting should stay off")
        XCTAssertTrue(viewModel.shouldDeleteHistory, "The selected items are deleted anyway")
        XCTAssertTrue(viewModel.isDeleteEnabled, "Delete should stay enabled")
    }

    @MainActor func testWhenNothingIsSelectedForDeletion_ThenDeleteIsDisabled() {
        // Scenario: The dialog offers all the toggles, and the user turned them all off.
        // Expectation: Delete is disabled, because confirming would delete nothing.

        let mockSettings = MockFireDialogViewSettings(lastIncludeTabsAndWindowsState: false,
                                                      lastIncludeHistoryState: false,
                                                      lastIncludeCookiesAndSiteDataState: false,
                                                      lastIncludeChatHistoryState: false)

        let viewModel = makeViewModel(settings: mockSettings, mode: .fireButton, isFireDialogSimplified: true)

        XCTAssertFalse(viewModel.isDeleteEnabled, "Delete should be disabled when nothing is deleted")
    }

    @MainActor func testWhenOnlyClosingTabsIsSelected_ThenDeleteIsEnabled() {
        // Scenario: The user turned every data toggle off, but keeps closing the tabs.
        // Expectation: Delete stays enabled, because closing the tabs is still an action.

        let mockSettings = MockFireDialogViewSettings(lastIncludeTabsAndWindowsState: true,
                                                      lastIncludeHistoryState: false,
                                                      lastIncludeCookiesAndSiteDataState: false,
                                                      lastIncludeChatHistoryState: false)

        let viewModel = makeViewModel(settings: mockSettings, mode: .fireButton, isFireDialogSimplified: true)

        XCTAssertTrue(viewModel.isDeleteEnabled, "Delete should stay enabled to close the tabs")
    }

    // MARK: - Current tab scope

    @MainActor func testWhenCurrentTabHasNoDataToDelete_ThenTheScopeIsDisabledAndAllDataIsUsed() {
        // Scenario: The fire button is used on a new tab page that was never navigated away from.
        // Expectation: The tab holds nothing to delete, so the scope is disabled and the dialog
        // uses All data. The stored last selected scope stays untouched, so the next dialog on a
        // website tab starts from the user's own choice again.

        let mockSettings = MockFireDialogViewSettings(lastSelectedClearingOption: .currentTab)
        selectNewTabPageTab()

        let viewModel = makeViewModel(tabCollectionViewModel: tabCollectionVM, settings: mockSettings)

        XCTAssertFalse(viewModel.isCurrentTabOptionEnabled, "The current tab scope should be disabled")
        XCTAssertEqual(viewModel.clearingOption, .allData, "The dialog should use All data")
        XCTAssertEqual(mockSettings.lastSelectedClearingOption, .currentTab, "The user choice should stay stored")
    }

    @MainActor func testWhenCurrentTabShowsAWebsite_ThenTheScopeStaysEnabled() {
        // Scenario: The fire button is used on a tab showing a website.
        // Expectation: The tab holds data to delete, so the scope stays available and selected.

        let mockSettings = MockFireDialogViewSettings(lastSelectedClearingOption: .currentTab)
        tabCollectionVM.append(tab: makeTab(url: "https://example.com".url!))
        tabCollectionVM.select(at: .unpinned(1))

        let viewModel = makeViewModel(tabCollectionViewModel: tabCollectionVM, settings: mockSettings)

        XCTAssertTrue(viewModel.isCurrentTabOptionEnabled, "The current tab scope should be available")
        XCTAssertEqual(viewModel.clearingOption, .currentTab, "The dialog should keep the user choice")
    }

    @MainActor func testWhenCurrentTabHasNoVisits_ThenSiteDataCanBeDeletedWithoutClosingTheTab() {
        let settings = MockFireDialogViewSettings(lastSelectedClearingOption: .currentTab)
        tabCollectionVM.append(tab: makeTab(url: "http://www.example.com".url!, historyMock: HistoryTabExtensionMock()))
        tabCollectionVM.select(at: .unpinned(1))

        let viewModel = makeViewModel(tabCollectionViewModel: tabCollectionVM, settings: settings)
        viewModel.includeTabsAndWindows = false

        XCTAssertEqual(viewModel.clearingOption, .currentTab)
        XCTAssertTrue(viewModel.historyVisits.isEmpty)
        XCTAssertEqual(viewModel.selectedCookieDomainsForScope, ["example.com"])
        XCTAssertTrue(viewModel.isDeleteEnabled)

        viewModel.includeCookiesAndSiteData = false
        XCTAssertFalse(viewModel.isDeleteEnabled)
    }

    @MainActor func testWhenCurrentTabIsFireproofedAndHasNoVisits_ThenDeleteRequiresClosingTheTab() {
        makeFireproofDomains(["example.com"])
        let settings = MockFireDialogViewSettings(lastSelectedClearingOption: .currentTab, lastIncludeTabsAndWindowsState: false)
        tabCollectionVM.append(tab: makeTab(url: "https://www.example.com".url!, historyMock: HistoryTabExtensionMock()))
        tabCollectionVM.select(at: .unpinned(1))

        let viewModel = makeViewModel(tabCollectionViewModel: tabCollectionVM, settings: settings)

        XCTAssertEqual(viewModel.clearingOption, .currentTab)
        XCTAssertEqual(viewModel.fireproofed.map(\.domain), ["example.com"])
        XCTAssertTrue(viewModel.selectedCookieDomainsForScope.isEmpty)
        XCTAssertFalse(viewModel.isDeleteEnabled)

        viewModel.includeTabsAndWindows = true
        XCTAssertTrue(viewModel.isDeleteEnabled)
    }

    @MainActor func testWhenCurrentTabWasAlreadyBurned_ThenTheScopeStaysEnabled() {
        // Scenario: The fire button is used again on a tab that was burned, and that stayed open.
        // The visits of such a tab are no longer in history.
        // Expectation: The dialog keeps the scope, and never switches to All data.

        let mockSettings = MockFireDialogViewSettings(lastSelectedClearingOption: .currentTab)
        let historyMock = HistoryTabExtensionMock()
        historyMock.localHistory = [Visit(date: Date(), identifier: "https://example.com".url!, historyEntry: nil)]
        tabCollectionVM.append(tab: makeTab(url: "https://example.com".url!, historyMock: historyMock))
        tabCollectionVM.select(at: .unpinned(1))

        let viewModel = makeViewModel(tabCollectionViewModel: tabCollectionVM, settings: mockSettings)

        XCTAssertTrue(viewModel.isCurrentTabOptionEnabled, "The current tab scope should be available")
        XCTAssertEqual(viewModel.clearingOption, .currentTab, "The dialog should keep the user choice")
        XCTAssertEqual(mockSettings.lastSelectedClearingOption, .currentTab, "The user choice should stay stored")

        viewModel.includeTabsAndWindows = false
        XCTAssertTrue(viewModel.historyVisits.isEmpty)
        XCTAssertEqual(viewModel.selectedCookieDomainsForScope, ["example.com"])
        XCTAssertTrue(viewModel.isDeleteEnabled)
    }

    @MainActor func testWhenCurrentTabHasVisitsWithoutHistoryItems_ThenOnlyTheOtherVisitsAreCounted() {
        // Scenario: A tab that was burned, and that was then used to visit another website. The
        // burned visits are no longer in history, and the new visit is.
        // Expectation: The current tab scope counts the new visit only.

        let historyMock = HistoryTabExtensionMock()
        let entry = makeHistoryEntry(url: "https://example.com")
        historyMock.localHistory = [
            Visit(date: Date(), identifier: "https://burned.com".url!, historyEntry: nil),
            Visit(date: Date(), identifier: entry.url, historyEntry: entry)
        ]
        tabCollectionVM.append(tab: makeTab(url: "https://example.com".url!, historyMock: historyMock))
        tabCollectionVM.select(at: .unpinned(1))

        let viewModel = makeViewModel(with: tabCollectionVM, clearingOption: .currentTab)

        XCTAssertEqual(viewModel.historyItemsCountForCurrentScope, 1, "A visit without a history item should not be counted")
        XCTAssertEqual(viewModel.historyVisits.first?.historyEntry?.url, entry.url)
    }

    @MainActor func testWhenCurrentTabHasNoDataToDeleteAndAllDataWasSelected_ThenNothingChanges() {
        // Scenario: The user already chose All data, then uses the fire button on a new tab page.
        // Expectation: The scope is disabled, and the stored choice stays as it is.

        let mockSettings = MockFireDialogViewSettings(lastSelectedClearingOption: .allData)
        selectNewTabPageTab()

        let viewModel = makeViewModel(tabCollectionViewModel: tabCollectionVM, settings: mockSettings)

        XCTAssertFalse(viewModel.isCurrentTabOptionEnabled, "The current tab scope should be disabled")
        XCTAssertEqual(viewModel.clearingOption, .allData)
        XCTAssertEqual(mockSettings.lastSelectedClearingOption, .allData, "The user choice should stay stored")
    }

    @MainActor func testWhenTheCurrentTabScopeIsDisabled_ThenTheDialogUsesAllDataWithoutStoringIt() {
        // Scenario: The tab holds nothing to delete, which also covers a tab that cannot go back
        // or forward. The state comes from the caller here, because a unit test cannot navigate.
        // Expectation: The dialog uses All data, and the stored scope stays untouched.

        let mockSettings = MockFireDialogViewSettings(lastSelectedClearingOption: .currentTab)

        let viewModel = makeViewModel(tabCollectionViewModel: tabCollectionVM,
                                      settings: mockSettings,
                                      isCurrentTabOptionEnabled: false)

        XCTAssertFalse(viewModel.isCurrentTabOptionEnabled)
        XCTAssertEqual(viewModel.clearingOption, .allData)
        XCTAssertEqual(mockSettings.lastSelectedClearingOption, .currentTab, "The user choice should stay stored")
    }

    @MainActor func testWhenSimplifiedDialogIsOff_ThenTheCurrentTabScopeStaysEnabled() {
        // Scenario: The legacy dialog is used on a tab that holds nothing to delete.
        // Expectation: Nothing changes. Disabling the scope belongs to the new dialog only.

        let mockSettings = MockFireDialogViewSettings(lastSelectedClearingOption: .currentTab)
        selectNewTabPageTab()

        let viewModel = makeViewModel(tabCollectionViewModel: tabCollectionVM,
                                      settings: mockSettings,
                                      isFireDialogSimplified: false)

        XCTAssertTrue(viewModel.isCurrentTabOptionEnabled, "The legacy dialog should keep the scope")
        XCTAssertEqual(viewModel.clearingOption, .currentTab, "The legacy dialog should keep the user choice")
    }

    @MainActor func testWhenSimplifiedDialogIsOffAndTheCallerDisablesTheScope_ThenTheScopeStaysEnabled() {
        // Scenario: The legacy dialog, with the caller reporting a tab without data to delete.
        // Expectation: The flag decides, so the legacy dialog keeps the scope and the user choice.

        let mockSettings = MockFireDialogViewSettings(lastSelectedClearingOption: .currentTab)

        let viewModel = makeViewModel(tabCollectionViewModel: tabCollectionVM,
                                      settings: mockSettings,
                                      isCurrentTabOptionEnabled: false,
                                      isFireDialogSimplified: false)

        XCTAssertTrue(viewModel.isCurrentTabOptionEnabled)
        XCTAssertEqual(viewModel.clearingOption, .currentTab)
    }

    // MARK: - Closing tabs and windows

    /// Modes where the user can choose whether the tabs and windows are closed.
    private static let modesWithCloseTabsToggle: [FireDialogViewModel.Mode] = [
        .fireButton,
        .mainMenuAll,
        .historyView(query: .rangeFilter(.all)),
        .historyView(query: .rangeFilter(.allSites)),
        .historyView(query: .rangeFilter(.today))
    ]

    /// Modes scoped to history that no open tab shows, so there is nothing to close.
    private static let modesWithoutCloseTabsToggle: [FireDialogViewModel.Mode] = [
        .historyView(query: .rangeFilter(.yesterday)),
        .historyView(query: .rangeFilter(.monday)),
        .historyView(query: .rangeFilter(.older)),
        .historyView(query: .dateFilter(Date())),
        .historyView(query: .searchTerm("duck")),
        .historyView(query: .domainFilter(["example.com"])),
        .historyView(query: .visits([]))
    ]

    @MainActor func testCloseTabsToggleVisibilityPerMode() {
        // Scenario: Any dialog mode.
        // Expectation: Only the modes that can delete data shown by an open tab offer the toggle.

        for mode in Self.modesWithCloseTabsToggle {
            XCTAssertTrue(mode.shouldShowCloseTabsToggle, "\(mode) should show the Close tabs toggle")
        }
        for mode in Self.modesWithoutCloseTabsToggle {
            XCTAssertFalse(mode.shouldShowCloseTabsToggle, "\(mode) should not show the Close tabs toggle")
        }
    }

    @MainActor func testWhenCloseTabsToggleIsHidden_ThenTabsAndWindowsStayOpen() {
        // Scenario: An earlier dialog left the Close tabs toggle on, then a dialog without that
        // toggle is opened.
        // Expectation: The tabs and windows stay open. The dialog shows no toggle, so the earlier
        // choice must not close them behind the user's back.

        let mockSettings = MockFireDialogViewSettings(lastIncludeTabsAndWindowsState: true)

        for mode in Self.modesWithoutCloseTabsToggle {
            let viewModel = makeViewModel(settings: mockSettings, mode: mode)

            XCTAssertTrue(viewModel.includeTabsAndWindows, "\(mode) should keep the persisted setting")
            XCTAssertFalse(viewModel.shouldCloseTabsAndWindows, "\(mode) should not close tabs and windows")
        }
    }

    @MainActor func testWhenCloseTabsToggleIsShown_ThenClosingFollowsTheToggle() {
        // Scenario: The dialog has a Close tabs toggle.
        // Expectation: The tabs and windows are closed only when the toggle is on.

        for mode in Self.modesWithCloseTabsToggle {
            let keepingTabs = makeViewModel(settings: MockFireDialogViewSettings(lastIncludeTabsAndWindowsState: false), mode: mode)
            XCTAssertFalse(keepingTabs.shouldCloseTabsAndWindows, "\(mode) should keep tabs and windows open")

            let closingTabs = makeViewModel(settings: MockFireDialogViewSettings(lastIncludeTabsAndWindowsState: true), mode: mode)
            XCTAssertTrue(closingTabs.shouldCloseTabsAndWindows, "\(mode) should close tabs and windows")
        }
    }

    // MARK: - Dialog title for selected history items

    @MainActor func testWhenModeIsSelectedVisits_ThenDialogTitleShowsTheNumberOfItems() {
        // Scenario: The user selects history items in the History view and deletes them.
        // Expectation: The dialog title shows how many items are deleted.

        let mode = FireDialogViewModel.Mode.historyView(query: .visits([
            makeVisitIdentifier(url: "https://example.com"),
            makeVisitIdentifier(url: "https://duckduckgo.com"),
            makeVisitIdentifier(url: "https://spreadprivacy.com")
        ]))

        XCTAssertEqual(mode.titleInCompactDialog, UserText.fireDialogHistoryItemsTitle(3))
        XCTAssertEqual(mode.titleInCompactDialog, "Delete 3 History items?")
    }

    @MainActor func testWhenModeIsSingleSelectedVisit_ThenDialogTitleShowsOneItem() {
        // Scenario: The user selects a single history item and deletes it.
        // Expectation: The dialog title shows a count of one.

        let mode = FireDialogViewModel.Mode.historyView(query: .visits([
            makeVisitIdentifier(url: "https://example.com")
        ]))

        XCTAssertEqual(mode.titleInCompactDialog, UserText.fireDialogHistoryItemsTitle(1))
    }

    @MainActor func testWhenSelectedVisitsShareHistoryEntry_ThenDialogTitleCountsTheEntryOnce() {
        // Scenario: The user selects several visits of the same page, made on different days.
        // Expectation: The title counts the history entry once, because deleting any of its
        // visits deletes the same entry.

        let uuid = UUID().uuidString
        let mode = FireDialogViewModel.Mode.historyView(query: .visits([
            .init(uuid: uuid, url: URL(string: "https://example.com")!, date: Date()),
            .init(uuid: uuid, url: URL(string: "https://example.com")!, date: Date().addingTimeInterval(-.days(1))),
            makeVisitIdentifier(url: "https://duckduckgo.com")
        ]))

        XCTAssertEqual(mode.titleInCompactDialog, UserText.fireDialogHistoryItemsTitle(2))
    }

    @MainActor func testWhenNoVisitsAreSelected_ThenDialogTitleShowsZeroItems() {
        // Scenario: The mode carries an empty selection.
        // Expectation: The title renders without crashing and shows a count of zero.

        let mode = FireDialogViewModel.Mode.historyView(query: .visits([]))

        XCTAssertEqual(mode.titleInCompactDialog, UserText.fireDialogHistoryItemsTitle(0))
    }

    @MainActor func testWhenSimplifiedDialogIsOff_ThenSelectedVisitsKeepTheGenericDialogTitle() {
        // Scenario: The user deletes selected history items while the simplified dialog is off.
        // Expectation: The legacy dialog keeps the generic title. The history item count title
        // belongs to the new dialog only.

        let mode = FireDialogViewModel.Mode.historyView(query: .visits([
            makeVisitIdentifier(url: "https://example.com"),
            makeVisitIdentifier(url: "https://duckduckgo.com")
        ]))

        let viewModel = makeViewModel(settings: MockFireDialogViewSettings(), mode: mode, isFireDialogSimplified: false)

        XCTAssertEqual(viewModel.dialogTitle, UserText.fireDialogTitle)
    }

    @MainActor func testWhenSimplifiedDialogIsOn_ThenSelectedVisitsShowTheNumberOfItems() {
        // Scenario: The user deletes selected history items while the simplified dialog is on.
        // Expectation: The dialog title shows how many items are deleted.

        let mode = FireDialogViewModel.Mode.historyView(query: .visits([
            makeVisitIdentifier(url: "https://example.com"),
            makeVisitIdentifier(url: "https://duckduckgo.com")
        ]))

        let viewModel = makeViewModel(settings: MockFireDialogViewSettings(), mode: mode, isFireDialogSimplified: true)

        XCTAssertEqual(viewModel.dialogTitle, UserText.fireDialogHistoryItemsTitle(2))
    }

    @MainActor func testDialogTitleFollowsTheDialogTheFlagSelects() {
        // Scenario: Any mode other than a history item selection.
        // Expectation: Each dialog shows the title of its own kind. The view model must not hand the
        // legacy dialog a title that only the compact dialog defines.

        for mode in Self.allModes where !mode.isVisitsSelection {
            let legacy = makeViewModel(settings: MockFireDialogViewSettings(), mode: mode, isFireDialogSimplified: false)
            XCTAssertEqual(legacy.dialogTitle, mode.titleInLegacyDialog, "\(mode)")

            let simplified = makeViewModel(settings: MockFireDialogViewSettings(), mode: mode, isFireDialogSimplified: true)
            XCTAssertEqual(simplified.dialogTitle, mode.titleInCompactDialog, "\(mode)")
        }
    }

    @MainActor func testDialogTitlesOfOtherHistoryViewModesAreUnchanged() {
        // Scenario: The other History view entry points.
        // Expectation: Their titles keep using the History view delete dialog titles.

        XCTAssertEqual(FireDialogViewModel.Mode.historyView(query: .rangeFilter(.all)).titleInCompactDialog,
                       HistoryViewDeleteDialogModel.DeleteMode.all.title)
        XCTAssertEqual(FireDialogViewModel.Mode.historyView(query: .rangeFilter(.allSites)).titleInCompactDialog,
                       HistoryViewDeleteDialogModel.DeleteMode.all.title)
        XCTAssertEqual(FireDialogViewModel.Mode.historyView(query: .rangeFilter(.today)).titleInCompactDialog,
                       HistoryViewDeleteDialogModel.DeleteMode.today.title)
        XCTAssertEqual(FireDialogViewModel.Mode.historyView(query: .rangeFilter(.yesterday)).titleInCompactDialog,
                       HistoryViewDeleteDialogModel.DeleteMode.yesterday.title)
        XCTAssertEqual(FireDialogViewModel.Mode.historyView(query: .rangeFilter(.older)).titleInCompactDialog,
                       HistoryViewDeleteDialogModel.DeleteMode.older.title)
    }

    @MainActor func testWhenModeIsASearchTerm_ThenDialogTitleIsGeneric() {
        // Scenario: The user deletes the results of a History view search.
        // Expectation: The dialog falls back to the generic title. A search term has no title of
        // its own that would describe the scope of the deletion.

        XCTAssertEqual(FireDialogViewModel.Mode.historyView(query: .searchTerm("duck")).titleInCompactDialog,
                       UserText.fireDialogTitle)
    }

    // MARK: - Dialog title for History view day sections

    @MainActor func testWhenModeIsAWeekdaySection_ThenDialogTitleShowsThatDay() {
        // Scenario: The user deletes one of the weekday sections of the History view. Those sections
        // cover the 2-7 days before today, so each of them stands for a single date.
        // Expectation: The title names that date, the same way the History view delete dialog does.
        // Before, every weekday section fell back to the generic "Delete Browsing Data" title.

        let weekdays: [DataModel.HistoryRange] = [.sunday, .monday, .tuesday, .wednesday, .thursday, .friday, .saturday]

        for weekday in weekdays {
            guard let date = weekday.date(for: Date()) else {
                XCTFail("\(weekday) should stand for a single date")
                continue
            }

            XCTAssertEqual(FireDialogViewModel.Mode.historyView(query: .rangeFilter(weekday)).titleInCompactDialog,
                           singleLine(HistoryViewDeleteDialogModel.DeleteMode.date(date).compactTitle),
                           "\(weekday)")
        }
    }

    @MainActor func testWhenModeIsAWeekdaySection_ThenDialogTitleMatchesTheHistoryViewDeleteDialog() {
        // Scenario: The user deletes the same weekday section from the History view and from the
        // Fire dialog.
        // Expectation: Both dialogs name the same date, so the two entry points cannot disagree.

        for weekday in [DataModel.HistoryRange.monday, .friday] {
            let deleteMode = DataModel.HistoryQueryKind.rangeFilter(weekday).deleteMode

            XCTAssertEqual(FireDialogViewModel.Mode.historyView(query: .rangeFilter(weekday)).titleInCompactDialog,
                           singleLine(deleteMode.compactTitle),
                           "\(weekday)")
        }
    }

    @MainActor func testWhenModeIsADate_ThenDialogTitleNamesThatDate() {
        // Scenario: The user deletes a dated History view section.
        // Expectation: The title names the date.

        let date = Date(timeIntervalSince1970: 1715774400)
        let mode = FireDialogViewModel.Mode.historyView(query: .dateFilter(date))

        XCTAssertEqual(mode.titleInCompactDialog, singleLine(HistoryViewDeleteDialogModel.DeleteMode.date(date).compactTitle))
    }

    @MainActor func testWhenModeIsASingleSite_ThenDialogTitleNamesTheSite() {
        // Scenario: The user deletes the history of one site.
        // Expectation: The title names the site.

        let mode = FireDialogViewModel.Mode.historyView(query: .domainFilter(["example.com"]))

        XCTAssertEqual(mode.titleInCompactDialog, singleLine(HistoryViewDeleteDialogModel.DeleteMode.sites(["example.com"]).compactTitle))
        XCTAssertEqual(mode.titleInCompactDialog, "Delete all history from example.com?")
    }

    @MainActor func testWhenModeIsSeveralSites_ThenDialogTitleIsGeneric() {
        // Scenario: The user deletes the history of more than one site.
        // Expectation: The title stays generic, because it cannot name every site.

        let mode = FireDialogViewModel.Mode.historyView(query: .domainFilter(["example.com", "duckduckgo.com"]))

        XCTAssertEqual(mode.titleInCompactDialog, HistoryViewDeleteDialogModel.DeleteMode.sites(["example.com", "duckduckgo.com"]).title)
    }

    @MainActor func testDialogTitleAlwaysRendersOnASingleLine() {
        // Scenario: Any dialog mode. The History view delete dialog breaks its date and site titles
        // into two lines.
        // Expectation: No title contains a line break. The Fire dialog shows the title on one line,
        // and a stray line break would push the dialog content out of shape.

        for mode in Self.allModes {
            XCTAssertFalse(mode.titleInCompactDialog.contains("\n"), "\(mode) should render its title on one line")
        }
    }

    @MainActor func testDateAndSiteTitlesLoseTheirLineBreak() {
        // Scenario: The date and site titles are the only ones that carry a line break.
        // Expectation: The Fire dialog replaces the break with a space, so the words stay apart.
        // The earlier code matched a literal backslash-n and left the real break in place.

        let date = Date(timeIntervalSince1970: 1715774400)

        let titlesWithLineBreak = [
            HistoryViewDeleteDialogModel.DeleteMode.date(date).compactTitle,
            HistoryViewDeleteDialogModel.DeleteMode.sites(["example.com"]).compactTitle
        ]
        for title in titlesWithLineBreak {
            XCTAssertTrue(title.contains("\n"), "This test is only meaningful while the title breaks lines: \(title)")
        }

        XCTAssertEqual(FireDialogViewModel.Mode.historyView(query: .dateFilter(date)).titleInCompactDialog,
                       titlesWithLineBreak[0].replacingOccurrences(of: "\n", with: " "))
        XCTAssertEqual(FireDialogViewModel.Mode.historyView(query: .domainFilter(["example.com"])).titleInCompactDialog,
                       titlesWithLineBreak[1].replacingOccurrences(of: "\n", with: " "))
    }

    // MARK: - Dialog title: the legacy dialog is unchanged

    @MainActor func testLegacyDialogHasNoTitleForWeekdaySections() {
        // Scenario: The Fire Dialog Simplified flag is off and the user deletes a weekday section of
        // the History view.
        // Expectation: The legacy dialog keeps its generic title. Naming the date is a compact dialog
        // change and must not reach the legacy one.

        let weekdays: [DataModel.HistoryRange] = [.sunday, .monday, .tuesday, .wednesday, .thursday, .friday, .saturday]

        for weekday in weekdays {
            XCTAssertEqual(FireDialogViewModel.Mode.historyView(query: .rangeFilter(weekday)).titleInLegacyDialog,
                           UserText.fireDialogTitle,
                           "\(weekday)")
        }
    }

    @MainActor func testLegacyDialogTitlesKeepTheirLineBreak() {
        // Scenario: The legacy dialog titles a date or a single site.
        // Expectation: The line break stays. The legacy dialog is tall enough to show the title on
        // two lines, and replacing the break is a compact dialog change.

        let date = Date(timeIntervalSince1970: 1715774400)

        XCTAssertEqual(FireDialogViewModel.Mode.historyView(query: .dateFilter(date)).titleInLegacyDialog,
                       HistoryViewDeleteDialogModel.DeleteMode.date(date).title)
        XCTAssertEqual(FireDialogViewModel.Mode.historyView(query: .domainFilter(["example.com"])).titleInLegacyDialog,
                       HistoryViewDeleteDialogModel.DeleteMode.sites(["example.com"]).title)

        XCTAssertTrue(FireDialogViewModel.Mode.historyView(query: .dateFilter(date)).titleInLegacyDialog.contains("\n"))
        XCTAssertTrue(FireDialogViewModel.Mode.historyView(query: .domainFilter(["example.com"])).titleInLegacyDialog.contains("\n"))
    }

    @MainActor func testLegacyDialogSpellsTheDateOutInFull() {
        // Scenario: The legacy dialog titles a date.
        // Expectation: The date still names the year. Shortening the date is a compact dialog change.

        let date = Date(timeIntervalSince1970: 1715774400)
        let year = Calendar.autoupdatingCurrent.component(.year, from: date)
        let title = FireDialogViewModel.Mode.historyView(query: .dateFilter(date)).titleInLegacyDialog

        XCTAssertTrue(title.contains(String(year)), "Expected \(title) to name the year \(year)")
    }

    @MainActor func testLegacyDialogTitlesOfTheOtherHistoryViewModesMatchTheCompactOnes() {
        // Scenario: The History view sections that carry neither a date nor a site name.
        // Expectation: Both dialogs title them the same way. Those titles never changed, so a
        // difference here would mean the gating went too far.

        let modes: [FireDialogViewModel.Mode] = [
            .fireButton,
            .mainMenuAll,
            .historyView(query: .rangeFilter(.all)),
            .historyView(query: .rangeFilter(.allSites)),
            .historyView(query: .rangeFilter(.today)),
            .historyView(query: .rangeFilter(.yesterday)),
            .historyView(query: .rangeFilter(.older)),
            .historyView(query: .searchTerm("duck")),
            .historyView(query: .domainFilter(["example.com", "duckduckgo.com"]))
        ]

        for mode in modes {
            XCTAssertEqual(mode.titleInLegacyDialog, mode.titleInCompactDialog, "\(mode)")
        }
    }

    // MARK: - Simplified Fire Dialog: currentWindow folding

    @MainActor func testClearingOption_WhenSimplifiedEnabledAndPersistedScopeIsCurrentWindow_FoldsToAllData() {
        // Scenario: The simplified Fire dialog is enabled and the user's last-selected scope was .currentWindow,
        //           an option the simplified dialog no longer offers.
        // Action: Create the ViewModel with no explicit clearingOption so the persisted value is resolved.
        // Expectation: The resolved clearingOption is folded to .allData and the folded value is persisted.

        let featureFlagger = MockFeatureFlagger(featuresStub: [FeatureFlag.fireDialogSimplified.rawValue: true])
        let mockSettings = MockFireDialogViewSettings(lastSelectedClearingOption: .currentWindow)

        let viewModel = FireDialogViewModel(
            fireViewModel: .init(fire: fire),
            tabCollectionViewModel: tabCollectionVM,
            historyCoordinating: historyCoordinator,
            aiChatHistoryCleaner: aiChatHistoryCleaner,
            fireproofDomains: fireproofDomains,
            faviconManagement: fire.faviconManagement,
            featureFlagger: featureFlagger,
            settings: mockSettings,
            tld: TLD(),
            windowControllersManager: windowControllersManager,
            dataClearingPreferences: dataClearingPreferences,
            pixelFiring: pixelFiringMock
        )

        XCTAssertEqual(viewModel.clearingOption, .allData, "currentWindow should fold to allData when the simplified dialog is enabled")
        XCTAssertEqual(mockSettings.lastSelectedClearingOption, .allData, "The folded value should be persisted")
    }

    @MainActor func testClearingOption_WhenSimplifiedEnabledAndScopeIsCurrentWindow_FoldsToAllData() {
        // Scenario: The simplified Fire dialog is enabled and .currentWindow is provided explicitly.
        // Action: Create the ViewModel with clearingOption: .currentWindow.
        // Expectation: The clearingOption is folded to .allData.

        let featureFlagger = MockFeatureFlagger(featuresStub: [FeatureFlag.fireDialogSimplified.rawValue: true])

        let viewModel = FireDialogViewModel(
            fireViewModel: .init(fire: fire),
            tabCollectionViewModel: tabCollectionVM,
            historyCoordinating: historyCoordinator,
            aiChatHistoryCleaner: aiChatHistoryCleaner,
            fireproofDomains: fireproofDomains,
            faviconManagement: fire.faviconManagement,
            featureFlagger: featureFlagger,
            clearingOption: .currentWindow,
            settings: MockFireDialogViewSettings(),
            tld: TLD(),
            windowControllersManager: windowControllersManager,
            dataClearingPreferences: dataClearingPreferences,
            pixelFiring: pixelFiringMock
        )

        XCTAssertEqual(viewModel.clearingOption, .allData, "currentWindow should fold to allData when the simplified dialog is enabled")
    }

    @MainActor func testClearingOption_WhenSimplifiedDisabledAndScopeIsCurrentWindow_RemainsCurrentWindow() {
        // Scenario: The simplified Fire dialog is disabled and .currentWindow is the selected scope.
        // Action: Create the ViewModel with clearingOption: .currentWindow and the flag off.
        // Expectation: The clearingOption is left untouched.

        let featureFlagger = MockFeatureFlagger() // fireDialogSimplified is off by default

        let viewModel = FireDialogViewModel(
            fireViewModel: .init(fire: fire),
            tabCollectionViewModel: tabCollectionVM,
            historyCoordinating: historyCoordinator,
            aiChatHistoryCleaner: aiChatHistoryCleaner,
            fireproofDomains: fireproofDomains,
            faviconManagement: fire.faviconManagement,
            featureFlagger: featureFlagger,
            clearingOption: .currentWindow,
            settings: MockFireDialogViewSettings(),
            tld: TLD(),
            windowControllersManager: windowControllersManager,
            dataClearingPreferences: dataClearingPreferences,
            pixelFiring: pixelFiringMock
        )

        XCTAssertEqual(viewModel.clearingOption, .currentWindow, "currentWindow should be preserved when the simplified dialog is disabled")
    }

    @MainActor func testClearingOption_WhenSimplifiedEnabledAndScopeIsCurrentTab_RemainsCurrentTab() {
        // Scenario: The simplified Fire dialog is enabled but the selected scope is .currentTab.
        // Action: Create the ViewModel with clearingOption: .currentTab, on a tab showing a
        // website so that the scope holds data to delete.
        // Expectation: Only .currentWindow is folded; .currentTab is preserved.

        let featureFlagger = MockFeatureFlagger(featuresStub: [FeatureFlag.fireDialogSimplified.rawValue: true])

        tabCollectionVM.append(tab: makeTab(url: "https://example.com".url!))
        tabCollectionVM.select(at: .unpinned(1))

        let viewModel = FireDialogViewModel(
            fireViewModel: .init(fire: fire),
            tabCollectionViewModel: tabCollectionVM,
            historyCoordinating: historyCoordinator,
            aiChatHistoryCleaner: aiChatHistoryCleaner,
            fireproofDomains: fireproofDomains,
            faviconManagement: fire.faviconManagement,
            featureFlagger: featureFlagger,
            clearingOption: .currentTab,
            settings: MockFireDialogViewSettings(),
            tld: TLD(),
            windowControllersManager: windowControllersManager,
            dataClearingPreferences: dataClearingPreferences,
            pixelFiring: pixelFiringMock
        )

        XCTAssertEqual(viewModel.clearingOption, .currentTab, "currentTab should be preserved when the simplified dialog is enabled")
    }

    @MainActor func testClearingOption_WhenSimplifiedEnabledAndScopeIsAllData_RemainsAllData() {
        // Scenario: The simplified Fire dialog is enabled and the selected scope is already .allData.
        // Action: Create the ViewModel with clearingOption: .allData.
        // Expectation: .allData is preserved.

        let featureFlagger = MockFeatureFlagger(featuresStub: [FeatureFlag.fireDialogSimplified.rawValue: true])

        let viewModel = FireDialogViewModel(
            fireViewModel: .init(fire: fire),
            tabCollectionViewModel: tabCollectionVM,
            historyCoordinating: historyCoordinator,
            aiChatHistoryCleaner: aiChatHistoryCleaner,
            fireproofDomains: fireproofDomains,
            faviconManagement: fire.faviconManagement,
            featureFlagger: featureFlagger,
            clearingOption: .allData,
            settings: MockFireDialogViewSettings(),
            tld: TLD(),
            windowControllersManager: windowControllersManager,
            dataClearingPreferences: dataClearingPreferences,
            pixelFiring: pixelFiringMock
        )

        XCTAssertEqual(viewModel.clearingOption, .allData, "allData should be preserved when the simplified dialog is enabled")
    }

    // MARK: - Helper Methods

    @MainActor
    private func makeViewModel(with tabCollectionViewModel: TabCollectionViewModel,
                               clearingOption: FireDialogViewModel.ClearingOption? = nil,
                               scopeCookieDomains: Set<String>? = nil) -> FireDialogViewModel {

        return FireDialogViewModel(
            fireViewModel: fireViewModel,
            tabCollectionViewModel: tabCollectionViewModel,
            historyCoordinating: fire.historyCoordinating,
            aiChatHistoryCleaner: aiChatHistoryCleaner,
            fireproofDomains: fireproofDomains,
            faviconManagement: fire.faviconManagement,
            featureFlagger: MockFeatureFlagger(),
            clearingOption: clearingOption,
            scopeCookieDomains: scopeCookieDomains,
            tld: TLD(),
            windowControllersManager: windowControllersManager,
            dataClearingPreferences: dataClearingPreferences,
            pixelFiring: pixelFiringMock
        )
    }

    @MainActor
    private func makeViewModel(settings: any KeyedStoring<FireDialogViewSettings>,
                               mode: FireDialogViewModel.Mode = .fireButton,
                               clearingOption: FireDialogViewModel.ClearingOption? = nil,
                               scopeVisits: [Visit]? = nil,
                               isFireDialogSimplified: Bool = false) -> FireDialogViewModel {
        FireDialogViewModel(
            fireViewModel: .init(fire: fire),
            tabCollectionViewModel: tabCollectionVM,
            historyCoordinating: historyCoordinator,
            aiChatHistoryCleaner: MockAIChatHistoryCleaner(showCleanOption: true),
            fireproofDomains: fireproofDomains,
            faviconManagement: fire.faviconManagement,
            featureFlagger: MockFeatureFlagger(featuresStub: [FeatureFlag.fireDialogSimplified.rawValue: isFireDialogSimplified]),
            clearingOption: clearingOption,
            mode: mode,
            settings: settings,
            scopeVisits: scopeVisits,
            tld: TLD(),
            windowControllersManager: windowControllersManager,
            dataClearingPreferences: dataClearingPreferences,
            pixelFiring: pixelFiringMock
        )
    }

    @MainActor
    private func registerMainWindow(with tabCollectionViewModel: TabCollectionViewModel) {
        let mainViewController = MainViewController(
            tabCollectionViewModel: tabCollectionViewModel,
            autofillPopoverPresenter: DefaultAutofillPopoverPresenter(pinningManager: MockPinningManager()),
            aiChatSessionStore: AIChatSessionStore(featureFlagger: MockFeatureFlagger()),
            fireCoordinator: fireCoordinator
        )
        let window = MockWindow(isVisible: false)
        let mainWindowController = MainWindowController(
            window: window,
            mainViewController: mainViewController,
            fireViewModel: fireViewModel,
            themeManager: MockThemeManager()
        )
        windowControllersManager.mainWindowControllers = [mainWindowController]
    }

    @MainActor
    private func handle(_ vm: FireDialogViewModel,
                        _ result: FireDialogResult,
                        onboarding: ContextualOnboardingStateUpdater? = nil) -> Task<Void, Never> {
        let isAllHistorySelected: Bool
        if vm.scopeCookieDomains != nil  {
            isAllHistorySelected = false
        } else {
            // no specific domains passed initially
            isAllHistorySelected = result.selectedCookieDomains == nil || result.selectedCookieDomains?.count == vm.selectable.count
        }

        return Task {
            await fireCoordinator.handleDialogResult(result, tabCollectionViewModel: vm.tabCollectionViewModel, isAllHistorySelected: isAllHistorySelected)
        }
    }

    private func makeFireproofDomains(_ domains: [String]) {
        domains.forEach { fireproofDomains.add(domain: $0) }
    }

    @MainActor
    private func makeViewModel(tabCollectionViewModel: TabCollectionViewModel,
                               settings: any KeyedStoring<FireDialogViewSettings>,
                               isCurrentTabOptionEnabled: Bool? = nil,
                               isFireDialogSimplified: Bool = true) -> FireDialogViewModel {
        FireDialogViewModel(
            fireViewModel: fireViewModel,
            tabCollectionViewModel: tabCollectionViewModel,
            historyCoordinating: fire.historyCoordinating,
            aiChatHistoryCleaner: aiChatHistoryCleaner,
            fireproofDomains: fireproofDomains,
            faviconManagement: fire.faviconManagement,
            featureFlagger: MockFeatureFlagger(featuresStub: [FeatureFlag.fireDialogSimplified.rawValue: isFireDialogSimplified]),
            isCurrentTabOptionEnabled: isCurrentTabOptionEnabled,
            settings: settings,
            tld: TLD(),
            windowControllersManager: windowControllersManager,
            dataClearingPreferences: dataClearingPreferences,
            pixelFiring: pixelFiringMock
        )
    }

    /// Selects a new tab page that was never navigated away from, so it holds nothing to delete.
    @MainActor
    private func selectNewTabPageTab() {
        let tab = Tab(content: .newtab, webViewConfiguration: schemeHandler.webViewConfiguration())
        tabCollectionVM.append(tab: tab)
        tabCollectionVM.select(at: .unpinned(1))
    }

    /// Makes an identifier of a single visit of a history entry that no other identifier refers to.
    private func makeVisitIdentifier(url: String, date: Date = Date()) -> VisitIdentifier {
        VisitIdentifier(uuid: UUID().uuidString, url: URL(string: url)!, date: date)
    }

    // MARK: - Duck.ai onboarding

    @MainActor func testWhenDuckAIOnboarding_ThenOnlyTheChatsRowShowsUnderTheChatDataTitle() {
        let viewModel = makeViewModelWithChats(mode: .duckAIOnboarding, isFireDialogSimplified: true, settings: MockFireDialogViewSettings())

        XCTAssertEqual(viewModel.dialogTitle, UserText.fireDialogDuckAIOnboardingTitle)
        XCTAssertTrue(viewModel.shouldShowChatHistoryToggle)
        XCTAssertFalse(viewModel.mode.shouldShowSiteDataRows)
        XCTAssertFalse(viewModel.mode.shouldShowCloseTabsToggle)
        XCTAssertFalse(viewModel.mode.shouldShowMoreOptionsMenu)
    }

    @MainActor func testWhenFireButton_ThenTheSiteDataRowsCloseTabsToggleAndMenuShow() {
        let viewModel = makeViewModelWithChats(mode: .fireButton, isFireDialogSimplified: true, settings: MockFireDialogViewSettings())

        XCTAssertTrue(viewModel.mode.shouldShowSiteDataRows)
        XCTAssertTrue(viewModel.mode.shouldShowCloseTabsToggle)
        XCTAssertTrue(viewModel.mode.shouldShowMoreOptionsMenu)
    }

    @MainActor func testWhenDuckAIOnboarding_ThenTheTabClosesEvenWithCloseTabsOff() {
        // The Duck.ai path only moves on once a new page loads, so the tab must close.
        let viewModel = makeViewModelWithChats(mode: .duckAIOnboarding, isFireDialogSimplified: true, settings: MockFireDialogViewSettings())

        viewModel.includeTabsAndWindows = false

        XCTAssertTrue(viewModel.shouldCloseTabsAndWindows)
    }

    @MainActor func testWhenDuckAIOnboarding_ThenTheChatsRowShowsOnTheTabScopeAwayFromDuckAI() {
        // The selected tab can be a placeholder while a relaunch reopens the chat.
        let viewModel = makeViewModelWithChats(mode: .duckAIOnboarding, isFireDialogSimplified: true, settings: MockFireDialogViewSettings())

        viewModel.clearingOption = .currentTab

        XCTAssertTrue(viewModel.shouldShowChatHistoryToggle)
    }

    @MainActor func testWhenDuckAIOnboarding_ThenDeleteIsEnabledOnlyWhileChatsAreSelected() {
        let viewModel = makeViewModelWithChats(mode: .duckAIOnboarding, isFireDialogSimplified: true, settings: MockFireDialogViewSettings())

        viewModel.includeChatHistorySetting = false
        XCTAssertFalse(viewModel.isDeleteEnabled, "Closing the tab alone must not count as deleting the chat")

        viewModel.includeChatHistorySetting = true
        XCTAssertTrue(viewModel.isDeleteEnabled)
    }

    @MainActor func testWhenDuckAIOnboarding_ThenNoChoiceIsSaved() {
        let settings = MockFireDialogViewSettings()
        let viewModel = makeViewModelWithChats(mode: .duckAIOnboarding, isFireDialogSimplified: true, settings: settings)

        viewModel.clearingOption = .currentTab
        viewModel.includeTabsAndWindows = false
        viewModel.includeHistory = true
        viewModel.includeCookiesAndSiteData = true
        viewModel.includeChatHistorySetting = true
        viewModel.isSectionsExpanded = false
        viewModel.didConfirmDataClearing()

        XCTAssertNil(settings.lastSelectedClearingOption)
        XCTAssertNil(settings.lastIncludeTabsAndWindowsState)
        XCTAssertNil(settings.lastIncludeHistoryState)
        XCTAssertNil(settings.lastIncludeCookiesAndSiteDataState)
        XCTAssertNil(settings.lastIncludeChatHistoryState)
        XCTAssertNil(settings.lastSectionsExpandedState, "Using Fire here must not collapse the details for later dialogs")
    }

    @MainActor func testWhenDuckAIOnboarding_ThenSavedChoicesAreIgnored() {
        let settings = MockFireDialogViewSettings(lastIncludeTabsAndWindowsState: false, lastSectionsExpandedState: false)

        let viewModel = makeViewModelWithChats(mode: .duckAIOnboarding, isFireDialogSimplified: true, settings: settings)

        XCTAssertTrue(viewModel.includeTabsAndWindows)
        XCTAssertTrue(viewModel.isSectionsExpanded)
    }

    /// Makes a view model that has Duck.ai chats to delete.
    ///
    /// The simplified dialog also hides the chat history toggle when there are no chats, so the chats
    /// keep that rule from hiding the toggle and let the tests observe the mode on its own.
    @MainActor
    private func makeViewModelWithChats(mode: FireDialogViewModel.Mode,
                                        isFireDialogSimplified: Bool,
                                        settings: any KeyedStoring<FireDialogViewSettings>) -> FireDialogViewModel {
        let aiChatHistoryCleaner = MockAIChatHistoryCleaner(showCleanOption: true)
        aiChatHistoryCleaner.allChatsStub = [(chatId: "chat-1", title: "A chat")]

        return FireDialogViewModel(
            fireViewModel: .init(fire: fire),
            tabCollectionViewModel: tabCollectionVM,
            historyCoordinating: historyCoordinator,
            aiChatHistoryCleaner: aiChatHistoryCleaner,
            fireproofDomains: fireproofDomains,
            faviconManagement: fire.faviconManagement,
            featureFlagger: MockFeatureFlagger(featuresStub: [FeatureFlag.fireDialogSimplified.rawValue: isFireDialogSimplified]),
            clearingOption: .allData,
            mode: mode,
            settings: settings,
            tld: TLD(),
            windowControllersManager: windowControllersManager,
            dataClearingPreferences: dataClearingPreferences,
            pixelFiring: pixelFiringMock
        )
    }

    /// Converts a History view delete dialog title to the single line that the Fire dialog shows.
    private func singleLine(_ title: String) -> String {
        title.replacingOccurrences(of: "\n", with: " ")
    }

    private func makeHistoryEntry(url: String) -> HistoryEntry {
        let entry = HistoryEntry(identifier: UUID(),
                                 url: URL(string: url)!,
                                 failedToLoad: false,
                                 numberOfTotalVisits: 1,
                                 lastVisit: Date(),
                                 visits: [],
                                 numberOfTrackersBlocked: 0,
                                 blockedTrackingEntities: [],
                                 trackersFound: false)
        historyEntries.append(entry)
        return entry
    }

    @MainActor
    private func makeTab(url: URL, historyMock: HistoryTabExtensionMock? = nil) -> Tab {
        let mock = historyMock ?? {
            let mock = HistoryTabExtensionMock()
            let entry = makeHistoryEntry(url: url.absoluteString)
            mock.localHistory = [Visit(date: Date(), identifier: entry.url, historyEntry: entry)]
            return mock
        }()
        let extensionBuilder = TestTabExtensionsBuilder(load: [HistoryTabExtensionMock.self]) { builder in { _, _ in
            builder.override {
                mock
            }
        }}
        return Tab(content: .url(url, source: .link), webViewConfiguration: schemeHandler.webViewConfiguration(), extensionsBuilder: extensionBuilder)
    }

}

func MockFireDialogViewSettings(
    lastSelectedClearingOption: FireDialogViewModel.ClearingOption? = nil,
    lastIncludeTabsAndWindowsState: Bool? = nil,
    lastIncludeHistoryState: Bool? = nil,
    lastIncludeCookiesAndSiteDataState: Bool? = nil,
    lastIncludeChatHistoryState: Bool? = nil,
    lastSectionsExpandedState: Bool? = nil
) -> any KeyedStoring<FireDialogViewSettings> {
    let storage: KeyedStoring<FireDialogViewSettings> = InMemoryKeyValueStore().keyedStoring()

    storage.lastSelectedClearingOption = lastSelectedClearingOption
    storage.lastIncludeTabsAndWindowsState = lastIncludeTabsAndWindowsState
    storage.lastIncludeHistoryState = lastIncludeHistoryState
    storage.lastIncludeCookiesAndSiteDataState = lastIncludeCookiesAndSiteDataState
    storage.lastIncludeChatHistoryState = lastIncludeChatHistoryState
    storage.lastSectionsExpandedState = lastSectionsExpandedState

    return storage
}

private extension FireDialogViewModel.Mode {
    /// Whether the mode deletes history items that the user picked in the History view.
    var isVisitsSelection: Bool {
        if case .historyView(query: .visits) = self {
            return true
        }
        return false
    }

    /// Title the compact dialog gives this mode.
    var titleInCompactDialog: String {
        dialogTitle(Self.featureFlagger(isFireDialogSimplified: true))
    }

    /// Title the legacy dialog gives this mode.
    var titleInLegacyDialog: String {
        dialogTitle(Self.featureFlagger(isFireDialogSimplified: false))
    }

    static func featureFlagger(isFireDialogSimplified: Bool) -> MockFeatureFlagger {
        MockFeatureFlagger(featuresStub: [FeatureFlag.fireDialogSimplified.rawValue: isFireDialogSimplified])
    }
}

class CapturingContextualOnboardingStateUpdater: ContextualOnboardingStateUpdater {

    var state: ContextualOnboardingState = .onboardingCompleted

    @Published var isContextualOnboardingCompleted: Bool = true
    var isContextualOnboardingCompletedPublisher: Published<Bool>.Publisher { $isContextualOnboardingCompleted }

    var updatedForTab: Tab?
    var gotItPressedCalled = false
    var fireButtonUsedCalled = false

    func updateStateFor(tab: Tab) {
        updatedForTab = tab
    }

    func gotItPressed() {
        gotItPressedCalled = true
    }

    var isWaitingForDuckAIChatDeletion = false

    func fireButtonUsed() {
        fireButtonUsedCalled = true
    }

    func turnOffFeature() {}

}

final class WebCacheManagerMock: WebCacheManager {

    init() {
        super.init(fireproofDomains: MockFireproofDomains(domains: []))
    }

    var clearCalled = false
    override func clear(baseDomains: Set<String>? = nil, dataClearingWideEventService: DataClearingWideEventService? = nil) async {
        clearCalled = true
    }
}
private final class TestPresenter: FireDialogViewPresenting {
    private let handler: (NSWindow?, (() -> Void)?) -> Void
    init(handler: @escaping (NSWindow?, (() -> Void)?) -> Void) { self.handler = handler }
    func present(in window: NSWindow, completion: (() -> Void)?) { handler(window, completion) }
    func dismiss() {}
}
