//
//  HomeButtonHistoryTests.swift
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

import AppStatistics
import Foundation
import Testing
@testable import DuckDuckGo

@Suite("Home button history")
struct HomeButtonHistoryTests {

    private func page(_ path: String, lastItemIndex: Int = 0) -> HomeButtonHistory.Page {
        let url = URL(string: "https://example.com/\(path)")
        return HomeButtonHistory.Page(link: Link(title: nil, url: url!),
                                      interactionState: nil,
                                      lastItem: HomeButtonHistory.ItemPosition(url: url, index: lastItemIndex))
    }

    @available(iOS 16, macOS 13, *)
    @Test("A new history goes nowhere", .timeLimit(.minutes(1)))
    func newHistoryGoesNowhere() {
        var history = HomeButtonHistory()

        #expect(history.isEmpty)
        #expect(history.goBack(leaving: .newTabPage) == nil)
        #expect(history.goForward(leaving: .newTabPage) == nil)
    }

    @available(iOS 16, macOS 13, *)
    @Test("Back after Home returns to the page, and forward returns to the New Tab Page", .timeLimit(.minutes(1)))
    func backThenForwardAroundHome() throws {
        var history = HomeButtonHistory()
        let firstPage = page("first")
        history.navigate(leaving: .page(firstPage))

        #expect(!history.isEmpty)

        let backEntry = history.goBack(leaving: .newTabPage)

        #expect(backEntry?.page?.link.url == firstPage.link.url)
        #expect(history.canGoForward(fromPageEndingAt: try #require(firstPage.lastItem)))

        let forwardEntry = history.goForward(leaving: .page(firstPage))

        #expect(forwardEntry?.page == nil)
        #expect(history.canGoBack)
        #expect(!history.canGoForward)
    }

    @available(iOS 16, macOS 13, *)
    @Test("A page opened from a New Tab Page goes back through it to the page before", .timeLimit(.minutes(1)))
    func pageOpenedFromHomeGoesBackThroughNewTabPage() {
        var history = HomeButtonHistory()
        let firstPage = page("first")
        let secondPage = page("second")
        history.navigate(leaving: .page(firstPage))
        history.navigate(leaving: .newTabPage)

        #expect(history.goBack(leaving: .page(secondPage))?.page == nil)
        #expect(history.goBack(leaving: .newTabPage)?.page?.link.url == firstPage.link.url)
        #expect(!history.canGoBack)
        #expect(history.goForward(leaving: .page(firstPage))?.page == nil)
        #expect(history.goForward(leaving: .newTabPage)?.page?.link.url == secondPage.link.url)
    }

    @available(iOS 16, macOS 13, *)
    @Test("A new navigation drops the forward entries", .timeLimit(.minutes(1)))
    func navigationDropsForwardEntries() {
        var history = HomeButtonHistory()
        history.navigate(leaving: .page(page("first")))
        _ = history.goBack(leaving: .newTabPage)

        history.navigate(leaving: .page(page("first")))

        #expect(!history.canGoForward)
    }

    @available(iOS 16, macOS 13, *)
    @Test("Forward leaves the page only while its history still ends where it was left", .timeLimit(.minutes(1)))
    func forwardRequiresUnchangedPageEnd() throws {
        var history = HomeButtonHistory()
        let firstPage = page("first", lastItemIndex: 2)
        history.navigate(leaving: .page(firstPage))
        _ = history.goBack(leaving: .newTabPage)
        let navigatedEnd = HomeButtonHistory.ItemPosition(url: URL(string: "https://example.com/other"), index: 1)

        #expect(!history.canGoForward(fromPageEndingAt: navigatedEnd))

        history.dropForwardEntries(unlessPageEndsAt: try #require(firstPage.lastItem))
        #expect(history.canGoForward)

        history.dropForwardEntries(unlessPageEndsAt: navigatedEnd)
        #expect(!history.canGoForward)
    }

    @available(iOS 16, macOS 13, *)
    @Test("A page loaded without recording the New Tab Page it left goes back through that New Tab Page", .timeLimit(.minutes(1)))
    func skippedNewTabPageIsImplied() {
        var history = HomeButtonHistory()
        let firstPage = page("first")
        let secondPage = page("second")
        history.navigate(leaving: .page(firstPage))

        #expect(history.goBack(leaving: .page(secondPage))?.page == nil)
        #expect(history.goBack(leaving: .newTabPage)?.page?.link.url == firstPage.link.url)
        #expect(history.goForward(leaving: .page(firstPage))?.page == nil)
        #expect(history.goForward(leaving: .newTabPage)?.page?.link.url == secondPage.link.url)
    }
}
