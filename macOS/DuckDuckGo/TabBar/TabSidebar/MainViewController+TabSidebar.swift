//
//  MainViewController+TabSidebar.swift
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

/// PROTOTYPE: who owns the window's top-leading corner when the sidebar keeps only pinned tabs.
/// Set with `defaults write <bundle id> tabs.sidebar.split-variant toolbarFirst`.
enum TabSidebarSplitLayout: String {
    /// Safari's shape: the sidebar runs full height under the traffic lights, and the tab bar leads the content column.
    case sidebarFirst
    /// Opera and Vivaldi's shape: the tab bar and toolbar span the window, and the pinned rail sits beside the page only.
    case toolbarFirst

    static var current: TabSidebarSplitLayout {
        UserDefaults.standard.string(forKey: "tabs.sidebar.split-variant").flatMap(Self.init) ?? .sidebarFirst
    }
}

extension MainViewController {

    /// Swaps the tab bar for the tab sidebar, or back. Pop-up windows keep the tab bar hidden and get no sidebar.
    func setTabSidebarEnabled(_ isEnabled: Bool) {
        guard !isInPopUpWindow else { return }
        let splitsPinnedTabs = NSApp.delegateTyped.appearancePreferences.tabSidebarSplitsPinnedTabs
        if isEnabled, tabSidebarViewController == nil {
            let adapter = TabSidebarContentAdapter(tabCollectionViewModel: tabCollectionViewModel,
                                                   closeTab: { [weak self] index in self?.tabBarViewController.closeTabFromSidebar(at: index) },
                                                   moveToNewWindow: { [weak self] index, point in
                guard let self else { return }
                tabBarViewController.moveToNewWindow(unpinnedIndex: index, droppingPoint: point, burner: tabCollectionViewModel.isBurner)
            })
            adapter.showsOnlySidebarTabs = splitsPinnedTabs
            if splitsPinnedTabs, tabCollectionViewModel.sidebarTabIDs.isEmpty {
                // PROTOTYPE: the sidebar starts with the window's pinned tabs; drag any tab in or out.
                tabCollectionViewModel.sidebarTabIDs = Set(tabCollectionViewModel.pinnedTabsCollection?.tabs.map(\.uuid) ?? [])
            }
            adapter.contextMenu = { [weak self, weak adapter] id in
                guard let self, let index = adapter?.tabIndex(of: id) else { return nil }
                return tabBarViewController.tabSidebarMenu(for: index)
            }
            let sidebar = TabSidebarViewController(adapter: adapter,
                                                   appearancePreferences: NSApp.delegateTyped.appearancePreferences,
                                                   themeManager: themeManager)
            sidebar.showTabPreview = { [weak self] previewable, isSelected, topLeft, isStillHovered in
                self?.tabBarViewController.showTabPreview(for: previewable, isSelected: isSelected, topLeftPointInWindow: topLeft, isStillHovered: isStillHovered)
            }
            sidebar.hideTabPreview = { [weak self] in self?.tabBarViewController.hideTabPreview(allowQuickRedisplay: true) }
            tabSidebarViewController = sidebar
            mainView.tabSidebarSplitLayout = splitsPinnedTabs ? .current : nil
            tabBarViewController.setLeavesOutSidebarTabs(splitsPinnedTabs)
            tabBarViewController.setHiddenForTabSidebar(!splitsPinnedTabs)
            tabBarViewController.setLeavesRoomForTrafficLights(mainView.tabSidebarSplitLayout != .sidebarFirst)
            sidebar.install(in: mainView, parent: self, navigationBar: navigationBarViewController)
            if view.window?.isFullScreen == true, !NSApp.delegateTyped.appearancePreferences.showTabsAndBookmarksBarOnFullScreen {
                sidebar.handle(.fullScreen(true))
            }
            moveTabBarButtons(toNavigationBar: !splitsPinnedTabs)
            navigationBarViewController.setTabSidebarLayout(true)
        } else if !isEnabled, let sidebar = tabSidebarViewController {
            sidebar.uninstall()
            tabSidebarViewController = nil
            moveTabBarButtons(toNavigationBar: false)
            navigationBarViewController.setTabSidebarLayout(false)
            tabBarViewController.setHiddenForTabSidebar(false)
            tabBarViewController.setLeavesOutSidebarTabs(false)
            tabBarViewController.setLeavesRoomForTrafficLights(true)
            mainView.tabSidebarSplitLayout = nil
        }
    }

    /// Moves the Duck.ai controls to lead the navigation bar's buttons and the Fire button to their trailing group, or both back to the tab bar.
    private func moveTabBarButtons(toNavigationBar isMoving: Bool) {
        let stack = navigationBarViewController.tabBarButtonsStackView
        let duckAIStack = navigationBarViewController.duckAIButtonsStackView
        tabBarViewController.moveTrailingButtons(to: isMoving ? stack : nil, duckAITo: duckAIStack)
        stack.isHidden = !isMoving
        duckAIStack.isHidden = !isMoving || duckAIStack.arrangedSubviews.isEmpty
    }
}
