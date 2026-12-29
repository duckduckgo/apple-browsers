//
//  NewTabPageActionsManagerExtension.swift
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

import AppKitExtensions

import AIChat
import AppKit
import AutoconsentStats
import BrowserServicesKit
import Combine
import Common
import FoundationExtensions
import DDGSync
import History
import NewTabPage
import Persistence
import PrivacyConfig
import PrivacyStats
import Subscription

extension NewTabPageActionsManager {

    @MainActor
    convenience init(
        appearancePreferences: AppearancePreferences,
        customizationModel: NewTabPageCustomizationModel,
        bookmarkManager: BookmarkManager & URLFavoriteStatusProviding & RecentActivityFavoritesHandling,
        faviconManager: FaviconManagement,
        duckPlayerHistoryEntryTitleProvider: DuckPlayerHistoryEntryTitleProviding,
        contentBlocking: ContentBlockingProtocol,
        trackerDataManager: TrackerDataManager,
        activeRemoteMessageModel: ActiveRemoteMessageModel,
        historyCoordinator: HistoryProviderCoordinating,
        fireproofDomains: URLFireproofStatusProviding,
        privacyStats: PrivacyStatsCollecting,
        autoconsentStats: AutoconsentStatsCollecting,
        protectionsReportModel: NewTabPageProtectionsReportModel,
        freemiumDBPPromotionViewCoordinator: FreemiumDBPPromotionViewCoordinator,
        tld: TLD,
        fire: @escaping () async -> FireProtocol,
        keyValueStore: ThrowingKeyValueStoring,
        featureFlagger: FeatureFlagger,
        windowControllersManager: WindowControllersManagerProtocol  & AIChatTabManaging,
        tabsPreferences: TabsPreferences,
        newTabPageAIChatShortcutSettingProvider: NewTabPageAIChatShortcutSettingProviding,
        winBackOfferPromotionViewCoordinator: WinBackOfferPromotionViewCoordinator,
        subscriptionCardVisibilityManager: HomePageSubscriptionCardVisibilityManaging,
        homePageContinueSetUpModelPersistor: HomePageContinueSetUpModelPersisting,
        nextStepsCardsPersistor: NewTabPageNextStepsCardsPersisting,
        subscriptionCardPersistor: HomePageSubscriptionCardPersisting,
        duckPlayerPreferences: DuckPlayerPreferencesPersistor,
        syncService: DDGSyncing?,
        pinningManager: PinningManager,
        promoService: PromoService?,
        dockCustomization: DockCustomization,
        addToDockVideoPresenter: AddToDockVideoPresenting
    ) {
        let availabilityProvider = NewTabPageSectionsAvailabilityProvider(featureFlagger: featureFlagger)
        let favoritesPublisher = bookmarkManager.listPublisher.map({ $0?.favoriteBookmarks ?? [] }).eraseToAnyPublisher()
        let favoritesModel = NewTabPageFavoritesModel(
            actionsHandler: DefaultFavoritesActionsHandler(bookmarkManager: bookmarkManager),
            favoritesPublisher: favoritesPublisher,
            faviconsDidLoadPublisher: faviconManager.faviconsLoadedPublisher.filter({ $0 }).asVoid().eraseToAnyPublisher(),
            getLegacyIsViewExpandedSetting: UserDefaultsWrapper<Bool>(key: .homePageShowAllFavorites, defaultValue: true).wrappedValue
        )

        let customizationProvider = NewTabPageCustomizationProvider(
            customizationModel: customizationModel,
            appearancePreferences: appearancePreferences
        )
        let freemiumDBPBannerProvider = NewTabPageFreemiumDBPBannerProvider(model: freemiumDBPPromotionViewCoordinator)
        let winBackOfferBannerProvider = NewTabPageWinBackOfferBannerProvider(model: winBackOfferPromotionViewCoordinator)

        let privacyStatsModel = NewTabPagePrivacyStatsModel(
            visibilityProvider: protectionsReportModel,
            privacyStats: privacyStats,
            trackerDataProvider: PrivacyStatsTrackerDataProvider(contentBlocking: contentBlocking),
            eventMapping: NewTabPagePrivacyStatsEventHandler()
        )

        let recentActivityProvider = RecentActivityProvider(
            visibilityProvider: protectionsReportModel,
            historyCoordinator: historyCoordinator,
            urlFavoriteStatusProvider: bookmarkManager,
            duckPlayerHistoryEntryTitleProvider: duckPlayerHistoryEntryTitleProvider,
            trackerEntityPrevalenceComparator: ContentBlockingPrevalenceComparator(contentBlocking: contentBlocking)
        )
        let recentActivityModel = NewTabPageRecentActivityModel(
            activityProvider: recentActivityProvider,
            actionsHandler: DefaultRecentActivityActionsHandler(
                favoritesHandler: bookmarkManager,
                burner: RecentActivityItemBurner(fireproofStatusProvider: fireproofDomains, tld: tld, fire: fire)
            )
        )
        let suggestionContainer = SuggestionContainer(
            historyProvider: historyCoordinator,
            bookmarkProvider: SuggestionsBookmarkProvider(bookmarkManager: bookmarkManager),
            burnerMode: .regular,
            isUrlIgnored: { _ in false }
        )
        let suggestionsProvider = NewTabPageOmnibarSuggestionsProvider(
            suggestionContainer: suggestionContainer,
            searchPreferences: NSApp.delegateTyped.searchPreferences
        )
        let termsOfServiceStore = DuckAiTermsOfServiceStore()
        let omnibarActionHandler = NewTabPageOmnibarActionsHandler(
            windowControllersManager: windowControllersManager,
            tabsPreferences: tabsPreferences,
            historyCoordinator: historyCoordinator,
            aiChatDeleter: AIChatDeleter(historyCleaner: HistoryCleaner(
                featureFlagger: featureFlagger,
                privacyConfig: contentBlocking.privacyConfigurationManager,
                nativeStorageHandler: NSApp.delegateTyped.duckAiNativeStorageHandler,
                featureFlagProvider: AIChatFeatureFlagProvider(featureFlagger: featureFlagger)
            )),
            termsOfServiceDisclaimer: DuckAiTermsOfServiceDisclaimer(featureFlagger: featureFlagger, store: termsOfServiceStore),
            isPageContextErrorsEnabled: { featureFlagger.isFeatureOn(.aiChatPageContextErrors) }
        )
        let omnibarModelsProvider = NewTabPageOmnibarModelsProvider(featureFlagger: featureFlagger)
        let omnibarConfigProvider = NewTabPageOmnibarConfigProvider(
            keyValueStore: keyValueStore,
            aiChatShortcutSettingProvider: newTabPageAIChatShortcutSettingProvider,
            featureFlagger: featureFlagger,
            privacyConfigurationManager: contentBlocking.privacyConfigurationManager,
            aiChatPreferencesPersistor: NSApp.delegateTyped.aiChatPreferencesPersistor,
            searchPreferences: NSApp.delegateTyped.searchPreferences,
            windowControllersManager: windowControllersManager,
            duckAiStorageHandlerProvider: { burnerMode in
                NSApp.delegateTyped.burnerDuckAiStorageRegistry?.handler(for: burnerMode)
                    ?? NSApp.delegateTyped.duckAiNativeStorageHandler
            },
            termsOfServiceStore: termsOfServiceStore,
            attachmentPrivacyDisclosureStore: NSApp.delegateTyped.attachmentPrivacyDisclosureStore,
            duckAiLauncherPromo: NSApp.delegateTyped.duckAiLauncherPromo,
            // Reuses whatever the model picker last resolved, rather than repeating the subscription
            // lookup on every input activation.
            userTierProvider: { [weak omnibarModelsProvider] in omnibarModelsProvider?.lastResolvedUserTier ?? .free },
            availableModelsProvider: { [weak omnibarModelsProvider] in omnibarModelsProvider?.lastFetchedModels ?? [] },
            newChatDefaults: omnibarModelsProvider.newChatDefaults,
            isTrialEligibleProvider: { [weak omnibarModelsProvider] in omnibarModelsProvider?.isEligibleForFreeTrial ?? false },
            allowsSubscriptionUpsellProvider: { [weak omnibarModelsProvider] in omnibarModelsProvider?.allowsSubscriptionUpsell ?? false },
            aiChatTabOpener: NSApp.delegateTyped.aiChatTabOpener,
            promptSuggestionsProvider: NSApp.delegateTyped.aiChatPromptSuggestionsProvider
        )
        omnibarActionHandler.onCustomizeResponsesChanged = { [weak omnibarConfigProvider] in
            omnibarConfigProvider?.notifyCustomizeResponsesChanged()
        }
        omnibarActionHandler.newChatModelPixelParameters = { [weak omnibarConfigProvider] modelId, reasoningEffort, isImageGeneration in
            omnibarConfigProvider?.newChatModelPixelParameters(sentModelId: modelId, sentReasoningEffort: reasoningEffort, isImageGeneration: isImageGeneration)
        }
        let aiChatsProvider = NewTabPageOmnibarAiChatsProvider(
            featureFlagger: featureFlagger,
            configProvider: omnibarConfigProvider,
            suggestionsReader: AIChatSuggestionsReader(
                suggestionsReader: SuggestionsReader(
                    featureFlagger: featureFlagger,
                    privacyConfig: contentBlocking.privacyConfigurationManager,
                    nativeStorageHandler: NSApp.delegateTyped.duckAiNativeStorageHandler,
                    featureFlagProvider: AIChatFeatureFlagProvider(featureFlagger: featureFlagger)
                ),
                historySettings: AIChatHistorySettings(privacyConfig: contentBlocking.privacyConfigurationManager)
            ),
            searchPreferences: NSApp.delegateTyped.searchPreferences
        )
        omnibarConfigProvider.configure(aiChatsProvider: aiChatsProvider)
        let stateProvider = NewTabPageStateProvider(
            windowControllersManager: windowControllersManager,
            featureFlagger: featureFlagger
        )
        let dataImportProvider = BookmarksAndPasswordsImportStatusProvider(bookmarkManager: bookmarkManager, pinningManager: pinningManager)
        let passwordManagerPromoOfferDecider = NSApp.delegateTyped.makePasswordManagerPromoOfferDecider()
        let nextStepsPixelHandler = NewTabPageNextStepsCardsPixelHandler(
            persistor: nextStepsCardsPersistor,
            appearancePreferences: appearancePreferences,
            installDateProvider: { LocalStatisticsStore().installDate },
            passwordManagerOfferProvider: { MainActor.assumeMainThread(passwordManagerPromoOfferDecider.decideOffer) }
        )
        let nextStepsCardsProvider = NewTabPageNextStepsSingleCardProvider(
            cardActionHandler: NewTabPageNextStepsCardsActionHandler(
                defaultBrowserProvider: SystemDefaultBrowserProvider(),
                dockCustomizer: dockCustomization,
                dataImportProvider: dataImportProvider,
                tabOpener: NewTabPageTabOpener(),
                privacyConfigurationManager: contentBlocking.privacyConfigurationManager,
                pixelHandler: nextStepsPixelHandler,
                newTabPageNavigator: DefaultNewTabPageNavigator(),
                featureFlagger: featureFlagger,
                videoPresenter: addToDockVideoPresenter,
                windowControllersManager: windowControllersManager
            ),
            pixelHandler: nextStepsPixelHandler,
            persistor: nextStepsCardsPersistor,
            legacyPersistor: homePageContinueSetUpModelPersistor,
            legacySubscriptionCardPersistor: subscriptionCardPersistor,
            appearancePreferences: appearancePreferences,
            featureFlagger: featureFlagger,
            defaultBrowserProvider: SystemDefaultBrowserProvider(),
            dockCustomizer: dockCustomization,
            dataImportProvider: dataImportProvider,
            duckPlayerPreferences: duckPlayerPreferences,
            subscriptionCardVisibilityManager: subscriptionCardVisibilityManager,
            syncService: syncService,
            adBlockingAvailability: NSApp.delegateTyped.adBlockingAvailability,
            passwordManagerPromoOfferDecider: passwordManagerPromoOfferDecider,
            passwordManagerPromoOfferChanges: NSApp.delegateTyped.passwordManagerPromoOfferChanges
        )
        let buildType = StandardApplicationBuildType()

        if let promoService {
            let coordinator = freemiumDBPPromotionViewCoordinator

            // Register immediately so the delegate is available for trigger
            // evaluation and restore. The delegate uses promoService history
            // to fast-path eligibility during an active display window,
            // avoiding the wait for async product availability checks.
            let dateProvider: () -> Date
            if buildType.isDebugBuild || buildType.isReviewBuild {
                let debugDateStore = DebugSimulatedDateStore(keyValueStore: keyValueStore)
                dateProvider = { debugDateStore.simulatedDate ?? Date() }
            } else {
                dateProvider = Date.init
            }

            let delegate = FreemiumDBPPromoDelegate(
                coordinator: coordinator,
                historyProvider: promoService,
                promoId: PromoServiceFactory.freemiumDBP.id,
                dateProvider: dateProvider
            )
            promoService.setDelegate(for: PromoServiceFactory.freemiumDBP.id, delegate: delegate)

            let nextStepsDelegate = NextStepsCardsPromoDelegate(cardsProvider: nextStepsCardsProvider)
            promoService.setDelegate(for: PromoServiceFactory.nextSteps.id, delegate: nextStepsDelegate)
        }

        let environment: NewTabPageConfigurationClient.Environment = (buildType.isDebugBuild || buildType.isReviewBuild) ? .development : .production

        self.init(scriptClients: [
            NewTabPageConfigurationClient(
                environment: environment,
                sectionsAvailabilityProvider: availabilityProvider,
                sectionsVisibilityProvider: appearancePreferences,
                omnibarConfigProvider: omnibarConfigProvider,
                customBackgroundProvider: customizationProvider,
                linkOpener: NewTabPageLinkOpener(),
                eventMapper: NewTabPageConfigurationEventHandler(),
                stateProvider: stateProvider,
                isRebrandEnabled: featureFlagger.isFeatureOn(.newTabPageRebranding)
            ),
            NewTabPageCustomBackgroundClient(model: customizationProvider),
            NewTabPageRMFClient(remoteMessageProvider: activeRemoteMessageModel),
            NewTabPageFreemiumDBPClient(provider: freemiumDBPBannerProvider),
            NewTabPageNextStepsCardsClient(model: nextStepsCardsProvider),
            NewTabPageFavoritesClient(favoritesModel: favoritesModel, preferredFaviconSize: Int(Favicon.SizeCategory.medium.rawValue)),
            NewTabPageProtectionsReportClient(model: protectionsReportModel),
            NewTabPagePrivacyStatsClient(model: privacyStatsModel),
            NewTabPageRecentActivityClient(model: recentActivityModel),
            NewTabPageOmnibarClient(configProvider: omnibarConfigProvider,
                                    suggestionsProvider: suggestionsProvider,
                                    aiChatsProvider: aiChatsProvider,
                                    modelsProvider: omnibarModelsProvider,
                                    actionHandler: omnibarActionHandler,
                                    tabsProvider: NewTabPageOmnibarTabsProvider(windowControllersManager: windowControllersManager, featureFlagger: featureFlagger),
                                    subscriptionDialogPresenter: NewTabPageOmnibarSubscriptionDialogPresenter(
                                        coordinator: Application.appDelegate.subscriptionNavigationCoordinator,
                                        subscriptionManager: Application.appDelegate.subscriptionManager
                                    ),
                                    screenshotProvider: NewTabPageOmnibarScreenshotProvider(featureFlagger: featureFlagger)),
            NewTabPageWinBackOfferClient(provider: winBackOfferBannerProvider)
        ])
    }
}

struct NewTabPageTabOpener: NewTabPageNextStepsCardsTabOpening {
    @MainActor
    func openTab(_ tab: Tab) {
        Application.appDelegate.windowControllersManager.lastKeyMainWindowController?.mainViewController.tabCollectionViewModel.insertOrAppend(tab: tab, selected: true)
    }
}
