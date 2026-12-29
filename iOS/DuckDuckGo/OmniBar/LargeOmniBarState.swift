//
//  LargeOmniBarState.swift
//  DuckDuckGo
//
//  Copyright © 2020 DuckDuckGo. All rights reserved.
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
import BrowserUtilities
import BrowserServicesKit
import FeatureFlags_iOS
struct LargeOmniBarState {

    struct HomeEmptyEditingState: OmniBarState, OmniBarLoadingBearerStateCreating {
        let hasLargeWidth = true
        let showBackButton = true
        let showForwardButton = true
        let showBookmarksButton = true
        var showAIChatButton: Bool { dependencies.isAIChatEnabledInSettings }
        let clearTextOnStart = true
        let allowsTrackersAnimation = false
        let showPrivacyIcon = false
        let showBackground = false
        let showClear = false
        let showAbort = false
        let showRefresh = false
        let showCustomizableButton = false
        let showMenu = true
        let showSettings = false
        let showCancel = false
        let showDismiss = true
        var name: String { return "Pad" + Type.name(self) }
        var onEditingStoppedState: OmniBarState { return HomeNonEditingState(dependencies: dependencies, isLoading: isLoading) }
        var onEditingStartedState: OmniBarState { return self }
        var onTextClearedState: OmniBarState { return self }
        var onTextEnteredState: OmniBarState { return HomeTextEditingState(dependencies: dependencies, isLoading: isLoading) }
        var onBrowsingStartedState: OmniBarState { return BrowsingNonEditingState(dependencies: dependencies, isLoading: isLoading) }
        var onBrowsingStoppedState: OmniBarState { return self }
        var onEnterPadState: OmniBarState { return self }
        var onEnterPhoneState: OmniBarState { return SmallOmniBarState.HomeEmptyEditingState(dependencies: dependencies, isLoading: isLoading) }
        var onReloadState: OmniBarState { return BrowsingNonEditingState(dependencies: dependencies, isLoading: isLoading) }
        var onEnterAIChatState: OmniBarState { AIChatModeState(dependencies: dependencies, isLoading: isLoading) }

        var showSearchLoupe: Bool { !dependencies.voiceSearchHelper.isVoiceSearchEnabled }
        var showVoiceSearch: Bool { dependencies.voiceSearchHelper.isVoiceSearchEnabled }

        let isBrowsing = false

        let dependencies: OmnibarDependencyProvider
        let isLoading: Bool

        func withLoading() -> LargeOmniBarState.HomeEmptyEditingState {
            Self.init(dependencies: dependencies, isLoading: true)
        }

        func withoutLoading() -> LargeOmniBarState.HomeEmptyEditingState {
            Self.init(dependencies: dependencies, isLoading: false)
        }
    }

    struct HomeTextEditingState: OmniBarState, OmniBarLoadingBearerStateCreating {
        let hasLargeWidth = true
        let showBackButton = true
        let showForwardButton = true
        let showBookmarksButton = true
        var showAIChatButton: Bool { dependencies.isAIChatEnabledInSettings }
        let clearTextOnStart = false
        let allowsTrackersAnimation = false
        let showPrivacyIcon = false
        let showBackground = false
        let showClear = true
        let showAbort = false
        let showRefresh = false
        let showCustomizableButton = false
        let showMenu = true
        let showSettings = false
        let showCancel = false
        let showDismiss = false
        var name: String { return "Pad" + Type.name(self) }
        var onEditingStoppedState: OmniBarState { return HomeNonEditingState(dependencies: dependencies, isLoading: isLoading) }
        var onEditingStartedState: OmniBarState { return self }
        var onTextClearedState: OmniBarState { return HomeEmptyEditingState(dependencies: dependencies, isLoading: isLoading) }
        var onTextEnteredState: OmniBarState { return self }
        var onBrowsingStartedState: OmniBarState { return BrowsingNonEditingState(dependencies: dependencies, isLoading: isLoading) }
        var onBrowsingStoppedState: OmniBarState { return HomeEmptyEditingState(dependencies: dependencies, isLoading: isLoading) }
        var onEnterPadState: OmniBarState { return self }
        var onEnterPhoneState: OmniBarState { return SmallOmniBarState.HomeTextEditingState(dependencies: dependencies, isLoading: isLoading) }
        var onReloadState: OmniBarState { return HomeTextEditingState(dependencies: dependencies, isLoading: isLoading) }
        var onEnterAIChatState: OmniBarState { AIChatModeState(dependencies: dependencies, isLoading: isLoading) }

        var showSearchLoupe: Bool { !dependencies.voiceSearchHelper.isVoiceSearchEnabled }
        var showVoiceSearch: Bool { dependencies.voiceSearchHelper.isVoiceSearchEnabled }

        let isBrowsing = false

        let dependencies: OmnibarDependencyProvider
        let isLoading: Bool
    }

    struct HomeNonEditingState: OmniBarState, OmniBarLoadingBearerStateCreating {
        let hasLargeWidth = true
        let showBackButton = true
        let showForwardButton = true
        let showBookmarksButton = true
        var showAIChatButton: Bool { dependencies.isAIChatEnabledInSettings }
        let clearTextOnStart = true
        let allowsTrackersAnimation = false
        let showSearchLoupe = true
        let showPrivacyIcon = false
        let showBackground = true
        let showClear = false
        let showAbort = false
        let showRefresh = false
        var showCustomizableButton: Bool {
            guard dependencies.featureFlagger.isFeatureOn(.customizeNTPIcons) else { return false }
            let state = dependencies.mobileCustomization.state
            return state.isEnabled && !state.currentAddressBarButton.requiresWebPage
        }
        let showMenu = true
        let showSettings = false
        let showCancel = false
        let showDismiss = false
        var name: String { return "Pad" + Type.name(self) }
        var onEditingStoppedState: OmniBarState { return self }
        var onEditingStartedState: OmniBarState { return HomeEmptyEditingState(dependencies: dependencies, isLoading: isLoading) }
        var onTextClearedState: OmniBarState { return HomeEmptyEditingState(dependencies: dependencies, isLoading: isLoading) }
        var onTextEnteredState: OmniBarState { return HomeTextEditingState(dependencies: dependencies, isLoading: isLoading) }
        var onBrowsingStartedState: OmniBarState { return BrowsingNonEditingState(dependencies: dependencies, isLoading: isLoading) }
        var onBrowsingStoppedState: OmniBarState { return HomeNonEditingState(dependencies: dependencies, isLoading: isLoading) }
        var onEnterPadState: OmniBarState { return self }
        var onEnterPhoneState: OmniBarState { return SmallOmniBarState.HomeNonEditingState(dependencies: dependencies, isLoading: isLoading) }
        var onReloadState: OmniBarState { return HomeNonEditingState(dependencies: dependencies, isLoading: isLoading) }
        var onEnterAIChatState: OmniBarState { AIChatModeState(dependencies: dependencies, isLoading: isLoading) }

        var showVoiceSearch: Bool { dependencies.voiceSearchHelper.isVoiceSearchEnabled }

        let isBrowsing = false

        let dependencies: OmnibarDependencyProvider
        let isLoading: Bool
    }

    struct BrowsingEmptyEditingState: OmniBarState, OmniBarLoadingBearerStateCreating {
        let hasLargeWidth = true
        let showBackButton = true
        let showForwardButton = true
        let showBookmarksButton = true
        var showAIChatButton: Bool { dependencies.isAIChatEnabledInSettings }
        let clearTextOnStart = true
        let allowsTrackersAnimation = false
        let showPrivacyIcon = false
        let showBackground = false
        let showClear = false
        let showAbort = false
        let showRefresh = false
        let showCustomizableButton = false
        let showMenu = true
        let showSettings = false
        let showCancel = false
        let showDismiss = false
        var name: String { return "Pad" + Type.name(self) }
        var onEditingStoppedState: OmniBarState { return BrowsingNonEditingState(dependencies: dependencies, isLoading: isLoading) }
        var onEditingStartedState: OmniBarState { return self }
        var onTextClearedState: OmniBarState { return self }
        var onTextEnteredState: OmniBarState { return BrowsingTextEditingState(dependencies: dependencies, isLoading: isLoading) }
        var onBrowsingStartedState: OmniBarState { return self }
        var onBrowsingStoppedState: OmniBarState { return HomeEmptyEditingState(dependencies: dependencies, isLoading: isLoading) }
        var onEnterPadState: OmniBarState { return self }
        var onEnterPhoneState: OmniBarState { return SmallOmniBarState.BrowsingEmptyEditingState(dependencies: dependencies, isLoading: isLoading) }
        var onReloadState: OmniBarState { return BrowsingEmptyEditingState(dependencies: dependencies, isLoading: isLoading) }
        var onEnterAIChatState: OmniBarState { AIChatModeState(dependencies: dependencies, isLoading: isLoading) }

        var showSearchLoupe: Bool { !dependencies.voiceSearchHelper.isVoiceSearchEnabled }
        var showVoiceSearch: Bool { dependencies.voiceSearchHelper.isVoiceSearchEnabled }

        let isBrowsing = true

        let dependencies: OmnibarDependencyProvider
        let isLoading: Bool
    }

    struct BrowsingTextEditingState: OmniBarState, OmniBarLoadingBearerStateCreating {
        let hasLargeWidth = true
        let showBackButton = true
        let showForwardButton = true
        let showBookmarksButton = true
        var showAIChatButton: Bool { dependencies.isAIChatEnabledInSettings }
        let clearTextOnStart = false
        let allowsTrackersAnimation = false
        let showPrivacyIcon = false
        let showBackground = false
        let showClear = true
        let showAbort = false
        let showRefresh = false
        let showCustomizableButton = false
        let showMenu = true
        let showSettings = false
        let showCancel = false
        let showDismiss = true
        var name: String { return "Pad" + Type.name(self) }
        var onEditingStoppedState: OmniBarState { return BrowsingNonEditingState(dependencies: dependencies, isLoading: isLoading) }
        var onEditingStartedState: OmniBarState { return self }
        var onTextClearedState: OmniBarState { return BrowsingEmptyEditingState(dependencies: dependencies, isLoading: isLoading) }
        var onTextEnteredState: OmniBarState { return self }
        var onBrowsingStartedState: OmniBarState { return self }
        var onBrowsingStoppedState: OmniBarState { return HomeEmptyEditingState(dependencies: dependencies, isLoading: isLoading) }
        var onEnterPadState: OmniBarState { return self }
        var onEnterPhoneState: OmniBarState { return SmallOmniBarState.BrowsingTextEditingState(dependencies: dependencies, isLoading: isLoading) }
        var onReloadState: OmniBarState { return BrowsingTextEditingState(dependencies: dependencies, isLoading: isLoading) }
        var onEnterAIChatState: OmniBarState { AIChatModeState(dependencies: dependencies, isLoading: isLoading) }

        let showSearchLoupe = false
        var showVoiceSearch: Bool { dependencies.voiceSearchHelper.isVoiceSearchEnabled }

        let isBrowsing = true

        let dependencies: OmnibarDependencyProvider
        let isLoading: Bool
    }

    struct BrowsingNonEditingState: OmniBarState, OmniBarLoadingBearerStateCreating {
        let hasLargeWidth = true
        let showBackButton = true
        let showForwardButton = true
        let showBookmarksButton = true
        var showAIChatButton: Bool { dependencies.isAIChatEnabledInSettings }
        let clearTextOnStart = false
        let allowsTrackersAnimation = true
        let showSearchLoupe = false
        let showPrivacyIcon = true
        let showBackground = true
        let showClear = false
        var showAbort: Bool { isLoading }
        var showRefresh: Bool { return !isLoading && dependencies.isRefreshButtonEnabled }
        let showCustomizableButton = true
        let showMenu = true
        let showSettings = false
        let showCancel = false
        let showDismiss = false
        let showVoiceSearch = false
        var name: String { return "Pad" + Type.name(self) }
        var onEditingStoppedState: OmniBarState { return self }
        var onEditingStartedState: OmniBarState { return BrowsingTextEditingState(dependencies: dependencies, isLoading: isLoading) }
        var onTextClearedState: OmniBarState { return BrowsingEmptyEditingState(dependencies: dependencies, isLoading: isLoading) }
        var onTextEnteredState: OmniBarState { return BrowsingTextEditingState(dependencies: dependencies, isLoading: isLoading) }
        var onBrowsingStartedState: OmniBarState { return self }
        var onBrowsingStoppedState: OmniBarState { return HomeNonEditingState(dependencies: dependencies, isLoading: isLoading) }
        var onEnterPadState: OmniBarState { return self }
        var onEnterPhoneState: OmniBarState { return SmallOmniBarState.BrowsingNonEditingState(dependencies: dependencies, isLoading: isLoading) }
        var onReloadState: OmniBarState { return BrowsingNonEditingState(dependencies: dependencies, isLoading: isLoading) }
        var onEnterAIChatState: OmniBarState { AIChatModeState(dependencies: dependencies, isLoading: isLoading) }


        let isBrowsing = true

        let dependencies: OmnibarDependencyProvider
        let isLoading: Bool
    }

    /// OmniBarState used when displaying AI Chat in a tab on iPad
    struct AIChatModeState: OmniBarState, OmniBarLoadingBearerStateCreating {
        let hasLargeWidth = true
        let showBackButton = true
        let showForwardButton = true
        let showBookmarksButton = true
        let showAIChatButton = false
        let clearTextOnStart = false
        let allowsTrackersAnimation = false
        let showSearchLoupe = false
        let showPrivacyIcon = true
        let showBackground = true
        let showClear = false
        var showAbort: Bool { isLoading }
        var showRefresh: Bool { !isLoading && dependencies.isRefreshButtonEnabled }
        let showCustomizableButton = true
        let showMenu = true
        let showSettings = false
        let showCancel = false
        let showDismiss = false
        let showVoiceSearch = false
        let isBrowsing = true

        var name: String { "Pad" + Type.name(self) }

        var onEditingStoppedState: OmniBarState { self }
        var onEditingStartedState: OmniBarState { BrowsingTextEditingState(dependencies: dependencies, isLoading: isLoading) }
        var onTextClearedState: OmniBarState { BrowsingEmptyEditingState(dependencies: dependencies, isLoading: isLoading) }
        var onTextEnteredState: OmniBarState { BrowsingTextEditingState(dependencies: dependencies, isLoading: isLoading) }
        var onBrowsingStartedState: OmniBarState { BrowsingNonEditingState(dependencies: dependencies, isLoading: isLoading) }
        var onBrowsingStoppedState: OmniBarState { HomeNonEditingState(dependencies: dependencies, isLoading: isLoading) }
        var onEnterPadState: OmniBarState { self }
        var onEnterPhoneState: OmniBarState { SmallOmniBarState.AIChatTabModeState(dependencies: dependencies, isLoading: isLoading) }
        var onReloadState: OmniBarState { self }
        var onEnterAIChatState: OmniBarState { self }

        let dependencies: OmnibarDependencyProvider
        let isLoading: Bool
    }
}
