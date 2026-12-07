//
//  TabBarViewController+TabSidebarMenu.swift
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
import UIComponents

extension TabBarViewController {

    /// The tab bar's context menu for a sidebar tab, with "to the Left/Right" as "Above/Below" and no submenu.
    func tabSidebarMenuItems(for index: TabIndex) -> [TabSidebarMenuItem] {
        guard let viewModel = tabCollectionViewModel.tabBarViewModel(at: index) else { return [] }
        let action = actionResolvingIndex(ofTabWith: viewModel.uuid)
        var items = tabItems(for: viewModel, isPinned: index.isPinnedTab, action: action)
        items.append(.divider)
        items += pageItems(for: viewModel)
        items.append(.divider)
        if !index.isPinnedTab {
            items.append(.button(UserText.bookmarkAllTabs, isEnabled: tabCollectionViewModel.canBookmarkAllOpenTabs()) { [weak self] in
                self?.bookmarkAllOpenTabs()
            })
            items.append(.divider)
        }
        items.append(.toggle(UserText.showTabsVertically, isOn: true) {
            NSApp.delegateTyped.appearancePreferences.setShowTabsInSidebar(false, source: .tabMenu)
        })
        items.append(.divider)
        items += closeItems(for: index, action: action)
        return items
    }

    private typealias TabAction = (@escaping (TabIndex) -> Void) -> () -> Void

    /// The index can go stale while the menu is open, so each action finds the tab again.
    private func actionResolvingIndex(ofTabWith tabID: TabIdentifier) -> TabAction {
        return { [weak self] action in
            {
                guard let index = self?.tabCollectionViewModel.indexInAllTabs(where: { $0.uuid == tabID }) else { return }
                action(index)
            }
        }
    }

    private func tabItems(for viewModel: any TabBarViewModel, isPinned: Bool, action: TabAction) -> [TabSidebarMenuItem] {
        var items: [TabSidebarMenuItem] = [
            .button(UserText.duplicateTab, isEnabled: viewModel.tabContent.canBeDuplicated, action: action { [weak self] in self?.duplicateTab(at: $0) })
        ]
        if !tabCollectionViewModel.isBurner {
            items.append(.button(isPinned ? UserText.unpinTab : UserText.pinTab,
                                 isEnabled: isPinned || viewModel.tabContent.canBePinned,
                                 action: action { [weak self] in self?.togglePinning(at: $0) }))
        }
        if let tab = (viewModel as? TabViewModel)?.tab {
            items.append(.button(tab.audioState.isMuted ? UserText.unmuteTab : UserText.muteTab) { [weak tab] in tab?.muteUnmuteTab() })
        }
        return items
    }

    private func pageItems(for viewModel: any TabBarViewModel) -> [TabSidebarMenuItem] {
        var items: [TabSidebarMenuItem] = []
        let url = viewModel.tabContent.userEditableUrl
        if let url, url.canFireproof, fireproofDomains.isFireproof(fireproofDomain: url.host ?? "") {
            items.append(.button(UserText.removeFireproofing) { [weak self] in self?.removeFireproofing(url: url) })
        } else {
            items.append(.button(UserText.fireproofSite, isEnabled: url?.canFireproof == true) { [weak self] in
                if let url { self?.fireproof(url: url) }
            })
        }
        if let url, bookmarkManager.isUrlBookmarked(url: url) {
            items.append(.button(UserText.deleteBookmark) { [weak self] in self?.deleteBookmark(with: url) })
        } else {
            items.append(.button(UserText.bookmarkThisPage, isEnabled: viewModel.tabContent.canBeBookmarked) { [weak self, viewModel] in
                self?.addBookmark(for: viewModel)
            })
        }
        return items
    }

    private func closeItems(for index: TabIndex, action: @escaping TabAction) -> [TabSidebarMenuItem] {
        var items: [TabSidebarMenuItem] = [.button(UserText.closeTab, action: action { [weak self] in self?.closeTabFromSidebar(at: $0) })]
        guard case .unpinned(let position) = index else { return items }
        let count = tabCollectionViewModel.tabCollection.tabs.count
        let unpinned: (@escaping (Int) -> Void) -> () -> Void = { body in
            action { if case .unpinned(let position) = $0 { body(position) } }
        }
        items.append(.button(UserText.closeTabsAbove, isEnabled: position > 0, action: unpinned { [weak self] in
            self?.tabCollectionViewModel.removeTabs(before: $0)
        }))
        items.append(.button(UserText.closeTabsBelow, isEnabled: position + 1 < count, action: unpinned { [weak self] in
            self?.tabCollectionViewModel.removeTabs(after: $0)
        }))
        items.append(.button(UserText.closeAllOtherTabs, isEnabled: count > 1, action: unpinned { [weak self] in
            self?.tabCollectionViewModel.removeAllTabs(except: $0)
        }))
        if !tabCollectionViewModel.isBurner {
            items.append(.button(UserText.moveTabToNewWindow, isEnabled: tabCollectionViewModel.allTabsCount > 1, action: unpinned { [weak self] in
                self?.moveToNewWindow(unpinnedIndex: $0, burner: false)
            }))
        }
        return items
    }

    /// Closes a tab and its floating Duck.ai chat, warning first as the tab bar's close button does.
    func closeTabFromSidebar(at index: TabIndex) {
        if tryPresentWarnBeforeCloseForFloatingAIChatIfNeeded(for: index) { return }
        if let tabID = tabCollectionViewModel.tabBarViewModel(at: index)?.uuid {
            aiChatCoordinator?.closeFloatingWindow(for: tabID)
        }
        tabCollectionViewModel.close(at: index)
    }

    private func togglePinning(at index: TabIndex) {
        switch index {
        case .pinned(let position):
            tabCollectionViewModel.unpinTab(at: position)
        case .unpinned(let position):
            tabCollectionViewModel.pinTab(at: position)
        }
    }

    private func bookmarkAllOpenTabs() {
        let websitesInfo = tabCollectionViewModel.tabCollection.tabs.compactMap(WebsiteInfo.init)
        BookmarksDialogViewFactory.makeBookmarkAllOpenTabsView(websitesInfo: websitesInfo, bookmarkManager: bookmarkManager).show()
    }
}
