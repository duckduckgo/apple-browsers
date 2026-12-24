//
//  TabSidebarListViewController.swift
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
import DesignResourcesKitIcons

/// The sidebar's list: pinned rows and a line held at the top, tab rows scrolling under them, and New Tab, which sticks to the foot once the list overflows.
@MainActor
final class TabSidebarListViewController: NSViewController {

    struct Configuration: Equatable {
        var layout: TabSidebarLayout = .expanded
        /// The rail's width; favicons centre in it in both layouts.
        var railWidth: CGFloat = TabSidebarMetrics.compactWidth
        /// Side padding when expanded (the traffic lights' inset); nil centres favicons on the rail's axis.
        var expandedListPadding: CGFloat?
        var style: TabSidebarStyle
        /// Pinned tabs as icon tiles when expanded; the rail keeps one per row.
        var pinnedTabsGrid = false

        var isCompact: Bool { layout == .compact }
        var showsPinnedGrid: Bool { pinnedTabsGrid && !isCompact }

        var horizontalPadding: CGFloat {
            if isCompact { return TabSidebarMetrics.railListPadding }
            return expandedListPadding ?? TabSidebarMetrics.listHorizontalPadding(compactWidth: railWidth)
        }
    }

    enum Section: Int {
        case pinned
        case tabs
    }

    var onAction: (TabSidebarAction) -> Void = { _ in }
    /// Built when the menu opens.
    var contextMenu: (TabIdentifier) -> NSMenu? = { _ in nil }
    /// Menu for the sidebar's empty space.
    var sidebarMenu: () -> NSMenu? = { nil }
    /// The hovered tab and its row's frame in the window, for the tab preview; nil once no row is hovered, or on scroll or drag.
    var onHoverChange: ((id: TabIdentifier, frameInWindow: NSRect)?) -> Void = { _ in }

    private(set) var content = TabSidebarContent()
    private(set) var configuration: Configuration

    /// Pinned tabs stay put while tabs scroll, as the tab bar keeps them in a collection view of their own.
    private let pinnedList = TabSidebarSectionList(section: .pinned)
    private let tabsList = TabSidebarSectionList(section: .tabs)
    private var lists: [TabSidebarSectionList] { [pinnedList, tabsList] }
    /// The list at its own width: the rail's when compact, however wide the host's clip still is.
    private let listContainer = TabSidebarFlippedView()
    private let stickyLine = TabSidebarColorView()
    private lazy var stickyNewTabButton = makeNewTabButton()
    private let insertionIndicator = TabSidebarColorView()
    private var itemsByID: [TabIdentifier: (item: TabSidebarItem, section: Section)] = [:]
    /// The row this list is dragging, while it drags one.
    var draggingID: TabIdentifier?
    /// The tab whose crash explanation is open, and the indicator it hangs from.
    var crashInfoAnchor: (id: TabIdentifier, view: NSView)?
    /// Counts layout changes under way; tiles go without fills until the last one settles.

    init(configuration: Configuration) {
        self.configuration = configuration
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) {
        fatalError("TabSidebarListViewController: Bad initializer")
    }

    override func loadView() {
        let root = TabSidebarListRootView()
        root.controller = self
        root.registerForDraggedTypes([.URL, .fileURL, TabBarViewItemPasteboardWriter.utiInternalType, .string])
        root.setAccessibilityElement(true)
        root.setAccessibilityRole(.group)
        root.setAccessibilityLabel(UserText.tabSidebarAccessibilityLabel)
        root.setAccessibilityIdentifier("TabSidebar")

        for list in lists {
            setUp(list)
        }
        pinnedList.collectionView.pinnedTabsLabel = UserText.tabSidebarPinnedTabs
        // Pinned tabs only scroll once they fill half the list; until then they don't bounce.
        pinnedList.scrollView.verticalScrollElasticity = .none

        insertionIndicator.isHidden = true
        insertionIndicator.wantsLayer = true
        insertionIndicator.layer?.cornerRadius = TabSidebarMetrics.insertionIndicatorHeight / 2
        insertionIndicator.layer?.zPosition = 10
        tabsList.collectionView.addSubview(insertionIndicator)

        listContainer.addSubview(pinnedList.scrollView)
        listContainer.addSubview(tabsList.scrollView)
        listContainer.addSubview(stickyLine)
        listContainer.addSubview(stickyNewTabButton)
        root.addSubview(listContainer)
        view = root

        applySnapshot(animated: false)
        applyConfiguration(animated: false)
    }

    private func setUp(_ list: TabSidebarSectionList) {
        let collectionView = list.collectionView
        collectionView.register(TabSidebarItemView.self, forItemWithIdentifier: TabSidebarItemView.identifier)
        collectionView.register(TabSidebarColorView.self, forSupplementaryViewOfKind: TabSidebarListLayout.separatorKind,
                                withIdentifier: TabSidebarColorView.identifier)
        collectionView.register(TabSidebarNewTabFooter.self, forSupplementaryViewOfKind: TabSidebarListLayout.newTabKind,
                                withIdentifier: TabSidebarNewTabFooter.identifier)
        let clip = list.scrollView.contentView
        NotificationCenter.default.addObserver(self, selector: #selector(listDidScroll), name: NSView.boundsDidChangeNotification, object: clip)
        NotificationCenter.default.addObserver(self, selector: #selector(sizeDocumentViews), name: NSView.frameDidChangeNotification, object: clip)
        list.layout.onContentHeightChange = { [weak self] in self?.sizeDocumentViews() }
        list.dataSource = NSCollectionViewDiffableDataSource(collectionView: collectionView) { [weak self] collectionView, indexPath, id in
            let item = collectionView.makeItem(withIdentifier: TabSidebarItemView.identifier, for: indexPath)
            if let self, let row = item as? TabSidebarItemView {
                row.delegate = self
                configure(row, id: id, animated: false)
            }
            return item
        }
        list.dataSource.supplementaryViewProvider = { [weak self] collectionView, kind, indexPath in
            let view: NSView?
            switch kind {
            case TabSidebarListLayout.separatorKind:
                let separator = collectionView.makeSupplementaryView(ofKind: kind, withIdentifier: TabSidebarColorView.identifier, for: indexPath)
                (separator as? TabSidebarColorView)?.color = self?.configuration.style.color(.surfaceDecorationPrimary)
                view = separator
            case TabSidebarListLayout.newTabKind:
                let footer = collectionView.makeSupplementaryView(ofKind: kind, withIdentifier: TabSidebarNewTabFooter.identifier, for: indexPath)
                if let footer = footer as? TabSidebarNewTabFooter, let self {
                    footer.button.style = configuration.style
                    footer.button.action = { [weak self] in self?.onAction(.newTab) }
                }
                view = footer
            default:
                view = nil
            }
            return view as? (NSView & NSCollectionViewElement)
        }
    }

    // MARK: - Updates

    func setContent(_ content: TabSidebarContent, animated: Bool) {
        let oldContent = self.content
        guard content != oldContent else { return }
        self.content = content
        guard isViewLoaded else { return }
        let orderChanged = content.pinned.map(\.id) != oldContent.pinned.map(\.id) || content.tabs.map(\.id) != oldContent.tabs.map(\.id)
        if orderChanged {
            applySnapshot(animated: animated)
        } else {
            indexItems()
        }
        reconfigureVisibleRows(animated: animated)
        updateNewTabPlacement()
        if content.selectedID != oldContent.selectedID {
            scrollToSelection(animated: animated && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion)
        }
        rowsDidMove()
    }

    @objc private func listDidScroll(_ notification: Notification) {
        onHoverChange(nil)
        rowsDidMove()
    }

    /// Rows moved or changed tabs: hover follows the still pointer, and the crash explanation leaves with its indicator.
    private func rowsDidMove() {
        if let window = view.window, window.isVisible {
            let point = window.mouseLocationOutsideOfEventStream
            for item in visibleRows {
                item.refreshHover(atWindowPoint: point)
            }
        }
        guard let (id, anchor) = crashInfoAnchor else { return }
        let isShown = crashIndicator(for: id) === anchor && lists.contains { list in
            anchor.isDescendant(of: list.collectionView) && list.collectionView.visibleRect.intersects(anchor.convert(anchor.bounds, to: list.collectionView))
        }
        guard !isShown else { return }
        crashInfoAnchor = nil
        onAction(.dismissCrashInfo(id))
    }

    func setConfiguration(_ configuration: Configuration, animated: Bool) {
        guard configuration != self.configuration else { return }
        let layoutChanged = configuration.layout != self.configuration.layout || configuration.showsPinnedGrid != self.configuration.showsPinnedGrid
        self.configuration = configuration
        guard isViewLoaded else { return }
        let shouldAnimate = animated && layoutChanged && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        guard shouldAnimate else {
            applyConfiguration(animated: false)
            return
        }
        let unfurl = TabSidebarMetrics.Unfurl.to(configuration.layout)
        NSAnimationContext.runAnimationGroup { context in
            context.duration = unfurl.duration
            context.timingFunction = unfurl.timing
            context.allowsImplicitAnimation = true
            applyConfiguration(animated: true)
        }
    }

    private func applyConfiguration(animated: Bool) {
        let style = configuration.style
        stickyLine.color = style.color(.containerBorderPrimary)
        insertionIndicator.color = style.color(.accentPrimary)
        stickyNewTabButton.style = style
        for list in lists {
            let collectionView = list.collectionView
            collectionView.visibleSupplementaryViews(ofKind: TabSidebarListLayout.separatorKind).forEach { ($0 as? TabSidebarColorView)?.color = style.color(.surfaceDecorationPrimary) }
            collectionView.visibleSupplementaryViews(ofKind: TabSidebarListLayout.newTabKind).forEach { ($0 as? TabSidebarNewTabFooter)?.button.style = style }
            list.layout.horizontalPadding = configuration.horizontalPadding
            list.layout.showsPinnedGrid = configuration.showsPinnedGrid
        }
        reconfigureVisibleRows(animated: animated)
        updateNewTabPlacement()
        view.needsLayout = true
        view.layoutSubtreeIfNeeded()
        scrollToSelection(animated: false)
        rowsDidMove()
    }

    private func applySnapshot(animated: Bool) {
        indexItems()
        pinnedList.collectionView.hasPinnedSection = !content.pinned.isEmpty
        // Each list keeps both sections, so index paths name the same section in either.
        func snapshot(of section: Section) -> NSDiffableDataSourceSnapshot<Int, TabIdentifier> {
            var snapshot = NSDiffableDataSourceSnapshot<Int, TabIdentifier>()
            snapshot.appendSections([Section.pinned.rawValue, Section.tabs.rawValue])
            snapshot.appendItems(sectionItems(section).map(\.id), toSection: section.rawValue)
            return snapshot
        }
        guard animated, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else {
            for list in lists {
                list.dataSource.apply(snapshot(of: list.section), animatingDifferences: false)
                list.layout.invalidateLayout()
            }
            return
        }
        NSAnimationContext.runAnimationGroup({ context in
            context.duration = TabSidebarMetrics.rowMoveDuration
            for list in lists {
                list.dataSource.apply(snapshot(of: list.section), animatingDifferences: true)
            }
        }, completionHandler: { [weak self] in
            MainActor.assumeMainThread { self?.rowsDidMove() }
        })
    }

    private func indexItems() {
        itemsByID = [:]
        for item in content.pinned { itemsByID[item.id] = (item, .pinned) }
        for item in content.tabs { itemsByID[item.id] = (item, .tabs) }
    }

    private func reconfigureVisibleRows(animated: Bool) {
        for row in visibleRows where !row.item.id.isEmpty {
            configure(row, id: row.item.id, animated: animated)
        }
    }

    private var visibleRows: [TabSidebarItemView] {
        lists.flatMap { $0.collectionView.visibleItems() }.compactMap { $0 as? TabSidebarItemView }
    }

    private func configure(_ row: TabSidebarItemView, id: TabIdentifier, animated: Bool) {
        guard let (item, section) = itemsByID[id] else { return }
        let isTile = section == .pinned && configuration.showsPinnedGrid
        // Pinned tabs rest on a fill as grid tiles and in the rail, and keep it as they move between the two; the hover panel's list keeps them plain.
        let hasFill = section == .pinned && (isTile || configuration.isCompact)
        let state = TabSidebarRowState(isSelected: id == content.selectedID, isPinned: section == .pinned, isCompact: configuration.isCompact,
                                       isGridTile: isTile,
                                       tileFill: hasFill ? configuration.style.color(.containerFillSecondary) : nil,
                                       railRowWidth: configuration.isCompact ? configuration.railWidth - 2 * configuration.horizontalPadding : nil)
        row.configure(item: item, state: state, animated: animated)
    }

    // MARK: - Layout

    fileprivate func layoutList() {
        let bounds = view.bounds
        let width = configuration.isCompact ? configuration.railWidth : bounds.width
        let frame = NSRect(x: 0, y: 0, width: width, height: bounds.height)
        guard frame != listContainer.frame else { return }
        // Resizing keeps the list's top offset, as SwiftUI's scroll view does; the clip view would otherwise keep its bottom.
        let tops = lists.map { listContainer.frame.height > 0 ? $0.scrollView.contentView.bounds.minY : 0 }
        listContainer.frame = frame
        updateNewTabPlacement()
        for (list, top) in zip(lists, tops) {
            let scrollView = list.scrollView
            scrollView.tile()
            list.collectionView.layoutSubtreeIfNeeded()
            let maxTop = max(0, list.collectionView.frame.height - scrollView.contentView.bounds.height)
            scrollView.contentView.scroll(to: NSPoint(x: 0, y: min(top, maxTop)))
            scrollView.reflectScrolledClipView(scrollView.contentView)
        }
        // Hosts size the list after it appears (unfurl, window resize); keep the selected tab in view.
        scrollToSelection(animated: false)
    }

    /// Each list fills its clip's width, and its height or the content's, whichever is taller, as AppKit would size it.
    @objc private func sizeDocumentViews() {
        for list in lists {
            list.sizeDocumentView()
        }
    }

    /// Pinned tabs hold the top, up to half the list; New Tab follows the last tab until the list overflows, then sticks to the foot under a line.
    private func updateNewTabPlacement() {
        let bounds = listContainer.bounds
        let newTabBlock = TabSidebarMetrics.rowHeight + TabSidebarMetrics.newTabPadding
        let pinnedHeight = pinnedList.layout.contentHeight(width: bounds.width)
        let isStuck = pinnedHeight + tabsList.layout.contentHeight(width: bounds.width) + newTabBlock > bounds.height + 0.5
        tabsList.layout.showsNewTab = !isStuck
        stickyLine.isHidden = !isStuck
        stickyNewTabButton.isHidden = !isStuck
        let stickyHeight = isStuck ? 1 + newTabBlock + TabSidebarMetrics.newTabPadding : 0
        let pinnedAreaHeight = min(pinnedHeight, (bounds.height / 2).rounded())
        pinnedList.scrollView.frame = NSRect(x: 0, y: 0, width: bounds.width, height: pinnedAreaHeight)
        tabsList.scrollView.frame = NSRect(x: 0, y: pinnedAreaHeight, width: bounds.width, height: max(0, bounds.height - pinnedAreaHeight - stickyHeight))
        stickyLine.frame = NSRect(x: 0, y: bounds.height - stickyHeight, width: bounds.width, height: 1)
        let padding = configuration.horizontalPadding
        stickyNewTabButton.frame = NSRect(x: padding, y: bounds.height - stickyHeight + 1 + TabSidebarMetrics.newTabPadding,
                                          width: max(0, bounds.width - 2 * padding), height: TabSidebarMetrics.rowHeight)
    }

    private func scrollToSelection(animated: Bool) {
        guard let id = content.selectedID, let (_, section) = itemsByID[id],
              let index = sectionItems(section).firstIndex(where: { $0.id == id }) else { return }
        let indexPath = IndexPath(item: index, section: section.rawValue)
        let list = self.list(section)
        let scrollView = list.scrollView
        scrollView.tile()
        list.collectionView.layoutSubtreeIfNeeded()
        let visible = scrollView.contentView.bounds
        guard visible.height > 0, let frame = list.layout.itemFrame(at: indexPath) else { return }
        var origin = visible.origin
        if frame.minY < visible.minY {
            origin.y = frame.minY
        } else if frame.maxY > visible.maxY {
            origin.y = frame.maxY - visible.height
        } else {
            return
        }
        if animated {
            NSAnimationContext.runAnimationGroup { context in
                context.duration = TabSidebarMetrics.rowMoveDuration
                scrollView.contentView.animator().setBoundsOrigin(origin)
            }
        } else {
            scrollView.contentView.scroll(to: origin)
        }
        scrollView.reflectScrolledClipView(scrollView.contentView)
    }

    private func makeNewTabButton() -> TabSidebarPlateButton {
        let button = TabSidebarPlateButton.newTab()
        button.action = { [weak self] in self?.onAction(.newTab) }
        return button
    }

    // MARK: - Drag reorder

    private func sectionItems(_ section: Section) -> [TabSidebarItem] {
        section == .pinned ? content.pinned : content.tabs
    }

    private func list(_ section: Section) -> TabSidebarSectionList {
        section == .pinned ? pinnedList : tabsList
    }

    /// The section's row frames, in its own collection view.
    private func rowFrames(_ section: Section) -> [Int: CGRect] {
        var frames: [Int: CGRect] = [:]
        for index in sectionItems(section).indices {
            frames[index] = list(section).layout.itemFrame(at: IndexPath(item: index, section: section.rawValue))
        }
        return frames
    }

    /// Where the drag is, in the section's collection view.
    private func location(of info: NSDraggingInfo, in section: Section) -> NSPoint {
        list(section).collectionView.convert(info.draggingLocation, from: nil)
    }

    enum Drop: Equatable {
        /// One of this list's rows, reordering within its section.
        case reorder(TabIdentifier, section: Section, gap: Int)
        /// A tab from another window, from its sidebar or tab bar.
        case tab(gap: Int)
        case url(URL, gap: Int)
        case text(String)
    }

    /// What a drop here would do, as the tab bar decides it.
    func drop(for info: NSDraggingInfo) -> Drop? {
        switch TabDrop.payload(of: info) {
        case .url(let url):
            return .url(url, gap: gap(in: .tabs, at: location(of: info, in: .tabs)))
        case .text:
            return info.draggingPasteboard.string(forType: .string).map(Drop.text)
        case .tab:
            // This list is the session's source; the row only starts it.
            // PROTOTYPE: a row the tab bar took in mid-drag isn't listed any more; it comes back as a tab dropped in.
            if (info.draggingSource as AnyObject?) === self, let draggingID, let (_, section) = itemsByID[draggingID] {
                // Pinned and unpinned tabs don't trade places; each section takes drops over its own rows, tabs also below them, New Tab included.
                let location = location(of: info, in: section)
                var zone = rowFrames(section).values.reduce(CGRect.null) { $0.union($1) }
                if section == .tabs, !zone.isNull {
                    zone.size.height = .greatestFiniteMagnitude
                }
                guard zone.minX <= location.x, location.x <= zone.maxX, zone.minY <= location.y, location.y <= zone.maxY else { return nil }
                return .reorder(draggingID, section: section, gap: gap(in: section, at: location))
            }
            return .tab(gap: gap(in: receivingSection, at: location(of: info, in: receivingSection)))
        case nil:
            return nil
        }
    }

    /// PROTOTYPE: a tab dragged in from the tab bar keeps its pinned state, so it joins the matching section.
    private var receivingSection: Section {
        NSApp.delegateTyped.tabDragAndDropManager.sourceUnit?.index.isPinnedTab == true
            && NSApp.delegateTyped.appearancePreferences.tabSidebarSplitsPinnedTabs ? .pinned : .tabs
    }

    private func isGrid(_ section: Section) -> Bool {
        section == .pinned && pinnedList.layout.showsPinnedGrid
    }

    private func gap(in section: Section, at location: NSPoint) -> Int {
        let frames = rowFrames(section)
        if isGrid(section) {
            return TabSidebarReorder.insertionGap(at: location, tileFrames: frames, tileCount: frames.count)
        }
        return TabSidebarReorder.insertionGap(atY: location.y, rowFrames: frames, rowCount: frames.count)
    }

    fileprivate func updateDrop(_ info: NSDraggingInfo?) -> NSDragOperation {
        guard let info, let drop = drop(for: info) else {
            insertionIndicator.isHidden = true
            return []
        }
        switch drop {
        case .reorder(let id, let section, let gap):
            let items = sectionItems(section)
            let source = items.firstIndex { $0.id == id }
            // Hidden when the drop would leave the order unchanged.
            let moves = source.flatMap { TabSidebarReorder.destinationIndex(movingFrom: $0, toGap: gap, count: items.count) } != nil
            showInsertionIndicator(in: section, gap: moves ? gap : nil, at: location(of: info, in: section))
            return .private
        case .tab(let gap):
            showInsertionIndicator(in: receivingSection, gap: gap, at: location(of: info, in: receivingSection))
            return .private
        case .url(_, let gap):
            showInsertionIndicator(in: .tabs, gap: gap, at: location(of: info, in: .tabs))
            return .copy
        case .text:
            insertionIndicator.isHidden = true
            return .copy
        }
    }

    /// A line between rows, or on the pinned grid a bar beside the tile on the pointer's row.
    private func showInsertionIndicator(in section: Section, gap: Int?, at location: NSPoint) {
        let spacing = section == .pinned ? TabSidebarPinnedGrid.spacing : TabSidebarMetrics.rowSpacing
        let frames = rowFrames(section)
        let thickness = TabSidebarMetrics.insertionIndicatorHeight
        if frames.isEmpty, gap != nil, showInsertionIndicatorAboveNewTab() {
            return
        }
        let collectionView = list(section).collectionView
        if insertionIndicator.superview !== collectionView {
            collectionView.addSubview(insertionIndicator)
        }
        if isGrid(section) {
            guard let gap, let (x, tile) = TabSidebarReorder.indicatorX(forGap: gap, tileFrames: frames, near: location, spacing: TabSidebarPinnedGrid.spacing) else {
                insertionIndicator.isHidden = true
                return
            }
            insertionIndicator.frame = NSRect(x: x - thickness / 2, y: tile.minY, width: thickness, height: tile.height)
            insertionIndicator.isHidden = false
            return
        }
        guard let gap, let y = TabSidebarReorder.indicatorY(forGap: gap, rowFrames: frames, spacing: spacing), let rowFrame = frames.values.first else {
            insertionIndicator.isHidden = true
            return
        }
        insertionIndicator.frame = NSRect(x: rowFrame.minX, y: y - thickness / 2, width: rowFrame.width, height: thickness)
        insertionIndicator.isHidden = false
    }

    /// With no tabs yet to drop between, the first one lands just above New Tab; the line goes there.
    private func showInsertionIndicatorAboveNewTab() -> Bool {
        let collectionView = tabsList.collectionView
        guard let button = collectionView.visibleSupplementaryViews(ofKind: TabSidebarListLayout.newTabKind)
            .compactMap({ ($0 as? TabSidebarNewTabFooter)?.button }).first else { return false }
        if insertionIndicator.superview !== collectionView {
            collectionView.addSubview(insertionIndicator)
        }
        let frame = button.convert(button.bounds, to: collectionView)
        let thickness = TabSidebarMetrics.insertionIndicatorHeight
        let y = frame.minY - TabSidebarMetrics.rowSpacing / 2
        insertionIndicator.frame = NSRect(x: frame.minX, y: y - thickness / 2, width: frame.width, height: thickness)
        insertionIndicator.isHidden = false
        return true
    }

    fileprivate func performDrop(_ info: NSDraggingInfo) -> Bool {
        defer { endDrag() }
        guard let drop = drop(for: info) else { return false }
        switch drop {
        case .reorder(let id, _, let gap):
            if let action = content.dropAction(id, atGap: gap) {
                onAction(action)
            }
        case .tab(let gap):
            onAction(.receiveTab(toIndex: gap))
        case .url(let url, let gap):
            onAction(.openURL(url, atIndex: gap))
        case .text(let text):
            onAction(.openText(text))
        }
        return true
    }

    /// Dropped beside the sidebar, past the page's edge, or well above or below it: the tab bar's rule turned sideways.
    private func isAway(_ screenPoint: NSPoint) -> Bool {
        guard let window = view.window else { return false }
        let frame = window.convertToScreen(view.convert(view.bounds, to: nil))
        return TabDrop.opensNewWindow(droppedAt: screenPoint, outside: frame, pastEdges: [.minX, .maxX])
    }

    fileprivate func endDrag() {
        insertionIndicator.isHidden = true
    }
}

// MARK: - Rows

extension TabSidebarListViewController: TabSidebarRowDelegate {

    /// The visible crash indicator of tab `id`, to anchor its explanation.
    func crashIndicator(for id: TabIdentifier) -> NSView? {
        visibleRows.first { $0.item.id == id }?.crashIndicator
    }

    func rowDidRequest(_ action: TabSidebarAction) {
        onAction(action)
    }

    func rowMenu(for id: TabIdentifier) -> NSMenu? {
        contextMenu(id)
    }

    func rowMoveAction(for id: TabIdentifier, by offset: Int) -> TabSidebarAction? {
        content.moveAction(id, by: offset)
    }

    func rowHoverDidChange(_ row: TabSidebarItemView) {
        if row.isHovered, draggingID == nil {
            onHoverChange((row.item.id, row.view.convert(row.view.bounds, to: nil)))
        } else if !visibleRows.contains(where: \.isHovered) {
            onHoverChange(nil)
        }
    }

    func rowDidBeginDrag(_ row: TabSidebarItemView, event: NSEvent) {
        onHoverChange(nil)
        draggingID = row.item.id
        onAction(.beginDrag(row.item.id))
        let item = NSDraggingItem(pasteboardWriter: TabBarViewItemPasteboardWriter())
        item.setDraggingFrame(row.view.bounds, contents: row.view.imageRepresentation())
        let session = row.view.beginDraggingSession(with: [item], event: event, source: self)
        // As the tab bar: a tab dropped away opens a window, so its image doesn't slide back.
        session.animatesToStartingPositionsOnCancelOrFail = false
    }
}

extension TabSidebarListViewController: NSDraggingSource {

    /// Private, as the tab bar's: other apps, Finder and text fields don't take a tab.
    func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation {
        context == .withinApplication ? .private : []
    }

    func draggingSession(_ session: NSDraggingSession, endedAt screenPoint: NSPoint, operation: NSDragOperation) {
        defer {
            draggingID = nil
            endDrag()
        }
        guard let id = draggingID else { return }
        let isAccepted = operation.contains(.private)
        onAction(.endDrag(id, isAccepted: isAccepted, openInNewWindowAt: !isAccepted && isAway(screenPoint) ? screenPoint : nil))
    }
}

// MARK: - Views

/// Hosts the list; takes drops and offers the sidebar's menu on empty space.
private final class TabSidebarListRootView: NSView {
    weak var controller: TabSidebarListViewController?

    override var isFlipped: Bool { true }

    override func layout() {
        super.layout()
        controller?.layoutList()
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        controller?.sidebarMenu()
    }

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        controller?.updateDrop(sender) ?? []
    }

    override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation {
        controller?.updateDrop(sender) ?? []
    }

    override func draggingExited(_ sender: NSDraggingInfo?) {
        _ = controller?.updateDrop(nil)
    }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        controller?.performDrop(sender) ?? false
    }

    override func draggingEnded(_ sender: NSDraggingInfo) {
        controller?.endDrag()
    }
}

/// One section's collection view in its own scroll view.
@MainActor
private final class TabSidebarSectionList {
    let section: TabSidebarListViewController.Section
    let layout: TabSidebarListLayout
    let collectionView = TabSidebarCollectionView()
    let scrollView = NSScrollView()
    /// Holds the collection view: AppKit sizes a collection view that is the document itself, and flashes the scrollers each time.
    let documentView = TabSidebarFlippedView()
    var dataSource: NSCollectionViewDiffableDataSource<Int, TabIdentifier>!

    init(section: TabSidebarListViewController.Section) {
        self.section = section
        layout = TabSidebarListLayout(section: section)
        collectionView.collectionViewLayout = layout
        collectionView.backgroundColors = [.clear]
        collectionView.isSelectable = false
        collectionView.setAccessibilityElement(false)
        documentView.addSubview(collectionView)
        scrollView.documentView = documentView
        scrollView.drawsBackground = false
        // The sidebar runs under the titlebar; left automatic, leaving full screen insets the list by the titlebar's height.
        scrollView.automaticallyAdjustsContentInsets = false
        scrollView.hasVerticalScroller = true
        scrollView.autohidesScrollers = true
        scrollView.horizontalScrollElasticity = .none
        scrollView.contentView.drawsBackground = false
        scrollView.contentView.postsBoundsChangedNotifications = true
        scrollView.contentView.postsFrameChangedNotifications = true
    }

    func sizeDocumentView() {
        let clip = scrollView.contentView.bounds.size
        let size = NSSize(width: clip.width, height: max(layout.collectionViewContentSize.height, clip.height))
        guard documentView.frame.size != size else { return }
        documentView.setFrameSize(size)
        collectionView.setFrameSize(size)
    }
}

private final class TabSidebarCollectionView: NSCollectionView {
    var pinnedTabsLabel = ""
    var hasPinnedSection = false

    override var isFlipped: Bool { true }

    /// Each section reaches VoiceOver as a list; the pinned one, first, is named, as the SwiftUI list's group was.
    override func accessibilityChildren() -> [Any]? {
        let children = super.accessibilityChildren()
        let setLabel = #selector(NSView.setAccessibilityLabel(_:))
        if hasPinnedSection, let section = children?.first as? NSObject, section.responds(to: setLabel) {
            section.perform(setLabel, with: pinnedTabsLabel)
        }
        // Supplementary views aren't among a collection view's accessibility children; New Tab is one, at the foot.
        let footers = visibleSupplementaryViews(ofKind: TabSidebarListLayout.newTabKind).compactMap { ($0 as? TabSidebarNewTabFooter)?.button }
        return (children ?? []) + footers
    }
}

final class TabSidebarFlippedView: NSView {
    override var isFlipped: Bool { true }
}

/// A flat fill in a palette colour, resolved for the view's appearance; also the line under pinned tabs.
final class TabSidebarColorView: NSView, NSCollectionViewElement {
    static let identifier = NSUserInterfaceItemIdentifier("TabSidebarColorView")

    var color: NSColor? { didSet { needsDisplay = true } }

    override var isFlipped: Bool { true }
    override var wantsUpdateLayer: Bool { true }

    override func updateLayer() {
        layer?.backgroundColor = color.map { resolvedCGColor($0) }
    }
}

/// New Tab while it follows the last tab.
final class TabSidebarNewTabFooter: NSView, NSCollectionViewElement {
    static let identifier = NSUserInterfaceItemIdentifier("TabSidebarNewTabFooter")

    let button = TabSidebarPlateButton.newTab()

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        addSubview(button)
    }

    required init?(coder: NSCoder) {
        fatalError("TabSidebarNewTabFooter: Bad initializer")
    }

    override var isFlipped: Bool { true }

    override func layout() {
        super.layout()
        button.frame = NSRect(x: 0, y: 0, width: bounds.width, height: TabSidebarMetrics.rowHeight)
    }
}

extension TabSidebarPlateButton {
    static func newTab() -> TabSidebarPlateButton {
        let button = TabSidebarPlateButton(glyph: DesignSystemImages.Glyphs.Size16.add, cornerRadius: TabSidebarMetrics.cornerRadius)
        button.restColor = .controlsFillPrimary
        button.label = UserText.mainMenuFileNewTab
        button.setAccessibilityIdentifier("TabSidebar.newTabButton")
        return button
    }
}

// MARK: - Layout

/// Lays out one section: pinned rows or the pinned grid and the line under them, or full-width tab rows then New Tab while it isn't stuck to the foot.
final class TabSidebarListLayout: NSCollectionViewLayout {

    let section: TabSidebarListViewController.Section

    init(section: TabSidebarListViewController.Section) {
        self.section = section
        super.init()
    }

    required init?(coder: NSCoder) {
        fatalError("TabSidebarListLayout: Bad initializer")
    }

    static let separatorKind = "TabSidebarSeparator"
    static let newTabKind = "TabSidebarNewTab"

    var horizontalPadding: CGFloat = 0 { didSet { if horizontalPadding != oldValue { invalidateLayout() } } }
    var showsNewTab = true { didSet { if showsNewTab != oldValue { invalidateLayout() } } }
    var showsPinnedGrid = false { didSet { if showsPinnedGrid != oldValue { invalidateLayout() } } }

    private var attributes: [NSCollectionViewLayoutAttributes] = []

    /// Read from the collection view, so the layout never runs ahead of the data source.
    private var counts: (pinned: Int, tabs: Int) {
        guard let collectionView, collectionView.numberOfSections == 2 else { return (0, 0) }
        return (collectionView.numberOfItems(inSection: 0), collectionView.numberOfItems(inSection: 1))
    }
    private var itemAttributes: [IndexPath: NSCollectionViewLayoutAttributes] = [:]
    private var supplementaryAttributes: [String: NSCollectionViewLayoutAttributes] = [:]
    private var contentHeight: CGFloat = 0
    private var width: CGFloat = 0
    /// The list sizes the collection view to its content, as AppKit only does for a scroll view's document.
    var onContentHeightChange: () -> Void = {}

    /// The section's height at `width`, without New Tab: paddings, rows and, under pinned tabs, the line.
    func contentHeight(width: CGFloat) -> CGFloat {
        let metrics = TabSidebarMetrics.self
        let counts = self.counts
        switch section {
        case .pinned:
            guard counts.pinned > 0 else { return 0 }
            let rows = pinnedGrid(width: width)?.height(tileCount: counts.pinned) ?? rowsHeight(counts.pinned, spacing: TabSidebarPinnedGrid.spacing)
            return 2 * metrics.listTopPadding + rows + 1
        case .tabs:
            return metrics.listTopPadding + metrics.listBottomPadding + (counts.tabs > 0 ? rowsHeight(counts.tabs, spacing: metrics.rowSpacing) : 0)
        }
    }

    private var currentWidth: CGFloat {
        collectionView?.enclosingScrollView?.contentView.bounds.width ?? collectionView?.bounds.width ?? 0
    }

    private func rowWidth(_ width: CGFloat) -> CGFloat {
        max(0, width - 2 * horizontalPadding)
    }

    private func rowsHeight(_ count: Int, spacing: CGFloat) -> CGFloat {
        CGFloat(count) * TabSidebarMetrics.rowHeight + CGFloat(count - 1) * spacing
    }

    /// The pinned tiles' geometry at this list width, while pinned tabs show as a grid.
    private func pinnedGrid(width: CGFloat) -> TabSidebarPinnedGrid? {
        showsPinnedGrid ? TabSidebarPinnedGrid(width: rowWidth(width)) : nil
    }

    func itemFrame(at indexPath: IndexPath) -> CGRect? {
        itemAttributes[indexPath]?.frame
    }

    override func prepare() {
        super.prepare()
        let metrics = TabSidebarMetrics.self
        width = currentWidth
        attributes = []
        itemAttributes = [:]
        supplementaryAttributes = [:]
        let rowWidth = self.rowWidth(width)
        let counts = self.counts
        var y = section == .pinned && counts.pinned == 0 ? 0 : metrics.listTopPadding

        func addRows(count: Int, section: Int, spacing: CGFloat) {
            for index in 0..<count {
                let indexPath = IndexPath(item: index, section: section)
                let item = NSCollectionViewLayoutAttributes(forItemWith: indexPath)
                item.frame = CGRect(x: horizontalPadding, y: y, width: rowWidth, height: metrics.rowHeight)
                attributes.append(item)
                itemAttributes[indexPath] = item
                y += metrics.rowHeight + (index < count - 1 ? spacing : 0)
            }
        }

        if let grid = pinnedGrid(width: width) {
            for index in 0..<counts.pinned {
                let indexPath = IndexPath(item: index, section: 0)
                let item = NSCollectionViewLayoutAttributes(forItemWith: indexPath)
                item.frame = grid.frame(at: index).offsetBy(dx: horizontalPadding, dy: y)
                attributes.append(item)
                itemAttributes[indexPath] = item
            }
            y += grid.height(tileCount: counts.pinned)
        } else {
            // PROTOTYPE: pinned rows in the rail sit as far apart as the open sidebar's pinned tiles.
            addRows(count: counts.pinned, section: 0, spacing: TabSidebarPinnedGrid.spacing)
        }
        // PROTOTYPE: with only pinned tabs in the sidebar, nothing follows the pins to set apart.
        if counts.pinned > 0, !NSApp.delegateTyped.appearancePreferences.tabSidebarSplitsPinnedTabs {
            // Edge to edge, as the lines at the sidebar's head and foot.
            let separator = NSCollectionViewLayoutAttributes(forSupplementaryViewOfKind: Self.separatorKind, with: IndexPath(item: 0, section: 0))
            separator.frame = CGRect(x: 0, y: y + metrics.listTopPadding, width: width, height: 1)
            attributes.append(separator)
            supplementaryAttributes[Self.separatorKind] = separator
            y += 1 + metrics.listTopPadding
        }
        addRows(count: counts.tabs, section: 1, spacing: metrics.rowSpacing)
        if section == .tabs {
            y += metrics.listBottomPadding
        }
        if section == .tabs, showsNewTab {
            let newTab = NSCollectionViewLayoutAttributes(forSupplementaryViewOfKind: Self.newTabKind, with: IndexPath(item: 0, section: 1))
            newTab.frame = CGRect(x: horizontalPadding, y: y, width: rowWidth, height: metrics.rowHeight + metrics.newTabPadding)
            attributes.append(newTab)
            supplementaryAttributes[Self.newTabKind] = newTab
            y += metrics.rowHeight + metrics.newTabPadding
        }
        if contentHeight != y {
            contentHeight = y
            onContentHeightChange()
        }
    }

    override var collectionViewContentSize: NSSize {
        NSSize(width: width, height: contentHeight)
    }

    override func layoutAttributesForElements(in rect: NSRect) -> [NSCollectionViewLayoutAttributes] {
        attributes.filter { $0.frame.intersects(rect) }
    }

    override func layoutAttributesForItem(at indexPath: IndexPath) -> NSCollectionViewLayoutAttributes? {
        itemAttributes[indexPath]
    }

    override func layoutAttributesForSupplementaryView(ofKind elementKind: NSCollectionView.SupplementaryElementKind,
                                                       at indexPath: IndexPath) -> NSCollectionViewLayoutAttributes? {
        supplementaryAttributes[elementKind]
    }

    override func shouldInvalidateLayout(forBoundsChange newBounds: NSRect) -> Bool {
        newBounds.width != width
    }
}
