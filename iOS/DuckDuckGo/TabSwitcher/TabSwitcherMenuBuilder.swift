//
//  TabSwitcherMenuBuilder.swift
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

import UIKit
import AppTelemetry
import DesignResourcesKitIcons
import PixelKit

// MARK: - State

struct TabSwitcherMultiSelectMenuState {
    let selectedCount: Int
    let totalCount: Int
    let selectedContainsWebPages: Bool
    let allContainsWebPages: Bool
    var shouldShowSelectionToggleActions = true
    var shouldShowCloseSelectedAction = true
    var browsingMode: BrowsingMode = .normal

    var canShowDeselectAll: Bool { shouldShowSelectionToggleActions && selectedCount > 0 && selectedCount == totalCount }
    var canShowSelectAll: Bool { shouldShowSelectionToggleActions && selectedCount < totalCount }
    var canShare: Bool { selectedContainsWebPages }
    var canAddBookmarks: Bool { selectedContainsWebPages }
    var canCloseOther: Bool { selectedCount > 0 && selectedCount < totalCount }
    var canBookmarkAll: Bool { selectedCount == 0 && allContainsWebPages }
    var canClose: Bool { shouldShowCloseSelectedAction && selectedCount > 0 }

    var canShowSelectionMenu: Bool {
        canShowDeselectAll || canShowSelectAll || canShare || canAddBookmarks ||
        canCloseOther || canBookmarkAll || canClose
    }
}

struct TabSwitcherLongPressMenuState {
    let pressedCount: Int
    let totalCount: Int
    let pressedContainsWebPages: Bool
    let isEditing: Bool
    let title: String
    var browsingMode: BrowsingMode = .normal

    var canShare: Bool { pressedContainsWebPages }
    var canAddBookmarks: Bool { pressedContainsWebPages }
    // Show "Select" for any single tab when not already in selection mode.
    // The "not if it's the home page in selection mode" comment in the original code referred
    // to hiding the option when isEditing is already true — covered by !isEditing.
    // See: https://app.asana.com/0/1209499866654340/1209424833903137
    // See: https://app.asana.com/0/1209499866654340/1209424833902043
    // See: https://app.asana.com/0/1209499866654340/1209503836757555
    var canSelect: Bool { !isEditing && pressedCount == 1 }
    var canCloseOthers: Bool { pressedCount < totalCount }
}

// MARK: - Actions

struct TabSwitcherMultiSelectMenuActions {
    var onDeselectAll: () -> Void
    var onSelectAll: () -> Void
    var onShare: () -> Void
    var onBookmarkSelected: () -> Void
    var onCloseOther: () -> Void
    var onCloseSelected: () -> Void
    var onBookmarkAll: () -> Void
    var makeAskDuckAIAction: () -> (() -> Void)? = { nil }
}

struct TabSwitcherLongPressMenuActions {
    var onShare: () -> Void
    var onBookmark: () -> Void
    var makeMultiSelectionAskDuckAIAction: () -> (() -> Void)? = { nil }
    var onSelect: () -> Void
    var onClose: () -> Void
    var onCloseOther: () -> Void
    var onAskDuckAI: (() -> Void)?
}

struct TabSwitcherEditMenuActions {
    var onEnterSelectMode: () -> Void
    var onCloseAll: () -> Void
}

// MARK: - Protocol

protocol TabSwitcherMenuBuilding {
    func multiSelectionMenu(state: TabSwitcherMultiSelectMenuState,
                            actions: TabSwitcherMultiSelectMenuActions) -> UIMenu
    func editMenu(actions: TabSwitcherEditMenuActions) -> UIMenu
    func longPressMenu(state: TabSwitcherLongPressMenuState,
                       actions: TabSwitcherLongPressMenuActions) -> UIMenu
}

// MARK: - Default Implementation

class DefaultTabSwitcherMenuBuilder: TabSwitcherMenuBuilding {

    private let pixelFiring: PixelFiring?

    init(pixelFiring: PixelFiring? = PixelKit.shared) {
        self.pixelFiring = pixelFiring
    }

    func multiSelectionMenu(state: TabSwitcherMultiSelectMenuState,
                            actions: TabSwitcherMultiSelectMenuActions) -> UIMenu {
        let deferredElement = UIDeferredMenuElement.uncached { [self] completion in
            PixelKit.fire(Pixel.Event.tabSwitcherSelectModeMenuClicked)
            completion(multiSelectionMenuItems(state: state, actions: actions))
        }
        return UIMenu(title: "", children: [deferredElement])
    }

    func editMenu(actions: TabSwitcherEditMenuActions) -> UIMenu {
        let items = editMenuItems(actions: actions)
        let deferredElement = UIDeferredMenuElement.uncached { completion in
            PixelKit.fire(Pixel.Event.tabSwitcherEditMenuClicked)
            completion(items)
        }
        return UIMenu(children: [deferredElement])
    }

    func longPressMenu(state: TabSwitcherLongPressMenuState,
                       actions: TabSwitcherLongPressMenuActions) -> UIMenu {
        return UIMenu(title: state.title, children: longPressMenuItems(state: state, actions: actions))
    }

    // MARK: - Internal item builders (exposed for testing)

    func multiSelectionMenuItems(state: TabSwitcherMultiSelectMenuState,
                                 actions: TabSwitcherMultiSelectMenuActions) -> [UIMenuElement] {
        var items: [UIMenuElement] = [
            UIMenu(title: "", options: .displayInline, children: [
                state.canShowDeselectAll ? action(UserText.deselectAllTabs,
                                                  DesignSystemImages.Glyphs.Size16.checkCircle,
                                                  actions.onDeselectAll) : nil,
                state.canShowSelectAll ? action(UserText.selectAllTabs,
                                                DesignSystemImages.Glyphs.Size16.checkCircle,
                                                actions.onSelectAll) : nil,
            ].compactMap { $0 }),

            UIMenu(title: "", options: .displayInline, children: [
                state.canAddBookmarks ? action(UserText.bookmarkSelectedTabs(withCount: state.selectedCount),
                                               DesignSystemImages.Glyphs.Size16.bookmarkAll,
                                               actions.onBookmarkSelected) : nil,
                state.canShare ? action(UserText.shareLinks(withCount: state.selectedCount),
                                        DesignSystemImages.Glyphs.Size16.shareApple,
                                        actions.onShare) : nil,
            ].compactMap { $0 }),

            UIMenu(title: "", options: .displayInline, children: [
                // Always use plural here
                state.canCloseOther ? destructive(UserText.tabSwitcherCloseOtherTabs(withCount: 2),
                                                  DesignSystemImages.Glyphs.Size16.tabCloseAlt,
                                                  actions.onCloseOther) : nil,
            ].compactMap { $0 }),

            UIMenu(title: "", options: .displayInline, children: [
                state.canClose ? destructive(UserText.closeTabs(withCount: state.selectedCount),
                                             imageForCloseTabs(state.selectedCount),
                                             actions.onCloseSelected,
                                             accessibilityIdentifier: "TabSwitcher.Menu.CloseSelected") : nil,
            ].compactMap { $0 }),

            UIMenu(title: "", options: .displayInline, children: [
                state.canBookmarkAll ? action(UserText.tabSwitcherBookmarkAllTabs,
                                              DesignSystemImages.Glyphs.Size16.bookmarkAll,
                                              actions.onBookmarkAll,
                                              accessibilityIdentifier: "TabSwitcher.Menu.BookmarkAll") : nil,
            ].compactMap { $0 }),
        ]
        if let onAskDuckAI = actions.makeAskDuckAIAction() {
            let item = askDuckAIAction(surface: .more, browsingMode: state.browsingMode, handler: onAskDuckAI)
            items.insert(UIMenu(title: "", options: .displayInline, children: [item]), at: 0)
        }
        return items
    }

    func editMenuItems(actions: TabSwitcherEditMenuActions) -> [UIMenuElement] {
        return [
            // Force plural version - this really means "switch to select tabs mode"
            action(UserText.tabSwitcherSelectTabs(withCount: 2),
                   DesignSystemImages.Glyphs.Size16.checkCircle,
                   actions.onEnterSelectMode,
                   accessibilityIdentifier: "TabSwitcher.Menu.SelectTabs"),

            UIMenu(title: "", options: [.displayInline], children: [
                destructive(UserText.closeAllTabs,
                            DesignSystemImages.Glyphs.Size16.tabCloseAlt,
                            actions.onCloseAll),
            ]),
        ]
    }

    func longPressMenuItems(state: TabSwitcherLongPressMenuState,
                            actions: TabSwitcherLongPressMenuActions) -> [UIMenuElement] {
        let onAskDuckAI = state.isEditing ? actions.makeMultiSelectionAskDuckAIAction() : nil
        return [
            UIMenu(title: "", options: .displayInline, children: [
                onAskDuckAI.map { askDuckAIAction(surface: .selectModeLongPress, browsingMode: state.browsingMode, handler: $0) },
                state.canShare ? action(UserText.shareLinks(withCount: state.pressedCount),
                                        DesignSystemImages.Glyphs.Size16.shareApple,
                                        actions.onShare) : nil,
                state.canAddBookmarks ? action(UserText.bookmarkSelectedTabs(withCount: state.pressedCount),
                                               DesignSystemImages.Glyphs.Size16.bookmarkAdd,
                                               actions.onBookmark) : nil,
                state.canSelect ? action(UserText.tabSwitcherSelectTabs(withCount: 1),
                                         DesignSystemImages.Glyphs.Size16.checkCircle,
                                         actions.onSelect,
                                         accessibilityIdentifier: "TabSwitcher.Menu.SelectTab") : nil,
                actions.onAskDuckAI.map { askDuckAIAction(surface: .tabLongPress, browsingMode: state.browsingMode, handler: $0) },
            ].compactMap { $0 }),

            UIMenu(title: "", options: .displayInline, children: [
                destructive(UserText.closeTabs(withCount: state.pressedCount),
                            imageForCloseTabs(state.pressedCount),
                            actions.onClose),
            ]),

            UIMenu(title: "", options: .displayInline, children: [
                // Always use plural here
                state.canCloseOthers ? destructive(UserText.tabSwitcherCloseOtherTabs(withCount: 2),
                                                   imageForCloseTabs(2),
                                                   actions.onCloseOther) : nil,
            ].compactMap { $0 }),
        ].compactMap { $0 }
    }

    private func askDuckAIAction(surface: TabSwitcherAskDuckAIPixel.Surface,
                                 browsingMode: BrowsingMode,
                                 handler: @escaping () -> Void) -> UIAction {
        pixelFiring?.fire(TabSwitcherAskDuckAIPixel.shown(surface: surface, browsingMode: browsingMode), frequency: .dailyAndCount)
        return action(UserText.actionAskAIChat, DesignSystemImages.Glyphs.Size16.aiChat, { [pixelFiring] in
            pixelFiring?.fire(TabSwitcherAskDuckAIPixel.clicked(surface: surface, browsingMode: browsingMode), frequency: .dailyAndCount)
            handler()
        }, accessibilityIdentifier: "TabSwitcher.Menu.AskDuckAI")
    }

    private func imageForCloseTabs(_ count: Int) -> UIImage {
        return count < 2 ?
            DesignSystemImages.Glyphs.Size16.closeOutline :
            DesignSystemImages.Glyphs.Size16.tabCloseAlt
    }

    private func action(_ title: String,
                        _ image: UIImage? = nil,
                        _ handler: @escaping () -> Void,
                        accessibilityIdentifier: String? = nil) -> UIAction {
        let action = UIAction(title: title, image: image) { _ in handler() }
        if let accessibilityIdentifier {
            action.accessibilityIdentifier = accessibilityIdentifier
        }
        return action
    }

    private func destructive(_ title: String, _ image: UIImage, _ handler: @escaping () -> Void, accessibilityIdentifier: String? = nil) -> UIAction {
        let action = UIAction(title: title, image: image, attributes: .destructive) { _ in handler() }
        if let accessibilityIdentifier {
            action.accessibilityIdentifier = accessibilityIdentifier
        }
        return action
    }
}
