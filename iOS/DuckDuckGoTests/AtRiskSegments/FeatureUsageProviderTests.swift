//
//  FeatureUsageProviderTests.swift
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
import CoreData
import BrowserServicesKitTestsUtils
import AppEnvironment
import BrowserDataMigration
import DataBrokerProtection_iOS
import DDGSync
import Foundation
import Persistence
import Subscription
import Testing
@testable import DuckDuckGo

final class FeatureUsageProviderTests {

    private struct StubFreemiumUserStateManager: FreemiumDBPUserStateManaging {
        var didActivate = false
        var firstProfileSavedTimestamp: Date? { nil }
        var firstScanResult: FreemiumFirstScanResult? { nil }
        var upgradeToSubscriptionTimestamp: Date? { nil }
        func recordProfileSavedIfNeeded() async {}
        func recordFirstScanResultIfNeeded(hasMatches: Bool) async {}
        func recordSubscriptionUpgradeIfEligible() async {}
        func resetAllState() {}
    }

    private final class StubAuthenticationState: SubscriptionAuthenticationStateProvider {
        var isUserAuthenticated = false
    }

    private struct VaultError: Error {}

    private struct FailingKeyValueStore: ThrowingKeyValueStoring {
        struct ReadError: Error {}
        func object(forKey defaultName: String) throws -> Any? { throw ReadError() }
        func set(_ value: Any?, forKey defaultName: String) throws {}
        func removeObject(forKey defaultName: String) throws {}
    }

    private let suiteName = UUID().uuidString
    private let userDefaults: UserDefaults
    private let bookmarksDatabase = MockBookmarksDatabase.make()
    private let subscriptionAuthenticationState = StubAuthenticationState()
    private let syncService = MockDDGSyncing(authState: .inactive, isSyncInProgress: false)
    private let emailStorage = MockEmailManagerStorage()

    init() {
        userDefaults = UserDefaults(suiteName: suiteName)!
    }

    deinit {
        userDefaults.removePersistentDomain(forName: suiteName)
        try? bookmarksDatabase.tearDown(deleteStores: true)
    }

    private func addBookmarks(_ count: Int, favoritedIn displayMode: FavoritesDisplayMode? = nil) throws {
        let context = bookmarksDatabase.makeContext(concurrencyType: .privateQueueConcurrencyType)
        try context.performAndWait {
            let root = try #require(BookmarkUtils.fetchRootFolder(context))
            for index in 0..<count {
                let bookmark = BookmarkEntity.makeBookmark(title: "Bookmark \(index)", url: "https://example.com/\(index)",
                                                           parent: root, context: context)
                if let displayMode {
                    bookmark.addToFavorites(with: displayMode, in: context)
                }
            }
            try context.save()
        }
    }

    private func makeProvider(passwordsCount: @escaping () throws -> Int = { 0 },
                              didActivateFreemiumPIR: Bool = false,
                              keyValueStore: ThrowingKeyValueStoring? = nil) -> FeatureUsageProvider {
        FeatureUsageProvider(bookmarksDatabase: bookmarksDatabase,
                             subscriptionAuthenticationState: subscriptionAuthenticationState,
                             userDefaults: userDefaults,
                             passwordsCount: passwordsCount,
                             syncService: syncService,
                             featureDiscovery: DefaultFeatureDiscovery(wasUsedBeforeStorage: userDefaults),
                             freemiumDBPUserStateManager: StubFreemiumUserStateManager(didActivate: didActivateFreemiumPIR),
                             usageSegmentationStorage: UsageSegmentationStorage(keyValueStore: userDefaults),
                             autofillUsageStore: AutofillUsageStore(standardUserDefaults: userDefaults, appGroupUserDefaults: nil),
                             emailManager: EmailManager(storage: emailStorage),
                             keyValueStore: keyValueStore ?? userDefaults)
    }

    @available(iOS 16, macOS 13, *)
    @Test("A new user has no feature usage", .timeLimit(.minutes(1)))
    func newUserHasNoUsage() {
        let provider = makeProvider()

        #expect(provider.bookmarksCount == 0)
        #expect(provider.isSyncEnabled == false)
        #expect(provider.isSubscriber == false)
        #expect(provider.hasUsedDuckPlayer == false)
        #expect(provider.didActivateFreemiumPIR == false)
        #expect(provider.hasUsedDuckAI == false)
        #expect(provider.hasUsedPasswords == false)
        #expect(provider.isEmailProtectionSignedIn == false)
        #expect(provider.hasTappedAddToDock == false)
    }

    @available(iOS 16, macOS 13, *)
    @Test("Bookmarks, including favorites, are counted from the bookmarks database", .timeLimit(.minutes(1)))
    func bookmarkCounts() throws {
        try addBookmarks(3)
        try addBookmarks(2, favoritedIn: .displayNative(.mobile))

        #expect(makeProvider().bookmarksCount == 5)
    }

    @available(iOS 16, macOS 13, *)
    @Test("Sync counts as used unless it's inactive", .timeLimit(.minutes(1)),
          arguments: [SyncAuthState.initializing, .addingNewDevice, .active])
    func syncEnabled(authState: SyncAuthState) {
        syncService.authState = authState

        #expect(makeProvider().isSyncEnabled)
    }

    @available(iOS 16, macOS 13, *)
    @Test("A signed-in subscriber counts as a subscriber", .timeLimit(.minutes(1)))
    func subscriber() {
        subscriptionAuthenticationState.isUserAuthenticated = true

        #expect(makeProvider().isSubscriber)
    }

    @available(iOS 16, macOS 13, *)
    @Test("Watching a video in Duck Player counts as used", .timeLimit(.minutes(1)))
    func duckPlayerWatched() {
        DefaultFeatureDiscovery(wasUsedBeforeStorage: userDefaults).setWasUsedBefore(.duckPlayer)

        #expect(makeProvider().hasUsedDuckPlayer)
    }

    @available(iOS 16, macOS 13, *)
    @Test("Activating freemium PIR counts as used", .timeLimit(.minutes(1)))
    func freemiumActivated() {
        #expect(makeProvider(didActivateFreemiumPIR: true).didActivateFreemiumPIR)
    }

    @available(iOS 16, macOS 13, *)
    @Test("Any Duck.ai usage day counts as used", .timeLimit(.minutes(1)))
    func duckAIUsed() {
        let storage = UsageSegmentationStorage(keyValueStore: userDefaults)
        storage.duckAIAtbs = [Atb(version: "v500-1", updateVersion: nil)]

        #expect(makeProvider().hasUsedDuckAI)
    }

    @available(iOS 16, macOS 13, *)
    @Test("Saving a password counts as using passwords", .timeLimit(.minutes(1)))
    func passwordSaved() {
        userDefaults.set(false, forKey: UserDefaultsWrapper<Bool>.Key.autofillFirstTimeUser.rawValue)

        #expect(makeProvider().hasUsedPasswords == true)
    }

    @available(iOS 16, macOS 13, *)
    @Test("Filling a password counts as using passwords", .timeLimit(.minutes(1)))
    func passwordFilled() {
        userDefaults.set(Date(), forKey: AutofillUsageStore.Keys.autofillFillDateKey)

        #expect(makeProvider().hasUsedPasswords == true)
    }

    @available(iOS 16, macOS 13, *)
    @Test("Stored logins count as using passwords", .timeLimit(.minutes(1)))
    func passwordsStored() {
        #expect(makeProvider(passwordsCount: { 3 }).hasUsedPasswords == true)
    }

    @available(iOS 16, macOS 13, *)
    @Test("A vault error leaves password usage unknown", .timeLimit(.minutes(1)))
    func vaultErrorReturnsNilForPasswords() {
        #expect(makeProvider(passwordsCount: { throw VaultError() }).hasUsedPasswords == nil)
    }

    @available(iOS 16, macOS 13, *)
    @Test("Signing in to Email Protection counts as used", .timeLimit(.minutes(1)))
    func emailProtectionSignedIn() {
        emailStorage.mockUsername = "dax"
        emailStorage.mockToken = "token"

        #expect(makeProvider().isEmailProtectionSignedIn == true)
    }

    @available(iOS 16, macOS 13, *)
    @Test("A failed Email Protection read leaves Email Protection unknown", .timeLimit(.minutes(1)))
    func emailProtectionReadErrorIsUnknown() {
        emailStorage.mockUsername = "dax"
        emailStorage.mockToken = "token"
        emailStorage.mockError = .keychainLookupFailure(errSecInteractionNotAllowed)

        #expect(makeProvider().isEmailProtectionSignedIn == nil)
    }

    @available(iOS 16, macOS 13, *)
    @Test("Tapping the Add to Dock instructions counts as used", .timeLimit(.minutes(1)))
    func addToDockTapped() {
        userDefaults.set(Date().timeIntervalSinceReferenceDate, forKey: SettingsViewModel.Constants.didTapAddToDockNextStepKey)

        #expect(makeProvider().hasTappedAddToDock == true)
    }

    @available(iOS 16, macOS 13, *)
    @Test("A failed Add to Dock read leaves Dock usage unknown", .timeLimit(.minutes(1)))
    func addToDockReadErrorIsUnknown() {
        #expect(makeProvider(keyValueStore: FailingKeyValueStore()).hasTappedAddToDock == nil)
    }
}
