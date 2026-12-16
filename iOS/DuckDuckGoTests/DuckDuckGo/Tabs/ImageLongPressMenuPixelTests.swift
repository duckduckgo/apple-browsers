//
//  ImageLongPressMenuPixelTests.swift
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
@_spi(Testing) import PixelKit
@testable import DuckDuckGo

final class ImageLongPressMenuPixelTests: XCTestCase {

    @MainActor
    func testStandaloneImageMenuReportsOneImpressionPerOpeningAndReportsSelection() {
        let pixelKit = PixelKitMock()
        let firstOpening = LongPressAskDuckAIMenuMeasurement(target: .image, pixelFiring: pixelKit)
        XCTAssertTrue(pixelKit.actualFireCalls.isEmpty)

        firstOpening.rowShown()
        firstOpening.rowShown()
        firstOpening.rowSelected()

        let secondOpening = LongPressAskDuckAIMenuMeasurement(target: .image, pixelFiring: pixelKit)
        secondOpening.rowShown()

        XCTAssertEqual(pixelKit.actualFireCalls.map(\.pixel.name), [
            "long_press_ask_duck_ai_shown",
            "long_press_ask_duck_ai_clicked",
            "long_press_ask_duck_ai_shown"
        ])
        XCTAssertTrue(pixelKit.actualFireCalls.allSatisfy {
            $0.pixel.parameters == ["target": "image"] && $0.frequency == .standard
        })
    }

    @MainActor
    func testLinkedImageMenuReportsLinkedImageTarget() {
        let pixelKit = PixelKitMock()
        let menu = LongPressAskDuckAIMenuMeasurement(target: .imageLink, pixelFiring: pixelKit)
        XCTAssertTrue(pixelKit.actualFireCalls.isEmpty)

        menu.rowShown()
        menu.rowShown()
        menu.rowSelected()

        XCTAssertEqual(pixelKit.actualFireCalls.map(\.pixel.name), [
            "long_press_ask_duck_ai_shown",
            "long_press_ask_duck_ai_clicked"
        ])
        XCTAssertTrue(pixelKit.actualFireCalls.allSatisfy {
            $0.pixel.parameters == ["target": "image_link"] && $0.frequency == .standard
        })
    }
}
