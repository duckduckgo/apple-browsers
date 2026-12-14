//
//  ReaderModeTabController.swift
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

import UIKit
import SwiftUI
import WebKit
import FeatureFlags_iOS
import WebPageTranslation

/// Reader for one tab: whether its page is readable, the Reader page over it, and the offer banner.
@MainActor
final class ReaderModeTabController {

    enum ExitReason {
        /// The Reader button, Hide Reader Mode, the Aa sheet's close or View Original Page. Can show the tip.
        case user
        /// Opening another page. Never shows the tip.
        case navigation
    }

    private weak var tab: TabViewController?
    private let settings = ReaderModeSettings.shared

    private(set) var state: ReaderPageState = .unavailable {
        didSet {
            guard state != oldValue, let tab else { return }
            tab.delegate?.tabDidChangeReaderModeState(tab)
        }
    }

    private var pageURL: URL?
    private var checkTask: Task<Void, Never>?
    private var readerViewController: ReaderModeViewController?
    private var scrollObservation: NSKeyValueObservation?
    private var offerHost: UIHostingController<ReaderModeOfferView>?
    private var offerTimer: DispatchWorkItem?
    private var offerNextToBar: NSLayoutConstraint?
    private weak var offerAddressBar: UIView?

    init(tab: TabViewController) {
        self.tab = tab
    }

    var isEnabled: Bool { tab?.featureFlagger.isFeatureOn(.readerMode) == true }

    var isTranslating: Bool { tab?.pageTranslationState == .translating }

    var appearance: ReaderAppearance {
        let appIsDark = tab?.traitCollection.userInterfaceStyle == .dark
        return settings.resolvedAppearance(appIsDark: appIsDark)
    }

    // MARK: Page lifecycle

    /// After a page finishes loading without an error, check it cheaply.
    func pageDidFinishLoading() {
        guard isEnabled, let webView = tab?.webView, let url = webView.url, ["http", "https"].contains(url.scheme) else { return }
        if pageURL.map({ !Self.isSamePage($0, url) }) ?? false {
            pageDidChange()
        }
        guard state == .unavailable else { return }
        pageURL = url
        checkTask?.cancel()
        checkTask = Task { [weak self, weak webView] in
            guard let webView else { return }
            let isReadable = await ReaderModeExtractor.isReadable(in: webView)
            guard let self, !Task.isCancelled, let current = webView.url, Self.isSamePage(current, url), self.state == .unavailable else { return }
            if isReadable {
                self.state = .readable
                self.observeScrollForOffer()
            }
        }
    }

    /// A new main-frame page committed, or the URL moved to another page: readability ends, and so does Reader.
    func pageDidChange() {
        checkTask?.cancel()
        scrollObservation = nil
        dismissOffer(unused: false)
        if state.isReading {
            close(reason: .navigation)
        }
        pageURL = nil
        state = .unavailable
    }

    /// Same-document navigations (pushState) count as leaving the page when the path changes.
    func urlDidChange(to url: URL) {
        guard let pageURL, !Self.isSamePage(pageURL, url) else { return }
        pageDidChange()
        // Single-page apps never send didFinish; check once the new content has had a moment to render.
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in
            self?.pageDidFinishLoading()
        }
    }

    private static func isSamePage(_ lhs: URL, _ rhs: URL) -> Bool {
        var left = URLComponents(url: lhs, resolvingAgainstBaseURL: false)
        var right = URLComponents(url: rhs, resolvingAgainstBaseURL: false)
        left?.fragment = nil
        right?.fragment = nil
        return left?.url == right?.url
    }

    // MARK: Opening and leaving

    func toggle() {
        if state.isReading {
            close(reason: .user)
        } else {
            open()
        }
    }

    func open() {
        guard state == .readable, !isTranslating, let tab, let webView = tab.webView else { return }
        dismissOffer(unused: false)
        Task { [weak self] in
            guard let article = await ReaderModeExtractor.article(in: webView) else { return }
            guard let self, self.state == .readable else { return }
            self.present(article, in: tab)
        }
    }

    private func present(_ article: ReaderArticle, in tab: TabViewController) {
        let reader = ReaderModeViewController(article: article, appearance: appearance)
        reader.onViewOriginal = { [weak self] in self?.close(reason: .user) }
        reader.onOpenLink = { [weak tab] url in tab?.load(url: url) }
        tab.addChild(reader)
        reader.view.frame = tab.webViewContainer.bounds
        reader.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        tab.webViewContainer.addSubview(reader.view)
        reader.didMove(toParent: tab)
        reader.scrollView.contentInset = tab.webView.scrollView.contentInset
        reader.scrollView.verticalScrollIndicatorInsets = tab.webView.scrollView.verticalScrollIndicatorInsets
        // Held invisible until the page draws, then faded in; the chrome switches at once so the tap feels answered.
        reader.view.alpha = 0
        reader.onLoaded = { [weak reader] in
            reader?.animateIn()
            if let reader { UIAccessibility.post(notification: .screenChanged, argument: reader.view) }
        }
        readerViewController = reader
        settings.openCount += 1
        // Opening Reader by any route retires the offer.
        settings.offerShown = true
        scrollObservation = nil
        state = .reading(article)
    }

    func close(reason: ExitReason) {
        guard state.isReading, let reader = readerViewController else { return }
        reader.willMove(toParent: nil)
        reader.view.removeFromSuperview()
        reader.removeFromParent()
        readerViewController = nil
        state = .readable
        if reason == .user, let tab {
            tab.delegate?.tabDidRequestReaderModeTip(tab)
        }
    }

    func apply(_ appearance: ReaderAppearance) {
        settings.appearance = appearance
        readerViewController?.apply(appearance)
        if let tab { tab.delegate?.tabDidChangeReaderModeState(tab) }
    }

    func translationStateDidChange() {
        guard let tab else { return }
        tab.delegate?.tabDidChangeReaderModeState(tab)
    }

    // MARK: Offer banner

    private func observeScrollForOffer() {
        guard !settings.offerShown, let scrollView = tab?.webView.scrollView else { return }
        scrollObservation = scrollView.observe(\.contentOffset, options: [.new]) { [weak self] scrollView, _ in
            let distance = scrollView.contentOffset.y + scrollView.adjustedContentInset.top
            guard distance > ReaderModeConstants.offerScrollThreshold else { return }
            MainActor.assumeIsolated { self?.showOfferIfAllowed() }
        }
    }

    private func showOfferIfAllowed() {
        // Translations' banner and a running translation come first; the next scroll tries again.
        guard state == .readable, !settings.offerShown, offerHost == nil, !isTranslating,
              let tab, tab.view.window != nil, !tab.isTranslationBannerShowing,
              tab.delegate?.tabIsShowingOtherPrompt(tab) != true,
              let addressBar = tab.chromeDelegate?.addressBarChromeView, addressBar.window === tab.view.window else { return }
        settings.offerShown = true
        scrollObservation = nil

        let host = UIHostingController(rootView: ReaderModeOfferView { [weak self] in self?.open() })
        host.view.backgroundColor = .clear
        host.view.translatesAutoresizingMaskIntoConstraints = false
        tab.addChild(host)
        tab.view.addSubview(host.view)
        host.didMove(toParent: tab)
        // Same geometry as Translations' banner: next to where the bar is drawn, never outside the window's safe area.
        let isBarAtBottom = tab.appSettings.currentAddressBarPosition == .bottom
        let nextToBar = isBarAtBottom
            ? host.view.bottomAnchor.constraint(equalTo: tab.view.topAnchor)
            : host.view.topAnchor.constraint(equalTo: tab.view.topAnchor)
        nextToBar.priority = .defaultHigh
        let screenSafeArea = (tab.view.window ?? tab.view).safeAreaLayoutGuide
        // Once the bar scrolls away, clear of whatever chrome is left (the floating address pill).
        let chromeInsets = tab.chromeDelegate?.floatingWebViewObscuredInsets(for: 0) ?? .zero
        NSLayoutConstraint.activate([
            isBarAtBottom
                ? host.view.bottomAnchor.constraint(lessThanOrEqualTo: tab.view.bottomAnchor, constant: -(chromeInsets.bottom + 8))
                : host.view.topAnchor.constraint(greaterThanOrEqualTo: tab.view.topAnchor, constant: chromeInsets.top + 4),
            host.view.leadingAnchor.constraint(equalTo: tab.view.leadingAnchor),
            host.view.trailingAnchor.constraint(equalTo: tab.view.trailingAnchor),
            nextToBar,
            isBarAtBottom
                ? host.view.bottomAnchor.constraint(lessThanOrEqualTo: screenSafeArea.bottomAnchor, constant: -8)
                : host.view.topAnchor.constraint(greaterThanOrEqualTo: screenSafeArea.topAnchor, constant: 4)
        ])
        offerHost = host
        offerNextToBar = nextToBar
        offerAddressBar = addressBar
        followAddressBar()

        host.view.alpha = 0
        host.view.transform = CGAffineTransform(translationX: 0, y: isBarAtBottom ? 12 : -12)
        UIView.animate(withDuration: UIAccessibility.isReduceMotionEnabled ? 0 : 0.25) {
            host.view.alpha = 1
            host.view.transform = .identity
        }
        let timer = DispatchWorkItem { [weak self] in self?.dismissOffer(unused: true) }
        offerTimer = timer
        DispatchQueue.main.asyncAfter(deadline: .now() + ReaderModeConstants.offerDuration, execute: timer)
    }

    /// Called as the chrome hides and shows; the bar moves by transform, which Auto Layout doesn't see.
    func followAddressBar() {
        guard let constraint = offerNextToBar, let addressBar = offerAddressBar, let tab else { return }
        let barFrame = addressBar.convert(addressBar.bounds, to: tab.view)
        constraint.constant = tab.appSettings.currentAddressBarPosition == .bottom ? barFrame.minY - 8 : barFrame.maxY + 4
    }

    private func dismissOffer(unused: Bool) {
        offerTimer?.cancel()
        offerTimer = nil
        guard let host = offerHost else { return }
        offerHost = nil
        UIView.animate(withDuration: 0.2, animations: { host.view.alpha = 0 }, completion: { _ in
            host.willMove(toParent: nil)
            host.view.removeFromSuperview()
            host.removeFromParent()
        })
        if unused, let tab {
            tab.delegate?.tabDidRequestReaderModeTip(tab)
        }
    }
}
