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
@testable import DuckDuckGo

@Suite("Web JS alert completion")
struct WebJSAlertTests {

    @available(iOS 16, macOS 13, *)
    @Test("Completing more than once calls the handler only once", .timeLimit(.minutes(1)))
    func completingTwiceCallsHandlerOnce() {
        var results: [Bool] = []
        let alert = WebJSAlert(domain: "", message: "", alertType: .confirm(handler: { results.append($0) }))

        alert.complete(with: true, text: nil)
        alert.complete(with: false, text: nil)

        #expect(results == [true])
    }

    @available(iOS 16, macOS 13, *)
    @Test("Releasing without completing calls the handler with the fallback", .timeLimit(.minutes(1)))
    func releasingWithoutCompletingCallsFallback() {
        var results: [Bool] = []
        _ = WebJSAlert(domain: "", message: "", alertType: .confirm(handler: { results.append($0) }))

        #expect(results == [false])
    }

    @available(iOS 16, macOS 13, *)
    @Test("Releasing after completing does not call the handler again", .timeLimit(.minutes(1)))
    func releasingAfterCompletingDoesNotCallAgain() {
        var results: [Bool] = []
        var alert: WebJSAlert? = WebJSAlert(domain: "", message: "", alertType: .confirm(handler: { results.append($0) }))

        alert?.complete(with: true, text: nil)
        alert = nil

        #expect(results == [true])
    }
}
