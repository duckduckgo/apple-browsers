//
//  ExtensionManifestWriter.swift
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

/// Writes an installed extension's `manifest.json` from the signed `extension-manifest.json` that the
/// scriptlet installer copies into its folder.
///
/// The extension's background registers the content scripts and switches the rulesets for the groups
/// the app reports as on, so the written manifest has no `content_scripts`, every ruleset starts off,
/// and no entry keeps its `group`. Permissions and host permissions are capped at the bundled package's,
/// so a signed manifest can't give the extension more than the app shipped with.
@available(macOS 15.4, iOS 18.4, *)
public struct ExtensionManifestWriter: ExtensionManifestWriting {

    private static let signedManifestFilename = "extension-manifest.json"
    private static let manifestFilename = "manifest.json"

    private enum ManifestKey {
        static let contentScripts = "content_scripts"
        static let declarativeNetRequest = "declarative_net_request"
        static let ruleResources = "rule_resources"
        static let enabled = "enabled"
        static let group = "group"
        static let permissions = "permissions"
        static let hostPermissions = "host_permissions"
        static let browserSpecificSettings = "browser_specific_settings"
    }

    private static let nativeMessagingPermission = "nativeMessaging"

    private let bundledExtensionURL: (DuckDuckGoWebExtensionType) -> URL?

    public init() {
        self.init(bundledExtensionURL: { EmbeddedWebExtensionRegistry.descriptor(for: $0)?.bundledURL })
    }

    init(bundledExtensionURL: @escaping (DuckDuckGoWebExtensionType) -> URL?) {
        self.bundledExtensionURL = bundledExtensionURL
    }

    public func writeManifest(for type: DuckDuckGoWebExtensionType, in extensionDirectory: URL) throws -> Bool {
        let signedManifestURL = extensionDirectory.appendingPathComponent(Self.signedManifestFilename)
        guard FileManager.default.fileExists(atPath: signedManifestURL.path) else {
            return false
        }

        guard let signedManifest = try JSONSerialization.jsonObject(with: Data(contentsOf: signedManifestURL)) as? [String: Any],
              let bundledURL = bundledExtensionURL(type) else {
            throw WebExtensionError.invalidManifest
        }
        let bundledManifest = try WebExtensionMetadata.manifest(inZipAt: bundledURL)

        let manifest = Self.manifest(from: signedManifest, cappedAt: bundledManifest)
        let data = try JSONSerialization.data(withJSONObject: manifest, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
        return try write(data, to: extensionDirectory.appendingPathComponent(Self.manifestFilename))
    }

    private static func manifest(from signedManifest: [String: Any], cappedAt bundledManifest: [String: Any]) -> [String: Any] {
        var manifest = signedManifest
        manifest.removeValue(forKey: ManifestKey.contentScripts)

        // After dropping the content scripts, rulesets are the only entries with a `group`.
        if var declarativeNetRequest = manifest[ManifestKey.declarativeNetRequest] as? [String: Any],
           let ruleResources = declarativeNetRequest[ManifestKey.ruleResources] as? [[String: Any]] {
            declarativeNetRequest[ManifestKey.ruleResources] = ruleResources.map { ruleResource in
                var ruleResource = ruleResource
                ruleResource.removeValue(forKey: ManifestKey.group)
                ruleResource[ManifestKey.enabled] = false
                return ruleResource
            }
            manifest[ManifestKey.declarativeNetRequest] = declarativeNetRequest
        }

        for key in [ManifestKey.permissions, ManifestKey.hostPermissions] {
            let bundled = bundledManifest[key] as? [String] ?? []
            var capped = (signedManifest[key] as? [String] ?? []).filter(bundled.contains)
            // The background asks the app for the groups over native messaging, which only Apple's package
            // adds, so the signed manifest doesn't list it.
            if key == ManifestKey.permissions,
               bundled.contains(Self.nativeMessagingPermission),
               !capped.contains(Self.nativeMessagingPermission) {
                capped.append(Self.nativeMessagingPermission)
            }
            if capped.isEmpty {
                manifest.removeValue(forKey: key)
            } else {
                manifest[key] = capped
            }
        }

        // Without `browser_specific_settings.duckduckgo` the extension isn't recognised as ours.
        manifest[ManifestKey.browserSpecificSettings] = bundledManifest[ManifestKey.browserSpecificSettings]

        return manifest
    }

    /// Writes `data` to `url` unless the file already holds exactly that.
    /// - Returns: `true` when the file was written.
    private func write(_ data: Data, to url: URL) throws -> Bool {
        if let existingData = try? Data(contentsOf: url), existingData == data {
            return false
        }
        try data.write(to: url, options: .atomic)
        return true
    }
}
