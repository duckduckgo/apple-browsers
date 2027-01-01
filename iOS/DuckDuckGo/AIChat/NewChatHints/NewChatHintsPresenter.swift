//
//  NewChatHintsPresenter.swift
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

import AIChat
import Combine
import DesignResourcesKitIcons
import UIKit

/// Puts the coordinator's new chat hints above the full-tab Duck.ai input card, moving with it as the keyboard does.
@MainActor
final class NewChatHintsPresenter {

    enum Metrics {
        static let cardSpacing: CGFloat = 10
    }

    /// Tab swipes move it with the input.
    let row = NewChatHintsView()
    private weak var coordinator: UnifiedToggleInputCoordinator?
    private var cancellable: AnyCancellable?

    /// `swipeOverlay` covers the screen with sliding snapshots during a tab swipe; the row goes under it like the rest
    /// of the tab, so the chips slide away in the snapshot instead of staying on top.
    init(coordinator: UnifiedToggleInputCoordinator, parentView: UIView, swipeOverlay: UIView?) {
        self.coordinator = coordinator
        row.translatesAutoresizingMaskIntoConstraints = false
        row.accessibilityIdentifier = "NewChatHints"
        if let swipeOverlay, swipeOverlay.superview === parentView {
            parentView.insertSubview(row, belowSubview: swipeOverlay)
        } else {
            parentView.addSubview(row)
        }
        NSLayoutConstraint.activate([
            row.leadingAnchor.constraint(equalTo: parentView.safeAreaLayoutGuide.leadingAnchor),
            row.trailingAnchor.constraint(equalTo: parentView.safeAreaLayoutGuide.trailingAnchor),
        ])
        pinToInputCard()
        row.onHintSelected = { [weak coordinator] in coordinator?.performNewChatHint($0) }
        cancellable = coordinator.$newChatHints.sink { [weak self, weak coordinator] hints in
            self?.row.setHints(hints, animated: true)
            if !hints.isEmpty {
                coordinator?.newChatHintsDidAppear(hints)
            }
        }
    }

    /// Parking the input on the New Tab Page removes its view, and with it this constraint, so the input's return to
    /// the chrome pins the row again. Without it the row has no vertical position and draws at the top of the screen.
    func pinToInputCard() {
        guard let coordinator else { return }
        row.bottomAnchor.constraint(equalTo: coordinator.viewController.inputCardTopAnchor,
                                    constant: -Metrics.cardSpacing).isActive = true
    }
}

// MARK: - P16 PoC (throwaway)

struct PromptSuggestionPoC: AIChatQuickActionType {
    enum Set {
        case image, file, createImage
    }

    let id: String
    let title: String
    let text: String
    let selection: NSRange?
    var icon: UIImage? { DesignSystemImages.Glyphs.Size16.idea }

    init?(pageSuggestion: ContextualSuggestedPrompt) {
        guard case .submit(let prompt, nil) = pageSuggestion.action else { return nil }
        id = pageSuggestion.id
        title = pageSuggestion.label
        text = prompt
        selection = nil
    }

    /// `[ ]` marks the fragment the user is meant to replace.
    init(_ id: String, _ title: String, _ template: String) {
        self.id = id
        self.title = title
        let source = template as NSString
        let open = source.range(of: "["), close = source.range(of: "]")
        text = template.replacingOccurrences(of: "[", with: "").replacingOccurrences(of: "]", with: "")
        selection = open.location == NSNotFound ? nil : NSRange(location: open.location, length: close.location - open.location - 1)
    }

    static func triggerSet(attachments: [UnifiedToggleInputAttachment], isCreateImageOn: Bool) -> Set? {
        if isCreateImageOn { return attachments.isEmpty ? .createImage : nil }
        guard !attachments.isEmpty else { return nil }
        if attachments.allSatisfy({ if case .image = $0 { return true } else { return false } }) { return .image }
        if attachments.allSatisfy({ if case .file = $0 { return true } else { return false } }) { return .file }
        return nil
    }
}

extension PromptSuggestionPoC.Set {
    var suggestions: [PromptSuggestionPoC] {
        switch self {
        case .image:
            return [.init("remove-background", "Remove the background", "Remove the background"),
                    .init("clean-up", "Clean up image", "Clean up image"),
                    .init("describe", "Describe this image", "Describe this image"),
                    .init("sketch", "Turn into a sketch", "Turn into a sketch")]
        case .file:
            return [.init("summarize", "Summarize this file", "Summarize this file"),
                    .init("translate", "Translate this file", "Translate this file"),
                    .init("key-points", "List the key points", "List the key points"),
                    .init("action-items", "Find action items", "Find action items")]
        case .createImage:
            return [.init("birthday-card", "Make a birthday card", "Make a birthday card for a [30th] birthday"),
                    .init("sticker", "Design a sticker", "Draw a sticker of [a duck wearing sunglasses]"),
                    .init("comic", "Create a comic", "Create a comic strip of [a duck learning to surf]"),
                    .init("space", "Design your space", "Redesign my living room in [a cozy, minimal style]")]
        }
    }
}

@MainActor
final class PromptSuggestionsPoCPresenter {
    private let row = UIScrollView()
    private let stack = UIStackView()
    private weak var coordinator: UnifiedToggleInputCoordinator?
    private var vertical: NSLayoutConstraint?
    /// Reserves room above the input so the Duck.ai page's own pills don't sit under the row.
    var reservePageSpace: ((CGFloat) -> Void)?
    private(set) var reservedHeight: CGFloat = 0

    init(coordinator: UnifiedToggleInputCoordinator, parentView: UIView) {
        self.coordinator = coordinator
        row.accessibilityIdentifier = "PromptSuggestionsPoC"
        row.showsHorizontalScrollIndicator = false
        row.clipsToBounds = false
        row.contentInset = UIEdgeInsets(top: 0, left: 16, bottom: 0, right: 16)
        row.isHidden = true
        stack.spacing = 8
        row.translatesAutoresizingMaskIntoConstraints = false
        stack.translatesAutoresizingMaskIntoConstraints = false
        parentView.addSubview(row)
        row.addSubview(stack)
        NSLayoutConstraint.activate([
            row.leadingAnchor.constraint(equalTo: parentView.safeAreaLayoutGuide.leadingAnchor),
            row.trailingAnchor.constraint(equalTo: parentView.safeAreaLayoutGuide.trailingAnchor),
            row.heightAnchor.constraint(equalToConstant: 36),
            stack.topAnchor.constraint(equalTo: row.contentLayoutGuide.topAnchor),
            stack.bottomAnchor.constraint(equalTo: row.contentLayoutGuide.bottomAnchor),
            stack.leadingAnchor.constraint(equalTo: row.contentLayoutGuide.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: row.contentLayoutGuide.trailingAnchor),
        ])
        pin()
        coordinator.onPromptSuggestionsPoCChanged = { [weak self] in self?.show($0) }
        coordinator.onContentInsetsPoC = { [weak self] in
            guard let self, !self.row.isHidden else { return 0 }
            self.pin()
            return 36 + 16
        }
    }

    /// Above a bottom card. Below a top card and everything it carries, such as the footer cards.
    func pin() {
        guard let coordinator, row.superview != nil else { return }
        vertical?.isActive = false
        let input = coordinator.viewController
        vertical = coordinator.cardPosition == .top && coordinator.isOmnibarSession
            ? row.topAnchor.constraint(equalTo: input.view.bottomAnchor, constant: 8)
            : row.bottomAnchor.constraint(equalTo: input.inputCardTopAnchor, constant: -10)
        vertical?.isActive = true
    }

    private func show(_ suggestions: [PromptSuggestionPoC]) {
        stack.arrangedSubviews.forEach { $0.removeFromSuperview() }
        for suggestion in suggestions {
            let chip = AIChatQuickActionChipView()
            chip.trailingPadding = 16
            chip.backgroundStyle = .outlinedGlass
            chip.configure(with: suggestion)
            chip.onTap = { [weak coordinator] in coordinator?.performPromptSuggestionPoC(suggestion) }
            stack.addArrangedSubview(chip)
        }
        row.isHidden = suggestions.isEmpty
        pin()
        row.superview?.bringSubviewToFront(row)
        row.setContentOffset(CGPoint(x: -16, y: 0), animated: false)
        reservedHeight = suggestions.isEmpty ? 0 : 36 + 10
        reservePageSpace?(reservedHeight)
        coordinator?.pushContentInsets()
    }
}
