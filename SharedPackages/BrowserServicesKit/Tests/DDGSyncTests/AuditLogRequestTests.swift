//
//  AuditLogRequestTests.swift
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
import Common
@testable import Networking
@testable import DDGSync

final class AuditLogRequestTests: XCTestCase {
    private var recordedEvents: [SyncAuditLogReadEvent] = []

    private func eventMapping() -> EventMapping<SyncAuditLogReadEvent> {
        EventMapping { [weak self] event, _, _, complete in
            self?.recordedEvents.append(event)
            complete(nil)
        }
    }

    func testErrorBodyIsReadAndRequestRetainsAuthenticationAndCursor() async throws {
        let endpoints = Endpoints(baseURL: URL(string: "https://example.com")!)
        let body = Data(#"{"error":"invalid_cursor"}"#.utf8)
        let response = HTTPURLResponse(url: endpoints.auditLog, statusCode: 400, httpVersion: nil, headerFields: nil)!
        let api = RemoteAPIRequestCreatingMock()
        api.request = HTTPRequestingMock(result: HTTPResult(data: body, response: response))
        let manager = AccountManager(endpoints: endpoints, api: api,
                                     crypter: CryptingMock(),
                                     auditLogEvents: eventMapping(),
                                     isScopedAccessCredentialsEnabled: { true })

        await assertThrowsError(AuditLogError.invalidCursor) {
            _ = try await manager.fetchAuditLog(for: .mock, cursor: .after("cursor +/=?"), limit: 100)
        }

        XCTAssertEqual(recordedEvents, [.fetchError(statusCode: 400)])
        let args = try XCTUnwrap(api.createRequestCallArgs.last)
        XCTAssertEqual(args.requirements, [.allowHTTPNotModified, .allowHTTPErrorResponse])
        let createdRequest = RemoteAPIRequestCreator().createRequest(url: args.url, method: args.method,
                                                                     headers: args.headers, parameters: args.parameters,
                                                                     body: args.body, contentType: args.contentType,
                                                                     requirements: args.requirements)
        let request = try XCTUnwrap(createdRequest as? APIRequest).request
        XCTAssertEqual(request.httpMethod, "GET")
        XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer token")
        XCTAssertEqual(request.value(forHTTPHeaderField: "User-Agent"), APIRequest.Headers.userAgent ?? "")
        XCTAssertNotNil(request.value(forHTTPHeaderField: "Accept-Encoding"))
        XCTAssertNotNil(request.value(forHTTPHeaderField: "Accept-Language"))
        let query = try XCTUnwrap(URLComponents(url: XCTUnwrap(request.url), resolvingAgainstBaseURL: false)?.queryItems)
        XCTAssertEqual(Dictionary(uniqueKeysWithValues: query.map { ($0.name, $0.value ?? "") }),
                       ["after": "cursor +/=?", "limit": "100"])
    }

    func testRateLimitResponseWithEmptyBodyRemainsAStatusError() async {
        let endpoints = Endpoints(baseURL: URL(string: "https://example.com")!)
        let response = HTTPURLResponse(url: endpoints.auditLog, statusCode: 418, httpVersion: nil, headerFields: nil)!
        let api = RemoteAPIRequestCreatingMock()
        api.request = HTTPRequestingMock(result: HTTPResult(data: Data(), response: response))
        let manager = AccountManager(endpoints: endpoints, api: api,
                                     crypter: CryptingMock(),
                                     auditLogEvents: eventMapping(),
                                     isScopedAccessCredentialsEnabled: { true })

        await assertThrowsError(SyncError.unexpectedStatusCode(418)) {
            _ = try await manager.fetchAuditLog(for: .mock, cursor: nil)
        }
        XCTAssertEqual(recordedEvents, [.fetchError(statusCode: 418)])
    }

    func testWrappedAuditLogRequestTimeoutOmitsHTTPStatusAndCancellationIsSilent() async {
        let request = HTTPRequestingMock()
        let api = RemoteAPIRequestCreatingMock()
        api.request = request
        let manager = AccountManager(endpoints: Endpoints(baseURL: URL(string: "https://example.com")!),
                                     api: api,
                                     crypter: CryptingMock(),
                                     auditLogEvents: eventMapping(),
                                     isScopedAccessCredentialsEnabled: { true })

        for code in [URLError.timedOut, .cancelled] {
            recordedEvents.removeAll()
            request.error = APIRequest.Error.urlSession(URLError(code))

            do {
                _ = try await manager.fetchAuditLog(for: .mock, cursor: nil)
                XCTFail("Expected the audit log request to fail")
            } catch APIRequest.Error.urlSession(let error) {
                XCTAssertEqual((error as? URLError)?.code, code)
            } catch {
                XCTFail("Unexpected error: \(error)")
            }

            XCTAssertEqual(recordedEvents, code == .cancelled ? [] : [.fetchError(statusCode: nil)])
        }
    }

    func testUnsupportedVersionWithStringPayloadIsSkippedAndRecordsUnknownVersion() async throws {
        let endpoints = Endpoints(baseURL: URL(string: "https://example.com")!)
        let body = Data(#"{"audit_log":{"entries":[{"id":"future","version":"2","payload":"encrypted-payload"}],"after":"cursor"}}"#.utf8)
        let response = HTTPURLResponse(url: endpoints.auditLog, statusCode: 200, httpVersion: nil, headerFields: nil)!
        let api = RemoteAPIRequestCreatingMock()
        api.request = HTTPRequestingMock(result: HTTPResult(data: body, response: response))
        let manager = AccountManager(endpoints: endpoints, api: api,
                                     crypter: CryptingMock(),
                                     auditLogEvents: eventMapping(),
                                     isScopedAccessCredentialsEnabled: { true })

        let page = try await manager.fetchAuditLog(for: .mock, cursor: nil)

        guard case .unsupportedVersion("future", "2") = page.entries.first else {
            return XCTFail("Expected unsupported version")
        }
        var processor = AuditLogEventProcessor()
        XCTAssertTrue(processor.process(page.entries).isEmpty)
        XCTAssertEqual(page.after, "cursor")
        XCTAssertEqual(recordedEvents, [.unknownVersion])
    }

    func testMissingKeyReportsOnlyUndecryptable() async {
        let manager = makeManagerForPage(keyError: AccountInfoKeyManagerError.missingProtectedKey)

        await assertThrowsError(AccountInfoKeyManagerError.missingProtectedKey) {
            _ = try await manager.fetchAuditLog(for: .mock, cursor: nil)
        }

        XCTAssertEqual(recordedEvents, [.undecryptable(.keyNotFound)])
    }

    func testKeyRequestHTTPFailureKeepsItsStatus() async {
        let manager = makeManagerForPage(keyError: SyncError.unexpectedStatusCode(503))

        await assertThrowsError(SyncError.unexpectedStatusCode(503)) {
            _ = try await manager.fetchAuditLog(for: .mock, cursor: nil)
        }

        XCTAssertEqual(recordedEvents, [.fetchError(statusCode: 503)])
    }

    func testWrappedKeyRequestTimeoutOmitsHTTPStatusAndCancellationIsSilent() async {
        for code in [URLError.timedOut, .cancelled] {
            recordedEvents.removeAll()
            let manager = makeManagerForPage(keyError: APIRequest.Error.urlSession(URLError(code)))

            do {
                _ = try await manager.fetchAuditLog(for: .mock, cursor: nil)
                XCTFail("Expected the key request to fail")
            } catch APIRequest.Error.urlSession(let error) {
                XCTAssertEqual((error as? URLError)?.code, code)
            } catch {
                XCTFail("Unexpected error: \(error)")
            }

            XCTAssertEqual(recordedEvents, code == .cancelled ? [] : [.fetchError(statusCode: nil)])
        }
    }

    func testMalformedResponseDoesNotRecordFetchError() async {
        let manager = makeManagerForPage(body: Data("invalid JSON".utf8))

        await assertThrowsError(AuditLogError.responseDecodingFailed) {
            _ = try await manager.fetchAuditLog(for: .mock, cursor: nil)
        }

        XCTAssertTrue(recordedEvents.isEmpty)
    }

    private func makeManagerForPage(
        body: Data = Data(#"{"audit_log":{"entries":[{"id":"e","version":"1","payload":"encrypted-payload"}],"after":"c"}}"#.utf8),
        keyError: Error? = nil
    ) -> AccountManager {
        let endpoints = Endpoints(baseURL: URL(string: "https://example.com")!)
        let response = HTTPURLResponse(url: endpoints.auditLog, statusCode: 200, httpVersion: nil, headerFields: nil)!
        let api = RemoteAPIRequestCreatingMock()
        api.request = HTTPRequestingMock(result: HTTPResult(data: body, response: response))
        let keyManager = AccountInfoKeyManagingMock()
        keyManager.loadKeyError = keyError
        return AccountManager(endpoints: endpoints, api: api,
                              crypter: CryptingMock(), accountInfoKeys: keyManager,
                              auditLogEvents: eventMapping(), isScopedAccessCredentialsEnabled: { true })
    }

    func testOtherSyncRequestsDoNotOptIntoHTTPErrorResponses() throws {
        let api = RemoteAPIRequestCreatingMock()
        _ = api.createAuthenticatedGetRequest(url: URL(string: "https://example.com/sync/devices")!, authToken: "token")

        XCTAssertEqual(try XCTUnwrap(api.createRequestCallArgs.last).requirements, [.allowHTTPNotModified])
    }
}
