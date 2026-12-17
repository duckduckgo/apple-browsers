//
//  DuckAIAddressBarDrawer.swift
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

/// Slides out under the focused address bar with what Duck.ai can do for the page on screen.
/// Each option is its own card in the field's material, so they read as part of the address bar.
final class DuckAIAddressBarDrawer: UIView {

    enum Content: Equatable {
        case askAboutPage
        case pageChat(title: String, snippet: String?)
        case continueSearch
    }

    var onAskAboutPage: (() -> Void)?
    var onContinueSearch: (() -> Void)?
    var onOpenPageChat: (() -> Void)?
    var onNewPageChat: (() -> Void)?
    var onBackToChat: (() -> Void)?

    static let gapBelowField: CGFloat = 8

    private enum Metrics {
        static let cardSpacing: CGFloat = 8
        static let cornerRadius: CGFloat = 24
        static let rowInsets = NSDirectionalEdgeInsets(top: 12, leading: 14, bottom: 12, trailing: 16)
        static let slideDistance: CGFloat = 28
        static let stagger: TimeInterval = 0.04
    }

    private(set) var content: Content?
    private var backToChatTitle: String?
    private let stack = UIStackView()
    private var cards: [UIView] { stack.arrangedSubviews }
    private(set) var isShown = false

    override init(frame: CGRect) {
        super.init(frame: frame)
        translatesAutoresizingMaskIntoConstraints = false
        stack.axis = .vertical
        stack.spacing = Metrics.cardSpacing
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: topAnchor),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor),
            stack.leadingAnchor.constraint(equalTo: leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor),
        ])
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    /// `backToChatTitle` adds a way back to the chat this page was opened from, above the page's own options.
    func setContent(_ content: Content, backToChatTitle: String?) {
        guard content != self.content || backToChatTitle != self.backToChatTitle else { return }
        self.content = content
        self.backToChatTitle = backToChatTitle
        stack.arrangedSubviews.forEach { $0.removeFromSuperview() }
        if let backToChatTitle {
            stack.addArrangedSubview(makeCard(makeRow(title: "Back to Chat", subtitle: backToChatTitle, showsChevron: true) { [weak self] in
                self?.onBackToChat?()
            }))
        }
        switch content {
        case .askAboutPage:
            stack.addArrangedSubview(makeCard(makeRow(title: "Ask About This Page", subtitle: nil, showsChevron: false) { [weak self] in
                self?.onAskAboutPage?()
            }))
        case .pageChat(let title, let snippet):
            let row = makeRow(title: title, subtitle: snippet ?? "Pick up where you left off", showsChevron: true) { [weak self] in
                self?.onOpenPageChat?()
            }
            let chipRow = UIStackView(arrangedSubviews: [makeNewChatChip(), UIView()])
            chipRow.axis = .horizontal
            let column = UIStackView(arrangedSubviews: [row, chipRow])
            column.axis = .vertical
            column.spacing = 10
            stack.addArrangedSubview(makeCard(column))
        case .continueSearch:
            stack.addArrangedSubview(makeCard(makeRow(title: "Continue in Duck.ai", subtitle: nil, showsChevron: false) { [weak self] in
                self?.onContinueSearch?()
            }))
        }
        if isShown { cards.forEach { setCard($0, shown: true) } }
    }

    /// Cards drop out from under the field one after another, and fold back up together.
    func setShown(_ shown: Bool, animated: Bool) {
        guard shown != isShown else { return }
        isShown = shown
        if shown { isHidden = false }
        guard animated, !UIAccessibility.isReduceMotionEnabled else {
            cards.forEach { setCard($0, shown: shown) }
            isHidden = !shown
            return
        }
        if shown { cards.forEach { setCard($0, shown: false) } }
        for (index, card) in cards.enumerated() {
            let delay = shown ? Metrics.stagger * Double(index) : 0
            UIView.animate(withDuration: shown ? 0.42 : 0.22, delay: delay,
                           usingSpringWithDamping: shown ? 0.82 : 1, initialSpringVelocity: 0,
                           options: [.beginFromCurrentState, .allowUserInteraction],
                           animations: { self.setCard(card, shown: shown) },
                           completion: { _ in
                if !shown, !self.isShown { self.isHidden = true }
            })
        }
    }

    private func setCard(_ card: UIView, shown: Bool) {
        let index = CGFloat(cards.firstIndex(of: card) ?? 0)
        card.alpha = shown ? 1 : 0
        card.transform = shown ? .identity
            : CGAffineTransform(translationX: 0, y: -Metrics.slideDistance * (index + 1)).scaledBy(x: 0.96, y: 0.96)
        if #available(iOS 26, *), let glass = card.subviews.first as? UIVisualEffectView {
            glass.effect = shown ? UIGlassEffect(style: .regular) : nil
        }
    }

    private func makeCard(_ content: UIView) -> UIView {
        let card = UIView()
        let background: UIView
        if #available(iOS 26, *) {
            let glass = UIVisualEffectView(effect: UIGlassEffect(style: .regular))
            glass.cornerConfiguration = .corners(radius: .fixed(Metrics.cornerRadius))
            background = glass
        } else {
            background = UIVisualEffectView(effect: UIBlurEffect(style: .systemThickMaterial))
            background.layer.cornerRadius = Metrics.cornerRadius
            background.layer.cornerCurve = .continuous
            background.clipsToBounds = true
        }
        background.isUserInteractionEnabled = false
        content.translatesAutoresizingMaskIntoConstraints = false
        [background, content].forEach {
            $0.translatesAutoresizingMaskIntoConstraints = false
            card.addSubview($0)
        }
        let insets = Metrics.rowInsets
        NSLayoutConstraint.activate([
            background.topAnchor.constraint(equalTo: card.topAnchor),
            background.bottomAnchor.constraint(equalTo: card.bottomAnchor),
            background.leadingAnchor.constraint(equalTo: card.leadingAnchor),
            background.trailingAnchor.constraint(equalTo: card.trailingAnchor),
            content.topAnchor.constraint(equalTo: card.topAnchor, constant: insets.top),
            content.bottomAnchor.constraint(equalTo: card.bottomAnchor, constant: -insets.bottom),
            content.leadingAnchor.constraint(equalTo: card.leadingAnchor, constant: insets.leading),
            content.trailingAnchor.constraint(equalTo: card.trailingAnchor, constant: -insets.trailing),
        ])
        return card
    }

    private func makeRow(title: String, subtitle: String?, showsChevron: Bool, action: @escaping () -> Void) -> UIControl {
        let row = UIControl()
        row.isAccessibilityElement = true
        row.accessibilityTraits = .button
        row.accessibilityLabel = title
        row.addAction(UIAction { _ in action() }, for: .touchUpInside)

        let leading = showsChevron ? makeChatBadge() : makeActionIcon()

        let titleLabel = UILabel()
        titleLabel.text = title
        titleLabel.font = showsChevron ? .daxBodySemibold() : .daxBodyRegular()
        titleLabel.textColor = UIColor(designSystemColor: .textPrimary)
        titleLabel.lineBreakMode = .byTruncatingTail
        let texts = UIStackView(arrangedSubviews: [titleLabel])
        texts.axis = .vertical
        texts.spacing = 2
        if let subtitle {
            let subtitleLabel = UILabel()
            subtitleLabel.text = subtitle
            subtitleLabel.font = .daxSubheadRegular()
            subtitleLabel.textColor = UIColor(designSystemColor: .textSecondary)
            subtitleLabel.numberOfLines = 2
            texts.addArrangedSubview(subtitleLabel)
        }

        let line = UIStackView(arrangedSubviews: [leading, texts])
        line.spacing = 12
        line.alignment = .center
        if showsChevron {
            let chevron = UIImageView(image: DesignSystemImages.Glyphs.Size16.chevronRight.withRenderingMode(.alwaysTemplate))
            chevron.tintColor = UIColor(designSystemColor: .iconsTertiary)
            chevron.setContentHuggingPriority(.required, for: .horizontal)
            line.addArrangedSubview(chevron)
        }
        line.isUserInteractionEnabled = false
        line.translatesAutoresizingMaskIntoConstraints = false
        row.addSubview(line)
        NSLayoutConstraint.activate([
            line.topAnchor.constraint(equalTo: row.topAnchor),
            line.bottomAnchor.constraint(equalTo: row.bottomAnchor),
            line.leadingAnchor.constraint(equalTo: row.leadingAnchor),
            line.trailingAnchor.constraint(equalTo: row.trailingAnchor),
            row.heightAnchor.constraint(greaterThanOrEqualToConstant: showsChevron ? 44 : 22),
        ])
        return row
    }

    /// A chat to go back to gets the solid Duck.ai badge.
    private func makeChatBadge() -> UIView {
        let badge = UIView()
        badge.backgroundColor = UIColor(designSystemColor: .accentPrimary)
        badge.layer.cornerRadius = 18
        badge.translatesAutoresizingMaskIntoConstraints = false
        let icon = UIImageView(image: DesignSystemImages.Glyphs.Size24.aiChat.withRenderingMode(.alwaysTemplate))
        icon.tintColor = .white
        icon.translatesAutoresizingMaskIntoConstraints = false
        badge.addSubview(icon)
        NSLayoutConstraint.activate([
            badge.widthAnchor.constraint(equalToConstant: 36),
            badge.heightAnchor.constraint(equalToConstant: 36),
            // The bubble's tail points down-left, so its body only looks centred when the glyph sits a touch that way.
            icon.centerXAnchor.constraint(equalTo: badge.centerXAnchor, constant: -0.5),
            icon.centerYAnchor.constraint(equalTo: badge.centerYAnchor, constant: 0.5),
        ])
        return badge
    }

    /// An action stays light: the bare glyph, like a menu row.
    private func makeActionIcon() -> UIView {
        let icon = UIImageView(image: DesignSystemImages.Glyphs.Size24.aiChat.withRenderingMode(.alwaysTemplate))
        icon.tintColor = UIColor(designSystemColor: .accentPrimary)
        icon.setContentHuggingPriority(.required, for: .horizontal)
        return icon
    }

    private func makeNewChatChip() -> UIButton {
        var config = UIButton.Configuration.filled()
        config.cornerStyle = .capsule
        config.baseBackgroundColor = UIColor(designSystemColor: .controlsFillPrimary)
        config.baseForegroundColor = UIColor(designSystemColor: .textPrimary)
        config.image = DesignSystemImages.Glyphs.Size16.add.withRenderingMode(.alwaysTemplate)
        config.imagePadding = 6
        config.attributedTitle = AttributedString("New Chat About This Page",
                                                  attributes: AttributeContainer([.font: UIFont.daxFootnoteSemibold()]))
        config.contentInsets = NSDirectionalEdgeInsets(top: 7, leading: 12, bottom: 7, trailing: 14)
        let chip = UIButton(configuration: config)
        chip.addAction(UIAction { [weak self] _ in self?.onNewPageChat?() }, for: .touchUpInside)
        return chip
    }
}
