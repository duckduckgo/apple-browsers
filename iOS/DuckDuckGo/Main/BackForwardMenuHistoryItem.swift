//
//  BackForwardMenuHistoryItem.swift
//  DuckDuckGo
//
//  Copyright © 2022 DuckDuckGo. All rights reserved.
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

import DDGNavigation
import Foundation
import WebKit

struct BackForwardMenuHistoryItem {
    let backForwardItem: WKBackForwardListItem
    private let externalPDFURL: URL?

    init(backForwardItem: WKBackForwardListItem, tab: Tab? = nil) {
        self.backForwardItem = backForwardItem
        self.externalPDFURL = tab?.externalPDF(forContentURL: backForwardItem.safeURL)?.url
    }

    var title: String {
        externalPDFURL?.lastPathComponent ?? backForwardItem.title ?? ""
    }

    var sanitizedURLForDisplay: String {
        BackForwardMenuHistoryItemURLSanitizer.sanitizedURLForDisplay(externalPDFURL ?? backForwardItem.safeInitialURL ?? backForwardItem.safeURL)
    }
}

struct BackForwardMenuHistoryItemURLSanitizer {

    static func sanitizedURLForDisplay(_ url: URL?) -> String {
        guard let url else { return "" }
        guard let punyURL = URL(trimmedAddressBarString: url.absoluteString),
              let components = URLComponents(string: punyURL.absoluteString) else {
            return "\(url)"
        }

        var displayURL = punyURL.absoluteString

        if let scheme = components.scheme {
            displayURL = displayURL.replacingOccurrences(of: scheme, with: "")
        }

        displayURL = displayURL.dropping(prefix: "://")
        displayURL = displayURL.droppingWwwPrefix()
        displayURL = displayURL.dropping(suffix: "/")

        let maxSize = 25
        if displayURL.count > maxSize {
            displayURL = "\(String(displayURL.dropLast(displayURL.count - maxSize)))..."
        }

        return displayURL
    }
}
