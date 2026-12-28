//
//  BookmarkTabBrowserToolTests.swift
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

import Bookmarks
import AppStatistics
import CoreData
import Persistence
import XCTest
@testable import AIChat
@testable import DuckDuckGo

@MainActor
final class BookmarkTabBrowserToolTests: XCTestCase {
    private var database: CoreDataDatabase!
    private var changeCount = 0

    override func setUpWithError() throws {
        try super.setUpWithError()
        database = MockBookmarksDatabase.make()
    }

    override func tearDownWithError() throws {
        defer { database = nil }
        try database.tearDown(deleteStores: true)
        try super.tearDownWithError()
    }

    func testSavesFullURLInMissingNestedFolders() async throws {
        let url = try XCTUnwrap(URL(string: "http://en.wikipedia.org/wiki/Kyoto?test=manual%20test#History"))
        let target = Tab(uid: "kyoto", link: Link(title: "Kyoto", url: url), fireTab: false)
        let (tool, context) = makeTool(for: target)

        let result = await tool.execute(arguments: ["tabId": "kyoto", "folder": ["Japan", "Cities"]], context: context)

        XCTAssertEqual(result, .success(["tabId": "kyoto", "alreadyBookmarked": false, "folderCreated": true]))
        let readContext = database.makeContext(concurrencyType: .mainQueueConcurrencyType)
        let root = try XCTUnwrap(BookmarkUtils.fetchRootFolder(readContext))
        let japan = try XCTUnwrap(root.childrenArray.first { $0.isFolder && $0.title == "Japan" })
        let cities = try XCTUnwrap(japan.childrenArray.first { $0.isFolder && $0.title == "Cities" })
        XCTAssertEqual(cities.childrenArray.count, 1)
        XCTAssertEqual(cities.childrenArray.first?.title, "Kyoto")
        XCTAssertEqual(cities.childrenArray.first?.url, url.absoluteString)
        XCTAssertEqual(changeCount, 1)
    }

    func testSavesExactURLWithoutMovingExistingVariantOrUsingMatchingSyncStub() async throws {
        let url = try XCTUnwrap(URL(string: "https://en.wikipedia.org/wiki/Kyoto"))
        let variant = "http://en.wikipedia.org/wiki/KYOTO/"
        let seedContext = database.makeContext(concurrencyType: .mainQueueConcurrencyType)
        let root = try XCTUnwrap(BookmarkUtils.fetchRootFolder(seedContext))
        let existing = BookmarkEntity.makeBookmark(title: "Existing Kyoto", url: variant, parent: root, context: seedContext)
        let existingID = try XCTUnwrap(existing.uuid)
        let stub = BookmarkEntity(context: seedContext)
        stub.isFolder = false
        stub.url = url.absoluteString
        stub.isStub = true
        try seedContext.save()
        let target = Tab(uid: "kyoto", link: Link(title: "Kyoto", url: url), fireTab: false)
        let (tool, context) = makeTool(for: target)

        let result = await tool.execute(arguments: ["tabId": "kyoto", "folder": ["Japan"]], context: context)

        XCTAssertEqual(result, .success(["tabId": "kyoto", "alreadyBookmarked": false, "folderCreated": true]))
        let readContext = database.makeContext(concurrencyType: .mainQueueConcurrencyType)
        let savedRoot = try XCTUnwrap(BookmarkUtils.fetchRootFolder(readContext))
        let japan = try XCTUnwrap(savedRoot.childrenArray.first { $0.isFolder && $0.title == "Japan" })
        XCTAssertEqual(savedRoot.childrenArray.count, 2)
        XCTAssertEqual(savedRoot.childrenArray.first { $0.uuid == existingID }?.url, variant)
        XCTAssertEqual(japan.childrenArray.count, 1)
        let bookmark = try XCTUnwrap(japan.childrenArray.first)
        XCTAssertEqual(bookmark.title, "Kyoto")
        XCTAssertEqual(bookmark.url, url.absoluteString)
        XCTAssertTrue(BookmarkUtils.fetchBookmark(for: url, context: readContext) === bookmark)
        XCTAssertEqual(changeCount, 1)
    }

    func testDoesNotSaveBookmarkOrFolderWhenPreparedTabNavigates() async throws {
        let kyoto = try XCTUnwrap(URL(string: "https://en.wikipedia.org/wiki/Kyoto"))
        let osaka = try XCTUnwrap(URL(string: "https://en.wikipedia.org/wiki/Osaka"))
        let target = Tab(uid: "kyoto", link: Link(title: "Kyoto", url: kyoto), fireTab: false)
        let (tool, context) = makeTool(for: target)
        let invocation = try tool.prepareInvocation(arguments: ["tabId": "kyoto", "folder": ["Japan"]], context: context).get()
        XCTAssertEqual(invocation.target, kyoto.absoluteString)
        target.link = Link(title: "Osaka", url: osaka)

        let result = await invocation.execute()

        XCTAssertEqual(result, .failure(.notFound))
        let readContext = database.makeContext(concurrencyType: .mainQueueConcurrencyType)
        let root = try XCTUnwrap(BookmarkUtils.fetchRootFolder(readContext))
        XCTAssertTrue(root.childrenArray.isEmpty)
        XCTAssertEqual(changeCount, 0)
    }

    func testUnbookmarkableTargetsReportWhyTheyAreUnavailable() async throws {
        let homepage = Tab(uid: "home", fireTab: false)
        let (tool, context) = makeTool(for: homepage)
        let home = await tool.execute(arguments: ["tabId": "home"], context: context)
        XCTAssertEqual(home, .failure(.unavailableBecause(.nonWebTab)))

        let file = Tab(uid: "file", link: Link(title: "File", url: URL(fileURLWithPath: "/tmp/a.html")), fireTab: false)
        let (fileTool, fileContext) = makeTool(for: file)
        let fileResult = await fileTool.execute(arguments: ["tabId": "file"], context: fileContext)
        XCTAssertEqual(fileResult, .failure(.unavailableBecause(.nonWebTab)))

        let noScope = BookmarkTabBrowserTool(bookmarksDatabase: database, didChange: {}) { _ in nil }
        let missing = await noScope.execute(arguments: ["tabId": "file"], context: fileContext)
        XCTAssertEqual(missing, .failure(.unavailableBecause(.noWindow)))
        XCTAssertEqual(changeCount, 0)
    }

    private func makeTool(for target: Tab) -> (BookmarkTabBrowserTool, BrowserToolCallContext) {
        let owner = Tab(uid: "chat", fireTab: false)
        let source = MultiTabAttachmentSource(currentTabID: owner.uid, mode: .normal, tabsProvider: { [owner, target] })
        let scope = BrowserToolScope(owner: owner, source: source, selectedTabID: { owner.uid })
        let tool = BookmarkTabBrowserTool(bookmarksDatabase: database, didChange: { [weak self] in self?.changeCount += 1 }) { _ in scope }
        let context = BrowserToolCallContext(ownerTabID: owner.uid, ownerWindowToken: scope.token, isBurner: false)
        return (tool, context)
    }
}
