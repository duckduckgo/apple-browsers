//
//  OnboardingStepsHelper.swift
//  DuckDuckGo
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

import Onboarding
@testable import DuckDuckGo

struct OnboardingStepsHelper {
    /// The default flow before the user answers the Download Screen.
    static func expectedDownloadReasonSteps(isReturningUser: Bool) -> [OnboardingIntroStep] {
        [
            .introDialog(isReturningUser: isReturningUser),
            .downloadReasonSelection
        ]
    }

    /// The full default flow after the user answers the Download Screen.
    static func expectedDefaultFlowSteps(
        for reason: OnboardingDownloadReason = .browserPrivately,
        isIphone: Bool = true,
        isReturningUser: Bool = false
    ) -> [OnboardingIntroStep] {
        expectedDownloadReasonSteps(isReturningUser: isReturningUser) + expectedRemainingSteps(for: reason, isIphone: isIphone)
    }

    static func expectedDuckAISteps(isReturningUser: Bool) -> [OnboardingIntroStep] {
        [
            .introDialog(isReturningUser: isReturningUser),
            .aiIntro,
            .duckAIQuerySelection,
            .interlude(.duckAI),
            .addToDockPromo,
            .setDefaultBrowser,
            .addressBarPositionSelection
        ]
    }

    /// The remaining steps that follow the Download Screen for a given reason.
    /// iPad skips Address Bar Position and Add to Dock.
    static func expectedRemainingSteps(for reason: OnboardingDownloadReason, isIphone: Bool = true) -> [OnboardingIntroStep] {
        let commonSteps: [OnboardingIntroStep] = isIphone
            ? [.addressBarPositionSelection, .addToDockPromo, .appIconSelection, .duckAIQuerySelection]
            : [.appIconSelection, .duckAIQuerySelection]

        let personalisationSteps: [OnboardingIntroStep]
        switch reason {
        case .browserPrivately:
            personalisationSteps = [.searchExperienceSelection]
        case .vpn:
            personalisationSteps = [.tryVPN, .tryVPNFollowUp, .searchExperienceSelection]
        case .privateAIChat:
            personalisationSteps = [.aiModelSelection, .toggleInputModeSelection]
        case .noAI:
            personalisationSteps = [.aiSearchSettingsSelection, .keepDuckAISelection]
        case .blockAds:
            personalisationSteps = [.adBlockingPersonalization, .searchExperienceSelection]
        }

        return [.setDefaultBrowser] + personalisationSteps + commonSteps
    }
}
