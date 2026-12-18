//
//  DuckAIRecentChatsDeepLink.swift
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

import AppRouting
import Foundation

/// `ddgOpenAIChat://?chatID=<id>&source=<source>` opens a chat; without `chatID` it starts a new one.
public enum DuckAIRecentChatsDeepLink {

    public static let chatIDParameterName = "chatID"
    /// Matches `WidgetSourceType.sourceKey`, which Core can't see.
    public static let sourceParameterName = "source"

    public static func chatURL(chatID: String, source: String) -> URL {
        url(with: [URLQueryItem(name: chatIDParameterName, value: chatID), URLQueryItem(name: sourceParameterName, value: source)])
    }

    public static func newChatURL(source: String) -> URL {
        url(with: [URLQueryItem(name: sourceParameterName, value: source)])
    }

    public static func chatID(from url: URL) -> String? {
        let value = URLComponents(url: url, resolvingAgainstBaseURL: false)?
            .queryItems?.first { $0.name == chatIDParameterName }?.value
        return value?.isEmpty == false ? value : nil
    }

    private static func url(with queryItems: [URLQueryItem]) -> URL {
        let base = AppDeepLinkSchemes.openAIChat.url
        var components = URLComponents(url: base, resolvingAgainstBaseURL: false)
        components?.queryItems = queryItems
        return components?.url ?? base
    }
}
