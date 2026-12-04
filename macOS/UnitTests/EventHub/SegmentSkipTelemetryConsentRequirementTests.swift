//
//  SegmentSkipTelemetryConsentRequirementTests.swift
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

import Combine
import EventHub
import XCTest

@testable import DuckDuckGo_Privacy_Browser

final class SegmentSkipTelemetryConsentRequirementTests: XCTestCase {

    func testGatesTheSegmentSkipTelemetryConfigs() {
        XCTAssertEqual(SegmentSkipTelemetryConsentRequirement().configNames,
                       ["webTelemetry_segmentSkip_errors_hour", "webTelemetry_segmentSkip_errors_day"])
    }

    func testConsentIsGrantedOnSubscribe() {
        var received: [Bool] = []
        let cancellable = SegmentSkipTelemetryConsentRequirement().isGrantedPublisher.sink { received.append($0) }

        XCTAssertEqual(received, [true])
        cancellable.cancel()
    }
}
