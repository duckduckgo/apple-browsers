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

extension MainViewController {

    /// Swaps the tab bar for the tab sidebar, or back. Pop-up windows keep the tab bar hidden and get no sidebar.
    func setTabSidebarEnabled(_ isEnabled: Bool) {
        guard !isInPopUpWindow else { return }
        if isEnabled, tabSidebarViewController == nil {
            let adapter = TabSidebarContentAdapter(tabCollectionViewModel: tabCollectionViewModel) { [weak self] index in
                self?.tabBarViewController.closeTabFromSidebar(at: index)
            }
            adapter.model.contextMenu = { [weak self, weak adapter] id in
                guard let self, let index = adapter?.tabIndex(of: id) else { return [] }
                return tabBarViewController.tabSidebarMenuItems(for: index)
            }
            adapter.model.sidebarMenu = {
                [.toggle(UserText.showTabsVertically, isOn: true) {
                    NSApp.delegateTyped.appearancePreferences.setShowTabsInSidebar(false, source: .sidebarMenu)
                }]
            }
            let sidebar = TabSidebarViewController(adapter: adapter,
                                                   appearancePreferences: NSApp.delegateTyped.appearancePreferences,
                                                   themeManager: themeManager)
            tabSidebarViewController = sidebar
            tabBarViewController.hideTabPreview()
            tabBarViewController.view.isHidden = true
            sidebar.install(in: mainView, parent: self, navigationBar: navigationBarViewController)
            if view.window?.isFullScreen == true, !NSApp.delegateTyped.appearancePreferences.showTabsAndBookmarksBarOnFullScreen {
                sidebar.handle(.fullScreen(true))
            }
            moveTabBarButtons(toNavigationBar: true)
            navigationBarViewController.setTabSidebarLayout(true)
        } else if !isEnabled, let sidebar = tabSidebarViewController {
            sidebar.uninstall()
            tabSidebarViewController = nil
            moveTabBarButtons(toNavigationBar: false)
            navigationBarViewController.setTabSidebarLayout(false)
            tabBarViewController.view.isHidden = false
        }
    }

    /// Moves the Duck.ai controls and the Fire button to the navigation bar's trailing edge, or back to the tab bar.
    private func moveTabBarButtons(toNavigationBar isMoving: Bool) {
        let stack = navigationBarViewController.tabBarButtonsStackView
        tabBarViewController.moveTrailingButtons(to: isMoving ? stack : nil)
        stack.isHidden = !isMoving
    }

    /// The rail's width and the open list's padding, from the window's traffic lights.
    func setTabSidebarTrafficLightMetrics(railWidth: CGFloat, expandedListPadding: CGFloat) {
        tabSidebarViewController?.setTrafficLightMetrics(railWidth: railWidth, expandedListPadding: expandedListPadding)
    }

    /// Full screen hides the sidebar, rail included, unless the setting to show tabs in full screen is on.
    func setTabSidebarHiddenForFullScreen(_ isHidden: Bool) {
        tabSidebarViewController?.handle(.fullScreen(isHidden))
    }
}
