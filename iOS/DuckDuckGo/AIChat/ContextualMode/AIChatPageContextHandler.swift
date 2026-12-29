//
//  AIChatPageContextHandler.swift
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
import Combine
import Common
import DesignResourcesKitIcons
import os.log
import UIKit
import WebKit

// MARK: - Page Context DTO

/// Page context wrapper for UI display.
struct AIChatPageContext: Equatable {
    let title: String
    let favicon: UIImage?
    let contextData: AIChatPageContextData

    init(contextData: AIChatPageContextData, favicon: UIImage?) {
        self.title = contextData.title
        self.favicon = contextData.mimeType == AIChatPageContextData.pdfMIMEType
            ? DesignSystemImages.Color.Size24.filePDF
            : favicon
        self.contextData = contextData
    }

    static func == (lhs: AIChatPageContext, rhs: AIChatPageContext) -> Bool {
        lhs.contextData == rhs.contextData
    }
}

// MARK: - Provider Typealiases

typealias WebViewProvider = () -> WKWebView?
typealias UserScriptProvider = () -> PageContextCollecting?
typealias FaviconProvider = (URL) -> String?

/// `nil` when the `aiPageContextBlocklist` config is absent/malformed (kill-switch: gate + measurement no-op).
typealias AttachabilityPolicyProvider = () -> PageContextAttachabilityPolicy?

typealias PageContextURLProvider = () -> URL?

/// `nil` when unknown (restored / cached / back-forward navigations with no observed response).
typealias PageContextMIMETypeProvider = (URL) -> String?

typealias DocumentContextMaking = @MainActor (MainResourceDataProviding, URL, String) async -> DocumentPageContextProvider.Result

// MARK: - Page Context Collection Protocol

/// Protocol for page context collection, enabling dependency injection and testing.
protocol PageContextCollecting: AnyObject {
    var collectionResultPublisher: AnyPublisher<PageContextCollectionResult, Never> { get }
    var webView: WKWebView? { get set }
    func collect()
}

extension PageContextUserScript: PageContextCollecting {}

enum MultiTabAttachmentCollectionResult: Equatable {
    case collected(AIChatPageContextData)
    case empty
    /// A document over `DocumentPageContextProvider.maxDocumentBytes`.
    case tooLarge
    case failed
    case timedOut
    case cancelled
    case unavailable
}

// MARK: - Protocols

/// Interface for page context handling (collection, storage, updates).
/// Only the coordinator should access this type directly. Other components receive closures.
@MainActor
protocol AIChatPageContextHandling: AnyObject {
    /// Publisher for context updates. Subscribe to receive results after triggering collection.
    var contextPublisher: AnyPublisher<AIChatPageContext?, Never> { get }

    /// True while a document tab's bytes are being read;
    var documentReadInProgressPublisher: AnyPublisher<Bool, Never> { get }

    /// Each failed or prevented `.userRequest` read, sent before the context update it explains.
    var userReadFailurePublisher: AnyPublisher<PageContextExtractionOutcome, Never> { get }

    /// Triggers context collection from JS. Does not return the result directly.
    /// Callers should subscribe to `contextPublisher` for results.
    /// Note: First call also starts observing auto-updates from the page.
    @discardableResult func triggerContextCollection(trigger: PageContextExtractionTrigger) -> Bool

    /// Whether the current page can be attached; `true` when no blocklist config (fail-open).
    func isCurrentPageAttachable() -> Bool

    /// Fires the `prevented` measurement if the current page is non-attachable, without collecting.
    /// Call when the sheet becomes active / navigates so non-attachable pages are still measured.
    func reportAttachabilityMeasurement(trigger: PageContextExtractionTrigger)

    /// Clears stored context and cancels active subscriptions.
    func clear()

    /// Resubscribes to the current script's publisher after content blocking assets are reinstalled.
    func resubscribe()

    /// Clears the buffered attached context (emits nil) without cancelling active subscriptions.
    /// Used when the user manually detaches a page from within the contextual chat session.
    func clearAttachedContext()
}

extension AIChatPageContextHandling {
    var userReadFailurePublisher: AnyPublisher<PageContextExtractionOutcome, Never> { Empty().eraseToAnyPublisher() }
}

// MARK: - Implementation

@MainActor
final class AIChatPageContextHandler: AIChatPageContextHandling {

    // MARK: - Properties

    private let webViewProvider: WebViewProvider
    private let userScriptProvider: UserScriptProvider
    private let faviconProvider: FaviconProvider
    private let pixelHandler: AIChatContextualModePixelFiring

    private let attachabilityPolicyProvider: AttachabilityPolicyProvider
    private let currentURLProvider: PageContextURLProvider
    private let mimeTypeProvider: PageContextMIMETypeProvider
    private let extractionPixelHandler: PageContextExtractionPixelFiring

    private let makeDocumentContext: DocumentContextMaking

    /// FIFO-pairs collect requests with results so pixels carry the right trigger/latency; reset on navigation.
    private var extractionResolver = PageContextExtractionResolver()

    /// Reports one extraction pixel per navigation despite its overlapping collects; reset on new URL.
    private var didReportExtractionForCurrentNavigation = false

    private var lastCollectedURL: URL?

    /// Safety-net for a fire-and-forget collect that never resolves → reported as `.timeout`.
    private static let collectionTimeout: TimeInterval = 30
    private let scheduleTimeout: (TimeInterval, @escaping @MainActor () -> Void) -> Void
    private let now: () -> TimeInterval
    private var pendingCollectionTimeoutID: UUID?

    private let contextSubject = CurrentValueSubject<AIChatPageContext?, Never>(nil)
    private let documentReadInProgressSubject = CurrentValueSubject<Bool, Never>(false)
    private let userReadFailureSubject = PassthroughSubject<PageContextExtractionOutcome, Never>()
    private var updatesCancellable: AnyCancellable?
    private var updatesSubscriptionID: UUID?
    private var shouldObserveUpdates = false
    private var isCollectingTabAttachment = false
    private let collectionStateChanges = PassthroughSubject<Void, Never>()
    private var deferredContextCollections: [(trigger: PageContextExtractionTrigger, url: URL?)] = []

    // MARK: - AIChatPageContextHandling

    var contextPublisher: AnyPublisher<AIChatPageContext?, Never> {
        contextSubject.eraseToAnyPublisher()
    }

    var userReadFailurePublisher: AnyPublisher<PageContextExtractionOutcome, Never> {
        userReadFailureSubject.eraseToAnyPublisher()
    }

    var documentReadInProgressPublisher: AnyPublisher<Bool, Never> {
        documentReadInProgressSubject.eraseToAnyPublisher()
    }

    // MARK: - Initialization

    init(webViewProvider: @escaping WebViewProvider,
         userScriptProvider: @escaping UserScriptProvider,
         faviconProvider: @escaping FaviconProvider,
         pixelHandler: AIChatContextualModePixelFiring = AIChatContextualModePixelHandler(),
         attachabilityPolicyProvider: @escaping AttachabilityPolicyProvider = { nil },
         currentURLProvider: PageContextURLProvider? = nil,
         mimeTypeProvider: @escaping PageContextMIMETypeProvider = { _ in nil },
         extractionPixelHandler: PageContextExtractionPixelFiring = PageContextExtractionPixelHandler(),
         makeDocumentContext: DocumentContextMaking? = nil,
         scheduleTimeout: ((TimeInterval, @escaping @MainActor () -> Void) -> Void)? = nil,
         now: @escaping () -> TimeInterval = { ProcessInfo.processInfo.systemUptime }) {
        self.webViewProvider = webViewProvider
        self.userScriptProvider = userScriptProvider
        self.faviconProvider = faviconProvider
        self.pixelHandler = pixelHandler
        self.attachabilityPolicyProvider = attachabilityPolicyProvider
        self.currentURLProvider = currentURLProvider ?? { webViewProvider()?.url }
        self.mimeTypeProvider = mimeTypeProvider
        self.extractionPixelHandler = extractionPixelHandler
        self.now = now
        self.makeDocumentContext = makeDocumentContext ?? { webView, url, title in
            await DocumentPageContextProvider.makeDocumentContext(webView: webView, url: url, title: title)
        }
        self.scheduleTimeout = scheduleTimeout ?? { delay, action in
            DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: action)
        }
    }

    @discardableResult
    func triggerContextCollection(trigger: PageContextExtractionTrigger) -> Bool {
        Logger.aiChat.debug("[PageContext] Collection triggered (trigger: \(trigger.rawValue))")

        let url = currentURLProvider()
        resetExtractionStateIfNavigated(to: url)

        // A document tab (PDF) is handed over as bytes —
        // On the signals-only collect push metadata so the FE chip can show
        if let url, isDocumentTab(url) {
            if trigger == .tabContent {
                publishDocumentMetadata(for: url)
            } else {
                collectDocumentContext(for: url, trigger: trigger)
            }
            return true
        }

        // Gate: skip collection + deliver nil (iOS has no native attachable:false path) for blocklisted pages.
        if firePreventedIfNonAttachable(for: url, trigger: trigger) {
            contextSubject.send(nil)
            return false
        }

        guard let script = userScriptProvider() else {
            Logger.aiChat.debug("[PageContext] Collection skipped - no user script available")
            pixelHandler.firePageContextCollectionUnavailable()
            fireExtractionPixel(.failure(.noWebView), trigger: trigger, latency: nil)
            return false
        }

        guard let webView = webViewProvider() else {
           Logger.aiChat.debug("[PageContext] Collection skipped - no web view available")
           fireExtractionPixel(.failure(.noWebView), trigger: trigger, latency: nil)
           return false
       }

        if isCollectingTabAttachment {
            deferredContextCollections.append((trigger, url))
            return true
        }

        script.webView = webView
        startObservingUpdates()
        extractionResolver.requested(trigger: trigger)
        let timeoutID = UUID()
        pendingCollectionTimeoutID = timeoutID
        Logger.aiChat.debug("[PageContext] ✅ gate: attachable, collecting (trigger: \(trigger.rawValue))")
        script.collect()
        scheduleCollectionTimeout(id: timeoutID)
        return true
    }

    func isCurrentPageAttachable() -> Bool {
        let url = currentURLProvider()
        if let url, url.isFileURL { return false }
        if let url, isDocumentTab(url) { return true }
        guard let policy = attachabilityPolicyProvider() else { return true }
        return policy.verdict(url: url, mimeType: url.flatMap { mimeTypeProvider($0) }).isAttachable
    }

    func reportAttachabilityMeasurement(trigger: PageContextExtractionTrigger) {
        let url = currentURLProvider()
        resetExtractionStateIfNavigated(to: url)
        _ = firePreventedIfNonAttachable(for: url, trigger: trigger)
    }

    func clear() {
        Logger.aiChat.debug("[PageContext] Clearing stored context and cancelling subscriptions")
        shouldObserveUpdates = false
        stopObservingUpdates()
        resetExtractionState()
        contextSubject.send(nil)

        if let script = userScriptProvider() {
            script.webView = nil
        }
    }

    func clearAttachedContext() {
        Logger.aiChat.debug("[PageContext] Clearing attached context (preserving subscriptions)")
        contextSubject.send(nil)
    }

    /// Resubscribes to the current PageContextUserScript's publisher.
    /// Call when content blocking assets are reinstalled and a new script instance is created.
    func resubscribe() {
        Logger.aiChat.debug("[PageContext] Resubscribe called - cancelling existing subscription")
        stopObservingUpdates()
        resetExtractionState()
        startObservingUpdates()
    }

    func collectContext(for expectedURL: URL,
                        timeout: TimeInterval = 5,
                        isValid: @escaping @MainActor () -> Bool) async -> MultiTabAttachmentCollectionResult {
        guard !Task.isCancelled else { return .cancelled }
        guard isValid(), currentURLProvider()?.equals(expectedURL, by: .sameDocument) == true,
              let webView = webViewProvider() else { return .unavailable }
        guard !firePreventedIfNonAttachable(for: expectedURL, trigger: .userRequest) else { return .unavailable }

        let result: MultiTabAttachmentCollectionResult
        if isDocumentTab(expectedURL) {
            result = await collectDocumentContext(for: expectedURL, webView: webView, timeout: timeout)
        } else {
            result = await collectHTMLContext(for: expectedURL, webView: webView, timeout: timeout, isValid: isValid)
        }

        guard !Task.isCancelled else { return .cancelled }
        guard isValid(), webViewProvider() === webView,
              currentURLProvider()?.equals(expectedURL, by: .sameDocument) == true,
              isCurrentPageAttachable() else { return .unavailable }
        guard case .collected(let context) = result else { return result }
        guard context.attachable != false else { return .unavailable }
        guard context.hasAttachedPage else { return .empty }
        return .collected(enrichWithFavicon(context))
    }
}

// MARK: - Private Methods

private extension AIChatPageContextHandler {

    func collectDocumentContext(for expectedURL: URL,
                                webView: WKWebView,
                                timeout: TimeInterval) async -> MultiTabAttachmentCollectionResult {
        let results = PassthroughSubject<DocumentPageContextProvider.Result, Never>()
        let title = documentTitle(for: expectedURL, webView: webView)
        var documentCollectionTask: Task<Void, Never>?
        defer { documentCollectionTask?.cancel() }
        let outcome = await MultiTabAttachmentWaiter.firstValue(
            from: results.eraseToAnyPublisher(),
            timeout: timeout,
            afterSubscription: {
                documentCollectionTask = Task { @MainActor [makeDocumentContext] in
                    let document = await makeDocumentContext(webView, expectedURL, title)
                    guard !Task.isCancelled else { return }
                    results.send(document)
                }
            }
        )
        switch outcome {
        case .value(.document(let context)): return .collected(context)
        case .value(.tooLarge): return .tooLarge
        case .value(.unavailable), .finished: return .unavailable
        case .timedOut: return .timedOut
        case .cancelled: return .cancelled
        }
    }

    func collectHTMLContext(for expectedURL: URL,
                            webView: WKWebView,
                            timeout: TimeInterval,
                            isValid: @escaping @MainActor () -> Bool) async -> MultiTabAttachmentCollectionResult {
        let deadline = now() + timeout
        var blockingReason: MultiTabCollectionWaitTimeoutPixel.Reason?
        func waitTimedOut() -> MultiTabAttachmentCollectionResult {
            if let blockingReason {
                pixelHandler.fireTabAttachmentCollectionWaitTimedOut(reason: blockingReason)
            }
            return .timedOut
        }
        while isCollectingTabAttachment || extractionResolver.hasPendingCollections {
            guard !Task.isCancelled else { return .cancelled }
            blockingReason = MultiTabCollectionWaitTimeoutPixel.Reason(
                hasSourceCollection: extractionResolver.hasPendingCollections,
                hasCrossTabCollection: isCollectingTabAttachment)
            let remaining = deadline - now()
            guard remaining > 0 else { return waitTimedOut() }
            let availability = await MultiTabAttachmentWaiter.firstValue(
                from: collectionStateChanges.eraseToAnyPublisher(), timeout: remaining)
            switch availability {
            case .value: break
            case .timedOut: return waitTimedOut()
            case .cancelled: return .cancelled
            case .finished: return .unavailable
            }
        }
        guard !Task.isCancelled else { return .cancelled }
        guard isValid(), webViewProvider() === webView,
              currentURLProvider()?.equals(expectedURL, by: .sameDocument) == true,
              isCurrentPageAttachable(), let script = userScriptProvider() else { return .unavailable }
        let remaining = deadline - now()
        guard remaining > 0 else { return waitTimedOut() }

        // Only the one-shot subscriber should consume results collected for another tab.
        isCollectingTabAttachment = true
        stopObservingUpdates()
        defer { finishTabAttachmentCollection() }

        let results = script.collectionResultPublisher
            .receive(on: DispatchQueue.main)
            .filter { result in
                guard let context = result.pageContext else { return true }
                guard let url = URL(string: context.url) else { return false }
                return url.equals(expectedURL, by: .sameDocument)
            }
            .eraseToAnyPublisher()
        let outcome = await MultiTabAttachmentWaiter.firstValue(
            from: results,
            timeout: remaining,
            afterSubscription: {
                script.webView = webView
                script.collect()
            }
        )
        switch outcome {
        case .value(.collected(let context)): return .collected(context)
        case .value(.scriptError), .value(.decodeFailed): return .failed
        case .timedOut: return .timedOut
        case .cancelled: return .cancelled
        case .finished: return .unavailable
        }
    }

    func finishTabAttachmentCollection() {
        isCollectingTabAttachment = false
        if shouldObserveUpdates {
            startObservingUpdates()
        }
        let deferred = deferredContextCollections
        deferredContextCollections.removeAll()
        for collection in deferred where collection.url == currentURLProvider() {
            if !triggerContextCollection(trigger: collection.trigger) {
                contextSubject.send(nil)
            }
        }
        collectionStateChanges.send()
    }

    // MARK: - Extraction measurement

    var isExtractionMeasurementEnabled: Bool {
        attachabilityPolicyProvider() != nil
    }

    /// Fires `.prevented` for a non-attachable page; returns whether it did. Shared by the collection
    /// gate and the standalone sheet-open/navigation measurement.
    @discardableResult
    func firePreventedIfNonAttachable(for url: URL?, trigger: PageContextExtractionTrigger) -> Bool {
        // Local (file://) pages are never attachable — independent of the blocklist config.
        if let url, url.isFileURL {
            Logger.aiChat.debug("[PageContext] 🚫 gate: prevented attach (local file)")
            fireExtractionPixel(.prevented(PageContextExtractionOutcome.localFileCategory), trigger: trigger, latency: nil)
            return true
        }
        if let url, isDocumentTab(url) { return false }
        guard let policy = attachabilityPolicyProvider() else { return false }
        let verdict = policy.verdict(url: url, mimeType: url.flatMap { mimeTypeProvider($0) })
        guard !verdict.isAttachable else { return false }
        let reason = verdict.preventionReason ?? PageContextExtractionOutcome.internalPageCategory
        Logger.aiChat.debug("[PageContext] 🚫 gate: prevented attach (reason: \(reason))")
        fireExtractionPixel(.prevented(reason), trigger: trigger, latency: nil)
        return true
    }

    // MARK: - Document Context (PDF)

    /// Whether this tab's page goes to Duck.ai as document bytes rather than markdown.
    func isDocumentTab(_ url: URL) -> Bool {
        !url.isFileURL
            && DocumentPageContextProvider.isSupportedDocument(mimeType: mimeTypeProvider(url), url: url)
    }

    /// A document context with no bytes: the chip can name the tab, and the bytes follow once
    /// the user asks for them. Used for the signals-only collect while auto-attach is off.
    func publishDocumentMetadata(for url: URL) {
        let context = DocumentPageContextProvider.metadataContext(
            url: url,
            title: documentTitle(for: url),
            attachable: true,
            attached: false
        )
        Logger.aiChat.debug("[PageContext] Document metadata only (deferring bytes until attach)")
        publishContextUpdate(context)
    }

    func collectDocumentContext(for url: URL, trigger: PageContextExtractionTrigger) {
        guard let webView = webViewProvider() else {
            Logger.aiChat.debug("[PageContext] Document collect skipped - no web view available")
            fireExtractionPixel(.failure(.noWebView), trigger: trigger, latency: nil, contextType: .pdf)
            contextSubject.send(nil)
            return
        }

        let title = documentTitle(for: url, webView: webView)
        let startedAt = Date()
        documentReadInProgressSubject.send(true)
        Task { @MainActor [weak self] in
            guard let self else { return }
            defer { self.documentReadInProgressSubject.send(false) }
            let result = await self.makeDocumentContext(webView, url, title)
            let latency = PageContextExtractionLatencyBucket(seconds: Date().timeIntervalSince(startedAt))

            // The read is async: the tab may have navigated while it was in flight. Delivering now
            // would attach this document to whatever page the user is on instead.
            guard self.currentURLProvider() == url else {
                Logger.aiChat.debug("[PageContext] Navigated away while reading document - dropping")
                return
            }

            switch result {
            case .document(let context):
                Logger.aiChat.debug("[PageContext] Document attached")
                self.publishContextUpdate(context)
                self.fireExtractionPixel(.success, trigger: trigger, latency: latency, contextType: .pdf)
            case .tooLarge:
                Logger.aiChat.debug("[PageContext] Document over size ceiling - not attaching")
                self.fireExtractionPixel(.prevented(PageContextExtractionOutcome.documentTooLargeCategory), trigger: trigger, latency: latency)
                self.contextSubject.send(nil)
            case .unavailable:
                Logger.aiChat.debug("[PageContext] Document bytes unavailable")
                self.fireExtractionPixel(.failure(.documentUnavailable), trigger: trigger, latency: latency, contextType: .pdf)
                self.contextSubject.send(nil)
            }
        }
    }

    func documentTitle(for url: URL, webView: WKWebView? = nil) -> String {
        let webViewTitle = (webView ?? webViewProvider())?.title ?? ""
        return webViewTitle.isEmpty ? url.lastPathComponent : webViewTitle
    }

    /// On navigation to a new URL, drops stale pending collects so they can't mis-attribute the next page's result.
    func resetExtractionStateIfNavigated(to url: URL?) {
        guard url != lastCollectedURL else { return }
        resetExtractionState()
        lastCollectedURL = url
    }

    /// Drops any pending collect + navigation dedupe state. Called on clear/resubscribe so a stale
    /// entry can't pair with a later collect or emit a spurious timeout pixel.
    func resetExtractionState() {
        extractionResolver.reset()
        deferredContextCollections.removeAll()
        pendingCollectionTimeoutID = nil
        didReportExtractionForCurrentNavigation = false
        lastCollectedURL = nil
        documentReadInProgressSubject.send(false)
        collectionStateChanges.send()
    }

    /// No pending request => a duplicate or a collect we didn't initiate; skip.
    func fireExtractionOutcome(for result: PageContextCollectionResult) {
        guard let resolution = extractionResolver.resolve(result) else { return }
        fireExtractionPixel(resolution.outcome, trigger: resolution.trigger, latency: resolution.latency)
    }

    /// `contextType` defaults to markdown: every page that isn't a document tab goes over as markdown.
    /// Prevented outcomes ignore it - their `category` already names the page kind.
    func fireExtractionPixel(_ outcome: PageContextExtractionOutcome,
                             trigger: PageContextExtractionTrigger,
                             latency: PageContextExtractionLatencyBucket?,
                             contextType: PageContextType = .markdown) {
        if trigger == .userRequest, outcome != .success {
            userReadFailureSubject.send(outcome)
        }
        guard isExtractionMeasurementEnabled else { return }
        // Report only the first of a navigation's overlapping collects; .userRequest / .auto always report.
        if trigger == .navigation || trigger == .tabContent {
            guard !didReportExtractionForCurrentNavigation else { return }
            didReportExtractionForCurrentNavigation = true
        }
        Logger.aiChat.debug("[PageContext] 📊 extraction outcome: \(String(describing: outcome)) trigger: \(trigger.rawValue)")
        extractionPixelHandler.fire(outcome, trigger: trigger, latency: latency, contextType: contextType)
    }

    /// Older timers still report extraction outcomes, but must not clear a newer or completed attachment.
    func scheduleCollectionTimeout(id: UUID) {
        scheduleTimeout(Self.collectionTimeout) { [weak self] in
            guard let self else { return }
            defer { self.collectionStateChanges.send() }
            for resolution in self.extractionResolver.expireCollections(olderThan: Self.collectionTimeout) {
                self.fireExtractionPixel(resolution.outcome, trigger: resolution.trigger, latency: resolution.latency)
            }
            guard self.pendingCollectionTimeoutID == id else { return }
            self.pendingCollectionTimeoutID = nil
            self.contextSubject.send(nil)
        }
    }

    func startObservingUpdates() {
        shouldObserveUpdates = true
        guard !isCollectingTabAttachment else { return }
        guard updatesCancellable == nil else {
            Logger.aiChat.debug("[PageContext] startObservingUpdates skipped - already subscribed")
            return
        }
        guard let script = userScriptProvider() else {
            Logger.aiChat.debug("[PageContext] startObservingUpdates skipped - no script available")
            return
        }

        Logger.aiChat.debug("[PageContext] startObservingUpdates - subscribing to new script instance")
        let subscriptionID = UUID()
        updatesSubscriptionID = subscriptionID
        updatesCancellable = script.collectionResultPublisher
            .receive(on: DispatchQueue.main)
            .sink { [weak self] result in
                guard let self, self.updatesSubscriptionID == subscriptionID else { return }
                defer { self.collectionStateChanges.send() }

                self.pendingCollectionTimeoutID = nil
                self.fireExtractionOutcome(for: result)

                guard let pageContext = result.pageContext else {
                    Logger.aiChat.debug("[PageContext] Context collection failed (\(String(describing: result))) - publishing nil to subscribers")
                    self.contextSubject.send(nil)
                    return
                }

                guard !pageContext.isEmpty() else {
                    Logger.aiChat.debug("[PageContext] Context collection returned empty content - publishing nil to subscribers")
                    self.pixelHandler.firePageContextCollectionEmpty()
                    self.contextSubject.send(nil)
                    return
                }

                self.publishContextUpdate(pageContext)
            }
    }

    func stopObservingUpdates() {
        // A callback already scheduled on main must not outlive its subscription.
        updatesSubscriptionID = nil
        updatesCancellable?.cancel()
        updatesCancellable = nil
    }

    func publishContextUpdate(_ context: AIChatPageContextData) {
        Logger.aiChat.debug("[PageContext] Context received - title: \(context.title.prefix(50)), content: \(context.content.count) chars, truncated: \(context.truncated)")
        let enriched = self.enrichWithFavicon(context)
        let favicon = decodeFaviconImage(from: enriched.favicon)
        let pageContextWrapper = AIChatPageContext(contextData: enriched, favicon: favicon)
        contextSubject.send(pageContextWrapper)
    }

    func enrichWithFavicon(_ context: AIChatPageContextData) -> AIChatPageContextData {
        guard let url = URL(string: context.url) else {
            return context
        }

        guard let faviconBase64 = faviconProvider(url) else {
            return context
        }

        let favicon = AIChatPageContextData.PageContextFavicon(href: faviconBase64, rel: "icon")
        // Copy preserves every other field — including a document context's mimeType/data.
        return context.withFavicon([favicon])
    }

    func decodeFaviconImage(from favicons: [AIChatPageContextData.PageContextFavicon]) -> UIImage? {
        guard let favicon = favicons.first,
              favicon.href.hasPrefix("data:image"),
              let dataRange = favicon.href.range(of: "base64,"),
              let imageData = Data(base64Encoded: String(favicon.href[dataRange.upperBound...])) else {
            return nil
        }
        return UIImage(data: imageData)
    }
}
