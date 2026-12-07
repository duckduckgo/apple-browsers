//
//  OfflineGameErrorPage.swift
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
import Network

/// What a browser's own offline error page needs to offer the games: the card and the connection.
extension OfflineGame {

    /// The game card for the offline error page, as an HTML fragment. Its Play button calls
    /// `window.daxPlay()`, which the page defines.
    public static var cardHTML: String? {
        Bundle.module.url(forResource: "dax-bricks-card", withExtension: "html")
            .flatMap { try? String(contentsOf: $0, encoding: .utf8) }?
            .replacingOccurrences(of: "$GAMES_SUBTITLE$", with: cardSubtitle(gameCount: gameCount))
    }

    static func cardSubtitle(gameCount: Int?) -> String {
        guard let gameCount, gameCount > 1 else { return "Games that work without a connection" }
        return "\(gameCount) games that work without a connection"
    }

    /// How many games the bundled build holds, from the frontend's manifest.json.
    static var gameCount: Int? {
        guard let url = folder?.appendingPathComponent("manifest.json"),
              let data = try? Data(contentsOf: url),
              let manifest = try? JSONDecoder().decode(Manifest.self, from: data) else { return nil }
        return manifest.games.count
    }

    /// The script that tells the error page the connection came back or went away. WebKit does not
    /// reliably send pages `online` and `offline` events, so the app watches the network itself.
    public static func networkScript(isOnline: Bool) -> String {
        "window.daxNetwork && daxNetwork(\(isOnline))"
    }

    private struct Manifest: Decodable {
        let games: [String]
    }
}

/// Calls `onChange` on the main queue each time the network goes from unavailable to available,
/// or back. The first status is only recorded, so an error page shown while online (a simulated
/// error) never reports a change.
public final class OfflineGameNetworkWatcher {

    private let monitor = NWPathMonitor()
    // Read and written only on the monitor's queue.
    private var wasOnline: Bool?

    public init(onChange: @escaping (_ isOnline: Bool) -> Void) {
        monitor.pathUpdateHandler = { [weak self] path in
            guard let self else { return }
            let isOnline = path.status == .satisfied
            defer { self.wasOnline = isOnline }
            guard let wasOnline = self.wasOnline, wasOnline != isOnline else { return }
            DispatchQueue.main.async { onChange(isOnline) }
        }
        monitor.start(queue: DispatchQueue(label: "OfflineGameNetworkWatcher"))
    }

    deinit {
        monitor.cancel()
    }
}
