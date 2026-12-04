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

/// The Ask Duck.ai tab-bar button. Its notification dot sits at the icon's top-right, ringed in the button's current background.
final class DuckAITitleButton: MouseOverButton, NotificationDotProviding {

    private static let ringWidth: CGFloat = 1

    var notificationLayer: CALayer?
    private let ringLayer = CALayer()

    var notificationColor: NSColor = NSColor(designSystemColor: .accentPrimary) {
        didSet { refreshNotificationColors() }
    }

    var isNotificationVisible: Bool = false {
        didSet {
            setupNotificationLayerIfNeeded()
            updateNotificationVisibility()
            layoutNotification(notificationLayer: notificationLayer)
            refreshNotificationColors()
        }
    }

    /// The fill behind the button at rest. Hover and press use `mouseOverColor` and `mouseDownColor`.
    var restingBackgroundColor: NSColor? {
        didSet { refreshNotificationColors() }
    }

    override var isMouseOver: Bool {
        didSet { refreshNotificationColors() }
    }

    override var isMouseDown: Bool {
        didSet { refreshNotificationColors() }
    }

    override func layout() {
        super.layout()
        layoutNotification(notificationLayer: notificationLayer)
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        refreshNotificationColors()
    }

    func layoutNotification(notificationLayer: CALayer?) {
        guard let notificationLayer, let imageRect = cell?.imageRect(forBounds: bounds) else { return }
        let size = Self.notificationSize
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        notificationLayer.frame = CGRect(x: imageRect.maxX - size / 2, y: imageRect.minY - size / 2, width: size, height: size)
        notificationLayer.cornerRadius = size / 2
        // Above MouseOverButton's hover background.
        notificationLayer.zPosition = 1
        if ringLayer.superlayer == nil {
            ringLayer.borderWidth = Self.ringWidth
            notificationLayer.addSublayer(ringLayer)
        }
        let ring = size + 2 * Self.ringWidth
        ringLayer.frame = CGRect(x: -Self.ringWidth, y: -Self.ringWidth, width: ring, height: ring)
        ringLayer.cornerRadius = ring / 2
        CATransaction.commit()
    }

    private func refreshNotificationColors() {
        guard let notificationLayer else { return }
        let background = isMouseDown ? mouseDownColor : isMouseOver ? mouseOverColor : restingBackgroundColor
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        // A layer keeps resolved colors, and plain `cgColor` may resolve the other appearance's shade.
        NSAppearance.withAppAppearance {
            notificationLayer.backgroundColor = notificationColor.cgColor
            ringLayer.borderColor = background?.cgColor
        }
        CATransaction.commit()
    }
}
