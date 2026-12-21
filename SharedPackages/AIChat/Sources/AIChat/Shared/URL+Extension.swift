//
//  URL+Extension.swift
//
//  Copyright © 2025 DuckDuckGo. All rights reserved.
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

extension URL {

    private enum DuckDuckGo {
        static let host = "duckduckgo.com"
        static let aiHost = "duck.ai"
        static let subdomainSuffix = ".\(host)"
        static let chatQueryName = "ia"
        static let chatQueryValue = "chat"
        static let bangQueryName = "q"
        static let supportedBangs: Set<String> = ["ai", "aichat", "chat", "duckai"]
        static let bangPrefixes: [String] = supportedBangs.flatMap { ["!\($0)", "\($0)!"] }
        static let revokeAccessPath = "/revoke-duckai-access"
    }

    static var duckDuckGoHost: String { DuckDuckGo.host }
    static var duckAIHost: String { DuckDuckGo.aiHost }

    /**
     Returns `true` if the URL points to Duck AI chat.

     Rules:
     - Any URL with host `duck.ai` is considered Duck AI.
     - Or a `duckduckgo.com` URL (including subdomains) that either includes `ia=chat` or a supported AI bang in `q=`.
     - Or any URL whose path is exactly `/revoke-duckai-access` (used for revocation flow)
     */
    public var isDuckAIURL: Bool {
        // Read `host` and the query once: this runs for every tab on main-thread UI refreshes.
        guard let host else { return false }
        // Entry via duck.ai root
        if host == DuckDuckGo.aiHost { return true }
        // Chat intent on duckduckgo.com (or subdomains) via query or bang
        guard Self.isDuckDuckGoHost(host) else { return false }
        return isRevokeAccessPath || queryItems?.contains { Self.isChatQuery($0) || Self.isSupportedBangQuery($0) } == true
    }

    public var isStandaloneDuckAIURL: Bool {
        if host == DuckDuckGo.aiHost { return true }
        return false
    }

    /// Returns `true` for the bare DuckDuckGo homepage, including variants that carry only
    /// non-search query parameters (e.g. `?ia=web`, `?atb=…`). Returns `false` for SERP URLs
    /// (which require a `q=` parameter) and for sub-pages like `/settings` or `/about`.
    public var isDuckDuckGoHomepage: Bool {
        guard host == DuckDuckGo.host, path.isEmpty || path == "/" else { return false }
        return queryItems?.contains { $0.name == DuckDuckGo.bangQueryName } != true
    }

    /// The homepage composer submits to Duck.ai with `origin=funnel_home_website`, which survives the
    /// redirect to duck.ai and the SPA's later URL cleanup; nothing else sets it.
    public var isDuckAIOpenedFromHomepage: Bool {
        guard isDuckAIURL else { return false }
        return queryItems?.contains {
            $0.name == AIChatURLParameters.originName && $0.value == AIChatURLParameters.homepageFunnelOriginValue
        } == true
    }

    /// Returns `true` if the URL points to Duck AI voice mode (`?mode=voice`).
    public var isDuckAIVoiceMode: Bool {
        guard isDuckAIURL else { return false }
        return queryItems?.contains {
            $0.name == AIChatURLParameters.modeName && $0.value == AIChatURLParameters.voiceModeValue
        } == true
    }

    /// Returns `true` if the URL requests the Duck AI sidebar to be open on load (`?sidebar=open`).
    public var isDuckAISidebarOpen: Bool {
        guard isDuckAIURL else { return false }
        return queryItems?.contains {
            $0.name == AIChatURLParameters.sidebarName && $0.value == AIChatURLParameters.sidebarOpenValue
        } == true
    }

    /// Returns `true` if the URL requests the Duck AI settings to be open on load (`?settings=open`).
    public var isDuckAISettingsOpen: Bool {
        guard isDuckAIURL else { return false }
        return queryItems?.contains {
            $0.name == AIChatURLParameters.settingsName && $0.value == AIChatURLParameters.settingsOpenValue
        } == true
    }

    public var isDuckAIChatProtectionOpen: Bool {
        queryItems?.contains {
            $0.name == AIChatURLParameters.chatProtectionName && $0.value == AIChatURLParameters.chatProtectionOpenValue
        } == true
    }

    /// Returns the chat ID from the URL if present, or nil if not a Duck AI URL with a chat ID.
    public var duckAIChatID: String? {
        guard isDuckAIURL,
              let chatID = queryItems?.first(where: { $0.name == "chatID" })?.value,
              !chatID.isEmpty else {
            return nil
        }
        return chatID
    }

    /// The ID of a chat someone shared, from `duck.ai/share/<id>`; nil for any other URL.
    public var duckAISharedChatID: String? {
        guard isDuckAIURL else { return nil }
        let components = pathComponents
        guard components.count == 3, components[1] == "share", !components[2].isEmpty else { return nil }
        return components[2]
    }

    /// Creates a URL with the specified chatID appended as a query parameter.
    /// - Parameter chatID: The unique identifier of the chat to open.
    /// - Returns: A new URL with the chatID appended, or self if URL components cannot be resolved.
    public func withChatID(_ chatID: String) -> URL {
        guard var components = URLComponents(url: self, resolvingAgainstBaseURL: false) else {
            return self
        }
        var queryItems = components.queryItems ?? []
        queryItems.removeAll { $0.name == "chatID" }
        queryItems.append(URLQueryItem(name: "chatID", value: chatID))
        components.queryItems = queryItems
        return components.url ?? self
    }

    // MARK: - Private methods

    private var isRevokeAccessPath: Bool {
        return path == DuckDuckGo.revokeAccessPath
    }

    var isDuckAIBang: Bool {
        guard let host, Self.isDuckDuckGoHost(host) else { return false }
        return queryItems?.contains(where: Self.isSupportedBangQuery) == true
    }

    private static func isDuckDuckGoHost(_ host: String) -> Bool {
        host == DuckDuckGo.host || host.hasSuffix(DuckDuckGo.subdomainSuffix)
    }

    private static func isChatQuery(_ item: URLQueryItem) -> Bool {
        item.name == DuckDuckGo.chatQueryName && item.value == DuckDuckGo.chatQueryValue
    }

    private static func isSupportedBangQuery(_ item: URLQueryItem) -> Bool {
        guard item.name == DuckDuckGo.bangQueryName, let value = item.value else { return false }
        return DuckDuckGo.bangPrefixes.contains { value.hasPrefix($0) }
    }

    private var queryItems: [URLQueryItem]? {
        return URLComponents(url: self, resolvingAgainstBaseURL: false)?.queryItems
    }
}

extension String {
    /// Returns `true` if the string matches a Duck AI host (`duck.ai` or `duckduckgo.com` and its subdomains).
    public var isDuckAIHost: Bool {
        self == URL.duckAIHost || self == URL.duckDuckGoHost || hasSuffix(".\(URL.duckDuckGoHost)")
    }
}
