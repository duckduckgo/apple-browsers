//
//  RemoteMessagingClient.swift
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
import AppKit
import Combine
import Common
import FoundationExtensions
import Configuration
import Foundation
import BrowserServicesKit
import Persistence
import PixelKit
import PrivacyConfig
import RemoteMessaging
import Subscription
import DataBrokerProtection_macOS

protocol RemoteMessagingStoreProviding {
    func makeRemoteMessagingStore(database: CoreDataDatabase, availabilityProvider: RemoteMessagingAvailabilityProviding) -> RemoteMessagingStoring
}

struct DefaultRemoteMessagingStoreProvider: RemoteMessagingStoreProviding {
    private let pixelFiring: (any PixelKitFiring)?

    init(pixelFiring: (any PixelKitFiring)? = PixelKit.shared) {
        self.pixelFiring = pixelFiring
    }

    func makeRemoteMessagingStore(database: CoreDataDatabase, availabilityProvider: RemoteMessagingAvailabilityProviding) -> RemoteMessagingStoring {
        RemoteMessagingStore(
            database: database,
            notificationCenter: .default,
            errorEvents: RemoteMessagingStoreErrorHandling(),
            autoDismissEvents: EventMapping<RemoteMessageAutoDismissEvent> { event, _, _, _ in
                switch event {
                case .messageAutoDismissed(let messageID):
                    pixelFiring?.fire(RemoteMessagePixel.autoDismissed(messageID: messageID))
                }
            },
            enforcesMaxImpressions: true,
            remoteMessagingAvailabilityProvider: availabilityProvider
        )
    }
}

private enum RemoteMessagePixel: PixelKit.Event {
    case autoDismissed(messageID: String)

    var name: String {
        switch self {
        case .autoDismissed:
            return "m_mac_remote_message_auto_dismissed"
        }
    }

    var parameters: [String: String]? {
        switch self {
        case .autoDismissed(let messageID):
            return ["message": messageID]
        }
    }

    var standardParameters: [PixelKitStandardParameter]? { nil }
    var namePrefix: PixelKitNamePrefix { .none }
}

final class RemoteMessagingClient: RemoteMessagingProcessing {

    struct Constants {
        static let minimumConfigurationRefreshInterval: TimeInterval = 60 * 30
        static let endpoint: URL = {
#if DEBUG
            URL(string: "https://raw.githubusercontent.com/duckduckgo/remote-messaging-config/main/samples/ios/sample1.json")!
#else
            URL(string: "https://staticcdn.duckduckgo.com/remotemessaging/config/v1/macos-config.json")!
#endif
        }()
    }

    let remoteMessagingDatabase: CoreDataDatabase
    let endpoint: URL = Constants.endpoint
    let configFetcher: RemoteMessagingConfigFetching
    let configMatcherProvider: RemoteMessagingConfigMatcherProviding
    let remoteMessagingAvailabilityProvider: RemoteMessagingAvailabilityProviding
    let remoteMessagingSurfacesProvider: RemoteMessagingSurfacesProviding
    private(set) var store: RemoteMessagingStoring?

    convenience init(
        remoteMessagingDatabase: CoreDataDatabase,
        bookmarksDatabase: CoreDataDatabase,
        database: CoreDataDatabase,
        appearancePreferences: AppearancePreferences,
        startupPreferences: StartupPreferences,
        pinnedTabsManagerProvider: PinnedTabsManagerProviding,
        internalUserDecider: InternalUserDecider,
        configurationStore: ConfigurationStoring,
        remoteMessagingAvailabilityProvider: RemoteMessagingAvailabilityProviding,
        remoteMessagingSurfacesProvider: RemoteMessagingSurfacesProviding,
        remoteMessagingStoreProvider: RemoteMessagingStoreProviding = DefaultRemoteMessagingStoreProvider(),
        subscriptionManager: any SubscriptionStatusProviding & SubscriptionPurchasing,
        featureFlagger: FeatureFlagger,
        configurationURLProvider: ConfigurationURLProviding,
        themeManager: ThemeManaging,
        dbpDataManagerProvider: (() -> DataBrokerProtectionDataManaging?)? = nil,
        isReturningUser: @escaping () -> Bool?,
        aiChatBonusStateProvider: AIChatBonusStateProviding,
        isWebExtensionsInstalled: @escaping @MainActor () -> Bool = { false }
    ) {
        let provider = RemoteMessagingConfigMatcherProvider(
            database: database,
            bookmarksDatabase: bookmarksDatabase,
            appearancePreferences: appearancePreferences,
            startupPreferences: startupPreferences,
            pinnedTabsManagerProvider: pinnedTabsManagerProvider,
            internalUserDecider: internalUserDecider,
            subscriptionManager: subscriptionManager,
            featureFlagger: featureFlagger,
            themeManager: themeManager,
            dbpDataManagerProvider: dbpDataManagerProvider,
            isReturningUser: isReturningUser,
            aiChatBonusStateProvider: aiChatBonusStateProvider,
            isWebExtensionsInstalled: isWebExtensionsInstalled
        )
        self.init(
            remoteMessagingDatabase: remoteMessagingDatabase,
            configMatcherProvider: provider,
            configurationStore: configurationStore,
            configurationURLProvider: configurationURLProvider,
            remoteMessagingAvailabilityProvider: remoteMessagingAvailabilityProvider,
            remoteMessagingSurfacesProvider: remoteMessagingSurfacesProvider
        )
    }

    convenience init(
        remoteMessagingDatabase: CoreDataDatabase,
        configMatcherProvider: RemoteMessagingConfigMatcherProviding,
        configurationStore: ConfigurationStoring,
        configurationURLProvider: ConfigurationURLProviding,
        remoteMessagingAvailabilityProvider: RemoteMessagingAvailabilityProviding,
        remoteMessagingSurfacesProvider: RemoteMessagingSurfacesProviding,
        remoteMessagingStoreProvider: RemoteMessagingStoreProviding = DefaultRemoteMessagingStoreProvider()
    ) {
        let configFetcher = RemoteMessagingConfigFetcher(
            configurationFetcher: ConfigurationFetcher(
                store: configurationStore,
                urlSession: .session(),
                configurationURLProvider: configurationURLProvider,
                eventMapping: ConfigurationManager.configurationDebugEvents
            ),
            configurationStore: configurationStore
        )

        self.init(
            remoteMessagingDatabase: remoteMessagingDatabase,
            configFetcher: configFetcher,
            configMatcherProvider: configMatcherProvider,
            remoteMessagingAvailabilityProvider: remoteMessagingAvailabilityProvider,
            remoteMessagingSurfacesProvider: remoteMessagingSurfacesProvider,
            remoteMessagingStoreProvider: remoteMessagingStoreProvider
        )
    }

    /**
     * This designated initializer is used in unit tests where `configFetcher` needs mocking.
     */
    init(
        remoteMessagingDatabase: CoreDataDatabase,
        configFetcher: RemoteMessagingConfigFetching,
        configMatcherProvider: RemoteMessagingConfigMatcherProviding,
        remoteMessagingAvailabilityProvider: RemoteMessagingAvailabilityProviding,
        remoteMessagingSurfacesProvider: RemoteMessagingSurfacesProviding,
        remoteMessagingStoreProvider: RemoteMessagingStoreProviding = DefaultRemoteMessagingStoreProvider()
    ) {
        self.remoteMessagingDatabase = remoteMessagingDatabase
        self.configFetcher = configFetcher
        self.configMatcherProvider = configMatcherProvider
        self.remoteMessagingAvailabilityProvider = remoteMessagingAvailabilityProvider
        self.remoteMessagingSurfacesProvider = remoteMessagingSurfacesProvider
        self.remoteMessagingStoreProvider = remoteMessagingStoreProvider

        subscribeToFeatureFlagChanges()

        if remoteMessagingAvailabilityProvider.isRemoteMessagingAvailable {
            initializeDatabaseIfNeeded()
        }
    }

    /**
     * Starts a periodical remote messages refresh.
     *
     * It checks for the feature flag (via `remoteMessagingAvailabilityProvider`) before starting a timer
     * and if it finds the feature flag to be disabled, it actually ensures that timer is disabled and
     * returns early.
     *
     * Starting the refresh timer can be forced – used when called from `isRemoteMessagingAvailablePublisher`
     * event handler, where the new value (true) is emitted but it's not yet available from
     * `remoteMessagingAvailabilityProvider.isRemoteMessagingAvailable` property getter.
     */
    func startRefreshingRemoteMessages(force: Bool = false) {
        guard force || remoteMessagingAvailabilityProvider.isRemoteMessagingAvailable else {
            stopRefreshingRemoteMessages()
            return
        }

        scheduledRefreshCancellable = Timer.publish(every: Constants.minimumConfigurationRefreshInterval, on: .main, in: .default)
            .autoconnect()
            .prepend(Date())
            .asVoid()
            .sink { [weak self] in
                self?.refreshRemoteMessages()
            }
    }

    /// It's public in order to allow refreshing on demand via Debug menu. Otherwise it shouldn't be called from outside.
    func refreshRemoteMessages() {
        guard AppVersion.runType.requiresEnvironment else {
            return
        }
        Task {
            guard let store else {
                return
            }
            try? await fetchAndProcess(using: store)
        }
    }

    private func stopRefreshingRemoteMessages() {
        scheduledRefreshCancellable?.cancel()
    }

    private func subscribeToFeatureFlagChanges() {
        featureFlagCancellable = remoteMessagingAvailabilityProvider.isRemoteMessagingAvailablePublisher
            .sink { [weak self] isRemoteMessagingAvailable in
                if isRemoteMessagingAvailable {
                    self?.initializeDatabaseIfNeeded()
                    self?.startRefreshingRemoteMessages(force: true)
                } else {
                    self?.stopRefreshingRemoteMessages()
                }
            }
    }

    private func initializeDatabaseIfNeeded() {
        guard !isRemoteMessagingDatabaseLoaded else {
            return
        }

        if AppVersion.runType.requiresEnvironment {
            remoteMessagingDatabase.loadStore { context, error in
                guard context != nil else {
                    if let error = error {
                        PixelKit.fire(DebugEvent(GeneralPixel.remoteMessageDebugCouldNotLoadDatabase, error: error), frequency: .dailyAndStandard)
                    } else {
                        PixelKit.fire(DebugEvent(GeneralPixel.remoteMessageDebugCouldNotLoadDatabase), frequency: .dailyAndStandard)
                    }

                    Thread.sleep(forTimeInterval: 1)
                    fatalError("Could not create Remote Messaging database stack: \(error?.localizedDescription ?? "err")")
                }
            }
        }

        store = remoteMessagingStoreProvider.makeRemoteMessagingStore(
            database: remoteMessagingDatabase,
            availabilityProvider: remoteMessagingAvailabilityProvider
        )

        isRemoteMessagingDatabaseLoaded = true
    }

    // Publicly accessible for use in RemoteMessagingDebugMenu
    private(set) var isRemoteMessagingDatabaseLoaded = false
    private let remoteMessagingStoreProvider: RemoteMessagingStoreProviding
    private var scheduledRefreshCancellable: AnyCancellable?
    private var featureFlagCancellable: AnyCancellable?
}
