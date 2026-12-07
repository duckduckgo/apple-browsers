//
//  TabSwitcherReorderPixel.swift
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

enum TabSwitcherReorderPixel: PixelKit.Event {

    enum Outcome: String {
        /// The drag ended without a drop, so the tab returned to where it started.
        case cancelled
        /// The tab was dropped back in its original slot.
        case samePosition = "same_position"
        /// A drop happened but the move could not be applied.
        case failed
    }

    /// A tab reorder drag ended without changing the tab order.
    case unchanged(outcome: Outcome)

    var name: String { "tab-switcher_reorder_unchanged" }

    var parameters: [String: String]? {
        switch self {
        case .unchanged(let outcome): return ["outcome": outcome.rawValue]
        }
    }

    var standardParameters: [PixelKitStandardParameter]? { nil }
}
