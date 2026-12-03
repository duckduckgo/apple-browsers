//
//  WebExtensionContentScriptPolyfillTests.swift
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

/// Exercises `WebExtensionContentScriptPolyfill.source` in a bare `JSContext` standing in for a
/// content-script world without `requestIdleCallback`. Tests of the `chrome` and `browser` globals
/// put plain objects there standing in for WebKit's namespace.
///
/// `JSContext` has no timers, so the fixture supplies a `setTimeout` that queues callbacks until
/// the test runs them with `runTimers()`.
final class WebExtensionContentScriptPolyfillTests: XCTestCase {

    private var context: JSContext!
    private var exceptions: [String] = []

    override func setUpWithError() throws {
        try super.setUpWithError()

        context = try XCTUnwrap(JSContext())
        context.exceptionHandler = { [weak self] _, exception in
            self?.exceptions.append(exception?.toString() ?? "unknown exception")
        }

        context.evaluateScript("""
        var pendingTimers = {};
        var nextTimerID = 1;
        globalThis.setTimeout = function(callback) {
            var id = nextTimerID++;
            pendingTimers[id] = callback;
            return id;
        };
        globalThis.clearTimeout = function(id) {
            delete pendingTimers[id];
        };
        function runTimers() {
            Object.keys(pendingTimers).forEach(function(id) {
                var callback = pendingTimers[id];
                delete pendingTimers[id];
                callback();
            });
        }
        """)
        try assertNoExceptions()
    }

    override func tearDownWithError() throws {
        context = nil
        exceptions = []
        try super.tearDownWithError()
    }

    func testWhenIdleCallbacksAreMissing_ThenThePolyfillDefinesThem() throws {
        try evaluatePolyfill()

        try assertTrue("typeof requestIdleCallback === 'function'")
        try assertTrue("typeof cancelIdleCallback === 'function'")
    }

    func testWhenAnIdleCallbackIsRequested_ThenItRunsLaterWithAnIdleDeadline() throws {
        try evaluatePolyfill()

        context.evaluateScript("""
        var deadlines = [];
        requestIdleCallback(function(deadline) {
            deadlines.push({ didTimeout: deadline.didTimeout, timeRemaining: deadline.timeRemaining() });
        });
        """)
        try assertTrue("deadlines.length === 0")

        context.evaluateScript("runTimers();")

        try assertTrue("deadlines.length === 1")
        try assertTrue("deadlines[0].didTimeout === false")
        try assertTrue("typeof deadlines[0].timeRemaining === 'number'")
        try assertTrue("deadlines[0].timeRemaining >= 0 && deadlines[0].timeRemaining <= 50")
    }

    func testWhenAnIdleCallbackIsRequestedWithATimeout_ThenItStillRuns() throws {
        try evaluatePolyfill()

        context.evaluateScript("""
        var calls = 0;
        requestIdleCallback(function() { calls++; }, { timeout: 1000 });
        runTimers();
        """)

        try assertTrue("calls === 1")
    }

    func testWhenAnIdleCallbackIsCancelled_ThenItNeverRuns() throws {
        try evaluatePolyfill()

        context.evaluateScript("""
        var calls = 0;
        var handle = requestIdleCallback(function() { calls++; });
        cancelIdleCallback(handle);
        runTimers();
        """)

        try assertTrue("calls === 0")
    }

    func testWhenIdleCallbacksAlreadyExist_ThenThePolyfillLeavesThemAlone() throws {
        context.evaluateScript("""
        var nativeRequestIdleCallback = function() { return 42; };
        var nativeCancelIdleCallback = function() {};
        globalThis.requestIdleCallback = nativeRequestIdleCallback;
        globalThis.cancelIdleCallback = nativeCancelIdleCallback;
        """)

        try evaluatePolyfill()

        try assertTrue("requestIdleCallback === nativeRequestIdleCallback")
        try assertTrue("cancelIdleCallback === nativeCancelIdleCallback")
    }

    // MARK: - API Globals

    func testWhenAScriptReplacesTheAPIGlobals_ThenTheyKeepWebKitsNamespace() throws {
        installNamespaceGlobals()
        try evaluatePolyfill()

        context.evaluateScript("""
        globalThis.browser = new Proxy({}, {});
        globalThis.chrome = new Proxy({}, {});
        (function() {
            "use strict";
            globalThis.browser = new Proxy({}, {});
            chrome = new Proxy({}, {});
        })();
        """)
        try assertNoExceptions()

        try assertTrue("globalThis.browser === nativeBrowser")
        try assertTrue("globalThis.chrome === nativeChrome")
    }

    func testWhenThePolyfillRunsTwice_ThenTheAPIGlobalsStillKeepWebKitsNamespace() throws {
        installNamespaceGlobals()
        try evaluatePolyfill()
        try evaluatePolyfill()

        context.evaluateScript("browser = {}; chrome = {};")
        try assertNoExceptions()

        try assertTrue("browser === nativeBrowser")
        try assertTrue("chrome === nativeChrome")
        try assertTrue("typeof requestIdleCallback === 'function'")
    }

    func testWhenAnAssignmentToAnAPIGlobalIsIgnored_ThenItIsLoggedOnce() throws {
        installNamespaceGlobals()
        context.evaluateScript("""
        var consoleMessages = [];
        globalThis.console = { info: function(message) { consoleMessages.push(message); } };
        """)
        try evaluatePolyfill()

        context.evaluateScript("browser = {}; chrome = {}; browser = {};")
        try assertNoExceptions()

        try assertTrue("consoleMessages.length === 1")
        try assertTrue("consoleMessages[0].indexOf('browser') !== -1")
    }

    func testWhenThereAreNoAPIGlobals_ThenThePolyfillStillDefinesTheIdleCallbacks() throws {
        try evaluatePolyfill()

        try assertTrue("typeof requestIdleCallback === 'function'")
        try assertTrue("typeof chrome === 'undefined' && typeof browser === 'undefined'")
    }

    // MARK: - Helpers

    /// Puts plain objects where WebKit puts its namespace objects in a content-script world.
    private func installNamespaceGlobals() {
        context.evaluateScript("""
        globalThis.nativeBrowser = { runtime: {} };
        globalThis.nativeChrome = { runtime: {} };
        globalThis.browser = nativeBrowser;
        globalThis.chrome = nativeChrome;
        """)
    }

    private func evaluatePolyfill(file: StaticString = #filePath, line: UInt = #line) throws {
        context.evaluateScript(WebExtensionContentScriptPolyfill.source)
        try assertNoExceptions(file: file, line: line)
    }

    private func assertTrue(_ expression: String, file: StaticString = #filePath, line: UInt = #line) throws {
        let value = context.evaluateScript(expression)
        try assertNoExceptions(file: file, line: line)
        XCTAssertTrue(value?.toBool() ?? false, expression, file: file, line: line)
    }

    private func assertNoExceptions(file: StaticString = #filePath, line: UInt = #line) throws {
        XCTAssertEqual(exceptions, [], file: file, line: line)
        exceptions = []
    }
}
