//
//  WarnBeforeQuitOverlayPresenter.swift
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

import AppKit
import ConcurrencyExtensions
import QuartzCore
import SwiftUI

/// Presents and manages the quit confirmation overlay UI.
///
/// Observes state changes from WarnBeforeQuitManager and updates the UI accordingly.
@MainActor
final class WarnBeforeQuitOverlayPresenter {

    static let willShowNotification = Notification.Name("WarnBeforeQuitOverlayPresenter.willShow")
    static let didHideNotification = Notification.Name("WarnBeforeQuitOverlayPresenter.didHide")

    enum UserInfoKeys {
        static let shouldProceed = "shouldProceed"
    }

    // MARK: - Properties

    var overlayWindow: NSWindow?
    private let viewModel: WarnBeforeQuitViewModel
    private let notificationCenter: NotificationCenterProtocol
    private var observationTask: Task<Void, Never>?
    private weak var quitWarningNotificationWindow: NSWindow?

    let windowProvider: @MainActor () -> NSWindow?
    let anchorViewProvider: (@MainActor () -> NSView?)?
    private let makeOverlayWindow: @MainActor () -> NSWindow

    // MARK: - Initialization

    init(action: ConfirmationAction = .quit,
         startupPreferences: StartupPreferences? = nil,
         buttonHandlers: [WarnBeforeButtonRole: () -> Void] = [:],
         onHoverChange: ((Bool) -> Void)? = nil,
         windowProvider: @MainActor @escaping () -> NSWindow? = { NSApp.keyWindow ?? NSApp.mainWindow },
         anchorViewProvider: (@MainActor () -> NSView?)? = nil,
         notificationCenter: NotificationCenterProtocol = NotificationCenter.default,
         makeOverlayWindow: @MainActor @escaping () -> NSWindow = { NSWindow(contentRect: .zero, styleMask: [], backing: .buffered, defer: false) }) {
        self.viewModel = WarnBeforeQuitViewModel(
            action: action,
            startupPreferences: startupPreferences,
            buttonHandlers: buttonHandlers
        )
        self.windowProvider = windowProvider
        self.anchorViewProvider = anchorViewProvider
        self.notificationCenter = notificationCenter
        self.makeOverlayWindow = makeOverlayWindow
        self.viewModel.onHoverChange = { [weak self] isHovering in
            onHoverChange?(isHovering)
            // Enable/disable mouse events passing through the window to allow clicking the underlying content view
            self?.overlayWindow?.ignoresMouseEvents = !isHovering
        }
    }

    /// Subscribes to the manager's state stream. Keeps the presenter alive as long as the stream is active.
    func subscribe(to stateStream: AsyncStream<WarnBeforeQuitManager.State>) {
        observationTask = Task { @MainActor in
            for await state in stateStream {
                self.handle(state: state)
            }
        }
    }

    /// Binds this presenter to a manager for manually presented warning flows.
    func bindForManualPresentation(to manager: WarnBeforeQuitManager, onProceed: @escaping @MainActor () -> Void) {
        subscribe(to: manager.stateStream)
        manager.performOnProceedForManualPresentation(onProceed)
    }

    /// Presents the overlay immediately without manager state stream.
    func present() {
        show()
    }

    /// Dismisses the overlay immediately.
    func dismiss() {
        hide()
    }

    // MARK: - Private

    private func handle(state: WarnBeforeQuitManager.State) {
        switch state {
        case .idle:
            break

        case .keyDown:
            // Show overlay but don't start progress yet (waiting to confirm it's a hold)
            show()

        case .holding:
            // Key held past threshold - start progress animation to 100%
            let duration = WarnBeforeQuitManager.Constants.requiredHoldDuration - WarnBeforeQuitManager.Constants.progressThreshold
            viewModel.startProgress(duration: duration)

        case .waitingForSecondPress:
            // Reset progress with quick spring animation (0.3 seconds)
            viewModel.resetProgress()

        case .completed(let shouldProceed):
            self.hide(shouldProceed: shouldProceed)
            // Just hide - don't call terminate, the decider framework handles that
        }
    }

    private func show() {
        guard let keyWindow = windowProvider() else { return }

        if overlayWindow == nil {
            overlayWindow = createOverlayWindow()
        }

        guard let overlayWindow else { return }

        if viewModel.action == .quit, overlayWindow.parent == nil {
            quitWarningNotificationWindow = keyWindow.parent ?? keyWindow
            notificationCenter.post(name: Self.willShowNotification, object: quitWarningNotificationWindow)
        }

        // Make window fill the parent window
        let windowFrame = keyWindow.frame
        overlayWindow.setFrame(windowFrame, display: true)

        // Calculate balloon position and pass to view
        let balloonPosition: CGPoint
        // A hidden anchor, e.g. a tab bar cell while tabs show in the sidebar, falls back to the top center.
        if let anchorView = anchorViewProvider?(), !anchorView.isHiddenOrHasHiddenAncestor, let window = anchorView.window {
            // Get anchor view's frame in screen coordinates
            let anchorFrameInWindow = anchorView.convert(anchorView.bounds, to: nil)
            let anchorFrameInScreen = window.convertToScreen(anchorFrameInWindow)

            // Convert to overlay window coordinates (AppKit coordinates, bottom-left origin)
            let anchorFrameInOverlay = overlayWindow.convertFromScreen(anchorFrameInScreen)

            // Convert to SwiftUI coordinates (top-left origin)
            // In AppKit: y increases upward, in SwiftUI: y increases downward
            balloonPosition = CGPoint(
                x: anchorFrameInOverlay.midX,
                y: overlayWindow.frame.height - anchorFrameInOverlay.minY
            )
        } else {
            // Default: Position at top center (already in SwiftUI coordinates)
            balloonPosition = CGPoint(
                x: overlayWindow.frame.width / 2,
                y: WarnBeforeQuitView.Constants.quitPanelTopOffset
            )
        }

        viewModel.balloonAnchorPosition = balloonPosition

        // Add as child window to ensure it stays on top
        keyWindow.addChildWindow(overlayWindow, ordered: .above)

        // Always animate in (reset alpha to 0 first)
        overlayWindow.alphaValue = 0
        animateIn(window: overlayWindow)
    }

    private func hide(shouldProceed: Bool = false) {
        guard let overlayWindow, !viewModel.shouldHide else { return }
        let notificationWindow = quitWarningNotificationWindow
        let action = viewModel.action
        let notificationCenter = self.notificationCenter

        // Trigger view animation
        viewModel.shouldHide = true

        // Animate out with spring animation
        animateOut(window: overlayWindow) { [weak self] in
            // Clear content view to prevent shadow artifacts
            overlayWindow.contentView = nil

            // Order out asynchronously to allow content view cleanup
            DispatchQueue.main.async {
                self?.overlayWindow = nil
                self?.quitWarningNotificationWindow = nil
                overlayWindow.parent?.removeChildWindow(overlayWindow)
                overlayWindow.orderOut(nil)
                // Reset progress and shouldHide after window is hidden
                self?.viewModel.resetProgress()
                self?.viewModel.shouldHide = false

                if action == .quit {
                    notificationCenter.post(
                        name: Self.didHideNotification,
                        object: notificationWindow,
                        userInfo: [Self.UserInfoKeys.shouldProceed: shouldProceed]
                    )
                }
            }
        }
    }

    // MARK: - Animations

    /// Shows the window immediately (view handles animation)
    /// - Parameters:
    ///   - window: The window to show
    private func animateIn(window: NSWindow) {
        // Window is fully opaque - the balloon view handles opacity/scale/offset animation
        window.alphaValue = 1.0
        window.makeKeyAndOrderFront(nil)
    }

    /// Hides the window after animation delay (view handles animation)
    /// - Parameters:
    ///   - window: The window to hide
    ///   - completion: Called when animation completes
    private func animateOut(window: NSWindow, completion: @escaping () -> Void) {
        // Wait for view animation to complete
        Task { @MainActor in
            try? await Task.sleep(interval: WarnBeforeQuitView.Constants.animationSettlingTime)
            completion()
        }
    }

    private func createOverlayWindow() -> NSWindow {
        let window = makeOverlayWindow()

        window.isOpaque = false
        window.level = .floating
        window.hasShadow = false
        window.isReleasedWhenClosed = false
        window.isMovable = false
        window.alphaValue = 0 // Start invisible for animation
        // Set barely-visible background to prevent shadow clipping when scrolling content below
        window.backgroundColor = NSColor(white: 0, alpha: 0.01)
        // Start ignoring mouse events to allow click-through; toggled on hover (see `viewModel.onHoverChange` in `init`)
        window.ignoresMouseEvents = true

        let hostingView = NSHostingView(rootView: WarnBeforeQuitView(viewModel: viewModel))
        window.contentView = hostingView

        return window
    }

}
