//
//  TabSwitcherMenuBuilderTests.swift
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

import XCTest
import FeatureFlags_iOS
@_spi(Testing) import PixelKit
@testable import DuckDuckGo

// MARK: - DefaultTabSwitcherMenuBuilder Tests

class DefaultTabSwitcherMenuBuilderTests: XCTestCase {

    var builder: DefaultTabSwitcherMenuBuilder!
    var pixels: PixelKitMock!
    var noopMultiSelectActions: TabSwitcherMultiSelectMenuActions!
    var noopEditActions: TabSwitcherEditMenuActions!
    var noopLongPressActions: TabSwitcherLongPressMenuActions!

    override func setUp() {
        super.setUp()
        pixels = PixelKitMock()
        builder = DefaultTabSwitcherMenuBuilder(pixelFiring: pixels)
        noopMultiSelectActions = TabSwitcherMultiSelectMenuActions(
            onDeselectAll: {}, onSelectAll: {}, onShare: {},
            onBookmarkSelected: {}, onCloseOther: {}, onCloseSelected: {}, onBookmarkAll: {}
        )
        noopEditActions = TabSwitcherEditMenuActions(onEnterSelectMode: {}, onCloseAll: {})
        noopLongPressActions = TabSwitcherLongPressMenuActions(
            onShare: {}, onBookmark: {}, onSelect: {}, onClose: {}, onCloseOther: {}
        )
    }

    override func tearDown() {
        builder = nil
        pixels = nil
        super.tearDown()
    }

    // MARK: - Multi-Select Menu

    func testMultiSelectMenu_whenNothingSelected_showsOnlySelectAll() {
        let state = TabSwitcherMultiSelectMenuState(
            selectedCount: 0, totalCount: 3,
            selectedContainsWebPages: false, allContainsWebPages: false, browsingMode: .normal
        )
        let items = builder.multiSelectionMenuItems(state: state, actions: noopMultiSelectActions)
        let actions = flatActions(items)

        XCTAssertTrue(actions.contains(title: UserText.selectAllTabs))
        XCTAssertFalse(actions.contains(title: UserText.deselectAllTabs))
        XCTAssertFalse(actions.contains(title: UserText.tabSwitcherBookmarkAllTabs))
    }

    func testMultiSelectMenu_whenSelectionToggleActionsAreHidden_doesNotShowSelectAll() {
        let state = TabSwitcherMultiSelectMenuState(
            selectedCount: 0, totalCount: 3,
            selectedContainsWebPages: false, allContainsWebPages: false,
            shouldShowSelectionToggleActions: false, browsingMode: .normal
        )
        let items = builder.multiSelectionMenuItems(state: state, actions: noopMultiSelectActions)
        let actions = flatActions(items)

        XCTAssertFalse(actions.contains(title: UserText.selectAllTabs))
    }

    func testMultiSelectMenu_whenSelectionToggleActionsAreHidden_doesNotShowDeselectAll() {
        let state = TabSwitcherMultiSelectMenuState(
            selectedCount: 3, totalCount: 3,
            selectedContainsWebPages: false, allContainsWebPages: false,
            shouldShowSelectionToggleActions: false, browsingMode: .normal
        )
        let items = builder.multiSelectionMenuItems(state: state, actions: noopMultiSelectActions)
        let actions = flatActions(items)

        XCTAssertFalse(actions.contains(title: UserText.deselectAllTabs))
    }

    func testMultiSelectMenu_whenFloatingAndNothingSelected_showsOnlyBookmarkAll() {
        let actions = floatingMenuActions(
            selectedCount: 0,
            selectedContainsWebPages: false,
            allContainsWebPages: true)

        XCTAssertEqual(actions.map(\.title), [UserText.tabSwitcherBookmarkAllTabs])
    }

    func testMultiSelectMenu_whenFloatingAndEmptyTabSelected_showsOnlyCloseOtherTabs() {
        let actions = floatingMenuActions(
            selectedCount: 1,
            selectedContainsWebPages: false,
            allContainsWebPages: true)

        XCTAssertEqual(actions.map(\.title), [UserText.tabSwitcherCloseOtherTabs(withCount: 2)])
    }

    func testMultiSelectMenu_whenFloatingAndBrowsingTabSelected_showsBookmarkShareAndCloseOtherTabs() {
        let actions = floatingMenuActions(
            selectedCount: 1,
            selectedContainsWebPages: true,
            allContainsWebPages: true)

        XCTAssertEqual(actions.map(\.title), [
            UserText.bookmarkSelectedTabs(withCount: 1),
            UserText.shareLinks(withCount: 1),
            UserText.tabSwitcherCloseOtherTabs(withCount: 2),
        ])
    }

    func testMultiSelectMenu_whenFloatingAndMultipleTabsSelected_showsBookmarkShareAndCloseOtherTabs() {
        let actions = floatingMenuActions(
            selectedCount: 2,
            selectedContainsWebPages: true,
            allContainsWebPages: true)

        XCTAssertEqual(actions.map(\.title), [
            UserText.bookmarkSelectedTabs(withCount: 2),
            UserText.shareLinks(withCount: 2),
            UserText.tabSwitcherCloseOtherTabs(withCount: 2),
        ])
    }

    @available(iOS 16, *)
    func testMultiSelectMenuReadsFlagEachTimeAndPreservesExistingActions() throws {
        let flags = MockFeatureFlagger(enabledFeatureFlags: [])
        let feature = AIChatTabSwitcherMenusFeature(featureFlagger: flags)
        let state = TabSwitcherMultiSelectMenuState(
            selectedCount: 2, totalCount: 3, selectedContainsWebPages: true, allContainsWebPages: true,
            shouldShowSelectionToggleActions: false, shouldShowCloseSelectedAction: false, browsingMode: .normal
        )
        var askCount = 0
        var actions = noopMultiSelectActions!
        actions.makeAskDuckAIAction = { feature.isAvailable ? { askCount += 1 } : nil }

        let existingTitles = [
            UserText.bookmarkSelectedTabs(withCount: 2),
            UserText.shareLinks(withCount: 2),
            UserText.tabSwitcherCloseOtherTabs(withCount: 2),
        ]
        let offActions = flatActions(builder.multiSelectionMenuItems(state: state, actions: actions))
        XCTAssertEqual(offActions.map(\.title), existingTitles)
        XCTAssertTrue(pixels.actualFireCalls.isEmpty)

        flags.enabledFeatureFlags = [.aiChatTabSwitcherMenus]
        _ = builder.multiSelectionMenu(state: state, actions: actions)
        XCTAssertTrue(pixels.actualFireCalls.isEmpty)
        let onActions = flatActions(builder.multiSelectionMenuItems(state: state, actions: actions))
        XCTAssertEqual(onActions.map(\.title), [UserText.actionAskAIChat] + existingTitles)
        XCTAssertEqual(askCount, 0)
        let askAction = try XCTUnwrap(onActions.first(withTitle: UserText.actionAskAIChat))
        askAction.performWithSender(nil, target: nil)
        XCTAssertEqual(askCount, 1)

        flags.enabledFeatureFlags = []
        assertAskDuckAIPixels(["shown", "clicked"], surface: "more")

        let disabledAgain = flatActions(builder.multiSelectionMenuItems(state: state, actions: actions))
        XCTAssertEqual(disabledAgain.map(\.title), existingTitles)
        assertAskDuckAIPixels(["shown", "clicked"], surface: "more")

        flags.enabledFeatureFlags = [.aiChatTabSwitcherMenus]
        _ = builder.multiSelectionMenuItems(state: state, actions: actions)
        assertAskDuckAIPixels(["shown", "clicked", "shown"], surface: "more")
    }

    func testMultiSelectMenu_whenFloatingAndAllBrowsingTabsSelected_hidesCloseOtherTabs() {
        let actions = floatingMenuActions(
            selectedCount: 4,
            totalCount: 4,
            selectedContainsWebPages: true,
            allContainsWebPages: true)

        XCTAssertEqual(actions.map(\.title), [
            UserText.bookmarkSelectedTabs(withCount: 4),
            UserText.shareLinks(withCount: 4),
        ])
    }

    func testMultiSelectMenu_whenFloatingAndAllEmptyTabsSelected_hasNoActions() {
        let actions = floatingMenuActions(
            selectedCount: 4,
            totalCount: 4,
            selectedContainsWebPages: false,
            allContainsWebPages: false)

        XCTAssertTrue(actions.isEmpty)
    }

    func testMultiSelectMenu_whenAllSelected_showsDeselectAllAndClose() {
        let state = TabSwitcherMultiSelectMenuState(
            selectedCount: 3, totalCount: 3,
            selectedContainsWebPages: false, allContainsWebPages: false, browsingMode: .normal
        )
        let items = builder.multiSelectionMenuItems(state: state, actions: noopMultiSelectActions)
        let actions = flatActions(items)

        XCTAssertTrue(actions.contains(title: UserText.deselectAllTabs))
        XCTAssertFalse(actions.contains(title: UserText.selectAllTabs))
        XCTAssertTrue(actions.contains(title: UserText.closeTabs(withCount: 3)))
    }

    func testMultiSelectMenu_whenSelectedTabsHaveWebPages_showsShareAndBookmark() {
        let state = TabSwitcherMultiSelectMenuState(
            selectedCount: 2, totalCount: 3,
            selectedContainsWebPages: true, allContainsWebPages: true, browsingMode: .normal
        )
        let items = builder.multiSelectionMenuItems(state: state, actions: noopMultiSelectActions)
        let actions = flatActions(items)

        XCTAssertTrue(actions.contains(title: UserText.shareLinks(withCount: 2)))
        XCTAssertTrue(actions.contains(title: UserText.bookmarkSelectedTabs(withCount: 2)))
    }

    func testMultiSelectMenu_whenNoWebPages_hidesShareAndBookmark() {
        let state = TabSwitcherMultiSelectMenuState(
            selectedCount: 2, totalCount: 3,
            selectedContainsWebPages: false, allContainsWebPages: false, browsingMode: .normal
        )
        let items = builder.multiSelectionMenuItems(state: state, actions: noopMultiSelectActions)
        let actions = flatActions(items)

        XCTAssertFalse(actions.contains(title: UserText.shareLinks(withCount: 2)))
        XCTAssertFalse(actions.contains(title: UserText.bookmarkSelectedTabs(withCount: 2)))
    }

    func testMultiSelectMenu_whenSomeSelectedWithOthersRemaining_showsCloseOther() {
        let state = TabSwitcherMultiSelectMenuState(
            selectedCount: 1, totalCount: 3,
            selectedContainsWebPages: false, allContainsWebPages: false, browsingMode: .normal
        )
        let items = builder.multiSelectionMenuItems(state: state, actions: noopMultiSelectActions)
        let actions = flatActions(items)

        XCTAssertTrue(actions.contains(title: UserText.tabSwitcherCloseOtherTabs(withCount: 2)))
    }

    func testMultiSelectMenu_whenAllSelected_hidesCloseOther() {
        let state = TabSwitcherMultiSelectMenuState(
            selectedCount: 3, totalCount: 3,
            selectedContainsWebPages: false, allContainsWebPages: false, browsingMode: .normal
        )
        let items = builder.multiSelectionMenuItems(state: state, actions: noopMultiSelectActions)
        let actions = flatActions(items)

        XCTAssertFalse(actions.contains(title: UserText.tabSwitcherCloseOtherTabs(withCount: 2)))
    }

    func testMultiSelectMenu_whenNoneSelectedAndAllHaveWebPages_showsBookmarkAll() {
        let state = TabSwitcherMultiSelectMenuState(
            selectedCount: 0, totalCount: 3,
            selectedContainsWebPages: false, allContainsWebPages: true, browsingMode: .normal
        )
        let items = builder.multiSelectionMenuItems(state: state, actions: noopMultiSelectActions)
        let actions = flatActions(items)

        XCTAssertTrue(actions.contains(title: UserText.tabSwitcherBookmarkAllTabs))
    }

    func testMultiSelectMenu_closeUsesCorrectDestructiveAttribute() {
        let state = TabSwitcherMultiSelectMenuState(
            selectedCount: 2, totalCount: 3,
            selectedContainsWebPages: false, allContainsWebPages: false, browsingMode: .normal
        )
        let items = builder.multiSelectionMenuItems(state: state, actions: noopMultiSelectActions)
        let closeAction = flatActions(items).first(withTitle: UserText.closeTabs(withCount: 2))

        XCTAssertNotNil(closeAction)
        XCTAssertTrue(closeAction!.attributes.contains(.destructive))
    }

    // MARK: - Edit Menu

    func testEditMenu_alwaysContainsSelectTabsAndCloseAll() {
        let items = builder.editMenuItems(actions: noopEditActions)
        let actions = flatActions(items)

        XCTAssertTrue(actions.contains(title: UserText.tabSwitcherSelectTabs(withCount: 2)))
        XCTAssertTrue(actions.contains(title: UserText.closeAllTabs))
    }

    func testEditMenu_closeAllIsDestructive() {
        let items = builder.editMenuItems(actions: noopEditActions)
        let closeAllAction = flatActions(items).first(withTitle: UserText.closeAllTabs)

        XCTAssertNotNil(closeAllAction)
        XCTAssertTrue(closeAllAction!.attributes.contains(.destructive))
    }

    // MARK: - Long Press Menu

    func testLongPressMenu_singleWebPageTab_showsAllItems() {
        let state = TabSwitcherLongPressMenuState(
            pressedCount: 1, totalCount: 3,
            pressedContainsWebPages: true, isEditing: false, title: "example.com", browsingMode: .normal
        )
        let items = builder.longPressMenuItems(state: state, actions: noopLongPressActions)
        let actions = flatActions(items)

        XCTAssertTrue(actions.contains(title: UserText.shareLinks(withCount: 1)))
        XCTAssertTrue(actions.contains(title: UserText.bookmarkSelectedTabs(withCount: 1)))
        XCTAssertTrue(actions.contains(title: UserText.tabSwitcherSelectTabs(withCount: 1)))
        XCTAssertTrue(actions.contains(title: UserText.closeTabs(withCount: 1)))
        XCTAssertTrue(actions.contains(title: UserText.tabSwitcherCloseOtherTabs(withCount: 2)))
    }

    @available(iOS 16, *)
    func testLongPressMenu_whenAskDuckAIIsAvailable_insertsItAfterSelectAndCallsItsAction() throws {
        let state = TabSwitcherLongPressMenuState(
            pressedCount: 1, totalCount: 3,
            pressedContainsWebPages: true, isEditing: false, title: "example.com", browsingMode: .normal
        )
        let offActions = flatActions(builder.longPressMenuItems(state: state, actions: noopLongPressActions))
        XCTAssertEqual(offActions.map(\.title), [
            UserText.shareLinks(withCount: 1),
            UserText.bookmarkSelectedTabs(withCount: 1),
            UserText.tabSwitcherSelectTabs(withCount: 1),
            UserText.closeTabs(withCount: 1),
            UserText.tabSwitcherCloseOtherTabs(withCount: 2),
        ])

        var askCount = 0
        var actions = noopLongPressActions!
        XCTAssertTrue(pixels.actualFireCalls.isEmpty)
        actions.onAskDuckAI = { askCount += 1 }
        let menu = builder.longPressMenu(state: state, actions: actions)
        let onActions = flatActions(menu.children)
        XCTAssertEqual(onActions.map(\.title), [
            UserText.shareLinks(withCount: 1),
            UserText.bookmarkSelectedTabs(withCount: 1),
            UserText.tabSwitcherSelectTabs(withCount: 1),
            UserText.actionAskAIChat,
            UserText.closeTabs(withCount: 1),
            UserText.tabSwitcherCloseOtherTabs(withCount: 2),
        ])
        XCTAssertEqual(askCount, 0)
        let askAction = try XCTUnwrap(onActions.first(withTitle: UserText.actionAskAIChat))
        askAction.performWithSender(nil, target: nil)
        XCTAssertEqual(askCount, 1)
        assertAskDuckAIPixels(["shown", "clicked"], surface: "tab_long_press")
    }

    func testLongPressMenu_homePageTab_hidesShareAndBookmarkButShowsSelect() {
        let state = TabSwitcherLongPressMenuState(
            pressedCount: 1, totalCount: 3,
            pressedContainsWebPages: false, isEditing: false, title: "", browsingMode: .normal
        )
        let items = builder.longPressMenuItems(state: state, actions: noopLongPressActions)
        let actions = flatActions(items)

        XCTAssertFalse(actions.contains(title: UserText.shareLinks(withCount: 1)))
        XCTAssertFalse(actions.contains(title: UserText.bookmarkSelectedTabs(withCount: 1)))
        // Select is available for home page tabs too — long-press is valid to enter selection mode
        XCTAssertTrue(actions.contains(title: UserText.tabSwitcherSelectTabs(withCount: 1)))
        XCTAssertTrue(actions.contains(title: UserText.closeTabs(withCount: 1)))
    }

    @available(iOS 16, *)
    func testLongPressMenu_whenSelectionDraftIsAvailable_showsAskDuckAIFirstAndCallsItsAction() throws {
        let state = TabSwitcherLongPressMenuState(
            pressedCount: 1, totalCount: 3,
            pressedContainsWebPages: true, isEditing: true, title: "example.com", browsingMode: .fire
        )
        var askCount = 0
        var actions = noopLongPressActions!
        actions.makeMultiSelectionAskDuckAIAction = { { askCount += 1 } }

        let menu = builder.longPressMenu(state: state, actions: actions)
        let items = flatActions(menu.children)
        XCTAssertEqual(items.map(\.title), [
            UserText.actionAskAIChat,
            UserText.shareLinks(withCount: 1),
            UserText.bookmarkSelectedTabs(withCount: 1),
            UserText.closeTabs(withCount: 1),
            UserText.tabSwitcherCloseOtherTabs(withCount: 2),
        ])
        XCTAssertEqual(askCount, 0)
        let askAction = try XCTUnwrap(items.first(withTitle: UserText.actionAskAIChat))
        askAction.performWithSender(nil, target: nil)
        XCTAssertEqual(askCount, 1)
        assertAskDuckAIPixels(["shown", "clicked"], surface: "select_mode_long_press", browsingMode: "fire")
    }

    func testLongPressMenu_whenSelectionDraftIsUnavailable_preservesExistingActions() {
        let state = TabSwitcherLongPressMenuState(
            pressedCount: 1, totalCount: 3,
            pressedContainsWebPages: true, isEditing: true, title: "example.com", browsingMode: .normal
        )
        let menu = builder.longPressMenu(state: state, actions: noopLongPressActions)
        XCTAssertTrue(pixels.actualFireCalls.isEmpty)

        XCTAssertEqual(flatActions(menu.children).map(\.title), [
            UserText.shareLinks(withCount: 1),
            UserText.bookmarkSelectedTabs(withCount: 1),
            UserText.closeTabs(withCount: 1),
            UserText.tabSwitcherCloseOtherTabs(withCount: 2),
        ])
    }

    func testLongPressMenu_outsideSelectionMode_preservesExistingActions() {
        let state = TabSwitcherLongPressMenuState(
            pressedCount: 1, totalCount: 3,
            pressedContainsWebPages: true, isEditing: false, title: "example.com", browsingMode: .normal
        )
        var actions = noopLongPressActions!
        actions.makeMultiSelectionAskDuckAIAction = { {} }

        let menu = builder.longPressMenu(state: state, actions: actions)
        XCTAssertTrue(pixels.actualFireCalls.isEmpty)

        XCTAssertEqual(flatActions(menu.children).map(\.title), [
            UserText.shareLinks(withCount: 1),
            UserText.bookmarkSelectedTabs(withCount: 1),
            UserText.tabSwitcherSelectTabs(withCount: 1),
            UserText.closeTabs(withCount: 1),
            UserText.tabSwitcherCloseOtherTabs(withCount: 2),
        ])
    }

    func testLongPressMenu_multipleTabsPressed_hidesSelectOption() {
        let state = TabSwitcherLongPressMenuState(
            pressedCount: 2, totalCount: 3,
            pressedContainsWebPages: true, isEditing: false, title: "2 tabs", browsingMode: .normal
        )
        let items = builder.longPressMenuItems(state: state, actions: noopLongPressActions)
        let actions = flatActions(items)

        XCTAssertFalse(actions.contains(title: UserText.tabSwitcherSelectTabs(withCount: 1)))
    }

    func testLongPressMenu_whenAllTabsPressed_hidesCloseOther() {
        let state = TabSwitcherLongPressMenuState(
            pressedCount: 3, totalCount: 3,
            pressedContainsWebPages: true, isEditing: false, title: "3 tabs", browsingMode: .normal
        )
        let items = builder.longPressMenuItems(state: state, actions: noopLongPressActions)
        let actions = flatActions(items)

        XCTAssertFalse(actions.contains(title: UserText.tabSwitcherCloseOtherTabs(withCount: 2)))
    }

    func testLongPressMenu_closeIsDestructive() {
        let state = TabSwitcherLongPressMenuState(
            pressedCount: 1, totalCount: 3,
            pressedContainsWebPages: false, isEditing: false, title: "", browsingMode: .normal
        )
        let items = builder.longPressMenuItems(state: state, actions: noopLongPressActions)
        let closeAction = flatActions(items).first(withTitle: UserText.closeTabs(withCount: 1))

        XCTAssertNotNil(closeAction)
        XCTAssertTrue(closeAction!.attributes.contains(.destructive))
    }

    // MARK: - Action wiring

    @available(iOS 16, *)
    func testMultiSelectMenu_onDeselectAllCalled() {
        var called = false
        let actions = TabSwitcherMultiSelectMenuActions(
            onDeselectAll: { called = true }, onSelectAll: {}, onShare: {},
            onBookmarkSelected: {}, onCloseOther: {}, onCloseSelected: {}, onBookmarkAll: {}
        )
        let state = TabSwitcherMultiSelectMenuState(
            selectedCount: 3, totalCount: 3,
            selectedContainsWebPages: false, allContainsWebPages: false, browsingMode: .normal
        )
        let items = builder.multiSelectionMenuItems(state: state, actions: actions)
        let deselectAction = flatActions(items).first(withTitle: UserText.deselectAllTabs)!
        deselectAction.performWithSender(nil, target: nil)

        XCTAssertTrue(called)
    }

    @available(iOS 16, *)
    func testLongPressMenu_onShareCalled() {
        var called = false
        let actions = TabSwitcherLongPressMenuActions(
            onShare: { called = true }, onBookmark: {}, onSelect: {}, onClose: {}, onCloseOther: {}
        )
        let state = TabSwitcherLongPressMenuState(
            pressedCount: 1, totalCount: 3,
            pressedContainsWebPages: true, isEditing: false, title: "", browsingMode: .normal
        )
        let items = builder.longPressMenuItems(state: state, actions: actions)
        let shareAction = flatActions(items).first(withTitle: UserText.shareLinks(withCount: 1))!
        shareAction.performWithSender(nil, target: nil)

        XCTAssertTrue(called)
    }

    // MARK: - Helpers

    private func assertAskDuckAIPixels(_ events: [String], surface: String, browsingMode: String = "normal", file: StaticString = #filePath, line: UInt = #line) {
        let calls = pixels.actualFireCalls
        XCTAssertEqual(calls.map { $0.pixel.name }, events.map { "tab_switcher_ask_duck_ai_\($0)" }, file: file, line: line)
        for call in calls {
            XCTAssertEqual(call.pixel.parameters, ["surface": surface, "browsing_mode": browsingMode], file: file, line: line)
            XCTAssertEqual(call.frequency, .dailyAndCount, file: file, line: line)
            XCTAssertTrue(call.includeAppVersionParameter, file: file, line: line)
        }
    }

    private func floatingMenuActions(selectedCount: Int,
                                     totalCount: Int = 3,
                                     selectedContainsWebPages: Bool,
                                     allContainsWebPages: Bool) -> [UIAction] {
        let state = TabSwitcherMultiSelectMenuState(
            selectedCount: selectedCount,
            totalCount: totalCount,
            selectedContainsWebPages: selectedContainsWebPages,
            allContainsWebPages: allContainsWebPages,
            shouldShowSelectionToggleActions: false,
            shouldShowCloseSelectedAction: false, browsingMode: .normal)
        return flatActions(builder.multiSelectionMenuItems(state: state, actions: noopMultiSelectActions))
    }

    /// Recursively collects all UIActions from a menu element tree.
    private func flatActions(_ elements: [UIMenuElement]) -> [UIAction] {
        elements.flatMap { element -> [UIAction] in
            if let action = element as? UIAction {
                return [action]
            } else if let menu = element as? UIMenu {
                return flatActions(menu.children)
            }
            return []
        }
    }
}

private extension Array where Element == UIAction {
    func contains(title: String) -> Bool {
        contains(where: { $0.title == title })
    }

    func first(withTitle title: String) -> UIAction? {
        first(where: { $0.title == title })
    }
}

// MARK: - TabSwitcherMultiSelectMenuState Tests

class TabSwitcherMultiSelectMenuStateTests: XCTestCase {

    // MARK: canShowDeselectAll

    func testWhenAllTabsSelectedThenCanShowDeselectAll() {
        let state = makeState(selectedCount: 3, totalCount: 3)
        XCTAssertTrue(state.canShowDeselectAll)
    }

    func testWhenNotAllTabsSelectedThenCannotShowDeselectAll() {
        let state = makeState(selectedCount: 2, totalCount: 3)
        XCTAssertFalse(state.canShowDeselectAll)
    }

    func testWhenNoTabsSelectedThenCannotShowDeselectAll() {
        let state = makeState(selectedCount: 0, totalCount: 3)
        XCTAssertFalse(state.canShowDeselectAll)
    }

    // MARK: canShowSelectAll

    func testWhenFewerThanAllSelectedThenCanShowSelectAll() {
        let state = makeState(selectedCount: 2, totalCount: 3)
        XCTAssertTrue(state.canShowSelectAll)
    }

    func testWhenNoTabsSelectedThenCanShowSelectAll() {
        let state = makeState(selectedCount: 0, totalCount: 3)
        XCTAssertTrue(state.canShowSelectAll)
    }

    func testWhenAllTabsSelectedThenCannotShowSelectAll() {
        let state = makeState(selectedCount: 3, totalCount: 3)
        XCTAssertFalse(state.canShowSelectAll)
    }

    // MARK: canShare / canAddBookmarks

    func testWhenSelectedContainsWebPagesThenCanShare() {
        let state = makeState(selectedContainsWebPages: true)
        XCTAssertTrue(state.canShare)
        XCTAssertTrue(state.canAddBookmarks)
    }

    func testWhenSelectedHasNoWebPagesThenCannotShare() {
        let state = makeState(selectedContainsWebPages: false)
        XCTAssertFalse(state.canShare)
        XCTAssertFalse(state.canAddBookmarks)
    }

    // MARK: canCloseOther

    func testWhenSomeSelectedAndOthersExistThenCanCloseOther() {
        let state = makeState(selectedCount: 2, totalCount: 3)
        XCTAssertTrue(state.canCloseOther)
    }

    func testWhenNoneSelectedThenCannotCloseOther() {
        let state = makeState(selectedCount: 0, totalCount: 3)
        XCTAssertFalse(state.canCloseOther)
    }

    func testWhenAllSelectedThenCannotCloseOther() {
        let state = makeState(selectedCount: 3, totalCount: 3)
        XCTAssertFalse(state.canCloseOther)
    }

    func testWhenOnlyOneTabAndItIsSelectedThenCannotCloseOther() {
        let state = makeState(selectedCount: 1, totalCount: 1)
        XCTAssertFalse(state.canCloseOther)
    }

    // MARK: canBookmarkAll

    func testWhenNoneSelectedAndAllHaveWebPagesThenCanBookmarkAll() {
        let state = makeState(selectedCount: 0, allContainsWebPages: true)
        XCTAssertTrue(state.canBookmarkAll)
    }

    func testWhenNoneSelectedButNoWebPagesThenCannotBookmarkAll() {
        let state = makeState(selectedCount: 0, allContainsWebPages: false)
        XCTAssertFalse(state.canBookmarkAll)
    }

    func testWhenSomeSelectedThenCannotBookmarkAll() {
        let state = makeState(selectedCount: 1, allContainsWebPages: true)
        XCTAssertFalse(state.canBookmarkAll)
    }

    // MARK: canClose

    func testWhenTabsSelectedThenCanClose() {
        let state = makeState(selectedCount: 1)
        XCTAssertTrue(state.canClose)
    }

    func testWhenNoneSelectedThenCannotClose() {
        let state = makeState(selectedCount: 0)
        XCTAssertFalse(state.canClose)
    }

    // MARK: hasAnyItems

    func testWhenNoTabsAndNothingSelectedThenHasNoItems() {
        let state = makeState(selectedCount: 0, totalCount: 0,
                              selectedContainsWebPages: false, allContainsWebPages: false)
        XCTAssertFalse(state.canShowSelectionMenu)
    }

    func testWhenTabsExistAndNothingSelectedThenHasItems() {
        // canShowSelectAll = true (0 < 3), canBookmarkAll depends on allContainsWebPages
        let state = makeState(selectedCount: 0, totalCount: 3,
                              selectedContainsWebPages: false, allContainsWebPages: false)
        XCTAssertTrue(state.canShowSelectionMenu) // canShowSelectAll is true
    }

    func testWhenAllTabsSelectedThenHasItems() {
        let state = makeState(selectedCount: 3, totalCount: 3,
                              selectedContainsWebPages: false, allContainsWebPages: false)
        XCTAssertTrue(state.canShowSelectionMenu) // canShowDeselectAll + canClose are true
    }

    // MARK: - Helpers

    private func makeState(selectedCount: Int = 0,
                           totalCount: Int = 5,
                           selectedContainsWebPages: Bool = false,
                           allContainsWebPages: Bool = false) -> TabSwitcherMultiSelectMenuState {
        TabSwitcherMultiSelectMenuState(
            selectedCount: selectedCount,
            totalCount: totalCount,
            selectedContainsWebPages: selectedContainsWebPages,
            allContainsWebPages: allContainsWebPages, browsingMode: .normal
        )
    }

}

// MARK: - TabSwitcherLongPressMenuState Tests

class TabSwitcherLongPressMenuStateTests: XCTestCase {

    // MARK: canShare / canAddBookmarks

    func testWhenPressedTabsContainWebPagesThenCanShare() {
        let state = makeState(pressedContainsWebPages: true)
        XCTAssertTrue(state.canShare)
        XCTAssertTrue(state.canAddBookmarks)
    }

    func testWhenPressedTabsHaveNoWebPagesThenCannotShare() {
        let state = makeState(pressedContainsWebPages: false)
        XCTAssertFalse(state.canShare)
        XCTAssertFalse(state.canAddBookmarks)
    }

    // MARK: canSelect

    func testWhenNotEditingAndSingleTabThenCanSelect() {
        let state = makeState(pressedCount: 1, isEditing: false)
        XCTAssertTrue(state.canSelect)
    }

    func testWhenNotEditingAndSingleHomePageTabThenCanSelect() {
        // Home page tabs can also enter selection mode via long-press
        let state = makeState(pressedCount: 1, pressedContainsWebPages: false, isEditing: false)
        XCTAssertTrue(state.canSelect)
    }

    func testWhenEditingThenCannotSelect() {
        let state = makeState(pressedCount: 1, isEditing: true)
        XCTAssertFalse(state.canSelect)
    }

    func testWhenMultipleTabsPressedThenCannotSelect() {
        let state = makeState(pressedCount: 2, isEditing: false)
        XCTAssertFalse(state.canSelect)
    }

    func testWhenEditingAndMultipleTabsThenCannotSelect() {
        let state = makeState(pressedCount: 2, isEditing: true)
        XCTAssertFalse(state.canSelect)
    }

    // MARK: canCloseOthers

    func testWhenFewerTabsPressedThanTotalThenCanCloseOthers() {
        let state = makeState(pressedCount: 1, totalCount: 3)
        XCTAssertTrue(state.canCloseOthers)
    }

    func testWhenAllTabsPressedThenCannotCloseOthers() {
        let state = makeState(pressedCount: 3, totalCount: 3)
        XCTAssertFalse(state.canCloseOthers)
    }

    // MARK: - Helpers

    private func makeState(pressedCount: Int = 1,
                           totalCount: Int = 5,
                           pressedContainsWebPages: Bool = false,
                           isEditing: Bool = false) -> TabSwitcherLongPressMenuState {
        TabSwitcherLongPressMenuState(
            pressedCount: pressedCount,
            totalCount: totalCount,
            pressedContainsWebPages: pressedContainsWebPages,
            isEditing: isEditing,
            title: "", browsingMode: .normal
        )
    }

}
