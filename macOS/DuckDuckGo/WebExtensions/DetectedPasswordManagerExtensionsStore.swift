//
//  DetectedPasswordManagerExtensionsStore.swift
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
import FeatureFlags_macOS
import os.log
import Persistence
import PrivacyConfig
import WebExtensions

/// Remembers which password manager extensions were detected in other browsers during an import.
struct DetectedPasswordManagerExtensionsStore {

    private let key = "password-manager-promo-detected-extensions"
    private let keyValueStore: ThrowingKeyValueStoring
    private let featureFlagger: FeatureFlagger

    init(keyValueStore: ThrowingKeyValueStoring, featureFlagger: FeatureFlagger) {
        self.keyValueStore = keyValueStore
        self.featureFlagger = featureFlagger
    }

    /// The browser each extension was last detected in.
    var extensions: [ChromeWebStoreID: DataImport.Source] {
        var extensions: [ChromeWebStoreID: DataImport.Source] = [:]
        for (identifier, source) in storedExtensions {
            guard let identifier = ChromeWebStoreID(rawValue: identifier), let source = DataImport.Source(rawValue: source) else {
                continue
            }
            extensions[identifier] = source
        }
        return extensions
    }

    /// Adds to what earlier imports detected. An extension detected again keeps only the latest browser.
    /// Does nothing while the promos are off.
    func record(_ detected: Set<ChromeWebStoreID>, in source: DataImport.Source) {
        guard featureFlagger.isFeatureOn(.passwordManagerExtensionPromos) else { return }

        var stored = storedExtensions
        for identifier in detected {
            stored[identifier.rawValue] = source.rawValue
        }

        do {
            try keyValueStore.set(stored, forKey: key)
        } catch {
            Logger.webExtensions.error("Could not save the detected password manager extensions: \(error.localizedDescription)")
        }
    }

    /// Extension IDs mapped to the import source they were last detected in.
    private var storedExtensions: [String: String] {
        do {
            return try keyValueStore.object(forKey: key) as? [String: String] ?? [:]
        } catch {
            Logger.webExtensions.error("Could not read the detected password manager extensions: \(error.localizedDescription)")
            return [:]
        }
    }
}
