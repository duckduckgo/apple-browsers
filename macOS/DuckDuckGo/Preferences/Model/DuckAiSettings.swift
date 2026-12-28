//
//  DuckAiSettings.swift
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
import AppKit
import Combine
import os.log
import Persistence
import Subscription

/// A Duck.ai setting kept in Duck.ai native storage, and the value Duck.ai shows while it is absent.
struct DuckAiSetting<Value: Codable> {
    let key: String
    let defaultValue: Value
}

extension DuckAiSetting<Bool> {
    static var followUpSuggestions: Self { .init(key: "duckaiReplySuggestionsEnabled", defaultValue: true) }
    static var approximateLocation: Self { .init(key: "duckaiApproxLocationPermitted", defaultValue: false) }
}

/// Duck.ai stores Chat History as the string "1" or "0", not as a Bool.
enum DuckAiChatHistoryState: String, Codable {
    case on = "1"
    case off = "0"
}

extension DuckAiSetting<DuckAiChatHistoryState> {
    static var chatHistory: Self { .init(key: "isRecentChatsOn", defaultValue: .on) }
}

extension DuckAiSetting<String?> {
    /// The model id new chats start on. Absent while the user keeps their plan's default.
    static var defaultCloudModel: Self { .init(key: DuckAiNativeStorageReservedEntryKeys.defaultDuckaiModel.rawValue, defaultValue: nil) }
}

extension DuckAiSetting<Bool?> {
    static var voiceModeConsent: Self { .init(key: "hasVoiceModeConsent", defaultValue: nil) }
    static var dictationConsent: Self { .init(key: "hasDictationConsent", defaultValue: nil) }
}

/// Duck.ai's voice ids.
enum DuckAiVoice: String, Codable, CaseIterable {
    case voice1 = "voice-1"
    case voice2 = "voice-2"
    case voice3 = "voice-3"
    case voice4 = "voice-4"

    var title: String {
        switch self {
        case .voice1: UserText.aiChatVoice1
        case .voice2: UserText.aiChatVoice2
        case .voice3: UserText.aiChatVoice3
        case .voice4: UserText.aiChatVoice4
        }
    }

    var previewURL: URL? {
        Bundle.main.url(forResource: "duckai-\(rawValue)-preview", withExtension: "mp3")
    }
}

extension DuckAiSetting<DuckAiVoice> {
    static var voice: Self { .init(key: "duckaiVoicePreference", defaultValue: .voice1) }
}

/// Reads and writes Duck.ai settings in Duck.ai native storage. Its entries mirror Duck.ai's
/// `localStorage`, so each value is stored as a JSON-encoded string.
struct DuckAiSettingsStore {
    let storage: DuckAiNativeStorageHandling?
    /// Duck.ai stops using native storage as soon as its flag turns off, even though the handler outlives it.
    let isNativeStorageEnabled: () -> Bool

    var isAvailable: Bool {
        guard let storage, isNativeStorageEnabled() else { return false }
        // Until the web's one-time entries migration runs, it replaces every entry, so a native write would be lost.
        guard storage.setupSucceeded != false else { return false }
        return (try? storage.isMigrationDone(key: DuckAiMigrationKey.entries)) == true
    }

    /// The stored value, or the setting's default when it is absent, null or unreadable.
    func value<Value>(of setting: DuckAiSetting<Value>) -> Value {
        guard let json = (try? storage?.getEntry(key: setting.key)) as? String,
              let value = try? JSONDecoder().decode(Value.self, from: Data(json.utf8)) else {
            return setting.defaultValue
        }
        return value
    }

    /// Returns whether the value was stored. Nothing is written while storage is unavailable.
    @discardableResult
    func set<Value>(_ value: Value, for setting: DuckAiSetting<Value>) -> Bool {
        do {
            guard isAvailable, let storage, let json = String(bytes: try JSONEncoder().encode(value), encoding: .utf8) else { return false }
            try storage.putEntry(key: setting.key, value: json)
            return true
        } catch {
            Logger.aiChat.error("Failed to write Duck.ai setting \(setting.key, privacy: .public): \(error.localizedDescription)")
            return false
        }
    }

    /// Returns the entry to absent. Nothing is deleted while storage is unavailable.
    func remove<Value>(_ setting: DuckAiSetting<Value>) {
        do {
            guard isAvailable, let storage else { return }
            try storage.deleteEntry(key: setting.key)
        } catch {
            Logger.aiChat.error("Failed to delete Duck.ai setting \(setting.key, privacy: .public): \(error.localizedDescription)")
        }
    }
}

/// The Duck.ai settings rows in Settings > AI Features.
final class DuckAiSettingsModel: ObservableObject {

    @Published private(set) var isAvailable = false
    @Published private(set) var isFollowUpSuggestionsOn = DuckAiSetting.followUpSuggestions.defaultValue
    @Published private(set) var isChatHistoryOn = DuckAiSetting.chatHistory.defaultValue == .on
    @Published private(set) var isApproximateLocationOn = DuckAiSetting.approximateLocation.defaultValue
    /// nil until the user has answered voice consent in Duck.ai, which hides the voice rows.
    @Published private(set) var voiceModeConsent = DuckAiSetting.voiceModeConsent.defaultValue
    @Published private(set) var voice = DuckAiSetting.voice.defaultValue
    /// nil until the user has answered dictation consent in Duck.ai, which hides the dictation row.
    @Published private(set) var dictationConsent = DuckAiSetting.dictationConsent.defaultValue

    /// An absent consent means either "never answered" or "turned back on here", so native remembers the former.
    private static let hadVoiceConsentKey = "aichat.duckai-settings.had-voice-consent"
    private static let hadDictationConsentKey = "aichat.duckai-settings.had-dictation-consent"

    private let store: DuckAiSettingsStore
    private let keyValueStore: ThrowingKeyValueStoring
    private let deleteAllChats: @MainActor () async -> Void
    private let confirmDisableChatHistory: @MainActor () async -> Bool

    init(store: DuckAiSettingsStore,
         deleteAllChats: @escaping @MainActor () async -> Void,
         keyValueStore: ThrowingKeyValueStoring = UserDefaults.standard,
         confirmDisableChatHistory: @escaping @MainActor () async -> Bool = DuckAiSettingsModel.presentDisableChatHistoryAlert) {
        self.store = store
        self.deleteAllChats = deleteAllChats
        self.keyValueStore = keyValueStore
        self.confirmDisableChatHistory = confirmDisableChatHistory
    }

    /// Duck.ai's import writes into Chat History, so the row has no use while it is off.
    var showsImportChats: Bool { isChatHistoryOn }

    /// Called each time the page appears, so a change made in Duck.ai shows there.
    func reload() {
        isAvailable = store.isAvailable
        isFollowUpSuggestionsOn = store.value(of: .followUpSuggestions)
        isChatHistoryOn = store.value(of: .chatHistory) == .on
        isApproximateLocationOn = store.value(of: .approximateLocation)
        voiceModeConsent = readConsent(.voiceModeConsent, hadKey: Self.hadVoiceConsentKey)
        dictationConsent = readConsent(.dictationConsent, hadKey: Self.hadDictationConsentKey)
        voice = store.value(of: .voice)
    }

    func setFollowUpSuggestionsOn(_ isOn: Bool) {
        store.set(isOn, for: .followUpSuggestions)
        reload()
    }

    func setApproximateLocationOn(_ isOn: Bool) {
        store.set(isOn, for: .approximateLocation)
        reload()
    }

    private func readConsent(_ setting: DuckAiSetting<Bool?>, hadKey: String) -> Bool? {
        if let consent = store.value(of: setting) {
            try? keyValueStore.set(true, forKey: hadKey)
            return consent
        }
        return (try? keyValueStore.object(forKey: hadKey)) as? Bool == true ? true : nil
    }

    /// Native never writes true: turning voice on deletes the entry, and Duck.ai asks for consent again
    /// when the user next starts a voice chat.
    func setVoiceModeOn(_ isOn: Bool) {
        if isOn {
            store.remove(.voiceModeConsent)
        } else {
            store.set(false, for: .voiceModeConsent)
        }
        reload()
    }

    /// Same as voice: native never writes true, and Duck.ai asks for consent again.
    func setDictationOn(_ isOn: Bool) {
        if isOn {
            store.remove(.dictationConsent)
        } else {
            store.set(false, for: .dictationConsent)
        }
        reload()
    }

    func setVoice(_ voice: DuckAiVoice) {
        store.set(voice, for: .voice)
        reload()
    }

    /// Turning Chat History off deletes every Duck.ai chat, pinned ones included, so it asks first.
    @MainActor
    func setChatHistoryOn(_ isOn: Bool) async {
        if !isOn {
            guard await confirmDisableChatHistory() else { return }
        }
        // Chats are deleted only once Off is stored, which fails if storage became unavailable during the alert.
        let stored = store.set(isOn ? .on : .off, for: .chatHistory)
        reload()
        if stored && !isOn {
            await deleteAllChats()
        }
    }

    @MainActor
    static func presentDisableChatHistoryAlert() async -> Bool {
        var isConfirmed = false
        var dialog = DisableChatHistoryDialog()
        dialog.confirmed = { isConfirmed = true }
        await withCheckedContinuation { continuation in
            dialog.show(in: NSApp.keyWindow) { continuation.resume() }
        }
        return isConfirmed
    }
}

/// The Default Cloud Model pop-up for one plan, grouped like Duck.ai's model picker.
struct DuckAiCloudModelMenu: Hashable {

    struct Item: Hashable {
        let id: String
        let name: String
        let isEnabled: Bool
    }

    /// Labelled models, then the plan's other models, then the models above the plan, disabled. No group is empty.
    let groups: [[Item]]
    /// What new chats start on while the user has no pick.
    let planDefaultId: String

    /// `nil` when the plan can use none of the models, or the response was made for another plan.
    init?(response: AIChatModelsResponse, userTier: AIChatUserTier) {
        // A failed subscription or token lookup can pair a plan with another plan's response, and so with its default.
        let responseIsPaid = response.models.contains { $0.entityHasAccess && !$0.accessTier.contains(AIChatUserTier.free.rawValue) }
        guard responseIsPaid == (userTier != .free) else { return nil }
        let models = response.models.map { AIChatModel(remoteModel: $0, userTier: userTier) }
        guard let planDefault = AIChatNewChatDefaultResolver.resolve([.init(response.newChatDefault, origin: .server)],
                                                                     models: models,
                                                                     userTier: userTier) else { return nil }
        let (accessible, aboveThePlan) = AIChatModelSectionBuilder.groupByAccess(models: models)
        let (labelled, other) = AIChatModelSectionBuilder.groupByRecommendationLabel(models: accessible)
        let item = { (model: AIChatModel, isEnabled: Bool) in Item(id: model.id, name: model.name, isEnabled: isEnabled) }
        groups = [labelled.map { item($0, true) }, other.map { item($0, true) }, aboveThePlan.map { item($0.model, false) }]
            .filter { !$0.isEmpty }
        planDefaultId = planDefault.modelId
    }

    func isEnabled(_ modelId: String) -> Bool {
        groups.joined().contains { $0.id == modelId && $0.isEnabled }
    }
}

/// The Default Cloud Model row in Settings > AI Features.
@MainActor
final class DuckAiDefaultCloudModel: ObservableObject {

    /// `nil` until the models load, and when they fail to: the row is hidden then.
    @Published private(set) var menu: DuckAiCloudModelMenu?
    /// The user's pick, or the plan default when there is none or the plan can't use it.
    @Published private(set) var selectedModelId: String?

    private let store: DuckAiSettingsStore
    private let modelsProvider: AIChatModelsProviding
    private let userTier: () async -> AIChatUserTier

    init(store: DuckAiSettingsStore, modelsProvider: AIChatModelsProviding, userTier: @escaping () async -> AIChatUserTier) {
        self.store = store
        self.modelsProvider = modelsProvider
        self.userTier = userTier
    }

    convenience init(store: DuckAiSettingsStore, subscriptionManager: any SubscriptionManager) {
        self.init(store: store,
                  modelsProvider: AIChatModelsService(baseURL: AIChatModelsService.baseURL(forChatURL: AIChatRemoteSettings().aiChatURL),
                                                      accessTokenProvider: subscriptionManager),
                  userTier: { await Self.userTier(subscriptionManager) })
    }

    /// Called each time the page appears, since the plan, the models and the pick in Duck.ai may have changed.
    func refresh() async {
        let userTier = await userTier()
        let menu: DuckAiCloudModelMenu?
        do {
            menu = DuckAiCloudModelMenu(response: try await modelsProvider.fetchModels(), userTier: userTier)
        } catch {
            Logger.aiChat.error("Failed to fetch Duck.ai models for Settings: \(error.localizedDescription)")
            menu = nil
        }
        guard !Task.isCancelled else { return }
        self.menu = menu
        reloadSelection()
    }

    /// Duck.ai web keeps no pick while it equals the plan default, so neither does native.
    func select(_ modelId: String) {
        guard let menu, menu.isEnabled(modelId) else { return }
        if modelId == menu.planDefaultId {
            store.remove(.defaultCloudModel)
        } else {
            store.set(modelId, for: .defaultCloudModel)
        }
        reloadSelection()
    }

    private func reloadSelection() {
        guard let menu else {
            selectedModelId = nil
            return
        }
        let pick = store.value(of: .defaultCloudModel)
        selectedModelId = pick.flatMap { menu.isEnabled($0) ? $0 : nil } ?? menu.planDefaultId
    }

    /// A subscriber has an active subscription with a Duck.ai plan; anyone else gets the free plan.
    static func userTier(_ subscriptionManager: any SubscriptionManager) async -> AIChatUserTier {
        guard let subscription = try? await subscriptionManager.getSubscription(), subscription.isActive else { return .free }
        switch subscription.tier {
        case .plus: return .plus
        case .pro: return .pro
        case .none: return .free
        }
    }
}
