//
//  TabSidebarModel.swift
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

import SwiftUI

/// One tab as the sidebar draws it. The host builds `favicon` from its platform image.
public struct TabSidebarItem: Identifiable, Equatable {

    public enum AudioState: Equatable {
        case playing
        case muted
    }

    public let id: String
    public var title: String
    public var favicon: Image?
    public var isLoading: Bool
    public var audio: AudioState?

    public init(id: String, title: String, favicon: Image? = nil, isLoading: Bool = false, audio: AudioState? = nil) {
        self.id = id
        self.title = title
        self.favicon = favicon
        self.isLoading = isLoading
        self.audio = audio
    }
}

public struct TabSidebarContent: Equatable {
    public var pinned: [TabSidebarItem]
    public var tabs: [TabSidebarItem]
    public var selectedID: TabSidebarItem.ID?

    public init(pinned: [TabSidebarItem] = [], tabs: [TabSidebarItem] = [], selectedID: TabSidebarItem.ID? = nil) {
        self.pinned = pinned
        self.tabs = tabs
        self.selectedID = selectedID
    }
}

/// `.compact` is Safari's icon rail: favicons only, close and mute move to the context menu.
public enum TabSidebarLayout: Equatable {
    case expanded
    case compact
}

public enum TabSidebarAction: Equatable {
    case select(TabSidebarItem.ID)
    case close(TabSidebarItem.ID)
    /// `toIndex` is the item's index in `tabs` after the move.
    case move(TabSidebarItem.ID, toIndex: Int)
    case newTab
    case toggleMute(TabSidebarItem.ID)
}

public struct TabSidebarMenuItem {

    enum Kind {
        case button(title: String, image: Image?, role: ButtonRole?, isEnabled: Bool, action: () -> Void)
        case toggle(title: String, isOn: Bool, action: () -> Void)
        case divider
    }

    let kind: Kind

    public static func button(_ title: String,
                              image: Image? = nil,
                              role: ButtonRole? = nil,
                              isEnabled: Bool = true,
                              action: @escaping () -> Void) -> TabSidebarMenuItem {
        TabSidebarMenuItem(kind: .button(title: title, image: image, role: role, isEnabled: isEnabled, action: action))
    }

    /// A checkable item; `action` flips it.
    public static func toggle(_ title: String, isOn: Bool, action: @escaping () -> Void) -> TabSidebarMenuItem {
        TabSidebarMenuItem(kind: .toggle(title: title, isOn: isOn, action: action))
    }

    public static var divider: TabSidebarMenuItem {
        TabSidebarMenuItem(kind: .divider)
    }
}

/// User-facing text the host localizes; the component owns no strings.
public struct TabSidebarStrings {
    public let newTab: String
    public let closeTab: String
    public let muteTab: String
    public let unmuteTab: String
    public let moveUp: String
    public let moveDown: String
    public let pinnedTabs: String
    public let untitled: String

    public init(newTab: String,
                closeTab: String,
                muteTab: String,
                unmuteTab: String,
                moveUp: String,
                moveDown: String,
                pinnedTabs: String,
                untitled: String) {
        self.newTab = newTab
        self.closeTab = closeTab
        self.muteTab = muteTab
        self.unmuteTab = unmuteTab
        self.moveUp = moveUp
        self.moveDown = moveDown
        self.pinnedTabs = pinnedTabs
        self.untitled = untitled
    }
}

/// The row above the list on macOS, where the traffic lights hold the top corner: the sidebar toggle,
/// and a menu of sidebar options beside it while the sidebar is open.
public struct TabSidebarToolbar {
    public let toggleLabel: String
    /// Which way the toggle points: open shows the close glyph, a rail or peek shows the open glyph.
    public let isDocked: Bool
    public let toggle: () -> Void
    public let menuLabel: String
    public let menu: () -> [TabSidebarMenuItem]

    public init(toggleLabel: String,
                isDocked: Bool,
                toggle: @escaping () -> Void,
                menuLabel: String,
                menu: @escaping () -> [TabSidebarMenuItem]) {
        self.toggleLabel = toggleLabel
        self.isDocked = isDocked
        self.toggle = toggle
        self.menuLabel = menuLabel
        self.menu = menu
    }
}

/// The host owns tab state: it applies each action and writes the result back to `content`.
@MainActor
public final class TabSidebarModel: ObservableObject {

    @Published public var content: TabSidebarContent
    public var handler: (TabSidebarAction) -> Void
    /// Called while rows render; keep it cheap.
    public var contextMenu: (TabSidebarItem.ID) -> [TabSidebarMenuItem]

    public init(content: TabSidebarContent = TabSidebarContent(),
                handler: @escaping (TabSidebarAction) -> Void = { _ in },
                contextMenu: @escaping (TabSidebarItem.ID) -> [TabSidebarMenuItem] = { _ in [] }) {
        self.content = content
        self.handler = handler
        self.contextMenu = contextMenu
    }

    public func send(_ action: TabSidebarAction) {
        handler(action)
    }

    func moveUp(_ id: TabSidebarItem.ID) {
        guard let index = content.tabs.firstIndex(where: { $0.id == id }), index > 0 else { return }
        send(.move(id, toIndex: index - 1))
    }

    func moveDown(_ id: TabSidebarItem.ID) {
        guard let index = content.tabs.firstIndex(where: { $0.id == id }), index < content.tabs.count - 1 else { return }
        send(.move(id, toIndex: index + 1))
    }

    /// `gap` is an insertion point in `tabs`, from 0 (above the first row) to `tabs.count` (below the last).
    func drop(_ id: TabSidebarItem.ID, atGap gap: Int) {
        guard let source = content.tabs.firstIndex(where: { $0.id == id }),
              let destination = TabSidebarReorder.destinationIndex(movingFrom: source, toGap: gap, count: content.tabs.count) else { return }
        send(.move(id, toIndex: destination))
    }
}
