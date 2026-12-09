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

import UIKit

/// Moves the focused input card between the top bar and the keyboard. The glide is a transform, so the extra
/// layout passes a keyboard or mode change triggers can't make the card jump.
final class FocusedCardMover {

    private enum Glide {
        static let duration: TimeInterval = 0.45
        static let damping: CGFloat = 0.9
        static let transformKey = "transform"
    }

    /// The minimum ride, so a keyboard that reports no duration still moves the card instead of snapping it.
    private static let minimumKeyboardRide: TimeInterval = 0.25

    private var glideCount = 0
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
    /// `completion` runs once the card lands, and not for a glide a newer one replaced.
    func glide(applyLayout: () -> Void, animations: @escaping () -> Void, completion: @escaping () -> Void) {
        glideCount += 1
        let glideNumber = glideCount
        let startY = presentedMinY(of: input)
        UIView.performWithoutAnimation {
            card.layer.removeAnimation(forKey: Glide.transformKey)
            card.transform = .identity
            input.transform = .identity
            input.alpha = 1
            applyLayout()
            space.layoutIfNeeded()
            card.transform = CGAffineTransform(translationX: 0, y: startY - minY(of: input))
        }
        UIView.animate(withDuration: Glide.duration, delay: 0, usingSpringWithDamping: Glide.damping, initialSpringVelocity: 0,
                       options: [.allowUserInteraction, .overrideInheritedDuration, .overrideInheritedCurve, .overrideInheritedOptions]) {
            self.card.transform = .identity
            animations()
        } completion: { _ in
            guard glideNumber == self.glideCount else { return }
            completion()
        }
    }

    /// Runs the card's move inside the keyboard's own animation, so both travel as one.
    /// `keyboardCurve` is the notification's raw `UIView.AnimationCurve` value.
    func rideKeyboard(duration: TimeInterval, keyboardCurve: UInt, applyLayout: @escaping () -> Void) {
        let options = UIView.AnimationOptions(rawValue: keyboardCurve << 16).union([.beginFromCurrentState, .allowUserInteraction])
        UIView.animate(withDuration: max(duration, Self.minimumKeyboardRide), delay: 0, options: options) {
            applyLayout()
            self.space.layoutIfNeeded()
        }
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
