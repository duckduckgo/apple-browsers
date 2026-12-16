//
//  FaviconNetworkLoaderTests.swift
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

import Foundation
import Testing
import UIKit
@testable import DuckDuckGo

@Suite("Favicon network loader")
final class FaviconNetworkLoaderTests {

    private let domain = "example.com"
    private let pageFavicon = URL(string: "https://example.com/static/icon.png")!
    private let cdnFavicon = URL(string: "https://cdn.example.net/icon.png")!
    private let appleTouchIcon = URL(string: "https://example.com/apple-touch-icon.png")!
    private let faviconIco = URL(string: "https://example.com/favicon.ico")!

    private var currentDate = Date(timeIntervalSince1970: 1_000_000)
    private let fetcher = MockFaviconImageFetcher()
    private lazy var loader = FaviconNetworkLoader(
        sourcesProvider: DefaultFaviconSourcesProvider(),
        fetcher: fetcher,
        failures: RecentFaviconFailures(now: { [unowned self] in self.currentDate }),
        targetImageWidth: 128
    )

    @available(iOS 16, macOS 13, *)
    @Test("Loads requested while one is in flight share its network requests and result", .timeLimit(.minutes(1)))
    func concurrentLoadsShareOneNetworkLoad() async {
        let image = Self.image(width: 32)
        fetcher.holdsLinkPresentation = true
        fetcher.images[faviconIco] = image

        let results = await load(times: 3, preferredURL: pageFavicon) {
            self.fetcher.releaseLinkPresentation(with: .noImage)
        }

        #expect(results.count == 3)
        #expect(results.allSatisfy { $0 === image })
        #expect(fetcher.linkPresentationRequests == [domain])
        #expect(fetcher.imageRequests == [pageFavicon, appleTouchIcon, faviconIco])
    }

    @available(iOS 16, macOS 13, *)
    @Test("Sources that failed are not requested again before the retry interval passes", .timeLimit(.minutes(1)))
    func failedSourcesAreNotRequestedAgain() async {
        _ = await load(preferredURL: pageFavicon)
        fetcher.resetRequests()

        let image = await load(preferredURL: pageFavicon)

        #expect(image == nil)
        #expect(fetcher.linkPresentationRequests.isEmpty)
        #expect(fetcher.imageRequests.isEmpty)
    }

    @available(iOS 16, macOS 13, *)
    @Test("A favicon link found after earlier failures is still requested, alone", .timeLimit(.minutes(1)))
    func newFaviconLinkIsRequestedAfterFailures() async {
        let image = Self.image(width: 32)
        _ = await load(preferredURL: nil)
        fetcher.resetRequests()
        fetcher.images[pageFavicon] = image

        let result = await load(preferredURL: pageFavicon)

        #expect(result === image)
        #expect(fetcher.linkPresentationRequests.isEmpty)
        #expect(fetcher.imageRequests == [pageFavicon])
    }

    @available(iOS 16, macOS 13, *)
    @Test("Sources are requested again once the retry interval passes", .timeLimit(.minutes(1)))
    func failuresExpire() async {
        _ = await load(preferredURL: pageFavicon)
        fetcher.resetRequests()

        currentDate += FaviconNetworkLoader.noImageRetryInterval
        _ = await load(preferredURL: pageFavicon)

        #expect(fetcher.linkPresentationRequests == [domain])
        #expect(fetcher.imageRequests == [pageFavicon, appleTouchIcon, faviconIco])
    }

    @available(iOS 16, macOS 13, *)
    @Test("Forgetting a domain's failures includes favicons hosted elsewhere", .timeLimit(.minutes(1)))
    func forgettingDomainFailures() async {
        _ = await load(preferredURL: cdnFavicon)
        _ = await load(domain: "other.example", preferredURL: nil)
        fetcher.resetRequests()

        loader.forgetFailures(forDomains: [domain])
        _ = await load(preferredURL: cdnFavicon)
        _ = await load(domain: "other.example", preferredURL: nil)

        #expect(fetcher.linkPresentationRequests == [domain])
        #expect(fetcher.imageRequests == [cdnFavicon, appleTouchIcon, faviconIco])
    }

    @available(iOS 16, macOS 13, *)
    @Test("Forgetting all failures lets every source be requested again", .timeLimit(.minutes(1)))
    func forgettingAllFailures() async {
        _ = await load(preferredURL: pageFavicon)
        fetcher.resetRequests()

        loader.forgetAllFailures()
        _ = await load(preferredURL: pageFavicon)

        #expect(fetcher.linkPresentationRequests == [domain])
        #expect(fetcher.imageRequests == [pageFavicon, appleTouchIcon, faviconIco])
    }

    @available(iOS 16, macOS 13, *)
    @Test("A large enough Link Presentation icon is used without requesting other sources", .timeLimit(.minutes(1)))
    func linkPresentationIconIsUsed() async {
        let image = Self.image(width: 64)
        fetcher.linkPresentationResult = .image(image)

        let result = await load(preferredURL: pageFavicon)

        #expect(result === image)
        #expect(fetcher.imageRequests.isEmpty)
    }

    @available(iOS 16, macOS 13, *)
    @Test("The largest image wins, and loading stops once one reaches the target width", .timeLimit(.minutes(1)))
    func largestImageWins() async {
        let small = Self.image(width: 16)
        let large = Self.image(width: 128)
        fetcher.images[pageFavicon] = small
        fetcher.images[appleTouchIcon] = large
        fetcher.images[faviconIco] = Self.image(width: 256)

        let result = await load(preferredURL: pageFavicon)

        #expect(result === large)
        #expect(fetcher.imageRequests == [pageFavicon, appleTouchIcon])
    }

    @available(iOS 16, macOS 13, *)
    @Test("Sources that could not be reached are requested again after a short wait", .timeLimit(.minutes(1)))
    func unreachableSourcesAreRetriedSoon() async {
        fetcher.linkPresentationResult = .unreachable
        fetcher.unreachableURLs = [pageFavicon]
        _ = await load(preferredURL: pageFavicon)
        fetcher.resetRequests()

        _ = await load(preferredURL: pageFavicon)
        #expect(fetcher.linkPresentationRequests.isEmpty)
        #expect(fetcher.imageRequests.isEmpty)

        currentDate += FaviconNetworkLoader.unreachableRetryInterval
        _ = await load(preferredURL: pageFavicon)
        #expect(fetcher.linkPresentationRequests == [domain])
        #expect(fetcher.imageRequests == [pageFavicon])
    }

    @available(iOS 16, macOS 13, *)
    @Test("A load that is running when failures are forgotten does not record its failures", .timeLimit(.minutes(1)))
    func loadRunningWhileFailuresAreForgottenRecordsNothing() async {
        fetcher.holdsLinkPresentation = true
        _ = await load(times: 1, preferredURL: pageFavicon) {
            self.loader.forgetAllFailures()
            self.fetcher.releaseLinkPresentation(with: .noImage)
        }
        fetcher.holdsLinkPresentation = false
        fetcher.resetRequests()

        _ = await load(preferredURL: pageFavicon)

        #expect(fetcher.linkPresentationRequests == [domain])
        #expect(fetcher.imageRequests == [pageFavicon, appleTouchIcon, faviconIco])
    }

    // MARK: - Helpers

    private func load(domain: String? = nil, preferredURL: URL?) async -> UIImage? {
        await load(times: 1, domain: domain, preferredURL: preferredURL).first ?? nil
    }

    private func load(times: Int,
                      domain: String? = nil,
                      preferredURL: URL?,
                      afterStarting: () -> Void = {}) async -> [UIImage?] {
        let group = DispatchGroup()
        let results = LockedResults()
        for _ in 0..<times {
            group.enter()
            loader.loadImage(forDomain: domain ?? self.domain, preferredURL: preferredURL) { image in
                results.append(image)
                group.leave()
            }
        }
        afterStarting()
        await withCheckedContinuation { continuation in
            group.notify(queue: .global()) { continuation.resume() }
        }
        return results.values
    }

    private static func image(width: CGFloat) -> UIImage {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        return UIGraphicsImageRenderer(size: CGSize(width: width, height: width), format: format).image { _ in }
    }

}

private final class LockedResults: @unchecked Sendable {
    private let lock = NSLock()
    private var storage: [UIImage?] = []

    var values: [UIImage?] {
        lock.lock(); defer { lock.unlock() }
        return storage
    }

    func append(_ image: UIImage?) {
        lock.lock(); defer { lock.unlock() }
        storage.append(image)
    }
}

private final class MockFaviconImageFetcher: FaviconImageFetching, @unchecked Sendable {
    private let lock = NSLock()
    private var heldLinkPresentationCompletions: [(FaviconFetchResult) -> Void] = []
    private var recordedLinkPresentationRequests: [String] = []
    private var recordedImageRequests: [URL] = []

    var holdsLinkPresentation = false
    var linkPresentationResult = FaviconFetchResult.noImage
    var images: [URL: UIImage] = [:]
    var unreachableURLs: Set<URL> = []

    var linkPresentationRequests: [String] {
        lock.lock(); defer { lock.unlock() }
        return recordedLinkPresentationRequests
    }

    var imageRequests: [URL] {
        lock.lock(); defer { lock.unlock() }
        return recordedImageRequests
    }

    func resetRequests() {
        lock.lock(); defer { lock.unlock() }
        recordedLinkPresentationRequests = []
        recordedImageRequests = []
    }

    func releaseLinkPresentation(with result: FaviconFetchResult) {
        lock.lock()
        let completions = heldLinkPresentationCompletions
        heldLinkPresentationCompletions = []
        lock.unlock()
        completions.forEach { $0(result) }
    }

    func fetchLinkPresentationImage(forDomain domain: String, completion: @escaping (FaviconFetchResult) -> Void) {
        lock.lock()
        recordedLinkPresentationRequests.append(domain)
        if holdsLinkPresentation {
            heldLinkPresentationCompletions.append(completion)
            lock.unlock()
            return
        }
        let result = linkPresentationResult
        lock.unlock()
        completion(result)
    }

    func fetchImage(from url: URL) -> FaviconFetchResult {
        lock.lock(); defer { lock.unlock() }
        recordedImageRequests.append(url)
        guard !unreachableURLs.contains(url) else { return .unreachable }
        return images[url].map(FaviconFetchResult.image) ?? .noImage
    }
}
