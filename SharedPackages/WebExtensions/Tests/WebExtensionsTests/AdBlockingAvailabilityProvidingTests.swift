//
//  AdBlockingAvailabilityProvidingTests.swift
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
import WebExtensions
import WebExtensionsTestSupport

final class AdBlockingAvailabilityProvidingTests: XCTestCase {

    // MARK: - shouldInstallExtension

    func testWhenAdBlockingIsOnThenExtensionIsInstalled() {
        let availability = MockAdBlockingAvailability(isEnabledByUser: true)

        XCTAssertTrue(availability.shouldInstallExtension)
    }

    func testWhenAdBlockingAndAllUsersScriptsAreOffThenExtensionIsNotInstalled() {
        let availability = MockAdBlockingAvailability(isEnabledByUser: false, isAllUsersScriptsEnabled: false)

        XCTAssertFalse(availability.shouldInstallExtension)
    }

    func testWhenAllUsersScriptsAreOnThenExtensionIsInstalledWithAdBlockingOff() {
        let availability = MockAdBlockingAvailability(isEnabledByUser: false, isAllUsersScriptsEnabled: true)

        XCTAssertTrue(availability.shouldInstallExtension)
        XCTAssertFalse(availability.isEnabled)
    }

    func testWhenAdBlockingIsDisabledUntilRelaunchThenExtensionIsInstalledOnlyForAllUsersScripts() {
        let availability = MockAdBlockingAvailability(isEnabledByUser: true, isDisabledUntilRelaunch: true)
        XCTAssertFalse(availability.shouldInstallExtension)

        availability.isAllUsersScriptsEnabled = true
        XCTAssertTrue(availability.shouldInstallExtension)
    }

    func testWhenRemotelyDisabledThenExtensionIsNotInstalledForAllUsersScripts() {
        let availability = MockAdBlockingAvailability(isEnabledByUser: true, isRemotelyDisabled: true, isAllUsersScriptsEnabled: true)

        XCTAssertFalse(availability.shouldInstallExtension)
    }

    func testWhenFeatureIsNotSupportedThenExtensionIsNotInstalledForAllUsersScripts() {
        let availability = MockAdBlockingAvailability(isFeatureSupported: false, isEnabledByUser: true, isAllUsersScriptsEnabled: true)

        XCTAssertFalse(availability.shouldInstallExtension)
    }

    // MARK: - AdBlockingExtensionState

    func testExtensionStateReadsAdBlockingAndAllUsersScripts() {
        let availability = MockAdBlockingAvailability(isEnabledByUser: true, isAllUsersScriptsEnabled: true)
        XCTAssertEqual(AdBlockingExtensionState(availability: availability), AdBlockingExtensionState(adBlocking: true, allUsers: true))

        availability.isDisabledUntilRelaunch = true
        XCTAssertEqual(AdBlockingExtensionState(availability: availability), AdBlockingExtensionState(adBlocking: false, allUsers: true))
    }
}
