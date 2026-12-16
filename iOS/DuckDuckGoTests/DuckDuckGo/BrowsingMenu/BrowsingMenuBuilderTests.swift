//
//  BrowsingMenuBuilderTests.swift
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

import AVFoundation
import Bookmarks
import BrowserServicesKitTestsUtils
import Combine
import Core
import CoreLocation
@_spi(Testing) import Persistence
@_spi(Testing) import PixelKit
import PrivacyDashboard
@testable import SitePermissions
@_spi(Testing) import Subscription
import UIKit
import WebKit
import XCTest
@testable import DuckDuckGo

final class BrowsingMenuBuilderTests: XCTestCase {

    @MainActor
    func testVPNVisibilityMatchesBrowserInBothAIChatLayoutsAndPresentations() throws {
        let dependencies = try XCTUnwrap(AppDependencyProvider.shared as? AppDependencyProvider)
        let originalSubscriptionManager = dependencies.subscriptionManager
        let subscriptionManager = SubscriptionManagerMock()
        dependencies.subscriptionManager = subscriptionManager
        let originalIdiom = MockUIDevice.mockUserInterfaceIdiom
        UIDevice.swizzleCurrent()
        defer {
            dependencies.subscriptionManager = originalSubscriptionManager
            MockUIDevice.mockUserInterfaceIdiom = originalIdiom
            UIDevice.unswizzleCurrent()
        }

        let states: [(featureEnabled: Bool, productsAvailable: Bool)] = [
            (true, true), (false, true), (true, true), (true, false), (false, false), (true, true)
        ]

        for idiom in [UIUserInterfaceIdiom.phone, .pad] {
            MockUIDevice.mockUserInterfaceIdiom = idiom
            let featureFlagger = MockFeatureFlagger(enabledFeatureFlags: [])
            let sut = TabViewController.fake(featureFlagger: featureFlagger)

            for state in states {
                featureFlagger.enabledFeatureFlags = state.featureEnabled ? [.vpnMenuItem] : []
                subscriptionManager.hasAppStoreProductsAvailable = state.productsAvailable
                let expectedCount = state.featureEnabled && state.productsAvailable ? 1 : 0

                let legacyMenus = [sut.buildShortcutsMenu(clearTabsAndData: {}), sut.buildAITabMenu()]
                for menu in legacyMenus {
                    XCTAssertEqual(menu.compactMap(\.name).filter { $0 == UserText.actionVPN }.count, expectedCount)
                }

                for context in [BrowsingMenuContext.newTabPage, .website, .aiChatTab] {
                    let model = try XCTUnwrap(sut.buildSheetBrowsingMenu(
                        context: context,
                        with: MockMenuBookmarksInteractor(),
                        browsingMenuSheetCapability: BrowsingMenuSheetDefaultCapability(),
                        clearTabsAndData: {}
                    ))
                    let vpnEntries = model.sections.flatMap(\.items).filter { $0.name == UserText.actionVPN }
                    XCTAssertEqual(vpnEntries.count, expectedCount)
                }
            }
        }
    }

    @MainActor
    func testVPNPaywallAndPixelOriginsMatchMenuInBothAIChatLayoutsAndPresentations() throws {
        let dependencies = try XCTUnwrap(AppDependencyProvider.shared as? AppDependencyProvider)
        let originalSubscriptionManager = dependencies.subscriptionManager
        let subscriptionManager = SubscriptionManagerMock()
        subscriptionManager.resultSubscription = .none
        subscriptionManager.hasAppStoreProductsAvailable = true
        dependencies.subscriptionManager = subscriptionManager
        let originalIdiom = MockUIDevice.mockUserInterfaceIdiom
        UIDevice.swizzleCurrent()
        defer {
            dependencies.subscriptionManager = originalSubscriptionManager
            MockUIDevice.mockUserInterfaceIdiom = originalIdiom
            UIDevice.unswizzleCurrent()
        }

        for idiom in [UIUserInterfaceIdiom.phone, .pad] {
            MockUIDevice.mockUserInterfaceIdiom = idiom
            let featureFlagger = MockFeatureFlagger(enabledFeatureFlags: [.vpnMenuItem])

            for eligibleForFreeTrial in [false, true] {
                let pixels = PixelKitMock()
                let sut = TabViewController.fake(featureFlagger: featureFlagger, pixelFiring: pixels)
                XCTAssertEqual(sut.unifiedToggleInputFeature.isAvailable, idiom == .phone)
                subscriptionManager.isEligibleForFreeTrialResult = eligibleForFreeTrial
                var actions: [(origin: String, action: () -> Void)] = []
                let legacyMenus = [
                    (sut.buildShortcutsMenu(clearTabsAndData: {}), "funnel_appmenu_ios"),
                    (sut.buildAITabMenu(), "funnel_appmenu_ios__chat")
                ]
                for (menu, origin) in legacyMenus {
                    let entry = try XCTUnwrap(menu.first { $0.name == UserText.actionVPN })
                    guard case .regular(_, _, _, _, _, _, _, _, _, _, _, let action) = entry else {
                        return XCTFail("Expected a VPN menu action")
                    }
                    actions.append((origin, action))
                }

                for context in [BrowsingMenuContext.newTabPage, .website, .aiChatTab] {
                    let model = try XCTUnwrap(sut.buildSheetBrowsingMenu(
                        context: context,
                        with: MockMenuBookmarksInteractor(),
                        browsingMenuSheetCapability: BrowsingMenuSheetDefaultCapability(),
                        clearTabsAndData: {}
                    ))
                    let entry = try XCTUnwrap(model.sections.flatMap(\.items).first { $0.name == UserText.actionVPN })
                    let origin = context == .aiChatTab ? "funnel_appmenu_ios__chat" : "funnel_appmenu_ios"
                    actions.append((origin, entry.action))
                }

                XCTAssertEqual(
                    pixels.actualFireCalls.filter { $0.pixel.name == Pixel.Event.subscriptionEntryAppMenuImpression.name },
                    actions.map {
                        ExpectedFireCall(pixel: Pixel.Event.subscriptionEntryAppMenuImpression,
                                         frequency: .standard,
                                         additionalParameters: ["origin": $0.origin])
                    }
                )
                XCTAssertFalse(pixels.actualFireCalls.contains { $0.pixel.name == Pixel.Event.subscriptionEntryAppMenuSubscriptionClick.name })

                for (origin, action) in actions {
                    let notificationExpectation = expectation(forNotification: .settingsDeepLinkNotification, object: nil) { notification in
                        guard let deepLink = notification.object as? SettingsViewModel.SettingsDeepLinkSection,
                              case .subscriptionFlow(let components) = deepLink else {
                            return false
                        }
                        return components?.queryItems?.filter { $0.name == "origin" }.map(\.value) == [origin]
                    }
                    action()
                    wait(for: [notificationExpectation], timeout: 1.0)
                }

                XCTAssertEqual(
                    pixels.actualFireCalls.filter { $0.pixel.name == Pixel.Event.subscriptionEntryAppMenuSubscriptionClick.name },
                    actions.map {
                        ExpectedFireCall(pixel: Pixel.Event.subscriptionEntryAppMenuSubscriptionClick,
                                         frequency: .standard,
                                         additionalParameters: ["origin": $0.origin])
                    }
                )
            }
        }
    }

    func testNewTabPageMenuOmitsChatsWhenFallbackChatsEntryIsUnavailable() {
        let entryBuilder = MockBrowsingMenuEntryBuilder(chatsEntry: nil)
        let model = makeBuilder(entryBuilder: entryBuilder).buildMenu(
            context: .newTabPage,
            bookmarksInterface: MockMenuBookmarksInteractor(),
            clearTabsAndData: {}
        )

        XCTAssertEqual(model?.sections.first?.items.map(\.name), [
            MockBrowsingMenuEntryBuilder.openBookmarksName,
            MockBrowsingMenuEntryBuilder.downloadsName
        ])
    }

    func testNewTabPageMenuPlacesFallbackChatsAfterBookmarksAndDownloads() {
        let entryBuilder = MockBrowsingMenuEntryBuilder(chatsEntry: .named(MockBrowsingMenuEntryBuilder.chatsName))
        let model = makeBuilder(entryBuilder: entryBuilder).buildMenu(
            context: .newTabPage,
            bookmarksInterface: MockMenuBookmarksInteractor(),
            clearTabsAndData: {}
        )

        XCTAssertEqual(model?.sections.first?.items.map(\.name), [
            MockBrowsingMenuEntryBuilder.openBookmarksName,
            MockBrowsingMenuEntryBuilder.downloadsName,
            MockBrowsingMenuEntryBuilder.chatsName
        ])
    }

    func testWebsiteMenuPlacesFallbackChatsAfterBookmarksAndDownloads() {
        let entryBuilder = MockBrowsingMenuEntryBuilder(chatsEntry: .named(MockBrowsingMenuEntryBuilder.chatsName))
        let model = makeBuilder(entryBuilder: entryBuilder).buildMenu(
            context: .website,
            bookmarksInterface: MockMenuBookmarksInteractor(),
            clearTabsAndData: {}
        )

        XCTAssertEqual(model?.sections.first?.items.map(\.name), [
            MockBrowsingMenuEntryBuilder.openBookmarksName,
            MockBrowsingMenuEntryBuilder.downloadsName,
            MockBrowsingMenuEntryBuilder.chatsName
        ])
    }

    func testInternalFeedbackEntryIsAppendedToBrowsingMenus() {
        let entryBuilder = MockBrowsingMenuEntryBuilder(
            chatsEntry: nil,
            internalFeedbackEntry: .named(MockBrowsingMenuEntryBuilder.internalFeedbackName)
        )

        for context in [BrowsingMenuContext.newTabPage, .website, .aiChatTab] {
            let model = makeBuilder(entryBuilder: entryBuilder).buildMenu(
                context: context,
                bookmarksInterface: MockMenuBookmarksInteractor(),
                clearTabsAndData: {}
            )

            XCTAssertEqual(model?.sections.last?.items.map(\.name), [MockBrowsingMenuEntryBuilder.internalFeedbackName])
        }
    }

    @MainActor
    func testClearDataEntryIsShownInNewTabPageAndWebsiteMenus() {
        let sut = TabViewController.fake(link: Link(title: nil, url: URL(string: "https://example.com")!))

        let legacyMenus = [
            sut.buildShortcutsMenu(clearTabsAndData: {}),
            sut.buildBrowsingMenu(with: MockMenuBookmarksInteractor(), clearTabsAndData: {})
        ]
        for menu in legacyMenus {
            XCTAssertTrue(menu.compactMap(\.name).contains(UserText.settingsDeleteTabsAndData))
        }

        for context in [BrowsingMenuContext.newTabPage, .website] {
            let names = sut.buildSheetBrowsingMenu(
                context: context,
                with: MockMenuBookmarksInteractor(),
                browsingMenuSheetCapability: BrowsingMenuSheetDefaultCapability(),
                clearTabsAndData: {}
            )?.sections.flatMap(\.items).map(\.name) ?? []
            XCTAssertTrue(names.contains(UserText.settingsDeleteTabsAndData), "\(context)")
        }
    }

    func testWebsiteMenuPlacesSitePermissionsInItsOwnSectionBeforeBookmarksInBothLayouts() throws {
        for mergesActionsAndBookmarks in [false, true] {
            let entryBuilder = MockBrowsingMenuEntryBuilder(
                chatsEntry: nil,
                includesBookmarkEntries: true,
                sitePermissionsEntry: .named(MockBrowsingMenuEntryBuilder.sitePermissionsName)
            )
            let model = try XCTUnwrap(makeWebsiteMenu(
                entryBuilder: entryBuilder,
                mergesActionsAndBookmarks: mergesActionsAndBookmarks
            ))
            let sitePermissionsSectionIndex = try XCTUnwrap(model.sections.firstIndex {
                $0.items.contains { $0.name == MockBrowsingMenuEntryBuilder.sitePermissionsName }
            })
            let bookmarkSectionIndex = try XCTUnwrap(model.sections.firstIndex {
                $0.items.contains { $0.name == MockBrowsingMenuEntryBuilder.bookmarkName }
            })

            XCTAssertEqual(model.sections[sitePermissionsSectionIndex].items.map(\.name), [MockBrowsingMenuEntryBuilder.sitePermissionsName])
            XCTAssertEqual(bookmarkSectionIndex, sitePermissionsSectionIndex + 1)
        }
    }

    func testWebsiteMenuOmitsSitePermissionsInBothLayoutsWhenEntryIsUnavailable() throws {
        for mergesActionsAndBookmarks in [false, true] {
            let entryBuilder = MockBrowsingMenuEntryBuilder(
                chatsEntry: nil,
                includesBookmarkEntries: true,
                sitePermissionsEntry: nil
            )
            let model = try XCTUnwrap(makeWebsiteMenu(
                entryBuilder: entryBuilder,
                mergesActionsAndBookmarks: mergesActionsAndBookmarks
            ))

            XCTAssertFalse(model.sections.flatMap(\.items).contains { $0.name == MockBrowsingMenuEntryBuilder.sitePermissionsName })
        }
    }

    func testWebsiteMenuPlacesTranslateInItsOwnFirstSectionInBothLayouts() throws {
        for mergesActionsAndBookmarks in [false, true] {
            let entryBuilder = MockBrowsingMenuEntryBuilder(
                chatsEntry: nil,
                includesBookmarkEntries: true,
                sitePermissionsEntry: .named(MockBrowsingMenuEntryBuilder.sitePermissionsName),
                includesYouTubeEntry: true,
                translateEntry: .named(MockBrowsingMenuEntryBuilder.translateName)
            )
            let model = try XCTUnwrap(makeWebsiteMenu(
                entryBuilder: entryBuilder,
                mergesActionsAndBookmarks: mergesActionsAndBookmarks
            ))

            XCTAssertEqual(model.sections.first?.items.map(\.name), [MockBrowsingMenuEntryBuilder.translateName])
        }
    }

    func testSheetEntryKeepsTheDisabledState() {
        XCTAssertEqual(BrowsingMenuModel.Entry(.regular(name: "Off", image: UIImage(), isEnabled: false) {})?.isEnabled, false)
        XCTAssertEqual(BrowsingMenuModel.Entry(.regular(name: "On", image: UIImage()) {})?.isEnabled, true)
    }

    func testPopoverMenuDoesNotSelectADisabledEntry() {
        let menu = BrowsingMenuViewController(headerEntries: [],
                                              menuEntries: [.regular(name: "Off", image: UIImage(), isEnabled: false) {},
                                                            .regular(name: "On", image: UIImage()) {}],
                                              daxDialogsManager: MockDaxDialogsManager(),
                                              appSettings: AppSettingsMock())
        let tableView = UITableView()

        XCTAssertNil(menu.tableView(tableView, willSelectRowAt: IndexPath(row: 0, section: 0)))
        XCTAssertEqual(menu.tableView(tableView, willSelectRowAt: IndexPath(row: 1, section: 0)), IndexPath(row: 1, section: 0))
    }

    func testPopoverMenuShowsUpdatedEntries() {
        let menu = BrowsingMenuViewController(headerEntries: [],
                                              menuEntries: [.regular(name: "Translating…", image: UIImage(), isEnabled: false) {}],
                                              daxDialogsManager: MockDaxDialogsManager(),
                                              appSettings: AppSettingsMock())
        let tableView = UITableView()

        menu.update(menuEntries: [.regular(name: "Show Original Page", image: UIImage()) {}, .separator])

        XCTAssertEqual(menu.tableView(tableView, numberOfRowsInSection: 0), 2)
        XCTAssertEqual(menu.tableView(tableView, willSelectRowAt: IndexPath(row: 0, section: 0)), IndexPath(row: 0, section: 0))
    }

    func testWebsiteMenuOmitsTranslateWhenEntryIsUnavailable() throws {
        let entryBuilder = MockBrowsingMenuEntryBuilder(chatsEntry: nil, includesBookmarkEntries: true)
        let model = try XCTUnwrap(makeWebsiteMenu(entryBuilder: entryBuilder))

        XCTAssertFalse(model.sections.flatMap(\.items).contains { $0.name == MockBrowsingMenuEntryBuilder.translateName })
    }

    func testWebsiteMenuPreferredDetentTracksOpenBookmarksPosition() throws {
        let scenarios: [(
            sitePermissionsEntry: BrowsingMenuEntry?,
            includesYouTubeEntry: Bool,
            includesTabActions: Bool,
            mergesActionsAndBookmarks: Bool
        )] = [
            (nil, false, true, false),
            (.named(MockBrowsingMenuEntryBuilder.sitePermissionsName), false, true, true),
            (.named(MockBrowsingMenuEntryBuilder.sitePermissionsName), true, true, false),
            (nil, false, false, true)
        ]
        let expectedCounts = [7, 8, 9, 4]

        for (scenario, expectedCount) in zip(scenarios, expectedCounts) {
            let entryBuilder = MockBrowsingMenuEntryBuilder(
                chatsEntry: nil,
                internalFeedbackEntry: .named(MockBrowsingMenuEntryBuilder.internalFeedbackName),
                includesBookmarkEntries: true,
                sitePermissionsEntry: scenario.sitePermissionsEntry,
                includesTabActions: scenario.includesTabActions,
                includesYouTubeEntry: scenario.includesYouTubeEntry
            )
            let model = try XCTUnwrap(makeWebsiteMenu(
                entryBuilder: entryBuilder,
                mergesActionsAndBookmarks: scenario.mergesActionsAndBookmarks
            ))
            let openBookmarksIndex = try XCTUnwrap(model.sections.flatMap(\.items).firstIndex { $0.tag == .openBookmarks })

            XCTAssertEqual(model.preferredDetentItemCount, expectedCount)
            XCTAssertEqual(model.preferredDetentItemCount, openBookmarksIndex + 1)
        }
    }

    @MainActor
    func testSitePermissionsEntryIsShownForStoredRecordInLegacyAndSheetMenus() {
        assertSitePermissionsEntry(isPresent: true, featureEnabled: true, storedDecision: .allow)
    }

    @MainActor
    func testWhenOnlyLocationIsStoredThenSitePermissionsEntryIsShownInBothMenus() throws {
        let store = SitePermissionsStore(storage: InMemoryKeyValueStore().keyedStoring())
        let sut = makeTabViewController(featureEnabled: true, storedDecision: nil, store: store)
        let site = try XCTUnwrap(SitePermissionKey(committedURL: XCTUnwrap(sut.webView.url)))
        store.setPersistentDecision(.allow, for: .location, at: site)

        XCTAssertNil(sut.sitePermissionsState.coordinator)
        assertSitePermissionsEntry(isPresent: true, on: sut)
    }

    @MainActor
    func testSitePermissionsEntryIsShownForExplicitAskInLegacyAndSheetMenus() {
        assertSitePermissionsEntry(isPresent: true, featureEnabled: true, storedDecision: .ask)
    }

    @MainActor
    func testSitePermissionsEntryIsHiddenWithoutRecordInLegacyAndSheetMenus() {
        assertSitePermissionsEntry(isPresent: false, featureEnabled: true, storedDecision: nil)
    }

    @MainActor
    func testWhenSitePermissionsIsUnsupportedThenEntryIsHiddenInLegacyAndSheetMenus() {
        assertSitePermissionsEntry(isPresent: false, featureEnabled: false, storedDecision: .allow)
    }

    @MainActor
    func testSitePermissionsEntryIsShownForCurrentEphemeralSessionInLegacyAndSheetMenus() async {
        let sut = makeTabViewController(featureEnabled: true, storedDecision: nil)
        await grantCurrentSessionCameraPermission(on: sut)

        assertSitePermissionsEntry(isPresent: true, on: sut)
    }

    @MainActor
    func testFireModeRemovalAndUndoUpdateBothMenusWithoutDeletingStoredPermission() async throws {
        let store = SitePermissionsStore(storage: InMemoryKeyValueStore().keyedStoring())
        let sut = makeTabViewController(featureEnabled: true, storedDecision: .allow, store: store, fireTab: true)
        let url = try XCTUnwrap(sut.webView.url)
        let site = try XCTUnwrap(SitePermissionKey(committedURL: url))
        XCTAssertNil(sut.sitePermissionsState.coordinator)
        assertSitePermissionsEntry(isPresent: true, on: sut)
        await grantCurrentSessionCameraPermission(on: sut)
        let coordinator = try XCTUnwrap(sut.sitePermissionsState.coordinator)

        coordinator.removeManagementSessionState(for: [.camera], at: site)

        assertSitePermissionsEntry(isPresent: false, on: sut)
        XCTAssertEqual(store.decision(for: .camera, at: site), .allow)

        coordinator.restoreFireModeManagementState(for: [.camera], at: site)

        assertSitePermissionsEntry(isPresent: true, on: sut)
        XCTAssertEqual(store.decision(for: .camera, at: site), .allow)
    }

    @MainActor
    func testRevokingMatchingSiteClearsCurrentSessionMenuEligibility() async {
        let sut = makeTabViewController(featureEnabled: true, storedDecision: nil)
        await grantCurrentSessionCameraPermission(on: sut)
        XCTAssertTrue(sut.isSitePermissionsManagementAvailable)

        let matchingSite = SitePermissionKey(committedURL: URL(string: "https://example.com")!)!
        sut.revokeSitePermissions([.camera], for: matchingSite)

        XCTAssertFalse(sut.isSitePermissionsManagementAvailable)
    }

    @MainActor
    func testRevokingNonmatchingSiteKeepsCurrentSessionMenuEligibility() async {
        let sut = makeTabViewController(featureEnabled: true, storedDecision: nil)
        await grantCurrentSessionCameraPermission(on: sut)
        XCTAssertTrue(sut.isSitePermissionsManagementAvailable)

        let nonmatchingSite = SitePermissionKey(committedURL: URL(string: "https://other.example")!)!
        sut.revokeSitePermissions([.camera], for: nonmatchingSite)

        XCTAssertTrue(sut.isSitePermissionsManagementAvailable)
    }

    @MainActor
    func testNormalManagementRevocationPropagatesToOtherMatchingTabs() async {
        let store = SitePermissionsStore(storage: InMemoryKeyValueStore().keyedStoring())
        var secondaryTab: TabViewController?
        let primaryTab = makeTabViewController(
            featureEnabled: true,
            storedDecision: nil,
            store: store,
            revokePermissionsInOtherTabs: { site, permissionTypes, _ in
                secondaryTab?.revokeSitePermissions(permissionTypes, for: site)
            }
        )
        secondaryTab = makeTabViewController(featureEnabled: true, storedDecision: nil, store: store)
        guard let secondaryTab else {
            XCTFail("Expected secondary tab")
            return
        }
        await grantCurrentSessionCameraPermission(on: primaryTab)
        await grantCurrentSessionCameraPermission(on: secondaryTab)
        let site = SitePermissionKey(committedURL: URL(string: "https://example.com")!)!

        primaryTab.revokeSitePermissionsFromManagement([.camera], for: site)

        XCTAssertFalse(primaryTab.isSitePermissionsManagementAvailable)
        XCTAssertFalse(secondaryTab.isSitePermissionsManagementAvailable)
    }

    @MainActor
    func testFireModeManagementRevocationKeepsFireSessionDenialWithoutRevokingOtherTabs() async throws {
        let sut = makeTabViewController(
            featureEnabled: true,
            storedDecision: .allow,
            fireTab: true,
            revokePermissionsInOtherTabs: { _, _, _ in XCTFail("Fire-tab management must not revoke other tabs") }
        )
        let site = try XCTUnwrap(SitePermissionKey(committedURL: XCTUnwrap(sut.webView.url)))
        await grantCurrentSessionCameraPermission(on: sut)
        let coordinator = try XCTUnwrap(sut.sitePermissionsState.coordinator)
        // The sheet's Never Allow applies the Fire-session override, then revokes capture.
        coordinator.applyFireModeManagementDecision(.deny, for: .camera, at: site)

        sut.revokeSitePermissionsFromManagement([.camera], for: site)

        XCTAssertEqual(coordinator.managementSnapshot(for: site).storedPermissions[.camera], .deny)
    }

    @MainActor
    func testManagementPresenterRefusesUnsupportedOSAndStaleCommittedSite() {
        let unsupportedOS = makeTabViewController(featureEnabled: false, storedDecision: .allow)
        unsupportedOS.presentSitePermissionsManagement()
        XCTAssertNil(unsupportedOS.presentedViewController)

        let staleCommittedSite = makeTabViewController(featureEnabled: true, storedDecision: .allow)
        staleCommittedSite.webView(staleCommittedSite.webView, didStartProvisionalNavigation: nil)
        staleCommittedSite.presentSitePermissionsManagement()
        XCTAssertNil(staleCommittedSite.presentedViewController)
    }

    @MainActor
    func testReportBrokenSiteIsHiddenOnDuckDuckGoAndDuckAI() {
        let urls = [
            "https://duckduckgo.com",
            "https://duckduckgo.com/?q=catfood&t=h_&ia=web",
            "https://www.duckduckgo.com/?q=catfood",
            "https://duckduckgo.com/?q=catfood&ia=chat",
            "https://duck.ai",
            "https://duck.ai/?chat=123"
        ]

        for urlString in urls {
            let sut = TabViewController.fake(link: Link(title: nil, url: URL(string: urlString)!))
            assertReportBrokenSiteEntry(isPresent: false, on: sut)
        }
    }

    @MainActor
    func testReportBrokenSiteIsVisibleOnWebsites() {
        for urlString in ["https://example.com", "http://example.com", "https://duckduckgo.com.example.com", "https://duck.ai.example.com"] {
            let sut = TabViewController.fake(link: Link(title: nil, url: URL(string: urlString)!))
            assertReportBrokenSiteEntry(isPresent: true, on: sut)
        }
    }

    @MainActor
    func testReportBrokenSiteIsVisibleOnErrorPages() {
        for urlString in ["https://example.com", "https://duckduckgo.com/?q=catfood", "https://duck.ai"] {
            let url = URL(string: urlString)!
            let sut = TabViewController.fake(
                customWebView: { MenuTestWebView(url: url, configuration: $0) },
                link: Link(title: nil, url: url)
            )
            sut.error.isHidden = false

            assertReportBrokenSiteEntry(isPresent: true, on: sut)

            sut.error.isHidden = true
            assertReportBrokenSiteEntry(isPresent: urlString == "https://example.com", on: sut)
        }
    }

    @MainActor
    func testReportBrokenSiteIsHiddenWithoutLink() {
        let sut = TabViewController.fake(link: Link(title: nil, url: URL(string: "https://example.com")!))
        sut.url = nil

        assertReportBrokenSiteEntry(isPresent: false, on: sut)
    }

    @MainActor
    func testReportBrokenSiteVisibilityUpdatesAfterNavigation() {
        let sut = TabViewController.fake(link: Link(title: nil, url: URL(string: "https://example.com")!))
        assertReportBrokenSiteEntry(isPresent: true, on: sut)

        sut.url = URL(string: "https://duckduckgo.com/?q=catfood")!
        assertReportBrokenSiteEntry(isPresent: false, on: sut)

        sut.url = URL(string: "https://duck.ai")!
        assertReportBrokenSiteEntry(isPresent: false, on: sut)

        sut.url = URL(string: "https://example.com")!
        assertReportBrokenSiteEntry(isPresent: true, on: sut)
    }

    @MainActor
    func testHideToolbarFollowsFlagChangesAndIsIPhoneOnlyInBothMenus() throws {
        let originalIdiom = MockUIDevice.mockUserInterfaceIdiom
        UIDevice.swizzleCurrent()
        defer {
            MockUIDevice.mockUserInterfaceIdiom = originalIdiom
            UIDevice.unswizzleCurrent()
        }
        MockUIDevice.mockUserInterfaceIdiom = .phone
        let url = URL(string: "https://example.com")!
        let featureFlagger = MockFeatureFlagger(enabledFeatureFlags: [])
        let pixelKit = PixelKitMock()
        let tab = TabViewController.fake(featureFlagger: featureFlagger, link: Link(title: nil, url: url), pixelFiring: pixelKit)
        let delegate = MockTabDelegate()
        tab.delegate = delegate
        tab.url = url

        func legacyEntries() -> [BrowsingMenuEntry] {
            tab.buildBrowsingMenu(with: MockMenuBookmarksInteractor(), clearTabsAndData: {})
        }

        func sheetEntries(context: BrowsingMenuContext = .website) -> [BrowsingMenuModel.Entry] {
            tab.buildSheetBrowsingMenu(
                context: context,
                with: MockMenuBookmarksInteractor(),
                browsingMenuSheetCapability: BrowsingMenuSheetDefaultCapability(),
                clearTabsAndData: {}
            )?.sections.flatMap(\.items) ?? []
        }

        XCTAssertFalse(legacyEntries().contains { $0.name == "Hide Toolbars" })
        XCTAssertFalse(sheetEntries().contains { $0.name == "Hide Toolbars" })

        featureFlagger.enabledFeatureFlags = [.hideToolbarsMenuItem]
        featureFlagger.triggerUpdate()

        let legacyNames = legacyEntries().compactMap(\.name)
        let legacyReportIndex = try XCTUnwrap(legacyNames.firstIndex(of: "Report Broken Site"))
        let legacyHideIndex = try XCTUnwrap(legacyNames.firstIndex(of: "Hide Toolbars"))
        XCTAssertEqual(legacyHideIndex, legacyReportIndex + 1)

        let sheet = sheetEntries()
        let sheetReportIndex = try XCTUnwrap(sheet.firstIndex { $0.name == "Report Broken Site" })
        let sheetHideIndex = try XCTUnwrap(sheet.firstIndex { $0.name == "Hide Toolbars" })
        XCTAssertEqual(sheetHideIndex, sheetReportIndex + 1)
        XCTAssertFalse(sheetEntries(context: .newTabPage).contains { $0.name == "Hide Toolbars" })
        XCTAssertFalse(sheetEntries(context: .aiChatTab).contains { $0.name == "Hide Toolbars" })

        let action = sheet[sheetHideIndex].action
        let pixelName = "browsing_menu_hide_toolbar"
        action()
        XCTAssertEqual(delegate.hideToolbarRequestCount, 1)
        XCTAssertFalse(pixelKit.actualFireCalls.contains { $0.pixel.name == pixelName })

        delegate.acceptsHideToolbarRequest = true
        action()
        let hideCalls = pixelKit.actualFireCalls.filter { $0.pixel.name == pixelName }
        XCTAssertEqual(delegate.hideToolbarRequestCount, 2)
        XCTAssertEqual(hideCalls, [ExpectedFireCall(pixel: BrowsingMenuPixel.hideToolbar, frequency: .standard)])

        MockUIDevice.mockUserInterfaceIdiom = .pad
        XCTAssertFalse(legacyEntries().contains { $0.name == "Hide Toolbars" })
        XCTAssertFalse(sheetEntries().contains { $0.name == "Hide Toolbars" })
        action()
        XCTAssertEqual(delegate.hideToolbarRequestCount, 2)
        XCTAssertEqual(pixelKit.actualFireCalls.filter { $0.pixel.name == pixelName }, hideCalls)

        MockUIDevice.mockUserInterfaceIdiom = .phone
        featureFlagger.enabledFeatureFlags = []
        featureFlagger.triggerUpdate()

        action()
        XCTAssertEqual(delegate.hideToolbarRequestCount, 2)
        XCTAssertEqual(pixelKit.actualFireCalls.filter { $0.pixel.name == pixelName }, hideCalls)
        XCTAssertFalse(legacyEntries().contains { $0.name == "Hide Toolbars" })
        XCTAssertFalse(sheetEntries().contains { $0.name == "Hide Toolbars" })
    }

    @MainActor
    func testOnlyFirstMenuOpeningAfterEachToolbarMenuTipRequestsScrolling() {
        let tab = TabViewController.fake(featureFlagger: MockFeatureFlagger(enabledFeatureFlags: [.hideToolbarsMenuItem]))
        XCTAssertFalse(tab.consumeToolbarMenuScrollRequest())

        tab.toolbarMenuTipDidPresent()
        XCTAssertTrue(tab.consumeToolbarMenuScrollRequest())
        XCTAssertFalse(tab.consumeToolbarMenuScrollRequest())
        XCTAssertTrue(tab.showsHideToolbarMenuDot)

        tab.toolbarMenuTipDidPresent()
        XCTAssertTrue(tab.consumeToolbarMenuScrollRequest())
        XCTAssertFalse(tab.consumeToolbarMenuScrollRequest())
    }

    @MainActor
    func testHideToolbarDotRemainsWhenMenuReopensAndClearsOnNavigation() throws {
        let originalIdiom = MockUIDevice.mockUserInterfaceIdiom
        UIDevice.swizzleCurrent()
        defer {
            MockUIDevice.mockUserInterfaceIdiom = originalIdiom
            UIDevice.unswizzleCurrent()
        }
        MockUIDevice.mockUserInterfaceIdiom = .phone
        let url = URL(string: "https://example.com")!
        let tab = TabViewController.fake(
            customWebView: { MenuTestWebView(url: url, configuration: $0) },
            featureFlagger: MockFeatureFlagger(enabledFeatureFlags: [.hideToolbarsMenuItem]),
            link: Link(title: nil, url: url)
        )
        let webView = try XCTUnwrap(tab.webView as? MenuTestWebView)
        tab.webView(webView, didCommit: nil)

        assertHideToolbarDot(false, on: tab)

        tab.toolbarMenuTipDidPresent()
        assertHideToolbarDot(true, on: tab)
        tab.didLaunchBrowsingMenu()
        assertHideToolbarDot(true, on: tab)

        let fragmentURL = URL(string: "https://example.com/#section")!
        let didNavigate = expectation(description: "Tab shows the new fragment")
        let observation = tab.urlPublisher.filter { $0 == fragmentURL }.first().sink { _ in didNavigate.fulfill() }
        webView.currentURL = fragmentURL
        wait(for: [didNavigate], timeout: 2)
        observation.cancel()
        assertHideToolbarDot(false, on: tab)
        XCTAssertFalse(tab.consumeToolbarMenuScrollRequest())

        tab.toolbarMenuTipDidPresent()
        assertHideToolbarDot(true, on: tab)
        tab.webView(webView, didStartProvisionalNavigation: nil)
        tab.webView(webView, didCommit: nil)
        assertHideToolbarDot(false, on: tab)
        XCTAssertFalse(tab.consumeToolbarMenuScrollRequest())
    }

    @MainActor
    private func assertHideToolbarDot(_ expected: Bool, on tab: TabViewController,
                                      file: StaticString = #filePath, line: UInt = #line) {
        let bookmarks = MockMenuBookmarksInteractor()
        let legacyEntry = tab.buildBrowsingMenu(with: bookmarks, clearTabsAndData: {})
            .first { $0.name == UserText.actionHideToolbar }
        let sheet = tab.buildSheetBrowsingMenu(
            context: .website,
            with: bookmarks,
            browsingMenuSheetCapability: BrowsingMenuSheetDefaultCapability(),
            clearTabsAndData: {}
        )
        let sheetEntry = sheet?.sections.flatMap(\.items).first { $0.name == UserText.actionHideToolbar }
        XCTAssertEqual(BrowsingMenuModel.Entry(legacyEntry)?.showNotificationDot, expected, "Popup menu", file: file, line: line)
        XCTAssertEqual(sheetEntry?.showNotificationDot, expected, "Sheet menu", file: file, line: line)
    }

    // MARK: - Privacy Protection toggle SERP gating

    func testToggleProtectionDomainIsNilOnSERP() {
        // On the SERP the Privacy Dashboard is unavailable, so the browsing-menu toggle must be hidden too.
        let privacyInfo = makePrivacyInfo(url: URL(string: "https://duckduckgo.com/?q=catfood&t=h_&ia=web")!)
        XCTAssertTrue(privacyInfo.url.isDuckDuckGoSearch)
        XCTAssertNil(TabViewController.privacyProtectionToggleDomain(for: privacyInfo))
    }

    func testToggleProtectionDomainIsResolvedForRegularSite() {
        let privacyInfo = makePrivacyInfo(url: URL(string: "https://example.com")!)
        XCTAssertEqual(TabViewController.privacyProtectionToggleDomain(for: privacyInfo), "example.com")
    }

    func testToggleProtectionDomainIsResolvedForDuckDuckGoHomepage() {
        // The DuckDuckGo homepage is not a SERP, so the toggle (like the shield/dashboard) stays available.
        let privacyInfo = makePrivacyInfo(url: URL(string: "https://duckduckgo.com")!)
        XCTAssertFalse(privacyInfo.url.isDuckDuckGoSearch)
        XCTAssertEqual(TabViewController.privacyProtectionToggleDomain(for: privacyInfo), "duckduckgo.com")
    }

    func testToggleProtectionDomainIsNilWithoutPrivacyInfo() {
        XCTAssertNil(TabViewController.privacyProtectionToggleDomain(for: nil))
    }

    func testWhenEntryHasDetailCountThenSheetEntryShowsCountWithoutDot() throws {
        let entry = BrowsingMenuEntry.regular(name: "Downloads", image: UIImage(), showNotificationDot: true, detailCount: 3, action: {})

        let sheetEntry = try XCTUnwrap(BrowsingMenuModel.Entry(entry))

        guard case .count(3) = sheetEntry.detail else {
            return XCTFail("Expected a count of 3, got \(String(describing: sheetEntry.detail))")
        }
        XCTAssertFalse(sheetEntry.showNotificationDot)
        XCTAssertEqual(sheetEntry.accessibilityLabel, "Downloads, 3 new")
    }

    func testWhenEntryHasDotWithoutDetailCountThenSheetEntryShowsDotWithoutCount() throws {
        let entry = BrowsingMenuEntry.regular(name: "Downloads", image: UIImage(), showNotificationDot: true, detailCount: nil, action: {})

        let sheetEntry = try XCTUnwrap(BrowsingMenuModel.Entry(entry))

        XCTAssertTrue(sheetEntry.showNotificationDot)
        XCTAssertNil(sheetEntry.detail)
    }

    private func makePrivacyInfo(url: URL) -> PrivacyInfo {
        PrivacyInfo(
            url: url,
            parentEntity: nil,
            protectionStatus: ProtectionStatus(unprotectedTemporary: false, enabledFeatures: [], allowlisted: false, denylisted: false)
        )
    }

    private func makeBuilder(entryBuilder: BrowsingMenuEntryBuilding) -> BrowsingMenuBuilder {
        BrowsingMenuBuilder(entryBuilder: entryBuilder)
    }

    private func makeWebsiteMenu(
        entryBuilder: BrowsingMenuEntryBuilding,
        mergesActionsAndBookmarks: Bool = false
    ) -> BrowsingMenuModel? {
        BrowsingMenuBuilder(
            entryBuilder: entryBuilder,
            options: .init(mergeActionsAndBookmarks: mergesActionsAndBookmarks)
        ).buildMenu(
            context: .website,
            bookmarksInterface: MockMenuBookmarksInteractor(),
            clearTabsAndData: {}
        )
    }

    @MainActor
    private func assertReportBrokenSiteEntry(
        isPresent: Bool,
        on sut: TabViewController,
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        let legacyEntries = sut.buildBrowsingMenu(
            with: MockMenuBookmarksInteractor(),
            clearTabsAndData: {}
        )
        let sheetSections = sut.buildSheetBrowsingMenu(
            context: .website,
            with: MockMenuBookmarksInteractor(),
            browsingMenuSheetCapability: BrowsingMenuSheetDefaultCapability(),
            clearTabsAndData: {}
        )?.sections ?? []

        XCTAssertEqual(legacyEntries.compactMap(\.name).contains(UserText.actionReportBrokenSite), isPresent, file: file, line: line)
        XCTAssertEqual(sheetSections.flatMap(\.items).map(\.name).contains(UserText.actionReportBrokenSite), isPresent, file: file, line: line)
    }

    @MainActor
    private func assertSitePermissionsEntry(
        isPresent: Bool,
        featureEnabled: Bool,
        storedDecision: SitePermissionDecision?,
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        let sut = makeTabViewController(featureEnabled: featureEnabled, storedDecision: storedDecision)
        assertSitePermissionsEntry(isPresent: isPresent, on: sut, file: file, line: line)
    }

    @MainActor
    private func assertSitePermissionsEntry(
        isPresent: Bool,
        on sut: TabViewController,
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        let bookmarksInterface = MockMenuBookmarksInteractor()
        let legacyEntries = sut.buildBrowsingMenu(
            with: bookmarksInterface,
            clearTabsAndData: {}
        )
        let legacyNames = legacyEntries.compactMap(\.name)
        let sheetSections = sut.buildSheetBrowsingMenu(
            context: .website,
            with: bookmarksInterface,
            browsingMenuSheetCapability: BrowsingMenuSheetDefaultCapability(),
            clearTabsAndData: {}
        )?.sections ?? []
        let sheetNames = sheetSections.flatMap(\.items).map(\.name)

        XCTAssertEqual(legacyNames.contains(UserText.sitePermissions), isPresent, file: file, line: line)
        XCTAssertEqual(sheetNames.contains(UserText.sitePermissions), isPresent, file: file, line: line)

        guard isPresent else { return }
        guard let legacySitePermissionsIndex = legacyNames.firstIndex(of: UserText.sitePermissions),
              let legacyBookmarkIndex = legacyNames.firstIndex(of: UserText.actionSaveBookmark),
              let sheetSitePermissionsIndex = sheetNames.firstIndex(of: UserText.sitePermissions),
              let sheetBookmarkIndex = sheetNames.firstIndex(of: UserText.actionSaveBookmark) else {
            XCTFail("Expected Site Permissions and Add Bookmark entries", file: file, line: line)
            return
        }
        XCTAssertLessThan(legacySitePermissionsIndex, legacyBookmarkIndex, file: file, line: line)
        XCTAssertLessThan(sheetSitePermissionsIndex, sheetBookmarkIndex, file: file, line: line)
        XCTAssertTrue(legacyEntries[legacySitePermissionsIndex + 1].isSeparator, file: file, line: line)
        XCTAssertEqual(sheetSections.first { section in
            section.items.contains { $0.name == UserText.sitePermissions }
        }?.items.map(\.name), [UserText.sitePermissions], file: file, line: line)
    }

    @MainActor
    private func makeTabViewController(
        featureEnabled: Bool,
        storedDecision: SitePermissionDecision?,
        store: SitePermissionsStore? = nil,
        fireTab: Bool = false,
        revokePermissionsInOtherTabs: @escaping (SitePermissionKey, Set<SitePermissionType>, String) -> Void = { _, _, _ in }
    ) -> TabViewController {
        let url = URL(string: "https://example.com/path")!
        let store = store ?? SitePermissionsStore(storage: InMemoryKeyValueStore().keyedStoring())
        let site = SitePermissionKey(committedURL: url)!
        if storedDecision == .ask {
            store.resetDecision(for: .camera, at: site)
        } else if let storedDecision {
            store.setPersistentDecision(storedDecision, for: .camera, at: site)
        }

        let sut = TabViewController.fake(
            customWebView: { MenuTestWebView(url: url, configuration: $0) },
            featureFlagger: MockFeatureFlagger(),
            sitePermissionsEnabled: featureEnabled,
            link: Link(title: nil, url: url),
            fireTab: fireTab
        )
        sut.sitePermissionsDependenciesProvider = {
            SitePermissionsDependencies(
                store: store,
                systemPermissionClient: SystemPermissionClient(
                    locationManager: DeniedLocationManager(),
                    avAuthorizationStatus: { _ in .authorized },
                    avRequestAccess: { _, completion in completion(true) },
                    notificationCenter: NotificationCenter()
                ),
                revokePermissionsInOtherTabs: revokePermissionsInOtherTabs
            )
        }
        sut.webView(sut.webView, didCommit: nil)
        return sut
    }

    @MainActor
    private func grantCurrentSessionCameraPermission(on sut: TabViewController,
                                                     file: StaticString = #filePath,
                                                     line: UInt = #line) async {
        let decisionExpectation = expectation(description: "Ephemeral camera permission granted")
        var decisions = [WKPermissionDecision]()
        sut.sitePermissionsPromptHandlerOverride = { _, completion in
            completion(.allowOnce)
        }
        let frameURL = URL(string: "https://example.com/frame")!
        let origin = MockWKSecurityOrigin.new(url: frameURL)
        let frame = WKFrameInfo.mock(
            isMainFrame: false,
            securityOrigin: origin,
            webView: sut.webView,
            request: URLRequest(url: frameURL)
        )
        let bridgeDecision = await sut.mediaCaptureUserScript(
            MediaCaptureUserScript(),
            requestPermissionFor: [.camera],
            requestID: UUID().uuidString.replacingOccurrences(of: "-", with: "") + ":1",
            topLevelOrigin: SitePermissionSecurityOrigin(URL(string: "https://example.com")!)!,
            in: frame,
            webView: sut.webView
        )
        XCTAssertEqual(bridgeDecision, .allow, file: file, line: line)

        sut.webView(sut.webView,
                    requestMediaCapturePermissionFor: origin,
                    initiatedByFrame: frame,
                    type: .camera,
                    decisionHandler: {
                        decisions.append($0)
                        decisionExpectation.fulfill()
                    })

        await fulfillment(of: [decisionExpectation], timeout: 1)
        XCTAssertEqual(decisions, [.grant], file: file, line: line)
    }
}

private final class MockBrowsingMenuEntryBuilder: BrowsingMenuEntryBuilding {

    static let chatsName = "Chats"
    static let bookmarkName = "Bookmark"
    static let downloadsName = "Downloads"
    static let internalFeedbackName = "Send Internal Feedback"
    static let openBookmarksName = "Bookmarks"
    static let sitePermissionsName = "Site Permissions"
    static let translateName = "Translate"

    private let chatsEntry: BrowsingMenuEntry?
    private let internalFeedbackEntry: BrowsingMenuEntry?
    private let includesBookmarkEntries: Bool
    private let sitePermissionsEntry: BrowsingMenuEntry?
    private let includesTabActions: Bool
    private let includesYouTubeEntry: Bool
    private let translateEntry: BrowsingMenuEntry?

    init(
        chatsEntry: BrowsingMenuEntry?,
        internalFeedbackEntry: BrowsingMenuEntry? = nil,
        includesBookmarkEntries: Bool = false,
        sitePermissionsEntry: BrowsingMenuEntry? = nil,
        includesTabActions: Bool = false,
        includesYouTubeEntry: Bool = false,
        translateEntry: BrowsingMenuEntry? = nil
    ) {
        self.chatsEntry = chatsEntry
        self.internalFeedbackEntry = internalFeedbackEntry
        self.includesBookmarkEntries = includesBookmarkEntries
        self.sitePermissionsEntry = sitePermissionsEntry
        self.includesTabActions = includesTabActions
        self.includesYouTubeEntry = includesYouTubeEntry
        self.translateEntry = translateEntry
    }

    func makeAITabMenu() -> [BrowsingMenuEntry] { [] }
    func makeAITabMenuHeaderContent() -> [BrowsingMenuEntry] { [] }
    func makeBrowsingMenu(with bookmarksInterface: MenuBookmarksInteracting,
                          clearTabsAndData: @escaping () -> Void) -> [BrowsingMenuEntry] { [] }
    func makeBrowsingMenuHeaderContent() -> [BrowsingMenuEntry] { [] }
    func makeNewTabEntry() -> BrowsingMenuEntry { .named("New Tab") }
    func makeChatEntry() -> BrowsingMenuEntry? { nil }
    func makeDuckAiChatsEntry() -> BrowsingMenuEntry? { chatsEntry }
    func makeDuckAIMenuItems() -> [BrowsingMenuEntry] { [] }
    func makeSettingsEntry() -> BrowsingMenuEntry { .named("Settings") }
    func makeShareEntry() -> BrowsingMenuEntry { .named("Share") }
    func makeCopyLinkEntry() -> BrowsingMenuEntry? { nil }
    func makePrintEntry() -> BrowsingMenuEntry { .named("Print") }
    func makeDownloadsEntry() -> BrowsingMenuEntry { .named(Self.downloadsName) }
    func makeAutoFillEntry() -> BrowsingMenuEntry? { nil }
    func makeVPNEntry() -> BrowsingMenuEntry? { nil }
    func makeOpenBookmarksEntry() -> BrowsingMenuEntry { .named(Self.openBookmarksName) }
    func makeSitePermissionsEntry() -> BrowsingMenuEntry? { sitePermissionsEntry }
    func makeBookmarkEntries(with bookmarksInterface: MenuBookmarksInteracting) -> (bookmark: BrowsingMenuEntry, favorite: BrowsingMenuEntry)? {
        guard includesBookmarkEntries else { return nil }
        return (.named(Self.bookmarkName), .named("Favorite"))
    }
    func makeFindInPageEntry() -> BrowsingMenuEntry? { includesTabActions ? .named("Find in Page") : nil }
    func makeZoomEntry() -> BrowsingMenuEntry? { includesTabActions ? .named("Zoom") : nil }
    func makeDesktopSiteEntry() -> BrowsingMenuEntry? { includesTabActions ? .named("Desktop Site") : nil }
    func makeReloadEntry() -> BrowsingMenuEntry? { nil }
    func makeToggleProtectionEntry() -> BrowsingMenuEntry? { nil }
    func makeReportBrokenSiteEntry() -> BrowsingMenuEntry? { nil }
    func makeHideToolbarEntry() -> BrowsingMenuEntry? { nil }
    func makeClearDataEntry(clearTabsAndData: @escaping () -> Void) -> BrowsingMenuEntry { .named("Delete Tabs and Data") }
    func makeUseNewDuckAddressEntry() -> BrowsingMenuEntry? { nil }
    func makeKeepSignInEntry() -> BrowsingMenuEntry? { nil }
    func makeYouTubeAdBlockToggleEntry() -> BrowsingMenuEntry? { includesYouTubeEntry ? .named("YouTube Ad Block") : nil }
    func makeSendInternalFeedbackEntry() -> BrowsingMenuEntry? { internalFeedbackEntry }
    func makeTranslateEntry() -> BrowsingMenuEntry? { translateEntry }
}

private final class MockMenuBookmarksInteractor: MenuBookmarksInteracting {

    var favoritesDisplayMode: FavoritesDisplayMode = .displayNative(.mobile)

    func createOrToggleFavorite(title: String, url: URL) {}
    func saveFavorite(title: String?, urlString: String) -> Bool { true }
    func createBookmark(title: String, url: URL) {}
    func favorite(for url: URL) -> BookmarkEntity? { nil }
    func bookmark(for url: URL) -> BookmarkEntity? { nil }
}

private extension BrowsingMenuEntry {

    var name: String? {
        guard case let .regular(name, _, _, _, _, _, _, _, _, _, _, _) = self else { return nil }
        return name
    }

    static func named(_ name: String) -> BrowsingMenuEntry {
        .regular(name: name, image: UIImage(), action: {})
    }
}

private final class DeniedLocationManager: CLLocationManager {

    override var authorizationStatus: CLAuthorizationStatus { .denied }

    // Core Location reports the current authorization once a delegate is set.
    override var delegate: (any CLLocationManagerDelegate)? {
        didSet { delegate?.locationManagerDidChangeAuthorization?(self) }
    }
}

private final class MenuTestWebView: WKWebView {

    var currentURL: URL {
        willSet { willChangeValue(forKey: #keyPath(WKWebView.url)) }
        didSet { didChangeValue(forKey: #keyPath(WKWebView.url)) }
    }

    init(url: URL, configuration: WKWebViewConfiguration) {
        currentURL = url
        super.init(frame: .zero, configuration: configuration)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override var url: URL? {
        currentURL
    }
}
