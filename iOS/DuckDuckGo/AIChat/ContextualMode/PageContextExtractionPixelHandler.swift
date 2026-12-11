//
//  PageContextExtractionPixelHandler.swift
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

import AIChat
import AppTelemetry
import Foundation
import PixelKit

/// Maps a `PageContextExtractionOutcome` to the iOS extraction-measurement pixels.
protocol PageContextExtractionPixelFiring {
    func fire(_ outcome: PageContextExtractionOutcome,
              trigger: PageContextExtractionTrigger,
              latency: PageContextExtractionLatencyBucket?,
              contextType: PageContextType)
}

final class PageContextExtractionPixelHandler: PageContextExtractionPixelFiring {

    private let firePixel: (Pixel.Event, [String: String]) -> Void

    init(firePixel: @escaping (Pixel.Event, [String: String]) -> Void = { PixelKit.fire($0, frequency: .dailyAndCount, options: .parameters($1)) }) {
        self.firePixel = firePixel
    }

    func fire(_ outcome: PageContextExtractionOutcome,
              trigger: PageContextExtractionTrigger,
              latency: PageContextExtractionLatencyBucket?,
              contextType: PageContextType) {
        switch outcome {
        case .success:
            firePixel(.aiChatPageContextExtractionSuccess, ["context_type": contextType.rawValue])
        case .failure(let reason):
            var params = ["reason": reason.rawValue, "trigger": trigger.rawValue, "context_type": contextType.rawValue]
            if let latency {
                params["latency"] = latency.rawValue
            }
            firePixel(.aiChatPageContextExtractionFailed, params)
        case .prevented(let category):
            // `category` already names the page kind, so no context_type here.
            firePixel(.aiChatPageContextExtractionPrevented,
                      ["category": category, "reason": "non_attachable", "trigger": trigger.rawValue])
        }
    }
}
