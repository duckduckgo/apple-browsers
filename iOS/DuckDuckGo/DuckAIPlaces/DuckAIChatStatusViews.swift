//
//  DuckAIChatStatusViews.swift
//  DuckDuckGo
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
import DesignResourcesKit
import UIKit

/// A blue dot: this chat finished a reply you haven't seen yet.
final class DuckAIChatUnseenDot: UIView {

    private static let diameter: CGFloat = 10

    init() {
        super.init(frame: CGRect(x: 0, y: 0, width: Self.diameter, height: Self.diameter))
        backgroundColor = UIColor(designSystemColor: .accentPrimary)
        layer.cornerRadius = Self.diameter / 2
        isAccessibilityElement = true
        accessibilityLabel = "New reply"
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        guard window != nil, !UIAccessibility.isReduceMotionEnabled else { return }
        transform = CGAffineTransform(scaleX: 0.2, y: 0.2)
        UIView.animate(withDuration: 0.4, delay: 0, usingSpringWithDamping: 0.6, initialSpringVelocity: 0) { self.transform = .identity }
    }
}

/// Three dots that rise in turn: this chat is still replying.
final class DuckAIChatWorkingDots: UIView {

    private enum Metrics {
        static let dot: CGFloat = 5
        static let spacing: CGFloat = 3
        static let lift: CGFloat = 3
        static let period: CFTimeInterval = 0.9
    }

    private let dots = (0..<3).map { _ in CALayer() }

    init() {
        let width = 3 * Metrics.dot + 2 * Metrics.spacing
        super.init(frame: CGRect(x: 0, y: 0, width: width, height: Metrics.dot + 2 * Metrics.lift))
        isAccessibilityElement = true
        accessibilityLabel = "Working"
        for (index, dot) in dots.enumerated() {
            dot.frame = CGRect(x: CGFloat(index) * (Metrics.dot + Metrics.spacing), y: Metrics.lift, width: Metrics.dot, height: Metrics.dot)
            dot.cornerRadius = Metrics.dot / 2
            layer.addSublayer(dot)
        }
        applyColors()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func traitCollectionDidChange(_ previousTraitCollection: UITraitCollection?) {
        super.traitCollectionDidChange(previousTraitCollection)
        applyColors()
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        window == nil ? dots.forEach { $0.removeAllAnimations() } : startAnimating()
    }

    private func applyColors() {
        let color = UIColor(designSystemColor: .accentPrimary).resolvedColor(with: traitCollection).cgColor
        dots.forEach { $0.backgroundColor = color }
    }

    private func startAnimating() {
        guard !UIAccessibility.isReduceMotionEnabled else { return }
        for (index, dot) in dots.enumerated() {
            let bounce = CAKeyframeAnimation(keyPath: "transform.translation.y")
            bounce.values = [0, -Metrics.lift, 0, 0]
            bounce.keyTimes = [0, 0.2, 0.4, 1]
            bounce.duration = Metrics.period
            bounce.repeatCount = .infinity
            bounce.beginTime = CACurrentMediaTime() + Double(index) * 0.15
            let fade = CAKeyframeAnimation(keyPath: "opacity")
            fade.values = [0.4, 1, 0.4, 0.4]
            fade.keyTimes = bounce.keyTimes
            fade.duration = Metrics.period
            fade.repeatCount = .infinity
            fade.beginTime = bounce.beginTime
            dot.add(bounce, forKey: "bounce")
            dot.add(fade, forKey: "fade")
        }
    }
}
