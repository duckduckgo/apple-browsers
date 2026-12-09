//
//  AdBlockingStateWebExtensionMessageHandlerTests.swift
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
@testable import WebExtensions
import WebExtensionsTestSupport

@available(iOS 18.4, macOS 15.4, *)
final class AdBlockingStateWebExtensionMessageHandlerTests: XCTestCase {

    private func message(_ method: String) -> WebExtensionMessage {
        WebExtensionMessage(featureName: "adBlocking", method: method, id: nil,
                            params: nil, context: nil, extensionIdentifier: "test")
    }

    private func reportedState(of availability: MockAdBlockingAvailability,
                               file: StaticString = #filePath, line: UInt = #line) async -> [String: Bool]? {
        let handler = AdBlockingStateWebExtensionMessageHandler(adBlockingAvailability: availability)
        guard case .success(let payload) = await handler.handleMessage(message("getState")),
              let dict = payload as? [String: Bool] else {
            XCTFail("expected .success with a dictionary payload", file: file, line: line)
            return nil
        }
        return dict
    }

    func testHandledFeatureNameMatchesExtension() {
        let handler = AdBlockingStateWebExtensionMessageHandler(adBlockingAvailability: MockAdBlockingAvailability())
        XCTAssertEqual(handler.handledFeatureName, "adBlocking")
    }

    func testWhenAdBlockingIsOnThenStateHasAdBlocking() async {
        let state = await reportedState(of: MockAdBlockingAvailability(isEnabledByUser: true))

        XCTAssertEqual(state, ["adBlocking": true, "allUsers": false])
    }

    func testWhenAdBlockingIsOffThenStateHasNoAdBlocking() async {
        let state = await reportedState(of: MockAdBlockingAvailability(isEnabledByUser: false))

        XCTAssertEqual(state, ["adBlocking": false, "allUsers": false])
    }

    func testWhenAdBlockingIsDisabledUntilRelaunchThenStateHasNoAdBlocking() async {
        let state = await reportedState(of: MockAdBlockingAvailability(isEnabledByUser: true, isDisabledUntilRelaunch: true))

        XCTAssertEqual(state, ["adBlocking": false, "allUsers": false])
    }

    func testWhenAllUsersScriptsAreEnabledThenStateHasAllUsers() async {
        let state = await reportedState(of: MockAdBlockingAvailability(isEnabledByUser: false, isAllUsersScriptsEnabled: true))

        XCTAssertEqual(state, ["adBlocking": false, "allUsers": true])
    }

    func testStateFollowsChangesWhileRunning() async {
        let availability = MockAdBlockingAvailability(isEnabledByUser: true)
        let handler = AdBlockingStateWebExtensionMessageHandler(adBlockingAvailability: availability)

        availability.isEnabledByUser = false
        availability.isAllUsersScriptsEnabled = true

        guard case .success(let payload) = await handler.handleMessage(message("getState")) else {
            return XCTFail("expected .success")
        }
        XCTAssertEqual(payload as? [String: Bool], ["adBlocking": false, "allUsers": true])
    }

    func testUnknownMethodFails() async {
        let handler = AdBlockingStateWebExtensionMessageHandler(adBlockingAvailability: MockAdBlockingAvailability())
        guard case .failure(let error) = await handler.handleMessage(message("nope")) else {
            return XCTFail("expected .failure for an unknown method")
        }
        guard case .unknownMethod(let method) = error as? WebExtensionMessageHandlerError else {
            return XCTFail("expected an unknownMethod error")
        }
        XCTAssertEqual(method, "nope")
    }
}
