//
//  ReaderModeViewController.swift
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
import WebKit
import DesignResourcesKit

/// The Reader page, laid over the tab's web view so the page keeps its place underneath.
final class ReaderModeViewController: UIViewController, WKNavigationDelegate {

    private static let exitURL = URL(string: "about:reader-view-original")!

    let article: ReaderArticle
    var onViewOriginal: (() -> Void)?
    var onOpenLink: ((URL) -> Void)?
    /// Called once the Reader page has drawn, so it never shows blank.
    var onLoaded: (() -> Void)?

    // One store for every Reader page: a new store per page costs a web process start.
    private static let dataStore = WKWebsiteDataStore.nonPersistent()

    private var appearance: ReaderAppearance
    private var hasLoaded = false
    private lazy var webView: WKWebView = {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = Self.dataStore
        configuration.defaultWebpagePreferences.allowsContentJavaScript = false
        let webView = WKWebView(frame: .zero, configuration: configuration)
        webView.navigationDelegate = self
        webView.isOpaque = false
        webView.scrollView.contentInsetAdjustmentBehavior = .automatic
        webView.accessibilityIdentifier = "ReaderMode.page"
        return webView
    }()

    init(article: ReaderArticle, appearance: ReaderAppearance) {
        self.article = article
        self.appearance = appearance
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.addSubview(webView)
        webView.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            webView.topAnchor.constraint(equalTo: view.topAnchor),
            webView.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            webView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            webView.trailingAnchor.constraint(equalTo: view.trailingAnchor)
        ])
        applyBackground()
        webView.loadHTMLString(ReaderModeDocument.html(for: article, appearance: appearance), baseURL: article.url)
    }

    var scrollView: UIScrollView { webView.scrollView }

    /// Fades in and rises 8pt; no motion with Reduce Motion.
    func animateIn() {
        guard !UIAccessibility.isReduceMotionEnabled else {
            view.alpha = 1
            return
        }
        view.alpha = 0
        view.transform = CGAffineTransform(translationX: 0, y: ReaderModeConstants.openingRise)
        UIView.animate(withDuration: ReaderModeConstants.openingDuration, delay: 0, options: .curveEaseOut) {
            self.view.alpha = 1
            self.view.transform = .identity
        }
    }

    func apply(_ appearance: ReaderAppearance) {
        self.appearance = appearance
        applyBackground()
        guard hasLoaded else { return }
        let script = ReaderModeDocument.applyScript(for: appearance)
        webView.evaluateJavaScript(script)
    }

    private func applyBackground() {
        let style: UIUserInterfaceStyle = appearance.theme == .dark ? .dark : .light
        view.overrideUserInterfaceStyle = style
        view.backgroundColor = UIColor(designSystemColor: .surface)
    }

    // MARK: WKNavigationDelegate

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        hasLoaded = true
        onLoaded?()
        onLoaded = nil
    }

    func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction) async -> WKNavigationActionPolicy {
        guard navigationAction.navigationType == .linkActivated, let url = navigationAction.request.url else { return .allow }
        if url == Self.exitURL {
            onViewOriginal?()
        } else if url.fragment != nil, url.absoluteString.hasPrefix(article.url.absoluteString + "#") {
            return .allow
        } else {
            onOpenLink?(url)
        }
        return .cancel
    }
}

/// Builds the Reader page's HTML from an article. Every value comes from the handoff doc's Layout and type table.
enum ReaderModeDocument {

    static func html(for article: ReaderArticle, appearance: ReaderAppearance) -> String {
        var body = ""
        body += "<p class=\"site\">\(escape(article.siteName))</p>"
        if let section = article.section { body += "<p class=\"section\">\(escape(section))</p>" }
        body += "<h1>\(escape(article.headline))</h1>"
        if let standfirst = article.standfirst { body += "<p class=\"standfirst\">\(escape(standfirst))</p>" }
        let minutes = "\(article.minutesToRead) min read"
        body += "<p class=\"byline\">\(article.byline.map { escape($0) + " · " } ?? "")\(minutes)</p>"
        if let lead = article.leadImage {
            body += "<figure class=\"lead\"><img src=\"\(escape(lead.url.absoluteString))\" alt=\"\">"
            if let caption = lead.caption { body += "<figcaption>\(escape(caption))</figcaption>" }
            body += "</figure>"
        }
        var inList = false
        for block in article.blocks {
            if case .listItem = block {
                if !inList { body += "<ul>"; inList = true }
            } else if inList {
                body += "</ul>"; inList = false
            }
            switch block {
            case .paragraph(let text): body += "<p>\(escape(text))</p>"
            case .heading(let text): body += "<h2>\(escape(text))</h2>"
            case .quote(let text): body += "<blockquote>\(escape(text))</blockquote>"
            case .listItem(let text): body += "<li>\(escape(text))</li>"
            case .image(let url, let caption):
                body += "<figure><img src=\"\(escape(url.absoluteString))\" alt=\"\">"
                if let caption { body += "<figcaption>\(escape(caption))</figcaption>" }
                body += "</figure>"
            }
        }
        if inList { body += "</ul>" }
        body += "<hr><a class=\"original\" href=\"about:reader-view-original\">View Original Page</a>"

        let language = article.language.map { " lang=\"\(escape($0))\"" } ?? ""
        return """
        <!DOCTYPE html>
        <html\(language) class="\(classes(for: appearance))" style="--scale: \(appearance.textScale)">
        <head>
        <meta charset="utf-8">
        <meta name="viewport" content="width=device-width, initial-scale=1, viewport-fit=cover">
        <meta name="referrer" content="no-referrer">
        <meta http-equiv="Content-Security-Policy" content="default-src 'none'; img-src https: http:; style-src 'unsafe-inline'">
        <title>\(escape(article.headline))</title>
        <style>\(css)</style>
        </head>
        <body><main>\(body)</main></body>
        </html>
        """
    }

    static func applyScript(for appearance: ReaderAppearance) -> String {
        "document.documentElement.className = '\(classes(for: appearance))';"
            + "document.documentElement.style.setProperty('--scale', '\(appearance.textScale)');"
    }

    private static func classes(for appearance: ReaderAppearance) -> String {
        "\(appearance.theme.rawValue) \(appearance.font == .serif ? "serif" : "sans")"
    }

    private static func escape(_ text: String) -> String {
        text.replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
            .replacingOccurrences(of: "\"", with: "&quot;")
    }

    private static func hex(_ color: DesignSystemColor, _ style: UIUserInterfaceStyle) -> String {
        let resolved = UIColor(designSystemColor: color).resolvedColor(with: UITraitCollection(userInterfaceStyle: style))
        var red: CGFloat = 0, green: CGFloat = 0, blue: CGFloat = 0, alpha: CGFloat = 0
        resolved.getRed(&red, green: &green, blue: &blue, alpha: &alpha)
        return String(format: "rgba(%d,%d,%d,%.3f)", Int(red * 255), Int(green * 255), Int(blue * 255), alpha)
    }

    private static func palette(_ style: UIUserInterfaceStyle) -> String {
        "--surface: \(hex(.surface, style)); --text: \(hex(.textPrimary, style)); --secondary: \(hex(.textSecondary, style));"
            + " --accent: \(hex(.accentPrimary, style)); --lines: \(hex(.lines, style));"
    }

    private static var css: String {
        """
        html.light { \(palette(.light)) color-scheme: light; }
        html.dark { \(palette(.dark)) color-scheme: dark; }
        html.serif { --font: ui-serif, "New York", Georgia, serif; }
        html.sans { --font: -apple-system, system-ui, sans-serif; }
        html { -webkit-text-size-adjust: none; background: var(--surface); }
        body { margin: 0; background: var(--surface); color: var(--text); font-family: var(--font);
               font-size: calc(19px * var(--scale)); line-height: 1.6; }
        main { max-width: 34em; margin: 0 auto; padding: 28px 24px 140px; hyphens: auto; -webkit-hyphens: auto; }
        p { margin: 0 0 1em; }
        .site { font: 600 12px -apple-system, system-ui; letter-spacing: 0.06em; text-transform: uppercase;
                color: var(--secondary); margin-bottom: 1.2em; }
        .section { font-size: 0.62em; font-weight: 700; text-transform: uppercase; letter-spacing: 0.06em;
                   color: var(--secondary); margin-bottom: 0.4em; }
        h1 { font-size: 1.55em; font-weight: 700; line-height: 1.15; letter-spacing: -0.01em; text-wrap: balance;
             margin: 0 0 0.5em; hyphens: manual; }
        h2 { font-size: 1.15em; line-height: 1.3; margin: 1.6em 0 0.6em; }
        .standfirst { font-size: 1.08em; line-height: 1.45; color: var(--secondary); }
        .byline { font: 13px -apple-system, system-ui; color: var(--secondary); margin-bottom: 1.6em; }
        figure { margin: 0 0 1.4em; }
        img { display: block; width: 100%; height: auto; border-radius: 6px; }
        .lead img { aspect-ratio: 16 / 9; object-fit: cover; }
        figcaption { font: 12px -apple-system, system-ui; color: var(--secondary); margin-top: 0.6em; line-height: 1.4; }
        blockquote { margin: 0 0 1em; padding-left: 1em; border-left: 3px solid var(--lines); font-style: italic; }
        ul { padding-left: 1.2em; margin: 0 0 1em; }
        li { margin-bottom: 0.4em; }
        hr { border: 0; border-top: 1px solid var(--lines); margin: 2.4em 0 1.4em; }
        .original { font: 600 15px -apple-system, system-ui; color: var(--accent); text-decoration: none; }
        """
    }
}
