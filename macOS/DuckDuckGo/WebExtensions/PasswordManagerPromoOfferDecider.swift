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
import PrivacyConfig
import WebExtensions

enum PasswordManagerPromoOffer: Equatable {
    /// Offers to add a password manager detected in the source browser.
    case install(ChromeWebStoreListing, detectedIn: DataImport.Source)
    /// Points to the password manager extensions in the catalog.
    case discover
}

/// Decides what to offer the user about password manager extensions, if anything.
@MainActor
protocol PasswordManagerPromoOfferDeciding {
    func decideOffer() -> PasswordManagerPromoOffer?
}

@MainActor
struct PasswordManagerPromoOfferDecider: PasswordManagerPromoOfferDeciding {

    private let availability: WebExtensionAvailabilityProviding
    private let featureFlagger: FeatureFlagger
    private let webExtensionManager: () -> WebExtensionManaging?
    private let detectedExtensions: DetectedPasswordManagerExtensionsStore

    init(availability: WebExtensionAvailabilityProviding,
         featureFlagger: FeatureFlagger,
         webExtensionManager: @escaping () -> WebExtensionManaging?,
         detectedExtensions: DetectedPasswordManagerExtensionsStore) {
        self.availability = availability
        self.featureFlagger = featureFlagger
        self.webExtensionManager = webExtensionManager
        self.detectedExtensions = detectedExtensions
    }

    func decideOffer() -> PasswordManagerPromoOffer? {
        // Available?
        guard
            availability.isExtensionManagementAvailable,
            featureFlagger.isFeatureOn(.passwordManagerExtensionPromos),
            #available(macOS 15.4, *),
            let store = webExtensionManager()?.chromeWebStore
        else {
            return nil
        }

        let catalogPasswordManagerListings = offeredPasswordManagers(in: store)
        if catalogPasswordManagerListings.isEmpty {
            return nil
        }

        // Skip the promo if a password manager is already installed.
        if isPasswordManagerInstalled(in: store) {
            return nil
        }

        // Did we detect a Password Manager during an Import?
        let detectedBrowsers = detectedBrowsersByExtensionID()
        for (extensionID, listing) in catalogPasswordManagerListings {
            guard let browser = detectedBrowsers[extensionID] else { continue }
            return .install(listing, detectedIn: browser)
        }

        // Fall back to discovery in the catalog.
        return .discover
    }
}

private extension PasswordManagerPromoOfferDecider {

    /// The password managers the catalog offers, in catalog order.
    @available(macOS 15.4, *)
    func offeredPasswordManagers(in store: ChromeWebStoreManaging) -> [(extensionID: ChromeWebStoreID, listing: ChromeWebStoreListing)] {
        store.catalogExtensionIDs.compactMap { identifier in
            guard let extensionID = ChromeWebStoreID(rawValue: identifier),
                  let listing = store.catalogEntry(of: identifier).flatMap(store.listing(of:)),
                  listing.isPasswordManager else {
                return nil
            }
            return (extensionID, listing)
        }
    }

    /// Every known one counts: internal users can install some the catalog doesn't list.
    @available(macOS 15.4, *)
    func isPasswordManagerInstalled(in store: ChromeWebStoreManaging) -> Bool {
        ChromeWebStoreID.allCases.contains { store.status(for: $0.rawValue) == .installed }
    }

    func detectedBrowsersByExtensionID() -> [ChromeWebStoreID: DataImport.Source] {
        // Index oldest first so the latest browser wins for each extension.
        var browsers: [ChromeWebStoreID: DataImport.Source] = [:]
        for detection in detectedExtensions.extensions.reversed() {
            browsers[detection.extensionID] = detection.browser
        }

        return browsers
    }
}
