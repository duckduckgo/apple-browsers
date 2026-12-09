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

import BrowserServicesKit
import FeatureFlags_macOS
import os.log
import Persistence
import PrivacyConfig
import WebExtensions

enum PasswordManagerPromoOffer: Equatable {
    /// Offers to add the password manager the user already has in the given browser.
    case install(ChromeWebStoreListing, detectedIn: DataImport.Source)
    /// Points to the password manager extensions in the catalog.
    case discover
}

enum PasswordManagerPromoPlacement {
    /// Passwords settings and panel, where discovery stays for good.
    case passwords
    /// New Tab Page card and app menu item, where discovery can be dismissed.
    case elsewhere
}

/// Decides what to offer the user about password manager extensions, if anything.
@MainActor
struct PasswordManagerPromoOfferDecider {

    private let installDeclinedKey = "password-manager-promo-install-declined"
    private let discoverDismissedKey = "password-manager-promo-discover-dismissed"
    private let availability: WebExtensionAvailabilityProviding
    private let featureFlagger: FeatureFlagger
    private let webExtensionManager: () -> WebExtensionManaging?
    private let detectedExtensions: DetectedPasswordManagerExtensionsStore
    private let keyValueStore: ThrowingKeyValueStoring

    init(availability: WebExtensionAvailabilityProviding,
         featureFlagger: FeatureFlagger,
         webExtensionManager: @escaping () -> WebExtensionManaging?,
         detectedExtensions: DetectedPasswordManagerExtensionsStore,
         keyValueStore: ThrowingKeyValueStoring) {
        self.availability = availability
        self.featureFlagger = featureFlagger
        self.webExtensionManager = webExtensionManager
        self.detectedExtensions = detectedExtensions
        self.keyValueStore = keyValueStore
    }

    func decideOffer(for placement: PasswordManagerPromoPlacement) -> PasswordManagerPromoOffer? {
        guard
            availability.isExtensionManagementAvailable,
            featureFlagger.isFeatureOn(.passwordManagerExtensionPromos),
            #available(macOS 15.4, *),
            let store = webExtensionManager()?.chromeWebStore
        else {
            return nil
        }

        let passwordManagers = offeredPasswordManagers(in: store)
        guard !passwordManagers.isEmpty, !isPasswordManagerInstalled(in: store) else {
            return nil
        }

        if let (listing, source) = listingToInstall(among: passwordManagers) {
            return .install(listing, detectedIn: source)
        }

        return discoverOffer(for: placement)
    }

    /// The user chose Not Now: the install offer never comes back, and discovery takes its place.
    func declineInstall() {
        do {
            try keyValueStore.set(true, forKey: installDeclinedKey)
        } catch {
            Logger.webExtensions.error("Could not save the declined password manager install offer: \(error.localizedDescription)")
        }
    }

    /// The user dismissed discovery: it only stays where passwords are managed.
    func dismissDiscover() {
        do {
            try keyValueStore.set(true, forKey: discoverDismissedKey)
        } catch {
            Logger.webExtensions.error("Could not save the dismissed password manager discovery offer: \(error.localizedDescription)")
        }
    }
}

private extension PasswordManagerPromoOfferDecider {

    /// The password managers the catalog offers, in catalog order.
    @available(macOS 15.4, *)
    func offeredPasswordManagers(in store: ChromeWebStoreManaging) -> [(identifier: String, listing: ChromeWebStoreListing)] {
        store.catalogExtensionIDs.compactMap { identifier in
            guard let listing = store.catalogEntry(of: identifier).flatMap(store.listing(of:)), listing.isPasswordManager else {
                return nil
            }
            return (identifier, listing)
        }
    }

    /// Every known one counts: internal users can install some the catalog doesn't list.
    @available(macOS 15.4, *)
    func isPasswordManagerInstalled(in store: ChromeWebStoreManaging) -> Bool {
        ChromeWebStoreID.allCases.contains { store.status(for: $0.rawValue) == .installed }
    }

    /// The detected password manager to offer, the same in every placement until the user declines it.
    func listingToInstall(among passwordManagers: [(identifier: String, listing: ChromeWebStoreListing)]) -> (ChromeWebStoreListing, DataImport.Source)? {
        guard !isInstallDeclined else {
            return nil
        }
        let detected = detectedExtensions.extensions
        for passwordManager in passwordManagers {
            if let identifier = ChromeWebStoreID(rawValue: passwordManager.identifier), let source = detected[identifier] {
                return (passwordManager.listing, source)
            }
        }
        return nil
    }

    func discoverOffer(for placement: PasswordManagerPromoPlacement) -> PasswordManagerPromoOffer? {
        switch placement {
        case .passwords:
            return .discover
        case .elsewhere:
            return isDiscoverDismissed ? nil : .discover
        }
    }

    var isInstallDeclined: Bool {
        do {
            return try keyValueStore.object(forKey: installDeclinedKey) as? Bool ?? false
        } catch {
            Logger.webExtensions.error("Could not read the declined password manager install offer: \(error.localizedDescription)")
            return false
        }
    }

    var isDiscoverDismissed: Bool {
        do {
            return try keyValueStore.object(forKey: discoverDismissedKey) as? Bool ?? false
        } catch {
            Logger.webExtensions.error("Could not read the dismissed password manager discovery offer: \(error.localizedDescription)")
            return false
        }
    }
}

extension PasswordManagerPromoOfferDecider {

    static func makeDefault(availability: WebExtensionAvailabilityProviding,
                            featureFlagger: FeatureFlagger,
                            webExtensionManager: @escaping () -> WebExtensionManaging?,
                            keyValueStore: ThrowingKeyValueStoring) -> PasswordManagerPromoOfferDecider {
        PasswordManagerPromoOfferDecider(availability: availability,
                                         featureFlagger: featureFlagger,
                                         webExtensionManager: webExtensionManager,
                                         detectedExtensions: DetectedPasswordManagerExtensionsStore(keyValueStore: keyValueStore, featureFlagger: featureFlagger),
                                         keyValueStore: keyValueStore)
    }
}
