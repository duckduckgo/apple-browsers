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

import Core
import LinkPresentation
import UIKit

protocol FaviconImageFetching {
    func fetchLinkPresentationImage(forDomain domain: String, completion: @escaping (UIImage?) -> Void)
    /// Blocks until the image is loaded, so call it off the main thread.
    func fetchImage(from url: URL) -> UIImage?
}

final class DefaultFaviconImageFetcher: FaviconImageFetching {

    private let userAgentManager: UserAgentManaging
    private lazy var session = URLSession(configuration: .ephemeral)

    init(userAgentManager: UserAgentManaging = DefaultUserAgentManager.shared) {
        self.userAgentManager = userAgentManager
    }

    func fetchLinkPresentationImage(forDomain domain: String, completion: @escaping (UIImage?) -> Void) {
        guard let url = URL(string: "https://\(domain)") else {
            completion(nil)
            return
        }

        /// DuckDuckGo Privacy Browser uses built-in functionality from iOS to fetch the highest quality favicons for your bookmarks and favorites.
        /// This functionality uses a user agent that is different from other network requests made by the app in order to find the best favicon available.
        let metadataFetcher = LPMetadataProvider()
        metadataFetcher.startFetchingMetadata(for: URLRequest.userInitiated(url)) { metadata, metadataError in
            guard let iconProvider = metadata?.iconProvider, metadataError == nil else {
                completion(nil)
                return
            }

            iconProvider.loadObject(ofClass: UIImage.self) { potentialImage, _ in
                completion(potentialImage as? UIImage)
            }
        }
    }

    func fetchImage(from url: URL) -> UIImage? {
        var image: UIImage?
        var request = URLRequest.userInitiated(url)
        userAgentManager.update(request: &request, isDesktop: false)

        let group = DispatchGroup()
        group.enter()
        let task = session.dataTask(with: request) { data, _, _ in
            if let data = data {
                image = UIImage(data: data)
            }
            group.leave()
        }
        task.resume()
        _ = group.wait(timeout: .now() + 60.0)
        return image
    }

}
