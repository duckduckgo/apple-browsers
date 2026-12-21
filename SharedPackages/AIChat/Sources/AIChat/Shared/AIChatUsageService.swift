//
//  AIChatUsageService.swift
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
import Subscription

/// How much of their daily and weekly Duck.ai limits a subscriber has used.
public struct AIChatUsage: Equatable, Sendable {

    public struct Meter: Equatable, Sendable {
        /// The percent Duck.ai shows: 0...99, or 100 once the window blocks the user.
        public let percentUsed: Int
        public let resetsAt: Date

        public init(percentUsed: Int, resetsAt: Date) {
            self.percentUsed = percentUsed
            self.resetsAt = resetsAt
        }
    }

    public let daily: Meter?
    public let weekly: Meter?

    public init(daily: Meter?, weekly: Meter?) {
        self.daily = daily
        self.weekly = weekly
    }
}

extension AIChatUsage {

    private struct Status: Decodable {
        struct Usage: Decodable {
            let windows: Windows
        }
        /// Skips malformed elements, so one bad window (e.g. an ignored `six_hours`) can't hide the valid ones.
        struct Windows: Decodable {
            let values: [Window]
            init(from decoder: Decoder) throws {
                var container = try decoder.unkeyedContainer()
                var values: [Window] = []
                while !container.isAtEnd {
                    if let window = try? container.decode(Window.self) { values.append(window) } else { _ = try container.decode(Skip.self) }
                }
                self.values = values
            }
        }
        struct Skip: Decodable {}
        struct Window: Decodable {
            let id: String
            let percentUsed: Double?
            let resetAt: String?
            let isBlocked: Bool?
        }
        let fixedCostWindowUsage: Usage?
    }

    /// Parses the Duck.ai status response. Returns `nil` when it has neither a daily nor a weekly window.
    static func fromStatusResponse(_ data: Data) throws -> AIChatUsage? {
        let windows = try JSONDecoder().decode(Status.self, from: data).fixedCostWindowUsage?.windows.values ?? []
        func meter(_ id: String) -> Meter? {
            guard let window = windows.first(where: { $0.id == id }),
                  let percentUsed = window.percentUsed,
                  let resetsAt = window.resetAt.flatMap(parseDate) else { return nil }
            // Matches Duck.ai: never shows 100% until the window actually blocks.
            let displayed = window.isBlocked == true ? 100 : min(99, Int(min(max(percentUsed, 0), 100).rounded()))
            return Meter(percentUsed: displayed, resetsAt: resetsAt)
        }
        let usage = AIChatUsage(daily: meter("day"), weekly: meter("iso_week"))
        return usage.daily == nil && usage.weekly == nil ? nil : usage
    }

    private static func parseDate(_ string: String) -> Date? {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let date = formatter.date(from: string) { return date }
        formatter.formatOptions = [.withInternetDateTime]
        return formatter.date(from: string)
    }
}

@MainActor
public protocol AIChatUsageProviding {
    func fetchUsage() async throws -> AIChatUsage?
}

@MainActor
public final class AIChatUsageService: AIChatUsageProviding {

    public enum ServiceError: DDGError {
        case network(Error)
        case invalidResponse
        case httpError(statusCode: Int)
        case decoding(Error)

        public static let errorDomain = "com.duckduckgo.aiChat.usage"

        public var errorCode: Int {
            switch self {
            case .network: return 1
            case .invalidResponse: return 2
            case .httpError: return 3
            case .decoding: return 4
            }
        }

        public var underlyingError: Error? {
            switch self {
            case .network(let error), .decoding(let error): return error
            case .invalidResponse, .httpError: return nil
            }
        }

        public var description: String {
            switch self {
            case .network(let error): return "AIChatUsageService.ServiceError.network(\(error))"
            case .invalidResponse: return "AIChatUsageService.ServiceError.invalidResponse"
            case .httpError(let statusCode): return "AIChatUsageService.ServiceError.httpError(\(statusCode))"
            case .decoding(let error): return "AIChatUsageService.ServiceError.decoding(\(error))"
            }
        }

        public static func == (lhs: ServiceError, rhs: ServiceError) -> Bool {
            lhs.description == rhs.description
        }
    }

    private let session: URLSession
    private let requestBuilder: AIChatAPIRequestBuilder

    public nonisolated init(
        baseURL: URL = AIChatModelsService.defaultBaseURL,
        session: URLSession = .shared,
        cookieProvider: AIChatCookieProviding = WKHTTPCookieStoreProvider(),
        accessTokenProvider: (any SubscriptionTokenProvider)? = nil
    ) {
        self.session = session
        self.requestBuilder = AIChatAPIRequestBuilder(baseURL: baseURL,
                                                      cookieProvider: cookieProvider,
                                                      accessTokenProvider: accessTokenProvider)
    }

    public func fetchUsage() async throws -> AIChatUsage? {
        var request = await requestBuilder.request(path: "duckchat/v1/status")
        // Usage is per subscriber, so an anonymous request has nothing to show.
        guard request.value(forHTTPHeaderField: "Authorization") != nil else { return nil }
        request.setValue("no-store", forHTTPHeaderField: "Cache-Control")

        let data: Data, response: URLResponse
        do {
            (data, response) = try await session.data(for: request)
        } catch {
            throw ServiceError.network(error)
        }

        guard let httpResponse = response as? HTTPURLResponse else {
            throw ServiceError.invalidResponse
        }
        guard (200...299).contains(httpResponse.statusCode) else {
            throw ServiceError.httpError(statusCode: httpResponse.statusCode)
        }
        do {
            return try AIChatUsage.fromStatusResponse(data)
        } catch {
            throw ServiceError.decoding(error)
        }
    }
}
