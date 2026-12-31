//
//  DefaultOmniBarViewController.swift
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

import AppExtensionTelemetry
import UIKit
import BrowserServicesKit
import Combine
import Common
import PrivacyDashboard
import AIChat
import AppTelemetry
import BrowserUtilities
import FeatureFlags_iOS
import PixelKit

final class DefaultOmniBarViewController: OmniBarViewController {

    var isSuggestionTrayVisible: Bool {
        omniDelegate?.isSuggestionTrayVisible() == true
    }

    private let isFloatingUIEnabled: Bool
    private lazy var attachMoreTabsFeature = AIChatContextualAttachMoreTabsFeature(featureFlagger: dependencies.featureFlagger)
    private lazy var omniBarView: DefaultOmniBarView = {
        return DefaultOmniBarView.create(
            isFloatingUIEnabled: isFloatingUIEnabled,
            usesCompactAttachmentLayout: attachMoreTabsFeature.usesCompactAttachmentLayout)
    }()
    private var isSuppressingKeyboardTransfer = false
    private let unboundIPadDraft = IPadOmnibarDraft()
    private lazy var iPadDraft = unboundIPadDraft
    private weak var iPadDraftTab: Tab?
    private var isBindingIPadDraft = false
    private let promptLimits = AIChatPromptLimits.current
    private var promptLengthGate: UTIPromptLengthGate?
    private var promptOverLimit: AIChatPromptLength?

    override var isExpandedPhone: Bool {
        didSet {
            omniBarView.isExpandedPhoneLayout = isExpandedPhone
        }
    }

    weak var unifiedToggleInputOmnibarActivating: UnifiedToggleInputOmnibarActivating?

    /// Manages shared text state for the iPad duck.ai ↔ search mode toggle.
    private let modeToggleTextModel: IPadModeToggleTextModeling = IPadModeToggleTextModel()
    private let featureDiscovery: FeatureDiscovery = DefaultFeatureDiscovery()
    private var modelPickerController: IPadOmnibarModelPickerController?
    private var isFireMode = false
    private var reasoningPickerController: IPadOmnibarReasoningPickerController?
    private var toolPickerController: IPadOmnibarToolPickerController?
    private var attachmentController: IPadOmnibarAttachmentController?
    private var tabMentionController: MultiTabMentionController?
    private(set) var isTabMentionListOpen = false
    private var usageWarningController: IPadOmnibarUsageWarningController?
    private var isUpdatedCreateImageEnabled = false
    private let termsOfServiceStore: DuckAiTermsOfServiceStore
    private lazy var termsOfServiceDisclaimer = DuckAiTermsOfServiceDisclaimer(
        feature: DuckAiNativeTermsOfServiceFeature(featureFlagger: dependencies.featureFlagger),
        store: termsOfServiceStore
    )
    private let inputOutcomeMeasurement: DuckAiInputOutcomeMeasurement

    private let attachmentPrivacyDisclosureOverride: AttachmentPrivacyDisclosure?
    private let attachmentPrivacyPixelFiring: PixelFiring?
    private lazy var attachmentPrivacyNotice = IPadAttachmentPrivacyNotice(
        attachmentKind: { [weak self] in
            self?.omniBarView.attachmentsStripView.attachments.lazy.compactMap { UTIAttachmentPrivacyKind(attachment: $0) }.first
        },
        isEnabled: { [weak self] in
            self?.selectedTextEntryMode == .aiChat && self?.dependencies.featureFlagger.isFeatureOn(.aiChatAttachmentPrivacyIPad) == true
        },
        disclosure: attachmentPrivacyDisclosureOverride ?? AttachmentPrivacyDisclosure(
            webKeySource: dependencies.duckAiNativeStorageHandler,
            isEnabled: { [weak self] in self?.dependencies.featureFlagger.isFeatureOn(.aiChatAttachmentPrivacyIPad) == true }
        )
    )

    override var iPadDuckAIControlValues: IPadDuckAIControlValues {
        IPadDuckAIControlValuesSnapshot(
            selectedModelId: modelPickerController?.currentModelId,
            selectedReasoningEffort: reasoningPickerController?.selectedReasoningEffort,
            selectedTools: toolPickerController?.selectedToolsForSubmission,
            selectedAttachments: attachmentController?.encodedAttachments ?? .none,
            attachmentsSelected: attachmentController?.pendingAttachments.hasAttachmentsSelected ?? false,
            userTier: modelPickerController?.modelStore.subscriptionState.userTier ?? .free
        )
    }

    init(dependencies: OmnibarDependencyProvider,
         isFloatingUIEnabled: Bool,
         termsOfServiceStore: DuckAiTermsOfServiceStore = DuckAiTermsOfServiceStore(),
         attachmentPrivacyDisclosure: AttachmentPrivacyDisclosure? = nil,
         attachmentPrivacyPixelFiring: PixelFiring? = PixelKit.shared,
         inputOutcomePixelFiring: UTIPixelFiring = .live) {
        self.isFloatingUIEnabled = isFloatingUIEnabled
        self.inputOutcomeMeasurement = DuckAiInputOutcomeMeasurement(pixelFiring: DuckAiInputOutcomePixelAdapter(firing: inputOutcomePixelFiring))
        self.termsOfServiceStore = termsOfServiceStore
        self.attachmentPrivacyDisclosureOverride = attachmentPrivacyDisclosure
        self.attachmentPrivacyPixelFiring = attachmentPrivacyPixelFiring
        super.init(dependencies: dependencies)
    }

    override func loadView() {
        view = omniBarView
    }

    // MARK: - Key Commands

    override var keyCommands: [UIKeyCommand]? {
        guard dependencies.aiChatAddressBarExperience.shouldShowModeToggle,
              omniBarView.textField.isFirstResponder || omniBarView.aiChatTextView.isFirstResponder else {
            return super.keyCommands
        }

        var commands = super.keyCommands ?? []
        let shiftEnter = UIKeyCommand(action: #selector(handleShiftEnter), input: "\r", modifierFlags: .shift)
        shiftEnter.wantsPriorityOverSystemBehavior = true
        commands.append(shiftEnter)

        if omniBarView.aiChatTextView.isFirstResponder {
            let hasHighlight = omniDelegate?.hasAIChatSuggestionsHighlight() ?? false
            let canEnterList = omniDelegate?.isAIChatSuggestionsNavigationAvailable() ?? false
            if hasHighlight || (canEnterList && omniBarView.aiChatTextView.isCaretOnLastLine) {
                commands.append(.prioritizedArrow(input: UIKeyCommand.inputDownArrow, action: #selector(handleAIChatArrowDown)))
            }
            if hasHighlight {
                commands.append(.prioritizedArrow(input: UIKeyCommand.inputUpArrow, action: #selector(handleAIChatArrowUp)))
            }
        }
        return commands
    }

    @objc private func handleAIChatArrowDown() {
        omniDelegate?.onAIChatSuggestionsMoveSelectionDown()
    }

    @objc private func handleAIChatArrowUp() {
        omniDelegate?.onAIChatSuggestionsMoveSelectionUp()
    }

    @objc private func handleShiftEnter() {
        if selectedTextEntryMode == .aiChat {
            omniBarView.aiChatTextView.insertText("\n")
        } else {
            selectTextEntryModeFromUser(.aiChat)
        }
    }

    @objc private func aiChatTextViewTapped() {
        omniDelegate?.onAIChatSuggestionsClearHighlight()
    }

    // MARK: - Initialization

    override func refreshFireMode(fireMode: Bool) {
        super.refreshFireMode(fireMode: fireMode)
        isFireMode = fireMode
        modelPickerController?.refreshFireMode(fireMode)
    }

    override func viewDidLoad() {
        super.viewDidLoad()

        omniBarView.duckAITextViewDelegate = self

        // A tap in the text view dismisses any keyboard suggestion highlight, even when the caret does not move
        // (so `textViewDidChangeSelection` would not fire) such as tapping an empty field.
        let highlightDismissTap = UITapGestureRecognizer(target: self, action: #selector(aiChatTextViewTapped))
        highlightDismissTap.cancelsTouchesInView = false
        highlightDismissTap.delegate = self
        omniBarView.aiChatTextView.addGestureRecognizer(highlightDismissTap)

        setUpModelPickerIfNeeded()
        omniBarView.attachmentsStripView.onAttachmentsChanged = { [weak self] in
            self?.handleAttachmentsChanged()
        }

        // The popover isn't anchored until the expansion is laid out, so there's no size change to report yet.
        omniBarView.onSearchAreaWillExpand = { [weak self] in
            self?.usageWarningController?.setActive(true)
            self?.applyFooterMessages(animated: false)
        }
        omniBarView.onSearchAreaExpandedStateChanged = { [weak self] isExpanded in
            guard let self else { return }
            // Ahead of the delegate, which anchors the suggestions popover below the card.
            if isExpanded {
                self.restoreIPadDraft()
                self.refreshFooterMessage(animated: true)
            } else {
                self.dismissTabMentions()
            }
            self.omniDelegate?.onOmniBarExpandedStateChanged(isExpanded: isExpanded)
            if !isExpanded {
                self.usageWarningController?.setActive(false)
                self.refreshFooterMessage(animated: false)
                self.toolPickerController?.clearModelSwitchNotice()
            }
            self.syncInputOutcomeMeasurement()
            self.handleModelPickerExpansionChanged(isExpanded: isExpanded)
        }
        omniBarView.onFooterLinkTapped = { [weak self] id, url in
            guard let self else { return }
            if id == .attachmentPrivacy {
                saveIPadDraftText()
                fireAttachmentPrivacyPixel(.learnMoreTapped)
            }
            omniDelegate?.onOmniBarFooterLinkTapped(url)
        }
        omniBarView.onFooterPrimaryTapped = { [weak self] id in
            self?.usageWarningController?.performPrimaryAction(id)
        }
        omniBarView.onFooterDismissTapped = { [weak self] id in
            self?.usageWarningController?.dismiss(id)
        }
        omniBarView.onFooterVisibilityChanged = { [weak self] ids in
            guard let self else { return }
            usageWarningController?.visibilityChanged(visible: ids)
            if ids.contains(.termsConsent) { inputOutcomeMeasurement.termsOfServiceDisclaimerBecameVisible() }
            if ids.contains(.attachmentPrivacy) {
                if attachmentPrivacyNotice.recordDisplay() {
                    fireAttachmentPrivacyPixel(.shown)
                } else if !attachmentPrivacyNotice.isPresented {
                    refreshFooterMessage(animated: false)
                }
            } else {
                attachmentPrivacyNotice.endDisplay()
            }
        }

        // Handle address bar position changes to set the shadow correctly
        NotificationCenter.default.addObserver(self,
                                               selector: #selector(addressBarPositionChanged),
                                               name: AppUserDefaults.Notifications.addressBarPositionChanged,
                                               object: nil)
        NotificationCenter.default.addObserver(self,
                                               selector: #selector(appDidEnterBackground),
                                               name: UIApplication.didEnterBackgroundNotification,
                                               object: nil)
        NotificationCenter.default.addObserver(self,
                                               selector: #selector(appWillEnterForeground),
                                               name: UIApplication.willEnterForegroundNotification,
                                               object: nil)
    }

    override func onAIChatSendPressed() {
        let text = omniBarView.aiChatTextView.text?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let hasAttachments = attachmentController?.hasAttachments ?? false
        // Voice only stands in for an empty prompt; pending attachments are a submittable input.
        if text.isEmpty && !hasAttachments {
            inputOutcomeMeasurement.record(.voiceStarted)
            omniDelegate?.onDuckAIVoiceModeRequested()
            return
        }
        submitIPadDuckAIText(from: omniBarView.aiChatTextView, sentWithAsk: true)
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        updateShadowAppearanceByApplyingLayerMask()
    }

    override func viewWillTransition(to size: CGSize, with coordinator: UIViewControllerTransitionCoordinator) {
        super.viewWillTransition(to: size, with: coordinator)

        /// Keep the inline duck.ai field first responder across the rotation
        guard omniBarView.aiChatTextView.isFirstResponder else { return }

        omniBarView.aiChatTextView.suppressResignFirstResponder = true
        coordinator.animate(alongsideTransition: nil) { [weak self] _ in
            self?.omniBarView.aiChatTextView.suppressResignFirstResponder = false
        }
    }

    // MARK: - Text Field Delegate Overrides

    override func textFieldShouldBeginEditing(_ textField: UITextField) -> Bool {
        if omniBarView.isSearchAreaExpanded {
            return false
        }

#if DEBUG || ALPHA
        BrowserPerformanceInterval.addressBar?.begin()
        BrowserPerformanceInterval.beginSearchTap()
#endif
        let activationDecision = unifiedToggleInputOmnibarActivating?.activateFromOmnibarIfNeeded(
            currentText: extractCurrentTextForEditing(textField),
            tapped: textFieldTapped,
            textEntryMode: textEntryMode,
            isRequestValid: { true },
            onFocus: nil)

        if activationDecision == .intercept {
            return false
        }

        if modeToggleTextModel.isTransitioning {
            return true
        }

        return super.textFieldShouldBeginEditing(textField)
    }

    override func textFieldDidBeginEditing(_ textField: UITextField) {
        if modeToggleTextModel.isTransitioning {
            handleIPadTextFieldDidBeginEditingDuringTransfer()
        } else {
            super.textFieldDidBeginEditing(textField)
        }

        omniBarView.layoutIfNeeded()
        UIViewPropertyAnimator.runningPropertyAnimator(withDuration: 0.2, delay: 0.0, options: [.curveEaseOut]) {
            self.omniBarView.isActiveState = true
            self.omniBarView.layoutIfNeeded()
        }
    }

    override func textFieldDidEndEditing(_ textField: UITextField) {
        guard !omniBarView.isSearchAreaExpanded else { return }

        super.textFieldDidEndEditing(textField)

        omniBarView.layoutIfNeeded()
        UIViewPropertyAnimator.runningPropertyAnimator(withDuration: 0.2, delay: 0.0, options: [.curveEaseOut]) {
            self.omniBarView.isActiveState = false
            self.omniBarView.layoutIfNeeded()
        }
    }

    private func extractCurrentTextForEditing(_ textField: UITextField) -> String? {
        guard let text = textField.text?.trimmingWhitespace(), !text.isEmpty else { return nil }
        if URL.addressBarURL(from: text) != nil,
           let url = omniDelegate?.didRequestCurrentURL() {
            return AddressDisplayHelper.addressForDisplay(url: url, showsFullURL: true).string
        }
        return text
    }

    // MARK: - Editing Lifecycle Overrides

    override func beginEditing(animated: Bool, forTextEntryMode textEntryMode: TextEntryMode?) {
        super.beginEditing(animated: animated, forTextEntryMode: textEntryMode)

        // iPhone: the Unified Toggle Input applies the requested mode.
        // iPad: switch the address bar's own Search/Duck.ai toggle, the same as a tap on it.
        guard let textEntryMode,
              dependencies.aiChatAddressBarExperience.shouldShowModeToggle,
              omniBarView.textField.isFirstResponder else { return }

        setSelectedTextEntryMode(textEntryMode)
    }

    func beginEditingAutomatically(animated: Bool = true,
                                   forTextEntryMode textEntryMode: TextEntryMode? = nil,
                                   isRequestValid: @escaping () -> Bool = { true },
                                   completion: @escaping (Bool) -> Void) {
        guard isRequestValid() else {
            completion(false)
            return
        }
        guard !isInputFirstResponder || textEntryMode != nil else {
            completion(true)
            return
        }
        if !omniBarView.isSearchAreaExpanded,
           unifiedToggleInputOmnibarActivating?.activateFromOmnibarIfNeeded(
            currentText: extractCurrentTextForEditing(omniBarView.textField),
            tapped: false,
            textEntryMode: textEntryMode,
            isRequestValid: isRequestValid,
            onFocus: completion) == .intercept {
            return
        }
        beginEditing(animated: animated, forTextEntryMode: textEntryMode)
        completion(isInputFirstResponder)
    }

    func beginEditingOnNewTabPageAppOpen(isRequestValid: @escaping () -> Bool,
                                         completion: @escaping (Bool) -> Void) {
        if unifiedToggleInputOmnibarActivating?.activateFromOmnibarOnAppOpenIfNeeded(
            currentText: extractCurrentTextForEditing(omniBarView.textField),
            isRequestValid: isRequestValid,
            completion: completion) == .intercept {
            return
        }
        guard isRequestValid() else {
            completion(false)
            return
        }
        super.beginEditing(animated: true, forTextEntryMode: nil)
        completion(isInputFirstResponder)
    }

    override func setSelectedTextEntryMode(_ mode: TextEntryMode) {
        guard dependencies.aiChatAddressBarExperience.shouldShowModeToggle else {
            super.setSelectedTextEntryMode(mode)
            return
        }

        handleIPadModeToggleTransition(to: mode)
        syncInputOutcomeMeasurement()
        promptLengthGate?.refresh()
    }

    override func endEditingInSearchMode() {
        guard dependencies.aiChatAddressBarExperience.shouldShowModeToggle else {
            super.endEditingInSearchMode()
            return
        }
        dismissIPadDuckAIMode()
    }

    override func endEditing() {
        saveIPadDraftText()
        if omniBarView.isSearchAreaExpanded {
            omniBarView.aiChatTextView.resignFirstResponder()
        }
        super.endEditing()
    }

    override func bindIPadDraft(to tab: Tab?) {
        let draft = tab?.iPadOmnibarDraft ?? unboundIPadDraft
        guard draft !== iPadDraft, !isBindingIPadDraft else { return }
        isBindingIPadDraft = true
        defer { isBindingIPadDraft = false }
        omniBarView.onCollapseAnimationCompleted = nil
        modeToggleTextModel.endTransition()
        omniBarView.aiChatTextView.resignFirstResponder()
        endEditing()
        dismissTabMentions()
        moveModelSelection(from: iPadDraft, to: draft)
        iPadDraft = draft
        iPadDraftTab = tab
        omniBarView.aiChatTextView.text = ""
        modeToggleTextModel.updateText("")
        modeToggleTextModel.invalidateSearchTextToRestore()
        attachmentController?.bindDraft(draft, tabAttachmentSource: tab.flatMap { omniDelegate?.omnibarTabAttachmentSource(for: $0) })
    }

    override func onClearButtonPressed() {
        iPadDraft.text = ""
        modeToggleTextModel.updateText("")
        super.onClearButtonPressed()
        dismissTabMentions()
        aiChatTextDidChange()
    }

    /// Goes through the iPad Duck.ai submit, so its prompt pixels and wide event fire.
    override func submitAIChatQuery(_ query: String) {
        omniBarView.aiChatTextView.text = query
        submitIPadDuckAIText(from: omniBarView.aiChatTextView, sentWithAsk: false)
    }

    override func consumeAIChatControlValues() -> IPadDuckAIControlValues {
        let values = iPadDuckAIControlValues
        omniBarView.aiChatTextView.text = ""
        omniBarView.textField.text = ""
        modeToggleTextModel.updateText("")
        if let attachmentController {
            attachmentController.resetSelection()
        } else {
            iPadDraft.clear()
        }
        toolPickerController?.resetSelection()
        resetModelPickerToNewChatDefaultIfNeeded()
        omniBarView.updateTextFieldPlaceholderVisibility(hasText: false)
        omniBarView.updateAIChatSendButton(hasText: false)
        return values
    }

    // MARK: - Layout

    override func animateDismissButtonTransition(from oldView: UIView, to newView: UIView) {

        dismissButtonAnimator?.stopAnimation(true)
        let animationDuration: CGFloat = 0.25

        newView.alpha = 0
        newView.isHidden = false
        oldView.isHidden = false

        dismissButtonAnimator = UIViewPropertyAnimator(duration: animationDuration, curve: .easeInOut) {
            oldView.alpha = 0
            newView.alpha = 1.0
        }

        dismissButtonAnimator?.isInterruptible = true

        dismissButtonAnimator?.addCompletion { position in
            if position == .end {
                oldView.isHidden = true
            }
        }
        dismissButtonAnimator?.startAnimation()
    }

    override func showCustomIcon(icon: OmniBarIcon) {
        // This causes constraints to be removed...
        barView.customIconView.removeFromSuperview()

        super.showCustomIcon(icon: icon)

        guard let customIconSuperview = barView.customIconView.superview else { return }

        // ... so we can reapply them here
        barView.customIconView.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            barView.customIconView.centerYAnchor.constraint(equalTo: customIconSuperview.centerYAnchor),
            barView.customIconView.leadingAnchor.constraint(equalTo: customIconSuperview.leadingAnchor),
        ])
    }

    override func refreshText(forUrl url: URL?, forceFullURL: Bool) {
        /// Skip while the expanded duck.ai panel is open — otherwise the page title bleeds
        /// through the transparent aiChatTextView. https://app.asana.com/1/137249556945/project/1201011656765697/task/1215084286493408?focus=true
        if omniBarView.isSearchAreaExpanded {
            return
        }
        super.refreshText(forUrl: url, forceFullURL: forceFullURL)
    }

    override func enterAIChatMode() {
        /// Skip while the user is editing — would reveal the favicon over the open panel.
        ///  https://app.asana.com/1/137249556945/project/1201011656765697/task/1215084286493408?focus=true
        if omniBarView.isSearchAreaExpanded || omniBarView.textField.isEditing {
            return
        }
        super.enterAIChatMode()

        if dependencies.aiChatAddressBarExperience.isIPadAIToggleExperienceEnabled,
           state is SmallOmniBarState.AIChatModeState {
            refreshState(SmallOmniBarState.AIChatTabModeState(dependencies: dependencies, isLoading: state.isLoading))
        }
    }

    override func updateInterface(from oldState: any OmniBarState, to state: any OmniBarState) {
        super.updateInterface(from: oldState, to: state)

        let isLandscapeEditing = isExpandedPhone && barView.textField.isEditing
        let newMode: OmniBarLayoutMode
        if isLandscapeEditing || (!state.hasLargeWidth && !isExpandedPhone) {
            newMode = .compact
        } else if isExpandedPhone {
            newMode = .expandedPhone
        } else {
            newMode = .expandedPad
        }

        omniBarView.setLayoutMode(newMode, animated: isExpandedPhone)
        updateHomeButtonLayout(for: state)

        let clearButtonHidden = shouldHideClearButton(for: state)
        omniBarView.isClearButtonHidden = clearButtonHidden

        updateAccessorySeparator()
        updateShadowAppearanceByApplyingLayerMask()
    }

    private func updateHomeButtonLayout(for state: any OmniBarState) {
        let showsHome = shouldShowHomeButton(in: omniBarView.layoutMode, for: state)
        omniBarView.isHomeButtonHidden = !showsHome

        guard showsHome, state.showRefreshOutsideAddressBar else { return }
        omniBarView.isExternalRefreshButtonHidden = true
        omniBarView.isRefreshButtonHidden = !state.showRefresh
    }

    private func updateAccessorySeparator() {
        let hasTrailingAccessory = !omniBarView.isAIChatButtonHidden || !omniBarView.isModeToggleHidden
        let hasAdjacentButton = !omniBarView.isClearButtonHidden
            || !omniBarView.isVoiceSearchButtonHidden
            || !omniBarView.isRefreshButtonHidden
            || !omniBarView.isAbortButtonHidden
            || !omniBarView.isCustomizableButtonHidden
        omniBarView.isShowingSeparator = hasTrailingAccessory && hasAdjacentButton
    }

    func shouldShowHomeButton(in layoutMode: OmniBarLayoutMode, for state: any OmniBarState) -> Bool {
        layoutMode == .expandedPad
            && state.showBackButton
            && dependencies.appSettings.showHomeButtonOnIPad
            && dependencies.featureFlagger.isFeatureOn(.iPadHomeButton)
    }

    /// Whether the clear button should be hidden for `state`.
    func shouldHideClearButton(for state: any OmniBarState) -> Bool {
        if omniBarView.isSearchAreaExpanded {
            return (omniBarView.aiChatTextView.text ?? "").isEmpty
        }
        return !state.showClear
    }

    override func useSmallTopSpacing() {
        omniBarView.isUsingSmallTopSpacing = true
    }

    override func useRegularTopSpacing() {
        omniBarView.isUsingSmallTopSpacing = false
    }

    var shouldClipShadows: Bool {
        guard !isFloatingUIEnabled else { return false }
        return state.isBrowsing
            && !isSuggestionTrayVisible
    }

    // MARK: Notifications

    @objc private func addressBarPositionChanged() {
        updateShadowAppearanceByApplyingLayerMask()
    }

    @objc private func appDidEnterBackground() {
        inputOutcomeMeasurement.inputClosed()
    }

    /// An input still open on return counts as a new opening.
    @objc private func appWillEnterForeground() {
        syncInputOutcomeMeasurement()
    }

    // MARK: - Private Helper Methods

    private func updateShadowAppearanceByApplyingLayerMask() {
        omniBarView.updateMaskLayer(maskTop: dependencies.appSettings.currentAddressBarPosition.isBottom,
                                    clip: shouldClipShadows)
    }

    /// Re-applies shadow clipping after floating chrome styling changes (e.g. theme decorate).
    func reconcileShadowClip() {
        updateShadowAppearanceByApplyingLayerMask()
    }

}

// MARK: - iPad Duck.ai Mode Toggle
//
// On iPad, the address bar has a search/duck.ai toggle.
// When the user switches between modes, the text must transfer seamlessly between the UITextField
// (search mode) and the UITextView (duck.ai expanded mode) while keeping the keyboard visible.

extension DefaultOmniBarViewController {

    /// Only an Ask tap accepts the Terms of Service; Return can't send while the disclaimer shows.
    fileprivate func submitIPadDuckAIText(from textView: UITextView, sentWithAsk: Bool) {
        let query = textView.text?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let hasAttachments = attachmentController?.hasAttachments ?? false
        let hasValidAttachment = attachmentController?.hasValidAttachment ?? false
        let hasInvalidAttachment = attachmentController?.hasInvalidAttachment ?? false
        // Mirror the iPhone unified toggle rule: submit needs text or a valid attachment, and is
        // blocked while any attachment is invalid or the prompt is over its length limit.
        guard !hasInvalidAttachment, promptLengthGate?.blocksSubmission(of: query) != true, !query.isEmpty || hasValidAttachment else { return }

        if selectedTextEntryMode == .aiChat {
            let opensURL = !hasAttachments && URL.isValidAddressBarURLInput(query)
            guard opensURL || usageWarningController?.isInputBlocked != true else { return }
            let tabAttachmentRequest = attachmentController?.takeTabAttachmentRequest()

            textView.text = ""
            modeToggleTextModel.updateText("")
            omniBarView.updateTextFieldPlaceholderVisibility(hasText: false)
            omniBarView.updateAIChatSendButton(hasText: false)

            // A URL only navigates when nothing is attached; attachments make it a Duck.ai prompt.
            if opensURL {
                PixelKit.fire(Pixel.Event.aiChatIPadToggleURLSubmitted, frequency: .dailyAndCount)
                dismissIPadDuckAIMode()
                omniDelegate?.onOmniQuerySubmitted(query)
            } else {
                // Before the collapse below takes the disclaimer off screen.
                inputOutcomeMeasurement.record(.promptSubmitted(sentWithAsk ? .button : .enter))
                usageWarningController?.recordPromptSubmitted()
                if sentWithAsk {
                    termsOfServiceDisclaimer.acceptIfShown(omniBarView.visibleFooterMessages.first { $0.id == .termsConsent }?.message)
                }
                let termsAccepted = sentWithAsk && termsOfServiceDisclaimer.hasAccepted
                let isFirstPromptNewInstall = featureDiscovery.isFirstDuckAIPromptNewInstall
                let firstPromptParameters: [String: String] = isFirstPromptNewInstall ? [PixelParameters.aiChatFirstPromptNewInstall: "true"] : [:]
                PixelKit.fire(Pixel.Event.aiChatIPadTogglePromptSubmitted, frequency: .dailyAndCount, options: .parameters(firstPromptParameters))
                fireIPadUnifiedPromptSubmittedPixels(hasText: !query.isEmpty, isFirstPromptNewInstall: isFirstPromptNewInstall)
                featureDiscovery.markDuckAIPromptSubmitted()
                let controlValues = consumeAIChatControlValues()
                /// Collapse and resign instantly so a quick re-tap doesn't race the post-submit
                /// collapse animation.
                /// https://app.asana.com/1/137249556945/project/1201011656765697/task/1215084286493408?focus=true
                omniBarView.setSearchAreaExpanded(false, animated: false)
                omniBarView.aiChatTextView.resignFirstResponder()
                if let omniDelegate {
                    omniDelegate.onPromptSubmitted(query, tools: nil, controlValues: controlValues, termsAccepted: termsAccepted,
                                                   tabAttachmentRequest: tabAttachmentRequest)
                } else {
                    tabAttachmentRequest?.cancel()
                }
            }
        } else {
            omniDelegate?.onOmniQuerySubmitted(query)
        }
    }

    /// Dismisses the duck.ai mode without bringing the keyboard back.
    /// Used after prompt submission where we want the bar fully unfocused.
    fileprivate func dismissIPadDuckAIMode() {
        isSuppressingKeyboardTransfer = true
        // Collapse instantly to avoid a visual flash when navigation starts.
        omniBarView.setSearchAreaExpanded(false, animated: false)
        setSelectedTextEntryMode(.search)
        endEditing()
        isSuppressingKeyboardTransfer = false
        iPadDraft.clear()
        attachmentController?.resetSelection()
    }

    /// Handles the duck.ai ↔ search mode transition on iPad, preserving text and keyboard state.
    fileprivate func handleIPadModeToggleTransition(to mode: TextEntryMode) {
        saveIPadDraftText()
        if omniBarView.isSearchAreaExpanded {
            modeToggleTextModel.updateText(omniBarView.aiChatTextView.text ?? "")
        }

        guard let transition = modeToggleTextModel.transition(to: mode) else {
            super.setSelectedTextEntryMode(mode)
            return
        }

        // When switching to duck.ai without editing the auto-selected URL, clear it so
        // the expanded view starts empty — but remember it so search restores it on the way back.
        if mode == .aiChat && shouldClearTextWhenSwitchingToDuckAI() {
            modeToggleTextModel.rememberSearchTextToRestore(omniBarView.textField.text ?? "")
            omniBarView.textField.text = ""
        } else if mode == .aiChat, userDidEditText, omniBarView.textField.isFirstResponder {
            iPadDraft.text = omniBarView.textField.text ?? ""
        }

        let isKeyboardActive = omniBarView.aiChatTextView.isFirstResponder || omniBarView.textField.isFirstResponder
        let shouldTransferKeyboard = transition.needsKeyboardTransfer && !isSuppressingKeyboardTransfer && isKeyboardActive

        if shouldTransferKeyboard {
            modeToggleTextModel.beginTransition()

            // The collapse carries the duck.ai field's text into the search field — seed it with the
            // destination text so the search field shows it straight away, never the placeholder.
            omniBarView.aiChatTextView.text = transition.text

            omniBarView.onCollapseAnimationCompleted = { [weak self] in
                guard let self else { return }
                self.beginEditing(animated: false, forTextEntryMode: .search)
                self.updateQuery(transition.text)
                if transition.selectAllText {
                    self.omniBarView.textField?.selectAll(nil)
                }
                self.modeToggleTextModel.endTransition()
            }
        }

        super.setSelectedTextEntryMode(mode)

        if !shouldTransferKeyboard {
            modeToggleTextModel.endTransition()
        }
    }

    fileprivate func handleIPadTextFieldDidBeginEditingDuringTransfer() {
        _ = omniDelegate?.onTextFieldDidBeginEditing(barView)
        refreshState(state.onEditingStartedState)
        omniDelegate?.onDidBeginEditing()
    }

    private func shouldClearTextWhenSwitchingToDuckAI() -> Bool {
        guard let textField = omniBarView.textField else {
            return false
        }

        // Preserve non-URL user input when switching to duck.ai.
        guard let text = textField.text,
              URL.addressBarURL(from: text.trimmingWhitespace()) != nil else {
            return false
        }

        // Clear the auto-displayed page URL, but never once the user has typed — a tap doesn't count as
        // editing, and typing-then-deleting back to the URL still counts (the flag is sticky).
        return !userDidEditText
    }

}

// MARK: - iPad Duck.ai Model Picker

extension DefaultOmniBarViewController {

    private func setUpModelPickerIfNeeded() {
        guard dependencies.aiChatAddressBarExperience.isIPadAIToggleExperienceEnabled else { return }

        let controller = IPadOmnibarModelPickerController(
            startsNewChatsOnDefault: dependencies.featureFlagger.isFeatureOn(.aiChatNewChatDefaultModel),
            duckAiNativeStorageHandler: dependencies.duckAiNativeStorageHandler,
            duckAiFireModeStorageHandler: dependencies.duckAiFireModeStorageHandler,
            featureFlagger: dependencies.featureFlagger
        )
        controller.refreshFireMode(isFireMode)
        modelPickerController = controller

        // The reasoning and tool pickers share the model picker's store so all chips reflect the
        // same selected model and a single `/models` fetch.
        let reasoningController = IPadOmnibarReasoningPickerController(store: controller.modelStore)
        reasoningPickerController = reasoningController
        reasoningController.onReasoningUpdated = { [weak self] in
            self?.refreshReasoningPicker()
        }

        isUpdatedCreateImageEnabled = dependencies.featureFlagger.isFeatureOn(.updatedCreateImage)
        let toolController = IPadOmnibarToolPickerController(
            store: controller.modelStore,
            isUpdatedCreateImageEnabled: isUpdatedCreateImageEnabled
        )
        toolPickerController = toolController
        toolController.onToolsUpdated = { [weak self] in
            guard let self else { return }
            self.refreshModelPicker()
            self.refreshToolPicker()
            self.refreshReasoningPicker()
            self.refreshAttachButton()
            // A selected tool narrows which models the usage card can suggest.
            self.usageWarningController?.refresh()
            // The disclaimer names "Create" while Create Image is selected.
            if self.isTermsOfServiceDisclaimerShown {
                self.refreshFooterMessage(animated: true)
            }
        }
        toolController.onModelSwitchNoticeUpdated = { [weak self] notice in
            guard let self else { return }
            if notice != nil {
                self.attachmentController?.handleModelChanged()
            }
            self.refreshFooterMessage(animated: true)
        }
        omniBarView.onSelectedToolClearTapped = { [weak self] in
            self?.toolPickerController?.resetSelection(isUserInitiated: true)
        }
        omniBarView.onCreateImageModelSwitchNoticeDismissed = { [weak self] in
            self?.toolPickerController?.dismissModelSwitchNotice()
        }

        // The attach button shares the picker store for the selected model's limits and accepted types.
        let attachmentControllerInstance = IPadOmnibarAttachmentController(
            store: controller.modelStore,
            keepsUnavailableAttachmentButtonVisible: isUpdatedCreateImageEnabled,
            isErrorFooterEnabled: { [weak self] in self?.isAttachmentErrorFooterEnabled ?? false },
            tabAttachmentFeature: attachMoreTabsFeature
        )
        attachmentControllerInstance.attachmentErrors.onChange = { [weak self] in
            self?.refreshFooterMessage(animated: true)
        }
        attachmentController = attachmentControllerInstance
        attachmentControllerInstance.attachmentsStripView = omniBarView.attachmentsStripView
        attachmentControllerInstance.isTabSelectionAllowed = { [weak self] in
            self?.selectedTextEntryMode == .aiChat
        }
        attachmentControllerInstance.pageTypeProvider = { [weak self] in self?.iPadDraftTab?.promptPageType }
        attachmentControllerInstance.onTabCandidatesChanged = { [weak self] in
            self?.refreshAttachButton()
            self?.tabMentionController?.refresh()
        }
        setUpTabMentions(attachmentController: attachmentControllerInstance)
        attachmentControllerInstance.bindDraft(iPadDraft, tabAttachmentSource: iPadDraftTab.flatMap { omniDelegate?.omnibarTabAttachmentSource(for: $0) })
        attachmentControllerInstance.presenterProvider = { [weak self] in
            self?.view.window?.windowScene?.keyWindow?.rootViewController
        }
        attachmentControllerInstance.onExpandRequested = { [weak self] in
            self?.expandAIChatAfterAttachmentPicker()
        }
        attachmentControllerInstance.onPastedTextSheetDismissed = { [weak self] in
            self?.restoreInputAfterPastedTextSheet()
        }

        let gate = UTIPromptLengthGate(
            limits: promptLimits,
            inputs: .init(
                promptText: { [weak self] in self?.omniBarView.aiChatTextView.text ?? "" },
                attachments: { [weak self] in self?.attachmentController?.pendingAttachments ?? [] },
                attachmentLimits: { [weak controller] in controller?.modelStore.attachmentLimits },
                isEnabled: { [weak self] in
                    guard let self else { return false }
                    return selectedTextEntryMode == .aiChat
                }
            ),
            onOverLimitChanged: { [weak self] overLimit in
                guard let self, promptOverLimit != overLimit else { return }
                promptOverLimit = overLimit
                omniBarView.isPromptOverLimit = overLimit != nil
                refreshFooterMessage(animated: true)
            }
        )
        promptLengthGate = gate
        attachmentControllerInstance.pastedTextSheetMode = { gate.sheetMode(for: $0) }

        controller.onModelsUpdated = { [weak self] in
            guard let self else { return }
            // Re-apply any model/reasoning selection unblocked by a subscription refresh, then
            // refresh every chip (a new model changes which reasoning modes, tools, and attachment
            // types apply).
            self.modelPickerController?.handleModelsUpdated()
            self.reasoningPickerController?.handleModelsUpdated()
            self.toolPickerController?.handleModelsUpdated()
            self.attachmentController?.handleModelChanged()
            self.refreshModelPicker()
            self.refreshReasoningPicker()
            self.refreshToolPicker()
            self.refreshAttachButton()
            self.promptLengthGate?.refresh()
            self.usageWarningController?.refresh()
        }

        setUpUsageWarnings(modelPickerController: controller)

        omniBarView.isModelPickerEnabled = true
        omniBarView.aiChatModelName = controller.currentModelLabel
        omniBarView.isReasoningPickerEnabled = true
        omniBarView.isToolPickerEnabled = true
        omniBarView.isAttachButtonEnabled = true
        refreshReasoningPicker()
        refreshToolPicker()
        refreshAttachButton()
    }

    private func setUpUsageWarnings(modelPickerController controller: IPadOmnibarModelPickerController) {
        let store = controller.modelStore
        let usageLimitsStore = dependencies.duckAiNativeStorageHandler.map {
            DuckAiUsageLimitsStore(storageHandler: $0, featureFlagger: dependencies.featureFlagger)
        }
        let viewModel = usageLimitsStore?.makeWarningViewModel(
            modelSuggester: DuckAiModelSuggester(
                modelsProvider: { store.models },
                currentModelIdProvider: { store.persistedModelId },
                requirementsProvider: { [weak self] in self?.chatCapabilityRequirements ?? .plainText }
            ),
            selectedModelId: { store.persistedModelId },
            isTrialEligible: { store.freeTrialEligibility == .eligible },
            isFireMode: { [weak self] in self?.isFireMode ?? false }
        )
        let highUsageNotice = UTIFooterHighUsageNoticeSource(modelProvider: {
            let id = store.persistedModelId
            return (id, store.models.first { $0.id == id }?.shortName)
        })
        usageWarningController = IPadOmnibarUsageWarningController(
            viewModel: viewModel,
            highUsageNotice: highUsageNotice,
            snapshotUpdates: usageLimitsStore?.snapshotUpdates,
            actions: .init(
                switchModel: { [weak self] in self?.selectModel($0) },
                presentPurchaseFlow: { [weak controller] in controller?.presentUsageLimitPurchaseFlow() },
                writeUsageEntries: { usageLimitsStore?.write($0) }
            ),
            allowsSubscriptionUpsell: { store.allowsSubscriptionUpsell }
        )
        usageWarningController?.onMessagesChanged = { [weak self] in
            guard let self, omniBarView.isSearchAreaExpanded else { return }
            refreshFooterMessage(animated: true)
        }
        usageWarningController?.onInputBlockChanged = { [weak self] blocked in
            self?.omniBarView.isInputBlockedByUsageLimit = blocked
            if blocked { self?.dismissTabMentions() }
        }
    }

    private func setUpTabMentions(attachmentController: IPadOmnibarAttachmentController) {
        let controller = MultiTabMentionController(environment: .init(
            isEnabled: { [weak self, weak attachmentController] in
                guard let self, let attachmentController else { return false }
                return omniBarView.isSearchAreaExpanded && attachmentController.canUseTabAttachments && !omniBarView.isInputBlockedByUsageLimit
            },
            tabs: { [weak attachmentController] in attachmentController?.tabAttachmentCandidates ?? [] },
            attachedTabIds: { [weak attachmentController] in attachmentController?.attachedTabIDs ?? [] },
            canAttach: { [weak attachmentController] in attachmentController?.canAttachTab(withID: $0) ?? false },
            attachTab: { [weak attachmentController] in
                attachmentController?.setTabAttachment($0, isAttached: true, origin: .mention).isSuccessful ?? false
            }
        ))
        controller.onSuggestionsChanged = { [weak self] suggestions in
            // The controller also reports `nil` for every edit outside a mention.
            guard let self, suggestions != nil || isTabMentionListOpen else { return }
            isTabMentionListOpen = suggestions != nil
            omniDelegate?.onTabMentionSuggestionsChanged(suggestions)
        }
        tabMentionController = controller
    }

    func selectTabMention(_ candidate: MultiTabAttachmentCandidate) {
        tabMentionController?.accept(candidate)
    }

    func dismissTabMentions() {
        tabMentionController?.dismiss()
    }

    /// Stops the cheaper-model suggestion offering a model that can't take the current draft, as on iPhone.
    private var chatCapabilityRequirements: DuckAiChatCapabilityRequirements {
        let attachments = attachmentController?.pendingAttachments ?? []
        return DuckAiChatCapabilityRequirements(
            needsImageUpload: attachments.contains(where: \.isImage),
            requiredMimeTypes: attachments.compactMap { $0.fileAttachment?.mimeType },
            requiredTools: toolPickerController?.selectedTool.map { [$0] } ?? []
        )
    }

    private func handleModelPickerExpansionChanged(isExpanded: Bool) {
        guard isExpanded, let controller = modelPickerController else { return }
        controller.activate()
        refreshModelPicker()
        refreshReasoningPicker()
        refreshToolPicker()
        refreshAttachButton()
    }

    private func saveIPadDraftText() {
        guard selectedTextEntryMode == .aiChat,
              omniBarView.isSearchAreaExpanded,
              iPadDraft.isValid else { return }
        iPadDraft.text = omniBarView.aiChatTextView.text ?? ""
    }

    private func restoreIPadDraft() {
        guard selectedTextEntryMode == .aiChat,
              omniBarView.aiChatTextView.isFirstResponder,
              iPadDraft.isValid else { return }

        omniBarView.aiChatTextView.text = iPadDraft.text
        modeToggleTextModel.updateText(iPadDraft.text)
        aiChatTextDidChange()
    }

    /// Typing, a restored draft and the clear button all land here, so whatever follows the Duck.ai text stays in one place.
    private func aiChatTextDidChange() {
        omniBarView.updateTextFieldPlaceholderVisibility(hasText: !modeToggleTextModel.showPlaceholder)
        omniBarView.updateAIChatSendButton(hasText: modeToggleTextModel.hasSubmittableText)
        promptLengthGate?.refresh()
    }

    private func fireAttachmentPrivacyPixel(_ action: AttachmentPrivacyPixel.Action) {
        guard let kind = attachmentPrivacyNotice.kind else { return }
        attachmentPrivacyPixelFiring?.fire(AttachmentPrivacyPixel(action: action, kind: kind, surface: .addressBar), frequency: .dailyAndCount)
    }

    private func refreshFooterMessage(animated: Bool) {
        applyFooterMessages(animated: animated)
        omniDelegate?.onOmniBarExpandedContentSizeChanged()
    }

    private func applyFooterMessages(animated: Bool) {
        attachmentPrivacyNotice.refresh()
        let sendButton = DuckAiTermsOfServiceSendButton(selectedTool: toolPickerController?.selectedTool)
        var messages = usageWarningController?.messages ?? []
        // A spent allowance has nothing to accept the terms for, as on iPhone.
        if usageWarningController?.isInputBlocked != true, let message = termsOfServiceDisclaimer.message(sendButton: sendButton) {
            messages.append(.init(id: .termsConsent, message: message))
        }
        if attachmentPrivacyNotice.isPresented {
            messages.append(.init(id: .attachmentPrivacy, message: UTIFooterMessageMapper().attachmentPrivacyMessage()))
        }
        if let notice = toolPickerController?.currentModelSwitchNotice {
            messages.append(.init(id: .modelSwitch, message: UTIFooterMessageMapper().message(for: notice)))
        }
        if let promptOverLimit {
            messages.append(.init(id: .promptTooLong, message: UTIFooterMessageMapper().promptTooLongMessage(count: promptOverLimit.count, limit: promptOverLimit.limit)))
        }
        if isAttachmentErrorFooterEnabled, let attachmentError = attachmentController?.attachmentErrors.footerItem(stackingWith: messages) {
            messages.append(attachmentError)
        }
        omniBarView.setFooterMessages(UTIFooterItem.visible(from: messages, isEditing: false), animated: animated)
        omniBarView.termsOfServiceSendButton = isTermsOfServiceInEffect ? sendButton : nil
        omniBarView.updateAIChatSendButton(hasText: hasSubmittableAIChatText)
    }

    private var isAttachmentErrorFooterEnabled: Bool {
        dependencies.featureFlagger.isFeatureOn(.aiChatPageContextErrors)
    }

    private var hasSubmittableAIChatText: Bool {
        !(omniBarView.aiChatTextView.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    /// Only Duck.ai mode expands the search area, which is the Duck.ai input. The pasted-text sheet collapses the bar
    /// while it reviews a chip from the same input, so the opening stays as it is until the sheet is gone.
    private func syncInputOutcomeMeasurement() {
        guard attachmentController?.isPresentingPastedTextSheet != true else { return }
        guard omniBarView.isSearchAreaExpanded, selectedTextEntryMode == .aiChat else {
            inputOutcomeMeasurement.inputClosed()
            return
        }
        inputOutcomeMeasurement.inputOpened(surface: .addressBar, isTermsOfServiceDisclaimerShown: isTermsOfServiceDisclaimerShown)
    }

    /// Only tapping Ask with the disclaimer on screen accepts the terms, so Return adds a new line instead of sending.
    private var isTermsOfServiceDisclaimerShown: Bool {
        guard let visibleMessage = omniBarView.visibleFooterMessages.first(where: { $0.id == .termsConsent })?.message else { return false }
        return termsOfServiceDisclaimer.isDisclaimer(visibleMessage)
    }

    /// The disclaimer is on screen, or the prompt length error stands in its place. Return and the Ask label
    /// follow this, so they don't switch to sending while the error hides the disclaimer.
    private var isTermsOfServiceInEffect: Bool {
        if isTermsOfServiceDisclaimerShown { return true }
        let sendButton = DuckAiTermsOfServiceSendButton(selectedTool: toolPickerController?.selectedTool)
        return termsOfServiceDisclaimer.message(sendButton: sendButton) != nil
            && omniBarView.visibleFooterMessages.contains { $0.type == .error(.persistent) }
    }

    /// Return to Duck.ai mode with the keyboard up once the sheet is gone. On iOS 27 the sheet taking focus
    /// collapses the bar to Search; the draft text comes back through `textViewDidBeginEditing`.
    private func restoreInputAfterPastedTextSheet() {
        expandAIChatAfterAttachmentPicker()
        omniBarView.aiChatTextView.becomeFirstResponder()
        syncInputOutcomeMeasurement()
    }

    /// Converts a long insertion into a chip. Keystrokes fail the cheap length check first.
    private func attachInsertedTextIfLong(_ text: String, in textView: UITextView, range: NSRange) -> Bool {
        guard text.utf16.count >= promptLimits.pasteConversionThreshold,
              let attachmentController,
              selectedTextEntryMode == .aiChat,
              promptLimits.convertsToPastedText(text) else { return false }
        attachmentController.addPastedText(text)
        PastedTextInsertion.removeReplacedSelection(in: textView, range: range)
        return true
    }

    private func refreshModelPicker() {
        guard let controller = modelPickerController else { return }

        if let shortName = controller.currentModelLabel {
            omniBarView.aiChatModelName = shortName
        }
        let menu = controller.makeMenu(unsupportedAttachmentsNotice: { [weak attachmentController] model in
            attachmentController?.unsupportedAttachmentsNotice(for: model)
        }, onSelect: { [weak self] modelId in
            self?.selectModel(modelId)
        })
        let isReadOnly = isUpdatedCreateImageEnabled && toolPickerController?.selectedTool == .imageGeneration
        omniBarView.isAIChatModelPickerReadOnly = isReadOnly
        let menuWithShownPixel = menuFiringShownPixel(menu) {
            UnifiedToggleInputCoordinatorPixelHelper.fireModelPickerShownPixel(isAITabState: false)
        }
        omniBarView.aiChatModelPickerMenu = isReadOnly ? nil : menuWithShownPixel
    }

    /// The bar's picker and the usage card's Switch Model both land here.
    private func selectModel(_ modelId: String) {
        guard let modelPickerController else { return }
        let previousModelId = modelPickerController.currentModelId
        modelPickerController.handleModelSelection(modelId)
        if let currentModelId = modelPickerController.currentModelId, currentModelId != previousModelId {
            usageWarningController?.userSwitchedModel(from: previousModelId, to: currentModelId)
        }
        toolPickerController?.handleModelChanged()
        attachmentController?.handleModelChanged()
        refreshModelPicker()
        refreshReasoningPicker()
        refreshToolPicker()
        refreshAttachButton()
        usageWarningController?.refresh()
    }

    private func refreshReasoningPicker() {
        guard let controller = reasoningPickerController else { return }

        let hiddenByTool = toolPickerController?.selectedToolHidesReasoningPicker ?? false
        if controller.isReasoningPickerAvailable, !hiddenByTool {
            omniBarView.aiChatReasoningIcon = controller.currentReasoningMode?.unifiedToggleInputButtonImage
            omniBarView.aiChatReasoningPickerMenu = menuFiringShownPixel(controller.makeMenu()) {
                UnifiedToggleInputCoordinatorPixelHelper.fireReasoningPickerShownPixel(isAITabState: false)
            }
        } else {
            omniBarView.aiChatReasoningIcon = nil
            omniBarView.aiChatReasoningPickerMenu = nil
        }
    }

    private func menuFiringShownPixel(_ menu: UIMenu?, onShow: @escaping () -> Void) -> UIMenu? {
        guard let menu else { return nil }
        let deferred = UIDeferredMenuElement.uncached { completion in
            onShow()
            completion(menu.children)
        }
        return UIMenu(title: menu.title, options: menu.options, children: [deferred])
    }

    private func refreshToolPicker() {
        guard let controller = toolPickerController else { return }

        if controller.isToolPickerAvailable {
            omniBarView.aiChatToolPickerMenu = controller.makeMenu()
            omniBarView.selectedTool = controller.selectedTool
        } else {
            omniBarView.aiChatToolPickerMenu = nil
            omniBarView.selectedTool = nil
        }
    }

    private func refreshAttachButton() {
        if let attachmentController, attachmentController.canAttachMore {
            let deferred = UIDeferredMenuElement.uncached { [weak attachmentController] completion in
                let children = attachmentController?.makeMenu()?.children ?? []
                if !children.isEmpty {
                    attachmentController?.reportMenuShown()
                }
                completion(children)
            }
            omniBarView.aiChatAttachmentMenu = UIMenu(children: [deferred])
        } else {
            omniBarView.aiChatAttachmentMenu = nil
        }
        omniBarView.isAIChatAttachmentButtonVisible = attachmentController?.isAttachButtonVisible ?? false
    }

    /// Each tab keeps its own unsent model pick; a tab without one starts on the default.
    private func moveModelSelection(from oldDraft: IPadOmnibarDraft, to newDraft: IPadOmnibarDraft) {
        guard let modelPickerController, modelPickerController.startsNewChatsOnDefault else { return }
        oldDraft.modelSelection = modelPickerController.liveSelection
        applyModelSelection(newDraft.modelSelection, to: modelPickerController)
    }

    private func resetModelPickerToNewChatDefaultIfNeeded() {
        guard let modelPickerController, modelPickerController.startsNewChatsOnDefault else { return }
        applyModelSelection(UTIModelSelection(), to: modelPickerController)
    }

    private func applyModelSelection(_ selection: UTIModelSelection, to modelPickerController: IPadOmnibarModelPickerController) {
        modelPickerController.apply(selection)
        refreshModelPicker()
        refreshReasoningPicker()
    }

    private func fireIPadUnifiedPromptSubmittedPixels(hasText: Bool, isFirstPromptNewInstall: Bool) {
        guard modelPickerController != nil else { return }
        let attachments = attachmentController?.pendingAttachments ?? []
        let selectedTool = toolPickerController?.selectedTool
        UnifiedToggleInputCoordinatorPixelHelper.fireUnifiedPromptSubmittedPixel(
            hasText: hasText,
            selectedTool: selectedTool,
            attachments: attachments,
            reasoningMode: iPadReasoningModeForSubmitPixel,
            modelId: modelPickerController?.currentModelId,
            surface: .addressBar,
            pageType: omniDelegate?.currentPromptPageType() ?? .unknown,
            origin: .ipadTogglePrompt,
            defaultMode: dependencies.aiChatSettings.defaultOmnibarMode,
            isFirstPromptNewInstall: isFirstPromptNewInstall,
            usageContext: omniDelegate?.currentUsageContext(),
            simplifiedPromptBox: false,   // iPad keeps today's prompt box.
            modelSource: iPadNewChatModelSourceForSubmitPixel
        )
        UnifiedToggleInputCoordinatorPixelHelper.fireToolSubmittedPixelIfNeeded(
            selectedTool: selectedTool,
            attachments: attachments,
            surface: .addressBar
        )
    }

    /// An address-bar prompt always starts a new chat. Image generation picks its own model, so it reports no source.
    private var iPadNewChatModelSourceForSubmitPixel: DuckAINewChatModelSource? {
        guard toolPickerController?.selectedTool != .imageGeneration else { return nil }
        return modelPickerController?.modelStore.newChatModelSource(onboardingModelId: nil)
    }

    private var iPadReasoningModeForSubmitPixel: AIChatReasoningMode? {
        if toolPickerController?.selectedToolHidesReasoningPicker == true { return nil }
        guard reasoningPickerController?.isReasoningPickerAvailable == true else { return nil }
        return reasoningPickerController?.currentReasoningMode
    }

    func expandAIChatAfterAttachmentPicker() {
        setSelectedTextEntryMode(.aiChat)
        omniBarView.setSearchAreaExpanded(true, animated: false)
    }

    /// Called when the strip's attachments change (add / remove / clear): rebuilds the attach menu
    /// (limits change with the pending set), grows or collapses the expanded area to fit, and nudges
    /// any anchored suggestions popover to follow the new height.
    private func handleAttachmentsChanged() {
        attachmentController?.handleAttachmentsChanged()
        refreshModelPicker()
        refreshAttachButton()
        omniBarView.updateAttachmentsLayout(animated: true)
        promptLengthGate?.refresh()
        usageWarningController?.refresh()
        refreshFooterMessage(animated: true)
        omniDelegate?.onOmniBarExpandedContentSizeChanged()
        tabMentionController?.refresh()
    }
}

// MARK: - UITextViewDelegate (iPad Duck.ai Expanded Text View)
//
// Handles text input in the expanded duckAITextView when the iPad duck.ai mode toggle is active.
// The textField's placeholder is used as a shared placeholder — its alpha is toggled based on
// whether the duckAITextView has content, so the placeholder shows through when empty.

extension DefaultOmniBarViewController: UITextViewDelegate {

    func textView(_ textView: UITextView, shouldChangeTextIn range: NSRange, replacementText text: String) -> Bool {
        if text == "\n" {
            // A highlighted chat-history row claims Return instead of submitting the typed prompt.
            if omniDelegate?.onAIChatSuggestionsActivateHighlight() == true {
                return false
            }
            guard !isTermsOfServiceInEffect else { return true }
            submitIPadDuckAIText(from: textView, sentWithAsk: false)
            return false
        }
        if #available(iOS 18, *), textView.isWritingToolsActive {
            return true
        }
        return !attachInsertedTextIfLong(text, in: textView, range: range)
    }

    func textViewDidChange(_ textView: UITextView) {
        let newQuery = textView.text ?? ""
        if selectedTextEntryMode == .aiChat, iPadDraft.isValid {
            iPadDraft.text = newQuery
        }

        modeToggleTextModel.updateText(newQuery)
        userDidEditText = true
        // The user is editing the duck.ai field — their text now governs, so don't resurrect the
        // page URL we cleared on the way in when toggling back to search.
        modeToggleTextModel.invalidateSearchTextToRestore()

        if modeToggleTextModel.isTransitioning, !omniBarView.isSearchAreaExpanded {
            omniBarView.textField.text = newQuery
        }

        if selectedTextEntryMode != .aiChat {
            omniDelegate?.onOmniQueryUpdated(newQuery)
        } else {
            omniDelegate?.onAIChatQueryUpdated(newQuery)
        }
        if newQuery.isEmpty {
            refreshState(state.onTextClearedState)
        } else {
            refreshState(state.onTextEnteredState)
        }

        aiChatTextDidChange()
        tabMentionController?.textDidChange(in: textView)
    }

    func textViewDidChangeSelection(_ textView: UITextView) {
        // Moving the caret in the text (e.g. tapping back into the field) dismisses the keyboard suggestion highlight.
        omniDelegate?.onAIChatSuggestionsClearHighlight()
        tabMentionController?.selectionDidChange(in: textView)
    }

    func textViewDidEndEditing(_ textView: UITextView) {
        saveIPadDraftText()
        guard !modeToggleTextModel.isTransitioning else { return }

        omniBarView.setSearchAreaExpanded(false, animated: true)

        switch omniDelegate?.onEditingEnd() {
        case .dismissed, .none:
            refreshState(state.onEditingStoppedState)
        case .suspended:
            refreshState(state.onEditingSuspendedState)
        }
        omniDelegate?.onDidEndEditing()

        omniBarView.layoutIfNeeded()
        UIViewPropertyAnimator.runningPropertyAnimator(withDuration: 0.2, delay: 0.0, options: [.curveEaseOut]) {
            self.omniBarView.isActiveState = false
            self.omniBarView.layoutIfNeeded()
        }
    }

    func textViewDidBeginEditing(_ textView: UITextView) {
        _ = omniDelegate?.onTextFieldDidBeginEditing(barView)
        refreshState(state.onEditingStartedState)
        restoreIPadDraft()
        omniDelegate?.onDidBeginEditing()

        omniBarView.layoutIfNeeded()
    }
}

extension DefaultOmniBarViewController: UIGestureRecognizerDelegate {

    // Observe taps without consuming them, so the text view's own caret/selection gestures still run.
    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                           shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer) -> Bool {
        true
    }

}

private extension UITextView {

    var isCaretOnLastLine: Bool {
        // Subpixel tolerance absorbing rounding between the caret position and the end of the document.
        let lastLineTolerance: CGFloat = 1
        guard let selectedTextRange else { return true }
        let caretMaxY = caretRect(for: selectedTextRange.end).maxY
        let documentEndMaxY = caretRect(for: endOfDocument).maxY
        return caretMaxY >= documentEndMaxY - lastLineTolerance
    }

}

private extension UIKeyCommand {

    static func prioritizedArrow(input: String, action: Selector) -> UIKeyCommand {
        let command = UIKeyCommand(action: action, input: input, modifierFlags: [])
        command.wantsPriorityOverSystemBehavior = true
        return command
    }

}
