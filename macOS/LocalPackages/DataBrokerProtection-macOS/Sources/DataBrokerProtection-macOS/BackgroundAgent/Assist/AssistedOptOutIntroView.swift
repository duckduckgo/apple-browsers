//
//  AssistedOptOutIntroView.swift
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

import DataBrokerProtectionCore
import DesignResourcesKit
import DesignResourcesKitIcons
import SwiftUI
import SwiftUIExtensions

/// Fills the window before the attempt starts. It says what will happen and lets the user start or cancel.
@MainActor
struct AssistedOptOutIntroView: View {
    private static let copyWidth: CGFloat = 270
    private static let descriptionWidth: CGFloat = 250
    private static let illustrationWidth: CGFloat = 200
    /// Width over height of the start artwork.
    private static let illustrationAspectRatio: CGFloat = 245 / 225

    @Environment(\.designSystemPalette) private var palette
    @ObservedObject var session: AssistedOptOutSession
    let close: () -> Void
    let loadFavicon: @MainActor (AssistedOptOut.DataBroker) async -> Data?

    private var brokerName: String { session.broker.name }

    var body: some View {
        GeometryReader { proxy in
            ScrollView {
                HStack(alignment: .center, spacing: 14) {
                    copy
                    Image("AssistedOptOutStart", bundle: .module)
                        .resizable()
                        .frame(width: Self.illustrationWidth, height: Self.illustrationWidth / Self.illustrationAspectRatio)
                        .accessibilityHidden(true)
                }
                .padding(40)
                .frame(maxWidth: .infinity, minHeight: proxy.size.height)
            }
        }
    }

    private var copy: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 6) {
                Image(nsImage: DesignSystemImages.Color.Size96.duckDuckGo)
                    .resizable()
                    .frame(width: 66, height: 66)
                    .frame(width: 44, height: 44)
                    .accessibilityHidden(true)
                Image(nsImage: DesignSystemImages.Glyphs.Size16.chevronRight)
                    .renderingMode(.template)
                    .foregroundColor(Color(designSystemColor: .iconsTertiary, palette: palette))
                    .frame(width: 18, height: 18)
                    .accessibilityHidden(true)
                AssistedOptOutBrokerLogo(broker: session.broker, size: 44, loadFavicon: loadFavicon)
            }
            Text(AssistedOptOutText.readyToRemove(brokerName))
                .font(.system(size: 28))
                .tracking(-1)
                .lineSpacing(3)
                .foregroundColor(Color(designSystemColor: .textPrimary, palette: palette))
                .fixedSize(horizontal: false, vertical: true)
            Text(AssistedOptOutText.introDescription(brokerName))
                .font(.system(size: 14))
                .lineSpacing(3)
                .foregroundColor(Color(designSystemColor: .textPrimary, palette: palette))
                .fixedSize(horizontal: false, vertical: true)
                .frame(width: Self.descriptionWidth, alignment: .leading)
            HStack(spacing: 10) {
                Button(action: session.begin) { buttonLabel(AssistedOptOutText.startRequest) }
                    .buttonStyle(DefaultActionButtonStyle(enabled: true, topPadding: 10.5, bottomPadding: 10.5,
                                                          stateColors: .assistedOptOutAction(palette: palette), pillShape: true))
                Button(action: close) { buttonLabel(AssistedOptOutText.cancel) }
                    .buttonStyle(DismissActionButtonStyle(topPadding: 10.5, bottomPadding: 10.5, pillShape: true,
                                                         stateColors: .assistedOptOutDismiss(palette: palette)))
            }
            .fixedSize()
            Text(AssistedOptOutText.stopAnytime)
                .font(.system(size: 12))
                .foregroundColor(Color(designSystemColor: .textSecondary, palette: palette))
        }
        .frame(width: Self.copyWidth, alignment: .leading)
    }

    private func buttonLabel(_ title: String) -> some View {
        Text(title)
            .font(.system(size: 16, weight: .semibold))
            .padding(.horizontal, 12.5)
    }
}

extension ButtonStateColors {
    static func assistedOptOutAction(palette: ColorPalette) -> ButtonStateColors {
        .init(backgroundColor: Color(designSystemColor: .accentPrimary, palette: palette),
              textColor: Color(designSystemColor: .accentContentPrimary, palette: palette),
              hoveredBackgroundColor: Color(designSystemColor: .accentSecondary, palette: palette),
              pressedBackgroundColor: Color(designSystemColor: .accentTertiary, palette: palette),
              pressedTextColor: Color(designSystemColor: .accentContentTertiary, palette: palette))
    }

    static func assistedOptOutDismiss(palette: ColorPalette) -> ButtonStateColors {
        .init(backgroundColor: Color(designSystemColor: .controlsFillPrimary, palette: palette),
              textColor: Color(designSystemColor: .textPrimary, palette: palette),
              hoveredBackgroundColor: Color(designSystemColor: .controlsFillSecondary, palette: palette),
              pressedBackgroundColor: Color(designSystemColor: .controlsFillTertiary, palette: palette),
              pressedTextColor: Color(designSystemColor: .textSecondary, palette: palette))
    }
}
