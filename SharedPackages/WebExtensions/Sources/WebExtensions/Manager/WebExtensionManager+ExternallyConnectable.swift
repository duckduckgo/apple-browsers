//
//  WebExtensionManager+ExternallyConnectable.swift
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

/// Answers `WebExtensionExternallyConnectableScript`, which lets websites name an extension by its
/// Chrome identifier.
@available(macOS 15.4, iOS 18.4, *)
@MainActor
extension WebExtensionManager {

    /// The unique identifier of the loaded third-party extension whose Chrome identifier is
    /// `chromeExtensionIdentifier`, if that extension lists `frameURL` in its manifest's
    /// `externally_connectable.matches`.
    ///
    /// The Chrome identifier follows the rules of native messaging: the Web Store identifier of a Web
    /// Store install, otherwise the one derived from the manifest `key`, and none when the two disagree.
    /// A frame no extension lists learns nothing.
    public func externallyConnectableExtensionIdentifier(chromeExtensionIdentifier: String, frameURL: URL) -> String? {
        externallyConnectableContexts(for: frameURL).first { context in
            chromeIdentifier(of: context) == chromeExtensionIdentifier
        }?.uniqueIdentifier
    }

    /// Whether a loaded third-party extension lists `frameURL` in its manifest's
    /// `externally_connectable.matches`.
    public func isExternallyConnectable(frameURL: URL) -> Bool {
        !externallyConnectableContexts(for: frameURL).isEmpty
    }

    /// Answers a `WebExtensionExternallyConnectableScript` request with the frame's URL as WebKit reports it,
    /// never one the page supplies. A body with an `extensionId` string gets
    /// ``externallyConnectableExtensionIdentifier(chromeExtensionIdentifier:frameURL:)``, or `nil`; any other
    /// body gets ``isExternallyConnectable(frameURL:)``.
    public func handleExternallyConnectableMessage(_ message: WKScriptMessage, replyHandler: @escaping (Any?, String?) -> Void) {
        let chromeExtensionIdentifier = (message.body as? [String: Any])?["extensionId"] as? String
        guard let frameURL = message.frameInfo.request.url else {
            replyHandler(chromeExtensionIdentifier == nil ? false : nil, nil)
            return
        }
        if let chromeExtensionIdentifier {
            replyHandler(externallyConnectableExtensionIdentifier(chromeExtensionIdentifier: chromeExtensionIdentifier,
                                                                  frameURL: frameURL), nil)
        } else {
            replyHandler(isExternallyConnectable(frameURL: frameURL), nil)
        }
    }

    /// Loaded third-party extensions whose `externally_connectable.matches` list `frameURL`. Patterns
    /// WebKit can't parse are skipped, as WebKit skips them.
    private func externallyConnectableContexts(for frameURL: URL) -> [WKWebExtensionContext] {
        controller.extensionContexts.filter { context in
            guard context.needsChromeCompatibility,
                  let externallyConnectable = context.webExtension.manifest["externally_connectable"] as? [String: Any],
                  let matches = externallyConnectable["matches"] as? [Any] else {
                return false
            }
            return matches.contains { match in
                guard let pattern = match as? String, !pattern.isEmpty,
                      let matchPattern = try? WKWebExtension.MatchPattern(string: pattern) else {
                    return false
                }
                return matchPattern.matches(frameURL)
            }
        }
    }

    private func chromeIdentifier(of context: WKWebExtensionContext) -> String? {
        let storeIdentity = installationStore.installedExtension(withUniqueIdentifier: context.uniqueIdentifier)?.storeIdentity
        let webStoreIdentifier = storeIdentity?.store == .chromeWebStore ? storeIdentity?.id : nil
        return try? context.webExtension.chromeIdentifier(webStoreIdentifier: webStoreIdentifier)
    }
}
