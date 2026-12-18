//
//  ApplePayPaymentReporterTests.swift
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

@_spi(Testing) import PixelKit
import PrivacyConfig
import Testing
import WebKit
@testable import DuckDuckGo_Privacy_Browser

private typealias Message = (name: String, params: [String: String])

private let sdkLoaded: Message = ("applePaySdkLoaded", [:])
private func started(_ api: String) -> Message { ("applePayPaymentStarted", ["api": api]) }
private func finished(_ api: String, _ result: String) -> Message { ("applePayPaymentFinished", ["api": api, "result": result]) }

@MainActor
@Suite("ApplePayPaymentReporter")
struct ApplePayPaymentReporterTests {

    let pixelFiring = PixelKitMock()
    let reporter: ApplePayPaymentReporter

    init() {
        reporter = ApplePayPaymentReporter(pixelFiring: pixelFiring)
    }

    /// Sends `messages` to `reporter` in order.
    private static func send(_ messages: [Message], to reporter: ApplePayPaymentReporter) throws {
        for message in messages {
            reporter.handle(try #require(ApplePayPaymentReporter.MessageName(rawValue: message.name)), params: message.params)
        }
    }

    /// Sends `messages` in order, and returns the names of the pixels fired so far.
    private func send(_ messages: [Message]) throws -> [String] {
        try Self.send(messages, to: reporter)
        return pixelFiring.actualFireCalls.map(\.pixel.name)
    }

    @available(iOS 16, macOS 13, *)
    @Test("A payment flow fires the SDK pixel daily, and each payment pixel daily and with a count, with the API as its parameter",
          .timeLimit(.minutes(1)),
          arguments: ["paymentRequest", "applePaySession"])
    func paymentFlowFiresPixels(api: String) throws {
        let fired = try send([sdkLoaded, started(api), finished(api, "failure"), finished(api, "success")])

        #expect(fired == ["apple_pay_sdk_loaded_macos", "apple_pay_payment_started_macos",
                          "apple_pay_payment_failure_macos", "apple_pay_payment_success_macos"])
        #expect(pixelFiring.actualFireCalls.map(\.pixel.parameters) == [nil, ["api": api], ["api": api], ["api": api]])
        #expect(pixelFiring.actualFireCalls.map(\.frequency) == [.daily, .dailyAndCount, .dailyAndCount, .dailyAndCount])
        #expect(pixelFiring.actualFireCalls.allSatisfy { $0.pixel.namePrefix == .none })
    }

    @available(iOS 16, macOS 13, *)
    @Test("A cancelled payment fires the cancel pixel", .timeLimit(.minutes(1)))
    func cancelFiresPixel() throws {
        let fired = try send([sdkLoaded, started("paymentRequest"), finished("paymentRequest", "cancel")])

        #expect(fired.last == "apple_pay_payment_cancel_macos")
    }

    @available(iOS 16, macOS 13, *)
    @Test("A payment that can't start fires the error pixel once until the next payment starts", .timeLimit(.minutes(1)))
    func errorFiresOncePerPayment() throws {
        let error = finished("applePaySession", "error")
        let fired = try send([sdkLoaded, error, error, started("applePaySession"), error])

        #expect(fired == ["apple_pay_sdk_loaded_macos", "apple_pay_payment_error_macos",
                          "apple_pay_payment_started_macos", "apple_pay_payment_error_macos"])
    }

    @available(iOS 16, macOS 13, *)
    @Test("Messages out of a payment's order fire nothing", .timeLimit(.minutes(1)), arguments: [
        // No SDK in the tab.
        [started("paymentRequest")],
        [finished("paymentRequest", "error")],
        // No payment started.
        [sdkLoaded, finished("paymentRequest", "success")],
        [sdkLoaded, finished("paymentRequest", "failure")],
        [sdkLoaded, finished("paymentRequest", "cancel")],
        // A payment with another API.
        [sdkLoaded, started("applePaySession"), finished("paymentRequest", "success")],
        // A payment that already ended.
        [sdkLoaded, started("paymentRequest"), finished("paymentRequest", "success"), finished("paymentRequest", "success")],
        [sdkLoaded, started("paymentRequest"), finished("paymentRequest", "cancel"), finished("paymentRequest", "cancel")],
        // A second failure of the same payment.
        [sdkLoaded, started("paymentRequest"), finished("paymentRequest", "failure"), finished("paymentRequest", "failure")],
    ] as [[Message]])
    fileprivate func outOfOrderMessagesFireNothing(messages: [Message]) throws {
        let fired = try send(messages)

        // A reporter that gets every message but the last one fires the same pixels.
        let earlierFiring = PixelKitMock()
        try Self.send(Array(messages.dropLast()), to: ApplePayPaymentReporter(pixelFiring: earlierFiring))
        #expect(fired == earlierFiring.actualFireCalls.map(\.pixel.name))
    }

    @available(iOS 16, macOS 13, *)
    @Test("A message with unknown values fires nothing", .timeLimit(.minutes(1)), arguments: [
        started("other"),
        ("applePayPaymentStarted", [:]),
        ("applePayPaymentFinished", ["api": "paymentRequest"]),
        finished("paymentRequest", "other"),
        ("applePayPaymentFinished", ["result": "success"]),
    ] as [Message])
    fileprivate func unknownValuesFireNothing(message: Message) throws {
        let fired = try send([sdkLoaded, started("paymentRequest"), message])

        #expect(fired == ["apple_pay_sdk_loaded_macos", "apple_pay_payment_started_macos"])
    }

    @available(iOS 16, macOS 13, *)
    @Test("A message whose params aren't a dictionary fires nothing", .timeLimit(.minutes(1)))
    func nonDictionaryParamsFireNothing() throws {
        _ = try send([sdkLoaded, started("paymentRequest")])

        reporter.handle(.applePayPaymentFinished, params: "success")

        #expect(pixelFiring.actualFireCalls.count == 2)
    }

    @available(iOS 16, macOS 13, *)
    @Test("The webCompat handler passes Apple Pay messages to the reporter", .timeLimit(.minutes(1)))
    func webCompatHandlerRoutesApplePayMessages() async throws {
        let handler = WebNotificationsHandler(tabUUID: "tab", featureFlagger: MockFeatureFlagger(), applePayPaymentReporter: reporter)

        for messageName in ApplePayPaymentReporter.MessageName.allCases {
            #expect(handler.handler(forMethodNamed: messageName.rawValue) != nil)
        }
        for message in [sdkLoaded, started("paymentRequest"), finished("paymentRequest", "success")] {
            let handle = try #require(handler.handler(forMethodNamed: message.name))
            let reply = try await handle(message.params, ApplePayMockScriptMessage())
            #expect(reply == nil)
        }

        #expect(pixelFiring.actualFireCalls.map(\.pixel.name) == [
            "apple_pay_sdk_loaded_macos", "apple_pay_payment_started_macos", "apple_pay_payment_success_macos"
        ])
    }
}

/// A script message for handlers that don't read it.
private final class ApplePayMockScriptMessage: WKScriptMessage {}
