//
//  ChromeWebStoreCatalog.swift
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

public enum ChromeWebStoreID: String, CaseIterable, Codable {
    case bitwarden = "nngceckbapebfimnlniiiahkandclblb"
    case onePassword = "aeblfdkhhhdcdjpifhhbdiojplfjncoa"
    case iCloudPasswords = "pejdijmoenmkgeppbflobdenhhabjlaj"
    case lastPass = "hdokiejnpimakedhajhdlcegeplioahd"
    case protonPass = "ghmbeldphafepmbegfdlkpapadhbakde"
    case dashlane = "fdjamakpfbbddfjaooikfcpapjohcfmg"
    case nordPass = "eiaeiblijfjekdanodkjadfinkhbfgcd"
    case roboForm = "pnlccmojcmeohlpggmfnbbiapkmbliob"

    /// Password managers that take over DuckDuckGo autofill while they are loaded, because they never
    /// turn `chrome.privacy.services.passwordSavingEnabled` off to become the default password manager.
    /// Proton Pass can, but only after the user grants its optional `privacy` permission.
    public static let takingOverAutofillWhileLoaded: Set<ChromeWebStoreID> = [.lastPass, .protonPass]

    /// Catalog entries that pixels use to name an extension the remote catalog doesn't list. Proton Pass,
    /// Dashlane, NordPass and RoboForm are installed only through the Web Store's override for internal
    /// users, so pixels would report them as `other` without this.
    public static let pixelEntriesOutsideTheCatalog: [String: ExtensionsCatalogSubfeature] = [
        ChromeWebStoreID.protonPass.rawValue: .protonPass,
        ChromeWebStoreID.dashlane.rawValue: .dashlane,
        ChromeWebStoreID.nordPass.rawValue: .nordPass,
        ChromeWebStoreID.roboForm.rawValue: .roboForm
    ]
}

public struct ChromeWebStoreListing: Equatable, Identifiable {
    public let entry: ExtensionsCatalogSubfeature
    public let name: String
    /// The brand name without the store's marketing suffix. Same as `name` when the catalog has none.
    public let shortName: String
    public let publisher: String
    public let publisherURL: URL?
    public let iconURL: URL?
    public let storeURL: URL

    public var id: String { entry.rawValue }

    public var isPasswordManager: Bool {
        switch entry {
        case .bitwarden, .onePassword, .lastPass, .iCloudPasswords, .protonPass, .dashlane, .nordPass, .roboForm: true
        case .darkReader: false
        }
    }
}

public enum ChromeWebStoreStatus: String, Codable {
    case installable, installed, unsupported, unknown
}

public enum ChromeWebStoreError: Error {
    case invalidRequest, unavailable, invalidPackage, invalidSignature, unsupportedManifest, downloadFailed
}

public enum ChromeWebStoreURL {
    public static let host = "chromewebstore.google.com"
    public static let prodversionQueryItem = URLQueryItem(name: "prodversion", value: "154.0.0.0")

    public static func isValidExtensionID(_ identifier: String) -> Bool {
        identifier.utf8.count == 32 && identifier.utf8.allSatisfy { (97...112).contains($0) }
    }

    public static func downloadURL(for identifier: String) throws -> URL {
        try serviceURL(for: identifier, response: "redirect", installedVersion: nil)
    }

    static func updateCheckURL(for identifier: String, installedVersion: String) throws -> URL {
        try serviceURL(for: identifier, response: "updatecheck", installedVersion: installedVersion)
    }

    private static func serviceURL(for identifier: String, response: String, installedVersion: String?) throws -> URL {
        guard isValidExtensionID(identifier) else { throw ChromeWebStoreError.invalidRequest }
        // Discovery reports the installed version; only package downloads use the on-demand source.
        let extensionParameters = installedVersion.map { "&v=\($0)" } ?? "&installsource=ondemand"
        var components = URLComponents()
        components.scheme = "https"
        components.host = "clients2.google.com"
        components.path = "/service/update2/crx"
        components.queryItems = [
            URLQueryItem(name: "response", value: response),
            Self.prodversionQueryItem,
            URLQueryItem(name: "acceptformat", value: "crx3"),
            URLQueryItem(name: "x", value: "id=\(identifier)\(extensionParameters)&uc")
        ]
        guard let url = components.url else { throw ChromeWebStoreError.invalidRequest }
        return url
    }

    public static func isValidDownloadURL(_ url: URL, for identifier: String) -> Bool {
        guard let expected = try? downloadURL(for: identifier),
              let actual = URLComponents(url: url, resolvingAgainstBaseURL: false),
              let canonical = URLComponents(url: expected, resolvingAgainstBaseURL: false),
              actual.scheme == canonical.scheme, actual.host == canonical.host, actual.path == canonical.path,
              actual.port == nil, actual.user == nil, actual.password == nil, actual.fragment == nil,
              let query = actual.queryItems, query.count == canonical.queryItems?.count else { return false }
        return Set(query) == Set(canonical.queryItems ?? [])
    }

    static func isAllowedDownloadDestination(_ url: URL) -> Bool {
        guard url.scheme == "https", url.user == nil, url.password == nil,
              url.port == nil || url.port == 443 else { return false }
        return ["clients2.google.com", "clients2.googleusercontent.com"].contains(url.host ?? "")
    }
}

@MainActor
public protocol ChromeWebStoreCatalogProviding {
    /// Identifiers of all web extensions supported by the browser, in catalog order.
    var extensionIDs: [String] { get }

    /// Checks if the web extension with a given `identifier` is supported by the browser.
    func contains(_ identifier: String) -> Bool

    /// Checks if the Chrome Web Store may show the extension as installable and install it. This is
    /// `contains(_:)`, plus the Web Store's "Internal override" for internal users.
    func allowsInstallation(of identifier: String) -> Bool

    /// The catalog's entry for the extension with the Chrome Web Store `identifier`, such as `.bitwarden`,
    /// whether or not the catalog offers it right now. `nil` for an extension the catalog doesn't list.
    func catalogEntry(of identifier: String) -> ExtensionsCatalogSubfeature?

    /// The entry's store listing, or `nil` when its `name` or `cwsUri` is missing.
    func listing(of subfeature: ExtensionsCatalogSubfeature) -> ChromeWebStoreListing?
}

public extension ChromeWebStoreCatalogProviding {
    func contains(_ identifier: String) -> Bool {
        ChromeWebStoreURL.isValidExtensionID(identifier) && extensionIDs.contains(identifier)
    }

    func allowsInstallation(of identifier: String) -> Bool {
        contains(identifier)
    }

    func catalogEntry(of identifier: String) -> ExtensionsCatalogSubfeature? {
        nil
    }
}

/// This class uses configuration from Privacy Config to decide about supported extensions.
@MainActor
public final class ChromeWebStoreCatalog: ChromeWebStoreCatalogProviding {

    private let configurationManager: PrivacyConfigurationManaging
    private let isExtensionsEnabled: @MainActor () -> Bool
    private let isAppStoreBuild: Bool
    private let unsupportedExtensionIDs: Set<String>

    /// - Parameter isExtensionsEnabled: Whether extension management is on for this user. The catalog is empty while it returns false.
    /// - Parameter isAppStoreBuild: Whether the app is the App Store build, which also leaves out `appStoreHiddenExtensionIds`.
    /// - Parameter unsupportedExtensionIDs: Extensions to leave out whatever the configuration says, such as ones the OS can't run.
    public init(
        configurationManager: PrivacyConfigurationManaging,
        isExtensionsEnabled: @escaping @MainActor () -> Bool,
        isAppStoreBuild: Bool = false,
        unsupportedExtensionIDs: Set<String> = []
    ) {
        self.configurationManager = configurationManager
        self.isExtensionsEnabled = isExtensionsEnabled
        self.isAppStoreBuild = isAppStoreBuild
        self.unsupportedExtensionIDs = unsupportedExtensionIDs
    }

    public var extensionIDs: [String] {
        let config = configurationManager.privacyConfig
        guard let excluded = excludedExtensionIDs(in: config) else { return [] }

        // Each extension is its own subfeature, so Privacy Config evaluates its state,
        // rollout and minimum version. Subfeatures this build doesn't know are ignored.
        let entries: [(id: String, order: Double)] = ExtensionsCatalogSubfeature.allCases.compactMap { subfeature in
            guard config.isSubfeatureEnabled(subfeature),
                  let settings = Self.settings(of: subfeature, in: config),
                  let id = settings["id"] as? String,
                  ChromeWebStoreURL.isValidExtensionID(id), !excluded.contains(id) else { return nil }
            return (id, (settings["order"] as? NSNumber)?.doubleValue ?? .infinity)
        }

        // Ascending `order`; entries without one sort last, ties keep declaration order.
        return entries.enumerated()
            .sorted { ($0.element.order, $0.offset) < ($1.element.order, $1.offset) }
            .map(\.element.id)
    }

    /// Internal users also get extensions outside the catalog: the Web Store's "Internal override" link
    /// offers them on internal builds. The catalog's gates and exclusions still apply.
    public func allowsInstallation(of identifier: String) -> Bool {
        if contains(identifier) { return true }
        guard configurationManager.internalUserDecider.isInternalUser,
              ChromeWebStoreURL.isValidExtensionID(identifier),
              let excluded = excludedExtensionIDs(in: configurationManager.privacyConfig) else { return false }
        return !excluded.contains(identifier)
    }

    /// The extensions the store must not offer, or `nil` when it offers none.
    private func excludedExtensionIDs(in config: PrivacyConfiguration) -> Set<String>? {
        // Store integration remains available when site privacy protections are off,
        // matching C-S-S platformSpecificFeatures. Explicit feature exceptions still apply.
        guard config.isEnabled(featureKey: .chromeWebstorePatching),
              !config.isInExceptionList(domain: ChromeWebStoreURL.host, forFeature: .chromeWebstorePatching),
              isExtensionsEnabled() else { return nil }

        let featureSettings = config.settings(for: .extensionManagement)
        var excluded = Set(featureSettings["hiddenExtensionIds"] as? [String] ?? [])
            .union(featureSettings["disabledExtensionIds"] as? [String] ?? [])
            .union(unsupportedExtensionIDs)
        // Extensions that need what the App Store sandbox doesn't allow, such as iCloud Passwords and its
        // native messaging host. Only macOS reads this key, so the Windows browser ignores it.
        if isAppStoreBuild {
            excluded.formUnion(featureSettings["appStoreHiddenExtensionIds"] as? [String] ?? [])
        }
        return excluded
    }

    public func catalogEntry(of identifier: String) -> ExtensionsCatalogSubfeature? {
        let config = configurationManager.privacyConfig
        return ExtensionsCatalogSubfeature.allCases.first { subfeature in
            Self.settings(of: subfeature, in: config)?["id"] as? String == identifier
        }
    }

    public func listing(of subfeature: ExtensionsCatalogSubfeature) -> ChromeWebStoreListing? {
        guard let settings = Self.settings(of: subfeature, in: configurationManager.privacyConfig),
              let name = settings["name"] as? String,
              let storeURL = (settings["cwsUri"] as? String).flatMap(URL.init(string:)) else { return nil }

        return ChromeWebStoreListing(entry: subfeature,
                                     name: name,
                                     shortName: settings["shortName"] as? String ?? name,
                                     publisher: settings["publisher"] as? String ?? "",
                                     publisherURL: (settings["publisherUri"] as? String).flatMap(URL.init(string:)),
                                     iconURL: (settings["iconUri"] as? String).flatMap(URL.init(string:)),
                                     storeURL: storeURL)
    }

    private static func settings(of subfeature: ExtensionsCatalogSubfeature, in config: PrivacyConfiguration) -> [String: Any]? {
        guard let settingsJSON = config.settings(for: subfeature),
              let data = settingsJSON.data(using: .utf8) else { return nil }
        return try? JSONSerialization.jsonObject(with: data) as? [String: Any]
    }
}
