//
//  SelectionToolsConfigPatch.swift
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

/// What the content-scope-scripts `selectionTools` feature may do, everywhere or on one page.
public enum SelectionToolsAvailability: Equatable, Sendable {
    /// The feature is off, or the page is one of DuckDuckGo's own.
    case unavailable
    /// The user hid the toolbar; the context menu's Duck.ai items still use the page's reports.
    case contextMenuOnly
    case toolbar

    public var pageConfig: SelectionToolsPageConfig {
        SelectionToolsPageConfig(self)
    }
}

/// What a page hears of the availability, pushed as `selectionToolsConfigChanged`. The actions stay native's.
public struct SelectionToolsPageConfig: Encodable, Equatable, Sendable {
    public let enabled: Bool
    public let showToolbar: Bool

    init(_ availability: SelectionToolsAvailability) {
        enabled = availability != .unavailable
        showToolbar = availability == .toolbar
    }
}

/// DuckDuckGo's own sites, Duck.ai above all, have their own ways to ask Duck.ai about text.
public enum SelectionToolsOwnSites {
    /// Subdomains included, as the feature's exceptions match them.
    public static let domains = ["duckduckgo.com", "duck.ai"]

    public static func contains(_ url: URL?) -> Bool {
        guard let host = url?.host?.lowercased() else { return false }
        return domains.contains { host == $0 || host.hasSuffix(".\($0)") }
    }
}

/// Writes the `selectionTools` entry into the config the isolated content-scope script is injected with.
///
/// The feature runs when the config has no entry for it, so the entry is always written: `disabled` unless the
/// feature is available, DuckDuckGo's own sites excepted, and `showToolbar` set from the user's setting. It never turns
/// the feature on: a remote `disabled` wins. Pages already open hear of changes through `selectionToolsConfigChanged`.
public struct SelectionToolsConfigPatch: CustomisedPrivacyConfigurationJSONGenerating {

    private let base: CustomisedPrivacyConfigurationJSONGenerating
    private let availability: () -> SelectionToolsAvailability

    public init(base: CustomisedPrivacyConfigurationJSONGenerating, availability: @escaping () -> SelectionToolsAvailability) {
        self.base = base
        self.availability = availability
    }

    public var privacyConfiguration: Data? {
        base.privacyConfiguration.flatMap { Self.cache.patched($0, availability: availability()) }
    }

    public static func apply(to config: Data, availability: SelectionToolsAvailability) -> Data? {
        guard var root = (try? JSONSerialization.jsonObject(with: config)) as? [String: Any] else { return nil }
        let featureName = PrivacyFeature.selectionTools.rawValue
        var features = root["features"] as? [String: Any] ?? [:]
        features[featureName] = entry(patching: features[featureName] as? [String: Any] ?? [:], availability: availability)
        root["features"] = features
        return try? JSONSerialization.data(withJSONObject: root)
    }

    static func entry(patching remote: [String: Any], availability: SelectionToolsAvailability) -> [String: Any] {
        var entry = remote
        let pageConfig = availability.pageConfig

        entry["state"] = pageConfig.enabled ? (entry["state"] ?? "enabled") : "disabled"

        var exceptions = entry["exceptions"] as? [[String: Any]] ?? []
        let exceptedDomains = Set(exceptions.compactMap { ($0["domain"] as? String)?.lowercased() })
        exceptions += SelectionToolsOwnSites.domains
            .filter { !exceptedDomains.contains($0) }
            .map { ["domain": $0, "reason": "DuckDuckGo's own sites ask Duck.ai about text their own way"] }
        entry["exceptions"] = exceptions

        // Merged into the remote settings, such as maxVisibleActions, rather than replacing them.
        var settings = entry["settings"] as? [String: Any] ?? [:]
        settings["showToolbar"] = pageConfig.showToolbar
        entry["settings"] = settings
        return entry
    }

    /// Every tab builds its own user scripts from the same config. Patching the full config takes about 10 ms, so it's
    /// done once per config and availability rather than once per tab.
    private static let cache = Cache()

    private final class Cache: @unchecked Sendable {
        private let lock = NSLock()
        private var last: (config: Data, availability: SelectionToolsAvailability, patched: Data?)?

        func patched(_ config: Data, availability: SelectionToolsAvailability) -> Data? {
            lock.lock()
            defer { lock.unlock() }
            if let last, last.availability == availability, last.config == config {
                return last.patched
            }
            let patched = SelectionToolsConfigPatch.apply(to: config, availability: availability)
            last = (config, availability, patched)
            return patched
        }
    }
}
