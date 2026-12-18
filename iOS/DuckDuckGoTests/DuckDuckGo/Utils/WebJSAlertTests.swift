//
//  WebJSAlertTests.swift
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

import Testing
@_spi(Testing) import PixelKit
@testable import DuckDuckGo

@Suite("Web JS alert completion")
struct WebJSAlertTests {

    @available(iOS 16, macOS 13, *)
    @Test("Completing more than once calls the handler only once", .timeLimit(.minutes(1)))
    func completingTwiceCallsHandlerOnce() {
        var results: [Bool] = []
        let pixelFiring = PixelKitMock()
        let alert = WebJSAlert(domain: "", message: "", alertType: .confirm(handler: { results.append($0) }), pixelFiring: pixelFiring)

        alert.complete(with: true, text: nil)
        alert.complete(with: false, text: nil)

        #expect(results == [true])
        #expect(pixelFiring.actualFireCalls == [ExpectedFireCall(pixel: WebJSAlertPixel.duplicateCompletion, frequency: .dailyAndCount)])
    }

    @available(iOS 16, macOS 13, *)
    @Test("Releasing without completing calls the handler with the fallback", .timeLimit(.minutes(1)))
    func releasingWithoutCompletingCallsFallback() {
        var results: [Bool] = []
        let pixelFiring = PixelKitMock()
        _ = WebJSAlert(domain: "", message: "", alertType: .confirm(handler: { results.append($0) }), pixelFiring: pixelFiring)

        #expect(results == [false])
        #expect(pixelFiring.actualFireCalls.isEmpty)
    }

    @available(iOS 16, macOS 13, *)
    @Test("Releasing after completing does not call the handler again", .timeLimit(.minutes(1)))
    func releasingAfterCompletingDoesNotCallAgain() {
        var results: [Bool] = []
        let pixelFiring = PixelKitMock()
        var alert: WebJSAlert? = WebJSAlert(domain: "", message: "", alertType: .confirm(handler: { results.append($0) }), pixelFiring: pixelFiring)

        alert?.complete(with: true, text: nil)
        alert = nil

        #expect(results == [true])
        #expect(pixelFiring.actualFireCalls.isEmpty)
    }
}
