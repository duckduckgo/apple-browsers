//
//  KeyboardPresenter.swift
//  DuckDuckGo
//
//  Copyright © 2025 DuckDuckGo. All rights reserved.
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
import UIKit
import AppTelemetry
import PixelKit

@MainActor
protocol KeyboardPresenting {

    func showKeyboardOnLaunch(lastBackgroundDate: Date?, hasCompletedAuthentication: Bool, isAfterIdleReturn: Bool)
    func showKeyboardOnNewTabPageCreated()
    func appOpenKeyboardDeclined()

}

@MainActor
protocol AppOpenKeyboardHandling: AnyObject {
    var isNewTabPageVisible: Bool { get }
    var hasInlineNewTabPageInput: Bool { get }
    var appOpenKeyboardRequestID: UUID { get }
    func runWhenAppOpenKeyboardWindowVisible(_ handler: @escaping () -> Void)
    var presentedViewController: UIViewController? { get }
    func closeScreensOverNewTabPageForIdleReturn(screenLeftOpen: UIViewController?, completion: @escaping () -> Void)
    func showKeyboardOnAppOpenIfAllowed(completion: @escaping (Bool) -> Void)
    func retractStagedNewTabPageFocus()
    func retractAppOpenNewTabPageFocus()
}

/// Keyboard behavior on New Tab Pages: an NTP shows the keyboard when New Tab is on, unless the user
/// dismissed it or onboarding is running. Callers check onboarding, which after Fire they pass in.
struct NewTabPageKeyboardPolicy {

    private static let appOpenBackgroundThreshold = TimeInterval(20)

    let onNewTab: Bool
    let onAppLaunch: Bool

    /// `nil` means a cold start. Until App Lock is first unlocked, a return still counts as that cold start,
    /// so backgrounding the lock screen briefly doesn't use it up.
    static func isAppOpen(lastBackgroundDate: Date?, hasCompletedAuthentication: Bool = true, now: Date = Date()) -> Bool {
        guard hasCompletedAuthentication, let lastBackgroundDate else { return true }
        return now.timeIntervalSince(lastBackgroundDate) > appOpenBackgroundThreshold
    }

    /// A return focuses its page when it counts as an app open, or when it drew the idle return page,
    /// which takes New Tab behavior without the app-open time threshold.
    static func focusesOnReturn(lastBackgroundDate: Date?,
                                hasCompletedAuthentication: Bool,
                                drewIdleReturnPage: Bool,
                                now: Date = Date()) -> Bool {
        drewIdleReturnPage
            || isAppOpen(lastBackgroundDate: lastBackgroundDate, hasCompletedAuthentication: hasCompletedAuthentication, now: now)
    }

    /// New Tab alone decides on an NTP; App Launch keeps its meaning for other tabs.
    func showsKeyboardOnAppOpen(onNewTabPage: Bool) -> Bool {
        onNewTabPage ? onNewTab : onAppLaunch
    }

    /// Capture before a tab switch programmatically dismisses the input; only actual focus is retained.
    func rememberInputFocusForTabSwitch(on tab: Tab, isInputFocused: Bool) {
        tab.wasInputFocusedBeforeTabSwitch = tab.isHomeTab && isInputFocused
    }

    /// A swipe preserves the page's previous focus without counting as a new keyboard landing.
    func shouldRestoreInputFocusOnTabSwipe(on tab: Tab) -> Bool {
        tab.isHomeTab && tab.wasInputFocusedBeforeTabSwitch
    }

    /// Whether an inline New Tab Page is certain enough to take focus at app open to draw its focused layout
    /// before the app-open keyboard flow runs. Launch actions and automatic clearing are decided later,
    /// and clearing re-attaches the page, so they opt out.
    func presentsFocusedLayoutBeforeAppOpen(hasInlineInput: Bool,
                                            isHeldForOnboarding: Bool,
                                            isBlockedByDialog: Bool,
                                            isAutoClearEnabled: Bool,
                                            hasLaunchAction: Bool) -> Bool {
        hasInlineInput && onNewTab && !isHeldForOnboarding && !isBlockedByDialog && !isAutoClearEnabled && !hasLaunchAction
    }

    /// After Fire, New Tab decides unless onboarding is still running. A burned Duck.ai chat reopens
    /// as a new chat that owns its input.
    func showsKeyboardAfterFire(onDuckAITab: Bool, stillOnboarding: Bool) -> Bool {
        onNewTab && !onDuckAITab && !stillOnboarding
    }

}

extension NewTabPageKeyboardPolicy {

    init(settings: KeyboardSettings = KeyboardSettings()) {
        self.init(onNewTab: settings.onNewTab, onAppLaunch: settings.onAppLaunch)
    }

}

final class KeyboardPresenter: KeyboardPresenting {

    private let mainViewController: any AppOpenKeyboardHandling
    private let runOnceModalPromptCloses: (@escaping @MainActor () -> Bool, @escaping @MainActor () -> Void) -> Bool
    private let pixelFiring: (any PixelKitFiring)?
    private let onAppLaunch: () -> Bool
    private let scheduleForInlinePage: (@escaping () -> Void) -> Void
    private let scheduleAfterPrompt: (@escaping () -> Void) -> Void
    private let schedule: (@escaping () -> Void) -> Void
    private var hasForegroundEnded = false
    private let foregroundScreen: IdleReturnForegroundScreen

    init(mainViewController: any AppOpenKeyboardHandling,
         foregroundScreen: IdleReturnForegroundScreen,
         runOnceModalPromptCloses: @escaping (@escaping @MainActor () -> Bool, @escaping @MainActor () -> Void) -> Bool,
         pixelFiring: (any PixelKitFiring)? = PixelKit.shared,
         onAppLaunch: @escaping () -> Bool = { KeyboardSettings().onAppLaunch },
         scheduleForInlinePage: @escaping (@escaping () -> Void) -> Void = { DispatchQueue.main.async(execute: $0) },
         scheduleAfterPrompt: @escaping (@escaping () -> Void) -> Void = { DispatchQueue.main.asyncAfter(deadline: .now() + 0.3, execute: $0) },
         schedule: @escaping (@escaping () -> Void) -> Void = { DispatchQueue.main.asyncAfter(deadline: .now() + 0.1, execute: $0) }) {
        self.mainViewController = mainViewController
        self.runOnceModalPromptCloses = runOnceModalPromptCloses
        self.pixelFiring = pixelFiring
        self.onAppLaunch = onAppLaunch
        self.scheduleForInlinePage = scheduleForInlinePage
        self.scheduleAfterPrompt = scheduleAfterPrompt
        self.schedule = schedule
        self.foregroundScreen = foregroundScreen
    }

    func showKeyboardOnLaunch(lastBackgroundDate: Date? = nil, hasCompletedAuthentication: Bool = true, isAfterIdleReturn: Bool = false) {
        let onAppLaunch = onAppLaunch()
        let isAppOpen = NewTabPageKeyboardPolicy.isAppOpen(lastBackgroundDate: lastBackgroundDate,
                                                           hasCompletedAuthentication: hasCompletedAuthentication)
        let requestID = mainViewController.appOpenKeyboardRequestID
        // Captured before any App Lock wait, which a launch prompt can be presented during.
        let screenLeftOpen = foregroundScreen.screenLeftOpen(current: mainViewController.presentedViewController)
        scheduleKeyboardWhenWindowVisible(requestID: requestID,
                                          isAfterIdleReturn: isAfterIdleReturn,
                                          screenLeftOpen: screenLeftOpen) { [self] in
            guard isAppOpen else {
                mainViewController.retractStagedNewTabPageFocus()
                return
            }
            scheduleKeyboardFocus(requestID: requestID, onAppLaunch: onAppLaunch)
        }
    }

    private func scheduleKeyboardWhenWindowVisible(requestID: UUID,
                                                   isAfterIdleReturn: Bool,
                                                   screenLeftOpen: UIViewController?,
                                                   scheduleKeyboard: @escaping () -> Void) {
        // A launch task can finish after its foreground ended; replacing the next foreground's wait would drop its keyboard.
        guard isCurrentRequest(requestID) else { return }
        let waitForWindow = { [self] in
            guard isCurrentRequest(requestID) else { return }
            mainViewController.runWhenAppOpenKeyboardWindowVisible { [self] in
                guard isCurrentRequest(requestID) else { return }
                scheduleKeyboard()
            }
        }
        if isAfterIdleReturn && mainViewController.isNewTabPageVisible {
            mainViewController.closeScreensOverNewTabPageForIdleReturn(screenLeftOpen: screenLeftOpen, completion: waitForWindow)
        } else {
            waitForWindow()
        }
    }

    /// A launch decided this open raises no keyboard, so a page drawn focused ahead of it goes back to resting.
    func appOpenKeyboardDeclined() {
        mainViewController.retractAppOpenNewTabPageFocus()
    }

    /// Each foreground has its own presenter, so a launch task that outlives it can't raise the keyboard on a later one.
    func foregroundDidEnd() {
        hasForegroundEnded = true
    }

    /// A page created for an idle return follows New Tab behavior, without the app-open time threshold.
    /// The page is created behind App Lock; only its keyboard waits for the unlock.
    func showKeyboardOnNewTabPageCreated() {
        let requestID = mainViewController.appOpenKeyboardRequestID
        scheduleKeyboardWhenWindowVisible(requestID: requestID, isAfterIdleReturn: false, screenLeftOpen: nil) { [self] in
            scheduleKeyboardFocus(requestID: requestID, onAppLaunch: false,
                                  onInlinePage: mainViewController.hasInlineNewTabPageInput)
        }
    }

    /// Called only from the window wait, which has just checked that the request is current.
    private func scheduleKeyboardFocus(requestID: UUID, onAppLaunch: Bool, onInlinePage: Bool = false) {
        let focus = { [self] in
            guard isCurrentRequest(requestID) else { return }
            let waitsForLaunchPrompt = runOnceModalPromptCloses({ [weak self] in
                self?.isCurrentRequest(requestID) == true
            }, { [weak self] in
                self?.showKeyboardAfterLaunchPrompt(requestID: requestID, onAppLaunch: onAppLaunch)
            })
            guard !waitsForLaunchPrompt else { return }
            showKeyboardOnAppOpen(requestID: requestID, onAppLaunch: onAppLaunch)
        }
        if onInlinePage {
            // The launch callback registers modal prompts after creating this page. Let it finish,
            // then prepare inline focus without the delay that exposes the resting page.
            scheduleForInlinePage(focus)
        } else {
            schedule(focus)
        }
    }

    private func showKeyboardAfterLaunchPrompt(requestID: UUID, onAppLaunch: Bool) {
        guard isCurrentRequest(requestID) else { return }
        // Let a prompt's destination finish opening before deciding whether to focus.
        scheduleAfterPrompt { [self] in
            guard isCurrentRequest(requestID) else { return }
            showKeyboardOnAppOpen(requestID: requestID, onAppLaunch: onAppLaunch)
        }
    }

    private func showKeyboardOnAppOpen(requestID: UUID, onAppLaunch: Bool) {
        mainViewController.showKeyboardOnAppOpenIfAllowed { [weak self] didShowKeyboard in
            guard let self, isCurrentRequest(requestID) else { return }
            if didShowKeyboard && onAppLaunch && !mainViewController.isNewTabPageVisible {
                pixelFiring?.fire(Pixel.Event.keyboardOnAppLaunchUsedDaily, frequency: .dailyAndCount)
            }
        }
    }

    private func isCurrentRequest(_ requestID: UUID) -> Bool {
        !hasForegroundEnded && mainViewController.appOpenKeyboardRequestID == requestID
    }

}

extension MainViewController: AppOpenKeyboardHandling { }
