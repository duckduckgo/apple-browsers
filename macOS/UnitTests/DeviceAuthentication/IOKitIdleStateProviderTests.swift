//
//  IOKitIdleStateProviderTests.swift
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

import Foundation
import XCTest
@testable import DuckDuckGo_Privacy_Browser

final class IOKitIdleStateProviderTests: XCTestCase {

    func testWhenHIDIdleTimeIsAvailable_ThenItIsTheIdleTime() {
        let provider = IOKitIdleStateProvider(hidIdleTime: { 42 }, fallback: FallbackIdleStateProvider(idleDuration: 1000))

        XCTAssertEqual(provider.secondsSinceLastEvent(), 42)
    }

    func testWhenHIDIdleTimeIsNotAvailable_ThenFallbackGivesTheIdleTime() {
        let provider = IOKitIdleStateProvider(hidIdleTime: { nil }, fallback: FallbackIdleStateProvider(idleDuration: 1000))

        XCTAssertEqual(provider.secondsSinceLastEvent(), 1000)
    }

}

private struct FallbackIdleStateProvider: DeviceIdleStateProvider {

    let idleDuration: TimeInterval

    func secondsSinceLastEvent() -> TimeInterval {
        idleDuration
    }

}
