//
//  TabTests.swift
//
//  Copyright © 2020 DuckDuckGo. All rights reserved.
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

import AppKitExtensions
import Combine
import FeatureFlags_macOS
import DDGNavigation
import PrivacyConfig
import PrivacyConfigTestsUtils
import SharedTestUtilities
import WebExtensions
import WebKit
import XCTest

@testable import DuckDuckGo_Privacy_Browser

// swiftlint:disable opening_brace
final class TabTests: XCTestCase {

    struct URLs {
        let url = URL(string: "http://testhost.com/")!
        let url1 = URL(string: "https://localhost/1")!
        let url2 = URL(string: "http://something-else.biz/2")!
        let url3 = URL(string: "https://local-domain/3")!
    }
    let urls = URLs()

    var tab: Tab!
    var contentBlockingMock: ContentBlockingMock!
    var privacyFeaturesMock: AnyPrivacyFeatures!
    var privacyConfiguration: MockPrivacyConfiguration {
        contentBlockingMock.privacyConfigurationManager.privacyConfig as! MockPrivacyConfiguration
    }

    var schemeHandler: TestSchemeHandler!
    private var cancellables: Set<AnyCancellable>!

    override func setUp() {
        contentBlockingMock = ContentBlockingMock()
        privacyFeaturesMock = AppPrivacyFeatures(contentBlocking: contentBlockingMock, httpsUpgradeStore: HTTPSUpgradeStoreMock())
        // disable waiting for CBR compilation on navigation
        privacyConfiguration.isFeatureEnabledCheck = { _, _ in
            return false
        }

        schemeHandler = TestSchemeHandler()
        cancellables = []
    }

    override func tearDown() {
        tab = nil
        TestTabExtensionsBuilder.shared = .default
        contentBlockingMock = nil
        privacyFeaturesMock = nil
        schemeHandler = nil
        cancellables = nil
    }

    // MARK: - Tab Content

    @MainActor func testWhenSettingURLThenTabTypeChangesToStandard() {
        tab = Tab(content: .settings(pane: .autofill), webViewConfiguration: schemeHandler.webViewConfiguration())
        XCTAssertEqual(tab.content, .settings(pane: .autofill))

        tab.url = URL.duckDuckGo
        XCTAssertEqual(tab.content, .url(.duckDuckGo, source: .link))
    }

    @MainActor func testSpecialTabsCanBePinned() {
        let tabs: [Tab.Content] = [
            .subscription(.aboutDuckDuckGo),
            .identityTheftRestoration(.aboutDuckDuckGo),
            .dataBrokerProtection(.subscribed),
            .anyHistoryPane,
            .settings(pane: .general),
            .newtab,
            .bookmarks
        ]

        for tab in tabs {
            XCTAssertTrue(tab.canBePinned)
        }
    }

    // MARK: - Web Extension Navigation

    @available(macOS 15.4, *)
    @MainActor
    func testWhenExtensionOriginCaseChangesThenRegisteredOriginIsUsed() async throws {
        let webExtension = try await makeWebExtension(name: "Navigation Test", pages: [
            "intro.html": "<html><body>Intro</body></html>",
            "tutorial.html": "<html><body>Tutorial</body></html>"
        ])
        let controller = WKWebExtensionController(configuration: .nonPersistent())
        let foreignContext = WKWebExtensionContext(for: webExtension)
        foreignContext.baseURL = URL(string: "webkit-extension://foreign-extension/")!
        try controller.load(foreignContext)
        defer { try? controller.unload(foreignContext) }

        for host in ["owner-lower", "OWNER-UPPER"] {
            let context = WKWebExtensionContext(for: webExtension)
            context.baseURL = URL(string: "webkit-extension://\(host)/")!
            try controller.load(context)
            defer { try? controller.unload(context) }
            let configuration = try XCTUnwrap(context.webViewConfiguration)
            let webView = WebView(frame: .zero, configuration: configuration, featureFlagger: MockFeatureFlagger())
            let delegate = WebExtensionInternalSiteNavigationDelegate()
            webView.navigationDelegate = delegate
            var components = try XCTUnwrap(URLComponents(url: context.baseURL.appendingPathComponent("intro.html"), resolvingAgainstBaseURL: false))
            components.scheme = "WEBKIT-EXTENSION"
            components.host = host == host.lowercased() ? host.uppercased() : host.lowercased()
            let ownerURL = try XCTUnwrap(components.url)
            tab = Tab(content: .webExtensionUrl(ownerURL), webViewConfiguration: schemeHandler.webViewConfiguration())
            webView.uiDelegate = tab
            let frame = WKFrameInfo.mock(for: webView)
            XCTAssertNil(webView.url)

            let initialAction = MockWKNavigationAction(request: URLRequest(url: ownerURL), targetFrame: frame, sourceFrame: frame)
            let initialPolicy = await delegate.webView(webView, decidePolicyFor: initialAction)
            let introLoaded = keyValueObservingExpectation(for: webView, keyPath: "loading", expectedValue: false)
            await fulfillment(of: [introLoaded], timeout: 5)
            XCTAssertEqual(initialPolicy, .cancel)
            XCTAssertEqual(webView.url, context.baseURL.appendingPathComponent("intro.html"))

            components.percentEncodedPath = "/tutorial.html"
            components.percentEncodedQuery = "type=practice%2Ftest&value=a+b"
            components.percentEncodedFragment = "step%2F1"
            let action = MockWKNavigationAction(request: URLRequest(url: try XCTUnwrap(components.url)), targetFrame: frame, sourceFrame: frame)
            let policy = await delegate.webView(webView, decidePolicyFor: action)
            let tutorialLoaded = keyValueObservingExpectation(for: webView, keyPath: "loading", expectedValue: false)
            await fulfillment(of: [tutorialLoaded], timeout: 5)

            components.scheme = context.baseURL.scheme
            components.host = context.baseURL.host
            XCTAssertEqual(policy, .cancel)
            XCTAssertEqual(webView.url?.absoluteString, components.url?.absoluteString)
            let body: String? = try await webView.evaluateJavaScript("document.body.textContent")
            XCTAssertEqual(body, "Tutorial")

            let allowedURLs = [
                try XCTUnwrap(components.url),
                URL(string: "webkit-extension://FOREIGN-EXTENSION/tutorial.html")!,
                URL(string: "webkit-extension://\(host):1234/tutorial.html")!,
                URL(string: "webkit-extension://\(host).foreign-extension/tutorial.html")!,
                URL(string: "webkit-extension://\(host)@FOREIGN-EXTENSION/tutorial.html")!
            ]
            for allowedURL in allowedURLs {
                let allowedAction = MockWKNavigationAction(request: URLRequest(url: allowedURL), targetFrame: frame, sourceFrame: frame)
                let allowedPolicy = await delegate.webView(webView, decidePolicyFor: allowedAction)
                XCTAssertEqual(allowedPolicy, .allow, allowedURL.absoluteString)
                XCTAssertEqual(webView.url?.absoluteString, components.url?.absoluteString)
            }
            webView.uiDelegate = nil
            let ownerlessPolicy = await delegate.webView(webView, decidePolicyFor: action)
            XCTAssertEqual(ownerlessPolicy, .allow)
            XCTAssertEqual(webView.url?.absoluteString, components.url?.absoluteString)
        }
    }

    @available(macOS 15.4, *)
    @MainActor
    func testWhenExtensionPageSubmitsToCurrentURLThenOriginalRequestIsLoaded() async throws {
        var requests: [URLRequest] = []
        schemeHandler.middleware = [{ request in
            requests.append(request)
            return .ok(.html("<html><body>Submitted</body></html>"))
        }]
        tab = Tab(content: .none, webViewConfiguration: schemeHandler.webViewConfiguration(), privacyFeatures: privacyFeaturesMock)
        let extensionView = WebView(frame: .zero, configuration: schemeHandler.webViewConfiguration(), featureFlagger: MockFeatureFlagger())
        extensionView.uiDelegate = tab
        let frame = WKFrameInfo.mock(for: extensionView)
        let delegate = WebExtensionInternalSiteNavigationDelegate()

        let initialNavigation = expectation(description: "initial GET finished")
        let initialCancellable = tab.webViewDidFinishNavigationPublisher.first().sink { initialNavigation.fulfill() }
        tab.setContent(.url(urls.url1, source: .ui))
        await fulfillment(of: [initialNavigation], timeout: 5)
        initialCancellable.cancel()

        for submission in 1...2 {
            var request = URLRequest(url: urls.url1, cachePolicy: .reloadIgnoringLocalCacheData)
            request.httpMethod = "POST"
            request.httpBody = Data("submission=\(submission)".utf8)
            request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
            request.setValue("extension-form", forHTTPHeaderField: "X-Test-Source")
            let action = MockWKNavigationAction(request: request, targetFrame: frame, sourceFrame: frame)
            let finished = expectation(description: "POST \(submission) finished")
            let cancellable = tab.webViewDidFinishNavigationPublisher.first().sink { finished.fulfill() }

            let policy = await delegate.webView(extensionView, decidePolicyFor: action)
            await fulfillment(of: [finished], timeout: 5)
            cancellable.cancel()

            XCTAssertEqual(policy, .cancel)
            XCTAssertEqual(requests.count, submission + 1)
            let received = try XCTUnwrap(requests.last)
            XCTAssertEqual(received.httpMethod, "POST")
            XCTAssertEqual(received.httpBody, request.httpBody)
            XCTAssertEqual(received.value(forHTTPHeaderField: "Content-Type"), request.value(forHTTPHeaderField: "Content-Type"))
            XCTAssertEqual(received.value(forHTTPHeaderField: "X-Test-Source"), "extension-form")
            XCTAssertEqual(received.cachePolicy, request.cachePolicy)
            XCTAssertEqual(tab.content, .url(urls.url1, source: .ui))
        }
    }

    @MainActor
    func testWhenRequestDoesNotMatchContentThenTabStaysUnchanged() {
        tab = Tab(content: .none, webViewConfiguration: schemeHandler.webViewConfiguration())
        tab.title = "Original title"

        let navigation = tab.setContent(.url(urls.url1, source: .ui), request: URLRequest(url: urls.url2))

        XCTAssertNil(navigation)
        XCTAssertEqual(tab.content, .none)
        XCTAssertEqual(tab.title, "Original title")
        XCTAssertNil(tab.webView.url)
        XCTAssertFalse(tab.webView.isLoading)
    }

    @MainActor
    func testWhenContentChangesAreDisabledThenExplicitRequestIsNotLoaded() {
        tab = Tab(content: .none, webViewConfiguration: schemeHandler.webViewConfiguration())
        tab.contentChangeEnabled = false

        let navigation = tab.setContent(.url(urls.url1, source: .ui), request: URLRequest(url: urls.url1))

        XCTAssertNil(navigation)
        XCTAssertEqual(tab.content, .none)
        XCTAssertNil(tab.webView.url)
        XCTAssertFalse(tab.webView.isLoading)
    }

    @available(macOS 15.4, *)
    @MainActor
    func testWhenExtensionPagesNavigateThenEachOwningTabChanges() async {
        let firstTab = Tab(content: .none, webViewConfiguration: schemeHandler.webViewConfiguration())
        let secondTab = Tab(content: .none, webViewConfiguration: schemeHandler.webViewConfiguration())
        let firstExtensionView = WebView(frame: .zero, configuration: schemeHandler.webViewConfiguration(), featureFlagger: MockFeatureFlagger())
        let secondExtensionView = WebView(frame: .zero, configuration: schemeHandler.webViewConfiguration(), featureFlagger: MockFeatureFlagger())
        firstExtensionView.uiDelegate = firstTab
        secondExtensionView.uiDelegate = secondTab
        firstTab.webExtensionPageWebView = firstExtensionView
        secondTab.webExtensionPageWebView = secondExtensionView
        let firstWindow = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 64, height: 48),
                                   styleMask: .borderless, backing: .buffered, defer: false)
        let secondWindow = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 64, height: 48),
                                    styleMask: .borderless, backing: .buffered, defer: false)
        firstWindow.contentView = firstExtensionView
        secondWindow.contentView = secondExtensionView
        let delegate = WebExtensionInternalSiteNavigationDelegate()
        let firstFrame = WKFrameInfo.mock(for: firstExtensionView)
        let firstAction = MockWKNavigationAction(request: URLRequest(url: urls.url1),
                                                 targetFrame: firstFrame, sourceFrame: firstFrame)

        let firstPolicy = await delegate.webView(firstExtensionView, decidePolicyFor: firstAction)

        XCTAssertEqual(firstPolicy, .cancel)
        XCTAssertEqual(firstTab.content, .url(urls.url1, source: .ui))
        XCTAssertEqual(secondTab.content, .none)

        let secondFrame = WKFrameInfo.mock(for: secondExtensionView)
        let secondAction = MockWKNavigationAction(request: URLRequest(url: urls.url2),
                                                  targetFrame: secondFrame, sourceFrame: secondFrame)
        let secondPolicy = await delegate.webView(secondExtensionView, decidePolicyFor: secondAction)

        XCTAssertEqual(secondPolicy, .cancel)
        XCTAssertEqual(firstTab.content, .url(urls.url1, source: .ui))
        XCTAssertEqual(secondTab.content, .url(urls.url2, source: .ui))
        withExtendedLifetime((firstTab, secondTab, firstWindow, secondWindow)) {}
    }

    @available(macOS 15.4, *)
    @MainActor
    func testWhenExtensionPageNavigatesToNonWebURLThenOwningTabStaysUnchanged() async throws {
        tab = Tab(content: .none, webViewConfiguration: schemeHandler.webViewConfiguration())
        let extensionView = WebView(frame: .zero, configuration: schemeHandler.webViewConfiguration(), featureFlagger: MockFeatureFlagger())
        extensionView.uiDelegate = tab
        let frame = WKFrameInfo.mock(for: extensionView)
        let delegate = WebExtensionInternalSiteNavigationDelegate()

        for value in [
            "data:text/html,<h1>Blocked</h1>",
            "DaTa:text/html,<h1>Blocked</h1>",
            "blob:https://example.com/0D6A3D0E-6E0B-4E9B-9C8D-1F2A3B4C5D6E",
            "file:///tmp/extension-navigation.html",
            "javascript:alert(1)",
            "about:blank",
            "mailto:test@example.com",
            "custom-scheme://example/page"
        ] {
            let url = try XCTUnwrap(URL(string: value))
            let action = MockWKNavigationAction(request: URLRequest(url: url), targetFrame: frame, sourceFrame: frame)

            let policy = await delegate.webView(extensionView, decidePolicyFor: action)

            XCTAssertEqual(policy, .cancel, value)
            XCTAssertEqual(tab.content, .none, value)
            XCTAssertNil(tab.webView.url, value)
            XCTAssertFalse(tab.webView.isLoading, value)
        }
    }

    @available(macOS 15.4, *)
    @MainActor
    func testWhenExtensionPageNavigatesToWebURLWithUppercaseSchemeThenOwningTabChanges() async throws {
        for value in ["HTTP://example.com/", "HTTPS://example.com/", "hTtPs://example.com/"] {
            tab = Tab(content: .none, webViewConfiguration: schemeHandler.webViewConfiguration())
            let frame = WKFrameInfo.mock(for: tab.webView)
            let url = try XCTUnwrap(URL(string: value))
            let action = MockWKNavigationAction(request: URLRequest(url: url), targetFrame: frame, sourceFrame: frame)

            let policy = await WebExtensionInternalSiteNavigationDelegate().webView(tab.webView, decidePolicyFor: action)

            XCTAssertEqual(policy, .cancel, value)
            XCTAssertEqual(tab.content, .url(url, source: .ui), value)
        }
    }

    @available(macOS 15.4, *)
    @MainActor
    func testWhenExtensionPageHasNoOwnerThenExternalNavigationIsCancelled() async {
        let webView = WebView(frame: .zero, configuration: schemeHandler.webViewConfiguration(), featureFlagger: MockFeatureFlagger())
        let frame = WKFrameInfo.mock(for: webView)
        let action = MockWKNavigationAction(request: URLRequest(url: urls.url1), targetFrame: frame, sourceFrame: frame)

        let policy = await WebExtensionInternalSiteNavigationDelegate().webView(webView, decidePolicyFor: action)

        XCTAssertEqual(policy, .cancel)
    }

    @available(macOS 15.4, *)
    @MainActor
    func testWhenExtensionPageClicksADownloadLinkThenTheLinkIsDownloadedRatherThanOpened() async {
        tab = Tab(content: .none, webViewConfiguration: schemeHandler.webViewConfiguration())
        let frame = WKFrameInfo.mock(for: tab.webView)
        let url = URL(string: "blob:webkit-extension://example/0D6A3D0E-6E0B-4E9B-9C8D-1F2A3B4C5D6E")!
        let action = MockWKNavigationAction(request: URLRequest(url: url), targetFrame: frame, sourceFrame: frame, shouldPerformDownload: true)

        let policy = await WebExtensionInternalSiteNavigationDelegate().webView(tab.webView, decidePolicyFor: action)

        XCTAssertEqual(policy, .download)
        XCTAssertEqual(tab.content, .none)
    }

    @available(macOS 15.4, *)
    @MainActor
    func testWhenExtensionPageNavigatesInternallyThenNavigationIsAllowed() async {
        tab = Tab(content: .none, webViewConfiguration: schemeHandler.webViewConfiguration())
        let frame = WKFrameInfo.mock(for: tab.webView)
        let url = URL(string: "webkit-extension://example/app.html")!
        let action = MockWKNavigationAction(request: URLRequest(url: url), targetFrame: frame, sourceFrame: frame)

        let policy = await WebExtensionInternalSiteNavigationDelegate().webView(tab.webView, decidePolicyFor: action)

        XCTAssertEqual(policy, .allow)
        XCTAssertEqual(tab.content, .none)
    }

    @available(macOS 15.4, *)
    @MainActor
    func testWhenExtensionUpdatesTabURLThenContentMatchesURLType() async throws {
        let context = WKWebExtensionContext(for: try await makeWebExtension(name: "Tab Update Test"))
        tab = Tab(content: .none, webViewConfiguration: schemeHandler.webViewConfiguration())

        let extensionURL = URL(string: "webkit-extension://example/app/app.html#/page/ready")!
        try await tab.loadURL(extensionURL, for: context)
        XCTAssertEqual(tab.content, .webExtensionUrl(extensionURL))

        try await tab.loadURL(urls.url1, for: context)
        XCTAssertEqual(tab.content, .url(urls.url1, source: .ui))
    }

    @available(macOS 15.4, *)
    @MainActor
    func testWhenContentIsExtensionPageThenTabWebViewLoadsStandInWithoutError() async throws {
        let controller = WKWebExtensionController(configuration: .nonPersistent())
        let context = WKWebExtensionContext(for: try await makeWebExtension(name: "Tab Load Test", pages: [
            "app.html": "<html><body>App</body></html>"
        ]))
        context.baseURL = URL(string: "webkit-extension://example/")!
        try controller.load(context)
        defer { try? controller.unload(context) }
        let manager = StubWebExtensionManager(context: context)
        tab = Tab(content: .none,
                  webViewConfiguration: try XCTUnwrap(context.webViewConfiguration),
                  webExtensionManagerProvider: { manager })

        let extensionURL = URL(string: "webkit-extension://example/app.html")!

        try await tab.setContent(.webExtensionUrl(extensionURL))?.result.get()

        XCTAssertEqual(tab.webView.url, extensionURL)
        XCTAssertNil(tab.error)
    }

    @available(macOS 15.4, *)
    @MainActor
    func testWhenNoLoadedExtensionServesPageThenTabWebViewLoadsIt() async throws {
        let controller = WKWebExtensionController(configuration: .nonPersistent())
        let context = WKWebExtensionContext(for: try await makeWebExtension(name: "Tab Load Test"))
        context.baseURL = URL(string: "webkit-extension://example/")!
        try controller.load(context)
        defer { try? controller.unload(context) }
        let manager = StubWebExtensionManager(context: nil)
        tab = Tab(content: .none,
                  webViewConfiguration: try XCTUnwrap(context.webViewConfiguration),
                  webExtensionManagerProvider: { manager })
        let extensionURL = URL(string: "webkit-extension://missing/app.html")!

        tab.setContent(.webExtensionUrl(extensionURL))

        XCTAssertEqual(tab.webView.url, extensionURL)
    }

    @available(macOS 15.4, *)
    @MainActor
    func testWhenExtensionPageReplacesPendingNavigationThenContentStaysOnExtensionPage() async throws {
        let extensionURL = URL(string: "webkit-extension://example/app.html")!
        tab = try await makeTabWithLoadedWebExtension()

        tab.setContent(.url(urls.url1, source: .link))
        try await tab.setContent(.webExtensionUrl(extensionURL))?.result.get()

        XCTAssertEqual(tab.content, .webExtensionUrl(extensionURL))
    }

    @available(macOS 15.4, *)
    @MainActor
    func testWhenGoingBackAndForwardAroundExtensionPageThenContentFollowsHistory() async throws {
        let extensionURL = URL(string: "webkit-extension://example/app.html")!
        tab = try await makeTabWithLoadedWebExtension()
        try await tab.setContent(.url(urls.url, source: .link))?.result.get()
        try await tab.setContent(.url(urls.url1, source: .link))?.result.get()
        try await tab.setContent(.webExtensionUrl(extensionURL))?.result.get()

        try await tab.goBack()?.result.get()
        XCTAssertEqual(tab.content, .url(urls.url1, source: .historyEntry))

        try await tab.goForward()?.result.get()
        XCTAssertEqual(tab.content, .webExtensionUrl(extensionURL))
        XCTAssertNil(tab.error)
    }

    @available(macOS 15.4, *)
    @MainActor
    func testWhenExtensionPageIsReloadedThenTabShowsNoError() async throws {
        let extensionURL = URL(string: "webkit-extension://example/app.html")!
        tab = try await makeTabWithLoadedWebExtension()
        try await tab.setContent(.webExtensionUrl(extensionURL))?.result.get()

        _ = await tab.reload()?.result
        await waitForNavigationToEnd()

        XCTAssertEqual(tab.content, .webExtensionUrl(extensionURL))
        XCTAssertNil(tab.error)
    }

    /// A tab whose web view serves websites, with `webkit-extension://example/` pages served by a loaded extension.
    @available(macOS 15.4, *)
    @MainActor
    private func makeTabWithLoadedWebExtension() async throws -> Tab {
        let controller = WKWebExtensionController(configuration: .nonPersistent())
        let context = WKWebExtensionContext(for: try await makeWebExtension(name: "Loaded Extension"))
        context.baseURL = URL(string: "webkit-extension://example/")!
        try controller.load(context)
        addTeardownBlock { @MainActor in try? controller.unload(context) }
        let manager = StubWebExtensionManager(context: context)
        schemeHandler.middleware = [{ _ in .ok(.html("")) }]

        return Tab(content: .none,
                   webViewConfiguration: schemeHandler.webViewConfiguration(),
                   webExtensionManagerProvider: { manager })
    }

    /// The stand-in that replaces a failed load finishes in a navigation of its own.
    @MainActor
    private func waitForNavigationToEnd() async {
        let eNavigationEnded = expectation(description: "navigation ended")
        let cancellable = tab.navigationDidEndPublisher.first().sink { _ in eNavigationEnded.fulfill() }
        await fulfillment(of: [eNavigationEnded], timeout: 5)
        cancellable.cancel()
    }

    @available(macOS 15.4, *)
    @MainActor
    func testWhenExtensionSubframeNavigatesThenOwningTabStaysUnchanged() async {
        tab = Tab(content: .none, webViewConfiguration: schemeHandler.webViewConfiguration())
        let frame = WKFrameInfo.mock(for: tab.webView, isMain: false)
        let delegate = WebExtensionInternalSiteNavigationDelegate()
        for url in [urls.url1, URL(string: "about:blank")!, URL(string: "webkit-extension://example/frame.html")!] {
            let action = MockWKNavigationAction(request: URLRequest(url: url), targetFrame: frame, sourceFrame: frame)

            let policy = await delegate.webView(tab.webView, decidePolicyFor: action)

            XCTAssertEqual(policy, .allow)
            XCTAssertEqual(tab.content, .none)
        }
    }

    @available(macOS 15.4, *)
    @MainActor
    func testWhenExtensionNavigationHasNoTargetFrameThenOwningTabStaysUnchanged() async {
        tab = Tab(content: .none, webViewConfiguration: schemeHandler.webViewConfiguration())
        let frame = WKFrameInfo.mock(for: tab.webView)
        let action = MockWKNavigationAction(request: URLRequest(url: urls.url1), targetFrame: nil, sourceFrame: frame)

        let policy = await WebExtensionInternalSiteNavigationDelegate().webView(tab.webView, decidePolicyFor: action)

        XCTAssertEqual(policy, .allow)
        XCTAssertEqual(tab.content, .none)
    }

    // MARK: - Web Extension APIs

    @available(macOS 15.4, *)
    @MainActor
    func testUnsupportedExtensionAPIsReturnErrorsWithoutTrapping() async throws {
        let context = WKWebExtensionContext(for: try await makeWebExtension(name: "Unsupported API Test"))
        tab = Tab(content: .none, webViewConfiguration: schemeHandler.webViewConfiguration())
        let calls: [String: () async throws -> Void] = [
            "tabs.setZoom": { try await self.tab.setZoomFactor(2, for: context) },
            "tabs.toggleReaderMode": { try await self.tab.setReaderModeActive(true, for: context) },
            "tabs.update.openerTabId": { try await self.tab.setParentTab(nil, for: context) },
            "tabs.update.highlighted": { try await self.tab.setSelected(false, for: context) }
        ]
        for (api, call) in calls {
            do {
                try await call()
                XCTFail("Unsupported API succeeded: \(api)")
            } catch {
                XCTAssertEqual((error as NSError).domain, "WebExtensionUnsupportedAPI")
                XCTAssertTrue(error.localizedDescription.contains(api))
            }
        }

        let missingTabCalls: [String: () async throws -> Void] = [
            "pin": { try await self.tab.setPinned(true, for: context) },
            "unpin": { try await self.tab.setPinned(false, for: context) },
            "close": { try await self.tab.close(for: context) }
        ]
        for (operation, call) in missingTabCalls {
            do {
                try await call()
                XCTFail("Missing tab operation succeeded: \(operation)")
            } catch Tab.WebExtensionTabError.tabNotFound {
                // The missing tab is an extension error, not a browser assertion.
            } catch {
                XCTFail("Unexpected error for \(operation): \(error)")
            }
        }
    }

    @available(macOS 15.4, *)
    @MainActor
    func testWhenExtensionRequestsSnapshotThenExtensionPageIsCaptured() async throws {
        let controller = WKWebExtensionController(configuration: .nonPersistent())
        let context = try await loadWebExtensionContext(named: "Snapshot Test", host: "snapshot", into: controller)
        defer { try? controller.unload(context) }

        tab = Tab(content: .none, webViewConfiguration: schemeHandler.webViewConfiguration())
        let pageWebView = try await loadExtensionPage(of: context, into: tab)
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 64, height: 48),
                              styleMask: .borderless, backing: .buffered, defer: false)
        window.contentView = pageWebView
        pageWebView.frame = NSRect(x: 0, y: 0, width: 64, height: 48)

        let configuration = WKSnapshotConfiguration()
        configuration.afterScreenUpdates = false
        configuration.snapshotWidth = 32
        let snapshot = try await tab.snapshot(using: configuration, for: context)
        let image = try XCTUnwrap(snapshot)

        XCTAssertEqual(image.size.width, 32)
        XCTAssertEqual(image.size.height, 24)
        withExtendedLifetime(window) {}
    }

    /// Another extension with access to all URLs must not get the page's web view: WebKit injects scripts through it,
    /// so the script would run as the extension that owns the page.
    @available(macOS 15.4, *)
    @MainActor
    func testWhenTabShowsExtensionPageThenOnlyTheOwningExtensionGetsItsWebView() async throws {
        let controller = WKWebExtensionController(configuration: .nonPersistent())
        let owner = try await loadWebExtensionContext(named: "Owner", host: "owner", into: controller)
        defer { try? controller.unload(owner) }
        let other = try await loadWebExtensionContext(named: "Other", host: "other", into: controller)
        defer { try? controller.unload(other) }

        tab = Tab(content: .none, webViewConfiguration: schemeHandler.webViewConfiguration())
        let pageWebView = try await loadExtensionPage(of: owner, into: tab)

        XCTAssertTrue(tab.webView(for: owner) === pageWebView)
        XCTAssertNil(tab.webView(for: other))
    }

    @available(macOS 15.4, *)
    @MainActor
    func testWhenTabShowsWebsiteThenEveryExtensionGetsItsWebView() async throws {
        let controller = WKWebExtensionController(configuration: .nonPersistent())
        let context = try await loadWebExtensionContext(named: "Website Test", host: "website", into: controller)
        defer { try? controller.unload(context) }

        tab = Tab(content: .none, webViewConfiguration: schemeHandler.webViewConfiguration())

        XCTAssertTrue(tab.webView(for: context) === tab.webView)
    }

    @available(macOS 15.4, *)
    @MainActor
    private func loadWebExtensionContext(named name: String, host: String,
                                         into controller: WKWebExtensionController) async throws -> WKWebExtensionContext {
        let context = WKWebExtensionContext(for: try await makeWebExtension(name: name, pages: [
            "page.html": "<html><body style='background: red'>\(name)</body></html>"
        ]))
        context.baseURL = URL(string: "webkit-extension://\(host)/")!
        try controller.load(context)
        return context
    }

    /// Shows the context's page in the tab's extension page web view, as `BrowserTabViewController` does.
    @available(macOS 15.4, *)
    @MainActor
    private func loadExtensionPage(of context: WKWebExtensionContext, into tab: Tab) async throws -> DuckDuckGo_Privacy_Browser.WebView {
        let pageWebView = DuckDuckGo_Privacy_Browser.WebView(frame: .zero, configuration: try XCTUnwrap(context.webViewConfiguration),
                                                             featureFlagger: MockFeatureFlagger())
        tab.webExtensionPageWebView = pageWebView
        pageWebView.load(URLRequest(url: context.baseURL.appendingPathComponent("page.html")))
        let loaded = keyValueObservingExpectation(for: pageWebView, keyPath: "loading", expectedValue: false)
        await fulfillment(of: [loaded], timeout: 5)
        XCTAssertEqual(pageWebView.url, context.baseURL.appendingPathComponent("page.html"))
        return pageWebView
    }

    /// Pages stay on disk until teardown, so tests can load them.
    @available(macOS 15.4, *)
    @MainActor
    private func makeWebExtension(name: String, pages: [String: String] = [:]) async throws -> WKWebExtension {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: directory) }
        try #"{"manifest_version":3,"name":"\#(name)","version":"1.0"}"#
            .write(to: directory.appendingPathComponent("manifest.json"), atomically: true, encoding: .utf8)
        for (page, html) in pages {
            try html.write(to: directory.appendingPathComponent(page), atomically: true, encoding: .utf8)
        }
        return try await WKWebExtension(resourceBaseURL: directory)
    }

    // MARK: - Equality

    @MainActor func testWhenTabsAreIdenticalThenTheyAreEqual() {
        tab = Tab(content: .none, webViewConfiguration: schemeHandler.webViewConfiguration())
        let tab2 = tab

        XCTAssert(tab == tab2)
    }

    @MainActor func testWhenTabsArentIdenticalThenTheyArentEqual() {
        tab = Tab(content: .none, webViewConfiguration: schemeHandler.webViewConfiguration())
        tab.url = URL.duckDuckGo
        let tab2 = Tab(content: .none, webViewConfiguration: schemeHandler.webViewConfiguration())
        tab2.url = URL.duckDuckGo

        XCTAssert(tab != tab2)
    }

    // MARK: - "Crash Tab" functionality

    @MainActor func testWhenUserIsNotInternalThenTabCannotBeCrashed() {
        let internalUserDecider = MockInternalUserDecider()
        internalUserDecider.isInternalUser = false

        let featureFlagger = MockFeatureFlagger(internalUserDecider: internalUserDecider)

        let tab = Tab(content: .newtab, featureFlagger: featureFlagger)
        XCTAssertFalse(tab.canKillWebContentProcess)
    }

    @MainActor func testWhenTabCrashDebugToolsFeatureFlagIsDisabledThenTabCannotBeCrashed() {
        let internalUserDecider = MockInternalUserDecider()
        internalUserDecider.isInternalUser = true

        let featureFlagger = MockFeatureFlagger(internalUserDecider: internalUserDecider)

        let tab = Tab(content: .newtab, featureFlagger: featureFlagger)
        XCTAssertFalse(tab.canKillWebContentProcess)
    }

    @MainActor func testWhenTabCrashDebugToolsFeatureFlagIsEnabledThenTabCanBeCrashed() {
        let internalUserDecider = MockInternalUserDecider()
        internalUserDecider.isInternalUser = true

        let featureFlagger = MockFeatureFlagger(internalUserDecider: internalUserDecider, featuresStub: [FeatureFlag.tabCrashDebugging.rawValue: true])

        let tab = Tab(content: .newtab, featureFlagger: featureFlagger)
        XCTAssertTrue(tab.canKillWebContentProcess)
    }

    // MARK: - User agent after a server redirect

    @MainActor func testWhenServerRedirectKeepsUserAgentThenItIsNotLoadedAgain() async {
        let isReissued = await isServerRedirectReissued(currentUserAgent: UserAgent.default, isFeatureOn: true)
        XCTAssertFalse(isReissued)
    }

    @MainActor func testWhenServerRedirectNeedsAnotherUserAgentThenItIsLoadedAgain() async {
        let isReissued = await isServerRedirectReissued(currentUserAgent: UserAgent.safari, isFeatureOn: true)
        XCTAssertTrue(isReissued)
    }

    @MainActor func testWhenUserAgentRedirectReissueIsOffThenServerRedirectIsNotLoadedAgain() async {
        let isReissued = await isServerRedirectReissued(currentUserAgent: UserAgent.safari, isFeatureOn: false)
        XCTAssertFalse(isReissued)
    }

    @MainActor private func isServerRedirectReissued(currentUserAgent: String, isFeatureOn: Bool) async -> Bool {
        let featureFlagger = MockFeatureFlagger(featuresStub: [FeatureFlag.userAgentRedirectReissue.rawValue: isFeatureOn])
        tab = Tab(content: .none, webViewConfiguration: schemeHandler.webViewConfiguration(), featureFlagger: featureFlagger)
        tab.webView.customUserAgent = currentUserAgent
        let frame = FrameInfo.mainFrame(for: tab.webView)
        let action = NavigationAction(request: URLRequest(url: urls.url),
                                      navigationType: .redirect(.server),
                                      currentHistoryItemIdentity: nil,
                                      redirectHistory: nil,
                                      isUserInitiated: false,
                                      sourceFrame: frame,
                                      targetFrame: frame,
                                      shouldDownload: false,
                                      mainFrameNavigation: nil)
        var preferences = NavigationPreferences.default

        if case .redirect = await tab.decidePolicy(for: action, preferences: &preferences) { return true }
        return false
    }

    // MARK: - Dialogs

    @MainActor func testWhenAlertDialogIsShowingChangingURLClearsDialog() {
        tab = Tab(content: .none, webViewConfiguration: schemeHandler.webViewConfiguration())
        tab.url = .duckDuckGo
        let webViewMock = WebViewMock()
        let frameInfo = WKFrameInfo.mock(for: webViewMock, isMain: true, securityOrigin: WKSecurityOriginMock.new(url: .duckDuckGo), request: URLRequest(url: .duckDuckGo))
        tab.webView(webViewMock, runJavaScriptAlertPanelWithMessage: "Alert", initiatedByFrame: frameInfo) { }
        XCTAssertNotNil(tab.userInteractionDialog)
        tab.url = .duckDuckGoMorePrivacyInfo
        XCTAssertNil(tab.userInteractionDialog)
    }

    @MainActor func testWhenDownloadDialogIsShowingChangingURLDoesNOTClearDialog() {
        // GIVEN
        tab = Tab(content: .none, webViewConfiguration: schemeHandler.webViewConfiguration(), extensionsBuilder: TestTabExtensionsBuilder(load: [DownloadsTabExtension.self]))
        tab.url = .duckDuckGo
        DownloadsPreferences(persistor: DownloadsPreferencesUserDefaultsPersistor()).alwaysRequestDownloadLocation = true
        tab.webView(WebViewMock(), saveDataToFile: Data(), suggestedFilename: "anything", mimeType: "application/pdf", originatingURL: .duckDuckGo)
        var expectedDialog: Tab.UserDialog?
        let expectation = expectation(description: "savePanelDialog published")
        tab.downloads?.savePanelDialogPublisher.sink(receiveValue: { userDialog in
            if let userDialog {
                expectation.fulfill()
                expectedDialog = userDialog
            }
        }).store(in: &cancellables)

        waitForExpectations(timeout: 1)
        // WHEN
        tab.url = .duckDuckGoMorePrivacyInfo

        // THEN
        XCTAssertNotNil(expectedDialog)
    }

    // MARK: - Back/Forward navigation

    @MainActor
    func testCanGoBack() throws {
        tab = Tab(content: .none, webViewConfiguration: schemeHandler.webViewConfiguration(), privacyFeatures: privacyFeaturesMock)

        var eCantGoBack = expectation(description: "canGoBack: false")
        var eCanGoBack: XCTestExpectation!
        let c = tab.$canGoBack.sink { canGoBack in
            if canGoBack {
                eCanGoBack.fulfill()
            } else {
                eCantGoBack.fulfill()
            }
        }
        var eCantGoForward = expectation(description: "canGoForward: false")
        var eCanGoForward: XCTestExpectation!
        let c2 = tab.$canGoForward.sink { canGoForward in
            if canGoForward {
                eCanGoForward.fulfill()
            } else {
                eCantGoForward.fulfill()
            }
        }
        var eDidFinishLoading = expectation(description: "isLoading: false")
        let c3 = tab.webView.publisher(for: \.isLoading).sink { isLoading in
            if !isLoading {
                eDidFinishLoading.fulfill()
            }
        }

        // initial: false
        waitForExpectations(timeout: 0)

        schemeHandler.middleware = [{ _ in
            .ok(.html(""))
        }]

        // after first navigation: false
        eDidFinishLoading = expectation(description: "didFinish 1")
        tab.setContent(.url(urls.url, source: .link))
        waitForExpectations(timeout: 5)

        // after second navigation: true
        eCanGoBack = expectation(description: "canGoBack: true")
        eDidFinishLoading = expectation(description: "gb_didFinish 2")
        tab.setContent(.url(urls.url1, source: .link))
        waitForExpectations(timeout: 5)

        // after go back: false
        eCantGoBack = expectation(description: "canGoBack: false 2")
        eCanGoForward = expectation(description: "canGoForward: true")
        eDidFinishLoading = expectation(description: "didFinish 3")
        tab.goBack()
        waitForExpectations(timeout: 5)

        // after go forward: true
        eCanGoBack = expectation(description: "canGoBack: true")
        eCantGoForward = expectation(description: "canGoForward: false")
        eDidFinishLoading = expectation(description: "didFinish 4")
        tab.goForward()
        waitForExpectations(timeout: 5)

        withExtendedLifetime((c, c2, c3)) {}
    }

    @MainActor
    func testWhenSameDocumentNavigationOccursThenSameDocumentNavigationPublisherEmits() {
        schemeHandler.middleware = [{ _ in
            .ok(.html("<html><body>test</body></html>"))
        }]
        tab = Tab(content: .none, webViewConfiguration: schemeHandler.webViewConfiguration(), privacyFeatures: privacyFeaturesMock)

        // Wait for the initial full-page navigation to finish before triggering pushState.
        let eDidFinish = expectation(description: "initial navigation finished")
        let finishCancellable = tab.webViewDidFinishNavigationPublisher.sink {
            eDidFinish.fulfill()
        }
        tab.setContent(.url(urls.url, source: .link))
        wait(for: [eDidFinish], timeout: 5)
        finishCancellable.cancel()

        // A same-document navigation (history.pushState) must emit on the dedicated publisher,
        // since webViewDidFinishNavigationPublisher filters these out.
        let eSameDocument = expectation(description: "same-document navigation published")
        tab.webViewDidPerformSameDocumentNavigationPublisher.sink {
            eSameDocument.fulfill()
        }.store(in: &cancellables)

        tab.webView.evaluateJavaScript("history.pushState({}, '', '/pushed')")

        wait(for: [eSameDocument], timeout: 5)
    }

    @MainActor
    func testWhenGoingBackInvalidatingBackItem_BackForwardButtonsDoNotBlink() throws {
        var didFinishExpectations = [String: XCTestExpectation]()
        var eDidRedirect: XCTestExpectation!
        let extensionsBuilder = TestTabExtensionsBuilder(load: []) { [urls, unowned self] builder in { _, _ in
            builder.add {
                TestsClosureNavigationResponderTabExtension(.init { [unowned self] navigationAction, _ in
                    if navigationAction.url == urls.url2, let mainFrameTarget = navigationAction.mainFrameTarget {
                        return .redirect(mainFrameTarget) { navigator in
                            eDidRedirect.fulfill()
                            didFinishExpectations[urls.url3.absoluteString] = self.expectation(description: "didFinish \(urls.url3.absoluteString)")
                            navigator.load(URLRequest(url: urls.url3))
                        }
                    }
                    return .next
                } navigationDidFinish: { navigation in
                    didFinishExpectations[navigation.url.absoluteString]?.fulfill()
                })
            }
        }}

        tab = Tab(content: .none, webViewConfiguration: schemeHandler.webViewConfiguration(), privacyFeatures: privacyFeaturesMock, extensionsBuilder: extensionsBuilder)

        schemeHandler.middleware = [{ [urls] request in
            guard request.url!.path == urls.url1.path else { return nil }

            return .ok(.html("""
                <html><body><script language='JavaScript'>
                    window.parent.location.replace("\(urls.url2.absoluteString)");
                </script></body></html>
            """))
        }, { _ in
            return .ok(.html(""))
        }]

        // initial page: http://testhost.com/
        didFinishExpectations[urls.url.absoluteString] = expectation(description: "didFinish \(urls.url.absoluteString)")
        tab.setContent(.url(urls.url, source: .link))
        waitForExpectations(timeout: 5)

        // load urls.url1 which will be js-redirected to urls.url2
        // it should be .redirected with .goBack() to urls.url3
        didFinishExpectations[urls.url1.absoluteString] = expectation(description: "didFinish \(urls.url1.absoluteString)")

        // back/forward buttons state shouldn‘t change during the redirect
        let eCantGoBack = expectation(description: "initial canGoBack: false")
        // canGoBack should be set once during navigation to urls.url1 and not changed
        let eCanGoBack = expectation(description: "canGoBack -> true")
        let c1 = tab.$canGoBack.sink { canGoBack in
            if canGoBack {
                eCanGoBack.fulfill()
            } else {
                eCantGoBack.fulfill()
            }
        }
        let eCanGoForward = expectation(description: "initial canGoForward")
        let c2 = tab.$canGoForward.sink { canGoForward in
            XCTAssertFalse(canGoForward)
            eCanGoForward.fulfill()
        }

        eDidRedirect = expectation(description: "did redirect")

        // navigate to https://localhost/1
        tab.setContent(.url(urls.url1, source: .link))
        waitForExpectations(timeout: 5)
        // "didFinish \(urls.url3.absoluteString)" expectation is set in redirect handler above
        waitForExpectations(timeout: 5)

        XCTAssertTrue(tab.canGoBack)
        XCTAssertFalse(tab.canGoForward)
        XCTAssertEqual(tab.webView.url, urls.url3)
        XCTAssertEqual(tab.webView.backForwardList.currentItem?.safeURL, urls.url3)
        XCTAssertEqual(tab.backHistoryItems.map(\.url), [urls.url])
        XCTAssertEqual(tab.forwardHistoryItems, [])

        withExtendedLifetime((c1, c2)) {}
    }

    @MainActor
    func testWhenGoingBackInvalidatingBackItemWithExistingBackItem_BackForwardButtonsDoNotBlink() throws {
        var eDidFinish: XCTestExpectation!
        var eDidRedirect: XCTestExpectation!
        let extensionsBuilder = TestTabExtensionsBuilder(load: []) { [urls] builder in { _, _ in
            builder.add {
                TestsClosureNavigationResponderTabExtension(.init { navigationAction, _ in
                    if navigationAction.url == urls.url2, let mainFrameTarget = navigationAction.mainFrameTarget {
                        return .redirect(mainFrameTarget) { navigator in
                            eDidRedirect.fulfill()
                            navigator.load(URLRequest(url: urls.url3))
                        }
                    }
                    return .next
                } navigationDidFinish: { _ in
                    eDidFinish?.fulfill()
                })
            }
        }}

        tab = Tab(content: .none, webViewConfiguration: schemeHandler.webViewConfiguration(), privacyFeatures: privacyFeaturesMock, extensionsBuilder: extensionsBuilder)

        schemeHandler.middleware = [{ [urls] request in
            guard request.url!.path == urls.url1.path else { return nil }

            return .ok(.html("""
                <html><body><script language='JavaScript'>
                    window.parent.location.replace("\(urls.url2.absoluteString)");
                </script></body></html>
            """))
        }, { _ in
            return .ok(.html(""))
        }]

        // initial page
        eDidFinish = expectation(description: "didFinish 1")
        tab.setContent(.url(urls.url, source: .link))
        waitForExpectations(timeout: 5)

        // page 2 to make canGoBack == true
        eDidFinish = expectation(description: "didFinish 1")
        tab.setContent(.url(urls.url3, source: .link))
        waitForExpectations(timeout: 5)

        // load urls.url1 which will be js-redirected to urls.url2
        // it should be .redirected with .goBack() to urls.url3
        eDidFinish = expectation(description: "didFinish 2")

        // back/forward buttons state shouldn‘t change during the redirect
        let c1 = tab.$canGoBack.sink { canGoBack in
            XCTAssertTrue(canGoBack)
        }
        let c2 = tab.$canGoForward.sink { canGoForward in
            XCTAssertFalse(canGoForward)
        }

        eDidRedirect = expectation(description: "did redirect")

        tab.setContent(.url(urls.url1, source: .link))
        waitForExpectations(timeout: 5)
        eDidFinish = nil

        XCTAssertTrue(tab.canGoBack)
        XCTAssertFalse(tab.canGoForward)
        XCTAssertEqual(tab.webView.url, urls.url3)
        XCTAssertEqual(tab.backHistoryItems.map(\.url), [urls.url, urls.url3])
        XCTAssertEqual(tab.forwardHistoryItems, [])

        withExtendedLifetime((c1, c2)) {}
    }

    @MainActor
    func testIfTabIsBurner_ThenFaviconManagerIsInMemory() throws {
        let builder = TestTabExtensionsBuilder.shared
        builder.shouldCaptureBuildCalls = true
        defer {
            builder.shouldCaptureBuildCalls = false
            builder.buildCalls = []
        }
        builder.buildCalls = []

        _ = Tab(content: .newtab)
        let faviconManagement = try XCTUnwrap(builder.buildCalls[safe: 0]?.1.faviconManagement)
        XCTAssertTrue(faviconManagement === NSApp.delegateTyped.faviconManager)

        _ = Tab(content: .newtab, burnerMode: BurnerMode(isBurner: true))
        let burnerFaviconManagement = try XCTUnwrap(builder.buildCalls[safe: 1]?.1.faviconManagement)
        XCTAssertTrue(burnerFaviconManagement !== NSApp.delegateTyped.faviconManager)
    }

    // MARK: - Control Center Media Session enabled

    @MainActor func testWhenRegularWindow_mediaSessionEnabled() {
        tab = Tab(content: .url(.empty, source: .ui), webViewConfiguration: schemeHandler.webViewConfiguration(), burnerMode: .regular)

        XCTAssertTrue(tab.webView.configuration.preferences[.mediaSessionEnabled])
    }

    @MainActor func testWhenFireWindow_mediaSessionDisabled() {
        tab = Tab(content: .url(.empty, source: .ui), webViewConfiguration: schemeHandler.webViewConfiguration(), burnerMode: BurnerMode(isBurner: true))

        XCTAssertFalse(tab.webView.configuration.preferences[.mediaSessionEnabled])
    }

    // MARK: - canReportBrokenSite

    @MainActor func testCanReportBrokenSiteIsTrueForURLContent() {
        tab = Tab(content: .url(.duckDuckGo, source: .ui))
        XCTAssertTrue(tab.canReportBrokenSite)
    }

    @MainActor func testCanReportBrokenSiteIsFalseForHistoryContent() {
        tab = Tab(content: .history(pane: nil))
        XCTAssertFalse(tab.canReportBrokenSite)
    }

    @MainActor func testOpeningSettingsAgainClearsSyncSourceAndPreservesPane() {
        tab = Tab(content: .settings(pane: .sync, syncSource: SyncSettingsLaunch(source: .typedURLDuckCom)))
        tab.setContent(.settings(pane: nil))
        XCTAssertEqual(tab.content, .settings(pane: .sync))
    }

    @MainActor func testCanReportBrokenSiteIsFalseForSettingsContent() {
        tab = Tab(content: .settings(pane: nil))
        XCTAssertFalse(tab.canReportBrokenSite)
    }

    @MainActor func testCanReportBrokenSiteIsFalseForBookmarksContent() {
        tab = Tab(content: .bookmarks)
        XCTAssertFalse(tab.canReportBrokenSite)
    }

    @MainActor func testCanReportBrokenSiteIsFalseForNewtabContent() {
        tab = Tab(content: .newtab)
        XCTAssertFalse(tab.canReportBrokenSite)
    }

    @MainActor func testCanReportBrokenSiteIsFalseForReleaseNotesContent() {
        tab = Tab(content: .releaseNotes)
        XCTAssertFalse(tab.canReportBrokenSite)
    }

    @MainActor func testCanReportBrokenSiteIsTrueForAIChatContent() {
        tab = Tab(content: .aiChat(.duckDuckGo))
        XCTAssertTrue(tab.canReportBrokenSite)
    }

    @MainActor func testWhenTheOpenDuckAIURLIsSetAgainWithAnotherSourceThenNothingChanges() {
        let url = URL(string: "https://duck.ai/chat")!
        tab = Tab(content: .aiChat(url))

        tab.setContent(.aiChat(url, source: .userEntered("duck.ai")))

        XCTAssertEqual(tab.content, .aiChat(url))
    }

    @MainActor func testWhenAnotherDuckAIURLIsSetThenItsSourceIsKept() {
        tab = Tab(content: .aiChat(URL(string: "https://duck.ai/chat")!))
        let otherURL = URL(string: "https://duck.ai/chat?chatID=abc")!

        tab.setContent(.aiChat(otherURL, source: .bookmark(isFavorite: false)))

        XCTAssertEqual(tab.content, .aiChat(otherURL, source: .bookmark(isFavorite: false)))
    }

    // MARK: - Transparent web view until first paint

    @MainActor func testWhenTransparentWebViewFlagIsOnThenNewTabWebViewDoesNotDrawItsBackground() {
        let featureFlagger = MockFeatureFlagger(featuresStub: [FeatureFlag.transparentWebViewUntilFirstPaint.rawValue: true])

        tab = Tab(content: .none, webViewConfiguration: schemeHandler.webViewConfiguration(), featureFlagger: featureFlagger)

        XCTAssertEqual(tab.webView.value(forKey: "drawsBackground") as? Bool, false)
    }

    @MainActor func testWhenTransparentWebViewFlagIsOffThenNewTabWebViewDrawsItsBackground() {
        let featureFlagger = MockFeatureFlagger(featuresStub: [FeatureFlag.transparentWebViewUntilFirstPaint.rawValue: false])

        tab = Tab(content: .none, webViewConfiguration: schemeHandler.webViewConfiguration(), featureFlagger: featureFlagger)

        XCTAssertEqual(tab.webView.value(forKey: "drawsBackground") as? Bool, true)
    }

}

private extension Tab {

    var url: URL? {
        get {
            content.userEditableUrl
        }
        set {
            setContent(newValue.map { TabContent.url($0, source: .link) } ?? .newtab)
        }
    }
}

/// A web extension manager that only resolves extension pages to `context`, which is all these tests ask for.
@available(macOS 15.4, *)
private final class StubWebExtensionManager: WebExtensionManaging {

    let context: WKWebExtensionContext?
    let cpmMessagingHealthMonitor: CPMMessagingHealthMonitoring = NoOpCPMMessagingHealthMonitor()
    let badgeColors = WebExtensionBadgeColorStore()
    let eventsListener: WebExtensionEventsListening = WebExtensionEventsListener()
    let extensionsDirectory = FileManager.default.temporaryDirectory
    let loadedExtensions: Set<WKWebExtensionContext> = []
    let webExtensionIdentifiers: [String] = []
    let extensionUpdates = AsyncStream<Void>.makeStream().stream
    let lifecycleEvents = AsyncStream<WebExtensionLifecycleEvent>.makeStream().stream

    init(context: WKWebExtensionContext?) {
        self.context = context
    }

    func attachExtensions(to configuration: WKWebViewConfiguration) {}
    func loadInstalledExtensions() async {}
    func reloadInstalledExtensions() async {}
    func installExtension(from sourceURL: URL) async throws {}
    func installExtension(from sourceURL: URL, storeIdentity: WebExtensionStoreIdentity?, replacing oldIdentifier: String?) async throws {}
    func uninstallExtension(identifier: String) throws {}
    func uninstallAllExtensions() -> [Result<Void, Error>] { [] }
    func syncEmbeddedExtensions(enabledTypes: Set<DuckDuckGoWebExtensionType>) async {}
    func uninstallEmbeddedExtension(type: DuckDuckGoWebExtensionType) {}
    func installedEmbeddedExtension(for type: DuckDuckGoWebExtensionType) -> InstalledWebExtension? { nil }
    func installedExtensionPath(for type: DuckDuckGoWebExtensionType) -> URL? { nil }
    func unloadAllExtensions() {}
    func unloadEmbeddedExtensions() {}
    func reloadExtension(identifier: String) async throws {}
    func disableExtension(identifier: String) async throws {}
    func enableExtension(identifier: String) async throws {}
    func installedExtension(identifier: String) -> InstalledWebExtension? { nil }
    var updateDisabledExtensions: [String: WKWebExtension] { [:] }
    var loadedAndUpdateDisabledExtensions: [String: WKWebExtension] { [:] }
    func updatePermissionRequest(for identifier: String) -> WebExtensionPermissionRequest? { nil }
    func acceptUpdatePermissions(_ request: WebExtensionPermissionRequest, identifier: String) async throws {}
    func isRemotelyDisabled(identifier: String) -> Bool { false }
    func extensionName(for identifier: String) -> String? { nil }
    func extensionVersion(for identifier: String) -> String? { nil }
    func extensionPermissions(for identifier: String) -> [String] { [] }
    func extensionMatchPatterns(for identifier: String) -> [String] { [] }
    func hasAccessToPrivateData(for identifier: String) -> Bool? { nil }
    @MainActor func hasHitNativeMessagingLimitation(identifier: String) -> Bool { false }
    @MainActor func isNativeMessagingAlertSuppressed(identifier: String) -> Bool { false }
    @MainActor func suppressNativeMessagingAlert(identifier: String) {}
    @MainActor func pixelExtension(identifier: String) -> WebExtensionPixelExtension { .other }
    func setHasAccessToPrivateData(_ allowed: Bool, for identifier: String) throws {}
    func extensionContext(for url: URL) -> WKWebExtensionContext? { context }
    func context(for identifier: String) -> WKWebExtensionContext? { nil }
    func clearCachedScriptlets() {}
    func scriptletDebugInfo() -> [ScriptletDebugInfo] { [] }
}
