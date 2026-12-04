//
//  AIChatHeaderHomeButtonPixel.swift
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

/// A tap on the home button in the Duck.ai tab's chat header.
///
/// Its own pixel, not an `AIChatHeaderPlusMenuPixel` item: the button sits outside the + menu,
/// and keeping it apart leaves that pixel's item counts meaning what they say.
enum AIChatHeaderHomeButtonPixel: PixelKit.Event {

    case tapped(simplifiedPromptBox: Bool)

    var name: String { "aichat_header_home_button_tapped" }

    var parameters: [String: String]? {
        switch self {
        case .tapped(let simplifiedPromptBox):
            typealias Keys = UnifiedToggleInputCoordinatorPixelHelper
            return [Keys.simplifiedPromptBoxKey: Keys.simplifiedPromptBoxValue(simplifiedPromptBox)]
        }
    }

    var standardParameters: [PixelKitStandardParameter]? { nil }
}
