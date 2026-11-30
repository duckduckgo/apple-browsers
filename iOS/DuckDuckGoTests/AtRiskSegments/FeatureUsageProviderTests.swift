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

import BrowserServicesKit
import BrowserServicesKitTestsUtils
import DataBrokerProtection_iOS
import DDGSync
import Foundation
import Testing
@testable import DuckDuckGo

struct FeatureUsageProviderTests {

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

    private struct VaultError: Error {}

    private let userDefaults = UserDefaults(suiteName: UUID().uuidString)!
    private let syncService = MockDDGSyncing(authState: .inactive, isSyncInProgress: false)
    private let duckPlayerStorage = MockDuckPlayerStorage()
    private let emailStorage = MockEmailManagerStorage()

    private func makeProvider(bookmarks: Int = 0,
                              favorites: Int = 0,
                              isSubscriber: Bool = false,
                              isAutofillFirstTimeUser: Bool = true,
                              passwordsCount: @escaping () throws -> Int = { 0 },
                              didActivateFreemiumPIR: Bool = false) -> FeatureUsageProvider {
        FeatureUsageProvider(bookmarksCounts: { (bookmarks, favorites) },
                             isSubscriber: { isSubscriber },
                             isAutofillFirstTimeUser: { isAutofillFirstTimeUser },
                             passwordsCount: passwordsCount,
                             syncService: syncService,
                             duckPlayerStorage: duckPlayerStorage,
                             freemiumDBPUserStateManager: StubFreemiumUserStateManager(didActivate: didActivateFreemiumPIR),
                             usageSegmentationStorage: UsageSegmentationStorage(keyValueStore: userDefaults),
                             autofillUsageStore: AutofillUsageStore(standardUserDefaults: userDefaults, appGroupUserDefaults: nil),
                             emailManager: EmailManager(storage: emailStorage),
                             keyValueStore: userDefaults)
    }

    @available(iOS 16, macOS 13, *)
    @Test("A new user has no feature usage", .timeLimit(.minutes(1)))
    func newUserHasNoUsage() {
        let provider = makeProvider()

        #expect(provider.bookmarksCount == 0)
        #expect(provider.favoritesCount == 0)
        #expect(provider.isSyncEnabled == false)
        #expect(provider.isSubscriber == false)
        #expect(provider.isDuckPlayerOnboarded == false)
        #expect(provider.didActivateFreemiumPIR == false)
        #expect(provider.hasUsedDuckAI == false)
        #expect(provider.hasUsedPasswords == false)
        #expect(provider.isEmailProtectionSignedIn == false)
        #expect(provider.hasTappedAddToDock == false)
    }

    @available(iOS 16, macOS 13, *)
    @Test("Bookmark and favorite counts come from the bookmarks lookup", .timeLimit(.minutes(1)))
    func bookmarkCounts() {
        let provider = makeProvider(bookmarks: 5, favorites: 2)

        #expect(provider.bookmarksCount == 5)
        #expect(provider.favoritesCount == 2)
    }

    @available(iOS 16, macOS 13, *)
    @Test("Sync counts as used while it's set up", .timeLimit(.minutes(1)))
    func syncEnabled() {
        syncService.authState = .active

        #expect(makeProvider().isSyncEnabled)
    }

    @available(iOS 16, macOS 13, *)
    @Test("A signed-in subscriber counts as a subscriber", .timeLimit(.minutes(1)))
    func subscriber() {
        #expect(makeProvider(isSubscriber: true).isSubscriber)
    }

    @available(iOS 16, macOS 13, *)
    @Test("Interacting with Duck Player counts as onboarded", .timeLimit(.minutes(1)))
    func duckPlayerOnboarded() {
        duckPlayerStorage.userInteractedWithDuckPlayer = true

        #expect(makeProvider().isDuckPlayerOnboarded)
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
        #expect(makeProvider(isAutofillFirstTimeUser: false).hasUsedPasswords == true)
    }

    @available(iOS 16, macOS 13, *)
    @Test("Filling a password counts as using passwords", .timeLimit(.minutes(1)))
    func passwordFilled() {
        userDefaults.set(Date(), forKey: "com.duckduckgo.app.autofill.FillDate")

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

        #expect(makeProvider().isEmailProtectionSignedIn)
    }

    @available(iOS 16, macOS 13, *)
    @Test("Tapping the Add to Dock instructions counts as used", .timeLimit(.minutes(1)))
    func addToDockTapped() {
        userDefaults.set(Date().timeIntervalSinceReferenceDate, forKey: SettingsViewModel.Constants.didTapAddToDockNextStepKey)

        #expect(makeProvider().hasTappedAddToDock)
    }
}
