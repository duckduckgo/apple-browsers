//
//  MockSERPSettingsProvider.swift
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
import UserScript
import AIChat
import Common
@_spi(Testing) import Persistence
@testable import SERPSettings

final class MockSERPSettingsProvider: SERPSettingsProviding {

    // Configurable mock properties
    var mockIsAIChatEnabled: Bool = false

    // Required protocol properties
    var keyValueStore: ThrowingKeyValueStoring?
    var eventMapper: EventMapping<SERPSettingsError>?
    var wasStoreSettingsCalled: Bool = false

#if os(iOS)
    var aiChatProvider: AIChatSettingsProvider
#endif
#if os(macOS)
    var aiChatPreferencesStorage: AIChatPreferencesStorage
#endif

    init(keyValueStore: ThrowingKeyValueStoring) {
        self.keyValueStore = keyValueStore

#if os(iOS)
        self.aiChatProvider = MockAIChatSettingsProvider()
#endif
#if os(macOS)
        self.aiChatPreferencesStorage = MockAIChatPreferencesStorage()
#endif
    }

    func buildMessageOriginRules() -> [HostnameMatchingRule] {
        return [.exact(hostname: "duckduckgo.com")]
    }

    func storeSERPSettings(settings: [String: Any]) {
        wasStoreSettingsCalled = true

        do {
            let data = try JSONSerialization.data(withJSONObject: settings, options: [])
            do {
                try keyValueStore?.set(data, forKey: SERPSettingsConstants.serpSettingsStorage)
            } catch {
                eventMapper?.fire(.keyValueStoreWriteError, error: error)
            }
        } catch {
            eventMapper?.fire(.serializationFailed, error: error)
        }
    }

    func reset() {
        wasStoreSettingsCalled = false
    }
}

// Simple mock implementations for AI providers
#if os(iOS)
final class MockAIChatSettingsProvider: AIChatSettingsProvider {
    var aiChatURL: URL = URL(string: "https://duckduckgo.com/ai")!
    var isAIChatEnabled: Bool = false
    var sessionTimerInMinutes: Int = 30
    var aiChatAttachMoreTabsLimit: Int = 3
    var aiChatAttachMoreTabsPromotionStartDate: Date?
    var isAIChatAddressBarUserSettingsEnabled: Bool = false
    var isAIChatSearchInputUserSettingsEnabled: Bool = false
    var isAIChatSearchInputUserSettingsDisabledByUser: Bool = false
    var isAIChatBrowsingMenuUserSettingsEnabled: Bool = false
    var isAIChatVoiceSearchUserSettingsEnabled: Bool = false
    var isAIChatTabSwitcherUserSettingsEnabled: Bool = false
    var isAIChatTabBarUserSettingsEnabled: Bool = false
    var isAIChatTabBarDuckAIButtonVisible: Bool = true
    var isAIChatTabBarContextualSheetButtonVisible: Bool = true
    var isAIChatFullModeEnabled: Bool = false
    var isAutomaticContextAttachmentEnabled: Bool = false
    var isKeyboardAnimationEnabled = true
    var isChatSuggestionsEnabled: Bool = true
    var defaultOmnibarMode: DefaultOmnibarMode = .search

    func enableAIChat(enable: Bool) {
        isAIChatEnabled = enable
    }
    func enableAIChatBrowsingMenuUserSettings(enable: Bool) {}
    func enableAIChatAddressBarUserSettings(enable: Bool) {}
    func enableAIChatVoiceSearchUserSettings(enable: Bool) {}
    func enableAIChatTabSwitcherUserSettings(enable: Bool) {}
    func enableAIChatTabBarUserSettings(enable: Bool) {}
    func setAIChatTabBarDuckAIButtonVisible(_ visible: Bool) {}
    func setAIChatTabBarContextualSheetButtonVisible(_ visible: Bool) {}
    func enableAIChatSearchInputUserSettings(enable: Bool) {}
    func enableAIChatFullModeSetting(enable: Bool) {}
    func enableKeyboardAnimation(enable: Bool) {
        isKeyboardAnimationEnabled = enable
    }
    func enableAutomaticContextAttachment(enable: Bool) {}
    func enableChatSuggestions(enable: Bool) {}
    func setDefaultOmnibarMode(_ mode: DefaultOmnibarMode) {
        defaultOmnibarMode = mode
    }
}
#endif

#if os(macOS)
import Combine

final class MockAIChatPreferencesStorage: AIChatPreferencesStorage {
    private let isAIFeaturesEnabledSubject = PassthroughSubject<Bool, Never>()
    private let showShortcutOnNewTabPageSubject = PassthroughSubject<Bool, Never>()
    private let showShortcutInApplicationMenuSubject = PassthroughSubject<Bool, Never>()
    private let showShortcutInAddressBarSubject = PassthroughSubject<Bool, Never>()
    private let showShortcutInAddressBarWhenTypingSubject = PassthroughSubject<Bool, Never>()
    private let openAIChatInSidebarSubject = PassthroughSubject<Bool, Never>()
    private let shouldAutomaticallySendPageContextSubject = PassthroughSubject<Bool, Never>()
    private let showSearchAndDuckAIToggleSubject = PassthroughSubject<Bool, Never>()

    var isAIFeaturesEnabled: Bool = false
    var isAIFeaturesEnabledPublisher: AnyPublisher<Bool, Never> {
        isAIFeaturesEnabledSubject.eraseToAnyPublisher()
    }

    var showShortcutOnNewTabPage: Bool = false
    var showShortcutOnNewTabPagePublisher: AnyPublisher<Bool, Never> {
        showShortcutOnNewTabPageSubject.eraseToAnyPublisher()
    }

    var showShortcutInApplicationMenu: Bool = false
    var showShortcutInApplicationMenuPublisher: AnyPublisher<Bool, Never> {
        showShortcutInApplicationMenuSubject.eraseToAnyPublisher()
    }

    var showShortcutInAddressBar: Bool = false
    var showShortcutInAddressBarPublisher: AnyPublisher<Bool, Never> {
        showShortcutInAddressBarSubject.eraseToAnyPublisher()
    }

    var showShortcutInAddressBarWhenTyping: Bool = false
    var showShortcutInAddressBarWhenTypingPublisher: AnyPublisher<Bool, Never> {
        showShortcutInAddressBarWhenTypingSubject.eraseToAnyPublisher()
    }

    var openAIChatInSidebar: Bool = false
    var openAIChatInSidebarPublisher: AnyPublisher<Bool, Never> {
        openAIChatInSidebarSubject.eraseToAnyPublisher()
    }

    var shouldAutomaticallySendPageContext: Bool = false
    var shouldAutomaticallySendPageContextPublisher: AnyPublisher<Bool, Never> {
        shouldAutomaticallySendPageContextSubject.eraseToAnyPublisher()
    }

    var showSearchAndDuckAIToggle: Bool = true
    var showSearchAndDuckAITogglePublisher: AnyPublisher<Bool, Never> {
        showSearchAndDuckAIToggleSubject.eraseToAnyPublisher()
    }

    var showSelectionTools: Bool = true
    var showSelectionToolsPublisher: AnyPublisher<Bool, Never> {
        Empty().eraseToAnyPublisher()
    }

    var showSelectionToolsExpanded: Bool = true
    var showSelectionToolsExpandedPublisher: AnyPublisher<Bool, Never> {
        Empty().eraseToAnyPublisher()
    }

    var userDidSeeToggleOnboarding: Bool = false
    var lastUsedSidebarWidth: Double?
    var hasAcceptedTermsAndConditions: Bool = false

    var pageSummariesModel: AIChatPageSummariesModel = .duckAI
    var hasSavedPageSummariesModel = false
    func removeSavedPageSummariesModel() { hasSavedPageSummariesModel = false }
    var pageSummariesModelPublisher: AnyPublisher<AIChatPageSummariesModel, Never> {
        Empty().eraseToAnyPublisher()
    }

    func reset() {
        isAIFeaturesEnabled = false
        showShortcutOnNewTabPage = false
        showShortcutInApplicationMenu = false
        showShortcutInAddressBar = false
        showShortcutInAddressBarWhenTyping = false
        openAIChatInSidebar = false
        shouldAutomaticallySendPageContext = false
        showSearchAndDuckAIToggle = true
        showSelectionTools = true
        showSelectionToolsExpanded = true
        userDidSeeToggleOnboarding = false
        lastUsedSidebarWidth = nil
        hasAcceptedTermsAndConditions = false
        pageSummariesModel = .duckAI
    }
}
#endif
