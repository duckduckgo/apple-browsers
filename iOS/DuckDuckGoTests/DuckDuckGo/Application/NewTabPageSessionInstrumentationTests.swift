//
//  NewTabPageSessionInstrumentationTests.swift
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

import Foundation
import Testing
import UIKit
@_spi(Testing) import WideEvent
@testable import DuckDuckGo

@Suite("New Tab Page Session Instrumentation")
struct NewTabPageSessionInstrumentationTests {

    private final class MockClock {
        var now: Date
        init(_ start: Date = Date(timeIntervalSince1970: 1_700_000_000)) { self.now = start }
        func advance(by seconds: TimeInterval) { now = now.addingTimeInterval(seconds) }
    }

    private func makeSUT(isEnabled: Bool = true) -> (DefaultNewTabPageSessionInstrumentation, WideEventMock, MockClock) {
        let wideEvent = WideEventMock()
        let clock = MockClock()
        let sut = DefaultNewTabPageSessionInstrumentation(
            wideEvent: wideEvent,
            dateProvider: { clock.now },
            isEnabled: { isEnabled }
        )
        return (sut, wideEvent, clock)
    }

    @available(iOS 16, *)
    @Test("Remote sample rate is read, and bad values fall back to the full rate", .timeLimit(.minutes(1)))
    func sampleRateResolution() {
        #expect(NewTabPageSessionSampleRate.resolve(from: #"{"sampleRate": 0.3}"#) == 0.3)
        #expect(NewTabPageSessionSampleRate.resolve(from: #"{"sampleRate": 1}"#) == 1.0)

        // Anything unusable means full rate, so a bad remote value cannot silently discard data.
        #expect(NewTabPageSessionSampleRate.resolve(from: nil) == 1.0)
        #expect(NewTabPageSessionSampleRate.resolve(from: "") == 1.0)
        #expect(NewTabPageSessionSampleRate.resolve(from: "not json") == 1.0)
        #expect(NewTabPageSessionSampleRate.resolve(from: #"{"other": 0.3}"#) == 1.0)
        #expect(NewTabPageSessionSampleRate.resolve(from: #"{"sampleRate": 0}"#) == 1.0)
        #expect(NewTabPageSessionSampleRate.resolve(from: #"{"sampleRate": 1.5}"#) == 1.0)
        #expect(NewTabPageSessionSampleRate.resolve(from: #"{"sampleRate": -0.2}"#) == 1.0)
    }

    @available(iOS 16, *)
    @Test("Sample rate reaches the started visit", .timeLimit(.minutes(1)))
    func sampleRateIsAppliedToVisit() {
        let wideEvent = WideEventMock()
        let sut = DefaultNewTabPageSessionInstrumentation(wideEvent: wideEvent, sampleRate: { 0.25 })

        sut.visitStarted(trigger: .appOpen, launchKeyboardMode: .down, toggleEnabled: true)

        let visit = wideEvent.started.last as? NewTabPageSessionWideEventData
        #expect(visit?.globalData.sampleRate == 0.25)
    }

    @available(iOS 16, *)
    @Test("Redesign flag is read at visit start and reaches the started visit", .timeLimit(.minutes(1)))
    func redesignEnabledIsAppliedToVisit() {
        for expected in [true, false] {
            let wideEvent = WideEventMock()
            let sut = DefaultNewTabPageSessionInstrumentation(wideEvent: wideEvent, redesignEnabled: { expected })

            sut.visitStarted(trigger: .appOpen, launchKeyboardMode: .down, toggleEnabled: true)

            let visit = wideEvent.started.last as? NewTabPageSessionWideEventData
            #expect(visit?.redesignEnabled == expected)
        }
    }

    @available(iOS 16, *)
    @Test("Nothing is recorded while the feature flag is off", .timeLimit(.minutes(1)))
    func disabledByFeatureFlagRecordsNothing() {
        let (sut, wideEvent, _) = makeSUT(isEnabled: false)

        sut.visitStarted(trigger: .appOpen, launchKeyboardMode: .down, toggleEnabled: true)
        sut.tapInputBar()
        sut.hitSubmit()
        sut.visitEnded(terminalAction: .loadSerp)
        sut.visitBackgrounded()

        #expect(wideEvent.started.isEmpty)
        #expect(wideEvent.updates.isEmpty)
        #expect(wideEvent.completions.isEmpty)
        #expect(wideEvent.discarded.isEmpty)
    }

    /// The instrumentation keeps the live visit in memory and never calls `updateFlow`, so
    /// the object handed to `startFlow` is the one being mutated.
    private func activeVisit(_ wideEvent: WideEventMock) -> NewTabPageSessionWideEventData? {
        wideEvent.started.compactMap { $0 as? NewTabPageSessionWideEventData }.last
    }

    private func lastCompletion(_ wideEvent: WideEventMock) -> (NewTabPageSessionWideEventData, WideEventStatus)? {
        guard let last = wideEvent.completions.last,
              let data = last.0 as? NewTabPageSessionWideEventData else { return nil }
        return (data, last.1)
    }

    private struct ActionCase {
        let name: String
        let invoke: (NewTabPageSessionInstrumentation) -> Void
        let flag: KeyPath<NewTabPageSessionWideEventData, Bool>
    }

    private func actionCases() -> [ActionCase] {
        [
            ActionCase(name: "tapInputBar", invoke: { $0.tapInputBar() }, flag: \.tapInputBar),
            ActionCase(name: "typeInInput", invoke: { $0.typeInInput() }, flag: \.typeInInput),
            ActionCase(name: "switchToggleToSearch", invoke: { $0.switchToggleToSearch() }, flag: \.switchToggleToSearch),
            ActionCase(name: "switchToggleToAiChat", invoke: { $0.switchToggleToAiChat() }, flag: \.switchToggleToAiChat),
            ActionCase(name: "tapDuckaiButton", invoke: { $0.tapDuckaiButton() }, flag: \.tapDuckaiButton),
            ActionCase(name: "hitSubmit", invoke: { $0.hitSubmit() }, flag: \.hitSubmit),
            ActionCase(name: "chooseSuggestion", invoke: { $0.chooseSuggestion() }, flag: \.chooseSuggestion),
            ActionCase(name: "tapFavorite", invoke: { $0.tapFavorite() }, flag: \.tapFavorite),
            ActionCase(name: "tapFireButton", invoke: { $0.tapFireButton() }, flag: \.tapFireButton),
            ActionCase(name: "tapReturnToLast", invoke: { $0.tapReturnToLast() }, flag: \.tapReturnToLast),
            ActionCase(name: "tapTabViewerEscapeHatch", invoke: { $0.tapTabViewerEscapeHatch() }, flag: \.tapTabViewerEscapeHatch),
            ActionCase(name: "tapTabViewerToolbar", invoke: { $0.tapTabViewerToolbar() }, flag: \.tapTabViewerToolbar),
            ActionCase(name: "tapBookmarksToolbarItem", invoke: { $0.tapBookmarksToolbarItem() }, flag: \.tapBookmarksToolbarItem),
            ActionCase(name: "tapPasswordsToolbarItem", invoke: { $0.tapPasswordsToolbarItem() }, flag: \.tapPasswordsToolbarItem),
            ActionCase(name: "openMenu", invoke: { $0.openMenu() }, flag: \.openMenu),
            ActionCase(name: "menuBookmarks", invoke: { $0.menuBookmarks() }, flag: \.menuBookmarks),
            ActionCase(name: "menuPasswords", invoke: { $0.menuPasswords() }, flag: \.menuPasswords),
            ActionCase(name: "menuChats", invoke: { $0.menuChats() }, flag: \.menuChats),
            ActionCase(name: "menuDownloads", invoke: { $0.menuDownloads() }, flag: \.menuDownloads),
            ActionCase(name: "menuVpn", invoke: { $0.menuVpn() }, flag: \.menuVpn),
            ActionCase(name: "clickMessageCta", invoke: { $0.clickMessageCta() }, flag: \.clickMessageCta),
            ActionCase(name: "clickMessageDismiss", invoke: { $0.clickMessageDismiss() }, flag: \.clickMessageDismiss),
            ActionCase(name: "dismissKeyboard", invoke: { $0.dismissKeyboard() }, flag: \.dismissKeyboard),
            ActionCase(name: "scrollView", invoke: { $0.scrollView() }, flag: \.scrollView),
            ActionCase(name: "utiBackArrow", invoke: { $0.utiBackArrow() }, flag: \.utiBackArrow),
            ActionCase(name: "selectBookmark", invoke: { $0.selectBookmark() }, flag: \.selectBookmark),
            ActionCase(name: "selectPassword", invoke: { $0.selectPassword() }, flag: \.selectPassword),
            ActionCase(name: "selectDownload", invoke: { $0.selectDownload() }, flag: \.selectDownload),
            ActionCase(name: "emailCopied", invoke: { $0.emailCopied() }, flag: \.emailCopied),
            ActionCase(name: "vpnOn", invoke: { $0.vpnOn() }, flag: \.vpnOn),
            ActionCase(name: "vpnOff", invoke: { $0.vpnOff() }, flag: \.vpnOff),
        ]
    }

    // MARK: - No active visit

    @available(iOS 16, *)
    @Test("When no active visit then every action is a no-op", .timeLimit(.minutes(1)))
    func actionsWithoutActiveVisitAreNoops() {
        let (sut, wideEvent, _) = makeSUT()

        sut.keyboardRaisedOnArrival()
        for action in actionCases() {
            action.invoke(sut)
        }

        #expect(wideEvent.started.isEmpty)
        #expect(wideEvent.updates.isEmpty)
        #expect(wideEvent.completions.isEmpty)
        #expect(wideEvent.discarded.isEmpty)
    }

    @available(iOS 16, *)
    @Test("When no active visit then visitEnded is a no-op", .timeLimit(.minutes(1)))
    func visitEndedWithoutActiveVisitIsNoop() {
        let (sut, wideEvent, _) = makeSUT()
        sut.visitEnded(terminalAction: .loadSerp)
        #expect(wideEvent.completions.isEmpty)
        #expect(wideEvent.started.isEmpty)
    }

    @available(iOS 16, *)
    @Test("When no active visit then visitBackgrounded is a no-op", .timeLimit(.minutes(1)))
    func visitBackgroundedWithoutActiveVisitIsNoop() {
        let (sut, wideEvent, _) = makeSUT()
        sut.visitBackgrounded()
        #expect(wideEvent.completions.isEmpty)
        #expect(wideEvent.started.isEmpty)
    }

    // MARK: - visitStarted

    @available(iOS 16, *)
    @Test("visitStarted starts one flow carrying trigger, keyboard mode and toggle state", .timeLimit(.minutes(1)))
    func visitStartedStartsFlowWithContext() {
        let (sut, wideEvent, clock) = makeSUT()
        sut.visitStarted(trigger: .newTabOpened, launchKeyboardMode: .up, toggleEnabled: true)

        #expect(wideEvent.started.count == 1)
        let started = activeVisit(wideEvent)
        #expect(started?.trigger == .newTabOpened)
        #expect(started?.launchKeyboardMode == .up)
        #expect(started?.toggleEnabled == true)
        #expect(started?.sessionInterval.start == clock.now)
        #expect(started?.lastActionAt == clock.now)
        #expect(started?.actionCount == 0)
        #expect(started?.terminalAction == nil)
        #expect(wideEvent.completions.isEmpty)
    }

    @available(iOS 16, *)
    @Test("visitStarted with app_open and keyboard down carries those values", .timeLimit(.minutes(1)))
    func visitStartedAppOpenKeyboardDown() {
        let (sut, wideEvent, _) = makeSUT()
        sut.visitStarted(trigger: .appOpen, launchKeyboardMode: .down, toggleEnabled: false)

        let started = activeVisit(wideEvent)
        #expect(started?.trigger == .appOpen)
        #expect(started?.launchKeyboardMode == .down)
        #expect(started?.toggleEnabled == false)
    }

    // MARK: - Actions

    @available(iOS 16, *)
    @Test("Each action sets its own flag and counts once", .timeLimit(.minutes(1)))
    func eachActionSetsItsOwnFlag() {
        for action in actionCases() {
            let (sut, wideEvent, _) = makeSUT()
            sut.visitStarted(trigger: .appOpen, launchKeyboardMode: .down, toggleEnabled: false)

            action.invoke(sut)

            guard let visit = activeVisit(wideEvent) else {
                Issue.record("Expected an active visit for \(action.name)")
                continue
            }
            if !visit[keyPath: action.flag] {
                Issue.record("\(action.name) did not set its flag")
            }
            #expect(visit.actionCount == 1)
        }
    }

    @available(iOS 16, *)
    @Test("An action marks first interaction and refreshes lastActionAt", .timeLimit(.minutes(1)))
    func actionMarksFirstInteraction() {
        let (sut, wideEvent, clock) = makeSUT()
        sut.visitStarted(trigger: .appOpen, launchKeyboardMode: .down, toggleEnabled: false)

        clock.advance(by: 1.5)
        sut.tapInputBar()

        let visit = activeVisit(wideEvent)
        #expect(visit?.firstInteractionInterval.end == clock.now)
        #expect(visit?.lastActionAt == clock.now)
    }

    @available(iOS 16, *)
    @Test("First interaction is marked only once across several actions", .timeLimit(.minutes(1)))
    func firstInteractionMarkedOnlyOnce() {
        let (sut, wideEvent, clock) = makeSUT()
        sut.visitStarted(trigger: .appOpen, launchKeyboardMode: .down, toggleEnabled: false)

        clock.advance(by: 0.5)
        let firstStamp = clock.now
        sut.tapInputBar()

        clock.advance(by: 2)
        sut.typeInInput()

        let visit = activeVisit(wideEvent)
        #expect(visit?.firstInteractionInterval.end == firstStamp)
        #expect(visit?.lastActionAt == clock.now)
        #expect(visit?.actionCount == 2)
    }

    @available(iOS 16, *)
    @Test("Actions do not write to storage", .timeLimit(.minutes(1)))
    func actionsDoNotWriteToStorage() {
        let (sut, wideEvent, clock) = makeSUT()
        sut.visitStarted(trigger: .appOpen, launchKeyboardMode: .down, toggleEnabled: false)

        clock.advance(by: 1)
        sut.scrollView()
        clock.advance(by: 1)
        sut.scrollView()

        #expect(wideEvent.updates.isEmpty)
        #expect(wideEvent.started.count == 1)
    }

    // MARK: - Keyboard raised on arrival

    @available(iOS 16, *)
    @Test("Arrival focus reports keyboard up without an interaction or resetting the timeout", .timeLimit(.minutes(1)))
    func whenKeyboardRaisedOnArrivalThenVisitReportsKeyboardUp() {
        let (sut, wideEvent, clock) = makeSUT()
        sut.visitStarted(trigger: .appOpen, launchKeyboardMode: .down, toggleEnabled: false)

        clock.advance(by: NewTabPageSessionWideEventData.noActionTimeout - 5)
        sut.keyboardRaisedOnArrival()
        clock.advance(by: 6)
        sut.visitBackgrounded()

        let visit = lastCompletion(wideEvent)?.0
        #expect(visit?.launchKeyboardMode == .up)
        #expect(visit?.actionCount == 0)
        #expect(visit?.firstInteractionInterval.end == nil)
        #expect(visit?.terminalAction == .noActionTimeout)
        #expect(wideEvent.updates.isEmpty)
    }

    @available(iOS 16, *)
    @Test("When the user acted first then a raised keyboard leaves the starting mode", .timeLimit(.minutes(1)))
    func whenUserActedFirstThenRaisedKeyboardLeavesStartingMode() {
        let (sut, wideEvent, clock) = makeSUT()
        sut.visitStarted(trigger: .appOpen, launchKeyboardMode: .down, toggleEnabled: false)

        clock.advance(by: 0.1)
        sut.scrollView()
        sut.keyboardRaisedOnArrival()
        sut.visitBackgrounded()

        #expect(lastCompletion(wideEvent)?.0.launchKeyboardMode == .down)
    }

    @available(iOS 16, *)
    @Test("When the visit already timed out then a raised keyboard still records up", .timeLimit(.minutes(1)))
    func whenVisitTimedOutThenRaisedKeyboardStillRecordsUp() {
        let (sut, wideEvent, clock) = makeSUT()
        sut.visitStarted(trigger: .appOpen, launchKeyboardMode: .down, toggleEnabled: false)

        clock.advance(by: NewTabPageSessionWideEventData.noActionTimeout)
        sut.keyboardRaisedOnArrival()
        sut.visitBackgrounded()

        let visit = lastCompletion(wideEvent)?.0
        #expect(visit?.launchKeyboardMode == .up)
        #expect(visit?.terminalAction == .noActionTimeout)
    }

    // MARK: - Terminals

    @available(iOS 16, *)
    @Test("visitEnded with a loading action completes as SUCCESS and records the terminal", .timeLimit(.minutes(1)))
    func visitEndedCompletesAsSuccess() {
        let (sut, wideEvent, clock) = makeSUT()
        sut.visitStarted(trigger: .appOpen, launchKeyboardMode: .up, toggleEnabled: false)

        clock.advance(by: 3)
        sut.hitSubmit()
        clock.advance(by: 1)
        sut.visitEnded(terminalAction: .loadSerp)

        guard let completion = lastCompletion(wideEvent) else {
            Issue.record("Expected a completion")
            return
        }
        #expect(completion.0.terminalAction == .loadSerp)
        #expect(completion.0.sessionInterval.end == clock.now)
        #expect(completion.1 == .success(reason: nil))
        #expect(wideEvent.completions.count == 1)
    }

    @available(iOS 16, *)
    @Test("visitEnded marks first interaction when no action preceded it", .timeLimit(.minutes(1)))
    func visitEndedMarksFirstInteractionIfNotSet() {
        let (sut, wideEvent, clock) = makeSUT()
        sut.visitStarted(trigger: .appOpen, launchKeyboardMode: .up, toggleEnabled: false)

        clock.advance(by: 2)
        // Not a tab change, which with no action would be dropped as a pass-through.
        sut.visitEnded(terminalAction: .loadWebsite)

        guard let completion = lastCompletion(wideEvent) else {
            Issue.record("Expected a completion")
            return
        }
        #expect(completion.0.firstInteractionInterval.end == clock.now)
    }

    @available(iOS 16, *)
    @Test("visitEnded preserves an earlier first-interaction timestamp", .timeLimit(.minutes(1)))
    func visitEndedPreservesEarlierFirstInteraction() {
        let (sut, wideEvent, clock) = makeSUT()
        sut.visitStarted(trigger: .appOpen, launchKeyboardMode: .up, toggleEnabled: false)

        clock.advance(by: 0.5)
        let firstStamp = clock.now
        sut.tapFavorite()
        clock.advance(by: 2)
        sut.visitEnded(terminalAction: .loadWebsite)

        guard let completion = lastCompletion(wideEvent) else {
            Issue.record("Expected a completion")
            return
        }
        #expect(completion.0.firstInteractionInterval.end == firstStamp)
    }

    @available(iOS 16, macOS 13, *)
    @Test("An ended visit ignores another page's focus, actions, and terminal", .timeLimit(.minutes(1)),
          arguments: [NewTabPageSessionWideEventData.TerminalAction.loadDuckai, .selectOtherTab, .swipeToOtherTab, .lastTabLoaded])
    func visitEndedClearsActiveVisit(terminal: NewTabPageSessionWideEventData.TerminalAction) {
        let (sut, wideEvent, _) = makeSUT()
        sut.visitStarted(trigger: .appOpen, launchKeyboardMode: .down, toggleEnabled: false)
        sut.tapInputBar()
        sut.visitEnded(terminalAction: terminal)

        sut.keyboardRaisedOnArrival()
        sut.typeInInput()
        sut.visitEnded(terminalAction: .loadSerp)
        sut.visitBackgrounded()

        #expect(wideEvent.started.count == 1)
        #expect(wideEvent.completions.count == 1)
        #expect(lastCompletion(wideEvent)?.0.terminalAction == terminal)
        #expect(lastCompletion(wideEvent)?.0.launchKeyboardMode == .down)
        #expect(lastCompletion(wideEvent)?.0.actionCount == 1)
        #expect(lastCompletion(wideEvent)?.0.typeInInput == false)
    }

    @available(iOS 16, *)
    @Test("visitBackgrounded completes as CANCELLED with app_backgrounded", .timeLimit(.minutes(1)))
    func visitBackgroundedCompletesAsCancelled() {
        let (sut, wideEvent, clock) = makeSUT()
        sut.visitStarted(trigger: .appOpen, launchKeyboardMode: .up, toggleEnabled: false)

        clock.advance(by: 4)
        sut.visitBackgrounded()

        guard let completion = lastCompletion(wideEvent) else {
            Issue.record("Expected a completion")
            return
        }
        #expect(completion.0.terminalAction == .appBackgrounded)
        #expect(completion.0.sessionInterval.end == clock.now)
        #expect(completion.1 == .cancelled)
        #expect(wideEvent.completions.count == 1)
    }

    // MARK: - Inactivity timeout

    @available(iOS 16, *)
    @Test("An action after the inactivity timeout is dropped without ending the visit", .timeLimit(.minutes(1)))
    func inactivityTimeoutDropsActionWithoutEndingVisit() {
        let (sut, wideEvent, clock) = makeSUT()
        sut.visitStarted(trigger: .appOpen, launchKeyboardMode: .up, toggleEnabled: false)

        clock.advance(by: NewTabPageSessionWideEventData.noActionTimeout)
        sut.tapInputBar()

        // The visit is classed as abandoned but is still on screen, so nothing is sent yet.
        #expect(wideEvent.completions.isEmpty)

        sut.visitBackgrounded()

        guard let completion = lastCompletion(wideEvent) else {
            Issue.record("Expected a completion")
            return
        }
        #expect(wideEvent.completions.count == 1)
        #expect(completion.0.terminalAction == .noActionTimeout)
        #expect(completion.1 == .failure)
        // The action that revealed the timeout belongs to no visit.
        #expect(completion.0.tapInputBar == false)
        #expect(completion.0.actionCount == 0)
        #expect(wideEvent.started.count == 1)
    }

    @available(iOS 16, *)
    @Test("A terminal after the inactivity timeout does not resurrect the visit", .timeLimit(.minutes(1)))
    func terminalAfterInactivityTimeoutDoesNotResurrectVisit() {
        let (sut, wideEvent, clock) = makeSUT()
        sut.visitStarted(trigger: .appOpen, launchKeyboardMode: .up, toggleEnabled: false)

        clock.advance(by: 45)
        sut.visitEnded(terminalAction: .loadSerp)

        #expect(wideEvent.completions.count == 1)
        #expect(lastCompletion(wideEvent)?.0.terminalAction == .noActionTimeout)
    }

    @available(iOS 16, *)
    @Test("A timeout fixes the outcome but the real exit fixes the duration", .timeLimit(.minutes(1)))
    func timeoutFixesOutcomeAndRealExitFixesDuration() {
        let (sut, wideEvent, clock) = makeSUT()
        let startStamp = clock.now
        sut.visitStarted(trigger: .appOpen, launchKeyboardMode: .up, toggleEnabled: false)

        clock.advance(by: 5)
        sut.tapInputBar()

        // Well past the inactivity threshold. The visit is now classed as abandoned, but it
        // is still on screen, so nothing is reported yet.
        clock.advance(by: 300)
        #expect(wideEvent.completions.isEmpty)

        // Actions after the timeout are ignored, and do not end the visit either.
        sut.tapFavorite()
        #expect(wideEvent.completions.isEmpty)

        clock.advance(by: 55)
        sut.visitBackgrounded()

        guard let completion = lastCompletion(wideEvent) else {
            Issue.record("Expected a completion")
            return
        }
        #expect(completion.0.terminalAction == .noActionTimeout)
        #expect(completion.0.tapFavorite == false)
        // The full time the surface was on screen, not the 30 seconds to the threshold.
        #expect(completion.0.sessionInterval.end == startStamp.addingTimeInterval(360))
        #expect(completion.0.sessionInterval.durationMilliseconds == 360_000)
    }

    @available(iOS 16, *)
    @Test("A visit abandoned without any action still reports its duration", .timeLimit(.minutes(1)))
    func abandonedVisitReportsDuration() {
        let (sut, wideEvent, clock) = makeSUT()
        let startStamp = clock.now
        sut.visitStarted(trigger: .appOpen, launchKeyboardMode: .up, toggleEnabled: false)

        clock.advance(by: 90)
        sut.visitBackgrounded()

        guard let completion = lastCompletion(wideEvent) else {
            Issue.record("Expected a completion")
            return
        }
        #expect(completion.0.terminalAction == .noActionTimeout)
        #expect(completion.0.sessionInterval.end == startStamp.addingTimeInterval(90))
        #expect(completion.0.sessionInterval.durationMilliseconds == 90_000)
    }

    @available(iOS 16, *)
    @Test("Repeated actions keep refreshing lastActionAt so no inactivity timeout fires", .timeLimit(.minutes(1)))
    func repeatedActionsKeepVisitAlive() {
        let (sut, wideEvent, clock) = makeSUT()
        sut.visitStarted(trigger: .appOpen, launchKeyboardMode: .up, toggleEnabled: false)

        // 5 x 20s stays under the 30s inactivity gap and under the 120s cap.
        for _ in 1...5 {
            clock.advance(by: 20)
            sut.typeInInput()
        }

        #expect(wideEvent.completions.isEmpty)
        let visit = activeVisit(wideEvent)
        // An uninterrupted run of the same action is one step.
        #expect(visit?.actionCount == 1)
        #expect(visit?.lastActionAt == clock.now)
        #expect(visit?.typeInInput == true)
    }

    @available(iOS 16, *)
    @Test("Returning to an earlier action after another one counts as a new step", .timeLimit(.minutes(1)))
    func returningToAnActionCountsAgain() {
        let (sut, wideEvent, _) = makeSUT()
        sut.visitStarted(trigger: .appOpen, launchKeyboardMode: .up, toggleEnabled: false)

        sut.tapInputBar()
        sut.typeInInput()
        sut.typeInInput()
        sut.typeInInput()
        sut.tapDuckaiButton()
        sut.typeInInput()
        sut.typeInInput()

        #expect(activeVisit(wideEvent)?.actionCount == 4)
    }

    @available(iOS 16, *)
    @Test("Time on a screen the app opened is not counted as inactivity", .timeLimit(.minutes(1)))
    func timeOnAnotherScreenDoesNotTimeOut() {
        let (sut, wideEvent, clock) = makeSUT()
        sut.visitStarted(trigger: .appOpen, launchKeyboardMode: .down, toggleEnabled: true)

        sut.openMenu()
        sut.noteUserLeftForAnotherScreen()

        // Longer than the inactivity timeout, spent reading the screen rather than doing nothing.
        clock.advance(by: 90)
        // Picking a login happens on the Passwords screen, so the user has not returned yet.
        sut.selectPassword()

        #expect(wideEvent.completions.isEmpty)
        #expect(activeVisit(wideEvent)?.selectPassword == true)

        sut.noteUserReturnedFromAnotherScreen()
        sut.visitEnded(terminalAction: .loadWebsite)
        #expect(lastCompletion(wideEvent)?.0.terminalAction == .loadWebsite)
        #expect(lastCompletion(wideEvent)?.1 == .success)
    }

    @available(iOS 16, *)
    @Test("Only the departure is forgiven, so going quiet afterwards still times out", .timeLimit(.minutes(1)))
    func inactivityAfterReturningStillTimesOut() {
        let (sut, wideEvent, clock) = makeSUT()
        sut.visitStarted(trigger: .appOpen, launchKeyboardMode: .down, toggleEnabled: true)

        sut.openMenu()
        sut.noteUserLeftForAnotherScreen()
        clock.advance(by: 90)
        sut.selectPassword()
        sut.noteUserReturnedFromAnotherScreen()

        clock.advance(by: 45)
        sut.visitBackgrounded()

        #expect(lastCompletion(wideEvent)?.0.terminalAction == .noActionTimeout)
    }

    @available(iOS 16, *)
    @Test("Acting on the other screen does not end the excluded time", .timeLimit(.minutes(1)))
    func actingOnAnotherScreenKeepsTimeExcluded() {
        let (sut, wideEvent, clock) = makeSUT()
        sut.visitStarted(trigger: .appOpen, launchKeyboardMode: .down, toggleEnabled: true)

        sut.openMenu()
        sut.noteUserLeftForAnotherScreen()

        // Picking a login, then reading the details screen for longer than the inactivity
        // timeout before coming back.
        clock.advance(by: 10)
        sut.selectPassword()
        clock.advance(by: 90)
        sut.noteUserReturnedFromAnotherScreen()

        clock.advance(by: 5)
        sut.visitEnded(terminalAction: .loadWebsite)

        #expect(lastCompletion(wideEvent)?.0.terminalAction == .loadWebsite)
    }

    @available(iOS 16, *)
    @Test("Repeated taps each count, so an unresponsive control is visible in the total", .timeLimit(.minutes(1)))
    func repeatedTapsEachCount() {
        let (sut, wideEvent, _) = makeSUT()
        sut.visitStarted(trigger: .appOpen, launchKeyboardMode: .down, toggleEnabled: false)

        sut.tapFavorite()
        sut.tapFavorite()
        sut.tapFavorite()

        #expect(activeVisit(wideEvent)?.actionCount == 3)
    }

    // MARK: - Max duration

    @available(iOS 16, *)
    @Test("A visit active past the max duration completes as max_duration_exceeded", .timeLimit(.minutes(1)))
    func activeVisitPastMaxDurationCompletes() {
        let (sut, wideEvent, clock) = makeSUT()
        let startStamp = clock.now
        sut.visitStarted(trigger: .appOpen, launchKeyboardMode: .up, toggleEnabled: false)

        // Active every 10s: the inactivity gap never elapses, so only the cap can fire.
        for _ in 1...13 {
            clock.advance(by: 10)
            sut.scrollView()
        }

        // The cap elapses on the 12th tick, but locking the terminal does not end the visit.
        #expect(wideEvent.completions.isEmpty)

        sut.visitBackgrounded()

        guard let completion = lastCompletion(wideEvent) else {
            Issue.record("Expected a completion")
            return
        }
        #expect(wideEvent.completions.count == 1)
        #expect(completion.0.terminalAction == .maxDurationExceeded)
        #expect(completion.1 == .failure)
        #expect(completion.0.actionCount == 1)
        #expect(completion.0.sessionInterval.end == startStamp.addingTimeInterval(130))
    }

    @available(iOS 16, *)
    @Test("Inactivity is checked before the max duration when both are exceeded", .timeLimit(.minutes(1)))
    func inactivityWinsOverMaxDuration() {
        let (sut, wideEvent, clock) = makeSUT()
        sut.visitStarted(trigger: .appOpen, launchKeyboardMode: .up, toggleEnabled: false)

        clock.advance(by: 300)
        sut.scrollView()
        sut.visitBackgrounded()

        #expect(wideEvent.completions.count == 1)
        #expect(lastCompletion(wideEvent)?.0.terminalAction == .noActionTimeout)
    }

    // MARK: - Orphans and superseded visits

    @available(iOS 16, *)
    @Test("visitStarted completes a stored orphan as UNKNOWN with app_terminated", .timeLimit(.minutes(1)))
    func visitStartedCompletesOrphanAsAppTerminated() {
        let (sut, wideEvent, _) = makeSUT()
        let orphan = NewTabPageSessionWideEventData(trigger: .newTabOpened,
                                                   launchKeyboardMode: .down,
                                                   toggleEnabled: false)
        wideEvent.startFlow(orphan)

        sut.visitStarted(trigger: .appOpen, launchKeyboardMode: .up, toggleEnabled: true)

        guard let orphanCompletion = wideEvent.completions.first(where: {
            ($0.0 as? NewTabPageSessionWideEventData)?.globalData.id == orphan.globalData.id
        }) else {
            Issue.record("Expected the orphan to be completed")
            return
        }
        #expect(orphanCompletion.1 == .unknown(reason: NewTabPageSessionWideEventData.TerminalAction.appTerminated.rawValue))
        #expect(orphan.terminalAction == .appTerminated)
        #expect(wideEvent.completions.count == 1)
        // The new visit is started after the sweep, and is not itself swept.
        #expect(wideEvent.started.count == 2)
        #expect(activeVisit(wideEvent)?.terminalAction == nil)
    }

    @available(iOS 16, *)
    @Test("visitStarted without orphans produces no completions", .timeLimit(.minutes(1)))
    func visitStartedWithoutOrphansProducesNoCompletions() {
        let (sut, wideEvent, _) = makeSUT()
        sut.visitStarted(trigger: .appOpen, launchKeyboardMode: .up, toggleEnabled: false)
        #expect(wideEvent.completions.isEmpty)
        #expect(wideEvent.discarded.isEmpty)
    }

    @available(iOS 16, *)
    @Test("A tab change with no action is dropped as a pass-through",
          arguments: [NewTabPageSessionWideEventData.TerminalAction.selectOtherTab, .swipeToOtherTab])
    func tabChangeWithoutActionIsDiscarded(terminalAction: NewTabPageSessionWideEventData.TerminalAction) {
        let (sut, wideEvent, clock) = makeSUT()
        sut.visitStarted(trigger: .appOpen, launchKeyboardMode: .down, toggleEnabled: true)

        clock.advance(by: 1)
        sut.visitEnded(terminalAction: terminalAction)

        #expect(wideEvent.completions.isEmpty)
        #expect(wideEvent.discarded.count == 1)
    }

    @available(iOS 16, *)
    @Test("A tab change after an action is reported", .timeLimit(.minutes(1)))
    func tabChangeAfterActionIsCompleted() {
        let (sut, wideEvent, clock) = makeSUT()
        sut.visitStarted(trigger: .appOpen, launchKeyboardMode: .down, toggleEnabled: true)

        clock.advance(by: 1)
        sut.tapTabViewerToolbar()
        sut.visitEnded(terminalAction: .selectOtherTab)

        #expect(wideEvent.discarded.isEmpty)
        #expect(lastCompletion(wideEvent)?.0.terminalAction == .selectOtherTab)
    }

    @available(iOS 16, *)
    @Test("Closing the page drops the visit, actions and all", .timeLimit(.minutes(1)))
    func visitDiscardedDropsTheVisit() {
        let (sut, wideEvent, clock) = makeSUT()
        sut.visitStarted(trigger: .appOpen, launchKeyboardMode: .down, toggleEnabled: true)

        clock.advance(by: 1)
        sut.tapTabViewerToolbar()
        sut.visitDiscarded()

        #expect(wideEvent.completions.isEmpty)
        #expect(wideEvent.discarded.count == 1)

        // Nothing is left behind for a later terminal to complete.
        sut.visitBackgrounded()
        #expect(wideEvent.completions.isEmpty)
    }

    @available(iOS 16, *)
    @Test("An already abandoned visit reports its timeout even if its page is closed", .timeLimit(.minutes(1)))
    func visitDiscardedAfterTimeoutStillReports() {
        let (sut, wideEvent, clock) = makeSUT()
        sut.visitStarted(trigger: .appOpen, launchKeyboardMode: .down, toggleEnabled: true)

        clock.advance(by: 31)
        sut.visitDiscarded()

        #expect(wideEvent.discarded.isEmpty)
        #expect(lastCompletion(wideEvent)?.0.terminalAction == .noActionTimeout)
    }

    @available(iOS 16, *)
    @Test("An inactive visit still reports its timeout rather than being dropped", .timeLimit(.minutes(1)))
    func timedOutVisitWithoutActionIsNotDiscarded() {
        let (sut, wideEvent, clock) = makeSUT()
        sut.visitStarted(trigger: .appOpen, launchKeyboardMode: .down, toggleEnabled: true)

        // The no-action failure the success rate exists to capture, so the pass-through rule
        // must not swallow it even though the tab changed afterwards.
        clock.advance(by: 31)
        sut.visitEnded(terminalAction: .swipeToOtherTab)

        #expect(wideEvent.discarded.isEmpty)
        #expect(lastCompletion(wideEvent)?.0.terminalAction == .noActionTimeout)
    }

    @available(iOS 16, *)
    @Test("A superseded visit is discarded rather than completed", .timeLimit(.minutes(1)))
    func supersededVisitIsDiscarded() {
        let (sut, wideEvent, clock) = makeSUT()
        sut.visitStarted(trigger: .appOpen, launchKeyboardMode: .up, toggleEnabled: false)
        guard let firstVisit = activeVisit(wideEvent) else {
            Issue.record("Expected an active visit")
            return
        }

        clock.advance(by: 1)
        sut.visitStarted(trigger: .newTabOpened, launchKeyboardMode: .down, toggleEnabled: true)

        #expect(wideEvent.completions.isEmpty)
        #expect(wideEvent.discarded.count == 1)
        #expect((wideEvent.discarded.first as? NewTabPageSessionWideEventData)?.globalData.id == firstVisit.globalData.id)
        #expect(wideEvent.started.count == 2)
        #expect(activeVisit(wideEvent)?.trigger == .newTabOpened)
    }

    @available(iOS 16, *)
    @Test("Burning drops the visit it interrupted and opens an after-fire one", .timeLimit(.minutes(1)))
    func burnDiscardsInterruptedVisitAndOpensAfterFireVisit() {
        let (sut, wideEvent, clock) = makeSUT()
        sut.visitStarted(trigger: .appOpen, launchKeyboardMode: .down, toggleEnabled: true)
        guard let interruptedVisit = activeVisit(wideEvent) else {
            Issue.record("Expected an active visit")
            return
        }

        // A visit replaced while still active has no terminal to report, and counting it either
        // way would skew the success rate, so it is dropped.
        clock.advance(by: 3)
        sut.visitStarted(trigger: .newTabOpenedAfterFire, launchKeyboardMode: .down, toggleEnabled: true)

        #expect(wideEvent.completions.isEmpty)
        #expect(wideEvent.discarded.count == 1)
        #expect((wideEvent.discarded.first as? NewTabPageSessionWideEventData)?.globalData.id == interruptedVisit.globalData.id)
        #expect(activeVisit(wideEvent)?.trigger == .newTabOpenedAfterFire)

        clock.advance(by: 2)
        sut.visitBackgrounded()

        let completion = lastCompletion(wideEvent)
        #expect(completion?.0.trigger == .newTabOpenedAfterFire)
        #expect(completion?.0.terminalAction == .appBackgrounded)
    }

    @available(iOS 16, *)
    @Test("A burn reported before the after-fire visit keeps the interrupted visit", .timeLimit(.minutes(1)))
    func burnReportedBeforeReattachCompletesInterruptedVisit() {
        let (sut, wideEvent, clock) = makeSUT()
        sut.visitStarted(trigger: .appOpen, launchKeyboardMode: .down, toggleEnabled: true)
        sut.tapFireButton()

        // Ordering the real wiring depends on: the burn ends the visit, and only then does
        // clearing land on a fresh New Tab Page.
        clock.advance(by: 4)
        sut.visitEnded(terminalAction: .deleteData)
        sut.visitStarted(trigger: .newTabOpenedAfterFire, launchKeyboardMode: .down, toggleEnabled: true)

        #expect(wideEvent.discarded.isEmpty)
        guard let completion = lastCompletion(wideEvent) else {
            Issue.record("Expected the interrupted visit to be reported")
            return
        }
        #expect(completion.0.trigger == .appOpen)
        #expect(completion.0.terminalAction == .deleteData)
        #expect(completion.1 == .success)
        #expect(completion.0.tapFireButton)
        #expect(completion.0.sessionInterval.durationMilliseconds == 4_000)
        #expect(activeVisit(wideEvent)?.trigger == .newTabOpenedAfterFire)
    }

    @available(iOS 16, *)
    @Test("A stale visit is completed as a timeout at the next visitStarted, not discarded", .timeLimit(.minutes(1)))
    func staleVisitIsCompletedAtNextVisitStarted() {
        let (sut, wideEvent, clock) = makeSUT()
        sut.visitStarted(trigger: .appOpen, launchKeyboardMode: .up, toggleEnabled: false)

        clock.advance(by: 60)
        sut.visitStarted(trigger: .newTabOpened, launchKeyboardMode: .down, toggleEnabled: false)

        #expect(wideEvent.discarded.isEmpty)
        #expect(wideEvent.completions.count == 1)
        #expect(lastCompletion(wideEvent)?.0.terminalAction == .noActionTimeout)
        // Replacing the visit is what removed it from the screen, so that is its end.
        #expect(lastCompletion(wideEvent)?.0.sessionInterval.durationMilliseconds == 60_000)
        #expect(wideEvent.started.count == 2)
    }
    // MARK: - Visible presentation

    @MainActor
    @available(iOS 16, macOS 13, *)
    @Test("Time behind App Lock is excluded from the visible visit", .timeLimit(.minutes(1)))
    func visitWaitsForVisiblePage() async {
        let (instrumentation, wideEvent, clock) = makeSUT()
        var visible = false
        let notifications = NotificationCenter()
        let coordinator = NewTabPagePresentationCoordinator(notificationCenter: notifications, isVisible: { visible })
        let page = NSObject()
        var callbacks: [String] = []
        coordinator.schedule(for: page, visit: {
            callbacks.append("visit")
            instrumentation.visitStarted(trigger: .appOpen, launchKeyboardMode: .down, toggleEnabled: true)
        }, shown: {
            callbacks.append("shown")
        }, focus: {
            callbacks.append("focus")
            instrumentation.keyboardRaisedOnArrival()
            coordinator.recordIfVisible()
        })

        clock.advance(by: 60)
        notifications.post(name: UIApplication.didBecomeActiveNotification, object: nil)
        await withCheckedContinuation { continuation in
            DispatchQueue.main.async { continuation.resume() }
        }
        #expect(wideEvent.started.isEmpty)
        #expect(callbacks.isEmpty)
        #expect(!coordinator.hasPresentedPage)

        visible = true
        notifications.post(name: UIWindow.didBecomeKeyNotification, object: nil)
        // App Lock makes its window key before hiding the browser in the same main-loop turn.
        visible = false
        await withCheckedContinuation { continuation in
            DispatchQueue.main.async { continuation.resume() }
        }
        #expect(wideEvent.started.isEmpty)
        #expect(callbacks.isEmpty)

        visible = true
        notifications.post(name: UIWindow.didBecomeHiddenNotification, object: nil)
        await withCheckedContinuation { continuation in
            DispatchQueue.main.async { continuation.resume() }
        }
        #expect(wideEvent.started.count == 1)
        #expect(activeVisit(wideEvent)?.launchKeyboardMode == .up)
        #expect(coordinator.hasPresentedPage)
        notifications.post(name: UIApplication.didBecomeActiveNotification, object: nil)
        notifications.post(name: UIWindow.didBecomeKeyNotification, object: nil)
        await withCheckedContinuation { continuation in
            DispatchQueue.main.async { continuation.resume() }
        }
        #expect(wideEvent.started.count == 1)
        #expect(callbacks == ["visit", "shown", "focus"])
        coordinator.schedule(for: page, shown: { callbacks.append("visible") })
        #expect(callbacks.last == "visible")

        clock.advance(by: 2)
        instrumentation.visitBackgrounded()
        #expect(lastCompletion(wideEvent)?.0.terminalAction == .appBackgrounded)
        #expect(lastCompletion(wideEvent)?.0.sessionInterval.durationMilliseconds == 2_000)
    }

    @MainActor
    @available(iOS 16, macOS 13, *)
    @Test("Replacing a hidden page drops its visit, presentation, and focus", .timeLimit(.minutes(1)))
    func replacementDropsOldPageCallbacks() {
        let (instrumentation, wideEvent, _) = makeSUT()
        var visible = false
        var oldPageShown = false
        var oldPageFocused = false
        let coordinator = NewTabPagePresentationCoordinator(notificationCenter: NotificationCenter(), isVisible: { visible })
        let oldPage = NSObject()
        let newPage = NSObject()
        coordinator.schedule(for: oldPage, visit: {
            instrumentation.visitStarted(trigger: .appOpen, launchKeyboardMode: .down, toggleEnabled: true)
        }, shown: { oldPageShown = true }, focus: { oldPageFocused = true })
        coordinator.schedule(for: newPage, visit: {
            instrumentation.visitStarted(trigger: .newTabOpened, launchKeyboardMode: .down, toggleEnabled: true)
        })

        visible = true
        coordinator.recordIfVisible()
        #expect(wideEvent.started.count == 1)
        #expect(activeVisit(wideEvent)?.trigger == .newTabOpened)
        #expect(!oldPageShown)
        #expect(!oldPageFocused)
    }

    @MainActor
    @available(iOS 16, macOS 13, *)
    @Test("Cancelled unlock retains the unseen card but starts only the next return's visit", .timeLimit(.minutes(1)))
    func backgroundPreservesOnlyUnseenPresentation() {
        let (instrumentation, wideEvent, clock) = makeSUT()
        var visible = false
        var shownCount = 0
        var oldRequestFocused = false
        let coordinator = NewTabPagePresentationCoordinator(notificationCenter: NotificationCenter(), isVisible: { visible })
        let page = NSObject()
        coordinator.schedule(for: page, visit: {
            instrumentation.visitStarted(trigger: .newTabOpened, launchKeyboardMode: .down, toggleEnabled: true)
        }, shown: { shownCount += 1 }, focus: { oldRequestFocused = true })
        coordinator.backgrounded()
        instrumentation.visitBackgrounded()
        clock.advance(by: 60)
        #expect(wideEvent.started.isEmpty)
        #expect(wideEvent.completions.isEmpty)
        #expect(!coordinator.hasPresentedPage)

        coordinator.schedule(for: page, visit: {
            instrumentation.visitStarted(trigger: .appOpen, launchKeyboardMode: .down, toggleEnabled: true)
        })
        visible = true
        coordinator.recordIfVisible()
        #expect(wideEvent.started.count == 1)
        #expect(activeVisit(wideEvent)?.trigger == .appOpen)
        #expect(shownCount == 1)
        #expect(!oldRequestFocused)
    }

    @MainActor
    @available(iOS 16, macOS 13, *)
    @Test("Resigning active marks a page uncovered by a dismissed sheet as presented", .timeLimit(.minutes(1)))
    func resignActiveMarksUncoveredPageAsPresented() {
        var visible = true
        var callbacks: [String] = []
        let notifications = NotificationCenter()
        let coordinator = NewTabPagePresentationCoordinator(notificationCenter: notifications, isVisible: { visible })
        let page = NSObject()
        coordinator.schedule(for: page)
        #expect(coordinator.hasPresentedPage)

        // The app returns with Bookmarks still covering the page, and the user then closes it. Closing that sheet
        // posts nothing the coordinator observes, so the page stays unpresented.
        coordinator.backgrounded()
        visible = false
        // Callbacks left pending while the page was covered.
        coordinator.schedule(for: page, shown: { callbacks.append("shown") }, focus: { callbacks.append("focus") })
        visible = true
        #expect(!coordinator.hasPresentedPage)

        notifications.post(name: UIApplication.willResignActiveNotification, object: nil)
        #expect(coordinator.hasPresentedPage)
        // Leaving the app must not report the page shown or raise the keyboard.
        #expect(callbacks.isEmpty)

        // The mark lasts only until the background it precedes.
        coordinator.backgrounded()
        #expect(!coordinator.hasPresentedPage)
    }

    @MainActor
    @available(iOS 16, macOS 13, *)
    @Test("Resigning active leaves a covered or removed page unpresented", .timeLimit(.minutes(1)))
    func resignActiveIgnoresCoveredOrRemovedPage() {
        var visible = false
        let notifications = NotificationCenter()
        let coordinator = NewTabPagePresentationCoordinator(notificationCenter: notifications, isVisible: { visible })
        let page = NSObject()
        coordinator.schedule(for: page)

        notifications.post(name: UIApplication.willResignActiveNotification, object: nil)
        #expect(!coordinator.hasPresentedPage)

        visible = true
        coordinator.cancel()
        notifications.post(name: UIApplication.willResignActiveNotification, object: nil)
        #expect(!coordinator.hasPresentedPage)
    }

    @MainActor
    @available(iOS 16, macOS 13, *)
    @Test("Closing Settings starts the visit for the page cleared data left behind it", .timeLimit(.minutes(1)))
    func settingsDismissalStartsQueuedVisit() async {
        let (instrumentation, wideEvent, _) = makeSUT()
        var visible = false
        let notifications = NotificationCenter()
        let coordinator = NewTabPagePresentationCoordinator(notificationCenter: notifications, isVisible: { visible })
        let page = NSObject()

        // Delete Tabs and Data in Settings attaches a fresh page while Settings still covers it.
        coordinator.schedule(for: page, visit: {
            instrumentation.visitStarted(trigger: .newTabOpenedAfterFire, launchKeyboardMode: .down, toggleEnabled: true)
        })
        #expect(wideEvent.started.isEmpty)

        // Settings reports disappearing while it is still the presented view controller.
        notifications.post(name: .settingsDidDisappear, object: nil)
        visible = true
        await withCheckedContinuation { continuation in
            DispatchQueue.main.async { continuation.resume() }
        }
        #expect(wideEvent.started.count == 1)
        #expect(activeVisit(wideEvent)?.trigger == .newTabOpenedAfterFire)

        // Closing Settings again with nothing queued starts no visit.
        notifications.post(name: .settingsDidDisappear, object: nil)
        await withCheckedContinuation { continuation in
            DispatchQueue.main.async { continuation.resume() }
        }
        #expect(wideEvent.started.count == 1)
    }

    @MainActor
    @available(iOS 16, macOS 13, *)
    @Test("The burn animation defers the visit, shown report, and keyboard request", .timeLimit(.minutes(1)))
    func coveredPageStartsVisitWhenUncovered() {
        let (instrumentation, wideEvent, clock) = makeSUT()
        let notifications = NotificationCenter()
        let coordinator = NewTabPagePresentationCoordinator(notificationCenter: notifications, isVisible: { true })
        let page = NSObject()
        var shown = false
        var focusRequests = 0

        let cover = coordinator.beginCovering()
        coordinator.schedule(for: page, visit: {
            instrumentation.visitStarted(trigger: .newTabOpenedAfterFire, launchKeyboardMode: .down, toggleEnabled: true)
        }, shown: { shown = true }, focus: {
            focusRequests += 1
            instrumentation.keyboardRaisedOnArrival()
        })

        // A tap while the flames still hide the page has no visit to land in.
        instrumentation.tapInputBar()
        notifications.post(name: UIApplication.willResignActiveNotification, object: nil)
        #expect(wideEvent.started.isEmpty)
        #expect(!shown)
        #expect(focusRequests == 0)
        #expect(!coordinator.hasPresentedPage)

        clock.advance(by: 1.2)
        coordinator.endCovering(cover)
        #expect(wideEvent.started.count == 1)
        #expect(shown)
        #expect(focusRequests == 1)

        clock.advance(by: 2)
        instrumentation.visitBackgrounded()
        let visit = lastCompletion(wideEvent)?.0
        #expect(visit?.launchKeyboardMode == .up)
        #expect(visit?.actionCount == 0)
        #expect(visit?.sessionInterval.durationMilliseconds == 2_000)
    }

    @MainActor
    @available(iOS 16, macOS 13, *)
    @Test("Leaving during the burn animation starts no visit for the page the user never saw", .timeLimit(.minutes(1)))
    func backgroundingWhileCoveredStartsNoVisit() {
        let (instrumentation, wideEvent, _) = makeSUT()
        var visible = true
        let coordinator = NewTabPagePresentationCoordinator(notificationCenter: NotificationCenter(), isVisible: { visible })
        let page = NSObject()

        let cover = coordinator.beginCovering()
        coordinator.schedule(for: page, visit: {
            instrumentation.visitStarted(trigger: .newTabOpenedAfterFire, launchKeyboardMode: .down, toggleEnabled: true)
        })
        visible = false
        coordinator.backgrounded()
        coordinator.endCovering(cover)
        visible = true
        coordinator.recordIfVisible()

        #expect(wideEvent.started.isEmpty)
    }

    @MainActor
    @available(iOS 16, macOS 13, *)
    @Test("Leaving the app releases a cover whose animation never reports its end", .timeLimit(.minutes(1)))
    func backgroundingReleasesUnendedCover() {
        let (instrumentation, wideEvent, _) = makeSUT()
        let coordinator = NewTabPagePresentationCoordinator(notificationCenter: NotificationCenter(), isVisible: { true })
        let page = NSObject()

        let lostCover = coordinator.beginCovering()
        coordinator.backgrounded()

        // The next arrival is not held by an overlay that is long gone.
        coordinator.schedule(for: page, visit: {
            instrumentation.visitStarted(trigger: .appOpen, launchKeyboardMode: .down, toggleEnabled: true)
        })
        #expect(wideEvent.started.count == 1)

        // A late end for the released cover cannot uncover a newer burn early.
        let newerCover = coordinator.beginCovering()
        let newerPage = NSObject()
        var newerVisits = 0
        coordinator.schedule(for: newerPage, visit: { newerVisits += 1 })
        coordinator.endCovering(lostCover)
        #expect(newerVisits == 0)

        coordinator.endCovering(newerCover)
        #expect(newerVisits == 1)
    }

    @MainActor
    @available(iOS 16, macOS 13, *)
    @Test("Overlapping burn animations keep the page covered until the last one ends", .timeLimit(.minutes(1)))
    func overlappingCoversHoldUntilLastEnds() {
        let coordinator = NewTabPagePresentationCoordinator(notificationCenter: NotificationCenter(), isVisible: { true })
        let page = NSObject()
        var visits = 0

        let first = coordinator.beginCovering()
        let second = coordinator.beginCovering()
        coordinator.schedule(for: page, visit: { visits += 1 })

        // Ending the same cover twice must not uncover a page the other one still covers.
        coordinator.endCovering(first)
        coordinator.endCovering(first)
        #expect(visits == 0)

        coordinator.endCovering(second)
        #expect(visits == 1)
    }
}
