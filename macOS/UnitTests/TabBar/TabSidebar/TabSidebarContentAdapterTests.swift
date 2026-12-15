//
//  TabSidebarContentAdapterTests.swift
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

import FeatureFlags_macOS
import Foundation
import PrivacyConfig
import Testing

@testable import DuckDuckGo_Privacy_Browser

@MainActor
@Suite("Tab sidebar content adapter")
final class TabSidebarContentAdapterTests {

    private let tabCollectionViewModel: TabCollectionViewModel
    private var closedIndexes: [TabIndex] = []
    private var adapter: TabSidebarContentAdapter!

    private let first = Tab(content: .url(URL(string: "https://example.com/1")!, source: .link))
    private let second = Tab(content: .url(URL(string: "https://example.com/2")!, source: .link))
    private let third = Tab(content: .url(URL(string: "https://example.com/3")!, source: .link))
    private let pinned = Tab(content: .url(URL(string: "https://duck.com")!, source: .link))

    init() {
        tabCollectionViewModel = TabCollectionViewModel(tabCollection: TabCollection(tabs: [first, second, third]),
                                                        pinnedTabsManagerProvider: PinnedTabsManagerProvidingMock())
        tabCollectionViewModel.pinnedTabsManager?.tabCollection.append(tab: pinned)
        tabCollectionViewModel.select(at: .unpinned(1))
        adapter = TabSidebarContentAdapter(tabCollectionViewModel: tabCollectionViewModel) { [unowned self] index in
            closedIndexes.append(index)
        }
    }

    private var content: TabSidebarContent { adapter.content }

    /// Content updates are coalesced onto the main queue, so wait for them.
    private func waitUntil(_ condition: () -> Bool) async {
        for _ in 0..<200 where !condition() {
            try? await Task.sleep(nanoseconds: 10_000_000)
        }
    }

    // MARK: - Content

    @available(macOS 13, *)
    @Test("Pinned tabs go to the grid and the rest to the list, in order", .timeLimit(.minutes(1)))
    func mapsPinnedAndUnpinned() {
        #expect(content.pinned.map(\.id) == [pinned.uuid])
        #expect(content.tabs.map(\.id) == [first.uuid, second.uuid, third.uuid])
    }

    @available(macOS 13, *)
    @Test("Selection follows the window's selected tab, pinned ones included", .timeLimit(.minutes(1)))
    func selection() async {
        #expect(content.selectedID == second.uuid)

        tabCollectionViewModel.select(at: .pinned(0))
        await waitUntil { content.selectedID == pinned.uuid }
        #expect(content.selectedID == pinned.uuid)
    }

    @available(macOS 13, *)
    @Test("Rows carry their tab's URL, for the letter placeholder", .timeLimit(.minutes(1)))
    func carriesURL() {
        #expect(content.tabs.map(\.url) == [URL(string: "https://example.com/1"), URL(string: "https://example.com/2"), URL(string: "https://example.com/3")])
    }

    @available(macOS 13, *)
    @Test("A tab's first paint turns its row's spinner green", .timeLimit(.minutes(1)))
    func firstPaintMarksRendered() async {
        #expect(content.tabs.first?.hasRendered == false)
        first.webViewRenderingProgressDidChangePublisher.send()
        await waitUntil { content.tabs.first?.hasRendered == true }
        #expect(content.tabs.first?.hasRendered == true)
        #expect(content.tabs.dropFirst().allSatisfy { !$0.hasRendered })
    }

    @available(macOS 13, *)
    @Test("Only a Fire window's home tab tints its favicon, as on the tab bar", .timeLimit(.minutes(1)))
    func fireHomeTintsFavicon() {
        let fire = BurnerMode(isBurner: true)
        let fireWindow = TabCollectionViewModel(tabCollection: TabCollection(tabs: [Tab(content: .newtab, burnerMode: fire),
                                                                                  Tab(content: .url(URL(string: "https://example.com")!, source: .link), burnerMode: fire)]),
                                                pinnedTabsManagerProvider: PinnedTabsManagerProvidingMock(),
                                                burnerMode: fire)
        let fireAdapter = TabSidebarContentAdapter(tabCollectionViewModel: fireWindow) { _ in }
        #expect(fireAdapter.content.tabs.map(\.tintsFavicon) == [true, false])
        #expect(content.tabs.allSatisfy { !$0.tintsFavicon })
    }

    @available(macOS 13, *)
    @Test("A suspended tab shows faded only while suspension debugging is on, as on the tab bar", .timeLimit(.minutes(1)), arguments: [true, false])
    func suspendedTabFadesWhileDebugging(isDebugging: Bool) async {
        let featureFlagger = MockFeatureFlagger()
        featureFlagger.enabledFeatureFlags = isDebugging ? [.tabSuspension, .tabSuspensionDebugging] : [.tabSuspension]
        let suspending = TabSidebarContentAdapter(tabCollectionViewModel: tabCollectionViewModel, closeTab: { _ in }, featureFlagger: featureFlagger)
        _ = tabCollectionViewModel.replaceTab(at: .unpinned(0), with: .unloaded(first.makeSuspendedTab()))
        await waitUntil { suspending.content.tabs.first?.showsSuspended == isDebugging }
        #expect(suspending.content.tabs.map(\.showsSuspended) == [isDebugging, false, false])
    }

    @available(macOS 13, *)
    @Test("A page title change shows up in its row", .timeLimit(.minutes(1)))
    func liveTitle() async {
        first.title = "Updated title"
        await waitUntil { content.tabs.first?.title == "Updated title" }
        #expect(content.tabs.first?.title == "Updated title")
    }

    @available(macOS 13, *)
    @Test("Opening and closing tabs elsewhere updates the list", .timeLimit(.minutes(1)))
    func collectionChanges() async {
        let fourth = Tab(content: .newtab)
        tabCollectionViewModel.append(tab: fourth, selected: true)
        await waitUntil { content.tabs.count == 4 }
        #expect(content.tabs.map(\.id) == [first.uuid, second.uuid, third.uuid, fourth.uuid])
        #expect(content.selectedID == fourth.uuid)

        tabCollectionViewModel.remove(at: .unpinned(0))
        await waitUntil { content.tabs.count == 3 }
        #expect(content.tabs.map(\.id) == [second.uuid, third.uuid, fourth.uuid])
    }

    // MARK: - Actions

    @available(macOS 13, *)
    @Test("Selecting a row selects its tab", .timeLimit(.minutes(1)))
    func selectRoutes() {
        adapter.handle(.select(third.uuid))
        #expect(tabCollectionViewModel.selectionIndex == .unpinned(2))

        adapter.handle(.select(pinned.uuid))
        #expect(tabCollectionViewModel.selectionIndex == .pinned(0))
    }

    @available(macOS 13, *)
    @Test("Closing a row closes that tab through the window", .timeLimit(.minutes(1)))
    func closeRoutes() {
        adapter.handle(.close(third.uuid))
        adapter.handle(.close(pinned.uuid))
        #expect(closedIndexes == [.unpinned(2), .pinned(0)])
    }

    @available(macOS 13, *)
    @Test("Moving a row moves its tab to that index", .timeLimit(.minutes(1)))
    func moveRoutes() async {
        adapter.handle(.move(first.uuid, toIndex: 2))
        #expect(tabCollectionViewModel.tabCollection.tabs.map(\.uuid) == [second.uuid, third.uuid, first.uuid])

        await waitUntil { content.tabs.last?.id == first.uuid }
        #expect(content.tabs.map(\.id) == [second.uuid, third.uuid, first.uuid])
    }

    @available(macOS 13, *)
    @Test("Moving a tab that isn't selected keeps the selected tab selected", .timeLimit(.minutes(1)))
    func moveKeepsSelection() {
        adapter.handle(.move(first.uuid, toIndex: 2))
        #expect(tabCollectionViewModel.selectedTabViewModel?.tab.uuid == second.uuid)

        adapter.handle(.move(second.uuid, toIndex: 2))
        #expect(tabCollectionViewModel.selectedTabViewModel?.tab.uuid == second.uuid)
    }

    @available(macOS 13, *)
    @Test("Moves to an index outside the list are ignored", .timeLimit(.minutes(1)))
    func invalidMoveIgnored() {
        adapter.handle(.move(first.uuid, toIndex: 3))
        adapter.handle(.move(pinned.uuid, toIndex: 0))
        #expect(tabCollectionViewModel.tabCollection.tabs.map(\.uuid) == [first.uuid, second.uuid, third.uuid])
    }

    @available(macOS 13, *)
    @Test("New tab opens and selects a tab", .timeLimit(.minutes(1)))
    func newTabRoutes() {
        adapter.handle(.newTab)
        #expect(tabCollectionViewModel.tabCollection.tabs.count == 4)
        #expect(tabCollectionViewModel.selectedTabViewModel?.tab.content == .newtab)
    }

    @available(macOS 13, *)
    @Test("A dropped link opens in a new tab at the drop position", .timeLimit(.minutes(1)))
    func droppedLinkOpensAtIndex() throws {
        let url = try #require(URL(string: "https://example.com/dropped"))
        adapter.handle(.openURL(url, atIndex: 1))
        #expect(tabCollectionViewModel.tabCollection.tabs.count == 4)
        #expect(tabCollectionViewModel.tabCollection.tabs[1].content.urlForWebView == url)
        #expect(tabCollectionViewModel.selectionIndex == .unpinned(1))
    }

    @available(macOS 13, *)
    @Test("Clicking the crash indicator toggles its explanation, as on the tab bar", .timeLimit(.minutes(1)))
    func crashInfoToggles() {
        var shown: [Bool] = []
        adapter.onCrashInfoChange = { id, isShown in
            if id == self.first.uuid { shown.append(isShown) }
        }
        adapter.handle(.toggleCrashInfo(first.uuid))
        #expect(first.crashIndicatorModel.isShowingPopover)
        adapter.handle(.dismissCrashInfo(first.uuid))
        #expect(!first.crashIndicatorModel.isShowingPopover)
        #expect(shown == [true, false])
    }
}
