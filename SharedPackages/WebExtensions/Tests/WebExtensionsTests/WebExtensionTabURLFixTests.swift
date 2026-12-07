//
//  WebExtensionTabURLFixTests.swift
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
@testable import WebExtensions

@Suite("WebExtensionTabURLFix")
struct WebExtensionTabURLFixTests {

    private static let runtimeIdentifier = "C26C3347-6251-4B42-9023-93F99BBF3AD7"
    private static let chromeIdentifier = "dhdgffkkebhmkfjojejmpbldmpobfkfo"

    private func fixed(_ string: String, chromeIdentifier: String? = Self.chromeIdentifier) throws -> String {
        let url = try #require(URL(string: string))
        return WebExtensionTabURLFix.url(url, runtimeIdentifier: Self.runtimeIdentifier, chromeIdentifier: chromeIdentifier).absoluteString
    }

    @available(iOS 16, macOS 13, *)
    @Test("The installed page gets the Chrome short identifier", .timeLimit(.minutes(1)))
    func installedPageGetsChromeShortIdentifier() throws {
        let url = try fixed("https://www.tampermonkey.net/installed.php?version=5.5.1&ext=C26C&updated=true")
        #expect(url == "https://www.tampermonkey.net/installed.php?version=5.5.1&ext=dhdg&updated=true")
    }

    @available(iOS 16, macOS 13, *)
    @Test("The changelog page gets the Chrome short identifier", .timeLimit(.minutes(1)))
    func changelogPageGetsChromeShortIdentifier() throws {
        let url = try fixed("https://www.tampermonkey.net/changelog.php?version=5.5.2&ext=C26C&updated=true&old=5.5.1&intr=true")
        #expect(url == "https://www.tampermonkey.net/changelog.php?version=5.5.2&ext=dhdg&updated=true&old=5.5.1&intr=true")
    }

    @available(iOS 16, macOS 13, *)
    @Test("Without a Chrome identifier the URL stays", .timeLimit(.minutes(1)))
    func withoutChromeIdentifierURLStays() throws {
        let url = "https://www.tampermonkey.net/installed.php?version=5.5.1&ext=C26C"
        #expect(try fixed(url, chromeIdentifier: nil) == url)
    }

    @available(iOS 16, macOS 13, *)
    @Test("Another website keeps its URL", .timeLimit(.minutes(1)))
    func anotherWebsiteKeepsURL() throws {
        let url = "https://example.com/installed.php?ext=C26C"
        #expect(try fixed(url) == url)
    }

    @available(iOS 16, macOS 13, *)
    @Test("A lookalike domain keeps its URL", .timeLimit(.minutes(1)))
    func lookalikeDomainKeepsURL() throws {
        let url = "https://nottampermonkey.net/installed.php?ext=C26C"
        #expect(try fixed(url) == url)
    }

    @available(iOS 16, macOS 13, *)
    @Test("An ext value that is not the WebKit short identifier stays", .timeLimit(.minutes(1)))
    func otherExtValueStays() throws {
        let url = "https://www.tampermonkey.net/installed.php?ext=gcal"
        #expect(try fixed(url) == url)
    }

    @available(iOS 16, macOS 13, *)
    @Test("An http URL stays", .timeLimit(.minutes(1)))
    func httpURLStays() throws {
        let url = "http://www.tampermonkey.net/installed.php?ext=C26C"
        #expect(try fixed(url) == url)
    }
}
