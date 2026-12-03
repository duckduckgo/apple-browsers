//
//  MainViewController+DuckAIFireOnboarding.swift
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

import AIChat
import Combine
import Core
import DesignResourcesKit
import UIKit
import FeatureFlags_iOS

// MARK: - Duck.ai fire onboarding types

/// Tracks the one-time Duck.ai Fire onboarding sequence:
/// idle → awaitingFirstResponse → active → completed.
enum DuckAIFireOnboardingState: Equatable {
    /// The fire onboarding flow is not armed for the current tab/session.
    case idle
    /// The Duck.ai onboarding UI is active and we are waiting for the first AI response
    /// before showing the Fire onboarding dialog.
    case awaitingFirstResponse
    /// The Fire onboarding dialog has been triggered and related UI state is locked.
    case active
    /// The Fire onboarding sequence finished and should not be shown again this session.
    case completed
}

/// Stores transient state needed to coordinate the Fire onboarding across
/// async AI responses, delayed retries, and post-fire cleanup.
struct DuckAIFireOnboardingFlowContext {
    /// Current position in the Fire onboarding state machine.
    var state: DuckAIFireOnboardingState = .idle
    /// Restores the address bar picker after the Fire dialog if it was moved.
    var shouldForcePostFireAddressBarPickerRestore = false
    /// Prevents user interaction with fire-onboarding-owned controls while the dialog is active.
    var controlsLocked = false
    /// Pending retry or failsafe trigger used when the dialog cannot be shown immediately.
    var triggerWorkItem: DispatchWorkItem?
    /// Completion copy captured before the final dialog can safely be presented.
    var pendingCompletionDialogMessage: String?

    /// True while the flow is in progress and owns the current UI state.
    var isRunning: Bool {
        switch state {
        case .awaitingFirstResponse, .active:
            return true
        case .idle, .completed:
            return false
        }
    }

    mutating func cancelForTimeLimit() {
        guard isRunning else { return }
        state = .completed
        triggerWorkItem?.cancel()
        triggerWorkItem = nil
        pendingCompletionDialogMessage = nil
        shouldForcePostFireAddressBarPickerRestore = false
    }
}

private enum DuckAIFireOnboardingMetrics {
    static let failsafeTriggerDelay: TimeInterval = 2
}

// MARK: - Duck.ai fire onboarding — MainViewController methods

extension MainViewController {

    func endContextualOnboardingAfterTimeLimit() {
        guard linearOnboardingContext?.activeInterlude != .duckAI else { return }
        duckAIFireOnboardingFlow.cancelForTimeLimit()
        setDuckAIFireControlsLocked(false)
        ViewHighlighter.hideAll()
        viewCoordinator.omniBar.dismissOnboardingPrivacyIconAnimation()
        if let currentTab {
            currentTab.contextualOnboardingPresenter.dismissContextualOnboardingIfNeeded(from: currentTab)
        }
        newTabPageViewController?.showNextDaxDialog()
    }

    // MARK: Session setup

    func enforceSingleTabAfterOnboardingIfNeeded() {
        guard duckAIFireOnboardingFlow.isRunning || duckAIFireOnboardingFlow.state == .completed,
              let tabToKeep = tabManager.current(createIfNeeded: false) else {
            return
        }

        let tabsToRemove = tabManager.currentTabsModel.tabs.filter { $0 !== tabToKeep.tabModel }
        for tab in tabsToRemove {
            if #available(iOS 18.4, *) {
                webExtensionEventsCoordinator?.didCloseTab(tab)
            }
            tabManager.remove(tab: tab, clearTabHistory: false)
        }
        tabManager.select(tabToKeep.tabModel, dismissCurrent: false)
        tabsBarController?.refresh(tabsModel: tabManager.currentTabsModel, scrollToSelected: true)
        swipeTabsCoordinator?.refresh(tabsModel: tabManager.currentTabsModel, scrollToSelected: true)
    }

    // MARK: Fire dialog triggering

    func showFireDialogAfterAIChatResponseIfReady() {
        guard duckAIFireOnboardingFlow.state == .awaitingFirstResponse,
              currentTab?.isAITab == true else {
            return
        }

        duckAIFireOnboardingFlow.triggerWorkItem?.cancel()
        duckAIFireOnboardingFlow.triggerWorkItem = nil
        duckAIFireOnboardingFlow.state = .active
        // The Duck.ai flow persists the interlude step `.interludeDuckAI` when the interlude started;
        // The reason is that for that specific flow the Duck.ai chat happens in between the linear onboarding and the linear flow needs to resume when the interlude (Duck.ai chat) finishes.
        // Overwriting the resume step with `.duckAIAnswerStep` would lose the signal that linear onboarding needs to resume on relaunch.
        if linearOnboardingContext?.activeInterlude != .duckAI {
            onboardingResumeStepStore.resumeStep = .duckAIAnswerStep
        }
        applyDuckAIFireChromeState()
        setDuckAIFireControlsLocked(true)
        if presentedViewController == nil {
            showFireButtonPulse()
        }
        currentTab?.presentDuckAIOnboardingFireDialog()
    }

    func scheduleDuckAIFireOnboardingAfterLoadIfNeeded(for tab: TabViewController) {
        guard duckAIFireOnboardingFlow.state == .awaitingFirstResponse,
              currentTab == tab,
              tab.isAITab else {
            return
        }

        duckAIFireOnboardingFlow.triggerWorkItem?.cancel()
        let workItem = DispatchWorkItem { [weak self] in
            self?.showFireDialogAfterAIChatResponseIfReady()
        }
        duckAIFireOnboardingFlow.triggerWorkItem = workItem
        DispatchQueue.main.asyncAfter(deadline: .now() + DuckAIFireOnboardingMetrics.failsafeTriggerDelay,
                                      execute: workItem)
    }

    // MARK: Chrome / UI state

    func applyDuckAIFireChromeState() {
        setBarsVisibility(1, animated: false, animationDuration: nil)
    }

    func setDuckAIFireControlsLocked(_ locked: Bool) {
        guard duckAIFireOnboardingFlow.controlsLocked != locked else { return }
        duckAIFireOnboardingFlow.controlsLocked = locked

        let canGoBack = currentTab?.canGoBack ?? false
        let canGoForward = currentTab?.canGoForward ?? false
        viewCoordinator.toolbarBackButton.isEnabled = locked ? false : canGoBack
        viewCoordinator.toolbarForwardButton.isEnabled = locked ? false : canGoForward
        viewCoordinator.omniBar.isBackButtonEnabled = locked ? false : canGoBack
        viewCoordinator.omniBar.isForwardButtonEnabled = locked ? false : canGoForward
        if let tabSwitcherButton = viewCoordinator.toolbarTabSwitcherView as? BrowserChromeButton {
            tabSwitcherButton.isEnabled = !locked
        }
        viewCoordinator.menuToolbarButton.isEnabled = !locked
        viewCoordinator.toolbarPasswordsButton.isEnabled = !locked
        viewCoordinator.toolbarBookmarksButton.isEnabled = !locked
        viewCoordinator.toolbarTabSwitcherView.alpha = locked ? 0.5 : 1
        viewCoordinator.toolbarTabSwitcherView.isUserInteractionEnabled = !locked
        swipeTabsCoordinator?.isEnabled = !locked
        // iPad: lock the tab bar (tabs, New Tab, tab switcher, Duck.ai) and the Duck.ai Chats list, if shown.
        tabsBarController?.setOnboardingControlsLocked(locked)
        setIPadChatListSidebarLocked(locked)
        viewCoordinator.omniBar.barView.isUserInteractionEnabled = !locked
        viewCoordinator.omniBar.barView.menuButton.isUserInteractionEnabled = !locked
        viewCoordinator.omniBar.barView.alpha = locked ? 0.5 : 1

        // Lock Duck.ai unified input controls during the fire onboarding step.
        aiChatTabChatHeaderView?.setOnboardingLocked(locked)
        unifiedToggleInputCoordinator?.setOnboardingControlsLocked(locked)
    }

    // MARK: Completion

    func completeDuckAIFireOnboarding() {
        duckAIFireOnboardingFlow.state = .completed
        duckAIFireOnboardingFlow.triggerWorkItem?.cancel()
        duckAIFireOnboardingFlow.triggerWorkItem = nil
        // The fire path skips fireButtonPulseStarted() so no timer auto-hides the highlight.
        // Dismiss it explicitly now that the fire step is complete.
        ViewHighlighter.hideAll()
        // The tracker-blocking demo post-fire sequence (visit-site → tracker-blocked → EOJ) is
        // feature-flagged. When enabled, mark this as a chat-first path so DaxDialogs drives that
        // sequence. When disabled, fall back to the standard contextual dialog flow.
        if featureFlagger.isFeatureOn(.onboardingDuckAIQueryTrackersDemoExperiment) {
            daxDialogsManager.setAsChatFirstPath()
        }
        daxDialogsManager.setFireEducationMessageSeen()
        OnboardingResumeCheckpointStore.clearCompletedDuckAIAnswerStepIfNeeded(
            in: onboardingResumeStepStore,
            fireEducationMessageSeen: true
        )
        setDuckAIFireControlsLocked(false)
        if !aiChatSettings.isAIChatSearchInputUserSettingsEnabled {
            aiChatSettings.enableAIChatSearchInputUserSettings(enable: true)
        }
        if let tabToClose = currentTab?.tabModel {
            closeTab(tabToClose, behavior: .createEmptyTabAtSamePosition, clearTabHistory: false)
        } else {
            updateCurrentTab()
        }
        refreshOmniBar()
        restorePostFireAddressBarPickerIfNeeded()
    }

    func markSearchContextualOnboardingAsSeen() {
        daxDialogsManager.setTryAnonymousSearchMessageSeen()
        daxDialogsManager.setSearchMessageSeen()
        duckAIFireOnboardingFlow.pendingCompletionDialogMessage = nil
        OnboardingResumeCheckpointStore.clearAll(in: onboardingResumeStepStore)
        ensureDuckAiCompletionDialogPresentationPrerequisites()
    }

    func ensureDuckAiCompletionDialogPresentationPrerequisites() {
        // Defer disabling dialogs when a subscription promo is still pending: the NTP's
        // showNextDaxDialogNew will call dialogProvider.dismiss() (equivalent) after the
        // promo is dismissed, so contextual dialogs are disabled at the right time.
        if !daxDialogsManager.subscriptionPromotionPending {
            daxDialogsManager.disableContextualDaxDialogs()
        }
        if !aiChatSettings.isAIChatSearchInputUserSettingsEnabled {
            aiChatSettings.enableAIChatSearchInputUserSettings(enable: true)
        }
    }

    // MARK: Address bar picker restore

    func restorePostFireAddressBarPickerIfNeeded() {
        guard duckAIFireOnboardingFlow.shouldForcePostFireAddressBarPickerRestore,
              aiChatAddressBarExperience.shouldShowModeToggle else {
            return
        }

        duckAIFireOnboardingFlow.shouldForcePostFireAddressBarPickerRestore = false

        // Unified toggle can be disabled for this configuration. Force the picker via omnibar mode-toggle path.
        viewCoordinator.setNavigationChromeHidden(false)
        viewCoordinator.navigationBarContainer.alpha = 1
        if let omniBarVC = viewCoordinator.omniBar as? OmniBarViewController {
            let targetMode: TextEntryMode = currentTab?.isAITab == true ? .aiChat : .search
            omniBarVC.setSelectedTextEntryMode(targetMode)
        }
        viewCoordinator.omniBar.endEditing()
        viewCoordinator.omniBar.barView.isUserInteractionEnabled = true
        viewCoordinator.omniBar.barView.menuButton.isUserInteractionEnabled = true
        refreshOmniBar()
        refreshBackForwardButtons()
    }

    // MARK: App resume

    func restorePendingDuckAIAnswerStepIfNeeded() {
        if OnboardingResumeCheckpointStore.clearCompletedDuckAIAnswerStepIfNeeded(
            in: onboardingResumeStepStore,
            fireEducationMessageSeen: daxDialogsManager.fireEducationMessageSeen
        ) {
            return
        }

        // `.duckAIAnswerStep` (default flow) and `.interludeDuckAI` (tailored flow) describe the same
        // physical state — the Fire onboarding is mid-flight and needs its AI tab + Fire dialog restored.
        guard
            [.duckAIAnswerStep, .interludeDuckAI].contains(onboardingResumeStepStore.resumeStep),
            currentTab?.isAITab == true
        else {
            return
        }

        duckAIFireOnboardingFlow.triggerWorkItem?.cancel()
        duckAIFireOnboardingFlow.triggerWorkItem = nil
        duckAIFireOnboardingFlow.state = .awaitingFirstResponse
        setDuckAIFireControlsLocked(true)
        Task { @MainActor [weak self] in
            guard let self, duckAIFireOnboardingFlow.state == .awaitingFirstResponse else { return }
            await clearDuckAIWebsiteDataForResumeIfNeeded()
            guard duckAIFireOnboardingFlow.state == .awaitingFirstResponse else { return }
            recreateAIChatTabForResumeIfNeeded()
            if let currentTab {
                scheduleDuckAIFireOnboardingAfterLoadIfNeeded(for: currentTab)
            }
        }
    }

    func recreateAIChatTabForResumeIfNeeded() {
        let query = onboardingResumeStepStore.resumeDuckAIQueryPrompt
        if query == nil || query?.isEmpty == true {
            Logger.general.error("DuckAI onboarding resume missing stored prompt; opening AI Chat without a prompt")
        }
        if let tabToClose = currentTab?.tabModel {
            closeTab(tabToClose, behavior: .createEmptyTabAtSamePosition, clearTabHistory: false, allowingKeyboard: false)
        }
        openAIChat(
            source: .onboarding,
            query,
            autoSend: query.map { !$0.isEmpty } ?? false,
            flowType: .mobileAppOnboarding,
            modelId: onboardingResumeStepStore.resumeDuckAIQueryModelID
        )
    }

    func clearDuckAIWebsiteDataForResumeIfNeeded() async {
        let dataStore = DDGWebsiteDataStoreProvider.current(fireMode: tabManager.currentBrowsingMode == .fire)
        _ = await websiteDataManager.clear(dataStore: dataStore)
    }

    // MARK: Fire confirmation (used from onFirePressed)

    /// Presents the "Delete This Chat" fire confirmation sheet during Duck.ai onboarding.
    func presentDuckAIFireConfirmation() {
        let presenter = FireConfirmationPresenter()
        // iPad: anchor to the Fire button in the tab bar, like performFirePressed.
        let tabsBarFireButton = viewCoordinator.tabBarContainer.isHidden ? nil : tabsBarController?.fireButton
        let source: UIView = tabsBarFireButton ?? findFireButton() ?? viewCoordinator.toolbar
        presenter.presentFireConfirmation(
            on: self,
            attachPopoverTo: source,
            tabViewModel: tabManager.viewModelForCurrentTab(),
            pixelSource: FireRequest.Source.browsing,
            fireContext: .duckAIOnboarding,
            browsingMode: tabManager.currentBrowsingMode,
            onConfirm: { [weak self] fireRequest in
                self?.contextualOnboardingPixelReporter.measureFireButtonOnboardingDeleteConfirmed()
                self?.forgetAllWithAnimation(request: fireRequest) {
                    guard self?.duckAIFireOnboardingFlow.isRunning == true else { return }
                    self?.duckAIFireOnboardingFlow.shouldForcePostFireAddressBarPickerRestore = true
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) {
                        self?.refreshOmniBar()
                    }
                    // If Duck.ai tailored flow, resume linear onboarding before completing the fire step.
                    if self?.linearOnboardingContext?.activeInterlude == .duckAI {
                        self?.finishOnboardingInterlude {
                            self?.completeDuckAIFireOnboarding()
                        }
                    } else {
                        self?.completeDuckAIFireOnboarding()
                    }
                }
            },
            onCancel: { [weak self] in
                guard self?.duckAIFireOnboardingFlow.isRunning == true else { return }
                self?.setDuckAIFireControlsLocked(true)
                self?.showFireButtonPulse()
            }
        )
    }

}

// MARK: - Onboarding delegate integration

extension MainViewController {

    func onboardingCompletedWithDuckAITransition(controller: UIViewController) {
        enforceSingleTabAfterOnboardingIfNeeded()
        let snapshot = showOnboardingTransitionSnapshot(from: controller)

        // In UTI mode the coordinator is active immediately after openAIChatFromOnboarding fires.
        // Calling setBarsVisibility(0) would kill the UTI session via dismissOmniBar(), so we take
        // a simpler snapshot-only path: dismiss the intro modal, let UTI manage chrome, fade snapshot.
        let isUTIActive = unifiedToggleInputCoordinator != nil

        if isUTIActive {
            prepareUTIChromeForSlideIn()
        }

        controller.dismiss(animated: false) { [weak self] in
            guard let self else { return }
            if isUTIActive {
                self.runUTIOnboardingTransition(snapshot: snapshot)
            } else {
                self.runLegacyOnboardingTransition(snapshot: snapshot)
            }
            self.newTabPageViewController?.onboardingCompleted()
        }
    }

    // Slide UTI chrome off-screen so it enters the same way the legacy bars do.
    // transform-based so Auto Layout is unaffected and the content area doesn't shift.
    private func prepareUTIChromeForSlideIn() {
        let safeTop = view.safeAreaInsets.top
        let headerH = viewCoordinator.aiChatTabChatHeaderContainer.bounds.height
        viewCoordinator.aiChatTabChatHeaderContainer.transform =
            CGAffineTransform(translationX: 0, y: -(headerH + safeTop))

        let safeBottom = view.safeAreaInsets.bottom
        let inputBarH = viewCoordinator.navigationBarContainer.bounds.height
        viewCoordinator.navigationBarContainer.transform =
            CGAffineTransform(translationX: 0, y: inputBarH + safeBottom)
    }

    private func runUTIOnboardingTransition(snapshot: UIView?) {
        viewCoordinator.aiChatTabChatHeaderContainer.alpha = 0
        viewCoordinator.navigationBarContainer.alpha = 0
        viewCoordinator.statusBackground.alpha = 0

        let chromeRevealDelay: TimeInterval = 0.05
        DispatchQueue.main.asyncAfter(deadline: .now() + chromeRevealDelay) {
            UIView.animate(withDuration: 0.25, delay: 0, options: .curveEaseOut) {
                snapshot?.alpha = 0
                self.viewCoordinator.aiChatTabChatHeaderContainer.transform = .identity
                self.viewCoordinator.navigationBarContainer.transform = .identity
            } completion: { _ in
                self.hideOnboardingTransitionSnapshot(snapshot)
            }
        }

        // Hide content so no partially-loaded web view bleeds through the fading snapshot.
        viewCoordinator.contentContainer.alpha = 0

        // Full-screen surface fill placed behind the content container. This prevents the
        // root view's surfaceCanvas background from bleeding through the transparent
        // contentContainer during both the snapshot fade and the subsequent content fade-in.
        // It must be removed only after contentContainer is fully opaque.
        let transitionFill = UIView()
        transitionFill.backgroundColor = UIColor(singleUseColor: .duckAIWebViewBackground)
        var fillFrame = view.bounds
        fillFrame.size.height -= view.safeAreaInsets.bottom
        transitionFill.frame = fillFrame
        transitionFill.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        transitionFill.isUserInteractionEnabled = false
        view.insertSubview(transitionFill, belowSubview: viewCoordinator.contentContainer)

        UIView.animate(withDuration: 0.3) {
            snapshot?.alpha = 0
            self.viewCoordinator.aiChatTabChatHeaderContainer.alpha = 1
            self.viewCoordinator.navigationBarContainer.alpha = 1
            self.viewCoordinator.statusBackground.alpha = 1
        } completion: { _ in
            self.hideOnboardingTransitionSnapshot(snapshot)

            let revealContent = {
                UIView.animate(withDuration: 0.25) {
                    self.viewCoordinator.contentContainer.alpha = 1
                } completion: { _ in
                    transitionFill.removeFromSuperview()
                }
            }

            // Trigger the fade-in only once the web view has finished loading so the
            // content is rendered before it becomes visible, not while it's still blank.
            guard let webView = self.currentTab?.webView, webView.isLoading else {
                revealContent()
                return
            }

            var cancellable: AnyCancellable?
            cancellable = webView.publisher(for: \.isLoading)
                .filter { !$0 }
                .first()
                // delay before the web view content starts rendering before revealing it
                .delay(for: .seconds(0.5), scheduler: DispatchQueue.main)
                .sink { _ in
                    cancellable = nil
                    revealContent()
                }
            _=cancellable // suppress warning
        }
    }

    private func runLegacyOnboardingTransition(snapshot: UIView?) {
        let chromeRevealDelay: TimeInterval = 0.05
        let chromeRevealDuration: CGFloat = 0.25
        let onboardingTransitionBottomFillView = showOnboardingTransitionBottomFill()

        setBarsVisibility(0, animated: false, animationDuration: nil)
        viewCoordinator.toolbar.alpha = 1 // keep toolbar at its off-screen start position
        setOnboardingChromeOffscreenStartPosition()
        viewCoordinator.statusBackground.alpha = 0
        viewCoordinator.topSlideContainer.alpha = 0
        onboardingTransitionBottomFillView?.alpha = 0

        DispatchQueue.main.asyncAfter(deadline: .now() + chromeRevealDelay) {
            CATransaction.begin()
            CATransaction.setCompletionBlock {
                UIView.animate(withDuration: 0.25) {
                    snapshot?.alpha = 0
                } completion: { _ in
                    self.hideOnboardingTransitionSnapshot(snapshot)
                    self.hideOnboardingTransitionBottomFill(onboardingTransitionBottomFillView)
                }
            }
            self.setBarsVisibility(1, animated: true, animationDuration: chromeRevealDuration)
            UIView.animate(withDuration: chromeRevealDuration) {
                self.viewCoordinator.statusBackground.alpha = 1
                self.viewCoordinator.topSlideContainer.alpha = 1
                onboardingTransitionBottomFillView?.alpha = 1
            }
            CATransaction.commit()
        }
    }

    func openAIChatFromOnboarding(_ query: String?, autoSend: Bool, modelId: String?, flowType: AIChatOnboardingFlowType) {
        let isLinearInterlude = linearOnboardingContext?.activeInterlude == .duckAI
        let shouldArmDuckAIFireOnboarding = autoSend && duckAIFireOnboardingFlow.state != .completed
            && (isLinearInterlude || !daxDialogsManager.hasSeenOnboarding)
        duckAIFireOnboardingFlow.triggerWorkItem?.cancel()
        duckAIFireOnboardingFlow.triggerWorkItem = nil

        if shouldArmDuckAIFireOnboarding {
            duckAIFireOnboardingFlow.state = .awaitingFirstResponse
            // Don't overwrite the tailored flow's interlude checkpoint with .duckAIAnswerStep as it's the signal that
            // linear onboarding needs to resume after the Fire flow.
            if linearOnboardingContext?.activeInterlude != .duckAI {
                onboardingResumeStepStore.resumeStep = .duckAIAnswerStep
            }
            onboardingResumeStepStore.resumeDuckAIQueryPrompt = query
            onboardingResumeStepStore.resumeDuckAIQueryModelID = modelId
            enforceSingleTabAfterOnboardingIfNeeded()
        } else if duckAIFireOnboardingFlow.state != .completed {
            duckAIFireOnboardingFlow.state = .idle
        }

        setDuckAIFireControlsLocked(shouldArmDuckAIFireOnboarding)
        openAIChat(source: .onboarding, query, autoSend: autoSend, flowType: flowType, modelId: modelId)
    }

    func clearDuckAIOnboardingResumeStepIfNeeded() {
        if duckAIFireOnboardingFlow.state != .awaitingFirstResponse,
           duckAIFireOnboardingFlow.state != .active {
            OnboardingResumeCheckpointStore.clearAll(in: onboardingResumeStepStore)
        }
    }

    private func showOnboardingTransitionSnapshot(from controller: UIViewController) -> UIView? {
        guard let snapshot = controller.view.snapshotView(afterScreenUpdates: false) else { return nil }

        snapshot.alpha = 1
        snapshot.frame = view.bounds
        snapshot.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        snapshot.isUserInteractionEnabled = false
        // Keep snapshot above page content but below browser chrome.
        view.insertSubview(snapshot, aboveSubview: viewCoordinator.contentContainer)
        return snapshot
    }

    private func hideOnboardingTransitionSnapshot(_ snapshot: UIView?) {
        guard let snapshot else { return }
        snapshot.removeFromSuperview()
    }

    private func showOnboardingTransitionBottomFill() -> UIView? {
        let fill = UIView()
        fill.translatesAutoresizingMaskIntoConstraints = false
        fill.isUserInteractionEnabled = false
        fill.backgroundColor = ThemeManager.shared.currentTheme.barBackgroundColor
        view.insertSubview(fill, belowSubview: viewCoordinator.toolbar)
        NSLayoutConstraint.activate([
            fill.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            fill.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            fill.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            // Extend through the toolbar area to avoid transparent toolbar bleed-through during handoff.
            fill.topAnchor.constraint(equalTo: viewCoordinator.toolbar.topAnchor)
        ])
        return fill
    }

    private func hideOnboardingTransitionBottomFill(_ fill: UIView?) {
        guard let fill else { return }
        fill.removeFromSuperview()
    }

    private func setOnboardingChromeOffscreenStartPosition() {
        let browserTabsOffset = viewCoordinator.tabBarContainer.isHidden ? 0 : viewCoordinator.tabBarContainer.frame.size.height
        let navBarHeight = viewCoordinator.navigationBarContainer.frame.size.height
        let safeAreaTop = view.safeAreaInsets.top

        // Move tab strip fully above the visible region (including safe-area inset).
        viewCoordinator.constraints.tabBarContainerTop.constant = -(browserTabsOffset + safeAreaTop)
        // Move navigation bar container fully above the visible region as well.
        viewCoordinator.constraints.navigationBarContainerTop.constant = -(navBarHeight + browserTabsOffset + safeAreaTop)
        view.layoutIfNeeded()
    }
}
