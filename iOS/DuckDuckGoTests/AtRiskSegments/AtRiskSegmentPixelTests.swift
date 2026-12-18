//
//  AtRiskSegmentPixelTests.swift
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
@testable import DuckDuckGo

@Suite("At-risk segment pixels")
struct AtRiskSegmentPixelTests {

    @available(iOS 16, macOS 13, *)
    @Test("First entered lists segments sorted, under a fixed name", .timeLimit(.minutes(1)))
    func firstEnteredListsSortedSegments() {
        let pixel = AtRiskSegmentPixel.firstEntered([.weekly, .singleUse, .daily, .highVolume])
        #expect(pixel.name == "at-risk-segments_first-entered_u")
        #expect(pixel.parameters == ["segments": "daily,high_volume,single_use,weekly"])
    }

    @available(iOS 16, macOS 13, *)
    @Test("Entered sends one segment and nothing else", .timeLimit(.minutes(1)))
    func enteredSendsOneSegment() {
        let pixel = AtRiskSegmentPixel.entered(.highVolume)
        #expect(pixel.name == "at-risk-segments_entered")
        #expect(pixel.parameters == ["segment": "high_volume"])
    }

    @available(iOS 16, macOS 13, *)
    @Test("Values are snake_case", .timeLimit(.minutes(1)))
    func valuesAreSnakeCase() {
        #expect(AtRiskSegment.allCases.map(\.pixelValue) == ["daily", "weekly", "high_volume", "single_use"])
    }
}
