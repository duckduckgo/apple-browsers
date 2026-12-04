//
//  DeviceActivityViewModelTests.swift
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

import XCTest
@testable import SyncUI_macOS

@MainActor
final class DeviceActivityViewModelTests: XCTestCase {
    private var entry: DeviceActivityEntry {
        DeviceActivityEntry(id: "first", device: SyncDevice(kind: .mobile, name: "Phone", id: "phone"), date: Date(), action: .synced)
    }

    func testFailureLoadingOlderActivityPreservesLoadedRows() async {
        var requests = 0
        let model = DeviceActivityViewModel(fetchPage: {
            requests += 1
            guard requests == 1 else { throw URLError(.notConnectedToInternet) }
            return DeviceActivityPage(entries: [self.entry], hasMore: true)
        })
        await model.loadNextPage()
        XCTAssertEqual(model.phase, .moreAvailable)
        await model.loadNextPage()
        XCTAssertEqual(model.phase, .failed)
        XCTAssertEqual(model.entries.map(\.id), ["first"])
        await model.loadNextPage()
        XCTAssertEqual(requests, 2)
    }

    func testEmptyIntermediatePageWaitsThenLoadsActivity() async {
        var requests = 0
        var waits = 0
        let model = DeviceActivityViewModel(fetchPage: {
            requests += 1
            return DeviceActivityPage(entries: requests == 1 ? [] : [self.entry], hasMore: requests == 1)
        }, sleep: { _ in waits += 1 })
        await model.loadNextPage()
        XCTAssertEqual(waits, 1)
        XCTAssertEqual(model.entries.map(\.id), ["first"])
        XCTAssertEqual(model.phase, .finished)
    }

    func testEmptyFinalPageFinishes() async {
        let model = DeviceActivityViewModel(fetchPage: { DeviceActivityPage(entries: [], hasMore: false) })
        await model.loadNextPage()
        XCTAssertTrue(model.entries.isEmpty)
        XCTAssertEqual(model.phase, .finished)
    }

    func testStorageFailureAndAccountChangeHaveDifferentOutcomes() async {
        let unavailable = DeviceActivityViewModel(makePageFetcher: { throw URLError(.cannotOpenFile) })
        await unavailable.loadNextPage()
        XCTAssertEqual(unavailable.phase, .failed)

        let disconnected = DeviceActivityViewModel(makePageFetcher: { throw CancellationError() })
        await disconnected.loadNextPage()
        XCTAssertEqual(disconnected.phase, .accountChanged)
    }

    func testClosingDuringFetchDiscardsLateResult() async {
        let started = expectation(description: "Requested page")
        var resume: CheckedContinuation<Void, Never>?
        let model = DeviceActivityViewModel(fetchPage: {
            await withCheckedContinuation { continuation in
                resume = continuation
                started.fulfill()
            }
            return DeviceActivityPage(entries: [self.entry], hasMore: false)
        })
        let task = Task { await model.loadNextPage() }
        await fulfillment(of: [started], timeout: 2)
        task.cancel()
        resume?.resume()
        await task.value
        XCTAssertTrue(model.entries.isEmpty)
        XCTAssertEqual(model.phase, .initial)
    }
}
