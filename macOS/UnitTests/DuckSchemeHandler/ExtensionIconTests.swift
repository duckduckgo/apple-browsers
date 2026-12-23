//
//  ExtensionIconTests.swift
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
import AutofillResources
import NewTabPage
import PrivacyConfig
import WebKit
import XCTest

@testable import DuckDuckGo_Privacy_Browser

@MainActor
final class ExtensionIconTests: XCTestCase {

    func testPasswordManagerIconsResolveToBundledPNGs() throws {
        let icons: [ExtensionsCatalogSubfeature: String] = [
            .onePassword: "1password",
            .bitwarden: "bitwarden",
            .lastPass: "lastpass",
            .iCloudPasswords: "icloudpasswords",
            .protonPass: "protonpass",
            .dashlane: "dashlane",
            .nordPass: "nordpass",
            .roboForm: "roboform"
        ]
        let handler = ExtensionIconSchemeHandler()
        let webView = WKWebView()
        for (entry, name) in icons {
            let icon = try XCTUnwrap(ExtensionIcon(entry: entry))
            XCTAssertEqual(icon.url.absoluteString, "duck://extension-icon/\(name).png")
            let task = MockSchemeTask(request: URLRequest(url: icon.url))
            handler.webView(webView, start: task)

            let response = try XCTUnwrap(task.response as? HTTPURLResponse)
            XCTAssertEqual(response.statusCode, 200)
            XCTAssertEqual(response.mimeType, "image/png")
            let data = try XCTUnwrap(task.data)
            XCTAssertEqual(response.expectedContentLength, Int64(data.count))
            XCTAssertEqual(data, NSDataAsset(name: "extension-icon-\(name)")?.data)
            XCTAssertNotNil(NSImage(data: data))
            XCTAssertTrue(task.didFinishCalled)
        }
        XCTAssertNil(ExtensionIcon(entry: .darkReader))
    }

    func testOverlayOnlyServesKnownIconURLs() throws {
        let handler = ExtensionIconSchemeHandler()
        let webView = WKWebView()
        for value in [
            "duck://extension-icon/unknown.png",
            "duck://extension-icon/1password",
            "duck://extension-icon/1password.svg",
            "duck://extension-icon/extra/1password.png",
            "duck://extension-icon/1password.png?size=80",
            "duck://extensions/1password.png",
            "duck://extensions/api/list",
            "https://extension-icon/1password.png"
        ] {
            let task = MockSchemeTask(request: URLRequest(url: try XCTUnwrap(URL(string: value))))
            handler.webView(webView, start: task)

            XCTAssertEqual((task.response as? HTTPURLResponse)?.statusCode, 404, value)
            XCTAssertEqual(task.data, Data(), value)
            XCTAssertTrue(task.didFinishCalled, value)
        }
    }

    func testNewTabPageCanLoadExtensionIcon() async throws {
        let configuration = WKWebViewConfiguration()
        configuration.applyNewTabPageWebViewConfiguration(with: MockFeatureFlagger(), newTabPageUserScript: NewTabPageUserScript())
        try await assertIconLoads(using: configuration) { webView in
            webView.load(URLRequest(url: .newtab))
        }
    }

    func testAutofillOverlayCanLoadExtensionIcon() async throws {
        let configuration = ContentOverlayViewController.makeWebViewConfiguration(debugScriptEnabled: false)
        let url = try XCTUnwrap(AutofillResources.bundle.url(forResource: "TopAutofill", withExtension: "html"))
        try await assertIconLoads(using: configuration) { webView in
            webView.loadFileURL(url, allowingReadAccessTo: url.deletingLastPathComponent())
        }
    }

    private final class PageLoadDelegate: NSObject, WKNavigationDelegate {
        let pageLoaded = XCTestExpectation(description: "Promo page loaded")

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            pageLoaded.fulfill()
        }
    }

    private func assertIconLoads(using configuration: WKWebViewConfiguration, load: (WKWebView) -> Void) async throws {
        configuration.websiteDataStore = .nonPersistent()
        let webView = WKWebView(frame: .zero, configuration: configuration)
        let delegate = PageLoadDelegate()
        webView.navigationDelegate = delegate
        load(webView)
        await fulfillment(of: [delegate.pageLoaded], timeout: 10)

        // Allow only local images, even if the test machine is online.
        let width = try await webView.callAsyncJavaScript("""
            const policy = document.createElement('meta')
            policy.httpEquiv = 'Content-Security-Policy'
            policy.content = 'img-src duck:'
            document.head.appendChild(policy)
            const image = new Image()
            image.src = 'duck://extension-icon/1password.png'
            await image.decode()
            return image.naturalWidth
            """, arguments: [:], in: nil, contentWorld: .page)
        XCTAssertEqual(width as? Int, 80)
    }
}
