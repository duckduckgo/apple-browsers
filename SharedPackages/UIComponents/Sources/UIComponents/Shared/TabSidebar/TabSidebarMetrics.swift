//
//  TabSidebarMetrics.swift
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

/// Sidebar geometry. macOS follows Duck.ai's sidebar spacing and motion; iPad keeps touch-sized capsules.
public enum TabSidebarMetrics {

#if os(macOS)
    public static let rowHeight: CGFloat = 36
    /// Hit area of the close and audio buttons; the drawn button stays `accessoryButtonSize`.
    public static let accessoryHitSize: CGFloat = 20
    /// Default icon rail width; the macOS host passes its measured traffic-light width instead.
    public static let compactWidth: CGFloat = 76
    /// The rail's tiles and rows span it but for this margin each side, with the favicon centred.
    static let railListPadding: CGFloat = 12
    public static let rowHorizontalPadding: CGFloat = 12
    public static let rowContentSpacing: CGFloat = 12
    static let titleFont: Font = .system(size: 14)
    public static let rowSpacing: CGFloat = 2
    public static let pinnedSpacing: CGFloat = 4
    /// Pinned tiles share a row down to this width, then wrap.
    static let pinnedTileMinWidth: CGFloat = 36
    public static let shape = RoundedRectangle(cornerRadius: 12, style: .circular)
    static let accessoryShape = RoundedRectangle(cornerRadius: 6, style: .circular)
    /// Inset of the line under pinned tabs, from the sidebar's edges.
    static let separatorInset: CGFloat = 16
    /// A long title fades out over this many points instead of ending in an ellipsis.
    static let titleFadeLength: CGFloat = 16
    /// Gap above New Tab, and below it once it sticks to the foot.
    static let newTabPadding: CGFloat = 8
    static let hoverOpacity: Double = 0.6

    /// Loading: the favicon shrinks into a circle and a ring spins around it.
    static let loadingFaviconScale: CGFloat = 12 / 16
    static let loadingRingSize: CGFloat = 20
    static let loadingRingWidth: CGFloat = 1.5
    /// Fraction of the circle the arc covers, fading in from its tail.
    static let loadingRingArc: CGFloat = 0.6
    static let loadingRevolution: TimeInterval = 0.5
    static let loadingFade: Animation = .timingCurve(0.25, 0.1, 0.25, 1, duration: 0.2)
    static let fillFade: Animation = .linear(duration: 0.083)

    /// The expand/collapse, as the design's prototype runs it: the width, tiles, rows and titles morph together on one
    /// short, steep ease-out, most of the way there within the first frames. The host drives the width with the same timing.
    public static let unfurlDuration: TimeInterval = 0.14
    public static let unfurlTimingControlPoints: (Float, Float, Float, Float) = (0.16, 1, 0.3, 1)
    static let reflowAnimation: Animation = .timingCurve(0.16, 1, 0.3, 1, duration: unfurlDuration)
    /// Titles come in with the morph and leave ahead of it, so none is left half-clipped by the closing rail.
    static let titleFadeIn: Animation = reflowAnimation
    public static let titleFadeOutDuration: TimeInterval = unfurlDuration * 0.6
    static let titleFadeOut: Animation = .easeOut(duration: titleFadeOutDuration)
#else
    public static let rowHeight: CGFloat = 44
    public static let rowContentSpacing: CGFloat = 8
    public static let accessoryHitSize: CGFloat = 36
    /// Icon rail width: one circular row plus list padding.
    public static let compactWidth: CGFloat = 60
    /// Makes a rail row exactly `rowHeight` wide, so it's a circle.
    public static let rowHorizontalPadding: CGFloat = 14
    static let titleFont: Font = .subheadline
    public static let rowSpacing: CGFloat = 2
    public static let pinnedSpacing: CGFloat = 6
    /// One shape for every sidebar fill: fully rounded.
    public static let shape = Capsule(style: .circular)

    /// Width of the expand/collapse; hosts drive it with the same timing (ease-in-out: the sidebar is already on screen).
    public static let unfurlDuration: TimeInterval = 0.25
    /// Titles enter after the reveal clears the favicon and leave before the rail closes over them.
    /// Pinned tiles move to their new grid slots with the width change.
    static let reflowAnimation: Animation = .easeInOut(duration: unfurlDuration)
    static let titleFadeIn: Animation = .easeOut(duration: 0.15).delay(0.05)
    static let titleFadeOut: Animation = .easeOut(duration: 0.1)
#endif

    /// Equal on both sides and sized so the favicon sits at the rail's centre, in both layouts,
    /// so icons stay put while the sidebar widens.
    public static func listHorizontalPadding(compactWidth: CGFloat) -> CGFloat {
        max(0, (compactWidth - 2 * (rowHorizontalPadding + faviconSize / 2)) / 2)
    }
    public static let listTopPadding: CGFloat = 8
    public static let listBottomPadding: CGFloat = 8
    /// Only shows once large text outgrows `rowHeight`.
    public static let rowVerticalPadding: CGFloat = 4
    public static let faviconSize: CGFloat = 16

    public static let accessoryButtonSize: CGFloat = 20
    public static let accessorySpacing: CGFloat = 4
    /// Centres the last accessory as far from the trailing edge as the favicon's centre is from the leading edge.
    public static let accessoryTrailingInset: CGFloat = rowHorizontalPadding + (faviconSize - accessoryButtonSize) / 2

    /// A pinned tile is a rail row: same width in both layouts, so the grid reflows instead of stretching.
    public static let pinnedTileWidth: CGFloat = 2 * (rowHorizontalPadding + faviconSize / 2)
    public static let pinnedBottomPadding: CGFloat = 8

    public static let selectedStrokeWidth: CGFloat = 1
    public static let selectedShadowRadius: CGFloat = 1
    public static let selectedShadowY: CGFloat = 1
    public static let insertionIndicatorHeight: CGFloat = 2
    /// Lift for New Tab while rows scroll under it.
    public static let floatingShadowRadius: CGFloat = 6
    public static let floatingShadowY: CGFloat = 2

    static let surfaceFade: Animation = .easeOut(duration: 0.15)
    static let rowAnimation: Animation = .spring(response: 0.3, dampingFraction: 0.85)
}
