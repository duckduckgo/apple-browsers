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

import Combine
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

    func testUnindexedReplacementDoesNotInheritMetadataAfterRestart() async throws {
        let fixture = try Fixture()
        defer { fixture.cleanUp() }
        let file = fixture.downloads.appendingPathComponent("reused.txt")
        let replacement = Data("chat export".utf8)
        do {
            let store = fixture.makeStore()
            try fixture.save("reused.txt", to: store)
            try fixture.save("unrelated.zip", to: store)
            let before = try await store.searchableDownloads()
            XCTAssertEqual(Set(before.map(\.fileName)), ["reused.txt", "unrelated.zip"])

            try FileManager.default.removeItem(at: file)
            let write = store.beginUnindexedWrite(fileName: file.lastPathComponent)
            try replacement.write(to: file)
            write.cancel()

            let remaining = try await store.searchableDownloads()
            XCTAssertEqual(remaining.map(\.fileName), ["unrelated.zip"])
        }

        let reopened = try await fixture.makeStore().searchableDownloads()
        XCTAssertEqual(reopened.map(\.fileName), ["unrelated.zip"])
        XCTAssertEqual(try Data(contentsOf: file), replacement)
    }

    func testAnOverlappingUnindexedWriteSuppressesOnlyTheOverlappingDownload() async throws {
        let fixture = try Fixture()
        defer { fixture.cleanUp() }
        let store = fixture.makeStore()
        let file = "overlap.zip"
        let outcome = DownloadMetadataStore.SaveOutcome.regular(sourceURL: fixture.defaultSource, siteDomain: nil)

        for unindexedWriteStartsFirst in [true, false] {
            let id = UUID()
            let origin = DownloadOrigin.regular(siteDomain: nil)
            let start = DownloadMetadataStore.Event.downloadStarted(id: id, fileName: file, origin: origin, sourceURL: fixture.defaultSource)
            let write: AnyCancellable
            if unindexedWriteStartsFirst {
                write = store.beginUnindexedWrite(fileName: file)
                store.receive(start)
            } else {
                store.receive(start)
                write = store.beginUnindexedWrite(fileName: file)
            }
            write.cancel()
            try fixture.finishSave(file, id: id, in: store, outcome: outcome)

            let results = try await store.searchableDownloads()
            XCTAssertTrue(results.isEmpty)
        }

        try fixture.save(file, to: store)
        let laterResults = try await store.searchableDownloads()
        XCTAssertEqual(laterResults.map(\.fileName), [file])
    }

    func testRegistryFileIsRemovedWhenReplacingAnEntryCannotBePersisted() async throws {
        let fixture = try Fixture()
        defer { fixture.cleanUp() }
        let faults = Faults()
        do {
            let store = fixture.makeStore(faults: faults)
            try fixture.save("same.zip", to: store)
            try fixture.save("other.zip", to: store)
            let before = try await store.searchableDownloads()
            XCTAssertEqual(Set(before.map(\.fileName)), ["same.zip", "other.zip"])

            faults.failWrites = true
            try fixture.save("same.zip", to: store, origin: .fire)
            let after = try await store.searchableDownloads()
            XCTAssertTrue(after.isEmpty)
            XCTAssertFalse(FileManager.default.fileExists(atPath: fixture.registry.path))
        }

        let reopened = try await fixture.makeStore().searchableDownloads()
        XCTAssertTrue(reopened.isEmpty)
        XCTAssertTrue(FileManager.default.fileExists(atPath: fixture.downloads.appendingPathComponent("same.zip").path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: fixture.downloads.appendingPathComponent("other.zip").path))
    }

    func testSearchStaysEmptyForTheSessionWhenBothRegistryRemovalsFail() async throws {
        let fixture = try Fixture()
        defer { fixture.cleanUp() }
        let faults = Faults()
        let store = fixture.makeStore(faults: faults)
        try fixture.save("same.zip", to: store)
        let before = try await store.searchableDownloads()
        XCTAssertEqual(before.map(\.fileName), ["same.zip"])

        faults.failWrites = true
        faults.failRemoval = true
        try fixture.save("same.zip", to: store, origin: .fire)
        let after = try await store.searchableDownloads()
        XCTAssertTrue(after.isEmpty)
        XCTAssertTrue(FileManager.default.fileExists(atPath: fixture.registry.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: fixture.downloads.appendingPathComponent("same.zip").path))

        faults.failWrites = false
        faults.failRemoval = false
        try fixture.save("new.zip", to: store)
        let later = try await store.searchableDownloads()
        XCTAssertTrue(later.isEmpty)
    }

    func testCompletedFileRemainsWhenMetadataCannotBeWritten() async throws {
        let fixture = try Fixture()
        defer { fixture.cleanUp() }
        let faults = Faults()
        faults.failWrites = true
        let store = fixture.makeStore(faults: faults)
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
        let deleted = try fixture.beginDeletion("undo.zip", in: store)
        let pending = try await store.searchableDownloads()
        XCTAssertTrue(pending.isEmpty)

        try fixture.undo(deleted, in: store)
        let restored = try await store.searchableDownloads()
        XCTAssertEqual(restored.map(\.fileName), ["undo.zip"])

        let deletedAgain = try fixture.beginDeletion("undo.zip", in: store)
        store.receive(.deletionFinished(directory: deletedAgain.deletingLastPathComponent(), restoredNames: []))
        let expired = try await store.searchableDownloads()
        XCTAssertTrue(expired.isEmpty)
    }

    func testUndoDoesNotIndexTheFileWhenAnInFlightFireDownloadReplacesIt() async throws {
        let fixture = try Fixture()
        defer { fixture.cleanUp() }
        let id = UUID()
        do {
            let store = fixture.makeStore()
            try fixture.save("same.zip", to: store)
            let deleted = try fixture.beginDeletion("same.zip", in: store)

            store.receive(.downloadStarted(id: id, fileName: "same.zip", origin: .fire, sourceURL: fixture.defaultSource))
            try fixture.undo(deleted, in: store)
            let pending = try await store.searchableDownloads()
            XCTAssertTrue(pending.isEmpty)

            try fixture.finishSave("same.zip", id: id, in: store, outcome: .savedWithoutMetadata)
            let after = try await store.searchableDownloads()
            XCTAssertTrue(after.isEmpty)
        }

        let reopened = try await fixture.makeStore().searchableDownloads()
        XCTAssertTrue(reopened.isEmpty)
    }

    func testUndoMetadataReturnsIfTheInFlightDownloadFailsAndLeavesTheRestoredFile() async throws {
        let fixture = try Fixture()
        defer { fixture.cleanUp() }
        let store = fixture.makeStore()
        try fixture.save("same.zip", to: store)
        let deleted = try fixture.beginDeletion("same.zip", in: store)

        let id = UUID()
        store.receive(.downloadStarted(id: id, fileName: "same.zip", origin: .regular(siteDomain: nil), sourceURL: fixture.defaultSource))
        try fixture.undo(deleted, in: store)
        store.receive(.downloadFinished(id: id, fileName: "same.zip", outcome: .failed))

        let results = try await store.searchableDownloads()
        XCTAssertEqual(results.map(\.fileName), ["same.zip"])
    }

    func testClearingDuringUndoDoesNotRestoreClearedMetadata() async throws {
        let fixture = try Fixture()
        defer { fixture.cleanUp() }
        let store = fixture.makeStore()
        try fixture.save("same.zip", to: store, origin: .regular(siteDomain: "example.com"))
        let deleted = try fixture.beginDeletion("same.zip", in: store)

        try await store.clear(.sites(["example.com"]))
        try fixture.undo(deleted, in: store)

        let results = try await store.searchableDownloads()
        XCTAssertTrue(results.isEmpty)
        XCTAssertTrue(FileManager.default.fileExists(atPath: fixture.downloads.appendingPathComponent("same.zip").path))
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

    func testDownloadObservationInvalidatesReusedFilenameWhileFeatureIsOff() async throws {
        let fixture = try Fixture()
        defer { fixture.cleanUp() }
        let flag = Flag()
        let store = fixture.makeStore(isEnabled: { flag.isOn })
        try fixture.save("same.zip", to: store)
        let original = try await store.searchableDownloads()
        XCTAssertEqual(original.map(\.fileName), ["same.zip"])

        flag.isOn = false
        let notifications = NotificationCenter()
        store.startObservingDownloads(notificationCenter: notifications)
        let session = MockDownloadSession()
        defer { session.delegate = nil }
        let download = Download(url: fixture.defaultSource,
                                filename: "same.zip",
                                mimeType: .octetStream,
                                temporary: false,
                                downloadSession: session,
                                origin: .fire)
        let userInfo = [DownloadManager.UserInfoKeys.download: download]
        notifications.post(name: .downloadStarted, object: nil, userInfo: userInfo)
        let destination = fixture.downloads.appendingPathComponent(download.filename)
        try Data("replacement".utf8).write(to: destination)
        download.location = destination
        notifications.post(name: .downloadFinished, object: nil, userInfo: userInfo)
        let disabled = try await store.searchableDownloads()
        XCTAssertTrue(disabled.isEmpty)

        flag.isOn = true
        let reenabling = try await store.searchableDownloads()
        XCTAssertTrue(reenabling.isEmpty)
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

    func testFailedSiteClearingDoesNotReturnOldEntriesAfterRestart() async throws {
        let fixture = try Fixture()
        defer { fixture.cleanUp() }
        let faults = Faults()
        do {
            let store = fixture.makeStore(faults: faults)
            try fixture.save("before-clear.zip", to: store, origin: .regular(siteDomain: "example.com"))
            let before = try await store.searchableDownloads()
            XCTAssertEqual(before.map(\.fileName), ["before-clear.zip"])

            faults.failWrites = true
            faults.failRemoval = true
            do {
                try await store.clear(.sites(["example.com"]))
                XCTFail("Expected clearing to report the disk failure")
            } catch {
                XCTAssertTrue(FileManager.default.fileExists(atPath: fixture.registry.path))
            }
        }

        let reopened = fixture.makeStore(faults: faults)
        do {
            _ = try await reopened.searchableDownloads()
            XCTFail("Expected search to fail while the interrupted clear cannot be completed")
        } catch {
            XCTAssertEqual((error as NSError).code, CocoaError.fileWriteNoPermission.rawValue)
        }

        faults.failRemoval = false
        let results = try await reopened.searchableDownloads()
        XCTAssertTrue(results.isEmpty)
        XCTAssertFalse(FileManager.default.fileExists(atPath: fixture.registry.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: fixture.downloads.appendingPathComponent("before-clear.zip").path))

        faults.failWrites = false
        try fixture.save("after-recovery.zip", to: reopened)
        let recovered = try await reopened.searchableDownloads()
        XCTAssertEqual(recovered.map(\.fileName), ["after-recovery.zip"])
    }

    func testClearDiscardsMetadataAfterMarkerWriteFailsAndKeepsDownloadedFiles() async throws {
        let scopes: [DownloadMetadataStore.ClearingScope] = [.all, .sites(["example.com"])]
        for scope in scopes {
            let fixture = try Fixture()
            defer { fixture.cleanUp() }
            let faults = Faults()
            do {
                let store = fixture.makeStore(faults: faults)
                try fixture.save("matching.zip", to: store, origin: .regular(siteDomain: "example.com"))
                try fixture.save("unrelated.zip", to: store, origin: .regular(siteDomain: "example.net"))
                let before = try await store.searchableDownloads()
                XCTAssertEqual(Set(before.map(\.fileName)), ["matching.zip", "unrelated.zip"])

                faults.failMarkerWrites = true
                try await store.clear(scope)
                let cleared = try await store.searchableDownloads()
                XCTAssertTrue(cleared.isEmpty)

                try fixture.save("after-clear.zip", to: store)
                let after = try await store.searchableDownloads()
                XCTAssertEqual(after.map(\.fileName), ["after-clear.zip"])
            }

            let reopened = fixture.makeStore()
            let results = try await reopened.searchableDownloads()
            XCTAssertEqual(results.map(\.fileName), ["after-clear.zip"])
            XCTAssertEqual(try Set(FileManager.default.contentsOfDirectory(atPath: fixture.downloads.path)),
                           ["matching.zip", "unrelated.zip", "after-clear.zip"])
        }
    }

    func testClearHidesMetadataForSessionWhenMarkerWriteAndRegistryRemovalFail() async throws {
        let fixture = try Fixture()
        defer { fixture.cleanUp() }
        let faults = Faults()
        let store = fixture.makeStore(faults: faults)
        try fixture.save("before-clear.zip", to: store)
        let before = try await store.searchableDownloads()
        XCTAssertEqual(before.map(\.fileName), ["before-clear.zip"])

        faults.failMarkerWrites = true
        faults.failRemoval = true
        do {
            try await store.clear(.all)
            XCTFail("Expected clearing to report the registry removal error")
        } catch {
            XCTAssertEqual((error as NSError).code, CocoaError.fileWriteNoPermission.rawValue)
        }

        let results = try await store.searchableDownloads()
        XCTAssertTrue(results.isEmpty)
    }

    func testFullClearingAllowsInFlightFileToFinishWithoutRecordingItsMetadata() async throws {
        let fixture = try Fixture()
        defer { fixture.cleanUp() }
        let store = fixture.makeStore()
        let id = UUID()
        store.receive(.downloadStarted(id: id, fileName: "started-before.zip", origin: .regular(siteDomain: "example.org"), sourceURL: fixture.defaultSource))

        try await store.clear(.all)
        try fixture.finishSave("started-before.zip", id: id, in: store,
                               outcome: .regular(sourceURL: fixture.defaultSource, siteDomain: "example.org"))
        try fixture.save("started-after.zip", to: store)

        let results = try await store.searchableDownloads()
        XCTAssertEqual(results.map(\.fileName), ["started-after.zip"])
        XCTAssertTrue(FileManager.default.fileExists(atPath: fixture.downloads.appendingPathComponent("started-before.zip").path))
    }

    func testSiteClearingOmitsMatchingInFlightDownloadsAndKeepsUnrelatedDownloadsSearchable() async throws {
        let fixture = try Fixture()
        defer { fixture.cleanUp() }
        let store = fixture.makeStore()
        let downloads = [
            (id: UUID(), name: "matching-tab.zip", site: "example.com", source: "https://cdn.example.net/file"),
            (id: UUID(), name: "matching-source.zip", site: "example.net", source: "https://cdn.example.com/file"),
            (id: UUID(), name: "matching-local-tab.zip", site: "LOCALHOST", source: "https://cdn.example.net/file"),
            (id: UUID(), name: "matching-local-source.zip", site: "example.net", source: "https://localhost:8000/file"),
            (id: UUID(), name: "unrelated.zip", site: "example.net", source: "https://cdn.example.org/file")
        ]
        for download in downloads {
            store.receive(.downloadStarted(id: download.id, fileName: download.name,
                                           origin: .regular(siteDomain: download.site), sourceURL: URL(string: download.source)))
        }

        try await store.clear(.sites(["www.example.com", "localhost"]))
        for download in downloads {
            let source = try XCTUnwrap(URL(string: download.source))
            try fixture.finishSave(download.name, id: download.id, in: store,
                                   outcome: .regular(sourceURL: source, siteDomain: download.site))
        }
        try fixture.save("started-after.zip", to: store, origin: .regular(siteDomain: "example.com"))

        let results = try await store.searchableDownloads()
        XCTAssertEqual(Set(results.map(\.fileName)), ["unrelated.zip", "started-after.zip"])
        XCTAssertEqual(try Set(FileManager.default.contentsOfDirectory(atPath: fixture.downloads.path)),
                       Set(downloads.map(\.name) + ["started-after.zip"]))
    }

    func testSiteClearingFallsBackToRemovingRegistryWhenRewriteFails() async throws {
        let fixture = try Fixture()
        defer { fixture.cleanUp() }
        let faults = Faults()
        let store = fixture.makeStore(faults: faults)
        try fixture.save("matching.zip", to: store, origin: .regular(siteDomain: "example.com"))
        try fixture.save("unrelated.zip", to: store, origin: .regular(siteDomain: "example.net"))
        let before = try await store.searchableDownloads()
        XCTAssertEqual(Set(before.map(\.fileName)), ["matching.zip", "unrelated.zip"])

        faults.failWrites = true
        try await store.clear(.sites(["example.com"]))

        let results = try await store.searchableDownloads()
        XCTAssertTrue(results.isEmpty)
        XCTAssertFalse(FileManager.default.fileExists(atPath: fixture.registry.path))
        XCTAssertEqual(try Set(FileManager.default.contentsOfDirectory(atPath: fixture.downloads.path)),
                       ["matching.zip", "unrelated.zip"])
    }

    func testSiteClearMatchesStoredOriginAndSourceAcrossHostTypes() async throws {
        let cases = [
            (site: "www.example.com", origin: "Downloads.EXAMPLE.COM", source: "https://cdn.example.com/file"),
            (site: "LOCALHOST", origin: "localhost", source: "http://localhost:8000/file"),
            (site: "intranet", origin: "INTRANET", source: "http://intranet:8000/file"),
            (site: "127.0.0.1", origin: "127.0.0.1", source: "http://127.0.0.1:8000/file"),
            (site: "[2001:db8::7]", origin: "2001:DB8::7", source: "http://[2001:db8::7]:8000/file"),
            (site: "2001:db8::7", origin: "[2001:DB8::7]", source: "http://[2001:db8::7]:8000/file")
        ]

        for testCase in cases {
            let fixture = try Fixture()
            defer { fixture.cleanUp() }
            let store = fixture.makeStore()
            try fixture.save("by-origin.zip", to: store, origin: .regular(siteDomain: testCase.origin))
            try fixture.save("by-source.zip", to: store, origin: .regular(siteDomain: "example.net"), source: testCase.source)
            try fixture.save("unrelated.zip", to: store, origin: .regular(siteDomain: "example.org"))

            let before = try await store.searchableDownloads()
            XCTAssertEqual(Set(before.map(\.fileName)), ["by-origin.zip", "by-source.zip", "unrelated.zip"], testCase.site)

            try await store.clear(.sites([testCase.site]))

            let remaining = try await store.searchableDownloads()
            XCTAssertEqual(remaining.map(\.fileName), ["unrelated.zip"], testCase.site)
        }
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

        var registry: URL { storage.appendingPathComponent("DownloadMetadata.plist") }

        func makeStore(faults: Faults) -> DownloadMetadataStore {
            DownloadMetadataStore(downloadsDirectory: downloads, isEnabled: { true }, makeStore: { createIfNeeded in
                if createIfNeeded {
                    try FileManager.default.createDirectory(at: storage, withIntermediateDirectories: true)
                } else if !FileManager.default.fileExists(atPath: registry.path) {
                    return nil
                }
                return try FailingStore(location: storage, faults: faults)
            }, removeRegistryFile: {
                if faults.failRemoval { throw CocoaError(.fileWriteNoPermission) }
                try FileManager.default.removeItem(at: registry)
            }, clearIntentURL: storage.appendingPathComponent("DownloadMetadataClearIntent"), writeClearIntent: { url in
                if faults.failMarkerWrites { throw CocoaError(.fileWriteOutOfSpace) }
                try Data().write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
            })
        }

        func save(_ name: String,
                  to store: DownloadMetadataStore,
                  origin: DownloadOrigin = .regular(siteDomain: nil),
                  source: String? = nil) throws {
            let id = UUID()
            let outcome: DownloadMetadataStore.SaveOutcome
            switch origin {
            case .fire:
                outcome = .savedWithoutMetadata
            case .regular(let siteDomain):
                outcome = .regular(sourceURL: source.flatMap { URL(string: $0) } ?? defaultSource, siteDomain: siteDomain)
            }
            store.receive(.downloadStarted(id: id, fileName: name,
                                           origin: origin, sourceURL: source.flatMap { URL(string: $0) } ?? defaultSource))
            try finishSave(name, id: id, in: store, outcome: outcome)
        }

        func finishSave(_ name: String, id: UUID, in store: DownloadMetadataStore, outcome: DownloadMetadataStore.SaveOutcome) throws {
            let temporary = root.appendingPathComponent(UUID().uuidString)
            defer { try? FileManager.default.removeItem(at: temporary) }
            try Data().write(to: temporary)
            let destination = downloads.appendingPathComponent(name)
            try? FileManager.default.removeItem(at: destination)
            try FileManager.default.moveItem(at: temporary, to: destination)
            store.receive(.downloadFinished(id: id, fileName: name, outcome: outcome))
        }

        func beginDeletion(_ name: String, in store: DownloadMetadataStore) throws -> URL {
            let directory = root.appendingPathComponent(UUID().uuidString, isDirectory: true)
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
            let staged = directory.appendingPathComponent(name)
            store.receive(.deletionStarted(directory: directory, fileNames: [name]))
            try FileManager.default.moveItem(at: downloads.appendingPathComponent(name), to: staged)
            return staged
        }

        func undo(_ staged: URL, in store: DownloadMetadataStore) throws {
            try FileManager.default.moveItem(at: staged, to: downloads.appendingPathComponent(staged.lastPathComponent))
            store.receive(.deletionFinished(directory: staged.deletingLastPathComponent(), restoredNames: [staged.lastPathComponent]))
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

    private final class Faults {
        private let writes = Flag()
        private let markerWrites = Flag()
        private let removal = Flag()

        var failWrites: Bool {
            get { !writes.isOn }
            set { writes.isOn = !newValue }
        }

        var failMarkerWrites: Bool {
            get { !markerWrites.isOn }
            set { markerWrites.isOn = !newValue }
        }

        var failRemoval: Bool {
            get { !removal.isOn }
            set { removal.isOn = !newValue }
        }
    }

    private final class FailingStore: ThrowingKeyValueStoring {
        private let store: KeyValueFileStore
        private let faults: Faults

        init(location: URL, faults: Faults) throws {
            self.faults = faults
            store = try KeyValueFileStore(location: location, name: "DownloadMetadata.plist")
        }

        func object(forKey key: String) throws -> Any? {
            try store.object(forKey: key)
        }

        func set(_ value: Any?, forKey key: String) throws {
            if faults.failWrites { throw CocoaError(.fileWriteNoPermission) }
            try store.set(value, forKey: key)
        }

        func removeObject(forKey key: String) throws {
            if faults.failWrites { throw CocoaError(.fileWriteNoPermission) }
            try store.removeObject(forKey: key)
        }
    }
}
