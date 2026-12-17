//
//  TabSidebarPixelTests.swift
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
@_spi(Testing) import PixelKit
import Testing

@testable import DuckDuckGo_Privacy_Browser

@MainActor
@Suite("Tab sidebar pixels")
struct TabSidebarPixelTests {

    // MARK: - Names and parameters

    @available(macOS 13, *)
    @Test("Each pixel has its full macOS name and its parameters", .timeLimit(.minutes(1)), arguments: [
        (TabSidebarPixel.enabled(source: .settings), "tab-sidebar_enabled_macos", ["source": "settings"]),
        (TabSidebarPixel.disabled(source: .optionsMenu), "tab-sidebar_disabled_macos", ["source": "options-menu"]),
        (TabSidebarPixel.enabled(source: .mainMenu), "tab-sidebar_enabled_macos", ["source": "main-menu"]),
        (TabSidebarPixel.collapsed(source: .toggleButton), "tab-sidebar_collapsed_macos", ["source": "toggle-button"]),
        (TabSidebarPixel.expanded(source: .edgeDrag), "tab-sidebar_expanded_macos", ["source": "edge-drag"]),
        (TabSidebarPixel.expandWhileHoveringEnabled, "tab-sidebar_expand-while-hovering_enabled_macos", nil),
        (TabSidebarPixel.expandWhileHoveringDisabled, "tab-sidebar_expand-while-hovering_disabled_macos", nil),
        (TabSidebarPixel.hoverPanelOpened, "tab-sidebar_hover-panel_opened_macos", nil),
        (TabSidebarPixel.tabReordered(section: .pinned), "tab-sidebar_tab_reordered_macos", ["section": "pinned"]),
        (TabSidebarPixel.resized, "tab-sidebar_resized_macos", nil),
        (TabSidebarPixel.inUse(layout: .rail), "tab-sidebar_in-use_macos", ["layout": "rail"]),
    ] as [(TabSidebarPixel, String, [String: String]?)])
    func namesAndParameters(pixel: TabSidebarPixel, name: String, parameters: [String: String]?) {
        #expect(pixel.name == name)
        #expect(pixel.namePrefix == .none)
        #expect(pixel.parameters == parameters)
    }

    // MARK: - Default instrumentation

    @available(macOS 13, *)
    @Test("The default instrumentation fires each pixel at its frequency", .timeLimit(.minutes(1)))
    func defaultInstrumentationFrequencies() {
        let pixelKit = PixelKitMock()
        let instrumentation = DefaultTabSidebarInstrumentation(pixelFiring: pixelKit)

        instrumentation.showTabsVerticallyChanged(isOn: true, source: .tabMenu)
        instrumentation.showTabsVerticallyChanged(isOn: false, source: .sidebarMenu)
        instrumentation.layoutChanged(to: .compact, source: .mainMenu)
        instrumentation.layoutChanged(to: .expanded, source: .toggleButton)
        instrumentation.expandWhileHoveringChanged(isOn: true)
        instrumentation.hoverPanelOpened()
        instrumentation.tabReordered(section: .tabs)
        instrumentation.sidebarResized()
        instrumentation.sidebarInUse(layout: .expanded)

        #expect(pixelKit.actualFireCalls == [
            .init(pixel: TabSidebarPixel.enabled(source: .tabMenu), frequency: .standard),
            .init(pixel: TabSidebarPixel.disabled(source: .sidebarMenu), frequency: .standard),
            .init(pixel: TabSidebarPixel.collapsed(source: .mainMenu), frequency: .dailyAndCount),
            .init(pixel: TabSidebarPixel.expanded(source: .toggleButton), frequency: .dailyAndCount),
            .init(pixel: TabSidebarPixel.expandWhileHoveringEnabled, frequency: .standard),
            .init(pixel: TabSidebarPixel.hoverPanelOpened, frequency: .daily),
            .init(pixel: TabSidebarPixel.tabReordered(section: .tabs), frequency: .dailyAndCount),
            .init(pixel: TabSidebarPixel.resized, frequency: .dailyAndCount),
            .init(pixel: TabSidebarPixel.inUse(layout: .expanded), frequency: .daily),
        ])
    }

    // MARK: - Show Tabs Vertically

    private func makePreferences() -> AppearancePreferences {
        AppearancePreferences(persistor: AppearancePreferencesPersistorMock(),
                              privacyConfigurationManager: nil,
                              featureFlagger: nil,
                              aiChatMenuConfig: MockAIChatConfig())
    }

    @available(macOS 13, *)
    @Test("A user's change reports its source; repeating it or an app-driven change does not", .timeLimit(.minutes(1)))
    func showTabsVerticallyReportsUserChanges() {
        let preferences = makePreferences()
        let spy = TabSidebarInstrumentationSpy()

        preferences.setShowTabsInSidebar(true, source: .toolbarMenu, instrumentation: spy)
        preferences.setShowTabsInSidebar(true, source: .toolbarMenu, instrumentation: spy)
        preferences.showTabsInSidebar = false
        preferences.setShowTabsInSidebar(true, source: .settings, instrumentation: spy)
        preferences.setShowTabsInSidebar(false, source: .optionsMenu, instrumentation: spy)

        #expect(preferences.showTabsInSidebar == false)
        #expect(spy.events == ["on:toolbar-menu", "on:settings", "off:options-menu"])
    }

    // MARK: - Reordering

    @available(macOS 13, *)
    @Test("Moving a tab reports its section; a move that goes nowhere does not", .timeLimit(.minutes(1)))
    func reorderReportsSection() {
        let first = Tab(content: .url(URL(string: "https://example.com/1")!, source: .link))
        let second = Tab(content: .url(URL(string: "https://example.com/2")!, source: .link))
        let pinned = Tab(content: .url(URL(string: "https://duck.com")!, source: .link))
        let pinnedSecond = Tab(content: .url(URL(string: "https://duck.ai")!, source: .link))
        let tabCollectionViewModel = TabCollectionViewModel(tabCollection: TabCollection(tabs: [first, second]),
                                                            pinnedTabsManagerProvider: PinnedTabsManagerProvidingMock())
        tabCollectionViewModel.pinnedTabsManager?.tabCollection.append(tab: pinned)
        tabCollectionViewModel.pinnedTabsManager?.tabCollection.append(tab: pinnedSecond)
        let spy = TabSidebarInstrumentationSpy()
        let adapter = TabSidebarContentAdapter(tabCollectionViewModel: tabCollectionViewModel,
                                               closeTab: { _ in },
                                               schedule: { _ in },
                                               instrumentation: spy)

        adapter.handle(.move(first.uuid, toIndex: 1))
        adapter.handle(.move(pinned.uuid, toIndex: 1))
        adapter.handle(.move(second.uuid, toIndex: 1))
        adapter.handle(.move(second.uuid, toIndex: 1))
        adapter.handle(.move(first.uuid, toIndex: 5))

        #expect(spy.events == ["reordered:tabs", "reordered:pinned", "reordered:tabs"])
    }
}

/// Records what the sidebar reports, as short strings.
private final class TabSidebarInstrumentationSpy: TabSidebarInstrumentation {
    private(set) var events: [String] = []

    func showTabsVerticallyChanged(isOn: Bool, source: TabSidebarPixel.ToggleSource) {
        events.append("\(isOn ? "on" : "off"):\(source.rawValue)")
    }

    func layoutChanged(to layout: TabSidebarLayout, source: TabSidebarPixel.LayoutSource) {
        events.append("\(layout == .compact ? "collapsed" : "expanded"):\(source.rawValue)")
    }

    func expandWhileHoveringChanged(isOn: Bool) {
        events.append("hover:\(isOn)")
    }

    func hoverPanelOpened() {
        events.append("hover-panel")
    }

    func tabReordered(section: TabSidebarPixel.Section) {
        events.append("reordered:\(section.rawValue)")
    }

    func sidebarResized() {
        events.append("resized")
    }

    func sidebarInUse(layout: TabSidebarPixel.Layout) {
        events.append("in-use:\(layout.rawValue)")
    }
}
