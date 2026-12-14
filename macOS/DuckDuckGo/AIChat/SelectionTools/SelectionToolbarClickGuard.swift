//
//  SelectionToolbarClickGuard.swift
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

import Foundation

/// Ignores clicks on the selection toolbar for a moment after it appears or the page moves it. The page reports where
/// the selection is, so a page could slide the toolbar under a click the user already meant for something else;
/// browsers hold permission prompts back the same way.
final class SelectionToolbarClickGuard {

    /// How long clicks are ignored after the toolbar appears or moves.
    static let delay: TimeInterval = 0.5

    /// Smaller moves are the page settling, such as a scrollbar appearing, rather than the toolbar going somewhere new.
    private static let moveTolerance: CGFloat = 4

    /// Monotonic seconds, so a clock change can't open the guard early.
    private let now: () -> TimeInterval
    private var restartedAt: TimeInterval?
    private var placedAt: CGPoint?
    private var wasVisible = false

    init(now: @escaping () -> TimeInterval = { ProcessInfo.processInfo.systemUptime }) {
        self.now = now
    }

    /// Whether a click now is the user's to make.
    var allowsClicks: Bool {
        guard let restartedAt else { return true }
        return now() - restartedAt >= Self.delay
    }

    /// Starts the delay again, as the toolbar appears.
    func restart() {
        restartedAt = now()
    }

    /// Records where the toolbar went. A move the page caused that takes it somewhere new, or back into view, starts
    /// the delay again; the toolbar's own changes, such as expanding from the chip, don't.
    func placed(at topLeft: CGPoint, isVisible: Bool, movedByPage: Bool) {
        let movedFar = placedAt.map { max(abs($0.x - topLeft.x), abs($0.y - topLeft.y)) > Self.moveTolerance } ?? true
        if movedByPage, isVisible, movedFar || !wasVisible {
            restart()
        }
        placedAt = topLeft
        wasVisible = isVisible
    }
}
