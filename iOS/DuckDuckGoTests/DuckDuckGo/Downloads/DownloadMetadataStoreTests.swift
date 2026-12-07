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

    func testFireReuseDoesNotExposeThePriorRegularDownloadDuringSearchOrAfterRestart() async throws {
        let fixture = try Fixture()
        defer { fixture.cleanUp() }
        do {
            let store = fixture.makeStore()
            try fixture.save("same.zip", to: store)
            try FileManager.default.removeItem(at: fixture.downloads.appendingPathComponent("same.zip"))

            async let concurrent = store.searchableDownloads()
            try fixture.save("same.zip", to: store, origin: .fire)

            let downloads = try await concurrent
            XCTAssertTrue(downloads.isEmpty)
        }

        let downloads = try await fixture.makeStore().searchableDownloads()
        XCTAssertTrue(downloads.isEmpty)
        XCTAssertTrue(FileManager.default.fileExists(atPath: fixture.downloads.appendingPathComponent("same.zip").path))
    }

    func testFireReuseCannotMoveTheFileWhenInvalidationFails() async throws {
        let fixture = try Fixture()
        defer { fixture.cleanUp() }
        let disk = try FailingStore(location: fixture.storage)
        let store = DownloadMetadataStore(downloadsDirectory: fixture.downloads, makeStore: { disk })
        try fixture.save("same.zip", to: store)
        let destination = fixture.downloads.appendingPathComponent("same.zip")
        try FileManager.default.removeItem(at: destination)
        disk.failWrites = true

        XCTAssertThrowsError(try fixture.save("same.zip", to: store, origin: .fire))
        XCTAssertFalse(FileManager.default.fileExists(atPath: destination.path))
    }

    func testMissingFilesArePrunedAndFailedMovesAreNotRecorded() async throws {
        let fixture = try Fixture()
        defer { fixture.cleanUp() }
        let store = fixture.makeStore()
        try fixture.save("deleted.zip", to: store)
        let deleted = fixture.downloads.appendingPathComponent("deleted.zip")
        try FileManager.default.removeItem(at: deleted)

        let missing = fixture.root.appendingPathComponent("missing")
        let destination = fixture.downloads.appendingPathComponent("failed.zip")
        XCTAssertThrowsError(try store.saveDownload(from: missing, to: destination, sourceURL: fixture.defaultSource, origin: .regular(siteDomain: nil)))
        let downloads = try await store.searchableDownloads()
        XCTAssertTrue(downloads.isEmpty)

        try Data().write(to: deleted)
        try Data().write(to: destination)
        let afterReplacement = try await store.searchableDownloads()
        XCTAssertTrue(afterReplacement.isEmpty)
    }

    func testSearchHidesPendingDeletionAndOnlyRestoresMetadataOnUndo() async throws {
        let fixture = try Fixture()
        defer { fixture.cleanUp() }
        let store = fixture.makeStore()
        try fixture.save("undo.zip", to: store)
        let file = fixture.downloads.appendingPathComponent("undo.zip")
        let undoDirectory = fixture.root.appendingPathComponent("undo", isDirectory: true)
        try FileManager.default.createDirectory(at: undoDirectory, withIntermediateDirectories: false)
        let staged = undoDirectory.appendingPathComponent("undo.zip")

        store.stageDeletion(in: undoDirectory) {
            (try? FileManager.default.moveItem(at: file, to: staged)) == nil ? [] : ["undo.zip"]
        }
        let pending = try await store.searchableDownloads()
        XCTAssertTrue(pending.isEmpty)

        store.finishDeletion(in: undoDirectory) {
            try? FileManager.default.moveItem(at: staged, to: file)
        }
        let restored = try await store.searchableDownloads()
        XCTAssertEqual(restored.map(\.fileName), ["undo.zip"])

        store.stageDeletion(in: undoDirectory) {
            (try? FileManager.default.moveItem(at: file, to: staged)) == nil ? [] : ["undo.zip"]
        }
        store.finishDeletion(in: undoDirectory) {
            try? FileManager.default.removeItem(at: staged)
        }
        let expired = try await store.searchableDownloads()
        XCTAssertTrue(expired.isEmpty)
        try Data().write(to: file)
        let afterReplacement = try await store.searchableDownloads()
        XCTAssertTrue(afterReplacement.isEmpty)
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

        func makeStore() -> DownloadMetadataStore {
            DownloadMetadataStore(downloadsDirectory: downloads, storageDirectory: storage)
        }

        func save(_ name: String,
                  to store: DownloadMetadataStore,
                  origin: DownloadOrigin = .regular(siteDomain: nil),
                  source: String? = nil) throws {
            let temporary = root.appendingPathComponent(UUID().uuidString)
            defer { try? FileManager.default.removeItem(at: temporary) }
            try Data().write(to: temporary)
            try store.saveDownload(from: temporary,
                                   to: downloads.appendingPathComponent(name),
                                   sourceURL: source.flatMap { URL(string: $0) } ?? defaultSource,
                                   origin: origin)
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
