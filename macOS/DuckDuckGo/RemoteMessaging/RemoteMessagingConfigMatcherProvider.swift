//
//  RemoteMessagingConfigMatcherProvider.swift
//
//  Copyright © 2024 DuckDuckGo. All rights reserved.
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

import AIChat
import Bookmarks
import BrowserServicesKit
import Common
import FoundationExtensions
import DataBrokerProtection_macOS
import FeatureFlags_macOS
import Foundation
import Freemium
import Persistence
import PrivacyConfig
import RemoteMessaging
import Subscription
import VPN

extension DefaultWaitlistActivationDateStore: VPNActivationDateProviding {}

final class RemoteMessagingConfigMatcherProvider: RemoteMessagingConfigMatcherProviding {

    convenience init(
        database: CoreDataDatabase,
        bookmarksDatabase: CoreDataDatabase,
        appearancePreferences: AppearancePreferences,
        startupPreferences: StartupPreferences,
        duckPlayerPreferencesPersistor: @escaping @autoclosure () -> DuckPlayerPreferencesPersistor = DuckPlayerPreferencesUserDefaultsPersistor(),
        pinnedTabsManagerProvider: PinnedTabsManagerProviding,
        internalUserDecider: InternalUserDecider,
        subscriptionManager: any SubscriptionStatusProviding & SubscriptionPurchasing,
        featureFlagger: FeatureFlagger,
        themeManager: ThemeManaging,
        dbpDataManagerProvider: (() -> DataBrokerProtectionDataManaging?)? = nil,
        isReturningUser: @escaping () -> Bool?,
        aiChatPreferencesStorage: AIChatPreferencesStorage = DefaultAIChatPreferencesStorage(),
        triedAIChatDuringOnboarding: Bool = false,
        aiChatBonusStateProvider: AIChatBonusStateProviding,
        isWebExtensionsInstalled: @escaping @MainActor () -> Bool = { false }
    ) {
        self.init(
            bookmarksDatabase: bookmarksDatabase,
            appearancePreferences: appearancePreferences,
            startupPreferences: startupPreferences,
            duckPlayerPreferencesPersistor: duckPlayerPreferencesPersistor(),
            pinnedTabsManagerProvider: pinnedTabsManagerProvider,
            internalUserDecider: internalUserDecider,
            statisticsStore: LocalStatisticsStore(pixelDataStore: LocalPixelDataStore(database: database)),
            featureDiscovery: DefaultFeatureDiscovery(),
            variantManager: DefaultVariantManager(database: database),
            subscriptionManager: subscriptionManager,
            featureFlagger: featureFlagger,
            themeManager: themeManager,
            dbpDataManagerProvider: dbpDataManagerProvider,
            isReturningUser: isReturningUser,
            aiChatPreferencesStorage: aiChatPreferencesStorage,
            triedAIChatDuringOnboarding: triedAIChatDuringOnboarding,
            aiChatBonusStateProvider: aiChatBonusStateProvider,
            isWebExtensionsInstalled: isWebExtensionsInstalled
        )
    }

    init(
        bookmarksDatabase: CoreDataDatabase,
        appearancePreferences: AppearancePreferences,
        startupPreferences: StartupPreferences,
        duckPlayerPreferencesPersistor: @escaping @autoclosure () -> DuckPlayerPreferencesPersistor = DuckPlayerPreferencesUserDefaultsPersistor(),
        pinnedTabsManagerProvider: PinnedTabsManagerProviding,
        internalUserDecider: InternalUserDecider,
        statisticsStore: @escaping @autoclosure () -> StatisticsStore,
        featureDiscovery: @escaping @autoclosure () -> FeatureDiscovery,
        variantManager: @escaping @autoclosure () -> VariantManager,
        subscriptionManager: any SubscriptionStatusProviding & SubscriptionPurchasing,
        featureFlagger: FeatureFlagger,
        themeManager: ThemeManaging,
        dbpDataManagerProvider: (() -> DataBrokerProtectionDataManaging?)? = nil,
        isReturningUser: @escaping () -> Bool?,
        aiChatPreferencesStorage: AIChatPreferencesStorage = DefaultAIChatPreferencesStorage(),
        triedAIChatDuringOnboarding: Bool = false, // macOS onboarding has no Duck.ai step yet
        aiChatBonusStateProvider: AIChatBonusStateProviding,
        isWebExtensionsInstalled: @escaping @MainActor () -> Bool = { false }
    ) {
        self.bookmarksDatabase = bookmarksDatabase
        self.appearancePreferences = appearancePreferences
        self.startupPreferences = startupPreferences
        self.duckPlayerPreferencesPersistor = duckPlayerPreferencesPersistor
        self.pinnedTabsManagerProvider = pinnedTabsManagerProvider
        self.internalUserDecider = internalUserDecider
        self.statisticsStore = statisticsStore
        self.featureDiscovery = featureDiscovery
        self.variantManager = variantManager
        self.subscriptionManager = subscriptionManager
        self.featureFlagger = featureFlagger
        self.themeManager = themeManager
        self.dbpDataManagerProvider = dbpDataManagerProvider
        self.isReturningUser = isReturningUser
        self.aiChatPreferencesStorage = aiChatPreferencesStorage
        self.triedAIChatDuringOnboarding = triedAIChatDuringOnboarding
        self.aiChatBonusStateProvider = aiChatBonusStateProvider
        self.isWebExtensionsInstalled = isWebExtensionsInstalled
    }

    let bookmarksDatabase: CoreDataDatabase
    let appearancePreferences: AppearancePreferences
    let startupPreferences: StartupPreferences
    let duckPlayerPreferencesPersistor: () -> DuckPlayerPreferencesPersistor
    let pinnedTabsManagerProvider: PinnedTabsManagerProviding
    let internalUserDecider: InternalUserDecider
    let statisticsStore: () -> StatisticsStore
    let featureDiscovery: () -> FeatureDiscovery
    let variantManager: () -> VariantManager
    let subscriptionManager: any SubscriptionStatusProviding & SubscriptionPurchasing
    let featureFlagger: FeatureFlagger
    let themeManager: ThemeManaging
    let dbpDataManagerProvider: (() -> DataBrokerProtectionDataManaging?)?
    let isReturningUser: () -> Bool?
    let aiChatPreferencesStorage: AIChatPreferencesStorage
    let triedAIChatDuringOnboarding: Bool
    let aiChatBonusStateProvider: AIChatBonusStateProviding
    let isWebExtensionsInstalled: @MainActor () -> Bool

    func refreshConfigMatcher(using store: RemoteMessagingStoring) async -> RemoteMessagingConfigMatcher {

        var bookmarksCount = 0
        var favoritesCount = 0
        let context = bookmarksDatabase.makeContext(concurrencyType: .privateQueueConcurrencyType)
        context.performAndWait {
            bookmarksCount = BookmarkUtils.numberOfBookmarks(in: context)
            favoritesCount = BookmarkUtils.numberOfFavorites(for: appearancePreferences.favoritesDisplayMode, in: context)
        }

        let isDuckDuckGoSubscriber = subscriptionManager.isUserAuthenticated
        let isSubscriptionEligibleUser = subscriptionManager.isSubscriptionPurchaseEligible

        let activationDateStore = DefaultWaitlistActivationDateStore(source: .netP)
        let daysSinceNetworkProtectionEnabled = activationDateStore.daysSinceActivation() ?? -1

        let autofillUsageStore = AutofillUsageStore(standardUserDefaults: .standard, appGroupUserDefaults: nil)

        var subscriptionDaysSinceSubscribed = -1
        var subscriptionDaysUntilExpiry = -1
        var isSubscriptionActive = false
        var isSubscriptionExpiring = false
        var isSubscriptionExpired = false
        var subscriptionPurchasePlatform: String?
        var subscriptionTier: String?
        var subscriptionFreeTrialActive = false
        let surveyActionMapper: RemoteMessagingSurveyActionMapping

        let statisticsStore = self.statisticsStore()
        let featureDiscovery = self.featureDiscovery()

        do {
            if let subscription = try await subscriptionManager.getSubscription() {
                subscriptionDaysSinceSubscribed = Calendar.current.numberOfDaysBetween(subscription.startedAt, and: Date()) ?? -1
                subscriptionDaysUntilExpiry = Calendar.current.numberOfDaysBetween(Date(), and: subscription.expiresOrRenewsAt) ?? -1
                subscriptionPurchasePlatform = subscription.platform.rawValue
                subscriptionTier = subscription.tier?.rawValue
                subscriptionFreeTrialActive = subscription.hasActiveTrialOffer

                switch subscription.status {
                case .autoRenewable, .gracePeriod:
                    isSubscriptionActive = true
                case .notAutoRenewable:
                    isSubscriptionActive = true
                    isSubscriptionExpiring = true
                case .expired, .inactive:
                    isSubscriptionExpired = true
                case .unknown:
                    break // Not supported in RMF
                }

                surveyActionMapper = DefaultRemoteMessagingSurveyURLBuilder(
                    statisticsStore: statisticsStore,
                    vpnActivationDateStore: DefaultWaitlistActivationDateStore(source: .netP),
                    subscriptionDataProvider: subscription,
                    autofillUsageStore: autofillUsageStore,
                    featureDiscovery: featureDiscovery
                )
            } else {
                surveyActionMapper = DefaultRemoteMessagingSurveyURLBuilder(
                    statisticsStore: statisticsStore,
                    vpnActivationDateStore: DefaultWaitlistActivationDateStore(source: .netP),
                    subscriptionDataProvider: nil,
                    autofillUsageStore: autofillUsageStore,
                    featureDiscovery: featureDiscovery
                )
            }
        } catch {
            surveyActionMapper = DefaultRemoteMessagingSurveyURLBuilder(
                statisticsStore: statisticsStore,
                vpnActivationDateStore: DefaultWaitlistActivationDateStore(source: .netP),
                subscriptionDataProvider: nil,
                autofillUsageStore: autofillUsageStore,
                featureDiscovery: featureDiscovery
            )
        }

        let dismissedMessageIds = store.fetchDismissedRemoteMessageIDs()
        let shownMessageIds = store.fetchShownRemoteMessageIDs()

        let duckPlayerPreferencesPersistor = duckPlayerPreferencesPersistor()

        let deprecatedRemoteMessageStorage = DefaultSurveyRemoteMessagingStorage.surveys()

        let freemiumDBPUserStateManager = DefaultFreemiumDBPUserStateManager(userDefaults: .dbp)
        let isCurrentFreemiumDBPUser = !subscriptionManager.isUserAuthenticated && freemiumDBPUserStateManager.didActivate
        let hasPIREntitlement = (try? await subscriptionManager.isFeatureIncludedInSubscription(.dataBrokerProtection)) ?? false

        let dbpDataManager = dbpDataManagerProvider?()
        let isCurrentPIRUser: Bool

        if isCurrentFreemiumDBPUser || hasPIREntitlement, let dbpDataManager {
            let profile = try? dbpDataManager.fetchProfile()
            isCurrentPIRUser = profile != nil
        } else {
            isCurrentPIRUser = false
        }

        let pinnedTabsCount: Int = await MainActor.run {
            pinnedTabsManagerProvider.currentPinnedTabManagers.map { $0.tabCollection.tabs.count }.reduce(0, +)
        }

        let isWebExtensionsInstalled = await MainActor.run { self.isWebExtensionsInstalled() }

        let enabledFeatureFlags: [String] = FeatureFlag.allCases.filter { flag in
            flag.cohortType == nil && featureFlagger.isFeatureOn(for: flag)
        }.map(\.rawValue)

        let hardwareCanUpgradeOS = SupportedOSChecker(featureFlagger: featureFlagger).osUpgradeCapability.canUpgradeOS
        let canUpgradeOS = OSUpgradeCapabilityOverridePersistor().canUpgradeOS(default: hardwareCanUpgradeOS)

        let isAIChatEnabled = aiChatPreferencesStorage.isAIFeaturesEnabled
        // `nil` when the bonus record can't be read, so a rule using it fails rather than assuming no boost.
        let isAIChatBoostActive = try? aiChatBonusStateProvider.isBoostActive()

        return RemoteMessagingConfigMatcher(
            appAttributeMatcher: AppAttributeMatcher(statisticsStore: statisticsStore,
                                                     variantManager: variantManager(),
                                                     isInternalUser: internalUserDecider.isInternalUser,
                                                     isInstalledMacAppStore: AppVersion.isAppStoreBuild,
                                                     canUpgradeOS: canUpgradeOS),
            userAttributeMatcher: UserAttributeMatcher(statisticsStore: statisticsStore,
                                                       featureDiscovery: featureDiscovery,
                                                       variantManager: variantManager(),
                                                       bookmarksCount: bookmarksCount,
                                                       favoritesCount: favoritesCount,
                                                       appTheme: appearancePreferences.themeAppearance.rawValue,
                                                       daysSinceNetPEnabled: daysSinceNetworkProtectionEnabled,
                                                       isSubscriptionEligibleUser: isSubscriptionEligibleUser,
                                                       isDuckDuckGoSubscriber: isDuckDuckGoSubscriber,
                                                       subscriptionDaysSinceSubscribed: subscriptionDaysSinceSubscribed,
                                                       subscriptionDaysUntilExpiry: subscriptionDaysUntilExpiry,
                                                       subscriptionPurchasePlatform: subscriptionPurchasePlatform,
                                                       subscriptionTier: subscriptionTier,
                                                       isSubscriptionActive: isSubscriptionActive,
                                                       isSubscriptionExpiring: isSubscriptionExpiring,
                                                       isSubscriptionExpired: isSubscriptionExpired,
                                                       subscriptionFreeTrialActive: subscriptionFreeTrialActive,
                                                       dismissedMessageIds: dismissedMessageIds,
                                                       shownMessageIds: shownMessageIds,
                                                       pinnedTabsCount: pinnedTabsCount,
                                                       hasCustomHomePage: startupPreferences.launchToCustomHomePage,
                                                       isDuckPlayerOnboarded: duckPlayerPreferencesPersistor.youtubeOverlayAnyButtonPressed,
                                                       isDuckPlayerEnabled: duckPlayerPreferencesPersistor.duckPlayerModeBool != false,
                                                       isCurrentFreemiumPIRUser: isCurrentFreemiumDBPUser,
                                                       isCurrentPIRUser: isCurrentPIRUser,
                                                       isWebExtensionsInstalled: isWebExtensionsInstalled,
                                                       dismissedDeprecatedMacRemoteMessageIds: deprecatedRemoteMessageStorage.dismissedMessageIDs(),
                                                       enabledFeatureFlags: enabledFeatureFlags,
                                                       isReturningUser: isReturningUser(),
                                                       isAIChatEnabled: isAIChatEnabled,
                                                       triedAIChatDuringOnboarding: triedAIChatDuringOnboarding,
                                                       isAIChatBoostActive: isAIChatBoostActive),
            percentileStore: RemoteMessagingPercentileUserDefaultsStore(keyValueStore: UserDefaults.standard),
            surveyActionMapper: surveyActionMapper,
            dismissedMessageIds: dismissedMessageIds
        )
    }
}

extension DuckDuckGoSubscription: @retroactive SubscriptionSurveyDataProviding {
    public var subscriptionStatus: String? {
        return status.remoteMessagingFrameworkValue
    }

    public var subscriptionPlatform: String? {
        return platform.rawValue
    }

    public var subscriptionBilling: String? {
        return billingPeriod.remoteMessagingFrameworkValue
    }

    public var subscriptionTier: String? {
        return tier?.rawValue
    }

    public var subscriptionStartDate: Date? {
        return startedAt
    }

    public var subscriptionExpiryDate: Date? {
        return expiresOrRenewsAt
    }

    public var subscriptionTrialActive: Bool? {
        return hasActiveTrialOffer
    }
}
