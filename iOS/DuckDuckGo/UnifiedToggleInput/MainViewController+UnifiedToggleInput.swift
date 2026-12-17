//
//  MainViewController+UnifiedToggleInput.swift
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

import AIChat
import Bookmarks
import Combine
import Core
import DesignResourcesKit
import Subscription
import Suggestions
import UIKit
import WebKit
import os.log
import FeatureFlags_iOS
import PixelKit

// MARK: - Unified Toggle Input Setup

extension MainViewController {

    enum Constants {
        static let floatingReturnKeyKeyboardBottomConstraintIdentifier = "UnifiedToggleInput.FloatingReturnKey.KeyboardBottom"
        static let floatingReturnKeyInputTopConstraintIdentifier = "UnifiedToggleInput.FloatingReturnKey.InputTop"
        static let floatingReturnKeyActiveAnchorPriority = UILayoutPriority(999)
        static let floatingReturnKeyInactiveAnchorPriority = UILayoutPriority(250)

        /// Gap kept between the bottom of the expanded UTI and the top of the keyboard when
        /// constraining the UTI's growth to the available space (landscape).
        static let utiLandscapeKeyboardGap: CGFloat = 8

        /// Transcript kept visible above the expanded iPad input so the chat never disappears behind it.
        static let iPadFullTabChatInputTopClearance: CGFloat = 120

        // Bottom is longer to accommodate concurrent keyboard descent.
        static func omnibarTransitionDuration(isBottom: Bool, isFloatingUIEnabled: Bool) -> TimeInterval {
            FloatingOmnibarTransitionMetrics.duration(isBottom: isBottom, isFloatingUIEnabled: isFloatingUIEnabled)
        }

        /// Stretch the icon fade-in past UTI's collapse so the build-up reads rather than front-loading.
        static let omnibarIconFadeInDurationMultiplier: Double = 1.2
    }

    enum UnifiedInputChromeBackgroundState: String {
        case standardChrome
        case aiTabSearchChromeHidden
        case aiTabChatChromeHidden
    }

    func setUpUnifiedToggleInputIfNeeded() {
        // Idempotent: callable from loadInitialViewIfNeeded, MainCoordinator.startOnboardingFlowIfNotSeenBefore,
        // and onboardingCompleted — first call that passes the gates wins.
        guard unifiedToggleInputCoordinator == nil,
              unifiedToggleInputFeature.isFullTabChatInputAvailable else { return }

        let aiChatPreferences = AIChatPreferencesPersistor()
        let stateStore = UnifiedInputStateStore(
            preferences: aiChatPreferences,
            toggleModeStorage: toggleModeStorage,
            startsNewChatsOnDefault: featureFlagger.isFeatureOn(.aiChatNewChatDefaultModel)
        )
        stateStore.observeTabsModel(tabManager.normalTabsModel)
        stateStore.observeTabsModel(tabManager.fireModeTabsModel)
        self.unifiedInputStateStore = stateStore

        let initialToggleEnabled = isAIChatSearchInputToggleEnabledForCurrentOnboardingState()
        let coordinator = UnifiedToggleInputCoordinator(
            host: .omnibar,
            isToggleEnabled: initialToggleEnabled,
            isFireTab: isCurrentTabFireTab(),
            // iPad hosts the input only on Duck.ai tabs, where a Search mode would have no suggestions surface.
            hidesToggleOnDuckAITab: isIPadFullTabChatInput || unifiedToggleInputFeature.isToggleHiddenOnDuckAITab,
            duckAiNativeStorageHandler: duckAiNativeStorageHandler,
            preferences: aiChatPreferences,
            toggleModeStorage: toggleModeStorage,
            stateStore: stateStore,
            syncService: syncService,
            aiChatSyncCleaner: aiChatSyncCleaner,
            recentModalPromptStatusProvider: promoCoordinationService,
            duckAIWideEventInstrumentation: duckAIWideEventInstrumentation,
            attachmentPasteEnabled: unifiedToggleInputFeature.isAttachmentPasteEnabled,
            userDefaultModelStorage: { [weak self] isFireTab in
                isFireTab ? self?.duckAiFireModeStorageHandler : self?.duckAiNativeStorageHandler
            },
            floatingUIManager: floatingUIManager,
            duckAiFireModeStorageHandler: duckAiFireModeStorageHandler,
            scheduleInputFocus: { [weak self] focus in self?.newTabTransitions.scheduleInputFocus(focus) }
        )
        coordinator.delegate = self
        coordinator.pageTypeProvider = { [weak self] in self?.currentPromptPageType() }
        coordinator.duckAIEntrySourceProvider = { [weak self] in self?.tabManager.currentTabsModel.currentTab?.duckAIEntrySource }
        coordinator.addressBarPositionProvider = { [weak self] in self?.appSettings.iPhoneAddressBarPosition }
        coordinator.updateVoiceSearchAvailability(voiceSearchHelper.isVoiceSearchEnabled)
        coordinator.updateAIChatShortcutAvailability(aiChatAddressBarExperience.shouldShowDuckAIAddressBarButton)
        coordinator.browserTabAttachmentSourceProvider = { [weak self] uid in
            guard let self, let tab = (tabManager.normalTabsModel.tabs + tabManager.fireModeTabsModel.tabs)
                .first(where: { $0.uid == uid }) else { return nil }
            return tabManager.makeTabAttachmentSource(for: tab)
        }
        self.unifiedToggleInputCoordinator = coordinator

        if isIPadFullTabChatInput {
            finishIPadFullTabChatInputSetUp(coordinator)
            return
        }

        coordinator.onAnimatedDismissToOmnibar = { [weak self] completion in
            guard let self, let coordinator = self.unifiedToggleInputCoordinator else { return }
            self.dismissUnifiedToggleInputOmnibarSession(coordinator: coordinator, completion: completion)
        }

        installUnifiedToggleInputViewController(coordinator.viewController)
        coordinator.viewController.shouldBeginTextInput = { [weak self] in
            self?.refuseRestingFocusAndActivate() != true
        }
        coordinator.onWillActivateFromOmnibar = { [weak self] in
            // Reparents before the session state the placement resolver reads exists, since focus follows at once.
            self?.placeUnifiedToggleInputInChromeForSession()
        }
        coordinator.bottomCardFloor = { [weak self] in
            self?.viewCoordinator.bottomCardFloorInWindow ?? .greatestFiniteMagnitude
        }
        coordinator.onNewTabPageRestingModePicked = { [weak self] in
            self?.scheduleRestingNewTabPageActivation()
        }

        if let omniBarVC = viewCoordinator.omniBar as? DefaultOmniBarViewController {
            omniBarVC.unifiedToggleInputOmnibarActivating = self
        }

        setUpAIChatTabChatHeader()
        setUpFocusedInputTopBar()

        // If the Duck.ai fire onboarding flow armed its lock before the coordinator existed
        // (coordinator creation is deferred until after linear onboarding completes), sync
        // the persisted lock state to both freshly-created objects now.
        if duckAIFireOnboardingFlow.controlsLocked {
            coordinator.setOnboardingControlsLocked(true)
            aiChatTabChatHeaderView?.setOnboardingLocked(true)
        }
        installUnifiedInputContentViewController()
        let mentions = BrowserTabMentionSuggestionsController(coordinator: coordinator, parentView: view)
        browserTabMentionSuggestionsController = mentions
        coordinator.onTabMentionSuggestionsChanged = { [weak mentions] in mentions?.show($0) }
        newChatHintsPresenter = NewChatHintsPresenter(coordinator: coordinator,
                                                      parentView: view,
                                                      swipeOverlay: swipeTabsCoordinator?.swipeOverlayView)
        viewCoordinator.viewsFollowingAITabCollapsedBar = newChatHintsPresenter.map { [$0.row] } ?? []
        installFloatingReturnKeyViewController()
        installDuckAIKeyboardEdgeSweep()
        installSwipeTabsGesturesForUnifiedInput()
        viewCoordinator.isAITabCollapsedBarFloatingOffsetEnabled = { [weak self] in
            self?.isDuckAIAndInputLiquidGlassEnabled == true
        }

        subscribeToIntentPublisher(coordinator)
        subscribeToModeChanges(coordinator)
        subscribeToSystemEvents()
        subscribeToToggleSettings()

        // Immediately reconcile chrome for the already-selected tab. If a tab was
        // selected before UTI existed (e.g. a duck.ai tab opened from onboarding
        // before linear onboarding completed), the legacy nav bar would otherwise
        // remain visible until the next tab-change event triggered a refresh.
        if let currentTab {
            refreshUnifiedToggleInput(for: currentTab)
        }
        refreshUnifiedToggleInputPlacement()
    }

    func updateUnifiedToggleInputKeyboardVisibility(_ keyboardVisible: Bool) {
        unifiedToggleInputCoordinator?.updateOmnibarInputVisibility(
            keyboardVisible,
            isDismissingOmnibar: viewCoordinator.isOmnibarDismissInProgress
        )
        updateFloatingReturnKeyVisibility()
    }

    var isCurrentTabUsingUnifiedInputAIChrome: Bool {
        unifiedToggleInputFeature.isAvailable && currentTab?.isAITab == true
    }

    /// Toolbar visibility decision for the current tab, built from live chrome state.
    private func toolbarVisibilityDecision() -> ToolbarVisibilityDecision {
        ToolbarVisibilityDecision.resolve(.init(
            isCurrentTabUsingUnifiedInputAIChrome: isCurrentTabUsingUnifiedInputAIChrome,
            isLargeWidth: AppWidthObserver.shared.isLargeWidth,
            isInMinimalChromeLayout: isInMinimalChromeLayout,
            isFloatingWebInputEditing: viewCoordinator.isWebInputEditing
        ))
    }

    /// AI-tab bottom-chrome decision for the current tab (native input bar + voice pill).
    func aiTabChromeDecision() -> AITabChromeDecision {
        AITabChromeDecision.resolve(.init(
            isOnAITab: currentTab?.isAITab == true,
            isAIChatInputHiddenByFrontend: unifiedToggleInputCoordinator?.aiChatInputBoxVisibility == .hidden,
            isVoiceSessionActive: unifiedToggleInputCoordinator?.isVoiceSessionActive == true
        ))
    }

    /// Hides the bottom UTI input bar when FE asks to hide the chat input. Idempotent.
    func reconcileAIChatInputChromeForCurrentTab() {
        // Only AI tabs have an AI chat input to reconcile. For a non-AI tabs this can
        //  cause glitches in the positioning of the bars.
        guard currentTab?.isAITab == true else { return }
        let hidesInputBar = aiTabChromeDecision().hidesInputBar
        if hidesInputBar {
            // Hiding the bar doesn't resign its text field, which would leave the keyboard up over nothing.
            unifiedToggleInputCoordinator?.viewController.deactivateInput()
        }
        if isIPadFullTabChatInput {
            currentTab?.setFullTabChatInputHidden(hidesInputBar)
            updateIPadChatListButtonPlacement()
            return
        }
        if viewCoordinator.setAITabBottomChromeHidden(hidesInputBar) {
            currentTab?.updateWebViewBottomAnchor(for: currentBarsVisibility)
        }
    }

    /// Paints the header + status strip the voice colour while the voice chrome is active. Idempotent.
    func reconcileVoiceSessionChromeForCurrentTab() {
        // iPad keeps its address bar and tabs bar through voice, so there is no chrome to repaint.
        guard !isIPadFullTabChatInput else { return }
        let voiceChromeActive = aiTabChromeDecision().voiceChromeActive
        let backgroundColor = voiceChromeActive ? voiceModeBackgroundColor : nil
        aiChatTabChatHeaderView?.setVoiceSessionActive(voiceChromeActive, backgroundColor: backgroundColor)
        viewCoordinator.setVoiceMode(backgroundColor: backgroundColor)
        setNeedsStatusBarAppearanceUpdate()
    }

    /// The exact colour the FE sent via `voiceModeOpened`, falling back to the design-system token.
    private var voiceModeBackgroundColor: UIColor {
        let hex = unifiedToggleInputCoordinator?.voiceModeBackgroundColorHex
        return hex.flatMap(UIColor.init(voiceModeHex:)) ?? UIColor(singleUseColor: .duckAIVoiceModeBackground)
    }

    /// Applies both AI-chrome reconciles together — call from every refresh path so adding a new
    /// per-tab signal doesn't require remembering all three call sites.
    func reconcileAIChromeForCurrentTab() {
        reconcileAIChatInputChromeForCurrentTab()
        reconcileVoiceSessionChromeForCurrentTab()
    }

    /// Programmatic dismiss of an active UTI omnibar session (the intent-path used by
    /// `dismissOmniBar`, toolbar buttons, etc.). On a Duck.ai tab this routes through the snap
    /// dismiss so the AI tab's auto-expand doesn't bring the keyboard back up.
    func deactivateUnifiedToggleInputOmnibarSession(animated: Bool = true) {
        guard let coordinator = unifiedToggleInputCoordinator, coordinator.isOmnibarSession else { return }
        if currentTab?.isAITab == true {
            // Already snaps back to AI-tab chrome (no crossfade), so `animated` doesn't apply here.
            dismissFocusedOmnibarToAITabChrome(coordinator: coordinator)
        } else {
            coordinator.deactivateToOmnibar(animateDismiss: animated)
        }
    }

    /// Hides the toolbar on AI tabs; restores it on non-AI tabs. Idempotent; safe with the feature flag off.
    func reconcileToolbarVisibilityForCurrentTab() {
        applyToolbarVisibility(toolbarVisibilityDecision())
    }

    /// Renders a resolved toolbar decision. On a hidden-flip the full bars layout is recomputed;
    /// otherwise the toolbar's constraint is re-derived from the single constant source so it can't
    /// linger off-screen after a transient AI-tab phase.
    private func applyToolbarVisibility(_ decision: ToolbarVisibilityDecision) {
        let wasHidden = viewCoordinator.toolbar.isHidden
        viewCoordinator.toolbar.isHidden = decision.isHidden
        if wasHidden != decision.isHidden {
            setBarsVisibility(currentBarsVisibility, animated: false, animationDuration: nil)
        } else if !decision.isHidden {
            updateToolbarConstant(currentBarsVisibility)
        }
    }

    func activateUnifiedToggleInput(for tab: Tab) {
        unifiedToggleInputCoordinator?.activateForTab(tab.uid)
    }

    func refreshUnifiedToggleInput(for tab: TabViewController) {
        guard unifiedToggleInputFeature.isFullTabChatInputAvailable,
              let coordinator = unifiedToggleInputCoordinator else {
            return
        }
        if isIPadFullTabChatInput {
            refreshIPadFullTabChatInput(for: tab, coordinator: coordinator)
            return
        }

        let isRefreshingCurrentTab = coordinator.currentTabUID == tab.tabModel.uid
        activateUnifiedToggleInput(for: tab.tabModel)

        let action = refreshAction(for: tab, coordinator: coordinator, isRefreshingCurrentTab: isRefreshingCurrentTab)
        if !action.isAITab {
            coordinator.tabLeftDuckAI(tab.tabModel.uid)
        }

        switch action {
        case .unbindInactiveNonAITab(let needsLayoutRefresh):
            refreshInactiveNonAITab(needsLayoutRefresh: needsLayoutRefresh)
            tab.updateWebViewBottomAnchor(for: currentBarsVisibility)
            return
        case .refreshAITab(let behavior):
            let completedRefresh = refreshAITab(tab: tab, coordinator: coordinator, behavior: behavior)
            if !completedRefresh {
                return
            }
        case .refreshNonAITab:
            refreshNonAITab(tab: tab, coordinator: coordinator)
        case .preserveOmnibarSession:
            return
        }

        tab.updateWebViewBottomAnchor(for: currentBarsVisibility)
    }

    func applyUnifiedInputChromeBackground(_ state: UnifiedInputChromeBackgroundState, updateWebView: Bool = true) {

        let usesFloatingAIChrome: Bool
        if #available(iOS 26, *) {
            usesFloatingAIChrome = isDuckAIAndInputLiquidGlassEnabled
        } else {
            usesFloatingAIChrome = false
        }
        let statusBackgroundPresentation: MainViewCoordinator.StatusBackgroundPresentation
        let rootBackgroundColor: UIColor
        let navigationBarContainerColor: UIColor?
        let inputContentContainerColor: UIColor
        let unifiedToggleInputContainerColor: UIColor
        let webViewBackgroundColor: UIColor?

        switch state {
        case .standardChrome:
            statusBackgroundPresentation = .standard
            rootBackgroundColor = ThemeManager.shared.currentTheme.mainViewBackgroundColor
            navigationBarContainerColor = isFloatingUIEnabled
                ? .clear
                : ThemeManager.shared.currentTheme.barBackgroundColor
            inputContentContainerColor = .clear
            unifiedToggleInputContainerColor = .clear
            webViewBackgroundColor = nil
        case .aiTabSearchChromeHidden:
            // Match the top status background so the area around the input card — and the area
            // behind the keyboard's translucency — blend with the chat surface. The web view
            // also takes the same colour so the brief moment after a frame change (before
            // WKWebView's out-of-process renderer catches up) shows the same colour rather
            // than the parent flashing through.
            statusBackgroundPresentation = .aiTabSearchChromeHidden
            rootBackgroundColor = UIColor(designSystemColor: .panel)
            navigationBarContainerColor = rootBackgroundColor
            inputContentContainerColor = .clear
            unifiedToggleInputContainerColor = .clear
            webViewBackgroundColor = rootBackgroundColor
        case .aiTabChatChromeHidden:
            statusBackgroundPresentation = .aiTabChatChromeHidden
            inputContentContainerColor = .clear
            if usesFloatingAIChrome {
                rootBackgroundColor = UIColor(singleUseColor: .duckAIWebViewBackground)
                navigationBarContainerColor = .clear
                unifiedToggleInputContainerColor = .clear
            } else if unifiedToggleInputCoordinator?.isInputEditing == true {
                rootBackgroundColor = UIColor(singleUseColor: .duckAIContextualSheetBackground)
                navigationBarContainerColor = rootBackgroundColor
                unifiedToggleInputContainerColor = .clear
            } else {
                rootBackgroundColor = UIColor(designSystemColor: .surfaceCanvas)
                navigationBarContainerColor = .clear
                unifiedToggleInputContainerColor = rootBackgroundColor
            }
            webViewBackgroundColor = rootBackgroundColor
        }

        viewCoordinator.setStatusBackgroundPresentation(statusBackgroundPresentation)
        if case .standardChrome = state {
            refreshStatusBarBackgroundAfterAIChrome()
        }

        view.backgroundColor = rootBackgroundColor
        viewCoordinator.navigationBarContainer.backgroundColor = navigationBarContainerColor
        viewCoordinator.unifiedInputContentContainer?.backgroundColor = inputContentContainerColor
        viewCoordinator.unifiedToggleInputContainer.backgroundColor = unifiedToggleInputContainerColor
        unifiedToggleInputCoordinator?.viewController.view.backgroundColor = .clear

        if case .aiTabChatChromeHidden = state, usesFloatingAIChrome {
            currentTab?.pullToRefreshViewAdapter?.backgroundColorOverride = UIColor(singleUseColor: .duckAIWebViewBackground)
        } else {
            currentTab?.pullToRefreshViewAdapter?.backgroundColorOverride = nil
        }

        guard updateWebView else { return }
        if let webView = currentTab?.webView {
            webView.backgroundColor = webViewBackgroundColor
            webView.scrollView.backgroundColor = webViewBackgroundColor
            webView.underPageBackgroundColor = webViewBackgroundColor
            currentTab?.applyFloatingAIChromeBackground(usesFloatingAIChrome && currentTab?.isAITab == true ? rootBackgroundColor : nil)
            currentTab?.pullToRefreshViewAdapter?.webViewBackgroundDidChange()
        }
    }

    func recomputeNavigationBarContainerHeightIfNeeded() {
        // A staged session is measured before the window exists and re-measures transiently once it does; confirming reconciles.
        guard let coordinator = unifiedToggleInputCoordinator,
              coordinator.isInputEditing, !hasStagedNewTabPageFocus else {
            return
        }
        if isIPadFullTabChatInput {
            // The iPad input sizes itself inside the tab; the navigation bar container holds the address bar.
            updateIPadFullTabChatInputHeightCap(coordinator: coordinator)
            return
        }
        updateLandscapeEditingCap()
        var height = coordinator.editingHeight()
        if let cap = landscapeEditingHeightCap {
            height = min(height, cap)
        }
        guard viewCoordinator.constraints.navigationBarContainerHeight.constant != height else {
            // Keyboard layout may have resized the bar while focused content still has the old inset.
            viewCoordinator.navigationBarContainer.superview?.layoutIfNeeded()
            coordinator.pushContentInsets()
            return
        }
        viewCoordinator.constraints.navigationBarContainerHeight.constant = height
        viewCoordinator.navigationBarContainer.superview?.layoutIfNeeded()
        coordinator.pushContentInsets()
        // A growing card doesn't change the new tab page's frame, so it never gets marked for layout —
        // a dialog offset below the card has to be told directly.
        newTabPageViewController?.refreshContextualOnboardingDialogLayout()
    }

    /// Caps the expandable editing field to the space above the keyboard in landscape (the field
    /// scrolls internally), and lifts the cap in portrait. The single source of truth for the cap;
    /// call it from any path that changes the keyboard, orientation, or content.
    func updateLandscapeEditingCap() {
        guard let coordinator = unifiedToggleInputCoordinator, coordinator.isInputEditing else { return }
        if isIPadFullTabChatInput {
            updateIPadFullTabChatInputHeightCap(coordinator: coordinator)
            return
        }
        coordinator.viewController.setAvailableExpandedHeight(landscapeEditingHeightCap)
    }

    /// Height budget above the keyboard the expanded UTI must fit within, or nil when unconstrained.
    var landscapeEditingHeightCap: CGFloat? {
        isPhoneLandscape ? availableUTIEditingHeight() : nil
    }

    private func availableUTIEditingHeight() -> CGFloat {
        // Measure from the top safe-area edge — a stable reference. The container's own top moves
        // with its height when it's keyboard-anchored from the bottom, so it can't be used here.
        let keyboardTopY = view.keyboardLayoutGuide.layoutFrame.minY
        let safeAreaTopY = view.safeAreaInsets.top
        return max(0, keyboardTopY - safeAreaTopY - Constants.utiLandscapeKeyboardGap)
    }

}

// MARK: - UTI Refresh-Action Decision (pure)

enum UnifiedToggleInputRefreshAction: Equatable {
    case unbindInactiveNonAITab(needsLayoutRefresh: Bool)
    case refreshAITab(AITabRefreshBehavior)
    case refreshNonAITab
    /// The coordinator is mid-omnibar session on a non-AI tab — leave it alone.
    case preserveOmnibarSession

    var isAITab: Bool {
        if case .refreshAITab = self { return true }
        return false
    }
}

enum AITabRefreshBehavior: Equatable {
    case preserveCurrentPresentation(allowsEarlyReturn: Bool)
    case showCollapsed(expandAfterRefresh: Bool)
    case showExpanded
}

private extension URL {

    /// Read only for a tab already known to be Duck.ai, so it skips the host check a custom Duck.ai URL would fail.
    var autoSubmitsDuckAIPrompt: Bool {
        URLComponents(url: self, resolvingAgainstBaseURL: false)?.queryItems?.contains {
            $0.name == AIChatURLParameters.autoSubmitPromptQueryName && $0.value == AIChatURLParameters.autoSubmitPromptQueryValue
        } == true
    }
}

struct UnifiedToggleInputRefreshActionInputs: Equatable {
    let tabIsAITab: Bool
    let tabURL: URL?
    let tabLinkURL: URL?
    let tabIsVoiceModeRequested: Bool
    let tabRequestsDeepLinkSurface: Bool
    let tabRequestsNewChatInput: Bool
    let coordinatorIsAITabState: Bool
    /// The new tab transition carries an expanded input into a new chat; without it the input collapses first, as before.
    let keepsExpandedInputForNewChat: Bool
    let coordinatorIsActive: Bool
    let coordinatorIsOmnibarSession: Bool
    let coordinatorHasSubmittedPrompt: Bool
    let isAITabChatHeaderContainerHidden: Bool
    let isNavigationChromeHidden: Bool
    let isFloatingUIEnabled: Bool
    let isRefreshingCurrentTab: Bool
    let isAddressBarPositionCurrent: Bool
    var isArrivingByTabSwipe = false
}

extension MainViewController {

    static func decideRefreshAction(for inputs: UnifiedToggleInputRefreshActionInputs) -> UnifiedToggleInputRefreshAction {
        // A tab opened for a new chat starts focused, even when the tab it came from left the input collapsed.
        if inputs.tabRequestsNewChatInput {
            // From an expanded input it stays expanded, so the keyboard doesn't drop and rise again.
            return .refreshAITab(inputs.keepsExpandedInputForNewChat ? .showExpanded : .showCollapsed(expandAfterRefresh: true))
        }

        // During a fresh navigation (e.g. opening a chat in a new tab), `tabModel.link` is briefly
        // set to nil before WebView reports the new URL. `tab.isAITab` is link-derived, so it would
        // momentarily report false and route us through `refreshNonAITab` → `coordinator.hide()`,
        // tearing down the UTI we just set up. Preserve the same tab's AI presentation through that
        // window — the next refresh, after WebView reports the URL, resolves correctly.
        if inputs.tabLinkURL == nil && inputs.coordinatorIsAITabState && inputs.isRefreshingCurrentTab {
            return .refreshAITab(.preserveCurrentPresentation(allowsEarlyReturn: true))
        }

        if !inputs.tabIsAITab {
            if !inputs.coordinatorIsActive && inputs.isAITabChatHeaderContainerHidden {
                let needsLayoutRefresh = !inputs.isFloatingUIEnabled
                    || !inputs.isRefreshingCurrentTab
                    || inputs.isNavigationChromeHidden
                    || !inputs.isAddressBarPositionCurrent
                return .unbindInactiveNonAITab(needsLayoutRefresh: needsLayoutRefresh)
            }
            if inputs.coordinatorIsOmnibarSession {
                return .preserveOmnibarSession
            }
            return .refreshNonAITab
        }

        // `tab.url` lags behind `tab.link?.url` during a freshly-opened tab; use the same
        // fallback for hasExistingChat so we don't spuriously auto-expand the UTI on top of
        // an existing-chat URL whose query string only just arrived.
        let resolvedURL = inputs.tabURL ?? inputs.tabLinkURL
        let isVoiceMode = resolvedURL?.isDuckAIVoiceMode == true || inputs.tabIsVoiceModeRequested

        // A swipe may pass through this tab on the way to another, so it never brings up the keyboard.
        if inputs.isArrivingByTabSwipe {
            return .refreshAITab(.showCollapsed(expandAfterRefresh: false))
        }

        if inputs.coordinatorIsAITabState {
            // Voice never inherits an expanded chat presentation: voice hides the input box, so once it ends the bottom chrome would render expanded (no fire button / app menu) over a non-focused tab. Force collapse so the standard collapsed accessories return on dismiss.
            if isVoiceMode {
                return .refreshAITab(.showCollapsed(expandAfterRefresh: false))
            }
            return .refreshAITab(.preserveCurrentPresentation(allowsEarlyReturn: inputs.isNavigationChromeHidden))
        }

        let hasExistingChat = resolvedURL?.duckAIChatID != nil
        let isSidebarOpen = resolvedURL?.isDuckAISidebarOpen == true
        let isSettingsOpen = resolvedURL?.isDuckAISettingsOpen == true
        // A prompt sent from elsewhere (e.g. the iPad address bar) is answered here, so the keyboard stays down like the web input.
        let autoSubmitsPrompt = resolvedURL?.autoSubmitsDuckAIPrompt == true
        let shouldExpandAfterRefresh = !hasExistingChat && !inputs.coordinatorHasSubmittedPrompt && !autoSubmitsPrompt && !isVoiceMode && !isSidebarOpen && !isSettingsOpen && !inputs.tabRequestsDeepLinkSurface
        return .refreshAITab(.showCollapsed(expandAfterRefresh: shouldExpandAfterRefresh))
    }
}

extension MainViewController {

    /// While Dax Dialogs are still in progress, the onboarding Search vs Search & Duck.ai choice
    /// is not applied to AIChatSettings yet. Use that pending choice for UTI presentation so
    /// Search-only hides the toggle, while Search & Duck.ai keeps it visible.
    func isAIChatSearchInputToggleEnabledForCurrentOnboardingState() -> Bool {
        onboardingSearchExperienceSettingsResolver.deferredValue ?? aiChatSettings.isAIChatSearchInputUserSettingsEnabled
    }
}

extension MainViewController {

    func installUnifiedToggleInputViewController(_ inputVC: UnifiedToggleInputViewController) {
        inputVC.view.translatesAutoresizingMaskIntoConstraints = false
        // The view moves in before addChild, so a view coming from another parent never leaves the window.
        viewCoordinator.unifiedToggleInputContainer.addSubview(inputVC.view)
        addChild(inputVC)
        NSLayoutConstraint.activate([
            inputVC.view.topAnchor.constraint(equalTo: viewCoordinator.unifiedToggleInputContainer.topAnchor),
            inputVC.view.leadingAnchor.constraint(equalTo: viewCoordinator.unifiedToggleInputContainer.leadingAnchor),
            inputVC.view.trailingAnchor.constraint(equalTo: viewCoordinator.unifiedToggleInputContainer.trailingAnchor),
            inputVC.view.bottomAnchor.constraint(equalTo: viewCoordinator.unifiedToggleInputContainer.bottomAnchor),
        ])
        inputVC.didMove(toParent: self)
        viewCoordinator.unifiedToggleInputViewController = inputVC
        newChatHintsPresenter?.pinToInputCard()
    }

    func subscribeToIntentPublisher(_ coordinator: UnifiedToggleInputCoordinator) {
        coordinator.intentPublisher
            .sink { [weak self] intent in
                self?.handleUnifiedToggleInputIntent(intent)
            }
            .store(in: &unifiedToggleInputCancellables)
    }

    private func applyEditModeChrome(_ isEditing: Bool) {
        setDuckAITranscriptDimmedForEditing(isEditing)
        aiChatTabChatHeaderView?.isHidden = isEditing
        aiChatEditHeaderView?.isHidden = !isEditing
    }

    private func setDuckAITranscriptDimmedForEditing(_ isEditing: Bool) {
        if isEditing {
            guard currentTab?.isAITab == true, let webView = currentTab?.webView else { return }
            if whitenedTranscriptWebView !== webView {
                whitenedContainerOriginalBackground = webView.superview?.backgroundColor
            }
            whitenedTranscriptWebView = webView
            webView.superview?.backgroundColor = UIColor(singleUseColor: .duckAIContextualSheetBackground)
            UIView.animate(withDuration: 0.2) { webView.alpha = 0 }
        } else {
            // Restore the exact web view we whitened, not `currentTab`'s — the tab may have changed.
            let webView = whitenedTranscriptWebView
            whitenedTranscriptWebView = nil
            webView?.superview?.backgroundColor = whitenedContainerOriginalBackground
            whitenedContainerOriginalBackground = nil
            UIView.animate(withDuration: 0.2) { webView?.alpha = 1 }
        }
    }

    func subscribeToModeChanges(_ coordinator: UnifiedToggleInputCoordinator) {
        coordinator.onModeChangeStarted = { [weak self, weak coordinator] mode in
            guard let self, let coordinator else { return }
            SwitchMotionProbe.shared.start(root: self.view, card: self.viewCoordinator.navigationBarContainer,
                                           key: coordinator.floatingReturnKeyViewController.view)
            switchMotionLogger.log("TG modeChangeStarted \(String(describing: mode), privacy: .public) \(SwitchMotionProbe.shared.describe(), privacy: .public)")
            self.moveTopBarCardIfNeeded(for: mode, coordinator: coordinator)
        }
        coordinator.performKeyboardSwappingChange = { [weak self] change in
            guard let self else { return change() }
            self.keyboardSwapMotionHold.hold(during: change)
        }
        coordinator.modeChangePublisher
            .sink { [weak self] mode in
                self?.handleModeChange(mode)
            }
            .store(in: &unifiedToggleInputCancellables)

        coordinator.userModeChangePublisher
            .sink { [weak self] mode in
                self?.recordToggleUsed(mode)
            }
            .store(in: &unifiedToggleInputCancellables)

        coordinator.attachmentsChangePublisher
            .sink { [weak self] in
                guard let self, let coordinator = unifiedToggleInputCoordinator else { return }
                if coordinator.isInputEditing {
                    // Attachments grow the card, so re-cap before sizing or it overflows in landscape.
                    updateLandscapeEditingCap()
                    adjustUI(withKeyboardFrame: latestKeyboardFrame, in: 0.2, animationCurve: .curveEaseInOut)
                } else if coordinator.isParkedOnNewTabPage, !coordinator.isRestoringAttachments,
                          !coordinator.viewController.currentAttachments.isEmpty {
                    scheduleRestingNewTabPageActivation()
                }
                updateFloatingReturnKeyVisibility()
            }
            .store(in: &unifiedToggleInputCancellables)

        coordinator.textChangePublisher
            .sink { [weak self] _ in
                self?.updateFloatingReturnKeyVisibility()
            }
            .store(in: &unifiedToggleInputCancellables)

        coordinator.onFloatingReturnKeyAvailabilityChanged = { [weak self] in
            self?.updateFloatingReturnKeyVisibility()
        }

        coordinator.textChangePublisher
            .sink { [weak self] text in
                self?.recordNewTabPageSessionTextEntry(text)
            }
            .store(in: &unifiedToggleInputCancellables)

        // AI-tab search mode swaps suggestions in/out at the empty↔non-empty text boundary.
        coordinator.textChangePublisher
            .map { $0.isEmpty }
            .removeDuplicates()
            .sink { [weak self] _ in
                guard let self, let coordinator = self.unifiedToggleInputCoordinator,
                      coordinator.isSearchOnAITab else { return }
                self.updateUnifiedInputContentVisibility(for: coordinator)
            }
            .store(in: &unifiedToggleInputCancellables)

        // Refresh Dax overlay visibility while onboarding as omnibar text changes.
        coordinator.textChangePublisher
            .sink { [weak self] _ in
                guard let self, let coordinator = self.unifiedToggleInputCoordinator,
                      !self.daxDialogsManager.hasSeenOnboarding,
                      coordinator.isOmnibarSession else { return }
                self.updateUnifiedInputContentVisibility(for: coordinator)
            }
            .store(in: &unifiedToggleInputCancellables)
    }

    private func focusedCardBackdrop(coordinator: UnifiedToggleInputCoordinator) -> FocusedCardBackdrop {
        .resolve(transition: viewCoordinator.newTabPageInputPresentation.transition,
                 isFocusedContentVisible: coordinator.computeRenderState().isContentVisible)
    }

    private func view(for backdrop: FocusedCardBackdrop, coordinator: UnifiedToggleInputCoordinator) -> UIView? {
        switch backdrop {
        case .newTabPage: redesignedNewTabPage?.view
        case .focusedContent: coordinator.contentViewController.view
        }
    }

    /// The page's modules stay in place and fade in as the card glides over them, as the backdrop does.
    /// The escape hatch sits in the card's path, so it waits for the card to land.
    private func revealNewTabPageModulesUnderGlidingCard(arrivingAfter cardArrival: TimeInterval) {
        guard let page = newTabPageViewController as? NewTabPageInputTransitionSource,
              page.focusedPose?.showsModules == true else { return }
        let escapeHatch = page.focusedEscapeHatchView
        page.focusedModuleViews.filter { $0 !== escapeHatch }.forEach { InPlaceCrossfade.reveal($0) }
        escapeHatch.map { CardLandingReveal.reveal($0, after: cardArrival) }
    }

    /// The inline page shows its new look at once; the suggestions show theirs once they answer the new mode's query
    /// and the card has landed, since they lie in its path.
    private func revealNewLook(of backdropView: UIView, _ backdrop: FocusedCardBackdrop, mode: TextEntryMode,
                               cardArrival: TimeInterval, coordinator: UnifiedToggleInputCoordinator) {
        switch backdrop {
        case .newTabPage:
            InPlaceCrossfade.reveal(backdropView)
        case .focusedContent:
            let cardLanding = CACurrentMediaTime() + cardArrival
            coordinator.contentViewController.whenContentResolves(for: mode) { [weak backdropView] in
                guard let backdropView else { return }
                InPlaceCrossfade.reveal(backdropView, holdingFor: cardLanding - CACurrentMediaTime())
            }
        }
    }

    private func focusedCardPlacement(for mode: TextEntryMode) -> FocusedInputPlacement {
        DuckAIInputPlacementPolicy(featureFlagger: featureFlagger)
            .placement(for: mode, addressBarPosition: appSettings.currentAddressBarPosition, isPhoneLandscape: isPhoneLandscape)
    }

    /// The page behind a card resting on the keyboard keeps its full height, so its clearance follows the keyboard.
    func refreshKeyboardCardContentClearance() {
        guard let coordinator = unifiedToggleInputCoordinator, coordinator.placement == .aboveKeyboardUnderTopBar,
              coordinator.isInputEditing else { return }
        coordinator.pushContentInsets()
    }

    /// Orientation is an input to the card's placement, so a rotation places it again, moving with the rotation.
    func placeFocusedCardForNewOrientation(alongside transition: UIViewControllerTransitionCoordinatorContext) {
        guard let coordinator = unifiedToggleInputCoordinator else { return }
        placeFocusedCard(for: coordinator.inputMode, coordinator: coordinator,
                         motion: .withRunningAnimation(duration: transition.transitionDuration))
    }

    private func placeFocusedCard(for mode: TextEntryMode, coordinator: UnifiedToggleInputCoordinator, motion: FocusedCardMotion = .glide) {
        if appSettings.currentAddressBarPosition.isBottom {
            placeCardBesideBottomBar(for: mode, coordinator: coordinator)
        } else {
            moveTopBarCardIfNeeded(for: mode, coordinator: coordinator, motion: motion)
        }
    }

    /// Beside a bottom address bar the card stays put while the top bar comes or goes and the content crossfades.
    private func placeCardBesideBottomBar(for mode: TextEntryMode, coordinator: UnifiedToggleInputCoordinator) {
        let placement = focusedCardPlacement(for: mode)
        guard coordinator.isOmnibarSession, placement != coordinator.placement else { return }
        let backdrop = focusedCardBackdrop(coordinator: coordinator)
        let backdropView = view(for: backdrop, coordinator: coordinator)
        backdropView.map { InPlaceCrossfade.fadeOutCurrentLook(of: $0) }
        coordinator.placeOmnibarCardInPlace(at: placement, for: mode)
        viewCoordinator.focusedCardSlot.placeBesideBottomBar(placement)
        if let backdropView {
            revealNewLook(of: backdropView, backdrop, mode: mode, cardArrival: 0, coordinator: coordinator)
        }
    }

    /// The card moves between the top bar and the keyboard while the content behind it crossfades in place.
    /// Only an omnibar session places its card; the Duck.ai tab's input keeps its own layout.
    private func moveTopBarCardIfNeeded(for mode: TextEntryMode,
                                        coordinator: UnifiedToggleInputCoordinator,
                                        motion: FocusedCardMotion = .glide) {
        guard let placement = topBarCardDestination(for: mode, coordinator: coordinator) else { return }
        let backdrop = focusedCardBackdrop(coordinator: coordinator)
        let backdropView = view(for: backdrop, coordinator: coordinator)
        // The hatch rests on the card, so it moves with it instead of crossfading in place.
        let heldShownHatch = coordinator.contentViewController.holdEscapeHatch()
        let fadeInterval = toggleGlideSignposter.beginInterval("fadeOutCurrentLook")
        backdropView.map {
            // Only a hatch in the pictured content is a pending change the picture must leave out.
            InPlaceCrossfade.fadeOutCurrentLook(of: $0, includesPendingChanges: heldShownHatch && backdrop == .focusedContent)
        }
        toggleGlideSignposter.endInterval("fadeOutCurrentLook", fadeInterval)
        let moveInterval = toggleGlideSignposter.beginInterval("placeAndGlide")
        defer { toggleGlideSignposter.endInterval("placeAndGlide", moveInterval) }
        // The content crossfades in place, so its insets for the new card position apply at once.
        let glide = coordinator.contentViewController.placeContentWithoutAnimation {
            coordinator.placeOmnibarCard(at: placement, for: mode)
            return viewCoordinator.focusedCardSlot.move(to: placement, motion: motion) { [weak self] in
                self?.resizeCard(committing: mode, coordinator: coordinator)
                // The page's modules sit against the card, so they move to their new pose with it.
                self?.refreshFocusedNewTabPagePose(animated: false)
            }
        }
        revealNewTabPageModulesUnderGlidingCard(arrivingAfter: glide.arrivalTime)
        // The return key sits in the card's path, so it waits for the card to land.
        CardLandingReveal.reveal(coordinator.floatingReturnKeyViewController.view, after: glide.arrivalTime)
        coordinator.contentViewController.rideWithCard(glide)
        // The glide commits the mode, so the new look is the new mode's.
        if let backdropView {
            revealNewLook(of: backdropView, backdrop, mode: mode, cardArrival: glide.arrivalTime, coordinator: coordinator)
        }
    }

    /// Where the omnibar card moves for `mode`, or nil when it stays put.
    private func topBarCardDestination(for mode: TextEntryMode, coordinator: UnifiedToggleInputCoordinator) -> FocusedInputPlacement? {
        guard coordinator.isOmnibarSession, appSettings.currentAddressBarPosition == .top else { return nil }
        let placement = focusedCardPlacement(for: mode)
        return placement != coordinator.placement ? placement : nil
    }

    /// Runs on the card's motion, so the card resizes for the picked mode on the same timing as it moves.
    private func resizeCard(committing mode: TextEntryMode, coordinator: UnifiedToggleInputCoordinator) {
        viewCoordinator.constraints.navigationBarContainerHeight.constant = coordinator.commitModeForCardMove(mode)
        view.layoutIfNeeded()
    }

    func handleModeChange(_ mode: TextEntryMode) {
        guard let coordinator = unifiedToggleInputCoordinator else { return }
        updateDuckAIKeyboardEdgeSweep()

        if coordinator.isOmnibarSession, let page = redesignedNewTabPage {
            page.selectedInputMode = mode
        }

        if coordinator.isParkedOnNewTabPage {
            redesignedNewTabPage?.selectedInputMode = mode
        } else if coordinator.isOmnibarSession {
            handleOmnibarModeChange(mode, coordinator: coordinator)
        } else if coordinator.isAITabExpanded {
            handleAITabModeChange(mode, coordinator: coordinator)
        } else if coordinator.isAITabState && mode == .aiChat {
            coordinator.showExpanded(inputMode: .aiChat)
        }
        updateFloatingReturnKeyVisibility()
    }

    func recordToggleUsed(_ mode: TextEntryMode) {
        if let tab = tabManager.currentTabsModel.currentTab, tab.link == nil {
            ntpAfterIdleInstrumentation.toggleUsedFromNTP(afterIdle: tab.openedAfterIdle)
        }
        postIdleSessionInstrumentation.toggleUsed()
        recordNewTabPageSessionToggleSwitch(to: mode)
    }

    func handleOmnibarModeChange(_ mode: TextEntryMode, coordinator: UnifiedToggleInputCoordinator) {
        let modeChangeInterval = toggleGlideSignposter.beginInterval("handleOmnibarModeChange")
        defer { toggleGlideSignposter.endInterval("handleOmnibarModeChange", modeChangeInterval) }
        // The empty-state logo morph is driven by the SwiftUI host (`FocusedLogoModel`) off the committed
        // mode — no manager animation here.
        updateUnifiedInputContentVisibility(for: coordinator)
        syncBottomOmnibarAnchorIfNeeded(for: coordinator)
        adjustUI(withKeyboardFrame: latestKeyboardFrame, in: 0.2, animationCurve: .curveEaseInOut)
        unifiedToggleInputCoordinator?.syncContentInputMode(mode)
        updateFloatingReturnKeyVisibility()
        placeFocusedCard(for: mode, coordinator: coordinator)
        guard viewCoordinator.newTabPageInputPresentation.transition == .inlineInput else { return }
        // The card can report its new height before the toolbar change has laid out; measure again once it has.
        DispatchQueue.main.async { [weak self] in
            Logger(subsystem: "com.duckduckgo.mobile.ios", category: "ToggleGlide").log("TG remeasure async t=\(CACurrentMediaTime(), privacy: .public)")
            let remeasureInterval = toggleGlideSignposter.beginInterval("remeasure")
            defer { toggleGlideSignposter.endInterval("remeasure", remeasureInterval) }
            UIView.animate(withDuration: 0.2, delay: 0, options: [.beginFromCurrentState, .curveEaseInOut]) {
                self?.recomputeNavigationBarContainerHeightIfNeeded()
            }
            self?.refreshFocusedNewTabPagePose()
        }
    }

    func handleAITabModeChange(_ mode: TextEntryMode, coordinator: UnifiedToggleInputCoordinator) {
        UIView.performWithoutAnimation {
            updateUnifiedInputContentVisibility(for: coordinator)
            let chromeBackgroundState = aiTabChromeBackgroundState(for: coordinator.computeRenderState())
            applyUnifiedInputChromeBackground(chromeBackgroundState)
            viewCoordinator.navigationBarContainer.superview?.layoutIfNeeded()
        }
        adjustUI(withKeyboardFrame: latestKeyboardFrame, in: 0.2, animationCurve: .curveEaseInOut)

        if keyboardShowing,
           !coordinator.viewController.isInputFirstResponder,
           currentTab?.aiChatContextualSheetCoordinator.isSheetPresented != true {
            DispatchQueue.main.async { [weak self, weak coordinator] in
                guard let self, let coordinator, coordinator.isAITabExpanded,
                      !self.aiTabChromeDecision().hidesInputBar else { return }
                coordinator.activateInput()
            }
        }
    }

    func subscribeToSystemEvents() {
        unifiedToggleInputCoordinator?.onSubscriptionUpsellAvailabilityChanged = { [weak self] in
            guard let self, let coordinator = self.unifiedToggleInputCoordinator else { return }
            self.aiChatTabChatHeaderView?.setAllowsSubscriptionUpsell(coordinator.modelStore.shouldShowHeaderUpsell)
            self.updateIPadChatListSidebarUpgrade(allowsSubscriptionUpsell: coordinator.modelStore.shouldShowHeaderUpsell)
        }

        NotificationCenter.default.publisher(for: .speechRecognizerDidChangeAvailability)
            .sink { [weak self] _ in
                guard let self else { return }
                self.unifiedToggleInputCoordinator?.updateVoiceSearchAvailability(self.voiceSearchHelper.isVoiceSearchEnabled)
            }
            .store(in: &unifiedToggleInputCancellables)

        // Live `hideChatInput` / `showChatInput` updates from FE on the currently bound tab.
        // Tab-switch reconciles already happen via the refresh path.
        unifiedToggleInputCoordinator?.aiChatInputBoxVisibilityPublisher
            .removeDuplicates()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                self?.reconcileAIChatInputChromeForCurrentTab()
            }
            .store(in: &unifiedToggleInputCancellables)

        unifiedToggleInputCoordinator?.isVoiceSessionActivePublisher
            .removeDuplicates()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                self?.reconcileVoiceSessionChromeForCurrentTab()
            }
            .store(in: &unifiedToggleInputCancellables)

        NotificationCenter.default.publisher(for: .entitlementsDidChange)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                guard let self else { return }
                self.unifiedToggleInputCoordinator?.fetchModels()
                if self.currentTab?.isAITab == true {
                    self.refreshAIChatTabChatHeaderSubscriptionState()
                }
            }
            .store(in: &unifiedToggleInputCancellables)

        // Voice chrome syncs off the FE's paint events (`voiceModeOpened`/`Closed`), not the mic events.
        NotificationCenter.default.publisher(for: .aiChatVoiceModeOpened)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] notification in
                guard let webView = notification.object as? WKWebView else { return }
                let backgroundColorHex = notification.userInfo?[AIChatNotificationUserInfoKey.voiceModeBackgroundColor] as? String
                self?.updateVoiceSessionActive(true, backgroundColorHex: backgroundColorHex, for: webView)
            }
            .store(in: &unifiedToggleInputCancellables)

        NotificationCenter.default.publisher(for: .aiChatVoiceModeClosed)
            .compactMap { $0.object as? WKWebView }
            .receive(on: DispatchQueue.main)
            .sink { [weak self] webView in
                self?.updateVoiceSessionActive(false, backgroundColorHex: nil, for: webView)
            }
            .store(in: &unifiedToggleInputCancellables)

        NotificationCenter.default.publisher(for: .aiChatNewImageGenerationChatStarted)
            .compactMap { $0.object as? WKWebView }
            .receive(on: DispatchQueue.main)
            .sink { [weak self] webView in
                self?.handleNewImageGenerationChatStarted(for: webView)
            }
            .store(in: &unifiedToggleInputCancellables)


        NotificationCenter.default.publisher(for: .aiChatShowModelPicker)
            .compactMap { $0.object as? WKWebView }
            .receive(on: DispatchQueue.main)
            .sink { [weak self] in self?.handleShowPicker(.model, for: $0) }
            .store(in: &unifiedToggleInputCancellables)

        NotificationCenter.default.publisher(for: .aiChatShowReasoningPicker)
            .compactMap { $0.object as? WKWebView }
            .receive(on: DispatchQueue.main)
            .sink { [weak self] in self?.handleShowPicker(.reasoning, for: $0) }
            .store(in: &unifiedToggleInputCancellables)

        NotificationCenter.default.publisher(for: .aiChatOpenFilePicker)
            .compactMap { $0.object as? WKWebView }
            .receive(on: DispatchQueue.main)
            .sink { [weak self] in self?.handleShowPicker(.attachment, for: $0) }
            .store(in: &unifiedToggleInputCancellables)

    }

    private enum AIChatPickerRequest {
        case model, reasoning, attachment
    }

    /// Routes an FE picker CTA to the foreground Duck.ai tab's UTI.
    private func handleShowPicker(_ picker: AIChatPickerRequest, for webView: WKWebView) {
        let isCurrent = tabManager.controller(forWebView: webView) === currentTab
        let isAITab = currentTab?.isAITab == true
        guard isCurrent, isAITab, let coordinator = unifiedToggleInputCoordinator else {
            return
        }
        switch picker {
        case .model: coordinator.presentModelPickerForActiveChat()
        case .reasoning: coordinator.presentReasoningPickerForActiveChat()
        case .attachment: coordinator.presentFilePickerForActiveChat()
        }
    }

    /// Updates the foreground tab's UTI to reflect an FE-initiated image-generation chat.
    /// Backgrounded tabs without a live coordinator are intentionally ignored — revisit if
    /// the FE starts firing this for non-foreground chats.
    private func handleNewImageGenerationChatStarted(for webView: WKWebView) {
        guard let controller = tabManager.controller(forWebView: webView),
              controller === currentTab,
              unifiedToggleInputCoordinator != nil else { return }
        // Mirror the New-Chat-from-sidebar path (`aiChatContentHandlerDidReceiveNewChatCreated`):
        // defer so the URL-change refresh lands first, then run `startNewChat` + `showExpanded`
        // on a clean state. `selectTool` slots between them because `startNewChat` resets tools.
        DispatchQueue.main.async { [weak self] in
            guard let self,
                  let coordinator = self.unifiedToggleInputCoordinator,
                  self.tabManager.controller(forWebView: webView) === self.currentTab else { return }
            coordinator.startNewChat()
            coordinator.selectTool(.imageGeneration)
            coordinator.showExpanded(inputMode: .aiChat)
        }
    }

    private func updateVoiceSessionActive(_ active: Bool, backgroundColorHex: String?, for webView: WKWebView) {
        guard let controller = tabManager.controller(forWebView: webView) else { return }
        if controller === currentTab, let coordinator = unifiedToggleInputCoordinator {
            coordinator.voiceModeBackgroundColorHex = backgroundColorHex
            coordinator.isVoiceSessionActive = active
            return
        }
        guard let stateStore = unifiedInputStateStore else { return }
        let current = stateStore.state(for: controller.tabModel.uid)
        var updated = current
        updated.isVoiceSessionActive = active
        if updated != current {
            stateStore.update(updated, for: controller.tabModel.uid)
        }
    }

    func subscribeToToggleSettings() {
        NotificationCenter.default.publisher(for: .aiChatSettingsChanged)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                guard let self, let coordinator = self.unifiedToggleInputCoordinator else { return }
                let enabled = self.isAIChatSearchInputToggleEnabledForCurrentOnboardingState()
                coordinator.updateToggleEnabled(enabled)
                coordinator.updateAIChatShortcutAvailability(self.aiChatAddressBarExperience.shouldShowDuckAIAddressBarButton)
                self.updateDuckAIKeyboardEdgeSweep()
            }
            .store(in: &unifiedToggleInputCancellables)
    }

    func refreshAction(for tab: TabViewController, coordinator: UnifiedToggleInputCoordinator, isRefreshingCurrentTab: Bool) -> UnifiedToggleInputRefreshAction {
        let inputs = UnifiedToggleInputRefreshActionInputs(
            tabIsAITab: tab.isAITab,
            tabURL: tab.url,
            tabLinkURL: tab.link?.url,
            tabIsVoiceModeRequested: tab.isVoiceModeRequested,
            tabRequestsDeepLinkSurface: tab.isDuckAIDeepLinkSurfaceRequested || tab.isOpenedForChatList,
            tabRequestsNewChatInput: tab.tabModel.newChatInputRequest != nil,
            coordinatorIsAITabState: coordinator.isAITabState,
            keepsExpandedInputForNewChat: isNewTabTransitionEnabled && coordinator.isAITabExpanded,
            coordinatorIsActive: coordinator.isActive,
            coordinatorIsOmnibarSession: coordinator.isOmnibarSession,
            coordinatorHasSubmittedPrompt: coordinator.hasSubmittedPrompt,
            isAITabChatHeaderContainerHidden: viewCoordinator.aiChatTabChatHeaderContainer.isHidden,
            isNavigationChromeHidden: viewCoordinator.isNavigationChromeHidden,
            isFloatingUIEnabled: isFloatingUIEnabled,
            isRefreshingCurrentTab: isRefreshingCurrentTab,
            isAddressBarPositionCurrent: viewCoordinator.addressBarPosition == appSettings.currentAddressBarPosition,
            isArrivingByTabSwipe: isSelectingTabBySwipe
        )
        return MainViewController.decideRefreshAction(for: inputs)
    }

    func refreshInactiveNonAITab(needsLayoutRefresh: Bool) {
        // Loading callbacks for the same web tab must not cancel chrome animations or
        // reload the swipe collection while the user is scrolling.
        if needsLayoutRefresh {
            viewCoordinator.hideAITabChrome()
        }
        applyUnifiedInputChromeBackground(.standardChrome)
        if needsLayoutRefresh {
            viewCoordinator.moveAddressBarToPosition(appSettings.currentAddressBarPosition)
            refreshViewsBasedOnAddressBarPosition(appSettings.currentAddressBarPosition)
        }
        // Reconcile toolbar against the now-non-AI current tab. Skip `showBars()` here (unlike
        // `refreshNonAITab`) — at app launch this runs before `SwipeTabsCoordinator`'s
        // collection is ready and would assert.
        reconcileToolbarVisibilityForCurrentTab()
        reconcileAIChromeForCurrentTab()
        if needsLayoutRefresh {
            restoreCurrentBarsVisibilityAfterLayoutRefresh()
        }
    }

    func refreshAITab(
        tab: TabViewController,
        coordinator: UnifiedToggleInputCoordinator,
        behavior: AITabRefreshBehavior
    ) -> Bool {
        prepareAITabInput(tab: tab, coordinator: coordinator)
        // Before the early-return so AI→AI tab transitions (`preserveCurrentPresentation`) also
        // override the `UIView`-default-visible borders on a freshly-bound tab.
        tab.borderView.isTopVisible = false
        tab.borderView.isBottomVisible = false
        viewCoordinator.ensureNavContainerOwnershipForUnifiedToggleInputIfNeeded()
        reconcileToolbarVisibilityForCurrentTab()
        reconcileAIChromeForCurrentTab()

        if case .preserveCurrentPresentation(let allowsEarlyReturn) = behavior, allowsEarlyReturn {
            syncPreservedAITabPresentation(coordinator: coordinator)
            if isDuckAIAndInputLiquidGlassEnabled {
                tab.updateWebViewBottomAnchor(for: currentBarsVisibility)
            }
            return false
        }
        ensureStandardChromeVisibleForAITabRefresh()
        if isFloatingUIEnabled {
            tab.updateWebViewBottomAnchor(for: currentBarsVisibility)
        } else {
            tab.webView.scrollView.contentInset = .zero
        }
        // We're swapping into AI-tab layout, not dismissing the omnibar in place.
        // Skip the dismiss animation — otherwise it runs concurrently with the AI-tab show
        // and the user perceives a top-to-bottom slide.
        coordinator.deactivateToOmnibar(animateDismiss: false)
        viewCoordinator.showAITabChrome()
        applyUnifiedInputChromeBackground(.aiTabChatChromeHidden)

        applyAITabRefreshBehavior(behavior, coordinator: coordinator)
        // Re-run: the early reconcile read pre-transition coordinator state.
        reconcileToolbarVisibilityForCurrentTab()

        updateUnifiedInputContentVisibility(for: coordinator)
        refreshAIChatTabChatHeaderSubscriptionState()
        updateScrollInteractionIfNeeded()
        return true
    }

    /// The tab-side half of an AI-tab refresh, shared by iPhone and iPad: binds the tab's chat and
    /// consumes the tab's one-shot input requests.
    func prepareAITabInput(tab: TabViewController, coordinator: UnifiedToggleInputCoordinator) {
        let tabURL = tab.url ?? tab.link?.url
        let hasExistingChat = tabURL?.duckAIChatID != nil
        bindAITabIfPossible(tab: tab, coordinator: coordinator, hasExistingChat: hasExistingChat)
        // Assert input-hidden synchronously for voice-mode tabs so the bottom chrome doesn't
        // flash visible during the FE's "Connecting…" window. One-shot intent — consume the
        // flag here so later refreshes (e.g. AI→AI navigation taking the preserve-current
        // path) don't re-hide the UTI after the FE has shown it. The navy chrome itself is
        // driven by the FE's `voiceModeOpened`/`Closed` events, which fire at the paint moment.
        if tab.isVoiceModeRequested, coordinator.aiChatInputBoxVisibility != .hidden {
            coordinator.aiChatInputBoxVisibility = .hidden
        }
        if tab.isVoiceModeRequested {
            coordinator.holdNewChatForVoice()
        }
        tab.isVoiceModeRequested = false
        tab.isDuckAIDeepLinkSurfaceRequested = false
        applyNewChatInputRequest(of: tab, to: coordinator)
    }

    func bindAITabIfPossible(tab: TabViewController, coordinator: UnifiedToggleInputCoordinator, hasExistingChat: Bool) {
        if let userScript = tab.userScripts?.aiChatUserScript {
            coordinator.bindToTab(userScript, hasExistingChat: hasExistingChat)
            if hasExistingChat, let chatID = tab.webView.url?.duckAIChatID {
                coordinator.restoreLastUsedModel(forChatID: chatID)
                coordinator.restoreLastUsedReasoningMode(forChatID: chatID)
            }
            if let chatUpdatesPublisher = tab.userScripts?.duckAiNativeStorageUserScript?.chatUpdatesPublisher {
                coordinator.observeChatUpdates(chatUpdatesPublisher)
            }
        }
    }

    /// Consumed once the new tab's input is bound, so its tool lands on that tab.
    func applyNewChatInputRequest(of tab: TabViewController, to coordinator: UnifiedToggleInputCoordinator) {
        guard let request = tab.tabModel.newChatInputRequest else { return }
        tab.tabModel.newChatInputRequest = nil
        if let tool = request.tool {
            coordinator.selectTool(tool, createImageEntryPoint: request.createImageEntryPoint)
        }
        if let sharedContent = request.sharedContent {
            attachSharedContent(sharedContent, to: coordinator, tabUID: tab.tabModel.uid)
        }
    }

    func ensureStandardChromeVisibleForAITabRefresh() {
        guard swipeTabsCoordinator?.tabsModel != nil else { return }
        showBars()
    }
}

extension MainViewController {

    var floatingAIChatHeaderObscuredHeight: CGFloat {
        guard #available(iOS 26, *), isDuckAIAndInputLiquidGlassEnabled,
              currentTab?.isAITab == true,
              viewCoordinator.aiChatTabChatHeaderContainer?.isHidden == false else { return 0 }
        return view.safeAreaInsets.top + AIChatTabChatHeaderView.preferredHeight
    }

    func aiTabChromeBackgroundState(for renderState: UTIRenderState) -> UnifiedInputChromeBackgroundState {
        renderState.isContentVisible ? .aiTabSearchChromeHidden : .aiTabChatChromeHidden
    }
}

extension MainViewController {

    func applyAITabRefreshBehavior(_ behavior: AITabRefreshBehavior, coordinator: UnifiedToggleInputCoordinator) {
        switch behavior {
        case .preserveCurrentPresentation:
            break
        case .showCollapsed(let expandAfterRefresh):
            coordinator.showCollapsed()
            guard expandAfterRefresh else { return }
            DispatchQueue.main.async { [weak self, weak coordinator] in
                guard let self, let coordinator, coordinator.isAITabState,
                      !self.aiTabChromeDecision().hidesInputBar else { return }
                coordinator.showExpanded(inputMode: .aiChat)
            }
        case .showExpanded where aiTabChromeDecision().hidesInputBar:
            coordinator.showCollapsed()
        case .showExpanded:
            coordinator.showExpanded(inputMode: .aiChat)
        }
    }
}

private extension MainViewController {

    func syncPreservedAITabPresentation(coordinator: UnifiedToggleInputCoordinator) {
        let renderState = coordinator.computeRenderState()
        let chromeBackgroundState = aiTabChromeBackgroundState(for: renderState)
        applyUnifiedInputChromeBackground(chromeBackgroundState)
        updateUnifiedInputContentVisibility(for: coordinator)
        refreshAIChatTabChatHeaderSubscriptionState()
    }

    func refreshNonAITab(tab: TabViewController, coordinator: UnifiedToggleInputCoordinator) {
        viewCoordinator.hideAITabChrome()
        // Must run before the layout pass below, which reads live UTI visibility for the anchor.
        if coordinator.isActive {
            coordinator.deactivateToOmnibar()
            coordinator.hide()
            coordinator.unbind()
        }
        viewCoordinator.moveAddressBarToPosition(appSettings.currentAddressBarPosition)
        refreshViewsBasedOnAddressBarPosition(appSettings.currentAddressBarPosition)
        applyUnifiedInputChromeBackground(.standardChrome)
        tab.borderView.updateForAddressBarPosition(appSettings.currentAddressBarPosition)
        tab.borderView.isBottomVisible = true
        reconcileToolbarVisibilityForCurrentTab()
        reconcileAIChromeForCurrentTab()
        // Snap chrome revealed — prior chat-scroll could have hidden bars under the AI header, so without this the omnibar flies in on return.
        chromeManager.reset(animated: false)
        updateScrollInteractionIfNeeded()
        refreshUnifiedToggleInputPlacement()
    }

    func setUpAIChatTabChatHeader() {
        let headerView = AIChatTabChatHeaderView(isFireModeEnabled: fireModeCapability.isFireModeEnabled,
                                                 shouldShowImageGeneration: featureFlagger.isFeatureOn(.aiChatNativeSidebar),
                                                 usesFloatingAIChrome: isDuckAIAndInputLiquidGlassEnabled,
                                                 layout: AIChatTabChatHeaderView.Layout(featureFlagger: featureFlagger,
                                                                                        homeButton: AIChatTabHomeButtonFeature(featureFlagger: featureFlagger)))
        headerView.delegate = self
        headerView.newTabOpening = newTabTransitions
        headerView.translatesAutoresizingMaskIntoConstraints = false
        viewCoordinator.aiChatTabChatHeaderContainer.addSubview(headerView)
        NSLayoutConstraint.activate([
            headerView.topAnchor.constraint(equalTo: viewCoordinator.aiChatTabChatHeaderContainer.topAnchor),
            headerView.leadingAnchor.constraint(equalTo: viewCoordinator.aiChatTabChatHeaderContainer.leadingAnchor),
            headerView.trailingAnchor.constraint(equalTo: viewCoordinator.aiChatTabChatHeaderContainer.trailingAnchor),
            headerView.bottomAnchor.constraint(equalTo: viewCoordinator.aiChatTabChatHeaderContainer.bottomAnchor),
        ])
        headerView.setTabIconState(
            count: tabManager.currentTabsModel.count,
            hasUnread: tabManager.currentTabsModel.hasUnread,
            isFireMode: tabManager.currentBrowsingMode == .fire
        )
        self.aiChatTabChatHeaderView = headerView
        viewCoordinator.aiChatTabChatHeaderView = headerView

        let editHeaderView = AIChatEditHeaderView(usesFloatingAIChrome: isDuckAIAndInputLiquidGlassEnabled)
        editHeaderView.delegate = self
        editHeaderView.translatesAutoresizingMaskIntoConstraints = false
        editHeaderView.isHidden = true
        viewCoordinator.aiChatTabChatHeaderContainer.addSubview(editHeaderView)
        NSLayoutConstraint.activate([
            editHeaderView.topAnchor.constraint(equalTo: viewCoordinator.aiChatTabChatHeaderContainer.topAnchor),
            editHeaderView.leadingAnchor.constraint(equalTo: viewCoordinator.aiChatTabChatHeaderContainer.leadingAnchor),
            editHeaderView.trailingAnchor.constraint(equalTo: viewCoordinator.aiChatTabChatHeaderContainer.trailingAnchor),
            editHeaderView.bottomAnchor.constraint(equalTo: viewCoordinator.aiChatTabChatHeaderContainer.bottomAnchor),
        ])
        self.aiChatEditHeaderView = editHeaderView
    }

    func setUpFocusedInputTopBar() {
        viewCoordinator.focusedCardSlot.makeTopBar = { [unowned self] in
            let bar = FocusedInputTopBarView(usesFloatingAIChrome: isDuckAIAndInputLiquidGlassEnabled)
            bar.onAction = { [weak self] action in self?.handleFocusedInputTopBarAction(action) }
            bar.setTabIconState(count: tabManager.currentTabsModel.count,
                                hasUnread: tabManager.currentTabsModel.hasUnread,
                                isFireMode: tabManager.currentBrowsingMode == .fire)
            focusedInputTopBar = bar
            return bar
        }
    }

    private func handleFocusedInputTopBarAction(_ action: FocusedInputTopBarAction) {
        switch action {
        case .back:
            unifiedToggleInputCoordinator?.goBack()
        case .chats:
            PixelKit.fire(FocusedInputTopBarPixel.chatsButtonTapped, frequency: .dailyAndCount)
            openAIChatHistory(source: .addressBar)
        case .tabs:
            requestTabSwitcher()
        }
    }

    internal func refreshAIChatTabChatHeaderSubscriptionState() {
        Task { @MainActor [weak self] in
            let isActive = (try? await AppDependencyProvider.shared.subscriptionManager.isFeatureEnabled(.paidAIChat)) ?? false
            self?.isPaidAIChatEnabledForSwipe = isActive
            guard let self, let coordinator = self.unifiedToggleInputCoordinator else { return }
            self.aiChatTabChatHeaderView?.configure(
                isSubscriptionActive: isActive,
                allowsSubscriptionUpsell: coordinator.modelStore.shouldShowHeaderUpsell)
            self.updateIPadChatListSidebarUpgrade(isSubscriptionActive: isActive,
                                                  allowsSubscriptionUpsell: coordinator.modelStore.shouldShowHeaderUpsell)
        }
    }
}

extension MainViewController {

    func updateUnifiedInputContentVisibility(for coordinator: UnifiedToggleInputCoordinator) {
        updateUnifiedInputContentVisibility(for: coordinator, renderState: coordinator.computeRenderState())
    }

    /// The collapsed-footer pose — how the Duck.ai chat input and its separator sit at the bottom of the
    /// screen — reads the coordinator's live display state; the chrome below it still trusts `renderState`.
    func updateUnifiedInputContentVisibility(for coordinator: UnifiedToggleInputCoordinator, renderState: UTIRenderState) {
        if isIPadFullTabChatInput {
            // iPad keeps its own address bar and tabs bar, which already carry fire and the app menu; only Chats can flank.
            updateIPadChatListButtonPlacement()
            return
        }
        let isOnAITab = currentTab?.isAITab == true
        coordinator.contentViewController.forceBottomBarLayout = coordinator.isAITabState

        let isAITabCollapsed = coordinator.isAITabCollapsed
        coordinator.viewController.setFlankingAccessoriesVisible(isAITabCollapsed ? .all : [])
        viewCoordinator.setAITabCollapsedTopSeparatorVisible(isAITabCollapsed)

        applyTopChromeState(renderState: renderState, isOnAITab: isOnAITab, coordinator: coordinator)
    }

    func applyTopChromeState(renderState: UTIRenderState, isOnAITab: Bool, coordinator: UnifiedToggleInputCoordinator) {
        updateUnifiedInputContentPresentation(presentation: newTabPageInputPresentation, isOnAITab: isOnAITab)
        if isOnAITab, viewCoordinator.isNavigationChromeHidden {
            let chromeBackgroundState = aiTabChromeBackgroundState(for: renderState)
            applyUnifiedInputChromeBackground(chromeBackgroundState, updateWebView: false)
        }

        viewCoordinator.updateUnifiedToggleInputColors(
            inputView: coordinator.viewController.view
        )

        if renderState.isContentVisible {
            coordinator.contentViewController.setActive(true)
            coordinator.syncContentInputMode(renderState.contentInputMode, animated: false)
            coordinator.pushContentInsets()
            viewCoordinator.showUnifiedInputContent()
            coordinator.contentViewController.refreshVisibleContentIfNeeded()
        } else {
            coordinator.contentViewController.setActive(false)
            viewCoordinator.hideUnifiedInputContent()
        }

        if isOnAITab {
            if renderState.isContentVisible {
                viewCoordinator.hideAIChatTabChatHeader()
            } else {
                viewCoordinator.showAIChatTabChatHeader()
            }
            if viewIfLoaded?.window != nil {
                view.layoutIfNeeded()
            }
        }
    }

    func installUnifiedInputContentViewController() {
        guard let coordinator = unifiedToggleInputCoordinator,
              let container = viewCoordinator.unifiedInputContentContainer else {
            return
        }

        let contentVC = coordinator.contentViewController
        contentVC.suggestionTrayDependencies = suggestionTrayDependencies
        contentVC.delegate = self
        contentVC.onDismissRequested = { [weak self] in
            guard let self, let coordinator = self.unifiedToggleInputCoordinator else { return }
            if coordinator.isOmnibarSession {
                self.onExperimentalAddressBarCancelPressed()
                if let tab = self.tabManager.currentTabsModel.currentTab, tab.link == nil {
                    self.ntpAfterIdleInstrumentation.backButtonUsedFromNTP(afterIdle: tab.openedAfterIdle)
                }
                self.postIdleSessionInstrumentation.backPressed()
                self.recordNewTabPageSessionAction(.utiBackArrow)
                self.dismissUnifiedToggleInputOmnibarSession(coordinator: coordinator)
            } else if coordinator.isAITabExpanded {
                coordinator.showCollapsed()
            }
        }
        contentVC.onSwipeDownRequested = { [weak self] in
            guard let self, let coordinator = self.unifiedToggleInputCoordinator else { return }
            self.cancelPendingAppOpenKeyboard()
            self.recordNewTabPageSessionAction(.dismissKeyboard)
            coordinator.dismissOmnibarKeyboard()
        }

        addChild(contentVC)
        contentVC.view.translatesAutoresizingMaskIntoConstraints = false
        container.addSubview(contentVC.view)
        NSLayoutConstraint.activate([
            contentVC.view.topAnchor.constraint(equalTo: container.topAnchor),
            contentVC.view.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            contentVC.view.trailingAnchor.constraint(equalTo: container.trailingAnchor),
            contentVC.view.bottomAnchor.constraint(equalTo: container.bottomAnchor),
        ])
        contentVC.didMove(toParent: self)
        updateUnifiedInputContentPresentation(presentation: newTabPageInputPresentation, isOnAITab: currentTab?.isAITab == true)
    }

    /// Selects presentation only. The content controller and its view stay installed for the session.
    func updateUnifiedInputContentPresentation(presentation: NewTabPageInputPresentation, isOnAITab: Bool) {
        let surface = presentation.redesignedFocusedSurface(isOnAITab: isOnAITab, isOnWebPage: currentTab?.link != nil)
        let isWebPageSurfaceAvailable = NewTabPageRedesignFeature(featureFlagger: featureFlagger, keyValueStore: keyValueStore).isAvailable
        let contentViewController = unifiedToggleInputCoordinator?.contentViewController
        contentViewController?.redesignedFocusedSurface =
            surface == .webPage && !isWebPageSurfaceAvailable ? nil : surface
        let usesRedesignedLayout = contentViewController?.usesRedesignedNewTabPageLayout == true
        // The resting card on the New Tab Page is the same card, so it takes the same surface, glass included.
        let restsOnNewTabPage = presentation == .resting(usesUnifiedInput: true)
        unifiedToggleInputCoordinator?.viewController.setUsesNewTabPageCardBackground(usesRedesignedLayout || restsOnNewTabPage)
        viewCoordinator.focusedStateBackground.backgroundColor = usesRedesignedLayout ? .clear : UIColor(designSystemColor: .panel)
        let contentContainer = viewCoordinator.unifiedInputContentContainer as? MainViewFactory.UnifiedInputContentContainer
        contentContainer?.passesTouchThrough = usesRedesignedLayout ? { [weak self, weak contentContainer] point in
            guard let contentContainer, let page = self?.newTabPageViewController as? NewTabPageInputTransitionSource else { return false }
            return page.focusedModulesContain(point, in: contentContainer)
        } : nil
        contentViewController?.onRedesignedSearchModulesVisibilityChange = { [weak self] _ in
            self?.refreshFocusedNewTabPagePose()
        }
    }

    func installDuckAIKeyboardEdgeSweep() {
        let sweepView = DuckAIKeyboardEdgeSweepView()
        sweepView.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(sweepView)
        NSLayoutConstraint.activate([
            sweepView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            sweepView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            sweepView.topAnchor.constraint(equalTo: view.keyboardLayoutGuide.topAnchor),
            sweepView.bottomAnchor.constraint(equalTo: view.bottomAnchor),
        ])
        duckAIKeyboardEdgeSweepView = sweepView
    }

    /// Plays the keyboard edge sweep once whenever the keyboard belongs to the Duck.ai input.
    func updateDuckAIKeyboardEdgeSweep(keyboardTargetFrame: CGRect? = nil) {
        guard let coordinator = unifiedToggleInputCoordinator else { return }
        let isActive = DuckAIKeyboardEdgeSweepView.isActive(
            isFeatureOn: featureFlagger.isFeatureOn(.unifiedToggleInputKeyboardEdgeSweep),
            isUserSettingEnabled: aiChatSettings.isKeyboardAnimationEnabled,
            isInputEditing: coordinator.isOmnibarSession,
            inputMode: coordinator.inputMode,
            isUnifiedToggleInputAvailable: unifiedToggleInputFeature.isAvailable
        )
        let keyboardTargetHeight: CGFloat?
        if isActive, let keyboardTargetFrame {
            let keyboardFrameInView = view.convert(keyboardTargetFrame, from: nil)
            let intersection = view.bounds.intersection(keyboardFrameInView)
            keyboardTargetHeight = intersection.isNull ? 0 : intersection.height
        } else {
            keyboardTargetHeight = nil
        }
        duckAIKeyboardEdgeSweepView?.update(isActive: isActive, keyboardTargetHeight: keyboardTargetHeight)
    }

    func installFloatingReturnKeyViewController() {
        guard let coordinator = unifiedToggleInputCoordinator else { return }

        let floatingVC = coordinator.floatingReturnKeyViewController
        floatingVC.delegate = self

        addChild(floatingVC)
        floatingVC.view.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(floatingVC.view)
        let keyboardBottomConstraint = floatingVC.view.bottomAnchor.constraint(equalTo: view.keyboardLayoutGuide.topAnchor, constant: -8)
        keyboardBottomConstraint.identifier = Constants.floatingReturnKeyKeyboardBottomConstraintIdentifier
        keyboardBottomConstraint.priority = Constants.floatingReturnKeyActiveAnchorPriority
        let inputTopConstraint = floatingVC.view.bottomAnchor.constraint(equalTo: viewCoordinator.unifiedToggleInputContainer.topAnchor, constant: -8)
        inputTopConstraint.identifier = Constants.floatingReturnKeyInputTopConstraintIdentifier
        inputTopConstraint.priority = Constants.floatingReturnKeyInactiveAnchorPriority
        unifiedToggleInputFloatingReturnKeyKeyboardBottomConstraint = keyboardBottomConstraint
        unifiedToggleInputFloatingReturnKeyInputTopConstraint = inputTopConstraint
        NSLayoutConstraint.activate([
            keyboardBottomConstraint,
            inputTopConstraint,
            floatingVC.view.trailingAnchor.constraint(equalTo: view.trailingAnchor),
        ])
        floatingVC.didMove(toParent: self)
        floatingVC.view.isHidden = true
    }

    func updateFloatingReturnKeyVisibility() {
        guard let coordinator = unifiedToggleInputCoordinator else { return }
        let renderState = coordinator.computeRenderState()
        // In phone landscape the return key moves into the tools toolbar (between the model
        // chip and submit) so it clears the Dynamic Island; otherwise it floats above the UTI.
        let useInlineToolbarReturnKey = renderState.isFloatingReturnKeyVisible && isPhoneLandscape
        let showFloating = renderState.isFloatingReturnKeyVisible && !isPhoneLandscape
        switchMotionLogger.log("TG floatingKey update show=\(showFloating, privacy: .public) above=\(showFloating && renderState.cardPosition == .bottom, privacy: .public) inheritedDur=\(UIView.inheritedAnimationDuration, privacy: .public) t=\(CACurrentMediaTime(), privacy: .public)")
        updateFloatingReturnKeyAnchor(aboveUnifiedInput: showFloating && renderState.cardPosition == .bottom)
        coordinator.floatingReturnKeyViewController.view.isHidden = !showFloating
        coordinator.viewController.isToolbarReturnKeyHidden = !useInlineToolbarReturnKey
    }

    var isPhoneLandscape: Bool {
        guard UIDevice.current.userInterfaceIdiom == .phone else { return false }
        return view.window?.windowScene?.interfaceOrientation.isLandscape ?? false
    }

    func updateFloatingReturnKeyAnchor(aboveUnifiedInput: Bool) {
        unifiedToggleInputFloatingReturnKeyKeyboardBottomConstraint?.priority = aboveUnifiedInput
            ? Constants.floatingReturnKeyInactiveAnchorPriority
            : Constants.floatingReturnKeyActiveAnchorPriority
        unifiedToggleInputFloatingReturnKeyInputTopConstraint?.priority = aboveUnifiedInput
            ? Constants.floatingReturnKeyActiveAnchorPriority
            : Constants.floatingReturnKeyInactiveAnchorPriority
    }
}

extension MainViewController {

    var isEscapeHatchHandoff: Bool {
        guard isNewTabPageVisible, escapeHatchForEditingState() != nil,
              let content = unifiedToggleInputCoordinator?.contentViewController else { return false }
        // Only content the resting page also shows hands off; a logo over favorites or focused recents still fade.
        return content.isShowingEscapeHatchContent
            && (newTabPageViewController?.restingContentIsFavorites == true ? content.isShowingFavoritesContent : content.isShowingLogoContent)
    }

    func resetLegacyScrollForDismiss(coordinator: UnifiedToggleInputCoordinator?, duration: TimeInterval) {
        guard let coordinator, coordinator.contentViewController.usesScrollableEscapeHatch,
              !coordinator.contentViewController.usesRedesignedNewTabPageLayout else { return }
        coordinator.contentViewController.scrollLegacyContentToTop(duration: duration)
        // Reset the resting copy while covered, so the last collapse frame reveals the same position.
        (newTabPageViewController as? NewTabPageViewController)?.scrollToTop(duration: 0)
    }

    func updateLegacyContentInsetForDismiss(coordinator: UnifiedToggleInputCoordinator?) {
        guard let coordinator, !coordinator.contentViewController.usesRedesignedNewTabPageLayout else { return }
        coordinator.contentViewController.setContentInsetForDismiss(height: viewCoordinator.standardNavigationBarContainerHeight)
    }

    func dismissUnifiedToggleInputToOmnibar(coordinator: UnifiedToggleInputCoordinator,
                                            completion: (() -> Void)? = nil) {
        if viewCoordinator.newTabPageInputPresentation.transition == .inlineInput {
            dismissInlineNewTabPageInput(coordinator: coordinator, animated: true, completion: completion)
            return
        }

        let omnibarPlaceholderWindowX = omnibarPlaceholderWindowXForHandoff(coordinator)
        let omnibarPlaceholderColor = currentOmnibarPlaceholderColor()
        let utiPlaceholderColor = coordinator.viewController.defaultPlaceholderColor
        let duration = Constants.omnibarTransitionDuration(isBottom: coordinator.cardPosition.isBottom, isFloatingUIEnabled: isFloatingUIEnabled)

        resetLegacyScrollForDismiss(coordinator: coordinator, duration: duration)
        let isLogoToLogo = coordinator.contentViewController.isShowingLogoContent
            && newTabPageViewController?.restingContentIsLogo == true
        let isFavoritesToFavorites = coordinator.contentViewController.isShowingFavoritesContent
            && newTabPageViewController?.restingContentIsFavorites == true
        let isSeamlessHandoff = isLogoToLogo || isFavoritesToFavorites || isEscapeHatchHandoff
        let keepsFocusedContentStationary = coordinator.contentViewController.isShowingLogoContent
            || coordinator.contentViewController.isShowingFavoritesContent
            || isEscapeHatchHandoff
        let contentContainer = viewCoordinator.unifiedInputContentContainer
        let stationaryContentSnapshot = makeStationaryFocusedContentSnapshotIfNeeded(
            keepsFocusedContentStationary: keepsFocusedContentStationary,
            contentContainer: contentContainer
        )

        if isLogoToLogo {
            coordinator.contentViewController.morphLogoHomeForDismiss(matching: duration)
        } else if !isSeamlessHandoff {
            coordinator.contentViewController.beginDismissFade()
        }

        viewCoordinator.prepareOmnibarForInlineDismissReveal()
        viewCoordinator.hideUnifiedToggleInputOmnibar(
            omnibarPlaceholderWindowX: omnibarPlaceholderWindowX,
            contentSnapshot: stationaryContentSnapshot,
            additionalAnimations: { [weak self, weak coordinator] in
                guard let self, let coordinator else { return }
                self.viewCoordinator.superview.layoutIfNeeded()
                if !coordinator.contentViewController.usesRedesignedNewTabPageLayout {
                    self.updateLegacyContentInsetForDismiss(coordinator: coordinator)
                } else if !keepsFocusedContentStationary {
                    coordinator.pushContentInsets()
                }
                if stationaryContentSnapshot != nil {
                    self.viewCoordinator.fadeOmnibarDismissContentSnapshot()
                } else if !isSeamlessHandoff, let contentContainer {
                    contentContainer.alpha = 0
                    contentContainer.transform = .identity
                }
            },
            interruptCleanup: { [weak self] in
                self?.restoreChromeAfterInterruptedOmnibarDismiss()
            },
            resigningInput: { [weak coordinator] in
                coordinator?.viewController.deactivateInput()
            },
            completion: { [weak self] in
                self?.finishUnifiedToggleInputToOmnibarDismiss(completion: completion)
            }
        )

        if let omnibarPlaceholderColor {
            coordinator.viewController.animatePlaceholderColorTransition(
                from: utiPlaceholderColor,
                to: omnibarPlaceholderColor,
                duration: duration
            )
        }
    }

    private func makeStationaryFocusedContentSnapshotIfNeeded(keepsFocusedContentStationary: Bool,
                                                              contentContainer: UIView?) -> UIView? {
        guard keepsFocusedContentStationary, !isNewTabPageVisible,
              let contentContainer,
              let snapshot = contentContainer.snapshotView(afterScreenUpdates: false),
              let superview = contentContainer.superview else {
            return nil
        }
        snapshot.frame = contentContainer.convert(contentContainer.bounds, to: superview)
        snapshot.isUserInteractionEnabled = false
        superview.insertSubview(snapshot, aboveSubview: contentContainer)
        contentContainer.alpha = 0
        return snapshot
    }

    private func restoreChromeAfterInterruptedOmnibarDismiss() {
        unifiedToggleInputCoordinator?.contentViewController.cancelContentInsetDismissal()
        viewCoordinator.unifiedInputContentContainer.alpha = 1
        newTabPageViewController?.setLogoHidden(false)
        newTabPageViewController?.setFavoritesHidden(false)
    }

    func finishUnifiedToggleInputToOmnibarDismiss(completion: (() -> Void)?) {
        guard let coordinator = unifiedToggleInputCoordinator else { return }
        applyUnifiedInputChromeBackground(.standardChrome)
        applyFloatingUIIfNeeded()
        coordinator.contentViewController.setActive(false)
        newTabPageViewController?.setLogoHidden(false)
        newTabPageViewController?.setFavoritesHidden(false)
        newTabPageViewController?.view.setNeedsLayout()
        newTabPageViewController?.view.layoutIfNeeded()
        viewCoordinator.hideUnifiedInputContent()
        coordinator.contentViewController.setContentInset(top: 0, bottom: 0)
        hideSuggestionTray()
        coordinator.viewController.setTextHorizontalShift(0)
        coordinator.completeOmnibarDeactivation(resetView: false)
        coordinator.viewController.finalizeOmnibarEditingDismiss(restingOnNewTabPage: coordinator.restingSurface == .returningToNewTabPage)
        coordinator.clearText()
        reconcileToolbarVisibilityForCurrentTab()
        reconcileFloatingLayoutAfterUTIExit()
        refreshUnifiedToggleInputPlacement()
        // The unified input dismisses on its own path, apart from `dismissOmniBar`.
        updateAddressBarSuppressionForNewTabPage()
        completion?()
    }

    /// Back's animated dismiss without Back's own pixels, for a control that leaves the input before acting.
    /// `action` runs once the dismiss finishes; a refocus that interrupts it drops `action`.
    func leaveUnifiedToggleInputAsBackDoes(_ coordinator: UnifiedToggleInputCoordinator, then action: @escaping () -> Void) {
        cancelPendingAppOpenKeyboard()
        coordinator.applyDismissSnapshotIfLandingOnOmnibar()
        dismissUnifiedToggleInputOmnibarSession(coordinator: coordinator)
        viewCoordinator.whenOmnibarDismissFinishes(action)
    }

    /// Routes a UTI omnibar-session dismiss to the matching chrome — Duck.ai header restore for
    /// AI tabs, standard omnibar morph for everything else.
    func dismissUnifiedToggleInputOmnibarSession(coordinator: UnifiedToggleInputCoordinator,
                                                 completion: (() -> Void)? = nil) {
        if currentTab?.isAITab == true {
            dismissFocusedOmnibarToAITabChrome(coordinator: coordinator, completion: completion)
        } else {
            dismissUnifiedToggleInputToOmnibar(coordinator: coordinator, completion: completion)
        }
    }

    /// Snaps back to AI tab chrome — the two surfaces share no visual element, so a crossfade
    /// would briefly show both. Pins coordinator to `.aiTab(.collapsed)` so refresh routes to
    /// `.preserveCurrentPresentation` and skips the auto-expand.
    func dismissFocusedOmnibarToAITabChrome(coordinator: UnifiedToggleInputCoordinator,
                                            completion: (() -> Void)? = nil) {
        viewCoordinator.ensureNavContainerOwnershipForUnifiedToggleInputIfNeeded()
        viewCoordinator.unifiedInputContentContainer.isHidden = true
        viewCoordinator.showAIChatTabChatHeader()
        viewCoordinator.animateUnifiedToggleInputOmnibarDismissLayout(reattachingOmnibar: false)
        coordinator.deactivateToOmnibar(resetView: false, animateDismiss: false, reattachingOmnibar: false)
        coordinator.showCollapsed()
        if let tab = currentTab {
            refreshUnifiedToggleInput(for: tab)
        }
        completion?()
    }

    func focusUnifiedToggleInputForActiveChat(from webView: WKWebView) {
        guard let controller = tabManager.controller(forWebView: webView),
              controller === currentTab,
              let coordinator = unifiedToggleInputCoordinator,
              coordinator.isAITabState else { return }
        coordinator.showExpanded(inputMode: .aiChat)
    }

    func handleUnifiedToggleInputSearchSubmission(_ query: String) {
        onboardingPromoTab = nil
        fireUnifiedInputDuckAIDirectNavigationPixelIfNeeded(for: query)
        if let tab = tabManager.currentTabsModel.currentTab, tab.link == nil {
            ntpAfterIdleInstrumentation.barUsedFromNTP(afterIdle: tab.openedAfterIdle)
        }
        postIdleSessionInstrumentation.sessionEnded(reason: postIdleSubmissionReason(for: query))
        recordNewTabPageSessionAction(.hitSubmit)
        if postIdleSubmissionReason(for: query) == .searchSubmitted {
            recordDuckAISessionPendingExit(.searchStarted)
        }
        loadQuery(query, via: .typed)
    }

    /// Kept for users who turned Duck.ai off; `loadQuery` reports the direct navigation itself.
    private func fireUnifiedInputDuckAIDirectNavigationPixelIfNeeded(for query: String) {
        guard !aiChatSettings.isAIChatEnabled,
              let url = URL.makeSearchURL(query: query,
                                          useUnifiedLogic: isUnifiedURLPredictionEnabled,
                                          queryContext: currentTab?.url),
              url.isDuckAIURL else { return }
        pixelFiring?.fire(Pixel.Event.unifiedToggleInputDuckAIDirectNavigation, frequency: .dailyAndCount)
    }

}

// MARK: - UnifiedToggleInputOmnibarActivating

extension MainViewController: UnifiedToggleInputOmnibarActivating {

    func activateFromOmnibarOnAppOpenIfNeeded(currentText: String?,
                                              isRequestValid: @escaping () -> Bool,
                                              completion: @escaping (Bool) -> Void) -> UnifiedToggleInputActivationDecision {
        guard isRequestValid() else {
            completion(false)
            return .intercept
        }
        guard let coordinator = unifiedToggleInputCoordinator, currentTab?.isAITab != true else { return .allowDefault }
        if coordinator.isTabAttachmentFeatureAvailable, let tab = tabManager.currentTabsModel.currentTab {
            activateUnifiedToggleInput(for: tab)
        }
        if coordinator.isOmnibarSession {
            coordinator.restoreOmnibarInputOnAppOpen(isRequestValid: isRequestValid, completion: completion)
            return .intercept
        }
        let wasPresentingDirectly = isPresentingNewTabInputDirectly
        isPresentingNewTabInputDirectly = wasPresentingDirectly
            || (hasInlineNewTabPageInput && tabManager.currentTabsModel.currentTab?.openedAfterIdle == true)
        defer { isPresentingNewTabInputDirectly = wasPresentingDirectly }
        beginOmnibarInputSession(coordinator: coordinator, currentText: currentText,
                                          isFocusRequestValid: isRequestValid, onFocus: completion)
        return .intercept
    }

    /// Stages the focused layout without asking for the keyboard; the app-open keyboard flow focuses later.
    func stageFocusedNewTabPageInputBeforeAppOpen(coordinator: UnifiedToggleInputCoordinator) {
        // Bound to this tab first, as the app-open path does: binding to another tab later would end the staged session.
        if coordinator.isTabAttachmentFeatureAvailable, let tab = tabManager.currentTabsModel.currentTab {
            activateUnifiedToggleInput(for: tab)
        }
        let wasPresentingDirectly = isPresentingNewTabInputDirectly
        isPresentingNewTabInputDirectly = true
        defer { isPresentingNewTabInputDirectly = wasPresentingDirectly }
        beginOmnibarInputSession(coordinator: coordinator, currentText: nil,
                                          isFocusRequestValid: { false }, onFocus: { _ in })
    }

    private func beginOmnibarInputSession(coordinator: UnifiedToggleInputCoordinator,
                                          currentText: String?,
                                          isFocusRequestValid: @escaping () -> Bool,
                                          onFocus: @escaping (Bool) -> Void) {
        revealAddressBarForEditing()
        defer { finishNewTabPageInputHandoff() }
        let inputMode = tabManager.currentTabsModel.currentTab.map { initialOmnibarToggleMode(for: $0) } ?? .search
        // activateFromOmnibar sets the initial mode without publishing a user toggle interaction.
        coordinator.updateToggleEnabled(isAIChatSearchInputToggleEnabledForCurrentOnboardingState())
        let placement = focusedCardPlacement(for: coordinator.isToggleEnabled ? inputMode : .search)
        resetSERPFlowForQuery(currentText)
        coordinator.activateFromOmnibar(prefilledText: currentText,
                                        inputMode: inputMode,
                                        placement: placement,
                                        allowsInactiveFocus: true,
                                        isFocusRequestValid: isFocusRequestValid,
                                        onFocus: onFocus)
    }

    func activateFromOmnibarIfNeeded(currentText: String?, tapped: Bool, textEntryMode: TextEntryMode?,
                                     isRequestValid: @escaping () -> Bool,
                                     onFocus: ((Bool) -> Void)?) -> UnifiedToggleInputActivationDecision {
        guard isRequestValid() else {
            onFocus?(false)
            return .intercept
        }
        guard let coordinator = unifiedToggleInputCoordinator,
              currentTab?.isAITab != true else {
            return .allowDefault
        }
        if coordinator.isTabAttachmentFeatureAvailable, let tab = tabManager.currentTabsModel.currentTab {
            activateUnifiedToggleInput(for: tab)
        }
        // Reveal before unified input measures the bar for its transition.
        revealAddressBarForEditing()
        defer { finishNewTabPageInputHandoff() }
        if tapped {
            onExperimentalAddressBarTapped()
        }
        let inputMode = textEntryMode
            ?? tabManager.currentTabsModel.currentTab.map { initialOmnibarToggleMode(for: $0) }
            ?? .search
        coordinator.updateToggleEnabled(isAIChatSearchInputToggleEnabledForCurrentOnboardingState())
        let placement = focusedCardPlacement(for: coordinator.isToggleEnabled ? inputMode : .search)
        resetSERPFlowForQuery(currentText)
        coordinator.activateFromOmnibar(prefilledText: currentText,
                                        inputMode: inputMode,
                                        placement: placement,
                                        isFocusRequestValid: isRequestValid,
                                        onFocus: onFocus)
        return .intercept
    }

    private func resetSERPFlowForQuery(_ text: String?) {
        guard let text = text?.trimmingWhitespace(),
              !text.isEmpty,
              URL(trimmedAddressBarString: text, useUnifiedLogic: isUnifiedURLPredictionEnabled) == nil else { return }
        resetSERPFlowAfterOmnibarFocus()
    }
}

// MARK: - UnifiedToggleInputDelegate

extension MainViewController: UnifiedToggleInputDelegate {

    func unifiedToggleInputDidCommitMode(_ mode: TextEntryMode) {
        // No per-tab persistence: existing tabs read from URL; new tabs read from setting + app-wide last-used.
        // The app-wide last-used is written through `UnifiedInputStateStore.commitToggleMode` on submit, which fires this delegate.
    }

    func unifiedToggleInputDidSubmitDuckAIPrompt(origin: AIChatEntryPointSource?) {
        postIdleSessionInstrumentation.promptSubmittedWithoutNavigation(origin: origin)
        recordDuckAISessionPromptSubmittedOnCurrentTab()
    }

    func unifiedToggleInputDidSubmitPrompt(_ prompt: String, modelId: String?, tools: [AIChatRAGTool]?, reasoningEffort: AIChatReasoningEffort?, attachments: AIChatPromptAttachments, termsAccepted: Bool) {
        unifiedToggleInputDidSubmitPrompt(prompt, modelId: modelId, tools: tools, reasoningEffort: reasoningEffort,
                                         attachments: attachments, termsAccepted: termsAccepted, tabAttachmentRequest: nil)
    }

    func unifiedToggleInputDidSubmitPrompt(_ prompt: String, modelId: String?, tools: [AIChatRAGTool]?, reasoningEffort: AIChatReasoningEffort?, attachments: AIChatPromptAttachments, termsAccepted: Bool, tabAttachmentRequest: MultiTabAttachmentRequest?) {
        // Recorded before the branches below, which end the visit on their own terminals.
        recordNewTabPageSessionAction(.hitSubmit)

        // Match omnibar toggle: URL-shaped submissions from non-Duck.ai origin load the URL even when toggle is Duck.ai. Attachments suppress (no sensible URL-load with attachments).
        // On a Duck.ai tab, keep prompt semantics so users can ask the model about a URL by name.
        // Only web URLs (http/https/duck) divert, same as the toggle's URL detection; other schemes stay prompt text.
        if currentTab?.isAITab != true, tabAttachmentRequest == nil,
           attachments.isEmpty,
           URL.isValidAddressBarURLInput(prompt.trimmingCharacters(in: .whitespacesAndNewlines)),
           let url = URL(trimmedAddressBarString: prompt, useUnifiedLogic: isUnifiedURLPredictionEnabled),
           url.isValid(usingUnifiedLogic: isUnifiedURLPredictionEnabled) {
            unifiedToggleInputCoordinator?.recordDuckAIPromptInterpretedAsURL()
            guard !openSyncPairingIfNeeded(for: prompt) else { return }
            // `loadUrlRespectingAIBoundary` carries no terminal of its own, so without this the visit
            // would stay open and later report a timeout despite the user having navigated.
            endNewTabPageSessionWithLoad(of: url)
            loadUrlRespectingAIBoundary(url, via: .typed)
            return
        }
        openAIChat(source: .addressBarPrompt, prompt, autoSend: true, tools: tools, modelId: modelId, reasoningEffort: reasoningEffort, attachments: attachments,
                   termsAccepted: termsAccepted, tabAttachmentRequest: tabAttachmentRequest)
    }

    func unifiedToggleInputWillSubmitQuery(_ query: String) {
        prepareFirstPaintCover(forQuery: query)
    }

    func unifiedToggleInputDidSubmitQuery(_ query: String) {
        guard !openSyncPairingIfNeeded(for: query) else { return }
        handleUnifiedToggleInputSearchSubmission(query)
    }

    func unifiedToggleInputDidTapClearText() {
        onExperimentalAddressBarClearPressed()
    }

    func unifiedToggleInputDidTapToActivate() {
        onExperimentalAddressBarTapped()
    }

    func unifiedToggleInputDidRequestVoiceSearch() {
        let mode = unifiedToggleInputCoordinator?.inputMode ?? .search
        handleVoiceSearchOpenRequest(preferredTarget: mode == .aiChat ? .AIChat : .SERP)
    }

    func unifiedToggleInputDidRequestAIVoiceChat() {
        let isEmptyDuckAIChat = currentTab?.isAITab == true && unifiedToggleInputCoordinator?.hasSubmittedPrompt == false
        guard featureFlagger.isFeatureOn(.aiChatVoiceInExistingChat), isEmptyDuckAIChat else {
            onDuckAIVoiceModeRequested()
            return
        }
        startDuckAIVoiceMode(from: .addressBar, entrySource: isPad ? .ipadTogglePrompt : .addressBarPrompt, staysInCurrentTab: true)
    }

    func unifiedToggleInputDidRequestAIVoiceChatInCurrentChat() {
        pixelFiring?.fire(Pixel.Event.voiceEntryPointTapped,
                          options: .parameters([PixelParameters.source: VoiceEntryPointSource.duckAIChat.rawValue]))
        guard !presentNoMicPermissionReminderIfNeeded() else { return }
        unifiedToggleInputCoordinator?.dismissOmnibarKeyboard()
        unifiedToggleInputCoordinator?.startVoiceSessionInCurrentChat()
    }

    func unifiedToggleInputDidRequestAIChat(prefilledText: String) {
        // Coordinator-resolved: empty = untouched prefill (open Duck.ai, no prompt), else submit as the prompt.
        openUnifiedToggleInputAIShortcutChat(prompt: prefilledText.trimmingWhitespace())
    }

    private func openUnifiedToggleInputAIShortcutChat(prompt: String) {
        unifiedToggleInputCoordinator?.clearText()
        unifiedToggleInputCoordinator?.handleExternalSubmission(.prompt)
        // On a Duck.ai tab, route through openAIChat so the "new tab when current has content" rule applies.
        // This opens the chip handoff in a fresh chat tab and avoids the contextual-sheet branch in onAIChatPressed.
        if currentTab?.isAITab == true {
            if prompt.isEmpty {
                openAIChat(source: .addressBarShortcutChip)
            } else {
                openAIChat(source: .addressBarShortcutChip, prompt, autoSend: true)
            }
            return
        }
        onAIChatPressed(prefilledText: prompt, source: .addressBarShortcutChip)
    }

    func unifiedToggleInputDidChangeHeight() {
        resizeParkedNewTabPageInputSlot()
        recomputeNavigationBarContainerHeightIfNeeded()
        refreshFocusedNewTabPagePose()
    }

    func unifiedToggleInputDidRequestFire() {
        onFirePressed()
    }

    func unifiedToggleInputDidRequestAppMenu() {
        onMenuPressed()
    }

    func unifiedToggleInputDidRequestAppMenuLongPress() {
        onMenuLongPressed()
    }

    func unifiedToggleInputDidChangeEditMode(_ isEditing: Bool) {
        applyEditModeChrome(isEditing)
    }

    /// Deliberately not `loadUrlRespectingAIBoundary`: that only spawns a tab when the navigation
    /// crosses the AI/web boundary, so from the address bar it would load in place and take the
    /// user's pending attachment with it.
    func unifiedToggleInputDidRequestOpenInNewTab(_ url: URL) {
        omniBar.endEditing()
        recordNewTabPageSessionDeparture()
        loadUrlInNewTab(url, inheritedAttribution: nil)
    }

    func unifiedToggleInputDismissDestination() -> UTIDismissDestination {
        // The same predicate the dismiss animation picks its inline path on, so the two stay in step.
        if !isIPadFullTabChatInput, newTabPageInputPresentation.transition == .inlineInput {
            return .newTabPageRestingCard
        }
        let tab = tabManager.currentTabsModel.currentTab
        // AI tab reuses the same textView for the flanked input — populating it with the URL
        // would bleed past the collapse, so match the AI chrome (empty + aiChat placeholder).
        if tab?.isAITab == true {
            return .omnibar(UTIDismissSnapshot(text: "", placeholderMode: .aiChat))
        }
        return .omnibar(UTIDismissSnapshot(
            text: AddressDisplayHelper.plainDisplayString(for: tab?.link?.url),
            placeholderMode: preferredTextEntryModeForCurrentTab() ?? .search
        ))
    }
}

// MARK: - UnifiedInputContentContainerViewControllerDelegate

extension MainViewController: UnifiedInputContentContainerViewControllerDelegate {

    func unifiedInputEditingStateDidSelectSearchDuckDuckGo(query: String) {
        unifiedToggleInputCoordinator?.reportSearchDuckDuckGoRowSelected(query: query)
    }

    func unifiedInputEditingStateDidSubmitQuery(_ query: String) {
        prepareFirstPaintCover(forQuery: query)
        unifiedToggleInputCoordinator?.clearText()
        unifiedToggleInputCoordinator?.handleExternalSubmission(.query)
        handleUnifiedToggleInputSearchSubmission(query)
    }

    func unifiedInputEditingStateDidSubmitPrompt(_ query: String, tools: [AIChatRAGTool]?) {
        let submissionConfiguration = unifiedToggleInputCoordinator?.prepareExternalPromptSubmission()
        unifiedToggleInputCoordinator?.clearText()
        unifiedToggleInputCoordinator?.handleExternalSubmission(.prompt)
        openAIChat(
            source: .addressBarEditingState,
            query,
            autoSend: true,
            tools: tools,
            modelId: submissionConfiguration?.modelId,
            reasoningEffort: submissionConfiguration?.reasoningEffort
        )
    }

    func unifiedInputEditingStateDidSelectFavorite(_ favorite: BookmarkEntity) {
        handleFavoriteSelected(favorite)
    }

    func unifiedInputEditingStateDidEditFavorite(_ favorite: BookmarkEntity) {
        segueToEditBookmark(favorite)
    }

    func unifiedInputEditingStateDidSelectSuggestion(_ suggestion: Suggestion) {
        handleSuggestionSelected(suggestion)
    }

    func unifiedInputEditingStateDidRequestTextUpdate(_ text: String) {
        unifiedToggleInputCoordinator?.setText(text)
    }

    func unifiedInputEditingStateDidSelectChatHistory(url: URL) {
        onChatHistorySelected(url: url)
    }

    func unifiedInputEditingStateDidSelectViewAllChats() {
        openAIChatHistory(source: .addressBar)
    }

    func unifiedInputEditingStateDidRequestSwitchTab(_ tab: Tab) {
        onSwitchToTab(tab)
    }

    func unifiedInputEditingStateDidRequestTabSwitcher() {
        recordNewTabPageSessionAction(.tapTabViewerEscapeHatch)
        requestTabSwitcher()
    }

    func unifiedInputEditingStateDidChangeMode(_ mode: TextEntryMode) {
        guard let coordinator = unifiedToggleInputCoordinator else { return }
        coordinator.viewController.setSelectedInputMode(mode, animated: true)
        coordinator.contentViewController.performInputModeChange(to: mode) {
            coordinator.updateInputMode(mode, animated: true)
        }
    }

    func unifiedInputEditingStateDidRequestSyncSetup() {
        unifiedToggleInputCoordinator?.contentViewController.dismissAnimated()
        segueToSettingsSync(with: SyncSettingsViewController.SourceConstants.aiChatPromotion)
    }

    func unifiedInputEditingStateDidInteractWithMessage(_ interaction: NewTabPageMessageInteraction) {
        recordNewTabPageSessionMessageInteraction(interaction)
    }

    func unifiedInputEditingStateDidChangeFavoritesExpansion() {
        recordNewTabPageSessionAction(.toggleFavoritesExpansion)
    }
}

// MARK: - AIChatTabChatHeaderViewDelegate

extension MainViewController: AIChatTabChatHeaderViewDelegate {

    func aiChatTabChatHeaderDidTapChatList() {
        PixelKit.fire(Pixel.Event.aiChatOmnibarSidebarButtonTapped, frequency: .dailyAndCount)
        if featureFlagger.isFeatureOn(.aiChatNativeSidebar) {
            openAIChatHistory(source: .addressBar)
        } else {
            unifiedToggleInputCoordinator?.showCollapsed()
            currentTab?.submitToggleSidebarAction()
        }
    }

    func aiChatTabChatHeaderUpgradePlateDidBecomeVisible() {
        PixelKit.fire(Pixel.Event.unifiedToggleInputChatHeaderUpgradeShown,
                      options: .parameters([AttributionParameter.origin: SubscriptionFunnelOrigin.duckAIFreeLabel.rawValue]))
    }

    func aiChatTabChatHeaderDidTapUpgrade() {
        guard let policy = unifiedToggleInputCoordinator?.subscriptionUpsellPolicy, policy.isPurchaseEligible else { return }
        if let subscriptionState = unifiedToggleInputCoordinator?.subscriptionState, !subscriptionState.hasActiveSubscription {
            PixelKit.fire(Pixel.Event.unifiedToggleInputChatHeaderUpgradeTapped,
                          options: .parameters([AttributionParameter.origin: SubscriptionFunnelOrigin.duckAIFreeLabel.rawValue]))
        }
        DuckAISubscriptionUpsellPresenter(policy: policy).presentPurchaseFlow(origin: .duckAIFreeLabel)
    }

    /// Close the chat tab. Selection follows the tab-switcher rule; chat is recoverable via Duck.ai → Recent chats.
    func aiChatTabChatHeaderDidTapClose() {
        guard let tab = currentTab?.tabModel else {
            // The X is only visible from a Duck.ai tab header, which is only attached when a
            // current tab exists — nil here means the header outlived its tab. Surface it.
            assertionFailure("aiChatTabChatHeaderDidTapClose fired with no currentTab")
            newTab(reuseExisting: true, allowingKeyboard: true)
            return
        }
        // Snapshot the chat tab view before swapping tabs and fade it out on top of the
        // destination so chrome + content transition feels gradual instead of an instant pop.
        let snapshot = view.snapshotView(afterScreenUpdates: false)
        if let snapshot {
            snapshot.isUserInteractionEnabled = false
            snapshot.frame = view.bounds
            snapshot.autoresizingMask = [.flexibleWidth, .flexibleHeight]
            view.addSubview(snapshot)
        }
        closeTab(tab, behavior: .onlyClose)
        guard let snapshot else { return }
        UIView.animate(withDuration: 0.2, delay: 0, options: [.curveEaseOut], animations: {
            snapshot.alpha = 0
        }, completion: { _ in
            snapshot.removeFromSuperview()
        })
    }

    /// Opens the chat in a new tab, so the current one stays reachable.
    func aiChatTabChatHeaderDidTapNewChat() {
        fireHeaderPlusMenuPixel(.newChat)
        guard let tab = currentTab else { return }
        recordDuckAISessionNewChatCreatedOnCurrentTab()
        openNewChatFromDuckAIPage(tab, source: .duckAINewChat)
    }

    func aiChatTabChatHeaderDidTapNewVoiceChat() {
        fireHeaderPlusMenuPixel(.newVoiceChat)
        startDuckAIVoiceMode(from: .duckAI, entrySource: .duckAINewChat)
    }

    func aiChatTabChatHeaderDidTapNewImage() {
        fireHeaderPlusMenuPixel(.newImage)
        PixelKit.fire(Pixel.Event.aiChatNewImageTapped, frequency: .dailyAndCount)
        fireAIChatEntryPointPixel(source: .duckAINewChat, opensNewTab: false, hasPrompt: false, chatState: .new)
        reportDuckAISessionCurrentTab()
        recordDuckAISessionNewChatCreatedOnCurrentTab()
        if featureFlagger.isFeatureOn(.aiChatTabHandoffImprovements) {
            openNewImageChatInNewTab()
        } else {
            startNewImageChatInPlace()
        }
    }

    private func openNewImageChatInNewTab() {
        guard let tab = currentTab else { return }
        openNewChatFromDuckAIPage(tab, source: .duckAINewChat,
                                  inputRequest: DuckAINewChatInputRequest(tool: .imageGeneration, createImageEntryPoint: .chatHeaderNewImage))
    }

    private func startNewImageChatInPlace() {
        unifiedToggleInputCoordinator?.startNewChat()
        unifiedToggleInputCoordinator?.selectTool(.imageGeneration, createImageEntryPoint: .chatHeaderNewImage)
        unifiedToggleInputCoordinator?.showExpanded(inputMode: .aiChat)
        currentTab?.submitStartChatAction()
    }

    func aiChatTabChatHeaderDidTapNewTab() {
        fireHeaderPlusMenuPixel(.newTab)
        recordUserOpenedTab()
        newTab(reuseExisting: false, allowingKeyboard: true)
    }

    func aiChatTabChatHeaderDidTapNewSearch() {
        fireHeaderPlusMenuPixel(.newSearch)
        openNewSearchTabFromAIChatTabHeader()
    }

    func aiChatTabChatHeaderDidTapHome() {
        pixelFiring?.fire(AIChatHeaderHomeButtonPixel.tapped(simplifiedPromptBox: SimplifiedPromptBoxFeature(featureFlagger: featureFlagger).isAvailable),
                          frequency: .dailyAndCount)
        openNewSearchTabFromAIChatTabHeader()
    }

    /// Force-search NTP. Override mode without committing — preserved toggle preference must survive.
    private func openNewSearchTabFromAIChatTabHeader() {
        recordUserOpenedTab()
        recordDuckAISessionPendingExit(.searchStarted)
        newTabTransitions.open {
            newTab(reuseExisting: false, allowingKeyboard: true, inputMode: .search)
            // The legacy page has no picked mode, so its session started in the remembered one.
            unifiedToggleInputCoordinator?.syncInputModeFromExternalSource(.search)
        }
    }

    func aiChatTabChatHeaderDidTapNewFireTab() {
        fireHeaderPlusMenuPixel(.newFireTab)
        recordUserOpenedTab()
        recordDuckAISessionPendingExit(.fireTabOpened)
        newTabTransitions.open {
            tabManager.setBrowsingMode(.fire, source: .aiChatHeaderPlusMenu)
            newTab(reuseExisting: false, allowingKeyboard: true)
        }
    }


    private func fireHeaderPlusMenuPixel(_ item: AIChatHeaderPlusMenuPixel.Item) {
        let simplifiedPromptBox = SimplifiedPromptBoxFeature(featureFlagger: featureFlagger).isAvailable
        pixelFiring?.fire(AIChatHeaderPlusMenuPixel.itemSelected(item, simplifiedPromptBox: simplifiedPromptBox),
                          frequency: .dailyAndCount)
    }

    func aiChatTabChatHeaderPlusMenuWillOpen() {
        duckAIInputFocus.setAside()
    }

    func aiChatTabChatHeaderPlusMenuWillCloseInPlace() {
        duckAIInputFocus.restore()
    }

    func aiChatTabChatHeaderDidTapTabSwitcher() {
        // Via `requestTabSwitcher()` not `showTabSwitcher()` — fires the same pixels as every other entry point.
        requestTabSwitcher()
    }

}

// MARK: - TabDelegate (Duck.ai navigation)

extension MainViewController {

    // Non-private: a private method can't witness the cross-file `TabDelegate` conformance.
    func tab(_ tab: TabViewController, didCommitDuckAINavigationChangingChat didChangeChat: Bool) {
        unifiedToggleInputCoordinator?.handleNavigationCommit(
            tabUID: tab.tabModel.uid,
            didChangeChat: didChangeChat,
            isExistingChat: tab.url?.duckAIChatID != nil,
            // Voice-mode documents assert hidden input natively before the FE can (`refreshAITab`).
            startsWithHiddenInput: tab.webView.url?.isDuckAIVoiceMode == true
        )
        let attachments = tab.tabModel.pendingTabSwitcherDraft
        if !attachments.isEmpty {
            tab.tabModel.pendingTabSwitcherDraft = []
            unifiedToggleInputCoordinator?.stageTabSwitcherDraft(attachments, for: tab.tabModel.uid)
        }
    }
}

// MARK: - AIChatEditHeaderViewDelegate

extension MainViewController: AIChatEditHeaderViewDelegate {
    func aiChatEditHeaderDidTapCancel() {
        unifiedToggleInputCoordinator?.endEditMode()
    }
}

// MARK: - UnifiedToggleInputFloatingReturnKeyDelegate

extension MainViewController: UnifiedToggleInputFloatingReturnKeyDelegate {

    func floatingReturnKeyDidTap() {
        guard let coordinator = unifiedToggleInputCoordinator else { return }
        coordinator.insertNewlineFromFloatingReturnKey()
    }

}

private extension UIColor {
    /// Parses an FE-provided `#RRGGBB` / `RRGGBB` (optionally `#RRGGBBAA`) hex string. Returns `nil` on
    /// malformed input so callers can fall back to a design-system token.
    convenience init?(voiceModeHex hex: String) {
        var string = hex.trimmingCharacters(in: .whitespacesAndNewlines)
        if string.hasPrefix("#") { string.removeFirst() }
        guard string.count == 6 || string.count == 8, var value = UInt64(string, radix: 16) else { return nil }
        if string.count == 6 { value = (value << 8) | 0xFF }   // canonicalise to RRGGBBAA (opaque)
        self.init(red: CGFloat((value >> 24) & 0xFF) / 255,
                  green: CGFloat((value >> 16) & 0xFF) / 255,
                  blue: CGFloat((value >> 8) & 0xFF) / 255,
                  alpha: CGFloat(value & 0xFF) / 255)
    }
}

// MARK: - Debug probe (ToggleGlide): card, keyboard guide and floating return key per frame

let switchMotionLogger = Logger(subsystem: "com.duckduckgo.mobile.ios", category: "ToggleGlide")

final class SwitchMotionProbe: NSObject {
    static let shared = SwitchMotionProbe()
    private var link: CADisplayLink?
    private var start: CFTimeInterval = 0
    private weak var root: UIView?
    private weak var card: UIView?
    private weak var key: UIView?

    func start(root: UIView, card: UIView, key: UIView) {
        self.root = root
        self.card = card
        self.key = key
        link?.invalidate()
        start = CACurrentMediaTime()
        let link = CADisplayLink(target: self, selector: #selector(frame))
        link.add(to: .main, forMode: .common)
        self.link = link
        frame()
    }

    func describe() -> String {
        guard let root, let card, let key else { return "-" }
        let rootP = root.layer.presentation() ?? root.layer
        let cardP = card.layer.presentation() ?? card.layer
        let keyP = key.layer.presentation() ?? key.layer
        let cardModelY = card.frame.minY
        let cardShownY = cardP.convert(cardP.bounds, to: rootP).minY
        let keyModelY = key.frame.minY
        let keyShownY = keyP.convert(keyP.bounds, to: rootP).minY
        let guideY = root.keyboardLayoutGuide.layoutFrame.minY
        return String(format: "speed=%.0f kbGuide=%.1f card model=%.1f shown=%.1f ty=%.1f | key hidden=%d model=%.1f shown=%.1f op=%.2f anims=%@",
                      root.layer.speed, guideY, cardModelY, cardShownY, card.transform.ty,
                      key.isHidden ? 1 : 0, keyModelY, keyShownY, keyP.opacity,
                      (key.layer.animationKeys() ?? []).joined(separator: "|"))
    }

    @objc private func frame() {
        let dt = CACurrentMediaTime() - start
        guard dt < 0.8 else {
            link?.invalidate()
            link = nil
            return
        }
        switchMotionLogger.log("TG mp dt=\(String(format: "%.3f", dt), privacy: .public) \(self.describe(), privacy: .public)")
    }
}
