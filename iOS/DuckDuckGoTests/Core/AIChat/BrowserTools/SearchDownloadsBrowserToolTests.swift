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
    func testSearchListsFilesByCreationDateAndFiltersBeforeApplyingLimit() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }

        let files = [
            try makeFile("Kyoto.pdf", in: directory, createdAt: 100),
            try makeFile("Osaka.pdf", in: directory, createdAt: 200),
            try makeFile("Japan.zip", in: directory, createdAt: 300),
            directory.appendingPathComponent("Vanished.pdf")
        ]
        let scope = makeScope()
        let tool = SearchDownloadsBrowserTool(readFiles: { files }) { _ in scope }
        let context = callContext(for: scope)

        let recent = await tool.execute(arguments: [:], context: context)
        let matching = await tool.execute(arguments: ["query": "PDF", "limit": 1], context: context)

        XCTAssertEqual(recent, .success(["results": [
            ["fileName": "Japan.zip", "url": "", "downloadedAt": "1970-01-01T00:05:00.000Z"],
            ["fileName": "Osaka.pdf", "url": "", "downloadedAt": "1970-01-01T00:03:20.000Z"],
            ["fileName": "Kyoto.pdf", "url": "", "downloadedAt": "1970-01-01T00:01:40.000Z"]
        ]]))
        XCTAssertEqual(matching, .success(["results": [
            ["fileName": "Osaka.pdf", "url": "", "downloadedAt": "1970-01-01T00:03:20.000Z"]
        ]]))
    }

    func testSearchDiscardsResultsWhenScopeIsLostBeforeReturning() async {
        let scope = makeScope()
        var currentScope: BrowserToolScope? = scope
        let tool = SearchDownloadsBrowserTool(readFiles: { [] }) { _ in
            defer { currentScope = nil }
            return currentScope
        }

        let result = await tool.execute(arguments: [:], context: callContext(for: scope))

        XCTAssertEqual(result, .failure(.unavailable))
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

    private func makeFile(_ name: String, in directory: URL, createdAt seconds: TimeInterval) throws -> URL {
        let file = directory.appendingPathComponent(name)
        try Data().write(to: file)
        try FileManager.default.setAttributes([
            .creationDate: Date(timeIntervalSince1970: seconds),
            .modificationDate: Date(timeIntervalSince1970: 1_000)
        ], ofItemAtPath: file.path)
        return file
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
