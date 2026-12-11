//
//  TabSidebarItemView.swift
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
import WebKit

/// What a row shows, besides its item.
struct TabSidebarRowState: Equatable {
    var isSelected = false
    var isPinned = false
    var isCompact = false
    /// A tile of the pinned grid: favicon only.
    var isGridTile = false
    /// The tile's resting fill, set once the grid has settled so moving tiles don't stack their fills.
    var tileFill: NSColor?
    /// Set in the rail, the row's final width; its favicon is placed for it while the row narrows.
    var railRowWidth: CGFloat?
}

/// Calls from a row back to its list.
@MainActor
protocol TabSidebarRowDelegate: AnyObject {
    func rowDidRequest(_ action: TabSidebarAction)
    func rowMenu(for id: TabIdentifier) -> NSMenu?
    func rowMoveAction(for id: TabIdentifier, by offset: Int) -> TabSidebarAction?
    func rowDidBeginDrag(_ row: TabSidebarItemView, event: NSEvent)
    /// The pointer entered or left the row, for the tab preview.
    func rowHoverDidChange(_ row: TabSidebarItemView)
}

/// A tab in the sidebar: drives the tab bar's cell, as `TabBarViewItem` does. A button to VoiceOver, with its buttons as actions.
final class TabSidebarItemView: NSCollectionViewItem {

    static let identifier = NSUserInterfaceItemIdentifier("TabSidebarItemView")

    weak var delegate: TabSidebarRowDelegate?

    private(set) var item = TabSidebarItem(id: "", title: "")
    private(set) var state = TabSidebarRowState()
    private(set) var isHovered = false
    /// A grid tile's resting plate, under the cell's selected plate and hover overlay.
    let tileFillView = TabSidebarColorView()

    var cell: TabBarItemCellView {
        view as! TabBarItemCellView // swiftlint:disable:this force_cast
    }

    override func loadView() {
        let cell = TabBarItemCellView()
        cell.translatesAutoresizingMaskIntoConstraints = true
        cell.isVertical = true
        cell.target = self
        cell.mouseOverView.delegate = self
        tileFillView.wantsLayer = true
        tileFillView.layer?.cornerRadius = TabSidebarMetrics.cornerRadius
        tileFillView.layer?.cornerCurve = .circular
        tileFillView.autoresizingMask = [.width, .height]
        tileFillView.alphaValue = 0
        cell.addSubview(tileFillView, positioned: .below, relativeTo: nil)
        let menu = NSMenu()
        menu.delegate = self
        menu.autoenablesItems = false
        cell.menu = menu
        cell.setAccessibilityElement(true)
        cell.setAccessibilityRole(.button)
        // One button to VoiceOver: the cell's own buttons are its custom actions.
        cell.setAccessibilityChildren([])
        cell.accessibilityPress = { [weak self] in self?.send(TabSidebarAction.select) }
        view = cell
    }

    override func prepareForReuse() {
        super.prepareForReuse()
        isHovered = false
        item = TabSidebarItem(id: "", title: "")
    }

    func configure(item: TabSidebarItem, state: TabSidebarRowState, animated: Bool) {
        let previous = self.item
        let isNewItem = item.id != previous.id
        let wasTitleHidden = cell.widthStage.isTitleHidden
        let animated = animated && !isNewItem && view.window != nil
        self.item = item
        self.state = state
        if isNewItem {
            cell.clear()
        }
        cell.widthStage = widthStage
        cell.contentWidth = state.railRowWidth
        showTileFill(state.tileFill, animated: animated)
        configureFavicon(previous: isNewItem ? nil : previous, animated: animated)
        cell.titleView.displayTitleIfNeeded(title: displayTitle, url: item.url, isLoading: item.isLoading, animated: animated)
        cell.showAudioState(audioState)
        cell.crashIndicatorButton.isHidden = !item.showsCrashIndicator
        cell.toolTip = displayTitle
        cell.setAccessibilityLabel(displayTitle)
        cell.setAccessibilityIdentifier(state.isPinned ? "TabSidebar.pinnedTab" : "TabSidebar.tab")
        cell.setAccessibilitySelected(state.isSelected)
        cell.setAccessibilityCustomActions(accessibilityActions)
        updateSubviews()
        if animated, wasTitleHidden, !widthStage.isTitleHidden {
            fadeInTitle()
        }
    }

    /// Expanded rows use the vertical stage; the rail and the pinned grid use the tab bar's narrow ones.
    private var widthStage: TabBarItemCellView.WidthStage {
        if state.isGridTile { return .pinned }
        guard state.isCompact else { return .vertical }
        return state.isPinned ? .pinned : .withoutTitle
    }

    private var audioState: WKWebView.AudioState {
        switch item.audio {
        case .playing: .unmuted(isPlayingAudio: true)
        case .muted: .muted(isPlayingAudio: true)
        case nil: .unmuted(isPlayingAudio: false)
        }
    }

    /// As `TabBarViewItem` drives its favicon view: crossfaded favicon or letter placeholder, spinner on load, green once painted.
    private func configureFavicon(previous: TabSidebarItem?, animated: Bool) {
        let faviconView = cell.faviconView
        if previous?.favicon !== item.favicon || previous?.url != item.url {
            faviconView.displayFavicon(favicon: item.favicon, url: item.url)
        }
        if previous?.tintsFavicon != item.tintsFavicon {
            faviconView.imageTintColor = item.tintsFavicon ? .textColor : nil
        }
        if previous?.isLoading != item.isLoading {
            if item.isLoading {
                faviconView.startSpinner()
            } else {
                faviconView.stopSpinner(animated: animated)
            }
        }
        if item.isLoading {
            faviconView.refreshSpinnerColorsIfNeeded(rendered: item.hasRendered)
        }
    }

    /// Titles come in with the morph; the rail's stages hide them at once.
    /// Fades the fill in once the grid settles, and out as it starts to move.
    private func showTileFill(_ fill: NSColor?, animated: Bool) {
        if let fill {
            tileFillView.color = fill
        }
        let alpha: CGFloat = fill == nil ? 0 : 1
        guard tileFillView.alphaValue != alpha else { return }
        // Fades in once tiles settle; drops at once, so a fill never moves with a tile, even inside the morph's animation.
        guard animated, fill != nil else {
            NSAnimationContext.runAnimationGroup { context in
                context.duration = 0
                context.allowsImplicitAnimation = false
                tileFillView.alphaValue = alpha
            }
            return
        }
        NSAnimationContext.runAnimationGroup { context in
            context.duration = TabSidebarMetrics.tileFillFadeDuration
            context.timingFunction = CAMediaTimingFunction(name: .easeOut)
            tileFillView.animator().alphaValue = alpha
        }
    }

    private func fadeInTitle() {
        guard let layer = cell.titleView.layer else { return }
        let fade = CABasicAnimation(keyPath: "opacity")
        fade.fromValue = 0
        fade.toValue = 1
        fade.duration = TabSidebarMetrics.Unfurl.expand.duration
        fade.timingFunction = TabSidebarMetrics.Unfurl.expand.timing
        layer.add(fade, forKey: "unfurlFade")
    }

    /// The tab bar's rules: close on hover, and on the selected tab when there's room; in the rail it replaces the favicon.
    /// A rail row with a mute or crash button keeps its layout, so that button doesn't slide out from under the pointer.
    private func updateSubviews() {
        let hasBadge = cell.audioButton.isShown || cell.crashIndicatorButton.isShown
        let showsClose = !state.isPinned && (isHovered || (state.isSelected && !state.isCompact)) && !(widthStage == .withoutTitle && hasBadge)
        cell.closeButton.isShown = showsClose
        cell.faviconView.isShown = widthStage != .withoutTitle || !showsClose
        cell.titleView.isShown = !widthStage.isTitleHidden
        cell.needsLayout = true
        cell.refreshStateIfNeeded(isSelected: state.isSelected, isDragged: false, isMouseOver: isHovered)
    }

    private var displayTitle: String { item.title.isEmpty ? UserText.tabUntitledTitle : item.title }
    private var muteLabel: String { item.audio == .muted ? UserText.unmuteTab : UserText.muteTab }

    /// The visible crash indicator, to anchor its explanation.
    var crashIndicator: NSView? {
        item.showsCrashIndicator ? cell.crashIndicatorButton : nil
    }

    // MARK: - Hover

    private func setHovered(_ isHovered: Bool) {
        guard isHovered != self.isHovered else { return }
        self.isHovered = isHovered
        updateSubviews()
        delegate?.rowHoverDidChange(self)
    }

    /// Re-reads hover from the pointer, for rows that moved under a still one.
    func refreshHover(atWindowPoint point: NSPoint) {
        setHovered(showsPointer(atWindowPoint: point))
    }

    /// Inside the row and the list's clip view, so a row scrolled under the clip edge doesn't hover.
    private func showsPointer(atWindowPoint point: NSPoint) -> Bool {
        guard !view.isHidden, view.bounds.contains(view.convert(point, from: nil)) else { return false }
        guard let clipView = view.enclosingScrollView?.contentView else { return true }
        return clipView.bounds.contains(clipView.convert(point, from: nil))
    }

    // MARK: - Mouse

    /// Selects on press, as the tab bar does, so a dragged tab is already the selected one; dragging past the threshold starts a reorder.
    override func mouseDown(with event: NSEvent) {
        if event.isContextClick, let menu = view.menu {
            NSMenu.popUpContextMenu(menu, with: event, for: view)
            return
        }
        send(TabSidebarAction.select)
        guard let window = view.window else { return }
        let start = event.locationInWindow
        window.trackEvents(matching: [.leftMouseDragged, .leftMouseUp], timeout: .infinity, mode: .eventTracking) { next, stop in
            guard let next else { return }
            if next.type == .leftMouseUp {
                stop.pointee = true
            } else if hypot(next.locationInWindow.x - start.x, next.locationInWindow.y - start.y) > 3 {
                stop.pointee = true
                delegate?.rowDidBeginDrag(self, event: event)
            }
        }
    }

    @objc private func closeButtonAction(_ sender: Any) {
        // Each click of a quick run closes a tab, instead of counting as one multi-click.
        if let event = NSApp.currentEvent, [.leftMouseDown, .leftMouseUp].contains(event.type) {
            (NSApp as? Application)?.shouldResetClickCountForNextEventOfTypes = [.leftMouseDown, .leftMouseUp]
        }
        send(TabSidebarAction.close)
    }

    @objc private func audioButtonAction(_ sender: NSButton) {
        send(TabSidebarAction.toggleMute)
    }

    @objc private func crashButtonAction(_ sender: NSButton) {
        send(TabSidebarAction.toggleCrashInfo)
    }

    // MARK: - Accessibility

    private var accessibilityActions: [NSAccessibilityCustomAction] {
        var actions: [NSAccessibilityCustomAction] = []
        if !state.isPinned {
            actions.append(NSAccessibilityCustomAction(name: UserText.closeTab) { [weak self] in self?.send(TabSidebarAction.close) ?? false })
        }
        actions.append(NSAccessibilityCustomAction(name: UserText.tabSidebarMoveTabUp) { [weak self] in self?.move(by: -1) ?? false })
        actions.append(NSAccessibilityCustomAction(name: UserText.tabSidebarMoveTabDown) { [weak self] in self?.move(by: 1) ?? false })
        if item.audio != nil {
            actions.append(NSAccessibilityCustomAction(name: muteLabel) { [weak self] in self?.send(TabSidebarAction.toggleMute) ?? false })
        }
        if item.showsCrashIndicator {
            actions.append(NSAccessibilityCustomAction(name: UserText.tabCrashPopoverTitle) { [weak self] in self?.send(TabSidebarAction.toggleCrashInfo) ?? false })
        }
        return actions
    }

    /// Builds the action from the tab the row shows when it fires.
    @discardableResult
    private func send(_ make: (TabIdentifier) -> TabSidebarAction) -> Bool {
        delegate?.rowDidRequest(make(item.id))
        return true
    }

    private func move(by offset: Int) -> Bool {
        guard let action = delegate?.rowMoveAction(for: item.id, by: offset) else { return true }
        delegate?.rowDidRequest(action)
        return true
    }
}

extension TabSidebarItemView: MouseOverViewDelegate {

    func mouseOverView(_ mouseOverView: MouseOverView, isMouseOver: Bool) {
        guard isMouseOver, let window = view.window else {
            setHovered(false)
            return
        }
        refreshHover(atWindowPoint: window.mouseLocationOutsideOfEventStream)
    }

    /// The pointer can enter under the clip edge, then move into view.
    func mouseOverView(_ mouseOverView: MouseOverView, mouseMovedWith event: NSEvent) {
        guard mouseOverView.isMouseOver else { return }
        refreshHover(atWindowPoint: event.locationInWindow)
    }

    /// Middle-click closes the tab, as in the tab bar.
    func mouseClickView(_ mouseClickView: MouseClickView, otherMouseDownEvent: NSEvent) {
        guard case .middle = otherMouseDownEvent.button else { return }
        // Each click of a quick run closes a tab, instead of counting as one multi-click.
        (NSApp as? Application)?.shouldResetClickCountForNextEventOfTypes = [otherMouseDownEvent.type]
        send(TabSidebarAction.close)
    }
}

extension TabSidebarItemView: NSMenuDelegate {

    /// Built fresh from the list each time it opens.
    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        guard let source = delegate?.rowMenu(for: item.id) else { return }
        let items = source.items
        source.removeAllItems()
        items.forEach(menu.addItem)
    }
}
