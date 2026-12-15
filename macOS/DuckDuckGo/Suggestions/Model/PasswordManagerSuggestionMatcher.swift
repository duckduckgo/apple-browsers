//
//  PasswordManagerSuggestionMatcher.swift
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
import Suggestions
import WebExtensions

/// Finds the offered password manager the user is searching for in the address bar.
@MainActor
struct PasswordManagerSuggestionMatcher {

    private let webExtensionManager: () -> WebExtensionManaging?
    /// How much of a name the user must have typed. Fewer characters also match unrelated queries.
    private let namePrefixLength = 5
    /// How many of the first suggestions may name the password manager.
    private let matchedSuggestionsCount = 3

    init(webExtensionManager: @escaping () -> WebExtensionManaging?) {
        self.webExtensionManager = webExtensionManager
    }

    /// The password manager the user typed and one of the first suggestions names, if any.
    func match(query: String, in result: SuggestionResult) -> ChromeWebStoreListing? {
        let candidates = passwordManagers(matching: query)

        for suggestion in result.all.prefix(matchedSuggestionsCount) {
            if let passwordManager = firstPasswordManager(among: candidates, namedIn: suggestion) {
                return passwordManager
            }
        }
        return nil
    }
}

private extension PasswordManagerSuggestionMatcher {

    /// The query must start with the first few characters of the password manager's name.
    func passwordManagers(matching query: String) -> [ChromeWebStoreListing] {
        let foldedQuery = folded(query)
        return offeredPasswordManagers().filter { foldedQuery.hasPrefix(folded($0.shortName).prefix(namePrefixLength)) }
    }

    /// The one `suggestion` names earliest, if it names any.
    func firstPasswordManager(among passwordManagers: [ChromeWebStoreListing], namedIn suggestion: Suggestion) -> ChromeWebStoreListing? {
        let text = folded(suggestion.matchedText)
        return passwordManagers
            .compactMap { listing in text.range(of: folded(listing.shortName)).map { (listing: listing, position: $0.lowerBound) } }
            .min { $0.position < $1.position }?
            .listing
    }

    /// The password managers the catalog offers, in catalog order.
    func offeredPasswordManagers() -> [ChromeWebStoreListing] {
        guard #available(macOS 15.4, *), let store = webExtensionManager()?.chromeWebStore else { return [] }

        return store.catalogExtensionIDs
            .compactMap(store.catalogEntry(of:))
            .compactMap(store.listing(of:))
            .filter(\.isPasswordManager)
    }

    /// Ignores case, diacritics and spaces.
    func folded(_ text: String) -> String {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
            .replacingOccurrences(of: " ", with: "")
    }
}

private extension Suggestion {

    /// Where a password manager's name is looked for: the phrase, or the title and the URL host.
    var matchedText: String {
        let title: String?
        switch self {
        case .phrase(let phrase):
            return phrase
        case .bookmark(let text, _, _, _), .internalPage(let text, _, _), .openTab(let text, _, _, _):
            title = text
        case .historyEntry(let text, _, _):
            title = text
        case .website, .unknown, .askAIChat:
            title = nil
        }
        // The line break keeps a name from matching across the title and the host.
        return [title, url?.host].compactMap { $0 }.joined(separator: "\n")
    }
}
