//
//  URLExtension.swift
//
//  Copyright © 2020 DuckDuckGo. All rights reserved.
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

import AppKit
import AppKitExtensions
import BrowserServicesKit
import Common
import FoundationExtensions
import Foundation
import OfflineGames
import os.log
import Persistence
import URLPredictor

import PixelKit

extension URL.NavigationalScheme {

    static let javascript = URL.NavigationalScheme(rawValue: "javascript")

    /// Custom `WKURLSchemeHandler` scheme for debug / UI-test pages (`debug://<identifier>`).
    static let debug = URL.NavigationalScheme(rawValue: "debug")

    static var validSchemes: [URL.NavigationalScheme] {
        return [.http, .https, .file]
    }

    /// HTTP or HTTPS
    var isHypertextScheme: Bool {
        Self.hypertextSchemes.contains(self)
    }

}

extension URL {

    // MARK: - Local

    /**
     * Returns a URL pointing to `${HOME}/Library`, regardless of whether the app is sandboxed or not.
     */
    static var nonSandboxLibraryDirectoryURL: URL {
        if NSApp.isSandboxed {
            return FileManager.default.homeDirectoryForCurrentUser.deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        }
        return FileManager.default.urls(for: .libraryDirectory, in: .userDomainMask).first!
    }

    static var nonSandboxHomeDirectory: URL {
        if NSApp.isSandboxed {
            return FileManager.default.homeDirectoryForCurrentUser
                .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        }
        return FileManager.default.homeDirectoryForCurrentUser
    }

    /**
     * Returns a URL pointing to `${HOME}/Library/Application Support`, regardless of whether the app is sandboxed or not.
     */
    static var nonSandboxApplicationSupportDirectoryURL: URL {
        guard NSApp.isSandboxed else {
            return FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
        }
        return nonSandboxLibraryDirectoryURL.appendingPathComponent("Application Support")
    }

    static func persistenceLocation(for fileName: String) -> URL {
        let applicationSupportPath = URL.sandboxApplicationSupportURL
        return applicationSupportPath.appendingPathComponent(fileName)
    }

    // MARK: - Factory

    static func makeSearchUrl(from searchQuery: String) -> URL? {
        let trimmedQuery = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)

        guard !trimmedQuery.isEmpty else {
            return nil
        }

        // encode spaces as "+"
        var queryItem = URLQueryItem(percentEncodingName: DuckDuckGoParameters.search.rawValue, value: trimmedQuery, withAllowedCharacters: .init(charactersIn: " "))
        queryItem.value = queryItem.value?.replacingOccurrences(of: " ", with: "+")
        var url = Self.duckDuckGo.appending(percentEncodedQueryItem: queryItem)

        /// Append the kbg disable parameter only when Duck AI features are not shown
        if !NSApp.delegateTyped.aiChatPreferences.shouldShowAIFeatures {
            url = url.appendingParameter(name: URL.DuckDuckGoParameters.KBG.kbg,
                                         value: URL.DuckDuckGoParameters.KBG.kbgDisabledValue)
        }

        return url
    }

    static func makeURL(from addressBarString: String) -> URL? {
        guard Application.appDelegate.featureFlagger.isFeatureOn(.unifiedURLPredictor) else {
            return makeURLUsingNativePredictionLogic(from: addressBarString)
        }

        return makeURLUsingUnifiedPredictionLogic(from: addressBarString)
    }

    static func makeURLUsingUnifiedPredictionLogic(from addressBarString: String) -> URL? {
        do {
            switch try Classifier.classify(input: addressBarString) {
            case .navigate(let url):
                return url
            case .search(let query):
                return URL.makeSearchUrl(from: query)
            }
        } catch let error as Classifier.Error {
            Logger.general.error("Failed to classify \"\(addressBarString)\" as URL or search phrase: \(error)")
            return nil
        } catch {
            Logger.general.error("URL extension: Making URL from \(addressBarString) failed")
            return nil
        }
    }

    static func makeURLUsingNativePredictionLogic(from addressBarString: String) -> URL? {
        let trimmed = addressBarString.trimmingWhitespace()

        if let addressBarUrl = URL(trimmedAddressBarString: trimmed), addressBarUrl.isValid {
            return addressBarUrl
        }

        if let searchUrl = URL.makeSearchUrl(from: trimmed) {
            return searchUrl
        }

        Logger.general.error("URL extension: Making URL from \(addressBarString) failed")
        return nil
    }

    static func makeURL(fromSuggestionPhrase phrase: String, useUnifiedLogic: Bool) -> URL? {
        guard useUnifiedLogic else {
            guard let url = URL(trimmedAddressBarString: phrase),
                  let scheme = url.scheme.map(NavigationalScheme.init),
                  NavigationalScheme.hypertextSchemes.contains(scheme),
                  url.isValid else {
                return nil
            }
            return url
        }
        return .init(trimmedAddressBarString: phrase, useUnifiedLogic: true)
    }

    static let newtab = URL(string: "duck://newtab")!
    static let welcome = URL(string: "duck://welcome")!
    static let settings = URL(string: "duck://settings")!
    static let bookmarks = URL(string: "duck://bookmarks")!
    static let history = URL(string: "duck://history")!
    /// Debug-only favicon manager page (Debug ▸ Favicon Browser). Served by `DuckURLSchemeHandler`.
    static let favicons = URL(string: "duck://favicons")!
    /// Debug-only permissions inspector page (Debug ▸ Permissions ▸ Inspect). Served by `DuckURLSchemeHandler`.
    static let permissions = URL(string: "duck://permissions")!
    /// Internal extensions page with their keyboard shortcuts. Served by `DuckURLSchemeHandler`.
    static let webExtensions = URL(string: "duck://extensions")!
    // base url for Error Page Alternate HTML loaded into Web View
    static let error = URL(string: "duck://error")!
    static let errorPageReportBrokenSite = URL(string: "duck://error/report-broken-site")!

    static let dataBrokerProtection = URL(string: "duck://personal-information-removal")!

    static func settingsPane(_ pane: PreferencePaneIdentifier) -> URL {
        return settings.appendingPathComponent(pane.rawValue)
    }

    static func historyPane(_ pane: HistoryPaneIdentifier) -> URL {
        return history.appendingParameter(name: "range", value: pane.rawValue)
    }

    var isSettingsURL: Bool {
        isChild(of: .settings) && (pathComponents.isEmpty || PreferencePaneIdentifier(url: self) != nil)
    }

    var isErrorURL: Bool {
        return navigationalScheme == .duck && host == URL.error.host
    }

    var isHistory: Bool {
        return navigationalScheme == .duck && host == URL.history.host
    }

    var isOfflineGames: Bool {
        return navigationalScheme == .duck && host == OfflineGame.indexURL.host
    }

    var isNTP: Bool {
        return navigationalScheme == .duck && host == URL.newtab.host
    }

    /// `duck://favicons` (and its sub-paths) — the debug-only favicon manager page.
    var isFavicons: Bool {
        return navigationalScheme == .duck && host == URL.favicons.host
    }

    /// `duck://permissions` (and its sub-paths) — the debug-only permissions inspector page.
    var isPermissions: Bool {
        return navigationalScheme == .duck && host == URL.permissions.host
    }

    /// `duck://extensions` (and its sub-paths) — the internal extensions page.
    var isWebExtensions: Bool {
        return navigationalScheme == .duck && host == URL.webExtensions.host
    }

    enum Invalid {
        static let aboutNewtab = URL(string: "about:newtab")!
        static let duckHome = URL(string: "duck://home")!

        static let aboutWelcome = URL(string: "about:welcome")!

        static let aboutHome = URL(string: "about:home")!

        static let aboutSettings = URL(string: "about:settings")!
        static let aboutPreferences = URL(string: "about:preferences")!
        static let aboutHistory = URL(string: "about:history")!
        static let duckPreferences = URL(string: "duck://preferences")!
        static let aboutConfig = URL(string: "about:config")!
        static let duckConfig = URL(string: "duck://config")!

        static let aboutBookmarks = URL(string: "about:bookmarks")!
    }

    var isHypertextURL: Bool {
        guard let scheme = self.scheme.map(NavigationalScheme.init(rawValue:)) else { return false }
        return NavigationalScheme.validSchemes.contains(scheme)
    }

    var isHttpOrHttps: Bool {
        isHttps || isHttp
    }

    // MARK: ATB

    static var devMode: String {
        BuildFlags.isProductionBuild ? "" : "?test=1"
    }

    static let atb = "\(Self.duckDuckGo)atb.js\(devMode)"
    static let exti = "\(Self.duckDuckGo)exti/\(devMode)"

    static var initialAtb: URL {
        return URL(string: Self.atb)!
    }

    static func searchAtb(atbWithVariant: String, setAtb: String, isSignedIntoEmailProtection: Bool) -> URL {
        return Self.initialAtb
            .appendingParameters([
                DuckDuckGoParameters.ATB.atb: atbWithVariant,
                DuckDuckGoParameters.ATB.setAtb: setAtb,
                DuckDuckGoParameters.ATB.email: isSignedIntoEmailProtection ? "1" : "0"
            ])
    }

    static func appRetentionAtb(atbWithVariant: String, setAtb: String) -> URL {
        return Self.initialAtb
            .appendingParameters([
                DuckDuckGoParameters.ATB.activityType: DuckDuckGoParameters.ATB.appUsageValue,
                DuckDuckGoParameters.ATB.atb: atbWithVariant,
                DuckDuckGoParameters.ATB.setAtb: setAtb
            ])
    }

    static func duckAIAtb(atbWithVariant: String, setAtb: String?) -> URL {
        let params: [String: String?] = [
            DuckDuckGoParameters.ATB.activityType: DuckDuckGoParameters.ATB.duckAIValue,
            DuckDuckGoParameters.ATB.atb: atbWithVariant,
            DuckDuckGoParameters.ATB.setAtb: setAtb
        ]

        // Don't include setAtb if the parameter is nil
        return Self.initialAtb
            .appendingParameters(params.compactMapValues { $0 })
    }

    static func exti(forAtb atb: String) -> URL {
        let extiUrl = URL(string: Self.exti)!
        return extiUrl.appendingParameter(name: DuckDuckGoParameters.ATB.atb, value: atb)
    }

    // MARK: - Components

    enum HostPrefix: String {
        case www

        func separated() -> String {
            self.rawValue + "."
        }
    }

    var separatedScheme: String? {
        self.scheme.map { $0 + NavigationalScheme.separator }
    }

    func toString(decodePunycode: Bool,
                  dropScheme: Bool,
                  dropTrailingSlash: Bool) -> String {
        toString(decodePunycode: decodePunycode, dropScheme: dropScheme, needsWWW: nil, dropTrailingSlash: dropTrailingSlash)
    }

    func toString(decodePunycode: Bool,
                  dropScheme: Bool,
                  needsWWW: Bool? = nil,
                  dropTrailingSlash: Bool) -> String {
        guard let components = URLComponents(url: self, resolvingAgainstBaseURL: true),
              var string = components.string
        else {
            return absoluteString
        }

        if var host = components.host,
           let hostRange = components.rangeOfHost {

            switch (needsWWW, host.hasPrefix(HostPrefix.www.separated())) {
            case (.some(true), true),
                 (.some(false), false),
                 (.none, _):
                break
            case (.some(false), true):
                host = host.dropping(prefix: HostPrefix.www.separated())
            case (.some(true), false):
                host = HostPrefix.www.separated() + host
            }

            if decodePunycode,
               let decodedHost = host.punycodeDecodedHostname {
                host = decodedHost
            }

            string.replaceSubrange(hostRange, with: host)
        }

        if dropScheme,
           let schemeRange = components.rangeOfScheme {
            string.replaceSubrange(schemeRange, with: "")
            if string.hasPrefix(URL.NavigationalScheme.separator) {
                string = string.dropping(prefix: URL.NavigationalScheme.separator)
            }
        }

        if dropTrailingSlash,
           string.hasSuffix("/") {
            string = String(string.dropLast(1))
        }

        return string
    }

    func hostAndPort() -> String? {
        guard let host else { return nil }

        guard let port = port else { return host }

        return "\(host):\(port)"
    }

    func toString(forUserInput input: String, decodePunycode: Bool = true) -> String {
        let hasInputScheme = input.hasOrIsPrefix(of: self.separatedScheme ?? "")
        let hasInputWww = input.dropping(prefix: self.separatedScheme ?? "").hasOrIsPrefix(of: URL.HostPrefix.www.rawValue)
        let hasInputHost = (decodePunycode ? host?.punycodeDecodedHostname : host)?.hasOrIsPrefix(of: input) ?? false

        return self.toString(decodePunycode: decodePunycode,
                             dropScheme: input.isEmpty || !(hasInputScheme && !hasInputHost),
                             needsWWW: !input.dropping(prefix: self.separatedScheme ?? "").isEmpty && hasInputWww,
                             dropTrailingSlash: !input.hasSuffix("/"))
    }

    /// Tries to use the file name part of the URL, if available, adjusting for content type, if available.
    var suggestedFilename: String? {
        let url = self

        var filename: String
        if !url.pathComponents.isEmpty,
           url.pathComponents != [ "/" ] {

            filename = url.lastPathComponent
        } else {
            filename = url.host?.droppingWwwPrefix().replacingOccurrences(of: ".", with: "_") ?? ""
        }
        guard !filename.isEmpty else { return nil }

        return filename
    }

    /// A link that opens another app never loads in the tab, so its host isn't a useful title.
    var suggestedTitlePlaceholder: String? {
        guard !isExternalSchemeLink else { return nil }
        return host?.droppingWwwPrefix()
    }

    var emailAddresses: [String] {
        guard navigationalScheme == .mailto, let path = URLComponents(url: self, resolvingAgainstBaseURL: false)?.path else {
            return []
        }

        return path.components(separatedBy: .init(charactersIn: ", ")).filter { !$0.isEmpty }
    }

    // MARK: - Validity

    var isDataURL: Bool {
        return scheme == "data"
    }

    var isExternalSchemeLink: Bool {
        return ![.https, .http, .about, .file, .blob, .data, .ftp, .javascript, .duck, .debug, .webkitExtension, .safariWebExtension]
            .contains(navigationalScheme)
    }

    var isWebExtensionUrl: Bool {
        return navigationalScheme?.isWebExtension == true
    }

    /// Raw value of ``NavigationalScheme/debug``.
    static let debugURLScheme = NavigationalScheme.debug.rawValue

    var isDebugURLScheme: Bool {
        navigationalScheme == .debug
    }

    /// Host of a `debug://<identifier>` URL.
    enum DebugURLIdentifier: String {
        case failure
    }

    /// Query parameter names for `debug://` URLs.
    enum DebugURLQueryParameter: String {
        case alternatingFailures
        case simulatedError

        /// Truthy value for flag-style parameters such as ``alternatingFailures``.
        static let enabledValue = "1"
    }

    /// `simulatedError` query values for ``DebugURLIdentifier/failure``.
    enum DebugURLSimulatedError: String, CaseIterable {
        case notConnected
        case notConnectedToInternet
        case hostNotFound
        case cannotFindHost

        init?(queryValue: String) {
            let folded = queryValue.lowercased()
            guard let match = Self.allCases.first(where: { $0.rawValue.lowercased() == folded }) else {
                return nil
            }
            self = match
        }
    }

    var debugURLIdentifier: DebugURLIdentifier? {
        guard isDebugURLScheme else { return nil }
        return host.flatMap(DebugURLIdentifier.init(rawValue:))
    }

    var debugURLSimulatedError: DebugURLSimulatedError? {
        guard isDebugURLScheme, let value = getParameter(named: DebugURLQueryParameter.simulatedError.rawValue) else { return nil }
        return DebugURLSimulatedError(queryValue: value)
    }

    var hasDebugURLAlternatingFailures: Bool {
        guard isDebugURLScheme, let item = getQueryItem(named: DebugURLQueryParameter.alternatingFailures.rawValue) else { return false }
        return item.value == nil || item.value == DebugURLQueryParameter.enabledValue
    }

    /// Builds `debug://<identifier>` URLs for the debug scheme handler.
    static func debugURL(_ identifier: DebugURLIdentifier, parameters: KeyValuePairs<DebugURLQueryParameter, String> = [:]) -> URL {
        URL(string: "\(debugURLScheme)://\(identifier.rawValue)/")!
            .appendingParameters(parameters.map { (key: $0.key.rawValue, value: $0.value) })
    }

    // MARK: - Base URLs (Internal User Configurable)

    /// Shared debug settings instance for runtime URL overrides.
    private static let debugSettings: any KeyedStoring<BaseURLDebugSettings> = UserDefaults.standard.keyedStoring()

    /// Determines if environment variable URL overrides are allowed.
    ///
    /// Overrides are permitted only for:
    /// - Internal users (verified via `UserDefaults.appConfiguration.isInternalUser`)
    /// - CI environments (detected via `CI` environment variable)
    /// - UI tests, integration tests, or onboarding UI tests
    ///
    /// This security gating prevents external users from being redirected to malicious sites
    /// via environment variable injection (e.g., if a malicious app launches DuckDuckGo with
    /// a phishing `BASE_URL`).
    ///
    /// ## Testing Usage
    ///
    /// To use a custom base URL for testing:
    ///
    /// 1. **Debug Menu** (Runtime): Use Debug > Base URL Configuration in the menu bar
    ///
    /// 2. **UI Tests**: Set `launchEnvironment` in your test:
    ///    ```swift
    ///    app.launchEnvironment = ["BASE_URL": "http://localhost:8080"]
    ///    app.launch()
    ///    ```
    ///
    /// 3. **Internal Users**: Set the environment variable before launching:
    ///    ```bash
    ///    BASE_URL=http://localhost:8080 open DuckDuckGo.app
    ///    ```
    ///
    /// 4. **Xcode Scheme**: Edit scheme > Run > Arguments > Environment Variables
    ///
    private static var isOverrideAllowed: Bool {
        let isTestMode = [.uiTests, .integrationTests, .uiTestsOnboarding].contains(AppVersion.runType)
        let isCI = !(ProcessInfo.processInfo.environment["CI"]?.isEmpty ?? true)
        return isTestMode || isCI || UserDefaults.appConfiguration.isInternalUser
    }

    /// Base URL for DuckDuckGo (overridable by internal users, CI, or UI tests only).
    ///
    /// For external users in production, this always returns `https://duckduckgo.com`.
    /// For internal users or test environments, this can be overridden via:
    /// - The Debug menu (runtime)
    /// - The `BASE_URL` environment variable (launch time)
    private static var base: String {
        guard isOverrideAllowed else {
            return "https://duckduckgo.com"
        }

        return debugSettings.effectiveBaseURL
    }

    /// Base URL for Duck.ai (overridable by internal users, CI, or UI tests only).
    ///
    /// For external users in production, this always returns `https://duck.ai`.
    /// For internal users or test environments, this can be overridden via
    /// the `DUCKAI_BASE_URL` environment variable (launch time).
    private static var duckAiBase: String {
        guard isOverrideAllowed else {
            return "https://duck.ai"
        }

        return ProcessInfo.processInfo.environment["DUCKAI_BASE_URL", default: "https://duck.ai"]
    }

    /// Base URL for help pages (overridable by internal users, CI, or UI tests only).
    ///
    /// When `BASE_URL` is overridden, help pages also use the same base to enable
    /// testing with local servers that serve both main and help page content.
    private static var helpBase: String {
        guard isOverrideAllowed else {
            return "https://help.duckduckgo.com"
        }

        return debugSettings.effectiveHelpBaseURL
    }

    static let internalFeedbackFormHost = "internalapps.duckduckgo.com"

    // MARK: - DuckDuckGo

    static var onboarding: URL {
        let onboardingUrlString = "duck://onboarding"
        return URL(string: onboardingUrlString)!
    }

    static var duckDuckGo: URL {
        return URL(string: "\(base)/")!
    }

    static var duckAi: URL {
        return URL(string: "\(duckAiBase)/")!
    }

    static var duckDuckGoAutocomplete: URL {
        duckDuckGo.appendingPathComponent("ac/")
    }

    static var aboutDuckDuckGo: URL {
        return URL(string: "\(base)/about")!
    }

    static var updates: URL {
        return URL(string: "\(base)/updates")!
    }

    static var internalFeedbackForm: URL {
        return URL(string: "https://\(internalFeedbackFormHost)/internal-feedback/")!
    }

    var isInternalFeedbackForm: Bool {
        scheme == "https"
            && host == URL.internalFeedbackFormHost
            && path.hasPrefix(URL.internalFeedbackForm.path)
    }

    static var webTrackingProtection: URL {
        return URL(string: "\(helpBase)/duckduckgo-help-pages/privacy/web-tracking-protections/")!
    }

    static var cookieConsentPopUpManagement: URL {
        return URL(string: "\(base)/duckduckgo-help-pages/privacy/web-tracking-protections/#cookie-pop-up-protection")!
    }

    static var gpcLearnMore: URL {
        return URL(string: "\(helpBase)/duckduckgo-help-pages/privacy/gpc/")!
    }

    static var privateSearchLearnMore: URL {
        return URL(string: "\(base)/duckduckgo-help-pages/search-privacy/")!
    }

    static var passwordManagerLearnMore: URL {
        return URL(string: "\(base)/duckduckgo-help-pages/sync-and-backup/password-manager-security/")!
    }

    static var maliciousSiteProtectionLearnMore: URL {
        return URL(string: "\(base)/duckduckgo-help-pages/threat-protection/scam-blocker")!
    }

    static var smarterEncryptionLearnMore: URL {
        return URL(string: "\(base)/duckduckgo-help-pages/privacy/smarter-encryption/")!
    }

    static var threatProtectionLearnMore: URL {
        return URL(string: "\(base)/duckduckgo-help-pages/threat-protection/")!
    }

    static var dnsBlocklistLearnMore: URL {
        return URL(string: "\(base)/duckduckgo-help-pages/privacy-pro/vpn/dns-blocklists")!
    }

    static var searchSettings: URL {
        return URL(string: "\(base)/settings/")!
    }

    static var ddgLearnMore: URL {
        return URL(string: "\(base)/duckduckgo-help-pages/get-duckduckgo/get-duckduckgo-browser-on-mac/")!
    }

    static var theFireButton: URL {
        return URL(string: "\(helpBase)/duckduckgo-help-pages/privacy/web-tracking-protections/#the-fire-button")!
    }

    static var privacyPolicy: URL {
        return URL(string: "\(base)/privacy")!
    }

    static var termsOfService: URL {
        URL(string: "\(base)/terms")!
    }

    static var subscription: URL {
        return URL(string: "\(base)/pro")!
    }

    static var duckDuckGoEmail: URL {
        return URL(string: "\(base)/email-protection")!
    }

    static var duckDuckGoEmailLogin: URL {
        return URL(string: "\(base)/email")!
    }

    static var duckDuckGoEmailInfo: URL {
        return URL(string: "\(base)/duckduckgo-help-pages/email-protection/what-is-duckduckgo-email-protection/")!
    }

    static var duckDuckGoMorePrivacyInfo: URL {
        return URL(string: "\(helpBase)/duckduckgo-help-pages/privacy/atb/")!
    }

    // MARK: - AI Chat

    static var aiChatApproachToAI: URL {
        return URL(string: "\(base)/duckduckgo-help-pages/duckai/approach-to-ai")!
    }

    static var aiChatAccessSubscriberModels: URL {
        return URL(string: "\(base)/duckduckgo-help-pages/duckai/access-subscriber-AI-models")!
    }

    static var aiChatPrivacy: URL {
        return URL(string: "\(base)/duckduckgo-help-pages/duckai/ai-chat-privacy")!
    }

    static var aiChatUploadFilesAndImagesPrivacy: URL {
        return URL(string: "\(aiChatPrivacy.absoluteString)#how-we-moderate-uploaded-images-and-files")!
    }

    static var aiChatPrivacyTerms: URL {
        return URL(string: "\(base)/duckai/privacy-terms")!
    }

    static var aiChatHelpPages: URL {
        return URL(string: "\(base)/duckduckgo-help-pages/duckai")!
    }

    static var hideAIGeneratedImagesLearnMore: URL {
        return URL(string: "\(base)/duckduckgo-help-pages/results/how-to-filter-out-ai-images-in-duckduckgo-search-results")!
    }

    // MARK: - Search Settings

    static var moreSearchSettings: URL {
        return URL(string: "\(base)/settings?return=privateSearch")!
    }

    // MARK: - Other Platforms

    static var otherPlatforms: URL {
        return URL(string: "\(base)/app/devices?origin=funnel_app_macos")!
    }

    // MARK: - Email Protection

    static var emailProtectionLink: URL {
        return URL(string: "\(base)/email")!
    }

    static var emailProtectionInContextSignup: URL {
        return URL(string: "\(base)/email/start-incontext")!
    }

    static var emailProtectionAccount: URL {
        return URL(string: "\(base)/email/settings/account")!
    }

    static var emailProtectionSupport: URL {
        return URL(string: "\(base)/email/settings/support")!
    }

    // MARK: - Feedback

    static var feedbackForm: URL {
        return URL(string: "\(base)/feedback.js")!
    }

    static var subscriptionSupport: URL {
        return URL(string: "\(base)/subscription-support")!
    }

    // MARK: - Privacy Pro Help Pages

    static var pproPaymentsHelp: URL {
        return URL(string: "\(base)/duckduckgo-help-pages/privacy-pro/payments/")!
    }

    static var pproActivatingHelp: URL {
        return URL(string: "\(base)/duckduckgo-help-pages/privacy-pro/activating/")!
    }

    static var pproActivatingHelpNoSlash: URL {
        return URL(string: "\(base)/duckduckgo-help-pages/privacy-pro/activating")!
    }

    // MARK: - VPN Help Pages

    static var vpnTroubleshootingHelp: URL {
        return URL(string: "\(base)/duckduckgo-help-pages/privacy-pro/vpn/troubleshooting/")!
    }

    static var vpnHelp: URL {
        return URL(string: "\(base)/duckduckgo-help-pages/privacy-pro/vpn/")!
    }

    // MARK: - PIR Help Pages

    static var pirRemovalProcessHelp: URL {
        return URL(string: "\(base)/duckduckgo-help-pages/privacy-pro/personal-information-removal/removal-process/")!
    }

    static var pirHelp: URL {
        return URL(string: "\(base)/duckduckgo-help-pages/privacy-pro/personal-information-removal/")!
    }

    // MARK: - ITR Help Pages

    static var itrHelp: URL {
        return URL(string: "\(base)/duckduckgo-help-pages/privacy-pro/identity-theft-restoration/")!
    }

    static var itrIrisHelp: URL {
        return URL(string: "\(base)/duckduckgo-help-pages/privacy-pro/identity-theft-restoration/iris/")!
    }

    var isDuckDuckGo: Bool {
        absoluteString.starts(with: Self.duckDuckGo.absoluteString)
    }

    var isDuckDuckGoSearch: Bool {
        if isDuckDuckGo, path.isEmpty || path == "/", getParameter(named: DuckDuckGoParameters.search.rawValue) != nil {
            return true
        }

        return false
    }

    var isEmailProtection: Bool {
        self.isChild(of: .duckDuckGoEmailLogin) || self == .duckDuckGoEmail
    }

    enum DuckDuckGoParameters: String {
        case search = "q"
        case ia
        case iax

        enum KBG {
            static let kbg = "kbg"
            static let kbgDisabledValue = "-1"
        }

        enum ATB {
            static let atb = "atb"
            static let setAtb = "set_atb"
            static let activityType = "at"
            static let email = "email"

            static let appUsageValue = "app_use"
            static let duckAIValue = "duckai"
        }
    }

    // MARK: - Search

    var searchQuery: String? {
        guard isDuckDuckGoSearch else { return nil }
        return getParameter(named: DuckDuckGoParameters.search.rawValue)
    }

    // MARK: - Punycode

    var punycodeDecodedString: String? {
        return self.toString(decodePunycode: true, dropScheme: false, dropTrailingSlash: false)
    }

    // MARK: - File URL

    /// `true` when the receiver is `directoryURL` itself or is located inside it.
    /// Paths are resolved first so symlinked locations (`/tmp` vs `/private/tmp`) compare equal.
    func isContained(in directoryURL: URL) -> Bool {
        let path = self.standardizedFileURL.resolvingSymlinksInPath().pathComponents
        let directoryPath = directoryURL.standardizedFileURL.resolvingSymlinksInPath().pathComponents

        return path.starts(with: directoryPath)
    }

    var volume: URL? {
        try? self.resourceValues(forKeys: [.volumeURLKey]).volume
    }

    func sanitizedForQuarantine() -> URL? {
        guard !self.isFileURL,
              !["data", "blob"].contains(self.scheme),
              var components = URLComponents(url: self, resolvingAgainstBaseURL: false)
        else {
            return nil
        }

        components.user = nil
        components.password = nil

        return components.url
    }

    func setQuarantineAttributes(sourceURL: URL?, referrerURL: URL?) throws {
        guard self.isFileURL,
              FileManager.default.fileExists(atPath: self.path)
        else {
            throw CocoaError(CocoaError.Code.fileNoSuchFile)
        }

        let sourceURL = sourceURL?.sanitizedForQuarantine()
        let referrerURL = referrerURL?.sanitizedForQuarantine()

        if var quarantineProperties = try self.resourceValues(forKeys: [.quarantinePropertiesKey]).quarantineProperties {
            quarantineProperties[kLSQuarantineAgentBundleIdentifierKey as String] = Bundle.main.bundleIdentifier
            quarantineProperties[kLSQuarantineAgentNameKey as String] = Bundle.main.displayName

            quarantineProperties[kLSQuarantineDataURLKey as String] = sourceURL
            quarantineProperties[kLSQuarantineOriginURLKey as String] = referrerURL

            quarantineProperties[kLSQuarantineTypeKey as String] = ["http", "https"].contains(sourceURL?.scheme)
                ? kLSQuarantineTypeWebDownload
                : kLSQuarantineTypeOtherDownload

            try (self as NSURL).setResourceValue(quarantineProperties, forKey: .quarantinePropertiesKey)
        }

    }

    var isFileHidden: Bool {
        get throws {
            try self.resourceValues(forKeys: [.isHiddenKey]).isHidden ?? false
        }
    }

    var isDirectory: Bool {
        var isDirectory: ObjCBool = false
        guard isFileURL,
              FileManager.default.fileExists(atPath: path, isDirectory: &isDirectory) else { return false }
        return isDirectory.boolValue
    }

    /// `true` when the receiver is the user's Downloads folder.
    ///
    /// Compared by path components, like `isContained(in:)`, so a trailing slash or a symlinked
    /// path (`/tmp` vs `/private/tmp`) doesn't change the outcome.
    var isSystemDownloadsDirectory: Bool {
        guard let downloads = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first else {
            return false
        }

        return standardizedFileURL.resolvingSymlinksInPath().pathComponents == downloads.standardizedFileURL.resolvingSymlinksInPath().pathComponents
    }

    mutating func setFileHidden(_ hidden: Bool) throws {
        var resourceValues = URLResourceValues()
        resourceValues.isHidden = true
        try setResourceValues(resourceValues)
    }

    // MARK: - System Settings

    static var fullDiskAccess = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles")!

    static var screenRecordingSystemSettings = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture")!

    static var touchIDAndPassword = URL(string: "x-apple.systempreferences:com.apple.preferences.password")!

    static let systemNotificationSettings = URL(string: "x-apple.systempreferences:com.apple.preference.notifications")!

    static func systemNotificationSettings(for bundleIdentifier: String?) -> URL {
        guard #available(macOS 13, *), let bundleIdentifier, !bundleIdentifier.isEmpty,
              var components = URLComponents(string: "x-apple.systempreferences:com.apple.Notifications-Settings.extension") else {
            return systemNotificationSettings
        }
        components.queryItems = [URLQueryItem(name: "id", value: bundleIdentifier)]
        return components.url ?? systemNotificationSettings
    }

    // MARK: - Blob URLs

    var isBlobURL: Bool {
        guard let scheme = self.scheme?.lowercased() else { return false }

        if scheme == "blob" || scheme.hasPrefix("blob:") {
            return true
        }

        return false
    }

    func strippingUnsupportedCredentials() -> String {
        if self.absoluteString.firstIndex(of: "@") != nil {
            let authPattern = "([^:]+):\\/\\/[^\\/]*@"
            let strippedURL = self.absoluteString.replacingOccurrences(of: authPattern, with: "$1://", options: .regularExpression)
            let uuid = UUID().uuidString.lowercased()
            return "\(strippedURL)\(uuid)"
        }
        return self.absoluteString
    }

    public func isChild(of parentURL: URL) -> Bool {
        if scheme == parentURL.scheme,
           port == parentURL.port,
           let parentURLHost = parentURL.host,
           self.isPart(ofDomain: parentURLHost),
           pathComponents.starts(with: parentURL.pathComponents) {
            return true
        } else {
            return false
        }
    }

}
