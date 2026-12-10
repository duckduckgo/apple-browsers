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

/// Duck.ai's empty state while its input card sits at the bottom: the welcome, with recent chats under it.
/// Laid out from the top, so the keyboard moving the card never moves the welcome.
struct DuckAIWelcomeView: View {

    var recentChats: SuggestionsListViewModel?
    let isAddressBarAtBottom: Bool
    /// Inside the scroll content, so a short area scrolls the welcome instead of pushing it up.
    var topInset: CGFloat = 0

    var body: some View {
        ScrollView {
            VStack(spacing: Metrics.moduleGap) {
                welcome
                if let recentChats {
                    LegacyRecentChatsView(viewModel: recentChats, isAddressBarAtBottom: isAddressBarAtBottom, usesCardSurface: true)
                        .padding(.horizontal, Metrics.horizontalMargin)
                }
            }
            .padding(.top, topInset)
            .padding(.bottom, Metrics.moduleGap)
        }
        .modifier(FocusedContentVerticalBounce())
        .scrollDismissesKeyboardIfAvailable()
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
        static let moduleGap: CGFloat = 8
    }
}
