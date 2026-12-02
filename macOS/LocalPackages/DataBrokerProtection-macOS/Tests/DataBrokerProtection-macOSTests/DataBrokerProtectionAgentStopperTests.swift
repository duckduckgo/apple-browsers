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
        mockAuthenticationManager.entitlementStatusValue = .enabled
        mockDataManager.profileToReturn = nil
        mockFreemiumDBPUserStateManager.didActivate = false

        let stopper = DefaultDataBrokerProtectionAgentStopper(dataManager: mockDataManager,
                                                              entitlementMonitor: mockEntitlementMonitor,
                                                              authenticationManager: mockAuthenticationManager,
                                                              pixelHandler: mockPixelHandler,
                                                              stopAction: mockStopAction,
                                                              freemiumDBPUserStateManager: mockFreemiumDBPUserStateManager,
                                                              featureFlagger: MockDBPFeatureFlagger())
        await stopper.validateRunPrerequisitesAndStopAgentIfNecessary()

        XCTAssertTrue(mockStopAction.wasStopCalled)
    }

    func testNoProfile_andUserIsNotAuthenticated_andUserIsFreemium_thenStopAgentIsCalled() async {
        mockAuthenticationManager.isUserAuthenticatedValue = false
        mockAuthenticationManager.entitlementStatusValue = .enabled
        mockDataManager.profileToReturn = nil
        mockFreemiumDBPUserStateManager.didActivate = true

        let stopper = DefaultDataBrokerProtectionAgentStopper(dataManager: mockDataManager,
                                                              entitlementMonitor: mockEntitlementMonitor,
                                                              authenticationManager: mockAuthenticationManager,
                                                              pixelHandler: mockPixelHandler,
                                                              stopAction: mockStopAction,
                                                              freemiumDBPUserStateManager: mockFreemiumDBPUserStateManager,
                                                              featureFlagger: MockDBPFeatureFlagger())
        await stopper.validateRunPrerequisitesAndStopAgentIfNecessary()

        XCTAssertTrue(mockStopAction.wasStopCalled)
    }

    func testNoProfile_andUserIsAuthenticated_andUserIsNotFreemium_thenStopAgentIsCalled() async {
        mockAuthenticationManager.isUserAuthenticatedValue = true
        mockAuthenticationManager.entitlementStatusValue = .enabled
        mockDataManager.profileToReturn = nil
        mockFreemiumDBPUserStateManager.didActivate = false

        let stopper = DefaultDataBrokerProtectionAgentStopper(dataManager: mockDataManager,
                                                              entitlementMonitor: mockEntitlementMonitor,
                                                              authenticationManager: mockAuthenticationManager,
                                                              pixelHandler: mockPixelHandler,
                                                              stopAction: mockStopAction,
                                                              freemiumDBPUserStateManager: mockFreemiumDBPUserStateManager,
                                                              featureFlagger: MockDBPFeatureFlagger())
        await stopper.validateRunPrerequisitesAndStopAgentIfNecessary()

        XCTAssertTrue(mockStopAction.wasStopCalled)
    }

    func testNoProfile_andUserIsAuthenticated_andUserIsFreemium_thenStopAgentIsCalled() async {
        mockAuthenticationManager.isUserAuthenticatedValue = true
        mockAuthenticationManager.entitlementStatusValue = .enabled
        mockDataManager.profileToReturn = nil
        mockFreemiumDBPUserStateManager.didActivate = true

        let stopper = DefaultDataBrokerProtectionAgentStopper(dataManager: mockDataManager,
                                                              entitlementMonitor: mockEntitlementMonitor,
                                                              authenticationManager: mockAuthenticationManager,
                                                              pixelHandler: mockPixelHandler,
                                                              stopAction: mockStopAction,
                                                              freemiumDBPUserStateManager: mockFreemiumDBPUserStateManager,
                                                              featureFlagger: MockDBPFeatureFlagger())
        await stopper.validateRunPrerequisitesAndStopAgentIfNecessary()

        XCTAssertTrue(mockStopAction.wasStopCalled)
    }

    func testInvalidEntitlement_andUserIsNotAuthenticated_andUserIsNotFreemium_thenStopAgentIsCalled() async {
        mockAuthenticationManager.isUserAuthenticatedValue = false
        mockAuthenticationManager.entitlementStatusValue = .disabled
        mockDataManager.profileToReturn = fakeProfile
        mockFreemiumDBPUserStateManager.didActivate = false

        let stopper = DefaultDataBrokerProtectionAgentStopper(dataManager: mockDataManager,
                                                              entitlementMonitor: mockEntitlementMonitor,
                                                              authenticationManager: mockAuthenticationManager,
                                                              pixelHandler: mockPixelHandler,
                                                              stopAction: mockStopAction,
                                                              freemiumDBPUserStateManager: mockFreemiumDBPUserStateManager,
                                                              featureFlagger: MockDBPFeatureFlagger())
        await stopper.validateRunPrerequisitesAndStopAgentIfNecessary()

        XCTAssertTrue(mockStopAction.wasStopCalled)
    }

    func testInvalidEntitlement_andUserIsNotAuthenticated_andUserIsFreemium_thenStopAgentIsNotCalled() async {
        mockAuthenticationManager.isUserAuthenticatedValue = false
        mockAuthenticationManager.entitlementStatusValue = .disabled
        mockDataManager.profileToReturn = fakeProfile
        mockFreemiumDBPUserStateManager.didActivate = true

        let stopper = DefaultDataBrokerProtectionAgentStopper(dataManager: mockDataManager,
                                                              entitlementMonitor: mockEntitlementMonitor,
                                                              authenticationManager: mockAuthenticationManager,
                                                              pixelHandler: mockPixelHandler,
                                                              stopAction: mockStopAction,
                                                              freemiumDBPUserStateManager: mockFreemiumDBPUserStateManager,
                                                              featureFlagger: MockDBPFeatureFlagger())
        await stopper.validateRunPrerequisitesAndStopAgentIfNecessary()

        XCTAssertFalse(mockStopAction.wasStopCalled)
    }

    func testInvalidEntitlement_andUserIsAuthenticated_andUserIsNotFreemium_thenStopAgentIsCalled() async {
        mockAuthenticationManager.isUserAuthenticatedValue = true
        mockAuthenticationManager.entitlementStatusValue = .disabled
        mockDataManager.profileToReturn = fakeProfile
        mockFreemiumDBPUserStateManager.didActivate = false

        let stopper = DefaultDataBrokerProtectionAgentStopper(dataManager: mockDataManager,
                                                              entitlementMonitor: mockEntitlementMonitor,
                                                              authenticationManager: mockAuthenticationManager,
                                                              pixelHandler: mockPixelHandler,
                                                              stopAction: mockStopAction,
                                                              freemiumDBPUserStateManager: mockFreemiumDBPUserStateManager,
                                                              featureFlagger: MockDBPFeatureFlagger())
        await stopper.validateRunPrerequisitesAndStopAgentIfNecessary()

        XCTAssertTrue(mockStopAction.wasStopCalled)
    }

    func testInvalidEntitlement_andUserIsAuthenticated_andUserIsFreemium_thenStopAgentIsCalled() async {
        mockAuthenticationManager.isUserAuthenticatedValue = true
        mockAuthenticationManager.entitlementStatusValue = .disabled
        mockDataManager.profileToReturn = fakeProfile
        mockFreemiumDBPUserStateManager.didActivate = true

        let stopper = DefaultDataBrokerProtectionAgentStopper(dataManager: mockDataManager,
                                                              entitlementMonitor: mockEntitlementMonitor,
                                                              authenticationManager: mockAuthenticationManager,
                                                              pixelHandler: mockPixelHandler,
                                                              stopAction: mockStopAction,
                                                              freemiumDBPUserStateManager: mockFreemiumDBPUserStateManager,
                                                              featureFlagger: MockDBPFeatureFlagger())
        await stopper.validateRunPrerequisitesAndStopAgentIfNecessary()

        XCTAssertTrue(mockStopAction.wasStopCalled)
    }

    func testFlagOff_userNotAuthenticated_andUserIsNotFreemium_thenStopAgentIsCalled() async {
        mockAuthenticationManager.isUserAuthenticatedValue = false
        mockAuthenticationManager.entitlementStatusValue = .enabled
        mockDataManager.profileToReturn = fakeProfile
        mockFreemiumDBPUserStateManager.didActivate = false

        let stopper = DefaultDataBrokerProtectionAgentStopper(dataManager: mockDataManager,
                                                              entitlementMonitor: mockEntitlementMonitor,
                                                              authenticationManager: mockAuthenticationManager,
                                                              pixelHandler: mockPixelHandler,
                                                              stopAction: mockStopAction,
                                                              freemiumDBPUserStateManager: mockFreemiumDBPUserStateManager,
                                                              featureFlagger: MockDBPFeatureFlagger(isEntitlementCheckErrorHandlingOn: false))
        await stopper.validateRunPrerequisitesAndStopAgentIfNecessary()

        XCTAssertTrue(mockStopAction.wasStopCalled)
    }

    func testUserNotAuthenticated_andUserIsNotFreemium_andNoTokenCanBeRead_thenStopAgentIsCalled() async {
        mockAuthenticationManager.isUserAuthenticatedValue = false
        mockAuthenticationManager.entitlementStatusValue = .error(.noToken)
        mockDataManager.profileToReturn = fakeProfile
        mockFreemiumDBPUserStateManager.didActivate = false

        let stopper = DefaultDataBrokerProtectionAgentStopper(dataManager: mockDataManager,
                                                              entitlementMonitor: mockEntitlementMonitor,
                                                              authenticationManager: mockAuthenticationManager,
                                                              pixelHandler: mockPixelHandler,
                                                              stopAction: mockStopAction,
                                                              freemiumDBPUserStateManager: mockFreemiumDBPUserStateManager,
                                                              featureFlagger: MockDBPFeatureFlagger())
        await stopper.validateRunPrerequisitesAndStopAgentIfNecessary()

        XCTAssertTrue(mockStopAction.wasStopCalled)
    }

    func testUserNotAuthenticated_andUserIsFreemium_thenStopAgentIsNotCalled() async {
        mockAuthenticationManager.isUserAuthenticatedValue = false
        mockAuthenticationManager.entitlementStatusValue = .enabled
        mockDataManager.profileToReturn = fakeProfile
        mockFreemiumDBPUserStateManager.didActivate = true

        let stopper = DefaultDataBrokerProtectionAgentStopper(dataManager: mockDataManager,
                                                              entitlementMonitor: mockEntitlementMonitor,
                                                              authenticationManager: mockAuthenticationManager,
                                                              pixelHandler: mockPixelHandler,
                                                              stopAction: mockStopAction,
                                                              freemiumDBPUserStateManager: mockFreemiumDBPUserStateManager,
                                                              featureFlagger: MockDBPFeatureFlagger())
        await stopper.validateRunPrerequisitesAndStopAgentIfNecessary()

        XCTAssertFalse(mockStopAction.wasStopCalled)
    }

    func testErrorEntitlement_thenStopAgentIsNotCalled() async {
        mockAuthenticationManager.isUserAuthenticatedValue = true
        mockAuthenticationManager.entitlementStatusValue = .error(.network)
        mockDataManager.profileToReturn = fakeProfile

        let stopper = DefaultDataBrokerProtectionAgentStopper(dataManager: mockDataManager,
                                                              entitlementMonitor: mockEntitlementMonitor,
                                                              authenticationManager: mockAuthenticationManager,
                                                              pixelHandler: mockPixelHandler,
                                                              stopAction: mockStopAction,
                                                              freemiumDBPUserStateManager: mockFreemiumDBPUserStateManager,
                                                              featureFlagger: MockDBPFeatureFlagger())
        await stopper.validateRunPrerequisitesAndStopAgentIfNecessary()

        XCTAssertFalse(mockStopAction.wasStopCalled)
    }

    func testValidEntitlement_andUserIsNotFreemium_thenStopAgentIsNotCalled() async {
        mockAuthenticationManager.isUserAuthenticatedValue = true
        mockAuthenticationManager.entitlementStatusValue = .enabled
        mockDataManager.profileToReturn = fakeProfile
        mockFreemiumDBPUserStateManager.didActivate = false

        let stopper = DefaultDataBrokerProtectionAgentStopper(dataManager: mockDataManager,
                                                              entitlementMonitor: mockEntitlementMonitor,
                                                              authenticationManager: mockAuthenticationManager,
                                                              pixelHandler: mockPixelHandler,
                                                              stopAction: mockStopAction,
                                                              freemiumDBPUserStateManager: mockFreemiumDBPUserStateManager,
                                                              featureFlagger: MockDBPFeatureFlagger())
        await stopper.validateRunPrerequisitesAndStopAgentIfNecessary()

        XCTAssertFalse(mockStopAction.wasStopCalled)
    }

    func testValidEntitlement_andUserIsFreemium_thenStopAgentIsNotCalled() async {
        mockAuthenticationManager.isUserAuthenticatedValue = true
        mockAuthenticationManager.entitlementStatusValue = .enabled
        mockDataManager.profileToReturn = fakeProfile
        mockFreemiumDBPUserStateManager.didActivate = false

        let stopper = DefaultDataBrokerProtectionAgentStopper(dataManager: mockDataManager,
                                                              entitlementMonitor: mockEntitlementMonitor,
                                                              authenticationManager: mockAuthenticationManager,
                                                              pixelHandler: mockPixelHandler,
                                                              stopAction: mockStopAction,
                                                              freemiumDBPUserStateManager: mockFreemiumDBPUserStateManager,
                                                              featureFlagger: MockDBPFeatureFlagger())
        await stopper.validateRunPrerequisitesAndStopAgentIfNecessary()

        XCTAssertFalse(mockStopAction.wasStopCalled)
    }

    func testEntitlementMonitorWithValidResult_andUserIsNotFreemium_thenStopAgentIsNotCalled() {
        mockAuthenticationManager.isUserAuthenticatedValue = true
        mockAuthenticationManager.entitlementStatusValue = .enabled
        mockDataManager.profileToReturn = fakeProfile
        mockFreemiumDBPUserStateManager.didActivate = false

        let stopper = DefaultDataBrokerProtectionAgentStopper(dataManager: mockDataManager,
                                                              entitlementMonitor: mockEntitlementMonitor,
                                                              authenticationManager: mockAuthenticationManager,
                                                              pixelHandler: mockPixelHandler,
                                                              stopAction: mockStopAction,
                                                              freemiumDBPUserStateManager: mockFreemiumDBPUserStateManager,
                                                              featureFlagger: MockDBPFeatureFlagger())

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
        mockAuthenticationManager.entitlementStatusValue = .enabled
        mockDataManager.profileToReturn = fakeProfile
        mockFreemiumDBPUserStateManager.didActivate = true

        let stopper = DefaultDataBrokerProtectionAgentStopper(dataManager: mockDataManager,
                                                              entitlementMonitor: mockEntitlementMonitor,
                                                              authenticationManager: mockAuthenticationManager,
                                                              pixelHandler: mockPixelHandler,
                                                              stopAction: mockStopAction,
                                                              freemiumDBPUserStateManager: mockFreemiumDBPUserStateManager,
                                                              featureFlagger: MockDBPFeatureFlagger())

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
        mockAuthenticationManager.entitlementStatusValue = .disabled
        mockDataManager.profileToReturn = fakeProfile
        mockFreemiumDBPUserStateManager.didActivate = false

        let stopper = DefaultDataBrokerProtectionAgentStopper(dataManager: mockDataManager,
                                                              entitlementMonitor: mockEntitlementMonitor,
                                                              authenticationManager: mockAuthenticationManager,
                                                              pixelHandler: mockPixelHandler,
                                                              stopAction: mockStopAction,
                                                              freemiumDBPUserStateManager: mockFreemiumDBPUserStateManager,
                                                              featureFlagger: MockDBPFeatureFlagger())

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
        mockAuthenticationManager.entitlementStatusValue = .disabled
        mockDataManager.profileToReturn = fakeProfile
        mockFreemiumDBPUserStateManager.didActivate = true

        let stopper = DefaultDataBrokerProtectionAgentStopper(dataManager: mockDataManager,
                                                              entitlementMonitor: mockEntitlementMonitor,
                                                              authenticationManager: mockAuthenticationManager,
                                                              pixelHandler: mockPixelHandler,
                                                              stopAction: mockStopAction,
                                                              freemiumDBPUserStateManager: mockFreemiumDBPUserStateManager,
                                                              featureFlagger: MockDBPFeatureFlagger())

        let expectation = XCTestExpectation(description: "Wait for monitor")
        stopper.monitorEntitlementAndStopAgentIfEntitlementIsInvalidAndUserIsNotFreemium(interval: 0.1)

        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [self] in
            XCTAssertFalse(mockStopAction.wasStopCalled)
            expectation.fulfill()
        }

        wait(for: [expectation], timeout: 3)
    }

    func testEntitlementMonitor_noTokenCanBeRead_andUserIsNotFreemium_thenStopAgentIsCalled() {
        mockAuthenticationManager.isUserAuthenticatedValue = false
        mockAuthenticationManager.entitlementStatusValue = .error(.noToken)
        mockDataManager.profileToReturn = fakeProfile
        mockFreemiumDBPUserStateManager.didActivate = false

        let stopper = DefaultDataBrokerProtectionAgentStopper(dataManager: mockDataManager,
                                                              entitlementMonitor: mockEntitlementMonitor,
                                                              authenticationManager: mockAuthenticationManager,
                                                              pixelHandler: mockPixelHandler,
                                                              stopAction: mockStopAction,
                                                              freemiumDBPUserStateManager: mockFreemiumDBPUserStateManager,
                                                              featureFlagger: MockDBPFeatureFlagger())

        let expectation = XCTestExpectation(description: "Wait for monitor")
        stopper.monitorEntitlementAndStopAgentIfEntitlementIsInvalidAndUserIsNotFreemium(interval: 0.1)

        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [self] in
            XCTAssertTrue(mockStopAction.wasStopCalled)
            expectation.fulfill()
        }

        wait(for: [expectation], timeout: 3)
    }

    func testEntitlementMonitorWithErrorResult_thenStopAgentIsNotCalled() {
        mockAuthenticationManager.isUserAuthenticatedValue = true
        mockAuthenticationManager.entitlementStatusValue = .error(.network)
        mockDataManager.profileToReturn = fakeProfile

        let stopper = DefaultDataBrokerProtectionAgentStopper(dataManager: mockDataManager,
                                                              entitlementMonitor: mockEntitlementMonitor,
                                                              authenticationManager: mockAuthenticationManager,
                                                              pixelHandler: mockPixelHandler,
                                                              stopAction: mockStopAction,
                                                              freemiumDBPUserStateManager: mockFreemiumDBPUserStateManager,
                                                              featureFlagger: MockDBPFeatureFlagger())

        let expectation = XCTestExpectation(description: "Wait for monitor")
        stopper.monitorEntitlementAndStopAgentIfEntitlementIsInvalidAndUserIsNotFreemium(interval: 0.1)

        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [self] in
            XCTAssertFalse(mockStopAction.wasStopCalled)
            expectation.fulfill()
        }

        wait(for: [expectation], timeout: 3)
    }
}
