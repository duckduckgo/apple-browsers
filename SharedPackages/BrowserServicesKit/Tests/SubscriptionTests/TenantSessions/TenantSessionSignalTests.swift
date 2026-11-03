//
//  TenantSessionSignalTests.swift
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
import XCTest
@testable import Subscription

final class TenantSessionSignalTests: XCTestCase {

    private var cancellables = Set<AnyCancellable>()

    func testPostedSignalReachesObserver() {
        let signaling = DarwinTenantSessionSignaling()
        let received = expectation(description: "handler called")
        received.assertForOverFulfill = false
        signaling.observe(.authorityChanged) { received.fulfill() }.store(in: &cancellables)

        signaling.post(.authorityChanged)

        wait(for: [received], timeout: 1)
    }

    func testCancelledObserverIsNotCalled() {
        let signaling = DarwinTenantSessionSignaling()
        let notCalled = expectation(description: "cancelled handler not called")
        notCalled.isInverted = true
        let observation = signaling.observe(.tenantNeedsSession) { notCalled.fulfill() }

        observation.cancel()
        signaling.post(.tenantNeedsSession)

        wait(for: [notCalled], timeout: 0.5)
    }

    func testObserverReceivesOnlyItsSignal() {
        let signaling = DarwinTenantSessionSignaling()
        let notCalled = expectation(description: "other signal not delivered")
        notCalled.isInverted = true
        signaling.observe(.authorityChanged) { notCalled.fulfill() }.store(in: &cancellables)

        signaling.post(.tenantNeedsSession)

        wait(for: [notCalled], timeout: 0.5)
    }
}

final class RecordingTenantSessionSignaling: TenantSessionSignaling {
    private(set) var posted: [TenantSessionSignal] = []
    private(set) var observed: [TenantSessionSignal] = []
    private var handlers: [TenantSessionSignal: [@Sendable () -> Void]] = [:]
    /// Called with each posted signal, after it is recorded.
    var onPost: ((TenantSessionSignal) -> Void)?

    func post(_ signal: TenantSessionSignal) {
        posted.append(signal)
        onPost?(signal)
    }

    func observe(_ signal: TenantSessionSignal, handler: @escaping @Sendable () -> Void) -> AnyCancellable {
        observed.append(signal)
        handlers[signal, default: []].append(handler)
        return AnyCancellable { [weak self] in
            self?.handlers[signal] = nil
        }
    }

    /// Whether any handler still observes `signal`.
    func hasHandlers(for signal: TenantSessionSignal) -> Bool {
        !(handlers[signal]?.isEmpty ?? true)
    }

    /// Calls the handlers observing `signal`, as if another process posted it.
    func deliver(_ signal: TenantSessionSignal) {
        handlers[signal]?.forEach { $0() }
    }
}
