//
//  DuckAISharePixelTests.swift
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

import Core
import Foundation
@_spi(Testing) import PixelKit
import Testing
@testable import DuckDuckGo

@Suite("Ask Duck.ai share sheet pixels")
struct DuckAISharePixelTests {

    private static func content(_ typeIdentifiers: [String], text: String? = nil) -> DuckAISharedContent {
        DuckAISharedContent(id: UUID(), createdAt: Date(),
                            files: typeIdentifiers.enumerated().map { .init(fileName: "f\($0.offset)", typeIdentifier: $0.element) },
                            text: text)
    }

    @available(iOS 16, macOS 13, *)
    @Test("A received share reports what was shared and how many files", .timeLimit(.minutes(1)), arguments: [
        (["public.jpeg", "public.png"], "image", "2-5"),
        (["com.adobe.pdf"], "pdf", "1"),
        (["public.heic", "com.adobe.pdf"], "mixed", "2-5"),
        ([], "text", "0"),
        (Array(repeating: "public.jpeg", count: 10), "image", "6+")
    ] as [([String], String, String)])
    func receivedParameters(typeIdentifiers: [String], kind: String, fileCount: String) {
        let pixelKit = PixelKitMock()

        DuckAISharePixelReporter(pixelFiring: pixelKit).shareReceived(Self.content(typeIdentifiers, text: "hi"))

        #expect(pixelKit.actualFireCalls.count == 1)
        let call = pixelKit.actualFireCalls.first
        #expect(call?.pixel.name == "aichat_share-sheet_received")
        #expect(call?.pixel.parameters == ["kind": kind, "file_count": fileCount])
        #expect(call?.frequency == .dailyAndCount)
    }

    @available(iOS 16, macOS 13, *)
    @Test("A share of only files Duck.ai can't take reports them as unsupported, not as text", .timeLimit(.minutes(1)))
    func unsupportedKind() {
        let unsupportedOnly = DuckAISharedContent(id: UUID(), createdAt: Date(), files: [], text: nil, unsupportedItemCount: 1)
        let withText = DuckAISharedContent(id: UUID(), createdAt: Date(), files: [], text: "hi", unsupportedItemCount: 1)

        #expect(DuckAISharePixel.kind(of: unsupportedOnly) == "unsupported")
        #expect(DuckAISharePixel.kind(of: withText) == "text")
    }

    @available(iOS 16, macOS 13, *)
    @Test("Failure pixel fires under its own name with its reason", .timeLimit(.minutes(1)))
    func failureName() {
        let pixelKit = PixelKitMock()
        let reporter = DuckAISharePixelReporter(pixelFiring: pixelKit)

        reporter.attachFailed(.fileUnreadable)

        #expect(pixelKit.actualFireCalls.map(\.pixel.name) == [
            "aichat_share-sheet_attach_failed"
        ])
        #expect(pixelKit.actualFireCalls.last?.pixel.parameters == ["reason": "file_unreadable"])
    }

    @available(iOS 16, macOS 13, *)
    @Test("Each failure reports its reason", .timeLimit(.minutes(1)), arguments: [
        (DuckAISharePixel.AttachFailure.overLimit, "over_limit"),
        (.modelsUnavailable, "models_unavailable")
    ])
    func failureReasons(failure: DuckAISharePixel.AttachFailure, reason: String) {
        let pixelKit = PixelKitMock()

        DuckAISharePixelReporter(pixelFiring: pixelKit).attachFailed(failure)

        #expect(pixelKit.actualFireCalls.last?.pixel.parameters == ["reason": reason])
    }
}
