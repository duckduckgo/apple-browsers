//
//  SettingsLegacyViewProvider.swift
//  DuckDuckGo
//
//  Copyright © 2023 DuckDuckGo. All rights reserved.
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

import UIKit
import SwiftUI
import DDGSync
import AppStatistics
import AppTelemetry
import BrowserServicesKit
import SyncUI_iOS
import Persistence
import Common
import FoundationExtensions
import Configuration
import SystemSettingsPiPTutorial
import AIChat
import DataBrokerProtection_iOS
import Subscription
import WebExtensions
import PixelKit
import SegmentSkipPrefixList
import WebPageTranslation

class SettingsLegacyViewProvider: ObservableObject {

    enum StoryboardName {
        static let homeRow = "HomeRow"
        static let feedback = "Feedback"
    }

    let syncService: DDGSyncing
    let syncDataProviders: SyncDataProviders
    let appSettings: AppSettings
    let bookmarksDatabase: CoreDataDatabase
    let tabManager: TabManager
    let syncPausedStateManager: any SyncPausedStateManaging
    let fireproofing: Fireproofing
    let favicons: FaviconManaging
    let websiteDataManager: WebsiteDataManaging
    let customConfigurationURLProvider: CustomConfigurationURLProviding
    let keyValueStore: ThrowingKeyValueStoring
    let productSurfaceTelemetry: ProductSurfaceTelemetry
    let systemSettingsPiPTutorialManager: SystemSettingsPiPTutorialManaging
    let daxDialogsManager: DaxDialogsManaging
    let dbpIOSPublicInterface: DBPIOSInterface.PublicInterface?
    let subscriptionDataReporter: SubscriptionDataReporting
    let remoteMessagingDebugHandler: RemoteMessagingDebugHandling
    let webExtensionManager: WebExtensionManaging?
    let syncAutoRestoreHandler: SyncAutoRestoreHandling
    let syncSetupAttemptTracker: SyncSetupAttemptTracker
    let duckAiNativeStorageHandler: DuckAiNativeStorageHandling?
    let aiChatBonusMessageLog: AIChatBonusMessageLog?
    let freemiumPIRDebugSettings: FreemiumPIRDebugSettings
    let freemiumDBPUserStateManager: FreemiumDBPUserStateManaging
    let promoCoordinationDiagnosticsProvider: PromoCoordinationDiagnosticsProviding?
    let promoCoordinationCooldownResetter: PromoCoordinationCooldownResetting?
    let translationModels: TranslationModels?
    let atRiskSegmentDebugSupport: AtRiskSegmentDebugSupport?
    let aiChatLocalModel: AIChatLocalModelDependencies?
    let segmentSkipPrefixList: SegmentSkipPrefixListManager
    let daxGreetingDebugging: DaxGreetingDebugging

    init(syncService: any DDGSyncing,
         syncDataProviders: SyncDataProviders,
         appSettings: any AppSettings,
         bookmarksDatabase: CoreDataDatabase,
         tabManager: TabManager,
         syncPausedStateManager: any SyncPausedStateManaging,
         fireproofing: Fireproofing,
         favicons: FaviconManaging,
         websiteDataManager: WebsiteDataManaging,
         customConfigurationURLProvider: CustomConfigurationURLProviding,
         keyValueStore: ThrowingKeyValueStoring,
         systemSettingsPiPTutorialManager: SystemSettingsPiPTutorialManaging,
         daxDialogsManager: DaxDialogsManaging,
         dbpIOSPublicInterface: DBPIOSInterface.PublicInterface?,
         subscriptionDataReporter: SubscriptionDataReporting,
         remoteMessagingDebugHandler: RemoteMessagingDebugHandling,
         productSurfaceTelemetry: ProductSurfaceTelemetry,
         webExtensionManager: WebExtensionManaging?,
         syncAutoRestoreHandler: SyncAutoRestoreHandling,
         syncSetupAttemptTracker: SyncSetupAttemptTracker,
         freemiumPIRDebugSettings: FreemiumPIRDebugSettings,
         freemiumDBPUserStateManager: FreemiumDBPUserStateManaging,
         daxGreetingDebugging: DaxGreetingDebugging,
         duckAiNativeStorageHandler: DuckAiNativeStorageHandling? = nil,
         aiChatBonusMessageLog: AIChatBonusMessageLog? = nil,
         promoCoordinationDiagnosticsProvider: PromoCoordinationDiagnosticsProviding? = nil,
         promoCoordinationCooldownResetter: PromoCoordinationCooldownResetting? = nil,
         translationModels: TranslationModels? = nil,
         atRiskSegmentDebugSupport: AtRiskSegmentDebugSupport? = nil,
         aiChatLocalModel: AIChatLocalModelDependencies? = nil,
         segmentSkipPrefixList: SegmentSkipPrefixListManager) {
        self.syncService = syncService
        self.syncDataProviders = syncDataProviders
        self.appSettings = appSettings
        self.bookmarksDatabase = bookmarksDatabase
        self.tabManager = tabManager
        self.syncPausedStateManager = syncPausedStateManager
        self.fireproofing = fireproofing
        self.favicons = favicons
        self.websiteDataManager = websiteDataManager
        self.customConfigurationURLProvider = customConfigurationURLProvider
        self.keyValueStore = keyValueStore
        self.systemSettingsPiPTutorialManager = systemSettingsPiPTutorialManager
        self.daxDialogsManager = daxDialogsManager
        self.dbpIOSPublicInterface = dbpIOSPublicInterface
        self.subscriptionDataReporter = subscriptionDataReporter
        self.remoteMessagingDebugHandler = remoteMessagingDebugHandler
        self.productSurfaceTelemetry = productSurfaceTelemetry
        self.webExtensionManager = webExtensionManager
        self.syncAutoRestoreHandler = syncAutoRestoreHandler
        self.syncSetupAttemptTracker = syncSetupAttemptTracker
        self.duckAiNativeStorageHandler = duckAiNativeStorageHandler
        self.aiChatBonusMessageLog = aiChatBonusMessageLog
        self.freemiumPIRDebugSettings = freemiumPIRDebugSettings
        self.freemiumDBPUserStateManager = freemiumDBPUserStateManager
        self.promoCoordinationDiagnosticsProvider = promoCoordinationDiagnosticsProvider
        self.promoCoordinationCooldownResetter = promoCoordinationCooldownResetter
        self.translationModels = translationModels
        self.atRiskSegmentDebugSupport = atRiskSegmentDebugSupport
        self.aiChatLocalModel = aiChatLocalModel
        self.segmentSkipPrefixList = segmentSkipPrefixList
        self.daxGreetingDebugging = daxGreetingDebugging
    }
    
    enum LegacyView {
        case addToDock,
             sync(PairingInfo?, showDeviceActivity: Bool = false),
             autofill,
             appIcon,
             unprotectedSites,
             fireproofSites,
             keyboard,
             feedback,
             passwordsImport,
             debug
    }

    private func instantiate(_ identifier: String, fromStoryboard name: String) -> UIViewController {
        let storyboard = UIStoryboard(name: name, bundle: nil)
        return storyboard.instantiateViewController(withIdentifier: identifier)
    }

    private func instantiateAppIconController(onChange: @escaping (AppIcon) -> Void) -> UIViewController {
        let hostingController = UIHostingController(rootView: SettingsAppIconPicker(onChange: onChange))
        hostingController.title = UserText.settingsIcon
        return hostingController
    }

    private func instantiateFireproofingController() -> UIViewController {
        return FireproofingSettingsViewController(fireproofing: fireproofing, favicons: favicons, websiteDataManager: websiteDataManager)
    }

    private func instantiateDebugController() -> UIViewController {
        return DebugScreensViewController(dependencies: .init(
            syncService: self.syncService,
            syncAutoRestoreHandler: self.syncAutoRestoreHandler,
            bookmarksDatabase: self.bookmarksDatabase,
            internalUserDecider: AppDependencyProvider.shared.internalUserDecider,
            tabManager: self.tabManager,
            tipKitUIActionHandler: TipKitDebugOptionsUIActionHandler(),
            fireproofing: self.fireproofing,
            customConfigurationURLProvider: self.customConfigurationURLProvider,
            keyValueStore: self.keyValueStore,
            systemSettingsPiPTutorialManager: self.systemSettingsPiPTutorialManager,
            daxDialogManager: self.daxDialogsManager,
            databaseDelegate: self.dbpIOSPublicInterface,
            debuggingDelegate: self.dbpIOSPublicInterface,
            runPrequisitesDelegate: self.dbpIOSPublicInterface,
            freemiumPIRDebugSettings: self.freemiumPIRDebugSettings,
            freemiumDBPUserStateManager: self.freemiumDBPUserStateManager,
            subscriptionDataReporter: self.subscriptionDataReporter,
            remoteMessagingDebugHandler: self.remoteMessagingDebugHandler,
            webExtensionManager: self.webExtensionManager,
            duckAiNativeStorageHandler: self.duckAiNativeStorageHandler,
            aiChatBonusMessageLog: self.aiChatBonusMessageLog,
            promoCoordinationDiagnosticsProvider: self.promoCoordinationDiagnosticsProvider,
            promoCoordinationCooldownResetter: self.promoCoordinationCooldownResetter,
            translationModels: self.translationModels,
            atRiskSegmentDebugSupport: self.atRiskSegmentDebugSupport,
            daxGreetingDebugging: self.daxGreetingDebugging,
            aiChatLocalModel: self.aiChatLocalModel,
            segmentSkipPrefixList: self.segmentSkipPrefixList))
    }

    // Legacy UIKit Views (Pushed unmodified)
    var addToDock: UIViewController { instantiate( "instructions", fromStoryboard: StoryboardName.homeRow) }
    var unprotectedSites: UIViewController { UnprotectedSitesViewController() }
    var fireproofSites: UIViewController { instantiateFireproofingController() }
    var keyboard: UIViewController {
        let controller = UIHostingController(rootView: KeyboardSettingsView())
        controller.title = UserText.settingsKeyboard
        return controller
    }
    var feedback: UIViewController { instantiate("Feedback", fromStoryboard: StoryboardName.feedback) }
    var debug: UIViewController { instantiateDebugController() }

    func appIconSettings(onChange: @escaping (AppIcon) -> Void) -> UIViewController {
        instantiateAppIconController(onChange: onChange)
    }

    @MainActor
    func syncSettings(source: String? = nil, pairingInfo: PairingInfo?) -> SyncSettingsViewController {
        return SyncSettingsViewController(syncService: self.syncService,
                                          syncBookmarksAdapter: self.syncDataProviders.bookmarksAdapter,
                                          syncCredentialsAdapter: self.syncDataProviders.credentialsAdapter,
                                          syncCreditCardsAdapter: self.syncDataProviders.creditCardsAdapter,
                                          appSettings: self.appSettings,
                                          syncPausedStateManager: self.syncPausedStateManager,
                                          source: source,
                                          pairingInfo: pairingInfo,
                                          syncAutoRestoreHandler: syncAutoRestoreHandler,
                                          syncSetupAttemptTracker: syncSetupAttemptTracker)
    }

    func loginSettings(delegate: AutofillSettingsViewControllerDelegate,
                       selectedAccount: SecureVaultModels.WebsiteAccount?,
                       selectedCard: SecureVaultModels.CreditCard?,
                       showPasswordManagement: Bool,
                       showCreditCardManagement: Bool,
                       showSettingsScreen: AutofillSettingsDestination?,
                       source: AutofillSettingsSource?) -> AutofillSettingsViewController {
        return AutofillSettingsViewController(appSettings: self.appSettings,
                                              syncService: self.syncService,
                                              syncDataProviders: self.syncDataProviders,
                                              selectedAccount: selectedAccount,
                                              selectedCard: selectedCard,
                                              showPasswordManagement: showPasswordManagement,
                                              showCardManagement: showCreditCardManagement,
                                              showSettingsScreen: showSettingsScreen,
                                              source: source ?? .settings,
                                              bookmarksDatabase: self.bookmarksDatabase,
                                              favoritesDisplayMode: self.appSettings.favoritesDisplayMode,
                                              keyValueStore: keyValueStore,
                                              productSurfaceTelemetry: self.productSurfaceTelemetry)
    }

    private func makeDataImportViewController(importScreen: DataImportViewModel.ImportScreen,
                                              delegate: DataImportViewControllerDelegate) -> DataImportViewController {
        let dataImportManager = DataImportManager(reporter: SecureVaultReporter(),
                                                  bookmarksDatabase: bookmarksDatabase,
                                                  favoritesDisplayMode: self.appSettings.favoritesDisplayMode,
                                                  tld: AppDependencyProvider.shared.storageCache.tld)
        let viewController = DataImportViewController(importManager: dataImportManager,
                                                      importScreen: importScreen,
                                                      syncService: syncService,
                                                      keyValueStore: keyValueStore)
        viewController.delegate = delegate
        return viewController
    }

    func importPasswords(importScreen: DataImportViewModel.ImportScreen = .settings,
                         delegate: DataImportViewControllerDelegate,
                         onFinished: (() -> Void)? = nil) -> UIViewController {
        switch DataImportEntryPointHandler().destination(for: importScreen) {
        case .legacy(let importScreen):
            return makeDataImportViewController(importScreen: importScreen, delegate: delegate)
        case .hub:
            PixelKit.fire(Pixel.Event.importHubEntryTapped, options: .parameters(importScreen.importHubEntryPointParameters))
            return DataImportHubViewController(syncService: syncService,
                                                keyValueStore: keyValueStore,
                                                bookmarksDatabase: bookmarksDatabase,
                                                favoritesDisplayMode: appSettings.favoritesDisplayMode,
                                                entryPoint: importScreen,
                                                onFinished: onFinished)
        }
    }

}
