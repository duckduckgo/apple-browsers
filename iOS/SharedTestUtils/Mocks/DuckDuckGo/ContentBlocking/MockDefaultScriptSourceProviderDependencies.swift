//
//  MockDefaultScriptSourceProviderDependencies.swift
//  DuckDuckGo
//
//  Copyright © 2025 DuckDuckGo. All rights reserved.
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

@testable import DuckDuckGo
import AIChat
import AIChatTestingUtilities
import BrowserServicesKitTestsUtils
import Foundation
@_spi(Testing) import Persistence
import PrivacyConfig
import SegmentSkipPrefixList

extension DefaultScriptSourceProvider.Dependencies {

    static func makeMock() -> Self {
        Self(appSettings: AppSettingsMock(),
             sync: MockDDGSyncing(),
             privacyConfigurationManager: PrivacyConfigurationManagerMock(),
             contentBlockingManager: ContentBlockerRulesManagerMock(),
             fireproofing: MockFireproofing(),
             contentScopeExperimentsManager: MockContentScopeExperimentManager(),
             internalUserDecider: MockInternalUserDecider(),
             syncErrorHandler: CapturingAdapterErrorHandler(),
             webExtensionAvailability: nil,
             aiChatBonusOffer: AIChatBonusOfferDependencies(handler: MockAIChatBonusHandling(), messageLog: AIChatBonusMessageLog()),
             segmentSkipPrefixList: .makeMock())
    }

    static func makeMock(privacyConfig: PrivacyConfigurationManaging) -> Self {
        Self(appSettings: AppSettingsMock(),
             sync: MockDDGSyncing(),
             privacyConfigurationManager: privacyConfig,
             contentBlockingManager: ContentBlockerRulesManagerMock(),
             fireproofing: MockFireproofing(),
             contentScopeExperimentsManager: MockContentScopeExperimentManager(),
             internalUserDecider: MockInternalUserDecider(),
             syncErrorHandler: CapturingAdapterErrorHandler(),
             webExtensionAvailability: nil,
             aiChatBonusOffer: AIChatBonusOfferDependencies(handler: MockAIChatBonusHandling(), messageLog: AIChatBonusMessageLog()),
             segmentSkipPrefixList: .makeMock())
    }
}

extension SegmentSkipPrefixListManager {

    /// Disabled and never started: no list, no downloads.
    static func makeMock() -> SegmentSkipPrefixListManager {
        SegmentSkipPrefixListManager(directory: FileManager.default.temporaryDirectory,
                                     keyValueStore: InMemoryThrowingKeyValueStore(),
                                     isEnabled: { false })
    }
}
