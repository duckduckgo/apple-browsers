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
import Testing
@testable import SegmentSkipPrefixList

final class PrefixListUpdaterTests {

    private typealias Fixtures = PrefixListFixtures

    private let store = PrefixListStore(directory: Fixtures.temporaryDirectory())
    private let base: [UInt32] = [0x0001_0002, 0x0003_0004]

    private var serverRevision: UInt32 = 0
    /// Response body per requested `revision` query value.
    private var hashPrefixResponses: [String: Data] = [:]
    private var revisionStatus = 200
    private(set) var requests: [URL] = []

    private lazy var updater = PrefixListUpdater(service: MockAPIService { [unowned self] request in
        let url = request.url!
        requests.append(url)
        let components = URLComponents(url: url, resolvingAgainstBaseURL: false)!
        if url.lastPathComponent == "revision" {
            return .success(response(url, status: revisionStatus, body: Data(#"{"revision":\#(serverRevision)}"#.utf8)))
        }
        let revision = components.queryItems?.first { $0.name == "revision" }?.value ?? ""
        guard let body = hashPrefixResponses[revision] else { return .failure(URLError(.notConnectedToInternet)) }
        return .success(response(url, status: 200, body: body))
    }, store: store, platform: .iOS)

    private func response(_ url: URL, status: Int, body: Data) -> APIResponseV2 {
        APIResponseV2(data: body, httpResponse: HTTPURLResponse(url: url, statusCode: status, httpVersion: nil, headerFields: nil)!)
    }

    private func hashPrefixRequests() -> [String] {
        requests.filter { $0.lastPathComponent == "hashPrefix" }.map { $0.query ?? "" }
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
    }

    @available(iOS 16, macOS 13, *)
    @Test("Server revision not newer: only /revision is called", .timeLimit(.minutes(1)))
    func upToDate() async throws {
        try store.commitFullList(Fixtures.fullList(base, revision: 3))
        serverRevision = 3

        #expect(try await updater.check() == nil)
        #expect(hashPrefixRequests().isEmpty)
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
