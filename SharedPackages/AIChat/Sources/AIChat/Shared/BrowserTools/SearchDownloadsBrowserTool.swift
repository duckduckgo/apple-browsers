//
//  SearchDownloadsBrowserTool.swift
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

import Common
import Foundation

@MainActor
public final class SearchDownloadsBrowserTool: BrowserTool {

    static let defaultLimit = 10
    static let maxLimit = 50

    public let name = ClientToolCapability.searchDownloads.name
    public let permissionMode = BrowserToolPermissionMode.ask

    public let inputSchema: JSONValue = [
        "type": "object",
        "properties": [
            "query": ["type": "string", "description": "Optional. Matched against file names and source URLs (case-insensitive). Omit or leave empty to return the most recent downloads."],
            "limit": ["type": "integer", "minimum": 1, "maximum": 50, "description": "Maximum number of results to return (default 10)."]
        ]
    ]

    public struct Entry: Sendable {
        public let fileName: String
        public let sourceURL: URL?
        public let downloadedAt: Date

        public init(fileName: String, sourceURL: URL?, downloadedAt: Date) {
            self.fileName = fileName
            self.sourceURL = sourceURL
            self.downloadedAt = downloadedAt
        }
    }

    private let search: @MainActor (Search, BrowserToolCallContext) async -> [Search.Match]?

    public init(search: @escaping @MainActor (Search, BrowserToolCallContext) async -> [Search.Match]?) {
        self.search = search
    }

    public func execute(arguments: JSONValue?, context: BrowserToolCallContext) async -> BrowserToolResult {
        guard !context.isBurner else { return .failure(.unavailable) }

        var query: String?
        if let value = arguments?["query"], value != .null {
            guard let text = value.stringValue, BrowserToolOutputLimits.fits(text, within: BrowserToolOutputLimits.query) else {
                return .failure(.invalidArguments)
            }
            query = text.isEmpty ? nil : text
        }
        var limit = Self.defaultLimit
        if let limitValue = arguments?["limit"], limitValue != .null {
            guard let parsed = limitValue.intValue, (1...Self.maxLimit).contains(parsed) else { return .failure(.invalidArguments) }
            limit = parsed
        }

        guard let matches = await search(Search(query: query, limit: limit), context) else { return .failure(.unavailableBecause(.storeUnavailable)) }

        let results = matches.map { match -> JSONValue in
            [
                "fileName": .string(match.fileName),
                "url": .string(match.url),
                "downloadedAt": .string(SearchHistoryBrowserTool.isoFormatter.string(from: match.downloadedAt))
            ]
        }
        return .success(["results": .array(results)])
    }

    public func resultCount(of value: JSONValue) -> Int? { value["results"]?.arrayValue?.count }

    public struct Search: Sendable {
        public struct Match: Sendable {
            let fileName: String
            let url: String
            let downloadedAt: Date
        }

        private static let maxFileNameLength = 256
        let query: String?
        let limit: Int

        public nonisolated func matches(in downloads: [Entry]) -> [Match] {
            var matches: [Match] = []
            for item in downloads.sorted(by: { $0.downloadedAt > $1.downloadedAt }) {
                // A data: or blob: address can hold the file itself, so only web addresses are returned.
                let url: String
                if let sourceURL = item.sourceURL, sourceURL.isHttp || sourceURL.isHttps {
                    url = BrowserToolOutputLimits.redactedURL(sourceURL.absoluteString)
                } else {
                    url = ""
                }
                let fileName = BrowserToolOutputLimits.clip(item.fileName, to: Self.maxFileNameLength)
                // Match only what Duck.ai sees, so a removed username or password cannot be confirmed by guessing it.
                if let query, fileName.range(of: query, options: .caseInsensitive) == nil,
                   url.range(of: query, options: .caseInsensitive) == nil {
                    continue
                }
                matches.append(Match(fileName: fileName, url: url, downloadedAt: item.downloadedAt))
                if matches.count == limit { break }
            }
            return matches
        }
    }
}
