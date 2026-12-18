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

/// Where a focused input card sits, the one value every part of the session reads its placement from.
enum FocusedInputPlacement: Equatable {
    /// Beside a top address bar.
    case top
    /// Beside a bottom address bar, or the Duck.ai tab's own input.
    case bottom
    /// The experiment: above the keyboard while the address bar stays at the top.
    case aboveKeyboardUnderTopBar
    /// The experiment with a bottom address bar: the card stays beside it, under the top bar without Back.
    case bottomUnderTopBar

    var cardPosition: UnifiedToggleInputCardPosition {
        self == .top ? .top : .bottom
    }

    /// Duck.ai's top bar shows Chats and Tabs over the card.
    var showsTopBar: Bool {
        self == .aboveKeyboardUnderTopBar || self == .bottomUnderTopBar
    }

    /// The card's back control moves to the top bar; beside a bottom address bar it stays in the card until a chat starts.
    var movesBackToTopBar: Bool {
        self == .aboveKeyboardUnderTopBar
    }

    /// Duck.ai greets with its welcome, and stacks the page's sections above the card.
    var duckAIEmptyState: DuckAIEmptyState {
        showsTopBar ? .welcome : .recentsOrLogo
    }

    var placesEscapeHatchAboveInput: Bool {
        duckAIEmptyState == .welcome
    }
}

/// On a portrait iPhone the experiment gives Duck.ai the top bar and its welcome, moving the card above the keyboard
/// when the address bar is at the top; everything else keeps the card beside the address bar as today.
struct DuckAIInputPlacementPolicy {

    private let featureFlagger: FeatureFlagger

    init(featureFlagger: FeatureFlagger) {
        self.featureFlagger = featureFlagger
    }

    func placement(for mode: TextEntryMode,
                   addressBarPosition: AddressBarPosition,
                   isPhoneLandscape: Bool) -> FocusedInputPlacement {
        let usesDuckAITopBar = mode == .aiChat && !isPhoneLandscape && isDuckAIAtBottomEnabled
        if addressBarPosition.isBottom {
            return usesDuckAITopBar ? .bottomUnderTopBar : .bottom
        }
        return usesDuckAITopBar ? .aboveKeyboardUnderTopBar : .top
    }

    /// The experiment's entry from the New Tab Page grows the card's back control in as the card travels.
    func revealsBackControlWithTravel(addressBarPosition: AddressBarPosition) -> Bool {
        !addressBarPosition.isBottom && isDuckAIAtBottomEnabled
    }

    /// Enrolls the device in the experiment, so it is read only where the treatment changes what the user sees.
    private var isDuckAIAtBottomEnabled: Bool {
        guard featureFlagger.isFeatureOn(.unifiedToggleInputDuckAIAtBottomForTopBar) else { return false }
        let cohort = featureFlagger.resolveCohort(for: FeatureFlag.unifiedToggleInputDuckAIAtBottomForTopBar)
        return cohort as? FeatureFlag.UnifiedToggleInputDuckAIAtBottomForTopBarCohort == .treatment
    }
}

/// How the card reaches and leaves its slot above the keyboard, so the exit mirrors the entry.
enum FocusedCardEntry: Equatable {
    /// From and back to the page's inline input, so the card travels between there and the keyboard.
    case travelsWithPage
    /// From the top bar: crossing the screen would read as a mode switch, so the card fades in and out at its slot.
    case staysAtKeyboard

    init(newTabPageTransition: NewTabPageInputPresentation.Transition) {
        self = newTabPageTransition == .inlineInput ? .travelsWithPage : .staysAtKeyboard
    }
}
