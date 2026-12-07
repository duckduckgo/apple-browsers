//
//  TabSidebarView.swift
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
import UniformTypeIdentifiers
import DesignResourcesKit
import DesignResourcesKitIcons

/// Vertical tab list shared by macOS and iPad. Transparent: the host paints the same surface as its top bar, so the two read as one piece of chrome.
/// Inject `\.designSystemPalette` from the host's theme so colors follow live theme changes.
public struct TabSidebarView: View {

    @ObservedObject private var model: TabSidebarModel
    private let strings: TabSidebarStrings
    private let layout: TabSidebarLayout
    private let compactWidth: CGFloat
    private let showsNewTabButton: Bool
    private let expandedListPadding: CGFloat?
    private let maxPinnedColumns: Int
    private let loadingColor: DesignSystemColor

    @Environment(\.designSystemPalette) private var palette
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var rowFrames: [TabSidebarItem.ID: CGRect] = [:]
    @State private var draggingID: TabSidebarItem.ID?
    @State private var dropGap: Int?
#if os(macOS)
    @State private var pinnedRowFrames: [TabSidebarItem.ID: CGRect] = [:]
    @State private var pinnedDropGap: Int?
#endif
    @State private var width: CGFloat = 0
    @State private var height: CGFloat = 0
    @State private var contentBottom: CGFloat = 0
    @State private var listContentHeight: CGFloat = 0

    private static let listCoordinateSpace = "TabSidebarList"
    private static let pinnedListCoordinateSpace = "TabSidebarPinnedList"
    private static let sidebarCoordinateSpace = "TabSidebar"

    /// - Parameters:
    ///   - layout: `.compact` shows favicons only; size the host to `compactWidth`.
    ///   - compactWidth: The rail's width. Favicons centre in it in both layouts, so pass the same value when expanded.
    ///   - showsNewTabButton: Floats New Tab at the sidebar's foot. Pass `false` when the host offers it elsewhere (iPad's round +).
    ///   - expandedListPadding: Side padding when expanded (macOS: the traffic lights' inset). Animates to the rail's
    ///     centring padding on collapse. `nil` keeps the rail padding in both layouts.
    ///   - maxPinnedColumns: Most pinned tiles per row when expanded; tiles stretch to fill the row. iPad only.
    ///   - loadingColor: The ring around a loading tab's favicon. macOS only.
    public init(model: TabSidebarModel,
                strings: TabSidebarStrings,
                layout: TabSidebarLayout = .expanded,
                compactWidth: CGFloat = TabSidebarMetrics.compactWidth,
                showsNewTabButton: Bool = true,
                expandedListPadding: CGFloat? = nil,
                maxPinnedColumns: Int = 4,
                loadingColor: DesignSystemColor = .accentPrimary) {
        self.model = model
        self.strings = strings
        self.layout = layout
        self.compactWidth = compactWidth
        self.showsNewTabButton = showsNewTabButton
        self.expandedListPadding = expandedListPadding
        self.maxPinnedColumns = max(1, maxPinnedColumns)
        self.loadingColor = loadingColor
    }

#if os(macOS)
    private var isCompact: Bool { layout == .compact }
    private var listHorizontalPadding: CGFloat {
        if !isCompact, let expandedListPadding { return expandedListPadding }
        return isCompact ? TabSidebarMetrics.railListPadding : TabSidebarMetrics.listHorizontalPadding(compactWidth: compactWidth)
    }
#else
    private var isCompact: Bool { layout == .compact }
    private var listHorizontalPadding: CGFloat {
        if !isCompact, let expandedListPadding { return expandedListPadding }
        return TabSidebarMetrics.listHorizontalPadding(compactWidth: compactWidth)
    }
#endif
    private var paddingAnimation: Animation? { reduceMotion ? nil : TabSidebarMetrics.reflowAnimation }

    public var body: some View {
#if os(macOS)
        VStack(spacing: 0) {
            tabList
            stuckNewTabButton
        }
        // The rail lays out at its own width, not the host's wider clip, and the width morphs with everything else.
        .frame(width: isCompact ? compactWidth : (width > 0 ? width : nil))
        .animation(paddingAnimation, value: isCompact)
        .frame(minWidth: 0, maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        // Rows and tiles keep their own menus; empty space gets the sidebar's.
        .contentShape(Rectangle())
        .contextMenu { TabSidebarMenuContent { model.sidebarMenu() } }
        .coordinateSpace(name: Self.sidebarCoordinateSpace)
        .environment(\.tabSidebarLoadingColor, loadingColor)
        .background(GeometryReader { geometry in
            Color.clear
                .onAppear { width = geometry.size.width; height = geometry.size.height }
                .onChange(of: geometry.size) { width = $0.width; height = $0.height }
        })
#else
        tabList
            .frame(minWidth: 0, maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            .coordinateSpace(name: Self.sidebarCoordinateSpace)
            // The offered size drives the pinned grid and the New Tab surface; measured here so content can't feed back into it.
            .background(GeometryReader { geometry in
                Color.clear
                    .onAppear { width = geometry.size.width; height = geometry.size.height }
                    .onChange(of: geometry.size) { width = $0.width; height = $0.height }
            })
#endif
    }

#if os(macOS)
    /// New Tab follows the last tab until the list overflows, then sticks to the foot under a line.
    /// Inline it adds itself and the gap below; the list's bottom padding is the gap above.
    private var newTabBlockHeight: CGFloat {
        TabSidebarMetrics.rowHeight + TabSidebarMetrics.newTabPadding
    }

    private var isNewTabStuck: Bool {
        showsNewTabButton && listContentHeight + newTabBlockHeight > height + 0.5
    }

    private var macNewTabButton: some View {
        TabSidebarMacNewTabButton(label: strings.newTab) { model.send(.newTab) }
            .padding(.horizontal, listHorizontalPadding)
            .animation(paddingAnimation, value: isCompact)
    }

    @ViewBuilder
    private var stuckNewTabButton: some View {
        if isNewTabStuck {
            VStack(spacing: 0) {
                Rectangle()
                    .fill(Color(designSystemColor: .containerBorderPrimary, palette: palette))
                    .frame(height: 1)
                macNewTabButton
                    .padding(.vertical, TabSidebarMetrics.newTabPadding)
            }
        }
    }

    private var macPinnedSection: some View {
        VStack(spacing: 0) {
            LazyVStack(spacing: TabSidebarMetrics.pinnedRowSpacing) {
                ForEach(model.content.pinned) { item in
                    TabSidebarMacRow(item: item,
                                     isSelected: item.id == model.content.selectedID,
                                     isCompact: isCompact,
                                     railRowWidth: compactWidth - 2 * TabSidebarMetrics.railListPadding,
                                     model: model,
                                     strings: strings,
                                     isPinned: true)
                    .id(item.id)
                    .background(rowFrameReader(for: item.id, in: Self.pinnedListCoordinateSpace))
                    .onDrag {
                        draggingID = item.id
                        return .tabSidebarItem(item.id)
                    }
                }
            }
            .coordinateSpace(name: Self.pinnedListCoordinateSpace)
            .onPreferenceChange(TabSidebarRowFramesKey.self) { pinnedRowFrames = $0 }
            .overlay(alignment: .topLeading) {
                insertionIndicator(items: model.content.pinned, rowFrames: pinnedRowFrames, gap: pinnedDropGap,
                                   spacing: TabSidebarMetrics.pinnedRowSpacing)
            }
            .onDrop(of: [.tabSidebarItem],
                    delegate: TabSidebarDropDelegate(model: model, items: model.content.pinned, rowFrames: pinnedRowFrames,
                                                     draggingID: $draggingID, gap: $pinnedDropGap))
            .animation(reduceMotion ? nil : TabSidebarMetrics.rowAnimation, value: model.content.pinned.map(\.id))
                .padding(.horizontal, listHorizontalPadding)
                .accessibilityElement(children: .contain)
                .accessibilityLabel(strings.pinnedTabs)
            Rectangle()
                .fill(Color(designSystemColor: .surfaceDecorationPrimary, palette: palette))
                .frame(height: 1)
                .padding(.horizontal, TabSidebarMetrics.separatorInset)
                .padding(.vertical, TabSidebarMetrics.listTopPadding)
        }
    }
#endif

    @ViewBuilder
    private var newTabButton: some View {
        if showsNewTabButton {
            TabSidebarNewTabButton(label: strings.newTab, isCompact: isCompact, isRaised: isNewTabUnderlapped) { model.send(.newTab) }
                .padding(.horizontal, listHorizontalPadding)
                .padding(.bottom, listHorizontalPadding)
                .animation(paddingAnimation, value: isCompact)
        }
    }

    /// The floating New Tab button's footprint, from its top edge to the sidebar's foot.
    private var newTabReserve: CGFloat {
        showsNewTabButton ? TabSidebarMetrics.rowHeight + listHorizontalPadding : 0
    }

    /// Rows sit under the button: it takes a surface so it stays legible.
    private var isNewTabUnderlapped: Bool {
        showsNewTabButton && contentBottom > height - newTabReserve + 0.5
    }

    /// Expanded: up to `maxPinnedColumns` tiles that share the row (CSS `repeat(n, 1fr)`), never narrower than a rail
    /// tile. Compact: one rail-width column, so collapsing reflows tiles rather than stretching them.
    private var pinnedColumnCount: Int {
        guard !isCompact else { return 1 }
        let available = width - 2 * listHorizontalPadding + TabSidebarMetrics.pinnedSpacing
        let fitting = max(1, Int(available / (TabSidebarMetrics.pinnedTileWidth + TabSidebarMetrics.pinnedSpacing)))
        return min(maxPinnedColumns, fitting)
    }

    private var pinnedGrid: some View {
        let column = isCompact
            ? GridItem(.fixed(TabSidebarMetrics.pinnedTileWidth), spacing: TabSidebarMetrics.pinnedSpacing)
            : GridItem(.flexible(minimum: TabSidebarMetrics.pinnedTileWidth), spacing: TabSidebarMetrics.pinnedSpacing)
        let columns = Array(repeating: column, count: pinnedColumnCount)
        return LazyVGrid(columns: columns, alignment: .leading, spacing: TabSidebarMetrics.pinnedSpacing) {
            ForEach(model.content.pinned) { item in
                TabSidebarPinnedTile(item: item,
                                     isSelected: item.id == model.content.selectedID,
                                     model: model,
                                     strings: strings)
            }
        }
        // minWidth 0: a stale, wider column count must not widen the list (and the width we measure from it).
        .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, listHorizontalPadding)
        .padding(.bottom, TabSidebarMetrics.pinnedBottomPadding)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(strings.pinnedTabs)
    }

    private var tabList: some View {
        ScrollViewReader { proxy in
            // Everything scrolls together, so rows only ever clip at the sidebar's top edge.
            ScrollView(.vertical) {
                VStack(spacing: 0) {
#if os(macOS)
                    VStack(spacing: 0) {
                        if !model.content.pinned.isEmpty {
                            macPinnedSection
                        }
                        tabRows
                    }
                    .padding(.top, TabSidebarMetrics.listTopPadding)
                    .padding(.bottom, TabSidebarMetrics.listBottomPadding)
                    .background(GeometryReader { geometry in
                        Color.clear
                            .onAppear { listContentHeight = geometry.size.height }
                            .onChange(of: geometry.size.height) { listContentHeight = $0 }
                    })
                    if showsNewTabButton && !isNewTabStuck {
                        macNewTabButton
                            .padding(.bottom, TabSidebarMetrics.newTabPadding)
                    }
#else
                    if !model.content.pinned.isEmpty {
                        pinnedGrid
                            .padding(.top, TabSidebarMetrics.listTopPadding)
                    }
                    tabRows
                    // The inset's spacing gives the gap above New Tab.
                    .padding(.bottom, showsNewTabButton ? 0 : TabSidebarMetrics.listBottomPadding)
#endif
                }
                .onPreferenceChange(TabSidebarContentBottomKey.self) { contentBottom = $0 }
                // One curve for the grid's reflow, the padding change and the rows below, so nothing overlaps mid-way.
                .animation(paddingAnimation, value: isCompact)
                .animation(paddingAnimation, value: pinnedColumnCount)
            }
#if os(iOS)
            // An inset, not an overlay: rows scroll under the button, yet scrolling to a tab and the scroller stop above it.
            .safeAreaInset(edge: .bottom, spacing: showsNewTabButton ? TabSidebarMetrics.listBottomPadding : 0) { newTabButton }
#endif
            .onAppear { scrollToSelection(proxy, animated: false) }
            .onChange(of: model.content.selectedID) { _ in scrollToSelection(proxy, animated: !reduceMotion) }
            .onChange(of: layout) { _ in scrollToSelection(proxy, animated: false) }
            // Hosts size the view after it appears (rotation, folding, unfurl); keep the selected tab in view.
            .background(GeometryReader { geometry in
                Color.clear.onChange(of: geometry.size) { _ in scrollToSelection(proxy, animated: false) }
            })
        }
    }

    private var tabRows: some View {
        LazyVStack(spacing: TabSidebarMetrics.rowSpacing) {
            ForEach(model.content.tabs) { item in
#if os(macOS)
                TabSidebarMacRow(item: item,
                                 isSelected: item.id == model.content.selectedID,
                                 isCompact: isCompact,
                                 railRowWidth: compactWidth - 2 * TabSidebarMetrics.railListPadding,
                                 model: model,
                                 strings: strings)
                .id(item.id)
                .background(rowFrameReader(for: item.id))
                .onDrag {
                    draggingID = item.id
                    return .tabSidebarItem(item.id)
                }
#else
                TabSidebarRow(item: item,
                              isSelected: item.id == model.content.selectedID,
                              isCompact: isCompact,
                              model: model,
                              strings: strings)
                .id(item.id)
                .background(rowFrameReader(for: item.id))
                .onDrag {
                    draggingID = item.id
                    return .tabSidebarItem(item.id)
                }
#endif
            }
        }
        .coordinateSpace(name: Self.listCoordinateSpace)
        .onPreferenceChange(TabSidebarRowFramesKey.self) { rowFrames = $0 }
        .overlay(alignment: .topLeading) {
            insertionIndicator(items: model.content.tabs, rowFrames: rowFrames, gap: dropGap, spacing: TabSidebarMetrics.rowSpacing)
        }
        .onDrop(of: [.tabSidebarItem],
                delegate: TabSidebarDropDelegate(model: model, items: model.content.tabs, rowFrames: rowFrames,
                                                 draggingID: $draggingID, gap: $dropGap))
        .animation(reduceMotion ? nil : TabSidebarMetrics.rowAnimation, value: model.content.tabs.map(\.id))
        .padding(.horizontal, listHorizontalPadding)
        .padding(.top, pinnedRowsTopPadding)
        .background(GeometryReader { geometry in
            Color.clear.preference(key: TabSidebarContentBottomKey.self,
                                   value: geometry.frame(in: .named(Self.sidebarCoordinateSpace)).maxY)
        })
    }

    private var pinnedRowsTopPadding: CGFloat {
#if os(macOS)
        0
#else
        model.content.pinned.isEmpty ? TabSidebarMetrics.listTopPadding : 0
#endif
    }

    private func rowFrameReader(for id: TabSidebarItem.ID, in space: String = Self.listCoordinateSpace) -> some View {
        GeometryReader { geometry in
            Color.clear.preference(key: TabSidebarRowFramesKey.self,
                                   value: [id: geometry.frame(in: .named(space))])
        }
    }

    @ViewBuilder
    private func insertionIndicator(items: [TabSidebarItem], rowFrames: [TabSidebarItem.ID: CGRect], gap: Int?, spacing: CGFloat) -> some View {
        if let y = insertionIndicatorY(items: items, rowFrames: rowFrames, gap: gap, spacing: spacing) {
            TabSidebarMetrics.shape
                .fill(Color(designSystemColor: .accentPrimary, palette: palette))
                .frame(height: TabSidebarMetrics.insertionIndicatorHeight)
                .offset(y: y - TabSidebarMetrics.insertionIndicatorHeight / 2)
                .allowsHitTesting(false)
        }
    }

    /// Hidden when the drop would leave the order unchanged.
    private func insertionIndicatorY(items: [TabSidebarItem], rowFrames: [TabSidebarItem.ID: CGRect], gap: Int?, spacing: CGFloat) -> CGFloat? {
        guard let gap,
              let draggingID,
              let source = items.firstIndex(where: { $0.id == draggingID }),
              TabSidebarReorder.destinationIndex(movingFrom: source, toGap: gap, count: items.count) != nil else { return nil }
        return TabSidebarReorder.indicatorY(forGap: gap,
                                            rowFrames: TabSidebarDropDelegate.indexedFrames(rowFrames, tabs: items),
                                            spacing: spacing)
    }

    private func scrollToSelection(_ proxy: ScrollViewProxy, animated: Bool) {
        guard let id = model.content.selectedID, model.content.tabs.contains(where: { $0.id == id }) else { return }
        if animated {
            withAnimation(TabSidebarMetrics.rowAnimation) { proxy.scrollTo(id) }
        } else {
            proxy.scrollTo(id)
        }
    }
}

// MARK: - Row

private struct TabSidebarRow: View {
    let item: TabSidebarItem
    let isSelected: Bool
    let isCompact: Bool
    let model: TabSidebarModel
    let strings: TabSidebarStrings

    @Environment(\.designSystemPalette) private var palette
    @State private var isHovered = false

    private var title: String { item.title.isEmpty ? strings.untitled : item.title }
    private var showsClose: Bool { !isCompact && (isHovered || isSelected) }
    private var showsAudio: Bool { !isCompact && item.audio != nil }
    private var accessoryCount: Int { (showsAudio ? 1 : 0) + (showsClose ? 1 : 0) }
    private var accessoryWidth: CGFloat {
        guard accessoryCount > 0 else { return 0 }
        let count = CGFloat(accessoryCount)
        return count * TabSidebarMetrics.accessoryButtonSize + (count - 1) * TabSidebarMetrics.accessorySpacing
    }
    private var muteLabel: String { item.audio == .muted ? strings.unmuteTab : strings.muteTab }

    var body: some View {
        Button {
            model.send(.select(item.id))
        } label: {
            HStack(spacing: TabSidebarMetrics.rowContentSpacing) {
                TabSidebarFavicon(item: item)
                Text(title)
                    .font(TabSidebarMetrics.titleFont)
                    .foregroundColor(Color(designSystemColor: .textPrimary, palette: palette))
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .unfurlOpacity(isCompact: isCompact)
                if accessoryWidth > 0 {
                    Color.clear.frame(width: accessoryWidth, height: 1)
                }
            }
            // minWidth 0 pins the frame to the offered width: in the rail the row is narrower than favicon + spacing.
            .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, TabSidebarMetrics.rowHorizontalPadding)
            .clipped()
            .padding(.vertical, TabSidebarMetrics.rowVerticalPadding)
            .frame(minHeight: TabSidebarMetrics.rowHeight)
            .contentShape(Rectangle())
        }
        .buttonStyle(TabSidebarFillStyle(isSelected: isSelected, isHovered: isHovered, palette: palette))
        // The button itself is the one VoiceOver element; accessories are reached through custom actions.
        .accessibilityLabel(title)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .accessibilityAction(named: strings.closeTab) { model.send(.close(item.id)) }
        .accessibilityAction(named: strings.moveUp) { model.moveUp(item.id) }
        .accessibilityAction(named: strings.moveDown) { model.moveDown(item.id) }
        .if(item.audio != nil) { view in
            view.accessibilityAction(named: muteLabel) { model.send(.toggleMute(item.id)) }
        }
        .overlay(alignment: .trailing) { accessories.accessibilityHidden(true) }
        .onHover { isHovered = $0 }
        .contextMenuPreviewShape()
        .contextMenu { TabSidebarMenuContent { model.contextMenu(item.id) } }
        .help(title)
    }

    private var accessories: some View {
        let hitOverhang = (TabSidebarMetrics.accessoryHitSize - TabSidebarMetrics.accessoryButtonSize) / 2
        return HStack(spacing: TabSidebarMetrics.accessorySpacing - 2 * hitOverhang) {
            if showsAudio, let audio = item.audio {
                TabSidebarAccessoryButton(icon: audio == .muted ? DesignSystemImages.Glyphs.Size16.audioMute : DesignSystemImages.Glyphs.Size16.audio,
                                          label: muteLabel) {
                    model.send(.toggleMute(item.id))
                }
            }
            if showsClose {
                TabSidebarAccessoryButton(icon: DesignSystemImages.Glyphs.Size16.closeSmall, label: strings.closeTab) {
                    model.send(.close(item.id))
                }
            }
        }
        .padding(.trailing, TabSidebarMetrics.accessoryTrailingInset - hitOverhang)
    }
}

// MARK: - Pinned tile

private struct TabSidebarPinnedTile: View {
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
            TabSidebarFavicon(item: item)
                .frame(maxWidth: .infinity, minHeight: TabSidebarMetrics.rowHeight, maxHeight: TabSidebarMetrics.rowHeight)
                .contentShape(Rectangle())
        }
        .buttonStyle(TabSidebarFillStyle(isSelected: isSelected,
                                         isHovered: isHovered,
                                         hasKeyline: true,
                                         palette: palette))
        .accessibilityLabel(title)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .onHover { isHovered = $0 }
        .contextMenuPreviewShape()
        .contextMenu { TabSidebarMenuContent { model.contextMenu(item.id) } }
        .help(title)
    }
}

// MARK: - Building blocks

private struct TabSidebarUnfurlOpacity: ViewModifier {
    let isCompact: Bool

    private var animation: Animation { isCompact ? TabSidebarMetrics.titleFadeOut : TabSidebarMetrics.titleFadeIn }

    // Fades stay under Reduce Motion: they carry the state change without spatial travel.
    func body(content: Content) -> some View {
#if os(macOS)
        // Only the opacity takes this curve; position follows the layout's.
        if #available(macOS 14, *) {
            content.animation(animation) { $0.opacity(isCompact ? 0 : 1) }
        } else {
            content
                .opacity(isCompact ? 0 : 1)
                .animation(animation, value: isCompact)
        }
#else
        content
            .opacity(isCompact ? 0 : 1)
            .animation(animation, value: isCompact)
#endif
    }
}

extension View {
    /// Titles fade with the layout while the host's width change reveals them left to right.
    func unfurlOpacity(isCompact: Bool) -> some View {
        modifier(TabSidebarUnfurlOpacity(isCompact: isCompact))
    }

    /// Children take the group's geometry, so they move as one piece instead of each animating on its own.
    @ViewBuilder
    func rigidGroup() -> some View {
        if #available(iOS 17, macOS 14, *) {
            geometryGroup()
        } else {
            drawingGroup()
        }
    }

    /// Rounds the iOS long-press preview; macOS menus have no preview.
    @ViewBuilder
    func contextMenuPreviewShape() -> some View {
#if os(iOS)
        contentShape(.contextMenuPreview, TabSidebarMetrics.shape)
#else
        self
#endif
    }
}

private struct TabSidebarFavicon: View {
    let item: TabSidebarItem

    @Environment(\.designSystemPalette) private var palette

    var body: some View {
        Group {
            if item.isLoading {
                ProgressView()
                    .progressViewStyle(.circular)
                    .controlSize(.small)
#if os(iOS)
                    .scaleEffect(0.8)
#endif
            } else if let favicon = item.favicon {
                favicon
                    .resizable()
                    .scaledToFit()
            } else {
                Image(designSystemImage: DesignSystemImages.Glyphs.Size16.globe)
                    .renderingMode(.template)
                    .foregroundColor(Color(designSystemColor: .iconsSecondary, palette: palette))
            }
        }
        .frame(width: TabSidebarMetrics.faviconSize, height: TabSidebarMetrics.faviconSize)
        .accessibilityHidden(true)
    }
}

/// Floats at the sidebar's foot, styled as a row so its icon lines up with the favicons. Bare until rows scroll
/// under it, then raised like a selected tab with a lift, its content sliding to the centre.
private struct TabSidebarNewTabButton: View {
    let label: String
    let isCompact: Bool
    let isRaised: Bool
    let action: () -> Void

    @Environment(\.designSystemPalette) private var palette
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isHovered = false
    @State private var contentWidth: CGFloat = 0
    @State private var rowWidth: CGFloat = 0

    /// The rail is too narrow to centre the label; its icon stays on the favicon axis.
    private var isCentred: Bool { isRaised && !isCompact }
    /// One offset for icon and label, so they slide as a unit and can't overlap mid-move.
    private var centringOffset: CGFloat { isCentred ? max(0, (rowWidth - contentWidth) / 2) : 0 }

    var body: some View {
        Button(action: action) {
            HStack(spacing: TabSidebarMetrics.rowContentSpacing) {
                Image(designSystemImage: DesignSystemImages.Glyphs.Size16.add)
                    .renderingMode(.template)
                    .foregroundColor(Color(designSystemColor: .iconsSecondary, palette: palette))
                    .frame(width: TabSidebarMetrics.faviconSize, height: TabSidebarMetrics.faviconSize)
                Text(label)
                    .font(TabSidebarMetrics.titleFont)
                    .foregroundColor(Color(designSystemColor: .textSecondary, palette: palette))
                    .lineLimit(1)
                    .unfurlOpacity(isCompact: isCompact)
            }
            .fixedSize()
            .rigidGroup()
            .background(GeometryReader { geometry in
                Color.clear
                    .onAppear { contentWidth = geometry.size.width }
                    .onChange(of: geometry.size.width) { contentWidth = $0 }
            })
            .offset(x: centringOffset)
            .animation(reduceMotion ? nil : TabSidebarMetrics.reflowAnimation, value: centringOffset)
            // minWidth 0 pins the frame to the offered width: in the rail the row is narrower than favicon + spacing.
            .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
            .background(GeometryReader { geometry in
                Color.clear
                    .onAppear { rowWidth = geometry.size.width }
                    .onChange(of: geometry.size.width) { rowWidth = $0 }
            })
            .padding(.horizontal, TabSidebarMetrics.rowHorizontalPadding)
            .clipped()
            .padding(.vertical, TabSidebarMetrics.rowVerticalPadding)
            .frame(minHeight: TabSidebarMetrics.rowHeight)
            .contentShape(Rectangle())
        }
        .buttonStyle(TabSidebarFillStyle(isHovered: isHovered, palette: palette))
        .background(raisedSurface)
        .onHover { isHovered = $0 }
        .help(label)
        .accessibilityLabel(label)
    }

    private var raisedSurface: some View {
        TabSidebarFillBackground(fill: Color(designSystemColor: .controlsRaisedFillPrimary, palette: palette),
                                 isSelected: true,
                                 hasKeyline: false,
                                 palette: palette)
            .shadow(color: Color(designSystemColor: .shadowSecondary, palette: palette),
                    radius: TabSidebarMetrics.floatingShadowRadius,
                    x: 0,
                    y: TabSidebarMetrics.floatingShadowY)
            .opacity(isRaised ? 1 : 0)
            .animation(TabSidebarMetrics.surfaceFade, value: isRaised)
    }
}

/// Bottom of the last row, in the sidebar's coordinates; tracks scrolling.
private struct TabSidebarContentBottomKey: PreferenceKey {
    static var defaultValue: CGFloat = 0

    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        value = max(value, nextValue())
    }
}

private struct TabSidebarAccessoryButton: View {
    let icon: DesignSystemImage
    let label: String
    let action: () -> Void

    @Environment(\.designSystemPalette) private var palette
    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            Image(designSystemImage: icon)
                .renderingMode(.template)
                .foregroundColor(Color(designSystemColor: .iconsSecondary, palette: palette))
                .frame(width: TabSidebarMetrics.accessoryButtonSize, height: TabSidebarMetrics.accessoryButtonSize)
        }
        .buttonStyle(TabSidebarFillStyle(isHovered: isHovered,
                                         hoverColor: .controlsFillSecondary,
                                         pressedColor: .controlsFillTertiary,
                                         hitInset: (TabSidebarMetrics.accessoryHitSize - TabSidebarMetrics.accessoryButtonSize) / 2,
                                         palette: palette))
        .onHover { isHovered = $0 }
        .help(label)
        .accessibilityLabel(label)
    }
}

/// Selected rows are raised; others fill on hover and press. Pinned tiles rest on a keyline, not a fill.
private struct TabSidebarFillStyle: ButtonStyle {
    var isSelected = false
    let isHovered: Bool
    var hasKeyline = false
    var hoverColor: DesignSystemColor = .controlsFillPrimary
    var pressedColor: DesignSystemColor = .controlsFillSecondary
    /// Extends the tappable area beyond the drawn fill.
    var hitInset: CGFloat = 0
    let palette: ColorPalette

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .background(
                TabSidebarFillBackground(fill: fill(isPressed: configuration.isPressed),
                                         isSelected: isSelected,
                                         hasKeyline: hasKeyline,
                                         palette: palette)
            )
            .padding(hitInset)
            .contentShape(Rectangle())
    }

    private func fill(isPressed: Bool) -> Color {
        let color: DesignSystemColor? = if isSelected {
            .controlsRaisedFillPrimary
        } else if isPressed {
            pressedColor
        } else if isHovered {
            hoverColor
        } else {
            nil
        }
        return color.map { Color(designSystemColor: $0, palette: palette) } ?? .clear
    }
}

/// Selected fill gets a crisp outer stroke in light mode and a soft lift in dark mode.
private struct TabSidebarFillBackground: View {
    @Environment(\.colorScheme) private var colorScheme
    let fill: Color
    let isSelected: Bool
    let hasKeyline: Bool
    let palette: ColorPalette

    var body: some View {
        let width = TabSidebarMetrics.selectedStrokeWidth
        let border = Color(designSystemColor: .containerBorderPrimary, palette: palette)
        TabSidebarMetrics.shape
            .fill(fill)
            .overlay(
                TabSidebarMetrics.shape
                    .strokeBorder(border, lineWidth: width)
                    .opacity(hasKeyline && !isSelected ? 1 : 0)
            )
            .background(
                TabSidebarMetrics.shape
                    .strokeBorder(border, lineWidth: width)
                    .padding(-width)
                    .opacity(isSelected && colorScheme == .light ? 1 : 0)
            )
            .shadow(color: isSelected && colorScheme == .dark ? Color(designSystemColor: .shadowTertiary, palette: palette) : .clear,
                    radius: TabSidebarMetrics.selectedShadowRadius,
                    x: 0,
                    y: TabSidebarMetrics.selectedShadowY)
    }
}

/// Builds its items when the menu renders, so bookmark, fireproof and tab-count state is current when it opens.
struct TabSidebarMenuContent: View {
    let makeItems: () -> [TabSidebarMenuItem]

    var body: some View {
        let items = makeItems()
        ForEach(items.indices, id: \.self) { index in
            switch items[index].kind {
            case let .toggle(title, isOn, action):
                Toggle(title, isOn: Binding(get: { isOn }, set: { _ in action() }))
            case .divider:
                Divider()
            case let .button(title, image, role, isEnabled, action):
                Button(role: role, action: action) {
                    if let image {
                        Label { Text(title) } icon: { image }
                    } else {
                        Text(title)
                    }
                }
                .disabled(!isEnabled)
            }
        }
    }
}

private extension Image {
    init(designSystemImage: DesignSystemImage) {
#if os(macOS)
        self.init(nsImage: designSystemImage)
#else
        self.init(uiImage: designSystemImage)
#endif
    }
}

// MARK: - Previews

#if DEBUG

enum TabSidebarPreviewData {

    static let strings = TabSidebarStrings(newTab: "New Tab",
                                           closeTab: "Close Tab",
                                           muteTab: "Mute Tab",
                                           unmuteTab: "Unmute Tab",
                                           moveUp: "Move Up",
                                           moveDown: "Move Down",
                                           pinnedTabs: "Pinned Tabs",
                                           untitled: "Untitled")

    static var content: TabSidebarContent {
        let icons = DesignSystemImages.Color.Size16.self
        let pinned = [
            TabSidebarItem(id: "p1", title: "Duck.ai", favicon: Image(designSystemImage: icons.aiChat)),
            TabSidebarItem(id: "p2", title: "Calendar", favicon: Image(designSystemImage: icons.calendarDay)),
            TabSidebarItem(id: "p3", title: "Bookmarks", favicon: Image(designSystemImage: icons.bookmark)),
            TabSidebarItem(id: "p4", title: "Dashboard", favicon: Image(designSystemImage: icons.dashboard)),
        ]
        let tabs = [
            TabSidebarItem(id: "t1", title: "DuckDuckGo — Privacy, simplified.", favicon: Image(designSystemImage: icons.browser)),
            TabSidebarItem(id: "t2", title: "Loading…", isLoading: true),
            TabSidebarItem(id: "t3", title: "A very long article title that keeps going well past the sidebar width",
                           favicon: Image(designSystemImage: icons.bookmarkFavorite)),
            TabSidebarItem(id: "t4", title: "Lo-fi beats to browse to", favicon: Image(designSystemImage: icons.appearance), audio: .playing),
            TabSidebarItem(id: "t5", title: "Muted video", favicon: Image(designSystemImage: icons.cookie), audio: .muted),
            TabSidebarItem(id: "t6", title: "Swift Forums", favicon: Image(designSystemImage: icons.chat)),
            TabSidebarItem(id: "t7", title: "No favicon here"),
            TabSidebarItem(id: "t8", title: ""),
            TabSidebarItem(id: "t9", title: "Release notes", favicon: Image(designSystemImage: icons.calendarWeek)),
            TabSidebarItem(id: "t10", title: "Autofill settings", favicon: Image(designSystemImage: icons.autofill)),
            TabSidebarItem(id: "t11", title: "Accessibility", favicon: Image(designSystemImage: icons.accessibility)),
            TabSidebarItem(id: "t12", title: "Ads blocked report", favicon: Image(designSystemImage: icons.adsBlocked)),
        ]
        return TabSidebarContent(pinned: pinned, tabs: tabs, selectedID: "t3")
    }

    @MainActor
    static func model() -> TabSidebarModel {
        TabSidebarModel(content: content) { _ in } contextMenu: { _ in
            [.button("Duplicate Tab") {}, .divider, .button("Close Tab", role: .destructive) {}]
        }
    }

    @MainActor
    static func sidebar(width: CGFloat = 240, layout: TabSidebarLayout = .expanded, expandedListPadding: CGFloat? = nil) -> some View {
        TabSidebarView(model: model(), strings: strings, layout: layout, expandedListPadding: expandedListPadding)
            .frame(width: layout == .compact ? TabSidebarMetrics.compactWidth : width, height: 720)
            .background(Color(designSystemColor: .surfaceSecondary))
    }
}

#Preview("Light") {
    TabSidebarPreviewData.sidebar()
}

#Preview("Dark") {
    TabSidebarPreviewData.sidebar()
        .preferredColorScheme(.dark)
}

#Preview("Compact") {
    TabSidebarPreviewData.sidebar(layout: .compact)
}

#endif
