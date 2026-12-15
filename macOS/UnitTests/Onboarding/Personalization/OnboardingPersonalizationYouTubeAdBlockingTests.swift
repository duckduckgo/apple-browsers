//
//  OnboardingPersonalizationYouTubeAdBlockingTests.swift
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
import Persistence
import Testing
@testable import DuckDuckGo_Privacy_Browser

@MainActor
@Suite("Onboarding personalization – YouTube ad blocking")
struct OnboardingPersonalizationYouTubeAdBlockingTests {

    private let defaults: UserDefaults

    init() {
        let suiteName = "OnboardingPersonalizationYouTubeAdBlockingTests-\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suiteName)!
        defaults.removePersistentDomain(forName: suiteName)
    }

    @available(macOS 13, *)
    @Test("Setting it saves the choice and tells the app to update the extension", .timeLimit(.minutes(1)), arguments: [true, false])
    func settingItSavesAndNotifies(enabled: Bool) {
        let settings: any KeyedStoring<YouTubeAdBlockingSettings> = defaults.keyedStoring()
        let sut = YouTubeAdBlockingPreferences(settings: settings)
        sut.youTubeAdBlockingEnabled = !enabled
        var notificationCount = 0
        let observer = NotificationCenter.default.addObserver(
            forName: YouTubeAdBlockingPreferences.youTubeAdBlockingEnabledDidChangeNotification, object: nil, queue: nil
        ) { _ in notificationCount += 1 }
        defer { NotificationCenter.default.removeObserver(observer) }

        sut.isYouTubeAdBlockingEnabled = enabled

        #expect(sut.isYouTubeAdBlockingEnabled == enabled)
        #expect(settings.youTubeAdBlockingEnabled == enabled)
        #expect(notificationCount == 1)
    }
}
