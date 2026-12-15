//
//  LaunchActionHandler.swift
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

import UIKit
import Core
import PixelKit

enum LaunchAction {

    case openURL(URL)
    case handleShortcutItem(UIApplicationShortcutItem)
    case handleUserActivity(NSUserActivity)
    /// `hasCompletedAuthentication` is `false` while App Lock has not been unlocked since launch.
    case standardLaunch(lastBackgroundDate: Date?, isFirstForeground: Bool, hasCompletedAuthentication: Bool = true)

    init(actionToHandle: AppAction?, lastBackgroundDate: Date?, isFirstForeground: Bool = false, hasCompletedAuthentication: Bool = true) {
        switch actionToHandle {
        case .openURL(let url)?:
            self = .openURL(url)
        case .handleShortcutItem(let shortcutItem)?:
            self = .handleShortcutItem(shortcutItem)
        case .handleUserActivity(let userActivity)?:
            self = .handleUserActivity(userActivity)
        case nil:
            self = .standardLaunch(lastBackgroundDate: lastBackgroundDate,
                                   isFirstForeground: isFirstForeground,
                                   hasCompletedAuthentication: hasCompletedAuthentication)
        }
    }

    var url: URL? {
        switch self {
        case .openURL(let url):
            return url
        case .handleShortcutItem, .handleUserActivity, .standardLaunch:
            return nil
        }
    }

}

@MainActor
protocol OnboardingPresenting: AnyObject {
    func startOnboardingFlowIfNotSeenBefore(url: URL?)
}

@MainActor
protocol IdleReturnLaunchDelegate: AnyObject {
    /// Completes after any screen dismissal and New Tab Page creation finish.
    func showNewTabPageAfterIdleReturn(timeAwayMs: Int?, isFirstForeground: Bool, completion: @escaping (IdleReturnNewTabPageResult) -> Void)
    /// Completes like `showNewTabPageAfterIdleReturn`, for the New Tab Page the launch already drew.
    func recordNewTabPageDrawnAtLaunch(timeAwayMs: Int?, completion: @escaping (IdleReturnNewTabPageResult) -> Void)
    func markLastUsedTabAsResumedAfterIdle(timeAwayMs: Int?)
    /// A standard-launch return that did not qualify for an after-idle treatment.
    func recordOrdinaryReturn(timeAwayMs: Int?)
    /// Reports a drawn page a launch action left in place as an ordinary New Tab Page.
    func releaseHeldNewTabPage()
}

/// What was on screen when the app came to the foreground. The after-idle treatment waits for App Lock and
/// Automatically Clear Data, and the user can already open a screen or a page during that wait.
struct IdleReturnForegroundScreen {
    weak var presented: UIViewController?
    let wasOnNewTabPage: Bool
    /// The `idleReturnLaunchWaitProtection` kill switch. Off, nothing counts as the user acting and the screen
    /// open when launch handling runs is the one closed, as before.
    let isProtectionEnabled: Bool

    /// On the first foreground nothing was left open by the user: a screen already up, such as the crash report
    /// prompt, came with this launch. It isn't closed, and an idle return finding it up counts as the user acting.
    init(presented: UIViewController?, wasOnNewTabPage: Bool, isFirstForeground: Bool, isProtectionEnabled: Bool) {
        self.presented = isFirstForeground ? nil : presented
        self.wasOnNewTabPage = wasOnNewTabPage
        self.isProtectionEnabled = isProtectionEnabled
    }

    func userActed(presented current: UIViewController?, isOnNewTabPage: Bool) -> Bool {
        guard isProtectionEnabled else { return false }
        if let current, current !== presented { return true }
        return wasOnNewTabPage && !isOnNewTabPage
    }

    /// The screen an idle return may close.
    func screenLeftOpen(current: UIViewController?) -> UIViewController? {
        isProtectionEnabled ? presented : current
    }
}

enum IdleReturnNewTabPageResult {
    case keptCurrent
    case openedNewTab
    case suppressed
}

@MainActor
protocol LaunchActionHandling {

    func handleLaunchAction(_ action: LaunchAction)

}

@MainActor
final class LaunchActionHandler: LaunchActionHandling {

    private let urlHandler: URLHandling
    private let shortcutItemHandler: ShortcutItemHandling
    private let userActivityHandler: UserActivityHandling
    private let keyboardPresenter: KeyboardPresenting
    private let pixelFiring: (any PixelKitFiring)?
    private let launchSourceManager: LaunchSourceManaging
    /// Decided when the app comes to the foreground, so a background during the auth wait can't change it.
    private let idleReturnOutcome: IdleReturnOutcome
    /// Whether the launch already drew the after-idle New Tab Page; used by the first action only.
    private var drewNewTabPage: Bool
    private weak var idleReturnDelegate: IdleReturnLaunchDelegate?

    init(urlHandler: URLHandling,
         shortcutItemHandler: ShortcutItemHandling,
         userActivityHandler: UserActivityHandling,
         keyboardPresenter: KeyboardPresenting,
         launchSourceService: LaunchSourceManaging,
         idleReturnOutcome: IdleReturnOutcome,
         drewNewTabPage: Bool = false,
         idleReturnDelegate: IdleReturnLaunchDelegate? = nil,
         pixelFiring: (any PixelKitFiring)? = PixelKit.shared) {
        self.urlHandler = urlHandler
        self.shortcutItemHandler = shortcutItemHandler
        self.userActivityHandler = userActivityHandler
        self.keyboardPresenter = keyboardPresenter
        self.launchSourceManager = launchSourceService
        self.idleReturnOutcome = idleReturnOutcome
        self.drewNewTabPage = drewNewTabPage
        self.idleReturnDelegate = idleReturnDelegate
        self.pixelFiring = pixelFiring
    }

    func handleLaunchAction(_ action: LaunchAction) {
        // Only the first action finds the drawn page; a link opened later while active doesn't.
        let drewNewTabPage = self.drewNewTabPage
        self.drewNewTabPage = false
        switch action {
        case .openURL(let url):
            launchSourceManager.setSource(.URL)
            keyboardPresenter.appOpenKeyboardDeclined()
            openURL(url)
            releaseNewTabPageLeftUnderAction(drewNewTabPage)
        case .handleShortcutItem(let shortcutItem):
            launchSourceManager.setSource(.shortcut)
            keyboardPresenter.appOpenKeyboardDeclined()
            shortcutItemHandler.handleShortcutItem(shortcutItem)
            releaseNewTabPageLeftUnderAction(drewNewTabPage)
        case .handleUserActivity(let userActivity):
            launchSourceManager.setSource(.standard)
            keyboardPresenter.appOpenKeyboardDeclined()
            userActivityHandler.handleUserActivity(userActivity)
            releaseNewTabPageLeftUnderAction(drewNewTabPage)
        case .standardLaunch(let lastBackgroundDate, let isFirstForeground, let hasCompletedAuthentication):
            launchSourceManager.setSource(.standard)
            // A New Tab Page the launch drew stands; the rest is the outcome decided on foreground.
            let outcome: IdleReturnOutcome = drewNewTabPage ? .afterIdle(treatment: .ntp, timeAwayMs: idleReturnOutcome.timeAwayMs) : idleReturnOutcome
            let isAfterIdleReturn = outcome.isAfterIdle
            switch outcome {
            case .afterIdle(.ntp, let timeAwayMs):
                let showKeyboard: (IdleReturnNewTabPageResult) -> Void = { [self] result in
                    switch result {
                    case .keptCurrent:
                        // Preparation already closed the old screen; don't dismiss a newly presented launch prompt.
                        keyboardPresenter.showKeyboardOnLaunch(lastBackgroundDate: isFirstForeground ? nil : lastBackgroundDate,
                                                               hasCompletedAuthentication: hasCompletedAuthentication,
                                                               isAfterIdleReturn: false)
                    case .openedNewTab:
                        keyboardPresenter.showKeyboardOnNewTabPageCreated()
                    case .suppressed:
                        keyboardPresenter.appOpenKeyboardDeclined()
                    }
                }
                if drewNewTabPage {
                    idleReturnDelegate?.recordNewTabPageDrawnAtLaunch(timeAwayMs: timeAwayMs, completion: showKeyboard)
                } else {
                    idleReturnDelegate?.showNewTabPageAfterIdleReturn(timeAwayMs: timeAwayMs, isFirstForeground: isFirstForeground, completion: showKeyboard)
                }
                return
            case .afterIdle(.lut, let timeAwayMs):
                idleReturnDelegate?.markLastUsedTabAsResumedAfterIdle(timeAwayMs: timeAwayMs)
            case .ordinary(let timeAwayMs):
                idleReturnDelegate?.recordOrdinaryReturn(timeAwayMs: timeAwayMs)
            }
            keyboardPresenter.showKeyboardOnLaunch(lastBackgroundDate: isFirstForeground ? nil : lastBackgroundDate,
                                                   hasCompletedAuthentication: hasCompletedAuthentication,
                                                   isAfterIdleReturn: isAfterIdleReturn)
        }
    }
    
    /// A return through an action isn't an after-idle return, so a drawn page the action leaves in place
    /// is reported as an ordinary New Tab Page once seen. A page the action replaces reports nothing.
    private func releaseNewTabPageLeftUnderAction(_ drewNewTabPage: Bool) {
        guard drewNewTabPage else { return }
        idleReturnDelegate?.releaseHeldNewTabPage()
    }

    private func openURL(_ url: URL) {
        let url = AIChatShareDeepLink.normalized(url, appBundleIdentifier: Bundle.main.bundleIdentifier)
        Logger.sync.debug("App launched with url \(url.shortDescription)")
        fireAppLaunchedWithExternalLinkPixel(url: url)
        guard urlHandler.shouldProcessDeepLink(url) else { return }
        NotificationCenter.default.post(name: AutofillLoginListAuthenticator.Notifications.invalidateContext, object: nil)
        urlHandler.handleURL(url)
    }

    private func handleShortcutItem(_ shortcutItem: UIApplicationShortcutItem) {
        Logger.general.debug("Handling shortcut item: \(shortcutItem.type)")
        shortcutItemHandler.handleShortcutItem(shortcutItem)
    }

    private func fireAppLaunchedWithExternalLinkPixel(url: URL) {
        // Websites or searches opened via share extensions have `ddgQuickLink` scheme.
        // If scheme is either `http` or `https` we know the app has been opened by clicking directly an external link.
        if url.scheme == "http" || url.scheme == "https" {
            pixelFiring?.fire(Pixel.Event.appLaunchFromExternalLink)
        } else if url.scheme == AppDeepLinkSchemes.quickLink.rawValue {
            pixelFiring?.fire(Pixel.Event.appLaunchFromShareExtension)
        }
    }

}
