//
//  ToolbarRevealInstrumentation.swift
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

import PixelKit

@MainActor
final class ToolbarRevealInstrumentation {

    enum Trigger: String {
        case pill
        case bottomTap = "bottom_tap"
        case scroll
    }

    enum Pose: String {
        case hidden
        case partial
        case visible
    }

    enum Outcome: String {
        case revealed
        case stillHidden = "still_hidden"
        case interrupted
        case suppressed
    }

    struct State {
        let position: AddressBarPosition
        let pose: Pose
        let animating: Bool
        let scrolling: Bool
        let webKeyboard: Bool
        let interactionDisabled: Bool
        let delegateAttached: Bool
        let pillAvailable: Bool
        let interactiveInsets: Bool
        let deferredInsets: Bool

        var isSettled: Bool { !animating && !scrolling }
    }

    typealias Sleep = @MainActor (UInt64) async throws -> Void

    private struct Attempt {
        let trigger: Trigger
        let initialState: State
    }

    private final class Session {
        let isSampled: Bool
        var completedAttempts = 0

        init(isSampled: Bool) {
            self.isSampled = isSampled
        }
    }

    private static let maximumAttempts = 3
    private static let settlementIntervals: [UInt64] = [2_000_000_000, 3_000_000_000]
    private static let appSession = Session(isSampled: Int.random(in: 0..<100) == 0)

    private let session: Session
    private let isEnabled: () -> Bool
    private let pixelFiring: PixelFiring?
    private let sleep: Sleep
    private var attempt: Attempt?
    private var deadline: Task<Void, Never>?

    var hasPendingAttempt: Bool { attempt != nil }

    var canBeginAttempt: Bool {
        session.isSampled && session.completedAttempts < Self.maximumAttempts && !hasPendingAttempt && isEnabled()
    }

    init(isEnabled: @escaping () -> Bool,
         pixelFiring: PixelFiring? = PixelKit.shared,
         isSampled: Bool? = nil,
         sleep: @escaping Sleep = { try await Task.sleep(nanoseconds: $0) }) {
        self.session = isSampled.map(Session.init(isSampled:)) ?? Self.appSession
        self.isEnabled = isEnabled
        self.pixelFiring = pixelFiring
        self.sleep = sleep
    }

    deinit {
        deadline?.cancel()
    }

    func begin(_ trigger: Trigger, state: State, snapshot: @escaping () -> State?) {
        guard state.pose != .visible, canBeginAttempt else { return }
        attempt = Attempt(trigger: trigger, initialState: state)

        let sleep = self.sleep
        deadline = Task { [weak self] in
            var latestState = state
            do {
                for interval in Self.settlementIntervals {
                    try await sleep(interval)
                    try Task.checkCancellation()
                    guard let state = snapshot() else {
                        self?.interrupt(state: latestState)
                        return
                    }
                    latestState = state
                    if state.isSettled {
                        self?.finishFromSnapshot(state: state)
                        return
                    }
                }
                self?.finishFromSnapshot(state: latestState)
            } catch {
                // The attempt settled or was interrupted before the deadline.
            }
        }
    }

    func didUpdate(state: State) {
        guard hasPendingAttempt else { return }
        guard isEnabled() else {
            clearAttempt()
            return
        }
        if state.pose == .visible, state.isSettled {
            finish(.revealed, state: state)
        }
    }

    func interrupt(state: State?) {
        guard let attempt else { return }
        finish(.interrupted, state: state ?? attempt.initialState)
    }

    private func finishFromSnapshot(state: State) {
        if state.pose == .visible, state.isSettled {
            finish(.revealed, state: state)
        } else if state.pose == .visible || state.scrolling {
            finish(.interrupted, state: state)
        } else if state.interactionDisabled || state.webKeyboard {
            finish(.suppressed, state: state)
        } else {
            finish(.stillHidden, state: state)
        }
    }

    private func finish(_ outcome: Outcome, state: State) {
        guard let attempt else { return }
        clearAttempt()
        guard isEnabled(), session.completedAttempts < Self.maximumAttempts else { return }
        session.completedAttempts += 1
        pixelFiring?.fire(ToolbarRevealPixel(
            trigger: attempt.trigger,
            outcome: outcome,
            initial: attempt.initialState,
            final: state
        ), frequency: .standard)
    }

    private func clearAttempt() {
        attempt = nil
        deadline?.cancel()
        deadline = nil
    }
}

private struct ToolbarRevealPixel: PixelKit.Event {
    let trigger: ToolbarRevealInstrumentation.Trigger
    let outcome: ToolbarRevealInstrumentation.Outcome
    let initial: ToolbarRevealInstrumentation.State
    let final: ToolbarRevealInstrumentation.State

    var name: String { "toolbar_reveal_outcome" }
    var standardParameters: [PixelKitStandardParameter]? { nil }

    var parameters: [String: String]? {
        [
            "trigger": trigger.rawValue,
            "outcome": outcome.rawValue,
            "position": initial.position.rawValue,
            "startPose": initial.pose.rawValue,
            "pose": final.pose.rawValue,
            "startedDuringScroll": String(initial.scrolling),
            "animating": String(final.animating),
            "scrolling": String(final.scrolling),
            "webKeyboard": String(final.webKeyboard),
            "interactionDisabled": String(final.interactionDisabled),
            "delegateAttached": String(final.delegateAttached),
            "pillAvailable": String(final.pillAvailable),
            "interactiveInsets": String(final.interactiveInsets),
            "deferredInsets": String(final.deferredInsets)
        ]
    }
}
