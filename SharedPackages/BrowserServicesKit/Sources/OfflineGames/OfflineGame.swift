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

    /// How many games the bundled build holds, from the frontend's manifest.json.
    public static var gameCount: Int? {
        guard let url = folder?.appendingPathComponent("manifest.json"),
              let data = try? Data(contentsOf: url),
              let manifest = try? JSONDecoder().decode(Manifest.self, from: data) else { return nil }
        return manifest.games.count
    }

    private struct Manifest: Decodable {
        let games: [String]
    }

    public static func isOffline(_ error: Error) -> Bool {
        let error = error as NSError
        return error.domain == NSURLErrorDomain && error.code == NSURLErrorNotConnectedToInternet
    }

    /// Answers a duck://games/ request with the bundled file at its path, or a 404. The page saves to
    /// `savedData` (see `OfflineGamesSavedData`) under `dataStore`, the store of the web view asking.
    @MainActor public static func serve(_ task: WKURLSchemeTask,
                                        dataStore: WKWebsiteDataStore,
                                        savedData: OfflineGamesSavedData = OfflineGamesSavedData()) {
        guard let url = task.request.url,
              let root = folder else {
            task.didFailWithError(URLError(.fileDoesNotExist))
            return
        }
        if url.path == OfflineGamesSavedData.path {
            let saved = savedData.save(task.request, dataStore: dataStore)
            respond(task, url: url, status: saved ? 204 : 403)
            return
        }
        let path = url.path.isEmpty || url.path == "/" ? "index.html" : String(url.path.dropFirst())
        let file = root.appendingPathComponent(path).standardizedFileURL
        // Never serve a file outside the games folder, whatever "../" the path holds.
        guard file.path.hasPrefix(root.path + "/"), var data = try? Data(contentsOf: file) else {
            respond(task, url: url, status: 404)
            return
        }
        if path == "index.html" {
            data = savedData.injectingStorage(into: data, dataStore: dataStore)
        }
        let mimeType = UTType(filenameExtension: file.pathExtension)?.preferredMIMEType ?? "application/octet-stream"
        respond(task, url: url, status: 200, headers: ["Content-Type": mimeType, "Content-Length": "\(data.count)"], data: data)
    }

    private static func respond(_ task: WKURLSchemeTask, url: URL, status: Int, headers: [String: String]? = nil, data: Data = Data()) {
        task.didReceive(HTTPURLResponse(url: url, statusCode: status, httpVersion: "HTTP/1.1", headerFields: headers)!)
        task.didReceive(data)
        task.didFinish()
    }
}

/// Serves duck://games/ in a web view of its own (iOS shows the games outside the tab).
public final class OfflineGamesSchemeHandler: NSObject, WKURLSchemeHandler {

    @MainActor public func webView(_ webView: WKWebView, start urlSchemeTask: WKURLSchemeTask) {
        OfflineGame.serve(urlSchemeTask, dataStore: webView.configuration.websiteDataStore)
    }

    public func webView(_ webView: WKWebView, stop urlSchemeTask: WKURLSchemeTask) {}
}
