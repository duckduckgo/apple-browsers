//
//  FaviconNetworkLoader.swift
//  DuckDuckGo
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

import UIKit

/// Loads favicons from the network so that repeated requests for a site don't turn into bursts of requests to it.
///
/// Loads with the same domain and favicon link share one network load. A source that gave no image is
/// skipped for a while, or until its failure is forgotten; one that could not be reached only briefly.
final class FaviconNetworkLoader {

    static let noImageRetryInterval: TimeInterval = 10 * 60
    static let unreachableRetryInterval: TimeInterval = 30

    private struct LoadKey: Hashable {
        let domain: String
        let preferredURL: URL?
    }

    private let sourcesProvider: FaviconSourcesProvider
    private let fetcher: FaviconImageFetching
    private let failures: RecentFaviconFailures
    private let fetchQueue: DispatchQueue
    private let minimumLinkPresentationWidth: CGFloat
    private let targetImageWidth: CGFloat
    private let loads = CallbackCoalescer<LoadKey, UIImage?>()

    init(sourcesProvider: FaviconSourcesProvider = DefaultFaviconSourcesProvider(),
         fetcher: FaviconImageFetching = DefaultFaviconImageFetcher(),
         failures: RecentFaviconFailures = RecentFaviconFailures(),
         fetchQueue: DispatchQueue = .global(qos: .background),
         minimumLinkPresentationWidth: CGFloat = Favicons.Constants.targetImageSizePoints,
         targetImageWidth: CGFloat = Favicons.Constants.targetImageSizePoints * UIScreen.main.scale) {
        self.sourcesProvider = sourcesProvider
        self.fetcher = fetcher
        self.failures = failures
        self.fetchQueue = fetchQueue
        self.minimumLinkPresentationWidth = minimumLinkPresentationWidth
        self.targetImageWidth = targetImageWidth
    }

    func loadImage(forDomain domain: String, preferredURL: URL?, completion: @escaping (UIImage?) -> Void) {
        loads.perform(key: LoadKey(domain: domain, preferredURL: preferredURL),
                      operation: { finish in self.loadFromNetwork(domain: domain, preferredURL: preferredURL, completion: finish) },
                      completion: completion)
    }

    func forgetFailures(forDomains domains: [String]) {
        failures.remove(forDomains: domains)
    }

    func forgetAllFailures() {
        failures.removeAll()
    }

    private func loadFromNetwork(domain: String, preferredURL: URL?, completion: @escaping (UIImage?) -> Void) {
        loadLinkPresentationImage(forDomain: domain) { image in
            if let image {
                completion(image)
                return
            }

            self.fetchQueue.async {
                completion(self.loadBestImage(fromTiers: self.imageSourceTiers(forDomain: domain, preferredURL: preferredURL),
                                              domain: domain))
            }
        }
    }

    private func loadLinkPresentationImage(forDomain domain: String, completion: @escaping (UIImage?) -> Void) {
        let source = FaviconSource.linkPresentation(domain: domain)
        guard !failures.contains(source) else {
            completion(nil)
            return
        }

        fetcher.fetchLinkPresentationImage(forDomain: domain) { result in
            switch result {
            case .image(let image) where image.size.width >= self.minimumLinkPresentationWidth:
                completion(image)
            case .image, .noImage:
                self.failures.record(source, forDomain: domain, retryAfter: Self.noImageRetryInterval)
                completion(nil)
            case .unreachable:
                self.failures.record(source, forDomain: domain, retryAfter: Self.unreachableRetryInterval)
                completion(nil)
            }
        }
    }

    /// Later tiers are only tried when no source in the earlier ones gave an image.
    private func imageSourceTiers(forDomain domain: String, preferredURL: URL?) -> [[URL]] {
        [
            [preferredURL, sourcesProvider.mainSource(forDomain: domain)].compactMap { $0 },
            sourcesProvider.additionalSources(forDomain: domain)
        ]
    }

    private func loadBestImage(fromTiers tiers: [[URL]], domain: String) -> UIImage? {
        for tier in tiers {
            if let image = loadBestImage(from: tier, domain: domain) {
                return image
            }
        }
        return nil
    }

    private func loadBestImage(from urls: [URL], domain: String) -> UIImage? {
        var bestImage: UIImage?
        for url in urls where !failures.contains(.image(url)) {
            guard let image = fetchImageRememberingMisses(from: url, domain: domain) else { continue }
            if (bestImage?.size.width ?? 0) < image.size.width {
                bestImage = image
                if image.size.width >= targetImageWidth {
                    break
                }
            }
        }
        return bestImage
    }

    private func fetchImageRememberingMisses(from url: URL, domain: String) -> UIImage? {
        switch fetcher.fetchImage(from: url) {
        case .image(let image):
            return image
        case .noImage:
            failures.record(.image(url), forDomain: domain, retryAfter: Self.noImageRetryInterval)
            return nil
        case .unreachable:
            failures.record(.image(url), forDomain: domain, retryAfter: Self.unreachableRetryInterval)
            return nil
        }
    }

}
