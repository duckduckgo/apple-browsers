//
//  TranslationDownloadSheetTests.swift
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

import WebPageTranslation
import XCTest
@testable import DuckDuckGo

final class TranslationDownloadSheetTests: XCTestCase {

    func testTextUsesLocalizedLanguageAndFileSize() {
        let text = TranslationDownloadSheet.text(for: TranslationOffer(source: "es", target: "en", pairID: "es-en", downloadBytes: 23_000_000),
                                                 locale: Locale(identifier: "en_US"))

        XCTAssertEqual(text.title, "Download Language Pack?")
        XCTAssertEqual(text.message, "This one-time download lets you translate pages in this language privately on your device.")
        XCTAssertEqual(text.language, "Language: Spanish → English")
        XCTAssertEqual(text.size, "Download size: 23 MB")
    }

    func testTextFallsBackToTheCodeForAnUnknownLanguage() {
        let text = TranslationDownloadSheet.text(for: TranslationOffer(source: "xx", target: "en", pairID: "xx-en", downloadBytes: 0),
                                                 locale: Locale(identifier: "en_US"))

        XCTAssertEqual(text.language, "Language: xx → English")
    }
}
