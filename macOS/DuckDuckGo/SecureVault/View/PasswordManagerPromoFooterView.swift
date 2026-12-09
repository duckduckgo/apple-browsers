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
import PreferencesUI_macOS
import RemoteMessaging
import SwiftUI

/// Passwords panel footer offering password manager extensions.
struct PasswordManagerPromoFooterView: View {

    @EnvironmentObject var themeManager: ThemeManager

    let offer: PasswordManagerPromoOffer
    let onClick: () -> Void
    let onDismiss: () -> Void

    @State private var isHovered = false
    @State private var imageLoader: RemoteMessagingImageLoading = RemoteMessagingImageLoader(dataProvider: RemoteMessagingImageLoader.defaultDataProvider,
                                                                                             cache: RemoteMessagingImageLoader.defaultCache)
    @State private var remoteIcon: NSImage?

    var body: some View {
        Button(action: onClick) {
            HStack(alignment: .top, spacing: 12) {
                icon
                    .frame(width: 48, height: 48, alignment: .topLeading)

                HStack(spacing: 12) {
                    VStack(alignment: .leading, spacing: 5) {
                        Text(title)
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundColor(Color(designSystemColor: .textPrimary, palette: palette))
                        Text(subtitle)
                            .font(.system(size: 13))
                            .foregroundColor(Color(designSystemColor: .textSecondary, palette: palette))
                    }
                    Spacer(minLength: 0)
                    trailingAccessory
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
        // Outside the banner button, so dismissing doesn't also trigger the banner.
        .overlay(alignment: .trailing) {
            if case .install = offer {
                CloseButton(icon: NSImage(resource: .close),
                            size: 24,
                            backgroundColorOnHover: Color(designSystemColor: .controlsFillSecondary, palette: palette),
                            action: onDismiss)
                .padding(.trailing, 16)
            }
        }
        .task(id: iconURL) {
            guard let iconURL else { return }
            remoteIcon = try? await imageLoader.loadImage(from: iconURL)
        }
    }

    private var palette: DesignResourcesKit.ColorPalette {
        themeManager.designColorPalette
    }
}

private extension PasswordManagerPromoFooterView {

    @ViewBuilder
    var icon: some View {
        if let listingIcon {
            Image(nsImage: listingIcon)
                .resizable()
                .aspectRatio(contentMode: .fit)
                .frame(width: 32, height: 32)
                .offset(x: 8, y: 8)
        } else {
            Image(nsImage: DesignSystemImages.Color.Size96.extension)
                .resizable()
                .frame(width: 45, height: 45)
                .offset(x: 0.74, y: 2.13)
        }
    }

    /// Downloaded, else cached; `nil` shows the extension image instead.
    var listingIcon: NSImage? {
        remoteIcon ?? iconURL.flatMap(imageLoader.cachedImage(for:))
    }

    var iconURL: URL? {
        guard case .install(let listing, _) = offer else { return nil }
        return listing.iconURL
    }

    /// The install offer leaves this slot empty for the close button, which sits above it.
    @ViewBuilder
    var trailingAccessory: some View {
        switch offer {
        case .install:
            Color.clear
                .frame(width: 24, height: 24)
        case .discover:
            Image(.chevronMediumRight16)
                .resizable()
                .frame(width: 16, height: 16)
        }
    }

    var title: String {
        switch offer {
        case .install(let listing, let source):
            String(format: UserText.passwordManagerInstallPromoTitle, listing.name, source.importSourceName)
        case .discover:
            UserText.passwordManagerPromoTitle
        }
    }

    var subtitle: String {
        switch offer {
        case .install:
            UserText.passwordManagerInstallPromoSubtitle
        case .discover:
            UserText.passwordManagerPromoSubtitle
        }
    }
}
