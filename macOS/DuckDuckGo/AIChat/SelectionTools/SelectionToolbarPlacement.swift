//
//  SelectionToolbarPlacement.swift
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
import Foundation

/// Where the selection toolbar sits against its selection.
enum SelectionToolbarSide: Equatable {
    case above
    case below
    /// Floating over a selection that runs past the bottom of the viewport.
    case overSelection
}

/// Where the selection toolbar goes over the web view, in points from the web view's top-left. A port of the Windows
/// browser's placement, so both browsers put the toolbar in the same place.
enum SelectionToolbarPlacement {

    struct Position: Equatable {
        let topLeft: CGPoint
        let isVisible: Bool
        let side: SelectionToolbarSide
    }

    static let viewportMargin: CGFloat = 8
    static let selectionGap: CGFloat = 8
    /// Further off the bottom edge than the margin when floating over a selection, clear of the hovered-link tooltip.
    static let pinnedLift: CGFloat = 30

    /// The selection in the web view's points. CSS pixels times the page's device pixel ratio are device pixels, which
    /// the window's backing scale turns into points; together that's the page's zoom.
    static func rectInPoints(_ selection: SelectionRect, devicePixelRatio: Double, backingScaleFactor: CGFloat) -> CGRect {
        let scale = devicePixelRatio / backingScaleFactor
        return CGRect(x: selection.left * scale,
                      y: selection.top * scale,
                      width: (selection.right - selection.left) * scale,
                      height: (selection.bottom - selection.top) * scale)
    }

    /// Just above the selection, left-aligned with it. A selection at the top of the viewport gets the toolbar below
    /// it; one that runs past the bottom gets it floating over the selection near the bottom of the viewport. Not
    /// visible while the selection is scrolled out of view.
    ///
    /// - Parameter side: The side the toolbar took when it was shown, kept as the page scrolls: a toolbar that switched
    ///   sides as its selection neared the edge would jump across the text, so it goes out of view instead once its
    ///   side no longer fits.
    static func position(of selection: CGRect, toolbar: CGSize, viewport: CGSize, keeping side: SelectionToolbarSide? = nil) -> Position {
        let above = selection.minY - selectionGap - toolbar.height
        let below = selection.maxY + selectionGap
        let fitsAbove = above >= viewportMargin
        let fitsBelow = below + toolbar.height <= viewport.height - viewportMargin
        let chosen = side ?? {
            if selection.maxY > viewport.height { return .overSelection }
            if fitsAbove { return .above }
            if fitsBelow { return .below }
            return .overSelection
        }()

        let top: CGFloat
        let fits: Bool
        switch chosen {
        case .above: (top, fits) = (above, fitsAbove)
        case .below: (top, fits) = (below, fitsBelow)
        case .overSelection: (top, fits) = (viewport.height - viewportMargin - pinnedLift - toolbar.height, true)
        }

        let topLeft = CGPoint(x: clamp(selection.minX, viewportMargin, viewport.width - toolbar.width - viewportMargin).rounded(),
                              y: clamp(top, viewportMargin, viewport.height - toolbar.height - viewportMargin).rounded())
        return Position(topLeft: topLeft, isVisible: fits && selection.maxY > 0 && selection.minY < viewport.height, side: chosen)
    }

    /// A viewport narrower than the toolbar pins it to the start rather than trapping.
    private static func clamp(_ value: CGFloat, _ minimum: CGFloat, _ maximum: CGFloat) -> CGFloat {
        max(minimum, min(value, maximum))
    }
}

/// Where the selection toolbar's menus open against their anchor, in screen coordinates: on the preferred side, else on
/// the other side, always clear of the anchor so the pointer never leaves the anchor for the menu by accident and the
/// menu doesn't flicker (Windows #9906).
enum SelectionMenuPlacement {

    /// Below the anchor, else above it, slid along the screen's width to stay on it.
    /// - Parameter offset: From the anchor's bottom-left to the menu's top-left below it. Above it, the same gap
    ///   separates the menu from the anchor's top.
    static func below(menu: CGSize, anchor: CGRect, offset: CGVector, in screen: CGRect) -> CGRect {
        let x = anchor.minX + offset.dx
        let below = CGRect(x: x, y: anchor.minY - offset.dy - menu.height, width: menu.width, height: menu.height)
        let above = CGRect(x: x, y: anchor.maxY + offset.dy, width: menu.width, height: menu.height)
        let chosen = below.minY >= screen.minY || above.maxY > screen.maxY ? below : above
        return chosen.offsetBy(dx: slide(chosen.minX, chosen.maxX, into: screen.minX, screen.maxX), dy: 0)
    }

    /// Right of the anchor, else left of it, slid along the screen's height to stay on it.
    /// - Parameter offset: From the anchor's top-right to the menu's top-left right of it, with `dy` downwards. Left of
    ///   it, the same gap separates the menu from the anchor's left edge.
    static func beside(menu: CGSize, anchor: CGRect, offset: CGVector, in screen: CGRect) -> CGRect {
        let y = anchor.maxY - offset.dy - menu.height
        let right = CGRect(x: anchor.maxX + offset.dx, y: y, width: menu.width, height: menu.height)
        let left = CGRect(x: anchor.minX - offset.dx - menu.width, y: y, width: menu.width, height: menu.height)
        let chosen = right.maxX <= screen.maxX || left.minX < screen.minX ? right : left
        return chosen.offsetBy(dx: 0, dy: slide(chosen.minY, chosen.maxY, into: screen.minY, screen.maxY))
    }

    /// How far to move a span to bring it inside the bounds, its start first when it can't fit.
    private static func slide(_ start: CGFloat, _ end: CGFloat, into lower: CGFloat, _ upper: CGFloat) -> CGFloat {
        if end > upper { return max(upper - end, lower - start) }
        if start < lower { return lower - start }
        return 0
    }
}
