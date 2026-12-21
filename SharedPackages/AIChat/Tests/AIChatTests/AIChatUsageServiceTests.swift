//
//  AIChatUsageServiceTests.swift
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
@testable import AIChat
@_spi(Testing) import Networking
import Subscription

@MainActor
final class AIChatUsageServiceTests: XCTestCase {

    override func tearDown() {
        MockURLProtocol.lastRequest = nil
        MockURLProtocol.requestHandler = nil
        super.tearDown()
    }

    // MARK: - Parsing

    func testWhenStatusHasDayAndWeekWindowsThenBothMetersAreParsed() throws {
        let usage = try parse("""
        {"fixedCostWindowUsage":{"windows":[
            {"id":"six_hours","percentUsed":40,"resetAt":"2026-12-21T18:00:00Z","isBlocked":false},
            {"id":"day","percentUsed":12.4,"resetAt":"2026-12-22T00:00:00.500Z","isBlocked":false},
            {"id":"iso_week","percentUsed":57.5,"resetAt":"2026-12-28T00:00:00Z","isBlocked":false,"isBypassable":true},
            {"id":"month","percentUsed":3,"resetAt":"2027-01-01T00:00:00Z","isBlocked":false}
        ]}}
        """)

        XCTAssertEqual(usage, AIChatUsage(
            daily: .init(percentUsed: 12, resetsAt: Date(timeIntervalSince1970: 1_797_897_600.5)),
            weekly: .init(percentUsed: 58, resetsAt: Date(timeIntervalSince1970: 1_798_416_000))
        ))
    }

    func testWhenWindowIsBlockedThenPercentIs100() throws {
        let usage = try parse(status(#"{"id":"day","percentUsed":80,"resetAt":"2026-12-22T00:00:00Z","isBlocked":true}"#))
        XCTAssertEqual(usage?.daily?.percentUsed, 100)
    }

    func testWhenPercentRoundsTo100WithoutBlockThenPercentIs99() throws {
        let usage = try parse(status(#"{"id":"day","percentUsed":99.6,"resetAt":"2026-12-22T00:00:00Z","isBlocked":false}"#))
        XCTAssertEqual(usage?.daily?.percentUsed, 99)
    }

    func testWhenPercentExceeds100WithoutBlockThenPercentIs99() throws {
        let usage = try parse(status(#"{"id":"day","percentUsed":140,"resetAt":"2026-12-22T00:00:00Z","isBlocked":false}"#))
        XCTAssertEqual(usage?.daily?.percentUsed, 99)
    }

    func testWhenPercentIsNegativeThenPercentIs0() throws {
        let usage = try parse(status(#"{"id":"day","percentUsed":-5,"resetAt":"2026-12-22T00:00:00Z","isBlocked":false}"#))
        XCTAssertEqual(usage?.daily?.percentUsed, 0)
    }

    func testWhenOnlyWeekWindowIsPresentThenOnlyWeeklyMeterIsParsed() throws {
        let usage = try parse(status(#"{"id":"iso_week","percentUsed":6,"resetAt":"2026-12-28T00:00:00Z","isBlocked":false}"#))
        XCTAssertNil(usage?.daily)
        XCTAssertEqual(usage?.weekly?.percentUsed, 6)
    }

    func testWhenOnlySixHoursAndMonthWindowsArePresentThenUsageIsNil() throws {
        let usage = try parse("""
        {"fixedCostWindowUsage":{"windows":[
            {"id":"six_hours","percentUsed":40,"resetAt":"2026-12-21T18:00:00Z","isBlocked":false},
            {"id":"month","percentUsed":3,"resetAt":"2027-01-01T00:00:00Z","isBlocked":false}
        ]}}
        """)
        XCTAssertNil(usage)
    }

    func testWhenStatusHasNoUsageThenUsageIsNil() throws {
        let usage = try parse(#"{"status":"0","secondaryStatus":"0","statusV2":0,"grant":null}"#)
        XCTAssertNil(usage)
    }

    func testWhenResetAtIsUnparseableThenThatWindowIsSkipped() throws {
        let usage = try parse("""
        {"fixedCostWindowUsage":{"windows":[
            {"id":"day","percentUsed":10,"resetAt":"tomorrow","isBlocked":false},
            {"id":"iso_week","percentUsed":20,"resetAt":"2026-12-28T00:00:00Z","isBlocked":false}
        ]}}
        """)
        XCTAssertNil(usage?.daily)
        XCTAssertEqual(usage?.weekly?.percentUsed, 20)
    }

    // MARK: - Service

    func testWhenFetchingUsageThenRequestsStatusWithNoStoreAndBearerToken() async throws {
        var capturedRequest: URLRequest?
        let service = makeService(statusCode: 200, body: status(#"{"id":"day","percentUsed":5,"resetAt":"2026-12-22T00:00:00Z","isBlocked":false}"#)) {
            capturedRequest = $0
        }

        let usage = try await service.fetchUsage()

        let request = try XCTUnwrap(capturedRequest)
        XCTAssertEqual(request.url?.absoluteString, "https://duck.ai/duckchat/v1/status")
        XCTAssertEqual(request.value(forHTTPHeaderField: "Cache-Control"), "no-store")
        XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer plus-token")
        XCTAssertEqual(usage?.daily?.percentUsed, 5)
    }

    func testWhenTokenIsUnavailableThenFetchUsageReturnsNilWithoutRequest() async throws {
        var requestCount = 0
        let service = makeService(statusCode: 200,
                                  body: status(#"{"id":"day","percentUsed":5,"resetAt":"2026-12-22T00:00:00Z","isBlocked":false}"#),
                                  token: .failure(URLError(.userAuthenticationRequired))) { _ in
            requestCount += 1
        }

        let usage = try await service.fetchUsage()

        XCTAssertNil(usage)
        XCTAssertEqual(requestCount, 0)
    }

    func testWhenStatusRespondsWithErrorThenFetchUsageThrows() async {
        let service = makeService(statusCode: 500, body: "")

        do {
            _ = try await service.fetchUsage()
            XCTFail("Expected an error")
        } catch AIChatUsageService.ServiceError.httpError(let statusCode) {
            XCTAssertEqual(statusCode, 500)
        } catch {
            XCTFail("Unexpected error \(error)")
        }
    }

    func testWhenStatusBodyIsMalformedThenFetchUsageThrowsDecodingErrorWithUnderlyingError() async {
        let service = makeService(statusCode: 200, body: "not json")

        do {
            _ = try await service.fetchUsage()
            XCTFail("Expected an error")
        } catch let error as AIChatUsageService.ServiceError {
            XCTAssertEqual(error.errorCode, 4)
            XCTAssertTrue(error.underlyingError is DecodingError)
        } catch {
            XCTFail("Unexpected error \(error)")
        }
    }

    func testServiceErrorsKeepStableDomainAndCodes() {
        let underlying = URLError(.notConnectedToInternet)
        XCTAssertEqual(AIChatUsageService.ServiceError.errorDomain, "com.duckduckgo.aiChat.usage")
        XCTAssertEqual(AIChatUsageService.ServiceError.network(underlying).errorCode, 1)
        XCTAssertEqual(AIChatUsageService.ServiceError.invalidResponse.errorCode, 2)
        XCTAssertEqual(AIChatUsageService.ServiceError.httpError(statusCode: 500).errorCode, 3)
        XCTAssertEqual((AIChatUsageService.ServiceError.network(underlying).underlyingError as? URLError)?.code, .notConnectedToInternet)
        XCTAssertNil(AIChatUsageService.ServiceError.httpError(statusCode: 500).underlyingError)
    }

    func testMalformedWindowDoesNotHideValidOnes() throws {
        let usage = try parse(status(#"{"id":"six_hours","percentUsed":"x"},{"percentUsed":1},"# + dayWindow))
        XCTAssertEqual(usage?.daily?.percentUsed, 40)
    }

    // MARK: - Helpers

    private let dayWindow = #"{"id":"day","percentUsed":40,"resetAt":"2026-12-22T00:00:00Z"}"#


    private func parse(_ json: String) throws -> AIChatUsage? {
        try AIChatUsage.fromStatusResponse(Data(json.utf8))
    }

    private func status(_ window: String) -> String {
        #"{"fixedCostWindowUsage":{"windows":["# + window + "]}}"
    }

    private func makeService(statusCode: Int,
                             body: String,
                             token: Result<String, Error> = .success("plus-token"),
                             onRequest: @escaping (URLRequest) -> Void = { _ in }) -> AIChatUsageService {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [MockURLProtocol.self]
        MockURLProtocol.requestHandler = { request in
            onRequest(request)
            let response = HTTPURLResponse(url: request.url!, statusCode: statusCode, httpVersion: nil, headerFields: nil)!
            return (response, Data(body.utf8))
        }
        return AIChatUsageService(session: URLSession(configuration: configuration),
                                  cookieProvider: NoCookies(),
                                  accessTokenProvider: StaticTokenProvider(token: token))
    }
}

@MainActor
private struct NoCookies: AIChatCookieProviding {
    func cookies(for url: URL) async -> [HTTPCookie] { [] }
}

private struct StaticTokenProvider: SubscriptionTokenProvider {
    let token: Result<String, Error>
    func getAccessToken() async throws -> String { try token.get() }
}
