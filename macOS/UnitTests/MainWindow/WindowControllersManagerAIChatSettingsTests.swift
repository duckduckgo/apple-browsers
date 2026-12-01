//
//  WindowControllersManagerAIChatSettingsTests.swift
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

import AIChat
import AppKit
import PrivacyConfig
import PrivacyConfigTestsUtils
import SharedTestUtilities
import XCTest

@testable import DuckDuckGo_Privacy_Browser

@MainActor
final class WindowControllersManagerAIChatSettingsTests: XCTestCase {

    private var sut: WindowControllersManager!

    override func setUp() {
        super.setUp()
        sut = WindowControllersManager(
            pinnedTabsManagerProvider: PinnedTabsManagerProvidingMock(),
            subscriptionFeatureAvailability: SubscriptionFeatureAvailabilityMock(isSubscriptionPurchaseAllowed: true, usesUnifiedFeedbackForm: false),
            internalUserDecider: MockInternalUserDecider(),
            pinningManager: MockPinningManager(),
            featureFlagger: MockFeatureFlagger()
        )
    }

    override func tearDown() {
        sut = nil
        super.tearDown()
    }

    func testWhenAFireWindowIsOpen_ThenDuckAISettingsOpenInTheRegularWindow() {
        // Registered first, so it wins the last-key tie unless Fire windows are skipped.
        let fireWindow = registerWindow(burnerMode: BurnerMode(isBurner: true))
        let regularWindow = registerWindow(burnerMode: .regular)

        let target = sut.insertAIChatTabRequestingOpenSettings(with: URL(string: "https://duck.ai")!, params: .defaultModelPicker)

        XCTAssertEqual(target, .newTab)
        XCTAssertEqual(fireWindow.tabs.count, 1)
        XCTAssertEqual(regularWindow.tabs.count, 2)
        XCTAssertEqual(regularWindow.selectedTab?.url, URL(string: "https://duck.ai"))
        XCTAssertEqual(regularWindow.selectedTab?.burnerMode, .regular)
    }
}

private extension WindowControllersManagerAIChatSettingsTests {

    func registerWindow(burnerMode: BurnerMode) -> TabCollectionViewModel {
        let tabCollectionViewModel = TabCollectionViewModel(tabCollection: TabCollection(tabs: [Tab(content: .newtab, burnerMode: burnerMode)]),
                                                            burnerMode: burnerMode,
                                                            windowControllersManager: WindowControllersManagerMock())
        tabCollectionViewModel.select(at: .unpinned(0))
        let mainViewController = MainViewController(
            tabCollectionViewModel: tabCollectionViewModel,
            autofillPopoverPresenter: DefaultAutofillPopoverPresenter(pinningManager: MockPinningManager()),
            aiChatSessionStore: AIChatSessionStore(featureFlagger: MockFeatureFlagger())
        )
        let window = MockWindow(isVisible: false)
        let windowController = MainWindowController(
            window: window,
            mainViewController: mainViewController,
            fireWindowSession: burnerMode.isBurner ? FireWindowSession() : nil,
            fireViewModel: Application.appDelegate.fireCoordinator.fireViewModel,
            themeManager: MockThemeManager()
        )
        windowController.window = window
        sut.register(windowController)
        return tabCollectionViewModel
    }
}
