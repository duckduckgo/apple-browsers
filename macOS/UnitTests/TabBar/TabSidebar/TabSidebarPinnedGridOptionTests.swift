//
//  TabSidebarPinnedGridOptionTests.swift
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

import AppKit
import Combine
@_spi(Testing) import Persistence
import PrivacyConfig
import PrivacyConfigTestsUtils
@_spi(Testing) import SharedTestUtilities
import Testing

@testable import DuckDuckGo_Privacy_Browser

@MainActor
@Suite("Tab sidebar Pinned Tab Grid option")
struct TabSidebarPinnedGridOptionTests {

    private func makePreferences(persistor: AppearancePreferencesPersistor = AppearancePreferencesPersistorMock()) -> AppearancePreferences {
        AppearancePreferences(persistor: persistor,
                              privacyConfigurationManager: MockPrivacyConfigurationManager(),
                              featureFlagger: MockFeatureFlagger(),
                              aiChatMenuConfig: MockAIChatConfig())
    }

    @available(macOS 13, *)
    @Test("The option is off by default, persists, and publishes changes", .timeLimit(.minutes(1)))
    func preferencePersistsAndPublishes() throws {
        let store = try MockKeyValueFileStore()
        let preferences = makePreferences(persistor: AppearancePreferencesUserDefaultsPersistor(keyValueStore: store))
        var published: [Bool] = []
        let cancellable = preferences.$tabSidebarPinnedTabsGrid.sink { published.append($0) }
        defer { cancellable.cancel() }

        #expect(!preferences.tabSidebarPinnedTabsGrid)
        preferences.tabSidebarPinnedTabsGrid = true

        #expect(published == [false, true])
        #expect(makePreferences(persistor: AppearancePreferencesUserDefaultsPersistor(keyValueStore: store)).tabSidebarPinnedTabsGrid)
    }

    @available(macOS 13, *)
    @Test("The sidebar's empty-space menu checks the option and toggles it", .timeLimit(.minutes(1)))
    func sidebarMenuTogglesOption() throws {
        let preferences = makePreferences()
        let sidebar = TabSidebarViewController(adapter: TabSidebarContentAdapter(tabCollectionViewModel: TabCollectionViewModel(tabCollection: TabCollection(tabs: [Tab(content: .newtab)]),
                                                                                                                           pinnedTabsManagerProvider: PinnedTabsManagerProvidingMock())) { _ in },
                                               appearancePreferences: preferences,
                                               themeManager: ThemeManager(appearancePreferences: preferences))

        func gridItem() throws -> (menu: NSMenu, index: Int) {
            let menu = sidebar.makeSidebarMenu()
            return (menu, try #require(menu.items.firstIndex { $0.title == UserText.tabSidebarPinnedTabsGrid }))
        }

        var (menu, index) = try gridItem()
        #expect(menu.items[index].state == .off)
        menu.performActionForItem(at: index)
        #expect(preferences.tabSidebarPinnedTabsGrid)

        (menu, index) = try gridItem()
        #expect(menu.items[index].state == .on)
        menu.performActionForItem(at: index)
        #expect(!preferences.tabSidebarPinnedTabsGrid)
    }

    @available(macOS 13, *)
    @Test("A pinned tab's menu carries the option, checked as set, and toggles it; other tabs' menus don't", .timeLimit(.minutes(1)))
    func pinnedTabMenuTogglesOption() throws {
        let preferences = NSApp.delegateTyped.appearancePreferences
        let original = preferences.tabSidebarPinnedTabsGrid
        defer { preferences.tabSidebarPinnedTabsGrid = original }
        let mainViewController = makeMainViewController()
        let tabBar = mainViewController.tabBarViewController

        func gridItem(_ index: TabIndex) -> (menu: NSMenu, index: Int)? {
            guard let menu = tabBar.tabSidebarMenu(for: index),
                  let item = menu.items.firstIndex(where: { $0.title == UserText.tabSidebarPinnedTabsGrid }) else { return nil }
            return (menu, item)
        }

        #expect(gridItem(.unpinned(0)) == nil)

        preferences.tabSidebarPinnedTabsGrid = false
        let (menu, index) = try #require(gridItem(.pinned(0)))
        #expect(menu.items[index].state == .off)
        menu.performActionForItem(at: index)
        #expect(preferences.tabSidebarPinnedTabsGrid)
        #expect(try #require(gridItem(.pinned(0))).menu.items.contains { $0.title == UserText.tabSidebarPinnedTabsGrid && $0.state == .on })
    }

    /// A window's main view with one tab and one pinned tab.
    private func makeMainViewController() -> MainViewController {
        let featureFlagger = MockFeatureFlagger()
        let tabCollectionViewModel = TabCollectionViewModel(tabCollection: TabCollection(tabs: [Tab(content: .newtab)]),
                                                            pinnedTabsManagerProvider: PinnedTabsManagerProvidingMock(),
                                                            windowControllersManager: WindowControllersManagerMock())
        tabCollectionViewModel.pinnedTabsManager?.tabCollection.append(tab: Tab(content: .url(URL(string: "https://duck.com")!, source: .link)))
        let mainViewController = MainViewController(
            tabCollectionViewModel: tabCollectionViewModel,
            autofillPopoverPresenter: DefaultAutofillPopoverPresenter(pinningManager: MockPinningManager()),
            aiChatSessionStore: AIChatSessionStore(featureFlagger: featureFlagger),
            featureFlagger: featureFlagger
        )
        _ = mainViewController.view
        return mainViewController
    }
}
