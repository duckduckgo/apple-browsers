//
//  FeatureUsageProvider.swift
//  DuckDuckGo
//
//  Copyright © 2026 DuckDuckGo. All rights reserved.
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

import Bookmarks
import BrowserServicesKit
import AppEnvironment
import CoreData
import DataBrokerProtection_iOS
import DDGSync
import Foundation
import Persistence
import Subscription

protocol FeatureUsageProviding {
    var bookmarksCount: Int { get }
    var isSyncEnabled: Bool { get }
    var isSubscriber: Bool { get }
    var hasUsedDuckPlayer: Bool { get }
    var didActivateFreemiumPIR: Bool { get }
    var hasUsedDuckAI: Bool { get }
    var hasUsedPasswords: Bool? { get }
    var isEmailProtectionSignedIn: Bool? { get }
    var hasTappedAddToDock: Bool? { get }
}

final class FeatureUsageProvider: FeatureUsageProviding {

    private let bookmarksDatabase: CoreDataStoring
    private let subscriptionAuthenticationState: SubscriptionAuthenticationStateProvider
    private let userDefaults: UserDefaults
    private let passwordsCount: () throws -> Int
    private let syncService: DDGSyncing
    private let featureDiscovery: FeatureDiscovery
    private let freemiumDBPUserStateManager: FreemiumDBPUserStateManaging
    private let usageSegmentationStorage: UsageSegmentationStoring
    private let autofillUsageStore: AutofillUsageStore
    private let emailManager: EmailManager
    private let keyValueStore: ThrowingKeyValueStoring

    init(bookmarksDatabase: CoreDataStoring,
         subscriptionAuthenticationState: SubscriptionAuthenticationStateProvider,
         userDefaults: UserDefaults,
         passwordsCount: @escaping () throws -> Int,
         syncService: DDGSyncing,
         featureDiscovery: FeatureDiscovery,
         freemiumDBPUserStateManager: FreemiumDBPUserStateManaging,
         usageSegmentationStorage: UsageSegmentationStoring,
         autofillUsageStore: AutofillUsageStore,
         emailManager: EmailManager,
         keyValueStore: ThrowingKeyValueStoring) {
        self.bookmarksDatabase = bookmarksDatabase
        self.subscriptionAuthenticationState = subscriptionAuthenticationState
        self.userDefaults = userDefaults
        self.passwordsCount = passwordsCount
        self.syncService = syncService
        self.featureDiscovery = featureDiscovery
        self.freemiumDBPUserStateManager = freemiumDBPUserStateManager
        self.usageSegmentationStorage = usageSegmentationStorage
        self.autofillUsageStore = autofillUsageStore
        self.emailManager = emailManager
        self.keyValueStore = keyValueStore
    }

    convenience init(bookmarksDatabase: CoreDataDatabase,
                     subscriptionAuthenticationState: SubscriptionAuthenticationStateProvider,
                     syncService: DDGSyncing,
                     freemiumDBPUserStateManager: FreemiumDBPUserStateManaging,
                     keyValueStore: ThrowingKeyValueStoring) {
        self.init(bookmarksDatabase: bookmarksDatabase,
                  subscriptionAuthenticationState: subscriptionAuthenticationState,
                  userDefaults: .app,
                  passwordsCount: { try AutofillSecureVaultFactory.makeVault(reporter: SecureVaultReporter()).accountsCount() },
                  syncService: syncService,
                  featureDiscovery: DefaultFeatureDiscovery(),
                  freemiumDBPUserStateManager: freemiumDBPUserStateManager,
                  usageSegmentationStorage: UsageSegmentationStorage(),
                  autofillUsageStore: AutofillUsageStore(),
                  emailManager: EmailManager(),
                  keyValueStore: keyValueStore)
    }

    var bookmarksCount: Int {
        let context = bookmarksDatabase.makeContext(concurrencyType: .privateQueueConcurrencyType)
        return context.performAndWait { BookmarkUtils.numberOfBookmarks(in: context) }
    }

    var isSyncEnabled: Bool {
        syncService.authState != .inactive
    }

    var isSubscriber: Bool {
        subscriptionAuthenticationState.isUserAuthenticated
    }

    var hasUsedDuckPlayer: Bool {
        featureDiscovery.wasUsedBefore(.duckPlayer)
    }

    var didActivateFreemiumPIR: Bool {
        freemiumDBPUserStateManager.didActivate
    }

    var hasUsedDuckAI: Bool {
        !usageSegmentationStorage.duckAIAtbs.isEmpty
    }

    private var isAutofillFirstTimeUser: Bool {
        UserDefaultsWrapper(key: .autofillFirstTimeUser, defaultValue: true, container: userDefaults).wrappedValue
    }

    var hasUsedPasswords: Bool? {
        if !isAutofillFirstTimeUser || autofillUsageStore.fillDate != .distantPast {
            return true
        }
        guard let count = try? passwordsCount() else { return nil }
        return count > 0
    }

    var isEmailProtectionSignedIn: Bool? {
        do {
            let token = try emailManager.getToken()
            let username = try emailManager.getUsername()
            return token != nil && username != nil
        } catch {
            return nil
        }
    }

    var hasTappedAddToDock: Bool? {
        do {
            return try keyValueStore.object(forKey: SettingsViewModel.Constants.didTapAddToDockNextStepKey) != nil
        } catch {
            return nil
        }
    }
}
