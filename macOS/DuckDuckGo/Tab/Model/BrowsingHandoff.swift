//
//  BrowsingHandoff.swift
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

import AIChat
import Foundation
import PixelKit

/// Handoff of the page in the selected tab to the user's other Apple devices, and back.
enum BrowsingHandoff {

    /// The URL another device may open, or `nil` when the page must stay on this Mac:
    /// Fire Windows, Duck.ai, the New Tab Page, built-in pages and anything that isn't http or https.
    /// `NSUserActivity` raises an exception for any other scheme, so the check is also what keeps the app running.
    static func webpageURL(for content: Tab.TabContent, isBurner: Bool) -> URL? {
        guard !isBurner, case .url(let url, _, _) = content,
              ["http", "https"].contains(url.scheme?.lowercased()), !url.isDuckAIURL else { return nil }
        return url
    }

    /// The activity type DuckDuckGo advertises. Handoff only offers it to apps from the same team
    /// that declare it in `NSUserActivityTypes`, so it opens in DuckDuckGo on the other device.
    /// `NSUserActivityTypeBrowsingWeb` would open in that device's default browser instead.
    /// Devices without DuckDuckGo still open `webpageURL` in their default browser.
    static let activityType = "com.duckduckgo.handoff.browsing"

    /// The page another device handed off, or `nil` for any other activity.
    /// Accepts DuckDuckGo's own type and `NSUserActivityTypeBrowsingWeb`, which other browsers send
    /// when DuckDuckGo is the default browser. `NSUserActivity` only accepts http and https web page URLs.
    static func incomingURL(from activity: NSUserActivity) -> URL? {
        guard [activityType, NSUserActivityTypeBrowsingWeb].contains(activity.activityType) else { return nil }
        return activity.webpageURL
    }
}

enum BrowsingHandoffPixel: PixelKit.Event {
    var namePrefix: PixelKitNamePrefix { .none }

    /// A page handed off from another device opened in a tab.
    case pageOpened

    var name: String {
        switch self {
        case .pageOpened:
            return "browsing-handoff_page-opened_macos"
        }
    }

    var parameters: [String: String]? { nil }

    var standardParameters: [PixelKitStandardParameter]? { nil }
}
