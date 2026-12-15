//
//  AIChatShareItemSearchLengthTests.swift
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

import Testing
@testable import AIChatShare

@Suite("Shared text too long to search")
struct AIChatShareItemSearchLengthTests {

    @available(iOS 16, macOS 13, *)
    @Test("Text up to 500 bytes still searches", .timeLimit(.minutes(1)))
    func textAtTheLimitSearches() {
        #expect(!AIChatShareItem.isTooLongToSearch(String(repeating: "a", count: 500)))
        #expect(!AIChatShareItem.isTooLongToSearch(String(repeating: "é", count: 250)))
        #expect(!AIChatShareItem.isTooLongToSearch(String(repeating: "😀", count: 125)))
    }

    @available(iOS 16, macOS 13, *)
    @Test("Text over 500 bytes goes to Duck.ai, counting bytes rather than characters", .timeLimit(.minutes(1)))
    func textOverTheLimitGoesToDuckAI() {
        #expect(AIChatShareItem.isTooLongToSearch(String(repeating: "a", count: 501)))
        #expect(AIChatShareItem.isTooLongToSearch(String(repeating: "é", count: 251)))
        #expect(AIChatShareItem.isTooLongToSearch(String(repeating: "😀", count: 126)))
    }

    @available(iOS 16, macOS 13, *)
    @Test("Surrounding whitespace counts, as search counts it", .timeLimit(.minutes(1)))
    func surroundingWhitespaceCounts() {
        #expect(AIChatShareItem.isTooLongToSearch(String(repeating: "a", count: 500) + "\n"))
        #expect(AIChatShareItem.isTooLongToSearch("   " + String(repeating: "a", count: 500)))
    }
}
