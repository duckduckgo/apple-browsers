//
//  SelectionToolbarMenus.swift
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
import Combine
import DesignResourcesKit
import DesignResourcesKitIcons
import SwiftUI

/// A line in one of the selection toolbar's menus.
enum SelectionToolbarMenuEntry: Identifiable {

    struct Row: Identifiable {
        let id: String
        let title: String
        let icon: NSImage?
        /// Non-empty: the row opens these beside it instead of running.
        let choices: [SelectionActionItem]
        let perform: @MainActor () -> Void
    }

    case row(Row)
    case separator

    var id: String {
        switch self {
        case .row(let row): row.id
        case .separator: "separator"
        }
    }

    /// An action's choices, each running the action with its own.
    @MainActor
    static func choices(_ choices: [SelectionActionItem], in model: SelectionToolbarViewModel) -> [SelectionToolbarMenuEntry] {
        choices.map { choice in
            .row(Row(id: choice.id, title: choice.title, icon: nil, choices: [], perform: { model.run(choice) }))
        }
    }

    /// The "More" menu: the actions that didn't fit on the bar, then the toolbar's own options.
    @MainActor
    static func more(in model: SelectionToolbarViewModel) -> [SelectionToolbarMenuEntry] {
        var entries: [SelectionToolbarMenuEntry] = model.overflowActions.map { item in
            .row(Row(id: item.id, title: item.title, icon: SelectionSkillIcons.image(named: item.iconName), choices: item.choices,
                     perform: { model.run(item) }))
        }
        if !entries.isEmpty {
            entries.append(.separator)
        }
        entries.append(.row(Row(id: "hide-tools", title: UserText.selectionToolbarHideTools, icon: DesignSystemImages.Glyphs.Size16.eyeClosed,
                                choices: [], perform: { model.hideTools() })))
        entries.append(.row(Row(id: "open-settings", title: UserText.selectionToolbarOpenAISettings,
                                icon: DesignSystemImages.Glyphs.Size16.aiChatSettings, choices: [], perform: { model.openSettings() })))
        return entries
    }
}

/// The selection toolbar's menus: choices and the "More" menu open on hover, as Windows' do, in panels of their own
/// below their button (above it without room below), and close shortly after the pointer leaves both.
@MainActor
final class SelectionToolbarMenus: ObservableObject {

    /// Long enough for the pointer to cross the gap between a button and its menu.
    static let closeDelay: TimeInterval = 0.25
    /// In line with the button's start, clear of the bar below it.
    private static let menuOffset = CGVector(dx: 0, dy: 8)
    /// The rows' padding plus a gap from the menu's edge, with the submenu's first row level with its row.
    private static let submenuOffset = CGVector(dx: 8, dy: -4)

    /// The toolbar button whose menu is open, which shows as pressed.
    @Published private(set) var activeButton: String?

    /// The toolbar this opens menus for.
    weak var model: SelectionToolbarViewModel?
    weak var toolbarPanel: NSWindow?

    private var menu: SelectionToolbarPanel?
    private var submenu: SelectionToolbarPanel?
    private var submenuRow: String?
    private var closeTimer: AnyCancellable?

    /// Opens `entries` under the toolbar button `button`, unless its menu is already open.
    func open(_ entries: @autoclosure () -> [SelectionToolbarMenuEntry], for button: String, anchor: NSRect) {
        keepOpen()
        guard activeButton != button, let model else { return }
        closeAll()
        menu = present(entries(), isSubmenu: false, model: model) { size, screen in
            SelectionMenuPlacement.below(menu: size, anchor: anchor, offset: Self.menuOffset, in: screen)
        }
        activeButton = button
    }

    /// Opens `choices` beside the menu row `row`.
    func openSubmenu(_ choices: @autoclosure () -> [SelectionToolbarMenuEntry], for row: String, anchor: NSRect) {
        keepOpen()
        guard submenuRow != row, let model else { return }
        hideSubmenu()
        submenu = present(choices(), isSubmenu: true, model: model) { size, screen in
            SelectionMenuPlacement.beside(menu: size, anchor: anchor, offset: Self.submenuOffset, in: screen)
        }
        submenuRow = row
    }

    func hideSubmenu() {
        release(submenu)
        submenu = nil
        submenuRow = nil
    }

    func closeSoon() {
        closeTimer = Timer.publish(every: Self.closeDelay, on: .main, in: .common)
            .autoconnect()
            .first()
            .sink { [weak self] _ in self?.closeAll() }
    }

    func keepOpen() {
        closeTimer = nil
    }

    func closeAll() {
        closeTimer = nil
        hideSubmenu()
        release(menu)
        menu = nil
        if activeButton != nil {
            activeButton = nil
        }
    }

    /// A row's click can close its own menu, so the panel goes once that click is done.
    private func release(_ panel: SelectionToolbarPanel?) {
        guard let panel else { return }
        panel.hide()
        DispatchQueue.main.async { withExtendedLifetime(panel) {} }
    }

    private func present(_ entries: [SelectionToolbarMenuEntry],
                         isSubmenu: Bool,
                         model: SelectionToolbarViewModel,
                         frame: (CGSize, CGRect) -> CGRect) -> SelectionToolbarPanel? {
        guard let toolbarPanel, let screen = toolbarPanel.screen ?? NSScreen.main else { return nil }
        let panel = SelectionToolbarPanel()
        let content = SelectionToolbarHostingView(rootView: SelectionToolbarMenuView(entries: entries, isSubmenu: isSubmenu, menus: self, model: model))
        panel.contentView = content
        let size = content.fittingSize
        panel.show(at: frame(size, screen.visibleFrame), above: toolbarPanel)
        return panel
    }
}

/// One of the selection toolbar's menus.
struct SelectionToolbarMenuView: View {

    let entries: [SelectionToolbarMenuEntry]
    let isSubmenu: Bool
    let menus: SelectionToolbarMenus
    let model: SelectionToolbarViewModel

    @ObservedObject private var themeManager: ThemeManager = NSApp.delegateTyped.themeManager

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(entries) { entry in
                switch entry {
                case .row(let row):
                    SelectionToolbarMenuRowView(row: row, isSubmenu: isSubmenu, menus: menus, model: model)
                case .separator:
                    Rectangle()
                        .fill(color(.containerBorderPrimary))
                        .frame(height: 1)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                }
            }
        }
        .padding(SelectionToolbarMetrics.menuPadding)
        .frame(minWidth: SelectionToolbarMetrics.menuMinWidth, alignment: .leading)
        .fixedSize()
        .background(
            RoundedRectangle(cornerRadius: SelectionToolbarMetrics.menuCornerRadius, style: .continuous)
                .fill(color(.surfaceTertiary))
        )
        .overlay(
            RoundedRectangle(cornerRadius: SelectionToolbarMetrics.menuCornerRadius, style: .continuous)
                .strokeBorder(color(.containerBorderPrimary), lineWidth: 1)
        )
        .background(SelectionToolbarHoverArea { isInside in
            if isInside {
                menus.keepOpen()
            } else {
                menus.closeSoon()
            }
        })
        .environment(\.designSystemPalette, themeManager.designColorPalette)
    }

    private func color(_ color: DesignSystemColor) -> Color {
        Color(designSystemColor: color, palette: themeManager.designColorPalette)
    }
}

private struct SelectionToolbarMenuRowView: View {

    let row: SelectionToolbarMenuEntry.Row
    let isSubmenu: Bool
    let menus: SelectionToolbarMenus
    let model: SelectionToolbarViewModel

    @State private var isHovered = false
    @State private var anchor = SelectionToolbarAnchor()
    @Environment(\.designSystemPalette) private var palette

    var body: some View {
        Button(action: pick) {
            HStack(spacing: 0) {
                if let icon = row.icon {
                    Image(nsImage: icon)
                        .renderingMode(.template)
                        .foregroundColor(color(.iconsPrimary))
                        .frame(width: SelectionToolbarMetrics.iconSize, height: SelectionToolbarMetrics.iconSize)
                        .padding(.trailing, 8)
                }
                Text(row.title)
                    .font(.system(size: SelectionToolbarMetrics.labelSize))
                    .foregroundColor(color(.textPrimary))
                    .lineLimit(1)
                Spacer(minLength: 8)
                if !row.choices.isEmpty {
                    Image(nsImage: DesignSystemImages.Glyphs.Size16.chevronMediumRight)
                        .renderingMode(.template)
                        .foregroundColor(color(.iconsPrimary))
                        .frame(width: SelectionToolbarMetrics.iconSize, height: SelectionToolbarMetrics.iconSize)
                }
            }
            .padding(.horizontal, 12)
            .frame(maxWidth: .infinity, minHeight: SelectionToolbarMetrics.menuRowHeight, maxHeight: SelectionToolbarMetrics.menuRowHeight,
                   alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: SelectionToolbarMetrics.menuRowCornerRadius, style: .continuous)
                    .fill(isHovered ? color(.controlsFillPrimary) : .clear)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .focusable(false)
        .background(SelectionToolbarHoverArea(anchor: anchor) { isInside in
            isHovered = isInside
            guard isInside else { return }
            if !row.choices.isEmpty {
                openChoices()
            } else if !isSubmenu {
                menus.hideSubmenu()
            }
        })
        .accessibilityLabel(row.title)
    }

    /// An entry with choices opens them beside it; the others run.
    private func pick() {
        guard row.choices.isEmpty else {
            openChoices()
            return
        }
        // A click the toolbar ignores leaves the menu open, so it's clear nothing happened.
        guard model.allowsClicks else { return }
        menus.closeAll()
        row.perform()
    }

    private func openChoices() {
        menus.openSubmenu(SelectionToolbarMenuEntry.choices(row.choices, in: model), for: row.id, anchor: anchor.screenFrame)
    }

    private func color(_ color: DesignSystemColor) -> Color {
        Color(designSystemColor: color, palette: palette)
    }
}
