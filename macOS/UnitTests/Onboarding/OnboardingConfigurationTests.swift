//
//  OnboardingConfigurationTests.swift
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
@testable import DuckDuckGo_Privacy_Browser

@Suite("Onboarding configuration")
struct OnboardingConfigurationTests {

    @available(macOS 13, *)
    @Test("Without paths, init has no paths key", .timeLimit(.minutes(1)))
    func encodesWithoutPaths() throws {
        let json = try encode(makeConfiguration(paths: nil))

        #expect(json["paths"] == nil)
    }

    @available(macOS 13, *)
    @Test("Paths are keyed by the branching step, then by option", .timeLimit(.minutes(1)))
    func encodesPathsByStepAndOption() throws {
        let paths = OnboardingPaths(downloadReason: [
            "noAI": OnboardingPath(steps: ["makeDefaultSingle", "aiSearchSettings"])
        ])

        let json = try encode(makeConfiguration(paths: paths))

        let downloadReason = (json["paths"] as? [String: Any])?["downloadReason"] as? [String: Any]
        let noAI = downloadReason?["noAI"] as? [String: Any]
        #expect(noAI?["steps"] as? [String] == ["makeDefaultSingle", "aiSearchSettings"])
    }

    private func makeConfiguration(paths: OnboardingPaths?) -> OnboardingConfiguration {
        OnboardingConfiguration(
            stepDefinitions: StepDefinitions(systemSettings: SystemSettings(rows: []), getStarted: GetStarted(options: [])),
            steps: ["welcome", "getStarted", "downloadReason"],
            order: "v4",
            env: "development",
            locale: "en",
            platform: OnboardingPlatform(name: "macos"),
            paths: paths
        )
    }

    private func encode(_ configuration: OnboardingConfiguration) throws -> [String: Any] {
        let data = try JSONEncoder().encode(configuration)
        return try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
    }
}
