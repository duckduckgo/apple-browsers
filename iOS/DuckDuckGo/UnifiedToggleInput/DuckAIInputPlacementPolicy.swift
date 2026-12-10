//
//  DuckAIInputPlacementPolicy.swift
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

import FeatureFlags_iOS
import PrivacyConfig

/// Where the focused input card sits. With the address bar at the top, the experiment moves the Duck.ai card above
/// the keyboard on a portrait iPhone; everything else keeps the card beside the address bar.
struct DuckAIInputPlacementPolicy {

    private let featureFlagger: FeatureFlagger

    init(featureFlagger: FeatureFlagger) {
        self.featureFlagger = featureFlagger
    }

    func cardPosition(for mode: TextEntryMode,
                      addressBarPosition: AddressBarPosition,
                      isPhoneLandscape: Bool) -> UnifiedToggleInputCardPosition {
        if addressBarPosition.isBottom {
            return .bottom
        }
        return mode == .aiChat && !isPhoneLandscape && isDuckAIAtBottomEnabled ? .bottom : .top
    }

    /// Enrolls the device in the experiment, so it is read only where the card would move.
    private var isDuckAIAtBottomEnabled: Bool {
        guard featureFlagger.isFeatureOn(.unifiedToggleInputDuckAIAtBottomForTopBar) else { return false }
        let cohort = featureFlagger.resolveCohort(for: FeatureFlag.unifiedToggleInputDuckAIAtBottomForTopBar)
        return cohort as? FeatureFlag.UnifiedToggleInputDuckAIAtBottomForTopBarCohort == .treatment
    }
}

/// How the card reaches and leaves its slot above the keyboard under a top address bar, so the exit mirrors the entry.
enum TopBarCardKeyboardSlotMotion: Equatable {
    /// From and back to the page's inline input, so the card travels between there and the keyboard.
    case travelsWithPage
    /// From the top bar: crossing the screen would read as a mode switch, so the card fades in and out at its slot.
    case staysAtKeyboard

    init(newTabPageTransition: NewTabPageInputPresentation.Transition) {
        self = newTabPageTransition == .inlineInput ? .travelsWithPage : .staysAtKeyboard
    }
}

extension DuckAIEmptyState {

    /// Duck.ai greets with its welcome where its card actually sits above the keyboard under a top address bar.
    init(isCardAtBottom: Bool, addressBarPosition: AddressBarPosition) {
        self = isCardAtBottom && !addressBarPosition.isBottom ? .welcome : .recentsOrLogo
    }
}
