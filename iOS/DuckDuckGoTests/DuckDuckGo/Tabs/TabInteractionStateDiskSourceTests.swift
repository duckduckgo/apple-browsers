//
//  TabInteractionStateDiskSourceTests.swift
//  DuckDuckGo
//
//  Copyright © 2025 DuckDuckGo. All rights reserved.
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
import Core

@testable import DuckDuckGo

final class TabInteractionStateDiskSourceTests: XCTestCase {

    var sut: TabInteractionStateDiskSource!
    private let mockFileManager = MockFileManager()

    override func setUp() {
        sut = TabInteractionStateDiskSource(fileManager: mockFileManager)
    }

    override func tearDown() {
        sut = nil
        try? FileManager.default.removeItem(at: mockFileManager.cacheRoot)
    }

    func testInteractionStateRestorationPixelNamesRemainBackwardCompatible() {
        XCTAssertEqual(TabInteractionStatePixel.interactionStateFailedToRestore.name,
                       "m_d_tab-interaction-state_failed-to-restore")
        XCTAssertEqual(TabInteractionStatePixel.interactionStateFailedToRestoreDaily.name,
                       "m_d_tab-interaction-state_failed-to-restore_daily")
    }

    func testSaveStateWritesInCacheLocation() {
        let state = Data.random()
        let tab = Tab.mock()

        sut.saveState(state, for: tab)

        XCTAssertTrue(FileManager.default.fileExists(atPath: testPathForTab(tab)))
        XCTAssertEqual(mockFileManager.lastURLsDirectoryParameter, .cachesDirectory)
        XCTAssertEqual(mockFileManager.lastDomainMaskParameter, .userDomainMask)
    }

    func testInteractionStateWithUnbookmarkablePDFIsNotSaved() throws {
        let tab = Tab.mock()
        tab.externalPDF = try XCTUnwrap(ExternalPDF(url: URL(fileURLWithPath: "/Documents/External.pdf")))

        sut.saveState(Data.random(), for: tab)

        XCTAssertFalse(FileManager.default.fileExists(atPath: testPathForTab(tab)))
    }

    func testRestoringWebPageRecoversTheOriginalPDFBookmarkAndInteractionState() throws {
        let original = mockFileManager.cacheRoot.appendingPathComponent("External.pdf")
        try Data("%PDF-1.4".utf8).write(to: original)
        let tab = Tab.mock()
        tab.externalPDF = try XCTUnwrap(ExternalPDF(url: original))
        tab.externalPDFHistoryHost = UUID().uuidString.lowercased()
        let state = Data.random()

        sut.saveState(state, for: tab)
        let restored = tab.archivalSnapshot()

        XCTAssertTrue(FileManager.default.fileExists(atPath: testPathForTab(tab)))
        XCTAssertEqual(sut.popLastStateForTab(restored), state)
        XCTAssertEqual(restored.externalPDF?.url.resolvingSymlinksInPath(), original.resolvingSymlinksInPath())
        XCTAssertEqual(restored.externalPDFContentURL, tab.externalPDFContentURL)
    }

    func testInboxPDFFollowsTheLifetimeOfItsLastTab() throws {
        let inboxPDF = try makeInboxFile(named: "External.pdf")
        var first = ExternalPDF(url: inboxPDF, browsingMode: .normal, fileManager: mockFileManager)
        var last = first
        let ownedURL = try XCTUnwrap(last?.url)

        XCTAssertFalse(mockFileManager.fileExists(atPath: inboxPDF.path))
        XCTAssertEqual(ownedURL.lastPathComponent, inboxPDF.lastPathComponent)
        XCTAssertEqual(try Data(contentsOf: ownedURL), Data("external fixture".utf8))

        first = nil
        XCTAssertTrue(mockFileManager.fileExists(atPath: ownedURL.path))
        last = nil
        XCTAssertFalse(mockFileManager.fileExists(atPath: ownedURL.path))
    }

    @MainActor
    func testDataOnlyFireClearsOrphansAndKeepsCopiesHeldByOpenTabs() async throws {
        let normalInboxPDF = try makeInboxFile(named: "Normal.pdf")
        let fireInboxPDF = try makeInboxFile(named: "Fire.pdf")
        let normal = try XCTUnwrap(ExternalPDF(url: normalInboxPDF, browsingMode: .normal, fileManager: mockFileManager))
        let fire = try XCTUnwrap(ExternalPDF(url: fireInboxPDF, browsingMode: .fire, fileManager: mockFileManager))
        let orphan = try makeInboxFile(named: "Orphan.PDF")
        let orphanNormal = try ExternalPDFImport.takeInboxPDF(makeInboxFile(named: "OrphanNormal.pdf"), in: .normal, fileManager: mockFileManager)
        let orphanFire = try ExternalPDFImport.takeInboxPDF(makeInboxFile(named: "OrphanFire.pdf"), in: .fire, fileManager: mockFileManager)
        let unrelated = try makeInboxFile(named: "Other.txt")
        let original = mockFileManager.documentsRoot.appendingPathComponent("Original.pdf")
        try Data("original".utf8).write(to: original)
        let worker = ExternalPDFImportFireWorker(fileManager: mockFileManager)

        await worker.burnNormalModeData()
        XCTAssertTrue(mockFileManager.fileExists(atPath: normal.url.path))
        XCTAssertFalse(mockFileManager.fileExists(atPath: orphanNormal.path))
        XCTAssertTrue(mockFileManager.fileExists(atPath: orphanFire.path))
        XCTAssertFalse(mockFileManager.fileExists(atPath: orphan.path))
        XCTAssertTrue(mockFileManager.fileExists(atPath: fire.url.path))
        XCTAssertTrue(mockFileManager.fileExists(atPath: unrelated.path))
        XCTAssertTrue(mockFileManager.fileExists(atPath: original.path))

        await worker.burnFireModeData()
        XCTAssertTrue(mockFileManager.fileExists(atPath: fire.url.path))
        XCTAssertFalse(mockFileManager.fileExists(atPath: orphanFire.path))
    }

    @MainActor
    func testInboxPDFIsProtectedBeforeTheLaunchActionRuns() async throws {
        let inboxPDF = try makeInboxFile(named: "Launch.pdf")
        var buffered: AppAction? = .receivedURL(inboxPDF, fileManager: mockFileManager)
        let worker = ExternalPDFImportFireWorker(fileManager: mockFileManager)

        await worker.burnNormalModeData()
        XCTAssertTrue(mockFileManager.fileExists(atPath: inboxPDF.path))

        let launch = LaunchAction(actionToHandle: buffered, lastBackgroundDate: nil)
        buffered = nil
        guard case .openURL(let incomingURL, let reservation) = launch else { return XCTFail("Expected URL action") }
        XCTAssertEqual(incomingURL, inboxPDF)

        await worker.burnNormalModeData()
        XCTAssertTrue(mockFileManager.fileExists(atPath: inboxPDF.path))
        try XCTUnwrap(reservation).release()

        await worker.burnNormalModeData()
        XCTAssertFalse(mockFileManager.fileExists(atPath: inboxPDF.path))
    }

    func testUnavailablePDFBookmarkDoesNotDiscardInteractionState() {
        let tab = Tab.mock()
        let unavailableBookmark = Data("invalid bookmark".utf8)
        tab.externalPDFSessionBookmark = unavailableBookmark
        let state = Data.random()

        sut.saveState(state, for: tab)
        let restored = tab.archivalSnapshot()

        XCTAssertTrue(FileManager.default.fileExists(atPath: testPathForTab(tab)))
        XCTAssertEqual(sut.popLastStateForTab(restored), state)
        XCTAssertNil(restored.externalPDF)
        XCTAssertEqual(restored.externalPDFSessionBookmark, unavailableBookmark)

        restored.link = Link(title: nil, url: URL(fileURLWithPath: "/Documents/External.pdf"))
        XCTAssertNil(restored.archivalSnapshot().link)
    }

    func testPopLastStateReadsFromCacheLocation() {
        let state = Data.random()
        let tab = Tab.mock()
        
        sut.saveState(state, for: tab)
        let result = sut.popLastStateForTab(tab)

        XCTAssertEqual(result, state)
    }

    func testPopLastStateRemovesFileAfterReading() {
        let state = Data.random()
        let tab = Tab.mock()
        
        sut.saveState(state, for: tab)
        _ = sut.popLastStateForTab(tab)

        XCTAssertFalse(FileManager.default.fileExists(atPath: testPathForTab(tab)))
    }

    func testRemoveStateDeletesFile() {
        let state = Data.random()
        let tab = Tab.mock()

        sut.saveState(state, for: tab)
        sut.removeStateForTab(tab)
        
        XCTAssertFalse(FileManager.default.fileExists(atPath: testPathForTab(tab)))
    }

    func testCleanUpRemovesAllFiles() throws {
        for _ in 0..<10 {
            let state = Data.random()
            let tab = Tab.mock()

            sut.saveState(state, for: tab)
        }

        _ = sut.removeAll(excluding: [])

        XCTAssertTrue(try FileManager.default.contentsOfDirectory(atPath: testDirectory()).isEmpty)
    }

    func testCleanUpSkipsExclusions() throws {

        var excludedTabs = [Tab]()
        for i in 0..<10 {
            let state = Data.random()
            let tab = Tab.mock()

            sut.saveState(state, for: tab)

            if i % 3 == 0 {
                excludedTabs.append(tab)
            }
        }

        _ = sut.removeAll(excluding: excludedTabs)

        let directoryContents = try FileManager.default.contentsOfDirectory(atPath: testDirectory())

        XCTAssertEqual(Set(directoryContents), Set(excludedTabs.map(\.uid)))
    }

    private func testPathForTab(_ tab: Tab) -> String {
        testDirectory()
            .appendingPathComponent(tab.uid)
    }

    private func makeInboxFile(named name: String) throws -> URL {
        let inbox = mockFileManager.documentsRoot.appendingPathComponent("Inbox", isDirectory: true)
        try mockFileManager.createDirectory(at: inbox, withIntermediateDirectories: true)
        let url = inbox.appendingPathComponent(name)
        try Data("external fixture".utf8).write(to: url)
        return url
    }

    private func testDirectory() -> String {
        mockFileManager.cacheRoot.path
            .appendingPathComponent(Bundle.main.bundleIdentifier!)
            .appendingPathComponent("webview-interaction")
    }
}

private extension Tab {
    static func mock() -> Tab {
        Tab(link: Link(title: nil, url: URL(string: "https://example.com")!), lastViewedDate: nil)
    }
}

private final class MockFileManager: FileManager {
    let cacheRoot = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
        .appendingPathComponent(UUID().uuidString, isDirectory: true)
    var lastURLsDirectoryParameter: FileManager.SearchPathDirectory?
    var lastDomainMaskParameter: FileManager.SearchPathDomainMask?
    var documentsRoot: URL { cacheRoot.appendingPathComponent("Documents", isDirectory: true) }
    override var temporaryDirectory: URL { cacheRoot.appendingPathComponent("Temporary", isDirectory: true) }

    override func urls(for directory: FileManager.SearchPathDirectory, in domainMask: FileManager.SearchPathDomainMask) -> [URL] {
        lastURLsDirectoryParameter = directory
        lastDomainMaskParameter = domainMask

        return [directory == .documentDirectory ? documentsRoot : cacheRoot]
    }
}
