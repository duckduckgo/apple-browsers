//
//  ContentBlockingService.swift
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

import AIChat
import BrowserServicesKit
import ContentBlocking
import Persistence
import PrivacyConfig
import SegmentSkipPrefixList
import BrowserPrivacy
import DDGSync
import WebExtensions

final class ContentBlockingService {

    public let common: ContentBlocking
    public let updating: ContentBlockingUpdating
    public let userScriptsDependencies: DefaultScriptSourceProvider.Dependencies
    public let segmentSkipPreferences: SegmentSkipPreferences
    public let duckAiNativeStorageHandler: DuckAiNativeStorageHandling?
    public let fireModeStorageController: FireModeNativeStorageController?
    public let adBlockingAvailability: AdBlockingAvailabilityProviding
    public var duckAiFireModeStorageHandler: DuckAiNativeStorageHandling? { fireModeStorageController }

    init(appSettings: AppSettings,
         contentBlocking: ContentBlocking,
         featureFlagger: FeatureFlagger,
         sync: DDGSyncing,
         fireproofing: Fireproofing,
         contentScopeExperimentsManager: ContentScopeExperimentsManaging,
         internalUserDecider: InternalUserDecider,
         syncErrorHandler: SyncErrorHandler,
         keyValueStore: ThrowingKeyValueStoring,
         segmentSkipPrefixList: SegmentSkipPrefixListManager,
         webExtensionAvailability: WebExtensionAvailabilityProviding? = nil,
         duckAiNativeStorageHandler: DuckAiNativeStorageHandling? = nil,
         fireModeStorageController: FireModeNativeStorageController? = nil,
         adBlockingAvailability: AdBlockingAvailabilityProviding,
         aiChatBonusOffer: AIChatBonusOfferDependencies,
         aiChatLocalModel: AIChatLocalModelDependencies? = nil,
         isBlankFrameOptimizationEnabled: Bool) {

        self.duckAiNativeStorageHandler = duckAiNativeStorageHandler
        self.fireModeStorageController = fireModeStorageController
        self.adBlockingAvailability = adBlockingAvailability
        common = contentBlocking

        userScriptsDependencies = DefaultScriptSourceProvider.Dependencies(appSettings: appSettings,
                                                                           sync: sync,
                                                                           privacyConfigurationManager: common.privacyConfigurationManager,
                                                                           contentBlockingManager: common.contentBlockingManager,
                                                                           fireproofing: fireproofing,
                                                                           contentScopeExperimentsManager: contentScopeExperimentsManager,
                                                                           internalUserDecider: internalUserDecider,
                                                                           syncErrorHandler: syncErrorHandler,
                                                                           webExtensionAvailability: webExtensionAvailability,
                                                                           aiChatBonusOffer: aiChatBonusOffer,
                                                                           aiChatLocalModel: aiChatLocalModel,
                                                                           segmentSkipPrefixList: segmentSkipPrefixList,
                                                                           isBlankFrameOptimizationEnabled: isBlankFrameOptimizationEnabled)

        segmentSkipPreferences = SegmentSkipPreferences(store: keyValueStore)
        updating = ContentBlockingUpdating(userScriptsDependencies: userScriptsDependencies,
                                           featureFlagger: featureFlagger,
                                           duckAiNativeStorageHandler: duckAiNativeStorageHandler,
                                           segmentSkipPreferences: segmentSkipPreferences)
    }
}
