//
//  TranslateOfferPresenterTests.swift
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
import Combine
import FeatureFlags_macOS
import Foundation
@_spi(Testing) import Persistence
import PrivacyConfig
import PrivacyConfigTestsUtils
@_spi(Testing) import PixelKit
import SharedTestUtilities
import Testing
import WebKit
@testable import DuckDuckGo_Privacy_Browser

@MainActor
@Suite("Translate offer in the browser tool prompt presenter")
struct TranslateOfferPresenterTests {

    private let collection: TabCollectionViewModel
    private let presenter: BrowserToolPermissionPromptPresenter
    private let pixels = PixelKitMock()
    private let setting = TranslatePagesSetting(store: InMemoryKeyValueStore(), notificationCenter: NotificationCenter())

    init() {
        collection = Self.collection(urls: ["https://a.example", "https://b.example"])
        presenter = Self.presenter(collections: [collection], setting: setting, pixels: pixels)
    }

    private static func collection(urls: [String], burnerMode: BurnerMode = .regular) -> TabCollectionViewModel {
        let tabs: [AnyTab] = urls.map { .loaded(Tab(content: .url(URL(string: $0)!, credential: nil, source: .ui), burnerMode: burnerMode)) }
        return TabCollectionViewModel(tabCollection: TabCollection(tabs: tabs), pinnedTabsManagerProvider: nil, burnerMode: burnerMode)
    }

    private static func presenter(collections: [TabCollectionViewModel], setting: TranslatePagesSetting? = nil,
                                  pixels: PixelKitMock? = nil) -> BrowserToolPermissionPromptPresenter {
        let manager = WindowControllersManagerMock()
        manager.customAllTabCollectionViewModels = collections
        let setting = setting ?? TranslatePagesSetting(store: InMemoryKeyValueStore(), notificationCenter: NotificationCenter())
        return BrowserToolPermissionPromptPresenter(windowControllersManager: manager, translatePages: setting, pixelFiring: pixels) { _, _, _ in }
    }

    private func tabID(_ index: Int) -> TabIdentifier { collection.tabCollection.tabs[index].uuid }

    private func offersIconOnly(_ tabID: TabIdentifier) -> Bool {
        presenter.translateOfferLanguageCode(for: tabID) != nil && presenter.translateOfferChoice(for: tabID) == nil
    }

    @available(iOS 16, macOS 13, *)
    @Test("A later load replaces the tab's offer, and a load in the user's language withdraws it", .timeLimit(.minutes(1)))
    func laterLoads() {
        presenter.offerTranslation(languageCode: "es", tabID: tabID(0))
        #expect(presenter.translateOfferLanguageCode(for: tabID(0)) == "es")

        presenter.offerTranslation(languageCode: "fr", tabID: tabID(0))
        #expect(presenter.translateOfferLanguageCode(for: tabID(0)) == "fr")

        presenter.offerTranslation(languageCode: nil, tabID: tabID(0))
        #expect(presenter.translateOfferLanguageCode(for: tabID(0)) == nil)
    }

    @available(iOS 16, macOS 13, *)
    @Test("The popover's Translate does not fire the icon clicked pixel", .timeLimit(.minutes(1)))
    func popoverTranslateIsNotIconClick() {
        presenter.offerTranslation(languageCode: "es", tabID: tabID(0))
        presenter.answerTranslateOffer(for: tabID(0), .translate)

        #expect(!pixels.actualFireCalls.contains { $0.pixel.name == TranslateOfferPixel.iconClicked.name })
    }

    @available(iOS 16, macOS 13, *)
    @Test("A tab's first foreign page offers the popover", .timeLimit(.minutes(1)))
    func firstOffer() {
        presenter.offerTranslation(languageCode: "es", tabID: tabID(0))

        #expect(presenter.translateOfferChoice(for: tabID(0)) != nil)
        #expect(!offersIconOnly(tabID(0)))
    }

    @available(iOS 16, macOS 13, *)
    @Test("After any answer, later foreign pages in that tab show only the icon, while other tabs still get the popover",
          .timeLimit(.minutes(1)), arguments: [TranslateOfferAnswer.translate, .noThanks, .escape, .close])
    func laterPagesShowIcon(answer: TranslateOfferAnswer) {
        presenter.offerTranslation(languageCode: "es", tabID: tabID(0))
        presenter.answerTranslateOffer(for: tabID(0), answer)
        #expect(presenter.translateOfferLanguageCode(for: tabID(0)) == nil)

        presenter.offerTranslation(languageCode: "fr", tabID: tabID(0))
        presenter.offerTranslation(languageCode: "es", tabID: tabID(1))
        #expect(offersIconOnly(tabID(0)))
        #expect(presenter.translateOfferLanguageCode(for: tabID(0)) == "fr")
        #expect(presenter.translateOfferChoice(for: tabID(1)) != nil)
    }

    @available(iOS 16, macOS 13, *)
    @Test("Clicking the icon removes it, fires only the icon clicked pixel, once, and excludes nothing, and the next foreign page shows it again",
          .timeLimit(.minutes(1)))
    func iconClick() {
        presenter.offerTranslation(languageCode: "es", tabID: tabID(0))
        presenter.answerTranslateOffer(for: tabID(0), .noThanks)
        presenter.offerTranslation(languageCode: "fr", tabID: tabID(0))
        let firedBefore = pixels.actualFireCalls.count

        presenter.translateWithIcon(for: tabID(0))
        presenter.translateWithIcon(for: tabID(0))
        #expect(presenter.translateOfferLanguageCode(for: tabID(0)) == nil)
        let fired = pixels.actualFireCalls.dropFirst(firedBefore)
        #expect(fired.map(\.pixel.name) == [TranslateOfferPixel.iconClicked.name])
        #expect(fired.first?.frequency == .dailyAndCount)
        #expect(setting.excludedLanguageCodes.isEmpty)

        presenter.offerTranslation(languageCode: nil, tabID: tabID(0))
        presenter.offerTranslation(languageCode: "de", tabID: tabID(0))
        #expect(offersIconOnly(tabID(0)))
    }

    @available(iOS 16, macOS 13, *)
    @Test("The icon is no offer to answer: answering on its tab does nothing", .timeLimit(.minutes(1)))
    func answerOnIcon() {
        presenter.offerTranslation(languageCode: "es", tabID: tabID(0))
        presenter.answerTranslateOffer(for: tabID(0), .noThanks)
        presenter.offerTranslation(languageCode: "fr", tabID: tabID(0))
        let firedBefore = pixels.actualFireCalls.count

        presenter.answerTranslateOffer(for: tabID(0), .close)
        #expect(offersIconOnly(tabID(0)))
        #expect(pixels.actualFireCalls.count == firedBefore)
    }

    @available(iOS 16, macOS 13, *)
    @Test("The icon follows the page: a page in the user's language hides it and the next foreign page shows it", .timeLimit(.minutes(1)))
    func iconFollowsPage() {
        presenter.offerTranslation(languageCode: "es", tabID: tabID(0))
        presenter.answerTranslateOffer(for: tabID(0), .escape)
        presenter.offerTranslation(languageCode: "fr", tabID: tabID(0))

        presenter.offerTranslation(languageCode: nil, tabID: tabID(0))
        #expect(presenter.translateOfferLanguageCode(for: tabID(0)) == nil)

        presenter.offerTranslation(languageCode: "it", tabID: tabID(0))
        #expect(offersIconOnly(tabID(0)))
    }

    @available(iOS 16, macOS 13, *)
    @Test("An opted-out language and Never Ask show no icon, and withdraw one already waiting", .timeLimit(.minutes(1)))
    func iconSettingGates() {
        presenter.offerTranslation(languageCode: "es", tabID: tabID(0))
        presenter.answerTranslateOffer(for: tabID(0), .noThanks)

        setting.exclude(languageCode: "fr")
        presenter.offerTranslation(languageCode: "fr", tabID: tabID(0))
        #expect(presenter.translateOfferLanguageCode(for: tabID(0)) == nil)

        presenter.offerTranslation(languageCode: "de", tabID: tabID(0))
        #expect(offersIconOnly(tabID(0)))
        setting.exclude(languageCode: "de")
        #expect(presenter.translateOfferLanguageCode(for: tabID(0)) == nil)

        presenter.offerTranslation(languageCode: "it", tabID: tabID(0))
        setting.mode = .neverAsk
        #expect(presenter.translateOfferLanguageCode(for: tabID(0)) == nil)
        presenter.offerTranslation(languageCode: "ja", tabID: tabID(0))
        #expect(presenter.translateOfferLanguageCode(for: tabID(0)) == nil)
    }

    @available(iOS 16, macOS 13, *)
    @Test("A new tab starts fresh with the popover", .timeLimit(.minutes(1)))
    func newTabStartsFresh() {
        presenter.offerTranslation(languageCode: "es", tabID: tabID(0))
        presenter.answerTranslateOffer(for: tabID(0), .noThanks)

        collection.appendNewTab(with: .url(URL(string: "https://c.example")!, credential: nil, source: .ui))
        let newTabID = tabID(2)
        presenter.offerTranslation(languageCode: "fr", tabID: newTabID)
        #expect(presenter.translateOfferChoice(for: newTabID) != nil)
    }

    @available(iOS 16, macOS 13, *)
    @Test("A queued or withdrawn offer records no language", .timeLimit(.minutes(1)))
    func withdrawnBeforeShown() async {
        presenter.offerTranslation(languageCode: "ja", tabID: tabID(1))
        presenter.offerTranslation(languageCode: nil, tabID: tabID(1))
        collection.select(at: .unpinned(1))
        for _ in 0..<20 { await Task.yield() }

        #expect(setting.offeredLanguageCodes.isEmpty)
    }

    @available(iOS 16, macOS 13, *)
    @Test("Excluding a language or choosing Never Ask withdraws offers already waiting", .timeLimit(.minutes(1)))
    func settingChangesWithdrawWaitingOffers() {
        presenter.offerTranslation(languageCode: "fr", tabID: tabID(0))
        presenter.offerTranslation(languageCode: "fr", tabID: tabID(1))
        setting.exclude(languageCode: "fr")
        #expect(presenter.translateOfferLanguageCode(for: tabID(0)) == nil)
        #expect(presenter.translateOfferLanguageCode(for: tabID(1)) == nil)

        presenter.offerTranslation(languageCode: "de", tabID: tabID(1))
        setting.mode = .neverAsk
        #expect(presenter.translateOfferLanguageCode(for: tabID(1)) == nil)
    }

    @available(iOS 16, macOS 13, *)
    @Test("The box stays ticked when the offer's popover is rebuilt on a tab switch", .timeLimit(.minutes(1)))
    func choiceSurvivesTabSwitch() {
        presenter.offerTranslation(languageCode: "es", tabID: tabID(0))
        presenter.translateOfferChoice(for: tabID(0))?.dontAskAgain = true
        collection.select(at: .unpinned(1))
        collection.select(at: .unpinned(0))

        presenter.answerTranslateOffer(for: tabID(0), .noThanks)
        #expect(setting.excludedLanguageCodes == ["es"])
    }

    @available(iOS 16, macOS 13, *)
    @Test("A ticked box excludes the language on Translate and on No Thanks, and later pages in it don't offer", .timeLimit(.minutes(1)),
          arguments: [true, false])
    func dontAskAgain(translate: Bool) {
        presenter.offerTranslation(languageCode: "es", tabID: tabID(0))
        presenter.translateOfferChoice(for: tabID(0))?.dontAskAgain = true
        presenter.answerTranslateOffer(for: tabID(0), translate ? .translate : .noThanks)
        #expect(setting.excludedLanguageCodes == ["es"])

        presenter.offerTranslation(languageCode: "es", tabID: tabID(1))
        #expect(presenter.translateOfferLanguageCode(for: tabID(1)) == nil)
        presenter.offerTranslation(languageCode: "fr", tabID: tabID(1))
        #expect(presenter.translateOfferLanguageCode(for: tabID(1)) == "fr")
    }

    @available(iOS 16, macOS 13, *)
    @Test("Each answer fires one pixel with the box's state, daily and count", .timeLimit(.minutes(1)),
          arguments: [TranslateOfferAnswer.translate, .noThanks, .escape, .close], [true, false])
    func answeredPixel(answer: TranslateOfferAnswer, dontAskAgain: Bool) {
        presenter.offerTranslation(languageCode: "es", tabID: tabID(0))
        presenter.translateOfferChoice(for: tabID(0))?.dontAskAgain = dontAskAgain
        presenter.answerTranslateOffer(for: tabID(0), answer)

        #expect(pixels.actualFireCalls == [ExpectedFireCall(pixel: TranslateOfferPixel.answered(answer, dontAskAgain: dontAskAgain),
                                                            frequency: .dailyAndCount)])
    }

    @available(iOS 16, macOS 13, *)
    @Test("An answer for a tab with no offer fires nothing", .timeLimit(.minutes(1)))
    func answerWithoutOffer() {
        presenter.answerTranslateOffer(for: tabID(0), .translate)

        #expect(pixels.actualFireCalls.isEmpty)
    }

    @available(iOS 16, macOS 13, *)
    @Test("An unticked box excludes nothing", .timeLimit(.minutes(1)))
    func unticked() {
        presenter.offerTranslation(languageCode: "es", tabID: tabID(0))
        presenter.answerTranslateOffer(for: tabID(0), .noThanks)

        #expect(setting.excludedLanguageCodes.isEmpty)
    }

    @available(iOS 16, macOS 13, *)
    @Test("Never Ask and excluded languages stop the offer, and nothing is recorded for them", .timeLimit(.minutes(1)))
    func settingGates() {
        setting.exclude(languageCode: "es")
        presenter.offerTranslation(languageCode: "es", tabID: tabID(0))
        #expect(presenter.translateOfferLanguageCode(for: tabID(0)) == nil)

        setting.mode = .neverAsk
        presenter.offerTranslation(languageCode: "fr", tabID: tabID(0))
        #expect(presenter.translateOfferLanguageCode(for: tabID(0)) == nil)
        #expect(setting.offeredLanguageCodes.isEmpty)
    }

    @available(iOS 16, macOS 13, *)
    @Test("A closed tab's offer goes away", .timeLimit(.minutes(1)))
    func closedTab() {
        let closedTabID = tabID(1)
        presenter.offerTranslation(languageCode: "es", tabID: closedTabID)
        collection.remove(at: .unpinned(1))
        presenter.offerTranslation(languageCode: "fr", tabID: tabID(0))

        #expect(presenter.translateOfferLanguageCode(for: closedTabID) == nil)
    }

    @available(iOS 16, macOS 13, *)
    @Test("A Fire Window never offers", .timeLimit(.minutes(1)))
    func burner() {
        let burner = Self.collection(urls: ["https://a.example"], burnerMode: BurnerMode(isBurner: true))
        let presenter = Self.presenter(collections: [burner])
        let tabID = burner.tabCollection.tabs[0].uuid

        presenter.offerTranslation(languageCode: "es", tabID: tabID)

        #expect(presenter.translateOfferLanguageCode(for: tabID) == nil)
    }
}

@MainActor
@Suite("Browser tool and local-model prompts take the Duck.ai button from the translate offer")
struct TranslateOfferPriorityTests {

    private let tabs: [Tab]
    private let collection: TabCollectionViewModel
    private let windowController: MainWindowController
    private let presenter: BrowserToolPermissionPromptPresenter
    private let suppressions = Suppressions()
    private let coordinator = ClientToolPermissionCoordinator(permissions: BrowserToolSitePermissions(permissionManager: PermissionManagerMock()))
    private let prompter = CapturingPrompter()

    init() {
        tabs = ["https://a.example", "https://b.example", "https://c.example"].map { Tab(content: .url(URL(string: $0)!, credential: nil, source: .ui)) }
        collection = TabCollectionViewModel(tabCollection: TabCollection(tabs: tabs), windowControllersManager: WindowControllersManagerMock())
        let mainViewController = MainViewController(tabCollectionViewModel: collection,
                                                    autofillPopoverPresenter: DefaultAutofillPopoverPresenter(pinningManager: MockPinningManager()),
                                                    aiChatSessionStore: AIChatSessionStore(featureFlagger: MockFeatureFlagger()))
        let windows = WindowControllersManagerMock()
        windowController = MainWindowController(window: MockWindow(isVisible: false), mainViewController: mainViewController,
                                                fireViewModel: Application.appDelegate.fireCoordinator.fireViewModel,
                                                themeManager: MockThemeManager())
        windows.mainWindowControllers = [windowController]
        presenter = BrowserToolPermissionPromptPresenter(windowControllersManager: windows,
                                                         translatePages: TranslatePagesSetting(store: InMemoryKeyValueStore(), notificationCenter: NotificationCenter()),
                                                         pixelFiring: suppressions.pixels) { _, _, _ in }
    }

    private func tab(_ index: Int) -> Tab { tabs[index] }

    /// Shows a tool prompt for the chat on `tab`, as Duck.ai asking to run a tool.
    private func showToolPrompt(for tab: Tab) async throws -> ClientToolPermissionPrompt {
        let coordinator = coordinator
        let prompter = prompter
        prompter.prompt = nil
        Task { _ = await coordinator.authorize(callID: UUID().uuidString, tool: SearchDownloadsBrowserTool(), prompter: prompter) }
        for _ in 0..<1000 where prompter.prompt == nil { await Task.yield() }
        let prompt = try #require(prompter.prompt)
        #expect(presenter.present(prompt, chatWebView: tab.webView, prompter: prompter))
        return prompt
    }

    /// Closes the prompt the way its chat does, so the call's authorization ends too.
    private func closeToolPrompt(_ prompt: ClientToolPermissionPrompt) {
        presenter.withdraw(requestID: prompt.requestID)
        coordinator.respond(to: prompt, decision: .dismiss, from: prompter)
    }

    private func select(_ index: Int) async {
        collection.select(at: .unpinned(index))
        for _ in 0..<20 { await Task.yield() }
    }

    private func offersIconOnly(_ tab: Tab) -> Bool {
        presenter.translateOfferLanguageCode(for: tab.uuid) != nil && presenter.translateOfferChoice(for: tab.uuid) == nil
    }

    /// Answers the first tab's offer, then loads another page.
    private func offerAndNavigateAway() {
        presenter.offerTranslation(languageCode: "es", tabID: tab(0).uuid)
        presenter.answerTranslateOffer(for: tab(0).uuid, .close)
        presenter.offerTranslation(languageCode: nil, tabID: tab(0).uuid)
    }

    @available(iOS 16, macOS 13, *)
    @Test("An offer whose popover never opened, here in a hidden window, keeps the popover for the tab's next page",
          .timeLimit(.minutes(1)))
    func offerNeverOpened() {
        presenter.offerTranslation(languageCode: "es", tabID: tab(0).uuid)
        presenter.offerTranslation(languageCode: nil, tabID: tab(0).uuid)
        presenter.offerTranslation(languageCode: "fr", tabID: tab(0).uuid)

        #expect(presenter.translateOfferChoice(for: tab(0).uuid) != nil)
    }

    @available(iOS 16, macOS 13, *)
    @Test("The icon shown pixel fires once per page, daily and count, however often the icon is revealed again", .timeLimit(.minutes(1)))
    func iconShownOncePerPage() {
        func shown() -> [ExpectedFireCall] { suppressions.pixels.actualFireCalls.filter { $0.pixel.name == TranslateOfferPixel.iconShown.name } }
        offerAndNavigateAway()
        presenter.offerTranslation(languageCode: "fr", tabID: tab(0).uuid)
        #expect(shown().isEmpty)

        presenter.iconRevealed(for: tab(0).uuid)
        presenter.iconRevealed(for: tab(0).uuid)
        presenter.iconRevealed(for: tab(1).uuid)
        #expect(shown().count == 1)
        #expect(shown().first?.frequency == .dailyAndCount)

        presenter.offerTranslation(languageCode: "de", tabID: tab(0).uuid)
        presenter.iconRevealed(for: tab(0).uuid)
        #expect(shown().count == 2)
    }

    @available(iOS 16, macOS 13, *)
    @Test("The icon waits on its tab across a tab switch", .timeLimit(.minutes(1)))
    func iconAcrossTabSwitch() async {
        offerAndNavigateAway()
        presenter.offerTranslation(languageCode: "fr", tabID: tab(0).uuid)

        await select(1)
        await select(0)
        #expect(offersIconOnly(tab(0)))
    }

    @available(iOS 16, macOS 13, *)
    @Test("A tool prompt keeps the button from the icon without reporting a suppressed offer", .timeLimit(.minutes(1)))
    func toolPromptHoldsIcon() async throws {
        offerAndNavigateAway()
        presenter.offerTranslation(languageCode: "fr", tabID: tab(0).uuid)

        let prompt = try await showToolPrompt(for: tab(0))
        #expect(presenter.translateOfferLanguageCode(for: tab(0).uuid) == nil)
        presenter.offerTranslation(languageCode: nil, tabID: tab(0).uuid)
        presenter.offerTranslation(languageCode: "de", tabID: tab(0).uuid)
        #expect(presenter.translateOfferLanguageCode(for: tab(0).uuid) == nil)
        #expect(suppressions.values.isEmpty)
        closeToolPrompt(prompt)
    }

    @available(iOS 16, macOS 13, *)
    @Test("The local-model prompt keeps the button from the icon without reporting a suppressed offer", .timeLimit(.minutes(1)))
    func localModelPromptHoldsIcon() {
        offerAndNavigateAway()
        presenter.offerTranslation(languageCode: "fr", tabID: tab(0).uuid)

        presenter.localModelPromptWillShow(in: windowController.window)
        #expect(presenter.translateOfferLanguageCode(for: tab(0).uuid) == nil)
        #expect(suppressions.values.isEmpty)

        presenter.localModelPromptDidClose()
        presenter.offerTranslation(languageCode: nil, tabID: tab(0).uuid)
        presenter.offerTranslation(languageCode: "de", tabID: tab(0).uuid)
        #expect(offersIconOnly(tab(0)))
    }

    @available(iOS 16, macOS 13, *)
    @Test("A page that qualifies while a tool prompt shows gets no offer, then or after, and is reported once", .timeLimit(.minutes(1)))
    func toolPromptShowing() async throws {
        let prompt = try await showToolPrompt(for: tab(0))

        presenter.offerTranslation(languageCode: "es", tabID: tab(1).uuid)
        closeToolPrompt(prompt)
        presenter.offerTranslation(languageCode: "es", tabID: tab(1).uuid)

        #expect(presenter.translateOfferLanguageCode(for: tab(1).uuid) == nil)
        #expect(suppressions.values == [.browserTool])
    }

    @available(iOS 16, macOS 13, *)
    @Test("A tool prompt hidden by a tab switch skips offers only on its own tab", .timeLimit(.minutes(1)))
    func toolPromptHidden() async throws {
        let prompt = try await showToolPrompt(for: tab(1))
        await select(0)

        presenter.offerTranslation(languageCode: "de", tabID: tab(2).uuid)
        presenter.offerTranslation(languageCode: "es", tabID: tab(1).uuid)

        #expect(presenter.translateOfferLanguageCode(for: tab(2).uuid) == "de")
        #expect(presenter.translateOfferLanguageCode(for: tab(1).uuid) == nil)
        #expect(suppressions.values == [.browserTool])
        closeToolPrompt(prompt)
    }

    @available(iOS 16, macOS 13, *)
    @Test("A tool prompt closes the showing offer, which doesn't return on that page, and leaves hidden ones", .timeLimit(.minutes(1)))
    func toolPromptArrives() async throws {
        presenter.offerTranslation(languageCode: "es", tabID: tab(0).uuid)
        presenter.offerTranslation(languageCode: "it", tabID: tab(2).uuid)

        let prompt = try await showToolPrompt(for: tab(1))
        #expect(presenter.translateOfferLanguageCode(for: tab(0).uuid) == nil)
        #expect(presenter.translateOfferLanguageCode(for: tab(2).uuid) == "it")
        #expect(suppressions.values == [.browserTool])

        closeToolPrompt(prompt)
        presenter.offerTranslation(languageCode: "es", tabID: tab(0).uuid)
        #expect(presenter.translateOfferLanguageCode(for: tab(0).uuid) == nil)

        presenter.offerTranslation(languageCode: nil, tabID: tab(0).uuid)
        presenter.offerTranslation(languageCode: "es", tabID: tab(0).uuid)
        #expect(presenter.translateOfferLanguageCode(for: tab(0).uuid) == "es")
        #expect(suppressions.values.count == 1)
    }

    @available(iOS 16, macOS 13, *)
    @Test("The local-model prompt closes the showing offer and skips pages that qualify while it shows", .timeLimit(.minutes(1)))
    func localModelPrompt() {
        presenter.offerTranslation(languageCode: "es", tabID: tab(0).uuid)
        presenter.offerTranslation(languageCode: "it", tabID: tab(2).uuid)

        presenter.localModelPromptWillShow(in: windowController.window)
        #expect(presenter.translateOfferLanguageCode(for: tab(0).uuid) == nil)
        #expect(presenter.translateOfferLanguageCode(for: tab(2).uuid) == "it")
        presenter.offerTranslation(languageCode: "fr", tabID: tab(1).uuid)
        #expect(presenter.translateOfferLanguageCode(for: tab(1).uuid) == nil)
        #expect(suppressions.values == [.localModel, .localModel])

        presenter.localModelPromptDidClose()
        presenter.offerTranslation(languageCode: "es", tabID: tab(0).uuid)
        #expect(presenter.translateOfferLanguageCode(for: tab(0).uuid) == nil)
        presenter.offerTranslation(languageCode: nil, tabID: tab(0).uuid)
        presenter.offerTranslation(languageCode: "es", tabID: tab(0).uuid)
        #expect(presenter.translateOfferLanguageCode(for: tab(0).uuid) == "es")
    }

    @available(iOS 16, macOS 13, *)
    @Test("A local-model prompt in another window leaves the offer alone", .timeLimit(.minutes(1)))
    func localModelPromptElsewhere() {
        presenter.offerTranslation(languageCode: "es", tabID: tab(0).uuid)

        presenter.localModelPromptWillShow(in: NSWindow())
        presenter.offerTranslation(languageCode: "fr", tabID: tab(1).uuid)

        #expect(presenter.translateOfferLanguageCode(for: tab(0).uuid) == "es")
        #expect(presenter.translateOfferLanguageCode(for: tab(1).uuid) == "fr")
        #expect(suppressions.values.isEmpty)
    }
}

/// The suppressed pixels fired so far, each daily and count.
@MainActor
private final class Suppressions {
    let pixels = PixelKitMock()

    var values: [TranslateOfferSuppressor] {
        pixels.actualFireCalls.compactMap { call in
            guard call.frequency == .dailyAndCount, case .suppressed(let suppressor)? = call.pixel as? TranslateOfferPixel else { return nil }
            return suppressor
        }
    }
}

@MainActor
private final class CapturingPrompter: ClientToolPermissionPrompting {
    var prompt: ClientToolPermissionPrompt?
    func presentClientToolPermissionPrompt(_ prompt: ClientToolPermissionPrompt) -> Bool {
        self.prompt = prompt
        return true
    }
    func withdrawClientToolPermissionPrompt(requestID: String) {}
}

@MainActor
@Suite("Whether a tab may offer to translate its page")
struct TranslateOfferEligibilityTests {

    private static func canOffer(isFeatureOn: Bool = true, isWebPage: Bool = true, showsTranslationMenuItem: Bool = true,
                                 isPageAttachable: Bool = true, isSidebarOpen: Bool = false) -> Bool {
        PageContextTabExtension.canOfferTranslation(isFeatureOn: isFeatureOn, isWebPage: isWebPage, showsTranslationMenuItem: showsTranslationMenuItem,
                                                    isPageAttachable: isPageAttachable, isSidebarOpen: isSidebarOpen)
    }

    @available(iOS 16, macOS 13, *)
    @Test("An attachable web page offers while the flag and the translate setting are on and no sidebar is open", .timeLimit(.minutes(1)))
    func eligible() {
        #expect(Self.canOffer())
    }

    @available(iOS 16, macOS 13, *)
    @Test("Any failing condition stops the offer", .timeLimit(.minutes(1)))
    func ineligible() {
        #expect(!Self.canOffer(isFeatureOn: false))
        #expect(!Self.canOffer(isWebPage: false))
        #expect(!Self.canOffer(showsTranslationMenuItem: false))
        #expect(!Self.canOffer(isPageAttachable: false))
        #expect(!Self.canOffer(isSidebarOpen: true))
    }

    @available(iOS 16, macOS 13, *)
    @Test("Turning the flag off while an offer waits withdraws it", .timeLimit(.minutes(1)))
    func flagTurnsOff() async {
        let tab = Tab(content: .url(URL(string: "https://es.example")!, credential: nil, source: .ui))
        let windows = WindowControllersManagerMock()
        windows.customAllTabCollectionViewModels = [TabCollectionViewModel(tabCollection: TabCollection(tabs: [.loaded(tab)]), pinnedTabsManagerProvider: nil)]
        let flags = MockFeatureFlagger(featuresStub: [FeatureFlag.aiChatOfferTranslationAndSummarize.rawValue: true])
        let browserTools = AIChatBrowserToolsService(featureFlagger: flags, windowControllersManager: windows, historyCoordinator: HistoryCoordinatingMock(),
                                                     bookmarkManager: MockBookmarkManager(), permissionManager: PermissionManagerMock(),
                                                     translatePages: TranslatePagesSetting(store: InMemoryKeyValueStore(), notificationCenter: NotificationCenter()))
        let pageContext = PageContextTabExtension(scriptsPublisher: Empty<UserScripts, Never>(),
                                                  webViewPublisher: Empty<WKWebView, Never>(),
                                                  contentPublisher: Empty<Tab.TabContent, Never>(),
                                                  tabID: tab.uuid,
                                                  featureFlagger: flags,
                                                  privacyConfigurationManager: MockPrivacyConfigurationManager(),
                                                  extractionPixelHandler: PageContextExtractionPixelHandler(firePixel: { _ in }),
                                                  aiChatSessionStore: MockAIChatSessionStore(),
                                                  aiChatMenuConfiguration: MockAIChatConfig(),
                                                  isLoadedInSidebar: false,
                                                  faviconManagement: FaviconManagerMock(),
                                                  linkedPageLoader: NoLinkedPageLoader(),
                                                  browserTools: browserTools)
        browserTools.permissionPrompts.offerTranslation(languageCode: "es", tabID: tab.uuid)
        #expect(browserTools.permissionPrompts.translateOfferLanguageCode(for: tab.uuid) == "es")

        flags.featuresStub[FeatureFlag.aiChatOfferTranslationAndSummarize.rawValue] = false
        flags.triggerUpdate()
        for _ in 0..<20 { await Task.yield() }

        #expect(browserTools.permissionPrompts.translateOfferLanguageCode(for: tab.uuid) == nil)
        withExtendedLifetime(pageContext) {}
    }
}

private final class NoLinkedPageLoader: LinkedPageContextLoading {
    var sessionReadDomains = Set<String>()
    func load(_ url: URL) async -> LinkedPageContextLoadResult { .prevented("") }
}
