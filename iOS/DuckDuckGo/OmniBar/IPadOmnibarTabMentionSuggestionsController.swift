//
//  IPadOmnibarTabMentionSuggestionsController.swift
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

import UIKit

/// Presents the `@` tab list below the iPad address bar's expanded Duck.ai input.
@MainActor
final class IPadOmnibarTabMentionSuggestionsController {
    private enum Metrics {
        /// The gap the Duck.ai suggestions popover keeps, so swapping one for the other doesn't jump.
        static let inputSpacing: CGFloat = 12
        static let keyboardSpacing: CGFloat = 8
    }

    private weak var omniBar: DefaultOmniBarViewController?
    private weak var parentView: UIView?
    private var suggestionsView: MultiTabMentionSuggestionsView?
    private var topConstraint: NSLayoutConstraint?

    init(omniBar: DefaultOmniBarViewController, parentView: UIView) {
        self.omniBar = omniBar
        self.parentView = parentView
    }

    func show(_ suggestions: [MultiTabMentionController.Suggestion]?, isFireTab: Bool) {
        guard let suggestions, !suggestions.isEmpty, let omniBar, let input = omniBar.barView.searchContainer, let parentView else {
            suggestionsView?.dismiss()
            suggestionsView = nil
            return
        }

        let panel = suggestionsView ?? makeSuggestionsView(omniBar: omniBar, input: input, parentView: parentView)
        suggestionsView = panel
        panel.overrideUserInterfaceStyle = isFireTab ? .dark : .unspecified
        panel.configure(with: suggestions)
        updateLayout()
    }

    func updateLayout() {
        guard let panel = suggestionsView, let parentView, let barView = omniBar?.barView as? DefaultOmniBarView,
              let input = barView.searchContainer else { return }
        let inputMaxY = input.convert(input.bounds, to: parentView).maxY
        let contentMaxY = barView.expandedContentMaxY(in: parentView)
        // A footer card can sit between the input and the list.
        topConstraint?.constant = contentMaxY - inputMaxY + Metrics.inputSpacing

        let bottom = min(parentView.safeAreaLayoutGuide.layoutFrame.maxY,
                         parentView.keyboardLayoutGuide.layoutFrame.minY - Metrics.keyboardSpacing)
        panel.isHidden = bottom - contentMaxY - Metrics.inputSpacing < panel.minimumVisibleHeight
    }

    private func makeSuggestionsView(omniBar: DefaultOmniBarViewController, input: UIView, parentView: UIView) -> MultiTabMentionSuggestionsView {
        let panel = MultiTabMentionSuggestionsView(showsGlassShadow: true)
        panel.onSelect = { [weak omniBar] in omniBar?.selectTabMention($0) }
        panel.onDismiss = { [weak omniBar] in omniBar?.dismissTabMentions() }
        parentView.addSubview(panel)

        let topConstraint = panel.topAnchor.constraint(equalTo: input.bottomAnchor, constant: Metrics.inputSpacing)
        let keyboardConstraint = panel.bottomAnchor.constraint(lessThanOrEqualTo: parentView.keyboardLayoutGuide.topAnchor,
                                                               constant: -Metrics.keyboardSpacing)
        let safeAreaConstraint = panel.bottomAnchor.constraint(lessThanOrEqualTo: parentView.safeAreaLayoutGuide.bottomAnchor)
        // Below one row of space the list is hidden, and these give way.
        keyboardConstraint.priority = .required - 1
        safeAreaConstraint.priority = .required - 1
        NSLayoutConstraint.activate([
            topConstraint,
            panel.leadingAnchor.constraint(equalTo: input.leadingAnchor),
            panel.trailingAnchor.constraint(equalTo: input.trailingAnchor),
            keyboardConstraint,
            safeAreaConstraint
        ])
        self.topConstraint = topConstraint
        return panel
    }
}
