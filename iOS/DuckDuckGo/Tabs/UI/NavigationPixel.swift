//
//  NavigationPixel.swift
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

import Foundation
import PixelKit

/// Counts website navigations. The iOS counterpart of macOS's `m_mac_navigation`, sampled on iOS.
enum NavigationPixel: PixelKit.Event {

    /// Fire with `frequency: .sample(percentage: NavigationPixel.samplePercentage)`.
    static let samplePercentage = 2

    /// Mirrors macOS's `kind` parameter. iOS only reports full main-frame loads: macOS's `client` kind
    /// (same-document navigations) relies on a private WebKit delegate callback that iOS doesn't use.
    enum Kind: String {
        case regular
    }

    case navigation(kind: Kind)

    var name: String {
        switch self {
        case .navigation:
            return "navigation"
        }
    }

    var parameters: [String: String]? {
        switch self {
        case .navigation(let kind):
            return ["kind": kind.rawValue]
        }
    }

    var standardParameters: [PixelKitStandardParameter]? { [.pixelSource] }
}
