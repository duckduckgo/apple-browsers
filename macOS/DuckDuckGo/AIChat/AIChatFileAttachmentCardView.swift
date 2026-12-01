//
//  AIChatFileAttachmentCardView.swift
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

/// A file (PDF etc.) or pasted-text card for the duck.ai omnibar carousel, sharing `AIChatTabAttachmentCardView`'s geometry so mixed rows line up.
final class AIChatFileAttachmentCardView: NSView {

    private enum Constants {
        static let cardWidth: CGFloat = 180
        static let cardHeight: CGFloat = 56
        static let cornerRadius: CGFloat = 8
        static let leadingPadding: CGFloat = 10
        static let trailingPadding: CGFloat = 14
        static let thumbnailSize: CGFloat = 36
        static let spacingAfterThumbnail: CGFloat = 10
        static let removeButtonSize: CGFloat = 20
        static let removeButtonOverflow: CGFloat = 6
        static let removeButtonInset: CGFloat = 4
        static let shadowRadius: CGFloat = 3
        static let shadowOpacity: Float = 0.15
        static let shadowOffset = CGSize(width: 0, height: -1)

        static let removeButtonBackgroundColorName = "AIChatRemoveButtonBackgroundColor"
        static let removeButtonIconColorName = "AIChatRemoveButtonIconColor"
    }

    /// Total height of the view including the remove button's vertical overflow — kept identical
    /// to `AIChatTabAttachmentCardView.totalHeight` so files / images / tabs share the same row
    /// baseline in the carousel.
    static let totalHeight: CGFloat = Constants.cardHeight + Constants.removeButtonOverflow

    let attachmentId: UUID
    var onRemove: ((UUID) -> Void)?

    private let cardView: NSView = {
        let view = NSView()
        view.translatesAutoresizingMaskIntoConstraints = false
        view.wantsLayer = true
        view.layer?.cornerRadius = Constants.cornerRadius
        view.layer?.masksToBounds = true
        return view
    }()

    private let shadowBackingView: NSView = {
        let view = NSView()
        view.translatesAutoresizingMaskIntoConstraints = false
        view.wantsLayer = true
        view.shadow = NSShadow()
        view.layer?.cornerRadius = Constants.cornerRadius
        view.layer?.shadowColor = NSColor.black.cgColor
        view.layer?.shadowRadius = Constants.shadowRadius
        view.layer?.shadowOpacity = Constants.shadowOpacity
        view.layer?.shadowOffset = Constants.shadowOffset
        view.layer?.masksToBounds = false
        return view
    }()

    private let thumbnailView: AIChatAttachmentThumbnailTileView

    private let titleLabel: NSTextField = {
        let label = NSTextField(labelWithString: "")
        label.translatesAutoresizingMaskIntoConstraints = false
        label.lineBreakMode = .byTruncatingTail
        label.maximumNumberOfLines = 1
        label.usesSingleLineMode = true
        label.font = .systemFont(ofSize: 14, weight: .semibold)
        return label
    }()

    private let characterCountLabel: NSTextField = {
        let label = NSTextField(labelWithString: "")
        label.lineBreakMode = .byTruncatingTail
        label.maximumNumberOfLines = 1
        label.font = .systemFont(ofSize: 11)
        label.isHidden = true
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
        return stack
    }()

    /// A pasted text's own length; `nil` for files, which never show a count.
    private var characterCount: Int?
    private var baseAccessibilityLabel: String

    /// Shows a pasted text's own length while the prompt is over its limit.
    var showsCharacterCount = false {
        didSet {
            guard let characterCount, showsCharacterCount != oldValue else { return }
            characterCountLabel.isHidden = !showsCharacterCount
            setAccessibilityLabel(showsCharacterCount
                                  ? "\(baseAccessibilityLabel), \(UserText.aiChatCharacterCount(characterCount))"
                                  : baseAccessibilityLabel)
        }
    }

    private let removeButton: PointingHandButton = {
        let button = PointingHandButton()
        button.translatesAutoresizingMaskIntoConstraints = false
        button.bezelStyle = .shadowlessSquare
        button.isBordered = false
        button.title = ""
        button.imageScaling = .scaleProportionallyDown
        button.setAccessibilityRole(.button)
        button.setAccessibilityLabel(UserText.aiChatRemoveAttachmentButtonAccessibility)
        return button
    }()

    convenience init(attachment: AIChatFileAttachment) {
        let filePreviewView = AIChatFilePagePreviewView()
        filePreviewView.kindLabel = Self.kindLabel(for: attachment.mimeType)
        self.init(attachmentId: attachment.id,
                  thumbnailView: filePreviewView,
                  title: attachment.fileName,
                  toolTip: attachment.fileName, // the label truncates; the tooltip carries the full name
                  accessibilityLabel: String(format: UserText.aiChatFileAttachmentAccessibilityFormat, attachment.fileName),
                  characterCount: nil)
    }

    /// A single-line paste can be thousands of characters; VoiceOver should not read it all.
    private static let spokenTitleLimit = 100

    convenience init(pastedText: AIChatPastedText) {
        self.init(attachmentId: pastedText.id,
                  thumbnailView: AIChatPastedTextThumbnailView(),
                  title: UserText.aiChatPastedTextAttachmentTitle,
                  toolTip: UserText.aiChatPastedTextAttachmentTooltip,
                  accessibilityLabel: String(format: UserText.aiChatPastedTextAttachmentAccessibilityFormat, String(pastedText.title.prefix(Self.spokenTitleLimit))),
                  characterCount: pastedText.length)
        removeButton.toolTip = UserText.aiChatRemovePastedTextButton
        removeButton.setAccessibilityLabel(UserText.aiChatRemovePastedTextButton)
    }

    /// An edited paste keeps its card, and so its place among the siblings VoiceOver walks.
    func update(with pastedText: AIChatPastedText) {
        characterCount = pastedText.length
        baseAccessibilityLabel = String(format: UserText.aiChatPastedTextAttachmentAccessibilityFormat, String(pastedText.title.prefix(Self.spokenTitleLimit)))
        characterCountLabel.stringValue = UserText.aiChatCharacterCount(pastedText.length)
        setAccessibilityLabel(showsCharacterCount
                              ? "\(baseAccessibilityLabel), \(UserText.aiChatCharacterCount(pastedText.length))"
                              : baseAccessibilityLabel)
    }

    private init(attachmentId: UUID, thumbnailView: AIChatAttachmentThumbnailTileView, title: String, toolTip: String, accessibilityLabel: String,
                 characterCount: Int?) {
        self.attachmentId = attachmentId
        self.thumbnailView = thumbnailView
        self.characterCount = characterCount
        self.baseAccessibilityLabel = accessibilityLabel
        super.init(frame: .zero)

        translatesAutoresizingMaskIntoConstraints = false
        addSubview(shadowBackingView)
        addSubview(cardView)
        cardView.addSubview(thumbnailView)
        cardView.addSubview(textStackView)
        addSubview(removeButton) // outside the card so its overflow can clip past the corner.

        titleLabel.stringValue = title
        if let characterCount {
            characterCountLabel.stringValue = UserText.aiChatCharacterCount(characterCount)
        }
        self.toolTip = toolTip
        setAccessibilityElement(true)
        setAccessibilityRole(.group) // not a button: the remove button stays reachable as a child
        setAccessibilityLabel(accessibilityLabel)

        removeButton.image = DesignSystemImages.Glyphs.Size16.clearSolid
        removeButton.imageScaling = .scaleNone
        removeButton.toolTip = UserText.aiChatRemoveAttachmentButtonTooltip
        removeButton.wantsLayer = true
        removeButton.layer?.cornerRadius = Constants.removeButtonSize / 2
        removeButton.layer?.borderWidth = 1
        removeButton.layer?.masksToBounds = true
        removeButton.target = self
        removeButton.action = #selector(removeButtonClicked)

        NSLayoutConstraint.activate([
            cardView.leadingAnchor.constraint(equalTo: leadingAnchor),
            cardView.bottomAnchor.constraint(equalTo: bottomAnchor),
            cardView.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -Constants.removeButtonOverflow),
            cardView.widthAnchor.constraint(equalToConstant: Constants.cardWidth),
            cardView.heightAnchor.constraint(equalToConstant: Constants.cardHeight),

            shadowBackingView.leadingAnchor.constraint(equalTo: cardView.leadingAnchor),
            shadowBackingView.trailingAnchor.constraint(equalTo: cardView.trailingAnchor),
            shadowBackingView.topAnchor.constraint(equalTo: cardView.topAnchor),
            shadowBackingView.bottomAnchor.constraint(equalTo: cardView.bottomAnchor),

            thumbnailView.leadingAnchor.constraint(equalTo: cardView.leadingAnchor, constant: Constants.leadingPadding),
            thumbnailView.centerYAnchor.constraint(equalTo: cardView.centerYAnchor),
            thumbnailView.widthAnchor.constraint(equalToConstant: Constants.thumbnailSize),
            thumbnailView.heightAnchor.constraint(equalToConstant: Constants.thumbnailSize),

            textStackView.leadingAnchor.constraint(equalTo: thumbnailView.trailingAnchor, constant: Constants.spacingAfterThumbnail),
            textStackView.centerYAnchor.constraint(equalTo: cardView.centerYAnchor),
            textStackView.trailingAnchor.constraint(equalTo: cardView.trailingAnchor, constant: -Constants.trailingPadding),

            removeButton.centerXAnchor.constraint(equalTo: cardView.trailingAnchor, constant: -Constants.removeButtonInset),
            removeButton.centerYAnchor.constraint(equalTo: cardView.topAnchor, constant: Constants.removeButtonInset),
            removeButton.widthAnchor.constraint(equalToConstant: Constants.removeButtonSize),
            removeButton.heightAnchor.constraint(equalToConstant: Constants.removeButtonSize),

            heightAnchor.constraint(equalToConstant: Self.totalHeight),
        ])

        updateAppearance()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    /// Set on pasted-text cards only: a click on the card, or its VoiceOver press, opens the editor.
    var onEdit: ((UUID) -> Void)?

    override func mouseDown(with event: NSEvent) {
        guard let onEdit else { return super.mouseDown(with: event) }
        // In a draggable prompt bar a press may be a window drag, so open the editor only on a click.
        guard let window, window.isMovableByWindowBackground else { return onEdit(attachmentId) }
        window.dragOrClick { onEdit(attachmentId) }
    }

    override func accessibilityPerformPress() -> Bool {
        guard let onEdit else { return false }
        onEdit(attachmentId)
        return true
    }

    @objc private func removeButtonClicked() {
        onRemove?(attachmentId)
    }

    // MARK: - Cursor management
    //
    // Mirrors the tab and image card behaviour: register `.arrow` as a static cursor rect AND
    // actively set it on hover so the omnibar text view's I-beam doesn't bleed through. The
    // `PointingHandButton` overrides this on the × icon itself.

    private var trackingArea: NSTrackingArea?

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let existing = trackingArea {
            removeTrackingArea(existing)
        }
        let area = NSTrackingArea(
            rect: .zero,
            options: [.mouseEnteredAndExited, .mouseMoved, .activeInKeyWindow, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        trackingArea = area
    }

    override func mouseEntered(with event: NSEvent) {
        setCursorIfNotOverRemoveButton(event: event)
    }

    override func mouseMoved(with event: NSEvent) {
        setCursorIfNotOverRemoveButton(event: event)
    }

    /// Only push `.arrow` when the cursor isn't over the remove button — otherwise the card's
    /// per-tick `mouseMoved` events would race the button's own `.pointingHand` set and produce
    /// a brief flicker as the cursor approaches the ×.
    private func setCursorIfNotOverRemoveButton(event: NSEvent) {
        let location = convert(event.locationInWindow, from: nil)
        guard !removeButton.frame.contains(location) else { return }
        NSCursor.arrow.set()
    }

    override func resetCursorRects() {
        // Arrow rect for the card area, then explicitly carve out the remove button's frame
        // with a pointing-hand rect. AppKit picks the most recently added rect for a given
        // point, so the button rect wins inside its bounds even though the parent rect
        // already covers it.
        addCursorRect(bounds, cursor: .arrow)
        addCursorRect(removeButton.frame, cursor: .pointingHand)
    }

    /// Generic label for non-PDFs — mime subtypes are unreadable at badge size and the title already carries the extension.
    private static func kindLabel(for mimeType: String) -> String {
        mimeType.lowercased().contains("pdf") ? "PDF" : "FILE"
    }

    // MARK: - Appearance

    func updateAppearance() {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            let surfaceColor = NSColor(designSystemColor: .surfaceSecondary)
            let removeButtonBackgroundColor = NSColor(named: Constants.removeButtonBackgroundColorName) ?? .white
            let removeButtonIconColor = NSColor(named: Constants.removeButtonIconColorName) ?? .black

            cardView.layer?.backgroundColor = surfaceColor.cgColor
            shadowBackingView.layer?.backgroundColor = surfaceColor.cgColor
            removeButton.layer?.backgroundColor = removeButtonBackgroundColor.cgColor
            removeButton.layer?.borderColor = removeButtonBackgroundColor.cgColor
            removeButton.contentTintColor = removeButtonIconColor
            characterCountLabel.textColor = NSColor(designSystemColor: .destructivePrimary)
        }
        thumbnailView.refreshAppearance()
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateAppearance()
    }
}

// MARK: - Thumbnails

/// The 36×36 rounded `surfaceTertiary` tile behind a card's leading thumbnail.
private class AIChatAttachmentThumbnailTileView: NSView {

    private enum Layout {
        static let size: CGFloat = 36
        static let cornerRadius: CGFloat = 6
    }

    init() {
        super.init(frame: NSRect(x: 0, y: 0, width: Layout.size, height: Layout.size))

        translatesAutoresizingMaskIntoConstraints = false // the card positions us with Auto Layout

        wantsLayer = true
        layer?.cornerRadius = Layout.cornerRadius
        layer?.masksToBounds = true
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func refreshAppearance() {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            layer?.backgroundColor = NSColor(designSystemColor: .surfaceTertiary).cgColor
        }
        needsDisplay = true
    }
}

/// The pasted-text thumbnail: the compose glyph centered on the tile.
private final class AIChatPastedTextThumbnailView: AIChatAttachmentThumbnailTileView {

    private let iconView: NSImageView = {
        let imageView = NSImageView(image: DesignSystemImages.Glyphs.Size16.compose)
        imageView.translatesAutoresizingMaskIntoConstraints = false
        return imageView
    }()

    override init() {
        super.init()

        addSubview(iconView)
        NSLayoutConstraint.activate([
            iconView.centerXAnchor.constraint(equalTo: centerXAnchor),
            iconView.centerYAnchor.constraint(equalTo: centerYAnchor),
        ])

        refreshAppearance()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func refreshAppearance() {
        super.refreshAppearance()
        effectiveAppearance.performAsCurrentDrawingAppearance {
            iconView.contentTintColor = NSColor(designSystemColor: .iconsPrimary)
        }
    }
}

/// A 36×36 document thumbnail: two text bars and a red file-kind badge, in flipped-Y coordinates.
private final class AIChatFilePagePreviewView: AIChatAttachmentThumbnailTileView {

    private enum Layout {
        static let bar1Rect = NSRect(x: 5, y: 6, width: 16, height: 2)
        static let bar2Rect = NSRect(x: 5, y: 11, width: 10, height: 2)
        static let badgeRect = NSRect(x: 5, y: 18, width: 26, height: 13)
        static let badgeCornerRadius: CGFloat = 4
        static let barCornerRadius: CGFloat = 1
    }

    var kindLabel: String = "PDF" {
        didSet {
            guard kindLabel != oldValue else { return }
            label.stringValue = kindLabel
        }
    }

    private let label: NSTextField = {
        let label = NSTextField(labelWithString: "PDF")
        label.translatesAutoresizingMaskIntoConstraints = false
        label.font = .systemFont(ofSize: 8, weight: .bold)
        label.textColor = .white
        label.alignment = .center
        return label
    }()

    override var isFlipped: Bool { true }

    override init() {
        super.init()

        addSubview(label)
        NSLayoutConstraint.activate([
            label.centerXAnchor.constraint(equalTo: leadingAnchor, constant: Layout.badgeRect.midX),
            label.centerYAnchor.constraint(equalTo: topAnchor, constant: Layout.badgeRect.midY),
        ])

        refreshAppearance()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)

        effectiveAppearance.performAsCurrentDrawingAppearance {
            NSColor(designSystemColor: .surfaceDecorationSecondary).setFill()
            NSBezierPath(roundedRect: Layout.bar1Rect, xRadius: Layout.barCornerRadius, yRadius: Layout.barCornerRadius).fill()
            NSBezierPath(roundedRect: Layout.bar2Rect, xRadius: Layout.barCornerRadius, yRadius: Layout.barCornerRadius).fill()

            // Fixed brand red — the badge doesn't tint with the theme accent (same on Windows).
            NSColor(baseColor: .red50).setFill()
            NSBezierPath(roundedRect: Layout.badgeRect, xRadius: Layout.badgeCornerRadius, yRadius: Layout.badgeCornerRadius).fill()
        }
    }
}
