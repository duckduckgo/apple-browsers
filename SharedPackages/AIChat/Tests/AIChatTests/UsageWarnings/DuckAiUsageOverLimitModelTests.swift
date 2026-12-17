//
//  DuckAiUsageOverLimitModelTests.swift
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
@testable import AIChat

/// Over the advanced-model limit, web still lets the user send on its free models. Snapshots here
/// are shaped like web's `toNativeUsageLimitsSnapshot` output.
final class DuckAiUsageOverLimitModelTests: XCTestCase {

    private let now = Date(timeIntervalSince1970: 1_795_000_000)
    private let freeModelIds = ["gpt-5.4-mini", "gpt-6-luna", "claude-haiku-5-5"]

    func testWhenANewChatIsOnTheOverLimitDefaultThenNoCardBlocksIt() {
        XCTAssertEqual(reason(for: degradedSnapshot(webChatIsOnAFreeModel: true), selectedModelId: "gpt-6-luna"),
                       .selectedModelAllowedOverLimit)
    }

    func testWhenTheChatIsOnAnotherFreeModelThenNoCardBlocksIt() {
        XCTAssertEqual(reason(for: degradedSnapshot(webChatIsOnAFreeModel: true), selectedModelId: "claude-haiku-5-5"),
                       .selectedModelAllowedOverLimit)
    }

    func testWhenWebIsOnAPaidModelAndTheChatIsOnAFreeOneThenNoCardBlocksIt() {
        XCTAssertEqual(reason(for: degradedSnapshot(webChatIsOnAFreeModel: false), selectedModelId: "gpt-5.4-mini"),
                       .selectedModelAllowedOverLimit)
    }

    func testWhenOnlyTheOverLimitDefaultNamesTheModelThenNoCardBlocksIt() {
        let snapshot = degradedSnapshot(webChatIsOnAFreeModel: true, includesCta: false)

        XCTAssertEqual(reason(for: snapshot, selectedModelId: "gpt-6-luna"), .selectedModelAllowedOverLimit)
    }

    func testWhenTheChatIsOnAPaidModelThenTheCardBlocksAndOffersAFreeModel() {
        let warning = warning(for: degradedSnapshot(webChatIsOnAFreeModel: true), selectedModelId: "gpt-5.6-terra")

        XCTAssertEqual(warning?.blocksInput, true)
        XCTAssertEqual(warning?.action, .switchToFreeModel(DuckAiModelSuggestion(modelId: "gpt-5.4-mini", modelShortName: "gpt-5.4-mini")))
    }

    func testWhenNoFreeModelsAreLeftThenTheCardBlocksEveryModel() {
        let snapshot = makeSnapshot(["notice": notice(id: "weeklyReached", reached: true)])

        XCTAssertEqual(warning(for: snapshot, selectedModelId: "gpt-6-luna")?.blocksInput, true)
    }

    func testWhenTheLimitIsOnlyApproachingThenACheaperModelStillShowsTheWarning() {
        let snapshot = makeSnapshot([
            "notice": notice(id: "approaching", reached: false),
            "cta": ["id": "switchToCheaper", "modelId": "gpt-6-luna", "modelIds": ["gpt-6-luna"]]
        ])

        XCTAssertNotNil(warning(for: snapshot, selectedModelId: "gpt-6-luna"))
    }

    // MARK: - Helpers

    /// Web leaves free models out of `byModelId`, and drops the top-level target while its own chat is on a free model.
    private func degradedSnapshot(webChatIsOnAFreeModel: Bool, includesCta: Bool = true) -> DuckAiUsageSnapshot {
        let freeTargets: [String: Any] = ["modelId": freeModelIds[0], "modelIds": freeModelIds]
        var cta: [String: Any] = ["id": "switchToFree", "byModelId": ["gpt-5.6-terra": freeTargets]]
        if !webChatIsOnAFreeModel {
            cta.merge(freeTargets) { $1 }
        }
        var root: [String: Any] = [
            "notice": notice(id: "weeklyReachedDegraded", reached: true),
            "newChatDefault": ["modelId": "gpt-6-luna", "reasoningEffort": "none"]
        ]
        if includesCta {
            root["cta"] = cta
        }
        return makeSnapshot(root)
    }

    private func notice(id: String, reached: Bool) -> [String: Any] {
        ["id": id, "window": "weekly", "percentUsed": reached ? 100 : 80,
         "resetsAt": ISO8601DateFormatter().string(from: now.addingTimeInterval(3 * 24 * 3600)),
         "reached": reached, "dismissible": !reached]
    }

    private func makeSnapshot(_ root: [String: Any]) -> DuckAiUsageSnapshot {
        let json = (try? JSONSerialization.data(withJSONObject: root)).flatMap { String(data: $0, encoding: .utf8) }
        return DuckAiUsageSnapshot.make(entryValue: json, now: now)
    }

    private func outcome(for snapshot: DuckAiUsageSnapshot, selectedModelId: String) -> DuckAiUsageWarningResolver.Outcome {
        let models = (freeModelIds + ["gpt-5.6-terra"]).map {
            AIChatModel(id: $0, name: $0, shortName: $0, provider: .openAI, supportsImageUpload: true,
                        supportedFileTypes: [], supportedTools: [], entityHasAccess: true,
                        accessTier: ["plus", "pro"], label: nil)
        }
        let suggester = DuckAiModelSuggester(modelsProvider: { models },
                                             currentModelIdProvider: { selectedModelId },
                                             requirementsProvider: { .plainText })
        let resolver = DuckAiUsageWarningResolver(dismissalStore: InMemoryDuckAiUsageWarningDismissalStore(),
                                                  modelSuggester: suggester)
        return resolver.resolve(snapshot: snapshot, selectedModelId: selectedModelId, isTrialEligible: false, now: now)
    }

    private func warning(for snapshot: DuckAiUsageSnapshot, selectedModelId: String) -> DuckAiUsageWarning? {
        guard case .warning(let warning, _) = outcome(for: snapshot, selectedModelId: selectedModelId) else { return nil }
        return warning
    }

    private func reason(for snapshot: DuckAiUsageSnapshot, selectedModelId: String) -> DuckAiUsageWarningResolver.NoWarningReason? {
        guard case .none(let reason) = outcome(for: snapshot, selectedModelId: selectedModelId) else { return nil }
        return reason
    }
}
