//
//  UserAgentRedirectPolicy.swift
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

/// Decides when a server redirect has to be loaded again for a site-specific user agent to take effect.
///
/// WebKit sends a `customUserAgent` change only to the web process of the committed page. When a load already moved to
/// another process before the server redirected it, that process keeps the user agent the load started with, both in the
/// `User-Agent` header and in `navigator.userAgent`. Setting the same value again does nothing, so later loads in the
/// tab stay wrong too. Cancelling the redirect and loading its request again starts a process with the right user agent.
public enum UserAgentRedirectPolicy {

    /// Loading a request again restarts WebKit's own redirect limit, so redirect loops have to be stopped here.
    public static let maxReissues = 5

    /// - Parameters:
    ///   - request: The request of the redirect's navigation action.
    ///   - currentUserAgent: The user agent the load started with.
    ///   - newUserAgent: The user agent for the URL the server redirected to.
    ///   - previousReissues: How many times this navigation was already loaded again.
    /// - Returns: The request to load instead of following the redirect, or nil to follow the redirect.
    public static func requestToReissue(for request: URLRequest,
                                        currentUserAgent: String?,
                                        newUserAgent: String,
                                        previousReissues: Int) -> URLRequest? {
        // Loading any other method again could lose its body or send it twice
        guard request.httpMethod == nil || request.httpMethod == "GET",
              (currentUserAgent ?? "") != newUserAgent,
              previousReissues < maxReissues else { return nil }

        var request = request
        // The redirected request carries the user agent of the load that was redirected
        request.setValue(nil, forHTTPHeaderField: "User-Agent")
        return request
    }
}
