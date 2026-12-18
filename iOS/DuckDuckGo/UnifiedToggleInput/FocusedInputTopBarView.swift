//
//  FocusedInputTopBarView.swift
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

/// The actions a focused input offers from the top of the screen while its card sits above the keyboard.
enum FocusedInputTopBarAction: CaseIterable {
    case back
    case chats
    case tabs

    var accessibilityIdentifier: String {
        switch self {
        case .back: "FocusedInput.TopBar.Button.Back"
        case .chats: "FocusedInput.TopBar.Button.Chats"
        case .tabs: "FocusedInput.TopBar.Button.Tabs"
        }
    }
}

/// The top bar of a Duck.ai input resting at the bottom: back and chats on the left, tabs on the right,
/// drawn with the Duck.ai chat header's pills so the two read as the same chrome.
final class FocusedInputTopBarView: UIView {

    static let height = AIChatTabChatHeaderView.preferredHeight

    var onAction: ((FocusedInputTopBarAction) -> Void)?

    private enum Metrics {
        static let buttonSize: CGFloat = 44
        static let horizontalPadding: CGFloat = 16
        static let buttonSpacing: CGFloat = 12
        static let tabBadgeSize: CGFloat = 36
    }

    /// Read off the design prototype: Chats slides out from under Back in about 0.12 s with a small overshoot.
    private enum Motion {
        static let fadeDuration: TimeInterval = 0.15
        static let chatsSlideDuration: TimeInterval = 0.25
        static let chatsSlideBounce: CGFloat = 0.35
        /// On the way out Chats is back under Back before the bar fades.
        static let fadeOutDelay: TimeInterval = 0.1
    }

    private let usesFloatingAIChrome: Bool
    private let tabSwitcherView = TabSwitcherStaticView()
    private lazy var backPill = makePill(for: .back)
    private lazy var chatsPill = makePill(for: .chats)

    private(set) var isShown = false

    init(usesFloatingAIChrome: Bool) {
        self.usesFloatingAIChrome = usesFloatingAIChrome
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        setUpLayout()
        alpha = 0
        isUserInteractionEnabled = false
        chatsPill.transform = chatsUnderBack
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func setTabIconState(count: Int, hasUnread: Bool, isFireMode: Bool) {
        tabSwitcherView.updateCount(count)
        tabSwitcherView.hasUnread = hasUnread
        tabSwitcherView.isFireMode = isFireMode
    }

    /// Appearing, the bar fades in while Chats slides out from under Back to its slot; leaving, Chats slides back
    /// under Back, then the bar fades. Without Back, Chats rests in Back's slot while Back stays in the card.
    func setShown(_ shown: Bool, showsBack: Bool = true) {
        guard shown != isShown else { return }
        isShown = shown
        isUserInteractionEnabled = shown
        if shown {
            setBackVisible(showsBack)
        }
        slideChats(to: shown && showsBack ? .identity : chatsUnderBack)
        if shown {
            UIView.animate(withDuration: Motion.fadeDuration, delay: 0, options: [.beginFromCurrentState, .curveEaseOut]) {
                self.alpha = 1
            }
        } else {
            fadeOutAfterChatsSlide()
        }
    }

    /// Hides at once with Chats back under Back, ready for the next time the bar appears.
    func hideInPlace() {
        guard isShown else { return }
        isShown = false
        isUserInteractionEnabled = false
        layer.removeAllAnimations()
        chatsPill.layer.removeAllAnimations()
        alpha = 0
        chatsPill.transform = chatsUnderBack
    }

    /// Set while the bar is hidden, so Back never fades in or out on its own.
    private func setBackVisible(_ visible: Bool) {
        backPill.alpha = visible ? 1 : 0
        backPill.isUserInteractionEnabled = visible
        backPill.accessibilityElementsHidden = !visible
    }

    /// Where Chats sits stacked under Back: one button and its spacing towards the leading edge.
    private var chatsUnderBack: CGAffineTransform {
        let distance = Metrics.buttonSize + Metrics.buttonSpacing
        let towardsLeading = effectiveUserInterfaceLayoutDirection == .rightToLeft ? distance : -distance
        return CGAffineTransform(translationX: towardsLeading, y: 0)
    }

    /// Under Reduce Motion Chats takes its place at once and only fades with the bar.
    private func slideChats(to transform: CGAffineTransform) {
        guard !UIAccessibility.isReduceMotionEnabled else {
            chatsPill.layer.removeAllAnimations()
            chatsPill.transform = transform
            return
        }
        let options: UIView.AnimationOptions = [.beginFromCurrentState, .allowUserInteraction]
        if #available(iOS 17.0, *) {
            UIView.animate(springDuration: Motion.chatsSlideDuration, bounce: Motion.chatsSlideBounce, initialSpringVelocity: 0,
                           delay: 0, options: options) { self.chatsPill.transform = transform }
        } else {
            UIView.animate(withDuration: Motion.chatsSlideDuration, delay: 0, usingSpringWithDamping: 1 - Motion.chatsSlideBounce,
                           initialSpringVelocity: 0, options: options) { self.chatsPill.transform = transform }
        }
    }

    /// Keyframes hold the bar visible through the delay; a delayed `UIView.animate` can show the end value during it.
    private func fadeOutAfterChatsSlide() {
        let duration = Motion.fadeOutDelay + Motion.fadeDuration
        UIView.animateKeyframes(withDuration: duration, delay: 0, options: [.beginFromCurrentState]) {
            UIView.addKeyframe(withRelativeStartTime: Motion.fadeOutDelay / duration, relativeDuration: Motion.fadeDuration / duration) {
                self.alpha = 0
            }
        }
    }

    private func setUpLayout() {
        let leftStack = UIStackView(arrangedSubviews: [backPill, chatsPill])
        leftStack.axis = .horizontal
        leftStack.spacing = Metrics.buttonSpacing
        leftStack.translatesAutoresizingMaskIntoConstraints = false
        let tabsPill = makePill(for: .tabs)
        addSubview(leftStack)
        addSubview(tabsPill)
        NSLayoutConstraint.activate([
            heightAnchor.constraint(equalToConstant: Self.height),
            leftStack.leadingAnchor.constraint(equalTo: safeAreaLayoutGuide.leadingAnchor, constant: Metrics.horizontalPadding),
            leftStack.centerYAnchor.constraint(equalTo: centerYAnchor),
            tabsPill.trailingAnchor.constraint(equalTo: safeAreaLayoutGuide.trailingAnchor, constant: -Metrics.horizontalPadding),
            tabsPill.centerYAnchor.constraint(equalTo: centerYAnchor),
        ])
    }

    private func makePill(for action: FocusedInputTopBarAction) -> AIChatHeaderGlassPill {
        let pill = AIChatHeaderGlassPill(cornerRadius: Metrics.buttonSize / 2, usesFloatingAIChrome: usesFloatingAIChrome)
        let button = makeButton(for: action)
        pill.contentView.addSubview(button)
        NSLayoutConstraint.activate([
            pill.widthAnchor.constraint(equalToConstant: Metrics.buttonSize),
            pill.heightAnchor.constraint(equalToConstant: Metrics.buttonSize),
            button.topAnchor.constraint(equalTo: pill.contentView.topAnchor),
            button.leadingAnchor.constraint(equalTo: pill.contentView.leadingAnchor),
            button.trailingAnchor.constraint(equalTo: pill.contentView.trailingAnchor),
            button.bottomAnchor.constraint(equalTo: pill.contentView.bottomAnchor),
        ])
        return pill
    }

    private func makeButton(for action: FocusedInputTopBarAction) -> UIButton {
        let button = UIButton(type: .system)
        button.translatesAutoresizingMaskIntoConstraints = false
        button.tintColor = UIColor(designSystemColor: .icons)
        button.accessibilityIdentifier = action.accessibilityIdentifier
        button.addAction(UIAction { [weak self] _ in self?.onAction?(action) }, for: .primaryActionTriggered)
        switch action {
        case .back:
            button.setImage(DesignSystemImages.Glyphs.Size24.chevronLeft, for: .normal)
            button.accessibilityLabel = UserText.backButtonTitle
        case .chats:
            button.setImage(DesignSystemImages.Glyphs.Size24.chats, for: .normal)
            button.accessibilityLabel = UserText.aiChatHeaderRecentChatsAccessibilityLabel
        case .tabs:
            button.accessibilityLabel = UserText.tabSwitcherAccessibilityLabel
            placeTabBadge(in: button)
        }
        return button
    }

    private func placeTabBadge(in button: UIButton) {
        tabSwitcherView.translatesAutoresizingMaskIntoConstraints = false
        tabSwitcherView.isUserInteractionEnabled = false
        button.addSubview(tabSwitcherView)
        NSLayoutConstraint.activate([
            tabSwitcherView.centerXAnchor.constraint(equalTo: button.centerXAnchor),
            tabSwitcherView.centerYAnchor.constraint(equalTo: button.centerYAnchor),
            tabSwitcherView.widthAnchor.constraint(equalToConstant: Metrics.tabBadgeSize),
            tabSwitcherView.heightAnchor.constraint(equalToConstant: Metrics.tabBadgeSize),
        ])
    }
}
