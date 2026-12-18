//
//  SelectedTextKeyTests.swift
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
@testable import AIChat

struct SelectedTextKeyTests {

    // The page's own vectors, including the selection-tools doc's example, so both sides key text the same way.
    @available(iOS 16, macOS 13, *)
    @Test(.timeLimit(.minutes(1)), arguments: [
        ("", "811c9dc5"), ("a", "e40c292c"), ("foobar", "bf9cf968"), ("El perro", "a43a2364"),
    ])
    func keysTextAsThePageDoes(_ text: String, _ expected: String) {
        #expect(SelectedTextKey.of(text) == expected)
    }

    @available(iOS 16, macOS 13, *)
    @Test(.timeLimit(.minutes(1)))
    func keysUTF16CodeUnits() {
        #expect(SelectedTextKey.of("\u{E9}") == "6c0b6c44")
        // Two surrogate units, D83D DE00, as JavaScript strings hold it.
        #expect(SelectedTextKey.of("😀") == "cb31c4b8")
    }

    @available(iOS 16, macOS 13, *)
    @Test(.timeLimit(.minutes(1)))
    func collapsesAndTrimsWhitespace() {
        #expect(SelectedTextKey.of("  The quick\n\tbrown  fox ") == SelectedTextKey.of("The quick brown fox"))
    }

    // ECMAScript's \s, not Foundation's: U+FEFF counts as whitespace and U+0085 doesn't.
    @available(iOS 16, macOS 13, *)
    @Test(.timeLimit(.minutes(1)), arguments: [
        ("\u{FEFF}", true), ("\u{00A0}", true), ("\u{2028}", true), ("\u{3000}", true), ("\u{0085}", false), ("\u{200B}", false),
    ])
    func treatsWhitespaceAsECMAScriptDoes(_ character: String, _ isWhitespace: Bool) {
        #expect((SelectedTextKey.of("a\(character)b") == SelectedTextKey.of("a b")) == isWhitespace)
    }

    @available(iOS 16, macOS 13, *)
    @Test(.timeLimit(.minutes(1)), arguments: [
        ("a43a2364", true), ("A43A2364", false), ("a43a236", false), ("a43a2364a", false), ("g43a2364", false), ("a43a236é", false), (nil, false),
    ] as [(String?, Bool)])
    func recognizesOnlyAKeysForm(_ key: String?, _ expected: Bool) {
        #expect(SelectedTextKey.isWellFormed(key) == expected)
    }
}
