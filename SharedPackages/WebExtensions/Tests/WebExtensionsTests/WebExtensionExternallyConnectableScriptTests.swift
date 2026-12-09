//
//  WebExtensionExternallyConnectableScriptTests.swift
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

import JavaScriptCore
import XCTest
@testable import WebExtensions

/// Runs `WebExtensionExternallyConnectableScript.source` in a bare `JSContext` set up like a website
/// WebKit gives `browser.runtime`, with a fake WebKit `sendMessage` that records what it was called
/// with and a fake app handler.
final class WebExtensionExternallyConnectableScriptTests: XCTestCase {

    private static let chromeIdentifier = "ghmbeldphafepmbegfdlkpapadhbakde"
    private static let uniqueIdentifier = "3F2504E0-4F89-11D3-9A0C-0305E82C3301"

    private var context: JSContext!
    private var exceptions: [String] = []

    override func setUpWithError() throws {
        try super.setUpWithError()
        context = JSContext()
        context.exceptionHandler = { [weak self] _, exception in
            self?.exceptions.append(exception?.toString() ?? "unknown exception")
        }
        context.evaluateScript("""
        var location = { protocol: "https:" };
        var sentMessages = [];
        var nativeQueries = [];
        var nativeTranslations = { "\(Self.chromeIdentifier)": "\(Self.uniqueIdentifier)" };
        var nativeIsConnectable = true;
        var nativeFails = false;
        var browser = { runtime: {
            sendMessage: function() {
                var args = Array.prototype.slice.call(arguments);
                sentMessages.push(args);
                var callback = args[args.length - 1];
                if (typeof callback === "function") {
                    callback("reply to " + args[0]);
                    return undefined;
                }
                return Promise.resolve("reply to " + args[0]);
            },
            connect: function() { return "port"; }
        } };
        var webkit = { messageHandlers: { "\(WebExtensionExternallyConnectableScript.messageHandlerName)": {
            postMessage: function(body) {
                nativeQueries.push(body);
                if (nativeFails) {
                    return Promise.reject(new Error("Web extensions are unavailable"));
                }
                if (body && typeof body.extensionId === "string") {
                    return Promise.resolve(nativeTranslations[body.extensionId] || null);
                }
                return Promise.resolve(nativeIsConnectable);
            }
        } } };
        """)
        try assertNoExceptions()
    }

    override func tearDownWithError() throws {
        context = nil
        exceptions = []
        try super.tearDownWithError()
    }

    // MARK: - Translation

    func testWhenPageNamesAChromeIdentifierWithAPromise_ThenWebKitGetsTheUniqueIdentifier() throws {
        try evaluateScript()

        context.evaluateScript("""
        var result;
        browser.runtime.sendMessage("\(Self.chromeIdentifier)", { type: "fork" }).then(function(value) { result = value; });
        """)

        try assertTrue("sentMessages.length === 1")
        try assertTrue("sentMessages[0][0] === '\(Self.uniqueIdentifier)'")
        try assertTrue("sentMessages[0][1].type === 'fork'")
        try assertTrue("result === 'reply to \(Self.uniqueIdentifier)'")
    }

    func testWhenPageNamesAChromeIdentifierWithACallback_ThenWebKitGetsTheUniqueIdentifierAndTheCallback() throws {
        try evaluateScript()

        context.evaluateScript("""
        var result;
        var returned = browser.runtime.sendMessage("\(Self.chromeIdentifier)", { type: "fork" }, function(value) { result = value; });
        """)

        try assertTrue("returned === undefined")
        try assertTrue("sentMessages.length === 1")
        try assertTrue("sentMessages[0][0] === '\(Self.uniqueIdentifier)'")
        try assertTrue("sentMessages[0].length === 3")
        try assertTrue("result === 'reply to \(Self.uniqueIdentifier)'")
    }

    func testWhenPageNamesAnUnknownIdentifier_ThenWebKitGetsTheCallUnchanged() throws {
        try evaluateScript()

        context.evaluateScript("""
        var result;
        browser.runtime.sendMessage("unknown", { type: "fork" }, { includeTlsChannelId: false }).then(function(value) { result = value; });
        """)

        try assertTrue("sentMessages.length === 1")
        try assertTrue("sentMessages[0][0] === 'unknown'")
        try assertTrue("sentMessages[0].length === 3")
        try assertTrue("result === 'reply to unknown'")
    }

    func testWhenTheAppCannotAnswer_ThenWebKitGetsTheCallUnchanged() throws {
        context.evaluateScript("nativeFails = true;")
        try evaluateScript()

        context.evaluateScript("""
        var result;
        browser.runtime.sendMessage("\(Self.chromeIdentifier)", { type: "fork" }).then(function(value) { result = value; });
        """)

        try assertTrue("sentMessages.length === 1")
        try assertTrue("sentMessages[0][0] === '\(Self.chromeIdentifier)'")
        try assertTrue("result === 'reply to \(Self.chromeIdentifier)'")
    }

    func testWhenTheMessageIsTheOnlyArgument_ThenTheAppIsNotAsked() throws {
        try evaluateScript()

        context.evaluateScript("var returned = browser.runtime.sendMessage('\(Self.chromeIdentifier)');")

        try assertTrue("sentMessages.length === 1")
        try assertTrue("sentMessages[0][0] === '\(Self.chromeIdentifier)'")
        try assertTrue("nativeQueries.every(function(query) { return query.extensionId === undefined; })")
    }

    func testWhenPageReplacesTheHandlerLater_ThenTheOriginalHandlerIsAsked() throws {
        try evaluateScript()

        context.evaluateScript("""
        webkit.messageHandlers["\(WebExtensionExternallyConnectableScript.messageHandlerName)"] = {
            postMessage: function() { return Promise.resolve("forged"); }
        };
        browser.runtime.sendMessage("\(Self.chromeIdentifier)", {});
        """)

        try assertTrue("sentMessages[0][0] === '\(Self.uniqueIdentifier)'")
    }

    func testWhenScriptRuns_ThenConnectIsLeftAlone() throws {
        try evaluateScript()

        try assertTrue("browser.runtime.connect('\(Self.chromeIdentifier)') === 'port'")
    }

    // MARK: - chrome global

    func testWhenAnExtensionListsThePage_ThenChromeIsDefinedWithTheWrappedRuntime() throws {
        try evaluateScript()

        try assertTrue("'chrome' in globalThis")
        try assertTrue("chrome.runtime === browser.runtime")

        context.evaluateScript("chrome.runtime.sendMessage('\(Self.chromeIdentifier)', {});")
        try assertTrue("sentMessages[0][0] === '\(Self.uniqueIdentifier)'")
    }

    func testWhenNoExtensionListsThePage_ThenChromeIsNotDefined() throws {
        context.evaluateScript("nativeIsConnectable = false;")

        try evaluateScript()

        try assertTrue("!('chrome' in globalThis)")
    }

    func testWhenPageHasChrome_ThenItIsLeftAlone() throws {
        context.evaluateScript("var chrome = { own: true };")

        try evaluateScript()

        try assertTrue("chrome.own === true")
        try assertTrue("chrome.runtime === undefined")
    }

    // MARK: - Pages the script leaves alone

    func testWhenPageIsAnExtensionPage_ThenScriptDoesNothing() throws {
        context.evaluateScript("location.protocol = 'webkit-extension:';")

        try evaluateScript()
        context.evaluateScript("browser.runtime.sendMessage('\(Self.chromeIdentifier)', {});")

        try assertTrue("sentMessages[0][0] === '\(Self.chromeIdentifier)'")
        try assertTrue("nativeQueries.length === 0")
        try assertTrue("!('chrome' in globalThis)")
    }

    func testWhenWebKitGivesThePageNoSendMessage_ThenScriptDoesNothing() throws {
        context.evaluateScript("delete browser.runtime.sendMessage;")

        try evaluateScript()

        try assertTrue("browser.runtime.sendMessage === undefined")
        try assertTrue("nativeQueries.length === 0")
        try assertTrue("!('chrome' in globalThis)")
    }

    // MARK: - Helpers

    private func evaluateScript(file: StaticString = #filePath, line: UInt = #line) throws {
        context.evaluateScript(WebExtensionExternallyConnectableScript.source)
        try assertNoExceptions(file: file, line: line)
    }

    private func assertTrue(_ expression: String, file: StaticString = #filePath, line: UInt = #line) throws {
        let value = try XCTUnwrap(context.evaluateScript(expression), file: file, line: line)
        try assertNoExceptions(file: file, line: line)
        XCTAssertTrue(value.toBool(), expression, file: file, line: line)
    }

    private func assertNoExceptions(file: StaticString = #filePath, line: UInt = #line) throws {
        XCTAssertEqual(exceptions, [], file: file, line: line)
        exceptions = []
    }
}
