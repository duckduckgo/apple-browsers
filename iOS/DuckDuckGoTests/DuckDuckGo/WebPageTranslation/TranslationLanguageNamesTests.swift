//
//  TranslationLanguageNamesTests.swift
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

import XCTest
@testable import DuckDuckGo

final class TranslationLanguageNamesTests: XCTestCase {

    func testNamesStartWithACapital() {
        XCTAssertEqual(Locale(identifier: "es").translationLanguageName("de"), "Alemán")
        XCTAssertEqual(Locale(identifier: "fr").translationLanguageName("en"), "Anglais")
    }

    func testAScriptTagKeepsItsVariant() {
        XCTAssertEqual(Locale(identifier: "en").translationLanguageName("zh-Hant"), "Chinese, Traditional")
    }

    func testAnUnknownCodeShowsAsIs() {
        XCTAssertEqual(Locale(identifier: "en").translationLanguageName("xx"), "xx")
    }

    func testPairUsesAnArrow() {
        XCTAssertEqual(Locale(identifier: "es").translationPairName(source: "de", target: "es"), "Alemán → Español")
    }
}
