//
//  SubscriptionUpdateRecorder.swift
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
@testable import Subscription

/// Records the changes a subscription status provider delivers after the recorder is created.
final class SubscriptionUpdateRecorder: @unchecked Sendable {

    private let lock = NSLock()
    private var recorded: [SubscriptionUpdate] = []
    private var task: Task<Void, Never>?

    /// Starts recording. The stream's initial `.current` update is not recorded.
    /// - Parameter provider: The provider whose updates are recorded.
    init(_ provider: any SubscriptionStatusProviding) {
        let updates = provider.subscriptionUpdates()
        task = Task { [weak self] in
            for await update in updates where update.event != .current {
                self?.append(update)
            }
        }
    }

    deinit {
        task?.cancel()
    }

    /// The recorded updates, in the order they were delivered.
    var updates: [SubscriptionUpdate] {
        lock.lock()
        defer { lock.unlock() }
        return recorded
    }

    /// The number of recorded sign-ins.
    var signIns: Int {
        updates.filter { $0.event == .authenticationChanged && $0.isAuthenticated }.count
    }

    /// The number of recorded sign-outs.
    var signOuts: Int {
        updates.filter { $0.event == .authenticationChanged && !$0.isAuthenticated }.count
    }

    /// The number of recorded entitlement changes.
    var entitlementChanges: Int {
        updates.filter {
            if case .entitlementsChanged = $0.event { return true }
            return false
        }.count
    }

    /// The number of recorded subscription changes.
    var subscriptionChanges: Int {
        updates.filter {
            if case .subscriptionChanged = $0.event { return true }
            return false
        }.count
    }

    /// Gives the recorder time to read the updates already delivered to its stream. Call it before asserting on the recorded updates.
    func settle() async {
        try? await Task.sleep(nanoseconds: 100_000_000)
    }

    /// Waits until `condition` holds for the recorded updates, for at most two seconds.
    /// - Parameter condition: Called with the recorded updates each time they are checked.
    func wait(until condition: ([SubscriptionUpdate]) -> Bool) async {
        for _ in 0..<200 {
            if condition(updates) { return }
            try? await Task.sleep(nanoseconds: 10_000_000)
        }
    }

    private func append(_ update: SubscriptionUpdate) {
        lock.lock()
        recorded.append(update)
        lock.unlock()
    }
}
