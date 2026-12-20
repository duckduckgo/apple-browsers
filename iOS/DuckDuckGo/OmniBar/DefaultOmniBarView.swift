//
//  DefaultOmniBarView.swift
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
import UIKit
import DesignResourcesKit
import DesignResourcesKitIcons
import SwiftUI
import UIComponents

public enum OmniBarIcon {
    case duckPlayer
    case duckAI
    case specialError

    var image: UIImage {
        switch self {
        case .duckPlayer:
            return UIImage(resource: .duckPlayerURLIcon)
        case .duckAI:
            return DesignSystemImages.Color.Size24.duckAI
        case .specialError:
            return DesignSystemImages.Glyphs.Size24.globe
        }
    }
}

final class DefaultOmniBarView: UIView, OmniBarView, ExpandableOmniBarView {

    var textField: TextFieldWithInsets! { searchAreaView.textField }
    var privacyInfoContainer: PrivacyInfoContainerView! { searchAreaView.privacyInfoContainer }
    var notificationContainer: OmniBarNotificationContainerView! { searchAreaView.notificationContainer }
    var searchLoupe: UIView! { searchAreaView.loupeIconView }
    var dismissButton: UIButton! { searchAreaView.dismissButtonView }
    var leftIconContainerView: UIView! { searchAreaView.leftIconContainer }
    var customIconView: UIImageView { searchAreaView.customIconView }
    var clearButton: UIButton! { searchAreaView.clearButton }
    var backButton: UIButton! { backButtonView }
    var forwardButton: UIButton! { forwardButtonView }
    var settingsButton: UIButton! { settingsButtonView }
    var cancelButton: UIButton! { searchAreaView.cancelButton }
    var bookmarksButton: UIButton! { bookmarksButtonView }
    var aiChatButton: UIButton! { searchAreaView.aiChatButton }
    var menuButton: UIButton! { menuButtonView }
    var fireButton: UIButton! { fireButtonView }
    var refreshButton: UIButton! { searchAreaView.reloadButton }
    var customizableButton: UIButton! { searchAreaView.customizableButton }
    var urlSeparatorView: UIView { searchAreaView.separatorView }
    var privacyIconView: UIView? { privacyInfoContainer.privacyIcon }
    var searchContainer: UIView! { searchAreaContainerView }
    var expectedHeight: CGFloat {
        isBottomFloatingField ? Metrics.floatingEmbeddedHeight : Metrics.height
    }

    func embeddedFieldFrame(in omnibarFrame: CGRect) -> CGRect? {
        guard isBottomFloatingField else { return nil }
        var frame = omnibarFrame
        frame.size.height = expectedHeight
        return frame.insetBy(dx: Metrics.textAreaHorizontalPadding, dy: Metrics.floatingEmbeddedTextAreaPadding)
    }

    var placeholderLeadingOffsetInField: CGFloat {
        layoutIfNeeded()
        let origin = textField.placeholderRect(forBounds: textField.bounds).origin
        return textField.convert(origin, to: searchContainer).x
    }

    static let expectedHeight: CGFloat = Metrics.height
    static let bottomPositionFieldBottomPadding: CGFloat = Metrics.textAreaBottomPaddingAdjustedSpacing

    private var readableSearchAreaWidthConstraint: NSLayoutConstraint?
    private var largeSizeSpacingConstraint: NSLayoutConstraint?
    private var searchAreaCenterXConstraint: NSLayoutConstraint?
    private var textAreaTopPaddingConstraint: NSLayoutConstraint?
    private var textAreaBottomPaddingConstraint: NSLayoutConstraint?
    private var searchAreaPreferredHeightConstraint: NSLayoutConstraint?
    private var stackViewLeadingConstraint: NSLayoutConstraint?
    private var stackViewTrailingConstraint: NSLayoutConstraint?
    /// Leading and trailing edges against the corner-adapted safe area, swapped in for the phone landscape layout.
    private var cornerAdaptedStackViewConstraints: [NSLayoutConstraint] = []
    private var compactSearchAreaAlignmentConstraints: [NSLayoutConstraint] = []

    let fieldContainerLayoutGuide = UILayoutGuide()

    // iPad elements

    var isHomeButtonHidden: Bool {
        get { homeButtonView.isHidden }
        set {
            homeButtonView.isHidden = newValue
            homeButtonSeparatorView.isHidden = newValue
        }
    }

    var isBackButtonHidden: Bool {
        get { backButtonView.isHidden }
        set { backButtonView.isHidden = newValue }
    }

    var isForwardButtonHidden: Bool {
        get { forwardButtonView.isHidden }
        set { forwardButtonView.isHidden = newValue }
    }

    var isBookmarksButtonHidden: Bool {
        get { bookmarksButtonView.isHidden && leadingBookmarksButtonView.isHidden }
        set {
            bookmarksButtonView.isHidden = newValue
            leadingBookmarksButtonView.isHidden = newValue
        }
    }

    func setBookmarksPosition(leading: Bool, hidden: Bool) {
        leadingBookmarksButtonView.isHidden = leading ? hidden : true
        bookmarksButtonView.isHidden = leading ? true : hidden
    }

    var isPasswordsButtonHidden: Bool {
        get { passwordsButtonView.isHidden }
        set { passwordsButtonView.isHidden = newValue }
    }

    var isMenuButtonHidden: Bool {
        get { menuButtonView.isHidden }
        set { menuButtonView.isHidden = newValue }
    }

    var isSettingsButtonHidden: Bool {
        get { settingsButtonView.isHidden }
        set { settingsButtonView.isHidden = newValue }
    }

    var isFireButtonHidden: Bool {
        get { fireButtonView.isHidden }
        set { fireButtonView.isHidden = newValue }
    }

    var isTabSwitcherButtonHidden: Bool {
        get { tabSwitcherContainerView.isHidden }
        set { tabSwitcherContainerView.isHidden = newValue }
    }

    // Universal elements

    var isPrivacyInfoContainerHidden: Bool {
        get { privacyInfoContainer.isHidden }
        set { privacyInfoContainer.isHidden = newValue }
    }

    var isClearButtonHidden: Bool {
        get { searchAreaView.clearButton.isHidden }
        set { searchAreaView.clearButton.isHidden = newValue }
    }

    var isCancelButtonHidden: Bool {
        get { searchAreaView.cancelButton.isHidden }
        set { searchAreaView.cancelButton.isHidden = newValue }
    }
    var isRefreshButtonHidden: Bool {
        get { searchAreaView.reloadButton.isHidden }
        set { searchAreaView.reloadButton.isHidden = newValue }
    }
    
    var isExternalRefreshButtonHidden: Bool {
        get { externalRefreshButtonView.isHidden }
        set { externalRefreshButtonView.isHidden = newValue }
    }

    var isCustomizableButtonHidden: Bool {
        get { searchAreaView.customizableButton.isHidden }
        set { searchAreaView.customizableButton.isHidden = newValue }
    }

    var isVoiceSearchButtonHidden: Bool {
        get { searchAreaView.voiceSearchButton.isHidden }
        set {
            searchAreaView.voiceSearchButton.isHidden = newValue
            // We want the clear button closer to the microphone if they're both visible
            // https://app.asana.com/1/137249556945/project/1206226850447395/task/1209950595275304
            searchAreaView.reduceClearButtonSpacing(!newValue)
        }
    }
    var isAbortButtonHidden: Bool {
        get { searchAreaView.cancelButton.isHidden }
        set { searchAreaView.cancelButton.isHidden = newValue }
    }

    var isAIChatButtonHidden: Bool {
        get { searchAreaView.aiChatButton.isHidden }
        set { searchAreaView.aiChatButton.isHidden = newValue }
    }
    
    var isModeToggleHidden: Bool {
        get { searchAreaView.isModeToggleHidden }
        set { searchAreaView.isModeToggleHidden = newValue }
    }
    
    var selectedModeToggleState: TextEntryMode {
        get { searchAreaView.modeToggleView.selectedMode }
        set { searchAreaView.modeToggleView.selectedMode = newValue }
    }

    var isSearchLoupeHidden: Bool {
        get { searchLoupe.isHidden }
        set { searchLoupe.isHidden = newValue }
    }

    var isDismissButtonHidden: Bool {
        get { searchAreaView.dismissButtonView.isHidden }
        set { searchAreaView.dismissButtonView.isHidden = newValue }
    }

    /// When true, `safeAreaInsets` returns `.zero` because the parent container
    /// (e.g. `OmniBarCell`) already accounts for safe area via its own layout guide constraints.
    /// This prevents the system-calculated insets from shifting during horizontal scrolling.
    var safeAreaManagedByContainer = false

    override var safeAreaInsets: UIEdgeInsets {
        safeAreaManagedByContainer ? .zero : super.safeAreaInsets
    }

    private(set) var layoutMode: OmniBarLayoutMode = .compact

    var isExpandedPhoneLayout = false {
        didSet {
            updateVerticalSpacing()
        }
    }

    func setLayoutMode(_ newMode: OmniBarLayoutMode, animated: Bool = false) {
        guard layoutMode != newMode else { return }

        if animated {
            layoutIfNeeded()
            let entering = newMode == .compact
            if entering {
                UIView.animate(withDuration: 0.4, delay: 0, usingSpringWithDamping: 0.85, initialSpringVelocity: 0, options: []) {
                    self.leadingButtonsContainer.alpha = 0
                    self.trailingButtonsContainer.alpha = 0
                    self.applyLayoutMode(newMode)
                    self.layoutIfNeeded()
                }
            } else {
                leadingButtonsContainer.alpha = 0
                trailingButtonsContainer.alpha = 0
                UIView.animate(withDuration: 0.4, delay: 0, usingSpringWithDamping: 0.85, initialSpringVelocity: 0, options: []) {
                    self.leadingButtonsContainer.alpha = 1
                    self.trailingButtonsContainer.alpha = 1
                    self.applyLayoutMode(newMode)
                    self.layoutIfNeeded()
                }
            }
        } else {
            applyLayoutMode(newMode)
        }
    }

    private func applyLayoutMode(_ newMode: OmniBarLayoutMode) {
        layoutMode = newMode
        let showButtons = newMode != .compact
        if showButtons {
            NSLayoutConstraint.deactivate(compactSearchAreaAlignmentConstraints)
            leadingButtonsContainer.isHidden = false
            trailingButtonsContainer.isHidden = false
        } else {
            leadingButtonsContainer.isHidden = true
            trailingButtonsContainer.isHidden = true
            NSLayoutConstraint.activate(compactSearchAreaAlignmentConstraints)
        }
        readableSearchAreaWidthConstraint?.isActive = showButtons && newMode == .expandedPad
        largeSizeSpacingConstraint?.isActive = showButtons

        let isExpandedPhone = newMode == .expandedPhone
        // The phone landscape button groups differ in width, so centring the field would leave space unused beside the narrower one.
        searchAreaCenterXConstraint?.isActive = !isExpandedPhone
        leadingButtonsContainer.spacing = isExpandedPhone ? Metrics.expandedPhoneSizeButtonSpacing : Metrics.iPadButtonSpacing
        trailingButtonsContainer.spacing = isExpandedPhone ? Metrics.expandedPhoneSizeButtonSpacing : Metrics.iPadButtonSpacing
        stackView.spacing = isExpandedPhone ? Metrics.expandedPhoneSizeSpacing : Metrics.expandedPadSizeSpacing
        let leadingMargin = isExpandedPhone ? Metrics.expandedPhoneSizeMargins.leading : Metrics.textAreaHorizontalPadding
        let trailingMargin = isExpandedPhone ? Metrics.expandedPhoneSizeMargins.trailing : Metrics.textAreaHorizontalPadding
        stackViewLeadingConstraint?.constant = leadingMargin
        stackViewTrailingConstraint?.constant = -trailingMargin
        cornerAdaptedStackViewConstraints.first?.constant = leadingMargin
        cornerAdaptedStackViewConstraints.last?.constant = -trailingMargin
        let safeAreaConstraints = [stackViewLeadingConstraint, stackViewTrailingConstraint].compactMap { $0 }
        // The landscape bar runs along the top of the screen, where it can reach the rounded corners when there's no
        // side inset, such as on iPhone Duo with the status bar in the vertical bar.
        let usesCornerAdaptation = isExpandedPhone && !cornerAdaptedStackViewConstraints.isEmpty
        NSLayoutConstraint.deactivate(usesCornerAdaptation ? safeAreaConstraints : cornerAdaptedStackViewConstraints)
        NSLayoutConstraint.activate(usesCornerAdaptation ? cornerAdaptedStackViewConstraints : safeAreaConstraints)
        updateVerticalSpacing()
    }

    var isUsingSmallTopSpacing: Bool = false {
        didSet {
            updateVerticalSpacing()
        }
    }

    var isShowingSeparator: Bool = false {
        didSet {
            searchAreaView.separatorView.isHidden = !isShowingSeparator
        }
    }

    var isActiveState: Bool = false {
        didSet {
            updateActiveState()
        }
    }

    private var fireMode: Bool = false

    var onTextEntered: (() -> Void)?
    var onVoiceSearchButtonPressed: (() -> Void)?
    var onAbortButtonPressed: (() -> Void)?
    var onClearButtonPressed: (() -> Void)?
    var onPrivacyIconPressed: (() -> Void)?
    var onMenuButtonPressed: (() -> Void)?
    var onMenuButtonLongPressed: (() -> Void)?
    var onTrackersViewPressed: (() -> Void)?
    var onSettingsButtonPressed: (() -> Void)?
    var onSettingsButtonLongPressed: (() -> Void)?
    var onCancelPressed: (() -> Void)?
    var onRefreshPressed: (() -> Void)?
    var onCustomizableButtonPressed: (() -> Void)?
    var onHomePressed: (() -> Void)?
    var onBackPressed: (() -> Void)?
    var onForwardPressed: (() -> Void)?
    var onBookmarksPressed: (() -> Void)?
    var onPasswordsPressed: (() -> Void)?
    var onAIChatPressed: (() -> Void)?
    var onDismissPressed: (() -> Void)?
    var onFirePressed: (() -> Void)?
    var onSearchModePressed: (() -> Void)?
    var onAIChatModePressed: (() -> Void)?
    
    var longPressMenuProvider: (() -> UIMenu?)? {
        didSet {
            refreshLongPressMenuAvailability()
        }
    }
    var onLongPressMenuDisplayed: (() -> Void)?

    // MARK: - Properties

    var text: String? {
        get { textField.text }
        set { textField.text = newValue }
    }

    var backButtonMenu: UIMenu? {
        get { backButton.menu }
        set { backButton.menu = newValue }
    }

    var forwardButtonMenu: UIMenu? {
        get { forwardButton.menu }
        set { forwardButton.menu = newValue }
    }

    let settingsButtonView = BrowserChromeButton()
    let bookmarksButtonView = BrowserChromeButton()
    /// Needed because UIStackView doesn't support reparenting — one in leading, one in trailing.
    let leadingBookmarksButtonView = BrowserChromeButton()
    let passwordsButtonView = BrowserChromeButton()
    let menuButtonView = BrowserChromeButton()
    let forwardButtonView = BrowserChromeButton()
    let backButtonView = BrowserChromeButton()
    let homeButtonView = BrowserChromeButton()
    let homeButtonSeparatorView = URLSeparatorView()
    let externalRefreshButtonView = BrowserChromeButton()
    let fireButtonView = BrowserChromeButton()
    let tabSwitcherContainerView = UIView()

    // MARK: - iPad Duck.ai Expanded Search Area (stored properties)

    let aiChatSendButton: UIButton = {
        let button = UIButton(type: .system)
        button.translatesAutoresizingMaskIntoConstraints = false
        button.setImage(DesignSystemImages.Glyphs.Size24.arrowRightSmall, for: .normal)
        button.titleLabel?.font = AIChatSubmitButtonTitle.font
        button.isHidden = true
        button.layer.cornerRadius = Metrics.sendButtonSize / 2
        button.layer.masksToBounds = true
        return button
    }()

    private lazy var aiChatSendButtonWidthConstraint = aiChatSendButton.widthAnchor.constraint(equalToConstant: Metrics.sendButtonSize)

    /// While the Terms of Service disclaimer shows, the send button reads the label it names ("Ask" or "Create")
    /// and Return adds a new line.
    var termsOfServiceSendButton: DuckAiTermsOfServiceSendButton? {
        didSet {
            guard (oldValue == nil) != (termsOfServiceSendButton == nil) else { return }
            aiChatTextView.keyboardType = aiChatKeyboardType
            if aiChatTextView.isFirstResponder { aiChatTextView.reloadInputViews() }
        }
    }

    /// The web-search keyboard always draws Return as Go, so only the default one shows a new-line key.
    private var aiChatKeyboardType: UIKeyboardType { termsOfServiceSendButton == nil ? .webSearch : .default }

    var onAIChatSendPressed: (() -> Void)?

    let modelPickerButton: UIButton = {
        var config = UIButton.Configuration.plain()
        config.image = UIImage(systemName: "chevron.down")?.withConfiguration(
            UIImage.SymbolConfiguration(pointSize: 10, weight: .medium)
        )
        config.imagePlacement = .trailing
        config.imagePadding = Metrics.modelPickerChipSpacing
        config.titleLineBreakMode = .byTruncatingTail
        config.contentInsets = NSDirectionalEdgeInsets(
            top: 0,
            leading: Metrics.modelPickerChipHorizontalPadding,
            bottom: 0,
            trailing: Metrics.modelPickerChipHorizontalPadding
        )
        config.baseForegroundColor = UIColor(designSystemColor: .textPrimary)
        config.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { attributes in
            var updated = attributes
            updated.font = .daxSubheadRegular()
            return updated
        }
        config.background.strokeColor = UIColor(designSystemColor: .lines)
        config.background.strokeWidth = 1
        config.cornerStyle = .capsule

        let button = UIButton(configuration: config)
        button.translatesAutoresizingMaskIntoConstraints = false
        button.accessibilityIdentifier = "AIChat.Omnibar.iPad.ModelPicker"
        button.isHidden = true
        // High (not required) hugging so the leading `>=` constraint wins and the title
        // truncates rather than producing an unsatisfiable layout for long model names.
        button.setContentHuggingPriority(.defaultHigh, for: .horizontal)
        button.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        button.titleLabel?.lineBreakMode = .byTruncatingTail
        if #available(iOS 16.0, *) {
            button.preferredMenuElementOrder = .fixed
        }
        return button
    }()

    /// Enables the model picker chip.
    var isModelPickerEnabled: Bool = false {
        didSet { refreshModelPickerVisibility() }
    }

    /// The short name shown on the model picker chip. The chip stays hidden while this is empty.
    var aiChatModelName: String? {
        didSet {
            modelPickerButton.configuration?.title = aiChatModelName
            refreshModelPickerVisibility()
        }
    }

    /// The pull-down menu listing selectable models. Setting it enables the chip's primary action.
    var aiChatModelPickerMenu: UIMenu? {
        get { modelPickerButton.menu }
        set {
            modelPickerButton.menu = newValue
            modelPickerButton.showsMenuAsPrimaryAction = (newValue != nil)
        }
    }

    var isAIChatModelPickerReadOnly: Bool = false {
        didSet {
            modelPickerButton.configuration?.image = isAIChatModelPickerReadOnly
                ? nil
                : UIImage(systemName: "chevron.down")?.withConfiguration(
                    UIImage.SymbolConfiguration(pointSize: 10, weight: .medium)
                )
            modelPickerButton.showsMenuAsPrimaryAction = !isAIChatModelPickerReadOnly && modelPickerButton.menu != nil
        }
    }

    private var canShowModelPicker: Bool {
        isModelPickerEnabled && !(aiChatModelName?.isEmpty ?? true)
    }

    let reasoningPickerButton: UIButton = {
        let button = UIButton(type: .system)
        button.translatesAutoresizingMaskIntoConstraints = false
        button.accessibilityIdentifier = "AIChat.Omnibar.iPad.ReasoningPicker"
        button.tintColor = UIColor(designSystemColor: .iconsSecondary)
        button.isHidden = true
        button.setContentHuggingPriority(.required, for: .horizontal)
        button.setContentCompressionResistancePriority(.required, for: .horizontal)
        if #available(iOS 16.0, *) {
            button.preferredMenuElementOrder = .fixed
        }
        return button
    }()

    /// Enables the reasoning picker chip.
    var isReasoningPickerEnabled: Bool = false {
        didSet { refreshReasoningPickerVisibility() }
    }

    /// The glyph for the selected reasoning mode. The chip stays hidden while this is nil —
    /// i.e. when the selected model doesn't support a reasoning picker.
    var aiChatReasoningIcon: UIImage? {
        didSet {
            reasoningPickerButton.setImage(aiChatReasoningIcon, for: .normal)
            refreshReasoningPickerVisibility()
        }
    }

    /// The pull-down menu listing reasoning modes. Setting it enables the chip's primary action.
    var aiChatReasoningPickerMenu: UIMenu? {
        get { reasoningPickerButton.menu }
        set {
            reasoningPickerButton.menu = newValue
            reasoningPickerButton.showsMenuAsPrimaryAction = (newValue != nil)
        }
    }

    private var canShowReasoningPicker: Bool {
        isReasoningPickerEnabled && aiChatReasoningIcon != nil
    }

    let toolPickerButton: UIButton = {
        let button = UIButton(type: .system)
        button.translatesAutoresizingMaskIntoConstraints = false
        button.accessibilityIdentifier = "AIChat.Omnibar.iPad.ToolPicker"
        button.accessibilityLabel = UserText.aiChatToolbarToolsButtonAccessibilityLabel
        button.setImage(DesignSystemImages.Glyphs.Size24.options, for: .normal)
        button.tintColor = UIColor(designSystemColor: .iconsSecondary)
        button.isHidden = true
        button.setContentHuggingPriority(.required, for: .horizontal)
        button.setContentCompressionResistancePriority(.required, for: .horizontal)
        if #available(iOS 16.0, *) {
            button.preferredMenuElementOrder = .fixed
        }
        return button
    }()

    /// Enables the tool picker chip.
    var isToolPickerEnabled: Bool = false {
        didSet { refreshToolPickerVisibility() }
    }

    /// The pull-down menu listing selectable tools. Setting it enables the chip's primary action;
    /// setting it nil hides the chip — i.e. when the selected model offers no tools.
    var aiChatToolPickerMenu: UIMenu? {
        get { toolPickerButton.menu }
        set {
            toolPickerButton.menu = newValue
            toolPickerButton.showsMenuAsPrimaryAction = (newValue != nil)
            refreshToolPickerVisibility()
        }
    }

    var selectedTool: AIChatRAGTool? {
        didSet {
            selectedToolIconView.image = selectedTool?.toolbarChipIcon
            selectedToolChipView.accessibilityLabel = selectedTool?.toolbarChipAccessibilityLabel
            refreshSelectedToolBadgeVisibility()
        }
    }

    /// Fired when the badge's clear (✕) button is tapped, so the host can deselect the tool.
    var onSelectedToolClearTapped: (() -> Void)?
    var onCreateImageModelSwitchNoticeDismissed: (() -> Void)?
    var onFooterLinkTapped: ((UTIFooterItem.ID, URL) -> Void)?
    var onFooterPrimaryTapped: ((UTIFooterItem.ID) -> Void)?
    var onFooterDismissTapped: ((UTIFooterItem.ID) -> Void)?
    var onFooterVisibilityChanged: (([UTIFooterItem.ID]) -> Void)?

    private var canShowToolPicker: Bool {
        isToolPickerEnabled && toolPickerButton.menu != nil
    }

    private var canShowSelectedToolBadge: Bool {
        canShowToolPicker && selectedTool != nil
    }

    private lazy var selectedToolIconView: UIImageView = {
        let imageView = UIImageView()
        imageView.translatesAutoresizingMaskIntoConstraints = false
        imageView.tintColor = UIColor(designSystemColor: .textPrimary)
        imageView.contentMode = .scaleAspectFit
        imageView.setContentHuggingPriority(.required, for: .horizontal)
        imageView.setContentCompressionResistancePriority(.required, for: .horizontal)
        NSLayoutConstraint.activate([
            imageView.widthAnchor.constraint(equalToConstant: Metrics.selectedToolIconSize),
            imageView.heightAnchor.constraint(equalToConstant: Metrics.selectedToolIconSize),
        ])
        return imageView
    }()

    private lazy var selectedToolClearButton: UIButton = {
        let button = UIButton(type: .system)
        button.translatesAutoresizingMaskIntoConstraints = false
        button.setImage(DesignSystemImages.Glyphs.Size16.close, for: .normal)
        button.tintColor = UIColor(designSystemColor: .textPrimary)
        button.accessibilityLabel = UserText.aiChatToolbarClearSelectedToolAccessibilityLabel
        button.accessibilityIdentifier = "AIChat.Omnibar.iPad.SelectedToolBadge.Clear"
        button.setContentHuggingPriority(.required, for: .horizontal)
        button.setContentCompressionResistancePriority(.required, for: .horizontal)
        button.addTarget(self, action: #selector(selectedToolClearButtonTapped), for: .primaryActionTriggered)
        NSLayoutConstraint.activate([
            button.widthAnchor.constraint(equalToConstant: Metrics.selectedToolClearButtonSize),
            button.heightAnchor.constraint(equalToConstant: Metrics.selectedToolClearButtonSize),
        ])
        return button
    }()

    private lazy var selectedToolChipView: UIView = {
        let view = UIView()
        view.translatesAutoresizingMaskIntoConstraints = false
        view.backgroundColor = UIColor(designSystemColor: .controlsFillPrimary)
        view.layer.cornerRadius = Metrics.selectedToolChipHeight / 2
        view.isHidden = true
        view.accessibilityIdentifier = "AIChat.Omnibar.iPad.SelectedToolBadge"

        let stackView = UIStackView(arrangedSubviews: [selectedToolIconView, selectedToolClearButton])
        stackView.translatesAutoresizingMaskIntoConstraints = false
        stackView.axis = .horizontal
        stackView.alignment = .center
        stackView.spacing = Metrics.selectedToolChipSpacing
        view.addSubview(stackView)

        NSLayoutConstraint.activate([
            stackView.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: Metrics.selectedToolChipHorizontalPadding),
            stackView.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -Metrics.selectedToolChipHorizontalPadding),
            stackView.topAnchor.constraint(equalTo: view.topAnchor),
            stackView.bottomAnchor.constraint(equalTo: view.bottomAnchor),
        ])
        return view
    }()

    @objc private func selectedToolClearButtonTapped() {
        onSelectedToolClearTapped?()
    }

    let attachButton: UIButton = {
        let button = UIButton(type: .system)
        button.translatesAutoresizingMaskIntoConstraints = false
        button.accessibilityIdentifier = "AIChat.Omnibar.iPad.Attach"
        button.accessibilityLabel = UserText.aiChatToolbarAttachButtonAccessibilityLabel
        button.setImage(DesignSystemImages.Glyphs.Size24.attach, for: .normal)
        button.tintColor = UIColor(designSystemColor: .iconsSecondary)
        button.isHidden = true
        button.setContentHuggingPriority(.required, for: .horizontal)
        button.setContentCompressionResistancePriority(.required, for: .horizontal)
        if #available(iOS 16.0, *) {
            button.preferredMenuElementOrder = .fixed
        }
        return button
    }()

    /// Enables the attach button.
    var isAttachButtonEnabled: Bool = false {
        didSet { refreshAttachButtonVisibility() }
    }

    /// Whether the attach button should occupy its toolbar slot. Kept separate from the menu so an
    /// unavailable button can remain visible but disabled.
    var isAIChatAttachmentButtonVisible: Bool = false {
        didSet { refreshAttachButtonVisibility() }
    }

    /// The menu offering photo / camera / file pickers. A nil menu disables the visible button.
    var aiChatAttachmentMenu: UIMenu? {
        get { attachButton.menu }
        set {
            attachButton.menu = newValue
            attachButton.showsMenuAsPrimaryAction = (newValue != nil)
            refreshAttachButtonVisibility()
        }
    }

    private var canShowAttachButton: Bool {
        isAttachButtonEnabled && isAIChatAttachmentButtonVisible
    }

    /// The strip of pending attachments shown above the toolbar row when attachments are present.
    let attachmentsStripView: UnifiedToggleInputAttachmentsStripView

    private let footerCard: UIStackView = {
        let stack = UIStackView()
        stack.axis = .vertical
        stack.spacing = -UTIFooterCardView.overlap
        stack.translatesAutoresizingMaskIntoConstraints = false
        return stack
    }()

    /// Gives the footer card the expanded bar's shadow; without it the card looks see-through over a white page.
    private let footerCardShadowView: CompositeShadowView = {
        let view = CompositeShadowView()
        view.translatesAutoresizingMaskIntoConstraints = false
        view.backgroundColor = UIColor(designSystemColor: .surfaceSecondary)
        view.layer.cornerRadius = UTIFooterCardView.cornerRadius
        view.layer.cornerCurve = .continuous
        view.applyActiveShadow()
        view.alpha = 0
        view.isHidden = true
        return view
    }()

    private(set) var visibleFooterMessages: [UTIFooterItem] = []
    private var renderedFooterMessages: [UTIFooterItem] = []
    private var reportedFooterIDs: [UTIFooterItem.ID] = []
    var isPromptOverLimit = false {
        didSet {
            guard oldValue != isPromptOverLimit else { return }
            updateAIChatSendButton(hasText: !(aiChatTextView.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        }
    }

    /// A spent allowance blocks sending, voice and the controls that shape a prompt, as on iPhone.
    var isInputBlockedByUsageLimit = false {
        didSet {
            guard oldValue != isInputBlockedByUsageLimit else { return }
            for button in [modelPickerButton, reasoningPickerButton, toolPickerButton] {
                button.isEnabled = !isInputBlockedByUsageLimit
            }
            refreshAttachButtonVisibility()
            updateAIChatSendButton(hasText: !(aiChatTextView.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        }
    }

    let aiChatTextView: ResignSuppressingTextView = {
        let textView = ResignSuppressingTextView()
        textView.translatesAutoresizingMaskIntoConstraints = false
        textView.isHidden = true
        textView.backgroundColor = .clear
        textView.textContainerInset = UIEdgeInsets(top: 12, left: 0, bottom: 0, right: 0)
        textView.textContainer.lineFragmentPadding = 0
        return textView
    }()

    var duckAITextViewDelegate: UITextViewDelegate? {
        get { aiChatTextView.delegate }
        set { aiChatTextView.delegate = newValue }
    }
    var onSearchAreaExpandedStateChanged: ((Bool) -> Void)?
    /// Called before the expansion is laid out; footer messages set here are revealed together with the bar.
    var onSearchAreaWillExpand: (() -> Void)?
    var onCollapseAnimationCompleted: (() -> Void)?
    private(set) var isSearchAreaExpanded: Bool = false {
        didSet {
            guard oldValue != isSearchAreaExpanded, !suppressExpansionUpdate else { return }
            updateSearchAreaExpansion(animated: false)
        }
    }
    private var suppressExpansionUpdate = false
    private var isPreparingExpansion = false
    private var searchAreaCenterYConstraint: NSLayoutConstraint?
    private var searchAreaTopPinConstraint: NSLayoutConstraint?
    private var expandedHeightConstraint: NSLayoutConstraint?
    private var searchFieldBottomEqualConstraint: NSLayoutConstraint?
    private var searchFieldBottomGTEConstraint: NSLayoutConstraint?
    private var attachmentsStripHeightConstraint: NSLayoutConstraint?
    /// Active when no attachments: the text view fills down to the toolbar row (its default).
    private var textViewBottomToContainerConstraint: NSLayoutConstraint?
    /// Active when attachments are present: the text view stops above the attachments strip.
    private var textViewBottomToStripConstraint: NSLayoutConstraint?
    /// Active when the attach button is shown: the tool picker sits to its trailing edge.
    private var toolPickerLeadingToAttachConstraint: NSLayoutConstraint?
    /// Active when the attach button is hidden: the tool picker aligns to the leading edge instead of
    /// leaving the (hidden) attach button's reserved gap.
    private var toolPickerLeadingToContainerConstraint: NSLayoutConstraint?

    var searchContainerWidth: CGFloat { searchAreaView.frame.width }

    private var masksTop: Bool = true
    private var clipsContent: Bool = true
    private let omniBarProgressView = OmniBarProgressView()
    var progressView: ProgressView? { omniBarProgressView.progressView }

    final class LeadingButtonsContainer: UIStackView { }
    private(set) var leadingButtonsContainer = LeadingButtonsContainer()

    final class TrailingButtonsContainer: UIStackView { }
    private(set) var trailingButtonsContainer = TrailingButtonsContainer()

    private let searchAreaView: DefaultOmniBarSearchView

    final class SearchAreaContainerView: UIView { }

    // Leaving this as UIView because it could be SearchAreaContainerView or CompositeShadowView
    private let searchAreaContainerView: UIView

    /// Non-nil only when floating UI is disabled; owns the resting pill's composite drop shadow.
    /// Floating UI provides glass and shadow.
    private let searchAreaShadowView: CompositeShadowView?

    final class FloatingGlassContentHostView: UIView { }
    private let floatingGlassContentHostView = FloatingGlassContentHostView()

    private var omniBarLongPressInteraction: UIContextMenuInteraction?
    private var isShowingOmniBarLongPressPreview = false
    private var omniBarLongPressPendingAction: (() -> Void)?
    private let defaultBackgroundColor = UIColor(designSystemColor: .background)
    private let isFloatingUIEnabled: Bool
    fileprivate var savedBarChromeBackgroundColor: UIColor?
    fileprivate var savedBarViewBackgroundColor: UIColor?

    /// Spans to available width of the omni bar and allows the input field to center horizontally
    final class SearchAreaAlignmentView: UIView { }
    private let searchAreaAlignmentView = SearchAreaAlignmentView()

    final class ActiveOutlineView: UIView { }
    private let activeOutlineView = ActiveOutlineView()

    final class TopLevelStackView: UIStackView { }
    private let stackView = TopLevelStackView()

    private enum FloatingFieldGlassKind: Equatable {
        case regular
        case embedded
    }

    private struct FloatingFieldGlassConfiguration: Equatable {
        let kind: FloatingFieldGlassKind
        let fireMode: Bool
        let interfaceStyle: UIUserInterfaceStyle
    }

    private lazy var glassEffect: UIVisualEffectView = makeGlassEffectView(configuration: desiredGlassConfiguration)
    private var glassEffectConfiguration: FloatingFieldGlassConfiguration?
    private var pageGlassInterfaceStyle: UIUserInterfaceStyle?
    private lazy var materialRefreshScheduler = FloatingMaterialRefreshScheduler(view: self)

    private var desiredGlassConfiguration: FloatingFieldGlassConfiguration {
        FloatingFieldGlassConfiguration(
            kind: isBottomFloatingField && !isFloatingMinimalChromeBar ? .embedded : .regular,
            fireMode: fireMode,
            interfaceStyle: desiredGlassInterfaceStyle
        )
    }

    private var desiredGlassInterfaceStyle: UIUserInterfaceStyle {
        if #available(iOS 26.0, *), !fireMode {
            return window?.traitCollection.userInterfaceStyle ?? traitCollection.userInterfaceStyle
        }
        if let pageGlassInterfaceStyle {
            return pageGlassInterfaceStyle
        }
        return window?.traitCollection.userInterfaceStyle ?? traitCollection.userInterfaceStyle
    }

    private func makeGlassEffectView(configuration: FloatingFieldGlassConfiguration) -> UIVisualEffectView {
        var view = UIVisualEffectView()
        UITraitCollection(userInterfaceStyle: configuration.interfaceStyle).performAsCurrent {
            if #available(iOS 26.0, *) {
                let effect = UIGlassEffect(style: .regular)
                if configuration.fireMode {
                    effect.tintColor = UIColor(singleUseColor: .fireModeBackground)
                }
                view = UIVisualEffectView(effect: effect)
                view.cornerConfiguration = .capsule()
            }
        }
        return view
    }

    private var glassEffectConstraints: [NSLayoutConstraint] = []
    private var floatingHostToContainerConstraints: [NSLayoutConstraint] = []
    private var floatingHostToGlassContentConstraints: [NSLayoutConstraint] = []
    private var chromeContentContainerView: UIView {
        isFloatingUIEnabled ? floatingGlassContentHostView : searchAreaContainerView
    }

    /// Glass capsules behind the leading/trailing button groups in floating UI minimal chrome (the
    /// field keeps its own glass); rebuilt on the fly since `UIGlassEffect`'s tint is fixed at init.
    private var leadingButtonsGlassView: UIVisualEffectView?
    private var trailingButtonsGlassView: UIVisualEffectView?
    private var isFloatingMinimalChromeBar = false
    /// Fire-mode state the capsules were built with, so their fixed tint is only rebuilt on change.
    private var minimalChromeGlassFireMode = false

    private let opaqueEffect: UIVisualEffectView = {
        let view: UIVisualEffectView
        if #available(iOS 26.0, *) {
            view = UIVisualEffectView(effect: UIBlurEffect(style: .systemUltraThinMaterial))
            view.cornerConfiguration = .capsule()
        } else {
            view = UIVisualEffectView()
        }
        view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        return view
    }()

    override func didMoveToWindow() {
        super.didMoveToWindow()
        if window == nil {
            omniBarLongPressPendingAction = nil
            restoreAddressBarAfterLongPressMenu()
        }
        reportFooterVisibility()
    }

    static func create(isFloatingUIEnabled: Bool, usesCompactAttachmentLayout: Bool = false) -> Self {
        Self.init(isFloatingUIEnabled: isFloatingUIEnabled, usesCompactAttachmentLayout: usesCompactAttachmentLayout)
    }

    static func create() -> Self {
        Self.init(isFloatingUIEnabled: false)
    }

    init(isFloatingUIEnabled: Bool, usesCompactAttachmentLayout: Bool = false) {
        self.isFloatingUIEnabled = isFloatingUIEnabled
        let attachmentsStrip = UnifiedToggleInputAttachmentsStripView(usesCompactLayout: usesCompactAttachmentLayout)
        attachmentsStrip.translatesAutoresizingMaskIntoConstraints = false
        attachmentsStrip.isHidden = true
        self.attachmentsStripView = attachmentsStrip
        self.searchAreaView = DefaultOmniBarSearchView(centersContentVertically: isFloatingUIEnabled)
        if isFloatingUIEnabled {
            self.searchAreaContainerView = SearchAreaContainerView()
            self.searchAreaContainerView.backgroundColor = .clear
            self.searchAreaShadowView = nil
        } else {
            let shadowView = CompositeShadowView.defaultShadowView()
            self.searchAreaContainerView = shadowView
            self.searchAreaShadowView = shadowView
        }
        super.init(frame: CGRect(x: 0, y: 0, width: 300, height: Metrics.height))
        notificationContainer.fieldView = searchAreaContainerView

        setUpSubviews()
        setUpConstraints()
        setUpProperties()
        setUpCallbacks()
        setUpAccessibility()

        setUpInitialState()
        NSLayoutConstraint.activate(compactSearchAreaAlignmentConstraints)
        updateActiveState()
        updateVerticalSpacing()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    var embeddedFieldBackgroundColor: UIColor {
        fireMode ? opaqueFieldBackgroundColor : UIColor(singleUseColor: .floatingEmbeddedAddressBarBackground)
    }

    func makeGlass() {
        guard !isShowingOmniBarLongPressPreview else {
            glassEffect.effect = nil
            glassEffectConfiguration = nil
            setFieldBackgroundColor(.clear)
            return
        }
        guard isFloatingUIEnabled else {
            makeOpaque()
            return
        }
        guard !materialRefreshScheduler.deferIfNeeded({ [weak self] in self?.refreshMaterialAppearance() }) else { return }
        if isBottomFloatingField, !isFloatingMinimalChromeBar, fireMode {
            makeOpaque()
            return
        }

        let configuration = desiredGlassConfiguration
        let hasCurrentHierarchy: Bool
        if configuration.kind == .embedded {
            hasCurrentHierarchy = glassEffect.superview == nil && floatingGlassContentHostView.superview === searchAreaContainerView
        } else if configuration.fireMode {
            hasCurrentHierarchy = glassEffect.superview === searchAreaContainerView
                && floatingGlassContentHostView.superview === searchAreaContainerView
        } else {
            hasCurrentHierarchy = glassEffect.superview === searchAreaContainerView
                && floatingGlassContentHostView.superview === glassEffect.contentView
        }
        guard !hasCurrentHierarchy || glassEffectConfiguration != configuration else { return }
        UIView.performWithoutAnimation {
            opaqueEffect.removeFromSuperview()

            // Glass appearance is fixed at init.
            NSLayoutConstraint.deactivate(glassEffectConstraints)
            NSLayoutConstraint.deactivate(floatingHostToGlassContentConstraints)
            NSLayoutConstraint.deactivate(floatingHostToContainerConstraints)
            floatingGlassContentHostView.removeFromSuperview()
            glassEffect.removeFromSuperview()

            glassEffectConfiguration = configuration

            if configuration.kind == .embedded {
                setFieldBackgroundColor(embeddedFieldBackgroundColor)
                searchAreaContainerView.addSubview(floatingGlassContentHostView)
                NSLayoutConstraint.activate(floatingHostToContainerConstraints)
            } else {
                glassEffect = makeGlassEffectView(configuration: configuration)
                glassEffect.translatesAutoresizingMaskIntoConstraints = false
                searchAreaContainerView.insertSubview(glassEffect, at: 0)
                glassEffectConstraints = [
                    glassEffect.topAnchor.constraint(equalTo: searchAreaContainerView.topAnchor),
                    glassEffect.leadingAnchor.constraint(equalTo: searchAreaContainerView.leadingAnchor),
                    glassEffect.trailingAnchor.constraint(equalTo: searchAreaContainerView.trailingAnchor),
                    glassEffect.bottomAnchor.constraint(equalTo: searchAreaContainerView.bottomAnchor)
                ]
                NSLayoutConstraint.activate(glassEffectConstraints)

                if configuration.fireMode {
                    searchAreaContainerView.addSubview(floatingGlassContentHostView)
                    NSLayoutConstraint.activate(floatingHostToContainerConstraints)
                } else {
                    glassEffect.contentView.addSubview(floatingGlassContentHostView)
                    floatingHostToGlassContentConstraints = [
                        floatingGlassContentHostView.topAnchor.constraint(equalTo: glassEffect.contentView.topAnchor),
                        floatingGlassContentHostView.leadingAnchor.constraint(equalTo: glassEffect.contentView.leadingAnchor),
                        floatingGlassContentHostView.trailingAnchor.constraint(equalTo: glassEffect.contentView.trailingAnchor),
                        floatingGlassContentHostView.bottomAnchor.constraint(equalTo: glassEffect.contentView.bottomAnchor)
                    ]
                    NSLayoutConstraint.activate(floatingHostToGlassContentConstraints)
                }
                setFieldBackgroundColor(.clear)
            }

            searchAreaContainerView.layoutIfNeeded()
        }
    }

    func makeOpaque() {
        if isFloatingUIEnabled {
            NSLayoutConstraint.deactivate(floatingHostToGlassContentConstraints)
            if floatingGlassContentHostView.superview !== searchAreaContainerView {
                floatingGlassContentHostView.removeFromSuperview()
                searchAreaContainerView.addSubview(floatingGlassContentHostView)
            }
            NSLayoutConstraint.activate(floatingHostToContainerConstraints)
        }
        NSLayoutConstraint.deactivate(glassEffectConstraints)
        glassEffect.removeFromSuperview()
        glassEffectConfiguration = nil
        opaqueEffect.removeFromSuperview()

        setFieldBackgroundColor(isFloatingUIEnabled
            ? opaqueFieldBackgroundColor
            : UIColor(designSystemColor: .urlBar))
    }

    func restoreFloatingFieldAppearance() {
        // Re-assert the embedded field after notification animations.
        guard isFloatingUIEnabled, !shouldUseFloatingTopGlass else { return }
        makeGlass()
    }

    func refreshMaterialAppearance(interfaceStyle: UIUserInterfaceStyle? = nil) {
        if let interfaceStyle {
            pageGlassInterfaceStyle = interfaceStyle
        }
        guard !materialRefreshScheduler.deferIfNeeded({ [weak self] in self?.refreshMaterialAppearance() }) else { return }
        updateFireModeAppearance()
    }

    func setFloatingMinimalChromeBar(_ enabled: Bool) {
        guard isFloatingUIEnabled, isFloatingMinimalChromeBar != enabled else { return }
        isFloatingMinimalChromeBar = enabled

        if enabled {
            installMinimalChromeButtonGlass()
        } else {
            removeMinimalChromeButtonGlass()
        }
        applyButtonContainersInterfaceStyle()
        updateVerticalSpacing()
        makeGlass()
        applyPageGlassInterfaceStyle()
        setNeedsLayout()
    }

    private func installMinimalChromeButtonGlass() {
        removeMinimalChromeButtonGlass()
        leadingButtonsGlassView = wrapButtonContainerInGlass(leadingButtonsContainer)
        trailingButtonsGlassView = wrapButtonContainerInGlass(trailingButtonsContainer)
        minimalChromeGlassFireMode = fireMode
    }

    private func removeMinimalChromeButtonGlass() {
        if let leadingButtonsGlassView {
            unwrapButtonContainer(leadingButtonsContainer, from: leadingButtonsGlassView)
        }
        if let trailingButtonsGlassView {
            unwrapButtonContainer(trailingButtonsContainer, from: trailingButtonsGlassView)
        }
        leadingButtonsGlassView = nil
        trailingButtonsGlassView = nil
    }

    /// Reparents a button container into a glass `contentView` so its buttons adapt to the glass.
    private func wrapButtonContainerInGlass(_ container: UIStackView) -> UIVisualEffectView? {
        guard let index = stackView.arrangedSubviews.firstIndex(of: container) else { return nil }

        let glass = makeMinimalChromeGlassView()
        glass.translatesAutoresizingMaskIntoConstraints = false

        stackView.removeArrangedSubview(container)
        container.removeFromSuperview()
        stackView.insertArrangedSubview(glass, at: index)

        glass.contentView.addSubview(container)
        NSLayoutConstraint.activate([
            container.topAnchor.constraint(equalTo: glass.contentView.topAnchor),
            container.leadingAnchor.constraint(equalTo: glass.contentView.leadingAnchor),
            container.trailingAnchor.constraint(equalTo: glass.contentView.trailingAnchor),
            container.bottomAnchor.constraint(equalTo: glass.contentView.bottomAnchor)
        ])
        return glass
    }

    /// Restores a button container back into the stack in place of its glass wrapper.
    private func unwrapButtonContainer(_ container: UIStackView, from glass: UIVisualEffectView) {
        let index = stackView.arrangedSubviews.firstIndex(of: glass)
        container.removeFromSuperview()
        glass.removeFromSuperview()
        if let index {
            stackView.insertArrangedSubview(container, at: index)
        } else {
            stackView.addArrangedSubview(container)
        }
    }

    private func makeMinimalChromeGlassView() -> UIVisualEffectView {
        let view: UIVisualEffectView
        if #available(iOS 26.0, *) {
            let effect = UIGlassEffect(style: .regular)
            effect.tintColor = fireMode ? UIColor(singleUseColor: .fireModeBackground) : nil
            view = UIVisualEffectView(effect: effect)
            view.cornerConfiguration = .capsule()
        } else {
            view = UIVisualEffectView(effect: UIBlurEffect(style: .systemThinMaterial))
            view.layer.cornerCurve = .continuous
            view.clipsToBounds = true
        }
        return view
    }

    /// Rebuilds the button glass when fire mode changes, since `UIGlassEffect`'s tint is fixed at init.
    private func refreshMinimalChromeGlassTint() {
        guard isFloatingMinimalChromeBar,
              leadingButtonsGlassView != nil,
              minimalChromeGlassFireMode != fireMode else { return }
        installMinimalChromeButtonGlass()
    }

    /// Applies the field fill without animation. The address-bar move animation only animates the
    /// bar's position; the fill must snap so it never cross-fades through an intermediate colour
    /// (e.g. the stale-position fill computed before `isUsingSmallTopSpacing` is updated).
    private func setFieldBackgroundColor(_ color: UIColor?) {
        UIView.performWithoutAnimation {
            searchAreaContainerView.backgroundColor = color
        }
    }

    private func setUpSubviews() {
        addSubview(stackView)

        stackView.addArrangedSubview(leadingButtonsContainer)
        stackView.addArrangedSubview(searchAreaAlignmentView)
        stackView.addArrangedSubview(trailingButtonsContainer)

        leadingButtonsContainer.addArrangedSubview(homeButtonView)
        leadingButtonsContainer.addArrangedSubview(homeButtonSeparatorView)
        leadingButtonsContainer.addArrangedSubview(backButtonView)
        leadingButtonsContainer.addArrangedSubview(forwardButtonView)
        leadingButtonsContainer.addArrangedSubview(externalRefreshButtonView)
        leadingButtonsContainer.addArrangedSubview(leadingBookmarksButtonView)
        leadingButtonsContainer.addArrangedSubview(passwordsButtonView)

        searchAreaAlignmentView.addSubview(footerCardShadowView)
        footerCardShadowView.addSubview(footerCard)
        searchAreaAlignmentView.addSubview(searchAreaContainerView)

        if isFloatingUIEnabled {
            floatingGlassContentHostView.translatesAutoresizingMaskIntoConstraints = false
            searchAreaContainerView.addSubview(floatingGlassContentHostView)
        }

        let chromeContentContainerView = self.chromeContentContainerView
        chromeContentContainerView.addSubview(searchAreaView)
        chromeContentContainerView.addSubview(omniBarProgressView)

        trailingButtonsContainer.addArrangedSubview(fireButtonView)
        trailingButtonsContainer.addArrangedSubview(tabSwitcherContainerView)
        trailingButtonsContainer.addArrangedSubview(bookmarksButtonView)
        trailingButtonsContainer.addArrangedSubview(menuButtonView)
        trailingButtonsContainer.addArrangedSubview(settingsButtonView)

        chromeContentContainerView.addSubview(aiChatTextView)
        chromeContentContainerView.addSubview(aiChatSendButton)
        chromeContentContainerView.addSubview(modelPickerButton)
        chromeContentContainerView.addSubview(reasoningPickerButton)
        chromeContentContainerView.addSubview(toolPickerButton)
        chromeContentContainerView.addSubview(selectedToolChipView)
        chromeContentContainerView.addSubview(attachButton)
        chromeContentContainerView.addSubview(attachmentsStripView)
        addSubview(activeOutlineView)
        chromeContentContainerView.addLayoutGuide(fieldContainerLayoutGuide)
    }

    private func setUpConstraints() {

        let searchAreaCenterX = searchAreaContainerView.centerXAnchor.constraint(equalTo: centerXAnchor)
        searchAreaCenterXConstraint = searchAreaCenterX

        let readableSearchAreaWidth = searchAreaContainerView.widthAnchor.constraint(equalTo: readableContentGuide.widthAnchor)
        readableSearchAreaWidth.priority = .init(999)
        readableSearchAreaWidth.isActive = false

        let textAreaTopPaddingConstraint = stackView.topAnchor.constraint(equalTo: topAnchor, constant: Metrics.textAreaVerticalPaddingRegularSpacing)
        let textAreaBottomPaddingConstraint = stackView.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -Metrics.textAreaVerticalPaddingRegularSpacing)

        readableSearchAreaWidthConstraint = readableSearchAreaWidth
        self.textAreaTopPaddingConstraint = textAreaTopPaddingConstraint
        self.textAreaBottomPaddingConstraint = textAreaBottomPaddingConstraint

        omniBarProgressView.translatesAutoresizingMaskIntoConstraints = false
        activeOutlineView.translatesAutoresizingMaskIntoConstraints = false
        searchAreaView.translatesAutoresizingMaskIntoConstraints = false
        stackView.translatesAutoresizingMaskIntoConstraints = false
        searchAreaContainerView.translatesAutoresizingMaskIntoConstraints = false

        let leadingConstraint = stackView.leadingAnchor.constraint(equalTo: safeAreaLayoutGuide.leadingAnchor, constant: Metrics.textAreaHorizontalPadding)
        let trailingConstraint = stackView.trailingAnchor.constraint(equalTo: safeAreaLayoutGuide.trailingAnchor, constant: -Metrics.textAreaHorizontalPadding)
        if #available(iOS 26.0, *) {
            let cornerAdaptedGuide = layoutGuide(for: .safeArea(cornerAdaptation: .horizontal))
            cornerAdaptedStackViewConstraints = [
                stackView.leadingAnchor.constraint(equalTo: cornerAdaptedGuide.leadingAnchor, constant: Metrics.textAreaHorizontalPadding),
                stackView.trailingAnchor.constraint(equalTo: cornerAdaptedGuide.trailingAnchor, constant: -Metrics.textAreaHorizontalPadding)
            ]
        }
        stackViewLeadingConstraint = leadingConstraint
        stackViewTrailingConstraint = trailingConstraint
        if isFloatingUIEnabled {
            compactSearchAreaAlignmentConstraints = [
                searchAreaAlignmentView.leadingAnchor.constraint(equalTo: stackView.leadingAnchor),
                searchAreaAlignmentView.trailingAnchor.constraint(equalTo: stackView.trailingAnchor),
                searchAreaAlignmentView.topAnchor.constraint(equalTo: stackView.topAnchor),
                searchAreaAlignmentView.bottomAnchor.constraint(equalTo: stackView.bottomAnchor)
            ]
            floatingHostToContainerConstraints = [
                floatingGlassContentHostView.topAnchor.constraint(equalTo: searchAreaContainerView.topAnchor),
                floatingGlassContentHostView.leadingAnchor.constraint(equalTo: searchAreaContainerView.leadingAnchor),
                floatingGlassContentHostView.trailingAnchor.constraint(equalTo: searchAreaContainerView.trailingAnchor),
                floatingGlassContentHostView.bottomAnchor.constraint(equalTo: searchAreaContainerView.bottomAnchor)
            ]
            NSLayoutConstraint.activate(floatingHostToContainerConstraints)
        } else {
            floatingHostToContainerConstraints = []
        }
        let chromeContentContainerView = self.chromeContentContainerView

        if isFloatingUIEnabled {
            let height = searchAreaView.heightAnchor.constraint(equalToConstant: OmniBarMetrics.itemSize).withPriority(.defaultHigh)
            height.isActive = true
            searchAreaPreferredHeightConstraint = height
        }

        NSLayoutConstraint.activate([
            leadingConstraint,
            trailingConstraint,
            textAreaTopPaddingConstraint,
            textAreaBottomPaddingConstraint,

            searchAreaView.topAnchor.constraint(greaterThanOrEqualTo: chromeContentContainerView.topAnchor),
            searchAreaView.bottomAnchor.constraint(lessThanOrEqualTo: chromeContentContainerView.bottomAnchor),
            searchAreaView.leadingAnchor.constraint(equalTo: chromeContentContainerView.leadingAnchor),
            searchAreaView.trailingAnchor.constraint(equalTo: chromeContentContainerView.trailingAnchor),

            searchAreaCenterX,

            activeOutlineView.leadingAnchor.constraint(equalTo: searchAreaContainerView.leadingAnchor, constant: -Metrics.activeBorderWidth),
            activeOutlineView.trailingAnchor.constraint(equalTo: searchAreaContainerView.trailingAnchor, constant: Metrics.activeBorderWidth),
            activeOutlineView.topAnchor.constraint(equalTo: searchAreaContainerView.topAnchor, constant: -Metrics.activeBorderWidth),
            activeOutlineView.bottomAnchor.constraint(equalTo: searchAreaContainerView.bottomAnchor, constant: Metrics.activeBorderWidth),

            omniBarProgressView.topAnchor.constraint(equalTo: chromeContentContainerView.topAnchor),
            omniBarProgressView.leadingAnchor.constraint(equalTo: chromeContentContainerView.leadingAnchor),
            omniBarProgressView.trailingAnchor.constraint(equalTo: chromeContentContainerView.trailingAnchor),
            omniBarProgressView.bottomAnchor.constraint(equalTo: chromeContentContainerView.bottomAnchor),

            searchAreaContainerView.topAnchor.constraint(equalTo: searchAreaAlignmentView.topAnchor),
            searchAreaContainerView.leadingAnchor.constraint(greaterThanOrEqualTo: searchAreaAlignmentView.leadingAnchor),
            searchAreaContainerView.trailingAnchor.constraint(lessThanOrEqualTo: searchAreaAlignmentView.trailingAnchor),

            // Grow the field as wide as possible; the leading/trailing bounds above plus the
            // centerX constraint below keep it centered within the available width.
            searchAreaContainerView.widthAnchor.constraint(equalTo: widthAnchor).withPriority(.defaultHigh),

            footerCardShadowView.leadingAnchor.constraint(equalTo: searchAreaContainerView.leadingAnchor),
            footerCardShadowView.trailingAnchor.constraint(equalTo: searchAreaContainerView.trailingAnchor),
            footerCardShadowView.topAnchor.constraint(equalTo: searchAreaContainerView.bottomAnchor,
                                                      constant: -UTIFooterCardView.overlap),
            footerCard.topAnchor.constraint(equalTo: footerCardShadowView.topAnchor),
            footerCard.leadingAnchor.constraint(equalTo: footerCardShadowView.leadingAnchor),
            footerCard.trailingAnchor.constraint(equalTo: footerCardShadowView.trailingAnchor),
            footerCard.bottomAnchor.constraint(equalTo: footerCardShadowView.bottomAnchor),

            fieldContainerLayoutGuide.leadingAnchor.constraint(equalTo: chromeContentContainerView.leadingAnchor),
            fieldContainerLayoutGuide.trailingAnchor.constraint(equalTo: chromeContentContainerView.trailingAnchor),
            fieldContainerLayoutGuide.topAnchor.constraint(equalTo: chromeContentContainerView.topAnchor),
            fieldContainerLayoutGuide.bottomAnchor.constraint(equalTo: chromeContentContainerView.bottomAnchor)
        ])

        DefaultOmniBarView.activateItemSizeConstraints(for: homeButtonView)
        DefaultOmniBarView.activateItemSizeConstraints(for: backButtonView)
        DefaultOmniBarView.activateItemSizeConstraints(for: forwardButtonView)
        DefaultOmniBarView.activateItemSizeConstraints(for: externalRefreshButtonView)
        DefaultOmniBarView.activateItemSizeConstraints(for: bookmarksButtonView)
        DefaultOmniBarView.activateItemSizeConstraints(for: leadingBookmarksButtonView)
        DefaultOmniBarView.activateItemSizeConstraints(for: passwordsButtonView)
        DefaultOmniBarView.activateItemSizeConstraints(for: fireButtonView)
        DefaultOmniBarView.activateItemSizeConstraints(for: menuButtonView)
        DefaultOmniBarView.activateItemSizeConstraints(for: settingsButtonView)

        setUpExpandedSearchAreaConstraints()
    }

    private func setUpProperties() {

        setContentCompressionResistancePriority(.defaultHigh, for: .horizontal)
        setContentHuggingPriority(.defaultLow, for: .horizontal)

        backgroundColor = isFloatingUIEnabled ? .clear : defaultBackgroundColor

        searchAreaAlignmentView.setContentHuggingPriority(.defaultLow, for: .horizontal)
        searchAreaAlignmentView.setContentCompressionResistancePriority(.required, for: .horizontal)

        searchAreaContainerView.setContentCompressionResistancePriority(.defaultHigh, for: .horizontal)
        searchAreaContainerView.setContentHuggingPriority(.defaultLow, for: .horizontal)
        searchAreaContainerView.setContentCompressionResistancePriority(.defaultHigh, for: .vertical)
        searchAreaContainerView.setContentHuggingPriority(.defaultLow, for: .vertical)

        if !isFloatingUIEnabled {
            searchAreaContainerView.backgroundColor = UIColor(designSystemColor: .backgroundTertiary)
        }
        searchAreaContainerView.layer.cornerRadius = Metrics.cornerRadius
        searchAreaContainerView.layer.cornerCurve = .continuous

        searchAreaView.layer.cornerRadius = Metrics.cornerRadius
        searchAreaView.layer.cornerCurve = .continuous

        activeOutlineView.isUserInteractionEnabled = false
        activeOutlineView.translatesAutoresizingMaskIntoConstraints = false
        activeOutlineView.layer.borderColor = UIColor(designSystemColor: .accentPrimary).cgColor
        activeOutlineView.layer.borderWidth = Metrics.activeBorderWidth
        activeOutlineView.layer.cornerRadius = Metrics.activeBorderRadius
        activeOutlineView.layer.cornerCurve = .continuous
        activeOutlineView.backgroundColor = .clear

        updateFireModeAppearance()

        stackView.axis = .horizontal
        stackView.alignment = .fill
        stackView.distribution = .fill
        stackView.spacing = Metrics.expandedPadSizeSpacing

        trailingButtonsContainer.isHidden = true

        leadingButtonsContainer.isHidden = true

        homeButtonView.setImage(DesignSystemImages.Glyphs.Size24.home)
        DefaultOmniBarView.setUpCommonProperties(for: homeButtonView)
        homeButtonSeparatorView.isHidden = true

        backButtonView.setImage(DesignSystemImages.Glyphs.Size24.arrowLeft)
        DefaultOmniBarView.setUpCommonProperties(for: backButtonView)

        forwardButtonView.setImage(DesignSystemImages.Glyphs.Size24.arrowRight)
        DefaultOmniBarView.setUpCommonProperties(for: forwardButtonView)
        
        externalRefreshButtonView.setImage(DesignSystemImages.Glyphs.Size24.reloadSmall)
        DefaultOmniBarView.setUpCommonProperties(for: externalRefreshButtonView)

        bookmarksButtonView.setImage(DesignSystemImages.Glyphs.Size24.bookmarks)
        DefaultOmniBarView.setUpCommonProperties(for: bookmarksButtonView)

        leadingBookmarksButtonView.setImage(DesignSystemImages.Glyphs.Size24.bookmarks)
        DefaultOmniBarView.setUpCommonProperties(for: leadingBookmarksButtonView)

        passwordsButtonView.setImage(DesignSystemImages.Glyphs.Size24.key)
        DefaultOmniBarView.setUpCommonProperties(for: passwordsButtonView)
        passwordsButtonView.isHidden = true

        menuButtonView.setImage(DesignSystemImages.Glyphs.Size24.menuHamburger)
        DefaultOmniBarView.setUpCommonProperties(for: menuButtonView)

        settingsButtonView.setImage(DesignSystemImages.Glyphs.Size24.settings)
        DefaultOmniBarView.setUpCommonProperties(for: settingsButtonView)

        fireButtonView.setImage(DesignSystemImages.Glyphs.Size24.fireSolid)
        DefaultOmniBarView.setUpCommonProperties(for: fireButtonView)
        fireButtonView.accessibilityIdentifier = "Browser.Toolbar.Button.Fire"
        fireButtonView.accessibilityLabel = UserText.actionForgetAll
        fireButtonView.isHidden = true

        tabSwitcherContainerView.translatesAutoresizingMaskIntoConstraints = false
        tabSwitcherContainerView.isHidden = true
        DefaultOmniBarView.activateItemSizeConstraints(for: tabSwitcherContainerView)
        
        refreshButton.setImage(DesignSystemImages.Glyphs.Size24.reloadSmall, for: .normal)

        progressView?.hide()

        setUpExpandedTextViewProperties()

        updateShadows()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        applyOmnibarCornerStyle()
        updateMaskLayer()
        reportFooterVisibility()
    }

    private func setUpCallbacks() {
        searchAreaView.dismissButtonView.addTarget(self, action: #selector(dismissButtonTap), for: .touchUpInside)
        searchAreaView.voiceSearchButton.addTarget(self, action: #selector(voiceSearchButtonTap), for: .touchUpInside)
        searchAreaView.reloadButton.addTarget(self, action: #selector(reloadButtonTap), for: .touchUpInside)
        searchAreaView.clearButton.addTarget(self, action: #selector(clearButtonTap), for: .touchUpInside)
        searchAreaView.customizableButton.addTarget(self, action: #selector(customizableButtonTap), for: .touchUpInside)
        searchAreaView.cancelButton.addTarget(self, action: #selector(cancelButtonTap), for: .touchUpInside)
        searchAreaView.aiChatButton.addTarget(self, action: #selector(aiChatButtonTap), for: .touchUpInside)

        forwardButtonView.addTarget(self, action: #selector(forwardButtonTap), for: .touchUpInside)
        homeButtonView.addTarget(self, action: #selector(homeButtonTap), for: .touchUpInside)
        backButtonView.addTarget(self, action: #selector(backButtonTap), for: .touchUpInside)
        settingsButtonView.addTarget(self, action: #selector(settingsButtonTap), for: .touchUpInside)
        bookmarksButtonView.addTarget(self, action: #selector(bookmarksButtonTap), for: .touchUpInside)
        leadingBookmarksButtonView.addTarget(self, action: #selector(bookmarksButtonTap), for: .touchUpInside)
        passwordsButtonView.addTarget(self, action: #selector(passwordsButtonTap), for: .touchUpInside)
        menuButtonView.addTarget(self, action: #selector(menuButtonTap), for: .touchUpInside)
        externalRefreshButtonView.addTarget(self, action: #selector(reloadButtonTap), for: .touchUpInside)
        fireButtonView.addTarget(self, action: #selector(fireButtonTap), for: .touchUpInside)
        searchAreaView.modeToggleView.onSearchTapped = { [weak self] in
            self?.onSearchModePressed?()
        }
        searchAreaView.modeToggleView.onAIChatTapped = { [weak self] in
            self?.onAIChatModePressed?()
        }

        searchAreaView.textField.addTarget(self, action: #selector(textFieldTextEntered), for: .primaryActionTriggered)

        privacyInfoContainer.privacyIcon.addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(privacyIconPressed)))
        searchAreaView.addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(searchAreaPressed)))

        menuButton.addGestureRecognizer(UILongPressGestureRecognizer(target: self, action: #selector(menuButtonLongPress)))
        settingsButtonView.addGestureRecognizer(UILongPressGestureRecognizer(target: self, action: #selector(settingsButtonLongPress)))

        aiChatSendButton.addTarget(self, action: #selector(aiChatSendButtonTap), for: .primaryActionTriggered)
    }

    private func updateFireModeAppearance() {
        if shouldUseFloatingTopGlass || (isBottomFloatingField && !fireMode) {
            makeGlass()
            activeOutlineView.layer.borderColor = fireMode
                ? UIColor(singleUseColor: .fireModeAccent).cgColor
                : UIColor(designSystemColor: .accentPrimary).cgColor
        } else if isFloatingUIEnabled {
            makeOpaque()
            activeOutlineView.layer.borderColor = fireMode
                ? UIColor(singleUseColor: .fireModeAccent).cgColor
                : UIColor(designSystemColor: .accentPrimary).cgColor
        } else {
            // Floating UI off (production): use the same fire-mode fill as the floating field so the
            // field stays legible against the surrounding chrome in dark mode.
            setFieldBackgroundColor(opaqueFieldBackgroundColor)
            activeOutlineView.layer.borderColor = fireMode
                ? UIColor(singleUseColor: .fireModeAccent).cgColor
                : UIColor(designSystemColor: .accentPrimary).cgColor
        }
        let style: UIUserInterfaceStyle = fireMode ? .dark : .unspecified
        searchAreaContainerView.subviews.forEach { $0.overrideUserInterfaceStyle = style }
        // Keep the system style so the fire tint matches the button glass.
        if shouldUseFloatingTopGlass, glassEffect.superview === searchAreaContainerView {
            glassEffect.overrideUserInterfaceStyle = .unspecified
        }
        applyButtonContainersInterfaceStyle()
        if isFloatingUIEnabled {
            floatingGlassContentHostView.overrideUserInterfaceStyle = style
        }
        refreshMinimalChromeGlassTint()
        applyPageGlassInterfaceStyle()
        progressView?.updateFireModeAppearance(fireMode: fireMode)
    }

    /// Dark only on the minimal-chrome bar's fire-tinted glass; elsewhere (e.g. iPad) the buttons sit on the light toolbar.
    private func applyButtonContainersInterfaceStyle() {
        let style: UIUserInterfaceStyle = fireMode && isFloatingMinimalChromeBar ? .dark : .unspecified
        leadingButtonsContainer.overrideUserInterfaceStyle = style
        trailingButtonsContainer.overrideUserInterfaceStyle = style
    }

    private func applyPageGlassInterfaceStyle() {
        guard !fireMode, let pageGlassInterfaceStyle else { return }
        if #available(iOS 26.0, *) {
            glassEffect.overrideUserInterfaceStyle = .unspecified
            leadingButtonsGlassView?.overrideUserInterfaceStyle = .unspecified
            trailingButtonsGlassView?.overrideUserInterfaceStyle = .unspecified
            floatingGlassContentHostView.overrideUserInterfaceStyle = shouldUseFloatingTopGlass
                ? .unspecified
                : window?.traitCollection.userInterfaceStyle ?? traitCollection.userInterfaceStyle
            return
        }
        glassEffect.overrideUserInterfaceStyle = pageGlassInterfaceStyle
        leadingButtonsGlassView?.overrideUserInterfaceStyle = pageGlassInterfaceStyle
        trailingButtonsGlassView?.overrideUserInterfaceStyle = pageGlassInterfaceStyle
    }

    private func updateShadows() {
        guard let searchAreaShadowView else { return }
        if isActiveState {
            searchAreaShadowView.applyActiveShadow()
        } else {
            searchAreaShadowView.applyDefaultShadow()
        }
    }

    private func setUpAccessibility() {

        homeButtonView.accessibilityLabel = "Home"
        homeButtonView.accessibilityIdentifier = "\(Constant.accessibilityPrefix).Button.Home"
        homeButtonView.accessibilityTraits = .button

        backButtonView.accessibilityLabel = "Browse back"
        backButtonView.accessibilityIdentifier = "\(Constant.accessibilityPrefix).Button.BrowseBack"
        backButtonView.accessibilityTraits = .button
        
        forwardButtonView.accessibilityLabel = "Browse forward"
        forwardButtonView.accessibilityIdentifier = "\(Constant.accessibilityPrefix).Button.BrowseForward"
        forwardButtonView.accessibilityTraits = .button
        
        externalRefreshButtonView.accessibilityLabel = "Refresh page"
        externalRefreshButtonView.accessibilityIdentifier = "\(Constant.accessibilityPrefix).Button.RefreshExternal"
        externalRefreshButtonView.accessibilityTraits = .button

        bookmarksButtonView.accessibilityLabel = "Bookmarks"
        bookmarksButtonView.accessibilityIdentifier = "\(Constant.accessibilityPrefix).Button.Bookmarks"
        bookmarksButtonView.accessibilityTraits = .button

        leadingBookmarksButtonView.accessibilityLabel = "Bookmarks"
        leadingBookmarksButtonView.accessibilityIdentifier = "\(Constant.accessibilityPrefix).Button.BookmarksLeading"
        leadingBookmarksButtonView.accessibilityTraits = .button

        passwordsButtonView.accessibilityLabel = "Passwords"
        passwordsButtonView.accessibilityIdentifier = "\(Constant.accessibilityPrefix).Button.Passwords"
        passwordsButtonView.accessibilityTraits = .button

        menuButtonView.accessibilityLabel = "Browsing Menu"
        menuButtonView.accessibilityIdentifier = "\(Constant.accessibilityPrefix).Button.BrowsingMenu"
        menuButtonView.accessibilityTraits = .button

        settingsButtonView.accessibilityLabel = "Settings"
        settingsButtonView.accessibilityIdentifier = "\(Constant.accessibilityPrefix).Button.Settings"
        settingsButtonView.accessibilityTraits = .button

        aiChatButton.accessibilityLabel = UserText.duckAiFeatureName
        aiChatButton.accessibilityIdentifier = "\(Constant.accessibilityPrefix).Button.AIChat"
        aiChatButton.accessibilityTraits = .button

        customizableButton.accessibilityIdentifier = "\(Constant.accessibilityPrefix).Button.Customizable"

        // This is for compatibility purposes with old OmniBar
        searchAreaView.textField.accessibilityIdentifier = "searchEntry"
        searchAreaView.textField.accessibilityTraits = .searchField

        privacyIconView?.accessibilityIdentifier = "PrivacyIcon"
        privacyIconView?.accessibilityTraits = .button

        searchAreaView.voiceSearchButton.accessibilityLabel = "Voice Search"
        searchAreaView.voiceSearchButton.accessibilityIdentifier = "\(Constant.accessibilityPrefix).Button.VoiceSearch"
        searchAreaView.voiceSearchButton.accessibilityTraits = .button

        searchAreaView.reloadButton.accessibilityLabel = "Refresh page"
        searchAreaView.reloadButton.accessibilityIdentifier = "\(Constant.accessibilityPrefix).Button.Refresh"
        searchAreaView.reloadButton.accessibilityTraits = .button

        searchAreaView.clearButton.accessibilityLabel = "Clear text"
        searchAreaView.clearButton.accessibilityIdentifier = "\(Constant.accessibilityPrefix).Button.ClearText"
        searchAreaView.clearButton.accessibilityTraits = .button

        searchAreaView.cancelButton.accessibilityLabel = "Stop Loading"
        searchAreaView.cancelButton.accessibilityIdentifier = "\(Constant.accessibilityPrefix).Button.StopLoading"
        searchAreaView.cancelButton.accessibilityTraits = .button

        searchAreaView.dismissButtonView.accessibilityLabel = "Cancel"
        searchAreaView.dismissButtonView.accessibilityIdentifier = "\(Constant.accessibilityPrefix).Button.Dismiss"
        searchAreaView.dismissButtonView.accessibilityTraits = .button

        aiChatTextView.accessibilityIdentifier = "\(Constant.accessibilityPrefix).AIChatTextView"
        aiChatTextView.accessibilityLabel = UserText.duckAiFeatureName

        aiChatSendButton.accessibilityLabel = Constant.aiChatSendAccessibilityLabel
        aiChatSendButton.accessibilityHint = "Sends your message to DuckDuckGo AI"
        aiChatSendButton.accessibilityIdentifier = "\(Constant.accessibilityPrefix).Button.AIChatSend"
        aiChatSendButton.accessibilityTraits = .button
    }

    private func setUpInitialState() {
        // This active outline view needs to be removed in the future.  There is
        //  some indecision about whether want it or not just now when comparing with
        //  macOS, the arguments being we should have parity vs it's not need.  So leaving
        //  it in disabled for now.
        activeOutlineView.layer.cornerRadius = Metrics.cornerRadius
        activeOutlineView.alpha = 0
    }

    private func updateActiveState() {
        // This is needed so progress bar is clipped properly
        applyOmnibarCornerStyle()
        updateShadows()
    }

    private func updateVerticalSpacing() {
        let topPadding: CGFloat
        let bottomPadding: CGFloat
        if isBottomFloatingField {
            topPadding = Metrics.floatingEmbeddedTextAreaPadding
            bottomPadding = Metrics.floatingEmbeddedTextAreaPadding
        } else if isTopFloatingField {
            topPadding = Metrics.floatingTopInputOuterPadding
            bottomPadding = Metrics.floatingTopInputOuterPadding
        } else if isUsingSmallTopSpacing {
            topPadding = Metrics.textAreaTopPaddingAdjustedSpacing
            bottomPadding = Metrics.textAreaBottomPaddingAdjustedSpacing
        } else {
            topPadding = Metrics.textAreaVerticalPaddingRegularSpacing
            bottomPadding = Metrics.textAreaVerticalPaddingRegularSpacing
        }
        textAreaTopPaddingConstraint?.constant = topPadding
        textAreaBottomPaddingConstraint?.constant = -bottomPadding
        searchAreaPreferredHeightConstraint?.constant = isBottomFloatingField ? Metrics.floatingEmbeddedHeight : OmniBarMetrics.itemSize
        updateFireModeAppearance()
    }

    func refreshLongPressMenuAvailability() {
        guard longPressMenuProvider != nil else {
            removeOmniBarLongPressInteraction()
            return
        }

        addOmniBarLongPressInteractionIfNeeded()
    }

    func prepareForMoveTransition() {
        backgroundColor = .clear
    }

    func moveTransitionCompleted() {
        backgroundColor = isFloatingUIEnabled ? .clear : defaultBackgroundColor
        updateFireModeAppearance()
        restoreFloatingFieldAppearance()
    }

    private func addOmniBarLongPressInteractionIfNeeded() {
        guard omniBarLongPressInteraction == nil else { return }

        let interaction = UIContextMenuInteraction(delegate: self)
        // Attach to the URL field, not the whole search container, so customize-button context
        // menus on trailing chrome controls are not swallowed by this interaction.
        searchAreaView.textField.addInteraction(interaction)
        omniBarLongPressInteraction = interaction
    }

    private func removeOmniBarLongPressInteraction() {
        guard let omniBarLongPressInteraction else { return }
        omniBarLongPressPendingAction = nil
        restoreAddressBarAfterLongPressMenu()
        searchAreaView.textField.removeInteraction(omniBarLongPressInteraction)
        self.omniBarLongPressInteraction = nil
    }

    private func overflowTarget(at point: CGPoint, with event: UIEvent?) -> UIView? {
        guard isSearchAreaExpanded else { return nil }
        // Expanded controls sit above the text view, and the footer extends below the view's bounds,
        // so route taps to them before falling back to the normal hierarchy.
        let candidates: [UIView] = [
            aiChatSendButton,
            modelPickerButton,
            reasoningPickerButton,
            toolPickerButton,
            selectedToolChipView,
            attachButton,
            attachmentsStripView,
            aiChatTextView,
            footerCardShadowView
        ]
        return candidates.first { candidate in
            guard !candidate.isHidden, candidate.alpha > 0 else { return false }
            let localPoint = candidate.convert(point, from: self)
            return candidate.point(inside: localPoint, with: event)
        }
    }

    override func point(inside point: CGPoint, with event: UIEvent?) -> Bool {
        overflowTarget(at: point, with: event) != nil || super.point(inside: point, with: event)
    }

    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        if let target = overflowTarget(at: point, with: event) {
            let localPoint = target.convert(point, from: self)
            return target.hitTest(localPoint, with: event) ?? target
        }
        if shouldUseFloatingTopGlass {
            let localPoint = floatingGlassContentHostView.convert(point, from: self)
            if let target = floatingGlassContentHostView.hitTest(localPoint, with: event) {
                return target
            }
        }
        return super.hitTest(point, with: event)
    }

    override func traitCollectionDidChange(_ previousTraitCollection: UITraitCollection?) {
        super.traitCollectionDidChange(previousTraitCollection)

        if traitCollection.hasDifferentColorAppearance(comparedTo: previousTraitCollection) {
            updateFireModeAppearance()
        }
    }
    
    func refreshFireMode(fireMode: Bool) {
        self.fireMode = fireMode
        updateFireModeAppearance()
        setUpExpandedTextViewProperties()
        searchAreaView.updateFireModeAppearance(fireMode: fireMode)
    }

    @objc private func privacyIconPressed() {
        onPrivacyIconPressed?()
    }

    @objc private func textFieldTextEntered() {
        onTextEntered?()
    }

    @objc private func forwardButtonTap() {
        onForwardPressed?()
    }

    @objc private func homeButtonTap() {
        onHomePressed?()
    }

    @objc private func backButtonTap() {
        onBackPressed?()
    }

    @objc private func settingsButtonTap() {
        onSettingsButtonPressed?()
    }

    @objc private func settingsButtonLongPress(_ sender: UILongPressGestureRecognizer) {
        guard sender.state == .began else { return }
        onSettingsButtonLongPressed?()
    }

    @objc private func bookmarksButtonTap() {
        onBookmarksPressed?()
    }

    @objc private func passwordsButtonTap() {
        onPasswordsPressed?()
    }

    @objc private func menuButtonTap() {
        onMenuButtonPressed?()
    }

    @objc private func menuButtonLongPress(_ sender: UILongPressGestureRecognizer) {
        guard sender.state == .began else { return }
        onMenuButtonLongPressed?()
    }

    @objc private func dismissButtonTap() {
        onDismissPressed?()
    }

    @objc private func voiceSearchButtonTap() {
        onVoiceSearchButtonPressed?()
    }

    @objc private func reloadButtonTap() {
        onRefreshPressed?()
    }

    @objc private func clearButtonTap() {
        onClearButtonPressed?()
    }

    @objc private func customizableButtonTap() {
        onCustomizableButtonPressed?()
    }

    @objc private func cancelButtonTap() {
        onAbortButtonPressed?()
    }

    @objc private func aiChatButtonTap() {
        onAIChatPressed?()
    }

    @objc private func searchAreaPressed() {
        if isSearchAreaExpanded {
            aiChatTextView.becomeFirstResponder()
            return
        }
        onTrackersViewPressed?()
    }

    @objc private func aiChatSendButtonTap() {
        onAIChatSendPressed?()
    }

    @objc private func fireButtonTap() {
        onFirePressed?()
    }

    private struct Metrics {
        static let height: CGFloat = 60
        /// Height of the address field when it is hosted inside the floating bottom toolbar, matching
        /// the 48pt search pill in the chrome spec.
        static let floatingEmbeddedHeight: CGFloat = 48
        /// The embedded field fills its slot, so the glass matches the height in the chrome spec.
        static let floatingEmbeddedTextAreaPadding: CGFloat = 0
        static let floatingTopInputHeight: CGFloat = 48
        static let floatingTopInputOuterPadding = (height - floatingTopInputHeight) / 2
        static var cornerRadius: CGFloat { OmniBarMetrics.cornerRadius }

        /// Sits 2pt outside `cornerRadius` so the active outline stays concentric with the field.
        static var activeBorderRadius: CGFloat { OmniBarMetrics.cornerRadius + 2 }
        static let activeBorderWidth: CGFloat = 2

        static let textAreaHorizontalPadding: CGFloat = 16
        
        static let buttonToSearchContainerSpace: CGFloat = 4

        // Used when OmniBar is positioned on the bottom of the screen
        static let textAreaTopPaddingAdjustedSpacing: CGFloat = 10
        static let textAreaBottomPaddingAdjustedSpacing: CGFloat = 6

        static let textAreaVerticalPaddingRegularSpacing: CGFloat = 8

        static let expandedSearchAreaHeight: CGFloat = 120.0
        static let duckAITextViewBottomPadding: CGFloat = 8.0
        static let sendButtonSize: CGFloat = 40.0
        static let expansionAnimationDuration: TimeInterval = 0.25

        // Duck.ai model picker chip (iPad), styled to match the iPhone model chip.
        static let modelPickerChipHeight: CGFloat = 40.0
        static let modelPickerChipHorizontalPadding: CGFloat = 16.0
        static let modelPickerChipSpacing: CGFloat = 4.0
        static let modelPickerToSendButtonSpacing: CGFloat = 8.0

        // Duck.ai reasoning picker chip (iPad), icon-only, sits to the left of the model chip.
        static let reasoningPickerChipSize: CGFloat = 40.0
        static let reasoningToModelPickerSpacing: CGFloat = 4.0
        static let toolPickerChipSize: CGFloat = 40.0

        // Duck.ai selected-tool badge (iPad): capsule with icon + name + clear, to the trailing edge
        // of the tool picker. Sizing matches the iOS selected-tool / attachment chip family.
        static let selectedToolChipHeight: CGFloat = 40.0
        static let selectedToolChipHorizontalPadding: CGFloat = 16.0
        static let selectedToolChipSpacing: CGFloat = 4.0
        static let selectedToolIconSize: CGFloat = 24.0
        static let selectedToolClearButtonSize: CGFloat = 24.0
        static let toolPickerToSelectedToolChipSpacing: CGFloat = 4.0

        // Duck.ai attach button (iPad), sits on the far left, to the left of the tool picker.
        static let attachButtonSize: CGFloat = 40.0
        static let attachToToolPickerSpacing: CGFloat = 4.0
        // Vertical gaps around the attachments strip when it grows the expanded search area.
        static let attachmentsStripToButtonRowSpacing: CGFloat = 8.0
        static let attachmentsStripToTextViewSpacing: CGFloat = 4.0
        static let buttonRowToTextViewSpacing: CGFloat = 4.0

        static let expandedPadSizeSpacing: CGFloat = 24.0
        static let expandedPadSizeMargins = NSDirectionalEdgeInsets(
            top: 0,
            leading: expandedPadSizeSpacing,
            bottom: 0,
            trailing: expandedPadSizeSpacing
        )

        static let iPadButtonSpacing: CGFloat = 12.0
        static let expandedPhoneSizeSpacing: CGFloat = 16.0
        static let expandedPhoneSizeButtonSpacing: CGFloat = 10.0
        static let expandedPhoneSizeMargins = NSDirectionalEdgeInsets(
            top: 0,
            leading: 4,
            bottom: 0,
            trailing: 4
        )
    }

    private struct Constant {
        static let accessibilityPrefix = "Browser.OmniBar"
        static let aiChatSendAccessibilityLabel = "Send message"
    }

    private func applyOmnibarCornerStyle() {
        let cornerRadius: CGFloat
        if isBottomFloatingField && !isSearchAreaExpanded {
            cornerRadius = Metrics.floatingEmbeddedHeight / 2
        } else if isFloatingUIEnabled && isUsingSmallTopSpacing {
            cornerRadius = max(searchAreaContainerView.bounds.height / 2, Metrics.cornerRadius)
        } else {
            cornerRadius = Metrics.cornerRadius
        }

        omniBarProgressView.layer.cornerRadius = cornerRadius
        searchAreaContainerView.layer.cornerRadius = cornerRadius
        searchAreaView.layer.cornerRadius = cornerRadius
        activeOutlineView.layer.cornerRadius = cornerRadius + Metrics.activeBorderWidth

        // The pre-iOS 26 blur fallback needs an explicit capsule radius (iOS 26 uses `.capsule()`).
        if #unavailable(iOS 26.0) {
            for glass in [leadingButtonsGlassView, trailingButtonsGlassView].compactMap({ $0 }) {
                glass.layer.cornerRadius = glass.bounds.height / 2
            }
        }
    }
}

private extension DefaultOmniBarView {
    var isTopFloatingField: Bool {
        isFloatingUIEnabled && (!isUsingSmallTopSpacing || isFloatingMinimalChromeBar) && !isExpandedPhoneLayout && layoutMode == .compact
    }

    /// True when the field itself is a glass surface: top position, or any position in minimal chrome.
    var shouldUseFloatingTopGlass: Bool {
        isFloatingUIEnabled && (isFloatingMinimalChromeBar || !isUsingSmallTopSpacing)
    }

    /// The field embedded in the floating bottom toolbar. A bottom bar that stands alone in minimal chrome, as it does
    /// when iPhone Duo's vertical bar hosts the controls, is laid out like the top field instead.
    var isBottomFloatingField: Bool {
        isFloatingUIEnabled && isUsingSmallTopSpacing && !isFloatingMinimalChromeBar && !isExpandedPhoneLayout && layoutMode == .compact
    }

    var restingFieldBackgroundColor: UIColor {
        isBottomFloatingField
            ? UIColor(singleUseColor: .floatingAddressBarBackground)
            : UIColor(designSystemColor: .backgroundTertiary)
    }

    var opaqueFieldBackgroundColor: UIColor {
        fireMode
            ? UIColor(singleUseColor: .fireModeFieldBackground)
            : restingFieldBackgroundColor
    }
}

extension DefaultOmniBarView: UIContextMenuInteractionDelegate {

    func contextMenuInteraction(_ interaction: UIContextMenuInteraction, configurationForMenuAtLocation location: CGPoint) -> UIContextMenuConfiguration? {
        guard interaction === omniBarLongPressInteraction,
              let menu = longPressMenuProvider?() else { return nil }

        return UIContextMenuConfiguration(identifier: nil, previewProvider: nil) { _ in
            menu
        }
    }

    func contextMenuInteraction(_ interaction: UIContextMenuInteraction,
                                previewForHighlightingMenuWithConfiguration configuration: UIContextMenuConfiguration) -> UITargetedPreview? {
        floatingAddressBarMenuPreview(for: interaction)
    }

    func contextMenuInteraction(_ interaction: UIContextMenuInteraction,
                                previewForDismissingMenuWithConfiguration configuration: UIContextMenuConfiguration) -> UITargetedPreview? {
        floatingAddressBarMenuPreview(for: interaction)
    }

    private func floatingAddressBarMenuPreview(for interaction: UIContextMenuInteraction) -> UITargetedPreview? {
        guard isFloatingUIEnabled,
              interaction === omniBarLongPressInteraction,
              let window,
              !searchAreaContainerView.bounds.isEmpty else { return nil }

        isShowingOmniBarLongPressPreview = true
        makeGlass()
        window.layoutIfNeeded()
        let parameters = UIPreviewParameters()
        parameters.backgroundColor = fireMode
            ? UIColor(singleUseColor: .fireModeBackground)
            : UIColor(designSystemColor: .backgroundTertiary)
        parameters.visiblePath = UIBezierPath(roundedRect: searchAreaContainerView.bounds,
                                             cornerRadius: searchAreaContainerView.bounds.height / 2)

        return UITargetedPreview(view: searchAreaContainerView, parameters: parameters)
    }

    func contextMenuInteraction(_ interaction: UIContextMenuInteraction,
                                willDisplayMenuFor configuration: UIContextMenuConfiguration,
                                animator: UIContextMenuInteractionAnimating?) {
        onLongPressMenuDisplayed?()
    }

    func contextMenuInteraction(_ interaction: UIContextMenuInteraction,
                                willEndFor configuration: UIContextMenuConfiguration,
                                animator: UIContextMenuInteractionAnimating?) {
        guard interaction === omniBarLongPressInteraction else { return }
        if let animator {
            animator.addCompletion { [weak self] in
                self?.completeLongPressMenuDismissal()
            }
        } else {
            completeLongPressMenuDismissal()
        }
    }

    func performAfterLongPressMenuDismissal(_ action: @escaping () -> Void) {
        guard isShowingOmniBarLongPressPreview else {
            action()
            return
        }
        omniBarLongPressPendingAction = action
    }

    private func completeLongPressMenuDismissal() {
        restoreAddressBarAfterLongPressMenu()
        let action = omniBarLongPressPendingAction
        omniBarLongPressPendingAction = nil
        if let action {
            action()
        }
    }

    private func restoreAddressBarAfterLongPressMenu() {
        guard isShowingOmniBarLongPressPreview else { return }
        isShowingOmniBarLongPressPreview = false
        updateFireModeAppearance()
    }
}

extension DefaultOmniBarView {
    static func activateItemSizeConstraints(for item: UIView) {
        item.widthAnchor.constraint(equalTo: item.heightAnchor).isActive = true
        item.widthAnchor.constraint(equalToConstant: OmniBarMetrics.itemSize).isActive = true
    }

    static func setUpCommonProperties(for button: UIButton) {
        button.isHidden = true
    }
}

extension DefaultOmniBarView {
    func showSeparator() {
        // no-op
    }

    func hideSeparator() {
        // no-op
    }

    func moveSeparatorToTop() {
        // no-op
    }

    func moveSeparatorToBottom() {
        // no-op
    }

    func configureForSwipeTemplate(mode: OmniBarLayoutMode, tabCount: Int) {
        setLayoutMode(mode, animated: false)
        tabSwitcherContainerView.subviews.forEach { $0.removeFromSuperview() }
        if mode != .compact {
            let button = TabSwitcherStaticButton(showMenuOnLongPress: false)
            button.translatesAutoresizingMaskIntoConstraints = false
            tabSwitcherContainerView.addSubview(button)
            NSLayoutConstraint.activate([
                button.centerXAnchor.constraint(equalTo: tabSwitcherContainerView.centerXAnchor),
                button.centerYAnchor.constraint(equalTo: tabSwitcherContainerView.centerYAnchor),
                button.widthAnchor.constraint(equalToConstant: 34),
                button.heightAnchor.constraint(equalToConstant: 44),
            ])
            button.tabCount = tabCount
        }
    }

    func hideButtons() {
        privacyInfoContainer.alpha = 0
        searchAreaView.hideButtons()
    }

    func revealButtons() {
        privacyInfoContainer.alpha = 1
        searchAreaView.revealButtons()
    }

    func setIconContainersAlpha(_ alpha: CGFloat) { searchAreaView.setIconContainersAlpha(alpha) }

    func hideBarChrome() {
        if savedBarChromeBackgroundColor == nil {
            savedBarChromeBackgroundColor = searchAreaContainerView.backgroundColor
        }
        if savedBarViewBackgroundColor == nil {
            savedBarViewBackgroundColor = backgroundColor
        }
        searchAreaContainerView.backgroundColor = .clear
        searchAreaShadowView?.applyShadowOpacityMultiplier(0)
        backgroundColor = .clear
        textField.alpha = 0
    }

    func restoreBarChrome() {
        if let saved = savedBarChromeBackgroundColor {
            searchAreaContainerView.backgroundColor = saved
            savedBarChromeBackgroundColor = nil
        }
        if let saved = savedBarViewBackgroundColor {
            backgroundColor = saved
            savedBarViewBackgroundColor = nil
        }
        searchAreaShadowView?.applyShadowOpacityMultiplier(1)
        textField.alpha = 1
    }

    // Used to mask shadows going outside of bounds to prevent them covering other content
    func updateMaskLayer(maskTop: Bool, clip: Bool) {
        self.masksTop = maskTop
        self.clipsContent = clip
        updateMaskLayer()
    }

    private func updateMaskLayer() {
        guard clipsContent, !isSearchAreaExpanded else {
            layer.mask = nil
            return
        }

        let maskLayer = CALayer()

        let clippingOffset = 100.0
        let inset = clippingOffset * 2

        // Make the frame uniformly larger along each axis and offset to top or bottom
        let maskFrame = layer.bounds
            .insetBy(dx: -inset, dy: -inset)
            .offsetBy(dx: 0, dy: masksTop ? inset : -inset)

        maskLayer.frame = maskFrame
        maskLayer.backgroundColor = UIColor.black.cgColor

        layer.mask = maskLayer
    }
}

// MARK: - iPad Duck.ai Expanded Search Area

extension DefaultOmniBarView {

    func setFooterMessages(_ messages: [UTIFooterItem], animated: Bool) {
        guard !messages.isEmpty, isSearchAreaExpanded else {
            hideFooterCard(animated: animated)
            return
        }

        let wasHidden = footerCardShadowView.isHidden
        let addedRows = updateFooterRows(with: messages)
        footerCardShadowView.isHidden = false
        visibleFooterMessages = messages
        searchAreaAlignmentView.sendSubviewToBack(footerCardShadowView)

        guard !isPreparingExpansion else {
            if wasHidden { footerCardShadowView.alpha = 0 }
            return
        }

        guard animated else {
            footerCardShadowView.alpha = 1
            layoutIfNeeded()
            reportFooterVisibility()
            return
        }

        // New rows start at a zero frame; place them first so they fade in rather than grow out of the corner.
        UIView.performWithoutAnimation {
            if wasHidden { layoutIfNeeded() } else { footerCard.layoutIfNeeded() }
        }
        if !wasHidden { addedRows.forEach { $0.alpha = 0 } }
        UIView.animate(withDuration: Metrics.expansionAnimationDuration,
                       delay: 0,
                       options: [.curveEaseInOut, .beginFromCurrentState]) {
            self.footerCardShadowView.alpha = 1
            addedRows.forEach { $0.alpha = 1 }
            self.layoutIfNeeded()
        } completion: { _ in
            self.reportFooterVisibility()
        }
    }

    /// Keeps the rows already in the card, so an unchanged message doesn't rebuild and re-animate. Returns the new rows.
    private func updateFooterRows(with messages: [UTIFooterItem]) -> [UTIFooterCardView] {
        guard messages != renderedFooterMessages else { return [] }
        let existingRows = Dictionary(uniqueKeysWithValues: zip(renderedFooterMessages.map(\.id), footerCard.arrangedSubviews))
        for item in renderedFooterMessages where !messages.contains(where: { $0.id == item.id }) {
            if let row = existingRows[item.id] {
                footerCard.removeArrangedSubview(row)
                row.removeFromSuperview()
            }
        }
        var addedRows: [UTIFooterCardView] = []
        for (index, item) in messages.enumerated() {
            let existingRow = existingRows[item.id] as? UTIFooterCardView
            let row = existingRow ?? UTIFooterCardView()
            if existingRow == nil { addedRows.append(row) }
            row.accessibilityIdentifier = "AIChat.Footer.Card.\(item.id)"
            row.isBelowAnotherCard = index > 0
            if !renderedFooterMessages.contains(item) {
                row.configure(with: item.message, animateIcon: false)
            }
            row.onPrimaryTap = { [weak self] in self?.onFooterPrimaryTapped?(item.id) }
            row.onDismissTap = { [weak self] in
                guard item.id == .modelSwitch else {
                    self?.onFooterDismissTapped?(item.id)
                    return
                }
                self?.onCreateImageModelSwitchNoticeDismissed?()
            }
            row.onLinkTap = { [weak self] url in self?.onFooterLinkTapped?(item.id, url) }
            if footerCard.arrangedSubviews.firstIndex(of: row) != index {
                footerCard.removeArrangedSubview(row)
                footerCard.insertArrangedSubview(row, at: index)
            }
        }
        renderedFooterMessages = messages
        for row in footerCard.arrangedSubviews.reversed() { footerCard.bringSubviewToFront(row) }
        return addedRows
    }

    private func reportFooterVisibility() {
        let isVisible = window?.isHidden == false && !isHidden && isSearchAreaExpanded
            && !footerCardShadowView.isHidden && footerCardShadowView.alpha > 0
        let ids = isVisible ? visibleFooterMessages.map(\.id) : []
        guard ids != reportedFooterIDs else { return }
        reportedFooterIDs = ids
        onFooterVisibilityChanged?(ids)
    }

    func expandedContentMaxY(in view: UIView) -> CGFloat {
        let isCardVisible = !footerCardShadowView.isHidden && footerCardShadowView.alpha > 0
        let bottomView = isCardVisible ? footerCardShadowView : searchAreaContainerView
        return bottomView.convert(bottomView.bounds, to: view).maxY
    }

    private func hideFooterCard(animated: Bool) {
        visibleFooterMessages = []
        reportFooterVisibility()
        guard !footerCardShadowView.isHidden else { return }

        let completion: () -> Void = {
            self.footerCardShadowView.isHidden = true
        }
        guard animated else {
            footerCardShadowView.alpha = 0
            completion()
            return
        }

        UIView.animate(withDuration: Metrics.expansionAnimationDuration,
                       delay: 0,
                       options: [.curveEaseInOut, .beginFromCurrentState]) {
            self.footerCardShadowView.alpha = 0
        } completion: { finished in
            guard finished else { return }
            completion()
        }
    }

    func setSearchAreaExpanded(_ expanded: Bool, animated: Bool) {
        guard expanded != isSearchAreaExpanded else { return }
        suppressExpansionUpdate = true
        isSearchAreaExpanded = expanded
        suppressExpansionUpdate = false
        updateSearchAreaExpansion(animated: animated)
    }

    func setUpExpandedSearchAreaConstraints() {
        let chromeContentContainerView = self.chromeContentContainerView

        // Expanded, the text view stops above the button row (see `applyExpansionConstraints`); when
        // attachments are present this is swapped for `textViewBottomToStripConstraint` so it stops above the strip.
        let textBottomToContainer = aiChatTextView.bottomAnchor.constraint(
            equalTo: chromeContentContainerView.bottomAnchor,
            constant: -Metrics.duckAITextViewBottomPadding
        )
        textViewBottomToContainerConstraint = textBottomToContainer

        let textBottomToStrip = aiChatTextView.bottomAnchor.constraint(
            equalTo: attachmentsStripView.topAnchor,
            constant: -Metrics.attachmentsStripToTextViewSpacing
        )
        textBottomToStrip.isActive = false
        textViewBottomToStripConstraint = textBottomToStrip

        let stripHeight = attachmentsStripView.heightAnchor.constraint(equalToConstant: 0)
        attachmentsStripHeightConstraint = stripHeight

        NSLayoutConstraint.activate([
            aiChatTextView.topAnchor.constraint(equalTo: searchAreaView.textField.topAnchor),
            aiChatTextView.leadingAnchor.constraint(equalTo: searchAreaView.textField.leadingAnchor),
            aiChatTextView.trailingAnchor.constraint(equalTo: searchAreaView.textField.trailingAnchor),
            textBottomToContainer,

            aiChatSendButton.trailingAnchor.constraint(equalTo: chromeContentContainerView.trailingAnchor, constant: -Metrics.duckAITextViewBottomPadding),
            aiChatSendButton.bottomAnchor.constraint(equalTo: chromeContentContainerView.bottomAnchor, constant: -Metrics.duckAITextViewBottomPadding),
            aiChatSendButtonWidthConstraint,
            aiChatSendButton.heightAnchor.constraint(equalToConstant: Metrics.sendButtonSize),

            modelPickerButton.trailingAnchor.constraint(equalTo: aiChatSendButton.leadingAnchor, constant: -Metrics.modelPickerToSendButtonSpacing),
            modelPickerButton.centerYAnchor.constraint(equalTo: aiChatSendButton.centerYAnchor),
            modelPickerButton.heightAnchor.constraint(equalToConstant: Metrics.modelPickerChipHeight),
            modelPickerButton.leadingAnchor.constraint(greaterThanOrEqualTo: aiChatTextView.leadingAnchor),

            reasoningPickerButton.trailingAnchor.constraint(equalTo: modelPickerButton.leadingAnchor, constant: -Metrics.reasoningToModelPickerSpacing),
            reasoningPickerButton.centerYAnchor.constraint(equalTo: aiChatSendButton.centerYAnchor),
            reasoningPickerButton.widthAnchor.constraint(equalToConstant: Metrics.reasoningPickerChipSize),
            reasoningPickerButton.heightAnchor.constraint(equalToConstant: Metrics.reasoningPickerChipSize),
            reasoningPickerButton.leadingAnchor.constraint(greaterThanOrEqualTo: aiChatTextView.leadingAnchor),

            attachButton.leadingAnchor.constraint(equalTo: chromeContentContainerView.leadingAnchor, constant: Metrics.duckAITextViewBottomPadding),
            attachButton.centerYAnchor.constraint(equalTo: aiChatSendButton.centerYAnchor),
            attachButton.widthAnchor.constraint(equalToConstant: Metrics.attachButtonSize),
            attachButton.heightAnchor.constraint(equalToConstant: Metrics.attachButtonSize),

            toolPickerButton.centerYAnchor.constraint(equalTo: aiChatSendButton.centerYAnchor),
            toolPickerButton.widthAnchor.constraint(equalToConstant: Metrics.toolPickerChipSize),
            toolPickerButton.heightAnchor.constraint(equalToConstant: Metrics.toolPickerChipSize),

            selectedToolChipView.centerYAnchor.constraint(equalTo: aiChatSendButton.centerYAnchor),
            selectedToolChipView.heightAnchor.constraint(equalToConstant: Metrics.selectedToolChipHeight),
            selectedToolChipView.leadingAnchor.constraint(equalTo: toolPickerButton.trailingAnchor, constant: Metrics.toolPickerToSelectedToolChipSpacing),
            selectedToolChipView.trailingAnchor.constraint(lessThanOrEqualTo: reasoningPickerButton.leadingAnchor, constant: -Metrics.toolPickerToSelectedToolChipSpacing),

            attachmentsStripView.leadingAnchor.constraint(equalTo: chromeContentContainerView.leadingAnchor),
            attachmentsStripView.trailingAnchor.constraint(equalTo: chromeContentContainerView.trailingAnchor),
            attachmentsStripView.bottomAnchor.constraint(equalTo: aiChatSendButton.topAnchor, constant: -Metrics.attachmentsStripToButtonRowSpacing),
            stripHeight,
        ])

        // The tool picker normally sits to the trailing edge of the attach button, but when the model
        // accepts no attachments the attach button is hidden while keeping its (constraint-reserved)
        // slot. Toggle between anchoring to the attach button and the leading edge so the tool chip
        // doesn't sit inset behind a hidden button. Kept in sync by `updateToolPickerLeadingConstraint`.
        let toolPickerLeadingToAttach = toolPickerButton.leadingAnchor.constraint(
            equalTo: attachButton.trailingAnchor,
            constant: Metrics.attachToToolPickerSpacing
        )
        toolPickerLeadingToAttachConstraint = toolPickerLeadingToAttach

        let toolPickerLeadingToContainer = toolPickerButton.leadingAnchor.constraint(
            equalTo: chromeContentContainerView.leadingAnchor,
            constant: Metrics.duckAITextViewBottomPadding
        )
        toolPickerLeadingToContainerConstraint = toolPickerLeadingToContainer

        updateToolPickerLeadingConstraint()

        let bottomEqual = searchAreaContainerView.bottomAnchor.constraint(equalTo: searchAreaAlignmentView.bottomAnchor)
        bottomEqual.isActive = true
        searchFieldBottomEqualConstraint = bottomEqual

        let bottomGTE = searchAreaContainerView.bottomAnchor.constraint(greaterThanOrEqualTo: searchAreaAlignmentView.bottomAnchor)
        bottomGTE.isActive = false
        searchFieldBottomGTEConstraint = bottomGTE

        let centerY = searchAreaView.centerYAnchor.constraint(equalTo: chromeContentContainerView.centerYAnchor)
        centerY.isActive = true
        searchAreaCenterYConstraint = centerY

        let topPin = searchAreaView.topAnchor.constraint(equalTo: chromeContentContainerView.topAnchor)
        topPin.isActive = false
        searchAreaTopPinConstraint = topPin

        let expandedHeight = searchAreaContainerView.heightAnchor.constraint(equalToConstant: Metrics.expandedSearchAreaHeight)
        expandedHeight.isActive = false
        expandedHeightConstraint = expandedHeight
    }

    func setUpExpandedTextViewProperties() {
        aiChatTextView.font = UIFont.daxBodyRegular()
        aiChatTextView.textColor = UIColor(designSystemColor: .textPrimary)
        aiChatTextView.tintColor = fireMode ? UIColor(singleUseColor: .fireModeAccent) : UIColor(designSystemColor: .accentPrimary)
        aiChatTextView.autocapitalizationType = .none
        aiChatTextView.autocorrectionType = .no
        aiChatTextView.spellCheckingType = .no
        aiChatTextView.keyboardType = aiChatKeyboardType
        aiChatTextView.isScrollEnabled = true
    }

    func updateSearchAreaExpansion(animated: Bool) {
        let revealsFooter = prepareFooterForExpansion()
        applyTextViewVisibility()

        guard animated else {
            searchAreaShadowView?.applyShadowOpacityMultiplier(1)
            footerCardShadowView.alpha = revealsFooter ? 1 : 0
            aiChatSendButton.alpha = isSearchAreaExpanded ? 1 : 0
            modelPickerButton.alpha = (isSearchAreaExpanded && canShowModelPicker) ? 1 : 0
            reasoningPickerButton.alpha = (isSearchAreaExpanded && canShowReasoningPicker) ? 1 : 0
            toolPickerButton.alpha = (isSearchAreaExpanded && canShowToolPicker) ? 1 : 0
            selectedToolChipView.alpha = (isSearchAreaExpanded && canShowSelectedToolBadge) ? 1 : 0
            attachButton.alpha = (isSearchAreaExpanded && canShowAttachButton) ? 1 : 0
            if !isSearchAreaExpanded {
                aiChatSendButton.isHidden = true
                modelPickerButton.isHidden = true
                reasoningPickerButton.isHidden = true
                toolPickerButton.isHidden = true
                selectedToolChipView.isHidden = true
                attachButton.isHidden = true
            }
            applyExpansionConstraints()
            let showStrip = applyAttachmentsConstraints()
            attachmentsStripView.alpha = showStrip ? 1 : 0
            applyExpansionClipping()
            layoutIfNeeded()
            if !showStrip {
                attachmentsStripView.isHidden = true
            }
            // After layout so observers (the popover) anchor against the final frame.
            onSearchAreaExpandedStateChanged?(isSearchAreaExpanded)
            if isSearchAreaExpanded, !aiChatTextView.isFirstResponder {
                aiChatTextView.becomeFirstResponder()
            }
            return
        }

        // Collapsing: notify now so the popover hides as the bar shrinks. Expanding: notify on completion
        // (below), once the expanded frame is laid out, so the popover anchors at the right Y instead of
        // sliding from the collapsed position.
        if !isSearchAreaExpanded {
            onSearchAreaExpandedStateChanged?(false)
        }

        layoutIfNeeded()

        if isSearchAreaExpanded {
            searchAreaShadowView?.applyShadowOpacityMultiplier(0)
            applyExpansionClipping()
        }

        applyExpansionConstraints()
        let showStrip = applyAttachmentsConstraints()

        UIView.animate(withDuration: Metrics.expansionAnimationDuration, delay: 0, options: [.curveEaseInOut, .beginFromCurrentState]) {
            if self.isSearchAreaExpanded {
                self.searchAreaShadowView?.applyShadowOpacityMultiplier(1)
                self.footerCardShadowView.alpha = revealsFooter ? 1 : 0
                self.aiChatSendButton.alpha = 1
                self.modelPickerButton.alpha = self.canShowModelPicker ? 1 : 0
                self.reasoningPickerButton.alpha = self.canShowReasoningPicker ? 1 : 0
                self.toolPickerButton.alpha = self.canShowToolPicker ? 1 : 0
                self.selectedToolChipView.alpha = self.canShowSelectedToolBadge ? 1 : 0
                self.attachButton.alpha = self.canShowAttachButton ? 1 : 0
            } else {
                self.searchAreaShadowView?.applyShadowOpacityMultiplier(0)
                self.aiChatSendButton.alpha = 0
                self.modelPickerButton.alpha = 0
                self.reasoningPickerButton.alpha = 0
                self.toolPickerButton.alpha = 0
                self.selectedToolChipView.alpha = 0
                self.attachButton.alpha = 0
            }
            self.attachmentsStripView.alpha = showStrip ? 1 : 0
            self.layoutIfNeeded()
        } completion: { _ in
            self.hideAttachmentsStripIfEmpty()
            if !self.isSearchAreaExpanded {
                self.applyExpansionClipping()
                self.searchAreaShadowView?.applyShadowOpacityMultiplier(1)
                self.aiChatSendButton.isHidden = true
                self.modelPickerButton.isHidden = true
                self.reasoningPickerButton.isHidden = true
                self.toolPickerButton.isHidden = true
                self.selectedToolChipView.isHidden = true
                self.attachButton.isHidden = true
                self.onCollapseAnimationCompleted?()
                self.onCollapseAnimationCompleted = nil
            } else {
                self.searchAreaShadowView?.applyShadowOpacityMultiplier(1)
                self.onSearchAreaExpandedStateChanged?(true)
            }
            if self.isSearchAreaExpanded {
                self.aiChatTextView.becomeFirstResponder()
            }
        }
    }

    private func prepareFooterForExpansion() -> Bool {
        guard isSearchAreaExpanded else { return false }
        isPreparingExpansion = true
        onSearchAreaWillExpand?()
        isPreparingExpansion = false
        return !visibleFooterMessages.isEmpty
    }

    private func applyTextViewVisibility() {
        if isSearchAreaExpanded {
            let currentText = textField.text ?? ""
            textField.text = ""
            textField.alpha = currentText.isEmpty ? 1 : 0

            aiChatTextView.text = currentText
            aiChatTextView.isHidden = false
            chromeContentContainerView.bringSubviewToFront(aiChatTextView)

            aiChatSendButton.isHidden = false
            aiChatSendButton.alpha = 0
            chromeContentContainerView.bringSubviewToFront(aiChatSendButton)
            updateAIChatSendButton(hasText: !currentText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)

            if canShowModelPicker {
                prepareModelPickerButtonForDisplay()
            }

            if canShowReasoningPicker {
                reasoningPickerButton.isHidden = false
                reasoningPickerButton.alpha = 0
                searchAreaContainerView.bringSubviewToFront(reasoningPickerButton)
            }

            if canShowToolPicker {
                toolPickerButton.isHidden = false
                toolPickerButton.alpha = 0
                searchAreaContainerView.bringSubviewToFront(toolPickerButton)
            }

            if canShowSelectedToolBadge {
                selectedToolChipView.isHidden = false
                selectedToolChipView.alpha = 0
                searchAreaContainerView.bringSubviewToFront(selectedToolChipView)
            }

            if canShowAttachButton {
                attachButton.isHidden = false
                attachButton.alpha = 0
                searchAreaContainerView.bringSubviewToFront(attachButton)
            }
        } else {
            let currentText = aiChatTextView.text ?? ""
            aiChatTextView.isHidden = true
            aiChatTextView.text = ""

            textField.text = currentText
            textField.alpha = 1
        }
    }

    private func refreshModelPickerVisibility() {
        guard isSearchAreaExpanded, canShowModelPicker else {
            modelPickerButton.isHidden = true
            return
        }
        guard modelPickerButton.isHidden else { return }
        prepareModelPickerButtonForDisplay()
        UIView.animate(withDuration: Metrics.expansionAnimationDuration) {
            self.modelPickerButton.alpha = 1
        }
    }

    private func prepareModelPickerButtonForDisplay() {
        modelPickerButton.isHidden = false
        modelPickerButton.alpha = 0
        chromeContentContainerView.bringSubviewToFront(modelPickerButton)
    }

    private func refreshReasoningPickerVisibility() {
        guard isSearchAreaExpanded, canShowReasoningPicker else {
            reasoningPickerButton.isHidden = true
            return
        }
        guard reasoningPickerButton.isHidden else { return }
        reasoningPickerButton.isHidden = false
        reasoningPickerButton.alpha = 0
        searchAreaContainerView.bringSubviewToFront(reasoningPickerButton)
        UIView.animate(withDuration: Metrics.expansionAnimationDuration) {
            self.reasoningPickerButton.alpha = 1
        }
    }

    private func refreshToolPickerVisibility() {
        guard isSearchAreaExpanded, canShowToolPicker else {
            toolPickerButton.isHidden = true
            return
        }
        guard toolPickerButton.isHidden else { return }
        toolPickerButton.isHidden = false
        toolPickerButton.alpha = 0
        searchAreaContainerView.bringSubviewToFront(toolPickerButton)
        UIView.animate(withDuration: Metrics.expansionAnimationDuration) {
            self.toolPickerButton.alpha = 1
        }
    }

    private func refreshSelectedToolBadgeVisibility() {
        guard isSearchAreaExpanded, canShowSelectedToolBadge else {
            selectedToolChipView.isHidden = true
            return
        }
        guard selectedToolChipView.isHidden else { return }
        selectedToolChipView.isHidden = false
        selectedToolChipView.alpha = 0
        searchAreaContainerView.bringSubviewToFront(selectedToolChipView)
        UIView.animate(withDuration: Metrics.expansionAnimationDuration) {
            self.selectedToolChipView.alpha = 1
        }
    }

    private func refreshAttachButtonVisibility() {
        attachButton.isEnabled = isAttachButtonEnabled && attachButton.menu != nil && !isInputBlockedByUsageLimit
        // Attach availability drives where the tool picker anchors, so re-evaluate it on every call
        // (including the early-return paths below).
        updateToolPickerLeadingConstraint()
        guard isSearchAreaExpanded, canShowAttachButton else {
            attachButton.isHidden = true
            return
        }
        guard attachButton.isHidden else { return }
        attachButton.isHidden = false
        attachButton.alpha = 0
        searchAreaContainerView.bringSubviewToFront(attachButton)
        UIView.animate(withDuration: Metrics.expansionAnimationDuration) {
            self.attachButton.alpha = 1
        }
    }

    /// Anchors the tool picker to the attach button's trailing edge when the attach button is shown,
    /// or to the leading edge when it is hidden (so the hidden button's reserved slot doesn't push
    /// the tool chip inward). No-op until `setUpExpandedSearchAreaConstraints` creates the constraints.
    private func updateToolPickerLeadingConstraint() {
        guard let toAttach = toolPickerLeadingToAttachConstraint,
              let toContainer = toolPickerLeadingToContainerConstraint else { return }
        let attachVisible = canShowAttachButton
        toAttach.isActive = attachVisible
        toContainer.isActive = !attachVisible
    }

    /// Sets the strip height, text-view bottom anchor, and expanded-area growth for the current
    /// attachments and expansion state, without animating. Returns whether the strip should be shown.
    /// The `expandedHeightConstraint` is only active while expanded, so this is inert when collapsed.
    @discardableResult
    private func applyAttachmentsConstraints() -> Bool {
        let showStrip = isSearchAreaExpanded && !attachmentsStripView.attachments.isEmpty
        let stripHeight = showStrip ? UnifiedToggleInputAttachmentsStripView.Constants.stripHeight : 0
        let growth = showStrip
            ? stripHeight + Metrics.attachmentsStripToButtonRowSpacing + Metrics.attachmentsStripToTextViewSpacing
            : 0

        attachmentsStripHeightConstraint?.constant = stripHeight
        expandedHeightConstraint?.constant = Metrics.expandedSearchAreaHeight + growth

        textViewBottomToContainerConstraint?.isActive = !showStrip
        textViewBottomToStripConstraint?.isActive = showStrip

        if showStrip {
            attachmentsStripView.isHidden = false
            searchAreaContainerView.bringSubviewToFront(attachmentsStripView)
        }
        return showStrip
    }

    /// Grows the expanded search area to fit the attachments strip when attachments are present, and
    /// collapses it back when empty. Called by the omnibar controller whenever the strip changes.
    func updateAttachmentsLayout(animated: Bool) {
        let showStrip = applyAttachmentsConstraints()

        guard animated else {
            attachmentsStripView.alpha = showStrip ? 1 : 0
            layoutIfNeeded()
            if !showStrip {
                attachmentsStripView.isHidden = true
            }
            return
        }

        UIView.animate(withDuration: Metrics.expansionAnimationDuration, delay: 0, options: [.curveEaseInOut, .beginFromCurrentState]) {
            self.attachmentsStripView.alpha = showStrip ? 1 : 0
            self.layoutIfNeeded()
        } completion: { _ in
            self.hideAttachmentsStripIfEmpty()
        }
    }

    /// Re-evaluated at completion rather than captured at animation start: an attachment can land, and the
    /// bar re-expand, while a collapse is still animating, and that collapse must not hide the strip.
    private func hideAttachmentsStripIfEmpty() {
        guard !isSearchAreaExpanded || attachmentsStripView.attachments.isEmpty else { return }
        attachmentsStripView.isHidden = true
    }

    /// Toggles the textField's visibility so its placeholder shows through
    /// the transparent duckAITextView when empty, and hides when there's text.
    func updateTextFieldPlaceholderVisibility(hasText: Bool) {
        guard isSearchAreaExpanded else { return }
        textField.alpha = hasText ? 0 : 1
    }

    func updateAIChatButtonForContextualChat(hasContextualSession: Bool) {
        searchAreaView.aiChatButton.setImage(hasContextualSession
            ? DesignSystemImages.Glyphs.Size24.aiChatDown
            : DesignSystemImages.Glyphs.Size24.aiChat)
    }

    func updateAIChatSendButton(hasText: Bool) {
        // Mirror the iPhone unified toggle rule: submit is available with text or a valid attachment,
        // and blocked while any attachment is invalid or the prompt is over its length limit. Voice only
        // stands in when the input is truly empty (no text and no attachments) and the Terms of Service
        // disclaimer isn't asking for Ask.
        let attachments = attachmentsStripView.attachments
        let hasValidAttachment = attachments.contains { !$0.isInvalid }
        let hasInvalidAttachment = attachments.contains(where: \.isInvalid)
        let canSubmit = !isInputBlockedByUsageLimit && !hasInvalidAttachment && !isPromptOverLimit && (hasText || hasValidAttachment)
        let accentColor = fireMode ? UIColor(singleUseColor: .fireModeAccent) : UIColor(designSystemColor: .accentPrimary)
        if canSubmit {
            setAIChatSendButtonContent(DesignSystemImages.Glyphs.Size24.arrowRightSmall)
            // An enabled "Ask" is the disclaimer's call to action, so it keeps the primary fill in Fire mode too.
            let isTermsLabel = termsOfServiceSendButton != nil
            aiChatSendButton.backgroundColor = isTermsLabel ? UIColor(designSystemColor: .buttonsPrimaryDefault) : accentColor
            aiChatSendButton.tintColor = UIColor(designSystemColor: isTermsLabel ? .buttonsPrimaryText : .accentContentPrimary)
            aiChatSendButton.isEnabled = true
        } else if !isInputBlockedByUsageLimit && !hasText && attachments.isEmpty && termsOfServiceSendButton == nil {
            setAIChatSendButtonContent(DesignSystemImages.Glyphs.Size24.voice)
            aiChatSendButton.backgroundColor = accentColor
            aiChatSendButton.tintColor = UIColor(designSystemColor: .accentContentPrimary)
            aiChatSendButton.isEnabled = true
        } else {
            setAIChatSendButtonContent(DesignSystemImages.Glyphs.Size24.arrowRightSmall)
            // A disabled "Ask" keeps a gray pill so it still reads as the button the disclaimer names.
            aiChatSendButton.backgroundColor = termsOfServiceSendButton == nil ? .clear : UIColor(designSystemColor: .controlsFillPrimary)
            aiChatSendButton.tintColor = UIColor(designSystemColor: .icons)
            aiChatSendButton.isEnabled = false
        }
    }

    /// The label the Terms of Service disclaimer names ("Ask" or "Create") stands in for the icon.
    private func setAIChatSendButtonContent(_ image: UIImage) {
        let title = termsOfServiceSendButton?.title
        aiChatSendButton.setImage(title == nil ? image : nil, for: .normal)
        aiChatSendButton.setTitle(title, for: .normal)
        aiChatSendButton.accessibilityLabel = title ?? Constant.aiChatSendAccessibilityLabel
        aiChatSendButtonWidthConstraint.constant = title.map {
            AIChatSubmitButtonTitle.buttonWidth(for: $0, minimumWidth: Metrics.sendButtonSize)
        } ?? Metrics.sendButtonSize
    }

    func updateLeftIconForMode(_ mode: TextEntryMode) {
        switch mode {
        case .aiChat:
            searchAreaView.loupeIconView.image = DesignSystemImages.Glyphs.Size24.aiChat
        case .search:
            searchAreaView.loupeIconView.image = DesignSystemImages.Glyphs.Size24.findSearchSmall
        }
    }

    func setLeftIconHiddenForModeToggle(_ hidden: Bool) {
        searchAreaView.setLeftIconAreaHidden(hidden)
    }

    private func applyExpansionConstraints() {
        // The button row sits inside the expanded container, so the text and caret must stop above it.
        textViewBottomToContainerConstraint?.constant = isSearchAreaExpanded
            ? -(Metrics.duckAITextViewBottomPadding + Metrics.sendButtonSize + Metrics.buttonRowToTextViewSpacing)
            : -Metrics.duckAITextViewBottomPadding
        if isSearchAreaExpanded {
            searchFieldBottomEqualConstraint?.isActive = false
            searchAreaCenterYConstraint?.isActive = false
            searchFieldBottomGTEConstraint?.isActive = true
            expandedHeightConstraint?.isActive = true
            searchAreaTopPinConstraint?.isActive = true
        } else {
            expandedHeightConstraint?.isActive = false
            searchAreaTopPinConstraint?.isActive = false
            searchFieldBottomGTEConstraint?.isActive = false
            searchFieldBottomEqualConstraint?.isActive = true
            searchAreaCenterYConstraint?.isActive = true
        }
    }

    private func applyExpansionClipping() {
        let allowOverflow = isSearchAreaExpanded

        let clippingViews: [UIView] = [self, stackView, searchAreaAlignmentView, searchAreaContainerView]
        clippingViews.forEach { $0.clipsToBounds = !allowOverflow }

        if allowOverflow {
            layer.mask = nil
        } else {
            updateMaskLayer()
        }
    }
}

/// A `UITextView` that can be prevented from resigning first responder,
final class ResignSuppressingTextView: UITextView {

    /// When true, prevents the text view from resigning first responder.
    /// Used during device rotation to keep the keyboard visible.
    var suppressResignFirstResponder: Bool = false

    @discardableResult
    override func resignFirstResponder() -> Bool {
        if suppressResignFirstResponder { return false }
        return super.resignFirstResponder()
    }
}

#if DEBUG
/// Bridges the UIKit ``DefaultOmniBarView`` into SwiftUI so it can be shown in a `#Preview`.
private struct DefaultOmniBarViewRepresentable: UIViewRepresentable {
    let omniBarView: DefaultOmniBarView

    func makeUIView(context: Context) -> DefaultOmniBarView { omniBarView }
    func updateUIView(_ uiView: DefaultOmniBarView, context: Context) {}
}

private struct DefaultOmniBarViewGallery: View {
    var body: some View {
        DefaultOmniBarViewRepresentable(omniBarView: DefaultOmniBarView(isFloatingUIEnabled: false))
            .frame(width: 360, height: 60)
            .padding()
    }
}

#Preview("Address bar") {
    DefaultOmniBarViewGallery()
}
#endif
