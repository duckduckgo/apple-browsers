//
//  BrokenSiteReport.swift
//
//  Copyright © 2022 DuckDuckGo. All rights reserved.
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
//  Implementation guidelines: https://app.asana.com/0/1198207348643509/1200202563872939/f

import DDGNavigation
import Foundation
import Common
import FoundationExtensions
import WebKit

public struct BrokenSiteReport {

    public enum Mode {

        case regular
        case toggle

    }

    public enum Source {

        /// From the app menu's "Report Broken Site"
        case appMenu
        /// From the privacy dashboard's "Website not working?"
        case dashboard
        /// From a browser error page
        case errorPage
        /// From the app menu's "Disable Privacy Protection"
        case onProtectionsOffMenu
        /// From the privacy dashboard's on protections toggle off
        case onProtectionsOffDashboard
        /// From the 'Site Not Working?' prompt that appears after user refreshes 3 times within 20 sec window
        case prompt
        /// From the prompt that appears after user toggled off protections which asks if it helped
        case afterTogglePrompt

        public var rawValue: String {
            switch self {
            case .appMenu: return "menu"
            case .dashboard: return "dashboard"
            case .errorPage: return "error_page"
            case .onProtectionsOffMenu: return "on_protections_off_menu"
            case .onProtectionsOffDashboard: return "on_protections_off_dashboard_main"
            case .prompt: return "reload-three-times-within-20-seconds" // previously multiple events were under this; now there's only one
            case .afterTogglePrompt: return "after_toggle_prompt"
            }
        }

    }

#if os(iOS)
    public enum SiteType: String {

        case desktop
        case mobile

    }
#endif

    public enum OpenerContext: String {
        case serp
        case external
        case navigation
    }

    public static let allowedQueryReservedCharacters = CharacterSet(charactersIn: ",")

    let siteUrl: URL
    let category: String
    let description: String?
    let osVersion: String
    let manufacturer: String
    let upgradedHttps: Bool
    let tdsETag: String?
    let configVersion: String?
    let blockedTrackerDomains: [String]
    let installedSurrogates: [String]
    let isGPCEnabled: Bool
    let ampURL: String
    let urlParametersRemoved: Bool
    let reportFlow: Source
    let protectionsState: Bool
    var lastSentDay: String?
    let errors: [Error]?
    let httpStatusCodes: [Int]?
    let openerContext: OpenerContext?
    let vpnOn: Bool
    let networkSignals: NetworkSignals?
    let dnsResolution: DNSResolution?
    let memoryPressure: MemoryPressureLevel?
    let pageSignals: PageSignals?
    let pageSignalsEntryLimit: Int
    let jsPerformance: [Double]?
    let extendedPerformanceMetrics: PrivacyAwarePerformanceMetrics?
    let userRefreshCount: Int
    let locale: Locale
    let cookieConsentInfo: CookieConsentInfo?
    let debugFlags: String
    let privacyExperiments: String
    let isPirEnabled: Bool?
    let pageLoadTiming: WKPageLoadTiming?
    let breakageData: String?
    let isForceDarkModeEnabled: Bool?
    let autoplayBlockingMode: String?
    let loadedWebExtensions: String?
    let adBlockingExtensionScriptletsVersion: String?
    let isAfterTabTermination: Bool
#if os(iOS)
    let siteType: SiteType
    let model: String
    let variant: String
    let isAfterSuppressedXSafariRedirect: Bool
    let isBlankFrameOptimized: Bool
#endif

#if os(macOS)
    let lastTabSuspension: String?
#endif

#if os(macOS)
    public init(
        siteUrl: URL,
        category: String,
        description: String?,
        osVersion: String,
        manufacturer: String,
        upgradedHttps: Bool,
        tdsETag: String?,
        configVersion: String?,
        blockedTrackerDomains: [String]?,
        installedSurrogates: [String]?,
        isGPCEnabled: Bool,
        ampURL: String,
        urlParametersRemoved: Bool,
        protectionsState: Bool,
        reportFlow: Source,
        errors: [Error]?,
        httpStatusCodes: [Int]?,
        openerContext: OpenerContext?,
        vpnOn: Bool,
        jsPerformance: [Double]?,
        extendedPerformanceMetrics: PrivacyAwarePerformanceMetrics? = nil,
        userRefreshCount: Int,
        locale: Locale = Locale.current,
        cookieConsentInfo: CookieConsentInfo?,
        debugFlags: String,
        privacyExperiments: String,
        isPirEnabled: Bool?,
        isForceDarkModeEnabled: Bool?,
        isAfterTabTermination: Bool = false,
        lastTabSuspension: String?,
        autoplayBlockingMode: String? = nil,
        pageLoadTiming: WKPageLoadTiming?,
        breakageData: String? = nil,
        loadedWebExtensions: String? = nil,
        adBlockingExtensionScriptletsVersion: String? = nil,
        networkSignals: NetworkSignals? = nil,
        dnsResolution: DNSResolution? = nil,
        memoryPressure: MemoryPressureLevel? = nil,
        pageSignals: PageSignals? = nil,
        pageSignalsEntryLimit: Int = PageSignalsSettings.defaultMaxEntries
    ) {
        self.siteUrl = siteUrl
        self.category = category
        self.description = description
        self.osVersion = osVersion
        self.manufacturer = manufacturer
        self.upgradedHttps = upgradedHttps
        self.tdsETag = tdsETag
        self.configVersion = configVersion
        self.blockedTrackerDomains = blockedTrackerDomains ?? []
        self.installedSurrogates = installedSurrogates ?? []
        self.isGPCEnabled = isGPCEnabled
        self.ampURL = ampURL
        self.protectionsState = protectionsState
        self.urlParametersRemoved = urlParametersRemoved
        self.reportFlow = reportFlow
        self.errors = errors
        self.httpStatusCodes = httpStatusCodes
        self.openerContext = openerContext
        self.vpnOn = vpnOn
        self.networkSignals = networkSignals
        self.dnsResolution = dnsResolution
        self.memoryPressure = memoryPressure
        self.pageSignals = pageSignals
        self.pageSignalsEntryLimit = pageSignalsEntryLimit
        self.jsPerformance = jsPerformance
        self.extendedPerformanceMetrics = extendedPerformanceMetrics
        self.userRefreshCount = userRefreshCount
        self.locale = locale
        self.cookieConsentInfo = cookieConsentInfo
        self.debugFlags = debugFlags
        self.privacyExperiments = privacyExperiments
        self.isPirEnabled = isPirEnabled
        self.isForceDarkModeEnabled = isForceDarkModeEnabled
        self.isAfterTabTermination = isAfterTabTermination
        self.lastTabSuspension = lastTabSuspension
        self.autoplayBlockingMode = autoplayBlockingMode
        self.pageLoadTiming = pageLoadTiming
        self.breakageData = breakageData
        self.loadedWebExtensions = loadedWebExtensions
        self.adBlockingExtensionScriptletsVersion = adBlockingExtensionScriptletsVersion
    }
#endif

#if os(iOS)
    public init(
        siteUrl: URL,
        category: String,
        description: String?,
        osVersion: String,
        manufacturer: String,
        upgradedHttps: Bool,
        tdsETag: String?,
        configVersion: String?,
        blockedTrackerDomains: [String]?,
        installedSurrogates: [String]?,
        isGPCEnabled: Bool,
        ampURL: String,
        urlParametersRemoved: Bool,
        protectionsState: Bool,
        reportFlow: Source,
        siteType: SiteType,
        model: String,
        errors: [Error]?,
        httpStatusCodes: [Int]?,
        openerContext: OpenerContext?,
        vpnOn: Bool,
        jsPerformance: [Double]?,
        extendedPerformanceMetrics: PrivacyAwarePerformanceMetrics? = nil,
        userRefreshCount: Int,
        variant: String,
        locale: Locale = Locale.current,
        cookieConsentInfo: CookieConsentInfo?,
        debugFlags: String,
        privacyExperiments: String,
        isPirEnabled: Bool?,
        isForceDarkModeEnabled: Bool?,
        autoplayBlockingMode: String? = nil,
        isAfterSuppressedXSafariRedirect: Bool = false,
        isAfterTabTermination: Bool = false,
        isBlankFrameOptimized: Bool = false,
        pageLoadTiming: WKPageLoadTiming? = nil,
        breakageData: String? = nil,
        loadedWebExtensions: String? = nil,
        adBlockingExtensionScriptletsVersion: String? = nil,
        networkSignals: NetworkSignals? = nil,
        dnsResolution: DNSResolution? = nil,
        memoryPressure: MemoryPressureLevel? = nil,
        pageSignals: PageSignals? = nil,
        pageSignalsEntryLimit: Int = PageSignalsSettings.defaultMaxEntries
    ) {
        self.siteUrl = siteUrl
        self.category = category
        self.description = description
        self.osVersion = osVersion
        self.manufacturer = manufacturer
        self.upgradedHttps = upgradedHttps
        self.tdsETag = tdsETag
        self.configVersion = configVersion
        self.blockedTrackerDomains = blockedTrackerDomains ?? []
        self.installedSurrogates = installedSurrogates ?? []
        self.isGPCEnabled = isGPCEnabled
        self.ampURL = ampURL
        self.protectionsState = protectionsState
        self.urlParametersRemoved = urlParametersRemoved
        self.reportFlow = reportFlow
        self.siteType = siteType
        self.model = model
        self.errors = errors
        self.httpStatusCodes = httpStatusCodes
        self.openerContext = openerContext
        self.vpnOn = vpnOn
        self.networkSignals = networkSignals
        self.dnsResolution = dnsResolution
        self.memoryPressure = memoryPressure
        self.pageSignals = pageSignals
        self.pageSignalsEntryLimit = pageSignalsEntryLimit
        self.jsPerformance = jsPerformance
        self.extendedPerformanceMetrics = extendedPerformanceMetrics
        self.userRefreshCount = userRefreshCount
        self.variant = variant
        self.locale = locale
        self.cookieConsentInfo = cookieConsentInfo
        self.debugFlags = debugFlags
        self.privacyExperiments = privacyExperiments
        self.isPirEnabled = isPirEnabled
        self.pageLoadTiming = pageLoadTiming
        self.isForceDarkModeEnabled = isForceDarkModeEnabled
        self.autoplayBlockingMode = autoplayBlockingMode
        self.isAfterSuppressedXSafariRedirect = isAfterSuppressedXSafariRedirect
        self.isAfterTabTermination = isAfterTabTermination
        self.isBlankFrameOptimized = isBlankFrameOptimized
        self.breakageData = breakageData
        self.loadedWebExtensions = loadedWebExtensions
        self.adBlockingExtensionScriptletsVersion = adBlockingExtensionScriptletsVersion
    }
#endif

    /// A dictionary containing all the parameters needed from the Report Broken Site Pixel
    public var requestParameters: [String: String] { getRequestParameters(forReportMode: .regular) }

    // swiftlint:disable:next cyclomatic_complexity
    public func getRequestParameters(forReportMode mode: Mode) -> [String: String] {
        var result: [String: String] = [
            "siteUrl": siteUrl.trimmingQueryItemsAndFragment().absoluteString,
            "upgradedHttps": upgradedHttps.description,
            "tds": tdsETag?.trimmingCharacters(in: CharacterSet(charactersIn: "\"")) ?? "",
            "remoteConfigVersion": configVersion ?? "",
            "blockedTrackers": blockedTrackerDomains.joined(separator: ","),
            "surrogates": installedSurrogates.joined(separator: ","),
            "gpc": isGPCEnabled.description,
            "ampUrl": ampURL,
            "urlParametersRemoved": urlParametersRemoved.description,
            "os": osVersion,
            "manufacturer": manufacturer,
            "reportFlow": reportFlow.rawValue,
            "openerContext": openerContext?.rawValue ?? "",
            "vpnOn": vpnOn.description,
            "userRefreshCount": String(userRefreshCount),
            "locale": locale.localeIdentifierAsJsonFormat,
            "consentManaged": boolToStringValue(cookieConsentInfo?.consentManaged),
            "consentOptoutFailed": boolToStringValue(cookieConsentInfo?.optoutFailed),
            "consentSelftestFailed": boolToStringValue(cookieConsentInfo?.selftestFailed),
            "consentReloadLoop": boolToStringValue(cookieConsentInfo?.consentReloadLoop),
            "consentHeuristicEnabled": boolToStringValue(cookieConsentInfo?.consentHeuristicEnabled),
            "consentRule": cookieConsentInfo?.consentRule ?? "",
            "cpmExtensionDroppedCallbacks": intToStringValue(cookieConsentInfo?.cpmExtensionDroppedCallbacks),
            "cpmExtensionLoaded": boolToStringValue(cookieConsentInfo?.cpmExtensionLoaded),
            "cpmDashboardState": cookieConsentInfo?.cpmDashboardState?.rawValue ?? "",
            "cpmStage": cookieConsentInfo?.cpmStage?.rawValue ?? "",
            "cpmErrors": cookieConsentInfo?.cpmErrors ?? "",
            "cpmQueueSize": intToStringValue(cookieConsentInfo?.cpmQueueSize),
            "cpmConfigVersion": cookieConsentInfo?.cpmConfigVersion ?? "",
            "debugFlags": debugFlags,
            "contentScopeExperiments": privacyExperiments
        ]

        if mode == .regular {
            result["category"] = category
            result["description"] = description ?? ""
            result["protectionsState"] = protectionsState.description
        }

        if let lastSentDay = lastSentDay {
            result["lastSentDay"] = lastSentDay
        }

        if let httpStatusCodes {
            let codes: [String] = httpStatusCodes.map { String($0) }
            result["httpErrorCodes"] = codes.joined(separator: ",")
        }

        if let errors {
            result["errorDescriptions"] = encodeErrors(errors)
        }

        if let jsPerformance {
            let perf = jsPerformance.map { String($0) }.joined(separator: ",")
            result["jsPerformance"] = perf
        }

        if let extendedPerformanceMetrics {
            let metricsDict = extendedPerformanceMetrics.toDictionary()
            for (key, value) in metricsDict {
                result["extendedPerformance.\(key)"] = String(describing: value)
            }
        }

        if isPirEnabled == true {
            result["isPirEnabled"] = "true"
        }

        if let pageLoadTiming = pageLoadTiming {
            addPageLoadTimingParameters(to: &result, timing: pageLoadTiming)
        }

        if let isForceDarkModeEnabled {
            result["isForceDarkModeEnabled"] = isForceDarkModeEnabled.description
        }

        if let autoplayBlockingMode {
            result["autoplayBlockingMode"] = autoplayBlockingMode
        }

        if isAfterTabTermination {
            result["isAfterTabTermination"] = "true"
        }
#if os(iOS)
        result["siteType"] = siteType.rawValue
        result["model"] = model
        result["variant"] = variant
        if isAfterSuppressedXSafariRedirect {
            result["isAfterSuppressedXSafariRedirect"] = "true"
        }
        if isBlankFrameOptimized {
            result["isBlankFrameOptimized"] = "true"
        }
#endif

#if os(macOS)
        if let lastTabSuspension {
            result["lastTabSuspension"] = lastTabSuspension
        }
#endif

        if let breakageData {
            result["breakageData"] = breakageData
        }

        if let loadedWebExtensions {
            result["loadedWebExtensions"] = loadedWebExtensions
            result["adBlockingExtensionScriptletsVersion"] = adBlockingExtensionScriptletsVersion ?? "nil"
        }

        result["isNetworkAvailable"] = networkSignals?.isNetworkAvailable.description
        result["networkType"] = networkSignals?.networkType.rawValue
        result["isLowDataModeEnabled"] = networkSignals?.isLowDataModeEnabled.description
        result["hasVPNConnectivityIssues"] = networkSignals?.hasVPNConnectivityIssues.description
        result["networkPingQuality"] = networkSignals?.pingQuality.rawValue
        result["memoryPressure"] = memoryPressure?.rawValue
        result["dnsResolution"] = dnsResolution?.rawValue

        if let pageSignals {
            result["resourceLoadErrors"] = pageSignals.formattedResourceLoadErrors(maxEntries: pageSignalsEntryLimit)
            result["contentBlockedLoads"] = String(pageSignals.blockedLoads)
            result["contentBlockedDomains"] = pageSignals.formattedContentBlockedDomains(maxEntries: pageSignalsEntryLimit)
        }

        return result
    }

    private func boolToStringValue(_ value: Bool?) -> String {
        switch value {
        case .init(true):
            return "1"
        case .init(false):
            return "0"
        default:
            return ""
        }
    }

    private func intToStringValue(_ value: Int?) -> String {
        value.map(String.init) ?? ""
    }

    private func encodeErrors(_ errors: [Error]) -> String {
        let errorDescriptions: [String] = errors.map {
            let error = $0 as NSError
            return "\(error.code) - \(error.domain):\(error.localizedDescription)"
        }
        let jsonString = try? String(data: JSONSerialization.data(withJSONObject: errorDescriptions), encoding: .utf8)!
        return jsonString ?? ""
    }

    private func addPageLoadTimingParameters(to result: inout [String: String], timing: WKPageLoadTiming) {
        guard let navigationStart = timing.navigationStart else { return }

        // Calculate all timing data as durations from navigation start (in milliseconds)
        if let firstVisual = timing.firstVisualLayout {
            let duration = firstVisual.timeIntervalSince(navigationStart)
            result["webKitFirstVisualLayoutMs"] = String(Int(duration * 1000))
        }

        if let firstPaint = timing.firstMeaningfulPaint {
            let duration = firstPaint.timeIntervalSince(navigationStart)
            result["webKitFirstMeaningfulPaintMs"] = String(Int(duration * 1000))
        }

        if let docComplete = timing.documentFinishedLoading {
            let duration = docComplete.timeIntervalSince(navigationStart)
            result["webKitDocumentCompleteMs"] = String(Int(duration * 1000))
        }

        if let allResources = timing.allSubresourcesFinishedLoading {
            let duration = allResources.timeIntervalSince(navigationStart)
            result["webKitAllResourcesCompleteMs"] = String(Int(duration * 1000))
        }
    }

}
