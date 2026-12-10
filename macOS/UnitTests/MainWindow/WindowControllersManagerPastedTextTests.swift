//
//  WindowControllersManagerPastedTextTests.swift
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
final class WindowControllersManagerPastedTextTests: XCTestCase {

    private var featureFlagger: MockFeatureFlagger!
    private var pinnedTabsManagerProvider: PinnedTabsManagerProvidingMock!
    private var sut: WindowControllersManager!

    override func setUp() {
        super.setUp()
        featureFlagger = MockFeatureFlagger()
        featureFlagger.enabledFeatureFlags = [.aiChatPasteText]
        pinnedTabsManagerProvider = PinnedTabsManagerProvidingMock()
        sut = WindowControllersManager(
            pinnedTabsManagerProvider: pinnedTabsManagerProvider,
            subscriptionFeatureAvailability: SubscriptionFeatureAvailabilityMock(isSubscriptionPurchaseAllowed: true, usesUnifiedFeedbackForm: false),
            internalUserDecider: MockInternalUserDecider(),
            pinningManager: MockPinningManager(),
            featureFlagger: featureFlagger
        )
    }

    override func tearDown() {
        sut = nil
        pinnedTabsManagerProvider = nil
        featureFlagger = nil
        super.tearDown()
    }

    func testWhenPasteTextFlagTurnsOffAndOn_ThenAnUnselectedTabKeepsNoPastedTexts() async {
        let unselectedTab = Tab(content: .newtab)
        registerWindow(tabs: [Tab(content: .newtab), unselectedTab])
        stagePaste(on: unselectedTab)

        featureFlagger.enabledFeatureFlags = []
        featureFlagger.triggerUpdate()
        await mainQueueDrained()
        featureFlagger.enabledFeatureFlags = [.aiChatPasteText]

        XCTAssertEqual(unselectedTab.addressBarSharedTextState.aiChatPastedTexts, [])
    }

    func testWhenPasteTextFlagTurnsOffWithNoWindowOpen_ThenSharedPinnedTabsLoseTheirPastedTexts() async {
        let pinnedTab = Tab(content: .newtab)
        let pins = PinnedTabsManager()
        pins.tabCollection.append(tab: pinnedTab)
        pinnedTabsManagerProvider.currentPinnedTabManagers = [pins]
        stagePaste(on: pinnedTab)

        featureFlagger.enabledFeatureFlags = []
        featureFlagger.triggerUpdate()
        await mainQueueDrained()

        XCTAssertTrue(sut.mainWindowControllers.isEmpty)
        XCTAssertEqual(pinnedTab.addressBarSharedTextState.aiChatPastedTexts, [])
    }

    func testWhenFlagsUpdateWithPasteTextStillOn_ThenPastedTextsStay() async {
        let tab = Tab(content: .newtab)
        registerWindow(tabs: [tab])
        stagePaste(on: tab)

        featureFlagger.triggerUpdate()
        await mainQueueDrained()

        XCTAssertEqual(tab.addressBarSharedTextState.aiChatPastedTexts.count, 1)
    }
}

private extension WindowControllersManagerPastedTextTests {

    func stagePaste(on tab: Tab) {
        tab.addressBarSharedTextState.setAIChatPastedTexts([AIChatPastedText(content: String(repeating: "a", count: 4_000))])
    }

    /// Flag updates are delivered on the main queue, so a block queued after one runs once it was handled.
    func mainQueueDrained() async {
        let drained = expectation(description: "Main queue drained")
        DispatchQueue.main.async { drained.fulfill() }
        await fulfillment(of: [drained], timeout: 1)
    }

    func registerWindow(tabs: [Tab]) {
        let tabCollectionViewModel = TabCollectionViewModel(tabCollection: TabCollection(tabs: tabs), windowControllersManager: WindowControllersManagerMock())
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
            fireViewModel: Application.appDelegate.fireCoordinator.fireViewModel,
            themeManager: MockThemeManager()
        )
        windowController.window = window
        sut.register(windowController)
    }
}
