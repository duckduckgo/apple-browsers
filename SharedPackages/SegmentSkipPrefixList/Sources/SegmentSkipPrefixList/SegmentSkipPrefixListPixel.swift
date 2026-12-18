//
//  SegmentSkipPrefixListPixel.swift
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

import PixelKit

/// Outcomes of a prefix list update check. All fire daily and count.
enum SegmentSkipPrefixListPixel: PixelKit.Event {

    /// Event Trigger: A request failed or returned a response the client cannot use.
    case fetchError

    /// Event Trigger: The downloaded list or diff failed validation. Carries the reason, not the error, so no error parameters are sent.
    case validationError(reason: String)

    /// Event Trigger: A new list was validated and saved.
    case updated

    /// Event Trigger: A validated list could not be saved.
    case updateError

    var name: String {
        let name = switch self {
        case .fetchError: "adBlocking_segmentSkip_prefixes_fetch_error"
        case .validationError: "adBlocking_segmentSkip_prefixes_validation_error"
        case .updated: "adBlocking_segmentSkip_prefixes_updated"
        case .updateError: "adBlocking_segmentSkip_prefixes_update_error"
        }
#if os(macOS)
        return name + "_macos"
#else
        return name
#endif
    }

    var namePrefix: PixelKitNamePrefix { .none }

    var standardParameters: [PixelKitStandardParameter]? { nil }

    var parameters: [String: String]? {
        guard case .validationError(let reason) = self else { return nil }
        return ["reason": reason]
    }
}
