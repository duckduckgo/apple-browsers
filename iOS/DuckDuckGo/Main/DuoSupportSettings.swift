//
//  DuoSupportSettings.swift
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
import Persistence

enum DuoSupportStorageKeys: String, StorageKeyDescribing {
    case verticalBarControls = "duo-support-vertical-bar-controls"
    case innerScreenVerticalBar = "duo-support-inner-screen-vertical-bar"
    case horizontalBrowsingStatusBar = "duo-support-horizontal-browsing-status-bar"
}

/// Debug choices for iPhone Duo layouts, so both layouts can be compared on a device.
struct DuoSupportDebugKeys: StoringKeys {
    let verticalBarControls = StorageKey<Bool>(DuoSupportStorageKeys.verticalBarControls)
    let innerScreenVerticalBar = StorageKey<Bool>(DuoSupportStorageKeys.innerScreenVerticalBar)
    let horizontalBrowsingStatusBar = StorageKey<Bool>(DuoSupportStorageKeys.horizontalBrowsingStatusBar)
}

extension Notification.Name {
    static let duoSupportSettingsDidChange = Notification.Name("com.duckduckgo.duoSupportSettingsDidChange")
}

extension KeyedStoring where Keys == DuoSupportDebugKeys {

    /// Browser controls move into the vertical status bar only when turned on in the Debug menu.
    var hostsControlsInVerticalBar: Bool {
        self.verticalBarControls ?? false
    }

    /// Like Safari, the inner screen shows the status bar along the top unless the Debug menu keeps the vertical bar.
    var keepsVerticalBarOnInnerScreen: Bool {
        self.innerScreenVerticalBar ?? false
    }

    /// Shows the status bar along the top of iPhone Duo's front screen rather than in a vertical bar.
    var showsHorizontalStatusBarWhenBrowsing: Bool {
        self.horizontalBrowsingStatusBar ?? false
    }
}
