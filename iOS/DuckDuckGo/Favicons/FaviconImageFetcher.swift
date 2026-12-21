//
//  FaviconImageFetcher.swift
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

import BrowserPrivacy
import LinkPresentation
import UIKit

enum FaviconFetchResult {
    case image(UIImage)
    /// The site answered without a usable image.
    case noImage
    /// The site could not be reached, so it's worth asking again later.
    case unreachable
}

protocol FaviconImageFetching {
    func fetchLinkPresentationImage(forDomain domain: String, completion: @escaping (FaviconFetchResult) -> Void)
    /// Blocks until the image is loaded, so call it off the main thread.
    func fetchImage(from url: URL) -> FaviconFetchResult
}

final class DefaultFaviconImageFetcher: FaviconImageFetching {

    private let userAgentManager: UserAgentManaging
    private let session = URLSession(configuration: .ephemeral)

    init(userAgentManager: UserAgentManaging = DefaultUserAgentManager.shared) {
        self.userAgentManager = userAgentManager
    }

    func fetchLinkPresentationImage(forDomain domain: String, completion: @escaping (FaviconFetchResult) -> Void) {
        guard let url = URL(string: "https://\(domain)") else {
            completion(.noImage)
            return
        }

        /// DuckDuckGo Privacy Browser uses built-in functionality from iOS to fetch the highest quality favicons for your bookmarks and favorites.
        /// This functionality uses a user agent that is different from other network requests made by the app in order to find the best favicon available.
        let metadataFetcher = LPMetadataProvider()
        metadataFetcher.startFetchingMetadata(for: URLRequest.userInitiated(url)) { metadata, metadataError in
            if let metadataError {
                completion(Self.isUnreachable(metadataError) ? .unreachable : .noImage)
                return
            }
            guard let iconProvider = metadata?.iconProvider else {
                completion(.noImage)
                return
            }

            iconProvider.loadObject(ofClass: UIImage.self) { potentialImage, _ in
                completion((potentialImage as? UIImage).map(FaviconFetchResult.image) ?? .noImage)
            }
        }
    }

    static func isUnreachable(_ metadataError: Error) -> Bool {
        switch (metadataError as? LPError)?.code {
        case .metadataFetchTimedOut, .metadataFetchCancelled:
            return true
        default:
            let underlyingError = (metadataError as NSError).userInfo[NSUnderlyingErrorKey] as? NSError
            return underlyingError?.domain == NSURLErrorDomain
        }
    }

    func fetchImage(from url: URL) -> FaviconFetchResult {
        var result = FaviconFetchResult.unreachable
        var request = URLRequest.userInitiated(url)
        userAgentManager.update(request: &request, isDesktop: false)

        let group = DispatchGroup()
        group.enter()
        let task = session.dataTask(with: request) { data, _, error in
            if error == nil {
                result = data.flatMap(UIImage.init(data:)).map(FaviconFetchResult.image) ?? .noImage
            }
            group.leave()
        }
        task.resume()
        if group.wait(timeout: .now() + 60.0) == .timedOut {
            task.cancel()
        }
        return result
    }

}
