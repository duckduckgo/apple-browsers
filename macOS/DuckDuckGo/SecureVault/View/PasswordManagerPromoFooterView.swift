//
//  PasswordManagerPromoFooterView.swift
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
import SwiftUI

/// Passwords panel footer offering password manager extensions.
struct PasswordManagerPromoFooterView: View {

    @EnvironmentObject var themeManager: ThemeManager

    let onClick: () -> Void

    @State private var isHovered = false

    var body: some View {
        Button(action: onClick) {
            HStack(alignment: .top, spacing: 12) {
                Image(nsImage: DesignSystemImages.Color.Size96.extension)
                    .resizable()
                    .frame(width: 45, height: 45)
                    .offset(x: 0.74, y: 2.13)
                    .frame(width: 48, height: 48, alignment: .topLeading)

                HStack(spacing: 12) {
                    VStack(alignment: .leading, spacing: 5) {
                        Text(UserText.passwordManagerPromoTitle)
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundColor(Color(designSystemColor: .textPrimary, palette: palette))
                        Text(UserText.passwordManagerPromoSubtitle)
                            .font(.system(size: 13))
                            .foregroundColor(Color(designSystemColor: .textSecondary, palette: palette))
                    }
                    Spacer(minLength: 0)
                    Image(.chevronMediumRight16)
                        .resizable()
                        .frame(width: 16, height: 16)
                }
                .frame(maxHeight: .infinity)
            }
            .padding(EdgeInsets(top: 12, leading: 12, bottom: 12, trailing: 16))
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(Color(designSystemColor: isHovered ? .containerFillSecondary : .containerFillTertiary, palette: palette))
            .overlay(alignment: .top) {
                Rectangle()
                    .fill(Color(designSystemColor: .surfaceDecorationPrimary, palette: palette))
                    .frame(height: 1)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
    }

    private var palette: DesignResourcesKit.ColorPalette {
        themeManager.designColorPalette
    }
}
