//
//  UnifiedToggleInputUITests.swift
//  DuckDuckGo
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
import UITestingSupport

final class UnifiedToggleInputUITests: UITestCase {

    override var additionalLaunchProfile: [String: Any] {
        [
            "internalUser": false,
            // AppStateReset does not clear this shared setting between tests or retries.
            "duckAI.searchInput": false,
        ]
    }

    private enum AIFeatureMode {
        case searchOnly
        case searchAndDuckAI

        var pickerIdentifier: String {
            switch self {
            case .searchOnly: "Settings.AIFeatures.Picker.SearchOnly"
            case .searchAndDuckAI: "Settings.AIFeatures.Picker.SearchAndDuckAI"
            }
        }
    }

    private let longURL = "https://en.wikipedia.org/wiki/Llanfairpwllgwyngyllgogerychwyrndrobwllllantysiliogogogoch"
    private let privacyTestPagesURL = "https://privacy-test-pages.site"
    private let spoofingPageURL = "https://privacy-test-pages.site/security/address-bar-spoofing/index.html"
    private let geolocationPageURL = "https://privacy-test-pages.site/features/geolocation.html"

    override var launchesAppInSetUp: Bool { false }

    override func setUpWithError() throws {
        try super.setUpWithError()
        try XCTSkipUnless(UIDevice.current.userInterfaceIdiom == .phone,
                          "The Maestro source flows are tagged iphone.")
    }

    // .maestro/unified_toggle_input/test_ai_chat_tab_header.yaml
    func testAIChatTabHeader() {
        launch(flags: chatTabFlags)
        openChatTab()

        assertTextVisible("Free Plan")
        assertTextVisible("Upgrade")
        assertTextNotVisible("Close tab")
        assertTextVisible("Recent chats")
        assertTextVisible("New")
        assertVisible("AIChat.Toolbar.Button.ModelChip")
        assertNotVisible("AddressBar.Button.DuckAI")

        tapText("Tab Switcher")
        let tabs = app.collectionViews["TabSwitcher.Collection.Tabs"]
        let duckAIChatTab = tabs.cells.buttons.matching(identifier: "TabSwitcher.Tab.Open")
            .matching(NSPredicate(format: "label == %@", "Open \"Duck.ai\" at "))
            .firstMatch
        XCTAssertTrue(
            duckAIChatTab.waitForHittableInAppWindow(in: app, timeout: UITestTimeouts.navigation),
            "Expected the Duck.ai chat tab card to be available in the tab switcher."
        )
    }

    // .maestro/unified_toggle_input/test_chat_tab_chevron_button.yaml
    func testChatTabChevronButton() {
        launch(flags: chatTabFlags.merging(["aiChatTabHomeButton": true], uniquingKeysWith: { _, latest in latest }),
               internalUser: true)
        tapOptionalText("Back")
        tapButton("Browser.OmniBar.Button.AIChat")
        tapOptionalText("New Chat")
        dismissChatOpenModals()

        assertTextVisible("Recent chats")
        assertVisible("AIChat.Toolbar.Button.ModelChip")
        assertVisible("AIChat.Header.Button.Chevron")
        assertTextNotVisible("Close tab")

        tapButton("AIChat.Header.Button.Chevron")
        XCTAssertTrue(textElement("Recent chats").waitForNonExistence(timeout: 10))
        assertNotVisible("AIChat.Toolbar.Button.ModelChip")
        assertNotVisible("AIChat.Header.Button.Chevron")
    }

    // .maestro/unified_toggle_input/test_chat_tab_model_picker.yaml
    func testChatTabModelPicker() {
        launch(flags: chatTabFlags)
        openChatTab()

        assertVisible("AIChat.Toolbar.Button.ModelChip")
    }

    // .maestro/unified_toggle_input/test_chat_tab_new_button.yaml
    func testChatTabNewButton() {
        launch(flags: chatTabFlags)
        openChatTab()

        assertTextNotVisible("Close tab")
        assertTextVisible("New")
        assertTextVisible("Recent chats")
    }

    // .maestro/unified_toggle_input/test_chat_tab_new_chat.yaml
    func testChatTabNewChat() {
        launch(flags: chatTabFlags)
        openChatTab()

        tapText("Recent chats")
        assertTextVisible("Chats")
        clearExistingChatsIfNeeded()
        assertTextVisible("No recent chats")
        assertTextVisible("New Chat")

        tapText("New Chat")
        assertTextVisible("Recent chats")
        assertVisible("AIChat.Toolbar.Button.ModelChip")
    }

    // .maestro/unified_toggle_input/test_chat_tab_send_prompt.yaml
    func testChatTabSendPrompt() {
        launch(flags: chatTabFlags)
        openChatTab()
        assertVisible("AIChat.Toolbar.Button.ModelChip")

        enterChatInput("What is a duck?")
        tapButton("AIChat.Toolbar.Button.Submit")
        acceptPromptConsentIfVisible()

        assertTextVisibleInChat("What is a duck?")
    }

    // .maestro/unified_toggle_input/test_chat_tab_toolbar_buttons.yaml
    func testChatTabToolbarButtons() {
        launch(flags: chatTabFlags)
        openChatTab()

        assertVisible("AIChat.Toolbar.Button.ModelChip")
        assertVisible("AIChat.Toolbar.Button.Reasoning")
        assertTextVisible("Tools")
        assertTextVisible("Attach")
    }

    // .maestro/unified_toggle_input/test_contextual_immediate_uti_manual_context_clears_after_navigation.yaml
    func testContextualImmediateManualContextClearsAfterNavigation() {
        launch(flags: contextualFlags(isImmediate: true, autoAttach: false), dismissChatModals: true)
        openURL(privacyTestPagesURL, expecting: "Privacy Test Pages")
        openContextualDuckAI()

        assertNotVisible("AIChat.ContextualSheet")
        assertVisible("AIChat.ContextChip.AttachedTitle")
        tapButton("AIChat.ContextChip.RemoveButton")
        assertNotVisible("AIChat.ContextChip.AttachedTitle")
        assertNotVisible("AIChat.ContextChip.Placeholder")

        attachCurrentPage()
        assertVisible("AIChat.ContextChip.AttachedTitle")
        tapButton("Browser.OmniBar.Button.AIChat")

        openURL(spoofingPageURL, expecting: "Address Bar Spoofing Pages")
        openContextualDuckAI()
        assertVisible("AIChat.ContextChip.AttachedTitle")
        assertNotVisible("AIChat.ContextChip.Placeholder")
    }

    // .maestro/unified_toggle_input/test_contextual_immediate_uti_manual_context_clears_after_post_submit_navigation.yaml
    func testContextualImmediateManualContextClearsAfterPostSubmitNavigation() {
        launch(flags: contextualFlags(isImmediate: true, autoAttach: false), dismissChatModals: true)
        openURL(privacyTestPagesURL, expecting: "Privacy Test Pages")
        openContextualDuckAI()
        assertNotVisible("AIChat.ContextualSheet")
        assertVisible("AIChat.ContextChip.AttachedTitle")

        enterChatInput("First contextual UTI prompt")
        tapButton("AIChat.Toolbar.Button.Submit")
        dismissChatOpenModals()
        assertVisible("AIChat.ContextualSheet")
        tapButton("AIChat.ContextualSheet.CloseButton")

        openURL(spoofingPageURL, expecting: "Address Bar Spoofing Pages")
        tapButton("Browser.OmniBar.Button.AIChat")
        assertVisible("AIChat.ContextualSheet")
        expandContextualInput()
        XCTAssertTrue(app.descendants(matching: .any)["AIChat.ContextChip.AttachedTitle"]
            .waitForNonExistence(timeout: 10))
        assertNotVisible("AIChat.ContextChip.Placeholder")
        tapText("Attach")
        assertTextVisible("Ask About Page")
    }

    // .maestro/unified_toggle_input/test_contextual_immediate_uti_pre_submit_context.yaml
    func testContextualImmediatePreSubmitContext() {
        launch(flags: contextualFlags(isImmediate: true, autoAttach: true), dismissChatModals: true)
        openURL(privacyTestPagesURL, expecting: "Privacy Test Pages")
        openContextualDuckAI()

        assertNotVisible("AIChat.ContextualSheet")
        assertVisible("summarize-page")
        assertVisible("AIChat.ContextChip.AttachedTitle")
        tapButton("AIChat.ContextChip.RemoveButton")
        assertNotVisible("AIChat.ContextChip.Placeholder")
        assertNotVisible("AIChat.ContextChip.AttachedTitle")
        tapButton("Browser.OmniBar.Button.AIChat")

        openURL(spoofingPageURL, expecting: "Address Bar Spoofing Pages")
        openContextualDuckAI()
        assertVisible("AIChat.ContextChip.AttachedTitle")

        enterChatInput("First contextual UTI prompt")
        tapButton("AIChat.Toolbar.Button.Submit")
        dismissChatOpenModals()
        assertVisible("AIChat.ContextualSheet")
        tapButton("AIChat.ContextualSheet.CloseButton")

        tapButton("Browser.OmniBar.Button.AIChat")
        assertVisible("AIChat.ContextualSheet")
        expandContextualInput()
        assertNotVisible("AIChat.ContextChip.AttachedTitle")
        assertNotVisible("AIChat.ContextChip.Placeholder")
        tapButton("AIChat.ContextualSheet.CloseButton")

        enterAddressBarText("https://example.com\r")
        let exampleTab = app.browserWindow.buttons.matching(
            NSPredicate(format: "label CONTAINS[c] %@", " at example.com"))
            .firstMatch
        XCTAssertTrue(exampleTab.waitForHittableInAppWindow(in: app, timeout: UITestTimeouts.navigation))
        XCTAssertTrue(app.webViews.firstMatch.waitForExistence(timeout: UITestTimeouts.navigation))
        tapButton("Browser.OmniBar.Button.AIChat")
        assertVisible("AIChat.ContextualSheet")
        expandContextualInput()
        assertVisible("AIChat.ContextChip.AttachedTitle")
    }

    // .maestro/unified_toggle_input/test_contextual_immediate_uti_pre_submit_toolbar.yaml
    func testContextualImmediatePreSubmitToolbar() {
        launch(flags: contextualFlags(isImmediate: true, autoAttach: false), dismissChatModals: true)
        openURL(privacyTestPagesURL, expecting: "Privacy Test Pages")
        openContextualDuckAI()

        assertNotVisible("AIChat.ContextualSheet")
        assertVisible("AIChat.Toolbar.Button.ModelChip")
        assertTextVisible("Attach")
        assertNotVisible("AIChat.ContextChip.Placeholder")
        assertVisible("AIChat.ContextChip.AttachedTitle")
        tapButton("AIChat.ContextChip.RemoveButton")
        assertNotVisible("AIChat.ContextChip.AttachedTitle")

        tapText("Attach")
        assertTextVisible("Add Image")
        assertTextVisible("Add File")
        assertTextVisible("Ask About Page")
        tapText("Ask About Page")
        assertVisible("AIChat.ContextChip.AttachedTitle")
        assertNotVisible("AIChat.ContextChip.Placeholder")
    }

    // .maestro/unified_toggle_input/test_contextual_web_uti_auto_attach_regression.yaml
    func testContextualWebUTIAutoAttachRegression() {
        launch(flags: contextualFlags(isImmediate: false, autoAttach: true), dismissChatModals: true)
        openURL(privacyTestPagesURL, expecting: "Privacy Test Pages")
        openContextualDuckAI()

        assertNotVisible("AIChat.ContextualSheet")
        assertVisible("AIChat.Toolbar.Button.Submit")
        enterChatInput("First contextual prompt")
        tapButton("AIChat.Toolbar.Button.Submit")
        dismissChatOpenModals()
        assertVisible("AIChat.ContextualSheet")
        assertTextVisibleInChat("First contextual prompt")
        tapButton("AIChat.ContextualSheet.CloseButton")

        openURL(spoofingPageURL, expecting: "Address Bar Spoofing Pages")
        tapButton("Browser.OmniBar.Button.AIChat")
        assertVisible("AIChat.ContextualSheet")
        expandContextualInput()
        assertVisible("AIChat.ContextChip.AttachedTitle")
        assertTextNotVisible("Attach Page Content")
    }

    // .maestro/unified_toggle_input/test_contextual_web_uti_manual_attach_regression.yaml
    func testContextualWebUTIManualAttachRegression() {
        launch(flags: contextualFlags(isImmediate: false, autoAttach: false), dismissChatModals: true)
        openURL(privacyTestPagesURL, expecting: "Privacy Test Pages")
        openContextualDuckAI()

        assertNotVisible("AIChat.ContextualSheet")
        assertNotVisible("AIChat.ContextChip.Placeholder")
        enterChatInput("First contextual prompt")
        tapButton("AIChat.Toolbar.Button.Submit")
        dismissChatOpenModals()
        assertVisible("AIChat.ContextualSheet")
        expandContextualInput()
        assertTextVisible("Attach")
        assertNotVisible("AIChat.ContextChip.Placeholder")
        tapButton("AIChat.ContextualSheet.CloseButton")

        openURL(spoofingPageURL, expecting: "Address Bar Spoofing Pages")
        tapButton("Browser.OmniBar.Button.AIChat")
        assertVisible("AIChat.ContextualSheet")
        expandContextualInput()
        assertNotVisible("AIChat.ContextChip.AttachedTitle")
        tapText("Attach")
        tapText("Ask About Page")
        assertVisible("AIChat.ContextChip.AttachedTitle")

        tapButton("AIChat.ContextualSheet.CloseButton")
        openURL(geolocationPageURL, expecting: "Geolocation")
        tapButton("Browser.OmniBar.Button.AIChat")
        assertVisible("AIChat.ContextualSheet")
        expandContextualInput()
        assertNotVisible("AIChat.ContextChip.AttachedTitle")
        assertNotVisible("AIChat.ContextChip.Placeholder")
        tapText("Attach")
        assertTextVisible("Ask About Page")
    }

    // .maestro/unified_toggle_input/test_enter_chat_from_web.yaml
    func testEnterChatFromWeb() {
        launch(flags: chatTabFlags, dismissChatModals: true)
        openURL(privacyTestPagesURL, expecting: "Privacy Test Pages")

        tapButton("Browser.Toolbar.Button.Menu")
        let duckAI = browsingMenuItem("Duck.ai")
        XCTAssertTrue(duckAI.waitForExistence(timeout: UITestTimeouts.navigation))
        duckAI.tapWhenHittable(in: app)
        dismissChatOpenModals()

        assertTextNotVisible("Close tab")
        assertTextVisible("Recent chats")
        assertTextVisible("Free Plan")
        assertVisible("AIChat.Toolbar.Button.ModelChip")
    }

    // .maestro/unified_toggle_input/test_search_only_website_active_ai_shortcut_prompt.yaml
    func testSearchOnlyWebsiteActiveAIShortcutPrompt() {
        launch(flags: ["aiChatTabHandoffImprovements": true, "contextualDuckAIMode": true],
               dismissChatModals: true)
        chooseAIFeature(.searchOnly)

        addressBarEntry.tapWhenHittable(in: app)
        assertNotVisible("AddressBar.Button.Search")
        assertNotVisible("AddressBar.Button.DuckAI")
        assertVisible("Browser.OmniBar.Button.AIChat")
        openFullDuckAIChat()
        assertTextVisible("Recent chats")
        assertVisible("AIChat.Toolbar.Button.ModelChip")
        tapButton("Browser.Toolbar.Button.TabSwitcher")
        tapText("New Tab")

        openURL(privacyTestPagesURL, expecting: "Privacy Test Pages")
        openContextualDuckAI()
        assertVisible("AIChat.Toolbar.Button.ModelChip")
        assertNotVisible("AIChat.ContextualSheet")
        tapButton("Browser.OmniBar.Button.AIChat")

        addressBarEntry.tapWhenHittable(in: app)
        assertNotVisible("AddressBar.Button.Search")
        assertNotVisible("AddressBar.Button.DuckAI")
        assertVisible("Browser.OmniBar.Button.AIChat")
        tapButton("Browser.OmniBar.Button.AIChat")
        dismissChatOpenModals()
        acceptPromptConsentIfVisible()
        assertTextVisible("Recent chats")
        assertVisible("AIChat.Toolbar.Button.ModelChip")
        assertNotVisible("AIChat.ContextualSheet")
        assertNoChatTextContaining("privacy-test-pages")

        reopenPrivacyTestPagesTab()
        app.assertPageContains("Privacy Test Pages")
        enterAddressBarText("https://example.com")
        XCTAssertEqual(addressBarEntry.value as? String, "https://example.com")
        tapButton("Browser.OmniBar.Button.AIChat")
        dismissChatOpenModals()
        acceptPromptConsentIfVisible()
        assertTextVisible("Recent chats")
        assertNotVisible("AIChat.ContextualSheet")
        assertChatTextContains("example.com")

        reopenPrivacyTestPagesTab()
        app.assertPageContains("Privacy Test Pages")
        clearSearchEntry()
        assertVisible("Browser.OmniBar.Button.AIChat")
        tapButton("Browser.OmniBar.Button.AIChat")
        dismissChatOpenModals()
        assertTextVisible("Recent chats")
        assertVisible("AIChat.Toolbar.Button.ModelChip")
        assertNotVisible("AIChat.ContextualSheet")

        reopenPrivacyTestPagesTab()
        app.assertPageContains("Privacy Test Pages")
        enterAddressBarText("What is a duck?")
        XCTAssertEqual(addressBarEntry.value as? String, "What is a duck?")
        tapButton("Browser.OmniBar.Button.AIChat")
        dismissChatOpenModals()
        acceptPromptConsentIfVisible()
        assertTextVisible("Recent chats")
        assertNotVisible("AIChat.ContextualSheet")
        assertTextVisibleInChat("What is a duck?")
    }

    // .maestro/unified_toggle_input/test_unified_input_search.yaml
    func testUnifiedInputSearch() {
        launch(dismissChatModals: true)
        chooseAIFeature(.searchAndDuckAI)
        addressBarEntry.tapWhenHittable(in: app)
        assertVisible("AddressBar.Button.DuckAI")
        tapButton("AddressBar.Button.Search")
        assertNotVisible("AIChat.Toolbar.Button.ModelChip")

        enterAddressBarText(privacyTestPagesURL + "\r")
        app.assertPageContains("Privacy Test Pages")
        assertNotVisible("AddressBar.Button.DuckAI")
        assertVisible("Browser.OmniBar.Button.AIChat")
    }

    // .maestro/unified_toggle_input/test_unified_input_toolbar_buttons.yaml
    func testUnifiedInputToolbarButtons() {
        launch(dismissChatModals: true)
        chooseAIFeature(.searchAndDuckAI)
        addressBarEntry.tapWhenHittable(in: app)
        assertVisible("AddressBar.Button.DuckAI")
        tapButton("AddressBar.Button.DuckAI")

        assertVisible("AIChat.Toolbar.Button.ModelChip")
        assertVisible("AIChat.Toolbar.Button.Reasoning")
        assertTextVisible("Tools")
        assertTextVisible("Attach")
    }

    // .maestro/unified_toggle_input/test_unified_toggle_input.yaml
    func testUnifiedToggleInput() {
        launch(dismissChatModals: true)
        chooseAIFeature(.searchAndDuckAI)
        addressBarEntry.tapWhenHittable(in: app)
        assertVisible("AddressBar.Button.DuckAI")
        assertVisible("AddressBar.Button.Search")

        tapButton("AddressBar.Button.DuckAI")
        assertVisible("AIChat.Toolbar.Button.ModelChip")
        tapButton("AddressBar.Button.Search")
        assertNotVisible("AIChat.Toolbar.Button.ModelChip")

        addressBarEntry.typeText("What is a tokamak?")
        XCTAssertEqual(addressBarEntry.value as? String, "What is a tokamak?")
        tapButton("AddressBar.Button.DuckAI")
        XCTAssertEqual(addressBarEntry.value as? String, "What is a tokamak?")
        assertVisible("AIChat.Toolbar.Button.ModelChip")
    }

    // .maestro/unified_toggle_input/test_uti_multiline_contextual.yaml
    func testUTIMultilineContextual() {
        launch(dismissChatModals: true)
        openURL(privacyTestPagesURL, expecting: "Privacy Test Pages")
        tapButton("Browser.Toolbar.Button.Menu")
        tapBrowsingMenuItem("Duck.ai")
        dismissChatOpenModals()

        assertVisible("AIChat.Toolbar.Button.ModelChip")
        assertNotVisible("AddressBar.Button.Search")
        assertNotVisible("AddressBar.Button.DuckAI")
        enterChatInput(longURL)
        assertVisible("AIChat.Toolbar.Button.ModelChip")
    }

    // .maestro/unified_toggle_input/test_uti_multiline_duck_ai_mode.yaml
    func testUTIMultilineDuckAIMode() {
        launch(dismissChatModals: true)
        chooseAIFeature(.searchAndDuckAI)
        addressBarEntry.tapWhenHittable(in: app)
        assertVisible("AddressBar.Button.DuckAI")
        tapButton("AddressBar.Button.DuckAI")
        assertVisible("AIChat.Toolbar.Button.ModelChip")
        addressBarEntry.typeText(longURL)

        assertTrueSearchEntryContains(longURL)
        assertVisible("AIChat.Toolbar.Button.ModelChip")
        app.dismissAddressBarEditing()
    }

    // .maestro/unified_toggle_input/test_uti_multiline_duck_ai_tab.yaml
    func testUTIMultilineDuckAITab() {
        launch(flags: chatTabFlags)
        openChatTab()
        assertVisible("AIChat.Toolbar.Button.ModelChip")
        chatInputEntry.tapWhenHittable(in: app)
        chatInputEntry.typeText(longURL)

        assertNotVisible("AddressBar.Button.Search")
        assertNotVisible("AddressBar.Button.DuckAI")
        assertTrueSearchEntryContains(longURL)
        assertVisible("AIChat.Toolbar.Button.ModelChip")
    }

    // .maestro/unified_toggle_input/test_uti_single_line_no_toggle.yaml
    func testUTISingleLineNoToggle() {
        launch(dismissChatModals: true)
        chooseAIFeature(.searchOnly)
        addressBarEntry.tapWhenHittable(in: app)

        assertNotVisible("AddressBar.Button.Search")
        assertNotVisible("AddressBar.Button.DuckAI")
        addressBarEntry.typeText(longURL)
        assertTrueSearchEntryContains(longURL)
        assertNotVisible("AIChat.Toolbar.Button.ModelChip")
        app.dismissAddressBarEditing()
    }

    // .maestro/unified_toggle_input/test_uti_single_line_search_mode.yaml
    func testUTISingleLineSearchMode() {
        launch(dismissChatModals: true)
        chooseAIFeature(.searchAndDuckAI)
        addressBarEntry.tapWhenHittable(in: app)
        assertVisible("AddressBar.Button.Search")
        assertVisible("AddressBar.Button.DuckAI")
        tapButton("AddressBar.Button.Search")
        addressBarEntry.typeText(longURL)

        assertNotVisible("AIChat.Toolbar.Button.ModelChip")
        assertTrueSearchEntryContains(longURL)
        app.dismissAddressBarEditing()
    }

    private func launch(flags: [String: Bool] = [:], internalUser: Bool? = nil, dismissChatModals: Bool = false) {
        var profile = flags.reduce(into: [String: Any]()) { result, flag in
            result["featureFlags.\(flag.key)"] = flag.value
        }
        if let internalUser {
            profile["internalUser"] = internalUser
        }
        if !profile.isEmpty {
            mergeLaunchProfile(profile)
        }
        app.launch()
        app.dismissLaunchKeyboard()
        if dismissChatModals {
            dismissChatOpenModals()
        }
    }

    private func openChatTab() {
        tapOptionalText("Back")
        tapButton("Browser.OmniBar.Button.AIChat")
        tapOptionalText("New Chat")
        dismissChatOpenModals()
        assertTextVisible("Recent chats")
    }

    private func openFullDuckAIChat() {
        tapButton("Browser.OmniBar.Button.AIChat")
        tapOptionalText("New Chat")
        dismissChatOpenModals()
        acceptPromptConsentIfVisible()
    }

    private func dismissChatOpenModals() {
        let chat = app.webViews.firstMatch
        tapIfVisible(chat.buttons["Agree and Continue"].firstMatch)
        for _ in 0..<2 {
            tapIfVisible(chat.buttons["×"].firstMatch)
        }
    }

    private func acceptPromptConsentIfVisible() {
        tapIfVisible(app.webViews.buttons["Agree"].firstMatch)
    }

    private func tapIfVisible(_ element: XCUIElement) {
        if element.waitForExistence(timeout: 1) {
            element.tapWhenHittable(in: app)
        }
    }

    private func openURL(_ url: String, expecting page: String) {
        enterAddressBarText("\(url)\r")
        assertPageContains(page)
    }

    private func assertPageContains(_ text: String) {
        let pageText = app.webViews.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", text)).firstMatch
        XCTAssertTrue(pageText.waitForExistence(timeout: UITestTimeouts.navigation),
                      "Expected page content containing '\(text)' to appear.")
    }

    private var addressBarEntry: XCUIElement {
        let addressEntry = searchEntryElements.matching(
            NSPredicate(format: "placeholderValue == %@", "Search or enter address"))
        return addressEntry.firstMatch.exists ? addressEntry.firstMatch : searchEntryElements.firstMatch
    }

    private var chatInputEntry: XCUIElement {
        let textView = app.textViews.matching(identifier: "searchEntry").firstMatch
        if textView.exists {
            return textView
        }

        let chatEntries = searchEntryElements.matching(
            NSPredicate(format: "placeholderValue == %@", "Ask anything privately")
        )
        if chatEntries.firstMatch.exists {
            return chatEntries.firstMatch
        }

        let hittableEntry = searchEntryElements.allElementsBoundByIndex.first {
            $0.isHittable && $0.placeholderValue != "Search or enter address"
        }
        return hittableEntry ?? chatEntries.firstMatch
    }

    private var searchEntryElements: XCUIElementQuery {
        app.descendants(matching: .any).matching(identifier: "searchEntry")
    }

    private func enterAddressBarText(_ text: String) {
        addressBarEntry.tapWhenHittable(in: app)
        addressBarEntry.typeText(text)
    }

    private func enterChatInput(_ text: String) {
        let inputEntry = chatInputEntry
        inputEntry.tapWhenHittable(in: app)
        inputEntry.typeText(text)
    }

    private func openContextualDuckAI() {
        tapButton("Browser.OmniBar.Button.AIChat")
        assertTextVisible("New Chat")
        assertTextVisible("Ask About Page")
        tapText("Ask About Page")
    }

    private func attachCurrentPage() {
        tapText("Attach")
        assertTextVisible("Ask About Page")
        tapText("Ask About Page")
    }

    private func expandContextualInput() {
        chatInputEntry.tapWhenHittable(in: app)
    }

    private func chooseAIFeature(_ mode: AIFeatureMode) {
        app.dismissAddressBarEditing()
        tapButton("Browser.Toolbar.Button.Menu")
        tapText("Settings")
        let row = app.staticTexts["AI Features"]
        app.swipeUpToReveal(row, timeout: UITestTimeouts.navigation)
        row.tapWhenHittable(in: app)
        let picker = app.descendants(matching: .any)[mode.pickerIdentifier]
        picker.tapWhenHittable(in: app)
        app.navigationBars["AI Features"].buttons["Settings"].tapWhenHittable(in: app)
        app.navigationBars["Settings"].buttons["Done"].tapWhenHittable(in: app)
        XCTAssertTrue(app.navigationBars["Settings"].waitForNonExistence(timeout: UITestTimeouts.navigation))
    }

    private var chatTabFlags: [String: Bool] {
        ["aiChatTabHandoffImprovements": true]
    }

    private func reopenPrivacyTestPagesTab() {
        app.openTabSwitcher()
        let tabs = app.collectionViews["TabSwitcher.Collection.Tabs"]
        let website = tabs.cells.matching(
            NSPredicate(format: "label CONTAINS %@", "privacy-test-pages.site"))
            .firstMatch
        tabs.swipeDown()
        website.buttons["TabSwitcher.Tab.Open"].tapWhenHittable(in: app)
    }

    private func clearExistingChatsIfNeeded() {
        guard !textElement("No recent chats").exists else { return }
        let deleteAllChats = app.buttons["Delete All Chats"]
        guard deleteAllChats.waitForExistence(timeout: UITestTimeouts.navigation) else { return }
        deleteAllChats.tapWhenHittable(in: app)
        let confirmDeleteAll = app.buttons["alert.forget-data.confirm"]
        XCTAssertTrue(confirmDeleteAll.waitForExistence(timeout: UITestTimeouts.navigation))
        if !confirmDeleteAll.isHittableInAppWindow(in: app) {
            app.swipeUp()
        }
        if confirmDeleteAll.label == "Slide To Delete All" {
            let start = confirmDeleteAll.coordinate(withNormalizedOffset: CGVector(dx: 0.06, dy: 0.5))
            let middle = confirmDeleteAll.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
            let end = confirmDeleteAll.coordinate(withNormalizedOffset: CGVector(dx: 0.96, dy: 0.5))
            start.press(forDuration: 0.1, thenDragTo: middle)
            XCTAssertTrue(confirmDeleteAll.exists)
            start.press(forDuration: 0.1, thenDragTo: end)
        } else {
            confirmDeleteAll.tapWhenHittable(in: app)
        }
        XCTAssertTrue(textElement("No recent chats").waitForExistence(timeout: UITestTimeouts.navigation))
    }

    private func clearSearchEntry() {
        addressBarEntry.tapWhenHittable(in: app)
        let currentValue = addressBarEntry.value as? String ?? ""
        if !currentValue.isEmpty {
            addressBarEntry.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: currentValue.count))
        }
        XCTAssertEqual(addressBarEntry.value as? String, "")
    }

    private func contextualFlags(isImmediate: Bool, autoAttach: Bool) -> [String: Bool] {
        [
            "contextualDuckAIMode": true,
            "aiChatContextualUnifiedToggleInput": isImmediate,
            "aiChatAutoAttachContextByDefault": autoAttach
        ]
    }

    private func tapButton(_ identifier: String,
                           file: StaticString = #filePath,
                           line: UInt = #line) {
        app.descendants(matching: .any)[identifier].tapWhenHittable(in: app, file: file, line: line)
    }

    private func tapBrowsingMenuItem(_ label: String,
                                     file: StaticString = #filePath,
                                     line: UInt = #line) {
        browsingMenuItem(label).tapWhenHittable(in: app, file: file, line: line)
    }

    private func browsingMenuItem(_ label: String) -> XCUIElement {
        let menu = app.descendants(matching: .any)["Browser.Menu.List"]
        return menu.descendants(matching: .any).matching(NSPredicate(format: "label == %@", label)).firstMatch
    }

    private func tapText(_ label: String,
                         file: StaticString = #filePath,
                         line: UInt = #line) {
        textElement(label).tapWhenHittable(in: app, file: file, line: line)
    }

    private func tapOptionalText(_ label: String) {
        tapIfVisible(textElement(label))
    }

    private func assertVisible(_ identifier: String,
                               file: StaticString = #filePath,
                               line: UInt = #line) {
        XCTAssertTrue(app.descendants(matching: .any)[identifier].waitForExistence(timeout: UITestTimeouts.navigation),
                      "Expected element \(identifier) to appear.", file: file, line: line)
    }

    private func assertNotVisible(_ identifier: String,
                                  file: StaticString = #filePath,
                                  line: UInt = #line) {
        XCTAssertFalse(app.descendants(matching: .any)[identifier].exists,
                       "Expected element \(identifier) to be absent.", file: file, line: line)
    }

    private func assertTextVisible(_ label: String,
                                   file: StaticString = #filePath,
                                   line: UInt = #line) {
        XCTAssertTrue(textElement(label).waitForExistence(timeout: UITestTimeouts.navigation),
                      "Expected text \(label) to appear.", file: file, line: line)
    }

    private func assertTextNotVisible(_ label: String,
                                      file: StaticString = #filePath,
                                      line: UInt = #line) {
        XCTAssertFalse(textElement(label).exists, "Expected text \(label) to be absent.", file: file, line: line)
    }

    private func assertTextVisibleInChat(_ text: String,
                                         file: StaticString = #filePath,
                                         line: UInt = #line) {
        XCTAssertTrue(app.webViews.staticTexts[text].waitForExistence(timeout: UITestTimeouts.navigation),
                      "Expected chat message \(text) to appear.", file: file, line: line)
    }

    private func assertChatTextContains(_ text: String,
                                        file: StaticString = #filePath,
                                        line: UInt = #line) {
        let matchingText = app.webViews.staticTexts.matching(NSPredicate(format: "label CONTAINS[c] %@", text)).firstMatch
        XCTAssertTrue(matchingText.waitForExistence(timeout: UITestTimeouts.navigation),
                      "Expected chat text containing \(text) to appear.", file: file, line: line)
    }

    private func assertNoChatTextContaining(_ text: String,
                                            file: StaticString = #filePath,
                                            line: UInt = #line) {
        let matchingText = app.webViews.staticTexts.matching(NSPredicate(format: "label CONTAINS[c] %@", text)).firstMatch
        XCTAssertFalse(matchingText.exists,
                       "Expected chat text containing \(text) to be absent.", file: file, line: line)
    }

    private func assertTrueSearchEntryContains(_ text: String,
                                               file: StaticString = #filePath,
                                               line: UInt = #line) {
        let entry = searchEntryElements.matching(NSPredicate(format: "value CONTAINS %@", text)).firstMatch
        XCTAssertTrue(entry.waitForExistence(timeout: UITestTimeouts.navigation),
                      "Expected search entry to contain \(text).", file: file, line: line)
    }

    private func textElement(_ label: String) -> XCUIElement {
        app.descendants(matching: .any).matching(NSPredicate(format: "label == %@", label)).firstMatch
    }
}
