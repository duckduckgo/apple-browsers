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

import CoreText
import Foundation
import Testing
import WebKit
@testable import OfflineGames

/// Guards the files scripts/update_offline_games.sh brings in, as duck://games/ serves them.
@Suite("Offline games")
struct OfflineGamesTests {

    @available(iOS 16, macOS 13, *)
    @Test("The pixel font draws the English link and leaves translations to another font", .timeLimit(.minutes(1)))
    func pixelFontCoversOnlyWhatItCanDraw() throws {
        let font = try #require(OfflineGamesFont.font(ofSize: 16, drawing: "Play a game?"))
        #expect(CTFontCopyFamilyName(font) as String == "Dax Pixel")
        #expect(OfflineGamesFont.font(ofSize: 16, drawing: "¿Jugar un juego?") == nil)
        #expect(OfflineGamesFont.font(ofSize: 16, drawing: "Jouer à un jeu ?") == nil)
        let woff2 = try Data(contentsOf: #require(OfflineGamesFont.woff2URL))
        #expect(woff2.starts(with: Data("wOF2".utf8)))
        let dax = try Data(contentsOf: #require(OfflineGamesFont.daxImageURL))
        #expect(dax.starts(with: Data([0x89, 0x50, 0x4E, 0x47])))
    }

    @available(iOS 16, macOS 13, *)
    @Test("The root serves the games page", .timeLimit(.minutes(1)))
    @MainActor func rootServesIndexPage() throws {
        let task = SchemeTask(url: "duck://games/?locale=es-ES")
        OfflineGame.serve(task, dataStore: .nonPersistent(), savedData: OfflineGamesSavedData(defaults: .testSuite()))
        #expect(task.response?.statusCode == 200)
        #expect(task.response?.value(forHTTPHeaderField: "Content-Type") == "text/html")
        #expect(String(data: task.data, encoding: .utf8)?.contains("<html") == true)
        #expect(task.finished)
    }

    @available(iOS 16, macOS 13, *)
    @Test("Every file the manifest needs is served with its type", .timeLimit(.minutes(1)))
    @MainActor func servesManifest() throws {
        let task = SchemeTask(url: "duck://games/manifest.json")
        OfflineGame.serve(task, dataStore: .nonPersistent(), savedData: OfflineGamesSavedData(defaults: .testSuite()))
        #expect(task.response?.statusCode == 200)
        #expect(task.response?.value(forHTTPHeaderField: "Content-Type") == "application/json")
    }

    @available(iOS 16, macOS 13, *)
    @Test("Paths outside the games folder are not found", .timeLimit(.minutes(1)), arguments: [
        "duck://games/../../Info.plist",
        "duck://games/%2E%2E/%2E%2E/Info.plist",
        "duck://games/missing.js",
    ])
    @MainActor func refusesOtherFiles(url: String) throws {
        let task = SchemeTask(url: url)
        OfflineGame.serve(task, dataStore: .nonPersistent(), savedData: OfflineGamesSavedData(defaults: .testSuite()))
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
    @Test("What a game saves is there the next time the games open", .timeLimit(.minutes(1)))
    func savedDataComesBack() async throws {
        let savedData = OfflineGamesSavedData(defaults: .testSuite())
        let writer = try await GamesPage.open(in: .default(), savedData: savedData)
        try await writer.run("localStorage.setItem('ddg_games_muted', '1')")
        try await writer.run("localStorage.setItem('ddg_games_scores', '{\"games\":{}}')")
        try await writer.run("localStorage.removeItem('ddg_games_scores')")
        try await waitUntil { savedData.values(for: .default()) == ["ddg_games_muted": "1"] }

        let reader = try await GamesPage.open(in: .default(), savedData: savedData)
        #expect(try await reader.run("return localStorage.getItem('ddg_games_muted')") as? String == "1")
        #expect(try await reader.run("return String(localStorage.getItem('ddg_games_scores'))") as? String == "null")
    }

    @available(iOS 16, macOS 13, *)
    @MainActor
    @Test("Erasing removes what the games saved", .timeLimit(.minutes(1)))
    func eraseRemovesSavedData() async throws {
        let savedData = OfflineGamesSavedData(defaults: .testSuite())
        let writer = try await GamesPage.open(in: .default(), savedData: savedData)
        try await writer.run("localStorage.setItem('ddg_games_muted', '1')")
        try await waitUntil { !savedData.values(for: .default()).isEmpty }

        savedData.erase()

        let reader = try await GamesPage.open(in: .default(), savedData: savedData)
        #expect(try await reader.run("return String(localStorage.getItem('ddg_games_muted'))") as? String == "null")
    }

    @available(iOS 16, macOS 13, *)
    @MainActor
    @Test("A burner window's games save only in memory, apart from other windows", .timeLimit(.minutes(1)))
    func burnerKeepsSavedDataApart() async throws {
        let savedData = OfflineGamesSavedData(defaults: .testSuite())
        let burner = WKWebsiteDataStore.nonPersistent()
        let writer = try await GamesPage.open(in: burner, savedData: savedData)
        try await writer.run("localStorage.setItem('ddg_games_muted', '1')")
        try await waitUntil { !savedData.values(for: burner).isEmpty }

        let sameWindow = try await GamesPage.open(in: burner, savedData: savedData)
        #expect(try await sameWindow.run("return localStorage.getItem('ddg_games_muted')") as? String == "1")
        let otherWindow = try await GamesPage.open(in: .nonPersistent(), savedData: savedData)
        #expect(try await otherWindow.run("return String(localStorage.getItem('ddg_games_muted'))") as? String == "null")
        #expect(savedData.values(for: .default()).isEmpty)
    }

    @available(iOS 17, macOS 14, *)
    @MainActor
    @Test("A Fire mode data store keeps its games' saved data apart from normal tabs", .timeLimit(.minutes(1)))
    func identifiedStoreKeepsSavedDataApart() async throws {
        let savedData = OfflineGamesSavedData(defaults: .testSuite())
        // A fixed identifier, so runs reuse one store on disk.
        let fireMode = WKWebsiteDataStore(forIdentifier: UUID(uuidString: "0FF1C0DE-6A3E-4D5A-8F00-000000000001")!)
        let writer = try await GamesPage.open(in: fireMode, savedData: savedData)
        try await writer.run("localStorage.setItem('ddg_games_muted', '1')")
        try await waitUntil { !savedData.values(for: fireMode).isEmpty }

        let normal = try await GamesPage.open(in: .default(), savedData: savedData)
        #expect(try await normal.run("return String(localStorage.getItem('ddg_games_muted'))") as? String == "null")

        savedData.erase()
        #expect(savedData.values(for: fireMode).isEmpty)
    }

    @available(iOS 17, macOS 14, *)
    @MainActor
    @Test("Burning one Fire mode data store erases only what its games saved", .timeLimit(.minutes(1)))
    func erasingOneStoreKeepsTheOthers() {
        let savedData = OfflineGamesSavedData(defaults: .testSuite())
        let burned = WKWebsiteDataStore(forIdentifier: UUID(uuidString: "0FF1C0DE-6A3E-4D5A-8F00-000000000002")!)
        let kept = WKWebsiteDataStore(forIdentifier: UUID(uuidString: "0FF1C0DE-6A3E-4D5A-8F00-000000000003")!)
        var request = URLRequest(url: OfflineGame.indexURL.appendingPathComponent("storage"))
        request.httpMethod = "POST"
        request.mainDocumentURL = OfflineGame.indexURL
        request.httpBody = Data(#"{"key":"ddg_games_muted","value":"1"}"#.utf8)
        for dataStore in [burned, kept, .default()] {
            #expect(savedData.save(request, dataStore: dataStore))
        }

        savedData.erase(dataStoreIdentifier: burned.identifier!)

        #expect(savedData.values(for: burned).isEmpty)
        #expect(savedData.values(for: kept) == ["ddg_games_muted": "1"])
        #expect(savedData.values(for: .default()) == ["ddg_games_muted": "1"])
    }

    @available(iOS 16, macOS 13, *)
    @MainActor
    @Test("Games pages open at the same time see each other's writes", .timeLimit(.minutes(1)))
    func openPagesSeeEachOthersWrites() async throws {
        let savedData = OfflineGamesSavedData(defaults: .testSuite())
        let first = try await GamesPage.open(in: .nonPersistent(), savedData: savedData)
        let dataStore = first.dataStore
        let second = try await GamesPage.open(in: dataStore, savedData: savedData)

        try await first.run("localStorage.setItem('ddg_games_scores', 'first')")
        var seen: String?
        for _ in 0..<50 where seen != "first" {
            seen = try await second.run("return String(localStorage.getItem('ddg_games_scores'))") as? String
            try await Task.sleep(nanoseconds: 100_000_000)
        }
        #expect(seen == "first")

        try await second.run("localStorage.removeItem('ddg_games_scores')")
        try await waitUntil { savedData.values(for: dataStore).isEmpty }
        #expect(try await first.run("return String(localStorage.getItem('ddg_games_scores'))") as? String == "null")
    }

    @available(iOS 16, macOS 13, *)
    @MainActor
    @Test("Only the games page can save", .timeLimit(.minutes(1)))
    func refusesWritesFromOtherPages() {
        let savedData = OfflineGamesSavedData(defaults: .testSuite())
        let task = SchemeTask(url: "duck://games/storage")
        task.request.httpMethod = "POST"
        task.request.mainDocumentURL = URL(string: "https://example.com/")
        task.request.httpBody = Data(#"{"key":"ddg_games_muted","value":"1"}"#.utf8)

        OfflineGame.serve(task, dataStore: .default(), savedData: savedData)

        #expect(task.response?.statusCode == 403)
        #expect(savedData.values(for: .default()).isEmpty)
    }

    @available(iOS 16, macOS 13, *)
    @Test("The games save only through localStorage getItem, setItem and removeItem", .timeLimit(.minutes(1)))
    func gamesUseOnlyTheStorageTheStandInCovers() throws {
        // A frontend update that saves any other way would keep data the Fire button can't erase.
        let folder = try #require(OfflineGame.folder)
        let scripts = try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
            .filter { ["js", "html"].contains($0.pathExtension) }
        #expect(!scripts.isEmpty)
        for script in scripts {
            let source = try String(contentsOf: script, encoding: .utf8)
            let uses = source.components(separatedBy: "localStorage").dropFirst()
            let unsupported = uses.filter { use in !["getItem(", "setItem(", "removeItem("].contains { use.hasPrefix(".\($0)") } }
            #expect(unsupported.isEmpty, "\(script.lastPathComponent) uses localStorage\(unsupported.first?.prefix(30) ?? "")")
            for other in ["indexedDB", "sessionStorage", "document.cookie", "caches.open"] {
                #expect(!source.contains(other), "\(script.lastPathComponent) uses \(other)")
            }
        }
    }
}

@MainActor
private func waitUntil(_ condition: () -> Bool) async throws {
    for _ in 0..<50 where !condition() {
        try await Task.sleep(nanoseconds: 100_000_000)
    }
    #expect(condition())
}

private extension UserDefaults {
    static func testSuite() -> UserDefaults {
        UserDefaults(suiteName: "OfflineGamesTests-\(UUID().uuidString)")!
    }
}

private final class SchemeTask: NSObject, WKURLSchemeTask {
    var request: URLRequest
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

/// The games page as duck://games/ serves it.
@MainActor
private final class GamesPage: NSObject, WKNavigationDelegate, WKURLSchemeHandler {
    private var webView: WKWebView!
    private var savedData: OfflineGamesSavedData!
    private var loaded: CheckedContinuation<Void, Error>?

    static func open(in dataStore: WKWebsiteDataStore, savedData: OfflineGamesSavedData) async throws -> GamesPage {
        let page = GamesPage()
        page.savedData = savedData
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = dataStore
        configuration.setURLSchemeHandler(page, forURLScheme: "duck")
        page.webView = WKWebView(frame: .zero, configuration: configuration)
        page.webView.navigationDelegate = page
        try await withCheckedThrowingContinuation { continuation in
            page.loaded = continuation
            page.webView.load(URLRequest(url: OfflineGame.indexURL))
        }
        return page
    }

    var dataStore: WKWebsiteDataStore { webView.configuration.websiteDataStore }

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
        OfflineGame.serve(urlSchemeTask, dataStore: webView.configuration.websiteDataStore, savedData: savedData)
    }

    func webView(_ webView: WKWebView, stop urlSchemeTask: WKURLSchemeTask) {}
}
