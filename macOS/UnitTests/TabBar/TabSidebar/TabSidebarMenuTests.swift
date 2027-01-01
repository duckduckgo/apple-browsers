//
//  TabSidebarMenuTests.swift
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
import PrivacyConfig
import Testing

@testable import DuckDuckGo_Privacy_Browser

@MainActor
@Suite("Tab sidebar context menu")
struct TabSidebarMenuTests {

    private let featureFlagger = MockFeatureFlagger()

    private func makeMainViewController() -> MainViewController {
        let tabCollectionViewModel = TabCollectionViewModel(tabCollection: TabCollection(tabs: [Tab(content: .newtab)]),
                                                            windowControllersManager: WindowControllersManagerMock())
        let mainViewController = MainViewController(
            tabCollectionViewModel: tabCollectionViewModel,
            autofillPopoverPresenter: DefaultAutofillPopoverPresenter(pinningManager: MockPinningManager()),
            aiChatSessionStore: AIChatSessionStore(featureFlagger: featureFlagger),
            featureFlagger: featureFlagger
        )
        _ = mainViewController.view
        return mainViewController
    }

    @available(macOS 13, *)
    @Test("A tab's menu offers an unchecked Show Tabs Horizontally, so its items aren't indented for a check mark", .timeLimit(.minutes(1)))
    func tabMenuOffersShowTabsHorizontally() throws {
        let sut = makeMainViewController()

        let menu = try #require(sut.tabBarViewController.tabSidebarMenu(for: .unpinned(0)))

        let item = try #require(menu.items.first { $0.title == UserText.showTabsHorizontally })
        #expect(item.state == .off)
        #expect(!menu.items.contains { $0.title == UserText.showTabsVertically })
        #expect(!menu.items.contains { $0.state == .on })
    }
}
