//
//  WebExtensionAPIStubScriptTests.swift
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

import CryptoKit
import JavaScriptCore
import XCTest
@testable import WebExtensions

/// Exercises `WebExtensionAPIStubScript.source` in a bare `JSContext` seeded with the subset of
/// `chrome.*` that WebKit actually exposes to a background page.
final class WebExtensionAPIStubScriptTests: XCTestCase {

    private struct ScheduledTimer {
        let callback: JSValue
        let delay: Double
    }

    private var context: JSContext!
    private var exceptions: [String] = []
    private var scheduledTimers: [ScheduledTimer] = []
    private var scheduledIntervals: [ScheduledTimer] = []
    /// Backs the fake `chrome.storage.local`, as JSON per key, so it outlives a context: two
    /// contexts made in one test see the same storage, like two pages of one extension.
    private var storageLocalItems: [String: String] = [:]

    override func setUpWithError() throws {
        try super.setUpWithError()
        try makeExtensionPageContext()
    }

    override func tearDownWithError() throws {
        context = nil
        exceptions = []
        scheduledTimers = []
        scheduledIntervals = []
        storageLocalItems = [:]
        try super.tearDownWithError()
    }

    // MARK: - Page Origin

    func testWhenPageIsAWebsite_ThenScriptDoesNothing() throws {
        context.evaluateScript("""
        var location = { protocol: "https:" };
        var navigator = {};
        chrome = { runtime: {} };
        """)
        try assertNoExceptions()

        try evaluateStubScript()

        try assertTrue("chrome.notifications === undefined")
        try assertTrue("globalThis['\(WebExtensionAPIStubScript.retentionPropertyName)'] === undefined")
        try assertTrue("consoleMessages.length === 0")
        try assertTrue("navigator.userAgentData === undefined")
    }

    func testWhenPageIsAnExtensionPage_ThenScriptInstallsStubs() throws {
        context.evaluateScript("""
        var location = { protocol: "webkit-extension:" };
        """)
        try assertNoExceptions()

        try evaluateStubScript()

        try assertTrue("chrome.notifications !== undefined")
    }

    // MARK: - Client Hints

    func testWhenClientHintsAreMissing_ThenExtensionsCanDetectDuckDuckGo() throws {
        context.evaluateScript("var navigator = { userAgent: 'Mozilla/5.0 Chrome/140.0.0.0 Safari/605.1.15 Ddg/18.0' };")

        try evaluateStubScript()

        try assertTrue("navigator.userAgentData.brands.some(function(item) { return item.brand === 'DuckDuckGo'; })")
        try assertTrue("navigator.userAgentData.brands[0].version === '140'")
        try assertTrue("navigator.userAgentData.platform === 'macOS'")
        try assertTrue("navigator.userAgentData.mobile === false")
        try assertTrue("JSON.stringify(navigator.userAgentData) === JSON.stringify(navigator.userAgentData.toJSON())")
        try assertTrue("navigator.userAgent.indexOf('Chrome/140.0.0.0') !== -1")

        context.evaluateScript("navigator.userAgentData.brands[0].brand = 'Changed';")
        try assertTrue("navigator.userAgentData.brands[0].brand === 'DuckDuckGo'")
    }

    func testWhenFullVersionListIsRequested_ThenItIncludesDuckDuckGo() throws {
        context.evaluateScript("var navigator = { userAgent: 'Chrome/140.0.0.0' };")
        try evaluateStubScript()

        context.evaluateScript("""
        var hintsResult;
        navigator.userAgentData.getHighEntropyValues(['fullVersionList', 'architecture']).then(function(value) { hintsResult = value; });
        """)
        try assertTrue("hintsResult.fullVersionList[0].brand === 'DuckDuckGo'")
        try assertTrue("hintsResult.fullVersionList[0].version === '140.0.0.0'")
        try assertTrue("hintsResult.brands[0].version === '140'")
        try assertTrue("hintsResult.architecture === undefined")

        context.evaluateScript("navigator.userAgentData.getHighEntropyValues([]).then(function(value) { hintsResult = value; });")
        try assertTrue("hintsResult.fullVersionList === undefined")
    }

    func testWhenHintsChangeAfterTheCall_ThenTheOriginalRequestIsUsed() throws {
        context.evaluateScript("var navigator = { userAgent: 'Chrome/140.0.0.0' };")
        try evaluateStubScript()

        context.evaluateScript("""
        var hints = ['fullVersionList'];
        var hintsResult;
        navigator.userAgentData.getHighEntropyValues(hints).then(function(value) { hintsResult = value; });
        hints.length = 0;
        """)

        try assertTrue("hintsResult.fullVersionList !== undefined")
        try assertTrue("hintsResult.fullVersionList[0].brand === 'DuckDuckGo'")
    }

    func testWhenHintValuesNeedStringConversion_ThenTheyAreRecognized() throws {
        context.evaluateScript("var navigator = { userAgent: 'Chrome/140.0.0.0' };")
        try evaluateStubScript()

        context.evaluateScript("""
        var hintsResult;
        navigator.userAgentData.getHighEntropyValues([new String('fullVersionList')]).then(function(value) { hintsResult = value; });
        """)

        try assertTrue("hintsResult.fullVersionList !== undefined")
        try assertTrue("hintsResult.fullVersionList[0].brand === 'DuckDuckGo'")
    }

    func testWhenHintsAreInvalid_ThenThePromiseRejectsWithTypeError() throws {
        context.evaluateScript("var navigator = { userAgent: 'Chrome/140.0.0.0' };")
        try evaluateStubScript()

        context.evaluateScript("""
        var invalidResults;
        var invalidHints = [null, undefined, 42, 'fullVersionList', {}, [Symbol('hint')]];
        Promise.all(invalidHints.map(function(hints) {
            return navigator.userAgentData.getHighEntropyValues(hints).then(
                function() { return false; },
                function(error) { return error instanceof TypeError; }
            );
        })).then(function(values) { invalidResults = values; });
        """)

        try assertTrue("invalidResults.length === invalidHints.length")
        try assertTrue("invalidResults.every(function(rejected) { return rejected; })")
    }

    func testWhenNativeReceivesHints_ThenTheyAreNormalizedAtCallTime() throws {
        context.evaluateScript("""
        var nativeRequested;
        var navigator = { userAgent: 'Chrome/140.0.0.0', userAgentData: {
            brands: [], mobile: false, platform: 'macOS',
            getHighEntropyValues: function(hints) {
                nativeRequested = hints;
                return Promise.resolve({ fullVersionList: [] });
            }
        } };
        """)
        try evaluateStubScript()

        context.evaluateScript("""
        var hintsResult;
        var hints = [{ toString: function() { return 'fullVersionList'; } }];
        navigator.userAgentData.getHighEntropyValues(hints).then(function(value) { hintsResult = value; });
        hints.length = 0;
        """)

        try assertTrue("JSON.stringify(nativeRequested) === '[\"fullVersionList\"]'")
        try assertTrue("hintsResult.fullVersionList[0].brand === 'DuckDuckGo'")
    }

    func testWhenNativeOmitsFullVersionList_ThenItRemainsOmitted() throws {
        context.evaluateScript("""
        var nativeResult = { brands: [{ brand: 'AppleWebKit', version: '605' }], mobile: false, platform: 'macOS' };
        var navigator = { userAgent: 'Chrome/140.0.0.0', userAgentData: {
            brands: nativeResult.brands, mobile: nativeResult.mobile, platform: nativeResult.platform,
            getHighEntropyValues: function() { return Promise.resolve(nativeResult); }
        } };
        """)
        try evaluateStubScript()

        context.evaluateScript("""
        var hintsResult;
        navigator.userAgentData.getHighEntropyValues(['fullVersionList']).then(function(value) { hintsResult = value; });
        """)

        try assertTrue("hintsResult.fullVersionList === undefined")
        try assertTrue("hintsResult.brands.some(function(item) { return item.brand === 'DuckDuckGo'; })")
    }

    func testWhenNativeClientHintsExist_ThenTheirValuesAndReceiverArePreserved() throws {
        context.evaluateScript("""
        var nativeUAData = {
            brands: [{ brand: 'AppleWebKit', version: '605' }],
            mobile: false,
            platform: 'native platform',
            getHighEntropyValues: function(hints) {
                if (this !== nativeUAData) { throw new Error('Wrong receiver'); }
                return Promise.resolve({ architecture: 'native architecture', fullVersionList: [{ brand: 'AppleWebKit', version: '605.1.15' }] });
            }
        };
        var navigator = { userAgent: 'Chrome/140.0.0.0', userAgentData: nativeUAData };
        """)

        try evaluateStubScript()

        try assertTrue("navigator.userAgentData.brands.length === 2")
        try assertTrue("navigator.userAgentData.brands[0].brand === 'AppleWebKit'")
        try assertTrue("navigator.userAgentData.platform === 'native platform'")
        context.evaluateScript("""
        var hintsResult;
        navigator.userAgentData.getHighEntropyValues(['fullVersionList', 'architecture']).then(function(value) { hintsResult = value; });
        """)
        try assertTrue("hintsResult.architecture === 'native architecture'")
        try assertTrue("hintsResult.fullVersionList[0].version === '605.1.15'")
        try assertTrue("hintsResult.fullVersionList[1].brand === 'DuckDuckGo'")
        try assertTrue("nativeUAData.brands.length === 1")
    }

    func testWhenNativeClientHintsReject_ThenTheErrorIsPreserved() throws {
        context.evaluateScript("""
        var expectedError = new Error('Native failure');
        var navigator = { userAgentData: {
            brands: [], mobile: false, platform: 'macOS',
            getHighEntropyValues: function() { return Promise.reject(expectedError); }
        } };
        """)

        try evaluateStubScript()

        context.evaluateScript("""
        var hintsError;
        navigator.userAgentData.getHighEntropyValues([]).catch(function(error) { hintsError = error; });
        """)
        try assertTrue("hintsError === expectedError")
    }

    func testWhenBrandingRunsTwice_ThenTheBrandAndObjectAreNotDuplicated() throws {
        context.evaluateScript("var navigator = { userAgent: 'Chrome/140.0.0.0' };")
        try evaluateStubScript()
        context.evaluateScript("var firstUAData = navigator.userAgentData;")

        try evaluateStubScript()

        try assertTrue("navigator.userAgentData === firstUAData")
        try assertTrue("navigator.userAgentData.brands.length === 1")
    }

    func testWhenNativeClientHintsAlreadyIdentifyDuckDuckGo_ThenTheyAreKept() throws {
        context.evaluateScript("""
        var nativeUAData = { brands: [{ brand: 'DuckDuckGo', version: '140' }] };
        var navigator = { userAgentData: nativeUAData };
        """)

        try evaluateStubScript()

        try assertTrue("navigator.userAgentData === nativeUAData")
    }

    // MARK: - Extension Fixes

    func testWhenTheExtensionIsBitwarden_ThenItsURLsReportChromesProtocol() throws {
        try installFakeURL()
        try declareManifest("{ homepage_url: 'https://bitwarden.com' }")
        try evaluateStubScript()

        try assertTrue("new URL('webkit-extension://abc/overlay/menu.html').protocol === 'chrome-extension:'")
        try assertTrue("new URL('webkit-extension://abc/overlay/menu.html').href === 'webkit-extension://abc/overlay/menu.html'")
        try assertTrue("new URL('https://example.com/').protocol === 'https:'")
    }

    func testWhenBitwardenSetsChromesProtocol_ThenTheURLKeepsTheRealScheme() throws {
        try installFakeURL()
        try declareManifest("{ homepage_url: 'https://bitwarden.com' }")
        try evaluateStubScript()

        try assertTrue("""
        (function() {
            var url = new URL('webkit-extension://abc/');
            url.protocol = url.protocol;
            return url.scheme === 'webkit-extension:';
        })()
        """)
    }

    func testWhenTheExtensionIsAnotherOne_ThenItsURLsAreLeftAlone() throws {
        try installFakeURL()
        try declareManifest("{ homepage_url: 'https://example.com' }")
        try evaluateStubScript()

        try assertTrue("new URL('webkit-extension://abc/').protocol === 'webkit-extension:'")
    }

    // MARK: - RoboForm Navigation Transitions

    func testWhenRoboFormGetsACommittedNavigation_ThenItReportsALinkTransitionUnlessWebKitGaveOne() throws {
        try installFakeOnCommitted()
        try declareManifest(Self.roboFormManifest)
        try evaluateStubScript()
        try addRecordingCommitListener()

        fireCommits("{ tabId: 1, frameId: 0, url: 'https://example.com/' }",
                    "{ tabId: 1, frameId: 0, url: 'https://example.com/', transitionType: 'typed', transitionQualifiers: ['from_address_bar'] }")

        try assertTrue("committed[0].transitionType === 'link' && committed[0].transitionQualifiers.length === 0")
        try assertTrue("committed[0].url === 'https://example.com/'")
        try assertTrue("committed[1].transitionType === 'typed' && committed[1].transitionQualifiers[0] === 'from_address_bar'")
        try assertTrue("chrome.webNavigation.onCommitted.hasListener(recordCommit) === true")
        try assertTrue("commitFilters[0].url[0].hostEquals === 'example.com'")
    }

    func testWhenRoboFormRemovesItsCommitListener_ThenItNoLongerHearsNavigations() throws {
        try installFakeOnCommitted()
        try declareManifest(Self.roboFormManifest)
        try evaluateStubScript()
        try addRecordingCommitListener()

        context.evaluateScript("chrome.webNavigation.onCommitted.removeListener(recordCommit);")

        try assertTrue("chrome.webNavigation.onCommitted.hasListener(recordCommit) === false")
        try assertTrue("commitListeners.length === 0")
    }

    func testWhenTheExtensionIsNotRoboForm_ThenCommittedNavigationsAreLeftAlone() throws {
        try installFakeOnCommitted()
        try declareManifest("{ homepage_url: 'https://example.com' }")
        try evaluateStubScript()
        try addRecordingCommitListener()

        fireCommits("{ tabId: 1, frameId: 0, url: 'https://example.com/' }")

        try assertTrue("committed[0].transitionType === undefined")
        try assertTrue("commitListeners[0] === recordCommit")
    }

    // MARK: - Proton Pass Feature Flags

    func testWhenProtonPassRequestsFeatureFlags_ThenTheRequestCarriesItsChromeIdentifier() throws {
        try installFakeFeatureFlagsNetwork()
        try declareManifest(Self.protonPassManifest(key: Self.protonPassPublicKey))
        try evaluateStubScript()

        // Proton passes a `URL` with the query already appended.
        context.evaluateScript("""
        var init = { method: 'get', headers: { accept: 'application/vnd.protonmail.v1+json' } };
        var result;
        fetch(new URL('\(Self.featureFlagsURL)?browserFamily=chrome&webExtensionId=\(Self.webKitIdentifier)'), init)
            .then(function(value) { result = value; });
        """)
        try assertNoExceptions()

        try assertTrue("fetchCalls.length === 1")
        try assertTrue("""
        String(fetchCalls[0].input) === '\(Self.featureFlagsURL)?browserFamily=chrome&webExtensionId=\(Self.protonPassIdentifier)'
        """)
        try assertTrue("fetchCalls[0].init === init")
        try assertTrue("fetchCalls[0].init.method === 'get'")
        try assertTrue("fetchCalls[0].init.headers.accept === 'application/vnd.protonmail.v1+json'")
        try assertTrue("result === fakeResponse")
    }

    func testWhenFeatureFlagsAreRequestedWithAString_ThenTheRequestCarriesTheChromeIdentifier() throws {
        try installFakeFeatureFlagsNetwork()
        try declareManifest(Self.protonPassManifest(key: Self.protonPassPublicKey))
        try evaluateStubScript()

        context.evaluateScript("fetch('\(Self.featureFlagsURL)?webExtensionId=\(Self.webKitIdentifier)&browserFamily=chrome');")
        try assertNoExceptions()

        try assertTrue("""
        String(fetchCalls[0].input) === '\(Self.featureFlagsURL)?webExtensionId=\(Self.protonPassIdentifier)&browserFamily=chrome'
        """)
    }

    func testWhenFeatureFlagsAreRequestedWithARequest_ThenTheRequestCarriesTheChromeIdentifier() throws {
        try installFakeFeatureFlagsNetwork()
        try declareManifest(Self.protonPassManifest(key: Self.protonPassPublicKey))
        try evaluateStubScript()

        context.evaluateScript("""
        fetch(new Request('\(Self.featureFlagsURL)?browserFamily=chrome&webExtensionId=\(Self.webKitIdentifier)',
                          { method: 'GET', headers: { 'x-pm-appversion': 'web-pass@1.0' } }));
        """)
        try assertNoExceptions()

        try assertTrue("fetchCalls[0].input instanceof Request")
        try assertTrue("""
        fetchCalls[0].input.url === '\(Self.featureFlagsURL)?browserFamily=chrome&webExtensionId=\(Self.protonPassIdentifier)'
        """)
        try assertTrue("fetchCalls[0].input.method === 'GET'")
        try assertTrue("fetchCalls[0].input.headers['x-pm-appversion'] === 'web-pass@1.0'")
    }

    func testWhenTheManifestKeyIsAnotherExtensions_ThenTheRequestCarriesTheIdentifierOfThatKey() throws {
        try installFakeFeatureFlagsNetwork()
        try declareManifest(Self.protonPassManifest(key: Self.bitwardenPublicKey))
        try evaluateStubScript()

        context.evaluateScript("fetch('\(Self.featureFlagsURL)?webExtensionId=\(Self.webKitIdentifier)');")
        try assertNoExceptions()

        try assertTrue("String(fetchCalls[0].input) === '\(Self.featureFlagsURL)?webExtensionId=\(Self.bitwardenIdentifier)'")
    }

    func testWhenProtonPassRequestsAnotherPath_ThenTheRequestIsLeftAlone() throws {
        try installFakeFeatureFlagsNetwork()
        try declareManifest(Self.protonPassManifest(key: Self.protonPassPublicKey))
        try evaluateStubScript()

        context.evaluateScript("""
        var input = new URL('https://pass.proton.me/api/core/v4/events/latest?webExtensionId=\(Self.webKitIdentifier)');
        var init = { method: 'get' };
        var returned = fetch(input, init);
        """)
        try assertNoExceptions()

        try assertTrue("fetchCalls.length === 1")
        try assertTrue("fetchCalls[0].input === input")
        try assertTrue("fetchCalls[0].init === init")
        try assertTrue("returned === fakeFetchReturnValue")
    }

    func testWhenTheFeatureFlagsRequestNamesAnotherExtension_ThenTheRequestIsLeftAlone() throws {
        try installFakeFeatureFlagsNetwork()
        try declareManifest(Self.protonPassManifest(key: Self.protonPassPublicKey))
        try evaluateStubScript()

        context.evaluateScript("""
        var input = '\(Self.featureFlagsURL)?browserFamily=chrome&webExtensionId=someone-else';
        var returned = fetch(input);
        """)
        try assertNoExceptions()

        try assertTrue("fetchCalls[0].input === input")
        try assertTrue("returned === fakeFetchReturnValue")
    }

    func testWhenTheExtensionIsNotProtonPass_ThenFetchIsLeftAlone() throws {
        try installFakeFeatureFlagsNetwork()
        try declareManifest("{ key: '\(Self.protonPassPublicKey)' }")
        try evaluateStubScript()

        try assertTrue("fetch === fakeFetch")
    }

    func testWhenProtonPassHasNoManifestKey_ThenTheFeatureFlagsRequestIsLeftAlone() throws {
        try installFakeFeatureFlagsNetwork()
        try declareManifest(Self.protonPassManifest(key: nil))
        try evaluateStubScript()

        context.evaluateScript("""
        var input = '\(Self.featureFlagsURL)?browserFamily=chrome&webExtensionId=\(Self.webKitIdentifier)';
        fetch(input);
        """)
        try assertNoExceptions()

        try assertTrue("fetchCalls.length === 1")
        try assertTrue("fetchCalls[0].input === input")
    }

    // MARK: - DuckDuckGo Extensions

    func testWhenManifestIsADuckDuckGoExtension_ThenScriptDoesNothing() throws {
        context.evaluateScript("""
        var navigator = {};
        chrome.runtime.getManifest = function() {
            return { browser_specific_settings: { duckduckgo: { id: "com.duckduckgo.web-extension.embedded" } } };
        };
        """)
        try assertNoExceptions()

        try evaluateStubScript()

        try assertTrue("chrome.notifications === undefined")
        try assertTrue("globalThis['\(WebExtensionAPIStubScript.retentionPropertyName)'] === undefined")
        try assertTrue("navigator.userAgentData === undefined")
    }

    func testWhenManifestIsThirdParty_ThenScriptInstallsStubs() throws {
        context.evaluateScript("""
        chrome.runtime.getManifest = function() { return { name: "Third party" }; };
        """)
        try assertNoExceptions()

        try evaluateStubScript()

        try assertTrue("chrome.notifications !== undefined")
    }

    // MARK: - Explicit Resource Management Symbols

    func testWhenScriptRuns_ThenDisposeSymbolsAreDefined() throws {
        try evaluateStubScript()

        try assertTrue("typeof Symbol.dispose === 'symbol'")
        try assertTrue("typeof Symbol.asyncDispose === 'symbol'")
        try assertTrue("Symbol.dispose !== Symbol.asyncDispose")
    }

    func testWhenCodeUsesTypeScriptDisposeHelperPattern_ThenResourceIsDisposed() throws {
        try evaluateStubScript()

        // Mirrors what TypeScript's `__addDisposableResource` / `__disposeResources` do for `using`.
        try assertTrue("""
        (function() {
            var disposed = false;
            var resource = {};
            resource[Symbol.dispose] = function() { disposed = true; };
            if (!Symbol.dispose) { throw new TypeError("Symbol.dispose is not defined."); }
            var dispose = resource[Symbol.dispose];
            if (typeof dispose !== "function") { throw new TypeError("Object not disposable."); }
            dispose.call(resource);
            return disposed;
        })()
        """)
    }

    func testWhenDisposeSymbolAlreadyExists_ThenScriptKeepsIt() throws {
        context.evaluateScript("""
        var existingDispose = typeof Symbol.dispose === "symbol" ? Symbol.dispose : Symbol("existing");
        if (typeof Symbol.dispose !== "symbol") {
            Object.defineProperty(Symbol, "dispose", { value: existingDispose, configurable: true });
        }
        """)
        try assertNoExceptions()

        try evaluateStubScript()

        try assertTrue("Symbol.dispose === existingDispose")
    }

    // MARK: - Embedded Frames

    func testWhenAFrameInAWebsiteOpensThePopup_ThenTheCallIsRelayedToTheBackgroundPage() throws {
        try installFakeRelaySender(reply: "{}")
        try evaluateStubScript()

        context.evaluateScript("""
        var openPopupOutcome = 'pending';
        chrome.action.openPopup().then(function(value) { openPopupOutcome = value; }, function(error) { openPopupOutcome = error.message; });
        """)
        try assertNoExceptions()

        try assertTrue("openPopupOutcome === undefined")
        try assertTrue("JSON.stringify(sentMessages) === '[{\"__ddgActionOpenPopup\":{}}]'")
        try assertTrue("nativeOpenPopupCalls === 0")
        try assertTrue("consoleMessages.some(function(m) { return m.indexOf('relayed: [action.openPopup]') !== -1; })")
    }

    func testWhenAFrameInAWebsitePassesOptions_ThenTheyAreRelayedAndTheCallbackSeesNoError() throws {
        try installFakeRelaySender(reply: "{}")
        try evaluateStubScript()

        context.evaluateScript("""
        var callbackError = 'pending';
        chrome.action.openPopup({ windowId: 8 }, function() {
            callbackError = chrome.runtime.lastError ? chrome.runtime.lastError.message : null;
        });
        """)
        try assertNoExceptions()

        try assertTrue("callbackError === null")
        try assertTrue("JSON.stringify(sentMessages) === '[{\"__ddgActionOpenPopup\":{\"windowId\":8}}]'")
    }

    func testWhenTheBackgroundPageCannotOpenThePopup_ThenThePromiseRejectsAndTheCallbackSeesLastError() throws {
        try installFakeRelaySender(reply: "{ error: 'Invalid call to action.openPopup(). The options value is invalid.' }")
        try evaluateStubScript()

        context.evaluateScript("""
        var openPopupOutcome = 'pending';
        chrome.action.openPopup().then(function() { openPopupOutcome = 'resolved'; }, function(error) { openPopupOutcome = error.message; });
        var callbackError = 'pending';
        chrome.action.openPopup(function() {
            callbackError = chrome.runtime.lastError ? chrome.runtime.lastError.message : null;
        });
        """)
        try assertNoExceptions()

        try assertTrue("openPopupOutcome === 'Invalid call to action.openPopup(). The options value is invalid.'")
        try assertTrue("callbackError === openPopupOutcome")
        try assertTrue("chrome.runtime.lastError === undefined")
    }

    func testWhenNoBackgroundPageAnswers_ThenThePromiseRejects() throws {
        try installFakeRelaySender(reply: "undefined")
        try evaluateStubScript()

        context.evaluateScript("""
        var openPopupOutcome = 'pending';
        chrome.action.openPopup().then(function() { openPopupOutcome = 'resolved'; }, function(error) { openPopupOutcome = error.message; });
        """)
        try assertNoExceptions()

        try assertTrue("openPopupOutcome === \"The extension's background page did not open the popup\"")
    }

    func testWhenThePageIsTheTopFrame_ThenActionOpenPopupIsLeftAlone() throws {
        try installFakeRelaySender(reply: "{}")
        context.evaluateScript("""
        top = globalThis;
        var originalOpenPopup = chrome.action.openPopup;
        """)
        try evaluateStubScript()

        try assertTrue("chrome.action.openPopup === originalOpenPopup")
    }

    func testWhenTheFrameIsInsideAnExtensionPage_ThenActionOpenPopupIsLeftAlone() throws {
        try installFakeRelaySender(reply: "{}")
        context.evaluateScript("""
        top = { location: { protocol: "webkit-extension:" } };
        var originalOpenPopup = chrome.action.openPopup;
        """)
        try evaluateStubScript()

        try assertTrue("chrome.action.openPopup === originalOpenPopup")
    }

    func testWhenAFrameInAWebsiteHasAlarms_ThenBrowserHidesThemAndChromeKeepsThem() throws {
        try installNamespaceWithAlarms(top: "{}")

        try evaluateStubScript()

        try assertTrue("browser.alarms === undefined")
        try assertTrue("!('alarms' in browser)")
        try assertTrue("browser.runtime === chrome.runtime")
        try assertTrue("chrome.alarms === originalAlarms")
    }

    func testWhenThePageIsTheTopFrame_ThenBrowserAlarmsIsLeftAlone() throws {
        try installNamespaceWithAlarms(top: "globalThis")

        try evaluateStubScript()

        try assertTrue("browser === chrome")
        try assertTrue("browser.alarms === originalAlarms")
    }

    // MARK: - Background Page Relay

    func testWhenTheBackgroundPageGetsARelay_ThenWebKitsOpenPopupIsCalledWithTheOptions() throws {
        try installFakeBackgroundPage()
        try evaluateStubScript()

        context.evaluateScript("""
        var outcome = dispatch({ __ddgActionOpenPopup: { windowId: 8 } }, { id: 'extension' });
        """)
        try assertNoExceptions()

        try assertTrue("outcome.keepsChannelOpen === true")
        try assertTrue("JSON.stringify(openPopupCalls) === '[{\"windowId\":8}]'")
        try assertTrue("JSON.stringify(outcome.responses) === '[{}]'")
    }

    func testWhenWebKitRefusesTheOptions_ThenTheErrorIsAnsweredAndReported() throws {
        try installFakeReporting()
        try installFakeBackgroundPage(openPopupError: "Invalid call to action.openPopup(). The 'options' value is invalid, because it is not an object.")
        try evaluateStubScript()

        context.evaluateScript("var outcome = dispatch({ __ddgActionOpenPopup: { tabId: 3 } }, { id: 'extension' });")
        try assertNoExceptions()

        let message = "Invalid call to action.openPopup(). The 'options' value is invalid, because it is not an object."
        try assertTrue("outcome.responses.length === 1 && outcome.responses[0].error === \"\(message)\"")
        try assertReports("[{\"kind\":\"error\",\"message\":\"\(message)\"}]")
    }

    func testWhenAnotherExtensionSendsARelay_ThenItIsIgnored() throws {
        try installFakeBackgroundPage()
        try evaluateStubScript()

        context.evaluateScript("var outcome = dispatch({ __ddgActionOpenPopup: {} }, { id: 'someone-else' });")
        try assertNoExceptions()

        try assertTrue("outcome.keepsChannelOpen === false")
        try assertTrue("openPopupCalls.length === 0")
        try assertTrue("outcome.responses.length === 0")
    }

    func testWhenTheExtensionListensForMessages_ThenItSeesItsOwnButNotTheRelays() throws {
        try installFakeBackgroundPage()
        try evaluateStubScript()

        context.evaluateScript("""
        var seenByExtension = [];
        function extensionListener(message) { seenByExtension.push(message); }
        chrome.runtime.onMessage.addListener(extensionListener);
        dispatch({ __ddgActionOpenPopup: {} }, { id: 'extension' });
        dispatch({ subject: 'hello' }, { id: 'extension' });
        """)
        try assertNoExceptions()

        try assertTrue("JSON.stringify(seenByExtension) === '[{\"subject\":\"hello\"}]'")
        try assertTrue("chrome.runtime.onMessage.hasListener(extensionListener) === true")

        context.evaluateScript("chrome.runtime.onMessage.removeListener(extensionListener);")
        try assertNoExceptions()

        try assertTrue("chrome.runtime.onMessage.hasListener(extensionListener) === false")
        // The relay and the keep-alive receiver.
        try assertTrue("registered.length === 2")
    }

    func testWhenAnotherExtensionPageGetsARelay_ThenItsListenersDontSeeItAndNothingAnswers() throws {
        try installFakeBackgroundPage()
        context.evaluateScript("location.pathname = '/popup.html';")
        try evaluateStubScript()

        context.evaluateScript("""
        var seenByExtension = [];
        chrome.runtime.onMessage.addListener(function(message, sender, sendResponse) {
            seenByExtension.push(message);
            sendResponse({ answeredBy: 'popup' });
        });
        var outcome = dispatch({ __ddgActionOpenPopup: {} }, { id: 'extension' });
        """)
        try assertNoExceptions()

        try assertTrue("seenByExtension.length === 0")
        try assertTrue("outcome.responses.length === 0")
        try assertTrue("outcome.keepsChannelOpen === false")
        try assertTrue("openPopupCalls.length === 0")
    }

    func testWhenTheExtensionHasNoAction_ThenTheBackgroundPageStillReceivesKeepAlivesButNoRelays() throws {
        try installFakeBackgroundPage()
        context.evaluateScript("delete chrome.action;")
        try evaluateStubScript()

        context.evaluateScript("""
        var seenByExtension = [];
        chrome.runtime.onMessage.addListener(function(message) { seenByExtension.push(message); });
        var relayOutcome = dispatch({ __ddgActionOpenPopup: {} }, { id: 'extension' });
        """)
        try assertNoExceptions()

        // The keep-alive receiver and the extension's listener.
        try assertTrue("registered.length === 2")
        try assertTrue("seenByExtension.length === 0 && relayOutcome.keepsChannelOpen === false")
        try assertTrue("openPopupCalls.length === 0")
    }

    // MARK: - Extension Page Port Keep-Alive

    func testWhenAPageHoldsAPortToItsExtension_ThenItMessagesTheBackgroundPageEvery15Seconds() throws {
        try installFakeExtensionPagePorts()
        try evaluateStubScript()

        context.evaluateScript("""
        var first = chrome.runtime.connect();
        var second = chrome.runtime.connect({ name: 'vault' });
        var third = chrome.runtime.connect('extension', { name: 'session' });
        """)
        try assertNoExceptions()

        try assertTrue("first === connectedPorts[0] && second === connectedPorts[1] && third === connectedPorts[2]")
        try assertTrue("JSON.stringify(connectCalls[2]) === '[\"extension\",{\"name\":\"session\"}]'")
        XCTAssertEqual(scheduledIntervals.count, 1)
        XCTAssertEqual(scheduledIntervals.first?.delay, 15000)
        try assertTrue("sentMessages.length === 0")

        firePolls()
        firePolls()
        try assertNoExceptions()

        let key = WebExtensionAPIStubScript.backgroundKeepAliveMessageKey
        try assertTrue("JSON.stringify(sentMessages) === '[{\"\(key)\":true},{\"\(key)\":true}]'")
    }

    func testWhenEveryPortToItsExtensionCloses_ThenThePageStopsTheKeepAlive() throws {
        try installFakeExtensionPagePorts()
        try evaluateStubScript()

        context.evaluateScript("""
        var closedByBackground = chrome.runtime.connect();
        var closedByPage = chrome.runtime.connect();
        closedByBackground.fireDisconnect();
        """)
        try assertNoExceptions()
        try assertTrue("clearedIntervals.length === 0")

        context.evaluateScript("""
        closedByPage.disconnect();
        closedByPage.fireDisconnect();
        closedByBackground.fireDisconnect();
        """)
        try assertNoExceptions()
        try assertTrue("closedByPage.disconnected === true")
        try assertTrue("clearedIntervals.length === 1")

        context.evaluateScript("chrome.runtime.connect();")
        try assertNoExceptions()
        XCTAssertEqual(scheduledIntervals.count, 2)
    }

    func testWhenAPageConnectsToAnotherExtension_ThenItSendsNoKeepAlive() throws {
        try installFakeExtensionPagePorts()
        try evaluateStubScript()

        context.evaluateScript("var port = chrome.runtime.connect('another-extension', { name: 'bridge' });")
        try assertNoExceptions()

        try assertTrue("port === connectedPorts[0]")
        XCTAssertTrue(scheduledIntervals.isEmpty)
    }

    func testWhenTheBackgroundPageConnects_ThenItSendsNoKeepAlive() throws {
        try installFakeExtensionPagePorts()
        context.evaluateScript("""
        location.pathname = '/background.html';
        var originalConnect = chrome.runtime.connect;
        """)
        try evaluateStubScript()

        try assertTrue("chrome.runtime.connect === originalConnect")
        context.evaluateScript("chrome.runtime.connect();")
        try assertNoExceptions()
        XCTAssertTrue(scheduledIntervals.isEmpty)
    }

    func testWhenTheBackgroundPageGetsAKeepAlive_ThenItHasAReceiverAndTheExtensionDoesNotSeeIt() throws {
        try installFakeBackgroundPage()
        try evaluateStubScript()
        let key = WebExtensionAPIStubScript.backgroundKeepAliveMessageKey

        // The relay and the keep-alive receiver.
        try assertTrue("registered.length === 2")
        context.evaluateScript("""
        var seenByExtension = [];
        chrome.runtime.onMessage.addListener(function(message) { seenByExtension.push(message); });
        var outcome = dispatch({ \(key): true }, { id: 'extension' });
        dispatch({ subject: 'hello' }, { id: 'extension' });
        """)
        try assertNoExceptions()

        try assertTrue("JSON.stringify(seenByExtension) === '[{\"subject\":\"hello\"}]'")
        try assertTrue("outcome.responses.length === 0 && outcome.keepsChannelOpen === false")
    }

    func testWhenAnotherExtensionPageGetsAKeepAlive_ThenItsListenersDontSeeIt() throws {
        try installFakeExtensionPagePorts()
        try evaluateStubScript()
        let key = WebExtensionAPIStubScript.backgroundKeepAliveMessageKey

        context.evaluateScript("""
        var seenByExtension = [];
        chrome.runtime.onMessage.addListener(function(message) { seenByExtension.push(message); });
        dispatch({ \(key): true }, { id: 'extension' });
        """)
        try assertNoExceptions()

        try assertTrue("seenByExtension.length === 0 && registered.length === 1")
    }

    // MARK: - Native Port Keep-Alive

    func testWhenTheAppAsksTheBackgroundPage_ThenItReplacesItsKeepAlivePort() throws {
        try installFakeBackgroundPage()
        try installFakeNativePorts()
        try evaluateStubScript()

        context.evaluateScript("""
        var firstRenewal = __ddgKeepBackgroundAlive();
        var secondRenewal = __ddgKeepBackgroundAlive();
        """)
        try assertNoExceptions()

        try assertTrue("firstRenewal === true && secondRenewal === true")
        let host = WebExtensionAPIStubScript.keepAliveApplicationIdentifier
        try assertTrue("JSON.stringify(connectedHosts) === '[\"\(host)\",\"\(host)\"]'")
        try assertTrue("openedPorts[0].disconnected && !openedPorts[1].disconnected")
    }

    func testWhenAPortToTheBackgroundPageCloses_ThenItReplacesItsKeepAlivePort() throws {
        try installFakeBackgroundPage()
        try installFakeNativePorts()
        try evaluateStubScript()

        context.evaluateScript("""
        __ddgKeepBackgroundAlive();
        var popupPort = connectIncomingPort();
        popupPort.fireDisconnect();
        """)
        try assertNoExceptions()

        try assertTrue("openedPorts.length === 2 && openedPorts[0].disconnected && !openedPorts[1].disconnected")
    }

    func testWhenTheKeepAliveIsReleased_ThenClosingPortsNoLongerRenewsIt() throws {
        try installFakeBackgroundPage()
        try installFakeNativePorts()
        try evaluateStubScript()

        context.evaluateScript("""
        __ddgKeepBackgroundAlive();
        var popupPort = connectIncomingPort();
        var released = __ddgKeepBackgroundAlive(false);
        popupPort.fireDisconnect();
        """)
        try assertNoExceptions()

        try assertTrue("released === true && openedPorts.length === 1 && openedPorts[0].disconnected")
    }

    func testWhenTheKeepAliveWasNeverAskedFor_ThenClosingPortsOpensNone() throws {
        try installFakeBackgroundPage()
        try installFakeNativePorts()
        try evaluateStubScript()

        context.evaluateScript("connectIncomingPort().fireDisconnect();")
        try assertNoExceptions()

        try assertTrue("openedPorts.length === 0 && connectListeners.length === 0")
    }

    func testWhenOpeningTheKeepAlivePortThrows_ThenItReportsFailure() throws {
        try installFakeBackgroundPage()
        try installFakeNativePorts()
        try evaluateStubScript()

        context.evaluateScript("""
        chrome.runtime.connectNative = function() { throw new Error("Native messaging is unavailable"); };
        var renewed = __ddgKeepBackgroundAlive();
        """)
        try assertNoExceptions()

        try assertTrue("renewed === false")
    }

    func testWhenAnotherExtensionPageLoads_ThenItHasNoKeepAlive() throws {
        try installFakeNativePorts()
        context.evaluateScript("""
        var location = { protocol: "webkit-extension:", pathname: "/popup.html" };
        chrome.runtime.getManifest = function() { return { background: { page: "background.html" } }; };
        """)
        try evaluateStubScript()

        try assertTrue("typeof __ddgKeepBackgroundAlive === 'undefined'")
    }

    func testWhenTheExtensionCannotUseNativeMessaging_ThenTheBackgroundPageHasNoKeepAlive() throws {
        try installFakeBackgroundPage()
        try evaluateStubScript()

        try assertTrue("typeof __ddgKeepBackgroundAlive === 'undefined'")
    }

    // MARK: - Missing Namespaces

    func testWhenNamespaceIsMissing_ThenItsEventsExposeListenerAPI() throws {
        try evaluateStubScript()

        try assertTrue("typeof chrome.notifications.onClicked.addListener === 'function'")
        try assertTrue("typeof chrome.notifications.onClicked.removeListener === 'function'")
        try assertTrue("chrome.notifications.onClicked.hasListener() === false")
        try assertTrue("chrome.notifications.onClicked.hasListeners() === false")
    }

    func testWhenNamespaceIsMissing_ThenItsMethodsAndNestedPropertyChainsResolveToFunctions() throws {
        try evaluateStubScript()

        try assertTrue("typeof chrome.notifications.create === 'function'")
        try assertTrue("typeof chrome.downloads.download === 'function'")
        try assertTrue("typeof chrome.management.getSelf === 'function'")
        try assertTrue("typeof chrome.sidePanel.options.nested.get === 'function'")
        try assertTrue("typeof chrome.browsingData.removeCache === 'function'")
    }

    func testWhenNamespaceIsMissing_ThenItIsAnObjectWhoseMembersAreCallable() throws {
        try evaluateStubScript()

        try assertTrue("typeof chrome.notifications === 'object'")
        try assertTrue("typeof chrome.notifications.create === 'function'")
        context.evaluateScript("var namespaceCallThrew = false; try { chrome.notifications(); } catch (error) { namespaceCallThrew = true; }")
        try assertTrue("namespaceCallThrew")
    }

    func testWhenStubIsCalled_ThenItReturnsAPromise() throws {
        try evaluateStubScript()

        try assertTrue("typeof chrome.downloads.download({}) === 'object'")
        try assertTrue("typeof chrome.downloads.download({}).then === 'function'")
    }

    func testWhenStubIsCalledWithTrailingCallback_ThenTheCallbackIsInvokedWithUndefined() throws {
        try evaluateStubScript()

        context.evaluateScript("""
        var callbackArguments = null;
        chrome.topSites.get(function(sites) { callbackArguments = [sites]; });
        """)
        try assertNoExceptions()

        // The callback is invoked on a microtask, which drains once the evaluation above returns.
        try assertTrue("callbackArguments !== null && callbackArguments.length === 1 && callbackArguments[0] === undefined")
    }

    func testWhenStubCallbackThrows_ThenTheErrorIsThrownAgainFromATimer() throws {
        let scheduleTimer: @convention(block) (JSValue, Double) -> Int = { [weak self] callback, delay in
            self?.scheduledTimers.append(ScheduledTimer(callback: callback, delay: delay))
            return self?.scheduledTimers.count ?? 0
        }
        context.setObject(scheduleTimer, forKeyedSubscript: "setTimeout" as NSString)
        try evaluateStubScript()

        context.evaluateScript("chrome.topSites.get(function(sites) { sites.forEach(function() {}); });")
        try assertNoExceptions()

        XCTAssertEqual(scheduledTimers.count, 1)
        scheduledTimers.first?.callback.call(withArguments: [])
        XCTAssertEqual(exceptions.count, 1)
        exceptions = []
    }

    func testWhenStubIsInspected_ThenItDoesNotLookLikeAThenable() throws {
        try evaluateStubScript()

        try assertTrue("chrome.notifications.then === undefined")
        try assertTrue("chrome.downloads.state.then === undefined")
    }

    // MARK: - Downloads

    #if os(macOS)
    func testWhenDownloadOptionsAreReused_ThenEachRequestUsesItsOriginalURLAndFilename() throws {
        try evaluateStubScript()

        context.evaluateScript("""
        var requests = [];
        var webkit = { messageHandlers: { "\(WebExtensionAPIStubScript.downloadMessageHandlerName)": {
            postMessage: function(request) {
                requests.push(request);
                return Promise.resolve({ id: requests.length, filename: request.filename });
            }
        } } };
        var setTimeout = function() {};
        var name = 'first';
        var urlReads = 0, filenameReads = 0;
        var options = {
            get url() { urlReads++; return 'data:,' + name; },
            get filename() { filenameReads++; return name + '.txt'; }
        };
        var ids;
        var first = chrome.downloads.download(options);
        name = 'second';
        var second = chrome.downloads.download(options);
        options.saveAs = true;
        Promise.all([first, second]).then(function(result) { ids = result; });
        """)
        try assertNoExceptions()

        try assertTrue("JSON.stringify(ids) === '[1,2]'")
        try assertTrue("urlReads === 2 && filenameReads === 2")
        try assertTrue("requests[0].url === 'data:,first' && requests[0].filename === 'first.txt'")
        try assertTrue("requests[1].url === 'data:,second' && requests[1].filename === 'second.txt'")
    }

    func testWhenDownloadOptionsAreInvalidAtCallTime_ThenThePromiseAndCallbackReceiveTheError() throws {
        try evaluateStubScript()

        context.evaluateScript("""
        var promiseError, callbackError, unsupportedError;
        var getterError = new Error('Cannot read URL');
        var options = { get url() { throw getterError; }, filename: 'file.txt' };
        chrome.downloads.download(options, function(id) {
            if (id === undefined) { callbackError = chrome.runtime.lastError.message; }
        }).catch(function(error) { promiseError = error; });

        var unsupported = { url: 'data:,text', filename: 'file.txt', saveAs: true };
        chrome.downloads.download(unsupported).catch(function(error) { unsupportedError = error.message; });
        delete unsupported.saveAs;
        """)
        try assertNoExceptions()

        try assertTrue("promiseError === getterError && callbackError === getterError.message")
        try assertTrue("chrome.runtime.lastError === undefined")
        try assertTrue("unsupportedError === 'Unsupported download options'")
    }
    #endif

    // MARK: - Idle

    func testWhenIdleIsQueried_ThenTheReplyIsHandedToThePromiseAndTheCallback() throws {
        try installFakeIdleHandler(reply: "locked")
        try evaluateStubScript()

        context.evaluateScript("""
        var promiseState = 'pending';
        var callbackState = 'pending';
        chrome.idle.queryState(120, function(state) { callbackState = state; }).then(function(state) { promiseState = state; });
        """)
        try assertNoExceptions()

        try assertTrue("promiseState === 'locked' && callbackState === 'locked'")
        try assertTrue("idleRequests.length === 1 && idleRequests[0].detectionInterval === 120")
    }

    func testWhenIdleIsQueriedWithoutACallback_ThenTheStatesAreResolvedAsGiven() throws {
        try installFakeIdleHandler(reply: "idle")
        try evaluateStubScript()

        context.evaluateScript("var promiseState = 'pending'; chrome.idle.queryState(60).then(function(state) { promiseState = state; });")
        try assertNoExceptions()

        try assertTrue("promiseState === 'idle'")
    }

    func testWhenTheIdleHandlerFails_ThenQueryStateAnswersActive() throws {
        try installFakeIdleHandler(reply: "idle", fails: true)
        try evaluateStubScript()

        context.evaluateScript("var promiseState = 'pending'; chrome.idle.queryState(60).then(function(state) { promiseState = state; });")
        try assertNoExceptions()

        try assertTrue("promiseState === 'active'")
    }

    func testWhenTheIdleHandlerAnswersAnUnknownState_ThenQueryStateAnswersActive() throws {
        try installFakeIdleHandler(reply: "asleep")
        try evaluateStubScript()

        context.evaluateScript("var promiseState = 'pending'; chrome.idle.queryState(60).then(function(state) { promiseState = state; });")
        try assertNoExceptions()

        try assertTrue("promiseState === 'active'")
    }

    func testWhenThereIsNoIdleHandler_ThenQueryStateAnswersActiveWithBothStyles() throws {
        try evaluateStubScript()

        context.evaluateScript("""
        var promiseState = 'pending';
        var callbackState = 'pending';
        chrome.idle.queryState(60, function(state) { callbackState = state; }).then(function(state) { promiseState = state; });
        """)
        try assertNoExceptions()

        try assertTrue("promiseState === 'active' && callbackState === 'active'")
    }

    func testWhenTheDetectionIntervalIsBelowChromesMinimum_ThenItIsClampedTo15() throws {
        try installFakeIdleHandler(reply: "active")
        try evaluateStubScript()

        context.evaluateScript("""
        chrome.idle.queryState(1);
        chrome.idle.queryState(0);
        chrome.idle.queryState(90.7);
        chrome.idle.queryState('soon');
        """)
        try assertNoExceptions()

        try assertTrue("JSON.stringify(idleRequests.map(function(r) { return r.detectionInterval; })) === '[15,15,90,60]'")
    }

    func testWhenTheDetectionIntervalIsSet_ThenPollingUsesItClampedAndTheDefaultIs60() throws {
        try installFakeIdleHandler(reply: "active")
        try installFakeIntervals()
        try evaluateStubScript()

        context.evaluateScript("chrome.idle.onStateChanged.addListener(function() {});")
        firePolls()
        try assertTrue("idleRequests[0].detectionInterval === 60")

        context.evaluateScript("chrome.idle.setDetectionInterval(5);")
        firePolls()
        try assertTrue("idleRequests[1].detectionInterval === 15")

        context.evaluateScript("chrome.idle.setDetectionInterval(300);")
        firePolls()
        try assertTrue("idleRequests[2].detectionInterval === 300")
    }

    func testWhenTheStateChanges_ThenListenersAreFiredOnlyOnTheChange() throws {
        try installFakeIdleHandler(reply: "active")
        try installFakeIntervals()
        try evaluateStubScript()
        context.evaluateScript("var heard = []; chrome.idle.onStateChanged.addListener(function(state) { heard.push(state); });")
        try assertNoExceptions()

        firePolls()
        try assertTrue("heard.length === 0")

        context.evaluateScript("idleReply = 'idle';")
        firePolls()
        firePolls()
        try assertTrue("JSON.stringify(heard) === '[\"idle\"]'")

        context.evaluateScript("idleReply = 'locked';")
        firePolls()
        context.evaluateScript("idleReply = 'active';")
        firePolls()
        try assertTrue("JSON.stringify(heard) === '[\"idle\",\"locked\",\"active\"]'")
    }

    func testWhenSeveralListenersAreAdded_ThenASingleTimerPollsEvery15Seconds() throws {
        try installFakeIdleHandler(reply: "active")
        try installFakeIntervals()
        try evaluateStubScript()

        context.evaluateScript("""
        function first() {}
        function second() {}
        chrome.idle.onStateChanged.addListener(first);
        chrome.idle.onStateChanged.addListener(first);
        chrome.idle.onStateChanged.addListener(second);
        """)
        try assertNoExceptions()

        XCTAssertEqual(scheduledIntervals.count, 1)
        XCTAssertEqual(scheduledIntervals.first?.delay, 15000)
        try assertTrue("chrome.idle.onStateChanged.hasListener(first) && chrome.idle.onStateChanged.hasListener(second)")
    }

    func testWhenTheLastListenerIsRemoved_ThenThePollingStops() throws {
        try installFakeIdleHandler(reply: "active")
        try installFakeIntervals()
        try evaluateStubScript()

        context.evaluateScript("""
        function first() {}
        function second() {}
        chrome.idle.onStateChanged.addListener(first);
        chrome.idle.onStateChanged.addListener(second);
        chrome.idle.onStateChanged.removeListener(first);
        """)
        try assertNoExceptions()
        try assertTrue("clearedIntervals.length === 0 && chrome.idle.onStateChanged.hasListeners()")

        context.evaluateScript("chrome.idle.onStateChanged.removeListener(second);")
        try assertNoExceptions()
        try assertTrue("clearedIntervals.length === 1 && !chrome.idle.onStateChanged.hasListeners()")
    }

    func testWhenAListenerThrows_ThenTheOthersStillHearTheChange() throws {
        try installFakeIdleHandler(reply: "idle")
        try installFakeIntervals()
        try evaluateStubScript()
        context.evaluateScript("""
        var heard = [];
        chrome.idle.onStateChanged.addListener(function() { throw new Error('boom'); });
        chrome.idle.onStateChanged.addListener(function(state) { heard.push(state); });
        """)

        firePolls()

        try assertNoExceptions()
        try assertTrue("JSON.stringify(heard) === '[\"idle\"]'")
    }

    func testWhenAutoLockDelayIsQueried_ThenItResolvesZero() throws {
        try evaluateStubScript()

        context.evaluateScript("var delay = 'pending'; chrome.idle.getAutoLockDelay().then(function(value) { delay = value; });")
        try assertNoExceptions()

        try assertTrue("delay === 0")
    }

    func testWhenIdleNamespaceExists_ThenItIsNotReplaced() throws {
        context.evaluateScript("var original = { custom: true }; chrome.idle = original;")
        try evaluateStubScript()

        try assertTrue("chrome.idle === original")
    }

    func testWhenIdleIsAskedAbout_ThenTheVirtualPermissionIsGrantedWithoutAskingTheHost() throws {
        try installFakePermissions()
        try evaluateStubScript()

        try evaluatePermissionsCall("chrome.permissions.contains({ permissions: ['idle'] })")

        try assertTrue("permissionsResult === true")
        try assertTrue("permissionsLog.contains.length === 0")
    }

    func testWhenIdleIsRequestedWithAnotherPermission_ThenOnlyTheOtherOneReachesTheHost() throws {
        try installFakePermissions()
        try evaluateStubScript()

        try evaluatePermissionsCall("chrome.permissions.request({ permissions: ['idle', 'nativeMessaging'] })")

        try assertTrue("permissionsResult === true")
        try assertTrue("JSON.stringify(permissionsLog.request) === '[{\"permissions\":[\"nativeMessaging\"]}]'")
    }

    func testWhenOffscreenIsAskedAbout_ThenTheVirtualPermissionIsGrantedWithoutAskingTheHost() throws {
        try installFakePermissions()
        try evaluateStubScript()

        try evaluatePermissionsCall("chrome.permissions.contains({ permissions: ['offscreen'] })")

        try assertTrue("permissionsResult === true")
        try assertTrue("permissionsLog.contains.length === 0")
    }

    // MARK: - App Permissions

    func testCombinedRequestReservesInteractionBeforeTheHostPromptResolves() throws {
        try installFakePermissions()
        try installFakePermissionsHandler()
        context.evaluateScript("""
        var resolveHost;
        chrome.permissions.request = function() {
            if (appPreparations.length !== 1) { throw new Error('Interaction was not reserved first'); }
            return new Promise(function(resolve) { resolveHost = resolve; });
        };
        """)
        try evaluateStubScript()

        try evaluatePermissionsCall("chrome.permissions.request({ permissions: ['privacy', 'tabs'] })")
        try assertTrue("permissionsResult === 'pending' && appRequests.length === 0")
        context.evaluateScript("resolveHost(true);")

        try assertNoExceptions()
        try assertTrue("permissionsResult === true")
        try assertTrue("appRequests[0].requestIdentifier === 'reservation'")
    }

    func testCombinedRequestCancelsReservationWhenTheHostRefuses() throws {
        try installFakePermissions()
        try installFakePermissionsHandler()
        try evaluateStubScript()

        try evaluatePermissionsCall("chrome.permissions.request({ permissions: ['privacy', 'management'] })")

        try assertTrue("permissionsResult === false")
        try assertTrue("appPreparations.length === 1 && appCancellations.length === 1")
        try assertTrue("appRequests.length === 0")
    }

    func testCombinedRequestCancelsReservationWhenTheHostFails() throws {
        try installFakePermissions()
        try installFakePermissionsHandler()
        context.evaluateScript("chrome.permissions.request = function() { return Promise.reject(new Error('Host failed')); };")
        try evaluateStubScript()

        context.evaluateScript("""
        var hostError = '';
        chrome.permissions.request({ permissions: ['privacy', 'tabs'] }).catch(function(error) { hostError = error.message; });
        """)

        try assertNoExceptions()
        try assertTrue("hostError === 'Host failed'")
        try assertTrue("appPreparations.length === 1 && appCancellations.length === 1")
        try assertTrue("appRequests.length === 0")
    }

    func testWhenPrivacyIsAskedAbout_ThenTheAppAnswersAndTheHostIsNotAsked() throws {
        try installFakePermissions()
        try installFakePermissionsHandler()
        try evaluateStubScript()

        try evaluatePermissionsCall("chrome.permissions.contains({ permissions: ['privacy'] })")
        try assertTrue("permissionsResult === false")

        context.evaluateScript("appGranted.push('privacy');")
        try evaluatePermissionsCall("chrome.permissions.contains({ permissions: ['privacy'] })")
        try assertTrue("permissionsResult === true")
        try assertTrue("permissionsLog.contains.length === 0")
        try assertTrue("JSON.stringify(appRequests[0]) === '{\"action\":\"contains\",\"permissions\":[\"privacy\"]}'")
    }

    func testWhenContainsMixesPrivacyWithAHostPermission_ThenBothMustHoldIt() throws {
        try installFakePermissions()
        try installFakePermissionsHandler(granted: ["privacy"])
        try evaluateStubScript()

        try evaluatePermissionsCall("chrome.permissions.contains({ permissions: ['privacy', 'tabs'] })")
        try assertTrue("permissionsResult === false")
        try assertTrue("permissionsLog.contains[0].permissions.join(',') === 'tabs'")

        try evaluatePermissionsCall("chrome.permissions.contains({ permissions: ['privacy', 'nativeMessaging'] })")
        try assertTrue("permissionsResult === true")
    }

    func testWhenContainsMixesPrivacyWithAnUnknownPermission_ThenItResolvesFalse() throws {
        try installFakePermissions()
        try installFakePermissionsHandler(granted: ["privacy"])
        try evaluateStubScript()

        try evaluatePermissionsCall("chrome.permissions.contains({ permissions: ['privacy', 'management'] })")

        try assertTrue("permissionsResult === false")
    }

    func testWhenPrivacyIsRequested_ThenTheAppDecidesWithBothStyles() throws {
        try installFakePermissions()
        try installFakePermissionsHandler()
        try evaluateStubScript()

        try evaluatePermissionsCall("chrome.permissions.request({ permissions: ['privacy'] })")
        try assertTrue("permissionsResult === true")
        try assertTrue("permissionsLog.request.length === 0")
        try assertTrue("appGranted.indexOf('privacy') !== -1")

        // Bitwarden's popup asks this way from its click handler.
        context.evaluateScript("""
        var requestCallbackResult = 'pending';
        chrome.permissions.request({ permissions: ['privacy'] }, function(granted) { requestCallbackResult = granted; });
        """)
        try assertNoExceptions()
        try assertTrue("requestCallbackResult === true")
    }

    func testWhenTheHostRefusesPartOfARequest_ThenTheAppIsNotAsked() throws {
        try installFakePermissions()
        try installFakePermissionsHandler()
        try evaluateStubScript()

        try evaluatePermissionsCall("chrome.permissions.request({ permissions: ['privacy', 'management'] })")

        try assertTrue("permissionsResult === false")
        try assertTrue("appRequests.length === 0")
    }

    func testWhenPrivacyIsRemoved_ThenTheAppTakesItBackAndTheHostIsNotAsked() throws {
        try installFakePermissions()
        try installFakePermissionsHandler(granted: ["privacy"])
        try evaluateStubScript()

        try evaluatePermissionsCall("chrome.permissions.remove({ permissions: ['privacy'] })")

        try assertTrue("permissionsResult === true")
        try assertTrue("appGranted.length === 0")
        try assertTrue("permissionsLog.remove.length === 0")
    }

    func testWhenTheAppCannotBeAsked_ThenPrivacyIsNotHeldAndCallbacksStillRun() throws {
        try installFakePermissions()
        try installFakePermissionsHandler(fails: true)
        try evaluateStubScript()

        context.evaluateScript("""
        var requestCallbackResult = 'pending';
        chrome.permissions.request({ permissions: ['privacy'] }, function(granted) { requestCallbackResult = granted; });
        """)
        try assertNoExceptions()
        try assertTrue("requestCallbackResult === false")
    }

    func testWhenThereIsNoPermissionsHandler_ThenPrivacyIsNotHeld() throws {
        try installFakePermissions()
        try evaluateStubScript()

        try evaluatePermissionsCall("chrome.permissions.contains({ permissions: ['privacy'] })")
        try assertTrue("permissionsResult === false")

        try evaluatePermissionsCall("chrome.permissions.request({ permissions: ['privacy'] })")
        try assertTrue("permissionsResult === false")
    }

    func testWhenTheExtensionHoldsPrivacy_ThenGetAllListsIt() throws {
        try installFakePermissions()
        try installFakePermissionsHandler(granted: ["privacy"])
        try evaluateStubScript()

        try evaluatePermissionsCall("chrome.permissions.getAll()")

        try assertTrue("permissionsResult.permissions.join(',') === 'nativeMessaging,privacy'")
    }

    // MARK: - Privacy Settings Kept by the App

    func testWhenTheAppKeepsTheSettings_ThenSetGoesToTheAppAndNotToStorage() throws {
        try installFakePrivacyHandler()
        try evaluateStubScript()

        try disableBrowserPasswordManagerTheWayBitwardenDoes()

        try assertTrue("overridden === true")
        try assertTrue("""
        JSON.stringify(privacyRequests.filter(function(request) { return request.action === 'set'; })) === JSON.stringify([
            { action: 'set', setting: 'autofillAddressEnabled', value: false },
            { action: 'set', setting: 'autofillCreditCardEnabled', value: false },
            { action: 'set', setting: 'passwordSavingEnabled', value: false }
        ])
        """)
        XCTAssertNil(storageLocalItems["__ddgPrivacySettings"])
    }

    func testWhenTheAppSaysAnotherExtensionControlsTheSetting_ThenGetReportsIt() throws {
        try installFakePrivacyHandler()
        try evaluateStubScript()
        context.evaluateScript("""
        privacyState.passwordSavingEnabled = { value: false, levelOfControl: 'controlled_by_other_extensions' };
        var details = 'pending';
        chrome.privacy.services.passwordSavingEnabled.get({}).then(function(result) { details = result; });
        """)
        try assertNoExceptions()

        try assertTrue("details.levelOfControl === 'controlled_by_other_extensions' && details.value === false")
    }

    func testWhenTheAppRefusesASet_ThenSetRejects() throws {
        try installFakePrivacyHandler(refusesSet: true)
        try evaluateStubScript()
        context.evaluateScript("""
        var setOutcome = 'pending';
        chrome.privacy.services.passwordSavingEnabled.set({ value: false })
            .then(function() { setOutcome = 'resolved'; }, function() { setOutcome = 'rejected'; });
        """)
        try assertNoExceptions()

        try assertTrue("setOutcome === 'rejected'")
    }

    func testWhenTheAppRefusesASetMadeWithACallback_ThenTheCallbackGetsTheErrorInLastError() throws {
        try installFakePrivacyHandler(refusesSet: true)
        try evaluateStubScript()
        context.evaluateScript("""
        var callbackError = 'pending';
        chrome.privacy.services.passwordSavingEnabled.set({ value: false }, function() {
            callbackError = chrome.runtime.lastError ? chrome.runtime.lastError.message : null;
        });
        """)
        try assertNoExceptions()

        try assertTrue("callbackError === \"The extension can't control this setting\"")
        try assertTrue("chrome.runtime.lastError === undefined")
    }

    func testWhenTheAppAnswersNothingUsable_ThenGetReportsTheSettingAsNotControllable() throws {
        try installFakePrivacyHandler()
        try evaluateStubScript()
        context.evaluateScript("""
        privacyState.passwordSavingEnabled = { value: false, levelOfControl: 'made_up' };
        var details = 'pending';
        chrome.privacy.services.passwordSavingEnabled.get({}, function(result) { details = result; });
        """)
        try assertNoExceptions()

        try assertTrue("details.levelOfControl === 'not_controllable' && details.value === true")
    }

    // MARK: - Privacy Settings

    func testWhenPrivacyIsStubbed_ThenServicesIsAnObjectAndNetworkIsANestableStub() throws {
        try evaluateStubScript()

        try assertTrue("chrome.privacy.services !== null && typeof chrome.privacy.services === 'object'")
        try assertTrue("typeof chrome.privacy.network === 'function'")
        try assertTrue("typeof chrome.privacy.network.webRTCIPHandlingPolicy.get === 'function'")
        try assertTrue("typeof chrome.privacy.websites.thirdPartyCookiesAllowed.set === 'function'")
        try assertTrue("globalThis.\(WebExtensionAPIStubScript.retentionPropertyName).indexOf(chrome.privacy) !== -1")
        try assertTrue("consoleMessages[0].indexOf('privacy') !== -1")
    }

    func testWhenEachServicesSettingIsInspected_ThenItHasTheChromeSettingShape() throws {
        try evaluateStubScript()

        for name in ["passwordSavingEnabled", "autofillAddressEnabled", "autofillCreditCardEnabled"] {
            let setting = "chrome.privacy.services.\(name)"
            try assertTrue("typeof \(setting).get === 'function'")
            try assertTrue("typeof \(setting).set === 'function'")
            try assertTrue("typeof \(setting).clear === 'function'")
            try assertTrue("typeof \(setting).onChange.addListener === 'function'")
        }
    }

    func testWhenNothingWasSet_ThenGetAnswersTheControllableDefaultWithBothStyles() throws {
        try evaluateStubScript()

        context.evaluateScript("""
        var callbackResult = 'pending';
        chrome.privacy.services.passwordSavingEnabled.get({}, function(details) { callbackResult = details; });
        var promiseResult = 'pending';
        chrome.privacy.services.passwordSavingEnabled.get({}).then(function(details) { promiseResult = details; });
        """)
        try assertNoExceptions()

        try assertTrue("callbackResult.value === true && callbackResult.levelOfControl === 'controllable_by_this_extension'")
        try assertTrue("promiseResult.value === true && promiseResult.levelOfControl === 'controllable_by_this_extension'")
    }

    func testWhenASettingIsSetToFalse_ThenGetAnswersControlledAndTheValueIsStored() throws {
        try evaluateStubScript()

        try disableBrowserPasswordManagerTheWayBitwardenDoes()

        try assertTrue("setResult === undefined")
        try assertTrue("overridden === true")
        try assertTrue("passwordSaving.value === false && passwordSaving.levelOfControl === 'controlled_by_this_extension'")

        XCTAssertEqual(try storedPrivacySettings(), [
            "passwordSavingEnabled": false,
            "autofillAddressEnabled": false,
            "autofillCreditCardEnabled": false
        ])
    }

    func testWhenAnotherPageOpens_ThenItReadsTheStoredSettingBack() throws {
        try evaluateStubScript()
        try disableBrowserPasswordManagerTheWayBitwardenDoes()

        // A fresh popup: a new page with its own script run, sharing the extension's storage.
        try makeExtensionPageContext()
        try evaluateStubScript()

        context.evaluateScript("""
        var reopened = 'pending';
        chrome.privacy.services.autofillCreditCardEnabled.get({}, function(details) { reopened = details; });
        """)
        try assertNoExceptions()

        try assertTrue("reopened.value === false && reopened.levelOfControl === 'controlled_by_this_extension'")
    }

    func testWhenASettingIsSetBackToTrue_ThenItStaysControlledWithTheNewValue() throws {
        try evaluateStubScript()
        try disableBrowserPasswordManagerTheWayBitwardenDoes()

        context.evaluateScript("""
        var restored = 'pending';
        chrome.privacy.services.passwordSavingEnabled.set({ value: true }).then(function() {
            return chrome.privacy.services.passwordSavingEnabled.get({});
        }).then(function(details) { restored = details; });
        """)
        try assertNoExceptions()

        try assertTrue("restored.value === true && restored.levelOfControl === 'controlled_by_this_extension'")
    }

    func testWhenASettingIsCleared_ThenGetAnswersTheDefaultAgain() throws {
        try evaluateStubScript()
        try disableBrowserPasswordManagerTheWayBitwardenDoes()

        context.evaluateScript("""
        var clearCallbackResult = 'pending';
        var cleared = 'pending';
        chrome.privacy.services.passwordSavingEnabled.clear({}, function(result) { clearCallbackResult = result; });
        chrome.privacy.services.passwordSavingEnabled.get({}).then(function(details) { cleared = details; });
        """)
        try assertNoExceptions()

        try assertTrue("clearCallbackResult === undefined")
        try assertTrue("cleared.value === true && cleared.levelOfControl === 'controllable_by_this_extension'")
        // Only the cleared setting went back to the default.
        let settings = try storedPrivacySettings()
        XCTAssertNil(settings["passwordSavingEnabled"])
        XCTAssertEqual(settings["autofillAddressEnabled"], false)
    }

    func testWhenStorageIsUnavailable_ThenSettingsLiveInMemoryAndNothingThrows() throws {
        context.evaluateScript("delete chrome.storage;")
        try assertNoExceptions()
        try evaluateStubScript()

        try disableBrowserPasswordManagerTheWayBitwardenDoes()

        try assertTrue("overridden === true")
        XCTAssertTrue(storageLocalItems.isEmpty)
    }

    // MARK: - Existing Namespaces

    func testWhenNamespaceExists_ThenItIsNotReplaced() throws {
        try evaluateStubScript()

        try assertTrue("chrome.runtime === originalRuntime")
        try assertTrue("chrome.tabs === originalTabs")
    }

    func testWhenEventIsMissingFromExistingNamespace_ThenOnlyThatEventIsAdded() throws {
        try evaluateStubScript()

        try assertTrue("typeof chrome.webNavigation.onCreatedNavigationTarget.addListener === 'function'")
        try assertTrue("typeof chrome.webNavigation.onHistoryStateUpdated.addListener === 'function'")
        try assertTrue("typeof chrome.webNavigation.onTabReplaced.addListener === 'function'")
        try assertTrue("typeof chrome.runtime.onSuspend.addListener === 'function'")
        try assertTrue("typeof chrome.runtime.onUpdateAvailable.addListener === 'function'")

        try assertTrue("chrome.webNavigation.onCommitted === originalOnCommitted")
    }

    func testWhenSubNamespaceIsMissing_ThenItIsStubbedAndSiblingsAreUntouched() throws {
        try evaluateStubScript()

        try assertTrue("typeof chrome.storage.managed.onChanged.addListener === 'function'")
        try assertTrue("typeof chrome.storage.managed.get === 'function'")
        try assertTrue("chrome.storage === originalStorage")
        try assertTrue("chrome.storage.local === originalStorageLocal")
    }

    func testWhenManagedStorageIsStubbed_ThenGetResolvesToAnEmptyObject() throws {
        try evaluateStubScript()

        context.evaluateScript("""
        var promiseResult = 'pending';
        chrome.storage.managed.get('CredentialIntelligence').then(function(result) { promiseResult = result; });
        var callbackResult = 'pending';
        chrome.storage.managed.get('CredentialIntelligence', function(result) { callbackResult = result; });
        var bytesResult = 'pending';
        chrome.storage.managed.getBytesInUse().then(function(result) { bytesResult = result; });
        """)
        try assertNoExceptions()

        try assertTrue("promiseResult !== null && typeof promiseResult === 'object'")
        try assertTrue("Object.keys(promiseResult).length === 0")
        // The read that used to throw: an absent policy must come back as `undefined`, not an error.
        try assertTrue("promiseResult['CredentialIntelligence'] === undefined")

        try assertTrue("callbackResult !== null && typeof callbackResult === 'object'")
        try assertTrue("Object.keys(callbackResult).length === 0")

        try assertTrue("bytesResult === 0")
        try assertTrue("typeof chrome.storage.managed.onChanged.addListener === 'function'")
    }

    // MARK: - API Globals

    func testWhenThePageReplacesTheAPIGlobals_ThenTheyKeepWebKitsNamespace() throws {
        context.evaluateScript("""
        globalThis.browser = chrome;
        var nativeNamespace = chrome;
        """)
        try evaluateStubScript()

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

        try assertTrue("globalThis.browser === nativeNamespace")
        try assertTrue("globalThis.chrome === nativeNamespace")
        try assertTrue("Object.getOwnPropertyDescriptor(globalThis, 'chrome').configurable === true")
    }

    func testWhenTheAPIGlobalIsAnAccessor_ThenItsGetterStillAnswers() throws {
        context.evaluateScript("""
        var nativeNamespace = chrome;
        var current = nativeNamespace;
        var getterCalls = 0;
        Object.defineProperty(globalThis, "browser", {
            get: function() { getterCalls += 1; return current; },
            set: function(value) { current = value; },
            enumerable: true,
            configurable: true
        });
        """)
        try evaluateStubScript()

        context.evaluateScript("var callsBefore = getterCalls; browser = {};")
        try assertNoExceptions()

        try assertTrue("browser === nativeNamespace")
        try assertTrue("getterCalls > callsBefore")
    }

    func testWhenTheAPIGlobalIsInherited_ThenAssigningItDoesNotShadowIt() throws {
        context.evaluateScript("""
        var nativeNamespace = chrome;
        Object.defineProperty(Object.getPrototypeOf(globalThis), "browser", {
            value: nativeNamespace,
            writable: true,
            enumerable: true,
            configurable: true
        });
        """)
        try evaluateStubScript()

        context.evaluateScript("browser = new Proxy({}, {});")
        try assertNoExceptions()

        try assertTrue("browser === nativeNamespace")
    }

    func testWhenTheScriptRunsTwice_ThenTheAPIGlobalsStillKeepWebKitsNamespace() throws {
        context.evaluateScript("var nativeNamespace = chrome;")
        try evaluateStubScript()
        try evaluateStubScript()

        context.evaluateScript("chrome = {};")
        try assertNoExceptions()

        try assertTrue("chrome === nativeNamespace")
    }

    // MARK: - Current Tab

    func testWhenAnActionPopupAsksForItsTab_ThenItHasNone() throws {
        try installFakeGetCurrent(answer: "{ id: 1, url: 'http://example.com/' }", isTopFrame: true)
        try evaluateStubScript()

        context.evaluateScript("""
        var promiseResult = 'pending';
        chrome.tabs.getCurrent().then(function(tab) { promiseResult = tab; });
        var callbackArguments = 'pending';
        chrome.tabs.getCurrent(function() { callbackArguments = Array.prototype.slice.call(arguments); });
        """)
        try assertNoExceptions()

        try assertTrue("promiseResult === undefined")
        try assertTrue("callbackArguments.length === 1 && callbackArguments[0] === undefined")
    }

    func testWhenATabShowsTheExtensionPage_ThenGetCurrentAnswersThatTab() throws {
        try installFakeGetCurrent(answer: "{ id: 2, url: 'webkit-extension://ABC/popup.html#' }", isTopFrame: true)
        try evaluateStubScript()

        context.evaluateScript("""
        var promiseResult = 'pending';
        chrome.tabs.getCurrent().then(function(tab) { promiseResult = tab; });
        var callbackResult = 'pending';
        chrome.tabs.getCurrent(function(tab) { callbackResult = tab; });
        """)
        try assertNoExceptions()

        try assertTrue("promiseResult.id === 2")
        try assertTrue("callbackResult.id === 2")
    }

    func testWhenWebKitAnswersNoTab_ThenGetCurrentPassesItOn() throws {
        try installFakeGetCurrent(answer: "undefined", isTopFrame: true)
        try evaluateStubScript()

        context.evaluateScript("""
        var promiseResult = 'pending';
        chrome.tabs.getCurrent().then(function(tab) { promiseResult = tab; });
        """)
        try assertNoExceptions()

        try assertTrue("promiseResult === undefined")
    }

    /// WebKit hides the URL of a page the extension has no access to, like the new tab page or
    /// `duck://release-notes`. An extension can always see its own page's URL, so such a tab shows
    /// some other page, and the popup is outside it.
    func testWhenAnActionPopupIsOpenOverATabWithAHiddenURL_ThenItHasNoTab() throws {
        try installFakeGetCurrent(answer: "{ id: 3 }", isTopFrame: true)
        try evaluateStubScript()

        context.evaluateScript("""
        var promiseResult = 'pending';
        chrome.tabs.getCurrent().then(function(tab) { promiseResult = tab; });
        """)
        try assertNoExceptions()

        try assertTrue("promiseResult === undefined")
    }

    func testWhenAnActionPopupIsOpenOverAnotherPageOfItsExtension_ThenItHasNoTab() throws {
        try installFakeGetCurrent(answer: "{ id: 5, url: 'webkit-extension://abc/settings.html#/' }", isTopFrame: true)
        try evaluateStubScript()

        context.evaluateScript("""
        var promiseResult = 'pending';
        chrome.tabs.getCurrent().then(function(tab) { promiseResult = tab; });
        """)
        try assertNoExceptions()

        try assertTrue("promiseResult === undefined")
    }

    func testWhenAFrameInsideATabAsksForItsTab_ThenItGetsThatTab() throws {
        try installFakeGetCurrent(answer: "{ id: 4, url: 'https://example.com/' }", isTopFrame: false)
        try evaluateStubScript()

        context.evaluateScript("""
        var promiseResult = 'pending';
        chrome.tabs.getCurrent().then(function(tab) { promiseResult = tab; });
        """)
        try assertNoExceptions()

        try assertTrue("promiseResult.id === 4")
    }

    // MARK: - Offscreen Documents

    func testWhenOffscreenIsStubbed_ThenReasonConstantsMatchTheirNames() throws {
        try installFakeDocument()
        try evaluateStubScript()

        try assertTrue("chrome.offscreen.Reason.CLIPBOARD === 'CLIPBOARD'")
        try assertTrue("chrome.offscreen.Reason.LOCAL_STORAGE === 'LOCAL_STORAGE'")
        try assertTrue("chrome.offscreen.Reason.DOM_PARSER === 'DOM_PARSER'")
        try assertTrue("Object.keys(chrome.offscreen.Reason).length === 15")
    }

    func testWhenOffscreenDocumentIsCreated_ThenAHiddenIframeIsAppendedAndTheCallResolvesOnLoad() throws {
        try installFakeDocument()
        try evaluateStubScript()

        try createOffscreenDocument()

        try assertTrue("frame.tagName === 'iframe'")
        try assertTrue("frame.src === 'chrome-extension://abc/offscreen-document/index.html'")
        try assertTrue("frame.attributes['hidden'] === 'hidden'")
        try assertTrue("frame.attributes['aria-hidden'] === 'true'")
        try assertTrue("frame.style.width === '0' && frame.style.height === '0'")
        // Nothing resolves until the offscreen page reports itself loaded.
        try assertTrue("createResult === 'pending'")

        context.evaluateScript("frame.listeners.load();")
        try assertNoExceptions()
        try assertTrue("createResult === 'resolved'")

        context.evaluateScript("var hasResult = 'pending'; chrome.offscreen.hasDocument().then(function(r) { hasResult = r; });")
        try assertNoExceptions()
        try assertTrue("hasResult === true")
    }

    func testWhenOffscreenDocumentNeverLoads_ThenTheTimeoutResolvesTheCall() throws {
        try installFakeDocument()
        try evaluateStubScript()

        try createOffscreenDocument()
        try assertTrue("createResult === 'pending'")

        XCTAssertEqual(scheduledTimers.count, 1)
        XCTAssertEqual(scheduledTimers.first?.delay, 5000)
        fireScheduledTimers()

        try assertTrue("createResult === 'resolved'")
    }

    func testWhenAnOffscreenDocumentIsLoading_ThenGetContextsReportsItOnceItLoads() throws {
        try installFakeDocument()
        try evaluateStubScript()
        try createOffscreenDocument()

        try getOffscreenContexts(filter: "{ contextTypes: ['OFFSCREEN_DOCUMENT'] }")

        try assertTrue("contexts === 'pending'")
        context.evaluateScript("frame.listeners.load();")
        try assertNoExceptions()
        try assertTrue("contexts.length === 1 && contexts[0].documentUrl === frame.src")
        try assertTrue("contexts[0].frameId === 0 && contexts[0].tabId === -1 && contexts[0].windowId === -1")
    }

    func testWhenTheLoadingOffscreenDocumentIsReplaced_ThenGetContextsReportsTheReplacementOnceItLoads() throws {
        try installFakeDocument()
        try evaluateStubScript()
        try createOffscreenDocument()
        try getOffscreenContexts(filter: "{ contextTypes: ['OFFSCREEN_DOCUMENT'] }")
        try replaceOffscreenDocument()

        context.evaluateScript("frame.listeners.load();")

        try assertNoExceptions()
        try assertTrue("contexts.length === 1 && contexts[0].documentUrl === frame.src")
    }

    func testWhenTheLoadedOffscreenDocumentIsReplacedRightAfter_ThenGetContextsReportsTheOneThatLoaded() throws {
        try installFakeDocument()
        try evaluateStubScript()
        try createOffscreenDocument()
        try getOffscreenContexts(filter: "{ contextTypes: ['OFFSCREEN_DOCUMENT'] }")

        context.evaluateScript("""
        frame.listeners.load();
        Promise.resolve().then(function() {
            chrome.offscreen.closeDocument();
            chrome.offscreen.createDocument({ url: 'offscreen-document/index.html', reasons: ['CLIPBOARD'] });
        });
        """)

        try assertNoExceptions()
        try assertTrue("contexts.length === 1 && contexts[0].contextId === 'offscreen-1'")
    }

    func testWhenAnOffscreenDocumentIsReopened_ThenTheClosedDocumentsIdentifierFindsNothing() throws {
        try installFakeDocument()
        try evaluateStubScript()
        try createOffscreenDocument()
        context.evaluateScript("chrome.offscreen.closeDocument();")
        try createOffscreenDocument()
        context.evaluateScript("frame.listeners.load();")

        try getOffscreenContexts(filter: "{ contextIds: ['offscreen-1'] }")

        try assertTrue("contexts.length === 0")
    }

    func testWhenGetContextsFiltersByTab_ThenTheOffscreenDocumentIsLeftOut() throws {
        try installFakeDocument()
        try evaluateStubScript()
        try createOffscreenDocument()
        context.evaluateScript("frame.listeners.load();")

        try getOffscreenContexts(filter: "{ contextTypes: ['OFFSCREEN_DOCUMENT'], tabIds: [17] }")

        try assertTrue("contexts.length === 0")
    }

    func testWhenAnOffscreenDocumentIsAlreadyOpen_ThenCreatingASecondOneIsRejected() throws {
        try installFakeDocument()
        try evaluateStubScript()

        try createOffscreenDocument()

        context.evaluateScript("""
        var secondError = 'pending';
        chrome.offscreen.createDocument({ url: 'offscreen-document/index.html', reasons: ['CLIPBOARD'] })
            .catch(function(error) { secondError = String(error && error.message); });
        """)
        try assertNoExceptions()

        try assertTrue("secondError.indexOf('single offscreen document') !== -1")
        try assertTrue("document.body.children.length === 1")
    }

    func testWhenOffscreenDocumentIsClosed_ThenTheIframeIsRemovedAndClosingAgainIsRejected() throws {
        try installFakeDocument()
        try evaluateStubScript()

        try createOffscreenDocument()

        context.evaluateScript("""
        var closeResult = 'pending';
        chrome.offscreen.closeDocument().then(function(result) { closeResult = result === undefined ? 'resolved' : 'unexpected'; });
        var hasResult = 'pending';
        chrome.offscreen.hasDocument().then(function(result) { hasResult = result; });
        """)
        try assertNoExceptions()

        try assertTrue("closeResult === 'resolved'")
        try assertTrue("frame.removed === true")
        try assertTrue("document.body.children.length === 0")
        try assertTrue("hasResult === false")

        context.evaluateScript("""
        var secondCloseError = 'pending';
        chrome.offscreen.closeDocument().catch(function(error) { secondCloseError = String(error && error.message); });
        """)
        try assertNoExceptions()

        try assertTrue("secondCloseError.indexOf('No current offscreen document') !== -1")
    }

    func testWhenHasDocumentIsCalledWithACallback_ThenTheCallbackReceivesTheBoolean() throws {
        try installFakeDocument()
        try evaluateStubScript()

        context.evaluateScript("var callbackResult = 'pending'; chrome.offscreen.hasDocument(function(has) { callbackResult = has; });")
        try assertNoExceptions()
        try assertTrue("callbackResult === false")

        try createOffscreenDocument()

        context.evaluateScript("callbackResult = 'pending'; chrome.offscreen.hasDocument(function(has) { callbackResult = has; });")
        try assertNoExceptions()
        try assertTrue("callbackResult === true")
    }

    func testWhenOffscreenNamespaceExists_ThenItIsNotReplaced() throws {
        try installFakeDocument()
        context.evaluateScript("chrome.offscreen = { createDocument: function() { return 'native'; } };")
        context.evaluateScript("var originalOffscreen = chrome.offscreen;")
        try assertNoExceptions()

        try evaluateStubScript()

        try assertTrue("chrome.offscreen === originalOffscreen")
        try assertTrue("chrome.offscreen.createDocument() === 'native'")
        try assertTrue("chrome.offscreen.Reason === undefined")
    }

    // MARK: - Namespace Constants

    func testWhenConstantsAreMissing_ThenChromesValuesAreInstalled() throws {
        try installFakeConstantNamespaces()
        try evaluateStubScript()

        // The call site that sent us here: Bitwarden's autofill injection.
        try assertTrue("chrome.scripting.ExecutionWorld.ISOLATED === 'ISOLATED'")
        try assertTrue("chrome.scripting.ExecutionWorld.MAIN === 'MAIN'")

        try assertTrue("chrome.tabs.TAB_ID_NONE === -1")

        try assertTrue("chrome.windows.WINDOW_ID_NONE === -1")
        try assertTrue("chrome.windows.WINDOW_ID_CURRENT === -2")
    }

    func testWhenConstantsAreInstalled_ThenTheyAreFrozenAndTheirNamespacesAreUntouched() throws {
        try installFakeConstantNamespaces()
        try evaluateStubScript()

        try assertTrue("Object.isFrozen(chrome.scripting.ExecutionWorld)")

        context.evaluateScript("try { chrome.scripting.ExecutionWorld.ISOLATED = 'tampered'; } catch (error) {}")
        try assertTrue("chrome.scripting.ExecutionWorld.ISOLATED === 'ISOLATED'")

        try assertTrue("chrome.scripting === originalScripting")
        try assertTrue("chrome.scripting.executeScript === originalExecuteScript")
        try assertTrue("chrome.windows === originalWindows")
    }

    func testWhenAConstantAlreadyExists_ThenItIsNotReplaced() throws {
        try installFakeConstantNamespaces()
        context.evaluateScript("""
        chrome.scripting.ExecutionWorld = { ISOLATED: 'x' };
        var originalExecutionWorld = chrome.scripting.ExecutionWorld;
        """)
        try assertNoExceptions()

        try evaluateStubScript()

        try assertTrue("chrome.scripting.ExecutionWorld === originalExecutionWorld")
        try assertTrue("chrome.scripting.ExecutionWorld.ISOLATED === 'x'")
        try assertTrue("chrome.scripting.ExecutionWorld.MAIN === undefined")
    }

    func testWhenNamespaceForConstantsIsMissing_ThenNothingIsInstalledAndNothingThrows() throws {
        // The default context has neither `scripting` nor `windows`, and neither is on the
        // stubbed-namespace list, so their constants have nowhere to go.
        try evaluateStubScript()

        try assertTrue("chrome.scripting === undefined")
        try assertTrue("chrome.windows === undefined")
        // Namespaces that are present still get theirs.
        try assertTrue("chrome.tabs.TAB_ID_NONE === -1")
    }

    func testWhenConstantsAreStubbed_ThenTheyAreNamedInTheSummary() throws {
        try installFakeConstantNamespaces()
        try evaluateStubScript()

        try assertTrue("consoleMessages.length === 1")
        try assertTrue("consoleMessages[0].indexOf('scripting.ExecutionWorld') !== -1")
        try assertTrue("consoleMessages[0].indexOf('tabs.TAB_ID_NONE') !== -1")
    }

    func testWhenScriptIsEvaluatedTwice_ThenConstantsAreUnchanged() throws {
        try installFakeConstantNamespaces()
        try evaluateStubScript()
        context.evaluateScript("var firstRunExecutionWorld = chrome.scripting.ExecutionWorld;")
        try assertNoExceptions()

        try evaluateStubScript()

        try assertTrue("chrome.scripting.ExecutionWorld === firstRunExecutionWorld")
        try assertTrue("chrome.tabs.TAB_ID_NONE === -1")
        try assertTrue("consoleMessages.length === 1")
    }

    // MARK: - Permissions

    func testWhenPermissionIsUnknownToTheHost_ThenContainsResolvesFalseInsteadOfThrowing() throws {
        try installFakePermissions()
        try evaluateStubScript()

        try evaluatePermissionsCall("chrome.permissions.contains({ permissions: ['management'] })")

        try assertTrue("permissionsResult === false")
    }

    func testWhenPermissionIsKnownAndGranted_ThenContainsResolvesTrue() throws {
        try installFakePermissions()
        try evaluateStubScript()

        try evaluatePermissionsCall("chrome.permissions.contains({ permissions: ['nativeMessaging'] })")

        try assertTrue("permissionsResult === true")
        // A host that recognizes every name is asked exactly once, as if the wrapper were not there.
        try assertTrue("permissionsLog.contains.length === 1")
    }

    func testWhenOneOfSeveralPermissionsIsUnknown_ThenContainsResolvesFalse() throws {
        try installFakePermissions()
        try evaluateStubScript()

        try evaluatePermissionsCall("chrome.permissions.contains({ permissions: ['nativeMessaging', 'management'] })")

        try assertTrue("permissionsResult === false")
    }

    func testWhenPermissionIsKnownButNotGranted_ThenContainsResolvesFalse() throws {
        try installFakePermissions()
        try evaluateStubScript()

        try evaluatePermissionsCall("chrome.permissions.contains({ permissions: ['tabs'] })")

        try assertTrue("permissionsResult === false")
    }

    func testWhenContainsIsCalledWithACallback_ThenTheCallbackReceivesTheBoolean() throws {
        try installFakePermissions()
        try evaluateStubScript()

        context.evaluateScript("""
        var unknownCallbackResult = 'pending';
        var grantedCallbackResult = 'pending';
        chrome.permissions.contains({ permissions: ['management'] }, function(result) { unknownCallbackResult = result; });
        chrome.permissions.contains({ permissions: ['nativeMessaging'] }, function(result) { grantedCallbackResult = result; });
        """)
        try assertNoExceptions()

        try assertTrue("unknownCallbackResult === false")
        try assertTrue("grantedCallbackResult === true")
    }

    func testWhenContainsIsCalledWithoutItsOwner_ThenItStillAnswers() throws {
        try installFakePermissions()
        try evaluateStubScript()

        try evaluatePermissionsCall("(function() { var contains = chrome.permissions.contains; return contains({ permissions: ['management'] }); })()")

        try assertTrue("permissionsResult === false")
    }

    func testWhenPermissionIsUnknown_ThenRequestResolvesFalseAndAKnownOneIsRequested() throws {
        try installFakePermissions()
        try evaluateStubScript()

        try evaluatePermissionsCall("chrome.permissions.request({ permissions: ['management'] })")
        try assertTrue("permissionsResult === false")

        try evaluatePermissionsCall("chrome.permissions.request({ permissions: ['nativeMessaging'] })")
        try assertTrue("permissionsResult === true")
    }

    func testWhenRemoveIncludesAnUnknownPermission_ThenOnlyTheKnownNamesAreRemoved() throws {
        try installFakePermissions()
        try evaluateStubScript()

        try evaluatePermissionsCall("chrome.permissions.remove({ permissions: ['management', 'nativeMessaging'] })")

        try assertTrue("permissionsResult === true")
        try assertTrue("permissionsLog.removed.length === 1 && permissionsLog.removed[0] === 'nativeMessaging'")
    }

    func testWhenTheHostFailsForAnotherReason_ThenTheErrorIsPassedThrough() throws {
        try installFakePermissions()
        context.evaluateScript("""
        chrome.permissions.contains = function() { return Promise.reject(new Error('Network unreachable')); };
        """)
        try assertNoExceptions()
        try evaluateStubScript()

        context.evaluateScript("""
        var permissionsError = 'pending';
        chrome.permissions.contains({ permissions: ['management'] }).then(function() {
            permissionsError = 'unexpectedly resolved';
        }, function(error) {
            permissionsError = String(error && error.message);
        });
        """)
        try assertNoExceptions()

        try assertTrue("permissionsError === 'Network unreachable'")
    }

    func testWhenTheHostThrowsSynchronously_ThenContainsStillResolvesFalse() throws {
        try installFakePermissions()
        context.evaluateScript("""
        chrome.permissions.contains = function(descriptor) {
            permissionsLog.contains.push(descriptor);
            throw invalidPermissionError('contains', 'management');
        };
        """)
        try assertNoExceptions()
        try evaluateStubScript()

        try evaluatePermissionsCall("chrome.permissions.contains({ permissions: ['management'] })")

        try assertTrue("permissionsResult === false")
    }

    func testWhenAPermissionIsUnknown_ThenItIsLoggedOnceHoweverOftenItIsAsked() throws {
        try installFakePermissions()
        try evaluateStubScript()

        try evaluatePermissionsCall("chrome.permissions.contains({ permissions: ['management'] })")
        try evaluatePermissionsCall("chrome.permissions.contains({ permissions: ['management'] })")
        try evaluatePermissionsCall("chrome.permissions.request({ permissions: ['management'] })")

        try assertTrue("consoleMessages.filter(function(message) { return message.indexOf(\"'management' permission\") !== -1; }).length === 1")
    }

    func testWhenPermissionsIsWrapped_ThenTheNamespaceAndEventsAreUntouched() throws {
        try installFakePermissions()
        try evaluateStubScript()

        try assertTrue("chrome.permissions === originalPermissions")
        try assertTrue("chrome.permissions.onAdded === originalPermissionsOnAdded")
        try assertTrue("chrome.permissions.onRemoved === originalPermissionsOnRemoved")
        try assertTrue("globalThis.\(WebExtensionAPIStubScript.retentionPropertyName).indexOf(originalPermissions) !== -1")
        try assertTrue("consoleMessages[0].indexOf('wrapped: [permissions]') !== -1")
    }

    func testWhenScriptIsEvaluatedTwice_ThenPermissionsMethodsAreNotWrappedTwice() throws {
        try installFakePermissions()
        try evaluateStubScript()
        context.evaluateScript("var firstRunContains = chrome.permissions.contains;")
        try assertNoExceptions()

        try evaluateStubScript()

        try assertTrue("chrome.permissions.contains === firstRunContains")

        try evaluatePermissionsCall("chrome.permissions.contains({ permissions: ['nativeMessaging'] })")

        try assertTrue("permissionsResult === true")
        try assertTrue("permissionsLog.contains.length === 1")
    }

    // MARK: - Logging and Idempotency

    func testWhenScriptIsEvaluatedTwice_ThenNothingChangesAndNothingIsLoggedAgain() throws {
        try evaluateStubScript()
        context.evaluateScript("var firstRunNotifications = chrome.notifications;")
        try assertNoExceptions()

        try evaluateStubScript()

        try assertTrue("chrome.notifications === firstRunNotifications")
        try assertTrue("chrome.runtime === originalRuntime")
        try assertTrue("typeof chrome.notifications.onClicked.addListener === 'function'")
        try assertTrue("consoleMessages.length === 1")
    }

    func testWhenNoExtensionGlobalExists_ThenScriptIsANoOp() throws {
        let bareContext = try XCTUnwrap(JSContext())
        bareContext.exceptionHandler = { [weak self] _, exception in
            self?.exceptions.append(exception?.toString() ?? "unknown exception")
        }
        bareContext.evaluateScript("var console = { info: function() {} };")
        bareContext.evaluateScript(WebExtensionAPIStubScript.source)

        try assertNoExceptions()
        XCTAssertTrue(bareContext.evaluateScript("typeof chrome === 'undefined'")?.toBool() == true)
        let retentionProperty = WebExtensionAPIStubScript.retentionPropertyName
        XCTAssertTrue(bareContext.evaluateScript("globalThis.\(retentionProperty) === undefined")?.toBool() == true)
    }

    // MARK: - Compatibility Reports

    func testWhenNestedStubIsCalled_ThenTheFullPathIsReported() throws {
        try installFakeReporting()
        try evaluateStubScript()

        context.evaluateScript("chrome.notifications.create({ title: 'secret' }); chrome.notifications.foo.bar();")
        try assertNoExceptions()

        try assertReports("[{\"kind\":\"stubbed\",\"api\":\"notifications.create\"},{\"kind\":\"stubbed\",\"api\":\"notifications.foo.bar\"}]")
    }

    func testWhenStubIsOnlyRead_ThenNothingIsReported() throws {
        try installFakeReporting()
        try evaluateStubScript()

        context.evaluateScript("chrome.notifications.create; chrome.notifications.onClicked; chrome.notifications.onClicked.hasListener();")
        try assertNoExceptions()

        try assertReports("[]")
    }

    func testWhenListenerIsAddedToAStubbedEvent_ThenItIsReported() throws {
        try installFakeReporting()
        try evaluateStubScript()

        context.evaluateScript("""
        chrome.notifications.onClicked.addListener(function() {});
        chrome.webNavigation.onCreatedNavigationTarget.addListener(function() {});
        """)
        try assertNoExceptions()

        try assertReports("""
        [{"kind":"stubbed","api":"notifications.onClicked.addListener"},\
        {"kind":"stubbed","api":"webNavigation.onCreatedNavigationTarget.addListener"}]
        """)
    }

    func testWhenManagedStorageIsUsed_ThenNothingIsReported() throws {
        try installFakeReporting()
        try evaluateStubScript()

        context.evaluateScript("""
        chrome.storage.managed.get();
        chrome.storage.managed.onChanged.addListener(function() {});
        """)
        try assertNoExceptions()

        try assertReports("[]")
    }

    func testWhenOffscreenAndPrivacyAreUsed_ThenNothingIsReported() throws {
        try installFakeReporting()
        try evaluateStubScript()

        context.evaluateScript("""
        chrome.offscreen.hasDocument();
        chrome.privacy.services.passwordSavingEnabled.get();
        """)
        try assertNoExceptions()

        try assertReports("[]")
    }

    func testWhenAPermissionIsUnknownToTheHost_ThenItIsReportedAsMissing() throws {
        try installFakePermissions()
        try installFakeReporting()
        try evaluateStubScript()

        try evaluatePermissionsCall("chrome.permissions.contains({ permissions: ['management'] })")
        try evaluatePermissionsCall("chrome.permissions.request({ permissions: ['management'] })")

        try assertReports("[{\"kind\":\"missing\",\"api\":\"permission:management\"}]")
    }

    func testWhenAStubIsSerializedOrConverted_ThenNothingIsReported() throws {
        try installFakeReporting()
        try evaluateStubScript()

        context.evaluateScript("JSON.stringify({ stub: chrome.notifications }); chrome.notifications.valueOf();")
        try assertNoExceptions()

        try assertReports("[]")
    }

    func testWhenAStubIsCalledThroughCallApplyOrBind_ThenTheStubPathIsReported() throws {
        try installFakeReporting()
        try evaluateStubScript()

        context.evaluateScript("""
        chrome.downloads.cancel.call(null, 1);
        chrome.downloads.pause.apply(null, [1]);
        chrome.downloads.resume.bind(null)(1);
        """)
        try assertNoExceptions()

        try assertReports("""
        [{"kind":"stubbed","api":"downloads.cancel"},\
        {"kind":"stubbed","api":"downloads.pause"},\
        {"kind":"stubbed","api":"downloads.resume"}]
        """)
    }

    // MARK: - Helpers

    /// A fresh `JSContext` shaped like an extension page: WebKit exposes only a subset of `chrome.*`,
    /// and `console` is provided so the script's summary log does not throw. `storage.local` is
    /// backed by `storageLocalItems`, so a second context sees what the first one stored.
    private func makeExtensionPageContext() throws {
        exceptions = []
        context = try XCTUnwrap(JSContext())
        context.exceptionHandler = { [weak self] _, exception in
            self?.exceptions.append(exception?.toString() ?? "unknown exception")
        }

        context.evaluateScript("""
        var consoleMessages = [];
        var console = {
            info: function(message) { consoleMessages.push(message); },
            log: function(message) { consoleMessages.push(message); },
            warn: function(message) { consoleMessages.push(message); },
            error: function(message) { consoleMessages.push(message); }
        };
        // WebKit adds its namespace as an ordinary property of the global object, not a `var` binding.
        globalThis.chrome = {
            runtime: {},
            webNavigation: { onCommitted: { addListener: function() {} } },
            tabs: {},
            storage: { local: {} }
        };
        var originalRuntime = chrome.runtime;
        var originalTabs = chrome.tabs;
        var originalWebNavigation = chrome.webNavigation;
        var originalOnCommitted = chrome.webNavigation.onCommitted;
        var originalStorage = chrome.storage;
        var originalStorageLocal = chrome.storage.local;
        """)
        try assertNoExceptions()
        try installFakeStorageLocal()
    }

    /// Callback-style `storage.local.get`/`set`, answering on a microtask like the real one. Only
    /// the key shapes the script under test uses are supported: a single key, or an array of keys.
    private func installFakeStorageLocal() throws {
        let readItem: @convention(block) (String) -> String = { [weak self] key in
            self?.storageLocalItems[key] ?? ""
        }
        let writeItem: @convention(block) (String, String) -> Void = { [weak self] key, json in
            self?.storageLocalItems[key] = json
        }
        context.setObject(readItem, forKeyedSubscript: "__readStorageLocalItem" as NSString)
        context.setObject(writeItem, forKeyedSubscript: "__writeStorageLocalItem" as NSString)

        context.evaluateScript("""
        chrome.storage.local.get = function(keys, callback) {
            var names = Array.isArray(keys) ? keys : [keys];
            var items = {};
            names.forEach(function(name) {
                var json = __readStorageLocalItem(String(name));
                if (json !== "") {
                    items[name] = JSON.parse(json);
                }
            });
            Promise.resolve().then(function() { callback(items); });
        };
        chrome.storage.local.set = function(items, callback) {
            Object.keys(items).forEach(function(name) {
                __writeStorageLocalItem(name, JSON.stringify(items[name]));
            });
            Promise.resolve().then(function() { callback(); });
        };
        """)
        try assertNoExceptions()
    }

    /// What the stub script stored under its reserved `storage.local` key.
    private func storedPrivacySettings(file: StaticString = #filePath, line: UInt = #line) throws -> [String: Bool] {
        let stored = try XCTUnwrap(storageLocalItems["__ddgPrivacySettings"], file: file, line: line)
        return try XCTUnwrap(JSONSerialization.jsonObject(with: Data(stored.utf8)) as? [String: Bool], file: file, line: line)
    }

    /// Turns the three settings off in Bitwarden's order and reads them back with its check, leaving
    /// the last `set` result in `setResult`, the combined check in `overridden`, and the password
    /// saving details in `passwordSaving`.
    private func disableBrowserPasswordManagerTheWayBitwardenDoes() throws {
        context.evaluateScript("""
        var setResult = 'pending';
        var overridden = 'pending';
        var passwordSaving = 'pending';
        (function() {
            var services = chrome.privacy.services;
            function isOverridden(details) {
                return details.levelOfControl === 'controlled_by_this_extension' && !details.value;
            }
            function read(setting) {
                return new Promise(function(resolve) {
                    setting.get({}, function(details) { resolve(details); });
                });
            }
            services.autofillAddressEnabled.set({ value: false }).then(function() {
                return services.autofillCreditCardEnabled.set({ value: false });
            }).then(function() {
                return services.passwordSavingEnabled.set({ value: false });
            }).then(function(result) {
                setResult = result;
                return Promise.all([
                    read(services.passwordSavingEnabled),
                    read(services.autofillAddressEnabled),
                    read(services.autofillCreditCardEnabled)
                ]);
            }).then(function(details) {
                passwordSaving = details[0];
                overridden = details.every(isOverridden);
            });
        })();
        """)
        try assertNoExceptions()
        try assertTrue("overridden !== 'pending'")
    }

    /// `JSContext` has no DOM, no timers and no `URL`, so the offscreen stub gets the minimum it
    /// touches: a document that records the elements it hands out, a background page URL to resolve
    /// against, a minimal `URL` to resolve it with, and a `setTimeout` that parks its callback for
    /// the test to fire.
    private func installFakeDocument() throws {
        let scheduleTimer: @convention(block) (JSValue, Double) -> Int = { [weak self] callback, delay in
            self?.scheduledTimers.append(ScheduledTimer(callback: callback, delay: delay))
            return self?.scheduledTimers.count ?? 0
        }
        context.setObject(scheduleTimer, forKeyedSubscript: "setTimeout" as NSString)

        context.evaluateScript("""
        \(JSContextTestPolyfills.url)

        var location = { href: "chrome-extension://abc/ddg-background-page.html" };
        var document = {
            documentElement: { children: [], appendChild: function(element) { this.children.push(element); this.lastAppended = element; } },
            body: {
                children: [],
                lastAppended: null,
                appendChild: function(element) {
                    this.children.push(element);
                    this.lastAppended = element;
                    element.parentNode = this;
                }
            },
            createElement: function(tagName) {
                return {
                    tagName: tagName,
                    src: "",
                    style: {},
                    attributes: {},
                    listeners: {},
                    parentNode: null,
                    removed: false,
                    setAttribute: function(name, value) { this.attributes[name] = value; },
                    addEventListener: function(type, listener) { this.listeners[type] = listener; },
                    remove: function() {
                        if (this.parentNode) {
                            var index = this.parentNode.children.indexOf(this);
                            if (index !== -1) { this.parentNode.children.splice(index, 1); }
                            if (this.parentNode.lastAppended === this) { this.parentNode.lastAppended = null; }
                            this.parentNode = null;
                        }
                        this.removed = true;
                    }
                };
            }
        };
        """)
        try assertNoExceptions()
    }

    private func getOffscreenContexts(filter: String) throws {
        context.evaluateScript("""
        var contexts = 'pending';
        chrome.runtime.getContexts(\(filter)).then(function(result) { contexts = result; });
        """)
        try assertNoExceptions()
    }

    /// Closes the offscreen document and opens another in the same task, the way an extension
    /// replaces it, so nothing waiting on the first one runs in between.
    private func replaceOffscreenDocument() throws {
        try createOffscreenDocument(closingTheCurrentOne: true)
    }

    /// Opens an offscreen document the way Bitwarden does, leaving the pending call in `createResult`
    /// and the appended iframe in `frame`.
    private func createOffscreenDocument(closingTheCurrentOne: Bool = false) throws {
        context.evaluateScript("""
        \(closingTheCurrentOne ? "chrome.offscreen.closeDocument();" : "")
        var createResult = 'pending';
        chrome.offscreen.createDocument({
            url: 'offscreen-document/index.html',
            reasons: [chrome.offscreen.Reason.CLIPBOARD],
            justification: 'Copy a password to the clipboard'
        }).then(function(result) { createResult = result === undefined ? 'resolved' : 'unexpected'; });
        var frame = document.body.lastAppended;
        """)
        try assertNoExceptions()
    }

    /// Adds the namespaces WebKit implements without their constants, the way a background page sees
    /// them: `scripting.executeScript` exists and takes the string a constant would have spelled out.
    private func installFakeConstantNamespaces() throws {
        context.evaluateScript("""
        chrome.scripting = { executeScript: function() {} };
        chrome.windows = {};
        var originalScripting = chrome.scripting;
        var originalExecuteScript = chrome.scripting.executeScript;
        var originalWindows = chrome.windows;
        """)
        try assertNoExceptions()
    }

    /// Mirrors WebKit's `chrome.permissions`: it answers for the permissions it implements and
    /// rejects the whole call with its validation error as soon as one name is not among them.
    /// `nativeMessaging` is granted, `tabs` is implemented but not granted, `privacy`, `idle` and
    /// `offscreen` are unknown but handled by the stub script, so `management` stands in for a truly unknown name.
    private func installFakePermissions() throws {
        context.evaluateScript("""
        var unknownPermissions = ['privacy', 'idle', 'offscreen', 'downloads', 'management'];
        var grantedPermissions = ['nativeMessaging'];
        var permissionsLog = { contains: [], request: [], remove: [], removed: [] };

        function requestedNames(descriptor) {
            return descriptor && descriptor.permissions ? descriptor.permissions : [];
        }
        function firstUnknownName(descriptor) {
            var names = requestedNames(descriptor);
            for (var index = 0; index < names.length; index++) {
                if (unknownPermissions.indexOf(names[index]) !== -1) {
                    return names[index];
                }
            }
            return null;
        }
        function invalidPermissionError(methodName, name) {
            return new Error("Invalid call to permissions." + methodName + "(). The 'permissions' value is invalid, because '"
                + name + "' is not a valid permission.");
        }

        chrome.permissions = {
            onAdded: { addListener: function() {} },
            onRemoved: { addListener: function() {} },
            getAll: function() {
                return Promise.resolve({ permissions: grantedPermissions.slice(), origins: [] });
            },
            contains: function(descriptor) {
                permissionsLog.contains.push(descriptor);
                var unknown = firstUnknownName(descriptor);
                if (unknown !== null) {
                    return Promise.reject(invalidPermissionError('contains', unknown));
                }
                return Promise.resolve(requestedNames(descriptor).every(function(name) {
                    return grantedPermissions.indexOf(name) !== -1;
                }));
            },
            request: function(descriptor) {
                permissionsLog.request.push(descriptor);
                var unknown = firstUnknownName(descriptor);
                if (unknown !== null) {
                    return Promise.reject(invalidPermissionError('request', unknown));
                }
                requestedNames(descriptor).forEach(function(name) {
                    if (grantedPermissions.indexOf(name) === -1) {
                        grantedPermissions.push(name);
                    }
                });
                return Promise.resolve(true);
            },
            remove: function(descriptor) {
                permissionsLog.remove.push(descriptor);
                var unknown = firstUnknownName(descriptor);
                if (unknown !== null) {
                    return Promise.reject(invalidPermissionError('remove', unknown));
                }
                requestedNames(descriptor).forEach(function(name) {
                    var index = grantedPermissions.indexOf(name);
                    if (index !== -1) {
                        grantedPermissions.splice(index, 1);
                    }
                    permissionsLog.removed.push(name);
                });
                return Promise.resolve(true);
            }
        };

        var originalPermissions = chrome.permissions;
        var originalPermissionsOnAdded = chrome.permissions.onAdded;
        var originalPermissionsOnRemoved = chrome.permissions.onRemoved;
        var originalPermissionsGetAll = chrome.permissions.getAll;
        """)
        try assertNoExceptions()
    }

    /// A `URL` whose `protocol` is an accessor on the prototype, as in WebKit. A bare `JSContext`
    /// has no `URL`.
    private func installFakeURL() throws {
        context.evaluateScript("""
        globalThis.URL = function(href) {
            this.href = href;
            this.scheme = href.slice(0, href.indexOf(':') + 1);
        };
        Object.defineProperty(URL.prototype, 'protocol', {
            get: function() { return this.scheme; },
            set: function(value) { this.scheme = value; },
            enumerable: true,
            configurable: true
        });
        """)
        try assertNoExceptions()
    }

    /// The identifier WebKit gives the extension context, which `runtime.id` reports.
    private static let webKitIdentifier = "8F0C2C6E-1B7A-4E1D-9C2B-3A4F5D6E7F80"

    private static let featureFlagsURL = "https://pass.proton.me/api/feature/v2/frontend"

    private static let roboFormManifest = "{ externally_connectable: { matches: ['https://*.roboform.com/*', 'https://*.roboform.eu/*'] } }"

    /// The Chrome Web Store identifier of Proton Pass, derived from the key below.
    private static let protonPassIdentifier = "ghmbeldphafepmbegfdlkpapadhbakde"

    private static let protonPassPublicKey = """
        MIIBIjANBgkqhkiG9w0BAQEFAAOCAQ8AMIIBCgKCAQEAiZt8pKnvrDkvOuKzjfj1TtrPc0lwlUc/pvAOAoLmtQ9i5IdVisA7m4zqLKFONapyI3\
        FWPsThpGRteYpLSgIf0LY8E2TGCHRDobYMLagS7OAbVySapvYCqj4LBQ7EOSYNVOEOUgyTAWqDB4udB6vgQXkRV6f2n2hAsAvrkutW1U4Unov\
        g1zksp24bOTwyOxM5rJ6vbqGVzuhiblqaOpinmN+TQ53+8xCmVduWrQCMO3I+/hOPmw6S9nPMFj1Wsc+qIsNMCLT8kEGRGa51gw7ZK7TaYQ1MG\
        B/O+lbUjcL5bjYYvcYXA7bL3Ol8vhSLN5yhhxox9w19O/+bwoyib4OAHQIDAQAB
        """

    /// The Chrome Web Store identifier of Bitwarden, derived from the key below.
    private static let bitwardenIdentifier = "nngceckbapebfimnlniiiahkandclblb"

    private static let bitwardenPublicKey = """
        MIIBIjANBgkqhkiG9w0BAQEFAAOCAQ8AMIIBCgKCAQEAmqKbvreshyXRuN2gikeR1idqR6KL0Di89JZcMyD4bjJRZVmQO7aznSGSALIHzS\
        AUGYocUYBNDOP5QAhImxXyQ1qG8+goXs93v9GzrNJETdVuCEhqBggC4/DFabryJZDiKvZ2Jl0DM7MsWdoybZPwrj70V3aJ/nVNOMkf868sc\
        NTMliwitCqqjT5baTANsG0DkZWQExD4lSXzSZHH9MEO8q0iZ7RRlNuGRBAkZgNV8FwZRsPKm/rwQ9dy3VpgLcmLp5GiMt+kAEncqKAkuRYn\
        hVXXBsKqIyYTMjHSLkLnpfFySyOPLBdS617i/PGNiP/MT6Xy6z//v5NozUgaAZ4gJQIDAQAB
        """

    /// A manifest literal recognized as Proton Pass, with the given `key` field.
    private static func protonPassManifest(key: String?) -> String {
        let keyField = key.map { ", key: '\($0)'" } ?? ""
        return "{ externally_connectable: { matches: ['https://account.proton.me/*', 'https://pass.proton.me/*'] }\(keyField) }"
    }

    /// What an extension page has for making requests and a bare `JSContext` lacks: `fetch`, which
    /// records its calls in `fetchCalls` and returns `fakeFetchReturnValue`, a promise of `fakeResponse`;
    /// `URL` with `searchParams` and `Request`, enough for the URLs the tests use; `atob`; and
    /// `crypto.subtle.digest`, which computes a real SHA-256. `runtime.id` reports `webKitIdentifier`.
    private func installFakeFeatureFlagsNetwork() throws {
        let sha256: @convention(block) ([Int]) -> [Int] = { bytes in
            SHA256.hash(data: Data(bytes.map { UInt8($0) })).map { Int($0) }
        }
        let decodeBase64: @convention(block) (String) -> JSValue = { string in
            let context = JSContext.current()!
            guard let data = Data(base64Encoded: string) else {
                context.exception = JSValue(newErrorFromMessage: "The string is not correctly encoded.", in: context)
                return JSValue(undefinedIn: context)
            }
            return JSValue(object: String(data.map { Character(UnicodeScalar($0)) }), in: context)
        }
        context.setObject(sha256, forKeyedSubscript: "__sha256" as NSString)
        context.setObject(decodeBase64, forKeyedSubscript: "atob" as NSString)

        context.evaluateScript("""
        chrome.runtime.id = '\(Self.webKitIdentifier)';

        globalThis.crypto = {
            subtle: {
                digest: function(algorithm, data) {
                    if (algorithm !== 'SHA-256') {
                        return Promise.reject(new Error('Unsupported algorithm ' + algorithm));
                    }
                    var bytes = Array.prototype.slice.call(new Uint8Array(data.buffer || data));
                    return Promise.resolve(new Uint8Array(__sha256(bytes)).buffer);
                }
            }
        };

        globalThis.URL = function(input, base) {
            var href = String(input instanceof URL ? input.href : input);
            if (href.indexOf('://') === -1) {
                throw new TypeError('Invalid URL: ' + href);
            }
            var queryStart = href.indexOf('?');
            var withoutQuery = queryStart === -1 ? href : href.slice(0, queryStart);
            var pairs = queryStart === -1 ? [] : href.slice(queryStart + 1).split('&').map(function(pair) {
                var separator = pair.indexOf('=');
                return [decodeURIComponent(pair.slice(0, separator)), decodeURIComponent(pair.slice(separator + 1))];
            });
            var pathStart = withoutQuery.indexOf('/', withoutQuery.indexOf('://') + 3);
            this.pathname = pathStart === -1 ? '/' : withoutQuery.slice(pathStart);
            this.searchParams = {
                get: function(name) {
                    var pair = pairs.find(function(pair) { return pair[0] === name; });
                    return pair ? pair[1] : null;
                },
                set: function(name, value) {
                    var pair = pairs.find(function(pair) { return pair[0] === name; });
                    if (pair) { pair[1] = String(value); } else { pairs.push([name, String(value)]); }
                }
            };
            Object.defineProperty(this, 'href', {
                get: function() {
                    var query = pairs.map(function(pair) {
                        return encodeURIComponent(pair[0]) + '=' + encodeURIComponent(pair[1]);
                    }).join('&');
                    return withoutQuery + (query ? '?' + query : '');
                }
            });
        };
        URL.prototype.toString = function() { return this.href; };

        globalThis.Request = function(input, init) {
            var source = input instanceof Request ? input : {};
            init = init || {};
            this.url = input instanceof Request ? input.url : String(input);
            this.method = init.method || source.method || 'GET';
            this.headers = init.headers || source.headers || {};
        };

        var fetchCalls = [];
        var fakeResponse = { ok: true };
        var fakeFetchReturnValue = Promise.resolve(fakeResponse);
        var fakeFetch = function(input, init) {
            fetchCalls.push({ input: input, init: init });
            return fakeFetchReturnValue;
        };
        globalThis.fetch = fakeFetch;
        """)
        try assertNoExceptions()
    }

    /// A `webNavigation.onCommitted` that keeps its listeners in `commitListeners`, like WebKit's.
    private func installFakeOnCommitted() throws {
        context.evaluateScript("""
        var commitListeners = [];
        var commitFilters = [];
        chrome.webNavigation.onCommitted = {
            addListener: function(listener, filter) {
                commitListeners.push(listener);
                commitFilters.push(filter);
            },
            removeListener: function(listener) {
                commitListeners = commitListeners.filter(function(item) { return item !== listener; });
            },
            hasListener: function(listener) { return commitListeners.indexOf(listener) !== -1; }
        };
        """)
        try assertNoExceptions()
    }

    /// Registers `recordCommit` for `example.com`, which collects the details it gets in `committed`.
    private func addRecordingCommitListener() throws {
        context.evaluateScript("""
        var committed = [];
        function recordCommit(details) { committed.push(details); }
        chrome.webNavigation.onCommitted.addListener(recordCommit, { url: [{ hostEquals: 'example.com' }] });
        """)
        try assertNoExceptions()
    }

    /// Calls every `onCommitted` listener with each of `details`, JavaScript object literals, as WebKit does.
    private func fireCommits(_ details: String...) {
        for literal in details {
            context.evaluateScript("commitListeners.forEach(function(listener) { listener(\(literal)); });")
        }
    }

    /// Gives the page the manifest `literal`, a JavaScript object literal.
    private func declareManifest(_ literal: String) throws {
        context.evaluateScript("chrome.runtime.getManifest = function() { return \(literal); };")
        try assertNoExceptions()
    }

    /// A page whose app keeps the `chrome.privacy.services` settings: `privacyState` holds what `get`
    /// answers per setting, `set` and `clear` update it the way the app does for the only extension, and
    /// `privacyRequests` collects what the script posted. With `refusesSet`, every `set` is rejected.
    private func installFakePrivacyHandler(refusesSet: Bool = false) throws {
        context.evaluateScript("""
        var privacyRequests = [];
        var privacyState = {};
        var webkit = { messageHandlers: {
            "\(WebExtensionAPIStubScript.privacyMessageHandlerName)": {
                postMessage: function(payload) {
                    privacyRequests.push(payload);
                    if (payload.action === 'get') {
                        return Promise.resolve(privacyState[payload.setting]
                            || { value: true, levelOfControl: 'controllable_by_this_extension' });
                    }
                    if (payload.action === 'set') {
                        if (\(refusesSet)) {
                            return Promise.reject(new Error("The extension can't control this setting"));
                        }
                        privacyState[payload.setting] = { value: payload.value, levelOfControl: 'controlled_by_this_extension' };
                        return Promise.resolve(null);
                    }
                    delete privacyState[payload.setting];
                    return Promise.resolve(null);
                }
            }
        } };
        """)
        try assertNoExceptions()
    }

    /// A page whose app answers about app permissions: `appGranted` holds what the extension holds,
    /// `request` grants, `remove` takes back, and `appRequests` collects what the script posted. With
    /// `fails`, every message is rejected.
    private func installFakePermissionsHandler(granted: [String] = [], fails: Bool = false) throws {
        let grantedList = granted.map { "'\($0)'" }.joined(separator: ", ")
        context.evaluateScript("""
        var appRequests = [];
        var appPreparations = [];
        var appCancellations = [];
        var appGranted = [\(grantedList)];
        var webkit = { messageHandlers: {
            "\(WebExtensionAPIStubScript.permissionsMessageHandlerName)": {
                postMessage: function(payload) {
                    if (payload.action === 'prepareRequest') {
                        appPreparations.push(payload);
                        return Promise.resolve(\(fails) ? null : 'reservation');
                    }
                    if (payload.action === 'cancelRequest') {
                        appCancellations.push(payload);
                        return Promise.resolve(true);
                    }
                    appRequests.push(payload);
                    if (\(fails)) {
                        return Promise.reject(new Error('nope'));
                    }
                    if (payload.action === 'getAll') {
                        return Promise.resolve(appGranted.slice());
                    }
                    var names = payload.permissions;
                    if (payload.action === 'request') {
                        names.forEach(function(name) { if (appGranted.indexOf(name) === -1) { appGranted.push(name); } });
                        return Promise.resolve(true);
                    }
                    if (payload.action === 'remove') {
                        appGranted = appGranted.filter(function(name) { return names.indexOf(name) === -1; });
                        return Promise.resolve(true);
                    }
                    return Promise.resolve(names.every(function(name) { return appGranted.indexOf(name) !== -1; }));
                }
            }
        } };
        """)
        try assertNoExceptions()
    }

    /// A frame inside a website, whose `runtime.sendMessage` collects what it sent in `sentMessages`
    /// and answers `reply`, a JavaScript expression. `nativeOpenPopupCalls` counts calls that reach
    /// WebKit's own `openPopup`.
    /// An extension page at `webkit-extension://abc/` whose WebKit `tabs.getCurrent` answers `nativeAnswer`
    /// through a promise or a callback, an expression evaluated now that a test can replace later. `isTopFrame` decides whether the page is
    /// a top-level frame or a frame inside another page.
    private func installFakeGetCurrent(answer: String, isTopFrame: Bool) throws {
        context.evaluateScript("""
        var location = {
            href: "webkit-extension://abc/popup.html", protocol: "webkit-extension:", host: "abc", pathname: "/popup.html"
        };
        var top = \(isTopFrame ? "globalThis" : "{}");
        var nativeAnswer = \(answer);
        chrome.tabs.getCurrent = function(callback) {
            if (typeof callback === "function") {
                Promise.resolve().then(function() { callback(nativeAnswer); });
                return undefined;
            }
            return Promise.resolve(nativeAnswer);
        };
        """)
        try assertNoExceptions()
    }

    /// WebKit's namespace with `alarms`, exposed as both `chrome` and `browser`, in a frame whose top
    /// frame is `top`.
    private func installNamespaceWithAlarms(top: String) throws {
        context.evaluateScript("""
        chrome.alarms = { create: function() {} };
        var originalAlarms = chrome.alarms;
        globalThis.browser = chrome;
        var top = \(top);
        """)
        try assertNoExceptions()
    }

    private func installFakeRelaySender(reply: String) throws {
        context.evaluateScript("""
        var sentMessages = [];
        var nativeOpenPopupCalls = 0;
        chrome.runtime.sendMessage = function(message) {
            sentMessages.push(message);
            return Promise.resolve(\(reply));
        };
        chrome.action = { openPopup: function() { nativeOpenPopupCalls += 1; } };
        var top = {};
        """)
        try assertNoExceptions()
    }

    /// The extension's background page, with WebKit's `runtime.onMessage` reduced to a listener list
    /// in `registered`. `dispatch` delivers a message to every listener the way WebKit does and returns
    /// their responses and whether one kept the channel open. `openPopupCalls` collects the options
    /// WebKit's own `openPopup` was called with; with `openPopupError` it rejects with that message.
    private func installFakeBackgroundPage(openPopupError: String? = nil) throws {
        let openPopupResult = openPopupError.map { "Promise.reject(new Error(\"\($0)\"))" } ?? "Promise.resolve()"
        context.evaluateScript("""
        var location = { protocol: "webkit-extension:", pathname: "/background.html" };
        chrome.runtime.id = "extension";
        chrome.runtime.getManifest = function() { return { background: { page: "background.html" } }; };
        var registered = [];
        chrome.runtime.onMessage = {
            addListener: function(listener) { registered.push(listener); },
            removeListener: function(listener) {
                var index = registered.indexOf(listener);
                if (index !== -1) { registered.splice(index, 1); }
            },
            hasListener: function(listener) { return registered.indexOf(listener) !== -1; }
        };
        function dispatch(message, sender) {
            var outcome = { responses: [], keepsChannelOpen: false };
            registered.slice().forEach(function(listener) {
                var result = listener(message, sender, function(response) { outcome.responses.push(response); });
                if (result === true) { outcome.keepsChannelOpen = true; }
            });
            return outcome;
        }
        var openPopupCalls = [];
        chrome.action = { openPopup: function(options) { openPopupCalls.push(options); return \(openPopupResult); } };
        """)
        try assertNoExceptions()
    }

    /// Runs a `chrome.permissions` call and leaves its settled value in `permissionsResult`.
    private func evaluatePermissionsCall(_ script: String, file: StaticString = #filePath, line: UInt = #line) throws {
        context.evaluateScript("""
        var permissionsResult = 'pending';
        (\(script)).then(function(result) { permissionsResult = result; });
        """)
        try assertNoExceptions(file: file, line: line)
    }

    /// A page with the report handler WebKit adds once the app registers it, and the compatibility
    /// script the stubs report through. `reports` collects what reaches the handler.
    private func installFakeReporting() throws {
        context.evaluateScript("""
        var reports = [];
        var listeners = {};
        var webkit = { messageHandlers: {
            "\(WebExtensionAPICompatibilityScript.messageHandlerName)": {
                postMessage: function(payload) { reports.push(payload); }
            }
        } };
        globalThis.addEventListener = function(type, listener) { listeners[type] = listener; };
        """)
        context.evaluateScript(WebExtensionAPICompatibilityScript.source)
        try assertNoExceptions()
    }

    private func assertReports(_ json: String, file: StaticString = #filePath, line: UInt = #line) throws {
        let escaped = json.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "'", with: "\\'")
        try assertTrue("JSON.stringify(reports) === '\(escaped)'", file: file, line: line)
    }

    /// A page whose host answers `chrome.idle.queryState` through the idle message handler: it
    /// resolves with `idleReply` (read at call time, so a test can change it) or rejects, and
    /// `idleRequests` collects what the script posted.
    private func installFakeIdleHandler(reply: String, fails: Bool = false) throws {
        context.evaluateScript("""
        var idleRequests = [];
        var idleReply = "\(reply)";
        var webkit = { messageHandlers: {
            "\(WebExtensionAPIStubScript.idleMessageHandlerName)": {
                postMessage: function(payload) {
                    idleRequests.push(payload);
                    return \(fails ? "Promise.reject(new Error('nope'))" : "Promise.resolve(idleReply)");
                }
            }
        } };
        """)
        try assertNoExceptions()
    }

    /// `setInterval` and `clearInterval` that park the poll for the test to fire.
    /// `chrome.runtime.connectNative` hands out ports that record whether they were disconnected.
    /// `fireDisconnect()` plays the other side closing a port. `connectedHosts` lists the hosts asked
    /// for, and `openedPorts` the ports handed out. `connectIncomingPort()` plays another page
    /// connecting to this one through `runtime.onConnect`, and returns the port.
    private func installFakeNativePorts() throws {
        context.evaluateScript("""
        function makeFakePort() {
            var disconnectListeners = [];
            var port = {
                disconnected: false,
                disconnect: function() { this.disconnected = true; },
                onDisconnect: { addListener: function(listener) { disconnectListeners.push(listener); } },
                fireDisconnect: function() { disconnectListeners.forEach(function(listener) { listener(port); }); }
            };
            return port;
        }
        var connectedHosts = [];
        var openedPorts = [];
        chrome.runtime.connectNative = function(host) {
            connectedHosts.push(host);
            var port = makeFakePort();
            openedPorts.push(port);
            return port;
        };
        var connectListeners = [];
        chrome.runtime.onConnect = { addListener: function(listener) { connectListeners.push(listener); } };
        function connectIncomingPort() {
            var port = makeFakePort();
            connectListeners.forEach(function(listener) { listener(port); });
            return port;
        }
        """)
        try assertNoExceptions()
    }

    /// A page of the extension other than its background page, like its action popup, with fake
    /// intervals. `chrome.runtime.connect` records its arguments in `connectCalls` and hands out fake
    /// ports, listed in `connectedPorts`. `chrome.runtime.sendMessage` records into `sentMessages` and
    /// rejects, as WebKit does when no page receives the message.
    private func installFakeExtensionPagePorts() throws {
        try installFakeBackgroundPage()
        try installFakeNativePorts()
        try installFakeIntervals()
        context.evaluateScript("""
        location.pathname = '/popup.html';
        var connectCalls = [];
        var connectedPorts = [];
        chrome.runtime.connect = function() {
            connectCalls.push(Array.prototype.slice.call(arguments));
            var port = makeFakePort();
            connectedPorts.push(port);
            return port;
        };
        var sentMessages = [];
        chrome.runtime.sendMessage = function(message) {
            sentMessages.push(message);
            return Promise.reject(new Error("Could not establish connection. Receiving end does not exist."));
        };
        """)
        try assertNoExceptions()
    }

    private func installFakeIntervals() throws {
        let scheduleInterval: @convention(block) (JSValue, Double) -> Int = { [weak self] callback, delay in
            self?.scheduledIntervals.append(ScheduledTimer(callback: callback, delay: delay))
            return self?.scheduledIntervals.count ?? 0
        }
        let clearInterval: @convention(block) (JSValue) -> Void = { [weak self] _ in
            self?.context.evaluateScript("clearedIntervals.push(true);")
        }
        context.setObject(scheduleInterval, forKeyedSubscript: "setInterval" as NSString)
        context.setObject(clearInterval, forKeyedSubscript: "clearInterval" as NSString)
        context.evaluateScript("var clearedIntervals = [];")
        try assertNoExceptions()
    }

    private func firePolls() {
        scheduledIntervals.forEach { $0.callback.call(withArguments: []) }
    }

    private func fireScheduledTimers() {
        let timers = scheduledTimers
        scheduledTimers = []
        timers.forEach { $0.callback.call(withArguments: []) }
    }

    private func evaluateStubScript() throws {
        context.evaluateScript(WebExtensionAPIStubScript.source)
        try assertNoExceptions()
    }

    private func assertTrue(_ script: String, file: StaticString = #filePath, line: UInt = #line) throws {
        let value = context.evaluateScript(script)
        try assertNoExceptions(file: file, line: line)
        XCTAssertEqual(value?.toBool(), true, script, file: file, line: line)
    }

    private func assertNoExceptions(file: StaticString = #filePath, line: UInt = #line) throws {
        XCTAssertTrue(exceptions.isEmpty, "Unexpected JavaScript exceptions: \(exceptions)", file: file, line: line)
    }
}
