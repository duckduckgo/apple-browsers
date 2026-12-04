//
//  AIChatAttachmentPillView.swift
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

/// A tab, image, file or pasted-text attachment as one rounded pill: leading icon, one-line title and a trailing remove button.
final class AIChatAttachmentPillView: NSView {

    private enum Constants {
        static let width: CGFloat = 174
        static let minimumWidth: CGFloat = 96
        static let height: CGFloat = 40
        static let horizontalPadding: CGFloat = 12
        static let iconSize: CGFloat = 16
        static let spacing: CGFloat = 4
        static let removeButtonSize: CGFloat = 16
        static let imageRemoveButtonInset: CGFloat = 10

        static let removeButtonBackgroundColorName = "AIChatRemoveButtonBackgroundColor"
        static let removeButtonIconColorName = "AIChatRemoveButtonIconColor"
    }

    static let totalHeight: CGFloat = Constants.height

    /// Below this a carousel scrolls instead of shrinking its pills further.
    static let minimumWidth: CGFloat = Constants.minimumWidth

    /// Just above fitting-size compression, so a carousel narrows its pills before it widens anything around it.
    static let shrinkPriority = NSLayoutConstraint.Priority(NSLayoutConstraint.Priority.fittingSizeCompression.rawValue + 10)

    /// Below `shrinkPriority`, so a count line wider than the title keeps its width while the pill has room.
    private static let textHuggingPriority = NSLayoutConstraint.Priority(shrinkPriority.rawValue - 5)

    var onRemove: (() -> Void)?

    /// Set on pasted-text pills only: a click on the pill, or its VoiceOver press, opens the editor.
    var onEdit: (() -> Void)?

    private let imageLayer = CALayer()
    private var removeButtonTrailingConstraint: NSLayoutConstraint?

    private let iconView: NSImageView = {
        let imageView = NSImageView()
        imageView.translatesAutoresizingMaskIntoConstraints = false
        imageView.imageScaling = .scaleProportionallyUpOrDown
        return imageView
    }()

    private let titleLabel: NSTextField = {
        let label = NSTextField(labelWithString: "")
        label.lineBreakMode = .byTruncatingTail
        label.maximumNumberOfLines = 1
        label.usesSingleLineMode = true
        label.font = .systemFont(ofSize: 13)
        label.setContentCompressionResistancePriority(AIChatAttachmentPillView.shrinkPriority, for: .horizontal)
        label.setContentHuggingPriority(AIChatAttachmentPillView.textHuggingPriority, for: .horizontal)
        return label
    }()

    private let characterCountLabel: NSTextField = {
        let label = NSTextField(labelWithString: "")
        label.lineBreakMode = .byTruncatingTail
        label.maximumNumberOfLines = 1
        label.font = .systemFont(ofSize: 11)
        label.isHidden = true
        label.setContentCompressionResistancePriority(AIChatAttachmentPillView.shrinkPriority, for: .horizontal)
        label.setContentHuggingPriority(AIChatAttachmentPillView.textHuggingPriority, for: .horizontal)
        return label
    }()

    /// Title over the count, centred as one block so the title stays centred while the count is hidden.
    private lazy var textStackView: NSStackView = {
        let stack = NSStackView(views: [titleLabel, characterCountLabel])
        stack.translatesAutoresizingMaskIntoConstraints = false
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 0
        stack.detachesHiddenViews = true
        stack.setContentCompressionResistancePriority(AIChatAttachmentPillView.shrinkPriority, for: .horizontal)
        stack.setHuggingPriority(AIChatAttachmentPillView.textHuggingPriority, for: .horizontal)
        return stack
    }()

    /// A pasted text's own length; `nil` on tab and file pills, which never show a count.
    private var characterCount: Int?
    private var baseAccessibilityLabel: String?

    /// Shows a pasted text's own length while the prompt is over its limit.
    var showsCharacterCount = false {
        didSet {
            guard showsCharacterCount != oldValue else { return }
            applyCharacterCount()
        }
    }

    private let removeButton: PointingHandButton = {
        let button = PointingHandButton()
        button.translatesAutoresizingMaskIntoConstraints = false
        button.bezelStyle = .shadowlessSquare
        button.isBordered = false
        button.title = ""
        button.image = DesignSystemImages.Glyphs.Size12.closeSmall
        button.imageScaling = .scaleNone
        button.wantsLayer = true
        button.layer?.cornerRadius = Constants.removeButtonSize / 2
        button.layer?.masksToBounds = true
        button.setAccessibilityRole(.button)
        button.toolTip = UserText.aiChatRemoveAttachmentButtonTooltip
        button.setAccessibilityLabel(UserText.aiChatRemoveAttachmentButtonAccessibility)
        return button
    }()

    convenience init(tab: AIChatTabAttachment) {
        self.init()
        update(with: tab)
    }

    /// The photo fills the whole pill, cropped; the remove button sits over it on a solid circle.
    convenience init(image attachment: AIChatImageAttachment) {
        self.init()
        iconView.isHidden = true
        titleLabel.isHidden = true
        layer?.masksToBounds = true
        layer?.cornerCurve = .continuous
        imageLayer.contentsGravity = .resizeAspectFill
        imageLayer.masksToBounds = true
        layer?.insertSublayer(imageLayer, at: 0)
        update(with: attachment.image)
        removeButtonTrailingConstraint?.constant = -Constants.imageRemoveButtonInset
        setAccessibilityLabel(attachment.fileName)
    }

    convenience init(file: AIChatFileAttachment) {
        self.init()
        // No 16-point PDF icon in the design system; the 24-point one is a vector and scales down cleanly.
        iconView.image = file.mimeType.lowercased().contains("pdf") ? DesignSystemImages.Color.Size24.filePDF : DesignSystemImages.Color.Size16.document
        titleLabel.stringValue = file.fileName
        toolTip = file.fileName
        setAccessibilityLabel(String(format: UserText.aiChatFileAttachmentAccessibilityFormat, file.fileName))
    }

    convenience init(pastedText: AIChatPastedText) {
        self.init()
        iconView.image = DesignSystemImages.Color.Size16.survey
        titleLabel.stringValue = UserText.aiChatPastedTextAttachmentTitle
        toolTip = UserText.aiChatPastedTextAttachmentTooltip
        removeButton.toolTip = UserText.aiChatRemovePastedTextButton
        removeButton.setAccessibilityLabel(UserText.aiChatRemovePastedTextButton)
        update(with: pastedText)
    }

    private init() {
        super.init(frame: .zero)

        translatesAutoresizingMaskIntoConstraints = false
        wantsLayer = true
        layer?.cornerRadius = Constants.height / 2
        setAccessibilityElement(true)
        setAccessibilityRole(.group) // not a button: the remove button stays reachable as a child

        addSubview(iconView)
        addSubview(textStackView)
        addSubview(removeButton)
        removeButton.target = self
        removeButton.action = #selector(removeButtonClicked)

        let removeTrailing = removeButton.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -Constants.horizontalPadding)
        removeButtonTrailingConstraint = removeTrailing

        NSLayoutConstraint.activate([
            removeTrailing,
            widthAnchor.constraint(lessThanOrEqualToConstant: Constants.width),
            widthAnchor.constraint(greaterThanOrEqualToConstant: Constants.minimumWidth),
            widthAnchor.constraint(equalToConstant: Constants.width).priority(Self.shrinkPriority),
            heightAnchor.constraint(equalToConstant: Constants.height),

            iconView.leadingAnchor.constraint(equalTo: leadingAnchor, constant: Constants.horizontalPadding),
            iconView.centerYAnchor.constraint(equalTo: centerYAnchor),
            iconView.widthAnchor.constraint(equalToConstant: Constants.iconSize),
            iconView.heightAnchor.constraint(equalToConstant: Constants.iconSize),

            textStackView.leadingAnchor.constraint(equalTo: iconView.trailingAnchor, constant: Constants.spacing),
            textStackView.centerYAnchor.constraint(equalTo: centerYAnchor),
            textStackView.trailingAnchor.constraint(lessThanOrEqualTo: removeButton.leadingAnchor, constant: -Constants.spacing),

            removeButton.centerYAnchor.constraint(equalTo: centerYAnchor),
            removeButton.widthAnchor.constraint(equalToConstant: Constants.removeButtonSize),
            removeButton.heightAnchor.constraint(equalToConstant: Constants.removeButtonSize),
        ])

        updateAppearance()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    /// Swaps in the resized image that replaces a placeholder with the same id.
    func update(with image: NSImage) {
        imageLayer.contents = image.cgImage(forProposedRect: nil, context: nil, hints: nil)
        imageLayer.contentsScale = NSScreen.main?.backingScaleFactor ?? 2.0
    }

    /// Re-renders a reused pill whose tab navigated, or whose title / favicon just landed.
    func update(with tab: AIChatTabAttachment) {
        let displayTitle = tab.title.isEmpty ? tab.url.host ?? tab.url.absoluteString : tab.title
        iconView.image = tab.favicon ?? DesignSystemImages.Glyphs.Size16.globe
        titleLabel.stringValue = displayTitle
        toolTip = displayTitle
        setAccessibilityLabel(displayTitle)
    }

    /// An edited paste keeps its pill, and so its place among the siblings VoiceOver walks.
    func update(with pastedText: AIChatPastedText) {
        characterCount = pastedText.length
        characterCountLabel.stringValue = UserText.aiChatCharacterCount(pastedText.length)
        let snippet = pastedText.title
        titleLabel.stringValue = snippet.isEmpty ? UserText.aiChatPastedTextAttachmentTitle : "\"" + String(snippet.prefix(40))
        toolTip = snippet.isEmpty ? UserText.aiChatPastedTextAttachmentTooltip : String(pastedText.content.prefix(200))
        baseAccessibilityLabel = pastedText.spokenAccessibilityLabel
        applyCharacterCount()
    }

    private func applyCharacterCount() {
        guard let characterCount, let baseAccessibilityLabel else { return }
        characterCountLabel.isHidden = !showsCharacterCount
        setAccessibilityLabel(showsCharacterCount
                              ? "\(baseAccessibilityLabel), \(UserText.aiChatCharacterCount(characterCount))"
                              : baseAccessibilityLabel)
    }

    override func layout() {
        super.layout()
        imageLayer.frame = bounds
    }

    @objc private func removeButtonClicked() {
        onRemove?()
    }

    override func mouseDown(with event: NSEvent) {
        guard let onEdit else { return super.mouseDown(with: event) }
        // In a draggable prompt bar a press may be a window drag, so open the editor only on a click.
        guard let window, window.isMovableByWindowBackground else { return onEdit() }
        window.dragOrClick { onEdit() }
    }

    override func accessibilityPerformPress() -> Bool {
        guard let onEdit else { return false }
        onEdit()
        return true
    }

    // MARK: - Cursor management
    //
    // Same as the cards: an arrow over the pill so the omnibar text view's I-beam doesn't bleed
    // through, and a pointing hand over the remove button.

    private var trackingArea: NSTrackingArea?

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let trackingArea {
            removeTrackingArea(trackingArea)
        }
        let area = NSTrackingArea(rect: .zero,
                                  options: [.mouseEnteredAndExited, .mouseMoved, .activeInKeyWindow, .inVisibleRect],
                                  owner: self,
                                  userInfo: nil)
        addTrackingArea(area)
        trackingArea = area
    }

    override func mouseEntered(with event: NSEvent) {
        setCursorIfNotOverRemoveButton(event: event)
    }

    override func mouseMoved(with event: NSEvent) {
        setCursorIfNotOverRemoveButton(event: event)
    }

    private func setCursorIfNotOverRemoveButton(event: NSEvent) {
        guard !removeButton.frame.contains(convert(event.locationInWindow, from: nil)) else { return }
        NSCursor.arrow.set()
    }

    override func resetCursorRects() {
        addCursorRect(bounds, cursor: .arrow)
        addCursorRect(removeButton.frame, cursor: .pointingHand)
    }

    // MARK: - Appearance

    func updateAppearance() {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            layer?.backgroundColor = NSColor(designSystemColor: .controlsFillPrimary).cgColor
            titleLabel.textColor = NSColor(designSystemColor: .textPrimary)
            characterCountLabel.textColor = NSColor(designSystemColor: .destructivePrimary)
            removeButton.layer?.backgroundColor = (NSColor(named: Constants.removeButtonBackgroundColorName) ?? .white).cgColor
            removeButton.contentTintColor = NSColor(named: Constants.removeButtonIconColorName) ?? .black
        }
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateAppearance()
    }
}

extension AIChatPastedText {

    /// A single-line paste can be thousands of characters; VoiceOver should not read it all.
    var spokenAccessibilityLabel: String {
        String(format: UserText.aiChatPastedTextAttachmentAccessibilityFormat, String(title.prefix(100)))
    }
}
