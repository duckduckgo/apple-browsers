//
//  ExtensionsPasswordsEmptyStatePromoView.swift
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
import RemoteMessaging
import SwiftUI
import WebExtensions

/// Block under the Passwords panel empty state that offers to add a password manager extension, or points to the ones the catalog has.
struct ExtensionsPasswordsEmptyStatePromoView: View {

    let offer: PasswordManagerPromoOffer
    let onViewExtensions: () -> Void
    let onAddExtension: (ChromeWebStoreListing) -> Void

    @EnvironmentObject private var themeManager: ThemeManager
    @State private var imageLoader: RemoteMessagingImageLoading = RemoteMessagingImageLoader(dataProvider: RemoteMessagingImageLoader.defaultDataProvider,
                                                                                             cache: RemoteMessagingImageLoader.defaultCache)
    @State private var remoteIcon: NSImage?

    var body: some View {
        VStack(spacing: Metrics.dividerSpacing) {
            Rectangle()
                .fill(Color(designSystemColor: .surfaceDecorationPrimary, palette: palette))
                .frame(height: Metrics.dividerHeight)

            VStack(spacing: Metrics.captionSpacing) {
                Text(caption)
                    .font(.system(size: Metrics.captionFontSize))
                    .foregroundColor(Color(designSystemColor: .textSecondary, palette: palette))
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)

                switch offer {
                case .install(let listing, _):
                    button(maxWidth: .infinity) { onAddExtension(listing) }
                case .discover:
                    button(maxWidth: nil, action: onViewExtensions)
                }
            }
        }
    }

    private var caption: String {
        switch offer {
        case .install(let listing, _):
            UserText.extensionsPromoEmptyStateInstallCaption(extensionName: listing.shortName)
        case .discover:
            UserText.extensionsPromoDiscoverMessage
        }
    }

    private var palette: ColorPalette {
        themeManager.designColorPalette
    }

    // MARK: - Button

    private func button(maxWidth: CGFloat?, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: Metrics.buttonContentSpacing) {
                icon
                Text(UserText.extensionsPromoEmptyStateButton)
                    .font(.system(size: Metrics.buttonFontSize))
                    .lineLimit(1)
            }
            .foregroundColor(Color(designSystemColor: .textPrimary, palette: palette))
            .padding(.horizontal, Metrics.buttonHorizontalPadding)
            .frame(maxWidth: maxWidth)
            .frame(height: Metrics.buttonHeight)
            .background(buttonShape.fill(Color(designSystemColor: .controlsFillPrimary, palette: palette)))
            .contentShape(buttonShape)
        }
        .buttonStyle(.plain)
    }

    private var buttonShape: RoundedRectangle {
        RoundedRectangle(cornerRadius: Metrics.buttonCornerRadius)
    }

    // MARK: - Icon

    private var icon: some View {
        ZStack {
            if let extensionIcon {
                Image(nsImage: extensionIcon)
                    .resizable()
                    .aspectRatio(contentMode: .fit)
            } else {
                Image(nsImage: DesignSystemImages.Glyphs.Size16.extensions)
                    .renderingMode(.template)
            }
        }
        .frame(width: Metrics.iconSize, height: Metrics.iconSize)
        .task(id: extensionIconURL) {
            guard let extensionIconURL else { return }
            remoteIcon = try? await imageLoader.loadImage(from: extensionIconURL)
        }
    }

    /// The icon of the extension an install offer is about, once it has loaded.
    private var extensionIcon: NSImage? {
        extensionIconURL.flatMap { remoteIcon ?? imageLoader.cachedImage(for: $0) }
    }

    private var extensionIconURL: URL? {
        guard case .install(let listing, _) = offer else { return nil }
        return listing.iconURL
    }

    private enum Metrics {
        static let dividerHeight: CGFloat = 1
        static let dividerSpacing: CGFloat = 24
        static let captionFontSize: CGFloat = 11
        static let captionSpacing: CGFloat = 12
        static let buttonHeight: CGFloat = 32
        static let buttonCornerRadius: CGFloat = 20
        static let buttonHorizontalPadding: CGFloat = 16
        static let buttonContentSpacing: CGFloat = 6
        static let buttonFontSize: CGFloat = 13
        static let iconSize: CGFloat = 16
    }
}
