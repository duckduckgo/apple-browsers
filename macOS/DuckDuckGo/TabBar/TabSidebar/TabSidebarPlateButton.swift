//
//  TabSidebarPlateButton.swift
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
import DesignResourcesKit

/// The sidebar's colours: the theme's palette and the loading ring's colour.
struct TabSidebarStyle: Equatable {
    var palette: ColorPalette
    var loadingColor: DesignSystemColor

    func color(_ color: DesignSystemColor) -> NSColor {
        NSColor(designSystemColor: color, palette: palette)
    }
}

extension NSView {
    /// `color` resolved for this view's appearance, for layers.
    func resolvedCGColor(_ color: NSColor, alpha: CGFloat = 1) -> CGColor {
        var cgColor = color.cgColor
        effectiveAppearance.performAsCurrentDrawingAppearance {
            cgColor = color.withAlphaComponent(color.alphaComponent * alpha).cgColor
        }
        return cgColor
    }
}

/// Fades a layer's fill as the sidebar's plates do.
enum TabSidebarFill {
    static func set(_ layer: CALayer, to color: CGColor?, animated: Bool) {
        CATransaction.begin()
        if animated {
            CATransaction.setAnimationDuration(TabSidebarMetrics.fillFadeDuration)
            CATransaction.setAnimationTimingFunction(CAMediaTimingFunction(name: .linear))
        } else {
            CATransaction.setDisableActions(true)
        }
        layer.backgroundColor = color
        CATransaction.commit()
    }
}

/// A glyph on a rounded plate whose fill follows rest, hover and press; New Tab and the row accessories.
final class TabSidebarPlateButton: NSView {

    var style: TabSidebarStyle? { didSet { updateColors(animated: false) } }
    var restColor: DesignSystemColor?
    var hoverColor: DesignSystemColor = .controlsFillSecondary
    private let pressedColor: DesignSystemColor = .controlsFillTertiary
    var action: () -> Void = {}

    private let plateLayer = CALayer()
    private let glyphView = NSImageView()
    private var isHovered = false
    private var isPressed = false

    init(glyph: NSImage, cornerRadius: CGFloat) {
        super.init(frame: .zero)
        wantsLayer = true
        // Keeps the visible-rect tracking area to the button itself; macOS 14 stopped clipping by default.
        clipsToBounds = true
        plateLayer.cornerRadius = cornerRadius
        plateLayer.cornerCurve = .circular
        layer?.addSublayer(plateLayer)
        glyphView.imageScaling = .scaleProportionallyUpOrDown
        setGlyph(glyph)
        addSubview(glyphView)
        setAccessibilityElement(true)
        setAccessibilityRole(.button)
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeInActiveApp, .inVisibleRect], owner: self))
    }

    required init?(coder: NSCoder) {
        fatalError("TabSidebarPlateButton: Bad initializer")
    }

    func setGlyph(_ glyph: NSImage) {
        let image = glyph.copy() as? NSImage
        image?.isTemplate = true
        glyphView.image = image
    }

    var label: String = "" {
        didSet {
            toolTip = label
            setAccessibilityLabel(label)
        }
    }

    override var isFlipped: Bool { true }
    override var mouseDownCanMoveWindow: Bool { false }

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        plateLayer.frame = bounds
        CATransaction.commit()
        let side = TabSidebarMetrics.faviconSize
        glyphView.frame = NSRect(x: (bounds.width - side) / 2, y: (bounds.height - side) / 2, width: side, height: side)
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateColors(animated: false)
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window == nil {
            isHovered = false
            isPressed = false
        }
        updateColors(animated: false)
    }

    override func mouseEntered(with event: NSEvent) {
        isHovered = true
        updateColors(animated: true)
    }

    override func mouseExited(with event: NSEvent) {
        isHovered = false
        updateColors(animated: true)
    }

    override func mouseDown(with event: NSEvent) {
        isPressed = true
        updateColors(animated: true)
        window?.trackEvents(matching: [.leftMouseDragged, .leftMouseUp], timeout: .infinity, mode: .eventTracking) { event, stop in
            guard let event else { return }
            let isInside = bounds.contains(convert(event.locationInWindow, from: nil))
            if event.type == .leftMouseUp {
                stop.pointee = true
                isPressed = false
                updateColors(animated: true)
                if isInside { action() }
            } else if isPressed != isInside {
                isPressed = isInside
                updateColors(animated: true)
            }
        }
    }

    override func rightMouseDown(with event: NSEvent) {
        superview?.rightMouseDown(with: event)
    }

    override func accessibilityPerformPress() -> Bool {
        action()
        return true
    }

    private func updateColors(animated: Bool) {
        guard let style else { return }
        let color = isPressed ? pressedColor : isHovered ? hoverColor : restColor
        TabSidebarFill.set(plateLayer, to: color.map { resolvedCGColor(style.color($0)) }, animated: animated)
        effectiveAppearance.performAsCurrentDrawingAppearance {
            glyphView.contentTintColor = style.color(.iconsPrimary)
        }
    }
}
