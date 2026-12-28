//
//  AppUseDaysExperimentMetricTests.swift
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

@_spi(Testing) import Persistence
import PixelExperimentKit
import PrivacyConfig
import XCTest

@testable import DuckDuckGo_Privacy_Browser

final class AppUseDaysExperimentMetricTests: XCTestCase {
    private struct FiredPixel: Hashable {
        let subfeatureID: SubfeatureID
        let metric: String
        let window: ConversionWindow
        let threshold: NumberOfCalls
    }

    private var keyValueStore: InMemoryThrowingKeyValueStore!
    private var now: Date!
    private var firedPixels: [FiredPixel]!
    private var metric: AppUseDaysExperimentMetric!

    override func setUp() {
        super.setUp()
        keyValueStore = InMemoryThrowingKeyValueStore()
        now = date(day: 10, hour: 9)
        firedPixels = []
        metric = makeMetric(keyValueStore: keyValueStore)
    }

    override func tearDown() {
        keyValueStore = nil
        now = nil
        firedPixels = nil
        metric = nil
        super.tearDown()
    }

    func testRecordAppUse_FirstUseOfTheDay_FiresAppUseDaysForEachWindowAndThreshold() {
        metric.recordAppUse()

        XCTAssertEqual(firedPixels, expectedAppUseDaysPixels())
    }

    func testRecordAppUse_UsedAgainTheSameDay_FiresNothing() {
        metric.recordAppUse()
        firedPixels = []
        now = date(day: 10, hour: 23)

        metric.recordAppUse()

        XCTAssertEqual(firedPixels, [])
    }

    func testRecordAppUse_FirstUseOfTheNextDay_FiresAgain() {
        metric.recordAppUse()
        firedPixels = []
        now = date(day: 11, hour: 0)

        metric.recordAppUse()

        XCTAssertEqual(firedPixels, expectedAppUseDaysPixels())
    }

    func testRecordAppUse_WhenStoreCanNotBeRead_FiresNothing() {
        keyValueStore.shouldThrowOnGet = true

        metric.recordAppUse()

        XCTAssertEqual(firedPixels, [])
    }

    func testRecordAppUse_WhenStoreCanNotBeWritten_FiresNothing() {
        keyValueStore.shouldThrowOnSet = true

        metric.recordAppUse()

        XCTAssertEqual(firedPixels, [])
    }

    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        return calendar
    }

    private func date(day: Int, hour: Int) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: 12, day: day, hour: hour))!
    }

    private func makeMetric(keyValueStore: ThrowingKeyValueStoring) -> AppUseDaysExperimentMetric {
        AppUseDaysExperimentMetric(
            keyValueStore: keyValueStore,
            calendar: calendar,
            now: { [unowned self] in self.now },
            fireExperimentPixelIfThresholdReached: { [unowned self] subfeatureID, metric, window, threshold in
                self.firedPixels.append(FiredPixel(subfeatureID: subfeatureID, metric: metric, window: window, threshold: threshold))
            }
        )
    }

    private func expectedAppUseDaysPixels() -> [FiredPixel] {
        let experiments = [
            MacOSBrowserConfigSubfeature.onboardingFavoritesStepExperiment.rawValue,
            MacOSBrowserConfigSubfeature.onboardingThemeVariantExperiment.rawValue
        ]
        let windows: [(window: ConversionWindow, thresholds: ClosedRange<NumberOfCalls>)] = [(1...14, 1...14), (1...7, 1...7), (8...14, 1...7)]
        return experiments.flatMap { experiment in
            windows.flatMap { window, thresholds in
                thresholds.map { FiredPixel(subfeatureID: experiment, metric: "app_use_days", window: window, threshold: $0) }
            }
        }
    }
}
