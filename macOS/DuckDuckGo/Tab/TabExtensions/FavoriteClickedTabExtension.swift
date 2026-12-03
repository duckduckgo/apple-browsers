//
//  FavoriteClickedTabExtension.swift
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

import Combine
import Foundation

/// Reports a favorite click when the tab loads a site opened from a favorite: on the New Tab Page,
/// in the bookmarks bar, menu or list, or from a favorite's context menu.
final class FavoriteClickedTabExtension {
    private var cancellable: AnyCancellable?

    init(contentPublisher: some Publisher<Tab.TabContent, Never>, metric: FavoriteClickedExperimentMetricProtocol) {
        cancellable = contentPublisher.sink { content in
            guard case .bookmark(isFavorite: true) = content.source else { return }
            metric.recordFavoriteOpened()
        }
    }
}

protocol FavoriteClickedTabExtensionProtocol: AnyObject {}

extension FavoriteClickedTabExtension: TabExtension, FavoriteClickedTabExtensionProtocol {
    typealias PublicProtocol = FavoriteClickedTabExtensionProtocol
    func getPublicProtocol() -> PublicProtocol { self }
}
