//
//  TabDragAndDropManagerTests.swift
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

import XCTest
@testable import DuckDuckGo_Privacy_Browser

final class TabDragAndDropManagerTests: XCTestCase {

    @MainActor
    func testWhenDroppingOntoPinnedSectionOfWindowWithoutUnpinnedTabs_ThenTabIsInsertedAtFirstUnpinnedPosition() {
        let source = TabCollectionViewModel(tabCollection: TabCollection(), pinnedTabsManagerProvider: PinnedTabsManagerProvidingMock())
        source.appendNewTab(with: .url(.duckDuckGo, source: .link))
        let draggedTab = source.tabCollection.tabs[1]

        let destination = TabCollectionViewModel(tabCollection: TabCollection(), pinnedTabsManagerProvider: PinnedTabsManagerProvidingMock())
        destination.appendPinnedTab()
        destination.remove(at: .unpinned(0))
        XCTAssertTrue(destination.tabCollection.tabs.isEmpty)

        let manager = TabDragAndDropManager()
        manager.setSource(tabCollectionViewModel: source, index: .unpinned(1))
        manager.setDestination(tabCollectionViewModel: destination, index: .pinned(1))

        XCTAssertTrue(manager.performDragAndDropIfNeeded())

        XCTAssertEqual(source.tabCollection.tabs.count, 1)
        XCTAssertEqual(destination.pinnedTabsCollection?.tabs.count, 1)
        XCTAssertEqual(destination.tabCollection.tabs.map(\.uuid), [draggedTab.uuid])
    }

    @MainActor
    func testWhenDroppingOntoPinnedSectionOfWindowWithUnpinnedTabs_ThenTabIsInsertedAtFirstUnpinnedPosition() {
        let source = TabCollectionViewModel(tabCollection: TabCollection(), pinnedTabsManagerProvider: PinnedTabsManagerProvidingMock())
        source.appendNewTab(with: .url(.duckDuckGo, source: .link))
        let draggedTab = source.tabCollection.tabs[1]

        let destination = TabCollectionViewModel(tabCollection: TabCollection(), pinnedTabsManagerProvider: PinnedTabsManagerProvidingMock())
        destination.appendPinnedTab()
        destination.appendNewTab(with: .url(.aboutDuckDuckGo, source: .link))
        let existingTabIDs = destination.tabCollection.tabs.map(\.uuid)

        let manager = TabDragAndDropManager()
        manager.setSource(tabCollectionViewModel: source, index: .unpinned(1))
        manager.setDestination(tabCollectionViewModel: destination, index: .pinned(1))

        XCTAssertTrue(manager.performDragAndDropIfNeeded())

        XCTAssertEqual(destination.pinnedTabsCollection?.tabs.count, 1)
        XCTAssertEqual(destination.tabCollection.tabs.map(\.uuid), [draggedTab.uuid] + existingTabIDs)
    }

    // MARK: - Grouped tabs

    @MainActor
    func testWhenGroupIsDroppedOnAnotherWindow_ThenTabsMoveTogetherInOrderAndDraggedTabIsSelected() {
        let source = makeViewModel(tabCount: 5)
        let destination = makeViewModel(tabCount: 2)
        let sourceIDs = source.tabCollection.tabs.map(\.uuid)
        let destinationIDs = destination.tabCollection.tabs.map(\.uuid)
        source.select(at: .unpinned(3))

        let manager = TabDragAndDropManager()
        manager.setSource(tabCollectionViewModel: source, index: .unpinned(3), groupedTabIDs: [sourceIDs[0], sourceIDs[2], sourceIDs[3]])
        manager.setDestination(tabCollectionViewModel: destination, index: .unpinned(1))

        XCTAssertTrue(manager.performDragAndDropIfNeeded())

        XCTAssertEqual(source.tabCollection.tabs.map(\.uuid), [sourceIDs[1], sourceIDs[4]])
        XCTAssertEqual(destination.tabCollection.tabs.map(\.uuid), [destinationIDs[0], sourceIDs[0], sourceIDs[2], sourceIDs[3], destinationIDs[1]])
        XCTAssertEqual(destination.selectionIndex, .unpinned(3))
    }

    @MainActor
    func testWhenGroupIsDroppedInItsOwnWindow_ThenTabsAreGatheredAroundDraggedTabInOrder() {
        let viewModel = makeViewModel(tabCount: 5)
        let ids = viewModel.tabCollection.tabs.map(\.uuid)
        viewModel.select(at: .unpinned(2))
        // The drag has already moved the grabbed tab from 2 to the end.
        viewModel.moveTab(at: .unpinned(2), to: .unpinned(4))

        let manager = TabDragAndDropManager()
        manager.setSource(tabCollectionViewModel: viewModel, index: .unpinned(4), groupedTabIDs: [ids[0], ids[2], ids[3]])
        manager.setDestination(tabCollectionViewModel: viewModel, index: .unpinned(5))
        manager.gatherGroupedTabsIfNeeded()

        XCTAssertEqual(viewModel.tabCollection.tabs.map(\.uuid), [ids[1], ids[4], ids[0], ids[2], ids[3]])
        XCTAssertEqual(viewModel.selectionIndex, .unpinned(3))
        XCTAssertFalse(manager.performDragAndDropIfNeeded())
    }

    @MainActor
    private func makeViewModel(tabCount: Int) -> TabCollectionViewModel {
        let viewModel = TabCollectionViewModel(tabCollection: TabCollection(), pinnedTabsManagerProvider: PinnedTabsManagerProvidingMock())
        while viewModel.tabCollection.tabs.count < tabCount {
            viewModel.appendNewTab(with: .url(.duckDuckGo, source: .link))
        }
        return viewModel
    }
}

private extension TabCollectionViewModel {

    func appendPinnedTab() {
        let tab = Tab(content: .url("https://duck.com".url!, source: .link), shouldLoadInBackground: false)
        pinnedTabsManager?.tabCollection.append(tab: tab)
    }
}
