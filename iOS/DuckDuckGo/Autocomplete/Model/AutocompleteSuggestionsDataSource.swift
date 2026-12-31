//
//  AutocompleteSuggestionsDataSource.swift
//  DuckDuckGo
//
//  Copyright © 2024 DuckDuckGo. All rights reserved.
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
import BrowserDataMigration
import BrowserPrivacy
import PrivacyConfig
import Suggestions
import History
import Persistence
import Networking

final class AutocompleteSuggestionsDataSource: SuggestionLoadingDataSource {

    typealias SuggestionsRequestCompletion = (Data?, Error?) -> Void
    typealias SuggestionsRequest = (URLRequest, @escaping SuggestionsRequestCompletion) -> Void

    private let historyManager: HistoryManaging
    private let bookmarksDatabase: CoreDataDatabase
    private let featureFlagger: FeatureFlagger
    private let tabsModel: TabsModelManaging

    private var performSuggestionsRequest: SuggestionsRequest

#if DEBUG || ALPHA
    private static let localSuggestionsURL: URL? = {
        let environment = ProcessInfo.processInfo.environment
        guard environment["UITESTING"] == "true",
              let value = environment["DDG_PERFORMANCE_SUGGESTIONS_PORT"], let port = UInt16(value) else { return nil }
        return URL(string: "http://127.0.0.1:\(port)/ac/")
    }()
#endif

    /// Specifically open tabs that do not have the same URL as the current tab so that we avoid shown them in the results.
    /// Computed per load (not snapshotted) so a long-lived data source reflects tab changes — e.g. tabs cleared by fire.
    private var candidateOpenTabs: [BrowserTab] {
        tabsModel.tabs.compactMap {
            guard let url = $0.link?.url,
                  tabsModel.currentTab?.link?.url != $0.link?.url
            else { return nil }

            return OpenTab(tabId: $0.uid, title: $0.link?.displayTitle ?? "", url: url)
        }
    }

    private var cachedBookmarks: CachedBookmarks

    /// Rebuilds the bookmark snapshot. A long-lived data source (unified input) must call this at the
    /// start of each editing session so bookmark add/remove is reflected — legacy gets it for free by
    /// building a fresh data source per session.
    func refreshCaches() {
        cachedBookmarks = CachedBookmarks(bookmarksDatabase)
    }

    var platform: Platform {
        .mobile
    }

    init(historyManager: HistoryManaging, bookmarksDatabase: CoreDataDatabase, featureFlagger: FeatureFlagger, tabsModel: TabsModelManaging, performSuggestionsRequest: @escaping SuggestionsRequest) {
        self.historyManager = historyManager
        self.bookmarksDatabase = bookmarksDatabase
        self.featureFlagger = featureFlagger
        self.tabsModel = tabsModel
        self.performSuggestionsRequest = performSuggestionsRequest
        self.cachedBookmarks = CachedBookmarks(bookmarksDatabase)
    }

    @MainActor
    func history(for suggestionLoading: Suggestions.SuggestionLoading) -> [HistorySuggestion] {
        return historyManager.history ?? []
    }

    func bookmarks(for suggestionLoading: Suggestions.SuggestionLoading) -> [Suggestions.Bookmark] {
        return cachedBookmarks.all
    }

    func internalPages(for suggestionLoading: Suggestions.SuggestionLoading) -> [Suggestions.InternalPage] {
        return []
    }

    func openTabs(for suggestionLoading: any SuggestionLoading) -> [BrowserTab] {
        return candidateOpenTabs
    }

    func suggestionLoading(_ suggestionLoading: Suggestions.SuggestionLoading, suggestionDataFromUrl url: URL, withParameters parameters: [String: String], completion: @escaping (Data?, Error?) -> Void) {
#if DEBUG || ALPHA
        var queryURL = Self.localSuggestionsURL ?? url
#else
        var queryURL = url
#endif
        parameters.forEach {
            queryURL = queryURL.appendingParameter(name: $0.key, value: $0.value)
        }
        var request = URLRequest.developerInitiated(queryURL)
        request.allHTTPHeaderFields = APIRequest.Headers().httpHeaders

        performSuggestionsRequest(request, completion)
    }

}
