//
//  DataBrokerProtectionAgentManagerTests.swift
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

import XCTest
import Configuration
import Persistence
@testable import DataBrokerProtection_macOS
import DataBrokerProtectionCore
import DataBrokerProtectionCoreTestsUtils
import PrivacyConfig
import PrivacyConfigTestsUtils

final class DataBrokerProtectionAgentManagerTests: XCTestCase {

    private var sut: DataBrokerProtectionAgentManager!

    private var mockActivityScheduler: MockDataBrokerProtectionBackgroundActivityScheduler!
    private var mockEventsHandler: MockOperationEventsHandler!
    private var mockNotificationService: MockUserNotificationService!
    private var mockQueueManager: MockJobQueueManager!
    private var mockDataManager: MockDataBrokerProtectionDataManager!
    private var mockIPCServer: MockIPCServer!
    private var mockSharedPixelsHandler: DataBrokerProtectionCoreTestsUtils.MockDataBrokerProtectionPixelsHandler!
    private var mockPixelHandler: MockPixelHandler!
    private var mockDependencies: MockBrokerProfileJobDependencies!
    private var mockProfile: DataBrokerProtectionProfile!
    private var mockAgentStopper: MockAgentStopper!
    private var mockConfigurationManager: MockConfigurationManager!
    private var mockPrivacyConfigurationManager: MockPrivacyConfigurationManager!
    private var mockAuthenticationManager: MockAuthenticationManager!
    private var mockFreemiumDBPUserStateManager: MockFreemiumDBPUserStateManager!
    private var mockEngagementPixelRepository: DataBrokerProtectionCoreTestsUtils.MockDataBrokerProtectionEngagementPixelsRepository!
    private var mockEventPixelRepository: MockDataBrokerProtectionEventPixelsRepository!
    private var mockStatsPixelRepository: MockDataBrokerProtectionStatsPixelsRepository!
    private var mockBrokerUpdater: MockBrokerJSONService!
    private var mockInternalUserDecider: InternalUserDecider!
    private var mockEmailConfirmationDataService: MockEmailConfirmationDataService!

    override func setUpWithError() throws {

        mockSharedPixelsHandler = DataBrokerProtectionCoreTestsUtils.MockDataBrokerProtectionPixelsHandler()
        mockPixelHandler = MockPixelHandler()
        mockActivityScheduler = MockDataBrokerProtectionBackgroundActivityScheduler()
        mockEventsHandler = MockOperationEventsHandler()
        mockNotificationService = MockUserNotificationService()
        mockAuthenticationManager = MockAuthenticationManager()
        mockAgentStopper = MockAgentStopper()
        mockConfigurationManager = MockConfigurationManager()
        let mockInternalUserStore = InternalUserDeciderStoreMock(isInternalUser: false)
        mockInternalUserDecider = DefaultInternalUserDecider(store: mockInternalUserStore)
        mockPrivacyConfigurationManager = MockPrivacyConfigurationManager(internalUserDecider: mockInternalUserDecider)
        mockEngagementPixelRepository = MockDataBrokerProtectionEngagementPixelsRepository()
        mockEventPixelRepository = MockDataBrokerProtectionEventPixelsRepository()
        mockStatsPixelRepository = MockDataBrokerProtectionStatsPixelsRepository()
        mockBrokerUpdater = MockBrokerJSONService()

        let mockDatabase = MockDatabase()
        let mockMismatchCalculator = MockMismatchCalculator(database: mockDatabase, pixelHandler: mockSharedPixelsHandler)
        mockQueueManager = MockJobQueueManager(
            jobQueue: MockBrokerProfileJobQueue(),
            jobProvider: MockDataBrokerOperationsCreator(),
            emailConfirmationJobProvider: MockEmailConfirmationJobProvider(),
            mismatchCalculator: mockMismatchCalculator,
            pixelHandler: mockSharedPixelsHandler)

        mockIPCServer = MockIPCServer(machServiceName: "")

        mockDataManager = MockDataBrokerProtectionDataManager(database: mockDatabase)

        mockDependencies = MockBrokerProfileJobDependencies()
        mockDependencies.database = mockDatabase
        mockDependencies.pixelHandler = mockSharedPixelsHandler
        mockDependencies.eventsHandler = mockEventsHandler

        mockProfile = DataBrokerProtectionProfile(
            names: [],
            addresses: [],
            phones: [],
            birthYear: 1992)

        mockFreemiumDBPUserStateManager = MockFreemiumDBPUserStateManager()
        mockEmailConfirmationDataService = MockEmailConfirmationDataService()
    }

    func testWhenAgentStart_andProfileExists_andUserIsNotFreemium_thenActivityIsScheduled_andScheduledAllOperationsRun() async throws {
        // Given
        sut = DataBrokerProtectionAgentManager(
            eventsHandler: mockEventsHandler,
            activityScheduler: mockActivityScheduler,
            ipcServer: mockIPCServer,
            queueManager: mockQueueManager,
            dataManager: mockDataManager,
            emailConfirmationDataService: mockEmailConfirmationDataService,
            jobDependencies: mockDependencies,
            sharedPixelsHandler: mockSharedPixelsHandler,
            pixelHandler: mockPixelHandler,
            engagementPixelRepository: mockEngagementPixelRepository,
            eventPixelRepository: mockEventPixelRepository,
            statsPixelRepository: mockStatsPixelRepository,
            agentStopper: mockAgentStopper,
            configurationManager: mockConfigurationManager,
            brokerUpdater: mockBrokerUpdater,
            privacyConfigurationManager: mockPrivacyConfigurationManager,
            authenticationManager: mockAuthenticationManager,
            freemiumDBPUserStateManager: mockFreemiumDBPUserStateManager)

        mockDataManager.profileToReturn = mockProfile
        mockAuthenticationManager.isUserAuthenticatedValue = true
        mockFreemiumDBPUserStateManager.didActivate = false

        let schedulerStartedExpectation = XCTestExpectation(description: "Scheduler started")
        var schedulerStarted = false
        mockActivityScheduler.startSchedulerCompletion = {
            schedulerStarted = true
            schedulerStartedExpectation.fulfill()
        }

        let scanCalledExpectation = XCTestExpectation(description: "Scan called")
        var startScheduledScansCalled = false
        mockQueueManager.startScheduledAllOperationsIfPermittedCalledCompletion = {
            startScheduledScansCalled = true
            scanCalledExpectation.fulfill()
        }

        // When
        sut.agentFinishedLaunching()

        // Then
        await fulfillment(of: [scanCalledExpectation, schedulerStartedExpectation], timeout: 1.0)
        XCTAssertTrue(schedulerStarted)
        XCTAssertTrue(startScheduledScansCalled)
    }

    func testQueueLifecycleForwardsToResourceMonitor() {
        let resourceMonitor = MockResourceMonitor()
        sut = DataBrokerProtectionAgentManager(
            eventsHandler: mockEventsHandler,
            activityScheduler: mockActivityScheduler,
            ipcServer: mockIPCServer,
            queueManager: mockQueueManager,
            dataManager: mockDataManager,
            emailConfirmationDataService: mockEmailConfirmationDataService,
            jobDependencies: mockDependencies,
            sharedPixelsHandler: mockSharedPixelsHandler,
            pixelHandler: mockPixelHandler,
            engagementPixelRepository: mockEngagementPixelRepository,
            eventPixelRepository: mockEventPixelRepository,
            statsPixelRepository: mockStatsPixelRepository,
            agentStopper: mockAgentStopper,
            configurationManager: mockConfigurationManager,
            brokerUpdater: mockBrokerUpdater,
            privacyConfigurationManager: mockPrivacyConfigurationManager,
            authenticationManager: mockAuthenticationManager,
            freemiumDBPUserStateManager: mockFreemiumDBPUserStateManager,
            resourceMonitor: resourceMonitor
        )

        sut.queueManagerDidStartOperations(mockQueueManager)
        sut.queueManagerDidFinishOperations(mockQueueManager)

        XCTAssertEqual(resourceMonitor.startCallCount, 1)
        XCTAssertEqual(resourceMonitor.stopCallCount, 1)
    }

    func testWhenAgentStart_andProfileExists_andUserIsFreemium_thenActivityIsScheduled_andScheduledScanOperationsRun() async throws {
        // Given
        sut = DataBrokerProtectionAgentManager(
            eventsHandler: mockEventsHandler,
            activityScheduler: mockActivityScheduler,
            ipcServer: mockIPCServer,
            queueManager: mockQueueManager,
            dataManager: mockDataManager,
            emailConfirmationDataService: mockEmailConfirmationDataService,
            jobDependencies: mockDependencies,
            sharedPixelsHandler: mockSharedPixelsHandler,
            pixelHandler: mockPixelHandler,
            engagementPixelRepository: mockEngagementPixelRepository,
            eventPixelRepository: mockEventPixelRepository,
            statsPixelRepository: mockStatsPixelRepository,
            agentStopper: mockAgentStopper,
            configurationManager: mockConfigurationManager,
            brokerUpdater: mockBrokerUpdater,
            privacyConfigurationManager: mockPrivacyConfigurationManager,
            authenticationManager: mockAuthenticationManager,
            freemiumDBPUserStateManager: mockFreemiumDBPUserStateManager)

        mockDataManager.profileToReturn = mockProfile
        mockFreemiumDBPUserStateManager.didActivate = true

        let schedulerStartedExpectation = XCTestExpectation(description: "Scheduler started")
        var schedulerStarted = false
        mockActivityScheduler.startSchedulerCompletion = {
            schedulerStarted = true
            schedulerStartedExpectation.fulfill()
        }

        let scanCalledExpectation = XCTestExpectation(description: "Scan called")
        var startScheduledScansCalled = false
        mockQueueManager.startScheduledScanOperationsIfPermittedCalledCompletion = {
            startScheduledScansCalled = true
            scanCalledExpectation.fulfill()
        }

        // When
        sut.agentFinishedLaunching()

        // Then
        await fulfillment(of: [scanCalledExpectation, schedulerStartedExpectation], timeout: 1.0)
        XCTAssertTrue(schedulerStarted)
        XCTAssertTrue(startScheduledScansCalled)
    }

    func testWhenAgentStart_andProfileDoesNotExist_andUserIsFreemium_thenActivityIsNotScheduled_andStopAgentIsCalled() async throws {
        // Given
        let mockStopAction = MockDataProtectionStopAction()
        let agentStopper = DefaultDataBrokerProtectionAgentStopper(dataManager: mockDataManager,
                                                                   entitlementMonitor: DataBrokerProtectionEntitlementMonitor(),
                                                                   authenticationManager: MockAuthenticationManager(),
                                                                   pixelHandler: mockPixelHandler,
                                                                   stopAction: mockStopAction, freemiumDBPUserStateManager: MockFreemiumDBPUserStateManager())
        sut = DataBrokerProtectionAgentManager(
            eventsHandler: mockEventsHandler,
            activityScheduler: mockActivityScheduler,
            ipcServer: mockIPCServer,
            queueManager: mockQueueManager,
            dataManager: mockDataManager,
            emailConfirmationDataService: mockEmailConfirmationDataService,
            jobDependencies: mockDependencies,
            sharedPixelsHandler: mockSharedPixelsHandler,
            pixelHandler: mockPixelHandler,
            engagementPixelRepository: mockEngagementPixelRepository,
            eventPixelRepository: mockEventPixelRepository,
            statsPixelRepository: mockStatsPixelRepository,
            agentStopper: agentStopper,
            configurationManager: mockConfigurationManager,
            brokerUpdater: mockBrokerUpdater,
            privacyConfigurationManager: mockPrivacyConfigurationManager,
            authenticationManager: mockAuthenticationManager,
            freemiumDBPUserStateManager: mockFreemiumDBPUserStateManager)

        mockDataManager.profileToReturn = nil
        mockFreemiumDBPUserStateManager.didActivate = true

        let stopAgentExpectation = XCTestExpectation(description: "Stop agent expectation")

        var stopAgentWasCalled = false
        mockStopAction.stopAgentCompletion = {
            stopAgentWasCalled = true
            stopAgentExpectation.fulfill()
        }

        // When
        sut.agentFinishedLaunching()
        await fulfillment(of: [stopAgentExpectation], timeout: 1.0)

        // Then
        XCTAssertTrue(stopAgentWasCalled)
    }

    func testWhenAgentStart_thenPrerequisitesAreValidated_andEntitlementsAreMonitored() async {
        // Given
        let mockAgentStopper = MockAgentStopper()

        sut = DataBrokerProtectionAgentManager(
            eventsHandler: mockEventsHandler,
            activityScheduler: mockActivityScheduler,
            ipcServer: mockIPCServer,
            queueManager: mockQueueManager,
            dataManager: mockDataManager,
            emailConfirmationDataService: mockEmailConfirmationDataService,
            jobDependencies: mockDependencies,
            sharedPixelsHandler: mockSharedPixelsHandler,
            pixelHandler: mockPixelHandler,
            engagementPixelRepository: mockEngagementPixelRepository,
            eventPixelRepository: mockEventPixelRepository,
            statsPixelRepository: mockStatsPixelRepository,
            agentStopper: mockAgentStopper,
            configurationManager: mockConfigurationManager,
            brokerUpdater: mockBrokerUpdater,
            privacyConfigurationManager: mockPrivacyConfigurationManager,
            authenticationManager: mockAuthenticationManager,
            freemiumDBPUserStateManager: mockFreemiumDBPUserStateManager)

        mockDataManager.profileToReturn = nil

        let preRequisitesExpectation = XCTestExpectation(description: "preRequisitesExpectation expectation")
        var runPrerequisitesWasCalled = false
        mockAgentStopper.validateRunPrerequisitesCompletion = {
            runPrerequisitesWasCalled = true
            preRequisitesExpectation.fulfill()
        }

        let monitorEntitlementExpectation = XCTestExpectation(description: "monitorEntitlement expectation")
        var monitorEntitlementWasCalled = false
        mockAgentStopper.monitorEntitlementCompletion = {
            monitorEntitlementWasCalled = true
            monitorEntitlementExpectation.fulfill()
        }

        // When
        sut.agentFinishedLaunching()
        await fulfillment(of: [preRequisitesExpectation, monitorEntitlementExpectation], timeout: 1.0)

        // Then
        XCTAssertTrue(runPrerequisitesWasCalled)
        XCTAssertTrue(monitorEntitlementWasCalled)
    }

    func testWhenActivitySchedulerTriggers_andUserIsNotFreemium_thenScheduledAllOperationsRun() async throws {
        // Given
        sut = DataBrokerProtectionAgentManager(
            eventsHandler: mockEventsHandler,
            activityScheduler: mockActivityScheduler,
            ipcServer: mockIPCServer,
            queueManager: mockQueueManager,
            dataManager: mockDataManager,
            emailConfirmationDataService: mockEmailConfirmationDataService,
            jobDependencies: mockDependencies,
            sharedPixelsHandler: mockSharedPixelsHandler,
            pixelHandler: mockPixelHandler,
            engagementPixelRepository: mockEngagementPixelRepository,
            eventPixelRepository: mockEventPixelRepository,
            statsPixelRepository: mockStatsPixelRepository,
            agentStopper: mockAgentStopper,
            configurationManager: mockConfigurationManager,
            brokerUpdater: mockBrokerUpdater,
            privacyConfigurationManager: mockPrivacyConfigurationManager,
            authenticationManager: mockAuthenticationManager,
            freemiumDBPUserStateManager: mockFreemiumDBPUserStateManager)

        mockDataManager.profileToReturn = mockProfile
        mockAuthenticationManager.isUserAuthenticatedValue = true
        mockFreemiumDBPUserStateManager.didActivate = false

        var startScheduledScansCalled = false
        mockQueueManager.startScheduledAllOperationsIfPermittedCalledCompletion = {
            startScheduledScansCalled = true
        }

        // When
        await mockActivityScheduler.triggerDelegateCall()

        // Then
        XCTAssertTrue(startScheduledScansCalled)
    }

    func testWhenActivitySchedulerTriggers_andUserIsFreemium_thenScheduledScanOperationsRun() async throws {
        // Given
        sut = DataBrokerProtectionAgentManager(
            eventsHandler: mockEventsHandler,
            activityScheduler: mockActivityScheduler,
            ipcServer: mockIPCServer,
            queueManager: mockQueueManager,
            dataManager: mockDataManager,
            emailConfirmationDataService: mockEmailConfirmationDataService,
            jobDependencies: mockDependencies,
            sharedPixelsHandler: mockSharedPixelsHandler,
            pixelHandler: mockPixelHandler,
            engagementPixelRepository: mockEngagementPixelRepository,
            eventPixelRepository: mockEventPixelRepository,
            statsPixelRepository: mockStatsPixelRepository,
            agentStopper: mockAgentStopper,
            configurationManager: mockConfigurationManager,
            brokerUpdater: mockBrokerUpdater,
            privacyConfigurationManager: mockPrivacyConfigurationManager,
            authenticationManager: mockAuthenticationManager,
            freemiumDBPUserStateManager: mockFreemiumDBPUserStateManager)

        mockDataManager.profileToReturn = mockProfile
        mockFreemiumDBPUserStateManager.didActivate = true

        var startScheduledScansCalled = false
        mockQueueManager.startScheduledScanOperationsIfPermittedCalledCompletion = {
            startScheduledScansCalled = true
        }

        // When
        await mockActivityScheduler.triggerDelegateCall()

        // Then
        XCTAssertTrue(startScheduledScansCalled)
    }

    func testWhenProfileSaved_andUserIsNotFreemium_thenImmediateOperationsRun() async throws {
        // Given
        sut = DataBrokerProtectionAgentManager(
            eventsHandler: mockEventsHandler,
            activityScheduler: mockActivityScheduler,
            ipcServer: mockIPCServer,
            queueManager: mockQueueManager,
            dataManager: mockDataManager,
            emailConfirmationDataService: mockEmailConfirmationDataService,
            jobDependencies: mockDependencies,
            sharedPixelsHandler: mockSharedPixelsHandler,
            pixelHandler: mockPixelHandler,
            engagementPixelRepository: mockEngagementPixelRepository,
            eventPixelRepository: mockEventPixelRepository,
            statsPixelRepository: mockStatsPixelRepository,
            agentStopper: mockAgentStopper,
            configurationManager: mockConfigurationManager,
            brokerUpdater: mockBrokerUpdater,
            privacyConfigurationManager: mockPrivacyConfigurationManager,
            authenticationManager: mockAuthenticationManager,
            freemiumDBPUserStateManager: mockFreemiumDBPUserStateManager)

        mockDataManager.profileToReturn = mockProfile
        mockFreemiumDBPUserStateManager.didActivate = false

        var startImmediateScansCalled = false
        mockQueueManager.startImmediateScanOperationsIfPermittedCalledCompletion = {
            startImmediateScansCalled = true
        }

        // When
        await sut.profileSaved()

        // Then
        XCTAssertTrue(startImmediateScansCalled)
    }

    func testWhenProfileSaved_andUserIsFreemium_thenImmediateOperationsRun() async throws {
        // Given
        sut = DataBrokerProtectionAgentManager(
            eventsHandler: mockEventsHandler,
            activityScheduler: mockActivityScheduler,
            ipcServer: mockIPCServer,
            queueManager: mockQueueManager,
            dataManager: mockDataManager,
            emailConfirmationDataService: mockEmailConfirmationDataService,
            jobDependencies: mockDependencies,
            sharedPixelsHandler: mockSharedPixelsHandler,
            pixelHandler: mockPixelHandler,
            engagementPixelRepository: mockEngagementPixelRepository,
            eventPixelRepository: mockEventPixelRepository,
            statsPixelRepository: mockStatsPixelRepository,
            agentStopper: mockAgentStopper,
            configurationManager: mockConfigurationManager,
            brokerUpdater: mockBrokerUpdater,
            privacyConfigurationManager: mockPrivacyConfigurationManager,
            authenticationManager: mockAuthenticationManager,
            freemiumDBPUserStateManager: mockFreemiumDBPUserStateManager)

        mockDataManager.profileToReturn = mockProfile
        mockFreemiumDBPUserStateManager.didActivate = true

        var startImmediateScansCalled = false
        mockQueueManager.startImmediateScanOperationsIfPermittedCalledCompletion = {
            startImmediateScansCalled = true
        }

        // When
        await sut.profileSaved()

        // Then
        XCTAssertTrue(startImmediateScansCalled)
    }

    func testWhenProfileSaved_thenEventFired() async throws {
        // Given
        sut = DataBrokerProtectionAgentManager(
            eventsHandler: mockEventsHandler,
            activityScheduler: mockActivityScheduler,
            ipcServer: mockIPCServer,
            queueManager: mockQueueManager,
            dataManager: mockDataManager,
            emailConfirmationDataService: mockEmailConfirmationDataService,
            jobDependencies: mockDependencies,
            sharedPixelsHandler: mockSharedPixelsHandler,
            pixelHandler: mockPixelHandler,
            engagementPixelRepository: mockEngagementPixelRepository,
            eventPixelRepository: mockEventPixelRepository,
            statsPixelRepository: mockStatsPixelRepository,
            agentStopper: mockAgentStopper,
            configurationManager: mockConfigurationManager,
            brokerUpdater: mockBrokerUpdater,
            privacyConfigurationManager: mockPrivacyConfigurationManager,
            authenticationManager: mockAuthenticationManager,
            freemiumDBPUserStateManager: mockFreemiumDBPUserStateManager)

        mockEventsHandler.reset()

        // When
        await sut.profileSaved()

        // Then
        XCTAssertTrue(mockEventsHandler.profileSavedFired)
    }

    func testWhenProfileSaved_andScansCompleted_andNoScanError_thenEventFired() async throws {
        // Given
        sut = DataBrokerProtectionAgentManager(
            eventsHandler: mockEventsHandler,
            activityScheduler: mockActivityScheduler,
            ipcServer: mockIPCServer,
            queueManager: mockQueueManager,
            dataManager: mockDataManager,
            emailConfirmationDataService: mockEmailConfirmationDataService,
            jobDependencies: mockDependencies,
            sharedPixelsHandler: mockSharedPixelsHandler,
            pixelHandler: mockPixelHandler,
            engagementPixelRepository: mockEngagementPixelRepository,
            eventPixelRepository: mockEventPixelRepository,
            statsPixelRepository: mockStatsPixelRepository,
            agentStopper: mockAgentStopper,
            configurationManager: mockConfigurationManager,
            brokerUpdater: mockBrokerUpdater,
            privacyConfigurationManager: mockPrivacyConfigurationManager,
            authenticationManager: mockAuthenticationManager,
            freemiumDBPUserStateManager: mockFreemiumDBPUserStateManager)

        mockEventsHandler.reset()

        // When
        await sut.profileSaved()

        // Then
        XCTAssertTrue(mockEventsHandler.firstScanCompletedFired)
    }

    func testWhenProfileSaved_andScansCompleted_andScanError_thenEventNotFired() async throws {
        // Given
        sut = DataBrokerProtectionAgentManager(
            eventsHandler: mockEventsHandler,
            activityScheduler: mockActivityScheduler,
            ipcServer: mockIPCServer,
            queueManager: mockQueueManager,
            dataManager: mockDataManager,
            emailConfirmationDataService: mockEmailConfirmationDataService,
            jobDependencies: mockDependencies,
            sharedPixelsHandler: mockSharedPixelsHandler,
            pixelHandler: mockPixelHandler,
            engagementPixelRepository: mockEngagementPixelRepository,
            eventPixelRepository: mockEventPixelRepository,
            statsPixelRepository: mockStatsPixelRepository,
            agentStopper: mockAgentStopper,
            configurationManager: mockConfigurationManager,
            brokerUpdater: mockBrokerUpdater,
            privacyConfigurationManager: mockPrivacyConfigurationManager,
            authenticationManager: mockAuthenticationManager,
            freemiumDBPUserStateManager: mockFreemiumDBPUserStateManager)

        mockEventsHandler.reset()
        mockQueueManager.startImmediateScanOperationsIfPermittedCompletionError = DataBrokerProtectionJobsErrorCollection(oneTimeError: NSError(domain: "test", code: 10))

        // When
        await sut.profileSaved()

        // Then
        XCTAssertFalse(mockEventsHandler.firstScanCompletedFired)
    }

    func testWhenProfileSaved_andScansCompleted_andHasMatches_thenEventFired() async throws {
        // Given
        sut = DataBrokerProtectionAgentManager(
            eventsHandler: mockEventsHandler,
            activityScheduler: mockActivityScheduler,
            ipcServer: mockIPCServer,
            queueManager: mockQueueManager,
            dataManager: mockDataManager,
            emailConfirmationDataService: mockEmailConfirmationDataService,
            jobDependencies: mockDependencies,
            sharedPixelsHandler: mockSharedPixelsHandler,
            pixelHandler: mockPixelHandler,
            engagementPixelRepository: mockEngagementPixelRepository,
            eventPixelRepository: mockEventPixelRepository,
            statsPixelRepository: mockStatsPixelRepository,
            agentStopper: mockAgentStopper,
            configurationManager: mockConfigurationManager,
            brokerUpdater: mockBrokerUpdater,
            privacyConfigurationManager: mockPrivacyConfigurationManager,
            authenticationManager: mockAuthenticationManager,
            freemiumDBPUserStateManager: mockFreemiumDBPUserStateManager)

        mockEventsHandler.reset()
        mockDataManager.shouldReturnHasMatches = true

        // When
        await sut.profileSaved()

        // Then
        XCTAssertTrue(mockEventsHandler.firstScanCompletedAndMatchesFoundFired)
    }

    func testWhenProfileSaved_andScansCompleted_andHasNoMatches_thenEventNotFired() async throws {
        // Given
        sut = DataBrokerProtectionAgentManager(
            eventsHandler: mockEventsHandler,
            activityScheduler: mockActivityScheduler,
            ipcServer: mockIPCServer,
            queueManager: mockQueueManager,
            dataManager: mockDataManager,
            emailConfirmationDataService: mockEmailConfirmationDataService,
            jobDependencies: mockDependencies,
            sharedPixelsHandler: mockSharedPixelsHandler,
            pixelHandler: mockPixelHandler,
            engagementPixelRepository: mockEngagementPixelRepository,
            eventPixelRepository: mockEventPixelRepository,
            statsPixelRepository: mockStatsPixelRepository,
            agentStopper: mockAgentStopper,
            configurationManager: mockConfigurationManager,
            brokerUpdater: mockBrokerUpdater,
            privacyConfigurationManager: mockPrivacyConfigurationManager,
            authenticationManager: mockAuthenticationManager,
            freemiumDBPUserStateManager: mockFreemiumDBPUserStateManager)

        mockEventsHandler.reset()
        mockDataManager.shouldReturnHasMatches = false

        // When
        await sut.profileSaved()

        // Then
        XCTAssertFalse(mockEventsHandler.firstScanCompletedAndMatchesFoundFired)
    }

    func testWhenAppLaunched_andUserIsNotFreemium_thenScheduledAllOperationsRun() async throws {
        // Given
        sut = DataBrokerProtectionAgentManager(
            eventsHandler: mockEventsHandler,
            activityScheduler: mockActivityScheduler,
            ipcServer: mockIPCServer,
            queueManager: mockQueueManager,
            dataManager: mockDataManager,
            emailConfirmationDataService: mockEmailConfirmationDataService,
            jobDependencies: mockDependencies,
            sharedPixelsHandler: mockSharedPixelsHandler,
            pixelHandler: mockPixelHandler,
            engagementPixelRepository: mockEngagementPixelRepository,
            eventPixelRepository: mockEventPixelRepository,
            statsPixelRepository: mockStatsPixelRepository,
            agentStopper: mockAgentStopper,
            configurationManager: mockConfigurationManager,
            brokerUpdater: mockBrokerUpdater,
            privacyConfigurationManager: mockPrivacyConfigurationManager,
            authenticationManager: mockAuthenticationManager,
            freemiumDBPUserStateManager: mockFreemiumDBPUserStateManager)

        mockAuthenticationManager.isUserAuthenticatedValue = true
        mockFreemiumDBPUserStateManager.didActivate = false

        var startScheduledScansCalled = false
        let startScheduledScansCalledExpectation = XCTestExpectation(description: "Start scheduled scans called")
        mockQueueManager.startScheduledAllOperationsIfPermittedCalledCompletion = {
            startScheduledScansCalled = true
            startScheduledScansCalledExpectation.fulfill()
        }

        // When
        await sut.appLaunched()

        // Then
        await fulfillment(of: [startScheduledScansCalledExpectation], timeout: .seconds(5))
        XCTAssertTrue(startScheduledScansCalled)
    }

    func testWhenAppLaunched_andUserIsFreemium_thenScheduledScanOperationsRun() async throws {
        // Given
        sut = DataBrokerProtectionAgentManager(
            eventsHandler: mockEventsHandler,
            activityScheduler: mockActivityScheduler,
            ipcServer: mockIPCServer,
            queueManager: mockQueueManager,
            dataManager: mockDataManager,
            emailConfirmationDataService: mockEmailConfirmationDataService,
            jobDependencies: mockDependencies,
            sharedPixelsHandler: mockSharedPixelsHandler,
            pixelHandler: mockPixelHandler,
            engagementPixelRepository: mockEngagementPixelRepository,
            eventPixelRepository: mockEventPixelRepository,
            statsPixelRepository: mockStatsPixelRepository,
            agentStopper: mockAgentStopper,
            configurationManager: mockConfigurationManager,
            brokerUpdater: mockBrokerUpdater,
            privacyConfigurationManager: mockPrivacyConfigurationManager,
            authenticationManager: mockAuthenticationManager,
            freemiumDBPUserStateManager: mockFreemiumDBPUserStateManager)

        mockFreemiumDBPUserStateManager.didActivate = true

        var startScheduledScansCalled = false
        let startScheduledScansCalledExpectation = XCTestExpectation(description: "Start scheduled scans called")
        mockQueueManager.startScheduledScanOperationsIfPermittedCalledCompletion = {
            startScheduledScansCalled = true
            startScheduledScansCalledExpectation.fulfill()
        }

        // When
        await sut.appLaunched()

        // Then
        await fulfillment(of: [startScheduledScansCalledExpectation], timeout: .seconds(5))
        XCTAssertTrue(startScheduledScansCalled)
    }

    func testWhenFirePixelsCalled_andUserIsAuthenticated_thenPixelsAreFired() async throws {
        // Given
        sut = DataBrokerProtectionAgentManager(
            eventsHandler: mockEventsHandler,
            activityScheduler: mockActivityScheduler,
            ipcServer: mockIPCServer,
            queueManager: mockQueueManager,
            dataManager: mockDataManager,
            emailConfirmationDataService: mockEmailConfirmationDataService,
            jobDependencies: mockDependencies,
            sharedPixelsHandler: mockSharedPixelsHandler,
            pixelHandler: mockPixelHandler,
            engagementPixelRepository: mockEngagementPixelRepository,
            eventPixelRepository: mockEventPixelRepository,
            statsPixelRepository: mockStatsPixelRepository,
            agentStopper: mockAgentStopper,
            configurationManager: mockConfigurationManager,
            brokerUpdater: mockBrokerUpdater,
            privacyConfigurationManager: mockPrivacyConfigurationManager,
            authenticationManager: mockAuthenticationManager,
            freemiumDBPUserStateManager: mockFreemiumDBPUserStateManager)

        mockAuthenticationManager.isUserAuthenticatedValue = true
        mockFreemiumDBPUserStateManager.didActivate = false

        // When
        await sut.fireMonitoringPixels()

        // Then
        XCTAssertNotNil(mockSharedPixelsHandler.lastFiredEvent)
    }

    func testWhenFirePixelsCalled_andUserIsNotAuthenticated_thenPixelsAreNotFired() async throws {
        // Given
        sut = DataBrokerProtectionAgentManager(
            eventsHandler: mockEventsHandler,
            activityScheduler: mockActivityScheduler,
            ipcServer: mockIPCServer,
            queueManager: mockQueueManager,
            dataManager: mockDataManager,
            emailConfirmationDataService: mockEmailConfirmationDataService,
            jobDependencies: mockDependencies,
            sharedPixelsHandler: mockSharedPixelsHandler,
            pixelHandler: mockPixelHandler,
            engagementPixelRepository: mockEngagementPixelRepository,
            eventPixelRepository: mockEventPixelRepository,
            statsPixelRepository: mockStatsPixelRepository,
            agentStopper: mockAgentStopper,
            configurationManager: mockConfigurationManager,
            brokerUpdater: mockBrokerUpdater,
            privacyConfigurationManager: mockPrivacyConfigurationManager,
            authenticationManager: mockAuthenticationManager,
            freemiumDBPUserStateManager: mockFreemiumDBPUserStateManager)

        mockAuthenticationManager.isUserAuthenticatedValue = false
        mockFreemiumDBPUserStateManager.didActivate = false

        // When
        await sut.fireMonitoringPixels()

        // Then
        XCTAssertNil(mockSharedPixelsHandler.lastFiredEvent)
    }

    // MARK: - Tenant session

    func testWhenActivitySchedulerTriggers_andPausedForTenantSession_thenNoScheduledOperationsRun() async throws {
        // Given
        sut = makeManager()
        mockDataManager.profileToReturn = mockProfile
        mockAuthenticationManager.isUserAuthenticatedValue = false
        mockFreemiumDBPUserStateManager.didActivate = true
        mockAgentStopper.isTenantSessionPending = true

        // When
        await mockActivityScheduler.triggerDelegateCall()

        // Then
        XCTAssertFalse(mockQueueManager.didCallStartScheduledAllOperationsIfPermitted)
        XCTAssertFalse(mockQueueManager.didCallStartScheduledScanOperationsIfPermitted)
    }

    func testWhenActivitySchedulerTriggers_andAuthenticated_andTenantSessionPending_thenScheduledAllOperationsRun() async throws {
        // Given
        sut = makeManager()
        mockDataManager.profileToReturn = mockProfile
        mockAuthenticationManager.isUserAuthenticatedValue = true
        mockAgentStopper.isTenantSessionPending = true

        let expectation = XCTestExpectation(description: "Scheduled operations started")
        mockQueueManager.startScheduledAllOperationsIfPermittedCalledCompletion = {
            expectation.fulfill()
        }

        // When
        await mockActivityScheduler.triggerDelegateCall()

        // Then
        await fulfillment(of: [expectation], timeout: 1.0)
    }

    func testWhenProfileSaved_andPausedForTenantSession_thenImmediateOperationsDoNotRun() async throws {
        // Given
        sut = makeManager()
        mockDataManager.profileToReturn = mockProfile
        mockAuthenticationManager.isUserAuthenticatedValue = false
        mockAgentStopper.isTenantSessionPending = true

        // When
        await sut.profileSaved()

        // Then
        XCTAssertFalse(mockQueueManager.didCallStartImmediateScanOperationsIfPermitted)
    }

    func testWhenFirePixelsCalled_andPausedForTenantSession_thenPixelsAreNotFired() async throws {
        // Given
        sut = makeManager()
        (mockDependencies.database as? MockDatabase)?.profile = mockProfile
        mockAuthenticationManager.isUserAuthenticatedValue = false
        mockFreemiumDBPUserStateManager.didActivate = true
        mockAgentStopper.isTenantSessionPending = true

        // When
        await sut.fireMonitoringPixels()

        // Then
        XCTAssertNil(mockSharedPixelsHandler.lastFiredEvent)
    }

    func testWhenFirePixelsCalled_andNotAuthenticated_withProfile_andNotPending_thenFreeScanPixelsAreFired() async throws {
        // Given
        sut = makeManager()
        (mockDependencies.database as? MockDatabase)?.profile = mockProfile
        mockAuthenticationManager.isUserAuthenticatedValue = false
        mockFreemiumDBPUserStateManager.didActivate = true
        mockAgentStopper.isTenantSessionPending = false

        // When
        await sut.fireMonitoringPixels()

        // Then
        XCTAssertNotNil(mockSharedPixelsHandler.lastFiredEvent)
    }

    func testLaunch_expiredRecordWithInboxWaiting_adoptsAndRuns() async throws {
        // Given
        let launch = makeLaunchWithExpiredPause()
        mockAuthenticationManager.isUserAuthenticatedValue = false
        mockAuthenticationManager.hasValidEntitlementValue = true
        var isTenantSessionPending = true
        let agentStopper = makeStopper(stopAction: launch.stopAction, pauseStore: launch.pauseStore) { isTenantSessionPending }
        sut = makeManager(agentStopper: agentStopper)

        let scheduledOperationsExpectation = XCTestExpectation(description: "Scheduled operations started")
        mockQueueManager.startScheduledAllOperationsIfPermittedCalledCompletion = {
            scheduledOperationsExpectation.fulfill()
        }

        // When
        sut.agentFinishedLaunching { [mockAuthenticationManager] in
            mockAuthenticationManager?.isUserAuthenticatedValue = true
            isTenantSessionPending = false
        }

        // Then
        await fulfillment(of: [scheduledOperationsExpectation], timeout: 1.0)
        XCTAssertFalse(launch.stopAction.wasStopCalled)
        XCTAssertNil(launch.pauseStore.object(forKey: DefaultDataBrokerProtectionAgentStopper.tenantSessionPauseStartKey))
    }

    func testLaunch_expiredRecordWithNoSession_stops() async throws {
        // Given
        let launch = makeLaunchWithExpiredPause()
        mockAuthenticationManager.isUserAuthenticatedValue = false
        let agentStopper = makeStopper(stopAction: launch.stopAction, pauseStore: launch.pauseStore) { true }
        sut = makeManager(agentStopper: agentStopper)

        let stopExpectation = XCTestExpectation(description: "Agent stopped")
        launch.stopAction.stopAgentCompletion = { stopExpectation.fulfill() }

        // When
        sut.agentFinishedLaunching { }

        // Then
        await fulfillment(of: [stopExpectation], timeout: 1.0)
    }

    private func makeLaunchWithExpiredPause() -> (stopAction: MockDataProtectionStopAction, pauseStore: UserDefaults) {
        mockDataManager.profileToReturn = mockProfile
        mockFreemiumDBPUserStateManager.didActivate = false
        let pauseStore = UserDefaults(suiteName: "com.duckduckgo.dbp.agentManagerTests.\(UUID().uuidString)")!
        pauseStore.set(Date().addingTimeInterval(-.hours(73)), forKey: DefaultDataBrokerProtectionAgentStopper.tenantSessionPauseStartKey)
        return (MockDataProtectionStopAction(), pauseStore)
    }

    private func makeStopper(stopAction: MockDataProtectionStopAction,
                             pauseStore: UserDefaults,
                             isTenantSessionPending: @escaping () -> Bool) -> DefaultDataBrokerProtectionAgentStopper {
        DefaultDataBrokerProtectionAgentStopper(dataManager: mockDataManager,
                                                entitlementMonitor: DataBrokerProtectionEntitlementMonitor(),
                                                authenticationManager: mockAuthenticationManager,
                                                pixelHandler: mockPixelHandler,
                                                stopAction: stopAction,
                                                freemiumDBPUserStateManager: mockFreemiumDBPUserStateManager,
                                                isTenantSessionPending: isTenantSessionPending,
                                                pauseStore: pauseStore)
    }

    func testWhenRevalidating_andPausedForTenantSession_thenQueueIsStopped() async throws {
        // Given
        sut = makeManager()
        mockAgentStopper.runStateToReturn = .pausedForTenantSession

        // When
        await sut.revalidateRunPrerequisites()

        // Then
        XCTAssertTrue(mockQueueManager.didCallStop)
        XCTAssertFalse(mockQueueManager.didCallStartScheduledAllOperationsIfPermitted)
    }

    func testWhenRevalidating_afterPause_andRunning_thenScheduledOperationsResume() async throws {
        // Given
        sut = makeManager()
        mockDataManager.profileToReturn = mockProfile
        mockAuthenticationManager.isUserAuthenticatedValue = true
        mockAgentStopper.runStateToReturn = .pausedForTenantSession
        await sut.revalidateRunPrerequisites()

        let expectation = XCTestExpectation(description: "Scheduled operations resumed")
        mockQueueManager.startScheduledAllOperationsIfPermittedCalledCompletion = {
            expectation.fulfill()
        }
        mockAgentStopper.runStateToReturn = .running

        // When
        await sut.revalidateRunPrerequisites()

        // Then
        await fulfillment(of: [expectation], timeout: 1.0)
    }

    func testWhenRevalidating_withoutPause_andRunning_thenNoOperationsStart() async throws {
        // Given
        sut = makeManager()
        mockDataManager.profileToReturn = mockProfile
        mockAuthenticationManager.isUserAuthenticatedValue = true
        mockAgentStopper.runStateToReturn = .running

        // When
        await sut.revalidateRunPrerequisites()

        // Then
        XCTAssertFalse(mockQueueManager.didCallStop)
        XCTAssertFalse(mockQueueManager.didCallStartScheduledAllOperationsIfPermitted)
    }

    private func makeManager(agentStopper: DataBrokerProtectionAgentStopper? = nil) -> DataBrokerProtectionAgentManager {
        DataBrokerProtectionAgentManager(
            eventsHandler: mockEventsHandler,
            activityScheduler: mockActivityScheduler,
            ipcServer: mockIPCServer,
            queueManager: mockQueueManager,
            dataManager: mockDataManager,
            emailConfirmationDataService: mockEmailConfirmationDataService,
            jobDependencies: mockDependencies,
            sharedPixelsHandler: mockSharedPixelsHandler,
            pixelHandler: mockPixelHandler,
            engagementPixelRepository: mockEngagementPixelRepository,
            eventPixelRepository: mockEventPixelRepository,
            statsPixelRepository: mockStatsPixelRepository,
            agentStopper: agentStopper ?? mockAgentStopper,
            configurationManager: mockConfigurationManager,
            brokerUpdater: mockBrokerUpdater,
            privacyConfigurationManager: mockPrivacyConfigurationManager,
            authenticationManager: mockAuthenticationManager,
            freemiumDBPUserStateManager: mockFreemiumDBPUserStateManager)
    }
}

struct MockConfigurationFetcher: ConfigurationFetching {
    func fetch(_ configuration: Configuration, isDebug: Bool) async throws -> ConfigurationFetchResult {
        return .updated
    }

    func fetch(all configurations: [Configuration]) async throws -> Set<Configuration> {
        return Set(configurations)
    }
}

struct MockConfigurationStore: ConfigurationStoring {
    func loadData(for configuration: Configuration) -> Data? {
        return nil
    }

    func loadEtag(for configuration: Configuration) -> String? {
        return nil
    }

    func loadEmbeddedEtag(for configuration: Configuration) -> String? {
        return nil
    }

    func saveData(_ data: Data, for configuration: Configuration) throws {
        return
    }

    func saveEtag(_ etag: String, for configuration: Configuration) throws {
        return
    }

    func fileUrl(for configuration: Configuration) -> URL {
        return URL(string: "file:///\(configuration.rawValue)")!
    }

}

final class MockConfigurationManager: DefaultConfigurationManager {
    override init(fetcher: ConfigurationFetching = MockConfigurationFetcher(),
                  store: ConfigurationStoring = MockConfigurationStore(),
                  defaults: KeyValueStoring = UserDefaults()) {
        super.init(fetcher: fetcher, store: store, defaults: defaults)
    }
}

final class MockEmailConfirmationDataService: EmailConfirmationDataServiceProvider {
    func getConfirmationLink(from email: String,
                             numberOfRetries: Int,
                             pollingInterval: TimeInterval,
                             attemptId: UUID,
                             shouldRunNextStep: @escaping () -> Bool) async throws -> URL {
        URL(string: "https://example.com")!
    }

    func getEmailAndOptionallySaveToDatabase(dataBrokerId: Int64?,
                                             dataBrokerURL: String,
                                             profileQueryId: Int64?,
                                             extractedProfileId: Int64?,
                                             attemptId: UUID) async throws -> EmailData {
        EmailData(pattern: "", emailAddress: "hello@example.com")
    }

    func getEmail(dataBrokerURL: String, attemptId: UUID) async throws -> EmailData {
        EmailData(pattern: "", emailAddress: "hello@example.com")
    }

    func checkForEmailConfirmationData() async throws {
    }

    func getEmailData(email: String,
                      attemptId: UUID,
                      pollingInterval: TimeInterval,
                      totalTimeout: TimeInterval,
                      extract: [String],
                      shouldRunNextStep: @escaping () -> Bool) async throws -> ExtractedEmailData {
        [:]
    }
}

private final class MockResourceMonitor: ResourceMonitoring {
    private(set) var startCallCount = 0
    private(set) var stopCallCount = 0

    func start() {
        startCallCount += 1
    }

    func stop() {
        stopCallCount += 1
    }
}
