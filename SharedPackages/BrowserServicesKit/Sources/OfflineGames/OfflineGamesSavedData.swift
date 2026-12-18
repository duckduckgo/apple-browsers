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
import ObjectiveC
import WebKit

/// What the games saved: scores, initials and mute, as the strings they write to `window.localStorage`.
/// WebKit lists no website data record for duck://games, so the Fire button could never erase them
/// there. The served page gets a `localStorage` stand-in that keeps them here instead.
public struct OfflineGamesSavedData {

    static let path = "/storage"
    private static let defaultsKey = "com.duckduckgo.offline-games.saved-data"
    @MainActor private static var inMemoryKey: UInt8 = 0

    private let defaults: UserDefaults

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    /// Erases what the games saved outside burner windows, for every data store.
    public func erase() {
        for key in defaults.dictionaryRepresentation().keys where key == Self.defaultsKey || key.hasPrefix(Self.defaultsKey + ".") {
            defaults.removeObject(forKey: key)
        }
    }

    /// Erases what the games saved in the data store with this identifier, such as a Fire mode store being burned.
    public func erase(dataStoreIdentifier: UUID) {
        defaults.removeObject(forKey: Self.defaultsKey(for: dataStoreIdentifier))
    }

    @MainActor func values(for dataStore: WKWebsiteDataStore) -> [String: String] {
        guard let key = Self.storageKey(for: dataStore) else {
            return objc_getAssociatedObject(dataStore, &Self.inMemoryKey) as? [String: String] ?? [:]
        }
        return defaults.dictionary(forKey: key) as? [String: String] ?? [:]
    }

    /// The defaults key of a persistent store, nil for one that keeps nothing on disk. A store made
    /// with an identifier, like iOS Fire mode's, gets its own key, so it never shares with normal tabs.
    @MainActor private static func storageKey(for dataStore: WKWebsiteDataStore) -> String? {
        guard dataStore.isPersistent else { return nil }
        if #available(iOS 17, macOS 14, *), let identifier = dataStore.identifier {
            return defaultsKey(for: identifier)
        }
        return defaultsKey
    }

    private static func defaultsKey(for dataStoreIdentifier: UUID) -> String {
        defaultsKey + "." + dataStoreIdentifier.uuidString
    }

    /// Applies one `{"key": …, "value": … or null}` write from the games page. Refuses anything else.
    @MainActor func save(_ request: URLRequest, dataStore: WKWebsiteDataStore) -> Bool {
        guard request.httpMethod == "POST",
              request.mainDocumentURL?.scheme == OfflineGame.indexURL.scheme,
              request.mainDocumentURL?.host == OfflineGame.indexURL.host,
              let body = request.httpBody,
              let write = try? JSONDecoder().decode(Write.self, from: body) else { return false }
        var values = values(for: dataStore)
        values[write.key] = write.value
        if let key = Self.storageKey(for: dataStore) {
            defaults.set(values, forKey: key)
        } else {
            // Burner windows keep what their games save only as long as their data store lives.
            objc_setAssociatedObject(dataStore, &Self.inMemoryKey, values, .OBJC_ASSOCIATION_RETAIN_NONATOMIC)
        }
        return true
    }

    /// The page with a script ahead of the games' own that swaps `window.localStorage` for the stand-in,
    /// seeded with what was saved. The games only call getItem, setItem and removeItem on it. Games pages
    /// open at the same time pass each write to the others, as `localStorage` would.
    @MainActor func injectingStorage(into page: Data, dataStore: WKWebsiteDataStore) -> Data {
        guard let html = String(data: page, encoding: .utf8),
              let head = html.range(of: "<head>"),
              let json = try? JSONSerialization.data(withJSONObject: values(for: dataStore), options: [.sortedKeys]),
              // "</" would end the script element early.
              let seed = String(data: json, encoding: .utf8)?.replacingOccurrences(of: "</", with: "<\\/") else { return page }
        let script = """
        <script>(() => {
          const values = \(seed);
          const channel = new BroadcastChannel('ddg-games-storage');
          channel.onmessage = ({ data }) => { if (data.value === null) { delete values[data.key]; } else { values[data.key] = data.value; } };
          const save = (key, value) => {
            channel.postMessage({ key, value });
            fetch('\(Self.path)', { method: 'POST', body: JSON.stringify({ key, value }) }).catch(() => {});
          };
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
