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

    func testReportsScreenAppearanceOncePerPresentation() {
        var appearances = 0
        let model = DeviceActivityViewModel(
            makePageFetcher: { { DeviceActivityPage(entries: [], hasMore: false) } },
            reviewState: .unavailable,
            saveReview: { _ in },
            onScreenShown: { appearances += 1 }
        )

        XCTAssertEqual(appearances, 0)
        model.screenDidAppear()
        model.screenDidAppear()

        XCTAssertEqual(appearances, 1)
    }

    func testFailureLoadingOlderActivityPreservesLoadedRows() async {
        var requests = 0
        let model = DeviceActivityViewModel(fetchPage: {
            requests += 1
            guard requests == 1 else { throw URLError(.notConnectedToInternet) }
            return DeviceActivityPage(entries: [self.entry], hasMore: true)
        }, reviewState: .unavailable, saveReview: { _ in })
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
        }, reviewState: .unavailable, saveReview: { _ in }, sleep: { _ in waits += 1 })
        await model.loadNextPage()
        XCTAssertEqual(waits, 1)
        XCTAssertEqual(model.entries.map(\.id), ["first"])
        XCTAssertEqual(model.phase, .finished)
    }

    func testEmptyFinalPageFinishes() async {
        let model = DeviceActivityViewModel(fetchPage: { DeviceActivityPage(entries: [], hasMore: false) },
                                            reviewState: .unavailable, saveReview: { _ in })
        await model.loadNextPage()
        XCTAssertTrue(model.entries.isEmpty)
        XCTAssertEqual(model.phase, .finished)
    }

    func testStorageFailureAndAccountChangeHaveDifferentOutcomes() async {
        let unavailable = DeviceActivityViewModel(makePageFetcher: { throw URLError(.cannotOpenFile) }, reviewState: .unavailable, saveReview: { _ in })
        await unavailable.loadNextPage()
        XCTAssertEqual(unavailable.phase, .failed)

        let disconnected = DeviceActivityViewModel(makePageFetcher: { throw CancellationError() }, reviewState: .unavailable, saveReview: { _ in })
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
        }, reviewState: .unavailable, saveReview: { _ in })
        let task = Task { await model.loadNextPage() }
        await fulfillment(of: [started], timeout: 2)
        task.cancel()
        resume?.resume()
        await task.value
        XCTAssertTrue(model.entries.isEmpty)
        XCTAssertEqual(model.phase, .initial)
    }

    func testExistingHistorySeedsWithoutHighlighting() async {
        let entry = self.entry
        var saves: [Date?] = []
        let model = DeviceActivityViewModel(
            fetchPage: { DeviceActivityPage(entries: [entry], hasMore: false) },
            reviewState: .uninitialized,
            saveReview: { saves.append($0) }
        )
        await model.loadNextPage()
        XCTAssertFalse(model.isNewActivity(entry))
        XCTAssertEqual(saves, [entry.date])
    }

    func testNewActivityHighlightsUntilReviewDelay() async {
        let entry = self.entry
        var saves: [Date?] = []
        var delay: UInt64?
        let model = DeviceActivityViewModel(
            fetchPage: { DeviceActivityPage(entries: [entry], hasMore: false) },
            reviewState: .reviewed(through: entry.date.addingTimeInterval(-1)),
            saveReview: { saves.append($0) },
            sleep: { delay = $0 }
        )
        await model.loadNextPage()
        XCTAssertTrue(model.isNewActivity(entry))
        XCTAssertTrue(saves.isEmpty)
        await model.markAsReviewedAfterDelay()
        XCTAssertEqual(delay, 3_000_000_000)
        XCTAssertEqual(saves, [entry.date])
        XCTAssertFalse(model.isNewActivity(entry))
    }

    func testUnreadableReviewStateDisplaysHistoryWithoutSaving() async {
        let entry = self.entry
        let model = DeviceActivityViewModel(
            fetchPage: { DeviceActivityPage(entries: [entry], hasMore: false) },
            reviewState: .unavailable,
            saveReview: { _ in XCTFail("Unreadable review state was overwritten") }
        )
        await model.loadNextPage()
        XCTAssertEqual(model.entries.map(\.id), [entry.id])
        XCTAssertFalse(model.isNewActivity(entry))
        await model.markAsReviewedAfterDelay()
    }

    func testClosingEarlyDoesNotMarkActivityReviewed() async {
        let entry = self.entry
        let started = expectation(description: "Review timer started")
        var resume: CheckedContinuation<Void, Never>?
        let model = DeviceActivityViewModel(
            fetchPage: { DeviceActivityPage(entries: [entry], hasMore: false) },
            reviewState: .reviewed(through: nil),
            saveReview: { _ in XCTFail("Cancelled visit saved review state") },
            sleep: { _ in
                await withCheckedContinuation { continuation in
                    resume = continuation
                    started.fulfill()
                }
            }
        )
        await model.loadNextPage()
        let task = Task { await model.markAsReviewedAfterDelay() }
        await fulfillment(of: [started], timeout: 2)
        task.cancel()
        resume?.resume()
        await task.value
        XCTAssertTrue(model.isNewActivity(entry))
    }

    func testRejectedAccountWriteDoesNotMarkActivityReviewed() async {
        let entry = self.entry
        let model = DeviceActivityViewModel(
            fetchPage: { DeviceActivityPage(entries: [entry], hasMore: false) },
            reviewState: .reviewed(through: nil),
            saveReview: { _ in throw CancellationError() },
            sleep: { _ in }
        )
        await model.loadNextPage()
        await model.markAsReviewedAfterDelay()
        XCTAssertTrue(model.isNewActivity(entry))
    }

    func testFailedSeedKeepsHistoryWithoutHighlighting() async {
        let entry = self.entry
        let model = DeviceActivityViewModel(
            fetchPage: { DeviceActivityPage(entries: [entry], hasMore: false) },
            reviewState: .uninitialized,
            saveReview: { _ in throw URLError(.cannotWriteToFile) }
        )
        await model.loadNextPage()
        XCTAssertEqual(model.entries.map(\.id), [entry.id])
        XCTAssertFalse(model.isNewActivity(entry))
    }

    func testEmptyHistorySeedsAnEmptyBaseline() async {
        var saves: [Date?] = []
        let model = DeviceActivityViewModel(
            fetchPage: { DeviceActivityPage(entries: [], hasMore: false) },
            reviewState: .uninitialized,
            saveReview: { saves.append($0) }
        )
        await model.loadNextPage()
        XCTAssertEqual(saves, [nil])
    }
}
