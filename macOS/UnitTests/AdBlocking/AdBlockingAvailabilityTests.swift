//
//  AdBlockingAvailabilityTests.swift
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

import FeatureFlags_macOS
import PrivacyConfig
import WebExtensions
import XCTest
@testable import DuckDuckGo_Privacy_Browser

@available(macOS 15.4, *)
final class AdBlockingAvailabilityTests: XCTestCase {

    private var flags: MockFeatureFlagger!
    private var isEnabledByUser = false

    override func setUp() {
        super.setUp()
        flags = MockFeatureFlagger(featuresStub: [:])
        isEnabledByUser = false
    }

    override func tearDown() {
        flags = nil
        super.tearDown()
    }

    private func makeSUT() -> AdBlockingAvailability {
        AdBlockingAvailability(featureFlagger: flags, isEnabledByUserProvider: { [unowned self] in self.isEnabledByUser })
    }

    private func setFlags(_ enabled: [FeatureFlag]) {
        flags.featuresStub = Dictionary(uniqueKeysWithValues: enabled.map { ($0.rawValue, true) })
    }

    func testWhenAllUsersScriptsFlagIsOnThenAllUsersScriptsAreEnabled() {
        setFlags([.adBlockingExtension, .adBlockingExtensionAllUsersScripts])

        XCTAssertTrue(makeSUT().isAllUsersScriptsEnabled)
    }

    func testWhenAllUsersScriptsFlagIsOffThenAllUsersScriptsAreDisabled() {
        setFlags([.adBlockingExtension])

        XCTAssertFalse(makeSUT().isAllUsersScriptsEnabled)
    }

    func testWhenAllUsersScriptsFlagIsOnThenExtensionIsInstalledWithAdBlockingOff() {
        setFlags([.adBlockingExtension, .adBlockingExtensionAllUsersScripts])
        let sut = makeSUT()

        XCTAssertFalse(sut.isEnabled)
        XCTAssertTrue(sut.shouldInstallExtension)
    }

    func testWhenAdBlockingExtensionFlagIsOffThenExtensionIsNotInstalledForAllUsersScripts() {
        setFlags([.adBlockingExtensionAllUsersScripts])
        isEnabledByUser = true

        XCTAssertFalse(makeSUT().shouldInstallExtension)
    }

    func testWhenFlagsAndUserSettingChangeWhileRunningThenInstallFollows() {
        let sut = makeSUT()
        setFlags([.adBlockingExtension])
        XCTAssertFalse(sut.shouldInstallExtension)

        isEnabledByUser = true
        XCTAssertTrue(sut.shouldInstallExtension)

        isEnabledByUser = false
        setFlags([.adBlockingExtension, .adBlockingExtensionAllUsersScripts])
        XCTAssertTrue(sut.shouldInstallExtension)

        setFlags([.adBlockingExtension])
        XCTAssertFalse(sut.shouldInstallExtension)
    }
}
