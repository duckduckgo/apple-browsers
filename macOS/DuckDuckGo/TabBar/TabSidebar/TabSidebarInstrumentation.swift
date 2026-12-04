//
//  TabSidebarInstrumentation.swift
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
import UIComponents

/// Reports what people do with the tab sidebar. Callers report only their own users' actions, never app-driven changes.
protocol TabSidebarInstrumentation {
    func showTabsVerticallyChanged(isOn: Bool, source: TabSidebarPixel.ToggleSource)
    func layoutChanged(to layout: TabSidebarLayout, source: TabSidebarPixel.LayoutSource)
    func expandWhileHoveringChanged(isOn: Bool)
    func hoverPanelOpened()
    func tabReordered(section: TabSidebarPixel.Section)
    func sidebarResized()
    /// At launch and on activation while the sidebar is on; sent at most once a day.
    func sidebarInUse(layout: TabSidebarPixel.Layout)
}

struct DefaultTabSidebarInstrumentation: TabSidebarInstrumentation {

    private let pixelFiring: PixelFiring?

    init(pixelFiring: PixelFiring? = PixelKit.shared) {
        self.pixelFiring = pixelFiring
    }

    func showTabsVerticallyChanged(isOn: Bool, source: TabSidebarPixel.ToggleSource) {
        pixelFiring?.fire(isOn ? TabSidebarPixel.enabled(source: source) : TabSidebarPixel.disabled(source: source), frequency: .standard)
    }

    func layoutChanged(to layout: TabSidebarLayout, source: TabSidebarPixel.LayoutSource) {
        let pixel = layout == .compact ? TabSidebarPixel.collapsed(source: source) : TabSidebarPixel.expanded(source: source)
        pixelFiring?.fire(pixel, frequency: .dailyAndCount)
    }

    func expandWhileHoveringChanged(isOn: Bool) {
        pixelFiring?.fire(isOn ? TabSidebarPixel.expandWhileHoveringEnabled : TabSidebarPixel.expandWhileHoveringDisabled, frequency: .standard)
    }

    func hoverPanelOpened() {
        pixelFiring?.fire(TabSidebarPixel.hoverPanelOpened, frequency: .dailyAndCount)
    }

    func tabReordered(section: TabSidebarPixel.Section) {
        pixelFiring?.fire(TabSidebarPixel.tabReordered(section: section), frequency: .dailyAndCount)
    }

    func sidebarResized() {
        pixelFiring?.fire(TabSidebarPixel.resized, frequency: .dailyAndCount)
    }

    func sidebarInUse(layout: TabSidebarPixel.Layout) {
        pixelFiring?.fire(TabSidebarPixel.inUse(layout: layout), frequency: .daily)
    }
}
