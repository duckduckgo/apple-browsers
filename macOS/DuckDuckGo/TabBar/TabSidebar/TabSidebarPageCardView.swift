//
//  TabSidebarPageCardView.swift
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

/// A one-point border and soft shadow just outside a rounded panel: the page beside the sidebar, or the sidebar over the page.
final class TabSidebarPageCardView: NSView {

    /// The window's own corner radius, so the page's leading corners mirror its trailing ones.
    static var cornerRadius: CGFloat {
        if #available(macOS 26, *) { 17.5 } else { 10 }
    }
    private let borderLayer = CAShapeLayer()

    /// Draws both the border and the shadow.
    var color: NSColor = .clear {
        didSet { needsDisplay = true }
    }

    init(shadowRadius: CGFloat) {
        super.init(frame: .zero)
        wantsLayer = true
        layer?.masksToBounds = false
        layer?.shadowOffset = .zero
        layer?.shadowRadius = shadowRadius
        layer?.shadowOpacity = 1
        borderLayer.fillColor = nil
        borderLayer.lineWidth = 1
        layer?.addSublayer(borderLayer)
    }

    required init?(coder: NSCoder) {
        fatalError("TabSidebarPageCardView: Bad initializer")
    }

    override var wantsUpdateLayer: Bool { true }

    override func updateLayer() {
        super.updateLayer()
        var resolved = color.cgColor
        effectiveAppearance.performAsCurrentDrawingAppearance { resolved = color.cgColor }
        layer?.shadowColor = resolved
        borderLayer.strokeColor = resolved
    }

    override func layout() {
        super.layout()
        layer?.shadowPath = CGPath(roundedRect: bounds, cornerWidth: Self.cornerRadius, cornerHeight: Self.cornerRadius, transform: nil)
        let outline = bounds.insetBy(dx: -0.5, dy: -0.5)
        borderLayer.path = CGPath(roundedRect: outline, cornerWidth: Self.cornerRadius + 0.5, cornerHeight: Self.cornerRadius + 0.5, transform: nil)
    }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}
