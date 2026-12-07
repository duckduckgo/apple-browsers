//
//  NetworkProtectionTunnelControllerTests.swift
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

import XCTest
import Combine
import Common
import PrivacyConfig
import VPN
@_spi(Testing) import WideEvent
@_spi(Testing) import Subscription
@testable import DuckDuckGo

final class NetworkProtectionTunnelControllerTests: XCTestCase {

    private var tokenHandler: StubSubscriptionTokenHandler!
    private var wideEvent: WideEventMock!
    private var settingsDefaults: UserDefaults!
    private var controller: NetworkProtectionTunnelController!
    private var cancellables: Set<AnyCancellable>!

    override func setUp() {
        super.setUp()
        tokenHandler = StubSubscriptionTokenHandler()
        wideEvent = WideEventMock()
        settingsDefaults = UserDefaults(suiteName: "NetworkProtectionTunnelControllerTests-\(UUID().uuidString)")
        cancellables = []
        controller = NetworkProtectionTunnelController(tokenHandler: tokenHandler,
                                                       featureFlagger: MockFeatureFlagger(),
                                                       pixelFiring: nil,
                                                       settings: VPNSettings(defaults: settingsDefaults),
                                                       wideEvent: wideEvent,
                                                       freeTrialConversionService: MockFreeTrialConversionInstrumentationService())
    }

    override func tearDown() {
        controller = nil
        cancellables = nil
        settingsDefaults = nil
        wideEvent = nil
        tokenHandler = nil
        super.tearDown()
    }

    // MARK: - Token check before the configuration

    func testWhenNoTokenIsAvailable_StartFailsAtOAuthWithoutTouchingTheConfiguration() async throws {
        // Given
        tokenHandler.getTokenError = SubscriptionManagerError.noTokenAvailable
        var configurationInstalled = false
        controller.configurationInstalledPublisher
            .sink { configurationInstalled = true }
            .store(in: &cancellables)

        // When
        await controller.start(entryContext: .init(source: .subscriptionFlow, tokenState: .missing))

        // Then
        let data = try XCTUnwrap(completedConnectionData())
        XCTAssertEqual(wideEvent.completions.first?.1, .failure)
        XCTAssertEqual(tokenHandler.getTokenCallCount, 1)
        XCTAssertEqual(data.oauthError?.code, SubscriptionManagerError.noTokenAvailable.errorCode)
        XCTAssertNil(data.controllerStartDuration, "The configuration must not be loaded or saved without a token")
        XCTAssertNil(data.tunnelStartDuration)
        XCTAssertFalse(configurationInstalled)
    }

    func testWhenTokenFetchFails_StartFailsAtOAuthWithoutTouchingTheConfiguration() async throws {
        // Given
        let tokenError = NSError(domain: "TestTokenError", code: 42)
        tokenHandler.getTokenError = tokenError

        // When
        await controller.start(entryContext: .init(source: .browserMenu, tokenState: .present))

        // Then
        let data = try XCTUnwrap(completedConnectionData())
        XCTAssertEqual(wideEvent.completions.first?.1, .failure)
        XCTAssertEqual(data.oauthError?.domain, tokenError.domain)
        XCTAssertEqual(data.oauthError?.code, tokenError.code)
        XCTAssertNil(data.controllerStartDuration, "The configuration must not be loaded or saved without a token")
        XCTAssertNil(data.tunnelStartDuration)
    }

    func testWhenTokenCheckFails_SetupStateIsStillRecorded() async throws {
        // Given
        tokenHandler.getTokenError = SubscriptionManagerError.noTokenAvailable

        // When
        await controller.start(entryContext: .init(source: .subscriptionFlow, tokenState: .missing))

        // Then: the SLO selects setup attempts by this field, so a token failure must still carry it.
        let data = try XCTUnwrap(completedConnectionData())
        XCTAssertNotEqual(data.isSetup, .unknown)
    }

    // MARK: - Helpers

    private func completedConnectionData() -> VPNConnectionWideEventData? {
        XCTAssertEqual(wideEvent.completions.count, 1)
        return wideEvent.completions.first?.0 as? VPNConnectionWideEventData
    }
}

private final class StubSubscriptionTokenHandler: SubscriptionTokenHandling {

    var getTokenError: Error?
    private(set) var getTokenCallCount = 0

    func getToken() async throws -> String {
        getTokenCallCount += 1
        if let getTokenError {
            throw getTokenError
        }
        return "token"
    }

    func removeToken() async throws {}

    func refreshToken() async throws {}

    func adoptToken(_ someKindOfToken: Any) async throws {}
}
