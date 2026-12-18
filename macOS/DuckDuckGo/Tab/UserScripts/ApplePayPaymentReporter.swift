//
//  ApplePayPaymentReporter.swift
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
import PixelKit

/// Fires pixels for Apple Pay payments that Apple's Apple Pay JS SDK handles with its Scan Code with iPhone flow,
/// so we can see whether the flow works for users.
///
/// ContentScopeScripts' `webCompat` feature sends the messages when its `applePayPaymentRequest` setting is on.
/// They carry only the API the page used and the result: no merchant data, amounts or URLs.
///
/// Page scripts can post the same messages, so the reporter fires only messages that follow a payment's order in its
/// tab: a payment starts after the SDK loads, and a payment that started ends once. This keeps the counts to real
/// payment flows, but a page that imitates the whole order can still add to them.
@MainActor
final class ApplePayPaymentReporter {

    enum MessageName: String, CaseIterable {
        case applePaySdkLoaded
        case applePayPaymentStarted
        case applePayPaymentFinished
    }

    private let pixelFiring: PixelFiring?

    /// Whether the SDK loaded in this tab.
    private var isSDKLoaded = false
    /// The payment that started and hasn't ended, if any.
    private var activePayment: ApplePayPaymentPixel.API?
    /// Whether the active payment already reported a failure. A retried payment can still succeed after it.
    private var didReportFailure = false
    /// Whether a payment that couldn't start was reported since the last payment started.
    private var didReportError = false

    nonisolated init(pixelFiring: PixelFiring? = PixelKit.shared) {
        self.pixelFiring = pixelFiring
    }

    /// Fires the pixel for a message from ContentScopeScripts. Messages with unknown values, and messages out of
    /// a payment's order, fire nothing.
    func handle(_ messageName: MessageName, params: Any) {
        guard let pixel = ApplePayPaymentPixel(messageName: messageName, params: params), accept(pixel) else { return }
        pixelFiring?.fire(pixel, frequency: pixel.frequency)
    }

    /// Updates the payment state for `pixel`, and returns whether it follows the payment's order.
    private func accept(_ pixel: ApplePayPaymentPixel) -> Bool {
        switch pixel {
        case .sdkLoaded:
            isSDKLoaded = true
            return true
        case .started(let api):
            guard isSDKLoaded else { return false }
            activePayment = api
            didReportFailure = false
            didReportError = false
            return true
        case .success(let api), .cancel(let api):
            guard activePayment == api else { return false }
            activePayment = nil
            return true
        case .failure(let api):
            guard activePayment == api, !didReportFailure else { return false }
            didReportFailure = true
            return true
        case .error:
            // A payment can't start while another one is active, so an error doesn't need an active payment.
            guard isSDKLoaded, !didReportError else { return false }
            didReportError = true
            return true
        }
    }
}

/// Pixels for Apple Pay payments that Apple's Apple Pay JS SDK handles.
enum ApplePayPaymentPixel: PixelKit.Event, Equatable {

    /// The page uses the Payment Request API, or `ApplePaySession`.
    enum API: String {
        case paymentRequest
        case applePaySession
    }

    /// Apple's SDK loaded on a page.
    case sdkLoaded
    /// The user started a payment.
    case started(API)
    /// The page completed a payment with a success status.
    case success(API)
    /// The page completed a payment with a failure status.
    case failure(API)
    /// The user closed the Apple Pay code, or the page aborted the payment.
    case cancel(API)
    /// The payment couldn't start, for example because another one is active.
    case error(API)

    init?(messageName: ApplePayPaymentReporter.MessageName, params: Any) {
        let params = params as? [String: Any]
        switch messageName {
        case .applePaySdkLoaded:
            self = .sdkLoaded
        case .applePayPaymentStarted:
            guard let api = (params?["api"] as? String).flatMap(API.init(rawValue:)) else { return nil }
            self = .started(api)
        case .applePayPaymentFinished:
            guard let api = (params?["api"] as? String).flatMap(API.init(rawValue:)) else { return nil }
            switch params?["result"] as? String {
            case "success": self = .success(api)
            case "failure": self = .failure(api)
            case "cancel": self = .cancel(api)
            case "error": self = .error(api)
            default: return nil
            }
        }
    }

    var namePrefix: PixelKitNamePrefix { .none }

    /// Pages load the SDK on every visit, so only whether a user met it on a day matters. Payments also count.
    var frequency: PixelKit.Frequency {
        switch self {
        case .sdkLoaded: return .daily
        case .started, .success, .failure, .cancel, .error: return .dailyAndCount
        }
    }

    var name: String {
        switch self {
        case .sdkLoaded: return "apple_pay_sdk_loaded_macos"
        case .started: return "apple_pay_payment_started_macos"
        case .success: return "apple_pay_payment_success_macos"
        case .failure: return "apple_pay_payment_failure_macos"
        case .cancel: return "apple_pay_payment_cancel_macos"
        case .error: return "apple_pay_payment_error_macos"
        }
    }

    var parameters: [String: String]? {
        switch self {
        case .sdkLoaded:
            return nil
        case .started(let api), .success(let api), .failure(let api), .cancel(let api), .error(let api):
            return ["api": api.rawValue]
        }
    }

    var standardParameters: [PixelKitStandardParameter]? { nil }
}
