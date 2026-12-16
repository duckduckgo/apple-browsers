//
//  OnboardingVariantPixelHandler.swift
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

struct OnboardingPixelSettings: StoringKeys {
    let searchExperienceVariant = StorageKey<OnboardingPixelParameter.SearchExperienceVariant>(.onboardingSearchExperienceVariant)
}

/// Adds the search or chat choice to the contextual onboarding pixels sent after it.
/// The choice is recorded from the step's own click pixel, and the first one is kept.
/// Linear step pixels never carry it, even when the linear flow is shown again after the choice.
/// In the segmented onboarding's treatment, every pixel also carries the tailored flow, and the download reason once one is saved.
final class OnboardingVariantPixelHandler: OnboardingSharedPixelHandling {
    private let handler: OnboardingSharedPixelHandling
    private let settings: any KeyedStoring<OnboardingPixelSettings>
    private let resumeSettings: any KeyedStoring<OnboardingResumeSettings>
    private let isSegmentedTreatment: () -> Bool

    init(handler: OnboardingSharedPixelHandling,
         settings: any KeyedStoring<OnboardingPixelSettings> = UserDefaults.standard.keyedStoring(),
         resumeSettings: any KeyedStoring<OnboardingResumeSettings> = UserDefaults.standard.keyedStoring(),
         isSegmentedTreatment: @escaping () -> Bool) {
        self.handler = handler
        self.settings = settings
        self.resumeSettings = resumeSettings
        self.isSegmentedTreatment = isSegmentedTreatment
    }

    func fire(_ event: OnboardingSharedPixelEvent,
              source: OnboardingPixelParameter.Source?,
              flow: OnboardingPixelParameter.Flow?,
              variants: OnboardingPixelParameter.Variants) {
        var flow = flow
        var variants = variants
        if event.followsSearchChoice {
            variants.searchExperience = variants.searchExperience ?? settings.searchExperienceVariant
        }
        if isSegmentedTreatment() {
            flow = flow ?? .tailoredByDownloadReason
            if let reason = resumeSettings.downloadReason.flatMap(OnboardingDownloadReason.init(rawValue:)) {
                variants.downloadReason = variants.downloadReason ?? OnboardingPixelParameter.DownloadReasonVariant(reason)
            }
        }
        handler.fire(event, source: source, flow: flow, variants: variants)

        if case .searchChatToggle(.clicked(let value)) = event, settings.searchExperienceVariant == nil {
            settings.searchExperienceVariant = OnboardingPixelParameter.SearchExperienceVariant(value)
        }
    }
}

private extension OnboardingSharedPixelEvent {
    var followsSearchChoice: Bool {
        switch self {
        case .searchChatToggle, .search, .searchResults, .visitSite, .trackersBlocked,
             .fireButton, .end, .endTryDuckAI, .subscriptionPromo:
            return true
        default:
            return false
        }
    }
}

private extension OnboardingPixelParameter.SearchExperienceVariant {
    init(_ value: OnboardingSharedPixelEvent.SuggestionOrCustomToggleEvent.Value) {
        switch value {
        case .suggestedChat, .customChat: self = .duckAIChat
        case .suggestedSearch, .customSearch: self = .duckAISearch
        }
    }
}
