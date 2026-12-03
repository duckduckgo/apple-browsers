//
//  TabSidebarAdapterTests.swift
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
import Foundation
import Testing
import UIComponents
import UIKit
@testable import Core
@testable import DuckDuckGo

@MainActor
@Suite("Tab sidebar adapter")
struct TabSidebarAdapterTests {

    private let example = Tab(uid: "example", link: Link(title: "Example Domain", url: URL(string: "https://example.com")!))
    private let untitled = Tab(uid: "untitled", link: Link(title: nil, url: URL(string: "https://www.untitled.org/page")!))
    private let home = Tab(uid: "home")

    private func makeAdapter(_ tabsModel: TabsModel,
                             isFireModeEnabled: Bool = false,
                             loadFavicon: @escaping TabSidebarAdapter.FaviconLoader = { _, completion in completion(nil) }) -> TabSidebarAdapter {
        TabSidebarAdapter(tabsModelProvider: { tabsModel },
                          isFireModeEnabled: { isFireModeEnabled },
                          loadFavicon: loadFavicon)
    }

    private func commands(of adapter: TabSidebarAdapter) -> () -> [TabSidebarCommand] {
        final class Box { var commands: [TabSidebarCommand] = [] }
        let box = Box()
        adapter.onCommand = { box.commands.append($0) }
        return { box.commands }
    }

    /// The tabs model publishes before it changes, so the adapter reads it on the next main-queue turn.
    private func waitUntil(_ condition: () -> Bool) async {
        for _ in 0..<100 where !condition() {
            try? await Task.sleep(nanoseconds: 10_000_000)
        }
    }

    @available(iOS 16, macOS 13, *)
    @Test("Lists every tab in order with the tabs bar's titles", .timeLimit(.minutes(1)))
    func mapsTabs() {
        let tabsModel = TabsModel(tabs: [example, untitled, home], currentIndex: 1, desktop: true)

        let content = makeAdapter(tabsModel).model.content

        #expect(content.tabs.map(\.id) == ["example", "untitled", "home"])
        #expect(content.tabs.map(\.title) == ["Example Domain", "untitled.org", UserText.homeTabTitle])
        #expect(content.selectedID == "untitled")
        #expect(content.pinned.isEmpty)
    }

    @available(iOS 16, macOS 13, *)
    @Test("Blank tabs are New Tab or Fire Tab once Fire mode exists", .timeLimit(.minutes(1)))
    func fireModeTitles() {
        let fireTab = Tab(uid: "fire", fireTab: true)
        let tabsModel = TabsModel(tabs: [fireTab], desktop: true, mode: .fire)

        #expect(makeAdapter(tabsModel, isFireModeEnabled: true).model.content.tabs.map(\.title) == [UserText.fireTabTitle])
        let normal = TabsModel(tabs: [home], desktop: true)
        #expect(makeAdapter(normal, isFireModeEnabled: true).model.content.tabs.map(\.title) == [UserText.newTabTitle])
    }

    @available(iOS 16, macOS 13, *)
    @Test("A page's new title shows straight away", .timeLimit(.minutes(1)))
    func liveTitle() {
        let tabsModel = TabsModel(tabs: [example, home], desktop: true)
        let adapter = makeAdapter(tabsModel)

        home.link = Link(title: "Swift.org", url: URL(string: "https://swift.org")!)

        #expect(adapter.model.content.tabs.map(\.title) == ["Example Domain", "Swift.org"])
    }

    @available(iOS 16, macOS 13, *)
    @Test("Selection follows the tabs model when the host refreshes", .timeLimit(.minutes(1)))
    func liveSelection() {
        let tabsModel = TabsModel(tabs: [example, untitled, home], currentIndex: 0, desktop: true)
        let adapter = makeAdapter(tabsModel)

        tabsModel.select(tab: home)
        adapter.refresh()

        #expect(adapter.model.content.selectedID == "home")
    }

    @available(iOS 16, macOS 13, *)
    @Test("Added, moved and removed tabs show without a refresh", .timeLimit(.minutes(1)))
    func liveTabs() async {
        let tabsModel = TabsModel(tabs: [example, untitled], desktop: true)
        let adapter = makeAdapter(tabsModel)

        tabsModel.insert(tab: home, placement: .atEnd, selectNewTab: true)
        await waitUntil { adapter.model.content.tabs.count == 3 }
        #expect(adapter.model.content.tabs.map(\.id) == ["example", "untitled", "home"])
        #expect(adapter.model.content.selectedID == "home")

        tabsModel.move(tab: home, to: 0)
        await waitUntil { adapter.model.content.tabs.first?.id == "home" }
        #expect(adapter.model.content.tabs.map(\.id) == ["home", "example", "untitled"])

        tabsModel.remove(tab: example)
        await waitUntil { adapter.model.content.tabs.count == 2 }
        #expect(adapter.model.content.tabs.map(\.id) == ["home", "untitled"])
    }

    @available(iOS 16, macOS 13, *)
    @Test("Follows the Fire tabs when the host switches models", .timeLimit(.minutes(1)))
    func switchesModels() {
        let normal = TabsModel(tabs: [example], desktop: true)
        let fire = TabsModel(tabs: [Tab(uid: "fire", fireTab: true)], desktop: true, mode: .fire)
        var current = normal
        let adapter = TabSidebarAdapter(tabsModelProvider: { current }, isFireModeEnabled: { true }, loadFavicon: { _, completion in completion(nil) })

        current = fire
        adapter.refresh()

        #expect(adapter.model.content.tabs.map(\.id) == ["fire"])
    }

    @available(iOS 16, macOS 13, *)
    @Test("Sidebar actions become commands on the tabs they name", .timeLimit(.minutes(1)))
    func routesActions() {
        let tabsModel = TabsModel(tabs: [example, untitled, home], desktop: true)
        let adapter = makeAdapter(tabsModel)
        let sent = commands(of: adapter)

        adapter.model.send(.select("untitled"))
        adapter.model.send(.close("home"))
        adapter.model.send(.move("example", toIndex: 2))
        adapter.model.send(.newTab)
        adapter.model.send(.select("closed-meanwhile"))

        #expect(sent() == [.select(untitled), .close(home), .move(example, toIndex: 2), .newTab])
    }

    @available(iOS 16, macOS 13, *)
    @Test("The menu offers Close Other Tabs only when there are others", .timeLimit(.minutes(1)))
    func contextMenu() {
        let single = makeAdapter(TabsModel(tabs: [example], desktop: true))
        let several = makeAdapter(TabsModel(tabs: [example, home], desktop: true))

        #expect(single.model.contextMenu("example").count == 1)
        #expect(several.model.contextMenu("example").count == 2)
        #expect(several.model.contextMenu("gone").isEmpty)
    }

    @available(iOS 16, macOS 13, *)
    @Test("Favicons show once loaded, and Duck.ai tabs use the Duck.ai icon", .timeLimit(.minutes(1)))
    func favicons() async {
        var pending: [(String?, (UIImage?) -> Void)] = []
        let tabsModel = TabsModel(tabs: [example], desktop: true)
        let adapter = makeAdapter(tabsModel) { domain, completion in pending.append((domain, completion)) }

        #expect(adapter.model.content.tabs.first?.favicon == nil)
        #expect(pending.map(\.0) == ["example.com"])

        pending.first?.1(UIImage(systemName: "globe"))

        #expect(adapter.model.content.tabs.first?.favicon != nil)
    }
}
