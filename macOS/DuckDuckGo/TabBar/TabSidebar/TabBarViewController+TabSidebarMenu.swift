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
import DesignResourcesKitIcons

extension TabBarViewController {

    /// The tab bar's context menu for a sidebar tab, with "to the Left/Right" as "Above/Below".
    func tabSidebarMenu(for index: TabIndex) -> NSMenu? {
        guard let viewModel = tabCollectionViewModel.tabBarViewModel(at: index) else { return nil }
        let action = actionResolvingIndex(ofTabWith: viewModel.uuid)
        var items: [NSMenuItem] = [
            .sidebarButton(UserText.newTabBelow, image: DesignSystemImages.Glyphs.Size12.tabNew, action: action { [weak self] in self?.insertNewTab(nextTo: $0) })
        ]
        items += tabItems(for: viewModel, isPinned: index.isPinnedTab, action: action)
        items.append(.separator())
        items += pageItems(for: viewModel)
        items.append(.separator())
        if !index.isPinnedTab {
            items.append(.sidebarButton(UserText.bookmarkAllTabs, isEnabled: tabCollectionViewModel.canBookmarkAllOpenTabs()) { [weak self] in
                self?.bookmarkAllOpenTabs()
            })
            items.append(.separator())
        }
        items.append(BlockMenuItem(title: UserText.showTabsHorizontally, isChecked: false) {
            NSApp.delegateTyped.appearancePreferences.setShowTabsInSidebar(false, source: .tabMenu)
        })
        items.append(.separator())
        items += closeItems(for: index, action: action)
        items += suspensionDebugItems(for: viewModel, at: index, action: action)
        items += crashDebugItems(for: viewModel)
        let menu = NSMenu()
        menu.autoenablesItems = false
        menu.items = items
        menu.alignItemTextWithIconsRecursively()
        return menu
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

    private func tabItems(for viewModel: any TabBarViewModel, isPinned: Bool, action: TabAction) -> [NSMenuItem] {
        var items: [NSMenuItem] = [
            .sidebarButton(UserText.duplicateTab, image: DesignSystemImages.Glyphs.Size12.windowDuplicate, isEnabled: viewModel.tabContent.canBeDuplicated, action: action { [weak self] in self?.duplicateTab(at: $0) })
        ]
        if !tabCollectionViewModel.isBurner {
            items.append(.sidebarButton(isPinned ? UserText.unpinTab : UserText.pinTab,
                                        image: isPinned ? DesignSystemImages.Glyphs.Size12.pinRemove : DesignSystemImages.Glyphs.Size12.pin,
                                        isEnabled: isPinned || viewModel.tabContent.canBePinned,
                                        action: action { [weak self] in self?.togglePinning(at: $0) }))
        }
        if let tab = (viewModel as? TabViewModel)?.tab {
            let isMuted = tab.audioState.isMuted
            items.append(.sidebarButton(isMuted ? UserText.unmuteTab : UserText.muteTab,
                                        image: isMuted ? DesignSystemImages.Glyphs.Size12.audio : DesignSystemImages.Glyphs.Size12.audioMute) { [weak tab] in
                tab?.muteUnmuteTab()
            })
        }
        return items
    }

    private func pageItems(for viewModel: any TabBarViewModel) -> [NSMenuItem] {
        var items: [NSMenuItem] = []
        let url = viewModel.tabContent.userEditableUrl
        if let url, url.canFireproof, fireproofDomains.isFireproof(fireproofDomain: url.host ?? "") {
            items.append(.sidebarButton(UserText.removeFireproofing, image: DesignSystemImages.Glyphs.Size12.fireproof) { [weak self] in self?.removeFireproofing(url: url) })
        } else {
            items.append(.sidebarButton(UserText.fireproofSite, image: DesignSystemImages.Glyphs.Size12.fireproof, isEnabled: url?.canFireproof == true) { [weak self] in
                if let url { self?.fireproof(url: url) }
            })
        }
        if let url, bookmarkManager.isUrlBookmarked(url: url) {
            items.append(.sidebarButton(UserText.deleteBookmark) { [weak self] in self?.deleteBookmark(with: url) })
        } else {
            items.append(.sidebarButton(UserText.bookmarkThisPage, image: DesignSystemImages.Glyphs.Size12.bookmarkAdd, isEnabled: viewModel.tabContent.canBeBookmarked) { [weak self, viewModel] in
                self?.addBookmark(for: viewModel)
            })
        }
        return items
    }

    private func closeItems(for index: TabIndex, action: @escaping TabAction) -> [NSMenuItem] {
        var items: [NSMenuItem] = [
            .sidebarButton(UserText.closeTab, image: DesignSystemImages.Glyphs.Size12.close, action: action { [weak self] in self?.closeTabFromSidebar(at: $0) })
        ]
        guard case .unpinned(let position) = index else { return items }
        let count = tabCollectionViewModel.tabCollection.tabs.count
        let unpinned: (@escaping (Int) -> Void) -> () -> Void = { body in
            action { if case .unpinned(let position) = $0 { body(position) } }
        }
        let closeOther = NSMenu()
        closeOther.autoenablesItems = false
        closeOther.items = [
            .sidebarButton(UserText.closeTabsAbove, isEnabled: position > 0, action: unpinned { [weak self] in
                self?.tabCollectionViewModel.removeTabs(before: $0)
            }),
            .sidebarButton(UserText.closeTabsBelow, isEnabled: position + 1 < count, action: unpinned { [weak self] in
                self?.tabCollectionViewModel.removeTabs(after: $0)
            }),
            .sidebarButton(UserText.closeAllOtherTabs, isEnabled: count > 1, action: unpinned { [weak self] in
                self?.tabCollectionViewModel.removeAllTabs(except: $0)
            })
        ]
        let closeOtherItem = NSMenuItem(title: UserText.closeOtherTabs, action: nil, keyEquivalent: "")
        closeOtherItem.submenu = closeOther
        items.append(closeOtherItem)
        if !tabCollectionViewModel.isBurner {
            items.append(.sidebarButton(UserText.moveTabToNewWindow, isEnabled: tabCollectionViewModel.allTabsCount > 1, action: unpinned { [weak self] in
                self?.moveToNewWindow(unpinnedIndex: $0, burner: false)
            }))
        }
        return items
    }

    /// Internal-only, so untranslated, as on the tab bar.
    private func suspensionDebugItems(for viewModel: any TabBarViewModel, at index: TabIndex, action: TabAction) -> [NSMenuItem] {
        guard featureFlagger.isFeatureOn(.tabSuspension), featureFlagger.isFeatureOn(.tabSuspensionDebugging) else { return [] }
        let isSuspended = viewModel.isSuspended
        let status = NSMenuItem(title: "isSuspended: \(isSuspended)", action: nil, keyEquivalent: "")
        status.isEnabled = false
        var items: [NSMenuItem] = [.separator(), status]
        guard !tabCollectionViewModel.isBurner, case .url = viewModel.tabContent else { return items }
        let canToggle = isSuspended || viewModel.canBeSuspended
        items.append(.sidebarButton(isSuspended ? "Resume Tab" : "Suspend Tab",
                                    isEnabled: index != tabCollectionViewModel.selectionIndex && canToggle,
                                    action: action { [weak self] index in
            guard let self else { return }
            if tabCollectionViewModel.tabBarViewModel(at: index) is UnloadedTabViewModel {
                tabCollectionViewModel.resumeTab(at: index)
            } else {
                tabCollectionViewModel.suspendTab(at: index)
            }
        }))
        return items
    }

    private func crashDebugItems(for viewModel: any TabBarViewModel) -> [NSMenuItem] {
        guard viewModel.canKillWebContentProcess, let tab = (viewModel as? TabViewModel)?.tab else { return [] }
        return [
            .separator(),
            .sidebarButton(Tab.crashTabMenuOptionTitle) { [weak tab] in tab?.killWebContentProcess() },
            .sidebarButton(Tab.crashTabMenuOptionTitleMultipleTimes) { [weak tab] in tab?.killWebContentProcessMultipleTimes() }
        ]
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

private extension NSMenuItem {
    static func sidebarButton(_ title: String, image: NSImage? = nil, isEnabled: Bool = true, action: @escaping () -> Void) -> NSMenuItem {
        let item = BlockMenuItem(title: title, isChecked: false, block: action)
        if let image {
            item.withImage(image, visibleOnMacOS27: true)
        }
        item.isEnabled = isEnabled
        return item
    }
}
