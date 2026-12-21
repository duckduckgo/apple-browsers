//
//  OnboardingPersonalizationManager+macOS.swift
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
import Onboarding
import Persistence
import WebExtensions

extension OnboardingPersonalizationManager {

    /// Builds the shared manager on the macOS settings. The app-lifetime instances are passed in.
    @MainActor
    static func make(
        cookiePopupProtectionPreferences: CookiePopupProtectionPreferences,
        keyValueStore: ThrowingKeyValueStoring,
        adBlockingAvailability: AdBlockingAvailabilityProviding,
        aiModelsPrefetcher: OnboardingAIModelsPrefetching
    ) -> OnboardingPersonalizationManager {
        OnboardingPersonalizationManager(
            appSettings: cookiePopupProtectionPreferences,
            serpSettings: SERPSettingsProvider(keyValueStore: keyValueStore),
            aiChatSettings: OnboardingAIChatPersonalizationAdapter(
                aiChatPreferencesStorage: DefaultAIChatPreferencesStorage(),
                omnibarModeStore: NewTabPageOmnibarModeStore(keyValueStore: keyValueStore)
            ),
            aiModelSettings: OnboardingAIModelAdapter(aiModelsPrefetcher: { aiModelsPrefetcher }),
            // No pixels: YouTube's enabled/disabled pixels report changes made in Settings, not in onboarding.
            youTubeAdBlocking: YouTubeAdBlockingPreferences(pixelFiring: nil, adBlockingAvailability: adBlockingAvailability)
        )
    }
}
