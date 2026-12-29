//
//  BookmarkErrors.swift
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

import Foundation

public enum BookmarksCoreDataError: Error {
    case fetchingExistingItemFailed
}

public enum BookmarksModelError: Error, Equatable {

    public enum ObjectType: String, Sendable {
        case favorite
        case bookmark
    }

    public enum ModelType: String, Sendable {
        case favorites
        case bookmarks
        case menu
        case edit
    }

    case fetchingRootItemFailed(ModelType)
    case saveFailed(ModelType)
    case indexOutOfRange(ModelType)

    case missingParent(ObjectType)

    case bookmarkFolderExpected
    case bookmarksListMissingFolder
    case bookmarksListIndexNotMatchingBookmark
    case favoritesListIndexNotMatchingBookmark

    case editorNewParentMissing
}
