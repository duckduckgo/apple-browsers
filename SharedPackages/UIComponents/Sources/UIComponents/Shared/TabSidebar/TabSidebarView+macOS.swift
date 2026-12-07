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
    /// The row's width in the rail.
    let railRowWidth: CGFloat
    let model: TabSidebarModel
    let strings: TabSidebarStrings
    /// Pinned rows rest on a fill and have no close button, as pinned tabs in the tab bar.
    var isPinned = false

    @Environment(\.designSystemPalette) private var palette
    @State private var isHovered = false

    private var title: String { item.title.isEmpty ? strings.untitled : item.title }
    /// In the rail only the selected tab closes, and only while hovered, in place of its favicon.
    private var showsClose: Bool {
        guard !isPinned else { return false }
        return isCompact ? isSelected && isHovered : isHovered || isSelected
    }
    private var showsAudio: Bool { !isCompact && item.audio != nil }
    private var accessoryWidth: CGFloat {
        guard !isCompact else { return 0 }
        let count = CGFloat((showsAudio ? 1 : 0) + (showsClose ? 1 : 0))
        guard count > 0 else { return 0 }
        return count * TabSidebarMetrics.accessoryButtonSize + (count - 1) * TabSidebarMetrics.accessorySpacing
    }
    private var muteLabel: String { item.audio == .muted ? strings.unmuteTab : strings.muteTab }
    /// Centres the favicon in a rail row.
    private var railFaviconInset: CGFloat { (railRowWidth - TabSidebarMetrics.faviconSize) / 2 }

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
            // The rail centres the favicon; the padding morphs, so it slides to the open list's column.
            .padding(.leading, isCompact ? railFaviconInset : TabSidebarMetrics.rowHorizontalPadding)
            .padding(.trailing, TabSidebarMetrics.rowHorizontalPadding)
            // After the vertical padding, so the loading ring around the favicon has room above and below.
            .padding(.vertical, TabSidebarMetrics.rowVerticalPadding)
            .clipped()
            .frame(minHeight: TabSidebarMetrics.rowHeight)
            .contentShape(Rectangle())
        }
        .buttonStyle(TabSidebarPlateStyle(state: [isSelected, isHovered], fill: fill))
        .accessibilityLabel(title)
        .accessibilityIdentifier(isPinned ? "TabSidebar.pinnedTab" : "TabSidebar.tab")
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .if(!isPinned) { view in
            view.accessibilityAction(named: strings.closeTab) { model.send(.close(item.id)) }
        }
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
        if isHovered { return surface.opacity(TabSidebarMetrics.hoverOpacity) }
        return isPinned ? Color(designSystemColor: .controlsFillPrimary, palette: palette) : .clear
    }

    private var accessories: some View {
        HStack(spacing: TabSidebarMetrics.accessorySpacing) {
            if showsAudio, let audio = item.audio {
                TabSidebarMacAccessoryButton(icon: audio == .muted ? TabSidebarMacGlyph.audioMute : TabSidebarMacGlyph.audio,
                                             label: muteLabel) {
                    model.send(.toggleMute(item.id))
                }
            }
            if showsClose {
                TabSidebarMacAccessoryButton(icon: TabSidebarMacGlyph.close, label: strings.closeTab) {
                    model.send(.close(item.id))
                }
            }
        }
        // Expanded: at the trailing padding. Rail: centred over the favicon it replaces.
        .padding(isCompact ? .leading : .trailing,
                 isCompact
                    ? railFaviconInset + (TabSidebarMetrics.faviconSize - TabSidebarMetrics.accessoryButtonSize) / 2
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

// MARK: - Buttons

/// A centred + the width of a tab.
struct TabSidebarMacNewTabButton: View {
    let label: String
    let action: () -> Void

    var body: some View {
        TabSidebarMacControlButton(icon: TabSidebarMacGlyph.add, label: label, shape: TabSidebarMetrics.shape, action: action)
            .frame(height: TabSidebarMetrics.rowHeight)
            .accessibilityIdentifier("TabSidebar.newTabButton")
    }
}

/// Glyphs loaded once: each read of a design-system glyph is a new image, which SwiftUI crossfades during a reflow.
private enum TabSidebarMacGlyph {
    static let add: NSImage = DesignSystemImages.Glyphs.Size16.add
    static let audio: NSImage = DesignSystemImages.Glyphs.Size16.audio
    static let audioMute: NSImage = DesignSystemImages.Glyphs.Size16.audioMute
    static let close: NSImage = DesignSystemImages.Glyphs.Size16.closeSmall
}

/// The sidebar toggle's glyphs: each shows what a click does.
public enum TabSidebarMacIcon {
    public static func sidebar(opens: Bool) -> NSImage {
        opens ? DesignSystemImages.Glyphs.Size16.sidebarLeftOpen : DesignSystemImages.Glyphs.Size16.sidebarLeftClose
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
        .buttonStyle(TabSidebarPlateStyle(shape: shape, state: isHovered) { isPressed in
            let color = isPressed ? pressedColor : isHovered ? hoverColor : restColor
            return color.map { Color(designSystemColor: $0, palette: palette) } ?? .clear
        })
        .onHover { isHovered = $0 }
        .help(label)
        .accessibilityLabel(label)
    }
}

/// A flat fill behind the label that fades between states.
/// The fade keys on `state`, not the colour: a rebuilt `Color` never compares equal, so it would also move the plate
/// on the fade's curve while the label reflows on another.
struct TabSidebarPlateStyle<S: Shape>: ButtonStyle {
    let shape: S
    let state: AnyHashable
    let fill: (_ isPressed: Bool) -> Color

    init(shape: S, state: AnyHashable, fill: @escaping (_ isPressed: Bool) -> Color) {
        self.shape = shape
        self.state = state
        self.fill = fill
    }

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .background(shape.fill(fill(configuration.isPressed))
                .animation(TabSidebarMetrics.fillFade, value: [state, AnyHashable(configuration.isPressed)]))
    }
}

extension TabSidebarPlateStyle where S == RoundedRectangle {
    /// Tabs take no pressed state.
    init(state: AnyHashable, fill: Color) {
        self.init(shape: TabSidebarMetrics.shape, state: state) { _ in fill }
    }
}

#endif
