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
import os

private let glideLogger = Logger(subsystem: "com.duckduckgo.mobile.ios", category: "ToggleGlide")

/// A glide of the focused card: when it first reaches its slot, and how far it travels to get there.
struct FocusedCardGlide {
    let arrivalTime: TimeInterval
    /// The card's start offset from its slot; content resting on the card starts there too.
    let travel: CGFloat
}

/// Moves the focused input card between the top bar and the keyboard. The glide is a transform, so the extra
/// layout passes a keyboard or mode change triggers can't make the card jump. Under Reduce Motion nothing travels:
/// the card crossfades between its places.
final class FocusedCardMover {

    /// One spring for both directions, read off the design prototype: the card reaches its slot in about 0.19 s,
    /// overshoots it by about 2.5% of the travel and settles by about 0.4 s.
    private static let glideSpring = GlideSpring(perceptualDuration: 0.32, bounce: 0.24)
    /// The glide's timing for SwiftUI content that moves with the card.
    static var glideAnimation: Animation {
        UIAccessibility.isReduceMotionEnabled ? .easeInOut(duration: crossfadeDuration) : glideSpring.animation
    }

    private static let appearDuration: TimeInterval = 0.2
    private static let sinkDuration: TimeInterval = 0.3
    private static let crossfadeDuration: TimeInterval = 0.25

    private let card: UIView
    private let input: UIView
    private let space: UIView
    private var runningGlide: UIViewPropertyAnimator?
    private var slotShiftCount = 0
    /// Set by every move, so `stop` only undoes what this mover did and leaves other cards' chrome alone.
    private var hasMoved = false
    /// The input was hidden or offset by a move that ends with the session.
    private var isInputDisplaced = false

    /// `card` is the view that moves, `input` the card's visible edge, `space` the view both are measured in.
    init(card: UIView, input: UIView, space: UIView) {
        self.card = card
        self.input = input
        self.space = space
    }

    /// Moves the card to its new layout at once, then glides it there from where it is on screen right now, even
    /// mid-glide. `animations` run on the same spring and measure the card at its final place.
    func glide(applyLayout: () -> Void, animations: @escaping () -> Void) -> FocusedCardGlide {
        guard !UIAccessibility.isReduceMotionEnabled else {
            return crossfade(applyLayout: applyLayout, animations: animations)
        }
        let startY = presentedMinY(of: input)
        glideLogger.log("TG glide begin t=\(CACurrentMediaTime(), privacy: .public)")
        UIView.performWithoutAnimation {
            stopRunningGlide()
            showInputAtItsLayout()
            applyLayout()
            space.layoutIfNeeded()
            card.transform = CGAffineTransform(translationX: 0, y: startY - minY(of: input))
        }
        let travel = card.transform.ty
        glideLogger.log("TG glide startY=\(startY, privacy: .public) targetY=\(self.minY(of: self.input), privacy: .public) travel=\(travel, privacy: .public)")
        let glide = Self.glideSpring.makeAnimator {
            self.card.transform = .identity
            glideLogger.log("TG glide animations begin t=\(CACurrentMediaTime(), privacy: .public)")
            let animationsInterval = toggleGlideSignposter.beginInterval("glideAnimations")
            animations()
            toggleGlideSignposter.endInterval("glideAnimations", animationsInterval)
            glideLogger.log("TG glide animations end t=\(CACurrentMediaTime(), privacy: .public)")
        }
        glide.addCompletion { [weak self, weak glide] position in
            glideLogger.log("TG glide completion \(position.rawValue, privacy: .public) t=\(CACurrentMediaTime(), privacy: .public)")
            if self?.runningGlide === glide { self?.runningGlide = nil }
        }
        runningGlide = glide
        glide.startAnimation()
        return FocusedCardGlide(arrivalTime: Self.glideSpring.arrivalTime, travel: travel)
    }

    /// The slot moved under a running glide, as when the keyboard changes height: the card stays where it is drawn
    /// and glides on to the slot's new place on the same spring.
    func followSlot(movedBy shift: CGFloat) {
        glideLogger.log("TG followSlot shift=\(shift, privacy: .public) gliding=\(self.runningGlide != nil, privacy: .public) t=\(CACurrentMediaTime(), privacy: .public)")
        guard runningGlide != nil, shift != 0 else { return }
        slotShiftCount += 1
        card.layer.add(Self.glideSpring.makeOffsetAnimation(from: -shift), forKey: "\(Self.slotShiftKey)\(slotShiftCount)")
    }

    private static let slotShiftKey = "slotShift"

    /// Moves the card to its new layout inside an animation already running, such as a rotation, on that animation's timing.
    func move(applyLayout: () -> Void, animations: () -> Void) {
        stopRunningGlide()
        showInputAtItsLayout()
        applyLayout()
        animations()
        space.layoutIfNeeded()
    }

    /// Places the card in its new slot at once and fades it in there, for an entry that shouldn't cross the screen.
    func appear(applyLayout: () -> Void) {
        UIView.performWithoutAnimation {
            stopRunningGlide()
            applyLayout()
            space.layoutIfNeeded()
            card.alpha = 0
        }
        UIView.animate(withDuration: Self.appearDuration, delay: 0,
                       options: [.curveEaseOut, .allowUserInteraction, .overrideInheritedDuration, .overrideInheritedCurve, .overrideInheritedOptions]) {
            self.card.alpha = 1
        }
    }

    /// Mirrors `appear`: a copy of the card, taken where it is drawn, sinks by `distance` and fades, while the card
    /// itself takes its new layout unseen, so what replaces it can fade in there.
    func sinkAway(by distance: CGFloat, applyLayout: () -> Void) {
        let copy = makeCopyWherePresented()
        UIView.performWithoutAnimation {
            stopRunningGlide()
            input.alpha = 0
            isInputDisplaced = true
            applyLayout()
            space.layoutIfNeeded()
        }
        let sink = UIAccessibility.isReduceMotionEnabled ? .identity : CGAffineTransform(translationX: 0, y: distance)
        UIView.animate(withDuration: Self.sinkDuration, delay: 0,
                       options: [.curveEaseIn, .overrideInheritedDuration, .overrideInheritedCurve, .overrideInheritedOptions],
                       animations: {
            copy?.transform = sink
            copy?.alpha = 0
        }, completion: { _ in
            copy?.removeFromSuperview()
        })
    }

    /// Applies a new layout while the input stays where it is drawn on screen, mid-glide included, for a transition
    /// that moves it from there.
    func applyLayoutKeepingInputInPlace(_ applyLayout: () -> Void) {
        let onScreenY = presentedMinY(of: input)
        UIView.performWithoutAnimation {
            stopRunningGlide()
            input.transform = .identity
            applyLayout()
            space.layoutIfNeeded()
            input.transform = CGAffineTransform(translationX: 0, y: onScreenY - minY(of: input))
            isInputDisplaced = true
        }
    }

    /// The card takes its new layout at once and fades in there while a copy fades out where it was drawn.
    private func crossfade(applyLayout: () -> Void, animations: () -> Void) -> FocusedCardGlide {
        let copy = makeCopyWherePresented()
        UIView.performWithoutAnimation {
            stopRunningGlide()
            showInputAtItsLayout()
            applyLayout()
            animations()
            space.layoutIfNeeded()
            card.alpha = 0
        }
        UIView.animate(withDuration: Self.crossfadeDuration, delay: 0,
                       options: [.curveEaseInOut, .allowUserInteraction, .overrideInheritedDuration, .overrideInheritedCurve, .overrideInheritedOptions],
                       animations: {
            copy?.alpha = 0
            self.card.alpha = 1
        }, completion: { _ in
            copy?.removeFromSuperview()
        })
        return FocusedCardGlide(arrivalTime: 0, travel: 0)
    }

    /// Ends every motion this mover started and shows the card and its input where their layout puts them.
    func stop() {
        guard hasMoved else { return }
        stopRunningGlide()
        card.layer.removeAnimation(forKey: "opacity")
        card.alpha = 1
        if isInputDisplaced {
            showInputAtItsLayout()
        }
        hasMoved = false
    }

    private func showInputAtItsLayout() {
        input.transform = .identity
        input.alpha = 1
        isInputDisplaced = false
    }

    /// Ends the glide where it is; the caller lays the card out afresh.
    private func stopRunningGlide() {
        hasMoved = true
        if runningGlide != nil { glideLogger.log("TG glide stopped early t=\(CACurrentMediaTime(), privacy: .public)") }
        runningGlide?.stopAnimation(true)
        runningGlide = nil
        card.layer.animationKeys()?.filter { $0.hasPrefix(Self.slotShiftKey) }.forEach { card.layer.removeAnimation(forKey: $0) }
        card.layer.removeAnimation(forKey: "transform")
        card.transform = .identity
    }

    /// Placed without animation: callers may run inside another animation, which would slide the copy in from its origin.
    private func makeCopyWherePresented() -> UIView? {
        guard let copy = card.snapshotView(afterScreenUpdates: false) else { return nil }
        UIView.performWithoutAnimation {
            copy.frame = card.layer.presentation()?.frame ?? card.frame
            copy.isUserInteractionEnabled = false
            card.superview?.insertSubview(copy, aboveSubview: card)
        }
        return copy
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
/// period, and a bounce above 0 overshoots. UIKit and SwiftUI both run it from the same physical constants, so content
/// riding the card moves on exactly its curve on every OS version.
private struct GlideSpring {
    let perceptualDuration: TimeInterval
    let bounce: CGFloat

    private let mass: CGFloat = 1
    private var dampingRatio: CGFloat { 1 - bounce }
    private var angularFrequency: CGFloat { 2 * .pi / perceptualDuration }
    private var stiffness: CGFloat { mass * angularFrequency * angularFrequency }
    private var damping: CGFloat { 2 * dampingRatio * (stiffness * mass).squareRoot() }

    /// Runs on its own timing, whatever animation encloses it.
    func makeAnimator(_ animations: @escaping () -> Void) -> UIViewPropertyAnimator {
        let timing = UISpringTimingParameters(mass: mass, stiffness: stiffness, damping: damping, initialVelocity: .zero)
        let animator = UIViewPropertyAnimator(duration: 0, timingParameters: timing)
        animator.addAnimations(animations)
        return animator
    }

    /// Moves a layer by `offset` at once and back to its place on this spring, on top of whatever else moves it.
    func makeOffsetAnimation(from offset: CGFloat) -> CASpringAnimation {
        let spring = CASpringAnimation(keyPath: "transform.translation.y")
        spring.mass = mass
        spring.stiffness = stiffness
        spring.damping = damping
        spring.fromValue = offset
        spring.toValue = 0
        spring.isAdditive = true
        spring.duration = spring.settlingDuration
        return spring
    }

    var animation: Animation {
        .interpolatingSpring(mass: Double(mass), stiffness: Double(stiffness), damping: Double(damping), initialVelocity: 0)
    }

    /// When the spring first crosses its target.
    var arrivalTime: TimeInterval {
        let dampedShare = (1 - dampingRatio * dampingRatio).squareRoot()
        return (.pi - atan2(dampedShare, dampingRatio)) / (angularFrequency * dampedShare)
    }
}
