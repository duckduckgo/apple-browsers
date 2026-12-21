//
//  ThemeVariantExperimentMetricsTests.swift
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
@_spi(Testing) import Persistence
import XCTest
@testable import Onboarding

final class ThemeVariantExperimentMetricsTests: XCTestCase {
    private typealias Policy = ThemeVariantExperimentMetrics

    func testCommonSignalsUseTheAgreedWindows() {
        let fixture = Fixture()
        let metrics = fixture.makeMetrics()

        metrics.record(.customizeStepShown)
        metrics.record(.onboardingCompleted(currentThemeVariant: "violet"))
        metrics.record(.appBecameActive(currentThemeVariant: "violet"))

        XCTAssertEqual(fixture.sent, [
            Sent(.customizeStepShown, 0...14),
            Sent(.onboardingCompleted, 0...1), Sent(.onboardingCompleted, 0...7),
            Sent(.nonDefaultTheme, 5...7), Sent(.nonDefaultTheme, 8...14)
        ])
    }

    func testDefaultThemeDoesNotSendRetentionSignal() {
        let fixture = Fixture()

        fixture.makeMetrics().record(.appBecameActive(currentThemeVariant: "default"))

        XCTAssertTrue(fixture.sent.isEmpty)
    }

    func testSelectionSurvivesRelaunchAndAnyNonDefaultThemeCountsAsKept() {
        let fixture = Fixture()
        let metrics = fixture.makeMetrics()
        metrics.record(.onboardingStarted(initialThemeVariant: "default"))
        metrics.record(.themeVariantChanged)
        metrics.record(.themeRowCompleted(currentThemeVariant: "violet"))

        fixture.makeMetrics().record(.appBecameActive(currentThemeVariant: "green"))

        XCTAssertEqual(fixture.sent, [
            Sent(.themeSelected, 0...14, "violet"),
            Sent(.nonDefaultTheme, 5...7), Sent(.nonDefaultTheme, 8...14),
            Sent(.themeSelectedActive, 8...14), Sent(.themeSelectedKept, 8...14)
        ])
    }

    func testReturningToDefaultAfterSelectionCountsAsActiveOnly() {
        let fixture = Fixture()
        let metrics = fixture.makeMetrics()
        metrics.record(.onboardingStarted(initialThemeVariant: "default"))
        metrics.record(.themeVariantChanged)
        metrics.record(.themeRowCompleted(currentThemeVariant: "violet"))

        metrics.record(.appBecameActive(currentThemeVariant: "default"))

        XCTAssertEqual(fixture.sent, [
            Sent(.themeSelected, 0...14, "violet"), Sent(.themeSelectedActive, 8...14)
        ])
    }

    func testSkippingOrKeepingDefaultDoesNotAttributeALaterThemeChangeToOnboarding() {
        for event in [Policy.Event.themeRowSkipped(themeVariantAtRowStart: "default"), .themeRowCompleted(currentThemeVariant: "default")] {
            let fixture = Fixture()
            let metrics = fixture.makeMetrics()
            metrics.record(.onboardingStarted(initialThemeVariant: "default"))
            metrics.record(.themeVariantChanged)
            metrics.record(event)
            fixture.sent.removeAll()

            metrics.record(.appBecameActive(currentThemeVariant: "violet"))

            XCTAssertEqual(fixture.sent, [Sent(.nonDefaultTheme, 5...7), Sent(.nonDefaultTheme, 8...14)])
        }
    }

    func testThemeRowSignalsUseTheInteractionWindow() {
        let fixture = Fixture()
        let metrics = fixture.makeMetrics()

        metrics.record(.themeRowShown)
        metrics.record(.themeRowSkipped(themeVariantAtRowStart: "default"))

        XCTAssertEqual(fixture.sent, [
            Sent(.themeRowShown, 0...14), Sent(.themeRowSkipped, 0...14)
        ])
    }

    func testFirstRowCompletionFinalizesSelection() {
        let fixture = Fixture()
        let metrics = fixture.makeMetrics()
        metrics.record(.onboardingStarted(initialThemeVariant: "default"))
        metrics.record(.themeVariantChanged)

        metrics.record(.themeRowCompleted(currentThemeVariant: "rose"))
        XCTAssertEqual(fixture.selections, [Sent(.themeSelected, 0...14, "rose")])
        metrics.record(.themeRowCompleted(currentThemeVariant: "green"))
        metrics.record(.customizeStepCompleted(currentThemeVariant: "green"))
        metrics.record(.onboardingCompleted(currentThemeVariant: "rose"))

        XCTAssertEqual(fixture.selections, [Sent(.themeSelected, 0...14, "rose")])
    }

    func testResetAllowsASelectionInANewOnboardingRun() throws {
        let fixture = Fixture()
        let metrics = fixture.makeMetrics()
        metrics.record(.onboardingStarted(initialThemeVariant: "default"))
        metrics.record(.themeRowSkipped(themeVariantAtRowStart: "default"))

        try Policy.resetSelection(in: fixture.store)
        let restarted = fixture.makeMetrics()
        restarted.record(.onboardingStarted(initialThemeVariant: "default"))
        restarted.record(.themeVariantChanged)
        restarted.record(.themeRowCompleted(currentThemeVariant: "rose"))

        XCTAssertEqual(fixture.selections, [Sent(.themeSelected, 0...14, "rose")])
    }

    func testSwatchTapsAreSilentAndCustomizeCompletionRecordsTheKeptColor() {
        let fixture = Fixture()
        let metrics = fixture.makeMetrics()
        metrics.record(.onboardingStarted(initialThemeVariant: "default"))

        metrics.record(.themeVariantChanged)
        metrics.record(.themeVariantChanged)
        XCTAssertTrue(fixture.sent.isEmpty)
        metrics.record(.customizeStepCompleted(currentThemeVariant: "green"))

        XCTAssertEqual(fixture.selections, [Sent(.themeSelected, 0...14, "green")])
    }

    func testDismissFromCustomizeReportsOnlyNonDefaultColors() {
        for variant in ["default", "coolGray", "slateBlue", "green", "violet", "rose", "orange", "desert"] {
            let fixture = Fixture()
            let metrics = fixture.makeMetrics()
            metrics.record(.onboardingStarted(initialThemeVariant: variant == "default" ? "violet" : "default"))
            metrics.record(.themeVariantChanged)

            metrics.record(.onboardingCompleted(currentThemeVariant: variant))

            XCTAssertEqual(fixture.selections, variant == "default" ? [] : [Sent(.themeSelected, 0...14, variant)])
        }
    }

    func testReturningToOriginalOrDefaultDoesNotReportSelection() {
        for finalColor in ["rose", "default"] {
            let fixture = Fixture()
            let metrics = fixture.makeMetrics()
            metrics.record(.onboardingStarted(initialThemeVariant: "rose"))
            metrics.record(.themeVariantChanged)
            metrics.record(.themeVariantChanged)
            metrics.record(.customizeStepCompleted(currentThemeVariant: finalColor))
            metrics.record(.onboardingCompleted(currentThemeVariant: finalColor))

            XCTAssertTrue(fixture.selections.isEmpty)
        }
    }

    func testSkipBackToOriginalColorDoesNotReportSelection() {
        let fixture = Fixture()
        let metrics = fixture.makeMetrics()
        metrics.record(.onboardingStarted(initialThemeVariant: "coolGray"))
        metrics.record(.themeVariantChanged)
        metrics.record(.themeRowSkipped(themeVariantAtRowStart: "coolGray"))
        metrics.record(.themeVariantChanged)

        metrics.record(.customizeStepCompleted(currentThemeVariant: "coolGray"))
        metrics.record(.onboardingCompleted(currentThemeVariant: "coolGray"))
        XCTAssertTrue(fixture.selections.isEmpty)
    }

    func testNoPickerInteractionDoesNotAttributeAnExternalColorChange() {
        let fixture = Fixture()
        let metrics = fixture.makeMetrics()
        metrics.record(.onboardingStarted(initialThemeVariant: "default"))

        metrics.record(.onboardingCompleted(currentThemeVariant: "rose"))

        XCTAssertTrue(fixture.selections.isEmpty)
    }

    func testSkippingBeforeCustomizeEndsPreventsReportingAPickOnResume() {
        let fixture = Fixture()
        let metrics = fixture.makeMetrics()
        metrics.record(.onboardingStarted(initialThemeVariant: "default"))
        metrics.record(.themeRowSkipped(themeVariantAtRowStart: "default"))

        let resumed = fixture.makeMetrics()
        resumed.record(.onboardingStarted(initialThemeVariant: "default"))
        resumed.record(.themeVariantChanged)
        resumed.record(.customizeStepCompleted(currentThemeVariant: "violet"))

        XCTAssertTrue(fixture.selections.isEmpty)
    }

    func testSkipAfterResumeReportsTheRetainedColorBeforeCustomizeEnds() {
        for previewsAnotherColor in [false, true] {
            let fixture = Fixture()
            var metrics = fixture.makeMetrics()
            metrics.record(.onboardingStarted(initialThemeVariant: "default"))
            metrics.record(.themeVariantChanged)

            metrics = fixture.makeMetrics()
            metrics.record(.onboardingStarted(initialThemeVariant: "violet"))
            if previewsAnotherColor { metrics.record(.themeVariantChanged) }
            metrics.record(.themeRowSkipped(themeVariantAtRowStart: "violet"))
            XCTAssertEqual(fixture.selections, [Sent(.themeSelected, 0...14, "violet")])
            if previewsAnotherColor { metrics.record(.themeVariantChanged) }

            metrics.record(.customizeStepCompleted(currentThemeVariant: "violet"))

            XCTAssertEqual(fixture.sent, [
                Sent(.themeRowSkipped, 0...14),
                Sent(.themeSelected, 0...14, "violet")
            ])
        }
    }

    func testSkipWithoutRowShownWaitsForTheRestoredColor() {
        let fixture = Fixture()
        let metrics = fixture.makeMetrics()
        metrics.record(.onboardingStarted(initialThemeVariant: "default"))
        metrics.record(.themeVariantChanged)
        metrics.record(.themeRowSkipped(themeVariantAtRowStart: nil))
        XCTAssertTrue(fixture.selections.isEmpty)

        metrics.record(.customizeStepCompleted(currentThemeVariant: "green"))

        XCTAssertEqual(fixture.selections, [Sent(.themeSelected, 0...14, "green")])
    }

    func testTwoCustomizeCompletionsAndOnboardingCompletionReportOnlyFirstColorAcrossSessions() {
        let fixture = Fixture()
        var metrics = fixture.makeMetrics()
        metrics.record(.onboardingStarted(initialThemeVariant: "default"))
        metrics.record(.themeVariantChanged)

        metrics = fixture.makeMetrics()
        metrics.record(.onboardingStarted(initialThemeVariant: "violet"))
        metrics.record(.customizeStepCompleted(currentThemeVariant: "violet"))
        metrics = fixture.makeMetrics()
        metrics.record(.onboardingStarted(initialThemeVariant: "green"))
        metrics.record(.themeVariantChanged)
        metrics.record(.customizeStepCompleted(currentThemeVariant: "green"))
        metrics.record(.onboardingCompleted(currentThemeVariant: "green"))

        XCTAssertEqual(fixture.selections, [Sent(.themeSelected, 0...14, "violet")])
    }

    func testChangingColorAfterResumeReportsOnlyTheFinalColor() {
        let fixture = Fixture()
        var metrics = fixture.makeMetrics()
        metrics.record(.onboardingStarted(initialThemeVariant: "default"))
        metrics.record(.themeVariantChanged)
        metrics = fixture.makeMetrics()
        metrics.record(.onboardingStarted(initialThemeVariant: "violet"))
        metrics.record(.themeVariantChanged)
        XCTAssertTrue(fixture.sent.isEmpty)

        metrics.record(.onboardingCompleted(currentThemeVariant: "green"))

        XCTAssertEqual(fixture.selections, [Sent(.themeSelected, 0...14, "green")])
    }

    func testReadFailureOrCorruptStateCannotReportASelection() {
        for isCorrupt in [false, true] {
            let fixture = Fixture()
            let metrics = fixture.makeMetrics()
            metrics.record(.onboardingStarted(initialThemeVariant: "default"))
            if isCorrupt {
                fixture.store.underlyingDict = fixture.store.underlyingDict.mapValues { _ in Data("invalid".utf8) }
            } else {
                fixture.store.shouldThrowOnGet = true
            }
            metrics.record(.onboardingStarted(initialThemeVariant: "default"))
            metrics.record(.themeVariantChanged)
            metrics.record(.onboardingCompleted(currentThemeVariant: "violet"))

            XCTAssertTrue(fixture.selections.isEmpty)
        }
    }

    func testFinalizationMustBePersistedBeforeReportingSelection() {
        let fixture = Fixture()
        let metrics = fixture.makeMetrics()
        metrics.record(.onboardingStarted(initialThemeVariant: "default"))
        metrics.record(.themeVariantChanged)
        fixture.store.shouldThrowOnSet = true

        metrics.record(.onboardingCompleted(currentThemeVariant: "violet"))
        XCTAssertTrue(fixture.selections.isEmpty)
        fixture.store.shouldThrowOnSet = false
        metrics.record(.onboardingCompleted(currentThemeVariant: "violet"))

        XCTAssertEqual(fixture.selections, [Sent(.themeSelected, 0...14, "violet")])
    }

    func testDisabledTrackingDoesNotFinalizeAnInProgressSelection() {
        let fixture = Fixture()
        let metrics = fixture.makeMetrics()
        metrics.record(.onboardingStarted(initialThemeVariant: "default"))
        metrics.record(.themeVariantChanged)
        fixture.isSelectionTrackingEnabled = false

        metrics.record(.onboardingCompleted(currentThemeVariant: "violet"))
        XCTAssertTrue(fixture.selections.isEmpty)
        fixture.isSelectionTrackingEnabled = true
        metrics.record(.onboardingCompleted(currentThemeVariant: "violet"))

        XCTAssertEqual(fixture.selections, [Sent(.themeSelected, 0...14, "violet")])
    }

    private struct Sent: Equatable {
        let metric: Policy.Metric
        let window: ClosedRange<Int>
        let value: String

        init(_ metric: Policy.Metric, _ window: ClosedRange<Int>, _ value: String = "true") {
            self.metric = metric
            self.window = window
            self.value = value
        }
    }

    private final class Fixture {
        let store = InMemoryThrowingKeyValueStore()
        var isSelectionTrackingEnabled = true
        var sent: [Sent] = []
        var selections: [Sent] { sent.filter { $0.metric == .themeSelected } }

        func makeMetrics() -> Policy {
            Policy(
                isSelectionTrackingEnabled: { [unowned self] in isSelectionTrackingEnabled },
                defaultThemeVariant: "default",
                keyValueStore: store,
                fireMetric: { [unowned self] in sent.append(Sent($0, $1, $2)) }
            )
        }
    }
}
