//
//  InvalidItemsDescriptionLocalizationTests.swift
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
@testable import SyncUI_iOS

/// The sync "invalid items" banner formats these stringsdict entries with an Int count and a String title,
/// as `UserText.invalidBookmarksPresentDescription` and its siblings do. A malformed format key turns the
/// count into a `%@` argument, which crashes the app.
@Suite("Invalid Items Description Localization Tests")
struct InvalidItemsDescriptionLocalizationTests {

    static let keys = [
        "bookmarks.invalid.objects.present.description",
        "credentials.invalid.objects.present.description",
        "creditcards.invalid.objects.present.description"
    ]

    static let localizations = Bundle.module.localizations.filter { $0 != "Base" }.sorted()

    @available(iOS 16, macOS 13, *)
    @Test(.timeLimit(.minutes(1)), arguments: localizations)
    func descriptionFormatsWithCountAndTitle(localization: String) throws {
        let lproj = try #require(Bundle.module.path(forResource: localization, ofType: "lproj"))
        let bundle = try #require(Bundle(path: lproj))
        let entries = try stringsdictEntries(in: bundle)

        for key in Self.keys {
            let entry = try #require(entries[key] as? [String: Any], "\(localization): \(key) is missing")
            let formatKey = try #require(entry["NSStringLocalizedFormatKey"] as? String)

            // Formatting a malformed entry crashes the test process, so check the format key first.
            guard Self.isWellFormed(formatKey, in: entry) else {
                Issue.record("\(localization): \(key) has malformed format key \"\(formatKey)\"")
                continue
            }

            let format = bundle.localizedString(forKey: key, value: nil, table: nil)
            for count in [0, 1, 3] {
                let description = String(format: format, count, "example.com")
                #expect(description.contains("example.com"), "\(localization): \(key) count \(count) gave \"\(description)\"")
                #expect(!description.contains("(null)"), "\(localization): \(key) count \(count) gave \"\(description)\"")
            }
        }
    }

    private func stringsdictEntries(in bundle: Bundle) throws -> [String: Any] {
        let url = try #require(bundle.url(forResource: "Localizable", withExtension: "stringsdict"))
        let data = try Data(contentsOf: url)
        return try #require(try PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any])
    }

    /// True when the format key contains at least one `%#@name@` variable and each one names a dictionary in the entry.
    private static func isWellFormed(_ formatKey: String, in entry: [String: Any]) -> Bool {
        let regex = try? NSRegularExpression(pattern: "%(?:[0-9]+\\$)?#@([^@]*)@")
        let range = NSRange(formatKey.startIndex..., in: formatKey)
        let names = regex?.matches(in: formatKey, range: range).compactMap { match in
            Range(match.range(at: 1), in: formatKey).map { String(formatKey[$0]) }
        } ?? []
        let hasStrayObjectSpecifier = formatKey.replacingOccurrences(of: "%(?:[0-9]+\\$)?#@[^@]*@", with: "", options: .regularExpression).contains("%")
        return !names.isEmpty && !hasStrayObjectSpecifier && names.allSatisfy { entry[$0] is [String: Any] }
    }
}
