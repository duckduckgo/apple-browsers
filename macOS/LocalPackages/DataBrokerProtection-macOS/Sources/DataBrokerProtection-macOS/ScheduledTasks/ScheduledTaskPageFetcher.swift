//
//  ScheduledTaskPageFetcher.swift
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

@MainActor
protocol ScheduledTaskPageFetching {
    func snapshot(of url: URL) async throws -> ScheduledTaskPageSnapshot
}

enum ScheduledTaskPageFetchError: Error {
    case unsupportedURL
    case timedOut
    case unreadable
}

/// Loads a page in a hidden, non-persistent web view and reads its structured product data. No model calls.
@MainActor
final class ScheduledTaskPageFetcher: NSObject, ScheduledTaskPageFetching, WKNavigationDelegate {

    private static let timeout: TimeInterval = 30
    // Many shops write the JSON-LD with script after load.
    private static let settleDelay: TimeInterval = 1.5
    private static let script = """
    JSON.stringify({
      jsonLD: Array.from(document.querySelectorAll('script[type="application/ld+json"]')).map(s => s.textContent || ''),
      meta: Object.fromEntries(Array.from(document.querySelectorAll('meta[property], meta[name]'))
        .map(m => [m.getAttribute('property') || m.getAttribute('name'), m.getAttribute('content') || '']))
    })
    """

    private var continuation: CheckedContinuation<Void, Error>?

    func snapshot(of url: URL) async throws -> ScheduledTaskPageSnapshot {
        guard let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https" else {
            throw ScheduledTaskPageFetchError.unsupportedURL
        }
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        let webView = WKWebView(frame: CGRect(x: 0, y: 0, width: 1280, height: 800), configuration: configuration)
        webView.navigationDelegate = self
        defer { webView.navigationDelegate = nil }

        let timeout = Task { [weak self] in
            try await Task.sleep(nanoseconds: UInt64(Self.timeout * 1_000_000_000))
            self?.finish(.failure(ScheduledTaskPageFetchError.timedOut))
        }
        defer { timeout.cancel() }

        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            self.continuation = continuation
            webView.load(URLRequest(url: url))
        }
        try await Task.sleep(nanoseconds: UInt64(Self.settleDelay * 1_000_000_000))

        let result: Any? = try await webView.evaluateJavaScript(Self.script)
        guard let json = result as? String, let data = json.data(using: .utf8) else {
            throw ScheduledTaskPageFetchError.unreadable
        }
        return try JSONDecoder().decode(ScheduledTaskPageSnapshot.self, from: data)
    }

    private func finish(_ result: Result<Void, Error>) {
        guard let continuation else { return }
        self.continuation = nil
        continuation.resume(with: result)
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        finish(.success(()))
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        finish(.failure(error))
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        finish(.failure(error))
    }
}
