//
//  AIChatSelectionActionPageContextTests.swift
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
import Combine
import Common
import DDGNavigation
import FeatureFlags_macOS
@_spi(Testing) import PixelKit
import PrivacyConfig
import XCTest
@testable import DuckDuckGo_Privacy_Browser

/// Selection-based Duck.ai actions (summarize, translate) must tell the page context extension to
/// skip auto-attaching the whole page — the selection is the context. The extension's own decision
/// is covered by `ContextCollectionEnabledTests`.
@MainActor
final class AIChatSelectionActionPageContextTests: XCTestCase {

    private var config: DummyAIChatConfig!
    private var coordinator: SelectionActionAIChatCoordinatorMock!
    private var pageContext: PageContextMock!
    private var pixelFiring: PixelKitMock!
    private var featureFlagger: MockFeatureFlagger!
    /// Made on first use: making a tab reads the Autofill keychain, which can ask for the keychain password outside CI.
    private lazy var currentTab: Tab? = Tab(content: .url(URL(string: "https://example.es/")!, credential: nil, source: .ui))
    private var onExtract: (() -> Void)?

    override func setUp() {
        super.setUp()
        config = DummyAIChatConfig()
        config.shouldDisplaySummarizationMenuItem = true
        config.shouldDisplayTranslationMenuItem = true
        config.shouldDisplaySelectionContextMenuItem = true
        coordinator = SelectionActionAIChatCoordinatorMock()
        pageContext = PageContextMock()
        pixelFiring = PixelKitMock()
        featureFlagger = MockFeatureFlagger()
    }

    override func tearDown() {
        config = nil
        coordinator = nil
        pageContext = nil
        pixelFiring = nil
        featureFlagger = nil
        currentTab = nil
        onExtract = nil
        super.tearDown()
    }

    func testSummarizeSuppressesAutoPageContext() {
        makeSummarizer().summarize(.init(text: "selected", websiteURL: URL(string: "https://example.com"), websiteTitle: "Example", source: .contextMenu, prompt: "Summarize the selected text."))

        XCTAssertEqual(pageContext.suppressCallCount, 1)
        XCTAssertEqual(coordinator.revealChatWithPromptCallCount, 1)
    }

    func testTranslateSuppressesAutoPageContext() {
        makeTranslator().translate(.init(text: "selected", websiteURL: URL(string: "https://example.com"), websiteTitle: "Example", websiteTLD: "example.com", sourceLanguage: "en", source: .contextMenu))

        XCTAssertEqual(pageContext.suppressCallCount, 1)
        XCTAssertEqual(coordinator.revealChatWithPromptCallCount, 1)
    }

    /// The gating decision belongs to the extension, so the actions delegate unconditionally —
    /// including when the sidebar is already up.
    func testSummarizeStillDelegatesWhenChatAlreadyPresented() {
        coordinator.isChatPresented = true
        makeSummarizer().summarize(.init(text: "selected", websiteURL: nil, websiteTitle: nil, source: .keyboardShortcut, prompt: "Summarize the selected text."))

        XCTAssertEqual(pageContext.suppressCallCount, 1)
    }

    func testSummarizeDoesNothingWhenMenuItemDisabled() {
        config.shouldDisplaySummarizationMenuItem = false
        makeSummarizer().summarize(.init(text: "selected", websiteURL: nil, websiteTitle: nil, source: .contextMenu, prompt: "Summarize the selected text."))

        XCTAssertEqual(pageContext.suppressCallCount, 0)
        XCTAssertEqual(coordinator.revealChatWithPromptCallCount, 0)
    }

    // MARK: - Pixels

    /// The `source` values are a contract with the pixel definitions.
    func testTranslateFiresPixelWithSource() {
        for source in AIChatSelectionActionSource.allCases {
            makeTranslator().translate(.init(text: "selected", websiteURL: nil, websiteTitle: nil, websiteTLD: nil, sourceLanguage: nil, source: source))
        }

        XCTAssertEqual(firedParameters(named: "aichat_translate_text"), [["source": "context-menu"], ["source": "keyboard-shortcut"], ["source": "selection-toolbar"]])
    }

    func testAttachSelectionFiresPixelWithSource() {
        for source in AIChatSelectionActionSource.allCases {
            makeAttacher().attach(text: "selected", url: nil, source: source)
        }

        XCTAssertEqual(firedParameters(named: "aichat_attach_selection"), [["source": "context-menu"], ["source": "keyboard-shortcut"], ["source": "selection-toolbar"]])
        XCTAssertEqual(pageContext.appendSelectionContextCallCount, 3)
    }

    func testTranslateDoesNothingWhenMenuItemDisabled() {
        config.shouldDisplayTranslationMenuItem = false
        makeTranslator().translate(.init(text: "selected", websiteURL: nil, websiteTitle: nil, websiteTLD: nil, sourceLanguage: nil, source: .keyboardShortcut))

        XCTAssertTrue(pixelFiring.actualFireCalls.isEmpty)
        XCTAssertEqual(coordinator.revealChatWithPromptCallCount, 0)
    }

    // MARK: - Page translation

    func testTranslateCurrentPageRevealsAutoSubmittedQueryWithPage() async throws {
        let page = AIChatPageContextData(title: "Página", favicon: [], url: "https://example.es/", content: "Hola", truncated: false, fullContentLength: 4)

        await makeTranslator(pageContent: page).translateCurrentPage()

        XCTAssertEqual(coordinator.revealedPrompts.count, 1)
        let prompt = try XCTUnwrap(coordinator.revealedPrompts.first)
        guard case .query(let query) = prompt.tool else { return XCTFail("Expected a query prompt, got \(String(describing: prompt.tool))") }
        XCTAssertTrue(query.autoSubmit)
        XCTAssertEqual(query.prompt, AIChatTranslator.pageTranslationQuery(targetLanguage: Locale.preferredLanguages.first ?? ""))
        XCTAssertEqual(prompt.pageContext, .single(page))
        XCTAssertEqual(firedParameters(named: "aichat_translate_text"), [["source": "translate-offer"]])
        XCTAssertEqual(firedParameters(named: "aichat_sidebar_opened").map { $0?["source"] }, ["translate-offer"])
        XCTAssertEqual(pageContext.suppressCallCount, 1)
    }

    func testTranslateCurrentPageDoesNothingWithoutPageContent() async {
        await makeTranslator(pageContent: nil).translateCurrentPage()

        XCTAssertEqual(coordinator.revealChatWithPromptCallCount, 0)
        XCTAssertTrue(firedParameters(named: "aichat_translate_text").isEmpty)
        XCTAssertEqual(pageContext.suppressCallCount, 0)
    }

    func testTranslateCurrentPageDoesNothingWhenPageHasNoContent() async {
        let page = AIChatPageContextData(title: "Empty", favicon: [], url: "https://example.es/", content: "", truncated: false, fullContentLength: 0)

        await makeTranslator(pageContent: page).translateCurrentPage()

        XCTAssertEqual(coordinator.revealChatWithPromptCallCount, 0)
        XCTAssertTrue(firedParameters(named: "aichat_translate_text").isEmpty)
    }

    func testTranslateCurrentPageDoesNothingWhenPageIsNotAttachable() async {
        pageContext.notAttachableURLs = [URL(string: "https://example.es/")!]
        var didExtract = false
        onExtract = { didExtract = true }

        await makeTranslator(pageContent: .translatablePage).translateCurrentPage()

        XCTAssertFalse(didExtract)
        XCTAssertEqual(coordinator.revealChatWithPromptCallCount, 0)
        XCTAssertTrue(firedParameters(named: "aichat_translate_text").isEmpty)
    }

    func testTranslateCurrentPageDropsPageReadFromAnotherDocument() async {
        let photo = AIChatPageContextData(title: "Photo", favicon: [], url: "https://example.es/photo.png", content: "x", truncated: false, fullContentLength: 1)
        pageContext.notAttachableURLs = [URL(string: photo.url)!]

        await makeTranslator(pageContent: photo).translateCurrentPage()

        XCTAssertEqual(coordinator.revealChatWithPromptCallCount, 0)
        XCTAssertTrue(firedParameters(named: "aichat_translate_text").isEmpty)
    }

    func testTranslateCurrentPageDoesNothingOnNonWebTab() async {
        currentTab = Tab(content: .newtab)

        await makeTranslator(pageContent: .translatablePage).translateCurrentPage()

        XCTAssertEqual(coordinator.revealChatWithPromptCallCount, 0)
    }

    func testTranslateCurrentPageDoesNothingWithoutCurrentTab() async {
        currentTab = nil

        await makeTranslator(pageContent: .translatablePage).translateCurrentPage()

        XCTAssertEqual(coordinator.revealChatWithPromptCallCount, 0)
    }

    func testTranslateCurrentPageDropsPageWhenTabChangesDuringExtraction() async {
        onExtract = { [unowned self] in
            currentTab = Tab(content: .url(URL(string: "https://other.example/")!, credential: nil, source: .ui))
        }

        await makeTranslator(pageContent: .translatablePage).translateCurrentPage()

        XCTAssertEqual(coordinator.revealChatWithPromptCallCount, 0)
        XCTAssertTrue(firedParameters(named: "aichat_translate_text").isEmpty)
    }

    func testTranslateCurrentPageDropsPageWhenTabNavigatesDuringExtraction() async {
        let tab = currentTab
        onExtract = {
            _ = tab?.setContent(.url(URL(string: "https://example.es/otra")!, credential: nil, source: .ui))
        }

        await makeTranslator(pageContent: .translatablePage).translateCurrentPage()

        XCTAssertEqual(coordinator.revealChatWithPromptCallCount, 0)
        XCTAssertTrue(firedParameters(named: "aichat_translate_text").isEmpty)
    }

    func testTranslateCurrentPageDoesNothingWhenMenuItemDisabled() async {
        config.shouldDisplayTranslationMenuItem = false
        let page = AIChatPageContextData(title: "T", favicon: [], url: "https://example.com/", content: "c", truncated: false, fullContentLength: 1)

        await makeTranslator(pageContent: page).translateCurrentPage()

        XCTAssertTrue(pixelFiring.actualFireCalls.isEmpty)
        XCTAssertEqual(coordinator.revealChatWithPromptCallCount, 0)
    }

    func testPageTranslationQueryNamesLanguageWithoutRegionAndKeepsScript() {
        let cases: [(code: String, name: String)] = [
            ("en-UY", "English"), ("es-ES", "Spanish"), ("pt-BR", "Portuguese"), ("es-419", "Spanish"), ("en", "English"),
            ("zh-Hant-TW", "Chinese, Traditional"), ("zh-Hans-CN", "Chinese, Simplified"), ("sr-Latn-RS", "Serbian (Latin)")
        ]
        for (code, name) in cases {
            XCTAssertEqual(AIChatTranslator.pageTranslationQuery(targetLanguage: code),
                           "Translate this page into \(name) and summarize it.", code)
        }
    }

    func testPageTranslationQueryFallsBackToRawIdentifierForUnknownCode() {
        XCTAssertEqual(AIChatTranslator.pageTranslationQuery(targetLanguage: "zz-ZZ"),
                       "Translate this page into zz-ZZ and summarize it.")
    }

    func testAttachSelectionDoesNothingWhenMenuItemDisabled() {
        config.shouldDisplaySelectionContextMenuItem = false
        makeAttacher().attach(text: "selected", url: nil, source: .keyboardShortcut)

        XCTAssertTrue(pixelFiring.actualFireCalls.isEmpty)
        XCTAssertEqual(pageContext.appendSelectionContextCallCount, 0)
        XCTAssertEqual(coordinator.revealChatCallCount, 0)
    }

    private func firedParameters(named name: String) -> [[String: String]?] {
        pixelFiring.actualFireCalls.filter { $0.pixel.name == name }.map(\.pixel.parameters)
    }

    // MARK: - Selection tools

    /// The toolbar's request reaches the action that owns it, with what the user picked.
    func testSelectionSkillExecutorRoutesEachRequest() throws {
        config.shouldDisplayAnyAIChatFeature = true
        let executor = SelectionSkillExecutor(summarizer: makeSummarizer(),
                                              translator: makeTranslator(),
                                              selectionContextAttacher: makeAttacher(),
                                              skillRunner: makeSkillRunner(),
                                              tld: TLD())
        let page = URL(string: "https://example.com/article")

        executor.perform(.translate(targetLanguage: "fr", sourceLanguage: "es"), text: "selected", websiteURL: page, websiteTitle: "Example", source: .contextMenu)
        executor.perform(.summarize(prompt: "Summarize the selected text."), text: "selected", websiteURL: page, websiteTitle: "Example", source: .contextMenu)
        executor.perform(.skill(name: "explain-selection", prompt: "Explain the selected text."), text: "selected", websiteURL: page, websiteTitle: "Example", source: .contextMenu)
        executor.perform(.ask, text: "selected", websiteURL: page, websiteTitle: "Example", source: .contextMenu)

        XCTAssertEqual(coordinator.revealedPrompts.count, 3)
        guard case .translation(let translation) = coordinator.revealedPrompts[0].tool else { return XCTFail("Expected a translation") }
        XCTAssertEqual(translation.targetLanguage, "fr")
        XCTAssertEqual(translation.sourceLanguage, "es")
        XCTAssertEqual(translation.sourceTLD, ".com")
        guard case .summary(let summary) = coordinator.revealedPrompts[1].tool else { return XCTFail("Expected a summary") }
        XCTAssertEqual(summary.text, "selected")
        guard case .query(let query) = coordinator.revealedPrompts[2].tool else { return XCTFail("Expected a query") }
        XCTAssertEqual(query.prompt, "Explain the selected text.")
        XCTAssertTrue(query.autoSubmit)
        XCTAssertEqual(coordinator.revealedPrompts[2].selections?.map(\.content), ["selected"])
        XCTAssertEqual(coordinator.revealedPrompts[2].selections?.map(\.url), ["https://example.com/article"])
        // Same favicon as Ask's chip.
        XCTAssertEqual(coordinator.revealedPrompts[2].selections?.first?.favicon.map(\.href), [PageContextMock.favicon.href])
        XCTAssertEqual(pageContext.appendSelectionContextCallCount, 1)
        XCTAssertEqual(pageContext.suppressCallCount, 3)
    }

    /// Scripts aren't compared: a Simplified Chinese user has `zh-Hans-CN`, while pages are marked `zh-CN`.
    func testTranslateLeavesOutASourceLanguageThatMatchesTheTarget() throws {
        featureFlagger.featuresStub[FeatureFlag.aiChatSidebarSkills.rawValue] = false
        let cases: [(source: String?, target: String, sent: String?)] = [
            ("en", "en-PL", nil), ("en-US", "en-PL", nil), ("zh", "en-PL", "zh"), ("en", "fr", "en"), (nil, "en-PL", nil),
            ("zh-CN", "zh-Hans-CN", nil)
        ]
        for (source, target, sent) in cases {
            makeTranslator().translate(.init(text: "selected", websiteURL: nil, websiteTitle: nil, websiteTLD: nil,
                                             sourceLanguage: source, source: .contextMenu), into: target)

            guard case .translation(let translation) = coordinator.revealedPrompts.last?.tool else { return XCTFail("Expected a translation") }
            XCTAssertEqual(translation.sourceLanguage, sent, "\(source ?? "nil") to \(target)")
            XCTAssertEqual(translation.targetLanguage, target)
        }
    }

    /// With the sidebar skills flag on, Summarize and Translate send their skill's prompt with the selection attached,
    /// as Windows does, and keep their own pixels and sidebar source.
    func testSummarizeAndTranslateSendTheirPromptsWithTheSidebarSkillsFlagOn() throws {
        featureFlagger.featuresStub[FeatureFlag.aiChatSidebarSkills.rawValue] = true
        let page = URL(string: "https://example.com/article")

        makeSummarizer(pixelFiring: pixelFiring).summarize(.init(text: "selected", websiteURL: page, websiteTitle: "Example",
                                                                 source: .contextMenu, prompt: "Give me the gist."))
        makeTranslator().translate(.init(text: "selected", websiteURL: page, websiteTitle: "Example", websiteTLD: ".com",
                                         sourceLanguage: "es", source: .keyboardShortcut), into: "fr")

        XCTAssertEqual(coordinator.revealedPrompts.count, 2)
        for (prompt, expected) in zip(coordinator.revealedPrompts, ["Give me the gist.", "Translate the selected text into fr."]) {
            guard case .query(let query) = prompt.tool else { return XCTFail("Expected a query, got \(String(describing: prompt.tool))") }
            XCTAssertEqual(query.prompt, expected)
            XCTAssertTrue(query.autoSubmit)
            XCTAssertEqual(prompt.selections?.map(\.content), ["selected"])
            XCTAssertEqual(prompt.selections?.map(\.url), ["https://example.com/article"])
        }
        XCTAssertEqual(firedParameters(named: "aichat_summarize_text"), [["source": "context-menu"]])
        XCTAssertEqual(firedParameters(named: "aichat_translate_text"), [["source": "keyboard-shortcut"]])
        XCTAssertEqual(firedParameters(named: "aichat_sidebar_opened").compactMap { $0?["source"] }, ["summarization", "translation"])
        XCTAssertEqual(pageContext.suppressCallCount, 2)
    }

    /// The selection goes as selection context, cut at the page-context script's 9,500 characters like an attached
    /// selection. Windows cuts it there too; the full length and word count still go along, so Duck.ai shows the real size.
    func testSummarizeAndTranslateCutALongSelectionAsWindowsDoes_WithTheSidebarSkillsFlagOn() {
        featureFlagger.featuresStub[FeatureFlag.aiChatSidebarSkills.rawValue] = true
        let longText = String(repeating: "word ", count: 2_000)

        makeSummarizer().summarize(.init(text: longText, websiteURL: nil, websiteTitle: nil, source: .contextMenu, prompt: nil))
        makeTranslator().translate(.init(text: longText, websiteURL: nil, websiteTitle: nil, websiteTLD: nil,
                                         sourceLanguage: nil, source: .contextMenu), into: "fr")

        XCTAssertEqual(coordinator.revealedPrompts.count, 2)
        for prompt in coordinator.revealedPrompts {
            let selection = prompt.selections?.first
            XCTAssertEqual(selection?.content, String(longText.prefix(9_500)))
            XCTAssertEqual(selection?.truncated, true)
            XCTAssertEqual(selection?.fullContentLength, 10_000)
            XCTAssertEqual(selection?.wordCount, 2_000)
        }
    }

    /// The flag is read on every request, so turning it off brings the structured tools back without a restart.
    func testSummarizeAndTranslateFollowTheSidebarSkillsFlag() {
        let summarizer = makeSummarizer()
        let translator = makeTranslator()
        let summarize = { summarizer.summarize(.init(text: "selected", websiteURL: nil, websiteTitle: nil, source: .contextMenu, prompt: "Gist.")) }
        let translate = { translator.translate(.init(text: "selected", websiteURL: nil, websiteTitle: nil, websiteTLD: nil, sourceLanguage: nil,
                                                     source: .contextMenu), into: "fr") }

        featureFlagger.featuresStub[FeatureFlag.aiChatSidebarSkills.rawValue] = true
        summarize()
        translate()
        featureFlagger.featuresStub[FeatureFlag.aiChatSidebarSkills.rawValue] = false
        summarize()
        translate()

        let kinds = coordinator.revealedPrompts.map { prompt -> String in
            switch prompt.tool {
            case .query: return "query"
            case .summary: return "summary"
            case .translation: return "translation"
            case nil: return "none"
            }
        }
        XCTAssertEqual(kinds, ["query", "query", "summary", "translation"])
    }

    /// The Summarize and Translate context menu items, and the shortcuts, which send the same requests: with the flag on,
    /// the skill store's prompts (a user's override here) without a reply language, as on Windows.
    func testContextMenuItemsAndShortcutsSendTheStorePrompts_WithTheSidebarSkillsFlagOn() async throws {
        featureFlagger.featuresStub[FeatureFlag.aiChatSidebarSkills.rawValue] = true

        try await runLegacyEntryPoints()

        let queries = coordinator.revealedPrompts.map { prompt -> String? in
            guard case .query(let query) = prompt.tool, prompt.selections?.map(\.content) == ["selected"] else { return nil }
            return query.prompt
        }
        let translation = "Put this in \(AIChatSkillTemplate.applyingLanguage(AIChatTranslator.userLanguage(), to: "{language}"))."
        XCTAssertEqual(queries, ["Give me the gist.", translation, "Give me the gist.", translation])
        XCTAssertEqual(firedParameters(named: "aichat_translate_text"), [["source": "context-menu"], ["source": "keyboard-shortcut"]])
    }

    func testContextMenuItemsAndShortcutsSendTheStructuredTools_WithTheSidebarSkillsFlagOff() async throws {
        featureFlagger.featuresStub[FeatureFlag.aiChatSidebarSkills.rawValue] = false

        try await runLegacyEntryPoints()

        let kinds = coordinator.revealedPrompts.map { prompt -> String in
            switch prompt.tool {
            case .summary(let summary): return "summary: \(summary.text)"
            case .translation(let translation): return "translation: \(translation.text)"
            case .query, nil: return "other"
            }
        }
        XCTAssertEqual(kinds, ["summary: selected", "translation: selected", "summary: selected", "translation: selected"])
    }

    /// Clicks the context menu items, then sends what the shortcut handlers send once they have the page's selection.
    private func runLegacyEntryPoints() async throws {
        let userSkills = [
            AIChatSkill(name: AIChatBundledSkills.summarizeSelection, label: "Gist", order: 1, scope: .selection, prompt: "Give me the gist.", origin: .user),
            AIChatSkill(name: AIChatBundledSkills.translateSelection, label: "Mine", order: 1, scope: .page, prompt: "Put this in {language}.", origin: .user),
        ]
        let skillActions = SelectionSkillActions(skills: [], userSkills: { userSkills }, aiChatMenuConfiguration: config)
        let summarizer = makeSummarizer(summarizePrompt: skillActions.summarizePrompt)
        let translator = makeTranslator(translatePrompt: skillActions.translatePrompt(into:))
        let manager = ContextMenuManager(contextMenuSubfeaturePublisher: Empty<ContextMenuSubfeature?, Never>(),
                                         contentPublisher: Just(.url(URL(string: "https://example.com/article")!, source: .link)),
                                         tabsPreferences: TabsPreferences(persistor: MockTabsPreferencesPersistor(),
                                                                          windowControllersManager: WindowControllersManagerMock()),
                                         internalUserDecider: MockInternalUserDecider(),
                                         aiChatMenuConfiguration: config,
                                         aiChatSummarizer: summarizer,
                                         aiChatTranslator: translator,
                                         tld: TLD(),
                                         selectionSkillActions: skillActions)
        manager.willShowContextMenu(withSelectedText: "selected", linkURL: nil)

        manager.summarize(NSMenuItem())
        manager.translate(NSMenuItem())
        try await waitUntil { self.coordinator.revealedPrompts.count == 2 }

        // As in MainViewController.summarize(_:) and translateSelection(_:).
        summarizer.summarize(AIChatTextSummarizationRequest(text: "selected", websiteURL: nil, websiteTitle: nil, source: .keyboardShortcut))
        translator.translate(await AIChatTextTranslationRequest.make(text: "selected", in: nil, tld: TLD(), source: .keyboardShortcut))
        XCTAssertEqual(coordinator.revealedPrompts.count, 4)
    }

    private func waitUntil(timeout: TimeInterval = 3, _ condition: () -> Bool) async throws {
        let deadline = Date().addingTimeInterval(timeout)
        while !condition() {
            guard Date() < deadline else { return XCTFail("Timed out") }
            try await Task.sleep(nanoseconds: 20_000_000)
        }
    }

    /// Duck.ai reports where a new chat came from; a skill run from a selection has its own source.
    func testSelectionSkillExecutorAttributesASkillsChatToTheSelectionSkill() {
        config.shouldDisplayAnyAIChatFeature = true
        let sourceHandler = AIChatConversationSourceHandler()
        let executor = SelectionSkillExecutor(summarizer: makeSummarizer(),
                                              translator: makeTranslator(),
                                              selectionContextAttacher: makeAttacher(),
                                              skillRunner: makeSkillRunner(sourceHandler: sourceHandler),
                                              tld: TLD())

        executor.perform(.skill(name: "explain-selection", prompt: "Explain the selected text."), text: "selected",
                         websiteURL: URL(string: "https://example.com/article"), websiteTitle: "Example", source: .contextMenu)

        XCTAssertEqual(sourceHandler.consumeData(), .contextualSelectionSkill)
    }

    /// Skills open the sidebar under their own source, so they aren't counted as another surface's.
    func testSelectionSkillRunnerReportsTheSidebarItOpens() {
        config.shouldDisplayAnyAIChatFeature = true

        makeSkillRunner().run(prompt: "Explain the selected text.", text: "selected", url: nil, source: .selectionToolbar)
        coordinator.isChatPresented = true
        makeSkillRunner().run(prompt: "Explain the selected text.", text: "selected", url: nil, source: .selectionToolbar)

        XCTAssertEqual(firedParameters(named: "aichat_sidebar_opened").compactMap { $0?["source"] }, ["selection-skill"])
    }

    func testSummarizeFiresPixelWithSource() {
        for source in AIChatSelectionActionSource.allCases {
            makeSummarizer(pixelFiring: pixelFiring).summarize(.init(text: "selected", websiteURL: nil, websiteTitle: nil, source: source, prompt: "Summarize the selected text."))
        }

        XCTAssertEqual(firedParameters(named: "aichat_summarize_text"), [["source": "context-menu"], ["source": "keyboard-shortcut"], ["source": "selection-toolbar"]])
    }

    func testSelectionSkillRunnerDoesNothingWithDuckAIOff() {
        config.shouldDisplayAnyAIChatFeature = false

        makeSkillRunner().run(prompt: "Explain the selected text.", text: "selected", url: nil, source: .contextMenu)

        XCTAssertEqual(coordinator.revealChatWithPromptCallCount, 0)
        XCTAssertEqual(pageContext.suppressCallCount, 0)
    }

    // MARK: - Factories

    private func makeSummarizer(pixelFiring: PixelFiring? = nil,
                                summarizePrompt: @escaping () -> String = { SelectionSkillActions.defaultSummarizePrompt }) -> AIChatSummarizer {
        AIChatSummarizer(aiChatMenuConfig: config,
                         aiChatCoordinator: coordinator,
                         aiChatTabOpener: SelectionActionAIChatTabOpenerMock(),
                         pixelFiring: pixelFiring,
                         currentPageContextProvider: { [pageContext] in pageContext },
                         featureFlagger: featureFlagger,
                         summarizePrompt: summarizePrompt,
                         aiChatConversationSourceHandler: AIChatConversationSourceHandler())
    }

    private func makeTranslator(pageContent: AIChatPageContextData? = nil,
                                translatePrompt: @escaping (String) -> String = { "Translate the selected text into \($0)." }) -> AIChatTranslator {
        AIChatTranslator(aiChatMenuConfig: config,
                         aiChatCoordinator: coordinator,
                         aiChatTabOpener: SelectionActionAIChatTabOpenerMock(),
                         pixelFiring: pixelFiring,
                         currentPageContextProvider: { [pageContext] in pageContext },
                         currentTabProvider: { [unowned self] in currentTab },
                         pageContentExtractor: { [unowned self] _ in
                             onExtract?()
                             return pageContent
                         },
                         featureFlagger: featureFlagger,
                         translatePrompt: translatePrompt,
                         aiChatConversationSourceHandler: AIChatConversationSourceHandler())
    }

    private func makeSkillRunner(sourceHandler: AIChatConversationSourceHandler = AIChatConversationSourceHandler()) -> AIChatSelectionSkillRunner {
        AIChatSelectionSkillRunner(aiChatMenuConfig: config,
                                   aiChatCoordinator: coordinator,
                                   pixelFiring: pixelFiring,
                                   currentPageContextProvider: { [pageContext] in pageContext },
                                   aiChatConversationSourceHandler: sourceHandler)
    }

    private func makeAttacher() -> AIChatSelectionContextAttacher {
        AIChatSelectionContextAttacher(aiChatMenuConfig: config,
                                       aiChatCoordinator: coordinator,
                                       pixelFiring: pixelFiring,
                                       currentPageContextProvider: { [pageContext] in pageContext },
                                       aiChatConversationSourceHandler: AIChatConversationSourceHandler())
    }

}

// MARK: - Mocks

@MainActor
private final class PageContextMock: PageContextProtocol {
    var appendSelectionContextCallCount = 0
    var suppressCallCount = 0
    var requestPageContextAttachmentCallCount = 0
    var notAttachableURLs: Set<URL> = []

    func isPageAttachable(at url: URL) -> Bool {
        !notAttachableURLs.contains(url)
    }

    func appendSelectionContext(_ selection: AIChatSelectionContextData) {
        appendSelectionContextCallCount += 1
    }

    static let favicon = AIChatPageContextData.PageContextFavicon(href: "data:image/png;base64,ZmF2aWNvbg==", rel: "icon")

    func selectionWithEncodedFavicon(_ selection: AIChatSelectionContextData) -> AIChatSelectionContextData {
        AIChatSelectionContextData(id: selection.id, title: selection.title, favicon: [Self.favicon], url: selection.url,
                                   content: selection.content, truncated: selection.truncated,
                                   fullContentLength: selection.fullContentLength, wordCount: selection.wordCount)
    }

    func suppressAutoPageContextForSelectionAction() {
        suppressCallCount += 1
    }

    func requestPageContextAttachment() {
        requestPageContextAttachmentCallCount += 1
    }

    func attachLinkedPage(_ url: URL) -> Task<LinkedPageContextLoadResult?, Never> {
        Task { nil }
    }

    var linkedPageDomains = Set<String>()
}

private final class SelectionActionAIChatCoordinatorMock: AIChatCoordinating {
    var isChatPresented = false
    var revealedPrompts: [AIChatNativePrompt] = []
    var revealChatWithPromptCallCount: Int { revealedPrompts.count }
    var revealChatCallCount = 0

    func toggleSidebar() {}
    func collapseSidebar(withAnimation: Bool) {}
    func isSidebarOpen(for tabID: TabIdentifier) -> Bool { isChatPresented }
    func isSidebarOpenForCurrentTab() -> Bool { isChatPresented }
    func isChatPresentedForCurrentTab() -> Bool { isChatPresented }
    func sidebarHiddenAt(for tabID: TabIdentifier) -> Date? { nil }
    func sidebarHiddenAtForCurrentTab() -> Date? { nil }
    func hasHiddenChat(for tabID: TabIdentifier) -> Bool { false }
    var sidebarPresenceDidChangePublisher: AnyPublisher<AIChatPresenceChange, Never> { Empty().eraseToAnyPublisher() }
    func isChatFloating(for tabID: TabIdentifier) -> Bool { false }
    var chatFloatingStateDidChangePublisher: AnyPublisher<TabIdentifier, Never> { Empty().eraseToAnyPublisher() }
    func focusFloatingWindow(for tabID: TabIdentifier) {}
    func closeFloatingWindow(for tabID: TabIdentifier) {}
    func closeChat(for tabID: TabIdentifier, withAnimation: Bool) {}
    func revealChat(for prompt: AIChatNativePrompt) { revealedPrompts.append(prompt) }
    func revealChat() { revealChatCallCount += 1 }
}

private struct SelectionActionAIChatTabOpenerMock: AIChatTabOpening {
    func openAIChatTab(with trigger: AIChatOpenTrigger, behavior: LinkOpenBehavior) {}
    func openNewAIChat(in linkOpenBehavior: LinkOpenBehavior) {}
    func openVoiceSession(inSourceCollection sourceCollection: TabCollectionViewModel?, behavior: LinkOpenBehavior) {}
    func openAIChatTab(withQuery query: String, inNewTabOf windowController: MainWindowController) {}
    func openAIChatTab(withQuery query: String, inNewWindowAt droppingPoint: NSPoint) {}
}

private extension AIChatPageContextData {
    static let translatablePage = AIChatPageContextData(title: "Página", favicon: [], url: "https://example.es/", content: "Hola", truncated: false, fullContentLength: 4)
}
