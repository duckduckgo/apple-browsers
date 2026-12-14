//
//  ContentScopeScriptSources.swift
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
import PrivacyConfig
import TrackerRadarKit

/// The page-world and isolated Content Scope Scripts sources that every tab of one content-blocking update shares.
///
/// Each source is generated once, on first use or when `build()` is called, from any thread. Call `build()` where the
/// update is assembled, off the main thread, so that no tab generates them.
public final class ContentScopeScriptSources: @unchecked Sendable {

    public typealias FailureHandler = (Error) -> Never
    /// Wraps the generator of a script's configuration, to change the configuration it embeds.
    public typealias ConfigPatch = (CustomisedPrivacyConfigurationJSONGenerating) -> CustomisedPrivacyConfigurationJSONGenerating

    private let privacyConfigurationManager: PrivacyConfigurationManaging
    private let properties: ContentScopeProperties
    private let surrogateTrackerData: TrackerData?
    private let disableScriptSurrogateInjection: Bool
    private let contentScopeExcludedFeatures: [String]
    private let contentScopeIsolatedExcludedFeatures: [String]
    private let contentScopeIsolatedConfigPatch: ConfigPatch?
    private let isBlankFrameOptimized: Bool
    private let onFailure: FailureHandler

    private let lock = NSLock()
    private var builtContentScope: ContentScopeScriptSource?
    private var builtContentScopeIsolated: ContentScopeScriptSource?

    /// - Parameters:
    ///   - contentScopeExcludedFeatures: Features left out of the page-world script's configuration.
    ///   - disableScriptSurrogateInjection: Whether the page-world script leaves surrogate injection to the embedded web extension.
    ///   - contentScopeIsolatedExcludedFeatures: Features left out of the isolated script's configuration.
    ///   - contentScopeIsolatedConfigPatch: Changes the isolated script's configuration, for features the app turns on or off itself.
    ///     It runs where the source is generated, so it must be safe to call off the main thread and should not read state that
    ///     changes within an update.
    ///   - isBlankFrameOptimized: Whether the isolated script uses its blank-frame-optimized bundle.
    ///   - onFailure: Called when a bundle can't be loaded, which leaves the browser without protections.
    public init(privacyConfigurationManager: PrivacyConfigurationManaging,
                properties: ContentScopeProperties,
                surrogateTrackerData: TrackerData?,
                disableScriptSurrogateInjection: Bool = false,
                contentScopeExcludedFeatures: [String],
                contentScopeIsolatedExcludedFeatures: [String] = ContentScopePrivacyConfigurationJSONGenerator.defaultExcludedFeatures,
                contentScopeIsolatedConfigPatch: ConfigPatch? = nil,
                isBlankFrameOptimized: Bool = false,
                onFailure: @escaping FailureHandler) {
        self.privacyConfigurationManager = privacyConfigurationManager
        self.properties = properties
        self.surrogateTrackerData = surrogateTrackerData
        self.disableScriptSurrogateInjection = disableScriptSurrogateInjection
        self.contentScopeExcludedFeatures = contentScopeExcludedFeatures
        self.contentScopeIsolatedExcludedFeatures = contentScopeIsolatedExcludedFeatures
        self.contentScopeIsolatedConfigPatch = contentScopeIsolatedConfigPatch
        self.isBlankFrameOptimized = isBlankFrameOptimized
        self.onFailure = onFailure
    }

    public var contentScope: ContentScopeScriptSource {
        lock.withLock {
            if let builtContentScope { return builtContentScope }
            let source = makeSource(scriptContext: .contentScope(surrogateTrackerData: surrogateTrackerData,
                                                                 disableScriptSurrogateInjection: disableScriptSurrogateInjection),
                                    excludedFeatures: contentScopeExcludedFeatures)
            builtContentScope = source
            return source
        }
    }

    public var contentScopeIsolated: ContentScopeScriptSource {
        lock.withLock {
            if let builtContentScopeIsolated { return builtContentScopeIsolated }
            let source = makeSource(scriptContext: .contentScopeIsolated,
                                    excludedFeatures: contentScopeIsolatedExcludedFeatures,
                                    configPatch: contentScopeIsolatedConfigPatch,
                                    isBlankFrameOptimized: isBlankFrameOptimized)
            builtContentScopeIsolated = source
            return source
        }
    }

    /// Generates both sources and wraps them for injection on the calling thread, which should not be the main thread.
    public func build() {
        contentScope.prepareForInjection()
        contentScopeIsolated.prepareForInjection()
    }

    private func makeSource(scriptContext: ContentScopeScriptContext,
                            excludedFeatures: [String],
                            configPatch: ConfigPatch? = nil,
                            isBlankFrameOptimized: Bool = false) -> ContentScopeScriptSource {
        do {
            let baseGenerator = ContentScopePrivacyConfigurationJSONGenerator(privacyConfigurationManager: privacyConfigurationManager,
                                                                              excludedFeatures: excludedFeatures)
            let generator = configPatch?(baseGenerator) ?? baseGenerator
            return try ContentScopeScriptSource(privacyConfigurationManager: privacyConfigurationManager,
                                                properties: properties,
                                                scriptContext: scriptContext,
                                                privacyConfigurationJSONGenerator: generator,
                                                isBlankFrameOptimized: isBlankFrameOptimized)
        } catch {
            onFailure(error)
        }
    }
}
