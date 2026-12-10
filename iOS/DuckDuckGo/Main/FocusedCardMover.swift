//
//  FocusedCardMover.swift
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

import SwiftUI
import UIKit

/// A glide of the focused card: when it first reaches its slot, and how far it travels to get there.
struct FocusedCardGlide {
    let arrivalTime: TimeInterval
    /// The card's start offset from its slot; content resting on the card starts there too.
    let travel: CGFloat
}

/// Moves the focused input card between the top bar and the keyboard. The glide is a transform, so the extra
/// layout passes a keyboard or mode change triggers can't make the card jump.
final class FocusedCardMover {

    /// One spring for both directions, read off the design prototype: the card reaches its slot in about 0.19 s,
    /// overshoots it by about 2.5% of the travel and settles by about 0.4 s.
    private static let glideSpring = GlideSpring(perceptualDuration: 0.32, bounce: 0.24)
    private static let transformAnimationKey = "transform"
    /// The glide's spring for SwiftUI content that moves with the card.
    static var glideAnimation: Animation { glideSpring.animation }

    private static let appearDuration: TimeInterval = 0.2
    private static let sinkDuration: TimeInterval = 0.3

    private let card: UIView
    private let input: UIView
    private let space: UIView

    /// `card` is the view that moves, `input` the card's visible edge, `space` the view both are measured in.
    init(card: UIView, input: UIView, space: UIView) {
        self.card = card
        self.input = input
        self.space = space
    }

    /// Moves the card to its new layout at once, then glides it there from where it is on screen right now, even
    /// mid-glide. `animations` run on the same spring and measure the card at its final place.
    func glide(applyLayout: () -> Void, animations: @escaping () -> Void) -> FocusedCardGlide {
        let startY = presentedMinY(of: input)
        UIView.performWithoutAnimation {
            card.layer.removeAnimation(forKey: Self.transformAnimationKey)
            card.transform = .identity
            input.transform = .identity
            input.alpha = 1
            applyLayout()
            space.layoutIfNeeded()
            card.transform = CGAffineTransform(translationX: 0, y: startY - minY(of: input))
        }
        let travel = card.transform.ty
        Self.glideSpring.animate {
            self.card.transform = .identity
            animations()
        }
        return FocusedCardGlide(arrivalTime: Self.glideSpring.arrivalTime, travel: travel)
    }

    /// Moves the card to its new layout inside an animation already running, such as a rotation, on that animation's timing.
    func move(applyLayout: () -> Void, animations: () -> Void) {
        card.layer.removeAnimation(forKey: Self.transformAnimationKey)
        card.transform = .identity
        input.transform = .identity
        input.alpha = 1
        applyLayout()
        animations()
        space.layoutIfNeeded()
    }

    /// Places the card in its new slot at once and fades it in there, for an entry that shouldn't cross the screen.
    func appear(applyLayout: () -> Void) {
        UIView.performWithoutAnimation {
            card.transform = .identity
            applyLayout()
            space.layoutIfNeeded()
            card.alpha = 0
        }
        UIView.animate(withDuration: Self.appearDuration, delay: 0,
                       options: [.curveEaseOut, .allowUserInteraction, .overrideInheritedDuration, .overrideInheritedCurve, .overrideInheritedOptions]) {
            self.card.alpha = 1
        }
    }

    /// Mirrors `appear`: a copy of the card sinks by `distance` and fades, while the card itself takes its new
    /// layout unseen, so what replaces it can fade in there.
    func sinkAway(by distance: CGFloat, applyLayout: () -> Void) {
        let copy = card.snapshotView(afterScreenUpdates: false)
        UIView.performWithoutAnimation {
            if let copy {
                copy.frame = card.frame
                copy.isUserInteractionEnabled = false
                card.superview?.insertSubview(copy, aboveSubview: card)
            }
            card.layer.removeAnimation(forKey: Self.transformAnimationKey)
            card.transform = .identity
            input.alpha = 0
            applyLayout()
            space.layoutIfNeeded()
        }
        UIView.animate(withDuration: Self.sinkDuration, delay: 0,
                       options: [.curveEaseIn, .overrideInheritedDuration, .overrideInheritedCurve, .overrideInheritedOptions],
                       animations: {
            copy?.transform = CGAffineTransform(translationX: 0, y: distance)
            copy?.alpha = 0
        }, completion: { _ in
            copy?.removeFromSuperview()
        })
    }

    /// Applies a new layout while the input stays where it is on screen, for a transition that moves it from there.
    func applyLayoutKeepingInputInPlace(_ applyLayout: () -> Void) {
        let onScreenY = minY(of: input)
        UIView.performWithoutAnimation {
            input.transform = .identity
            applyLayout()
            space.layoutIfNeeded()
            input.transform = CGAffineTransform(translationX: 0, y: onScreenY - minY(of: input))
        }
    }

    private func minY(of view: UIView) -> CGFloat {
        view.convert(view.bounds, to: space).minY
    }

    /// Where the view is drawn right now, mid-animation included.
    private func presentedMinY(of view: UIView) -> CGFloat {
        guard let presented = view.layer.presentation(), let presentedSpace = space.layer.presentation() else {
            return minY(of: view)
        }
        return presented.convert(presented.bounds, to: presentedSpace).minY
    }
}

/// A spring described the way SwiftUI's `spring(duration:bounce:)` is: `perceptualDuration` is one undamped
/// period, and a bounce above 0 overshoots.
private struct GlideSpring {
    let perceptualDuration: TimeInterval
    let bounce: CGFloat

    private var dampingRatio: CGFloat { 1 - bounce }
    private var angularFrequency: CGFloat { 2 * .pi / perceptualDuration }

    /// Ignores an enclosing animation's timing, as animations nested in it can ignore this one's.
    func animate(_ animations: @escaping () -> Void) {
        let options: UIView.AnimationOptions = [.allowUserInteraction, .overrideInheritedDuration, .overrideInheritedCurve, .overrideInheritedOptions]
        if #available(iOS 17.0, *) {
            UIView.animate(springDuration: perceptualDuration, bounce: bounce, initialSpringVelocity: 0, delay: 0,
                           options: options, animations: animations)
        } else {
            UIView.animate(withDuration: settlingDuration, delay: 0, usingSpringWithDamping: dampingRatio, initialSpringVelocity: 0,
                           options: options, animations: animations)
        }
    }

    var animation: Animation { .spring(response: perceptualDuration, dampingFraction: dampingRatio) }

    /// When the spring first crosses its target.
    var arrivalTime: TimeInterval {
        let dampedShare = (1 - dampingRatio * dampingRatio).squareRoot()
        return (.pi - atan2(dampedShare, dampingRatio)) / (angularFrequency * dampedShare)
    }

    /// When the overshoot has decayed below a thousandth of the travel.
    private var settlingDuration: TimeInterval {
        log(1000) / (dampingRatio * angularFrequency)
    }
}
