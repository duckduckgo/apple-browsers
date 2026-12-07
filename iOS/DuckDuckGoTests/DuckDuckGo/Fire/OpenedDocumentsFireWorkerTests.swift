//
//  OpenedDocumentsFireWorkerTests.swift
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

import XCTest
@testable import Core
@testable import DuckDuckGo

@MainActor
final class OpenedDocumentsFireWorkerTests: XCTestCase {

    private var tabManager: MockTabManager!
    private var createdCopyDirectories: [URL] = []

    override func setUp() async throws {
        tabManager = MockTabManager()
    }

    override func tearDown() async throws {
        createdCopyDirectories.forEach { try? FileManager.default.removeItem(at: $0) }
        createdCopyDirectories = []
    }

    func testWhenTabIsBurned_ThenItsCopyIsDeleted() async throws {
        let burnedTab = try makeTabShowingNewCopy()
        let otherTab = Tab(link: Link(title: nil, url: URL(string: "https://example.com")!))
        tabManager.allTabsModel = TabsModel(tabs: [burnedTab, otherTab], desktop: false)

        await makeWorker().burnTabData(tabViewModel: TabViewModel(tab: burnedTab, historyManager: MockHistoryManager()), domains: [])

        XCTAssertFalse(copyExists(shownBy: burnedTab))
    }

    func testWhenTabThatNavigatedAwayFromItsCopyIsBurned_ThenTheCopyIsDeleted() async throws {
        let tabShowingCopy = try makeTabShowingNewCopy()
        let burnedTab = Tab(link: Link(title: nil, url: URL(string: "https://example.com")!))
        let otherTab = Tab(link: Link(title: nil, url: URL(string: "https://example.org")!))
        tabManager.allTabsModel = TabsModel(tabs: [burnedTab, otherTab], desktop: false)

        await makeWorker().burnTabData(tabViewModel: TabViewModel(tab: burnedTab, historyManager: MockHistoryManager()), domains: [])

        XCTAssertFalse(copyExists(shownBy: tabShowingCopy))
    }

    func testWhenTabIsBurnedAndAnotherTabShowsTheSameCopy_ThenTheCopyIsKept() async throws {
        let burnedTab = try makeTabShowingNewCopy()
        let otherTab = Tab(link: burnedTab.link)
        tabManager.allTabsModel = TabsModel(tabs: [burnedTab, otherTab], desktop: false)

        await makeWorker().burnTabData(tabViewModel: TabViewModel(tab: burnedTab, historyManager: MockHistoryManager()), domains: [])

        XCTAssertTrue(copyExists(shownBy: burnedTab))
    }

    func testWhenDataIsBurned_ThenOnlyCopiesShownInOpenTabsAreKept() async throws {
        let openTab = try makeTabShowingNewCopy()
        let closedTab = try makeTabShowingNewCopy()
        tabManager.allTabsModel = TabsModel(tabs: [openTab], desktop: false)

        await makeWorker().burnNormalModeData()

        XCTAssertTrue(copyExists(shownBy: openTab))
        XCTAssertFalse(copyExists(shownBy: closedTab))
    }

    private func makeWorker() -> OpenedDocumentsFireWorker {
        OpenedDocumentsFireWorker(tabManager: tabManager)
    }

    private func makeTabShowingNewCopy() throws -> Tab {
        let copyDirectory = OpenedDocuments.directory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: copyDirectory, withIntermediateDirectories: true)
        createdCopyDirectories.append(copyDirectory)
        let copyURL = copyDirectory.appendingPathComponent("document.pdf")
        try Data("%PDF".utf8).write(to: copyURL)
        return Tab(link: Link(title: nil, url: copyURL))
    }

    private func copyExists(shownBy tab: Tab) -> Bool {
        guard let url = tab.link?.url else { return false }
        return FileManager.default.fileExists(atPath: url.path)
    }
}
