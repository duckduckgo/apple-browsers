//
//  TabUserScriptScopeTests.swift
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
import WebKit
@testable import DuckDuckGo

/// History items and navigations are plain objects here: the type only compares and tags them.
@MainActor
final class TabUserScriptScopeTests: XCTestCase {

    private var installed: [TabUserScriptScope.Scope] = []
    private lazy var scope = TabUserScriptScope { [unowned self] in self.installed.append($0) }

    private let page = URL(string: "https://example.com/page")!
    private let other = URL(string: "https://example.com/other")!

    // MARK: - Armed reloads

    func testWhenTheArmedReloadIsAllowedThenItsDocumentGetsTheLimitAndKeepsItAfterCommit() {
        let item = NSObject()
        scope.arm(.essentialInSubframes, item: item, url: page)
        XCTAssertEqual(installed, [], "Nothing changes before the reload is allowed")

        allow(.backForward, to: page, at: item)
        XCTAssertEqual(installed, [.essentialInSubframes])
        XCTAssertEqual(scope.committed, .allFrames, "The terminated page is still the displayed one")
        XCTAssertTrue(scope.limitsSubframes)

        commit(item)
        XCTAssertEqual(scope.committed, .essentialInSubframes)
    }

    func testWhenTheErrorPageLoadsThePageAgainThenTheArmedLimitApplies() {
        let item = NSObject()
        scope.arm(.mainFrameOnly, item: item, url: page)

        allow(.other, to: page.appendingFragment("top"), at: item)

        XCTAssertEqual(scope.applied, .mainFrameOnly)
    }

    func testWhenTheTabHasNoHistoryYetThenTheArmedLimitAppliesToThePage() {
        scope.arm(.essentialInSubframes, item: nil, url: page)

        allow(.reload, to: page, at: nil)

        XCTAssertEqual(scope.applied, .essentialInSubframes)
    }

    func testWhenAnotherPageOrALinkIsAllowedFirstThenTheArmIsDropped() {
        let item = NSObject()
        scope.arm(.mainFrameOnly, item: item, url: page)
        allow(.other, to: other, at: item)
        XCTAssertEqual(installed, [])

        allow(.reload, to: page, at: item)
        XCTAssertEqual(installed, [], "The arm is used up by the first allowed navigation")

        scope.arm(.mainFrameOnly, item: item, url: page)
        allow(.linkActivated, to: page, at: item)
        XCTAssertEqual(installed, [])
    }

    func testWhenTheArmedItemIsGoneThenTheArmIsNotUsed() {
        var item: NSObject? = NSObject()
        scope.arm(.mainFrameOnly, item: item, url: page)
        item = nil

        allow(.reload, to: page, at: NSObject())

        XCTAssertEqual(installed, [])
    }

    func testWhenTheArmedReloadIsRedirectedWithinItsSiteThenTheRedirectTargetKeepsTheLimit() {
        let item = NSObject()
        scope.arm(.mainFrameOnly, item: item, url: page, showsToast: true, pageWasProtected: true)
        let navigation = start(.backForward, to: page, at: item)

        // WebKit on iOS tells it is a redirect only after allowing it, as any other navigation.
        allow(.other, to: URL(string: "https://example.com/moved")!, at: item)
        XCTAssertEqual(scope.applied, .allFrames)
        scope.navigationRedirected(navigation)
        commit(item)

        XCTAssertEqual(installed, [.mainFrameOnly, .allFrames, .mainFrameOnly])
        XCTAssertEqual(scope.committed, .mainFrameOnly)
        XCTAssertEqual(scope.committedPageWasProtected, true)
        XCTAssertTrue(scope.consumeToast())
    }

    func testWhenTheArmedReloadIsRedirectedToAnotherSiteThenTheRedirectTargetGetsAllUserScripts() {
        let item = NSObject()
        scope.arm(.mainFrameOnly, item: item, url: page, showsToast: true)
        let navigation = start(.backForward, to: page, at: item)

        allow(.other, to: URL(string: "https://other.com/")!, at: item)
        scope.navigationRedirected(navigation)
        // Back to the armed site: the limit doesn't come back.
        allow(.other, to: other, at: item)
        scope.navigationRedirected(navigation)
        commit(item)

        XCTAssertEqual(installed, [.mainFrameOnly, .allFrames])
        XCTAssertEqual(scope.committed, .allFrames)
        XCTAssertFalse(scope.consumeToast())
    }

    func testWhenANavigationWithoutALimitIsRedirectedThenItKeepsAllUserScripts() {
        let item = loadLimitedPage(.mainFrameOnly)
        let navigation = start(.linkActivated, to: other, at: item)

        allow(.other, to: page, at: item)
        scope.navigationRedirected(navigation)
        commit(NSObject())

        XCTAssertEqual(scope.committed, .allFrames)
    }

    // MARK: - Navigations the limited document schedules

    func testWhenTheLimitedPageNavigatesWithinItsSiteByScriptThenTheNextPageKeepsTheLimit() {
        _ = loadLimitedPage(.essentialInSubframes, pageWasProtected: true)
        _ = scope.consumeToast()

        scope.clientRedirectScheduled(to: other, from: page)
        load(.other, to: other, target: NSObject(), committing: NSObject())

        XCTAssertEqual(scope.committed, .essentialInSubframes)
        XCTAssertEqual(scope.committedPageWasProtected, true)
        XCTAssertEqual(installed, [.essentialInSubframes], "The user content controller isn't reinstalled")
        XCTAssertFalse(scope.consumeToast(), "Only the termination reload shows the toast")
    }

    func testWhenTheLimitedPageReloadsItselfByScriptThenItKeepsTheLimit() {
        let item = loadLimitedPage(.mainFrameOnly)

        scope.clientRedirectScheduled(to: page, from: page)
        load(.reload, to: page, target: item, committing: item)

        XCTAssertEqual(scope.committed, .mainFrameOnly)
    }

    func testWhenTheLimitedPageNavigatesToAnotherSiteByScriptThenTheNextPageGetsAllUserScripts() {
        _ = loadLimitedPage(.essentialInSubframes)
        let otherSite = URL(string: "https://other.com/")!

        scope.clientRedirectScheduled(to: otherSite, from: page)
        load(.other, to: otherSite, target: NSObject(), committing: NSObject())

        XCTAssertEqual(scope.committed, .allFrames)
    }

    func testWhenAPageWithAllUserScriptsNavigatesByScriptThenTheNextPageGetsAllUserScripts() {
        scope.clientRedirectScheduled(to: other, from: page)
        load(.other, to: other, target: NSObject(), committing: NSObject())

        XCTAssertEqual(installed, [])
        XCTAssertEqual(scope.committed, .allFrames)
    }

    func testWhenTheUserNavigatesWithinTheSiteBeforeTheScheduledNavigationThenTheUserNavigationGetsAllUserScripts() {
        _ = loadLimitedPage(.essentialInSubframes)
        let typed = URL(string: "https://example.com/typed")!

        scope.clientRedirectScheduled(to: other, from: page)
        load(.other, to: typed, target: NSObject(), committing: NSObject())
        XCTAssertEqual(scope.committed, .allFrames)

        allow(.other, to: other, at: NSObject())
        XCTAssertEqual(scope.applied, .allFrames, "The user navigation used up the arm")
    }

    func testWhenTheScheduledNavigationIsCancelledThenALaterNavigationGetsAllUserScripts() {
        _ = loadLimitedPage(.essentialInSubframes)

        scope.clientRedirectScheduled(to: other, from: page)
        scope.clientRedirectCancelled()
        allow(.other, to: other, at: NSObject())

        XCTAssertEqual(scope.applied, .allFrames)
    }

    func testWhenTheAppLoadsTheScheduledNavigationAgainWithHeadersThenItKeepsTheLimit() {
        let item = loadLimitedPage(.essentialInSubframes)

        scope.clientRedirectScheduled(to: other, from: page)
        // The app declines the scheduled navigation and loads it with the GPC header: WebKit reports a cancel first.
        _ = scope.beginDecision()
        scope.navigationReissued()
        scope.clientRedirectCancelled()
        allow(.other, to: other, at: item)

        XCTAssertEqual(scope.applied, .essentialInSubframes)
    }

    func testWhenTheAppLoadsAnotherNavigationAgainAfterTheScheduledOneWasCancelledThenItGetsAllUserScripts() {
        let item = loadLimitedPage(.essentialInSubframes)

        scope.clientRedirectScheduled(to: other, from: page)
        // A user navigation cancels the scheduled one before it asks.
        scope.clientRedirectCancelled()
        _ = scope.beginDecision()
        scope.navigationReissued()
        allow(.other, to: other, at: item)

        XCTAssertEqual(scope.applied, .allFrames)
    }

    func testWhenTheProcessTerminatesBeforeTheScheduledNavigationThenALoadOfItsAddressGetsAllUserScripts() {
        let item = loadLimitedPage(.essentialInSubframes)

        scope.clientRedirectScheduled(to: page, from: page)
        scope.webContentProcessTerminated()
        allow(.other, to: page, at: item)

        XCTAssertEqual(scope.applied, .allFrames)
    }

    func testWhenTheScheduledNavigationIsRedirectedThenTheLimitFollowsTheSameSiteRuleOfRedirects() {
        let item = loadLimitedPage(.essentialInSubframes)
        let moved = URL(string: "https://example.com/moved")!

        scope.clientRedirectScheduled(to: other, from: page)
        let navigation = start(.other, to: other, at: item)
        allow(.other, to: moved, at: item)
        scope.navigationRedirected(navigation)
        XCTAssertEqual(scope.applied, .essentialInSubframes)

        allow(.other, to: URL(string: "https://other.com/")!, at: item)
        scope.navigationRedirected(navigation)
        XCTAssertEqual(scope.applied, .allFrames)
    }

    func testWhenBackOrForwardGoesToTheAddressOfAScheduledNavigationThenItGetsAllUserScripts() {
        _ = loadLimitedPage(.essentialInSubframes)

        scope.clientRedirectScheduled(to: other, from: page)
        allow(.backForward, to: other, at: NSObject())

        XCTAssertEqual(scope.applied, .allFrames)
    }

    func testAScheduledNavigationDoesntReplaceOrCancelAnArmedReload() {
        let item = NSObject()
        scope.arm(.mainFrameOnly, item: item, url: page)

        scope.clientRedirectScheduled(to: other, from: page)
        scope.clientRedirectCancelled()
        allow(.reload, to: page, at: item)

        XCTAssertEqual(scope.applied, .mainFrameOnly)
    }

    // MARK: - Displayed document

    func testWhenANavigationFromALimitedPageFailsThenTheLimitIsPutBack() {
        let item = loadLimitedPage(.mainFrameOnly)
        let navigation = start(.other, to: other, at: item)
        XCTAssertEqual(scope.applied, .allFrames)
        XCTAssertEqual(scope.committed, .mainFrameOnly)

        scope.navigationFailed(navigation)

        XCTAssertEqual(scope.applied, .mainFrameOnly)
        XCTAssertEqual(scope.committed, .mainFrameOnly)
        XCTAssertTrue(scope.limitsSubframes)
    }

    func testWhenANavigationFromALimitedPageGetsNoContentThenTheLimitIsPutBack() {
        let item = loadLimitedPage(.essentialInSubframes)
        _ = start(.other, to: other, at: item)
        XCTAssertEqual(scope.applied, .allFrames)

        scope.mainFrameResponseReceived(replacesDocument: false)

        XCTAssertEqual(scope.applied, .essentialInSubframes)
        XCTAssertEqual(scope.committed, .essentialInSubframes)
    }

    func testWhenANavigationIsStoppedBeforeItStartsThenTheLimitIsPutBack() {
        let item = loadLimitedPage(.essentialInSubframes)
        allow(.linkActivated, to: other, at: item)

        scope.navigationFailed(NSObject())

        XCTAssertEqual(scope.applied, .essentialInSubframes)
    }

    func testWhenARedirectedNavigationFailsThenTheLimitIsPutBack() {
        let item = loadLimitedPage(.mainFrameOnly)
        let navigation = start(.linkActivated, to: other, at: item)
        allow(.other, to: URL(string: "https://other.com/")!, at: item)
        scope.navigationRedirected(navigation)

        scope.navigationFailed(navigation)

        XCTAssertEqual(scope.applied, .mainFrameOnly)
    }

    func testWhenAReplacedNavigationFailsLateThenTheNextNavigationKeepsItsUserScripts() {
        let item = loadLimitedPage(.mainFrameOnly)
        let replaced = start(.linkActivated, to: other, at: item)
        allow(.linkActivated, to: URL(string: "https://example.com/third")!, at: item)

        scope.navigationFailed(replaced)

        XCTAssertEqual(scope.applied, .allFrames)
        commit(NSObject())
        XCTAssertEqual(scope.committed, .allFrames)
    }

    func testWhenTheWebContentProcessTerminatesDuringANavigationThenTheLimitIsPutBackAndLateFailuresAreIgnored() {
        let item = loadLimitedPage(.mainFrameOnly)
        let navigation = start(.linkActivated, to: other, at: item)

        scope.webContentProcessTerminated()
        XCTAssertEqual(scope.applied, .mainFrameOnly)

        scope.arm(.mainFrameOnly, item: item, url: page)
        allow(.backForward, to: page, at: item)
        scope.navigationFailed(navigation)
        XCTAssertEqual(scope.applied, .mainFrameOnly)
    }

    func testWhenAnEarlierDecisionIsAnsweredAfterALaterOneThenItIsIgnored() {
        let item = NSObject()
        scope.arm(.mainFrameOnly, item: item, url: page)
        let earlier = scope.beginDecision()
        let later = scope.beginDecision()

        scope.navigationAllowed(decision: later, type: .linkActivated, isSameDocument: false, targetItem: item, url: other)
        scope.navigationAllowed(decision: earlier, type: .reload, isSameDocument: false, targetItem: item, url: page)

        XCTAssertEqual(installed, [])
    }

    func testWhenTheCommittedNavigationFailsAfterCommitThenNothingChanges() {
        let item = NSObject()
        scope.arm(.mainFrameOnly, item: item, url: page)
        let navigation = start(.reload, to: page, at: item)
        commit(item)

        scope.navigationFailed(navigation)

        XCTAssertEqual(scope.applied, .mainFrameOnly)
        XCTAssertEqual(scope.committed, .mainFrameOnly)
    }

    // MARK: - History

    func testWhenTheSamePageIsOpenedAgainAsANewEntryThenBackAndForwardDontCarryTheLimitToIt() {
        let limited = loadLimitedPage(.mainFrameOnly)
        let reopened = NSObject()
        load(.other, to: page, target: limited, committing: reopened)
        XCTAssertEqual(scope.committed, .allFrames)

        load(.backForward, to: page, target: limited, committing: limited, fromCache: true)
        XCTAssertEqual(scope.committed, .mainFrameOnly, "The cached limited page still runs without subframe scripts")
        load(.backForward, to: page, target: reopened, committing: reopened, fromCache: true)
        XCTAssertEqual(scope.committed, .allFrames)
        XCTAssertEqual(scope.applied, .allFrames)
    }

    func testWhenALimitedPageComesBackFromTheBackForwardCacheThenItKeepsItsLimit() {
        let limited = loadLimitedPage(.mainFrameOnly, pageWasProtected: false)
        load(.linkActivated, to: other, target: limited, committing: NSObject())
        XCTAssertNil(scope.committedPageWasProtected)

        allow(.backForward, to: page, at: limited)
        XCTAssertEqual(scope.applied, .allFrames, "Back/forward starts with all user scripts")
        scope.navigationStarted(NSObject())
        commit(limited)

        XCTAssertEqual(scope.committed, .mainFrameOnly)
        XCTAssertEqual(scope.committedPageWasProtected, false, "Each page keeps the protections status it was limited with")
        XCTAssertEqual(scope.applied, .mainFrameOnly, "Frames the restored page adds get its limit")
    }

    func testWhenTwoLimitedPagesComeBackFromTheBackForwardCacheThenEachHasItsOwnProtectionsStatus() {
        let first = loadLimitedPage(.mainFrameOnly, pageWasProtected: true)
        let second = NSObject()
        scope.arm(.essentialInSubframes, item: second, url: other, pageWasProtected: false)
        load(.other, to: other, target: second, committing: second)
        XCTAssertEqual(scope.committedPageWasProtected, false)

        load(.backForward, to: page, target: first, committing: first, fromCache: true)

        XCTAssertEqual(scope.committed, .mainFrameOnly)
        XCTAssertEqual(scope.committedPageWasProtected, true)
    }

    func testWhenANavigationFromALimitedPageFailsThenItsProtectionsStatusStays() {
        let item = loadLimitedPage(.mainFrameOnly, pageWasProtected: true)
        let navigation = start(.linkActivated, to: other, at: item)

        scope.navigationFailed(navigation)

        XCTAssertEqual(scope.committedPageWasProtected, true)
        XCTAssertEqual(scope.applied, .mainFrameOnly)
    }

    func testWhenALimitedPageIsLoadedAgainOnBackThenItGetsAllUserScriptsFromNowOn() {
        let limited = loadLimitedPage(.mainFrameOnly)
        let next = NSObject()
        load(.linkActivated, to: other, target: limited, committing: next)

        load(.backForward, to: page, target: limited, committing: limited)
        XCTAssertEqual(scope.committed, .allFrames)

        load(.backForward, to: other, target: next, committing: next, fromCache: true)
        load(.backForward, to: page, target: limited, committing: limited, fromCache: true)
        XCTAssertEqual(scope.committed, .allFrames, "The item keeps the scope of the document it shows now")
    }

    func testWhenALimitedPageAddsHistoryEntriesThenTheyCarryItsLimitFromTheBackForwardCache() {
        let limited = loadLimitedPage(.essentialInSubframes)
        let pushed = NSObject()
        scope.sameDocumentNavigated(item: pushed)
        load(.linkActivated, to: other, target: pushed, committing: NSObject())

        load(.backForward, to: page, target: pushed, committing: pushed, fromCache: true)

        XCTAssertEqual(scope.committed, .essentialInSubframes)
        XCTAssertNotNil(limited)
    }

    func testWhenASameDocumentNavigationIsAllowedThenUserScriptsDontChange() {
        let item = loadLimitedPage(.mainFrameOnly)

        allow(.linkActivated, to: page.appendingFragment("section"), at: item, isSameDocument: true)

        XCTAssertEqual(scope.applied, .mainFrameOnly)
    }

    func testWhenTheArmedReloadHasNoResponseThenItIsNotTakenForTheBackForwardCache() {
        let item = NSObject()
        scope.arm(.essentialInSubframes, item: item, url: page)
        allow(.backForward, to: page, at: item)

        commit(item)

        XCTAssertEqual(scope.committed, .essentialInSubframes)
    }

    // MARK: - Reloads after a protections change

    func testWhenProtectionsForTheLimitedPageDidntChangeThenItsReloadKeepsTheLimit() {
        let item = loadLimitedPage(.mainFrameOnly, pageWasProtected: true)

        scope.armReloadKeepingLimit(item: item, url: page, pageIsProtected: true)
        load(.reload, to: page, target: item, committing: item)

        XCTAssertEqual(scope.committed, .mainFrameOnly)
        XCTAssertEqual(scope.committedPageWasProtected, true)
        XCTAssertTrue(scope.isMainFrameOnly)
        XCTAssertFalse(scope.canOfferMainFrameOnly)
    }

    func testWhenProtectionsForTheLimitedPageChangedThenItsReloadGetsAllUserScripts() {
        let item = loadLimitedPage(.essentialInSubframes, pageWasProtected: true)

        scope.armReloadKeepingLimit(item: item, url: page, pageIsProtected: false)
        load(.reload, to: page, target: item, committing: item)

        XCTAssertEqual(scope.committed, .allFrames)
        XCTAssertTrue(scope.canOfferMainFrameOnly)
    }

    func testWhenThePageHasAllUserScriptsThenItsReloadAfterAProtectionsChangeKeepsThem() {
        let item = NSObject()
        load(.other, to: page, target: item, committing: item)

        scope.armReloadKeepingLimit(item: item, url: page, pageIsProtected: true)
        load(.reload, to: page, target: item, committing: item)

        XCTAssertEqual(installed, [])
        XCTAssertFalse(scope.isMainFrameOnly)
    }

    // MARK: - Toast and web view

    func testTheReducedProtectionsToastIsShownOnceAfterTheArmedReloadCommits() {
        let item = NSObject()
        scope.arm(.mainFrameOnly, item: item, url: page, showsToast: true)
        let navigation = start(.other, to: page, at: item)
        scope.navigationFailed(navigation)
        XCTAssertFalse(scope.consumeToast(), "No toast for a reload that failed")

        scope.arm(.mainFrameOnly, item: item, url: page, showsToast: true)
        _ = start(.other, to: page, at: item)
        commit(item)

        XCTAssertTrue(scope.consumeToast())
        XCTAssertFalse(scope.consumeToast())
    }

    func testWhenTheTabGetsANewWebViewThenItStartsWithAllUserScripts() {
        let item = loadLimitedPage(.mainFrameOnly)
        scope.arm(.mainFrameOnly, item: item, url: page)

        scope.webViewReplaced()
        allow(.reload, to: page, at: item)

        XCTAssertEqual(scope.committed, .allFrames)
        XCTAssertEqual(scope.applied, .allFrames)
        XCTAssertNil(scope.committedPageWasProtected)
        XCTAssertFalse(scope.limitsSubframes)
    }

    // MARK: - Helpers

    private func allow(_ type: WKNavigationType, to url: URL, at item: NSObject?, isSameDocument: Bool = false) {
        scope.navigationAllowed(decision: scope.beginDecision(), type: type, isSameDocument: isSameDocument, targetItem: item, url: url)
    }

    private func start(_ type: WKNavigationType, to url: URL, at item: NSObject?) -> NSObject {
        allow(type, to: url, at: item)
        let navigation = NSObject()
        scope.navigationStarted(navigation)
        return navigation
    }

    private func commit(_ item: NSObject?) {
        scope.navigationCommitted(item: item)
    }

    /// A navigation that WebKit loads (with a response) or restores from the back/forward cache (without one).
    private func load(_ type: WKNavigationType, to url: URL, target: NSObject?, committing item: NSObject, fromCache: Bool = false) {
        _ = start(type, to: url, at: target)
        if !fromCache { scope.mainFrameResponseReceived() }
        commit(item)
    }

    /// The displayed page, reloaded with `limit` after a termination.
    private func loadLimitedPage(_ limit: TabUserScriptScope.Scope, pageWasProtected: Bool? = nil) -> NSObject {
        let item = NSObject()
        scope.arm(limit, item: item, url: page, pageWasProtected: pageWasProtected)
        load(.backForward, to: page, target: item, committing: item)
        XCTAssertEqual(scope.committed, limit)
        return item
    }

}

private extension URL {
    func appendingFragment(_ fragment: String) -> URL {
        var components = URLComponents(url: self, resolvingAgainstBaseURL: false)!
        components.fragment = fragment
        return components.url!
    }
}
