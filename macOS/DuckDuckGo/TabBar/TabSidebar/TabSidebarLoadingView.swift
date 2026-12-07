//
//  TabSidebarLoadingView.swift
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
import Combine
import DesignResourcesKitIcons

/// A tab's favicon; while loading it shrinks into a circle and a ring spins around it. Sized to the ring, centred on the favicon.
final class TabSidebarLoadingView: NSView {

    var style: TabSidebarStyle? { didSet { if style != oldValue { updateColors() } } }

    private let faviconView = TabSidebarFaviconImageView()
    private let ringLayer = CAShapeLayer()
    private let ringGradientLayer = CAGradientLayer()
    private var favicon: NSImage?
    private(set) var isLoading = false
    private var reduceMotionChange: AnyCancellable?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        addSubview(faviconView)
        // A running ring switches between spin and pulse when Reduce Motion changes; NSWorkspace posts on the main thread.
        reduceMotionChange = NSWorkspace.shared.notificationCenter
            .publisher(for: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification)
            .sink { [weak self] _ in MainActor.assumeMainThread { self?.updateSpin() } }
        ringGradientLayer.type = .conic
        ringGradientLayer.mask = ringLayer
        ringGradientLayer.opacity = 0
        ringLayer.fillColor = nil
        ringLayer.strokeColor = NSColor.black.cgColor
        ringLayer.lineWidth = TabSidebarMetrics.loadingRingWidth
        ringLayer.lineCap = .round
        ringLayer.strokeEnd = TabSidebarMetrics.loadingRingArc
        layer?.addSublayer(ringGradientLayer)
        setAccessibilityElement(false)
    }

    required init?(coder: NSCoder) {
        fatalError("TabSidebarLoadingView: Bad initializer")
    }

    override var isFlipped: Bool { true }

    func configure(favicon: NSImage?, isLoading: Bool, animated: Bool) {
        let loadingChanged = isLoading != self.isLoading
        let faviconChanged = favicon !== self.favicon
        self.favicon = favicon
        self.isLoading = isLoading
        if faviconChanged || loadingChanged {
            updateFavicon()
        }
        guard loadingChanged else { return }
        needsLayout = true
        setRingShown(isLoading, animated: animated)
        if animated {
            // The favicon shrinks or grows on the same curve as the ring fades.
            let from = isLoading ? 1 / TabSidebarMetrics.loadingFaviconScale : TabSidebarMetrics.loadingFaviconScale
            let scale = CABasicAnimation(keyPath: "transform.scale")
            scale.fromValue = from
            scale.toValue = 1
            scale.duration = TabSidebarMetrics.loadingFadeDuration
            scale.timingFunction = TabSidebarMetrics.loadingFadeTiming
            faviconView.layer?.add(scale, forKey: "loadingScale")
        }
    }

    override func layout() {
        super.layout()
        let side = TabSidebarMetrics.faviconSize * (isLoading ? TabSidebarMetrics.loadingFaviconScale : 1)
        faviconView.frame = NSRect(x: (bounds.width - side) / 2, y: (bounds.height - side) / 2, width: side, height: side)
        faviconView.isCircular = isLoading
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        let ringSide = TabSidebarMetrics.loadingRingSize
        let ringFrame = CGRect(x: (bounds.width - ringSide) / 2, y: (bounds.height - ringSide) / 2, width: ringSide, height: ringSide)
        ringGradientLayer.bounds = CGRect(origin: .zero, size: ringFrame.size)
        ringGradientLayer.position = CGPoint(x: ringFrame.midX, y: ringFrame.midY)
        ringLayer.frame = ringGradientLayer.bounds
        ringLayer.path = Self.ringPath(side: ringSide)
        CATransaction.commit()
    }

    /// Starts at 12 o'clock and runs clockwise on screen, as the gradient does.
    private static func ringPath(side: CGFloat) -> CGPath {
        let inset = TabSidebarMetrics.loadingRingWidth / 2
        let radius = side / 2 - inset
        let path = CGMutablePath()
        // The layer is flipped: increasing angles run clockwise on screen.
        path.addArc(center: CGPoint(x: side / 2, y: side / 2), radius: radius, startAngle: -.pi / 2, endAngle: 3 * .pi / 2, clockwise: false)
        return path
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateColors()
    }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        let scale = window?.backingScaleFactor ?? 2
        ringGradientLayer.contentsScale = scale
        ringLayer.contentsScale = scale
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        updateSpin()
    }

    private func updateColors() {
        guard let style else { return }
        let color = style.color(style.loadingColor)
        ringGradientLayer.colors = [resolvedCGColor(color, alpha: 0), resolvedCGColor(color)]
        ringGradientLayer.locations = [0, NSNumber(value: Double(TabSidebarMetrics.loadingRingArc))]
        // Conic: centred, angle zero at 12 o'clock, sweeping clockwise on screen.
        ringGradientLayer.startPoint = CGPoint(x: 0.5, y: 0.5)
        ringGradientLayer.endPoint = CGPoint(x: 0.5, y: 0)
        updateFavicon()
    }

    private func updateFavicon() {
        guard let style else { return }
        faviconView.placeholderColor = nil
        if let favicon {
            faviconView.image = favicon
            faviconView.tintColor = nil
        } else if isLoading {
            faviconView.image = nil
            faviconView.placeholderColor = style.color(.controlsFillTertiary)
        } else {
            faviconView.image = DesignSystemImages.Glyphs.Size16.globe
            faviconView.tintColor = style.color(.iconsSecondary)
        }
    }

    private func setRingShown(_ isShown: Bool, animated: Bool) {
        CATransaction.begin()
        if animated {
            CATransaction.setAnimationDuration(TabSidebarMetrics.loadingFadeDuration)
            CATransaction.setAnimationTimingFunction(TabSidebarMetrics.loadingFadeTiming)
        } else {
            CATransaction.setDisableActions(true)
        }
        ringGradientLayer.opacity = isShown ? 1 : 0
        CATransaction.commit()
        updateSpin()
    }

    /// Core Animation turns the ring, so it keeps going while the main thread is busy. Every ring shares one phase.
    private func updateSpin() {
        ringGradientLayer.removeAnimation(forKey: "spin")
        ringLayer.removeAnimation(forKey: "pulse")
        guard isLoading, window != nil else { return }
        if NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            // Reduce Motion: the arc stays still and breathes instead.
            let pulse = CABasicAnimation(keyPath: "opacity")
            pulse.fromValue = 1
            pulse.toValue = 0.1
            pulse.duration = TabSidebarMetrics.loadingPulse / 2
            pulse.autoreverses = true
            pulse.repeatCount = .infinity
            pulse.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            pulse.timeOffset = CACurrentMediaTime().truncatingRemainder(dividingBy: TabSidebarMetrics.loadingPulse)
            ringLayer.add(pulse, forKey: "pulse")
        } else {
            let spin = CABasicAnimation(keyPath: "transform.rotation.z")
            spin.fromValue = 0
            spin.toValue = 2 * CGFloat.pi
            spin.duration = TabSidebarMetrics.loadingRevolution
            spin.repeatCount = .infinity
            spin.timeOffset = CACurrentMediaTime().truncatingRemainder(dividingBy: TabSidebarMetrics.loadingRevolution)
            ringGradientLayer.add(spin, forKey: "spin")
        }
    }
}

/// Draws a favicon, a tinted glyph or a placeholder disc, clipped to a circle while loading.
final class TabSidebarFaviconImageView: NSView {

    var image: NSImage? { didSet { updateGlyph() } }
    var tintColor: NSColor? { didSet { updateGlyph() } }
    var placeholderColor: NSColor? { didSet { needsDisplay = true } }
    var isCircular = false { didSet { if isCircular != oldValue { needsDisplay = true } } }
    /// Tinted glyphs draw as the accessories do, through an image view.
    private let glyphView = NSImageView()

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layerContentsRedrawPolicy = .onSetNeedsDisplay
        glyphView.imageScaling = .scaleProportionallyUpOrDown
        glyphView.autoresizingMask = [.width, .height]
        addSubview(glyphView)
    }

    private func updateGlyph() {
        needsDisplay = true
        glyphView.frame = bounds
        if let tintColor, let template = image?.copy() as? NSImage {
            template.isTemplate = true
            glyphView.image = template
            glyphView.contentTintColor = tintColor
            glyphView.isHidden = false
        } else {
            glyphView.image = nil
            glyphView.isHidden = true
        }
    }

    required init?(coder: NSCoder) {
        fatalError("TabSidebarFaviconImageView: Bad initializer")
    }

    override var isFlipped: Bool { true }

    override func draw(_ dirtyRect: NSRect) {
        guard let context = NSGraphicsContext.current?.cgContext else { return }
        context.saveGState()
        defer { context.restoreGState() }
        if isCircular {
            context.addEllipse(in: bounds)
            context.clip()
        }
        if let placeholderColor {
            placeholderColor.setFill()
            NSBezierPath(ovalIn: bounds).fill()
            return
        }
        guard let image, tintColor == nil else { return }
        image.draw(in: aspectFitRect(for: image.size))
    }

    private func aspectFitRect(for size: NSSize) -> NSRect {
        guard size.width > 0, size.height > 0 else { return bounds }
        let scale = min(bounds.width / size.width, bounds.height / size.height)
        let fitted = NSSize(width: size.width * scale, height: size.height * scale)
        return NSRect(x: (bounds.width - fitted.width) / 2, y: (bounds.height - fitted.height) / 2, width: fitted.width, height: fitted.height)
    }
}
