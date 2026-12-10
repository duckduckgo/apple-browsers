//
//  AddressBarHomeButtonPixel.swift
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

enum AddressBarHomeButtonPixel: PixelKit.Event {
    case pressed
    case settingOn
    case settingOff

    var name: String {
        switch self {
        case .pressed: return "address-bar_home-button_pressed"
        case .settingOn: return "address-bar_home-button_setting_on"
        case .settingOff: return "address-bar_home-button_setting_off"
        }
    }
    var parameters: [String: String]? { nil }
    var standardParameters: [PixelKitStandardParameter]? { nil }
}
