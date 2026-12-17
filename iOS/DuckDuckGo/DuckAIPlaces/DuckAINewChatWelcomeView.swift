//
//  DuckAINewChatWelcomeView.swift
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

import DesignResourcesKit
import DesignResourcesKitIcons
import UIKit

/// Duck.ai's own welcome on a new chat, in place of the page's: a new chat is Duck.ai's New Tab.
final class DuckAINewChatWelcomeView: UIView {

    enum Chip: CaseIterable {
        case chatSuggestions, createImages, voiceChat, howItWorks

        var title: String {
            switch self {
            case .chatSuggestions: "Chat Suggestions"
            case .createImages: "Create & Edit Images"
            case .voiceChat: "Voice Chat"
            case .howItWorks: "How Duck.ai Works"
            }
        }

        var icon: DesignSystemImage {
            switch self {
            case .chatSuggestions: DesignSystemImages.Glyphs.Size16.idea
            case .createImages: DesignSystemImages.Glyphs.Size16.image
            case .voiceChat: DesignSystemImages.Glyphs.Size16.voice
            case .howItWorks: DesignSystemImages.Glyphs.Size16.info
            }
        }
    }

    var onChip: ((Chip) -> Void)?
    var onTryNews: (() -> Void)?
    var onDismissNews: (() -> Void)?

    private let content = UIStackView()
    private let newsCard = UIView()

    override init(frame: CGRect) {
        super.init(frame: frame)
        translatesAutoresizingMaskIntoConstraints = false
        backgroundColor = UIColor(singleUseColor: .duckAIWebViewBackground)
        setUpContent()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func setNewsShown(_ shown: Bool) {
        newsCard.isHidden = !shown
    }

    func setShown(_ shown: Bool, animated: Bool) {
        guard shown == isHidden || alpha != (shown ? 1 : 0) else { return }
        if shown { isHidden = false }
        let changes = { self.alpha = shown ? 1 : 0 }
        guard animated else {
            changes()
            isHidden = !shown
            return
        }
        UIView.animate(withDuration: 0.2, delay: 0, options: [.beginFromCurrentState], animations: changes) { _ in
            if self.alpha == 0 { self.isHidden = true }
        }
    }

    // MARK: - Layout

    private func setUpContent() {
        content.axis = .vertical
        content.alignment = .center
        content.spacing = 12
        content.translatesAutoresizingMaskIntoConstraints = false
        addSubview(content)

        let logo = UIImageView(image: UIImage(resource: .duckAI))
        logo.contentMode = .scaleAspectFit
        logo.translatesAutoresizingMaskIntoConstraints = false

        let title = UILabel()
        title.text = "Duck.ai, by DuckDuckGo"
        title.font = .daxHeadline()
        title.textColor = UIColor(designSystemColor: .textPrimary)
        title.adjustsFontForContentSizeCategory = true

        let chipRows = [[Chip.chatSuggestions, .createImages], [.voiceChat, .howItWorks]].map(makeChipRow)
        let chips = UIStackView(arrangedSubviews: chipRows)
        chips.axis = .vertical
        chips.alignment = .center
        chips.spacing = 8

        setUpNewsCard()

        [logo, title, chips, newsCard].forEach(content.addArrangedSubview)
        content.setCustomSpacing(16, after: logo)
        content.setCustomSpacing(18, after: title)
        content.setCustomSpacing(20, after: chips)

        let centered = content.centerYAnchor.constraint(equalTo: centerYAnchor)
        centered.priority = .defaultHigh
        NSLayoutConstraint.activate([
            logo.widthAnchor.constraint(equalToConstant: 64),
            logo.heightAnchor.constraint(equalToConstant: 64),
            content.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 16),
            content.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -16),
            content.topAnchor.constraint(greaterThanOrEqualTo: topAnchor, constant: 8),
            content.bottomAnchor.constraint(lessThanOrEqualTo: bottomAnchor, constant: -8),
            centered,
            newsCard.widthAnchor.constraint(equalTo: content.widthAnchor),
        ])
    }

    private func makeChipRow(_ chips: [Chip]) -> UIView {
        let row = UIStackView(arrangedSubviews: chips.map(makeChip))
        row.axis = .horizontal
        row.spacing = 8
        return row
    }

    private func makeChip(_ chip: Chip) -> UIView {
        var configuration = UIButton.Configuration.filled()
        configuration.title = chip.title
        configuration.image = chip.icon.withRenderingMode(.alwaysTemplate)
        configuration.imagePadding = 6
        configuration.cornerStyle = .capsule
        configuration.baseBackgroundColor = UIColor(designSystemColor: .controlsFillPrimary)
        configuration.baseForegroundColor = UIColor(designSystemColor: .textPrimary)
        configuration.contentInsets = NSDirectionalEdgeInsets(top: 7, leading: 12, bottom: 7, trailing: 12)
        configuration.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer {
            var attributes = $0
            attributes.font = UIFont.daxFootnoteRegular()
            return attributes
        }
        let button = UIButton(configuration: configuration)
        button.addAction(UIAction { [weak self] _ in self?.onChip?(chip) }, for: .touchUpInside)
        return button
    }

    private func setUpNewsCard() {
        newsCard.backgroundColor = UIColor(designSystemColor: .surfaceSecondary)
        newsCard.layer.cornerRadius = 16
        newsCard.layer.cornerCurve = .continuous

        let art = UIImageView(image: DesignSystemImages.Color.Size24.aiChat)
        art.contentMode = .scaleAspectFit
        art.translatesAutoresizingMaskIntoConstraints = false

        let title = UILabel()
        title.text = "Voice chat is here"
        title.font = .daxSubheadSemibold()
        title.textColor = UIColor(designSystemColor: .textPrimary)

        let body = UILabel()
        body.text = "Ask anything out loud and hear the answer."
        body.font = .daxFootnoteRegular()
        body.textColor = UIColor(designSystemColor: .textSecondary)
        body.numberOfLines = 0

        let texts = UIStackView(arrangedSubviews: [title, body])
        texts.axis = .vertical
        texts.spacing = 2

        let top = UIStackView(arrangedSubviews: [art, texts])
        top.spacing = 12
        top.alignment = .center

        var buttonConfiguration = UIButton.Configuration.filled()
        buttonConfiguration.title = "Try Voice Chat"
        buttonConfiguration.cornerStyle = .capsule
        buttonConfiguration.baseBackgroundColor = UIColor(designSystemColor: .accentPrimary)
        buttonConfiguration.baseForegroundColor = UIColor(designSystemColor: .accentContentPrimary)
        buttonConfiguration.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer {
            var attributes = $0
            attributes.font = UIFont.daxSubheadSemibold()
            return attributes
        }
        let tryButton = UIButton(configuration: buttonConfiguration)
        tryButton.addAction(UIAction { [weak self] _ in self?.onTryNews?() }, for: .touchUpInside)

        let stack = UIStackView(arrangedSubviews: [top, tryButton])
        stack.axis = .vertical
        stack.spacing = 12
        stack.translatesAutoresizingMaskIntoConstraints = false
        newsCard.addSubview(stack)

        let close = UIButton(type: .system)
        close.setImage(DesignSystemImages.Glyphs.Size16.close.withRenderingMode(.alwaysTemplate), for: .normal)
        close.tintColor = UIColor(designSystemColor: .iconsSecondary)
        close.accessibilityLabel = "Close"
        close.translatesAutoresizingMaskIntoConstraints = false
        close.addAction(UIAction { [weak self] _ in self?.onDismissNews?() }, for: .touchUpInside)
        newsCard.addSubview(close)

        NSLayoutConstraint.activate([
            art.widthAnchor.constraint(equalToConstant: 40),
            art.heightAnchor.constraint(equalToConstant: 40),
            stack.topAnchor.constraint(equalTo: newsCard.topAnchor, constant: 14),
            stack.leadingAnchor.constraint(equalTo: newsCard.leadingAnchor, constant: 14),
            stack.trailingAnchor.constraint(equalTo: newsCard.trailingAnchor, constant: -14),
            stack.bottomAnchor.constraint(equalTo: newsCard.bottomAnchor, constant: -14),
            close.topAnchor.constraint(equalTo: newsCard.topAnchor, constant: 6),
            close.trailingAnchor.constraint(equalTo: newsCard.trailingAnchor, constant: -6),
            close.widthAnchor.constraint(equalToConstant: 32),
            close.heightAnchor.constraint(equalToConstant: 32),
        ])
    }
}
