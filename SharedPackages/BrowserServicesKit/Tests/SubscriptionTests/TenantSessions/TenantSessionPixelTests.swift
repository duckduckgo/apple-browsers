//
//  TenantSessionPixelTests.swift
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
@_spi(Testing) import PixelKit
@testable import Subscription

final class TenantSessionPixelTests: XCTestCase {

    private let allEvents: [(TenantSessionEvent, String)] = [
        (.adoptedFromInbox, "adopted_from_inbox"),
        (.droppedForSignOut, "dropped_for_sign_out"),
        (.droppedForAnotherAccount, "dropped_for_another_account"),
        (.needsSessionSet, "needs_session_set"),
        (.needsSessionCleared, "needs_session_cleared"),
        (.revertedToShared, "reverted_to_shared"),
    ]

    func testName_isThePlatformName_withNoPrefix() {
        let pixel = TenantSessionPixel(event: .adoptedFromInbox, process: .iosVPNExtension)

#if os(macOS)
        XCTAssertEqual(pixel.name, "subscription_tenant-session_macos")
#else
        XCTAssertEqual(pixel.name, "subscription_tenant-session")
#endif
        XCTAssertEqual(pixel.namePrefix, .none)
    }

    func testParameters_carryTheEventAndTheProcess_forEachEvent() {
        for (event, rawName) in allEvents {
            let pixel = TenantSessionPixel(event: event, process: .iosVPNExtension)

            XCTAssertEqual(pixel.parameters, ["event": rawName, "process": "ios_vpn_extension"], "\(event)")
        }
    }

    func testParameters_carryTheGivenProcess() {
        let pixel = TenantSessionPixel(event: .needsSessionSet, process: .macosPIRAgent)

        XCTAssertEqual(pixel.parameters, ["event": "needs_session_set", "process": "macos_pir_agent"])
    }

    func testStandardParameters_arePixelSource() {
        let pixel = TenantSessionPixel(event: .revertedToShared, process: .iosVPNExtension)

        XCTAssertEqual(pixel.standardParameters, [.pixelSource])
    }

    func testEventMapping_firesOneStandardPixelPerEvent_withTheProcess() {
        let pixelKit = PixelKitMock()
        let mapping = TenantSessionPixel.eventMapping(process: .iosVPNExtension, pixelFiring: pixelKit)

        for (event, _) in allEvents {
            mapping.fire(event)
        }

        let expected = allEvents.map { event, _ in
            ExpectedFireCall(pixel: TenantSessionPixel(event: event, process: .iosVPNExtension), frequency: .standard)
        }
        XCTAssertEqual(pixelKit.actualFireCalls, expected)
    }

    func testEventMapping_withoutPixelFiring_firesNothing() {
        let mapping = TenantSessionPixel.eventMapping(process: .iosVPNExtension, pixelFiring: nil)

        mapping.fire(.adoptedFromInbox)
    }
}
