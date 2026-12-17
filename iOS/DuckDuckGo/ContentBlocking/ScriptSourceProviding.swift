//
//  ScriptSourceProviding.swift
//  DuckDuckGo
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

import Foundation
import AppTelemetry
import Combine
import BrowserServicesKit
import PrivacyConfig
import AIChat
import DDGSync
import enum UserScript.UserScriptError
import SegmentSkipPrefixList
import WebExtensions
import SitePermissions

public protocol ScriptSourceProviding {

    var loginDetectionEnabled: Bool { get }
    var sendDoNotSell: Bool { get }
    var sync: DDGSyncing { get }
    var privacyConfigurationManager: PrivacyConfigurationManaging { get }
    var autofillSourceProvider: AutofillUserScriptSourceProvider { get }
    var contentScopeProperties: ContentScopeProperties { get }
    /// The page-world Content Scope Scripts source every tab of this update shares.
    var contentScopeSource: ContentScopeScriptSource { get }
    /// The isolated Content Scope Scripts source every tab of this update shares.
    var contentScopeIsolatedSource: ContentScopeScriptSource { get }
    /// The page-world source for a web view that installs the given site permission scripts. Shared by every such web view of this update.
    func contentScopeSource(sitePermissions: SitePermissionsScripts) -> ContentScopeScriptSource
    /// The isolated source for a web view that installs the given site permission scripts. Shared by every such web view of this update.
    func contentScopeIsolatedSource(sitePermissions: SitePermissionsScripts) -> ContentScopeScriptSource
    var sessionKey: String { get }
    var messageSecret: String { get }
    var currentCohorts: [ContentScopeExperimentData] { get }
    var syncErrorHandler: SyncErrorHandling { get }
    var webExtensionAvailability: WebExtensionAvailabilityProviding? { get }
    var trackerProtectionDataSource: TrackerProtectionDataSource? { get }
    var aiChatBonusOffer: AIChatBonusOfferDependencies { get }
    var aiChatLocalModel: AIChatLocalModelDependencies? { get }
    var segmentSkipPrefixList: SegmentSkipPrefixListManager { get }
    /// Read once at launch, so a change applies after an app restart.
    var isBlankFrameOptimizationEnabled: Bool { get }

}

/// The site permission scripts a web view installs. Their content-scope features run only when the configuration
/// carries their settings, so only the sources of web views that install the scripts get them: without the scripts,
/// nothing would answer the features' messages.
public struct SitePermissionsScripts: OptionSet, Hashable {
    public let rawValue: Int

    public init(rawValue: Int) {
        self.rawValue = rawValue
    }

    public static let mediaCapture = SitePermissionsScripts(rawValue: 1 << 0)
    public static let geolocation = SitePermissionsScripts(rawValue: 1 << 1)

    /// What a tab installs: media capture always, geolocation where site permissions are supported.
    /// Used only to pick the sources to build ahead; a tab asks for the scripts it really has.
    static var tab: SitePermissionsScripts {
        if #available(iOS 16.0, *) {
            [.mediaCapture, .geolocation]
        } else {
            [.mediaCapture]
        }
    }

    fileprivate var contentScopeFeatures: [String: [String: Any]] {
        var features = [String: [String: Any]]()
        if contains(.mediaCapture) {
            features[MediaCaptureUserScript.featureNameValue] = MediaCaptureUserScript.featureSettings
        }
        if contains(.geolocation) {
            features[GeolocationUserScript.featureNameValue] = GeolocationUserScript.featureSettings
        }
        return features
    }

    fileprivate var contentScopeIsolatedFeatures: [String: [String: Any]] {
        contains(.geolocation) ? [GeolocationUserScript.policyFeatureName: GeolocationUserScript.policyFeatureSettings] : [:]
    }
}

struct DefaultScriptSourceProvider: ScriptSourceProviding {

    struct Dependencies {
        let appSettings: AppSettings
        let sync: DDGSyncing
        let privacyConfigurationManager: PrivacyConfigurationManaging
        let contentBlockingManager: ContentBlockerRulesManagerProtocol
        let fireproofing: Fireproofing
        let contentScopeExperimentsManager: ContentScopeExperimentsManaging
        let internalUserDecider: InternalUserDecider
        let syncErrorHandler: SyncErrorHandling
        let webExtensionAvailability: WebExtensionAvailabilityProviding?
        let aiChatBonusOffer: AIChatBonusOfferDependencies
        var aiChatLocalModel: AIChatLocalModelDependencies?
        let segmentSkipPrefixList: SegmentSkipPrefixListManager
        var isBlankFrameOptimizationEnabled: Bool = false
    }

    var loginDetectionEnabled: Bool { fireproofing.loginDetectionEnabled }
    let sendDoNotSell: Bool

    var sync: DDGSyncing

    let autofillSourceProvider: AutofillUserScriptSourceProvider
    let contentScopeProperties: ContentScopeProperties
    let sessionKey: String
    let messageSecret: String

    let privacyConfigurationManager: PrivacyConfigurationManaging
    let contentBlockingManager: ContentBlockerRulesManagerProtocol
    let fireproofing: Fireproofing
    let contentScopeExperimentsManager: ContentScopeExperimentsManaging
    var currentCohorts: [ContentScopeExperimentData] = []
    let syncErrorHandler: SyncErrorHandling
    let webExtensionAvailability: WebExtensionAvailabilityProviding?
    let trackerProtectionDataSource: TrackerProtectionDataSource?
    let aiChatBonusOffer: AIChatBonusOfferDependencies
    let aiChatLocalModel: AIChatLocalModelDependencies?
    let segmentSkipPrefixList: SegmentSkipPrefixListManager
    let isBlankFrameOptimizationEnabled: Bool
    private let contentScopeSources: ContentScopeScriptSources
    /// The sources with site permission settings, for each set of scripts a web view can install
    private let sitePermissionsContentScopeSources: [SitePermissionsScripts: ContentScopeScriptSources]

    var contentScopeSource: ContentScopeScriptSource { contentScopeSources.contentScope }
    var contentScopeIsolatedSource: ContentScopeScriptSource { contentScopeSources.contentScopeIsolated }

    func contentScopeSource(sitePermissions: SitePermissionsScripts) -> ContentScopeScriptSource {
        contentScopeSources(sitePermissions: sitePermissions).contentScope
    }

    func contentScopeIsolatedSource(sitePermissions: SitePermissionsScripts) -> ContentScopeScriptSource {
        contentScopeSources(sitePermissions: sitePermissions).contentScopeIsolated
    }

    private func contentScopeSources(sitePermissions: SitePermissionsScripts) -> ContentScopeScriptSources {
        sitePermissionsContentScopeSources[sitePermissions] ?? contentScopeSources
    }

    /// - Parameter isBrowserUiLockDetectionEnabled: Whether the isolated script asks pages to report that they handle their own
    ///   vertical gestures, from `BrowserUiLockConfigPatch.isDetectionEnabled`. Only tabs listen for those reports.
    /// - Parameter isAppleSurrogateRedirectionEnabled: `WebExtensionAvailabilityProviding.isAppleSurrogateRedirectionEnabled`,
    ///   read on the main thread by the caller. It asks WebKit for the loaded extensions, which is main-actor state, and
    ///   this initializer runs off the main thread.
    init(dependencies: Dependencies, isBrowserUiLockDetectionEnabled: Bool = false, isAppleSurrogateRedirectionEnabled: Bool = false) {

        sendDoNotSell = dependencies.appSettings.sendDoNotSell

        self.sync = dependencies.sync
        self.privacyConfigurationManager = dependencies.privacyConfigurationManager
        self.contentBlockingManager = dependencies.contentBlockingManager
        self.fireproofing = dependencies.fireproofing
        self.contentScopeExperimentsManager = dependencies.contentScopeExperimentsManager

        sessionKey = Self.generateSessionKey()
        messageSecret = Self.generateSessionKey()
        currentCohorts = Self.generateCurrentCohorts(experimentManager: contentScopeExperimentsManager)
        syncErrorHandler = dependencies.syncErrorHandler
        webExtensionAvailability = dependencies.webExtensionAvailability
        aiChatBonusOffer = dependencies.aiChatBonusOffer
        segmentSkipPrefixList = dependencies.segmentSkipPrefixList
        aiChatLocalModel = dependencies.aiChatLocalModel
        isBlankFrameOptimizationEnabled = dependencies.isBlankFrameOptimizationEnabled
        trackerProtectionDataSource = DefaultTrackerProtectionDataSource(
            contentBlockingManager: contentBlockingManager
        )

        contentScopeProperties = ContentScopeProperties(gpcEnabled: dependencies.appSettings.sendDoNotSell,
                                                        sessionKey: sessionKey,
                                                        messageSecret: messageSecret,
                                                        isInternalUser: dependencies.internalUserDecider.isInternalUser,
                                                        debug: AppUserDefaults().contentScopeDebugStateEnabled,
                                                        featureToggles: ContentScopeFeatureToggles.supportedFeaturesOniOS,
                                                        currentCohorts: currentCohorts)
        autofillSourceProvider = Self.makeAutofillSource(privacyConfigurationManager: privacyConfigurationManager,
                                                         properties: contentScopeProperties,
                                                         isBlankFrameOptimizationEnabled: dependencies.isBlankFrameOptimizationEnabled)
        contentScopeSources = ContentScopeScriptSources(privacyConfigurationManager: privacyConfigurationManager,
                                                        properties: contentScopeProperties,
                                                        surrogateTrackerData: trackerProtectionDataSource?.surrogateFilteredTrackerData,
                                                        disableScriptSurrogateInjection: isAppleSurrogateRedirectionEnabled,
                                                        contentScopeExcludedFeatures: [PrivacyFeature.autoconsent.rawValue, PrivacyFeature.eventHub.rawValue,
                                                                                       PrivacyFeature.aiChatBrowserTools.rawValue],
                                                        contentScopeIsolatedExcludedFeatures: ContentScopePrivacyConfigurationJSONGenerator.defaultExcludedFeatures
                                                            + [PrivacyFeature.aiChatBrowserTools.rawValue],
                                                        contentScopeIsolatedConfigPatch: { BrowserUiLockConfigPatch(base: $0, isDetectionEnabled: isBrowserUiLockDetectionEnabled) },
                                                        isBlankFrameOptimized: dependencies.isBlankFrameOptimizationEnabled,
                                                        onFailure: { error in
            if let error = error as? UserScriptError {
                error.fireLoadJSFailedPixelIfNeeded()
            }
            fatalError("Failed to build the Content Scope Scripts source: \(error)")
        })
        let contentScopeSources = self.contentScopeSources
        let sitePermissionsScripts: [SitePermissionsScripts] = [[.mediaCapture], [.geolocation], [.mediaCapture, .geolocation]]
        sitePermissionsContentScopeSources = Dictionary(uniqueKeysWithValues: sitePermissionsScripts.map {
            ($0, contentScopeSources.addingNativeFeatures(contentScope: $0.contentScopeFeatures,
                                                          contentScopeIsolated: $0.contentScopeIsolatedFeatures))
        })
    }

    /// Builds the Content Scope Scripts sources tabs use now, on the calling thread, rather than when the first tab asks for them.
    /// Also builds the isolated source without site permissions, which Duck Player uses.
    func buildContentScopeSources() {
        contentScopeSources(sitePermissions: .tab).build()
        contentScopeSources.contentScopeIsolated.prepareForInjection()
    }

    /// Builds the page-world source without site permissions, which only web views other than tabs use.
    /// Kept apart so tabs don't wait for it; call it off the main thread.
    func buildContentScopeSourcesForOtherWebViews() {
        contentScopeSources.contentScope.prepareForInjection()
    }

    private static func generateSessionKey() -> String { UUID().uuidString }
    
    private static func makeAutofillSource(privacyConfigurationManager: PrivacyConfigurationManaging,
                                           properties: ContentScopeProperties,
                                           isBlankFrameOptimizationEnabled: Bool) -> AutofillUserScriptSourceProvider {
        do {
            return try DefaultAutofillSourceProvider.Builder(privacyConfigurationManager: privacyConfigurationManager,
                                                             properties: properties,
                                                             isDebug: AppUserDefaults().autofillDebugScriptEnabled)
            .withJSLoading()
            .withBlankFrameOptimization(isBlankFrameOptimizationEnabled)
            .build()
        } catch {
            if let error = error as? UserScriptError {
                error.fireLoadJSFailedPixelIfNeeded()
            }
            fatalError("Failed to build DefaultAutofillSourceProvider: \(error)")
        }
    }
    
    private static func generateCurrentCohorts(experimentManager: ContentScopeExperimentsManaging) -> [ContentScopeExperimentData] {
        let experiments = experimentManager.resolveContentScopeScriptActiveExperiments()
        return experiments.map {
            ContentScopeExperimentData(feature: $0.value.parentID, subfeature: $0.key, cohort: $0.value.cohortID)
        }
    }

}
