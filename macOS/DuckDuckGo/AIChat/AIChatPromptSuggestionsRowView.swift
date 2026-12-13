//
//  AIChatPromptSuggestionsRowView.swift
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

import AppKit
import DesignResourcesKit
import DesignResourcesKitIcons

/// The prompt-suggestion chips under the Duck.ai input, below a divider, in one row that scrolls sideways when it's too narrow.
final class AIChatPromptSuggestionsRowView: NSView {
    typealias Chip = AIChatPromptSuggestionsProvider.Chip

    private enum Constants {
        static let separatorHeight: CGFloat = 1
        static let separatorHorizontalInset: CGFloat = 1
        static let verticalPadding: CGFloat = 12
        static let chipHeight: CGFloat = 28
        static let chipSpacing: CGFloat = 10
    }

    static let height = Constants.separatorHeight + Constants.verticalPadding * 2 + Constants.chipHeight

    private let separatorView = ColorView(frame: .zero)
    private let scrollView = HorizontalScrollView()
    private let stackView = NSStackView()

    private(set) var chips: [Chip] = []
    var onChipClicked: ((Chip) -> Void)?
    /// Tab on the last shown chip.
    var onTabPressedOnLastChip: (() -> Void)?

    var separatorColor: NSColor = NSColor(designSystemColor: .surfaceDecorationPrimary) {
        didSet { separatorView.backgroundColor = separatorColor }
    }

    init(leadingInset: CGFloat) {
        super.init(frame: .zero)
        separatorView.translatesAutoresizingMaskIntoConstraints = false
        separatorView.backgroundColor = separatorColor
        addSubview(separatorView)

        stackView.translatesAutoresizingMaskIntoConstraints = false
        stackView.orientation = .horizontal
        stackView.spacing = Constants.chipSpacing
        stackView.edgeInsets = NSEdgeInsets(top: 0, left: leadingInset, bottom: 0, right: leadingInset)

        scrollView.translatesAutoresizingMaskIntoConstraints = false
        scrollView.drawsBackground = false
        // No scrollers: a legacy scroller would cover the chips. Trackpads, mouse wheels and Tab still scroll.
        scrollView.hasHorizontalScroller = false
        scrollView.hasVerticalScroller = false
        scrollView.verticalScrollElasticity = .none
        scrollView.documentView = stackView
        addSubview(scrollView)

        NSLayoutConstraint.activate([
            separatorView.topAnchor.constraint(equalTo: topAnchor),
            separatorView.leadingAnchor.constraint(equalTo: leadingAnchor, constant: Constants.separatorHorizontalInset),
            separatorView.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -Constants.separatorHorizontalInset),
            separatorView.heightAnchor.constraint(equalToConstant: Constants.separatorHeight),

            scrollView.topAnchor.constraint(equalTo: separatorView.bottomAnchor, constant: Constants.verticalPadding),
            scrollView.leadingAnchor.constraint(equalTo: leadingAnchor),
            scrollView.trailingAnchor.constraint(equalTo: trailingAnchor),
            scrollView.heightAnchor.constraint(equalToConstant: Constants.chipHeight),

            stackView.topAnchor.constraint(equalTo: scrollView.contentView.topAnchor),
            stackView.leadingAnchor.constraint(equalTo: scrollView.contentView.leadingAnchor),
            stackView.bottomAnchor.constraint(equalTo: scrollView.contentView.bottomAnchor)
        ])
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func setChips(_ newChips: [Chip]) {
        guard newChips != chips else { return }
        chips = newChips
        stackView.arrangedSubviews.forEach { $0.removeFromSuperview() }
        for chip in newChips {
            let button = AIChatOmnibarToolButton()
            button.image = DesignSystemImages.Glyphs.Size16.idea
            button.label = chip.label
            // The tool button isn't an accessibility element by default, so VoiceOver would read only its parts.
            button.setAccessibilityElement(true)
            button.setAccessibilityLabel(chip.label)
            button.target = self
            button.action = #selector(chipClicked(_:))
            button.onTabPressed = { [weak self, weak button] in
                guard let self, let button else { return }
                self.focusChip(after: button)
            }
            button.heightAnchor.constraint(equalToConstant: Constants.chipHeight).isActive = true
            stackView.addArrangedSubview(button)
        }
        applyThemeStyle()
        scrollView.contentView.scroll(to: .zero)
        scrollView.reflectScrolledClipView(scrollView.contentView)
    }

    /// The chip buttons in order, or none while the row is hidden.
    var shownChipButtons: [AIChatOmnibarToolButton] {
        guard !isHidden else { return [] }
        return stackView.arrangedSubviews.compactMap { $0 as? AIChatOmnibarToolButton }
    }

    /// Returns whether a chip took focus.
    func focusFirstChip() -> Bool {
        guard let first = shownChipButtons.first else { return false }
        focus(first)
        return true
    }

    private func focusChip(after button: AIChatOmnibarToolButton) {
        let buttons = shownChipButtons
        if let index = buttons.firstIndex(of: button), buttons.indices.contains(index + 1) {
            focus(buttons[index + 1])
        } else {
            onTabPressedOnLastChip?()
        }
    }

    private func focus(_ button: AIChatOmnibarToolButton) {
        button.takeKeyboardFocus()
        button.scrollToVisible(button.bounds)
    }

    func applyThemeStyle() {
        separatorView.backgroundColor = separatorColor
        for case let button as AIChatOmnibarToolButton in stackView.arrangedSubviews {
            button.tintColor = NSColor(designSystemColor: .textPrimary)
            button.activeBackgroundColor = NSColor(designSystemColor: .controlsFillPrimary)
            button.activeHoverBackgroundColor = NSColor(designSystemColor: .controlsFillSecondary)
            button.activePressedBackgroundColor = NSColor(designSystemColor: .controlsFillTertiary)
        }
    }

    @objc private func chipClicked(_ sender: AIChatOmnibarToolButton) {
        guard let index = stackView.arrangedSubviews.firstIndex(of: sender), chips.indices.contains(index) else { return }
        onChipClicked?(chips[index])
    }
}

/// Scrolls sideways on a mouse wheel's vertical turn too, since the row has no vertical extent to scroll.
private final class HorizontalScrollView: NSScrollView {
    override func scrollWheel(with event: NSEvent) {
        let overflow = (documentView?.frame.width ?? 0) - contentView.bounds.width
        guard overflow > 0, event.scrollingDeltaX == 0, event.scrollingDeltaY != 0 else {
            super.scrollWheel(with: event)
            return
        }
        let x = min(max(contentView.bounds.origin.x - event.scrollingDeltaY, 0), overflow)
        contentView.scroll(to: NSPoint(x: x, y: contentView.bounds.origin.y))
        reflectScrolledClipView(contentView)
    }
}
