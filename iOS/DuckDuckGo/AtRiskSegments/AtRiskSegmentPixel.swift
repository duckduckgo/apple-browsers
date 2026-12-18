//
//  AtRiskSegmentPixel.swift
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

import PixelKit

enum AtRiskSegmentPixel: PixelKit.Event {
    case firstEntered(Set<AtRiskSegment>)
    case entered(AtRiskSegment)

    var name: String {
        switch self {
        case .firstEntered: return "at-risk-segments_first-entered_u"
        case .entered: return "at-risk-segments_entered"
        }
    }

    var parameters: [String: String]? {
        switch self {
        case .firstEntered(let segments):
            return ["segments": segments.map(\.pixelValue).sorted().joined(separator: ",")]
        case .entered(let segment):
            return ["segment": segment.pixelValue]
        }
    }

    var standardParameters: [PixelKitStandardParameter]? { nil }
}

extension AtRiskSegment {

    var pixelValue: String {
        switch self {
        case .daily: return "daily"
        case .weekly: return "weekly"
        case .highVolume: return "high_volume"
        case .singleUse: return "single_use"
        }
    }
}
