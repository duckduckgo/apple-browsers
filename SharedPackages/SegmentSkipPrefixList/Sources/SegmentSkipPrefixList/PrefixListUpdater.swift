//
//  PrefixListUpdater.swift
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

import DDGError
import Foundation
import Networking
import os.log
import PixelKit

/// One update check: GET /revision, then GET /hashPrefix only when the server revision differs from the stored one.
struct PrefixListUpdater {

    enum CheckError: DDGError {
        case network(Error)
        /// The server sent a format version this client cannot read. Not retried before the next scheduled check.
        case unsupportedVersion
        case invalidData(PrefixListError)
        case persist(Error)

        static let errorDomain = "com.duckduckgo.segmentSkip.prefixList.check"

        var errorCode: Int {
            switch self {
            case .network: return 1
            case .unsupportedVersion: return 2
            case .invalidData: return 3
            case .persist: return 4
            }
        }

        var underlyingError: Error? {
            switch self {
            case .network(let error), .persist(let error): return error
            case .invalidData(let error): return error
            case .unsupportedVersion: return nil
            }
        }

        var description: String {
            switch self {
            case .network(let error): return "CheckError.network(\(error))"
            case .unsupportedVersion: return "CheckError.unsupportedVersion"
            case .invalidData(let error): return "CheckError.invalidData(\(error))"
            case .persist(let error): return "CheckError.persist(\(error))"
            }
        }

        static func == (lhs: CheckError, rhs: CheckError) -> Bool {
            lhs.description == rhs.description
        }
    }

    enum Platform: String {
        case iOS = "ios"
        case macOS = "macos"

        static var current: Platform {
#if os(iOS)
            .iOS
#else
            .macOS
#endif
        }
    }

    static let baseURL = URL(string: "https://protection.duckduckgo.com/api/protection/segmentSkip/v1/")!

    let service: APIService
    let store: PrefixListStore
    var platform: Platform = .current
    var pixelFiring: PixelFiring?

    /// - Returns: the revision committed by this check, or `nil` when the stored list was already current.
    @discardableResult
    func check() async throws -> UInt32? {
        let localRevision = store.current?.revision ?? 0
        let serverRevision = try await fetchRevision()
        guard serverRevision != localRevision else {
            Logger.segmentSkipPrefixList.debug("list up to date at revision \(localRevision)")
            return nil
        }

        // A lower server revision means the server started over: take its full list.
        let data = try await fetchHashPrefixes(since: serverRevision > localRevision ? localRevision : 0)
        do {
            try commit(data)
        } catch CheckError.invalidData where (try? PrefixListHeader(validating: data))?.kind == .diff {
            Logger.segmentSkipPrefixList.error("diff rejected, downloading the full list")
            try commit(try await fetchHashPrefixes(since: 0))
        }

        let revision = store.current?.revision ?? 0
        fire(.updated)
        Logger.segmentSkipPrefixList.info("list updated from revision \(localRevision) to \(revision)")
        return revision
    }

    /// Validates and stores a downloaded full list or diff, mapping failures to `CheckError` and firing their pixels.
    private func commit(_ data: Data) throws {
        do {
            if try PrefixListHeader(validating: data).kind == .diff {
                try store.commitDiff(PrefixListDiff(data: data))
            } else {
                try store.commitFullList(data)
            }
        } catch PrefixListError.unsupportedVersion(let version) {
            Logger.segmentSkipPrefixList.error("unsupported list version \(version)")
            fire(.validationError(reason: PrefixListError.unsupportedVersion(version).pixelReason))
            throw CheckError.unsupportedVersion
        } catch let error as PrefixListError {
            Logger.segmentSkipPrefixList.error("list rejected: \(String(describing: error), privacy: .public)")
            fire(.validationError(reason: error.pixelReason))
            throw CheckError.invalidData(error)
        } catch PrefixListStore.StoreError.persist(let error) {
            Logger.segmentSkipPrefixList.error("list could not be saved: \(String(describing: error), privacy: .public)")
            fire(.updateError)
            throw CheckError.persist(error)
        }
    }

    // MARK: - Network

    private struct RevisionResponse: Decodable {
        let revision: UInt32
    }

    private func fetchRevision() async throws -> UInt32 {
        let data = try await fetch(path: "revision", queryItems: [])
        do {
            return try JSONDecoder().decode(RevisionResponse.self, from: data).revision
        } catch {
            throw fetchFailed(error)
        }
    }

    private func fetchHashPrefixes(since revision: UInt32) async throws -> Data {
        try await fetch(path: "hashPrefix", queryItems: [
            ("revision", String(revision)),
            ("format", "binary"),
            ("version", String(PrefixListHeader.supportedVersion))
        ])
    }

    private func fetch(path: String, queryItems: QueryItems) async throws -> Data {
        let url = Self.baseURL.appendingPathComponent(platform.rawValue).appendingPathComponent(path)
        guard let request = APIRequestV2(url: url, queryItems: queryItems, timeoutInterval: 60, cachePolicy: .reloadIgnoringLocalCacheData) else {
            throw fetchFailed(APIRequestV2Error.invalidURL)
        }
        do {
            let response = try await service.fetch(request: request)
            guard !response.httpResponse.httpStatus.isFailure else {
                throw APIRequestV2Error.invalidStatusCode(response.httpResponse.statusCode)
            }
            guard let data = response.data else { throw APIRequestV2Error.emptyResponseBody }
            return data
        } catch {
            throw fetchFailed(error)
        }
    }

    private func fetchFailed(_ error: Error) -> CheckError {
        Logger.segmentSkipPrefixList.error("fetch failed: \(String(describing: error), privacy: .public)")
        // A check cancelled mid-request is not a fetch failure.
        if !Task.isCancelled {
            fire(.fetchError)
        }
        return .network(error)
    }

    private func fire(_ pixel: SegmentSkipPrefixListPixel) {
        pixelFiring?.fire(pixel, frequency: .dailyAndCount)
    }
}
