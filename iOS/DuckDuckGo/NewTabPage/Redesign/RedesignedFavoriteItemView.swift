//
//  RedesignedFavoriteItemView.swift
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
import SwiftUI
import UIComponents

struct RedesignedFavoriteItemView: View {
    let favorite: Favorite
    let faviconLoading: FavoritesFaviconLoading?
    let isEditable: Bool
    let onMenuAction: ((MenuAction) -> Void)?

    var body: some View {
        RedesignedFavoriteTileView(title: favorite.title) {
            RedesignedFavoriteIconView(favorite: favorite, faviconLoading: faviconLoading)
                .if(isEditable) {
                    $0.contextMenuWithPreviewIfAvailable {
                        contextMenuItems()
                    } preview: {
                        RedesignedFavoriteIconView(favorite: favorite, faviconLoading: faviconLoading)
                            .background(Color(designSystemColor: .background))
                            .clipShape(RedesignedFavoriteTileMetrics.tileShape)
                    }
                }
        }
        .accessibilityElement()
        .accessibilityAddTraits(.isButton)
        .accessibilityLabel("\(favorite.title). \(UserText.favorite)")
    }

    private func contextMenuItems() -> some View {
        Section(favorite.menuTitle) {
            Button {
                onMenuAction?(.edit)
            } label: {
                Label {
                    Text(UserText.favoriteMenuEdit)
                } icon: {
                    Image(uiImage: DesignSystemImages.Glyphs.Size24.edit)
                }
            }

            Button {
                onMenuAction?(.delete)
            } label: {
                Label {
                    Text(UserText.favoriteMenuRemove)
                } icon: {
                    Image(uiImage: DesignSystemImages.Glyphs.Size24.favoriteRemove)
                }
            }
        }
    }
}

extension RedesignedFavoriteItemView {
    enum MenuAction {
        case edit
        case delete
    }
}

/// Keeps the favicon inside a rounded rectangle tile without cropping the site's artwork.
struct RedesignedFavoriteIconView: View {
    let favorite: Favorite
    let faviconLoading: FavoritesFaviconLoading?

    var body: some View {
        FavoriteIconView(favorite: favorite, faviconLoading: faviconLoading, showsFaviconSurface: false, cornerRadius: Metrics.sourceCornerRadius)
            .frame(width: Metrics.sourceIconSize, height: Metrics.sourceIconSize)
            .scaleEffect(Metrics.faviconSize / Metrics.sourceIconSize)
            .frame(width: Metrics.faviconSize, height: Metrics.faviconSize)
            .frame(width: Metrics.tileSize, height: Metrics.tileSize)
            .background(RedesignedFavoriteTileMetrics.tileShape.fill(Color(designSystemColor: .controlsFillPrimary)))
            .contentShape(RedesignedFavoriteTileMetrics.tileShape)
            .contentShape([.contextMenuPreview, .dragPreview], RedesignedFavoriteTileMetrics.tileShape)
    }
}

private enum Metrics {
    static let sourceIconSize: CGFloat = 64
    static let tileSize = RedesignedFavoriteTileMetrics.tileSize
    static let faviconInset: CGFloat = 4
    static let faviconSize = tileSize - 2 * faviconInset
    static let faviconCornerRadius = RedesignedFavoriteTileMetrics.cornerRadius - faviconInset
    static let sourceCornerRadius = faviconCornerRadius * sourceIconSize / faviconSize
}
