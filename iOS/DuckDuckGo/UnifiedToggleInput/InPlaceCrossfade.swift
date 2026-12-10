//
//  InPlaceCrossfade.swift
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

import UIKit

/// Swaps what a view shows without moving it: a frozen bitmap of the old look fades out while the live view,
/// already in its final layout, fades in. Every step overrides inherited timing, so it can run inside another animation.
enum InPlaceCrossfade {

    /// Timed to the card's glide: the new look is in by the time the card settles into its slot.
    static let fadeOutDuration: TimeInterval = 0.15
    static let revealDuration: CFTimeInterval = 0.25
    /// The share of the reveal the new look stays hidden, so it doesn't double up with the old one.
    static let revealHoldFraction: NSNumber = 0.2
    /// The longest a view stays hidden waiting for its new look, so a slow answer never leaves it blank.
    static let maximumWaitForNewLook: TimeInterval = 0.5
    private static let revealKey = "inPlaceCrossfadeReveal"

    static func run(on view: UIView) {
        fadeOutCurrentLook(of: view)
        reveal(view)
    }

    /// Hides the view behind a fading bitmap of how it looks now. The view stays hidden until `reveal`.
    static func fadeOutCurrentLook(of view: UIView) {
        guard let container = view.superview else { return }
        let snapshot = frozenSnapshot(of: view)
        UIView.performWithoutAnimation {
            snapshot.frame = view.frame
            snapshot.isUserInteractionEnabled = false
            container.insertSubview(snapshot, aboveSubview: view)
            view.alpha = 0
        }
        UIView.animate(withDuration: fadeOutDuration, delay: 0,
                       options: [.curveEaseOut, .overrideInheritedDuration, .overrideInheritedCurve, .overrideInheritedOptions]) {
            snapshot.alpha = 0
        } completion: { _ in
            snapshot.removeFromSuperview()
        }
    }

    /// Keyframes hold the view hidden for a moment; a delayed `UIView.animate` would show the end value during its delay.
    static func reveal(_ view: UIView) {
        let reveal = CAKeyframeAnimation(keyPath: "opacity")
        reveal.values = [0, 0, 1]
        reveal.keyTimes = [0, revealHoldFraction, 1]
        reveal.duration = revealDuration
        reveal.timingFunctions = [CAMediaTimingFunction(name: .linear), CAMediaTimingFunction(name: .easeOut)]
        UIView.performWithoutAnimation { view.alpha = 1 }
        view.layer.add(reveal, forKey: revealKey)
    }

    /// `snapshotView` returns a live replica that keeps mirroring SwiftUI content as it changes; a bitmap stays put.
    private static func frozenSnapshot(of view: UIView) -> UIView {
        let image = UIGraphicsImageRenderer(bounds: view.bounds).image { _ in
            view.drawHierarchy(in: view.bounds, afterScreenUpdates: false)
        }
        return UIImageView(image: image)
    }
}

/// Keeps a view hidden while the card glides across its place, then fades it in once the card lands.
/// Only the presentation is animated, so whatever opacity the view's owner set stays in charge.
enum CardLandingReveal {

    static let fadeInDuration: CFTimeInterval = 0.2
    private static let holdKey = "cardLandingHold"
    private static let fadeInKey = "cardLandingFadeIn"

    static func hold(_ view: UIView) {
        let hold = CABasicAnimation(keyPath: "opacity")
        hold.fromValue = 0
        hold.toValue = 0
        hold.duration = .infinity
        hold.isRemovedOnCompletion = false
        view.layer.removeAnimation(forKey: fadeInKey)
        view.layer.add(hold, forKey: holdKey)
    }

    /// The view stays hidden for `delay`, then fades in.
    static func release(_ view: UIView, after delay: TimeInterval) {
        guard view.layer.animation(forKey: holdKey) != nil else { return }
        view.layer.removeAnimation(forKey: holdKey)
        let fadeIn = CABasicAnimation(keyPath: "opacity")
        fadeIn.fromValue = 0
        fadeIn.toValue = view.layer.opacity
        fadeIn.beginTime = view.layer.convertTime(CACurrentMediaTime(), from: nil) + delay
        fadeIn.fillMode = .backwards
        fadeIn.duration = fadeInDuration
        fadeIn.timingFunction = CAMediaTimingFunction(name: .easeOut)
        view.layer.add(fadeIn, forKey: fadeInKey)
    }
}

/// The layer the gliding card passes over, and so the one that crossfades.
enum FocusedCardBackdrop: Equatable {
    /// The inline NTP shows through the focused layer, so the page itself changes.
    case newTabPage
    case focusedContent

    static func resolve(transition: NewTabPageInputPresentation.Transition, isFocusedContentVisible: Bool) -> FocusedCardBackdrop {
        transition == .inlineInput && !isFocusedContentVisible ? .newTabPage : .focusedContent
    }
}
