//
//  UnifiedToggleInputViewController.swift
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
import DesignResourcesKit
import DesignResourcesKitIcons
import os.log
import UIKit

// MARK: - Delegate Protocol

/// Delegate for handling unified toggle input events at the coordinator/business-logic level.
/// The view controller translates raw view events into these higher-level callbacks.
protocol UnifiedToggleInputViewControllerDelegate: AnyObject {
    func unifiedToggleInputVCDidTapWhileCollapsed(_ vc: UnifiedToggleInputViewController)
    func unifiedToggleInputVCDidRequestSubmitCurrentInput(_ vc: UnifiedToggleInputViewController)
    func unifiedToggleInputVC(_ vc: UnifiedToggleInputViewController, didSubmitText text: String, mode: TextEntryMode, trigger: TextSubmissionTrigger)
    func unifiedToggleInputVC(_ vc: UnifiedToggleInputViewController, didChangeText text: String)
    func unifiedToggleInputVC(_ vc: UnifiedToggleInputViewController, didChangeMode mode: TextEntryMode)
    func unifiedToggleInputVC(_ vc: UnifiedToggleInputViewController, isDraggingToggle isDragging: Bool)
    func unifiedToggleInputVCDidClearSelectedTool(_ vc: UnifiedToggleInputViewController)
    func unifiedToggleInputVC(_ vc: UnifiedToggleInputViewController, didRemoveAttachment id: UUID, attachment: UnifiedToggleInputAttachment, isUserInitiated: Bool)
    func unifiedToggleInputVCDidChangeAttachments(_ vc: UnifiedToggleInputViewController)
    func unifiedToggleInputVCDidChangeHeight(_ vc: UnifiedToggleInputViewController)
    func unifiedToggleInputVCDidTapInlineDismiss(_ vc: UnifiedToggleInputViewController)
    func unifiedToggleInputVCDidTapAIChatShortcut(_ vc: UnifiedToggleInputViewController)
    func unifiedToggleInputVCDidTapFire(_ vc: UnifiedToggleInputViewController)
    func unifiedToggleInputVCDidTapAppMenu(_ vc: UnifiedToggleInputViewController)
    func unifiedToggleInputVCDidLongPressAppMenu(_ vc: UnifiedToggleInputViewController)
    func unifiedToggleInputVCDidTapReturnKey(_ vc: UnifiedToggleInputViewController)
    func unifiedToggleInputVCDidShowModelPicker(_ vc: UnifiedToggleInputViewController)
    func unifiedToggleInputVCDidShowReasoningPicker(_ vc: UnifiedToggleInputViewController)
    func unifiedToggleInputVCDidShowAttachMenu(_ vc: UnifiedToggleInputViewController)
    func unifiedToggleInputVC(_ vc: UnifiedToggleInputViewController, didTapFooterPrimaryAction id: UTIFooterItem.ID)
    func unifiedToggleInputVC(_ vc: UnifiedToggleInputViewController, didDismissFooter id: UTIFooterItem.ID)
    func unifiedToggleInputVC(_ vc: UnifiedToggleInputViewController, didChangeFooterVisibility ids: [UTIFooterItem.ID])
    func unifiedToggleInputVC(_ vc: UnifiedToggleInputViewController, didTapFooterLink url: URL, messageID: UTIFooterItem.ID)
}

// MARK: - View Controller

/// Manages the `UnifiedToggleInputView` lifecycle and acts as its delegate.
/// Provides a typed API for the coordinator to drive the view without direct view access.
final class UnifiedToggleInputViewController: UIViewController {

    // MARK: - Properties

    weak var delegate: UnifiedToggleInputViewControllerDelegate?

    let isToggleEnabled: Bool
    let handler: UnifiedToggleInputHandler
    private lazy var inputBarView = UnifiedToggleInputView(handler: handler,
                                                          isToggleEnabled: isToggleEnabled,
                                                          placesAttachmentsAboveInput: placesAttachmentsAboveInput,
                                                          usesCompactAttachmentLayout: usesCompactAttachmentLayout,
                                                          usesFloatingUI: usesFloatingUI)

    /// Edges of the visible input card, for aligning content sitting around the bar.
    func inputCardFrame(in view: UIView) -> CGRect {
        inputBarView.cardFrame(in: view)
    }

    var inputCardTopAnchor: NSLayoutYAxisAnchor { inputBarView.cardTopAnchor }
    var inputCardLeadingAnchor: NSLayoutXAxisAnchor { inputBarView.cardLeadingAnchor }
    var inputCardTrailingAnchor: NSLayoutXAxisAnchor { inputBarView.cardTrailingAnchor }
    private(set) var attachmentValidationMessage: String?

    private var containerView: UnifiedToggleInputContainerView? {
        guard isViewLoaded else { return nil }
        return view as? UnifiedToggleInputContainerView
    }

    // MARK: - Public API

    /// The collapsed AI-tab fire button. Exposed for onboarding highlight and enable/disable targeting.
    var aiTabFireButton: UIButton { inputBarView.aiTabFireButton }
    var aiTabChatsButton: UIButton { inputBarView.aiTabChatsButton }

    /// Dims the input bar for the fire-education onboarding step without affecting the fire button.
    func setOnboardingDimmed(_ dimmed: Bool) {
        inputBarView.setOnboardingDimmed(dimmed)
    }

    func setMenuAlertVisible(_ isVisible: Bool, animated: Bool) {
        inputBarView.setMenuAlertVisible(isVisible, animated: animated)
    }

    /// Decided by the coordinator, which knows whether this is the omnibar or a contextual surface.
    private let placesAttachmentsAboveInput: Bool

    private let usesCompactAttachmentLayout: Bool
    private let usesFloatingUI: Bool

    init(isToggleEnabled: Bool,
         isFireTab: Bool = false,
         placesAttachmentsAboveInput: Bool = false,
         usesCompactAttachmentLayout: Bool = false,
         usesFloatingUI: Bool = false) {
        self.isToggleEnabled = isToggleEnabled
        self.placesAttachmentsAboveInput = placesAttachmentsAboveInput
        self.usesCompactAttachmentLayout = usesCompactAttachmentLayout
        self.usesFloatingUI = usesFloatingUI
        self.handler = UnifiedToggleInputHandler(isVoiceSearchEnabled: false,
                                                 isToggleEnabled: isToggleEnabled,
                                                 isFireTab: isFireTab)
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        inputBarView.setFooterPresentationActive(true)
    }

    override func viewWillDisappear(_ animated: Bool) {
        // Moving to another parent isn't leaving the screen; leaving the window already hides the footer.
        if !isMovingFromParent {
            inputBarView.setFooterPresentationActive(false)
        }
        super.viewWillDisappear(animated)
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        updateConcentricInsets()
    }

    // MARK: - Concentric Resting Pose

    /// The full-screen view whose display corners the resting row nests into, at the floating browser toolbar's
    /// gaps. nil keeps the fixed 16pt sides. Re-measured on every layout pass, so rotation follows.
    weak var concentricHost: UIView? {
        didSet { updateConcentricInsets() }
    }

    /// The host's `view.bottom <= host.bottom - k` pin, whose `k` this keeps: at rest, so the card's bottom gap
    /// matches its side gaps; expanded, at the safe area's bottom, where the input sat before.
    var concentricBottomConstraint: NSLayoutConstraint? {
        didSet { updateConcentricInsets() }
    }

    /// The one place the toolbar's gaps from the host's physical edges become margins from the input bar's own
    /// edges. Measured inside this controller's view, which spans the host's width in every host, so a swipe's
    /// transform on an ancestor can't skew it.
    private func updateConcentricInsets() {
        guard #available(iOS 26, *), isViewLoaded, let host = concentricHost, host.bounds.width > 0 else {
            inputBarView.restingSideMargin = nil
            return
        }
        let outerInsets = BrowserToolbarView.floatingStandaloneOuterInsets(in: host)
        let barFrame = inputBarView.frame
        // One margin for both sides keeps leading and trailing symmetric, in either layout direction.
        inputBarView.restingSideMargin = max(0,
                                             outerInsets.left - barFrame.minX,
                                             outerInsets.right - (view.bounds.width - barFrame.maxX))
        let restingBottomInset = BrowserToolbarView.floatingPhysicalInset(in: host) - UnifiedToggleInputView.restingCardBottomMargin
        concentricBottomConstraint?.constant = -(inputBarView.isExpanded ? host.safeAreaInsets.bottom : restingBottomInset)
    }

    var text: String {
        get { inputBarView.text }
        set { inputBarView.text = newValue }
    }

    func applyDismissSnapshot(_ snapshot: UTIDismissSnapshot) {
        inputBarView.applyDismissSnapshot(snapshot)
    }

    func refreshPlaceholderForCurrentMode() {
        inputBarView.refreshPlaceholderForCurrentMode()
    }

    var placeholderState: AIChatPlaceholderState {
        AIChatPlaceholderState(hasSubmittedPrompt: handler.hasSubmittedPrompt,
                               isImageGenerationSelected: handler.isImageGenerationSelected)
    }

    func crossfadePlaceholder(to state: AIChatPlaceholderState) {
        inputBarView.crossfadePlaceholder(to: state)
    }

    var isInputExpanded: Bool {
        inputBarView.isExpanded
    }

    var isInputFirstResponder: Bool {
        inputBarView.isFirstResponder
    }

    var inputMode: TextEntryMode {
        inputBarView.inputMode
    }

    func insertNewlineAtCursor() {
        inputBarView.insertNewlineAtCursor()
    }

    func prepareToolbarSubmitStyleForDismissal() {
        inputBarView.prepareToolbarSubmitStyleForDismissal()
    }

    var isVoiceSearchAvailable: Bool {
        get { handler.isVoiceSearchEnabled }
        set {
            handler.isVoiceSearchEnabled = newValue
            inputBarView.isVoiceSearchAvailable = newValue
        }
    }

    var aiChatShortcutEmptyInputMenu: UIMenu? {
        get { inputBarView.aiChatShortcutEmptyInputMenu }
        set { inputBarView.aiChatShortcutEmptyInputMenu = newValue }
    }

    var shouldBeginTextInput: (() -> Bool)? {
        get { inputBarView.shouldBeginTextInput }
        set { inputBarView.shouldBeginTextInput = newValue }
    }

    var cardPosition: UnifiedToggleInputCardPosition {
        get { inputBarView.cardPosition }
        set {
            inputBarView.cardPosition = newValue
            containerView?.cardPosition = newValue
        }
    }

    var usesOmnibarMargins: Bool {
        get { inputBarView.usesOmnibarMargins }
        set { inputBarView.usesOmnibarMargins = newValue }
    }

    var isTopBarPosition: Bool {
        get { inputBarView.handlerIsTopBarPosition }
        set { inputBarView.handlerIsTopBarPosition = newValue }
    }

    var toolbarVoiceButton: UnifiedToggleInputVoiceButton {
        get { inputBarView.toolbarVoiceButton }
        set { inputBarView.toolbarVoiceButton = newValue }
    }

    var isSubmitBlockedByRecoveryCard: Bool {
        get { inputBarView.isToolbarSubmitBlockedByRecoveryCard }
        set { inputBarView.isToolbarSubmitBlockedByRecoveryCard = newValue }
    }

    var tabAttachmentsRequirePromptText: Bool {
        get { inputBarView.tabAttachmentsRequirePromptText }
        set { inputBarView.tabAttachmentsRequirePromptText = newValue }
    }

    var isPreparingInitialPrompt: Bool {
        get { inputBarView.isPreparingInitialPrompt }
        set { inputBarView.isPreparingInitialPrompt = newValue }
    }

    var isInputFrozenForInitialPromptPreparation: Bool {
        get { inputBarView.isInputFrozenForInitialPromptPreparation }
        set { inputBarView.isInputFrozenForInitialPromptPreparation = newValue }
    }

    /// Greys out Send and marks the pasted-text chips in one go.
    var isPromptOverLimit: Bool {
        get { inputBarView.isPromptOverLimit }
        set { inputBarView.isPromptOverLimit = newValue }
    }

    var onAttachmentTapped: ((UUID) -> Void)? {
        get { inputBarView.onAttachmentTapped }
        set { inputBarView.onAttachmentTapped = newValue }
    }

    /// The handler's copy closes the keyboard's own routes into a prompt; the view's greys out the
    /// controls that would offer one.
    var isInputBlockedByUsageLimit: Bool = false {
        didSet {
            guard isInputBlockedByUsageLimit != oldValue else { return }
            handler.isInputBlockedByUsageLimit = isInputBlockedByUsageLimit
            inputBarView.isInputBlockedByUsageLimit = isInputBlockedByUsageLimit
        }
    }

    var isGenerating: Bool = false {
        didSet {
            guard isGenerating != oldValue else { return }
            handler.isGenerating = isGenerating
            inputBarView.isGenerating = isGenerating
        }
    }

    var modelName: String {
        get { inputBarView.modelName }
        set { inputBarView.modelName = newValue }
    }

    var modelIcon: UIImage? {
        get { inputBarView.modelIcon }
        set { inputBarView.modelIcon = newValue }
    }

    var modelPickerMenu: UIMenu? {
        get { inputBarView.modelPickerMenu }
        set { inputBarView.modelPickerMenu = newValue }
    }

    @discardableResult
    func presentModelPickerMenu() -> Bool {
        inputBarView.presentModelPickerMenu()
    }
    
    @discardableResult
    func presentReasoningPickerMenu() -> Bool {
        inputBarView.presentReasoningPickerMenu()
    }

    var toolsMenu: UIMenu? {
        get { inputBarView.toolsMenu }
        set { inputBarView.toolsMenu = newValue }
    }

    var attachmentMenu: UIMenu? {
        get { inputBarView.attachmentMenu }
        set { inputBarView.attachmentMenu = newValue }
    }

    weak var attachmentPasteHandler: AttachmentPasteHandling? {
        get { inputBarView.attachmentPasteHandler }
        set { inputBarView.attachmentPasteHandler = newValue }
    }

    weak var mentionHandler: TextEntryMentionHandling? {
        get { inputBarView.mentionHandler }
        set { inputBarView.mentionHandler = newValue }
    }

    var reasoningPickerMenu: UIMenu? {
        get { inputBarView.reasoningPickerMenu }
        set { inputBarView.reasoningPickerMenu = newValue }
    }

    var isModelChipHidden: Bool {
        get { inputBarView.isModelChipHidden }
        set { inputBarView.isModelChipHidden = newValue }
    }

    var isModelChipMenuIndicatorHidden: Bool {
        get { inputBarView.isModelChipMenuIndicatorHidden }
        set { inputBarView.isModelChipMenuIndicatorHidden = newValue }
    }

    var selectedTool: AIChatRAGTool? {
        get { inputBarView.selectedTool }
        set { inputBarView.selectedTool = newValue }
    }

    var selectedReasoningMode: AIChatReasoningMode? {
        get { inputBarView.selectedReasoningMode }
        set { inputBarView.selectedReasoningMode = newValue }
    }

    var usesSimplifiedPromptBox: Bool {
        get { inputBarView.usesSimplifiedPromptBox }
        set { inputBarView.usesSimplifiedPromptBox = newValue }
    }

    var isToolsButtonHidden: Bool {
        get { inputBarView.isToolsButtonHidden }
        set { inputBarView.isToolsButtonHidden = newValue }
    }

    var isReasoningButtonHidden: Bool {
        get { inputBarView.isReasoningButtonHidden }
        set { inputBarView.isReasoningButtonHidden = newValue }
    }

    var isToolbarReturnKeyHidden: Bool {
        get { inputBarView.isToolbarReturnKeyHidden }
        set { inputBarView.isToolbarReturnKeyHidden = newValue }
    }

    func setAvailableExpandedHeight(_ available: CGFloat?) {
        loadViewIfNeeded()
        inputBarView.setAvailableExpandedHeight(available)
    }

    var isImageButtonHidden: Bool {
        get { inputBarView.isImageButtonHidden }
        set { inputBarView.isImageButtonHidden = newValue }
    }

    func setEditMode(_ editing: Bool, showsReplaceDisclaimer: Bool) {
        inputBarView.setEditMode(editing, showsReplaceDisclaimer: showsReplaceDisclaimer)
    }

    var isImageButtonEnabled: Bool {
        get { inputBarView.isImageButtonEnabled }
        set { inputBarView.isImageButtonEnabled = newValue }
    }

    var currentAttachments: [UnifiedToggleInputAttachment] {
        loadViewIfNeeded()
        return inputBarView.currentAttachments
    }

    func addAttachment(_ attachment: UnifiedToggleInputAttachment) {
        loadViewIfNeeded()
        inputBarView.addAttachment(attachment)
    }

    func replaceAttachment(id: UUID, with attachment: UnifiedToggleInputAttachment) {
        loadViewIfNeeded()
        inputBarView.replaceAttachment(id: id, with: attachment)
    }

    func removeAttachment(id: UUID) {
        loadViewIfNeeded()
        inputBarView.removeAttachment(id: id)
    }

    func removeAllAttachments() {
        loadViewIfNeeded()
        inputBarView.removeAllAttachments()
    }

    func showAttachmentValidationError(_ message: String) {
        attachmentValidationMessage = message
        loadViewIfNeeded()
        containerView?.showAttachmentValidationError(message)
        notifyHeightDidChange()
    }

    func clearAttachmentValidationError() {
        guard attachmentValidationMessage != nil else { return }
        attachmentValidationMessage = nil
        containerView?.clearAttachmentValidationError()
        notifyHeightDidChange()
    }

    func apply(_ config: UTIViewConfig, animated: Bool) {
        cardPosition = config.cardPosition
        usesOmnibarMargins = config.usesOmnibarMargins
        isTopBarPosition = config.isTopBarPosition
        // Set before `applyCardLayout` reads the flag.
        inputBarView.isInlineDismissHidden = config.isInlineDismissHidden
        inputBarView.isAITab = config.isAITab
        setInputMode(config.inputMode, animated: animated)
        setInactiveCardAppearance(config.inactiveAppearance)
        applyCardLayout(config.cardLayout, animated: animated)
        // Duck.ai tabs reveal their accessories with the chrome transition (`MainViewController`).
        if !config.isAITab {
            setFlankingAccessoriesVisible(config.cardLayout.flankingAccessories)
        }
    }

    func applyToolsPresentation(
        isToolsButtonHidden: Bool,
        selectedTool: AIChatRAGTool?,
        toolsMenu: UIMenu?
    ) {
        self.isToolsButtonHidden = isToolsButtonHidden
        self.selectedTool = selectedTool
        self.toolsMenu = toolsMenu
    }

    func applyCardLayout(_ layout: UnifiedToggleInputCardLayout, animated: Bool) {
        inputBarView.applyCardLayout(layout, animated: animated)
        updateConcentricInsets()
    }

    func recommitCardCornerRadius() {
        inputBarView.recommitCardCornerRadius()
    }

    func setFlankingAccessoriesVisible(_ accessories: UnifiedToggleInputFlankingAccessories) {
        inputBarView.setFlankingAccessoriesVisible(accessories)
    }

    func prepareForOmnibarEditingShow() {
        inputBarView.prepareForOmnibarEditingShow()
    }

    func prepareForOmnibarMaterialTransition(duration: TimeInterval) {
        inputBarView.prepareForOmnibarMaterialTransition(duration: duration)
    }

    func stageToolbar(for mode: TextEntryMode) {
        inputBarView.stageToolbar(for: mode)
    }

    func applyOmnibarEditingShowPose() {
        inputBarView.applyOmnibarEditingShowPose()
    }

    func applyOmnibarEditingDismissPose(matchingPill: UnifiedToggleInputView.OmnibarMatchedInsets?) {
        inputBarView.applyOmnibarEditingDismissPose(matchingPill: matchingPill)
    }

    /// Starts the back control from the resting card's pose, so `revealInlineDismiss()` can grow it in.
    func stageInlineDismissAsResting() {
        inputBarView.stageInlineDismissAsResting()
    }

    /// Call inside an animation block: the back control fades in as the toggle makes room for it.
    func revealInlineDismiss() {
        inputBarView.revealInlineDismiss()
    }

    func transitionGlassToEmbeddedOmnibar(backgroundColor: UIColor) {
        inputBarView.transitionGlassToEmbeddedOmnibar(backgroundColor: backgroundColor)
    }

    func restoreGlassAfterOmnibarTransition() {
        inputBarView.restoreGlassAfterOmnibarTransition()
    }

    func finalizeOmnibarEditingDismiss(restingOnNewTabPage: Bool = false) {
        inputBarView.finalizeOmnibarEditingDismiss(restingOnNewTabPage: restingOnNewTabPage)
    }

    var omnibarPillWindowFrame: CGRect? {
        get { inputBarView.omnibarPillWindowFrame }
        set { inputBarView.omnibarPillWindowFrame = newValue }
    }

    func captureOmnibarMatchedInsets() {
        inputBarView.captureOmnibarMatchedInsets()
    }

    func setInputMode(_ mode: TextEntryMode, animated: Bool) {
        let frames = Thread.callStackSymbols.dropFirst().prefix(5).map { $0.split(separator: " ", omittingEmptySubsequences: true).dropFirst(3).first.map(String.init) ?? "" }
        Logger(subsystem: "com.duckduckgo.mobile.ios", category: "NTPJump").debug("setInputMode \(String(describing: mode), privacy: .public) animated=\(animated) inherited=\(UIView.inheritedAnimationDuration) viewH=\(self.view.bounds.height) callers=\(frames.joined(separator: " < "), privacy: .public)")
        inputBarView.setInputMode(mode, animated: animated)
    }

    func switchKeyboardAhead(to mode: TextEntryMode) -> Bool {
        inputBarView.switchKeyboardAhead(to: mode)
    }

    func cancelKeyboardAhead() {
        inputBarView.cancelKeyboardAhead()
    }

    func performInputModeChanges(_ changes: () -> Void) {
        inputBarView.performInputModeChanges(changes)
        notifyHeightDidChange()
    }

    func setSelectedInputMode(_ mode: TextEntryMode, animated: Bool) {
        inputBarView.setSelectedInputMode(mode, animated: animated)
    }

    func selectAllText() {
        inputBarView.selectAllText()
    }

    var placeholderWindowX: CGFloat? { inputBarView.placeholderWindowX }

    var defaultPlaceholderColor: UIColor { inputBarView.defaultPlaceholderColor }

    var placeholderTextColor: UIColor {
        get { inputBarView.placeholderTextColor }
        set { inputBarView.placeholderTextColor = newValue }
    }

    func animatePlaceholderColorTransition(from: UIColor, to color: UIColor, duration: TimeInterval) {
        inputBarView.animatePlaceholderColorTransition(from: from, to: color, duration: duration)
    }

    func setTextHorizontalShift(_ shift: CGFloat) {
        inputBarView.setTextHorizontalShift(shift)
    }

    @discardableResult
    func alignVisibleTextLeadingEdge(toWindowX windowX: CGFloat) -> CGFloat {
        inputBarView.alignVisibleTextLeadingEdge(toWindowX: windowX)
    }

    func updateToggleEnabled(_ enabled: Bool, showsToolbar: Bool) {
        handler.isToggleEnabled = enabled
        inputBarView.updateToggleEnabled(enabled, showsToolbar: showsToolbar)
    }

    func restartToggleSlideFromCurrentPosition() {
        inputBarView.restartToggleSlideFromCurrentPosition()
    }

    func setInactiveCardAppearance(_ inactive: Bool) {
        inputBarView.setInactiveCardAppearance(inactive)
    }

    func activateInput() {
        inputBarView.becomeFirstResponder()
    }

    func deactivateInput() {
        inputBarView.resignFirstResponder()
    }

    func refreshFireMode(fireMode: Bool) {
        inputBarView.refreshFireMode(fireMode: fireMode)
    }

    func setUsesNewTabPageCardBackground(_ usesNewTabPageCardBackground: Bool) {
        inputBarView.usesNewTabPageCardBackground = usesNewTabPageCardBackground
    }

    // MARK: - Page-Context Chip

    func bindPageContextChip(to viewModel: UnifiedToggleInputPageContextChipViewModel) {
        inputBarView.bindPageContextChip(to: viewModel)
    }

    func setSelectionContextChips(_ items: [(id: String, title: String, favicon: UIImage?)], onRemove: @escaping (String) -> Void) {
        inputBarView.setSelectionContextChips(items, onRemove: onRemove)
    }

    // MARK: - Lifecycle

    override func loadView() {
        let barView = inputBarView
        barView.delegate = self
        barView.onNeedsHierarchyLayout = { [weak self] in
            guard let self else { return }
            self.notifyHeightDidChange()
        }
        barView.onAttachmentRemoved = { [weak self] id, attachment, isUserInitiated in
            guard let self else { return }
            delegate?.unifiedToggleInputVC(self, didRemoveAttachment: id, attachment: attachment, isUserInitiated: isUserInitiated)
        }
        barView.onAttachmentsLayoutDidChange = { [weak self] in
            guard let self else { return }
            delegate?.unifiedToggleInputVCDidChangeAttachments(self)
        }
        barView.onInlineDismissTapped = { [weak self] in
            guard let self else { return }
            delegate?.unifiedToggleInputVCDidTapInlineDismiss(self)
        }
        barView.onAIChatShortcutTapped = { [weak self] in
            guard let self else { return }
            delegate?.unifiedToggleInputVCDidTapAIChatShortcut(self)
        }
        barView.onFooterPrimaryTapped = { [weak self] id in
            guard let self else { return }
            delegate?.unifiedToggleInputVC(self, didTapFooterPrimaryAction: id)
        }
        barView.onFooterDismissTapped = { [weak self] id in
            guard let self else { return }
            delegate?.unifiedToggleInputVC(self, didDismissFooter: id)
        }
        barView.onFooterLinkTapped = { [weak self] id, url in
            guard let self else { return }
            delegate?.unifiedToggleInputVC(self, didTapFooterLink: url, messageID: id)
        }
        barView.onFooterVisibilityChanged = { [weak self] ids in
            guard let self else { return }
            delegate?.unifiedToggleInputVC(self, didChangeFooterVisibility: ids)
        }
        let containerView = UnifiedToggleInputContainerView(inputView: barView)
        containerView.cardPosition = barView.cardPosition
        if let attachmentValidationMessage {
            containerView.showAttachmentValidationError(attachmentValidationMessage)
        }
        view = containerView
    }

    private func notifyHeightDidChange() {
        guard !inputBarView.isApplyingInputMode else { return }
        delegate?.unifiedToggleInputVCDidChangeHeight(self)
    }
}

// MARK: - UTIFooterPresenting

extension UnifiedToggleInputViewController: UTIFooterPresenting {

    func applyFooterMessages(_ messages: [UTIFooterItem]) {
        guard inputBarView.setFooterMessages(messages) else { return }
        Logger.duckAIUsageWarnings.debug("[UsageWarnings] pushing new bar height to host")
        notifyHeightDidChange()
        if !inputBarView.isApplyingInputMode {
            view.superview?.layoutIfNeeded()
        }
    }

    func clearPendingFooterMessage() {
        inputBarView.clearPendingFooterMessage()
    }
}

// MARK: - UnifiedToggleInputViewDelegate

extension UnifiedToggleInputViewController: UnifiedToggleInputViewDelegate {

    func unifiedToggleInputViewDidTapWhileCollapsed(_ view: UnifiedToggleInputView) {
        delegate?.unifiedToggleInputVCDidTapWhileCollapsed(self)
    }

    func unifiedToggleInputViewDidRequestSubmitCurrentInput(_ view: UnifiedToggleInputView) {
        delegate?.unifiedToggleInputVCDidRequestSubmitCurrentInput(self)
    }

    func unifiedToggleInputViewDidSubmitText(_ view: UnifiedToggleInputView, text: String, mode: TextEntryMode, trigger: TextSubmissionTrigger) {
        delegate?.unifiedToggleInputVC(self, didSubmitText: text, mode: mode, trigger: trigger)
    }

    func unifiedToggleInputViewDidChangeText(_ view: UnifiedToggleInputView, text: String) {
        delegate?.unifiedToggleInputVC(self, didChangeText: text)
    }

    func unifiedToggleInputViewDidChangeMode(_ view: UnifiedToggleInputView, mode: TextEntryMode) {
        delegate?.unifiedToggleInputVC(self, didChangeMode: mode)
    }

    func unifiedToggleInputView(_ view: UnifiedToggleInputView, isDraggingToggle isDragging: Bool) {
        delegate?.unifiedToggleInputVC(self, isDraggingToggle: isDragging)
    }

    func unifiedToggleInputViewDidClearSelectedTool(_ view: UnifiedToggleInputView) {
        delegate?.unifiedToggleInputVCDidClearSelectedTool(self)
    }

    func unifiedToggleInputViewDidTapFire(_ view: UnifiedToggleInputView) {
        delegate?.unifiedToggleInputVCDidTapFire(self)
    }

    func unifiedToggleInputViewDidTapAppMenu(_ view: UnifiedToggleInputView) {
        delegate?.unifiedToggleInputVCDidTapAppMenu(self)
    }

    func unifiedToggleInputViewDidLongPressAppMenu(_ view: UnifiedToggleInputView) {
        delegate?.unifiedToggleInputVCDidLongPressAppMenu(self)
    }

    func unifiedToggleInputViewDidTapReturnKey(_ view: UnifiedToggleInputView) {
        delegate?.unifiedToggleInputVCDidTapReturnKey(self)
    }

    func unifiedToggleInputViewDidShowModelPicker(_ view: UnifiedToggleInputView) {
        delegate?.unifiedToggleInputVCDidShowModelPicker(self)
    }

    func unifiedToggleInputViewDidShowReasoningPicker(_ view: UnifiedToggleInputView) {
        delegate?.unifiedToggleInputVCDidShowReasoningPicker(self)
    }

    func unifiedToggleInputViewDidShowAttachMenu(_ view: UnifiedToggleInputView) {
        delegate?.unifiedToggleInputVCDidShowAttachMenu(self)
    }
}

private final class UnifiedToggleInputContainerView: UIView {

    private enum Metrics {
        static let bannerHeight: CGFloat = 48
        static let bannerSpacing: CGFloat = 8
        static let topBannerHorizontalMargin: CGFloat = 16
        static let bottomBannerHorizontalMargin: CGFloat = 12
    }

    var cardPosition: UnifiedToggleInputCardPosition = .bottom {
        didSet {
            guard cardPosition != oldValue else { return }
            applyBannerPlacement()
        }
    }

    private let unifiedInputView: UnifiedToggleInputView
    private let errorBannerView = UnifiedToggleInputAttachmentErrorBannerView()

    private var isBannerVisible = false
    private var bannerHeightConstraint: NSLayoutConstraint!
    private var inputTopToContainerConstraint: NSLayoutConstraint!
    private var inputBottomToContainerConstraint: NSLayoutConstraint!
    private var bannerTopToContainerConstraint: NSLayoutConstraint!
    private var bannerBottomToContainerConstraint: NSLayoutConstraint!
    private var bannerTopToInputConstraint: NSLayoutConstraint!
    private var bannerBottomToInputConstraint: NSLayoutConstraint!
    private var bannerLeadingConstraint: NSLayoutConstraint!
    private var bannerTrailingConstraint: NSLayoutConstraint!

    init(inputView: UnifiedToggleInputView) {
        self.unifiedInputView = inputView
        super.init(frame: .zero)
        setupUI()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func showAttachmentValidationError(_ message: String) {
        errorBannerView.message = message
        isBannerVisible = true
        errorBannerView.isHidden = false
        applyBannerPlacement()
    }

    func clearAttachmentValidationError() {
        isBannerVisible = false
        applyBannerPlacement()
        errorBannerView.isHidden = true
    }
}

private extension UnifiedToggleInputContainerView {

    func setupUI() {
        backgroundColor = .clear
        addSubview(unifiedInputView)
        addSubview(errorBannerView)
        unifiedInputView.translatesAutoresizingMaskIntoConstraints = false
        errorBannerView.translatesAutoresizingMaskIntoConstraints = false
        errorBannerView.isHidden = true

        bannerHeightConstraint = errorBannerView.heightAnchor.constraint(equalToConstant: 0)
        inputTopToContainerConstraint = unifiedInputView.topAnchor.constraint(equalTo: topAnchor)
        inputBottomToContainerConstraint = unifiedInputView.bottomAnchor.constraint(equalTo: bottomAnchor)
        bannerTopToContainerConstraint = errorBannerView.topAnchor.constraint(equalTo: topAnchor)
        bannerBottomToContainerConstraint = errorBannerView.bottomAnchor.constraint(equalTo: bottomAnchor)
        bannerTopToInputConstraint = errorBannerView.topAnchor.constraint(equalTo: unifiedInputView.bottomAnchor, constant: Metrics.bannerSpacing)
        bannerBottomToInputConstraint = errorBannerView.bottomAnchor.constraint(equalTo: unifiedInputView.topAnchor, constant: -Metrics.bannerSpacing)
        bannerLeadingConstraint = errorBannerView.leadingAnchor.constraint(equalTo: safeAreaLayoutGuide.leadingAnchor)
        bannerTrailingConstraint = errorBannerView.trailingAnchor.constraint(equalTo: safeAreaLayoutGuide.trailingAnchor)

        // Pin content horizontally to the safe area so the card and its flanking buttons clear the
        // Dynamic Island in landscape; the horizontal safe-area inset is 0 in portrait and on iPad.
        NSLayoutConstraint.activate([
            unifiedInputView.leadingAnchor.constraint(equalTo: safeAreaLayoutGuide.leadingAnchor),
            unifiedInputView.trailingAnchor.constraint(equalTo: safeAreaLayoutGuide.trailingAnchor),
            bannerLeadingConstraint,
            bannerTrailingConstraint,
            bannerHeightConstraint,
        ])

        applyBannerPlacement()
    }

    func applyBannerPlacement() {
        NSLayoutConstraint.deactivate([
            inputTopToContainerConstraint,
            inputBottomToContainerConstraint,
            bannerTopToContainerConstraint,
            bannerBottomToContainerConstraint,
            bannerTopToInputConstraint,
            bannerBottomToInputConstraint,
        ])

        bannerHeightConstraint.constant = isBannerVisible ? Metrics.bannerHeight : 0
        let horizontalMargin = cardPosition == .top ? Metrics.topBannerHorizontalMargin : Metrics.bottomBannerHorizontalMargin
        bannerLeadingConstraint.constant = horizontalMargin
        bannerTrailingConstraint.constant = -horizontalMargin

        if !isBannerVisible {
            NSLayoutConstraint.activate([
                inputTopToContainerConstraint,
                inputBottomToContainerConstraint,
                bannerTopToContainerConstraint,
            ])
            return
        }

        switch cardPosition {
        case .top:
            NSLayoutConstraint.activate([
                inputTopToContainerConstraint,
                bannerTopToInputConstraint,
                bannerBottomToContainerConstraint,
            ])
        case .bottom:
            NSLayoutConstraint.activate([
                bannerTopToContainerConstraint,
                bannerBottomToInputConstraint,
                inputBottomToContainerConstraint,
            ])
        }
    }
}

private final class UnifiedToggleInputAttachmentErrorBannerView: UIView {

    var message: String? {
        get { messageLabel.text }
        set { messageLabel.text = newValue }
    }

    private let iconView: UIImageView = {
        let imageView = UIImageView(image: DesignSystemImages.Glyphs.Size24.alertRecolorable)
        imageView.translatesAutoresizingMaskIntoConstraints = false
        imageView.contentMode = .scaleAspectFit
        return imageView
    }()

    private let messageLabel: UILabel = {
        let label = UILabel()
        label.translatesAutoresizingMaskIntoConstraints = false
        label.font = UIFont.daxCaption1()
        label.adjustsFontForContentSizeCategory = true
        label.numberOfLines = 2
        label.textColor = UIColor(designSystemColor: .textPrimary)
        return label
    }()

    override init(frame: CGRect) {
        super.init(frame: frame)
        setupUI()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func traitCollectionDidChange(_ previousTraitCollection: UITraitCollection?) {
        super.traitCollectionDidChange(previousTraitCollection)
        if traitCollection.hasDifferentColorAppearance(comparedTo: previousTraitCollection) {
            applyColors()
        }
    }
}

private extension UnifiedToggleInputAttachmentErrorBannerView {

    enum Metrics {
        static let cornerRadius: CGFloat = 24
        static let horizontalPadding: CGFloat = 18
        static let iconSize: CGFloat = 24
        static let iconTextSpacing: CGFloat = 12
    }

    func setupUI() {
        layer.cornerRadius = Metrics.cornerRadius
        layer.cornerCurve = .continuous
        clipsToBounds = true
        accessibilityTraits = .staticText

        addSubview(iconView)
        addSubview(messageLabel)

        NSLayoutConstraint.activate([
            iconView.leadingAnchor.constraint(equalTo: leadingAnchor, constant: Metrics.horizontalPadding),
            iconView.centerYAnchor.constraint(equalTo: centerYAnchor),
            iconView.widthAnchor.constraint(equalToConstant: Metrics.iconSize),
            iconView.heightAnchor.constraint(equalToConstant: Metrics.iconSize),

            messageLabel.leadingAnchor.constraint(equalTo: iconView.trailingAnchor, constant: Metrics.iconTextSpacing),
            messageLabel.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -Metrics.horizontalPadding),
            messageLabel.centerYAnchor.constraint(equalTo: centerYAnchor),
        ])

        applyColors()
    }

    func applyColors() {
        backgroundColor = UIColor(singleUseColor: .unifiedToggleInputAttachmentErrorBannerBackground)
        iconView.tintColor = UIColor(singleUseColor: .unifiedToggleInputAttachmentErrorIcon)
        messageLabel.textColor = UIColor(singleUseColor: .unifiedToggleInputAttachmentErrorText)
    }
}
