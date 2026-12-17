//
//  TabDragAndDropManager.swift
//
//  Copyright © 2021 DuckDuckGo. All rights reserved.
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

/// Responsible for handling drag and drop of tabs between windows
@MainActor
final class TabDragAndDropManager {

    struct Unit {
        weak var tabCollectionViewModel: TabCollectionViewModel?
        var index: TabIndex
    }

    private(set) var sourceUnit: Unit?
    private(set) var destinationUnit: Unit?

    func setSource(tabCollectionViewModel: TabCollectionViewModel, index: TabIndex) {
        sourceUnit = .init(tabCollectionViewModel: tabCollectionViewModel, index: index)
    }

    func setDestination(tabCollectionViewModel: TabCollectionViewModel, index: TabIndex) {
        // ignore dragged objects from other apps
        guard sourceUnit != nil else { return }
        destinationUnit = .init(tabCollectionViewModel: tabCollectionViewModel, index: index)
    }

    func clearDestination() {
        destinationUnit = nil
    }

    @discardableResult
    func performDragAndDropIfNeeded() -> Bool {
        // PROTOTYPE: within one window, a drop moves a tab between the sidebar and the tab bar; it stays pinned or not.
        if let viewModel = sourceUnit?.tabCollectionViewModel, let source = sourceUnit,
           destinationUnit == nil || destinationUnit?.tabCollectionViewModel === viewModel,
           let id = viewModel.tabID(at: source.index) {
            if let drop = sidebarDrop {
                viewModel.moveTabToSidebar(id, before: drop.before, after: drop.after)
                liftedFromSidebar = nil
                return true
            }
            if liftedFromSidebar == id {
                // The tab bar took it in on hover and moved it under the pointer; it stays where it was dropped.
                liftedFromSidebar = nil
                viewModel.select(at: source.index)
                return true
            }
        }

        if let sourceUnit = sourceUnit,
           sourceUnit.index.isPinnedTab == false,
           let destinationUnit = destinationUnit,
           sourceUnit.tabCollectionViewModel !== destinationUnit.tabCollectionViewModel,
           sourceUnit.tabCollectionViewModel?.isBurner == destinationUnit.tabCollectionViewModel?.isBurner {

            performDragAndDrop(from: sourceUnit, to: destinationUnit)
            return true
        }

        return false
    }

    private func performDragAndDrop(from sourceUnit: Unit, to destinationUnit: Unit) {
        guard let sourceTabCollectionViewModel = sourceUnit.tabCollectionViewModel,
              let destinationTabCollectionViewModel = destinationUnit.tabCollectionViewModel
        else {
            assertionFailure("TabDragAndDropManager: Missing data to perform drag and drop")
            return
        }

        // Move Tab is limited From(Unpinned) > To(Unpinned)
        // When the Drop destination is the Pinned collection, we'll instead place it at `Location = 0` in the Unpinned collection
        let requestedIndex = destinationUnit.index.isPinnedTab ? 0 : destinationUnit.index.item
        let targetIndex = min(requestedIndex, destinationTabCollectionViewModel.tabCollection.tabs.count)

        sourceTabCollectionViewModel.moveTab(at: sourceUnit.index.item, to: destinationTabCollectionViewModel, at: targetIndex)
    }

    /// PROTOTYPE: where in the sidebar a dragged tab lands: before one of its tabs, or after the last.
    var sidebarDrop: (before: TabIdentifier?, after: TabIdentifier?)?
    /// PROTOTYPE: a sidebar tab the tab bar took in while it was dragged over it; it goes back if the drag ends elsewhere.
    var liftedFromSidebar: TabIdentifier?

    func clear() {
        if let id = liftedFromSidebar {
            sourceUnit?.tabCollectionViewModel?.sidebarTabIDs.insert(id)
        }
        liftedFromSidebar = nil
        sidebarDrop = nil
        sourceUnit = nil
        destinationUnit = nil
    }

}

extension TabCollectionViewModel {

    func tabID(at index: TabIndex) -> TabIdentifier? {
        let tabs = index.isPinnedTab ? pinnedTabsCollection?.tabs : tabCollection.tabs
        guard let tabs, tabs.indices.contains(index.item) else { return nil }
        return tabs[index.item].uuid
    }

    /// PROTOTYPE: shows tab `id` in the sidebar, before `before` or after `after` there, and selects it.
    func moveTabToSidebar(_ id: TabIdentifier, before: TabIdentifier?, after: TabIdentifier?) {
        if let from = indexInAllTabs(where: { $0.uuid == id }), let anchorID = before ?? after, anchorID != id,
           let anchor = indexInAllTabs(where: { $0.uuid == anchorID }), anchor.isInSameSection(as: from) {
            var to = anchor.item
            if before != nil, from.item < to { to -= 1 }
            if before == nil, from.item > to { to += 1 }
            let target: TabIndex = from.isPinnedTab ? .pinned(to) : .unpinned(to)
            if target != from {
                moveTab(at: from, to: target)
            }
        }
        sidebarTabIDs.insert(id)
        if let index = indexInAllTabs(where: { $0.uuid == id }) {
            select(at: index)
        }
    }
}
