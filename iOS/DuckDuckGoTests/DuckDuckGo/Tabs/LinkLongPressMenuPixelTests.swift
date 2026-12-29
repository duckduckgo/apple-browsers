//
//  LinkLongPressMenuPixelTests.swift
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

import Combine
import UIKit
import XCTest
@_spi(Testing) import PixelKit
@testable import DuckDuckGo

final class LinkLongPressMenuPixelTests: XCTestCase {

    @MainActor
    func testLinkMenuReportsAskDuckAIOnceForTheMatchingPresentation() throws {
        let pixels = PixelKitMock()
        let element = NSObject()
        let unrelatedElement = NSObject()
        let preview = try makeLinkPreview(for: element, pixels: pixels)

        preview.menuWillPresent(for: ObjectIdentifier(unrelatedElement))
        XCTAssertTrue(pixels.actualFireCalls.isEmpty)

        preview.menuWillPresent(for: ObjectIdentifier(element))
        preview.menuWillPresent(for: ObjectIdentifier(element))

        XCTAssertEqual(pixels.actualFireCalls.map { $0.pixel.name }, ["link_long_press_ask_duck_ai_shown"])
        XCTAssertEqual(pixels.actualFireCalls.first?.frequency, .standard)
    }

    @MainActor
    func testLinkMenuReportsAskDuckAITapAndRunsTheAction() throws {
        guard #available(iOS 16, *) else { throw XCTSkip("UIAction.performWithSender requires iOS 16") }
        let pixels = PixelKitMock()
        let element = NSObject()
        let preview = try makeLinkPreview(for: element, pixels: pixels)
        var didRun = false
        let action = preview.makeAskDuckAIAction { didRun = true }

        XCTAssertTrue(pixels.actualFireCalls.isEmpty)
        action.performWithSender(nil, target: nil)

        XCTAssertTrue(didRun)
        XCTAssertEqual(pixels.actualFireCalls.map { $0.pixel.name }, ["link_long_press_ask_duck_ai_clicked"])
        XCTAssertEqual(pixels.actualFireCalls.first?.frequency, .standard)
    }

    @MainActor
    private func makeLinkPreview(for element: NSObject, pixels: PixelKitMock) throws -> LongPressLinkPreview {
        let pageURL = try XCTUnwrap(URL(string: "https://example.com"))
        let identity = MultiTabAttachmentPage.Identity(webView: ObjectIdentifier(element), navigation: UUID())
        let state = MultiTabAttachmentPage.State(identity: identity, url: pageURL, isLoading: false, isLoaded: true, isAttachable: true)
        let page = MultiTabAttachmentPage(state: { state }, changes: Empty().eraseToAnyPublisher(), collect: { _, _ in .cancelled })
        return LongPressLinkPreview(source: page, identity: identity, url: pageURL,
                                    menuElementIdentifier: ObjectIdentifier(element), pixelFiring: pixels)
    }
}
