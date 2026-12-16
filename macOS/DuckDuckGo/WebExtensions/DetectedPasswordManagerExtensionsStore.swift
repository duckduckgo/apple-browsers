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
import Foundation
import os.log
import Persistence
import PrivacyConfig
import WebExtensions

/// A password manager extension detected in another browser during an import.
struct DetectedPasswordManagerExtension: Codable, Equatable {
    let extensionID: ChromeWebStoreID
    let browser: DataImport.Source
}

/// Remembers which password manager extensions were detected in other browsers during an import.
struct DetectedPasswordManagerExtensionsStore {

    private let key = "password-manager-promo-detected-extensions"
    private let keyValueStore: ThrowingKeyValueStoring
    private let featureFlagger: FeatureFlagger

    init(keyValueStore: ThrowingKeyValueStoring, featureFlagger: FeatureFlagger) {
        self.keyValueStore = keyValueStore
        self.featureFlagger = featureFlagger
    }

    /// Most recently detected first, each with the browser it was last detected in.
    var extensions: [DetectedPasswordManagerExtension] {
        do {
            return try storedExtensions()
        } catch {
            Logger.webExtensions.error("Could not read the detected password manager extensions: \(error.localizedDescription)")
            return []
        }
    }

    /// Puts the detected extensions first. An extension detected again moves to the front with the latest browser.
    /// Does nothing while the promos are off.
    func record(_ detected: Set<ChromeWebStoreID>, in browser: DataImport.Source) {
        guard featureFlagger.isFeatureOn(.passwordManagerExtensionPromos) else { return }

        // A Set has no order, so the catalog order keeps each import's entries stable.
        let latest = ChromeWebStoreID.allCases.filter(detected.contains).map { DetectedPasswordManagerExtension(extensionID: $0, browser: browser) }

        do {
            let earlier = try storedExtensions().filter { !detected.contains($0.extensionID) }
            try keyValueStore.set(try JSONEncoder().encode(latest + earlier), forKey: key)
        } catch {
            Logger.webExtensions.error("Could not save the detected password manager extensions: \(error.localizedDescription)")
        }
    }

    /// Forgets every detected extension.
    func reset() {
        do {
            try keyValueStore.removeObject(forKey: key)
        } catch {
            Logger.webExtensions.error("Could not reset the detected password manager extensions: \(error.localizedDescription)")
        }
    }

    private func storedExtensions() throws -> [DetectedPasswordManagerExtension] {
        guard let data = try keyValueStore.object(forKey: key) as? Data else { return [] }
        let entries = try JSONSerialization.jsonObject(with: data) as? [Any] ?? []
        return entries.compactMap { try? JSONDecoder().decode(DetectedPasswordManagerExtension.self, from: JSONSerialization.data(withJSONObject: $0)) }
    }
}
