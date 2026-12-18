//
//  OnboardingResumeStepStore.swift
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

import Foundation
import Persistence

enum OnboardingStorageKeys: String, StorageKeyDescribing {
    case resumeStep = "com-duckduckgo-tutorials-onboardingResumeStep"
    // Raw value kept unchanged for backward compatibility with in-flight onboarding sessions.
    case resumeDuckAIQueryPrompt = "com-duckduckgo-tutorials-onboardingResumeExperimentPrompt"
    case resumeDuckAIQueryModelID = "com-duckduckgo-tutorials-onboardingResumeDuckAIQueryModelID"
    case quickSetupDefaultBrowserStatus = "com-duckduckgo-tutorials-onboardingQuickSetupDefaultBrowserStatus"
}

struct OnboardingStoringKeys: StoringKeys {
    let resumeStep = StorageKey<OnboardingResumeStep>(OnboardingStorageKeys.resumeStep)
    let resumeDuckAIQueryPrompt = StorageKey<String>(OnboardingStorageKeys.resumeDuckAIQueryPrompt)
    let resumeDuckAIQueryModelID = StorageKey<String>(OnboardingStorageKeys.resumeDuckAIQueryModelID)
    let quickSetupDefaultBrowserStatus = StorageKey<DefaultBrowserStatus>(OnboardingStorageKeys.quickSetupDefaultBrowserStatus)
}

enum OnboardingResumeCheckpointStore {
    static func clearAll(in store: any KeyedStoring<OnboardingStoringKeys>) {
        store.resumeStep = nil
        store.resumeDuckAIQueryPrompt = nil
        store.resumeDuckAIQueryModelID = nil
        store.quickSetupDefaultBrowserStatus = nil
    }

    @discardableResult
    static func clearCompletedDuckAIAnswerStepIfNeeded(
        in store: any KeyedStoring<OnboardingStoringKeys>,
        fireEducationMessageSeen: Bool
    ) -> Bool {
        guard fireEducationMessageSeen, store.resumeStep == .duckAIAnswerStep else {
            return false
        }

        clearAll(in: store)
        return true
    }
}
