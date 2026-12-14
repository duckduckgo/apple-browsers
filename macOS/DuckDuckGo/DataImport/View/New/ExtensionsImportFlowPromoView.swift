//
//  ExtensionsImportFlowPromoView.swift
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

import BrowserServicesKit
import DesignResourcesKit
import DesignResourcesKitIcons
import RemoteMessaging
import SwiftUI
import SwiftUIExtensions
import WebExtensions

/// Row in the Import Summary that offers to add the password manager extension detected in the imported browser.
struct ExtensionsImportFlowPromoView: View {

    let listing: ChromeWebStoreListing
    let browser: DataImport.Source
    let onAdd: () -> Void

    @Environment(\.designSystemPalette) private var palette
    @State private var imageLoader: RemoteMessagingImageLoading = RemoteMessagingImageLoader(dataProvider: RemoteMessagingImageLoader.defaultDataProvider,
                                                                                             cache: RemoteMessagingImageLoader.defaultCache)
    @State private var remoteIcon: NSImage?

    var body: some View {
        Button(action: onAdd) {
            HStack(spacing: Metrics.contentSpacing) {
                icon

                VStack(alignment: .leading, spacing: Metrics.textSpacing) {
                    Text(UserText.extensionsImportPromoTitle(extensionName: listing.shortName))
                        .font(.system(size: Metrics.fontSize, weight: .semibold))
                        .foregroundColor(Color(designSystemColor: .textPrimary, palette: palette))
                        .multilineText()
                    Text(UserText.extensionsImportPromoMessage(extensionName: listing.shortName, browserName: browser.importSourceName))
                        .font(.system(size: Metrics.fontSize))
                        .foregroundColor(Color(designSystemColor: .textSecondary, palette: palette))
                        .multilineText()
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                Image(nsImage: DesignSystemImages.Glyphs.Size16.openIn)
                    .renderingMode(.template)
                    .foregroundColor(Color(designSystemColor: .iconsSecondary, palette: palette))
            }
            .padding(.leading, Metrics.leadingPadding)
            .padding(.trailing, Metrics.trailingPadding)
            .padding(.vertical, Metrics.verticalPadding)
            .background(rowShape.fill(Color(designSystemColor: .containerFillTertiary, palette: palette)))
            .contentShape(rowShape)
        }
        .buttonStyle(.plain)
    }

    private var rowShape: RoundedRectangle {
        RoundedRectangle(cornerRadius: Metrics.cornerRadius)
    }

    // MARK: - Icon

    private var icon: some View {
        Image(nsImage: extensionIcon ?? DesignSystemImages.Color.Size128.extensionFeature)
            .resizable()
            .aspectRatio(contentMode: .fit)
            .frame(width: Metrics.iconSize, height: Metrics.iconSize)
            .frame(width: Metrics.iconSlotSize, height: Metrics.iconSlotSize)
            .task(id: listing.iconURL) {
                guard let iconURL = listing.iconURL else { return }
                remoteIcon = try? await imageLoader.loadImage(from: iconURL)
            }
    }

    /// The extension's icon, once it has loaded.
    private var extensionIcon: NSImage? {
        listing.iconURL.flatMap { remoteIcon ?? imageLoader.cachedImage(for: $0) }
    }

    private enum Metrics {
        static let cornerRadius: CGFloat = 12
        static let leadingPadding: CGFloat = 12
        static let trailingPadding: CGFloat = 16
        static let verticalPadding: CGFloat = 12
        static let contentSpacing: CGFloat = 12
        static let iconSlotSize: CGFloat = 48
        static let iconSize: CGFloat = 32
        static let fontSize: CGFloat = 13
        static let textSpacing: CGFloat = 5
    }
}
