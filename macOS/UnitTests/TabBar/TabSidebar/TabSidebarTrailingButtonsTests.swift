//
//  TabSidebarTrailingButtonsTests.swift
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
import FeatureFlags_macOS
import PrivacyConfig
import Testing

@testable import DuckDuckGo_Privacy_Browser

@MainActor
@Suite("Tab sidebar moves the tab bar's Fire and Duck.ai buttons")
struct TabSidebarTrailingButtonsTests {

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
    @Test("With the sidebar off, the Fire button stays at the end of the tab bar", .timeLimit(.minutes(1)))
    func fireButtonStaysInTabBarWhenOff() {
        let sut = makeMainViewController()

        #expect(sut.tabBarViewController.rightSideStackView.arrangedSubviews.last === sut.tabBarViewController.fireButton)
        #expect(sut.navigationBarViewController.tabBarButtonsStackView.isHidden)
        #expect(sut.navigationBarViewController.tabBarButtonsStackView.arrangedSubviews.isEmpty)
    }

    @available(macOS 13, *)
    @Test("Turning the sidebar on moves the Fire button to the navigation bar, directly before the options menu", .timeLimit(.minutes(1)))
    func fireButtonMovesToNavigationBar() throws {
        let sut = makeMainViewController()
        let navigationBar = sut.navigationBarViewController

        sut.setTabSidebarEnabled(true)

        let fireButton = sut.tabBarViewController.fireButton!
        #expect(fireButton.isDescendant(of: navigationBar.view))
        #expect(!fireButton.isHiddenOrHasHiddenAncestor)
        let menuButtons = navigationBar.menuButtons.arrangedSubviews
        let slotIndex = try #require(menuButtons.firstIndex(of: navigationBar.tabBarButtonsStackView))
        let optionsIndex = try #require(menuButtons.firstIndex(of: navigationBar.optionsButton))
        #expect(slotIndex + 1 == optionsIndex)
    }

    @available(macOS 13, *)
    @Test("Turning the sidebar off live puts the Fire button back at the end of the tab bar", .timeLimit(.minutes(1)))
    func fireButtonReturnsToTabBar() {
        let sut = makeMainViewController()

        sut.setTabSidebarEnabled(true)
        sut.setTabSidebarEnabled(false)

        #expect(sut.tabBarViewController.rightSideStackView.arrangedSubviews.last === sut.tabBarViewController.fireButton)
        #expect(sut.navigationBarViewController.tabBarButtonsStackView.isHidden)
        #expect(sut.navigationBarViewController.tabBarButtonsStackView.arrangedSubviews.isEmpty)
    }

    @available(macOS 13, *)
    @Test("Duck.ai controls that appear while the sidebar is on sit just before the Fire button in the navigation bar, and move back beside it", .timeLimit(.minutes(1)))
    func duckAIControlsFollowFireButton() async throws {
        let sut = makeMainViewController()
        let tabBar = sut.tabBarViewController
        sut.setTabSidebarEnabled(true)

        featureFlagger.featuresStub[FeatureFlag.aiChatChromeSidebar.rawValue] = true
        featureFlagger.triggerUpdate()
        for _ in 0..<200 where tabBar.duckAISplitButtonContainer == nil {
            try await Task.sleep(nanoseconds: 10_000_000)
        }
        let duckAI = try #require(tabBar.duckAISplitButtonContainer)

        let navigationBar = sut.navigationBarViewController
        #expect(navigationBar.duckAIButtonsStackView.arrangedSubviews == [duckAI])
        #expect(!navigationBar.duckAIButtonsStackView.isHidden)
        let menuButtons = navigationBar.menuButtons.arrangedSubviews
        let duckAIIndex = try #require(menuButtons.firstIndex(of: navigationBar.duckAIButtonsStackView))
        #expect(menuButtons[duckAIIndex + 1] === navigationBar.tabBarButtonsStackView)
        #expect(navigationBar.tabBarButtonsStackView.arrangedSubviews == [tabBar.fireButton])

        sut.setTabSidebarEnabled(false)
        #expect(Array(tabBar.rightSideStackView.arrangedSubviews.suffix(2)) == [duckAI, tabBar.fireButton])
        #expect(navigationBar.duckAIButtonsStackView.isHidden)
    }

    @available(macOS 13, *)
    @Test("A window that opens with the sidebar on shows the Duck.ai controls in the navigation bar", .timeLimit(.minutes(1)))
    func duckAIControlsShowInNewSidebarWindow() throws {
        featureFlagger.featuresStub[FeatureFlag.aiChatChromeSidebar.rawValue] = true
        let sut = makeMainViewController()

        // The hidden tab bar never appears, so it never reaches the setup it runs in `viewDidAppear`.
        sut.setTabSidebarEnabled(true)

        let duckAI = try #require(sut.tabBarViewController.duckAISplitButtonContainer)
        let navigationBar = sut.navigationBarViewController
        #expect(navigationBar.duckAIButtonsStackView.arrangedSubviews == [duckAI])
        #expect(!navigationBar.duckAIButtonsStackView.isHidden)
    }

    @available(macOS 13, *)
    @Test("While the sidebar is on, the hidden tab bar skips tab changes and catches up when it comes back", .timeLimit(.minutes(1)))
    func hiddenTabBarSkipsTabChanges() {
        let sut = makeMainViewController()
        let tabBar = sut.tabBarViewController
        sut.setTabSidebarEnabled(true)
        // The collection view loads its count lazily; read it once so later changes would have to update it.
        #expect(tabBar.collectionView.numberOfItems(inSection: 0) == 1)

        sut.tabCollectionViewModel.appendNewTab()
        sut.tabCollectionViewModel.appendNewTab()

        // Still the delegate, so web extension tab events keep flowing.
        #expect(sut.tabCollectionViewModel.delegate === tabBar)
        #expect(tabBar.collectionView.numberOfItems(inSection: 0) == 1)

        sut.setTabSidebarEnabled(false)
        #expect(tabBar.collectionView.numberOfItems(inSection: 0) == 3)
    }
}
