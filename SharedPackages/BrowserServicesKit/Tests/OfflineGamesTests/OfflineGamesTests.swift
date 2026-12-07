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
