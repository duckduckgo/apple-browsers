//
//  RecentFaviconFailures.swift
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

import Foundation

enum FaviconSource: Hashable {
    case linkPresentation(domain: String)
    case image(URL)
}

/// Favicon sources that recently gave no image, kept in memory only so nothing outlives Fire.
final class RecentFaviconFailures {

    static let retryInterval: TimeInterval = 10 * 60

    private struct Failure {
        let domain: String
        let date: Date
    }

    private let lock = NSLock()
    private let now: () -> Date
    private var failures: [FaviconSource: Failure] = [:]

    init(now: @escaping () -> Date = Date.init) {
        self.now = now
    }

    func record(_ source: FaviconSource, forDomain domain: String) {
        lock.lock()
        defer { lock.unlock() }
        failures[source] = Failure(domain: domain, date: now())
    }

    func contains(_ source: FaviconSource) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        guard let failure = failures[source] else { return false }
        guard now().timeIntervalSince(failure.date) < Self.retryInterval else {
            failures[source] = nil
            return false
        }
        return true
    }

    func remove(forDomains domains: [String]) {
        let domains = Set(domains)
        lock.lock()
        defer { lock.unlock() }
        failures = failures.filter { !domains.contains($0.value.domain) }
    }

    func removeAll() {
        lock.lock()
        defer { lock.unlock() }
        failures.removeAll()
    }

}
