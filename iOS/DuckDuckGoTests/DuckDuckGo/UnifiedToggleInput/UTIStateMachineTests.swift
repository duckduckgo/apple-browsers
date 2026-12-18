//
//  UTIStateMachineTests.swift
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

import AIChat
import XCTest
@testable import DuckDuckGo

@MainActor
final class UTIStateMachineTests: XCTestCase {

    private func makeSUT(_ displayState: UnifiedToggleInputDisplayState,
                         host: UnifiedToggleInputHost = .omnibar,
                         hidesToggleOnDuckAITab: Bool = false) -> UTIStateMachine {
        UTIStateMachine(displayState: displayState, host: host, hidesToggleOnDuckAITab: hidesToggleOnDuckAITab)
    }

    /// One row per display state, asserting the whole predicate vector. Adding a top-level display
    /// state fails to compile here (the switch is exhaustive) and forces a new row; adding an
    /// `ExpansionState` / `OmnibarState` sub-case grows `allDisplayStates` on its own. That's the point.
    private struct Expectation {
        let isOmnibarSession: Bool
        let isAITabState: Bool
        let isAITabExpanded: Bool
        let isAITabCollapsed: Bool
        let isContextualChatState: Bool
        let isContextualChatExpanded: Bool
        let isContextualChatCollapsed: Bool
        let isOmnibarEditing: Bool
        let isDuckAISurfaceForAttribution: Bool
        let isInputPaneExpanded: Bool
        let isInputEditing: Bool
        let isActive: Bool
        let omnibarState: UnifiedToggleInputDisplayState.OmnibarState?
        let pixelSurface: UnifiedToggleInputPixelSurface
    }

    private func expectation(for displayState: UnifiedToggleInputDisplayState) -> Expectation {
        switch displayState {
        case .hidden:
            return Expectation(isOmnibarSession: false, isAITabState: false, isAITabExpanded: false,
                               isAITabCollapsed: false, isContextualChatState: false, isContextualChatExpanded: false,
                               isContextualChatCollapsed: false, isOmnibarEditing: false,
                               isDuckAISurfaceForAttribution: false, isInputPaneExpanded: false,
                               isInputEditing: false, isActive: false, omnibarState: nil, pixelSurface: .addressBar)
        case .contextualChat(.expanded):
            return Expectation(isOmnibarSession: false, isAITabState: false, isAITabExpanded: false,
                               isAITabCollapsed: false, isContextualChatState: true, isContextualChatExpanded: true,
                               isContextualChatCollapsed: false, isOmnibarEditing: false,
                               isDuckAISurfaceForAttribution: true, isInputPaneExpanded: true,
                               isInputEditing: true, isActive: true, omnibarState: nil, pixelSurface: .contextualChat)
        case .contextualChat(.collapsed):
            return Expectation(isOmnibarSession: false, isAITabState: false, isAITabExpanded: false,
                               isAITabCollapsed: false, isContextualChatState: true, isContextualChatExpanded: false,
                               isContextualChatCollapsed: true, isOmnibarEditing: false,
                               isDuckAISurfaceForAttribution: true, isInputPaneExpanded: false,
                               isInputEditing: false, isActive: true, omnibarState: nil, pixelSurface: .contextualChat)
        case .aiTab(.collapsed):
            return Expectation(isOmnibarSession: false, isAITabState: true, isAITabExpanded: false,
                               isAITabCollapsed: true, isContextualChatState: false, isContextualChatExpanded: false,
                               isContextualChatCollapsed: false, isOmnibarEditing: false,
                               isDuckAISurfaceForAttribution: true, isInputPaneExpanded: false,
                               isInputEditing: false, isActive: true, omnibarState: nil, pixelSurface: .duckAI)
        case .aiTab(.expanded):
            return Expectation(isOmnibarSession: false, isAITabState: true, isAITabExpanded: true,
                               isAITabCollapsed: false, isContextualChatState: false, isContextualChatExpanded: false,
                               isContextualChatCollapsed: false, isOmnibarEditing: false,
                               isDuckAISurfaceForAttribution: true, isInputPaneExpanded: true,
                               isInputEditing: true, isActive: true, omnibarState: nil, pixelSurface: .duckAI)
        case .omnibar(.active):
            return Expectation(isOmnibarSession: true, isAITabState: false, isAITabExpanded: false,
                               isAITabCollapsed: false, isContextualChatState: false, isContextualChatExpanded: false,
                               isContextualChatCollapsed: false, isOmnibarEditing: true,
                               isDuckAISurfaceForAttribution: false, isInputPaneExpanded: true,
                               isInputEditing: true, isActive: true, omnibarState: .active, pixelSurface: .addressBar)
        case .omnibar(.inactive):
            return Expectation(isOmnibarSession: true, isAITabState: false, isAITabExpanded: false,
                               isAITabCollapsed: false, isContextualChatState: false, isContextualChatExpanded: false,
                               isContextualChatCollapsed: false, isOmnibarEditing: false,
                               isDuckAISurfaceForAttribution: false, isInputPaneExpanded: false,
                               isInputEditing: true, isActive: true, omnibarState: .inactive, pixelSurface: .addressBar)
        }
    }

    /// Derived rather than hand-listed so a new `ExpansionState` / `OmnibarState` case can't be silently
    /// skipped by every test below.
    private static let allDisplayStates: [UnifiedToggleInputDisplayState] =
        [.hidden]
        + UnifiedToggleInputDisplayState.ExpansionState.allCases.map { .contextualChat($0) }
        + UnifiedToggleInputDisplayState.ExpansionState.allCases.map { .aiTab($0) }
        + UnifiedToggleInputDisplayState.OmnibarState.allCases.map { .omnibar($0) }

    // MARK: - Full predicate vector

    func test_predicateVector_forEveryDisplayState() {
        for displayState in Self.allDisplayStates {
            let sut = makeSUT(displayState)
            let expected = expectation(for: displayState)
            let context = "\(displayState)"

            XCTAssertEqual(sut.isOmnibarSession, expected.isOmnibarSession, "isOmnibarSession — \(context)")
            XCTAssertEqual(sut.isAITabState, expected.isAITabState, "isAITabState — \(context)")
            XCTAssertEqual(sut.isAITabExpanded, expected.isAITabExpanded, "isAITabExpanded — \(context)")
            XCTAssertEqual(sut.isAITabCollapsed, expected.isAITabCollapsed, "isAITabCollapsed — \(context)")
            XCTAssertEqual(sut.isContextualChatState, expected.isContextualChatState, "isContextualChatState — \(context)")
            XCTAssertEqual(sut.isContextualChatExpanded, expected.isContextualChatExpanded, "isContextualChatExpanded — \(context)")
            XCTAssertEqual(sut.isContextualChatCollapsed, expected.isContextualChatCollapsed, "isContextualChatCollapsed — \(context)")
            XCTAssertEqual(sut.isOmnibarEditing, expected.isOmnibarEditing, "isOmnibarEditing — \(context)")
            XCTAssertEqual(sut.isDuckAISurfaceForAttribution, expected.isDuckAISurfaceForAttribution, "isDuckAISurfaceForAttribution — \(context)")
            XCTAssertEqual(sut.isInputPaneExpanded, expected.isInputPaneExpanded, "isInputPaneExpanded — \(context)")
            XCTAssertEqual(sut.isInputEditing, expected.isInputEditing, "isInputEditing — \(context)")
            XCTAssertEqual(sut.isActive, expected.isActive, "isActive — \(context)")
            XCTAssertEqual(sut.omnibarState, expected.omnibarState, "omnibarState — \(context)")
            XCTAssertEqual(sut.pixelSurface, expected.pixelSurface, "pixelSurface — \(context)")
        }
    }

    func test_transition_movesToTheNewStateAndItsPredicates() {
        let sut = makeSUT(.hidden)
        XCTAssertFalse(sut.isActive)

        sut.transition(to: .aiTab(.collapsed))

        XCTAssertTrue(sut.isAITabCollapsed)
        XCTAssertFalse(sut.isAITabExpanded)
        XCTAssertTrue(sut.isActive)
    }

    // MARK: - isSearchOnAITab

    /// Deliberately requires `.aiTab(.expanded)`, not any AI-tab state: a collapsed Duck.ai tab has no
    /// input pane for a mode to apply to. Widening this to `isAITabState` would make consumers fire on
    /// collapsed tabs, so the collapsed rows below are the ones that matter.
    func test_isSearchOnAITab_isTrueOnlyForExpandedAITabInSearchMode() {
        for displayState in Self.allDisplayStates {
            for inputMode in TextEntryMode.allCases {
                let sut = makeSUT(displayState)
                let expected = displayState == .aiTab(.expanded) && inputMode == .search

                XCTAssertEqual(sut.isSearchOnAITab(inputMode: inputMode), expected,
                               "isSearchOnAITab — \(displayState) / \(inputMode)")
            }
        }
    }

    func test_isSearchOnAITab_isFalseOnCollapsedAITabEvenInSearchMode() {
        let sut = makeSUT(.aiTab(.collapsed))

        XCTAssertFalse(sut.isSearchOnAITab(inputMode: .search))
    }

    // MARK: - cardLayout

    private func renderState(for displayState: UnifiedToggleInputDisplayState,
                             host: UnifiedToggleInputHost,
                             inputMode: TextEntryMode = .aiChat,
                             isToggleEnabled: Bool = false) -> UTIRenderState {
        makeSUT(displayState, host: host).computeRenderState(
            inputMode: inputMode,
            textState: .empty,
            cardPosition: .bottom,
            isInputVisibleForKeyboard: true,
            isContentOverlaySuppressed: false,
            isToggleEnabled: isToggleEnabled,
            floatingReturnKeyState: .empty
        )
    }

    func test_cardLayout_isFlankedByFireAndMenuForTheCollapsedAITab() {
        XCTAssertEqual(renderState(for: .aiTab(.collapsed), host: .omnibar).cardLayout, .flanked(.aiTab))
    }

    func test_cardLayout_collapsedAITabTakesTheRoomOfAccessoriesHostedElsewhere() {
        let sut = makeSUT(.aiTab(.collapsed), host: .omnibar)
        sut.hostsAITabAccessoriesElsewhere = true

        XCTAssertEqual(renderState(of: sut).cardLayout, .flanked([]))
    }

    func test_cardLayout_contextualCollapsedPillIsBareWithoutAccessories() {
        XCTAssertEqual(renderState(for: .contextualChat(.collapsed), host: .contextualChat).cardLayout, .collapsed)
    }

    func test_cardLayout_contextualCollapsedPillIsFlankedByItsAccessories() {
        let sut = makeSUT(.contextualChat(.collapsed), host: .contextualChat)
        sut.contextualCollapsedAccessories = .fire

        XCTAssertEqual(renderState(of: sut).cardLayout, .flanked(.fire))
    }

    func test_cardLayout_expandedContextualChatIgnoresCollapsedAccessories() {
        let sut = makeSUT(.contextualChat(.expanded), host: .contextualChat)
        sut.contextualCollapsedAccessories = .fire

        XCTAssertEqual(renderState(of: sut).cardLayout, .expanded(showsToggle: false, showsToolbar: true))
    }

    private func renderState(of sut: UTIStateMachine) -> UTIRenderState {
        sut.computeRenderState(inputMode: .aiChat, textState: .empty, cardPosition: .bottom,
                               isInputVisibleForKeyboard: true, isContentOverlaySuppressed: false,
                               isToggleEnabled: false, floatingReturnKeyState: .empty)
    }

    func test_cardLayout_isBarePillWhenHidden() {
        XCTAssertEqual(renderState(for: .hidden, host: .omnibar).cardLayout, .collapsed)
        XCTAssertEqual(renderState(for: .hidden, host: .contextualChat).cardLayout, .collapsed)
    }

    func test_cardLayout_keepsTheToolbarCardForExpandedContextualChat() {
        XCTAssertEqual(renderState(for: .contextualChat(.expanded), host: .contextualChat).cardLayout,
                       .expanded(showsToggle: false, showsToolbar: true))
    }

    /// A collapsed sheet has no input pane — both keyboard dismissal and content visibility read this.
    func test_renderState_forCollapsedContextualChat_isNotExpandedAndHidesContent() {
        let state = renderState(for: .contextualChat(.collapsed), host: .contextualChat)

        XCTAssertFalse(state.isExpanded)
        XCTAssertTrue(state.isInputVisible)
        XCTAssertFalse(state.isContentVisible)
    }

    // MARK: - isInputEditing

    /// One assertion per composed term, each labelled with the term it covers, so dropping a term
    /// fails a named test here rather than only shifting a row of the predicate vector.
    func test_isInputEditing_isTrueForEveryEditableState() {
        XCTAssertTrue(makeSUT(.omnibar(.active)).isInputEditing, "isOmnibarSession term")
        XCTAssertTrue(makeSUT(.omnibar(.inactive)).isInputEditing, "isOmnibarSession term — inactive still counts as editing")
        XCTAssertTrue(makeSUT(.aiTab(.expanded)).isInputEditing, "isAITabExpanded term")
        XCTAssertTrue(makeSUT(.contextualChat(.expanded)).isInputEditing, "isContextualChatExpanded term")
    }

    func test_isInputEditing_isFalseWhenHiddenOrOnACollapsedDuckAISurface() {
        XCTAssertFalse(makeSUT(.hidden).isInputEditing)
        XCTAssertFalse(makeSUT(.aiTab(.collapsed)).isInputEditing, "collapsed is the discriminating half of the isAITabExpanded term")
        XCTAssertFalse(makeSUT(.contextualChat(.collapsed)).isInputEditing,
                       "collapsed is the discriminating half of the isContextualChatExpanded term")
    }

    /// `.omnibar(.inactive)` is editing but not expanded — the one state that separates the two,
    /// so it's what keeps them from being folded together.
    func test_isInputEditing_andIsInputPaneExpanded_divergeOnInactiveOmnibar() {
        let sut = makeSUT(.omnibar(.inactive))

        XCTAssertTrue(sut.isInputEditing)
        XCTAssertFalse(sut.isInputPaneExpanded)
    }

    // MARK: - isDuckAISurfaceForAttribution

    func test_isDuckAISurfaceForAttribution_coversBothAITabSubStatesAndContextualChat() {
        XCTAssertTrue(makeSUT(.aiTab(.collapsed)).isDuckAISurfaceForAttribution, "isAITabState term")
        XCTAssertTrue(makeSUT(.aiTab(.expanded)).isDuckAISurfaceForAttribution, "isAITabState term — expansion is irrelevant to attribution")
        XCTAssertTrue(makeSUT(.contextualChat(.expanded)).isDuckAISurfaceForAttribution, "isContextualChatState term")
        XCTAssertTrue(makeSUT(.contextualChat(.collapsed)).isDuckAISurfaceForAttribution,
                      "isContextualChatState term — expansion is irrelevant to attribution")
    }

    func test_isDuckAISurfaceForAttribution_isFalseForAddressBarStates() {
        XCTAssertFalse(makeSUT(.hidden).isDuckAISurfaceForAttribution)
        XCTAssertFalse(makeSUT(.omnibar(.active)).isDuckAISurfaceForAttribution)
        XCTAssertFalse(makeSUT(.omnibar(.inactive)).isDuckAISurfaceForAttribution)
    }

    // MARK: - pixelSurface

    /// The precedence isn't observable from the predicate vector — no display state hits two
    /// branches — so pin the ordering and the fallback here.
    func test_pixelSurface_prefersContextualChatThenDuckAIThenAddressBar() {
        XCTAssertEqual(makeSUT(.contextualChat(.expanded)).pixelSurface, .contextualChat, "contextual chat is checked first")
        XCTAssertEqual(makeSUT(.contextualChat(.collapsed)).pixelSurface, .contextualChat, "collapsing doesn't change the surface")
        XCTAssertEqual(makeSUT(.aiTab(.collapsed)).pixelSurface, .duckAI)
        XCTAssertEqual(makeSUT(.aiTab(.expanded)).pixelSurface, .duckAI)
    }

    func test_pixelSurface_fallsBackToAddressBarForOmnibarAndHidden() {
        XCTAssertEqual(makeSUT(.omnibar(.active)).pixelSurface, .addressBar)
        XCTAssertEqual(makeSUT(.omnibar(.inactive)).pixelSurface, .addressBar)
        XCTAssertEqual(makeSUT(.hidden).pixelSurface, .addressBar, "hidden has no surface of its own")
    }

    // MARK: - isAITabCollapsed

    func test_isAITabCollapsed_isTrueOnlyForTheCollapsedAITab() {
        XCTAssertTrue(makeSUT(.aiTab(.collapsed)).isAITabCollapsed)
        XCTAssertFalse(makeSUT(.aiTab(.expanded)).isAITabCollapsed, "differs only in the AI-tab sub-state")
        XCTAssertFalse(makeSUT(.hidden).isAITabCollapsed, "hidden is not a collapsed Duck.ai tab")
    }

    // MARK: - isToggleVisible

    /// Full `hidesToggleOnDuckAITab` × `isToggleEnabled` cross on an AI-tab state and on the two
    /// non-AI surfaces. Expectations are literals, not a restatement of the implementation's formula.
    func test_isToggleVisible_matrix() {
        let cases: [(displayState: UnifiedToggleInputDisplayState, hidesOnDuckAITab: Bool, isToggleEnabled: Bool, expected: Bool)] = [
            (.omnibar(.active), false, false, false),
            (.omnibar(.active), false, true, true),
            (.omnibar(.active), true, false, false),
            (.omnibar(.active), true, true, true),
            (.contextualChat(.expanded), false, false, false),
            (.contextualChat(.expanded), false, true, true),
            (.contextualChat(.expanded), true, false, false),
            (.contextualChat(.expanded), true, true, true),
            (.contextualChat(.collapsed), false, false, false),
            (.contextualChat(.collapsed), false, true, true),
            (.contextualChat(.collapsed), true, false, false),
            (.contextualChat(.collapsed), true, true, true),
            (.aiTab(.expanded), false, false, false),
            (.aiTab(.expanded), false, true, true),
            (.aiTab(.expanded), true, false, false),
            (.aiTab(.expanded), true, true, false),
            (.aiTab(.collapsed), false, false, false),
            (.aiTab(.collapsed), false, true, true),
            (.aiTab(.collapsed), true, false, false),
            (.aiTab(.collapsed), true, true, false)
        ]

        for testCase in cases {
            let sut = makeSUT(testCase.displayState, hidesToggleOnDuckAITab: testCase.hidesOnDuckAITab)

            XCTAssertEqual(sut.isToggleVisible(isToggleEnabled: testCase.isToggleEnabled), testCase.expected,
                           "\(testCase.displayState) / hidesOnDuckAITab \(testCase.hidesOnDuckAITab) / enabled \(testCase.isToggleEnabled)")
        }
    }

    // MARK: - Disjointness relied on by call sites

    /// `MainViewController.adjustUI` ANDs `!isAITabCollapsed` with `isOmnibarSession`; that term is only
    /// redundant (rather than wrong) because the two can never be true at once.
    func test_isAITabCollapsed_andIsOmnibarSession_areNeverBothTrue() {
        for displayState in Self.allDisplayStates {
            let sut = makeSUT(displayState)

            XCTAssertFalse(sut.isAITabCollapsed && sut.isOmnibarSession, "\(displayState)")
        }
    }

    func test_aiTabCollapsedAndExpanded_areMutuallyExclusive() {
        for displayState in Self.allDisplayStates {
            let sut = makeSUT(displayState)

            XCTAssertFalse(sut.isAITabCollapsed && sut.isAITabExpanded, "\(displayState)")
            if sut.isAITabCollapsed || sut.isAITabExpanded {
                XCTAssertTrue(sut.isAITabState, "\(displayState)")
            }
        }
    }

    /// `dismissOmnibarKeyboard` replaced a three-case switch with `guard isInputPaneExpanded`, so this
    /// set is now load-bearing for keyboard dismissal.
    func test_isInputPaneExpanded_coversExactlyContextualChatExpandedAITabAndOmnibarEditing() {
        let expectedTrue: [UnifiedToggleInputDisplayState] = [.contextualChat(.expanded), .aiTab(.expanded), .omnibar(.active)]

        for displayState in Self.allDisplayStates {
            let sut = makeSUT(displayState)

            XCTAssertEqual(sut.isInputPaneExpanded, expectedTrue.contains(displayState), "\(displayState)")
        }
    }

    // MARK: - omnibarState

    func test_omnibarState_isNilForEveryNonOmnibarState() {
        for displayState in Self.allDisplayStates where sutIsNotOmnibar(displayState) {
            let sut = makeSUT(displayState)

            XCTAssertNil(sut.omnibarState, "\(displayState)")
        }
    }

    private func sutIsNotOmnibar(_ displayState: UnifiedToggleInputDisplayState) -> Bool {
        if case .omnibar = displayState { return false }
        return true
    }

    // MARK: - Resting surface

    func test_parkOnNewTabPage_succeedsOnlyWhileHidden() {
        for displayState in Self.allDisplayStates {
            let sut = makeSUT(displayState)
            XCTAssertEqual(sut.restingSurface, .chrome, "\(displayState) before parking")

            let didPark = sut.parkOnNewTabPage()

            let expectsPark = displayState == .hidden
            XCTAssertEqual(didPark, expectsPark, "\(displayState)")
            XCTAssertEqual(sut.isParkedOnNewTabPage, expectsPark, "\(displayState)")
            XCTAssertEqual(sut.restingSurface, expectsPark ? .newTabPage : .chrome, "\(displayState)")
        }
    }

    func test_anyNonHiddenTransition_clearsPark() {
        for displayState in Self.allDisplayStates where displayState != .hidden {
            let sut = makeSUT(.hidden)
            sut.parkOnNewTabPage()

            sut.transition(to: displayState)

            XCTAssertEqual(sut.restingSurface, .chrome, "\(displayState)")
        }
    }

    func test_hiddenTransition_keepsPark() {
        let sut = makeSUT(.hidden)
        sut.parkOnNewTabPage()

        sut.transition(to: .hidden)

        XCTAssertEqual(sut.restingSurface, .newTabPage)
    }

    func test_returnToNewTabPage_survivesOmnibarActiveInactiveFlips() {
        let sut = makeSUT(.omnibar(.active))
        sut.beginReturnToNewTabPage()

        sut.transition(to: .omnibar(.inactive))
        XCTAssertEqual(sut.restingSurface, .returningToNewTabPage)
        sut.transition(to: .omnibar(.active))
        XCTAssertEqual(sut.restingSurface, .returningToNewTabPage)
        sut.transition(to: .hidden)
        XCTAssertEqual(sut.restingSurface, .returningToNewTabPage)
        XCTAssertFalse(sut.isParkedOnNewTabPage)
    }

    func test_duckAISurfaceTransition_endsReturnToNewTabPage() {
        for displayState: UnifiedToggleInputDisplayState in [.aiTab(.collapsed), .aiTab(.expanded),
                                                             .contextualChat(.collapsed), .contextualChat(.expanded)] {
            let sut = makeSUT(.omnibar(.active))
            sut.beginReturnToNewTabPage()

            sut.transition(to: displayState)

            XCTAssertEqual(sut.restingSurface, .chrome, "\(displayState)")
        }
    }

    func test_beginReturnToNewTabPage_isIgnoredOutsideAnOmnibarSession() {
        for displayState: UnifiedToggleInputDisplayState in [.hidden, .aiTab(.collapsed), .aiTab(.expanded),
                                                             .contextualChat(.collapsed), .contextualChat(.expanded)] {
            let sut = makeSUT(displayState)

            sut.beginReturnToNewTabPage()

            XCTAssertEqual(sut.restingSurface, .chrome, "\(displayState)")
        }
    }

    func test_parkOnNewTabPage_acceptsAFinishedReturn() {
        let sut = makeSUT(.omnibar(.active))
        sut.beginReturnToNewTabPage()
        sut.transition(to: .hidden)

        XCTAssertTrue(sut.parkOnNewTabPage())
        XCTAssertEqual(sut.restingSurface, .newTabPage)
    }

    func test_computeRenderState_restingSurfaceAppliesRestingShape() {
        for surface in [UTIRestingSurface.newTabPage, .returningToNewTabPage] {
            let sut = makeSUT(surface == .newTabPage ? .hidden : .omnibar(.inactive))
            if surface == .newTabPage {
                sut.parkOnNewTabPage()
            } else {
                sut.beginReturnToNewTabPage()
            }

            let renderState = makeRenderState(sut, cardPosition: .bottom)

            XCTAssertTrue(renderState.isInputVisible, "\(surface)")
            XCTAssertFalse(renderState.isContentVisible, "\(surface)")
            XCTAssertEqual(renderState.cardLayout, .expanded(showsToggle: true, showsToolbar: true), "\(surface)")
            XCTAssertEqual(renderState.cardPosition, .top, "\(surface)")
            XCTAssertFalse(renderState.inactiveAppearance, "\(surface)")
            XCTAssertTrue(renderState.isInlineDismissHidden, "\(surface)")
        }
    }

    func test_computeRenderState_restingSurfaceShowsTheToolbarOnlyInDuckAIModeWithTheToggleOn() {
        let sut = makeSUT(.hidden)
        sut.parkOnNewTabPage()

        XCTAssertEqual(makeRenderState(sut, cardPosition: .top, inputMode: .search).cardLayout,
                       .expanded(showsToggle: true, showsToolbar: false))
        XCTAssertEqual(makeRenderState(sut, cardPosition: .top, inputMode: .aiChat, isToggleEnabled: false).cardLayout,
                       .expanded(showsToggle: false, showsToolbar: false))
    }

    func test_computeRenderState_hiddenInTheChromeKeepsCollapsedShape() {
        let renderState = makeRenderState(makeSUT(.hidden), cardPosition: .top)

        XCTAssertFalse(renderState.isInputVisible)
        XCTAssertEqual(renderState.cardLayout, .collapsed)
    }

    func test_omnibarCard_leavesBackToHostTopBar_onlyWhenTheTopBarHasIt() {
        for isBackInHostTopBar in [false, true] {
            let sut = makeSUT(.omnibar(.active))

            let renderState = makeRenderState(sut, cardPosition: .bottom, isBackInHostTopBar: isBackInHostTopBar)

            XCTAssertEqual(renderState.isInlineDismissHidden, isBackInHostTopBar)
        }
    }

    private func makeRenderState(_ sut: UTIStateMachine,
                                 cardPosition: UnifiedToggleInputCardPosition,
                                 inputMode: TextEntryMode = .aiChat,
                                 isToggleEnabled: Bool = true,
                                 isBackInHostTopBar: Bool = false) -> UTIRenderState {
        sut.computeRenderState(inputMode: inputMode,
                               textState: .empty,
                               cardPosition: cardPosition,
                               isInputVisibleForKeyboard: false,
                               isContentOverlaySuppressed: false,
                               isToggleEnabled: isToggleEnabled,
                               floatingReturnKeyState: .empty,
                               isBackInHostTopBar: isBackInHostTopBar)
    }
}
