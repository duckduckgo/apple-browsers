//
//  PrefixListUpdaterTests.swift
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
@_spi(Testing) import Networking
@_spi(Testing) import PixelKit
import Testing
@testable import SegmentSkipPrefixList

final class PrefixListUpdaterTests {

    private typealias Fixtures = PrefixListFixtures

    private var store = PrefixListStore(directory: Fixtures.temporaryDirectory())
    private let pixelKit = PixelKitMock()
    private let base: [UInt32] = [0x0001_0002, 0x0003_0004]

    private var serverRevision: UInt32 = 0
    /// Response body per requested `revision` query value.
    private var hashPrefixResponses: [String: Data] = [:]
    private var revisionStatus = 200
    private var revisionBody: Data?
    private(set) var requests: [URL] = []

    private lazy var updater = PrefixListUpdater(service: MockAPIService { [unowned self] request in
        let url = request.url!
        requests.append(url)
        let components = URLComponents(url: url, resolvingAgainstBaseURL: false)!
        if url.lastPathComponent == "revision" {
            return .success(response(url, status: revisionStatus, body: revisionBody ?? Data(#"{"revision":\#(serverRevision)}"#.utf8)))
        }
        let revision = components.queryItems?.first { $0.name == "revision" }?.value ?? ""
        guard let body = hashPrefixResponses[revision] else { return .failure(URLError(.notConnectedToInternet)) }
        return .success(response(url, status: 200, body: body))
    }, store: store, platform: .iOS, pixelFiring: pixelKit)

    private func response(_ url: URL, status: Int, body: Data) -> APIResponseV2 {
        APIResponseV2(data: body, httpResponse: HTTPURLResponse(url: url, statusCode: status, httpVersion: nil, headerFields: nil)!)
    }

    private func hashPrefixRequests() -> [String] {
        requests.filter { $0.lastPathComponent == "hashPrefix" }.map { $0.query ?? "" }
    }

    private func fired(_ pixels: SegmentSkipPrefixListPixel...) -> [ExpectedFireCall] {
        pixels.map { ExpectedFireCall(pixel: $0, frequency: .dailyAndCount) }
    }

    @available(iOS 16, macOS 13, *)
    @Test("No list stored: downloads the full list with revision 0", .timeLimit(.minutes(1)))
    func firstDownload() async throws {
        serverRevision = 3
        hashPrefixResponses["0"] = Fixtures.fullList(base, revision: 3)

        #expect(try await updater.check() == 3)
        #expect(requests.map(\.path) == ["/api/protection/segmentSkip/v1/ios/revision", "/api/protection/segmentSkip/v1/ios/hashPrefix"])
        #expect(hashPrefixRequests() == ["revision=0&format=binary&version=1"])
        #expect(store.current?.revision == 3)
        #expect(pixelKit.actualFireCalls == fired(.updated))
    }

    @available(iOS 16, macOS 13, *)
    @Test("Server revision not newer: only /revision is called", .timeLimit(.minutes(1)))
    func upToDate() async throws {
        try store.commitFullList(Fixtures.fullList(base, revision: 3))
        serverRevision = 3

        #expect(try await updater.check() == nil)
        #expect(hashPrefixRequests().isEmpty)
        #expect(pixelKit.actualFireCalls.isEmpty)
    }

    @available(iOS 16, macOS 13, *)
    @Test("Server revision lower than the stored one: downloads the full list", .timeLimit(.minutes(1)))
    func serverStartedOver() async throws {
        try store.commitFullList(Fixtures.fullList(base, revision: 9))
        serverRevision = 2
        hashPrefixResponses["0"] = Fixtures.fullList([0x0009_0009], revision: 2)

        #expect(try await updater.check() == 2)
        #expect(hashPrefixRequests() == ["revision=0&format=binary&version=1"])
        #expect(store.current?.contains(prefix: 0x0009_0009) == true)
        #expect(store.current?.contains(prefix: 0x0001_0002) == false)
    }

    @available(iOS 16, macOS 13, *)
    @Test("Newer revision: sends the current revision and applies the diff", .timeLimit(.minutes(1)))
    func incrementalUpdate() async throws {
        try store.commitFullList(Fixtures.fullList(base, revision: 3))
        serverRevision = 4
        hashPrefixResponses["3"] = Fixtures.diff(from: base, inserts: [0x0009_0009], deletes: [], revision: 4)

        #expect(try await updater.check() == 4)
        #expect(hashPrefixRequests() == ["revision=3&format=binary&version=1"])
        #expect(store.current?.contains(prefix: 0x0009_0009) == true)
        #expect(pixelKit.actualFireCalls == fired(.updated))
    }

    @available(iOS 16, macOS 13, *)
    @Test("Server answers a revision with the full list: it replaces the stored list", .timeLimit(.minutes(1)))
    func fullReplace() async throws {
        try store.commitFullList(Fixtures.fullList(base, revision: 3))
        serverRevision = 9
        hashPrefixResponses["3"] = Fixtures.fullList([0x0009_0009], revision: 9)

        #expect(try await updater.check() == 9)
        #expect(store.current?.contains(prefix: 0x0001_0002) == false)
    }

    @available(iOS 16, macOS 13, *)
    @Test("A diff that fails to apply falls back to the full list", .timeLimit(.minutes(1)))
    func checksumFailureFallsBackToFullList() async throws {
        try store.commitFullList(Fixtures.fullList(base, revision: 3))
        serverRevision = 4
        hashPrefixResponses["3"] = Fixtures.diff(from: base, inserts: [0x0009_0009], deletes: [], revision: 4, checksum: 1)
        hashPrefixResponses["0"] = Fixtures.fullList(base + [0x0009_0009], revision: 4)

        #expect(try await updater.check() == 4)
        #expect(hashPrefixRequests() == ["revision=3&format=binary&version=1", "revision=0&format=binary&version=1"])
        #expect(store.current?.contains(prefix: 0x0009_0009) == true)
        #expect(pixelKit.actualFireCalls == fired(.validationError(reason: "checksum_mismatch"), .updated))
    }

    @available(iOS 16, macOS 13, *)
    @Test("A network error keeps the current list", .timeLimit(.minutes(1)))
    func networkError() async throws {
        try store.commitFullList(Fixtures.fullList(base, revision: 3))
        serverRevision = 4

        await #expect {
            try await self.updater.check()
        } throws: { error in
            guard case PrefixListUpdater.CheckError.network = error else { return false }
            return true
        }
        #expect(store.current?.revision == 3)
        #expect(pixelKit.actualFireCalls == fired(.fetchError))
    }

    @available(iOS 16, macOS 13, *)
    @Test("A server error status is a network error", .timeLimit(.minutes(1)))
    func serverErrorStatus() async {
        revisionStatus = 500

        await #expect {
            try await self.updater.check()
        } throws: { error in
            guard case PrefixListUpdater.CheckError.network = error else { return false }
            return true
        }
        #expect(pixelKit.actualFireCalls == fired(.fetchError))
    }

    @available(iOS 16, macOS 13, *)
    @Test("A request that fails because the check was cancelled fires no pixel", .timeLimit(.minutes(1)))
    func cancelledCheck() async {
        await Task {
            let fixture = PrefixListUpdaterTests()
            fixture.revisionStatus = 500
            withUnsafeCurrentTask { $0?.cancel() }

            await #expect(throws: PrefixListUpdater.CheckError.self) { try await fixture.updater.check() }
            #expect(fixture.pixelKit.actualFireCalls.isEmpty)
        }.value
    }

    @available(iOS 16, macOS 13, *)
    @Test("A revision response that cannot be decoded is a fetch error", .timeLimit(.minutes(1)))
    func unusableRevisionResponse() async {
        revisionBody = Data("not json".utf8)

        await #expect {
            try await self.updater.check()
        } throws: { error in
            guard case PrefixListUpdater.CheckError.network = error else { return false }
            return true
        }
        #expect(pixelKit.actualFireCalls == fired(.fetchError))
    }

    @available(iOS 16, macOS 13, *)
    @Test("A list that cannot be saved is an update error", .timeLimit(.minutes(1)))
    func persistError() async throws {
        let notADirectory = Fixtures.temporaryDirectory().appendingPathComponent("file")
        try FileManager.default.createDirectory(at: notADirectory.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data().write(to: notADirectory)
        store = PrefixListStore(directory: notADirectory)
        serverRevision = 3
        hashPrefixResponses["0"] = Fixtures.fullList(base, revision: 3)

        await #expect {
            try await self.updater.check()
        } throws: { error in
            guard case PrefixListUpdater.CheckError.persist = error else { return false }
            return true
        }
        #expect(pixelKit.actualFireCalls == fired(.updateError))
    }

    @available(iOS 16, macOS 13, *)
    @Test("An invalid full list is rejected and the current list stays", .timeLimit(.minutes(1)))
    func invalidFullList() async throws {
        try store.commitFullList(Fixtures.fullList(base, revision: 3))
        serverRevision = 4
        hashPrefixResponses["3"] = Fixtures.fullList([1], revision: 4, checksum: 0)

        await #expect {
            try await self.updater.check()
        } throws: { error in
            guard case PrefixListUpdater.CheckError.invalidData(.checksumMismatch) = error else { return false }
            return true
        }
        #expect(store.current?.revision == 3)
        #expect(hashPrefixRequests().count == 1)
        #expect(pixelKit.actualFireCalls == fired(.validationError(reason: "checksum_mismatch")))
    }

    @available(iOS 16, macOS 13, *)
    @Test("An undecodable list is a validation error with reason decode_error", .timeLimit(.minutes(1)))
    func undecodableList() async throws {
        serverRevision = 4
        hashPrefixResponses["0"] = Data("garbage".utf8)

        await #expect {
            try await self.updater.check()
        } throws: { error in
            guard case PrefixListUpdater.CheckError.invalidData = error else { return false }
            return true
        }
        #expect(pixelKit.actualFireCalls == fired(.validationError(reason: "decode_error")))
    }

    @available(iOS 16, macOS 13, *)
    @Test("An unsupported version is not retried and keeps the current list", .timeLimit(.minutes(1)))
    func unsupportedVersion() async throws {
        try store.commitFullList(Fixtures.fullList(base, revision: 3))
        serverRevision = 4
        hashPrefixResponses["3"] = Fixtures.diff(from: base, inserts: [], deletes: [], revision: 4).replacing(at: 4, with: [2])

        await #expect {
            try await self.updater.check()
        } throws: { error in
            guard let error = error as? PrefixListUpdater.CheckError, case .unsupportedVersion = error else { return false }
            return true
        }
        #expect(store.current?.revision == 3)
        #expect(hashPrefixRequests().count == 1)
        #expect(pixelKit.actualFireCalls == fired(.validationError(reason: "decode_error")))
    }

    @available(iOS 16, macOS 13, *)
    @Test("Pixel names and parameters match the pixel definitions", .timeLimit(.minutes(1)))
    func pixelNames() {
#if os(macOS)
        let suffix = "_macos"
#else
        let suffix = ""
#endif
        #expect(SegmentSkipPrefixListPixel.fetchError.name == "adBlocking_segmentSkip_prefixes_fetch_error" + suffix)
        #expect(SegmentSkipPrefixListPixel.validationError(reason: "x").name == "adBlocking_segmentSkip_prefixes_validation_error" + suffix)
        #expect(SegmentSkipPrefixListPixel.updated.name == "adBlocking_segmentSkip_prefixes_updated" + suffix)
        #expect(SegmentSkipPrefixListPixel.updateError.name == "adBlocking_segmentSkip_prefixes_update_error" + suffix)
        #expect(SegmentSkipPrefixListPixel.validationError(reason: "decode_error").parameters == ["reason": "decode_error"])
        #expect(SegmentSkipPrefixListPixel.updated.parameters == nil)
        #expect(SegmentSkipPrefixListPixel.updated.namePrefix == .none)
    }

    @available(iOS 16, macOS 13, *)
    @Test("Check errors keep their cause and a stable domain and code", .timeLimit(.minutes(1)))
    func checkErrorChain() {
        let error = PrefixListUpdater.CheckError.invalidData(.checksumMismatch)
        let nsError = error as NSError

        #expect(nsError.domain == "com.duckduckgo.segmentSkip.prefixList.check")
        #expect(nsError.code == 3)
        #expect(error.errorsChain.count == 2)
        #expect(error.underlyingError as? PrefixListError == .checksumMismatch)
    }
}
