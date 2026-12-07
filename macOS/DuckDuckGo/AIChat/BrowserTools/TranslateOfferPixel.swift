//
//  TranslateOfferPixel.swift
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
import PixelKit

/// The translate badge (dot) and menu item on the Duck.ai button, named like the Windows pixels. Parameters carry fixed values only: never languages, URLs or titles.
/// All fire daily and count.
enum TranslateOfferPixel: PixelKit.Event {

    /// Event Trigger: The dot came on screen for a page. Not fired again when the user returns to the tab, nor while the window is minimized or the Duck.ai button is hidden.
    case badgeShown

    /// Event Trigger: The user picked Translate and Summarize in the Duck.ai button's menu. `badge` is whether the dot showed when the menu opened.
    case translateClicked(badge: Bool)

    /// Event Trigger: The Translate Pages mode changed in Settings, including a reset.
    case settingChanged(TranslatePagesMode, via: SettingChangeSource)

    enum SettingChangeSource: String {
        case dropdown
        case reset
        case resetAll = "reset_all"
    }

    var name: String {
        switch self {
        case .badgeShown: "aichat_translate_offer_badge_shown_macos"
        case .translateClicked: "aichat_translate_offer_translate_clicked_macos"
        case .settingChanged: "aichat_translate_pages_setting_changed"
        }
    }

    /// The dot and menu pixels follow the current naming rule; the setting pixel keeps its shipped `m_mac_` name.
    var namePrefix: PixelKitNamePrefix {
        switch self {
        case .badgeShown, .translateClicked: .none
        case .settingChanged: .platformDefault
        }
    }

    var parameters: [String: String]? {
        switch self {
        case .badgeShown:
            return nil
        case .translateClicked(let badge):
            return ["badge": String(badge)]
        case .settingChanged(let mode, let source):
            return ["value": mode == .neverAsk ? "never_ask" : "always_ask", "via": source.rawValue]
        }
    }

    var standardParameters: [PixelKitStandardParameter]? { nil }
}
