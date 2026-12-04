//
//  ProductionDependencies.swift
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

import Common
import FoundationExtensions
import Foundation
import Persistence
import PrivacyConfig

struct ProductionDependencies: SyncDependencies {

    let fileStorageUrl: URL
    let endpoints: Endpoints
    let account: AccountManaging
    let scopedAccess: ScopedAccessCredentialManaging
    let accountInfoKeys: AccountInfoKeyManaging
    let api: RemoteAPIRequestCreating
    let payloadCompressor: SyncPayloadCompressing
    var keyValueStore: ThrowingKeyValueStoring
    var legacyKeyValueStore: KeyValueStoring
    let secureStore: SecureStoring
    var crypter: CryptingInternal
    let scheduler: SchedulingInternal
    let privacyConfigurationManager: PrivacyConfigurationManaging
    let errorEvents: EventMapping<SyncError>
    let unifiedDeviceListEvents: EventMapping<UnifiedDeviceListEvent>
    let shouldPreserveAccountWhenSyncDisabled: () -> Bool
    let syncFeatureFlags: any SyncFeatureFlagProviding

    init(
        serverEnvironment: ServerEnvironment,
        privacyConfigurationManager: PrivacyConfigurationManaging,
        keyValueStore: ThrowingKeyValueStoring,
        errorEvents: EventMapping<SyncError>,
        unifiedDeviceListEvents: EventMapping<UnifiedDeviceListEvent>? = nil,
        auditLogEvents: EventMapping<SyncAuditLogReadEvent>? = nil,
        syncFeatureFlags: any SyncFeatureFlagProviding,
        shouldPreserveAccountWhenSyncDisabled: @escaping () -> Bool = { false }
    ) {
        self.init(fileStorageUrl: FileManager.default.applicationSupportDirectoryForComponent(named: "Sync"),
                  serverEnvironment: serverEnvironment,
                  keyValueStore: keyValueStore,
                  legacyKeyValueStore: UserDefaults(),
                  secureStore: SecureStorage(),
                  privacyConfigurationManager: privacyConfigurationManager,
                  errorEvents: errorEvents,
                  unifiedDeviceListEvents: unifiedDeviceListEvents,
                  auditLogEvents: auditLogEvents,
                  syncFeatureFlags: syncFeatureFlags,
                  shouldPreserveAccountWhenSyncDisabled: shouldPreserveAccountWhenSyncDisabled)
    }

    init(
        fileStorageUrl: URL,
        serverEnvironment: ServerEnvironment,
        keyValueStore: ThrowingKeyValueStoring,
        legacyKeyValueStore: KeyValueStoring,
        secureStore: SecureStoring,
        privacyConfigurationManager: PrivacyConfigurationManaging,
        errorEvents: EventMapping<SyncError>,
        unifiedDeviceListEvents: EventMapping<UnifiedDeviceListEvent>? = nil,
        auditLogEvents: EventMapping<SyncAuditLogReadEvent>? = nil,
        syncFeatureFlags: any SyncFeatureFlagProviding,
        shouldPreserveAccountWhenSyncDisabled: @escaping () -> Bool
    ) {
        self.fileStorageUrl = fileStorageUrl
        self.endpoints = Endpoints(serverEnvironment: serverEnvironment)
        self.keyValueStore = keyValueStore
        self.legacyKeyValueStore = legacyKeyValueStore
        self.secureStore = secureStore
        self.privacyConfigurationManager = privacyConfigurationManager
        self.errorEvents = errorEvents
        self.unifiedDeviceListEvents = unifiedDeviceListEvents ?? .noOp
        self.shouldPreserveAccountWhenSyncDisabled = shouldPreserveAccountWhenSyncDisabled
        self.syncFeatureFlags = syncFeatureFlags

        api = RemoteAPIRequestCreator()
        payloadCompressor = SyncGzipPayloadCompressor()

        crypter = Crypter(secureStore: secureStore)
        let accountInfoKeyFactory = DefaultAccountInfoKeyFactory(crypter: crypter)
        let scopedAccess = ScopedAccessCredentialManager(endpoints: endpoints,
                                                         api: api,
                                                         crypter: crypter,
                                                         accountInfoKeyFactory: accountInfoKeyFactory,
                                                         unifiedDeviceListEvents: self.unifiedDeviceListEvents,
                                                         canWriteUnifiedDeviceList: { syncFeatureFlags.canWriteUnifiedDeviceList() })
        let accountInfoKeyManager = AccountInfoKeyManager(secureStore: secureStore,
                                                          scopedAccess: scopedAccess,
                                                          crypter: crypter)
        accountInfoKeys = accountInfoKeyManager
        let deviceInfoCodec = DeviceInfoCodec()
        let registeredDeviceMapper = RegisteredDeviceMapper(crypter: crypter,
                                                            scopedAccess: scopedAccess,
                                                            accountInfoKeys: accountInfoKeyManager,
                                                            deviceInfoCodec: deviceInfoCodec,
                                                            cachedScopedPassword: secureStore.scopedPassword,
                                                            isScopedAccessCredentialsEnabled: { syncFeatureFlags.isScopedAccessCredentialsEnabled() },
                                                            canReadUnifiedDeviceList: { syncFeatureFlags.canReadUnifiedDeviceList() })
        account = AccountManager(endpoints: endpoints,
                                 api: api,
                                 crypter: crypter,
                                 registeredDeviceMapper: registeredDeviceMapper,
                                 accountInfoKeys: accountInfoKeyManager,
                                 accountInfoKeyFactory: accountInfoKeyFactory,
                                 deviceInfoCodec: deviceInfoCodec,
                                 unifiedDeviceListEvents: self.unifiedDeviceListEvents,
                                 auditLogEvents: auditLogEvents,
                                 isScopedAccessCredentialsEnabled: { syncFeatureFlags.isScopedAccessCredentialsEnabled() },
                                 canWriteUnifiedDeviceList: { syncFeatureFlags.canWriteUnifiedDeviceList() },
                                 canReadUnifiedDeviceList: { syncFeatureFlags.canReadUnifiedDeviceList() })
        self.scopedAccess = scopedAccess
        scheduler = SyncScheduler()
    }

    func createRemoteConnector() throws -> RemoteConnecting {
        return try RemoteConnector(crypter: crypter, api: api, endpoints: endpoints)
    }

    func createRemoteKeyExchanger() throws -> any RemoteKeyExchanging {
        return try RemoteKeyExchanger(
            crypter: crypter,
            api: api,
            endpoints: endpoints
        )
    }

    func createRemoteExchangeRecoverer(_ exchangeInfo: ExchangeInfo) throws -> any RemoteExchangeRecovering {
        return try RemoteExchangeRecoverer(
            crypter: crypter,
            api: api,
            endpoints: endpoints,
            exchangeInfo: exchangeInfo
        )
    }

    func createRecoveryKeyTransmitter() throws -> RecoveryKeyTransmitting {
        return RecoveryKeyTransmitter(endpoints: endpoints, api: api, storage: secureStore, crypter: crypter)
    }

    func createExchangePublicKeyTransmitter() throws -> any ExchangePublicKeyTransmitting {
        return ExchangePublicKeyTransmitter(endpoints: endpoints, api: api, crypter: crypter)
    }

    func createExchangeRecoveryKeyTransmitter(exchangeMessage: ExchangeMessage) throws -> any ExchangeRecoveryKeyTransmitting {
        return ExchangeRecoveryKeyTransmitter(endpoints: endpoints, api: api, crypter: crypter, storage: secureStore, exchangeMessage: exchangeMessage)
    }

    func createPairingV2MessageExchanger() -> PairingV2MessageExchanging {
        PairingV2MessageExchanger(endpoints: endpoints, api: api)
    }

    func createThirdPartyAccountUpgradeCoordinator() -> ThirdPartyAccountUpgradeCoordinating {
        ThirdPartyAccountUpgradeCoordinator(endpoints: endpoints,
                                            api: api,
                                            crypter: crypter,
                                            scopedAccess: scopedAccess,
                                            account: account,
                                            unifiedDeviceListEvents: unifiedDeviceListEvents)
    }

    func createDeviceInfoMigrationCoordinator() -> DeviceInfoMigrationCoordinating {
        DeviceInfoMigrationCoordinator(accountManager: account,
                                       scopedAccess: scopedAccess,
                                       crypter: crypter,
                                       secureStore: secureStore,
                                       keyValueStore: keyValueStore,
                                       unifiedDeviceListEvents: unifiedDeviceListEvents,
                                       canWriteUnifiedDeviceList: { syncFeatureFlags.canWriteUnifiedDeviceList() })
    }

    func createTokenRescope() -> TokenRescoping {
        return TokenRescope(api: api, endpoints: endpoints)
    }

    func createAIChats() -> AIChatsHandling {
        AIChats(api: api, endpoints: endpoints)
    }

    func updateServerEnvironment(_ serverEnvironment: ServerEnvironment) {
        endpoints.updateBaseURL(for: serverEnvironment)
    }
}
