//
//  FaviconNetworkLoadCoordinator.swift
//  DuckDuckGo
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

import UIKit

/// Limits favicon network loads to one at a time per domain, and remembers
/// recent failures for a short while.
///
/// A page can report its favicon links many times during one load (C-S-S
/// re-sends them whenever a `<link>` in `<head>` changes). Each load tries up
/// to five URLs on the site. Without this, a site with no favicon got dozens
/// of requests in a couple of seconds, which some WAFs treat as a bot and
/// answer by blocking the user's IP.
///
/// Failures are kept in memory only, so nothing about visited sites is
/// persisted. They are cleared together with the tab favicon cache.
final class FaviconNetworkLoadCoordinator {

    typealias Completion = (UIImage?) -> Void

    static let failureRetryInterval: TimeInterval = 10 * 60

    private let lock = NSLock()
    private let now: () -> Date
    private var waiters: [String: [Completion]] = [:]
    private var failures: [String: Date] = [:]

    init(now: @escaping () -> Date = Date.init) {
        self.now = now
    }

    /// Registers `completion` for a load of `domain`.
    ///
    /// - Returns: `true` if the caller must start the load and later call
    ///   `finish(domain:image:)`. `false` if a load is already running (the
    ///   completion is called when it ends) or the domain failed recently
    ///   (the completion is called now with `nil`).
    func begin(domain: String, completion: @escaping Completion) -> Bool {
        lock.lock()
        let failedRecently = hasRecentFailure(domain: domain)
        let isLoading = waiters[domain] != nil
        if !failedRecently {
            waiters[domain, default: []].append(completion)
        }
        lock.unlock()

        if failedRecently {
            completion(nil)
        }
        return !failedRecently && !isLoading
    }

    /// Ends the load of `domain` and calls every completion waiting for it.
    func finish(domain: String, image: UIImage?) {
        lock.lock()
        let completions = waiters.removeValue(forKey: domain) ?? []
        failures[domain] = image == nil ? now() : nil
        lock.unlock()

        completions.forEach { $0(image) }
    }

    func removeFailures(forDomains domains: [String]) {
        lock.lock()
        domains.forEach { failures[$0] = nil }
        lock.unlock()
    }

    func removeAllFailures() {
        lock.lock()
        failures.removeAll()
        lock.unlock()
    }

    /// Call with `lock` held.
    private func hasRecentFailure(domain: String) -> Bool {
        guard let failedAt = failures[domain] else { return false }
        return now().timeIntervalSince(failedAt) < Self.failureRetryInterval
    }

}
