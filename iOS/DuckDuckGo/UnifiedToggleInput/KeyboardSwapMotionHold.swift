//
//  KeyboardSwapMotionHold.swift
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

import Combine
import GameController
import UIKit
import os

/// Debug: intervals of the toggle switch, aligned with Instruments' Points of Interest.
let toggleGlideSignposter = OSSignposter(subsystem: "com.duckduckgo.mobile.ios", category: .pointsOfInterest)

/// The keyboard draws its new keys in its own process, after the app has done its work for a mode change.
/// Holding the view tree's clock until the keys are in makes every motion of the change start on that frame.
final class KeyboardSwapMotionHold {

    /// Keeps a keyboard that never reports its swap from holding the motion for longer than this.
    static let maximumHold: TimeInterval = 0.6

    private let layer: CALayer
    private var release: AnyCancellable?
    private var heldAt: CFTimeInterval = 0
    private var pendingResume: CFRunLoopObserver?
    private var holdInterval: OSSignpostIntervalState?

    /// Core Animation commits at order 2000000; resuming just before it lets the turn's own work finish first.
    private static let beforeCommitOrder: CFIndex = 1_999_000

    init(layer: CALayer) {
        self.layer = layer
    }

    /// Runs `change` with the clock held, so its animations start once the keys swap. Keyboard notifications
    /// that `change` itself posts don't count: the release only listens after it returns.
    func hold(during change: () -> Void) {
        // A hardware keyboard keeps the software one off screen, so no notification would release the hold.
        guard GCKeyboard.coalesced == nil else {
            return change()
        }
        release = nil
        cancelPendingResume()
        if layer.speed != 0 {
            heldAt = CACurrentMediaTime()
            layer.timeOffset = layer.convertTime(heldAt, from: nil)
            layer.speed = 0
            holdInterval = toggleGlideSignposter.beginInterval("hold")
        }
        change()
        release = Self.keysSwapped.sink { [weak self] in
            toggleGlideSignposter.emitEvent("keysSwapped")
            self?.resumeBeforeNextCommit()
        }
    }

    /// The keyboard's notifications start more work for the app in the same turn; motion starts after it.
    private func resumeBeforeNextCommit() {
        let observer = CFRunLoopObserverCreateWithHandler(nil, CFRunLoopActivity.beforeWaiting.rawValue, false,
                                                          Self.beforeCommitOrder) { [weak self] _, _ in
            self?.pendingResume = nil
            self?.resume()
        }
        pendingResume = observer
        CFRunLoopAddObserver(CFRunLoopGetMain(), observer, .commonModes)
    }

    private func cancelPendingResume() {
        guard let pendingResume else { return }
        CFRunLoopObserverInvalidate(pendingResume)
        self.pendingResume = nil
    }

    private func resume() {
        holdInterval.map { toggleGlideSignposter.endInterval("hold", $0) }
        holdInterval = nil
        release = nil
        let pausedTime = layer.timeOffset
        layer.speed = 1
        layer.timeOffset = 0
        layer.beginTime = 0
        layer.beginTime = layer.convertTime(CACurrentMediaTime(), from: nil) - pausedTime
    }

    /// Any keyboard notification means the keyboard has settled on its new keys, or has gone.
    private static var keysSwapped: AnyPublisher<Void, Never> {
        let center = NotificationCenter.default
        return Publishers.MergeMany([UIResponder.keyboardWillShowNotification,
                                     UIResponder.keyboardWillChangeFrameNotification,
                                     UIResponder.keyboardWillHideNotification].map { center.publisher(for: $0) })
            .map { _ in }
            .merge(with: Just(()).delay(for: .seconds(maximumHold), scheduler: DispatchQueue.main))
            .first()
            .eraseToAnyPublisher()
    }
}
