//
//  WebExtensionManager+AdBlockingSiteAccess.swift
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

import Combine
import ConcurrencyExtensions
import Foundation
import os.log
import PrivacyConfig
import WebKit

/// The sites the ad blocking extension may inject its content scripts on, as match pattern strings.
///
/// The bundled extension's content scripts match every URL, and WebKit injects them only where the
/// context is granted access, so these grants decide where the scriptlets run.
struct AdBlockingSiteAccess: Equatable {

    static let youTubePatterns: Set<String> = ["*://*.youtube.com/*", "*://*.youtube-nocookie.com/*"]
    static let youTubeOnly = AdBlockingSiteAccess(granted: youTubePatterns, denied: [])

    let granted: Set<String>
    let denied: Set<String>

    init(granted: Set<String>, denied: Set<String>) {
        self.granted = granted
        self.denied = denied
    }

    /// Grants each video site and its subdomains, except where the user or config turned protections off,
    /// like Android's `RealAdBlockingVideoSites`. YouTube ignores protections.
    init(videoSites: [String], userUnprotectedDomains: [String], tempUnprotectedDomains: [String]) {
        let userUnprotected = userUnprotectedDomains.map { $0.lowercased() }
        // Like `isTempUnprotected`, which never matches a single-label entry such as "com".
        let tempUnprotected = tempUnprotectedDomains.map { $0.lowercased() }.filter { $0.contains(".") }
        var granted = Self.youTubePatterns
        var denied = Set<String>()

        for site in Set(videoSites.map { $0.lowercased() }) where Self.isHostname(site) {
            guard !tempUnprotected.contains(where: { site.isSameOrSubdomain(of: $0) }) else { continue }
            // User-unprotected domains match exactly, temporarily unprotected ones include subdomains.
            let siteDenials = userUnprotected.filter { $0.isSameOrSubdomain(of: site) }.map { (host: $0, pattern: "*://\($0)/*") }
                + tempUnprotected.filter { $0.isSameOrSubdomain(of: site) }.map { (host: $0, pattern: "*://*.\($0)/*") }
            // A denial that can't be expressed as a pattern leaves the site without access.
            guard siteDenials.allSatisfy({ Self.isHostname($0.host) }) else { continue }
            granted.insert("*://*.\(site)/*")
            denied.formUnion(siteDenials.map(\.pattern))
        }
        self.init(granted: granted, denied: denied)
    }

    private static func isHostname(_ string: String) -> Bool {
        !string.isEmpty && !string.hasPrefix(".") && !string.hasSuffix(".") && !string.contains("..")
            && string.allSatisfy { ($0.isASCII && ($0.isLetter || $0.isNumber)) || $0 == "-" || $0 == "." }
    }
}

private extension String {
    func isSameOrSubdomain(of domain: String) -> Bool {
        self == domain || hasSuffix("." + domain)
    }
}

/// Keeps the ad blocking extension's site access in step with privacy config and the user's allowlist.
@MainActor
final class AdBlockingSiteAccessObserver {

    let currentAccess: () -> AdBlockingSiteAccess
    private var cancellable: AnyCancellable?

    init(currentAccess: @escaping () -> AdBlockingSiteAccess,
         changes: AnyPublisher<Void, Never>,
         onChange: @escaping @MainActor () -> Void) {
        self.currentAccess = currentAccess
        cancellable = changes.sink {
            DispatchQueue.main.asyncOrNow { onChange() }
        }
    }
}

@available(macOS 15.4, iOS 18.4, *)
extension WebExtensionManager {

    /// Starts gating the ad blocking extension's video sites on the `adBlockingExtension.videoSites`
    /// subfeature and on the protection status of each site.
    @MainActor
    public func installAdBlockingSiteAccess(privacyConfigurationManager: PrivacyConfigurationManaging) {
        guard adBlockingSiteAccessObserver == nil else { return }
        adBlockingSiteAccessObserver = AdBlockingSiteAccessObserver(
            currentAccess: { [privacyConfigurationManager] in
                WebExtensionManager.adBlockingSiteAccess(privacyConfig: privacyConfigurationManager.privacyConfig)
            },
            changes: privacyConfigurationManager.updatesPublisher
                .merge(with: privacyConfigurationManager.userUnprotectedDomainsPublisher)
                .eraseToAnyPublisher()
        ) { [weak self] in
            self?.applyAdBlockingSiteAccessToLoadedExtension()
        }
        applyAdBlockingSiteAccessToLoadedExtension()
    }

    static func adBlockingSiteAccess(privacyConfig: PrivacyConfiguration) -> AdBlockingSiteAccess {
        guard privacyConfig.isSubfeatureEnabled(AdBlockingExtensionSubfeature.videoSites) else { return .youTubeOnly }
        let settings = privacyConfig.settings(for: AdBlockingExtensionSubfeature.videoSites)
            .flatMap { $0.data(using: .utf8) }
            .flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }
        let videoSites = (settings?["domains"] as? [Any])?.compactMap { $0 as? String } ?? []
        return AdBlockingSiteAccess(videoSites: videoSites,
                                    userUnprotectedDomains: privacyConfig.userUnprotectedDomains,
                                    tempUnprotectedDomains: privacyConfig.tempUnprotectedDomains)
    }

    @MainActor
    private func applyAdBlockingSiteAccessToLoadedExtension() {
        guard let context = controller.extensionContexts.first(where: { $0.duckDuckGoWebExtensionType == .adBlockingExtension }) else { return }
        applyAdBlockingSiteAccess(to: context)
    }

    /// Replaces the grants every trusted extension gets, `<all_urls>` included, with `AdBlockingSiteAccess`.
    /// The YouTube grants cover the hosts the manifest requests.
    @MainActor
    func applyAdBlockingSiteAccess(to context: WKWebExtensionContext) {
        Self.apply(adBlockingSiteAccessObserver?.currentAccess() ?? .youTubeOnly, to: context)
    }

    @MainActor
    static func apply(_ access: AdBlockingSiteAccess, to context: WKWebExtensionContext) {
        guard let patterns = matchPatterns(for: access) ?? matchPatterns(for: .youTubeOnly) else { return }
        let (granted, denied) = patterns
        let grantedStrings = Set(granted.map(\.string))
        let deniedStrings = Set(denied.map(\.string))
        guard Set(context.grantedPermissionMatchPatterns.keys.map(\.string)) != grantedStrings
                || Set(context.deniedPermissionMatchPatterns.keys.map(\.string)) != deniedStrings else { return }

        // In WebKit a new grant drops the denials it covers, so stale entries go first and denials last.
        for pattern in context.grantedPermissionMatchPatterns.keys where !grantedStrings.contains(pattern.string) {
            context.setPermissionStatus(.unknown, for: pattern)
        }
        for pattern in context.deniedPermissionMatchPatterns.keys where !deniedStrings.contains(pattern.string) {
            context.setPermissionStatus(.unknown, for: pattern)
        }
        granted.forEach { context.setPermissionStatus(.grantedExplicitly, for: $0) }
        denied.forEach { context.setPermissionStatus(.deniedExplicitly, for: $0) }
        Logger.webExtensions.debug("🛡️ Ad blocking site access: \(grantedStrings.count) granted, \(deniedStrings.count) denied")
    }

    private static func matchPatterns(for access: AdBlockingSiteAccess) -> ([WKWebExtension.MatchPattern], [WKWebExtension.MatchPattern])? {
        do {
            return (try access.granted.map { try WKWebExtension.MatchPattern(string: $0) },
                    try access.denied.map { try WKWebExtension.MatchPattern(string: $0) })
        } catch {
            Logger.webExtensions.error("❌ Invalid ad blocking site access pattern: \(error.localizedDescription, privacy: .public)")
            return nil
        }
    }
}
