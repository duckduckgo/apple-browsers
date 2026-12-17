//
//  WebPlaceTabsModel.swift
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

/// The web tabs of a tabs model: the Duck.ai place lives in the model but is never shown as a tab.
final class WebPlaceTabsModel: TabsModelManaging {

    private static var models: [ObjectIdentifier: WebPlaceTabsModel] = [:]

    /// One shared wrapper per model, since some readers hold their model weakly.
    static func wrapping(_ base: TabsModelManaging) -> TabsModelManaging {
        if let wrapper = base as? WebPlaceTabsModel { return wrapper }
        let key = ObjectIdentifier(base)
        if let existing = models[key] { return existing }
        let wrapper = WebPlaceTabsModel(base: base)
        models[key] = wrapper
        return wrapper
    }

    let base: TabsModelManaging

    private init(base: TabsModelManaging) {
        self.base = base
    }

    var tabs: [Tab] { base.tabs.filter { !$0.isAITab } }
    var count: Int { tabs.count }
    var shouldCreateFireTabs: Bool { base.shouldCreateFireTabs }
    var allowsEmpty: Bool { base.allowsEmpty }
    var tabsPublisher: AnyPublisher<[Tab], Never> {
        base.tabsPublisher.map { $0.filter { !$0.isAITab } }.eraseToAnyPublisher()
    }

    var currentTab: Tab? {
        guard let current = base.currentTab, !current.isAITab else { return nil }
        return current
    }

    var currentIndex: Int? { currentTab.flatMap { indexOf(tab: $0) } }

    var nextTab: Tab? { neighbour(offset: 1, wraps: true) }
    var previousTab: Tab? { neighbour(offset: -1, wraps: true) }
    var tabBefore: Tab? { neighbour(offset: -1, wraps: false) }
    var hasUnread: Bool { tabs.contains { !$0.viewed } }

    var hasActiveTabs: Bool {
        let tabs = tabs
        return tabs.count > 1 || tabs.last?.link != nil
    }

    func select(tab: Tab) { base.select(tab: tab) }

    func get(tabAt index: Int?) -> Tab? {
        guard let index, tabs.indices.contains(index) else { return nil }
        return tabs[index]
    }

    func insert(tab: Tab, placement: TabsModel.TabPlacement, selectNewTab: Bool) {
        base.insert(tab: tab, placement: placement, selectNewTab: selectNewTab)
    }

    func move(tab: Tab, to destIndex: Int) {
        let tabs = tabs
        guard tabs.indices.contains(destIndex), let baseIndex = base.indexOf(tab: tabs[destIndex]) else { return }
        base.move(tab: tab, to: baseIndex)
    }

    func removeTabs(_ tabs: [Tab]) { base.removeTabs(tabs) }
    func remove(tab: Tab) { base.remove(tab: tab) }
    func clearAll() { base.removeTabs(tabs) }
    func tabExists(tab: Tab) -> Bool { tabs.contains { $0 === tab } }
    func tabExists(withHost host: String) -> Bool { tabs.contains { $0.link?.url.host == host } }

    private func neighbour(offset: Int, wraps: Bool) -> Tab? {
        let tabs = tabs
        guard !tabs.isEmpty, let currentIndex else { return nil }
        let index = currentIndex + offset
        if tabs.indices.contains(index) { return tabs[index] }
        guard wraps else { return nil }
        return tabs[(index + tabs.count) % tabs.count]
    }
}
