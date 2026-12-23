//
//  Foreground.swift
//  DuckDuckGo
//
//  Copyright © 2024 DuckDuckGo. All rights reserved.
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

import UIKit
import BrowserServicesKit
import AppAuthentication
import AppEnvironment
import AppTelemetry
import HangMetrics
import Persistence
import SERPSettings
import PixelKit

private extension BoolFileMarker.Name {
    static let hasSuccessfullyLaunchedBefore = BoolFileMarker.Name(rawValue: "app-launched-successfully")
}

/// Represents the state where the app is in the Foreground and is visible to the user.
/// - Usage:
///   - This state is typically associated with the `applicationDidBecomeActive(_:)` method.
///   - The app transitions to this state after completing the launch process or resuming from the background.
///   - During this state, the app is fully interactive, and the user can engage with the app's UI.
@MainActor
struct Foreground: ForegroundHandling {

    private let appDependencies: AppDependencies
    private let sceneDependencies: SceneDependencies
    var services: AppServices { appDependencies.services }

    /// Indicates whether this is the app's first transition to the foreground after launch.
    /// If you need to differentiate between a cold start and a wake-up from the background, use this flag.
    private let isFirstForeground: Bool

    private let launchAction: LaunchAction
    private let launchActionHandler: LaunchActionHandler
    private let keyboardPresenter: KeyboardPresenter
    private let interactionManager: UIInteractionManager
    private let lastBackgroundDateStorage: any ThrowingKeyedStoring<IdleReturnLastBackgroundDateKeys>
    private let appReturnInstrumentation: AppReturnInstrumentation

    init(stateContext: Connected.StateContext, actionToHandle: AppAction?,
         lastBackgroundDateStorage: any ThrowingKeyedStoring<IdleReturnLastBackgroundDateKeys>) {
        self.init(
            appDependencies: stateContext.appDependencies,
            sceneDependencies: stateContext.sceneDependencies,
            isFirstForeground: true,
            drewIdleReturnNewTabPage: stateContext.drewIdleReturnNewTabPage,
            actionToHandle: actionToHandle,
            lastBackgroundDateStorage: lastBackgroundDateStorage
        )
    }

    init(stateContext: Background.StateContext, actionToHandle: AppAction?,
         lastBackgroundDateStorage: any ThrowingKeyedStoring<IdleReturnLastBackgroundDateKeys>) {
        self.init(
            appDependencies: stateContext.appDependencies,
            sceneDependencies: stateContext.sceneDependencies,
            isFirstForeground: stateContext.didTransitionFromLaunching,
            drewIdleReturnNewTabPage: stateContext.drewIdleReturnNewTabPage,
            actionToHandle: actionToHandle,
            lastBackgroundDateStorage: lastBackgroundDateStorage
        )
    }

    private init(appDependencies: AppDependencies,
                 sceneDependencies: SceneDependencies,
                 isFirstForeground: Bool,
                 drewIdleReturnNewTabPage: Bool,
                 actionToHandle: AppAction?,
                 lastBackgroundDateStorage: any ThrowingKeyedStoring<IdleReturnLastBackgroundDateKeys>) {
        self.appDependencies = appDependencies
        self.sceneDependencies = sceneDependencies
        self.isFirstForeground = isFirstForeground
        self.lastBackgroundDateStorage = lastBackgroundDateStorage
        launchAction = LaunchAction(actionToHandle: actionToHandle,
                                    lastBackgroundDate: (try? lastBackgroundDateStorage.lastBackgroundDate) ?? nil,
                                    isFirstForeground: isFirstForeground,
                                    hasCompletedAuthentication: sceneDependencies.authenticationService.hasCompletedAuthentication)
        appReturnInstrumentation = DefaultAppReturnInstrumentation(
            eligibilityManager: appDependencies.idleReturnEligibilityManager,
            isToggleEnabled: { appDependencies.aiChatSettings.isAIChatSearchInputUserSettingsEnabled }
        )
        let keyboardPresenter = KeyboardPresenter(mainViewController: appDependencies.mainCoordinator.controller,
                                                  foregroundScreen: appDependencies.mainCoordinator.captureIdleReturnForegroundScreen(),
                                                  runOnceModalPromptCloses: { appDependencies.mainCoordinator.runOnceLaunchPromptCloses(while: $0, $1) })
        self.keyboardPresenter = keyboardPresenter
        launchActionHandler = LaunchActionHandler(
            urlHandler: appDependencies.mainCoordinator,
            shortcutItemHandler: appDependencies.mainCoordinator,
            userActivityHandler: appDependencies.mainCoordinator,
            keyboardPresenter: keyboardPresenter,
            launchSourceService: appDependencies.launchSourceManager,
            idleReturnOutcome: appDependencies.idleReturnEvaluator.evaluateReturn(),
            drewNewTabPage: drewIdleReturnNewTabPage,
            idleReturnDelegate: appDependencies.mainCoordinator
        )
        interactionManager = UIInteractionManager(
            authenticationService: sceneDependencies.authenticationService,
            autoClearService: sceneDependencies.autoClearService,
            launchActionHandler: launchActionHandler,
            onboardingPresenter: appDependencies.mainCoordinator
        )
    }

    // MARK: - Handle applicationDidBecomeActive(_:) logic here

    /// **Before adding code here, ensure it does not depend on pending tasks:**
    /// - For web-related tasks: Use `interactionManager.onWebViewReadyForInteractions` (it executes after `AutoClear`)
    /// - For UI-related tasks: Use `interactionManager.onAppReadyForInteractions` (it executes after `AutoClear` and authentication)
    ///
    /// This is **the last moment** for setting up anything. If you need something to happen earlier,
    /// add it to `Launching.swift` -> `init()` and `Background.swift` -> `willLeave()` so it runs both on a cold start and when the app wakes up.
    ///
    /// **Important note**
    /// If your service needs to perform async work, handle it **within the service** instead of spawning `Task {}` blocks here.
    /// This ensures that each service manages its own async execution without unnecessary indirection.
    func onTransition() {
        Logger.lifecycle.info("\(type(of: self)): \(#function)")

        // Close the previous session before foreground work can report another prompt.
        appDependencies.mainCoordinator.promptExposureReporter.appDidEnterForeground()

        configureAppearance()

        let launchSourceManager = appDependencies.launchSourceManager
        launchSourceManager.beginForeground(at: Date())
        switch launchAction {
        case .openURL, .handleShortcutItem, .handleUserActivity:
            launchSourceManager.markOpenedWithIntent()
        case .standardLaunch:
            break
        }
        let foreground = launchSourceManager.currentForeground

        interactionManager.start(
            launchAction: launchAction,
            /// Handle **WebView related logic** here that could be affected by `AutoClear` feature.
            /// This is called when the **app is ready to handle web navigations** after all browser data has been cleared.
            onWebViewReadyForInteractions: {
                if #available(iOS 18.4, *) {
                    appDependencies.mainCoordinator.loadWebExtensionsIfPending()
                }
            },
            /// Handle **UI related logic** here that could be affected by Authentication screen or `AutoClear` feature
            /// This is called when the **app is ready to handle user interactions** after data clear and authentication are complete.
            onAppReadyForInteractions: {
                appDependencies.launchTaskManager.start()

                // Mark that the app has successfully launched at least once
                // This helps distinguish database corruption from fresh installs/restores
                BoolFileMarker(name: .hasSuccessfullyLaunchedBefore)?.mark()
                appDependencies.startupFailureInstrumentation.recordSuccessfulStartup()

                // A launch action may replace a restored NTP, so prepare only after that action has settled.
                appDependencies.mainCoordinator.prepareHomePageMessagesForForegroundIfNeeded()

                services.atRiskSegmentMonitor.evaluateIfNeeded()

                // Present the age request, or failing that any eligible modal prompt
                appDependencies.mainCoordinator.presentLaunchPromptsIfNeeded(in: foreground)
#if DEBUG || ALPHA
                BrowserPerformanceInterval.resume?.end()
#endif
            }
        )

        services.vpnService.resume()
        services.aiChatService.resume()
        services.configurationService.resume()
        services.reportingService.resume()
        services.subscriptionService.resume()
        services.autofillService.resume()
        services.maliciousSiteProtectionService.resume()
        services.segmentSkipPrefixListService.resume()
        services.syncService.resume()
        services.remoteMessagingService.resume()
        services.statisticsService.resume()
        services.launchTimeMetricsService.resume()
        services.hangMetricsService.resume()
        services.defaultBrowserPromptService.resume()
        services.dbpService.resume()
        services.inactivityNotificationSchedulerService.resume()
        services.wideEventService.resume()
        services.eventHubService.resume()
        appDependencies.launchSourceManager.handleAppAction(launchAction)

        appDependencies.mainCoordinator.onForeground(isFirstForeground: isFirstForeground)

        appDependencies.backgroundTaskManager.endBackgroundTask()

        fireAIFeaturesStateDailyPixel()
        fireDuckAISettingsStateDailyPixel()

        appReturnInstrumentation.recordAppForeground(
            lastBackgroundDate: (try? lastBackgroundDateStorage.lastBackgroundDate) ?? nil,
            launchAction: launchAction
        )
    }

    /// Once-daily snapshot of the three AI settings + the derived "no AI" state, across the active base.
    private func fireAIFeaturesStateDailyPixel() {
        let aiChatSettings = appDependencies.aiChatSettings
        let serpSettings = SERPSettingsProvider(aiChatProvider: aiChatSettings)
        serpSettings.keyValueStore = appDependencies.services.keyValueFileStoreService.keyValueFilesStore

        let duckAIEnabled = aiChatSettings.isAIChatEnabled
        let searchAssist = serpSettings.searchAssistFrequency
        let hideAIImages = serpSettings.hideAIGeneratedImages
        let noAI = !duckAIEnabled && searchAssist == .never && hideAIImages

        PixelKit.fire(Pixel.Event.aiFeaturesStateDaily, frequency: .legacyDailyNoSuffix, options: .parameters([
            "duck_ai": duckAIEnabled ? "true" : "false",
            "search_assist": searchAssist.rawValue,
            "hide_ai_images": hideAIImages ? "on" : "off",
            "no_ai": noAI ? "true" : "false"
        ]))
    }

    private func fireDuckAISettingsStateDailyPixel() {
        let tabManager = appDependencies.mainCoordinator.tabManager
        DuckAISettingsStatePixelReporter(
            settings: appDependencies.aiChatSettings,
            featureFlagger: appDependencies.featureFlagger,
            openDuckAITabCount: { tabManager.allTabsModel.tabs.filter(\.isAITab).count }
        ).fireDaily()
    }

    /// Sent on leaving the foreground, apart from the settings snapshot: the hardware keyboard only registers shortly after launch.
    private func fireDuckAIUsageContextDailyPixel() {
        DuckAIUsageContextPixelReporter(usageContextProvider: appDependencies.mainCoordinator.controller.usageContextProvider).fireDaily()
    }

    private func configureAppearance() {
        UILabel.appearance(whenContainedInInstancesOf: [UIAlertController.self]).numberOfLines = 0
    }

    func handle(_ action: AppAction) {
        // Marked on receipt: a link that arrives while authentication is pending is later overwritten in `source` by the captured standard launch.
        appDependencies.launchSourceManager.markOpenedWithIntent()
        switch action {
        case .openURL(let url):
            launchActionHandler.handleLaunchAction(.openURL(url))
        case .handleShortcutItem(let shortcutItem):
            launchActionHandler.handleLaunchAction(.handleShortcutItem(shortcutItem))
        case .handleUserActivity(let userActivity):
            launchActionHandler.handleLaunchAction(.handleUserActivity(userActivity))
        }
    }

}

// MARK: Handle application suspension (applicationWillResignActive(_:))

extension Foreground {

    /// Called when the app is **briefly** paused due to user actions or system interruptions
    /// or when the app is about to move to the background but has not fully transitioned yet.
    ///
    /// **Scenarios when this happens:**
    /// - The user switches to another app or just swipes up to open the App Switcher.
    /// - The app prompts for system authentication (>iOS 18.0), causing a temporary suspension.
    /// - A system alert (e.g., an incoming call or notification) momentarily interrupts the app.
    ///
    /// **Important note**
    /// By default, suspend any services in the `onTransition()` method of the `Background` state.
    /// Show the App Lock cover here so the App Switcher can capture it before the app enters the background.
    func willLeave() {
        Logger.lifecycle.info("\(type(of: self)): \(#function)")
        let isSystemPromptInProgress = UserAuthenticator.isAuthenticationInProgress
            || appDependencies.mainCoordinator.tabManager.isSitePermissionAuthorizationInProgress
        sceneDependencies.authenticationService.showCoverBeforeBackgrounding(isSystemPromptInProgress: isSystemPromptInProgress)
        services.applicationShortcutItemsService.suspend()
    }

    /// Called when the app resumes activity after being **paused** or when transitioning from launching or background.
    /// This is the counterpart to `willLeave()`.
    ///
    /// Use this method to revert any actions performed in `willLeave()` (if applicable).
    func didReturn() {
        Logger.lifecycle.info("\(type(of: self)): \(#function)")
        sceneDependencies.authenticationService.removeCoverAfterInterruption()
        services.applicationShortcutItemsService.resume()
    }

}

// MARK: - StateContext

extension Foreground {

    struct StateContext {

        let appDependencies: AppDependencies
        let sceneDependencies: SceneDependencies

    }

    func makeBackgroundState() -> any BackgroundHandling {
        fireDuckAIUsageContextDailyPixel()
        keyboardPresenter.foregroundDidEnd()
        return Background(stateContext: StateContext(appDependencies: appDependencies,
                                                     sceneDependencies: sceneDependencies),
                          lastBackgroundDateStorage: lastBackgroundDateStorage)
    }

    /// Temporary logic to handle cases where the window is disconnected and later reconnected.
    /// Ensures the main coordinator’s main view controller is reattached to the new window.
    /// If confirmed this scenario never occurs, this code should be removed.
    func makeConnectedState(window: UIWindow, actionToHandle: AppAction?) -> any ConnectedHandling {
        keyboardPresenter.foregroundDidEnd()
        appDependencies.launchSourceManager.endForeground()
        return Connected(stateContext: Launching.StateContext(appDependencies: appDependencies),
                         actionToHandle: actionToHandle,
                         window: window,
                         lastBackgroundDateStorage: lastBackgroundDateStorage,
                         isReattachingWindow: true)
    }

}
