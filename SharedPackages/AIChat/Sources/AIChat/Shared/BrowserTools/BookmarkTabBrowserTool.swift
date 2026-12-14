//
//  BookmarkTabBrowserTool.swift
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

import Foundation
import PrivacyConfig

@MainActor
public final class BookmarkTabBrowserTool: BrowserTool {

    public static let maxFolderDepth = BrowserToolBookmarkFolder.maxDepth
    public static let maxFolderNameLength = BrowserToolBookmarkFolder.maxNameLength

    public let name = AIChatBrowserToolsSubfeature.bookmarkTab.rawValue
    public let permissionMode = BrowserToolPermissionMode.ask
    public let asksEveryTime = true

    public let inputSchema: JSONValue = [
        "type": "object",
        "properties": [
            "tabId": ["type": "string", "description": "Optional. Tab ID from listOpenTabs. Omit for the chat's own tab."],
            "folder": [
                "type": "array",
                "items": ["type": "string", "minLength": 1, "maxLength": .int(BookmarkTabBrowserTool.maxFolderNameLength)],
                "minItems": 1,
                "maxItems": .int(BookmarkTabBrowserTool.maxFolderDepth),
                "description": "Optional. Folder names from the top level. Missing folders are created."
            ]
        ],
        "additionalProperties": false
    ]

    public struct TabSnapshot {
        let id: String
        public let url: URL
        private let currentPage: @MainActor () -> (url: URL, title: String?)?

        public init(id: String, url: URL, currentPage: @escaping @MainActor () -> (url: URL, title: String?)?) {
            self.id = id
            self.url = url
            self.currentPage = currentPage
        }

        @MainActor
        public func validate() throws {
            _ = try validatedTitle().get()
        }

        @MainActor
        fileprivate func validatedTitle() -> Result<String?, BrowserToolFailure> {
            guard !Task.isCancelled else { return .failure(.cancelled) }
            guard let page = currentPage(), page.url.absoluteString == url.absoluteString else { return .failure(.notFound) }
            return .success(page.title)
        }
    }

    public struct SaveResult: Sendable {
        public let alreadyBookmarked: Bool
        let folderCreated: Bool

        public init(alreadyBookmarked: Bool, folderCreated: Bool) {
            self.alreadyBookmarked = alreadyBookmarked
            self.folderCreated = folderCreated
        }
    }

    struct PreparedInvocation {
        let target: String
        let execute: @MainActor () async -> BrowserToolResult
    }

    private let resolveTab: @MainActor (JSONValue?, BrowserToolCallContext) -> Result<TabSnapshot, BrowserToolFailure>
    private let save: @MainActor (TabSnapshot, String, [String]) async throws -> SaveResult
    private var running: Task<Void, Never>?

    public init(resolveTab: @escaping @MainActor (JSONValue?, BrowserToolCallContext) -> Result<TabSnapshot, BrowserToolFailure>,
                save: @escaping @MainActor (TabSnapshot, String, [String]) async throws -> SaveResult) {
        self.resolveTab = resolveTab
        self.save = save
    }

    public func acceptsArguments(_ arguments: JSONValue?) -> Bool {
        let tabID = arguments?["tabId"]
        return (tabID == nil || tabID == .null || tabID?.stringValue != nil)
            && BrowserToolBookmarkFolder.folderPath(from: arguments) != nil
    }

    public func permissionTarget(arguments: JSONValue?, context: BrowserToolCallContext) -> String? {
        guard !context.isBurner else { return nil }
        return (try? resolveTab(arguments?["tabId"], context).get())?.url.absoluteString
    }

    /// Captures the tab and URL shown in the prompt so the write can be rejected if the tab
    /// navigates while the prompt is open or the write is queued.
    func prepareInvocation(arguments: JSONValue?, context: BrowserToolCallContext) -> Result<PreparedInvocation, BrowserToolFailure> {
        guard !context.isBurner else { return .failure(.unavailable) }
        guard let folderPath = BrowserToolBookmarkFolder.folderPath(from: arguments) else { return .failure(.invalidArguments) }
        return resolveTab(arguments?["tabId"], context).map { tab in
            PreparedInvocation(target: tab.url.absoluteString) {
                await self.bookmark(tab, in: folderPath)
            }
        }
    }

    public func execute(arguments: JSONValue?, context: BrowserToolCallContext) async -> BrowserToolResult {
        switch prepareInvocation(arguments: arguments, context: context) {
        case .failure(let failure): return .failure(failure)
        case .success(let invocation): return await invocation.execute()
        }
    }

    private func bookmark(_ tab: TabSnapshot, in folderPath: [String]) async -> BrowserToolResult {
        // Validate the approved tab and capture the page title before joining the write queue.
        let pageTitle: String?
        switch tab.validatedTitle() {
        case .failure(let failure): return .failure(failure)
        case .success(let title): pageTitle = title
        }
        let title = BrowserToolOutputLimits.clip(pageTitle.flatMap { $0.isEmpty ? nil : $0 } ?? tab.url.absoluteString,
                                                 to: BrowserToolOutputLimits.title)

        // A subsequent call needs to see the bookmark and folders that this one writes.
        let previous = running
        let call = Task {
            await previous?.value
            do {
                try tab.validate()
                let saved = try await save(tab, title, folderPath)
                return BrowserToolResult.success([
                    "tabId": .string(tab.id),
                    "alreadyBookmarked": .bool(saved.alreadyBookmarked),
                    "folderCreated": .bool(saved.folderCreated)
                ])
            } catch is CancellationError {
                return .failure(.cancelled)
            } catch let failure as BrowserToolFailure {
                return .failure(failure)
            } catch {
                return .failure(.unavailable)
            }
        }
        running = Task { _ = await call.value }
        return await withTaskCancellationHandler { await call.value } onCancel: { call.cancel() }
    }
}
