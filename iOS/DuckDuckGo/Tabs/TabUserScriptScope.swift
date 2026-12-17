//
//  TabUserScriptScope.swift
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
import WebKit
import BrowserServicesKit

/// Which frames of a tab's documents get our user scripts after its web content process terminated.
///
/// The user content controller has one scope for the whole web view, and a document gets the scope the controller
/// has when it is created. So the scope switches when a main-frame navigation is allowed, and a document's scope is
/// the controller's scope at its commit. A navigation that never commits puts back the displayed document's scope.
///
/// A limit is only set for a reload of one history item (`arm`), its same-site server redirects and the same-site
/// navigations the limited document schedules itself (a `location` change or a meta refresh). Any other navigation,
/// back/forward included, gets all user scripts. Each history item keeps the scope its document has, so a
/// back/forward cache restore of a limited page reports and keeps its limit.
@MainActor
final class TabUserScriptScope {

    typealias Scope = UserContentController.UserScriptFrameScope

    /// A limit on user scripts in subframes. No limit (`nil`) means all user scripts in all frames.
    /// A class, so a back/forward list item can keep its document's limit in an `NSMapTable`.
    final class Limit {
        /// Never `.allFrames`.
        let scope: Scope
        /// Whether our protections were on for the page's site when its user scripts were limited.
        let pageWasProtected: Bool?

        /// `nil` for `.allFrames`, which is no limit.
        init?(_ scope: Scope, pageWasProtected: Bool?) {
            guard scope != .allFrames else { return nil }
            self.scope = scope
            self.pageWasProtected = pageWasProtected
        }
    }

    /// Limit of the displayed document.
    private var committedLimit: Limit? {
        didSet { reportLimitsSubframes() }
    }
    /// Limit the user content controller has: documents and frames created from now on get it.
    private var appliedLimit: Limit? {
        didSet { reportLimitsSubframes() }
    }

    /// Scope of the displayed document.
    var committed: Scope { committedLimit?.scope ?? .allFrames }
    /// Scope the user content controller has.
    var applied: Scope { appliedLimit?.scope ?? .allFrames }
    /// Whether our protections were on for the displayed document's site when its user scripts were limited.
    var committedPageWasProtected: Bool? { committedLimit?.pageWasProtected }

    /// The user chose user scripts in the main frame only for the displayed document on the error page.
    /// A later termination reload of it keeps that.
    var isMainFrameOnly: Bool { committed == .mainFrameOnly }
    /// The error page can offer user scripts in the main frame only: the displayed document doesn't run that way yet.
    var canOfferMainFrameOnly: Bool { !isMainFrameOnly }

    /// True while the displayed document, or the one being loaded, runs without some user scripts in subframes.
    var limitsSubframes: Bool { committed != .allFrames || applied != .allFrames }
    /// Called when `limitsSubframes` changes.
    private let onLimitsSubframesChange: () -> Void
    /// The `limitsSubframes` value last passed on through `onLimitsSubframesChange`. A new value is reported only
    /// when it differs. Starts `false`, matching both scopes' initial `.allFrames`.
    private var reportedLimitsSubframes = false

    private struct Arm {
        let limit: Limit?
        weak var item: NSObject?
        let hasItem: Bool
        let url: URL?
        let showsToast: Bool
        var isClientRedirect = false
        /// The app declined the scheduled navigation and loads the same request itself.
        var isReissued = false
    }

    private final class NavigationRecord {
        let generation: Int
        let armed: Arm?
        init(generation: Int, armed: Arm?) {
            self.generation = generation
            self.armed = armed
        }
    }

    private var arm: Arm?
    private var latestDecision = 0
    private var allowGeneration = 0
    private let navigations = NSMapTable<AnyObject, NavigationRecord>.weakToStrongObjects()
    /// Limits of the documents of back/forward list items, for a restore from the back/forward cache. No entry: all
    /// user scripts.
    private let itemLimits = NSMapTable<NSObject, Limit>.weakToStrongObjects()
    private var allowedNavigation: (isBackForward: Bool, armed: Arm?)?
    private var lastAllowedURL: URL?
    private var receivedMainFrameResponse = false
    private var showsToastOnFinish = false

    private let isSameSite: (URL, URL) -> Bool
    private let apply: (Scope) -> Void

    init(isSameSite: @escaping (URL, URL) -> Bool = { $0.host == $1.host },
         onLimitsSubframesChange: @escaping () -> Void = {},
         apply: @escaping (Scope) -> Void) {
        self.isSameSite = isSameSite
        self.onLimitsSubframesChange = onLimitsSubframesChange
        self.apply = apply
    }

    // MARK: - Intent

    /// The next navigation to `item` at `url`, a reload or a load of the same page, gets `scope`.
    /// `pageWasProtected` is whether our protections are on for the page's site.
    func arm(_ scope: Scope, item: NSObject?, url: URL?, showsToast: Bool = false, pageWasProtected: Bool? = nil) {
        arm = Arm(limit: Limit(scope, pageWasProtected: pageWasProtected), item: item, hasItem: item != nil, url: url,
                  showsToast: showsToast)
    }

    /// The next reload of `item` at `url` keeps the displayed document's limit, unless our protections for its site
    /// changed since the limit was set: `pageIsProtected` is whether they are on now.
    func armReloadKeepingLimit(item: NSObject?, url: URL?, pageIsProtected: Bool) {
        guard let limit = committedLimit, limit.pageWasProtected == pageIsProtected else { return }
        arm = Arm(limit: limit, item: item, hasItem: item != nil, url: url, showsToast: false)
    }

    /// Call when the displayed document schedules a main-frame navigation to `url`: a `location` change,
    /// `location.reload()` or a meta refresh, including one a page script runs on a tap. A same-site one keeps the
    /// document's limit, as a same-site server redirect does. Loads the app starts (address bar, Refresh, error page
    /// Reload), links, forms and back/forward don't come here, so they get all user scripts.
    func clientRedirectScheduled(to url: URL, from documentURL: URL?) {
        guard let limit = committedLimit, arm == nil || arm?.isClientRedirect == true,
              let documentURL, isSameSite(url, documentURL) else { return }
        arm = Arm(limit: limit, item: nil, hasItem: false, url: url, showsToast: false, isClientRedirect: true)
    }

    /// Call when the app declines a main-frame navigation to load the same request itself, with headers added.
    /// WebKit reports a declined scheduled navigation as cancelled before the app's load asks, and that load keeps
    /// the scheduled navigation's limit.
    func navigationReissued() {
        if arm?.isClientRedirect == true { arm?.isReissued = true }
    }

    /// Call when WebKit drops a navigation the displayed document scheduled.
    func clientRedirectCancelled() {
        if arm?.isClientRedirect == true, arm?.isReissued == false { arm = nil }
    }

    // MARK: - Navigation events

    /// Call when a main-frame navigation action reaches the policy decision. Returns the decision's token.
    func beginDecision() -> Int {
        latestDecision += 1
        return latestDecision
    }

    /// Call right before allowing a main-frame navigation. `targetItem` is the back/forward list's current item read
    /// when the decision began: WebKit moves it to the target of a back/forward navigation before asking.
    func navigationAllowed(decision: Int,
                           type: WKNavigationType,
                           isSameDocument: Bool,
                           targetItem: NSObject?,
                           url: URL?) {
        // WebKit ignores an answer to a decision that a later one replaced.
        guard decision == latestDecision else { return }
        // Back/forward between entries of one document doesn't ask, so a back/forward here loads a document.
        if isSameDocument, type != .backForward { return }

        let armed = arm.flatMap { Self.matches($0, type: type, targetItem: targetItem, url: url) ? $0 : nil }
        arm = nil
        allowGeneration += 1
        allowedNavigation = (isBackForward: type == .backForward, armed: armed)
        lastAllowedURL = url
        receivedMainFrameResponse = false
        setApplied(armed?.limit)
    }

    func navigationStarted(_ navigation: AnyObject) {
        navigations.setObject(NavigationRecord(generation: allowGeneration, armed: allowedNavigation?.armed), forKey: navigation)
    }

    /// A server redirect asks for a policy again for the same navigation, which gets all user scripts as any other.
    /// WebKit on iOS tells it was a redirect only after that decision, before the response: a same-site redirect of
    /// the armed navigation gets its limit back before the new document is created.
    func navigationRedirected(_ navigation: AnyObject) {
        if let armed = navigations.object(forKey: navigation)?.armed, let allowed = allowedNavigation, allowed.armed == nil,
           let armedURL = armed.url, let url = lastAllowedURL, isSameSite(url, armedURL) {
            allowedNavigation = (isBackForward: allowed.isBackForward, armed: armed)
            setApplied(armed.limit)
        }
        navigationStarted(navigation)
    }

    /// `replacesDocument` is false for a response without content (204, 205): WebKit keeps the displayed document and
    /// tells nothing more about the navigation.
    func mainFrameResponseReceived(replacesDocument: Bool = true) {
        receivedMainFrameResponse = true
        if !replacesDocument { putBackCommittedScope() }
    }

    /// Call on a main-frame commit with the back/forward list's current item.
    func navigationCommitted(item: NSObject?) {
        let allowed = allowedNavigation
        allowedNavigation = nil
        let restoredFromCache = allowed?.isBackForward == true && allowed?.armed == nil && !receivedMainFrameResponse
        if restoredFromCache {
            // A page from the back/forward cache keeps the user scripts it was loaded with.
            committedLimit = item.flatMap { itemLimits.object(forKey: $0) }
            setApplied(committedLimit)
        } else {
            committedLimit = appliedLimit
        }
        storeCommittedLimit(in: item)
        showsToastOnFinish = allowed?.armed?.showsToast == true && committed != .allFrames
    }

    /// Call when the main frame moves to another history entry of the same document.
    func sameDocumentNavigated(item: NSObject?) {
        storeCommittedLimit(in: item)
    }

    /// Call when a navigation fails or is cancelled, provisional or not.
    func navigationFailed(_ navigation: AnyObject?) {
        // A navigation that failed before it started is the one allowed last.
        let generation = navigation.flatMap { navigations.object(forKey: $0)?.generation } ?? allowGeneration
        // A late failure of a navigation that a later one replaced.
        guard generation == allowGeneration else { return }
        putBackCommittedScope()
    }

    /// WebKit drops the tab's navigations without failing them when the web content process terminates.
    func webContentProcessTerminated() {
        allowGeneration += 1
        // The terminated document's scheduled navigation never runs, and WebKit doesn't report it cancelled.
        if arm?.isClientRedirect == true { arm = nil }
        putBackCommittedScope()
    }

    /// The tab got a new web view, with a new user content controller and history.
    func webViewReplaced() {
        arm = nil
        allowGeneration += 1
        allowedNavigation = nil
        receivedMainFrameResponse = false
        showsToastOnFinish = false
        committedLimit = nil
        appliedLimit = nil
        itemLimits.removeAllObjects()
    }

    /// True once, after a commit of the navigation armed to show the reduced protections toast.
    func consumeToast() -> Bool {
        defer { showsToastOnFinish = false }
        return showsToastOnFinish
    }

    // MARK: - Private

    private func putBackCommittedScope() {
        allowedNavigation = nil
        setApplied(committedLimit)
    }

    /// Calls `onLimitsSubframesChange` when a change of `committed` or `applied` flips `limitsSubframes`, and only then.
    /// `limitsSubframes` depends on both, and a commit can change `committed` without changing `applied`, so `apply`
    /// alone would miss that change. The tab re-sets its web view's UI delegate on each call, so repeated calls with
    /// the same value are skipped.
    private func reportLimitsSubframes() {
        guard limitsSubframes != reportedLimitsSubframes else { return }
        reportedLimitsSubframes = limitsSubframes
        onLimitsSubframesChange()
    }

    private func setApplied(_ limit: Limit?) {
        let scopeChanged = limit?.scope != appliedLimit?.scope
        appliedLimit = limit
        if scopeChanged { apply(applied) }
    }

    private static func matches(_ arm: Arm, type: WKNavigationType, targetItem: NSObject?, url: URL?) -> Bool {
        guard [.reload, .backForward, .other].contains(type) else { return false }
        // A document schedules loads and reloads; back/forward to the same address is another navigation.
        if arm.isClientRedirect, type == .backForward { return false }
        if arm.hasItem, arm.item == nil || arm.item !== targetItem { return false }
        guard let armedURL = arm.url else { return true }
        guard let url else { return false }
        return TabViewController.isSamePage(url, as: armedURL)
    }

    private func storeCommittedLimit(in item: NSObject?) {
        guard let item else { return }
        if let committedLimit {
            itemLimits.setObject(committedLimit, forKey: item)
        } else {
            itemLimits.removeObject(forKey: item)
        }
    }

}
