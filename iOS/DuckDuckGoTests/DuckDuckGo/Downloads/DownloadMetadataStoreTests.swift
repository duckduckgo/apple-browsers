//
//  DownloadMetadataStoreTests.swift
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

import Foundation
import Persistence
import XCTest

@testable import DuckDuckGo

final class DownloadMetadataStoreTests: XCTestCase {
    func testPersistsOnlyCompletedRegularDownloadsWithSanitizedSourceAndSaveTime() async throws {
        let fixture = try Fixture()
        defer { fixture.cleanUp() }
        try Data().write(to: fixture.downloads.appendingPathComponent("existing.zip"))

        let start = Date()
        do {
            let store = fixture.makeStore()
            try fixture.save("regular.zip", to: store, source: "https://user:password@example.org/files/zip?secret=1#fragment")
            try fixture.save("fire.zip", to: store, origin: .fire)
            try fixture.save("local.zip", to: store, source: "blob:https://example.org/private")
            _ = try await store.searchableDownloads()
        }
        let end = Date()

        let downloads = try await fixture.makeStore().searchableDownloads()
        XCTAssertEqual(downloads.map(\.fileName).sorted(), ["local.zip", "regular.zip"])
        let regular = try XCTUnwrap(downloads.first { $0.fileName == "regular.zip" })
        XCTAssertEqual(regular.sourceURL?.absoluteString, "https://example.org/files/zip")
        XCTAssertGreaterThanOrEqual(regular.modified, start)
        XCTAssertLessThanOrEqual(regular.modified, end)
        XCTAssertNil(downloads.first { $0.fileName == "local.zip" }?.sourceURL)
        XCTAssertEqual(try fixture.storage.resourceValues(forKeys: [.isExcludedFromBackupKey]).isExcludedFromBackup, true)
    }

    func testFireReplacementWithSameNameAndBytesDoesNotInheritMetadataAfterRestart() async throws {
        let fixture = try Fixture()
        defer { fixture.cleanUp() }
        do {
            let store = fixture.makeStore()
            try fixture.save("same.zip", to: store)
            let downloads = try await store.searchableDownloads()
            XCTAssertEqual(downloads.map(\.fileName), ["same.zip"])
        }
        let destination = fixture.downloads.appendingPathComponent("same.zip")
        try FileManager.default.removeItem(at: destination)
        let reopened = fixture.makeStore()
        try fixture.save("same.zip", to: reopened, origin: .fire)

        let downloads = try await reopened.searchableDownloads()
        XCTAssertTrue(downloads.isEmpty)
        XCTAssertTrue(FileManager.default.fileExists(atPath: destination.path))
    }

    func testFireReplacementStaysUnsearchableWhenStaleMetadataCannotBeRemoved() async throws {
        let fixture = try Fixture()
        defer { fixture.cleanUp() }
        let disk = try FailingStore(location: fixture.storage)
        let store = DownloadMetadataStore(downloadsDirectory: fixture.downloads, isEnabled: { true }, makeStore: { _ in disk })
        try fixture.save("same.zip", to: store)
        let before = try await store.searchableDownloads()
        XCTAssertEqual(before.map(\.fileName), ["same.zip"])
        let destination = fixture.downloads.appendingPathComponent("same.zip")
        try FileManager.default.removeItem(at: destination)
        disk.failWrites = true

        try fixture.save("same.zip", to: store, origin: .fire)
        let after = try await store.searchableDownloads()
        XCTAssertTrue(after.isEmpty)
        XCTAssertTrue(FileManager.default.fileExists(atPath: destination.path))
    }

    func testCompletedFileRemainsWhenMetadataCannotBeWritten() async throws {
        let fixture = try Fixture()
        defer { fixture.cleanUp() }
        let disk = try FailingStore(location: fixture.storage)
        disk.failWrites = true
        let store = DownloadMetadataStore(downloadsDirectory: fixture.downloads, isEnabled: { true }, makeStore: { _ in disk })
        try fixture.save("saved.zip", to: store)

        let downloads = try await store.searchableDownloads()
        XCTAssertTrue(downloads.isEmpty)
        XCTAssertTrue(FileManager.default.fileExists(atPath: fixture.downloads.appendingPathComponent("saved.zip").path))
    }

    func testSearchHidesPendingDeletionAndOnlyRestoresMetadataOnUndo() async throws {
        let fixture = try Fixture()
        defer { fixture.cleanUp() }
        let store = fixture.makeStore()
        try fixture.save("undo.zip", to: store)
        _ = try await store.searchableDownloads()
        let file = fixture.downloads.appendingPathComponent("undo.zip")
        let undoDirectory = fixture.root.appendingPathComponent("undo", isDirectory: true)
        try FileManager.default.createDirectory(at: undoDirectory, withIntermediateDirectories: false)
        let staged = undoDirectory.appendingPathComponent("undo.zip")
        store.beginDeletion(of: [file], in: undoDirectory)
        try FileManager.default.moveItem(at: file, to: staged)
        let pending = try await store.searchableDownloads()
        XCTAssertTrue(pending.isEmpty)

        try fixture.save("undo.zip", to: store, origin: .fire)
        let fireWhileUndoIsAvailable = try await store.searchableDownloads()
        XCTAssertTrue(fireWhileUndoIsAvailable.isEmpty)
        try FileManager.default.removeItem(at: file)
        try FileManager.default.moveItem(at: staged, to: file)
        store.endDeletion(in: undoDirectory)
        let restored = try await store.searchableDownloads()
        XCTAssertEqual(restored.map(\.fileName), ["undo.zip"])

        store.beginDeletion(of: [file], in: undoDirectory)
        try FileManager.default.moveItem(at: file, to: staged)
        try FileManager.default.removeItem(at: staged)
        store.endDeletion(in: undoDirectory)
        let expired = try await store.searchableDownloads()
        XCTAssertTrue(expired.isEmpty)
    }

    func testFeatureOffDoesNotCreateStorageAndFireCanClearExistingMetadata() async throws {
        let fixture = try Fixture()
        defer { fixture.cleanUp() }
        let flag = Flag()
        let store = fixture.makeStore(isEnabled: { flag.isOn })
        flag.isOn = false
        try fixture.save("disabled.zip", to: store)
        try await store.clear(.all)
        try await store.clear(.sites(["example.org"]))
        let disabled = try await store.searchableDownloads()
        XCTAssertTrue(disabled.isEmpty)
        XCTAssertFalse(FileManager.default.fileExists(atPath: fixture.storage.path))

        flag.isOn = true
        try fixture.save("enabled.zip", to: store, origin: .regular(siteDomain: "example.org"))
        let enabled = try await store.searchableDownloads()
        XCTAssertEqual(enabled.map(\.fileName), ["enabled.zip"])

        flag.isOn = false
        try await store.clear(.sites(["www.example.org"]))
        flag.isOn = true
        let cleared = try await store.searchableDownloads()
        XCTAssertTrue(cleared.isEmpty)
        XCTAssertTrue(FileManager.default.fileExists(atPath: fixture.downloads.appendingPathComponent("enabled.zip").path))
    }

    func testFilenameOnlyEntriesAreNotReturnedForExistingFiles() async throws {
        let fixture = try Fixture()
        defer { fixture.cleanUp() }
        try Data().write(to: fixture.downloads.appendingPathComponent("old.zip"))
        try FileManager.default.createDirectory(at: fixture.storage, withIntermediateDirectories: true)
        let legacy = try PropertyListSerialization.data(fromPropertyList: ["version": 1, "entries": ["old.zip": [:]]],
                                                       format: .binary, options: 0)
        do {
            let store = try KeyValueFileStore(location: fixture.storage, name: "DownloadMetadata.plist")
            try store.set(legacy, forKey: "registry")
        }

        let downloads = try await fixture.makeStore().searchableDownloads()
        XCTAssertTrue(downloads.isEmpty)
        XCTAssertTrue(FileManager.default.fileExists(atPath: fixture.downloads.appendingPathComponent("old.zip").path))
    }

    func testClearsMetadataByOriginOrSourceDomainAndKeepsFiles() async throws {
        let fixture = try Fixture()
        defer { fixture.cleanUp() }
        let store = fixture.makeStore()
        try fixture.save("by-origin.zip", to: store, origin: .regular(siteDomain: "example.com"), source: "https://cdn.example.net/file")
        try fixture.save("by-source.zip", to: store, origin: .regular(siteDomain: "example.net"), source: "https://cdn.example.com/file")
        try fixture.save("unrelated.zip", to: store, origin: .regular(siteDomain: "example.org"))

        try await store.clear(.sites(["www.example.com"]))
        let remaining = try await store.searchableDownloads()
        XCTAssertEqual(remaining.map(\.fileName), ["unrelated.zip"])

        try await store.clear(.all)
        let cleared = try await store.searchableDownloads()
        XCTAssertTrue(cleared.isEmpty)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: fixture.downloads.path).count, 3)
    }

    func testUnavailableRegistryReadIsPropagated() async throws {
        let fixture = try Fixture()
        defer { fixture.cleanUp() }
        let storage = fixture.storage
        try FileManager.default.createDirectory(at: storage, withIntermediateDirectories: true)
        try Data("invalid property list".utf8).write(to: storage.appendingPathComponent("DownloadMetadata.plist"))

        do {
            _ = try await fixture.makeStore().searchableDownloads()
            XCTFail("Expected the registry read to fail")
        } catch {
            XCTAssertEqual((error as NSError).domain, "Persistence")
        }
    }

    private struct Fixture {
        let root: URL
        let downloads: URL
        let storage: URL
        let defaultSource = URL(string: "https://example.org/download")!

        init() throws {
            root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
            downloads = root.appendingPathComponent("Downloads", isDirectory: true)
            storage = root.appendingPathComponent("Metadata", isDirectory: true)
            try FileManager.default.createDirectory(at: downloads, withIntermediateDirectories: true)
        }

        func cleanUp() {
            try? FileManager.default.removeItem(at: root)
        }

        func makeStore(isEnabled: @escaping () -> Bool = { true }) -> DownloadMetadataStore {
            DownloadMetadataStore(downloadsDirectory: downloads, storageDirectory: storage, isEnabled: isEnabled)
        }

        func save(_ name: String,
                  to store: DownloadMetadataStore,
                  origin: DownloadOrigin = .regular(siteDomain: nil),
                  source: String? = nil) throws {
            let temporary = root.appendingPathComponent(UUID().uuidString)
            defer { try? FileManager.default.removeItem(at: temporary) }
            try Data().write(to: temporary)
            let identity = store.identityForRecording(at: temporary, origin: origin)
            let destination = downloads.appendingPathComponent(name)
            try FileManager.default.moveItem(at: temporary, to: destination)
            if let identity, case .regular(let siteDomain) = origin {
                store.recordSavedDownload(at: destination,
                                          identity: identity,
                                          sourceURL: source.flatMap { URL(string: $0) } ?? defaultSource,
                                          siteDomain: siteDomain)
            }
        }
    }

    private final class Flag {
        private let lock = NSLock()
        private var value = true

        var isOn: Bool {
            get { lock.withLock { value } }
            set { lock.withLock { value = newValue } }
        }
    }

    private final class FailingStore: ThrowingKeyValueStoring {
        private let store: KeyValueFileStore
        var failWrites = false

        init(location: URL) throws {
            try FileManager.default.createDirectory(at: location, withIntermediateDirectories: true)
            store = try KeyValueFileStore(location: location, name: "test.plist")
        }

        func object(forKey key: String) throws -> Any? {
            try store.object(forKey: key)
        }

        func set(_ value: Any?, forKey key: String) throws {
            if failWrites { throw CocoaError(.fileWriteNoPermission) }
            try store.set(value, forKey: key)
        }

        func removeObject(forKey key: String) throws {
            if failWrites { throw CocoaError(.fileWriteNoPermission) }
            try store.removeObject(forKey: key)
        }
    }
}
