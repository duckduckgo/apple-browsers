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

    private let duckAI = URL(string: "https://duck.ai")!

    func testWhenAFireWindowIsKey_ThenPreferencesOpenDuckAISettingsInIt() {
        let regularWindow = registerWindow(burnerMode: .regular)
        let fireWindow = registerWindow(burnerMode: BurnerMode(isBurner: true))
        makeKey(fireWindow)

        let target = sut.insertAIChatTabRequestingOpenSettings(with: duckAI)

        XCTAssertEqual(target, .newTab)
        XCTAssertEqual(regularWindow.tabCollectionViewModel.tabs.count, 1)
        XCTAssertEqual(fireWindow.tabCollectionViewModel.tabs.count, 2)
        XCTAssertEqual(fireWindow.tabCollectionViewModel.selectedTab?.burnerMode, fireWindow.tabCollectionViewModel.burnerMode)
    }

    func testWhenAFireWindowIsKey_ThenTheNudgeOpensDuckAISettingsInTheRegularWindow() {
        let regularWindow = registerWindow(burnerMode: .regular)
        let fireWindow = registerWindow(burnerMode: BurnerMode(isBurner: true))
        makeKey(fireWindow)

        let target = sut.showAIChatSettingsInRegularWindow(with: duckAI, params: .defaultModelPicker)

        XCTAssertEqual(target, .newTab)
        XCTAssertEqual(fireWindow.tabCollectionViewModel.tabs.count, 1)
        XCTAssertEqual(regularWindow.tabCollectionViewModel.tabs.count, 2)
        XCTAssertEqual(regularWindow.tabCollectionViewModel.selectedTab?.url, duckAI)
        XCTAssertEqual(regularWindow.tabCollectionViewModel.selectedTab?.burnerMode, .regular)
    }

    func testWhenTheLastKeyWindowIsOnAnotherSpace_ThenTheNudgeOpensDuckAISettingsInOneOnThisSpace() {
        let windowHere = registerWindow(burnerMode: .regular)
        let windowElsewhere = registerWindow(burnerMode: .regular, isOnActiveSpace: false)
        makeKey(windowHere)
        makeKey(windowElsewhere)

        whileShown(windowElsewhere) {
            sut.showAIChatSettingsInRegularWindow(with: duckAI, params: .defaultModelPicker)
        }

        XCTAssertEqual(windowElsewhere.tabCollectionViewModel.tabs.count, 1)
        XCTAssertEqual(windowHere.tabCollectionViewModel.tabs.count, 2)
        XCTAssertEqual(windowHere.tabCollectionViewModel.selectedTab?.url, duckAI)
    }

    func testWhenTheCurrentTabIsADuckAIPageStillLoading_ThenTheNudgeOpensDuckAISettingsInANewTab() {
        let window = registerWindow(burnerMode: .regular, tabContent: .contentFromURL(duckAI, source: .ui))

        let target = sut.showAIChatSettingsInRegularWindow(with: duckAI, params: .defaultModelPicker)

        XCTAssertEqual(target, .newTab)
        XCTAssertEqual(window.tabCollectionViewModel.tabs.count, 2)
    }
}

/// A window the tests can place on another Space, as `MockWindow` would be: never actually shown.
/// It counts as minimized unless shown: a window that stays visible loads its tabs for real and outlives the test.
private final class SpaceWindow: NSWindow {
    var isOnThisSpace = true
    var isShown = false
    override var isOnActiveSpace: Bool { isOnThisSpace }
    override var isVisible: Bool { isShown }
    override var isMiniaturized: Bool { !isShown }
    override func makeKeyAndOrderFront(_ sender: Any?) {}
    override func orderFront(_ sender: Any?) {}

    init() {
        super.init(contentRect: NSRect(x: 300, y: 300, width: 50, height: 50), styleMask: .titled, backing: .buffered, defer: false)
        isReleasedWhenClosed = false
    }
}

private extension WindowControllersManagerAIChatSettingsTests {

    func registerWindow(burnerMode: BurnerMode,
                        isOnActiveSpace: Bool = true,
                        tabContent: Tab.TabContent = .newtab) -> MainWindowController {
        let tabCollectionViewModel = TabCollectionViewModel(tabCollection: TabCollection(tabs: [Tab(content: tabContent, burnerMode: burnerMode)]),
                                                            burnerMode: burnerMode,
                                                            windowControllersManager: WindowControllersManagerMock())
        tabCollectionViewModel.select(at: .unpinned(0))
        let mainViewController = MainViewController(
            tabCollectionViewModel: tabCollectionViewModel,
            autofillPopoverPresenter: DefaultAutofillPopoverPresenter(pinningManager: MockPinningManager()),
            aiChatSessionStore: AIChatSessionStore(featureFlagger: MockFeatureFlagger())
        )
        let window = SpaceWindow()
        window.isOnThisSpace = isOnActiveSpace
        let windowController = MainWindowController(
            window: window,
            mainViewController: mainViewController,
            fireWindowSession: burnerMode.isBurner ? FireWindowSession() : nil,
            fireViewModel: Application.appDelegate.fireCoordinator.fireViewModel,
            themeManager: MockThemeManager()
        )
        windowController.window = window
        sut.register(windowController)
        return windowController
    }

    func whileShown(_ windowController: MainWindowController, perform action: () -> Void) {
        let window = windowController.window as? SpaceWindow
        window?.isShown = true
        action()
        window?.isShown = false
    }

    func makeKey(_ windowController: MainWindowController) {
        NotificationCenter.default.post(name: NSWindow.didBecomeKeyNotification, object: windowController.window)
    }
}

private extension MainWindowController {
    var tabCollectionViewModel: TabCollectionViewModel { mainViewController.tabCollectionViewModel }
}
