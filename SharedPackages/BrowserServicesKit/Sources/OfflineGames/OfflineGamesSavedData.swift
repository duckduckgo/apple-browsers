//
//  OfflineGamesSavedData.swift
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

/// What the games saved: scores, initials and mute, as the strings they write to `window.localStorage`.
/// WebKit lists no website data record for duck://games, so the Fire button could never erase them
/// there. The served page gets a `localStorage` stand-in that keeps them here instead.
@MainActor
public final class OfflineGamesSavedData {

    public static let shared = OfflineGamesSavedData(defaults: .standard)

    static let path = "/storage"
    private static let defaultsKey = "com.duckduckgo.offline-games.saved-data"

    private let defaults: UserDefaults
    /// Burner windows and Fire mode keep what their games save only as long as their data store lives.
    private let inMemory = NSMapTable<WKWebsiteDataStore, NSMutableDictionary>.weakToStrongObjects()

    init(defaults: UserDefaults) {
        self.defaults = defaults
    }

    /// Erases what the games saved outside burner windows and Fire mode.
    public func erase() {
        defaults.removeObject(forKey: Self.defaultsKey)
    }

    func values(for dataStore: WKWebsiteDataStore) -> [String: String] {
        guard dataStore.isPersistent else {
            return inMemory.object(forKey: dataStore) as? [String: String] ?? [:]
        }
        return defaults.dictionary(forKey: Self.defaultsKey) as? [String: String] ?? [:]
    }

    /// Applies one `{"key": …, "value": … or null}` write from the games page. Refuses anything else.
    func save(_ request: URLRequest, dataStore: WKWebsiteDataStore) -> Bool {
        guard request.httpMethod == "POST",
              request.mainDocumentURL?.scheme == OfflineGame.indexURL.scheme,
              request.mainDocumentURL?.host == OfflineGame.indexURL.host,
              let body = request.httpBody,
              let write = try? JSONDecoder().decode(Write.self, from: body) else { return false }
        var values = values(for: dataStore)
        values[write.key] = write.value
        if dataStore.isPersistent {
            defaults.set(values, forKey: Self.defaultsKey)
        } else {
            inMemory.setObject(NSMutableDictionary(dictionary: values), forKey: dataStore)
        }
        return true
    }

    /// The page with a script ahead of the games' own that swaps `window.localStorage` for the stand-in,
    /// seeded with what was saved. The games only call getItem, setItem and removeItem on it.
    func injectingStorage(into page: Data, dataStore: WKWebsiteDataStore) -> Data {
        guard let html = String(data: page, encoding: .utf8),
              let head = html.range(of: "<head>"),
              let json = try? JSONSerialization.data(withJSONObject: values(for: dataStore), options: [.sortedKeys]),
              // "</" would end the script element early.
              let seed = String(data: json, encoding: .utf8)?.replacingOccurrences(of: "</", with: "<\\/") else { return page }
        let script = """
        <script>(() => {
          const values = \(seed);
          const save = (key, value) => fetch('\(Self.path)', { method: 'POST', body: JSON.stringify({ key, value }) }).catch(() => {});
          const storage = {
            getItem: (key) => (Object.prototype.hasOwnProperty.call(values, key) ? values[key] : null),
            setItem: (key, value) => { values[key] = String(value); save(String(key), values[key]); },
            removeItem: (key) => { delete values[key]; save(String(key), null); },
          };
          Object.defineProperty(window, 'localStorage', { value: storage });
        })();</script>
        """
        return Data(html.replacingCharacters(in: head, with: "<head>" + script).utf8)
    }

    private struct Write: Decodable {
        let key: String
        let value: String?
    }
}
