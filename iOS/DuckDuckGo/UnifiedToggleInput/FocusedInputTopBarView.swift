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

    private let usesFloatingAIChrome: Bool
    private let tabSwitcherView = TabSwitcherStaticView()

    init(usesFloatingAIChrome: Bool) {
        self.usesFloatingAIChrome = usesFloatingAIChrome
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        setUpLayout()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func setTabIconState(count: Int, hasUnread: Bool, isFireMode: Bool) {
        tabSwitcherView.updateCount(count)
        tabSwitcherView.hasUnread = hasUnread
        tabSwitcherView.isFireMode = isFireMode
    }

    private func setUpLayout() {
        let leftStack = UIStackView(arrangedSubviews: [makePill(for: .back), makePill(for: .chats)])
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
