//
//  BookmarksViewModels+Sync.swift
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

import Bookmarks
import BrowserData
import CoreData
import DDGSync
import Persistence

public extension BookmarkEditorViewModel {

    convenience init(editingEntityID: NSManagedObjectID,
                     bookmarksDatabase: CoreDataDatabase,
                     favoritesDisplayMode: FavoritesDisplayMode,
                     syncService: DDGSyncing?) {
        self.init(editingEntityID: editingEntityID,
                  bookmarksDatabase: bookmarksDatabase,
                  favoritesDisplayMode: favoritesDisplayMode,
                  errorEvents: BookmarksModelsErrorHandling())

    }

    convenience init(creatingFolderWithParentID parentFolderID: NSManagedObjectID?,
                     bookmarksDatabase: CoreDataDatabase,
                     favoritesDisplayMode: FavoritesDisplayMode,
                     syncService: DDGSyncing?) {
        self.init(creatingFolderWithParentID: parentFolderID,
                  bookmarksDatabase: bookmarksDatabase,
                  favoritesDisplayMode: favoritesDisplayMode,
                  errorEvents: BookmarksModelsErrorHandling())
    }
}

public extension BookmarkListViewModel {

    convenience init(bookmarksDatabase: CoreDataDatabase,
                     parentID: NSManagedObjectID?,
                     favoritesDisplayMode: FavoritesDisplayMode,
                     syncService: DDGSyncing?) {
        self.init(bookmarksDatabase: bookmarksDatabase,
                  parentID: parentID,
                  favoritesDisplayMode: favoritesDisplayMode,
                  errorEvents: BookmarksModelsErrorHandling())
    }
}

public extension MenuBookmarksViewModel {

    convenience init(bookmarksDatabase: CoreDataDatabase, syncService: DDGSyncing?) {
        self.init(bookmarksDatabase: bookmarksDatabase, errorEvents: BookmarksModelsErrorHandling())
    }
}
