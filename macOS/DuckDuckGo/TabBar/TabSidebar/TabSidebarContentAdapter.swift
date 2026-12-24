//
//  TabSidebarContentAdapter.swift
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
import FeatureFlags_macOS
import PrivacyConfig

/// Mirrors a window's `TabCollectionViewModel` into `TabSidebarContent` and applies the sidebar's actions back to it.
@MainActor
final class TabSidebarContentAdapter {

    private(set) var content = TabSidebarContent() {
        didSet {
            guard content != oldValue else { return }
            onContentChange(content)
        }
    }
    var onContentChange: (TabSidebarContent) -> Void = { _ in }
    /// A tab's menu, built when it opens.
    var contextMenu: (TabIdentifier) -> NSMenu? = { _ in nil }
    /// Shows or hides a tab's crash explanation, as the tab bar does from `TabCrashIndicatorModel.isShowingPopover`.
    var onCrashInfoChange: (TabIdentifier, _ isShown: Bool) -> Void = { _, _ in }
    var isBurner: Bool { tabCollectionViewModel.isBurner }
    /// PROTOTYPE: lists only the window's sidebar tabs (`sidebarTabIDs`); the tab bar shows the rest.
    var showsOnlySidebarTabs = false {
        didSet { rebuild() }
    }

    private let tabCollectionViewModel: TabCollectionViewModel
    private let closeTab: (TabIndex) -> Void
    private let moveToNewWindow: (_ unpinnedIndex: Int, _ droppingPoint: NSPoint) -> Void
    private let dragAndDropManager: TabDragAndDropManager
    private let schedule: (@escaping @MainActor () -> Void) -> Void
    private let instrumentation: TabSidebarInstrumentation

    private var collectionCancellables = Set<AnyCancellable>()
    private var pinnedTabsCancellable: AnyCancellable?
    /// Keyed by tab; holds the view model it observes, which loading or suspending a tab can replace.
    private var tabSubscriptions: [TabIdentifier: (viewModel: AnyObject, cancellables: [AnyCancellable])] = [:]
    /// Tabs that have painted since their load began, for the spinner's colour.
    private var renderedTabIDs = Set<TabIdentifier>()

    // Changes are coalesced into one update per main-queue turn.
    private var needsRebuild = false
    private var changedTabIDs = Set<TabIdentifier>()
    private var isUpdateScheduled = false
    private let featureFlagger: FeatureFlagger

    /// - Parameters:
    ///   - closeTab: Closes a tab the way the tab bar does, e.g. also closing its floating Duck.ai chat.
    ///   - schedule: Runs a coalesced update; tests pass a scheduler they drain by hand.
    init(tabCollectionViewModel: TabCollectionViewModel,
         closeTab: @escaping (TabIndex) -> Void,
         moveToNewWindow: @escaping (_ unpinnedIndex: Int, _ droppingPoint: NSPoint) -> Void = { _, _ in },
         dragAndDropManager: TabDragAndDropManager = NSApp.delegateTyped.tabDragAndDropManager,
         featureFlagger: FeatureFlagger = NSApp.delegateTyped.featureFlagger,
         schedule: @escaping (@escaping @MainActor () -> Void) -> Void = { work in DispatchQueue.main.async { MainActor.assumeMainThread(work) } },
         instrumentation: TabSidebarInstrumentation = DefaultTabSidebarInstrumentation()) {
        self.tabCollectionViewModel = tabCollectionViewModel
        self.closeTab = closeTab
        self.moveToNewWindow = moveToNewWindow
        self.dragAndDropManager = dragAndDropManager
        self.featureFlagger = featureFlagger
        self.schedule = schedule
        self.instrumentation = instrumentation

        rebuild()
        subscribeToTabCollection()
    }

    // MARK: - Actions

    func handle(_ action: TabSidebarAction) {
        switch action {
        case .select(let id):
            guard let index = tabIndex(of: id) else { return }
            tabCollectionViewModel.select(at: index)
        case .close(let id):
            guard let index = tabIndex(of: id) else { return }
            closeTab(index)
        case .move(let id, var toIndex):
            // PROTOTYPE: `toIndex` counts the sidebar's rows; the window's collection also holds the tab bar's tabs.
            if showsOnlySidebarTabs, let rows = [content.pinned, content.tabs].first(where: { $0.contains { $0.id == id } }),
               rows.indices.contains(toIndex), let target = tabIndex(of: rows[toIndex].id) {
                toIndex = target.item
            }
            // A press already selected a dragged tab; a VoiceOver move of another tab keeps the selection.
            let selectedID = tabCollectionViewModel.selectedTabViewModel?.tab.uuid
            defer {
                if let selectedID, selectedID != id, let index = tabIndex(of: selectedID), tabCollectionViewModel.selectionIndex != index {
                    tabCollectionViewModel.select(at: index)
                }
            }
            // `toIndex` counts within the tab's own section.
            switch tabIndex(of: id) {
            case .unpinned(let fromIndex):
                guard fromIndex != toIndex, tabCollectionViewModel.tabCollection.tabs.indices.contains(toIndex) else { return }
                tabCollectionViewModel.moveTab(at: .unpinned(fromIndex), to: .unpinned(toIndex))
                instrumentation.tabReordered(section: .tabs)
            case .pinned(let fromIndex):
                guard fromIndex != toIndex, tabCollectionViewModel.pinnedTabsCollection?.tabs.indices.contains(toIndex) == true else { return }
                tabCollectionViewModel.moveTab(at: .pinned(fromIndex), to: .pinned(toIndex))
                instrumentation.tabReordered(section: .pinned)
            case nil:
                return
            }
        case .newTab:
            if showsOnlySidebarTabs {
                // PROTOTYPE: New Tab opens where it was asked for, at the end of the sidebar's tabs.
                let tab = Tab(content: .newtab, burnerMode: tabCollectionViewModel.burnerMode)
                tabCollectionViewModel.sidebarTabIDs.insert(tab.uuid)
                tabCollectionViewModel.insert(tab, at: .unpinned(tabCollectionViewModel.tabCollection.tabs.count), selected: true)
            } else {
                tabCollectionViewModel.insertOrAppendNewTab()
            }
        case .toggleMute(let id):
            guard let index = tabIndex(of: id) else { return }
            tabCollectionViewModel.tabViewModel(at: index)?.tab.muteUnmuteTab()
        case .toggleCrashInfo(let id):
            viewModel(for: id)?.crashIndicatorModel.isShowingPopover.toggle()
        case .dismissCrashInfo(let id):
            viewModel(for: id)?.crashIndicatorModel.isShowingPopover = false
        case .beginDrag, .receiveTab, .endDrag, .openURL, .openText:
            handleDragAndDrop(action)
        }
    }

    /// The tab bar's paths: `TabDragAndDropManager` moves tabs between windows, and a tab dropped away opens in a new window.
    private func handleDragAndDrop(_ action: TabSidebarAction) {
        switch action {
        case .beginDrag(let id):
            guard let index = tabIndex(of: id) else { return }
            dragAndDropManager.setSource(tabCollectionViewModel: tabCollectionViewModel, index: index)
        case .receiveTab(let toIndex):
            if showsOnlySidebarTabs, dragAndDropManager.sourceUnit?.tabCollectionViewModel === tabCollectionViewModel {
                // PROTOTYPE: lands before the sidebar row at the gap, or after the last; pinned tabs among pinned ones.
                let rows = dragAndDropManager.sourceUnit?.index.isPinnedTab == true ? content.pinned : content.tabs
                dragAndDropManager.sidebarDrop = toIndex < rows.count ? (rows[toIndex].id, nil) : (nil, rows.last?.id)
            }
            dragAndDropManager.setDestination(tabCollectionViewModel: tabCollectionViewModel, index: .unpinned(toIndex))
        case .endDrag(let id, let isAccepted, let point):
            defer { dragAndDropManager.clear() }
            // Tabs don't leave a Fire window.
            guard !isBurner else { return }
            if isAccepted {
                dragAndDropManager.performDragAndDropIfNeeded()
            } else if let point, case .unpinned(let index) = tabIndex(of: id) {
                moveToNewWindow(index, point)
            }
        case .openURL(let url, let index):
            let index = min(max(index, 0), tabCollectionViewModel.tabCollection.tabs.count)
            tabCollectionViewModel.insert(Tab(content: .url(url, source: .appOpenUrl), burnerMode: tabCollectionViewModel.burnerMode),
                                          at: .unpinned(index),
                                          selected: true)
        case .openText(let text):
            guard let url = URL.makeURL(from: text) else { return }
            tabCollectionViewModel.insertOrAppendNewTab(.url(url, credential: nil, source: .appOpenUrl))
        default:
            break
        }
    }

    func tabIndex(of id: TabIdentifier) -> TabIndex? {
        tabCollectionViewModel.indexInAllTabs(where: { $0.uuid == id })
    }

    // MARK: - Content

    private func subscribeToTabCollection() {
        tabCollectionViewModel.tabCollection.$tabs
            .dropFirst()
            .sink { [weak self] _ in self?.setNeedsRebuild() }
            .store(in: &collectionCancellables)

        subscribeToPinnedTabs()
        // Switching between shared and per-window pinned tabs gives the window a new pinned collection.
        tabCollectionViewModel.pinnedTabsManagerProvider?.settingChangedPublisher
            .receive(on: DispatchQueue.main)
            .sink { [weak self] in
                self?.subscribeToPinnedTabs()
                self?.setNeedsRebuild()
            }
            .store(in: &collectionCancellables)

        tabCollectionViewModel.$selectionIndex
            .dropFirst()
            .sink { [weak self] _ in
                self?.setNeedsRebuild()
            }
            .store(in: &collectionCancellables)

        tabCollectionViewModel.$sidebarTabIDs
            .dropFirst()
            .sink { [weak self] _ in self?.setNeedsRebuild() }
            .store(in: &collectionCancellables)
    }

    private func subscribeToPinnedTabs() {
        pinnedTabsCancellable = tabCollectionViewModel.pinnedTabsCollection?.$tabs
            .dropFirst()
            .sink { [weak self] _ in self?.setNeedsRebuild() }
    }

    private func setNeedsRebuild() {
        needsRebuild = true
        scheduleUpdate()
    }

    private func setNeedsUpdate(_ id: TabIdentifier) {
        changedTabIDs.insert(id)
        scheduleUpdate()
    }

    private func scheduleUpdate() {
        guard !isUpdateScheduled else { return }
        isUpdateScheduled = true
        schedule { [weak self] in
            self?.applyPendingUpdates()
        }
    }

    private func applyPendingUpdates() {
        let (needsRebuild, changedTabIDs) = (self.needsRebuild, self.changedTabIDs)
        self.needsRebuild = false
        self.changedTabIDs.removeAll()
        isUpdateScheduled = false

        if needsRebuild {
            rebuild()
        } else if !changedTabIDs.isEmpty {
            updateItems(changedTabIDs)
        }
    }

    private func rebuild() {
        var pinned = pinnedViewModels()
        var unpinned = unpinnedViewModels()
        if showsOnlySidebarTabs {
            let ids = tabCollectionViewModel.sidebarTabIDs
            pinned = pinned.filter { ids.contains($0.uuid) }
            unpinned = unpinned.filter { ids.contains($0.uuid) }
        }
        resubscribe(to: pinned + unpinned)

        let content = TabSidebarContent(pinned: pinned.map(item),
                                        tabs: unpinned.map(item),
                                        selectedID: tabCollectionViewModel.selectedTabViewModel?.tab.uuid)
        self.content = content
    }

    private func updateItems(_ ids: Set<TabIdentifier>) {
        var content = self.content
        for id in ids {
            guard let viewModel = viewModel(for: id) else { continue }
            let updated = item(viewModel)
            if let index = content.pinned.firstIndex(where: { $0.id == id }) {
                content.pinned[index] = updated
            } else if let index = content.tabs.firstIndex(where: { $0.id == id }) {
                content.tabs[index] = updated
            }
        }
        self.content = content
    }

    private func pinnedViewModels() -> [any TabBarViewModel] {
        guard let count = tabCollectionViewModel.pinnedTabsCollection?.tabs.count else { return [] }
        return (0..<count).compactMap { tabCollectionViewModel.tabBarViewModel(at: .pinned($0)) }
    }

    private func unpinnedViewModels() -> [any TabBarViewModel] {
        tabCollectionViewModel.tabCollection.tabs.compactMap { tabCollectionViewModel.tabViewModels[$0.uuid] }
    }

    private func viewModel(for id: TabIdentifier) -> (any TabBarViewModel)? {
        tabIndex(of: id).flatMap { tabCollectionViewModel.tabBarViewModel(at: $0) }
    }

    private func resubscribe(to viewModels: [any TabBarViewModel]) {
        let current = Dictionary(viewModels.map { ($0.uuid, $0 as AnyObject) }, uniquingKeysWith: { first, _ in first })
        tabSubscriptions = tabSubscriptions.filter { current[$0.key] === $0.value.viewModel }
        renderedTabIDs.formIntersection(current.keys)
        for viewModel in viewModels where tabSubscriptions[viewModel.uuid] == nil {
            tabSubscriptions[viewModel.uuid] = (viewModel as AnyObject, subscribe(to: viewModel))
        }
    }

    private func subscribe(to viewModel: any TabBarViewModel) -> [AnyCancellable] {
        let id = viewModel.uuid
        let crash = viewModel.crashIndicatorModel
        let changes = Publishers.Merge5(viewModel.titleAndLoadingStatusPublisher.map { _ in () },
                                        viewModel.isLoadingPublisher.map { _ in () },
                                        viewModel.faviconPublisher.map { _ in () },
                                        viewModel.audioStatePublisher.map { _ in () },
                                        crash.$isShowingIndicator.dropFirst().map { _ in () })
            .sink { [weak self] in self?.setNeedsUpdate(id) }
        let crashInfo = crash.$isShowingPopover
            .dropFirst()
            .removeDuplicates()
            .sink { [weak self] isShown in self?.onCrashInfoChange(id, isShown) }
        // As the tab bar's spinner: green from the first paint until the next load starts.
        let loadStarts = viewModel.isLoadingPublisher
            .map(\.0)
            .removeDuplicates()
            .filter { $0 }
            .sink { [weak self] _ in
                guard self?.renderedTabIDs.remove(id) != nil else { return }
                self?.setNeedsUpdate(id)
            }
        let paints = viewModel.renderingProgressDidChangePublisher
            .sink { [weak self] in
                guard self?.renderedTabIDs.insert(id).inserted == true else { return }
                self?.setNeedsUpdate(id)
            }
        return [changes, crashInfo, loadStarts, paints]
    }

    /// The tab's preview, and whether it's selected, as the tab bar shows on hover.
    func previewable(for id: TabIdentifier) -> (previewable: Previewable, isSelected: Bool)? {
        guard let previewable = viewModel(for: id) as? Previewable else { return nil }
        let isSelected = (previewable as? TabViewModel).map { $0 === tabCollectionViewModel.selectedTabViewModel } ?? false
        return (previewable, isSelected)
    }

    func item(_ viewModel: any TabBarViewModel) -> TabSidebarItem {
        let audio: TabSidebarItem.AudioState? = switch viewModel.audioState {
        case .muted(isPlayingAudio: true): .muted
        case .unmuted(isPlayingAudio: true): .playing
        default: nil
        }
        return TabSidebarItem(id: viewModel.uuid,
                              title: viewModel.title,
                              url: viewModel.url,
                              favicon: viewModel.favicon,
                              // The tab bar's rule: a Fire window's home tab draws its template icon in the text colour.
                              tintsFavicon: isBurner && viewModel.title == UserText.burnerTabHomeTitle,
                              isLoading: Self.showsLoading(viewModel),
                              hasRendered: renderedTabIDs.contains(viewModel.uuid),
                              audio: audio,
                              showsCrashIndicator: viewModel.crashIndicatorModel.isShowingIndicator,
                              showsSuspended: viewModel.isSuspended && featureFlagger.isFeatureOn(.tabSuspensionDebugging))
    }

    /// Same rule as the tab bar's spinner: web pages only, and not once loading has failed.
    private static func showsLoading(_ viewModel: any TabBarViewModel) -> Bool {
        guard let tabViewModel = viewModel as? TabViewModel else { return false }
        return DefaultLoadingIndicatorPolicy().shouldShowLoadingIndicator(isLoading: tabViewModel.isLoading,
                                                                          url: tabViewModel.url,
                                                                          error: tabViewModel.tab.error)
    }
}
