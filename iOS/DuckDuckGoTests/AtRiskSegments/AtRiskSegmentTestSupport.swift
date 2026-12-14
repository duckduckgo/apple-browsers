//
//  AtRiskSegmentTestSupport.swift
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
@testable import DuckDuckGo

struct StubFeatureUsage: FeatureUsageProviding {
    var bookmarksCount = 0
    var isSyncEnabled = false
    var isSubscriber = false
    var hasUsedDuckPlayer = false
    var didActivateFreemiumPIR = false
    var hasUsedDuckAI = false
    var hasUsedPasswords: Bool? = false
    var isEmailProtectionSignedIn: Bool? = false
    var hasTappedAddToDock: Bool? = false
}

enum AtRiskSegmentFixtures {

    static let allDays = Set(AtRiskSegmentWindow.all)

    static func activeDays(recent: [Int], earlier: [Int] = Array(AtRiskSegmentWindow.earlier)) -> Set<Int> {
        Set(recent).union(earlier).union([0])
    }

    static func searchCounts(earlier: Int, recent: Int) -> [Int] {
        (0..<30).map { offset in
            if AtRiskSegmentWindow.recent.contains(offset) { return recent }
            if AtRiskSegmentWindow.earlier.contains(offset) { return earlier }
            return 0
        }
    }

    static func input(activeDays: Set<Int> = [0],
                      searchCounts: [Int] = Array(repeating: 0, count: 30),
                      featureUsage: FeatureUsageProviding = StubFeatureUsage()) -> AtRiskSegmentInput {
        AtRiskSegmentInput(activeDayOffsets: activeDays, searchCountsByDaysAgo: searchCounts, featureUsage: featureUsage)
    }
}
