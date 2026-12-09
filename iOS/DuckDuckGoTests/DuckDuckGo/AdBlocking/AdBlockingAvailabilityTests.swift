//
//  AdBlockingAvailabilityTests.swift
//  DuckDuckGo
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

import FeatureFlags_iOS
import WebExtensions
import XCTest

@testable import DuckDuckGo

@available(iOS 18.4, *)
final class AdBlockingAvailabilityTests: XCTestCase {

    private var mockFeatureFlagger: MockFeatureFlagger!
    private var isEnabledByUser = false

    override func setUp() {
        super.setUp()
        mockFeatureFlagger = MockFeatureFlagger()
        mockFeatureFlagger.enabledFeatureFlags = [.adBlockingExtension]
        isEnabledByUser = false
    }

    override func tearDown() {
        mockFeatureFlagger = nil
        super.tearDown()
    }

    private func makeSUT(isNativeMessagingSupported: Bool = true) -> AdBlockingAvailability {
        AdBlockingAvailability(featureFlagger: mockFeatureFlagger,
                               nativeMessagingSupport: NativeMessagingSupport(isSupported: isNativeMessagingSupported),
                               isEnabledByUserProvider: { [unowned self] in self.isEnabledByUser })
    }

    func testWhenAllUsersScriptsFlagIsOnThenAllUsersScriptsAreEnabled() {
        mockFeatureFlagger.enabledFeatureFlags = [.adBlockingExtension, .adBlockingExtensionAllUsersScripts]

        XCTAssertTrue(makeSUT().isAllUsersScriptsEnabled)
    }

    func testWhenAllUsersScriptsFlagIsOffThenAllUsersScriptsAreDisabled() {
        XCTAssertFalse(makeSUT().isAllUsersScriptsEnabled)
    }

    // Without native messaging the extension can't read the state, so it assumes ad blocking is on.
    func testWhenNativeMessagingIsNotSupportedThenAllUsersScriptsAreDisabled() {
        mockFeatureFlagger.enabledFeatureFlags = [.adBlockingExtension, .adBlockingExtensionAllUsersScripts]
        let sut = makeSUT(isNativeMessagingSupported: false)

        XCTAssertFalse(sut.isAllUsersScriptsEnabled)
        XCTAssertFalse(sut.shouldInstallExtension)
    }

    func testWhenNativeMessagingIsNotSupportedThenExtensionIsStillInstalledWithAdBlockingOn() {
        isEnabledByUser = true

        XCTAssertTrue(makeSUT(isNativeMessagingSupported: false).shouldInstallExtension)
    }

    func testWhenAllUsersScriptsFlagIsOnThenExtensionIsInstalledWithAdBlockingOff() {
        mockFeatureFlagger.enabledFeatureFlags = [.adBlockingExtension, .adBlockingExtensionAllUsersScripts]
        let sut = makeSUT()

        XCTAssertFalse(sut.isEnabled)
        XCTAssertTrue(sut.shouldInstallExtension)
    }

    func testWhenAdBlockingExtensionFlagIsOffThenExtensionIsNotInstalledForAllUsersScripts() {
        mockFeatureFlagger.enabledFeatureFlags = [.adBlockingExtensionAllUsersScripts]
        isEnabledByUser = true

        XCTAssertFalse(makeSUT().shouldInstallExtension)
    }

    func testWhenFlagsAndUserSettingChangeWhileRunningThenInstallFollows() {
        let sut = makeSUT()
        XCTAssertFalse(sut.shouldInstallExtension)

        isEnabledByUser = true
        XCTAssertTrue(sut.shouldInstallExtension)

        isEnabledByUser = false
        mockFeatureFlagger.enabledFeatureFlags = [.adBlockingExtension, .adBlockingExtensionAllUsersScripts]
        XCTAssertTrue(sut.shouldInstallExtension)

        mockFeatureFlagger.enabledFeatureFlags = [.adBlockingExtension]
        XCTAssertFalse(sut.shouldInstallExtension)
    }
}
