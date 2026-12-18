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
            .sheet(item: $model.presentedSheet) { sheet in
                Group {
                    switch sheet {
                    case .addToDock:
                        QuickSetupSheetContainer(
                            title: UserText.AddToDockOnboarding.Tutorial.title,
                            footnote: nil
                        ) {
                            QuickSetupAddToDockTutorial()
                        }
                    case .addressBarPosition:
                        QuickSetupSheetContainer(
                            title: UserText.Onboarding.QuickSetup.addressBarPositionSheetTitle,
                            footnote: UserText.Onboarding.QuickSetup.addressBarPositionSheetFootnote
                        ) {
                            QuickSetupAddressBarPositionTiles(viewModel: model.addressBarPositionPickerViewModel)
                        }
                    case .addressBarMode:
                        QuickSetupAddressBarModeSheet(viewModel: model.searchExperiencePickerViewModel)
                    }
                }
                .applyOnboardingTheme(.rebranding2026, stepProgressTheme: .rebranding2026)
            }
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
            Image(uiImage: row.icon.image)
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

}

private extension QuickSetupRowIcon {

    var image: UIImage {
        switch self {
        case .defaultBrowser: DesignSystemImages.Color.Size24.defaultBrowserMobile
        case .addToDock: DesignSystemImages.Color.Size24.addToHome
        case .addressBarTop: DesignSystemImages.Color.Size24.navTop
        case .addressBarBottom: DesignSystemImages.Color.Size24.navBottom
        case .addressBarMode: DesignSystemImages.Color.Size24.aiGeneral
        }
    }

}

private enum QuickSetupSheetMetrics {
    static let horizontalPadding: CGFloat = 24
    static let bottomPadding: CGFloat = 24
    static let spacing: CGFloat = 24
    static let footnoteBottomPadding: CGFloat = 12
    static let closeButtonPadding: CGFloat = 16
    static let closeButtonSize: CGFloat = 44
    static let closeButtonToTitle: CGFloat = 10
    static let topPadding = closeButtonPadding + closeButtonSize + closeButtonToTitle
    static let addToDockMessageToVideoSpacing: CGFloat = 16
}

private struct QuickSetupAddToDockTutorial: View {
    @Environment(\.onboardingTheme) private var onboardingTheme

    var body: some View {
        VStack(spacing: QuickSetupSheetMetrics.addToDockMessageToVideoSpacing) {
            Text(UserText.AddToDockOnboarding.Tutorial.message)
                .font(onboardingTheme.typography.body)
                .foregroundColor(onboardingTheme.colorPalette.textPrimary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)

            // The video is drawn for a 321 pt frame; wider sheets, like iPad's, would stretch it.
            OnboardingView.AddToDockTutorialVideo()
                .frame(maxWidth: OnboardingView.AddToDockTutorialVideo.designWidth)
        }
    }
}

private struct QuickSetupAddressBarModeSheet: View {
    @ObservedObject var viewModel: OnboardingSearchExperiencePickerViewModel

    var body: some View {
        QuickSetupSheetContainer(
            title: UserText.Onboarding.QuickSetup.addressBarModeSheetTitle,
            footnote: UserText.Onboarding.SearchExperience.footer
        ) {
            OnboardingView.OnboardingSearchExperiencePicker(isDuckAISelected: viewModel.isSearchAndAIChatEnabled)
        }
    }
}

/// The content saves its own changes as the user makes them, so Done, the close button and a swipe down all just close the sheet.
private struct QuickSetupSheetContainer<Content: View>: View {
    @Environment(\.onboardingTheme) private var onboardingTheme
    @Environment(\.dismiss) private var dismiss

    @State private var contentHeight: CGFloat = 0

    let title: String
    let footnote: String?
    @ViewBuilder let content: () -> Content

    var body: some View {
        Group {
            // A scroll view takes the drag that would swipe the sheet down, so it's used only when large text doesn't fit.
            if #available(iOS 16.0, *) {
                ViewThatFits(in: .vertical) {
                    layout
                    ScrollView { layout }
                }
            } else {
                ScrollView { layout }
            }
        }
        .overlay(alignment: .topTrailing) {
            Button(action: { dismiss() }) {
                Image(uiImage: DesignSystemImages.Glyphs.Size24.close)
            }
            .buttonStyle(GlassCloseButtonStyle.sheet)
            .accessibilityLabel(UserText.keyCommandClose)
            .padding([.top, .trailing], QuickSetupSheetMetrics.closeButtonPadding)
        }
        .background(Color(designSystemColor: .backgroundSheets).ignoresSafeArea())
        .fittedDetent(height: contentHeight)
    }

    private var windowBottomSafeArea: CGFloat {
        // On iPad the sheet floats above the window's bottom edge, so none of the window's inset is inside it.
        guard UIDevice.current.userInterfaceIdiom == .phone else { return 0 }
        return UIApplication.shared.firstKeyWindow?.safeAreaInsets.bottom ?? 0
    }

    private var layout: some View {
        VStack(spacing: QuickSetupSheetMetrics.spacing) {
            Text(title)
                .font(onboardingTheme.typography.title)
                .foregroundColor(onboardingTheme.colorPalette.textPrimary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)

            content()

            if let footnote {
                Text(footnote)
                    .font(onboardingTheme.typography.small)
                    .foregroundColor(Color(designSystemColor: .textSecondary))
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.bottom, QuickSetupSheetMetrics.footnoteBottomPadding)
            }

            Button(action: { dismiss() }) {
                Text(UserText.navigationTitleDone)
            }
            .buttonStyle(onboardingTheme.primaryButtonStyle.style)
        }
        .padding(.horizontal, QuickSetupSheetMetrics.horizontalPadding)
        .padding(.top, QuickSetupSheetMetrics.topPadding)
        // The sheet keeps the home indicator area below the content, so that space counts toward the bottom padding.
        // It's read from the window: the sheet's own inset changes with its detent, which follows this content's height.
        .padding(.bottom, max(QuickSetupSheetMetrics.bottomPadding - windowBottomSafeArea, 0))
        .background(GeometryReader { proxy in
            Color.clear.onAppear { contentHeight = proxy.size.height }
                .onChange(of: proxy.size.height) { contentHeight = $0 }
        })
    }
}

private extension View {

    @ViewBuilder
    func fittedDetent(height: CGFloat) -> some View {
        if #available(iOS 16.0, *), height > 0 {
            presentationDetents([.height(height)])
        } else {
            self
        }
    }

}
