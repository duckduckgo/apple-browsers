//
//  SegmentSkipPixelTests.swift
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

import PixelKit
import XCTest

@testable import DuckDuckGo

final class SegmentSkipPixelTests: XCTestCase {

    func testSettingsClickedPixel() {
        XCTAssertEqual(SegmentSkipPixel.settingsClicked.name, "adBlocking_segmentSkip_settings_clicked")
        XCTAssertNil(SegmentSkipPixel.settingsClicked.parameters)
    }

    func testSettingsUpdatedPixelSendsTheMode() {
        XCTAssertEqual(SegmentSkipPixel.settingsUpdated(.askToSkip).name, "adBlocking_segmentSkip_settings_updated")
        XCTAssertEqual(SegmentSkipPixel.settingsUpdated(.always).parameters, ["segment_skip_status": "skip"])
        XCTAssertEqual(SegmentSkipPixel.settingsUpdated(.askToSkip).parameters, ["segment_skip_status": "ask"])
        XCTAssertEqual(SegmentSkipPixel.settingsUpdated(.off).parameters, ["segment_skip_status": "off"])
    }
}
