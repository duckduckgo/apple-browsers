//
//  BrowserToolOutputLimitsTests.swift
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
import AIChat

struct BrowserToolOutputLimitsTests {

    @available(iOS 16, macOS 13, *)
    @Test(.timeLimit(.minutes(1)), arguments: [
        ("https://www.youtube.com/watch?v=abc123&t=42", "https://www.youtube.com/watch?v=abc123&t=42"),
        ("https://example.com/doc#section-2", "https://example.com/doc#section-2"),
        ("https://user:password@example.com/path?id=1#top", "https://example.com/path?id=1#top"),
        ("https://user:password@example.com?id=1", "https://example.com?id=1"),
        ("https://user:password@example.com#top", "https://example.com#top"),
        ("https://first@last:password@example.com/path", "https://example.com/path"),
        ("https://example.com/path?email=someone@example.org", "https://example.com/path?email=someone@example.org"),
        ("https://example.com/path#someone@example.org", "https://example.com/path#someone@example.org"),
        ("https://example.com/path", "https://example.com/path"),
        ("", "")
    ])
    func keepsQueryAndFragmentAndRemovesOnlyUsernameAndPassword(original: String, expected: String) {
        #expect(BrowserToolOutputLimits.redactedURL(original) == expected)
    }

    @available(iOS 16, macOS 13, *)
    @Test(.timeLimit(.minutes(1)))
    func clipsAURLWithALongQueryToTheURLLimit() {
        let original = "https://example.com/watch?v=" + String(repeating: "a", count: BrowserToolOutputLimits.url)

        let redacted = BrowserToolOutputLimits.redactedURL(original)

        #expect(redacted.unicodeScalars.count == BrowserToolOutputLimits.url)
        #expect(original.hasPrefix(redacted))
    }
}
