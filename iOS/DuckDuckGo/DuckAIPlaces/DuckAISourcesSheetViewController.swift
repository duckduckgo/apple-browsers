//
//  DuckAISourcesSheetViewController.swift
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

import Core
import DesignResourcesKit
import DesignResourcesKitIcons
import FoundationExtensions
import UIKit
import WebKit

/// A page opened from a chat, kept beside the chat instead of becoming a tab.
struct DuckAIParkedPage: Equatable {
    let url: URL
    let title: String
}

/// A small browser over the chat: links from Duck.ai open here with their own page pills.
final class DuckAISourcesSheetViewController: UIViewController {

    private enum Metrics {
        static let barHeight: CGFloat = 52
        static let pillHeight: CGFloat = 32
        static let sideInset: CGFloat = 12
        static let pillInset: CGFloat = 16
    }

    /// The pages kept beside the chat, and those closed all at once (offered for Undo).
    var onFinish: ((_ kept: [DuckAIParkedPage], _ closed: [DuckAIParkedPage]) -> Void)?
    var onOpenInBrowser: ((URL) -> Void)?

    private final class Page {
        let webView: WKWebView
        var observations: [NSKeyValueObservation] = []
        init(webView: WKWebView) { self.webView = webView }

        var parked: DuckAIParkedPage? {
            guard let url = webView.url else { return nil }
            let title = webView.title?.isEmpty == false ? webView.title! : (url.host?.droppingWwwPrefix() ?? url.absoluteString)
            return DuckAIParkedPage(url: url, title: title)
        }
    }

    private var pages: [Page] = []
    private var selectedIndex = 0
    private var hasFinished = false

    private let topBar = UIView()
    private let pillsScroll = UIScrollView()
    private let pillsStack = UIStackView()
    private let pageContainer = UIView()
    private let loadingBar = UIProgressView(progressViewStyle: .bar)
    private let bottomBar = UIView()
    private let backButton = UIButton(type: .system)
    private let forwardButton = UIButton(type: .system)
    private let reloadButton = UIButton(type: .system)
    private let openInBrowserButton = UIButton(type: .system)

    init(pages urls: [URL], selecting url: URL? = nil) {
        super.init(nibName: nil, bundle: nil)
        urls.forEach { appendPage($0) }
        if let url, let index = urls.firstIndex(of: url) { selectedIndex = index }
        modalPresentationStyle = .pageSheet
        sheetPresentationController?.detents = [.large()]
        sheetPresentationController?.prefersGrabberVisible = true
        sheetPresentationController?.preferredCornerRadius = 24
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = UIColor(designSystemColor: .surface)
        presentationController?.delegate = self
        buildTopBar()
        buildBottomBar()
        buildPageContainer()
        view.bringSubviewToFront(bottomBar)
        showSelectedPage()
    }

    /// Adds a link from the chat as a new page pill and shows it.
    func open(_ url: URL) {
        appendPage(url)
        selectedIndex = pages.count - 1
        guard isViewLoaded else { return }
        showSelectedPage()
    }

    // MARK: Pages

    private func appendPage(_ url: URL) {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .default()
        let webView = WKWebView(frame: .zero, configuration: configuration)
        webView.allowsBackForwardNavigationGestures = true
        webView.translatesAutoresizingMaskIntoConstraints = false
        let page = Page(webView: webView)
        page.observations = [
            webView.observe(\.title) { [weak self] _, _ in self?.refreshChrome() },
            webView.observe(\.canGoBack) { [weak self] _, _ in self?.refreshChrome() },
            webView.observe(\.canGoForward) { [weak self] _, _ in self?.refreshChrome() },
            webView.observe(\.url) { [weak self] _, _ in self?.refreshChrome() },
            webView.observe(\.estimatedProgress) { [weak self] _, _ in self?.refreshLoadingBar() },
            webView.observe(\.isLoading) { [weak self] _, _ in self?.refreshLoadingBar() },
        ]
        webView.load(URLRequest(url: url))
        pages.append(page)
    }

    private var selectedPage: Page? {
        pages.indices.contains(selectedIndex) ? pages[selectedIndex] : nil
    }

    private func showSelectedPage() {
        pageContainer.subviews.forEach { $0.removeFromSuperview() }
        if let webView = selectedPage?.webView {
            pageContainer.addSubview(webView)
            NSLayoutConstraint.activate([
                webView.topAnchor.constraint(equalTo: pageContainer.topAnchor),
                webView.bottomAnchor.constraint(equalTo: pageContainer.bottomAnchor),
                webView.leadingAnchor.constraint(equalTo: pageContainer.leadingAnchor),
                webView.trailingAnchor.constraint(equalTo: pageContainer.trailingAnchor),
            ])
        }
        refreshChrome()
    }

    private func select(_ index: Int) {
        guard index != selectedIndex, pages.indices.contains(index) else { return }
        selectedIndex = index
        UIView.transition(with: pageContainer, duration: 0.2, options: .transitionCrossDissolve) {
            self.showSelectedPage()
        }
    }

    private func closePage(at index: Int) {
        guard pages.indices.contains(index) else { return }
        pages.remove(at: index)
        guard !pages.isEmpty else {
            finish(keeping: [])
            return
        }
        selectedIndex = min(selectedIndex, pages.count - 1)
        showSelectedPage()
    }

    // MARK: Chrome

    private func buildTopBar() {
        topBar.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(topBar)

        let closeButton = makeIconButton(DesignSystemImages.Glyphs.Size24.close, label: "Close") { [weak self] in
            self?.finish(keeping: self?.parkedPages ?? [])
        }
        let menuButton = makeIconButton(DesignSystemImages.Glyphs.Size24.menuDotsHorizontal, label: "More", action: nil)
        menuButton.menu = UIMenu(children: [
            UIAction(title: "Close and Keep Pages", image: DesignSystemImages.Glyphs.Size16.close) { [weak self] _ in
                self?.finish(keeping: self?.parkedPages ?? [])
            },
            UIAction(title: "Close All Pages", image: DesignSystemImages.Glyphs.Size16.trash, attributes: .destructive) { [weak self] _ in
                self?.finish(keeping: [], closing: self?.parkedPages ?? [])
            },
        ])
        menuButton.showsMenuAsPrimaryAction = true

        pillsScroll.translatesAutoresizingMaskIntoConstraints = false
        pillsScroll.showsHorizontalScrollIndicator = false
        pillsStack.axis = .horizontal
        pillsStack.spacing = 6
        pillsStack.translatesAutoresizingMaskIntoConstraints = false
        pillsScroll.addSubview(pillsStack)

        [closeButton, pillsScroll, menuButton].forEach(topBar.addSubview)
        NSLayoutConstraint.activate([
            topBar.topAnchor.constraint(equalTo: view.topAnchor, constant: 12),
            topBar.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            topBar.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            topBar.heightAnchor.constraint(equalToConstant: Metrics.barHeight),
            closeButton.leadingAnchor.constraint(equalTo: topBar.leadingAnchor, constant: Metrics.sideInset),
            closeButton.centerYAnchor.constraint(equalTo: topBar.centerYAnchor),
            menuButton.trailingAnchor.constraint(equalTo: topBar.trailingAnchor, constant: -Metrics.sideInset),
            menuButton.centerYAnchor.constraint(equalTo: topBar.centerYAnchor),
            pillsScroll.leadingAnchor.constraint(equalTo: closeButton.trailingAnchor, constant: 4),
            pillsScroll.trailingAnchor.constraint(equalTo: menuButton.leadingAnchor, constant: -4),
            pillsScroll.topAnchor.constraint(equalTo: topBar.topAnchor),
            pillsScroll.bottomAnchor.constraint(equalTo: topBar.bottomAnchor),
            pillsStack.leadingAnchor.constraint(equalTo: pillsScroll.contentLayoutGuide.leadingAnchor, constant: 4),
            pillsStack.trailingAnchor.constraint(equalTo: pillsScroll.contentLayoutGuide.trailingAnchor, constant: -4),
            pillsStack.centerYAnchor.constraint(equalTo: pillsScroll.centerYAnchor),
            pillsStack.heightAnchor.constraint(equalToConstant: Metrics.pillHeight),
        ])
    }

    /// A floating glass pill over the page, as the browser's own toolbar floats.
    private func buildBottomBar() {
        bottomBar.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(bottomBar)
        let background = makePillBackground()
        background.translatesAutoresizingMaskIntoConstraints = false
        bottomBar.addSubview(background)

        configureIconButton(backButton, DesignSystemImages.Glyphs.Size24.arrowLeft, label: "Back") { [weak self] in
            self?.selectedPage?.webView.goBack()
        }
        configureIconButton(forwardButton, DesignSystemImages.Glyphs.Size24.arrowRight, label: "Forward") { [weak self] in
            self?.selectedPage?.webView.goForward()
        }
        configureIconButton(reloadButton, DesignSystemImages.Glyphs.Size24.reload, label: "Reload") { [weak self] in
            self?.selectedPage?.webView.reload()
        }
        configureIconButton(openInBrowserButton, DesignSystemImages.Glyphs.Size24.openIn, label: "Open in Browser") { [weak self] in
            self?.openSelectedInBrowser()
        }

        let buttons = UIStackView(arrangedSubviews: [backButton, forwardButton, reloadButton, openInBrowserButton])
        buttons.distribution = .equalSpacing
        buttons.alignment = .center
        buttons.translatesAutoresizingMaskIntoConstraints = false
        bottomBar.addSubview(buttons)

        NSLayoutConstraint.activate([
            bottomBar.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: Metrics.pillInset),
            bottomBar.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -Metrics.pillInset),
            bottomBar.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor, constant: -4),
            bottomBar.heightAnchor.constraint(equalToConstant: Metrics.barHeight),
            background.topAnchor.constraint(equalTo: bottomBar.topAnchor),
            background.bottomAnchor.constraint(equalTo: bottomBar.bottomAnchor),
            background.leadingAnchor.constraint(equalTo: bottomBar.leadingAnchor),
            background.trailingAnchor.constraint(equalTo: bottomBar.trailingAnchor),
            buttons.leadingAnchor.constraint(equalTo: bottomBar.leadingAnchor, constant: 20),
            buttons.trailingAnchor.constraint(equalTo: bottomBar.trailingAnchor, constant: -20),
            buttons.centerYAnchor.constraint(equalTo: bottomBar.centerYAnchor),
        ])
    }

    private func makePillBackground() -> UIView {
        if #available(iOS 26, *) {
            let glass = UIVisualEffectView(effect: UIGlassEffect(style: .regular))
            glass.cornerConfiguration = .capsule()
            return glass
        }
        let blur = UIVisualEffectView(effect: UIBlurEffect(style: .systemThickMaterial))
        blur.layer.cornerRadius = Metrics.barHeight / 2
        blur.layer.cornerCurve = .continuous
        blur.clipsToBounds = true
        return blur
    }

    private func buildPageContainer() {
        pageContainer.translatesAutoresizingMaskIntoConstraints = false
        pageContainer.clipsToBounds = true
        view.addSubview(pageContainer)
        NSLayoutConstraint.activate([
            pageContainer.topAnchor.constraint(equalTo: topBar.bottomAnchor),
            pageContainer.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            pageContainer.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            pageContainer.trailingAnchor.constraint(equalTo: view.trailingAnchor),
        ])
        loadingBar.translatesAutoresizingMaskIntoConstraints = false
        loadingBar.progressTintColor = UIColor(designSystemColor: .accentPrimary)
        loadingBar.trackTintColor = .clear
        view.addSubview(loadingBar)
        NSLayoutConstraint.activate([
            loadingBar.topAnchor.constraint(equalTo: pageContainer.topAnchor),
            loadingBar.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            loadingBar.trailingAnchor.constraint(equalTo: view.trailingAnchor),
        ])
    }

    private func refreshLoadingBar() {
        guard isViewLoaded, let webView = selectedPage?.webView else { return }
        let isLoading = webView.isLoading
        loadingBar.setProgress(Float(max(webView.estimatedProgress, 0.1)), animated: isLoading)
        UIView.animate(withDuration: 0.2) { self.loadingBar.alpha = isLoading ? 1 : 0 }
    }

    private func refreshChrome() {
        guard isViewLoaded else { return }
        let webView = selectedPage?.webView
        backButton.isEnabled = webView?.canGoBack == true
        forwardButton.isEnabled = webView?.canGoForward == true
        rebuildPills()
        refreshLoadingBar()
    }

    private func rebuildPills() {
        pillsStack.arrangedSubviews.forEach { $0.removeFromSuperview() }
        for (index, page) in pages.enumerated() {
            pillsStack.addArrangedSubview(makePagePill(for: page, at: index))
        }
    }

    private func makePagePill(for page: Page, at index: Int) -> UIButton {
        let isSelected = index == selectedIndex
        var config = UIButton.Configuration.filled()
        config.cornerStyle = .capsule
        config.baseBackgroundColor = isSelected
            ? UIColor(designSystemColor: .controlsFillPrimary)
            : .clear
        config.baseForegroundColor = UIColor(designSystemColor: isSelected ? .textPrimary : .textSecondary)
        let title = page.parked?.title ?? page.webView.url?.host ?? "Loading…"
        config.attributedTitle = AttributedString(title, attributes: AttributeContainer([.font: UIFont.daxFootnoteSemibold()]))
        config.titleLineBreakMode = .byTruncatingTail
        config.contentInsets = NSDirectionalEdgeInsets(top: 6, leading: 8, bottom: 6, trailing: 12)
        config.image = pillFavicon(for: page)
        config.imagePadding = 6
        let button = UIButton(configuration: config)
        button.widthAnchor.constraint(lessThanOrEqualToConstant: 160).isActive = true
        button.addAction(UIAction { [weak self] _ in self?.select(index) }, for: .touchUpInside)
        button.menu = UIMenu(children: [
            UIAction(title: "Close Page", image: DesignSystemImages.Glyphs.Size16.close, attributes: .destructive) { [weak self] _ in
                self?.closePage(at: index)
            },
        ])
        return button
    }

    private func pillFavicon(for page: Page) -> UIImage? {
        let host = page.webView.url?.host
        guard let image = FaviconsHelper.loadFaviconSync(forDomain: host, usingCache: .tabs, useFakeFavicon: true).image else { return nil }
        let size = CGSize(width: 16, height: 16)
        return UIGraphicsImageRenderer(size: size).image { _ in
            UIBezierPath(roundedRect: CGRect(origin: .zero, size: size), cornerRadius: 4).addClip()
            image.draw(in: CGRect(origin: .zero, size: size))
        }.withRenderingMode(.alwaysOriginal)
    }

    private func makeIconButton(_ image: UIImage, label: String, action: (() -> Void)?) -> UIButton {
        let button = UIButton(type: .system)
        configureIconButton(button, image, label: label, action: action)
        return button
    }

    private func configureIconButton(_ button: UIButton, _ image: UIImage, label: String, action: (() -> Void)?) {
        button.setImage(image.withRenderingMode(.alwaysTemplate), for: .normal)
        button.tintColor = UIColor(designSystemColor: .icons)
        button.accessibilityLabel = label
        button.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            button.widthAnchor.constraint(equalToConstant: 44),
            button.heightAnchor.constraint(equalToConstant: 44),
        ])
        if let action {
            button.addAction(UIAction { _ in action() }, for: .touchUpInside)
        }
    }

    // MARK: Leaving

    private var parkedPages: [DuckAIParkedPage] {
        pages.compactMap(\.parked)
    }

    private func openSelectedInBrowser() {
        guard let url = selectedPage?.webView.url else { return }
        closePage(at: selectedIndex)
        let kept = parkedPages
        hasFinished = true
        dismiss(animated: true) { [onFinish, onOpenInBrowser] in
            onFinish?(kept, [])
            onOpenInBrowser?(url)
        }
    }

    private func finish(keeping kept: [DuckAIParkedPage], closing closed: [DuckAIParkedPage] = []) {
        guard !hasFinished else { return }
        hasFinished = true
        dismiss(animated: true) { [onFinish] in onFinish?(kept, closed) }
    }
}

extension DuckAISourcesSheetViewController: UIAdaptivePresentationControllerDelegate {

    /// Swiping the sheet away keeps the pages, like closing it.
    func presentationControllerDidDismiss(_ presentationController: UIPresentationController) {
        guard !hasFinished else { return }
        hasFinished = true
        onFinish?(parkedPages, [])
    }
}
