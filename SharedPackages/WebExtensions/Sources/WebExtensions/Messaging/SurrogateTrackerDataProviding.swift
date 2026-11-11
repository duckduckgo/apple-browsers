//
//  SurrogateTrackerDataProviding.swift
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

import BrowserServicesKit
import Foundation

/// The surrogate rules of the tracker data set (TDS) the content blocker rules were compiled from.
public struct SurrogateTrackerData {
    /// Etag of the TDS.
    public let version: String
    /// The TDS subset with only the trackers that have surrogate rules, as JSON.
    public let json: String

    public init(version: String, json: String) {
        self.version = version
        self.json = json
    }
}

/// Supplies the embedded extension with the tracker data it builds its surrogate redirect rules from.
public protocol SurrogateTrackerDataProviding {
    var surrogateTrackerData: SurrogateTrackerData? { get }
}

/// Reads the surrogate tracker data from the current compiled content blocker rules,
/// so the extension uses the same TDS version as the native content blocker.
public struct CompiledRulesSurrogateTrackerDataProvider: SurrogateTrackerDataProviding {

    private let rulesSource: CompiledRuleListsSource

    public init(rulesSource: CompiledRuleListsSource) {
        self.rulesSource = rulesSource
    }

    public var surrogateTrackerData: SurrogateTrackerData? {
        // `encodedTrackerData` is already the surrogate-only subset (see `ContentBlockerRulesManager.extractSurrogates`).
        guard let rules = rulesSource.currentMainRules else { return nil }
        return SurrogateTrackerData(version: rules.etag, json: rules.encodedTrackerData)
    }
}
