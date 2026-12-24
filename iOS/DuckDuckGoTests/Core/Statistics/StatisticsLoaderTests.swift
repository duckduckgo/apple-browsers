//
//  StatisticsLoaderTests.swift
//  DuckDuckGo
//
//  Copyright © 2017 DuckDuckGo. All rights reserved.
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
import OHHTTPStubs
import OHHTTPStubsSwift
@testable import AppStatistics
@testable import AppTelemetry
@testable import BrowserServicesKit
@_spi(Testing) import PixelKit

class StatisticsLoaderTests: XCTestCase {

    var mockStatisticsStore: StatisticsStore!
    var mockUsageSegmentation: MockUsageSegmentation!
    var pixelKitMock: PixelKitMock!
    var testee: StatisticsLoader!
    private var fireAppRetentionExperimentPixelsCalled = false
    private var fireSearchExperimentPixelsCalled = false
    private var fireNewAIPromptExperimentPixelsCalled = false
    private var fireSearchOnlyExperimentPixelsCalled = false
    private var firedOSDistributionMetrics: [OSDistributionPixel.Metric] = []

    override func setUpWithError() throws {
        try super.setUpWithError()

        pixelKitMock = PixelKitMock()
        mockStatisticsStore = MockStatisticsStore()
        mockUsageSegmentation = MockUsageSegmentation()
        testee = StatisticsLoader(statisticsStore: mockStatisticsStore,
                                  usageSegmentation: mockUsageSegmentation,
                                  fireAppRetentionExperimentPixels: { self.fireAppRetentionExperimentPixelsCalled = true },
                                  fireSearchExperimentPixels: { self.fireSearchExperimentPixelsCalled = true },
                                  fireNewAIPromptExperimentPixels: { self.fireNewAIPromptExperimentPixelsCalled = true },
                                  fireSearchOnlyExperimentPixels: { self.fireSearchOnlyExperimentPixelsCalled = true },
                                  fireOSDistributionPixel: { self.firedOSDistributionMetrics.append($0) },
                                  pixelFiring: pixelKitMock)
    }

    func testRefreshAppRetentionAtbFiresClientOSDistributionPixel() {
        loadSuccessfulAtbStub()
        loadSuccessfulExiStub()

        let testExpectation = expectation(description: "refresh complete")
        testee.refreshAppRetentionAtb {
            testExpectation.fulfill()
        }
        wait(for: [testExpectation], timeout: 10.0)
        XCTAssertTrue(firedOSDistributionMetrics.contains(.client))
        XCTAssertFalse(firedOSDistributionMetrics.contains(.searches))
    }

    func testRefreshSearchRetentionAtbFiresSearchesOSDistributionPixel() {
        loadSuccessfulAtbStub()
        loadSuccessfulExiStub()

        let testExpectation = expectation(description: "refresh complete")
        testee.refreshSearchRetentionAtb {
            testExpectation.fulfill()
        }
        wait(for: [testExpectation], timeout: 10.0)
        XCTAssertTrue(firedOSDistributionMetrics.contains(.searches))
        XCTAssertFalse(firedOSDistributionMetrics.contains(.client))
    }

    func testRefreshRetentionAtbOnDuckAIPromptSubmissionFiresExactlyOneSearchesOSDistributionPixel() {
        mockStatisticsStore.atb = "atb"
        mockStatisticsStore.searchRetentionAtb = "searchretentionatb"
        mockStatisticsStore.duckAIRetentionAtb = "retentionatb"
        loadSuccessfulAtbStub()
        loadSuccessfulExiStub()

        let testExpectation = expectation(description: "refresh complete")
        testee.refreshRetentionAtbOnDuckAIPromptSubmission {
            testExpectation.fulfill()
        }
        wait(for: [testExpectation], timeout: 10.0)

        // The prompt path calls both refreshSearchRetentionAtb and refreshDuckAIRetentionAtb, but only
        // the former fires .searches — so a single Duck.ai prompt must count as exactly one search event.
        XCTAssertEqual(firedOSDistributionMetrics.filter { $0 == .searches }.count, 1,
                       "A Duck.ai prompt must fire exactly one searches OS-distribution pixel. Fired: \(firedOSDistributionMetrics)")
        XCTAssertFalse(firedOSDistributionMetrics.contains(.client))
    }

    func testRefreshRetentionAtbOnDuckAIPromptSubmissionFiresSearchExperimentPixels() {
        mockStatisticsStore.atb = "atb"
        mockStatisticsStore.searchRetentionAtb = "searchretentionatb"
        mockStatisticsStore.duckAIRetentionAtb = "retentionatb"
        loadSuccessfulAtbStub()
        loadSuccessfulExiStub()

        let testExpectation = expectation(description: "refresh complete")
        testee.refreshRetentionAtbOnDuckAIPromptSubmission {
            testExpectation.fulfill()
        }
        wait(for: [testExpectation], timeout: 10.0)

        // A Duck.ai prompt counts as a search, so it must fire the search experiment pixels
        // (via refreshSearchRetentionAtb) in addition to the AI-prompt experiment pixels.
        XCTAssertTrue(fireSearchExperimentPixelsCalled)
        XCTAssertTrue(fireNewAIPromptExperimentPixelsCalled)
    }

    func testRefreshRetentionAtbOnDuckAIPromptSubmissionDoesNotFireSearchOnlyExperimentPixels() {
        mockStatisticsStore.atb = "atb"
        mockStatisticsStore.searchRetentionAtb = "searchretentionatb"
        mockStatisticsStore.duckAIRetentionAtb = "retentionatb"
        loadSuccessfulAtbStub()
        loadSuccessfulExiStub()

        let testExpectation = expectation(description: "refresh complete")
        testee.refreshRetentionAtbOnDuckAIPromptSubmission {
            testExpectation.fulfill()
        }
        wait(for: [testExpectation], timeout: 10.0)

        XCTAssertFalse(fireSearchOnlyExperimentPixelsCalled)
    }

    func testRefreshSearchRetentionAtbFiresSearchAndSearchOnlyExperimentPixels() {
        loadSuccessfulAtbStub()
        loadSuccessfulExiStub()

        let testExpectation = expectation(description: "refresh complete")
        testee.refreshSearchRetentionAtb {
            testExpectation.fulfill()
        }
        wait(for: [testExpectation], timeout: 10.0)

        XCTAssertTrue(fireSearchExperimentPixelsCalled)
        XCTAssertTrue(fireSearchOnlyExperimentPixelsCalled)
    }

    override func tearDown() {
        HTTPStubs.removeAllStubs()
        super.tearDown()
    }

    func testWhenAppRefreshHappensButNotInstalledAndReturningUser_ThenRetentionSegmentationNotified() {
        mockStatisticsStore.variant = "ru"
        mockStatisticsStore.atb = "v101-1"

        loadSuccessfulAtbStub(version: "v101-1")
        loadSuccessfulExiStub()

        let testExpectation = expectation(description: "refresh complete")
        testee.refreshAppRetentionAtb {
            testExpectation.fulfill()
        }
        wait(for: [testExpectation], timeout: 10.0)
        XCTAssertTrue(mockUsageSegmentation.atbs[0].installAtb.isReturningUser)
        XCTAssertTrue(fireAppRetentionExperimentPixelsCalled)
    }

    func testWhenReturnUser_ThenSegmentationIncludesCorrectVariant() {
        mockStatisticsStore.variant = "ru"
        mockStatisticsStore.atb = "v101-1"
        mockStatisticsStore.searchRetentionAtb = "v101-2"
        loadSuccessfulAtbStub()

        let testExpectation = expectation(description: "refresh complete")
        testee.refreshSearchRetentionAtb {
            testExpectation.fulfill()
        }
        wait(for: [testExpectation], timeout: 5.0)
        XCTAssertTrue(mockUsageSegmentation.atbs[0].installAtb.isReturningUser)
        XCTAssertTrue(fireSearchExperimentPixelsCalled)
    }

    func testWhenSearchRefreshHappensButNotInstalled_ThenRetentionSegmentationNotified() {
        loadSuccessfulAtbStub()
        loadSuccessfulExiStub()

        let testExpectation = expectation(description: "refresh complete")
        testee.refreshSearchRetentionAtb {
            testExpectation.fulfill()
        }
        wait(for: [testExpectation], timeout: 10.0)
        XCTAssertFalse(mockUsageSegmentation.atbs.isEmpty)
        XCTAssertTrue(fireSearchExperimentPixelsCalled)
    }

    func testWhenAppRefreshHappensButNotInstalled_ThenRetentionSegmentationNotified() {
        loadSuccessfulAtbStub()
        loadSuccessfulExiStub()

        let testExpectation = expectation(description: "refresh complete")
        testee.refreshAppRetentionAtb {
            testExpectation.fulfill()
        }
        wait(for: [testExpectation], timeout: 10.0)
        XCTAssertFalse(mockUsageSegmentation.atbs.isEmpty)
        XCTAssertTrue(fireAppRetentionExperimentPixelsCalled)
    }

    func testWhenStatisticsInstalled_ThenRetentionSegmentationNotNotified() {
        loadSuccessfulAtbStub()
        loadSuccessfulExiStub()

        let testExpectation = expectation(description: "install complete")
        testee.load(shouldRefreshAtb: false) {
            testExpectation.fulfill()
        }
        wait(for: [testExpectation], timeout: 10.0)
        XCTAssertTrue(mockUsageSegmentation.atbs.isEmpty)
    }

    func testWhenAppRefreshHappens_ThenRetentionSegmentationNotified() {
        mockStatisticsStore.atb = "atb"
        mockStatisticsStore.appRetentionAtb = "retentionatb"
        loadSuccessfulAtbStub()

        let testExpectation = expectation(description: "refresh complete")
        testee.refreshAppRetentionAtb {
            testExpectation.fulfill()
        }
        wait(for: [testExpectation], timeout: 5.0)
        XCTAssertFalse(mockUsageSegmentation.atbs.isEmpty)
        XCTAssertTrue(fireAppRetentionExperimentPixelsCalled)
    }

    func testWhenSearchRetentionRefreshHappens_ThenRetentionSegmentationNotified() {
        mockStatisticsStore.atb = "atb"
        mockStatisticsStore.searchRetentionAtb = "retentionatb"
        loadSuccessfulAtbStub()

        let testExpectation = expectation(description: "refresh complete")
        testee.refreshSearchRetentionAtb {
            testExpectation.fulfill()
        }
        wait(for: [testExpectation], timeout: 5.0)
        XCTAssertFalse(mockUsageSegmentation.atbs.isEmpty)
        XCTAssertTrue(self.fireSearchExperimentPixelsCalled)
    }
    
    func testWhenSearchRefreshHasSuccessfulUpdateAtbRequestThenSearchRetentionAtbUpdated() {

        mockStatisticsStore.atb = "atb"
        mockStatisticsStore.searchRetentionAtb = "retentionatb"
        loadSuccessfulUpdateAtbStub()

        let expect = expectation(description: "Successful atb updates retention store")
        testee.refreshSearchRetentionAtb {
            XCTAssertEqual(self.mockStatisticsStore.atb, "v20-1")
            XCTAssertEqual(self.mockStatisticsStore.searchRetentionAtb, "v77-5")
            expect.fulfill()
        }

        waitForExpectations(timeout: 5, handler: nil)
        XCTAssertTrue(self.fireSearchExperimentPixelsCalled)
    }

    func testWhenAppRefreshSucceedsThenAppUseAtbIsAnnounced() {
        mockStatisticsStore.atb = "atb"
        mockStatisticsStore.appRetentionAtb = "retentionatb"
        loadSuccessfulUpdateAtbStub()

        let announced = expectation(forNotification: .appUseDAU, object: nil) { notification in
            notification.userInfo?[StatisticsLoader.atbUserInfoKey] as? String == "v77-5"
        }
        testee.refreshAppRetentionAtb()

        wait(for: [announced], timeout: 5)
    }

    func testWhenAppRefreshHasSuccessfulUpdateAtbRequestThenAppRetentionAtbUpdated() {

        mockStatisticsStore.atb = "atb"
        mockStatisticsStore.appRetentionAtb = "retentionatb"
        loadSuccessfulUpdateAtbStub()

        let expect = expectation(description: "Successful atb updates retention store")
        testee.refreshAppRetentionAtb {
            XCTAssertEqual(self.mockStatisticsStore.atb, "v20-1")
            XCTAssertEqual(self.mockStatisticsStore.appRetentionAtb, "v77-5")
            expect.fulfill()
        }

        waitForExpectations(timeout: 5, handler: nil)
        XCTAssertTrue(self.fireAppRetentionExperimentPixelsCalled)
    }

    func testWhenLoadHasSuccessfulAtbAndExtiRequestsThenStoreUpdatedWithVariant() {

        loadSuccessfulAtbStub()
        loadSuccessfulExiStub()

        let expect = expectation(description: "Successfult atb and exti updates store")
        testee.load(shouldRefreshAtb: false) {
            XCTAssertTrue(self.mockStatisticsStore.hasInstallStatistics)
            XCTAssertEqual(self.mockStatisticsStore.atb, "v77-5")
            expect.fulfill()
        }

        waitForExpectations(timeout: 10, handler: nil)
    }

    func testWhenLoadHasUnsuccessfulAtbThenStoreNotUpdated() {

        loadUnsuccessfulAtbStub()
        loadSuccessfulExiStub()

        let expect = expectation(description: "Unsuccessfult atb does not update store")
        testee.load(shouldRefreshAtb: false) {
            XCTAssertFalse(self.mockStatisticsStore.hasInstallStatistics)
            XCTAssertNil(self.mockStatisticsStore.atb)
            expect.fulfill()
        }

        waitForExpectations(timeout: 10, handler: nil)
    }

    func testWhenLoadHasUnsuccessfulExtiThenStoreNotUpdated() {

        loadSuccessfulAtbStub()
        loadUnsuccessfulExiStub()

        let expect = expectation(description: "Unsuccessful exti does not update store")
        testee.load(shouldRefreshAtb: false) {
            XCTAssertFalse(self.mockStatisticsStore.hasInstallStatistics)
            XCTAssertNil(self.mockStatisticsStore.atb)
            expect.fulfill()
        }

        waitForExpectations(timeout: 10, handler: nil)
    }

    func testWhenSearchRefreshHasSuccessfulAtbRequestThenSearchRetentionAtbUpdated() {

        mockStatisticsStore.atb = "atb"
        mockStatisticsStore.searchRetentionAtb = "retentionatb"
        loadSuccessfulAtbStub()

        let expect = expectation(description: "Successful atb updates retention store")
        testee.refreshSearchRetentionAtb {
            XCTAssertEqual(self.mockStatisticsStore.atb, "atb")
            XCTAssertEqual(self.mockStatisticsStore.searchRetentionAtb, "v77-5")
            expect.fulfill()
        }

        waitForExpectations(timeout: 5, handler: nil)
    }
    
    func testWhenAppRefreshHasSuccessfulAtbRequestThenAppRetentionAtbUpdated() {
        
        mockStatisticsStore.atb = "atb"
        mockStatisticsStore.appRetentionAtb = "retentionatb"
        loadSuccessfulAtbStub()
        
        let expect = expectation(description: "Successful atb updates retention store")
        testee.refreshAppRetentionAtb {
            XCTAssertEqual(self.mockStatisticsStore.atb, "atb")
            XCTAssertEqual(self.mockStatisticsStore.appRetentionAtb, "v77-5")
            expect.fulfill()
        }
        
        waitForExpectations(timeout: 5, handler: nil)
    }

    func testWhenSearchRefreshHasUnsuccessfulAtbRequestThenSearchRetentionAtbNotUpdated() {
        mockStatisticsStore.atb = "atb"
        mockStatisticsStore.searchRetentionAtb = "retentionAtb"
        loadUnsuccessfulAtbStub()

        let expect = expectation(description: "Unsuccessful atb does not update store")
        testee.refreshSearchRetentionAtb {
            XCTAssertEqual(self.mockStatisticsStore.atb, "atb")
            XCTAssertEqual(self.mockStatisticsStore.searchRetentionAtb, "retentionAtb")
            expect.fulfill()
        }

        waitForExpectations(timeout: 5, handler: nil)
    }
    
    func testWhenAppRefreshHasUnsuccessfulAtbRequestThenSearchRetentionAtbNotUpdated() {
        mockStatisticsStore.atb = "atb"
        mockStatisticsStore.appRetentionAtb = "retentionAtb"
        loadUnsuccessfulAtbStub()
        
        let expect = expectation(description: "Unsuccessful atb does not update store")
        testee.refreshAppRetentionAtb {
            XCTAssertEqual(self.mockStatisticsStore.atb, "atb")
            XCTAssertEqual(self.mockStatisticsStore.appRetentionAtb, "retentionAtb")
            expect.fulfill()
        }
        
        waitForExpectations(timeout: 5, handler: nil)
    }

    func testWhenInstallStatisticsRequestedThenInstallPixelIsFired() {
        loadSuccessfulAtbStub()
        loadSuccessfulExiStub()

        let testExpectation = expectation(description: "refresh complete")
        testee.refreshAppRetentionAtb {
            Thread.sleep(forTimeInterval: 0.1)
            testExpectation.fulfill()
        }

        wait(for: [testExpectation], timeout: 10.0)
        XCTAssertTrue(pixelKitMock.actualFireCalls.contains { $0.pixel.name == Pixel.Event.appInstall.name })
    }

    func loadSuccessfulAtbStub(version: String? = nil) {
        stub(condition: isHost(URL.atb.host!)) { _ in
            if let version {
                let json = "{\"version\":\"\(version)\"}".data(using: .utf8)!
                return HTTPStubsResponse(data: json, statusCode: 200, headers: nil)
            }

            let path = OHPathForFile("MockFiles/atb.json", type(of: self))!
            return fixture(filePath: path, status: 200, headers: nil)
        }
    }

    func loadSuccessfulUpdateAtbStub() {
        stub(condition: isHost(URL.atb.host!)) { _ in
            let path = OHPathForFile("MockFiles/atb-with-update.json", type(of: self))!
            return fixture(filePath: path, status: 200, headers: nil)
        }
    }

    func loadUnsuccessfulAtbStub() {
        stub(condition: isHost(URL.atb.host!)) { _ in
            let path = OHPathForFile("MockFiles/invalid.json", type(of: self))!
            return fixture(filePath: path, status: 400, headers: nil)
        }
    }

    func loadSuccessfulExiStub() {
        stub(condition: isPath(URL.makeExtiURL(atb: "", isPad: false).path)) { _ -> HTTPStubsResponse in
            let path = OHPathForFile("MockFiles/empty", type(of: self))!
            return fixture(filePath: path, status: 200, headers: nil)
        }
    }

    func loadUnsuccessfulExiStub() {
        stub(condition: isPath(URL.makeExtiURL(atb: "", isPad: false).path)) { _ -> HTTPStubsResponse in
            let path = OHPathForFile("MockFiles/empty", type(of: self))!
            return fixture(filePath: path, status: 400, headers: nil)
        }
    }

    // MARK: - Duck.ai ATB Tests

    func testWhenDuckAIRefreshHasSuccessfulAtbRequestThenDuckAIRetentionAtbUpdated() {
        // Given
        mockStatisticsStore.atb = "atb"
        mockStatisticsStore.searchRetentionAtb = "searchretentionatb"
        mockStatisticsStore.duckAIRetentionAtb = "retentionatb"

        // When
        loadSuccessfulAtbStub()

        let expect = expectation(description: "Successful atb updates retention store")
        testee.refreshRetentionAtbOnDuckAIPromptSubmission {
            // Then
            XCTAssertEqual(self.mockStatisticsStore.atb, "atb")
            XCTAssertEqual(self.mockStatisticsStore.searchRetentionAtb, "v77-5")
            XCTAssertEqual(self.mockStatisticsStore.duckAIRetentionAtb, "v77-5")
            expect.fulfill()
        }

        waitForExpectations(timeout: 1, handler: nil)
    }

    func testWhenDuckAIRefreshHasSuccessfulUpdateAtbRequestThenDuckAIRetentionAtbUpdated() {
        // Given
        mockStatisticsStore.atb = "atb"
        mockStatisticsStore.searchRetentionAtb = "searchretentionatb"
        mockStatisticsStore.duckAIRetentionAtb = "retentionatb"

        // When
        loadSuccessfulUpdateAtbStub()

        let expect = expectation(description: "Successful atb updates retention store")
        testee.refreshRetentionAtbOnDuckAIPromptSubmission {
            // Then
            XCTAssertEqual(self.mockStatisticsStore.atb, "v20-1")
            XCTAssertEqual(self.mockStatisticsStore.searchRetentionAtb, "v77-5")
            XCTAssertEqual(self.mockStatisticsStore.duckAIRetentionAtb, "v77-5")
            expect.fulfill()
        }

        waitForExpectations(timeout: 1, handler: nil)
    }

    func testWhenDuckAIRefreshHasUnsuccessfulAtbRequestThenDuckAIRetentionAtbNotUpdated() {
        // Given
        mockStatisticsStore.atb = "atb"
        mockStatisticsStore.searchRetentionAtb = "searchretentionatb"
        mockStatisticsStore.duckAIRetentionAtb = "retentionAtb"

        // When
        loadUnsuccessfulAtbStub()

        let expect = expectation(description: "Unsuccessful atb does not update store")
        testee.refreshRetentionAtbOnDuckAIPromptSubmission {
            // Then
            XCTAssertEqual(self.mockStatisticsStore.atb, "atb")
            XCTAssertEqual(self.mockStatisticsStore.searchRetentionAtb, "searchretentionatb")
            XCTAssertEqual(self.mockStatisticsStore.duckAIRetentionAtb, "retentionAtb")
            expect.fulfill()
        }

        waitForExpectations(timeout: 1, handler: nil)
    }

    func testWhenDuckAIRefreshHappensButNotInstalledThenRetentionSegmentationNotified() {
        // When
        loadSuccessfulAtbStub()
        loadSuccessfulExiStub()

        let testExpectation = expectation(description: "refresh complete")
        testee.refreshRetentionAtbOnDuckAIPromptSubmission {
            // Then
            testExpectation.fulfill()
        }
        wait(for: [testExpectation], timeout: 10.0)
        XCTAssertFalse(mockUsageSegmentation.atbs.isEmpty)
    }

    func testWhenDuckAIRefreshHappens_ThenRetentionSegmentationNotified() {
        // Given
        mockStatisticsStore.atb = "atb"
        mockStatisticsStore.searchRetentionAtb = "searchretentionatb"
        mockStatisticsStore.duckAIRetentionAtb = "retentionatb"

        // When
        loadSuccessfulAtbStub()

        let testExpectation = expectation(description: "refresh complete")
        testee.refreshRetentionAtbOnDuckAIPromptSubmission {
            // Then
            testExpectation.fulfill()
        }
        wait(for: [testExpectation], timeout: 1)
        XCTAssertFalse(mockUsageSegmentation.atbs.isEmpty)
    }

    func testWhenDuckAIRefreshHappensAndReturningUser_ThenRetentionSegmentationNotified() {
        // Given
        mockStatisticsStore.variant = "ru"
        mockStatisticsStore.atb = "v101-1"
        mockStatisticsStore.searchRetentionAtb = "v101-2"
        mockStatisticsStore.duckAIRetentionAtb = "v101-2"

        // When
        loadSuccessfulAtbStub()

        let testExpectation = expectation(description: "refresh complete")
        testee.refreshRetentionAtbOnDuckAIPromptSubmission {
            // Then
            testExpectation.fulfill()
        }
        wait(for: [testExpectation], timeout: 1)
        XCTAssertTrue(mockUsageSegmentation.atbs[0].installAtb.isReturningUser)
    }

    func testWhenDuckAIRefreshHappens_ThenAIChatExperimentPixelsFired() {
        // Given
        mockStatisticsStore.atb = "atb"
        mockStatisticsStore.duckAIRetentionAtb = "retentionatb"

        // When
        loadSuccessfulAtbStub()

        let testExpectation = expectation(description: "refresh complete")
        testee.refreshRetentionAtbOnDuckAIPromptSubmission {
            // Then
            testExpectation.fulfill()
        }
        wait(for: [testExpectation], timeout: 1)
        XCTAssertTrue(fireNewAIPromptExperimentPixelsCalled)
    }

}
