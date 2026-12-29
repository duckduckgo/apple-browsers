//
//  PageContextExtractionOutcome.swift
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

public enum PageContextExtractionOutcome: Equatable {

    public enum FailureReason: String, Equatable, Sendable {
        case emptyContent = "empty_content"
        case deserializeFailed = "deserialize_failed"
        case scriptError = "script_error"
        case timeout
        case noWebView = "no_webview"
        case postFailed = "post_failed"
        case tabEvicted = "tab_evicted"
        /// A document tab (PDF) whose bytes couldn't be read out of the web view.
        case documentUnavailable = "document_unavailable"
        /// A linked page whose load failed a TLS certificate check.
        case certificateError = "certificate_error"
        /// A linked page whose load answered with an HTTP error status.
        case httpError = "http_error"
        /// A linked page whose load failed for any other reason.
        case navigationFailed = "navigation_failed"
        /// A linked page whose load redirected somewhere extraction may not follow.
        case redirectBlocked = "redirect_blocked"
        /// A linked page whose URL extraction can't load.
        case unsupportedURL = "unsupported_url"
    }

    case success
    case failure(FailureReason)
    case prevented(String)
}

public extension PageContextExtractionOutcome {
    static let internalPageCategory = "internalPage"
    /// A document over the size ceiling native will hand across the JS bridge.
    static let documentTooLargeCategory = "documentTooLarge"
    /// A page loaded from disk (`file://`), excluded from page context per security triage.
    static let localFileCategory = "localFile"
}

/// The carrier a page is handed to Duck.ai in, so extraction measurement can be split by page kind.
public enum PageContextType: String, Equatable {
    case markdown
    case pdf
}

public enum PageContextExtractionTrigger: String, Equatable {
    case auto
    case navigation
    case userRequest = "user_request"
    case tabContent = "tab_content"
    /// "Ask about page" on a link, which loads the linked page in the background to read it.
    case link
}

public enum PageContextExtractionLatencyBucket: String, Equatable {
    case under1s = "under_1s"
    case oneToFiveSeconds = "1_to_5s"
    case over5s = "over_5s"

    public init(seconds: TimeInterval) {
        if seconds < 1 {
            self = .under1s
        } else if seconds <= 5 {
            self = .oneToFiveSeconds
        } else {
            self = .over5s
        }
    }
}
