//
//  WebExtensionTabURLFix.swift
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

/// Changes a URL that an extension opens in a new tab when the page expects the extension's Chrome
/// identifier and the extension wrote WebKit's `runtime.id` into it.
///
/// `runtime.id` stays WebKit's identifier, because the extension compares it with `sender.id` of
/// its own messages.
enum WebExtensionTabURLFix {

    /// The domain of Tampermonkey's website.
    private static let tampermonkeyDomain = "tampermonkey.net"

    /// The query item that carries Tampermonkey's short identifier.
    private static let tampermonkeyShortIdentifierItem = "ext"

    /// The number of letters and digits of the identifier that Tampermonkey sends.
    private static let tampermonkeyShortIdentifierLength = 4

    /// The URL to open in place of `url`.
    ///
    /// Tampermonkey opens `https://www.tampermonkey.net/installed.php?…&ext=<short id>` after it is
    /// installed, and `changelog.php` with the same item after an update. The short identifier is the
    /// first four letters and digits of `runtime.id`. The website shows a warning that the extension
    /// can be a fake copy when it does not know the short identifier. This puts the first four
    /// letters of the Chrome identifier in its place.
    ///
    /// Returns `url` when there is no Chrome identifier, or when `url` is not such a URL.
    static func url(_ url: URL, runtimeIdentifier: String, chromeIdentifier: String?) -> URL {
        guard let chromeIdentifier,
              url.scheme == "https",
              let host = url.host?.lowercased(),
              host == tampermonkeyDomain || host.hasSuffix("." + tampermonkeyDomain),
              var components = URLComponents(url: url, resolvingAgainstBaseURL: false),
              var queryItems = components.queryItems else {
            return url
        }

        let webKitShortIdentifier = tampermonkeyShortIdentifier(of: runtimeIdentifier)
        let chromeShortIdentifier = tampermonkeyShortIdentifier(of: chromeIdentifier)
        guard !webKitShortIdentifier.isEmpty, !chromeShortIdentifier.isEmpty else { return url }
        var isChanged = false
        for index in queryItems.indices
        where queryItems[index].name == tampermonkeyShortIdentifierItem && queryItems[index].value == webKitShortIdentifier {
            queryItems[index].value = chromeShortIdentifier
            isChanged = true
        }
        guard isChanged else { return url }

        components.queryItems = queryItems
        return components.url ?? url
    }

    /// Tampermonkey's `short_id`: the first four letters and digits of the identifier.
    private static func tampermonkeyShortIdentifier(of identifier: String) -> String {
        String(identifier.filter { $0.isASCII && ($0.isLetter || $0.isNumber) }.prefix(tampermonkeyShortIdentifierLength))
    }
}
