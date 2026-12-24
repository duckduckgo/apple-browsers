//
//  StatisticsLoaderTests.swift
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
import PixelExperimentKit
import PrivacyConfig
@testable import PixelKit
@testable import DuckDuckGo_Privacy_Browser

class StatisticsLoaderTests: XCTestCase {

    private var mockAttributionsPixelHandler: MockAttributionsPixelHandler!
    private var mockStatisticsStore: StatisticsStore!
    private var testee: StatisticsLoader!
    private var fireAppRetentionExperimentPixelsCalled = false
    private var fireSearchExperimentPixelsCalled = false
    private var fireDuckAISearchExperimentPixelsCalled = false
    private var fireSearchOnlyExperimentPixelsCallCount = 0
    private var fireSearchByReasonExperimentPixelsCallCount = 0
    private var fireAppUseByReasonExperimentPixelsCallCount = 0
    private var fireAppRetentionExperimentPixelsCallCount = 0
    private var fireAIPromptByReasonExperimentPixelsCallCount = 0
    private var fireNewAIPromptExperimentPixelsCalled = false
    private var appUseDaysExperimentMetric: AppUseDaysExperimentMetricMock!
    var pixelKit: PixelKit! = PixelKit(dryRun: true,
                                       appVersion: "1.0.0",
                                       defaultHeaders: [:],
                                       defaults: UserDefaults(),
                                       fireRequest: { _, _, _, _, _, _ in })

    override func setUp() {
        PixelKit.setSharedForTesting(pixelKit: pixelKit)

        mockAttributionsPixelHandler = MockAttributionsPixelHandler()
        mockStatisticsStore = MockStatisticsStore()
        appUseDaysExperimentMetric = AppUseDaysExperimentMetricMock()
        testee = StatisticsLoader(statisticsStore: mockStatisticsStore,
                                  attributionPixelHandler: mockAttributionsPixelHandler,
                                  dockCustomization: DockCustomizerMock(),
                                  fireAppRetentionExperimentPixels: {
                                      self.fireAppRetentionExperimentPixelsCalled = true
                                      self.fireAppRetentionExperimentPixelsCallCount += 1
                                  },
                                  fireSearchExperimentPixels: { self.fireSearchExperimentPixelsCalled = true },
                                  fireSearchOnlyExperimentPixels: { self.fireSearchOnlyExperimentPixelsCallCount += 1 },
                                  fireSearchByReasonExperimentPixels: { self.fireSearchByReasonExperimentPixelsCallCount += 1 },
                                  fireAppUseByReasonExperimentPixels: { self.fireAppUseByReasonExperimentPixelsCallCount += 1 },
                                  fireAIPromptByReasonExperimentPixels: { self.fireAIPromptByReasonExperimentPixelsCallCount += 1 },
                                  fireDuckAISearchExperimentPixels: { self.fireDuckAISearchExperimentPixelsCalled = true },
                                  fireNewAIPromptExperimentPixels: { self.fireNewAIPromptExperimentPixelsCalled = true },
                                  appUseDaysExperimentMetric: appUseDaysExperimentMetric)
    }

    override func tearDown() {
        PixelKit.tearDown()
        HTTPStubs.removeAllStubs()
        mockStatisticsStore = nil
        mockAttributionsPixelHandler = nil
        appUseDaysExperimentMetric = nil
        testee = nil
        fireAppRetentionExperimentPixelsCalled = false
        fireSearchExperimentPixelsCalled = false
        fireDuckAISearchExperimentPixelsCalled = false
        fireSearchOnlyExperimentPixelsCallCount = 0
        fireSearchByReasonExperimentPixelsCallCount = 0
        fireAppUseByReasonExperimentPixelsCallCount = 0
        fireAppRetentionExperimentPixelsCallCount = 0
        fireAIPromptByReasonExperimentPixelsCallCount = 0
        fireNewAIPromptExperimentPixelsCalled = false
        pixelKit = nil
    }

    func testRefreshRetentionAtbOnNavigationFiresClientOSDistributionPixelRegardlessOfInputs() {
        let configurations: [(isSearch: Bool, isDuckAI: Bool)] = [
            (isSearch: true, isDuckAI: false),
            (isSearch: true, isDuckAI: true),
            (isSearch: false, isDuckAI: true)
        ]

        for configuration in configurations {
            var firedPixelNames: [String] = []
            // Fresh defaults per configuration so the monthly client pixel isn't deduped across iterations.
            let capturingPixelKit = PixelKit(dryRun: false,
                                             appVersion: "1.0.0",
                                             defaultHeaders: [:],
                                             defaults: UserDefaults(suiteName: "test_\(UUID().uuidString)")!,
                                             fireRequest: { name, _, _, _, _, onComplete in
                                                 firedPixelNames.append(name)
                                                 onComplete(true, nil)
                                             })
            PixelKit.setSharedForTesting(pixelKit: capturingPixelKit)

            mockStatisticsStore.atb = "atb"
            mockStatisticsStore.searchRetentionAtb = "retentionatb"
            mockStatisticsStore.variant = "test"
            loadSuccessfulUpdateAtbStub()

            let expect = expectation(description: "\(#function) isSearch:\(configuration.isSearch) isDuckAI:\(configuration.isDuckAI)")
            testee.refreshRetentionAtbOnNavigation(isSearch: configuration.isSearch, isDuckAI: configuration.isDuckAI) {
                expect.fulfill()
            }
            waitForExpectations(timeout: 5)

            XCTAssertTrue(firedPixelNames.contains { $0.hasPrefix("os_distribution_client_major_version_") },
                          "Expected MAU OS-distribution pixel for isSearch:\(configuration.isSearch) isDuckAI:\(configuration.isDuckAI). Fired: \(firedPixelNames)")
        }
    }

    func testRefreshRetentionAtbOnNavigationFiresStandardAndDailySerpPixelWithDailyRateLimited() {
        // GIVEN
        let firstExpectation = expectation(description: #function)
        var firedPixelNames: [String] = []
        let capturingPixelKit = PixelKit(
            dryRun: false,
            appVersion: "1.0.0",
            defaultHeaders: [:],
            defaults: UserDefaults(suiteName: "test_\(UUID().uuidString)")!,
            fireRequest: { name, _, _, _, _, onComplete in
                firedPixelNames.append(name)
                onComplete(true, nil)
            }
        )
        PixelKit.setSharedForTesting(pixelKit: capturingPixelKit)

        mockStatisticsStore.atb = "atb"
        mockStatisticsStore.searchRetentionAtb = "retentionatb"
        mockStatisticsStore.variant = "test"
        loadSuccessfulUpdateAtbStub()

        // WHEN
        testee.refreshRetentionAtbOnNavigation(isSearch: true, isDuckAI: false) {
            firstExpectation.fulfill()
        }
        wait(for: [firstExpectation], timeout: 5)

        // THEN
        XCTAssertEqual(firedPixelNames.filter { $0 == "m_mac_navigation_search" }.count, 1)
        XCTAssertEqual(firedPixelNames.filter { $0 == "m_mac_navigation_search_daily" }.count, 1)
    }

    func testRefreshSearchRetentionAtbFiresSearchesOSDistributionPixel() {
        var firedPixelNames: [String] = []
        let capturingPixelKit = PixelKit(dryRun: false,
                                         appVersion: "1.0.0",
                                         defaultHeaders: [:],
                                         defaults: UserDefaults(suiteName: "test_\(UUID().uuidString)")!,
                                         fireRequest: { name, _, _, _, _, onComplete in
                                             firedPixelNames.append(name)
                                             onComplete(true, nil)
                                         })
        PixelKit.setSharedForTesting(pixelKit: capturingPixelKit)

        mockStatisticsStore.atb = "atb"
        mockStatisticsStore.variant = "test"
        loadSuccessfulUpdateAtbStub()

        let expect = expectation(description: #function)
        testee.refreshSearchRetentionAtb {
            expect.fulfill()
        }
        waitForExpectations(timeout: 5)

        XCTAssertTrue(firedPixelNames.contains { $0.hasPrefix("os_distribution_searches_major_version_") },
                      "Expected searches OS-distribution pixel. Fired: \(firedPixelNames)")
    }

    func testRefreshDuckAIRetentionAtbDoesNotFireSearchesOSDistributionPixel() {
        var firedPixelNames: [String] = []
        let capturingPixelKit = PixelKit(dryRun: false,
                                         appVersion: "1.0.0",
                                         defaultHeaders: [:],
                                         defaults: UserDefaults(suiteName: "test_\(UUID().uuidString)")!,
                                         fireRequest: { name, _, _, _, _, onComplete in
                                             firedPixelNames.append(name)
                                             onComplete(true, nil)
                                         })
        PixelKit.setSharedForTesting(pixelKit: capturingPixelKit)

        mockStatisticsStore.atb = "atb"
        mockStatisticsStore.variant = "test"
        loadSuccessfulUpdateAtbStub()

        let expect = expectation(description: #function)
        testee.refreshDuckAIRetentionAtb {
            expect.fulfill()
        }
        waitForExpectations(timeout: 5)

        // The searches pixel is emitted once via refreshSearchRetentionAtb on the prompt path,
        // so refreshDuckAIRetentionAtb must NOT also fire it (that would double-count one prompt).
        XCTAssertFalse(firedPixelNames.contains { $0.hasPrefix("os_distribution_searches_major_version_") },
                       "refreshDuckAIRetentionAtb must not fire the searches pixel. Fired: \(firedPixelNames)")
    }

    func testRefreshRetentionAtbOnDuckAiPromptSubmissionFiresExactlyOneSearchesOSDistributionPixel() {
        var firedPixelNames: [String] = []
        let capturingPixelKit = PixelKit(dryRun: false,
                                         appVersion: "1.0.0",
                                         defaultHeaders: [:],
                                         defaults: UserDefaults(suiteName: "test_\(UUID().uuidString)")!,
                                         fireRequest: { name, _, _, _, _, onComplete in
                                             firedPixelNames.append(name)
                                             onComplete(true, nil)
                                         })
        PixelKit.setSharedForTesting(pixelKit: capturingPixelKit)

        mockStatisticsStore.atb = "atb"
        mockStatisticsStore.variant = "test"
        loadSuccessfulUpdateAtbStub()

        let expect = expectation(description: #function)
        testee.refreshRetentionAtbOnDuckAiPromptSubmition {
            expect.fulfill()
        }
        waitForExpectations(timeout: 5)

        XCTAssertEqual(firedPixelNames.filter { $0.hasPrefix("os_distribution_searches_major_version_") }.count, 1,
                       "A Duck.ai prompt must fire exactly one searches OS-distribution pixel. Fired: \(firedPixelNames)")
    }

    func testWhenSearchRefreshHasSuccessfulUpdateAtbRequestThenSearchRetentionAtbUpdated() {

        mockStatisticsStore.atb = "atb"
        mockStatisticsStore.searchRetentionAtb = "retentionatb"
        mockStatisticsStore.variant = "test"
        loadSuccessfulUpdateAtbStub()

        let expect = expectation(description: "Successful atb updates retention store")
        testee.refreshSearchRetentionAtb {
            XCTAssertEqual(self.mockStatisticsStore.atb, "v20-1")
            XCTAssertEqual(self.mockStatisticsStore.searchRetentionAtb, "v77-5")
            XCTAssertNil(self.mockStatisticsStore.variant)
            expect.fulfill()
        }

        waitForExpectations(timeout: 1, handler: nil)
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

        waitForExpectations(timeout: 1, handler: nil)
    }

    func testWhenLoadHasSuccessfulAtbAndExtiRequestsThenStoreUpdatedWithVariant() {

        loadSuccessfulAtbStub()
        loadSuccessfulExiStub()

        let expect = expectation(description: "Successful atb and exti updates store")
        testee.load {
            XCTAssertTrue(self.mockStatisticsStore.hasInstallStatistics)
            XCTAssertEqual(self.mockStatisticsStore.atb, "v77-5")
            expect.fulfill()
        }

        waitForExpectations(timeout: 1, handler: nil)
    }

    func testWhenLoadHasUnsuccessfulAtbThenStoreNotUpdated() {

        loadUnsuccessfulAtbStub()
        loadSuccessfulExiStub()

        let expect = expectation(description: "Unsuccessful atb does not update store")
        testee.load {
            XCTAssertFalse(self.mockStatisticsStore.hasInstallStatistics)
            XCTAssertNil(self.mockStatisticsStore.atb)
            expect.fulfill()
        }

        waitForExpectations(timeout: 1, handler: nil)
    }

    func testWhenLoadHasUnsuccessfulExtiThenStoreNotUpdated() {

        loadSuccessfulAtbStub()
        loadUnsuccessfulExiStub()

        let expect = expectation(description: "Unsuccessful exti does not update store")
        testee.load {
            XCTAssertFalse(self.mockStatisticsStore.hasInstallStatistics)
            XCTAssertNil(self.mockStatisticsStore.atb)
            expect.fulfill()
        }

        waitForExpectations(timeout: 1, handler: nil)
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

        waitForExpectations(timeout: 1, handler: nil)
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

        waitForExpectations(timeout: 1, handler: nil)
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

        waitForExpectations(timeout: 1, handler: nil)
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

        waitForExpectations(timeout: 1, handler: nil)
    }

    func testWhenSearchRefreshCompletesThenLastAppRetentionRequestDateNotUpdated() {
        mockStatisticsStore.atb = "atb"
        mockStatisticsStore.appRetentionAtb = "retentionAtb"
        mockStatisticsStore.searchRetentionAtb = "retentionAtb"
        loadSuccessfulAtbStub()
        XCTAssertFalse(self.mockStatisticsStore.isAppRetentionFiredToday)

        let expect = expectation(description: "Search retention atb does not update lastAppRetentionRequestDate")
        testee.refreshSearchRetentionAtb {
            XCTAssertNil(self.mockStatisticsStore.lastAppRetentionRequestDate)
            XCTAssertFalse(self.mockStatisticsStore.isAppRetentionFiredToday)
            expect.fulfill()
        }

        waitForExpectations(timeout: 1, handler: nil)
    }

    func testWhenAppRefreshCompletesThenLastAppRetentionRequestDateUpdated() {
        mockStatisticsStore.atb = "atb"
        mockStatisticsStore.appRetentionAtb = "retentionAtb"
        mockStatisticsStore.searchRetentionAtb = "retentionAtb"
        loadSuccessfulAtbStub()
        XCTAssertFalse(self.mockStatisticsStore.isAppRetentionFiredToday)

        let expect = expectation(description: "App retention atb updates lastAppRetentionRequestDate")
        testee.refreshAppRetentionAtb {
            XCTAssertNotNil(self.mockStatisticsStore.lastAppRetentionRequestDate)
            XCTAssertTrue(self.mockStatisticsStore.isAppRetentionFiredToday)
            expect.fulfill()
        }

        waitForExpectations(timeout: 1, handler: nil)
    }

    func testWhenAppRefreshFailsThenLastAppRetentionRequestDateNotUpdated() {
        mockStatisticsStore.atb = "atb"
        mockStatisticsStore.appRetentionAtb = "retentionAtb"
        mockStatisticsStore.searchRetentionAtb = "retentionAtb"
        loadUnsuccessfulAtbStub()
        XCTAssertFalse(self.mockStatisticsStore.isAppRetentionFiredToday)

        let expect = expectation(description: "Unsuccessful App retention atb does not update lastAppRetentionRequestDate")
        testee.refreshAppRetentionAtb {
            XCTAssertNil(self.mockStatisticsStore.lastAppRetentionRequestDate)
            XCTAssertFalse(self.mockStatisticsStore.isAppRetentionFiredToday)
            expect.fulfill()
        }

        waitForExpectations(timeout: 1, handler: nil)
    }

    func testWhenRefreshRetentionAtbIsPerformedForSearchThenSearchRetentionAtbRequested() {
        mockStatisticsStore.appRetentionAtb = "appRetentionAtb"
        mockStatisticsStore.searchRetentionAtb = "searchRetentionAtb"
        loadSuccessfulUpdateAtbStub()

        let expect = expectation(description: "Search retention ATB requested")
        testee.refreshRetentionAtbOnNavigation(isSearch: true, isDuckAI: false) {
            XCTAssertEqual(self.mockStatisticsStore.atb, "v20-1")
            XCTAssertEqual(self.mockStatisticsStore.searchRetentionAtb, "v77-5")
            XCTAssertTrue(self.fireSearchExperimentPixelsCalled)
            expect.fulfill()
        }

        waitForExpectations(timeout: 1, handler: nil)
    }

    // Disabled, app retention ATB is not currently used
    func testWhenRefreshRetentionAtbIsPerformedForNavigationThenAppRetentionAtbRequested() {
        mockStatisticsStore.atb = "atb"
        mockStatisticsStore.appRetentionAtb = "appRetentionAtb"
        mockStatisticsStore.searchRetentionAtb = "searchRetentionAtb"
        loadSuccessfulUpdateAtbStub()

        let expect = expectation(description: "App retention ATB requested")
        testee.refreshRetentionAtbOnNavigation(isSearch: false, isDuckAI: false) {
            XCTAssertEqual(self.mockStatisticsStore.atb, "v20-1")
            XCTAssertEqual(self.mockStatisticsStore.appRetentionAtb, "v77-5")
            XCTAssertEqual(self.mockStatisticsStore.searchRetentionAtb, "searchRetentionAtb")
            XCTAssertTrue(self.mockStatisticsStore.isAppRetentionFiredToday)
            XCTAssertTrue(self.fireAppRetentionExperimentPixelsCalled)
            XCTAssertEqual(self.appUseDaysExperimentMetric.recordAppUseCallCount, 1)
            XCTAssertFalse(self.fireSearchExperimentPixelsCalled)
            expect.fulfill()
        }

        waitForExpectations(timeout: 1, handler: nil)
    }

    func testWhenRefreshRetentionAtbIsPerformedTwiceADayThenAppRetentionAtbNotRequested() {
        mockStatisticsStore.atb = "atb"
        mockStatisticsStore.appRetentionAtb = "appRetentionAtb"
        mockStatisticsStore.searchRetentionAtb = "searchRetentionAtb"
        mockStatisticsStore.lastAppRetentionRequestDate = Date()
        loadSuccessfulUpdateAtbStub()

        let expect = expectation(description: "App retention ATB not requested")
        testee.refreshRetentionAtbOnNavigation(isSearch: false, isDuckAI: false) {
            XCTAssertEqual(self.mockStatisticsStore.atb, "atb")
            XCTAssertEqual(self.mockStatisticsStore.appRetentionAtb, "appRetentionAtb")
            XCTAssertEqual(self.mockStatisticsStore.searchRetentionAtb, "searchRetentionAtb")
            XCTAssertTrue(self.mockStatisticsStore.isAppRetentionFiredToday)
            XCTAssertTrue(self.fireAppRetentionExperimentPixelsCalled)
            XCTAssertEqual(self.appUseDaysExperimentMetric.recordAppUseCallCount, 1)
            XCTAssertFalse(self.fireSearchExperimentPixelsCalled)
            expect.fulfill()
        }

        waitForExpectations(timeout: 1, handler: nil)
    }

    func testWhenRefreshRetentionAtbIsPerformedForNonSearchAndNoInstallStatisticsExistThenAtbRequested() {
        loadSuccessfulUpdateAtbStub()

        let expect = expectation(description: "App retention ATB requested")
        testee.refreshRetentionAtbOnNavigation(isSearch: false, isDuckAI: false) {
            XCTAssertEqual(self.mockStatisticsStore.atb, "v20-1")
            XCTAssertEqual(self.mockStatisticsStore.appRetentionAtb, "v77-5")
            XCTAssertNil(self.mockStatisticsStore.searchRetentionAtb)
            XCTAssertTrue(self.mockStatisticsStore.isAppRetentionFiredToday)
            XCTAssertTrue(self.fireAppRetentionExperimentPixelsCalled)
            XCTAssertFalse(self.fireSearchExperimentPixelsCalled)
            expect.fulfill()
        }

        waitForExpectations(timeout: 1, handler: nil)
    }

    func testWhenLoadHasSuccessfulAtbThenAttributionPixelShouldFire() {
        // GIVEN
        loadSuccessfulAtbStub()
        let expect = expectation(description: #function)
        XCTAssertFalse(mockAttributionsPixelHandler.didCallFireInstallationAttributionPixel)

        // WHEN
        testee.load {
            expect.fulfill()
        }

        // THEN
        waitForExpectations(timeout: 1, handler: nil)
        XCTAssertTrue(mockAttributionsPixelHandler.didCallFireInstallationAttributionPixel)
    }

    func testWhenLoadHasUnsuccessfulAtbThenAttributionPixelShouldNotFire() {
        // GIVEN
        loadUnsuccessfulAtbStub()
        let expect = expectation(description: #function)
        XCTAssertFalse(mockAttributionsPixelHandler.didCallFireInstallationAttributionPixel)

        testee.load {
            expect.fulfill()
        }

        // THEN
        waitForExpectations(timeout: 1, handler: nil)
        XCTAssertFalse(mockAttributionsPixelHandler.didCallFireInstallationAttributionPixel)
    }

    func testWhenLoadHasSuccessfulAtbSubsequentlyThenAttributionPixelShouldNotFire() {
        // GIVEN
        loadSuccessfulAtbStub()
        let firstATBCallExpectation = XCTestExpectation(description: "First ATB call")
        let secondATBCallExpectation = XCTestExpectation(description: "Second ATB call")
        testee.load { firstATBCallExpectation.fulfill() }
        wait(for: [firstATBCallExpectation], timeout: 1.0)
        XCTAssertTrue(mockAttributionsPixelHandler.didCallFireInstallationAttributionPixel)
        XCTAssertEqual(mockAttributionsPixelHandler.fireInstallationAttributionPixelCount, 1)

        // WHEN
        testee.load { secondATBCallExpectation.fulfill() }

        // THEN
        wait(for: [secondATBCallExpectation], timeout: 1.0)
        XCTAssertEqual(mockAttributionsPixelHandler.fireInstallationAttributionPixelCount, 1)
    }

    func loadSuccessfulAtbStub() {
        stub(condition: isHost(URL.initialAtb.host!)) { _ in
            let path = OHPathForFile("atb.json", type(of: self))!
            return fixture(filePath: path, status: 200, headers: nil)
        }
    }

    func loadSuccessfulUpdateAtbStub() {
        stub(condition: isHost(URL.initialAtb.host!)) { _ in
            let path = OHPathForFile("atb-with-update.json", type(of: self))!
            return fixture(filePath: path, status: 200, headers: nil)
        }
    }

    func loadUnsuccessfulAtbStub() {
        stub(condition: isHost(URL.initialAtb.host!)) { _ in
            let path = OHPathForFile("invalid.json", type(of: self))!
            return fixture(filePath: path, status: 400, headers: nil)
        }
    }

    func loadSuccessfulExiStub() {
        stub(condition: isPath(URL.exti(forAtb: "").path)) { _ -> HTTPStubsResponse in
            let path = OHPathForFile("empty", type(of: self))!
            return fixture(filePath: path, status: 200, headers: nil)
        }
    }

    func loadUnsuccessfulExiStub() {
        stub(condition: isPath(URL.exti(forAtb: "").path)) { _ -> HTTPStubsResponse in
            let path = OHPathForFile("empty", type(of: self))!
            return fixture(filePath: path, status: 400, headers: nil)
        }
    }

    func testWhenDuckAIRefreshHasSuccessfulAtbRequestThenDuckAIRetentionAtbUpdated() {
        mockStatisticsStore.atb = "atb"
        mockStatisticsStore.duckAIRetentionAtb = "retentionAtb"
        loadSuccessfulAtbStub()

        let expect = expectation(description: "Successful DuckAI atb updates retention store")
        testee.refreshDuckAIRetentionAtb {
            XCTAssertEqual(self.mockStatisticsStore.duckAIRetentionAtb, "v77-5")
            expect.fulfill()
        }

        waitForExpectations(timeout: 1, handler: nil)
    }

    func testWhenDuckAIRefreshHasUnsuccessfulAtbRequestThenDuckAIRetentionAtbNotUpdated() {
        mockStatisticsStore.atb = "atb"
        mockStatisticsStore.duckAIRetentionAtb = "retentionAtb"
        loadUnsuccessfulAtbStub()

        let expect = expectation(description: "Unsuccessful DuckAI atb does not update store")
        testee.refreshDuckAIRetentionAtb {
            XCTAssertEqual(self.mockStatisticsStore.duckAIRetentionAtb, "retentionAtb")
            expect.fulfill()
        }

        waitForExpectations(timeout: 1, handler: nil)
    }

    func testWhenDuckAIRefreshCalledWithoutInstallStatisticsThenInstallStatisticsRequested() {
        mockStatisticsStore.atb = nil
        mockStatisticsStore.duckAIRetentionAtb = nil
        loadSuccessfulAtbStub()
        loadSuccessfulExiStub()

        let expect = expectation(description: "DuckAI refresh triggers install statistics")
        testee.refreshDuckAIRetentionAtb {
            XCTAssertTrue(self.mockStatisticsStore.hasInstallStatistics)
            expect.fulfill()
        }

        waitForExpectations(timeout: 1, handler: nil)
    }

    func testWhenDuckAIRefreshHappens_ThenAIChatExperimentPixelsFired() {
        mockStatisticsStore.atb = "atb"
        mockStatisticsStore.duckAIRetentionAtb = "retentionAtb"
        loadSuccessfulAtbStub()

        let expect = expectation(description: "DuckAI refresh fires AI chat experiment pixels")
        testee.refreshDuckAIRetentionAtb {
            XCTAssertTrue(self.fireNewAIPromptExperimentPixelsCalled)
            expect.fulfill()
        }

        waitForExpectations(timeout: 1, handler: nil)
    }

    func testWhenSearchNavigation_ThenSearchOnlyExperimentPixelsFiredOnce() {
        mockStatisticsStore.atb = "atb"
        mockStatisticsStore.searchRetentionAtb = "searchRetentionAtb"
        loadSuccessfulUpdateAtbStub()

        let expect = expectation(description: #function)
        testee.refreshRetentionAtbOnNavigation(isSearch: true, isDuckAI: false) {
            expect.fulfill()
        }
        waitForExpectations(timeout: 1, handler: nil)

        XCTAssertEqual(fireSearchOnlyExperimentPixelsCallCount, 1)
    }

    func testWhenDuckAINavigationOrPrompt_ThenSearchOnlyExperimentPixelsNotFired() {
        mockStatisticsStore.atb = "atb"
        mockStatisticsStore.searchRetentionAtb = "searchRetentionAtb"
        mockStatisticsStore.duckAIRetentionAtb = "duckAIRetentionAtb"
        loadSuccessfulUpdateAtbStub()

        let navigation = expectation(description: "Duck.ai navigation")
        testee.refreshRetentionAtbOnNavigation(isSearch: true, isDuckAI: true) {
            navigation.fulfill()
        }
        let prompt = expectation(description: "Duck.ai prompt")
        testee.refreshRetentionAtbOnDuckAiPromptSubmition {
            prompt.fulfill()
        }
        waitForExpectations(timeout: 1, handler: nil)

        XCTAssertTrue(fireDuckAISearchExperimentPixelsCalled)
        XCTAssertEqual(fireSearchOnlyExperimentPixelsCallCount, 0)
    }

    func testWhenSearchNavigation_ThenPerReasonSearchFiredOnce_AndAppUseAlongsideTheDefault() {
        mockStatisticsStore.atb = "atb"
        mockStatisticsStore.searchRetentionAtb = "searchRetentionAtb"
        loadSuccessfulUpdateAtbStub()

        let expect = expectation(description: #function)
        testee.refreshRetentionAtbOnNavigation(isSearch: true, isDuckAI: false) {
            expect.fulfill()
        }
        waitForExpectations(timeout: 1, handler: nil)

        XCTAssertEqual(fireSearchByReasonExperimentPixelsCallCount, 1)
        XCTAssertGreaterThan(fireAppRetentionExperimentPixelsCallCount, 0)
        XCTAssertEqual(fireAppUseByReasonExperimentPixelsCallCount, fireAppRetentionExperimentPixelsCallCount)
        XCTAssertEqual(fireAIPromptByReasonExperimentPixelsCallCount, 0)
    }

    func testWhenNonSearchNavigation_ThenPerReasonAppUseFired_AndNoPerReasonSearch() {
        mockStatisticsStore.atb = "atb"
        mockStatisticsStore.appRetentionAtb = "appRetentionAtb"
        loadSuccessfulUpdateAtbStub()

        let expect = expectation(description: #function)
        testee.refreshRetentionAtbOnNavigation(isSearch: false, isDuckAI: false) {
            expect.fulfill()
        }
        waitForExpectations(timeout: 1, handler: nil)

        XCTAssertEqual(fireAppUseByReasonExperimentPixelsCallCount, 1)
        XCTAssertEqual(fireAppRetentionExperimentPixelsCallCount, 1)
        XCTAssertEqual(fireSearchByReasonExperimentPixelsCallCount, 0)
        XCTAssertEqual(fireSearchOnlyExperimentPixelsCallCount, 0)
    }

    func testWhenDuckAIPromptSubmitted_ThenPerReasonSearchAndAIPromptFiredOnce() {
        mockStatisticsStore.atb = "atb"
        mockStatisticsStore.searchRetentionAtb = "searchRetentionAtb"
        mockStatisticsStore.duckAIRetentionAtb = "duckAIRetentionAtb"
        loadSuccessfulUpdateAtbStub()

        let expect = expectation(description: #function)
        testee.refreshRetentionAtbOnDuckAiPromptSubmition {
            expect.fulfill()
        }
        waitForExpectations(timeout: 1, handler: nil)

        XCTAssertEqual(fireSearchByReasonExperimentPixelsCallCount, 1)
        XCTAssertEqual(fireAIPromptByReasonExperimentPixelsCallCount, 1)
        XCTAssertEqual(fireSearchOnlyExperimentPixelsCallCount, 0)
    }

    func testWhenDuckAIPromptSubmitted_ThenDuckAIScopedSearchExperimentPixelsFired() {
        mockStatisticsStore.atb = "atb"
        mockStatisticsStore.searchRetentionAtb = "searchRetentionAtb"
        mockStatisticsStore.duckAIRetentionAtb = "duckAIRetentionAtb"
        loadSuccessfulUpdateAtbStub()

        // A Duck.ai prompt fires the search experiment metric via the Duck.ai-scoped path, which excludes
        // experiments already running so their search definition doesn't shift mid-flight. It must NOT go
        // through the generic fireSearchExperimentPixels, which would count Duck.ai for every active experiment.
        let expect = expectation(description: "DuckAI prompt submission fires the Duck.ai-scoped search experiment pixels")
        testee.refreshRetentionAtbOnDuckAiPromptSubmition {
            XCTAssertTrue(self.fireDuckAISearchExperimentPixelsCalled)
            XCTAssertFalse(self.fireSearchExperimentPixelsCalled)
            XCTAssertEqual(self.mockStatisticsStore.searchRetentionAtb, "v77-5")
            XCTAssertEqual(self.mockStatisticsStore.duckAIRetentionAtb, "v77-5")
            expect.fulfill()
        }

        waitForExpectations(timeout: 1, handler: nil)
    }

    func testWhenDuckAIPromptSubmittedWithoutInstallStatisticsThenRetentionAtbsUpdated() {
        loadSuccessfulUpdateAtbStub()

        let expect = expectation(description: "DuckAI prompt submission refreshes both retention ATBs after loading install statistics")
        testee.refreshRetentionAtbOnDuckAiPromptSubmition {
            XCTAssertEqual(self.mockStatisticsStore.searchRetentionAtb, "v77-5")
            XCTAssertEqual(self.mockStatisticsStore.duckAIRetentionAtb, "v77-5")
            expect.fulfill()
        }

        waitForExpectations(timeout: 1, handler: nil)
    }

    func testFireSearchExperimentPixelsForDuckAIEligibleExperiments_FiresForAllActiveExperiments() {
        // GIVEN two freshly enrolled experiments (day 0 fires the 0...0 window)
        var firedEventNames = [String]()
        let flagger = MockFeatureFlagger()
        flagger.allActiveExperiments = [
            "experimentA": ExperimentData(parentID: "parent", cohortID: "control", enrollmentDate: Date()),
            "experimentB": ExperimentData(parentID: "parent", cohortID: "control", enrollmentDate: Date())
        ]
        PixelKit.configureExperimentKit(
            featureFlagger: flagger,
            eventTracker: ExperimentEventTracker(store: MockExperimentActionPixelStore()),
            fire: { event, _, _ in firedEventNames.append(event.name) }
        )

        // WHEN
        StatisticsLoader.fireSearchExperimentPixelsForDuckAIEligibleExperiments(featureFlagger: flagger)

        // THEN both experiments count the Duck.ai prompt as search
        XCTAssertTrue(firedEventNames.contains { $0.contains("experimentA") })
        XCTAssertTrue(firedEventNames.contains { $0.contains("experimentB") })
    }

    func testWhenDuckAIRefreshCalledWhileAnotherIsInProgressThenSecondCallIsIgnored() {
        mockStatisticsStore.atb = "atb"
        mockStatisticsStore.duckAIRetentionAtb = "retentionAtb"
        loadSuccessfulAtbStub()

        // Simulate an ongoing request
        testee.isDuckAIRetentionRequestInProgress = true

        let expect = expectation(description: "Second DuckAI refresh call is ignored")
        testee.refreshDuckAIRetentionAtb {
            // The refresh should be ignored, so no update should occur
            XCTAssertEqual(self.mockStatisticsStore.duckAIRetentionAtb, "retentionAtb")
            expect.fulfill()
        }

        waitForExpectations(timeout: 1, handler: nil)
    }

    func testWhenSearchRefreshCalledWhileAnotherIsInProgressThenSecondCallIsIgnored() {
        mockStatisticsStore.atb = "atb"
        mockStatisticsStore.searchRetentionAtb = "retentionAtb"
        loadSuccessfulAtbStub()

        // Simulate an ongoing request
        testee.isSearchRetentionRequestInProgress = true

        let expect = expectation(description: "Second Search refresh call is ignored")
        testee.refreshSearchRetentionAtb {
            // The refresh should be ignored, so no update should occur
            XCTAssertEqual(self.mockStatisticsStore.searchRetentionAtb, "retentionAtb")
            expect.fulfill()
        }

        waitForExpectations(timeout: 1, handler: nil)
    }
}

private final class AppUseDaysExperimentMetricMock: AppUseDaysExperimentMetricProtocol {
    private(set) var recordAppUseCallCount = 0

    func recordAppUse() {
        recordAppUseCallCount += 1
    }
}
