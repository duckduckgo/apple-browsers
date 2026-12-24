//
//  BrokerProfileJobTests.swift
//
//  Copyright © 2024 DuckDuckGo. All rights reserved.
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

@testable import DataBrokerProtectionCore
import DataBrokerProtectionCoreTestsUtils
import XCTest

final class BrokerProfileJobTests: XCTestCase {
    lazy var mockOptOutQueryData: [BrokerProfileQueryData] = {
        let brokerId: Int64 = 1

        let mockNilPreferredRunDateQueryData = Array(1...10).map {
            BrokerProfileQueryData.mock(preferredRunDate: nil, optOutJobData: [BrokerProfileQueryData.createOptOutJobData(extractedProfileId: Int64($0), brokerId: brokerId, profileQueryId: Int64($0), preferredRunDate: nil)])
        }
        let mockPastQueryData = Array(1...10).map {
            BrokerProfileQueryData.mock(preferredRunDate: .nowMinus(hours: $0), optOutJobData: [BrokerProfileQueryData.createOptOutJobData(extractedProfileId: Int64($0), brokerId: brokerId, profileQueryId: Int64($0), preferredRunDate: .nowMinus(hours: $0))])
        }
        let mockFutureQueryData = Array(1...10).map {
            BrokerProfileQueryData.mock(preferredRunDate: .nowPlus(hours: $0), optOutJobData: [BrokerProfileQueryData.createOptOutJobData(extractedProfileId: Int64($0), brokerId: brokerId, profileQueryId: Int64($0), preferredRunDate: .nowPlus(hours: $0))])
        }

        return mockNilPreferredRunDateQueryData + mockPastQueryData + mockFutureQueryData
    }()

    lazy var mockScanQueryData: [BrokerProfileQueryData] = {
        let mockNilPreferredRunDateQueryData = Array(1...10).map { _ in
            BrokerProfileQueryData.mock(preferredRunDate: nil)
        }
        let mockPastQueryData = Array(1...10).map {
            BrokerProfileQueryData.mock(preferredRunDate: .nowMinus(hours: $0))
        }
        let mockFutureQueryData = Array(1...10).map {
            BrokerProfileQueryData.mock(preferredRunDate: .nowPlus(hours: $0))
        }

        return mockNilPreferredRunDateQueryData + mockPastQueryData + mockFutureQueryData
    }()

    // MARK: - Lifecycle Tests

    func testWhenFetchingBrokerProfileQueryDataFails_ThenJobCompletesWithNoOutput() async {
        let delegate = MockBrokerProfileJobStatusReportingDelegate()
        let database = MockDatabase()
        let mockDependencies = MockBrokerProfileJobDependencies()
        mockDependencies.database = database

        database.fetchAllBrokerProfileQueryDataError = NSError(domain: "pir.test.error", code: 0, userInfo: nil)

        let job = BrokerProfileJob(dataBrokerID: 1,
                                   jobType: .all,
                                   showWebView: false,
                                   statusReportingDelegate: delegate,
                                   jobDependencies: mockDependencies)

        let expectation = XCTestExpectation(description: "Job should finish")
        job.completionBlock = {
            expectation.fulfill()
        }

        job.start()
        // Uses an extended timeout to allow for WebKit to warm up
        await fulfillment(of: [expectation], timeout: 15)

        XCTAssertTrue(job.isFinished)
        XCTAssertTrue(database.scanEvents.isEmpty)
        XCTAssertTrue(database.optOutEvents.isEmpty)
    }

    func testWhenScanDataIsPresent_ThenScanEventsAreCreated() async {
        let delegate = MockBrokerProfileJobStatusReportingDelegate()
        let database = MockDatabase()
        let mockDependencies = MockBrokerProfileJobDependencies()
        mockDependencies.database = database

        database.brokerProfileQueryDataToReturn = [
            .init(dataBroker: .mock(withId: 1), profileQuery: .mock, scanJobData: .mock(withBrokerId: 1))
        ]

        let job = BrokerProfileJob(dataBrokerID: 1,
                                   jobType: .all,
                                   showWebView: false,
                                   statusReportingDelegate: delegate,
                                   jobDependencies: mockDependencies)

        let expectation = XCTestExpectation(description: "Job should finish")
        job.completionBlock = {
            expectation.fulfill()
        }

        job.start()
        // Uses an extended timeout to allow for WebKit to warm up
        await fulfillment(of: [expectation], timeout: 15)

        XCTAssertTrue(job.isFinished)
        XCTAssertTrue(database.scanEvents.contains(where: { $0.type == .scanStarted }))
        XCTAssertTrue(database.scanEvents.contains(where: { $0.type == .noMatchFound }))
        XCTAssertTrue(database.optOutEvents.isEmpty)
    }

    func testWhenUnauthenticatedUserHasSubscriptionRequiredBroker_thenJobCompletesWithNoOutput() async {
        let delegate = MockBrokerProfileJobStatusReportingDelegate()
        let database = MockDatabase()
        let mockDependencies = MockBrokerProfileJobDependencies()
        mockDependencies.database = database
        mockDependencies.isAuthenticatedUserProvider = { false }

        let brokerId: Int64 = 1
        database.brokerProfileQueryDataToReturn = [
            makeBrokerProfileQueryData(
                brokerId: brokerId,
                profileQueryId: 1,
                dataBroker: makeSubscriptionRequiredBroker(id: brokerId),
                scanJobData: .mock(withBrokerId: brokerId)
            )
        ]

        let job = BrokerProfileJob(dataBrokerID: brokerId,
                                   jobType: .scheduledScan,
                                   showWebView: false,
                                   statusReportingDelegate: delegate,
                                   jobDependencies: mockDependencies)

        let expectation = XCTestExpectation(description: "Job should finish")
        job.completionBlock = {
            expectation.fulfill()
        }

        job.start()
        await fulfillment(of: [expectation], timeout: 15)

        XCTAssertTrue(job.isFinished)
        XCTAssertFalse(mockDependencies.mockScanRunner.wasScanCalled)
        XCTAssertFalse(mockDependencies.mockOptOutRunner.wasOptOutCalled)
        XCTAssertTrue(database.scanEvents.isEmpty)
        XCTAssertTrue(database.optOutEvents.isEmpty)
    }

    func testWhenAuthenticatedUserHasSubscriptionRequiredBroker_thenScanEventsAreCreated() async {
        let delegate = MockBrokerProfileJobStatusReportingDelegate()
        let database = MockDatabase()
        let mockDependencies = MockBrokerProfileJobDependencies()
        mockDependencies.database = database
        mockDependencies.isAuthenticatedUserProvider = { true }

        let brokerId: Int64 = 1
        database.brokerProfileQueryDataToReturn = [
            makeBrokerProfileQueryData(
                brokerId: brokerId,
                profileQueryId: 1,
                dataBroker: makeSubscriptionRequiredBroker(id: brokerId),
                scanJobData: .mock(withBrokerId: brokerId)
            )
        ]

        let job = BrokerProfileJob(dataBrokerID: brokerId,
                                   jobType: .scheduledScan,
                                   showWebView: false,
                                   statusReportingDelegate: delegate,
                                   jobDependencies: mockDependencies)

        let expectation = XCTestExpectation(description: "Job should finish")
        job.completionBlock = {
            expectation.fulfill()
        }

        job.start()
        await fulfillment(of: [expectation], timeout: 15)

        XCTAssertTrue(job.isFinished)
        XCTAssertTrue(mockDependencies.mockScanRunner.wasScanCalled)
        XCTAssertFalse(mockDependencies.mockOptOutRunner.wasOptOutCalled)
        XCTAssertTrue(database.scanEvents.contains(where: { $0.type == .scanStarted }))
        XCTAssertTrue(database.scanEvents.contains(where: { $0.type == .noMatchFound }))
        XCTAssertTrue(database.optOutEvents.isEmpty)
    }

    func testWhenSigningKeyIsRevoked_thenNoScansOrOptOutsRun() async {
        let delegate = MockBrokerProfileJobStatusReportingDelegate()
        let database = MockDatabase()
        let privacyConfig = PrivacyConfigurationManagingMock()
        privacyConfig.setRevokedBundleSigningKeyIDs(PrivacyConfigurationManagingMock.builtInBundleSigningKeyIDs)
        let mockDependencies = MockBrokerProfileJobDependencies()
        mockDependencies.database = database
        mockDependencies.privacyConfig = privacyConfig
        mockDependencies.dataBrokerProtectionSettings = DataBrokerProtectionSettings(defaults: UserDefaults(suiteName: "BrokerProfileJobTests.\(UUID().uuidString)")!)

        let brokerId: Int64 = 1
        database.brokerProfileQueryDataToReturn = [
            makeBrokerProfileQueryData(
                brokerId: brokerId,
                profileQueryId: 1,
                dataBroker: makeSubscriptionRequiredBroker(id: brokerId),
                scanJobData: .mock(withBrokerId: brokerId)
            )
        ]

        let job = BrokerProfileJob(dataBrokerID: brokerId,
                                   jobType: .all,
                                   showWebView: false,
                                   statusReportingDelegate: delegate,
                                   jobDependencies: mockDependencies)

        let expectation = XCTestExpectation(description: "Job should finish")
        job.completionBlock = {
            expectation.fulfill()
        }

        job.start()
        await fulfillment(of: [expectation], timeout: 15)

        XCTAssertTrue(job.isFinished)
        XCTAssertFalse(mockDependencies.mockScanRunner.wasScanCalled)
        XCTAssertFalse(mockDependencies.mockOptOutRunner.wasOptOutCalled)
        XCTAssertTrue(database.scanEvents.isEmpty)
        XCTAssertTrue(database.optOutEvents.isEmpty)
    }

    func testWhenOptOutDataIsPresent_ThenOptOutEventsAreCreated() async {
        let delegate = MockBrokerProfileJobStatusReportingDelegate()
        let database = MockDatabase()
        let mockDependencies = MockBrokerProfileJobDependencies()
        mockDependencies.database = database

        let config = DataBrokerScheduleConfig(retryError: 1000, confirmOptOutScan: 1000, maintenanceScan: 1000, maxAttempts: -1)

        let brokerId: Int64 = 1
        let profileQueryId: Int64 = 1
        let extractedProfileId: Int64 = 1
        let currentPreferredRunDate = Date()

        let mockDataBroker = DataBroker(id: brokerId,
                                        name: "databroker",
                                        url: "databroker.com",
                                        steps: [Step](),
                                        version: "1.0",
                                        schedulingConfig: config,
                                        optOutUrl: "",
                                        eTag: "",
                                        removedAt: nil)
        let mockProfileQuery = ProfileQuery(id: profileQueryId, firstName: "a", lastName: "b", city: "c", state: "d", birthYear: 1222)

        let historyEvents = [HistoryEvent(extractedProfileId: extractedProfileId, brokerId: brokerId, profileQueryId: profileQueryId, type: .optOutRequested)]
        let mockScanOperation = ScanJobData(brokerId: brokerId, profileQueryId: profileQueryId, preferredRunDate: currentPreferredRunDate, historyEvents: historyEvents)

        let extractedProfileSaved = ExtractedProfile(id: 1, name: "Some name", profileUrl: "abc")

        let optOutData = [OptOutJobData.mock(with: extractedProfileSaved)]

        let mockBrokerProfileQuery = BrokerProfileQueryData(dataBroker: mockDataBroker,
                                                            profileQuery: mockProfileQuery,
                                                            scanJobData: mockScanOperation,
                                                            optOutJobData: optOutData)
        database.brokerProfileQueryDataToReturn = [mockBrokerProfileQuery]

        let job = BrokerProfileJob(dataBrokerID: 1,
                                   jobType: .all,
                                   showWebView: false,
                                   statusReportingDelegate: delegate,
                                   jobDependencies: mockDependencies)

        let expectation = XCTestExpectation(description: "Job should finish")
        job.completionBlock = {
            expectation.fulfill()
        }

        job.start()
        // Uses an extended timeout to allow for WebKit to warm up
        await fulfillment(of: [expectation], timeout: 15)

        XCTAssertTrue(job.isFinished)
        XCTAssertTrue(database.scanEvents.contains(where: { $0.type == .scanStarted }))
        XCTAssertTrue(database.scanEvents.contains(where: { $0.type == .noMatchFound }))
        XCTAssertTrue(database.optOutEvents.contains(where: { $0.type == .optOutStarted }))
        XCTAssertTrue(database.optOutEvents.contains(where: { $0.type == .optOutRequested }))
        XCTAssertTrue(database.optOutEvents.contains(where: { $0.type == .optOutConfirmed }))
    }

    func testWhenScanJobErrors_thenErrorContextIncludesScanIdentifiers() async {
        let delegate = CompletedJobIdentifierCapturingDelegate()
        let database = MockDatabase()
        let mockDependencies = MockBrokerProfileJobDependencies()
        mockDependencies.database = database
        mockDependencies.mockScanRunner.shouldScanThrow = true

        let brokerId: Int64 = 7
        let profileQueryId: Int64 = 11
        database.brokerProfileQueryDataToReturn = [
            makeBrokerProfileQueryData(
                brokerId: brokerId,
                profileQueryId: profileQueryId,
                scanJobData: .init(brokerId: brokerId, profileQueryId: profileQueryId, preferredRunDate: .now, historyEvents: [])
            )
        ]

        let job = BrokerProfileJob(dataBrokerID: brokerId,
                                   jobType: .all,
                                   showWebView: false,
                                   statusReportingDelegate: delegate,
                                   jobDependencies: mockDependencies)

        let expectation = XCTestExpectation(description: "Job should finish")
        job.completionBlock = {
            expectation.fulfill()
        }

        job.start()
        await fulfillment(of: [expectation], timeout: 15)

        XCTAssertTrue(delegate.successIdentifiers.isEmpty)
        XCTAssertEqual(delegate.errorIdentifiers.count, 1)
        XCTAssertEqual(delegate.errorIdentifiers.first?.brokerId, brokerId)
        XCTAssertEqual(delegate.errorIdentifiers.first?.profileQueryId, profileQueryId)
        XCTAssertNil(delegate.errorIdentifiers.first?.extractedProfileId)
        XCTAssertEqual(delegate.errorIdentifiers.first?.stepType, .scan)
    }

    func testWhenScanExceedsConfiguredTimeout_thenReportsJobTimeout() async {
        let delegate = MockBrokerProfileJobStatusReportingDelegate()
        let database = MockDatabase()
        let mockDependencies = MockBrokerProfileJobDependencies()
        mockDependencies.database = database
        mockDependencies.executionConfig = BrokerJobExecutionConfig(intervalBetweenSameBrokerJobs: 0,
                                                                     scanJobTimeout: 0.01)
        mockDependencies.mockScanRunner.scanHandler = {
            try await Task.sleep(nanoseconds: 60_000_000_000)
            return []
        }

        let brokerId: Int64 = 31
        database.brokerProfileQueryDataToReturn = [
            .init(dataBroker: .mock(withId: brokerId),
                  profileQuery: .mock,
                  scanJobData: .mock(withBrokerId: brokerId))
        ]
        let job = BrokerProfileJob(dataBrokerID: brokerId,
                                   jobType: .scheduledScan,
                                   showWebView: false,
                                   statusReportingDelegate: delegate,
                                   jobDependencies: mockDependencies)

        await run(job)

        XCTAssertEqual(delegate.operationErrors.first as? DataBrokerProtectionError, .jobTimeout)
    }

    func testWhenJobIsCancelledWhileScanIsRunning_thenJobFinishesWithoutRunningRemainingScans() async {
        let delegate = MockBrokerProfileJobStatusReportingDelegate()
        let database = MockDatabase()
        let mockDependencies = MockBrokerProfileJobDependencies()
        mockDependencies.database = database
        mockDependencies.executionConfig = BrokerJobExecutionConfig(intervalBetweenSameBrokerJobs: 0)

        let brokerId: Int64 = 41
        database.brokerProfileQueryDataToReturn = [1, 2].map { profileQueryId in
            makeBrokerProfileQueryData(brokerId: brokerId,
                                       profileQueryId: profileQueryId,
                                       scanJobData: ScanJobData(brokerId: brokerId, profileQueryId: profileQueryId, historyEvents: []))
        }

        let job = BrokerProfileJob(dataBrokerID: brokerId,
                                   jobType: .manualScan,
                                   showWebView: false,
                                   statusReportingDelegate: delegate,
                                   jobDependencies: mockDependencies)

        // Over-fulfilling fails the test, so a second scan after cancellation is caught.
        let scanStarted = XCTestExpectation(description: "Scan started")
        scanStarted.assertForOverFulfill = true
        mockDependencies.mockScanRunner.scanHandler = { [weak job] in
            scanStarted.fulfill()
            while let job, !job.isCancelled {
                try await Task.sleep(nanoseconds: 1_000_000)
            }
            return []
        }

        let finished = XCTestExpectation(description: "Job should finish")
        job.completionBlock = {
            finished.fulfill()
        }

        job.start()
        await fulfillment(of: [scanStarted], timeout: 15)
        XCTAssertTrue(job.isExecuting)
        XCTAssertFalse(job.isFinished)

        job.cancel()
        await fulfillment(of: [finished], timeout: 15)

        XCTAssertTrue(job.isCancelled)
        XCTAssertTrue(job.isFinished)
        XCTAssertFalse(job.isExecuting)
    }

    func testWhenOptOutExceedsConfiguredTimeout_thenReportsJobTimeout() async {
        let delegate = MockBrokerProfileJobStatusReportingDelegate()
        let database = MockDatabase()
        let mockDependencies = MockBrokerProfileJobDependencies()
        mockDependencies.database = database
        mockDependencies.executionConfig = BrokerJobExecutionConfig(intervalBetweenSameBrokerJobs: 0,
                                                                     optOutJobTimeout: 0.01)
        mockDependencies.mockOptOutRunner.optOutHandler = {
            try await Task.sleep(nanoseconds: 60_000_000_000)
        }

        let brokerId: Int64 = 37
        let profileQueryId: Int64 = 43
        let extractedProfile = ExtractedProfile(id: 41,
                                                name: "Some name",
                                                profileUrl: "abc",
                                                identifier: "abc")
        database.brokerProfileQueryDataToReturn = [
            .init(dataBroker: .mock(withId: brokerId),
                  profileQuery: makeProfileQuery(id: profileQueryId),
                  scanJobData: .init(brokerId: brokerId,
                                     profileQueryId: profileQueryId,
                                     historyEvents: []),
                  optOutJobData: [.mock(with: extractedProfile,
                                        brokerId: brokerId,
                                        profileQueryId: profileQueryId)])
        ]
        let job = BrokerProfileJob(dataBrokerID: brokerId,
                                   jobType: .optOut,
                                   showWebView: false,
                                   statusReportingDelegate: delegate,
                                   jobDependencies: mockDependencies)

        await run(job)

        XCTAssertEqual(delegate.operationErrors.first as? DataBrokerProtectionError, .jobTimeout)
    }

    func testWhenOptOutJobCompletes_thenSuccessContextIncludesOptOutIdentifiers() async {
        let delegate = CompletedJobIdentifierCapturingDelegate()
        let database = MockDatabase()
        let mockDependencies = MockBrokerProfileJobDependencies()
        mockDependencies.database = database

        let brokerId: Int64 = 13
        let profileQueryId: Int64 = 17
        let extractedProfileId: Int64 = 19
        let extractedProfile = ExtractedProfile(id: extractedProfileId, name: "Some name", profileUrl: "abc", identifier: "abc")
        let optOutData = [OptOutJobData.mock(with: extractedProfile, brokerId: brokerId, profileQueryId: profileQueryId)]

        database.brokerProfileQueryDataToReturn = [
            makeBrokerProfileQueryData(
                brokerId: brokerId,
                profileQueryId: profileQueryId,
                scanJobData: .init(brokerId: brokerId, profileQueryId: profileQueryId, historyEvents: []),
                optOutJobData: optOutData
            )
        ]

        let job = BrokerProfileJob(dataBrokerID: brokerId,
                                   jobType: .optOut,
                                   showWebView: false,
                                   statusReportingDelegate: delegate,
                                   jobDependencies: mockDependencies)

        let expectation = XCTestExpectation(description: "Job should finish")
        job.completionBlock = {
            expectation.fulfill()
        }

        job.start()
        await fulfillment(of: [expectation], timeout: 15)

        XCTAssertEqual(delegate.successIdentifiers.count, 1)
        XCTAssertEqual(delegate.successIdentifiers.first?.brokerId, brokerId)
        XCTAssertEqual(delegate.successIdentifiers.first?.profileQueryId, profileQueryId)
        XCTAssertEqual(delegate.successIdentifiers.first?.extractedProfileId, extractedProfileId)
        XCTAssertEqual(delegate.successIdentifiers.first?.stepType, .optOut)
        XCTAssertTrue(delegate.errorIdentifiers.isEmpty)
    }

    func testWhenOptOutJobIsSkipped_thenNoSuccessContextIsReported() async {
        let delegate = CompletedJobIdentifierCapturingDelegate()
        let database = MockDatabase()
        let mockDependencies = MockBrokerProfileJobDependencies()
        mockDependencies.database = database

        let brokerId: Int64 = 23
        let profileQueryId: Int64 = 29
        let skippedProfile = ExtractedProfile(id: 31,
                                              name: "Skipped profile",
                                              profileUrl: "skipped.example",
                                              removedDate: Date(),
                                              identifier: "skipped.example")
        let optOutData = [OptOutJobData.mock(with: skippedProfile, brokerId: brokerId, profileQueryId: profileQueryId)]

        database.brokerProfileQueryDataToReturn = [
            makeBrokerProfileQueryData(
                brokerId: brokerId,
                profileQueryId: profileQueryId,
                scanJobData: .init(brokerId: brokerId, profileQueryId: profileQueryId, historyEvents: []),
                optOutJobData: optOutData
            )
        ]

        let job = BrokerProfileJob(dataBrokerID: brokerId,
                                   jobType: .optOut,
                                   showWebView: false,
                                   statusReportingDelegate: delegate,
                                   jobDependencies: mockDependencies)

        let expectation = XCTestExpectation(description: "Job should finish")
        job.completionBlock = {
            expectation.fulfill()
        }

        job.start()
        await fulfillment(of: [expectation], timeout: 15)

        XCTAssertTrue(delegate.successIdentifiers.isEmpty)
        XCTAssertTrue(delegate.errorIdentifiers.isEmpty)
    }

    // MARK: - Freemium Maintenance Scan Filtering Tests

    func testWhenFreeScheduledScanContainsMaintenanceScan_thenScanIsNotRun() async {
        await assertFreeMaintenanceScanDoesNotRun(jobType: .scheduledScan)
    }

    func testWhenFreeManualScanContainsMaintenanceScan_thenScanIsNotRun() async {
        await assertFreeMaintenanceScanDoesNotRun(jobType: .manualScan)
    }

    func testWhenFreeScheduledScanContainsNonMaintenanceScans_thenScanJobsRun() async {
        let delegate = CompletedJobIdentifierCapturingDelegate()
        let database = MockDatabase()
        let mockDependencies = MockBrokerProfileJobDependencies()
        mockDependencies.database = database
        mockDependencies.isAuthenticatedUserProvider = { false }

        let now = Date()
        let brokerId: Int64 = 31
        let initialProfileQueryId: Int64 = 1
        let retryProfileQueryId: Int64 = 2
        let confirmOptOutProfileQueryId: Int64 = 3
        let otherProfileQueryId: Int64 = 4

        database.brokerProfileQueryDataToReturn = [
            makeBrokerProfileQueryData(
                brokerId: brokerId,
                profileQueryId: initialProfileQueryId,
                scanJobData: makeScanJobData(brokerId: brokerId, profileQueryId: initialProfileQueryId, preferredRunDate: now)
            ),
            makeBrokerProfileQueryData(
                brokerId: brokerId,
                profileQueryId: retryProfileQueryId,
                scanJobData: makeScanJobData(
                    brokerId: brokerId,
                    profileQueryId: retryProfileQueryId,
                    preferredRunDate: now,
                    historyEvents: [HistoryEvent.mock(type: .error(error: DataBrokerProtectionError.unknown("Test error")))]
                )
            ),
            makeBrokerProfileQueryData(
                brokerId: brokerId,
                profileQueryId: confirmOptOutProfileQueryId,
                scanJobData: makeScanJobData(
                    brokerId: brokerId,
                    profileQueryId: confirmOptOutProfileQueryId,
                    preferredRunDate: now,
                    historyEvents: [HistoryEvent.mock(type: .optOutRequested)]
                )
            ),
            makeBrokerProfileQueryData(
                brokerId: brokerId,
                profileQueryId: otherProfileQueryId,
                scanJobData: makeScanJobData(
                    brokerId: brokerId,
                    profileQueryId: otherProfileQueryId,
                    preferredRunDate: now,
                    historyEvents: [HistoryEvent.mock(type: .scanStarted)]
                )
            )
        ]

        let job = BrokerProfileJob(dataBrokerID: brokerId,
                                   jobType: .scheduledScan,
                                   priorityDate: now,
                                   showWebView: false,
                                   statusReportingDelegate: delegate,
                                   jobDependencies: mockDependencies)

        await run(job)

        XCTAssertTrue(hasScanStarted(in: database.scanEvents, brokerId: brokerId, profileQueryId: initialProfileQueryId))
        XCTAssertTrue(hasScanStarted(in: database.scanEvents, brokerId: brokerId, profileQueryId: retryProfileQueryId))
        XCTAssertTrue(hasScanStarted(in: database.scanEvents, brokerId: brokerId, profileQueryId: confirmOptOutProfileQueryId))
        XCTAssertTrue(hasScanStarted(in: database.scanEvents, brokerId: brokerId, profileQueryId: otherProfileQueryId))
        XCTAssertEqual(database.scanEvents.filter { $0.type == .scanStarted }.count, 4)
        XCTAssertEqual(delegate.successIdentifiers.count, 4)
    }

    func testWhenAuthenticatedScheduledScanContainsMaintenanceScan_thenScanJobRuns() async {
        let delegate = CompletedJobIdentifierCapturingDelegate()
        let database = MockDatabase()
        let mockDependencies = MockBrokerProfileJobDependencies()
        mockDependencies.database = database
        mockDependencies.isAuthenticatedUserProvider = { true }

        let now = Date()
        let brokerId: Int64 = 41
        let profileQueryId: Int64 = 1
        database.brokerProfileQueryDataToReturn = [
            makeBrokerProfileQueryData(
                brokerId: brokerId,
                profileQueryId: profileQueryId,
                scanJobData: makeMaintenanceScanJobData(brokerId: brokerId, profileQueryId: profileQueryId, preferredRunDate: now)
            )
        ]

        let job = BrokerProfileJob(dataBrokerID: brokerId,
                                   jobType: .scheduledScan,
                                   priorityDate: now,
                                   showWebView: false,
                                   statusReportingDelegate: delegate,
                                   jobDependencies: mockDependencies)

        await run(job)

        XCTAssertTrue(mockDependencies.mockScanRunner.wasScanCalled)
        XCTAssertTrue(hasScanStarted(in: database.scanEvents, brokerId: brokerId, profileQueryId: profileQueryId))
        XCTAssertEqual(delegate.successIdentifiers.count, 1)
    }

    func testWhenJobErrors_thenIsFreeScanIsComputedOnceAndForwardedToErrorDelegate() async {
        let delegate = CompletedJobIdentifierCapturingDelegate()
        let database = MockDatabase()
        let mockDependencies = MockBrokerProfileJobDependencies()
        let authCounter = AuthenticationCallCounter(isAuthenticated: false)
        mockDependencies.database = database
        mockDependencies.isAuthenticatedUserProvider = { await authCounter.isAuthenticatedUser() }
        mockDependencies.mockOptOutRunner.shouldOptOutThrow = { _ in true }

        let now = Date()
        let brokerId: Int64 = 43
        let profileQueryId: Int64 = 1
        let extractedProfileId: Int64 = 2
        let extractedProfile = ExtractedProfile(id: extractedProfileId, name: "Some name", profileUrl: "abc", identifier: "abc")
        let optOutData = [OptOutJobData.mock(with: extractedProfile, brokerId: brokerId, profileQueryId: profileQueryId, preferredRunDate: now)]

        database.brokerProfileQueryDataToReturn = [
            makeBrokerProfileQueryData(
                brokerId: brokerId,
                profileQueryId: profileQueryId,
                scanJobData: makeScanJobData(brokerId: brokerId, profileQueryId: profileQueryId, preferredRunDate: now),
                optOutJobData: optOutData
            )
        ]

        let job = BrokerProfileJob(dataBrokerID: brokerId,
                                   jobType: .optOut,
                                   priorityDate: now,
                                   showWebView: false,
                                   statusReportingDelegate: delegate,
                                   jobDependencies: mockDependencies)

        await run(job)

        let authCallCount = await authCounter.count
        XCTAssertEqual(authCallCount, 1)
        XCTAssertEqual(delegate.errorIsFreeScanValues, [true])
        XCTAssertEqual(delegate.errorIdentifiers.count, 1)
        XCTAssertEqual(delegate.errorIdentifiers.first?.stepType, .optOut)
    }

    // MARK: - Filtering Tests

    func testWhenFilteringOptOutOperationData_thenAllButFuturePreferredRunDateIsReturned() {
        let operationData1 = MockBrokerProfileJob.sortedEligibleJobs(brokerProfileQueriesData: mockOptOutQueryData, jobType: .optOut, priorityDate: nil)
        let operationData2 = MockBrokerProfileJob.sortedEligibleJobs(brokerProfileQueriesData: mockOptOutQueryData, jobType: .optOut, priorityDate: .now)
        let operationData3 = MockBrokerProfileJob.sortedEligibleJobs(brokerProfileQueriesData: mockOptOutQueryData, jobType: .optOut, priorityDate: .distantPast)
        let operationData4 = MockBrokerProfileJob.sortedEligibleJobs(brokerProfileQueriesData: mockOptOutQueryData, jobType: .optOut, priorityDate: .distantFuture)

        XCTAssertEqual(operationData1.count, 30) // all jobs
        XCTAssertEqual(operationData2.count, 20) // nil preferred run date + past jobs
        XCTAssertEqual(operationData3.count, 10) // nil preferred run date jobs
        XCTAssertEqual(operationData4.count, 30) // all jobs
    }

    func testWhenFilteringScanOperationData_thenPreferredRunDatePriorToPriorityDateIsReturned() {
        let operationData1 = MockBrokerProfileJob.sortedEligibleJobs(brokerProfileQueriesData: mockScanQueryData, jobType: .scheduledScan, priorityDate: nil)
        let operationData2 = MockBrokerProfileJob.sortedEligibleJobs(brokerProfileQueriesData: mockScanQueryData, jobType: .manualScan, priorityDate: .now)
        let operationData3 = MockBrokerProfileJob.sortedEligibleJobs(brokerProfileQueriesData: mockScanQueryData, jobType: .scheduledScan, priorityDate: .distantPast)
        let operationData4 = MockBrokerProfileJob.sortedEligibleJobs(brokerProfileQueriesData: mockScanQueryData, jobType: .manualScan, priorityDate: .distantFuture)

        XCTAssertEqual(operationData1.count, 30) // all jobs
        XCTAssertEqual(operationData2.count, 10) // past jobs
        XCTAssertEqual(operationData3.count, 0) // no jobs
        XCTAssertEqual(operationData4.count, 20) // past + future jobs
    }

    func testFilteringAllOperationData() {
        let operationData1 = MockBrokerProfileJob.sortedEligibleJobs(brokerProfileQueriesData: mockOptOutQueryData, jobType: .all, priorityDate: nil)
        let operationData2 = MockBrokerProfileJob.sortedEligibleJobs(brokerProfileQueriesData: mockOptOutQueryData, jobType: .all, priorityDate: .now)
        let operationData3 = MockBrokerProfileJob.sortedEligibleJobs(brokerProfileQueriesData: mockOptOutQueryData, jobType: .all, priorityDate: .distantPast)
        let operationData4 = MockBrokerProfileJob.sortedEligibleJobs(brokerProfileQueriesData: mockOptOutQueryData, jobType: .all, priorityDate: .distantFuture)

        XCTAssertEqual(operationData1.filter { $0 is ScanJobData }.count, 30) // all jobs
        XCTAssertEqual(operationData1.filter { $0 is OptOutJobData }.count, 30) // all jobs
        XCTAssertEqual(operationData1.count, 30+30)

        XCTAssertEqual(operationData2.filter { $0 is ScanJobData }.count, 10) // past jobs
        XCTAssertEqual(operationData2.filter { $0 is OptOutJobData }.count, 20) // nil preferred run date + past jobs
        XCTAssertEqual(operationData2.count, 10+20)

        XCTAssertEqual(operationData3.filter { $0 is ScanJobData }.count, 0) // no jobs
        XCTAssertEqual(operationData3.filter { $0 is OptOutJobData }.count, 10) // nil preferred run date jobs
        XCTAssertEqual(operationData3.count, 0+10)

        XCTAssertEqual(operationData4.filter { $0 is ScanJobData }.count, 20) // past + future jobs
        XCTAssertEqual(operationData4.filter { $0 is OptOutJobData }.count, 30) // all jobs
        XCTAssertEqual(operationData4.count, 20+30)
    }

    func testSortPredicateForBackgroundTasks() {
            let now = Date()

            let jobs: [BrokerJobData] = [
                ScanJobData.mock(historyEvents: [HistoryEvent.mock(type: .matchesFound(count: 1))], preferredRunDate: now.addingTimeInterval(100)), // Maintenance
                OptOutJobData.mock(attemptCount: 10, preferredRunDate: now), // Opt-out
                ScanJobData.mock(historyEvents: [], preferredRunDate: now.addingTimeInterval(-100)), // Initial scan
                ScanJobData.mock(historyEvents: [HistoryEvent.mock(type: .scanStarted)], preferredRunDate: nil), // Other scan
                OptOutJobData.mock(attemptCount: 1, preferredRunDate: now.addingTimeInterval(50)), // Opt-out
                ScanJobData.mock(historyEvents: [HistoryEvent.mock(type: .optOutRequested)], preferredRunDate: now), // Confirm opt-out
                ScanJobData.mock(historyEvents: [HistoryEvent.mock(type: .error(error: DataBrokerProtectionError.unknown("Test error")))], preferredRunDate: now.addingTimeInterval(-50)), // Retry
                OptOutJobData.mock(attemptCount: 5, preferredRunDate: nil), // Opt-out
                ScanJobData.mock(historyEvents: [HistoryEvent.mock(type: .noMatchFound)], preferredRunDate: now.addingTimeInterval(-200)), // Maintenance
                ScanJobData.mock(historyEvents: [], preferredRunDate: nil), // Initial scan
                ScanJobData.mock(historyEvents: [HistoryEvent.mock(type: .error(error: DataBrokerProtectionError.unknown("Test error")))], preferredRunDate: now.addingTimeInterval(200)), // Retry
                ScanJobData.mock(historyEvents: [], preferredRunDate: now) // Initial scan
            ]

            let sorted = jobs.sorted(by: BrokerJobDataComparators.byPriorityForBackgroundTask)

            // 1. Initial scans (sorted by date, nil last)
            XCTAssertEqual((sorted[0] as? ScanJobData)?.scanType(), .initial)
            XCTAssertEqual(sorted[0].preferredRunDate, now.addingTimeInterval(-100))

            XCTAssertEqual((sorted[1] as? ScanJobData)?.scanType(), .initial)
            XCTAssertEqual(sorted[1].preferredRunDate, now)

            XCTAssertEqual((sorted[2] as? ScanJobData)?.scanType(), .initial)
            XCTAssertNil(sorted[2].preferredRunDate)

            // 2. Opt-outs (sorted by attempt count ascending: 1, 5, 10)
            XCTAssertEqual((sorted[3] as? OptOutJobData)?.attemptCount, 1)
            XCTAssertEqual((sorted[4] as? OptOutJobData)?.attemptCount, 5)
            XCTAssertEqual((sorted[5] as? OptOutJobData)?.attemptCount, 10)

            // 3. Confirm opt-out scans
            XCTAssertEqual((sorted[6] as? ScanJobData)?.scanType(), .confirmOptOut)

            // 4. Retry scans (sorted by date)
            XCTAssertEqual((sorted[7] as? ScanJobData)?.scanType(), .retry)
            XCTAssertEqual(sorted[7].preferredRunDate, now.addingTimeInterval(-50))

            XCTAssertEqual((sorted[8] as? ScanJobData)?.scanType(), .retry)
            XCTAssertEqual(sorted[8].preferredRunDate, now.addingTimeInterval(200))

            // 5. Maintenance scans (sorted by date)
            XCTAssertEqual((sorted[9] as? ScanJobData)?.scanType(), .maintenance)
            XCTAssertEqual(sorted[9].preferredRunDate, now.addingTimeInterval(-200))

            XCTAssertEqual((sorted[10] as? ScanJobData)?.scanType(), .maintenance)
            XCTAssertEqual(sorted[10].preferredRunDate, now.addingTimeInterval(100))

            // 6. Other scans
            XCTAssertEqual((sorted[11] as? ScanJobData)?.scanType(), .other)
            XCTAssertNil(sorted[11].preferredRunDate)
        }

    func testOptOutByUserEmail_GivesScanConfirmationPriorityBeforeRetry() {
        let now = Date()
        let jobs: [BrokerJobData] = [
            ScanJobData.mock(historyEvents: [HistoryEvent.mock(type: .error(error: .unknown("failed")))], preferredRunDate: now.addingTimeInterval(-100)),
            ScanJobData.mock(historyEvents: [HistoryEvent.mock(type: .optOutByUserEmail)], preferredRunDate: now)
        ]

        let sorted = jobs.sorted(by: BrokerJobDataComparators.byPriorityForBackgroundTask)

        XCTAssertEqual((sorted[0] as? ScanJobData)?.scanType(), .confirmOptOut)
        XCTAssertEqual(sorted[0].preferredRunDate, now)
        XCTAssertEqual((sorted[1] as? ScanJobData)?.scanType(), .retry)
    }

    func testExcludingOptOutsWithEmailConfirmationBeingHalted() {
        let now = Date()
        let brokerId: Int64 = 1
        let profileQueryId: Int64 = 1
        let extractedProfile = ExtractedProfile.mockWithoutRemovedDate

        let mockDataBroker = DataBroker.mock(withId: brokerId)
        let mockProfileQuery = ProfileQuery.mock

        let optOutWithEmailConfirmationHalted1 = OptOutJobData(
            brokerId: brokerId,
            profileQueryId: profileQueryId,
            createdDate: now,
            preferredRunDate: now,
            historyEvents: [
                HistoryEvent.mock(type: .optOutStarted, date: now.addingTimeInterval(-100)),
                HistoryEvent.mock(type: .optOutSubmittedAndAwaitingEmailConfirmation, date: now)
            ],
            attemptCount: 0,
            extractedProfile: extractedProfile
        )

        let optOutWithEmailConfirmationHalted2 = OptOutJobData(
            brokerId: brokerId,
            profileQueryId: profileQueryId,
            createdDate: now,
            preferredRunDate: now,
            historyEvents: [
                HistoryEvent.mock(type: .optOutSubmittedAndAwaitingEmailConfirmation, date: now.addingTimeInterval(-50))
            ],
            attemptCount: 0,
            extractedProfile: extractedProfile
        )

        let optOutWithoutEmailConfirmationHalted1 = OptOutJobData(
            brokerId: brokerId,
            profileQueryId: profileQueryId,
            createdDate: now,
            preferredRunDate: now,
            historyEvents: [
                HistoryEvent.mock(type: .optOutRequested, date: now)
            ],
            attemptCount: 0,
            extractedProfile: extractedProfile
        )

        let optOutWithoutEmailConfirmationHalted2 = OptOutJobData(
            brokerId: brokerId,
            profileQueryId: profileQueryId,
            createdDate: now,
            preferredRunDate: now,
            historyEvents: [
                HistoryEvent.mock(type: .optOutSubmittedAndAwaitingEmailConfirmation, date: now.addingTimeInterval(-100)),
                HistoryEvent.mock(type: .optOutRequested, date: now)
            ],
            attemptCount: 0,
            extractedProfile: extractedProfile
        )

        let brokerProfileQueryData1 = BrokerProfileQueryData(
            dataBroker: mockDataBroker,
            profileQuery: mockProfileQuery,
            scanJobData: ScanJobData.mock(withBrokerId: brokerId),
            optOutJobData: [optOutWithEmailConfirmationHalted1, optOutWithEmailConfirmationHalted2]
        )

        let brokerProfileQueryData2 = BrokerProfileQueryData(
            dataBroker: mockDataBroker,
            profileQuery: mockProfileQuery,
            scanJobData: ScanJobData.mock(withBrokerId: brokerId),
            optOutJobData: [optOutWithoutEmailConfirmationHalted1, optOutWithoutEmailConfirmationHalted2]
        )

        let allBrokerProfileQueryData = [brokerProfileQueryData1, brokerProfileQueryData2]

        let eligibleJobs = BrokerProfileJob.sortedEligibleJobs(
            brokerProfileQueriesData: allBrokerProfileQueryData,
            jobType: .optOut,
            priorityDate: nil
        )

        let optOutJobs = eligibleJobs.compactMap { $0 as? OptOutJobData }

        XCTAssertEqual(optOutJobs.count, 2, "Should only have 2 opt-out jobs after filtering")

        XCTAssertTrue(optOutJobs.allSatisfy { job in
            if let latestEvent = job.historyEvents.last {
                return latestEvent.type != .optOutSubmittedAndAwaitingEmailConfirmation
            }
            return true
        }, "All remaining jobs should not have optOutSubmittedAndAwaitingEmailConfirmation as their latest event")
    }
}

private extension BrokerProfileJobTests {
    func assertFreeMaintenanceScanDoesNotRun(jobType: JobType) async {
        let delegate = CompletedJobIdentifierCapturingDelegate()
        let database = MockDatabase()
        let mockDependencies = MockBrokerProfileJobDependencies()
        mockDependencies.database = database
        mockDependencies.isAuthenticatedUserProvider = { false }

        let now = Date()
        let brokerId: Int64 = 29
        let profileQueryId: Int64 = 1
        database.brokerProfileQueryDataToReturn = [
            makeBrokerProfileQueryData(
                brokerId: brokerId,
                profileQueryId: profileQueryId,
                scanJobData: makeMaintenanceScanJobData(brokerId: brokerId, profileQueryId: profileQueryId, preferredRunDate: now)
            )
        ]

        let job = BrokerProfileJob(dataBrokerID: brokerId,
                                   jobType: jobType,
                                   priorityDate: now,
                                   showWebView: false,
                                   statusReportingDelegate: delegate,
                                   jobDependencies: mockDependencies)

        await run(job)

        XCTAssertFalse(mockDependencies.mockScanRunner.wasScanCalled)
        XCTAssertFalse(hasScanStarted(in: database.scanEvents, brokerId: brokerId, profileQueryId: profileQueryId))
        XCTAssertTrue(delegate.successIdentifiers.isEmpty)
        XCTAssertTrue(delegate.errorIdentifiers.isEmpty)
    }

    func run(_ job: BrokerProfileJob) async {
        let expectation = XCTestExpectation(description: "Job should finish")
        job.completionBlock = {
            expectation.fulfill()
        }

        job.start()
        await fulfillment(of: [expectation], timeout: 15)
    }

    func makeBrokerProfileQueryData(
        brokerId: Int64,
        profileQueryId: Int64,
        dataBroker: DataBroker? = nil,
        scanJobData: ScanJobData,
        optOutJobData: [OptOutJobData] = []
    ) -> BrokerProfileQueryData {
        BrokerProfileQueryData(
            dataBroker: dataBroker ?? makeBroker(id: brokerId, scanActionType: .click),
            profileQuery: makeProfileQuery(id: profileQueryId),
            scanJobData: scanJobData,
            optOutJobData: optOutJobData
        )
    }

    func makeBroker(id: Int64, scanActionType: ActionType) -> DataBroker {
        DataBroker.mockWithDefaults(
            id: id,
            steps: [
                Step(type: .scan, actions: [MockAction(actionType: scanActionType)])
            ]
        )
    }

    func makeSubscriptionRequiredBroker(id: Int64) -> DataBroker {
        makeBroker(id: id, scanActionType: .generateEmail)
    }

    func makeScanJobData(
        brokerId: Int64,
        profileQueryId: Int64,
        preferredRunDate: Date,
        historyEvents: [HistoryEvent] = []
    ) -> ScanJobData {
        ScanJobData(brokerId: brokerId,
                    profileQueryId: profileQueryId,
                    preferredRunDate: preferredRunDate,
                    historyEvents: historyEvents)
    }

    func makeMaintenanceScanJobData(
        brokerId: Int64,
        profileQueryId: Int64,
        preferredRunDate: Date
    ) -> ScanJobData {
        makeScanJobData(
            brokerId: brokerId,
            profileQueryId: profileQueryId,
            preferredRunDate: preferredRunDate,
            historyEvents: [HistoryEvent.mock(type: .matchesFound(count: 1))]
        )
    }

    func hasScanStarted(in events: [HistoryEvent], brokerId: Int64, profileQueryId: Int64) -> Bool {
        events.contains {
            $0.brokerId == brokerId &&
            $0.profileQueryId == profileQueryId &&
            $0.type == .scanStarted
        }
    }

    func makeProfileQuery(id: Int64) -> ProfileQuery {
        ProfileQuery(id: id, firstName: "A", lastName: "B", city: "C", state: "D", birthYear: 1980)
    }
}

private struct MockAction: Action {
    let id = "mock"
    let actionType: ActionType
    let json: Data? = nil

    func with(json: Data?) -> MockAction {
        MockAction(actionType: actionType)
    }
}

private final class CompletedJobIdentifierCapturingDelegate: BrokerProfileJobStatusReportingDelegate {
    var successIdentifiers: [CompletedJobIdentifier] = []
    var errorIdentifiers: [CompletedJobIdentifier] = []
    var errorIsFreeScanValues: [Bool?] = []

    func dataBrokerOperationDidError(_ error: any Error,
                                     withBrokerURL brokerURL: String?,
                                     version: String?,
                                     identifier: CompletedJobIdentifier?,
                                     dataBrokerParent: String?,
                                     isFreeScan: Bool?) {
        errorIsFreeScanValues.append(isFreeScan)
        if let identifier {
            errorIdentifiers.append(identifier)
        }
    }

    func dataBrokerOperationDidCompleteSuccessfully(withBrokerURL brokerURL: String?,
                                                    version: String?,
                                                    dataBrokerParent: String?,
                                                    identifier: CompletedJobIdentifier) {
        successIdentifiers.append(identifier)
    }
}

private actor AuthenticationCallCounter {
    private(set) var count = 0

    private let isAuthenticated: Bool

    init(isAuthenticated: Bool) {
        self.isAuthenticated = isAuthenticated
    }

    func isAuthenticatedUser() -> Bool {
        count += 1
        return isAuthenticated
    }
}
