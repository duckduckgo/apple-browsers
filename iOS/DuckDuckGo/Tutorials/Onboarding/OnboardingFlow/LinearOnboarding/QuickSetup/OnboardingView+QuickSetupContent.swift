//
//  OnboardingView+QuickSetupContent.swift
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

import DesignResourcesKitIcons
import Onboarding
import SwiftUI

extension OnboardingView {

    struct QuickSetupContent: View {

        @Environment(\.onboardingTheme) private var onboardingTheme
        @Environment(\.accessibilityReduceMotion) private var reduceMotion

        @State private var shouldStartTyping = false
        @State private var showContent = false
        @Binding var isVisible: Bool
        @ObservedObject private var model: QuickSetupViewModel
        private let content: OnboardingQuickSetupContent
        private let startBrowsingAction: () -> Void

        init(
            content: OnboardingQuickSetupContent,
            model: QuickSetupViewModel,
            isVisible: Binding<Bool>,
            startBrowsingAction: @escaping () -> Void
        ) {
            self.content = content
            self.model = model
            self._isVisible = isVisible
            self.startBrowsingAction = startBrowsingAction
        }

        var body: some View {
            LinearDialogContentContainer(
                metrics: .init(
                    outerSpacing: onboardingTheme.linearOnboardingMetrics.contentInnerSpacing,
                    textSpacing: onboardingTheme.linearOnboardingMetrics.contentInnerSpacing,
                    contentSpacing: onboardingTheme.linearOnboardingMetrics.buttonSpacing,
                    actionsSpacing: onboardingTheme.linearOnboardingMetrics.actionsSpacing
                ),
                message: AnyView(
                    Text(content.message)
                        .foregroundColor(onboardingTheme.colorPalette.textPrimary)
                        .font(onboardingTheme.typography.body)
                        .multilineTextAlignment(.center)
                ),
                content: AnyView(rows),
                showContent: $showContent,
                title: {
                    TypingText(content.title, startAnimating: $shouldStartTyping, onTypingFinished: { [reduceMotion] in
                        if reduceMotion {
                            showContent = true
                        } else {
                            withAnimation { showContent = true }
                        }
                    })
                    .foregroundColor(onboardingTheme.colorPalette.textPrimary)
                    .font(onboardingTheme.typography.title)
                    .multilineTextAlignment(.center)
                },
                actions: {
                    Button(action: startBrowsingAction) {
                        Text(content.primaryCTA)
                    }
                    .buttonStyle(onboardingTheme.primaryButtonStyle.style)
                }
            )
            .onBubbleVisibilityChanged(isVisible: $isVisible, shouldStartTyping: $shouldStartTyping, showContent: $showContent)
        }

        private var rows: some View {
            VStack(spacing: QuickSetupMetrics.rowSpacing) {
                ForEach(model.rows) { row in
                    QuickSetupRowView(row: row)
                }
            }
        }
    }

}

private enum QuickSetupMetrics {
    static let rowSpacing: CGFloat = 8
    static let contentSpacing: CGFloat = 12
    static let iconSize: CGFloat = 24
    static let horizontalPadding: CGFloat = 16
    static let verticalPadding: CGFloat = 12
    static let cornerRadius: CGFloat = 16
    static let borderWidth: CGFloat = 1
    // Matches the bordered rows on the Download Screen list.
    static let borderLightColor = Color.black.opacity(0.12)
    static let borderDarkColor = Color.white.opacity(0.12)
}

private struct QuickSetupRowView: View {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.onboardingTheme) private var onboardingTheme

    let row: QuickSetupRow

    var body: some View {
        HStack(spacing: QuickSetupMetrics.contentSpacing) {
            Image(uiImage: row.item.icon)
                .resizable()
                .aspectRatio(contentMode: .fit)
                .frame(width: QuickSetupMetrics.iconSize, height: QuickSetupMetrics.iconSize)

            Text(row.item.title)
                .font(onboardingTheme.typography.contextual.body)
                .foregroundColor(onboardingTheme.colorPalette.textPrimary)
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)

            if let value = row.value {
                Text(value)
                    .font(onboardingTheme.typography.contextual.body)
                    .foregroundColor(onboardingTheme.colorPalette.textSecondary)
                    .multilineTextAlignment(.trailing)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.horizontal, QuickSetupMetrics.horizontalPadding)
        .padding(.vertical, QuickSetupMetrics.verticalPadding)
        .frame(maxWidth: .infinity)
        .overlay {
            RoundedRectangle(cornerRadius: QuickSetupMetrics.cornerRadius)
                .strokeBorder(colorScheme == .light ? QuickSetupMetrics.borderLightColor : QuickSetupMetrics.borderDarkColor,
                              lineWidth: QuickSetupMetrics.borderWidth)
        }
        .accessibilityElement(children: .combine)
    }
}

private extension QuickSetupItem {

    var title: String {
        switch self {
        case .defaultBrowser: UserText.Onboarding.QuickSetup.defaultBrowserRow
        case .addToDock: UserText.Onboarding.QuickSetup.addToDockRow
        case .addressBarPosition: UserText.Onboarding.QuickSetup.addressBarPositionRow
        case .addressBarMode: UserText.Onboarding.QuickSetup.addressBarModeRow
        }
    }

    var icon: UIImage {
        switch self {
        case .defaultBrowser: DesignSystemImages.Color.Size24.defaultBrowserMobile
        case .addToDock: DesignSystemImages.Color.Size24.addToDock
        case .addressBarPosition: DesignSystemImages.Color.Size24.addressBarBottom
        case .addressBarMode: DesignSystemImages.Color.Size24.aiChat
        }
    }

}
