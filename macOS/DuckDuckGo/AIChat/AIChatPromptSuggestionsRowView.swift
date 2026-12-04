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

/// The prompt-suggestion chips under the Duck.ai input, below a divider, in one row.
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
    private let stackView = NSStackView()
    private let leadingInset: CGFloat

    private(set) var chips: [Chip] = []
    var onChipClicked: ((Chip) -> Void)?
    /// Tab on the last shown chip.
    var onTabPressedOnLastChip: (() -> Void)?

    var separatorColor: NSColor = NSColor(designSystemColor: .surfaceDecorationPrimary) {
        didSet { separatorView.backgroundColor = separatorColor }
    }

    init(leadingInset: CGFloat) {
        self.leadingInset = leadingInset
        super.init(frame: .zero)
        separatorView.translatesAutoresizingMaskIntoConstraints = false
        separatorView.backgroundColor = separatorColor
        addSubview(separatorView)

        stackView.translatesAutoresizingMaskIntoConstraints = false
        stackView.orientation = .horizontal
        stackView.spacing = Constants.chipSpacing
        addSubview(stackView)

        NSLayoutConstraint.activate([
            separatorView.topAnchor.constraint(equalTo: topAnchor),
            separatorView.leadingAnchor.constraint(equalTo: leadingAnchor, constant: Constants.separatorHorizontalInset),
            separatorView.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -Constants.separatorHorizontalInset),
            separatorView.heightAnchor.constraint(equalToConstant: Constants.separatorHeight),

            stackView.topAnchor.constraint(equalTo: separatorView.bottomAnchor, constant: Constants.verticalPadding),
            stackView.leadingAnchor.constraint(equalTo: leadingAnchor, constant: leadingInset),
            stackView.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -leadingInset),
            stackView.heightAnchor.constraint(equalToConstant: Constants.chipHeight)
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
        needsLayout = true
    }

    /// Chips that don't fit the row's width drop from the end instead of shrinking.
    override func layout() {
        var remaining = bounds.width - leadingInset * 2
        var fits = true
        for case let button as AIChatOmnibarToolButton in stackView.arrangedSubviews {
            let width = button.intrinsicContentSize.width + (button === stackView.arrangedSubviews.first ? 0 : Constants.chipSpacing)
            fits = fits && width <= remaining
            remaining -= width
            if button.isHidden == fits {
                button.isHidden = !fits
            }
        }
        super.layout()
    }

    /// The chips the row's width fits, in order.
    var shownChipButtons: [AIChatOmnibarToolButton] {
        guard !isHidden else { return [] }
        return stackView.arrangedSubviews.compactMap { view in
            guard let button = view as? AIChatOmnibarToolButton, !button.isHidden else { return nil }
            return button
        }
    }

    /// Returns whether a chip took focus.
    func focusFirstChip() -> Bool {
        guard let first = shownChipButtons.first else { return false }
        first.takeKeyboardFocus()
        return true
    }

    private func focusChip(after button: AIChatOmnibarToolButton) {
        let buttons = shownChipButtons
        if let index = buttons.firstIndex(of: button), buttons.indices.contains(index + 1) {
            buttons[index + 1].takeKeyboardFocus()
        } else {
            onTabPressedOnLastChip?()
        }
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
