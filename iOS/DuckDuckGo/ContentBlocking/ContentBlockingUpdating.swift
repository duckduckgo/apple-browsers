//
//  ContentBlockingUpdating.swift
//  DuckDuckGo
//
//  Copyright © 2022 DuckDuckGo. All rights reserved.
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
import Foundation
import BrowserServicesKit
import Core
import Combine
import CombineExtensions
import Common
import FeatureFlags_iOS
import PrivacyConfig
import SitePermissions
import WebKit

protocol ContentBlockerRulesManagerProtocol: CompiledRuleListsSource {
    var updatesPublisher: AnyPublisher<ContentBlockerRulesManager.UpdateEvent, Never> { get }
}
extension ContentBlockerRulesManager: ContentBlockerRulesManagerProtocol {}

extension ContentBlockerRulesIdentifier.Difference {
    static let notification = ContentBlockerRulesIdentifier.Difference(rawValue: 1 << 8)
}

public final class ContentBlockingUpdating {

    private typealias Update = ContentBlockerRulesManager.UpdateEvent
    struct NewContent: UserContentControllerNewContent {
        let rulesUpdate: ContentBlockerRulesManager.UpdateEvent
        let sourceProvider: ScriptSourceProviding
        let duckAiNativeStorageHandler: DuckAiNativeStorageHandling?
        let segmentSkipPreferences: SegmentSkipPreferences
        var findInPageImplementation: FindInPageImplementation?
        var sitePermissionsMediaCaptureUserScript: MediaCaptureUserScript?
        var sitePermissionsGeolocationUserScript: GeolocationUserScript?
        var isSitePermissionsEnabled: Bool { sitePermissionsGeolocationUserScript != nil }
        var makeUserScripts: @MainActor (ScriptSourceProviding) -> UserScripts {
            { [duckAiNativeStorageHandler, segmentSkipPreferences, findInPageImplementation, sitePermissionsMediaCaptureUserScript, sitePermissionsGeolocationUserScript, isSitePermissionsEnabled] sourceProvider in
                UserScripts(with: sourceProvider,
                            findInPageImplementation: findInPageImplementation ?? AppDependencyProvider.shared.findInPageImplementation,
                            sitePermissionsEnabled: isSitePermissionsEnabled,
                            mediaCaptureUserScript: sitePermissionsMediaCaptureUserScript,
                            geolocationUserScript: sitePermissionsGeolocationUserScript,
                            duckAiNativeStorageHandler: duckAiNativeStorageHandler,
                            segmentSkipPreferences: segmentSkipPreferences)
            }
        }

        func includingSitePermissionsMediaCapture(_ userScript: MediaCaptureUserScript) -> Self {
            var content = self
            content.sitePermissionsMediaCaptureUserScript = userScript
            return content
        }

        func includingSitePermissionsGeolocation(_ userScript: GeolocationUserScript,
                                                 enabled: Bool) -> Self {
            var content = self
            content.sitePermissionsGeolocationUserScript = enabled ? userScript : nil
            return content
        }
    }

    @Published private var bufferedValue: NewContent?
    private var cancellable: AnyCancellable?
    private let sourceProviderQueue = DispatchQueue(label: "com.duckduckgo.ContentBlockingUpdating.sourceProvider", qos: .userInitiated)

    private(set) var userContentBlockingAssets: AnyPublisher<NewContent, Never>!

    init(userScriptsDependencies: DefaultScriptSourceProvider.Dependencies,
         featureFlagger: FeatureFlagger,
         devicePlatform: DevicePlatformProviding.Type = DevicePlatform.self,
         duckAiNativeStorageHandler: DuckAiNativeStorageHandling? = nil,
         segmentSkipPreferences: SegmentSkipPreferences) {

        let makeValue: (Update, Bool, Bool) -> NewContent = { rulesUpdate, isBrowserUiLockDetectionEnabled, isAppleSurrogateRedirectionEnabled in
            let sourceProvider = DefaultScriptSourceProvider(dependencies: userScriptsDependencies,
                                                             isBrowserUiLockDetectionEnabled: isBrowserUiLockDetectionEnabled,
                                                             isAppleSurrogateRedirectionEnabled: isAppleSurrogateRedirectionEnabled)
            // Every tab shares these, so build them here, off the main thread, rather than when the first tab asks
            sourceProvider.buildContentScopeSources()
            // The rest isn't needed by tabs, so it doesn't hold up this update
            DispatchQueue.global(qos: .utility).async { sourceProvider.buildContentScopeSourcesForOtherWebViews() }
            return NewContent(rulesUpdate: rulesUpdate,
                              sourceProvider: sourceProvider,
                              duckAiNativeStorageHandler: duckAiNativeStorageHandler,
                              segmentSkipPreferences: segmentSkipPreferences,
                              sitePermissionsGeolocationUserScript: nil)
        }

        let webExtensionAvailability = userScriptsDependencies.webExtensionAvailability

        func onNotificationWithInitial(_ name: Notification.Name) -> AnyPublisher<Notification, Never> {
            return NotificationCenter.default.publisher(for: name)
                .prepend([Notification(name: .init(rawValue: "initial"))])
                .eraseToAnyPublisher()
        }

        func combine(_ update: Update, _ notification: Notification) -> Update {
            var changes = update.changes
            changes[notification.name.rawValue] = .notification
            return Update(rules: update.rules, changes: changes, completionTokens: update.completionTokens)
        }

        // Read here, on the main thread, because the flag's updates can arrive on any thread
        let isIphone = devicePlatform.isIphone
        let browserUiLockDetection = featureFlagger.updatesPublisher
            .prepend(())
            .map { isIphone && featureFlagger.isFeatureOn(.hideToolbarsMenuItem) }
            .removeDuplicates()

        // 1. Collect updates from ContentBlockerRulesManager and generate UserScripts based on its output
        cancellable = userScriptsDependencies.contentBlockingManager.updatesPublisher
            // regenerate UserScripts on:
            // prefs changes notifications with initially published value for combineLatest to work.
            // Not all of these will trigger Tab reload,
            // refer TabViewController.swift:2116 for the list of notifications triggering reload
            .combineLatest(onNotificationWithInitial(UserDefaultsFireproofing.Notifications.loginDetectionStateChanged), combine)
            .combineLatest(onNotificationWithInitial(AppUserDefaults.Notifications.doNotSellStatusChange), combine)
            .combineLatest(onNotificationWithInitial(AppUserDefaults.Notifications.autofillEnabledChange), combine)
            .combineLatest(onNotificationWithInitial(AppUserDefaults.Notifications.didVerifyInternalUser), combine)
            .combineLatest(onNotificationWithInitial(ConfigurationManager.didUpdateTrackerDependencies)
                .receive(on: DispatchQueue.main), combine)
            .combineLatest(onNotificationWithInitial(AppUserDefaults.Notifications.autofillDebugScriptToggled), combine)
            .combineLatest(onNotificationWithInitial(AppUserDefaults.Notifications.contentScopeDebugStateToggled), combine)
            // and when the toolbar menu flag changes, because the shared isolated script's config carries browserUiLock's state
            .combineLatest(browserUiLockDetection)
            // DefaultScriptSourceProvider instance should be created once per rules/config change and fed into UserScripts initialization.
            // Most of these notifications are posted on the main thread, and building a provider enrolls experiments and
            // generates the Content Scope Scripts sources, which takes tens of milliseconds, so build it in the background.
            // Surrogate redirection depends on the extensions WebKit has loaded, which is main-actor state, and upstream
            // values can arrive on any thread, so read it on the main thread before moving to the background.
            .receive(on: DispatchQueue.main)
            .map { ($0, $1, webExtensionAvailability?.isAppleSurrogateRedirectionEnabled == true) }
            .receive(on: sourceProviderQueue)
            .map { makeValue($0, $1, $2) }
            .receive(on: DispatchQueue.main)
            .assign(to: \.bufferedValue, onWeaklyHeld: self) // buffer latest update value

        // 2. Publish ContentBlockingAssets(Rules+Scripts) for WKUserContentController per subscription
        self.userContentBlockingAssets = $bufferedValue
            .compactMap { $0 } // drop initial nil
            .eraseToAnyPublisher()

    }

    func stopUpdates() {
        cancellable?.cancel()
        cancellable = nil
    }

}
