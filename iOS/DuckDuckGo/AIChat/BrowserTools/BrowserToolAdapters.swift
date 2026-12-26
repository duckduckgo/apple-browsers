//
//  BrowserToolAdapters.swift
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
import BrowserDataMigration
import BrowserPrivacy
import BrowserUtilities
import CoreData
import Foundation
import Persistence

extension ListOpenTabsBrowserTool {
    convenience init(scopeProvider: @escaping BrowserToolScopeProvider) {
        self.init { context in
            guard let scope = scopeProvider(context), scope.accepts(context) else { return nil }
            let tabs: [TabEntry] = scope.source.tabsProvider().compactMap { tab in
                guard tab.mode == .normal, let link = tab.link, !link.url.isDuckAIURL, !link.url.isFileURL else { return nil }
                return TabEntry(id: tab.uid, title: link.title ?? link.url.host ?? "", url: link.url)
            }
            return (tabs, scope.selectedTabID())
        }
    }
}

extension SwitchToTabBrowserTool {
    convenience init(scopeProvider: @escaping BrowserToolScopeProvider) {
        self.init { targetTabID, context in
            guard let scope = scopeProvider(context), scope.accepts(context) else { return .failure(.unavailableBecause(.noWindow)) }
            guard let tab = scope.source.tabsProvider().first(where: { $0.mode == .normal && $0.uid == targetTabID }),
                  let url = tab.link?.url, ["http", "https"].contains(url.scheme?.lowercased() ?? ""),
                  !url.isDuckAIURL else {
                return .failure(.notFound)
            }
            guard scope.contains(tab), scope.selectTab(tab) else { return .failure(.unavailable) }
            return .success((tab.link?.displayTitle ?? "", tab.link?.url.absoluteString ?? ""))
        }
    }
}

extension OpenTabBrowserTool {
    convenience init(scopeProvider: @escaping BrowserToolScopeProvider) {
        self.init { url, context in
            guard let scope = scopeProvider(context), scope.accepts(context) else { return nil }
            return scope.openTab?(url)
        }
    }
}

extension CloseTabsBrowserTool {
    convenience init(scopeProvider: @escaping BrowserToolScopeProvider) {
        self.init(prepareBatch: { requestedIDs, context in
            guard let scope = scopeProvider(context), scope.accepts(context) else { return .failure(.unavailableBecause(.noWindow)) }
            guard let resolveTabsToClose = scope.resolveTabsToClose else { return .failure(.unavailable) }
            return resolveTabsToClose(requestedIDs)
        })
    }
}

extension ReadTabContentBrowserTool {
    convenience init(scopeProvider: @escaping BrowserToolScopeProvider, reader: BrowserToolPageContentReading) {
        self.init(readPage: pageLoader(scopeProvider: scopeProvider, reader: reader))
    }
}

extension FindInPageBrowserTool {
    convenience init(scopeProvider: @escaping BrowserToolScopeProvider, reader: BrowserToolPageContentReading) {
        let load = pageLoader(scopeProvider: scopeProvider, reader: reader)
        self.init { tabIDArgument, context in
            let result = await load(tabIDArgument, context)
            if case .success(let page) = result, page.mimeType != AIChatPageContextData.htmlMIMEType {
                return .failure(.unavailable)
            }
            return result
        }
    }
}

extension SearchHistoryBrowserTool {
    convenience init(historyManager: HistoryManaging, scopeProvider: @escaping BrowserToolScopeProvider) {
        self.init { context in
            guard !Task.isCancelled, let scope = scopeProvider(context), scope.accepts(context) else { return nil }
            return historyManager.isEnabledByUser ? historyManager.history?.flatMap(\.visits) ?? [] : []
        }
    }
}

private func pageLoader(scopeProvider: @escaping BrowserToolScopeProvider, reader: BrowserToolPageContentReading) -> BrowserToolPageLoader {
    { tabIDArgument, context in
        guard let scope = scopeProvider(context), scope.accepts(context) else { return .failure(.unavailableBecause(.noWindow)) }
        let tab: Tab
        switch BrowserToolTargetTab.resolve(tabIDArgument: tabIDArgument, context: context, scope: scope) {
        case .failure(let failure):
            return .failure(failure)
        case .resolved(let target): tab = target
        }
        guard !Task.isCancelled else { return .failure(.unavailable) }
        if let reason = scope.unreadableReason(tab) { return .failure(.unavailableBecause(reason)) }
        let tabID = tab.uid

        let pageContext: AIChatPageContextData
        switch await reader.pageContext(for: tab, in: scope) {
        case .failure(let failure): return .failure(failure)
        case .success(let page): pageContext = page
        }
        guard !Task.isCancelled, scope.accepts(context), scope.canRead(tab) else {
            return .failure(.unavailable)
        }
        return .success(pageContext.withTabId(tabID))
    }
}

extension SearchDownloadsBrowserTool {
    convenience init(readDownloads: @escaping @Sendable () async throws -> [SearchableDownload],
                     scopeProvider: @escaping BrowserToolScopeProvider) {
        self.init { search, context in
            guard !Task.isCancelled, let scope = scopeProvider(context), scope.accepts(context) else { return nil }
            let read = Task.detached(priority: .userInitiated) { () -> [Search.Match]? in
                guard !Task.isCancelled,
                      let downloads = try? await readDownloads(),
                      !Task.isCancelled else { return nil }
                let entries = downloads.map { Entry(fileName: $0.fileName, sourceURL: $0.sourceURL, downloadedAt: $0.modified) }
                return search.matches(in: entries)
            }
            let matches = await withTaskCancellationHandler {
                await read.value
            } onCancel: {
                read.cancel()
            }
            guard !Task.isCancelled, scopeProvider(context) === scope, scope.accepts(context) else { return nil }
            return matches
        }
    }
}

extension SearchBookmarksBrowserTool {
    convenience init(bookmarksDatabase: CoreDataDatabase, scopeProvider: @escaping BrowserToolScopeProvider) {
        self.init { search, context in
            guard !Task.isCancelled, let scope = scopeProvider(context), scope.accepts(context) else { return nil }
            let readContext = bookmarksDatabase.makeContext(concurrencyType: .privateQueueConcurrencyType,
                                                           name: "AIChatSearchBookmarks")
            let matches = await readContext.perform {
                BrowserToolBookmarkSearch.matches(in: readContext, search: search)
            }
            guard !Task.isCancelled, scope.accepts(context), scopeProvider(context) === scope else { return nil }
            return matches
        }
    }
}

private enum BrowserToolBookmarkSearch {
    nonisolated static func matches(in context: NSManagedObjectContext, search: SearchBookmarksBrowserTool.Search) -> [SearchBookmarksBrowserTool.Search.Match] {
        let rootChildren = BookmarkUtils.fetchRootFolder(context)?.childrenArray ?? []
        let root = rootChildren + BookmarkUtils.fetchOrphanedEntities(context)
        return search.matches(in: root) { entity in
            guard entity.isFolder else { return nil }
            return (entity.title ?? "", { entity.childrenArray })
        } bookmark: { entity in
            guard let url = entity.urlObject, ["http", "https"].contains(url.scheme?.lowercased() ?? ""),
                  let host = url.host, !host.isEmpty,
                  !url.isDuckAIURL else { return nil }
            return (entity.title ?? host, url)
        }
    }
}
