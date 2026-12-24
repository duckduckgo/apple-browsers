//
//  TabSwitcherAskDuckAIPixel.swift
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

import AppExtensionTelemetry
import PixelKit

enum TabSwitcherAskDuckAIPixel: PixelKit.Event {

    enum Surface: String {
        case tabLongPress = "tab_long_press"
        case more
        case selectModeLongPress = "select_mode_long_press"
    }

    case shown(surface: Surface, browsingMode: BrowsingMode)
    case clicked(surface: Surface, browsingMode: BrowsingMode)

    var name: String {
        switch self {
        case .shown: return "tab_switcher_ask_duck_ai_shown"
        case .clicked: return "tab_switcher_ask_duck_ai_clicked"
        }
    }

    var parameters: [String: String]? {
        switch self {
        case .shown(let surface, let browsingMode), .clicked(let surface, let browsingMode):
            return ["surface": surface.rawValue, PixelParameters.browsingMode: browsingMode.pixelParamValue]
        }
    }

    var standardParameters: [PixelKitStandardParameter]? { nil }
}
