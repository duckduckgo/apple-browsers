//
//  Background.swift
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
import AppEnvironment
import Persistence
import ScreenTimeDataCleaner
import WebKit
import FeatureFlags_iOS

/// Represents the state where the app is in the background and not visible to the user.
/// - Usage:
///   - This state is typically associated with the `applicationDidEnterBackground(_:)` method.
///   - The app transitions to this state when it is no longer in the foreground, either due to the user
///     minimizing the app, switching to another app, or locking the device.
struct Background: BackgroundHandling {

    private let lastBackgroundDateStorage: any ThrowingKeyedStoring<IdleReturnLastBackgroundDateKeys>
    private let appDependencies: AppDependencies
    private let sceneDependencies: SceneDependencies
    private let didTransitionFromLaunching: Bool
    /// Passed on to the next foreground, which records the page: drawn by a launch that went to the background first,
    /// or by a warm return's `willLeave`.
    private var drewIdleReturnNewTabPage: Bool
    /// The scene's first screen, when it was deferred and the scene went to the background before any foreground.
    private var pendingInitialView: InitialViewLoader?
    private var services: AppServices { appDependencies.services }

    init(stateContext: Connected.StateContext, lastBackgroundDateStorage: any ThrowingKeyedStoring<IdleReturnLastBackgroundDateKeys>) {
        self.lastBackgroundDateStorage = lastBackgroundDateStorage
        appDependencies = stateContext.appDependencies
        sceneDependencies = stateContext.sceneDependencies
        didTransitionFromLaunching = true
        drewIdleReturnNewTabPage = stateContext.drewIdleReturnNewTabPage
        pendingInitialView = stateContext.pendingInitialView
    }

    init(stateContext: Foreground.StateContext, lastBackgroundDateStorage: any ThrowingKeyedStoring<IdleReturnLastBackgroundDateKeys>) {
        self.lastBackgroundDateStorage = lastBackgroundDateStorage
        appDependencies = stateContext.appDependencies
        sceneDependencies = stateContext.sceneDependencies
        didTransitionFromLaunching = false
        drewIdleReturnNewTabPage = false
    }

    // MARK: - Handle applicationDidEnterBackground(_:) logic here
    func onTransition() {
        Logger.lifecycle.info("\(type(of: self)): \(#function)")

        services.applicationShortcutItemsService.suspend()
        // Skipped while the app is locked: a background launch or leaving at the lock prompt isn't use,
        // so the next return measures from the last real one. Written before `suspend()` locks the app.
        if sceneDependencies.authenticationService.isUnlocked {
            try? lastBackgroundDateStorage.set(Date(), for: \.lastBackgroundDate)
        }
        appDependencies.backgroundTaskManager.startBackgroundTask()

        services.dbpService.onBackground()
        services.vpnService.suspend()
        services.aiChatService.suspend()
        sceneDependencies.authenticationService.suspend()
        sceneDependencies.autoClearService.suspend()
        services.autofillService.suspend()
        services.syncService.suspend()
        services.reportingService.suspend()
        services.eventHubService.suspend()

        appDependencies.mainCoordinator.onBackground()

        cleanScreenTimeDataOniOS26()
    }

    private func cleanScreenTimeDataOniOS26() {
        guard appDependencies.featureFlagger.isFeatureOn(.screenTimeCleaning) else { return }
        guard #available(iOS 26, *) else { return }

        ScreenTimeDataCleaningBackgroundTask().start {
            await ScreenTimeDataCleaner().removeScreenTimeData()
        }
    }

}

// MARK: - Handle application resumption (applicationWillEnterForeground(_:)) logic here
extension Background {

    /// Called when the app is attempting to enter the foreground from the background.
    /// If the app uses the system Face ID lock feature and the user does not authenticate, it will return to the background, triggering `didReturn()`.
    /// Use `didReturn()` to revert any actions performed in `willLeave()`, e.g. suspend services that were resumed (if applicable).
    ///
    /// **Important note**
    /// By default, resume any services in the `onTransition()` method of the `Foreground` state.
    /// Use this method to resume **UI related tasks** that need to be completed promptly, preventing UI glitches when the user first sees the app.
    /// This ensures that the app remains smooth as it enters the foreground.
    func willLeave(actionToHandle: AppAction?) -> any BackgroundHandling {
#if DEBUG || ALPHA
        BrowserPerformanceInterval.resume?.begin()
        BrowserPerformanceInterval.resumeExternal?.begin()
        BrowserPerformanceInterval.resumeKeyboard?.begin()
        BrowserPerformanceInterval.resumeNavigation?.begin()
#endif
        Logger.lifecycle.info("\(type(of: self)): \(#function)")
        
        ThemeManager.shared.updateUserInterfaceStyle()
        var background = self
        let mainCoordinator = appDependencies.mainCoordinator
        if var initialView = pendingInitialView {
            initialView.loadIfPending(hasLaunchAction: actionToHandle != nil)
            background.pendingInitialView = nil
            background.drewIdleReturnNewTabPage = initialView.drewIdleReturnNewTabPage
        } else if mainCoordinator.drawsNewTabPageForIdleReturnOnForeground(
            outcome: appDependencies.idleReturnEvaluator.evaluateReturn(),
            isFeatureOn: appDependencies.featureFlagger.isFeatureOn(.idleReturnNewTabPageOnForeground),
            hasLaunchAction: actionToHandle != nil,
            isTabClearingEnabled: sceneDependencies.autoClearService.isTabClearingEnabled) {
            mainCoordinator.drawNewTabPageForIdleReturnOnForeground()
            background.drewIdleReturnNewTabPage = true
        }
        sceneDependencies.autoClearService.resume()
        services.systemSettingsPiPTutorialService.resume()
        mainCoordinator.controller.prepareFocusedNewTabPageForWarmReturnIfNeeded(
            lastBackgroundDate: (try? lastBackgroundDateStorage.lastBackgroundDate) ?? nil,
            hasCompletedAuthentication: sceneDependencies.authenticationService.hasCompletedAuthentication,
            drewIdleReturnPage: background.drewIdleReturnNewTabPage,
            hasLaunchAction: actionToHandle != nil)
        return background
    }

    /// Called when the app transitions from launching or foreground to background
    /// or when the app fails to wake up from the background (due to system Face ID lock).
    /// This is the counterpart to `willLeave()`.
    ///
    /// Use this method to revert any actions performed in `willLeave` (if applicable).
    func didReturn() {
        Logger.lifecycle.info("\(type(of: self)): \(#function)")
        // Here rather than in `onTransition`, so an activation that iOS aborts back to background also drops its intent mark.
        appDependencies.launchSourceManager.endForeground()
    }

}

extension Background {

    struct StateContext {

        let appDependencies: AppDependencies
        let sceneDependencies: SceneDependencies
        let didTransitionFromLaunching: Bool
        let drewIdleReturnNewTabPage: Bool

    }

    func makeForegroundState(actionToHandle: AppAction?) -> any ForegroundHandling {
        var drewIdleReturnNewTabPage = drewIdleReturnNewTabPage
        // UIKit can activate the scene without `willLeave`, so a deferred first screen is drawn here too.
        if var initialView = pendingInitialView {
            initialView.loadIfPending(hasLaunchAction: actionToHandle != nil)
            drewIdleReturnNewTabPage = initialView.drewIdleReturnNewTabPage
        }
        return Foreground(stateContext: StateContext(appDependencies: appDependencies,
                                                     sceneDependencies: sceneDependencies,
                                                     didTransitionFromLaunching: didTransitionFromLaunching,
                                                     drewIdleReturnNewTabPage: drewIdleReturnNewTabPage),
                          actionToHandle: actionToHandle,
                          lastBackgroundDateStorage: lastBackgroundDateStorage)
    }

    /// Temporary logic to handle cases where the window is disconnected and later reconnected.
    /// Ensures the main coordinator’s main view controller is reattached to the new window.
    /// If confirmed this scenario never occurs, this code should be removed.
    func makeConnectedState(window: UIWindow, actionToHandle: AppAction?) -> any ConnectedHandling {
        Connected(stateContext: Launching.StateContext(appDependencies: appDependencies),
                  actionToHandle: actionToHandle,
                  window: window,
                  lastBackgroundDateStorage: lastBackgroundDateStorage,
                  isReattachingWindow: true)
    }

}

// MARK: - Background tasks

@available(iOS 26, *)
@MainActor
private final class ScreenTimeDataCleaningBackgroundTask {

    private static let name = "Screen Time Data Cleaning"

    private var identifier: UIBackgroundTaskIdentifier = .invalid
    private var cleanupTask: Task<Void, Never>?

    func start(cleanup: @escaping @MainActor @Sendable () async -> Void) {
        identifier = UIApplication.shared.beginBackgroundTask(withName: Self.name) { [weak self] in
            self?.cancel()
        }
        guard identifier != .invalid else { return }

        cleanupTask = Task { @MainActor [self] in
            await cleanup()
            end()
        }
    }

    private func cancel() {
        cleanupTask?.cancel()
        end()
    }

    private func end() {
        cleanupTask = nil
        guard identifier != .invalid else { return }

        UIApplication.shared.endBackgroundTask(identifier)
        identifier = .invalid
    }

}
