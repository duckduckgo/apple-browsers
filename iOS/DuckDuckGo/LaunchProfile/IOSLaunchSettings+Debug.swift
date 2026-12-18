//
//  IOSLaunchSettings+Debug.swift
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

#if DEBUG || ALPHA

import AIChat
import BrowserServicesKit
import Configuration
import Core
import DDGSync
import Foundation
import LaunchProfile
import Onboarding
import Persistence
import PrivacyConfig
import Subscription

/// Debug menu options, written through the same stores the Debug menu writes. They persist like a Debug menu change.
extension IOSLaunchSettings {

    static func debugMenu(appSettings: AppSettings,
                          appDefaults: UserDefaults,
                          aiChatDebugSettings: AIChatDebugSettingsHandling,
                          statistics: StatisticsUserDefaults,
                          customConfigurationURLs urlStore: CustomConfigurationURLStoring,
                          appKeyValueStore: @escaping () throws -> ThrowingKeyValueStoring,
                          keyValueStore: @escaping () throws -> ThrowingKeyValueStoring,
                          domainsProtectionStore: DomainsProtectionStore) -> [LaunchSetting] {
        [onboardingUserType(appSettings),
         onboardingFlowType(appSettings),
         onboardingForceRestorePromptEligible(appSettings),
         duckAICustomURL(aiChatDebugSettings),
         idleReturnThreshold(appDefaults.keyedStoring()),
         duoSupportVerticalBarControls(appDefaults.keyedStoring()),
         duoSupportInnerScreenVerticalBar(appDefaults.keyedStoring()),
         syncEnvironment(appDefaults),
         daysSinceInstall(statistics),
         resetToolbarRevealTip(appDefaults),
         protectedDomains(domainsProtectionStore)]
        + atRiskSegmentFakes(appDefaults.keyedStoring())
        + customConfigurationURLs(urlStore)
        + subscriptionTokenRefresh(appKeyValueStore)
        + [subscriptionSimulatedState(appKeyValueStore)]
        + segmentSkipAnalytics(keyValueStore)
    }

    /// The same stored flags as the Segment Skip section of the Ad Blocking debug screen.
    static func segmentSkipAnalytics(_ keyValueStore: @escaping () throws -> ThrowingKeyValueStoring) -> [LaunchSetting] {
        [LaunchSetting("debug.segmentSkip.analyticsEnabled",
                       summary: "Stores the Segment Skip analytics consent.") { (isOn: Bool) in
            SegmentSkipPreferences(store: try keyValueStore()).analyticsEnabled = isOn
        },
         LaunchSetting("debug.segmentSkip.shouldHideDisclosure",
                       summary: "Pins the Segment Skip analytics disclaimer hidden (true) or shown (false).") { (isHidden: Bool) in
            SegmentSkipPreferences(store: try keyValueStore()).shouldHideDisclosure = isHidden
        }]
    }

    static func resetToolbarRevealTip(_ appDefaults: UserDefaults) -> LaunchSetting {
        LaunchSetting("debug.resetToolbarRevealTip",
                      summary: "Resets the toolbar reveal tip before the next eligible toolbar hide.") { (shouldReset: Bool) in
            if shouldReset {
                ToolbarRevealTipPresenter.requestReset(in: appDefaults)
            }
        }
    }

    static func protectedDomains(_ store: DomainsProtectionStore) -> LaunchSetting {
        LaunchSetting("debug.trackingProtection.protectedDomains",
                      summary: "Removes the listed domains from the unprotected sites list.") { (domains: [String]) in
            for domain in domains {
                store.enableProtection(forDomain: domain)
            }
        }
    }

    static func onboardingUserType(_ settings: AppSettings) -> LaunchSetting {
        .choice("debug.onboarding.userType",
                summary: "Treats this install as new or returning during onboarding.",
                options: OnboardingUserType.allCases,
                name: \.rawValue) { userType in
            var settings = settings
            settings.onboardingUserType = userType
        }
    }

    static func onboardingFlowType(_ settings: AppSettings) -> LaunchSetting {
        let flows: [OnboardingFlowType] = [.default, .duckAI]
        return .choice("debug.onboarding.flowType",
                       summary: "Forces this onboarding flow.",
                       options: flows,
                       name: \.rawValue) { flow in
            var settings = settings
            settings.onboardingFlowType = flow
        }
    }

    static func onboardingForceRestorePromptEligible(_ settings: AppSettings) -> LaunchSetting {
        LaunchSetting("debug.onboarding.forceRestorePromptEligible",
                      summary: "Shows the sync restore prompt to returning users without a preserved sync account.") { (isOn: Bool) in
            var settings = settings
            settings.onboardingForceRestorePromptEligible = isOn
        }
    }

    static func duckAICustomURL(_ debugSettings: AIChatDebugSettingsHandling) -> LaunchSetting {
        LaunchSetting("debug.duckAI.customURL",
                      summary: "Loads Duck.ai from this URL instead of duck.ai.",
                      validate: requireWebPage,
                      write: { (url: URL) in
            var debugSettings = debugSettings
            debugSettings.customURL = url.absoluteString
        })
    }

    static func idleReturnThreshold(_ storage: any KeyedStoring<IdleReturnDebugOverridesKeys>) -> LaunchSetting {
        LaunchSetting("debug.idleReturnThresholdSeconds",
                      summary: "Seconds in the background after which the app returns to a new tab page.",
                      validate: { (seconds: Int) in
            guard seconds > 0 else { throw LaunchSettingInvalidValue("use a number of seconds above 0.") }
        }, write: { storage.thresholdSecondsOverride = $0 })
    }

    static func duoSupportVerticalBarControls(_ storage: any KeyedStoring<DuoSupportDebugKeys>) -> LaunchSetting {
        LaunchSetting("debug.duoSupport.verticalBarControls",
                      summary: "Whether iPhone Duo hosts browser controls in the vertical status bar, as Debug > Duo Support sets it.") { (isOn: Bool) in
            storage.verticalBarControls = isOn
        }
    }

    static func duoSupportInnerScreenVerticalBar(_ storage: any KeyedStoring<DuoSupportDebugKeys>) -> LaunchSetting {
        LaunchSetting("debug.duoSupport.innerScreenVerticalBar",
                      summary: "Whether iPhone Duo keeps the vertical status bar on the inner screen, as Debug > Duo Support sets it.") { (isOn: Bool) in
            storage.innerScreenVerticalBar = isOn
        }
    }

    static func daysSinceInstall(_ statistics: StatisticsUserDefaults) -> LaunchSetting {
        LaunchSetting("debug.daysSinceInstall",
                      summary: "Sets the install date this many days back, like Remote Messaging's \"Set Days Since Installed\".",
                      validate: { (days: Int) in
            guard days >= 0 else { throw LaunchSettingInvalidValue("use 0 or more days.") }
        }, write: { (days: Int) in
            statistics.installDate = Calendar.current.date(byAdding: .day, value: -days, to: Date())
        })
    }

    static func atRiskSegmentFakes(_ storage: any KeyedStoring<AtRiskSegmentDebugOverridesKeys>) -> [LaunchSetting] {
        let defaultBrowserOptions: [Bool?] = [nil, false, true]
        return [
            LaunchSetting("debug.atRiskSegments.installAgeDays",
                          summary: "At-risk segments use this install age instead of the real one, or \"actual\".",
                          validate: { (value: AtRiskSegmentInstallAgeLaunchValue) in
                if case .days(let days) = value, days < 0 {
                    throw LaunchSettingInvalidValue("use 0 or more days.")
                }
            }, write: { value in
                switch value {
                case .actual: storage.installAgeDays = nil
                case .days(let days): storage.installAgeDays = days
                }
            }),
            .choice("debug.atRiskSegments.defaultBrowser",
                    summary: "At-risk segments use this default-browser answer instead of asking the system.",
                    options: defaultBrowserOptions,
                    name: { isDefault in
                switch isDefault {
                case .none: "actual"
                case .some(false): "notDefault"
                case .some(true): "default"
                }
            }, write: { storage.isDefaultBrowser = $0 }),
            LaunchSetting("debug.atRiskSegments.activeDays",
                          summary: "At-risk segments treat these days before today (0–27) as active instead of the real history, or \"actual\".",
                          validate: { (value: AtRiskSegmentActiveDaysLaunchValue) in
                if case .days(let days) = value, !days.allSatisfy(AtRiskSegmentWindow.all.contains) {
                    throw LaunchSettingInvalidValue("use days from 0 to 27.")
                }
            }, write: { value in
                switch value {
                case .actual: storage.activeDayOffsets = nil
                case .days(let days): storage.activeDayOffsets = days.sorted()
                }
            })
        ]
    }

    enum AtRiskSegmentInstallAgeLaunchValue: Decodable {
        case actual
        case days(Int)

        init(from decoder: Decoder) throws {
            let container = try decoder.singleValueContainer()
            if let days = try? container.decode(Int.self) {
                self = .days(days)
            } else if try container.decode(String.self) == "actual" {
                self = .actual
            } else {
                throw LaunchSettingInvalidValue("use \"actual\" or 0 or more days.")
            }
        }
    }

    enum AtRiskSegmentActiveDaysLaunchValue: Decodable {
        case actual
        case days([Int])

        init(from decoder: Decoder) throws {
            let container = try decoder.singleValueContainer()
            if let days = try? container.decode([Int].self) {
                self = .days(days)
            } else if try container.decode(String.self) == "actual" {
                self = .actual
            } else {
                throw LaunchSettingInvalidValue("use \"actual\" or a list of days from 0 to 27.")
            }
        }
    }

    static func syncEnvironment(_ appDefaults: UserDefaults) -> LaunchSetting {
        let environments: [ServerEnvironment] = [.production, .development]
        return .choice("debug.syncEnvironment",
                       summary: "Sync server the app talks to. Use it signed out of Sync: an existing account stays on its server.",
                       options: environments,
                       name: \.description) { environment in
            appDefaults.set(environment.description, forKey: UserDefaultsWrapper<String>.Key.syncEnvironment.rawValue)
        }
    }

    /// Only internal users get the token refresh overrides; see `SubscriptionTokenRefreshIntervals`.
    static func subscriptionTokenRefresh(_ store: @escaping () throws -> ThrowingKeyValueStoring) -> [LaunchSetting] {
        [LaunchSetting("debug.subscription.tokenRefreshAgeSeconds",
                       summary: "Refreshes the subscription token once its refresh token is this many seconds old, instead of 15 days.",
                       requires: requiresInternalUser,
                       validate: requirePositiveSeconds,
                       write: { (seconds: Int) in
            SubscriptionTokenRefreshDebugSettings(keyValueStore: try store()).maxRefreshTokenAgeOverride = TimeInterval(seconds)
        }),
         LaunchSetting("debug.subscription.tokenRefreshRetrySeconds",
                       summary: "Retries a failed subscription token refresh after this many seconds, instead of 6 hours.",
                       requires: requiresInternalUser,
                       validate: requirePositiveSeconds,
                       write: { (seconds: Int) in
            SubscriptionTokenRefreshDebugSettings(keyValueStore: try store()).retryIntervalOverride = TimeInterval(seconds)
        })]
    }

    /// Only internal users see the simulated state; see `SubscriptionStateSimulator`.
    static func subscriptionSimulatedState(_ store: @escaping () throws -> ThrowingKeyValueStoring) -> LaunchSetting {
        let names = SimulatedSubscriptionState.allCases.map(\.rawValue) + ["none"]
        return LaunchSetting("debug.subscription.simulatedState",
                             summary: "Shows this fake subscription state in Settings instead of the real one. One of: \(names.joined(separator: ", ")).",
                             requires: requiresInternalUser,
                             parse: { (name: String) -> SimulatedSubscriptionState? in
            guard name != "none" else { return nil }
            guard let state = SimulatedSubscriptionState(rawValue: name) else {
                throw LaunchSettingInvalidValue("use one of \(names.joined(separator: ", ")).")
            }
            return state
        }, write: { state in
            SubscriptionStateSimulator(keyValueStore: try store(), isAllowed: { true }).simulatedState = state
        })
    }

    private static func requirePositiveSeconds(_ seconds: Int) throws {
        guard seconds > 0 else { throw LaunchSettingInvalidValue("use a number of seconds above 0.") }
    }

    /// Only internal users load configuration from custom URLs.
    static func customConfigurationURLs(_ store: CustomConfigurationURLStoring) -> [LaunchSetting] {
        Configuration.allCases.map { configuration in
            LaunchSetting("debug.configURLs.\(configuration.rawValue)",
                          summary: "Loads \(configuration.rawValue) from this URL on every launch until the Debug menu clears it or the app is reinstalled.",
                          requires: requiresInternalUser,
                          validate: requireWebPage,
                          write: { (url: URL) in
                var store = store
                store[keyPath: customURLKeyPath(for: configuration)] = url
            })
        }
    }

    private static func customURLKeyPath(for configuration: Configuration) -> WritableKeyPath<CustomConfigurationURLStoring, URL?> {
        switch configuration {
        case .bloomFilterBinary: \.customBloomFilterBinaryURL
        case .bloomFilterSpec: \.customBloomFilterSpecURL
        case .bloomFilterExcludedDomains: \.customBloomFilterExcludedDomainsURL
        case .privacyConfiguration: \.customPrivacyConfigurationURL
        case .surrogates: \.customSurrogatesURL
        case .trackerDataSet: \.customTrackerDataSetURL
        case .remoteMessagingConfig: \.customRemoteMessagingConfigURL
        }
    }
}

#endif
