//
//  MultiTabAttachmentReadVerdictTests.swift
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

import AIChat
import UIKit
import XCTest
@testable import DuckDuckGo

@MainActor
final class MultiTabAttachmentReadVerdictTests: XCTestCase {

    func testWhenTabReadsNothingThenChipIsRejectedAsUnreadableWithTheReadsReason() async {
        let expected: [(MultiTabAttachmentCollectionResult, PageContextExtractionOutcome.FailureReason)] = [
            (.empty, .emptyContent), (.failed, .deserializeFailed), (.unavailable, .noWebView)
        ]
        for (result, reason) in expected {
            let verdict = await MultiTabAttachmentReadVerdict.evaluate(result, policy: makePolicy())
            XCTAssertEqual(verdict, .rejectUnreadable(reason), "\(result)")
        }
    }

    func testWhenTabDocumentIsTooLargeThenChipIsRejectedWithTheSizeError() async {
        let verdict = await MultiTabAttachmentReadVerdict.evaluate(.tooLarge, policy: makePolicy())
        XCTAssertEqual(verdict, .rejectTooLarge)
    }

    func testWhenReadIsCancelledOrTimesOutThenChipWaitsForTheNextRead() async {
        for result in [MultiTabAttachmentCollectionResult.cancelled, .timedOut] {
            let verdict = await MultiTabAttachmentReadVerdict.evaluate(result, policy: makePolicy())
            XCTAssertEqual(verdict, .pending, "\(result)")
        }
    }

    func testWhenTabIsAWebPageThenChipIsKeptWithoutFileChecks() async {
        let page = AIChatPageContextData(title: "Page", favicon: [], url: "https://example.com", content: "Text",
                                         truncated: false, fullContentLength: 4)
        let verdict = await MultiTabAttachmentReadVerdict.evaluate(.collected(page), policy: makePolicy())
        XCTAssertEqual(verdict, .keep(document: nil))
    }

    func testWhenTabDocumentHasTooManyPagesThenChipIsRejectedWithThePageLimit() async {
        let verdict = await MultiTabAttachmentReadVerdict.evaluate(.collected(document(pages: 3)), policy: makePolicy(maxPages: 2))
        XCTAssertEqual(verdict, .reject(message: UserText.aiChatAttachmentFileTooManyPages(maxPagesPerFile: 2)))
    }

    func testWhenOtherFilesFillTheConversationThenTabDocumentIsRejectedWithTheCountLimit() async {
        var policy = makePolicy()
        policy.additionalPendingFiles = Array(repeating: .init(mimeType: "application/pdf", fileSizeBytes: 10, pageCount: 1), count: 3)
        let verdict = await MultiTabAttachmentReadVerdict.evaluate(.collected(document(pages: 1)), policy: policy)
        XCTAssertEqual(verdict, .reject(message: UserText.aiChatAttachmentFileCountLimit(maxFilesPerConversation: 3)))
    }

    func testWhenTabDocumentBytesAreNotAPDFThenChipIsRejectedAsUnreadable() async {
        let garbage = AIChatPageContextData.document(title: "Doc", url: "https://example.com/a.pdf", mimeType: "application/pdf",
                                                     data: Data("not a pdf".utf8).base64EncodedString())
        let verdict = await MultiTabAttachmentReadVerdict.evaluate(.collected(garbage), policy: makePolicy())
        XCTAssertEqual(verdict, .reject(message: UserText.aiChatAttachmentFileUnreadable))
    }

    func testWhenTabDocumentPassesTheChecksThenChipIsKeptAndCounted() async {
        let verdict = await MultiTabAttachmentReadVerdict.evaluate(.collected(document(pages: 1)), policy: makePolicy())
        guard case .keep(let descriptor) = verdict else { return XCTFail("Expected keep, got \(verdict)") }
        XCTAssertEqual(descriptor?.pageCount, 1)
    }

    func testWhenTheModelCannotTakePDFsThenTabDocumentIsKeptWithoutFileChecks() async {
        let verdict = await MultiTabAttachmentReadVerdict.evaluate(.collected(document(pages: 3)),
                                                                   policy: makePolicy(maxPages: 2, supportedFileTypes: []))
        XCTAssertEqual(verdict, .keep(document: nil))
    }

    private func makePolicy(maxPages: Int = 8, supportedFileTypes: [String] = ["application/pdf"]) -> UTIAttachmentPolicy {
        UTIAttachmentPolicy(
            attachmentLimits: AIChatAttachmentTierLimits(
                files: AIChatAttachmentFileLimits(maxPerConversation: 3, maxFileSizeMB: 5, maxTotalFileSizeBytes: 5_242_880, maxPagesPerFile: maxPages),
                images: AIChatAttachmentImageLimits(maxPerTurn: 3, maxPerConversation: 5, maxInputCharsWithAttachments: 4500)
            ),
            attachmentUsage: nil,
            pendingAttachments: [],
            model: AIChatModel(id: "m", name: "m", provider: .unknown, supportsImageUpload: false,
                               supportedFileTypes: supportedFileTypes, entityHasAccess: true)
        )
    }

    private func document(pages: Int) -> AIChatPageContextData {
        let renderer = UIGraphicsPDFRenderer(bounds: CGRect(x: 0, y: 0, width: 100, height: 100))
        let data = renderer.pdfData { context in
            for _ in 0..<pages { context.beginPage() }
        }
        return .document(title: "Doc", url: "https://example.com/a.pdf", mimeType: "application/pdf", data: data.base64EncodedString())
    }
}
