//
//  AIChatUsageWarningCardView.swift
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
import AppKit
import DesignResourcesKit
import DesignResourcesKitIcons
import NewTabPage

// MARK: - Localized copy

extension DuckAiUsageWarning {

    /// The module's `messagePreview` is unlocalized and debug-only, so copy comes from `UserText`.
    var localizedHeadline: String {
        switch message {
        case .approaching:
            switch window {
            case .daily: return UserText.aiChatUsageWarningsDailyUsage(percent: percent)
            case .weekly: return UserText.aiChatUsageWarningsWeeklyUsage(percent: percent)
            }
        case .dailyReached:
            return UserText.aiChatUsageWarningsDailyLimitReached
        case .weeklyReached:
            return UserText.aiChatUsageWarningsWeeklyLimitReached
        case .weeklyReachedDegraded:
            return UserText.aiChatUsageWarningsAdvancedModelsLimitReached
        case .freeReached:
            // One id whichever window ran out, so the window picks the noun.
            switch window {
            case .daily: return UserText.aiChatUsageWarningsDailyLimitReached
            case .weekly: return UserText.aiChatUsageWarningsWeeklyLimitReached
            }
        }
    }

    var localizedResetsIn: String {
        UserText.aiChatUsageWarningsResetsIn(resetsIn.shortDescription)
    }

    /// Nothing to swap for an upsell or a hand-off to another window.
    var actionSwapsModel: Bool {
        switch action {
        case .switchToModel, .switchToFreeModel: return true
        case .tryForFree, .startUsingWeeklyLimit, .none: return false
        }
    }

    /// `nil` hides the button, which is also how a switch with nothing to switch to renders.
    var localizedActionTitle: String? {
        guard let action else { return nil }

        switch action {
        case .switchToModel(let suggestion):
            return suggestion.modelShortName.map(UserText.aiChatUsageWarningsSwitchToModel)
                ?? UserText.aiChatUsageWarningsSwitchModel
        case .switchToFreeModel:
            return UserText.aiChatUsageWarningsSwitchToFreeModel
        case .tryForFree(let isTrialEligible):
            return isTrialEligible ? UserText.aiChatUsageWarningsTryForFree : UserText.aiChatUsageWarningsSubscribe
        case .startUsingWeeklyLimit:
            return UserText.aiChatUsageWarningsStartUsingWeeklyLimit
        }
    }
}

// MARK: - Card

/// The Duck.ai usage-limit message, shown in a band below the omnibar panel.
///
/// `DuckAiUsageWarning` has already decided what to say and what to offer; this only lays it out.
final class AIChatUsageWarningCardView: NSView {

    enum Constants {
        /// The band that shows below the panel, and all the height a host has to reserve.
        static let contentHeight: CGFloat = 44
        static let horizontalPadding: CGFloat = 14
        static let iconSize: CGFloat = 16
        static let iconTitleSpacing: CGFloat = 8
        static let titleActionSpacing: CGFloat = 12
        static let actionCloseSpacing: CGFloat = 4
        static let closeButtonSize: CGFloat = 24
        /// "Callout", per the design system: the headline takes its emphasis weight, the reset
        /// detail its regular one.
        static let fontSize: CGFloat = 12
        /// Bright enough over a dark page, low enough to still read as translucent.
        static let tintAlpha: CGFloat = 0.75
        static let disclosureInsetTolerance: CGFloat = 0.5
    }

    // MARK: - UI Components

    /// Frosted, not filled: in the panel's own colour it reads as one more section of the panel.
    /// `.hudWindow` is a dark material, and `.withinWindow` because the web view sits behind it.
    private let backgroundView: NSVisualEffectView = {
        let view = NSVisualEffectView()
        view.translatesAutoresizingMaskIntoConstraints = false
        view.material = .popover
        view.blendingMode = .withinWindow
        view.state = .active
        view.wantsLayer = true
        view.layer?.maskedCorners = [.layerMinXMinYCorner, .layerMaxXMinYCorner]
        view.layer?.masksToBounds = true
        return view
    }()

    /// The blur alone tracks the page too closely — a dark image dragged the whole card down with
    /// it. Semi-transparent, so a hint still shows through.
    private let tintView: ColorView = {
        let view = ColorView(frame: .zero)
        view.translatesAutoresizingMaskIntoConstraints = false
        view.roundedCorners = [.bottomLeft, .bottomRight]
        return view
    }()

    private let iconImageView: NSImageView = {
        let imageView = NSImageView()
        imageView.translatesAutoresizingMaskIntoConstraints = false
        imageView.imageScaling = .scaleProportionallyDown
        imageView.image = DesignSystemImages.Glyphs.Size16.alertRecolorable
        return imageView
    }()

    /// So a reopen on the same message doesn't replay the fill animation.
    private var lastShownApproachingPercent: Int?

    /// Set while the over-limit error shows, so a palette switch can repaint its red.
    private var shownError: String?

    private let ringView: AIChatUsageWarningRingView = {
        let view = AIChatUsageWarningRingView()
        view.translatesAutoresizingMaskIntoConstraints = false
        view.isHidden = true
        return view
    }()

    private let titleLabel: NSTextField = {
        let label = NSTextField(labelWithString: "")
        label.translatesAutoresizingMaskIntoConstraints = false
        label.lineBreakMode = .byTruncatingTail
        label.maximumNumberOfLines = 1
        label.cell?.truncatesLastVisibleLine = true
        return label
    }()

    private let actionButton = AIChatUsageWarningActionButton()

    private let closeButton: PointingHandButton = {
        let button = PointingHandButton()
        button.translatesAutoresizingMaskIntoConstraints = false
        button.isBordered = false
        button.title = ""
        button.image = DesignSystemImages.Glyphs.Size16.closeSmall
        button.imagePosition = .imageOnly
        button.setAccessibilityLabel(UserText.aiChatUsageWarningsDismissAccessibilityLabel)
        button.toolTip = UserText.aiChatUsageWarningsDismissAccessibilityLabel
        button.hoverFillCornerRadius = Constants.closeButtonSize / 2
        return button
    }()

    private lazy var disclosureTextView: NSTextView = makeDisclosureTextView()

    /// The attachment notice's row when it stacks under the Terms of Service disclaimer: both are
    /// required, so neither waits for the other, as on iOS.
    private let stackedIconImageView: NSImageView = {
        let imageView = NSImageView()
        imageView.translatesAutoresizingMaskIntoConstraints = false
        imageView.imageScaling = .scaleProportionallyDown
        imageView.image = DesignSystemImages.Glyphs.Size16.info
        imageView.isHidden = true
        return imageView
    }()

    private lazy var stackedDisclosureTextView: NSTextView = makeDisclosureTextView()

    private func makeDisclosureTextView() -> NSTextView {
        let view = NSTextView()
        view.translatesAutoresizingMaskIntoConstraints = false
        view.delegate = self
        view.isEditable = false
        view.isSelectable = true // Required for link clicks to reach the delegate.
        view.drawsBackground = false
        view.textContainerInset = .zero
        view.textContainer?.lineFragmentPadding = 0
        view.isVerticallyResizable = false
        view.isHorizontallyResizable = false
        view.isHidden = true
        view.linkTextAttributes = [
            .foregroundColor: NSColor(designSystemColor: .textLink),
            .cursor: NSCursor.pointingHand
        ]
        return view
    }

    /// Content centres on the visible band, not the card, whose top runs up behind the panel.
    private let contentGuide = NSLayoutGuide()
    private let stackedContentGuide = NSLayoutGuide()
    /// Raised by a row while a second message stacks under the first.
    private var contentGuideBottomConstraint: NSLayoutConstraint?

    /// Hidden views still take part in Auto Layout, so footprints collapse explicitly.
    private var closeButtonWidthConstraint: NSLayoutConstraint?
    private var actionCloseSpacingConstraint: NSLayoutConstraint?
    /// The card's own margin, dropped once the host lines the icon up with its omnibar instead.
    private var iconLeadingConstraint: NSLayoutConstraint?
    private var iconAlignmentConstraint: NSLayoutConstraint?
    private var closeTrailingConstraint: NSLayoutConstraint?
    private var closeAlignmentConstraint: NSLayoutConstraint?

    // MARK: - Background style

    /// How the card fills itself, which depends on what sits above it.
    enum BackgroundStyle {
        /// Its own surface, distinct from the opaque panel it tucks under.
        case ownSurface
        /// No fill: the host already paints one surface, and a second blur over it never matches,
        /// because each samples the desktop at its own position and the seam reads as a gradient.
        case hostPaintsSurface
    }

    private var backgroundStyle: BackgroundStyle = .ownSurface

    func apply(_ style: BackgroundStyle) {
        backgroundStyle = style
        switch style {
        case .ownSurface:
            backgroundView.isHidden = false
            backgroundView.material = .popover
            backgroundView.blendingMode = .withinWindow
            tintView.isHidden = false
        case .hostPaintsSurface:
            backgroundView.isHidden = true
            tintView.isHidden = true
        }
    }

    // MARK: - Callbacks

    var onAction: (() -> Void)?
    var onOpenModelPicker: (() -> Void)?
    var onDismiss: (() -> Void)?
    var onLearnMore: (() -> Void)?
    var onTermsOfServiceLink: (() -> Void)?
    var onOpenSettings: (() -> Void)?
    var onOpenDefaultModelSettings: (() -> Void)?

    /// The sentence-with-a-link messages, which route their link to their own callback.
    private enum Disclosure {
        case attachmentPrivacy
        case termsOfService
        case launcherIntroduction
        case defaultModelNudge
    }

    private var shownDisclosure: Disclosure?
    private var isRowStacked = false
    private var stackedError: String?

    /// The row under the Terms of Service disclaimer. Both attachment notices are required reading and
    /// an error is the newest news, so each takes the one row.
    enum StackedLine: Equatable {
        case attachmentPrivacy
        case error(String)

        /// With the flag on, a temporary error is the newest news and takes the row; a persistent one only when no
        /// disclosure needs it. The privacy check is a closure because asking the attachment privacy gate to show
        /// claims its one display.
        static func underTermsOfService(pageContextErrorsEnabled: Bool,
                                        temporaryError: String?,
                                        persistentError: String? = nil,
                                        showsAttachmentPrivacy: () -> Bool) -> StackedLine? {
            if pageContextErrorsEnabled, let temporaryError { return .error(temporaryError) }
            if showsAttachmentPrivacy() { return .attachmentPrivacy }
            return pageContextErrorsEnabled ? persistentError.map(StackedLine.error) : nil
        }
    }

    /// Whether the card's message is the Terms of Service disclaimer, which an Ask click accepts.
    var isShowingTermsOfService: Bool { shownDisclosure == .termsOfService }

    var isShowingDefaultModelNudge: Bool { shownDisclosure == .defaultModelNudge }

    /// The exposed band a host reserves: one row per message.
    var bandHeight: CGFloat {
        Constants.contentHeight * (isRowStacked ? 2 : 1)
    }

    /// The `>`, so a menu opens against the control the user actually clicked.
    var modelPickerAnchor: NSView { actionButton.pickerAnchor }

    // MARK: - Initialization

    init() {
        super.init(frame: .zero)
        setupView()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    // MARK: - Setup

    private func setupView() {
        actionButton.translatesAutoresizingMaskIntoConstraints = false
        actionButton.onAction = { [weak self] in self?.onAction?() }
        actionButton.onOpenModelPicker = { [weak self] in self?.onOpenModelPicker?() }

        closeButton.target = self
        closeButton.action = #selector(closeButtonClicked)

        addSubview(backgroundView)
        addSubview(tintView)
        addLayoutGuide(contentGuide)
        addSubview(iconImageView)
        addSubview(ringView)
        addSubview(titleLabel)
        disclosureTextView.setAccessibilityIdentifier("AIChatUsageWarningCardView.disclosureTextView")
        addSubview(disclosureTextView)
        addSubview(actionButton)
        addSubview(closeButton)
        addLayoutGuide(stackedContentGuide)
        addSubview(stackedIconImageView)
        stackedDisclosureTextView.setAccessibilityIdentifier("AIChatUsageWarningCardView.stackedDisclosureTextView")
        addSubview(stackedDisclosureTextView)

        let iconLeading = iconImageView.leadingAnchor.constraint(equalTo: leadingAnchor,
                                                                 constant: Constants.horizontalPadding)
        iconLeadingConstraint = iconLeading

        let closeTrailing = closeButton.trailingAnchor.constraint(equalTo: trailingAnchor,
                                                                  constant: -Constants.horizontalPadding)
        closeTrailingConstraint = closeTrailing

        let closeWidth = closeButton.widthAnchor.constraint(equalToConstant: Constants.closeButtonSize)
        closeButtonWidthConstraint = closeWidth

        let actionCloseSpacing = closeButton.leadingAnchor.constraint(equalTo: actionButton.trailingAnchor,
                                                                     constant: Constants.actionCloseSpacing)
        actionCloseSpacingConstraint = actionCloseSpacing

        let contentGuideBottom = contentGuide.bottomAnchor.constraint(equalTo: bottomAnchor)
        contentGuideBottomConstraint = contentGuideBottom

        NSLayoutConstraint.activate([
            backgroundView.topAnchor.constraint(equalTo: topAnchor),
            backgroundView.leadingAnchor.constraint(equalTo: leadingAnchor),
            backgroundView.trailingAnchor.constraint(equalTo: trailingAnchor),
            backgroundView.bottomAnchor.constraint(equalTo: bottomAnchor),

            tintView.topAnchor.constraint(equalTo: backgroundView.topAnchor),
            tintView.leadingAnchor.constraint(equalTo: backgroundView.leadingAnchor),
            tintView.trailingAnchor.constraint(equalTo: backgroundView.trailingAnchor),
            tintView.bottomAnchor.constraint(equalTo: backgroundView.bottomAnchor),

            contentGuide.leadingAnchor.constraint(equalTo: leadingAnchor),
            contentGuide.trailingAnchor.constraint(equalTo: trailingAnchor),
            contentGuideBottom,
            contentGuide.heightAnchor.constraint(equalToConstant: Constants.contentHeight),

            stackedContentGuide.leadingAnchor.constraint(equalTo: leadingAnchor),
            stackedContentGuide.trailingAnchor.constraint(equalTo: trailingAnchor),
            stackedContentGuide.bottomAnchor.constraint(equalTo: bottomAnchor),
            stackedContentGuide.heightAnchor.constraint(equalToConstant: Constants.contentHeight),

            stackedIconImageView.centerXAnchor.constraint(equalTo: iconImageView.centerXAnchor),
            stackedIconImageView.centerYAnchor.constraint(equalTo: stackedContentGuide.centerYAnchor),
            stackedIconImageView.widthAnchor.constraint(equalToConstant: Constants.iconSize),
            stackedIconImageView.heightAnchor.constraint(equalToConstant: Constants.iconSize),

            stackedDisclosureTextView.leadingAnchor.constraint(equalTo: disclosureTextView.leadingAnchor),
            stackedDisclosureTextView.trailingAnchor.constraint(equalTo: disclosureTextView.trailingAnchor),
            stackedDisclosureTextView.topAnchor.constraint(equalTo: stackedContentGuide.topAnchor),
            stackedDisclosureTextView.bottomAnchor.constraint(equalTo: stackedContentGuide.bottomAnchor),

            iconLeading,
            iconImageView.centerYAnchor.constraint(equalTo: contentGuide.centerYAnchor),
            iconImageView.widthAnchor.constraint(equalToConstant: Constants.iconSize),
            iconImageView.heightAnchor.constraint(equalToConstant: Constants.iconSize),

            ringView.leadingAnchor.constraint(equalTo: iconImageView.leadingAnchor),
            ringView.centerYAnchor.constraint(equalTo: iconImageView.centerYAnchor),
            ringView.widthAnchor.constraint(equalToConstant: AIChatUsageWarningRingView.Constants.size),
            ringView.heightAnchor.constraint(equalToConstant: AIChatUsageWarningRingView.Constants.size),

            titleLabel.leadingAnchor.constraint(equalTo: iconImageView.trailingAnchor, constant: Constants.iconTitleSpacing),
            titleLabel.centerYAnchor.constraint(equalTo: contentGuide.centerYAnchor),

            disclosureTextView.leadingAnchor.constraint(equalTo: titleLabel.leadingAnchor),
            disclosureTextView.trailingAnchor.constraint(equalTo: contentGuide.trailingAnchor,
                                                         constant: -Constants.horizontalPadding),
            disclosureTextView.topAnchor.constraint(equalTo: contentGuide.topAnchor),
            disclosureTextView.bottomAnchor.constraint(equalTo: contentGuide.bottomAnchor),

            actionButton.leadingAnchor.constraint(greaterThanOrEqualTo: titleLabel.trailingAnchor,
                                                  constant: Constants.titleActionSpacing),
            actionButton.centerYAnchor.constraint(equalTo: contentGuide.centerYAnchor),

            actionCloseSpacing,
            closeWidth,
            closeButton.centerYAnchor.constraint(equalTo: contentGuide.centerYAnchor),
            closeButton.heightAnchor.constraint(equalToConstant: Constants.closeButtonSize),
            closeTrailing
        ])

        // The headline is what gives when space runs short; the CTA is fixed copy that must not.
        titleLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        actionButton.setContentCompressionResistancePriority(.required, for: .horizontal)

        applyTheme()
    }

    // MARK: - Alignment with the omnibar above

    /// Puts the icon in the same column as one of the omnibar's own controls, so the card reads as
    /// a continuation of it rather than a band with margins of its own.
    func alignIcon(withCenterXOf view: NSView) {
        iconAlignmentConstraint?.isActive = false
        iconLeadingConstraint?.isActive = false

        let constraint = iconImageView.centerXAnchor.constraint(equalTo: view.centerXAnchor)
        iconAlignmentConstraint = constraint
        constraint.isActive = true
    }

    /// Puts the close button in the voice button's column. Mutually exclusive with the card's own
    /// trailing margin, which is what places the CTA on a message that carries no close button.
    func alignCloseButton(withCenterXOf view: NSView) {
        closeAlignmentConstraint?.isActive = false

        let constraint = closeButton.centerXAnchor.constraint(equalTo: view.centerXAnchor)
        closeAlignmentConstraint = constraint
        closeTrailingConstraint?.isActive = closeButton.isHidden
        constraint.isActive = !closeButton.isHidden
    }

    @objc private func closeButtonClicked() {
        onDismiss?()
    }

    // MARK: - Content

    func updateForAttachmentPrivacy() {
        applyGlyph(DesignSystemImages.Glyphs.Size16.info)
        showDisclosure(.attachmentPrivacy, text: Self.attributedAttachmentPrivacyDisclosure())
        applyStackedLine(nil)
    }

    /// Names the button that accepts, which reads "Create" while Create Image is selected. The
    /// attachment notice is required too, so it stacks underneath rather than waiting its turn.
    func updateForTermsOfService(sendButton: DuckAiTermsOfServiceSendButton, stacking line: StackedLine?) {
        applyGlyph(DesignSystemImages.Glyphs.Size16.shieldCheck)
        showDisclosure(.termsOfService, text: Self.attributedTermsOfServiceDisclaimer(sendButton: sendButton))
        applyStackedLine(line)
    }

    func updateForLauncherIntroduction(shortcut: String) {
        applyGlyph(DesignSystemImages.Glyphs.Size16.info)
        let format = UserText.duckAiLauncherIntroductionFormat
            .replacingOccurrences(of: "%1$@", with: shortcut)
            .replacingOccurrences(of: "%2$@", with: "%@")
        showDisclosure(.launcherIntroduction, text: Self.attributedDisclosure(format: format,
                                                                             linkText: UserText.duckAiLauncherIntroductionSettings,
                                                                             url: URL.settings))
        applyStackedLine(nil)
        applyCloseButton(isVisible: true)
    }

    /// A suggestion rather than required reading, so unlike the other disclosures it can be closed.
    func updateForDefaultModelNudge() {
        applyGlyph(DesignSystemImages.Glyphs.Size16.info)
        showDisclosure(.defaultModelNudge, text: Self.attributedDisclosure(format: UserText.aiChatDefaultModelNudgeFormat,
                                                                          linkText: UserText.aiChatDefaultModelNudgeSettingsLink,
                                                                          url: URL.duckAi))
        applyStackedLine(nil)
        applyCloseButton(isVisible: true)
    }

    /// Re-words the disclaimer when Create Image toggles, leaving any notice stacked under it.
    func updateTermsOfServiceSendButton(_ sendButton: DuckAiTermsOfServiceSendButton) {
        guard isShowingTermsOfService else { return }
        showDisclosure(.termsOfService, text: Self.attributedTermsOfServiceDisclaimer(sendButton: sendButton))
    }

    private func applyStackedLine(_ line: StackedLine?) {
        let isStacked = line != nil
        isRowStacked = isStacked
        stackedIconImageView.isHidden = !isStacked
        stackedDisclosureTextView.isHidden = !isStacked
        contentGuideBottomConstraint?.constant = isStacked ? -Constants.contentHeight : 0
        guard let line else {
            stackedError = nil
            return
        }

        let text: NSAttributedString
        let glyph: NSImage
        let tint: DesignSystemColor
        switch line {
        case .attachmentPrivacy:
            stackedError = nil
            glyph = DesignSystemImages.Glyphs.Size16.info
            tint = .iconsPrimary
            text = Self.attributedAttachmentPrivacyDisclosure()
        case .error(let message):
            stackedError = message
            glyph = DesignSystemImages.Glyphs.Size16.alertRecolorable
            tint = .destructivePrimary
            text = NSAttributedString(string: message, attributes: Self.textAttributes(weight: .regular, color: .destructivePrimary))
        }
        stackedIconImageView.image = glyph
        NSAppearance.withAppearance(appearance) {
            stackedIconImageView.contentTintColor = NSColor(designSystemColor: tint)
        }
        stackedDisclosureTextView.textStorage?.setAttributedString(text)
        stackedDisclosureTextView.setAccessibilityLabel(text.string)
    }

    /// Both are required reading, so neither carries a close button.
    private func showDisclosure(_ disclosure: Disclosure, text: NSAttributedString) {
        shownDisclosure = disclosure
        shownError = nil
        titleLabel.isHidden = true
        disclosureTextView.isHidden = false
        disclosureTextView.textStorage?.setAttributedString(text)
        disclosureTextView.setAccessibilityLabel(text.string)

        actionButton.isHidden = true
        actionButton.collapse()

        applyCloseButton(isVisible: false)
    }

    /// Lays the row out for the high-usage model notice: no reset detail and no CTA, since it is
    /// about which model is selected rather than about an allowance running out.
    func update(with notice: DuckAiHighUsageModelNotice) {
        showNotice(UserText.aiChatUsageWarningsHighUsageModel(notice.modelShortName),
                   glyph: DesignSystemImages.Glyphs.Size16.info,
                   glyphTint: .iconsPrimary,
                   textColor: .textPrimary,
                   isDismissible: true)
    }

    /// Lays the row out for `warning`. Whether the card shows at all is the host's call.
    func update(with warning: DuckAiUsageWarning) {
        showTitleLabel()
        applyIcon(for: warning)
        titleLabel.maximumNumberOfLines = 1
        titleLabel.attributedStringValue = Self.attributedTitle(headline: warning.localizedHeadline,
                                                                resetsIn: warning.localizedResetsIn)
        titleLabel.setAccessibilityLabel("\(warning.localizedHeadline). \(warning.localizedResetsIn)")

        let actionTitle = warning.localizedActionTitle
        actionButton.isHidden = actionTitle == nil
        if let actionTitle {
            actionButton.configure(title: actionTitle,
                                   offersModelPicker: warning.offersModelPicker,
                                   showsSwapIcon: warning.actionSwapsModel)
        } else {
            actionButton.collapse()
        }

        applyCloseButton(isVisible: warning.isDismissible)
    }

    /// Stays up until the prompt fits again, so there is nothing to dismiss or act on.
    func updateForPromptOverLimit(excess: Int) {
        updateForError(UserText.aiChatPromptOverLimitError(excess))
    }

    /// Nothing to dismiss or act on: the host clears it once the cause is fixed or its time is up.
    func updateForError(_ text: String) {
        showNotice(text,
                   glyph: DesignSystemImages.Glyphs.Size16.alertRecolorable,
                   glyphTint: .destructivePrimary,
                   textColor: .destructivePrimary,
                   isDismissible: false)
        // Wraps rather than truncates: it is the only explanation of why Send is disabled.
        titleLabel.maximumNumberOfLines = 2
        titleLabel.lineBreakMode = .byWordWrapping
        shownError = text
    }

    /// A sentence with nothing to act on, in regular weight throughout.
    private func showNotice(_ text: String, glyph: NSImage, glyphTint: DesignSystemColor, textColor: DesignSystemColor, isDismissible: Bool) {
        showTitleLabel()
        applyGlyph(glyph, tint: glyphTint)
        titleLabel.maximumNumberOfLines = 1
        titleLabel.attributedStringValue = NSAttributedString(string: text, attributes: Self.textAttributes(weight: .regular, color: textColor))
        titleLabel.setAccessibilityLabel(text)

        actionButton.isHidden = true
        actionButton.collapse()

        applyCloseButton(isVisible: isDismissible)
    }

    /// Collapses the close button's footprint when there is none, which drops the CTA into the
    /// place it would have held — the card's own trailing margin.
    private func applyCloseButton(isVisible: Bool) {
        closeButton.isHidden = !isVisible
        closeButtonWidthConstraint?.constant = isVisible ? Constants.closeButtonSize : 0
        actionCloseSpacingConstraint?.constant = isVisible ? Constants.actionCloseSpacing : 0
        // Only once the host has given it a column to sit in; otherwise the card's own margin is
        // the only rule there is.
        guard let closeAlignmentConstraint else { return }

        // Outgoing one first: these two place the button differently, so both being in the engine
        // at once — even for the rest of this call — is a conflict Auto Layout reports and resolves
        // by breaking whichever it likes, which here was the submit button's width.
        if isVisible {
            closeTrailingConstraint?.isActive = false
            closeAlignmentConstraint.isActive = true
        } else {
            closeAlignmentConstraint.isActive = false
            closeTrailingConstraint?.isActive = true
        }
    }

    func update(with promo: NewTabPageDataModel.OmnibarLauncherPromo) {
        showTitleLabel()
        applyGlyph(DesignSystemImages.Glyphs.Size16.announce)
        titleLabel.maximumNumberOfLines = 1
        let title = NSMutableAttributedString(string: promo.message, attributes: Self.textAttributes(weight: .semibold))
        title.append(NSAttributedString(string: promo.secondaryText ?? "", attributes: Self.textAttributes(weight: .regular)))
        titleLabel.attributedStringValue = title
        titleLabel.setAccessibilityLabel(title.string)

        actionButton.isHidden = promo.ctaLabel == nil
        if let ctaLabel = promo.ctaLabel {
            actionButton.configure(title: ctaLabel, offersModelPicker: false, showsSwapIcon: false)
        } else {
            actionButton.collapse()
        }

        applyCloseButton(isVisible: promo.dismissible == true)
    }

    func update(with notice: AIChatCreateImageModelSwitchNotice) {
        showTitleLabel()
        let title = notice.localizedTitle
        let subtitle = notice.localizedSubtitle

        applyGlyph(DesignSystemImages.Glyphs.Size12.swap)
        titleLabel.maximumNumberOfLines = 2
        titleLabel.attributedStringValue = Self.attributedModelSwitch(title: title, subtitle: subtitle)
        titleLabel.setAccessibilityLabel("\(title). \(subtitle)")

        actionButton.isHidden = true
        actionButton.collapse()

        applyCloseButton(isVisible: true)
    }

    private func applyGlyph(_ image: NSImage, tint: DesignSystemColor = .iconsPrimary) {
        ringView.isHidden = true
        iconImageView.isHidden = false
        lastShownApproachingPercent = nil
        iconImageView.image = image
        NSAppearance.withAppearance(appearance) {
            iconImageView.contentTintColor = NSColor(designSystemColor: tint)
        }
    }

    private func applyIcon(for warning: DuckAiUsageWarning) {
        let isApproaching = warning.message == .approaching
        ringView.isHidden = !isApproaching
        iconImageView.isHidden = isApproaching
        // The notice swaps in the info glyph, so the alert has to be put back.
        iconImageView.image = DesignSystemImages.Glyphs.Size16.alertRecolorable
        iconImageView.contentTintColor = nil

        guard isApproaching else { return }
        // Animated only between two messages, so the ring doesn't wind up from zero every time the
        // panel reopens on the same one.
        let animated = lastShownApproachingPercent != nil && lastShownApproachingPercent != warning.percent
        lastShownApproachingPercent = warning.percent
        ringView.setProgress(Double(warning.percent) / 100, severity: warning.severity, animated: animated)
    }

    private static func attributedTermsOfServiceDisclaimer(sendButton: DuckAiTermsOfServiceSendButton) -> NSAttributedString {
        attributedDisclosure(format: sendButton.disclaimerFormat,
                             linkText: UserText.aiChatTermsOfServiceDisclaimerLink,
                             url: URL.aiChatPrivacyTerms)
    }

    private static func attributedAttachmentPrivacyDisclosure() -> NSAttributedString {
        attributedDisclosure(format: UserText.aiChatAttachmentPrivacyDisclosureFormat,
                             linkText: UserText.aiChatAttachmentPrivacyLearnMore,
                             url: URL.aiChatUploadFilesAndImagesPrivacy)
    }

    private static func attributedDisclosure(format: String, linkText: String, url: URL) -> NSAttributedString {
        var bodyAttributes = textAttributes(weight: .regular)
        bodyAttributes[.cursor] = NSCursor.arrow

        var linkAttributes = bodyAttributes
        linkAttributes[.link] = url
        // Set here, not left to `linkTextAttributes`: the body's arrow is in the text storage and wins.
        linkAttributes[.cursor] = NSCursor.pointingHand

        let link = NSAttributedString(string: linkText, attributes: linkAttributes)
        let result = NSMutableAttributedString(string: format, attributes: bodyAttributes)

        // Substituted rather than appended: where the link sits in the sentence is the translator's.
        guard let placeholder = format.range(of: "%@") else {
            result.append(NSAttributedString(string: " ", attributes: bodyAttributes))
            result.append(link)
            return result
        }
        result.replaceCharacters(in: NSRange(placeholder, in: format), with: link)
        return result
    }

    override func layout() {
        super.layout()
        centreText(in: disclosureTextView)
        centreText(in: stackedDisclosureTextView)
    }

    private func centreText(in textView: NSTextView) {
        guard !textView.isHidden,
              let layoutManager = textView.layoutManager,
              let container = textView.textContainer else { return }

        layoutManager.ensureLayout(for: container)
        let textHeight = layoutManager.usedRect(for: container).height
        let inset = max(0, (textView.bounds.height - textHeight) / 2)
        // Setting the inset lays out again, so stop once it is centred.
        guard abs(textView.textContainerInset.height - inset) > Constants.disclosureInsetTolerance else { return }

        textView.textContainerInset = NSSize(width: 0, height: inset)
    }

    private func showTitleLabel() {
        shownDisclosure = nil
        shownError = nil
        titleLabel.lineBreakMode = .byTruncatingTail
        applyStackedLine(nil)
        disclosureTextView.isHidden = true
        titleLabel.isHidden = false
    }

    private static func attributedTitle(headline: String, resetsIn: String) -> NSAttributedString {
        let result = NSMutableAttributedString(string: headline, attributes: textAttributes(weight: .semibold))
        result.append(NSAttributedString(string: " ", attributes: textAttributes(weight: .regular)))
        result.append(NSAttributedString(string: "·", attributes: textAttributes(weight: .bold)))
        result.append(NSAttributedString(string: " \(resetsIn)", attributes: textAttributes(weight: .regular)))
        return result
    }

    private static func attributedModelSwitch(title: String, subtitle: String) -> NSAttributedString {
        let textColor = NSColor(designSystemColor: .textPrimary)
        let result = NSMutableAttributedString(
            string: title,
            attributes: [.font: NSFont.systemFont(ofSize: Constants.fontSize, weight: .semibold),
                         .foregroundColor: textColor]
        )
        result.append(NSAttributedString(
            string: "\n\(subtitle)",
            attributes: [.font: NSFont.systemFont(ofSize: 11, weight: .regular),
                         .foregroundColor: textColor]
        ))
        return result
    }

    /// No forced line height: it is a single line, and squeezing the line box to the font's own size
    /// leaves the glyphs sitting off-centre in the band.
    private static func textAttributes(weight: NSFont.Weight, color: DesignSystemColor = .textPrimary) -> [NSAttributedString.Key: Any] {
        [.font: NSFont.systemFont(ofSize: Constants.fontSize, weight: weight),
         .foregroundColor: NSColor(designSystemColor: color)]
    }

    // MARK: - Appearance

    /// Borderless by design: a stroke along the top edge would draw a line across the seam.
    private func applyTheme() {
        NSAppearance.withAppearance(appearance) {
            tintView.backgroundColor = NSColor(designSystemColor: .surfacePrimary)
                .withAlphaComponent(Constants.tintAlpha)
            ringView.trackColor = NSColor(designSystemColor: .surfaceDecorationPrimary)
        }
        if let shownError {
            updateForError(shownError)
        }
        if let stackedError {
            applyStackedLine(.error(stackedError))
        }
        // Re-assert last, or an appearance change repaints a fill the style had hidden.
        apply(backgroundStyle)
    }

    /// Matched to the panel's, so the silhouettes agree where the card emerges.
    func applyPanelCornerRadius(_ radius: CGFloat) {
        backgroundView.layer?.cornerRadius = radius
        tintView.cornerRadius = radius
    }

    func applyThemeStyle() {
        applyTheme()
        actionButton.refreshAppearance()
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        applyTheme()
    }
}

// MARK: - Action button

/// The card's CTA: a pill with the primary action, optionally a divider and the `>` model picker.
///
/// Two hit regions because the view model exposes them separately — the label applies the suggested
/// model, the chevron opens the picker. Both are invisible `NSButton`s over the pill.
final class AIChatUsageWarningActionButton: NSView {

    private enum Constants {
        static let height: CGFloat = 28
        static let cornerRadius: CGFloat = 8
        static let horizontalPadding: CGFloat = 12
        /// "Label - Small", matching the message beside it.
        static let fontSize: CGFloat = 11
        static let kerning: CGFloat = 0.06
        static let iconSize: CGFloat = 12
        static let iconTitleSpacing: CGFloat = 6
        static let chevronSize: CGFloat = 16
        static let chevronRegionWidth: CGFloat = 26
        static let dividerWidth: CGFloat = 1
        static let dividerVerticalInset: CGFloat = 6
    }

    private let backgroundLayer = CALayer()

    /// Held as plain text: the label renders it attributed, so the styling has one owner.
    private var title = ""

    private let titleLabel: NSTextField = {
        let label = NSTextField(labelWithString: "")
        label.translatesAutoresizingMaskIntoConstraints = false
        label.lineBreakMode = .byTruncatingTail
        label.setContentCompressionResistancePriority(.required, for: .horizontal)
        return label
    }()

    private let dividerView: ColorView = {
        let view = ColorView(frame: .zero)
        view.translatesAutoresizingMaskIntoConstraints = false
        return view
    }()

    private let iconImageView: NSImageView = {
        let imageView = NSImageView()
        imageView.translatesAutoresizingMaskIntoConstraints = false
        imageView.imageScaling = .scaleProportionallyDown
        imageView.image = DesignSystemImages.Glyphs.Size12.swap
        return imageView
    }()

    private let chevronImageView: NSImageView = {
        let imageView = NSImageView()
        imageView.translatesAutoresizingMaskIntoConstraints = false
        imageView.imageScaling = .scaleProportionallyDown
        imageView.image = DesignSystemImages.Glyphs.Size16.chevronDownMedium
        return imageView
    }()

    private let primaryHitButton = AIChatUsageWarningActionButton.makeHitButton()
    private let pickerHitButton = AIChatUsageWarningActionButton.makeHitButton()

    private var dividerWidthConstraint: NSLayoutConstraint?
    private var pickerRegionWidthConstraint: NSLayoutConstraint?
    private var leadingPaddingConstraint: NSLayoutConstraint?
    private var dividerLeadingConstraint: NSLayoutConstraint?
    private var iconWidthConstraint: NSLayoutConstraint?
    private var iconTitleSpacingConstraint: NSLayoutConstraint?

    var onAction: (() -> Void)?
    var onOpenModelPicker: (() -> Void)?

    /// What a menu popped from the `>` positions itself against.
    var pickerAnchor: NSView { pickerHitButton }

    private var offersModelPicker = false
    private var showsSwapIcon = false
    private var isCollapsed = false

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        setupView()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    private static func makeHitButton() -> PointingHandButton {
        let button = PointingHandButton()
        button.translatesAutoresizingMaskIntoConstraints = false
        button.isBordered = false
        button.title = ""
        button.isTransparent = true
        return button
    }

    private func setupView() {
        wantsLayer = true
        backgroundLayer.cornerRadius = Constants.cornerRadius
        layer?.insertSublayer(backgroundLayer, at: 0)

        primaryHitButton.target = self
        primaryHitButton.action = #selector(primaryClicked)
        pickerHitButton.target = self
        pickerHitButton.action = #selector(pickerClicked)
        pickerHitButton.setAccessibilityLabel(UserText.aiChatUsageWarningsModelPickerAccessibilityLabel)

        addSubview(iconImageView)
        addSubview(titleLabel)
        addSubview(dividerView)
        addSubview(chevronImageView)
        addSubview(primaryHitButton)
        addSubview(pickerHitButton)

        let dividerWidth = dividerView.widthAnchor.constraint(equalToConstant: Constants.dividerWidth)
        dividerWidthConstraint = dividerWidth
        let pickerRegionWidth = pickerHitButton.widthAnchor.constraint(equalToConstant: Constants.chevronRegionWidth)
        pickerRegionWidthConstraint = pickerRegionWidth
        // With no icon both its width and the spacing collapse, leaving the label where it was.
        let leadingPadding = iconImageView.leadingAnchor.constraint(equalTo: leadingAnchor,
                                                                    constant: Constants.horizontalPadding)
        leadingPaddingConstraint = leadingPadding
        let iconWidth = iconImageView.widthAnchor.constraint(equalToConstant: Constants.iconSize)
        iconWidthConstraint = iconWidth
        let iconTitleSpacing = titleLabel.leadingAnchor.constraint(equalTo: iconImageView.trailingAnchor,
                                                                  constant: Constants.iconTitleSpacing)
        iconTitleSpacingConstraint = iconTitleSpacing
        let dividerLeading = dividerView.leadingAnchor.constraint(equalTo: titleLabel.trailingAnchor,
                                                                 constant: Constants.horizontalPadding)
        dividerLeadingConstraint = dividerLeading

        NSLayoutConstraint.activate([
            heightAnchor.constraint(equalToConstant: Constants.height),

            leadingPadding,
            iconWidth,
            iconImageView.heightAnchor.constraint(equalToConstant: Constants.iconSize),
            iconImageView.centerYAnchor.constraint(equalTo: centerYAnchor),

            iconTitleSpacing,
            titleLabel.centerYAnchor.constraint(equalTo: centerYAnchor),

            dividerLeading,
            dividerWidth,
            dividerView.topAnchor.constraint(equalTo: topAnchor, constant: Constants.dividerVerticalInset),
            dividerView.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -Constants.dividerVerticalInset),

            chevronImageView.centerXAnchor.constraint(equalTo: pickerHitButton.centerXAnchor),
            chevronImageView.centerYAnchor.constraint(equalTo: centerYAnchor),
            chevronImageView.widthAnchor.constraint(equalToConstant: Constants.chevronSize),
            chevronImageView.heightAnchor.constraint(equalToConstant: Constants.chevronSize),

            primaryHitButton.topAnchor.constraint(equalTo: topAnchor),
            primaryHitButton.bottomAnchor.constraint(equalTo: bottomAnchor),
            primaryHitButton.leadingAnchor.constraint(equalTo: leadingAnchor),
            primaryHitButton.trailingAnchor.constraint(equalTo: dividerView.leadingAnchor),

            pickerHitButton.topAnchor.constraint(equalTo: topAnchor),
            pickerHitButton.bottomAnchor.constraint(equalTo: bottomAnchor),
            pickerHitButton.leadingAnchor.constraint(equalTo: dividerView.trailingAnchor),
            pickerHitButton.trailingAnchor.constraint(equalTo: trailingAnchor),
            pickerRegionWidth
        ])

        refreshAppearance()
        updateTrackingAreas()
    }

    private func applyTitleStyling() {
        titleLabel.attributedStringValue = NSAttributedString(
            string: title,
            attributes: [.font: NSFont.systemFont(ofSize: Constants.fontSize, weight: .regular),
                         .foregroundColor: NSColor(designSystemColor: .textPrimary),
                         .kern: Constants.kerning]
        )
    }

    /// `offersModelPicker` false collapses the divider and `>`, leaving a plain pill.
    func configure(title: String, offersModelPicker: Bool, showsSwapIcon: Bool) {
        self.title = title
        applyTitleStyling()
        self.offersModelPicker = offersModelPicker
        self.showsSwapIcon = showsSwapIcon
        isCollapsed = false
        leadingPaddingConstraint?.constant = Constants.horizontalPadding
        dividerLeadingConstraint?.constant = Constants.horizontalPadding

        iconImageView.isHidden = !showsSwapIcon
        iconWidthConstraint?.constant = showsSwapIcon ? Constants.iconSize : 0
        iconTitleSpacingConstraint?.constant = showsSwapIcon ? Constants.iconTitleSpacing : 0

        dividerView.isHidden = !offersModelPicker
        chevronImageView.isHidden = !offersModelPicker
        pickerHitButton.isHidden = !offersModelPicker
        dividerWidthConstraint?.constant = offersModelPicker ? Constants.dividerWidth : 0
        pickerRegionWidthConstraint?.constant = offersModelPicker ? Constants.chevronRegionWidth : 0

        invalidateIntrinsicContentSize()
    }

    /// Collapses to no width, so a message with no CTA leaves no gap at the trailing edge. The
    /// paddings have to go too, or the label's own chain still reserves them.
    func collapse() {
        isCollapsed = true
        showsSwapIcon = false
        title = ""
        applyTitleStyling()
        iconImageView.isHidden = true
        iconWidthConstraint?.constant = 0
        iconTitleSpacingConstraint?.constant = 0
        leadingPaddingConstraint?.constant = 0
        dividerLeadingConstraint?.constant = 0
        dividerWidthConstraint?.constant = 0
        pickerRegionWidthConstraint?.constant = 0
        invalidateIntrinsicContentSize()
    }

    /// Padding, label, then the same padding plus the divider and chevron when a picker is offered.
    override var intrinsicContentSize: NSSize {
        guard !isCollapsed else { return NSSize(width: 0, height: Constants.height) }

        var width = Constants.horizontalPadding + titleLabel.intrinsicContentSize.width + Constants.horizontalPadding
        if showsSwapIcon {
            width += Constants.iconSize + Constants.iconTitleSpacing
        }
        if offersModelPicker {
            width += Constants.dividerWidth + Constants.chevronRegionWidth
        }
        return NSSize(width: width, height: Constants.height)
    }

    @objc private func primaryClicked() {
        onAction?()
    }

    @objc private func pickerClicked() {
        onOpenModelPicker?()
    }

    // MARK: - Appearance

    private var isHovered = false {
        didSet { refreshAppearance() }
    }

    func refreshAppearance() {
        let fill = isHovered
            ? NSColor(designSystemColor: .controlsFillSecondary)
            : NSColor(designSystemColor: .controlsFillPrimary)

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        effectiveAppearance.performAsCurrentDrawingAppearance {
            backgroundLayer.backgroundColor = fill.cgColor
            dividerView.backgroundColor = NSColor(designSystemColor: .surfaceDecorationPrimary)
            applyTitleStyling()
            iconImageView.contentTintColor = NSColor(designSystemColor: .textPrimary)
            chevronImageView.contentTintColor = NSColor(designSystemColor: .textPrimary)
        }
        CATransaction.commit()
    }

    override func layout() {
        super.layout()
        backgroundLayer.frame = bounds
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        refreshAppearance()
    }

    // MARK: - Hover tracking

    private var trackingArea: NSTrackingArea?

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let existing = trackingArea {
            removeTrackingArea(existing)
        }
        let area = NSTrackingArea(rect: .zero,
                                  options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect],
                                  owner: self,
                                  userInfo: nil)
        addTrackingArea(area)
        trackingArea = area
    }

    override func mouseEntered(with event: NSEvent) {
        isHovered = true
    }

    override func mouseExited(with event: NSEvent) {
        isHovered = false
    }
}

// MARK: - Inline link

extension AIChatUsageWarningCardView: NSTextViewDelegate {

    func textView(_ textView: NSTextView, clickedOnLink link: Any, at charIndex: Int) -> Bool {
        if textView !== stackedDisclosureTextView, isShowingTermsOfService {
            onTermsOfServiceLink?()
        } else if textView !== stackedDisclosureTextView, shownDisclosure == .launcherIntroduction {
            onOpenSettings?()
        } else if textView !== stackedDisclosureTextView, shownDisclosure == .defaultModelNudge {
            onOpenDefaultModelSettings?()
        } else {
            onLearnMore?()
        }
        return true
    }
}
