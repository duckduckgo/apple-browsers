//
//  BrowserToolBookmarkStore.swift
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
import Combine
import Foundation

extension BookmarkTabBrowserTool {
    convenience init(windowControllersManager: WindowControllersManagerProtocol, bookmarkManager: BookmarkManager) {
        let store = BrowserToolBookmarkStore(bookmarkManager: bookmarkManager)
        self.init { tabIDArgument, context in
            switch BrowserToolTargetTab.resolve(tabIDArgument: tabIDArgument, context: context, in: windowControllersManager) {
            case .failure(let failure): return .failure(failure)
            case .resolved(let tabID, let collection):
                guard let tab = BrowserToolTargetTab.actionableTab(withID: tabID, in: collection) else { return .failure(.notFound) }
                guard tab.content.canBeBookmarked, let url = tab.content.userEditableUrl, url.isHttpOrHttps else {
                    return .failure(.unavailable)
                }
                return .success(TabSnapshot(id: tabID, url: url) { [weak collection] in
                    guard let collection,
                          case .resolved(_, let currentCollection) = BrowserToolTargetTab.resolve(
                            tabIDArgument: .string(tabID), context: context, in: windowControllersManager
                          ), currentCollection === collection,
                          let currentTab = BrowserToolTargetTab.actionableTab(withID: tabID, in: collection),
                          currentTab.content.canBeBookmarked,
                          let currentURL = currentTab.content.userEditableUrl else { return nil }
                    return (currentURL, currentTab.title)
                })
            }
        } save: { tab, title, folderPath in
            try await store.save(tab, title: title, folderPath: folderPath)
        }
    }
}

@MainActor
private final class BrowserToolBookmarkStore {

    private struct Failure: Error {}
    private let bookmarkManager: BookmarkManager

    init(bookmarkManager: BookmarkManager) {
        self.bookmarkManager = bookmarkManager
    }

    func save(_ tab: BookmarkTabBrowserTool.TabSnapshot, title: String, folderPath: [String]) async throws -> BookmarkTabBrowserTool.SaveResult {
        try tab.validate()
        guard let list = bookmarkManager.list else { throw Failure() }
        let (folder, folderCreated) = try await folder(at: folderPath, in: list, validating: tab)
        let alreadyBookmarked = try await save(tab, title: title, in: folder, moving: !folderPath.isEmpty)
        return .init(alreadyBookmarked: alreadyBookmarked, folderCreated: folderCreated)
    }

    private func save(_ tab: BookmarkTabBrowserTool.TabSnapshot, title: String, in folder: BookmarkFolder?, moving: Bool) async throws -> Bool {
        try tab.validate()
        let url = tab.url
        guard let existing = bookmarkManager.getBookmark(forVariantUrl: url) else {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
                let bookmark = bookmarkManager.makeBookmark(for: url, title: title, isFavorite: false, index: nil, parent: folder) { error in
                    continuation.resume(with: error.map { .failure($0) } ?? .success(()))
                }
                if bookmark == nil { continuation.resume(throwing: Failure()) }
            }
            return false
        }
        let rootID = BookmarkEntity.Constants.rootFolderID
        guard moving, (existing.parentFolderUUID ?? rootID) != (folder?.id ?? rootID) else { return true }
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            bookmarkManager.move(objectUUIDs: [existing.id], toIndex: nil,
                                 withinParentFolder: folder.map { .parent(uuid: $0.id) } ?? .root) { error in
                continuation.resume(with: error.map { .failure($0) } ?? .success(()))
            }
        }
        return true
    }

    private func folder(at path: [String], in list: BookmarkList, validating tab: BookmarkTabBrowserTool.TabSnapshot) async throws -> (BookmarkFolder?, Bool) {
        var folder: BookmarkFolder?
        var siblings = list.topLevelEntities.compactMap { $0 as? BookmarkFolder }
        var created = false
        for name in path {
            if let existing = siblings.first(where: { $0.title == name }) {
                folder = existing
                siblings = existing.childFolders
                continue
            }
            try tab.validate()
            let parent = folder
            let newFolder: BookmarkFolder = try await withCheckedThrowingContinuation { continuation in
                bookmarkManager.makeFolder(named: name, parent: parent) { continuation.resume(with: $0) }
            }
            await waitUntilListed(newFolder.id)
            folder = newFolder
            siblings = []
            created = true
        }
        return (folder, created)
    }

    // makeFolder reloads the list asynchronously.
    private func waitUntilListed(_ folderID: String) async {
        let listed = bookmarkManager.listPublisher
            .first { $0.map { Self.contains(folderID, in: $0.topLevelEntities) } == true }
            .timeout(.seconds(2), scheduler: DispatchQueue.main)
        for await _ in listed.values { return }
    }

    private static func contains(_ folderID: String, in entities: [BaseBookmarkEntity]) -> Bool {
        entities.contains { entity in
            entity.id == folderID || (entity as? BookmarkFolder).map { contains(folderID, in: $0.children) } == true
        }
    }
}
