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

/// The sidebar's scrolling list: pinned rows, a line, tab rows, and New Tab, which sticks to the foot once the list overflows.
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

    private let listLayout = TabSidebarListLayout()
    private lazy var collectionView = TabSidebarCollectionView()
    private let scrollView = NSScrollView()
    /// Holds the collection view: AppKit sizes a collection view that is the document itself, and flashes the scrollers each time.
    private let documentView = TabSidebarFlippedView()
    /// The list at its own width: the rail's when compact, however wide the host's clip still is.
    private let listContainer = TabSidebarFlippedView()
    private let stickyLine = TabSidebarColorView()
    private lazy var stickyNewTabButton = makeNewTabButton()
    private let insertionIndicator = TabSidebarColorView()
    private var dataSource: NSCollectionViewDiffableDataSource<Int, TabIdentifier>!
    private var itemsByID: [TabIdentifier: (item: TabSidebarItem, section: Section)] = [:]
    /// The row this list is dragging, while it drags one.
    var draggingID: TabIdentifier?
    /// The tab whose crash explanation is open, and the indicator it hangs from.
    var crashInfoAnchor: (id: TabIdentifier, view: NSView)?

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

        collectionView.collectionViewLayout = listLayout
        collectionView.backgroundColors = [.clear]
        collectionView.isSelectable = false
        collectionView.register(TabSidebarItemView.self, forItemWithIdentifier: TabSidebarItemView.identifier)
        collectionView.register(TabSidebarColorView.self, forSupplementaryViewOfKind: TabSidebarListLayout.separatorKind,
                                withIdentifier: TabSidebarColorView.identifier)
        collectionView.register(TabSidebarNewTabFooter.self, forSupplementaryViewOfKind: TabSidebarListLayout.newTabKind,
                                withIdentifier: TabSidebarNewTabFooter.identifier)
        collectionView.setAccessibilityElement(false)
        collectionView.pinnedTabsLabel = UserText.tabSidebarPinnedTabs

        documentView.addSubview(collectionView)
        scrollView.documentView = documentView
        scrollView.drawsBackground = false
        scrollView.hasVerticalScroller = true
        scrollView.autohidesScrollers = true
        scrollView.horizontalScrollElasticity = .none
        scrollView.contentView.drawsBackground = false
        scrollView.contentView.postsBoundsChangedNotifications = true
        NotificationCenter.default.addObserver(self, selector: #selector(listDidScroll), name: NSView.boundsDidChangeNotification, object: scrollView.contentView)
        scrollView.contentView.postsFrameChangedNotifications = true
        NotificationCenter.default.addObserver(self, selector: #selector(sizeDocumentView), name: NSView.frameDidChangeNotification, object: scrollView.contentView)
        listLayout.onContentHeightChange = { [weak self] in self?.sizeDocumentView() }

        insertionIndicator.isHidden = true
        insertionIndicator.wantsLayer = true
        insertionIndicator.layer?.cornerRadius = TabSidebarMetrics.insertionIndicatorHeight / 2
        insertionIndicator.layer?.zPosition = 10
        collectionView.addSubview(insertionIndicator)

        listContainer.addSubview(scrollView)
        listContainer.addSubview(stickyLine)
        listContainer.addSubview(stickyNewTabButton)
        root.addSubview(listContainer)
        view = root

        dataSource = NSCollectionViewDiffableDataSource(collectionView: collectionView) { [weak self] collectionView, indexPath, id in
            let item = collectionView.makeItem(withIdentifier: TabSidebarItemView.identifier, for: indexPath)
            if let self, let row = item as? TabSidebarItemView {
                row.delegate = self
                configure(row, id: id, animated: false)
            }
            return item
        }
        dataSource.supplementaryViewProvider = { [weak self] collectionView, kind, indexPath in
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
        applySnapshot(animated: false)
        applyConfiguration(animated: false)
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
            for case let item as TabSidebarItemView in collectionView.visibleItems() {
                item.refreshHover(atWindowPoint: point)
            }
        }
        guard let (id, anchor) = crashInfoAnchor else { return }
        let isShown = crashIndicator(for: id) === anchor && collectionView.visibleRect.intersects(anchor.convert(anchor.bounds, to: collectionView))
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
        NSAnimationContext.runAnimationGroup { context in
            let unfurl = TabSidebarMetrics.Unfurl.to(configuration.layout)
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
        collectionView.visibleSupplementaryViews(ofKind: TabSidebarListLayout.separatorKind).forEach { ($0 as? TabSidebarColorView)?.color = style.color(.surfaceDecorationPrimary) }
        collectionView.visibleSupplementaryViews(ofKind: TabSidebarListLayout.newTabKind).forEach { ($0 as? TabSidebarNewTabFooter)?.button.style = style }
        listLayout.horizontalPadding = configuration.horizontalPadding
        listLayout.showsPinnedGrid = configuration.showsPinnedGrid
        reconfigureVisibleRows(animated: animated)
        view.needsLayout = true
        view.layoutSubtreeIfNeeded()
        scrollToSelection(animated: false)
        rowsDidMove()
    }

    private func applySnapshot(animated: Bool) {
        indexItems()
        var snapshot = NSDiffableDataSourceSnapshot<Int, TabIdentifier>()
        snapshot.appendSections([Section.pinned.rawValue, Section.tabs.rawValue])
        snapshot.appendItems(content.pinned.map(\.id), toSection: Section.pinned.rawValue)
        snapshot.appendItems(content.tabs.map(\.id), toSection: Section.tabs.rawValue)
        collectionView.hasPinnedSection = !content.pinned.isEmpty
        guard animated, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else {
            dataSource.apply(snapshot, animatingDifferences: false)
            listLayout.invalidateLayout()
            return
        }
        NSAnimationContext.runAnimationGroup({ context in
            context.duration = TabSidebarMetrics.rowMoveDuration
            dataSource.apply(snapshot, animatingDifferences: true)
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
        for item in collectionView.visibleItems() {
            guard let row = item as? TabSidebarItemView, !row.item.id.isEmpty else { continue }
            configure(row, id: row.item.id, animated: animated)
        }
    }

    private func configure(_ row: TabSidebarItemView, id: TabIdentifier, animated: Bool) {
        guard let (item, section) = itemsByID[id] else { return }
        let isTile = section == .pinned && configuration.showsPinnedGrid
        let state = TabSidebarRowState(isSelected: id == content.selectedID, isPinned: section == .pinned, isCompact: configuration.isCompact,
                                       tileFill: isTile ? configuration.style.color(.controlsFillPrimary) : nil,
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
        let top = listContainer.frame.height > 0 ? scrollView.contentView.bounds.minY : 0
        listContainer.frame = frame
        updateNewTabPlacement()
        scrollView.tile()
        collectionView.layoutSubtreeIfNeeded()
        let maxTop = max(0, collectionView.frame.height - scrollView.contentView.bounds.height)
        scrollView.contentView.scroll(to: NSPoint(x: 0, y: min(top, maxTop)))
        scrollView.reflectScrolledClipView(scrollView.contentView)
        // Hosts size the list after it appears (unfurl, window resize); keep the selected tab in view.
        scrollToSelection(animated: false)
    }

    /// The list fills the clip's width, and its height or the content's, whichever is taller, as AppKit would size it.
    @objc private func sizeDocumentView() {
        let clip = scrollView.contentView.bounds.size
        let size = NSSize(width: clip.width, height: max(listLayout.collectionViewContentSize.height, clip.height))
        guard documentView.frame.size != size else { return }
        documentView.setFrameSize(size)
        collectionView.setFrameSize(size)
    }

    /// New Tab follows the last tab until the list overflows, then sticks to the foot under a line.
    private func updateNewTabPlacement() {
        let bounds = listContainer.bounds
        let newTabBlock = TabSidebarMetrics.rowHeight + TabSidebarMetrics.newTabPadding
        let isStuck = listLayout.listContentHeight + newTabBlock > bounds.height + 0.5
        listLayout.showsNewTab = !isStuck
        stickyLine.isHidden = !isStuck
        stickyNewTabButton.isHidden = !isStuck
        let stickyHeight = isStuck ? 1 + newTabBlock + TabSidebarMetrics.newTabPadding : 0
        scrollView.frame = NSRect(x: 0, y: 0, width: bounds.width, height: bounds.height - stickyHeight)
        stickyLine.frame = NSRect(x: 0, y: bounds.height - stickyHeight, width: bounds.width, height: 1)
        let padding = configuration.horizontalPadding
        stickyNewTabButton.frame = NSRect(x: padding, y: bounds.height - stickyHeight + 1 + TabSidebarMetrics.newTabPadding,
                                          width: max(0, bounds.width - 2 * padding), height: TabSidebarMetrics.rowHeight)
    }

    private func scrollToSelection(animated: Bool) {
        guard let id = content.selectedID, let index = content.tabs.firstIndex(where: { $0.id == id }) else { return }
        let indexPath = IndexPath(item: index, section: Section.tabs.rawValue)
        scrollView.tile()
        collectionView.layoutSubtreeIfNeeded()
        let visible = scrollView.contentView.bounds
        guard visible.height > 0, let frame = listLayout.itemFrame(at: indexPath) else { return }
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

    private func rowFrames(_ section: Section) -> [Int: CGRect] {
        var frames: [Int: CGRect] = [:]
        for index in sectionItems(section).indices {
            frames[index] = listLayout.itemFrame(at: IndexPath(item: index, section: section.rawValue))
        }
        return frames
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
        let location = collectionView.convert(info.draggingLocation, from: nil)
        switch TabDrop.payload(of: info) {
        case .url(let url):
            return .url(url, gap: gap(in: .tabs, at: location))
        case .text:
            return info.draggingPasteboard.string(forType: .string).map(Drop.text)
        case .tab:
            // This list is the session's source; the row only starts it.
            if (info.draggingSource as AnyObject?) === self, let draggingID {
                // Pinned and unpinned tabs don't trade places; each section takes drops over its own rows.
                guard let (_, section) = itemsByID[draggingID] else { return nil }
                let zone = rowFrames(section).values.reduce(CGRect.null) { $0.union($1) }
                guard zone.contains(location) else { return nil }
                return .reorder(draggingID, section: section, gap: gap(in: section, at: location))
            }
            return .tab(gap: gap(in: .tabs, at: location))
        case nil:
            return nil
        }
    }

    private func isGrid(_ section: Section) -> Bool {
        section == .pinned && listLayout.showsPinnedGrid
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
        let location = collectionView.convert(info.draggingLocation, from: nil)
        switch drop {
        case .reorder(let id, let section, let gap):
            let items = sectionItems(section)
            let source = items.firstIndex { $0.id == id }
            // Hidden when the drop would leave the order unchanged.
            let moves = source.flatMap { TabSidebarReorder.destinationIndex(movingFrom: $0, toGap: gap, count: items.count) } != nil
            showInsertionIndicator(in: section, gap: moves ? gap : nil, at: location)
            return .private
        case .tab(let gap):
            showInsertionIndicator(in: .tabs, gap: gap, at: location)
            return .private
        case .url(_, let gap):
            showInsertionIndicator(in: .tabs, gap: gap, at: location)
            return .copy
        case .text:
            insertionIndicator.isHidden = true
            return .copy
        }
    }

    /// A line between rows, or on the pinned grid a bar beside the tile on the pointer's row.
    private func showInsertionIndicator(in section: Section, gap: Int?, at location: NSPoint) {
        let spacing = TabSidebarMetrics.rowSpacing
        let frames = rowFrames(section)
        let thickness = TabSidebarMetrics.insertionIndicatorHeight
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
        collectionView.visibleItems().lazy
            .compactMap { $0 as? TabSidebarItemView }
            .first { $0.item.id == id }?
            .crashIndicator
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
        } else if !collectionView.visibleItems().contains(where: { ($0 as? TabSidebarItemView)?.isHovered == true }) {
            onHoverChange(nil)
        }
    }

    func rowDidBeginDrag(_ row: TabSidebarItemView, event: NSEvent) {
        onHoverChange(nil)
        draggingID = row.item.id
        onAction(.beginDrag(row.item.id))
        let item = NSDraggingItem(pasteboardWriter: TabBarViewItemPasteboardWriter())
        item.setDraggingFrame(row.view.bounds, contents: row.view.dragImage())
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

extension NSView {
    /// The row as drawn, layers included, for its drag.
    func dragImage() -> NSImage {
        let image = NSImage(size: bounds.size)
        if let rep = bitmapImageRepForCachingDisplay(in: bounds) {
            cacheDisplay(in: bounds, to: rep)
            image.addRepresentation(rep)
        }
        return image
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
        return children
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

/// Pinned rows or the pinned grid, the line under them, full-width tab rows, then New Tab while it isn't stuck to the foot.
final class TabSidebarListLayout: NSCollectionViewLayout {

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

    /// The list's height without New Tab: paddings, rows and the line.
    var listContentHeight: CGFloat {
        let metrics = TabSidebarMetrics.self
        let counts = self.counts
        var height = metrics.listTopPadding + metrics.listBottomPadding
        if counts.pinned > 0 {
            height += pinnedGrid(width: currentWidth)?.height(tileCount: counts.pinned) ?? rowsHeight(counts.pinned)
            height += 1 + 2 * metrics.listTopPadding
        }
        if counts.tabs > 0 {
            height += rowsHeight(counts.tabs)
        }
        return height
    }

    private var currentWidth: CGFloat {
        collectionView?.enclosingScrollView?.contentView.bounds.width ?? collectionView?.bounds.width ?? 0
    }

    private func rowWidth(_ width: CGFloat) -> CGFloat {
        max(0, width - 2 * horizontalPadding)
    }

    private func rowsHeight(_ count: Int) -> CGFloat {
        CGFloat(count) * TabSidebarMetrics.rowHeight + CGFloat(count - 1) * TabSidebarMetrics.rowSpacing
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
        var y = metrics.listTopPadding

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
            addRows(count: counts.pinned, section: 0, spacing: metrics.rowSpacing)
        }
        if counts.pinned > 0 {
            let separator = NSCollectionViewLayoutAttributes(forSupplementaryViewOfKind: Self.separatorKind, with: IndexPath(item: 0, section: 0))
            separator.frame = CGRect(x: metrics.separatorInset, y: y + metrics.listTopPadding, width: max(0, width - 2 * metrics.separatorInset), height: 1)
            attributes.append(separator)
            supplementaryAttributes[Self.separatorKind] = separator
            y += 1 + 2 * metrics.listTopPadding
        }
        addRows(count: counts.tabs, section: 1, spacing: metrics.rowSpacing)
        y += metrics.listBottomPadding
        if showsNewTab {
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
