//
//  DataBrokerProtectionAgentStopperTests.swift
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

import Foundation
import XCTest
import Common
import FoundationExtensions

@testable import DataBrokerProtection_macOS
import DataBrokerProtectionCore
import DataBrokerProtectionCoreTestsUtils

final class DataBrokerProtectionAgentStopperTests: XCTestCase {

    private var mockPixelHandler: EventMapping<DataBrokerProtectionMacOSPixels>!
    private var mockAuthenticationManager: MockAuthenticationManager!
    private var mockEntitlementMonitor: DataBrokerProtectionEntitlementMonitor!
    private var mockDataManager: MockDataBrokerProtectionDataManager!
    private var mockStopAction: MockDataProtectionStopAction!
    private var mockFreemiumDBPUserStateManager: MockFreemiumDBPUserStateManager!
    private var pauseStore: UserDefaults!
    private var now = Date(timeIntervalSince1970: 1_800_000_000)

    private var fakeProfile: DataBrokerProtectionProfile {
        let name = DataBrokerProtectionProfile.Name(firstName: "John", lastName: "Doe")
        let address = DataBrokerProtectionProfile.Address(city: "City", state: "State")

        return DataBrokerProtectionProfile(names: [name], addresses: [address], phones: [String](), birthYear: 1900)
    }

    override func setUp() {
        mockPixelHandler = MockDataBrokerProtectionMacOSPixelsHandler()
        mockAuthenticationManager = MockAuthenticationManager()
        mockPixelHandler = MockPixelHandler()
        mockEntitlementMonitor = DataBrokerProtectionEntitlementMonitor()
        mockDataManager = MockDataBrokerProtectionDataManager(database: MockDatabase())
        mockStopAction = MockDataProtectionStopAction()
        mockFreemiumDBPUserStateManager = MockFreemiumDBPUserStateManager()
        mockFreemiumDBPUserStateManager.didActivate = false
        pauseStore = UserDefaults(suiteName: "com.duckduckgo.dbp.agentStopperTests.\(UUID().uuidString)")!
    }

    override func tearDown() {
        mockPixelHandler = nil
        mockAuthenticationManager = nil
        mockPixelHandler = nil
        mockEntitlementMonitor = nil
        mockDataManager = nil
        mockStopAction = nil
    }

    func testNoProfile_andUserIsNotAuthenticated_andUserIsNotFreemium_thenStopAgentIsCalled() async {
        mockAuthenticationManager.isUserAuthenticatedValue = false
        mockAuthenticationManager.hasValidEntitlementValue = true
        mockDataManager.profileToReturn = nil
        mockFreemiumDBPUserStateManager.didActivate = false

        let stopper = DefaultDataBrokerProtectionAgentStopper(dataManager: mockDataManager,
                                                              entitlementMonitor: mockEntitlementMonitor,
                                                              authenticationManager: mockAuthenticationManager,
                                                              pixelHandler: mockPixelHandler,
                                                              stopAction: mockStopAction,
                                                              freemiumDBPUserStateManager: mockFreemiumDBPUserStateManager)
        await stopper.validateRunPrerequisitesAndStopAgentIfNecessary()

        XCTAssertTrue(mockStopAction.wasStopCalled)
    }

    func testNoProfile_andUserIsNotAuthenticated_andUserIsFreemium_thenStopAgentIsCalled() async {
        mockAuthenticationManager.isUserAuthenticatedValue = false
        mockAuthenticationManager.hasValidEntitlementValue = true
        mockDataManager.profileToReturn = nil
        mockFreemiumDBPUserStateManager.didActivate = true

        let stopper = DefaultDataBrokerProtectionAgentStopper(dataManager: mockDataManager,
                                                              entitlementMonitor: mockEntitlementMonitor,
                                                              authenticationManager: mockAuthenticationManager,
                                                              pixelHandler: mockPixelHandler,
                                                              stopAction: mockStopAction,
                                                              freemiumDBPUserStateManager: mockFreemiumDBPUserStateManager)
        await stopper.validateRunPrerequisitesAndStopAgentIfNecessary()

        XCTAssertTrue(mockStopAction.wasStopCalled)
    }

    func testNoProfile_andUserIsAuthenticated_andUserIsNotFreemium_thenStopAgentIsCalled() async {
        mockAuthenticationManager.isUserAuthenticatedValue = true
        mockAuthenticationManager.hasValidEntitlementValue = true
        mockDataManager.profileToReturn = nil
        mockFreemiumDBPUserStateManager.didActivate = false

        let stopper = DefaultDataBrokerProtectionAgentStopper(dataManager: mockDataManager,
                                                              entitlementMonitor: mockEntitlementMonitor,
                                                              authenticationManager: mockAuthenticationManager,
                                                              pixelHandler: mockPixelHandler,
                                                              stopAction: mockStopAction,
                                                              freemiumDBPUserStateManager: mockFreemiumDBPUserStateManager)
        await stopper.validateRunPrerequisitesAndStopAgentIfNecessary()

        XCTAssertTrue(mockStopAction.wasStopCalled)
    }

    func testNoProfile_andUserIsAuthenticated_andUserIsFreemium_thenStopAgentIsCalled() async {
        mockAuthenticationManager.isUserAuthenticatedValue = true
        mockAuthenticationManager.hasValidEntitlementValue = true
        mockDataManager.profileToReturn = nil
        mockFreemiumDBPUserStateManager.didActivate = true

        let stopper = DefaultDataBrokerProtectionAgentStopper(dataManager: mockDataManager,
                                                              entitlementMonitor: mockEntitlementMonitor,
                                                              authenticationManager: mockAuthenticationManager,
                                                              pixelHandler: mockPixelHandler,
                                                              stopAction: mockStopAction,
                                                              freemiumDBPUserStateManager: mockFreemiumDBPUserStateManager)
        await stopper.validateRunPrerequisitesAndStopAgentIfNecessary()

        XCTAssertTrue(mockStopAction.wasStopCalled)
    }

    func testInvalidEntitlement_andUserIsNotAuthenticated_andUserIsNotFreemium_thenStopAgentIsCalled() async {
        mockAuthenticationManager.isUserAuthenticatedValue = false
        mockAuthenticationManager.hasValidEntitlementValue = false
        mockDataManager.profileToReturn = fakeProfile
        mockFreemiumDBPUserStateManager.didActivate = false

        let stopper = DefaultDataBrokerProtectionAgentStopper(dataManager: mockDataManager,
                                                              entitlementMonitor: mockEntitlementMonitor,
                                                              authenticationManager: mockAuthenticationManager,
                                                              pixelHandler: mockPixelHandler,
                                                              stopAction: mockStopAction,
                                                              freemiumDBPUserStateManager: mockFreemiumDBPUserStateManager)
        await stopper.validateRunPrerequisitesAndStopAgentIfNecessary()

        XCTAssertTrue(mockStopAction.wasStopCalled)
    }

    func testInvalidEntitlement_andUserIsNotAuthenticated_andUserIsFreemium_thenStopAgentIsNotCalled() async {
        mockAuthenticationManager.isUserAuthenticatedValue = false
        mockAuthenticationManager.hasValidEntitlementValue = false
        mockDataManager.profileToReturn = fakeProfile
        mockFreemiumDBPUserStateManager.didActivate = true

        let stopper = DefaultDataBrokerProtectionAgentStopper(dataManager: mockDataManager,
                                                              entitlementMonitor: mockEntitlementMonitor,
                                                              authenticationManager: mockAuthenticationManager,
                                                              pixelHandler: mockPixelHandler,
                                                              stopAction: mockStopAction,
                                                              freemiumDBPUserStateManager: mockFreemiumDBPUserStateManager)
        await stopper.validateRunPrerequisitesAndStopAgentIfNecessary()

        XCTAssertFalse(mockStopAction.wasStopCalled)
    }

    func testInvalidEntitlement_andUserIsAuthenticated_andUserIsNotFreemium_thenStopAgentIsCalled() async {
        mockAuthenticationManager.isUserAuthenticatedValue = true
        mockAuthenticationManager.hasValidEntitlementValue = false
        mockDataManager.profileToReturn = fakeProfile
        mockFreemiumDBPUserStateManager.didActivate = false

        let stopper = DefaultDataBrokerProtectionAgentStopper(dataManager: mockDataManager,
                                                              entitlementMonitor: mockEntitlementMonitor,
                                                              authenticationManager: mockAuthenticationManager,
                                                              pixelHandler: mockPixelHandler,
                                                              stopAction: mockStopAction,
                                                              freemiumDBPUserStateManager: mockFreemiumDBPUserStateManager)
        await stopper.validateRunPrerequisitesAndStopAgentIfNecessary()

        XCTAssertTrue(mockStopAction.wasStopCalled)
    }

    func testInvalidEntitlement_andUserIsAuthenticated_andUserIsFreemium_thenStopAgentIsCalled() async {
        mockAuthenticationManager.isUserAuthenticatedValue = true
        mockAuthenticationManager.hasValidEntitlementValue = false
        mockDataManager.profileToReturn = fakeProfile
        mockFreemiumDBPUserStateManager.didActivate = true

        let stopper = DefaultDataBrokerProtectionAgentStopper(dataManager: mockDataManager,
                                                              entitlementMonitor: mockEntitlementMonitor,
                                                              authenticationManager: mockAuthenticationManager,
                                                              pixelHandler: mockPixelHandler,
                                                              stopAction: mockStopAction,
                                                              freemiumDBPUserStateManager: mockFreemiumDBPUserStateManager)
        await stopper.validateRunPrerequisitesAndStopAgentIfNecessary()

        XCTAssertTrue(mockStopAction.wasStopCalled)
    }

    func testUserNotAuthenticated_andUserIsNotFreemium_thenStopAgentIsCalled() async {
        mockAuthenticationManager.isUserAuthenticatedValue = false
        mockAuthenticationManager.hasValidEntitlementValue = true
        mockDataManager.profileToReturn = fakeProfile
        mockFreemiumDBPUserStateManager.didActivate = false

        let stopper = DefaultDataBrokerProtectionAgentStopper(dataManager: mockDataManager,
                                                              entitlementMonitor: mockEntitlementMonitor,
                                                              authenticationManager: mockAuthenticationManager,
                                                              pixelHandler: mockPixelHandler,
                                                              stopAction: mockStopAction,
                                                              freemiumDBPUserStateManager: mockFreemiumDBPUserStateManager)
        await stopper.validateRunPrerequisitesAndStopAgentIfNecessary()

        XCTAssertTrue(mockStopAction.wasStopCalled)
    }

    func testUserNotAuthenticated_andUserIsFreemium_thenStopAgentIsNotCalled() async {
        mockAuthenticationManager.isUserAuthenticatedValue = false
        mockAuthenticationManager.hasValidEntitlementValue = true
        mockDataManager.profileToReturn = fakeProfile
        mockFreemiumDBPUserStateManager.didActivate = true

        let stopper = DefaultDataBrokerProtectionAgentStopper(dataManager: mockDataManager,
                                                              entitlementMonitor: mockEntitlementMonitor,
                                                              authenticationManager: mockAuthenticationManager,
                                                              pixelHandler: mockPixelHandler,
                                                              stopAction: mockStopAction,
                                                              freemiumDBPUserStateManager: mockFreemiumDBPUserStateManager)
        await stopper.validateRunPrerequisitesAndStopAgentIfNecessary()

        XCTAssertFalse(mockStopAction.wasStopCalled)
    }

    func testErrorEntitlement_thenStopAgentIsNotCalled() async {
        mockAuthenticationManager.isUserAuthenticatedValue = true
        mockAuthenticationManager.shouldThrowEntitlementError = true
        mockDataManager.profileToReturn = fakeProfile

        let stopper = DefaultDataBrokerProtectionAgentStopper(dataManager: mockDataManager,
                                                              entitlementMonitor: mockEntitlementMonitor,
                                                              authenticationManager: mockAuthenticationManager,
                                                              pixelHandler: mockPixelHandler,
                                                              stopAction: mockStopAction,
                                                              freemiumDBPUserStateManager: mockFreemiumDBPUserStateManager)
        await stopper.validateRunPrerequisitesAndStopAgentIfNecessary()

        XCTAssertFalse(mockStopAction.wasStopCalled)
    }

    func testValidEntitlement_andUserIsNotFreemium_thenStopAgentIsNotCalled() async {
        mockAuthenticationManager.isUserAuthenticatedValue = true
        mockAuthenticationManager.hasValidEntitlementValue = true
        mockDataManager.profileToReturn = fakeProfile
        mockFreemiumDBPUserStateManager.didActivate = false

        let stopper = DefaultDataBrokerProtectionAgentStopper(dataManager: mockDataManager,
                                                              entitlementMonitor: mockEntitlementMonitor,
                                                              authenticationManager: mockAuthenticationManager,
                                                              pixelHandler: mockPixelHandler,
                                                              stopAction: mockStopAction,
                                                              freemiumDBPUserStateManager: mockFreemiumDBPUserStateManager)
        await stopper.validateRunPrerequisitesAndStopAgentIfNecessary()

        XCTAssertFalse(mockStopAction.wasStopCalled)
    }

    func testValidEntitlement_andUserIsFreemium_thenStopAgentIsNotCalled() async {
        mockAuthenticationManager.isUserAuthenticatedValue = true
        mockAuthenticationManager.hasValidEntitlementValue = true
        mockDataManager.profileToReturn = fakeProfile
        mockFreemiumDBPUserStateManager.didActivate = false

        let stopper = DefaultDataBrokerProtectionAgentStopper(dataManager: mockDataManager,
                                                              entitlementMonitor: mockEntitlementMonitor,
                                                              authenticationManager: mockAuthenticationManager,
                                                              pixelHandler: mockPixelHandler,
                                                              stopAction: mockStopAction,
                                                              freemiumDBPUserStateManager: mockFreemiumDBPUserStateManager)
        await stopper.validateRunPrerequisitesAndStopAgentIfNecessary()

        XCTAssertFalse(mockStopAction.wasStopCalled)
    }

    func testEntitlementMonitorWithValidResult_andUserIsNotFreemium_thenStopAgentIsNotCalled() {
        mockAuthenticationManager.isUserAuthenticatedValue = true
        mockAuthenticationManager.hasValidEntitlementValue = true
        mockDataManager.profileToReturn = fakeProfile
        mockFreemiumDBPUserStateManager.didActivate = false

        let stopper = DefaultDataBrokerProtectionAgentStopper(dataManager: mockDataManager,
                                                              entitlementMonitor: mockEntitlementMonitor,
                                                              authenticationManager: mockAuthenticationManager,
                                                              pixelHandler: mockPixelHandler,
                                                              stopAction: mockStopAction,
                                                              freemiumDBPUserStateManager: mockFreemiumDBPUserStateManager)

        let expectation = XCTestExpectation(description: "Wait for monitor")
        stopper.monitorEntitlementAndStopAgentIfEntitlementIsInvalidAndUserIsNotFreemium(interval: 0.1)

        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [self] in
            XCTAssertFalse(mockStopAction.wasStopCalled)
            expectation.fulfill()
        }

        wait(for: [expectation], timeout: 3)
    }

    func testEntitlementMonitorWithValidResult_andUserIsFreemium_thenStopAgentIsNotCalled() {
        mockAuthenticationManager.isUserAuthenticatedValue = true
        mockAuthenticationManager.hasValidEntitlementValue = true
        mockDataManager.profileToReturn = fakeProfile
        mockFreemiumDBPUserStateManager.didActivate = true

        let stopper = DefaultDataBrokerProtectionAgentStopper(dataManager: mockDataManager,
                                                              entitlementMonitor: mockEntitlementMonitor,
                                                              authenticationManager: mockAuthenticationManager,
                                                              pixelHandler: mockPixelHandler,
                                                              stopAction: mockStopAction,
                                                              freemiumDBPUserStateManager: mockFreemiumDBPUserStateManager)

        let expectation = XCTestExpectation(description: "Wait for monitor")
        stopper.monitorEntitlementAndStopAgentIfEntitlementIsInvalidAndUserIsNotFreemium(interval: 0.1)

        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [self] in
            XCTAssertFalse(mockStopAction.wasStopCalled)
            expectation.fulfill()
        }

        wait(for: [expectation], timeout: 3)
    }

    func testEntitlementMonitorWithInValidResult_andUserIsNotFreemium_thenStopAgentIsCalled() {
        mockAuthenticationManager.isUserAuthenticatedValue = true
        mockAuthenticationManager.hasValidEntitlementValue = false
        mockDataManager.profileToReturn = fakeProfile
        mockFreemiumDBPUserStateManager.didActivate = false

        let stopper = DefaultDataBrokerProtectionAgentStopper(dataManager: mockDataManager,
                                                              entitlementMonitor: mockEntitlementMonitor,
                                                              authenticationManager: mockAuthenticationManager,
                                                              pixelHandler: mockPixelHandler,
                                                              stopAction: mockStopAction,
                                                              freemiumDBPUserStateManager: mockFreemiumDBPUserStateManager)

        let expectation = XCTestExpectation(description: "Wait for monitor")
        stopper.monitorEntitlementAndStopAgentIfEntitlementIsInvalidAndUserIsNotFreemium(interval: 0.1)

        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [self] in
            XCTAssertTrue(mockStopAction.wasStopCalled)
            expectation.fulfill()
        }

        wait(for: [expectation], timeout: 3)
    }

    func testEntitlementMonitorWithInValidResult_andUserIsFreemium_thenStopAgentIsNotCalled() {
        mockAuthenticationManager.isUserAuthenticatedValue = false
        mockAuthenticationManager.hasValidEntitlementValue = false
        mockDataManager.profileToReturn = fakeProfile
        mockFreemiumDBPUserStateManager.didActivate = true

        let stopper = DefaultDataBrokerProtectionAgentStopper(dataManager: mockDataManager,
                                                              entitlementMonitor: mockEntitlementMonitor,
                                                              authenticationManager: mockAuthenticationManager,
                                                              pixelHandler: mockPixelHandler,
                                                              stopAction: mockStopAction,
                                                              freemiumDBPUserStateManager: mockFreemiumDBPUserStateManager)

        let expectation = XCTestExpectation(description: "Wait for monitor")
        stopper.monitorEntitlementAndStopAgentIfEntitlementIsInvalidAndUserIsNotFreemium(interval: 0.1)

        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [self] in
            XCTAssertFalse(mockStopAction.wasStopCalled)
            expectation.fulfill()
        }

        wait(for: [expectation], timeout: 3)
    }

    func testEntitlementMonitorWithErrorResult_thenStopAgentIsNotCalled() {
        mockAuthenticationManager.isUserAuthenticatedValue = true
        mockAuthenticationManager.shouldThrowEntitlementError = true
        mockDataManager.profileToReturn = fakeProfile

        let stopper = DefaultDataBrokerProtectionAgentStopper(dataManager: mockDataManager,
                                                              entitlementMonitor: mockEntitlementMonitor,
                                                              authenticationManager: mockAuthenticationManager,
                                                              pixelHandler: mockPixelHandler,
                                                              stopAction: mockStopAction,
                                                              freemiumDBPUserStateManager: mockFreemiumDBPUserStateManager)

        let expectation = XCTestExpectation(description: "Wait for monitor")
        stopper.monitorEntitlementAndStopAgentIfEntitlementIsInvalidAndUserIsNotFreemium(interval: 0.1)

        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [self] in
            XCTAssertFalse(mockStopAction.wasStopCalled)
            expectation.fulfill()
        }

        wait(for: [expectation], timeout: 3)
    }

    // MARK: - Tenant session

    func testNotAuthenticated_needsSession_pausesInsteadOfExiting() async {
        mockAuthenticationManager.isUserAuthenticatedValue = false
        mockDataManager.profileToReturn = fakeProfile
        mockFreemiumDBPUserStateManager.didActivate = false

        let stopper = makeStopper(isTenantSessionPending: true)
        let runState = await stopper.validateRunPrerequisitesAndStopAgentIfNecessary()

        XCTAssertFalse(mockStopAction.wasStopCalled)
        XCTAssertEqual(runState, .pausedForTenantSession)
    }

    func testNotAuthenticated_needsSession_andUserIsFreemium_pausesInsteadOfRunningFreemium() async {
        mockAuthenticationManager.isUserAuthenticatedValue = false
        mockDataManager.profileToReturn = fakeProfile
        mockFreemiumDBPUserStateManager.didActivate = true

        let stopper = makeStopper(isTenantSessionPending: true)
        let runState = await stopper.validateRunPrerequisitesAndStopAgentIfNecessary()

        XCTAssertFalse(mockStopAction.wasStopCalled)
        XCTAssertEqual(runState, .pausedForTenantSession)
    }

    func testNotAuthenticated_notPending_exitsAsToday() async {
        mockAuthenticationManager.isUserAuthenticatedValue = false
        mockDataManager.profileToReturn = fakeProfile
        mockFreemiumDBPUserStateManager.didActivate = false

        let stopper = makeStopper(isTenantSessionPending: false)
        let runState = await stopper.validateRunPrerequisitesAndStopAgentIfNecessary()

        XCTAssertTrue(mockStopAction.wasStopCalled)
        XCTAssertEqual(runState, .stopped)
    }

    func testNoProfile_pending_stillExits() async {
        mockAuthenticationManager.isUserAuthenticatedValue = false
        mockDataManager.profileToReturn = nil

        let stopper = makeStopper(isTenantSessionPending: true)
        let runState = await stopper.validateRunPrerequisitesAndStopAgentIfNecessary()

        XCTAssertTrue(mockStopAction.wasStopCalled)
        XCTAssertEqual(runState, .stopped)
    }

    func testEntitlementDisabled_pending_stillExits() async {
        mockAuthenticationManager.isUserAuthenticatedValue = true
        mockAuthenticationManager.hasValidEntitlementValue = false
        mockDataManager.profileToReturn = fakeProfile
        mockFreemiumDBPUserStateManager.didActivate = false

        let stopper = makeStopper(isTenantSessionPending: true)
        let runState = await stopper.validateRunPrerequisitesAndStopAgentIfNecessary()

        XCTAssertTrue(mockStopAction.wasStopCalled)
        XCTAssertEqual(runState, .stopped)
    }

    func testAuthenticated_validEntitlement_pending_runs() async {
        mockAuthenticationManager.isUserAuthenticatedValue = true
        mockAuthenticationManager.hasValidEntitlementValue = true
        mockDataManager.profileToReturn = fakeProfile

        let stopper = makeStopper(isTenantSessionPending: true)
        let runState = await stopper.validateRunPrerequisitesAndStopAgentIfNecessary()

        XCTAssertFalse(mockStopAction.wasStopCalled)
        XCTAssertEqual(runState, .running)
    }

    func testEntitlementMonitorWithInvalidResult_notAuthenticated_pending_thenStopAgentIsNotCalled() {
        mockAuthenticationManager.isUserAuthenticatedValue = false
        mockAuthenticationManager.hasValidEntitlementValue = false
        mockDataManager.profileToReturn = fakeProfile
        mockFreemiumDBPUserStateManager.didActivate = false

        let stopper = makeStopper(isTenantSessionPending: true)

        let expectation = XCTestExpectation(description: "Wait for monitor")
        stopper.monitorEntitlementAndStopAgentIfEntitlementIsInvalidAndUserIsNotFreemium(interval: 0.1)

        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [self] in
            XCTAssertFalse(mockStopAction.wasStopCalled)
            expectation.fulfill()
        }

        wait(for: [expectation], timeout: 3)
    }

    func testEntitlementMonitorWithInvalidResult_notAuthenticated_notPending_thenStopAgentIsCalled() {
        mockAuthenticationManager.isUserAuthenticatedValue = false
        mockAuthenticationManager.hasValidEntitlementValue = false
        mockDataManager.profileToReturn = fakeProfile
        mockFreemiumDBPUserStateManager.didActivate = false

        let stopper = makeStopper(isTenantSessionPending: false)

        let expectation = XCTestExpectation(description: "Wait for monitor")
        stopper.monitorEntitlementAndStopAgentIfEntitlementIsInvalidAndUserIsNotFreemium(interval: 0.1)

        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [self] in
            XCTAssertTrue(mockStopAction.wasStopCalled)
            expectation.fulfill()
        }

        wait(for: [expectation], timeout: 3)
    }

    func testEntitlementMonitorWithInvalidResult_authenticated_pending_thenStopAgentIsCalled() {
        mockAuthenticationManager.isUserAuthenticatedValue = true
        mockAuthenticationManager.hasValidEntitlementValue = false
        mockDataManager.profileToReturn = fakeProfile
        mockFreemiumDBPUserStateManager.didActivate = false

        let stopper = makeStopper(isTenantSessionPending: true)

        let expectation = XCTestExpectation(description: "Wait for monitor")
        stopper.monitorEntitlementAndStopAgentIfEntitlementIsInvalidAndUserIsNotFreemium(interval: 0.1)

        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [self] in
            XCTAssertTrue(mockStopAction.wasStopCalled)
            expectation.fulfill()
        }

        wait(for: [expectation], timeout: 3)
    }

    // MARK: - Tenant session pause limit

    func testPausedLongerThan72Hours_exits() async {
        mockAuthenticationManager.isUserAuthenticatedValue = false
        mockDataManager.profileToReturn = fakeProfile
        let stopper = makeStopper(isTenantSessionPending: true)
        let firstRunState = await stopper.validateRunPrerequisitesAndStopAgentIfNecessary()
        XCTAssertEqual(firstRunState, .pausedForTenantSession)

        now += TimeInterval.hours(72) + 1
        let runState = await stopper.validateRunPrerequisitesAndStopAgentIfNecessary()

        XCTAssertTrue(mockStopAction.wasStopCalled)
        XCTAssertEqual(runState, .stopped)
    }

    func testPausedLessThan72Hours_staysPaused() async {
        mockAuthenticationManager.isUserAuthenticatedValue = false
        mockDataManager.profileToReturn = fakeProfile
        let stopper = makeStopper(isTenantSessionPending: true)
        await stopper.validateRunPrerequisitesAndStopAgentIfNecessary()

        now += TimeInterval.hours(71)
        let runState = await stopper.validateRunPrerequisitesAndStopAgentIfNecessary()

        XCTAssertFalse(mockStopAction.wasStopCalled)
        XCTAssertEqual(runState, .pausedForTenantSession)
    }

    func testPauseCleared_onSessionAdopted() async {
        mockAuthenticationManager.isUserAuthenticatedValue = false
        mockAuthenticationManager.hasValidEntitlementValue = true
        mockDataManager.profileToReturn = fakeProfile
        var isTenantSessionPending = true
        let stopper = makeStopper(isTenantSessionPending: { isTenantSessionPending })
        await stopper.validateRunPrerequisitesAndStopAgentIfNecessary()

        now += TimeInterval.hours(1)
        mockAuthenticationManager.isUserAuthenticatedValue = true
        isTenantSessionPending = false
        let adoptedRunState = await stopper.validateRunPrerequisitesAndStopAgentIfNecessary()
        XCTAssertEqual(adoptedRunState, .running)

        now += TimeInterval.hours(72)
        mockAuthenticationManager.isUserAuthenticatedValue = false
        isTenantSessionPending = true
        let runState = await stopper.validateRunPrerequisitesAndStopAgentIfNecessary()

        XCTAssertFalse(mockStopAction.wasStopCalled)
        XCTAssertEqual(runState, .pausedForTenantSession)
    }

    func testPauseExpired_newStopperOnSameStore_stillStops() async {
        mockAuthenticationManager.isUserAuthenticatedValue = false
        mockDataManager.profileToReturn = fakeProfile
        await makeStopper(isTenantSessionPending: true).validateRunPrerequisitesAndStopAgentIfNecessary()
        now += TimeInterval.hours(73)
        await makeStopper(isTenantSessionPending: true).validateRunPrerequisitesAndStopAgentIfNecessary()
        mockStopAction.reset()

        let runState = await makeStopper(isTenantSessionPending: true).validateRunPrerequisitesAndStopAgentIfNecessary()

        XCTAssertTrue(mockStopAction.wasStopCalled)
        XCTAssertEqual(runState, .stopped)
    }

    func testPauseExpired_thenSessionAdopted_resumes() async {
        mockAuthenticationManager.isUserAuthenticatedValue = false
        mockAuthenticationManager.hasValidEntitlementValue = true
        mockDataManager.profileToReturn = fakeProfile
        var isTenantSessionPending = true
        let stopper = makeStopper(isTenantSessionPending: { isTenantSessionPending })
        await stopper.validateRunPrerequisitesAndStopAgentIfNecessary()
        now += TimeInterval.hours(73)
        let expiredRunState = await stopper.validateRunPrerequisitesAndStopAgentIfNecessary()
        XCTAssertEqual(expiredRunState, .stopped)
        mockStopAction.reset()

        mockAuthenticationManager.isUserAuthenticatedValue = true
        isTenantSessionPending = false
        let runState = await stopper.validateRunPrerequisitesAndStopAgentIfNecessary()

        XCTAssertEqual(runState, .running)
        XCTAssertFalse(mockStopAction.wasStopCalled)
        XCTAssertNil(pauseStore.object(forKey: DefaultDataBrokerProtectionAgentStopper.tenantSessionPauseStartKey))
    }

    func testEntitlementMonitor_pausedLongerThan72Hours_thenStopAgentIsCalled() {
        mockAuthenticationManager.isUserAuthenticatedValue = false
        mockAuthenticationManager.hasValidEntitlementValue = false
        mockDataManager.profileToReturn = fakeProfile
        mockFreemiumDBPUserStateManager.didActivate = true
        pauseStore.set(now - TimeInterval.hours(73), forKey: DefaultDataBrokerProtectionAgentStopper.tenantSessionPauseStartKey)
        let stopper = makeStopper(isTenantSessionPending: true)

        let expectation = XCTestExpectation(description: "Wait for monitor")
        stopper.monitorEntitlementAndStopAgentIfEntitlementIsInvalidAndUserIsNotFreemium(interval: 0.1)

        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [self] in
            XCTAssertTrue(mockStopAction.wasStopCalled)
            expectation.fulfill()
        }

        wait(for: [expectation], timeout: 3)
    }

    private func makeStopper(isTenantSessionPending: Bool) -> DefaultDataBrokerProtectionAgentStopper {
        makeStopper(isTenantSessionPending: { isTenantSessionPending })
    }

    private func makeStopper(isTenantSessionPending: @escaping () -> Bool) -> DefaultDataBrokerProtectionAgentStopper {
        DefaultDataBrokerProtectionAgentStopper(dataManager: mockDataManager,
                                                entitlementMonitor: mockEntitlementMonitor,
                                                authenticationManager: mockAuthenticationManager,
                                                pixelHandler: mockPixelHandler,
                                                stopAction: mockStopAction,
                                                freemiumDBPUserStateManager: mockFreemiumDBPUserStateManager,
                                                isTenantSessionPending: isTenantSessionPending,
                                                pauseStore: pauseStore,
                                                now: { [unowned self] in now })
    }
}
