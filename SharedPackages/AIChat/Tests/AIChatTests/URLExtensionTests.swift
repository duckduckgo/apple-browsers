//
//  URLExtensionTests.swift
//
//  Copyright © 2025 DuckDuckGo. All rights reserved.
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

final class URLExtensionTests: XCTestCase {
    private enum TestURLs {
        static let exampleDomain = "https://example.com"
        static let duckDuckGoDomain = "https://duckduckgo.com"

        static let exampleWithExistingQuery = "\(exampleDomain)?existingKey=existingValue"
        static let duckDuckGoChat = "\(duckDuckGoDomain)/?ia=chat"
        static let duckDuckGoWithMissingQuery = "\(duckDuckGoDomain)/"
        static let duckDuckGoDifferentQuery = "\(duckDuckGoDomain)/?ia=search"
        static let duckDuckGoAdditionalQueryItems = "\(duckDuckGoDomain)/?ia=chat&other=param"
        static let subscription = "\(duckDuckGoDomain)/privacypro"
    }

    func testIsDuckAIURLWithValidURL() {
        if let url = URL(string: TestURLs.duckDuckGoChat) {
            XCTAssertTrue(url.isDuckAIURL, "The URL should be identified as a DuckDuckGo AI URL.")
        } else {
            XCTFail("Failed to create URL from string.")
        }
    }

    func testSubscriptionURL() {
        if let url = URL(string: TestURLs.subscription) {
            XCTAssertFalse(url.isDuckAIURL, "The URL should not be identified as a DuckDuckGo AI URL due to the domain.")
        } else {
            XCTFail("Failed to create URL from string.")
        }
    }

    func testIsDuckAIURLWithInvalidDomain() {
        if let url = URL(string: TestURLs.exampleWithExistingQuery) {
            XCTAssertFalse(url.isDuckAIURL, "The URL should not be identified as a DuckDuckGo AI URL due to the domain.")
        } else {
            XCTFail("Failed to create URL from string.")
        }
    }

    func testIsDuckAIURLWithMissingQueryItem() {
        if let url = URL(string: TestURLs.duckDuckGoWithMissingQuery) {
            XCTAssertFalse(url.isDuckAIURL, "The URL should not be identified as a DuckDuckGo AI URL due to missing query item.")
        } else {
            XCTFail("Failed to create URL from string.")
        }
    }

    func testIsDuckAIURLWithDifferentQueryItem() {
        if let url = URL(string: TestURLs.duckDuckGoDifferentQuery) {
            XCTAssertFalse(url.isDuckAIURL, "The URL should not be identified as a DuckDuckGo AI URL due to different query item value.")
        } else {
            XCTFail("Failed to create URL from string.")
        }
    }

    func testIsDuckAIURLWithAdditionalQueryItems() {
        if let url = URL(string: TestURLs.duckDuckGoAdditionalQueryItems) {
            XCTAssertTrue(url.isDuckAIURL, "The URL should be identified as a DuckDuckGo AI URL even with additional query items.")
        } else {
            XCTFail("Failed to create URL from string.")
        }
    }

    /// Duck AI Bang
    func testIsDuckAIBangWithValidAIBangQuery() {
        let urlString = "https://duckduckgo.com/?q=!ai+some+query"
        if let url = URL(string: urlString) {
            XCTAssertTrue(url.isDuckAIBang, "The URL should be identified as a DuckDuckGo AI Bang URL.")
        } else {
            XCTFail("Failed to create URL from string.")
        }
    }

    func testIsDuckAIBangWithValidAIEndingBangQuery() {
        let urlString = "https://duckduckgo.com/?q=ai!+some+query"
        if let url = URL(string: urlString) {
            XCTAssertTrue(url.isDuckAIBang, "The URL should be identified as a DuckDuckGo AI Bang URL.")
        } else {
            XCTFail("Failed to create URL from string.")
        }
    }

    func testIsDuckAIBangWithValidChatBangQuery() {
        let urlString = "https://duckduckgo.com/?q=!chat+some+query"
        if let url = URL(string: urlString) {
            XCTAssertTrue(url.isDuckAIBang, "The URL should be identified as a DuckDuckGo AI Bang URL.")
        } else {
            XCTFail("Failed to create URL from string.")
        }
    }

    func testIsDuckAIBangWithValidChatEndingBangQuery() {
        let urlString = "https://duckduckgo.com/?q=chat!+some+query"
        if let url = URL(string: urlString) {
            XCTAssertTrue(url.isDuckAIBang, "The URL should be identified as a DuckDuckGo AI Bang URL.")
        } else {
            XCTFail("Failed to create URL from string.")
        }
    }

    func testIsDuckAIBangWithInvalidBangQuery() {
        let urlString = "https://duckduckgo.com/?q=some+query"
        if let url = URL(string: urlString) {
            XCTAssertFalse(url.isDuckAIBang, "The URL should not be identified as a DuckDuckGo AI Bang URL due to missing bang prefix.")
        } else {
            XCTFail("Failed to create URL from string.")
        }
    }

    func testIsDuckAIBangWithDifferentBangPrefix() {
        let urlString = "https://duckduckgo.com/?q=!other+query"
        if let url = URL(string: urlString) {
            XCTAssertFalse(url.isDuckAIBang, "The URL should not be identified as a DuckDuckGo AI Bang URL due to different bang prefix.")
        } else {
            XCTFail("Failed to create URL from string.")
        }
    }

    func testIsDuckAIBangWithMultipleQueryItems() {
        let urlString = "https://duckduckgo.com/?q=!ai+some+query&other=param"
        if let url = URL(string: urlString) {
            XCTAssertTrue(url.isDuckAIBang, "The URL should be identified as a DuckDuckGo AI Bang URL even with additional query items.")
        } else {
            XCTFail("Failed to create URL from string.")
        }
    }

    func testIsDuckAIBangWithMissingQueryItem() {
        let urlString = "https://duckduckgo.com/"
        if let url = URL(string: urlString) {
            XCTAssertFalse(url.isDuckAIBang, "The URL should not be identified as a DuckDuckGo AI Bang URL due to missing query item.")
        } else {
            XCTFail("Failed to create URL from string.")
        }
    }

    func testIsDuckAIBangWithNilQueryValue() {
        let urlString = "https://duckduckgo.com/?q="
        if let url = URL(string: urlString) {
            XCTAssertFalse(url.isDuckAIBang, "The URL should not be identified as a DuckDuckGo AI Bang URL due to nil query value.")
        } else {
            XCTFail("Failed to create URL from string.")
        }
    }

    // MARK: - Subdomain Tests

    func testIsDuckAIURLWithSubdomain() {
        let urlString = "https://euw-serp-dev-testing7.duckduckgo.com/?q=DuckDuckGo+AI+Chat&ia=chat&duckai=4"
        if let url = URL(string: urlString) {
            XCTAssertTrue(url.isDuckAIURL, "The URL should be identified as a DuckDuckGo AI URL with subdomain.")
        } else {
            XCTFail("Failed to create URL from string.")
        }
    }

    func testIsDuckAIBangWithSubdomain() {
        let urlString = "https://euw-serp-dev-testing7.duckduckgo.com/?q=!ai+some+query"
        if let url = URL(string: urlString) {
            XCTAssertTrue(url.isDuckAIBang, "The URL should be identified as a DuckDuckGo AI Bang URL with subdomain.")
        } else {
            XCTFail("Failed to create URL from string.")
        }
    }

    func testIsDuckAIURLRejectsMaliciousDomain() {
        let urlString = "https://evilduckduckgo.com/?ia=chat"
        if let url = URL(string: urlString) {
            XCTAssertFalse(url.isDuckAIURL, "The URL should not be identified as a DuckDuckGo AI URL due to malicious domain.")
        } else {
            XCTFail("Failed to create URL from string.")
        }
    }

    func testIsDuckAIBangRejectsMaliciousDomain() {
        let urlString = "https://evilduckduckgo.com/?q=!ai+some+query"
        if let url = URL(string: urlString) {
            XCTAssertFalse(url.isDuckAIBang, "The URL should not be identified as a DuckDuckGo AI Bang URL due to malicious domain.")
        } else {
            XCTFail("Failed to create URL from string.")
        }
    }

    // MARK: - Host Matching Tests

    func testIsDuckAIURLAcceptsDuckAIHostWithAnyPathOrQuery() {
        XCTAssertTrue(URL(string: "https://duck.ai")!.isDuckAIURL)
        XCTAssertTrue(URL(string: "https://duck.ai/chat?q=hello")!.isDuckAIURL)
    }

    func testIsDuckAIURLRejectsDuckAISubdomain() {
        XCTAssertFalse(URL(string: "https://alice.duck.ai/?ia=chat")!.isDuckAIURL)
    }

    func testIsDuckAIURLAcceptsBangOnDuckDuckGoHost() {
        XCTAssertTrue(URL(string: "https://duckduckgo.com/?q=!duckai+hello")!.isDuckAIURL)
        XCTAssertTrue(URL(string: "https://duckduckgo.com/?q=aichat!+hello")!.isDuckAIURL)
        XCTAssertTrue(URL(string: "https://help.duckduckgo.com/?q=!ai+hello")!.isDuckAIURL)
    }

    func testIsDuckAIURLRejectsUnsupportedBangOrEmptyQuery() {
        XCTAssertFalse(URL(string: "https://duckduckgo.com/?q=!w+hello")!.isDuckAIURL)
        XCTAssertFalse(URL(string: "https://duckduckgo.com/?q=hello+!ai")!.isDuckAIURL)
        XCTAssertFalse(URL(string: "https://duckduckgo.com/?q")!.isDuckAIURL)
        XCTAssertFalse(URL(string: "https://duckduckgo.com/?ia")!.isDuckAIURL)
    }

    func testIsDuckAIURLAcceptsRevokeAccessPathOnlyOnDuckDuckGoHost() {
        XCTAssertTrue(URL(string: "https://duckduckgo.com/revoke-duckai-access")!.isDuckAIURL)
        XCTAssertTrue(URL(string: "https://help.duckduckgo.com/revoke-duckai-access")!.isDuckAIURL)
        XCTAssertFalse(URL(string: "https://example.com/revoke-duckai-access")!.isDuckAIURL)
    }

    func testIsDuckAIURLRejectsLookalikeHosts() {
        XCTAssertFalse(URL(string: "https://duckduckgo.com.example.com/?ia=chat")!.isDuckAIURL)
        XCTAssertFalse(URL(string: "https://duck.ai.example.com/")!.isDuckAIURL)
        XCTAssertFalse(URL(string: "https://example.com/?ia=chat&q=!ai")!.isDuckAIURL)
    }

    func testIsDuckAIURLMatchesHostRegardlessOfScheme() {
        XCTAssertTrue(URL(string: "http://duckduckgo.com/?ia=chat")!.isDuckAIURL)
        XCTAssertTrue(URL(string: "ftp://duck.ai/")!.isDuckAIURL)
    }

    func testIsDuckAIURLRejectsURLsWithoutHost() {
        XCTAssertFalse(URL(string: "about:blank")!.isDuckAIURL)
        XCTAssertFalse(URL(string: "file:///tmp/duck.ai")!.isDuckAIURL)
        XCTAssertFalse(URL(string: "duckduckgo.com/?ia=chat")!.isDuckAIURL)
        XCTAssertFalse(URL(string: "/revoke-duckai-access")!.isDuckAIURL)
    }

    func testIsDuckAIBangRejectsURLsWithoutHost() {
        XCTAssertFalse(URL(string: "about:blank")!.isDuckAIBang)
        XCTAssertFalse(URL(string: "/?q=!ai")!.isDuckAIBang)
    }

    // MARK: - Voice Mode Tests

    func testIsDuckAIVoiceModeWithVoiceURL() {
        let url = URL(string: "https://duck.ai?mode=voice")!
        XCTAssertTrue(url.isDuckAIVoiceMode)
    }

    func testIsDuckAIVoiceModeWithVoiceURLAndOtherParams() {
        let url = URL(string: "https://duck.ai?q=hello&mode=voice")!
        XCTAssertTrue(url.isDuckAIVoiceMode)
    }

    func testIsDuckAIVoiceModeWithDuckDuckGoDomain() {
        let url = URL(string: "https://duckduckgo.com/?ia=chat&mode=voice")!
        XCTAssertTrue(url.isDuckAIVoiceMode)
    }

    func testIsDuckAIVoiceModeWithNonVoiceURL() {
        let url = URL(string: "https://duck.ai")!
        XCTAssertFalse(url.isDuckAIVoiceMode)
    }

    func testIsDuckAIVoiceModeWithDifferentModeValue() {
        let url = URL(string: "https://duck.ai?mode=chat")!
        XCTAssertFalse(url.isDuckAIVoiceMode)
    }

    func testIsDuckAIVoiceModeWithNonDuckAIURL() {
        let url = URL(string: "https://example.com?mode=voice")!
        XCTAssertFalse(url.isDuckAIVoiceMode)
    }

    // MARK: - Deep-link Surface Tests (Chat Protection)

    func testIsDuckAIChatProtectionOpen() {
        XCTAssertTrue(URL(string: "https://duck.ai/?chatProtection=open")!.isDuckAIChatProtectionOpen)
        XCTAssertTrue(URL(string: "https://alice.duck.ai/?chatProtection=open")!.isDuckAIChatProtectionOpen)
        XCTAssertFalse(URL(string: "https://duck.ai/?chatProtection=closed")!.isDuckAIChatProtectionOpen)
        XCTAssertFalse(URL(string: "https://duck.ai/")!.isDuckAIChatProtectionOpen)
    }

    // MARK: - Chat ID Tests

    func testDuckAIChatIDWithValidChatID() {
        let urlString = "https://duckduckgo.com/?q=DuckDuckGo+AI+Chat&ia=chat&duckai=4&chatID=e0328fe7-be35-43e1-9142-92c28e7e9a3b"
        let url = URL(string: urlString)!
        XCTAssertEqual(url.duckAIChatID, "e0328fe7-be35-43e1-9142-92c28e7e9a3b")
    }

    func testDuckAIChatIDWithMissingChatID() {
        let urlString = "https://duckduckgo.com/?q=DuckDuckGo+AI+Chat&ia=chat&duckai=4"
        let url = URL(string: urlString)!
        XCTAssertNil(url.duckAIChatID)
    }

    func testDuckAIChatIDWithEmptyChatID() {
        let urlString = "https://duckduckgo.com/?ia=chat&chatID="
        let url = URL(string: urlString)!
        XCTAssertNil(url.duckAIChatID)
    }

    func testDuckAIChatIDWithNonDuckAIURL() {
        let urlString = "https://example.com/?chatID=e0328fe7-be35-43e1-9142-92c28e7e9a3b"
        let url = URL(string: urlString)!
        XCTAssertNil(url.duckAIChatID)
    }

    func testDuckAIChatIDWithDuckAIHost() {
        let urlString = "https://duck.ai/?chatID=abc123"
        let url = URL(string: urlString)!
        XCTAssertEqual(url.duckAIChatID, "abc123")
    }

    func testDuckAISharedChatID() {
        let url = URL(string: "https://duck.ai/share/c965af1b-6fff-4fdb-994b-726b80e0e4dc#key")!
        XCTAssertEqual(url.duckAISharedChatID, "c965af1b-6fff-4fdb-994b-726b80e0e4dc")
        XCTAssertNil(url.duckAIChatID)
    }

    func testDuckAISharedChatIDIsNilElsewhere() {
        XCTAssertNil(URL(string: "https://duck.ai/chat?chatID=abc123")!.duckAISharedChatID)
        XCTAssertNil(URL(string: "https://duck.ai/share/")!.duckAISharedChatID)
        XCTAssertNil(URL(string: "https://duck.ai/share/abc/extra")!.duckAISharedChatID)
        XCTAssertNil(URL(string: "https://example.com/share/abc")!.duckAISharedChatID)
    }

    // MARK: - DuckDuckGo Homepage Tests

    func testIsDuckDuckGoHomepageBareRoot() {
        XCTAssertTrue(URL(string: "https://duckduckgo.com/")!.isDuckDuckGoHomepage)
        XCTAssertTrue(URL(string: "https://duckduckgo.com")!.isDuckDuckGoHomepage)
    }

    func testIsDuckDuckGoHomepageWithNonSearchQueryParams() {
        XCTAssertTrue(URL(string: "https://duckduckgo.com/?atb=v1-1")!.isDuckDuckGoHomepage)
        XCTAssertTrue(URL(string: "https://duckduckgo.com/?ia=web")!.isDuckDuckGoHomepage)
    }

    func testIsDuckDuckGoHomepageRejectsSERP() {
        XCTAssertFalse(URL(string: "https://duckduckgo.com/?q=test")!.isDuckDuckGoHomepage)
        XCTAssertFalse(URL(string: "https://duckduckgo.com/?ia=web&q=test&origin=funnel_home_website__tagline")!.isDuckDuckGoHomepage)
    }

    func testIsDuckDuckGoHomepageRejectsSubPages() {
        XCTAssertFalse(URL(string: "https://duckduckgo.com/settings")!.isDuckDuckGoHomepage)
        XCTAssertFalse(URL(string: "https://duckduckgo.com/about")!.isDuckDuckGoHomepage)
    }

    func testIsDuckDuckGoHomepageRejectsNonDDGAndSubdomains() {
        XCTAssertFalse(URL(string: "https://example.com/")!.isDuckDuckGoHomepage)
        XCTAssertFalse(URL(string: "https://help.duckduckgo.com/")!.isDuckDuckGoHomepage) // Different subdomain
        XCTAssertFalse(URL(string: "https://duck.ai/")!.isDuckDuckGoHomepage)
    }

    // MARK: - Homepage Funnel Tests

    /// The URL duckduckgo.com redirects to when its homepage composer hands a prompt to Duck.ai.
    func testIsDuckAIOpenedFromHomepage() {
        let url = URL(string: "https://duck.ai/chat?ia=chat&duckai=1&home=1&prompt=1&origin=funnel_home_website&t=h_")!
        XCTAssertTrue(url.isDuckAIOpenedFromHomepage)
    }

    func testIsDuckAIOpenedFromHomepageRejectsChatsWithoutTheMarker() {
        XCTAssertFalse(URL(string: "https://duck.ai/")!.isDuckAIOpenedFromHomepage)
        XCTAssertFalse(URL(string: "https://duck.ai/chat?ia=chat")!.isDuckAIOpenedFromHomepage)
        XCTAssertFalse(URL(string: "https://duck.ai/chat?ia=chat&origin=other")!.isDuckAIOpenedFromHomepage)
    }

    /// The marker only means something on a chat; elsewhere it is just a query parameter.
    func testIsDuckAIOpenedFromHomepageRequiresAChat() {
        XCTAssertFalse(URL(string: "https://duckduckgo.com/?origin=funnel_home_website")!.isDuckAIOpenedFromHomepage)
        XCTAssertFalse(URL(string: "https://example.com/?origin=funnel_home_website")!.isDuckAIOpenedFromHomepage)
    }

    // MARK: - AIChatTabMetadata.shouldExcludeFromTabPicker

    func testShouldExcludeFromTabPickerCoversAllThreeRules() {
        // Homepage — excluded
        XCTAssertTrue(AIChatTabMetadata.shouldExcludeFromTabPicker(URL(string: "https://duckduckgo.com/?ia=web")!))
        // about:blank — excluded
        XCTAssertTrue(AIChatTabMetadata.shouldExcludeFromTabPicker(URL(string: "about:blank")!))
        // Duck.ai — excluded
        XCTAssertTrue(AIChatTabMetadata.shouldExcludeFromTabPicker(URL(string: "https://duck.ai/")!))
        XCTAssertTrue(AIChatTabMetadata.shouldExcludeFromTabPicker(URL(string: "https://duckduckgo.com/?ia=chat")!))
    }

    func testShouldExcludeFromTabPickerKeepsAttachableURLs() {
        // SERP — must remain attachable
        XCTAssertFalse(AIChatTabMetadata.shouldExcludeFromTabPicker(URL(string: "https://duckduckgo.com/?q=test")!))
        // Regular site — attachable
        XCTAssertFalse(AIChatTabMetadata.shouldExcludeFromTabPicker(URL(string: "https://example.com/article")!))
        // DDG sub-page — attachable (not the bare homepage)
        XCTAssertFalse(AIChatTabMetadata.shouldExcludeFromTabPicker(URL(string: "https://duckduckgo.com/settings")!))
    }

}

extension URL {
    var queryItemsDictionary: [String: String] {
        var dict = [String: String]()
        if let queryItems = URLComponents(url: self, resolvingAgainstBaseURL: false)?.queryItems {
            for item in queryItems {
                dict[item.name] = item.value ?? ""
            }
        }
        return dict
    }
}
