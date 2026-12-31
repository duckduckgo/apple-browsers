//
//  BrowsingHandoffTests.swift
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
@_spi(Testing) import PixelKit
import Testing
@testable import DuckDuckGo_Privacy_Browser

struct BrowsingHandoffTests {

    @available(macOS 13, *)
    @Test("A web page in an ordinary window is offered to other devices", .timeLimit(.minutes(1)),
          arguments: ["https://example.com/article?id=1", "http://example.com", "https://duckduckgo.com/?q=weather"])
    func webPageIsOffered(urlString: String) {
        let url = URL(string: urlString)!

        #expect(BrowsingHandoff.webpageURL(for: .url(url, credential: nil, source: .link), isBurner: false) == url)
    }

    @available(macOS 13, *)
    @Test("A Fire Window page is never offered", .timeLimit(.minutes(1)))
    func fireWindowIsNotOffered() {
        let content = Tab.TabContent.url(URL(string: "https://example.com")!, credential: nil, source: .link)

        #expect(BrowsingHandoff.webpageURL(for: content, isBurner: true) == nil)
    }

    @available(macOS 13, *)
    @Test("Duck.ai, the New Tab Page and built-in pages are never offered", .timeLimit(.minutes(1)))
    func nonWebPageIsNotOffered() {
        let contents: [Tab.TabContent] = [
            .aiChat(URL(string: "https://duck.ai/chat")!, source: .ui),
            .url(URL(string: "https://duckduckgo.com/?ia=chat")!, credential: nil, source: .link),
            .newtab,
            .settings(pane: nil),
            .history(pane: nil),
            .url(URL(string: "file:///Users/me/note.txt")!, credential: nil, source: .link),
            .url(URL(string: "duck://player/abc")!, credential: nil, source: .link),
        ]

        for content in contents {
            #expect(BrowsingHandoff.webpageURL(for: content, isBurner: false) == nil, "\(content)")
        }
    }

    @available(macOS 13, *)
    @MainActor
    @Test("A page handed off from another device opens like an external link and fires the pixel", .timeLimit(.minutes(1)),
          arguments: [BrowsingHandoff.activityType, NSUserActivityTypeBrowsingWeb])
    func handedOffPageOpens(activityType: String) {
        var openedURLs: [URL] = []
        let pixelFiring = PixelKitMock()
        let handler = URLEventHandler(handler: { openedURLs.append($0) }, pixelFiring: pixelFiring)
        _ = handler.applicationDidFinishLaunching()
        let url = URL(string: "https://example.com/article")!
        let activity = NSUserActivity(activityType: activityType)
        activity.webpageURL = url

        #expect(handler.handleUserActivity(activity))
        #expect(openedURLs == [url])
        #expect(pixelFiring.actualFireCalls == [ExpectedFireCall(pixel: BrowsingHandoffPixel.pageOpened, frequency: .dailyAndCount)])
    }

    @available(macOS 13, *)
    @MainActor
    @Test("The pixel fires when pixels are set up after the handler is created", .timeLimit(.minutes(1)))
    func pixelFiresWhenPixelsAreSetUpLater() {
        var pixelFiring: PixelKitMock?
        let handler = URLEventHandler(handler: { _ in }, pixelFiring: pixelFiring)
        _ = handler.applicationDidFinishLaunching()
        let activity = NSUserActivity(activityType: BrowsingHandoff.activityType)
        activity.webpageURL = URL(string: "https://example.com")!

        let mock = PixelKitMock()
        pixelFiring = mock
        _ = handler.handleUserActivity(activity)

        #expect(mock.actualFireCalls == [ExpectedFireCall(pixel: BrowsingHandoffPixel.pageOpened, frequency: .dailyAndCount)])
    }

    @available(macOS 13, *)
    @MainActor
    @Test("Other activities are left to the system", .timeLimit(.minutes(1)))
    func otherActivityIsNotHandled() {
        var openedURLs: [URL] = []
        let pixelFiring = PixelKitMock()
        let handler = URLEventHandler(handler: { openedURLs.append($0) }, pixelFiring: pixelFiring)
        _ = handler.applicationDidFinishLaunching()

        #expect(!handler.handleUserActivity(NSUserActivity(activityType: "com.example.other")))
        #expect(!handler.handleUserActivity(NSUserActivity(activityType: BrowsingHandoff.activityType)))
        #expect(!handler.handleUserActivity(NSUserActivity(activityType: NSUserActivityTypeBrowsingWeb)))
        #expect(openedURLs.isEmpty)
        #expect(pixelFiring.actualFireCalls.isEmpty)
    }

    @available(macOS 13, *)
    @Test("The app declares the activity type it offers, so Handoff opens pages in DuckDuckGo", .timeLimit(.minutes(1)))
    func offeredActivityTypeIsDeclared() throws {
        let declaredTypes = try #require(Bundle.main.object(forInfoDictionaryKey: "NSUserActivityTypes") as? [String])

        #expect(declaredTypes.contains(BrowsingHandoff.activityType))
        #expect(declaredTypes.contains(NSUserActivityTypeBrowsingWeb))
    }
}
