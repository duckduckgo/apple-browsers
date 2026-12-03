//
//  ChromeLayout.swift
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

import UIKit

/// Which browser chrome the main window shows at its current size. Every width-dependent layout choice reads this.
enum ChromeLayout: Equatable {

    /// Phone address bar and bottom toolbar. Landscape phones may switch to minimal chrome on top of this.
    case compact
    /// iPad address bar under the horizontal tabs bar.
    case tabsBar
    /// iPad address bar beside a full-height tabs sidebar on the leading edge.
    case tabSidebar

    static let minimumTabsBarWidth: CGFloat = 678
    /// Narrower regular-width iPad windows would leave the address field no room beside a sidebar, so they keep the
    /// tabs bar.
    static let minimumTabSidebarWindowWidth: CGFloat = 700

    /// - Parameter prefersTabSidebar: The feature flag and the user's setting, both on.
    init(isPad: Bool, width: CGFloat, horizontalSizeClass: UIUserInterfaceSizeClass, prefersTabSidebar: Bool) {
        if isPad && prefersTabSidebar && horizontalSizeClass == .regular && width >= Self.minimumTabSidebarWindowWidth {
            self = .tabSidebar
        } else if isPad && width >= Self.minimumTabsBarWidth {
            self = .tabsBar
        } else {
            self = .compact
        }
    }

    /// Below this window width the tabs sidebar narrows and the address bar row tightens its button spacing, so the
    /// page and the address field keep their room (iPad mini in landscape is about 1130pt wide).
    static let narrowWindowWidth: CGFloat = 1180

    static func tabSidebarWidth(windowWidth: CGFloat) -> CGFloat {
        windowWidth < narrowWindowWidth ? 240 : 280
    }

    static func usesCompactTopRow(windowWidth: CGFloat) -> Bool {
        windowWidth < narrowWindowWidth
    }

    /// The iPad address bar with no bottom toolbar.
    var usesLargeWidthChrome: Bool {
        self != .compact
    }
}
