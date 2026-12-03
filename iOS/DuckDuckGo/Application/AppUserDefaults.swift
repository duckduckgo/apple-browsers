//
//  AppUserDefaults.swift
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

import Foundation
import Bookmarks
import Core
import Onboarding
import Persistence
import WebExtensions
import WidgetKit
import FeatureFlags_iOS

private enum CookiePopupProtectionStorageKeys: String, StorageKeyDescribing {
    case cookiePopupPreference = "com_duckduckgo_ios_cookiePopupPreference"
    case didMigrateCookiePopupPreference = "com_duckduckgo_ios_cookiePopupPreference_didMigrate"
}

private struct CookiePopupProtectionKeys: StoringKeys {
    let cookiePopupPreference = StorageKey<String>(CookiePopupProtectionStorageKeys.cookiePopupPreference)
    let didMigrateCookiePopupPreference = StorageKey<Bool>(CookiePopupProtectionStorageKeys.didMigrateCookiePopupPreference)
}

private enum AddressBarStorageKeys: String, StorageKeyDescribing {
    case keepAddressBarVisibleOnIPad = "com_duckduckgo_ios_keepAddressBarVisibleOnIPad"
}

private struct AddressBarKeys: StoringKeys {
    let keepAddressBarVisibleOnIPad = StorageKey<Bool>(
        AddressBarStorageKeys.keepAddressBarVisibleOnIPad,
        migrateLegacyKey: "com.duckduckgo.ios.keepaddressbarvisibleonipad"
    )
}

private enum TabSidebarStorageKeys: String, StorageKeyDescribing {
    case showsTabsInSidebar = "com_duckduckgo_ios_showsTabsInSidebar"
    case tabSidebarPresentation = "com_duckduckgo_ios_tabSidebarPresentation"
}

private struct TabSidebarKeys: StoringKeys {
    let showsTabsInSidebar = StorageKey<Bool>(TabSidebarStorageKeys.showsTabsInSidebar)
    let tabSidebarPresentation = StorageKey<String>(TabSidebarStorageKeys.tabSidebarPresentation)
}

public class AppUserDefaults: AppSettings {
    
    public struct Notifications {
        public static let doNotSellStatusChange = Notification.Name("com.duckduckgo.app.DoNotSellStatusChange")
        public static let currentFireButtonAnimationChange = Notification.Name("com.duckduckgo.app.CurrentFireButtonAnimationChange")
        public static let textZoomChange = Notification.Name("com.duckduckgo.app.TextZoomChange")
        public static let favoritesDisplayModeChange = Notification.Name("com.duckduckgo.app.FavoritesDisplayModeChange")
        public static let syncPausedStateChanged = SyncBookmarksAdapter.syncBookmarksPausedStateChanged
        public static let syncCredentialsPausedStateChanged = SyncCredentialsAdapter.syncCredentialsPausedStateChanged
        public static let syncCreditCardsPausedStateChanged = SyncCreditCardsAdapter.syncCreditCardsPausedStateChanged
        public static let autofillEnabledChange = Notification.Name("com.duckduckgo.app.AutofillEnabledChange")
        public static let didVerifyInternalUser = Notification.Name("com.duckduckgo.app.DidVerifyInternalUser")
        public static let inspectableWebViewsToggled = Notification.Name("com.duckduckgo.app.DidToggleInspectableWebViews")
        public static let addressBarPositionChanged = Notification.Name("com.duckduckgo.app.AddressBarPositionChanged")
        public static let keepAddressBarVisibleOnIPadChanged = Notification.Name("com.duckduckgo.app.KeepAddressBarVisibleOnIPadChanged")
        public static let tabSidebarSettingsChanged = Notification.Name("com.duckduckgo.app.TabSidebarSettingsChanged")
        public static let refreshButtonSettingsChanged = Notification.Name("com.duckduckgo.refreshButton.settings.changed")
        public static let customizationSettingsChanged = Notification.Name("com.duckduckgo.customization.settings.changed")
        public static let showsFullURLAddressSettingChanged = Notification.Name("com.duckduckgo.app.ShowsFullURLAddressSettingChanged")
        public static let autofillDebugScriptToggled = Notification.Name("com.duckduckgo.app.DidToggleAutofillDebugScript")
        public static let contentScopeDebugStateToggled = Notification.Name("com.duckduckgo.app.DidToggleContentScopeDebugState")
        public static let duckPlayerSettingsUpdated = Notification.Name("com.duckduckgo.app.DuckPlayerSettingsUpdated")
        public static let appDataClearingUpdated = Notification.Name("com.duckduckgo.app.dataClearingUpdates")
    }

    private let groupName: String

    struct Keys {
        static let autocompleteKey = "com.duckduckgo.app.autocompleteDisabledKey"
        static let recentlyVisitedSites = "com.duckduckgo.app.recentlyVisitedSitesKey"

        // This key's value is a leftover from previous approach. It's not changed to prevent the need of migration.
        static let currentThemeStyleKey = "com.duckduckgo.app.currentThemeNameKey"
        
        static let autoClearActionKey = "com.duckduckgo.app.autoClearActionKey"
        static let autoClearTimingKey = "com.duckduckgo.app.autoClearTimingKey"
        
        static let homePage = "com.duckduckgo.app.homePage"

        static let foregroundFetchStartCount = "com.duckduckgo.app.fgFetchStartCount"
        static let foregroundFetchNoDataCount = "com.duckduckgo.app.fgFetchNoDataCount"
        static let foregroundFetchNewDataCount = "com.duckduckgo.app.fgFetchNewDataCount"
        
        static let backgroundFetchStartCount = "com.duckduckgo.app.bgFetchStartCount"
        static let backgroundFetchNoDataCount = "com.duckduckgo.app.bgFetchNoDataCount"
        static let backgroundFetchNewDataCount = "com.duckduckgo.app.bgFetchNewDataCount"

        static let backgroundFetchTaskExpirationCount = "com.duckduckgo.app.bgFetchTaskExpirationCount"
        
        static let notificationsEnabled = "com.duckduckgo.app.notificationsEnabled"
        static let allowUniversalLinks = "com.duckduckgo.app.allowUniversalLinks"
        static let longPressPreviews = "com.duckduckgo.app.longPressPreviews"
        
        static let currentFireButtonAnimationKey = "com.duckduckgo.app.currentFireButtonAnimationKey"
        
        static let autofillCredentialsEnabled = "com.duckduckgo.ios.autofillCredentialsEnabled"
        static let autofillCreditCardsEnabled = "com.duckduckgo.ios.autofillCreditCardsEnabled"
        static let autofillIsNewInstallForOnByDefault = "com.duckduckgo.ios.autofillIsNewInstallForOnByDefault"

        static let favoritesDisplayMode = "com.duckduckgo.ios.favoritesDisplayMode"
        
        static let refreshButtonPosition = "com.duckduckgo.ios.refreshbuttonposition"

        static let crashCollectionOptInStatus = "com.duckduckgo.ios.crashCollectionOptInStatus"
        static let crashCollectionShouldRevertOptedInStatusTrigger = "com.duckduckgo.ios.crashCollectionShouldRevertOptedInStatusTrigger"

        static let duckPlayerMode = "com.duckduckgo.ios.duckPlayerMode"
        static let duckPlayerAskModeOverlayHidden = "com.duckduckgo.ios.duckPlayerAskModeOverlayHidden"
        static let duckPlayerOpenInNewTab = "com.duckduckgo.ios.duckPlayerOpenInNewTab"

        static let duckPlayerNativeYoutubeMode = "com.duckduckgo.ios.duckPlayerNativeYoutubeMode"
        static let duckPlayerNativeUISERPEnabled = "com.duckduckgo.ios.duckPlayerNativeUISERPEnabled"
        static let duckPlayerNativeUIPrimingModalTimeSinceLastPresented = "com.duckduckgo.ios.duckPlayerNativeUIPrimingModalTimeSinceLastPresented"
        static let duckPlayerPillDismissCount = "com.duckduckgo.ios.duckPlayerPillDismissCount"
        static let duckPlayerVariant = "com.duckduckgo.ios.duckPlayerVariant"
        static let duckPlayerWelcomeMessageShown = "com.duckduckgo.ios.duckPlayerWelcomeMessageShown"
        static let duckPlayerPrimingMessagePresented = "com.duckduckgo.ios.duckPlayerPrimingMessagePresented"
        static let duckPlayerControlsVisible = "com.duckduckgo.ios.duckPlayerControlsVisible"
        static let duckPlayerNativeUIWasUsed = "com.duckduckgo.ios.duckPlayerNativeUIWasUsed"
        static let duckPlayerNativeUISettingsMapped = "com.duckduckgo.ios.duckPlayerNativeUISettingsMapped"
        static let autoClearAIChatHistory = "com.duckduckgo.ios.autoClearAIChatHistory"
    }

    private struct DebugKeys {
        static let inspectableWebViewsEnabledKey = "com.duckduckgo.ios.debug.inspectableWebViewsEnabled"
        static let autofillDebugScriptEnabledKey = "com.duckduckgo.ios.debug.autofillDebugScriptEnabled"
        static let contentScopeDebugStateEnabledKey = "com.duckduckgo.ios.debug.contentScopeDebugStateEnabled"
        static let onboardingIsNewUserKey = "com.duckduckgo.ios.debug.onboardingIsNewUser"
        static let onboardingForceRestorePromptEligibleKey = "com.duckduckgo.ios.debug.onboardingForceRestorePromptEligible"
        static let onboardingFlowTypeKey = "com.duckduckgo.ios.debug.onboardingFlowType"
        static let shakeToOpenDebugMenuEnabledKey = "com.duckduckgo.ios.debug.shakeToOpenDebugMenuEnabled"
        static let slowAnimationsEnabledKey = "com.duckduckgo.ios.debug.slowAnimationsEnabled"
    }

    private var userDefaults: UserDefaults? {
        return UserDefaults(suiteName: groupName)
    }

    private var bookmarksUserDefaults: UserDefaults? {
        UserDefaults(suiteName: "group.com.duckduckgo.bookmarks")
    }

    lazy var featureFlagger = AppDependencyProvider.shared.featureFlagger

    init(groupName: String = "group.com.duckduckgo.app") {
        self.groupName = groupName
    }

    var autocomplete: Bool {

        get {
            return userDefaults?.bool(forKey: Keys.autocompleteKey, defaultValue: true) ?? true
        }

        set {
            userDefaults?.setValue(newValue, forKey: Keys.autocompleteKey)
        }

    }
    
    var recentlyVisitedSites: Bool {

        get {
            return userDefaults?.bool(forKey: Keys.recentlyVisitedSites, defaultValue: true) ?? true
        }

        set {
            userDefaults?.setValue(newValue, forKey: Keys.recentlyVisitedSites)
        }

    }

    var currentThemeStyle: ThemeStyle {
        
        get {
            var currentThemeName: ThemeStyle?
            if let stringName = userDefaults?.string(forKey: Keys.currentThemeStyleKey) {
                currentThemeName = ThemeStyle(rawValue: stringName)
            }
            
            if let themeName = currentThemeName {
                return themeName
            } else {
                return .systemDefault
            }
        }
        
        set {
            userDefaults?.setValue(newValue.rawValue, forKey: Keys.currentThemeStyleKey)
        }
        
    }

    var autoClearAction: FireRequest.Options {
        
        get {
            let value = userDefaults?.integer(forKey: Keys.autoClearActionKey) ?? 0
            return FireRequest.Options(rawValue: value)
        }
        
        set {
            userDefaults?.setValue(newValue.rawValue, forKey: Keys.autoClearActionKey)
            NotificationCenter.default.post(name: Notifications.appDataClearingUpdated, object: nil)
        }
        
    }
    
    var autoClearTiming: AutoClearSettingsModel.Timing {
        
        get {
            if let rawValue = userDefaults?.integer(forKey: Keys.autoClearTimingKey),
                let value = AutoClearSettingsModel.Timing(rawValue: rawValue) {
                return value
            }
            return .termination
        }
        
        set {
            userDefaults?.setValue(newValue.rawValue, forKey: Keys.autoClearTimingKey)
        }
        
    }
    
    var allowUniversalLinks: Bool {
        get {
            return userDefaults?.object(forKey: Keys.allowUniversalLinks) as? Bool ?? true
        }
        
        set {
            userDefaults?.set(newValue, forKey: Keys.allowUniversalLinks)
        }
    }

    var longPressPreviews: Bool {
        get {
            return userDefaults?.object(forKey: Keys.longPressPreviews) as? Bool ?? true
        }

        set {
            userDefaults?.set(newValue, forKey: Keys.longPressPreviews)
        }
    }
    
    @UserDefaultsWrapper(key: .doNotSell, defaultValue: true)
    var sendDoNotSell: Bool
    
    var currentFireButtonAnimation: FireButtonAnimationType {
        get {
            if let string = userDefaults?.string(forKey: Keys.currentFireButtonAnimationKey),
               let currentAnimation = FireButtonAnimationType(rawValue: string) {
                
                return currentAnimation
            } else {
                return .fireRising
            }
        }
        set {
            userDefaults?.setValue(newValue.rawValue, forKey: Keys.currentFireButtonAnimationKey)
        }
    }

    @UserDefaultsWrapper(key: .addressBarPosition, defaultValue: nil)
    private var addressBarPositionStorage: String?

    var currentAddressBarPosition: AddressBarPosition {
        get {
            guard UIDevice.current.userInterfaceIdiom != .pad else {
                return .top
            }

            return AddressBarPosition(rawValue: addressBarPositionStorage?.lowercased() ?? "") ?? .top
        }

        set {
            addressBarPositionStorage = newValue.rawValue
            NotificationCenter.default.post(name: Notifications.addressBarPositionChanged, object: currentAddressBarPosition)
        }
    }

    private var addressBarStorage: any KeyedStoring<AddressBarKeys> {
        UserDefaults.app.keyedStoring()
    }

    var keepAddressBarVisibleOnIPad: Bool {
        get {
            addressBarStorage.keepAddressBarVisibleOnIPad ?? false
        }

        set {
            addressBarStorage.keepAddressBarVisibleOnIPad = newValue
            NotificationCenter.default.post(name: Notifications.keepAddressBarVisibleOnIPadChanged, object: newValue)
        }
    }

    private var tabSidebarStorage: any KeyedStoring<TabSidebarKeys> {
        UserDefaults.app.keyedStoring()
    }

    var showsTabsInSidebar: Bool {
        get {
            tabSidebarStorage.showsTabsInSidebar ?? false
        }

        set {
            tabSidebarStorage.showsTabsInSidebar = newValue
            NotificationCenter.default.post(name: Notifications.tabSidebarSettingsChanged, object: nil)
        }
    }

    var tabSidebarPresentation: TabSidebarPresentation {
        get {
            tabSidebarStorage.tabSidebarPresentation.flatMap(TabSidebarPresentation.init(storedValue:)) ?? .expanded
        }

        set {
            tabSidebarStorage.tabSidebarPresentation = newValue.rawValue
            NotificationCenter.default.post(name: Notifications.tabSidebarSettingsChanged, object: nil)
        }
    }
    
    var currentRefreshButtonPosition: RefreshButtonPosition {
        get {
            guard let value = userDefaults?.string(forKey: Keys.refreshButtonPosition), let refreshButtonPosition = RefreshButtonPosition(rawValue: value) else {
                return .addressBar
            }
            return refreshButtonPosition
        }
        
        set {
            userDefaults?.setValue(newValue.rawValue, forKey: Keys.refreshButtonPosition)
            NotificationCenter.default.post(name: Notifications.refreshButtonSettingsChanged, object: currentRefreshButtonPosition)
        }
    }

    @UserDefaultsWrapper(key: .showFullURLAddress, defaultValue: false)
    var showFullSiteAddress: Bool {
        didSet {
            NotificationCenter.default.post(name: Notifications.showsFullURLAddressSettingChanged, object: showFullSiteAddress)
        }
    }

    @UserDefaultsWrapper(key: .showTrackersBlockedAnimation, defaultValue: true)
    var showTrackersBlockedAnimation: Bool

    @UserDefaultsWrapper(key: .textZoom, defaultValue: 100)
    private var textZoom: Int {
        didSet {
            NotificationCenter.default.post(name: Notifications.textZoomChange, object: textZoom)
        }
    }

    var defaultTextZoomLevel: TextZoomLevel {
        get {
            return TextZoomLevel(rawValue: textZoom) ?? .percent100
        }
        set {
            textZoom = newValue.rawValue
        }
    }

    public var favoritesDisplayMode: FavoritesDisplayMode {
        get {
            guard let string = userDefaults?.string(forKey: Keys.favoritesDisplayMode), let favoritesDisplayMode = FavoritesDisplayMode(string) else {
                return .default
            }
            return favoritesDisplayMode
        }
        set {
            userDefaults?.setValue(newValue.description, forKey: Keys.favoritesDisplayMode)
            bookmarksUserDefaults?.setValue(newValue.description, forKey: Keys.favoritesDisplayMode)
        }
    }

    private func setAutofillCredentialsEnabledAutomaticallyIfNecessary() {
        if autofillCredentialsHasBeenEnabledAutomaticallyIfNecessary {
            return
        }
        if !autofillCredentialsSavePromptShowAtLeastOnce {
            if let isNewInstall = autofillIsNewInstallForOnByDefault,
               isNewInstall,
               featureFlagger.isFeatureOn(.autofillOnByDefault) {
                enableAutofillCredentials()
            } else if featureFlagger.isFeatureOn(.autofillOnForExistingUsers) {
                enableAutofillCredentials()
            }
        }
    }

    private func enableAutofillCredentials() {
        autofillCredentialsHasBeenEnabledAutomaticallyIfNecessary = true
        autofillCredentialsEnabled = true
    }

    var autofillCredentialsEnabled: Bool {
        get {
            // setAutofillCredentialsEnabledAutomaticallyIfNecessary() used here to automatically turn on autofill for people if:
            // 1. They haven't seen the save prompt before
            // 2. They are a new install
            // 3. The feature flag is enabled
            setAutofillCredentialsEnabledAutomaticallyIfNecessary()
            return userDefaults?.object(forKey: Keys.autofillCredentialsEnabled) as? Bool ?? false
        }
        
        set {
            userDefaults?.set(newValue, forKey: Keys.autofillCredentialsEnabled)
        }
    }

    @UserDefaultsWrapper(key: .autofillCredentialsSavePromptShowAtLeastOnce, defaultValue: false)
    var autofillCredentialsSavePromptShowAtLeastOnce: Bool
    
    @UserDefaultsWrapper(key: .autofillCredentialsHasBeenEnabledAutomaticallyIfNecessary, defaultValue: false)
    var autofillCredentialsHasBeenEnabledAutomaticallyIfNecessary: Bool

    var autofillIsNewInstallForOnByDefault: Bool? {
        get {
            return userDefaults?.object(forKey: Keys.autofillIsNewInstallForOnByDefault) as? Bool
        }
        set {
            userDefaults?.set(newValue, forKey: Keys.autofillIsNewInstallForOnByDefault)
        }
    }

    func setAutofillIsNewInstallForOnByDefault() {
        autofillIsNewInstallForOnByDefault = StatisticsUserDefaults().installDate == nil
    }

    @UserDefaultsWrapper(key: .autofillImportViaSyncStart, defaultValue: nil)
    var autofillImportViaSyncStart: Date?

    func clearAutofillImportViaSyncStart() {
        autofillImportViaSyncStart = nil
    }

    private func setAutofillCreditCardsEnabledAutomaticallyIfNecessary() {
        if autofillCreditCardsHasBeenEnabledAutomaticallyIfNecessary {
            return
        }

        if autofillCredentialsEnabled, featureFlagger.isFeatureOn(.autofillCreditCardsOnByDefault) {
            enableAutofillCreditCards()
        }
    }

    private func enableAutofillCreditCards() {
        autofillCreditCardsHasBeenEnabledAutomaticallyIfNecessary = true
        autofillCreditCardsEnabled = true
    }

    var autofillCreditCardsEnabled: Bool {
        get {
            // setAutofillCreditCardsEnabledAutomaticallyIfNecessary() used here to automatically turn on autofill for people if:
            // 1. They have autofill for credentials enabled
            // 2. The feature flag is enabled
            setAutofillCreditCardsEnabledAutomaticallyIfNecessary()
            return userDefaults?.object(forKey: Keys.autofillCreditCardsEnabled) as? Bool ?? false
        }

        set {
            userDefaults?.set(newValue, forKey: Keys.autofillCreditCardsEnabled)
        }
    }

    @UserDefaultsWrapper(key: .autofillCreditCardsHasBeenEnabledAutomaticallyIfNecessary, defaultValue: false)
    var autofillCreditCardsHasBeenEnabledAutomaticallyIfNecessary: Bool

    @UserDefaultsWrapper(key: .voiceSearchEnabled, defaultValue: false)
    var voiceSearchEnabled: Bool

    func isWidgetInstalled() async -> Bool {
        return await withCheckedContinuation { continuation in
            WidgetCenter.shared.getCurrentConfigurations { result in
                switch result {
                case .success(let configurations):
                    continuation.resume(returning: configurations.count > 0)
                case .failure:
                    continuation.resume(returning: false)
                }
            }
        }
    }

    var cookiePopupPreference: CookiePopupPreference {
        get {
            migrateCookiePopupPreferenceIfNeeded()
            guard let rawValue = cookiePopupStorage.cookiePopupPreference,
                  let preference = CookiePopupPreference(rawValue: rawValue) else {
                return .default
            }
            return preference
        }

        set {
            migrateCookiePopupPreferenceIfNeeded()
            cookiePopupStorage.cookiePopupPreference = newValue.rawValue
        }
    }

    var autoconsentEnabled: Bool {
        get { cookiePopupPreference.isBlockingEnabled }
        set { cookiePopupPreference = newValue ? .default : .off }
    }

    // Only for testing and `DebugViewController` purposes
    func clearAutoconsentUserSetting() {
        autoconsentEnabledSetting = nil
        cookiePopupStorage.cookiePopupPreference = nil
        cookiePopupStorage.didMigrateCookiePopupPreference = false
    }

    @UserDefaultsWrapper(key: .autoconsentEnabled, defaultValue: false)
    private var autoconsentEnabledSetting: Bool?

    private var cookiePopupStorage: any KeyedStoring<CookiePopupProtectionKeys> {
        UserDefaults.app.keyedStoring()
    }

    private func migrateCookiePopupPreferenceIfNeeded() {
        guard cookiePopupStorage.didMigrateCookiePopupPreference != true else { return }

        let migratedPreference: CookiePopupPreference
        if autoconsentEnabledSetting == false {
            migratedPreference = .off
        } else {
            migratedPreference = .default
        }

        cookiePopupStorage.cookiePopupPreference = migratedPreference.rawValue
        cookiePopupStorage.didMigrateCookiePopupPreference = true
    }

    var inspectableWebViewEnabled: Bool {
        get {
            return userDefaults?.object(forKey: DebugKeys.inspectableWebViewsEnabledKey) as? Bool ?? false
        }

        set {
            userDefaults?.set(newValue, forKey: DebugKeys.inspectableWebViewsEnabledKey)
        }
    }

    var shakeToOpenDebugMenuEnabled: Bool {
        get {
            return userDefaults?.object(forKey: DebugKeys.shakeToOpenDebugMenuEnabledKey) as? Bool ?? true
        }

        set {
            userDefaults?.set(newValue, forKey: DebugKeys.shakeToOpenDebugMenuEnabledKey)
        }
    }

    /// Mirrors Simulator Debug → Slow Animations for in-app / on-device use.
    var slowAnimationsEnabled: Bool {
        get {
            return userDefaults?.object(forKey: DebugKeys.slowAnimationsEnabledKey) as? Bool ?? false
        }

        set {
            userDefaults?.set(newValue, forKey: DebugKeys.slowAnimationsEnabledKey)
        }
    }

    /// `CALayer.speed` that approximates the Simulator's typical 10× Slow Animations drag.
    static let slowAnimationsLayerSpeed: Float = 0.1

    var autofillDebugScriptEnabled: Bool {
        get {
            return userDefaults?.object(forKey: DebugKeys.autofillDebugScriptEnabledKey) as? Bool ?? false
        }

        set {
            userDefaults?.set(newValue, forKey: DebugKeys.autofillDebugScriptEnabledKey)
        }
    }

    var contentScopeDebugStateEnabled: Bool {
        get {
            return userDefaults?.object(forKey: DebugKeys.contentScopeDebugStateEnabledKey) as? Bool ?? false
        }

        set {
            userDefaults?.set(newValue, forKey: DebugKeys.contentScopeDebugStateEnabledKey)
        }
    }

    var crashCollectionOptInStatus: CrashCollectionOptInStatus {
        get {
            guard let string = userDefaults?.string(forKey: Keys.crashCollectionOptInStatus),
                  let optInStatus = CrashCollectionOptInStatus(rawValue: string)
            else {
                return .undetermined
            }
            return optInStatus
        }
        set {
            userDefaults?.setValue(newValue.rawValue, forKey: Keys.crashCollectionOptInStatus)
        }
    }
    
    var crashCollectionShouldRevertOptedInStatusTrigger: Int {
        get {
            if let resetTrigger = userDefaults?.integer(forKey: Keys.crashCollectionShouldRevertOptedInStatusTrigger) {
                return resetTrigger
            } else {
                return 0
            }
        }
        set {
            userDefaults?.setValue(newValue, forKey: Keys.crashCollectionShouldRevertOptedInStatusTrigger)
        }
    }
    
    var duckPlayerMode: DuckPlayerMode {
        get {
            if let value = userDefaults?.string(forKey: Keys.duckPlayerMode),
               let mode = DuckPlayerMode(stringValue: value) {
                return mode
            }
            return .alwaysAsk
        }
        set {
            userDefaults?.set(newValue.stringValue, forKey: Keys.duckPlayerMode)
            // Reset Hidden overlay setting when changing Mode
            userDefaults?.set(false, forKey: Keys.duckPlayerAskModeOverlayHidden)
            NotificationCenter.default.post(name: AppUserDefaults.Notifications.duckPlayerSettingsUpdated,
                                            object: duckPlayerMode)
        }
    }
    
    var duckPlayerAskModeOverlayHidden: Bool {
        get {
            if let value = userDefaults?.bool(forKey: Keys.duckPlayerAskModeOverlayHidden) {
                return value
            }
            return false
        }
        set {
            userDefaults?.set(newValue, forKey: Keys.duckPlayerAskModeOverlayHidden)
            NotificationCenter.default.post(name: AppUserDefaults.Notifications.duckPlayerSettingsUpdated,
                                            object: duckPlayerMode)
        }
    }
    
    @UserDefaultsWrapper(key: .duckPlayerOpenInNewTab, defaultValue: true)
    var duckPlayerOpenInNewTab: Bool

    // Duck player native UI    
    @UserDefaultsWrapper(key: .duckPlayerNativeUI, defaultValue: false)
    var duckPlayerNativeUI: Bool
    
    @UserDefaultsWrapper(key: .duckPlayerAutoplay, defaultValue: true)
    var duckPlayerAutoplay: Bool

    @UserDefaultsWrapper(key: .duckPlayerNativeUIWasUsed, defaultValue: false)
    var duckPlayerNativeUIWasUsed: Bool

    @UserDefaultsWrapper(key: .duckPlayerNativeUISettingsMapped, defaultValue: false)
    var duckPlayerNativeUISettingsMapped: Bool

    @UserDefaultsWrapper(key: .duckPlayerWelcomeMessageShown, defaultValue: false)
    var duckPlayerWelcomeMessageShown: Bool

    var duckPlayerNativeUISERPEnabled: Bool {
        get {
            if userDefaults?.object(forKey: Keys.duckPlayerNativeUISERPEnabled) == nil {
                return true
            }
            return userDefaults?.bool(forKey: Keys.duckPlayerNativeUISERPEnabled) ?? true
        }
        set {
            userDefaults?.set(newValue, forKey: Keys.duckPlayerNativeUISERPEnabled)
            NotificationCenter.default.post(name: AppUserDefaults.Notifications.duckPlayerSettingsUpdated,
                                          object: nil)
        }
    }


    var duckPlayerNativeYoutubeMode: NativeDuckPlayerYoutubeMode {
        get {
            if let value = userDefaults?.string(forKey: Keys.duckPlayerNativeYoutubeMode),
               let mode = NativeDuckPlayerYoutubeMode(stringValue: value) {
                return mode
            }
            return .ask
        }
        set {
            userDefaults?.set(newValue.stringValue, forKey: Keys.duckPlayerNativeYoutubeMode)
            userDefaults?.set(false, forKey: Keys.duckPlayerAskModeOverlayHidden)
            NotificationCenter.default.post(name: AppUserDefaults.Notifications.duckPlayerSettingsUpdated,
                                            object: duckPlayerNativeYoutubeMode)
        }
    }

    var duckPlayerPillDismissCount: Int {
        get {
            return userDefaults?.integer(forKey: Keys.duckPlayerPillDismissCount) ?? 0
        }
        set {
            userDefaults?.setValue(newValue, forKey: Keys.duckPlayerPillDismissCount)
            NotificationCenter.default.post(name: AppUserDefaults.Notifications.duckPlayerSettingsUpdated,
                                          object: nil)
        }
    }

    var onboardingUserType: OnboardingUserType {
        get {
            guard let rawValue = userDefaults?.string(forKey: DebugKeys.onboardingIsNewUserKey) else { return .notSet }
            return OnboardingUserType(rawValue: rawValue) ?? .notSet
        }
        set {
            userDefaults?.set(newValue.rawValue, forKey: DebugKeys.onboardingIsNewUserKey)
        }
    }

    var onboardingForceRestorePromptEligible: Bool {
        get {
            userDefaults?.bool(forKey: DebugKeys.onboardingForceRestorePromptEligibleKey) ?? false
        }
        set {
            userDefaults?.set(newValue, forKey: DebugKeys.onboardingForceRestorePromptEligibleKey)
        }
    }

    var onboardingFlowType: OnboardingFlowType? {
        get {
            guard let rawValue = userDefaults?.string(forKey: DebugKeys.onboardingFlowTypeKey) else { return nil }
            return OnboardingFlowType(rawValue: rawValue)
        }
        set {
            userDefaults?.set(newValue?.rawValue, forKey: DebugKeys.onboardingFlowTypeKey)
        }
    }

   var duckPlayerVariant: DuckPlayerVariant {
        get {
            if let value = userDefaults?.string(forKey: Keys.duckPlayerVariant),
               let mode = DuckPlayerVariant(stringValue: value) {
                return mode
            }
            return .classicWeb
        }
        set {
            userDefaults?.set(newValue.stringValue, forKey: Keys.duckPlayerVariant)
            NotificationCenter.default.post(name: AppUserDefaults.Notifications.duckPlayerSettingsUpdated,
                                            object: nil)
        }
    }
    
    var duckPlayerPrimingMessagePresented: Bool {
        get {
            return userDefaults?.bool(forKey: Keys.duckPlayerPrimingMessagePresented) ?? false
        }
        set {
            userDefaults?.set(newValue, forKey: Keys.duckPlayerPrimingMessagePresented)
            NotificationCenter.default.post(name: AppUserDefaults.Notifications.duckPlayerSettingsUpdated,
                                            object: nil)
        }
    }

    @UserDefaultsWrapper(key: .duckPlayerControlsVisible, defaultValue: true)
    var duckPlayerControlsVisible: Bool

    @UserDefaultsWrapper(key: .autoClearAIChatHistory, defaultValue: false)
    var autoClearAIChatHistory: Bool

}

extension AppUserDefaults: AppConfigurationFetchStatistics {
    
    var foregroundStartCount: Int {
        get {
            return userDefaults?.integer(forKey: Keys.foregroundFetchStartCount) ?? 0
        }
        set {
            userDefaults?.setValue(newValue, forKey: Keys.foregroundFetchStartCount)
        }
    }
    
    var foregroundNoDataCount: Int {
        get {
            return userDefaults?.integer(forKey: Keys.foregroundFetchNoDataCount) ?? 0
        }
        set {
            userDefaults?.setValue(newValue, forKey: Keys.foregroundFetchNoDataCount)
        }
    }
    
    var foregroundNewDataCount: Int {
        get {
            return userDefaults?.integer(forKey: Keys.foregroundFetchNewDataCount) ?? 0
        }
        set {
            userDefaults?.setValue(newValue, forKey: Keys.foregroundFetchNewDataCount)
        }
    }
    
    var backgroundStartCount: Int {
        get {
            return userDefaults?.integer(forKey: Keys.backgroundFetchStartCount) ?? 0
        }
        set {
            userDefaults?.setValue(newValue, forKey: Keys.backgroundFetchStartCount)
        }
    }
    
    var backgroundNoDataCount: Int {
        get {
            return userDefaults?.integer(forKey: Keys.backgroundFetchNoDataCount) ?? 0
        }
        set {
            userDefaults?.setValue(newValue, forKey: Keys.backgroundFetchNoDataCount)
        }
    }
    
    var backgroundNewDataCount: Int {
        get {
            return userDefaults?.integer(forKey: Keys.backgroundFetchNewDataCount) ?? 0
        }
        set {
            userDefaults?.setValue(newValue, forKey: Keys.backgroundFetchNewDataCount)
        }
    }

    var backgroundFetchTaskExpirationCount: Int {
        get {
            return userDefaults?.integer(forKey: Keys.backgroundFetchTaskExpirationCount) ?? 0
        }
        set {
            userDefaults?.setValue(newValue, forKey: Keys.backgroundFetchTaskExpirationCount)
        }
    }
}
