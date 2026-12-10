//
//  MainViewCoordinator.swift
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

import DesignResourcesKit
import UIKit

/// Which edge the navigation bar container's bottom follows.
enum NavigationBarContainerBottomAnchor: Equatable {
    case toolbar
    case keyboard
    case screenBottom
    /// A fixed distance above the screen bottom while the input travels, owned by one transition.
    case transition(BottomInputTransition)

    /// Keyboard layout keeps the container at the input's own height: on the keyboard, or held in its place.
    var fixesContainerAtInputHeight: Bool {
        switch self {
        case .keyboard, .transition: return true
        case .toolbar, .screenBottom: return false
        }
    }
}

/// The transition that holds the bottom input in place.
enum BottomInputTransition: Equatable {
    case focus
    case dismiss
}

class MainViewCoordinator {

    enum Constants {
        static let tabBarContainerHeight: CGFloat = 40
        // Aligns top chrome with window controls.
        static let windowControlsRowTopSpacing: CGFloat = 4
        static let contextualSidebarWidthFraction: CGFloat = 0.32
        /// The narrowest iPhone, which is what the contextual surface's content is laid out for.
        static let contextualSidebarMinWidth: CGFloat = 375
        static let contextualSidebarMaxWidth: CGFloat = 400
        /// Below this the page beside the sidebar would be narrower than a phone, so the surface is a sheet instead.
        static let contextualSidebarMinPageWidth: CGFloat = 400
        /// How much wider than that the window must be for a sheet to move back into the sidebar mid-drag.
        static let contextualSidebarResizeHysteresis: CGFloat = 40
    }

    enum StatusBackgroundPresentation: Equatable {
        case standard
        case omnibarEditing
        case aiTabSearchChromeHidden
        case aiTabChatChromeHidden
    }

    enum OmnibarInactiveAnchor: Equatable {
        case toolbar
        case screenBottom

        static func resolve(isMinimalChromeLayout: Bool) -> OmnibarInactiveAnchor {
            isMinimalChromeLayout ? .screenBottom : .toolbar
        }
    }

    weak var parentController: UIViewController?
    let superview: UIView

    var contentContainer: UIView!
    /// iPad only: the column beside the page that hosts the contextual Duck.ai surface.
    var contextualSidebarContainer: UIView?
    var logo: UIImageView!
    var logoContainer: UIView!
    var topSlideContainer: UIView!
    var logoText: UIImageView!
    var navigationBarContainer: MainViewFactory.NavigationBarContainer!
    var navigationBarCollectionView: MainViewFactory.NavigationBarCollectionView!
    var notificationBarContainer: UIView!
    var omniBar: OmniBar!
    var progress: ProgressView!
    var statusBackground: UIView!
    var focusedStateBackground: UIView!
    var suggestionTrayContainer: UIView!
    var windowControlsRowBackground: UIView?
    var tabBarContainer: UIView!
    var aiChatTabChatHeaderContainer: UIView!
    weak var aiChatTabChatHeaderView: AIChatTabChatHeaderView?
    var unifiedToggleInputContainer: UIView!
    /// The input inside `unifiedToggleInputContainer`, nested into the display corners while it rests collapsed.
    weak var unifiedToggleInputViewController: UnifiedToggleInputViewController?
    var aiTabCollapsedTopSeparator: UIView!
    private var aiTabCollapsedTopSeparatorLogicallyVisible = false
    var unifiedInputContentContainer: UIView!
    /// Owned so a subsequent show can cancel an in-flight dismiss and skip the stale completion.
    private var omnibarDismissAnimator: UIViewPropertyAnimator?
    private var actionsAfterOmnibarDismissStops: [() -> Void] = []
    var isOmnibarDismissInProgress: Bool { omnibarDismissAnimator != nil }
    /// Stationary focused-content snapshot retained until dismiss ends or is interrupted.
    private var omnibarDismissContentSnapshot: UIView?
    /// Extra cleanup when dismiss is stopped mid-flight (e.g. NTP chrome restore); cleared on re-focus.
    private var omnibarDismissInterruptCleanup: (() -> Void)?
    var toolbar: BrowserToolbarView! {
        didSet {
            toolbar?.onFloatingBottomOffsetChange = { [weak self] in
                self?.applyAITabCollapsedBarFloatingOffset()
            }
        }
    }
    var toolbarSpacer: UIView!
    var toolbarBackButton: BrowserChromeButton { toolbarHandler.backButton }
    var toolbarFireButton: BrowserChromeButton { toolbarHandler.fireButton }
    var toolbarForwardButton: BrowserChromeButton { toolbarHandler.forwardButton }
    var toolbarTabSwitcherView: UIView { toolbarHandler.tabSwitcherView }
    var menuToolbarButton: BrowserChromeButton { toolbarHandler.browserMenuButton }
    var toolbarPasswordsButton: BrowserChromeButton { toolbarHandler.passwordsButton }
    var toolbarBookmarksButton: BrowserChromeButton { toolbarHandler.bookmarkButton }

    let constraints = Constraints()
    var toolbarHandler: ToolbarStateHandling!
    private var standardStatusBackgroundColor: UIColor?
    private var statusBackgroundPresentation: StatusBackgroundPresentation = .standard
    private var statusBackgroundPresentationBeforeOmnibarEditing: StatusBackgroundPresentation?
    private var voiceModeBackgroundColor: UIColor?
    private(set) var isNavigationChromeHidden = false
    private(set) var navigationBarContainerBottomAnchor: NavigationBarContainerBottomAnchor = .toolbar
    private(set) var isOmnibarInToolbar = false
    private var isFloatingUIEnabled = false
    private var isDuckAIAndInputLiquidGlassEnabled = false
    var isAITabCollapsedBarFloatingOffsetEnabled: () -> Bool = { false }
    /// Views pinned to the input that must drop with the collapsed bar's floating offset, which moves the input by transform.
    var viewsFollowingAITabCollapsedBar: [UIView] = [] {
        didSet { applyAITabCollapsedBarFloatingOffset() }
    }
    private(set) var isWebInputEditing = false
    private(set) var isInMinimalChromeLayout = false

    var isNavigationBarContainerBottomKeyboardBased: Bool {
        navigationBarContainerBottomAnchor == .keyboard
    }

    var isUnifiedToggleInputVisible: Bool {
        !(unifiedToggleInputContainer?.isHidden ?? true) && (unifiedToggleInputContainer?.alpha ?? 0) > 0.01
    }

    func setFloatingUIEnabled(_ enabled: Bool, duckAIAndInputLiquidGlassEnabled: Bool = false) {
        isFloatingUIEnabled = enabled
        isDuckAIAndInputLiquidGlassEnabled = enabled && duckAIAndInputLiquidGlassEnabled
        if let bottomToToolbar = constraints.unifiedInputContentBottomToToolbar,
           let bottomToSuperview = constraints.unifiedInputContentBottomToSuperview,
           bottomToSuperview.isActive != isDuckAIAndInputLiquidGlassEnabled {
            NSLayoutConstraint.deactivate([bottomToToolbar, bottomToSuperview])
            (isDuckAIAndInputLiquidGlassEnabled ? bottomToSuperview : bottomToToolbar).isActive = true
        }
        if !enabled {
            setWebInputEditing(false)
        }
    }

    @discardableResult
    func setWebInputEditing(_ editing: Bool) -> Bool {
        let editing = editing && isFloatingUIEnabled
        guard isWebInputEditing != editing else { return false }
        isWebInputEditing = editing
        applyNavigationBarContainerVisibility(updatesInteraction: false)
        return true
    }

    func setMinimalChromeLayout(_ enabled: Bool) {
        isInMinimalChromeLayout = enabled
    }

    private(set) var newTabPageInputPresentation: NewTabPageInputPresentation = .browser
    private(set) var isInlineInputDismissInProgress = false

    private var isNavigationBarContainerHiddenByLayout = false
    private var isNavigationBarContainerInteractionEnabledByLayout = true

    @MainActor
    func setNewTabPageInputPresentation(_ presentation: NewTabPageInputPresentation) {
        guard newTabPageInputPresentation != presentation else { return }
        if newTabPageInputPresentation.transition == .inlineInput, presentation.transition != .inlineInput {
            stopInFlightOmnibarDismiss(runningInterruptCleanup: true)
        }
        if !newTabPageInputPresentation.hidesNavigationContainer {
            isNavigationBarContainerInteractionEnabledByLayout = navigationBarContainer.isUserInteractionEnabled
        }
        newTabPageInputPresentation = presentation
        toolbar.usesRedesignedNewTabPageLayout = presentation != .browser
        navigationBarCollectionView.isHidden = presentation.hidesRestingOmnibar
        if presentation.reservesAddressBarSpace {
            ensureBottomOmnibarAttachedToToolbarIfNeeded()
        } else {
            returnOmnibarToNavigationContainerIfNeeded()
        }
        applyNavigationBarContainerVisibility(updatesInteraction: true)
        applyContentContainerTopAnchorForCurrentState()
        applyContentContainerBottomAnchorForRestingNewTabPage()
        updateStatusBackgroundAnchors()
        applyResolvedStatusBackgroundColor()
    }

    private func applyContentContainerBottomAnchorForRestingNewTabPage() {
        guard let restingAnchorMode = restingNewTabPageBottomAnchorMode else { return }
        setContentContainerBottomAnchorMode(requesting: restingAnchorMode)
    }

    private func setNavigationBarContainerHidden(_ hidden: Bool, updatesAlpha: Bool = true) {
        isNavigationBarContainerHiddenByLayout = hidden
        if updatesAlpha {
            navigationBarContainer.alpha = hidden ? 0 : 1
            isNavigationBarContainerInteractionEnabledByLayout = !hidden
        }
        // Legacy hide-only calls must not reset interaction or an in-flight alpha animation.
        applyNavigationBarContainerVisibility(updatesInteraction: updatesAlpha)
    }

    private func applyNavigationBarContainerVisibility(updatesInteraction: Bool) {
        navigationBarContainer.isHidden = isNavigationBarContainerHiddenByLayout
            || newTabPageInputPresentation.hidesNavigationContainer
            || (isWebInputEditing && addressBarPosition.isBottom)
        if newTabPageInputPresentation.hidesNavigationContainer {
            navigationBarContainer.isUserInteractionEnabled = false
        } else if updatesInteraction {
            navigationBarContainer.isUserInteractionEnabled = isNavigationBarContainerInteractionEnabledByLayout
        }
    }

    private func updateStatusBackgroundAnchors() {
        let usesSafeArea = addressBarPosition.isBottom || !newTabPageInputPresentation.reservesAddressBarSpace || isNavigationChromeHidden
        constraints.statusBackgroundToNavigationBarContainerBottom.isActive = false
        constraints.statusBackgroundBottomToSafeAreaTop.isActive = usesSafeArea
        constraints.statusBackgroundToNavigationBarContainerBottom.isActive = !usesSafeArea
    }

    // The default after creating the hiearchy is top
    var addressBarPosition: AddressBarPosition = .top {
        didSet {
            if navigationBarContainer != nil {
                applyNavigationBarContainerVisibility(updatesInteraction: false)
            }
        }
    }

    var standardNavigationBarContainerHeight: CGFloat {
        omniBar.barView.expectedHeight
    }

    /// Height of the toolbar while it doesn't host the omnibar.
    var standaloneToolbarHeight: CGFloat {
        BrowserToolbarView.totalHeight(withOmnibarHeight: 0, isFloating: isFloatingUIEnabled, isCompact: toolbar.usesCompactStandaloneHeight)
    }

    func setCompactStandaloneToolbar(_ enabled: Bool) {
        guard toolbar.usesCompactStandaloneHeight != enabled else { return }
        toolbar.setCompactStandaloneHeight(enabled)
        guard !isOmnibarInToolbar else { return }
        constraints.toolbarHeight.constant = standaloneToolbarHeight
    }

    init(parentController: UIViewController) {
        self.parentController = parentController
        self.superview = parentController.view
    }

    func hideToolbarSeparator() {
        // `UIToolbar` separator/shadow removed with custom `BrowserToolbarView`.
    }

    class Constraints {

        var navigationBarContainerTop: NSLayoutConstraint!
        var navigationBarContainerBottom: NSLayoutConstraint!
        var navigationBarContainerBottomSafeAreaFloor: NSLayoutConstraint?
        var navigationBarContainerHeight: NSLayoutConstraint!
        var navigationBarContainerMinHeight: NSLayoutConstraint!
        var navigationBarCollectionViewSafeAreaBottom: NSLayoutConstraint!
        var toolbarBottom: NSLayoutConstraint!
        var toolbarHeight: NSLayoutConstraint!
        var contentContainerTop: NSLayoutConstraint!
        var contentContainerTopBelowWindowControlsRow: NSLayoutConstraint?
        var tabBarContainerTop: NSLayoutConstraint!
        var tabBarContainerTopInWindowControlsRow: NSLayoutConstraint?
        var tabBarContainerTopBelowWindowControls: NSLayoutConstraint?
        var navigationBarContainerTopInWindowControlsRow: NSLayoutConstraint?
        var navigationBarContainerTopBelowWindowControls: NSLayoutConstraint?
        var progressBarTop: NSLayoutConstraint?
        var progressBarBottom: NSLayoutConstraint?
        var statusBackgroundToNavigationBarContainerBottom: NSLayoutConstraint!
        var statusBackgroundBottomToSafeAreaTop: NSLayoutConstraint!
        var contentContainerBottomToToolbarTop: NSLayoutConstraint!
        var contentContainerBottomToSafeArea: NSLayoutConstraint!
        var unifiedInputContentBottomToToolbar: NSLayoutConstraint!
        var unifiedInputContentBottomToSuperview: NSLayoutConstraint!
        var topSlideContainerBottomToNavigationBarBottom: NSLayoutConstraint!
        var topSlideContainerBottomToStatusBackgroundBottom: NSLayoutConstraint!
        var topSlideContainerTopToNavigationBar: NSLayoutConstraint!
        var topSlideContainerTopToStatusBackground: NSLayoutConstraint!
        var topSlideContainerHeight: NSLayoutConstraint!
        var toolbarSpacerHeight: NSLayoutConstraint!
        var contentContainerBottomToUnifiedToggleInputTop: NSLayoutConstraint!
        var contentContainerTopToSafeArea: NSLayoutConstraint!
        var contentContainerTopToSuperview: NSLayoutConstraint!
        var contentContainerTopToAIChatHeader: NSLayoutConstraint!
        var contextualSidebarShown: NSLayoutConstraint?
        var contextualSidebarHidden: NSLayoutConstraint?

    }

    /// Returns true after swapping between shared and separate window control rows.
    @discardableResult
    func setChromeSharesWindowControlsRow(_ sharesRow: Bool) -> Bool {
        guard let tabBarBesideControls = constraints.tabBarContainerTopInWindowControlsRow,
              let navigationBarBesideControls = constraints.navigationBarContainerTopInWindowControlsRow,
              let tabBarBelowControls = constraints.tabBarContainerTopBelowWindowControls,
              let navigationBarBelowControls = constraints.navigationBarContainerTopBelowWindowControls,
              tabBarBesideControls.isActive != sharesRow else { return false }

        constraints.tabBarContainerTop = sharesRow
            ? activate(tabBarBesideControls, replacing: tabBarBelowControls)
            : activate(tabBarBelowControls, replacing: tabBarBesideControls)
        constraints.navigationBarContainerTop = sharesRow
            ? activate(navigationBarBesideControls, replacing: navigationBarBelowControls)
            : activate(navigationBarBelowControls, replacing: navigationBarBesideControls)
        return true
    }

    func setSharedWindowControlsRowVisible(_ visible: Bool) {
        windowControlsRowBackground?.isHidden = !visible
        constraints.contentContainerTopBelowWindowControlsRow?.isActive = visible
    }

    // Preserve chrome hiding offset across anchor swaps.
    private func activate(_ activating: NSLayoutConstraint, replacing deactivating: NSLayoutConstraint) -> NSLayoutConstraint {
        deactivating.isActive = false
        activating.constant = deactivating.constant
        activating.isActive = true
        return activating
    }

    /// The pose for an omnibar hosted in the nav container. The collection view's alpha belongs to
    /// this pose: the focus transition zeroes it, so only re-hosting can put it back — and only
    /// while nothing else owns the surface, since a rotation can rebuild this layout mid-focus.
    private func applyOmnibarHostedInNavigationContainerPose() {
        setNavigationBarContainerHidden(false)

        let surfaceOwnedElsewhere = isNavigationChromeHidden || isUnifiedToggleInputVisible
        navigationBarCollectionView.alpha = surfaceOwnedElsewhere ? 0 : 1
        navigationBarCollectionView.isUserInteractionEnabled = !surfaceOwnedElsewhere
        if !surfaceOwnedElsewhere {
            navigationBarContainer.bringSubviewToFront(navigationBarCollectionView)
        }
    }

    func updateToolbarLayoutForAddressBarPosition(_ position: AddressBarPosition) {
        addressBarPosition = position
        if !newTabPageInputPresentation.reservesAddressBarSpace {
            updateStatusBackgroundAnchors()
        }
        applyContentContainerTopAnchorForCurrentState()
        // Default before any branch runs; only the toolbar-attach path below overrides it, so
        // readers within this pass can't see a stale value.
        isOmnibarInToolbar = false
        guard isFloatingUIEnabled else {
            toolbar.setOmnibarView(nil, height: 0)
            constraints.toolbarHeight.constant = standaloneToolbarHeight
            applyOmnibarHostedInNavigationContainerPose()
            setContentContainerBottomAnchorMode(requesting: .toolbar)
            return
        }

        navigationBarContainer.backgroundColor = .clear

        switch position {
        case .top:
            toolbar.setOmnibarView(nil, height: 0)
            constraints.toolbarHeight.constant = standaloneToolbarHeight
            omniBar.barView.makeGlass()
            applyOmnibarHostedInNavigationContainerPose()
            bringFloatingNavigationBarToFrontIfNeeded()
            // Span content full-bleed to the main view bottom (behind the floating toolbar) so the
            // web scroll edge sits at the screen bottom and content doesn't move when the bars hide.
            setContentContainerBottomAnchorMode(requesting: preferredBottomContentAnchorModeForVisibleChrome())
        case .bottom:
            guard newTabPageInputPresentation.reservesAddressBarSpace, FloatingUILayoutPolicy.shouldHostOmnibarInFloatingToolbar(
                isFloatingUIEnabled: isFloatingUIEnabled,
                addressBarPosition: position,
                isUnifiedToggleInputVisible: isUnifiedToggleInputVisible,
                isMinimalChromeLayout: isInMinimalChromeLayout
            ) else {
                toolbar.setOmnibarView(nil, height: 0)
                constraints.toolbarHeight.constant = standaloneToolbarHeight
                applyOmnibarHostedInNavigationContainerPose()
                return
            }
            guard attachOmnibarToToolbar() else { return }
            constraints.toolbarHeight.constant = BrowserToolbarView.totalHeight(withOmnibarHeight: omniBar.barView.expectedHeight, isFloating: isFloatingUIEnabled)
            omniBar.barView.makeGlass()
            toolbar.refreshMaterialBackdrop()
            omniBar.barView.alpha = 1
            omniBar.barView.isUserInteractionEnabled = true
            setNavigationBarContainerHidden(true)
            superview.bringSubviewToFront(toolbar)
            setContentContainerBottomAnchorMode(requesting: preferredBottomContentAnchorModeForVisibleChrome())
            isOmnibarInToolbar = true
        }
    }

    func ensureBottomOmnibarAttachedToToolbarIfNeeded() {
        guard newTabPageInputPresentation.reservesAddressBarSpace, FloatingUILayoutPolicy.shouldHostOmnibarInFloatingToolbar(
            isFloatingUIEnabled: isFloatingUIEnabled,
            addressBarPosition: addressBarPosition,
            isUnifiedToggleInputVisible: isUnifiedToggleInputVisible,
            isMinimalChromeLayout: isInMinimalChromeLayout
        ) else { return }
        guard !toolbar.isHostingOmnibarView(omniBar.barView) else { return }

        guard attachOmnibarToToolbar() else { return }
        constraints.toolbarHeight.constant = BrowserToolbarView.totalHeight(withOmnibarHeight: omniBar.barView.expectedHeight, isFloating: isFloatingUIEnabled)
        omniBar.barView.alpha = 1
        omniBar.barView.isUserInteractionEnabled = true
        setNavigationBarContainerHidden(true)
        superview.bringSubviewToFront(toolbar)
        isOmnibarInToolbar = true
    }

    /// Hosts the omnibar in the floating toolbar, or returns it to the nav container when the toolbar can't keep it.
    /// - Returns: Whether the toolbar hosts the omnibar afterwards.
    private func attachOmnibarToToolbar() -> Bool {
        guard toolbar.setOmnibarView(omniBar.barView, height: omniBar.barView.expectedHeight) else {
            // The toolbar has already applied its detachment pose; only the height constraint is ours.
            constraints.toolbarHeight.constant = standaloneToolbarHeight
            applyOmnibarHostedInNavigationContainerPose()
            isOmnibarInToolbar = false
            return false
        }
        return true
    }

    func showTopSlideContainer() {
        if addressBarPosition == .top {
            constraints.topSlideContainerBottomToNavigationBarBottom.isActive = false
            constraints.topSlideContainerTopToNavigationBar.isActive = true
        } else {
            constraints.topSlideContainerBottomToStatusBackgroundBottom.isActive = false
            constraints.topSlideContainerTopToStatusBackground.isActive = true
        }
    }

    func hideTopSlideContainer() {
        if addressBarPosition == .top {
            constraints.topSlideContainerTopToNavigationBar.isActive = false
            constraints.topSlideContainerBottomToNavigationBarBottom.isActive = true
        } else {
            constraints.topSlideContainerTopToStatusBackground.isActive = false
            constraints.topSlideContainerBottomToStatusBackgroundBottom.isActive = true
        }
    }

    func moveAddressBarToPosition(_ position: AddressBarPosition) {
        guard position != addressBarPosition else { return }
        hideTopSlideContainer()

        switch position {
        case .top:
            if isFloatingUIEnabled {
                omniBar.barView.makeGlass()
            }
            setAddressBarBottomActive(false)
            setAddressBarTopActive(true)
        case .bottom:
            if isFloatingUIEnabled {
                omniBar.barView.makeGlass()
            }
            setAddressBarTopActive(false)
            setAddressBarBottomActive(true)
        }

        addressBarPosition = position
        if !newTabPageInputPresentation.reservesAddressBarSpace {
            updateStatusBackgroundAnchors()
        }
        applyContentContainerTopAnchorForCurrentState()
    }

    func hideNavigationBarWithBottomPosition() {
        guard addressBarPosition.isBottom else { return }

        if isUnifiedToggleInputVisible {
            setNavigationBarContainerHidden(false, updatesAlpha: false)
            setContentContainerBottomAnchorMode(requesting: .unifiedToggleInput)
            return
        }

        if isFloatingUIEnabled, isOmnibarInToolbar {
            // Keep the bottom omnibar attached while hiding chrome.
            // Visibility is handled via alpha/offset animations in MainViewController.
        } else {
            setNavigationBarContainerHidden(true, updatesAlpha: false)
        }

        setContentContainerBottomAnchorMode(requesting: .safeArea)
    }

    func showNavigationBarWithBottomPosition() {
        guard addressBarPosition.isBottom else { return }

        if isUnifiedToggleInputVisible {
            applyOmnibarHostedInNavigationContainerPose()
            setContentContainerBottomAnchorMode(requesting: .unifiedToggleInput)
            return
        }

        if isFloatingUIEnabled, isOmnibarInToolbar {
            ensureBottomOmnibarAttachedToToolbarIfNeeded()
        } else {
            applyOmnibarHostedInNavigationContainerPose()
        }

        if isNavigationChromeHidden {
            setContentContainerBottomAnchorMode(requesting: .unifiedToggleInput)
        } else {
            setContentContainerBottomAnchorMode(requesting: preferredBottomContentAnchorModeForVisibleChrome())
        }
    }

    func setAddressBarTopActive(_ active: Bool) {
        constraints.navigationBarContainerTop.isActive = active
        constraints.progressBarTop?.isActive = active
        constraints.topSlideContainerBottomToNavigationBarBottom.isActive = active
        constraints.statusBackgroundToNavigationBarContainerBottom.isActive = active && newTabPageInputPresentation.reservesAddressBarSpace
    }

    func setAddressBarBottomActive(_ active: Bool) {
        constraints.progressBarBottom?.isActive = active
        constraints.navigationBarContainerBottom.isActive = active
        constraints.topSlideContainerBottomToStatusBackgroundBottom.isActive = active
        constraints.statusBackgroundBottomToSafeAreaTop.isActive = active
    }

    func ensureNavContainerOwnershipForUnifiedToggleInputIfNeeded() {
        guard isFloatingUIEnabled, addressBarPosition.isBottom else { return }
        returnOmnibarToNavigationContainerIfNeeded()
        // A prior UTI focus may have deferred the buttons-only height; non-focus callers still
        // need the toolbar shrunk immediately once ownership is in the nav container.
        applyDetachedToolbarHeight()
    }

    /// Detaches the bottom omnibar from the toolbar back into the nav container (used by minimal
    /// chrome, where the toolbar is hidden, and the unified toggle input flow).
    func returnOmnibarToNavigationContainerIfNeeded(applyingToolbarHeightImmediately: Bool = true) {
        guard isOmnibarInToolbar else { return }
        if applyingToolbarHeightImmediately {
            toolbar.setOmnibarView(nil, height: 0)
            applyDetachedToolbarHeight()
        } else {
            toolbar.prepareForOmnibarDetachment()
        }
        applyOmnibarHostedInNavigationContainerPose()
        isOmnibarInToolbar = false
    }

    func applyDetachedToolbarHeight() {
        constraints.toolbarHeight.constant = standaloneToolbarHeight
        toolbar.applyOmnibarDetachmentPose()
    }

    func applyAttachedToolbarHeight() {
        constraints.toolbarHeight.constant = BrowserToolbarView.totalHeight(withOmnibarHeight: omniBar.barView.expectedHeight, isFloating: isFloatingUIEnabled)
        toolbar.prepareForOmnibarAttachment(height: omniBar.barView.expectedHeight)
    }

    func updateToolbarWithState(_ state: ToolbarContentState) {
        toolbarHandler.updateToolbarWithState(state)
    }

    // MARK: - AI Tab Native Input Layout

    func showUnifiedToggleInput() {
        setAddressBarTopActive(false)
        setAddressBarBottomActive(true)
        setNavBarContainerBottomToToolbar()
        constraints.navigationBarContainerHeight.constant = UnifiedToggleInputView.aiTabCollapsedFooterHeight
        unifiedToggleInputContainer.isHidden = false
        unifiedToggleInputContainer.alpha = 1
        updateUnifiedToggleInputColors(inputView: nil)
        navigationBarContainer.bringSubviewToFront(unifiedToggleInputContainer)
    }

    @MainActor
    func showUnifiedToggleInputOmnibar(expandedHeight: CGFloat) {
        // Re-focus supersedes dismiss: drop any snapshot, but don't restore NTP under the new focus.
        stopInFlightOmnibarDismiss(runningInterruptCleanup: false)
        removeOmnibarDismissContentSnapshot()
        navigationBarContainer.layer.removeAllAnimations()
        navigationBarContainer.transform = .identity
        navigationBarContainer.alpha = 1
        unifiedToggleInputContainer.transform = .identity
        navigationBarCollectionView.layer.removeAllAnimations()
        unifiedToggleInputContainer.layer.removeAllAnimations()
        navigationBarCollectionView.isUserInteractionEnabled = false

        // Snap omnibar out, no fade — mirror of `finishUnifiedToggleInputOmnibarDismiss`.
        navigationBarCollectionView.alpha = 0
        unifiedToggleInputContainer.alpha = 1
        unifiedToggleInputContainer.isHidden = false
        unifiedToggleInputContainer.backgroundColor = .clear

        beginOmnibarStatusBackgroundPresentation()
        let inlineBackground = UIColor(designSystemColor: .panel)
        suggestionTrayContainer.backgroundColor = inlineBackground
        showFocusedStateBackground()

        navigationBarContainer.backgroundColor = .clear

        navigationBarContainer.bringSubviewToFront(unifiedToggleInputContainer)
        bringFloatingNavigationBarToFrontIfNeeded()

        if addressBarPosition == .top {
            setAddressBarBottomActive(false)
            setNavBarContainerBottomToToolbar(active: false)
            setAddressBarTopActive(true)
            // The switch above unpins the status background from the safe area, which a page without a reserved bar still needs.
            updateStatusBackgroundAnchors()
        }
        if topBarCardPlacement == .awaitingKeyboard {
            enterTopBarCardAtKeyboard()
        }
        constraints.navigationBarContainerHeight.constant = expandedHeight
        superview.layoutIfNeeded()
    }

    // MARK: - Top address bar: Duck.ai card above the keyboard

    /// How the card reaches a new slot: its own glide for a mode switch, or the timing of an animation already
    /// running that moves the whole screen, such as a rotation.
    enum FocusedCardMotion {
        case glide
        case withRunningAnimation(duration: TimeInterval)
    }

    /// Where the focused card sits while the address bar is at the top, and whether its layout has caught up.
    enum TopBarCardPlacement: Equatable {
        case top
        /// Placed above the keyboard, still laid out at the top until the input shows.
        case awaitingKeyboard
        case aboveKeyboard
        /// Leaving from above the keyboard, laid out at the top again for the return travel.
        case returning

        /// The card hands its back control to the top bar while it rests, or is about to rest, above the keyboard.
        var showsFocusedInputTopBar: Bool {
            self == .awaitingKeyboard || self == .aboveKeyboard
        }
    }

    private(set) var topBarCardPlacement: TopBarCardPlacement = .top {
        didSet { showFocusedInputTopBar(topBarCardPlacement.showsFocusedInputTopBar) }
    }
    private var focusedInputTopBar: FocusedInputTopBarView?
    private var topBarCardContentPin: NSLayoutConstraint?
    private lazy var focusedCardMover = FocusedCardMover(card: navigationBarContainer, input: unifiedToggleInputContainer, space: superview)

    /// Sits where the card was at the top, with the controls the card hands over while it rests above the keyboard.
    func installFocusedInputTopBar(_ bar: FocusedInputTopBarView) {
        superview.addSubview(bar)
        NSLayoutConstraint.activate([
            bar.topAnchor.constraint(equalTo: superview.safeAreaLayoutGuide.topAnchor),
            bar.leadingAnchor.constraint(equalTo: superview.leadingAnchor),
            bar.trailingAnchor.constraint(equalTo: superview.trailingAnchor),
        ])
        focusedInputTopBar = bar
    }

    /// Appears as the card leaves the top, in step with the content behind the card, which crossfades rather than moves.
    private func showFocusedInputTopBar(_ visible: Bool) {
        guard let bar = focusedInputTopBar, bar.isShown != visible else { return }
        if visible {
            // Focus re-stacks the full-screen focused layers, so the bar goes back above them.
            superview.insertSubview(bar, aboveSubview: topSlideContainer)
        }
        bar.setShown(visible)
    }

    /// The focus session placed the card above the keyboard, wherever its layout is right now.
    var isTopBarCardAtKeyboard: Bool {
        topBarCardPlacement != .top
    }

    /// Sets where the next focus places the card; `showUnifiedToggleInputOmnibar` takes it there.
    func placeTopBarCardForFocus(atKeyboard: Bool) {
        if !atKeyboard, isTopBarCardAtKeyboard {
            restoreTopBarCardTopLayout()
        }
        topBarCardPlacement = atKeyboard ? .awaitingKeyboard : .top
    }

    /// The card takes the keyboard pose straight away and rises with the keyboard from there.
    private func enterTopBarCardAtKeyboard() {
        switch topBarCardKeyboardSlotMotion {
        case .travelsWithPage:
            applyTopBarCardKeyboardLayout()
        case .staysAtKeyboard:
            focusedCardMover.appear(applyLayout: applyTopBarCardKeyboardLayout)
        }
        topBarCardPlacement = .aboveKeyboard
    }

    /// The one real card moves between the top bar and the keyboard while it resizes; a crossfade between two
    /// copies would read as a doubled view.
    func moveTopBarCard(to position: UnifiedToggleInputCardPosition,
                        motion: FocusedCardMotion,
                        resize: @escaping () -> CGFloat,
                        alongside: @escaping () -> Void) -> FocusedCardGlide {
        let applyLayout: () -> Void
        switch position {
        case .bottom:
            topBarCardPlacement = .aboveKeyboard
            applyLayout = applyTopBarCardKeyboardLayout
        case .top:
            topBarCardPlacement = .top
            applyLayout = restoreTopBarCardTopLayout
        }
        let animations = {
            self.constraints.navigationBarContainerHeight.constant = resize()
            self.superview.layoutIfNeeded()
            alongside()
        }
        switch motion {
        case .glide:
            return focusedCardMover.glide(applyLayout: applyLayout, animations: animations)
        case .withRunningAnimation(let duration):
            focusedCardMover.move(applyLayout: applyLayout, animations: animations)
            return FocusedCardGlide(arrivalTime: duration, travel: 0)
        }
    }

    /// On the NTP the card returns to its page slot from the top layout, kept where it is on screen.
    /// The return travel assumes a top-pinned card; pinned to the keyboard, its shrink would cancel the travel.
    func prepareTopBarCardInlineDismiss() -> Bool {
        guard isTopBarCardAtKeyboard else { return false }
        focusedCardMover.applyLayoutKeepingInputInPlace(restoreTopBarCardTopLayout)
        topBarCardPlacement = .returning
        return true
    }

    private var topBarCardKeyboardSlotMotion: TopBarCardKeyboardSlotMotion {
        TopBarCardKeyboardSlotMotion(newTabPageTransition: newTabPageInputPresentation.transition)
    }

    /// Runs inside the dismiss animation, which then takes the card back to the top bar or fades the omnibar in there.
    private func returnTopBarCardForDismiss() {
        guard topBarCardPlacement.showsFocusedInputTopBar else { return }
        switch topBarCardKeyboardSlotMotion {
        case .travelsWithPage:
            restoreTopBarCardTopLayout()
        case .staysAtKeyboard:
            focusedCardMover.sinkAway(by: superview.bounds.maxY - navigationBarContainer.frame.maxY) {
                restoreTopBarCardTopLayout()
                constraints.navigationBarContainerHeight.constant = standardNavigationBarContainerHeight
                omniBar?.barView.restoreBarChrome()
            }
            if !isNavigationChromeHidden {
                navigationBarCollectionView.alpha = 1
            }
        }
        topBarCardPlacement = .returning
    }

    /// Ends the session's placement; a dismiss that didn't travel back restores the top layout here.
    private func endTopBarCardPlacement() {
        guard isTopBarCardAtKeyboard else { return }
        if topBarCardPlacement != .returning {
            UIView.performWithoutAnimation {
                restoreTopBarCardTopLayout()
                superview.layoutIfNeeded()
            }
        }
        topBarCardPlacement = .top
    }

    /// A dismiss that stopped early has already laid the card out at the top; a new focus may have placed it since.
    private func endReturningTopBarCardPlacement() {
        guard topBarCardPlacement == .returning else { return }
        topBarCardPlacement = .top
    }

    private func resetTopBarCardPlacement() {
        guard isTopBarCardAtKeyboard else { return }
        topBarCardPlacement = .top
        unifiedToggleInputContainer.alpha = 1
        unifiedToggleInputContainer.transform = .identity
        restoreTopBarCardTopLayout()
    }

    /// Keeps the page where it was while the bar is away, so the NTP logo doesn't shift.
    private func pinContentTopForTopBarCard() {
        guard topBarCardContentPin == nil else { return }
        let pin = topSlideContainer.bottomAnchor.constraint(equalTo: superview.topAnchor, constant: topSlideContainer.frame.maxY)
        constraints.topSlideContainerBottomToNavigationBarBottom.isActive = false
        pin.isActive = true
        topBarCardContentPin = pin
    }

    private func applyTopBarCardKeyboardLayout() {
        pinContentTopForTopBarCard()
        setAddressBarTopActive(false)
        setAddressBarBottomActive(true)
        constraints.topSlideContainerBottomToStatusBackgroundBottom.isActive = false
        setNavBarContainerBottomToKeyboard(floorAnchor: toolbar.topAnchor)
    }

    private func restoreTopBarCardTopLayout() {
        setNavBarContainerBottomToToolbar(active: false)
        setAddressBarBottomActive(false)
        setAddressBarTopActive(true)
        topBarCardContentPin?.isActive = false
        topBarCardContentPin = nil
    }

    func updateUnifiedToggleInputColors(inputView: UIView?) {
        inputView?.backgroundColor = .clear
    }

    @MainActor
    func restoreNavBarToToolbarForOmnibarInactive() {
        guard addressBarPosition.isBottom else { return }
        switch OmnibarInactiveAnchor.resolve(isMinimalChromeLayout: isInMinimalChromeLayout) {
        case .screenBottom:
            applyMinimalChromeBottomLayout(pinnedToScreenBottom: true)
        case .toolbar:
            if !constraints.navigationBarContainerBottom.isActive {
                constraints.navigationBarContainerBottom.isActive = true
            }
            setNavBarContainerBottomToToolbar()
        }
    }

    @MainActor
    func restoreNavBarToKeyboardForOmnibarActive() {
        guard addressBarPosition.isBottom || isTopBarCardAtKeyboard else { return }
        if !constraints.navigationBarContainerBottom.isActive {
            constraints.navigationBarContainerBottom.isActive = true
        }
        // Hidden toolbars keep their 49pt frame in auto layout — pinning the UTI above an
        // invisible toolbar (landscape minimal chrome) would leave a toolbar-sized gap, so
        // fall back to the safe-area floor when there's no visible toolbar to respect.
        let floor: NSLayoutYAxisAnchor? = toolbar.isHidden ? nil : toolbar.topAnchor
        setNavBarContainerBottomToKeyboard(floorAnchor: floor)
    }


    /// How far the keyboard floor holds a bottom card above where the keyboard rests, read from the keyboard's
    /// target frame because the layout guide still reports its old place while the keyboard animates.
    func contentExtentBelowBottomCard(keyboardFrame: CGRect) -> CGFloat {
        max(0, keyboardGuideTop(restingAt: keyboardFrame) - keyboardFloorY)
    }

    /// Where `keyboardLayoutGuide` ends up for this keyboard frame: the safe-area floor while the keyboard is away.
    private func keyboardGuideTop(restingAt keyboardFrame: CGRect) -> CGFloat {
        let safeAreaBottom = superview.safeAreaLayoutGuide.layoutFrame.maxY
        guard !keyboardFrame.isEmpty else { return safeAreaBottom }
        return min(superview.convert(keyboardFrame, from: nil).minY, safeAreaBottom)
    }

    /// Where `restoreNavBarToKeyboardForOmnibarActive` stops a card following the keyboard down.
    private var keyboardFloorY: CGFloat {
        guard !toolbar.isHidden, let toolbarParent = toolbar.superview else {
            return superview.safeAreaLayoutGuide.layoutFrame.maxY
        }
        return toolbarParent.convert(CGPoint(x: 0, y: layoutMinY(of: toolbar)), to: superview).y
    }

    /// The view's top edge as laid out, ignoring any transform.
    private func layoutMinY(of view: UIView) -> CGFloat {
        view.center.y - view.bounds.height / 2
    }

    func hideUnifiedToggleInput() {
        resetTopBarCardPlacement()
        unifiedToggleInputContainer.isHidden = true
        setAITabCollapsedTopSeparatorVisible(false)
        unifiedToggleInputContainer.backgroundColor = .clear
        hideFocusedStateBackground()
        setNavBarContainerBottomToToolbar()
        if addressBarPosition == .top {
            setAddressBarBottomActive(false)
            setAddressBarTopActive(true)
            updateStatusBackgroundAnchors()
        }
        constraints.navigationBarContainerHeight.constant = standardNavigationBarContainerHeight
        restoreContentContainerBottomAnchorAfterUnifiedToggleInput()
    }

    func setAITabCollapsedTopSeparatorVisible(_ visible: Bool) {
        aiTabCollapsedTopSeparatorLogicallyVisible = visible
        applyAITabCollapsedTopSeparatorVisibility()
        applyAITabCollapsedBarFloatingOffset()
    }

    /// The collapsed Duck.ai bar's pill sits as low as the buttons-only floating toolbar's glass, but never above its
    /// safe area slot, which the toolbar's glass rises to in landscape to match the wide side insets. The pill sits
    /// `restingCardBottomMargin` above the container's bottom, so the container moves that much further.
    var aiTabCollapsedBarFloatingOffset: CGFloat {
        guard #available(iOS 26.0, *), let host = aiTabCollapsedBarConcentricHost else { return 0 }
        return max(0, BrowserToolbarView.standaloneFloatingBottomOffset(in: host) + UnifiedToggleInputView.restingCardBottomMargin)
    }

    /// The view whose display corners the collapsed Duck.ai row nests into; nil while that pose is off.
    var aiTabCollapsedBarConcentricHost: UIView? {
        guard isFloatingUIEnabled, isAITabCollapsedBarFloatingOffsetEnabled(), #available(iOS 26.0, *) else { return nil }
        return superview
    }

    /// Applied even with the flag off, so a flag turned off mid-session drops the offset and margins it left behind.
    func applyAITabCollapsedBarFloatingOffset() {
        let isResting = aiTabCollapsedTopSeparatorLogicallyVisible
        let offset = isResting ? aiTabCollapsedBarFloatingOffset : 0
        // Only the vertical part, so a swipe's horizontal shift of the same views survives.
        unifiedToggleInputContainer?.transform.ty = offset
        aiTabCollapsedTopSeparator?.transform.ty = offset
        viewsFollowingAITabCollapsedBar.forEach { $0.transform.ty = offset }
        unifiedToggleInputViewController?.concentricHost = isResting ? aiTabCollapsedBarConcentricHost : nil
    }

    /// Enforces the invariant: the separator can only be visible above a visible chrome. The
    /// separator is anchored to the safe area, not to `navigationBarContainer`, so hiding the
    /// chrome doesn't hide the separator transitively — we have to re-apply on either change.
    private func applyAITabCollapsedTopSeparatorVisibility() {
        var visible = aiTabCollapsedTopSeparatorLogicallyVisible && !navigationBarContainer.isHidden
        if #available(iOS 26, *), isDuckAIAndInputLiquidGlassEnabled {
            visible = false
        }
        guard aiTabCollapsedTopSeparator.isHidden == visible else { return }
        aiTabCollapsedTopSeparator.isHidden = !visible
        if visible {
            superview.bringSubviewToFront(aiTabCollapsedTopSeparator)
        }
    }

    // MARK: - Omnibar Editing Layout

    @MainActor
    /// `resigningInput` is invoked once the animator owns the container's position. Resigning any
    /// earlier hands the container to the keyboard's animation, which lands it short of the pill.
    func hideUnifiedToggleInputOmnibar(reattachingOmnibar: Bool = true,
                                       transition: NewTabPageInputPresentation.Transition = .omnibar,
                                       omnibarPlaceholderWindowX: CGFloat? = nil,
                                       contentSnapshot: UIView? = nil,
                                       additionalAnimations: (() -> Void)? = nil,
                                       inlineInputHandoffAnimations: (() -> Void)? = nil,
                                       interruptCleanup: (() -> Void)? = nil,
                                       resigningInput: (() -> Void)? = nil,
                                       completion: (() -> Void)? = nil) {
        // Replacement dismiss owns NTP chrome until it finishes. Drop the previous
        // interruptCleanup first — otherwise stopping the in-flight animator restores
        // logo/favorites under the new shrinking card (floating-bottom keeps
        // restoringNTPChrome false for the rest of the animation).
        stopInFlightOmnibarDismiss(runningInterruptCleanup: false)
        if let contentSnapshot {
            installOmnibarDismissContentSnapshot(contentSnapshot)
        }
        omnibarDismissInterruptCleanup = interruptCleanup
        isInlineInputDismissInProgress = transition == .inlineInput
        if isFloatingUIEnabled, transition == .omnibar {
            hideFocusedStateBackground()
        }

        let animator = UIViewPropertyAnimator(duration: MainViewController.Constants.omnibarTransitionDuration(isBottom: addressBarPosition.isBottom, isFloatingUIEnabled: isFloatingUIEnabled), curve: .easeInOut) { [weak self] in
            var placeholderWindowX = omnibarPlaceholderWindowX
            switch transition {
            case .omnibar:
                if let self {
                    animateUnifiedToggleInputOmnibarDismissLayout(reattachingOmnibar: reattachingOmnibar)
                    let target = embeddedOmnibarDismissTarget(reattachingOmnibar: reattachingOmnibar)
                    placeholderWindowX = target?.placeholderWindowX ?? placeholderWindowX
                    unifiedToggleInputViewController?.applyOmnibarEditingDismissPose(matchingPill: target?.insets)
                }
            case .inlineInput:
                if self?.isFloatingUIEnabled == true {
                    self?.focusedStateBackground.alpha = 0
                }
                inlineInputHandoffAnimations?()
            }
            additionalAnimations?()
            if let placeholderWindowX {
                self?.unifiedToggleInputViewController?.alignVisibleTextLeadingEdge(toWindowX: placeholderWindowX)
            }
        }
        let input = unifiedToggleInputViewController
        if transition == .omnibar, reattachingOmnibar, !isNavigationChromeHidden,
           shouldHostOmnibarInFloatingToolbarAfterUTIExit,
           let color = (omniBar?.barView as? DefaultOmniBarView)?.embeddedFieldBackgroundColor {
            // Keep the input glass until the card overlaps the toolbar.
            animator.addAnimations({ [weak input] in
                input?.transitionGlassToEmbeddedOmnibar(backgroundColor: color)
            }, delayFactor: 0.6)
        }
        animator.addCompletion { [weak self, weak input] position in
            guard let self else { return }
            self.omnibarDismissAnimator = nil
            self.isInlineInputDismissInProgress = false
            defer { self.runActionsAfterOmnibarDismissStops() }
            // Interrupted / superseded: still drop transient dismiss chrome, but skip finish so a concurrent show wins.
            guard position == .end else {
                input?.restoreGlassAfterOmnibarTransition()
                self.performOmnibarDismissInterruptCleanup()
                self.endReturningTopBarCardPlacement()
                return
            }
            self.omnibarDismissInterruptCleanup = nil
            self.removeOmnibarDismissContentSnapshot()
            self.finishUnifiedToggleInputOmnibarDismiss(reattachingOmnibar: reattachingOmnibar)
            input?.restoreGlassAfterOmnibarTransition()
            completion?()
        }
        omnibarDismissAnimator = animator
        animator.startAnimation()
        resigningInput?()
    }

    /// Runs `action` once the dismiss in flight stops, finished or interrupted; at once when none is in flight.
    func whenOmnibarDismissStops(_ action: @escaping () -> Void) {
        guard omnibarDismissAnimator != nil else {
            action()
            return
        }
        actionsAfterOmnibarDismissStops.append(action)
    }

    private func runActionsAfterOmnibarDismissStops() {
        let actions = actionsAfterOmnibarDismissStops
        actionsAfterOmnibarDismissStops = []
        actions.forEach { $0() }
    }

    private func installOmnibarDismissContentSnapshot(_ snapshot: UIView) {
        removeOmnibarDismissContentSnapshot()
        omnibarDismissContentSnapshot = snapshot
    }

    func removeOmnibarDismissContentSnapshot() {
        omnibarDismissContentSnapshot?.removeFromSuperview()
        omnibarDismissContentSnapshot = nil
    }

    func fadeOmnibarDismissContentSnapshot() {
        omnibarDismissContentSnapshot?.alpha = 0
    }

    @MainActor
    private func performOmnibarDismissInterruptCleanup() {
        removeOmnibarDismissContentSnapshot()
        let cleanup = omnibarDismissInterruptCleanup
        omnibarDismissInterruptCleanup = nil
        cleanup?()
    }

    @MainActor
    func stopInFlightOmnibarDismiss(runningInterruptCleanup: Bool) {
        if !runningInterruptCleanup {
            omnibarDismissInterruptCleanup = nil
        }
        stopOmnibarDismissAnimatorAtCurrentPosition()
    }

    @MainActor
    private func stopOmnibarDismissAnimatorAtCurrentPosition() {
        guard let omnibarDismissAnimator else { return }
        omnibarDismissAnimator.stopAnimation(false)
        omnibarDismissAnimator.finishAnimation(at: .current)
        self.omnibarDismissAnimator = nil
    }

    /// Hides chrome and puts the omnibar collection above UTI, but keeps it invisible until
    /// `finalizeInlineDismissOmnibarReveal` snaps it in at the end of the transition.
    func prepareOmnibarForInlineDismissReveal() {
        guard !isNavigationChromeHidden, let barView = omniBar?.barView else { return }
        barView.hideBarChrome()
        navigationBarCollectionView.alpha = 0
        navigationBarContainer.bringSubviewToFront(navigationBarCollectionView)
    }

    /// Snaps omnibar visibility once the UTI collapse finishes to avoid a layered overlap.
    func finalizeInlineDismissOmnibarReveal() {
        guard !isNavigationChromeHidden else { return }
        navigationBarCollectionView.alpha = 1
    }

    /// Call inside an animation context — alpha swap is deferred to completion to avoid a crossfade gap.
    func animateUnifiedToggleInputOmnibarDismissLayout(reattachingOmnibar: Bool = true) {
        returnTopBarCardForDismiss()
        if addressBarPosition.isBottom {
            if isInMinimalChromeLayout {
                applyMinimalChromeBottomLayout(pinnedToScreenBottom: true)
            } else {
                setNavBarContainerBottomToToolbar()
                if reattachingOmnibar, shouldHostOmnibarInFloatingToolbarAfterUTIExit {
                    applyAttachedToolbarHeight()
                }
            }
        }
        constraints.navigationBarContainerHeight.constant = standardNavigationBarContainerHeight
        superview.layoutIfNeeded()
    }

    private func embeddedOmnibarDismissTarget(reattachingOmnibar: Bool) -> (insets: UnifiedToggleInputView.OmnibarMatchedInsets, placeholderWindowX: CGFloat)? {
        guard reattachingOmnibar, !isNavigationChromeHidden, shouldHostOmnibarInFloatingToolbarAfterUTIExit,
              let barView = omniBar.barView as? DefaultOmniBarView,
              let pillFrame = barView.embeddedFieldFrame(in: toolbar.omnibarAttachmentWindowFrame),
              !pillFrame.isEmpty else { return nil }
        let safeArea = unifiedToggleInputContainer.safeAreaInsets
        // The input subview may still be at its previous position during layout.
        let hostFrame = navigationBarContainer.convert(navigationBarContainer.bounds, to: nil)
            .inset(by: UIEdgeInsets(top: 0, left: safeArea.left, bottom: 0, right: safeArea.right))
        let insets = UnifiedToggleInputView.OmnibarMatchedInsets(pillFrame: pillFrame, hostBounds: hostFrame)
        return (insets, pillFrame.minX + barView.placeholderLeadingOffsetInField)
    }

    func finishUnifiedToggleInputOmnibarDismiss(reattachingOmnibar: Bool = true) {
        endOmnibarStatusBackgroundPresentation()
        navigationBarContainer.backgroundColor = nil
        suggestionTrayContainer.backgroundColor = .clear
        hideFocusedStateBackground()
        navigationBarCollectionView.isUserInteractionEnabled = true

        if isNavigationChromeHidden || !reattachingOmnibar {
            // AI chrome (and any non-reattach dismiss): keep UTI in the nav container; do not
            // grow/rehost the floating toolbar around an omnibar that isn't coming back.
            navigationBarCollectionView.alpha = 0
            unifiedToggleInputContainer.isHidden = false
            unifiedToggleInputContainer.alpha = 1
        } else if shouldHostOmnibarInFloatingToolbarAfterUTIExit {
            omniBar?.barView.restoreBarChrome()
            omniBar?.barView.setIconContainersAlpha(0)
            unifiedToggleInputContainer.isHidden = true
            unifiedToggleInputContainer.alpha = 1
            ensureBottomOmnibarAttachedToToolbarIfNeeded()
            UIView.animate(
                withDuration: MainViewController.Constants.omnibarTransitionDuration(isBottom: true, isFloatingUIEnabled: true)
                    * MainViewController.Constants.omnibarIconFadeInDurationMultiplier,
                delay: 0,
                options: [.curveEaseIn, .allowUserInteraction],
                animations: { [weak self] in self?.omniBar?.barView.setIconContainersAlpha(1) }
            )
        } else {
            // Snap chrome (pill + text field) back now that UTI is gone; icons faded in alongside the collapse.
            navigationBarCollectionView.alpha = 1
            unifiedToggleInputContainer.isHidden = true
            unifiedToggleInputContainer.alpha = 1
            omniBar?.barView.restoreBarChrome()
            omniBar?.barView.setIconContainersAlpha(1)
        }
        restoreContentContainerBottomAnchorAfterUnifiedToggleInput()
        bringFloatingNavigationBarToFrontIfNeeded()
        endTopBarCardPlacement()
    }

    private var shouldHostOmnibarInFloatingToolbarAfterUTIExit: Bool {
        newTabPageInputPresentation.reservesAddressBarSpace && FloatingUILayoutPolicy.shouldHostOmnibarInFloatingToolbar(
            isFloatingUIEnabled: isFloatingUIEnabled,
            addressBarPosition: addressBarPosition,
            isUnifiedToggleInputVisible: false,
            isMinimalChromeLayout: isInMinimalChromeLayout)
    }

    func setStandardStatusBackgroundColor(_ color: UIColor) {
        standardStatusBackgroundColor = color
        applyResolvedStatusBackgroundColor()
    }

    func setStatusBackgroundPresentation(_ presentation: StatusBackgroundPresentation) {
        statusBackgroundPresentation = presentation
        applyResolvedStatusBackgroundColor()
    }

    /// Repaints the status strip with the voice-mode background colour while the voice surface is on
    /// screen (pass `nil` to restore the standard chrome), so the top strip matches the voice header.
    func setVoiceMode(backgroundColor: UIColor?) {
        guard voiceModeBackgroundColor != backgroundColor else { return }
        voiceModeBackgroundColor = backgroundColor
        applyResolvedStatusBackgroundColor()
    }

    /// True while the navy voice strip is painted behind the status bar, so the VC can light its icons.
    var isVoiceModeStatusBackgroundActive: Bool {
        voiceModeBackgroundColor != nil
    }

    @MainActor
    func showUnifiedInputContent() {
        unifiedInputContentContainer.isHidden = false
        unifiedInputContentContainer.isUserInteractionEnabled = true
        superview.insertSubview(statusBackground, belowSubview: unifiedInputContentContainer)
    }

    @MainActor
    func hideUnifiedInputContent() {
        unifiedInputContentContainer.isHidden = true
        unifiedInputContentContainer.alpha = 1
        unifiedInputContentContainer.transform = .identity
        unifiedInputContentContainer.isUserInteractionEnabled = false
        hideFocusedStateBackground()
        focusedStateBackground.alpha = 1
        superview.insertSubview(statusBackground, aboveSubview: topSlideContainer)
        bringFloatingNavigationBarToFrontIfNeeded()
    }

    /// Keeps the floating omnibar above full-screen UTI layers so its gestures stay tappable
    /// after focus/dismiss cycles. Inverse of `bringSubviewToFront(toolbar)` at the attach sites.
    func bringFloatingNavigationBarToFrontIfNeeded() {
        guard isFloatingUIEnabled, !isOmnibarInToolbar else { return }
        superview.bringSubviewToFront(navigationBarContainer)
        applyAITabCollapsedTopSeparatorVisibility()
    }

    // MARK: - AI Tab Chrome

    func showAITabChrome() {
        cancelInFlightLayoutAnimations()
        showAIChatTabChatHeader()
        setNavigationChromeHidden(true)
    }

    private func cancelInFlightLayoutAnimations() {
        contentContainer.layer.removeAllAnimations()
        navigationBarContainer.layer.removeAllAnimations()
        statusBackground.layer.removeAllAnimations()
        // The superview also carries the new-tab transition (transform, corners, fade), so only its layout stops.
        Self.layoutAnimationKeys.forEach(superview.layer.removeAnimation(forKey:))
    }

    private static let layoutAnimationKeys = ["position", "bounds.origin", "bounds.size"]

    func hideAITabChrome() {
        cancelInFlightLayoutAnimations()
        hideAIChatTabChatHeader()
        setNavigationChromeHidden(false)
    }

    /// Hides the bottom `navigationBarContainer` (the flanked UTI on AI tabs) and re-anchors the
    /// content container to the safe area, giving voice mode the full height between the AI
    /// header and the home indicator. Idempotent.
    @discardableResult
    func setAITabBottomChromeHidden(_ hidden: Bool) -> Bool {
        guard navigationBarContainer.isHidden != hidden else { return false }
        setNavigationBarContainerHidden(hidden, updatesAlpha: false)
        applyAITabCollapsedTopSeparatorVisibility()
        if hidden {
            setContentContainerBottomAnchorMode(requesting: .safeArea)
        } else if isNavigationChromeHidden {
            setContentContainerBottomAnchorMode(requesting: .unifiedToggleInput)
        } else {
            setContentContainerBottomAnchorMode(requesting: .toolbar)
        }
        return true
    }

    func showAIChatTabChatHeader() {
        aiChatTabChatHeaderContainer.isHidden = false
        aiChatTabChatHeaderView?.setContainerVisible(true)
        guard isNavigationChromeHidden else { return }
        if #available(iOS 26, *), isDuckAIAndInputLiquidGlassEnabled {
            setContentContainerTopAnchorMode(.floatingBehindBar)
        } else {
            setContentContainerTopAnchorMode(.aiChatHeader)
        }
    }

    func hideAIChatTabChatHeader() {
        aiChatTabChatHeaderContainer.isHidden = true
        aiChatTabChatHeaderView?.setContainerVisible(false)
        guard isNavigationChromeHidden else { return }
        setContentContainerTopAnchorMode(.safeArea)
    }

    /// Hides the OmniBar collection view (not the container) so that the UTI inside the container
    /// remains visible when the AI tab chrome is shown. Uses alpha + interaction instead of isHidden
    /// so the pan gesture for tab swiping stays intact.
    func setNavigationChromeHidden(_ hidden: Bool) {
        if hidden {
            isNavigationChromeHidden = true
            navigationBarCollectionView.alpha = 0
            navigationBarCollectionView.isUserInteractionEnabled = false
            if #available(iOS 26, *), isDuckAIAndInputLiquidGlassEnabled {
                setContentContainerTopAnchorMode(.floatingBehindBar)
            } else if constraints.contentContainerTopToAIChatHeader != nil, !aiChatTabChatHeaderContainer.isHidden {
                setContentContainerTopAnchorMode(.aiChatHeader)
            } else {
                setContentContainerTopAnchorMode(.safeArea)
            }
            if !addressBarPosition.isBottom {
                constraints.statusBackgroundToNavigationBarContainerBottom.isActive = false
                constraints.statusBackgroundBottomToSafeAreaTop.isActive = true
            }
            if navigationBarContainer.isHidden {
                setContentContainerBottomAnchorMode(requesting: .safeArea)
            } else {
                setContentContainerBottomAnchorMode(requesting: .unifiedToggleInput)
            }
        } else {
            isNavigationChromeHidden = false
            navigationBarCollectionView.alpha = 1
            navigationBarCollectionView.isUserInteractionEnabled = true
            activateBaseContentContainerTopAnchor()
            if !addressBarPosition.isBottom {
                constraints.statusBackgroundBottomToSafeAreaTop.isActive = !newTabPageInputPresentation.reservesAddressBarSpace
                constraints.statusBackgroundToNavigationBarContainerBottom.isActive = newTabPageInputPresentation.reservesAddressBarSpace
            } else {
                constraints.navigationBarContainerBottom.constant = 0
            }
            if navigationBarContainer.isHidden {
                setContentContainerBottomAnchorMode(requesting: .safeArea)
            } else {
                setContentContainerBottomAnchorMode(requesting: preferredBottomContentAnchorModeForVisibleChrome())
            }
        }
    }

    private func beginOmnibarStatusBackgroundPresentation() {
        if statusBackgroundPresentationBeforeOmnibarEditing == nil {
            statusBackgroundPresentationBeforeOmnibarEditing = statusBackgroundPresentation
        }
        setStatusBackgroundPresentation(.omnibarEditing)
    }

    private func endOmnibarStatusBackgroundPresentation() {
        guard statusBackgroundPresentation == .omnibarEditing else {
            statusBackgroundPresentationBeforeOmnibarEditing = nil
            return
        }
        let restoredPresentation = statusBackgroundPresentationBeforeOmnibarEditing ?? .standard
        statusBackgroundPresentationBeforeOmnibarEditing = nil
        setStatusBackgroundPresentation(restoredPresentation)
    }

    private func applyResolvedStatusBackgroundColor() {
        statusBackground.backgroundColor = resolvedStatusBackgroundColor()
    }

    private func resolvedStatusBackgroundColor() -> UIColor {
        if !newTabPageInputPresentation.reservesAddressBarSpace, statusBackgroundPresentation == .standard {
            return .clear
        }

        if isFloatingUIEnabled {
            // The floating omnibar is self-contained glass, so the status strip behind it must stay
            // clear to let content underflow it. The unified toggle input (the floating search bar)
            // is visible at rest on the new tab page, so we can't gate on its visibility here — only
            // the AI-tab chrome-hidden editing surfaces paint a dedicated backdrop.
            switch statusBackgroundPresentation {
            case .standard, .omnibarEditing:
                return .clear
            case .aiTabSearchChromeHidden:
                return UIColor(designSystemColor: .panel)
            case .aiTabChatChromeHidden:
                return chatChromeHiddenStatusBackgroundColor()
            }
        }

        switch statusBackgroundPresentation {
        case .standard:
            return standardStatusBackgroundColor ?? UIColor(designSystemColor: .background)
        case .omnibarEditing, .aiTabSearchChromeHidden:
            return UIColor(designSystemColor: .panel)
        case .aiTabChatChromeHidden:
            return chatChromeHiddenStatusBackgroundColor()
        }
    }

    /// Voice sessions paint the top strip with the FE-provided voice colour; regular chat chrome-hidden
    /// keeps the standard canvas tone.
    private func chatChromeHiddenStatusBackgroundColor() -> UIColor {
        if let voiceModeBackgroundColor { return voiceModeBackgroundColor }
        if #available(iOS 26, *), isDuckAIAndInputLiquidGlassEnabled {
            return .clear
        }
        return UIColor(designSystemColor: .surfaceCanvas)
    }

    private func showFocusedStateBackground() {
        guard isFloatingUIEnabled else { return }
        focusedStateBackground.isHidden = false
        superview.insertSubview(focusedStateBackground, belowSubview: unifiedInputContentContainer)
    }

    private func hideFocusedStateBackground() {
        focusedStateBackground.isHidden = true
    }

    func setNavBarContainerBottomToKeyboard(floorAnchor: NSLayoutYAxisAnchor? = nil) {
        constraints.navigationBarContainerBottom.isActive = false
        constraints.navigationBarContainerBottomSafeAreaFloor?.isActive = false

        constraints.navigationBarContainerBottom = navigationBarContainer.bottomAnchor
            .constraint(equalTo: superview.keyboardLayoutGuide.topAnchor)
        constraints.navigationBarContainerBottom.priority = .defaultHigh
        constraints.navigationBarContainerBottom.isActive = true

        // Cap how far the nav bar can follow the keyboard guide down. Default floor is the
        // safe-area bottom (AI tab — toolbar is hidden, so the UTI is meant to sit at the
        // screen bottom). Callers anchored above a visible toolbar pass `toolbar.topAnchor`
        // so the UTI doesn't slide over the toolbar when the keyboard is dragged off-screen.
        let floor = floorAnchor ?? superview.safeAreaLayoutGuide.bottomAnchor
        let safeAreaFloor = navigationBarContainer.bottomAnchor
            .constraint(lessThanOrEqualTo: floor)
        safeAreaFloor.isActive = true
        constraints.navigationBarContainerBottomSafeAreaFloor = safeAreaFloor

        navigationBarContainerBottomAnchor = .keyboard
    }

    /// Holds the navigation bar container a fixed distance above the screen bottom, so a keyboard animation cannot move it.
    func holdNavBarContainerBottom(distanceFromScreenBottom distance: CGFloat, for transition: BottomInputTransition) {
        constraints.navigationBarContainerBottom.isActive = false
        constraints.navigationBarContainerBottomSafeAreaFloor?.isActive = false
        constraints.navigationBarContainerBottomSafeAreaFloor = nil
        constraints.navigationBarContainerBottom = navigationBarContainer.bottomAnchor
            .constraint(equalTo: superview.bottomAnchor, constant: -distance)
        constraints.navigationBarContainerBottom.isActive = true
        navigationBarContainerBottomAnchor = .transition(transition)
    }

    // MARK: - Private Helpers

    private enum ContentContainerBottomAnchorMode: String {
        case toolbar
        case unifiedToggleInput
        case safeArea
    }

    private func restoreContentContainerBottomAnchorAfterUnifiedToggleInput() {
        guard !isNavigationChromeHidden else { return }
        setContentContainerBottomAnchorMode(requesting: preferredBottomContentAnchorModeForVisibleChrome())
    }

    /// Floating Duck.ai content runs under the input. Other visible UTI layouts reserve its height.
    func anchorContentContainerToInputTop() {
        if navigationBarContainer.isHidden {
            setContentContainerBottomAnchorMode(requesting: .safeArea)
        } else {
            setContentContainerBottomAnchorMode(requesting: .unifiedToggleInput)
        }
    }

    /// A top-bar card above the keyboard has left the top too, but the page it covers keeps its full height.
    private var shouldUnifiedToggleInputOwnBottomAnchor: Bool {
        isUnifiedToggleInputVisible
            && !navigationBarContainer.isHidden
            && !constraints.navigationBarContainerTop.isActive
            && !isTopBarCardAtKeyboard
    }

    private var restingNewTabPageBottomAnchorMode: ContentContainerBottomAnchorMode? {
        guard newTabPageInputPresentation.hidesNavigationContainer, !isNavigationChromeHidden else { return nil }
        return preferredBottomContentAnchorModeForVisibleChrome()
    }

    /// With classic chrome the focused page keeps extending behind its input, so a layout refresh doesn't cut it off at the input's top.
    private var focusedNewTabPageBottomAnchorMode: ContentContainerBottomAnchorMode? {
        guard !isFloatingUIEnabled, newTabPageInputPresentation == .editing(usesUnifiedInput: true), !isNavigationChromeHidden else { return nil }
        return preferredBottomContentAnchorModeForVisibleChrome()
    }

    private func resolvedContentContainerBottomAnchorMode(requesting requestedMode: ContentContainerBottomAnchorMode) -> ContentContainerBottomAnchorMode {
        if #available(iOS 26, *), isDuckAIAndInputLiquidGlassEnabled, isNavigationChromeHidden {
            return .safeArea
        }
        if let restingMode = restingNewTabPageBottomAnchorMode ?? focusedNewTabPageBottomAnchorMode {
            return restingMode
        }
        return shouldUnifiedToggleInputOwnBottomAnchor ? .unifiedToggleInput : requestedMode
    }

    private func setContentContainerBottomAnchorMode(requesting requestedMode: ContentContainerBottomAnchorMode) {
        let resolvedMode = resolvedContentContainerBottomAnchorMode(requesting: requestedMode)
        constraints.contentContainerBottomToToolbarTop.isActive = resolvedMode == .toolbar
        constraints.contentContainerBottomToUnifiedToggleInputTop.isActive = resolvedMode == .unifiedToggleInput
        constraints.contentContainerBottomToSafeArea.isActive = resolvedMode == .safeArea
    }

    /// Activates the resting content-container top anchor for the current mode. In floating top
    /// mode the content spans behind the glass omnibar (safe-area top) so it can underflow on
    /// scroll; otherwise it sits below the chrome (topSlide/navBar bottom). AI-tab chrome-hidden
    /// and chat-header states own the top anchor themselves, so this is a no-op while those are
    /// active.
    func applyContentContainerTopAnchorForCurrentState() {
        guard !isNavigationChromeHidden else { return }
        activateBaseContentContainerTopAnchor()
    }

    private func activateBaseContentContainerTopAnchor() {
        // A hidden container still reserves space when used as the content anchor.
        guard newTabPageInputPresentation.reservesAddressBarSpace else {
            // The redesigned page owns its safe-area content insets; its wallpaper reaches the screen edge.
            setContentContainerTopAnchorMode(.floatingBehindBar)
            return
        }

        // Floating UI spans content to the screen top for both bar positions; chrome is reserved via obscured insets.
        let useFloatingTop = isFloatingUIEnabled
            && !isUnifiedToggleInputVisible
            && (aiChatTabChatHeaderContainer?.isHidden ?? true)
        setContentContainerTopAnchorMode(useFloatingTop ? .floatingBehindBar : .standard)
    }

    private enum ContentContainerTopAnchorMode {
        /// Below the chrome (topSlide / navBar bottom) — the default non-floating layout.
        case standard
        /// Safe-area top — AI-tab chrome-hidden state.
        case safeArea
        /// Below the AI chat header — AI-tab chat-header state.
        case aiChatHeader
        /// Screen top, behind the status bar — floating top so content underflows to the edge.
        case floatingBehindBar
    }

    private func setContentContainerTopAnchorMode(_ mode: ContentContainerTopAnchorMode) {
        constraints.contentContainerTop.isActive = mode == .standard
        constraints.contentContainerTopToSafeArea.isActive = mode == .safeArea
        constraints.contentContainerTopToAIChatHeader?.isActive = mode == .aiChatHeader
        constraints.contentContainerTopToSuperview?.isActive = mode == .floatingBehindBar
    }

    /// Floating-bottom chrome is overlaid above the page surface, so content should extend to
    /// the safe area floor. Legacy and non-floating bottom chrome remains toolbar-anchored.
    private func preferredBottomContentAnchorModeForVisibleChrome() -> ContentContainerBottomAnchorMode {
        if isFloatingUIEnabled {
            return .safeArea
        }
        return .toolbar
    }

    private func setNavBarContainerBottomToToolbar(active: Bool = true) {
        constraints.navigationBarContainerBottom.isActive = false
        constraints.navigationBarContainerBottomSafeAreaFloor?.isActive = false
        constraints.navigationBarContainerBottomSafeAreaFloor = nil
        constraints.navigationBarContainerBottom = navigationBarContainer.bottomAnchor
            .constraint(equalTo: toolbar.topAnchor)
        constraints.navigationBarContainerBottom.constant = 0
        constraints.navigationBarContainerBottom.isActive = active
        navigationBarContainerBottomAnchor = .toolbar
    }

    /// Minimal chrome bottom bar setup. Expandable height. Pin to screen bottom or to keyboard.
    func applyMinimalChromeBottomLayout(pinnedToScreenBottom: Bool = false) {
        setMinimalChromeBottomAnchor(pinnedToScreenBottom: pinnedToScreenBottom)

        // Height: expandable
        constraints.navigationBarContainerHeight.isActive = false
        constraints.navigationBarContainerMinHeight.isActive = true
        constraints.navigationBarCollectionViewSafeAreaBottom.isActive = true
    }

    /// Flip minimal chrome bar between screen bottom and above keyboard. No-op if not minimal chrome bottom.
    func updateMinimalChromeBottomAnchor(pinnedToScreenBottom: Bool) {
        guard isInMinimalChromeLayout, addressBarPosition.isBottom else { return }
        setMinimalChromeBottomAnchor(pinnedToScreenBottom: pinnedToScreenBottom)
    }

    private func setMinimalChromeBottomAnchor(pinnedToScreenBottom: Bool) {
        constraints.navigationBarContainerBottom.isActive = false
        constraints.navigationBarContainerBottomSafeAreaFloor?.isActive = false
        constraints.navigationBarContainerBottomSafeAreaFloor = nil

        if pinnedToScreenBottom {
            // Stick to screen bottom. Keyboard covers bar.
            constraints.navigationBarContainerBottom = navigationBarContainer.bottomAnchor
                .constraint(equalTo: superview.bottomAnchor)
            constraints.navigationBarContainerBottom.isActive = true
            navigationBarContainerBottomAnchor = .screenBottom
        } else {
            // Ride on top of keyboard for omnibar editing.
            constraints.navigationBarContainerBottom = navigationBarContainer.bottomAnchor
                .constraint(equalTo: superview.keyboardLayoutGuide.topAnchor)
            constraints.navigationBarContainerBottom.priority = .defaultHigh
            constraints.navigationBarContainerBottom.isActive = true
            navigationBarContainerBottomAnchor = .keyboard

            // Do not go past screen edge.
            let limit = navigationBarContainer.bottomAnchor
                .constraint(lessThanOrEqualTo: superview.bottomAnchor)
            limit.isActive = true
            constraints.navigationBarContainerBottomSafeAreaFloor = limit
        }
    }

    /// Resets nav bar from minimal chrome to default layout.
    func resetMinimalChromeLayout() {
        releaseMinimalChromeHeightBeforeFixingIt()

        // Bottom: toolbar-based, active only for bottom address bar
        constraints.navigationBarContainerBottom.isActive = false
        constraints.navigationBarContainerBottomSafeAreaFloor?.isActive = false
        constraints.navigationBarContainerBottomSafeAreaFloor = nil
        constraints.navigationBarContainerBottom = navigationBarContainer.bottomAnchor
            .constraint(equalTo: toolbar.topAnchor)
        constraints.navigationBarContainerBottom.isActive = addressBarPosition.isBottom
        navigationBarContainerBottomAnchor = .toolbar

        constraints.navigationBarContainerHeight.isActive = true
    }

    private func releaseMinimalChromeHeightBeforeFixingIt() {
        NSLayoutConstraint.deactivate([
            constraints.navigationBarContainerMinHeight,
            constraints.navigationBarCollectionViewSafeAreaBottom,
        ])
    }

    /// Switches to expandable height so the container can grow past the safe area
    /// while the collection view (content) stays above it.
    func setNavBarContainerExpandableHeight(_ expandable: Bool) {
        let wasExpandable = constraints.navigationBarContainerMinHeight.isActive
        constraints.navigationBarContainerHeight.isActive = !expandable
        constraints.navigationBarContainerMinHeight.isActive = expandable
        constraints.navigationBarCollectionViewSafeAreaBottom.isActive = expandable

        if !expandable && wasExpandable {
            setNavBarContainerBottomToToolbar()
        }
    }

}

extension MainViewCoordinator {

    private func decorate() {
        let theme = ThemeManager.shared.currentTheme
        superview.backgroundColor = theme.mainViewBackgroundColor
        logoText.tintColor = theme.ddgTextTintColor
    }

}
