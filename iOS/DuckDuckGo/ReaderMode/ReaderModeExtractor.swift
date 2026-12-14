//
//  ReaderModeExtractor.swift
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

import WebKit

/// Runs in its own content world, so pages can't see or change it. Nothing leaves the device.
@MainActor
enum ReaderModeExtractor {

    private static let world = WKContentWorld.world(name: "ReaderMode")

    /// The cheap check, run on every finished page: a port of Readability's isProbablyReaderable.
    static func isReadable(in webView: WKWebView) async -> Bool {
        let result = try? await webView.callAsyncJavaScript(script + "return isReaderable();", contentWorld: world)
        return result as? Bool ?? false
    }

    /// The full extraction, run when Reader opens, so it takes the page as it is now (translated or not).
    static func article(in webView: WKWebView) async -> ReaderArticle? {
        guard let url = webView.url else { return nil }
        let result = try? await withTimeout(ReaderModeConstants.extractionTimeout) {
            try await webView.callAsyncJavaScript(script + "return extract();", contentWorld: world)
        }
        guard let json = result as? [String: Any] else { return nil }
        return ReaderArticle(json: json, url: url)
    }

    private static func withTimeout<T>(_ seconds: TimeInterval, _ work: @escaping @MainActor () async throws -> T) async throws -> T? {
        try await withThrowingTaskGroup(of: T?.self) { group in
            group.addTask { try await work() }
            group.addTask {
                try await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
                return nil
            }
            let first = try await group.next() ?? nil
            group.cancelAll()
            return first
        }
    }

    // swiftlint:disable line_length
    private static let script = #"""
    const UNLIKELY = /-ad-|ai2html|banner|breadcrumbs|combx|comment|community|cover-wrap|disqus|extra|footer|gdpr|header|legends|menu|related|remark|replies|rss|shoutbox|sidebar|skyscraper|social|sponsor|supplemental|ad-break|agegate|pagination|pager|popup|yom-remote|newsletter|signup|subscribe|promo|share|recirc|most-popular/i;
    const MAYBE = /and|article|body|column|content|main|shadow/i;
    const SKIP_TAGS = new Set(['NAV', 'ASIDE', 'FOOTER', 'FORM', 'HEADER', 'SCRIPT', 'STYLE', 'NOSCRIPT', 'BUTTON', 'SVG', 'IFRAME', 'TEMPLATE', 'DIALOG']);

    function visible(node) {
        if (node.hidden || node.getAttribute('aria-hidden') === 'true') return false;
        const style = getComputedStyle(node);
        return style.display !== 'none' && style.visibility !== 'hidden';
    }

    function unlikely(node) {
        const match = (node.className && node.className.baseVal === undefined ? node.className : '') + ' ' + (node.id || '');
        return UNLIKELY.test(match) && !MAYBE.test(match);
    }

    function isReaderable() {
        if (location.pathname === '/' || location.pathname === '') return false;
        const nodes = new Set(document.querySelectorAll('p, pre, article'));
        document.querySelectorAll('div > br').forEach(br => nodes.add(br.parentNode));
        let score = 0;
        for (const node of nodes) {
            if (!visible(node) || unlikely(node) || node.matches('li p')) continue;
            const length = node.textContent.trim().length;
            if (length < 140) continue;
            score += Math.sqrt(length - 140);
            if (score > 20) return true;
        }
        return false;
    }

    function meta(...names) {
        for (const name of names) {
            const el = document.querySelector(`meta[property="${name}"], meta[name="${name}"]`);
            const value = el && el.getAttribute('content');
            if (value && value.trim()) return value.trim();
        }
        return null;
    }

    function jsonLD() {
        for (const script of document.querySelectorAll('script[type="application/ld+json"]')) {
            try {
                const items = [].concat(JSON.parse(script.textContent));
                const all = items.flatMap(item => item['@graph'] ? item['@graph'] : [item]);
                const article = all.find(item => /Article|BlogPosting|Report/.test([].concat(item['@type']).join(' ')));
                if (article) return article;
            } catch (e) {}
        }
        return {};
    }

    function clean(text) { return (text || '').replace(/\s+/g, ' ').trim(); }

    function linkDensity(node) {
        const length = node.textContent.length || 1;
        let links = 0;
        node.querySelectorAll('a').forEach(a => links += a.textContent.length);
        return links / length;
    }

    function articleRoot() {
        const scores = new Map();
        for (const p of document.querySelectorAll('p')) {
            const length = clean(p.textContent).length;
            if (length < 40 || !visible(p)) continue;
            const parent = p.parentElement;
            if (!parent) continue;
            scores.set(parent, (scores.get(parent) || 0) + length);
            const grandparent = parent.parentElement;
            if (grandparent) scores.set(grandparent, (scores.get(grandparent) || 0) + length / 2);
        }
        let best = document.querySelector('article') || document.body, bestScore = 0;
        for (const [node, score] of scores) {
            if (score > bestScore && !unlikely(node)) { best = node; bestScore = score; }
        }
        return best;
    }

    function imageSource(img) {
        const src = img.currentSrc || img.src || img.getAttribute('data-src');
        return src && /^https?:/.test(src) ? src : null;
    }

    function extract() {
        const ld = jsonLD();
        const h1 = document.querySelector('h1');
        const headline = clean(meta('og:title', 'twitter:title') || ld.headline || (h1 && h1.textContent) || document.title);
        const root = articleRoot();
        const blocks = [];
        let leadImage = meta('og:image', 'twitter:image');
        let leadImageCaption = null;
        let firstFigure = true;

        const walker = document.createTreeWalker(root, NodeFilter.SHOW_ELEMENT, {
            acceptNode(node) {
                if (SKIP_TAGS.has(node.tagName) || unlikely(node) || !visible(node)) return NodeFilter.FILTER_REJECT;
                return NodeFilter.FILTER_ACCEPT;
            }
        });
        for (let node = walker.currentNode; node; node = walker.nextNode()) {
            const tag = node.tagName;
            if (tag === 'FIGURE' || (tag === 'IMG' && !node.closest('figure'))) {
                const img = tag === 'IMG' ? node : node.querySelector('img');
                const src = img && imageSource(img);
                if (!src || (img.naturalWidth && img.naturalWidth < 200)) continue;
                const caption = clean(node.querySelector && node.querySelector('figcaption') ? node.querySelector('figcaption').textContent : '');
                if (firstFigure && blocks.length < 2) {
                    leadImage = src; leadImageCaption = caption || null;
                } else {
                    blocks.push({ type: 'img', src, text: caption });
                }
                firstFigure = false;
                continue;
            }
            if (node.closest('figure')) continue;
            const text = clean(node.textContent);
            if (!text) continue;
            if (tag === 'P' && text.length >= 20 && linkDensity(node) < 0.5) blocks.push({ type: 'p', text });
            else if (/^H[2-4]$/.test(tag) && text.length < 200) blocks.push({ type: 'h', text });
            else if (tag === 'BLOCKQUOTE') blocks.push({ type: 'q', text });
            else if (tag === 'LI' && node.closest('ul, ol') && root.contains(node.closest('ul, ol')) && linkDensity(node) < 0.5 && text.length >= 20) blocks.push({ type: 'li', text });
        }
        // A quote or list item's paragraphs were added on their own too; keep only the outer block.
        const seen = new Set();
        const unique = blocks.filter(block => {
            if (block.type === 'img') return true;
            if ([...seen].some(text => text.includes(block.text) && text !== block.text)) return false;
            seen.add(block.text);
            return true;
        });

        const author = ld.author && [].concat(ld.author).map(a => a && (a.name || a)).filter(a => typeof a === 'string').join(', ');
        const bylineNode = document.querySelector('[rel="author"], [class*="byline"] [class*="name"], [class*="byline"], [itemprop="author"]');
        const byline = clean(meta('author', 'article:author', 'parsely-author') || author || (bylineNode && bylineNode.textContent)).replace(/^by\s+/i, '');
        const standfirst = clean(meta('og:description', 'description', 'twitter:description') || ld.description);
        const firstParagraph = (unique.find(b => b.type === 'p') || {}).text || '';

        return {
            language: document.documentElement.lang || null,
            siteName: meta('og:site_name', 'application-name') || (ld.publisher && ld.publisher.name) || null,
            section: meta('article:section') || [].concat(ld.articleSection || [])[0] || null,
            headline,
            standfirst: standfirst && !firstParagraph.startsWith(standfirst.slice(0, 60)) && standfirst !== headline ? standfirst : null,
            byline: byline && byline.length < 120 ? byline : null,
            leadImage,
            leadImageCaption,
            blocks: unique.filter(b => b.type !== 'h' || b.text !== headline)
        };
    }
    """#
    // swiftlint:enable line_length
}
