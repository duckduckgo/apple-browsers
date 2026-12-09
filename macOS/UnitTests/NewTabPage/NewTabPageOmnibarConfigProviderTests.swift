//
//  NewTabPageOmnibarConfigProviderTests.swift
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

import AIChat
import Combine
import DuckAiDataStore
import FeatureFlags_macOS
import XCTest
@_spi(Testing) import Persistence
import PixelKit
import PrivacyConfig
import PrivacyConfigTestsUtils
@_spi(Testing) import Subscription
import NewTabPage
@testable import DuckDuckGo_Privacy_Browser

final class MockNewTabPageAIChatShortcutSettingProvider: NewTabPageAIChatShortcutSettingProviding {
    @Published var isAIChatShortcutEnabled: Bool = true

    var isAIChatShortcutEnabledPublisher: AnyPublisher<Bool, Never> {
        $isAIChatShortcutEnabled.dropFirst().eraseToAnyPublisher()
    }

    @Published var isAIChatSettingVisible: Bool = true

    var isAIChatSettingVisiblePublisher: AnyPublisher<Bool, Never> {
        $isAIChatSettingVisible.dropFirst().eraseToAnyPublisher()
    }
}

@MainActor
final class NewTabPageOmnibarConfigProviderTests: XCTestCase {

    // Key used for persistence in the provider
    private let storageKey = "newTabPageOmnibarMode"

    /// `DuckAiUsageLimitsStore` builds its dismissal stores over `UserDefaults.standard`, so the
    /// usage-limits tests would otherwise carry state into each other and into the rest of the suite.
    private static let usageWarningDefaultsKeys = [
        "aichat.usage-warning.dismissal.daily",
        "aichat.usage-warning.dismissal.weekly",
        "aichat.usage-warning.acted-snapshot",
        "aichat.high-usage-notice.dismissed-models"
    ]

    override func setUp() {
        super.setUp()
        Self.usageWarningDefaultsKeys.forEach(UserDefaults.standard.removeObject(forKey:))
    }

    override func tearDown() {
        Self.usageWarningDefaultsKeys.forEach(UserDefaults.standard.removeObject(forKey:))
        super.tearDown()
    }

    // Helper to create a mock key-value store
    private func makeStore(
        underlying: [String: Any] = [:],
        throwOnRead: Error? = nil,
        throwOnSet: Error? = nil
    ) throws -> MockKeyValueFileStore {
        let store = try MockKeyValueFileStore(underlyingDict: underlying)
        store.throwOnRead = throwOnRead
        store.throwOnSet = throwOnSet
        return store
    }

    @MainActor
    private func makeSearchPreferences(showAutocompleteSuggestions: Bool = true) -> SearchPreferences {
        let persistor = MockSearchPreferencesPersistor()
        persistor.showAutocompleteSuggestions = showAutocompleteSuggestions
        return SearchPreferences(persistor: persistor, windowControllersManager: WindowControllersManagerMock())
    }

    @MainActor
    func testDefaultModeWhenNoValueInStore() throws {
        let store = try makeStore()
        let provider = NewTabPageOmnibarConfigProvider(keyValueStore: store, aiChatShortcutSettingProvider: MockNewTabPageAIChatShortcutSettingProvider(), featureFlagger: MockFeatureFlagger(), searchPreferences: makeSearchPreferences())
        XCTAssertEqual(provider.mode, .search)
    }

    @MainActor
    func testModeReadsStoredValidValue() throws {
        let store = try makeStore(underlying: [storageKey: "ai"])
        let provider = NewTabPageOmnibarConfigProvider(keyValueStore: store, aiChatShortcutSettingProvider: MockNewTabPageAIChatShortcutSettingProvider(), featureFlagger: MockFeatureFlagger(), searchPreferences: makeSearchPreferences())
        XCTAssertEqual(provider.mode, .ai)
    }

    @MainActor
    func testModeFallBackToSearchWhenAIFeaturesAreDisabled() throws {
        let store = try makeStore(underlying: [storageKey: "ai"])
        let settingProvider = MockNewTabPageAIChatShortcutSettingProvider()
        let provider = NewTabPageOmnibarConfigProvider(keyValueStore: store, aiChatShortcutSettingProvider: settingProvider, featureFlagger: MockFeatureFlagger(), searchPreferences: makeSearchPreferences())
        settingProvider.isAIChatSettingVisible = false
        XCTAssertEqual(provider.mode, .search)
    }

    @MainActor
    func testModeFallBackToSearchWhenAIChatShortcutIsHidden() throws {
        let store = try makeStore(underlying: [storageKey: "ai"])
        let settingProvider = MockNewTabPageAIChatShortcutSettingProvider()
        let provider = NewTabPageOmnibarConfigProvider(keyValueStore: store, aiChatShortcutSettingProvider: settingProvider, featureFlagger: MockFeatureFlagger(), searchPreferences: makeSearchPreferences())
        settingProvider.isAIChatShortcutEnabled = false
        XCTAssertEqual(provider.mode, .search)
    }

    @MainActor
    func testModeDefaultsToSearchOnInvalidRawValue() throws {
        let store = try makeStore(underlying: [storageKey: "invalid"])
        let provider = NewTabPageOmnibarConfigProvider(keyValueStore: store, aiChatShortcutSettingProvider: MockNewTabPageAIChatShortcutSettingProvider(), featureFlagger: MockFeatureFlagger(), searchPreferences: makeSearchPreferences())
        XCTAssertEqual(provider.mode, .search)
    }

    @MainActor
    func testModeDefaultsToSearchOnReadError() throws {
        let readError = NSError(domain: "test", code: 1)
        let store = try makeStore(throwOnRead: readError)
        let provider = NewTabPageOmnibarConfigProvider(keyValueStore: store, aiChatShortcutSettingProvider: MockNewTabPageAIChatShortcutSettingProvider(), featureFlagger: MockFeatureFlagger(), searchPreferences: makeSearchPreferences())
        XCTAssertEqual(provider.mode, .search)
    }

    @MainActor
    func testSettingModeWritesValue() throws {
        let store = try makeStore()
        let provider = NewTabPageOmnibarConfigProvider(keyValueStore: store, aiChatShortcutSettingProvider: MockNewTabPageAIChatShortcutSettingProvider(), featureFlagger: MockFeatureFlagger(), searchPreferences: makeSearchPreferences())
        provider.mode = .ai
        // Underlying dict should contain the rawValue
        XCTAssertEqual(store.underlyingDict[storageKey] as? String, "ai")
        // Reading back returns the same
        XCTAssertEqual(provider.mode, .ai)
    }

    @MainActor
    func testSettingModeHandlesWriteErrorGracefully() throws {
        let writeError = NSError(domain: "test", code: 2)
        let store = try makeStore(throwOnSet: writeError)
        let provider = NewTabPageOmnibarConfigProvider(keyValueStore: store, aiChatShortcutSettingProvider: MockNewTabPageAIChatShortcutSettingProvider(), featureFlagger: MockFeatureFlagger(), searchPreferences: makeSearchPreferences())
        // Should not throw on write error
        provider.mode = .ai
        // Underlying dict remains unchanged
        XCTAssertNil(store.underlyingDict[storageKey])
    }

    // MARK: - isAIChatShortcutEnabled

    func testThatAIChatShortcutEnabledFlagIsPassedToSettingProvider() throws {
        let store = try makeStore()
        let settingProvider = MockNewTabPageAIChatShortcutSettingProvider()
        let provider = NewTabPageOmnibarConfigProvider(keyValueStore: store, aiChatShortcutSettingProvider: settingProvider, featureFlagger: MockFeatureFlagger(), searchPreferences: makeSearchPreferences())

        provider.isAIChatShortcutEnabled = true
        XCTAssertEqual(settingProvider.isAIChatShortcutEnabled, true)

        provider.isAIChatShortcutEnabled = false
        XCTAssertEqual(settingProvider.isAIChatShortcutEnabled, false)
    }

    func testThatAIChatShortcutEnabledFlagPublisherIsConnectedToSettingProvider() throws {
        let store = try makeStore()
        let settingProvider = MockNewTabPageAIChatShortcutSettingProvider()
        let provider = NewTabPageOmnibarConfigProvider(keyValueStore: store, aiChatShortcutSettingProvider: settingProvider, featureFlagger: MockFeatureFlagger(), searchPreferences: makeSearchPreferences())

        var events: [Bool] = []

        let cancellable = provider.isAIChatShortcutEnabledPublisher
            .sink { value in
                events.append(value)
            }

        settingProvider.isAIChatShortcutEnabled = true
        settingProvider.isAIChatShortcutEnabled = false
        settingProvider.isAIChatShortcutEnabled = true

        cancellable.cancel()

        XCTAssertEqual(events, [true, false, true])
    }

    // MARK: - isAIChatSettingVisible

    func testThatAIChatSettingsVisibleFlagIsPassedToFromSettingProvider() throws {
        let store = try makeStore()
        let settingProvider = MockNewTabPageAIChatShortcutSettingProvider()
        let provider = NewTabPageOmnibarConfigProvider(keyValueStore: store, aiChatShortcutSettingProvider: settingProvider, featureFlagger: MockFeatureFlagger(), searchPreferences: makeSearchPreferences())

        settingProvider.isAIChatSettingVisible = true
        XCTAssertEqual(provider.isAIChatSettingVisible, true)

        settingProvider.isAIChatSettingVisible = false
        XCTAssertEqual(provider.isAIChatSettingVisible, false)
    }

    func testThatAIChatSettingVisibleFlagPublisherIsConnectedToSettingProvider() throws {
        let store = try makeStore()
        let settingProvider = MockNewTabPageAIChatShortcutSettingProvider()
        let provider = NewTabPageOmnibarConfigProvider(keyValueStore: store, aiChatShortcutSettingProvider: settingProvider, featureFlagger: MockFeatureFlagger(), searchPreferences: makeSearchPreferences())

        var events: [Bool] = []

        let cancellable = provider.isAIChatSettingVisiblePublisher
            .sink { value in
                events.append(value)
            }

        settingProvider.isAIChatSettingVisible = true
        settingProvider.isAIChatSettingVisible = false
        settingProvider.isAIChatSettingVisible = true

        cancellable.cancel()

        XCTAssertEqual(events, [true, false, true])
    }

    // MARK: - showViewAllAiChats

    @MainActor
    func testShowViewAllAiChats_whenRecentChatsFlagOff_returnsFalse() throws {
        let store = try makeStore()
        let featureFlagger = MockFeatureFlagger()
        featureFlagger.featuresStub = ["aiChatNtpRecentChats": false, "aiChatNtpViewAllChats": true]
        let provider = NewTabPageOmnibarConfigProvider(keyValueStore: store, aiChatShortcutSettingProvider: MockNewTabPageAIChatShortcutSettingProvider(), featureFlagger: featureFlagger, searchPreferences: makeSearchPreferences())
        let excessProvider = MockAIChatExcessProvider()

        provider.configure(aiChatsProvider: excessProvider)
        excessProvider.publishExcess(true)

        XCTAssertFalse(provider.showViewAllAiChats)
    }

    @MainActor
    func testShowViewAllAiChats_whenViewAllChatsFlagOff_returnsFalse() throws {
        let store = try makeStore()
        let featureFlagger = MockFeatureFlagger()
        featureFlagger.featuresStub = ["aiChatNtpRecentChats": true, "aiChatNtpViewAllChats": false]
        let provider = NewTabPageOmnibarConfigProvider(keyValueStore: store, aiChatShortcutSettingProvider: MockNewTabPageAIChatShortcutSettingProvider(), featureFlagger: featureFlagger, searchPreferences: makeSearchPreferences())
        let excessProvider = MockAIChatExcessProvider()

        provider.configure(aiChatsProvider: excessProvider)
        excessProvider.publishExcess(true)

        XCTAssertFalse(provider.showViewAllAiChats)
    }

    @MainActor
    func testShowViewAllAiChats_whenBothFlagsOn_andNoExcess_returnsFalse() throws {
        let store = try makeStore()
        let featureFlagger = MockFeatureFlagger()
        featureFlagger.featuresStub = ["aiChatNtpRecentChats": true, "aiChatNtpViewAllChats": true]
        let provider = NewTabPageOmnibarConfigProvider(keyValueStore: store, aiChatShortcutSettingProvider: MockNewTabPageAIChatShortcutSettingProvider(), featureFlagger: featureFlagger, searchPreferences: makeSearchPreferences())
        let excessProvider = MockAIChatExcessProvider()

        provider.configure(aiChatsProvider: excessProvider)
        excessProvider.publishExcess(false)

        XCTAssertFalse(provider.showViewAllAiChats)
    }

    @MainActor
    func testShowViewAllAiChats_whenBothFlagsOn_andHasExcess_returnsTrue() throws {
        let store = try makeStore()
        let featureFlagger = MockFeatureFlagger()
        featureFlagger.featuresStub = ["aiChatNtpRecentChats": true, "aiChatNtpViewAllChats": true]
        let provider = NewTabPageOmnibarConfigProvider(keyValueStore: store, aiChatShortcutSettingProvider: MockNewTabPageAIChatShortcutSettingProvider(), featureFlagger: featureFlagger, searchPreferences: makeSearchPreferences())
        let excessProvider = MockAIChatExcessProvider()

        provider.configure(aiChatsProvider: excessProvider)
        excessProvider.publishExcess(true)

        XCTAssertTrue(provider.showViewAllAiChats)
    }

    // MARK: - selectedModelId (shared with native omnibar)

    private let legacyModelIdKey = "newTabPageSelectedModelId"

    // MARK: - usage limits

    @MainActor
    func testUsageLimits_approachingSeedMapsToTheRingDrawer() throws {
        let sut = try makeUsageLimitsProvider(seed: .approachingDaily75)

        let drawer = sut.provider.usageLimits()

        XCTAssertEqual(drawer?.message, UserText.aiChatUsageWarningsDailyUsage(percent: 75))
        XCTAssertEqual(drawer?.secondaryText, " \u{00B7} " + UserText.aiChatUsageWarningsResetsIn("5h"))
        XCTAssertEqual(drawer?.icon, .ring)
        XCTAssertEqual(drawer?.percent, 75)
        XCTAssertEqual(drawer?.severity, .warning)
        XCTAssertEqual(drawer?.dismissible, true)
        XCTAssertEqual(drawer?.blocksPrompt, false)
        XCTAssertEqual(drawer?.cta?.label, UserText.aiChatUsageWarningsSwitchToModel("Haiku 4.5"))
        XCTAssertEqual(drawer?.cta?.leadingIcon, .convert)
        XCTAssertEqual(drawer?.cta?.primaryModelId, "claude-haiku-4-5")
    }

    /// The picker's models, not the step-down ones web named.
    @MainActor
    func testUsageLimits_switchCtaCarriesTheModelPickerAsAlternatives() throws {
        let sut = try makeUsageLimitsProvider(seed: .approachingDaily75)

        let cta = sut.provider.usageLimits()?.cta

        XCTAssertEqual(cta?.showMenu, true)
        XCTAssertEqual(cta?.alternatives, [
            .init(id: "gpt-5.6-luna", name: "5.6 Luna"),
            .init(id: "claude-haiku-4-5", name: "Haiku 4.5"),
            .init(id: "gpt-5.4-mini", name: "5.4 mini")
        ])
    }

    @MainActor
    func testUsageLimits_switchToFreeCtaListsOnlyFreeAccessibleModels() throws {
        let sut = try makeUsageLimitsProvider(seed: .weeklyReachedDegraded)

        XCTAssertEqual(sut.provider.usageLimits()?.cta?.alternatives, [
            .init(id: "claude-haiku-4-5", name: "Haiku 4.5"),
            .init(id: "gpt-5.4-mini", name: "5.4 mini")
        ])
    }

    @MainActor
    func testUsageLimits_nonSwitchCtaHasNoMenu() throws {
        let sut = try makeUsageLimitsProvider(seed: .freeDailyReached)

        XCTAssertEqual(sut.provider.usageLimits()?.cta?.showMenu, false)
        XCTAssertEqual(sut.provider.usageLimits()?.cta?.alternatives, [])
    }

    @MainActor
    func testUsageLimits_reachedSeedBlocksThePromptAndDropsTheRing() throws {
        let sut = try makeUsageLimitsProvider(seed: .weeklyReached)

        let drawer = sut.provider.usageLimits()

        XCTAssertEqual(drawer?.message, UserText.aiChatUsageWarningsWeeklyLimitReached)
        XCTAssertEqual(drawer?.icon, .alert)
        XCTAssertNil(drawer?.percent)
        XCTAssertNil(drawer?.severity)
        XCTAssertEqual(drawer?.blocksPrompt, true)
        XCTAssertEqual(drawer?.dismissible, false)
        XCTAssertNil(drawer?.cta)
    }

    @MainActor
    func testUsageLimits_subscribeCtaOffersNoModelAndNoMenu() throws {
        let sut = try makeUsageLimitsProvider(seed: .freeDailyReached)

        let cta = sut.provider.usageLimits()?.cta

        XCTAssertEqual(cta?.label, UserText.aiChatUsageWarningsSubscribe)
        XCTAssertEqual(cta?.leadingIcon, .textOnly)
        XCTAssertNil(cta?.primaryModelId)
        XCTAssertEqual(cta?.showMenu, false)
    }

    @MainActor
    func testSelectUsageLimitsCta_withoutAModelAsksForTheSubscriptionUpsell() throws {
        let sut = try makeUsageLimitsProvider(seed: .freeDailyReached)

        XCTAssertEqual(sut.provider.selectUsageLimitsCta(modelId: nil), .requiresSubscriptionUpsell)
    }

    @MainActor
    func testSelectUsageLimitsCta_withThePrimaryModelPersistsItAndStandsTheMessageDown() throws {
        let sut = try makeUsageLimitsProvider(seed: .approachingDaily75)

        XCTAssertEqual(sut.provider.selectUsageLimitsCta(modelId: "claude-haiku-4-5"), .handled)

        XCTAssertEqual(sut.persistor.selectedModelId, "claude-haiku-4-5")
        XCTAssertEqual(sut.persistor.selectedModelShortName, "Haiku 4.5")
        XCTAssertNil(sut.provider.usageLimits())
    }

    /// Settles the message even for a model web never named as a step down.
    @MainActor
    func testSelectUsageLimitsCta_withAMenuAlternativePersistsItAndStandsTheMessageDown() throws {
        let sut = try makeUsageLimitsProvider(seed: .approachingDaily75)

        XCTAssertEqual(sut.provider.selectUsageLimitsCta(modelId: "gpt-5.6-luna"), .handled)

        XCTAssertEqual(sut.persistor.selectedModelId, "gpt-5.6-luna")
        XCTAssertEqual(sut.persistor.selectedModelShortName, "5.6 Luna")
        XCTAssertNil(sut.provider.usageLimits())
    }

    @MainActor
    func testSelectUsageLimitsCta_ignoresAModelThatIsNotSelectable() throws {
        let sut = try makeUsageLimitsProvider(seed: .approachingDaily75)

        XCTAssertEqual(sut.provider.selectUsageLimitsCta(modelId: "gated-model"), .handled)

        XCTAssertEqual(sut.persistor.selectedModelId, "claude-opus-4-8")
        XCTAssertNotNil(sut.provider.usageLimits())
    }

    @MainActor
    func testSelectUsageLimitsCta_clearsAReasoningEffortTheNewModelDoesNotSupport() throws {
        let sut = try makeUsageLimitsProvider(seed: .approachingDaily75)
        sut.persistor.selectedReasoningEffort = AIChatReasoningEffort.medium.rawValue

        _ = sut.provider.selectUsageLimitsCta(modelId: "claude-haiku-4-5")

        XCTAssertNil(sut.persistor.selectedReasoningEffort)
    }

    /// On a model with no high-usage notice behind it, so a dismissed warning leaves nothing.
    @MainActor
    func testDismissUsageLimits_hidesTheWarning() throws {
        let sut = try makeUsageLimitsProvider(seed: .approachingDaily75, selectedModelId: "gpt-5.6-luna")

        XCTAssertEqual(sut.provider.usageLimits()?.message, UserText.aiChatUsageWarningsDailyUsage(percent: 75))
        sut.provider.dismissUsageLimits()

        XCTAssertNil(sut.provider.usageLimits())
    }

    @MainActor
    func testSelectedModelId_switchingToTheSuggestedModelStandsTheWarningDown() throws {
        let sut = try makeUsageLimitsProvider(seed: .approachingDaily75)

        XCTAssertEqual(sut.provider.usageLimits()?.message, UserText.aiChatUsageWarningsDailyUsage(percent: 75))
        sut.provider.selectedModelId = "claude-haiku-4-5"

        XCTAssertNil(sut.provider.usageLimits())
    }

    @MainActor
    func testSelectedModelId_switchingToAModelTheDrawerDidNotOfferLeavesTheWarningUp() throws {
        let sut = try makeUsageLimitsProvider(seed: .approachingDaily75)

        sut.provider.selectedModelId = "gpt-5.6-luna"

        XCTAssertEqual(sut.provider.usageLimits()?.message, UserText.aiChatUsageWarningsDailyUsage(percent: 75))
    }

    @MainActor
    func testWhenModelPickIsPerTab_ThenPickingTheSuggestedModelInATabStandsTheWarningDown() throws {
        let sut = try makeUsageLimitsProvider(seed: .approachingDaily75, isModelPickPerTab: true)

        XCTAssertEqual(sut.provider.usageLimits()?.message, UserText.aiChatUsageWarningsDailyUsage(percent: 75))
        sut.provider.modelPicked(modelId: "claude-haiku-4-5", previousModelId: "claude-opus-4-8")

        XCTAssertNil(sut.provider.usageLimits())
    }

    @MainActor
    func testWhenModelPickIsPerTab_ThenTheUsageLimitsSwitchStandsTheWarningDownAndLeavesTheModelToTheTab() throws {
        let sut = try makeUsageLimitsProvider(seed: .approachingDaily75, isModelPickPerTab: true)
        let defaultModelId = sut.provider.selectedModelId

        XCTAssertEqual(sut.provider.selectUsageLimitsCta(modelId: "claude-haiku-4-5"), .handled)

        XCTAssertNil(sut.provider.usageLimits())
        XCTAssertEqual(sut.provider.selectedModelId, defaultModelId)
        XCTAssertEqual(sut.persistor.selectedModelId, "claude-opus-4-8")
    }

    @MainActor
    func testUsageLimits_isNilWhenTheFeatureFlagIsOff() throws {
        let sut = try makeUsageLimitsProvider(seed: .approachingDaily75, isUsageWarningsEnabled: false)

        XCTAssertNil(sut.provider.usageLimits())
    }

    @MainActor
    func testUsageLimits_fallsBackToTheHighUsageNoticeWhenNoAllowanceMessageApplies() throws {
        let sut = try makeUsageLimitsProvider(seed: nil)

        let drawer = sut.provider.usageLimits()

        XCTAssertEqual(drawer?.message, UserText.aiChatUsageWarningsHighUsageModel("Opus 4.8"))
        XCTAssertEqual(drawer?.icon, .info)
        XCTAssertEqual(drawer?.dismissible, true)
        XCTAssertEqual(drawer?.blocksPrompt, false)
        XCTAssertNil(drawer?.cta)
    }

    @MainActor
    func testUsageLimits_prefersTheWarningOverTheHighUsageNotice() throws {
        let sut = try makeUsageLimitsProvider(seed: .approachingDaily75)

        XCTAssertEqual(sut.provider.usageLimits()?.message, UserText.aiChatUsageWarningsDailyUsage(percent: 75))
    }

    func testDismissUsageLimits_dismissesTheHighUsageNoticeWhenThatIsWhatIsShowing() throws {
        let sut = try makeUsageLimitsProvider(seed: nil)

        sut.provider.dismissUsageLimits()

        XCTAssertNil(sut.provider.usageLimits())
    }

    /// Defaults to a high-usage model, so the notice fallback has something to resolve.
    @MainActor
    private func makeUsageLimitsProvider(
        seed: DuckAiUsageSnapshotSeed?,
        selectedModelId: String = "claude-opus-4-8",
        isUsageWarningsEnabled: Bool = true,
        isModelPickPerTab: Bool = false
    ) throws -> (provider: NewTabPageOmnibarConfigProvider, persistor: MockAIChatPreferencesPersisting) {
        let paid = ["plus", "pro"]
        let free = ["free"] + paid
        let models = [
            makeModel(id: "claude-opus-4-8", shortName: "Opus 4.8", accessTier: paid, supportedReasoningEffort: [.medium]),
            makeModel(id: "gpt-5.6-luna", shortName: "5.6 Luna", accessTier: paid, supportedReasoningEffort: [.medium]),
            makeModel(id: "claude-haiku-4-5", shortName: "Haiku 4.5", accessTier: free),
            makeModel(id: "gpt-5.4-mini", shortName: "5.4 mini", accessTier: free),
            makeModel(id: "gated-model", shortName: "Gated", entityHasAccess: false, accessTier: free)
        ]
        let persistor = MockAIChatPreferencesPersisting()
        persistor.selectedModelId = selectedModelId
        persistor.selectedModelShortName = models.first { $0.id == selectedModelId }?.shortName

        let storage = DuckAiNativeMemoryStorageHandler()
        if let seed {
            let now = Date(timeIntervalSince1970: Date().timeIntervalSince1970.rounded(.down))
            try storage.putEntry(key: DuckAiNativeStorageReservedEntryKeys.usageLimits.rawValue,
                                 value: seed.entryValue(now: now,
                                                        switchTargets: ["claude-haiku-4-5", "gpt-5.4-mini"],
                                                        selectedModelId: selectedModelId))
        }

        let flagger = MockFeatureFlagger()
        flagger.featuresStub[FeatureFlag.aiChatUsageWarnings.rawValue] = isUsageWarningsEnabled
        flagger.featuresStub[FeatureFlag.aiChatNewChatDefaultModel.rawValue] = isModelPickPerTab

        let provider = try makeProvider(
            persistor: persistor,
            featureFlagger: flagger,
            windowControllersManager: WindowControllersManagerMock(),
            duckAiStorageHandler: storage,
            availableModelsProvider: { models }
        )
        provider.refreshUsageLimits(requestingWebView: nil)
        return (provider, persistor)
    }

    @MainActor
    private func makeProvider(
        persistor: AIChatPreferencesPersisting,
        keyValueStore: ThrowingKeyValueStoring? = nil,
        featureFlagger: MockFeatureFlagger = MockFeatureFlagger(),
        searchPreferences: SearchPreferences? = nil,
        windowControllersManager: WindowControllersManagerProtocol? = nil,
        duckAiStorageHandler: DuckAiNativeStorageHandling? = nil,
        availableModelsProvider: @escaping () -> [AIChatModel] = { [] }
    ) throws -> NewTabPageOmnibarConfigProvider {
        NewTabPageOmnibarConfigProvider(
            keyValueStore: try keyValueStore ?? makeStore(),
            aiChatShortcutSettingProvider: MockNewTabPageAIChatShortcutSettingProvider(),
            featureFlagger: featureFlagger,
            aiChatPreferencesPersistor: persistor,
            searchPreferences: searchPreferences ?? makeSearchPreferences(),
            windowControllersManager: windowControllersManager,
            duckAiStorageHandlerProvider: { _ in duckAiStorageHandler },
            availableModelsProvider: availableModelsProvider,
            firePixel: { _ in }
        )
    }

    /// Returns a `MockFeatureFlagger` with both flags required by `isReasoningEffortEnabled`
    /// switched on. Tests that need the reasoning path to be off should build their own flagger.
    private func flaggerWithReasoningOn() -> MockFeatureFlagger {
        let flagger = MockFeatureFlagger()
        flagger.featuresStub[FeatureFlag.aiChatNtpChatTools.rawValue] = true
        flagger.featuresStub[FeatureFlag.aiChatOmnibarReasoningEffort.rawValue] = true
        return flagger
    }

    private func flaggerWithUpdatedCreateImageOn() -> MockFeatureFlagger {
        let flagger = MockFeatureFlagger()
        flagger.featuresStub[FeatureFlag.aiChatNtpImageGeneration.rawValue] = true
        flagger.featuresStub[FeatureFlag.updatedCreateImage.rawValue] = true
        return flagger
    }

    private func makeModel(
        id: String,
        shortName: String? = nil,
        provider: AIChatModel.ModelProvider = .openAI,
        supportsImageGeneration: Bool = false,
        entityHasAccess: Bool = true,
        accessTier: [String] = [],
        supportedReasoningEffort: [AIChatReasoningEffort] = [],
        reasoningEffortAccess: [AIChatReasoningEffortAccess]? = nil,
        label: AIChatModelLabel? = nil
    ) -> AIChatModel {
        AIChatModel(
            id: id,
            name: id,
            shortName: shortName,
            provider: provider,
            supportsImageUpload: false,
            supportedTools: supportsImageGeneration ? [.imageGeneration] : [],
            entityHasAccess: entityHasAccess,
            accessTier: accessTier,
            supportedReasoningEffort: supportedReasoningEffort,
            reasoningEffortAccess: reasoningEffortAccess,
            label: label
        )
    }

    func testSelectedModelId_readsFromInjectedPersistor() throws {
        let persistor = MockAIChatPreferencesPersisting()
        persistor.selectedModelId = "gpt-4o-mini"
        let provider = try makeProvider(persistor: persistor)

        XCTAssertEqual(provider.selectedModelId, "gpt-4o-mini")
    }

    func testSelectedModelId_writesThroughToInjectedPersistor() throws {
        let persistor = MockAIChatPreferencesPersisting()
        let provider = try makeProvider(persistor: persistor)

        provider.selectedModelId = "claude-4"
        XCTAssertEqual(persistor.selectedModelId, "claude-4")

        provider.selectedModelId = nil
        XCTAssertNil(persistor.selectedModelId)
    }

    func testSelectedModelIdPublisher_forwardsFromSharedPersistor() throws {
        // Native and NTP hold the same persistor. A write on the "native" side must reach
        // the NTP provider's publisher so JS gets notified via omnibar_onConfigUpdate.
        let persistor = MockAIChatPreferencesPersisting()
        let provider = try makeProvider(persistor: persistor)

        var received: [String?] = []
        let cancellable = provider.selectedModelIdPublisher.sink { received.append($0) }

        persistor.selectedModelId = "maverick"
        persistor.selectedModelId = "maverick"   // dedup in persistor → no second emit
        persistor.selectedModelId = "claude-4"
        persistor.selectedModelId = nil

        cancellable.cancel()
        XCTAssertEqual(received, ["maverick", "claude-4", nil])
    }

    // MARK: - legacy model id migration

    func testMigration_copiesLegacyValueWhenSharedStoreIsEmpty() throws {
        let store = try makeStore(underlying: [legacyModelIdKey: "maverick"])
        let persistor = MockAIChatPreferencesPersisting()

        _ = try makeProvider(persistor: persistor, keyValueStore: store)

        XCTAssertEqual(persistor.selectedModelId, "maverick")
        XCTAssertNil(store.underlyingDict[legacyModelIdKey])
    }

    func testMigration_seedsShortNamePlaceholderWhenSharedStoreIsEmpty() throws {
        // Legacy NTP store never cached a short name. Without a placeholder the native
        // model picker is hidden on first launch post-upgrade until models fetch completes.
        let store = try makeStore(underlying: [legacyModelIdKey: "maverick"])
        let persistor = MockAIChatPreferencesPersisting()

        _ = try makeProvider(persistor: persistor, keyValueStore: store)

        XCTAssertEqual(persistor.selectedModelShortName, "maverick")
    }

    func testMigration_preservesSharedValueAndDropsLegacyKey() throws {
        let store = try makeStore(underlying: [legacyModelIdKey: "maverick"])
        let persistor = MockAIChatPreferencesPersisting()
        persistor.selectedModelId = "gpt-5"

        _ = try makeProvider(persistor: persistor, keyValueStore: store)

        XCTAssertEqual(persistor.selectedModelId, "gpt-5")
        XCTAssertNil(store.underlyingDict[legacyModelIdKey])
    }

    func testMigration_doesNotOverwriteExistingShortName() throws {
        // Native omnibar users may already have a cached short name. Migration must not clobber it.
        let store = try makeStore(underlying: [legacyModelIdKey: "maverick"])
        let persistor = MockAIChatPreferencesPersisting()
        persistor.selectedModelId = "gpt-5"
        persistor.selectedModelShortName = "GPT-5"

        _ = try makeProvider(persistor: persistor, keyValueStore: store)

        XCTAssertEqual(persistor.selectedModelShortName, "GPT-5")
    }

    func testMigration_noOpWhenLegacyKeyAbsent() throws {
        let store = try makeStore()
        let persistor = MockAIChatPreferencesPersisting()

        _ = try makeProvider(persistor: persistor, keyValueStore: store)

        XCTAssertNil(persistor.selectedModelId)
        XCTAssertNil(store.underlyingDict[legacyModelIdKey])
    }

    func testMigration_runsOnlyOnce() throws {
        let store = try makeStore(underlying: [legacyModelIdKey: "maverick"])
        let persistor = MockAIChatPreferencesPersisting()

        // First launch: migrates.
        _ = try makeProvider(persistor: persistor, keyValueStore: store)
        XCTAssertEqual(persistor.selectedModelId, "maverick")

        // Simulate the user picking a new model after migration.
        persistor.selectedModelId = "claude-4"

        // Second launch: legacy key is gone, so nothing is overwritten.
        _ = try makeProvider(persistor: persistor, keyValueStore: store)
        XCTAssertEqual(persistor.selectedModelId, "claude-4")
    }

    // MARK: - Create Image model resolution

    func testImageGenerationModelId_usesSelectedAccessibleImageModel() throws {
        let persistor = MockAIChatPreferencesPersisting()
        persistor.selectedModelId = "selected-image-model"
        let models = [
            makeModel(id: "preferred-image-model", supportsImageGeneration: true, label: .everydayUse),
            makeModel(id: "selected-image-model", supportsImageGeneration: true, label: .usesLimitsFaster)
        ]
        let provider = try makeProvider(
            persistor: persistor,
            featureFlagger: flaggerWithUpdatedCreateImageOn(),
            availableModelsProvider: { models }
        )

        XCTAssertEqual(provider.imageGenerationModelId, "selected-image-model")
    }

    func testImageGenerationModelId_usesPreferredModelWhenSelectionIsUnsupported() throws {
        let persistor = MockAIChatPreferencesPersisting()
        persistor.selectedModelId = "unsupported-model"
        let models = [
            makeModel(id: "unsupported-model"),
            makeModel(id: "first-image-model", supportsImageGeneration: true, label: .usesLimitsFaster),
            makeModel(id: "preferred-image-model", supportsImageGeneration: true, label: .everydayUse)
        ]
        let provider = try makeProvider(
            persistor: persistor,
            featureFlagger: flaggerWithUpdatedCreateImageOn(),
            availableModelsProvider: { models }
        )

        XCTAssertEqual(provider.imageGenerationModelId, "preferred-image-model")
    }

    func testActivateImageGeneration_withMissingSelectionPersistsPreferredModelWithoutNotice() throws {
        let persistor = MockAIChatPreferencesPersisting()
        let models = [makeModel(id: "preferred-image-model", shortName: "Luna", supportsImageGeneration: true, label: .everydayUse)]
        let provider = try makeProvider(
            persistor: persistor,
            featureFlagger: flaggerWithUpdatedCreateImageOn(),
            availableModelsProvider: { models }
        )

        let notice = provider.activateImageGeneration(fromModelId: nil)

        XCTAssertEqual(persistor.selectedModelId, "preferred-image-model")
        XCTAssertEqual(persistor.selectedModelShortName, "Luna")
        XCTAssertNil(notice)
    }

    func testActivateImageGeneration_withKnownUnsupportedSelectionReturnsSharedLocalizedNotice() throws {
        let persistor = MockAIChatPreferencesPersisting()
        persistor.selectedModelId = "oss-model"
        let previousModel = makeModel(id: "oss-model", shortName: "Open Model", provider: .oss)
        let imageModel = makeModel(id: "image-model", shortName: "Luna", supportsImageGeneration: true, label: .everydayUse)
        let provider = try makeProvider(
            persistor: persistor,
            featureFlagger: flaggerWithUpdatedCreateImageOn(),
            availableModelsProvider: { [previousModel, imageModel] }
        )

        let notice = provider.activateImageGeneration(fromModelId: nil)

        XCTAssertEqual(
            notice,
            NewTabPageDataModel.OmnibarCreateImageModelSwitch(
                message: UserText.aiChatCreateImageModelSwitchTitle("Luna"),
                secondaryText: UserText.aiChatCreateImageModelSwitchPrivacySubtitle("Open Model")
            )
        )
    }

    func testActivateImageGeneration_fromATabModelBuildsTheNoticeFromItWithoutKeepingAPick() throws {
        let persistor = MockAIChatPreferencesPersisting()
        let flagger = flaggerWithUpdatedCreateImageOn()
        flagger.featuresStub[FeatureFlag.aiChatNewChatDefaultModel.rawValue] = true
        let tabModel = makeModel(id: "oss-model", shortName: "Open Model", provider: .oss)
        let imageModel = makeModel(id: "image-model", shortName: "Luna", supportsImageGeneration: true, label: .everydayUse)
        let provider = try makeProvider(persistor: persistor, featureFlagger: flagger, availableModelsProvider: { [tabModel, imageModel] })
        let defaultModelId = provider.selectedModelId

        let notice = provider.activateImageGeneration(fromModelId: "oss-model")

        XCTAssertEqual(
            notice,
            NewTabPageDataModel.OmnibarCreateImageModelSwitch(
                message: UserText.aiChatCreateImageModelSwitchTitle("Luna"),
                secondaryText: UserText.aiChatCreateImageModelSwitchPrivacySubtitle("Open Model")
            )
        )
        XCTAssertEqual(provider.selectedModelId, defaultModelId)
        XCTAssertNil(persistor.selectedModelId)
    }

    func testPreferredImageGenerationModelId_ignoresTheSelectedModel() throws {
        let persistor = MockAIChatPreferencesPersisting()
        persistor.selectedModelId = "selected-image-model"
        let models = [
            makeModel(id: "selected-image-model", supportsImageGeneration: true, label: .usesLimitsFaster),
            makeModel(id: "preferred-image-model", supportsImageGeneration: true, label: .everydayUse)
        ]
        let provider = try makeProvider(persistor: persistor, featureFlagger: flaggerWithUpdatedCreateImageOn(), availableModelsProvider: { models })

        XCTAssertEqual(provider.preferredImageGenerationModelId, "preferred-image-model")
    }

    func testActivateImageGeneration_clearsInvalidReasoningEffort() throws {
        let persistor = MockAIChatPreferencesPersisting()
        persistor.selectedModelId = "unsupported-model"
        persistor.selectedReasoningEffort = "invalid"
        let models = [
            makeModel(id: "unsupported-model"),
            makeModel(id: "image-model", supportsImageGeneration: true, label: .everydayUse)
        ]
        let provider = try makeProvider(
            persistor: persistor,
            featureFlagger: flaggerWithUpdatedCreateImageOn(),
            availableModelsProvider: { models }
        )

        _ = provider.activateImageGeneration(fromModelId: nil)

        XCTAssertNil(persistor.selectedReasoningEffort)
    }

    func testActivateImageGeneration_clearsUnsupportedReasoningEffort() throws {
        let persistor = MockAIChatPreferencesPersisting()
        persistor.selectedModelId = "unsupported-model"
        persistor.selectedReasoningEffort = AIChatReasoningEffort.high.rawValue
        let models = [
            makeModel(id: "unsupported-model"),
            makeModel(id: "image-model", supportsImageGeneration: true, supportedReasoningEffort: [.low], label: .everydayUse)
        ]
        let provider = try makeProvider(
            persistor: persistor,
            featureFlagger: flaggerWithUpdatedCreateImageOn(),
            availableModelsProvider: { models }
        )

        _ = provider.activateImageGeneration(fromModelId: nil)

        XCTAssertNil(persistor.selectedReasoningEffort)
    }

    func testActivateImageGeneration_preservesSupportedGatedReasoningEffort() throws {
        let persistor = MockAIChatPreferencesPersisting()
        persistor.selectedModelId = "unsupported-model"
        persistor.selectedReasoningEffort = AIChatReasoningEffort.medium.rawValue
        let gatedEffort = AIChatReasoningEffortAccess(effort: .medium, accessTier: ["pro"], entityHasAccess: false)
        let models = [
            makeModel(id: "unsupported-model"),
            makeModel(
                id: "image-model",
                supportsImageGeneration: true,
                supportedReasoningEffort: [.medium],
                reasoningEffortAccess: [gatedEffort],
                label: .everydayUse
            )
        ]
        let provider = try makeProvider(
            persistor: persistor,
            featureFlagger: flaggerWithUpdatedCreateImageOn(),
            availableModelsProvider: { models }
        )

        _ = provider.activateImageGeneration(fromModelId: nil)

        XCTAssertEqual(persistor.selectedReasoningEffort, AIChatReasoningEffort.medium.rawValue)
    }

    // MARK: - Reasoning effort

    func testIsReasoningEffortEnabled_trueWhenBothFlagsOn() throws {
        let provider = try makeProvider(persistor: MockAIChatPreferencesPersisting(), featureFlagger: flaggerWithReasoningOn())
        XCTAssertTrue(provider.isReasoningEffortEnabled)
    }

    func testIsReasoningEffortEnabled_falseWhenToolsFlagOff() throws {
        // Reasoning depends on the model picker being available — if tools aren't enabled,
        // reasoning has nothing to attach to, so this must return false.
        let flagger = MockFeatureFlagger()
        flagger.featuresStub[FeatureFlag.aiChatNtpChatTools.rawValue] = false
        flagger.featuresStub[FeatureFlag.aiChatOmnibarReasoningEffort.rawValue] = true

        let provider = try makeProvider(persistor: MockAIChatPreferencesPersisting(), featureFlagger: flagger)
        XCTAssertFalse(provider.isReasoningEffortEnabled)
    }

    func testIsReasoningEffortEnabled_falseWhenReasoningFlagOff() throws {
        let flagger = MockFeatureFlagger()
        flagger.featuresStub[FeatureFlag.aiChatNtpChatTools.rawValue] = true
        flagger.featuresStub[FeatureFlag.aiChatOmnibarReasoningEffort.rawValue] = false

        let provider = try makeProvider(persistor: MockAIChatPreferencesPersisting(), featureFlagger: flagger)
        XCTAssertFalse(provider.isReasoningEffortEnabled)
    }

    func testSelectedReasoningEffort_readsFromPersistorWhenEnabled() throws {
        let persistor = MockAIChatPreferencesPersisting()
        persistor.selectedReasoningEffort = "medium"
        let provider = try makeProvider(persistor: persistor, featureFlagger: flaggerWithReasoningOn())

        XCTAssertEqual(provider.selectedReasoningEffort, "medium")
    }

    func testSelectedReasoningEffort_returnsNilWhenDisabled() throws {
        // Persisted value remains in storage, but the provider hides it so the web gets `nil`.
        let persistor = MockAIChatPreferencesPersisting()
        persistor.selectedReasoningEffort = "medium"
        let provider = try makeProvider(persistor: persistor, featureFlagger: MockFeatureFlagger(), searchPreferences: makeSearchPreferences())

        XCTAssertNil(provider.selectedReasoningEffort)
    }

    func testSelectedReasoningEffort_writesThroughWhenEnabled() throws {
        let persistor = MockAIChatPreferencesPersisting()
        let provider = try makeProvider(persistor: persistor, featureFlagger: flaggerWithReasoningOn())

        provider.selectedReasoningEffort = "low"
        XCTAssertEqual(persistor.selectedReasoningEffort, "low")

        provider.selectedReasoningEffort = nil
        XCTAssertNil(persistor.selectedReasoningEffort)
    }

    func testSelectedReasoningEffort_writeIgnoredWhenDisabled() throws {
        let persistor = MockAIChatPreferencesPersisting()
        let provider = try makeProvider(persistor: persistor, featureFlagger: MockFeatureFlagger(), searchPreferences: makeSearchPreferences())

        provider.selectedReasoningEffort = "low"

        XCTAssertNil(persistor.selectedReasoningEffort)
    }

    func testSelectedReasoningEffortPublisher_forwardsFromSharedPersistor() throws {
        let persistor = MockAIChatPreferencesPersisting()
        let provider = try makeProvider(persistor: persistor, featureFlagger: flaggerWithReasoningOn())

        var received: [String?] = []
        let cancellable = provider.selectedReasoningEffortPublisher.sink { received.append($0) }

        persistor.selectedReasoningEffort = "low"
        persistor.selectedReasoningEffort = "low"    // dedup → no second emit
        persistor.selectedReasoningEffort = "medium"
        persistor.selectedReasoningEffort = nil

        cancellable.cancel()
        XCTAssertEqual(received, ["low", "medium", nil])
    }

    @MainActor
    func testShowViewAllAiChatsPublisher_emitsWhenExcessChanges() throws {
        let store = try makeStore()
        let featureFlagger = MockFeatureFlagger()
        featureFlagger.featuresStub = ["aiChatNtpRecentChats": true, "aiChatNtpViewAllChats": true]
        let provider = NewTabPageOmnibarConfigProvider(keyValueStore: store, aiChatShortcutSettingProvider: MockNewTabPageAIChatShortcutSettingProvider(), featureFlagger: featureFlagger, searchPreferences: makeSearchPreferences())
        let excessProvider = MockAIChatExcessProvider()

        var events: [Bool] = []
        let cancellable = provider.showViewAllAiChatsPublisher.sink { events.append($0) }

        provider.configure(aiChatsProvider: excessProvider)
        excessProvider.publishExcess(true)
        excessProvider.publishExcess(false)

        cancellable.cancel()

        XCTAssertTrue(events.contains(true))
        XCTAssertEqual(events.last, false)
    }

    func testShowViewAllAiChats_isFalseWhenAutocompleteSuggestionsDisabled() throws {
        let store = try makeStore()
        let featureFlagger = MockFeatureFlagger()
        featureFlagger.featuresStub = ["aiChatNtpRecentChats": true, "aiChatNtpViewAllChats": true]
        let provider = NewTabPageOmnibarConfigProvider(keyValueStore: store, aiChatShortcutSettingProvider: MockNewTabPageAIChatShortcutSettingProvider(), featureFlagger: featureFlagger, searchPreferences: makeSearchPreferences(showAutocompleteSuggestions: false))
        let excessProvider = MockAIChatExcessProvider()
        provider.configure(aiChatsProvider: excessProvider)
        excessProvider.publishExcess(true)

        // Stale `hasExcessChats` from a prior fetch must not surface a "View All" button when
        // the user has turned Autocomplete suggestions off — matches the address bar behaviour
        // and avoids the empty-chats-but-View-All inconsistency Cursor Bugbot flagged.
        XCTAssertFalse(provider.showViewAllAiChats)
    }

    func testShowViewAllAiChatsPublisher_emitsWhenAutocompleteSuggestionsToggles() throws {
        PixelKit.setUp(dryRun: true, appVersion: "", session: "test", defaultHeaders: [:], defaults: UserDefaults()) { _, _, _, _, _, _ in }
        defer { PixelKit.tearDown() }

        let store = try makeStore()
        let featureFlagger = MockFeatureFlagger()
        featureFlagger.featuresStub = ["aiChatNtpRecentChats": true, "aiChatNtpViewAllChats": true]
        let searchPreferences = makeSearchPreferences(showAutocompleteSuggestions: true)
        let provider = NewTabPageOmnibarConfigProvider(keyValueStore: store, aiChatShortcutSettingProvider: MockNewTabPageAIChatShortcutSettingProvider(), featureFlagger: featureFlagger, searchPreferences: searchPreferences)
        let excessProvider = MockAIChatExcessProvider()
        provider.configure(aiChatsProvider: excessProvider)
        excessProvider.publishExcess(true)

        var events: [Bool] = []
        let cancellable = provider.showViewAllAiChatsPublisher.sink { events.append($0) }

        searchPreferences.showAutocompleteSuggestions = false
        searchPreferences.showAutocompleteSuggestions = true

        cancellable.cancel()
        XCTAssertTrue(events.contains(false))
        XCTAssertEqual(events.last, true)
    }

    // MARK: - showAskAiSuggestion

    func testShowAskAiSuggestion_mirrorsSearchPreferences() throws {
        let store = try makeStore()
        let onProvider = NewTabPageOmnibarConfigProvider(keyValueStore: store, aiChatShortcutSettingProvider: MockNewTabPageAIChatShortcutSettingProvider(), featureFlagger: MockFeatureFlagger(), searchPreferences: makeSearchPreferences(showAutocompleteSuggestions: true))
        let offProvider = NewTabPageOmnibarConfigProvider(keyValueStore: try makeStore(), aiChatShortcutSettingProvider: MockNewTabPageAIChatShortcutSettingProvider(), featureFlagger: MockFeatureFlagger(), searchPreferences: makeSearchPreferences(showAutocompleteSuggestions: false))

        XCTAssertTrue(onProvider.showAskAiSuggestion)
        XCTAssertFalse(offProvider.showAskAiSuggestion)
    }

    func testShowAskAiSuggestionPublisher_emitsWhenPreferenceChanges() throws {
        PixelKit.setUp(dryRun: true, appVersion: "", session: "test", defaultHeaders: [:], defaults: UserDefaults()) { _, _, _, _, _, _ in }
        defer { PixelKit.tearDown() }

        let searchPreferences = makeSearchPreferences(showAutocompleteSuggestions: true)
        let store = try makeStore()
        let provider = NewTabPageOmnibarConfigProvider(keyValueStore: store, aiChatShortcutSettingProvider: MockNewTabPageAIChatShortcutSettingProvider(), featureFlagger: MockFeatureFlagger(), searchPreferences: searchPreferences)

        var events: [Bool] = []
        let cancellable = provider.showAskAiSuggestionPublisher.sink { events.append($0) }

        searchPreferences.showAutocompleteSuggestions = false
        searchPreferences.showAutocompleteSuggestions = true

        cancellable.cancel()
        XCTAssertEqual(events, [false, true])
    }

    // MARK: - suggested prompts

    @MainActor
    func testShowSuggestedPrompts_followsFeatureFlag() throws {
        let featureFlagger = MockFeatureFlagger()
        featureFlagger.featuresStub = ["aiChatNtpSuggestedPrompts": true]
        let provider = NewTabPageOmnibarConfigProvider(keyValueStore: try makeStore(), aiChatShortcutSettingProvider: MockNewTabPageAIChatShortcutSettingProvider(), featureFlagger: featureFlagger, searchPreferences: makeSearchPreferences())

        XCTAssertTrue(provider.showSuggestedPrompts)

        featureFlagger.featuresStub = ["aiChatNtpSuggestedPrompts": false]
        XCTAssertFalse(provider.showSuggestedPrompts)
    }

    @MainActor
    func testSuggestedPromptsPromptLimit_comesFromRemoteSettings() throws {
        let privacyConfig = MockPrivacyConfiguration()
        privacyConfig.subfeatureSettings = #"{ "promptLimit": 3 }"#
        let featureFlagger = MockFeatureFlagger()
        featureFlagger.featuresStub = ["aiChatNtpSuggestedPrompts": true]
        let provider = NewTabPageOmnibarConfigProvider(keyValueStore: try makeStore(), aiChatShortcutSettingProvider: MockNewTabPageAIChatShortcutSettingProvider(), featureFlagger: featureFlagger, remoteSettings: AIChatRemoteSettings(privacyConfigurationManager: MockPrivacyConfigurationManager(privacyConfig: privacyConfig)), searchPreferences: makeSearchPreferences())

        XCTAssertEqual(provider.suggestedPromptsPromptLimit, 3)

        provider.suggestedPromptsPromptCount = 3
        XCTAssertFalse(provider.showSuggestedPrompts)
    }

    @MainActor
    func testSuggestedPromptsPromptLimit_fallsBackToFiveWithoutValidSettings() throws {
        let privacyConfig = MockPrivacyConfiguration()
        let provider = NewTabPageOmnibarConfigProvider(keyValueStore: try makeStore(), aiChatShortcutSettingProvider: MockNewTabPageAIChatShortcutSettingProvider(), featureFlagger: MockFeatureFlagger(), remoteSettings: AIChatRemoteSettings(privacyConfigurationManager: MockPrivacyConfigurationManager(privacyConfig: privacyConfig)), searchPreferences: makeSearchPreferences())

        XCTAssertEqual(provider.suggestedPromptsPromptLimit, 5)

        privacyConfig.subfeatureSettings = #"{ "promptLimit": 0 }"#
        XCTAssertEqual(provider.suggestedPromptsPromptLimit, 5)
    }

    // MARK: - Pasted text

    @MainActor
    func testPastedText_isOffWithoutTheFlagAndUsesTheBuiltInLimitsWithoutSettings() throws {
        let featureFlagger = MockFeatureFlagger()
        let privacyConfigurationManager = MockPrivacyConfigurationManager(privacyConfig: MockPrivacyConfiguration())
        let provider = NewTabPageOmnibarConfigProvider(keyValueStore: try makeStore(), aiChatShortcutSettingProvider: MockNewTabPageAIChatShortcutSettingProvider(), featureFlagger: featureFlagger, privacyConfigurationManager: privacyConfigurationManager, searchPreferences: makeSearchPreferences())

        XCTAssertFalse(provider.isPastedTextEnabled)
        XCTAssertNil(provider.pastedTextLimits)

        featureFlagger.enabledFeatureFlags = [.aiChatNtpPastedText]
        XCTAssertTrue(provider.isPastedTextEnabled)
        XCTAssertEqual(provider.pastedTextLimits, .init(pasteConversionThreshold: 4_000, maxCharacters: 16_000))
    }

    @MainActor
    func testPastedText_limitsComeFromTheNtpPastedTextSettings() throws {
        let featureFlagger = MockFeatureFlagger()
        featureFlagger.enabledFeatureFlags = [.aiChatNtpPastedText]
        let privacyConfig = MockPrivacyConfiguration()
        privacyConfig.subfeatureSettings = #"{ "pasteConversionThreshold": 2000, "maxCharacters": 8000 }"#
        let privacyConfigurationManager = MockPrivacyConfigurationManager(privacyConfig: privacyConfig)
        let provider = NewTabPageOmnibarConfigProvider(keyValueStore: try makeStore(), aiChatShortcutSettingProvider: MockNewTabPageAIChatShortcutSettingProvider(), featureFlagger: featureFlagger, privacyConfigurationManager: privacyConfigurationManager, searchPreferences: makeSearchPreferences())

        XCTAssertEqual(provider.pastedTextLimits, .init(pasteConversionThreshold: 2_000, maxCharacters: 8_000))
    }

    @MainActor
    func testPastedTextConfigPublisher_firesWhenTheFlagOrTheLimitsChange() throws {
        let featureFlagger = MockFeatureFlagger()
        let privacyConfig = MockPrivacyConfiguration()
        let privacyConfigurationManager = MockPrivacyConfigurationManager(privacyConfig: privacyConfig)
        let provider = NewTabPageOmnibarConfigProvider(keyValueStore: try makeStore(), aiChatShortcutSettingProvider: MockNewTabPageAIChatShortcutSettingProvider(), featureFlagger: featureFlagger, privacyConfigurationManager: privacyConfigurationManager, searchPreferences: makeSearchPreferences())
        var changes = 0
        let cancellable = provider.pastedTextConfigPublisher.sink { changes += 1 }

        featureFlagger.triggerUpdate()
        XCTAssertEqual(changes, 0, "An update that changes nothing is not pushed")

        featureFlagger.enabledFeatureFlags = [.aiChatNtpPastedText]
        featureFlagger.triggerUpdate()
        XCTAssertEqual(changes, 1)

        privacyConfig.subfeatureSettings = #"{ "pasteConversionThreshold": 2000, "maxCharacters": 8000 }"#
        featureFlagger.triggerUpdate()
        XCTAssertEqual(changes, 2, "New limits are pushed while the flag stays on")
        cancellable.cancel()
    }

    @MainActor
    func testShowSuggestedPrompts_isFalseOnceFivePromptsWereSent() throws {
        let featureFlagger = MockFeatureFlagger()
        featureFlagger.featuresStub = ["aiChatNtpSuggestedPrompts": true]
        let provider = NewTabPageOmnibarConfigProvider(keyValueStore: try makeStore(), aiChatShortcutSettingProvider: MockNewTabPageAIChatShortcutSettingProvider(), featureFlagger: featureFlagger, searchPreferences: makeSearchPreferences())

        provider.suggestedPromptsPromptCount = 4
        XCTAssertTrue(provider.showSuggestedPrompts)

        provider.suggestedPromptsPromptCount = 5
        XCTAssertFalse(provider.showSuggestedPrompts)
    }

    @MainActor
    func testSuggestedPromptsState_persistsAcrossProviders() throws {
        let store = try makeStore()
        let first = NewTabPageOmnibarConfigProvider(keyValueStore: store, aiChatShortcutSettingProvider: MockNewTabPageAIChatShortcutSettingProvider(), featureFlagger: MockFeatureFlagger(), searchPreferences: makeSearchPreferences())
        first.suggestedPromptsPromptCount = 3

        let second = NewTabPageOmnibarConfigProvider(keyValueStore: store, aiChatShortcutSettingProvider: MockNewTabPageAIChatShortcutSettingProvider(), featureFlagger: MockFeatureFlagger(), searchPreferences: makeSearchPreferences())

        XCTAssertEqual(second.suggestedPromptsPromptCount, 3)
    }

    @MainActor
    func testSuggestedPromptsPublisher_emitsWhenStateChanges() throws {
        let provider = NewTabPageOmnibarConfigProvider(keyValueStore: try makeStore(), aiChatShortcutSettingProvider: MockNewTabPageAIChatShortcutSettingProvider(), featureFlagger: MockFeatureFlagger(), searchPreferences: makeSearchPreferences())
        var events = 0
        let cancellable = provider.suggestedPromptsPublisher.sink { events += 1 }

        provider.suggestedPromptsPromptCount = 1
        provider.suggestedPromptsPromptCount = 2

        cancellable.cancel()
        XCTAssertEqual(events, 2)
    }

    @MainActor
    func testShowSuggestedPrompts_isFalseOnceExistingChatsReachTheLimit() throws {
        let featureFlagger = MockFeatureFlagger()
        featureFlagger.featuresStub = ["aiChatNtpSuggestedPrompts": true]
        let storage = ObservableChatStorage()
        let provider = try makeProvider(persistor: MockAIChatPreferencesPersisting(), featureFlagger: featureFlagger, duckAiStorageHandler: storage)
        provider.suggestedPromptsPromptCount = 3

        sendChats(3, through: storage)
        XCTAssertTrue(provider.showSuggestedPrompts, "3 prompts and 3 chats aren't added together")

        sendChats(5, through: storage)
        XCTAssertFalse(provider.showSuggestedPrompts)
    }

    @MainActor
    func testPromptSuggestions_followFlagAndChatLimit() throws {
        let featureFlagger = MockFeatureFlagger()
        featureFlagger.featuresStub = ["aiChatPromptSuggestions": false]
        let storage = ObservableChatStorage()
        let provider = try makeProvider(persistor: MockAIChatPreferencesPersisting(), featureFlagger: featureFlagger, duckAiStorageHandler: storage)
        XCTAssertNil(provider.promptSuggestions)

        featureFlagger.featuresStub = ["aiChatPromptSuggestions": true]
        featureFlagger.triggerUpdate()
        drainMainQueue()
        XCTAssertNotNil(provider.promptSuggestions)

        sendChats(5, through: storage)
        XCTAssertNotNil(provider.promptSuggestions, "No set was seen, so none latches")

        provider.promptSuggestionsShown(set: .file)
        let sets = try XCTUnwrap(provider.promptSuggestions)
        XCTAssertTrue(sets.file.isEmpty)
        XCTAssertFalse(sets.image.isEmpty)
        XCTAssertFalse(sets.createImage.isEmpty)
    }

    @MainActor
    func testShowSuggestedPrompts_staysFalseOnceChatsAreDeleted() throws {
        let featureFlagger = MockFeatureFlagger()
        featureFlagger.featuresStub = ["aiChatNtpSuggestedPrompts": true]
        let storage = ObservableChatStorage()
        let store = try makeStore()
        let provider = try makeProvider(persistor: MockAIChatPreferencesPersisting(), keyValueStore: store, featureFlagger: featureFlagger, duckAiStorageHandler: storage)

        sendChats(5, through: storage)
        sendChats(2, through: storage)
        XCTAssertFalse(provider.showSuggestedPrompts)

        let relaunched = try makeProvider(persistor: MockAIChatPreferencesPersisting(), keyValueStore: store, featureFlagger: featureFlagger)
        XCTAssertFalse(relaunched.showSuggestedPrompts)
    }

    @MainActor
    func testShowSuggestedPrompts_isNotHiddenByChatsReachingTheLimitWhileTheFeatureIsOff() throws {
        let featureFlagger = MockFeatureFlagger()
        featureFlagger.featuresStub = ["aiChatNtpSuggestedPrompts": false]
        let storage = ObservableChatStorage()
        let provider = try makeProvider(persistor: MockAIChatPreferencesPersisting(), featureFlagger: featureFlagger, duckAiStorageHandler: storage)

        sendChats(5, through: storage)
        sendChats(2, through: storage)
        XCTAssertEqual(storage.chatsPublisherRequests, 0, "Chats aren't observed while the feature is off")

        featureFlagger.featuresStub = ["aiChatNtpSuggestedPrompts": true]
        featureFlagger.triggerUpdate()
        drainMainQueue()

        XCTAssertEqual(storage.chatsPublisherRequests, 1)
        XCTAssertTrue(provider.showSuggestedPrompts)
    }

    @MainActor
    func testShowSuggestedPrompts_isFalseOnceTheFeatureTurnsOnWithChatsAtTheLimit() throws {
        let featureFlagger = MockFeatureFlagger()
        featureFlagger.featuresStub = ["aiChatNtpSuggestedPrompts": false]
        let storage = ObservableChatStorage()
        let provider = try makeProvider(persistor: MockAIChatPreferencesPersisting(), featureFlagger: featureFlagger, duckAiStorageHandler: storage)
        sendChats(5, through: storage)

        featureFlagger.featuresStub = ["aiChatNtpSuggestedPrompts": true]
        featureFlagger.triggerUpdate()
        drainMainQueue()
        sendChats(2, through: storage)

        XCTAssertFalse(provider.showSuggestedPrompts)
    }

    @MainActor
    func testResetSuggestedPrompts_bringsTheChipsBackWithChatsAtTheLimit() throws {
        let featureFlagger = MockFeatureFlagger()
        featureFlagger.featuresStub = ["aiChatNtpSuggestedPrompts": true]
        let storage = ObservableChatStorage()
        let store = try makeStore()
        let provider = try makeProvider(persistor: MockAIChatPreferencesPersisting(), keyValueStore: store, featureFlagger: featureFlagger, duckAiStorageHandler: storage)
        sendChats(5, through: storage)
        XCTAssertFalse(provider.showSuggestedPrompts)

        NewTabPageOmnibarConfigProvider.resetSuggestedPrompts(in: store, notificationCenter: NotificationCenter())

        XCTAssertTrue(provider.showSuggestedPrompts)
    }

    /// The provider reads the chat count on the main queue, so wait for the queue to reach past it.
    @MainActor
    private func sendChats(_ count: Int, through storage: ObservableChatStorage) {
        storage.chats.send((0..<count).map { DuckAiChatRecord(chatId: "chat-\($0)", data: Data("{}".utf8)) })
        drainMainQueue()
    }

    @MainActor
    private func drainMainQueue() {
        let drained = expectation(description: "main queue drained")
        DispatchQueue.main.async { drained.fulfill() }
        wait(for: [drained], timeout: 1)
    }

    @MainActor
    func testResetSuggestedPrompts_clearsStateAndNotifies() throws {
        let store = try makeStore()
        let notificationCenter = NotificationCenter()
        let featureFlagger = MockFeatureFlagger()
        featureFlagger.featuresStub = ["aiChatNtpSuggestedPrompts": true]
        let provider = NewTabPageOmnibarConfigProvider(keyValueStore: store, aiChatShortcutSettingProvider: MockNewTabPageAIChatShortcutSettingProvider(), featureFlagger: featureFlagger, searchPreferences: makeSearchPreferences(), notificationCenter: notificationCenter)
        provider.suggestedPromptsPromptCount = 5
        var events = 0
        let cancellable = provider.suggestedPromptsPublisher.sink { events += 1 }

        NewTabPageOmnibarConfigProvider.resetSuggestedPrompts(in: store, notificationCenter: notificationCenter)

        cancellable.cancel()
        XCTAssertEqual(provider.suggestedPromptsPromptCount, 0)
        XCTAssertTrue(provider.showSuggestedPrompts)
        XCTAssertEqual(events, 1)
    }

    // MARK: - chat/suggestion deletion

    @MainActor
    func testIsAIChatDeletionEnabled_reflectsFeatureFlag() throws {
        let store = try makeStore()
        let featureFlagger = MockFeatureFlagger()
        featureFlagger.featuresStub = ["aiChatNtpSuggestionsDeletion": true]
        let provider = NewTabPageOmnibarConfigProvider(keyValueStore: store, aiChatShortcutSettingProvider: MockNewTabPageAIChatShortcutSettingProvider(), featureFlagger: featureFlagger, searchPreferences: makeSearchPreferences())

        XCTAssertTrue(provider.isAIChatDeletionEnabled)

        featureFlagger.featuresStub = ["aiChatNtpSuggestionsDeletion": false]
        XCTAssertFalse(provider.isAIChatDeletionEnabled)
    }

    @MainActor
    func testIsAIChatDeletionEnabledPublisher_emitsOnFlaggerUpdate() throws {
        let store = try makeStore()
        let featureFlagger = MockFeatureFlagger()
        featureFlagger.featuresStub = ["aiChatNtpSuggestionsDeletion": false]
        let provider = NewTabPageOmnibarConfigProvider(keyValueStore: store, aiChatShortcutSettingProvider: MockNewTabPageAIChatShortcutSettingProvider(), featureFlagger: featureFlagger, searchPreferences: makeSearchPreferences())

        var events: [Bool] = []
        let cancellable = provider.isAIChatDeletionEnabledPublisher.sink { events.append($0) }

        featureFlagger.featuresStub = ["aiChatNtpSuggestionsDeletion": true]
        featureFlagger.triggerUpdate()

        cancellable.cancel()
        XCTAssertEqual(events, [false, true])
    }

    @MainActor
    func testIsSearchSuggestionDeletionEnabled_reflectsFeatureFlag() throws {
        let store = try makeStore()
        let featureFlagger = MockFeatureFlagger()
        featureFlagger.featuresStub = ["ntpSearchSuggestionsDeletion": true]
        let provider = NewTabPageOmnibarConfigProvider(keyValueStore: store, aiChatShortcutSettingProvider: MockNewTabPageAIChatShortcutSettingProvider(), featureFlagger: featureFlagger, searchPreferences: makeSearchPreferences())

        XCTAssertTrue(provider.isSearchSuggestionDeletionEnabled)

        featureFlagger.featuresStub = ["ntpSearchSuggestionsDeletion": false]
        XCTAssertFalse(provider.isSearchSuggestionDeletionEnabled)
    }

    @MainActor
    func testIsSearchSuggestionDeletionEnabledPublisher_emitsOnFlaggerUpdate() throws {
        let store = try makeStore()
        let featureFlagger = MockFeatureFlagger()
        featureFlagger.featuresStub = ["ntpSearchSuggestionsDeletion": false]
        let provider = NewTabPageOmnibarConfigProvider(keyValueStore: store, aiChatShortcutSettingProvider: MockNewTabPageAIChatShortcutSettingProvider(), featureFlagger: featureFlagger, searchPreferences: makeSearchPreferences())

        var events: [Bool] = []
        let cancellable = provider.isSearchSuggestionDeletionEnabledPublisher.sink { events.append($0) }

        featureFlagger.featuresStub = ["ntpSearchSuggestionsDeletion": true]
        featureFlagger.triggerUpdate()

        cancellable.cancel()
        XCTAssertEqual(events, [false, true])
    }

    // MARK: - Terms of Service

    @MainActor
    func testRequiresAiTermsAcceptance_whenFeatureOffThenFalse() throws {
        let terms = makeTermsOfService(featureEnabled: false)

        XCTAssertFalse(try makeProvider(terms).requiresAiTermsAcceptance)
    }

    @MainActor
    func testRequiresAiTermsAcceptance_whenFeatureOnAndNotAcceptedThenTrue() throws {
        let terms = makeTermsOfService(featureEnabled: true)

        XCTAssertTrue(try makeProvider(terms).requiresAiTermsAcceptance)
    }

    @MainActor
    func testRequiresAiTermsAcceptance_whenFeatureOnAndAcceptedThenFalse() throws {
        let terms = makeTermsOfService(featureEnabled: true)
        terms.store.recordWebReport()

        XCTAssertFalse(try makeProvider(terms).requiresAiTermsAcceptance)
    }

    @MainActor
    func testRequiresAiTermsAcceptancePublisher_emitsFalseOnceAccepted() throws {
        let terms = makeTermsOfService(featureEnabled: true)
        let provider = try makeProvider(terms)

        let accepted = expectation(description: "requiresAiTermsAcceptance turns false")
        var events: [Bool] = []
        let cancellable = provider.requiresAiTermsAcceptancePublisher.sink {
            events.append($0)
            if !$0 { accepted.fulfill() }
        }

        terms.store.recordAcceptedInNativeInput()

        wait(for: [accepted], timeout: 1)
        cancellable.cancel()
        XCTAssertEqual(events, [true, false])
    }

    @MainActor
    func testRequiresAiTermsAcceptancePublisher_emitsOnFlaggerUpdate() throws {
        let terms = makeTermsOfService(featureEnabled: false)
        let provider = try makeProvider(terms)

        var events: [Bool] = []
        let cancellable = provider.requiresAiTermsAcceptancePublisher.sink { events.append($0) }

        terms.featureFlagger.featuresStub = ["aiChatNativeTermsOfService": true]
        terms.featureFlagger.triggerUpdate()

        cancellable.cancel()
        XCTAssertEqual(events, [false, true])
    }

    private struct TermsOfServiceFixture {
        let featureFlagger: MockFeatureFlagger
        let store: DuckAiTermsOfServiceStore
        let notificationCenter: NotificationCenter
    }

    private func makeTermsOfService(featureEnabled: Bool) -> TermsOfServiceFixture {
        let featureFlagger = MockFeatureFlagger()
        featureFlagger.featuresStub = ["aiChatNativeTermsOfService": featureEnabled]
        let notificationCenter = NotificationCenter()
        let store = DuckAiTermsOfServiceStore(keyValueStore: MockKeyValueStore(), notificationCenter: notificationCenter)
        return TermsOfServiceFixture(featureFlagger: featureFlagger, store: store, notificationCenter: notificationCenter)
    }

    @MainActor
    private func makeProvider(_ terms: TermsOfServiceFixture) throws -> NewTabPageOmnibarConfigProvider {
        NewTabPageOmnibarConfigProvider(keyValueStore: try makeStore(),
                                        aiChatShortcutSettingProvider: MockNewTabPageAIChatShortcutSettingProvider(),
                                        featureFlagger: terms.featureFlagger,
                                        searchPreferences: makeSearchPreferences(),
                                        termsOfServiceStore: terms.store,
                                        notificationCenter: terms.notificationCenter)
    }

    // MARK: - New chat default

    private func makeNewChatDefaultProvider(persistor: AIChatPreferencesPersisting,
                                            modelsLoaded: Bool = true,
                                            userTier: AIChatUserTier? = .free,
                                            storage: DuckAiNativeStorageHandling? = nil,
                                            burnerStorage: DuckAiNativeStorageHandling? = nil) throws -> NewTabPageOmnibarConfigProvider {
        let flagger = flaggerWithReasoningOn()
        flagger.featuresStub[FeatureFlag.aiChatNewChatDefaultModel.rawValue] = true
        let models = [makeModel(id: "luna", supportedReasoningEffort: [.none, .high]),
                      makeModel(id: "terra", supportedReasoningEffort: [.none, .high])]
        let newChatDefaults = AIChatNewChatDefaultSource()
        newChatDefaults.userTier = userTier
        if modelsLoaded {
            newChatDefaults.update(models: models, serverDefault: .model(id: "terra", reasoningEffort: AIChatReasoningEffort.none))
        }
        return NewTabPageOmnibarConfigProvider(
            keyValueStore: try makeStore(),
            aiChatShortcutSettingProvider: MockNewTabPageAIChatShortcutSettingProvider(),
            featureFlagger: flagger,
            aiChatPreferencesPersistor: persistor,
            searchPreferences: makeSearchPreferences(),
            windowControllersManager: WindowControllersManagerMock(),
            duckAiStorageHandlerProvider: { $0.isBurner ? burnerStorage : storage },
            availableModelsProvider: { models },
            newChatDefaults: newChatDefaults,
            firePixel: { _ in }
        )
    }

    func testWhenBuiltLikeTheNewTabPage_ThenTierAppliesBeforeModelsLoadAndServerDefaultAfter() async throws {
        let modelsService = NewChatDefaultModelsService()
        modelsService.result = .failure(URLError(.notConnectedToInternet))
        let (modelsProvider, configProvider) = try makeNewTabPageNewChatDefaultComposition(storage: DuckAiNativeMemoryStorageHandler(),
                                                                                           modelsService: modelsService,
                                                                                           userTier: .plus)

        _ = await modelsProvider.fetchAIModelSections()
        XCTAssertEqual(configProvider.selectedModelId, "gpt-5.6-terra")

        modelsService.result = .success(AIChatModelsResponse(models: newChatDefaultRemoteModels,
                                                             newChatDefault: .model(id: "gpt-6-luna", reasoningEffort: nil)))
        _ = await modelsProvider.fetchAIModelSections()
        XCTAssertEqual(configProvider.selectedModelId, "gpt-6-luna")
    }

    func testWhenBuiltLikeTheNewTabPage_ThenOverLimitDefaultApplies() async throws {
        let storage = DuckAiNativeMemoryStorageHandler()
        try storage.putEntry(key: DuckAiNativeStorageReservedEntryKeys.usageLimits.rawValue, value: """
        {"notice": {"id": "weeklyReachedDegraded", "window": "weekly", "resetsAt": "2030-01-01T00:00:00Z"}, \
        "newChatDefault": {"modelId": "gpt-5.6-terra"}}
        """)
        let modelsService = NewChatDefaultModelsService()
        modelsService.result = .success(AIChatModelsResponse(models: newChatDefaultRemoteModels,
                                                             newChatDefault: .model(id: "gpt-6-luna", reasoningEffort: nil)))
        let (modelsProvider, configProvider) = try makeNewTabPageNewChatDefaultComposition(storage: storage, modelsService: modelsService)

        _ = await modelsProvider.fetchAIModelSections()
        configProvider.refreshUsageLimits(requestingWebView: nil)

        XCTAssertEqual(configProvider.selectedModelId, "gpt-5.6-terra")
    }

    func testWhenBuiltLikeTheNewTabPage_ThenUserDefaultModelApplies() async throws {
        let storage = DuckAiNativeMemoryStorageHandler()
        try storage.putUserDefaultModel("gpt-5.6-terra")
        let modelsService = NewChatDefaultModelsService()
        modelsService.result = .success(AIChatModelsResponse(models: newChatDefaultRemoteModels,
                                                             newChatDefault: .model(id: "gpt-6-luna", reasoningEffort: nil)))
        let (modelsProvider, configProvider) = try makeNewTabPageNewChatDefaultComposition(storage: storage, modelsService: modelsService)

        _ = await modelsProvider.fetchAIModelSections()
        configProvider.refreshUsageLimits(requestingWebView: nil)

        XCTAssertEqual(configProvider.selectedModelId, "gpt-5.6-terra")
    }

    private var newChatDefaultRemoteModels: [AIChatRemoteModel] {
        ["gpt-6-luna", "gpt-5.6-terra"].map {
            AIChatRemoteModel(id: $0, name: $0, provider: "openai", entityHasAccess: true, supportsImageUpload: false,
                              supportedTools: [], accessTier: ["free", "plus", "pro"])
        }
    }

    /// Mirrors `NewTabPageActionsManager`: the config provider shares the models provider's new-chat default source.
    private func makeNewTabPageNewChatDefaultComposition(
        storage: DuckAiNativeStorageHandling,
        modelsService: AIChatModelsProviding,
        userTier: TierName? = nil
    ) throws -> (NewTabPageOmnibarModelsProvider, NewTabPageOmnibarConfigProvider) {
        let flagger = flaggerWithReasoningOn()
        flagger.featuresStub[FeatureFlag.aiChatNewChatDefaultModel.rawValue] = true
        let subscriptionManager = SubscriptionManagerMock()
        if let userTier {
            subscriptionManager.resultSubscription = .success(SubscriptionMockFactory.subscription(status: .autoRenewable, tier: userTier))
        }
        let modelsProvider = NewTabPageOmnibarModelsProvider(modelsService: modelsService,
                                                             subscriptionManager: subscriptionManager,
                                                             featureFlagger: flagger)
        let configProvider = NewTabPageOmnibarConfigProvider(
            keyValueStore: try makeStore(),
            aiChatShortcutSettingProvider: MockNewTabPageAIChatShortcutSettingProvider(),
            featureFlagger: flagger,
            aiChatPreferencesPersistor: MockAIChatPreferencesPersisting(),
            searchPreferences: makeSearchPreferences(),
            windowControllersManager: WindowControllersManagerMock(),
            duckAiStorageHandlerProvider: { _ in storage },
            userTierProvider: { [weak modelsProvider] in modelsProvider?.lastResolvedUserTier ?? .free },
            availableModelsProvider: { [weak modelsProvider] in modelsProvider?.lastFetchedModels ?? [] },
            newChatDefaults: modelsProvider.newChatDefaults,
            firePixel: { _ in }
        )
        return (modelsProvider, configProvider)
    }

    func testWhenNewChatDefaultIsOnAndNothingPicked_ThenDefaultModelAndEffortAreSelected() throws {
        let persistor = MockAIChatPreferencesPersisting()
        persistor.selectedModelId = "luna"
        persistor.selectedReasoningEffort = AIChatReasoningEffort.high.rawValue
        let provider = try makeNewChatDefaultProvider(persistor: persistor)

        XCTAssertEqual(provider.selectedModelId, "terra")
        XCTAssertEqual(provider.selectedReasoningEffort, AIChatReasoningEffort.none.rawValue)
    }

    func testWhenUserDefaultIsSet_ThenNewChatUsesItsOwnEffortAndReportsUserDefault() throws {
        let storage = try DuckAiNativeStorageHandler(.memory())
        try storage.putUserDefaultModel("luna")
        let provider = try makeNewChatDefaultProvider(persistor: MockAIChatPreferencesPersisting(), storage: storage)

        provider.refreshUsageLimits(requestingWebView: nil)

        XCTAssertNil(provider.selectedReasoningEffort)
        XCTAssertEqual(provider.newChatModelPixelParameters(sentModelId: "luna", sentReasoningEffort: nil)?.parameters["model_source"], "user_default")
    }

    func testWhenUserDefaultChanges_ThenOpenPagesAreToldToRefreshOnMain() async throws {
        let storage = try DuckAiNativeStorageHandler(.memory())
        let provider = try makeNewChatDefaultProvider(persistor: MockAIChatPreferencesPersisting(), storage: storage)
        let refreshed = expectation(description: "pages told to refresh")
        let cancellable = provider.usageLimitsPublisher.sink {
            XCTAssertTrue(Thread.isMainThread)
            refreshed.fulfill()
        }

        DispatchQueue.global().async { try? storage.putUserDefaultModel("luna") }

        await fulfillment(of: [refreshed], timeout: 1)
        XCTAssertEqual(provider.selectedModelId, "luna")
        cancellable.cancel()
    }

    func testWhenUserDefaultChanges_ThenPagesAreToldToDropTheirPicksOnMain() async throws {
        let storage = try DuckAiNativeStorageHandler(.memory())
        let provider = try makeNewChatDefaultProvider(persistor: MockAIChatPreferencesPersisting(), storage: storage)
        let told = expectation(description: "pages told to drop their picks")
        let cancellable = provider.userDefaultModelChangesPublisher.sink {
            XCTAssertTrue(Thread.isMainThread)
            told.fulfill()
        }

        DispatchQueue.global().async { try? storage.putUserDefaultModel("luna") }

        await fulfillment(of: [told], timeout: 1)
        cancellable.cancel()
    }

    func testWhenUserDefaultIsSet_ThenItAppliesOutsideDuckAiModeFromRegularStorage() throws {
        let storage = try DuckAiNativeStorageHandler(.memory())
        try storage.putUserDefaultModel("luna")
        let burnerStorage = try DuckAiNativeStorageHandler(.memory())
        try burnerStorage.putUserDefaultModel("terra")

        let provider = try makeNewChatDefaultProvider(persistor: MockAIChatPreferencesPersisting(), storage: storage, burnerStorage: burnerStorage)

        XCTAssertEqual(provider.selectedModelId, "luna")
    }

    func testWhenNewChatDefaultIsOnAndModelsHaveNotLoaded_ThenLocalTierDefaultModelAndEffortAreSelected() throws {
        let provider = try makeNewChatDefaultProvider(persistor: MockAIChatPreferencesPersisting(), modelsLoaded: false)

        XCTAssertEqual(provider.selectedModelId, "gpt-6-luna")
        XCTAssertEqual(provider.selectedReasoningEffort, AIChatReasoningEffort.none.rawValue)
    }

    func testWhenNewChatDefaultIsOnAndPaidUserModelsHaveNotLoaded_ThenPaidLocalDefaultIsSelected() throws {
        let provider = try makeNewChatDefaultProvider(persistor: MockAIChatPreferencesPersisting(), modelsLoaded: false, userTier: .plus)

        XCTAssertEqual(provider.selectedModelId, "gpt-5.6-terra")
        XCTAssertEqual(provider.selectedReasoningEffort, AIChatReasoningEffort.none.rawValue)
    }

    func testWhenNewChatDefaultIsOnAndTierIsNotKnownBeforeModelsLoad_ThenNoModelOrEffortIsSelected() throws {
        let provider = try makeNewChatDefaultProvider(persistor: MockAIChatPreferencesPersisting(), modelsLoaded: false, userTier: nil)

        XCTAssertNil(provider.selectedModelId)
        XCTAssertNil(provider.selectedReasoningEffort)
    }

    func testWhenNewChatDefaultIsOn_ThenEachTabKeepsItsOwnPick() throws {
        let provider = try makeNewChatDefaultProvider(persistor: MockAIChatPreferencesPersisting())

        XCTAssertTrue(provider.isModelPickPerTab)
    }

    func testWhenNewChatDefaultIsOff_ThenThePickIsShared() throws {
        let provider = try makeProvider(persistor: MockAIChatPreferencesPersisting())

        XCTAssertFalse(provider.isModelPickPerTab)
    }

    func testWhenNewChatDefaultIsOnAndModelPicked_ThenNativeKeepsNoPickAndWritesNoPreferences() throws {
        let persistor = MockAIChatPreferencesPersisting()
        let provider = try makeNewChatDefaultProvider(persistor: persistor)

        provider.selectedModelId = "luna"
        provider.selectedReasoningEffort = AIChatReasoningEffort.high.rawValue

        XCTAssertEqual(provider.selectedModelId, "terra")
        XCTAssertEqual(provider.selectedReasoningEffort, AIChatReasoningEffort.none.rawValue)
        XCTAssertNil(persistor.selectedModelId)
        XCTAssertNil(persistor.selectedReasoningEffort)
    }

    func testWhenNewChatDefaultIsOnAndWebEchoesDefault_ThenItIsNotStoredAsPick() throws {
        let provider = try makeNewChatDefaultProvider(persistor: MockAIChatPreferencesPersisting())
        var emissions: [String?] = []
        let cancellable = provider.selectedModelIdPublisher.sink { emissions.append($0) }

        provider.selectedModelId = "terra"

        XCTAssertTrue(emissions.isEmpty)
        cancellable.cancel()
    }

    func testWhenNewChatDefaultIsOn_ThenSubmitPixelParametersReportModelSource() throws {
        let provider = try makeNewChatDefaultProvider(persistor: MockAIChatPreferencesPersisting())

        XCTAssertEqual(provider.newChatModelPixelParameters(sentModelId: "terra", sentReasoningEffort: "none")?.parameters,
                       ["model_source": "default", "model_id": "terra", "reasoning_effort": "none"])
        XCTAssertEqual(provider.newChatModelPixelParameters(sentModelId: "luna", sentReasoningEffort: nil)?.parameters,
                       ["model_source": "picked", "model_id": "luna"])
        XCTAssertEqual(provider.newChatModelPixelParameters(sentModelId: "terra", sentReasoningEffort: "high")?.parameters,
                       ["model_source": "picked", "model_id": "terra", "reasoning_effort": "high"])
        XCTAssertNil(provider.newChatModelPixelParameters(sentModelId: nil, sentReasoningEffort: "none"))
    }

    func testWhenNewChatDefaultIsOnAndImageGenerationSubmitted_ThenPixelOmitsModelSource() throws {
        let provider = try makeNewChatDefaultProvider(persistor: MockAIChatPreferencesPersisting())

        XCTAssertEqual(provider.newChatModelPixelParameters(sentModelId: "terra", sentReasoningEffort: nil, isImageGeneration: true)?.parameters,
                       ["model_id": "terra"])
    }

    func testWhenNewChatDefaultIsOff_ThenSubmitPixelHasNoModelParameters() throws {
        let provider = try makeProvider(persistor: MockAIChatPreferencesPersisting())

        XCTAssertNil(provider.newChatModelPixelParameters(sentModelId: "luna", sentReasoningEffort: "high"))
    }
}

// MARK: - Mocks

private final class MockAIChatPreferencesPersisting: AIChatPreferencesPersisting {
    private let subject = PassthroughSubject<String?, Never>()
    private let reasoningEffortSubject = PassthroughSubject<String?, Never>()

    var selectedModelId: String? {
        didSet {
            guard selectedModelId != oldValue else { return }
            subject.send(selectedModelId)
        }
    }
    var selectedModelShortName: String?
    var selectedModelIdPublisher: AnyPublisher<String?, Never> { subject.eraseToAnyPublisher() }
    var selectedReasoningEffort: String? {
        didSet {
            guard selectedReasoningEffort != oldValue else { return }
            reasoningEffortSubject.send(selectedReasoningEffort)
        }
    }
    var selectedReasoningEffortPublisher: AnyPublisher<String?, Never> { reasoningEffortSubject.eraseToAnyPublisher() }
    var selectedReasoningMode: AIChatReasoningMode?
    var selectedTool: AIChatRAGTool?
}

private final class MockAIChatExcessProvider: NewTabPageOmnibarAiChatsProviding {

    private let subject = CurrentValueSubject<Bool, Never>(false)

    var hasExcessChatsPublisher: AnyPublisher<Bool, Never> {
        subject.eraseToAnyPublisher()
    }

    func publishExcess(_ value: Bool) {
        subject.send(value)
    }

    @MainActor
    func aiChats(query: String?) async -> NewTabPageDataModel.AiChatsData {
        NewTabPageDataModel.AiChatsData(chats: [])
    }

}

@MainActor
private final class NewChatDefaultModelsService: AIChatModelsProviding {
    var result: Result<AIChatModelsResponse, Error> = .success(AIChatModelsResponse(models: []))

    func fetchModels() async throws -> AIChatModelsResponse { try result.get() }
}

// MARK: - Default model nudge

extension NewTabPageOmnibarConfigProviderTests {

    private func makeNudgeProvider(nudgeKeyValueStore: MockKeyValueStore,
                                   tabOpener: MockAIChatTabOpener,
                                   isNudgeOn: Bool = true) throws -> NewTabPageOmnibarConfigProvider {
        let flagger = flaggerWithReasoningOn()
        flagger.featuresStub[FeatureFlag.aiChatNewChatDefaultModel.rawValue] = true
        flagger.featuresStub[FeatureFlag.aiChatDefaultModelNudge.rawValue] = isNudgeOn
        let models = [makeModel(id: "luna", supportedReasoningEffort: [.none]),
                      makeModel(id: "terra", supportedReasoningEffort: [.none])]
        let newChatDefaults = AIChatNewChatDefaultSource()
        newChatDefaults.userTier = .free
        newChatDefaults.update(models: models, serverDefault: .model(id: "terra", reasoningEffort: AIChatReasoningEffort.none))
        let storage = DuckAiNativeMemoryStorageHandler()
        return NewTabPageOmnibarConfigProvider(
            keyValueStore: try makeStore(),
            aiChatShortcutSettingProvider: MockNewTabPageAIChatShortcutSettingProvider(),
            featureFlagger: flagger,
            aiChatPreferencesPersistor: MockAIChatPreferencesPersisting(),
            searchPreferences: makeSearchPreferences(),
            windowControllersManager: WindowControllersManagerMock(),
            duckAiStorageHandlerProvider: { _ in storage },
            availableModelsProvider: { models },
            newChatDefaults: newChatDefaults,
            defaultModelNudgeStore: DuckAiDefaultModelNudgeStore(keyValueStore: nudgeKeyValueStore),
            aiChatTabOpener: tabOpener,
            firePixel: { _ in }
        )
    }

    /// Sends chats on `modelId` from the page until the nudge is due for it.
    private func sendChatsUntilNudgeIsDue(on modelId: String, with provider: NewTabPageOmnibarConfigProvider, store: MockKeyValueStore) {
        while !DuckAiDefaultModelNudgeStore(keyValueStore: store).state.isDue(for: modelId) {
            provider.defaultModelNudgeInputShown(requestingWebView: nil)
            provider.modelPicked(modelId: modelId, previousModelId: nil)
            provider.defaultModelNudgeChatSubmitted(modelId: modelId)
            provider.defaultModelNudgeInputLeft()
        }
    }

    func testWhenNudgeIsDueAndModelIsPickedAgain_ThenUsageLimitsCarryTheNudge() throws {
        let store = MockKeyValueStore()
        let provider = try makeNudgeProvider(nudgeKeyValueStore: store, tabOpener: MockAIChatTabOpener())
        sendChatsUntilNudgeIsDue(on: "luna", with: provider, store: store)

        provider.defaultModelNudgeInputShown(requestingWebView: nil)
        XCTAssertNil(provider.usageLimits(), "Nothing picked yet, so the page is on the default")

        provider.modelPicked(modelId: "luna", previousModelId: "terra")
        XCTAssertEqual(provider.usageLimits(), .defaultModelNudge)
        XCTAssertEqual(DuckAiDefaultModelNudgeStore(keyValueStore: store).state.nudgesShown, 1)
    }

    func testWhenNudgeIsClosed_ThenItIsRecordedAndGone() throws {
        let store = MockKeyValueStore()
        let provider = try makeNudgeProvider(nudgeKeyValueStore: store, tabOpener: MockAIChatTabOpener())
        sendChatsUntilNudgeIsDue(on: "luna", with: provider, store: store)
        provider.defaultModelNudgeInputShown(requestingWebView: nil)
        provider.modelPicked(modelId: "luna", previousModelId: "terra")
        XCTAssertEqual(provider.usageLimits(), .defaultModelNudge)

        provider.dismissUsageLimits()

        XCTAssertNil(provider.usageLimits())
        XCTAssertEqual(DuckAiDefaultModelNudgeStore(keyValueStore: store).state.dismissals, 1)
    }

    func testWhenNudgeButtonIsClicked_ThenDefaultModelSettingsOpen() throws {
        let store = MockKeyValueStore()
        let tabOpener = MockAIChatTabOpener()
        let provider = try makeNudgeProvider(nudgeKeyValueStore: store, tabOpener: tabOpener)
        sendChatsUntilNudgeIsDue(on: "luna", with: provider, store: store)
        provider.defaultModelNudgeInputShown(requestingWebView: nil)
        provider.modelPicked(modelId: "luna", previousModelId: "terra")
        XCTAssertEqual(provider.usageLimits(), .defaultModelNudge)

        XCTAssertEqual(provider.selectUsageLimitsCta(modelId: nil), .handled)

        XCTAssertTrue(tabOpener.openAIChatTabCalled)
        XCTAssertTrue(DuckAiDefaultModelNudgeStore(keyValueStore: store).state.settingsOpened)
        XCTAssertNil(provider.usageLimits())
    }

    func testWhenNudgeFlagIsOff_ThenNudgeNeverShows() throws {
        let store = MockKeyValueStore()
        DuckAiDefaultModelNudgeStore(keyValueStore: store).recordSentChat(nonDefaultModelId: "luna")
        DuckAiDefaultModelNudgeStore(keyValueStore: store).recordSentChat(nonDefaultModelId: "luna")
        let provider = try makeNudgeProvider(nudgeKeyValueStore: store, tabOpener: MockAIChatTabOpener(), isNudgeOn: false)

        provider.defaultModelNudgeInputShown(requestingWebView: nil)
        provider.modelPicked(modelId: "luna", previousModelId: "terra")

        XCTAssertNil(provider.usageLimits())
        XCTAssertEqual(DuckAiDefaultModelNudgeStore(keyValueStore: store).state.nudgesShown, 0)
    }

    func testWhenPageLeavesDuckAiMode_ThenNudgeDoesNotShow() throws {
        let store = MockKeyValueStore()
        let provider = try makeNudgeProvider(nudgeKeyValueStore: store, tabOpener: MockAIChatTabOpener())
        sendChatsUntilNudgeIsDue(on: "luna", with: provider, store: store)

        provider.modelPicked(modelId: "luna", previousModelId: "terra")

        XCTAssertNil(provider.usageLimits())
    }
}
