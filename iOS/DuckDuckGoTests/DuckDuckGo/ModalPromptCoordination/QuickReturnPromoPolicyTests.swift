//
//  QuickReturnPromoPolicyTests.swift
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
import PrivacyConfig
import PrivacyConfigTestsUtils
import Testing
@testable import DuckDuckGo

@Suite("Promo Coordination - Quick Return Policy")
struct QuickReturnPromoPolicyTests {

    private static let now = Date(timeIntervalSince1970: 1_000_000)

    struct Scenario: Sendable, CustomTestStringConvertible {
        let timeAway: TimeInterval?
        let json: String?
        let isQuickReturn: Bool

        var testDescription: String {
            "\(timeAway.map { "\(Int($0))s away" } ?? "no stored date"), \(json ?? "no settings") -> \(isQuickReturn)"
        }
    }

    @available(iOS 16, macOS 13, *)
    @Test(
        "A return within the threshold is a quick return",
        .timeLimit(.minutes(1)),
        arguments: [
            Scenario(timeAway: 10, json: nil, isQuickReturn: true),
            Scenario(timeAway: 29 * 60, json: nil, isQuickReturn: true),
            Scenario(timeAway: 30 * 60, json: nil, isQuickReturn: false),
            Scenario(timeAway: 31 * 60, json: nil, isQuickReturn: false),
            Scenario(timeAway: nil, json: nil, isQuickReturn: false),
            Scenario(timeAway: -10, json: nil, isQuickReturn: false),
            Scenario(timeAway: 90, json: "{\"minTimeAwaySeconds\": 60}", isQuickReturn: false),
            Scenario(timeAway: 50, json: "{\"minTimeAwaySeconds\": 60}", isQuickReturn: true),
            Scenario(timeAway: 10, json: "{\"minTimeAwaySeconds\": 0}", isQuickReturn: true),
            Scenario(timeAway: 10, json: "not json", isQuickReturn: true),
            Scenario(timeAway: 10, json: "{\"minTimeAwaySeconds\": true}", isQuickReturn: true),
            Scenario(timeAway: 10, json: "{\"minTimeAwaySeconds\": \"5\"}", isQuickReturn: true),
        ]
    )
    func quickReturn(_ scenario: Scenario) {
        let policy = makePolicy(enabledFlags: [.skipPromosOnQuickReturn], timeAway: scenario.timeAway, json: scenario.json)

        #expect(policy.isQuickReturn == scenario.isQuickReturn)
    }

    @available(iOS 16, macOS 13, *)
    @Test("The flag turned off makes no return a quick return", .timeLimit(.minutes(1)))
    func flagOff() {
        let policy = makePolicy(enabledFlags: [], timeAway: 10, json: nil)

        #expect(!policy.isQuickReturn)
    }

    @available(iOS 16, macOS 13, *)
    @Test("The flag turned off while the app runs applies to the next check", .timeLimit(.minutes(1)))
    func flagTurnedOffWhileRunning() {
        let featureFlagger = MockFeatureFlagger()
        featureFlagger.enabledFeatureFlags = [.skipPromosOnQuickReturn]
        let policy = makePolicy(featureFlagger: featureFlagger, timeAway: 10)
        #expect(policy.isQuickReturn)

        featureFlagger.enabledFeatureFlags = []

        #expect(!policy.isQuickReturn)
    }

    @available(iOS 16, macOS 13, *)
    @Test("A threshold set remotely while the app runs applies to the next check", .timeLimit(.minutes(1)))
    func remoteThresholdChange() {
        let config = MockPrivacyConfiguration()
        let policy = makePolicy(enabledFlags: [.skipPromosOnQuickReturn], timeAway: 90, config: config)
        #expect(policy.isQuickReturn)

        config.subfeatureSettings = "{\"minTimeAwaySeconds\": 60}"

        #expect(!policy.isQuickReturn)
    }

    @available(iOS 16, macOS 13, *)
    @Test("Time away is measured to the start of the foreground, not to the check after authentication", .timeLimit(.minutes(1)))
    func measuredFromForegroundStart() {
        let launchSourceManager = LaunchSourceManager()
        launchSourceManager.beginForeground(at: Self.now)
        let featureFlagger = MockFeatureFlagger()
        featureFlagger.enabledFeatureFlags = [.skipPromosOnQuickReturn]
        let privacyConfigurationManager = MockPrivacyConfigurationManager()
        privacyConfigurationManager.privacyConfig = MockPrivacyConfiguration()

        let policy = QuickReturnPromoPolicy(
            featureFlagger: featureFlagger,
            privacyConfigurationManager: privacyConfigurationManager,
            lastBackgroundDate: { Self.now.addingTimeInterval(-(29 * 60 + 55)) },
            now: { launchSourceManager.foregroundStartDate ?? Date() }
        )

        #expect(policy.isQuickReturn)
    }

    private func makePolicy(enabledFlags: [FeatureFlag],
                            timeAway: TimeInterval?,
                            json: String? = nil,
                            config: MockPrivacyConfiguration = MockPrivacyConfiguration()) -> QuickReturnPromoPolicy {
        let featureFlagger = MockFeatureFlagger()
        featureFlagger.enabledFeatureFlags = enabledFlags
        return makePolicy(featureFlagger: featureFlagger, timeAway: timeAway, json: json, config: config)
    }

    private func makePolicy(featureFlagger: MockFeatureFlagger,
                            timeAway: TimeInterval?,
                            json: String? = nil,
                            config: MockPrivacyConfiguration = MockPrivacyConfiguration()) -> QuickReturnPromoPolicy {

        if let json { config.subfeatureSettings = json }
        let privacyConfigurationManager = MockPrivacyConfigurationManager()
        privacyConfigurationManager.privacyConfig = config

        let lastBackgroundDate = timeAway.map { Self.now.addingTimeInterval(-$0) }
        return QuickReturnPromoPolicy(
            featureFlagger: featureFlagger,
            privacyConfigurationManager: privacyConfigurationManager,
            lastBackgroundDate: { lastBackgroundDate },
            now: { Self.now }
        )
    }
}
