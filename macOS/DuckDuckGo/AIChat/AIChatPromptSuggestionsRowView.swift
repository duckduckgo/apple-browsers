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

    private(set) var chips: [Chip] = []
    var onChipClicked: ((Chip) -> Void)?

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
        for (index, chip) in newChips.enumerated() {
            let button = AIChatOmnibarToolButton()
            button.image = DesignSystemImages.Glyphs.Size16.idea
            button.label = chip.label
            // The tool button isn't an accessibility element by default, so VoiceOver would read only its parts.
            button.setAccessibilityElement(true)
            button.setAccessibilityLabel(chip.label)
            button.target = self
            button.action = #selector(chipClicked(_:))
            button.heightAnchor.constraint(equalToConstant: Constants.chipHeight).isActive = true
            stackView.addArrangedSubview(button)
            // Chips that don't fit the row's width drop from the end instead of clipping.
            stackView.setVisibilityPriority(NSStackView.VisibilityPriority(rawValue: Float(1000 - index - 1)), for: button)
        }
        applyThemeStyle()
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
