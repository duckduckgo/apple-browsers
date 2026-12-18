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

@Suite("ApplePayPaymentReporter")
struct ApplePayPaymentReporterTests {

    struct Case: CustomTestStringConvertible, Sendable {
        let message: String
        let params: [String: String]
        let pixelName: String
        let pixelParameters: [String: String]?

        var testDescription: String { "\(message) \(params) -> \(pixelName)" }
    }

    @available(iOS 16, macOS 13, *)
    @Test("Each message fires its pixel daily and with a count", .timeLimit(.minutes(1)), arguments: [
        Case(message: "applePaySdkLoaded", params: [:],
             pixelName: "apple_pay_sdk_loaded_macos", pixelParameters: nil),
        Case(message: "applePayPaymentStarted", params: ["api": "paymentRequest"],
             pixelName: "apple_pay_payment_started_macos", pixelParameters: ["api": "paymentRequest"]),
        Case(message: "applePayPaymentStarted", params: ["api": "applePaySession"],
             pixelName: "apple_pay_payment_started_macos", pixelParameters: ["api": "applePaySession"]),
        Case(message: "applePayPaymentFinished", params: ["api": "paymentRequest", "result": "success"],
             pixelName: "apple_pay_payment_success_macos", pixelParameters: ["api": "paymentRequest"]),
        Case(message: "applePayPaymentFinished", params: ["api": "applePaySession", "result": "failure"],
             pixelName: "apple_pay_payment_failure_macos", pixelParameters: ["api": "applePaySession"]),
        Case(message: "applePayPaymentFinished", params: ["api": "paymentRequest", "result": "cancel"],
             pixelName: "apple_pay_payment_cancel_macos", pixelParameters: ["api": "paymentRequest"]),
        Case(message: "applePayPaymentFinished", params: ["api": "applePaySession", "result": "error"],
             pixelName: "apple_pay_payment_error_macos", pixelParameters: ["api": "applePaySession"]),
    ])
    func messageFiresPixel(_ testCase: Case) throws {
        let pixelFiring = PixelKitMock()
        let reporter = ApplePayPaymentReporter(pixelFiring: pixelFiring)

        let messageName = try #require(ApplePayPaymentReporter.MessageName(rawValue: testCase.message))
        reporter.handle(messageName, params: testCase.params)

        let fireCall = try #require(pixelFiring.actualFireCalls.first)
        #expect(pixelFiring.actualFireCalls.count == 1)
        #expect(fireCall.pixel.name == testCase.pixelName)
        #expect(fireCall.pixel.parameters == testCase.pixelParameters)
        #expect(fireCall.pixel.namePrefix == .none)
        #expect(fireCall.frequency == .dailyAndCount)
    }

    @available(iOS 16, macOS 13, *)
    @Test("A message with unknown values fires nothing", .timeLimit(.minutes(1)), arguments: [
        ("applePayPaymentStarted", [:] as [String: String]),
        ("applePayPaymentStarted", ["api": "other"]),
        ("applePayPaymentFinished", ["api": "paymentRequest"]),
        ("applePayPaymentFinished", ["api": "paymentRequest", "result": "other"]),
        ("applePayPaymentFinished", ["result": "success"]),
    ])
    func unknownValuesFireNothing(message: String, params: [String: String]) throws {
        let pixelFiring = PixelKitMock()
        let reporter = ApplePayPaymentReporter(pixelFiring: pixelFiring)

        reporter.handle(try #require(ApplePayPaymentReporter.MessageName(rawValue: message)), params: params)

        #expect(pixelFiring.actualFireCalls.isEmpty)
    }

    @available(iOS 16, macOS 13, *)
    @Test("A message whose params aren't a dictionary fires nothing", .timeLimit(.minutes(1)))
    func nonDictionaryParamsFireNothing() {
        let pixelFiring = PixelKitMock()
        let reporter = ApplePayPaymentReporter(pixelFiring: pixelFiring)

        reporter.handle(.applePayPaymentFinished, params: "success")

        #expect(pixelFiring.actualFireCalls.isEmpty)
    }

    @MainActor
    @available(iOS 16, macOS 13, *)
    @Test("The webCompat handler passes Apple Pay messages to the reporter", .timeLimit(.minutes(1)))
    func webCompatHandlerRoutesApplePayMessages() async throws {
        let pixelFiring = PixelKitMock()
        let handler = WebNotificationsHandler(tabUUID: "tab",
                                              featureFlagger: MockFeatureFlagger(),
                                              applePayPaymentReporter: ApplePayPaymentReporter(pixelFiring: pixelFiring))

        for messageName in ApplePayPaymentReporter.MessageName.allCases {
            #expect(handler.handler(forMethodNamed: messageName.rawValue) != nil)
        }
        let handle = try #require(handler.handler(forMethodNamed: "applePayPaymentFinished"))
        let reply = try await handle(["api": "paymentRequest", "result": "success"], ApplePayMockScriptMessage())

        #expect(reply == nil)
        #expect(pixelFiring.actualFireCalls.map(\.pixel.name) == ["apple_pay_payment_success_macos"])
    }
}

/// A script message for handlers that don't read it.
private final class ApplePayMockScriptMessage: WKScriptMessage {}
