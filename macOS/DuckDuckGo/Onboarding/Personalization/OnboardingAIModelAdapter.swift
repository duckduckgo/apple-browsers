//
//  OnboardingAIModelAdapter.swift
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
import Onboarding
import Persistence

struct OnboardingAIModelSettings: StoringKeys {
    /// The model id picked on the AI model step, for the onboarding chat only
    let aiModel = StorageKey<String>(.onboardingAIModel)
}

/// Keeps the picked model across a relaunch until onboarding clears it. Stores only the id.
@MainActor
final class OnboardingAIModelAdapter: @preconcurrency OnboardingAIModelPersonalizationStore {
    private let storage: any KeyedStoring<OnboardingAIModelSettings>
    private let aiModelsPrefetcher: @MainActor () -> OnboardingAIModelsPrefetching

    init(storage: any KeyedStoring<OnboardingAIModelSettings> = UserDefaults.standard.keyedStoring(),
         aiModelsPrefetcher: @escaping @MainActor () -> OnboardingAIModelsPrefetching = { OnboardingAIModelsPrefetcher.shared }) {
        self.storage = storage
        self.aiModelsPrefetcher = aiModelsPrefetcher
    }

    var selectedAIModel: OnboardingAIModel? {
        get {
            guard let id = storage.aiModel else { return nil }
            // Kept when the list no longer has it, as after a relaunch before the models are fetched again.
            let option = aiModelsPrefetcher().resolvedModel.models.first { $0.id == id }
            return option.map(OnboardingAIModel.init) ?? OnboardingAIModel(id: id, name: id)
        }
        set {
            storage.aiModel = newValue?.id
        }
    }
}

extension OnboardingAIModel {
    /// Named as the page names the model's provider.
    init(_ option: OnboardingAIModelOption) {
        self.init(id: option.id, name: OnboardingUserScript.AIModel(option.provider).name)
    }
}
