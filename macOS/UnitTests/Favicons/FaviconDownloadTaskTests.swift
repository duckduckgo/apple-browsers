//
//  FaviconDownloadTaskTests.swift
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

@testable import DuckDuckGo_Privacy_Browser

@MainActor
final class FaviconDownloadTaskTests: XCTestCase {

    private var results: [Result<Data, Error>] = []
    private var cancelCount = 0
    private var pendingDidCancel: (() -> Void)?
    private var destinationURL: URL!
    private var task: FaviconDownloadTask!

    override func setUp() {
        super.setUp()
        destinationURL = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        task = makeTask()
    }

    private func makeTask(deferredCancelTimeout: TimeInterval = 30) -> FaviconDownloadTask {
        FaviconDownloadTask(
            url: URL(string: "https://example.com/favicon.ico")!,
            deferredCancelTimeout: deferredCancelTimeout,
            completion: { [weak self] in self?.results.append($0) },
            cancelDownload: { [weak self] didCancel in
                self?.cancelCount += 1
                self?.pendingDidCancel = didCancel
            }
        )
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: destinationURL)
        task = nil
        pendingDidCancel = nil
        results = []
        super.tearDown()
    }

    // MARK: - Cancellation before the destination is decided

    func testWhenCancelledBeforeDestinationThenDestinationIsDeclinedAndDownloadIsNotCancelled() {
        task.requestCancellation()

        XCTAssertNil(task.provideDestination(destinationURL))
        XCTAssertEqual(cancelCount, 0)
        XCTAssertEqual(task.state, .finished)
        assertCompletedOnce(withErrorCode: .cancelled)
    }

    // MARK: - Cancellation after the destination is provided

    func testWhenCancelledAfterDestinationWithNoBytesThenCancelIsDeferredUntilBytesArrive() {
        XCTAssertEqual(task.provideDestination(destinationURL), destinationURL)

        task.requestCancellation()
        task.progressDidChange(completedUnitCount: 0)

        XCTAssertEqual(cancelCount, 0)
        assertCompletedOnce(withErrorCode: .cancelled)

        task.progressDidChange(completedUnitCount: 512)
        task.progressDidChange(completedUnitCount: 1024)
        task.requestCancellation()

        XCTAssertEqual(cancelCount, 1)
        XCTAssertEqual(task.state, .finished)
        assertCompletedOnce(withErrorCode: .cancelled)
    }

    func testWhenDeferredCancelRunsThenTemporaryFileIsRemovedOnceWebKitCancels() throws {
        _ = task.provideDestination(destinationURL)
        task.requestCancellation()
        try Data("partial".utf8).write(to: destinationURL)

        task.progressDidChange(completedUnitCount: 7)
        pendingDidCancel?()

        XCTAssertFalse(FileManager.default.fileExists(atPath: destinationURL.path))
    }

    func testWhenDownloadFinishesAfterDeferredCancelThenTemporaryFileIsRemovedAndNoResultIsDelivered() throws {
        _ = task.provideDestination(destinationURL)
        task.requestCancellation()
        try Data("icon".utf8).write(to: destinationURL)

        task.didFinish()

        XCTAssertFalse(FileManager.default.fileExists(atPath: destinationURL.path))
        XCTAssertEqual(cancelCount, 0)
        XCTAssertEqual(task.state, .finished)
        assertCompletedOnce(withErrorCode: .cancelled)
    }

    func testWhenDownloadFailsAfterDeferredCancelThenCallerIsNotCompletedAgain() throws {
        _ = task.provideDestination(destinationURL)
        task.requestCancellation()
        try Data("icon".utf8).write(to: destinationURL)

        task.didFail(with: URLError(.timedOut))

        XCTAssertFalse(FileManager.default.fileExists(atPath: destinationURL.path))
        XCTAssertEqual(cancelCount, 0)
        assertCompletedOnce(withErrorCode: .cancelled)
    }

    // MARK: - Task outlives its owner

    func testWhenNothingElseRetainsTheTaskThenDeferredCancelStillRunsOnFirstBytes() throws {
        let progress = Progress(totalUnitCount: 100)
        task.observeProgress(of: progress)
        _ = task.provideDestination(destinationURL)
        task.requestCancellation()
        try Data("partial".utf8).write(to: destinationURL)
        weak let weakTask = task
        task = nil
        XCTAssertNotNil(weakTask)

        progress.completedUnitCount = 7
        pendingDidCancel?()

        XCTAssertEqual(cancelCount, 1)
        XCTAssertFalse(FileManager.default.fileExists(atPath: destinationURL.path))
        XCTAssertNil(weakTask)
        assertCompletedOnce(withErrorCode: .cancelled)
    }

    func testWhenDeferredCancelNeverGetsBytesThenFallbackCancelsAndRemovesTemporaryFile() throws {
        task = makeTask(deferredCancelTimeout: 0.05)
        _ = task.provideDestination(destinationURL)
        try Data("partial".utf8).write(to: destinationURL)
        task.requestCancellation()
        task.requestCancellation()

        let expectation = expectation(description: "fallback cancel")
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { expectation.fulfill() }
        wait(for: [expectation], timeout: 2)

        XCTAssertEqual(cancelCount, 1)
        XCTAssertEqual(task.state, .finished)
        XCTAssertFalse(FileManager.default.fileExists(atPath: destinationURL.path))
        assertCompletedOnce(withErrorCode: .cancelled)
    }

    func testWhenCancelledBeforeDestinationAndNothingAnswersThenFallbackFinishesTheTask() {
        task = makeTask(deferredCancelTimeout: 0.05)
        task.requestCancellation()

        let expectation = expectation(description: "fallback finish")
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { expectation.fulfill() }
        wait(for: [expectation], timeout: 2)

        XCTAssertEqual(task.state, .finished)
        XCTAssertEqual(cancelCount, 1)
        assertCompletedOnce(withErrorCode: .cancelled)
    }

    func testWhenFinishedThenOnFinishIsCalledOnceAndProgressIsNoLongerObserved() {
        var finishCount = 0
        task.onFinish = { finishCount += 1 }
        let progress = Progress(totalUnitCount: 100)
        task.observeProgress(of: progress)
        _ = task.provideDestination(destinationURL)

        task.didFail(with: URLError(.timedOut))
        progress.completedUnitCount = FaviconDownloader.maxFaviconSize + 1

        XCTAssertEqual(finishCount, 1)
        XCTAssertEqual(cancelCount, 0)
        assertCompletedOnce(withErrorCode: .timedOut)
    }

    // MARK: - Size limit

    func testWhenReceivedBytesExceedTheLimitThenDownloadIsCancelledAndCallerFails() {
        let progress = Progress(totalUnitCount: 10_000_000)
        task.observeProgress(of: progress)
        _ = task.provideDestination(destinationURL)

        progress.completedUnitCount = FaviconDownloader.maxFaviconSize + 1

        XCTAssertEqual(cancelCount, 1)
        XCTAssertEqual(task.state, .finished)
        assertCompletedOnce(withErrorCode: .cancelled)
    }

    // MARK: - Cancellation while receiving data

    func testWhenCancelledWhileReceivingDataThenDownloadIsCancelledImmediately() {
        _ = task.provideDestination(destinationURL)
        task.progressDidChange(completedUnitCount: 100)

        task.requestCancellation()

        XCTAssertEqual(cancelCount, 1)
        XCTAssertEqual(task.state, .finished)
        assertCompletedOnce(withErrorCode: .cancelled)
    }

    // MARK: - Without cancellation

    func testWhenDownloadFinishesThenDataIsDeliveredAndTemporaryFileIsRemoved() throws {
        _ = task.provideDestination(destinationURL)
        let data = Data("icon".utf8)
        try data.write(to: destinationURL)

        task.didFinish()

        XCTAssertEqual(results.count, 1)
        XCTAssertEqual(try results.first?.get(), data)
        XCTAssertFalse(FileManager.default.fileExists(atPath: destinationURL.path))
    }

    func testWhenDownloadFailsThenErrorIsDeliveredOnce() {
        _ = task.provideDestination(destinationURL)

        task.didFail(with: URLError(.timedOut))
        task.didFail(with: URLError(.timedOut))
        task.didFinish()

        assertCompletedOnce(withErrorCode: .timedOut)
    }

    // MARK: - Helpers

    private func assertCompletedOnce(withErrorCode code: URLError.Code, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(results.count, 1, file: file, line: line)
        guard case .failure(let error as URLError) = results.first else {
            return XCTFail("Expected a URLError failure, got \(String(describing: results.first))", file: file, line: line)
        }
        XCTAssertEqual(error.code, code, file: file, line: line)
    }
}
