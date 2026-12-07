//
//  TabSidebarPresentation.swift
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

import CoreGraphics
import UIComponents

/// Where a window's tab sidebar sits.
enum TabSidebarPresentation: Equatable {
    /// Full width, with tab titles.
    case expanded
    /// A rail of favicons.
    case compact
    /// Off screen, in full screen.
    case hiddenInFullScreen
}

/// The sidebar's presentation and the transitions between its states.
struct TabSidebarPresentationState: Equatable {

    enum Event: Equatable {
        /// The toggle button or the View menu item; in full screen it shows or hides the sidebar.
        case toggle
        /// Full screen hides the sidebar; leaving full screen restores it.
        case fullScreen(Bool)
        /// The sidebar's edge was dragged to `width`.
        case dragged(width: CGFloat)
    }

    /// Dragging the edge narrower than this collapses the sidebar to a rail; wider expands it.
    static let collapseWidth: CGFloat = 150

    /// The user's choice; full screen hides the sidebar without changing it.
    private(set) var layout: TabSidebarLayout
    private(set) var isInFullScreen = false
    private(set) var isHiddenInFullScreen = false

    var presentation: TabSidebarPresentation {
        if isHiddenInFullScreen { return .hiddenInFullScreen }
        return layout == .compact ? .compact : .expanded
    }

    init(layout: TabSidebarLayout) {
        self.layout = layout
    }

    mutating func handle(_ event: Event) {
        switch event {
        case .toggle where isInFullScreen:
            isHiddenInFullScreen.toggle()
        case .toggle:
            layout = layout == .compact ? .expanded : .compact
        case .fullScreen(let isOn):
            isInFullScreen = isOn
            isHiddenInFullScreen = isOn
        case .dragged(let width) where !isHiddenInFullScreen:
            layout = width < Self.collapseWidth ? .compact : .expanded
        case .dragged:
            break
        }
    }
}
