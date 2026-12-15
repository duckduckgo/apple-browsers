//
//  PasswordManagerPromoSuggestionViewModel.swift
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
import Combine
import Foundation
import Suggestions
import WebExtensions

/// A password manager to promote above the address bar suggestions.
struct PasswordManagerAddressBarOffer: Equatable {
    let listing: ChromeWebStoreListing
    /// The imported browser it was detected in, if any.
    let detectedIn: DataImport.Source?
}

/// Decides which password manager the promo row above the address bar suggestions offers, while the promo queue is showing the promo.
final class PasswordManagerPromoSuggestionViewModel {

    private let extensionsPromo: ExtensionsPromoDelegate
    private let matcher: PasswordManagerSuggestionMatcher
    private let offerSubject = CurrentValueSubject<PasswordManagerAddressBarOffer?, Never>(nil)
    /// The extensions promo's offer while the promo queue is showing it.
    private var visibleExtensionsPromoOffer: PasswordManagerPromoOffer?
    private var query: String?
    private var result: SuggestionResult?
    private var extensionsPromoCancellable: AnyCancellable?

    init(extensionsPromo: ExtensionsPromoDelegate, matcher: PasswordManagerSuggestionMatcher) {
        self.extensionsPromo = extensionsPromo
        self.matcher = matcher

        extensionsPromoCancellable = extensionsPromo.visibleOfferPublisher
            .sink { [weak self] offer in
                self?.visibleExtensionsPromoOffer = offer
                self?.updateOffer()
            }
    }

    var offerPublisher: AnyPublisher<PasswordManagerAddressBarOffer?, Never> {
        offerSubject.removeDuplicates().eraseToAnyPublisher()
    }

    func update(query: String?, result: SuggestionResult?) {
        self.query = query
        self.result = result
        updateOffer()
    }

    @MainActor
    func dismiss() {
        extensionsPromo.dismiss()
    }
}

private extension PasswordManagerPromoSuggestionViewModel {

    func updateOffer() {
        MainActor.assumeMainThread {
            offerSubject.send(matchedOffer())
        }
    }

    /// Nil, without matching, unless the extensions promo is showing.
    @MainActor
    func matchedOffer() -> PasswordManagerAddressBarOffer? {
        guard let visibleExtensionsPromoOffer, let result, let query,
              let listing = matcher.match(query: query, in: result) else { return nil }

        if case .install(listing, let browser) = visibleExtensionsPromoOffer {
            return PasswordManagerAddressBarOffer(listing: listing, detectedIn: browser)
        }
        return PasswordManagerAddressBarOffer(listing: listing, detectedIn: nil)
    }
}
