//
//  OverlayWindowManager.swift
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
import AppStatistics
import PrivacyConfig
import FeatureFlags_iOS

protocol OverlayWindowManaging {

    func displayBlankSnapshotWindow()
    func removeBlankSnapshotWindow()

    func showAuthenticationCover(_ cover: AuthenticationViewController, mode: AuthenticationCoverMode)
    func removeAuthenticationCover()

}

enum AuthenticationCoverMode: Equatable {
    case interruption
    case locked
    case interactive
}

final class OverlayWindowPresenter {

    private let mainWindow: UIWindow
    private var didChangeKeyWindow = false
    private var didHideMainWindow = false
    private let afterNextFrames: (@escaping () -> Void) -> Void
    /// A removed overlay kept on screen until the main window has drawn under it.
    private weak var windowAwaitingHide: UIWindow?

    init(mainWindow: UIWindow,
         afterNextFrames: @escaping (@escaping () -> Void) -> Void = { FrameWaiter.run(afterFrames: 2, $0) }) {
        self.mainWindow = mainWindow
        self.afterNextFrames = afterNextFrames
    }

    func revealPassiveWindow(_ overlayWindow: UIWindow) {
        finishPendingHide()
        overlayWindow.isHidden = false
    }

    func revealAuthenticationWindow(_ overlayWindow: UIWindow, hideMainWindow: Bool) {
        finishPendingHide()
        overlayWindow.makeKeyAndVisible()
        didChangeKeyWindow = true
        if hideMainWindow {
            mainWindow.isHidden = true
            didHideMainWindow = true
        }
    }

    func removeWindow(_ overlayWindow: UIWindow) {
        finishPendingHide()
        let needsRedraw = didHideMainWindow
        didHideMainWindow = false
        if didChangeKeyWindow {
            didChangeKeyWindow = false
            mainWindow.makeKeyAndVisible()
        }
        guard needsRedraw else {
            overlayWindow.isHidden = true
            return
        }
        // A hidden window takes a frame or more to draw again. Show it under the overlay first,
        // so hiding the overlay doesn't reveal a black screen.
        windowAwaitingHide = overlayWindow
        afterNextFrames { [weak self] in
            guard self?.windowAwaitingHide === overlayWindow else { return }
            self?.finishPendingHide()
        }
    }

    /// Frames don't draw in the background, so a hide can still be pending when the next overlay appears.
    private func finishPendingHide() {
        windowAwaitingHide?.isHidden = true
        windowAwaitingHide = nil
    }

}

/// Runs a handler once the screen has drawn the given number of frames.
private final class FrameWaiter {

    private var framesLeft: Int
    private let handler: () -> Void
    private var displayLink: CADisplayLink?

    private init(framesLeft: Int, handler: @escaping () -> Void) {
        self.framesLeft = framesLeft
        self.handler = handler
    }

    static func run(afterFrames frames: Int, _ handler: @escaping () -> Void) {
        let waiter = FrameWaiter(framesLeft: frames, handler: handler)
        // The display link keeps the waiter alive until it is invalidated.
        let displayLink = CADisplayLink(target: waiter, selector: #selector(frameDidDraw))
        waiter.displayLink = displayLink
        displayLink.add(to: .main, forMode: .common)
    }

    @objc private func frameDidDraw() {
        framesLeft -= 1
        guard framesLeft <= 0 else { return }
        displayLink?.invalidate()
        displayLink = nil
        handler()
    }

}

final class OverlayWindowManager: OverlayWindowManaging {

    private enum Reason {
        case autoClearing
        case authentication
    }

    private var overlayWindow: UIWindow?
    private var activeReasons: Set<Reason> = []

    private let window: UIWindow
    private let appSettings: AppSettings
    private let voiceSearchHelper: VoiceSearchHelperProtocol
    private let featureFlagger: FeatureFlagger
    private let isFloatingUIFeatureEnabledForCurrentLaunch: Bool
    private let aiChatSettings: AIChatSettings
    private let aiChatAddressBarExperience: AIChatAddressBarExperienceProviding
    private let mobileCustomization: MobileCustomization
    private let windowPresenter: OverlayWindowPresenter

    init(window: UIWindow,
         appSettings: AppSettings,
         voiceSearchHelper: VoiceSearchHelperProtocol,
         featureFlagger: FeatureFlagger,
         isFloatingUIFeatureEnabledForCurrentLaunch: Bool,
         aiChatSettings: AIChatSettings,
         aiChatAddressBarExperience: AIChatAddressBarExperienceProviding,
         mobileCustomization: MobileCustomization) {
        self.window = window
        self.appSettings = appSettings
        self.voiceSearchHelper = voiceSearchHelper
        self.featureFlagger = featureFlagger
        self.isFloatingUIFeatureEnabledForCurrentLaunch = isFloatingUIFeatureEnabledForCurrentLaunch
        self.aiChatSettings = aiChatSettings
        self.aiChatAddressBarExperience = aiChatAddressBarExperience
        self.mobileCustomization = mobileCustomization
        self.windowPresenter = OverlayWindowPresenter(mainWindow: window)
    }

    func displayBlankSnapshotWindow() {
        activeReasons.insert(.autoClearing)
        guard overlayWindow == nil else { return }
        let snapshotWindow = makeOverlayWindow(with: makeBlankSnapshotViewController())
        overlayWindow = snapshotWindow
        ThemeManager.shared.updateUserInterfaceStyle(window: snapshotWindow)
        windowPresenter.revealPassiveWindow(snapshotWindow)
    }

    func showAuthenticationCover(_ cover: AuthenticationViewController, mode: AuthenticationCoverMode) {
        if mode != .interruption {
            UIView.performWithoutAnimation { _ = window.endEditing(true) }
        }
        activeReasons.insert(.authentication)
        let coverWindow = overlayWindow ?? obtainBlankSnapshotWindow() ?? makeOverlayWindow(with: cover)
        overlayWindow = coverWindow
        if coverWindow.rootViewController !== cover {
            coverWindow.overrideUserInterfaceStyle = .unspecified
            coverWindow.rootViewController = cover
        }

        switch mode {
        case .interruption:
            // Hide the keyboard without ending the browser's editing session.
            windowPresenter.revealAuthenticationWindow(coverWindow, hideMainWindow: false)
        case .locked:
            windowPresenter.revealPassiveWindow(coverWindow)
        case .interactive:
            windowPresenter.revealAuthenticationWindow(coverWindow, hideMainWindow: true)
        }
    }

    func removeBlankSnapshotWindow() {
        activeReasons.remove(.autoClearing)
        hideOverlayWhenUnneeded()
    }

    func removeAuthenticationCover() {
        activeReasons.remove(.authentication)
        hideOverlayWhenUnneeded()
    }

    private func hideOverlayWhenUnneeded() {
        guard activeReasons.isEmpty, let overlay = overlayWindow ?? obtainBlankSnapshotWindow() else { return }
        windowPresenter.removeWindow(overlay)
        overlayWindow = nil
    }

    private func makeBlankSnapshotViewController() -> BlankSnapshotViewController {
        let blankSnapshotViewController = BlankSnapshotViewController(addressBarPosition: appSettings.currentAddressBarPosition,
                                                                      aiChatSettings: aiChatSettings,
                                                                      aiChatAddressBarExperience: aiChatAddressBarExperience,
                                                                      voiceSearchHelper: voiceSearchHelper,
                                                                      featureFlagger: featureFlagger,
                                                                      isFloatingUIFeatureEnabledForCurrentLaunch: isFloatingUIFeatureEnabledForCurrentLaunch,
                                                                      appSettings: appSettings,
                                                                      mobileCustomization: mobileCustomization)
        let isMinimalChrome = !AppWidthObserver.shared.isPad
            && window.bounds.width > window.bounds.height
        blankSnapshotViewController.useMinimalChromeLayout = AppWidthObserver.shared.isLargeWidth || isMinimalChrome
        blankSnapshotViewController.delegate = self
        return blankSnapshotViewController
    }

    private func makeOverlayWindow(with viewController: UIViewController) -> UIWindow {
        let newWindow: UIWindow
        if let windowScene = window.windowScene {
            newWindow = UIWindow(windowScene: windowScene)
        } else {
            newWindow = UIWindow(frame: window.frame)
        }
        newWindow.windowLevel = .alert
        newWindow.rootViewController = viewController
        newWindow.isHidden = true
        return newWindow
    }

    private func obtainBlankSnapshotWindow() -> UIWindow? {
        window.windowScene?.windows.first {
            !$0.isHidden && $0.rootViewController is BlankSnapshotViewController
        }
    }

}

extension OverlayWindowManager: BlankSnapshotViewRecoveringDelegate {

    func recoverFromPresenting(controller: BlankSnapshotViewController) {
        guard (overlayWindow ?? obtainBlankSnapshotWindow())?.rootViewController === controller else { return }
        removeBlankSnapshotWindow()
    }

}
