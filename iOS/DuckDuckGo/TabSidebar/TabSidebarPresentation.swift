//
//  TabSidebarPresentation.swift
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
import Foundation
import PrivacyConfig
import UIComponents

/// The tabs sidebar's width: a list of titled tabs, or a rail of favicons. Persisted across launches.
enum TabSidebarPresentation: String, CaseIterable {
    case expanded
    case compact

    /// Reads values saved before the rail replaced hiding the sidebar.
    init?(storedValue: String) {
        switch storedValue {
        case "docked": self = .expanded
        case "hidden": self = .compact
        default: self.init(rawValue: storedValue)
        }
    }

    var toggled: TabSidebarPresentation {
        self == .expanded ? .compact : .expanded
    }

    var layout: TabSidebarLayout {
        self == .expanded ? .expanded : .compact
    }
}

/// Whether this build and device offer the tabs sidebar, and whether the user turned it on. Read fresh each time, so
/// a flag or setting change applies on the next read.
struct TabSidebarAvailability {

    let featureFlagger: FeatureFlagger
    /// iPad only.
    let canDeviceShowTabSidebar: Bool

    /// Settings shows the toggle.
    var isSettingAvailable: Bool {
        featureFlagger.isFeatureOn(.verticalTabs) && canDeviceShowTabSidebar
    }

    /// The sidebar shows wherever the window is regular width.
    func prefersTabSidebar(_ settings: AppSettings) -> Bool {
        isSettingAvailable && settings.showsTabsInSidebar
    }
}
