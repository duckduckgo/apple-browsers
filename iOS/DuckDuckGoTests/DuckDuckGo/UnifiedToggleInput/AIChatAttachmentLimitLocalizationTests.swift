//
//  AIChatAttachmentLimitLocalizationTests.swift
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

@available(iOS 16, macOS 13, *)
@Suite("Duck.ai attachment limit strings keep their number in every localization")
struct AIChatAttachmentLimitLocalizationTests {

    private static let limitKeys = [
        "aichat.attachment.file.count.limit",
        "aichat.attachment.file.exceeds.conversation.limit",
        "aichat.attachment.file.too.large",
        "aichat.attachment.file.too.many.pages",
        "aichat.attachment.image.count.limit",
        "aichat.attachment.image.turn.limit"
    ]

    private static let localizations = Bundle.main.localizations.filter { $0 != "Base" }

    @Test("Each limit string shows the limit it is formatted with",
          .timeLimit(.minutes(1)),
          arguments: localizations)
    func limitStringsShowTheLimit(localization: String) throws {
        let path = try #require(Bundle.main.path(forResource: localization, ofType: "lproj"))
        let bundle = try #require(Bundle(path: path))

        for key in Self.limitKeys {
            let format = bundle.localizedString(forKey: key, value: nil, table: "Localizable")
            try #require(format != key, "\(localization): \(key) is missing")

            let placeholderCount = format.components(separatedBy: "%d").count - 1
            #expect(placeholderCount == 1, "\(localization): \(key) = \(format)")
            #expect(String(format: format, 7).contains("7"), "\(localization): \(key) = \(format)")
        }
    }
}
