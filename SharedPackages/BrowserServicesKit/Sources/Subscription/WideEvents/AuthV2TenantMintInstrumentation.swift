//
//  AuthV2TenantMintInstrumentation.swift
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
import Networking
import WideEvent

/// Reports `DefaultOAuthClient`'s session minting events as the `authv2-tenant-mint` wide event.
public final class DefaultAuthV2TenantMintInstrumentation {

    private let wideEvent: WideEventManaging
    private let isFeatureEnabled: () -> Bool

    /// - Parameters:
    ///   - wideEvent: The wide event manager the event is sent through.
    ///   - isFeatureEnabled: Whether the event is sent. Evaluated for every mint.
    public init(wideEvent: WideEventManaging, isFeatureEnabled: @escaping () -> Bool) {
        self.wideEvent = wideEvent
        self.isFeatureEnabled = isFeatureEnabled
    }

    /// The mapping to pass to `DefaultOAuthClient` as `mintEventMapping`. It keeps this instrumentation alive.
    public var eventMapping: EventMapping<OAuthClientMintEvent> {
        .init { [self] event, _, _, _ in
            handle(event)
        }
    }

    private func handle(_ event: OAuthClientMintEvent) {
        guard isFeatureEnabled() else { return }

        switch event {
        case .minted(let count, let duration):
            let end = Date()
            let data = AuthV2TenantMintWideEventData(outcome: .success,
                                                     requested: count,
                                                     mintDuration: WideEvent.MeasuredInterval(start: end.addingTimeInterval(-duration), end: end))
            wideEvent.startFlow(data)
            wideEvent.completeFlow(data, status: .success(reason: nil), onComplete: { _, _ in })

        case .failed(let mintedBeforeFailure, let requested, let error):
            let data = AuthV2TenantMintWideEventData(outcome: .failure,
                                                     requested: requested,
                                                     mintedBeforeFailure: mintedBeforeFailure,
                                                     errorData: WideEventErrorData(error: error))
            wideEvent.startFlow(data)
            wideEvent.completeFlow(data, status: .failure, onComplete: { _, _ in })
        }
    }
}
