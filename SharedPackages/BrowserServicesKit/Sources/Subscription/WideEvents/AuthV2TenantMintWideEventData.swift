//
//  AuthV2TenantMintWideEventData.swift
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
import Common
import FoundationExtensions
import WideEvent

/// Wide event reporting one `mintSessions(count:)` call, created and completed when the call finishes.
public class AuthV2TenantMintWideEventData: WideEventData {

    public static let metadata = WideEventMetadata(
        pixelName: "auth_v2_tenant_mint",
        featureName: "authv2-tenant-mint",
        mobileMetaType: "ios-authv2-tenant-mint",
        desktopMetaType: "macos-authv2-tenant-mint",
        version: "1.2.0"
    )

    public enum Outcome: String, Codable, CaseIterable {
        case success
        case failure
    }

    public enum StatusReason: String {
        case partialData = "partial_data"
    }

    public var globalData: WideEventGlobalData
    public var contextData: WideEventContextData
    public var appData: WideEventAppData

    public var outcome: Outcome
    /// The number of sessions requested from the server.
    public var requested: Int
    /// How long a successful mint took. `nil` for a failed mint, whose duration is not reported.
    public var mintDuration: WideEvent.MeasuredInterval?
    /// How many sessions the server returned before a failed mint failed. `nil` for a successful mint.
    public var mintedBeforeFailure: Int?
    /// The process that minted. `nil` when the creator did not specify one.
    public var process: SubscriptionProcess?
    public var errorData: WideEventErrorData?

    public init(outcome: Outcome,
                requested: Int,
                mintDuration: WideEvent.MeasuredInterval? = nil,
                mintedBeforeFailure: Int? = nil,
                process: SubscriptionProcess? = nil,
                errorData: WideEventErrorData? = nil,
                contextData: WideEventContextData = WideEventContextData(),
                appData: WideEventAppData = WideEventAppData(),
                globalData: WideEventGlobalData = WideEventGlobalData()) {
        self.outcome = outcome
        self.requested = requested
        self.mintDuration = mintDuration
        self.mintedBeforeFailure = mintedBeforeFailure
        self.process = process
        self.errorData = errorData
        self.contextData = contextData
        self.appData = appData
        self.globalData = globalData
    }

    public func jsonParameters() -> [String: Encodable] {
        Dictionary(compacting: [
            (WideEventParameter.AuthV2TenantMintFeature.outcome, outcome.rawValue),
            (WideEventParameter.AuthV2TenantMintFeature.requested, requested),
            (WideEventParameter.AuthV2TenantMintFeature.mintLatency, mintDuration?.intValue(.bucketed(AuthV2TokenRefreshWideEventData.bucket))),
            (WideEventParameter.AuthV2TenantMintFeature.mintedBeforeFailure, mintedBeforeFailure),
            (WideEventParameter.AuthV2TenantMintFeature.process, process?.rawValue),
        ])
    }

    /// A mint is reported when it finishes, so a flow still pending at launch was cut short by a process exit.
    public func completionDecision(for trigger: WideEventCompletionTrigger) async -> WideEventCompletionDecision {
        switch trigger {
        case .appLaunch:
            return .complete(.unknown(reason: StatusReason.partialData.rawValue))
        }
    }
}

extension WideEventParameter {

    public enum AuthV2TenantMintFeature {
        static let outcome = "feature.data.ext.outcome"
        static let requested = "feature.data.ext.requested"
        static let mintLatency = "feature.data.ext.mint_latency_ms_bucketed"
        static let mintedBeforeFailure = "feature.data.ext.minted_before_failure"
        static let process = "feature.data.ext.process"
    }

}
