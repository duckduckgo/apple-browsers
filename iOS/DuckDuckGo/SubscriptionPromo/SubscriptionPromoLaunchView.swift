//
//  SubscriptionPromoLaunchView.swift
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

import SwiftUI
import DesignResourcesKit
import DesignResourcesKitIcons
import DuckUI
import MetricBuilder

struct SubscriptionPromoLaunchView: View {
    @Environment(\.verticalSizeClass) private var verticalSizeClass
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    let title: String
    let message: AttributedString
    let ctaText: String
    let closeAction: () -> Void
    let ctaAction: () -> Void
    /// Above Extra Large: the height the prompt needs without scrolling.
    var onFittingHeightChange: (CGFloat) -> Void = { _ in }

    var body: some View {
        let horizontalPadding = Metrics.Container.horizontalPadding.build(v: verticalSizeClass, h: horizontalSizeClass)

        // The usual sheet can't fit larger text: the presenter grows the sheet to fit, and the content scrolls if it
        // still doesn't.
        Group {
            if dynamicTypeSize > .xLarge {
                LaunchPromptScrollingLayout(onFittingHeightChange: onFittingHeightChange) {
                    header
                } content: {
                    content(horizontalPadding: horizontalPadding)
                } footer: {
                    footer(horizontalPadding: horizontalPadding)
                }
                .frame(maxHeight: .infinity)
            } else {
                VStack(spacing: Metrics.Container.itemsVerticalSpacing) {
                    header
                    content(horizontalPadding: horizontalPadding)
                    footer(horizontalPadding: horizontalPadding)
                }
            }
        }
        .background(Color(designSystemColor: .surface))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("subscriptionPromoSheet")
    }

    private var header: some View {
        Header(action: closeAction)
            .padding(.top, Metrics.Header.verticalPadding)
            .padding(.horizontal, Metrics.Header.horizontalPadding)
    }

    private func content(horizontalPadding: CGFloat) -> some View {
        Content(title: title, message: message)
            // The DRK text styles read the text size once, so a change while the prompt is up needs a new view.
            .id(dynamicTypeSize)
            .padding(.horizontal, horizontalPadding)
            .padding(.bottom, SheetMetrics.contentBottomPadding)
    }

    private func footer(horizontalPadding: CGFloat) -> some View {
        Footer(ctaText: ctaText, dismissText: UserText.SubscriptionPromotionOnboarding.Buttons.Rebranding.skip, ctaAction: ctaAction, dismissAction: closeAction)
            .padding(.horizontal, horizontalPadding)
            .padding(.vertical, Metrics.Footer.verticalPadding)
    }
}

// MARK: - Inner Views

private extension SubscriptionPromoLaunchView {

    struct Header: View {
        let action: () -> Void

        var body: some View {
            HStack {
                Spacer()
                Button {
                    action()
                } label: {
                    Image(uiImage: DesignSystemImages.Glyphs.Size24.close)
                        .resizable()
                        .scaledToFit()
                        .frame(width: Metrics.Header.closeButtonSize, height: Metrics.Header.closeButtonSize)
                }
                .buttonStyle(CloseButtonStyle())
                .accessibilityIdentifier("subscriptionPromoCloseButton")
            }
        }
    }

    struct Content: View {
        @Environment(\.verticalSizeClass) private var verticalSizeClass
        @Environment(\.horizontalSizeClass) private var horizontalSizeClass

        let title: String
        let message: AttributedString

        var body: some View {
            VStack(spacing: SheetMetrics.contentSpacing) {
                let imageSize = Metrics.Content.imageSize.build(v: verticalSizeClass, h: horizontalSizeClass)

                Image(.subscriptionClock128)
                    .resizable()
                    .scaledToFit()
                    .frame(width: imageSize.width, height: imageSize.height)

                VStack(spacing: SheetMetrics.headerSpacing) {
                    Text(title)
                        .font(.system(size: 28, weight: .bold))
                        .multilineTextAlignment(.center)
                        .lineLimit(nil)
                        .minimumScaleFactor(0.7)
                        .fixedSize(horizontal: false, vertical: true)
                }

                Text(message)
                    .daxBodyRegular()
                    .foregroundColor(Color(designSystemColor: .textPrimary))
                    .multilineTextAlignment(.center)
                    .minimumScaleFactor(0.7)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    struct Footer: View {
        @Environment(\.verticalSizeClass) private var verticalSizeClass
        @Environment(\.horizontalSizeClass) private var horizontalSizeClass

        let ctaText: String
        let dismissText: String
        let ctaAction: () -> Void
        let dismissAction: () -> Void

        var body: some View {
            VStack(spacing: Metrics.Footer.itemsVerticalSpacing.build(v: verticalSizeClass, h: horizontalSizeClass)) {
                Button(ctaText, action: ctaAction)
                    .buttonStyle(PrimaryButtonStyle(compact: Metrics.Footer.buttonsCompact.build(v: verticalSizeClass, h: horizontalSizeClass)))

                Button(dismissText, action: dismissAction)
                    .buttonStyle(GhostButtonStyle(compact: Metrics.Footer.buttonsCompact.build(v: verticalSizeClass, h: horizontalSizeClass)))
            }
            .frame(maxWidth: Metrics.Footer.buttonMaxWidth.build(v: verticalSizeClass, h: horizontalSizeClass))
        }
    }
}

// MARK: - Metrics

private enum Metrics {

    enum Container {
        static let itemsVerticalSpacing: CGFloat = 0
        static let horizontalPadding = MetricBuilder<CGFloat>(iPhone: 24, iPad: 92).iPhone(landscape: 10)
    }

    enum Header {
        static let closeButtonSize: CGFloat = 24
        static let verticalPadding: CGFloat = 16
        static let horizontalPadding: CGFloat = 14
    }

    enum Content {
        static let imageSize = MetricBuilder<CGSize>(default: CGSize(width: 128, height: 96)).iPhone(landscape: .init(width: 96, height: 72))
    }

    enum Footer {
        static let verticalPadding: CGFloat = 24
        static let itemsVerticalSpacing = MetricBuilder<CGFloat>(default: 8).iPhone(landscape: 4)
        static let buttonsCompact = MetricBuilder<Bool>(default: false).landscape(true)
        static let buttonMaxWidth = MetricBuilder<CGFloat?>(default: nil).landscape(295)
    }
}

#Preview {
    SubscriptionPromoLaunchView(
        title: "Did you know?",
        message: AttributedString("DuckDuckGo also has an optional paid subscription, available with a VPN and advanced, private AI."),
        ctaText: "Learn More",
        closeAction: {},
        ctaAction: {}
    )
}
