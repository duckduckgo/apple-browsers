//
//  FaviconNetworkLoadCoordinatorTests.swift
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
import Testing
import UIKit
@testable import DuckDuckGo

@Suite("Favicon network load coordinator")
final class FaviconNetworkLoadCoordinatorTests {

    private var currentDate = Date(timeIntervalSince1970: 1_000_000)
    private lazy var coordinator = FaviconNetworkLoadCoordinator(now: { [unowned self] in self.currentDate })
    private let image = UIImage()

    @available(iOS 16, macOS 13, *)
    @Test("Only the first request for a domain starts a load", .timeLimit(.minutes(1)))
    func concurrentRequestsShareOneLoad() {
        var results: [UIImage?] = []

        let first = coordinator.begin(domain: "example.com") { results.append($0) }
        let second = coordinator.begin(domain: "example.com") { results.append($0) }
        let third = coordinator.begin(domain: "example.com") { results.append($0) }

        #expect(first)
        #expect(!second)
        #expect(!third)
        #expect(results.isEmpty)

        coordinator.finish(domain: "example.com", image: image)

        #expect(results.count == 3)
        #expect(results.allSatisfy { $0 === image })
    }

    @available(iOS 16, macOS 13, *)
    @Test("Loads for different domains run independently", .timeLimit(.minutes(1)))
    func differentDomainsAreIndependent() {
        #expect(coordinator.begin(domain: "a.example") { _ in })
        #expect(coordinator.begin(domain: "b.example") { _ in })
    }

    @available(iOS 16, macOS 13, *)
    @Test("A domain whose load failed is not loaded again until the retry interval passes", .timeLimit(.minutes(1)))
    func recentFailureSkipsLoad() {
        _ = coordinator.begin(domain: "example.com") { _ in }
        coordinator.finish(domain: "example.com", image: nil)

        var called = false
        var result: UIImage? = UIImage()
        let started = coordinator.begin(domain: "example.com") {
            called = true
            result = $0
        }

        #expect(!started)
        #expect(called)
        #expect(result == nil)

        currentDate += FaviconNetworkLoadCoordinator.failureRetryInterval
        #expect(coordinator.begin(domain: "example.com") { _ in })
    }

    @available(iOS 16, macOS 13, *)
    @Test("A successful load does not block the next one", .timeLimit(.minutes(1)))
    func successDoesNotBlock() {
        _ = coordinator.begin(domain: "example.com") { _ in }
        coordinator.finish(domain: "example.com", image: image)

        #expect(coordinator.begin(domain: "example.com") { _ in })
    }

    @available(iOS 16, macOS 13, *)
    @Test("Removing failures for a domain allows it to load again", .timeLimit(.minutes(1)))
    func removeFailuresForDomains() {
        for domain in ["a.example", "b.example"] {
            _ = coordinator.begin(domain: domain) { _ in }
            coordinator.finish(domain: domain, image: nil)
        }

        coordinator.removeFailures(forDomains: ["a.example"])

        #expect(coordinator.begin(domain: "a.example") { _ in })
        #expect(!coordinator.begin(domain: "b.example") { _ in })
    }

    @available(iOS 16, macOS 13, *)
    @Test("Removing all failures allows every domain to load again", .timeLimit(.minutes(1)))
    func removeAllFailures() {
        for domain in ["a.example", "b.example"] {
            _ = coordinator.begin(domain: domain) { _ in }
            coordinator.finish(domain: domain, image: nil)
        }

        coordinator.removeAllFailures()

        #expect(coordinator.begin(domain: "a.example") { _ in })
        #expect(coordinator.begin(domain: "b.example") { _ in })
    }

}
