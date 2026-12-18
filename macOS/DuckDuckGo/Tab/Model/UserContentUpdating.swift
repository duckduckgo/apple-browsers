//
//  UserContentUpdating.swift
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

import AIChat
import Foundation
import Combine
import Common
import FoundationExtensions
import BrowserServicesKit
import History
import NewTabPage
import Onboarding
import Persistence
import PrivacyConfig
import UserScript
import Configuration
import DDGSync
import WebExtensions

extension ContentBlockerRulesIdentifier.Difference {
    static let notification = ContentBlockerRulesIdentifier.Difference(rawValue: 1 << 8)
}

protocol UserScriptDependenciesProviding: AnyObject {
    var syncService: DDGSyncing? { get }
}

final class UserContentUpdating {

    private typealias Update = ContentBlockerRulesManager.UpdateEvent
    struct NewContent: UserContentControllerNewContent {
        let rulesUpdate: ContentBlockerRulesManager.UpdateEvent
        let sourceProvider: ScriptSourceProviding

        var makeUserScripts: @MainActor (ScriptSourceProviding) -> UserScripts {
            { sourceProvider in
                UserScripts(with: sourceProvider)
            }
        }
    }

    @Published private var bufferedValue: NewContent?
    private var cancellable: AnyCancellable?

    private(set) var userContentBlockingAssets: AnyPublisher<UserContentUpdating.NewContent, Never>!

    weak var userScriptDependenciesProvider: UserScriptDependenciesProviding? {
        didSet {
            isDependenciesProviderInitialized = true
        }
    }

    /// This property is used to avoid race condition upon app initialization.
    ///
    /// `makeValue` closure in the initializer requires `userScriptDependenciesProvider`
    /// but the dependencies provider is only set after the initializer returns.
    /// In the rare case when `AppDelegate.init` takes too long, and content blocking
    /// rules get updated before dependencies provider is assigned, `makeValue` might use
    /// nil dependencies. By halting `updatesStream` until this property
    /// is `true` we ensure that `ScriptSourceProvider` is initialized with a correct
    /// values of user script dependencies.
    ///
    /// - Note: This was introduced for "New Tab Page per Tab" feature that has
    ///         ultimately been reverted. This logic stays in place to support
    ///         future user script dependencies that may need similar handling.
    ///
    @Published private var isDependenciesProviderInitialized: Bool = false

    @MainActor
    private lazy var syncServiceProvider: () -> DDGSyncing? = { [weak userScriptDependenciesProvider] in
        return userScriptDependenciesProvider?.syncService
    }

    @MainActor
    init(contentBlockerRulesManager: ContentBlockerRulesManagerProtocol,
         privacyConfigurationManager: PrivacyConfigurationManaging,
         trackerDataManager: TrackerDataManager,
         configStorage: ConfigurationStoring,
         webTrackingProtectionPreferences: WebTrackingProtectionPreferences,
         cookiePopupProtectionPreferences: CookiePopupProtectionPreferences,
         duckPlayer: DuckPlayer,
         experimentManager: @autoclosure @escaping () -> ContentScopeExperimentsManaging,
         tld: TLD,
         featureFlagger: FeatureFlagger,
         onboardingNavigationDelegate: OnboardingNavigating,
         onboardingPathStarter: @escaping () -> ContextualOnboardingPathStarting,
         onboardingAIModelsPrefetcher: OnboardingAIModelsPrefetching,
         appearancePreferences: AppearancePreferences,
         themeManager: ThemeManaging,
         startupPreferences: StartupPreferences,
         windowControllersManager: WindowControllersManagerProtocol,
         bookmarkManager: BookmarkManager & HistoryViewBookmarksHandling,
         pinningManager: PinningManager,
         historyCoordinator: HistoryDataSource,
         fireproofDomains: DomainFireproofStatusProviding,
         fireCoordinator: FireCoordinator,
         autoconsentManagement: AutoconsentManagement,
         contentScopePreferences: ContentScopePreferences,
         syncErrorHandler: SyncErrorHandling,
         aiChatBonusOffer: AIChatBonusOfferDependencies,
         webExtensionAvailability: WebExtensionAvailabilityProviding?,
         dockCustomization: DockCustomization,
         reinstallUserDetection: ReinstallingUserDetecting,
         installDateProvider: @escaping () -> Date,
         topSitesPickerFaviconSeeder: TopSitesPickerFaviconSeederProtocol,
         selectionToolsAvailability: AnyPublisher<SelectionToolsAvailability, Never>
    ) {
        func onNotificationWithInitial(_ name: Notification.Name) -> AnyPublisher<Notification, Never> {
            return NotificationCenter.default.publisher(for: name)
                .prepend([Notification(name: .init(rawValue: "initial"))])
                .eraseToAnyPublisher()
        }

        func combine(_ update: Update, _ notification: Notification) -> Update {
            var changes = update.changes
            changes[notification.name.rawValue] = .notification
            return Update(rules: update.rules, changes: changes, completionTokens: update.completionTokens)
        }

        // 2. Publish ContentBlockingAssets(Rules+Scripts) for WKUserContentController per subscription
        self.userContentBlockingAssets = $bufferedValue
            .compactMap { $0 } // drop initial nil
            .eraseToAnyPublisher()

        let makeValue: (Update, SelectionToolsAvailability) async -> NewContent = { [weak self] rulesUpdate, selectionToolsAvailability in
            let syncServiceProvider = self?.syncServiceProvider ?? { nil }
            // It asks WebKit for the loaded extensions, which is main-actor state, so read it before going to the background
            let isAppleSurrogateRedirectionEnabled = await MainActor.run {
                webExtensionAvailability?.isAppleSurrogateRedirectionEnabled == true
            }
            let newContentTask = Task.detached(priority: .utility) {
                let sourceProvider = ScriptSourceProvider(configStorage: configStorage,
                                                          privacyConfigurationManager: privacyConfigurationManager,
                                                          webTrackingProtectionPreferences: webTrackingProtectionPreferences,
                                                          cookiePopupProtectionPreferences: cookiePopupProtectionPreferences,
                                                          duckPlayer: duckPlayer,
                                                          contentBlockingManager: contentBlockerRulesManager,
                                                          trackerDataManager: trackerDataManager,
                                                          experimentManager: experimentManager(),
                                                          tld: tld,
                                                          featureFlagger: featureFlagger,
                                                          onboardingNavigationDelegate: onboardingNavigationDelegate,
                                                          onboardingPathStarter: onboardingPathStarter,
                                                          onboardingAIModelsPrefetcher: onboardingAIModelsPrefetcher,
                                                          appearancePreferences: appearancePreferences,
                                                          themeManager: themeManager,
                                                          startupPreferences: startupPreferences,
                                                          windowControllersManager: windowControllersManager,
                                                          bookmarkManager: bookmarkManager,
                                                          pinningManager: pinningManager,
                                                          historyCoordinator: historyCoordinator,
                                                          fireproofDomains: fireproofDomains,
                                                          fireCoordinator: fireCoordinator,
                                                          autoconsentManagement: autoconsentManagement,
                                                          contentScopePreferences: contentScopePreferences,
                                                          syncServiceProvider: syncServiceProvider,
                                                          syncErrorHandler: syncErrorHandler,
                                                          aiChatBonusOffer: aiChatBonusOffer,
                                                          webExtensionAvailability: webExtensionAvailability,
                                                          dockCustomization: dockCustomization,
                                                          reinstallUserDetection: reinstallUserDetection,
                                                          installDateProvider: installDateProvider,
                                                          topSitesPickerFaviconSeeder: topSitesPickerFaviconSeeder,
                                                          selectionToolsAvailability: selectionToolsAvailability,
                                                          isAppleSurrogateRedirectionEnabled: isAppleSurrogateRedirectionEnabled)
                // Every tab shares these, so build them here rather than when the first tab asks
                sourceProvider.buildContentScopeSources()
                return NewContent(rulesUpdate: rulesUpdate, sourceProvider: sourceProvider)
            }
            return await newContentTask.value
        }

        let updatesStream = AsyncStream { continuation in
            // 1. Collect updates from ContentBlockerRulesManager and generate UserScripts based on its output
            let cancellable = contentBlockerRulesManager.updatesPublisher
            // regenerate UserScripts on gpcEnabled preference updated
                .combineLatest(webTrackingProtectionPreferences.$isGPCEnabled)
                .map { $0.0 } // drop gpcEnabled value: $0.1
            // and when the user becomes internal, which Content Scope Scripts read from the per-update properties
                .combineLatest(featureFlagger.internalUserDecider.isInternalUserPublisher.removeDuplicates())
                .map { $0.0 } // drop isInternalUser value: $0.1
                .combineLatest(onNotificationWithInitial(.autofillUserSettingsDidChange), combine)
                .combineLatest(onNotificationWithInitial(.autofillScriptDebugSettingsDidChange), combine)
                .combineLatest(onNotificationWithInitial(.contentScopeDebugStateDidChange), combine)
            // regenerate UserScripts on selection tools availability change, so new pages get it in their injected config.
            // The value is kept: the shared isolated source is built from it, off the main thread.
                .combineLatest(selectionToolsAvailability)
                .combineLatest($isDependenciesProviderInitialized.removeDuplicates())
                .filter { (_, isInitialized) in isInitialized } // only proceed if provider was initialized
                .sink { (value, _) in
                    continuation.yield(value)
                }

            continuation.onTermination = { _ in
                cancellable.cancel()
            }
        }
            .map { await makeValue($0.0, $0.1) }

        updatesTask = Task {
            // DefaultScriptSourceProvider instance should be created once per rules/config change and fed into UserScripts initialization
            for await value in updatesStream {
                bufferedValue = value
            }
        }
    }

    private var updatesTask: Task<Void, Never>?

    deinit {
        updatesTask?.cancel()
    }
}
