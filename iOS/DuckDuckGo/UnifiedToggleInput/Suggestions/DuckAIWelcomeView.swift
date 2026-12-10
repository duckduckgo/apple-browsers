//
//  DuckAIWelcomeView.swift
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
import SwiftUI
import UIKit

/// Duck.ai's empty state while its input card sits at the bottom.
/// Laid out from the top, so the keyboard moving the card never moves the welcome; it shows only where it fits whole.
struct DuckAIWelcomeView: View {

    var topInset: CGFloat = 0

    var body: some View {
        if #available(iOS 16, *) {
            ViewThatFits(in: .vertical) {
                placedWelcome
                Color.clear
            }
        } else {
            placedWelcome
        }
    }

    private var placedWelcome: some View {
        welcome
            .padding(.top, topInset)
            .padding(.bottom, Metrics.bottomGap)
            .frame(maxHeight: .infinity, alignment: .top)
    }

    private var welcome: some View {
        VStack(spacing: Metrics.logoToMessageSpacing) {
            Image("DuckAI")
                .resizable()
                .frame(width: Metrics.logoSize, height: Metrics.logoSize)
            Text(Self.message)
                .font(Self.messageFont)
                .foregroundColor(Color(designSystemColor: .textPrimary))
                .multilineTextAlignment(.center)
        }
        .padding(.horizontal, Metrics.horizontalMargin + Metrics.messageHorizontalPadding)
        .padding(.top, Metrics.logoTopPadding)
        .frame(maxWidth: .infinity, minHeight: Metrics.welcomeHeight, alignment: .top)
        .accessibilityElement(children: .combine)
    }

    private static var messageFont: Font {
        let font = UIFont(name: "DuckSansProduct-Bold", size: Metrics.messageFontSize) ?? .daxTitle2()
        return Font(UIFontMetrics(forTextStyle: .title2).scaledFont(for: font))
    }

    private static var message: AttributedString {
        let word = UserText.aiChatFocusedWelcomePrivate
        var message = AttributedString(String(format: UserText.aiChatFocusedWelcomeMessage, word))
        if let range = message.range(of: word) {
            message[range].underlineStyle = .single
        }
        return message
    }

    private enum Metrics {
        static let welcomeHeight: CGFloat = 162
        static let logoTopPadding: CGFloat = 22
        static let logoSize: CGFloat = 64
        static let messageFontSize: CGFloat = 22
        static let logoToMessageSpacing: CGFloat = 16
        static let horizontalMargin: CGFloat = 16
        static let messageHorizontalPadding: CGFloat = 10
        static let bottomGap: CGFloat = 8
    }
}

/// Duck.ai's backdrop above a bottom input card: the page's sections stacked up from the card, or the welcome when there are none.
struct DuckAIWelcomeStackView: View {

    var syncPromo: AnyView?
    var messagesModel: NewTabPageMessagesModel?
    var escapeHatch: EscapeHatchModel?
    var showsEscapeHatch = true
    var isEscapeHatchHeld = false
    /// The card's height above the host's bottom edge.
    var inputBottomClearance: CGFloat = 0

    var body: some View {
        if let messagesModel {
            MessagesPresence(model: messagesModel) { stack(hasMessages: $0) }
        } else {
            stack(hasMessages: false)
        }
    }

    private func stack(hasMessages: Bool) -> some View {
        let layout = UnifiedSuggestionsContentResolver.welcomeLayout(hasEscapeHatch: escapeHatch != nil,
                                                                     hasSyncPromo: syncPromo != nil,
                                                                     hasMessages: hasMessages)
        return Group {
            if layout.showsLogo {
                DuckAIWelcomeView(topInset: Metrics.topBarClearance)
                    .padding(.bottom, inputBottomClearance + Metrics.gapAboveInput)
            } else {
                sections(layout.sectionsBottomUp)
            }
        }
        .ignoresSafeArea(.container, edges: .bottom)
    }

    /// Scrolls once the sections outgrow the space between the top bar and the card; otherwise they rest on the card.
    private func sections(_ sectionsBottomUp: [DuckAIWelcomeSection]) -> some View {
        GeometryReader { geometry in
            ScrollView {
                VStack(spacing: Metrics.sectionSpacing) {
                    ForEach(sectionsBottomUp.reversed(), id: \.self, content: section)
                }
                .padding(.bottom, inputBottomClearance + Metrics.gapAboveInput)
                .frame(maxWidth: .infinity, minHeight: geometry.size.height, alignment: .bottom)
            }
            .defaultScrollAnchorBottomIfAvailable()
            .scrollDismissesKeyboardIfAvailable()
            .clipped()
        }
        // Starting below the top bar clips scrolled sections there instead of passing them under its buttons.
        .padding(.top, Metrics.topBarClearance)
    }

    @ViewBuilder
    private func section(_ section: DuckAIWelcomeSection) -> some View {
        switch section {
        case .escapeHatch:
            if let escapeHatch {
                RedesignedEscapeHatchView(model: escapeHatch)
                    .frame(maxWidth: .infinity)
                    .padding(.horizontal, Metrics.horizontalMargin)
                    .opacity(showsEscapeHatch && !isEscapeHatchHeld ? 1 : 0)
                    .allowsHitTesting(showsEscapeHatch)
                    .accessibilityHidden(!showsEscapeHatch)
                    .modifier(RedesignedEscapeHatchVisibility(model: escapeHatch))
                    .transition(.identity)
            }
        case .syncPromo:
            syncPromo
                .padding(.horizontal, Metrics.horizontalMargin)
        case .messages:
            if let messagesModel {
                RedesignedNewTabPageMessagesView(messagesModel: messagesModel)
            }
        }
    }

    private enum Metrics {
        /// Keeps the welcome where the design places it, and every section clear of the focused top bar.
        static let topBarClearance: CGFloat = 70
        static let horizontalMargin: CGFloat = 16
        static let sectionSpacing: CGFloat = 16
        static let gapAboveInput: CGFloat = 8
    }
}

/// Reads whether the page has messages, so the stack updates as they come and go.
private struct MessagesPresence<Content: View>: View {
    @ObservedObject var model: NewTabPageMessagesModel
    let content: (Bool) -> Content

    var body: some View {
        content(!model.homeMessageViewModels.isEmpty)
    }
}

private extension View {
    /// Keeps the sections nearest the card in view when they overflow.
    @ViewBuilder
    func defaultScrollAnchorBottomIfAvailable() -> some View {
        if #available(iOS 17, *) {
            defaultScrollAnchor(.bottom)
        } else {
            self
        }
    }
}
