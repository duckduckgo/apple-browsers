//
//  ToolbarHandlerTests.swift
//  DuckDuckGo
//
//  Copyright © 2025 DuckDuckGo. All rights reserved.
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


import Testing
import XCTest
import DesignResourcesKit
@testable import DuckDuckGo

// MARK: - ToolbarHandlerTests

class ToolbarHandlerTests: XCTestCase {

    var toolbarHandler: ToolbarHandler!
    var mockToolbar: BrowserToolbarView!
    var mockNavigatable: MockNavigatable!

    override func setUp() {
        super.setUp()
        mockToolbar = BrowserToolbarView()
        mockNavigatable = MockNavigatable(canGoBack: true, canGoForward: false)
        toolbarHandler = ToolbarHandler(toolbar: mockToolbar)
    }

    override func tearDown() {
        toolbarHandler = nil
        mockToolbar = nil
        mockNavigatable = nil
        super.tearDown()
    }
    
    func testUpdateToolbarWithStateNewTab() {
        // To prevent assertion for using experimental colors with the default theme
        toolbarHandler.updateToolbarWithState(.newTab)

        let items = mockToolbar.arrangedToolbarButtonViews.compactMap { $0 as? BrowserChromeButton }
        XCTAssertEqual(items.count, 5)
        XCTAssertEqual(items[0].accessibilityLabel, UserText.actionOpenBookmarks)
        XCTAssertEqual(items[1].accessibilityLabel, UserText.actionOpenPasswords)
        XCTAssertEqual(items[2].accessibilityLabel, UserText.actionForgetAll)
        XCTAssertEqual(items[3].accessibilityLabel, UserText.tabSwitcherAccessibilityLabel)
        XCTAssertEqual(items[4].accessibilityLabel, UserText.menuButtonHint)
    }

    func testUpdateToolbarWithStatePageLoaded() {
        // To prevent assertion for using experimental colors with the default theme
        toolbarHandler.updateToolbarWithState(.pageLoaded(currentTab: mockNavigatable))

        let items = mockToolbar.arrangedToolbarButtonViews.compactMap { $0 as? BrowserChromeButton }
        XCTAssertEqual(items.count, 5)
        XCTAssertEqual(items[0].accessibilityLabel, UserText.keyCommandBrowserBack)
        XCTAssertEqual(items[1].accessibilityLabel, UserText.keyCommandBrowserForward)
        XCTAssertEqual(items[2].accessibilityLabel, UserText.actionForgetAll)
        XCTAssertEqual(items[3].accessibilityLabel, UserText.tabSwitcherAccessibilityLabel)
        XCTAssertEqual(items[4].accessibilityLabel, UserText.menuButtonHint)

        XCTAssertTrue(toolbarHandler.backButton.isEnabled)
        XCTAssertFalse(toolbarHandler.forwardButton.isEnabled)
    }

    func testUpdateToolbarWithStateNoChange() {
        toolbarHandler.updateToolbarWithState(.newTab)
        let initialItems = mockToolbar.arrangedToolbarButtonViews

        toolbarHandler.updateToolbarWithState(.newTab)

        XCTAssertEqual(mockToolbar.arrangedToolbarButtonViews, initialItems)
    }

    func testToolbarButtonsHaveSquareTouchTargets() {
        toolbarHandler.updateToolbarWithState(.pageLoaded(currentTab: mockNavigatable))

        for button in mockToolbar.arrangedToolbarButtonViews {
            XCTAssertTrue(button.constraints.contains { $0.firstAttribute == .width && $0.constant == BrowserChromeButton.toolbarButtonSize })
            XCTAssertTrue(button.constraints.contains { $0.firstAttribute == .height && $0.constant == BrowserChromeButton.toolbarButtonSize })
        }
    }

    func testReplacementTabSwitcherHasSquareTouchTarget() {
        let tabSwitcherButton = TabSwitcherStaticButton(showMenuOnLongPress: false)

        toolbarHandler.setTabSwitcherView(tabSwitcherButton)

        XCTAssertTrue(tabSwitcherButton.constraints.contains {
            $0.firstAttribute == .width && $0.constant == BrowserChromeButton.toolbarButtonSize
        })
        XCTAssertTrue(tabSwitcherButton.constraints.contains {
            $0.firstAttribute == .height && $0.constant == BrowserChromeButton.toolbarButtonSize
        })
    }

    func testBackButtonEnabledState() {
        mockNavigatable = MockNavigatable(canGoBack: true, canGoForward: false)
        toolbarHandler.updateToolbarWithState(.pageLoaded(currentTab: mockNavigatable))
        XCTAssertTrue(toolbarHandler.backButton.isEnabled)

        mockNavigatable = MockNavigatable(canGoBack: false, canGoForward: false)
        toolbarHandler.updateToolbarWithState(.pageLoaded(currentTab: mockNavigatable))
        XCTAssertFalse(toolbarHandler.backButton.isEnabled)
    }

    func testForwardButtonEnabledState() {
        mockNavigatable = MockNavigatable(canGoBack: false, canGoForward: true)
        toolbarHandler.updateToolbarWithState(.pageLoaded(currentTab: mockNavigatable))
        XCTAssertTrue(toolbarHandler.forwardButton.isEnabled)

        mockNavigatable = MockNavigatable(canGoBack: false, canGoForward: false)
        toolbarHandler.updateToolbarWithState(.pageLoaded(currentTab: mockNavigatable))
        XCTAssertFalse(toolbarHandler.forwardButton.isEnabled)
    }

    func testWhenForwardIsUnavailableThenVerticalBarShowsOnlyBack() {
        toolbarHandler.updateToolbarWithState(.pageLoaded(currentTab: MockNavigatable(canGoBack: true, canGoForward: false)))

        let views = toolbarHandler.verticalBarButtonViews(showsNewTabPage: false)

        XCTAssertTrue(views.top.elementsEqual([toolbarHandler.backButton], by: ===))
        XCTAssertEqual(views.bottom.count, 3)
    }

    func testWhenForwardIsAvailableThenVerticalBarShowsBackAndForward() {
        toolbarHandler.updateToolbarWithState(.pageLoaded(currentTab: MockNavigatable(canGoBack: true, canGoForward: true)))

        let views = toolbarHandler.verticalBarButtonViews(showsNewTabPage: false)

        XCTAssertTrue(views.top.elementsEqual([toolbarHandler.backButton, toolbarHandler.forwardButton], by: ===))
        XCTAssertEqual(views.bottom.count, 3)
    }

    func testWhenOnNewTabPageThenVerticalBarKeepsBothShortcuts() {
        toolbarHandler.updateToolbarWithState(.newTab)

        let views = toolbarHandler.verticalBarButtonViews(showsNewTabPage: true)

        XCTAssertTrue(views.top.elementsEqual([toolbarHandler.bookmarkButton, toolbarHandler.passwordsButton], by: ===))
    }

    func testWhenVerticalBarButtonsAreOverriddenThenBarShowsThemAndToolbarKeepsItsOwn() {
        let controls = VerticalBarControlsView()
        toolbarHandler.verticalBarControls = controls
        toolbarHandler.updateToolbarWithState(.pageLoaded(currentTab: mockNavigatable))
        let single = UIButton()
        let pair = [UIButton(), UIButton()]
        let bottom = UIButton()

        toolbarHandler.setVerticalBarButtonsOverride(VerticalBarControlsView.Buttons(
            top: [.init(buttons: [single]), .init(buttons: pair)],
            bottom: [.init(buttons: [bottom])]
        ))

        XCTAssertTrue(([single, bottom] + pair).allSatisfy { $0.isDescendant(of: controls) })
        XCTAssertNotIdentical(single.superview, pair[0].superview, "Each group gets its own capsule")
        XCTAssertIdentical(pair[0].superview, pair[1].superview, "A group's buttons share a capsule")
        XCTAssertFalse(toolbarHandler.backButton.isDescendant(of: controls))
        XCTAssertEqual(mockToolbar.arrangedToolbarButtonViews.count, 5)
    }

    func testWhenVerticalBarButtonsOverrideIsClearedThenBarReturnsToBrowserButtons() {
        let controls = VerticalBarControlsView()
        toolbarHandler.verticalBarControls = controls
        toolbarHandler.updateToolbarWithState(.pageLoaded(currentTab: mockNavigatable))
        toolbarHandler.setHostsButtonsInVerticalBar(true)
        let top = UIButton()
        toolbarHandler.setVerticalBarButtonsOverride(VerticalBarControlsView.Buttons(top: [.init(buttons: [top])], bottom: []))

        toolbarHandler.setVerticalBarButtonsOverride(nil)

        XCTAssertFalse(top.isDescendant(of: controls))
        XCTAssertTrue(toolbarHandler.backButton.isDescendant(of: controls))
        XCTAssertTrue(mockToolbar.arrangedToolbarButtonViews.isEmpty)
    }

    func testWhenOverflowedButtonOpensAMenuThenOverflowOffersThatMenu() {
        let button = BrowserChromeButton.createToolbarButton(title: "Plus", image: UIImage())
        button.menu = UIMenu(children: [UIAction(title: "Chat") { _ in }])
        button.showsMenuAsPrimaryAction = true

        let element = ToolbarHandler.overflowAction(for: button) as? UIMenu

        XCTAssertEqual(element?.title, "Plus")
        XCTAssertEqual(element?.children.map(\.title), ["Chat"])
    }

    func testWhenOverflowedTabSwitcherHasNoDelegateThenOverflowStillOffersIt() {
        let tabSwitcher = TabSwitcherStaticButton(showMenuOnLongPress: false)

        let action = ToolbarHandler.overflowAction(for: tabSwitcher) as? UIAction

        XCTAssertEqual(action?.title, UserText.tabSwitcherAccessibilityLabel)
    }

    func testWhenForwardIsUnavailableThenRegularToolbarStillShowsIt() {
        toolbarHandler.updateToolbarWithState(.pageLoaded(currentTab: MockNavigatable(canGoBack: true, canGoForward: false)))

        XCTAssertTrue(toolbarHandler.toolbarButtonViews(showsNewTabPage: false).contains { $0 === toolbarHandler.forwardButton })
    }
}

// MARK: - MockNavigatable

final class MockNavigatable: Navigatable {
    var canGoBack: Bool
    var canGoForward: Bool

    init(canGoBack: Bool, canGoForward: Bool) {
        self.canGoBack = canGoBack
        self.canGoForward = canGoForward
    }
}

// MARK: - FloatingToolbarRevealMetricsTests

final class FloatingToolbarRevealMetricsTests: XCTestCase {

    func testWhenReturningFromTabSwitcherThenLiveToolbarRevealIsShorterThanTheMorph() {
        XCTAssertGreaterThan(TabSwitcherTransition.Constants.floatingToolbarRevealDuration, 0)
        XCTAssertLessThan(
            TabSwitcherTransition.Constants.floatingToolbarRevealDuration,
            TabSwitcherTransition.Constants.floatingDuration)
        XCTAssertGreaterThan(TabSwitcherTransition.Constants.floatingToolbarRevealScale, 0)
        XCTAssertLessThan(TabSwitcherTransition.Constants.floatingToolbarRevealScale, 1)
    }
}

@Suite("Vertical bar column layout")
struct VerticalBarColumnLayoutTests {

    // Back and Chats as two 48pt buttons give 124pt as two capsules and 108pt as one; More is 56pt.
    private func layout(available: CGFloat, topGroupHeights: [[CGFloat]] = [[48], [48]]) -> VerticalBarControlsView.ColumnLayout {
        VerticalBarControlsView.columnLayout(topGroupHeights: topGroupHeights, bottomHeight: 160, overflowHeight: 56, available: available)
    }

    @available(iOS 16, macOS 13, *)
    @Test("Everything fits: separate capsules and the bottom controls", .timeLimit(.minutes(1)))
    func whenEverythingFitsThenNothingChanges() {
        #expect(layout(available: 400) == .init(topArrangement: .separate, bottomFits: true))
    }

    @available(iOS 16, macOS 13, *)
    @Test("More fits below separate capsules: keep them separate", .timeLimit(.minutes(1)))
    func whenMoreFitsBelowSeparateCapsulesThenTheyStaySeparate() {
        #expect(layout(available: 192) == .init(topArrangement: .separate, bottomFits: false))
    }

    @available(iOS 16, macOS 13, *)
    @Test("More only fits below one capsule: combine the top groups", .timeLimit(.minutes(1)))
    func whenMoreOnlyFitsBelowOneCapsuleThenTopGroupsCombine() {
        #expect(layout(available: 176) == .init(topArrangement: .combined, bottomFits: false))
    }

    @available(iOS 16, macOS 13, *)
    @Test("Not even one capsule leaves room for More: keep only the first group", .timeLimit(.minutes(1)))
    func whenCombinedCapsuleLeavesNoRoomThenOnlyFirstGroupStays() {
        #expect(layout(available: 175) == .init(topArrangement: .firstOnly, bottomFits: false))
    }

    @available(iOS 16, macOS 13, *)
    @Test("A single top group is never rearranged", .timeLimit(.minutes(1)))
    func whenThereIsOneTopGroupThenItStaysSeparate() {
        #expect(layout(available: 50, topGroupHeights: [[48]]) == .init(topArrangement: .separate, bottomFits: false))
        #expect(layout(available: 50, topGroupHeights: [[48, 48]]) == .init(topArrangement: .separate, bottomFits: false))
    }
}
