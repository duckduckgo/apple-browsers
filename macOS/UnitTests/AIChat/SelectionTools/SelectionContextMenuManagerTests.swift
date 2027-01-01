//
//  SelectionContextMenuManagerTests.swift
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

import AIChat
import AppKit
import BrowserServicesKit
import Combine
import Common
@_spi(Testing) import PixelKit
import PrivacyConfig
import PrivacyConfigTestsUtils
import SharedTestUtilities
import Testing
import WebKit
import WebKitExtensions
@testable import DuckDuckGo_Privacy_Browser

@MainActor
@Suite("The selection's Duck.ai actions in a page's context menu")
struct SelectionContextMenuManagerTests {

    private nonisolated static let page = URL(string: "https://example.com/article")!
    private static let ask = UserText.selectionToolbarAsk
    private static let separator = "-"

    private let config = MockAIChatConfig()
    private let availability = CurrentValueSubject<SelectionToolsAvailability, Never>(.toolbar)
    private let events = PassthroughSubject<SelectionToolsEvent, Never>()
    private let performer = SelectionSkillPerformerSpy()
    private let pixelKit = PixelKitMock()
    private let webView = WebView(featureFlagger: MockFeatureFlagger(), privacyConfig: MockPrivacyConfiguration())

    init() {
        config.shouldDisplayAnyAIChatFeature = true
        config.shouldDisplaySummarizationMenuItem = true
        config.shouldDisplayTranslationMenuItem = true
        config.shouldDisplaySelectionContextMenuItem = true
    }

    private func makeManager(tabContent: Tab.TabContent = .url(page, source: .link), isLoadedInSidebar: Bool = false) -> ContextMenuManager {
        let skills = [
            AIChatSkill(name: AIChatBundledSkills.summarizeSelection, label: "Summarize", order: 1, scope: .selection, prompt: "Summarize the selected text."),
            AIChatSkill(name: AIChatBundledSkills.translateSelection, label: "Translate", order: 2, scope: .selection,
                        prompt: "Translate the selected text into {language}."),
            AIChatSkill(name: "explain-selection", label: "Explain", order: 3, scope: .selection, prompt: "Explain the selected text."),
        ]
        return ContextMenuManager(contextMenuSubfeaturePublisher: Empty<ContextMenuSubfeature?, Never>(),
                                  contentPublisher: Just(tabContent),
                                  tabsPreferences: TabsPreferences(persistor: MockTabsPreferencesPersistor(), windowControllersManager: WindowControllersManagerMock()),
                                  isLoadedInSidebar: isLoadedInSidebar,
                                  internalUserDecider: MockInternalUserDecider(),
                                  aiChatMenuConfiguration: config,
                                  tld: TLD(),
                                  selectionToolsAvailabilityPublisher: availability.eraseToAnyPublisher(),
                                  selectionToolsEventPublisher: events.eraseToAnyPublisher(),
                                  selectionSkillActions: SelectionSkillActions(skills: skills, aiChatMenuConfiguration: config, userLanguage: { "en-US" }),
                                  selectionSkillPerformer: performer,
                                  selectionToolsPixels: SelectionToolsPixels(pixelFiring: pixelKit, userLanguage: { "en-US" }))
    }

    /// WebKit's menu for selected text, as the manager gets it.
    private func openMenu(_ manager: ContextMenuManager, selectedText: String?) -> NSMenu {
        openMenu(manager, items: [.lookUp, .searchWeb, .copy], selectedText: selectedText, linkURL: nil)
    }

    /// WebKit's menu for a link, which has no Search Web item, opened by a right-click.
    private func openLinkMenu(_ manager: ContextMenuManager, selectedText: String?) -> NSMenu {
        manager.webViewWillReceiveContextClick(webView)
        return openMenu(manager, items: [.openLinkInNewWindow, .copyLink, .shareMenu], selectedText: selectedText,
                        linkURL: "https://example.com/linked")
    }

    private func userSelected(_ text: String, forContextMenu: Bool = false) {
        let selection = SelectionToolbarSelection(text: text, editable: false, sourceLanguage: nil, actions: [],
                                                  rect: SelectionRect(left: 0, top: 0, right: 10, bottom: 10), devicePixelRatio: 1,
                                                  maxVisibleActions: 5, selectionType: .text, pageURL: Self.page, selectionID: nil)
        events.send(.toolbarRequested(selection, forContextMenu: forContextMenu))
    }

    private func reportForMenu(_ text: String) {
        events.send(report(text, key: SelectedTextKey.of(text), actions: [SelectionAction(id: "explain-selection", options: nil)]))
    }

    private func linkMenuDuckAIItem(in menu: NSMenu) -> NSMenuItem? {
        menu.items.first { $0.submenu?.title == UserText.aiChatTitle }
    }

    private func openMenu(_ manager: ContextMenuManager, items: [WKMenuItemIdentifier], selectedText: String?, linkURL: String?) -> NSMenu {
        let menu = NSMenu()
        for identifier in items {
            let item = NSMenuItem(title: identifier.rawValue, action: nil, keyEquivalent: "")
            item.identifier = NSUserInterfaceItemIdentifier(identifier.rawValue)
            menu.addItem(item)
        }
        manager.willShowContextMenu(withSelectedText: selectedText, linkURL: linkURL)
        let event = NSEvent.mouseEvent(with: .rightMouseDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0,
                                       context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!
        manager.webView(webView, willOpenContextMenu: menu, with: event)
        return menu
    }

    private func titles(_ menu: NSMenu?) -> [String] {
        menu?.items.filter { !$0.isHidden }.map { $0.isSeparatorItem ? Self.separator : $0.title } ?? []
    }

    private func duckAIItem(in menu: NSMenu) -> NSMenuItem? {
        menu.items.first { $0.title == UserText.aiChatTitle }
    }

    /// Fills the submenu as AppKit does when the user opens it.
    private func openSubmenu(of menu: NSMenu) throws -> NSMenu {
        let submenu = try #require(duckAIItem(in: menu)?.submenu)
        submenu.delegate?.menuNeedsUpdate?(submenu)
        return submenu
    }

    private func click(_ item: NSMenuItem) {
        _ = (item.target as? NSObject)?.perform(item.action, with: item)
    }

    private func report(_ text: String = "Some text", key: String? = nil, sourceLanguage: String? = nil, selectionType: SelectionType? = .text,
                        editable: Bool = false, actions: [SelectionAction]) -> SelectionToolsEvent {
        .menuActionsReported(SelectionMenuActionsReport(text: text, sourceLanguage: sourceLanguage, actions: actions, selectionType: selectionType,
                                                        editable: editable, selectedTextKey: key))
    }

    private var menusCounted: Int {
        pixelKit.actualFireCalls.filter { $0.pixel.name == "aichat_selection-tools_context-menu_opened_macos" }.count
    }

    private var actionsSent: [[String: String]] {
        pixelKit.actualFireCalls.filter { $0.pixel.name == "aichat_selection-tools_action_macos" }.map { $0.pixel.parameters ?? [:] }
    }

    private var separateItems: [String] {
        [UserText.aiChatSummarize, UserText.aiChatAttachSelection, UserText.aiChatTranslate]
    }

    @available(macOS 13, *)
    @Test(.timeLimit(.minutes(1)))
    func keepsTheSeparateItems_WhenTheToolsAreOff() throws {
        availability.send(.unavailable)
        let manager = makeManager()

        let menu = openMenu(manager, selectedText: "Some text")

        #expect(titles(menu) == [WKMenuItemIdentifier.lookUp.rawValue, Self.separator, UserText.searchWithDuckDuckGo] + separateItems
                + [WKMenuItemIdentifier.copy.rawValue])
        let shortcuts = try separateItems.map { title in
            let item = try #require(menu.items.first { $0.title == title })
            return Shortcut(item)
        }
        #expect(shortcuts == [Shortcut("\r", [.command, .shift]), Shortcut("k", [.option, .command]), Shortcut("t", [.option, .command])])
        #expect(duckAIItem(in: menu) == nil)
        #expect(pixelKit.actualFireCalls.isEmpty)
    }

    @available(macOS 13, *)
    @Test(.timeLimit(.minutes(1)), arguments: [SelectionToolsAvailability.contextMenuOnly, .toolbar])
    func offersOneDuckAISubmenu_WhenTheToolsAreOn(_ toolsAvailability: SelectionToolsAvailability) throws {
        availability.send(toolsAvailability)
        let manager = makeManager()

        let menu = openMenu(manager, selectedText: "Some text")

        #expect(titles(menu) == [WKMenuItemIdentifier.lookUp.rawValue, Self.separator, UserText.searchWithDuckDuckGo, UserText.aiChatTitle,
                                 WKMenuItemIdentifier.copy.rawValue])
        #expect(titles(try openSubmenu(of: menu)) == [Self.ask, "Summarize", "Translate"])
    }

    @available(macOS 13, *)
    @Test(.timeLimit(.minutes(1)))
    func switchesBetweenTheTwo_WhenTheToolsTurnOnOrOff() {
        let manager = makeManager()

        availability.send(.unavailable)
        let offMenu = openMenu(manager, selectedText: "Some text")
        availability.send(.toolbar)
        let onMenu = openMenu(manager, selectedText: "Some text")
        availability.send(.unavailable)
        let offAgainMenu = openMenu(manager, selectedText: "Some text")

        #expect(titles(offMenu).contains(UserText.aiChatSummarize))
        #expect(duckAIItem(in: offMenu) == nil)
        #expect(!titles(onMenu).contains(UserText.aiChatSummarize))
        #expect(duckAIItem(in: onMenu) != nil)
        #expect(titles(offAgainMenu).contains(UserText.aiChatSummarize))
        #expect(duckAIItem(in: offAgainMenu) == nil)
    }

    enum Situation: CaseIterable {
        case duckAITab, sidebar, blankSelection
    }

    // Duck.ai asks about text its own way, and a blank selection has nothing to ask about.
    @available(macOS 13, *)
    @Test(.timeLimit(.minutes(1)), arguments: Situation.allCases)
    func offersNoDuckAIItem(_ situation: Situation) {
        let manager: ContextMenuManager
        var selectedText = "Some text"
        switch situation {
        case .duckAITab:
            manager = makeManager(tabContent: .aiChat(URL(string: "https://duck.ai")!))
        case .sidebar:
            manager = makeManager(isLoadedInSidebar: true)
        case .blankSelection:
            manager = makeManager()
            selectedText = " \n "
        }

        let menu = openMenu(manager, selectedText: selectedText)

        #expect(titles(menu) == [WKMenuItemIdentifier.lookUp.rawValue, UserText.searchWithDuckDuckGo, WKMenuItemIdentifier.copy.rawValue])
        #expect(pixelKit.actualFireCalls.isEmpty)
    }

    // Windows offers the selection's actions on a link too.
    @available(macOS 13, *)
    @Test(.timeLimit(.minutes(1)))
    func offersTheDuckAISubmenuUnderCopy_InALinksMenuOnTheUsersSelection() throws {
        let manager = makeManager()
        userSelected("Some text")
        reportForMenu("Some text")

        let menu = openLinkMenu(manager, selectedText: "Some text")

        let copyIndex = try #require(menu.items.firstIndex { $0.title == UserText.copySelection })
        let item = try #require(linkMenuDuckAIItem(in: menu))
        #expect(menu.items.firstIndex(of: item) == copyIndex + 1)
        #expect(!item.isHidden)
        #expect(titles(try openSubmenu(of: menu)) == [Self.ask, "Explain"])
    }

    // A right-click on a link with nothing selected selects the link's text.
    @available(macOS 13, *)
    @Test(.timeLimit(.minutes(1)))
    func offersNoDuckAISubmenuInALinksMenu_OnTheTextTheClickSelected() {
        let manager = makeManager()
        reportForMenu("Linked page")

        let menu = openLinkMenu(manager, selectedText: "Linked page")

        #expect(linkMenuDuckAIItem(in: menu) == nil)
        #expect(menu.items.contains { $0.title == UserText.copySelection })
    }

    // A right-click on a link outside the selection selects the link instead.
    @available(macOS 13, *)
    @Test(.timeLimit(.minutes(1)))
    func hidesTheDuckAISubmenuInALinksMenu_WhenTheClickSelectedTheLinkInstead() {
        let manager = makeManager()
        userSelected("Some text")
        let menu = openLinkMenu(manager, selectedText: "Linked page")

        reportForMenu("Linked page")

        #expect(linkMenuDuckAIItem(in: menu)?.isHidden != false)
    }

    // A Control-click clears the page's report as it presses; the menu's report brings it back.
    @available(macOS 13, *)
    @Test(.timeLimit(.minutes(1)))
    func keepsOfferingTheDuckAISubmenuInALinksMenu_AfterAControlClick() throws {
        let manager = makeManager()
        userSelected("Some text")
        manager.webViewWillReceiveContextClick(webView)
        events.send(.cleared)
        reportForMenu("Some text")
        userSelected("Some text", forContextMenu: true)
        _ = openMenu(manager, items: [.openLinkInNewWindow, .copyLink, .shareMenu], selectedText: "Some text", linkURL: "https://example.com/linked")
        manager.webView(webView, didCloseContextMenu: NSMenu(), with: nil)

        manager.webViewWillReceiveContextClick(webView)
        events.send(.cleared)
        reportForMenu("Some text")
        let menu = openMenu(manager, items: [.openLinkInNewWindow, .copyLink, .shareMenu], selectedText: "Some text",
                            linkURL: "https://example.com/linked")

        #expect(try #require(linkMenuDuckAIItem(in: menu)).isHidden == false)
    }

    @available(macOS 13, *)
    @Test(.timeLimit(.minutes(1)))
    func offersNoDuckAISubmenuInALinksMenu_WithoutASelectionOrWithTheToolsOff() {
        let noSelection = openLinkMenu(makeManager(), selectedText: nil)
        availability.send(.unavailable)
        let manager = makeManager()
        userSelected("Some text")
        let toolsOff = openLinkMenu(manager, selectedText: "Some text")

        #expect(linkMenuDuckAIItem(in: noSelection) == nil)
        #expect(linkMenuDuckAIItem(in: toolsOff) == nil)
        #expect(toolsOff.items.contains { $0.title == UserText.copySelection })
    }

    // The page's report usually comes first but can land while the menu is open.
    @available(macOS 13, *)
    @Test(.timeLimit(.minutes(1)))
    func usesAReportThatLandsAfterTheMenuOpened() throws {
        let manager = makeManager()
        let menu = openMenu(manager, selectedText: "Some text")

        events.send(report(actions: [SelectionAction(id: "explain-selection", options: nil)]))

        #expect(titles(try openSubmenu(of: menu)) == [Self.ask, "Explain"])
    }

    // A selection of text the user can't see only: the page reports no text for it.
    @available(macOS 13, *)
    @Test(.timeLimit(.minutes(1)))
    func hidesTheDuckAIItem_WhenALateReportLeavesNothingToOffer() throws {
        let manager = makeManager()
        let menu = openMenu(manager, selectedText: "Some text")
        let item = try #require(duckAIItem(in: menu))
        #expect(!item.isHidden)

        events.send(report("", key: SelectedTextKey.of("Some text"), actions: []))

        #expect(item.isHidden)
        #expect(titles(menu) == [WKMenuItemIdentifier.lookUp.rawValue, UserText.searchWithDuckDuckGo, WKMenuItemIdentifier.copy.rawValue])
    }

    // With Ask, Summarize and Translate off, only a skill the page reports fills the submenu, and the report can land
    // after the menu opened.
    @available(macOS 13, *)
    @Test(.timeLimit(.minutes(1)))
    func showsTheDuckAIItem_WhenALateReportOffersSomething() throws {
        config.shouldDisplaySelectionContextMenuItem = false
        config.shouldDisplaySummarizationMenuItem = false
        config.shouldDisplayTranslationMenuItem = false
        let manager = makeManager()
        let menu = openMenu(manager, selectedText: "Some text")
        #expect(titles(menu) == [WKMenuItemIdentifier.lookUp.rawValue, UserText.searchWithDuckDuckGo, WKMenuItemIdentifier.copy.rawValue])

        events.send(report(actions: [SelectionAction(id: "explain-selection", options: nil)]))

        #expect(titles(menu) == [WKMenuItemIdentifier.lookUp.rawValue, Self.separator, UserText.searchWithDuckDuckGo, UserText.aiChatTitle,
                                 WKMenuItemIdentifier.copy.rawValue])
        #expect(titles(try openSubmenu(of: menu)) == ["Explain"])
    }

    // The page's text leaves out what the user can't see, so the action runs on it, cited with the tab's page.
    @available(macOS 13, *)
    @Test(.timeLimit(.minutes(1)))
    func runsTheClickedAction_OnThePagesText() throws {
        webView.loadHTMLString("<p>Some text</p>", baseURL: Self.page)
        let manager = makeManager()
        events.send(report("Some text", key: SelectedTextKey.of("Some hidden text"), sourceLanguage: "fr",
                           actions: [SelectionAction(id: "explain-selection", options: nil)]))
        let menu = openMenu(manager, selectedText: "Some hidden text")

        let explain = try #require(try openSubmenu(of: menu).items.first { $0.title == "Explain" })
        click(explain)
        withExtendedLifetime(manager) {}

        #expect(performer.calls == [SelectionSkillPerformerSpy.Call(
            request: .skill(name: "explain-selection", prompt: "Explain the selected text. Reply in English."),
            text: "Some text", websiteURL: Self.page, source: .contextMenu)])
    }

    @available(macOS 13, *)
    @Test(.timeLimit(.minutes(1)))
    func runsAnActionWithTheClickedChoice() throws {
        let manager = makeManager()
        events.send(report(sourceLanguage: "de", actions: [SelectionAction(id: AIChatBundledSkills.translateSelection, options: ["fr", "es"])]))
        let menu = openMenu(manager, selectedText: "Some text")

        let translate = try #require(try openSubmenu(of: menu).items.first { $0.title == "Translate" })
        #expect(translate.submenu?.items.map(\.title) == ["Spanish", "French"])
        let french = try #require(translate.submenu?.items.first { $0.title == "French" })
        click(french)
        withExtendedLifetime(manager) {}

        #expect(performer.calls.map(\.request) == [.translate(targetLanguage: "fr", sourceLanguage: "de")])
        #expect(performer.calls.map(\.text) == ["Some text"])
    }

    // The main menu still runs these shortcuts; the submenu shows them where the separate items did.
    @available(macOS 13, *)
    @Test(.timeLimit(.minutes(1)))
    func showsTheSeparateItemsShortcuts() throws {
        let manager = makeManager()
        events.send(report(actions: [
            SelectionAction(id: AIChatBundledSkills.summarizeSelection, options: nil),
            SelectionAction(id: AIChatBundledSkills.translateSelection, options: nil, parameter: "en-US"),
            SelectionAction(id: "explain-selection", options: nil),
        ]))
        let menu = openMenu(manager, selectedText: "Some text")

        let submenu = try openSubmenu(of: menu)

        #expect(titles(submenu) == [Self.ask, "Summarize", "Translate", "Explain"])
        #expect(submenu.items.map(Shortcut.init) == [Shortcut("k", [.option, .command]), Shortcut("\r", [.command, .shift]),
                                                     Shortcut("t", [.option, .command]), Shortcut("", [])])
    }

    // MARK: - Pixels

    @available(macOS 13, *)
    @Test(.timeLimit(.minutes(1)))
    func countsAMenuThatOffersTheSubmenu_Once() {
        let manager = makeManager()

        _ = openMenu(manager, selectedText: "Some text")

        #expect(pixelKit.actualFireCalls.map(\.pixel.name) == ["aichat_selection-tools_context-menu_opened_macos"])
        #expect(pixelKit.actualFireCalls.map(\.frequency) == [.dailyAndCount])
    }

    @available(macOS 13, *)
    @Test(.timeLimit(.minutes(1)))
    func doesNotCountTheMenuAgain_WhenALateReportFillsIt() {
        let manager = makeManager()
        let menu = openMenu(manager, selectedText: "Some text")

        events.send(report(actions: [SelectionAction(id: "explain-selection", options: nil)]))

        #expect(menusCounted == 1)
        withExtendedLifetime(menu) {}
    }

    // With Ask, Summarize and Translate off, only a late report fills the submenu.
    @available(macOS 13, *)
    @Test(.timeLimit(.minutes(1)))
    func countsTheMenu_WhenALateReportFirstShowsTheItem() {
        config.shouldDisplaySelectionContextMenuItem = false
        config.shouldDisplaySummarizationMenuItem = false
        config.shouldDisplayTranslationMenuItem = false
        let manager = makeManager()
        let menu = openMenu(manager, selectedText: "Some text")
        #expect(menusCounted == 0)

        events.send(report(actions: [SelectionAction(id: "explain-selection", options: nil)]))
        events.send(report(actions: [SelectionAction(id: "explain-selection", options: nil)]))

        #expect(menusCounted == 1)
        withExtendedLifetime(menu) {}
    }

    @available(macOS 13, *)
    @Test(.timeLimit(.minutes(1)))
    func countsEachMenu() {
        let manager = makeManager()

        let first = openMenu(manager, selectedText: "Some text")
        let second = openMenu(manager, selectedText: "Some text")

        #expect(menusCounted == 2)
        withExtendedLifetime([first, second]) {}
    }

    // The toolbar's state says nothing about the menu.
    @available(macOS 13, *)
    @Test(.timeLimit(.minutes(1)))
    func sendsTheClickedAction_WithTheReportsSelection() throws {
        let manager = makeManager()
        events.send(report(selectionType: .code, editable: true, actions: [SelectionAction(id: "explain-selection", options: nil)]))
        let menu = openMenu(manager, selectedText: "Some text")

        click(try #require(try openSubmenu(of: menu).items.first { $0.title == "Explain" }))
        withExtendedLifetime(manager) {}

        #expect(actionsSent == [["surface": "context-menu", "placement": "submenu", "action": "explain-selection", "selection_type": "code",
                                 "editable": "true"]])
        #expect(pixelKit.actualFireCalls.last?.frequency == .dailyAndCount)
    }

    // The user's language comes first among the choices.
    @available(macOS 13, *)
    @Test(.timeLimit(.minutes(1)), arguments: [
        (choice: 0, language: "en-US", targetLanguage: "user-language"),
        (choice: 1, language: "fr", targetLanguage: "other"),
    ])
    func sendsWhetherTheTranslationIsIntoTheUsersLanguage(choice: Int, language: String, targetLanguage: String) throws {
        let manager = makeManager()
        // A reported source language keeps the click synchronous; without one, Translate asks the web view first.
        events.send(report(sourceLanguage: "de", actions: [SelectionAction(id: AIChatBundledSkills.translateSelection, options: ["en-US", "fr"])]))
        let menu = openMenu(manager, selectedText: "Some text")

        let translate = try #require(try openSubmenu(of: menu).items.first { $0.title == "Translate" })
        click(try #require(translate.submenu?.items[choice]))
        withExtendedLifetime(manager) {}

        #expect(performer.calls.map(\.request) == [.translate(targetLanguage: language, sourceLanguage: "de")])
        #expect(actionsSent.map { $0["target_language"] } == [targetLanguage])
    }

    // A frame, or a page the tools don't run on, sends no report.
    @available(macOS 13, *)
    @Test(.timeLimit(.minutes(1)))
    func sendsNoSelectionType_WithoutAReport() throws {
        let manager = makeManager()
        let menu = openMenu(manager, selectedText: "Some text")

        click(try #require(try openSubmenu(of: menu).items.first { $0.title == Self.ask }))
        withExtendedLifetime(manager) {}

        #expect(performer.calls.map(\.request) == [.ask])
        #expect(actionsSent == [["surface": "context-menu", "placement": "submenu", "action": "ask"]])
    }
}

/// A menu item's key equivalent as the user sees it.
private struct Shortcut: Equatable {
    let key: String
    let modifiers: NSEvent.ModifierFlags

    init(_ key: String, _ modifiers: NSEvent.ModifierFlags) {
        self.key = key
        self.modifiers = key.isEmpty ? [] : modifiers
    }

    init(_ item: NSMenuItem) {
        self.init(item.keyEquivalent, item.keyEquivalentModifierMask)
    }
}

@MainActor
private final class SelectionSkillPerformerSpy: SelectionSkillPerforming {
    struct Call: Equatable {
        let request: SelectionSkillRequest
        let text: String
        let websiteURL: URL?
        let source: AIChatSelectionActionSource
    }
    private(set) var calls: [Call] = []

    func perform(_ request: SelectionSkillRequest, text: String, websiteURL: URL?, websiteTitle: String?, source: AIChatSelectionActionSource) {
        calls.append(Call(request: request, text: text, websiteURL: websiteURL, source: source))
    }
}
