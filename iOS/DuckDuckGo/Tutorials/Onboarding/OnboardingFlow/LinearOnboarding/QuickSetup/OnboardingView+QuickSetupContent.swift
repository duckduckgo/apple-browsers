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

import DesignResourcesKit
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
            VStack(spacing: 0) {
                ForEach(Array(model.rows.enumerated()), id: \.element.id) { index, row in
                    if index > 0 {
                        Rectangle()
                            .fill(Color(singleUseColor: .rebranding(.decorationPrimary)))
                            .frame(height: QuickSetupMetrics.dividerHeight)
                            .padding(.vertical, QuickSetupMetrics.dividerSpacing)
                    }
                    QuickSetupRowView(row: row, action: row.isTappable ? { model.rowTapped(row.item) } : nil)
                }
            }
        }
    }

}

private enum QuickSetupMetrics {
    static let contentSpacing: CGFloat = 12
    static let chevronSpacing: CGFloat = 8
    static let iconSize: CGFloat = 24
    static let verticalPadding: CGFloat = 10.5
    static let dividerHeight: CGFloat = 1
    static let dividerSpacing: CGFloat = 8
    static let statusDotSize: CGFloat = 8
    static let statusDotSpacing: CGFloat = 4
}

private struct QuickSetupRowView: View {
    @Environment(\.onboardingTheme) private var onboardingTheme

    let row: QuickSetupRow
    let action: (() -> Void)?

    var body: some View {
        if let action {
            Button(action: action) {
                content
            }
            .buttonStyle(.plain)
        } else {
            content
        }
    }

    private var content: some View {
        HStack(spacing: QuickSetupMetrics.contentSpacing) {
            Image(uiImage: row.item.icon)
                .resizable()
                .aspectRatio(contentMode: .fit)
                .frame(width: QuickSetupMetrics.iconSize, height: QuickSetupMetrics.iconSize)

            Text(row.item.title)
                .font(onboardingTheme.typography.rowDetails)
                .foregroundColor(onboardingTheme.colorPalette.textPrimary)
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)

            HStack(spacing: QuickSetupMetrics.chevronSpacing) {
                if let value = row.value {
                    HStack(spacing: QuickSetupMetrics.statusDotSpacing) {
                        if let status = row.status {
                            Circle()
                                .fill(status.dotColor)
                                .frame(width: QuickSetupMetrics.statusDotSize, height: QuickSetupMetrics.statusDotSize)
                        }
                        Text(value)
                            .font(onboardingTheme.typography.rowDetails)
                            .foregroundColor(Color(designSystemColor: .textSecondary))
                            .multilineTextAlignment(.trailing)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }

                if action != nil {
                    Image(systemName: "chevron.forward")
                        .font(Font.system(.footnote).weight(.bold))
                        .foregroundColor(Color(designSystemColor: .iconsTertiary))
                        .accessibilityHidden(true)
                }
            }
        }
        .padding(.vertical, QuickSetupMetrics.verticalPadding)
        .frame(maxWidth: .infinity)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}

private extension QuickSetupRowStatus {

    var dotColor: Color {
        switch self {
        case .on: Color(designSystemColor: .alertGreen)
        case .off: Color(singleUseColor: .rebranding(.decorationPrimary))
        }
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
        case .addToDock: DesignSystemImages.Color.Size24.addToHome
        case .addressBarPosition: DesignSystemImages.Color.Size24.navTop
        case .addressBarMode: DesignSystemImages.Color.Size24.aiGeneral
        }
    }

}
