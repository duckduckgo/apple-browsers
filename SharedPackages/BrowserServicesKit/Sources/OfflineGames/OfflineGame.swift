//
//  OfflineGame.swift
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
import UniformTypeIdentifiers
import WebKit

/// The SERP games as the frontend builds them for offline play: an index page that lists them and
/// one script per game, served from the app bundle at duck://games/ so they play with no network.
/// They need a real origin, not file:, because they load their sounds with fetch().
public enum OfflineGame {

    /// duck://games/?locale=de-DE: the page would otherwise go by navigator.languages, which in
    /// WKWebView is only the user's first system language, even one the app does not ship.
    public static var indexURL: URL {
        var components = URLComponents(string: "duck://games/")!
        components.queryItems = locale.map { [URLQueryItem(name: "locale", value: $0)] }
        return components.url!
    }

    /// The language the app shows, with the user's region for number formatting: "de-DE", "es-MX".
    static var locale: String? {
        guard let language = Bundle.main.preferredLocalizations.first(where: { $0 != "Base" }) else { return nil }
        let region = (Locale.current as NSLocale).countryCode
        return [language, region].compactMap { $0 }.joined(separator: "-")
    }

    /// The frontend's build, as scripts/update_offline_games.sh copies it in.
    static var folder: URL? {
        Bundle.module.resourceURL?.appendingPathComponent("games", isDirectory: true).standardizedFileURL
    }

    public static func isOffline(_ error: Error) -> Bool {
        let error = error as NSError
        return error.domain == NSURLErrorDomain && error.code == NSURLErrorNotConnectedToInternet
    }

    /// Answers a duck://games/ request with the bundled file at its path, or a 404.
    public static func serve(_ task: WKURLSchemeTask) {
        guard let url = task.request.url,
              let root = folder else {
            task.didFailWithError(URLError(.fileDoesNotExist))
            return
        }
        let path = url.path.isEmpty || url.path == "/" ? "index.html" : String(url.path.dropFirst())
        let file = root.appendingPathComponent(path).standardizedFileURL
        // Never serve a file outside the games folder, whatever "../" the path holds.
        guard file.path.hasPrefix(root.path + "/"), let data = try? Data(contentsOf: file) else {
            task.didReceive(HTTPURLResponse(url: url, statusCode: 404, httpVersion: "HTTP/1.1", headerFields: nil)!)
            task.didFinish()
            return
        }
        let mimeType = UTType(filenameExtension: file.pathExtension)?.preferredMIMEType ?? "application/octet-stream"
        task.didReceive(HTTPURLResponse(url: url, statusCode: 200, httpVersion: "HTTP/1.1",
                                        headerFields: ["Content-Type": mimeType, "Content-Length": "\(data.count)"])!)
        task.didReceive(data)
        task.didFinish()
    }
}

/// Serves duck://games/ in a web view of its own (iOS shows the games outside the tab).
public final class OfflineGamesSchemeHandler: NSObject, WKURLSchemeHandler {

    public func webView(_ webView: WKWebView, start urlSchemeTask: WKURLSchemeTask) {
        OfflineGame.serve(urlSchemeTask)
    }

    public func webView(_ webView: WKWebView, stop urlSchemeTask: WKURLSchemeTask) {}
}

extension OfflineGame {

    /// Erases what the games saved (scores, initials, mute) in `dataStore`.
    /// WebKit lists no website data record for duck://games, so removing website data never reaches it.
    @MainActor public static func clearSavedData(in dataStore: WKWebsiteDataStore) async {
        var components = URLComponents(url: indexURL, resolvingAgainstBaseURL: false)!
        components.query = nil
        await SavedDataEraser(dataStore: dataStore, origin: components.url!).run()
    }
}

/// Opens the games' origin on a blank page in a hidden web view, and clears its localStorage there.
@MainActor
private final class SavedDataEraser: NSObject, WKNavigationDelegate {

    private let webView: WKWebView
    private let origin: URL
    private var continuation: CheckedContinuation<Void, Never>?
    private var timeout: Task<Void, Never>?

    init(dataStore: WKWebsiteDataStore, origin: URL) {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = dataStore
        configuration.setURLSchemeHandler(BlankPageSchemeHandler(), forURLScheme: origin.scheme!)
        webView = WKWebView(frame: .zero, configuration: configuration)
        self.origin = origin
    }

    func run() async {
        await withCheckedContinuation { continuation in
            self.continuation = continuation
            webView.navigationDelegate = self
            webView.load(URLRequest(url: origin))
            // Fire waits on this, so a load that never ends must not hold it up.
            timeout = Task { [weak self] in
                try? await Task.sleep(nanoseconds: 5_000_000_000)
                self?.finish()
            }
        }
    }

    private func finish() {
        guard let continuation else { return }
        self.continuation = nil
        timeout?.cancel()
        webView.stopLoading()
        continuation.resume()
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        webView.evaluateJavaScript("localStorage.clear()") { [self] _, _ in finish() }
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        finish()
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        finish()
    }

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        finish()
    }
}

/// Answers every request with an empty page, so clearing never loads the games.
private final class BlankPageSchemeHandler: NSObject, WKURLSchemeHandler {

    func webView(_ webView: WKWebView, start urlSchemeTask: WKURLSchemeTask) {
        let response = HTTPURLResponse(url: urlSchemeTask.request.url!, statusCode: 200, httpVersion: "HTTP/1.1",
                                       headerFields: ["Content-Type": "text/html"])!
        urlSchemeTask.didReceive(response)
        urlSchemeTask.didReceive(Data())
        urlSchemeTask.didFinish()
    }

    func webView(_ webView: WKWebView, stop urlSchemeTask: WKURLSchemeTask) {}
}
