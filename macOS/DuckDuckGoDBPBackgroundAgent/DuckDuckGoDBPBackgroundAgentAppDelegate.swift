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

        PixelKit.setUp(dryRun: PixelKitConfig.isDryRun(isProductionBuild: BuildFlags.isProductionBuild),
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
        pixelHandler.fire(.backgroundAgentStarted)

        // prevent agent from running twice
        if let anotherInstance = NSRunningApplication.runningApplications(withBundleIdentifier: Bundle.main.bundleIdentifier!).first(where: { $0 != .current }) {
            Logger.dbpBackgroundAgent.error("Stopping: another instance is running: \(anotherInstance.processIdentifier, privacy: .public).")
            pixelHandler.fire(.backgroundAgentStartedStoppingDueToAnotherInstanceRunning)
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
    private let subscriptionManager: any SubscriptionManager
    private var manager: DataBrokerProtectionAgentManager?
    private let tenantSessionState: TenantSessionState
    private let tenantSessionEvents = PassthroughSubject<TenantSessionEvent, Never>()
    private var tenantSessionAuthorityMonitor: TenantSessionAuthorityMonitor?
    private var authorityChangedObservation: AnyCancellable?

    override init() {

        // Configure Subscription
        Logger.dbpBackgroundAgent.log("Configuring subscription")
        let subscriptionAppGroup = Bundle.main.appGroup(bundle: .subs)
        let subscriptionUserDefaults = UserDefaults(suiteName: subscriptionAppGroup)!
        let subscriptionEnvironment = DefaultSubscriptionManager.getSavedOrDefaultEnvironment(userDefaults: subscriptionUserDefaults)
        let tenantSessionEvents = self.tenantSessionEvents
        subscriptionManager = DefaultSubscriptionManager(keychainType: .dataProtection(.named(subscriptionAppGroup)),
                                                         environment: subscriptionEnvironment,
                                                         userDefaults: subscriptionUserDefaults,
                                                         pixelHandlingSource: .dbp,
                                                         source: .pir,
                                                         tenantSessionEventHandler: { tenantSessionEvents.send($0) })
        tenantSessionState = TenantSessionState(userDefaults: subscriptionUserDefaults)
    }

    @MainActor
    func applicationDidFinishLaunching(_ aNotification: Notification) {
        Logger.dbpBackgroundAgent.log("DuckDuckGoAgent started")

        let configStore = ConfigurationStore()
        let privacyConfigurationManager = DBPPrivacyConfigurationManager()
        let configurationManager = ConfigurationManager(privacyConfigManager: privacyConfigurationManager, fetcher: ConfigurationFetcher(store: configStore, configurationURLProvider: DBPAgentConfigurationURLProvider(), eventMapping: ConfigurationManager.configurationDebugEvents), store: configStore)
        configurationManager.start()
        // Load cached config (if any)
        privacyConfigurationManager.reload(etag: configStore.loadEtag(for: .privacyConfiguration), data: configStore.loadData(for: .privacyConfiguration))

        let authenticationManager = DataBrokerAuthenticationManagerBuilder.buildAuthenticationManager(subscriptionManager: subscriptionManager)

        let tenantSessionState = self.tenantSessionState
        let dbpFeatureFlagger = DBPFeatureFlagger(configurationManager: configurationManager,
                                                  privacyConfigurationManager: privacyConfigurationManager)
        let buildType = StandardApplicationBuildType()
        let wideEvent = WideEvent(
            useMockRequests: buildType.isDebugBuild || buildType.isReviewBuild || buildType.isAlphaBuild,
            featureFlagProvider: dbpFeatureFlagger
        )

        manager = DataBrokerProtectionAgentManagerProvider.agentManager(
            authenticationManager: authenticationManager,
            configurationManager: configurationManager,
            privacyConfigurationManager: privacyConfigurationManager,
            featureFlagger: dbpFeatureFlagger,
            wideEvent: wideEvent,
            vpnBypassService: VPNBypassService(),
            resourceMonitor: dbpFeatureFlagger.isPerformanceMetricsOn ? ResourceMonitor() : nil,
            applicationNameForUserAgentProvider: { WebViewUserAgentProvider.applicationNameForUserAgent },
            isTenantSessionPending: { tenantSessionState.isPendingWhileSignedIn }
        )
        setUpTenantSessionReactions()
        let tenantSessionAuthorityMonitor = self.tenantSessionAuthorityMonitor
        manager?.agentFinishedLaunching(beforeValidation: { await tenantSessionAuthorityMonitor?.checkNow() })

        setupStatusBarMenu()

        // Aligning the environment with the Subscription one
        settings.alignTo(subscriptionEnvironment: subscriptionManager.currentEnvironment)
    }

    // MARK: - Tenant Session

    @MainActor
    private func setUpTenantSessionReactions() {
        let subscriptionManager = self.subscriptionManager
        let tenantSessionState = self.tenantSessionState

        tenantSessionAuthorityMonitor = TenantSessionAuthorityMonitor(
            state: tenantSessionState,
            signaling: DarwinTenantSessionSignaling(),
            getTokenContainer: { try await subscriptionManager.getTokenContainer(policy: $0) },
            onSessionMissing: { [weak self] in
                Logger.dbpBackgroundAgent.log("Tenant session missing after a sign-out, validating the run prerequisites")
                await self?.manager?.revalidateRunPrerequisites()
            })

        authorityChangedObservation = DarwinTenantSessionSignaling().observe(.authorityChanged) { [weak self] in
            Task { @MainActor in
                await self?.revalidateRunPrerequisitesAfterAuthorityChange()
            }
        }

        tenantSessionEvents
            .filter { $0 == .adoptedFromInbox }
            .sink { [weak self] _ in
                Task { @MainActor in
                    Logger.dbpBackgroundAgent.log("Adopted a tenant session, validating the run prerequisites")
                    await self?.manager?.revalidateRunPrerequisites()
                }
            }
            .store(in: &cancellables)
    }

    /// Validates the run prerequisites again when tenants own their token sessions, or when the agent is paused waiting for one.
    /// In `.shared` mode without a pause, the agent keeps today's behaviour.
    @MainActor
    private func revalidateRunPrerequisitesAfterAuthorityChange() async {
        guard tenantSessionState.mode == .owned || manager?.isPausedForTenantSession == true else { return }
        Logger.dbpBackgroundAgent.log("Tenant session authority changed, validating the run prerequisites")
        await manager?.revalidateRunPrerequisites()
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

private extension TenantSessionState {
    /// Whether the PIR agent waits for a token session while the main app is signed in.
    var isPendingWhileSignedIn: Bool {
        mode == .owned && needsSession(.pir) && accountExternalID != nil
    }
}
