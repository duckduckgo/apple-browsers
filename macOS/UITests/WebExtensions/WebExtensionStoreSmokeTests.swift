//
//  WebExtensionStoreSmokeTests.swift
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

import XCTest

/// Installs the Chrome Web Store's current version of each catalog extension and opens its popup, so the nightly
/// run shows when a new release of an extension stops working in the browser.
final class WebExtensionStoreSmokeTests: UITestCase {
    private struct StoreExtension {
        let name: String
        let storeID: String
        /// The catalog offers the extension only to internal users.
        let isInternalOnly: Bool
        /// The catalog leaves the extension out on older macOS versions.
        var minimumMacOSMajorVersion = 15
        /// The catalog leaves the extension out of the sandboxed App Store build.
        var isHiddenInAppStoreBuild = false
        /// The extension opens a popup from its toolbar button before the user finishes its onboarding.
        var hasPopupBeforeOnboarding = true
        /// Compatibility log entries, as `<kind> <api>`, that the current version is known to produce. Any other
        /// entry, except calls to our stubs, fails the test.
        var knownAPIGaps: Set<String> = []

        var storeURL: URL { URL(string: "https://chromewebstore.google.com/detail/\(storeID)")! }
    }

    private enum Constants {
        static let addToBrowserButtonTitle = "Add to DuckDuckGo"
        static let confirmInstallationButtonTitle = "Add Extension"
        static let consentRejectButtonTitle = "Reject all"
        static let toolbarButtonIdentifierPrefix = "NavigationBar.webExtensionButton"
        static let popupContentTimeout: TimeInterval = 15
        /// The browser downloads and unpacks the extension before it asks for confirmation.
        static let downloadTimeout: TimeInterval = 60
        static let compatibilityLogWindowTitle = "Extension Compatibility Log"
        static let compatibilityLogEntryKindIdentifier = "WebExtensionAPICompatibilityLog.entryKind"
        static let compatibilityLogEntryAPIIdentifier = "WebExtensionAPICompatibilityLog.entryAPI"
        static let compatibilityLogEntryCountIdentifier = "WebExtensionAPICompatibilityLog.entryCount"
        static let stubbedEntryPrefix = "stubbed "
        /// Extensions keep calling APIs for a moment after their popup appears.
        static let apiCallsSettleDelay: TimeInterval = 3
    }

    private static let bitwarden = StoreExtension(
        name: "Bitwarden",
        storeID: "nngceckbapebfimnlniiiahkandclblb",
        isInternalOnly: false,
        // The manifest asks for a permission WebKit doesn't know, reported at load time. Bitwarden only uses the
        // side panel for developer-build tools, so store users lose nothing (checked against 2026.11.2).
        knownAPIGaps: ["missing permission:sidePanel"]
    )
    private static let onePassword = StoreExtension(
        name: "1Password",
        storeID: "aeblfdkhhhdcdjpifhhbdiojplfjncoa",
        isInternalOnly: false,
        // Until the welcome tab it opens on install is completed, the toolbar button does nothing, as in Chrome.
        hasPopupBeforeOnboarding: false,
        knownAPIGaps: ["missing permission:management"]
    )
    private static let lastPass = StoreExtension(name: "LastPass", storeID: "hdokiejnpimakedhajhdlcegeplioahd", isInternalOnly: false)
    private static let iCloudPasswords = StoreExtension(
        name: "iCloud Passwords",
        storeID: "pejdijmoenmkgeppbflobdenhhabjlaj",
        isInternalOnly: false,
        minimumMacOSMajorVersion: 26,
        isHiddenInAppStoreBuild: true,
        knownAPIGaps: ["missing permission:declarativeContent"]
    )
    private static let protonPass = StoreExtension(name: "Proton Pass", storeID: "ghmbeldphafepmbegfdlkpapadhbakde", isInternalOnly: true)
    private static let dashlane = StoreExtension(name: "Dashlane", storeID: "fdjamakpfbbddfjaooikfcpapjohcfmg", isInternalOnly: true)
    private static let nordPass = StoreExtension(name: "NordPass", storeID: "eiaeiblijfjekdanodkjadfinkhbfgcd", isInternalOnly: true)
    private static let roboForm = StoreExtension(name: "RoboForm", storeID: "pnlccmojcmeohlpggmfnbbiapkmbliob", isInternalOnly: true)
    private static let darkReader = StoreExtension(name: "Dark Reader", storeID: "eimadpbcbfnmbkopoojfekhnkhdbieeh", isInternalOnly: true)

    override func setUpWithError() throws {
        try super.setUpWithError()
        guard #available(macOS 15.4, *) else {
            throw XCTSkip("Web extensions require macOS 15.4+")
        }

        app = XCUIApplication.setUp(featureFlags: ["webExtensions": true])
        app.enforceSingleWindow()
        uninstallAllExtensions()
        // The compatibility log covers only the running process, and an extension left over from an earlier test
        // logs entries when it loads. A relaunch without extensions starts the log empty.
        app.restart(forceTerminate: true)
        app.enforceSingleWindow()
    }

    override func tearDownWithError() throws {
        if let app, app.state == .runningForeground {
            uninstallAllExtensions()
        }
        try super.tearDownWithError()
    }

    func testBitwarden() throws { try smokeTest(Self.bitwarden) }
    func testOnePassword() throws { try smokeTest(Self.onePassword) }
    func testLastPass() throws { try smokeTest(Self.lastPass) }
    func testICloudPasswords() throws { try smokeTest(Self.iCloudPasswords) }
    func testProtonPass() throws { try smokeTest(Self.protonPass) }
    func testDashlane() throws { try smokeTest(Self.dashlane) }
    func testNordPass() throws { try smokeTest(Self.nordPass) }
    func testRoboForm() throws { try smokeTest(Self.roboForm) }
    func testDarkReader() throws { try smokeTest(Self.darkReader) }

    private func smokeTest(_ storeExtension: StoreExtension) throws {
        if storeExtension.isInternalOnly && ProcessInfo.processInfo.environment["INTERNAL_USER_MODE"] != "true" {
            throw XCTSkip("\(storeExtension.name) is in the catalog only for internal users")
        }
        let minimumVersion = OperatingSystemVersion(majorVersion: storeExtension.minimumMacOSMajorVersion, minorVersion: 0, patchVersion: 0)
        guard ProcessInfo.processInfo.isOperatingSystemAtLeast(minimumVersion) else {
            throw XCTSkip("\(storeExtension.name) is in the catalog only on macOS \(storeExtension.minimumMacOSMajorVersion) and later")
        }
        if storeExtension.isHiddenInAppStoreBuild && app.isSandboxed {
            throw XCTSkip("\(storeExtension.name) isn't in the App Store build's catalog")
        }
        install(storeExtension)

        if storeExtension.hasPopupBeforeOnboarding {
            toolbarButton(of: storeExtension).click()

            let popup = app.popovers.webViews.firstMatch
            XCTAssertTrue(popup.waitForExistence(timeout: UITests.Timeouts.elementExistence), "\(storeExtension.name) opened no popup")
            XCTAssertTrue(waitForContent(in: popup), "\(storeExtension.name)'s popup stayed empty")
        }

        let newGaps = apiGaps().filter { !$0.hasPrefix(Constants.stubbedEntryPrefix) && !storeExtension.knownAPIGaps.contains($0) }
        XCTAssertTrue(newGaps.isEmpty, "\(storeExtension.name) uses APIs the browser doesn't support: \(newGaps.sorted())")
    }

    /// Reads the Debug menu's compatibility log, which lists every unsupported API the extension touched since launch,
    /// as `<kind> <api>`.
    private func apiGaps() -> [String] {
        Thread.sleep(forTimeInterval: Constants.apiCallsSettleDelay)
        app.typeKey(.escape, modifierFlags: [])
        let webExtensionsMenu = app.debugMenu.menuItems["Web Extensions"].firstMatch
        app.debugMenu.clickAfterExistenceTestSucceeds()
        webExtensionsMenu.hoverAfterExistenceTestSucceeds()
        webExtensionsMenu.menuItems["Extension Compatibility Log…"].firstMatch.clickAfterExistenceTestSucceeds()

        let logWindow = app.windows[Constants.compatibilityLogWindowTitle]
        // The window reads the log in the background and shows the count once it has.
        let entryCount = logWindow.staticTexts[Constants.compatibilityLogEntryCountIdentifier]
        XCTAssertTrue(entryCount.waitForExistence(timeout: UITests.Timeouts.navigation), "The compatibility log didn't load")
        let kinds = texts(identifiedBy: Constants.compatibilityLogEntryKindIdentifier, in: logWindow)
        let apis = texts(identifiedBy: Constants.compatibilityLogEntryAPIIdentifier, in: logWindow)
        let entries = zip(kinds, apis).map { "\($0) \($1)" }
        XCTAssertEqual("\(entries.count) entries", text(of: entryCount), "Not every log entry could be read")
        XCTAssertEqual(kinds.count, apis.count, "Not every log entry could be read")

        let attachment = XCTAttachment(string: entries.joined(separator: "\n"))
        attachment.name = "API compatibility log"
        attachment.lifetime = .keepAlways
        add(attachment)
        return entries
    }

    private func texts(identifiedBy identifier: String, in window: XCUIElement) -> [String] {
        window.descendants(matching: .any).matching(identifier: identifier).allElementsBoundByIndex.map(text(of:))
    }

    /// Static texts carry their string in `value`; selectable ones may carry it in `label`.
    private func text(of element: XCUIElement) -> String {
        (element.value as? String).flatMap { $0.isEmpty ? nil : $0 } ?? element.label
    }

    private func install(_ storeExtension: StoreExtension) {
        app.addressBar.pasteURL(storeExtension.storeURL)

        let addButton = app.webViews.buttons[Constants.addToBrowserButtonTitle].firstMatch
        // The browser's cookie consent handling usually rejects it first, so the test clicks only if it hasn't.
        if !addButton.waitForExistence(timeout: UITests.Timeouts.navigation), consentRejectButton.exists {
            consentRejectButton.click()
        }
        XCTAssertTrue(
            addButton.waitForExistence(timeout: UITests.Timeouts.navigation),
            "The store page of \(storeExtension.name) shows no \"\(Constants.addToBrowserButtonTitle)\" button"
        )
        addButton.click()

        let confirmButton = app.buttons[Constants.confirmInstallationButtonTitle].firstMatch
        XCTAssertTrue(confirmButton.waitForExistence(timeout: Constants.downloadTimeout), "\(storeExtension.name) wasn't downloaded")
        confirmButton.click()
        XCTAssertTrue(toolbarButton(of: storeExtension).waitForExistence(timeout: UITests.Timeouts.navigation), "\(storeExtension.name) wasn't added")
        dismissAddedPopover()
    }

    private func toolbarButton(of storeExtension: StoreExtension) -> XCUIElement {
        app.buttons["\(Constants.toolbarButtonIdentifierPrefix).\(storeExtension.storeID)"]
    }

    /// Google sends visitors from some regions, such as the EU, to a cookie consent page before the store.
    private var consentRejectButton: XCUIElement {
        app.webViews.buttons[Constants.consentRejectButtonTitle].firstMatch
    }

    /// The "added" popover sits on the new toolbar button, so it goes before the test clicks that button. It also
    /// closes by itself after a few seconds, so a slow run may not see it at all.
    private func dismissAddedPopover() {
        let addedPopover = app.popovers.firstMatch
        guard addedPopover.waitForExistence(timeout: UITests.Timeouts.elementExistence) else { return }
        app.typeKey(.escape, modifierFlags: [])
        XCTAssertTrue(addedPopover.waitForNonExistence(timeout: UITests.Timeouts.elementExistence), "The added popover stayed open")
    }

    /// Extensions draw their popups differently, so any text, button or field counts as content.
    private func waitForContent(in webView: XCUIElement) -> Bool {
        let content = webView.descendants(matching: .any).matching(
            NSPredicate(format: "elementType IN %@", [XCUIElement.ElementType.staticText, .button, .textField, .secureTextField].map(\.rawValue))
        ).firstMatch
        return content.waitForExistence(timeout: Constants.popupContentTimeout)
    }

    private func uninstallAllExtensions() {
        // The debug menu's custom rows repeat the native items' labels, so each query takes the first match.
        let webExtensionsMenu = app.debugMenu.menuItems["Web Extensions"].firstMatch
        app.debugMenu.clickAfterExistenceTestSucceeds()
        webExtensionsMenu.hoverAfterExistenceTestSucceeds()
        webExtensionsMenu.menuItems["Uninstall all extensions"].firstMatch.clickAfterExistenceTestSucceeds()

        let anyToolbarButton = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", Constants.toolbarButtonIdentifierPrefix)).firstMatch
        XCTAssertTrue(anyToolbarButton.waitForNonExistence(timeout: UITests.Timeouts.elementExistence), "Extensions were still installed")
    }
}
