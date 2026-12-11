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

    struct State {
        let isVisible: Bool
        let animating: Bool
        let scrolling: Bool
        let delegateAttached: Bool

        var isSettled: Bool { !animating && !scrolling }
    }

    typealias Sleep = @MainActor (UInt64) async throws -> Void

    private final class Session {
        let isSampled: Bool
        var didReport = false

        init(isSampled: Bool) {
            self.isSampled = isSampled
        }
    }

    private static let settlementIntervals: [UInt64] = [2_000_000_000, 3_000_000_000]
    private static let appSession = Session(isSampled: Int.random(in: 0..<100) == 0)

    private let session: Session
    private let isEnabled: () -> Bool
    private let pixelFiring: PixelFiring?
    private let sleep: Sleep
    private var deadline: Task<Void, Never>?

    var hasPendingAttempt: Bool { deadline != nil }

    var canBeginAttempt: Bool {
        session.isSampled && !session.didReport && !hasPendingAttempt && isEnabled()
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

    func begin(state: State, snapshot: @escaping () -> State?) {
        guard !state.isVisible, canBeginAttempt else { return }
        let sleep = self.sleep
        deadline = Task { [weak self] in
            do {
                let intervals = Self.settlementIntervals
                for (index, interval) in intervals.enumerated() {
                    try await sleep(interval)
                    try Task.checkCancellation()
                    guard self?.isEnabled() == true, let state = snapshot() else {
                        self?.interrupt()
                        return
                    }
                    if state.isSettled || index == intervals.count - 1 {
                        self?.finishFromSnapshot(state: state)
                        return
                    }
                }
            } catch {
                if !Task.isCancelled { self?.interrupt() }
            }
        }
    }

    func didUpdate(state: State) {
        guard hasPendingAttempt else { return }
        guard isEnabled() else {
            interrupt()
            return
        }
        if state.isVisible, state.isSettled {
            finish(.succeeded)
        }
    }

    func interrupt() {
        deadline?.cancel()
        deadline = nil
    }

    private func finishFromSnapshot(state: State) {
        if state.isVisible, state.isSettled {
            finish(.succeeded)
        } else if !state.isVisible, !state.scrolling {
            finish(.missed(delegateAttached: state.delegateAttached))
        } else {
            interrupt()
        }
    }

    private func finish(_ pixel: ToolbarRevealPixel) {
        guard hasPendingAttempt else { return }
        interrupt()
        guard isEnabled(), !session.didReport else { return }
        session.didReport = true
        pixelFiring?.fire(pixel, frequency: .standard)
    }
}

private enum ToolbarRevealPixel: PixelKit.Event {
    case succeeded
    case missed(delegateAttached: Bool)

    var name: String {
        switch self {
        case .succeeded: "toolbar_reveal_succeeded"
        case .missed: "toolbar_reveal_missed"
        }
    }

    var standardParameters: [PixelKitStandardParameter]? { nil }

    var parameters: [String: String]? {
        switch self {
        case .succeeded: nil
        case .missed(let delegateAttached): ["delegateAttached": String(delegateAttached)]
        }
    }
}
