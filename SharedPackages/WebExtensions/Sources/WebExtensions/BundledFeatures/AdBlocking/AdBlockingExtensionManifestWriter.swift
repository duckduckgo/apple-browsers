//
//  AdBlockingExtensionManifestWriter.swift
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

/// Writes the ad blocking extension's `manifest.json` from its signed `extension-manifest.json`.
///
/// The signed manifest puts each content script and each ruleset in a `group`. The written manifest keeps
/// the content scripts whose group is on and enables only the rulesets whose group is on. An entry in any
/// other group, or in none, never runs.
///
/// `permissions` and `host_permissions` are capped at the bundled package's manifest, and
/// `browser_specific_settings.duckduckgo` comes from it too, as without it the extension would be
/// treated as a third-party one (see `WebExtensionBackgroundPagePatcher`).
@available(macOS 15.4, iOS 18.4, *)
public struct AdBlockingExtensionManifestWriter: AdBlockingExtensionManifestWriting {

    static let signedManifestFilename = "extension-manifest.json"
    private static let manifestFilename = "manifest.json"

    private enum Group {
        static let adBlocking = "adBlocking"
        static let allUsers = "allUsers"
    }

    private enum ManifestKey {
        static let group = "group"
        static let contentScripts = "content_scripts"
        static let declarativeNetRequest = "declarative_net_request"
        static let ruleResources = "rule_resources"
        static let enabled = "enabled"
        static let permissions = "permissions"
        static let hostPermissions = "host_permissions"
        static let browserSpecificSettings = "browser_specific_settings"
        static let duckduckgo = "duckduckgo"
    }

    private let bundledExtensionURL: URL?
    private let fileManager: FileManager
    private let state: @MainActor () -> AdBlockingExtensionState

    /// - Parameter state: Read on the main actor, where the app updates the ad blocking state.
    public init(bundledExtensionURL: URL? = EmbeddedWebExtensionRegistry.descriptor(for: .adBlockingExtension)?.bundledURL,
                fileManager: FileManager = .default,
                state: @escaping @MainActor () -> AdBlockingExtensionState) {
        self.bundledExtensionURL = bundledExtensionURL
        self.fileManager = fileManager
        self.state = state
    }

    /// Does nothing when the folder has no signed manifest, e.g. an installation of an older package.
    public func writeManifest(in extensionDirectory: URL) async throws -> Bool {
        let signedManifestURL = extensionDirectory.appendingPathComponent(Self.signedManifestFilename)
        guard fileManager.fileExists(atPath: signedManifestURL.path) else { return false }

        guard let signedManifest = try JSONSerialization.jsonObject(with: Data(contentsOf: signedManifestURL)) as? [String: Any],
              let bundledExtensionURL else {
            throw WebExtensionError.invalidManifest
        }
        let bundledManifest = try WebExtensionMetadata.manifest(inZipAt: bundledExtensionURL)
        let manifest = Self.manifest(from: signedManifest, cappedBy: bundledManifest, for: await state())

        // Compared as JSON, so a file that differs only in formatting, like the bundled one, isn't rewritten.
        let manifestURL = extensionDirectory.appendingPathComponent(Self.manifestFilename)
        if let existingData = try? Data(contentsOf: manifestURL),
           let existing = try? JSONSerialization.jsonObject(with: existingData) as? NSDictionary,
           existing.isEqual(to: manifest) {
            return false
        }
        let data = try JSONSerialization.data(withJSONObject: manifest, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
        try data.write(to: manifestURL, options: .atomic)
        return true
    }

    private static func manifest(from signedManifest: [String: Any],
                                 cappedBy bundledManifest: [String: Any],
                                 for state: AdBlockingExtensionState) -> [String: Any] {
        var groupsOn: Set<String> = []
        if state.adBlocking { groupsOn.insert(Group.adBlocking) }
        if state.allUsers { groupsOn.insert(Group.allUsers) }
        func isOn(_ entry: [String: Any]) -> Bool {
            (entry[ManifestKey.group] as? String).map { groupsOn.contains($0) } ?? false
        }

        var manifest = signedManifest

        let contentScripts = entries(in: manifest[ManifestKey.contentScripts])
            .filter(isOn)
            .map { entry in
                var entry = entry
                entry[ManifestKey.group] = nil
                return entry
            }
        manifest[ManifestKey.contentScripts] = contentScripts.isEmpty ? nil : contentScripts

        if var declarativeNetRequest = manifest[ManifestKey.declarativeNetRequest] as? [String: Any] {
            declarativeNetRequest[ManifestKey.ruleResources] = entries(in: declarativeNetRequest[ManifestKey.ruleResources])
                .map { resource in
                    var resource = resource
                    resource[ManifestKey.enabled] = isOn(resource)
                    resource[ManifestKey.group] = nil
                    return resource
                }
            manifest[ManifestKey.declarativeNetRequest] = declarativeNetRequest
        }

        for key in [ManifestKey.permissions, ManifestKey.hostPermissions] {
            let allowed = Set(strings(in: bundledManifest[key]))
            let capped = strings(in: manifest[key]).filter { allowed.contains($0) }
            manifest[key] = capped.isEmpty ? nil : capped
        }

        var browserSpecificSettings = manifest[ManifestKey.browserSpecificSettings] as? [String: Any] ?? [:]
        browserSpecificSettings[ManifestKey.duckduckgo] = (bundledManifest[ManifestKey.browserSpecificSettings] as? [String: Any])?[ManifestKey.duckduckgo]
        manifest[ManifestKey.browserSpecificSettings] = browserSpecificSettings

        return manifest
    }

    private static func entries(in value: Any?) -> [[String: Any]] {
        (value as? [Any])?.compactMap { $0 as? [String: Any] } ?? []
    }

    private static func strings(in value: Any?) -> [String] {
        (value as? [Any])?.compactMap { $0 as? String } ?? []
    }
}
