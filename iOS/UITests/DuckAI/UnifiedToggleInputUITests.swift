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
            // AppStateReset does not clear this shared setting between tests or retries.
            "duckAI.enabled": true,
            "duckAI.addressBar": true,
            "duckAI.browsingMenu": true,
            "duckAI.tabSwitcher": true,
            "duckAI.searchInput": false,
            "featureFlags.floatingUIiOS27": true,
            "featureFlags.duckAIAndInputLiquidGlass": true,
            // These source flows assert separate Tools and attachment controls.
            "featureFlags.unifiedToggleInputSimplifiedPromptBox": false,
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
    // The pinned Maestro URL is 404; use the live Geolocation page linked from the fixture home page.
    private let geolocationPageURL = "https://privacy-test-pages.site/features/geolocation.html"
    private let immediatePrompt = "First contextual UTI prompt"
    private let contextualPrompt = "First contextual prompt"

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

        assertVisible("AIChat.Header.Plan")
        XCTAssertEqual(app.staticTexts["AIChat.Header.Plan"].label, "Free Plan")
        assertVisible("AIChat.Header.Upgrade")
        XCTAssertEqual(app.staticTexts["AIChat.Header.Upgrade"].label, "Upgrade")
        assertNotVisible("AIChat.Header.Button.CloseTab")
        assertVisible("AIChat.Header.Button.RecentChats")
        assertVisible("AIChat.Header.Button.New")
        assertVisible("AIChat.Toolbar.Button.ModelChip")
        assertNotVisible("AddressBar.Button.DuckAI")

        tapButton("AIChat.Header.Button.TabSwitcher")
        // iOS 27 omits the UIBarButtonItem identifier for this symbol-only toolbar item; its hierarchy label is "Ai Chat 24".
        XCTAssertTrue(app.toolbars["Toolbar"].buttons["Ai Chat 24"]
            .waitForExistence(timeout: UITestTimeouts.navigation))
        app.assertTabCount(1)
        let duckAIChatTab = app.tabCell(at: 0).buttons["TabSwitcher.Tab.Open"]
        XCTAssertTrue(
            duckAIChatTab.waitForHittableInAppWindow(in: app, timeout: UITestTimeouts.navigation),
            "Expected the Duck.ai chat tab card to be available in the tab switcher."
        )
        XCTAssertTrue(duckAIChatTab.label.contains("Duck.ai"))
    }

    // .maestro/unified_toggle_input/test_chat_tab_chevron_button.yaml
    func testChatTabChevronButton() {
        launch(flags: chatTabFlags.merging(["aiChatTabHomeButton": true], uniquingKeysWith: { _, latest in latest }),
               internalUser: true)
        tapButton("Browser.OmniBar.Button.AIChat")
        tapIfVisible(app.buttons["AIChat.AddressBar.Menu.NewChat"])
        dismissChatOpenModals()

        assertVisible("AIChat.Header.Button.RecentChats")
        assertVisible("AIChat.Toolbar.Button.ModelChip")
        assertVisible("AIChat.Header.Button.Chevron")
        assertNotVisible("AIChat.Header.Button.CloseTab")

        tapButton("AIChat.Header.Button.Chevron")
        XCTAssertTrue(app.buttons["AIChat.Header.Button.RecentChats"].waitForNonExistence(timeout: 10))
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

        assertNotVisible("AIChat.Header.Button.CloseTab")
        assertVisible("AIChat.Header.Button.New")
        assertVisible("AIChat.Header.Button.RecentChats")
    }

    // .maestro/unified_toggle_input/test_chat_tab_new_chat.yaml
    func testChatTabNewChat() {
        var flags = chatTabFlags
        flags["aiChatNativeSidebar"] = true
        flags["aiChatNativeStorage"] = true
        flags["aiChatHistoryMultiselect"] = true
        flags["slideToDelete"] = false
        launch(flags: flags)
        openChatTab()

        tapButton("AIChat.Header.Button.RecentChats")
        XCTAssertTrue(app.navigationBars["Chats"].waitForExistence(timeout: UITestTimeouts.navigation))
        clearExistingChatsIfNeeded()
        assertVisible("AIChat.History.Empty")
        XCTAssertEqual(app.staticTexts["AIChat.History.Empty"].label, "No recent chats")
        assertVisible("AIChat.History.NewChat")

        tapButton("AIChat.History.NewChat")
        assertVisible("AIChat.Header.Button.RecentChats")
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

#if UNIFIED_TOGGLE_INPUT_OFF_SCHEDULED_FLOWS
    // .maestro/unified_toggle_input/test_chat_tab_stop_generating.yaml
    func testChatTabStopGenerating() throws {
        try requireUnscheduledFlowOptIn()
        launch(flags: chatTabFlags)
        openChatTab()
        assertVisible("AIChat.Toolbar.Button.ModelChip")

        let prompt = "Explain the life cycle of a duck in detail."
        enterChatInput(prompt)
        tapButton("AIChat.Toolbar.Button.Submit")
        acceptPromptConsentIfVisible()

        let stopGeneratingButton = app.buttons["Browser.OmniBar.Button.StopGenerating"]
        XCTAssertTrue(stopGeneratingButton.waitForExistence(timeout: 15))
        stopGeneratingButton.tapWhenHittable(in: app)
        XCTAssertTrue(stopGeneratingButton.waitForNonExistence(timeout: 10))
        assertTextVisibleInChat(prompt)
    }
#endif

    // .maestro/unified_toggle_input/test_chat_tab_toolbar_buttons.yaml
    func testChatTabToolbarButtons() {
        launch(flags: chatTabFlags)
        openChatTab()

        assertVisible("AIChat.Toolbar.Button.ModelChip")
        assertVisible("AIChat.Toolbar.Button.Reasoning")
        assertVisible("AIChat.Toolbar.Button.Tools")
        assertAttachmentButtonVisible()
    }

    // .maestro/unified_toggle_input/test_contextual_immediate_uti_manual_context_clears_after_navigation.yaml
    func testContextualImmediateManualContextClearsAfterNavigation() {
        mergeLaunchProfile(["debug.disableAnimations": true])
        launch(flags: contextualFlags(isImmediate: true, autoAttach: false), dismissChatModals: true)
        setAutomaticContextAttachmentEnabled(false)
        openURL(privacyTestPagesURL, expecting: "Privacy Test Pages")
        openContextualDuckAI()

        assertVisible("AIChat.Toolbar.Button.ModelChip")
        assertNotVisible("AIChat.ContextualSheet")
        assertVisible("AIChat.ContextChip.AttachedTitle")
        tapButton("AIChat.ContextChip.RemoveButton")
        assertNotVisible("AIChat.ContextChip.AttachedTitle")

        tapAttachmentButton()
        assertPageAttachmentActionVisible()
        tapButton("AIChat.AttachMenu.Page")
        assertVisible("AIChat.ContextChip.AttachedTitle")
        tapButton("Browser.OmniBar.Button.AIChat")

        openURL(spoofingPageURL, expecting: "Address Bar Spoofing Pages")
        openContextualDuckAI()
        assertVisible("AIChat.ContextChip.AttachedTitle")
    }

    // .maestro/unified_toggle_input/test_contextual_immediate_uti_manual_context_clears_after_post_submit_navigation.yaml
    func testContextualImmediateManualContextClearsAfterPostSubmitNavigation() {
        mergeLaunchProfile(["debug.disableAnimations": true])
        launch(flags: contextualFlags(isImmediate: true, autoAttach: false), dismissChatModals: true)
        setAutomaticContextAttachmentEnabled(false)
        openURL(privacyTestPagesURL, expecting: "Privacy Test Pages")
        openContextualDuckAI()
        assertVisible("AIChat.ContextChip.AttachedTitle")
        assertNotVisible("AIChat.ContextualSheet")

        enterContextualChatInput(immediatePrompt)
        tapButton("AIChat.Toolbar.Button.Submit")
        dismissChatOpenModals()
        assertVisible("AIChat.ContextualSheet")
        tapButton("AIChat.ContextualSheet.CloseButton")

        openURL(spoofingPageURL, expecting: "Address Bar Spoofing Pages")
        tapButton("Browser.OmniBar.Button.AIChat")
        assertVisible("AIChat.ContextualSheet")
        expandContextualInput()
        assertAttachmentButtonVisible()
        assertNotVisible("AIChat.ContextChip.AttachedTitle")
        tapAttachmentButton()
        assertPageAttachmentActionVisible()
    }

    // .maestro/unified_toggle_input/test_contextual_immediate_uti_pre_submit_context.yaml
    func testContextualImmediatePreSubmitContext() {
        mergeLaunchProfile(["debug.disableAnimations": true])
        launch(flags: contextualFlags(isImmediate: true, autoAttach: true), dismissChatModals: true)
        setAutomaticContextAttachmentEnabled(true)
        openURL(privacyTestPagesURL, expecting: "Privacy Test Pages")
        openContextualDuckAI()

        assertVisible("AIChat.Toolbar.Button.ModelChip")
        assertNotVisible("AIChat.ContextualSheet")
        assertVisible("summarize-page")
        assertVisible("AIChat.ContextChip.AttachedTitle")
        tapButton("AIChat.ContextChip.RemoveButton")
        assertNotVisible("AIChat.ContextChip.AttachedTitle")
        tapButton("Browser.OmniBar.Button.AIChat")

        openURL(spoofingPageURL, expecting: "Address Bar Spoofing Pages")
        openContextualDuckAI()
        assertVisible("AIChat.ContextChip.AttachedTitle")

        enterContextualChatInput(immediatePrompt)
        tapButton("AIChat.Toolbar.Button.Submit")
        dismissChatOpenModals()
        assertVisible("AIChat.ContextualSheet")
        tapButton("AIChat.ContextualSheet.CloseButton")

        tapButton("Browser.OmniBar.Button.AIChat")
        assertVisible("AIChat.ContextualSheet")
        expandContextualInput()
        assertAttachmentButtonVisible()
        assertNotVisible("AIChat.ContextChip.AttachedTitle")
        tapButton("AIChat.ContextualSheet.CloseButton")

        app.enterSearchText("https://example.com")
        XCTAssertEqual(app.searchEntry.value as? String, "https://example.com",
                       "Expected the omnibar to contain the URL before submitting it.")
        app.searchEntry.typeText("\r")
        XCTAssertTrue((app.searchEntry.value as? String)?.contains("example.com") == true,
                      "Expected the omnibar to show example.com after submitting the URL.")
        // This page-only sentence proves navigation before the main-window fallback below; it cannot come from an autocomplete suggestion or tab card.
        let exampleDomainBody = app.browserWindow.staticTexts.matching(
            NSPredicate(format: "label CONTAINS %@", "This domain is for use in documentation examples without needing permission.")
        ).firstMatch
        XCTAssertTrue(exampleDomainBody.waitForExistence(timeout: UITestTimeouts.navigation),
                      "Expected the example.com page body to appear in the browser window.")
        assertPageContains("Example Domain", allowMainWindowAccessibilityFallback: true)
        tapButton("Browser.OmniBar.Button.AIChat")
        assertVisible("AIChat.ContextualSheet")
        expandContextualInput()
        assertVisible("AIChat.ContextChip.AttachedTitle")
    }

    // .maestro/unified_toggle_input/test_contextual_immediate_uti_pre_submit_toolbar.yaml
    func testContextualImmediatePreSubmitToolbar() {
        launch(flags: contextualFlags(isImmediate: true, autoAttach: false), dismissChatModals: true)
        setAutomaticContextAttachmentEnabled(false)
        openURL(privacyTestPagesURL, expecting: "Privacy Test Pages")
        openContextualDuckAI()

        assertVisible("AIChat.Toolbar.Button.ModelChip")
        assertNotVisible("AIChat.ContextualSheet")
        assertAttachmentButtonVisible()
        assertVisible("AIChat.ContextChip.AttachedTitle")
        tapButton("AIChat.ContextChip.RemoveButton")
        assertNotVisible("AIChat.ContextChip.AttachedTitle")

        tapAttachmentButton()
        assertVisible("AIChat.AttachMenu.Image")
        assertVisible("AIChat.AttachMenu.File")
        assertPageAttachmentActionVisible()
        tapButton("AIChat.AttachMenu.Page")
        assertVisible("AIChat.ContextChip.AttachedTitle")
    }

    // .maestro/unified_toggle_input/test_contextual_web_uti_auto_attach_regression.yaml
    func testContextualWebUTIAutoAttachRegression() {
        launch(flags: contextualFlags(isImmediate: false, autoAttach: true), dismissChatModals: true)
        setAutomaticContextAttachmentEnabled(true)
        openURL(privacyTestPagesURL, expecting: "Privacy Test Pages")
        openContextualDuckAI()

        assertVisible("AIChat.Toolbar.Button.Submit")
        assertNotVisible("AIChat.ContextualSheet")
        enterContextualChatInput(contextualPrompt)
        tapButton("AIChat.Toolbar.Button.Submit")
        dismissChatOpenModals()
        assertVisible("AIChat.ContextualSheet")
        assertTextVisibleInChat(contextualPrompt)
        tapButton("AIChat.ContextualSheet.CloseButton")

        openURL(spoofingPageURL, expecting: "Address Bar Spoofing Pages")
        tapButton("Browser.OmniBar.Button.AIChat")
        assertVisible("AIChat.ContextualSheet")
        expandContextualInput()
        assertVisible("AIChat.ContextChip.AttachedTitle")
        let attachedPageTitle = app.staticTexts["AIChat.ContextChip.AttachedTitle"].label
        XCTAssertTrue(attachedPageTitle.contains("Address Bar Spoofing"),
                      "Expected auto-attach to update the visible page context to Address Bar Spoofing; got '\(attachedPageTitle)'.")
        // The visible Ask About Page quick action is the suggested chip; the page attachment menu action is separate.
        assertNotVisible("AIChat.ContextChip.Suggested")
    }

    // .maestro/unified_toggle_input/test_contextual_web_uti_manual_attach_regression.yaml
    func testContextualWebUTIManualAttachRegression() {
        mergeLaunchProfile(["debug.disableAnimations": true])
        launch(flags: contextualFlags(isImmediate: false, autoAttach: false), dismissChatModals: true)
        setAutomaticContextAttachmentEnabled(false)
        openURL(privacyTestPagesURL, expecting: "Privacy Test Pages")
        openContextualDuckAI()

        assertVisible("AIChat.ContextChip.AttachedTitle")
        assertNotVisible("AIChat.ContextualSheet")
        enterContextualChatInput(contextualPrompt)
        tapButton("AIChat.Toolbar.Button.Submit")
        dismissChatOpenModals()
        assertVisible("AIChat.ContextualSheet")
        expandContextualInput()
        assertAttachmentButtonVisible()
        assertNotVisible("AIChat.ContextChip.AttachedTitle")
        tapButton("AIChat.ContextualSheet.CloseButton")

        openURL(spoofingPageURL, expecting: "Address Bar Spoofing Pages")
        tapButton("Browser.OmniBar.Button.AIChat")
        assertVisible("AIChat.ContextualSheet")
        expandContextualInput()
        assertAttachmentButtonVisible()
        assertNotVisible("AIChat.ContextChip.AttachedTitle")
        tapAttachmentButton()
        tapButton("AIChat.AttachMenu.Page")
        XCTAssertTrue(app.descendants(matching: .any)["AIChat.ContextChip.AttachedTitle"]
            .waitForExistence(timeout: 10))

        tapButton("AIChat.ContextualSheet.CloseButton")
        app.enterSearchText("\(geolocationPageURL)\r")
        assertPageContains("Allowing geolocation permission will cause this page to pull latest location information")
        assertPageContains("Geolocation", allowMainWindowAccessibilityFallback: true)
        tapButton("Browser.OmniBar.Button.AIChat")
        assertVisible("AIChat.ContextualSheet")
        expandContextualInput()
        assertAttachmentButtonVisible()
        XCTAssertTrue(app.descendants(matching: .any)["AIChat.ContextChip.AttachedTitle"]
            .waitForNonExistence(timeout: 10))
        tapAttachmentButton()
        assertPageAttachmentActionVisible()
    }

    // .maestro/unified_toggle_input/test_enter_chat_from_web.yaml
    func testEnterChatFromWeb() {
        launch(flags: chatTabFlags, dismissChatModals: true)
        openURL(privacyTestPagesURL, expecting: "Privacy Test Pages")

        app.openBrowsingMenuItem("Browser.Menu.DuckAI")
        dismissChatOpenModals()

        assertNotVisible("AIChat.Header.Button.CloseTab")
        assertVisible("AIChat.Header.Button.RecentChats")
        assertVisible("AIChat.Header.Plan")
        XCTAssertEqual(app.staticTexts["AIChat.Header.Plan"].label, "Free Plan")
        assertVisible("AIChat.Toolbar.Button.ModelChip")
    }

    // .maestro/unified_toggle_input/test_search_only_website_active_ai_shortcut_prompt.yaml
    func testSearchOnlyWebsiteActiveAIShortcutPrompt() {
        launch(flags: ["aiChatTabHandoffImprovements": true,
                       "aiChatContextualFloatingInput": true,
                       "pageContextFeature": true,
                       "contextualDuckAIMode": true],
               dismissChatModals: true)
        chooseAIFeature(.searchOnly)

        app.searchEntry.tapWhenHittable(in: app)
        assertNotVisible("AddressBar.Button.Search")
        assertNotVisible("AddressBar.Button.DuckAI")
        assertVisible("Browser.OmniBar.Button.AIChat")
        openFullDuckAIChat()
        assertVisible("AIChat.Header.Button.RecentChats")
        assertVisible("AIChat.Toolbar.Button.ModelChip")
        tapButton("AIChat.Header.Button.TabSwitcher")
        let tabs = app.collectionViews["TabSwitcher.Collection.Tabs"]
        XCTAssertTrue(tabs.waitForExistence(timeout: UITestTimeouts.navigation))
        app.assertTabCount(1)
        let chatID = app.tabCell(at: 0).identifier
        // iOS 27 omits the UIBarButtonItem identifier for this symbol-only toolbar item; its hierarchy label is "Add 24".
        app.toolbars["Toolbar"].buttons["Add 24"].tapWhenHittable(in: app)
        assertVisible("searchEntry")

        openURL(privacyTestPagesURL, expecting: "Privacy Test Pages")
        app.openTabSwitcher()
        app.assertTabCount(2)
        let website = NSPredicate(format: "identifier BEGINSWITH %@ AND identifier != %@", "TabSwitcher.Tab.", chatID)
        let websiteID = tabs.cells.matching(website).element.identifier
        tapButton("TabSwitcher.Button.Done")
        openContextualDuckAI()
        assertVisible("AIChat.Toolbar.Button.ModelChip")
        assertNotVisible("AIChat.ContextualSheet")
        tapButton("Browser.OmniBar.Button.AIChat")

        app.searchEntry.tapWhenHittable(in: app)
        assertNotVisible("AddressBar.Button.Search")
        assertNotVisible("AddressBar.Button.DuckAI")
        assertVisible("Browser.OmniBar.Button.AIChat")
        tapButton("Browser.OmniBar.Button.AIChat")
        dismissChatOpenModals()
        acceptPromptConsentIfVisible()
        assertVisible("AIChat.Header.Button.RecentChats")
        assertVisible("AIChat.Toolbar.Button.ModelChip")
        assertNotVisible("AIChat.ContextualSheet")
        assertNoChatTextContaining("privacy-test-pages")

        reopenPrivacyTestPagesTab(identifier: websiteID)
        app.assertPageContains("Privacy Test Pages")
        app.enterSearchText("https://example.com")
        XCTAssertEqual(app.searchEntry.value as? String, "https://example.com")
        tapButton("Browser.OmniBar.Button.AIChat")
        dismissChatOpenModals()
        acceptPromptConsentIfVisible()
        assertVisible("AIChat.Header.Button.RecentChats")
        assertNotVisible("AIChat.ContextualSheet")
        assertChatTextContains("example.com")

        reopenPrivacyTestPagesTab(identifier: websiteID)
        app.assertPageContains("Privacy Test Pages")
        clearSearchEntry()
        assertVisible("Browser.OmniBar.Button.AIChat")
        tapButton("Browser.OmniBar.Button.AIChat")
        dismissChatOpenModals()
        assertVisible("AIChat.Header.Button.RecentChats")
        assertVisible("AIChat.Toolbar.Button.ModelChip")
        assertNotVisible("AIChat.ContextualSheet")

        reopenPrivacyTestPagesTab(identifier: websiteID)
        app.assertPageContains("Privacy Test Pages")
        enterAddressBarText("What is a duck?")
        XCTAssertEqual(app.searchEntry.value as? String, "What is a duck?")
        tapButton("Browser.OmniBar.Button.AIChat")
        dismissChatOpenModals()
        acceptPromptConsentIfVisible()
        assertVisible("AIChat.Header.Button.RecentChats")
        assertNotVisible("AIChat.ContextualSheet")
        assertTextVisibleInChat("What is a duck?")
    }

    // .maestro/unified_toggle_input/test_unified_input_search.yaml
    func testUnifiedInputSearch() {
        launch(dismissChatModals: true)
        chooseAIFeature(.searchAndDuckAI)
        app.searchEntry.tapWhenHittable(in: app)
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
        app.searchEntry.tapWhenHittable(in: app)
        assertVisible("AddressBar.Button.DuckAI")
        tapButton("AddressBar.Button.DuckAI")

        assertVisible("AIChat.Toolbar.Button.ModelChip")
        assertVisible("AIChat.Toolbar.Button.Reasoning")
        assertVisible("AIChat.Toolbar.Button.Tools")
        assertAttachmentButtonVisible()
    }

#if UNIFIED_TOGGLE_INPUT_OFF_SCHEDULED_FLOWS
    // .maestro/unified_toggle_input/test_unified_input_send_prompt.yaml
    func testUnifiedInputSendPrompt() throws {
        try requireUnscheduledFlowOptIn()
        mergeLaunchProfile(["settings.keyboard.onNewTab": false])
        launch(flags: ["aiChatTabHandoffImprovements": false], dismissChatModals: true)
        chooseAIFeature(.searchAndDuckAI)

        app.searchEntry.tapWhenHittable(in: app)
        assertVisible("AddressBar.Button.DuckAI")
        tapButton("AddressBar.Button.DuckAI")
        assertVisible("AIChat.Toolbar.Button.ModelChip")

        let prompt = "What is a duck?"
        chatInputEntry.typeText(prompt)
        assertTrueSearchEntryContains(prompt)
        tapButton("AIChat.Toolbar.Button.Submit")
        acceptPromptConsentIfVisible()

        // Match the source flow's Close tab layout rather than depending on remote rollout state.
        assertVisible("AIChat.Header.Button.CloseTab")
        assertNotVisible("AIChat.Header.Button.Chevron")
        assertVisible("AIChat.Header.Button.RecentChats")
        assertTextVisibleInChat(prompt)
    }
#endif

    // .maestro/unified_toggle_input/test_unified_toggle_input.yaml
    func testUnifiedToggleInput() {
        launch(dismissChatModals: true)
        chooseAIFeature(.searchAndDuckAI)
        app.searchEntry.tapWhenHittable(in: app)
        assertVisible("AddressBar.Button.DuckAI")
        assertVisible("AddressBar.Button.Search")

        tapButton("AddressBar.Button.DuckAI")
        assertVisible("AIChat.Toolbar.Button.ModelChip")
        tapButton("AddressBar.Button.Search")
        assertNotVisible("AIChat.Toolbar.Button.ModelChip")

        app.searchEntry.typeText("What is a tokamak?")
        XCTAssertEqual(app.searchEntry.value as? String, "What is a tokamak?")
        tapButton("AddressBar.Button.DuckAI")
        XCTAssertEqual(app.searchEntry.value as? String, "What is a tokamak?")
        assertVisible("AIChat.Toolbar.Button.ModelChip")
    }

    // .maestro/unified_toggle_input/test_uti_multiline_contextual.yaml
    func testUTIMultilineContextual() {
        launch(dismissChatModals: true)
        openURL(privacyTestPagesURL, expecting: "Privacy Test Pages")
        app.openBrowsingMenuItem("Browser.Menu.DuckAI")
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
        app.searchEntry.tapWhenHittable(in: app)
        assertVisible("AddressBar.Button.DuckAI")
        tapButton("AddressBar.Button.DuckAI")
        assertVisible("AIChat.Toolbar.Button.ModelChip")
        chatInputEntry.typeText(longURL)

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
        app.searchEntry.tapWhenHittable(in: app)

        assertNotVisible("AddressBar.Button.Search")
        assertNotVisible("AddressBar.Button.DuckAI")
        app.searchEntry.typeText(longURL)
        assertTrueSearchEntryContains(longURL)
        assertNotVisible("AIChat.Toolbar.Button.ModelChip")
        app.dismissAddressBarEditing()
    }

    // .maestro/unified_toggle_input/test_uti_single_line_search_mode.yaml
    func testUTISingleLineSearchMode() {
        launch(dismissChatModals: true)
        chooseAIFeature(.searchAndDuckAI)
        app.searchEntry.tapWhenHittable(in: app)
        assertVisible("AddressBar.Button.Search")
        assertVisible("AddressBar.Button.DuckAI")
        tapButton("AddressBar.Button.Search")
        app.searchEntry.typeText(longURL)

        assertNotVisible("AIChat.Toolbar.Button.ModelChip")
        assertTrueSearchEntryContains(longURL)
        app.dismissAddressBarEditing()
    }

    private func launch(flags: [String: Bool] = [:],
                        internalUser: Bool? = nil,
                        dismissChatModals: Bool = false) {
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
        tapButton("Browser.OmniBar.Button.AIChat")
        tapIfVisible(app.buttons["AIChat.AddressBar.Menu.NewChat"])
        dismissChatOpenModals()
        assertVisible("AIChat.Header.Button.RecentChats")
    }

    private func openFullDuckAIChat() {
        tapButton("Browser.OmniBar.Button.AIChat")
        tapIfVisible(app.buttons["AIChat.AddressBar.Menu.NewChat"])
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

#if UNIFIED_TOGGLE_INPUT_OFF_SCHEDULED_FLOWS
    private func requireUnscheduledFlowOptIn() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["UNIFIED_TOGGLE_INPUT_OFF_SCHEDULED_FLOWS"] == "1",
                          "This Maestro flow is intentionally off-schedule and requires an explicit local opt-in.")
    }
#endif

    private func tapIfVisible(_ element: XCUIElement) {
        if element.waitForExistence(timeout: 1) {
            element.tapWhenHittable(in: app)
        }
    }

    private func openURL(_ url: String, expecting page: String) {
        app.enterSearchText("\(url)\r")
        assertPageContains(page)
    }

    private func assertPageContains(_ text: String, allowMainWindowAccessibilityFallback: Bool = false) {
        let pageText: XCUIElement
        if allowMainWindowAccessibilityFallback {
            // The caller first verifies a unique page-body sentence; iOS 27 exposes the page label
            // under the main browser window instead of the WebView's static-text query.
            pageText = app.browserWindow.descendants(matching: .other)
                .matching(NSPredicate(format: "label == %@", text)).firstMatch
        } else {
            pageText = app.webViews.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", text)).firstMatch
        }
        let exists = pageText.waitForExistence(timeout: UITestTimeouts.navigation)
        if !exists {
            print("Omnibar state after navigation to '\(text)':\n\(app.searchEntry.debugDescription)")
            print("Keyboard state after navigation to '\(text)':\n\(app.keyboards.debugDescription)")
            print("Page content accessibility hierarchy for '\(text)':\n\(app.webViews.debugDescription)")
        }
        XCTAssertTrue(exists,
                      "Expected page content containing '\(text)' to appear.")
    }

    private var chatInputEntry: XCUIElement {
        app.textViews["searchEntry"]
    }

    private var searchEntryElements: XCUIElementQuery {
        app.descendants(matching: .any).matching(identifier: "searchEntry")
    }

    private func enterAddressBarText(_ text: String) {
        app.searchEntry.tapWhenHittable(in: app)
        app.searchEntry.typeText(text)
    }

    private func enterChatInput(_ text: String) {
        let inputEntry = chatInputEntry
        inputEntry.tapWhenHittable(in: app)
        inputEntry.typeText(text)
    }

    private func enterContextualChatInput(_ prompt: String, file: StaticString = #filePath, line: UInt = #line) {
        let input = chatInputEntry
        XCTAssertTrue(input.waitForExistence(timeout: UITestTimeouts.navigation), file: file, line: line)
        // The floating composer can expose an offscreen keyboard until the text view is tapped.
        let firstKey = softwareKeyboardKey(String(prompt.prefix(1)))
        if !firstKey.isHittable {
            input.tapWhenHittable(in: app, file: file, line: line)
        }
        XCTAssertTrue(firstKey.wait(for: NSPredicate(format: "isHittable == true"), timeout: 5), file: file, line: line)
        for character in prompt {
            let key = softwareKeyboardKey(character == " " ? "space" : String(character))
            if character.isUppercase && key.label != String(character) {
                app.keyboards.buttons["shift"].tap()
            }
            key.tap()
        }
        XCTAssertEqual(input.value as? String, prompt, file: file, line: line)
    }

    private func softwareKeyboardKey(_ label: String) -> XCUIElement {
        app.keyboards.keys.matching(NSPredicate(format: "label ==[c] %@", label)).firstMatch
    }

    private func openContextualDuckAI() {
        tapButton("Browser.OmniBar.Button.AIChat")
        XCTAssertTrue(app.buttons["AIChat.AddressBar.Menu.NewChat"].waitForHittableInAppWindow(in: app, timeout: UITestTimeouts.navigation),
                      "Expected the contextual menu's New Chat action to appear.")
        let askAboutPageButton = app.buttons["AIChat.AddressMenu.Context"]
        XCTAssertTrue(askAboutPageButton.waitForHittableInAppWindow(in: app, timeout: UITestTimeouts.navigation),
                      "Expected the contextual menu's Ask About Page action to appear.")
        askAboutPageButton.tapWhenHittable(in: app)
    }

    private func assertAttachmentButtonVisible() {
        let button = attachmentButton
        XCTAssertTrue(button.waitForHittableInAppWindow(in: app, timeout: UITestTimeouts.navigation),
                      "Expected the input toolbar's attachment action to appear.")
    }

    private func tapAttachmentButton() {
        let button = attachmentButton
        XCTAssertTrue(button.waitForHittableInAppWindow(in: app, timeout: UITestTimeouts.navigation),
                      "Expected the input toolbar's attachment action to be hittable.")
        button.tapWhenHittable(in: app)
    }

    private var attachmentButton: XCUIElement {
        app.buttons["AIChat.Toolbar.Button.Attach"]
    }

    private func assertPageAttachmentActionVisible() {
        XCTAssertTrue(app.buttons["AIChat.AttachMenu.Page"].waitForHittableInAppWindow(in: app, timeout: UITestTimeouts.navigation))
    }

    private func expandContextualInput() {
        chatInputEntry.tapWhenHittable(in: app)
    }

    private func chooseAIFeature(_ mode: AIFeatureMode) {
        app.openBrowsingMenuItem("Browser.Menu.Settings")
        let row = app.descendants(matching: .any)["Settings.ListItem.AIFeatures"]
        app.swipeUpToReveal(row, timeout: UITestTimeouts.navigation)
        row.tapWhenHittable(in: app)
        let picker = app.descendants(matching: .any)[mode.pickerIdentifier]
        picker.tapWhenHittable(in: app)
        app.navigationBars.buttons["BackButton"].tapWhenHittable(in: app)
        app.buttons["Settings.Button.Done"].tapWhenHittable(in: app)
        XCTAssertTrue(app.buttons["Settings.Button.Done"].waitForNonExistence(timeout: UITestTimeouts.navigation))
    }

    private func setAutomaticContextAttachmentEnabled(_ enabled: Bool) {
        app.openBrowsingMenuItem("Browser.Menu.Settings")
        let aiFeatures = app.descendants(matching: .any)["Settings.ListItem.AIFeatures"]
        app.swipeUpToReveal(aiFeatures, timeout: UITestTimeouts.navigation)
        aiFeatures.tapWhenHittable(in: app)

        let identifier = "Settings.AIFeatures.AutomaticPageContextToggle"
        let setting = app.switches[identifier].firstMatch
        app.swipeUpToReveal(setting, timeout: UITestTimeouts.navigation)
        XCTAssertTrue(setting.waitForExistence(timeout: UITestTimeouts.navigation))
        let expected = enabled ? "1" : "0"
        if setting.value as? String != expected {
            let accessory = setting.switches[identifier].firstMatch
            (accessory.exists ? accessory : setting).tapWhenHittable(in: app)
        }
        XCTAssertTrue(setting.wait(for: NSPredicate(format: "value == %@", expected), timeout: UITestTimeouts.navigation))

        app.navigationBars.buttons["BackButton"].tapWhenHittable(in: app)
        let done = app.buttons["Settings.Button.Done"]
        done.tapWhenHittable(in: app)
        XCTAssertTrue(done.waitForNonExistence(timeout: UITestTimeouts.navigation))
    }

    private var chatTabFlags: [String: Bool] {
        ["aiChatTabHandoffImprovements": true]
    }

    private func reopenPrivacyTestPagesTab(identifier: String) {
        tapButton("AIChat.Header.Button.TabSwitcher")
        let tabs = app.collectionViews["TabSwitcher.Collection.Tabs"]
        XCTAssertTrue(tabs.waitForExistence(timeout: UITestTimeouts.navigation))
        tabs.swipeDown()
        tabs.cells[identifier].buttons["TabSwitcher.Tab.Open"].tapWhenHittable(in: app)
    }

    private func clearExistingChatsIfNeeded() {
        guard !app.staticTexts["AIChat.History.Empty"].exists else { return }
        let deleteAllChats = app.buttons["AIChat.History.DeleteAll"]
        guard deleteAllChats.waitForExistence(timeout: UITestTimeouts.navigation) else { return }
        deleteAllChats.tapWhenHittable(in: app)
        let confirmDeleteAll = app.buttons["alert.forget-data.confirm"]
        XCTAssertTrue(confirmDeleteAll.waitForExistence(timeout: UITestTimeouts.navigation))
        if !confirmDeleteAll.isHittableInAppWindow(in: app) {
            app.swipeUp()
        }
        confirmDeleteAll.tapWhenHittable(in: app)
        // Deleting every chat over a Duck.ai tab dismisses the history sheet.
        XCTAssertTrue(app.buttons["AIChat.History.NewChat"].waitForNonExistence(timeout: UITestTimeouts.navigation))
        tapButton("AIChat.Header.Button.RecentChats")
    }

    private func clearSearchEntry() {
        app.searchEntry.tapWhenHittable(in: app)
        let currentValue = app.searchEntry.value as? String ?? ""
        if !currentValue.isEmpty {
            app.searchEntry.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: currentValue.count))
        }
        XCTAssertEqual(app.searchEntry.value as? String, "")
    }

    private func contextualFlags(isImmediate: Bool, autoAttach: Bool) -> [String: Bool] {
        [
            "contextualDuckAIMode": true,
            "pageContextFeature": true,
            "aiChatContextualFloatingInput": true,
            "aiChatContextualUnifiedToggleInput": isImmediate,
            "aiChatAutoAttachContextByDefault": autoAttach
        ]
    }

    private func tapButton(_ identifier: String,
                           file: StaticString = #filePath,
                           line: UInt = #line) {
        app.descendants(matching: .any)[identifier].tapWhenHittable(in: app, file: file, line: line)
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
}
