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
        /// Every tab dragged together, in tab order and including the one at `index`. Empty when dragging a single tab.
        var groupedTabIDs: [TabIdentifier] = []
    }

    private(set) var sourceUnit: Unit?
    private(set) var destinationUnit: Unit?

    func setSource(tabCollectionViewModel: TabCollectionViewModel, index: TabIndex, groupedTabIDs: [TabIdentifier] = []) {
        sourceUnit = .init(tabCollectionViewModel: tabCollectionViewModel, index: index, groupedTabIDs: groupedTabIDs)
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

    /// Only the grabbed tab follows the pointer within a window; the rest of its group joins it on drop.
    func gatherGroupedTabsIfNeeded() {
        guard let sourceUnit,
              !sourceUnit.groupedTabIDs.isEmpty,
              let tabCollectionViewModel = sourceUnit.tabCollectionViewModel,
              destinationUnit?.tabCollectionViewModel === tabCollectionViewModel else { return }

        tabCollectionViewModel.gatherTabs(withIDs: sourceUnit.groupedTabIDs, around: sourceUnit.index.item)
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

        guard sourceUnit.groupedTabIDs.isEmpty else {
            sourceTabCollectionViewModel.moveTabs(withIDs: sourceUnit.groupedTabIDs, to: destinationTabCollectionViewModel, at: targetIndex)
            return
        }
        sourceTabCollectionViewModel.moveTab(at: sourceUnit.index.item, to: destinationTabCollectionViewModel, at: targetIndex)
    }

    func clear() {
        sourceUnit = nil
        destinationUnit = nil
    }

}
