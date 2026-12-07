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
import DesignResourcesKitIcons

/// What a row shows, besides its item.
struct TabSidebarRowState: Equatable {
    var isSelected = false
    var isPinned = false
    var isCompact = false
    /// The row's width in the rail.
    var railRowWidth: CGFloat = TabSidebarMetrics.compactWidth - 2 * TabSidebarMetrics.railListPadding
}

/// Calls from a row back to its list.
@MainActor
protocol TabSidebarRowDelegate: AnyObject {
    func rowDidRequest(_ action: TabSidebarAction)
    func rowMenu(for id: TabIdentifier) -> NSMenu?
    func rowMoveAction(for id: TabIdentifier, by offset: Int) -> TabSidebarAction?
    func rowDidBeginDrag(_ row: TabSidebarRowView, event: NSEvent)
}

final class TabSidebarItemView: NSCollectionViewItem {

    static let identifier = NSUserInterfaceItemIdentifier("TabSidebarItemView")

    var rowView: TabSidebarRowView { view as! TabSidebarRowView } // swiftlint:disable:this force_cast

    override func loadView() {
        view = TabSidebarRowView()
    }

    override func prepareForReuse() {
        super.prepareForReuse()
        rowView.prepareForReuse()
    }
}

/// A tab: favicon, fading title and accessories on a rounded plate. A button to VoiceOver, with its accessories as actions.
final class TabSidebarRowView: NSView {

    weak var delegate: TabSidebarRowDelegate?
    var strings = TabSidebarStrings.current

    private(set) var item = TabSidebarItem(id: "", title: "")
    private(set) var state = TabSidebarRowState()
    private var style: TabSidebarStyle?
    private(set) var isHovered = false

    private let plateLayer = CALayer()
    private let faviconView = TabSidebarLoadingView()
    private let titleView = TabSidebarTitleView()
    private let audioButton = TabSidebarPlateButton(glyph: DesignSystemImages.Glyphs.Size16.audio, cornerRadius: TabSidebarMetrics.accessoryCornerRadius)
    private let closeButton = TabSidebarPlateButton(glyph: DesignSystemImages.Glyphs.Size16.closeSmall, cornerRadius: TabSidebarMetrics.accessoryCornerRadius)
    /// Anchors the crash explanation.
    let crashButton = TabSidebarPlateButton(glyph: NSImage(resource: .tabCrash), cornerRadius: TabSidebarMetrics.accessoryCornerRadius)
    /// The tab bar's pinned-tab badge (`TabBarViewItem.layoutForPinnedMode`), on rail favicons.
    private let railBadge = {
        let button = MouseOverButton(title: "", target: nil, action: nil)
        button.bezelStyle = .shadowlessSquare
        button.normalTintColor = NSColor(resource: .audioTabIcon)
        button.mouseDownColor = NSColor(resource: .buttonMouseDown)
        button.backgroundColor = NSColor(resource: .pinnedTabMuteStateCircle)
        button.imagePosition = .imageOnly
        button.imageScaling = .scaleNone
        button.setAccessibilityElement(false)
        return button
    }()

    init() {
        super.init(frame: .zero)
        wantsLayer = true
        layer?.masksToBounds = true
        clipsToBounds = true
        plateLayer.cornerRadius = TabSidebarMetrics.cornerRadius
        plateLayer.cornerCurve = .circular
        layer?.addSublayer(plateLayer)
        for button in [crashButton, audioButton, closeButton] {
            button.restColor = nil
            button.hoverColor = .controlsFillPrimary
            button.pressedColor = .controlsFillTertiary
            button.setAccessibilityElement(false)
        }
        audioButton.action = { [weak self] in self?.send(.toggleMute) }
        closeButton.action = { [weak self] in self?.send(.close) }
        closeButton.label = strings.closeTab
        crashButton.action = { [weak self] in self?.send(.toggleCrashInfo) }
        crashButton.label = UserText.tabCrashPopoverTitle
        railBadge.target = self
        railBadge.action = #selector(railBadgeAction)
        for subview in [faviconView, titleView, crashButton, audioButton, closeButton, railBadge] {
            addSubview(subview)
        }
        setAccessibilityElement(true)
        setAccessibilityRole(.button)
        addTrackingArea(hoverTrackingArea)
    }

    required init?(coder: NSCoder) {
        fatalError("TabSidebarRowView: Bad initializer")
    }

    private lazy var hoverTrackingArea = makeHoverTrackingArea()

    /// Bounds clipped to the scroll view, not `visibleRect`: an unclipped row's visible rect spans its whole superview.
    private func makeHoverTrackingArea() -> NSTrackingArea {
        var rect = bounds
        if let clipView = enclosingScrollView?.contentView {
            rect = rect.intersection(convert(clipView.bounds, from: clipView))
        }
        return NSTrackingArea(rect: rect.isNull ? .zero : rect, options: [.mouseEnteredAndExited, .activeInActiveApp], owner: self)
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        removeTrackingArea(hoverTrackingArea)
        hoverTrackingArea = makeHoverTrackingArea()
        addTrackingArea(hoverTrackingArea)
    }

    override var isFlipped: Bool { true }

    override func prepareForReuse() {
        super.prepareForReuse()
        isHovered = false
        item = TabSidebarItem(id: "", title: "")
    }

    func configure(item: TabSidebarItem, state: TabSidebarRowState, style: TabSidebarStyle, animated: Bool) {
        let isNewItem = item.id != self.item.id
        let wasCompact = self.state.isCompact
        let animated = animated && !isNewItem && window != nil
        self.item = item
        self.state = state
        if self.style != style {
            self.style = style
            [crashButton, audioButton, closeButton].forEach { $0.style = style }
            faviconView.style = style
            titleView.textColor = style.color(.textPrimary)
        }
        faviconView.configure(favicon: item.favicon, isLoading: item.isLoading, animated: animated)
        titleView.title = title
        audioButton.setGlyph(item.audio == .muted ? DesignSystemImages.Glyphs.Size16.audioMute : DesignSystemImages.Glyphs.Size16.audio)
        audioButton.label = muteLabel
        configureRailBadge()
        toolTip = title
        setAccessibilityLabel(title)
        setAccessibilityIdentifier(state.isPinned ? "TabSidebar.pinnedTab" : "TabSidebar.tab")
        if isNewItem || wasCompact != state.isCompact {
            titleView.setShown(!state.isCompact, animated: animated && wasCompact != state.isCompact)
        }
        updateAccessoryVisibility()
        updateFill(animated: animated)
        needsLayout = true
    }

    private var title: String { item.title.isEmpty ? strings.untitled : item.title }
    private var muteLabel: String { item.audio == .muted ? strings.unmuteTab : strings.muteTab }

    /// In the rail only the selected tab closes, and only while hovered, in place of its favicon.
    private var showsClose: Bool {
        guard !state.isPinned else { return false }
        return state.isCompact ? state.isSelected && isHovered : isHovered || state.isSelected
    }

    private var showsAudio: Bool { !state.isCompact && item.audio != nil }
    private var showsCrash: Bool { !state.isCompact && item.showsCrashIndicator }
    /// Stays clickable beside the rail's close button, so mute is always one click away.
    private var showsRailBadge: Bool { state.isCompact && item.railBadge != nil }

    /// The visible crash indicator, to anchor its explanation.
    var crashIndicator: NSView? {
        if showsCrash { return crashButton }
        return showsRailBadge && item.railBadge == .crash ? railBadge : nil
    }

    private func configureRailBadge() {
        switch item.railBadge {
        case .crash:
            railBadge.image = railBadgeGlyph(.tabCrash)
            railBadge.toolTip = UserText.tabCrashPopoverTitle
        case .audio(let audio):
            railBadge.image = railBadgeGlyph(audio == .muted ? .audioMute : .audio)
            railBadge.toolTip = muteLabel
        case nil:
            break
        }
    }

    private func railBadgeGlyph(_ resource: ImageResource) -> NSImage {
        let glyph = NSImage(resource: resource).copy() as? NSImage ?? NSImage(resource: resource)
        glyph.size = NSSize(width: TabSidebarMetrics.railBadgeGlyphSize, height: TabSidebarMetrics.railBadgeGlyphSize)
        return glyph
    }

    @objc private func railBadgeAction() {
        send(item.railBadge == .crash ? .toggleCrashInfo : .toggleMute)
    }

    private var accessoryWidth: CGFloat {
        guard !state.isCompact else { return 0 }
        let count = CGFloat((showsCrash ? 1 : 0) + (showsAudio ? 1 : 0) + (showsClose ? 1 : 0))
        guard count > 0 else { return 0 }
        return count * TabSidebarMetrics.accessoryButtonSize + (count - 1) * TabSidebarMetrics.accessorySpacing
    }

    /// Centres the favicon in a rail row.
    private var railFaviconInset: CGFloat { (state.railRowWidth - TabSidebarMetrics.faviconSize) / 2 }

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        plateLayer.frame = bounds
        CATransaction.commit()

        let metrics = TabSidebarMetrics.self
        let leading = state.isCompact ? railFaviconInset : metrics.rowHorizontalPadding
        let midY = bounds.height / 2
        let ring = metrics.loadingRingSize
        faviconView.frame = NSRect(x: leading + (metrics.faviconSize - ring) / 2, y: midY - ring / 2, width: ring, height: ring)

        let titleX = leading + metrics.faviconSize + metrics.rowContentSpacing
        let accessories = accessoryWidth > 0 ? accessoryWidth + metrics.rowContentSpacing : 0
        let titleWidth = max(0, bounds.width - metrics.rowHorizontalPadding - accessories - titleX)
        titleView.frame = NSRect(x: titleX, y: 0, width: titleWidth, height: bounds.height)

        let side = metrics.accessoryButtonSize
        let buttonY = midY - side / 2
        if state.isCompact {
            // Centred over the favicon it replaces.
            closeButton.frame = NSRect(x: railFaviconInset + (metrics.faviconSize - side) / 2, y: buttonY, width: side, height: side)
            // Hangs off the row's top-right corner, clear of the close button over the favicon.
            let badge = TabSidebarMetrics.railBadgeSize
            let overhang = TabSidebarMetrics.railBadgeOverhang
            railBadge.frame = NSRect(x: state.railRowWidth + overhang - badge, y: -overhang, width: badge, height: badge)
            railBadge.cornerRadius = railBadge.frame.height / 2
        } else {
            var x = bounds.width - metrics.rowHorizontalPadding - side
            closeButton.frame = NSRect(x: x, y: buttonY, width: side, height: side)
            if !closeButton.isHidden { x -= side + metrics.accessorySpacing }
            audioButton.frame = NSRect(x: x, y: buttonY, width: side, height: side)
            if !audioButton.isHidden { x -= side + metrics.accessorySpacing }
            crashButton.frame = NSRect(x: x, y: buttonY, width: side, height: side)
        }
    }

    // MARK: - Fill and hover

    private func updateFill(animated: Bool) {
        guard let style else { return }
        let surface = style.color(.surfacePrimary)
        let color: CGColor? = if state.isSelected {
            resolvedCGColor(surface)
        } else if isHovered {
            resolvedCGColor(surface, alpha: TabSidebarMetrics.hoverOpacity)
        } else if state.isPinned {
            resolvedCGColor(style.color(.controlsFillPrimary))
        } else {
            nil
        }
        TabSidebarFill.set(plateLayer, to: color, animated: animated)
    }

    /// The badge's overhang stays clickable outside the row's bounds.
    override func hitTest(_ point: NSPoint) -> NSView? {
        if showsRailBadge, let superview, railBadge.frame.contains(convert(point, from: superview)) {
            return railBadge
        }
        return super.hitTest(point)
    }

    private func updateAccessoryVisibility() {
        closeButton.isHidden = !showsClose
        audioButton.isHidden = !showsAudio
        crashButton.isHidden = !showsCrash
        railBadge.isHidden = !showsRailBadge
        // The rail badge hangs past the row's corner.
        clipsToBounds = !showsRailBadge
        layer?.masksToBounds = !showsRailBadge
        faviconView.alphaValue = state.isCompact && showsClose ? 0 : 1
    }

    private func setHovered(_ isHovered: Bool) {
        guard isHovered != self.isHovered else { return }
        self.isHovered = isHovered
        updateAccessoryVisibility()
        updateFill(animated: true)
        needsLayout = true
    }

    /// Re-reads hover from the pointer, for rows that moved under a still one.
    func refreshHover(atWindowPoint point: NSPoint) {
        setHovered(!isHidden && bounds.contains(convert(point, from: nil)))
    }

    override func mouseEntered(with event: NSEvent) {
        setHovered(true)
    }

    override func mouseExited(with event: NSEvent) {
        setHovered(false)
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateFill(animated: false)
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        guard window == nil else { return }
        setHovered(false)
    }

    // MARK: - Mouse

    override var mouseDownCanMoveWindow: Bool { false }

    /// Selects on release, as a button does; dragging past the threshold starts a reorder instead.
    override func mouseDown(with event: NSEvent) {
        guard let window else { return }
        let start = event.locationInWindow
        window.trackEvents(matching: [.leftMouseDragged, .leftMouseUp], timeout: .infinity, mode: .eventTracking) { next, stop in
            guard let next else { return }
            if next.type == .leftMouseUp {
                stop.pointee = true
                if bounds.contains(convert(next.locationInWindow, from: nil)) {
                    delegate?.rowDidRequest(.select(item.id))
                }
            } else if hypot(next.locationInWindow.x - start.x, next.locationInWindow.y - start.y) > 3 {
                stop.pointee = true
                delegate?.rowDidBeginDrag(self, event: event)
            }
        }
    }

    /// Middle-click closes the tab, as in the tab bar.
    override func otherMouseDown(with event: NSEvent) {
        guard event.buttonNumber == 2 else {
            super.otherMouseDown(with: event)
            return
        }
        // Each click of a quick run closes a tab, instead of counting as one multi-click.
        (NSApp as? Application)?.shouldResetClickCountForNextEventOfTypes = [event.type]
        send(.close)
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        delegate?.rowMenu(for: item.id)
    }

    // MARK: - Accessibility

    override func isAccessibilitySelected() -> Bool {
        state.isSelected
    }

    override func accessibilityPerformPress() -> Bool {
        delegate?.rowDidRequest(.select(item.id))
        return true
    }

    override func accessibilityCustomActions() -> [NSAccessibilityCustomAction]? {
        var actions: [NSAccessibilityCustomAction] = []
        if !state.isPinned {
            actions.append(NSAccessibilityCustomAction(name: strings.closeTab) { [weak self] in self?.send(.close) ?? false })
        }
        actions.append(NSAccessibilityCustomAction(name: strings.moveUp) { [weak self] in self?.move(by: -1) ?? false })
        actions.append(NSAccessibilityCustomAction(name: strings.moveDown) { [weak self] in self?.move(by: 1) ?? false })
        if item.audio != nil {
            actions.append(NSAccessibilityCustomAction(name: muteLabel) { [weak self] in self?.send(.toggleMute) ?? false })
        }
        if item.showsCrashIndicator {
            actions.append(NSAccessibilityCustomAction(name: UserText.tabCrashPopoverTitle) { [weak self] in self?.send(.toggleCrashInfo) ?? false })
        }
        return actions
    }

    private enum RowAction {
        case close
        case toggleMute
        case toggleCrashInfo
    }

    @discardableResult
    private func send(_ action: RowAction) -> Bool {
        switch action {
        case .close: delegate?.rowDidRequest(.close(item.id))
        case .toggleMute: delegate?.rowDidRequest(.toggleMute(item.id))
        case .toggleCrashInfo: delegate?.rowDidRequest(.toggleCrashInfo(item.id))
        }
        return true
    }

    private func move(by offset: Int) -> Bool {
        guard let action = delegate?.rowMoveAction(for: item.id, by: offset) else { return true }
        delegate?.rowDidRequest(action)
        return true
    }
}

/// A one-line title that fades out at its trailing edge when it doesn't fit, instead of ending in an ellipsis.
final class TabSidebarTitleView: NSView {

    var title = "" { didSet { if title != oldValue { invalidateText() } } }
    var textColor: NSColor = .labelColor { didSet { needsDisplay = true } }

    private let fadeMask = TabSidebarFadeMaskLayer()
    private var textSize: NSSize?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layerContentsRedrawPolicy = .onSetNeedsDisplay
        layer?.masksToBounds = true
        setAccessibilityElement(false)
    }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        fadeMask.contentsScale = window?.backingScaleFactor ?? 2
        fadeMask.setNeedsDisplay()
    }

    required init?(coder: NSCoder) {
        fatalError("TabSidebarTitleView: Bad initializer")
    }

    override var isFlipped: Bool { true }

    static let font = NSFont.systemFont(ofSize: TabSidebarMetrics.titleFontSize)

    private var attributes: [NSAttributedString.Key: Any] {
        [.font: Self.font, .foregroundColor: textColor]
    }

    private func invalidateText() {
        textSize = nil
        needsDisplay = true
        needsLayout = true
    }

    private var measuredSize: NSSize {
        if let textSize { return textSize }
        let size = (title as NSString).size(withAttributes: [.font: Self.font])
        textSize = size
        return size
    }

    override func layout() {
        super.layout()
        let isTruncated = measuredSize.width > bounds.width + 0.5
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        if isTruncated, bounds.width > 0 {
            fadeMask.frame = bounds
            layer?.mask = fadeMask
        } else {
            layer?.mask = nil
        }
        CATransaction.commit()
    }

    override func draw(_ dirtyRect: NSRect) {
        let size = measuredSize
        (title as NSString).draw(at: NSPoint(x: 0, y: (bounds.height - size.height) / 2), withAttributes: attributes)
    }

    /// Titles come in with the morph and leave ahead of it.
    func setShown(_ isShown: Bool, animated: Bool) {
        let opacity: Float = isShown ? 1 : 0
        guard let layer else { return }
        if animated {
            let fade = CABasicAnimation(keyPath: "opacity")
            fade.fromValue = layer.presentation()?.opacity ?? layer.opacity
            fade.toValue = opacity
            fade.duration = isShown ? TabSidebarMetrics.unfurlDuration : TabSidebarMetrics.titleFadeOutDuration
            fade.timingFunction = isShown ? TabSidebarMetrics.unfurlTiming : CAMediaTimingFunction(name: .easeOut)
            layer.add(fade, forKey: "unfurlFade")
        }
        alphaValue = CGFloat(opacity)
    }
}

/// Opaque, then fading to clear over the last `titleFadeLength` points; drawn by Core Graphics, as SwiftUI's gradients are.
private final class TabSidebarFadeMaskLayer: CALayer {

    private static let gradient = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB),
                                             colors: [NSColor.black.cgColor, NSColor.clear.cgColor] as CFArray,
                                             locations: [0, 1])

    override init() {
        super.init()
        needsDisplayOnBoundsChange = true
    }

    override init(layer: Any) {
        super.init(layer: layer)
    }

    required init?(coder: NSCoder) {
        fatalError("TabSidebarFadeMaskLayer: Bad initializer")
    }

    override func draw(in context: CGContext) {
        let fadeStart = max(0, bounds.width - TabSidebarMetrics.titleFadeLength)
        context.setFillColor(NSColor.black.cgColor)
        context.fill(CGRect(x: 0, y: 0, width: fadeStart, height: bounds.height))
        guard let gradient = Self.gradient else { return }
        context.clip(to: CGRect(x: fadeStart, y: 0, width: bounds.width - fadeStart, height: bounds.height))
        context.drawLinearGradient(gradient, start: CGPoint(x: fadeStart, y: 0), end: CGPoint(x: bounds.width, y: 0), options: [])
    }
}
