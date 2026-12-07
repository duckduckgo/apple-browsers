//
//  DuckAITitleButton.swift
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

import Cocoa
import Common

/// The Ask Duck.ai tab-bar button. A notification dot overlaps the icon's top-right corner and a gap is cut out of the icon around it.
final class DuckAITitleButton: MouseOverButton, NotificationDotProviding {

    /// The dot's center sits this far inside the icon's top-right corner.
    private static let dotInset: CGFloat = 2.4
    /// Radius of the gap cut out of the icon around the dot center: the dot's radius plus a 2pt margin.
    private static let gapRadius: CGFloat = 5

    var notificationLayer: CALayer?
    private var iconImage: NSImage?

    var notificationColor: NSColor = NSColor(designSystemColor: .accentPrimary) {
        didSet { refreshNotificationColor() }
    }

    var isNotificationVisible: Bool = false {
        didSet {
            setupNotificationLayerIfNeeded()
            updateNotificationVisibility()
            layoutNotification(notificationLayer: notificationLayer)
            refreshNotificationColor()
            applyIcon()
        }
    }

    /// The icon without the gap. `image` shows it with the gap while the dot is visible.
    override var image: NSImage? {
        get { super.image }
        set {
            iconImage = newValue
            applyIcon()
        }
    }

    override func layout() {
        super.layout()
        layoutNotification(notificationLayer: notificationLayer)
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        refreshNotificationColor()
    }

    func layoutNotification(notificationLayer: CALayer?) {
        guard let notificationLayer, let imageRect = cell?.imageRect(forBounds: bounds) else { return }
        let size = Self.notificationSize
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        notificationLayer.frame = CGRect(x: imageRect.maxX - Self.dotInset - size / 2, y: imageRect.minY + Self.dotInset - size / 2,
                                         width: size, height: size)
        notificationLayer.cornerRadius = size / 2
        // Above MouseOverButton's hover background.
        notificationLayer.zPosition = 1
        CATransaction.commit()
    }

    private func refreshNotificationColor() {
        // A layer keeps a resolved color, and plain `cgColor` may resolve the other appearance's shade.
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        NSAppearance.withAppAppearance {
            notificationLayer?.backgroundColor = notificationColor.cgColor
        }
        CATransaction.commit()
    }

    private func applyIcon() {
        guard let iconImage, isNotificationVisible else {
            super.image = iconImage
            return
        }
        // Still a template, so the theme tint applies to what is left of the icon.
        let cut = NSImage(size: iconImage.size, flipped: true) { rect in
            iconImage.draw(in: rect)
            let center = CGPoint(x: rect.maxX - Self.dotInset, y: rect.minY + Self.dotInset)
            NSGraphicsContext.current?.compositingOperation = .destinationOut
            NSBezierPath(ovalIn: CGRect(x: center.x - Self.gapRadius, y: center.y - Self.gapRadius,
                                        width: 2 * Self.gapRadius, height: 2 * Self.gapRadius)).fill()
            return true
        }
        cut.isTemplate = iconImage.isTemplate
        super.image = cut
    }
}
