//
//  PasswordManagerPromoOfferDecider.swift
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
import os.log
import Persistence
import PrivacyConfig
import WebExtensions

/// What to offer the user about password manager extensions.
enum PasswordManagerPromoOffer: Equatable {
    /// Offers to add the password manager the user already has.
    case install(ChromeWebStoreListing)
    /// Points to the password manager extensions in the catalog.
    case discover
}

/// Decides what to offer the user about password manager extensions, if anything.
@MainActor
struct PasswordManagerPromoOfferDecider {

    private let installDeclinedKey = "password-manager-promo-install-declined"
    private let availability: WebExtensionAvailabilityProviding
    private let featureFlagger: FeatureFlagger
    private let webExtensionManager: () -> WebExtensionManaging?
    private let detectedExtensions: DetectedPasswordManagerExtensionsStore
    private let appDetector: PasswordManagerAppDetector
    private let keyValueStore: ThrowingKeyValueStoring

    init(availability: WebExtensionAvailabilityProviding,
         featureFlagger: FeatureFlagger,
         webExtensionManager: @escaping () -> WebExtensionManaging?,
         detectedExtensions: DetectedPasswordManagerExtensionsStore,
         appDetector: PasswordManagerAppDetector,
         keyValueStore: ThrowingKeyValueStoring) {
        self.availability = availability
        self.featureFlagger = featureFlagger
        self.webExtensionManager = webExtensionManager
        self.detectedExtensions = detectedExtensions
        self.appDetector = appDetector
        self.keyValueStore = keyValueStore
    }

    /// What to offer right now, or `nil` for nothing.
    func decideOffer() -> PasswordManagerPromoOffer? {
        guard
            availability.isExtensionManagementAvailable,
            featureFlagger.isFeatureOn(.passwordManagerExtensionPromos),
            #available(macOS 15.4, *),
            let store = webExtensionManager()?.chromeWebStore
        else {
            return nil
        }

        // The password managers the catalog offers, in catalog order.
        let passwordManagers = store.catalogExtensionIDs.compactMap { identifier -> (identifier: String, listing: ChromeWebStoreListing)? in
            guard let listing = store.catalogEntry(of: identifier).flatMap(store.listing(of:)), listing.isPasswordManager else {
                return nil
            }
            return (identifier, listing)
        }

        // Every known one counts: internal users can install some the catalog doesn't list.
        let isOneInstalled = ChromeWebStoreID.allCases.contains { store.status(for: $0.rawValue) == .installed }
        guard !passwordManagers.isEmpty, !isOneInstalled else {
            return nil
        }

        // After Not Now, the install offer never comes back.
        guard !isInstallDeclined else {
            return .discover
        }

        let firstOffered = { (detected: [ChromeWebStoreID]) in
            passwordManagers.first { detected.map(\.rawValue).contains($0.identifier) }?.listing
        }

        // An extension found in the user's browser says more about what they use than an installed app.
        let detected = firstOffered(Array(detectedExtensions.extensions))
            ?? firstOffered(appDetector.installedPasswordManagers().map(\.chromeWebStoreID))

        return detected.map(PasswordManagerPromoOffer.install) ?? .discover
    }

    /// The user chose Not Now: the install offer never comes back, and discovery takes its place.
    func declineInstall() {
        do {
            try keyValueStore.set(true, forKey: installDeclinedKey)
        } catch {
            Logger.webExtensions.error("Could not save the declined password manager install offer: \(error.localizedDescription)")
        }
    }

    private var isInstallDeclined: Bool {
        do {
            return try keyValueStore.object(forKey: installDeclinedKey) as? Bool ?? false
        } catch {
            Logger.webExtensions.error("Could not read the declined password manager install offer: \(error.localizedDescription)")
            return false
        }
    }
}
