//
//  NewTabPageOmnibarTabsProviderTests.swift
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
import AIChat
import NewTabPage
@testable import DuckDuckGo_Privacy_Browser

struct NewTabPageOmnibarTabsProviderTests {

    private let context = AIChatPageContextData(title: "Doc", favicon: [], url: "https://a.example/doc.pdf", content: "body", truncated: false, fullContentLength: 4)
    private let emptyContext = AIChatPageContextData(title: "Doc", favicon: [], url: "https://a.example/doc.pdf", content: "", truncated: false, fullContentLength: 0)

    private func response(_ read: AIChatPageContextRead, reportsErrors: Bool) -> NewTabPageDataModel.OmnibarGetTabContentResponse {
        NewTabPageOmnibarTabsProvider.response(for: read, tabId: "tab-1", reportsErrors: reportsErrors)
    }

    @available(macOS 13, *)
    @Test("A successful read replies with the page context stamped with the tab id", .timeLimit(.minutes(1)))
    func successReplies() {
        let reply = response(.read(context), reportsErrors: true)
        #expect(reply.pageContext?.tabId == "tab-1")
        #expect(reply.pageContext?.title == "Doc")
        #expect(reply.error == nil)
    }

    @available(macOS 13, *)
    @Test("A PDF over the limit replies fileTooLarge and no page context", .timeLimit(.minutes(1)))
    func tooLargeRepliesWithError() {
        let reply = response(.tooLarge(context), reportsErrors: true)
        #expect(reply.pageContext == nil)
        #expect(reply.error == .fileTooLarge)
    }

    @available(macOS 13, *)
    @Test("Any other failure replies empty, with no error", .timeLimit(.minutes(1)))
    func failureRepliesEmpty() {
        for reason in [PageContextExtractionOutcome.FailureReason.timeout, .tabEvicted] {
            let reply = response(.failed(reason), reportsErrors: true)
            #expect(reply.pageContext == nil)
            #expect(reply.error == nil)
        }
    }

    @available(macOS 13, *)
    @Test("A read with no content replies empty, so the page draws no chip", .timeLimit(.minutes(1)))
    func emptyReadRepliesEmpty() {
        let reply = response(.read(emptyContext), reportsErrors: true)
        #expect(reply.pageContext == nil)
        #expect(reply.error == nil)
    }

    @available(macOS 13, *)
    @Test("With the flag off a PDF over the limit replies nothing, as on main", .timeLimit(.minutes(1)))
    func flagOffKeepsTodaysReply() {
        let reply = response(.tooLarge(emptyContext), reportsErrors: false)
        #expect(reply.pageContext == nil)
        #expect(reply.error == nil)
    }

    @available(macOS 13, *)
    @Test("A readable PDF tab replies with its bytes and type so the page can inspect it", .timeLimit(.minutes(1)))
    func readablePDFRepliesWithDocumentData() {
        let pdf = AIChatPageContextData.document(title: "Doc", url: "https://a.example/doc.pdf", mimeType: "application/pdf", data: "JVBERi0=")
        for reportsErrors in [true, false] {
            let reply = response(.read(pdf), reportsErrors: reportsErrors)
            #expect(reply.pageContext?.mimeType == "application/pdf")
            #expect(reply.pageContext?.data == "JVBERi0=")
            #expect(reply.error == nil)
        }
    }

    @available(macOS 13, *)
    @Test("A tab title falls back to the host, then the full URL, when empty or missing", .timeLimit(.minutes(1)))
    func displayTitleFallsBack() throws {
        let web = try #require(URL(string: "https://a.example/doc.pdf"))
        let file = try #require(URL(string: "file:///Users/me/doc.pdf"))

        #expect(NewTabPageOmnibarTabsProvider.displayTitle("Doc", url: web) == "Doc")
        #expect(NewTabPageOmnibarTabsProvider.displayTitle("", url: web) == "a.example")
        #expect(NewTabPageOmnibarTabsProvider.displayTitle(nil, url: web) == "a.example")
        #expect(NewTabPageOmnibarTabsProvider.displayTitle("", url: file) == "file:///Users/me/doc.pdf")
    }
}
