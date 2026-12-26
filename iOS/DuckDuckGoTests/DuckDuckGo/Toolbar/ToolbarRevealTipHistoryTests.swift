//
//  ToolbarRevealTipHistoryTests.swift
//  DuckDuckGoTests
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
@testable import DuckDuckGo

@MainActor
final class ToolbarRevealTipHistoryTests {

    private let suiteName = "ToolbarRevealTipHistoryTests.\(UUID().uuidString)"
    private let calendar: Calendar

    init() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "America/Los_Angeles")!
        self.calendar = calendar
    }

    deinit {
        UserDefaults().removePersistentDomain(forName: suiteName)
    }

    private func makeHistory() -> ToolbarRevealTipHistory {
        ToolbarRevealTipHistory(defaults: UserDefaults(suiteName: suiteName)!, calendar: calendar)
    }

    private func date(day: Int, hour: Int = 0, minute: Int = 0) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: 12, day: day, hour: hour, minute: minute))!
    }

    @available(iOS 16, macOS 13, *)
    @Test(.timeLimit(.minutes(1)))
    func reminderBecomesEligibleAtLocalMidnight() {
        let history = makeHistory()
        // UTC midnight falls between the initial presentation and the second use on the same local day.
        let firstUse = date(day: 1, hour: 15, minute: 59)
        #expect(history.round(for: .menu, on: firstUse, initialTipInvalidated: false) == .initial)
        history.recordPresentation(of: .menu, round: .initial, on: firstUse)

        #expect(history.round(for: .menu, on: firstUse, initialTipInvalidated: false) == nil)
        #expect(history.round(for: .menu, on: date(day: 1, hour: 23, minute: 59), initialTipInvalidated: true) == nil)
        #expect(history.round(for: .menu, on: date(day: 2), initialTipInvalidated: true) == .reminder)
    }

    @available(iOS 16, macOS 13, *)
    @Test(.timeLimit(.minutes(1)))
    func reminderSurvivesRelaunchAndSkippedDays() {
        makeHistory().recordPresentation(of: .scroll, round: .initial, on: date(day: 2))

        let relaunched = makeHistory()
        #expect(relaunched.round(for: .scroll, on: date(day: 1), initialTipInvalidated: true) == nil)
        #expect(relaunched.round(for: .scroll, on: date(day: 8), initialTipInvalidated: true) == .reminder)
    }

    @available(iOS 16, macOS 13, *)
    @Test(.timeLimit(.minutes(1)))
    func eachTipFollowsItsOwnFirstPresentationDate() {
        let history = makeHistory()
        history.recordPresentation(of: .menuButton, round: .initial, on: date(day: 1))
        history.recordPresentation(of: .scroll, round: .initial, on: date(day: 2))

        let today = date(day: 2, hour: 12)
        #expect(history.round(for: .menuButton, on: today, initialTipInvalidated: true) == .reminder)
        #expect(history.round(for: .scroll, on: today, initialTipInvalidated: true) == nil)
        #expect(history.round(for: .menu, on: today, initialTipInvalidated: false) == nil)
    }

    @available(iOS 16, macOS 13, *)
    @Test(.timeLimit(.minutes(1)))
    func firstMenuButtonTipSuppressesAnAlreadyDueCapsuleReminderForThatDay() {
        let history = makeHistory()
        history.recordPresentation(of: .menu, round: .initial, on: date(day: 1))
        history.recordPresentation(of: .menuButton, round: .initial, on: date(day: 2))

        #expect(history.round(for: .menu, on: date(day: 2, hour: 23), initialTipInvalidated: true) == nil)
        #expect(history.round(for: .menu, on: date(day: 3), initialTipInvalidated: true) == .reminder)
    }

    @available(iOS 16, macOS 13, *)
    @Test(.timeLimit(.minutes(1)))
    func manualCapsuleReminderCanAppearOnALaterDayAfterTheMenuButtonReminder() {
        let history = makeHistory()
        history.recordPresentation(of: .menu, round: .initial, on: date(day: 1))
        history.recordPresentation(of: .menuButton, round: .initial, on: date(day: 2))
        history.recordPresentation(of: .menuButton, round: .reminder, on: date(day: 3))

        let relaunched = makeHistory()
        #expect(relaunched.round(for: .menu, on: date(day: 3, hour: 23), initialTipInvalidated: true, initialMenuButtonInvalidated: true) == nil)
        #expect(relaunched.round(for: .menuButton, on: date(day: 3, hour: 23), initialTipInvalidated: false) == nil)
        #expect(relaunched.round(for: .menuButton, on: date(day: 5), initialTipInvalidated: false) == nil)
        #expect(relaunched.round(for: .menu, on: date(day: 5), initialTipInvalidated: true, initialMenuButtonInvalidated: true) == .reminder)
    }

    @available(iOS 16, macOS 13, *)
    @Test(.timeLimit(.minutes(1)))
    func previouslyInvalidatedTipWaitsUntilTheDayAfterFirstUseOnUpgrade() {
        let history = makeHistory()
        #expect(history.round(for: .menuButton, on: date(day: 3), initialTipInvalidated: true) == nil)

        let relaunched = makeHistory()
        #expect(relaunched.round(for: .menuButton, on: date(day: 3, hour: 23), initialTipInvalidated: true) == nil)
        #expect(relaunched.round(for: .menuButton, on: date(day: 4), initialTipInvalidated: true) == .reminder)
    }

    @available(iOS 16, macOS 13, *)
    @Test(.timeLimit(.minutes(1)))
    func adoptingAnAlreadyInvalidatedMenuButtonTipKeepsTheCapsuleReminderEligible() {
        let history = makeHistory()
        #expect(history.round(for: .menu, on: date(day: 1), initialTipInvalidated: true, initialMenuButtonInvalidated: true) == nil)

        let relaunched = makeHistory()
        #expect(relaunched.round(for: .menuButton, on: date(day: 2), initialTipInvalidated: true) == nil)
        #expect(relaunched.round(for: .menu, on: date(day: 2), initialTipInvalidated: true, initialMenuButtonInvalidated: true) == .reminder)
    }

    @available(iOS 16, macOS 13, *)
    @Test(.timeLimit(.minutes(1)))
    func resetRestoresInitialEligibilityForAllThreeTips() {
        let history = makeHistory()
        for kind in ToolbarRevealTipPresenter.Kind.allCases {
            history.recordPresentation(of: kind, round: .initial, on: date(day: 1))
        }
        history.recordPresentation(of: .menuButton, round: .reminder, on: date(day: 3))

        history.reset()

        let relaunched = makeHistory()
        for kind in ToolbarRevealTipPresenter.Kind.allCases {
            #expect(relaunched.round(for: kind, on: date(day: 3), initialTipInvalidated: false) == .initial)
        }
    }

    @available(iOS 26.0, macOS 13, *)
    @Test(.timeLimit(.minutes(1)), arguments: [false, true])
    func disablingTheMenuButtonTipLeavesTheOtherTipsEnabled(isDisabled: Bool) {
        let presenter = ToolbarRevealTipPresenter(isMenuButtonTipDisabled: isDisabled) { true }
        // The presenter asks for an anchor only for a tip it may show. Without one, it stops before TipKit.
        var kindsAskingForAnchor: [ToolbarRevealTipPresenter.Kind] = []
        for kind in ToolbarRevealTipPresenter.Kind.allCases {
            presenter.show(kind, from: UIViewController(), anchoredTo: {
                kindsAskingForAnchor.append(kind)
                return nil
            })
        }

        #expect(kindsAskingForAnchor == (isDisabled ? [.scroll, .menu] : [.scroll, .menu, .menuButton]))
    }
}
