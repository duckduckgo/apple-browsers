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

    /// Records the failures of one load, and drops them if failures were forgotten after the load started.
    struct Recorder {
        fileprivate let failures: RecentFaviconFailures
        fileprivate let domain: String
        fileprivate let generation: Int

        func record(_ source: FaviconSource, retryAfter interval: TimeInterval) {
            failures.record(source, forDomain: domain, retryAfter: interval, recorderGeneration: generation)
        }
    }

    private struct Failure {
        let domain: String
        let retryDate: Date
    }

    private let lock = NSLock()
    private let now: () -> Date
    private var failures: [FaviconSource: Failure] = [:]
    private var generation = 0

    init(now: @escaping () -> Date = Date.init) {
        self.now = now
    }

    func makeRecorder(forDomain domain: String) -> Recorder {
        lock.lock()
        defer { lock.unlock() }
        return Recorder(failures: self, domain: domain, generation: generation)
    }

    func contains(_ source: FaviconSource) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        guard let failure = failures[source] else { return false }
        return now() < failure.retryDate
    }

    func remove(forDomains domains: [String]) {
        let domains = Set(domains)
        lock.lock()
        defer { lock.unlock() }
        failures = failures.filter { !domains.contains($0.value.domain) }
        generation += 1
    }

    func removeAll() {
        lock.lock()
        defer { lock.unlock() }
        failures.removeAll()
        generation += 1
    }

    fileprivate func record(_ source: FaviconSource, forDomain domain: String, retryAfter interval: TimeInterval, recorderGeneration: Int) {
        lock.lock()
        defer { lock.unlock() }
        guard recorderGeneration == generation else { return }
        let date = now()
        failures = failures.filter { date < $0.value.retryDate }
        failures[source] = Failure(domain: domain, retryDate: date.addingTimeInterval(interval))
    }

}
