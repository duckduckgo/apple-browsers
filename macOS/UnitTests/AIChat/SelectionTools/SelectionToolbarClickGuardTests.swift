//
//  SelectionToolbarClickGuardTests.swift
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
import Testing
@testable import DuckDuckGo_Privacy_Browser

@Suite("Selection toolbar click guard")
final class SelectionToolbarClickGuardTests {

    private var now: TimeInterval = 10
    private lazy var clickGuard = SelectionToolbarClickGuard(now: { [unowned self] in now })

    @available(macOS 13, *)
    @Test(.timeLimit(.minutes(1)))
    func allowsClicks_BeforeTheToolbarFirstShows() {
        #expect(clickGuard.allowsClicks)
    }

    @available(macOS 13, *)
    @Test(.timeLimit(.minutes(1)))
    func ignoresClicks_ForTheDelayAfterTheToolbarShows() {
        clickGuard.restart()
        clickGuard.placed(at: CGPoint(x: 100, y: 100), isVisible: true, movedByPage: false)

        #expect(!clickGuard.allowsClicks)
        now += 0.375
        #expect(!clickGuard.allowsClicks)
        now += 0.125
        #expect(clickGuard.allowsClicks)
    }

    // Only moves the page reports count, and only those that take the toolbar somewhere new or back into view.
    @available(macOS 13, *)
    @Test(.timeLimit(.minutes(1)), arguments: [
        // Page moves it far
        (movedByPage: true, to: CGPoint(x: 300, y: 300), wasVisible: true, isVisible: true, expectAllowed: false),
        // Page nudges it a few points
        (movedByPage: true, to: CGPoint(x: 104, y: 96), wasVisible: true, isVisible: true, expectAllowed: true),
        // Its own change moves it far
        (movedByPage: false, to: CGPoint(x: 300, y: 300), wasVisible: true, isVisible: true, expectAllowed: true),
        // Page scrolls it back into view
        (movedByPage: true, to: CGPoint(x: 100, y: 100), wasVisible: false, isVisible: true, expectAllowed: false),
        // Page scrolls it out of view
        (movedByPage: true, to: CGPoint(x: 100, y: 100), wasVisible: true, isVisible: false, expectAllowed: true),
    ])
    func restartsTheDelay_WhenThePageMovesTheToolbar(movedByPage: Bool, to topLeft: CGPoint, wasVisible: Bool, isVisible: Bool, expectAllowed: Bool) {
        clickGuard.placed(at: CGPoint(x: 100, y: 100), isVisible: wasVisible, movedByPage: false)

        clickGuard.placed(at: topLeft, isVisible: isVisible, movedByPage: movedByPage)

        #expect(clickGuard.allowsClicks == expectAllowed)
    }
}
