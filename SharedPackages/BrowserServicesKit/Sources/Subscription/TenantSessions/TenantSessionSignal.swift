//
//  TenantSessionSignal.swift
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

/// A cross-process wake-up between the main app and the tenant processes.
///
/// Signals carry no payload. Receivers re-read the shared state to find out what changed.
public enum TenantSessionSignal: String {
    /// The main app changed the account, the mode or a tenant inbox.
    case authorityChanged = "com.duckduckgo.subscription.tenantSessions.authorityChanged"
    /// A tenant needs a token container from the main app.
    case tenantNeedsSession = "com.duckduckgo.subscription.tenantSessions.needsSession"
}

/// Posts and observes `TenantSessionSignal`s across processes.
public protocol TenantSessionSignaling {
    /// Posts a signal to every process that observes it, including the posting process.
    func post(_ signal: TenantSessionSignal)

    /// Observes a signal.
    /// - Parameters:
    ///   - signal: The signal to observe.
    ///   - handler: Called each time the signal arrives, on an arbitrary queue.
    /// - Returns: A cancellable that stops the observation when cancelled or deallocated.
    func observe(_ signal: TenantSessionSignal, handler: @escaping @Sendable () -> Void) -> AnyCancellable
}

/// `TenantSessionSignaling` on the Darwin notification center.
public final class DarwinTenantSessionSignaling: TenantSessionSignaling, Sendable {

    public init() {}

    public func post(_ signal: TenantSessionSignal) {
        CFNotificationCenterPostNotification(CFNotificationCenterGetDarwinNotifyCenter(),
                                             CFNotificationName(rawValue: signal.rawValue as CFString),
                                             nil, nil, true)
    }

    public func observe(_ signal: TenantSessionSignal, handler: @escaping @Sendable () -> Void) -> AnyCancellable {
        let token = DarwinObserverRegistry.shared.add(name: signal.rawValue, handler: handler)
        return AnyCancellable {
            DarwinObserverRegistry.shared.remove(name: signal.rawValue, token: token)
        }
    }
}

/// Darwin notification callbacks are C functions that cannot capture context, so handlers are
/// kept here by notification name and the callback dispatches into them.
private final class DarwinObserverRegistry {

    static let shared = DarwinObserverRegistry()

    private let lock = NSLock()
    private var handlers: [String: [UUID: @Sendable () -> Void]] = [:]

    private var observer: UnsafeRawPointer {
        UnsafeRawPointer(Unmanaged.passUnretained(self).toOpaque())
    }

    func add(name: String, handler: @escaping @Sendable () -> Void) -> UUID {
        let token = UUID()
        lock.lock()
        defer { lock.unlock() }
        let isFirst = handlers[name]?.isEmpty ?? true
        handlers[name, default: [:]][token] = handler
        if isFirst {
            CFNotificationCenterAddObserver(CFNotificationCenterGetDarwinNotifyCenter(),
                                            observer,
                                            { _, _, name, _, _ in
                                                guard let name = name?.rawValue as String? else { return }
                                                DarwinObserverRegistry.shared.dispatch(name: name)
                                            },
                                            name as CFString,
                                            nil,
                                            .deliverImmediately)
        }
        return token
    }

    func remove(name: String, token: UUID) {
        lock.lock()
        defer { lock.unlock() }
        handlers[name]?[token] = nil
        if handlers[name]?.isEmpty ?? false {
            handlers[name] = nil
            CFNotificationCenterRemoveObserver(CFNotificationCenterGetDarwinNotifyCenter(),
                                               observer,
                                               CFNotificationName(rawValue: name as CFString),
                                               nil)
        }
    }

    func dispatch(name: String) {
        lock.lock()
        let current = Array(handlers[name]?.values ?? [:].values)
        lock.unlock()
        current.forEach { $0() }
    }
}
