//
//  AutofillService.swift
//  DuckDuckGo
//
//  Copyright © 2025 DuckDuckGo. All rights reserved.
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
import BrowserServicesKit
import AppTelemetry
import InstallStatistics
import Common
import FoundationExtensions
import Persistence
import PrivacyConfig
import FeatureFlags_iOS
import PixelKit

final class AutofillService {

    private struct Keys {
        static let vaultAccessibilityMigration = "com.duckduckgo.autofill.keystore.accessibility.migrated.v4"
    }

    private let autofillLoginSession = AppDependencyProvider.shared.autofillLoginSession
    private let autofillUsageMonitor = AutofillUsageMonitor()
    private var autofillPixelReporter: AutofillPixelReporter?
    private let keyValueStore: ThrowingKeyValueStoring
    private let featureFlagger: FeatureFlagger
    private let migrationQueue: DispatchQueue
    private let migrateKeychainAccessibility: () -> Bool

    var syncService: SyncService?

    init(keyValueStore: ThrowingKeyValueStoring,
         featureFlagger: FeatureFlagger = AppDependencyProvider.shared.featureFlagger,
         migrationQueue: DispatchQueue = .global(qos: .utility),
         migrateKeychainAccessibility: @escaping () -> Bool = { AutofillKeyStoreProvider().migrateKeychainAccessibility() }) {
        self.keyValueStore = keyValueStore
        self.featureFlagger = featureFlagger
        self.migrationQueue = migrationQueue
        self.migrateKeychainAccessibility = migrateKeychainAccessibility

        if AppDependencyProvider.shared.appSettings.autofillIsNewInstallForOnByDefault == nil {
            AppDependencyProvider.shared.appSettings.setAutofillIsNewInstallForOnByDefault()
        }
        autofillPixelReporter = makeAutofillPixelReporter()
        registerForAutofillEnabledChanges()

        migrateVaultAccessibilityIfNeeded()
    }

    private func makeAutofillPixelReporter() -> AutofillPixelReporter {
        return AutofillPixelReporter(
            usageStore: AutofillUsageStore(),
            autofillEnabled: AppDependencyProvider.shared.appSettings.autofillCredentialsEnabled,
            eventMapping: EventMapping<AutofillPixelEvent> { [weak self] event, _, params, _ in
                switch event {
                case .autofillActiveUser:
                    PixelKit.fire(Pixel.Event.autofillActiveUser, options: .parameters(params ?? [:]))
                case .autofillEnabledUser:
                    PixelKit.fire(Pixel.Event.autofillEnabledUser)
                case .autofillOnboardedUser:
                    PixelKit.fire(Pixel.Event.autofillOnboardedUser)
                case .autofillToggledOn:
                    guard AutofillSettingStatus.isDeviceAuthenticationEnabled else {
                        return
                    }
                    PixelKit.fire(Pixel.Event.autofillToggledOn, options: .parameters(params ?? [:]))
                    if let autofillExtensionToggled = self?.autofillUsageMonitor.autofillExtensionEnabled {
                        PixelKit.fire(autofillExtensionToggled ? Pixel.Event.autofillExtensionToggledOn : .autofillExtensionToggledOff,
                                      options: .parameters(params ?? [:]))
                    }
                case .autofillToggledOff:
                    guard AutofillSettingStatus.isDeviceAuthenticationEnabled else {
                        return
                    }
                    PixelKit.fire(Pixel.Event.autofillToggledOff, options: .parameters(params ?? [:]))
                    if let autofillExtensionToggled = self?.autofillUsageMonitor.autofillExtensionEnabled {
                        PixelKit.fire(autofillExtensionToggled ? Pixel.Event.autofillExtensionToggledOn : .autofillExtensionToggledOff,
                                      options: .parameters(params ?? [:]))
                    }
                case .autofillLoginsStacked:
                    PixelKit.fire(Pixel.Event.autofillLoginsStacked, options: .parameters(params ?? [:]))
                case .autofillCreditCardsStacked:
                    PixelKit.fire(Pixel.Event.autofillCreditCardsStacked, options: .parameters(params ?? [:]))
                default:
                    break
                }
            },
            installDate: StatisticsUserDefaults().installDate ?? Date()
        )
    }

    private func registerForAutofillEnabledChanges() {
        NotificationCenter.default.addObserver(forName: AppUserDefaults.Notifications.autofillEnabledChange,
                                               object: nil,
                                               queue: nil) { _ in
            self.autofillPixelReporter?.updateAutofillEnabledStatus(AppDependencyProvider.shared.appSettings.autofillCredentialsEnabled)
        }
    }

    // MARK: - Resume

    func resume() {
        DataImportHubSimulatedCompletionPersistor(keyValueStore: keyValueStore).fireExpiredFailurePixelsIfNeeded()

        guard let syncService else {
            assertionFailure("SyncService must be injected before calling onForeground.")
            return
        }
        let importPasswordsStatusHandler = ImportPasswordsViaSyncStatusHandler(syncService: syncService.sync)
        Task {
            await importPasswordsStatusHandler.checkSyncSuccessStatus()
        }
    }

    // MARK: - Suspend

    func suspend() {
        autofillLoginSession.endSession()
    }

    // MARK: - Vault Accessibility Migration

    private func migrateVaultAccessibilityIfNeeded() {
        guard featureFlagger.isFeatureOn(.migrateKeychainAccessibility),
              (try? keyValueStore.object(forKey: Keys.vaultAccessibilityMigration) as? Bool) != true else {
            return
        }

        // Keychain calls wait on securityd with no time limit, so keep them off the launch path.
        let keyValueStore = keyValueStore
        let migrateKeychainAccessibility = migrateKeychainAccessibility
        migrationQueue.async {
            if migrateKeychainAccessibility() {
                try? keyValueStore.set(true, forKey: Keys.vaultAccessibilityMigration)
            }
        }
    }
}
