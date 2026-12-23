//
//  ExtensionTrackerDataProviding.swift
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

/// Trackers from the tracker data set (TDS) that native hands to the embedded extension, which builds
/// declarativeNetRequest rules from them. Which of their rules the extension enforces is decided extension-side.
public struct ExtensionTrackerData {
    /// Etag of the TDS.
    public let version: String
    /// The TDS subset, in the TDS format, as JSON.
    public let json: String

    public init(version: String, json: String) {
        self.version = version
        self.json = json
    }
}

/// Supplies the embedded extension with the tracker data it builds its declarativeNetRequest rules from.
public protocol ExtensionTrackerDataProviding {
    var extensionTrackerData: ExtensionTrackerData? { get }
}

/// Reads the extension's tracker data from the current compiled content blocker rules,
/// so the extension uses the same TDS version as the native content blocker.
public struct CompiledRulesExtensionTrackerDataProvider: ExtensionTrackerDataProviding {

    private let rulesSource: CompiledRuleListsSource

    public init(rulesSource: CompiledRuleListsSource) {
        self.rulesSource = rulesSource
    }

    public var extensionTrackerData: ExtensionTrackerData? {
        // Borrows `encodedTrackerData`, the surrogate subset also injected into C-S-S
        // (see `ContentBlockerRulesManager.extractSurrogates`). Handing over other trackers needs its own extraction.
        guard let rules = rulesSource.currentMainRules else { return nil }
        return ExtensionTrackerData(version: rules.etag, json: rules.encodedTrackerData)
    }
}
