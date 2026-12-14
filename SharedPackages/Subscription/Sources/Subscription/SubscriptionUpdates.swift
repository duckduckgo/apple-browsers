//
//  SubscriptionUpdates.swift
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
import Networking

/// What changed in the subscription state.
public enum SubscriptionEvent: Equatable, Sendable {
    /// The state when the stream started. Always the first update of a stream.
    case current
    /// The user signed in or out. The update's `isAuthenticated` is the new value.
    case authenticationChanged
    /// The entitlements changed. The update's `entitlements` are the new value.
    /// - Parameter userInitiated: Whether a user action, such as signing out, caused the change.
    case entitlementsChanged(userInitiated: Bool)
    /// The cached subscription changed.
    /// - Parameter subscription: The new subscription, or nil when the cached one was removed.
    case subscriptionChanged(DuckDuckGoSubscription?)
    /// The user completed a purchase or a plan change, and the subscription is active with entitlements.
    /// - Parameter isFreeTrial: Whether the purchase started a free trial, or nil when unknown, as for a plan change.
    case purchased(isFreeTrial: Bool?)
    /// A purchase started or finished waiting for activation. The update's `isActivationPending` is the new value.
    case activationPendingChanged
}

/// A change in the subscription state, with the state after it.
public struct SubscriptionUpdate: Equatable, Sendable {
    /// What changed.
    public let event: SubscriptionEvent
    /// Whether the user is signed in after the change.
    public let isAuthenticated: Bool
    /// The user's entitlements after the change.
    public let entitlements: [SubscriptionEntitlement]
    /// Whether a completed purchase is still waiting for its subscription and entitlements to be confirmed, after the change.
    public let isActivationPending: Bool

    /// Creates an update.
    /// - Parameters:
    ///   - event: What changed.
    ///   - isAuthenticated: Whether the user is signed in after the change.
    ///   - entitlements: The user's entitlements after the change.
    ///   - isActivationPending: Whether a completed purchase is still waiting for activation after the change.
    public init(event: SubscriptionEvent, isAuthenticated: Bool, entitlements: [SubscriptionEntitlement], isActivationPending: Bool = false) {
        self.event = event
        self.isAuthenticated = isAuthenticated
        self.entitlements = entitlements
        self.isActivationPending = isActivationPending
    }
}

extension SubscriptionStatusProviding {

    /// Calls `handler` on the main actor with each subscription update, in the order the state changed.
    /// - Parameters:
    ///   - includingCurrent: Whether `handler` also receives the `.current` update the stream starts with.
    ///   - handler: Called with each update.
    /// - Returns: Cancel or release it to stop observing.
    public func observeSubscriptionUpdates(includingCurrent: Bool = false,
                                           _ handler: @escaping @MainActor (SubscriptionUpdate) -> Void) -> AnyCancellable {
        let updates = subscriptionUpdates()
        let task = Task { @MainActor in
            for await update in updates {
                guard !Task.isCancelled else { return }
                guard includingCurrent || update.event != .current else { continue }
                handler(update)
            }
        }
        return AnyCancellable { task.cancel() }
    }

    /// Publishes each subscription update on the main actor, in the order the state changed. Each subscriber gets its own stream,
    /// opened when it first requests values.
    /// - Parameter includingCurrent: Whether to also publish the `.current` update the stream starts with.
    /// - Returns: The publisher. It never completes.
    public func subscriptionUpdatesPublisher(includingCurrent: Bool = false) -> AnyPublisher<SubscriptionUpdate, Never> {
        Deferred {
            let subject = PassthroughSubject<SubscriptionUpdate, Never>()
            var observation: AnyCancellable?
            return subject.handleEvents(receiveCancel: {
                observation?.cancel()
            }, receiveRequest: { _ in
                guard observation == nil else { return }
                observation = self.observeSubscriptionUpdates(includingCurrent: includingCurrent) { subject.send($0) }
            })
        }
        .eraseToAnyPublisher()
    }
}

/// Delivers subscription updates to every open stream, in the order the state changed.
final class SubscriptionUpdateBroadcaster: @unchecked Sendable {

    /// Reads the current state. Called under the broadcaster's lock.
    typealias StateReader = () -> (isAuthenticated: Bool, entitlements: [SubscriptionEntitlement], isActivationPending: Bool)

    private let lock = NSLock()
    private let readState: StateReader
    private var continuations: [UUID: AsyncStream<SubscriptionUpdate>.Continuation] = [:]

    /// Creates a broadcaster.
    /// - Parameter readState: Reads the current state.
    init(readState: @escaping StateReader) {
        self.readState = readState
    }

    /// Opens a stream that starts with the current state, then delivers every change.
    /// - Returns: The stream. It ends when the caller stops iterating it.
    func updates() -> AsyncStream<SubscriptionUpdate> {
        let id = UUID()
        let (stream, continuation) = AsyncStream<SubscriptionUpdate>.makeStream(bufferingPolicy: .unbounded)
        continuation.onTermination = { [weak self] _ in
            self?.removeContinuation(id)
        }
        lock.lock()
        defer { lock.unlock() }
        continuations[id] = continuation
        continuation.yield(makeUpdate(.current))
        return stream
    }

    /// Changes the state and delivers the events with the new state, as one step that no other change can interleave with.
    /// - Parameter change: Changes the state. Returns the events to deliver, in order, or none when nothing changed.
    func update(_ change: () -> [SubscriptionEvent]) {
        lock.lock()
        defer { lock.unlock() }
        for event in change() {
            let update = makeUpdate(event)
            for continuation in continuations.values {
                continuation.yield(update)
            }
        }
    }

    /// Delivers `update` as it is, without reading the state.
    /// - Parameter update: The update to deliver.
    func deliver(_ update: SubscriptionUpdate) {
        lock.lock()
        defer { lock.unlock() }
        for continuation in continuations.values {
            continuation.yield(update)
        }
    }

    private func makeUpdate(_ event: SubscriptionEvent) -> SubscriptionUpdate {
        let state = readState()
        return SubscriptionUpdate(event: event,
                                  isAuthenticated: state.isAuthenticated,
                                  entitlements: state.entitlements,
                                  isActivationPending: state.isActivationPending)
    }

    private func removeContinuation(_ id: UUID) {
        lock.lock()
        defer { lock.unlock() }
        continuations[id] = nil
    }
}
