//
//  AIChatUsageWarningStackedLineTests.swift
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

import AppKit
import Testing
@testable import DuckDuckGo_Privacy_Browser

@MainActor
struct AIChatUsageWarningStackedLineTests {

    private typealias Line = AIChatUsageWarningCardView.StackedLine

    @available(iOS 16, macOS 13, *)
    @Test("A temporary error stacks under the Terms of Service line", .timeLimit(.minutes(1)))
    func errorStacksUnderTerms() {
        let line = Line.underTermsOfService(pageContextErrorsEnabled: true, temporaryError: "boom", showsAttachmentPrivacy: { false })
        #expect(line == .error("boom"))
    }

    @available(iOS 16, macOS 13, *)
    @Test("The error takes the row from the attachment notice and never asks the privacy gate", .timeLimit(.minutes(1)))
    func errorBeatsPrivacyWithoutClaimingIt() {
        var asked = false
        let line = Line.underTermsOfService(pageContextErrorsEnabled: true, temporaryError: "boom", showsAttachmentPrivacy: { asked = true; return true })
        #expect(line == .error("boom"))
        #expect(!asked)
    }

    @available(iOS 16, macOS 13, *)
    @Test("Without an error the attachment notice stacks as before", .timeLimit(.minutes(1)))
    func privacyWithoutError() {
        #expect(Line.underTermsOfService(pageContextErrorsEnabled: true, temporaryError: nil, showsAttachmentPrivacy: { true }) == .attachmentPrivacy)
        #expect(Line.underTermsOfService(pageContextErrorsEnabled: true, temporaryError: nil, showsAttachmentPrivacy: { false }) == nil)
    }

    @available(iOS 16, macOS 13, *)
    @Test("A persistent error stacks only when no disclosure needs the row, and a temporary one beats it", .timeLimit(.minutes(1)))
    func persistentErrorYieldsToPrivacy() {
        #expect(Line.underTermsOfService(pageContextErrorsEnabled: true, temporaryError: nil, persistentError: "hidden",
                                         showsAttachmentPrivacy: { false }) == .error("hidden"))
        #expect(Line.underTermsOfService(pageContextErrorsEnabled: true, temporaryError: nil, persistentError: "hidden",
                                         showsAttachmentPrivacy: { true }) == .attachmentPrivacy)
        #expect(Line.underTermsOfService(pageContextErrorsEnabled: true, temporaryError: "boom", persistentError: "hidden",
                                         showsAttachmentPrivacy: { false }) == .error("boom"))
        #expect(Line.underTermsOfService(pageContextErrorsEnabled: false, temporaryError: nil, persistentError: "hidden",
                                         showsAttachmentPrivacy: { false }) == nil)
    }

    @available(iOS 16, macOS 13, *)
    @Test("With the flag off the error stays hidden under Terms of Service", .timeLimit(.minutes(1)))
    func flagOff() {
        #expect(Line.underTermsOfService(pageContextErrorsEnabled: false, temporaryError: "boom", showsAttachmentPrivacy: { false }) == nil)
        #expect(Line.underTermsOfService(pageContextErrorsEnabled: false, temporaryError: "boom", showsAttachmentPrivacy: { true }) == .attachmentPrivacy)
    }

    @available(iOS 16, macOS 13, *)
    @Test("Only the newest error shows: a later one replaces the stacked text", .timeLimit(.minutes(1)))
    func newestWins() {
        let card = AIChatUsageWarningCardView()
        card.updateForTermsOfService(sendButton: .ask, stacking: .error("first"))
        card.updateForTermsOfService(sendButton: .ask, stacking: .error("second"))

        #expect(card.bandHeight == AIChatUsageWarningCardView.Constants.contentHeight * 2)
        #expect(stackedText(in: card) == "second")
    }

    @available(iOS 16, macOS 13, *)
    @Test("When the error ends the stacked row is dropped", .timeLimit(.minutes(1)))
    func errorEnds() {
        let card = AIChatUsageWarningCardView()
        card.updateForTermsOfService(sendButton: .ask, stacking: .error("boom"))
        card.updateForTermsOfService(sendButton: .ask, stacking: nil)

        #expect(card.bandHeight == AIChatUsageWarningCardView.Constants.contentHeight)
    }

    private func stackedText(in card: AIChatUsageWarningCardView) -> String? {
        (card.subviews.first { $0.accessibilityIdentifier() == "AIChatUsageWarningCardView.stackedDisclosureTextView" } as? NSTextView)?.string
    }
}
