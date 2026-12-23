//
//  DuckAiSettingsTests.swift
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

import AIChat
import DuckAiDataStore
import Foundation
@_spi(Testing) import Persistence
@_spi(Testing) import SharedTestUtilities
@_spi(Testing) @testable import Subscription
import Testing
@testable import DuckDuckGo_Privacy_Browser

@MainActor
@Suite("Duck.ai settings in AI Features")
final class DuckAiSettingsTests {

    private let storage = WriteFailingStorage()
    private var isNativeStorageEnabled = true
    private var alertAnswers: [Bool] = []
    private var alertCount = 0
    private let keyValueStore = InMemoryThrowingKeyValueStore()
    private var didDeleteAllChats = false

    private func makeModel(storage: DuckAiNativeStorageHandling?) -> DuckAiSettingsModel {
        try? storage?.markMigrationDone(key: DuckAiMigrationKey.entries)
        let model = DuckAiSettingsModel(store: DuckAiSettingsStore(storage: storage,
                                                                   isNativeStorageEnabled: { [unowned self] in isNativeStorageEnabled }),
                                        deleteAllChats: { [unowned self] in didDeleteAllChats = true },
                                        keyValueStore: keyValueStore,
                                        confirmDisableChatHistory: { [unowned self] in
            alertCount += 1
            return alertAnswers.removeFirst()
        })
        model.reload()
        return model
    }

    @available(iOS 16, macOS 13, *)
    @Test("Absent settings show Duck.ai's defaults and are not written", .timeLimit(.minutes(1)))
    func absentSettingsShowDefaults() throws {
        let model = makeModel(storage: storage)

        #expect(model.isAvailable)
        #expect(model.isFollowUpSuggestionsOn)
        #expect(model.isChatHistoryOn)
        #expect(!model.isApproximateLocationOn)
        #expect(try storage.getAllEntries().isEmpty)
    }

    @available(iOS 16, macOS 13, *)
    @Test("Stored JSON values are shown, and null or unreadable ones fall back to the default", .timeLimit(.minutes(1)))
    func storedValuesAreShown() throws {
        try storage.putEntry(key: "duckaiReplySuggestionsEnabled", value: "false")
        try storage.putEntry(key: "isRecentChatsOn", value: "not json")
        try storage.putEntry(key: "duckaiApproxLocationPermitted", value: "null")

        let model = makeModel(storage: storage)

        #expect(!model.isFollowUpSuggestionsOn)
        #expect(model.isChatHistoryOn)
        #expect(!model.isApproximateLocationOn)
    }

    @available(iOS 16, macOS 13, *)
    @Test("A change made in Duck.ai shows the next time the page appears", .timeLimit(.minutes(1)))
    func reloadPicksUpDuckAiChanges() throws {
        let model = makeModel(storage: storage)
        try storage.putEntry(key: "duckaiApproxLocationPermitted", value: "true")

        model.reload()

        #expect(model.isApproximateLocationOn)
    }

    @available(iOS 16, macOS 13, *)
    @Test("Changing a row writes only that setting, JSON-encoded", .timeLimit(.minutes(1)))
    func changesAreWrittenAsJSON() throws {
        let model = makeModel(storage: storage)

        model.setFollowUpSuggestionsOn(false)
        model.setApproximateLocationOn(true)

        #expect(!model.isFollowUpSuggestionsOn)
        #expect(model.isApproximateLocationOn)
        #expect(try storage.getAllEntries() as? [String: String] == [
            "duckaiReplySuggestionsEnabled": "false",
            "duckaiApproxLocationPermitted": "true"
        ])
    }

    @available(iOS 16, macOS 13, *)
    @Test("Without native storage the rows are hidden", .timeLimit(.minutes(1)))
    func unavailableStorageHidesRows() {
        let model = makeModel(storage: nil)

        #expect(!model.isAvailable)
    }

    @available(iOS 16, macOS 13, *)
    @Test("Before the web's entries migration the rows are hidden and nothing is written", .timeLimit(.minutes(1)))
    func rowsHiddenUntilEntriesMigrationDone() throws {
        let model = DuckAiSettingsModel(store: DuckAiSettingsStore(storage: storage, isNativeStorageEnabled: { true }),
                                        deleteAllChats: {},
                                        keyValueStore: keyValueStore)
        model.reload()
        model.setApproximateLocationOn(true)

        #expect(!model.isAvailable)
        #expect(try storage.getAllEntries().isEmpty)

        try storage.markMigrationDone(key: DuckAiMigrationKey.entries)
        model.reload()
        #expect(model.isAvailable)
    }

    @available(iOS 16, macOS 13, *)
    @Test("Turning native storage off while the app runs hides the rows on the next appearance", .timeLimit(.minutes(1)))
    func storageFlagTurningOffHidesRows() {
        let model = makeModel(storage: storage)
        #expect(model.isAvailable)

        isNativeStorageEnabled = false
        model.reload()
        #expect(!model.isAvailable)

        isNativeStorageEnabled = true
        model.reload()
        #expect(model.isAvailable)
    }

    @available(iOS 16, macOS 13, *)
    @Test("If native storage turns off while the page is open, a change is not written and the rows hide", .timeLimit(.minutes(1)))
    func storageTurningOffWhilePageOpenWritesNothing() throws {
        let model = makeModel(storage: storage)
        isNativeStorageEnabled = false

        model.setFollowUpSuggestionsOn(false)
        model.setApproximateLocationOn(true)

        #expect(try storage.getAllEntries().isEmpty)
        #expect(!model.isAvailable)
    }

    @available(iOS 16, macOS 13, *)
    @Test("If native storage turns off while the alert is up, Disable deletes nothing", .timeLimit(.minutes(1)))
    func storageTurningOffDuringAlertDeletesNothing() async throws {
        let model = makeModel(storage: storage)
        alertAnswers = [true]
        isNativeStorageEnabled = false

        await model.setChatHistoryOn(false)

        #expect(try storage.getEntry(key: "isRecentChatsOn") == nil)
        #expect(!didDeleteAllChats)
    }

    @available(iOS 16, macOS 13, *)
    @Test("If Off can't be stored, Chat History stays on and no chats are deleted", .timeLimit(.minutes(1)))
    func failedWriteDeletesNothing() async {
        let model = makeModel(storage: storage)
        alertAnswers = [true]
        storage.failsWrites = true

        await model.setChatHistoryOn(false)

        #expect(model.isChatHistoryOn)
        #expect(!didDeleteAllChats)
    }

    @available(iOS 16, macOS 13, *)
    @Test("Cancelling the Chat History alert keeps it on and deletes nothing", .timeLimit(.minutes(1)))
    func cancellingChatHistoryAlertKeepsItOn() async throws {
        let model = makeModel(storage: storage)
        alertAnswers = [false]

        await model.setChatHistoryOn(false)

        #expect(alertCount == 1)
        #expect(model.isChatHistoryOn)
        #expect(try storage.getEntry(key: "isRecentChatsOn") == nil)
        #expect(!didDeleteAllChats)
    }

    @available(iOS 16, macOS 13, *)
    @Test("Disabling Chat History turns it off and deletes all chats", .timeLimit(.minutes(1)))
    func disablingChatHistoryDeletesChats() async throws {
        let model = makeModel(storage: storage)
        alertAnswers = [true]

        await model.setChatHistoryOn(false)

        #expect(!model.isChatHistoryOn)
        #expect(try storage.getEntry(key: "isRecentChatsOn") as? String == #""0""#)
        #expect(didDeleteAllChats)
    }

    @available(iOS 16, macOS 13, *)
    @Test("Turning Chat History back on needs no alert", .timeLimit(.minutes(1)))
    func enablingChatHistoryNeedsNoAlert() async throws {
        try storage.putEntry(key: "isRecentChatsOn", value: #""0""#)
        let model = makeModel(storage: storage)
        #expect(!model.isChatHistoryOn)

        await model.setChatHistoryOn(true)

        #expect(alertCount == 0)
        #expect(model.isChatHistoryOn)
        #expect(try storage.getEntry(key: "isRecentChatsOn") as? String == #""1""#)
    }

    enum ConsentRow: CaseIterable {
        case voice
        case dictation

        var key: String {
            switch self {
            case .voice: "hasVoiceModeConsent"
            case .dictation: "hasDictationConsent"
            }
        }

        @MainActor
        func consent(in model: DuckAiSettingsModel) -> Bool? {
            switch self {
            case .voice: model.voiceModeConsent
            case .dictation: model.dictationConsent
            }
        }

        @MainActor
        func setOn(_ isOn: Bool, in model: DuckAiSettingsModel) {
            switch self {
            case .voice: model.setVoiceModeOn(isOn)
            case .dictation: model.setDictationOn(isOn)
            }
        }
    }

    @available(iOS 16, macOS 13, *)
    @Test("Import Chats shows while Chat History is on and hides when it is off", .timeLimit(.minutes(1)))
    func importChatsFollowsChatHistory() async throws {
        let model = makeModel(storage: storage)
        #expect(model.showsImportChats)

        alertAnswers = [true]
        await model.setChatHistoryOn(false)
        #expect(!model.showsImportChats)

        await model.setChatHistoryOn(true)
        #expect(model.showsImportChats)
    }

    @available(iOS 16, macOS 13, *)
    @Test("Consent is nil when absent or null, and the stored Bool otherwise",
          .timeLimit(.minutes(1)),
          arguments: ConsentRow.allCases, [(String?.none, Bool?.none), ("null", nil), ("false", false), ("true", true)])
    func consentIsRead(row: ConsentRow, value: (stored: String?, expected: Bool?)) throws {
        if let stored = value.stored {
            try storage.putEntry(key: row.key, value: stored)
        }

        let model = makeModel(storage: storage)

        #expect(row.consent(in: model) == value.expected)
    }

    @available(iOS 16, macOS 13, *)
    @Test("Unchecking a consent row writes false", .timeLimit(.minutes(1)), arguments: ConsentRow.allCases)
    func uncheckingConsentWritesFalse(row: ConsentRow) throws {
        try storage.putEntry(key: row.key, value: "true")
        let model = makeModel(storage: storage)

        row.setOn(false, in: model)

        #expect(row.consent(in: model) == false)
        #expect(try storage.getEntry(key: row.key) as? String == "false")
    }

    @available(iOS 16, macOS 13, *)
    @Test("Once a consent value was read, an absent one shows the row checked, also after a relaunch",
          .timeLimit(.minutes(1)),
          arguments: ConsentRow.allCases, ["true", "false"])
    func absentConsentAfterAnAnswerShowsChecked(row: ConsentRow, stored: String) throws {
        try storage.putEntry(key: row.key, value: stored)
        _ = makeModel(storage: storage)
        try storage.deleteEntry(key: row.key)

        let model = makeModel(storage: storage)

        #expect(row.consent(in: model) == true)
    }

    @available(iOS 16, macOS 13, *)
    @Test("Checking a consent row again deletes the entry and leaves it checked", .timeLimit(.minutes(1)), arguments: ConsentRow.allCases)
    func checkingConsentDeletesEntry(row: ConsentRow) throws {
        try storage.putEntry(key: row.key, value: "false")
        let model = makeModel(storage: storage)

        row.setOn(true, in: model)

        #expect(row.consent(in: model) == true)
        #expect(try storage.getEntry(key: row.key) == nil)
    }

    @available(iOS 16, macOS 13, *)
    @Test("If native storage turns off while the page is open, checking a consent row deletes nothing", .timeLimit(.minutes(1)), arguments: ConsentRow.allCases)
    func checkingConsentWithStorageOffDeletesNothing(row: ConsentRow) throws {
        try storage.putEntry(key: row.key, value: "false")
        let model = makeModel(storage: storage)
        isNativeStorageEnabled = false

        row.setOn(true, in: model)

        #expect(try storage.getEntry(key: row.key) as? String == "false")
    }

    @available(iOS 16, macOS 13, *)
    @Test("Absent voice shows voice-1 and is not written", .timeLimit(.minutes(1)))
    func absentVoiceShowsDefault() throws {
        let model = makeModel(storage: storage)

        #expect(model.voice == .voice1)
        #expect(try storage.getEntry(key: "duckaiVoicePreference") == nil)
    }

    @available(iOS 16, macOS 13, *)
    @Test("A stored voice id is shown, and an unknown or non-JSON one falls back to voice-1",
          .timeLimit(.minutes(1)),
          arguments: [(#""voice-3""#, DuckAiVoice.voice3), (#""voice-9""#, .voice1), ("voice-2", .voice1)])
    func storedVoiceIsRead(stored: String, expected: DuckAiVoice) throws {
        try storage.putEntry(key: "duckaiVoicePreference", value: stored)

        let model = makeModel(storage: storage)

        #expect(model.voice == expected)
    }

    @available(iOS 16, macOS 13, *)
    @Test("Choosing a voice writes its id as a JSON string", .timeLimit(.minutes(1)))
    func choosingVoiceWritesJSONString() throws {
        let model = makeModel(storage: storage)

        model.setVoice(.voice2)

        #expect(model.voice == .voice2)
        #expect(try storage.getEntry(key: "duckaiVoicePreference") as? String == #""voice-2""#)
    }

    @available(iOS 16, macOS 13, *)
    @Test("Every voice has a bundled preview clip", .timeLimit(.minutes(1)), arguments: DuckAiVoice.allCases)
    func everyVoiceHasPreview(voice: DuckAiVoice) {
        #expect(voice.previewURL != nil)
    }
}

/// In-memory Duck.ai storage whose entry writes can be made to fail.
private final class WriteFailingStorage: DuckAiNativeStorageHandling {
    struct WriteFailed: Error {}

    var failsWrites = false
    private let backing: DuckAiNativeStorageHandling = try! DuckAiNativeStorageHandler(.memory())

    func putEntry(key: String, value: Any) throws {
        if failsWrites { throw WriteFailed() }
        try backing.putEntry(key: key, value: value)
    }
    func getEntry(key: String) throws -> Any? { try backing.getEntry(key: key) }
    func getAllEntries() throws -> [String: Any] { try backing.getAllEntries() }
    func deleteEntry(key: String) throws { try backing.deleteEntry(key: key) }
    func deleteAllEntries() throws { try backing.deleteAllEntries() }
    func replaceAllEntries(_ entries: [String: Any]) throws { try backing.replaceAllEntries(entries) }
    func putChat(chatId: String, data: Data) throws { try backing.putChat(chatId: chatId, data: data) }
    func putChats(_ chats: [DuckAiChatRecord]) throws { try backing.putChats(chats) }
    func getChat(chatId: String) throws -> DuckAiChatRecord? { try backing.getChat(chatId: chatId) }
    func getAllChats() throws -> [DuckAiChatRecord] { try backing.getAllChats() }
    func deleteChat(chatId: String) throws { try backing.deleteChat(chatId: chatId) }
    func deleteAllChats() throws { try backing.deleteAllChats() }
    func putFile(uuid: String, chatId: String, data: Data) throws { try backing.putFile(uuid: uuid, chatId: chatId, data: data) }
    func getFile(uuid: String) throws -> DuckAiFileContent? { try backing.getFile(uuid: uuid) }
    func listFiles() throws -> [DuckAiFileMetadata] { try backing.listFiles() }
    func deleteFile(uuid: String) throws { try backing.deleteFile(uuid: uuid) }
    func deleteFiles(chatId: String) throws { try backing.deleteFiles(chatId: chatId) }
    func deleteAllFiles() throws { try backing.deleteAllFiles() }
    func isMigrationDone() throws -> Bool { try backing.isMigrationDone() }
    func isMigrationDone(key: String) throws -> Bool { try backing.isMigrationDone(key: key) }
    func markMigrationDone(key: String) throws { try backing.markMigrationDone(key: key) }
}

@MainActor
@Suite("Default Cloud Model in AI Features")
final class DuckAiDefaultCloudModelTests {

    private let storage: DuckAiNativeStorageHandling = try! DuckAiNativeStorageHandler(.memory())
    private let modelsService = StubModelsService()

    init() throws {
        try storage.markMigrationDone(key: DuckAiMigrationKey.entries)
    }

    private static let models: [AIChatRemoteModel] = [
        model("gpt-6.1-terra", "GPT-6.1 Terra", tiers: ["plus", "pro"]),
        model("gpt-6-luna", "GPT-6 Luna", tiers: ["free", "plus", "pro"], label: .everydayUse),
        model("gpt-6.2-sol", "GPT-6.2 Sol", tiers: ["pro"]),
        model("claude-haiku-5-5", "Claude Haiku 5.5", tiers: ["free", "plus", "pro"], label: .usesLimitsFaster),
        model("mistral-small-2603", "Mistral Small 4", tiers: ["free", "plus", "pro"]),
        model("internal-only", "Internal", tiers: ["internal"])
    ]

    private static func model(_ id: String, _ name: String, tiers: [String], label: AIChatModelLabel? = nil) -> AIChatRemoteModel {
        AIChatRemoteModel(id: id, name: name, provider: "openai", entityHasAccess: true, supportsImageUpload: false,
                          supportedTools: [], accessTier: tiers, label: label)
    }

    /// The response Duck.ai sends for `responseTier`: it grants only the models of that plan.
    private func makeModel(tier: AIChatUserTier, planDefault: String, responseTier: AIChatUserTier? = nil) async -> DuckAiDefaultCloudModel {
        let responseTier = responseTier ?? tier
        let models = Self.models.map {
            AIChatRemoteModel(id: $0.id, name: $0.name, provider: $0.provider, entityHasAccess: $0.accessTier.contains(responseTier.rawValue),
                              supportsImageUpload: false, supportedTools: [], accessTier: $0.accessTier, label: $0.label)
        }
        modelsService.response = AIChatModelsResponse(models: models, newChatDefault: .model(id: planDefault, reasoningEffort: nil))
        let model = DuckAiDefaultCloudModel(store: DuckAiSettingsStore(storage: storage, isNativeStorageEnabled: { true }), modelsProvider: modelsService, userTier: { tier })
        await model.refresh()
        return model
    }

    private func groups(_ model: DuckAiDefaultCloudModel) -> [[String]] {
        model.menu?.groups.map { $0.map { $0.isEnabled ? $0.id : "(\($0.id))" } } ?? []
    }

    @available(iOS 16, macOS 13, *)
    @Test("Free plan: labelled models, then the other free ones, then Plus and Pro models disabled", .timeLimit(.minutes(1)))
    func freePlan() async throws {
        let model = await makeModel(tier: .free, planDefault: "gpt-6-luna")

        #expect(groups(model) == [["gpt-6-luna", "claude-haiku-5-5"], ["mistral-small-2603"], ["(gpt-6.1-terra)", "(gpt-6.2-sol)"]])
        #expect(model.selectedModelId == "gpt-6-luna")
        #expect(try storage.getAllEntries().isEmpty)
    }

    @available(iOS 16, macOS 13, *)
    @Test("Plus plan: Plus models enabled, Pro models disabled, Plus default shown", .timeLimit(.minutes(1)))
    func plusPlan() async {
        let model = await makeModel(tier: .plus, planDefault: "gpt-6.1-terra")

        #expect(groups(model) == [["gpt-6-luna", "claude-haiku-5-5"], ["gpt-6.1-terra", "mistral-small-2603"], ["(gpt-6.2-sol)"]])
        #expect(model.selectedModelId == "gpt-6.1-terra")
    }

    @available(iOS 16, macOS 13, *)
    @Test("Pro plan: every public model enabled", .timeLimit(.minutes(1)))
    func proPlan() async {
        let model = await makeModel(tier: .pro, planDefault: "gpt-6.1-terra")

        #expect(groups(model) == [["gpt-6-luna", "claude-haiku-5-5"], ["gpt-6.1-terra", "gpt-6.2-sol", "mistral-small-2603"]])
    }

    @available(iOS 16, macOS 13, *)
    @Test("The stored pick is shown, unless the plan can't use it", .timeLimit(.minutes(1)))
    func storedPick() async throws {
        try storage.putEntry(key: "defaultDuckaiModel", value: #""gpt-6.2-sol""#)

        #expect(await makeModel(tier: .pro, planDefault: "gpt-6.1-terra").selectedModelId == "gpt-6.2-sol")
        #expect(await makeModel(tier: .free, planDefault: "gpt-6-luna").selectedModelId == "gpt-6-luna")
    }

    @available(iOS 16, macOS 13, *)
    @Test("Picking a model stores it JSON-encoded; picking the plan default removes the pick", .timeLimit(.minutes(1)))
    func picking() async throws {
        let model = await makeModel(tier: .free, planDefault: "gpt-6-luna")

        model.select("mistral-small-2603")
        #expect(model.selectedModelId == "mistral-small-2603")
        #expect(try storage.getEntry(key: "defaultDuckaiModel") as? String == #""mistral-small-2603""#)

        model.select("gpt-6-luna")
        #expect(model.selectedModelId == "gpt-6-luna")
        #expect(try storage.getEntry(key: "defaultDuckaiModel") == nil)
    }

    @available(iOS 16, macOS 13, *)
    @Test("A model above the plan can't be picked", .timeLimit(.minutes(1)))
    func pickingAboveThePlan() async throws {
        let model = await makeModel(tier: .free, planDefault: "gpt-6-luna")

        model.select("gpt-6.2-sol")

        #expect(model.selectedModelId == "gpt-6-luna")
        #expect(try storage.getAllEntries().isEmpty)
    }

    @available(iOS 16, macOS 13, *)
    @Test("A pick made in Duck.ai shows the next time the page appears", .timeLimit(.minutes(1)))
    func refreshPicksUpDuckAiPick() async throws {
        let model = await makeModel(tier: .free, planDefault: "gpt-6-luna")
        try storage.putEntry(key: "defaultDuckaiModel", value: #""claude-haiku-5-5""#)

        await model.refresh()

        #expect(model.selectedModelId == "claude-haiku-5-5")
    }

    @available(iOS 16, macOS 13, *)
    @Test("The row is hidden while the models endpoint fails, and comes back when it answers", .timeLimit(.minutes(1)))
    func modelsEndpointFailing() async throws {
        let model = await makeModel(tier: .free, planDefault: "gpt-6-luna")
        modelsService.error = URLError(.notConnectedToInternet)

        await model.refresh()
        #expect(model.menu == nil)
        #expect(model.selectedModelId == nil)
        model.select("mistral-small-2603")
        #expect(try storage.getAllEntries().isEmpty)

        modelsService.error = nil
        await model.refresh()
        #expect(model.selectedModelId == "gpt-6-luna")
    }

    @available(iOS 16, macOS 13, *)
    @Test("A subscriber's row stays hidden while the models response is anonymous, keeping their pick", .timeLimit(.minutes(1)))
    func subscriberWithAnonymousResponse() async throws {
        try storage.putEntry(key: "defaultDuckaiModel", value: #""gpt-6-luna""#)

        let model = await makeModel(tier: .plus, planDefault: "gpt-6-luna", responseTier: .free)

        #expect(model.menu == nil)
        model.select("gpt-6-luna")
        #expect(try storage.getEntry(key: "defaultDuckaiModel") as? String == #""gpt-6-luna""#)
    }

    @available(iOS 16, macOS 13, *)
    @Test("The row stays hidden while a subscriber's lookup fails but the models response is theirs, keeping their pick", .timeLimit(.minutes(1)))
    func failedSubscriptionLookupWithPaidResponse() async throws {
        try storage.putEntry(key: "defaultDuckaiModel", value: #""mistral-small-2603""#)

        let model = await makeModel(tier: .free, planDefault: "gpt-6.1-terra", responseTier: .plus)

        #expect(model.menu == nil)
        model.select("gpt-6-luna")
        #expect(try storage.getEntry(key: "defaultDuckaiModel") as? String == #""mistral-small-2603""#)
    }

    @available(iOS 16, macOS 13, *)
    @Test("Only an active subscription with a Duck.ai plan counts as a subscriber", .timeLimit(.minutes(1)))
    func userTierFromSubscription() async {
        let subscriptionManager = SubscriptionManagerMock()
        func tier(_ tier: TierName?, status: DuckDuckGoSubscription.Status) async -> AIChatUserTier {
            subscriptionManager.resultSubscription = .success(DuckDuckGoSubscription(
                productId: "test", name: "test", billingPeriod: .yearly, startedAt: Date(),
                expiresOrRenewsAt: Date().addingTimeInterval(86400), platform: .stripe, status: status,
                activeOffers: [], tier: tier, availableChanges: nil, pendingPlans: nil, planCountry: nil))
            return await DuckAiDefaultCloudModel.userTier(subscriptionManager)
        }

        #expect(await tier(.plus, status: .autoRenewable) == .plus)
        #expect(await tier(.pro, status: .autoRenewable) == .pro)
        #expect(await tier(.pro, status: .expired) == .free)
        #expect(await tier(nil, status: .autoRenewable) == .free)
        subscriptionManager.resultSubscription = .failure(URLError(.notConnectedToInternet))
        #expect(await DuckAiDefaultCloudModel.userTier(subscriptionManager) == .free)
    }
}

@MainActor
private final class StubModelsService: AIChatModelsProviding {
    var response = AIChatModelsResponse(models: [])
    var error: Error?

    func fetchModels() async throws -> AIChatModelsResponse {
        if let error { throw error }
        return response
    }
}
