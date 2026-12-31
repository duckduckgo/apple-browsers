//
//  LocalModelService.swift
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

import AIChat
import AppKitExtensions
import Combine
import FeatureFlags_macOS
import Foundation
import PrivacyConfig

extension AIChatLocalModelService {

    /// - Parameters:
    ///   - downloadableModel: Nil offers only Apple Intelligence.
    ///   - autoOptInDefaults: Where the one-time automatic opt-in remembers it ran. Nil turns it off.
    ///   - isAIFeaturesOn: The Duck.ai switch in Settings, and `aiFeaturesUpdates` its changes. The
    ///     automatic opt-in waits while it's off.
    convenience init(featureFlagger: FeatureFlagger,
                     storage: AIChatPreferencesStorage = DefaultAIChatPreferencesStorage(),
                     engine: AIChatLocalModelEngine = AppleFoundationModelEngine(),
                     downloadableModel: AIChatDownloadableLocalModel? = nil,
                     engineOverride: LocalModelEngineOverridePersistor = LocalModelEngineOverridePersistor(),
                     notificationCenter: NotificationCenter = .default,
                     instrumentation: AIChatLocalModelInstrumentation = LocalModelPixelInstrumentation(),
                     autoOptInDefaults: UserDefaults? = nil,
                     isAIFeaturesOn: @escaping () -> Bool = { true },
                     aiFeaturesUpdates: AnyPublisher<Void, Never> = Empty().eraseToAnyPublisher()) {
        self.init(isFeatureFlagOn: { featureFlagger.isFeatureOn(.aiChatLocalModels) },
                  featureFlagUpdates: featureFlagger.updatesPublisher,
                  storage: storage,
                  engine: engine,
                  downloadableModel: downloadableModel,
                  engineOverride: { engineOverride.current.engineKind },
                  engineOverrideUpdates: engineOverride.updates,
                  notificationCenter: notificationCenter,
                  instrumentation: instrumentation,
                  isAutoOptInFlagOn: { featureFlagger.isFeatureOn(.aiChatLocalModelsAutoOptIn) },
                  autoOptInDefaults: autoOptInDefaults,
                  isAIFeaturesOn: isAIFeaturesOn,
                  aiFeaturesUpdates: aiFeaturesUpdates)
    }
}

extension AIChatDownloadableLocalModel {

    /// The model for Macs without Apple Intelligence: the one remote config names, or Gemma 4 E2B,
    /// on the llama.cpp framework the app bundles.
    @MainActor
    static func llamaCpp(privacyConfigurationManager: PrivacyConfigurationManaging) -> AIChatDownloadableLocalModel {
        let settings = privacyConfigurationManager.privacyConfig.settings(for: AIChatSubfeature.localModels)
        let spec = AIChatLocalModelSpec.fromRemoteSettings(settings) ?? .gemma4E2B
        let directory = URL.sandboxApplicationSupportURL.appendingPathComponent("LocalModels/LlamaCpp", isDirectory: true)
        let engine = AIChatLlamaEngine(model: spec.info, runtime: BundledLlamaRuntime()) {
            AIChatLocalModelDownloader.installedFileURL(in: directory, spec: spec)
        }
        return AIChatDownloadableLocalModel(engine: engine,
                                            installer: AIChatLocalModelDownloader(spec: spec,
                                                                                  directory: directory,
                                                                                  instrumentation: LocalModelPixelInstrumentation()))
    }
}
