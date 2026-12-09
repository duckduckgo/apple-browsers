//
//  PasswordManagerPromoMenuItemView.swift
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
import WebExtensions

/// App menu card offering to add the password manager the user had in another browser.
struct PasswordManagerPromoMenuItemView: View {

    @EnvironmentObject var themeManager: ThemeManager

    let listing: ChromeWebStoreListing
    let browserName: String
    let onClick: () -> Void
    let onDismiss: () -> Void

    @State private var isHovered = false
    @State private var imageLoader: RemoteMessagingImageLoading = RemoteMessagingImageLoader(dataProvider: RemoteMessagingImageLoader.defaultDataProvider,
                                                                                             cache: RemoteMessagingImageLoader.defaultCache)
    @State private var remoteIcon: NSImage?

    var body: some View {
        Button(action: onClick) {
            HStack(alignment: .top, spacing: Metrics.contentSpacing) {
                Image(nsImage: icon)
                    .resizable()
                    .aspectRatio(contentMode: .fit)
                    .frame(width: Metrics.iconSize, height: Metrics.iconSize)

                VStack(alignment: .leading, spacing: Metrics.labelSpacing) {
                    Text(String(format: UserText.passwordManagerInstallMenuPromoTitle, listing.name))
                        .font(.system(size: Metrics.titleFontSize))
                        .tracking(Metrics.titleTracking)
                        .foregroundColor(Color(designSystemColor: .textPrimary, palette: palette))
                    Text(String(format: UserText.passwordManagerInstallMenuPromoSubtitle, browserName))
                        .font(.system(size: Metrics.subtitleFontSize))
                        .foregroundColor(Color(designSystemColor: .textSecondary, palette: palette))
                }
                .lineLimit(1)
                .frame(maxWidth: .infinity, alignment: .leading)

                // Room for the close button, which sits above the card.
                Color.clear
                    .frame(width: Metrics.closeButtonSize, height: Metrics.closeButtonSize)
            }
            .padding(Metrics.cardPadding)
            .background(Color(designSystemColor: isHovered ? .controlsFillSecondary : .controlsFillPrimary, palette: palette))
            .clipShape(RoundedRectangle(cornerRadius: Metrics.cornerRadius))
            .contentShape(RoundedRectangle(cornerRadius: Metrics.cornerRadius))
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
        // Outside the card button, so dismissing doesn't also trigger the card.
        .overlay(alignment: .topTrailing) {
            CloseButton(icon: DesignSystemImages.Glyphs.Size16.closeSmall,
                        size: Metrics.closeButtonSize,
                        backgroundColorOnHover: Color(designSystemColor: .controlsFillSecondary, palette: palette),
                        action: onDismiss)
            .frame(width: Metrics.closeButtonSize, height: Metrics.closeButtonSize)
            .padding(Metrics.cardPadding)
        }
        .task(id: listing.iconURL) {
            guard let iconURL = listing.iconURL else { return }
            remoteIcon = try? await imageLoader.loadImage(from: iconURL)
        }
    }

    private var palette: DesignResourcesKit.ColorPalette {
        themeManager.designColorPalette
    }

    private struct Metrics {
        static let cardPadding: CGFloat = 12
        static let cornerRadius: CGFloat = 12
        static let contentSpacing: CGFloat = 8
        static let labelSpacing: CGFloat = 6
        static let iconSize: CGFloat = 16
        static let closeButtonSize: CGFloat = 16
        static let titleFontSize: CGFloat = 13
        static let titleTracking: CGFloat = -0.08
        static let subtitleFontSize: CGFloat = 12
        /// The design's 4pt margin, plus the menu's own 5pt inset at the sides.
        static let menuItemHorizontalInset: CGFloat = 9
        static let menuItemVerticalInset: CGFloat = 4
    }

    /// Downloaded, else cached, else the extensions glyph.
    private var icon: NSImage {
        remoteIcon ?? listing.iconURL.flatMap(imageLoader.cachedImage(for:)) ?? DesignSystemImages.Glyphs.Size16.extensions
    }
}

extension PasswordManagerPromoMenuItemView {

    /// Hosts the card with the insets it needs as an `NSMenuItem` view.
    func embeddedInMenuItemView(themeManager: ThemeManager) -> NSView {
        let hostingView = NSHostingView(rootView: self
            .padding(.horizontal, Metrics.menuItemHorizontalInset)
            .padding(.vertical, Metrics.menuItemVerticalInset)
            .environmentObject(themeManager))
        hostingView.frame.size = hostingView.fittingSize
        hostingView.autoresizingMask = [.width]
        return hostingView
    }
}
