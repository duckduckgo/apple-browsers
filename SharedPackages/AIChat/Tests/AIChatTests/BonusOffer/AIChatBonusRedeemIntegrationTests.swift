//
//  AIChatBonusRedeemIntegrationTests.swift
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

@Suite("AIChatBonus - Redeem Integration Tests")
final class AIChatBonusRedeemIntegrationTests {
    private static let now = Date(timeIntervalSince1970: 1_780_000_000)

    private let rootURL: URL
    private let directoryURL: URL
    private var fileURL: URL { directoryURL.appendingPathComponent("record.json") }
    private let store: AIChatBonusStore
    private let sut: AIChatBonusHandler

    init() {
        rootURL = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        directoryURL = rootURL.appendingPathComponent("AIChatBonus", isDirectory: true)
        store = AIChatBonusStore(directoryURL: directoryURL, fileSystem: AIChatBonusFileSystem())
        let service = AIChatBonusService(
            store: store,
            pixelFiring: MockAIChatBonusPixelFiring(),
            now: { Self.now },
            makeBonusId: { AIChatBonusRecordMock.bonusId }
        )
        sut = AIChatBonusHandler(service: service, factsProvider: MockAIChatBonusFactsProvider())
    }

    deinit {
        try? FileManager.default.removeItem(at: rootURL)
    }

    @available(iOS 16, macOS 13, *)
    @Test("Check a new bonus record message writes the help page to disk", .timeLimit(.minutes(1)))
    func newBonusRecordWritesTheHelpPage() throws {
        // WHEN
        let payload = sut.getAIChatNewBonusRecord(params: try Self.params(#"{ "campaignName": "\#(AIChatBonusRecordMock.campaignName)" }"#))

        // THEN
        #expect(payload != nil)
        #expect(try storedHelpPage() == AIChatBonusStore.helpPage.absoluteString)
        #expect(try store.read() == AIChatBonusRecordMock.pending)
    }

    @available(iOS 16, macOS 13, *)
    @Test("Check the help page is still on disk after a redeem success message", .timeLimit(.minutes(1)))
    func helpPageIsStillThereAfterRedeemSuccess() throws {
        // GIVEN
        _ = sut.getAIChatNewBonusRecord(params: try Self.params(#"{ "campaignName": "\#(AIChatBonusRecordMock.campaignName)" }"#))
        #expect(try storedHelpPage() == AIChatBonusStore.helpPage.absoluteString)
        let json = """
        {
            "bonusId": "\(AIChatBonusRecordMock.bonusId)",
            "result": "success",
            "grant": { "campaignName": "\(AIChatBonusRecordMock.campaignName)", "multiplier": 2, "expiresAt": 1790000000000 }
        }
        """

        // WHEN
        sut.aiChatBonusRedeemOutcome(params: try Self.params(json))

        // THEN
        #expect(try store.read() == AIChatBonusRecordMock.active)
        #expect(try storedHelpPage() == AIChatBonusStore.helpPage.absoluteString)
    }

    // MARK: - Helpers

    private static func params(_ json: String) throws -> Any {
        try JSONSerialization.jsonObject(with: Data(json.utf8))
    }

    /// The `helpPage` value in the file on disk, or `nil` when the file has none.
    private func storedHelpPage() throws -> String? {
        let data = try Data(contentsOf: fileURL)
        let json = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        return json["helpPage"] as? String
    }

}
