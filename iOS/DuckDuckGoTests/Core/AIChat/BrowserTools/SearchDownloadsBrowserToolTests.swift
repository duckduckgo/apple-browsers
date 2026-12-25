//
//  SearchDownloadsBrowserToolTests.swift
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
import FeatureFlags_iOS
import Foundation
import XCTest
@testable import DuckDuckGo

@MainActor
final class SearchDownloadsBrowserToolTests: XCTestCase {
    func testSearchSortsBySaveTimeAndMatchesFileNameOrSourceBeforeApplyingLimit() async {
        let downloads = [
            SearchableDownload(fileName: "Kyoto.pdf", sourceURL: nil, modified: Date(timeIntervalSince1970: 100)),
            SearchableDownload(fileName: "Osaka.pdf",
                               sourceURL: URL(string: "https://example.org/guide?id=osaka"),
                               modified: Date(timeIntervalSince1970: 200)),
            SearchableDownload(fileName: "Japan.zip", sourceURL: nil, modified: Date(timeIntervalSince1970: 300))
        ]
        let scope = makeScope()
        let tool = SearchDownloadsBrowserTool(readDownloads: { downloads }) { _ in scope }
        let context = callContext(for: scope)

        let recent = await tool.execute(arguments: [:], context: context)
        let matchingFileName = await tool.execute(arguments: ["query": "PDF", "limit": 1], context: context)
        let matchingSource = await tool.execute(arguments: ["query": "example.org", "limit": 1], context: context)
        let matchingQuery = await tool.execute(arguments: ["query": "id=osaka"], context: context)

        let osaka: JSONValue = ["fileName": "Osaka.pdf", "url": "https://example.org/guide?id=osaka", "downloadedAt": "1970-01-01T00:03:20.000Z"]
        XCTAssertEqual(recent, .success(["results": .array([
            ["fileName": "Japan.zip", "url": "", "downloadedAt": "1970-01-01T00:05:00.000Z"],
            osaka,
            ["fileName": "Kyoto.pdf", "url": "", "downloadedAt": "1970-01-01T00:01:40.000Z"]
        ])]))
        XCTAssertEqual(matchingFileName, .success(["results": .array([osaka])]))
        XCTAssertEqual(matchingSource, .success(["results": .array([osaka])]))
        XCTAssertEqual(matchingQuery, .success(["results": .array([osaka])]))
    }

    func testSearchReturnsUnavailableWhenMetadataCannotBeRead() async {
        let scope = makeScope()
        let tool = SearchDownloadsBrowserTool(readDownloads: { throw CocoaError(.fileReadNoPermission) }) { _ in scope }

        let result = await tool.execute(arguments: [:], context: callContext(for: scope))

        XCTAssertEqual(result, .failure(.unavailableBecause(.storeUnavailable)))
    }

    func testSearchDiscardsResultsWhenScopeIsLostBeforeReturning() async {
        let scope = makeScope()
        var currentScope: BrowserToolScope? = scope
        let tool = SearchDownloadsBrowserTool(readDownloads: { [] }) { _ in
            defer { currentScope = nil }
            return currentScope
        }

        let result = await tool.execute(arguments: [:], context: callContext(for: scope))

        XCTAssertEqual(result, .failure(.unavailableBecause(.storeUnavailable)))
    }

    func testCatalogUsesIndependentSearchDownloadsFlag() {
        let fixture = BrowserToolsBridgeFixture(enabledFlags: [], capabilities: [.searchHistory, .searchDownloads])
        defer { fixture.cleanUp() }
        let states: [([FeatureFlag], [ClientToolCapability])] = [
            ([.aiChatBrowserTools, .aiChatBrowserToolSearchHistory], [.searchHistory]),
            ([.aiChatBrowserTools, .aiChatBrowserToolSearchDownloads], [.searchDownloads]),
            ([.aiChatBrowserToolSearchDownloads], [])
        ]

        for (flags, capabilities) in states {
            fixture.flags.enabledFeatureFlags = flags
            XCTAssertEqual(fixture.service.clientToolsConfiguration?.capabilities ?? [], capabilities)
            XCTAssertEqual(fixture.service.catalog.tool(for: .searchDownloads) != nil, capabilities.contains(.searchDownloads))
        }
    }

    private func makeScope() -> BrowserToolScope {
        let owner = Tab(uid: "owner", link: nil, fireTab: false)
        let source = MultiTabAttachmentSource(currentTabID: owner.uid, mode: .normal, tabsProvider: { [owner] })
        return BrowserToolScope(owner: owner, source: source, selectedTabID: { owner.uid })
    }

    private func callContext(for scope: BrowserToolScope) -> BrowserToolCallContext {
        BrowserToolCallContext(ownerTabID: scope.ownerTabID, ownerWindowToken: scope.token, isBurner: false)
    }
}
