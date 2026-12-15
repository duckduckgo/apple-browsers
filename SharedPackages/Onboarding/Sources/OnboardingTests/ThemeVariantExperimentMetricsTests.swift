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
import XCTest
@testable import Onboarding

final class ThemeVariantExperimentMetricsTests: XCTestCase {
    private typealias Policy = ThemeVariantExperimentMetrics

    func testCommonSignalsUseTheAgreedWindowsForBothCohorts() {
        for cohort: Policy.Cohort? in [nil, .control, .treatment] {
            let fixture = Fixture(cohort: cohort)
            let metrics = fixture.makeMetrics()

            metrics.record(.customizeStepShown)
            metrics.record(.onboardingCompleted)
            metrics.record(.appBecameActive(currentThemeVariant: "violet"))

            XCTAssertEqual(fixture.sent, cohort == nil ? [] : [
                Sent(.customizeStepShown, 0...14),
                Sent(.onboardingCompleted, 0...1), Sent(.onboardingCompleted, 0...7),
                Sent(.nonDefaultTheme, 5...7), Sent(.nonDefaultTheme, 8...14)
            ])
        }
    }

    func testDefaultThemeDoesNotSendRetentionSignal() {
        for cohort in Policy.Cohort.allCases {
            let fixture = Fixture(cohort: cohort)

            fixture.makeMetrics().record(.appBecameActive(currentThemeVariant: "default"))

            XCTAssertTrue(fixture.sent.isEmpty)
        }
    }

    func testThemeRowSignalsAreTreatmentOnly() {
        for cohort: Policy.Cohort? in [nil, .control, .treatment] {
            let fixture = Fixture(cohort: cohort)
            let metrics = fixture.makeMetrics()

            metrics.record(.onboardingStarted(initialThemeVariant: "default"))
            metrics.record(.themeRowShown)
            metrics.record(.themeRowSkipped)
            XCTAssertEqual(fixture.sent, cohort == .treatment ? [
                Sent(.themeRowShown, 0...14), Sent(.themeRowSkipped, 0...14)
            ] : [])
            if cohort != .treatment { XCTAssertNil(fixture.data) }
        }
    }

    func testSelectionSignalIsTreatmentOnly() {
        for cohort: Policy.Cohort? in [nil, .control, .treatment] {
            let fixture = Fixture(cohort: cohort)
            let metrics = fixture.makeMetrics()
            metrics.record(.onboardingStarted(initialThemeVariant: "default"))
            metrics.record(.themeVariantChanged("rose"))

            metrics.record(.customizeStepCompleted(currentThemeVariant: "rose"))

            XCTAssertEqual(fixture.sent, cohort == .treatment ? [Sent(.themeSelected, 0...14, "rose")] : [])
            if cohort != .treatment { XCTAssertNil(fixture.data) }
        }
    }

    func testSwatchTapsAreSilentAndCompletionRecordsTheKeptColor() {
        let fixture = Fixture()
        let metrics = fixture.makeMetrics()
        metrics.record(.onboardingStarted(initialThemeVariant: "default"))

        metrics.record(.themeVariantChanged("violet"))
        metrics.record(.themeVariantChanged("green"))
        XCTAssertTrue(fixture.sent.isEmpty)
        metrics.record(.customizeStepCompleted(currentThemeVariant: "green"))

        XCTAssertEqual(fixture.sent, [Sent(.themeSelected, 0...14, "green")])
    }

    func testAllKeptColorNamesIncludingDefaultAreReported() {
        for variant in ["default", "coolGray", "slateBlue", "green", "violet", "rose", "orange", "desert"] {
            let fixture = Fixture()
            let metrics = fixture.makeMetrics()
            metrics.record(.onboardingStarted(initialThemeVariant: variant == "default" ? "violet" : "default"))
            metrics.record(.themeVariantChanged(variant))

            metrics.record(.customizeStepCompleted(currentThemeVariant: variant))

            XCTAssertEqual(fixture.sent, [Sent(.themeSelected, 0...14, variant)])
        }
    }

    func testSkipRestoresTheOriginalAndPreventsALaterSelectionReport() {
        let fixture = Fixture()
        let metrics = fixture.makeMetrics()
        metrics.record(.onboardingStarted(initialThemeVariant: "coolGray"))
        metrics.record(.themeVariantChanged("violet"))
        metrics.record(.themeVariantChanged("coolGray"))
        metrics.record(.themeRowSkipped)

        metrics.record(.customizeStepCompleted(currentThemeVariant: "coolGray"))
        metrics.record(.themeVariantChanged("green"))
        metrics.record(.customizeStepCompleted(currentThemeVariant: "green"))

        XCTAssertEqual(fixture.sent, [Sent(.themeRowSkipped, 0...14)])
    }

    func testNoPickerInteractionDoesNotAttributeAnExternalColorChange() {
        let fixture = Fixture()
        let metrics = fixture.makeMetrics()
        metrics.record(.onboardingStarted(initialThemeVariant: "default"))

        metrics.record(.customizeStepCompleted(currentThemeVariant: "rose"))

        XCTAssertTrue(fixture.sent.isEmpty)
    }

    func testSkipAfterResumeSuppressesSelectionForEitherMessageOrderAndExit() {
        for restoresBeforeSkip in [true, false] {
            for completesStep in [true, false] {
                let fixture = Fixture()
                var metrics = fixture.makeMetrics()
                metrics.record(.onboardingStarted(initialThemeVariant: "default"))
                metrics.record(.themeVariantChanged("violet"))
                metrics = fixture.makeMetrics()
                metrics.record(.onboardingStarted(initialThemeVariant: "violet"))
                metrics.record(.themeVariantChanged("green"))

                if restoresBeforeSkip { metrics.record(.themeVariantChanged("violet")) }
                metrics.record(.themeRowSkipped)
                if !restoresBeforeSkip { metrics.record(.themeVariantChanged("violet")) }
                metrics.record(completesStep ? .customizeStepCompleted(currentThemeVariant: "violet") : .onboardingClosed)
                metrics = fixture.makeMetrics()
                metrics.record(.onboardingStarted(initialThemeVariant: "violet"))
                metrics.record(.onboardingClosed)

                XCTAssertEqual(fixture.sent, [Sent(.themeRowSkipped, 0...14)])
            }
        }
    }

    func testBaselineAndFinalizationSurvivePolicyRecreation() {
        let fixture = Fixture()
        var metrics = fixture.makeMetrics()
        metrics.record(.onboardingStarted(initialThemeVariant: "default"))
        metrics.record(.themeVariantChanged("violet"))

        metrics = fixture.makeMetrics()
        metrics.record(.onboardingStarted(initialThemeVariant: "violet"))
        metrics.record(.customizeStepCompleted(currentThemeVariant: "violet"))
        metrics = fixture.makeMetrics()
        metrics.record(.onboardingStarted(initialThemeVariant: "green"))
        metrics.record(.themeVariantChanged("green"))
        metrics.record(.customizeStepCompleted(currentThemeVariant: "green"))
        metrics.record(.onboardingClosed)

        XCTAssertEqual(fixture.sent, [Sent(.themeSelected, 0...14, "violet")])
    }

    func testPolicyReplacementBeforeOrAfterAPickWaitsForTheRealClose() {
        for replacesAfterPick in [true, false] {
            let fixture = Fixture()
            var metrics = fixture.makeMetrics()
            metrics.record(.onboardingStarted(initialThemeVariant: "default"))
            if replacesAfterPick { metrics.record(.themeVariantChanged("violet")) }

            metrics = fixture.makeMetrics()
            if !replacesAfterPick { metrics.record(.themeVariantChanged("violet")) }
            metrics.record(.themeVariantChanged("green"))
            XCTAssertTrue(fixture.sent.isEmpty)

            metrics.record(.onboardingClosed)

            XCTAssertEqual(fixture.sent, [Sent(.themeSelected, 0...14, "green")])
        }
    }

    func testClosingWithoutAPickDoesNotFinalizeTheFlow() {
        let fixture = Fixture()
        var metrics = fixture.makeMetrics()
        metrics.record(.onboardingStarted(initialThemeVariant: "default"))
        metrics.record(.onboardingClosed)
        metrics = fixture.makeMetrics()
        metrics.record(.themeVariantChanged("orange"))
        metrics.record(.onboardingClosed)

        XCTAssertEqual(fixture.sent, [Sent(.themeSelected, 0...14, "orange")])
    }

    func testReadFailureOrCorruptStateCannotReportASelection() {
        for isCorrupt in [false, true] {
            let fixture = Fixture()
            fixture.readFails = !isCorrupt
            fixture.data = isCorrupt ? Data("invalid".utf8) : nil
            let metrics = fixture.makeMetrics()

            metrics.record(.onboardingStarted(initialThemeVariant: "default"))
            metrics.record(.themeVariantChanged("violet"))
            metrics.record(.customizeStepCompleted(currentThemeVariant: "violet"))

            XCTAssertTrue(fixture.sent.isEmpty)
        }
    }

    func testFinalizationMustBePersistedBeforeReportingSelection() {
        let fixture = Fixture()
        let metrics = fixture.makeMetrics()
        metrics.record(.onboardingStarted(initialThemeVariant: "default"))
        metrics.record(.themeVariantChanged("violet"))
        fixture.writeFails = true

        metrics.record(.customizeStepCompleted(currentThemeVariant: "violet"))
        XCTAssertTrue(fixture.sent.isEmpty)
        fixture.writeFails = false
        metrics.record(.customizeStepCompleted(currentThemeVariant: "violet"))

        XCTAssertEqual(fixture.sent, [Sent(.themeSelected, 0...14, "violet")])
    }

    func testDisabledCohortDoesNotFinalizeAnInProgressSelection() {
        let fixture = Fixture()
        let metrics = fixture.makeMetrics()
        metrics.record(.onboardingStarted(initialThemeVariant: "default"))
        metrics.record(.themeVariantChanged("violet"))
        fixture.cohort = nil

        metrics.record(.customizeStepCompleted(currentThemeVariant: "violet"))
        XCTAssertTrue(fixture.sent.isEmpty)
        fixture.cohort = .treatment
        metrics.record(.customizeStepCompleted(currentThemeVariant: "violet"))

        XCTAssertEqual(fixture.sent, [Sent(.themeSelected, 0...14, "violet")])
    }

    private struct Sent: Equatable {
        let metric: Policy.Metric
        let window: ClosedRange<Int>
        let value: String

        init(_ metric: Policy.Metric, _ window: ClosedRange<Int>, _ value: String = "1") {
            self.metric = metric
            self.window = window
            self.value = value
        }
    }

    private final class Fixture {
        enum Failure: Error { case unavailable }
        var cohort: Policy.Cohort?
        var data: Data?
        var readFails = false
        var writeFails = false
        var sent: [Sent] = []

        init(cohort: Policy.Cohort? = .treatment) { self.cohort = cohort }

        func makeMetrics() -> Policy {
            Policy(
                cohort: { [unowned self] in cohort },
                readSelection: { [unowned self] in
                    if readFails { throw Failure.unavailable }
                    return data
                },
                writeSelection: { [unowned self] in
                    if writeFails { throw Failure.unavailable }
                    data = $0
                },
                fireMetric: { [unowned self] in sent.append(Sent($0, $1, $2)) }
            )
        }
    }
}
