//
//  TabSidebarToolbarOverflow.swift
//  DuckDuckGo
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

import CoreGraphics

/// The address bar row's controls that can move into the More (⋯) menu when the row is too narrow beside the iPad tabs
/// sidebar. Back, Bookmarks and the browsing menu always stay.
enum TabSidebarToolbarControl: CaseIterable, Hashable {
    case reload
    case fire
    case duckAI
    case forward

    /// First to go first.
    static let overflowOrder: [TabSidebarToolbarControl] = [.forward, .duckAI, .fire, .reload]

    /// The More menu lists them in toolbar order.
    static let menuOrder: [TabSidebarToolbarControl] = [.reload, .fire, .duckAI, .forward]
}

extension TabSidebarToolbarControl {

    /// Forward and Reload follow Back; the lent Fire and Duck.ai buttons trail the field with More.
    var isLeading: Bool { self == .forward || self == .reload }
}

/// Decides which controls leave the row so the address field keeps its minimum width between the two button groups.
struct TabSidebarToolbarOverflow: Equatable {

    /// The shield, about 20 characters of a URL at the field's 17pt font (~8pt each) and the field's inline Share and
    /// Duck.ai buttons: 24 + 160 + 2 × 36 plus its 24pt of insets.
    static let minimumFieldWidth: CGFloat = 280

    let rowWidth: CGFloat
    /// Each side's width that can't move: its margin, its buttons that always stay and its gap to the field.
    let leadingFixedWidth: CGFloat
    let trailingFixedWidth: CGFloat
    /// Widths of the overflowable controls the row shows now; absent ones aren't in the row.
    let controlWidths: [TabSidebarToolbarControl: CGFloat]
    /// The gap the button groups put before each button.
    let buttonSpacing: CGFloat
    let moreButtonWidth: CGFloat
    var minimumFieldWidth: CGFloat = Self.minimumFieldWidth

    /// The field's width once `moved` have left the row.
    func fieldWidth(moving moved: Set<TabSidebarToolbarControl>) -> CGFloat {
        let inline = controlWidths.filter { !moved.contains($0.key) }
        let leading = leadingFixedWidth + inline.filter { $0.key.isLeading }.values.reduce(0) { $0 + $1 + buttonSpacing }
        var trailing = trailingFixedWidth + inline.filter { !$0.key.isLeading }.values.reduce(0) { $0 + $1 + buttonSpacing }
        if !moved.isEmpty {
            trailing += moreButtonWidth + buttonSpacing
        }
        return rowWidth - leading - trailing
    }

    /// The controls that move into the More menu, in menu order; empty when everything fits and More stays hidden.
    var overflowed: [TabSidebarToolbarControl] {
        var moved = Set<TabSidebarToolbarControl>()
        for control in TabSidebarToolbarControl.overflowOrder where fieldWidth(moving: moved) < minimumFieldWidth {
            guard controlWidths[control] != nil else { continue }
            moved.insert(control)
        }
        return TabSidebarToolbarControl.menuOrder.filter(moved.contains)
    }

    var showsMoreButton: Bool { !overflowed.isEmpty }
}
