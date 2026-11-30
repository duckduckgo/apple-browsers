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

import BrowserServicesKit
import DataBrokerProtection_iOS
import DDGSync
import Foundation
import Persistence

protocol FeatureUsageProviding {
    var bookmarksCount: Int { get }
    var favoritesCount: Int { get }
    var isSyncEnabled: Bool { get }
    var isSubscriber: Bool { get }
    var isDuckPlayerOnboarded: Bool { get }
    var didActivateFreemiumPIR: Bool { get }
    var hasUsedDuckAI: Bool { get }
    var hasUsedPasswords: Bool? { get }
    var isEmailProtectionSignedIn: Bool { get }
    var hasTappedAddToDock: Bool { get }
}

final class FeatureUsageProvider: FeatureUsageProviding {

    private let bookmarksCounts: () -> (bookmarks: Int, favorites: Int)
    private let isSubscriberProvider: () -> Bool
    private let isAutofillFirstTimeUser: () -> Bool
    private let passwordsCount: () throws -> Int
    private let syncService: DDGSyncing
    private let duckPlayerStorage: DuckPlayerStorage
    private let freemiumDBPUserStateManager: FreemiumDBPUserStateManaging
    private let usageSegmentationStorage: UsageSegmentationStoring
    private let autofillUsageStore: AutofillUsageStore
    private let emailManager: EmailManager
    private let keyValueStore: ThrowingKeyValueStoring

    init(bookmarksCounts: @escaping () -> (bookmarks: Int, favorites: Int),
         isSubscriber: @escaping () -> Bool,
         isAutofillFirstTimeUser: @escaping () -> Bool,
         passwordsCount: @escaping () throws -> Int,
         syncService: DDGSyncing,
         duckPlayerStorage: DuckPlayerStorage,
         freemiumDBPUserStateManager: FreemiumDBPUserStateManaging,
         usageSegmentationStorage: UsageSegmentationStoring,
         autofillUsageStore: AutofillUsageStore,
         emailManager: EmailManager,
         keyValueStore: ThrowingKeyValueStoring) {
        self.bookmarksCounts = bookmarksCounts
        self.isSubscriberProvider = isSubscriber
        self.isAutofillFirstTimeUser = isAutofillFirstTimeUser
        self.passwordsCount = passwordsCount
        self.syncService = syncService
        self.duckPlayerStorage = duckPlayerStorage
        self.freemiumDBPUserStateManager = freemiumDBPUserStateManager
        self.usageSegmentationStorage = usageSegmentationStorage
        self.autofillUsageStore = autofillUsageStore
        self.emailManager = emailManager
        self.keyValueStore = keyValueStore
    }

    var bookmarksCount: Int {
        bookmarksCounts().bookmarks
    }

    var favoritesCount: Int {
        bookmarksCounts().favorites
    }

    var isSyncEnabled: Bool {
        syncService.authState != .inactive
    }

    var isSubscriber: Bool {
        isSubscriberProvider()
    }

    var isDuckPlayerOnboarded: Bool {
        duckPlayerStorage.userInteractedWithDuckPlayer
    }

    var didActivateFreemiumPIR: Bool {
        freemiumDBPUserStateManager.didActivate
    }

    var hasUsedDuckAI: Bool {
        !usageSegmentationStorage.duckAIAtbs.isEmpty
    }

    var hasUsedPasswords: Bool? {
        if !isAutofillFirstTimeUser() || autofillUsageStore.fillDate != .distantPast {
            return true
        }
        guard let count = try? passwordsCount() else { return nil }
        return count > 0
    }

    var isEmailProtectionSignedIn: Bool {
        emailManager.isSignedIn
    }

    var hasTappedAddToDock: Bool {
        (try? keyValueStore.object(forKey: SettingsViewModel.Constants.didTapAddToDockNextStepKey)) != nil
    }
}
