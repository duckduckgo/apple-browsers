//
//  MainViewController+NewTabPageSession.swift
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
import Core
import Foundation
import Suggestions
import UIKit
import VPN

private extension ConnectionStatus {

    /// Treats the handshake as already on, so a toggle sampled mid-connect is not read as unchanged.
    var isConnectedForSessionInstrumentation: Bool {
        switch self {
        case .connected, .connecting:
            return true
        case .notConfigured, .disconnected, .disconnecting, .reasserting, .snoozing:
            return false
        }
    }
}

/// Call sites for the New Tab Page session wide event, which measures how often a visit to the
/// New Tab Page ends in the user reaching what they came for.
extension MainViewController {

    /// Notes the VPN state as the user leaves the New Tab Page for the VPN screen, so a change
    /// made while they are there can be attributed to them on their return.
    func noteNewTabPageSessionVPNStateBeforeLeaving() {
        guard isNewTabPageVisible else { return }
        vpnConnectedWhenLeavingNewTabPage = AppDependencyProvider.shared.connectionObserver.recentValue.isConnectedForSessionInstrumentation
    }

    /// Records a VPN toggle the user made after leaving for the VPN screen.
    ///
    /// The state is sampled rather than observed, because the connection publisher also fires for
    /// reconnects the user had nothing to do with. Sampling only around a deliberate visit to the
    /// screen keeps those out, at the cost of attributing a self-healing reconnect during that
    /// visit to the user.
    func recordNewTabPageSessionVPNChangeIfNeeded() {
        guard let wasConnected = vpnConnectedWhenLeavingNewTabPage else { return }
        vpnConnectedWhenLeavingNewTabPage = nil

        let isConnected = AppDependencyProvider.shared.connectionObserver.recentValue.isConnectedForSessionInstrumentation
        guard isConnected != wasConnected, isNewTabPageVisible else { return }

        newTabPageSessionInstrumentation.record(isConnected ? .vpnOn : .vpnOff)
    }

    /// Opens a visit when the app returns to a New Tab Page that is already on screen.
    ///
    /// Backgrounding ends the visit, and foregrounding does not re-attach the page, so the arrival
    /// has nothing else to announce it. Without this, everything the user does after coming back
    /// goes unrecorded until some other surface replaces the page.
    func registerForNewTabPageSessionForegroundNotification() {
        NotificationCenter.default.addObserver(self,
                                               selector: #selector(onForegroundWithNewTabPageOnScreen),
                                               name: UIApplication.willEnterForegroundNotification,
                                               object: nil)
    }

    /// Opens a visit for the New Tab Page the user lands on once startup onboarding is dismissed.
    ///
    /// The visit is held while onboarding is pending, so its time is not read as inactivity. Scheduled afresh rather
    /// than released, because leaving the app during onboarding drops the held visit.
    func startNewTabPageSessionAfterStartupOnboarding() {
        guard let page = newTabPageViewController else { return }
        scheduleNewTabPageForegroundVisit(for: page)
    }

    @objc
    private func onForegroundWithNewTabPageOnScreen() {
        // A screen the app left presented, such as Bookmarks or Settings, is what the user comes
        // back to, so the page underneath it is not an arrival. Nor is its dismissal: only the page
        // being put on screen opens a visit.
        guard let page = newTabPageViewController, presentedViewController == nil else { return }

        // Not a burn arrival: a burn reports itself through the attach it causes. Input focus, not the
        // observed keyboard, which a hardware keyboard hides and which can lag the background cycle.
        scheduleNewTabPageForegroundVisit(for: page)
    }

    /// Records a New Tab Page action, but only while the New Tab Page is the surface on screen.
    ///
    /// A visit stays open until something ends it, and not every way out of the New Tab Page has a
    /// terminal. Without this guard such a visit would keep collecting interactions belonging to
    /// whatever replaced it.
    func recordNewTabPageSessionAction(_ action: NewTabPageSessionWideEventData.Action) {
        guard isNewTabPageVisible else { return }

        // Acting with a screen still presented, such as picking a login in Passwords, happens
        // during the detour rather than after it, so it must not end the excluded time.
        if presentedViewController == nil {
            newTabPageSessionInstrumentation.noteUserReturnedFromAnotherScreen()
        }

        recordNewTabPageSessionVPNChangeIfNeeded()
        newTabPageSessionInstrumentation.record(action)
    }

    /// Records text entry from either the omnibar or the unified input.
    ///
    /// Empty text is ignored: the same change signals also carry a cleared field and the
    /// text hand-over between the search and Duck.ai inputs, neither of which is the user
    /// putting a query in.
    func recordNewTabPageSessionTextEntry(_ text: String) {
        guard !text.isEmpty else { return }
        recordNewTabPageSessionAction(.typeInInput)
    }

    /// Ends the visit on a navigation the user asked for, splitting Duck.ai from search results
    /// from a site.
    ///
    /// Called with the resolved URL rather than the typed text, because whether a query becomes a
    /// search or a direct address is only decided while building it. Unlike the action hooks this
    /// has no visibility guard: it must still land when the New Tab Page has already gone.
    func endNewTabPageSessionWithLoad(of url: URL) {
        // Duck.ai is tested first: a chat URL carries a query on the search host, so it satisfies
        // `isDuckDuckGoSearch` too.
        let terminalAction: NewTabPageSessionWideEventData.TerminalAction
        if url.isDuckAIURL {
            terminalAction = .loadDuckai
        } else if url.isDuckDuckGoSearch {
            terminalAction = .loadSerp
        } else {
            terminalAction = .loadWebsite
        }
        newTabPageSessionInstrumentation.visitEnded(terminalAction: terminalAction)
    }

    /// Records the user moving the Search / Duck.ai toggle, in whichever direction.
    func recordNewTabPageSessionToggleSwitch(to mode: TextEntryMode) {
        switch mode {
        case .search: recordNewTabPageSessionAction(.switchToggleToSearch)
        case .aiChat: recordNewTabPageSessionAction(.switchToggleToAiChat)
        }
    }

    /// Records the user pressing a control of a New Tab Page message.
    func recordNewTabPageSessionMessageInteraction(_ interaction: NewTabPageMessageInteraction) {
        switch interaction {
        case .callToAction: recordNewTabPageSessionAction(.clickMessageCta)
        case .dismiss: recordNewTabPageSessionAction(.clickMessageDismiss)
        }
    }

    /// Records opening a screen from the browsing menu.
    ///
    /// The visit stays open: the menu takes the user somewhere else in the app, and they usually
    /// come back. Ending it here would lose everything they do next, including the selection the
    /// entry leads to.
    func recordNewTabPageSessionMenuEntry(_ action: NewTabPageSessionWideEventData.Action) {
        recordNewTabPageSessionAction(action)
        recordNewTabPageSessionDeparture()
    }

    /// Ends the visit on a top level menu entry that has no terminal of its own, such as New Tab
    /// or Settings.
    ///
    /// Those destinations replace the New Tab Page rather than sitting over it, so nothing would
    /// end the visit afterwards. Reported before the destination is opened, since opening it can
    /// attach a New Tab Page of its own and supersede the visit being reported.
    func endNewTabPageSessionWithMenuItem() {
        newTabPageSessionInstrumentation.visitEnded(terminalAction: .menuItemSelected)
    }

    /// Drops the visit when the tab hosting it is closed.
    ///
    /// The page the visit was measuring no longer exists, and closing a tab is neither reaching
    /// something nor failing to: New Tab Pages are cheap and users keep several around. Without
    /// this the visit outlives its page, because closing a tab selects an existing one rather than
    /// attaching another New Tab Page to supersede it, and it later reports a bogus timeout or
    /// backgrounding. Only the visible page carries a visit, so other closed tabs are irrelevant.
    func discardNewTabPageSessionIfHostingTabClosed(_ closingTabs: [Tab]) {
        guard isNewTabPageVisible, let hostingTabUid = currentTab?.tabModel.uid else { return }
        guard closingTabs.contains(where: { $0.uid == hostingTabUid }) else { return }

        newTabPageSessionInstrumentation.visitDiscarded()
    }

    /// Marks that the user is now reading a screen the app opened over the New Tab Page, so the
    /// time they spend there is not mistaken for abandoning the visit.
    func recordNewTabPageSessionDeparture() {
        guard isNewTabPageVisible else { return }
        newTabPageSessionInstrumentation.noteUserLeftForAnotherScreen()
    }

    /// Marks that a screen opened over the New Tab Page was dismissed, so inactivity is measured
    /// from now rather than only from the user's next action.
    func recordNewTabPageSessionReturn() {
        guard isNewTabPageVisible else { return }
        newTabPageSessionInstrumentation.noteUserReturnedFromAnotherScreen()
    }

    /// Ends the visit on the customizable toolbar button doing something other than burning.
    ///
    /// Where it leads is deliberately not distinguished: the button is one slot the user has
    /// assigned, so what matters for the success rate is that they reached for it. Buttons needing
    /// a loaded page never act on the New Tab Page, so they cannot end a visit either.
    func endNewTabPageSessionWithCustomButton() {
        newTabPageSessionInstrumentation.visitEnded(terminalAction: .customButton)
    }

    /// Ends the visit on a burn, whichever surface it was started from.
    ///
    /// Called as the burn begins rather than once it finishes, because clearing lands the user back
    /// on a fresh New Tab Page: a terminal reported after that re-attach would arrive when the visit
    /// it belongs to has already been superseded and discarded.
    func endNewTabPageSessionWithDataClearing() {
        newTabPageSessionInstrumentation.visitEnded(terminalAction: .deleteData)
    }

    /// Records picking an autocomplete row, then ends the visit on where that row leads.
    ///
    /// The action is recorded first so it survives into the completed visit. Suggestions that do
    /// not navigate leave the visit open: a bookmarklet runs against the current page, and Duck.ai
    /// reports its own terminal once the chat opens.
    func endNewTabPageSessionWithSuggestion(_ suggestion: Suggestion) {
        recordNewTabPageSessionAction(.chooseSuggestion)

        let terminalAction: NewTabPageSessionWideEventData.TerminalAction?
        switch suggestion {
        case .phrase:
            terminalAction = .loadSearchSuggestion
        case .website(let url):
            terminalAction = url.isBookmarklet() ? nil : .loadWebsite
        case .bookmark(_, let url, _, _):
            terminalAction = url.isBookmarklet() ? nil : .loadWebsite
        case .historyEntry(_, let url, _):
            // History covers both past searches and past sites, so the URL decides which.
            terminalAction = url.isDuckDuckGoSearch ? .loadSerp : .loadWebsite
        case .openTab:
            terminalAction = .selectOtherTab
        case .askAIChat, .unknown, .internalPage:
            terminalAction = nil
        }

        guard let terminalAction else { return }
        newTabPageSessionInstrumentation.visitEnded(terminalAction: terminalAction)
    }
}


@MainActor
final class NewTabPagePresentationCoordinator {
    private let notificationCenter: NotificationCenter
    private let isVisible: () -> Bool
    private let isVisitOnHold: () -> Bool
    private var observers: [NSObjectProtocol] = []
    private weak var page: AnyObject?
    private var pendingVisit: (() -> Void)?
    private var pendingShown: (() -> Void)?
    private var pendingFocus: (() -> Void)?
    private(set) var hasPresentedPage = false

    /// Overlays drawn over the whole window, such as the burn animation, that hide the page.
    /// The window stays visible and key underneath, so `isVisible` alone cannot tell.
    private var covers: Set<UUID> = []
    private var isCovered: Bool { !covers.isEmpty }

    /// `isVisitOnHold` keeps only the visit queued, such as while startup onboarding is about to cover the page;
    /// the shown report and the keyboard request still run.
    init(notificationCenter: NotificationCenter = .default,
         isVisible: @escaping () -> Bool,
         isVisitOnHold: @escaping () -> Bool = { false }) {
        self.notificationCenter = notificationCenter
        self.isVisible = isVisible
        self.isVisitOnHold = isVisitOnHold
        // Settings can clear data and attach a page behind itself, so its dismissal must start that page's visit.
        for notification in [UIWindow.didBecomeKeyNotification, UIWindow.didBecomeHiddenNotification, UIApplication.didBecomeActiveNotification,
                             .settingsDidDisappear] {
            observers.append(notificationCenter.addObserver(forName: notification, object: nil, queue: .main) { [weak self] _ in
                // Authentication replaces its blank snapshot within the same main-loop turn, and a dismissed sheet
                // is still the presented view controller while it reports disappearing.
                DispatchQueue.main.async {
                    self?.recordIfVisible()
                }
            })
        }
        // Dismissing any other sheet over the page, such as Bookmarks, posts none of the above. Until the app resigns,
        // its window is still active and uncovered, so this is the last reliable check that the page was seen.
        observers.append(notificationCenter.addObserver(forName: UIApplication.willResignActiveNotification, object: nil, queue: nil) { [weak self] _ in
            // Delivered synchronously so the check runs while the app is still active; skip rather than trap off-main.
            guard Thread.isMainThread else {
                assertionFailure("Expected lifecycle notification on the main thread")
                return
            }
            MainActor.assumeIsolated {
                self?.notePresentedIfVisible()
            }
        })
    }

    deinit {
        observers.forEach(notificationCenter.removeObserver)
    }

    func schedule(for page: AnyObject, visit: (() -> Void)? = nil, shown: (() -> Void)? = nil, focus: (() -> Void)? = nil) {
        if self.page !== page {
            cancel()
            self.page = page
        }
        if let visit { pendingVisit = visit }
        if let shown { pendingShown = shown }
        if let focus { pendingFocus = focus }
        recordIfVisible()
    }

    /// Holds the visit, the shown report and the keyboard request until `endCovering(_:)`, so that a
    /// visit starts when the user can see the page rather than while an overlay still hides it.
    /// Pass the returned cover to `endCovering(_:)` once the overlay is gone; backgrounding releases every cover.
    func beginCovering() -> UUID {
        let cover = UUID()
        covers.insert(cover)
        return cover
    }

    /// Runs whatever was held while the page was covered, once the last overlay is gone and the page is visible.
    func endCovering(_ cover: UUID) {
        guard covers.remove(cover) != nil else { return }
        recordIfVisible()
    }

    func recordIfVisible() {
        guard page != nil else {
            cancel()
            return
        }
        guard !isCovered, isVisible() else { return }
        let visit = isVisitOnHold() ? nil : pendingVisit
        let shown = pendingShown
        let focus = pendingFocus
        if visit != nil { pendingVisit = nil }
        pendingShown = nil
        pendingFocus = nil
        hasPresentedPage = true
        visit?()
        shown?()
        focus?()
    }

    /// Marks the page as seen without running pending callbacks: a visit or keyboard request must not start as the app leaves.
    /// A pending `shown` stays queued, as it does across `backgrounded()`, and reports on the next visible presentation.
    func notePresentedIfVisible() {
        guard page != nil, !isCovered, isVisible() else { return }
        hasPresentedPage = true
    }

    func backgrounded() {
        pendingVisit = nil
        pendingFocus = nil
        hasPresentedPage = false
        // An overlay that never reports its end must not hide every later page, so leaving the app releases it.
        // A late `endCovering(_:)` for it is then ignored and cannot release a newer overlay.
        covers.removeAll()
        // An unseen card remains installed across a cancelled unlock; report it when it is finally shown.
    }

    func cancel() {
        page = nil
        pendingVisit = nil
        pendingShown = nil
        pendingFocus = nil
        hasPresentedPage = false
    }
}
