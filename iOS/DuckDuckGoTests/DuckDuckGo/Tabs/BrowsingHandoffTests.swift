//
//  BrowsingHandoffTests.swift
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

import Foundation
import Testing
@testable import DuckDuckGo

struct BrowsingHandoffTests {

    @available(iOS 16, *)
    @Test("A web page in an ordinary tab is offered to other devices", .timeLimit(.minutes(1)),
          arguments: ["https://example.com/article?id=1", "http://example.com", "https://duckduckgo.com/?q=weather"])
    func webPageIsOffered(urlString: String) {
        let url = URL(string: urlString)!

        #expect(BrowsingHandoff.webpageURL(for: url, isFireTab: false, isAITab: false) == url)
    }

    @available(iOS 16, *)
    @Test("A Fire Mode tab is never offered", .timeLimit(.minutes(1)))
    func fireTabIsNotOffered() {
        let url = URL(string: "https://example.com")!

        #expect(BrowsingHandoff.webpageURL(for: url, isFireTab: true, isAITab: false) == nil)
    }

    @available(iOS 16, *)
    @Test("Duck.ai is never offered", .timeLimit(.minutes(1)),
          arguments: ["https://duck.ai/chat", "https://duckduckgo.com/?ia=chat"])
    func duckAIIsNotOffered(urlString: String) {
        let url = URL(string: urlString)!

        #expect(BrowsingHandoff.webpageURL(for: url, isFireTab: false, isAITab: false) == nil)
        #expect(BrowsingHandoff.webpageURL(for: URL(string: "https://example.com")!, isFireTab: false, isAITab: true) == nil)
    }

    @available(iOS 16, *)
    @Test("The New Tab Page and non-web pages are never offered", .timeLimit(.minutes(1)),
          arguments: [nil, "duck://player/abc", "about:blank", "file:///private/var/note.txt", "data:text/plain,hi"])
    func nonWebPageIsNotOffered(urlString: String?) {
        let url = urlString.flatMap(URL.init(string:))

        #expect(BrowsingHandoff.webpageURL(for: url, isFireTab: false, isAITab: false) == nil)
    }

    @available(iOS 16, *)
    @Test("Every URL that is offered can become a browsing activity", .timeLimit(.minutes(1)),
          arguments: ["https://example.com", "HTTPS://EXAMPLE.COM/path"])
    func offeredURLIsAcceptedByActivity(urlString: String) throws {
        let url = try #require(BrowsingHandoff.webpageURL(for: URL(string: urlString)!, isFireTab: false, isAITab: false))
        let activity = NSUserActivity(activityType: NSUserActivityTypeBrowsingWeb)

        activity.webpageURL = url

        #expect(activity.webpageURL == url)
    }
}
