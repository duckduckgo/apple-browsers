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
    func testWhenGroupWithUnloadedTabsIsDroppedOnAnotherWindow_ThenTheyStayUnloaded() {
        let source = makeViewModel(tabCount: 2)
        source.append(tabs: makeUnloadedTabs(count: 3), andSelect: false)
        let destination = makeViewModel(tabCount: 2)
        let sourceIDs = source.tabCollection.tabs.map(\.uuid)
        let destinationIDs = destination.tabCollection.tabs.map(\.uuid)
        source.select(at: .unpinned(1))
        destination.select(at: .unpinned(1))

        source.moveTabs(withIDs: [sourceIDs[1], sourceIDs[2], sourceIDs[4]], to: destination, at: 0)

        XCTAssertEqual(destination.tabCollection.tabs.map(\.uuid), [sourceIDs[1], sourceIDs[2], sourceIDs[4]] + destinationIDs)
        XCTAssertEqual(destination.tabCollection.tabs.map(\.isLoadedTab), [true, false, false, true, true])
        XCTAssertEqual(destination.selectionIndex, .unpinned(0))
        XCTAssertEqual(destination.selectedTabViewModel?.uuid, sourceIDs[1])
    }

    @MainActor
    func testWhenUnselectedTabsMoveBeforeTheSelectedTab_ThenItStaysSelected() {
        let source = makeViewModel(tabCount: 1)
        source.append(tabs: makeUnloadedTabs(count: 2), andSelect: false)
        source.select(at: .unpinned(0))
        let destination = makeViewModel(tabCount: 2)
        let selectedID = destination.selectedTabViewModel?.uuid

        source.moveTabs(withIDs: source.tabCollection.tabs.dropFirst().map(\.uuid), to: destination, at: 0)

        XCTAssertEqual(destination.selectionIndex, .unpinned(3))
        XCTAssertEqual(destination.selectedTabViewModel?.uuid, selectedID)
        XCTAssertEqual(destination.tabCollection.tabs.map(\.isLoadedTab), [false, false, true, true])
    }

    @MainActor
    func testWhenGroupIsAboutToLeave_ThenNearestTabOutsideItIsSelectedAndGroupStaysUnloaded() {
        let viewModel = makeViewModel(tabCount: 2)
        viewModel.append(tabs: makeUnloadedTabs(count: 2), andSelect: false)
        let ids = viewModel.tabCollection.tabs.map(\.uuid)
        viewModel.select(at: .unpinned(1))

        viewModel.selectNearestTab(notIn: [ids[1], ids[2]])

        XCTAssertEqual(viewModel.selectionIndex, .unpinned(3))
        XCTAssertFalse(viewModel.tabCollection.tabs[2].isLoadedTab)
    }

    @MainActor
    func testWhenSelectedTabsClose_ThenTheyLeaveTheSelectionAndItEndsWithASingleTab() {
        func reconcile(tabIDs: [String]) -> Set<String> {
            TabBarViewController.reconciledMultiSelection(["a", "b", "c"], tabIDs: tabIDs, activeTabID: "a", isFeatureOn: true)
        }
        XCTAssertEqual(reconcile(tabIDs: ["a", "b", "c", "d"]), ["a", "b", "c"])
        XCTAssertEqual(reconcile(tabIDs: ["a", "b", "d"]), ["a", "b"])
        XCTAssertEqual(reconcile(tabIDs: ["a", "d"]), [])
    }

    @MainActor
    func testWhenFeatureTurnsOffOrActiveTabLeavesTheSelection_ThenItEnds() {
        XCTAssertEqual(TabBarViewController.reconciledMultiSelection(["a", "b"], tabIDs: ["a", "b"], activeTabID: "a", isFeatureOn: false), [])
        XCTAssertEqual(TabBarViewController.reconciledMultiSelection(["a", "b"], tabIDs: ["a", "b", "c"], activeTabID: "c", isFeatureOn: true), [])
    }

    private func makeUnloadedTabs(count: Int) -> [AnyTab] {
        (0..<count).map { _ in .unloaded(UnloadedTab(content: .url(.duckDuckGo, source: .pendingStateRestoration))) }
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

private extension AnyTab {

    var isLoadedTab: Bool {
        if case .loaded = self { true } else { false }
    }
}

private extension TabCollectionViewModel {

    func appendPinnedTab() {
        let tab = Tab(content: .url("https://duck.com".url!, source: .link), shouldLoadInBackground: false)
        pinnedTabsManager?.tabCollection.append(tab: tab)
    }
}
