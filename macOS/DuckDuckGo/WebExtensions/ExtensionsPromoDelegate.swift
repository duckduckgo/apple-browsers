//
//  ExtensionsPromoDelegate.swift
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

import Combine
import Foundation
import PixelKit

/// Runs a surface's extensions promo through the promo queue. It offers to add the password manager detected
/// in another browser, and points to the catalog when none was detected.
///
/// One instance per promo: it tracks a single showing, which stays pending while the user is elsewhere.
final class ExtensionsPromoDelegate: InternalPromoDelegate {

    private let decider: PasswordManagerPromoOfferDeciding
    private let offersDiscovery: Bool
    private let source: ExtensionsPromoSource
    private let pixelFiring: PixelKitFiring?
    // The decider is main-actor bound, while the promo queue reads eligibility on its own queue.
    private let offerSubject = CurrentValueSubject<PasswordManagerPromoOffer?, Never>(nil)
    private let isPromoActiveSubject = CurrentValueSubject<Bool, Never>(false)
    private var resultContinuation: CheckedContinuation<PromoResult, Never>?
    private var offerChangesCancellable: AnyCancellable?

    @MainActor
    init(decider: PasswordManagerPromoOfferDeciding,
         offersDiscovery: Bool = true,
         offerChanges: AnyPublisher<Void, Never>,
         source: ExtensionsPromoSource,
         pixelFiring: PixelKitFiring? = PixelKit.shared) {
        self.decider = decider
        self.offersDiscovery = offersDiscovery
        self.source = source
        self.pixelFiring = pixelFiring
        refreshOffer()

        offerChangesCancellable = offerChanges
            .receive(on: DispatchQueue.main)
            .sink { [weak self] in
                MainActor.assumeMainThread {
                    self?.refreshOffer()
                }
            }
    }

    // MARK: - Promo queue eligibility

    var isEligible: Bool {
        offerSubject.value != nil
    }

    var isEligiblePublisher: AnyPublisher<Bool, Never> {
        offerSubject
            .map { $0 != nil }
            .removeDuplicates()
            .eraseToAnyPublisher()
    }

    @MainActor
    func refreshOffer() {
        let wasEligible = isEligible
        var offer = decider.decideOffer()
        if offer == .discover, !offersDiscovery {
            offer = nil
        }
        offerSubject.send(offer)

        // The promo queue doesn't re-evaluate on its own when eligibility is gained.
        if isEligible, !wasEligible {
            NotificationCenter.default.post(name: .extensionsPromoBecameEligible, object: nil)
        }
    }

    // MARK: - Promo queue display

    @MainActor
    func show(history: PromoHistoryRecord, force: Bool) async -> PromoResult {
        finishShowing(with: .noChange)
        return await withCheckedContinuation { continuation in
            resultContinuation = continuation
            isPromoActiveSubject.send(true)
        }
    }

    @MainActor
    func hide() {
        finishShowing(with: .noChange)
    }

    /// The offer to render while the promo queue is showing the promo. Replays, so a surface that comes back gets it at once.
    var visibleOfferPublisher: AnyPublisher<PasswordManagerPromoOffer?, Never> {
        offerSubject
            .combineLatest(isPromoActiveSubject) { offer, isPromoActive in isPromoActive ? offer : nil }
            .removeDuplicates()
            .eraseToAnyPublisher()
    }

    /// - Parameter offer: What the surface shows, when it differs from the promo's offer.
    @MainActor
    func dismiss(_ offer: PasswordManagerPromoOffer? = nil) {
        if let offer = offer ?? visibleOffer {
            pixelFiring?.fire(WebExtensionPixel.promoDismissed(source: source, offer: offer), frequency: .dailyAndCount)
        }
        finishShowing(with: .ignored())
    }

    // MARK: - Pixels

    /// Call each time the surface puts the promo on screen.
    @MainActor
    func reportShown(_ offer: PasswordManagerPromoOffer? = nil) {
        guard let offer = offer ?? visibleOffer else { return }
        pixelFiring?.fire(WebExtensionPixel.promoShown(source: source, offer: offer), frequency: .dailyAndCount)
    }

    /// Call when the user follows the promo.
    @MainActor
    func reportClicked(_ offer: PasswordManagerPromoOffer? = nil) {
        guard let offer = offer ?? visibleOffer else { return }
        pixelFiring?.fire(WebExtensionPixel.promoClicked(source: source, offer: offer), frequency: .dailyAndCount)
    }

    private var visibleOffer: PasswordManagerPromoOffer? {
        isPromoActiveSubject.value ? offerSubject.value : nil
    }

    /// Ends the current showing, if any, and hands its result to the promo queue.
    @MainActor
    private func finishShowing(with result: PromoResult) {
        guard let continuation = resultContinuation else { return }
        resultContinuation = nil
        isPromoActiveSubject.send(false)
        continuation.resume(returning: result)
    }
}
