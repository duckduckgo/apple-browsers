//
//  ErrorPageHTMLFactoryTests.swift
//
//  Copyright © 2024 DuckDuckGo. All rights reserved.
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
import MaliciousSiteProtection
import OfflineGames
import PrivacyConfig
import SpecialErrorPages
import WebKit
import XCTest

@testable import DuckDuckGo_Privacy_Browser

class ErrorPageHTMLFactoryTests: XCTestCase {

    func testPhishingErrorTemplate() {
        let url = URL(string: "https://example.com")!
        let error = MaliciousSiteError(code: .phishing, failingUrl: url)
        let html = ErrorPageHTMLFactory.html(for: WKError(_nsError: error as NSError), themeName: .default)

        XCTAssertNotNil(html)
        XCTAssertTrue(html.contains("Phishing")) // Check if the HTML contains "Phishing"
        XCTAssertFalse(html.contains("window.configureErrorPageLink({"))
        XCTAssertFalse(html.contains(URL.errorPageReportBrokenSite.absoluteString))
    }

    func testMalwareErrorTemplate() {
        let url = URL(string: "https://example.com")!
        let error = MaliciousSiteError(code: .malware, failingUrl: url)
        let html = ErrorPageHTMLFactory.html(for: WKError(_nsError: error as NSError), themeName: .default)

        XCTAssertNotNil(html)
        XCTAssertTrue(html.contains("Malware")) // Check if the HTML contains "Malware"
    }

    func testScamErrorTemplate() {
        let url = URL(string: "https://example.com")!
        let error = MaliciousSiteError(code: .scam, failingUrl: url)
        let html = ErrorPageHTMLFactory.html(for: WKError(_nsError: error as NSError), themeName: .default)

        XCTAssertNotNil(html)
        XCTAssertTrue(html.contains("Scam")) // Check if the HTML contains "Scam"
    }

    func testDefaultErrorTemplate() {
        let url = URL(string: "https://example.com")!
        let error = NSError(domain: "TestDomain", code: 999, userInfo: [NSURLErrorFailingURLErrorKey: url])
        let html = ErrorPageHTMLFactory.html(for: WKError(_nsError: error as NSError), header: "Custom Header", themeName: .default)

        XCTAssertNotNil(html)
        XCTAssertTrue(html.contains("Custom Header")) // Check if the custom header is included in the HTML
    }

    func testDefaultErrorTemplate_WhenNetworkTimeoutError() {
        let url = URL(string: "https://example.com")!
        let networkTimeoutError = NSError(domain: NSURLErrorDomain, code: NSURLErrorTimedOut, userInfo: [NSURLErrorFailingURLErrorKey: url])
        let html = ErrorPageHTMLFactory.html(for: WKError(_nsError: networkTimeoutError as NSError), themeName: .default)

        XCTAssertNotNil(html)
        XCTAssertTrue(html.contains("NSURLErrorDomain")) // Check if the domain is included in the HTML
    }

    func testThemeVariableGetsReplacedWithThemeName() {
        let url = URL(string: "https://example.com")!
        let networkTimeoutError = NSError(domain: NSURLErrorDomain, code: NSURLErrorTimedOut, userInfo: [NSURLErrorFailingURLErrorKey: url])
        let html = ErrorPageHTMLFactory.html(for: WKError(_nsError: networkTimeoutError as NSError), themeName: .violet)

        XCTAssertNotNil(html)
        XCTAssertTrue(html.contains("violet"))
        XCTAssertFalse(html.contains("$THEME_VARIANT$"))
    }

    func testWhenErrorIsWebContentProcessTerminatedThenReportBrokenSiteLinkIsConfigured() {
        let error = WKError(.webContentProcessTerminated)
        let html = ErrorPageHTMLFactory.html(for: error, themeName: .violet)

        XCTAssertTrue(html.contains("window.configureErrorPageLink({"))
        XCTAssertTrue(html.contains(UserText.sendFeedback))
        XCTAssertTrue(html.contains("window.location.href = '\(URL.errorPageReportBrokenSite.absoluteString)'"))
        XCTAssertFalse(html.contains("$ERROR_PAGE_LINK_CONFIGURATION$"))
        XCTAssertTrue(html.contains("violet"))
        XCTAssertFalse(html.contains("$THEME_VARIANT$"))
    }

    func testWhenErrorIsNotWebContentProcessTerminatedThenReportBrokenSiteLinkIsNotConfigured() {
        let error = WKError(.unknown)
        let html = ErrorPageHTMLFactory.html(for: error, themeName: .default)

        XCTAssertFalse(html.contains("window.configureErrorPageLink({"))
        XCTAssertFalse(html.contains(URL.errorPageReportBrokenSite.absoluteString))
    }

    func testWhenLinkTextContainsJavaScriptControlCharactersThenItIsEscaped() {
        let error = WKError(.webContentProcessTerminated)
        let configuration = ErrorPageHTMLConfiguration(
            linkText: "Send 'feedback'\n</script>\u{2028}&",
            linkFunction: "function() {}"
        )
        let html = ErrorPageHTMLTemplate(error: error, header: "Header", configuration: configuration).makeHTMLFromTemplate()

        XCTAssertTrue(html.contains("text: 'Send \\'feedback\\'\\n\\u003C/script\\u003E\\u2028\\u0026'"))
        XCTAssertTrue(html.contains("onClick: function() {}"))
    }

    func testWhenOfflineAndGamesAreOfferedThenTheGamesCardIsShown() throws {
        let error = WKError(_nsError: URLError(.notConnectedToInternet, userInfo: [NSURLErrorFailingURLErrorKey: URL(string: "https://example.com")!]) as NSError)
        let html = ErrorPageHTMLFactory.html(for: error, themeName: .default, offersGames: true)

        XCTAssertTrue(html.contains("id=\"dax-card\""))
        XCTAssertTrue(html.contains(UserText.offlineGamesCardTitle))
        XCTAssertTrue(html.contains(UserText.offlineGamesCardSubtitle(gameCount: try XCTUnwrap(OfflineGame.gameCount))))
        XCTAssertTrue(html.contains(">\(UserText.offlineGamesCardPlay)</button>"))
        XCTAssertFalse(html.contains("$GAMES_"))
        XCTAssertTrue(html.contains("window.daxPlay = function() { location.href = 'duck://games/"))
    }

    func testWhenGamesAreNotOfferedThenTheOfflinePageHasNoGamesCard() {
        let error = WKError(_nsError: URLError(.notConnectedToInternet) as NSError)
        let html = ErrorPageHTMLFactory.html(for: error, themeName: .default, offersGames: false)

        XCTAssertFalse(html.contains("dax-card"))
        XCTAssertFalse(html.contains("daxPlay"))
    }

    func testWhenTheErrorIsNotAMissingConnectionThenTheGamesCardIsNotShown() {
        let error = WKError(_nsError: URLError(.timedOut) as NSError)
        let html = ErrorPageHTMLFactory.html(for: error, themeName: .default, offersGames: true)

        XCTAssertFalse(html.contains("dax-card"))
    }
}
