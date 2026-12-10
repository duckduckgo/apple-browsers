//
//  TabUserScriptScopeIntegrationTests.swift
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

import BrowserServicesKit
import BrowserServicesKitTestsUtils
import Combine
import Core
import FeatureFlags_iOS
@_spi(Testing) import Persistence
import PrivacyConfig
@_spi(Testing) import PixelKit
import WebKit
import XCTest
@testable import DuckDuckGo

/// Loads pages with real user scripts in a `TabViewController` and checks which scripts run in each frame:
/// the termination reloads, the error page's Reload Without Protections, and what restores all scripts.
/// `StubWebServer` serves the pages; terminations kill the real web content process.
@MainActor
final class TabUserScriptScopeIntegrationTests: XCTestCase {

    private var site: FixtureSite!
    private var server: StubWebServer!
    private var probe: FrameScriptProbe!
    private var window: UIWindow!
    private var tabDelegate: MockTabDelegate!
    private var detector: TabTerminationErrorPageDetector!
    private var tab: TabViewController!
    private var catalog: UserScriptCatalog!
    private var networkGuard: NetworkGuard!
    private var popups: [TabViewController] = []

    override func setUp() async throws {
        try await super.setUp()
        let site = FixtureSite()
        self.site = site
        server = StubWebServer { site.reply(to: $0) }
        probe = FrameScriptProbe()
        networkGuard = NetworkGuard()
        detector = TabTerminationErrorPageDetector(settings: TerminationSettings(), formFactor: .phone, isReducedReloadEnabled: { true })
        tabDelegate = MockTabDelegate()
        tabDelegate.onContentProcessDidTerminate = { [unowned self] tab in
            // What `TabManager.invalidateCache(forController:reloadCurrent:)` does for the current tab.
            tab.recoverFromTermination(detector.recordTermination(forTabID: tab.tabModel.uid), recovery: .immediate)
        }
        tab = try await makeTab(probe: probe)
        catalog = try UserScriptCatalog(XCTUnwrap(userContentController(of: tab).contentBlockingAssets))
        window = UIWindow(frame: UIScreen.main.bounds)
        window.rootViewController = tab
        window.makeKeyAndVisible()
    }

    override func tearDown() async throws {
        (popups + [tab]).compactMap { $0 }.forEach { $0.prepareForDataClearing() }
        popups = []
        window?.isHidden = true
        window = nil
        tab = nil
        tabDelegate = nil
        probe = nil
        server = nil
        site = nil
        catalog = nil
        networkGuard = nil
        WKWebView.isStubbingHTTP = false
        try await super.tearDown()
    }

    // MARK: - Fixture

    func testTheCatalogHasEssentialAndOtherScriptsThatRunInSubframes() async throws {
        XCTAssertFalse(catalog.essentialInSubframes.isEmpty)
        XCTAssertTrue(catalog.essentialInSubframes.isStrictSubset(of: catalog.allInSubframes))
        XCTAssertTrue(catalog.allInSubframes.isStrictSubset(of: catalog.mainFrame))

        let page = try await open(FixtureSite.pageURL("a"))

        try await assertFrames(of: page, subframes: catalog.allInSubframes)
        XCTAssertEqual(tab.userScriptScope.committed, .allFrames)
    }

    // MARK: - Termination reloads

    func testTheFirstTerminationReloadsThePageWithAllScripts() async throws {
        let page = try await open(FixtureSite.pageURL("a"))

        let reloaded = try await terminateAndWaitForReload(after: page)

        try await assertFrames(of: reloaded, subframes: catalog.allInSubframes)
        XCTAssertEqual(tab.webView.url, FixtureSite.pageURL("a"))
    }

    func testTheSecondTerminationReloadsThePageWithEssentialScriptsInSubframes() async throws {
        let page = try await openLimitedPage()

        try await assertFrames(of: page, subframes: catalog.essentialInSubframes)
        XCTAssertEqual(tab.userScriptScope.committed, .essentialInSubframes)
        XCTAssertEqual(tab.webView.url, FixtureSite.pageURL("a"))
        try await assertLateFrame(in: page, runs: catalog.essentialInSubframes)
        try await assertLateFrameIsDeniedTheLocation(in: page)
    }

    /// The app was in the background at the second kill: `TabManager` reloads the tab when the app becomes active.
    func testASecondTerminationInTheBackgroundReloadsThePageWithEssentialScriptsWhenTheAppBecomesActive() async throws {
        let page = try await open(FixtureSite.pageURL("a"))
        let first = try await terminateAndWaitForReload(after: page)
        var pendingRecovery: TabViewController?
        tabDelegate.onContentProcessDidTerminate = { pendingRecovery = $0 }
        let reportCount = probe.reports.count

        try await killWebContentProcess()
        try await waitUntil { pendingRecovery != nil }
        XCTAssertEqual(probe.reports.count, reportCount, "Nothing reloads while the app is in the background")
        let outcome = detector.recordTermination(forTabID: tab.tabModel.uid)
        tab.recoverFromTermination(outcome, recovery: .deferred)
        let reloaded = try await probe.waitForPage(since: reportCount)

        XCTAssertGreaterThan(reloaded, first)
        try await assertFrames(of: reloaded, subframes: catalog.essentialInSubframes)
        XCTAssertEqual(tab.userScriptScope.committed, .essentialInSubframes)
        XCTAssertEqual(tab.webView.url, FixtureSite.pageURL("a"))
        try await assertLateFrame(in: reloaded, runs: catalog.essentialInSubframes)
        try await assertLateFrameIsDeniedTheLocation(in: reloaded)
    }

    func testASameSiteRedirectOfTheReducedReloadKeepsItsLimit() async throws {
        let page = try await open(FixtureSite.pageURL("a"))
        let first = try await terminateAndWaitForReload(after: page)
        site.move(FixtureSite.pageURL("a"), to: FixtureSite.pageURL("moved"))

        let reloaded = try await terminateAndWaitForReload(after: first)

        XCTAssertEqual(tab.webView.url, FixtureSite.pageURL("moved"))
        try await assertFrames(of: reloaded, subframes: catalog.essentialInSubframes)
        XCTAssertEqual(tab.userScriptScope.committed, .essentialInSubframes)
        try await assertLateFrame(in: reloaded, runs: catalog.essentialInSubframes)
    }

    func testARedirectOfTheReducedReloadToAnotherSiteLoadsAllScripts() async throws {
        let page = try await open(FixtureSite.pageURL("a"))
        let first = try await terminateAndWaitForReload(after: page)
        let moved = FixtureSite.pageURL("moved", host: FixtureSite.otherHost)
        site.move(FixtureSite.pageURL("a"), to: moved)

        let reloaded = try await terminateAndWaitForReload(after: first)

        XCTAssertEqual(tab.webView.url, moved)
        try await assertFrames(of: reloaded, subframes: catalog.allInSubframes)
        XCTAssertEqual(tab.userScriptScope.committed, .allFrames)
    }

    func testASameSiteRedirectOfReloadWithoutProtectionsKeepsScriptsInTheMainFrameOnly() async throws {
        let page = try await openLimitedPage()
        try await terminateAndWaitForErrorPage()
        site.move(FixtureSite.pageURL("a"), to: FixtureSite.pageURL("moved"))

        tab.onReloadWithoutProtectionsFromErrorPage()
        let reloaded = try await probe.waitForPage(after: page)

        XCTAssertEqual(tab.webView.url, FixtureSite.pageURL("moved"))
        try await assertFrames(of: reloaded, subframes: [])
        XCTAssertEqual(tab.userScriptScope.committed, .mainFrameOnly)
        try await assertLateFrame(in: reloaded, runs: [])
    }

    func testTheThirdTerminationShowsTheErrorPageAndReloadWithoutProtectionsRunsScriptsInTheMainFrameOnly() async throws {
        let page = try await openLimitedPage()

        try await terminateAndWaitForErrorPage()
        XCTAssertFalse(tab.errorReloadWithoutProtectionsButton.isHidden)
        tab.onReloadWithoutProtectionsFromErrorPage()
        let reloaded = try await probe.waitForPage(after: page)

        try await assertFrames(of: reloaded, subframes: [])
        XCTAssertEqual(tab.userScriptScope.committed, .mainFrameOnly)
        XCTAssertEqual(try protectionStatus()["userScriptsMainFrameOnly"] as? Bool, true)
        try await assertLateFrame(in: reloaded, runs: [])
        try await assertLateFrameIsDeniedTheLocation(in: reloaded)
    }

    func testAfterReloadWithoutProtectionsTheNextTerminationShowsTheErrorPageWithoutTheOfferAndItsReloadRunsAllScripts() async throws {
        let page = try await openMainFrameOnlyPage()

        // The error page comes back without the offer, as the user already took it for this page.
        try await terminateAndWaitForErrorPage()
        XCTAssertTrue(tab.errorReloadWithoutProtectionsButton.isHidden)
        tab.onErrorPagePrimaryAction()
        let reloaded = try await probe.waitForPage(after: page)

        try await assertFrames(of: reloaded, subframes: catalog.allInSubframes)
        XCTAssertEqual(tab.userScriptScope.committed, .allFrames)
    }

    func testReloadOnTheErrorPageAfterTheReducedReloadRunsAllScripts() async throws {
        let page = try await openLimitedPage()

        try await terminateAndWaitForErrorPage()
        tab.onErrorPagePrimaryAction()
        let reloaded = try await probe.waitForPage(after: page)

        try await assertFrames(of: reloaded, subframes: catalog.allInSubframes)
    }

    func testReloadOnTheErrorPageWhileTheLimitedPageWaitedToRefreshRunsAllScripts() async throws {
        let page = try await openLimitedPage()
        try await runInPage("document.head.insertAdjacentHTML('beforeend', '<meta http-equiv=\"refresh\" content=\"60\">')")

        try await terminateAndWaitForErrorPage()
        tab.onErrorPagePrimaryAction()
        let reloaded = try await probe.waitForPage(after: page)

        try await assertFrames(of: reloaded, subframes: catalog.allInSubframes)
    }

    func testAfterReloadWithoutProtectionsAFailedLoadAndBackKeepScriptsInTheMainFrameOnly() async throws {
        let page = try await openMainFrameOnlyPage()

        tab.load(url: FixtureSite.unreachableURL)
        // The tab shows its error page shortly after the failure; Back from it hides it.
        try await waitUntil { self.server.requestedURLs.last == FixtureSite.unreachableURL && self.tab.isError }
        tab.goBack()

        XCTAssertEqual(tab.webView.url, FixtureSite.pageURL("a"))
        XCTAssertEqual(probe.currentLoad, page)
        XCTAssertEqual(tab.userScriptScope.committed, .mainFrameOnly)
        XCTAssertEqual(try protectionStatus()["userScriptsMainFrameOnly"] as? Bool, true)
        try await assertLateFrame(in: page, runs: [])
        try await assertLateFrameIsDeniedTheLocation(in: page)
        // The page already crashed with scripts in the main frame only, so the error page doesn't offer that again.
        try await terminateAndWaitForErrorPage()
        XCTAssertTrue(tab.errorReloadWithoutProtectionsButton.isHidden)
    }

    func testTheMainFrameOnlyPageTypedAgainAsANewEntryKeepsAllScriptsThroughBackForwardAndALaterTermination() async throws {
        let limited = try await openMainFrameOnlyPage()
        let next = try await open(FixtureSite.pageURL("next"))
        let typed = try await open(FixtureSite.pageURL("a"))

        let backToNext = try await goInHistory({ tab.goBack() }, to: next, from: typed)
        let backToLimited = try await goInHistory({ tab.goBack() }, to: limited, from: backToNext)
        XCTAssertEqual(tab.userScriptScope.committed, backToLimited == limited ? .mainFrameOnly : .allFrames)
        let forwardToNext = try await goInHistory({ tab.goForward() }, to: backToNext, from: backToLimited)
        let forwardToTyped = try await goInHistory({ tab.goForward() }, to: typed, from: forwardToNext)

        try await assertFrames(of: forwardToTyped, subframes: catalog.allInSubframes)
        XCTAssertEqual(tab.userScriptScope.committed, .allFrames)
        XCTAssertEqual(try protectionStatus()["userScriptsMainFrameOnly"] as? Bool, false)

        // Outside the error page's time window, a kill of this entry gets a normal reload.
        detector = TabTerminationErrorPageDetector(settings: TerminationSettings(), formFactor: .phone, isReducedReloadEnabled: { true })
        let reloaded = try await terminateAndWaitForReload(after: forwardToTyped)
        try await assertFrames(of: reloaded, subframes: catalog.allInSubframes)
        XCTAssertEqual(tab.userScriptScope.committed, .allFrames)
    }

    // MARK: - Leaving the limited page

    func testAScriptNavigationToAnotherSiteLoadsAllScripts() async throws {
        let page = try await openLimitedPage()
        let otherSite = FixtureSite.pageURL("b", host: FixtureSite.otherHost)

        let next = try await navigateFromPage("location.href = '\(otherSite.absoluteString)'", after: page)

        try await assertFrames(of: next, subframes: catalog.allInSubframes)
        XCTAssertEqual(tab.webView.url, otherSite)
        XCTAssertEqual(tab.userScriptScope.committed, .allFrames)
    }

    func testALinkFromTheLimitedPageLoadsAllScripts() async throws {
        let page = try await openLimitedPage()

        let next = try await navigateFromPage("document.getElementById('next').click()", after: page)

        try await assertFrames(of: next, subframes: catalog.allInSubframes)
        XCTAssertEqual(tab.webView.url, FixtureSite.pageURL("next"))
        XCTAssertEqual(tab.userScriptScope.committed, .allFrames)
        XCTAssertEqual(try protectionStatus()["userScriptsMainFrameOnly"] as? Bool, false)
    }

    func testAFormSubmissionFromTheLimitedPageLoadsAllScripts() async throws {
        let page = try await openLimitedPage()

        let next = try await navigateFromPage("document.forms[0].submit()", after: page)

        try await assertFrames(of: next, subframes: catalog.allInSubframes)
    }

    func testAUserReloadOfTheLimitedPageLoadsAllScripts() async throws {
        let page = try await openLimitedPage()

        tab.reload()
        let reloaded = try await probe.waitForPage(after: page)

        try await assertFrames(of: reloaded, subframes: catalog.allInSubframes)
    }

    func testARefreshFromTheMenuOfTheLimitedPageLoadsAllScripts() async throws {
        let page = try await openLimitedPage()

        tab.refresh()
        let reloaded = try await probe.waitForPage(after: page)

        try await assertFrames(of: reloaded, subframes: catalog.allInSubframes)
    }

    func testTypingTheLimitedPageAddressLoadsAllScripts() async throws {
        _ = try await openLimitedPage()

        let typed = try await open(FixtureSite.pageURL("a"))

        try await assertFrames(of: typed, subframes: catalog.allInSubframes)
    }

    func testAScriptNavigationWithinTheSiteRedirectedToAnotherSiteLoadsAllScripts() async throws {
        let page = try await openLimitedPage()
        let otherSite = FixtureSite.pageURL("b", host: FixtureSite.otherHost)
        let redirect = FixtureSite.redirectURL(to: otherSite)

        let next = try await navigateFromPage("location.href = '\(redirect.absoluteString)'", after: page)

        try await assertFrames(of: next, subframes: catalog.allInSubframes)
        XCTAssertEqual(tab.webView.url, otherSite)
        XCTAssertEqual(tab.userScriptScope.committed, .allFrames)
    }

    func testTypingAnAddressWhileTheLimitedPageWaitsToRefreshLoadsAllScripts() async throws {
        let page = try await openLimitedPage()
        try await runInPage("document.head.insertAdjacentHTML('beforeend', '<meta http-equiv=\"refresh\" content=\"30\">')")

        let typed = try await open(FixtureSite.pageURL("a"))

        XCTAssertGreaterThan(typed, page)
        try await assertFrames(of: typed, subframes: catalog.allInSubframes)
        XCTAssertEqual(tab.userScriptScope.committed, .allFrames)
    }

    func testTypingAnotherAddressOfTheSiteWhileTheLimitedPageWaitsToNavigateLoadsAllScripts() async throws {
        _ = try await openLimitedPage()
        try await runInPage("document.head.insertAdjacentHTML('beforeend', '<meta http-equiv=\"refresh\" content=\"30;url=/page/b\">')")

        let typed = try await open(FixtureSite.pageURL("typed"))

        try await assertFrames(of: typed, subframes: catalog.allInSubframes)
        XCTAssertEqual(tab.userScriptScope.committed, .allFrames)
    }

    // MARK: - Navigations of the limited page within its site

    func testAScriptNavigationWithinTheSiteKeepsTheLimit() async throws {
        let page = try await openLimitedPage()

        let next = try await navigateFromPage("location.href = '/page/b'", after: page)

        try await assertFrames(of: next, subframes: catalog.essentialInSubframes)
        XCTAssertEqual(tab.webView.url, FixtureSite.pageURL("b"))
        XCTAssertEqual(tab.userScriptScope.committed, .essentialInSubframes)
        try await assertLateFrame(in: next, runs: catalog.essentialInSubframes)
        try await assertLateFrameIsDeniedTheLocation(in: next)
    }

    func testAScriptNavigationToTheSamePageKeepsTheLimit() async throws {
        let page = try await openLimitedPage()

        let next = try await navigateFromPage("location.href = location.href", after: page)

        try await assertFrames(of: next, subframes: catalog.essentialInSubframes)
        XCTAssertEqual(tab.userScriptScope.committed, .essentialInSubframes)
    }

    func testAPageReloadByScriptKeepsTheLimit() async throws {
        let page = try await openLimitedPage()

        let next = try await navigateFromPage("location.reload()", after: page)

        try await assertFrames(of: next, subframes: catalog.essentialInSubframes)
        XCTAssertEqual(tab.userScriptScope.committed, .essentialInSubframes)
    }

    // The app declines a navigation without the Global Privacy Control header and loads it again with the header.
    func testAPageReloadByScriptOnASiteThatGetsTheGPCHeaderKeepsTheLimit() async throws {
        try sendGPCHeader(to: FixtureSite.host)
        let page = try await openLimitedPage()
        let requestCount = server.requests.count

        let next = try await navigateFromPage("location.reload()", after: page)

        try await assertFrames(of: next, subframes: catalog.essentialInSubframes)
        XCTAssertEqual(tab.userScriptScope.committed, .essentialInSubframes)
        let reload = try XCTUnwrap(server.requests.dropFirst(requestCount).first { $0.url == FixtureSite.pageURL("a") })
        XCTAssertEqual(reload.value(forHTTPHeaderField: "Sec-GPC"), "1")
    }

    func testAScriptNavigationWithinASiteThatGetsTheGPCHeaderKeepsTheLimit() async throws {
        try sendGPCHeader(to: FixtureSite.host)
        let page = try await openLimitedPage()

        let next = try await navigateFromPage("location.href = '/page/b'", after: page)

        try await assertFrames(of: next, subframes: catalog.essentialInSubframes)
        XCTAssertEqual(tab.webView.url, FixtureSite.pageURL("b"))
        XCTAssertEqual(tab.userScriptScope.committed, .essentialInSubframes)
    }

    func testAMetaRefreshWithinTheSiteKeepsTheLimit() async throws {
        let page = try await openLimitedPage()

        let html = "<meta http-equiv=\"refresh\" content=\"0;url=/page/b\">"
        let next = try await navigateFromPage("document.head.insertAdjacentHTML('beforeend', '\(html)')", after: page)

        try await assertFrames(of: next, subframes: catalog.essentialInSubframes)
        XCTAssertEqual(tab.webView.url, FixtureSite.pageURL("b"))
        XCTAssertEqual(tab.userScriptScope.committed, .essentialInSubframes)
    }

    func testAScriptNavigationWithinTheSiteRedirectedWithinTheSiteKeepsTheLimit() async throws {
        let page = try await openLimitedPage()
        let redirect = FixtureSite.redirectURL(to: FixtureSite.pageURL("b"))

        let next = try await navigateFromPage("location.href = '\(redirect.absoluteString)'", after: page)

        try await assertFrames(of: next, subframes: catalog.essentialInSubframes)
        XCTAssertEqual(tab.webView.url, FixtureSite.pageURL("b"))
    }

    func testAScriptNavigationWithinTheSiteAfterReloadWithoutProtectionsKeepsScriptsInTheMainFrameOnly() async throws {
        let page = try await openMainFrameOnlyPage()

        let next = try await navigateFromPage("location.href = '/page/b'", after: page)

        try await assertFrames(of: next, subframes: [])
        XCTAssertEqual(tab.userScriptScope.committed, .mainFrameOnly)
    }

    func testABackForwardCacheRestoreOfAPageReachedByScriptKeepsItsLimit() async throws {
        let page = try await openLimitedPage()
        let next = try await navigateFromPage("location.href = '/page/b'", after: page)
        let other = try await open(FixtureSite.pageURL("c"))
        try await assertFrames(of: other, subframes: catalog.allInSubframes)

        let restored = try await goInHistory({ tab.goBack() }, to: next, from: other)

        XCTAssertEqual(restored, next)
        XCTAssertEqual(tab.userScriptScope.committed, .essentialInSubframes)
        try await assertLateFrame(in: next, runs: catalog.essentialInSubframes)
    }

    // MARK: - Staying on the limited page

    func testSameDocumentNavigationsKeepTheLimit() async throws {
        let page = try await openLimitedPage()

        try await runInPage("history.pushState({}, '', '/page/pushed')")
        try await runInPage("location.hash = 'fragment'")
        try await waitForURL(URL(string: "https://example.com/page/pushed#fragment")!)

        XCTAssertEqual(probe.currentLoad, page)
        XCTAssertEqual(tab.userScriptScope.committed, .essentialInSubframes)
        try await assertLateFrame(in: page, runs: catalog.essentialInSubframes)
    }

    func testASubframeNavigationInTheLimitedPageKeepsItsLimit() async throws {
        let page = try await openLimitedPage()

        try await runInPage("document.getElementById('same').src = '/frame?name=\(FixtureSite.lateFrameName)&load=\(page)'")
        try await probe.waitForFrame(FixtureSite.lateFrameName, load: page)

        let scripts = try await probe.scripts(in: tab.webView, load: page, catalog: catalog, frames: [FixtureSite.lateFrameName])
        XCTAssertEqual(scripts[FixtureSite.lateFrameName], catalog.essentialInSubframes)
        XCTAssertEqual(probe.currentLoad, page)
        XCTAssertEqual(tab.userScriptScope.committed, .essentialInSubframes)
        try await assertLateFrameIsDeniedTheLocation(in: page)
    }

    func testAStoppedNavigationFromTheLimitedPageKeepsItsLimit() async throws {
        let page = try await openLimitedPage()

        try await runInPage("location.href = '\(FixtureSite.onOtherSite(FixtureSite.hangURL).absoluteString)'")
        try await waitUntil { self.server.hangingRequestCount == 1 }
        XCTAssertEqual(userContentController(of: tab).userScriptFrameScope, .allFrames, "The navigation switches the scope at decide")
        tab.stopLoading()
        try await waitUntil { !self.tab.webView.isLoading }

        XCTAssertEqual(tab.userScriptScope.committed, .essentialInSubframes)
        try await assertLateFrame(in: page, runs: catalog.essentialInSubframes)
        try await assertLateFrameIsDeniedTheLocation(in: page)
    }

    func testAFailedNavigationFromTheLimitedPageKeepsItsLimit() async throws {
        let page = try await openLimitedPage()

        try await runInPage("location.href = '\(FixtureSite.onOtherSite(FixtureSite.unreachableURL).absoluteString)'")
        try await waitUntil { self.server.requestedURLs.last == FixtureSite.onOtherSite(FixtureSite.unreachableURL) && !self.tab.webView.isLoading }

        XCTAssertEqual(tab.userScriptScope.committed, .essentialInSubframes)
        try await assertLateFrame(in: page, runs: catalog.essentialInSubframes)
        try await assertLateFrameIsDeniedTheLocation(in: page)
    }

    func testANoContentResponseFromTheLimitedPageKeepsItsLimit() async throws {
        let page = try await openLimitedPage()

        try await runInPage("location.href = '\(FixtureSite.onOtherSite(FixtureSite.noContentURL).absoluteString)'")
        // WebKit keeps the page and tells nothing after the response: the tab puts the limit back on it.
        try await waitUntil { self.server.requestedURLs.last == FixtureSite.onOtherSite(FixtureSite.noContentURL) && self.tab.userScriptScope.applied == .essentialInSubframes }

        XCTAssertEqual(probe.currentLoad, page)
        XCTAssertEqual(tab.userScriptScope.committed, .essentialInSubframes)
        try await assertLateFrame(in: page, runs: catalog.essentialInSubframes)
        try await assertLateFrameIsDeniedTheLocation(in: page)
    }

    func testADownloadFromTheLimitedPageKeepsItsLimit() async throws {
        let page = try await openLimitedPage()

        try await runInPage("location.href = '\(FixtureSite.onOtherSite(FixtureSite.downloadURL).absoluteString)'")
        // The navigation waits for the Save to Downloads prompt; cancelling it cancels the navigation.
        try await waitUntil { self.tab.presentedViewController is UIAlertController }
        tab.presentedViewController?.dismiss(animated: false)
        try await waitUntil { !self.tab.webView.isLoading }
        XCTAssertEqual(server.requestedURLs.last, FixtureSite.onOtherSite(FixtureSite.downloadURL))

        XCTAssertEqual(probe.currentLoad, page)
        XCTAssertEqual(tab.userScriptScope.committed, .essentialInSubframes)
        try await assertLateFrame(in: page, runs: catalog.essentialInSubframes)
        try await assertLateFrameIsDeniedTheLocation(in: page)
    }

    // MARK: - Back and forward

    func testBackToTheLimitedPageShowsItAsItWasLoaded() async throws {
        let limited = try await openLimitedPage()
        let next = try await navigateFromPage("document.getElementById('next').click()", after: limited)

        let back = try await goInHistory({ tab.goBack() }, to: limited, from: next)

        // From the back/forward cache: the page keeps the frames it had, and the tab says so.
        XCTAssertEqual(back, limited, "The limited page comes back from the back/forward cache")
        try await assertFrames(of: limited, subframes: catalog.essentialInSubframes)
        XCTAssertEqual(tab.userScriptScope.committed, .essentialInSubframes)
        XCTAssertEqual(try protectionStatus()["userScriptsMainFrameOnly"] as? Bool, false)
        try await assertLateFrame(in: limited, runs: catalog.essentialInSubframes)
        try await assertLateFrameIsDeniedTheLocation(in: limited)
    }

    func testHistoryBackByScriptToTheLimitedPageShowsItAsItWasLoaded() async throws {
        let limited = try await openLimitedPage()
        let next = try await navigateFromPage("document.getElementById('next').click()", after: limited)

        let back = try await goInHistory({
            tab.webView.evaluateJavaScript("history.back()", in: nil, in: .page, completionHandler: nil)
        }, to: limited, from: next)

        XCTAssertEqual(back, limited, "The limited page comes back from the back/forward cache")
        try await assertFrames(of: limited, subframes: catalog.essentialInSubframes)
        XCTAssertEqual(tab.userScriptScope.committed, .essentialInSubframes)
        try await assertLateFrame(in: limited, runs: catalog.essentialInSubframes)
        try await assertLateFrameIsDeniedTheLocation(in: limited)
    }

    func testForwardFromTheLimitedPageShowsThePageWithAllScripts() async throws {
        let limited = try await openLimitedPage()
        let next = try await navigateFromPage("document.getElementById('next').click()", after: limited)
        let back = try await goInHistory({ tab.goBack() }, to: limited, from: next)

        let forward = try await goInHistory({ tab.goForward() }, to: next, from: back)

        try await assertFrames(of: forward, subframes: catalog.allInSubframes)
        XCTAssertEqual(tab.userScriptScope.committed, .allFrames)
        try await assertLateFrame(in: forward, runs: catalog.allInSubframes)
    }

    func testTheLimitedPageAsANewHistoryEntryThenBackAndForwardKeepEachEntryConsistent() async throws {
        let limited = try await openLimitedPage()
        let next = try await open(FixtureSite.pageURL("next"))
        let typed = try await open(FixtureSite.pageURL("a"))
        try await assertFrames(of: typed, subframes: catalog.allInSubframes)

        let backToNext = try await goInHistory({ tab.goBack() }, to: next, from: typed)
        let backToLimited = try await goInHistory({ tab.goBack() }, to: limited, from: backToNext)
        let limitedScripts = backToLimited == limited ? catalog.essentialInSubframes : catalog.allInSubframes
        try await assertFrames(of: backToLimited, subframes: limitedScripts)

        let forwardToNext = try await goInHistory({ tab.goForward() }, to: backToNext, from: backToLimited)
        let forwardToTyped = try await goInHistory({ tab.goForward() }, to: typed, from: forwardToNext)
        try await assertFrames(of: forwardToTyped, subframes: catalog.allInSubframes)
        XCTAssertEqual(tab.userScriptScope.committed, .allFrames)
        XCTAssertEqual(try protectionStatus()["userScriptsMainFrameOnly"] as? Bool, false)
    }

    // MARK: - New web views

    func testAPopupFromTheLimitedPageRunsTheScriptsOfAPopupFromAPageWithoutTheLimit() async throws {
        _ = try await open(FixtureSite.pageURL("a"))
        let withoutLimit = try await scriptsOfPopup(openedBy: "window.open('/page/popup')")
        let page = try await openLimitedPage()

        let fromLimitedPage = try await scriptsOfPopup(openedBy: "window.open('/page/popup')")

        XCTAssertEqual(fromLimitedPage, withoutLimit)
        XCTAssertFalse(try XCTUnwrap(fromLimitedPage["same"]).isSubset(of: catalog.essentialInSubframes),
                       "The popup's subframes run scripts that aren't essential")
        XCTAssertEqual(tab.userScriptScope.committed, .essentialInSubframes)
        try await assertLateFrame(in: page, runs: catalog.essentialInSubframes)
    }

    func testATargetBlankLinkFromTheLimitedPageRunsTheScriptsOfOneFromAPageWithoutTheLimit() async throws {
        _ = try await open(FixtureSite.pageURL("a"))
        let withoutLimit = try await scriptsOfPopup(openedBy: "document.getElementById('popup').click()")
        _ = try await openLimitedPage()

        let fromLimitedPage = try await scriptsOfPopup(openedBy: "document.getElementById('popup').click()")

        XCTAssertEqual(fromLimitedPage, withoutLimit)
        XCTAssertFalse(try XCTUnwrap(fromLimitedPage["same"]).isSubset(of: catalog.essentialInSubframes),
                       "The new tab's subframes run scripts that aren't essential")
    }

    // MARK: - Geolocation

    /// WebKit reads which methods its UI delegate has only when `uiDelegate` is set. The tab sets it with all scripts in
    /// every frame, so WebKit asks it for a subframe's location only after the tab sets it again for the limit.
    func testWebKitAsksTheTabForTheLocationOnlyWhileSubframesRunWithoutOurScripts() async throws {
        let spy = GeolocationPermissionCallSpy()
        defer { spy.restore() }
        _ = try await open(FixtureSite.pageURL("a"))
        XCTAssertFalse(tab.responds(to: spy.selector))

        let page = try await openLimitedPage()
        XCTAssertTrue(tab.responds(to: spy.selector))
        try await assertLateFrame(in: page, runs: catalog.essentialInSubframes)
        try await assertLateFrameIsDeniedTheLocation(in: page)
        XCTAssertEqual(spy.subframeRequests, 1, "WebKit asked the tab, not its own location flow")

        tab.reload()
        let reloaded = try await probe.waitForPage(after: page)
        try await assertFrames(of: reloaded, subframes: catalog.allInSubframes)
        XCTAssertFalse(tab.responds(to: spy.selector))
    }

    // MARK: - Protections changes

    func testAProtectionsChangeForAnotherSiteReloadsTheLimitedPageWithItsLimit() async throws {
        let page = try await openLimitedPage()

        try installUnprotectedSitesUpdate()
        let reloaded = try await probe.waitForPage(after: page)

        try await assertFrames(of: reloaded, subframes: catalog.essentialInSubframes)
        XCTAssertEqual(tab.userScriptScope.committed, .essentialInSubframes)
    }

    func testAProtectionsChangeForAnotherSiteKeepsScriptsInTheMainFrameOnly() async throws {
        let page = try await openMainFrameOnlyPage()

        try installUnprotectedSitesUpdate()
        let reloaded = try await probe.waitForPage(after: page)

        try await assertFrames(of: reloaded, subframes: [])
        XCTAssertEqual(tab.userScriptScope.committed, .mainFrameOnly)
        XCTAssertEqual(try protectionStatus()["userScriptsMainFrameOnly"] as? Bool, true)
    }

    func testAGlobalPrivacyControlChangeReloadsTheLimitedPageWithItsLimit() async throws {
        let page = try await openLimitedPage()

        try installRulesUpdate(changes: [AppUserDefaults.Notifications.doNotSellStatusChange.rawValue: .notification])
        let reloaded = try await probe.waitForPage(after: page)

        try await assertFrames(of: reloaded, subframes: catalog.essentialInSubframes)
        XCTAssertEqual(tab.userScriptScope.committed, .essentialInSubframes)
    }

    func testTurningProtectionsOffForTheLimitedSiteReloadsItWithAllScripts() async throws {
        let page = try await openLimitedPage()
        let privacyConfig = try XCTUnwrap(tab.privacyConfigurationManager.privacyConfig as? PrivacyConfigurationMock)
        privacyConfig.protectedDomains = [FixtureSite.otherHost]
        privacyConfig.userUnprotected = [FixtureSite.host]

        try installUnprotectedSitesUpdate()
        let reloaded = try await probe.waitForPage(after: page)

        try await assertFrames(of: reloaded, subframes: catalog.allInSubframes)
        XCTAssertEqual(tab.userScriptScope.committed, .allFrames)
    }

    // MARK: - Steps

    /// Loads `url` as the user would from the address bar.
    private func open(_ url: URL) async throws -> Int {
        let before = probe.currentLoad
        tab.load(url: url)
        return try await probe.waitForPage(after: before)
    }

    /// `/page/a` after two terminations: essential scripts in subframes.
    private func openLimitedPage() async throws -> Int {
        let page = try await open(FixtureSite.pageURL("a"))
        let first = try await terminateAndWaitForReload(after: page)
        return try await terminateAndWaitForReload(after: first)
    }

    /// `/page/a` after Reload Without Protections on the error page: scripts in the main frame only.
    private func openMainFrameOnlyPage() async throws -> Int {
        let page = try await openLimitedPage()
        try await terminateAndWaitForErrorPage()
        tab.onReloadWithoutProtectionsFromErrorPage()
        return try await probe.waitForPage(after: page)
    }

    private func terminateAndWaitForReload(after page: Int) async throws -> Int {
        let reportCount = probe.reports.count
        try await killWebContentProcess()
        return try await probe.waitForPage(since: reportCount)
    }

    private func terminateAndWaitForErrorPage() async throws {
        try await killWebContentProcess()
        try await waitUntil { self.tab.webView.isHidden }
    }

    /// WebKit reports pid 0 while it has no web content process, and `kill(0, …)` would kill the test host's process group.
    private func killWebContentProcess() async throws {
        try await waitUntil { self.webContentProcessIdentifier > 0 && !self.tab.webView.isLoading }
        try await Task.sleep(nanoseconds: 500_000_000)
        let pid = webContentProcessIdentifier
        guard pid > 0 else { throw CancellationError() }
        XCTAssertEqual(kill(pid, SIGKILL), 0, "Cannot kill the web content process \(pid)")
    }

    private var webContentProcessIdentifier: pid_t {
        (tab.webView.value(forKey: "_webProcessIdentifier") as? pid_t) ?? 0
    }

    /// Runs `script` in the main frame and waits for the page it navigates to.
    private func navigateFromPage(_ script: String, after page: Int) async throws -> Int {
        try await runInPage(script)
        return try await probe.waitForPage(after: page)
    }

    /// Turns on the Global Privacy Control header for `host`, as the privacy configuration does for a few sites.
    private func sendGPCHeader(to host: String) throws {
        let privacyConfig = try XCTUnwrap(tab.privacyConfigurationManager.privacyConfig as? PrivacyConfigurationMock)
        privacyConfig.enabledFeaturesForVersions[.gpc] = [AppVersionProvider().appVersion() ?? ""]
        privacyConfig.enabledFeatures[.gpc] = [host]
        privacyConfig.settings[.gpc] = ["gpcHeaderEnabledSites": [host]]
    }

    private func runInPage(_ script: String) async throws {
        // The Swift overlay of `evaluateJavaScript` traps on a nil result, and a script that navigates may get one.
        tab.webView.evaluateJavaScript(script, in: nil, in: .page, completionHandler: nil)
    }

    /// Runs a back/forward `step` to history `entry` from page `page`: returns `entry` when it comes back from the
    /// back/forward cache, or the load of a new page.
    private func goInHistory(_ step: () -> Void, to entry: Int, from page: Int) async throws -> Int {
        let reportCount = probe.reports.count
        step()
        try await waitUntil { self.isRestored(entry, since: reportCount) || self.probe.currentLoad.map { $0 > page && $0 != entry } == true }
        if isRestored(entry, since: reportCount) { return entry }
        return try await probe.waitForPage(after: page)
    }

    private func isRestored(_ page: Int, since reportCount: Int) -> Bool {
        probe.reports.dropFirst(reportCount).contains { $0.name == FixtureSite.mainFrameName && $0.load == page && $0.persisted }
    }

    private func waitForURL(_ url: URL) async throws {
        try await waitUntil { self.tab.webView.url == url }
    }

    private func waitUntil(timeout: TimeInterval = 10, file: StaticString = #filePath, line: UInt = #line,
                           _ condition: @MainActor () -> Bool) async throws {
        let deadline = Date().addingTimeInterval(timeout)
        while !condition() {
            guard Date() < deadline else {
                XCTFail("Timed out", file: file, line: line)
                throw CancellationError()
            }
            try await Task.sleep(nanoseconds: 20_000_000)
        }
    }

    // MARK: - Checks

    private func expected(subframes: Set<String>) -> [String: Set<String>] {
        FixtureSite.frameNames.reduce(into: [:]) {
            $0[$1] = $1 == FixtureSite.mainFrameName ? catalog.mainFrame : subframes
        }
    }

    /// Every frame of page `load`: all scripts in the main frame, `subframes` in each subframe.
    private func assertFrames(of load: Int, subframes: Set<String>, file: StaticString = #filePath, line: UInt = #line) async throws {
        let scripts = try await probe.scripts(in: tab.webView, load: load, catalog: catalog, file: file, line: line)
        for name in FixtureSite.frameNames {
            let expected = name == FixtureSite.mainFrameName ? catalog.mainFrame : subframes
            XCTAssertEqual(scripts[name], expected, "Frame \(name) of page \(load)", file: file, line: line)
        }
    }

    /// A subframe the displayed page adds now gets the scripts of the tab's current scope.
    private func assertLateFrame(in load: Int, runs expected: Set<String>, file: StaticString = #filePath, line: UInt = #line) async throws {
        try await runInPage("addLateFrame()")
        try await probe.waitForFrame(FixtureSite.lateFrameName, load: load, file: file, line: line)
        let scripts = try await probe.scripts(in: tab.webView, load: load, catalog: catalog, frames: [FixtureSite.lateFrameName],
                                              file: file, line: line)
        XCTAssertEqual(scripts[FixtureSite.lateFrameName], expected, "New subframe of page \(load)", file: file, line: line)
    }

    /// The `late` subframe asks for the location: WebKit asks the tab, which denies subframes without our scripts.
    private func assertLateFrameIsDeniedTheLocation(in load: Int, file: StaticString = #filePath, line: UInt = #line) async throws {
        let request = """
        return await Promise.race([
            new Promise(resolve => navigator.geolocation.getCurrentPosition(() => resolve('granted'), error => resolve(error.code))),
            new Promise(resolve => setTimeout(() => resolve('no answer'), 3000))
        ])
        """
        let result = try await probe.run(request, inFrame: FixtureSite.lateFrameName, load: load, of: tab.webView)
        XCTAssertEqual(result as? Int, 1, "PERMISSION_DENIED expected, got \(String(describing: result))", file: file, line: line)
    }

    private func protectionStatus() throws -> [String: Any] {
        let data = try JSONEncoder().encode(tab.makeProtectionStatus(for: FixtureSite.host))
        return try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
    }

    // MARK: - Tabs

    private func makeTab(probe: FrameScriptProbe, configuration: WKWebViewConfiguration? = nil,
                         link: URL = FixtureSite.pageURL("a")) async throws -> TabViewController {
        let assets = PassthroughSubject<ContentBlockingUpdating.NewContent, Never>()
        let tab = makeController(configuration: configuration ?? .nonPersistent(), assets: assets, link: link)
        probe.install(in: userContentController(of: tab))
        try await installContentBlockingAssets(assets, in: userContentController(of: tab))
        return tab
    }

    /// Opens a new web view from the displayed page with `script` and returns the scripts in the frames of its page.
    private func scriptsOfPopup(openedBy script: String, file: StaticString = #filePath,
                                line: UInt = #line) async throws -> [String: Set<String>] {
        let popupProbe = FrameScriptProbe()
        let opened = expectation(description: "Popup web view made")
        tabDelegate.onNewWebViewRequest = { [unowned self] _, configuration, _ in
            defer { opened.fulfill() }
            return makePopup(configuration: configuration, probe: popupProbe).webView
        }
        let popupCount = popups.count
        try await runInPage(script)
        await fulfillment(of: [opened], timeout: 5)
        let popupPage = try await popupProbe.waitForPage(after: nil, file: file, line: line)
        let popup = try XCTUnwrap(popups.dropFirst(popupCount).first, file: file, line: line)
        XCTAssertEqual(popup.userScriptScope.committed, .allFrames, file: file, line: line)
        return try await popupProbe.scripts(in: popup.webView, load: popupPage, catalog: catalog, file: file, line: line)
    }

    /// The tab a page opens; WebKit loads its first page once the web view is returned.
    private func makePopup(configuration: WKWebViewConfiguration, probe: FrameScriptProbe) -> TabViewController {
        let assets = PassthroughSubject<ContentBlockingUpdating.NewContent, Never>()
        let popup = makeController(configuration: configuration, assets: assets, link: FixtureSite.pageURL("popup"))
        popups.append(popup)
        probe.install(in: userContentController(of: popup))
        Task { try await installContentBlockingAssets(assets, in: userContentController(of: popup)) }
        return popup
    }

    private func makeController(configuration: WKWebViewConfiguration,
                                assets: PassthroughSubject<ContentBlockingUpdating.NewContent, Never>,
                                link: URL) -> TabViewController {
        let tab = TabViewController.fake(configuration: configuration,
                                         customWebView: { [server] configuration in
                                             // A popup's configuration comes from its opener, handlers included.
                                             if configuration.urlSchemeHandler(forURLScheme: "https") == nil {
                                                 server!.install(in: configuration)
                                             }
                                             return WKWebView(frame: UIScreen.main.bounds, configuration: configuration)
                                         },
                                         featureFlagger: MockFeatureFlagger(enabledFeatureFlags: [.tabTerminationReducedReload]),
                                         // Geolocation in a limited page's subframes is denied only with site permissions.
                                         sitePermissionsEnabled: true,
                                         specialErrorPageNavigationHandler: networkGuard,
                                         contentBlockingAssetsPublisher: assets.eraseToAnyPublisher(),
                                         link: Link(title: nil, url: link),
                                         pixelFiring: PixelKitMock())
        tab.delegate = tabDelegate
        let privacyConfig = tab.privacyConfigurationManager.privacyConfig as? PrivacyConfigurationMock
        privacyConfig?.protectedDomains = [FixtureSite.host, FixtureSite.otherHost]
        // As in the app, a navigation waits for the content blocking assets: a popup loads before they are installed.
        privacyConfig?.enabledFeaturesForVersions[.contentBlocking] = [AppVersionProvider().appVersion() ?? ""]
        return tab
    }

    private func userContentController(of tab: TabViewController) -> UserContentController {
        tab.webView.configuration.userContentController as! UserContentController // swiftlint:disable:this force_cast
    }

    private func installContentBlockingAssets(_ assets: PassthroughSubject<ContentBlockingUpdating.NewContent, Never>,
                                              in userContentController: UserContentController) async throws {
        let installed = expectation(description: "Content blocking assets installed")
        let subscription = userContentController.$contentBlockingAssets.compactMap { $0 }.first().sink { _ in installed.fulfill() }
        defer { subscription.cancel() }
        assets.send(.init(rulesUpdate: .init(rules: [], changes: [:], completionTokens: []),
                          sourceProvider: DefaultScriptSourceProvider(dependencies: .makeMock(privacyConfig: EmbeddedPrivacyConfigurationManager())),
                          duckAiNativeStorageHandler: nil,
                          segmentSkipPreferences: SegmentSkipPreferences(store: InMemoryKeyValueStore())))
        await fulfillment(of: [installed], timeout: 10)
    }

    /// The update content blocking sends after the unprotected sites list changes.
    private func installUnprotectedSitesUpdate() throws {
        let tdsKey = DefaultContentBlockerRulesListsSource.Constants.trackerDataSetRulesListName
        try installRulesUpdate(changes: [tdsKey: .unprotectedSites])
    }

    /// The update content blocking sends after a setting its scripts read changed, such as Global Privacy Control.
    private func installRulesUpdate(changes: [String: ContentBlockerRulesIdentifier.Difference]) throws {
        let userContentController = userContentController(of: tab)
        let userScripts = try XCTUnwrap(userContentController.contentBlockingAssets?.userScripts)
        let updateEvent = ContentBlockerRulesManager.UpdateEvent(rules: [], changes: changes, completionTokens: [])
        tab.userContentController(userContentController, didInstallContentRuleLists: [:], userScripts: userScripts, updateEvent: updateEvent)
    }

}

/// Counts WebKit's calls of the tab's geolocation permission method, which its own location flow doesn't make.
@MainActor
private final class GeolocationPermissionCallSpy {

    private typealias Implementation = @convention(c) (AnyObject, Selector, WKWebView, WKSecurityOrigin, WKFrameInfo,
                                                       @escaping @convention(block) (WKPermissionDecision) -> Void) -> Void
    private typealias Replacement = @convention(block) (AnyObject, WKWebView, WKSecurityOrigin, WKFrameInfo,
                                                        @escaping @convention(block) (WKPermissionDecision) -> Void) -> Void

    let selector: Selector
    private(set) var subframeRequests = 0
    private let method: Method
    private let original: IMP

    init() {
        if #available(iOS 27.0, *) {
            selector = NSSelectorFromString("webView:requestGeolocationPermissionForOrigin:initiatedByFrame:decisionHandler:")
        } else {
            selector = NSSelectorFromString("_webView:requestGeolocationPermissionForOrigin:initiatedByFrame:decisionHandler:")
        }
        method = class_getInstanceMethod(TabViewController.self, selector)!
        original = method_getImplementation(method)
        let callOriginal = unsafeBitCast(original, to: Implementation.self)
        let selector = selector
        let replacement: Replacement = { [weak self] tab, webView, origin, frame, decisionHandler in
            MainActor.assumeIsolated {
                if !frame.isMainFrame { self?.subframeRequests += 1 }
            }
            callOriginal(tab, selector, webView, origin, frame, decisionHandler)
        }
        method_setImplementation(method, imp_implementationWithBlock(replacement))
    }

    func restore() {
        method_setImplementation(method, original)
    }

}

/// Content Scope Scripts parse this config and stop on an empty one, before the loader marks them as run.
private final class EmbeddedPrivacyConfigurationManager: PrivacyConfigurationManagerMock {
    override var currentConfig: Data { AppPrivacyConfigurationDataProvider().embeddedData }
}

private struct TerminationSettings: TabTerminationErrorPageSettingsProviding {
    let terminationCount = 2
    let timeWindow: TimeInterval = 180
    let supportedFormFactors = Set(TabTerminationErrorPageSettings.FormFactor.allCases)
}

/// Lets every response through and refuses TLS for connections WebKit opens to the network: it preconnects to the
/// host of a load even when `StubWebServer` serves it.
private final class NetworkGuard: DummySpecialErrorPageNavigationHandler {

    override init() {
        super.init()
        handlesNavigationResponse = false
    }

    override func handleWebView(_ webView: WKWebView, didReceive challenge: URLAuthenticationChallenge,
                                completionHandler: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void) {
        completionHandler(.cancelAuthenticationChallenge, nil)
    }

}
