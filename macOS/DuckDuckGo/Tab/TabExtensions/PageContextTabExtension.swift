//
//  PageContextTabExtension.swift
//
//  Copyright © 2024 DuckDuckGo. All rights reserved.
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
import Foundation
import DDGNavigation
import os.log
import PrivacyConfig
import WebKit

protocol PageContextUserScriptProvider {
    var pageContextUserScript: PageContextUserScript? { get }
}
extension UserScripts: PageContextUserScriptProvider {}

/// This tab extension is responsible for managing page context
/// collected by `PageContextUserScript` and passing it to the
/// sidebar.
///
/// It only works for non-sidebar tabs. When in sidebar, it's not fully initialized
/// and is a no-op.
///
final class PageContextTabExtension {

    private var cancellables = Set<AnyCancellable>()
    private var userScriptCancellables = Set<AnyCancellable>()
    private var sidebarCancellables = Set<AnyCancellable>()
    private let tabID: TabIdentifier
    private let browserTools: AIChatBrowserToolsService
    /// Bumped on each main-frame commit, so a language read from an earlier document can't offer.
    private var translateOfferDocument = 0
    private var content: Tab.TabContent = .none
    private let featureFlagger: FeatureFlagger
    private let privacyConfigurationManager: PrivacyConfigurationManaging
    private let extractionPixelHandler: PageContextExtractionPixelFiring
    private var mainFrameMIMECache = MainFrameMIMECache()
    private var pendingSettledNavigationURL: URL?

    private var extractionResolver = PageContextExtractionResolver()

    /// Set once an automatic (page-load) extraction outcome is reported for the current navigation,
    /// so its overlapping navigation/signals-only collects don't each fire a pixel. Reset on new URL.
    private var didReportExtractionForCurrentNavigation = false

    private var didReportSidebarOpenOutcomeForCurrentNavigation = false

    /// Safety-net window for a fire-and-forget `collect()` whose result never arrives (hung JS,
    /// torn-down page). After it, `scheduleCollectionTimeout` fires `.timeout` and drops the pending
    /// entry so the queue can't leak.
    ///
    /// Kept deliberately generous: a slow collect that resolves *after* this window is still
    /// delivered to Duck.ai via `handle`, but its pending entry is already gone, so `resolve` finds
    /// no match and it's mis-recorded as a `.timeout` with no offsetting success pixel. A high value
    /// makes that late-success mislabeling rare while still bounding the queue (navigation also
    /// clears it via `extractionResolver.reset()`). Independent of `collectAndWait`'s 5s default —
    /// that's a separate, synchronous tab-picker path.
    private static let collectionTimeout: TimeInterval = 30

    private let aiChatSessionStore: AIChatSessionStoring
    private let aiChatMenuConfiguration: AIChatMenuVisibilityConfigurable
    private let isLoadedInSidebar: Bool
    private let faviconManagement: FaviconManagement
    /// Any write, nil included, replaces the "linked page unavailable" state below.
    private(set) var cachedPageContext: AIChatPageContextData? {
        didSet { isLinkedPageUnavailable = false }
    }
    private(set) var isLinkedPageUnavailable = false

    /// Text selections ("Attach to Duck.ai") buffered until the sidebar chat VC exists. Lives on
    /// its own channel, independent of the single page-context slot above — it never touches
    /// `cachedPageContext` or triggers page collection. Once flushed, the duck.ai web app owns the list.
    private var pendingSelectionContexts: [AIChatSelectionContextData] = []

    /// Tracks whether a prompt has been submitted in the current chat session.
    /// When true, navigating with auto-collect OFF will send a nil signal so the
    /// frontend can show "Add page content" for the new page.
    private var hasContextBeenConsumedByChat: Bool = false

    /// This flag is set when context collection was requested by the user from the sidebar.
    ///
    /// It allows to override the AI Features setting for automatic context collection.
    /// The flag is automatically cleared after receiving a `collectionResult` message.
    private var shouldForceContextCollection: Bool = false

    /// The bridge handler answers Duck.ai's own read after its timeout, so only a native read needs the watchdog's report.
    private var isPendingUserReadFromBridge = false

    /// The sidebar keeps a pushed read failure until a context replaces it, and a failed automatic read pushes nothing.
    private var isCollectionFailureInSidebar = false

    /// Set when we trigger a collection purely to harvest Content-Scope-Scripts page-type signals
    /// while auto-attach is OFF. The collectionResult is then delivered as a signals-only payload
    /// (content stripped, attached:false). Cleared when that result arrives.
    private var pendingSignalsOnlyCollection: Bool = false

    /// Holds back auto-collection after the user removes page context from the chat, or attaches a
    /// text selection (the selection is the context they asked about).
    private var autoAttachSuppression = AutoPageContextSuppression()

    /// Held until the tab commits another document; same-document URL changes keep it.
    private(set) var isLinkedPageInSlot = false
    private var linkedPageTask: Task<LinkedPageContextLoadResult?, Never>?
    private var contentBeforeLinkedPageHold: Tab.TabContent?
    private let linkedPageLoader: LinkedPageContextLoading

    private weak var webView: WKWebView?
    private weak var pageContextUserScript: PageContextUserScript? {
        didSet {
            subscribeToCollectionResult()
        }
    }
    private weak var session: AIChatSession? {
        didSet {
            subscribeToCollectionRequest()
        }
    }

    init(
        scriptsPublisher: some Publisher<some PageContextUserScriptProvider, Never>,
        webViewPublisher: some Publisher<WKWebView, Never>,
        contentPublisher: some Publisher<Tab.TabContent, Never>,
        tabID: TabIdentifier,
        featureFlagger: FeatureFlagger,
        privacyConfigurationManager: PrivacyConfigurationManaging,
        extractionPixelHandler: PageContextExtractionPixelFiring,
        aiChatSessionStore: AIChatSessionStoring,
        aiChatMenuConfiguration: AIChatMenuVisibilityConfigurable,
        isLoadedInSidebar: Bool,
        faviconManagement: FaviconManagement,
        linkedPageLoader: LinkedPageContextLoading,
        browserTools: AIChatBrowserToolsService = Application.appDelegate.aiChatBrowserToolsService
    ) {
        self.tabID = tabID
        self.browserTools = browserTools
        self.featureFlagger = featureFlagger
        self.privacyConfigurationManager = privacyConfigurationManager
        self.extractionPixelHandler = extractionPixelHandler
        self.aiChatSessionStore = aiChatSessionStore
        self.aiChatMenuConfiguration = aiChatMenuConfiguration
        self.isLoadedInSidebar = isLoadedInSidebar
        self.faviconManagement = faviconManagement
        self.linkedPageLoader = linkedPageLoader

        guard !isLoadedInSidebar else {
            return
        }
        webViewPublisher.sink { [weak self] webView in
            self?.webView = webView
            self?.pageContextUserScript?.webView = webView
        }.store(in: &cancellables)

        scriptsPublisher.sink { [weak self] scripts in
            Task { @MainActor in
                self?.pageContextUserScript = scripts.pageContextUserScript
                self?.pageContextUserScript?.webView = self?.webView
            }
        }.store(in: &cancellables)

        contentPublisher.removeDuplicates()
            .debounce(for: .milliseconds(100), scheduler: DispatchQueue.main)
            .sink { [weak self] tabContent in
                guard let self else { return }

                let previousContent = self.content
                self.content = tabContent
                guard self.isLinkedPageInSlot else {
                    self.contentDidChange(from: previousContent, to: tabContent)
                    return
                }
                let heldContent = self.contentBeforeLinkedPageHold ?? previousContent
                // A pushState while the link loads mustn't cancel it; once it's attached, the tab moving on releases it.
                guard self.linkedPageTask == nil else {
                    self.contentBeforeLinkedPageHold = heldContent
                    return
                }
                self.cancelLinkedPage()
                self.contentDidChange(from: heldContent, to: tabContent)
            }
            .store(in: &cancellables)

        aiChatSessionStore.sessionsPublisher
            .receive(on: DispatchQueue.main)
            .map { $0[tabID] != nil }
            .removeDuplicates()
            .filter { $0 }
            .sink { [weak self, weak aiChatSessionStore] _ in
                guard let self else {
                    return
                }
                session = aiChatSessionStore?.sessions[tabID]
                Task { @MainActor [weak self] in self?.withdrawTranslateOfferIfIneligible() }

                // Flush any selections attached while the sidebar was opening. Deferred so the
                // chat VC exists after `showSidebar` finishes. Independent of page context below.
                Task { @MainActor [weak self] in self?.flushPendingSelectionContexts() }

                self.deliverContextToCurrentSidebar()
            }
            .store(in: &cancellables)

        aiChatMenuConfiguration.valuesChangedPublisher
            .map { aiChatMenuConfiguration.shouldAutomaticallySendPageContext }
            .removeDuplicates()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] isEnabled in
                guard let self, !self.isLinkedPageInSlot else {
                    return
                }
                if isEnabled {
                    /// Proactively collect page context when page context setting was enabled
                    if let cachedPageContext, Self.shouldReuseCachedContext(cachedPageContext) {
                        Task { await self.handle(cachedPageContext) }
                    } else {
                        collectPageContextIfNeeded(trigger: .auto)
                    }
                }
            }
            .store(in: &cancellables)

        aiChatMenuConfiguration.valuesChangedPublisher
            .merge(with: featureFlagger.updatesPublisher)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] in Task { @MainActor [weak self] in self?.withdrawTranslateOfferIfIneligible() } }
            .store(in: &cancellables)
    }

    deinit {
        linkedPageTask?.cancel()
    }

    private func contentDidChange(from previousContent: Tab.TabContent, to tabContent: Tab.TabContent) {
        // Reset per-page suppression when navigating to a new URL so auto-collect resumes
        // on the next page. A user's remove under `aiChatPageContextAutoAttach` outlasts this.
        // Also drop the previous page's cached context so a stale snapshot
        // can't be re-pushed to the sidebar before the new page is collected.
        if case .url(let newURL, _, _) = tabContent {
            if isCollectionFailureInSidebar, previousContent.urlForWebView != newURL {
                isCollectionFailureInSidebar = false
                aiChatSessionStore.sessions[tabID]?.chatViewController?.setPageContext(nil)
            }
            autoAttachSuppression.navigatedToNewURL()
            // A forced collect belongs to the page it was asked on. One that never returned
            // would otherwise override the user's remove on every page after it.
            shouldForceContextCollection = false
            cachedPageContext = nil
            // Selections are tied to the page they were made on — drop any not-yet-flushed ones.
            pendingSelectionContexts = []
            // Drop the previous page's outstanding collects so a slow or never-resolving
            // collect can't pair (FIFO) with this page's result and mis-attribute its
            // extraction measurement (trigger/latency/outcome).
            extractionResolver.reset()
            didReportExtractionForCurrentNavigation = false
            didReportSidebarOpenOutcomeForCurrentNavigation = false
        }
        updateSidebarPageContextOnNavigation(from: previousContent, to: tabContent)
        sendNonAttachableContextIfNeeded()
        // A settled navigation that beat this debounced update deferred its re-collect; now
        // that `content` matches, run it (a fast / back-forward restore the delegate missed).
        runPendingSettledNavigationReCollectIfNeeded()
        // Signals-only collection is driven from `navigationDidFinish` (post-load, parsed
        // markup). Collecting here at didCommit too would race the post-load re-collect for
        // the single-shot `pendingSignalsOnlyCollection` flag and let stale signals win.
    }

    private func subscribeToCollectionResult() {
        userScriptCancellables.removeAll()
        guard let pageContextUserScript else {
            return
        }

        pageContextUserScript.collectionResultPublisher
            .receive(on: DispatchQueue.main)
            .sink { [weak self] result in
                // While a linked page holds the slot, this tab's own page can't take it back: the script
                // also reports on its own as the page changes.
                guard let self, !self.isLinkedPageInSlot else {
                    return
                }
                let pageContext = result.pageContext
                /// Process full collection when auto-collect is enabled (or the user explicitly
                /// requested context). When auto-collect is OFF but we requested a signals-only
                /// collection, deliver just the page-type signals (content stripped). Otherwise
                /// ignore unsolicited results so they can't overwrite attached context with nil.
                if self.isContextCollectionEnabled {
                    self.pendingSignalsOnlyCollection = false
                    let wasForced = self.shouldForceContextCollection
                    let resolution = self.fireExtractionOutcome(for: result)
                    guard !Self.isFailedAutomaticCollect(pageContext, wasForced: wasForced, trigger: resolution?.trigger) else {
                        return
                    }
                    self.shouldForceContextCollection = false
                    if Self.shouldDeliverCollectionResult(pageContext, wasForced: wasForced, cached: self.cachedPageContext) {
                        Task {
                            if Self.isFailedCollection(pageContext, wasForced: wasForced) {
                                await self.handleCollectionFailure(.unavailable)
                            } else {
                                await self.handle(pageContext)
                            }
                        }
                    }
                } else if self.pendingSignalsOnlyCollection {
                    self.pendingSignalsOnlyCollection = false
                    Task {
                        await self.handleSignalsOnly(pageContext)
                    }
                }
            }
            .store(in: &userScriptCancellables)
    }

    /// handle view controller changes when the sidebar is closed and reopened.
    private func subscribeToCollectionRequest() {
        sidebarCancellables.removeAll()
        guard let session else {
            return
        }

        session.chatViewControllerPublisher
            .dropFirst()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] chatViewController in
                guard let self, chatViewController != nil else { return }
                Task { @MainActor [weak self] in self?.withdrawTranslateOfferIfIneligible() }
                self.deliverContextToCurrentSidebar()
            }
            .store(in: &sidebarCancellables)

        session.pageContextRequestedPublisher
            .receive(on: DispatchQueue.main)
            .sink { [weak self] in
                guard let self else { return }
                // Duck.ai reads the stored context once, so a suggestion tap asks again while the linked page is attached.
                if self.isLinkedPageInSlot {
                    if let cachedPageContext = self.cachedPageContext {
                        self.aiChatSessionStore.sessions[self.tabID]?.chatViewController?.setPageContext(cachedPageContext)
                    } else {
                        self.aiChatSessionStore.sessions[self.tabID]?.chatViewController?.setLinkedPageLoadingProvider { [weak self] in
                            self?.isLinkedPageInSlot == true && self?.cachedPageContext == nil
                        }
                    }
                    return
                }
                self.cancelLinkedPage()
                self.resumeAutoAttachAfterUserAttach()
                self.shouldForceContextCollection = true
                self.isPendingUserReadFromBridge = true
                self.collectPageContextIfNeeded(trigger: .userRequest)
            }
            .store(in: &sidebarCancellables)

        session.pageContextConsumedPublisher
            .receive(on: DispatchQueue.main)
            .sink { [weak self] in
                self?.hasContextBeenConsumedByChat = true
            }
            .store(in: &sidebarCancellables)

        session.pageContextAddedPublisher
            .receive(on: DispatchQueue.main)
            .sink { [weak self] in
                guard let self else { return }
                // A re-add can be served from the stored context without a fresh collect, so `handle()`
                // never resets this flag. Left set, the user's next remove would read as the FE's
                // post-submit auto-clear and be ignored.
                self.hasContextBeenConsumedByChat = false
                self.resumeAutoAttachAfterUserAttach()
            }
            .store(in: &sidebarCancellables)

        session.pageContextRemovedPublisher
            .receive(on: DispatchQueue.main)
            .sink { [weak self] in
                guard let self else { return }
                // The FE fires this for both user X-click and the auto-clear after submit.
                // After submit the context was already consumed; pushing nil back would
                // make the FE re-show "Add page content" on the same URL.
                guard !self.hasContextBeenConsumedByChat else { return }
                // Removing a linked page is about that page, not about following the user's pages.
                let isLinkedPage = self.isLinkedPageInSlot
                self.cancelLinkedPage()
                self.autoAttachSuppression.userRemovedContext(keepAcrossNavigation: self.isAutoAttachByDefaultEnabled && !isLinkedPage)
                self.cachedPageContext = nil
                // Clear the stored pageContext too, so a later FE `getAIChatPageContext`
                // returns nil and triggers a fresh collect instead of the stale snapshot.
                self.aiChatSessionStore.sessions[self.tabID]?.chatViewController?.setPageContext(nil)
            }
            .store(in: &sidebarCancellables)
    }

    /// Results carrying a page — markdown or document bytes — always deliver. Empty/nil results
    /// deliver only for a forced (user-requested) collect — the FE awaits the `getAIChatPageContext`
    /// response, so dropping them would leave it hanging — and never when they'd replace attached content.
    static func shouldDeliverCollectionResult(_ result: AIChatPageContextData?, wasForced: Bool, cached: AIChatPageContextData?) -> Bool {
        if result?.hasAttachedPage == true { return true }
        return wasForced && cached?.hasAttachedPage != true
    }

    /// A collect the user asked for that came back with no page to attach (the script threw, or the
    /// page was empty). A non-attachable context isn't a failure: it says what the page is.
    static func isFailedCollection(_ result: AIChatPageContextData?, wasForced: Bool) -> Bool {
        wasForced && result?.hasAttachedPage != true && result?.attachable != false
    }

    /// A read the user asked for that never ran or timed out tells Duck.ai it failed, unless a
    /// linked page holds the slot or the page is already attached.
    static func shouldReportFailedRead(wasForced: Bool, isLinkedPageInSlot: Bool, cached: AIChatPageContextData?) -> Bool {
        !isLinkedPageInSlot && shouldDeliverCollectionResult(nil, wasForced: wasForced, cached: cached)
    }

    /// An automatic collect that failed while the user's read is pending: it neither answers nor ends that read.
    static func isFailedAutomaticCollect(_ result: AIChatPageContextData?, wasForced: Bool, trigger: PageContextExtractionTrigger?) -> Bool {
        guard let trigger, trigger != .userRequest else { return false }
        return isFailedCollection(result, wasForced: wasForced)
    }

    /// Whether turning auto-attach on can re-push what's cached instead of collecting afresh. Only
    /// a cached context that actually carries the page qualifies: a metadata-only payload (the
    /// document chip shown while auto-attach was off) would otherwise be re-pushed forever and the
    /// document never read.
    static func shouldReuseCachedContext(_ cached: AIChatPageContextData) -> Bool {
        cached.hasAttachedPage
    }

    /// This is the main place where page context handling happens.
    /// We always cache the latest context, and if sidebar is open,
    /// we're passing the context to it.
    @MainActor
    private func handle(_ pageContext: AIChatPageContextData?) async {
        guard featureFlagger.isFeatureOn(.aiChatPageContext) else {
            return
        }
        shouldForceContextCollection = false
        let gatedPageContext = forcingNonAttachableIfNeeded(pageContext)
        // Page-type signals (for duck.ai page shortcuts) ride the collected payload from
        // Content-Scope-Scripts (includePageTypeSignals) and are preserved through favicon encoding.
        cachedPageContext = replaceFaviconURLWithEncodedData(gatedPageContext)
        if let chatViewController = aiChatSessionStore.sessions[tabID]?.chatViewController {
            chatViewController.setPageContext(cachedPageContext)
            isCollectionFailureInSidebar = false
            if gatedPageContext != nil, gatedPageContext?.attachable != false {
                // New attachable context pushed — reset the consumed flag so navigation
                // won't clear it until the next prompt is submitted.
                hasContextBeenConsumedByChat = false
            }
        }
    }

    /// Tells Duck.ai why a read the user asked for attached nothing, in place of a page context.
    @MainActor
    private func handleCollectionFailure(_ error: AIChatPageContextError) async {
        guard featureFlagger.isFeatureOn(.aiChatPageContext) else {
            return
        }
        shouldForceContextCollection = false
        cachedPageContext = nil
        if let chatViewController = aiChatSessionStore.sessions[tabID]?.chatViewController {
            chatViewController.setPageContextCollectionFailed(error)
            isCollectionFailureInSidebar = true
        }
    }

    /// A read the user asked for produced nothing; call before clearing `shouldForceContextCollection`.
    private func reportFailedForcedRead() {
        guard Self.shouldReportFailedRead(wasForced: shouldForceContextCollection, isLinkedPageInSlot: isLinkedPageInSlot, cached: cachedPageContext) else {
            return
        }
        Task { await handleCollectionFailure(.unavailable) }
    }

    private func forcingNonAttachableIfNeeded(_ pageContext: AIChatPageContextData?) -> AIChatPageContextData? {
        guard let pageContext,
              case .url(let url, _, _) = content,
              preventedAttachReason(for: url) != nil,
              pageContext.attachable != false else {
            return pageContext
        }
        return pageContext.withAttachable(false)
    }

    private func deliverContextToCurrentSidebar() {
        // A linked page arrives on its own; until then the sidebar shows none.
        if isLinkedPageInSlot {
            if let cachedPageContext {
                aiChatSessionStore.sessions[tabID]?.chatViewController?.setPageContext(cachedPageContext)
            }
            return
        }
        // The error stands for the link the user asked about, not for this tab's page.
        if isLinkedPageUnavailable {
            aiChatSessionStore.sessions[tabID]?.chatViewController?.setPageContextUnavailable()
            return
        }
        // Opening the sidebar attaches the page even if the user removed it the last time it was open.
        autoAttachSuppression.sidebarOpened()
        let didHandlePage = reportSidebarOpenExtractionOutcome()
        if let cachedPageContext, isContextCollectionEnabled {
            Task { await self.handle(cachedPageContext) }
        } else {
            sendNonAttachableContextIfNeeded()
            // With `aiChatPageContextAutoAttach` nothing is collected while the chat is closed, so
            // the cache is usually empty here. "Ask About Page" may already have a collect running.
            if isAutoAttachByDefaultEnabled, !didHandlePage, !isCollectInFlight {
                collectPageContextIfNeeded(trigger: .auto)
            }
            requestSignalsOnlyCollectionIfNeeded()
        }
    }

    private var isCollectInFlight: Bool {
        shouldForceContextCollection || extractionResolver.hasPendingCollections
    }

    // MARK: - Attachability gate

    private func currentAttachabilityPolicy() -> PageContextAttachabilityPolicy? {
        let settings = privacyConfigurationManager.privacyConfig.settings(for: .pageContext)
        guard let blocklist = PageContextBlocklistSettings(blocklist: settings["aiPageContextBlocklist"]) else {
            return nil
        }
        return PageContextAttachabilityPolicy(settings: blocklist)
    }

    /// Extraction measurement (success / failure / prevented / timeout) is only reported once the
    /// `aiPageContextBlocklist` privacy config is present
    private var isExtractionMeasurementEnabled: Bool {
        currentAttachabilityPolicy() != nil
    }

    private var isSidebarVisibleForTab: Bool {
        aiChatSessionStore.sessions[tabID]?.chatViewController != nil
    }

    /// Returns whether it already collected the page or delivered its prevented context, so the
    /// caller doesn't do it, and fire its pixel, a second time.
    private func reportSidebarOpenExtractionOutcome() -> Bool {
        guard isSidebarVisibleForTab,
              isExtractionMeasurementEnabled,
              !didReportExtractionForCurrentNavigation,
              !didReportSidebarOpenOutcomeForCurrentNavigation else {
            return false
        }
        didReportSidebarOpenOutcomeForCurrentNavigation = true

        guard case .url(let url, _, _) = content else {
            fireExtractionPixel(.prevented(PageContextExtractionOutcome.internalPageCategory), trigger: .navigation, latency: nil)
            return false
        }
        if let reason = preventedAttachReason(for: url) {
            deliverPreventedContext(for: url, reason: reason, trigger: .navigation)
            return true
        }
        if isContextCollectionEnabled, !extractionResolver.hasPendingCollections {
            collectPageContextIfNeeded(trigger: .auto)
            return true
        }
        return false
    }

    private func preventedAttachReason(for url: URL) -> String? {
        // Local (file://) pages are never attachable — checked before the document carve-out and
        // independently of the blocklist config, which may be absent.
        if url.isFileURL { return PageContextExtractionOutcome.localFileCategory }
        // A document tab is handed over as bytes, so the blocklist category that used to prevent it
        // (`pdf`) is exactly what this feature replaces. Keeps the gate in one place for every caller.
        if isDocumentTab(url) { return nil }
        guard let policy = currentAttachabilityPolicy() else { return nil }
        let verdict = policy.verdict(url: url, mimeType: mainFrameMIMECache[url])
        return verdict.isAttachable ? nil : (verdict.preventionReason ?? PageContextExtractionOutcome.internalPageCategory)
    }

    private func deliverPreventedContext(for url: URL, reason: String, trigger: PageContextExtractionTrigger) {
        let context = AIChatPageContextData(
            title: content.title ?? "",
            favicon: [],
            url: url.absoluteString,
            content: "",
            truncated: false,
            fullContentLength: 0,
            attachable: false,
            mimeType: mainFrameMIMECache[url] ?? AIChatPageContextData.htmlMIMEType
        )
        Task { await handle(context) }
        fireExtractionPixel(.prevented(reason), trigger: trigger, latency: nil)
    }

    @discardableResult
    private func fireExtractionOutcome(for result: PageContextCollectionResult) -> PageContextExtractionResolver.Resolution? {
        // No pending request → duplicate or a collect we didn't initiate; skip the pixel.
        guard let resolution = extractionResolver.resolve(result) else {
            return nil
        }
        fire(resolution)
        return resolution
    }

    private func fire(_ resolution: PageContextExtractionResolver.Resolution) {
        fireExtractionPixel(resolution.outcome, trigger: resolution.trigger, latency: resolution.latency)
    }

    /// `contextType` defaults to markdown: only a document tab goes over as a PDF.
    private func fireExtractionPixel(_ outcome: PageContextExtractionOutcome,
                                     trigger: PageContextExtractionTrigger,
                                     latency: PageContextExtractionLatencyBucket?,
                                     contextType: PageContextType = .markdown) {
        guard isExtractionMeasurementEnabled else { return }
        guard isSidebarVisibleForTab else { return }
        if case .failure(.emptyContent) = outcome, trigger != .userRequest { return }
        // A navigation triggers several automatic collects (navigation re-collect + signals-only);
        // report only the first. User/setting collects (.userRequest / .auto) always report.
        if trigger == .navigation || trigger == .tabContent {
            guard !didReportExtractionForCurrentNavigation else { return }
            didReportExtractionForCurrentNavigation = true
        }
        Logger.aiChat.debug("📊 PageContext extraction outcome: \(String(describing: outcome), privacy: .public) trigger=\(trigger.rawValue, privacy: .public) latency=\(latency?.rawValue ?? "nil", privacy: .public)")
        extractionPixelHandler.fire(outcome, trigger: trigger, latency: latency, contextType: contextType)
    }

    /// Fires `.timeout` for any collect that hasn't produced a result within the timeout window and
    /// clears its pending entry, so a never-resolving collect neither loses its pixel nor lets a
    /// stale entry mis-attribute a later navigation.
    private func scheduleCollectionTimeout() {
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.collectionTimeout) { [weak self] in
            guard let self else { return }
            let expired = self.extractionResolver.expireCollections(olderThan: Self.collectionTimeout)
            // A newer user read still pending owns the force flag; leave it to its own result or expiry.
            if expired.contains(where: { $0.trigger == .userRequest }),
               !self.extractionResolver.hasPendingCollection(trigger: .userRequest) {
                if !self.isPendingUserReadFromBridge {
                    self.reportFailedForcedRead()
                }
                self.shouldForceContextCollection = false
            }
            expired.forEach { self.fire($0) }
        }
    }

    private func collectPageContextIfNeeded(trigger: PageContextExtractionTrigger) {
        guard case .url(let url, _, _) = content, isContextCollectionEnabled else {
            return
        }
        guard Self.shouldCollect(trigger: trigger,
                                 isChatOpen: isSidebarVisibleForTab,
                                 collectsOnlyWhileChatOpen: isAutoAttachByDefaultEnabled) else {
            return
        }
        // A document tab (PDF) is handed over as bytes: the page-context user script doesn't run
        // inside WebKit's PDF viewer, so a `collect()` here would never resolve.
        if isDocumentTab(url) {
            collectDocumentContext(for: url, trigger: trigger)
            return
        }
        if let reason = preventedAttachReason(for: url) {
            Logger.aiChat.debug("🚫 PageContext gate: prevented attach (reason=\(reason, privacy: .public)) host=\(url.host ?? "nil", privacy: .public)")
            deliverPreventedContext(for: url, reason: reason, trigger: trigger)
            return
        }
        // Skip automatic collects while the webview still shows the previous document (debounced
        // `Tab.$content` races the swap on back/forward); the settled-navigation re-collect covers it.
        if trigger == .navigation || trigger == .tabContent,
           let webViewURL = webView?.url, webViewURL != url {
            Logger.aiChat.debug("⏭️ PageContext gate: document mismatch (webView=\(webViewURL.host ?? "nil", privacy: .public) content=\(url.host ?? "nil", privacy: .public)), skipping collect")
            return
        }
        guard let pageContextUserScript, webView != nil else {
            Logger.aiChat.debug("⚠️ PageContext gate: no webview/user script, cannot collect host=\(url.host ?? "nil", privacy: .public)")
            fireExtractionPixel(.failure(.noWebView), trigger: trigger, latency: nil)
            reportFailedForcedRead()
            shouldForceContextCollection = false
            return
        }
        extractionResolver.requested(trigger: trigger)
        Logger.aiChat.debug("✅ PageContext gate: attachable, collecting host=\(url.host ?? "nil", privacy: .public) trigger=\(trigger.rawValue, privacy: .public)")
        pageContextUserScript.collect()
        scheduleCollectionTimeout()
    }

    // MARK: - Document Context (PDF)

    /// Whether this tab's page goes to Duck.ai as document bytes rather than markdown.
    private func isDocumentTab(_ url: URL) -> Bool {
        !url.isFileURL
            && featureFlagger.isFeatureOn(.aiChatPdfPageContext)
            && DocumentPageContextProvider.isSupportedDocument(mimeType: mainFrameMIMECache[url], url: url)
    }

    /// Automatic collects must not read a document the webview hasn't swapped to yet — the debounced
    /// `Tab.$content` races the swap on back/forward, and reading then would hand over the *previous*
    /// document's bytes under the new page's URL. The settled-navigation re-collect covers the skip.
    /// User-initiated collects always proceed. Mirrors the markdown guard in `collectPageContextIfNeeded`.
    static func shouldRunDocumentCollect(trigger: PageContextExtractionTrigger, webViewURL: URL?, contentURL: URL) -> Bool {
        guard trigger == .navigation || trigger == .tabContent else { return true }
        guard let webViewURL else { return true }
        return webViewURL == contentURL
    }

    /// Reads the document out of the web view and delivers it as page context. Doesn't go through
    /// `extractionResolver` — that pairs requests with the user script's `collectionResult`, which a
    /// document never produces — so the outcome is measured here instead.
    private func collectDocumentContext(for url: URL, trigger: PageContextExtractionTrigger) {
        guard let webView else {
            Logger.aiChat.debug("⚠️ PageContext gate: no webview, cannot read document host=\(url.host ?? "nil", privacy: .public)")
            fireExtractionPixel(.failure(.noWebView), trigger: trigger, latency: nil, contextType: .pdf)
            reportFailedForcedRead()
            shouldForceContextCollection = false
            return
        }
        guard Self.shouldRunDocumentCollect(trigger: trigger, webViewURL: webView.url, contentURL: url) else {
            Logger.aiChat.debug("⏭️ PageContext gate: document mismatch (webView=\(webView.url?.host ?? "nil", privacy: .public) content=\(url.host ?? "nil", privacy: .public)), skipping read")
            return
        }

        let startedAt = Date()
        let title = content.title ?? ""
        let wasForced = shouldForceContextCollection
        Task { @MainActor [weak self] in
            let result = await DocumentPageContextProvider.makeDocumentContext(webView: webView, url: url, title: title)
            guard let self else { return }
            let latency = PageContextExtractionLatencyBucket(seconds: Date().timeIntervalSince(startedAt))
            self.shouldForceContextCollection = false

            // The read is async: the tab may have navigated while it was in flight. Delivering now
            // would attach this document to whatever page the user is on instead.
            guard case .url(let settledURL, _, _) = self.content, settledURL == url else {
                Logger.aiChat.debug("⏭️ PageContext: navigated away while reading document, dropping host=\(url.host ?? "nil", privacy: .public)")
                return
            }

            switch result {
            case .document(let pageContext):
                Logger.aiChat.debug("📎 PageContext: document attached host=\(url.host ?? "nil", privacy: .public)")
                await self.handle(pageContext)
                self.fireExtractionPixel(.success, trigger: trigger, latency: latency, contextType: .pdf)
            case .tooLarge(let pageContext):
                Logger.aiChat.debug("🚫 PageContext: document over size ceiling host=\(url.host ?? "nil", privacy: .public)")
                // The user asked for this document, so Duck.ai says why it isn't attached (unless that
                // would wipe a page that's already attached). An automatic collect only shows what the tab is.
                if wasForced {
                    if Self.shouldDeliverCollectionResult(nil, wasForced: wasForced, cached: self.cachedPageContext) {
                        await self.handleCollectionFailure(.tooLarge)
                    }
                } else {
                    await self.handle(pageContext)
                }
                self.fireExtractionPixel(.prevented(PageContextExtractionOutcome.documentTooLargeCategory), trigger: trigger, latency: latency)
            case .unavailable:
                Logger.aiChat.debug("⚠️ PageContext: document bytes unavailable host=\(url.host ?? "nil", privacy: .public)")
                // A forced collect has the FE awaiting the `getAIChatPageContext` response. Answer it
                // with the failure rather than letting it sit out the timeout — but go through the same
                // gate as markdown, so a failed read can't wipe a page that's already attached (a
                // re-triggered "Ask About Page" on an attached PDF).
                if Self.shouldDeliverCollectionResult(nil, wasForced: wasForced, cached: self.cachedPageContext) {
                    await self.handleCollectionFailure(.unavailable)
                }
                self.fireExtractionPixel(.failure(.documentUnavailable), trigger: trigger, latency: latency, contextType: .pdf)
            }
        }
    }

    // MARK: - Selection Context ("Attach to Duck.ai")

    /// Queues a selection item for the sidebar and flushes it. Independent of the page-context
    /// slot — never touches `cachedPageContext` or triggers `collect()`. If the sidebar chat VC
    /// isn't up yet, the item stays buffered and the `sessionsPublisher` sink flushes it once the
    /// sidebar is shown.
    @MainActor
    func appendSelectionContext(_ selection: AIChatSelectionContextData) {
        suppressAutoPageContextForSelectionAction()
        pendingSelectionContexts.append(selectionWithEncodedFavicon(selection))
        // Defer so a just-revealed sidebar's chat VC exists before we push (matches page-context timing).
        Task { @MainActor [weak self] in self?.flushPendingSelectionContexts() }
    }

    /// Opening the sidebar for a selection-based action (attach selection, summarize, translate)
    /// shouldn't also auto-attach the whole page — the selection is what the user asked about.
    /// Leaves an already-attached page context alone.
    @MainActor
    func suppressAutoPageContextForSelectionAction() {
        if Self.shouldSuppressAutoPageContextOnSelectionAttach(isSidebarVisible: isSidebarVisibleForTab) {
            autoAttachSuppression.selectionActionOpenedSidebar()
        }
    }

    /// Whether the page at `url` may be sent to Duck.ai: one the tab picker would list, not prevented
    /// by the page-context blocklist.
    @MainActor
    func isPageAttachable(at url: URL) -> Bool {
        !AIChatTabMetadata.shouldExcludeFromTabPicker(url) && preventedAttachReason(for: url) == nil
    }

    /// Forces page-context collection into the sidebar regardless of the auto-send preference — the
    /// native equivalent of the web app's "attach page content" request. Used by "Ask About Page".
    @MainActor
    func requestPageContextAttachment() {
        // Non-URL pages (NTP, settings, …) have nothing to attach. Bail without arming the force flag:
        // collectPageContextIfNeeded would bail too, leaving the flag set and leaking into the next
        // navigation (auto-attaching that page even with auto-send off).
        guard case .url = content else { return }
        cancelLinkedPage()
        resumeAutoAttachAfterUserAttach()
        shouldForceContextCollection = true
        isPendingUserReadFromBridge = false
        collectPageContextIfNeeded(trigger: .userRequest)
    }

    /// With `aiChatPageContextAutoAttach`, attaching by hand undoes an earlier remove, so the context
    /// follows the user again as they navigate.
    private func resumeAutoAttachAfterUserAttach() {
        guard isAutoAttachByDefaultEnabled else { return }
        autoAttachSuppression.userAttachedContext()
    }

    /// Stamps the source page's base64-encoded favicon onto the selection (raw favicon URLs get
    /// CSP-blocked in the sidebar). Mirrors `replaceFaviconURLWithEncodedData`; returns the item
    /// unchanged when no favicon is cached.
    @MainActor
    func selectionWithEncodedFavicon(_ selection: AIChatSelectionContextData) -> AIChatSelectionContextData {
        guard let pageURL = URL(string: selection.url),
              let favicon = faviconManagement.getCachedFavicon(for: pageURL, sizeCategory: .small)?.image,
              let base64Favicon = favicon.base64PNGDataURL else {
            return selection
        }

        let faviconEntry = AIChatPageContextData.PageContextFavicon(href: base64Favicon, rel: "icon")
        return AIChatSelectionContextData(
            id: selection.id,
            title: selection.title,
            favicon: [faviconEntry],
            url: selection.url,
            content: selection.content,
            truncated: selection.truncated,
            fullContentLength: selection.fullContentLength,
            wordCount: selection.wordCount
        )
    }

    /// Pushes buffered selection items to the sidebar chat VC (if it exists) and clears the buffer.
    @MainActor
    private func flushPendingSelectionContexts() {
        guard !pendingSelectionContexts.isEmpty,
              let chatViewController = aiChatSessionStore.sessions[tabID]?.chatViewController else {
            return
        }
        let items = pendingSelectionContexts
        pendingSelectionContexts = []
        items.forEach { chatViewController.submitSelectionContext($0) }
    }

    // MARK: - Linked Page ("Ask about page" on a link)

    /// The task returns nil when the load was superseded, the tab navigated or the tab closed.
    @MainActor
    func attachLinkedPage(_ url: URL) -> Task<LinkedPageContextLoadResult?, Never> {
        linkedPageTask?.cancel()
        isLinkedPageInSlot = true
        // Drop this tab's own page, so a sidebar opening for the link can't attach it, even when the link fails.
        cachedPageContext = nil
        aiChatSessionStore.sessions[tabID]?.chatViewController?.setPageContext(nil)
        autoAttachSuppression.selectionActionOpenedSidebar()

        let startedAt = Date()
        let task = Task { @MainActor [weak self, linkedPageLoader] () -> LinkedPageContextLoadResult? in
            let loaded = await linkedPageLoader.load(url)
            guard let self, !Task.isCancelled else { return nil }
            self.linkedPageTask = nil
            let result = self.applyingAttachabilityPolicy(to: loaded)
            if case .success = result {} else {
                // Nothing to hold the slot for. Per-page suppression stays, so the tab's own page doesn't
                // attach behind the error, but toggles and explicit attaches work again.
                self.isLinkedPageInSlot = false
                self.contentBeforeLinkedPageHold = nil
            }
            let latency = PageContextExtractionLatencyBucket(seconds: Date().timeIntervalSince(startedAt))
            switch result {
            case .success(let pageContext):
                self.cachedPageContext = self.replaceFaviconURLWithEncodedData(pageContext)
                self.hasContextBeenConsumedByChat = false
                self.aiChatSessionStore.sessions[self.tabID]?.chatViewController?.setPageContext(self.cachedPageContext)
                self.fireLinkedPageExtractionPixel(.success, latency: latency)
            case .failed(let reason):
                self.deliverLinkedPageUnavailable()
                self.fireLinkedPageExtractionPixel(.failure(reason), latency: latency)
            case .prevented(let category):
                self.deliverLinkedPageUnavailable()
                self.fireLinkedPageExtractionPixel(.prevented(category), latency: latency)
            }
            return result
        }
        linkedPageTask = task
        return task
    }

    private func deliverLinkedPageUnavailable() {
        cachedPageContext = nil
        isLinkedPageUnavailable = true
        aiChatSessionStore.sessions[tabID]?.chatViewController?.setPageContextUnavailable()
    }

    /// The linked page goes through the same blocklist as a tab's page, judged by its own URL and type.
    private func applyingAttachabilityPolicy(to result: LinkedPageContextLoadResult) -> LinkedPageContextLoadResult {
        guard case .success(let pageContext) = result,
              let url = URL(string: pageContext.url),
              let verdict = currentAttachabilityPolicy()?.verdict(url: url, mimeType: pageContext.mimeType),
              !verdict.isAttachable else {
            return result
        }
        return .prevented(verdict.preventionReason ?? PageContextExtractionOutcome.internalPageCategory)
    }

    private func fireLinkedPageExtractionPixel(_ outcome: PageContextExtractionOutcome, latency: PageContextExtractionLatencyBucket) {
        guard isExtractionMeasurementEnabled else { return }
        extractionPixelHandler.fire(outcome, trigger: .link, latency: latency, contextType: .markdown)
    }

    /// Read by Fire's domain collection (`Tab.localHistoryDomains`), which runs on the main thread.
    var linkedPageDomains: Set<String> {
        get { MainActor.assumeMainThread { linkedPageLoader.sessionReadDomains } }
        set { MainActor.assumeMainThread { linkedPageLoader.sessionReadDomains = newValue } }
    }

    private func cancelLinkedPage() {
        linkedPageTask?.cancel()
        linkedPageTask = nil
        isLinkedPageInSlot = false
        contentBeforeLinkedPageHold = nil
    }

    // MARK: - Multiple Page Contexts

    /// Determines the appropriate action when the browser tab navigates to a new URL
    /// while the sidebar has an active chat session.
    private enum NavigationContextAction {
        /// Auto-send is enabled — collect and push the new page's context.
        case collectNewContext
        /// Auto-send is off — send nil so the previous attachment is dropped and the frontend shows
        /// "Add page content" for the new page.
        case sendNavigationSignal
    }

    private func navigationAction(autoCollectEnabled: Bool) -> NavigationContextAction {
        autoCollectEnabled ? .collectNewContext : .sendNavigationSignal
    }

    /// Keeps the open sidebar's page attachment in sync when the tab navigates to a different URL.
    /// With auto-send on the new page is (re)collected; with auto-send off the previous attachment is
    /// dropped so it never lingers from the page the user navigated away from.
    private func updateSidebarPageContextOnNavigation(from previousContent: Tab.TabContent?, to newContent: Tab.TabContent) {
        guard case .url(let newURL, _, _) = newContent,
              let session = aiChatSessionStore.sessions[tabID],
              session.state.presentationMode != .hidden,
              let chatViewController = session.chatViewController else {
            return
        }

        // Skip if the URL didn't actually change (in-page updates coming from a URL to the same URL).
        if case .url(let oldURL, _, _) = previousContent {
            guard oldURL != newURL else { return }
        }

        switch navigationAction(autoCollectEnabled: isContextCollectionEnabled) {
        case .collectNewContext:
            // The proactive collect-on-navigation is the multiple-page-contexts feature; when it's off
            // the auto-send path still re-collects the new page via navigationDidFinish.
            if featureFlagger.isFeatureOn(.aiChatMultiplePageContexts) {
                collectPageContextIfNeeded(trigger: .navigation)
            }
        case .sendNavigationSignal:
            // Auto-send off: navigating away invalidates the attached page, so drop it. Runs regardless
            // of the multiple-page-contexts flag so a manual "Ask About Page" attachment can't linger.
            chatViewController.setPageContext(nil)
        }
    }

    /// Sends a non-attachable page context to the sidebar when on a non-content page (NTP, settings, bookmarks, etc.).
    /// This tells the FE to hide the page context chip since there's nothing useful to attach.
    private func sendNonAttachableContextIfNeeded() {
        if case .url = content { return }
        guard aiChatSessionStore.sessions[tabID] != nil else { return }

        cachedPageContext = nil
        let nonAttachableContext = AIChatPageContextData(
            title: content.title ?? "",
            favicon: [],
            url: content.urlForWebView?.absoluteString ?? "",
            content: "",
            truncated: false,
            fullContentLength: 0,
            attachable: false
        )
        Task {
            await handle(nonAttachableContext)
        }
    }

    /// Context collection is allowed when it's set to automatic (the AI Features setting, or always
    /// under `aiChatPageContextAutoAttach`) or when we allow one-time collection requested by the user.
    /// Suppressed while the user's remove is in effect, or when a selection-based action (attach
    /// selection, summarize, translate) opened the sidebar on the current page.
    private var isContextCollectionEnabled: Bool {
        Self.isContextCollectionEnabled(shouldForceContextCollection: shouldForceContextCollection,
                                        isAutoPageContextSuppressed: autoAttachSuppression.suppressesAutoAttach,
                                        shouldAutomaticallySendPageContext: aiChatMenuConfiguration.shouldAutomaticallySendPageContext)
    }

    private var isAutoAttachByDefaultEnabled: Bool {
        featureFlagger.isFeatureOn(.aiChatPageContextAutoAttach)
    }

    static func isContextCollectionEnabled(shouldForceContextCollection: Bool,
                                           isAutoPageContextSuppressed: Bool,
                                           shouldAutomaticallySendPageContext: Bool) -> Bool {
        if shouldForceContextCollection { return true }
        if isAutoPageContextSuppressed { return false }
        return shouldAutomaticallySendPageContext
    }

    /// A selection-based action suppresses this page's auto page-context only when it's what opens
    /// the sidebar — an already-open sidebar keeps whatever page context it has.
    static func shouldSuppressAutoPageContextOnSelectionAttach(isSidebarVisible: Bool) -> Bool {
        !isSidebarVisible
    }

    /// When collects run only while the chat is open, tabs without Duck.ai never pay for page
    /// extraction. A user request always runs: it comes from an open chat or opens one.
    static func shouldCollect(trigger: PageContextExtractionTrigger, isChatOpen: Bool, collectsOnlyWhileChatOpen: Bool) -> Bool {
        trigger == .userRequest || isChatOpen || !collectsOnlyWhileChatOpen
    }

    @MainActor private func replaceFaviconURLWithEncodedData(_ pageContext: AIChatPageContextData?) -> AIChatPageContextData? {
        guard let pageContext = pageContext,
              let pageURL = URL(string: pageContext.url),
              let favicon = faviconManagement.getCachedFavicon(for: pageURL, sizeCategory: .small)?.image,
              let base64Favicon = favicon.base64PNGDataURL else {
            return pageContext
        }

        let faviconEntry = AIChatPageContextData.PageContextFavicon(href: base64Favicon, rel: "icon")
        return pageContext.withFavicon([faviconEntry])
    }

    // MARK: - Page Type Signals (duck.ai page shortcuts)

    /// When auto-attach is OFF, trigger a page-context collection solely to harvest
    /// Content-Scope-Scripts page-type signals; the result is delivered as a signals-only payload
    /// (content stripped) via `handleSignalsOnly`. No-op when auto-attach is ON (the full-content
    /// path already carries the signals) or when off a real web page.
    private func requestSignalsOnlyCollectionIfNeeded() {
        guard !isLinkedPageInSlot,
              featureFlagger.isFeatureOn(.aiChatPageContext),
              featureFlagger.isFeatureOn(.sidebarSuggestedPrompts),
              case .url(let url, _, _) = content,
              !isContextCollectionEnabled,
              aiChatSessionStore.sessions[tabID]?.chatViewController != nil,
              let pageContextUserScript else {
            return
        }
        // A document tab has no markup to harvest signals from. Push metadata only — the chip shows,
        // and the bytes follow when the user asks for them (`getAIChatPageContext` / "Ask About Page").
        if isDocumentTab(url) {
            let metadata = DocumentPageContextProvider.metadataContext(url: url,
                                                                      title: content.title ?? "",
                                                                      attachable: true,
                                                                      attached: false)
            // Pushed straight to the sidebar rather than through `handle`, which would cache it:
            // a metadata-only payload in `cachedPageContext` is what the auto-attach toggle would
            // then re-push instead of reading the document. Mirrors `handleSignalsOnly`.
            Task { @MainActor [weak self] in
                self?.aiChatSessionStore.sessions[tabID]?.chatViewController?.setPageContext(metadata)
            }
            return
        }
        if let reason = preventedAttachReason(for: url) {
            Logger.aiChat.debug("🚫 PageContext gate (signals-only): prevented (reason=\(reason, privacy: .public)) host=\(url.host ?? "nil", privacy: .public)")
            deliverPreventedContext(for: url, reason: reason, trigger: .tabContent)
            return
        }
        pendingSignalsOnlyCollection = true
        pageContextUserScript.collect()
    }

    /// Delivers a signals-only payload from a collected context: keeps the Content-Scope-Scripts
    /// page-type signals + metadata, strips the page content, and marks `attached:false` /
    /// `attachable:true` so the duck.ai web app shows page shortcuts plus the Ask-About-Page chip
    /// without attaching content.
    @MainActor
    private func handleSignalsOnly(_ pageContext: AIChatPageContextData?) async {
        guard !isLinkedPageInSlot,
              featureFlagger.isFeatureOn(.aiChatPageContext),
              let pageContext,
              let session = aiChatSessionStore.sessions[tabID],
              session.chatViewController != nil else {
            return
        }
        let signalsOnly = AIChatPageContextData(
            title: pageContext.title,
            favicon: [],
            url: pageContext.url,
            content: "",
            truncated: false,
            fullContentLength: 0,
            attachable: true,
            pageTypeSignals: pageContext.pageTypeSignals,
            attached: false
        )
        session.chatViewController?.setPageContext(signalsOnly)
    }
}

/// Why automatic page context is held back in a tab. Under `aiChatPageContextAutoAttach` a user's
/// remove lasts across navigation; every other reason lasts only for the current page.
struct AutoPageContextSuppression {
    private(set) var isPausedByUser = false
    private(set) var isSuppressedForPage = false

    var suppressesAutoAttach: Bool {
        isPausedByUser || isSuppressedForPage
    }

    mutating func userRemovedContext(keepAcrossNavigation: Bool) {
        if keepAcrossNavigation {
            isPausedByUser = true
        } else {
            isSuppressedForPage = true
        }
    }

    mutating func selectionActionOpenedSidebar() {
        isSuppressedForPage = true
    }

    mutating func userAttachedContext() {
        isPausedByUser = false
        isSuppressedForPage = false
    }

    /// Leaves per-page suppression alone: a selection action sets it just before it opens the sidebar.
    mutating func sidebarOpened() {
        isPausedByUser = false
    }

    mutating func navigatedToNewURL() {
        isSuppressedForPage = false
    }
}

/// Main-frame MIME types keyed by URL (bounded FIFO). Back/forward cache restores don't re-fire
/// `decidePolicy(for navigationResponse:)`, so a single "last response" slot loses the MIME on the way back.
struct MainFrameMIMECache {
    private var mimeTypes: [URL: String] = [:]
    private var order: [URL] = []
    private let capacity: Int

    init(capacity: Int = 100) {
        self.capacity = capacity
    }

    subscript(url: URL) -> String? {
        mimeTypes[url]
    }

    /// Empty/nil MIMEs are ignored — the attachability gate falls back to the URL extension for those.
    mutating func record(_ mimeType: String?, for url: URL) {
        guard let mimeType, !mimeType.isEmpty else { return }
        if mimeTypes[url] == nil {
            order.append(url)
            if order.count > capacity {
                mimeTypes[order.removeFirst()] = nil
            }
        }
        mimeTypes[url] = mimeType
    }
}

protocol PageContextProtocol: AnyObject, NavigationResponder {
    /// Appends a user text selection to the sidebar's selection-context list. See the
    /// implementation in `PageContextTabExtension` for buffering/lifecycle semantics.
    @MainActor func appendSelectionContext(_ selection: AIChatSelectionContextData)

    /// The selection with its page's favicon, so every selection chip in the sidebar looks alike.
    @MainActor func selectionWithEncodedFavicon(_ selection: AIChatSelectionContextData) -> AIChatSelectionContextData

    /// Suppresses this page's auto page-context attachment when a selection-based action
    /// (attach selection, summarize, translate) is what opens the sidebar.
    @MainActor func suppressAutoPageContextForSelectionAction()

    /// Force-collects and attaches the current page's context to the sidebar, bypassing the
    /// auto-send preference (used by the tab-bar "Ask About Page" action).
    @MainActor func requestPageContextAttachment()

    /// Whether the page at `url` may be sent to Duck.ai at all.
    @MainActor func isPageAttachable(at url: URL) -> Bool

    @MainActor func attachLinkedPage(_ url: URL) -> Task<LinkedPageContextLoadResult?, Never>

    var linkedPageDomains: Set<String> { get set }
}

extension PageContextTabExtension: PageContextProtocol, TabExtension {
    func getPublicProtocol() -> PageContextProtocol { self }
}

extension PageContextTabExtension: NavigationResponder {
    func didCommit(_ navigation: Navigation) {
        if !isLoadedInSidebar {
            translateOfferDocument += 1
            browserTools.permissionPrompts.offerTranslation(languageCode: nil, tabID: tabID)
        }
        guard isLinkedPageInSlot else { return }
        let heldContentChange = contentBeforeLinkedPageHold
        cancelLinkedPage()
        if let previousContent = heldContentChange {
            contentDidChange(from: previousContent, to: content)
        }
    }

    /// Re-collect page context once the new page has finished loading. The `Tab.$content` trigger
    /// fires at `didCommit` — before the page's markup (JSON-LD / og:type) is parsed — so page-type
    /// signals would otherwise reflect the previous page and the sidebar's suggestions wouldn't
    /// update on same-tab navigation. Mirrors Windows' `NavigationCompleted` re-collect.
    func navigationDidFinish(_ navigation: Navigation) {
        guard !isLoadedInSidebar else { return }
        reCollectForSettledNavigation(navigation)
        let isWebPage = navigation.url.isHttpOrHttps
        if isWebPage {
            browserTools.notifyTabChanged(ownerTabID: tabID, url: navigation.url)
        }
        offerTranslationIfForeign(navigation.url, isWebPage: isWebPage)
    }

    static func canOfferTranslation(isFeatureOn: Bool, isWebPage: Bool, showsTranslationMenuItem: Bool,
                                    isPageAttachable: Bool, isSidebarOpen: Bool) -> Bool {
        isFeatureOn && isWebPage && showsTranslationMenuItem && isPageAttachable && !isSidebarOpen
    }

    @MainActor
    private func canOfferTranslation(at url: URL, isWebPage: Bool) -> Bool {
        Self.canOfferTranslation(isFeatureOn: featureFlagger.isFeatureOn(.aiChatOfferTranslationAndSummarize),
                                 isWebPage: isWebPage,
                                 showsTranslationMenuItem: aiChatMenuConfiguration.shouldDisplayTranslationMenuItem,
                                 // Without the page-context script, Translate has no page to send.
                                 isPageAttachable: isWebPage && featureFlagger.isFeatureOn(.aiChatPageContext) && isPageAttachable(at: url),
                                 isSidebarOpen: aiChatSessionStore.sessions[tabID]?.state.presentationMode == .sidebar)
    }

    @MainActor
    private func offerTranslationIfForeign(_ url: URL, isWebPage: Bool) {
        guard canOfferTranslation(at: url, isWebPage: isWebPage), let webView else {
            browserTools.permissionPrompts.offerTranslation(languageCode: nil, tabID: tabID)
            return
        }
        let document = translateOfferDocument
        Task { @MainActor [weak self, weak webView] in
            // An isolated world, so the page can't spoof the read.
            let lang = try? await webView?.evaluateJavaScript("String(document.documentElement?.lang ?? '')", in: nil, contentWorld: .defaultClient) as? String
            // The URL can change in the same document (replaceState); a commit means another document.
            guard let self, let webView, document == translateOfferDocument, let url = webView.url else { return }
            let languageCode = canOfferTranslation(at: url, isWebPage: url.isHttpOrHttps)
                ? TranslateOfferLanguage.foreignLanguageCode(pageLanguage: lang, preferredLanguage: Locale.preferredLanguages.first)
                : nil
            browserTools.permissionPrompts.offerTranslation(languageCode: languageCode, tabID: tabID, window: webView.window)
        }
    }

    @MainActor
    private func withdrawTranslateOfferIfIneligible() {
        guard browserTools.permissionPrompts.translateOfferLanguageCode(for: tabID) != nil else { return }
        if let url = webView?.url, canOfferTranslation(at: url, isWebPage: url.isHttpOrHttps) { return }
        browserTools.permissionPrompts.offerTranslation(languageCode: nil, tabID: tabID)
    }

    /// Back/forward cache restores can end in `didFail` (NSURLError -999) after committing — the page
    /// is displayed but `navigationDidFinish` never fires, so committed failures must re-collect too.
    func navigation(_ navigation: Navigation, didFailWith error: WKError) {
        guard !isLoadedInSidebar, navigation.isCommitted else { return }
        reCollectForSettledNavigation(navigation)
    }

    /// Collects only once the debounced `Tab.$content` matches this navigation — on fast loads it may
    /// still reference the previous page, and collecting then would extract the wrong document.
    @MainActor
    private func reCollectForSettledNavigation(_ navigation: Navigation) {
        guard case .url(let url, _, _) = content, url == navigation.url else {
            pendingSettledNavigationURL = navigation.url
            return
        }
        pendingSettledNavigationURL = nil
        collectPageContextIfNeeded(trigger: .navigation)
        requestSignalsOnlyCollectionIfNeeded()
    }

    private func runPendingSettledNavigationReCollectIfNeeded() {
        guard let pendingURL = pendingSettledNavigationURL else { return }
        guard case .url(let url, _, _) = content, url == pendingURL else {
            pendingSettledNavigationURL = nil
            return
        }
        pendingSettledNavigationURL = nil
        guard !extractionResolver.hasPendingCollections else { return }
        collectPageContextIfNeeded(trigger: .navigation)
        requestSignalsOnlyCollectionIfNeeded()
    }

    @MainActor
    func decidePolicy(for navigationResponse: NavigationResponse) async -> NavigationResponsePolicy? {
        guard !isLoadedInSidebar, navigationResponse.isForMainFrame else { return .next }
        mainFrameMIMECache.record(navigationResponse.response.mimeType, for: navigationResponse.url)
        Logger.aiChat.debug("📄 PageContext MIME captured: \(navigationResponse.response.mimeType ?? "nil", privacy: .public) host=\(navigationResponse.url.host ?? "nil", privacy: .public)")
        return .next
    }
}

extension TabExtensions {
    var pageContext: PageContextProtocol? { resolve(PageContextTabExtension.self) }
}
