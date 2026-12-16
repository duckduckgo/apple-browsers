//
//  AIChatTabSwitcherMenusFeatureTests.swift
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
@testable import DuckDuckGo
import Core
import FeatureFlags_iOS
@_spi(Testing) import PixelKit

final class AIChatTabSwitcherMenusFeatureTests: XCTestCase {

    func testAvailabilityReadsTheCurrentFlagState() {
        let flags = MockFeatureFlagger(enabledFeatureFlags: [])
        let feature = AIChatTabSwitcherMenusFeature(featureFlagger: flags)

        XCTAssertFalse(feature.isAvailable)
        flags.enabledFeatureFlags = [.aiChatTabSwitcherMenus]
        XCTAssertTrue(feature.isAvailable)
        flags.enabledFeatureFlags = []
        XCTAssertFalse(feature.isAvailable)
    }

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

    @MainActor
    func testLinkedImageUsesImageURLOnlyForMatchingLink() throws {
        let link = try XCTUnwrap(URL(string: "https://example.com/article"))
        let source = "https://example.com/photo.webp"
        XCTAssertEqual(ImageLongPressMenu.linkedImageURL(from: source, link: link.absoluteString, matching: link)?.absoluteString, source)
        XCTAssertNil(ImageLongPressMenu.linkedImageURL(from: source, link: "https://example.com/other", matching: link))
        XCTAssertNil(ImageLongPressMenu.linkedImageURL(from: nil, link: link.absoluteString, matching: link))
        XCTAssertNil(ImageLongPressMenu.linkedImageURL(from: "file:///tmp/photo.jpg", link: link.absoluteString, matching: link))
    }

    @MainActor
    func testImageDownloadRejectsZeroFileSizeLimit() {
        XCTAssertNil(ImageLongPressMenu.imageDownloadByteLimit(maxFileSizeMB: 0))
    }

    @MainActor
    func testLongPressImageDecodesRasterAndRejectsUnsupportedPayloads() throws {
        let png = try XCTUnwrap(Data(base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAIAAACQd1PeAAAADElEQVR4nGMQzVoFAAHBASrxXZm9AAAAAElFTkSuQmCC"))
        XCTAssertNotNil(ImageLongPressMenu.decode(png))
        XCTAssertNil(ImageLongPressMenu.decode(Data("<svg xmlns='http://www.w3.org/2000/svg'/>".utf8)))
        XCTAssertNil(ImageLongPressMenu.decode(Data(repeating: 0, count: 5 * 1024 * 1024 + 1)))
    }

    @MainActor
    func testLongPressImageDecodesBMP() throws {
        let bmp = try XCTUnwrap(Data(base64Encoded: "Qk1GAAAAAAAAADYAAAAoAAAAAgAAAAIAAAABABgAAAAAABAAAAAAAAAAAAAAAAAAAAAAAAAAAAD/AP8AAAD/AAAA//8AAA=="))
        let image = try XCTUnwrap(ImageLongPressMenu.decode(bmp))
        XCTAssertEqual(image.size.width, 2)
        XCTAssertEqual(image.size.height, 2)
    }
}
