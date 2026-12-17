//
//  DuckAIPlacesPrototype.swift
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

import FeatureFlags_iOS
import os
import UIKit

/// Prototype: the browser and Duck.ai as two places with an app-wide switch.
enum DuckAIPlacesPrototype {

    static let logger = Logger(subsystem: "com.duckduckgo.mobile.ios", category: "DuckAIPlaces")

    static var isOn: Bool {
        UIDevice.current.userInterfaceIdiom == .phone
            && AppDependencyProvider.shared.featureFlagger.isFeatureOn(.duckAIPlacesPrototype)
    }

    /// The tabs a tab list shows: only web tabs while the prototype is on.
    static func displayedTabs(_ model: TabsModelManaging) -> TabsModelManaging {
        isOn ? WebPlaceTabsModel.wrapping(model) : model
    }
}
