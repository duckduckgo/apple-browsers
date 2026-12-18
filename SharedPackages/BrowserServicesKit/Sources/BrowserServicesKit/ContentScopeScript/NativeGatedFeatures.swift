//
//  NativeGatedFeatures.swift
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
import PrivacyConfig

/// Content-scope-scripts features that run when the injected config has no entry for them, even on sites with
/// protections off, yet do nothing useful unless native code listens. Every injected config gets them off, so a web
/// view that never asked for one doesn't run it.
enum NativeGatedFeatures {

    /// Each feature with the entry that turns it off.
    private static let offEntries: [String: @Sendable () -> [String: Any]] = [
        PrivacyFeature.selectionTools.rawValue: { SelectionToolsConfigPatch.entry(patching: [:], availability: .unavailable) }
    ]

    /// `config` with the off entry added for each feature it has no entry for. An entry already there, written by
    /// the app or the remote config, is kept as it is.
    static func disableMissing(in config: Data) -> Data {
        cache.result(for: config)
    }

    private static func addOffEntries(to config: Data) -> Data {
        guard var root = (try? JSONSerialization.jsonObject(with: config)) as? [String: Any] else { return config }
        var features = root["features"] as? [String: Any] ?? [:]
        let missing = offEntries.filter { features[$0.key] == nil }
        guard !missing.isEmpty else { return config }

        for (feature, offEntry) in missing {
            features[feature] = offEntry()
        }
        root["features"] = features
        return (try? JSONSerialization.data(withJSONObject: root)) ?? config
    }

    /// Every tab builds its scripts from the same few configs, and reading a full config takes milliseconds.
    private static let cache = Cache()

    private final class Cache: @unchecked Sendable {
        // A tab injects two configs and a few other web views one each, so this keeps the ones in use.
        private static let capacity = 4

        private let lock = NSLock()
        private var recent: [(config: Data, result: Data)] = []

        func result(for config: Data) -> Data {
            lock.lock()
            defer { lock.unlock() }
            if let index = recent.firstIndex(where: { $0.config == config }) {
                let hit = recent.remove(at: index)
                recent.append(hit)
                return hit.result
            }
            let result = NativeGatedFeatures.addOffEntries(to: config)
            recent.append((config, result))
            if recent.count > Self.capacity {
                recent.removeFirst()
            }
            return result
        }
    }
}
