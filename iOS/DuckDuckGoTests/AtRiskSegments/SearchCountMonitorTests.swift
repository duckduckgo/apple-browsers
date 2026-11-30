//
//  SearchCountMonitorTests.swift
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

import FeatureFlags_iOS
import Foundation
import Testing
@testable import DuckDuckGo

struct SearchCountMonitorTests {

    private let now = Date(timeIntervalSince1970: 1_775_000_000)
    private let store = SearchCountStore(userDefaults: UserDefaults(suiteName: UUID().uuidString)!)
    private let notificationCenter = NotificationCenter()
    private let featureFlagger = MockFeatureFlagger()

    private func makeMonitor(flagOn: Bool) -> SearchCountMonitor {
        featureFlagger.enabledFeatureFlags = flagOn ? [.atRiskSearchCount] : []
        let now = self.now
        return SearchCountMonitor(store: store,
                                  featureFlagger: featureFlagger,
                                  notificationCenter: notificationCenter,
                                  dateProvider: { now })
    }

    private func postSearch() {
        notificationCenter.post(name: Notification.Name("com.duckduckgo.attributedMetric.userDidPerformDDGSearch"), object: nil)
    }

    private var total: Int {
        store.dailySearchCounts(endingOn: now).reduce(0, +)
    }

    @available(iOS 16, macOS 13, *)
    @Test("A search is recorded while the flag is on", .timeLimit(.minutes(1)))
    func recordsSearchWhenFlagOn() {
        let monitor = makeMonitor(flagOn: true)

        postSearch()

        #expect(store.dailySearchCounts(endingOn: now).last == 1)
        withExtendedLifetime(monitor) {}
    }

    @available(iOS 16, macOS 13, *)
    @Test("A search while the flag is off deletes the data and isn't recorded", .timeLimit(.minutes(1)))
    func searchWhileFlagOffDeletesAndDoesNotRecord() {
        let monitor = makeMonitor(flagOn: true)
        postSearch()
        featureFlagger.enabledFeatureFlags = []

        postSearch()

        #expect(total == 0)
        withExtendedLifetime(monitor) {}
    }

    @available(iOS 16, macOS 13, *)
    @Test("The flag turning off while the app runs deletes the data", .timeLimit(.minutes(1)))
    func flagTurningOffWhileRunningDeletes() {
        let monitor = makeMonitor(flagOn: true)
        postSearch()

        featureFlagger.enabledFeatureFlags = []
        featureFlagger.triggerUpdate()

        #expect(total == 0)
        withExtendedLifetime(monitor) {}
    }

    @available(iOS 16, macOS 13, *)
    @Test("Data is deleted at launch when the flag is off", .timeLimit(.minutes(1)))
    func flagOffAtLaunchDeletes() {
        store.recordSearch(at: now)

        let monitor = makeMonitor(flagOn: false)

        #expect(total == 0)
        withExtendedLifetime(monitor) {}
    }

    @available(iOS 16, macOS 13, *)
    @Test("Turning the flag off and on again starts from empty", .timeLimit(.minutes(1)))
    func flagOnOffOnStartsEmpty() {
        let monitor = makeMonitor(flagOn: true)
        postSearch()
        postSearch()

        featureFlagger.enabledFeatureFlags = []
        featureFlagger.triggerUpdate()
        featureFlagger.enabledFeatureFlags = [.atRiskSearchCount]
        featureFlagger.triggerUpdate()
        postSearch()

        #expect(total == 1)
        withExtendedLifetime(monitor) {}
    }

    @available(iOS 16, macOS 13, *)
    @Test("Turning the flag on while the app runs keeps recording", .timeLimit(.minutes(1)))
    func flagOffOnOffRecordsOnlyWhileOn() {
        let monitor = makeMonitor(flagOn: false)
        postSearch()

        featureFlagger.enabledFeatureFlags = [.atRiskSearchCount]
        featureFlagger.triggerUpdate()
        postSearch()
        #expect(total == 1)

        featureFlagger.enabledFeatureFlags = []
        featureFlagger.triggerUpdate()
        #expect(total == 0)
        withExtendedLifetime(monitor) {}
    }
}
