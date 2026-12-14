//
//  SubscriptionUndoCancellationWideEventData.swift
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

import Foundation
import FoundationExtensions
import Subscription
import WideEvent

final class SubscriptionUndoCancellationWideEventData: WideEventData {
    static let metadata = WideEventMetadata(
        pixelName: "subscription_undo_cancellation",
        featureName: "subscription-undo-cancellation",
        mobileMetaType: "ios-subscription-undo-cancellation",
        desktopMetaType: "macos-subscription-undo-cancellation",
        version: "1.0.0"
    )

    static let timeout: TimeInterval = .hours(24)

    var globalData: WideEventGlobalData
    var contextData: WideEventContextData
    var appData: WideEventAppData
    var errorData: WideEventErrorData?

    let plan: Plan?
    let isTrial: Bool
    let daysToExpiry: DaysToExpiry
    let startDate: Date
    var method: SubscriptionUndoCancellationMethod = .inApp
    var failingStep: Step?
    var activationDuration: WideEvent.MeasuredInterval?
    var subscriptionChecker: (() async throws -> DuckDuckGoSubscription?)?

    private enum CodingKeys: String, CodingKey {
        case globalData, contextData, appData, errorData
        case plan, isTrial, daysToExpiry, startDate
        case method, failingStep, activationDuration
    }

    init(plan: Plan?,
         isTrial: Bool,
         daysToExpiry: DaysToExpiry,
         startDate: Date,
         contextData: WideEventContextData = WideEventContextData(),
         appData: WideEventAppData = WideEventAppData(),
         globalData: WideEventGlobalData = WideEventGlobalData()) {
        self.plan = plan
        self.isTrial = isTrial
        self.daysToExpiry = daysToExpiry
        self.startDate = startDate
        self.activationDuration = WideEvent.MeasuredInterval(start: startDate)
        self.contextData = contextData
        self.appData = appData
        self.globalData = globalData
    }

    func completionDecision(for trigger: WideEventCompletionTrigger) async -> WideEventCompletionDecision {
        switch trigger {
        case .appLaunch:
            guard hasTimedOut(at: Date()) else {
                return .keepPending
            }
            if await isRenewalOn() {
                endActivation(at: Date())
                return .complete(.success())
            }
            return .complete(unresolvedStatus(.timeout))
        }
    }

    private func isRenewalOn() async -> Bool {
        guard let subscriptionChecker else { return false }
        return Self.isRenewalOn(try? await subscriptionChecker())
    }

    static func isRenewalOn(_ subscription: DuckDuckGoSubscription?) -> Bool {
        subscription?.status == .autoRenewable
    }

    private func hasTimedOut(at now: Date) -> Bool {
        now >= startDate.addingTimeInterval(Self.timeout)
    }

    func unresolvedStatus(_ reason: StatusReason) -> WideEventStatus {
        .unknown(reason: reason.rawValue)
    }

    func markFailed(reason: SubscriptionUndoCancellationFailureReason, error: Error) {
        failingStep = reason.step
        errorData = WideEventErrorData(error: error, description: reason.rawValue)
    }

    func endActivation(at date: Date) {
        activationDuration?.complete(at: date)
    }
}

extension SubscriptionUndoCancellationWideEventData {

    enum Step: String, Codable, CaseIterable {
        case checkEligibility = "check_eligibility"
        case billingFlowInit = "billing_flow_init"
        case billingFlowPurchase = "billing_flow_purchase"
        case confirmPurchase = "confirm_purchase"
    }

    enum Plan: String, Codable, CaseIterable {
        case plusMonthly = "plus_monthly"
        case plusYearly = "plus_yearly"
        case proMonthly = "pro_monthly"
        case proYearly = "pro_yearly"

        init?(tier: TierName?, billingPeriod: DuckDuckGoSubscription.BillingPeriod) {
            switch (tier ?? .plus, billingPeriod) {
            case (.plus, .monthly): self = .plusMonthly
            case (.plus, .yearly): self = .plusYearly
            case (.pro, .monthly): self = .proMonthly
            case (.pro, .yearly): self = .proYearly
            case (_, .unknown): return nil
            }
        }
    }

    enum StatusReason: String {
        case timeout
        case retried
    }

    enum DaysToExpiry: String, Codable, CaseIterable {
        case d0
        case d1To3 = "d1_to_d3"
        case d4To7 = "d4_to_d7"
        case d8Plus = "d8_plus"

        init(from start: Date, to expiry: Date) {
            switch Calendar.current.numberOfDaysBetween(start, and: expiry) ?? 0 {
            case ...0: self = .d0
            case 1...3: self = .d1To3
            case 4...7: self = .d4To7
            default: self = .d8Plus
            }
        }
    }

    func jsonParameters() -> [String: Encodable] {
        Dictionary(compacting: [
            (WideEventParameter.SubscriptionUndoCancellationFeature.plan, plan?.rawValue),
            (WideEventParameter.SubscriptionUndoCancellationFeature.freeTrial, isTrial),
            (WideEventParameter.SubscriptionUndoCancellationFeature.method, method.rawValue),
            (WideEventParameter.SubscriptionUndoCancellationFeature.daysToExpiry, daysToExpiry.rawValue),
            (WideEventParameter.SubscriptionUndoCancellationFeature.failingStep, failingStep?.rawValue),
            (WideEventParameter.SubscriptionUndoCancellationFeature.activationLatency, activationDuration?.stringValue(.bucketed(Self.activationLatencyBucket))),
        ])
    }

    private static let activationLatencyBucketBounds = [1000, 5000, 10000, 30000, 60000, 300000, 600000, 3600000]

    private static func activationLatencyBucket(_ ms: Int) -> Int {
        activationLatencyBucketBounds.last { $0 <= ms } ?? 0
    }
}

extension WideEventParameter {

    enum SubscriptionUndoCancellationFeature {
        static let plan = "feature.data.ext.plan"
        static let freeTrial = "feature.data.ext.free_trial"
        static let method = "feature.data.ext.method"
        static let daysToExpiry = "feature.data.ext.days_to_expiry"
        static let failingStep = "feature.data.ext.failing_step"
        static let activationLatency = "feature.data.ext.activation_latency_ms_bucketed"
    }
}

enum SubscriptionUndoCancellationFailureReason: String {
    case productNotOwned = "product_not_owned"
    case accountUnavailable = "account_unavailable"
    case productNotFound = "product_not_found"
    case billingFlowFailed = "billing_flow_failed"
    case renewalNotRestored = "renewal_not_restored"
    case confirmRequestFailed = "confirm_request_failed"
    case confirmNotActive = "confirm_not_active"
}

extension SubscriptionUndoCancellationFailureReason {

    var step: SubscriptionUndoCancellationWideEventData.Step {
        switch self {
        case .productNotOwned: return .checkEligibility
        case .accountUnavailable, .productNotFound: return .billingFlowInit
        case .billingFlowFailed, .renewalNotRestored: return .billingFlowPurchase
        case .confirmRequestFailed, .confirmNotActive: return .confirmPurchase
        }
    }
}
