//
//  SelectionToolbarPanel.swift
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
import SwiftUI

/// The window the selection toolbar and its menus each show in, above the browser window.
///
/// A window of its own rather than a view over the web view: a view there passes the clicks it doesn't use up to the
/// web view, which takes the page's focus and selection, and the web view's tracking area still sees the pointer under
/// it, so the page would hover and set the cursor beneath the toolbar. Never key, so a click leaves the page's focus
/// and selection where they are.
final class SelectionToolbarPanel: NSPanel {

    init() {
        super.init(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        // Not floating: other apps' windows cover it as they cover the browser.
        isFloatingPanel = false
        hidesOnDeactivate = false
        hasShadow = true
        backgroundColor = .clear
        isOpaque = false
        isReleasedWhenClosed = false
        animationBehavior = .none
        collectionBehavior = [.transient, .ignoresCycle, .fullScreenAuxiliary]
    }

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }

    /// Shows the panel at `frame` in screen coordinates above `parent`, which it then moves with.
    func show(at frame: NSRect, above parent: NSWindow) {
        if self.frame != frame {
            setFrame(frame, display: true)
            invalidateShadow()
        }
        // A panel already attached comes and goes with its parent, as when the app is hidden.
        if self.parent !== parent {
            self.parent?.removeChildWindow(self)
            parent.addChildWindow(self, ordered: .above)
        }
    }

    func hide() {
        parent?.removeChildWindow(self)
        orderOut(nil)
    }
}

/// Hosts the toolbar's SwiftUI content in a `SelectionToolbarPanel`.
final class SelectionToolbarHostingView<Content: View>: NSHostingView<Content> {

    /// The content's size changed, as when the toolbar expands from the chip.
    var onSizeChange: (() -> Void)?
    private var cursorTrackingArea: NSTrackingArea?

    required init(rootView: Content) {
        super.init(rootView: rootView)
        if #available(macOS 13.0, *) {
            sizingOptions = [.intrinsicContentSize]
        }
    }

    @MainActor required dynamic init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    /// The panel is never key, so without this the first click would only try to make it key.
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override var acceptsFirstResponder: Bool { false }

    override func invalidateIntrinsicContentSize() {
        super.invalidateIntrinsicContentSize()
        // After SwiftUI finishes the update that changed the size.
        DispatchQueue.main.async { [weak self] in
            self?.onSizeChange?()
        }
    }

    /// Cursor rects only work in the key window, which the panel never is. Without this the cursor keeps the shape the
    /// page last gave it, such as the text cursor.
    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let cursorTrackingArea {
            removeTrackingArea(cursorTrackingArea)
        }
        let area = NSTrackingArea(rect: .zero, options: [.cursorUpdate, .activeAlways, .inVisibleRect], owner: self)
        addTrackingArea(area)
        cursorTrackingArea = area
    }

    override func cursorUpdate(with event: NSEvent) {
        NSCursor.arrow.set()
    }

    /// Tells the content the pointer left it, for when its panel hides under the pointer. AppKit doesn't report that,
    /// and the content is kept for the next showing, where the button that was clicked would still be highlighted.
    func pointerDidLeave() {
        Self.hoverViews(in: self).forEach { $0.pointerDidLeave() }
    }

    private static func hoverViews(in view: NSView) -> [SelectionToolbarHoverArea.HoverView] {
        view.subviews.flatMap { subview in
            (subview as? SelectionToolbarHoverArea.HoverView).map { [$0] } ?? hoverViews(in: subview)
        }
    }
}

/// Holds the view under a toolbar button or menu row, for anchoring a menu to it.
final class SelectionToolbarAnchor {
    fileprivate weak var view: NSView?

    /// In screen coordinates.
    var screenFrame: NSRect {
        guard let view, let window = view.window else { return .zero }
        return window.convertToScreen(view.convert(view.bounds, to: nil))
    }
}

/// Reports the pointer entering and leaving the view it's the background of. Its tracking area is always active, as
/// the panel is never key, like the `@`-mention picker's.
struct SelectionToolbarHoverArea: NSViewRepresentable {

    var anchor: SelectionToolbarAnchor?
    let onHover: (Bool) -> Void

    func makeNSView(context: Context) -> HoverView {
        let view = HoverView()
        view.onHover = onHover
        anchor?.view = view
        return view
    }

    func updateNSView(_ view: HoverView, context: Context) {
        view.onHover = onHover
        anchor?.view = view
    }

    final class HoverView: NSView {
        var onHover: ((Bool) -> Void)?
        private var isPointerInside = false

        override init(frame frameRect: NSRect) {
            super.init(frame: frameRect)
            // Kept for the view's life: AppKit fits it to the visible rect and reports the pointer leaving when the view
            // shrinks away from it. An area added under the pointer, as a replaced one would be, reports it entering.
            addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self))
        }

        required init?(coder: NSCoder) {
            fatalError("init(coder:) has not been implemented")
        }

        override func mouseEntered(with event: NSEvent) {
            pointerMoved(to: event.locationInWindow)
        }

        override func mouseExited(with event: NSEvent) {
            pointerMoved(to: event.locationInWindow)
        }

        /// Only a crossing of the view's edge counts. AppKit can report the pointer entering where it already was, which
        /// would expand the chip under the pointer that just clicked an action.
        private func pointerMoved(to locationInWindow: NSPoint) {
            // Not visibleRect: AppKit can still have the larger size cached for it while the toolbar shrinks.
            setPointerInside(isMousePoint(convert(locationInWindow, from: nil), in: bounds))
        }

        func pointerDidLeave() {
            setPointerInside(false)
        }

        private func setPointerInside(_ isInside: Bool) {
            guard isInside != isPointerInside else { return }
            isPointerInside = isInside
            onHover?(isInside)
        }

        /// Clicks go to the button above it.
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
    }
}
