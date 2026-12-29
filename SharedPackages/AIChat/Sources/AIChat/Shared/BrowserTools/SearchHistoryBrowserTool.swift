//
//  SearchHistoryBrowserTool.swift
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
import History

/// Searches local history by title and URL. Access requires permission because history is browsing data.
@MainActor
public final class SearchHistoryBrowserTool: BrowserTool {

    static let defaultLimit = 10
    static let maxLimit = 50

    public let name = AIChatBrowserToolsSubfeature.searchHistory.rawValue
    public let permissionMode = BrowserToolPermissionMode.ask

    public let inputSchema: JSONValue = [
        "type": "object",
        "properties": [
            "query": [
                "type": "string",
                "description": "Search term matched against history titles and URLs (case-insensitive). Omit or leave empty to return the most recent visits."
            ],
            "startDate": [
                "type": "string",
                "description": "Inclusive range start as YYYY-MM-DD or ISO-8601 datetime. Date-only is treated as 00:00:00 UTC."
            ],
            "endDate": [
                "type": "string",
                "description": "Inclusive range end as YYYY-MM-DD or ISO-8601 datetime. Date-only is treated as 23:59:59.999 UTC."
            ],
            "limit": [
                "type": "integer",
                "minimum": 1,
                "maximum": 50,
                "description": "Maximum number of results to return (default 10)."
            ]
        ]
    ]

    private let historyVisits: @MainActor (BrowserToolCallContext) -> [Visit]?

    public init(historyVisits: @escaping @MainActor (BrowserToolCallContext) -> [Visit]?) {
        self.historyVisits = historyVisits
    }

    public func execute(arguments: JSONValue?, context: BrowserToolCallContext) async -> BrowserToolResult {
        guard !context.isBurner else { return .failure(.unavailable) }

        switch arguments {
        case .none, .some(.null), .some(.object): break
        default: return .failure(.invalidArguments)
        }

        var query: String?
        switch arguments?["query"] {
        case .none, .some(.null): break
        case .some(.string(let value)):
            guard BrowserToolOutputLimits.fits(value, within: BrowserToolOutputLimits.query) else { return .failure(.invalidArguments) }
            query = value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : value
        default: return .failure(.invalidArguments)
        }

        var limit = Self.defaultLimit
        if let limitValue = arguments?["limit"] {
            guard let parsed = limitValue.intValue, (1...Self.maxLimit).contains(parsed) else { return .failure(.invalidArguments) }
            limit = parsed
        }

        guard case .some(let start) = Self.dateBound(from: arguments?["startDate"], isEnd: false),
              case .some(let end) = Self.dateBound(from: arguments?["endDate"], isEnd: true) else {
            return .failure(.invalidArguments)
        }
        if let start, let end, start > end { return .failure(.invalidArguments) }

        guard let visits = historyVisits(context) else { return .failure(.unavailableBecause(.storeUnavailable)) }
        let results = Self.search(visits: visits, query: query, start: start, end: end, limit: limit)
        return .success(["results": .array(results.map { result in
            [
                "title": .string(result.title),
                "url": .string(result.url),
                "visitedAt": .string(Self.isoFormatter.string(from: result.visitedAt))
            ]
        })])
    }

    // MARK: - Search

    public struct Result: Equatable {
        public let title: String
        public let url: String
        public let visitedAt: Date
    }

    /// Newest first, one row per visit, filtered by term and inclusive date range.
    public static func search(visits: [Visit], query: String?, start: Date?, end: Date?, limit: Int) -> [Result] {
        let term = query?.trimmingCharacters(in: .whitespacesAndNewlines)
        return visits
            .lazy
            .filter { visit in
                if let start, visit.date < start { return false }
                if let end, visit.date > end { return false }
                return true
            }
            .compactMap { visit -> (Visit, HistoryEntry)? in
                guard let entry = visit.historyEntry,
                      ["http", "https"].contains(entry.url.scheme?.lowercased() ?? "") else { return nil }
                return (visit, entry)
            }
            .filter { _, entry in
                guard let term, !term.isEmpty else { return true }
                return BrowserToolOutputLimits.clip(displayTitle(title: entry.title, url: entry.url), to: BrowserToolOutputLimits.title)
                    .range(of: term, options: .caseInsensitive) != nil
                    || BrowserToolOutputLimits.redactedURL(entry.url.absoluteString).range(of: term, options: .caseInsensitive) != nil
            }
            .sorted { $0.0.date > $1.0.date }
            .prefix(limit)
            .map { visit, entry in
                Result(title: displayTitle(title: entry.title, url: entry.url), url: entry.url.absoluteString, visitedAt: visit.date)
            }
    }

    public static func displayTitle(title: String?, url: URL) -> String {
        let trimmed = title?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if !trimmed.isEmpty { return trimmed }
        let host = url.host ?? ""
        let path = url.path
        return path.isEmpty || path == "/" ? host : host + path
    }

    // MARK: - Dates

    /// `.some(nil)` means no bound. `nil` means invalid input. Dates without a time use UTC day boundaries.
    public static func dateBound(from value: JSONValue?, isEnd: Bool) -> Date?? {
        switch value {
        case .none, .some(.null):
            return .some(nil)
        case .some(.string(let raw)):
            let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.isEmpty { return .some(nil) }
            if let day = dayFormatter.date(from: trimmed) {
                return .some(isEnd ? day.addingTimeInterval(24 * 60 * 60 - 0.001) : day)
            }
            if let instant = isoFormatter.date(from: trimmed) ?? isoFormatterWithoutFraction.date(from: trimmed) {
                return .some(instant)
            }
            return nil
        default:
            return nil
        }
    }

    private static let dayFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(identifier: "UTC")
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter
    }()

    public static let isoFormatter: ISO8601DateFormatter = {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter
    }()

    private static let isoFormatterWithoutFraction: ISO8601DateFormatter = {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        return formatter
    }()

    public func clientToolResult(from value: JSONValue) -> BrowserToolResult {
        guard let results = value["results"]?.arrayValue else { return .failure(.unavailableBecause(.invalidOutput)) }
        return .success(["results": .array(results.map { result in
            var fields = result.objectValue ?? [:]
            fields["title"] = BrowserToolOutputLimits.clip(fields["title"], to: BrowserToolOutputLimits.title)
            fields["url"] = BrowserToolOutputLimits.redactedURL(fields["url"])
            return .object(fields)
        })])
    }

    public func resultCount(of value: JSONValue) -> Int? { value["results"]?.arrayValue?.count }
}
