//
//  UnifiedToggleInputView.swift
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
import DesignResourcesKit
import DesignResourcesKitIcons
import UIComponents
import os.log
import UIKit

// MARK: - Delegate Protocol

/// Delegate protocol for handling interactions with the unified toggle input composite view.
protocol UnifiedToggleInputViewDelegate: AnyObject {
    func unifiedToggleInputViewDidTapWhileCollapsed(_ view: UnifiedToggleInputView)
    func unifiedToggleInputViewDidRequestSubmitCurrentInput(_ view: UnifiedToggleInputView)
    func unifiedToggleInputViewDidSubmitText(_ view: UnifiedToggleInputView, text: String, mode: TextEntryMode, trigger: TextSubmissionTrigger)
    func unifiedToggleInputViewDidChangeText(_ view: UnifiedToggleInputView, text: String)
    func unifiedToggleInputViewDidChangeMode(_ view: UnifiedToggleInputView, mode: TextEntryMode)
    func unifiedToggleInputView(_ view: UnifiedToggleInputView, isDraggingToggle isDragging: Bool)
    func unifiedToggleInputViewDidClearSelectedTool(_ view: UnifiedToggleInputView)
    func unifiedToggleInputViewDidTapFire(_ view: UnifiedToggleInputView)
    func unifiedToggleInputViewDidTapAppMenu(_ view: UnifiedToggleInputView)
    func unifiedToggleInputViewDidLongPressAppMenu(_ view: UnifiedToggleInputView)
    func unifiedToggleInputViewDidTapReturnKey(_ view: UnifiedToggleInputView)
    func unifiedToggleInputViewDidShowModelPicker(_ view: UnifiedToggleInputView)
    func unifiedToggleInputViewDidShowReasoningPicker(_ view: UnifiedToggleInputView)
    func unifiedToggleInputViewDidShowAttachMenu(_ view: UnifiedToggleInputView)
}

// MARK: - Card Position

/// Controls which corners are rounded and which direction shadows cast when expanded.
enum UnifiedToggleInputCardPosition {
    /// Bottom corners rounded, shadow downward (input at top of screen).
    case top
    /// Top corners rounded, shadow upward (input at bottom of screen, default).
    case bottom

    var isBottom: Bool { self == .bottom }
}

// MARK: - View

/// Composite input bar wrapping `SwitchBarTextEntryView` (text core), `UnifiedToggleInputToggleView`,
/// and `UnifiedToggleInputToolbarView`. Using `SwitchBarTextEntryView` directly ensures improvements
/// to the omnibar text input are automatically inherited here.
///
/// Supports collapsed (single-line) and expanded (text + tools toolbar) layout states.
final class UnifiedToggleInputView: UIView {

    /// Exposed so external chrome (e.g. the top-edge separator anchored outside the animating
    /// UTI hierarchy) can pin to the same Y this footer occupies. The `.aiTab(.collapsed)`
    /// display state renders the `.flanked` card layout, hence the flanked metrics in the body.
    static let aiTabCollapsedFooterHeight: CGFloat =
        Constants.flankedCardHeight
        + Constants.flankedCardTopMargin
        + Constants.flankedCardBottomMargin

    /// Gap under the card in both resting layouts: `.collapsed` and `.flanked` share it.
    static let restingCardBottomMargin: CGFloat = Constants.flankedCardBottomMargin

    // MARK: - Constants

    private enum Constants {
        // `.collapsed` layout — UTI mimics the regular omnibar pill so the snap between the two
        // surfaces reads as one continuous element.
        static let collapsedCardHeight: CGFloat = 44
        static var cardCornerRadiusCollapsed: CGFloat { OmniBarMetrics.cornerRadius }
        static let collapsedCardTopMargin: CGFloat = 10
        static let collapsedCardBottomMargin: CGFloat = 6
        // `.flanked` layout — 48pt capsule sized to match the fire/voice accessory height.
        static let flankedCardHeight: CGFloat = 48
        static let cardCornerRadiusFlanked: CGFloat = flankedCardHeight / 2
        // 6/6 symmetric margins keep the 48pt card vertically centred in the 60pt navigation
        // container regardless of cardPosition; the previous 10/6 split would have forced
        // auto-layout to break the bottom margin (10+48+6 = 64 > 60) and the card would render
        // shorter than the 48pt fire/voice buttons that flank it.
        static let flankedCardTopMargin: CGFloat = 6
        static let flankedCardBottomMargin: CGFloat = 6
        /// Outer horizontal padding for the whole `.flanked` row: the fire/menu accessory buttons'
        /// distance from the view edges, and the base inset the flanked-pill card is laid out from
        /// (see `flankedCardHorizontalInset`). Keeps the flanked input's left/right
        /// padding consistent end-to-end.
        static let flankedCardHorizontalMargin: CGFloat = 16
        static let cardVerticalMargin: CGFloat = 8
        static let cardHorizontalMarginExpanded: CGFloat = 16
        static let cardVerticalMarginBottom: CGFloat = 8
        /// Resting address-bar inset (`DefaultOmniBarView.Metrics.textAreaHorizontalPadding`). Used
        /// for the omnibar hand-off and for the focused card in the top/split session so the
        /// field doesn't shrink horizontally when editing begins.
        static let omnibarMatchingHorizontalMargin: CGFloat = 16
        static let cardCornerRadiusExpanded: CGFloat = 28
        static let toggleTopPadding: CGFloat = 8
        static let toggleBottomPadding: CGFloat = 9
        /// Bottom padding between the input content and the card edge when the AI tools
        /// toolbar is hidden. Slightly larger than the matching top gap so the cursor doesn't
        /// crowd the card's bottom curve in Search mode.
        static let inputBottomPadding: CGFloat = 10
        static let toggleHeight: CGFloat = 40
        static let toggleHorizontalPadding: CGFloat = 8
        static let animationDuration: TimeInterval = 0.25
        static let dismissToggleFadeDuration: TimeInterval = 0.18
        static let toggleDisabledSearchTopPadding: CGFloat = 6
        static let toolbarHeight: CGFloat = 56
        static let expandedBorderWidth: CGFloat = 0.5
        static let inlineDismissSize: CGFloat = 40
        static let inlineDismissLeadingPadding: CGFloat = 8
        static let toggleInlineDismissSpacing: CGFloat = 8
        static let aiTabCollapsedAccessorySize: CGFloat = 48
        static let aiTabExpandedInputTopPadding: CGFloat = 9
        static let aiTabExpandedInputBottomPadding: CGFloat = 6
        static let aiTabExpandedWithToggleInputTopPadding: CGFloat = 0
        /// Spacing between the inline dismiss button and the field's leading content when the
        /// dismiss shares the field row (toggle disabled, top position).
        static let fieldRowInlineDismissSpacing: CGFloat = 4

        static let footerContentFadeDelay: TimeInterval = 0.06
        static let footerContentFadeDuration: TimeInterval = 0.15

        static let editDisclaimerOverlap: CGFloat = 44
        static let editDisclaimerTopGap: CGFloat = 12
        static let editDisclaimerIconSize: CGFloat = 16
        static let editDisclaimerIconTextGap: CGFloat = 12
        static let editDisclaimerContentLeading: CGFloat = 20
        static let editDisclaimerContentBottom: CGFloat = 12

        /// Leading constant for the toggle when the inline dismiss button shares the top row.
        static var toggleLeadingWithInlineDismiss: CGFloat {
            inlineDismissLeadingPadding + inlineDismissSize + toggleInlineDismissSpacing
        }

        /// Leading constant for the text entry field when the inline dismiss shares the field row.
        static var textEntryViewLeadingWithInlineDismiss: CGFloat {
            inlineDismissLeadingPadding + inlineDismissSize + fieldRowInlineDismissSpacing
        }

        static let allCorners: CACornerMask = [.layerMinXMinYCorner, .layerMaxXMinYCorner, .layerMinXMaxYCorner, .layerMaxXMaxYCorner]
        static let aiTabCollapsedAccessorySpacing: CGFloat = 8
        // Fire / voice fade in once the pill has finished shrinking into its flanked frame.
        static let aiTabCollapsedAccessoryFadeDelay: TimeInterval = 0.18
        static let aiTabCollapsedAccessoryFadeDuration: TimeInterval = 0.12
        // Subtler than the fire button (0.16) to match the visual weight of top-toolbar elements.
        static let aiTabCollapsedMenuButtonShadowOpacity: Float = 0.04
        static let aiTabCollapsedMenuButtonDisabledShadowOpacity: Float = 0.0
    }

    // MARK: - Hit Testing

    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        if isInputFrozenForInitialPromptPreparation && cardView.frame.contains(point) { return self }
        let result = super.hitTest(point, with: event)
        return result == self ? nil : result
    }

    // MARK: - Properties

    weak var delegate: UnifiedToggleInputViewDelegate?

    var cardPosition: UnifiedToggleInputCardPosition = .bottom {
        didSet {
            guard cardPosition != oldValue else { return }
            refreshInlineDismissPresentation()
            guard isExpanded else { return }
            cardView.layer.maskedCorners = Constants.allCorners
        }
    }

    /// When true, the inline dismiss (back chevron) and its reserved layout slot are
    /// suppressed regardless of which layout the view is in.
    var isInlineDismissHidden: Bool = false {
        didSet {
            guard isInlineDismissHidden != oldValue else { return }
            refreshInlineDismissPresentation()
        }
    }

    /// True when hosted by a Duck.ai tab. Drives the extra 3pt above/below the text view while
    /// expanded. Set before `setInputMode`/`applyCardLayout` so the layout pass reads it.
    var isAITab: Bool = false {
        didSet {
            textEntryView.usesFloatingAIStopButtonSpacing = hasFloatingInputGlass && isAITab
            if isAITab != oldValue {
                updateFooterSurface()
            }
        }
    }

    var text: String {
        get { handler.currentText }
        set { textEntryView.setQueryText(newValue) }
    }

    /// See `SwitchBarTextEntryView.applyDismissSnapshot`.
    func applyDismissSnapshot(_ snapshot: UTIDismissSnapshot) {
        textEntryView.applyDismissSnapshot(snapshot)
        // Toggle pill fades over the full dismiss with easeOut, leaving the labels visible
        // near the end; run a quick fade so they're gone well before UTI lands on the omnibar.
        UIView.animate(withDuration: Constants.dismissToggleFadeDuration,
                       delay: 0,
                       options: [.curveEaseOut, .beginFromCurrentState],
                       animations: { [weak self] in
            self?.toggleView.alpha = 0
        })
    }

    func refreshPlaceholderForCurrentMode() {
        textEntryView.refreshPlaceholderForCurrentMode()
    }

    func crossfadePlaceholder(to state: AIChatPlaceholderState) {
        textEntryView.crossfadePlaceholder(to: state)
    }

    var inputMode: TextEntryMode {
        handler.currentToggleState
    }

    func insertNewlineAtCursor() {
        textEntryView.insertNewlineAtCursor()
    }

    func prepareToolbarSubmitStyleForDismissal() {
        toolsToolbar.prepareForToolbarVisibilityChange(showToolbar: false)
    }

    private(set) var isExpanded = false
    private var currentLayout: UnifiedToggleInputCardLayout = .collapsed

    var toolbarVoiceButton: UnifiedToggleInputVoiceButton = .hidden {
        didSet { toolsToolbar.voiceButton = toolbarVoiceButton }
    }

    var isToolbarSubmitBlockedByRecoveryCard: Bool = false {
        didSet { toolsToolbar.isSubmitBlockedByRecoveryCard = isToolbarSubmitBlockedByRecoveryCard }
    }

    var tabAttachmentsRequirePromptText = false {
        didSet { updateSubmitButtonAvailability() }
    }

    var isPreparingInitialPrompt: Bool = false {
        didSet { toolsToolbar.isPreparingInitialPrompt = isPreparingInitialPrompt }
    }

    func setLongPressImageLoading(_ isLoading: Bool) {
        attachmentsStrip.setLongPressImageLoading(isLoading)
    }

    var isInputFrozenForInitialPromptPreparation = false {
        didSet {
            guard oldValue != isInputFrozenForInitialPromptPreparation else { return }
            textEntryView.isInputFrozen = isInputFrozenForInitialPromptPreparation
            for view in [toggleView, textEntryView, attachmentsStrip, toolsToolbar, inlineDismissButton] {
                view.accessibilityElementsHidden = isInputFrozenForInitialPromptPreparation
            }
            cardView.isAccessibilityElement = isInputFrozenForInitialPromptPreparation
            cardView.accessibilityLabel = isInputFrozenForInitialPromptPreparation
                ? UserText.aiChatToolbarSubmitButtonAccessibilityLabel : nil
            cardView.accessibilityTraits = isInputFrozenForInitialPromptPreparation ? [.notEnabled] : []
            frozenInputOverlay.isHidden = !isInputFrozenForInitialPromptPreparation
        }
    }

    var isPromptOverLimit: Bool = false {
        didSet { toolsToolbar.isSubmitBlockedByPromptLength = isPromptOverLimit }
    }

    var isInputBlockedByUsageLimit: Bool = false {
        didSet { toolsToolbar.isInputBlockedByUsageLimit = isInputBlockedByUsageLimit }
    }

    var isGenerating: Bool = false {
        didSet { toolsToolbar.isGenerating = isGenerating }
    }

    var modelName: String {
        get { toolsToolbar.modelName }
        set { toolsToolbar.modelName = newValue }
    }

    var modelIcon: UIImage? {
        get { toolsToolbar.modelIcon }
        set { toolsToolbar.modelIcon = newValue }
    }

    var modelPickerMenu: UIMenu? {
        get { toolsToolbar.modelPickerMenu }
        set { toolsToolbar.modelPickerMenu = newValue }
    }

    @discardableResult
    func presentModelPickerMenu() -> Bool {
        toolsToolbar.presentModelPickerMenu()
    }
    
    @discardableResult
    func presentReasoningPickerMenu() -> Bool {
        toolsToolbar.presentReasoningPickerMenu()
    }

    var toolsMenu: UIMenu? {
        get { toolsToolbar.toolsMenu }
        set { toolsToolbar.toolsMenu = newValue }
    }

    var attachmentMenu: UIMenu? {
        get { toolsToolbar.attachmentMenu }
        set { toolsToolbar.attachmentMenu = newValue }
    }

    weak var attachmentPasteHandler: AttachmentPasteHandling? {
        get { textEntryView.attachmentPasteHandler }
        set { textEntryView.attachmentPasteHandler = newValue }
    }

    weak var mentionHandler: TextEntryMentionHandling? {
        get { textEntryView.mentionHandler }
        set { textEntryView.mentionHandler = newValue }
    }

    var reasoningPickerMenu: UIMenu? {
        get { toolsToolbar.reasoningPickerMenu }
        set { toolsToolbar.reasoningPickerMenu = newValue }
    }

    var isModelChipHidden: Bool {
        get { toolsToolbar.isModelChipHidden }
        set { toolsToolbar.isModelChipHidden = newValue }
    }

    var isModelChipMenuIndicatorHidden: Bool {
        get { toolsToolbar.isModelChipMenuIndicatorHidden }
        set { toolsToolbar.isModelChipMenuIndicatorHidden = newValue }
    }

    var selectedTool: AIChatRAGTool? {
        get { toolsToolbar.selectedTool }
        set { toolsToolbar.selectedTool = newValue }
    }

    var selectedReasoningMode: AIChatReasoningMode? {
        get { toolsToolbar.selectedReasoningMode }
        set { toolsToolbar.selectedReasoningMode = newValue }
    }

    var usesSimplifiedPromptBox: Bool {
        get { toolsToolbar.usesSimplifiedPromptBox }
        set { toolsToolbar.usesSimplifiedPromptBox = newValue }
    }

    var isToolsButtonHidden: Bool {
        get { toolsToolbar.isToolsButtonHidden }
        set { toolsToolbar.isToolsButtonHidden = newValue }
    }

    var isReasoningButtonHidden: Bool {
        get { toolsToolbar.isReasoningButtonHidden }
        set { toolsToolbar.isReasoningButtonHidden = newValue }
    }

    var isToolbarReturnKeyHidden: Bool {
        get { toolsToolbar.isReturnKeyHidden }
        set { toolsToolbar.isReturnKeyHidden = newValue }
    }

    /// Caps the text field so the whole card fits within `available` height (the gap above the
    /// keyboard in landscape); nil lifts the cap. Chrome is constant, so the field's ceiling is
    /// the budget minus chrome, and it scrolls beyond that.
    func setAvailableExpandedHeight(_ available: CGFloat?) {
        guard let available else {
            textEntryView.externalMaxHeightCap = nil
            return
        }
        layoutIfNeeded()
        guard bounds.height > 0 else { return }
        let chrome = bounds.height - textEntryView.bounds.height
        textEntryView.externalMaxHeightCap = available - chrome
    }

    /// Called inside animation blocks when a hierarchy-wide layout pass is needed
    /// so that sibling views (e.g. the content container) animate in sync.
    /// The owning view controller sets this.
    var onNeedsHierarchyLayout: (() -> Void)?
    var onAttachmentsLayoutDidChange: (() -> Void)?

    private var isApplyingDismissPose = false
    private(set) var isApplyingInputMode = false

    func performInputModeChanges(_ changes: () -> Void) {
        isApplyingInputMode = true
        defer { isApplyingInputMode = false }
        changes()
    }

    private func requestHierarchyLayout() {
        guard !isApplyingDismissPose else { return }
        onNeedsHierarchyLayout?()
    }

    var isVoiceSearchAvailable = false {
        didSet { handler.isVoiceSearchEnabled = isVoiceSearchAvailable }
    }

    var aiChatShortcutEmptyInputMenu: UIMenu? {
        get { textEntryView.aiChatShortcutEmptyInputMenu }
        set { textEntryView.aiChatShortcutEmptyInputMenu = newValue }
    }

    var shouldBeginTextInput: (() -> Bool)? {
        get { textEntryView.shouldBeginTextInput }
        set { textEntryView.shouldBeginTextInput = newValue }
    }

    var usesOmnibarMargins: Bool = false

    /// Side gap of the resting row (`.collapsed` and `.flanked`: the card and its flanking buttons) from this
    /// view's edges. nil keeps the 16pt defaults. Never touches `.expanded` or the omnibar hand-off pose.
    var restingSideMargin: CGFloat? {
        didSet {
            guard restingSideMargin != oldValue else { return }
            applyRestingSideMargin()
        }
    }

    private(set) var isToggleEnabled: Bool

    var handlerIsTopBarPosition: Bool {
        get { handler.isTopBarPosition }
        set {
            guard handler.isTopBarPosition != newValue else { return }
            handler.updateBarPosition(isTop: newValue)
            textEntryView.updatePoseForCurrentState()
        }
    }

    // MARK: - Attachment Callbacks

    var onAttachmentRemoved: ((UUID, UnifiedToggleInputAttachment, Bool) -> Void)?
    var onAttachmentTapped: ((UUID) -> Void)?
    var onInlineDismissTapped: (() -> Void)?
    var onAIChatShortcutTapped: (() -> Void)?
    var onFooterPrimaryTapped: ((UTIFooterItem.ID) -> Void)?
    var onFooterDismissTapped: ((UTIFooterItem.ID) -> Void)?
    var onFooterLinkTapped: ((UTIFooterItem.ID, URL) -> Void)?
    /// The footer card entering or leaving the bottom slot, i.e. actually appearing on screen.
    var onFooterVisibilityChanged: (([UTIFooterItem.ID]) -> Void)?

    // MARK: - Attachment API

    var isImageButtonHidden: Bool {
        get { toolsToolbar.isImageButtonHidden }
        set { toolsToolbar.isImageButtonHidden = newValue }
    }

    func setEditMode(_ editing: Bool, showsReplaceDisclaimer: Bool) {
        toolsToolbar.isEditing = editing
        setEditReplaceDisclaimerCardVisible(showsReplaceDisclaimer)
    }

    private func setEditReplaceDisclaimerCardVisible(_ visible: Bool) {
        editReplaceDisclaimerCard.isHidden = !visible
        renderFooterMessages(expanded: isExpanded)
    }

    // MARK: - Footer Warning Card

    private enum BottomCardSlot {
        case none
        case editDisclaimer
        case footer
    }

    private var bottomCardSlot: BottomCardSlot = .none
    private var pendingFooterMessages: [UTIFooterItem] = []
    private var renderedFooterMessages: [UTIFooterItem] = []
    private var reportedFooterIDs: [UTIFooterItem.ID] = []
    private var isFooterPresentationActive = false

    func setFooterPresentationActive(_ active: Bool) {
        isFooterPresentationActive = active
        reportFooterVisibility()
    }

    private func reportFooterVisibility() {
        let ids = isFooterPresentationActive && window != nil && bottomCardSlot == .footer ? renderedFooterMessages.map(\.id) : []
        guard ids != reportedFooterIDs else { return }
        reportedFooterIDs = ids
        onFooterVisibilityChanged?(ids)
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        reportFooterVisibility()
    }

    @discardableResult
    func setFooterMessages(_ messages: [UTIFooterItem]) -> Bool {
        pendingFooterMessages = messages
        return renderFooterMessages(expanded: isExpanded)
    }

    func clearPendingFooterMessage() {
        pendingFooterMessages = []
    }

    private func applyFooterForCardLayout(expanded: Bool) {
        renderFooterMessages(expanded: expanded)
    }

    @discardableResult
    private func renderFooterMessages(expanded: Bool) -> Bool {
        let messages = expanded ? pendingFooterMessages : []
        let messagesChanged = messages != renderedFooterMessages
        let wasVisible = bottomCardSlot == .footer
        if messagesChanged {
            let existingRows = Dictionary(uniqueKeysWithValues: zip(renderedFooterMessages.map(\.id), footerCard.arrangedSubviews))
            let previousMessages = renderedFooterMessages
            for (id, row) in existingRows where !messages.contains(where: { $0.id == id }) {
                footerCard.removeArrangedSubview(row)
                let duration = UIView.inheritedAnimationDuration
                if isApplyingInputMode && UIView.areAnimationsEnabled && duration > 0 {
                    row.translatesAutoresizingMaskIntoConstraints = true
                    UIView.animate(withDuration: duration) {
                        row.alpha = 0
                    } completion: { _ in
                        row.removeFromSuperview()
                    }
                } else {
                    row.removeFromSuperview()
                }
            }
            for (index, item) in messages.enumerated() {
                let existingRow = existingRows[item.id] as? UTIFooterCardView
                let row = existingRow ?? makeFooterRow(with: item.message)
                row.accessibilityIdentifier = "AIChat.Footer.Card.\(item.id)"
                row.isBelowAnotherCard = index > 0
                row.surface = footerSurface
                if !previousMessages.contains(item) {
                    existingRow?.configure(with: item.message, animateIcon: true)
                }
                row.onPrimaryTap = { [weak self] in self?.onFooterPrimaryTapped?(item.id) }
                row.onDismissTap = { [weak self] in self?.onFooterDismissTapped?(item.id) }
                row.onLinkTap = { [weak self] url in self?.onFooterLinkTapped?(item.id, url) }
                if existingRows[item.id] == nil, footerCard.bounds.width > 0 {
                    UIView.performWithoutAnimation {
                        let size = row.systemLayoutSizeFitting(
                            CGSize(width: footerCard.bounds.width, height: UIView.layoutFittingCompressedSize.height),
                            withHorizontalFittingPriority: .required,
                            verticalFittingPriority: .fittingSizeLevel
                        )
                        row.frame = CGRect(origin: .zero, size: size)
                        row.layoutIfNeeded()
                    }
                }
                if footerCard.arrangedSubviews.firstIndex(of: row) != index {
                    footerCard.removeArrangedSubview(row)
                    footerCard.insertArrangedSubview(row, at: index)
                }
                if existingRows[item.id] == nil && !UIAccessibility.isReduceMotionEnabled {
                    row.contentView.alpha = 0
                    UIView.animate(withDuration: Constants.footerContentFadeDuration,
                                   delay: Constants.footerContentFadeDelay,
                                   options: [.curveLinear, .beginFromCurrentState]) {
                        row.contentView.alpha = 1
                    }
                }
            }
            renderedFooterMessages = messages
            for row in footerCard.arrangedSubviews.reversed() { footerCard.bringSubviewToFront(row) }
        }
        let slot: BottomCardSlot = messages.isEmpty ? (editReplaceDisclaimerCard.isHidden ? .none : .editDisclaimer) : .footer
        applyBottomSlot(slot)
        editReplaceDisclaimerCard.alpha = slot == .editDisclaimer ? 1 : 0
        reportFooterVisibility()
        if !isApplyingInputMode {
            footerCard.layoutIfNeeded()
        }
        return wasVisible || !messages.isEmpty
    }

    private func makeFooterRow(with message: UTIFooterMessage) -> UTIFooterCardView {
        let animationsEnabled = UIView.areAnimationsEnabled
        UIView.setAnimationsEnabled(false)
        defer { UIView.setAnimationsEnabled(animationsEnabled) }
        let row = UTIFooterCardView()
        row.configure(with: message, animateIcon: false)
        return row
    }

    private func applyBottomSlot(_ slot: BottomCardSlot) {
        guard bottomCardSlot != slot else { return }
        NSLayoutConstraint.deactivate([
            cardBottomConstraint, cardEditBottomConstraint, cardFooterBottomConstraint,
            expandedShadowBottomConstraint, expandedShadowEditBottomConstraint, expandedShadowFooterBottomConstraint,
            footerCollapsedHeightConstraint
        ])
        bottomCardSlot = slot
        let hasFooter = slot == .footer
        cardBottomConstraint.isActive = slot == .none
        cardEditBottomConstraint.isActive = slot == .editDisclaimer
        cardFooterBottomConstraint.isActive = slot == .footer
        expandedShadowBottomConstraint.isActive = slot == .none
        expandedShadowEditBottomConstraint.isActive = slot == .editDisclaimer
        expandedShadowFooterBottomConstraint.isActive = hasFooter
        footerCollapsedHeightConstraint.isActive = !hasFooter
        footerCard.alpha = hasFooter ? 1 : 0
    }

    private static func makeEditReplaceDisclaimerCard() -> UIView {
        let card = UIView()
        card.translatesAutoresizingMaskIntoConstraints = false
        card.backgroundColor = UIColor(designSystemColor: .surfaceSecondary)
        card.layer.cornerRadius = Constants.cardCornerRadiusExpanded
        card.layer.maskedCorners = [.layerMinXMaxYCorner, .layerMaxXMaxYCorner]
        card.isUserInteractionEnabled = false
        card.isHidden = true

        let icon = UIImageView(image: DesignSystemImages.Glyphs.Size16.info)
        icon.tintColor = UIColor(designSystemColor: .textSecondary)
        icon.translatesAutoresizingMaskIntoConstraints = false
        icon.contentMode = .scaleAspectFit
        icon.setContentHuggingPriority(.required, for: .horizontal)
        icon.setContentCompressionResistancePriority(.required, for: .horizontal)

        let label = UILabel()
        label.translatesAutoresizingMaskIntoConstraints = false
        label.text = UserText.aiChatEditReplaceResponseDisclaimer
        label.font = .daxCaption1()
        label.textColor = UIColor(designSystemColor: .textSecondary)
        label.numberOfLines = 0
        label.adjustsFontForContentSizeCategory = true

        let stack = UIStackView(arrangedSubviews: [icon, label])
        stack.axis = .horizontal
        stack.alignment = .center
        stack.spacing = Constants.editDisclaimerIconTextGap
        stack.translatesAutoresizingMaskIntoConstraints = false
        card.addSubview(stack)

        NSLayoutConstraint.activate([
            icon.widthAnchor.constraint(equalToConstant: Constants.editDisclaimerIconSize),
            icon.heightAnchor.constraint(equalToConstant: Constants.editDisclaimerIconSize),
            stack.leadingAnchor.constraint(equalTo: card.leadingAnchor, constant: Constants.editDisclaimerContentLeading),
            stack.trailingAnchor.constraint(equalTo: card.trailingAnchor, constant: -Constants.editDisclaimerContentLeading),
            stack.topAnchor.constraint(equalTo: card.topAnchor, constant: Constants.editDisclaimerOverlap + Constants.editDisclaimerTopGap),
            stack.bottomAnchor.constraint(equalTo: card.bottomAnchor, constant: -Constants.editDisclaimerContentBottom),
        ])
        return card
    }

    var isImageButtonEnabled: Bool {
        get { toolsToolbar.isImageButtonEnabled }
        set { toolsToolbar.isImageButtonEnabled = newValue }
    }

    var currentAttachments: [UnifiedToggleInputAttachment] {
        attachmentsStrip.attachments
    }

    var isToolbarSubmitEnabled: Bool {
        toolsToolbar.isSubmitEnabled
    }

    func addAttachment(_ attachment: UnifiedToggleInputAttachment) {
        attachmentsStrip.addAttachment(attachment)
    }

    func replaceAttachment(id: UUID, with attachment: UnifiedToggleInputAttachment) {
        attachmentsStrip.replaceAttachment(id: id, with: attachment)
    }

    func removeAttachment(id: UUID) {
        attachmentsStrip.removeAttachment(id: id)
    }

    func removeAllAttachments() {
        attachmentsStrip.removeAllAttachments()
    }

    // MARK: - Page-Context Chip

    /// Driven directly rather than through a view model: unlike page context there is no auto-attach
    /// or navigation state to reconcile. `onRemove` receives the removed selection's id.
    func setSelectionContextChips(_ items: [(id: String, title: String, favicon: UIImage?)], onRemove: @escaping (String) -> Void) {
        attachmentsStrip.onSelectionContextRemove = onRemove
        attachmentsStrip.setSelectionContextChips(items)
    }

    func bindPageContextChip(to viewModel: UnifiedToggleInputPageContextChipViewModel) {
        pageContextChipCancellables.removeAll()
        attachmentsStrip.onPageContextRemove = { [weak viewModel] in viewModel?.tapToRemove() }
        attachmentsStrip.onPageContextTap = { [weak viewModel] in viewModel?.tapToAttach() }
        viewModel.$state
            .sink { [weak self] state in
                if let state {
                    self?.attachmentsStrip.setPageContextChipState(state)
                }
                self?.attachmentsStrip.setPageContextChipVisible(state != nil)
            }
            .store(in: &pageContextChipCancellables)
    }

    // MARK: - Components

    private let handler: UnifiedToggleInputHandler
    private let textEntryView: SwitchBarTextEntryView
    private var cancellables = Set<AnyCancellable>()
    private let newTabPageCustomizationStore = NewTabPageCustomizationStore()

    // MARK: - UI

    private let cardView = UIView()
    /// Places prototype: lets chrome outside the input hang below the card.
    var cardBottomAnchor: NSLayoutYAxisAnchor { cardView.bottomAnchor }
    /// Places prototype: room above the focused field for the floating ✕ and place switch.
    static var placesHeaderInset: CGFloat { DuckAIPlacesPrototype.isOn ? 52 : 0 }
    private let frozenInputOverlay = UIView()
    /// Places prototype: the page's favicon, or a magnifier while typing, at the start of the field.
    private let placesLeadingIcon = UIImageView()
    private var lastShowsFieldRowInlineDismiss = false
    private static let placesLeadingIconRoom: CGFloat = 26

    /// The field's own icons, faded against the resting omnibar's while the two hand over.
    func setPlacesFieldIconsAlpha(_ alpha: CGFloat) {
        placesLeadingIcon.alpha = alpha
        textEntryView.trailingButtonsAlpha = alpha
    }

    func setPlacesLeadingIcon(_ image: UIImage?, tinted: Bool) {
        guard placesLeadingIcon.image !== image else { return }
        if placesLeadingIcon.superview == nil { installPlacesLeadingIcon() }
        placesLeadingIcon.image = tinted ? image?.withRenderingMode(.alwaysTemplate) : image
        placesLeadingIcon.isHidden = image == nil
        applyTextEntryViewLeadingInset(showFieldRowInlineDismiss: lastShowsFieldRowInlineDismiss)
    }

    private func installPlacesLeadingIcon() {
        placesLeadingIcon.translatesAutoresizingMaskIntoConstraints = false
        placesLeadingIcon.contentMode = .scaleAspectFit
        placesLeadingIcon.tintColor = UIColor(designSystemColor: .iconsSecondary)
        placesLeadingIcon.layer.cornerRadius = 4
        placesLeadingIcon.clipsToBounds = true
        cardView.addSubview(placesLeadingIcon)
        NSLayoutConstraint.activate([
            placesLeadingIcon.leadingAnchor.constraint(equalTo: cardView.leadingAnchor, constant: 16),
            placesLeadingIcon.centerYAnchor.constraint(equalTo: textEntryView.centerYAnchor),
            placesLeadingIcon.widthAnchor.constraint(equalToConstant: 18),
            placesLeadingIcon.heightAnchor.constraint(equalToConstant: 18),
        ])
    }

    /// Edges of the visible input card, which sits inside this view's own padding. Content placed
    /// around the bar should align to these rather than to the view's edges.
    func cardFrame(in view: UIView) -> CGRect {
        cardView.convert(cardView.bounds, to: view)
    }

    var cardTopAnchor: NSLayoutYAxisAnchor { cardView.topAnchor }
    var cardLeadingAnchor: NSLayoutXAxisAnchor { cardView.leadingAnchor }
    var cardTrailingAnchor: NSLayoutXAxisAnchor { cardView.trailingAnchor }
    private let toggleView = UnifiedToggleInputToggleView()
    private lazy var inlineDismissButton: UIButton = Self.makeInlineDismissButton()
    private let attachmentsStrip: UnifiedToggleInputAttachmentsStripView
    private let toolsToolbar = UnifiedToggleInputToolbarView()

    private lazy var editReplaceDisclaimerCard = Self.makeEditReplaceDisclaimerCard()
    private let footerCard = UIStackView()
    private var pageContextChipCancellables = Set<AnyCancellable>()

    private lazy var aiTabCollapsedFireButton: UIButton = {
        let button = Self.makeAITabAccessoryButton(image: DesignSystemImages.Glyphs.Size24.fireSolid,
                                                   traitCollection: traitCollection,
                                                   usesFloatingAIChrome: usesFloatingUI)
        button.isHidden = true
        button.accessibilityLabel = UserText.actionForgetAll
        button.addTarget(self, action: #selector(fireTapped), for: .touchUpInside)
        return button
    }()

    /// The collapsed AI-tab fire button. Exposed for onboarding highlight and enable/disable targeting.
    var aiTabFireButton: UIButton { aiTabCollapsedFireButton }

    private lazy var aiTabCollapsedChatsButton: UIButton = {
        let button = Self.makeAITabAccessoryButton(image: DesignSystemImages.Glyphs.Size24.chats,
                                                   traitCollection: traitCollection,
                                                   usesFloatingAIChrome: usesFloatingUI)
        button.isHidden = true
        button.accessibilityLabel = UserText.aiChatHistorySidebarShowAccessibilityLabel
        return button
    }()

    /// The collapsed AI-tab Chats button; the host adds its action.
    var aiTabChatsButton: UIButton { aiTabCollapsedChatsButton }

    func setMenuAlertVisible(_ isVisible: Bool, animated: Bool) {
        aiTabCollapsedMenuButton.setMenuAlertVisible(isVisible, animated: animated)
    }

    private lazy var aiTabCollapsedMenuButton: UIButton = {
        let button = Self.makeAITabAccessoryButton(image: DesignSystemImages.Glyphs.Size24.menuHamburger,
                                                   traitCollection: traitCollection,
                                                   usesFloatingAIChrome: usesFloatingUI)
        button.isHidden = true
        button.accessibilityLabel = UserText.menuButtonHint
        button.addTarget(self, action: #selector(appMenuTapped), for: .touchUpInside)
        button.addGestureRecognizer(UILongPressGestureRecognizer(target: self, action: #selector(appMenuLongPressed)))
        return button
    }()

    @objc private func fireTapped() {
        delegate?.unifiedToggleInputViewDidTapFire(self)
    }

    @objc private func appMenuTapped() {
        delegate?.unifiedToggleInputViewDidTapAppMenu(self)
    }

    @objc private func appMenuLongPressed(_ sender: UILongPressGestureRecognizer) {
        guard sender.state == .began else { return }
        delegate?.unifiedToggleInputViewDidLongPressAppMenu(self)
    }

    // MARK: - Shadow

    // Pinned to cardView via Auto Layout; CompositeShadowView forwards cornerRadius/backgroundColor to its shadow sub-layers.
    private let expandedShadowView: CompositeShadowView = {
        let view = CompositeShadowView()
        view.translatesAutoresizingMaskIntoConstraints = false
        view.isUserInteractionEnabled = false
        view.isHidden = true
        return view
    }()
    private var glassCardBackgroundView: UIVisualEffectView?
    private var glassCardFireMode = false
    private var appliedGlassCardCornerRadius: CGFloat?
    private let usesFloatingUI: Bool

    private var hasFloatingInputGlass: Bool {
        if #available(iOS 26, *) {
            return usesFloatingUI
        }
        return false
    }

    // MARK: - Dynamic Colors

    private var cardShadowColor: CGColor {
        UIColor(designSystemColor: .shadowSecondary).cgColor
    }

    private var expandedBorderColor: CGColor {
        traitCollection.userInterfaceStyle == .dark
            ? UIColor.white.withAlphaComponent(0.12).cgColor
            : UIColor.black.withAlphaComponent(0.16).cgColor
    }

    private var expandedShadows: [CompositeShadowView.Shadow] {
        [
            .init(id: ShadowID.outer,
                  color: UIColor(designSystemColor: .shadowSecondary),
                  radius: 32,
                  offset: CGSize(width: 0, height: 8)),
            .init(id: ShadowID.rim,
                  color: UIColor(designSystemColor: .shadowTertiary),
                  radius: 16,
                  offset: CGSize(width: 0, height: 2)),
        ]
    }

    private var flankedShadows: [CompositeShadowView.Shadow] {
        [
            CompositeShadowView.Shadow.defaultLayer1.withID(ShadowID.outer),
            .init(id: ShadowID.rim,
                  color: UIColor(designSystemColor: .shadowSecondary),
                  radius: 6,
                  offset: CGSize(width: 0, height: 2)),
        ]
    }

    /// Mirrors `CompositeShadowView.applyDefaultShadow()` (used by the standard omnibar) so the
    /// UTI's composite shadow can morph to the omnibar's shape without a visible swap.
    private var omnibarMatchingShadows: [CompositeShadowView.Shadow] {
        [
            CompositeShadowView.Shadow.defaultLayer2.withID(ShadowID.outer),
            CompositeShadowView.Shadow.defaultLayer1.withID(ShadowID.rim),
        ]
    }

    /// Stable IDs so we can mutate shadows in place at runtime via `updateShadow(_:)`
    /// instead of reassigning `.shadows` (which recreates sublayers mid-animation).
    private enum ShadowID {
        static let outer = "outer"
        static let rim = "rim"
    }

    /// Window-space frame of the resting omnibar pill (`searchContainer`), captured at focus time.
    /// The bottom-position collapsed pose aligns to this so the UTI↔omnibar hand-off has no snap.
    /// Unused at the top position, which matches via fixed omnibar margins.
    var omnibarPillWindowFrame: CGRect?

    /// Card constraint constants that reproduce the resting omnibar pill at the bottom position.
    /// Cached at focus — when the container is laid out at its editing-start frame and the pill can
    /// be measured — so the symmetric dismiss can land back on the pill without re-measuring (the
    /// pill has been removed from the toolbar by then).
    private var cachedOmnibarMatchedInsets: OmnibarMatchedInsets?
    /// The insets are point offsets against the container's width, so they only describe the window
    /// size they were measured at — a rotation between focus and dismiss invalidates them.
    private var cachedOmnibarMatchedInsetsWindowSize: CGSize?
    private var hasValidCachedOmnibarMatchedInsets: Bool {
        cachedOmnibarMatchedInsets != nil && cachedOmnibarMatchedInsetsWindowSize == window?.bounds.size
    }
    /// Places prototype: the top field rests beside the place switch, narrower than the fixed omnibar margins assume.
    static var matchesMeasuredTopPill: Bool { DuckAIPlacesPrototype.isOn }
    private var omnibarMaterialTransitionBackgroundColor: UIColor?
    private var omnibarMaterialBackdropView: UIView?
    /// Opaque editing surface whose alpha crossfades over `omnibarMaterialBackdropView`.
    private var omnibarMaterialEditingFillView: UIView?
    private var omnibarMaterialTransitionDuration: TimeInterval = 0.25
    private var materialTransitionSavedExpandedShadowHidden: Bool?
    private var materialTransitionSavedCardShadowOpacity: Float?

    struct OmnibarMatchedInsets {
        let leading: CGFloat
        let trailing: CGFloat
        let bottom: CGFloat
        let height: CGFloat

        init(pillFrame: CGRect, hostBounds: CGRect) {
            leading = pillFrame.minX - hostBounds.minX
            trailing = pillFrame.maxX - hostBounds.maxX
            bottom = pillFrame.maxY - hostBounds.maxY
            height = pillFrame.height
        }
    }

    /// The collapsed pill's corner radius. The bottom floating omnibar renders as a capsule
    /// (radius = height / 2); the top omnibar uses the standard omnibar radius.
    private var collapsedCornerRadius: CGFloat {
        cardPosition == .bottom ? cardPinnedHeightConstraint.constant / 2 : Constants.cardCornerRadiusCollapsed
    }

    var usesNewTabPageCardBackground = false {
        didSet {
            guard oldValue != usesNewTabPageCardBackground else { return }
            applyFireModeAppearance(isFireTab: handler.isFireTab)
            updateFooterSurface()
        }
    }

    private var footerSurface: UTIFooterCardView.Surface {
        guard hasFloatingInputGlass else { return .standard }
        if isAITab { return .contrasting }
        return usesNewTabPageCardBackground ? .glass : .standard
    }

    private func updateFooterSurface() {
        let surface = footerSurface
        for case let row as UTIFooterCardView in footerCard.arrangedSubviews {
            row.surface = surface
        }
    }

    private func cardBackgroundColor(isFireTab: Bool) -> UIColor {
        if isFireTab {
            return UIColor(singleUseColor: .fireModeCardBackground)
        }
        guard usesNewTabPageCardBackground else {
            return UIColor(singleUseColor: .unifiedToggleInputCardBackground)
        }
        return newTabPageCustomizationStore.theme.cardBackgroundColor
    }

    // MARK: - Constraints

    private var cardTopConstraint: NSLayoutConstraint!
    private var cardLeadingConstraint: NSLayoutConstraint!
    private var cardLeadingFlankedConstraint: NSLayoutConstraint!
    private var cardTrailingConstraint: NSLayoutConstraint!
    private var cardTrailingFlankedConstraint: NSLayoutConstraint!
    private var cardBottomConstraint: NSLayoutConstraint!
    /// Fire and Chats from the leading edge, menu from the trailing edge.
    private var flankingButtonEdgeConstraints: [NSLayoutConstraint] = []
    private var cardEditBottomConstraint: NSLayoutConstraint!
    private var cardFooterBottomConstraint: NSLayoutConstraint!
    private var editDisclaimerBottomConstraint: NSLayoutConstraint!
    private var expandedShadowBottomConstraint: NSLayoutConstraint!
    private var expandedShadowEditBottomConstraint: NSLayoutConstraint!
    private var expandedShadowFooterBottomConstraint: NSLayoutConstraint!
    private var footerCollapsedHeightConstraint: NSLayoutConstraint!
    private var cardPinnedHeightConstraint: NSLayoutConstraint!
    private var toggleTopConstraint: NSLayoutConstraint!
    private var toggleLeadingConstraint: NSLayoutConstraint!
    private var toggleHeightConstraint: NSLayoutConstraint!
    private var inlineDismissTopConstraint: NSLayoutConstraint!
    private var inlineDismissCenterYConstraint: NSLayoutConstraint!
    private var inputTopConstraint: NSLayoutConstraint!
    private var inputBottomConstraint: NSLayoutConstraint!
    private var omnibarMatchedTextCenterYConstraint: NSLayoutConstraint!
    private var textEntryViewLeadingConstraint: NSLayoutConstraint!
    private var textEntryViewTrailingConstraint: NSLayoutConstraint!
    private var toolbarBottomConstraint: NSLayoutConstraint!
    private var attachmentsStripHeightConstraint: NSLayoutConstraint!
    private var toolbarHeightConstraint: NSLayoutConstraint!
    /// The link in the vertical chain that differs between the two attachment-strip orders.
    private var attachmentsStripChainConstraint: NSLayoutConstraint!

    /// Attachment strip above the text entry, per the contextual Duck.ai design. Decided by the owning
    /// coordinator: resolving the feature here would restructure every UTI surface, the omnibar included.
    private let placesAttachmentsAboveInput: Bool

    // MARK: - Initialization

    init(handler: UnifiedToggleInputHandler,
         isToggleEnabled: Bool = true,
         placesAttachmentsAboveInput: Bool = false,
         usesCompactAttachmentLayout: Bool = false,
         usesFloatingUI: Bool = false) {
        self.handler = handler
        self.isToggleEnabled = isToggleEnabled
        self.usesFloatingUI = usesFloatingUI
        self.placesAttachmentsAboveInput = placesAttachmentsAboveInput
        self.attachmentsStrip = UnifiedToggleInputAttachmentsStripView(usesCompactLayout: usesCompactAttachmentLayout)
        self.textEntryView = SwitchBarTextEntryView(handler: handler, voiceButtonAppearance: .aiVoicePlain)
        super.init(frame: .zero)
        toolsToolbar.usesFloatingUI = hasFloatingInputGlass
        textEntryView.hidesStopButtonBackground = hasFloatingInputGlass
        textEntryView.style = isToggleEnabled ? .multiLine : .singleLine
        setupUI()
        setupSubscriptions()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    // MARK: - Layout

    override func layoutSubviews() {
        super.layoutSubviews()
        syncOmnibarMaterialTransitionCorners()
        updateGlassCardCorners()
        frozenInputOverlay.layer.cornerRadius = cardView.layer.cornerRadius
        frozenInputOverlay.layer.maskedCorners = cardView.layer.maskedCorners
        guard !expandedShadowView.isHidden else { return }
        // Runs inside UIView.animate via layoutIfNeeded so the shadow corners animate with cardView.
        expandedShadowView.layer.cornerRadius = cardView.layer.cornerRadius
        expandedShadowView.layer.maskedCorners = cardView.layer.maskedCorners
    }

    override func traitCollectionDidChange(_ previousTraitCollection: UITraitCollection?) {
        super.traitCollectionDidChange(previousTraitCollection)
        if traitCollection.hasDifferentColorAppearance(comparedTo: previousTraitCollection) {
            cardView.layer.shadowColor = cardShadowColor
            // Resync the stored shadows so `CompositeShadowView`'s own trait handler doesn't
            // revert dynamic colors to the init-time config.
            expandedShadowView.shadows = currentLayout.isFlanked ? flankedShadows : expandedShadows
            // The disclaimer card's shadowColor is a snapshotted cgColor; re-resolve it here.
            editReplaceDisclaimerCard.layer.shadowColor = UIColor(designSystemColor: .shadowSecondary).cgColor
            if cardView.layer.borderWidth > 0 { cardView.layer.borderColor = expandedBorderColor }
            refreshGlassAITabAccessoryConfigurations()
        }
    }

    private func refreshGlassAITabAccessoryConfigurations() {
        guard #available(iOS 26, *) else { return }
        // Rebuilds config from scratch — re-apply any per-button tweaks here if added later.
        for button in [aiTabCollapsedFireButton, aiTabCollapsedChatsButton, aiTabCollapsedMenuButton] {
            guard let currentImage = button.configuration?.image else { continue }
            var config = Self.glassAccessoryConfiguration(for: traitCollection)
            config.image = currentImage
            config.cornerStyle = .capsule
            button.configuration = config
        }
    }

    // MARK: - Onboarding

    /// Dims the input bar during the fire-education onboarding step while keeping the fire button
    /// fully visible and the text entry non-interactive.
    func setOnboardingDimmed(_ dimmed: Bool) {
        // Dim all direct subviews except the fire and voice accessory buttons — both are rendered
        // at full alpha to avoid a muddy semi-transparent shadow. The voice button's disabled
        // appearance is handled via isEnabled below.
        subviews.filter { $0 !== aiTabCollapsedFireButton && $0 !== aiTabCollapsedMenuButton }.forEach {
            $0.alpha = dimmed ? 0.5 : 1
        }
        // Show the voice button as cleanly disabled (design-system icon tint) rather than dimmed.
        aiTabCollapsedMenuButton.isEnabled = !dimmed
        // The iPad Chats button opens the chats list, so it must not take taps.
        aiTabCollapsedChatsButton.isEnabled = !dimmed
        // Block the text view from directly becoming first responder when the user taps the pill.
        textEntryView.isUserInteractionEnabled = !dimmed
        // Suppress the stop-generating button during onboarding — its red color is distracting even when dimmed.
        handler.isOnboardingLocked = dimmed
        if !hasFloatingInputGlass {
            let shadowOpacity = dimmed ? Constants.aiTabCollapsedMenuButtonDisabledShadowOpacity : Constants.aiTabCollapsedMenuButtonShadowOpacity
            Self.applyAITabAccessoryShadow(to: aiTabCollapsedMenuButton, opacity: shadowOpacity)
        }
    }

    // MARK: - Fire Mode

    func refreshFireMode(fireMode: Bool) {
        applyFireModeAppearance(isFireTab: fireMode)
        textEntryView.refreshFireMode(fireMode: fireMode)
        toolsToolbar.refreshFireMode(fireMode: fireMode)
    }

    private func applyFireModeAppearance(isFireTab: Bool) {
        let background = cardBackgroundColor(isFireTab: isFireTab)
        if omnibarMaterialTransitionBackgroundColor != nil {
            // Mid transition the card stays clear under the fill, which the dismiss hands back to the card.
            omnibarMaterialTransitionBackgroundColor = background
            omnibarMaterialEditingFillView?.backgroundColor = background
            if #available(iOS 26.0, *), let glass = omnibarMaterialBackdropView as? UIVisualEffectView, glass.effect != nil {
                glass.effect = omnibarGlassEffect()
            }
        } else {
            applyCardBackgroundColor(background)
        }
        if #available(iOS 26, *), let glassCardBackgroundView, glassCardFireMode != isFireTab {
            let effect = UIGlassEffect(style: .regular)
            effect.tintColor = isFireTab ? UIColor(singleUseColor: .fireModeBackground) : nil
            glassCardBackgroundView.effect = effect
            glassCardFireMode = isFireTab
        }
        // cardView keeps the OS trait so `fireModeCardBackground` picks its light variant in light OS; content subviews force `.dark` so their dynamic colors resolve against the dark surface.
        let style: UIUserInterfaceStyle = isFireTab ? .dark : .unspecified
        // Future direct content subviews inherit fire-mode appearance by default; card chrome and collapsed flanking accessories keep the OS trait.
        fireModeContentSubviews.forEach {
            $0.overrideUserInterfaceStyle = style
        }
    }

    private func applyCardBackgroundColor(_ color: UIColor) {
        if hasFloatingInputGlass {
            if glassCardBackgroundView == nil, #available(iOS 26, *) {
                let glassView = UIVisualEffectView(effect: UIGlassEffect(style: .regular))
                glassView.translatesAutoresizingMaskIntoConstraints = false
                glassView.cornerConfiguration = .corners(radius: .fixed(cardView.layer.cornerRadius))
                cardView.insertSubview(glassView, at: 0)
                NSLayoutConstraint.activate([
                    glassView.topAnchor.constraint(equalTo: cardView.topAnchor),
                    glassView.leadingAnchor.constraint(equalTo: cardView.leadingAnchor),
                    glassView.trailingAnchor.constraint(equalTo: cardView.trailingAnchor),
                    glassView.bottomAnchor.constraint(equalTo: cardView.bottomAnchor)
                ])
                glassCardBackgroundView = glassView
                appliedGlassCardCornerRadius = cardView.layer.cornerRadius
            }
            cardView.backgroundColor = .clear
            expandedShadowView.backgroundColor = .clear
        } else {
            cardView.backgroundColor = color
            expandedShadowView.backgroundColor = color
        }
    }

    func transitionGlassToEmbeddedOmnibar(backgroundColor: UIColor) {
        guard let glassCardBackgroundView else { return }
        glassCardBackgroundView.effect = nil
        cardView.backgroundColor = backgroundColor
    }

    func restoreGlassAfterOmnibarTransition() {
        guard #available(iOS 26, *), let glassCardBackgroundView else { return }
        UIView.performWithoutAnimation {
            cardView.backgroundColor = .clear
            guard glassCardBackgroundView.effect == nil else { return }
            glassCardBackgroundView.effect = omnibarGlassEffect()
            glassCardFireMode = handler.isFireTab
        }
    }

    private func updateGlassCardCorners() {
        guard #available(iOS 26, *), let glassCardBackgroundView else { return }
        let radius = cardView.layer.cornerRadius
        guard appliedGlassCardCornerRadius != radius else { return }
        appliedGlassCardCornerRadius = radius
        glassCardBackgroundView.cornerConfiguration = .corners(radius: .fixed(radius))
    }

    private func restingMaterialColor() -> UIColor {
        UIColor(singleUseColor: .floatingAddressBarBackground)
    }

    @available(iOS 26.0, *)
    private func omnibarGlassEffect() -> UIGlassEffect {
        let effect = UIGlassEffect(style: .regular)
        if handler.isFireTab {
            effect.tintColor = UIColor(singleUseColor: .fireModeBackground)
        }
        return effect
    }

    private func ensureOmnibarMaterialTransitionViews() {
        if omnibarMaterialBackdropView == nil {
            let backdrop: UIView
            if #available(iOS 26.0, *), cardPosition == .top {
                backdrop = UIVisualEffectView(effect: omnibarGlassEffect())
            } else {
                backdrop = UIView()
            }
            backdrop.translatesAutoresizingMaskIntoConstraints = false
            backdrop.isUserInteractionEnabled = false
            cardView.insertSubview(backdrop, at: 0)
            NSLayoutConstraint.activate([
                backdrop.leadingAnchor.constraint(equalTo: cardView.leadingAnchor),
                backdrop.trailingAnchor.constraint(equalTo: cardView.trailingAnchor),
                backdrop.topAnchor.constraint(equalTo: cardView.topAnchor),
                backdrop.bottomAnchor.constraint(equalTo: cardView.bottomAnchor)
            ])
            // Start at the card's size, so the first animated layout doesn't grow it from a zero frame.
            backdrop.frame = cardView.bounds
            omnibarMaterialBackdropView = backdrop
        }

        if omnibarMaterialEditingFillView == nil {
            let fill = UIView()
            fill.translatesAutoresizingMaskIntoConstraints = false
            fill.isUserInteractionEnabled = false
            if let backdrop = omnibarMaterialBackdropView {
                cardView.insertSubview(fill, aboveSubview: backdrop)
            } else {
                cardView.insertSubview(fill, at: 0)
            }
            NSLayoutConstraint.activate([
                fill.leadingAnchor.constraint(equalTo: cardView.leadingAnchor),
                fill.trailingAnchor.constraint(equalTo: cardView.trailingAnchor),
                fill.topAnchor.constraint(equalTo: cardView.topAnchor),
                fill.bottomAnchor.constraint(equalTo: cardView.bottomAnchor)
            ])
            fill.frame = cardView.bounds
            omnibarMaterialEditingFillView = fill
        }

        let solid = omnibarMaterialTransitionBackgroundColor ?? cardBackgroundColor(isFireTab: false)
        omnibarMaterialEditingFillView?.backgroundColor = solid
        if !(omnibarMaterialBackdropView is UIVisualEffectView) {
            omnibarMaterialBackdropView?.backgroundColor = restingMaterialColor()
        }
        syncOmnibarMaterialTransitionCorners()
    }

    private func syncOmnibarMaterialTransitionCorners() {
        guard omnibarMaterialBackdropView != nil || omnibarMaterialEditingFillView != nil else { return }
        let radius = cardView.layer.cornerRadius
        let maskedCorners = cardView.layer.maskedCorners
        for view in [omnibarMaterialBackdropView, omnibarMaterialEditingFillView].compactMap({ $0 }) {
            view.layer.cornerCurve = cardView.layer.cornerCurve
            view.layer.cornerRadius = radius
            view.layer.maskedCorners = maskedCorners
            view.clipsToBounds = true
        }
        if #available(iOS 26.0, *) {
            let configuration = cardView.cornerConfiguration
            omnibarMaterialBackdropView?.cornerConfiguration = configuration
            omnibarMaterialEditingFillView?.cornerConfiguration = configuration
        }
    }

    private func suppressShadowsForMaterialTransition() {
        if materialTransitionSavedExpandedShadowHidden == nil {
            materialTransitionSavedExpandedShadowHidden = expandedShadowView.isHidden
            materialTransitionSavedCardShadowOpacity = cardView.layer.shadowOpacity
        }
        // The resting material supplies the floating chrome's shadow.
        expandedShadowView.isHidden = true
        cardView.layer.shadowOpacity = 0
    }

    private func restoreShadowsAfterMaterialTransition() {
        if let hidden = materialTransitionSavedExpandedShadowHidden {
            expandedShadowView.isHidden = hidden
        }
        if let opacity = materialTransitionSavedCardShadowOpacity {
            cardView.layer.shadowOpacity = opacity
        }
        materialTransitionSavedExpandedShadowHidden = nil
        materialTransitionSavedCardShadowOpacity = nil
    }

    private func scheduleOmnibarMaterialFill(alpha: CGFloat, delay: TimeInterval, duration: TimeInterval) {
        guard let fill = omnibarMaterialEditingFillView else { return }
        fill.layer.removeAllAnimations()
        let glassBackdrop = omnibarMaterialBackdropView as? UIVisualEffectView
        // Keep the glass fully present while the fill fades over it. Cross-fading both lets the
        // screen behind show through mid-fade, a light flash under the dark Fire card.
        let setGlass = { (isVisible: Bool) in
            guard #available(iOS 26.0, *) else { return }
            UIView.performWithoutAnimation {
                glassBackdrop?.effect = isVisible ? self.omnibarGlassEffect() : nil
            }
        }
        if alpha == 0 {
            setGlass(true)
        }
        if UIAccessibility.isReduceMotionEnabled {
            UIView.performWithoutAnimation { fill.alpha = alpha }
            if alpha > 0 { setGlass(false) }
            return
        }
        UIView.animate(
            withDuration: max(duration, 0.01),
            delay: max(delay, 0),
            options: [.curveEaseInOut, .beginFromCurrentState, .allowUserInteraction],
            animations: { fill.alpha = alpha },
            completion: { finished in
                if finished && alpha > 0 { setGlass(false) }
            }
        )
    }

    private func tearDownOmnibarMaterialTransitionViews() {
        omnibarMaterialEditingFillView?.layer.removeAllAnimations()
        omnibarMaterialBackdropView?.removeFromSuperview()
        omnibarMaterialEditingFillView?.removeFromSuperview()
        omnibarMaterialBackdropView = nil
        omnibarMaterialEditingFillView = nil
        restoreShadowsAfterMaterialTransition()
    }

    private var fireModeContentSubviews: [UIView] {
        // aiTabCollapsed buttons keep their own regular glass, so they must stay on the OS trait.
        subviews.filter {
            $0 !== cardView &&
            $0 !== expandedShadowView &&
            $0 !== aiTabCollapsedFireButton &&
            $0 !== aiTabCollapsedChatsButton &&
            $0 !== aiTabCollapsedMenuButton
        }
    }

    // MARK: - First Responder

    @discardableResult
    override func becomeFirstResponder() -> Bool {
        return textEntryView.becomeFirstResponder()
    }

    @discardableResult
    override func resignFirstResponder() -> Bool {
        return textEntryView.resignFirstResponder()
    }

    override var isFirstResponder: Bool {
        return textEntryView.isFirstResponder
    }

    // MARK: - Public Methods

    func selectAllText() {
        textEntryView.selectAllText()
    }

    var placeholderWindowX: CGFloat? { textEntryView.placeholderWindowX }

    var defaultPlaceholderColor: UIColor { textEntryView.defaultPlaceholderColor }

    var placeholderTextColor: UIColor {
        get { textEntryView.placeholderTextColor }
        set { textEntryView.placeholderTextColor = newValue }
    }

    func animatePlaceholderColorTransition(from: UIColor, to color: UIColor, duration: TimeInterval) {
        textEntryView.animatePlaceholderColorTransition(from: from, to: color, duration: duration)
    }

    func setTextHorizontalShift(_ shift: CGFloat) {
        textEntryView.setTextHorizontalShift(shift)
    }

    @discardableResult
    func alignVisibleTextLeadingEdge(toWindowX windowX: CGFloat) -> CGFloat {
        textEntryView.alignVisibleTextLeadingEdge(toWindowX: windowX)
    }

    func updateToggleEnabled(_ enabled: Bool, showsToolbar: Bool) {
        guard enabled != isToggleEnabled else { return }
        isToggleEnabled = enabled
        textEntryView.style = enabled ? .multiLine : .singleLine
        if isExpanded {
            applyCardLayout(.collapsed, animated: false)
            applyCardLayout(.expanded(showsToggle: enabled, showsToolbar: showsToolbar), animated: false)
        }
    }

    func setInputMode(_ mode: TextEntryMode, animated: Bool) {
        if handler.currentToggleState != mode {
            handler.setToggleState(mode)
        }
        setSelectedInputMode(mode, animated: animated)
        textEntryView.refreshPlaceholderForCurrentMode()
        textEntryView.style = mode == .aiChat ? .multiLine : .singleLine
        // Drive textView pose synchronously inside the caller's UIView.animate so the
        // placeholder constraint switch animates rather than snapping when the publisher
        // subscriber fires after the animation transaction has already committed.
        textEntryView.updatePoseForCurrentState()
        updateToolbarVisibility(for: mode, animated: animated)
        updateToggleDisabledSearchPadding(for: mode)
    }

    func setSelectedInputMode(_ mode: TextEntryMode, animated: Bool) {
        if isToggleEnabled { toggleView.setMode(mode, animated: animated) }
    }

    /// Extra breathing room above the text view while expanded on a Duck.ai tab; zero otherwise.
    private var inputExtraPaddingTop: CGFloat {
        guard isExpanded && isAITab else {
            return 0
        }

        return currentLayout.showsToggle ? Constants.aiTabExpandedWithToggleInputTopPadding : Constants.aiTabExpandedInputTopPadding
    }

    /// Extra breathing room below the text view while expanded on a Duck.ai tab; zero otherwise.
    private var inputExtraPaddingBottom: CGFloat {
        isExpanded && isAITab ? Constants.aiTabExpandedInputBottomPadding : 0
    }

    private func updateToggleDisabledSearchPadding(for mode: TextEntryMode) {
        guard isExpanded else { return }

        let showToolbar = mode == .aiChat

        if isToggleEnabled {
            inputTopConstraint.constant = Constants.toggleBottomPadding + inputExtraPaddingTop
            inputBottomConstraint.constant = inputExtraPaddingBottom
            toolbarBottomConstraint.constant = showToolbar ? 0 : -Constants.inputBottomPadding
        } else {
            let padding = Constants.toggleDisabledSearchTopPadding
            inputTopConstraint.constant = padding + inputExtraPaddingTop
            inputBottomConstraint.constant = 0
            toolbarBottomConstraint.constant = showToolbar ? 0 : -padding
        }
    }

    private var flankingButtons: [(accessory: UnifiedToggleInputFlankingAccessories, button: UIButton)] {
        [(.fire, aiTabCollapsedFireButton), (.chats, aiTabCollapsedChatsButton), (.menu, aiTabCollapsedMenuButton)]
    }

    private var visibleFlankingAccessories: UnifiedToggleInputFlankingAccessories {
        UnifiedToggleInputFlankingAccessories(flankingButtons.filter { !$0.button.isHidden }.map(\.accessory))
    }

    func setFlankingAccessoriesVisible(_ accessories: UnifiedToggleInputFlankingAccessories) {
        textEntryView.placeholderTextAlignment = accessories.isEmpty ? .natural : .center
        let previous = visibleFlankingAccessories
        guard previous != accessories else { return }
        let appearing = accessories.subtracting(previous)

        for (accessory, button) in flankingButtons {
            // alpha-0 before unhide avoids a 1-frame flash on top of the still-wide pill.
            if appearing.contains(accessory) { button.alpha = 0 }
            button.isHidden = !accessories.contains(accessory)
        }

        guard !appearing.isEmpty else { return }
        // Clear transient state left by the omnibar dismiss (color + horizontal shift).
        textEntryView.placeholderTextColor = textEntryView.defaultPlaceholderColor
        textEntryView.setTextHorizontalShift(0)
        UIView.animate(withDuration: Constants.aiTabCollapsedAccessoryFadeDuration,
                       delay: Constants.aiTabCollapsedAccessoryFadeDelay,
                       options: .curveEaseOut) {
            for (accessory, button) in self.flankingButtons where appearing.contains(accessory) {
                // The Chats button stays dimmed while onboarding locks the input.
                let isDimmed = button === self.aiTabCollapsedChatsButton && self.handler.isOnboardingLocked
                button.alpha = isDimmed ? 0.5 : 1
            }
        }
    }

    private func setCardFlanked(by accessories: UnifiedToggleInputFlankingAccessories) {
        let flanksLeading = !accessories.isDisjoint(with: [.fire, .chats])
        let flanksTrailing = accessories.contains(.menu)
        cardLeadingConstraint.isActive = !flanksLeading
        cardLeadingFlankedConstraint.isActive = flanksLeading
        cardTrailingConstraint.isActive = !flanksTrailing
        cardTrailingFlankedConstraint.isActive = flanksTrailing
    }

    private struct CardDimensions {
        /// nil = content-driven height (the multi-row `.expanded` card).
        let pinnedHeight: CGFloat?
        let cornerRadius: CGFloat
    }

    private static func cardDimensions(for layout: UnifiedToggleInputCardLayout) -> CardDimensions {
        switch layout {
        case .collapsed:
            return CardDimensions(pinnedHeight: Constants.collapsedCardHeight,
                                  cornerRadius: Constants.cardCornerRadiusCollapsed)
        case .flanked:
            return CardDimensions(pinnedHeight: Constants.flankedCardHeight,
                                  cornerRadius: Constants.cardCornerRadiusFlanked)
        case .expanded:
            return CardDimensions(pinnedHeight: nil,
                                  cornerRadius: Constants.cardCornerRadiusExpanded)
        }
    }

    /// Sets the card's corner radius back to the current layout's value.
    func recommitCardCornerRadius() {
        // A property animator stopped at its current position commits the radius it was animating,
        // and `applyCardLayout` skips a layout it has already applied.
        cardView.layer.cornerRadius = cardCornerRadius(for: currentLayout)
        updateGlassCardCorners()
    }

    private func cardCornerRadius(for layout: UnifiedToggleInputCardLayout) -> CGFloat {
        // The bottom collapsed pose is a capsule to match the floating omnibar pill.
        layout == .collapsed ? collapsedCornerRadius : Self.cardDimensions(for: layout).cornerRadius
    }

    func applyCardLayout(_ layout: UnifiedToggleInputCardLayout, animated: Bool) {
        let expanded = layout.isExpanded
        isExpanded = expanded
        handler.isExpanded = expanded
        let wasMatchingOmnibar = omnibarMatchedTextCenterYConstraint.isActive
        if wasMatchingOmnibar {
            omnibarMatchedTextCenterYConstraint.isActive = false
            NSLayoutConstraint.activate([cardTopConstraint, inputTopConstraint, toolbarBottomConstraint])
        }
        // Flanked: hide the in-pill voice icon (external accessories flank the pill, voice is in the Plus menu).
        // Snap synchronously so the focus animation drives the transition — animating here would snapshot at the old layout and drift.
        let collapsedVoice: SwitchBarTextEntryView.VoiceButtonAppearance = handler.prefersDictationOverVoiceChat ? .microphone : .aiVoicePlain
        // Duck.ai tabs offer voice from the Plus menu; elsewhere the pill keeps its own voice button.
        let hidesPillVoice = layout.isFlanked && isAITab
        textEntryView.setVoiceButtonAppearance(hidesPillVoice ? .hidden : (expanded ? .microphone : collapsedVoice), animated: false)
        // Accessories the layout doesn't flank must hide; the reverse is `setFlankingAccessoriesVisible` (fades in).
        for (accessory, button) in flankingButtons where !layout.flankingAccessories.contains(accessory) {
            button.isHidden = true
        }
        guard layout != currentLayout || wasMatchingOmnibar else {
            updateExpandedBorderVisibility(expanded && (layout.showsToggle || layout.showsToolbar))
            return
        }
        currentLayout = layout

        let showsToggle = layout.showsToggle
        let showToolbar = layout.showsToolbar
        toolsToolbar.prepareForToolbarVisibilityChange(showToolbar: showToolbar)
        let toggleHeight: CGFloat = showsToggle ? Constants.toggleHeight : 0
        // The toggle's leading slot is permanently reserved for the back button so the
        // toggle doesn't slide right as it fades in. Visibility of the dismiss itself is
        // gated on the toggle actually being shown, so the back button can fade in together
        // with the toggle via `applyToggleRevealChanges` rather than snapping in on activation.
        let showInlineDismiss = expanded && showsToggle
        // When the toggle is disabled by the user, the dismiss moves into the field row
        // alongside the inline buttons. Keyed on `isToggleEnabled` (not `showsToggle`)
        // so the dismiss stays hidden during the toggle-on activation transient where
        // `showsToggle` is briefly `false`.
        let showFieldRowInlineDismiss = expanded && !isToggleEnabled

        let hLeadingMargin: CGFloat
        let hTrailingMargin: CGFloat

        if expanded && !usesOmnibarMargins {
            hLeadingMargin = Constants.cardHorizontalMarginExpanded
            hTrailingMargin = Constants.cardHorizontalMarginExpanded
        } else if expanded {
            hLeadingMargin = Constants.omnibarMatchingHorizontalMargin
            hTrailingMargin = Constants.omnibarMatchingHorizontalMargin
        } else {
            hLeadingMargin = restingCardHorizontalMargin
            hTrailingMargin = restingCardHorizontalMargin
        }

        let topMargin: CGFloat
        let bottomMargin: CGFloat
        switch layout {
        case .expanded where !usesOmnibarMargins:
            let expandedMargin = (cardPosition == .bottom) ? Constants.cardVerticalMarginBottom : Constants.cardVerticalMargin
            topMargin = expandedMargin
            bottomMargin = expandedMargin
        case .flanked:
            topMargin = Constants.flankedCardTopMargin
            bottomMargin = Constants.flankedCardBottomMargin
        case .collapsed:
            topMargin = Constants.collapsedCardTopMargin
            bottomMargin = Constants.collapsedCardBottomMargin
        case .expanded:
            topMargin = Constants.cardVerticalMargin + (cardPosition == .top ? Self.placesHeaderInset : 0)
            bottomMargin = Constants.cardVerticalMargin
        }

        textEntryView.isExpandable = expanded

        let useCompositeShadow = expanded || layout.isFlanked
        // In-place mutation preserves the in-flight cornerRadius CAAnimation.
        expandedShadowView.updateShadows(layout.isFlanked ? flankedShadows : expandedShadows)
        expandedShadowView.isHidden = !useCompositeShadow || hasFloatingInputGlass
        cardView.layer.shadowOpacity = useCompositeShadow || hasFloatingInputGlass ? 0 : 1.0
        let dimensions = Self.cardDimensions(for: layout)
        if let pinned = dimensions.pinnedHeight {
            cardPinnedHeightConstraint.constant = pinned
            cardPinnedHeightConstraint.isActive = true
        } else {
            cardPinnedHeightConstraint.isActive = false
        }
        textEntryView.trailingButtonsRowHeight = dimensions.pinnedHeight ?? Constants.collapsedCardHeight

        cardView.layer.maskedCorners = Constants.allCorners
        cardView.clipsToBounds = !hasFloatingInputGlass && expanded && (usesOmnibarMargins || !isToggleEnabled)

        updateExpandedBorderVisibility(expanded && (showsToggle || showToolbar))
        let changes = {
            self.setCardFlanked(by: layout.flankingAccessories)
            // Bottom collapsed pose is a capsule to match the floating omnibar pill; everything
            // else uses the layout's own radius.
            self.cardView.layer.cornerRadius = self.cardCornerRadius(for: layout)
            self.updateGlassCardCorners()
            self.cardTopConstraint.constant = topMargin
            self.cardLeadingConstraint.constant = hLeadingMargin
            self.cardTrailingConstraint.constant = -hTrailingMargin
            self.cardBottomConstraint.constant = -bottomMargin
            self.toggleTopConstraint.constant = (expanded && showsToggle) ? Constants.toggleTopPadding : 0
            self.toggleHeightConstraint.constant = toggleHeight
            // No toggle row → balance the card with matching top/bottom inset so content
            // doesn't sit flush against the edges.
            let toggleDisabledPadding = expanded && !self.isToggleEnabled
            let toggleEnabledNoToolbarPadding = expanded && showsToggle && !showToolbar

            self.inputTopConstraint.constant = ((expanded && showsToggle) ? Constants.toggleBottomPadding : (toggleDisabledPadding ? Constants.toggleDisabledSearchTopPadding : 0)) + self.inputExtraPaddingTop
            self.inputBottomConstraint.constant = self.inputExtraPaddingBottom
            self.toolbarBottomConstraint.constant = toggleDisabledPadding
                ? (showToolbar ? 0 : -Constants.toggleDisabledSearchTopPadding)
                : (toggleEnabledNoToolbarPadding ? -Constants.inputBottomPadding : 0)
            self.toggleView.alpha = (expanded && showsToggle) ? 1 : 0
            self.applyInlineDismissVerticalAnchor(useFieldRowAnchor: showFieldRowInlineDismiss)
            self.applyInlineDismissVisibility(showInlineDismiss || showFieldRowInlineDismiss)
            self.applyTextEntryViewLeadingInset(showFieldRowInlineDismiss: showFieldRowInlineDismiss)
            self.applyToggleLeadingInset()
            // Only restore when re-presenting (focusing) — clearing during the dismiss collapse
            // would fade the buttons in over the same animation that's shrinking them away.
            if expanded {
                self.textEntryView.clearDismissSnapshot()
            }
            self.toolbarHeightConstraint.constant = showToolbar ? Constants.toolbarHeight : 0
            self.toolsToolbar.alpha = showToolbar ? 1 : 0
            self.updateAttachmentsStripLayout()
            self.applyFooterForCardLayout(expanded: expanded)
        }

        if animated {
            UIView.animate(
                withDuration: Constants.animationDuration,
                delay: 0,
                options: .curveEaseInOut,
                animations: {
                    changes()
                    self.layoutIfNeeded()
                },
                completion: { _ in
                    if showToolbar {
                        self.toolsToolbar.finalizeToolbarShown()
                    }
                }
            )
        } else {
            changes()
            layoutIfNeeded()
            if showToolbar {
                toolsToolbar.finalizeToolbarShown()
            }
        }
    }

    /// Top + toggle-on: slim card with toggle hidden so the toggle can fade in alongside
    /// the bar's grow animation. Top + toggle-off and bottom: collapsed bar — there's no
    /// toggle-reveal transient to stage, so the show pose animates straight from collapsed
    /// to expanded inside the surrounding `UIView.animate`.
    func prepareForOmnibarEditingShow() {
        switch (cardPosition, isToggleEnabled) {
        case (.top, true):
            applyCardLayout(.collapsed, animated: false)
            applyCardLayout(.expanded(showsToggle: false, showsToolbar: false), animated: false)
        case (_, _):
            applyCardLayout(.collapsed, animated: false)
            // Pre-apply the inline dismiss leading inset so the text area is already at its
            // final width before animation — otherwise the width change animates with the card.
            if !isToggleEnabled {
                UIView.performWithoutAnimation {
                    self.applyInlineDismissVerticalAnchor(useFieldRowAnchor: true)
                    self.applyTextEntryViewLeadingInset(showFieldRowInlineDismiss: true)
                    self.layoutIfNeeded()
                }
            }
            textEntryView.clearDismissSnapshot()
        }
        alignWithOmnibarChrome()
    }

    func prepareForOmnibarMaterialTransition(duration: TimeInterval) {
        guard !hasFloatingInputGlass else { return }
        if cardPosition == .top {
            // The morph starts from light glass, so the dark Fire card would turn light first: it shows at once.
            guard #available(iOS 26.0, *), !handler.isFireTab else { return }
        }
        omnibarMaterialTransitionDuration = duration
        if omnibarMaterialTransitionBackgroundColor == nil {
            omnibarMaterialTransitionBackgroundColor = cardView.backgroundColor ?? cardBackgroundColor(isFireTab: false)
        }
        ensureOmnibarMaterialTransitionViews()
        omnibarMaterialEditingFillView?.layer.removeAllAnimations()
        omnibarMaterialEditingFillView?.alpha = 0
        applyCardBackgroundColor(.clear)
        suppressShadowsForMaterialTransition()
    }

    /// Active editing pose. Call inside a UIView.animate block.
    func applyOmnibarEditingShowPose() {
        if omnibarMaterialTransitionBackgroundColor != nil {
            ensureOmnibarMaterialTransitionViews()
            applyCardBackgroundColor(.clear)
            let fadeDuration = omnibarMaterialTransitionDuration * 0.45
            scheduleOmnibarMaterialFill(alpha: 1, delay: 0, duration: fadeDuration)
        }
        switch (cardPosition, isToggleEnabled) {
        case (.top, true):
            applyToggleRevealChanges()
            layoutIfNeeded()
            // applyCardLayout's `(_, _)` case applies expandedShadows internally; the toggle-reveal
            // path bypasses it, so morph the omnibar-matching pre-stage shadows back here.
            expandedShadowView.updateShadows(expandedShadows)
            expandedShadowView.isHidden = false
        case (_, _):
            applyCardLayout(.expanded(showsToggle: isToggleEnabled, showsToolbar: isToggleEnabled && toggleView.selectedMode == .aiChat), animated: false)
        }
    }

    /// Inactive editing pose. Call inside a UIView.animate block.
    /// Shadow swap is deferred to `finalizeOmnibarEditingDismiss` so the dominant expanded shadow
    /// stays visible during collapse instead of snapping off mid-animation.
    func applyOmnibarEditingDismissPose(matchingPill: OmnibarMatchedInsets? = nil) {
        isApplyingDismissPose = true
        defer { isApplyingDismissPose = false }
        if omnibarMaterialTransitionBackgroundColor != nil {
            ensureOmnibarMaterialTransitionViews()
            applyCardBackgroundColor(.clear)
            suppressShadowsForMaterialTransition()
            let fadeDuration = omnibarMaterialTransitionDuration * 0.4
            let fadeDelay = omnibarMaterialTransitionDuration * 0.55
            scheduleOmnibarMaterialFill(alpha: 0, delay: fadeDelay, duration: fadeDuration)
        }
        switch (cardPosition, isToggleEnabled) {
        case (.top, true):
            applyToggleHideChanges()
            layoutIfNeeded()
        case (_, _):
            applyCardLayout(.collapsed, animated: false)
        }
        alignWithOmnibarChrome(matchingPill: matchingPill)
        if omnibarMaterialTransitionBackgroundColor != nil {
            // `alignWithOmnibarChrome` re-shows composite shadows; floating resting chrome doesn't.
            suppressShadowsForMaterialTransition()
        }
    }

    /// Matches the UTI's chrome (margins, corner radius, composite shadow) to the standard omnibar
    /// so the UTI ↔ omnibar transition has no visible chrome snap at hand-off.
    private func alignWithOmnibarChrome(matchingPill: OmnibarMatchedInsets? = nil) {
        switch cardPosition {
        case .top where Self.matchesMeasuredTopPill && hasValidCachedOmnibarMatchedInsets:
            cachedOmnibarMatchedInsets.map(applyOmnibarMatchedInsets)
        case .top:
            // Match the omnibar's symmetric 8pt nav-bar insets; otherwise the top override alone
            // would stretch the pinned 44pt height to 46pt (defaultHigh priority loses to bottom).
            cardTopConstraint.constant = Constants.cardVerticalMargin
            cardBottomConstraint.constant = -Constants.cardVerticalMargin
            cardLeadingConstraint.constant = Constants.omnibarMatchingHorizontalMargin
            cardTrailingConstraint.constant = -Constants.omnibarMatchingHorizontalMargin
        case .bottom:
            if let matchingPill {
                applyOmnibarMatchedInsets(matchingPill)
            } else if hasValidCachedOmnibarMatchedInsets, let cached = cachedOmnibarMatchedInsets {
                // Reproduce the measured pill pose (cached at focus) so the dismiss collapse lands
                // back on the pill without re-measuring — it's no longer in the toolbar by then.
                applyOmnibarMatchedInsets(cached)
            } else {
                // Pre-measurement fallback (and if the pill couldn't be measured): omnibar
                // margins + collapsed vertical insets.
                cardLeadingConstraint.constant = Constants.omnibarMatchingHorizontalMargin
                cardTrailingConstraint.constant = -Constants.omnibarMatchingHorizontalMargin
                cardTopConstraint.constant = Constants.collapsedCardTopMargin
                cardBottomConstraint.constant = -Constants.collapsedCardBottomMargin
            }
        }
        cardView.layer.cornerRadius = collapsedCornerRadius
        expandedShadowView.updateShadows(omnibarMatchingShadows)
        expandedShadowView.isHidden = hasFloatingInputGlass
        cardView.layer.shadowOpacity = 0
        // The prior applyCardLayout committed the frame with the .collapsed margins; commit
        // again so our overrides propagate to the cardView's actual frame.
        layoutIfNeeded()
    }

    /// Measures the resting omnibar pill (set via `omnibarPillWindowFrame`) in this view's
    /// coordinate space and pins the collapsed card to it, caching the result for the dismiss
    /// collapse. Must be called once the hosting container is laid out at its editing-start frame
    /// (bottom position only); a no-op otherwise.
    func captureOmnibarMatchedInsets() {
        guard cardPosition == .bottom || Self.matchesMeasuredTopPill, let pill = omnibarPillWindowFrame, !pill.isEmpty,
              window != nil, bounds.width > 0 else { return }
        let insets = OmnibarMatchedInsets(pillFrame: convert(pill, from: nil), hostBounds: bounds)
        cachedOmnibarMatchedInsets = insets
        cachedOmnibarMatchedInsetsWindowSize = window?.bounds.size
        applyOmnibarMatchedInsets(insets)
        cardView.layer.cornerRadius = collapsedCornerRadius
        layoutIfNeeded()
    }

    private func applyOmnibarMatchedInsets(_ insets: OmnibarMatchedInsets) {
        cardLeadingConstraint.constant = insets.leading
        cardTrailingConstraint.constant = insets.trailing
        // Keep the pill's height as the hosting container shrinks.
        cardBottomConstraint.constant = insets.bottom
        cardPinnedHeightConstraint.constant = insets.height
        cardPinnedHeightConstraint.isActive = true
        // Center the field without letting its height dictate the pill height.
        NSLayoutConstraint.deactivate([cardTopConstraint, inputTopConstraint, toolbarBottomConstraint])
        omnibarMatchedTextCenterYConstraint.isActive = true
    }

    /// Snap the shadow to its collapsed-pose state. Bottom and top + toggle-off both defer the
    /// shadow swap during dismiss to keep the dominant expanded shadow visible across the
    /// animation; this restores the collapsed shadow once the UTI is hidden. Top + toggle-on
    /// never alters the shadow during animation, so it doesn't need finalizing here.
    func finalizeOmnibarEditingDismiss(restingOnNewTabPage: Bool = false) {
        if let omnibarMaterialTransitionBackgroundColor {
            tearDownOmnibarMaterialTransitionViews()
            applyCardBackgroundColor(omnibarMaterialTransitionBackgroundColor)
            self.omnibarMaterialTransitionBackgroundColor = nil
        }
        // The resting card on the New Tab Page keeps the shadow and fill it was laid out with; a toggle-off card
        // rests in the same layout it edits in, so nothing would apply them again.
        guard !restingOnNewTabPage else { return }
        let needsShadowFinalize = cardPosition.isBottom || (cardPosition == .top && !isToggleEnabled)
        guard needsShadowFinalize else { return }
        expandedShadowView.isHidden = true
        cardView.layer.shadowOpacity = hasFloatingInputGlass ? 0 : 1.0
    }

    /// The property mutations that reveal the toggle within the omnibar-editing card.
    /// Designed to be invoked inside an animation context (UIView.animate or UIViewPropertyAnimator).
    func applyToggleRevealChanges() {
        let showToolbar = toggleView.selectedMode == .aiChat
        currentLayout = .expanded(showsToggle: true, showsToolbar: showToolbar)
        cardView.layer.cornerRadius = Constants.cardCornerRadiusExpanded
        // This reveal path bypasses `applyCardLayout`, so keep the focused margins in sync here.
        cardLeadingConstraint.constant = expandedCardHorizontalMargin
        cardTrailingConstraint.constant = -expandedCardHorizontalMargin
        toggleTopConstraint.constant = Constants.toggleTopPadding
        toggleHeightConstraint.constant = Constants.toggleHeight
        toggleView.alpha = 1
        applyInlineDismissVisibility(true)
        inputTopConstraint.constant = Constants.toggleBottomPadding
        toolbarBottomConstraint.constant = showToolbar ? 0 : -Constants.inputBottomPadding
        updateExpandedBorderVisibility(true)
        toolbarHeightConstraint.constant = showToolbar ? Constants.toolbarHeight : 0
        toolsToolbar.alpha = showToolbar ? 1 : 0
        updateAttachmentsStripLayout()
    }

    /// The property mutations that hide the toggle, returning the card to its slim
    /// omnibar-editing pose. Designed to be invoked inside an animation context.
    func applyToggleHideChanges() {
        currentLayout = .expanded(showsToggle: false, showsToolbar: false)
        cardView.layer.cornerRadius = Constants.cardCornerRadiusCollapsed
        toggleTopConstraint.constant = 0
        toggleHeightConstraint.constant = 0
        toggleView.alpha = 0
        applyInlineDismissVisibility(false)
        inputTopConstraint.constant = 0
        toolbarBottomConstraint.constant = 0
        toolbarHeightConstraint.constant = 0
        toolsToolbar.alpha = 0
        attachmentsStripHeightConstraint.constant = 0
        attachmentsStrip.alpha = 0
        textEntryView.isExpandable = false
        updateExpandedBorderVisibility(false)
        applyFooterForCardLayout(expanded: false)
    }

    func setInactiveCardAppearance(_ inactive: Bool) {
        guard isExpanded else { return }

        UIView.animate(withDuration: Constants.animationDuration, delay: 0, options: .curveEaseInOut) {
            if inactive {
                self.cardView.layer.maskedCorners = Constants.allCorners
                self.cardTopConstraint.constant = Constants.cardVerticalMargin
                self.cardLeadingConstraint.constant = self.expandedCardHorizontalMargin
                self.cardTrailingConstraint.constant = -self.expandedCardHorizontalMargin
                self.cardBottomConstraint.constant = -Constants.cardVerticalMargin
                self.toolbarHeightConstraint.constant = 0
                self.toolsToolbar.alpha = 0
            } else {
                self.cardView.layer.maskedCorners = Constants.allCorners
                let leadingMargin = self.expandedCardHorizontalMargin
                let trailingMargin = self.expandedCardHorizontalMargin
                let verticalMargin: CGFloat = (!self.usesOmnibarMargins && self.cardPosition == .bottom)
                    ? Constants.cardVerticalMarginBottom
                    : Constants.cardVerticalMargin
                // Use handler's currentToggleState — toggleView.selectedMode is only updated when
                // isToggleEnabled, so it goes stale in toggle-off omnibar (search-only).
                let showToolbar = self.handler.currentToggleState == .aiChat
                self.cardTopConstraint.constant = verticalMargin
                self.cardLeadingConstraint.constant = leadingMargin
                self.cardTrailingConstraint.constant = -trailingMargin
                self.cardBottomConstraint.constant = -verticalMargin
                self.toolbarHeightConstraint.constant = showToolbar ? Constants.toolbarHeight : 0
                self.toolsToolbar.alpha = showToolbar ? 1 : 0
            }
            self.layoutIfNeeded()
            self.requestHierarchyLayout()
        }
    }

    // MARK: - Private

    private var expandedCardHorizontalMargin: CGFloat {
        usesOmnibarMargins ? Constants.omnibarMatchingHorizontalMargin : Constants.cardHorizontalMarginExpanded
    }

    /// The card's side margin in `.collapsed`, and on a `.flanked` side without a button.
    private var restingCardHorizontalMargin: CGFloat {
        restingSideMargin ?? Constants.omnibarMatchingHorizontalMargin
    }

    /// The flanking buttons' distance from this view's edges.
    private var flankingButtonMargin: CGFloat {
        restingSideMargin ?? Constants.flankedCardHorizontalMargin
    }

    /// The card's inset on a `.flanked` side with a button: past the button and the gap after it.
    private var flankedCardHorizontalInset: CGFloat {
        flankingButtonMargin + Constants.aiTabCollapsedAccessorySize + Constants.aiTabCollapsedAccessorySpacing
    }

    private func applyRestingSideMargin() {
        flankingButtonEdgeConstraints.forEach { $0.constant = flankingButtonMargin }
        cardLeadingFlankedConstraint.constant = flankedCardHorizontalInset
        cardTrailingFlankedConstraint.constant = -flankedCardHorizontalInset
        guard !currentLayout.isExpanded else { return }
        cardLeadingConstraint.constant = restingCardHorizontalMargin
        cardTrailingConstraint.constant = -restingCardHorizontalMargin
    }

    private func updateToolbarVisibility(for mode: TextEntryMode, animated: Bool) {
        guard isExpanded else { return }

        let showToolbar = mode == .aiChat
        // The handler's "Ask" label reaches the toolbar a run loop late; read it now, so the revealed
        // submit button doesn't shrink to the arrow and grow back.
        updateSubmitButtonStyle()
        toolsToolbar.prepareForToolbarVisibilityChange(showToolbar: showToolbar)
        toolbarHeightConstraint.constant = showToolbar ? Constants.toolbarHeight : 0
        if isToggleEnabled {
            toolbarBottomConstraint.constant = showToolbar ? 0 : -Constants.inputBottomPadding
        }
        if case .expanded(let showsToggle, _) = currentLayout {
            currentLayout = .expanded(showsToggle: showsToggle, showsToolbar: showToolbar)
        }
        updateAttachmentsStripLayout()

        // The enclosing mode animator may be paused while the logo fades.
        guard animated, UIView.inheritedAnimationDuration == 0 else {
            toolsToolbar.alpha = showToolbar ? 1 : 0
            attachmentsStrip.alpha = attachmentsStripHeightConstraint.constant > 0 ? 1 : 0
            if !isApplyingInputMode {
                layoutIfNeeded()
            }
            if animated {
                requestHierarchyLayout()
            }
            if showToolbar {
                toolsToolbar.finalizeToolbarShown()
            }
            return
        }

        UIView.animate(withDuration: 0.2, delay: 0, options: [.curveEaseInOut, .beginFromCurrentState]) {
            self.toolsToolbar.alpha = showToolbar ? 1 : 0
            self.attachmentsStrip.alpha = self.attachmentsStripHeightConstraint.constant > 0 ? 1 : 0
            if !self.isApplyingInputMode {
                self.layoutIfNeeded()
            }
            self.requestHierarchyLayout()
        } completion: { _ in
            if showToolbar {
                self.toolsToolbar.finalizeToolbarShown()
            }
        }
    }

    private func updateExpandedBorderVisibility(_ isVisible: Bool) {
        let showBorder = isVisible && !hasFloatingInputGlass
        cardView.layer.borderWidth = showBorder ? Constants.expandedBorderWidth : 0
        cardView.layer.borderColor = showBorder ? expandedBorderColor : UIColor.clear.cgColor
    }

    private func updateAttachmentsStripLayout() {
        let hasVisibleStripItems = !attachmentsStrip.attachments.isEmpty
            || attachmentsStrip.showsLongPressImageLoading
            || attachmentsStrip.hasVisiblePageContext
            || attachmentsStrip.hasVisibleSelectionContext
        let showStrip = hasVisibleStripItems && isExpanded && handler.currentToggleState == .aiChat
        attachmentsStripHeightConstraint.constant = showStrip ? UnifiedToggleInputAttachmentsStripView.Constants.stripHeight : 0
        attachmentsStrip.alpha = showStrip ? 1 : 0
    }
    
    private func updateSubmitButtonAvailability() {
        let isAIChatMode = handler.currentToggleState == .aiChat
        let hasText = !handler.currentText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        let hasValidAttachment = isAIChatMode && attachmentsStrip.attachments.contains { !$0.isInvalid }
        let hasInvalidAttachment = isAIChatMode && attachmentsStrip.attachments.contains(where: \.isInvalid)

        toolsToolbar.isSubmitBlockedByMissingPromptText = tabAttachmentsRequirePromptText && isAIChatMode
            && !hasText && hasValidAttachment && attachmentsStrip.attachments.allSatisfy(\.isTab)
        toolsToolbar.isSubmitBlockedByImageLoading = isAIChatMode && attachmentsStrip.showsLongPressImageLoading
        toolsToolbar.isSubmitEnabled = !hasInvalidAttachment && (hasText || hasValidAttachment)
        updateSubmitButtonStyle()
    }

    private func updateSubmitButtonStyle() {
        toolsToolbar.usesNewPromptSubmitStyle = handler.usesReturnKeySubmitButtonStyle
        toolsToolbar.termsOfServiceSendButton = handler.termsOfServiceSendButton
        toolsToolbar.reservesTermsOfServiceSendButton = handler.reservesTermsOfServiceSendButton
    }

    private func submitCurrentInput() {
        delegate?.unifiedToggleInputViewDidRequestSubmitCurrentInput(self)
    }
}

// MARK: - Inline Dismiss

private extension UnifiedToggleInputView {

    /// Refreshes the inline dismiss button's row anchor, opacity, and the field's leading
    /// inset. Safe to call outside of animation blocks.
    func refreshInlineDismissPresentation() {
        let showToggleRowDismiss = isExpanded && isToggleEnabled
        let showFieldRowDismiss = isExpanded && !isToggleEnabled
        applyInlineDismissVerticalAnchor(useFieldRowAnchor: showFieldRowDismiss)
        applyInlineDismissVisibility(showToggleRowDismiss || showFieldRowDismiss)
        applyTextEntryViewLeadingInset(showFieldRowInlineDismiss: showFieldRowDismiss)
        applyToggleLeadingInset()
        layoutIfNeeded()
    }

    /// Apply visibility without touching the toggle's leading constraint. Intended for use
    /// inside existing animation blocks so that opacity animates with the surrounding layout.
    /// The button is laid out at its full size at all times — only opacity is toggled — so
    /// the chevron icon never renders into a partially-collapsed frame mid-animation.
    func applyInlineDismissVisibility(_ visible: Bool) {
        let effective = visible && !isInlineDismissHidden
        inlineDismissButton.alpha = effective ? 1 : 0
        inlineDismissButton.isUserInteractionEnabled = effective
    }

    /// Switches the inline dismiss button between the toggle-row anchor (top of card) and the
    /// field-row anchor (vertically centered with `textEntryView`). The latter is used when
    /// the toggle is hidden so the X visually shares a row with the inline trailing buttons.
    func applyInlineDismissVerticalAnchor(useFieldRowAnchor: Bool) {
        if useFieldRowAnchor {
            inlineDismissTopConstraint.isActive = false
            inlineDismissCenterYConstraint.isActive = true
        } else {
            inlineDismissCenterYConstraint.isActive = false
            inlineDismissTopConstraint.isActive = true
        }
    }

    /// Pushes the text entry field's leading edge in to leave room for the inline dismiss
    /// when it shares the field row, otherwise lets the field span the card's full width.
    func applyTextEntryViewLeadingInset(showFieldRowInlineDismiss: Bool) {
        lastShowsFieldRowInlineDismiss = showFieldRowInlineDismiss
        let effective = showFieldRowInlineDismiss && !isInlineDismissHidden
        textEntryViewLeadingConstraint.constant = effective
            ? Constants.textEntryViewLeadingWithInlineDismiss
            : (placesLeadingIcon.image == nil ? 0 : Self.placesLeadingIconRoom)
        textEntryView.usesCompactLeadingContentInset = effective
    }

    /// Pulls the toggle flush to the card's leading edge when the inline dismiss is suppressed;
    /// otherwise reserves the slot for the back-chevron button.
    func applyToggleLeadingInset() {
        toggleLeadingConstraint.constant = isInlineDismissHidden
            ? Constants.toggleHorizontalPadding
            : Constants.toggleLeadingWithInlineDismiss
    }

    @objc func handleInlineDismissTap() {
        onInlineDismissTapped?()
    }

    /// Flat, circular back-chevron button hosted inside the card on the leading edge.
    /// Used as the dismiss control across all card positions and toggle states.
    static func makeInlineDismissButton() -> UIButton {
        let button = UIButton(type: .system)
        button.setImage(DesignSystemImages.Glyphs.Size24.chevronLeft, for: .normal)
        button.tintColor = UIColor(designSystemColor: .icons)
        button.backgroundColor = UIColor(designSystemColor: .controlsFillPrimary)
        button.layer.cornerRadius = Constants.inlineDismissSize / 2
        button.translatesAutoresizingMaskIntoConstraints = false
        button.accessibilityLabel = UserText.backButtonTitle
        button.accessibilityIdentifier = "UnifiedToggleInput.Button.Dismiss"
        button.alpha = 0
        button.isUserInteractionEnabled = false
        return button
    }

    /// Liquid Glass on iOS 26+, raised fill on legacy. Used for the fire / voice
    /// accessories flanking the collapsed input pill on Duck.ai tabs.
    static func makeAITabAccessoryButton(image: UIImage?, traitCollection: UITraitCollection, usesFloatingAIChrome: Bool = false) -> UIButton {
        if #available(iOS 26, *) {
            return makeGlassAITabAccessoryButton(image: image, traitCollection: traitCollection, usesFloatingAIChrome: usesFloatingAIChrome)
        }

        let button = makeLegacyAITabAccessoryButton(image: image)
        applyAITabAccessoryShadow(to: button)
        return button
    }

    @available(iOS 26, *)
    private static func makeGlassAITabAccessoryButton(image: UIImage?, traitCollection: UITraitCollection, usesFloatingAIChrome: Bool) -> UIButton {
        var config = glassAccessoryConfiguration(for: traitCollection)
        config.image = image
        config.cornerStyle = .capsule

        let button = UIButton(configuration: config)
        configureAITabAccessoryButton(button)
        if !usesFloatingAIChrome {
            applyAITabAccessoryShadow(to: button)
        }
        return button
    }

    /// Mirrors `AIChatTabChatHeaderView`'s glass-pill style swap: regular glass in light mode
    /// (visible material on white chrome), clear glass in dark mode (lighter, refractive).
    @available(iOS 26, *)
    static func glassAccessoryConfiguration(for traitCollection: UITraitCollection) -> UIButton.Configuration {
        traitCollection.userInterfaceStyle == .dark ? .clearGlass() : .glass()
    }

    private static func makeLegacyAITabAccessoryButton(image: UIImage?) -> UIButton {
        let button = UIButton(type: .system)
        button.setImage(image, for: .normal)
        button.backgroundColor = UIColor(singleUseColor: .unifiedToggleInputCardBackground)
        button.layer.cornerRadius = Constants.aiTabCollapsedAccessorySize / 2
        configureAITabAccessoryButton(button)
        return button
    }

    private static func configureAITabAccessoryButton(_ button: UIButton) {
        button.translatesAutoresizingMaskIntoConstraints = false
        button.tintColor = UIColor(designSystemColor: .icons)
        button.clipsToBounds = false
    }

    private static func applyAITabAccessoryShadow(to button: UIButton, opacity: Float = 0.16) {
        button.layer.shadowColor = UIColor.black.cgColor
        button.layer.shadowOpacity = opacity
        button.layer.shadowOffset = CGSize(width: 0, height: 8)
        button.layer.shadowRadius = 16
    }

}

// MARK: - Setup

private extension UnifiedToggleInputView {

    func setupUI() {
        clipsToBounds = false
        backgroundColor = .clear

        // backgroundColor is applied later by `applyFireModeAppearance` (called at the end of setupUI).
        expandedShadowView.shadows = expandedShadows
        addSubview(expandedShadowView)

        cardView.translatesAutoresizingMaskIntoConstraints = false
        // Init matches `currentLayout = .collapsed`; AI-tab callers transition to `.flanked`
        // via `applyCardLayout` and pick up the capsule radius then.
        cardView.layer.cornerRadius = Constants.cardCornerRadiusCollapsed
        cardView.layer.shadowColor = cardShadowColor
        cardView.layer.shadowOpacity = hasFloatingInputGlass ? 0 : 1.0
        cardView.layer.shadowOffset = CGSize(width: 0, height: 8)
        cardView.layer.shadowRadius = 12
        updateExpandedBorderVisibility(false)
        cardView.isUserInteractionEnabled = false
        addSubview(cardView)
        insertSubview(editReplaceDisclaimerCard, belowSubview: cardView)
        footerCard.translatesAutoresizingMaskIntoConstraints = false
        footerCard.alpha = 0
        footerCard.axis = .vertical
        footerCard.spacing = -UTIFooterCardView.overlap
        insertSubview(footerCard, belowSubview: editReplaceDisclaimerCard)
        addSubview(aiTabCollapsedFireButton)
        addSubview(aiTabCollapsedChatsButton)
        addSubview(aiTabCollapsedMenuButton)

        expandedShadowBottomConstraint = expandedShadowView.bottomAnchor.constraint(equalTo: cardView.bottomAnchor)
        expandedShadowEditBottomConstraint = expandedShadowView.bottomAnchor.constraint(equalTo: editReplaceDisclaimerCard.bottomAnchor)
        expandedShadowEditBottomConstraint.isActive = false
        expandedShadowFooterBottomConstraint = expandedShadowView.bottomAnchor.constraint(equalTo: footerCard.bottomAnchor)
        expandedShadowFooterBottomConstraint.isActive = false
        NSLayoutConstraint.activate([
            expandedShadowView.leadingAnchor.constraint(equalTo: cardView.leadingAnchor),
            expandedShadowView.trailingAnchor.constraint(equalTo: cardView.trailingAnchor),
            expandedShadowView.topAnchor.constraint(equalTo: cardView.topAnchor),
            expandedShadowBottomConstraint,
        ])

        toggleView.translatesAutoresizingMaskIntoConstraints = false
        toggleView.alpha = 0
        toggleView.onModeChanged = { [weak self] mode in
            guard let self else { return }
            // Intent only — coordinator is the single writer of handler.currentToggleState.
            self.delegate?.unifiedToggleInputViewDidChangeMode(self, mode: mode)
        }
        toggleView.onDragStateChanged = { [weak self] isDragging in
            guard let self else { return }
            self.delegate?.unifiedToggleInputView(self, isDraggingToggle: isDragging)
        }
        addSubview(toggleView)

        inlineDismissButton.addTarget(self, action: #selector(handleInlineDismissTap), for: .primaryActionTriggered)
        addSubview(inlineDismissButton)

        textEntryView.translatesAutoresizingMaskIntoConstraints = false
        textEntryView.isExpandable = false
        textEntryView.placeholderTextColor = UIColor(designSystemColor: .textTertiary)
        addSubview(textEntryView)

        attachmentsStrip.translatesAutoresizingMaskIntoConstraints = false
        attachmentsStrip.clipsToBounds = false
        attachmentsStrip.alpha = 0
        attachmentsStrip.onAttachmentsChanged = { [weak self] in
            guard let self else { return }
            updateAttachmentsStripLayout()
            updateSubmitButtonAvailability()
            layoutIfNeeded()
            requestHierarchyLayout()
            onAttachmentsLayoutDidChange?()
        }
        attachmentsStrip.onAttachmentRemoved = { [weak self] id, attachment, isUserInitiated in
            self?.onAttachmentRemoved?(id, attachment, isUserInitiated)
        }
        attachmentsStrip.onAttachmentTapped = { [weak self] id in
            self?.onAttachmentTapped?(id)
        }
        addSubview(attachmentsStrip)

        toolsToolbar.translatesAutoresizingMaskIntoConstraints = false
        toolsToolbar.clipsToBounds = true
        toolsToolbar.alpha = 0
        toolsToolbar.onSubmitTapped = { [weak self] in
            guard let self else { return }
            submitCurrentInput()
        }
        toolsToolbar.onStopGeneratingTapped = { [weak self] in
            self?.handler.stopGeneratingButtonTapped()
        }
        toolsToolbar.onVoiceTapped = { [weak self] in
            self?.handler.aiVoiceChatButtonTapped()
        }
        toolsToolbar.onSelectedToolClearTapped = { [weak self] in
            guard let self else { return }
            delegate?.unifiedToggleInputViewDidClearSelectedTool(self)
        }
        toolsToolbar.onReturnKeyTapped = { [weak self] in
            guard let self else { return }
            delegate?.unifiedToggleInputViewDidTapReturnKey(self)
        }
        toolsToolbar.onModelPickerShown = { [weak self] in
            guard let self else { return }
            delegate?.unifiedToggleInputViewDidShowModelPicker(self)
        }
        toolsToolbar.onReasoningPickerShown = { [weak self] in
            guard let self else { return }
            delegate?.unifiedToggleInputViewDidShowReasoningPicker(self)
        }
        toolsToolbar.onAttachMenuShown = { [weak self] in
            guard let self else { return }
            delegate?.unifiedToggleInputViewDidShowAttachMenu(self)
        }
        addSubview(toolsToolbar)
        toolsToolbar.refreshFireMode(fireMode: handler.isFireTab)

        frozenInputOverlay.translatesAutoresizingMaskIntoConstraints = false
        frozenInputOverlay.backgroundColor = UIColor.systemGray.withAlphaComponent(0.3)
        frozenInputOverlay.isUserInteractionEnabled = false
        frozenInputOverlay.isHidden = true
        frozenInputOverlay.clipsToBounds = true
        addSubview(frozenInputOverlay)
        NSLayoutConstraint.activate([
            frozenInputOverlay.leadingAnchor.constraint(equalTo: cardView.leadingAnchor),
            frozenInputOverlay.trailingAnchor.constraint(equalTo: cardView.trailingAnchor),
            frozenInputOverlay.topAnchor.constraint(equalTo: cardView.topAnchor),
            frozenInputOverlay.bottomAnchor.constraint(equalTo: cardView.bottomAnchor)
        ])

        textEntryView.onTextInputActivated = { [weak self] in
            guard let self, !self.isExpanded else { return }
            self.delegate?.unifiedToggleInputViewDidTapWhileCollapsed(self)
        }

        textEntryView.onTextInputFocusChanged = { [weak self] isFocused in
            self?.handler.textInputFocusChanged(isFocused)
        }

        textEntryView.onAIChatShortcutTapped = { [weak self] in
            self?.onAIChatShortcutTapped?()
        }

        setupConstraints()
        applyFireModeAppearance(isFireTab: handler.isFireTab)
    }

    func setupConstraints() {
        // Initialise with collapsed-pose values to match the default `currentLayout = .collapsed`.
        // `applyCardLayout` early-returns when called with the same layout, so the init values
        // need to match that initial layout exactly. AI-tab callers transition into `.flanked`
        // explicitly; `applyCardLayout(.flanked)` then writes the AI-tab-pose values.
        cardTopConstraint = cardView.topAnchor.constraint(equalTo: topAnchor, constant: Constants.collapsedCardTopMargin)
        cardLeadingConstraint = cardView.leadingAnchor.constraint(equalTo: leadingAnchor, constant: Constants.omnibarMatchingHorizontalMargin)
        // Anchoring to self (not to the flank buttons) keeps voice/fire out of the card's
        // dependency chain. Inner content's intrinsic width pressure can no longer slide
        // voice — Auto Layout has to compress the content instead.
        let flankedHorizontalInset = flankedCardHorizontalInset
        cardLeadingFlankedConstraint = cardView.leadingAnchor.constraint(equalTo: leadingAnchor, constant: flankedHorizontalInset)
        cardLeadingFlankedConstraint.isActive = false
        cardTrailingConstraint = cardView.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -Constants.omnibarMatchingHorizontalMargin)
        cardTrailingFlankedConstraint = cardView.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -flankedHorizontalInset)
        cardTrailingFlankedConstraint.isActive = false
        cardBottomConstraint = cardView.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -Constants.collapsedCardBottomMargin)
        cardEditBottomConstraint = cardView.bottomAnchor.constraint(equalTo: editReplaceDisclaimerCard.topAnchor, constant: Constants.editDisclaimerOverlap)
        cardEditBottomConstraint.isActive = false
        cardFooterBottomConstraint = cardView.bottomAnchor.constraint(equalTo: footerCard.topAnchor, constant: UTIFooterCardView.overlap)
        cardFooterBottomConstraint.isActive = false
        editDisclaimerBottomConstraint = editReplaceDisclaimerCard.bottomAnchor.constraint(equalTo: bottomAnchor,
                                                                                           constant: -Constants.cardVerticalMarginBottom)
        editDisclaimerBottomConstraint.isActive = true
        footerCollapsedHeightConstraint = footerCard.heightAnchor.constraint(equalToConstant: UTIFooterCardView.overlap)
        footerCollapsedHeightConstraint.isActive = true
        cardPinnedHeightConstraint = cardView.heightAnchor.constraint(equalToConstant: Constants.collapsedCardHeight)
        cardPinnedHeightConstraint.priority = .defaultHigh
        cardPinnedHeightConstraint.isActive = true
        toggleTopConstraint = toggleView.topAnchor.constraint(equalTo: cardView.topAnchor, constant: 0)
        toggleLeadingConstraint = toggleView.leadingAnchor.constraint(equalTo: cardView.leadingAnchor, constant: Constants.toggleLeadingWithInlineDismiss)
        toggleHeightConstraint = toggleView.heightAnchor.constraint(equalToConstant: 0)
        inlineDismissTopConstraint = inlineDismissButton.topAnchor.constraint(equalTo: cardView.topAnchor, constant: Constants.toggleTopPadding)
        inlineDismissCenterYConstraint = inlineDismissButton.centerYAnchor.constraint(equalTo: textEntryView.centerYAnchor)
        // `inputTopConstraint` and `inputBottomConstraint` keep their meaning in both orders, so every
        // caller that mutates their constants stays correct.
        if placesAttachmentsAboveInput {
            inputTopConstraint = attachmentsStrip.topAnchor.constraint(equalTo: toggleView.bottomAnchor, constant: 0)
            attachmentsStripChainConstraint = textEntryView.topAnchor.constraint(equalTo: attachmentsStrip.bottomAnchor)
            inputBottomConstraint = toolsToolbar.topAnchor.constraint(equalTo: textEntryView.bottomAnchor)
        } else {
            inputTopConstraint = textEntryView.topAnchor.constraint(equalTo: toggleView.bottomAnchor, constant: 0)
            inputBottomConstraint = attachmentsStrip.topAnchor.constraint(equalTo: textEntryView.bottomAnchor)
            attachmentsStripChainConstraint = toolsToolbar.topAnchor.constraint(equalTo: attachmentsStrip.bottomAnchor)
        }
        omnibarMatchedTextCenterYConstraint = textEntryView.centerYAnchor.constraint(equalTo: cardView.centerYAnchor)
        textEntryViewLeadingConstraint = textEntryView.leadingAnchor.constraint(equalTo: cardView.leadingAnchor)
        textEntryViewTrailingConstraint = textEntryView.trailingAnchor.constraint(equalTo: cardView.trailingAnchor)
        toolbarBottomConstraint = toolsToolbar.bottomAnchor.constraint(equalTo: cardView.bottomAnchor)
        attachmentsStripHeightConstraint = attachmentsStrip.heightAnchor.constraint(equalToConstant: 0)
        toolbarHeightConstraint = toolsToolbar.heightAnchor.constraint(equalToConstant: 0)
        // Every constant is the button's distance from its own edge, so one margin drives all three.
        flankingButtonEdgeConstraints = [
            aiTabCollapsedFireButton.leadingAnchor.constraint(equalTo: leadingAnchor, constant: flankingButtonMargin),
            aiTabCollapsedChatsButton.leadingAnchor.constraint(equalTo: leadingAnchor, constant: flankingButtonMargin),
            trailingAnchor.constraint(equalTo: aiTabCollapsedMenuButton.trailingAnchor, constant: flankingButtonMargin),
        ]

        NSLayoutConstraint.activate([
            cardTopConstraint,
            cardLeadingConstraint,
            cardTrailingConstraint,
            cardBottomConstraint,

            footerCard.leadingAnchor.constraint(equalTo: cardView.leadingAnchor),
            footerCard.trailingAnchor.constraint(equalTo: cardView.trailingAnchor),
            footerCard.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -Constants.cardVerticalMarginBottom),

            editReplaceDisclaimerCard.leadingAnchor.constraint(equalTo: cardView.leadingAnchor),
            editReplaceDisclaimerCard.trailingAnchor.constraint(equalTo: cardView.trailingAnchor),

            toggleTopConstraint,
            toggleLeadingConstraint,
            toggleView.trailingAnchor.constraint(equalTo: cardView.trailingAnchor, constant: -Constants.toggleHorizontalPadding),
            toggleHeightConstraint,

            inlineDismissTopConstraint,
            inlineDismissButton.leadingAnchor.constraint(equalTo: cardView.leadingAnchor, constant: Constants.inlineDismissLeadingPadding),
            inlineDismissButton.widthAnchor.constraint(equalToConstant: Constants.inlineDismissSize),
            inlineDismissButton.heightAnchor.constraint(equalToConstant: Constants.inlineDismissSize),

            inputTopConstraint,
            textEntryViewLeadingConstraint,
            textEntryViewTrailingConstraint,

            inputBottomConstraint,
            attachmentsStrip.leadingAnchor.constraint(equalTo: cardView.leadingAnchor),
            attachmentsStrip.trailingAnchor.constraint(equalTo: cardView.trailingAnchor),
            attachmentsStripHeightConstraint,

            attachmentsStripChainConstraint,
            toolsToolbar.leadingAnchor.constraint(equalTo: cardView.leadingAnchor),
            toolsToolbar.trailingAnchor.constraint(equalTo: cardView.trailingAnchor),
            toolbarBottomConstraint,
            toolbarHeightConstraint,

            flankingButtonEdgeConstraints[0],
            aiTabCollapsedFireButton.centerYAnchor.constraint(equalTo: cardView.centerYAnchor),
            aiTabCollapsedFireButton.widthAnchor.constraint(equalToConstant: Constants.aiTabCollapsedAccessorySize),
            aiTabCollapsedFireButton.heightAnchor.constraint(equalToConstant: Constants.aiTabCollapsedAccessorySize),

            flankingButtonEdgeConstraints[1],
            aiTabCollapsedChatsButton.centerYAnchor.constraint(equalTo: cardView.centerYAnchor),
            aiTabCollapsedChatsButton.widthAnchor.constraint(equalToConstant: Constants.aiTabCollapsedAccessorySize),
            aiTabCollapsedChatsButton.heightAnchor.constraint(equalToConstant: Constants.aiTabCollapsedAccessorySize),

            flankingButtonEdgeConstraints[2],
            aiTabCollapsedMenuButton.centerYAnchor.constraint(equalTo: cardView.centerYAnchor),
            aiTabCollapsedMenuButton.widthAnchor.constraint(equalToConstant: Constants.aiTabCollapsedAccessorySize),
            aiTabCollapsedMenuButton.heightAnchor.constraint(equalToConstant: Constants.aiTabCollapsedAccessorySize),
        ])
    }

    func setupSubscriptions() {
        newTabPageCustomizationStore.themePublisher
            .dropFirst()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                guard let self, usesNewTabPageCardBackground else { return }
                applyFireModeAppearance(isFireTab: handler.isFireTab)
            }
            .store(in: &cancellables)

        handler.textSubmissionPublisher
            .receive(on: DispatchQueue.main)
            .sink { [weak self] submission in
                guard let self else { return }
                delegate?.unifiedToggleInputViewDidSubmitText(self, text: submission.text, mode: submission.mode, trigger: submission.trigger)
            }
            .store(in: &cancellables)

        handler.currentTextPublisher
            .receive(on: DispatchQueue.main)
            .sink { [weak self] text in
                guard let self else { return }
                updateSubmitButtonAvailability()
                delegate?.unifiedToggleInputViewDidChangeText(self, text: text)
            }
            .store(in: &cancellables)

        handler.toggleStatePublisher
            .receive(on: DispatchQueue.main)
            .removeDuplicates()
            .sink { [weak self] mode in
                guard let self else { return }
                toggleView.setMode(mode, animated: true)
                let needsToolbarLayout = currentLayout.showsToolbar != (mode == .aiChat)
                if needsToolbarLayout {
                    updateToolbarVisibility(for: mode, animated: true)
                }
                updateSubmitButtonAvailability()
            }
            .store(in: &cancellables)

        handler.usesReturnKeySubmitButtonStylePublisher
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                self?.updateSubmitButtonStyle()
            }
            .store(in: &cancellables)

        handler.termsOfServiceSendButtonPublisher
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                self?.updateSubmitButtonStyle()
            }
            .store(in: &cancellables)

        handler.reservesTermsOfServiceSendButtonPublisher
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                self?.updateSubmitButtonStyle()
            }
            .store(in: &cancellables)

        textEntryView.textHeightChangeSubject
            .sink { [weak self] in
                self?.requestHierarchyLayout()
            }
            .store(in: &cancellables)
    }
}
