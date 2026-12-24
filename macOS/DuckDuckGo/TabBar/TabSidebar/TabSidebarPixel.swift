//
//  TabSidebarPixel.swift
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

/// Usage of the vertical tab sidebar. Definitions: `macOS/PixelDefinitions/pixels/definitions/tab_sidebar_pixels.json5`.
enum TabSidebarPixel: PixelKit.Event {
    var namePrefix: PixelKitNamePrefix { .none }

    /// Where the user turned Show Tabs Vertically on or off.
    enum ToggleSource: String {
        case settings
        case tabMenu = "tab-menu"
        case toolbarMenu = "toolbar-menu"
        case sidebarMenu = "sidebar-menu"
        case optionsMenu = "options-menu"
        case mainMenu = "main-menu"
    }

    /// What docked the sidebar open or collapsed it to the rail.
    enum LayoutSource: String {
        case toggleButton = "toggle-button"
        case mainMenu = "main-menu"
        case edgeDrag = "edge-drag"
    }

    enum Section: String {
        case pinned
        case tabs
    }

    enum Layout: String {
        case rail
        case expanded
    }

    case enabled(source: ToggleSource)
    case disabled(source: ToggleSource)
    case collapsed(source: LayoutSource)
    case expanded(source: LayoutSource)
    case expandWhileHoveringEnabled
    case expandWhileHoveringDisabled
    case hoverPanelOpened
    case tabReordered(section: Section)
    case resized
    case inUse(layout: Layout)

    var name: String {
        switch self {
        case .enabled: return "tab-sidebar_enabled_macos"
        case .disabled: return "tab-sidebar_disabled_macos"
        case .collapsed: return "tab-sidebar_collapsed_macos"
        case .expanded: return "tab-sidebar_expanded_macos"
        case .expandWhileHoveringEnabled: return "tab-sidebar_expand-while-hovering_enabled_macos"
        case .expandWhileHoveringDisabled: return "tab-sidebar_expand-while-hovering_disabled_macos"
        case .hoverPanelOpened: return "tab-sidebar_hover-panel_opened_macos"
        case .tabReordered: return "tab-sidebar_tab_reordered_macos"
        case .resized: return "tab-sidebar_resized_macos"
        case .inUse: return "tab-sidebar_in-use_macos"
        }
    }

    var parameters: [String: String]? {
        switch self {
        case .enabled(let source), .disabled(let source):
            return ["source": source.rawValue]
        case .collapsed(let source), .expanded(let source):
            return ["source": source.rawValue]
        case .tabReordered(let section):
            return ["section": section.rawValue]
        case .inUse(let layout):
            return ["layout": layout.rawValue]
        case .expandWhileHoveringEnabled, .expandWhileHoveringDisabled, .hoverPanelOpened, .resized:
            return nil
        }
    }

    var standardParameters: [PixelKitStandardParameter]? { nil }
}
