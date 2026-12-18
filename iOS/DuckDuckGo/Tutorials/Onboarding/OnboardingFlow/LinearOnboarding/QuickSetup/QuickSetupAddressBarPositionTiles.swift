//
//  QuickSetupAddressBarPositionTiles.swift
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
import Onboarding
import SwiftUI

/// Top and bottom phone tiles side by side. Each tap saves the position, like the stacked onboarding picker.
struct QuickSetupAddressBarPositionTiles: View {
    @ObservedObject var viewModel: OnboardingAddressBarPositionPickerViewModel

    var body: some View {
        HStack(alignment: .top, spacing: 0) {
            ForEach(viewModel.items, id: \.type) { item in
                Tile(position: item.type, isSelected: item.isSelected) {
                    viewModel.setAddressBar(position: item.type)
                }
                .frame(maxWidth: .infinity)
            }
        }
    }
}

private enum TileMetrics {
    static let labelTopPadding: CGFloat = 5
    static let indicatorTopPadding: CGFloat = 8
}

private struct Tile: View {
    @Environment(\.onboardingTheme) private var onboardingTheme

    let position: AddressBarPosition
    let isSelected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(spacing: 0) {
                position.tileImage(isSelected: isSelected)
                    .accessibilityHidden(true)

                Text(title)
                    .font(onboardingTheme.typography.small)
                    .foregroundColor(onboardingTheme.colorPalette.textPrimary)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, TileMetrics.labelTopPadding)

                OnboardingRebranding.RadioIndicator(isSelected: isSelected, accentColor: Color(designSystemColor: .accentPrimary))
                    .accessibilityHidden(true)
                    .padding(.top, TileMetrics.indicatorTopPadding)
            }
            .frame(maxWidth: .infinity)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    private var title: String {
        switch position {
        case .top: UserText.Onboarding.AddressBarPosition.topTitle
        case .bottom: UserText.Onboarding.AddressBarPosition.bottomTitle
        }
    }
}

private extension AddressBarPosition {

    func tileImage(isSelected: Bool) -> Image {
        typealias Images = OnboardingRebrandingImages.AddressBarPosition
        switch self {
        case .top: return isSelected ? Images.topSelected : Images.topUnselected
        case .bottom: return isSelected ? Images.bottomSelected : Images.bottomUnselected
        }
    }
}
