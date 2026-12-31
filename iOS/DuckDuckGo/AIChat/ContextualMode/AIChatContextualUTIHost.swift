//
//  AIChatContextualUTIHost.swift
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
import Combine
import PrivacyConfig
import UIKit
import os.log

/// Owns a `UnifiedToggleInputCoordinator` configured for the contextual chat surface.
@MainActor
final class AIChatContextualUTIHost: UnifiedToggleInputDelegate, AIChatContextualFloatingInputHosting {

    private let coordinator: UnifiedToggleInputCoordinator
    let chipViewModel: UnifiedToggleInputPageContextChipViewModel
    private let hasActiveChat: () -> Bool
    private let attachMoreTabsFeature: AIChatContextualAttachMoreTabsFeatureProviding
    private weak var contextualChatViewController: AIChatContextualWebViewController?
    private weak var currentUserScript: AIChatUserScript?
    private weak var pendingUserScriptToBind: AIChatUserScript?
    private var isBoundToUserScript = false
    private var hasDeliveredFirstPrompt = false
    private var tabMentionSuggestionsView: MultiTabMentionSuggestionsView?
    var onTabMentionVisibilityChanged: ((Bool) -> Void)?

    /// The input's bottom while it follows the keyboard, and the fixed pin that replaces it once frozen.
    private var keyboardBottomConstraint: NSLayoutConstraint?
    private var frozenBottomConstraint: NSLayoutConstraint?
    /// With Liquid Glass, what holds the resting input clear of the bottom edge while no keyboard is up.
    private var restingBottomConstraints: [NSLayoutConstraint] = []
    private let startsPreSubmit: Bool
    private var hasKeyboardAppeared = false
    private var isTransitioningSize = false
    /// Launch-time snapshot: re-reading the feature costs a privacy-config evaluation each time.
    private let usesFloatingInput: Bool
    private let usesLiquidGlass: Bool
    private var cancellables = Set<AnyCancellable>()
    private let duckAIWideEventInstrumentation: DuckAIWideEventInstrumentation
    private let duckAIWideEventFlowScope = DuckAIWideEventFlowScope.contextual(UUID())

    var onAttachRequested: (() -> Void)?
    var onRemoveRequested: (() -> Void)?
    /// The user accepted the offer to attach the page they navigated to.
    var onSuggestionAccepted: (() -> Void)?
    var onPromptSubmitted: (() -> Void)?
    /// Counted once per prompt: the user script echoes the first one back as a second delivery.
    var onPromptSent: (() -> Void)?
    /// Fires on every prompt delivery so the session state can mark context delivered and re-render the chip.
    var onPromptDelivered: (() -> Void)?
    var onDuckAIPromptSubmitted: ((AIChatEntryPointSource?) -> Void)?
    var onAIVoiceChatRequested: (() -> Void)?
    var onEditModeChange: ((Bool) -> Void)?
    var onFireRequested: (() -> Void)?

    var attachedTabContextsProvider: (() -> MultiTabAttachmentRequest?)?

    /// Raised by the input's microphone, which dictates into the field rather than opening voice chat.
    var onVoiceSearchRequested: (() -> Void)?

    /// A link inside a footer message (e.g. the attachment privacy disclosure's "Learn more").
    var onOpenInNewTabRequested: ((URL) -> Void)?

    var attachedContextURL: URL? {
        chipViewModel.attachedContext.flatMap { URL(string: $0.contextData.url) }
    }

    init(
        originatingURLPublisher: AnyPublisher<URL?, Never>,
        initialAttachedContext: AIChatPageContext?,
        initialAttachmentDeliveryState: PageContextAttachmentDeliveryState = .delivered,
        hasActiveChat: @escaping () -> Bool,
        isAutoAttachEnabled: @escaping () -> Bool,
        isCurrentPageAttachable: @escaping () -> Bool = { true },
        isFireTab: Bool,
        lastUsedModelProvider: DuckAiLastUsedModelProviding? = nil,
        unifiedToggleInputFeature: UnifiedToggleInputFeatureProviding = UnifiedToggleInputFeature(),
        floatingInputFeature: AIChatContextualFloatingInputFeatureProviding = AIChatContextualFloatingInputFeature(),
        attachMoreTabsFeature: AIChatContextualAttachMoreTabsFeatureProviding = AIChatContextualAttachMoreTabsFeature(),
        start: ContextualInputStart = .expandedOnExistingChat,
        usageLimitsStore: DuckAiUsageLimitsStore? = nil,
        userDefaultModelStorage: @escaping (_ isFireTab: Bool) -> DuckAiNativeStorageHandling? = { _ in nil },
        floatingUIManager: FloatingUIManaging = FloatingUIManager(isFloatingUIFeatureEnabled: false),
        tabAttachmentSource: MultiTabAttachmentSource? = nil,
        duckAIWideEventInstrumentation: DuckAIWideEventInstrumentation? = nil,
        isCurrentPageAttachInProgress: @escaping () -> Bool = { false },
        featureFlagger: FeatureFlagger
    ) {
        let isFloatingInputAvailable = floatingInputFeature.isAvailable
        self.hasActiveChat = hasActiveChat
        self.attachMoreTabsFeature = attachMoreTabsFeature
        self.startsPreSubmit = start.isPreSubmit
        self.usesFloatingInput = isFloatingInputAvailable
        if #available(iOS 26, *) {
            self.usesLiquidGlass = floatingUIManager.isDuckAIAndInputLiquidGlassEnabled
        } else {
            self.usesLiquidGlass = false
        }
        self.hasDeliveredFirstPrompt = !start.isPreSubmit
        let wideEventInstrumentation = duckAIWideEventInstrumentation ?? DefaultDuckAIWideEventInstrumentation(
            wideEvent: AppDependencyProvider.shared.wideEvent
        )
        self.duckAIWideEventInstrumentation = wideEventInstrumentation
        self.coordinator = UnifiedToggleInputCoordinator(
            host: .contextualChat,
            isToggleEnabled: false,
            isFireTab: isFireTab,
            lastUsedModelProvider: lastUsedModelProvider,
            duckAIWideEventInstrumentation: wideEventInstrumentation,
            duckAIWideEventFlowScope: duckAIWideEventFlowScope,
            contextualStart: start,
            attachmentPasteEnabled: unifiedToggleInputFeature.isAttachmentPasteEnabled,
            placesAttachmentsAboveInput: isFloatingInputAvailable,
            usageLimitsStore: usageLimitsStore,
            userDefaultModelStorage: userDefaultModelStorage,
            featureFlagger: featureFlagger,
            floatingUIManager: floatingUIManager
        )
        self.chipViewModel = UnifiedToggleInputPageContextChipViewModel(
            originatingURLPublisher: originatingURLPublisher,
            initialAttachedContext: initialAttachedContext,
            initialAttachmentDeliveryState: initialAttachmentDeliveryState,
            isAutoAttachEnabled: isAutoAttachEnabled
        )
        coordinator.delegate = self
        coordinator.onPageContextAttachRequested = { [weak chipViewModel] in
            chipViewModel?.tapToAttach()
        }
        coordinator.isPageContextAttachable = isCurrentPageAttachable
        coordinator.hasPendingPageContextProvider = { [weak chipViewModel] in
            chipViewModel?.pendingAttachedContextData != nil
        }
        coordinator.isCurrentPageSelected = { [weak chipViewModel] in
            chipViewModel?.pendingAttachedContextData != nil || isCurrentPageAttachInProgress()
        }
        coordinator.onPageContextRemoveRequested = { [weak chipViewModel] in
            chipViewModel?.tapToRemove()
        }
        coordinator.configureTabAttachments(source: tabAttachmentSource, feature: attachMoreTabsFeature, hasActiveChat: hasActiveChat)
        coordinator.onTabMentionSuggestionsChanged = { [weak self] in self?.showTabMentionSuggestions($0) }
        coordinator.didPressStopGeneratingButton
            .sink { [weak self] in self?.contextualChatViewController?.cancelPendingTabAttachmentPrompt() }
            .store(in: &cancellables)
        coordinator.viewController.bindPageContextChip(to: chipViewModel)
        chipViewModel.onAttachActionRequested = { [weak self] in
            self?.onAttachRequested?()
        }
        chipViewModel.onRemoveActionRequested = { [weak self] in
            self?.onRemoveRequested?()
            self?.refreshTabAttachmentMenuIfNeeded()
        }
        chipViewModel.onSuggestionAccepted = { [weak self] in
            self?.onSuggestionAccepted?()
        }

        Logger.contextualUTI.debug("UTIHost init — carryOver=\(initialAttachedContext != nil, privacy: .public) auto=\(isAutoAttachEnabled(), privacy: .public)")

        coordinator.intentPublisher
            .sink { [weak self] _ in
                self?.applyCurrentRenderState()
            }
            .store(in: &cancellables)

        NotificationCenter.default.publisher(for: UIResponder.keyboardWillHideNotification)
            .sink { [weak self] _ in
                self?.collapseForKeyboardDismissal()
            }
            .store(in: &cancellables)

        NotificationCenter.default.publisher(for: UIResponder.keyboardWillShowNotification)
            .sink { [weak self] _ in
                self?.hasKeyboardAppeared = true
            }
            .store(in: &cancellables)
    }

    /// A rotation or window resize hides the keyboard and shows it again at the new size, which is not the user
    /// dismissing it: resigning on that hide drops the keyboard mid-rotation.
    func willTransitionSize(with transitionCoordinator: UIViewControllerTransitionCoordinator) {
        isTransitioningSize = true
        transitionCoordinator.animate(alongsideTransition: nil) { [weak self] _ in
            self?.isTransitioningSize = false
        }
    }

    /// Only a keyboard that was really shown can be lost: a hardware keyboard hides on every keystroke.
    private func collapseForKeyboardDismissal() {
        guard hasKeyboardAppeared else { return }
        hasKeyboardAppeared = false
        // Backgrounding takes the keyboard too, and offscreen hosts were never above one.
        guard UIApplication.shared.applicationState == .active,
              !isTransitioningSize,
              !coordinator.isPresentingAttachmentModal,
              coordinator.isInputOnScreen,
              !coordinator.isContextualChatCollapsed else { return }
        deactivateInput()
    }

    /// Re-evaluates the attach button/menu for the current page (e.g. page-context attachability after navigation).
    func refreshPageContextAttachability() {
        coordinator.updateImageButtonVisibility()
    }

    func refreshTabAttachmentMenuIfNeeded() {
        guard case .available = attachMoreTabsFeature.state else { return }
        coordinator.updateImageButtonVisibility()
    }

    func setAttachedContext(_ context: AIChatPageContext, deliveryState: PageContextAttachmentDeliveryState = .pendingSubmit) {
        chipViewModel.setAttached(context, deliveryState: deliveryState)
        refreshTabAttachmentMenuIfNeeded()
    }

    func clearAttachedContext() {
        chipViewModel.clearAttached()
        refreshTabAttachmentMenuIfNeeded()
    }

    func setSuggestedContext(_ context: AIChatPageContext) {
        chipViewModel.setSuggested(context)
    }

    func clearSuggestedContext() {
        chipViewModel.clearSuggested()
    }

    /// One chip per attached selection, alongside the page-context chip. An empty list removes them all.
    func setSelectionChips(_ items: [(id: String, title: String, favicon: UIImage?)], onRemove: @escaping (String) -> Void) {
        coordinator.viewController.setSelectionContextChips(items, onRemove: onRemove)
    }

    /// Uploads and explicit tab attachments currently in the input; the current-page chip is counted by the session.
    var attachmentCount: Int {
        coordinator.attachmentCount
    }

    var singleImageAttachmentID: UUID? {
        coordinator.singleImageAttachmentID
    }

    var hasImageDraft: Bool {
        coordinator.isLoadingLongPressImage || coordinator.viewController.currentAttachments.contains(where: \.isImage)
    }

    var canEditAttachedImage: Bool {
        coordinator.canEditAttachedImage
    }

    var onModelsUpdated: (() -> Void)? {
        get { coordinator.onModelsUpdated }
        set { coordinator.onModelsUpdated = newValue }
    }

    var hasAttachedTabs: Bool {
        coordinator.hasAttachedTabs
    }

    var activeConversationSupportsImageUpload: Bool {
        coordinator.activeConversationSupportsImageUpload
    }

    func prepareLongPressImage(load: @escaping @MainActor (AIChatAttachmentFileLimits?) async -> UIImage?) {
        coordinator.prepareLongPressImage(load: load)
    }

    /// Fires when the input's attachments change.
    var onAttachmentsChanged: (() -> Void)? {
        get { coordinator.onAttachmentsChanged }
        set { coordinator.onAttachmentsChanged = newValue }
    }

    func presentRejectionBanner(_ message: String) {
        coordinator.presentRejectionBanner(message)
    }

    func clearRejectionBanner() {
        coordinator.clearRejectionBanner()
    }

    /// Footer errors only; a no-op while the flag is off.
    func showPageReadError(_ failure: PageContextAttachFailure) {
        coordinator.showPageReadError(failure)
    }

    /// Footer errors only; a no-op while the flag is off.
    func setPageTooLargeErrorShown(_ shown: Bool) {
        coordinator.setPageTooLargeErrorShown(shown)
    }

    var attachmentErrorMessage: String? {
        coordinator.attachmentErrorMessage
    }

    private func takeTabAttachmentRequest() -> MultiTabAttachmentRequest? {
        if let attachedTabContextsProvider {
            return MultiTabAttachmentContext(feature: attachMoreTabsFeature).makeRequest(using: attachedTabContextsProvider)
        }
        return coordinator.takeTabAttachmentRequest()
    }

    /// Routes UTI-submitted prompts through the contextual chat's JS message channel (same as the FE).
    /// Also wires the user script's page-context provider so every prompt payload carries whatever
    /// the chip says is currently attached — no duplicate state, single source of truth.
    func bindToUserScript(_ userScript: AIChatUserScript) {
        Logger.contextualUTI.info("Binding coordinator to AIChatUserScript")
        currentUserScript = userScript
        userScript.attachedPageContextProvider = { [weak self] in
            self?.chipViewModel.pendingAttachedContextData
        }
        userScript.attachedTabContextsProvider = { [weak self] in
            guard let self else { return nil }
            return self.takeTabAttachmentRequest()
        }
        userScript.onPromptSubmitted = { [weak self] in
            self?.handlePromptSubmittedFromUserScript()
        }

        if startsPreSubmit, !hasDeliveredFirstPrompt {
            pendingUserScriptToBind = userScript
            return
        }

        bindCoordinator(to: userScript)
    }

    func observeChatUpdates(_ publisher: AnyPublisher<String, Never>) {
        coordinator.observeChatUpdates(publisher)
    }

    var textChangePublisher: AnyPublisher<String, Never> {
        coordinator.textChangePublisher
    }

    /// Called when a prompt carrying page context is delivered; routes to the session state via `onPromptDelivered`.
    func notifyPromptDelivered() {
        onPromptDelivered?()
    }

    func setContextualChatViewController(_ contextualChatViewController: AIChatContextualWebViewController) {
        self.contextualChatViewController = contextualChatViewController
    }

    func installInWebView(_ contextualChatViewController: AIChatContextualWebViewController) {
        setContextualChatViewController(contextualChatViewController)
        coordinator.attachmentPresentingViewController = contextualChatViewController

        let viewController = coordinator.viewController
        guard viewController.parent !== contextualChatViewController else {
            return
        }

        UIView.performWithoutAnimation {
            contextualChatViewController.addChild(viewController)
            contextualChatViewController.view.addSubview(viewController.view)
            viewController.view.translatesAutoresizingMaskIntoConstraints = false
            NSLayoutConstraint.activate([
                viewController.view.leadingAnchor.constraint(equalTo: contextualChatViewController.view.leadingAnchor),
                viewController.view.trailingAnchor.constraint(equalTo: contextualChatViewController.view.trailingAnchor),
                keyboardBottomPin(in: contextualChatViewController.view),
            ])
            if usesLiquidGlass {
                contextualChatViewController.setFloatingInputView(viewController.view)
            } else {
                contextualChatViewController.anchorWebViewBottom(to: viewController.view.topAnchor)
            }
            viewController.didMove(toParent: contextualChatViewController)
            applyHostedExpansion(activatesInput: true)
            applyCurrentRenderState()
            contextualChatViewController.view.layoutIfNeeded()
        }
        Logger.contextualUTI.info("Installed at bottom of contextual web chat")
    }

    @discardableResult
    func mount(in parent: UIViewController) -> UIView {
        coordinator.attachmentPresentingViewController = parent
        // Accessories belong to the surface that set them; a new mount starts with none.
        coordinator.setContextualCollapsedAccessories([], animated: false)

        let viewController = coordinator.viewController
        guard viewController.parent !== parent else {
            return viewController.view
        }

        // A dismissal animating out may still hold the input, and a child can only have one parent.
        detachInput()

        // Install + lay out without animation. Otherwise the half-sheet's slide-up animation
        // captures the UTI's first layout pass and interpolates from a zero-frame at (0,0),
        // making the bar fly in from the top-left.
        UIView.performWithoutAnimation {
            parent.addChild(viewController)
            parent.view.addSubview(viewController.view)
            viewController.view.translatesAutoresizingMaskIntoConstraints = false
            let bottom: NSLayoutConstraint
            if #available(iOS 16.0, *) {
                bottom = keyboardBottomPin(in: parent.view)
            } else {
                // iOS 15 never drives the keyboard guide, so Auto Layout moves the guide to the input
                // instead of the input to the keyboard. Pin to the bottom and follow the keyboard by hand.
                bottom = viewController.view.bottomAnchor.constraint(equalTo: parent.view.bottomAnchor)
                followKeyboardManually(parent: parent, pin: bottom)
            }
            keyboardBottomConstraint = bottom
            NSLayoutConstraint.activate([
                viewController.view.leadingAnchor.constraint(equalTo: parent.view.leadingAnchor),
                viewController.view.trailingAnchor.constraint(equalTo: parent.view.trailingAnchor),
                bottom,
            ])
            viewController.didMove(toParent: parent)
            applyHostedExpansion(activatesInput: false)
            applyCurrentRenderState()
            parent.view.layoutIfNeeded()
        }
        Logger.contextualUTI.info("Mounted above the keyboard")
        return viewController.view
    }

    /// The input's bottom on the keyboard. With Liquid Glass the input also nests into the display corners while no
    /// keyboard is up, at the floating browser toolbar's gaps; with the keyboard up it sits exactly where it did.
    private func keyboardBottomPin(in parentView: UIView) -> NSLayoutConstraint {
        let viewController = coordinator.viewController
        let inputView: UIView = viewController.view
        guard #available(iOS 26, *), usesLiquidGlass else {
            return inputView.bottomAnchor.constraint(equalTo: parentView.keyboardLayoutGuide.topAnchor)
        }
        // A hidden keyboard then leaves the guide at the bottom edge, so it no longer holds the input at the safe area.
        parentView.keyboardLayoutGuide.usesBottomSafeArea = false
        let aboveKeyboard = inputView.bottomAnchor.constraint(lessThanOrEqualTo: parentView.keyboardLayoutGuide.topAnchor)
        let clearOfEdge = inputView.bottomAnchor.constraint(lessThanOrEqualTo: parentView.bottomAnchor)
        let asLowAsAllowed = inputView.bottomAnchor.constraint(equalTo: parentView.bottomAnchor)
        asLowAsAllowed.priority = .defaultLow
        restingBottomConstraints.forEach { $0.isActive = false }
        restingBottomConstraints = [clearOfEdge, asLowAsAllowed]
        NSLayoutConstraint.activate(restingBottomConstraints)
        viewController.concentricBottomConstraint = clearOfEdge
        viewController.concentricHost = parentView
        return aboveKeyboard
    }

    private var legacyKeyboardPinCancellables = Set<AnyCancellable>()

    /// Keeps `pin` at the keyboard's overlap with `parent`, animated on the keyboard's own curve.
    private func followKeyboardManually(parent: UIViewController, pin: NSLayoutConstraint) {
        legacyKeyboardPinCancellables.removeAll()
        let update: (Notification) -> Void = { [weak parent] notification in
            // A freeze or a detach replaces this pin, and laying out the old one mid-dismissal fights the slide.
            guard pin.isActive, let parentView = parent?.viewIfLoaded else { return }
            let end = (notification.userInfo?[UIResponder.keyboardFrameEndUserInfoKey] as? NSValue)?.cgRectValue ?? .zero
            let overlap = max(0, parentView.bounds.maxY - parentView.convert(end, from: nil).minY)
            pin.constant = -overlap
            let duration = notification.userInfo?[UIResponder.keyboardAnimationDurationUserInfoKey] as? Double ?? 0
            UIView.animate(withDuration: duration) { parentView.layoutIfNeeded() }
        }
        for name in [UIResponder.keyboardWillShowNotification,
                     UIResponder.keyboardWillChangeFrameNotification,
                     UIResponder.keyboardWillHideNotification] {
            NotificationCenter.default.publisher(for: name)
                .sink(receiveValue: update)
                .store(in: &legacyKeyboardPinCancellables)
        }
    }

    /// Mounting must not decide focus: the surface that opened this UTI already did.
    private func applyHostedExpansion(activatesInput: Bool) {
        if coordinator.isContextualChatCollapsed {
            coordinator.showCollapsed()
        } else {
            coordinator.showExpanded(activatesInput: activatesInput)
        }
    }

    /// Edges of the visible input card, for aligning content sitting around the bar.
    var inputCardTopAnchor: NSLayoutYAxisAnchor { coordinator.viewController.inputCardTopAnchor }
    var inputCardLeadingAnchor: NSLayoutXAxisAnchor { coordinator.viewController.inputCardLeadingAnchor }
    var inputCardTrailingAnchor: NSLayoutXAxisAnchor { coordinator.viewController.inputCardTrailingAnchor }

    /// Pins the input where it currently sits, so a keyboard that moves or changes height afterwards cannot
    /// drag it. For a surface animating itself out: its own motion is then the only thing moving it.
    func freezeInputPosition() {
        let view = coordinator.viewController.view
        guard let parentView = view?.superview,
              let view,
              keyboardBottomConstraint?.isActive == true else { return }

        // From `center` and `bounds` rather than `frame`, which carries any transform the animation applies.
        let restingBottom = view.center.y + view.bounds.height / 2
        keyboardBottomConstraint?.isActive = false
        NSLayoutConstraint.deactivate(restingBottomConstraints)
        let frozen = view.bottomAnchor.constraint(equalTo: parentView.bottomAnchor,
                                                 constant: restingBottom - parentView.bounds.maxY)
        frozen.isActive = true
        frozenBottomConstraint = frozen
    }

    /// Surfaces borrow this one input from each other, so having mounted it is no guarantee of holding it.
    func isMounted(in parent: UIViewController) -> Bool {
        coordinator.viewController.parent === parent
    }

    /// Detaches the input so it can be mounted elsewhere, but only if `parent` still holds it: a surface
    /// animating out finishes after the next one may already have mounted it.
    func unmount(from parent: UIViewController) {
        guard isMounted(in: parent) else { return }
        detachInput()
    }

    private func detachInput() {
        coordinator.dismissTabMentions()
        // Ahead of the mounted check, so a surface that lost its parent some other way still leaves these
        // behind. Rebuilt by the next mount, against whatever parent that is.
        legacyKeyboardPinCancellables.removeAll()
        frozenBottomConstraint?.isActive = false
        frozenBottomConstraint = nil
        keyboardBottomConstraint = nil
        NSLayoutConstraint.deactivate(restingBottomConstraints)
        restingBottomConstraints = []
        coordinator.viewController.concentricBottomConstraint = nil
        coordinator.viewController.concentricHost = nil

        let viewController = coordinator.viewController
        guard viewController.parent != nil else { return }
        // Handed back clean: this view is reused across mounts, and a slide leaves a transform on it.
        viewController.view.transform = .identity
        viewController.willMove(toParent: nil)
        viewController.view.removeFromSuperview()
        viewController.removeFromParent()
    }

    func beginPresentation() {
        coordinator.beginContextualInputPresentation()
    }

    func endPresentation(preservingPendingImageDraft: Bool = false) {
        coordinator.endContextualInputPresentation(preservingPendingImageDraft: preservingPendingImageDraft)
    }

    func cancelLongPressImagePreparation() {
        coordinator.cancelContextualLongPressImagePreparation()
    }

    /// Without the floating input, the sheet's input never collapses to the pill.
    var collapsesToPill: Bool { usesFloatingInput }

    /// Shows Fire beside the collapsed pill.
    func setFireAccessoryVisible(_ visible: Bool) {
        coordinator.setContextualCollapsedAccessories(visible ? .fire : [])
    }

    func activateInput() {
        coordinator.showExpanded()
    }

    /// Collapses to the plain pill, dropping first responder; without that pill, only resigns.
    func deactivateInput() {
        coordinator.dismissTabMentions()
        guard usesFloatingInput else {
            coordinator.viewController.deactivateInput()
            return
        }
        coordinator.showCollapsed()
    }

    var isInputFirstResponder: Bool {
        coordinator.viewController.isInputFirstResponder
    }

    private func showTabMentionSuggestions(_ suggestions: [MultiTabMentionController.Suggestion]?) {
        guard let suggestions, let parent = coordinator.viewController.parent else {
            guard tabMentionSuggestionsView != nil else { return }
            tabMentionSuggestionsView?.dismiss()
            tabMentionSuggestionsView = nil
            onTabMentionVisibilityChanged?(false)
            return
        }

        if tabMentionSuggestionsView == nil {
            tabMentionSuggestionsView = makeTabMentionSuggestionsView(in: parent)
            onTabMentionVisibilityChanged?(true)
        }
        tabMentionSuggestionsView?.configure(with: suggestions)
    }

    private func makeTabMentionSuggestionsView(in parent: UIViewController) -> MultiTabMentionSuggestionsView {
        let suggestionsView = MultiTabMentionSuggestionsView(showsGlassShadow: parent is AIChatContextualSheetViewController)
        suggestionsView.overrideUserInterfaceStyle = coordinator.viewController.handler.isFireTab ? .dark : .unspecified
        suggestionsView.onSelect = { [weak self] in self?.coordinator.selectTabMention($0) }
        suggestionsView.onDismiss = { [weak self] in self?.coordinator.dismissTabMentions() }
        parent.view.insertSubview(suggestionsView, belowSubview: coordinator.viewController.view)

        let topAnchor: NSLayoutYAxisAnchor
        if let sheet = parent as? AIChatContextualSheetViewController {
            topAnchor = sheet.inputSuggestionsTopAnchor
        } else if let browser = parent.parent as? MainViewController,
                  browser.viewCoordinator.addressBarPosition == .top {
            topAnchor = browser.viewCoordinator.navigationBarContainer.bottomAnchor
        } else {
            topAnchor = parent.view.safeAreaLayoutGuide.topAnchor
        }
        NSLayoutConstraint.activate([
            suggestionsView.leadingAnchor.constraint(equalTo: inputCardLeadingAnchor),
            suggestionsView.trailingAnchor.constraint(equalTo: inputCardTrailingAnchor),
            suggestionsView.bottomAnchor.constraint(equalTo: inputCardTopAnchor, constant: -8),
            suggestionsView.topAnchor.constraint(greaterThanOrEqualTo: topAnchor, constant: 8),
            suggestionsView.topAnchor.constraint(greaterThanOrEqualTo: parent.view.safeAreaLayoutGuide.topAnchor, constant: 8),
        ])
        return suggestionsView
    }

    var isInputCollapsed: Bool {
        coordinator.isContextualChatCollapsed
    }

    /// A finished transcript belongs in the input, focused so the user can edit or send it.
    func applyDictatedQuery(_ query: String) {
        setText(query)
        activateInput()
    }

    func setVoiceSearchAvailable(_ available: Bool) {
        coordinator.updateVoiceSearchAvailability(available)
    }

    /// Drops a dictated query into the field for the user to review before sending.
    func setText(_ text: String) {
        coordinator.setText(text)
    }

    func endEditMode() {
        coordinator.endEditMode()
    }

    func submitQuickActionPrompt(_ prompt: String) {
        coordinator.submitProgrammatic(text: prompt)
    }

    func prepareImageEdit(attachmentID: UUID) {
        coordinator.prepareImageEdit(attachmentID: attachmentID)
    }

    func submitSuggestedPrompt(_ prompt: String) {
        coordinator.submitProgrammatic(text: prompt, trigger: .suggestedPrompt)
    }

    func discardTabAttachments() {
        coordinator.discardTabAttachments()
        contextualChatViewController?.cancelPendingTabAttachmentPrompt()
    }

    func prepareForNewChat() {
        contextualChatViewController?.cancelPendingTabAttachmentPrompt()

        // Back on the start state, so the next prompt is a first prompt again and reports itself.
        hasDeliveredFirstPrompt = false
        clearAttachedContext()
        currentUserScript?.isAIChatPromoVisible = nil
        currentUserScript?.aiChatStatusOnPage = nil
        if startsPreSubmit, let currentUserScript {
            coordinator.unbind()
            isBoundToUserScript = false
            pendingUserScriptToBind = currentUserScript
        }
        coordinator.startNewChat()
        coordinator.showExpanded(activatesInput: false)
        applyCurrentRenderState()
    }

    private func applyCurrentRenderState() {
        coordinator.viewController.apply(coordinator.computeRenderState().viewConfig, animated: false)
        contextualChatViewController?.view.layoutIfNeeded()
    }

    private func bindCoordinator(to userScript: AIChatUserScript) {
        isBoundToUserScript = true
        let chatID = userScript.webView?.url?.duckAIChatID
        coordinator.bindToTab(userScript, hasExistingChat: hasActiveChat() || chatID != nil)
        if let chatID {
            coordinator.restoreLastUsedModel(forChatID: chatID)
        }
    }

    private func commitDeferredBindIfNeeded() {
        guard !isBoundToUserScript, let pendingUserScriptToBind else { return }
        self.pendingUserScriptToBind = nil
        bindCoordinator(to: pendingUserScriptToBind)
    }

    private func handlePromptSubmittedFromUserScript() {
        reportFirstPromptSubmission()
        onPromptDelivered?()
    }

    /// True for the first report only: the input and the frontend both report the same submission.
    private func claimFirstPromptSubmission() -> Bool {
        guard !hasDeliveredFirstPrompt else { return false }
        hasDeliveredFirstPrompt = true
        return true
    }

    private func reportFirstPromptSubmission() {
        guard claimFirstPromptSubmission() else { return }
        onPromptSubmitted?()
        commitDeferredBindIfNeeded()
    }

    func unifiedToggleInputDidSubmitPromptToBoundChat() {
        onPromptSent?()
        reportFirstPromptSubmission()
    }

    func unifiedToggleInputDidSubmitDuckAIPrompt(origin: AIChatEntryPointSource?) {
        onDuckAIPromptSubmitted?(origin)
    }

    func unifiedToggleInputDidSubmitPrompt(_ prompt: String,
                                           modelId: String?,
                                           tools: [AIChatRAGTool]?,
                                           reasoningEffort: AIChatReasoningEffort?,
                                           attachments: AIChatPromptAttachments,
                                           termsAccepted: Bool) {
        onPromptSent?()
        guard claimFirstPromptSubmission() else { return }
        onPromptSubmitted?()
        contextualChatViewController?.submitPrompt(prompt,
                                                   attachments: attachments,
                                                   modelId: modelId,
                                                   tools: tools,
                                                   pageContext: chipViewModel.pendingAttachedContextData,
                                                   reasoningEffort: reasoningEffort,
                                                   tabAttachmentRequest: takeTabAttachmentRequest(),
                                                   termsAccepted: termsAccepted)
        commitDeferredBindIfNeeded()
        onPromptDelivered?()
    }

    func unifiedToggleInputDidSubmitQuery(_ query: String) {}
    func unifiedToggleInputDidRequestVoiceSearch() {
        onVoiceSearchRequested?()
    }
    func unifiedToggleInputDidRequestAIVoiceChat() {
        onAIVoiceChatRequested?()
    }
    func unifiedToggleInputDidRequestAIChat(prefilledText: String) {}
    func unifiedToggleInputDidChangeHeight() {}
    func unifiedToggleInputDidCommitMode(_ mode: TextEntryMode) {}
    func unifiedToggleInputDidRequestFire() {
        onFireRequested?()
    }
    func unifiedToggleInputDidRequestAppMenu() {}
    func unifiedToggleInputDidRequestAppMenuLongPress() {}
    func unifiedToggleInputDidChangeEditMode(_ isEditing: Bool) {
        onEditModeChange?(isEditing)
    }

    func unifiedToggleInputDidRequestOpenInNewTab(_ url: URL) {
        onOpenInNewTabRequested?(url)
    }
}

// MARK: - Duck.ai Wide Event

extension AIChatContextualUTIHost: ContextualDuckAIPromptFlowReporting {

    /// Unified Input receives chat status through its own user-script binding.
    func chatStatusChanged(_ status: AIChatStatusValue) {}

    func sheetDismissed() {
        duckAIWideEventInstrumentation.sheetDismissedDuringGeneration(scope: duckAIWideEventFlowScope)
    }

    func promptDeliveryUpdated(wasQueued: Bool?, didSendBridgeMessage: Bool?) {
        duckAIWideEventInstrumentation.promptDeliveryUpdated(scope: duckAIWideEventFlowScope, wasQueued: wasQueued, didSendBridgeMessage: didSendBridgeMessage)
    }

    func frontendSubmissionAcknowledged() {
        duckAIWideEventInstrumentation.frontendSubmissionAcknowledged(scope: duckAIWideEventFlowScope)
    }

    func pageLoadFailed(error: Error) {
        duckAIWideEventInstrumentation.pageLoadFailed(scope: duckAIWideEventFlowScope, error: error)
    }

    /// Called when the contextual sheet's native input submits the initial prompt of a chat,
    /// which bypasses the UTI. Routes the wide-event start through the shared UTI coordinator
    /// so the in-flight flow receives the JS status updates that follow.
    func initialNativePromptSubmitted(hasPageContext: Bool) {
        coordinator.recordExternalPromptSubmitted(
            entryPoint: .contextualChat,
            inputMode: .keyboard,
            isFirstPrompt: true,
            hasPageContext: hasPageContext
        )
    }
}
