//
//  PageContextUserScript.swift
//
//  Copyright © 2025 DuckDuckGo. All rights reserved.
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

import AIChat
import Combine
import Common
import ConcurrencyExtensions
import Foundation
import FoundationExtensions
import OSLog
import UserScript
import WebKit

struct PageContextCollectionPayload: Codable {
    let serializedPageData: String?
    /// Set (with no `serializedPageData`) when collection threw in the page.
    let error: String?
}

/// With `pageContextError` set, `pageContext` is nil and Duck.ai shows its "No page content available" error.
struct PageContextResponse: Codable, Equatable {
    typealias PageContextError = AIChatPageContextError

    let pageContext: AIChatPageContextData?
    var pageContextError: PageContextError?

    static let unavailable = PageContextResponse(pageContext: nil, pageContextError: .unavailable)

    private enum CodingKeys: String, CodingKey {
        case pageContext, pageContextError
    }

    /// Duck.ai's error shape carries an explicit `"pageContext": null`; without an error the key is omitted as before.
    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        if let pageContextError {
            try container.encode(pageContext, forKey: .pageContext)
            try container.encode(pageContextError, forKey: .pageContextError)
        } else {
            try container.encodeIfPresent(pageContext, forKey: .pageContext)
        }
    }
}

extension AIChatPageContextError {
    /// The error for a read the user asked for that returned `context`; nil when it delivered the page
    /// or the page is deliberately not attachable (local file, blocklisted).
    static func failedRead(of context: AIChatPageContextData?) -> AIChatPageContextError? {
        guard let context else { return .unavailable }
        return context.hasAttachedPage || context.attachable == false ? nil : .unavailable
    }
}

struct SelectionContextResponse: Codable {
    let selections: [AIChatSelectionContextData]
}

final class PageContextUserScript: NSObject, Subfeature {
    public let collectionResultPublisher: AnyPublisher<PageContextCollectionResult, Never>
    static public let featureName: String = "pageContext"
    public var featureName: String {
        Self.featureName
    }
    weak var broker: UserScriptMessageBroker?
    weak var webView: WKWebView?
    let messageOriginPolicy: MessageOriginPolicy = .all
    /// Page context describes the tab's document, so an iframe must not be able to supply it.
    let messageFramePolicy: MessageFramePolicy = .mainFrame

    private let collectionResultSubject = PassthroughSubject<PageContextCollectionResult, Never>()
    private var cancellables: Set<AnyCancellable> = []

    public func with(broker: UserScriptMessageBroker) {
        self.broker = broker
    }

    enum MessageName: String {
        case collect
        case collectionResult
    }

    override init() {
        collectionResultPublisher = collectionResultSubject.eraseToAnyPublisher()
    }

    /// Requests collecting page context (fire-and-forget, result via collectionResultPublisher)
    func collect() {
        guard let webView else {
            return
        }
        broker?.push(method: MessageName.collect.rawValue, params: nil, for: self, into: webView)
    }

    /// Requests page context collection and awaits the result with a timeout.
    ///
    /// Used by the tab picker to extract content from a specific tab. The page context
    /// collection is fire-and-forget (`collect()`), with results arriving asynchronously
    /// via `collectionResultSubject`. This method bridges that Combine publisher into
    /// structured concurrency by racing two tasks:
    ///
    /// 1. An `AsyncStream` that wraps the Combine publisher and completes on the first value
    /// 2. A sleep task that returns `nil` after the timeout
    ///
    /// Whichever finishes first wins — `group.next()` returns the first result,
    /// then `cancelAll()` cancels the loser. No shared mutable state is needed.
    ///
    /// - Parameter timeout: Maximum time in seconds to wait for the page script to respond. Defaults to 5 seconds.
    /// - Returns: The collection result, or `nil` if the timeout expires first.
    @MainActor
    func collectResultAndWait(timeout: TimeInterval = 5) async -> PageContextCollectionResult? {
        collect()

        // Bridge the Combine subject into an AsyncStream so we can use it in a task group.
        // Takes only the first value, then finishes. Cancellation tears down the subscription.
        let stream = AsyncStream<PageContextCollectionResult> { continuation in
            var cancellable: AnyCancellable?
            cancellable = collectionResultSubject
                .first()
                .sink { result in
                    continuation.yield(result)
                    continuation.finish()
                    cancellable?.cancel()
                }
            continuation.onTermination = { _ in
                cancellable?.cancel()
            }
        }

        // Race the collection result against the timeout.
        // The first task to complete provides the return value; the other is cancelled.
        return await withTaskGroup(of: PageContextCollectionResult?.self) { group in
            group.addTask {
                for await result in stream { return result }
                return nil
            }
            group.addTask {
                try? await Task.sleep(interval: timeout)
                return nil
            }
            let result = await group.next()
            group.cancelAll()
            return result ?? nil
        }
    }

    /// `collectResultAndWait` with a failed collection and a timeout both reported as `nil`.
    @MainActor
    func collectAndWait(timeout: TimeInterval = 5) async -> AIChatPageContextData? {
        await collectResultAndWait(timeout: timeout)?.pageContext
    }

    func handler(forMethodNamed methodName: String) -> Subfeature.Handler? {
        switch MessageName(rawValue: methodName) {
        case .collectionResult:
            return { [weak self] in await self?.collectionResult(params: $0, message: $1) }
        default:
            return nil
        }
    }

    /// Receives collected page context. Every reply must publish a result, including failures —
    /// otherwise the caller's pending collection is only cleared by its timeout.
    private func collectionResult(params: Any, message: UserScriptMessage) async -> Encodable? {
        guard let payload: PageContextCollectionPayload = DecodableHelper.decode(from: params) else {
            collectionResultSubject.send(.decodeFailed)
            return nil
        }

        guard let jsonString = payload.serializedPageData,
              let jsonData = jsonString.data(using: .utf8) else {
            Logger.aiChat.debug("[PageContextUserScript] collectionResult - script error: \(payload.error ?? "unknown")")
            collectionResultSubject.send(.scriptError)
            return nil
        }

        guard let pageContextData: AIChatPageContextData = DecodableHelper.decode(jsonData: jsonData) else {
            collectionResultSubject.send(.decodeFailed)
            return nil
        }

        collectionResultSubject.send(.collected(pageContextData))

        return nil
    }
}
