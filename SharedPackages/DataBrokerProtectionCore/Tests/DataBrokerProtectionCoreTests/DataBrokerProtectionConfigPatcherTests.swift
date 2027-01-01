//
//  DataBrokerProtectionConfigPatcherTests.swift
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

@testable import DataBrokerProtectionCore

struct DataBrokerProtectionConfigPatcherTests {

    private final class PatchCounter {
        var count = 0

        func makePatcher() -> DataBrokerProtectionConfigPatcher {
            DataBrokerProtectionConfigPatcher { base, visualizeActions in
                self.count += 1
                return DataBrokerProtectionConfigPatcher.addBrokerProtection(to: base, visualizeActions: visualizeActions)
            }
        }
    }

    private static let config = Data(#"{"features":{"autofill":{"state":"enabled"}}}"#.utf8)
    private static let updatedConfig = Data(#"{"features":{"autofill":{"state":"disabled"}}}"#.utf8)

    @available(iOS 16, macOS 13, *)
    @Test(.timeLimit(.minutes(1)))
    func sameConfigIsPatchedOnceAndReused() throws {
        let counter = PatchCounter()
        let patcher = counter.makePatcher()

        let first = patcher.patchedConfig(base: Self.config, visualizeActions: false)
        let second = patcher.patchedConfig(base: Self.config, visualizeActions: false)

        #expect(first == second)
        #expect(counter.count == 1)
        let features = try Self.features(in: second)
        #expect(features["brokerProtection"]?["state"] as? String == "enabled")
        #expect(features["autofill"]?["state"] as? String == "enabled")
    }

    @available(iOS 16, macOS 13, *)
    @Test(.timeLimit(.minutes(1)))
    func changedConfigIsPatchedAgain() throws {
        let counter = PatchCounter()
        let patcher = counter.makePatcher()

        _ = patcher.patchedConfig(base: Self.config, visualizeActions: false)
        let updated = patcher.patchedConfig(base: Self.updatedConfig, visualizeActions: false)

        #expect(counter.count == 2)
        let features = try Self.features(in: updated)
        #expect(features["brokerProtection"]?["state"] as? String == "enabled")
        #expect(features["autofill"]?["state"] as? String == "disabled")
    }

    @available(iOS 16, macOS 13, *)
    @Test(.timeLimit(.minutes(1)))
    func changedVisualizeActionsIsPatchedAgain() throws {
        let counter = PatchCounter()
        let patcher = counter.makePatcher()

        let regular = patcher.patchedConfig(base: Self.config, visualizeActions: false)
        let visualized = patcher.patchedConfig(base: Self.config, visualizeActions: true)

        #expect(counter.count == 2)
        let regularSettings = try Self.features(in: regular)["brokerProtection"]?["settings"] as? [String: Any]
        let visualizedSettings = try Self.features(in: visualized)["brokerProtection"]?["settings"] as? [String: Any]
        #expect(regularSettings?["visualizeActions"] == nil)
        #expect(visualizedSettings?["visualizeActions"] as? String == "enabled")
    }

    @available(iOS 16, macOS 13, *)
    @Test(.timeLimit(.minutes(1)), arguments: [
        Data("not json".utf8),
        Data(#"{"version":1}"#.utf8)
    ])
    func unpatchableConfigIsReturnedUnchangedAndNotReused(base: Data) {
        let counter = PatchCounter()
        let patcher = counter.makePatcher()

        #expect(patcher.patchedConfig(base: base, visualizeActions: false) == base)
        #expect(patcher.patchedConfig(base: base, visualizeActions: false) == base)
        #expect(counter.count == 2)
    }

    private static func features(in config: Data) throws -> [String: [String: Any]] {
        let object = try #require(try JSONSerialization.jsonObject(with: config) as? [String: Any])
        return try #require(object["features"] as? [String: [String: Any]])
    }
}
