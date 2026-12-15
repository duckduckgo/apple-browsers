//
//  HomeButtonHistory.swift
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

import Core
import DDGNavigation
import Foundation
import WebKit

/// Back and forward entries around a tab's web view history, added by the Home button.
///
/// The New Tab Page is not a web page, so it cannot sit in the web view's own back and forward list.
/// This keeps the pages and New Tab Pages the tab moved between with Home, so Back and Forward
/// step through them in order. Pages and New Tab Pages always alternate.
struct HomeButtonHistory {

    /// The position of an item in a page's back and forward list.
    struct ItemPosition: Equatable {
        let url: URL?
        let index: Int
    }

    struct Page {
        let link: Link
        let interactionState: Data?
        /// The page's last history item when it was left; forward continues past it only while it is still last.
        let lastItem: ItemPosition?
        /// What the page's controller carried outside its web view, so Back and Forward still close and reopen linked tabs.
        weak var openingTab: TabViewController?
        var reopenableClosedTabURL: URL?
    }

    enum Entry {
        case newTabPage
        case page(Page)
    }

    private(set) var backEntries: [Entry] = []
    private(set) var forwardEntries: [Entry] = []

    /// The last item of the current page's history, after which `forwardEntries` continue.
    private(set) var currentPageLastItem: ItemPosition?

    var canGoBack: Bool { !backEntries.isEmpty }
    var canGoForward: Bool { !forwardEntries.isEmpty }
    var isEmpty: Bool { !canGoBack && !canGoForward }

    /// Whether forward leads out of the current page, given the item its history now ends at.
    func canGoForward(fromPageEndingAt lastItem: ItemPosition) -> Bool {
        canGoForward && currentPageLastItem == lastItem
    }

    /// Records a new navigation away from `entry`, which drops everything ahead of it.
    mutating func navigate(leaving entry: Entry) {
        backEntries.append(entry)
        forwardEntries.removeAll()
        currentPageLastItem = nil
    }

    mutating func goBack(leaving entry: Entry) -> Entry? {
        guard let previous = backEntries.popLast() else { return nil }
        forwardEntries.append(entry)
        currentPageLastItem = previous.page?.lastItem
        return previous
    }

    mutating func goForward(leaving entry: Entry) -> Entry? {
        guard let next = forwardEntries.popLast() else { return nil }
        backEntries.append(entry)
        currentPageLastItem = next.page?.lastItem
        return next
    }

    /// Drops the forward entries once the current page has navigated past the point they followed.
    mutating func dropForwardEntries(unlessPageEndsAt lastItem: ItemPosition) {
        guard currentPageLastItem != lastItem else { return }
        forwardEntries.removeAll()
        currentPageLastItem = nil
    }
}

extension HomeButtonHistory.Entry {
    var page: HomeButtonHistory.Page? {
        if case .page(let page) = self { return page }
        return nil
    }
}

extension WKBackForwardList {
    var lastItemPosition: HomeButtonHistory.ItemPosition {
        HomeButtonHistory.ItemPosition(url: (forwardList.last ?? currentItem)?.safeURL,
                                       index: backList.count + forwardList.count)
    }
}
