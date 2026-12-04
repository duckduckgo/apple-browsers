//
//  SegmentSkipPixel.swift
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

import BrowserServicesKit
import PixelKit

/// Segment Skip settings pixels. All fire daily and count.
enum SegmentSkipPixel: PixelKit.Event {

    /// Event Trigger: The user opened the Segment Skip picker in YouTube ad blocking settings, once per visit to that screen.
    case settingsClicked

    /// Event Trigger: The user picked a Segment Skip mode different from the stored one.
    case settingsUpdated(SegmentSkipSetting)

    var name: String {
        switch self {
        case .settingsClicked: "adBlocking_segmentSkip_settings_clicked"
        case .settingsUpdated: "adBlocking_segmentSkip_settings_updated"
        }
    }

    var standardParameters: [PixelKitStandardParameter]? { nil }

    var parameters: [String: String]? {
        switch self {
        case .settingsClicked: nil
        case .settingsUpdated(let setting): ["segment_skip_status": setting.pixelValue]
        }
    }
}
