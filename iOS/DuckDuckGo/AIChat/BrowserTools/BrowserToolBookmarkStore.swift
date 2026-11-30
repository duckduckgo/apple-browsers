//
//  BrowserToolBookmarkStore.swift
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

import AIChat
import Bookmarks
import CoreData
import Foundation
import Persistence

extension BookmarkTabBrowserTool {
    convenience init(bookmarksDatabase: CoreDataDatabase, didChange: @escaping @MainActor () -> Void,
                     scopeProvider: @escaping BrowserToolScopeProvider) {
        self.init { tabIDArgument, context in
            guard let scope = scopeProvider(context) else { return .failure(.unavailable) }
            switch BrowserToolTargetTab.resolve(tabIDArgument: tabIDArgument, context: context, scope: scope) {
            case .failure(let failure): return .failure(failure)
            case .resolved(let tab):
                guard !tab.isAITab, let link = tab.link,
                      ["http", "https"].contains(link.url.scheme?.lowercased() ?? ""),
                      link.url.host?.isEmpty == false else { return .failure(.unavailable) }
                return .success(TabSnapshot(id: tab.uid, url: link.url) { [weak scope, weak tab] in
                    guard let scope, let tab, scopeProvider(context) === scope, scope.accepts(context),
                          scope.contains(tab), !tab.isAITab, let link = tab.link else { return nil }
                    return (link.url, link.title)
                })
            }
        } save: { tab, title, folderPath in
            let context = bookmarksDatabase.makeContext(concurrencyType: .privateQueueConcurrencyType, name: "AIChatBookmarkTab")
            let url = tab.url
            let result = try await context.perform {
                try BrowserToolBookmarkStore.stageBookmark(url, title: title, folderPath: folderPath, in: context)
            }
            // Keep the validity check and commit on the same main actor turn.
            try tab.validate()
            let (saved, changed) = try context.performAndWait {
                try BrowserToolBookmarkStore.commitBookmark(url, title: title, folderPath: folderPath, staged: result, in: context)
            }
            if changed { didChange() }
            return saved
        }
    }
}

private enum BrowserToolBookmarkStore {
    static func stageBookmark(_ url: URL, title: String, folderPath: [String],
                              in context: NSManagedObjectContext) throws -> BookmarkTabBrowserTool.SaveResult {
        guard let root = BookmarkUtils.fetchRootFolder(context) else { throw BrowserToolFailure.unavailable }

        let existing = try existingBookmark(for: url, in: context)
        var folder = root
        var folderCreated = false
        for name in folderPath {
            let children = try folder.isRoot ? folder.childrenArray + BookmarkUtils.fetchOrphanedEntities(in: context) : folder.childrenArray
            if let match = children.first(where: { $0.isFolder && $0.title == name }) {
                folder = match
            } else {
                folder = BookmarkEntity.makeFolder(title: name, parent: folder, context: context)
                folderCreated = true
            }
        }

        if let existing {
            if !folderPath.isEmpty, existing.parent != folder {
                existing.parent = folder
            }
        } else {
            _ = BookmarkEntity.makeBookmark(title: title, url: url.absoluteString, parent: folder, context: context)
        }
        return .init(alreadyBookmarked: existing != nil, folderCreated: folderCreated)
    }

    static func commitBookmark(_ url: URL, title: String, folderPath: [String], staged: BookmarkTabBrowserTool.SaveResult,
                               in context: NSManagedObjectContext) throws -> (BookmarkTabBrowserTool.SaveResult, Bool) {
        var result = staged
        // A native bookmark or Sync write can land while the tool validates its tab.
        if !staged.alreadyBookmarked, try existingBookmark(for: url, in: context) != nil {
            context.reset()
            result = try stageBookmark(url, title: title, folderPath: folderPath, in: context)
        }
        let changed = context.hasChanges
        if changed { try context.save() }
        return (result, changed)
    }

    private static func existingBookmark(for url: URL, in context: NSManagedObjectContext) throws -> BookmarkEntity? {
        let variants = url.bookmarkButtonUrlVariants().map(\.absoluteString)
        let request = BookmarkEntity.fetchRequest()
        let matchingVariants = NSCompoundPredicate(orPredicateWithSubpredicates: variants.map {
            NSPredicate(format: "%K ==[c] %@", #keyPath(BookmarkEntity.url), $0)
        })
        let activeBookmarks = NSPredicate(
            format: "%K == NO AND %K == NO AND (%K == NO OR %K == nil)",
            #keyPath(BookmarkEntity.isFolder), #keyPath(BookmarkEntity.isPendingDeletion),
            #keyPath(BookmarkEntity.isStub), #keyPath(BookmarkEntity.isStub)
        )
        request.predicate = NSCompoundPredicate(andPredicateWithSubpredicates: [matchingVariants, activeBookmarks])
        request.sortDescriptors = [NSSortDescriptor(key: #keyPath(BookmarkEntity.uuid), ascending: true)]
        request.includesPendingChanges = false
        let matches = try context.fetch(request)

        for variant in variants {
            let normalized = variant.lowercased()
            if let match = matches.first(where: { $0.url?.lowercased() == normalized }) {
                return match
            }
        }
        return nil
    }
}
