//
//  DuckDuckGoDBPBackgroundAgentAppDelegate.swift
//
//  Copyright © 2023 DuckDuckGo. All rights reserved.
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

import AppKitExtensions

import Cocoa
import Combine
import Common
import ServiceManagement
import DataBrokerProtection_macOS
import DataBrokerProtectionCore
import BrowserServicesKit
import PixelKit
import WideEvent
import PrivacyConfig
import Networking
import Subscription
import os.log
import Configuration
import FeatureFlags_macOS

@objc(Application)
final class DuckDuckGoDBPBackgroundAgentApplication: NSApplication {
    private let _delegate: DuckDuckGoDBPBackgroundAgentAppDelegate // swiftlint:disable:this weak_delegate

    override init() {
        Logger.dbpBackgroundAgent.log("🟢 Starting: \(NSRunningApplication.current.processIdentifier, privacy: .public)")
        let channel: String? = {
            guard let appConfigDefaults = UserDefaults(suiteName: Bundle.main.appGroup(bundle: .appConfiguration)) else {
                return nil
            }
            let internalUserDecider = DefaultInternalUserDecider(store: appConfigDefaults)
            return StandardApplicationBuildType().channelName(isInternalUser: internalUserDecider.isInternalUser)
        }()
        let userAgent = UserAgent.duckDuckGoUserAgent()

        let standaloneDebugLaunch: Bool
        #if DEBUG && PIR_DEBUG_TOOLING
        standaloneDebugLaunch = DebugModeLaunchConfiguration.isRequested()
        #else
        standaloneDebugLaunch = false
        #endif
        PixelKit.setUp(dryRun: standaloneDebugLaunch || PixelKitConfig.isDryRun(isProductionBuild: BuildFlags.isProductionBuild),
                       appVersion: AppVersion.shared.versionNumber,
                       source: "dbpBackgroundAgent",
                       session: "dbp-agent",
                       channel: channel,
                       defaultHeaders: [:],
                       defaults: UserDefaults.standard) { (pixelName: String, headers: [String: String], parameters: [String: String], _, _, onComplete: @escaping (Bool, Error?) -> Void) in

            let url = URL.pixelUrl(forPixelNamed: pixelName)
            let apiHeaders = APIRequest.Headers(userAgent: userAgent, additionalHeaders: headers)
            let configuration = APIRequest.Configuration(url: url, method: .get, queryParameters: parameters, headers: apiHeaders)
            let request = APIRequest(configuration: configuration)

            request.fetch { _, error in
                onComplete(error == nil, error)
            }
        }

        let pixelHandler = DataBrokerProtectionMacOSPixelsHandler()
        if !standaloneDebugLaunch { pixelHandler.fire(.backgroundAgentStarted) }

        // prevent agent from running twice
        if !standaloneDebugLaunch, let anotherInstance = NSRunningApplication.runningApplications(withBundleIdentifier: Bundle.main.bundleIdentifier!).first(where: { $0 != .current }) {
            Logger.dbpBackgroundAgent.error("Stopping: another instance is running: \(anotherInstance.processIdentifier, privacy: .public).")
            if !standaloneDebugLaunch { pixelHandler.fire(.backgroundAgentStartedStoppingDueToAnotherInstanceRunning) }
            exit(0)
        }

        _delegate = DuckDuckGoDBPBackgroundAgentAppDelegate()
        super.init()
        self.delegate = _delegate
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

}

@main
final class DuckDuckGoDBPBackgroundAgentAppDelegate: NSObject, NSApplicationDelegate {
    private let settings = DataBrokerProtectionSettings(defaults: .dbp)
    private var cancellables = Set<AnyCancellable>()
    private var statusBarMenu: StatusBarMenu?
    private let subscriptionManager: any SubscriptionStatusProviding & SubscriptionAccessTokenProviding
    private let subscriptionEnvironment: SubscriptionEnvironment
    private var manager: DataBrokerProtectionAgentManager?
    #if DEBUG && PIR_DEBUG_TOOLING
    private var standaloneDebugServer: StandalonePIRDebugServer?
    #endif

    override init() {
        // Configure Subscription
        Logger.dbpBackgroundAgent.log("Configuring subscription")
        let subscriptionAppGroup = Bundle.main.appGroup(bundle: .subs)
        let subscriptionUserDefaults = UserDefaults(suiteName: subscriptionAppGroup)!
        let subscriptionEnvironment = DefaultSubscriptionManager.getSavedOrDefaultEnvironment(userDefaults: subscriptionUserDefaults)
        self.subscriptionEnvironment = subscriptionEnvironment
        subscriptionManager = SubscriptionFactory.makePIRAgent(
            environment: subscriptionEnvironment,
            keychainType: .dataProtection(.named(subscriptionAppGroup)),
            userDefaults: subscriptionUserDefaults,
            userAgent: UserAgent.duckDuckGoUserAgent(),
            pixelHandler: SubscriptionPixelHandler(source: .dbp, pixelKit: PixelKit.shared),
            wideEvent: WideEvent(isDevMode: !BuildFlags.isProductionBuild,
                                 featureFlagProvider: AllEnabledWideEventFeatureFlagProvider()))
        super.init()
    }

    @MainActor
    func applicationDidFinishLaunching(_ aNotification: Notification) {
        Logger.dbpBackgroundAgent.log("DuckDuckGoAgent started")
        #if DEBUG && PIR_DEBUG_TOOLING
        if DebugModeLaunchConfiguration.isRequested() {
            do {
                guard let configuration = try DebugModeLaunchConfiguration.parse() else {
                    throw DebugModeLaunchConfiguration.ConfigurationError.invalidInstanceID
                }
                let privacy = DBPPrivacyConfigurationManager()
                let store = ConfigurationStore()
                let manager = ConfigurationManager(privacyConfigManager: privacy,
                                                         fetcher: ConfigurationFetcher(store: store, configurationURLProvider: DBPAgentConfigurationURLProvider(),
                                                                                       eventMapping: ConfigurationManager.configurationDebugEvents), store: store)
                privacy.reload(etag: store.loadEtag(for: .privacyConfiguration), data: store.loadData(for: .privacyConfiguration))
                let flags = DBPFeatureFlagger(configurationManager: manager, privacyConfigurationManager: privacy)
                standaloneDebugServer = try StandalonePIRDebugServer(subscriptionManager: subscriptionManager,
                                                                     subscriptionEnvironment: subscriptionEnvironment,
                                                                     featureFlagger: flags,
                                                                     privacyConfigManager: privacy, configuration: configuration)
            } catch let error as DebugModeLaunchConfiguration.ConfigurationError {
                Logger.dbpBackgroundAgent.error("Standalone PIR debug launch rejected: \(error.rawValue, privacy: .public)")
                NSApp.terminate(nil)
            } catch {
                Logger.dbpBackgroundAgent.error("Standalone PIR debug server failed to start: serverInitializationFailed")
                NSApp.terminate(nil)
            }
            return
        }
        #endif

        let configStore = ConfigurationStore()
        let privacyConfigurationManager = DBPPrivacyConfigurationManager()
        let configurationManager = ConfigurationManager(privacyConfigManager: privacyConfigurationManager, fetcher: ConfigurationFetcher(store: configStore, configurationURLProvider: DBPAgentConfigurationURLProvider(), eventMapping: ConfigurationManager.configurationDebugEvents), store: configStore)
        configurationManager.start()
        // Load cached config (if any)
        privacyConfigurationManager.reload(etag: configStore.loadEtag(for: .privacyConfiguration), data: configStore.loadData(for: .privacyConfiguration))

        let authenticationManager = DataBrokerAuthenticationManagerBuilder.buildAgentAuthenticationManager(subscriptionManager: subscriptionManager,
                                                                                                        subscriptionEnvironment: subscriptionEnvironment)

        let dbpFeatureFlagger = DBPFeatureFlagger(configurationManager: configurationManager,
                                                  privacyConfigurationManager: privacyConfigurationManager)
        let wideEvent = WideEvent(
            isDevMode: !BuildFlags.isProductionBuild,
            featureFlagProvider: dbpFeatureFlagger
        )

        manager = DataBrokerProtectionAgentManagerProvider.agentManager(
            authenticationManager: authenticationManager,
            configurationManager: configurationManager,
            privacyConfigurationManager: privacyConfigurationManager,
            featureFlagger: dbpFeatureFlagger,
            wideEvent: wideEvent,
            vpnBypassService: VPNBypassService(),
            resourceMonitor: ResourceMonitor()
        )
        manager?.agentFinishedLaunching()

        setupStatusBarMenu()

        // Aligning the environment with the Subscription one
        settings.alignTo(subscriptionEnvironment: subscriptionEnvironment)
    }

    @MainActor
    private func setupStatusBarMenu() {
        statusBarMenu = StatusBarMenu()

        if settings.showInMenuBar {
            statusBarMenu?.show()
        } else {
            statusBarMenu?.hide()
        }

        settings.showInMenuBarPublisher.sink { [weak self] showInMenuBar in
            Task { @MainActor in
                if showInMenuBar {
                    self?.statusBarMenu?.show()
                } else {
                    self?.statusBarMenu?.hide()
                }
            }
        }.store(in: &cancellables)
    }
}
