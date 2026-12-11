//
//  BenchmarkSiteLCPPixel.swift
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
import PixelKit

/// Navigation-to-LCP for a homepage load of one of the sites the macOS crossbench LCP benchmark measures,
/// so production LCP can be compared with it. The site itself is never sent.
enum BenchmarkSiteLCPPixel: PixelKit.Event {

    case largestContentfulPaint(milliseconds: Int)

    /// Keep aligned with `macOS/scripts/crossbench/wpr-sites.txt`.
    static let benchmarkSites: Set<String> = [
        "youtube.com",
        "wikipedia.org",
        "reddit.com",
        "amazon.com",
        "yelp.com",
        "weather.com",
        "yahoo.com",
        "apple.com",
        "fandom.com",
        "tripadvisor.com",
        "tiktok.com",
        "indeed.com",
        "spotify.com",
        "nih.gov",
        "espn.com",
        "walmart.com",
        "nytimes.com",
        "clevelandclinic.org",
        "ny.gov",
        "quora.com",
        "zillow.com",
        "mayoclinic.org",
    ]

    /// The bare domain, `www.`, and the `m.` mobile sites some benchmark sites serve phones.
    /// Other subdomains (e.g. `music.youtube.com`) aren't the homepage the benchmark loads.
    private static let homepageHostPrefixes = ["", "www.", "m."]

    /// True for the root path of a benchmark site, with any query string.
    static func isBenchmarkHomepage(_ url: URL) -> Bool {
        guard let scheme = url.scheme?.lowercased(), scheme == "https" || scheme == "http",
              let host = url.host?.lowercased(),
              url.path.isEmpty || url.path == "/" else { return false }

        return homepageHostPrefixes.contains { prefix in
            host.hasPrefix(prefix) && benchmarkSites.contains(String(host.dropFirst(prefix.count)))
        }
    }

    var name: String {
        switch self {
        case .largestContentfulPaint:
            return "site_loading_benchmark_lcp"
        }
    }

    var parameters: [String: String]? {
        switch self {
        case .largestContentfulPaint(let milliseconds):
            return ["largest_contentful_paint_ms": String(milliseconds)]
        }
    }

    var standardParameters: [PixelKitStandardParameter]? { [.pixelSource] }
}
