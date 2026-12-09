//
//  OfflineGamesTests.swift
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
import Testing
import WebKit
@testable import OfflineGames

/// Guards the files scripts/update_offline_games.sh brings in, as duck://games/ serves them.
@Suite("Offline games")
struct OfflineGamesTests {

    @available(iOS 16, macOS 13, *)
    @Test("The root serves the games page", .timeLimit(.minutes(1)))
    func rootServesIndexPage() throws {
        let task = SchemeTask(url: "duck://games/?locale=es-ES")
        OfflineGame.serve(task)
        #expect(task.response?.statusCode == 200)
        #expect(task.response?.value(forHTTPHeaderField: "Content-Type") == "text/html")
        #expect(String(data: task.data, encoding: .utf8)?.contains("<html") == true)
        #expect(task.finished)
    }

    @available(iOS 16, macOS 13, *)
    @Test("Every file the manifest needs is served with its type", .timeLimit(.minutes(1)))
    func servesManifest() throws {
        let task = SchemeTask(url: "duck://games/manifest.json")
        OfflineGame.serve(task)
        #expect(task.response?.statusCode == 200)
        #expect(task.response?.value(forHTTPHeaderField: "Content-Type") == "application/json")
    }

    @available(iOS 16, macOS 13, *)
    @Test("Paths outside the games folder are not found", .timeLimit(.minutes(1)), arguments: [
        "duck://games/../../Info.plist",
        "duck://games/%2E%2E/%2E%2E/Info.plist",
        "duck://games/missing.js",
    ])
    func refusesOtherFiles(url: String) throws {
        let task = SchemeTask(url: url)
        OfflineGame.serve(task)
        #expect(task.response?.statusCode == 404)
        #expect(task.data.isEmpty)
        #expect(task.finished)
    }

    @available(iOS 16, macOS 13, *)
    @Test("Only a missing connection counts as offline", .timeLimit(.minutes(1)))
    func offlineError() {
        #expect(OfflineGame.isOffline(URLError(.notConnectedToInternet)))
        #expect(!OfflineGame.isOffline(URLError(.timedOut)))
        #expect(!OfflineGame.isOffline(URLError(.cannotFindHost)))
    }

    @available(iOS 16, macOS 13, *)
    @MainActor
    @Test("Clearing erases what the games saved", .timeLimit(.minutes(1)))
    func clearErasesSavedData() async throws {
        let dataStore = WKWebsiteDataStore.nonPersistent()
        let writer = try await GamesPage.open(in: dataStore)
        try await writer.run("localStorage.setItem('ddg_games_scores', 'ABC 100')")

        await OfflineGame.clearSavedData(in: dataStore)

        let reader = try await GamesPage.open(in: dataStore)
        #expect(try await reader.run("return String(localStorage.getItem('ddg_games_scores'))") as? String == "null")
    }

    @available(iOS 16, macOS 13, *)
    @MainActor
    @Test("A games page left open reads nothing after clearing", .timeLimit(.minutes(1)))
    func clearReachesOpenPage() async throws {
        let dataStore = WKWebsiteDataStore.nonPersistent()
        let page = try await GamesPage.open(in: dataStore)
        try await page.run("localStorage.setItem('ddg_games_muted', 'true')")

        await OfflineGame.clearSavedData(in: dataStore)

        #expect(try await page.run("return String(localStorage.getItem('ddg_games_muted'))") as? String == "null")
    }

    @available(iOS 16, macOS 13, *)
    @MainActor
    @Test("Clearing returns when nothing was saved", .timeLimit(.minutes(1)))
    func clearWithNothingSaved() async {
        await OfflineGame.clearSavedData(in: WKWebsiteDataStore.nonPersistent())
    }
}

private final class SchemeTask: NSObject, WKURLSchemeTask {
    let request: URLRequest
    private(set) var response: HTTPURLResponse?
    private(set) var data = Data()
    private(set) var finished = false

    init(url: String) {
        request = URLRequest(url: URL(string: url)!)
    }

    func didReceive(_ response: URLResponse) { self.response = response as? HTTPURLResponse }
    func didReceive(_ data: Data) { self.data.append(data) }
    func didFinish() { finished = true }
    func didFailWithError(_ error: Error) { finished = true }
}

/// A blank page on duck://games/, which shares localStorage with the games.
@MainActor
private final class GamesPage: NSObject, WKNavigationDelegate, WKURLSchemeHandler {
    private var webView: WKWebView!
    private var loaded: CheckedContinuation<Void, Error>?

    static func open(in dataStore: WKWebsiteDataStore) async throws -> GamesPage {
        let page = GamesPage()
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = dataStore
        configuration.setURLSchemeHandler(page, forURLScheme: "duck")
        page.webView = WKWebView(frame: .zero, configuration: configuration)
        page.webView.navigationDelegate = page
        try await withCheckedThrowingContinuation { continuation in
            page.loaded = continuation
            page.webView.load(URLRequest(url: URL(string: "duck://games/")!))
        }
        return page
    }

    @discardableResult
    func run(_ script: String) async throws -> Any? {
        try await webView.callAsyncJavaScript(script, contentWorld: .page)
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        loaded?.resume()
        loaded = nil
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        loaded?.resume(throwing: error)
        loaded = nil
    }

    func webView(_ webView: WKWebView, start urlSchemeTask: WKURLSchemeTask) {
        urlSchemeTask.didReceive(HTTPURLResponse(url: urlSchemeTask.request.url!, statusCode: 200, httpVersion: "HTTP/1.1",
                                                 headerFields: ["Content-Type": "text/html"])!)
        urlSchemeTask.didReceive(Data("<html></html>".utf8))
        urlSchemeTask.didFinish()
    }

    func webView(_ webView: WKWebView, stop urlSchemeTask: WKURLSchemeTask) {}
}
