//
//  TabSidebarView+macOS.swift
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

#if os(macOS)

import DesignResourcesKit
import DesignResourcesKitIcons
import SwiftUI

// The macOS sidebar follows the Windows browser's vertical tabs: round-rect rows on the window material,
// an inline New Tab, and a circular loading favicon.

// MARK: - Row

struct TabSidebarMacRow: View {
    let item: TabSidebarItem
    let isSelected: Bool
    let isCompact: Bool
    let model: TabSidebarModel
    let strings: TabSidebarStrings

    @Environment(\.designSystemPalette) private var palette
    @State private var isHovered = false

    private var title: String { item.title.isEmpty ? strings.untitled : item.title }
    /// In the rail only the selected tab closes, and only while hovered, in place of its favicon.
    private var showsClose: Bool { isCompact ? isSelected && isHovered : isHovered || isSelected }
    private var showsAudio: Bool { !isCompact && item.audio != nil }
    private var accessoryWidth: CGFloat {
        guard !isCompact else { return 0 }
        let count = CGFloat((showsAudio ? 1 : 0) + (showsClose ? 1 : 0))
        guard count > 0 else { return 0 }
        return count * TabSidebarMetrics.accessoryButtonSize + (count - 1) * TabSidebarMetrics.accessorySpacing
    }
    private var muteLabel: String { item.audio == .muted ? strings.unmuteTab : strings.muteTab }

    var body: some View {
        Button {
            model.send(.select(item.id))
        } label: {
            HStack(spacing: TabSidebarMetrics.rowContentSpacing) {
                TabSidebarLoadingFavicon(item: item)
                    .opacity(isCompact && showsClose ? 0 : 1)
                TabSidebarFadingTitle(title: title)
                    .unfurlOpacity(isCompact: isCompact)
                if accessoryWidth > 0 {
                    Color.clear.frame(width: accessoryWidth, height: 1)
                }
            }
            // minWidth 0 pins the frame to the offered width: in the rail the row is narrower than favicon + spacing.
            .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, TabSidebarMetrics.rowHorizontalPadding)
            // After the vertical padding, so the loading ring around the favicon has room above and below.
            .padding(.vertical, TabSidebarMetrics.rowVerticalPadding)
            .clipped()
            .frame(minHeight: TabSidebarMetrics.rowHeight)
            .contentShape(Rectangle())
        }
        .buttonStyle(TabSidebarPlateStyle(fill: fill))
        .accessibilityLabel(title)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .accessibilityAction(named: strings.closeTab) { model.send(.close(item.id)) }
        .accessibilityAction(named: strings.moveUp) { model.moveUp(item.id) }
        .accessibilityAction(named: strings.moveDown) { model.moveDown(item.id) }
        .if(item.audio != nil) { view in
            view.accessibilityAction(named: muteLabel) { model.send(.toggleMute(item.id)) }
        }
        .overlay(alignment: isCompact ? .leading : .trailing) { accessories.accessibilityHidden(true) }
        .onHover { isHovered = $0 }
        .contextMenu { TabSidebarMenuContent(items: model.contextMenu(item.id)) }
        .help(title)
    }

    private var fill: Color {
        let surface = Color(designSystemColor: .surfacePrimary, palette: palette)
        if isSelected { return surface }
        return isHovered ? surface.opacity(TabSidebarMetrics.hoverOpacity) : .clear
    }

    private var accessories: some View {
        HStack(spacing: TabSidebarMetrics.accessorySpacing) {
            if showsAudio, let audio = item.audio {
                TabSidebarMacAccessoryButton(icon: audio == .muted ? DesignSystemImages.Glyphs.Size16.audioMute : DesignSystemImages.Glyphs.Size16.audio,
                                             label: muteLabel) {
                    model.send(.toggleMute(item.id))
                }
            }
            if showsClose {
                TabSidebarMacAccessoryButton(icon: DesignSystemImages.Glyphs.Size16.closeSmall, label: strings.closeTab) {
                    model.send(.close(item.id))
                }
            }
        }
        // Expanded: at the trailing padding. Rail: centred over the favicon it replaces.
        .padding(isCompact ? .leading : .trailing,
                 isCompact
                    ? TabSidebarMetrics.rowHorizontalPadding + (TabSidebarMetrics.faviconSize - TabSidebarMetrics.accessoryButtonSize) / 2
                    : TabSidebarMetrics.rowHorizontalPadding)
    }
}

/// A title that fades out over its last few points when it doesn't fit, rather than ending in an ellipsis.
struct TabSidebarFadingTitle: View {
    let title: String

    @Environment(\.designSystemPalette) private var palette
    @State private var textWidth: CGFloat = 0
    @State private var boxWidth: CGFloat = 0

    private var fadeWidth: CGFloat { textWidth > boxWidth + 0.5 ? TabSidebarMetrics.titleFadeLength : 0 }

    var body: some View {
        Text(title)
            .font(TabSidebarMetrics.titleFont)
            .foregroundColor(Color(designSystemColor: .textPrimary, palette: palette))
            .lineLimit(1)
            .fixedSize()
            .background(widthReader { textWidth = $0 })
            .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
            .background(widthReader { boxWidth = $0 })
            .clipped()
            .mask(
                HStack(spacing: 0) {
                    Rectangle()
                    LinearGradient(colors: [.black, .clear], startPoint: .leading, endPoint: .trailing)
                        .frame(width: fadeWidth)
                }
            )
    }

    private func widthReader(_ update: @escaping (CGFloat) -> Void) -> some View {
        GeometryReader { geometry in
            Color.clear
                .onAppear { update(geometry.size.width) }
                .onChange(of: geometry.size.width) { update($0) }
        }
    }
}

// MARK: - Pinned tiles

/// Tiles share each row equally down to a minimum width, then wrap; a lone last tile spans its row. One per row in the rail.
struct TabSidebarMacPinnedGrid: View {
    let items: [TabSidebarItem]
    let selectedID: TabSidebarItem.ID?
    let isCompact: Bool
    let availableWidth: CGFloat
    let model: TabSidebarModel
    let strings: TabSidebarStrings

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var columnCount: Int {
        guard !isCompact else { return 1 }
        let spacing = TabSidebarMetrics.pinnedSpacing
        return max(1, Int((availableWidth + spacing) / (TabSidebarMetrics.pinnedTileMinWidth + spacing)))
    }

    var body: some View {
        if #available(macOS 13, *) {
            // One layout keyed by tab, so tiles glide to their new slots when the column count changes.
            TabSidebarPinnedLayout(columns: columnCount, spacing: TabSidebarMetrics.pinnedSpacing) {
                ForEach(items) { tile($0) }
            }
            .animation(reduceMotion ? nil : TabSidebarMetrics.reflowAnimation, value: columnCount)
        } else {
            VStack(spacing: TabSidebarMetrics.pinnedSpacing) {
                ForEach(Array(rows.enumerated()), id: \.offset) { _, row in
                    HStack(spacing: TabSidebarMetrics.pinnedSpacing) {
                        ForEach(row) { tile($0) }
                    }
                }
            }
        }
    }

    private var rows: [[TabSidebarItem]] {
        stride(from: 0, to: items.count, by: columnCount).map { Array(items[$0..<min($0 + columnCount, items.count)]) }
    }

    private func tile(_ item: TabSidebarItem) -> some View {
        TabSidebarMacPinnedTile(item: item, isSelected: item.id == selectedID, model: model, strings: strings)
    }
}

/// Rows of `columns` tiles that share the row's width; a shorter last row shares it among fewer.
@available(macOS 13, *)
private struct TabSidebarPinnedLayout: Layout {
    let columns: Int
    let spacing: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let rowCount = (subviews.count + columns - 1) / columns
        let height = CGFloat(rowCount) * TabSidebarMetrics.rowHeight + CGFloat(max(0, rowCount - 1)) * spacing
        return CGSize(width: proposal.width ?? 0, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for (index, subview) in subviews.enumerated() {
            let row = index / columns
            let inRow = min(columns, subviews.count - row * columns)
            let width = (bounds.width - CGFloat(inRow - 1) * spacing) / CGFloat(inRow)
            let x = bounds.minX + CGFloat(index % columns) * (width + spacing)
            let y = bounds.minY + CGFloat(row) * (TabSidebarMetrics.rowHeight + spacing)
            subview.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(width: width, height: TabSidebarMetrics.rowHeight))
        }
    }
}

private struct TabSidebarMacPinnedTile: View {
    let item: TabSidebarItem
    let isSelected: Bool
    let model: TabSidebarModel
    let strings: TabSidebarStrings

    @Environment(\.designSystemPalette) private var palette
    @State private var isHovered = false

    private var title: String { item.title.isEmpty ? strings.untitled : item.title }

    var body: some View {
        Button {
            model.send(.select(item.id))
        } label: {
            TabSidebarLoadingFavicon(item: item)
                .frame(minWidth: 0, maxWidth: .infinity, minHeight: TabSidebarMetrics.rowHeight, maxHeight: TabSidebarMetrics.rowHeight)
                .contentShape(Rectangle())
        }
        .buttonStyle(TabSidebarPlateStyle(fill: fill))
        .accessibilityLabel(title)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .onHover { isHovered = $0 }
        .contextMenu { TabSidebarMenuContent(items: model.contextMenu(item.id)) }
        .help(title)
    }

    private var fill: Color {
        let surface = Color(designSystemColor: .surfacePrimary, palette: palette)
        if isSelected { return surface }
        if isHovered { return surface.opacity(TabSidebarMetrics.hoverOpacity) }
        return Color(designSystemColor: .controlsFillPrimary, palette: palette)
    }
}

// MARK: - Buttons

/// A centred + the width of a tab.
struct TabSidebarMacNewTabButton: View {
    let label: String
    let action: () -> Void

    var body: some View {
        TabSidebarMacControlButton(icon: DesignSystemImages.Glyphs.Size16.add, label: label, shape: TabSidebarMetrics.shape, action: action)
            .frame(height: TabSidebarMetrics.rowHeight)
    }
}

/// Opens and closes the sidebar, with the Windows browser's glyphs: each shows what a click does.
struct TabSidebarMacToggleButton: View {
    let toolbar: TabSidebarToolbar

    var body: some View {
        TabSidebarMacControlButton(icon: TabSidebarMacIcon.sidebar(opens: !toolbar.isDocked),
                                   label: toolbar.toggleLabel,
                                   shape: TabSidebarMetrics.toolbarButtonShape,
                                   restColor: nil,
                                   hoverColor: .controlsFillPrimary,
                                   pressedColor: .controlsFillSecondary,
                                   action: toolbar.toggle)
            .frame(width: TabSidebarMetrics.toggleButtonSize, height: TabSidebarMetrics.toggleButtonSize)
    }
}

/// Sidebar options, such as expanding the rail on hover.
struct TabSidebarMacOptionsButton: View {
    let toolbar: TabSidebarToolbar

    @Environment(\.designSystemPalette) private var palette
    @State private var isHovered = false

    var body: some View {
        Menu {
            TabSidebarMenuContent(items: toolbar.menu())
        } label: {
            Image(nsImage: DesignSystemImages.Glyphs.Size16.menuDots)
                .renderingMode(.template)
                .foregroundColor(Color(designSystemColor: .iconsPrimary, palette: palette))
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .frame(width: TabSidebarMetrics.toggleButtonSize, height: TabSidebarMetrics.toggleButtonSize)
        .background(
            TabSidebarMetrics.toolbarButtonShape
                .fill(isHovered ? Color(designSystemColor: .controlsFillPrimary, palette: palette) : .clear)
                .animation(TabSidebarMetrics.fillFade, value: isHovered)
        )
        .contentShape(TabSidebarMetrics.toolbarButtonShape)
        .onHover { isHovered = $0 }
        .help(toolbar.menuLabel)
        .accessibilityLabel(toolbar.menuLabel)
    }
}

enum TabSidebarMacIcon {
    static func sidebar(opens: Bool) -> NSImage {
        let name = opens ? "Sidebar-Left-Open-16" : "Sidebar-Left-Close-16"
        return Bundle.module.image(forResource: name) ?? NSImage()
    }
}

private struct TabSidebarMacAccessoryButton: View {
    let icon: DesignSystemImage
    let label: String
    let action: () -> Void

    var body: some View {
        TabSidebarMacControlButton(icon: icon,
                                   label: label,
                                   shape: TabSidebarMetrics.accessoryShape,
                                   restColor: nil,
                                   hoverColor: .controlsFillPrimary,
                                   pressedColor: .controlsFillTertiary,
                                   action: action)
            .frame(width: TabSidebarMetrics.accessoryButtonSize, height: TabSidebarMetrics.accessoryButtonSize)
    }
}

/// A 16pt glyph centred on a fill that steps up on hover and press.
private struct TabSidebarMacControlButton<S: Shape>: View {
    let icon: NSImage
    let label: String
    let shape: S
    var restColor: DesignSystemColor? = .controlsFillPrimary
    var hoverColor: DesignSystemColor = .controlsFillSecondary
    var pressedColor: DesignSystemColor = .controlsFillTertiary
    let action: () -> Void

    @Environment(\.designSystemPalette) private var palette
    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            Image(nsImage: icon)
                .resizable()
                .renderingMode(.template)
                .foregroundColor(Color(designSystemColor: .iconsPrimary, palette: palette))
                .frame(width: TabSidebarMetrics.faviconSize, height: TabSidebarMetrics.faviconSize)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .contentShape(Rectangle())
        }
        .buttonStyle(TabSidebarPlateStyle(shape: shape) { isPressed in
            let color = isPressed ? pressedColor : isHovered ? hoverColor : restColor
            return color.map { Color(designSystemColor: $0, palette: palette) } ?? .clear
        })
        .onHover { isHovered = $0 }
        .help(label)
        .accessibilityLabel(label)
    }
}

/// A flat fill behind the label that fades between states.
struct TabSidebarPlateStyle<S: Shape>: ButtonStyle {
    let shape: S
    let fill: (_ isPressed: Bool) -> Color

    init(shape: S, fill: @escaping (_ isPressed: Bool) -> Color) {
        self.shape = shape
        self.fill = fill
    }

    func makeBody(configuration: Configuration) -> some View {
        let color = fill(configuration.isPressed)
        return configuration.label
            .background(shape.fill(color).animation(TabSidebarMetrics.fillFade, value: color))
    }
}

extension TabSidebarPlateStyle where S == RoundedRectangle {
    /// Tabs take no pressed state.
    init(fill: Color) {
        self.init(shape: TabSidebarMetrics.shape) { _ in fill }
    }
}

#endif
