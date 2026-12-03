//
//  TabSidebarAdapter.swift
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

import Combine
import DesignResourcesKitIcons
import SwiftUI
import UIComponents

/// What the user asked the sidebar to do, resolved to the tabs it names.
enum TabSidebarCommand: Equatable {
    case select(Tab)
    case close(Tab)
    case closeOtherTabs(keeping: Tab)
    case move(Tab, toIndex: Int)
    case newTab
}

/// Keeps the sidebar's model in step with the current tabs model, and turns its actions into commands for the host.
/// The host owns the tabs: it applies each command, and the change comes back here through the tabs model.
@MainActor
final class TabSidebarAdapter {

    typealias FaviconLoader = (_ domain: String?, _ completion: @escaping (UIImage?) -> Void) -> Void

    let model = TabSidebarModel()
    var onCommand: (TabSidebarCommand) -> Void = { _ in }

    private let tabsModelProvider: () -> TabsModelManaging
    private let isFireModeEnabled: () -> Bool
    private let loadFavicon: FaviconLoader
    private weak var observedTabsModel: TabsModelManaging?
    private var tabsCancellable: AnyCancellable?
    /// The `Image` is kept with its source so unchanged favicons compare equal and don't redraw the list.
    private var favicons: [TabSidebarContentBuilder.FaviconSource: (uiImage: UIImage, image: Image)] = [:]
    private var pendingFavicons: Set<TabSidebarContentBuilder.FaviconSource> = []

    init(tabsModelProvider: @escaping () -> TabsModelManaging,
         isFireModeEnabled: @escaping () -> Bool,
         loadFavicon: @escaping FaviconLoader = TabSidebarAdapter.loadTabsFavicon) {
        self.tabsModelProvider = tabsModelProvider
        self.isFireModeEnabled = isFireModeEnabled
        self.loadFavicon = loadFavicon
        model.handler = { [weak self] in self?.handle($0) }
        model.contextMenu = { [weak self] in self?.contextMenu(for: $0) ?? [] }
        refresh()
    }

    /// Rebuilds the content from the current tabs model. Call after anything the tabs model doesn't publish: the
    /// selected tab, or a switch between normal and Fire tabs.
    func refresh() {
        let tabsModel = tabsModelProvider()
        if observedTabsModel !== tabsModel {
            observe(tabsModel)
        }
        let builder = TabSidebarContentBuilder(isFireModeEnabled: isFireModeEnabled()) { [weak self] in self?.favicon(for: $0) }
        let content = builder.content(tabs: tabsModel.tabs, currentIndex: tabsModel.currentIndex)
        tabsModel.tabs.forEach { $0.addObserver(self) }
        if model.content != content {
            model.content = content
        }
    }

    private func observe(_ tabsModel: TabsModelManaging) {
        observedTabsModel = tabsModel
        // `tabs` publishes before it changes, so read the model once the change has landed.
        tabsCancellable = tabsModel.tabsPublisher
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.refresh() }
    }

    private func tab(withID id: TabSidebarItem.ID) -> Tab? {
        tabsModelProvider().tabs.first { $0.uid == id }
    }

    private func handle(_ action: TabSidebarAction) {
        switch action {
        case .select(let id):
            tab(withID: id).map { onCommand(.select($0)) }
        case .close(let id):
            tab(withID: id).map { onCommand(.close($0)) }
        case .move(let id, let toIndex):
            tab(withID: id).map { onCommand(.move($0, toIndex: toIndex)) }
        case .newTab:
            onCommand(.newTab)
        case .toggleMute:
            // iOS doesn't report tab audio, so the sidebar never offers this.
            break
        }
    }

    /// The tabs bar's tab menu: Close Tab, and Close Other Tabs when there are others.
    private func contextMenu(for id: TabSidebarItem.ID) -> [TabSidebarMenuItem] {
        let tabs = tabsModelProvider().tabs
        guard let tab = tabs.first(where: { $0.uid == id }) else { return [] }
        var items: [TabSidebarMenuItem] = [
            .button(UserText.closeTabs(withCount: 1),
                    image: Image(uiImage: DesignSystemImages.Glyphs.Size16.closeOutline),
                    role: .destructive) { [weak self] in self?.onCommand(.close(tab)) }
        ]
        if tabs.count > 1 {
            items.append(.button(UserText.tabSwitcherCloseOtherTabs(withCount: 2),
                                 image: Image(uiImage: DesignSystemImages.Glyphs.Size16.tabCloseAlt),
                                 role: .destructive) { [weak self] in self?.onCommand(.closeOtherTabs(keeping: tab)) })
        }
        return items
    }

    private func favicon(for source: TabSidebarContentBuilder.FaviconSource) -> Image? {
        if let cached = favicons[source] {
            return cached.image
        }
        if case .duckAI = source {
            store(UIImage(resource: .duckAIDefault), for: source)
        } else {
            reloadFavicon(for: source)
        }
        return favicons[source]?.image
    }

    /// Stores the result straight away when the loader answers synchronously, and refreshes the sidebar when it answers later.
    private func reloadFavicon(for source: TabSidebarContentBuilder.FaviconSource) {
        guard case .domain(let domain) = source, pendingFavicons.insert(source).inserted else { return }
        var isLoadingInline = true
        loadFavicon(domain) { [weak self] image in
            guard let self else { return }
            self.pendingFavicons.remove(source)
            guard let image, image !== self.favicons[source]?.uiImage else { return }
            self.store(image, for: source)
            if !isLoadingInline {
                self.refresh()
            }
        }
        isLoadingInline = false
    }

    private func store(_ image: UIImage, for source: TabSidebarContentBuilder.FaviconSource) {
        favicons[source] = (image, Image(uiImage: image))
    }

    nonisolated static func loadTabsFavicon(domain: String?, completion: @escaping (UIImage?) -> Void) {
        MainActor.assumeIsolated {
            FaviconsHelper.loadFavicon(forDomain: domain, usingCache: .tabs, useFakeFavicon: true) { image, _ in
                completion(image)
            }
        }
    }
}

extension TabSidebarAdapter: TabObserver {

    nonisolated func didChange(tab: Tab) {
        MainActor.assumeIsolated {
            // A page's favicon can arrive after its title, on the same domain.
            reloadFavicon(for: TabSidebarContentBuilder.faviconSource(for: tab))
            refresh()
        }
    }
}
