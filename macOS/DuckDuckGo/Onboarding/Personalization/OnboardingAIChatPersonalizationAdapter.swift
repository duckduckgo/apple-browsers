//
//  OnboardingAIChatPersonalizationAdapter.swift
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
import NewTabPage
import Onboarding
import Persistence

/// Duck.ai on/off and the New Tab Page omnibar mode live in different places on macOS.
final class OnboardingAIChatPersonalizationAdapter: OnboardingAIChatPersonalizationStore {

    private var aiChatPreferencesStorage: AIChatPreferencesStorage
    private let keyValueStore: ThrowingKeyValueStoring

    init(aiChatPreferencesStorage: AIChatPreferencesStorage, keyValueStore: ThrowingKeyValueStoring) {
        self.aiChatPreferencesStorage = aiChatPreferencesStorage
        self.keyValueStore = keyValueStore
    }

    var isDuckAIEnabled: Bool {
        get { aiChatPreferencesStorage.isAIFeaturesEnabled }
        set { aiChatPreferencesStorage.isAIFeaturesEnabled = newValue }
    }

    /// New tabs open with AI chat when the New Tab Page offers Duck.ai and its omnibar is in AI mode.
    var newTabTabToggleDefaultToAIChat: Bool {
        get {
            aiChatPreferencesStorage.isAIFeaturesEnabled
                && aiChatPreferencesStorage.showShortcutOnNewTabPage
                && NewTabPageOmnibarConfigProvider.storedMode(in: keyValueStore) == .ai
        }
        set { NewTabPageOmnibarConfigProvider.storeMode(newValue ? .ai : .search, in: keyValueStore) }
    }
}
