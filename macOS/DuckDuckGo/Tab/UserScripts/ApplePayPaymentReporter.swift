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
final class ApplePayPaymentReporter {

    enum MessageName: String, CaseIterable {
        case applePaySdkLoaded
        case applePayPaymentStarted
        case applePayPaymentFinished
    }

    private let pixelFiring: PixelFiring?

    init(pixelFiring: PixelFiring? = PixelKit.shared) {
        self.pixelFiring = pixelFiring
    }

    /// Fires the pixel for a message from ContentScopeScripts. Messages with unknown values fire nothing.
    func handle(_ messageName: MessageName, params: Any) {
        guard let pixel = ApplePayPaymentPixel(messageName: messageName, params: params) else { return }
        pixelFiring?.fire(pixel, frequency: .dailyAndCount)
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
