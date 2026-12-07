//
//  TabSidebarPresentationStateTests.swift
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

import CoreGraphics
import Testing
import UIComponents

@testable import DuckDuckGo_Privacy_Browser

@Suite("Tab sidebar presentation")
struct TabSidebarPresentationStateTests {

    private func state(from layout: TabSidebarLayout, after events: [TabSidebarPresentationState.Event]) -> TabSidebarPresentationState {
        var state = TabSidebarPresentationState(layout: layout)
        events.forEach { state.handle($0) }
        return state
    }

    @available(macOS 13, *)
    @Test("Starts in the user's last layout", .timeLimit(.minutes(1)),
          arguments: [(TabSidebarLayout.expanded, TabSidebarPresentation.expanded), (.compact, .compact)])
    func startsInLastLayout(layout: TabSidebarLayout, expected: TabSidebarPresentation) {
        #expect(TabSidebarPresentationState(layout: layout).presentation == expected)
    }

    @available(macOS 13, *)
    @Test("Toggle switches between expanded and the rail", .timeLimit(.minutes(1)))
    func toggle() {
        #expect(state(from: .expanded, after: [.toggle]).presentation == .compact)
        #expect(state(from: .expanded, after: [.toggle, .toggle]).presentation == .expanded)
    }

    @available(macOS 13, *)
    @Test("Full screen hides either layout and restores it after", .timeLimit(.minutes(1)),
          arguments: [TabSidebarLayout.expanded, .compact])
    func fullScreen(layout: TabSidebarLayout) {
        let hidden = state(from: layout, after: [.fullScreen(true)])
        #expect(hidden.presentation == .hiddenInFullScreen)
        #expect(hidden.layout == layout)
        #expect(state(from: layout, after: [.fullScreen(true), .fullScreen(false)]).layout == layout)
    }

    @available(macOS 13, *)
    @Test("Toggling a sidebar hidden in full screen shows it in the same layout", .timeLimit(.minutes(1)))
    func toggleInFullScreen() {
        #expect(state(from: .compact, after: [.fullScreen(true), .toggle]).presentation == .compact)
    }

    @available(macOS 13, *)
    @Test("In full screen, toggling again hides the sidebar without changing its layout", .timeLimit(.minutes(1)))
    func toggleTwiceInFullScreen() {
        let hiddenAgain = state(from: .expanded, after: [.fullScreen(true), .toggle, .toggle])
        #expect(hiddenAgain.presentation == .hiddenInFullScreen)
        #expect(state(from: .expanded, after: [.fullScreen(true), .toggle, .toggle, .fullScreen(false)]).presentation == .expanded)
    }

    @available(macOS 13, *)
    @Test("A sidebar shown in full screen stays shown after leaving it", .timeLimit(.minutes(1)))
    func shownInFullScreenThenExit() {
        #expect(state(from: .compact, after: [.fullScreen(true), .toggle, .fullScreen(false)]).presentation == .compact)
    }

    @available(macOS 13, *)
    @Test("Dragging the edge narrower than the threshold collapses to the rail, wider expands", .timeLimit(.minutes(1)),
          arguments: [
            (TabSidebarLayout.expanded, CGFloat(149), TabSidebarLayout.compact),
            (.expanded, 150, .expanded),
            (.compact, 150, .expanded),
            (.compact, 149, .compact),
          ])
    func dragSnaps(from layout: TabSidebarLayout, width: CGFloat, expected: TabSidebarLayout) {
        #expect(state(from: layout, after: [.dragged(width: width)]).layout == expected)
    }

    @available(macOS 13, *)
    @Test("Dragging does nothing while full screen hides the sidebar", .timeLimit(.minutes(1)))
    func dragWhileHidden() {
        #expect(state(from: .expanded, after: [.fullScreen(true), .dragged(width: 60)]).layout == .expanded)
    }
}
