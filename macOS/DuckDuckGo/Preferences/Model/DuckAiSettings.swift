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
        let alert = NSAlert.disableChatHistoryConfirmation()
        guard let window = NSApp.keyWindow else {
            return await alert.runModal() == .OK
        }
        return await alert.beginSheetModal(for: window) == .OK
    }
}
