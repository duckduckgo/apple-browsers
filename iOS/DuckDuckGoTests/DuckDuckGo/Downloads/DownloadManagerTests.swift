//
//  DownloadManagerTests.swift
//  DuckDuckGo
//
//  Copyright © 2022 DuckDuckGo. All rights reserved.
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
import WebKit
@_spi(Testing) import Persistence

@testable import DuckDuckGo
import WidgetKit

class DownloadManagerTests: XCTestCase {
    private let downloadManagerTestsHelper = DownloadTestsHelper(downloadsDirectory: DownloadManager().downloadsDirectory)

    override func setUp() {
        super.setUp()
        WKNavigationResponse.swizzleDealloc()
    }
    override func tearDown() {
        super.tearDown()
        WKNavigationResponse.restoreDealloc()
        downloadManagerTestsHelper.deleteAllFiles()
    }
    
    func testWhenIPadThenPKPassThenDownloadIsNotTemporary() throws {
        guard UIDevice.current.userInterfaceIdiom == .pad else { return }
        
        let notificationCenter = NotificationCenter()
        let downloadManager = DownloadManager(notificationCenter)
        
        let sessionSetup = MockSessionSetup(mimeType: "application/vnd.apple.pkpass", downloadManager: downloadManager)
        
        let download = try downloadManager.makeDownload(navigationResponse: sessionSetup.response, downloadSession: sessionSetup.session)!
        XCTAssertFalse(download.temporary, "Download should be not temporary")
    }
    
    func testNotificationTemporaryPKPassDownloadOnPhone() throws {
        guard UIDevice.current.userInterfaceIdiom == .phone else { return }
        
        let notificationCenter = NotificationCenter()
        let downloadManager = DownloadManager(notificationCenter)
        
        let sessionSetup = MockSessionSetup(mimeType: "application/vnd.apple.pkpass", downloadManager: downloadManager)
        
        let download = try downloadManager.makeDownload(navigationResponse: sessionSetup.response, downloadSession: sessionSetup.session)!
        XCTAssertTrue(download.temporary, "Download should be temporary")
        
        let expectation = expectation(description: "Download finish")
        
        notificationCenter.addObserver(forName: .downloadFinished, object: nil, queue: nil) { [self] notification in
          
            if downloadManagerTestsHelper.downloadForNotification(notification) == download {
                let (tmpPath, finalPath) = downloadManagerTestsHelper.temporaryAndFinalPathForDownload(download)

                XCTAssertTrue(downloadManagerTestsHelper.checkIfFileExists(tmpPath), "File should exist")
                XCTAssertFalse(downloadManagerTestsHelper.checkIfFileExists(finalPath), "File should not exist")
                expectation.fulfill()
            }
        }
        
        downloadManager.startDownload(download)
        wait(for: [expectation], timeout: 5)
    }
    
    func testNotificationTemporaryRealityDownload() throws {
        
        let notificationCenter = NotificationCenter()
        let downloadManager = DownloadManager(notificationCenter)

        let sessionSetup = MockSessionSetup(mimeType: "model/vnd.reality", downloadManager: downloadManager)
        
        let download = try downloadManager.makeDownload(navigationResponse: sessionSetup.response, downloadSession: sessionSetup.session)!
        XCTAssertTrue(download.temporary, "Download should be temporary")
        
        let expectation = expectation(description: "Download finish")
        
        notificationCenter.addObserver(forName: .downloadFinished, object: nil, queue: nil) { [self] notification in
           
            if downloadManagerTestsHelper.downloadForNotification(notification) == download {
                let (tmpPath, finalPath) = downloadManagerTestsHelper.temporaryAndFinalPathForDownload(download)

                XCTAssertTrue(downloadManagerTestsHelper.checkIfFileExists(tmpPath), "File should exist")
                XCTAssertFalse(downloadManagerTestsHelper.checkIfFileExists(finalPath), "File should not exist")
                expectation.fulfill()
            }
        }
        
        downloadManager.startDownload(download)
        wait(for: [expectation], timeout: 5)
        
    }
    
    func testNotificationTemporaryUSDZDownload() throws {
        let notificationCenter = NotificationCenter()
        let downloadManager = DownloadManager(notificationCenter)

        let sessionSetup = MockSessionSetup(mimeType: "model/vnd.usdz+zip", downloadManager: downloadManager)
        
        let download = try downloadManager.makeDownload(navigationResponse: sessionSetup.response, downloadSession: sessionSetup.session)!
        XCTAssertTrue(download.temporary, "Download should be temporary")
        
        let expectation = expectation(description: "Download finish")
        
        notificationCenter.addObserver(forName: .downloadFinished, object: nil, queue: nil) { [self] notification in
            
            if downloadManagerTestsHelper.downloadForNotification(notification) == download {
                let (tmpPath, finalPath) = downloadManagerTestsHelper.temporaryAndFinalPathForDownload(download)

                XCTAssertTrue(downloadManagerTestsHelper.checkIfFileExists(tmpPath), "File should exist")
                XCTAssertFalse(downloadManagerTestsHelper.checkIfFileExists(finalPath), "File should not exist")
                expectation.fulfill()
            }
        }
        
        downloadManager.startDownload(download)
        wait(for: [expectation], timeout: 5)
    }
    
    func testNotificationPermanentBinaryDownload() throws {
        let notificationCenter = NotificationCenter()
        let downloadManager = DownloadManager(notificationCenter)

        let sessionSetup = MockSessionSetup(mimeType: "application/octet-stream", downloadManager: downloadManager)
        
        let download = try downloadManager.makeDownload(navigationResponse: sessionSetup.response, downloadSession: sessionSetup.session)!
        XCTAssertFalse(download.temporary, "download should not be temporary")
        
        let expectation = expectation(description: "Download finish")
        
        notificationCenter.addObserver(forName: .downloadFinished, object: nil, queue: nil) { [self] notification in
           
            if downloadManagerTestsHelper.downloadForNotification(notification) == download {
                let (tmpPath, finalPath) = downloadManagerTestsHelper.temporaryAndFinalPathForDownload(download)

                XCTAssertFalse(downloadManagerTestsHelper.checkIfFileExists(tmpPath), "File should not exist")
                XCTAssertTrue(downloadManagerTestsHelper.checkIfFileExists(finalPath), "File should exist")
                expectation.fulfill()
            }
        }
        
        downloadManager.startDownload(download)
        wait(for: [expectation], timeout: 5)
    }
    
    func testClosurePermanentBinaryDownload() throws {
        let downloadManager = DownloadManager(NotificationCenter())
        let sessionSetup = MockSessionSetup(mimeType: "application/octet-stream", downloadManager: downloadManager)
        
        let download = try downloadManager.makeDownload(navigationResponse: sessionSetup.response, downloadSession: sessionSetup.session)!
        XCTAssertFalse(download.temporary, "download should not be temporary")
        
        let expectation = expectation(description: "Download finish")

        downloadManager.startDownload(download) { [self] error in
            let (tmpPath, finalPath) = downloadManagerTestsHelper.temporaryAndFinalPathForDownload(download)

            XCTAssertNil(error)
            XCTAssertFalse(downloadManagerTestsHelper.checkIfFileExists(tmpPath), "File should not exist")
            XCTAssertTrue(downloadManagerTestsHelper.checkIfFileExists(finalPath), "File should exist")
            expectation.fulfill()
        }
        wait(for: [expectation], timeout: 5)
    }
    
    func testIfFinishedDownloadIsRemovedFromList() throws {
        let notificationCenter = NotificationCenter()
        let downloadManager = DownloadManager(notificationCenter)

        let sessionSetup = MockSessionSetup(mimeType: "application/octet-stream", downloadManager: downloadManager, completionDelay: 1)
        let download = try downloadManager.makeDownload(navigationResponse: sessionSetup.response, downloadSession: sessionSetup.session)!
        let expectation = expectation(description: "Download finish")
        
        notificationCenter.addObserver(forName: .downloadFinished, object: nil, queue: nil) { [self] notification in
           
            if downloadManagerTestsHelper.downloadForNotification(notification) == download {
                XCTAssertEqual(downloadManager.downloadList.count, 0)
                expectation.fulfill()
            }
        }
        
        downloadManager.startDownload(download)
        XCTAssertEqual(downloadManager.downloadList.count, 1)

        wait(for: [expectation], timeout: 2)
    }
    
    func downloadForNotification(_ notification: Notification) -> Download {
        if let download = notification.userInfo?[DownloadManager.UserInfoKeys.download] as? Download {
            return download
        }
        fatalError("Should only be used to test valid downloads")
    }
    
    func testRTLSanitizing() throws {
        // Use Unicode escape sequences to avoid hidden bidirectional characters
        let spoofedName = "test.\u{202E}gpj\u{202C}"
        let expectedName = "test.gpj"
        let notificationCenter = NotificationCenter()
        let downloadManager = DownloadManager(notificationCenter)

        let sessionSetup = MockSessionSetup(mimeType: "application/octet-stream", downloadManager: downloadManager, filename: spoofedName)
        
        let download = try downloadManager.makeDownload(navigationResponse: sessionSetup.response, downloadSession: sessionSetup.session)!
        
        let expectation = expectation(description: "Download finish")
        
        notificationCenter.addObserver(forName: .downloadFinished, object: nil, queue: nil) { [self] notification in
           
            if downloadManagerTestsHelper.downloadForNotification(notification) == download {
                let (tmpPath, finalPath) = downloadManagerTestsHelper.temporaryAndFinalPathForDownload(download)
                
                XCTAssertFalse(downloadManagerTestsHelper.checkIfFileExists(tmpPath), "File should not exist")
                XCTAssertTrue(downloadManagerTestsHelper.checkIfFileExists(finalPath), "File should exist")
                XCTAssertEqual(expectedName, download.filename, "Names should be equal")
                expectation.fulfill()
            }
        }
        
        downloadManager.startDownload(download)
        wait(for: [expectation], timeout: 5)
    }
    
    func testDownloadListUniqueFilenames() throws {
        let numberOfFiles = 3
        var files = [String](repeating: "duck.txt", count: numberOfFiles)
        files.append(contentsOf: [String](repeating: "duck", count: numberOfFiles))
        
        let expectedList = ["duck", "duck 1", "duck 2", "duck.txt", "duck 1.txt", "duck 2.txt"]
        let downloadManager = DownloadManager()

        try files.forEach {
            let sessionSetup = MockSessionSetup(mimeType: "application/octet-stream", downloadManager: downloadManager, filename: $0)
             _ = try downloadManager.makeDownload(navigationResponse: sessionSetup.response, downloadSession: sessionSetup.session)!
        }
        
        let downloadListNames = downloadManager.downloadList.map { $0.filename }.sorted()
        
        XCTAssertEqual(downloadListNames, expectedList.sorted(), "Lists should be the same")
    }
    
    func testFileSystemUniqueFilenames() throws {
        let fileWithExtension = "duck.txt"
        let fileWithoutExtension = "duck"
        
        downloadManagerTestsHelper.createMockFile(on: downloadManagerTestsHelper.downloadsDirectory.appendingPathComponent(fileWithExtension))
        downloadManagerTestsHelper.createMockFile(on: downloadManagerTestsHelper.downloadsDirectory.appendingPathComponent(fileWithoutExtension))
        
        let numberOfFiles = 3
        var files = [String](repeating: fileWithExtension, count: numberOfFiles)
        files.append(contentsOf: [String](repeating: fileWithoutExtension, count: numberOfFiles))
        
        let expectedList = ["duck 1", "duck 2", "duck 3", "duck 1.txt", "duck 2.txt", "duck 3.txt"]
        let downloadManager = DownloadManager()

        try files.forEach {
            let sessionSetup = MockSessionSetup(mimeType: "application/octet-stream", downloadManager: downloadManager, filename: $0)
             _ = try downloadManager.makeDownload(navigationResponse: sessionSetup.response, downloadSession: sessionSetup.session)!
        }
        
        let downloadListNames = downloadManager.downloadList.map { $0.filename }.sorted()
        
        XCTAssertEqual(downloadListNames, expectedList.sorted(), "Lists should be the same")

    }
    
    func testWhenDownloadManagerInitializedThenDownloadsDirectoryNotCreated() {
        // Given
        let handler = DownloadsDirectoryHandler()
        // Clean up if directory exists
        try? FileManager.default.removeItem(at: handler.downloadsDirectory)
        
        // When
        _ = DownloadManager(NotificationCenter(), downloadsDirectoryHandler: handler)
        
        // Then
        XCTAssertFalse(handler.downloadsDirectoryExists(), "Directory should not exist after initialization")
    }
    
    func testWhenNonTemporaryDownloadCompletesThenDownloadsDirectoryCreated() throws {
        // Given
        let handler = DownloadsDirectoryHandler()
        try? FileManager.default.removeItem(at: handler.downloadsDirectory)
        
        let notificationCenter = NotificationCenter()
        let downloadManager = DownloadManager(notificationCenter, downloadsDirectoryHandler: handler)
        
        // Verify directory doesn't exist yet
        XCTAssertFalse(handler.downloadsDirectoryExists())
        
        // When
        let sessionSetup = MockSessionSetup(mimeType: "application/octet-stream", downloadManager: downloadManager)
        let download = try downloadManager.makeDownload(navigationResponse: sessionSetup.response, downloadSession: sessionSetup.session)!
        
        let expectation = expectation(description: "Download finish")
        notificationCenter.addObserver(forName: .downloadFinished, object: nil, queue: nil) { _ in
            expectation.fulfill()
        }
        
        downloadManager.startDownload(download)
        wait(for: [expectation], timeout: 5)
        
        // Then
        XCTAssertTrue(handler.downloadsDirectoryExists(), "Directory should exist after non-temporary download")
    }
    
    func testWhenTemporaryDownloadCompletesThenDownloadsDirectoryNotCreated() throws {
        // Given
        let handler = DownloadsDirectoryHandler()
        try? FileManager.default.removeItem(at: handler.downloadsDirectory)
        
        let notificationCenter = NotificationCenter()
        let downloadManager = DownloadManager(notificationCenter, downloadsDirectoryHandler: handler)
        
        // When
        let sessionSetup = MockSessionSetup(mimeType: "model/vnd.usdz+zip", downloadManager: downloadManager)
        let download = try downloadManager.makeDownload(navigationResponse: sessionSetup.response, downloadSession: sessionSetup.session)!
        
        XCTAssertTrue(download.temporary, "Download should be temporary")
        
        let expectation = expectation(description: "Download finish")
        
        notificationCenter.addObserver(forName: .downloadFinished, object: nil, queue: nil) { _ in
            expectation.fulfill()
        }
        
        downloadManager.startDownload(download)
        wait(for: [expectation], timeout: 5)
        
        // Then
        XCTAssertFalse(handler.downloadsDirectoryExists(), "Directory should not exist after temporary download")
    }

    func testReplacesDestinationAndReportsSuccessWhenMetadataStoreCannotOpen() throws {
        let handler = DownloadsDirectoryHandler()
        let store = DownloadMetadataStore(downloadsDirectory: handler.downloadsDirectory,
                                          isEnabled: { true },
                                          makeStore: { _ in throw CocoaError(.fileWriteNoPermission) },
                                          removeRegistryFile: { throw CocoaError(.fileWriteNoPermission) },
                                          clearIntentURL: nil)
        let notifications = NotificationCenter()
        let observation = store.observeDownloads(notificationCenter: notifications)
        defer { observation.cancel() }
        let manager = DownloadManager(notifications, downloadsDirectoryHandler: handler)
        let setup = MockSessionSetup(mimeType: "application/octet-stream", downloadManager: manager, filename: "collision.zip")
        let download = try XCTUnwrap(manager.makeDownload(navigationResponse: setup.response,
                                                          downloadSession: setup.session,
                                                          origin: .regular(siteDomain: nil)))
        let source = try XCTUnwrap(setup.session.temporaryFilePath)
        let replacement = Data("replacement".utf8)
        try replacement.write(to: source)
        handler.createDownloadsDirectoryIfNeeded()
        let destination = handler.downloadsDirectory.appendingPathComponent(download.filename)
        try Data("existing".utf8).write(to: destination)

        let finished = expectation(description: "Download completed")
        let observer = notifications.addObserver(forName: .downloadFinished, object: nil, queue: nil) { notification in
            XCTAssertNil(notification.userInfo?[DownloadManager.UserInfoKeys.error])
            finished.fulfill()
        }
        defer { notifications.removeObserver(observer) }
        manager.startDownload(download)
        wait(for: [finished], timeout: 5)

        XCTAssertEqual(download.location, destination)
        XCTAssertEqual(try Data(contentsOf: destination), replacement)
    }

    func testFilenameCanBeReusedWhileUndoIsAvailable() throws {
        let handler = DownloadsDirectoryHandler()
        let manager = DownloadManager(downloadsDirectoryHandler: handler)
        handler.createDownloadsDirectoryIfNeeded()
        let file = handler.downloadsDirectory.appendingPathComponent("undo.zip")
        try Data().write(to: file)
        let undoDirectory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: undoDirectory, withIntermediateDirectories: false)
        try FileManager.default.moveItem(at: file, to: undoDirectory.appendingPathComponent(file.lastPathComponent))
        defer { try? FileManager.default.removeItem(at: undoDirectory) }

        let setup = MockSessionSetup(mimeType: "application/octet-stream", downloadManager: manager, filename: "undo.zip")
        defer {
            if let source = setup.session.temporaryFilePath {
                try? FileManager.default.removeItem(at: source)
            }
        }
        let download = try XCTUnwrap(manager.makeDownload(navigationResponse: setup.response,
                                                          downloadSession: setup.session,
                                                          origin: .fire))
        XCTAssertEqual(download.filename, file.lastPathComponent)
    }

    func testMetadataObservesOnlySuccessfulPermanentRegularDownloads() async throws {
        let handler = DownloadsDirectoryHandler()
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = DownloadMetadataStore(downloadsDirectory: handler.downloadsDirectory, storageDirectory: directory, isEnabled: { true })
        let notifications = NotificationCenter()
        let observation = store.observeDownloads(notificationCenter: notifications)
        defer { observation.cancel() }
        let manager = DownloadManager(notifications, downloadsDirectoryHandler: handler)

        for (name, origin, isTemporary, isMissing) in [
            ("regular.zip", DownloadOrigin.regular(siteDomain: nil), false, false),
            ("fire.zip", .fire, false, false),
            ("missing.zip", .regular(siteDomain: nil), false, true),
            ("preview.zip", .regular(siteDomain: nil), true, false)
        ] {
            let setup = MockSessionSetup(mimeType: "application/octet-stream", downloadManager: manager, filename: name)
            if isMissing {
                try FileManager.default.removeItem(at: XCTUnwrap(setup.session.temporaryFilePath))
            }
            let download = try XCTUnwrap(manager.makeDownload(navigationResponse: setup.response,
                                                              downloadSession: setup.session,
                                                              temporary: isTemporary,
                                                              origin: origin))
            let finished = expectFinish(of: download, on: notifications)
            manager.startDownload(download)
            await fulfillment(of: [finished], timeout: 5)
            if isTemporary, let location = download.location {
                try? FileManager.default.removeItem(at: location)
            }
        }

        let results = try await store.searchableDownloads()
        XCTAssertEqual(results.map(\.fileName), ["regular.zip"])
        XCTAssertTrue(FileManager.default.fileExists(atPath: handler.downloadsDirectory.appendingPathComponent("fire.zip").path))
    }

    func testMissingTemporaryFilePreservesSessionCompletionResult() throws {
        let notifications = NotificationCenter()
        let manager = DownloadManager(notifications)
        let setup = MockSessionSetup(mimeType: "model/vnd.usdz+zip", downloadManager: manager)
        let source = try XCTUnwrap(setup.session.temporaryFilePath)
        try FileManager.default.removeItem(at: source)
        let download = try XCTUnwrap(manager.makeDownload(navigationResponse: setup.response,
                                                          downloadSession: setup.session,
                                                          temporary: true))

        let finished = expectation(description: "Session completion returned")
        manager.startDownload(download) { error in
            XCTAssertNil(error)
            finished.fulfill()
        }
        wait(for: [finished], timeout: 5)
        XCTAssertNil(download.location)
    }

    // MARK: - New downloads count

    func testWhenUnseenDownloadIsActiveThenItCounts() throws {
        let (downloadManager, notificationCenter) = makeDownloadManagerWithNoNewDownloads()
        let sessionSetup = MockSessionSetup(mimeType: "application/octet-stream", downloadManager: downloadManager)
        let download = try XCTUnwrap(downloadManager.makeDownload(navigationResponse: sessionSetup.response, downloadSession: sessionSetup.session))
        let finished = expectFinish(of: download, on: notificationCenter)

        downloadManager.startDownload(download)

        XCTAssertEqual(downloadManager.unseenDownloadsCount, 1)
        wait(for: [finished], timeout: 5)
    }

    func testWhenUnseenDownloadFinishesThenItCounts() throws {
        let (downloadManager, notificationCenter) = makeDownloadManagerWithNoNewDownloads()

        try startAndFinishDownload(mimeType: "application/octet-stream", downloadManager: downloadManager, notificationCenter: notificationCenter)

        XCTAssertEqual(downloadManager.unseenDownloadsCount, 1)
    }

    func testWhenTemporaryDownloadFinishesThenItDoesNotCount() throws {
        let (downloadManager, notificationCenter) = makeDownloadManagerWithNoNewDownloads()

        try startAndFinishDownload(mimeType: "model/vnd.usdz+zip", downloadManager: downloadManager, notificationCenter: notificationCenter)

        XCTAssertEqual(downloadManager.unseenDownloadsCount, 0)
    }

    func testWhenDownloadFailsThenItDoesNotCount() throws {
        let (downloadManager, notificationCenter) = makeDownloadManagerWithNoNewDownloads()

        try startAndFinishDownload(mimeType: "application/octet-stream",
                                   downloadManager: downloadManager,
                                   notificationCenter: notificationCenter,
                                   error: URLError(.networkConnectionLost))

        XCTAssertEqual(downloadManager.unseenDownloadsCount, 0)
    }

    func testWhenDownloadedFileIsRemovedFromDownloadsDirectoryThenItStopsCounting() throws {
        let (downloadManager, notificationCenter) = makeDownloadManagerWithNoNewDownloads()
        let download = try startAndFinishDownload(mimeType: "application/octet-stream",
                                                  downloadManager: downloadManager,
                                                  notificationCenter: notificationCenter)

        try FileManager.default.removeItem(at: downloadManager.downloadsDirectory.appendingPathComponent(download.filename))

        XCTAssertEqual(downloadManager.unseenDownloadsCount, 0)
    }

    func testWhenAllDownloadsMarkedSeenThenCountIsZero() throws {
        let (downloadManager, notificationCenter) = makeDownloadManagerWithNoNewDownloads()
        try startAndFinishDownload(mimeType: "application/octet-stream", downloadManager: downloadManager, notificationCenter: notificationCenter)
        try startAndFinishDownload(mimeType: "application/octet-stream", downloadManager: downloadManager, notificationCenter: notificationCenter)
        XCTAssertEqual(downloadManager.unseenDownloadsCount, 2)

        downloadManager.markAllDownloadsSeen()

        XCTAssertEqual(downloadManager.unseenDownloadsCount, 0)
    }

    func testWhenAppRelaunchesThenFinishedUnseenDownloadsStillCount() throws {
        let storage = InMemoryKeyValueStore()
        let (downloadManager, notificationCenter) = makeDownloadManagerWithNoNewDownloads(storage: storage)
        try startAndFinishDownload(mimeType: "application/octet-stream", downloadManager: downloadManager, notificationCenter: notificationCenter)

        let relaunchedDownloadManager = DownloadManager(NotificationCenter(), storage: storage.keyedStoring())

        XCTAssertEqual(relaunchedDownloadManager.unseenDownloadsCount, 1)
    }

    private func makeDownloadManagerWithNoNewDownloads(storage: InMemoryKeyValueStore = InMemoryKeyValueStore()) -> (DownloadManager, NotificationCenter) {
        let notificationCenter = NotificationCenter()
        let downloadManager = DownloadManager(notificationCenter, storage: storage.keyedStoring())
        return (downloadManager, notificationCenter)
    }

    private func expectFinish(of download: Download, on notificationCenter: NotificationCenter) -> XCTestExpectation {
        let finished = expectation(description: "Download finish")
        notificationCenter.addObserver(forName: .downloadFinished, object: nil, queue: nil) { [downloadManagerTestsHelper] notification in
            if downloadManagerTestsHelper.downloadForNotification(notification) == download {
                finished.fulfill()
            }
        }
        return finished
    }

    @discardableResult
    private func startAndFinishDownload(mimeType: String,
                                        downloadManager: DownloadManager,
                                        notificationCenter: NotificationCenter,
                                        error: Error? = nil) throws -> Download {
        let sessionSetup = MockSessionSetup(mimeType: mimeType, downloadManager: downloadManager)
        sessionSetup.session.error = error
        let download = try XCTUnwrap(downloadManager.makeDownload(navigationResponse: sessionSetup.response, downloadSession: sessionSetup.session))
        let finished = expectFinish(of: download, on: notificationCenter)
        downloadManager.startDownload(download)
        wait(for: [finished], timeout: 5)
        return download
    }
}
