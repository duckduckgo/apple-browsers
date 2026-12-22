//
//  AIChatNativeSettingsLayoutTests.swift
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

import FeatureFlags_macOS
import PrivacyConfig
import Testing
@testable import DuckDuckGo_Privacy_Browser

@MainActor
@Suite("AI Features layout")
final class AIChatNativeSettingsLayoutTests {

    private let featureFlagger = MockFeatureFlagger(featuresStub: [:])

    @available(iOS 16, macOS 13, *)
    @Test("The new layout follows the flag while the pane's model lives", .timeLimit(.minutes(1)))
    func followsTheFlag() {
        let preferences = AIChatPreferences(storage: MockAIChatPreferencesStorage(),
                                            aiChatMenuConfiguration: MockAIChatConfig(),
                                            windowControllersManager: WindowControllersManagerMock(),
                                            featureFlagger: featureFlagger)
        #expect(!preferences.isNativeSettingsLayout)

        featureFlagger.featuresStub = [FeatureFlag.aiChatNativeSettings.rawValue: true]
        #expect(preferences.isNativeSettingsLayout)

        featureFlagger.featuresStub = [:]
        #expect(!preferences.isNativeSettingsLayout)
    }
}
