//
//  BookmarksModelsErrorHandling.swift
//  DuckDuckGo
//
//  Copyright © 2022 DuckDuckGo. All rights reserved.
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

import AppExtensionTelemetry
import Bookmarks
import Common
import Foundation
import Persistence
import PixelKit

public class BookmarksModelsErrorHandling: EventMapping<BookmarksModelError> {

    public init() {
        super.init { event, error, _, _ in
            let name: String
            var params = [String: String]()
            switch event {

            case .bookmarkFolderExpected:
                name = "m_d_bookmark_folder_expected"
            case .bookmarksListIndexNotMatchingBookmark:
                name = "m_d_bookmarks_list_index_not_matching_bookmark"
            case .bookmarksListMissingFolder:
                name = "m_d_bookmarks_list_missing_folder"
            case .editorNewParentMissing:
                name = "m_d_bookmarks_editor_new_parent_missing"
            case .favoritesListIndexNotMatchingBookmark:
                name = "m_d_favorites_list_index_not_matching_bookmark"
            case .fetchingRootItemFailed(let model):
                name = "m_d_bookmarks_fetching_root_item_failed_\(model.rawValue)"
            case .indexOutOfRange(let model):
                name = "m_d_bookmarks_index_out_of_range_\(model.rawValue)"
            case .saveFailed(let model):
                name = "m_d_bookmarks_view_model_save_failed_\(model.rawValue)"

                if let error = error as? NSError {
                    let processedErrors = CoreDataErrorsParser.parse(error: error)
                    params = processedErrors.errorPixelParameters
                }

            case .missingParent(let object):
                name = "m_d_bookmark_model_missing_parent_\(object.rawValue)"
            }

            let pixel = LegacyNamedPixel(name: name)
            if let error {
                PixelKit.fire(pixel.withError(error), options: .parameters(params))
            } else {
                PixelKit.fire(pixel)
            }
        }
    }

    override init(mapping: @escaping EventMapping<BookmarksModelError>.Mapping) {
        fatalError("Use init()")
    }
}

public extension FavoritesListViewModel {

    convenience init(bookmarksDatabase: CoreDataDatabase, favoritesDisplayMode: FavoritesDisplayMode) {
        self.init(bookmarksDatabase: bookmarksDatabase, errorEvents: BookmarksModelsErrorHandling(), favoritesDisplayMode: favoritesDisplayMode)
    }
}
