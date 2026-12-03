//
//  AppSettings.swift
//  DuckDuckGo
//
//  Copyright © 2017 DuckDuckGo. All rights reserved.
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

import Bookmarks
import Common
import Foundation
import Onboarding
import WebExtensions

enum AutoplayBlockingMode: String, CaseIterable, CustomStringConvertible {
    case allowAll
    case blockAudio
    case blockAll

    var description: String {
        switch self {
        case .allowAll:
            return UserText.autoplayModeAllowAll
        case .blockAudio:
            return UserText.autoplayModeBlockAudio
        case .blockAll:
            return UserText.autoplayModeBlockAll
        }
    }
}

enum AddressBarPosition: String, CaseIterable, CustomStringConvertible, Codable {
    case top
    case bottom

    var isBottom: Bool {
        self == .bottom
    }
    
    var description: String {
        return descriptionText
    }

    var descriptionText: String {
        switch self {
        case .top:
            return UserText.addressBarPositionTop
        case .bottom:
            return UserText.addressBarPositionBottom
        }
    }
}

enum RefreshButtonPosition: String, CaseIterable, CustomStringConvertible {
    case addressBar
    case menu
    
    var description: String {
        return descriptionText
    }
    
    var descriptionText: String {
        switch self {
        case .addressBar:
            return UserText.settingsRefreshButtonPositionAddressBar
        case .menu:
            return UserText.settingsRefreshButtonPositionMenu
        }
    }
    
    var isEnabledForAddressBar: Bool {
        self == .addressBar
    }
    
    var isEnabledForBrowsingMenu: Bool {
        self == .menu
    }
}

/// New stored option? Also add a launch profile key (see .claude/skills/ddg-ios-launch-profile).
protocol AppSettings: AnyObject, OnboardingDebugAppSettings {
    var autocomplete: Bool { get set }
    var recentlyVisitedSites: Bool { get set }
    var currentThemeStyle: ThemeStyle { get set }
    
    var autoClearAction: FireRequest.Options { get set }
    var autoClearTiming: AutoClearSettingsModel.Timing { get set }

    var longPressPreviews: Bool { get set }

    var allowUniversalLinks: Bool { get set }
    
    var sendDoNotSell: Bool { get set }
    
    var currentFireButtonAnimation: FireButtonAnimationType { get set }
    var currentAddressBarPosition: AddressBarPosition { get set }
    var keepAddressBarVisibleOnIPad: Bool { get set }
    /// Tabs in a leading sidebar wherever the width is regular. Off by default.
    var showsTabsInSidebar: Bool { get set }
    var tabSidebarPresentation: TabSidebarPresentation { get set }
    var currentRefreshButtonPosition: RefreshButtonPosition { get set }
    var showFullSiteAddress: Bool { get set }
    var showTrackersBlockedAnimation: Bool { get set }

    var defaultTextZoomLevel: TextZoomLevel { get set }

    var favoritesDisplayMode: FavoritesDisplayMode { get set }
    
    var autofillCredentialsEnabled: Bool { get set }
    var autofillCreditCardsEnabled: Bool { get set }
    var autofillCredentialsSavePromptShowAtLeastOnce: Bool { get set }
    var autofillCredentialsHasBeenEnabledAutomaticallyIfNecessary: Bool { get set }
    var autofillIsNewInstallForOnByDefault: Bool? { get set }
    func setAutofillIsNewInstallForOnByDefault()
    var autofillImportViaSyncStart: Date? { get set }
    func clearAutofillImportViaSyncStart()

    var voiceSearchEnabled: Bool { get set }

    func isWidgetInstalled() async -> Bool
    
    var autoconsentEnabled: Bool { get set }
    var cookiePopupPreference: CookiePopupPreference { get set }

    var crashCollectionOptInStatus: CrashCollectionOptInStatus { get set }
    var crashCollectionShouldRevertOptedInStatusTrigger: Int { get set }
    
    // Legacy DuckPlayer
    var duckPlayerMode: DuckPlayerMode { get set }
    var duckPlayerAskModeOverlayHidden: Bool { get set }
    var duckPlayerOpenInNewTab: Bool { get set }
    
    // DuckPlayer Native UI    
    var duckPlayerAutoplay: Bool { get set }
    var duckPlayerNativeUISERPEnabled: Bool { get set }
    var duckPlayerNativeYoutubeMode: NativeDuckPlayerYoutubeMode { get set }
    var duckPlayerPillDismissCount: Int { get set }
    var duckPlayerPrimingMessagePresented: Bool { get set }
    var duckPlayerVariant: DuckPlayerVariant { get set }
    var duckPlayerWelcomeMessageShown: Bool { get set }
    var duckPlayerControlsVisible: Bool { get set }
    var duckPlayerNativeUIWasUsed: Bool { get set }
    var duckPlayerNativeUISettingsMapped: Bool { get set }

    var autoClearAIChatHistory: Bool { get set }
}

// MARK: - AppSettings + OnboardingDebugSettings

protocol OnboardingDebugAppSettings {
    var onboardingUserType: OnboardingUserType { get set }
    /// When `true`, `OnboardingRestorePromptHandler.isEligibleForRestorePrompt()` short-circuits to `true`
    /// in DEBUG/ALPHA builds so the `.restoreData` intro can be reached without a preserved sync account.
    var onboardingForceRestorePromptEligible: Bool { get set }

    /// Sets the `OnboardingFlowType` for  DEBUG/ALPHA builds. Used `OnboardingManager.configureOnboardingFlow(from:)`
    var onboardingFlowType: OnboardingFlowType? { get set }
}

// MARK: - AppSettings + ad-blocking rollout defaults

extension AppSettings {

    /// Applies the Duck Player defaults dictated by the ad-blocking defaults rollout for a
    /// newly-onboarded user (Duck Player off) when `rolloutActive` is true. Invoked from every iOS
    /// onboarding-completion path (normal completion/skip and the automation/UI-test bypass).
    /// Disables both the classic (iPad) and native (iPhone) settings so the active one is off
    /// regardless of device or the native-UI feature flag.
    func applyAdBlockingRolloutDuckPlayerDefaultsIfNeeded(rolloutActive: Bool) {
        guard rolloutActive else { return }
        duckPlayerMode = .disabled
        duckPlayerNativeYoutubeMode = .never
    }
}

extension AppSettings {
    /// iPad always reports a top bar, so the position is only meaningful on iPhone.
    var iPhoneAddressBarPosition: AddressBarPosition? {
        DevicePlatform.isIphone ? currentAddressBarPosition : nil
    }
}
