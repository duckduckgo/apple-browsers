//
//  NewTabPageStateProviderTests.swift
//
//  Copyright © 2027 DuckDuckGo. All rights reserved.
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
import Combine
import PrivacyConfig
import PrivacyConfigTestsUtils
import SharedTestUtilities
import XCTest

@testable import DuckDuckGo_Privacy_Browser
@testable import NewTabPage

@MainActor
final class NewTabPageStateProviderTests: XCTestCase {

    private var windowControllersManager: WindowControllersManagerMock!
    private var tabsChanged: PassthroughSubject<Void, Never>!
    private var provider: NewTabPageStateProvider!

    override func setUp() {
        super.setUp()
        tabsChanged = PassthroughSubject()
        windowControllersManager = WindowControllersManagerMock()
        windowControllersManager.tabsChanged = tabsChanged.eraseToAnyPublisher()
        provider = NewTabPageStateProvider(windowControllersManager: windowControllersManager)
    }

    override func tearDown() {
        provider = nil
        windowControllersManager = nil
        tabsChanged = nil
        super.tearDown()
    }

    func testWhenSeveralWindowsAreOpenThenEachReportsItsOwnNewTabPageTabs() throws {
        let firstNewTab = Tab(content: .newtab)
        let secondNewTab = Tab(content: .newtab)
        let website = Tab(content: .none)
        let otherWindowNewTab = Tab(content: .newtab)
        let window = addWindow(tabs: [firstNewTab, website, secondNewTab], selectedIndex: 2)
        let otherWindow = addWindow(tabs: [otherWindowNewTab], selectedIndex: 0)

        let states = try XCTUnwrap(provider.getState())

        XCTAssertEqual(states.count, 2)
        XCTAssertEqual(Set(states[0].tabs.tabIds), [firstNewTab.uuid, secondNewTab.uuid])
        XCTAssertEqual(states[0].tabs.tabId, secondNewTab.uuid)
        XCTAssertIdentical(states[0].webView, window.newTabPageWebView)
        XCTAssertEqual(states[1].tabs.tabIds, [otherWindowNewTab.uuid])
        XCTAssertEqual(states[1].tabs.tabId, otherWindowNewTab.uuid)
        XCTAssertIdentical(states[1].webView, otherWindow.newTabPageWebView)
    }

    func testWhenTheSelectedTabIsNotANewTabPageThenNoTabIsReportedAsSelected() throws {
        let newTab = Tab(content: .newtab)
        _ = addWindow(tabs: [newTab, Tab(content: .none)], selectedIndex: 1)

        let state = try XCTUnwrap(provider.getState()?.first)

        XCTAssertEqual(state.tabs.tabIds, [newTab.uuid])
        XCTAssertEqual(state.tabs.tabId, "")
    }

    func testWhenTabsChangeThenStateChangeIsPublished() {
        let stateChanged = expectation(description: "State change is published")
        let cancellable = provider.stateChangedPublisher.sink { stateChanged.fulfill() }

        tabsChanged.send()

        wait(for: [stateChanged], timeout: 1)
        cancellable.cancel()
    }
}

/// Never actually shown: a window that stays visible loads its tabs for real and outlives the test.
private final class HiddenWindow: NSWindow {
    override var isVisible: Bool { false }
    override func makeKeyAndOrderFront(_ sender: Any?) {}
    override func orderFront(_ sender: Any?) {}

    init() {
        super.init(contentRect: NSRect(x: 300, y: 300, width: 50, height: 50), styleMask: .titled, backing: .buffered, defer: false)
        isReleasedWhenClosed = false
    }
}

private extension NewTabPageStateProviderTests {

    func addWindow(tabs: [Tab], selectedIndex: Int) -> MainWindowController {
        let tabCollectionViewModel = TabCollectionViewModel(tabCollection: TabCollection(tabs: tabs),
                                                            burnerMode: .regular,
                                                            windowControllersManager: WindowControllersManagerMock())
        tabCollectionViewModel.select(at: .unpinned(selectedIndex))
        let mainViewController = MainViewController(
            tabCollectionViewModel: tabCollectionViewModel,
            autofillPopoverPresenter: DefaultAutofillPopoverPresenter(pinningManager: MockPinningManager()),
            aiChatSessionStore: AIChatSessionStore(featureFlagger: MockFeatureFlagger())
        )
        let window = HiddenWindow()
        let windowController = MainWindowController(
            window: window,
            mainViewController: mainViewController,
            fireViewModel: Application.appDelegate.fireCoordinator.fireViewModel,
            themeManager: MockThemeManager()
        )
        windowController.window = window
        windowControllersManager.mainWindowControllers.append(windowController)
        return windowController
    }
}

private extension MainWindowController {
    var newTabPageWebView: NSView { mainViewController.browserTabViewController.newTabPageWebViewModel.webView }
}
