//
//  ReaderModeController.swift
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
import Combine
import FeatureFlags_iOS
import PrivacyConfig
import ReaderMode
import UIKit
import WebKit

@MainActor
final class ReaderModeController {
    enum State {
        case unavailable
        case offered(ReaderArticle)
        case active(ReaderArticle)

        var isAvailable: Bool {
            if case .unavailable = self { return false }
            return true
        }

        var isActive: Bool {
            if case .active = self { return true }
            return false
        }
    }

    /// Whether Reader Mode can be used on the current document.
    enum Availability {
        case unavailable
        /// The page is eligible for sampling but no extraction has finished for it yet.
        case pending
        case available
    }

    struct Snapshot {
        let url: URL
        let html: String
    }

    private(set) var state: State = .unavailable {
        didSet { stateDidChange?() }
    }
    var stateDidChange: (() -> Void)?
    /// Called when an article is offered for the current document.
    var articleOffered: (() -> Void)?
    var isVisible = false {
        didSet { reconcileSampling() }
    }

    private(set) var readerNavigation = ReaderTabNavigation()
    private weak var exitNavigation: WKNavigation?
    private var isHistoryTraversal = false

    func consumeExitNavigation(_ navigation: WKNavigation?) -> Bool {
        guard let navigation, navigation === exitNavigation else { return false }
        exitNavigation = nil
        return true
    }

    private func suspendScripts(_ suspended: Bool) {
        (webView?.configuration.userContentController as? UserContentController)?.setReaderScriptsSuspended(suspended)
    }

    func prepareNavigation(_ action: WKNavigationAction) {
        isHistoryTraversal = action.navigationType == .backForward
        let isReaderLoad = action.navigationType == .other && action.request.url != nil && action.request.url == readerNavigation.requestURL
        suspendScripts(isReaderLoad)
    }

    func committed(_ navigation: WKNavigation?) -> Bool {
        guard let webView else { return false }
        if let navigation, navigation === readerNavigation.navigation {
            readerNavigation.didCommit(in: webView)
            return true
        }
        if readerNavigation.takeReaderEntry(in: webView), isHistoryTraversal {
            // WebKit can revive the simulated body from its page cache. Own the reload so
            // this commit and the live replacement are both excluded from visit capture.
            exitNavigation = webView.reload()
            return true
        }
        pageChanged()
        return false
    }

    func finishReaderLoad(_ navigation: WKNavigation?) -> Bool {
        guard let navigation, navigation === readerNavigation.navigation else { return false }
        suspendScripts(false)
        readerNavigation.finished()
        navigationFinished()
        return true
    }

    private let featureFlagger: FeatureFlagger
    private let capture: (WKWebView) async throws -> Snapshot?
    private let extract: (String, URL) async throws -> ReaderArticle?
    private weak var webView: WKWebView?
    private var generation = UUID()
    private var documentURL: URL?
    private var previousHTML: String?
    private var isNavigating = false
    private var hasCompletedExtraction = false
    private var isForeground: Bool
    private var isEnabled: Bool
    private var timer: Timer?
    private var samplingTask: Task<Void, Never>?
    private var cancellables = Set<AnyCancellable>()

    init(featureFlagger: FeatureFlagger = AppDependencyProvider.shared.featureFlagger,
         capture: @escaping (WKWebView) async throws -> Snapshot? = ReaderModeController.captureSnapshot,
         extract: @escaping (String, URL) async throws -> ReaderArticle? = { html, url in
             await Task.detached(priority: .userInitiated) { ReaderModeExtractor().article(fromHTML: html, url: url) }.value
         }) {
        self.featureFlagger = featureFlagger
        self.capture = capture
        self.extract = extract
        isForeground = UIApplication.shared.applicationState != .background
        isEnabled = featureFlagger.isFeatureOn(.readerMode)
        featureFlagger.updatesPublisher.receive(on: DispatchQueue.main).sink { [weak self] in
            self?.featureFlagChanged()
        }.store(in: &cancellables)
        NotificationCenter.default.publisher(for: UIApplication.didEnterBackgroundNotification).sink { [weak self] _ in
            self?.setForeground(false)
        }.store(in: &cancellables)
        NotificationCenter.default.publisher(for: UIApplication.willEnterForegroundNotification).sink { [weak self] _ in
            self?.setForeground(true)
        }.store(in: &cancellables)
    }

    deinit {
        timer?.invalidate()
        samplingTask?.cancel()
    }

    var availability: Availability {
        if state.isAvailable { return .available }
        return isEnabled && !hasCompletedExtraction && isWebPage ? .pending : .unavailable
    }

    func attach(webView: WKWebView) {
        detach()
        self.webView = webView
        documentURL = webView.url
        isNavigating = webView.isLoading
        reconcileSampling()
    }

    func detach() {
        suspendScripts(false)
        readerNavigation = ReaderTabNavigation()
        invalidateDocument()
        webView = nil
        documentURL = nil
        isNavigating = false
        reconcileSampling()
    }

    func navigationStarted() {
        isNavigating = true
        generation = UUID()
        reconcileSampling()
    }

    func processTerminated() {
        suspendScripts(false)
        readerNavigation = ReaderTabNavigation()
        invalidateDocument()
        isNavigating = true
        reconcileSampling()
    }

    func navigationFinished() {
        isNavigating = false
        reconcileSampling()
    }

    func pageChanged() {
        invalidateDocument()
        documentURL = webView?.url
        isNavigating = false
        reconcileSampling()
    }

    func urlChanged() {
        guard !isNavigating, Self.withoutFragment(webView?.url) != Self.withoutFragment(documentURL) else { return }
        pageChanged()
    }

    func setActive(_ active: Bool) {
        switch (active, state) {
        case (true, .offered(let article)):
            guard isEnabled, featureFlagger.isFeatureOn(.readerMode), !isNavigating else { return }
            guard let webView, readerNavigation.load(article, in: webView) else { return }
            suspendScripts(true)
            state = .active(article)
        case (false, .active):
            suspendScripts(false)
            exitNavigation = webView?.reload()
            isNavigating = exitNavigation != nil
            state = .unavailable
        default: return
        }
        reconcileSampling()
    }

    func setForeground(_ foreground: Bool) {
        isForeground = foreground
        reconcileSampling()
    }

    private func featureFlagChanged() {
        let enabled = featureFlagger.isFeatureOn(.readerMode)
        guard enabled != isEnabled else { return }
        if !enabled && state.isActive { setActive(false) }
        isEnabled = enabled
        invalidateDocument()
        reconcileSampling()
    }

    private func invalidateDocument() {
        generation = UUID()
        samplingTask?.cancel()
        previousHTML = nil
        hasCompletedExtraction = false
        state = .unavailable
    }

    private var isWebPage: Bool {
        ["http", "https"].contains(webView?.url?.scheme?.lowercased() ?? "")
    }

    private var canSample: Bool {
        isEnabled && featureFlagger.isFeatureOn(.readerMode) && isVisible && isForeground &&
        !isNavigating && !state.isAvailable && webView != nil
    }

    private func reconcileSampling() {
        guard canSample else {
            timer?.invalidate()
            timer = nil
            samplingTask?.cancel()
            return
        }
        if timer == nil {
            timer = Timer.scheduledTimer(withTimeInterval: 3, repeats: true) { [weak self] _ in
                Task { @MainActor [weak self] in self?.sampleIfNeeded() }
            }
        }
        sampleIfNeeded()
    }

    func sampleIfNeeded() {
        guard canSample, samplingTask == nil, let webView, isWebPage else { return }
        let generation = generation
        samplingTask = Task { [weak self, weak webView] in
            guard let self else { return }
            defer { self.samplingTask = nil }
            guard let webView, isCurrent(generation, webView: webView) else { return }
            do {
                let capturedSnapshot = try await capture(webView)
                guard isCurrent(generation, webView: webView) else { return }
                guard let snapshot = capturedSnapshot, snapshot.html.utf8.count <= 1_048_576 else {
                    // The page is too large or has no document, so it will not offer an article until it changes.
                    hasCompletedExtraction = true
                    return
                }
                guard Self.withoutFragment(snapshot.url) == Self.withoutFragment(webView.url),
                      snapshot.html != previousHTML else { return }
                let article = try await extract(snapshot.html, snapshot.url)
                guard isCurrent(generation, webView: webView),
                      Self.withoutFragment(snapshot.url) == Self.withoutFragment(webView.url) else { return }
                previousHTML = snapshot.html
                hasCompletedExtraction = true
                state = article.map(State.offered) ?? .unavailable
                reconcileSampling()
                if article != nil { articleOffered?() }
            } catch {
            }
        }
    }

    private func isCurrent(_ generation: UUID, webView: WKWebView) -> Bool {
        !Task.isCancelled && self.generation == generation && self.webView === webView && canSample
    }

    private static func withoutFragment(_ url: URL?) -> URL? {
        guard let url, var components = URLComponents(url: url, resolvingAgainstBaseURL: true) else { return url }
        components.fragment = nil
        return components.url
    }

    private static func captureSnapshot(_ webView: WKWebView) async throws -> Snapshot? {
        let result = try await webView.callAsyncJavaScript("""
            if (!document.documentElement || !document.body || document.getElementsByTagName('*').length > 50000) return null;
            const clone = document.documentElement.cloneNode(true);
            const liveElements = Array.from(document.body.getElementsByTagName('*'));
            const copies = Array.from(clone.querySelector('body').getElementsByTagName('*'));
            // Hidden elements, such as a cookie banner hidden by CSS, are not part of what the reader should judge or show.
            if (liveElements.length <= 10000 && liveElements.length === copies.length) {
                const invisibleContainers = ['SCRIPT', 'STYLE', 'NOSCRIPT', 'TEMPLATE'];
                liveElements.forEach((element, index) => {
                    if (!invisibleContainers.includes(element.tagName) && getComputedStyle(element).display === 'none') {
                        copies[index].remove();
                    }
                });
            }
            const html = clone.outerHTML;
            if (html.length > 1048576) return null;
            return { url: location.href, html: html };
            """, arguments: [:], in: nil, contentWorld: .defaultClient)
        guard let result = result as? [String: String], let html = result["html"],
              let value = result["url"], let url = URL(string: value) else { return nil }
        return Snapshot(url: url, html: html)
    }
}

/// Replaces the current document at its exact URL. No Reader URL or article is saved in tab state.
@MainActor
final class ReaderTabNavigation {
    private(set) var navigation: WKNavigation?
    private(set) var requestURL: URL?
    private var documentID: String?
    private var readerEntries = Set<WKBackForwardListItem>()

    func takeReaderEntry(in webView: WKWebView) -> Bool {
        guard let item = webView.backForwardList.currentItem else { return false }
        return readerEntries.remove(item) != nil
    }

    func load(_ article: ReaderArticle, in webView: WKWebView) -> Bool {
        guard navigation == nil, let url = webView.url else { return false }
        let id = UUID().uuidString
        let html = ReaderDocument.html(for: article, theme: .designSystem)
            .replacingOccurrences(of: "<html>", with: "<html data-reader-document=\"\(id)\">")
        requestURL = url
        documentID = id
        navigation = webView.loadSimulatedRequest(URLRequest(url: url), responseHTML: html)
        return true
    }

    /// Keep the native history item identity so same-URL live entries remain distinguishable.
    func didCommit(in webView: WKWebView) {
        let list = webView.backForwardList
        readerEntries.formIntersection(list.backList + list.forwardList)
        if let item = list.currentItem { readerEntries.insert(item) }
        guard let documentID else { return }
        webView.callAsyncJavaScript("""
            if (document.readyState === 'loading') {
                await new Promise(resolve => document.addEventListener('DOMContentLoaded', resolve, { once: true }));
            }
            const root = document.documentElement;
            if (root?.dataset.readerDocument !== id) return;
            window.addEventListener('pagehide', () => { root.hidden = true; }, { once: true });
            document.addEventListener('click', event => {
                const link = event.target.closest?.('a[href]');
                if (!link || !link.hash || link.origin !== location.origin ||
                    link.pathname !== location.pathname || link.search !== location.search) return;
                event.preventDefault();
                const target = document.getElementById(decodeURIComponent(link.hash.slice(1)));
                target?.scrollIntoView();
            });
            """, arguments: ["id": documentID], in: nil, in: .defaultClient, completionHandler: nil)
    }

    func finished() {
        navigation = nil
        requestURL = nil
        documentID = nil
    }
}
