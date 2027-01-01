//
//  MainViewController+NewTabPageInput.swift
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
import UIKit

extension MainViewController {

    var newTabPageInputPresentation: NewTabPageInputPresentation {
        let hasInlineInput = newTabPageViewController?.hasInlineSearchInput == true
        return NewTabPageInputPresentation.resolve(
            hasInlineInput: hasInlineInput,
            usesUnifiedInput: unifiedToggleInputCoordinator != nil && !isIPadFullTabChatInput,
            isLegacyInputEditing: hasInlineInput && viewCoordinator.omniBar.isTextFieldEditing,
            isUnifiedInputEditing: unifiedToggleInputCoordinator?.isOmnibarSession == true,
            isHandingOff: isAddressBarHandOffInProgress || isPerformingOnboardingInputHandoff,
            isDismissing: viewCoordinator.isInlineInputDismissInProgress,
            isPresentingOnboardingDialog: newTabPageViewController?.isPresentingOnboardingDialog == true)
    }

    func newTabPageDidChangeOnboardingPresentation(_ controller: any NewTabPage) {
        guard controller === newTabPageViewController else { return }
        updateAddressBarSuppressionForNewTabPage()
        controller.refreshContextualOnboardingDialogLayout()
    }

    /// Dismisses the onboarding dialog and activates inline input without the resting-to-focused animation.
    func performOnboardingInputHandoff(for page: any NewTabPage,
                                       dismissDialog: () -> Void,
                                       activateInput: () -> Void) -> Bool {
        guard page === newTabPageViewController,
              page.parent === self,
              page.hasInlineSearchInput,
              let coordinator = unifiedToggleInputCoordinator,
              !coordinator.isOmnibarSession,
              currentTab?.isAITab != true else { return false }

        // Keep editing chrome selected while dismissal restores the modules so they cannot flash before focus.
        let wasPerformingHandoff = isPerformingOnboardingInputHandoff
        isPerformingOnboardingInputHandoff = true
        defer {
            isPerformingOnboardingInputHandoff = wasPerformingHandoff
            updateAddressBarSuppressionForNewTabPage()
        }
        dismissDialog()
        activateInput()
        return true
    }

    func updateAddressBarSuppressionForNewTabPage() {
        let presentation = newTabPageInputPresentation
        // Update even when chrome is unchanged: the shared controller may now belong to another tab.
        updateUnifiedInputContentPresentation(presentation: presentation, isOnAITab: currentTab?.isAITab == true)
        let previousPresentation = viewCoordinator.newTabPageInputPresentation
        guard previousPresentation != presentation else { return }
        let transitionSource = newTabPageViewController as? NewTabPageInputTransitionSource
        if !presentation.hidesNavigationContainer {
            // Capture the scrolled resting layout before chrome changes the page's viewport.
            transitionSource?.setSearchInputEditing(true)
        }
        viewCoordinator.setNewTabPageInputPresentation(presentation)
        adjustNewTabPageSafeAreaInsets(for: appSettings.currentAddressBarPosition)
        if presentation.hidesNavigationContainer {
            // The first page has no editing scroll position to restore. Let UIKit lay it out with the window.
            if !isLoadingInitialView || previousPresentation != .browser {
                view.layoutIfNeeded()
            }
            transitionSource?.setSearchInputEditing(false)
        }
    }

    func revealAddressBarForEditing() {
        guard viewCoordinator.newTabPageInputPresentation.hidesNavigationContainer else { return }
        // Apply the resting page's top anchor before autofocus measures the input in window coordinates.
        if isLoadingInitialView {
            view.layoutIfNeeded()
        }
        isAddressBarHandOffInProgress = true
        updateAddressBarSuppressionForNewTabPage()
        view.layoutIfNeeded()
    }

    func finishNewTabPageInputHandoff() {
        guard isAddressBarHandOffInProgress else { return }
        isAddressBarHandOffInProgress = false
        updateAddressBarSuppressionForNewTabPage()
    }

    func adjustNewTabPageSafeAreaInsets(for addressBarPosition: AddressBarPosition) {
        let bottomInset = newTabPageBottomAdditionalSafeAreaInset(for: addressBarPosition)
        switch addressBarPosition {
        case .top:
            (newTabPageViewController as? NewTabPageViewController)?.setScrollContentBottomInset(0)
            // Reserve space for visible floating chrome while allowing content to scroll behind it.
            let topInset = isFloatingTopContentBehindBar && viewCoordinator.newTabPageInputPresentation.reservesAddressBarSpace
                ? viewCoordinator.omniBar.barView.expectedHeight * currentBarsVisibility
                : 0
            newTabPageViewController?.additionalSafeAreaInsets = .init(top: topInset, left: 0, bottom: bottomInset, right: 0)
        case .bottom:
            newTabPageViewController?.additionalSafeAreaInsets = .init(top: 0, left: 0, bottom: bottomInset, right: 0)
        }
    }

    func newTabPageBottomAdditionalSafeAreaInset(for addressBarPosition: AddressBarPosition) -> CGFloat {
        FloatingUILayoutPolicy.newTabPageBottomAdditionalSafeAreaInset(
            isFloatingUIEnabled: isFloatingUIEnabled,
            addressBarPosition: addressBarPosition,
            floatingBottomObscuredHeight: floatingWebViewBottomObscuredHeight(for: 1),
            safeAreaBottom: view.safeAreaInsets.bottom,
            omnibarHeight: viewCoordinator.omniBar.barView.expectedHeight,
            reservesAddressBarSpace: viewCoordinator.newTabPageInputPresentation.reservesAddressBarSpace
        )
    }

    /// Scales the floating-top NTP content inset with chrome visibility so it collapses to zero in
    /// lock-step as the bar hides, matching the web view's underflow behaviour. No-op outside
    /// floating top mode.
    func updateFloatingTopNewTabPageInset(for barsVisibilityPercent: CGFloat) {
        guard isFloatingTopContentBehindBar, viewCoordinator.newTabPageInputPresentation.reservesAddressBarSpace else { return }
        newTabPageViewController?.additionalSafeAreaInsets.top = viewCoordinator.omniBar.barView.expectedHeight * barsVisibilityPercent
    }

    func newTabPageDidRequestSearch(_ controller: any NewTabPage, textEntryMode: TextEntryMode) {
        if textEntryMode == .aiChat, !aiChatSettings.isAIChatSearchInputUserSettingsEnabled {
            // Unified input locks to search when the toggle is disabled.
            recordNewTabPageSessionAction(.tapDuckaiButton)
            openAIChatFromAddressBar(prefilledText: nil)
            return
        }
        // beginEditing treats focus as programmatic, so record the originating tap here.
        onExperimentalAddressBarTapped()
        revealAddressBarForEditing()
        defer { finishNewTabPageInputHandoff() }
        // The inline field must not depend on the hidden legacy text field becoming first responder.
        if controller.hasInlineSearchInput,
           activateFromOmnibarIfNeeded(currentText: nil, tapped: false, textEntryMode: textEntryMode,
                                      isRequestValid: { true }, onFocus: nil) == .intercept {
            return
        }
        viewCoordinator.omniBar.beginEditing(animated: true, forTextEntryMode: textEntryMode)
    }
}

extension MainViewController {

    var redesignedNewTabPage: RedesignedNewTabPageViewController? {
        newTabPageViewController as? RedesignedNewTabPageViewController
    }

    var redesignedNewTabPageSlotIfHosted: NewTabPageInputSlotViewController? {
        guard let page = redesignedNewTabPage, page.parent === self else { return nil }
        return page.inputSlot
    }

    func refreshUnifiedToggleInputPlacement() {
        guard let coordinator = unifiedToggleInputCoordinator, !isIPadFullTabChatInput else { return }
        switch UnifiedToggleInputPlacement.resolve(slot: redesignedNewTabPageSlotIfHosted,
                                                   isSessionActive: coordinator.isActive,
                                                   restingSurface: coordinator.restingSurface) {
        case .keepCurrent:
            return
        case .newTabPage(let slot):
            parkUnifiedToggleInput(in: slot, coordinator: coordinator)
        case .chrome:
            placeUnifiedToggleInputInChrome()
        }
    }

    /// Moves the input back to the chrome. Runs strictly before focus, because moving a first responder resigns it.
    func placeUnifiedToggleInputInChrome() {
        placeUnifiedToggleInputInChrome(deferLayoutIfInPlace: isLoadingInitialView) { $0.unparkFromNewTabPage() }
    }

    /// Reparents for a session that is about to start, which applies its own pose, so the resting pose never shows.
    func placeUnifiedToggleInputInChromeForSession() {
        let leavesNewTabPageSlot = unifiedToggleInputCoordinator?.viewController.parent !== self
        placeUnifiedToggleInputInChrome { coordinator in
            coordinator.moveSurfaceToChrome()
            // Lay the card out at its own height: the bar's resting height would squeeze the footer for the session to regrow.
            self.viewCoordinator.constraints.navigationBarContainerHeight.constant = coordinator.editingHeight()
            if leavesNewTabPageSlot {
                // Already full size in the slot, so it must not grow again under the travel; from the bar it grows with the show.
                self.viewCoordinator.superview.layoutIfNeeded()
            }
        }
    }

    private func placeUnifiedToggleInputInChrome(deferLayoutIfInPlace: Bool = false,
                                                 unpark: (UnifiedToggleInputCoordinator) -> Void) {
        guard let coordinator = unifiedToggleInputCoordinator else { return }
        let inputViewController = coordinator.viewController
        // The first layout after the reparent can land inside a running animation, which would crossfade the toggle labels.
        UIView.performWithoutAnimation {
            let needsReparenting = inputViewController.parent !== self
            if needsReparenting {
                inputViewController.removeFromParentKeepingView()
                installUnifiedToggleInputViewController(inputViewController)
            }
            unpark(coordinator)
            if needsReparenting || !deferLayoutIfInPlace {
                viewCoordinator.unifiedToggleInputContainer.layoutIfNeeded()
            }
        }
    }

    func resizeParkedNewTabPageInputSlot() {
        guard unifiedToggleInputCoordinator?.isParkedOnNewTabPage == true else { return }
        resizeNewTabPageInputSlot()
    }

    func resizeNewTabPageInputSlotForReturn() {
        resizeNewTabPageInputSlot()?.view.layoutIfNeeded()
    }

    /// Returns true when focus on the parked input is refused and an omnibar session is started instead.
    func refuseRestingFocusAndActivate() -> Bool {
        guard unifiedToggleInputCoordinator?.isParkedOnNewTabPage == true else { return false }
        // Parking re-adds the text field to the window, and UIKit restores the focus it had there; only a tap starts a session.
        if !isParkingUnifiedToggleInput {
            scheduleRestingNewTabPageActivation()
        }
        return true
    }

    /// The single way a resting pick (tap, mode, attachment) starts a session.
    func scheduleRestingNewTabPageActivation() {
        // The resting card never edits in place: the session runs in the chrome. The text control must finish
        // refusing focus before the input is moved there, and a mode pick arrives inside the toggle's own
        // animation, where starting the travel would animate its starting pose too.
        DispatchQueue.main.async { [weak self] in
            self?.activateRestingNewTabPageInput()
        }
    }

    private func activateRestingNewTabPageInput() {
        guard let coordinator = unifiedToggleInputCoordinator, coordinator.isParkedOnNewTabPage,
              let page = newTabPageViewController else { return }
        newTabPageDidRequestSearch(page, textEntryMode: coordinator.inputMode)
    }

    private func parkUnifiedToggleInput(in slot: NewTabPageInputSlotViewController, coordinator: UnifiedToggleInputCoordinator) {
        let inputViewController = coordinator.viewController
        guard !(coordinator.isParkedOnNewTabPage && slot.parkedViewController === inputViewController) else { return }
        let mode = tabManager.currentTabsModel.currentTab.map { initialOmnibarToggleMode(for: $0) } ?? .search
        isParkingUnifiedToggleInput = true
        defer { isParkingUnifiedToggleInput = false }
        // The first layout after the reparent can land inside a running animation, which would slide the toggle labels in.
        UIView.performWithoutAnimation {
            coordinator.parkOnNewTabPage(inputMode: mode)
            slot.park(inputViewController)
            let page = resizeNewTabPageInputSlot()
            if !isLoadingInitialView {
                page?.view.layoutIfNeeded()
            }
        }
    }

    @discardableResult
    private func resizeNewTabPageInputSlot() -> RedesignedNewTabPageViewController? {
        guard let coordinator = unifiedToggleInputCoordinator,
              let page = redesignedNewTabPage,
              let slot = page.inputSlot else { return nil }
        slot.setHeight(restingFittingHeight(of: coordinator.viewController.view, in: slot))
        return page
    }

    private func restingFittingHeight(of inputView: UIView, in slot: NewTabPageInputSlotViewController) -> CGFloat {
        let slotWidth = slot.view.bounds.width
        let width = slotWidth > 0 ? slotWidth : view.bounds.width
        return inputView.systemLayoutSizeFitting(CGSize(width: width, height: UIView.layoutFittingCompressedSize.height),
                                                 withHorizontalFittingPriority: .required,
                                                 verticalFittingPriority: .fittingSizeLevel).height
    }
}

/// Where the UTI view controller is parented.
enum UnifiedToggleInputPlacement: Equatable {
    case chrome
    case newTabPage(NewTabPageInputSlotViewController)
    /// A return travel owns the card until it lands or is abandoned.
    case keepCurrent

    /// `slot` is non-nil only while the redesigned New Tab Page is hosted by the main view controller.
    static func resolve(slot: NewTabPageInputSlotViewController?,
                        isSessionActive: Bool,
                        restingSurface: UTIRestingSurface) -> UnifiedToggleInputPlacement {
        if isSessionActive, restingSurface == .returningToNewTabPage {
            return .keepCurrent
        }
        if !isSessionActive, let slot {
            return .newTabPage(slot)
        }
        return .chrome
    }
}

extension UIViewController {

    func detachFromParent() {
        willMove(toParent: nil)
        view.removeFromSuperview()
        removeFromParent()
    }

    /// The next parent's `addSubview` moves the view, so it never leaves the window and its running animations continue.
    func removeFromParentKeepingView() {
        willMove(toParent: nil)
        removeFromParent()
    }
}
