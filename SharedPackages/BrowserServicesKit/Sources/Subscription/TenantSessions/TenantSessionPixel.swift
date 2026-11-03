//
//  TenantSessionPixel.swift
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

import Common
import Foundation
import PixelKit

/// The pixel counting the `TenantSessionEvent`s of a tenant process.
public struct TenantSessionPixel: PixelKit.Event {

    private enum Keys {
        static let event = "event"
        static let process = "process"
    }

    /// The reported event.
    public let event: TenantSessionEvent
    /// The tenant process that reported the event.
    public let process: SubscriptionProcess

    /// - Parameters:
    ///   - event: The reported event.
    ///   - process: The tenant process that reported the event.
    public init(event: TenantSessionEvent, process: SubscriptionProcess) {
        self.event = event
        self.process = process
    }

    public var namePrefix: PixelKitNamePrefix { .none }

    public var name: String {
#if os(macOS)
        return "subscription_tenant-session_macos"
#else
        return "subscription_tenant-session"
#endif
    }

    public var parameters: [String: String]? {
        [Keys.event: event.pixelValue, Keys.process: process.rawValue]
    }

    public var standardParameters: [PixelKitStandardParameter]? { [.pixelSource] }

    /// An event mapping for `TenantTokenStorage` that fires a `TenantSessionPixel` for each event.
    /// - Parameters:
    ///   - process: The tenant process the storage belongs to.
    ///   - pixelFiring: Fires the pixels with the `.standard` frequency. Nothing is fired when nil.
    /// - Returns: The event mapping.
    public static func eventMapping(process: SubscriptionProcess, pixelFiring: PixelFiring?) -> EventMapping<TenantSessionEvent> {
        EventMapping { event, _, _, _ in
            pixelFiring?.fire(TenantSessionPixel(event: event, process: process), frequency: .standard)
        }
    }
}

private extension TenantSessionEvent {

    var pixelValue: String {
        switch self {
        case .adoptedFromInbox: return "adopted_from_inbox"
        case .droppedForSignOut: return "dropped_for_sign_out"
        case .droppedForAnotherAccount: return "dropped_for_another_account"
        case .needsSessionSet: return "needs_session_set"
        case .needsSessionCleared: return "needs_session_cleared"
        case .revertedToShared: return "reverted_to_shared"
        }
    }
}
