//
//  AddressBarTests.swift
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

import Carbon
import Combine
import Common
import ConcurrencyExtensions
import FeatureFlags_macOS
import Foundation
import History
import MaliciousSiteProtection
import OHHTTPStubs
import OHHTTPStubsSwift
import os.log
import PrivacyConfig
import PrivacyConfigTestsUtils
import PrivacyDashboard
import SharedTestUtilities
import SpecialErrorPages
import Suggestions
import XCTest

@testable import DuckDuckGo_Privacy_Browser

class AddressBarTests: XCTestCase {

    var window: NSWindow!

    var mainViewController: MainViewController {
        (window.contentViewController as! MainViewController)
    }

    var tabViewModel: TabViewModel {
        mainViewController.browserTabViewController.tabViewModel!
    }

    var isAddressBarFirstResponder: Bool {
        mainViewController.navigationBarViewController.addressBarViewController!.addressBarButtonsViewController!.isTextFieldEditorFirstResponder
    }

    var addressBarValue: String {
        mainViewController.navigationBarViewController.addressBarViewController!.addressBarButtonsViewController!.textFieldValue?.string ?? ""
    }

    var addressBarTextField: AddressBarTextField {
        mainViewController.navigationBarViewController.addressBarViewController!.addressBarTextField
    }

    var featureFlagger: MockFeatureFlagger {
        NSApp.delegateTyped.featureFlagger as! MockFeatureFlagger
    }

    var contentBlockingMock: ContentBlockingMock!
    var privacyFeaturesMock: AnyPrivacyFeatures!
    var privacyConfiguration: MockPrivacyConfiguration {
        contentBlockingMock.privacyConfigurationManager.privacyConfig as! MockPrivacyConfiguration
    }

    var schemeHandler: TestSchemeHandler!
    static let testHtml = "<html><head><title>Title</title></head><body>test</body></html>"

    private var savedPreferences: SavedPreferences!
    private var savedArgumentDomain: [String: Any]!

    @MainActor
    private func navigationFinishedPromiseIfNeeded(for tab: Tab) -> Future<Void, Error>? {
        guard tab.webView.url == nil,
              tab.content.urlForWebView?.isValid(usingUnifiedLogic: featureFlagger.isFeatureOn(.unifiedURLPredictor)) == true else {
            return nil
        }

        return tab.webViewDidFinishNavigationPublisher.timeout(10).first().promise()
    }

    @MainActor
    private func navigationFinishedPromiseIfNeeded(for tab: AnyTab) -> Future<Void, Error>? {
        guard case .loaded(let tab) = tab else { return nil }
        return navigationFinishedPromiseIfNeeded(for: tab)
    }

    @MainActor
    override func setUp() {
        TestRunHelper.allowAppSendUserEvents = true

        contentBlockingMock = ContentBlockingMock()
        privacyFeaturesMock = AppPrivacyFeatures(contentBlocking: contentBlockingMock, httpsUpgradeStore: HTTPSUpgradeStoreMock())
        // disable waiting for CBR compilation on navigation
        privacyConfiguration.isFeatureEnabledCheck = { _, _ in
            return false
        }

        schemeHandler = TestSchemeHandler { _ in
            return .ok(.html(Self.testHtml))
        }
        stubNetworkRequests()

        // tests return debugDescription instead of localizedDescription
        NSError.disableSwizzledDescription = true

        // don‘t depend on the settings left by the test classes run earlier
        savedArgumentDomain = UserDefaults.standard.volatileDomain(forName: UserDefaults.argumentDomain)
        UserDefaults.standard.overrideValuesInArgumentDomain(Self.pinnedUserDefaults)
        savedPreferences = SavedPreferences()
        NSApp.delegateTyped.startupPreferences.customHomePageURL = URL.duckDuckGo.absoluteString
        NSApp.delegateTyped.startupPreferences.launchToCustomHomePage = false
        NSApp.delegateTyped.appearancePreferences.showFullURL = false
        NSApp.delegateTyped.searchPreferences.showAutocompleteSuggestions = true

        NSApp.delegateTyped.tabsPreferences.pinnedTabsMode = .shared

        NSApp.activate(ignoringOtherApps: true)
    }

    /// AI Chat settings read by the Address Bar directly from `UserDefaults.standard`, pinned to their default values.
    /// The values are set in the volatile argument domain taking precedence over the persistent user defaults,
    /// so they apply whatever earlier tests have stored and are never persisted.
    private static let pinnedUserDefaults: [String: Any] = [
        "aichat.enabled": true,
        "aichat.showSearchAndDuckAIToggle": true,
        "aichat.showAIChatShortcutInAddressBar": true,
        "aichat.showAIChatShortcutInAddressBarWhenTyping": true,
        "aichat.openAIChatInSidebar": true,
        "aichat.userDidSeeToggleOnboarding": true,
    ]

    /// The tests type into the Address Bar triggering autocomplete requests (and the connection pre-warming)
    /// to duckduckgo.com: serve empty suggestions locally and fail any other in-process HTTP(S) request leaving the machine.
    /// Web pages are served by `schemeHandler`.
    private func stubNetworkRequests() {
        stub { request in
            guard let url = request.url, ["http", "https"].contains(url.scheme) else { return false }
            return !["localhost", "127.0.0.1", "::1"].contains(url.host ?? "")
        } response: { request in
            Logger.tests.error("Blocked network request: \(request.url?.absoluteString ?? "<nil>", privacy: .public)")
            return HTTPStubsResponse(error: URLError(.notConnectedToInternet))
        }
        stub {
            $0.url?.absoluteString.hasPrefix(SuggestionLoader.remoteSuggestionsURL.absoluteString) == true
        } response: { _ in
            HTTPStubsResponse(data: "[]".utf8data, statusCode: 200, headers: ["Content-Type": "application/json"])
        }
    }

    override var allowedNonNilVariables: Set<String> {
        ["asciiToCGEventMap"]
    }

    @MainActor
    override func tearDown() {
        TestRunHelper.allowAppSendUserEvents = false

        autoreleasepool {
            window?.close()
            window = nil
            // Pinned tabs are shared by all windows: a pinned tab left behind keeps later tests' last window open,
            // and the history the closed pinned tabs keep for the Fire button ends up in later tests' current window
            let pinnedTabs = Application.appDelegate.pinnedTabsManager.tabCollection
            pinnedTabs.removeAll()
            pinnedTabs.localHistoryOfRemovedTabs = []
            pinnedTabs.removedTabDomains = []
            schemeHandler = nil
            contentBlockingMock = nil
            privacyFeaturesMock = nil
            NSError.disableSwizzledDescription = false

            savedPreferences?.restore()
            savedPreferences = nil
            UserDefaults.standard.replaceArgumentDomain(with: savedArgumentDomain ?? [:])
            savedArgumentDomain = nil
            (NSApp.delegateTyped.featureFlagger as? MockFeatureFlagger)?.featuresStub[FeatureFlag.addressBarIMEConfirmFix.rawValue] = nil

            HTTPStubs.removeAllStubs()
        }
    }

    let asciiToCGEventMap: [String: UInt16] = [
        "a": 0, "b": 11, "c": 8, "d": 2, "e": 14, "f": 3, "g": 5, "h": 4, "i": 34, "j": 38, "k": 40,
        "l": 37, "m": 46, "n": 45, "o": 31, "p": 35, "q": 12, "r": 15, "s": 1, "t": 17, "u": 32, "v": 9,
        "w": 13, "x": 7, "y": 16, "z": 6, "0": 29, "1": 18, "2": 19, "3": 20, "4": 21, "5": 23, "6": 22,
        "7": 26, "8": 28, "9": 25, "-": 27, ":": UInt16(kVK_ANSI_Semicolon), "\r": 36,
        "/": 44, ".": 47, "\u{1b}": UInt16(kVK_Escape),
    ]

    func type(_ value: String, global: Bool = false) {
        for character in value {
            let str = String(character)
            let code = asciiToCGEventMap[str]!

            let keyDown = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: window.windowNumber, context: nil, characters: str, charactersIgnoringModifiers: str, isARepeat: false, keyCode: code)!
            let keyUp = NSEvent.keyEvent(with: .keyUp, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: window.windowNumber, context: nil, characters: str, charactersIgnoringModifiers: str, isARepeat: false, keyCode: code)!

            if global {
                NSApp.sendEvent(keyDown)
                NSApp.sendEvent(keyUp)
            } else {
                window.sendEvent(keyDown)
                window.sendEvent(keyUp)
            }
        }
    }

    func click(_ view: NSView) {
        let point = view.convert(view.bounds.center, to: nil)
        let mouseDown = NSEvent.mouseEvent(with: .leftMouseDown, location: point, modifierFlags: [], timestamp: 0, windowNumber: view.window?.windowNumber ?? 0, context: nil, eventNumber: 1, clickCount: 1, pressure: 1)!
        let mouseUp = NSEvent.mouseEvent(with: .leftMouseUp, location: point, modifierFlags: [], timestamp: 0, windowNumber: view.window?.windowNumber ?? 0, context: nil, eventNumber: 1, clickCount: 1, pressure: 1)!

        window.sendEvent(mouseDown)
        window.sendEvent(mouseUp)
    }

    // MARK: - Tests

    @MainActor
    func testWhenUserStartsTypingOnNewTabPageLoad_userInputIsNotReset() async throws {
        // open Tab with newtab page
        let tab = Tab(content: .newtab, privacyFeatures: privacyFeaturesMock, maliciousSiteDetector: MockMaliciousSiteProtectionManager())
        let viewModel = TabCollectionViewModel(tabCollection: TabCollection(tabs: [tab]))

        var isNavigationFinished = false
        var c: AnyCancellable!
        c = tab.webViewDidFinishNavigationPublisher.timeout(10).sink { completion in
            if case .failure(let error) = completion {
                XCTFail("\(error)")
            }
            isNavigationFinished = true
        } receiveValue: { _ in
            isNavigationFinished = true
            c.cancel()
        }

        window = WindowsManager.openNewWindow(with: viewModel)!

        // start typing quickly before the browser window appears;
        // validate when the new tab is displayed, all the entered text is there and not being selected or reset
        var currentCharIdx = Character("a").unicodeScalars.first!.value
        var resultingString = ""
        func typeNext() {
            let str = String(UnicodeScalar(UInt8(currentCharIdx)))
            type(str)
            currentCharIdx += 1
            if currentCharIdx > Character("z").unicodeScalars.first!.value {
                currentCharIdx = Character("a").unicodeScalars.first!.value
            }
            resultingString += str
        }

        while !isNavigationFinished {
            typeNext()
            try await Task.sleep(interval: 0.01)
        }
        withExtendedLifetime(c) {}

        // send some more characters after navigation finishes
        for _ in 0..<5 {
            typeNext()
            try await Task.sleep(interval: 0.01)
        }

        XCTAssertEqual(addressBarValue, resultingString)

    }

    @MainActor
    func testWhenAddressIsTyped_LoadedTopHitSuggestionIsCorrectlyAppendedAndSelected() {
        // top hits should only work for visited urls
        NSApp.delegateTyped.historyCoordinator.addVisit(of: URL(string: "https://youtube.com")!)
        let tab = Tab(content: .newtab, maliciousSiteDetector: MockMaliciousSiteProtectionManager())
        window = WindowsManager.openNewWindow(with: tab)!

        let json = """
        [
            { "phrase": "youtube.com", "isNav": true },
            { "phrase": "ducks", "isNav": false },
        ]
        """
        let address = "youtube.com"
        stub {
            $0.url!.absoluteString.hasPrefix("https://duckduckgo.com/ac/")
        } response: { _ in
            return HTTPStubsResponse(data: json.utf8data, statusCode: 200, headers: nil)
        }

        // This test reproduces a race condition where the $selectedSuggestionViewModel is published
        // asynchronously on the main queue in response to user input. This can lead to a situation
        // where the user-entered text in the suggestion model is one letter shorter than the actual
        // user input in the address field.
        // As a result, an extra letter may be selected and overtyped, causing a "skipped
        // letter" effect or typographical errors. The goal of this test is to verify that the
        // suggestion model correctly reflects the user's input without any discrepancies.
        // https://app.asana.com/0/1207340338530322/1208166085652339/f
        //
        // Here we simulate receiving the keyboard event right after the suggestion view model received event.
        var index = address.startIndex
        let e = expectation(description: "typing done")
        let c = addressBarTextField.suggestionContainerViewModel!.$selectedSuggestionViewModel
            .receive(on: DispatchQueue.main)
            .sink { [unowned self] suggestion in
                guard suggestion != nil /* suggestion shown */
                        || index == address.startIndex /* address is empty (first iteration) */ else {

                    return
                }
                guard index < address.endIndex else {
                    e.fulfill() // typing done
                    return
                }
                type(String(address[index]))
                index = address.index(after: index)
            }

        waitForExpectations(timeout: 5)
        withExtendedLifetime(c) {}

        XCTAssertEqual("youtube.com", addressBarValue.prefix("youtube.com".count))
    }

    @MainActor
    func testWhenSwitchingBetweenTabs_addressBarFocusStateIsCorrect() async throws {
        let viewModel = TabCollectionViewModel(tabCollection: TabCollection(tabs: [
            Tab(content: .newtab, privacyFeatures: privacyFeaturesMock, maliciousSiteDetector: MockMaliciousSiteProtectionManager()),
            Tab(content: .settings(pane: .about), privacyFeatures: privacyFeaturesMock, maliciousSiteDetector: MockMaliciousSiteProtectionManager()),
            Tab(content: .url(.duckDuckGo, credential: nil, source: .pendingStateRestoration), webViewConfiguration: schemeHandler.webViewConfiguration(), privacyFeatures: privacyFeaturesMock, maliciousSiteDetector: MockMaliciousSiteProtectionManager()),
            Tab(content: .bookmarks, privacyFeatures: privacyFeaturesMock, maliciousSiteDetector: MockMaliciousSiteProtectionManager()),
            Tab(content: .newtab, privacyFeatures: privacyFeaturesMock, maliciousSiteDetector: MockMaliciousSiteProtectionManager()),
            Tab(content: .url(.duckDuckGo, credential: nil, source: .pendingStateRestoration), webViewConfiguration: schemeHandler.webViewConfiguration(), privacyFeatures: privacyFeaturesMock, maliciousSiteDetector: MockMaliciousSiteProtectionManager()),
            Tab(content: .url(.duckDuckGo, credential: nil, source: .pendingStateRestoration), webViewConfiguration: schemeHandler.webViewConfiguration(), privacyFeatures: privacyFeaturesMock, maliciousSiteDetector: MockMaliciousSiteProtectionManager()),
            Tab(content: .newtab, privacyFeatures: privacyFeaturesMock, maliciousSiteDetector: MockMaliciousSiteProtectionManager()),
            Tab(content: .newtab, privacyFeatures: privacyFeaturesMock, maliciousSiteDetector: MockMaliciousSiteProtectionManager()),
            Tab(content: .url(.duckDuckGo, credential: nil, source: .pendingStateRestoration), webViewConfiguration: schemeHandler.webViewConfiguration(), privacyFeatures: privacyFeaturesMock, maliciousSiteDetector: MockMaliciousSiteProtectionManager()),
        ]))
        NSApp.delegateTyped.appearancePreferences.showFullURL = true
        window = WindowsManager.openNewWindow(with: viewModel)!

        // Switch between loaded tabs and home tab/settings/bookmarks, validate the Address Bar gets activated on the New Tab; Validate privacy entry button/icon is correct
        for (idx, tab) in viewModel.tabs.enumerated() {
            let navigationFinished = navigationFinishedPromiseIfNeeded(for: tab)
            viewModel.select(at: .unpinned(idx))
            if let navigationFinished {
                try await navigationFinished.value
            }
            try await Task.sleep(interval: 0.01)
            if tab.content == .newtab {
                XCTAssertTrue(isAddressBarFirstResponder, "\(idx)")
                XCTAssertEqual(addressBarValue, "", "\(idx)")
            } else {
                XCTAssertFalse(isAddressBarFirstResponder, "\(idx)")
                XCTAssertEqual(addressBarValue, tab.content == .newtab ? "" : tab.content.userEditableUrl!.absoluteString, "\(idx)")
            }
        }
    }

    @MainActor
    func testWhenRestoringToSettings_addressBarIsNotActive() {
        let viewModel = TabCollectionViewModel(tabCollection: TabCollection(tabs: [Tab(content: .settings(pane: .appearance), privacyFeatures: privacyFeaturesMock, maliciousSiteDetector: MockMaliciousSiteProtectionManager())]))
        window = WindowsManager.openNewWindow(with: viewModel)!
        XCTAssertEqual(window.firstResponder, mainViewController.browserTabViewController.preferencesViewController!.view)
    }

    @MainActor
    func testWhenRestoringToBookmarks_addressBarIsNotActive() async throws {
        let viewModel = TabCollectionViewModel(tabCollection: TabCollection(tabs: [Tab(content: .bookmarks, privacyFeatures: privacyFeaturesMock, maliciousSiteDetector: MockMaliciousSiteProtectionManager())]))
        window = WindowsManager.openNewWindow(with: viewModel)!
        XCTAssertEqual(window.firstResponder, mainViewController.browserTabViewController.bookmarksViewController!.view)
    }

    @MainActor
    func testWhenRestoringToURL_addressBarIsNotActive() async throws {
        let tab = Tab(content: .url(.duckDuckGo, credential: nil, source: .loadedByStateRestoration), webViewConfiguration: schemeHandler.webViewConfiguration(), privacyFeatures: privacyFeaturesMock, maliciousSiteDetector: MockMaliciousSiteProtectionManager())
        let viewModel = TabCollectionViewModel(tabCollection: TabCollection(tabs: [tab]))
        window = WindowsManager.openNewWindow(with: viewModel)!
        XCTAssertEqual(window.firstResponder, tab.webView)
    }

    @MainActor
    func testWhenRestoringToNewTab_addressBarIsActive() async throws {
        let viewModel = TabCollectionViewModel(tabCollection: TabCollection(tabs: [Tab(content: .newtab, privacyFeatures: privacyFeaturesMock, maliciousSiteDetector: MockMaliciousSiteProtectionManager())]))
        window = WindowsManager.openNewWindow(with: viewModel)!
        XCTAssertTrue(isAddressBarFirstResponder)
    }

    @MainActor
    func testWhenOpeningNewTab_addressBarIsActivated() {
        let tab = Tab(content: .url(.duckDuckGo, credential: nil, source: .loadedByStateRestoration), webViewConfiguration: schemeHandler.webViewConfiguration(), privacyFeatures: privacyFeaturesMock, maliciousSiteDetector: MockMaliciousSiteProtectionManager())
        let viewModel = TabCollectionViewModel(tabCollection: TabCollection(tabs: [tab]))
        window = WindowsManager.openNewWindow(with: viewModel)!
        XCTAssertEqual(window.firstResponder, tab.webView)

        viewModel.append(tab: Tab(content: .newtab, privacyFeatures: privacyFeaturesMock, maliciousSiteDetector: MockMaliciousSiteProtectionManager()), selected: true)
        let expectation = self.expectation(description: "Wait 1")
        DispatchQueue.global().asyncAfter(deadline: .now() + 0.01) {
            expectation.fulfill()
        }
        wait(for: [expectation], timeout: 0.5)
        XCTAssertTrue(isAddressBarFirstResponder)

        viewModel.append(tab: Tab(content: .newtab, privacyFeatures: privacyFeaturesMock, maliciousSiteDetector: MockMaliciousSiteProtectionManager()), selected: true)
        let expectation2 = self.expectation(description: "Wait 2")
        DispatchQueue.global().asyncAfter(deadline: .now() + 0.01) {
            expectation2.fulfill()
        }
        wait(for: [expectation2], timeout: 0.5)
        XCTAssertTrue(isAddressBarFirstResponder)

        viewModel.remove(at: .unpinned(2))
        let expectation3 = self.expectation(description: "Wait 3")
        DispatchQueue.global().asyncAfter(deadline: .now() + 0.01) {
            expectation3.fulfill()
        }
        wait(for: [expectation3], timeout: 0.5)
        XCTAssertTrue(isAddressBarFirstResponder)

        let firstResponderChangeExpectation = window.responderDidChangeExpectation(to: tab.webView)
        viewModel.remove(at: .unpinned(1))
        wait(for: [firstResponderChangeExpectation], timeout: 5)
        XCTAssertEqual(window.firstResponder, tab.webView)
    }

    /// WebKit clears a page's selection when its web view resigns first responder while still in the window.
    @MainActor
    func testWhenNewTabIsSelected_addressBarWaitsForTheOldWebViewToLeaveTheWindow() {
        let tab = Tab(content: .url(.duckDuckGo, credential: nil, source: .loadedByStateRestoration), webViewConfiguration: schemeHandler.webViewConfiguration(), privacyFeatures: privacyFeaturesMock, maliciousSiteDetector: MockMaliciousSiteProtectionManager())
        let viewModel = TabCollectionViewModel(tabCollection: TabCollection(tabs: [tab]))
        window = WindowsManager.openNewWindow(with: viewModel)!
        XCTAssertEqual(window.firstResponder, tab.webView)

        viewModel.append(tab: Tab(content: .newtab, privacyFeatures: privacyFeaturesMock, maliciousSiteDetector: MockMaliciousSiteProtectionManager()), selected: false)
        let newTabViewModel = viewModel.tabViewModel(at: 1)!

        // Combine may tell the main view controller about the switch before the tab view controller shows the tab.
        mainViewController.adjustFirstResponder(selectedTabViewModel: newTabViewModel, tabContent: .newtab)
        XCTAssertEqual(window.firstResponder, tab.webView)

        viewModel.select(at: .unpinned(1))
        let expectation = self.expectation(description: "Wait")
        DispatchQueue.global().asyncAfter(deadline: .now() + 0.01) {
            expectation.fulfill()
        }
        wait(for: [expectation], timeout: 0.5)
        XCTAssertNil(tab.webView.window)
        XCTAssertTrue(isAddressBarFirstResponder)
    }

    @MainActor
    func testWhenReturnKeyPressedDuringIMEComposition_customKeyDownDoesNotHandleEvent() throws {
        featureFlagger.featuresStub[FeatureFlag.addressBarIMEConfirmFix.rawValue] = true
        let viewModel = TabCollectionViewModel(tabCollection: TabCollection(tabs: [
            Tab(content: .newtab, maliciousSiteDetector: MockMaliciousSiteProtectionManager())
        ]))
        window = WindowsManager.openNewWindow(with: viewModel)!
        addressBarTextField.makeMeFirstResponder()

        let editor = try XCTUnwrap(addressBarTextField.editor)
        editor.setMarkedText("tesuto", selectedRange: NSRange(location: 6, length: 0), replacementRange: NSRange(location: NSNotFound, length: 0))
        XCTAssertTrue(editor.hasMarkedText())

        let event = try XCTUnwrap(NSEvent.keyEvent(with: .keyDown,
                                                   location: .zero,
                                                   modifierFlags: [],
                                                   timestamp: ProcessInfo.processInfo.systemUptime,
                                                   windowNumber: window.windowNumber,
                                                   context: nil,
                                                   characters: "\r",
                                                   charactersIgnoringModifiers: "\r",
                                                   isARepeat: false,
                                                   keyCode: UInt16(kVK_Return)))

        XCTAssertFalse(mainViewController.customKeyDown(with: event))
        XCTAssertTrue(editor.hasMarkedText())
        XCTAssertEqual(tabViewModel.tab.content, .newtab)
    }

    @MainActor
    func testWhenReturnKeyPressedDuringIMECompositionAndFeatureFlagIsDisabled_customKeyDownHandlesEvent() throws {
        featureFlagger.featuresStub[FeatureFlag.addressBarIMEConfirmFix.rawValue] = false
        let viewModel = TabCollectionViewModel(tabCollection: TabCollection(tabs: [
            Tab(content: .newtab, maliciousSiteDetector: MockMaliciousSiteProtectionManager())
        ]))
        window = WindowsManager.openNewWindow(with: viewModel)!
        addressBarTextField.makeMeFirstResponder()

        let editor = try XCTUnwrap(addressBarTextField.editor)
        editor.setMarkedText("tesuto", selectedRange: NSRange(location: 6, length: 0), replacementRange: NSRange(location: NSNotFound, length: 0))
        XCTAssertTrue(editor.hasMarkedText())

        let event = try XCTUnwrap(NSEvent.keyEvent(with: .keyDown,
                                                   location: .zero,
                                                   modifierFlags: [],
                                                   timestamp: ProcessInfo.processInfo.systemUptime,
                                                   windowNumber: window.windowNumber,
                                                   context: nil,
                                                   characters: "\r",
                                                   charactersIgnoringModifiers: "\r",
                                                   isARepeat: false,
                                                   keyCode: UInt16(kVK_Return)))

        XCTAssertTrue(mainViewController.customKeyDown(with: event))
    }

    @MainActor
    func testWhenFieldEditorHasMarkedText_insertNewlineDelegatePathDoesNotSubmit() throws {
        featureFlagger.featuresStub[FeatureFlag.addressBarIMEConfirmFix.rawValue] = true
        let viewModel = TabCollectionViewModel(tabCollection: TabCollection(tabs: [
            Tab(content: .newtab, maliciousSiteDetector: MockMaliciousSiteProtectionManager())
        ]))
        window = WindowsManager.openNewWindow(with: viewModel)!
        addressBarTextField.makeMeFirstResponder()

        let editor = try XCTUnwrap(addressBarTextField.editor)
        editor.setMarkedText("tesuto", selectedRange: NSRange(location: 6, length: 0), replacementRange: NSRange(location: NSNotFound, length: 0))
        XCTAssertTrue(editor.hasMarkedText())

        // Defensive coverage for input paths that reach the field delegate while composition is still active.
        let handled = addressBarTextField.control(addressBarTextField, textView: editor, doCommandBy: #selector(NSResponder.insertNewline(_:)))

        XCTAssertFalse(handled)
        XCTAssertTrue(editor.hasMarkedText())
        XCTAssertEqual(tabViewModel.tab.content, .newtab)
    }

    @MainActor
    func testWhenFieldEditorHasMarkedTextAndFeatureFlagIsDisabled_insertNewlineDelegatePathHandlesEvent() throws {
        featureFlagger.featuresStub[FeatureFlag.addressBarIMEConfirmFix.rawValue] = false
        let viewModel = TabCollectionViewModel(tabCollection: TabCollection(tabs: [
            Tab(content: .newtab, maliciousSiteDetector: MockMaliciousSiteProtectionManager())
        ]))
        window = WindowsManager.openNewWindow(with: viewModel)!
        addressBarTextField.makeMeFirstResponder()

        let editor = try XCTUnwrap(addressBarTextField.editor)
        editor.setMarkedText("tesuto", selectedRange: NSRange(location: 6, length: 0), replacementRange: NSRange(location: NSNotFound, length: 0))
        XCTAssertTrue(editor.hasMarkedText())

        let handled = addressBarTextField.control(addressBarTextField, textView: editor, doCommandBy: #selector(NSResponder.insertNewline(_:)))

        XCTAssertTrue(handled)
    }

    @MainActor
    func testWhenSwitchingBetweenTabsWithTypedValue_typedValueIsPreserved() async throws {
        let viewModel = TabCollectionViewModel(tabCollection: TabCollection(tabs: [
            Tab(content: .newtab, privacyFeatures: privacyFeaturesMock, maliciousSiteDetector: MockMaliciousSiteProtectionManager()),
            Tab(content: .settings(pane: .about), privacyFeatures: privacyFeaturesMock, maliciousSiteDetector: MockMaliciousSiteProtectionManager()),
            Tab(content: .url(.duckDuckGo, credential: nil, source: .pendingStateRestoration), webViewConfiguration: schemeHandler.webViewConfiguration(), privacyFeatures: privacyFeaturesMock, maliciousSiteDetector: MockMaliciousSiteProtectionManager()),
            Tab(content: .bookmarks, privacyFeatures: privacyFeaturesMock, maliciousSiteDetector: MockMaliciousSiteProtectionManager()),
            Tab(content: .newtab, privacyFeatures: privacyFeaturesMock, maliciousSiteDetector: MockMaliciousSiteProtectionManager()),
            Tab(content: .url(.duckDuckGo, credential: nil, source: .pendingStateRestoration), webViewConfiguration: schemeHandler.webViewConfiguration(), privacyFeatures: privacyFeaturesMock, maliciousSiteDetector: MockMaliciousSiteProtectionManager()),
            Tab(content: .url(.duckDuckGo, credential: nil, source: .pendingStateRestoration), webViewConfiguration: schemeHandler.webViewConfiguration(), privacyFeatures: privacyFeaturesMock, maliciousSiteDetector: MockMaliciousSiteProtectionManager()),
            Tab(content: .newtab, privacyFeatures: privacyFeaturesMock, maliciousSiteDetector: MockMaliciousSiteProtectionManager()),
            Tab(content: .newtab, privacyFeatures: privacyFeaturesMock, maliciousSiteDetector: MockMaliciousSiteProtectionManager()),
            Tab(content: .url(.duckDuckGo, credential: nil, source: .pendingStateRestoration), webViewConfiguration: schemeHandler.webViewConfiguration(), privacyFeatures: privacyFeaturesMock, maliciousSiteDetector: MockMaliciousSiteProtectionManager()),
        ]))
        window = WindowsManager.openNewWindow(with: viewModel)!
        // Enter something, switch to another tab, enter something, return back, validate the input is preserved, return to tab 2, validate its input is preserved
        for (idx, tab) in viewModel.tabs.enumerated() {
            let navigationFinished = navigationFinishedPromiseIfNeeded(for: tab)
            viewModel.select(at: .unpinned(idx))
            if let navigationFinished {
                try await navigationFinished.value
            }
            let expectation = self.expectation(description: "Wait 1")
            DispatchQueue.global().asyncAfter(deadline: .now() + 0.01) {
                expectation.fulfill()
            }
            wait(for: [expectation], timeout: 0.5)

            if !isAddressBarFirstResponder {
                _=window.makeFirstResponder(addressBarTextField)
            }

            type("tab-\(idx)")
        }
        for (idx, tab) in viewModel.tabs.enumerated() {
            viewModel.select(at: .unpinned(idx))
            for _ in 0..<10 {
                guard addressBarValue != "tab-\(idx)" else { continue }
                let expectation = self.expectation(description: "Wait 2")
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.01) {
                    expectation.fulfill()
                }
                wait(for: [expectation], timeout: 0.5)
            }
            XCTAssertEqual(addressBarValue, "tab-\(idx)")
            if tab.content == .newtab {
                XCTAssertTrue(isAddressBarFirstResponder, "\(idx)")
            } else {
                XCTAssertFalse(isAddressBarFirstResponder, "\(idx)")
            }
        }
    }

    @MainActor
    func testWhenSwitchingBetweenURLTabs_addressBarIsDeactivated() async throws {
        let tab0 = Tab(content: .url(.duckDuckGo, credential: nil, source: .pendingStateRestoration), webViewConfiguration: schemeHandler.webViewConfiguration(), privacyFeatures: privacyFeaturesMock, maliciousSiteDetector: MockMaliciousSiteProtectionManager())
        let tab1 = Tab(content: .url(.duckDuckGo, credential: nil, source: .pendingStateRestoration), webViewConfiguration: schemeHandler.webViewConfiguration(), privacyFeatures: privacyFeaturesMock, maliciousSiteDetector: MockMaliciousSiteProtectionManager())
        let viewModel = TabCollectionViewModel(tabCollection: TabCollection(tabs: [tab0, tab1]))
        let tab0NavigationFinished = navigationFinishedPromiseIfNeeded(for: tab0)
        window = WindowsManager.openNewWindow(with: viewModel)!
        if let tab0NavigationFinished {
            try await tab0NavigationFinished.value
        }

        // open 2 tabs, navigate both somewhere, activate the address bar, switch to another tab - validate the address bar is deactivated
        XCTAssertEqual(window.firstResponder, tab0.webView)
        _=window.makeFirstResponder(addressBarTextField)

        let tab1NavigationFinished = navigationFinishedPromiseIfNeeded(for: tab1)
        let firstResponderChangeExpectation = window.responderDidChangeExpectation(to: tab1.webView)
        viewModel.select(at: .unpinned(1))
        if let tab1NavigationFinished {
            try await tab1NavigationFinished.value
        }
        await fulfillment(of: [firstResponderChangeExpectation], timeout: 5)
        XCTAssertEqual(window.firstResponder, tab1.webView)

        _=window.makeFirstResponder(addressBarTextField)

        let firstResponderChangeExpectation2 = window.responderDidChangeExpectation(to: tab0.webView)

        viewModel.select(at: .unpinned(0))

        await fulfillment(of: [firstResponderChangeExpectation2], timeout: 5)
        XCTAssertEqual(window.firstResponder, tab0.webView)
    }

    @MainActor
    func testWhenDeactivatingAddressBar_webViewShouldBecomeFirstResponder() async throws {
        let tab = Tab(content: .url(.duckDuckGo, credential: nil, source: .pendingStateRestoration), webViewConfiguration: schemeHandler.webViewConfiguration(), privacyFeatures: privacyFeaturesMock, maliciousSiteDetector: MockMaliciousSiteProtectionManager())
        let viewModel = TabCollectionViewModel(tabCollection: TabCollection(tabs: [tab]))
        window = WindowsManager.openNewWindow(with: viewModel)!

        try await tab.webViewDidFinishNavigationPublisher.timeout(10).first().promise().value
        XCTAssertEqual(window.firstResponder, tab.webView)

        _=window.makeFirstResponder(addressBarTextField)
        XCTAssertTrue(isAddressBarFirstResponder)

        let firstResponderChangeExpectation = window.responderDidChangeExpectation(to: tab.webView)

        type("\u{1b}", global: true) // send escape key
        await fulfillment(of: [firstResponderChangeExpectation], timeout: 5)

        XCTAssertEqual(window.firstResponder, tab.webView)
    }

    @MainActor
    func testWhenGoingBack_addressBarIsDeactivated() async throws {
        let tab = Tab(content: .url(.duckDuckGo, credential: nil, source: .loadedByStateRestoration), webViewConfiguration: schemeHandler.webViewConfiguration(), privacyFeatures: privacyFeaturesMock, maliciousSiteDetector: MockMaliciousSiteProtectionManager())
        let viewModel = TabCollectionViewModel(tabCollection: TabCollection(tabs: [tab]))
        window = WindowsManager.openNewWindow(with: viewModel)!

        try await tab.webViewDidFinishNavigationPublisher.timeout(10).first().promise().value

        try await tab.setContent(.url(.makeSearchUrl(from: "cats")!, credential: nil, source: .bookmark(isFavorite: false)))?.result.get()
        XCTAssertEqual(window.firstResponder, tab.webView)

        _=window.makeFirstResponder(addressBarTextField)
        try await Task.sleep(interval: 0.01)
        try await tab.goBack()?.result.get()
        XCTAssertEqual(window.firstResponder, tab.webView)

        _=window.makeFirstResponder(addressBarTextField)
        try await Task.sleep(interval: 0.01)
        try await tab.goForward()?.result.get()
        XCTAssertEqual(window.firstResponder, tab.webView)

        _=window.makeFirstResponder(addressBarTextField)
        try await Task.sleep(interval: 0.01)
        try await tab.goBack()?.result.get()
        XCTAssertEqual(window.firstResponder, tab.webView)
    }

    @MainActor
    func testWhenGoingBackToNewtabPage_addressBarIsActivated() async throws {
        let tab = Tab(content: .newtab, webViewConfiguration: schemeHandler.webViewConfiguration(), privacyFeatures: privacyFeaturesMock, maliciousSiteDetector: MockMaliciousSiteProtectionManager())
        let viewModel = TabCollectionViewModel(tabCollection: TabCollection(tabs: [tab]))
        window = WindowsManager.openNewWindow(with: viewModel)!

        try await tab.webViewDidFinishNavigationPublisher.timeout(10).first().promise().value
        XCTAssertTrue(isAddressBarFirstResponder)

        let serpUrl = URL.makeSearchUrl(from: "cats")!
        try await tab.setContent(.url(serpUrl, credential: nil, source: .bookmark(isFavorite: false)))?.result.get()
        XCTAssertFalse(isAddressBarFirstResponder)

        // go back to New Tab page
        try await tab.goBack()?.result.get()
        XCTAssertTrue(isAddressBarFirstResponder)
        XCTAssertEqual(tab.webView.url, .newtab)

        // text field value shouldn‘t change to a url before it resigns first responder
        var observer: Any? = addressBarTextField.observe(\.stringValue) { addressBarTextField, _ in
            DispatchQueue.main.async {
                if addressBarTextField.isFirstResponder {
                    XCTAssertEqual(addressBarTextField.stringValue, "")
                }
            }
        }

        let firstResponderChangeExpectation = window.responderDidChangeExpectation(to: tab.webView)

        // go forward to SERP
        try await tab.goForward()?.result.get()
        XCTAssertEqual(tab.webView.url, serpUrl)

        await fulfillment(of: [firstResponderChangeExpectation], timeout: 5)
        XCTAssertEqual(window.firstResponder, tab.webView)
        withExtendedLifetime(observer) {}
        observer = nil

        _=window.makeFirstResponder(addressBarTextField)
        try await Task.sleep(interval: 0.01)
        try await tab.goBack()?.result.get()
        XCTAssertTrue(isAddressBarFirstResponder)

        try await tab.goForward()?.result.get()
        XCTAssertEqual(window.firstResponder, tab.webView)
    }

    @MainActor
    func testWhenGoingBackToNewtabPageFromSettings_addressBarIsActivated() async throws {
        let tab = Tab(content: .newtab, webViewConfiguration: schemeHandler.webViewConfiguration(), privacyFeatures: privacyFeaturesMock, maliciousSiteDetector: MockMaliciousSiteProtectionManager())
        let viewModel = TabCollectionViewModel(tabCollection: TabCollection(tabs: [tab]))
        window = WindowsManager.openNewWindow(with: viewModel)!

        try await tab.webViewDidFinishNavigationPublisher.timeout(10).first().promise().value

        try await tab.setContent(.settings(pane: .general))?.result.get()
        XCTAssertEqual(window.firstResponder, mainViewController.browserTabViewController.preferencesViewController!.view)

        try await tab.goBack()?.result.get()
        XCTAssertTrue(isAddressBarFirstResponder)

        try await tab.goForward()?.result.get()
        XCTAssertEqual(window.firstResponder, mainViewController.browserTabViewController.preferencesViewController!.view)

        _=window.makeFirstResponder(addressBarTextField)
        try await Task.sleep(interval: 0.01)
        try await tab.goBack()?.result.get()
        XCTAssertTrue(isAddressBarFirstResponder)

        try await tab.goForward()?.result.get()
        XCTAssertEqual(window.firstResponder, mainViewController.browserTabViewController.preferencesViewController!.view)
    }

    @MainActor
    func testWhenGoingBackToNewtabPageFromBookmarks_addressBarIsActivated() async throws {
        let tab = Tab(content: .newtab, webViewConfiguration: schemeHandler.webViewConfiguration(), privacyFeatures: privacyFeaturesMock, maliciousSiteDetector: MockMaliciousSiteProtectionManager())
        let viewModel = TabCollectionViewModel(tabCollection: TabCollection(tabs: [tab]))
        window = WindowsManager.openNewWindow(with: viewModel)!

        try await tab.webViewDidFinishNavigationPublisher.timeout(10).first().promise().value

        try await tab.setContent(.bookmarks)?.result.get()
        XCTAssertEqual(window.firstResponder, mainViewController.browserTabViewController.bookmarksViewController!.view)

        try await tab.goBack()?.result.get()
        XCTAssertTrue(isAddressBarFirstResponder)

        try await tab.goForward()?.result.get()
        XCTAssertEqual(window.firstResponder, mainViewController.browserTabViewController.bookmarksViewController!.view)

        _=window.makeFirstResponder(addressBarTextField)
        try await Task.sleep(interval: 0.01)
        try await tab.goBack()?.result.get()
        XCTAssertTrue(isAddressBarFirstResponder)

        try await tab.goForward()?.result.get()
        XCTAssertEqual(window.firstResponder, mainViewController.browserTabViewController.bookmarksViewController!.view)
    }

    @MainActor
    func testWhenTabReloaded_addressBarIsDeactivated() async throws {
        let tab = Tab(content: .url(.duckDuckGo, credential: nil, source: .webViewUpdated), webViewConfiguration: schemeHandler.webViewConfiguration(), privacyFeatures: privacyFeaturesMock, maliciousSiteDetector: MockMaliciousSiteProtectionManager())
        let viewModel = TabCollectionViewModel(tabCollection: TabCollection(tabs: [tab]))
        window = WindowsManager.openNewWindow(with: viewModel)!

        try await tab.webViewDidFinishNavigationPublisher.timeout(10).first().promise().value
        XCTAssertEqual(window.firstResponder, tab.webView)

        try await tab.setContent(.url(.makeSearchUrl(from: "cats")!, credential: nil, source: .bookmark(isFavorite: false)))?.result.get()
        XCTAssertEqual(window.firstResponder, tab.webView)

        _=window.makeFirstResponder(addressBarTextField)
        try await Task.sleep(interval: 0.01)
        try await tab.reload()?.result.get()
        XCTAssertEqual(window.firstResponder, tab.webView)
    }

    @MainActor
    func testWhenReloadingFailingPage_addressBarIsDeactivated() async throws {
        // first navigation should fail
        schemeHandler.middleware = [{ _ in
            return .failure(URLError(.notConnectedToInternet))
        }]

        let tab = Tab(content: .url(.duckDuckGo, credential: nil, source: .webViewUpdated), webViewConfiguration: schemeHandler.webViewConfiguration(), privacyFeatures: privacyFeaturesMock, maliciousSiteDetector: MockMaliciousSiteProtectionManager())
        let viewModel = TabCollectionViewModel(tabCollection: TabCollection(tabs: [tab]))
        window = WindowsManager.openNewWindow(with: viewModel)!

        try await tab.webViewDidFinishNavigationPublisher.timeout(10).first().promise().value
        XCTAssertEqual(window.firstResponder, tab.webView)

        // activate address bar reload the page
        schemeHandler.middleware = [{ _ in
            return .ok(.html(Self.testHtml))
        }]
        _=window.makeFirstResponder(addressBarTextField)
        try await Task.sleep(interval: 0.01)
        try await tab.reload()?.result.get()
        XCTAssertEqual(window.firstResponder, tab.webView)
    }

    @MainActor
    func testWhenTabReloadedBySubmittingSameAddressAndAddressIsActivated_addressBarIsKeptActiveOnPageLoad() async throws {
        let tab = Tab(content: .url(.duckDuckGo, credential: nil, source: .userEntered("")), webViewConfiguration: schemeHandler.webViewConfiguration(), privacyFeatures: privacyFeaturesMock, maliciousSiteDetector: MockMaliciousSiteProtectionManager())
        let viewModel = TabCollectionViewModel(tabCollection: TabCollection(tabs: [tab]))
        window = WindowsManager.openNewWindow(with: viewModel)!
        _=try await tab.webViewDidFinishNavigationPublisher.timeout(10).first().promise().value
        XCTAssertEqual(window.firstResponder, tab.webView)

        let requestReceived = expectation(description: "reload request received")
        var resumeNavigation: (() -> Void)?
        schemeHandler.middleware = [{ request in
            guard request.url == .duckDuckGo else { return .ok(.html(Self.testHtml)) }
            return WKURLSchemeTaskHandler { task in
                resumeNavigation = { WKURLSchemeTaskHandler.ok(.html(Self.testHtml))(task) }
                requestReceived.fulfill()
            }
        }]

        // activate address bar, trigger reload by sending Return key and re-activate the address bar - it should be kept active
        let didFinishNavigation = tab.webViewDidFinishNavigationPublisher.timeout(10).first().promise()
        _=window.makeFirstResponder(addressBarTextField)
        type("\r")

        await fulfillment(of: [requestReceived], timeout: 5)
        _=window.makeFirstResponder(addressBarTextField)
        type("some-text")

        resumeNavigation?()
        try await didFinishNavigation.value
        XCTAssertTrue(isAddressBarFirstResponder)
        XCTAssertEqual(addressBarValue, "some-text")
    }

    @MainActor
    func testWhenEditingSerpURL_serpIconIsDisplayed() async throws {
        let tab = Tab(content: .url(.makeSearchUrl(from: "catz")!, credential: nil, source: .userEntered("catz")), webViewConfiguration: schemeHandler.webViewConfiguration(), privacyFeatures: privacyFeaturesMock, maliciousSiteDetector: MockMaliciousSiteProtectionManager())
        let viewModel = TabCollectionViewModel(tabCollection: TabCollection(tabs: [tab]))
        window = WindowsManager.openNewWindow(with: viewModel)!

        _=try await tab.webViewDidFinishNavigationPublisher.timeout(10).first().promise().value

        _=window.makeFirstResponder(addressBarTextField)
    }

    @MainActor
    func testWhenOpeningBookmark_addressBarIsDeactivated() async throws {
        let tab = Tab(content: .url(.duckDuckGo, credential: nil, source: .webViewUpdated), webViewConfiguration: schemeHandler.webViewConfiguration(), privacyFeatures: privacyFeaturesMock, maliciousSiteDetector: MockMaliciousSiteProtectionManager())
        let viewModel = TabCollectionViewModel(tabCollection: TabCollection(tabs: [tab]))
        window = WindowsManager.openNewWindow(with: viewModel)!

        try await tab.webViewDidFinishNavigationPublisher.timeout(10).first().promise().value
        XCTAssertEqual(window.firstResponder, tab.webView)

        _=window.makeFirstResponder(addressBarTextField)
        type("some-text")

        try await tab.setContent(.url(.makeSearchUrl(from: "cats")!, credential: nil, source: .bookmark(isFavorite: false)))?.result.get()
        XCTAssertEqual(window.firstResponder, tab.webView)
    }

    @MainActor
    func testWhenOpeningHistoryEntry_addressBarIsDeactivated() async throws {
        let tab = Tab(content: .url(.duckDuckGo, credential: nil, source: .webViewUpdated), webViewConfiguration: schemeHandler.webViewConfiguration(), privacyFeatures: privacyFeaturesMock, maliciousSiteDetector: MockMaliciousSiteProtectionManager())
        let viewModel = TabCollectionViewModel(tabCollection: TabCollection(tabs: [tab]))
        window = WindowsManager.openNewWindow(with: viewModel)!

        try await tab.webViewDidFinishNavigationPublisher.timeout(10).first().promise().value
        XCTAssertEqual(window.firstResponder, tab.webView)

        _=window.makeFirstResponder(addressBarTextField)
        type("some-text")

        try await tab.setContent(.url(.makeSearchUrl(from: "cats")!, credential: nil, source: .historyEntry))?.result.get()
        XCTAssertEqual(window.firstResponder, tab.webView)
    }

    @MainActor
    func testWhenOpeningURLfromUI_addressBarIsDeactivated() async throws {
        let tab = Tab(content: .url(.duckDuckGo, credential: nil, source: .webViewUpdated), webViewConfiguration: schemeHandler.webViewConfiguration(), privacyFeatures: privacyFeaturesMock, maliciousSiteDetector: MockMaliciousSiteProtectionManager())
        let viewModel = TabCollectionViewModel(tabCollection: TabCollection(tabs: [tab]))
        window = WindowsManager.openNewWindow(with: viewModel)!

        try await tab.webViewDidFinishNavigationPublisher.timeout(10).first().promise().value
        XCTAssertEqual(window.firstResponder, tab.webView)

        _=window.makeFirstResponder(addressBarTextField)
        type("some-text")

        try await tab.setContent(.url(.makeSearchUrl(from: "cats")!, credential: nil, source: .ui))?.result.get()
        XCTAssertEqual(window.firstResponder, tab.webView)
    }

    @MainActor
    func testWhenHomePageIsOpened_addressBarIsDeactivated() async throws {
        NSApp.delegateTyped.startupPreferences.launchToCustomHomePage = true

        let tab = Tab(content: .url(.duckDuckGo, credential: nil, source: .webViewUpdated), webViewConfiguration: schemeHandler.webViewConfiguration(), privacyFeatures: privacyFeaturesMock, maliciousSiteDetector: MockMaliciousSiteProtectionManager())
        let viewModel = TabCollectionViewModel(tabCollection: TabCollection(tabs: [tab]))
        window = WindowsManager.openNewWindow(with: viewModel)!

        try await tab.webViewDidFinishNavigationPublisher.timeout(10).first().promise().value
        XCTAssertEqual(window.firstResponder, tab.webView)
        _=window.makeFirstResponder(addressBarTextField)
        try await Task.sleep(interval: 0.01)

        let didFinishNavigation = tab.webViewDidFinishNavigationPublisher.timeout(10).first().promise()
        tab.openHomePage()

        try await didFinishNavigation.value
        XCTAssertEqual(window.firstResponder, tab.webView)
    }

    @MainActor
    func testWhenAddressSubmitted_addressBarIsDeactivated() async throws {
        let tab = Tab(content: .newtab, webViewConfiguration: schemeHandler.webViewConfiguration(), privacyFeatures: privacyFeaturesMock, maliciousSiteDetector: MockMaliciousSiteProtectionManager())
        let viewModel = TabCollectionViewModel(tabCollection: TabCollection(tabs: [tab]))
        window = WindowsManager.openNewWindow(with: viewModel)!

        _=try await tab.webViewDidFinishNavigationPublisher.timeout(10).first().promise().value

        let didFinishNavigation = tab.webViewDidFinishNavigationPublisher.timeout(10).first().promise()
        type(URL.duckDuckGo.absoluteString + "\r")

        try await didFinishNavigation.value
        XCTAssertFalse(isAddressBarFirstResponder)
    }

    @MainActor
    func testWhenAddressSubmittedAndAddressBarIsReactivated_addressBarIsKeptActiveOnPageLoad() async throws {
        let tab = Tab(content: .newtab, webViewConfiguration: schemeHandler.webViewConfiguration(), privacyFeatures: privacyFeaturesMock, maliciousSiteDetector: MockMaliciousSiteProtectionManager())
        let viewModel = TabCollectionViewModel(tabCollection: TabCollection(tabs: [tab]))
        window = WindowsManager.openNewWindow(with: viewModel)!

        _=try await tab.webViewDidFinishNavigationPublisher.timeout(10).first().promise().value

        let requestReceived = expectation(description: "navigation request received")
        var resumeNavigation: (() -> Void)?
        schemeHandler.middleware = [{ request in
            guard request.url == .duckDuckGo else { return .ok(.html(Self.testHtml)) }
            return WKURLSchemeTaskHandler { task in
                resumeNavigation = { WKURLSchemeTaskHandler.ok(.html(Self.testHtml))(task) }
                requestReceived.fulfill()
            }
        }]

        let didFinishNavigation = tab.webViewDidFinishNavigationPublisher.timeout(10).first().promise()
        type(URL.duckDuckGo.absoluteString + "\r")

        await fulfillment(of: [requestReceived], timeout: 5)
        _=window.makeFirstResponder(addressBarTextField)
        type("some-text")

        // let the held navigation complete now that the user is editing the address bar
        resumeNavigation?()
        try await didFinishNavigation.value
        XCTAssertTrue(isAddressBarFirstResponder)
        XCTAssertEqual(addressBarValue, "some-text")
    }

    @MainActor
    func testWhenPageRedirected_addressBarStaysActivePreservingUserInput() async throws {
        let expectation = expectation(description: "request sent")
        schemeHandler.middleware = [{ request in
            if request.url == .duckDuckGo {
                expectation.fulfill()
                return .ok(.html("""
                <html><body>
                <script>
                window.onload = function() {
                    setTimeout(function () {
                        window.location.href = "https://redirected.com";
                    }, 100);
                }
                </script>
                page 1
                </body></html>
                """))
            } else {
                return .ok(.html("""
                <html><body>
                redirected page
                </body></html>
                """))
            }
        }]

        let tab = Tab(content: .url(.duckDuckGo, credential: nil, source: .userEntered("")), webViewConfiguration: schemeHandler.webViewConfiguration(), privacyFeatures: privacyFeaturesMock, maliciousSiteDetector: MockMaliciousSiteProtectionManager())
        let viewModel = TabCollectionViewModel(tabCollection: TabCollection(tabs: [tab]))
        window = WindowsManager.openNewWindow(with: viewModel)!

        XCTAssertEqual(addressBarValue, URL.duckDuckGo.absoluteString)
        let page1loadedPromise = tab.webViewDidFinishNavigationPublisher.timeout(10).first().promise()

        // start typing in the address bar while loading; page is redirected to another page on load - address bar should preserve user input and stay active
        await fulfillment(of: [expectation], timeout: 5)
        _=window.makeFirstResponder(addressBarTextField)
        type("replacement-url")
        _=try await page1loadedPromise.value

        // await for 2nd navigation to finish
        _=try await tab.webViewDidFinishNavigationPublisher.timeout(10).first().promise().value

        XCTAssertTrue(isAddressBarFirstResponder)
        XCTAssertEqual(addressBarValue, "replacement-url")
    }

    @MainActor
    func testWhenPageRedirectedWhenAddressBarIsInactive_addressBarShouldReset() async throws {
        NSApp.delegateTyped.appearancePreferences.showFullURL = true

        let expectation = expectation(description: "request sent")
        schemeHandler.middleware = [{ request in
            if request.url == .duckDuckGo {
                expectation.fulfill()
                return .ok(.html("""
                <html><body>
                <script>
                window.onload = function() {
                    setTimeout(function () {
                        window.location.href = "https://redirected.com/";
                    }, 100);
                }
                </script>
                page 1
                </body></html>
                """))
            } else {
                return .ok(.html("""
                <html><body>
                redirected page
                </body></html>
                """))
            }
        }]

        let tab = Tab(content: .url(.duckDuckGo, credential: nil, source: .userEntered("")), webViewConfiguration: schemeHandler.webViewConfiguration(), privacyFeatures: privacyFeaturesMock, maliciousSiteDetector: MockMaliciousSiteProtectionManager())
        let viewModel = TabCollectionViewModel(tabCollection: TabCollection(tabs: [tab]))
        window = WindowsManager.openNewWindow(with: viewModel)!

        let page1loadedPromise = tab.webViewDidFinishNavigationPublisher.timeout(10).first().promise()

        // start typing in the address bar while loading and deactivate the address bar
        // page is redirected to another page on load - address bar should reset user input
        await fulfillment(of: [expectation], timeout: 5)
        _=window.makeFirstResponder(addressBarTextField)
        type("replacement-url")
        click(tab.webView)
        _=try await page1loadedPromise.value

        // await for 2nd navigation to finish
        _=try await tab.webViewDidFinishNavigationPublisher.timeout(10).first().promise().value

        XCTAssertEqual(window.firstResponder, tab.webView)
        XCTAssertEqual(addressBarValue, "https://redirected.com/")
    }

    @MainActor
    func testWhenActivatingWindowWithPinnedTabOpen_webViewBecomesFirstResponder() async throws {
        let tab = Tab(content: .url(.duckDuckGo, credential: nil, source: .userEntered("")), webViewConfiguration: schemeHandler.webViewConfiguration(), privacyFeatures: privacyFeaturesMock, maliciousSiteDetector: MockMaliciousSiteProtectionManager())
        Application.appDelegate.pinnedTabsManager.setUp(movingTabsFrom: TabCollection(tabs: [tab]))

        let newTabTab = Tab(content: .newtab, privacyFeatures: privacyFeaturesMock, maliciousSiteDetector: MockMaliciousSiteProtectionManager())
        let viewModel = TabCollectionViewModel(tabCollection: TabCollection(tabs: [newTabTab]))
        let tabLoadedPromise = tab.webViewDidFinishNavigationPublisher.timeout(10).first().promise()
        let newTabLoadedPromise = newTabTab.webViewDidFinishNavigationPublisher.timeout(10).first().promise()
        window = WindowsManager.openNewWindow(with: viewModel)!
        Logger.tests.info("pinned: [\(viewModel.pinnedTabs.map { String(describing: $0.content) }.joined(separator: ", "))] tabs: [\(viewModel.tabs.map { String(describing: $0.content) }.joined(separator: ", "))] pinnedTabsMode: \(Application.appDelegate.pinnedTabsManagerProvider.pinnedTabsMode.rawValue)")

        viewModel.select(at: .pinned(0))
        _=try await tabLoadedPromise.value
        _=try await newTabLoadedPromise.value

        XCTAssertEqual(window.firstResponder, tab.webView)

        let viewModel2 = TabCollectionViewModel(tabCollection: TabCollection(tabs: [Tab(content: .anySettingsPane, privacyFeatures: privacyFeaturesMock, maliciousSiteDetector: MockMaliciousSiteProtectionManager())]), selectionIndex: .unpinned(0))
        let window2 = WindowsManager.openNewWindow(with: viewModel2)!
        autoreleasepool {
            NSApp.activate(ignoringOtherApps: true)
            window2.makeKeyAndOrderFront(nil)
        }
        defer {
            window2.close()
        }

        let firstResponderChangeExpectation = window2.responderDidChangeExpectation(to: tab.webView)

        // when activaing a Pinned Tab in another window its Web View should become the first responder
        viewModel2.select(at: .pinned(0))

        await fulfillment(of: [firstResponderChangeExpectation], timeout: 10)
        XCTAssertEqual(window2.firstResponder, tab.webView)
        XCTAssertEqual(window.firstResponder, window)

        // activate the first window back: the Pinned Tab should become the first responder in the first window
        let firstResponderChangeExpectation2 = window.responderDidChangeExpectation(to: tab.webView)

        window.makeKeyAndOrderFront(nil)

        await fulfillment(of: [firstResponderChangeExpectation2], timeout: 10)
        XCTAssertEqual(window.firstResponder, tab.webView)
        XCTAssertEqual(window2.firstResponder, window2)
    }

    @MainActor
    func testWhenActivatingWindowWithPinnedTabWhenAddressBarIsActive_addressBarIsKeptActive() async throws {
        let tab = Tab(content: .url(.duckDuckGo, credential: nil, source: .userEntered("")), webViewConfiguration: schemeHandler.webViewConfiguration(), privacyFeatures: privacyFeaturesMock, maliciousSiteDetector: MockMaliciousSiteProtectionManager())
        Application.appDelegate.pinnedTabsManager.setUp(movingTabsFrom: TabCollection(tabs: [tab]))
        let newTabTab = Tab(content: .newtab, privacyFeatures: privacyFeaturesMock, maliciousSiteDetector: MockMaliciousSiteProtectionManager())
        let viewModel = TabCollectionViewModel(tabCollection: TabCollection(tabs: [newTabTab]))
        let tabLoadedPromise = tab.webViewDidFinishNavigationPublisher.timeout(10).first().promise()
        let newTabLoadedPromise = newTabTab.webViewDidFinishNavigationPublisher.timeout(10).first().promise()
        window = WindowsManager.openNewWindow(with: viewModel)!

        viewModel.select(at: .pinned(0))
        _=try await tabLoadedPromise.value
        _=try await newTabLoadedPromise.value

        XCTAssertEqual(window.firstResponder, tab.webView)

        let viewModel2 = TabCollectionViewModel(tabCollection: TabCollection(tabs: [Tab(content: .newtab, privacyFeatures: privacyFeaturesMock, maliciousSiteDetector: MockMaliciousSiteProtectionManager())]))
        let window2 = WindowsManager.openNewWindow(with: viewModel2)!
        defer {
            window2.close()
        }

        let firstResponderChangeExpectation = window2.responderDidChangeExpectation(to: tab.webView)
        viewModel2.select(at: .pinned(0))

        await fulfillment(of: [firstResponderChangeExpectation], timeout: 5)

        XCTAssertEqual(window.firstResponder, window)
        XCTAssertEqual(window2.firstResponder, tab.webView)

        // when activating a Pinned Tab in another window when its Address Bar is active, it should be kept active
        _=window.makeFirstResponder(addressBarTextField)
        window.makeKeyAndOrderFront(nil)

        let becomesOwnFirstResponder = expectation(
            for: NSPredicate { [weak window2] _, _ in
                guard let window2 else { return false }
                return window2.firstResponder === window2
            },
            evaluatedWith: nil
        )

        await fulfillment(of: [becomesOwnFirstResponder], timeout: 5)
        XCTAssertTrue(isAddressBarFirstResponder)
    }

    @MainActor
    func test_WhenSiteCertificateNil_ThenAddressBarShowsShieldAnimation() async throws {
        // GIVEN
        let evaluator = MockCertificateEvaluator()
        let tab = Tab(content: .url(.duckDuckGo, credential: nil, source: .userEntered("")), webViewConfiguration: schemeHandler.webViewConfiguration(), certificateTrustEvaluator: evaluator, maliciousSiteDetector: MockMaliciousSiteProtectionManager())
        let viewModel = TabCollectionViewModel(tabCollection: TabCollection(tabs: [tab]))
        let tabLoadedPromise = tab.webViewDidFinishNavigationPublisher.timeout(10).first().promise()

        // WHEN
        window = WindowsManager.openNewWindow(with: viewModel)!

        _=try await tabLoadedPromise.value

        // THEN - For protected sites, the shield is now shown via Lottie animation instead of static image
        let addressBarButtonsVC = mainViewController.navigationBarViewController.addressBarViewController!.addressBarButtonsViewController!
        XCTAssertFalse(addressBarButtonsVC.shieldAnimationView.isHidden, "Shield animation should be visible for protected sites")
        XCTAssertTrue(addressBarButtonsVC.shieldDotAnimationView.isHidden, "Shield dot animation should be hidden for protected sites")
        XCTAssertNil(addressBarButtonsVC.privacyDashboardButton.image, "Static image should be nil when using Lottie animation")
    }

    @MainActor
    func test_WhenSiteCertificateValid_ThenAddressBarShowsShieldAnimation() async throws {
        // GIVEN
        let evaluator = MockCertificateEvaluator()
        evaluator.isValidCertificate = true
        let tab = Tab(content: .url(.duckDuckGo, credential: nil, source: .userEntered("")), webViewConfiguration: schemeHandler.webViewConfiguration(), certificateTrustEvaluator: evaluator, maliciousSiteDetector: MockMaliciousSiteProtectionManager())
        let viewModel = TabCollectionViewModel(tabCollection: TabCollection(tabs: [tab]))
        let tabLoadedPromise = tab.webViewDidFinishNavigationPublisher.timeout(10).first().promise()

        // WHEN
        window = WindowsManager.openNewWindow(with: viewModel)!

        _=try await tabLoadedPromise.value

        // THEN - For protected sites with valid certificate, the shield is shown via Lottie animation
        let addressBarButtonsVC = mainViewController.navigationBarViewController.addressBarViewController!.addressBarButtonsViewController!
        XCTAssertFalse(addressBarButtonsVC.shieldAnimationView.isHidden, "Shield animation should be visible for protected sites")
        XCTAssertTrue(addressBarButtonsVC.shieldDotAnimationView.isHidden, "Shield dot animation should be hidden for valid certificate")
        XCTAssertNil(addressBarButtonsVC.privacyDashboardButton.image, "Static image should be nil when using Lottie animation")
    }

    @MainActor
    func test_WhenSiteCertificateInvalid_ThenAddressBarShowsDottedShieldIcon() async throws {
        // GIVEN
        let expectedImage = NSApp.delegateTyped.themeManager.theme.addressBarStyleProvider.privacyShieldStyleProvider.iconWithDot
        let evaluator = MockCertificateEvaluator()
        evaluator.isValidCertificate = false
        let tab = Tab(content: .url(.duckDuckGo, credential: nil, source: .userEntered("")), webViewConfiguration: schemeHandler.webViewConfiguration(), certificateTrustEvaluator: evaluator, maliciousSiteDetector: MockMaliciousSiteProtectionManager())
        let viewModel = TabCollectionViewModel(tabCollection: TabCollection(tabs: [tab]))
        let tabLoadedPromise = tab.webViewDidFinishNavigationPublisher.timeout(10).first().promise()

        // WHEN
        window = WindowsManager.openNewWindow(with: viewModel)!

        _ = try await tabLoadedPromise.value

        // THEN
        let shieldImage = mainViewController.navigationBarViewController.addressBarViewController!.addressBarButtonsViewController!.privacyDashboardButton.image!
        XCTAssertImagesEqual(shieldImage, expectedImage)
    }

    @MainActor
    func test_WhenSwitchingFromProtectedSiteToLocalFile_ThenShieldAnimationIsHidden() async throws {
        // GIVEN
        let fileURL = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).html")
        try Self.testHtml.write(to: fileURL, atomically: true, encoding: .utf8)
        defer { try? FileManager.default.removeItem(at: fileURL) }

        let siteTab = Tab(content: .url(.duckDuckGo, credential: nil, source: .userEntered("")), webViewConfiguration: schemeHandler.webViewConfiguration(), certificateTrustEvaluator: MockCertificateEvaluator(), maliciousSiteDetector: MockMaliciousSiteProtectionManager())
        let fileTab = Tab(content: .url(fileURL, credential: nil, source: .userEntered("")), webViewConfiguration: schemeHandler.webViewConfiguration(), maliciousSiteDetector: MockMaliciousSiteProtectionManager())
        let viewModel = TabCollectionViewModel(tabCollection: TabCollection(tabs: [siteTab, fileTab]))
        let siteLoadedPromise = siteTab.webViewDidFinishNavigationPublisher.timeout(10).first().promise()

        window = WindowsManager.openNewWindow(with: viewModel)!
        _ = try await siteLoadedPromise.value

        let addressBarButtonsVC = mainViewController.navigationBarViewController.addressBarViewController!.addressBarButtonsViewController!
        XCTAssertFalse(addressBarButtonsVC.shieldAnimationView.isHidden)

        // WHEN
        let fileLoadedPromise = fileTab.webViewDidFinishNavigationPublisher.timeout(10).first().promise()
        viewModel.select(at: .unpinned(1))
        _ = try await fileLoadedPromise.value

        // THEN
        XCTAssertTrue(addressBarButtonsVC.shieldAnimationView.isHidden)
        XCTAssertTrue(addressBarButtonsVC.shieldDotAnimationView.isHidden)
    }

    @MainActor
    func test_ZoomLevelNonDefault_ThenZoomButtonIsVisible() async throws {
        // GIVEN
        let tab = Tab(content: .url(.duckDuckGo, credential: nil, source: .userEntered("")), webViewConfiguration: schemeHandler.webViewConfiguration(), maliciousSiteDetector: MockMaliciousSiteProtectionManager())
        let viewModel = TabCollectionViewModel(tabCollection: TabCollection(tabs: [tab]))
        viewModel.selectedTabViewModel?.zoomWasSet(to: .percent150)
        let tabLoadedPromise = tab.webViewDidFinishNavigationPublisher.timeout(10).first().promise()

        // WHEN
        window = WindowsManager.openNewWindow(with: viewModel)!

        _=try await tabLoadedPromise.value

        // THEN
        let zoomButton = mainViewController.navigationBarViewController.addressBarViewController!.addressBarButtonsViewController!.zoomButton!
        XCTAssertTrue(zoomButton.isVisible)
    }

    @MainActor
    func test_ZoomLevelDefault_ThenZoomButtonIsNotVisible() async throws {
        // GIVEN
        let tab = Tab(content: .url(.duckDuckGo, credential: nil, source: .userEntered("")), webViewConfiguration: schemeHandler.webViewConfiguration(), maliciousSiteDetector: MockMaliciousSiteProtectionManager())
        tab.webView.zoomLevel = NSApp.delegateTyped.accessibilityPreferences.defaultPageZoom
        let viewModel = TabCollectionViewModel(tabCollection: TabCollection(tabs: [tab]))
        viewModel.selectedTabViewModel?.zoomWasSet(to: .percent100)
        let tabLoadedPromise = tab.webViewDidFinishNavigationPublisher.timeout(10).first().promise()

        // WHEN
        window = WindowsManager.openNewWindow(with: viewModel)!

        _=try await tabLoadedPromise.value

        // THEN
        let zoomButton = mainViewController.navigationBarViewController.addressBarViewController!.addressBarButtonsViewController!.zoomButton!
        XCTAssertFalse(zoomButton.isVisible)
    }

    @MainActor
    func test_WhenControlTextDidChange_ThenReporterMeasureAddressBarTypedInCalled() {
        // Drain objects autoreleased during UI creation before the deallocation checks.
        autoreleasepool {
            defer {
                window?.close()
                window = nil
            }

            // GIVEN
            let viewModel = TabCollectionViewModel(tabCollection: TabCollection(tabs: [Tab(content: .newtab, maliciousSiteDetector: MockMaliciousSiteProtectionManager())]))
            window = WindowsManager.openNewWindow(with: viewModel)!
            let textField = mainViewController.navigationBarViewController.addressBarViewController?.addressBarTextField
            XCTAssertNotNil(textField?.onboardingDelegate)
            let reporter = CapturingOnboardingAddressBarReporting()
            textField?.onboardingDelegate = reporter

            // WHEN
            textField?.controlTextDidChange(.init(name: .PasswordManagerChanged))

            // THEN
            XCTAssertTrue(reporter.measureAddressBarTypedInCalled)
        }
    }

    @MainActor
    func testWhenWindowIsClosedWhileAskAIChatButtonContracts_windowObjectsAreDeallocated() {
        weak var addressBarButtonsViewController: AddressBarButtonsViewController?
        weak var tabCollectionViewModel: TabCollectionViewModel?
        weak var suggestionWindow: NSWindow?

        autoreleasepool {
            // Suggestion windows left over from earlier tests aren't this test's concern:
            // remember them (weakly) so the lookup below finds only the new window's one
            let preexistingSuggestionWindows = NSHashTable<NSWindow>.weakObjects()
            NSApp.windows
                .filter { $0.contentViewController is SuggestionViewController }
                .forEach { preexistingSuggestionWindows.add($0) }

            // GIVEN the Ask AI Chat button is expanded because the address bar has a user-typed value
            let tab = Tab(content: .newtab, privacyFeatures: privacyFeaturesMock, maliciousSiteDetector: MockMaliciousSiteProtectionManager())
            let viewModel = TabCollectionViewModel(tabCollection: TabCollection(tabs: [tab]))
            window = WindowsManager.openNewWindow(with: viewModel)!
            addressBarButtonsViewController = mainViewController.navigationBarViewController.addressBarViewController!.addressBarButtonsViewController!
            tabCollectionViewModel = viewModel
            suggestionWindow = NSApp.windows.first(where: {
                $0.contentViewController is SuggestionViewController && !preexistingSuggestionWindows.contains($0)
            })
            XCTAssertNotNil(suggestionWindow, "The new window should have its own suggestion window")

            _=window.makeFirstResponder(addressBarTextField)
            XCTAssertTrue(isAddressBarFirstResponder)
            // Set the value directly rather than typing it: typing would also open the suggestions window
            addressBarButtonsViewController?.textFieldValue = .text("cats", userTyped: true)
            XCTAssertEqual(addressBarButtonsViewController?.isAskAIChatButtonExpanded, true)
        }

        // WHEN the address bar is deactivated, starting the button contraction animation,
        // and the window is closed in the same run loop pass, before the animation can complete
        autoreleasepool {
            _=window.makeFirstResponder(nil)
            XCTAssertEqual(addressBarButtonsViewController?.isAskAIChatButtonExpanded, false)

            window.close()
            window = nil
        }

        // THEN the window object graph is released right away, without waiting for the animation
        // completion handler, which AppKit defers until the animation finishes (indefinitely while
        // the display is asleep). No run loop pass happens between closing and checking, so the
        // 0.2s animation can never have completed here, whatever the display state.
        XCTAssertNil(addressBarButtonsViewController, "AddressBarButtonsViewController should be deallocated when its window closes")
        XCTAssertNil(tabCollectionViewModel, "TabCollectionViewModel should be deallocated when its window closes")

        // Let the suggestions window finish its (asynchronous) teardown before the test ends,
        // so the app's DEBUG deallocation checks don't trip on it during the test cleanup
        let deadline = Date().addingTimeInterval(5)
        while suggestionWindow != nil, Date() < deadline {
            RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        }
        XCTAssertNil(suggestionWindow, "Suggestion window should be deallocated when its window closes")
    }
}

private extension NSWindow {

    func responderDidChangeExpectation(to firstResponder: NSResponder, line: UInt = #line) -> XCTestExpectation {
        let expectation = XCTestExpectation(description: "\(line): First responder changed to \(firstResponder)")
        var cancellable: AnyCancellable?
        cancellable = NotificationCenter.default.publisher(for: MainWindow.firstResponderDidChangeNotification, object: self)
            .sink { [weak self] _ in
                Logger.tests.info("First responder changed to \(String(describing: self?.firstResponder))")
                if self?.firstResponder === firstResponder {
                    expectation.fulfill()
                    withExtendedLifetime(cancellable) {}
                    cancellable = nil
                }
            }

        return expectation
    }

}

/// App preferences modified by the tests, restored on tear down.
@MainActor
private struct SavedPreferences {
    let customHomePageURL: String
    let launchToCustomHomePage: Bool
    let pinnedTabsMode: PinnedTabsMode
    let showFullURL: Bool
    let showAutocompleteSuggestions: Bool

    init() {
        customHomePageURL = NSApp.delegateTyped.startupPreferences.customHomePageURL
        launchToCustomHomePage = NSApp.delegateTyped.startupPreferences.launchToCustomHomePage
        pinnedTabsMode = NSApp.delegateTyped.tabsPreferences.pinnedTabsMode
        showFullURL = NSApp.delegateTyped.appearancePreferences.showFullURL
        showAutocompleteSuggestions = NSApp.delegateTyped.searchPreferences.showAutocompleteSuggestions
    }

    func restore() {
        NSApp.delegateTyped.startupPreferences.customHomePageURL = customHomePageURL
        NSApp.delegateTyped.startupPreferences.launchToCustomHomePage = launchToCustomHomePage
        NSApp.delegateTyped.tabsPreferences.pinnedTabsMode = pinnedTabsMode
        NSApp.delegateTyped.appearancePreferences.showFullURL = showFullURL
        NSApp.delegateTyped.searchPreferences.showAutocompleteSuggestions = showAutocompleteSuggestions
    }
}

private extension UserDefaults {

    func overrideValuesInArgumentDomain(_ values: [String: Any]) {
        replaceArgumentDomain(with: volatileDomain(forName: UserDefaults.argumentDomain).merging(values) { $1 })
    }

    func replaceArgumentDomain(with argumentDomain: [String: Any]) {
        // `setVolatileDomain` doesn‘t replace an existing domain
        removeVolatileDomain(forName: UserDefaults.argumentDomain)
        setVolatileDomain(argumentDomain, forName: UserDefaults.argumentDomain)
    }

}

class MockCertificateEvaluator: CertificateTrustEvaluating {
    var isValidCertificate: Bool? = true

    func evaluateCertificateTrust(trust: SecTrust?) -> Bool? {
        return isValidCertificate
    }
}

class CapturingOnboardingAddressBarReporting: OnboardingAddressBarReporting {
    var measureAddressBarTypedInCalled = false

    func measureAddressBarTypedIn() {
        measureAddressBarTypedInCalled = true
    }

    func measurePrivacyDashboardOpened() {
    }

    func measureSiteVisited() {
    }
}

final class MockMaliciousSiteProtectionManager: MaliciousSiteDetecting {
    private(set) var didCallStartFetching = false
    private(set) var didCallRegisterBackgroundRefreshTaskHandler = false

    var threatKind: ThreatKind?

    func startFetching() {
        didCallStartFetching = true
    }

    func registerBackgroundRefreshTaskHandler() {
        didCallRegisterBackgroundRefreshTaskHandler = true
    }

    func evaluate(_ url: URL) async -> MaliciousSiteProtection.ThreatKind? {
        threatKind
    }

}
