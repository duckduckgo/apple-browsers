//
//  ExtensionsPasswordSettingsPromoView.swift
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
import SwiftUIExtensions
import WebExtensions

/// Card in Passwords & Autofill settings that offers to add a password manager extension, or points to the ones the catalog has.
struct ExtensionsPasswordSettingsPromoView: View {

    let offer: PasswordManagerPromoOffer
    let onViewExtensions: () -> Void
    let onAddExtension: (ChromeWebStoreListing) -> Void
    let onDismiss: () -> Void

    @Environment(\.designSystemPalette) private var palette
    @State private var imageLoader: RemoteMessagingImageLoading = RemoteMessagingImageLoader(dataProvider: RemoteMessagingImageLoader.defaultDataProvider,
                                                                                             cache: RemoteMessagingImageLoader.defaultCache)
    @State private var remoteIcon: NSImage?

    var body: some View {
        HStack(alignment: .top, spacing: Metrics.contentSpacing) {
            illustration

            VStack(alignment: .leading, spacing: Metrics.textSpacing) {
                Text(title)
                    .font(.system(size: Metrics.fontSize, weight: .semibold))
                    .foregroundColor(Color(designSystemColor: .textPrimary, palette: palette))
                    .multilineText()
                Text(message)
                    .foregroundColor(Color(designSystemColor: .textSecondary, palette: palette))
                    .multilineText()
                buttons
                    .padding(.top, Metrics.buttonsTopPadding)
            }
            // Keeps the text clear of the close button.
            .padding(.trailing, Metrics.textTrailingPadding)
        }
        .padding(Metrics.padding)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(cardShape.fill(Color(designSystemColor: .containerFillPrimary, palette: palette)))
        .overlay(cardShape.strokeBorder(Color(designSystemColor: .surfaceDecorationPrimary, palette: palette), lineWidth: Metrics.borderWidth))
        .overlay(alignment: .topTrailing) {
            CloseButton(icon: NSImage(resource: .close), size: Metrics.closeButtonSize, action: onDismiss)
                .padding(Metrics.closeButtonPadding)
        }
    }

    private var cardShape: RoundedRectangle {
        RoundedRectangle(cornerRadius: Metrics.cornerRadius)
    }

    // MARK: - Text

    private var title: String {
        switch offer {
        case .install(let listing, let browser):
            UserText.extensionsPromoInstallTitle(extensionName: listing.name, browserName: browser.importSourceName)
        case .discover:
            UserText.extensionsPromoDiscoverTitle
        }
    }

    private var message: String {
        switch offer {
        case .install: UserText.extensionsPromoInstallMessage
        case .discover: UserText.extensionsPromoDiscoverMessage
        }
    }

    // MARK: - Illustration

    private var illustration: some View {
        ZStack {
            if let extensionIcon {
                Image(nsImage: extensionIcon)
                    .resizable()
                    .aspectRatio(contentMode: .fit)
                    .frame(width: Metrics.extensionIconSize, height: Metrics.extensionIconSize)
            } else {
                Image(nsImage: DesignSystemImages.Color.Size128.extensionFeature)
            }
        }
        .frame(width: Metrics.illustrationSize.width, height: Metrics.illustrationSize.height)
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

    // MARK: - Buttons

    @ViewBuilder
    private var buttons: some View {
        switch offer {
        case .install(let listing, _):
            HStack(spacing: Metrics.buttonSpacing) {
                Button(UserText.notNow, action: onDismiss)
                    .buttonStyle(DismissActionButtonStyle(stateColors: .themedDismissButton))
                primaryButton(UserText.extensionsPromoInstallButton) {
                    onAddExtension(listing)
                }
            }
        case .discover:
            primaryButton(UserText.extensionsPromoDiscoverButton, action: onViewExtensions)
        }
    }

    private func primaryButton(_ title: String, action: @escaping () -> Void) -> some View {
        Button(title, action: action)
            .buttonStyle(DefaultActionButtonStyle(enabled: true, stateColors: .themedActionButton))
    }

    private enum Metrics {
        static let padding: CGFloat = 20
        static let cornerRadius: CGFloat = 24
        static let borderWidth: CGFloat = 1
        static let contentSpacing: CGFloat = 20
        static let illustrationSize = CGSize(width: 64, height: 48)
        static let extensionIconSize: CGFloat = 40
        static let fontSize: CGFloat = 13
        static let textSpacing: CGFloat = 4
        static let textTrailingPadding: CGFloat = 16
        static let buttonsTopPadding: CGFloat = 12
        static let buttonSpacing: CGFloat = 10
        static let closeButtonSize: CGFloat = 16
        static let closeButtonPadding: CGFloat = 12
    }
}
