//
//  QuerySubmittedTests.swift
//  DuckDuckGo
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

import XCTest
import UIKit
import Suggestions
import Bookmarks
import AIChat
import DesignResourcesKit
import Testing
import FeatureFlags_iOS

@testable import DuckDuckGo

class QuerySubmittedTests: XCTestCase {
    let mock = MockOmniBarDelegate()
    let sut = DefaultOmniBarViewController(
        dependencies: MockOmnibarDependency(
            voiceSearchHelper: MockVoiceSearchHelper(
                isSpeechRecognizerAvailable: true,
                voiceSearchEnabled: true)
        ),
        isFloatingUIEnabled: false
    )

    override func setUp() {
        super.setUp()
        UserDefaults(suiteName: termsSuiteName)?.removePersistentDomain(forName: termsSuiteName)
        sut.omniDelegate = mock
    }

    override func tearDown() {
        UserDefaults(suiteName: termsSuiteName)?.removePersistentDomain(forName: termsSuiteName)
        mock.clear()
        super.tearDown()
    }

    func testValidAddressSubmissions() {
        let validQueries = [
            ("www.test.com", "http://www.test.com/"),
            ("http://[::1]:80", "http://[::1]/"),
            ("http://example.com/path?query=123", "http://example.com/path?query=123"),
            (" www.test.com ", "http://www.test.com/")
        ]

        for (query, expected) in validQueries {
            assertQuerySubmission(query: query, expected: expected)
        }
    }

    func testInvalidAddressSubmissions() {
        let invalidQueries = [
            "16385-12228.75",
            "invalid-url",
            "12345"
        ]

        for query in invalidQueries {
            assertQuerySubmission(query: query, expected: query)
        }
    }

    func testSuggestionSelectionCallsDelegate() {
        mock.suggestion = .website(url: URL(string: "www.testing.com")!)

        sut.onQuerySubmitted()

        XCTAssertTrue(mock.wasOnOmniSuggestionSelectedCalled)
        XCTAssertFalse(mock.wasOnOmniQuerySubmittedCalled)
    }

    func testInlineCompletedPairingURLUsesTheTypedSubmissionDelegate() throws {
        let field = try XCTUnwrap(sut.barView.textField)
        field.text = "duck.ai/pair"
        let completionStart = try XCTUnwrap(field.position(from: field.beginningOfDocument, offset: "duck.a".count))
        field.selectedTextRange = field.textRange(from: completionStart, to: field.endOfDocument)

        sut.onQuerySubmitted()

        let url = try XCTUnwrap(URL(string: mock.query))
        XCTAssertEqual(url.host, "duck.ai")
        XCTAssertEqual(url.path, "/pair")
        XCTAssertFalse(mock.wasOnOmniSuggestionSelectedCalled)
    }

    func testExplicitPairingURLSuggestionDoesNotUseTheTypedSubmissionDelegate() {
        mock.suggestion = .website(url: URL(string: "https://duck.ai/pair")!)
        sut.barView.textField.text = "duck.a"

        sut.onQuerySubmitted()

        XCTAssertTrue(mock.wasOnOmniSuggestionSelectedCalled)
        XCTAssertFalse(mock.wasOnOmniQuerySubmittedCalled)
    }

    func testEmptyQueryDoesNotCallDelegate() {
        sut.barView.textField.text = ""
        sut.onQuerySubmitted()

        XCTAssertFalse(mock.wasOnOmniQuerySubmittedCalled)
        XCTAssertFalse(mock.wasOnOmniSuggestionSelectedCalled)
    }

    func testBlankQueryDoesNotCallDelegate() {
        sut.barView.textField.text = "   "
        sut.onQuerySubmitted()

        XCTAssertFalse(mock.wasOnOmniQuerySubmittedCalled)
        XCTAssertFalse(mock.wasOnOmniSuggestionSelectedCalled)
    }

    func testWhenSubmittingValidURLInIPadDuckAIModeThenSubmitsAsQuery() {
        sut.loadViewIfNeeded()
        sut.setSelectedTextEntryMode(TextEntryMode.aiChat)

        let textView = UITextView()
        textView.text = "https://example.com/path"

        let shouldChange = sut.textView(textView,
                                        shouldChangeTextIn: NSRange(location: textView.text.count, length: 0),
                                        replacementText: "\n")

        XCTAssertFalse(shouldChange)
        XCTAssertTrue(mock.wasOnOmniQuerySubmittedCalled)
        XCTAssertEqual(mock.query, "https://example.com/path")
        XCTAssertFalse(mock.wasOnPromptSubmittedCalled)
    }

    func testWhenSubmittingTextInIPadDuckAIModeThenSubmitsAsPrompt() {
        sut.loadViewIfNeeded()
        sut.setSelectedTextEntryMode(TextEntryMode.aiChat)

        let textView = UITextView()
        textView.text = "best places to visit in japan"

        let shouldChange = sut.textView(textView,
                                        shouldChangeTextIn: NSRange(location: textView.text.count, length: 0),
                                        replacementText: "\n")

        XCTAssertFalse(shouldChange)
        XCTAssertTrue(mock.wasOnPromptSubmittedCalled)
        XCTAssertEqual(mock.promptQuery, "best places to visit in japan")
        XCTAssertFalse(mock.wasOnOmniQuerySubmittedCalled)
    }

    // MARK: - Clear button visibility (iPad duck.ai expanded panel)

    func testWhenSearchAreaExpandedAndDuckAIFieldEmptyThenClearButtonIsHidden() throws {
        sut.loadViewIfNeeded()
        let expandable = try XCTUnwrap(sut.expandableBarView, "iPad omni bar should expose an expandable bar view")

        // Set the text after expanding: expansion transfers the (empty) search field text into the
        // aiChatTextView, so seeding it beforehand would be overwritten.
        expandable.setSearchAreaExpanded(true, animated: false)
        expandable.aiChatTextView.text = ""
        XCTAssertTrue(expandable.isSearchAreaExpanded, "Precondition: the duck.ai panel must be expanded")

        // A text-editing state reports showClear == true; before the fix the clear button followed
        // the state machine and lingered over the empty duck.ai field (the reported bug).
        let textEditingState = LargeOmniBarState.BrowsingTextEditingState(dependencies: MockOmnibarDependency(), isLoading: false)
        XCTAssertTrue(textEditingState.showClear)
        XCTAssertTrue(sut.shouldHideClearButton(for: textEditingState))
    }

    func testWhenSearchAreaExpandedAndDuckAIFieldHasTextThenClearButtonIsVisible() throws {
        sut.loadViewIfNeeded()
        let expandable = try XCTUnwrap(sut.expandableBarView)

        // Set the text after expanding: expansion transfers the (empty) search field text into the
        // aiChatTextView, so seeding it beforehand would be overwritten.
        expandable.setSearchAreaExpanded(true, animated: false)
        expandable.aiChatTextView.text = "best places to visit in japan"
        XCTAssertTrue(expandable.isSearchAreaExpanded, "Precondition: the duck.ai panel must be expanded")

        let textEditingState = LargeOmniBarState.BrowsingTextEditingState(dependencies: MockOmnibarDependency(), isLoading: false)
        XCTAssertFalse(sut.shouldHideClearButton(for: textEditingState))
    }

    func testWhenSearchAreaNotExpandedThenClearButtonFollowsStateShowClear() throws {
        sut.loadViewIfNeeded()
        let expandable = try XCTUnwrap(sut.expandableBarView)

        // Not expanded: the search text field governs, so the state machine's showClear is
        // authoritative regardless of the (unused) aiChatTextView content.
        expandable.aiChatTextView.text = "stale text"
        expandable.setSearchAreaExpanded(false, animated: false)

        let dependencies = MockOmnibarDependency()
        XCTAssertFalse(sut.shouldHideClearButton(for: LargeOmniBarState.BrowsingTextEditingState(dependencies: dependencies, isLoading: false)))
        XCTAssertTrue(sut.shouldHideClearButton(for: LargeOmniBarState.BrowsingEmptyEditingState(dependencies: dependencies, isLoading: false)))
    }

    // MARK: - Layout (iPad duck.ai expanded panel)

    func testWhenIPadDuckAIPanelIsExpandedThenTheTextStopsAboveTheButtonRow() throws {
        let omniBarView = try expandDuckAIPanel(of: sut)
        omniBarView.layoutIfNeeded()

        let textFrame = omniBarView.aiChatTextView.convert(omniBarView.aiChatTextView.bounds, to: omniBarView)
        let sendFrame = omniBarView.aiChatSendButton.convert(omniBarView.aiChatSendButton.bounds, to: omniBarView)
        XCTAssertGreaterThan(textFrame.height, 0)
        XCTAssertLessThanOrEqual(textFrame.maxY, sendFrame.minY)
    }

    // MARK: - Terms of Service disclaimer (iPad duck.ai expanded panel)

    func testWhenTheTermsDisclaimerIsShownInIPadDuckAIModeThenReturnAddsANewLine() throws {
        let sut = makeSUTShowingTermsOfService()
        let omniBarView = try expandDuckAIPanel(of: sut)
        omniBarView.aiChatTextView.text = "best places to visit in japan"

        let shouldChange = sut.textView(omniBarView.aiChatTextView,
                                        shouldChangeTextIn: NSRange(location: omniBarView.aiChatTextView.text.count, length: 0),
                                        replacementText: "\n")

        XCTAssertTrue(shouldChange)
        XCTAssertFalse(mock.wasOnPromptSubmittedCalled)
        XCTAssertEqual(omniBarView.aiChatTextView.keyboardType, .default, "The web-search keyboard would draw Return as Go")
    }

    func testWhenTheTermsDisclaimerIsShownInIPadDuckAIModeThenSendReadsAsk() throws {
        let sut = makeSUTShowingTermsOfService()
        let omniBarView = try expandDuckAIPanel(of: sut)

        // Typing refreshes the button this way; `textViewDidChange` itself would collapse the panel
        // here, since a windowless text view can't hold focus.
        omniBarView.aiChatTextView.text = "best places to visit in japan"
        omniBarView.updateAIChatSendButton(hasText: true)
        omniBarView.layoutIfNeeded()

        let sendButton = omniBarView.aiChatSendButton
        XCTAssertEqual(sendButton.title(for: .normal), UserText.duckAIAskButtonTitle)
        XCTAssertNil(sendButton.image(for: .normal))
        XCTAssertEqual(sendButton.accessibilityLabel, UserText.duckAIAskButtonTitle)
        let titleWidth = try XCTUnwrap(sendButton.titleLabel).intrinsicContentSize.width
        XCTAssertGreaterThan(sendButton.bounds.width, titleWidth)
    }

    func testWhenTheTermsDisclaimerNamesCreateInIPadDuckAIModeThenSendReadsCreate() throws {
        let sut = makeSUTShowingTermsOfService()
        let omniBarView = try expandDuckAIPanel(of: sut)

        omniBarView.termsOfServiceSendButton = .create
        omniBarView.updateAIChatSendButton(hasText: true)

        XCTAssertEqual(omniBarView.aiChatSendButton.title(for: .normal), UserText.duckAICreateButtonTitle)
        XCTAssertEqual(omniBarView.aiChatSendButton.accessibilityLabel, UserText.duckAICreateButtonTitle)
        XCTAssertEqual(omniBarView.aiChatTextView.keyboardType, .default, "Return still adds a new line")
    }

    func testWhenTheTermsDisclaimerIsShownInIPadDuckAIModeThenAnEmptyPromptShowsADisabledAskUntilTyping() throws {
        let sut = makeSUTShowingTermsOfService()
        let omniBarView = try expandDuckAIPanel(of: sut)
        let sendButton = omniBarView.aiChatSendButton

        XCTAssertEqual(sendButton.title(for: .normal), UserText.duckAIAskButtonTitle, "Ask stands in for the voice button")
        XCTAssertNil(sendButton.image(for: .normal))
        XCTAssertFalse(sendButton.isEnabled)

        omniBarView.aiChatTextView.text = "best places to visit in japan"
        omniBarView.updateAIChatSendButton(hasText: true)

        XCTAssertEqual(sendButton.title(for: .normal), UserText.duckAIAskButtonTitle)
        XCTAssertTrue(sendButton.isEnabled)
    }

    func testWhenAskIsEnabledInIPadFireModeThenItUsesThePrimaryButtonFill() throws {
        let sut = makeSUTShowingTermsOfService()
        let omniBarView = try expandDuckAIPanel(of: sut)
        omniBarView.refreshFireMode(fireMode: true)

        omniBarView.aiChatTextView.text = "best places to visit in japan"
        omniBarView.updateAIChatSendButton(hasText: true)

        let sendButton = omniBarView.aiChatSendButton
        XCTAssertEqual(sendButton.title(for: .normal), UserText.duckAIAskButtonTitle)
        assertColor(sendButton.backgroundColor, matches: .buttonsPrimaryDefault)
        assertColor(sendButton.tintColor, matches: .buttonsPrimaryText)
    }

    func testWhenTermsAreAlreadyAcceptedThenAnEmptyIPadDuckAIPromptShowsTheVoiceButton() throws {
        termsStore.recordWebReport()
        let sut = makeSUTShowingTermsOfService()
        let omniBarView = try expandDuckAIPanel(of: sut)

        XCTAssertNil(omniBarView.aiChatSendButton.title(for: .normal))
        XCTAssertNotNil(omniBarView.aiChatSendButton.image(for: .normal))
        XCTAssertTrue(omniBarView.aiChatSendButton.isEnabled)
    }

    func testWhenTermsAreAlreadyAcceptedThenIPadDuckAIReturnSubmitsAndSendKeepsItsArrow() throws {
        termsStore.recordWebReport()
        let sut = makeSUTShowingTermsOfService()
        let omniBarView = try expandDuckAIPanel(of: sut)
        omniBarView.aiChatTextView.text = "best places to visit in japan"
        omniBarView.updateAIChatSendButton(hasText: true)

        XCTAssertNil(omniBarView.aiChatSendButton.title(for: .normal))

        let shouldChange = sut.textView(omniBarView.aiChatTextView,
                                        shouldChangeTextIn: NSRange(location: omniBarView.aiChatTextView.text.count, length: 0),
                                        replacementText: "\n")

        XCTAssertFalse(shouldChange)
        XCTAssertTrue(mock.wasOnPromptSubmittedCalled)
        XCTAssertEqual(mock.promptTermsAccepted, false, "Only Ask or Create claims acceptance")
        XCTAssertEqual(omniBarView.aiChatTextView.keyboardType, .webSearch)
    }

    /// Same as iPhone: Ask with the disclaimer on screen accepts, so duck.ai doesn't show its own card for this prompt.
    func testWhenAskIsTappedWithTheTermsDisclaimerShownInIPadDuckAIModeThenThePromptCarriesTermsAccepted() throws {
        let sut = makeSUTShowingTermsOfService()
        let omniBarView = try expandDuckAIPanel(of: sut)
        omniBarView.aiChatTextView.text = "best places to visit in japan"

        sut.onAIChatSendPressed()

        XCTAssertTrue(mock.wasOnPromptSubmittedCalled)
        XCTAssertEqual(mock.promptTermsAccepted, true)
        XCTAssertTrue(termsStore.hasAccepted)
    }

    func testWhenAskIsTappedAfterAnEarlierAcceptanceInIPadDuckAIModeThenThePromptCarriesTermsAccepted() throws {
        termsStore.recordWebReport()
        let sut = makeSUTShowingTermsOfService()
        let omniBarView = try expandDuckAIPanel(of: sut)
        omniBarView.aiChatTextView.text = "best places to visit in japan"

        sut.onAIChatSendPressed()

        XCTAssertEqual(mock.promptTermsAccepted, true)
    }

    // MARK: - Helper Methods

    private var termsSuiteName: String { String(describing: type(of: self)) + ".terms" }

    private var termsStore: DuckAiTermsOfServiceStore {
        DuckAiTermsOfServiceStore(keyValueStore: UserDefaults(suiteName: termsSuiteName)!)
    }

    private func assertColor(_ color: UIColor?, matches expected: DesignSystemColor,
                             file: StaticString = #filePath, line: UInt = #line) {
        for style in [UIUserInterfaceStyle.light, .dark] {
            let traits = UITraitCollection(userInterfaceStyle: style)
            XCTAssertEqual(color?.resolvedColor(with: traits), UIColor(designSystemColor: expected).resolvedColor(with: traits),
                           "\(style == .light ? "Light" : "Dark") mode", file: file, line: line)
        }
    }

    private func makeSUTShowingTermsOfService() -> DefaultOmniBarViewController {
        let featureFlagger = MockFeatureFlagger(enabledFeatureFlags: [.duckAINativeTermsOfService])
        let sut = DefaultOmniBarViewController(dependencies: MockOmnibarDependency(featureFlagger: featureFlagger),
                                               isFloatingUIEnabled: false,
                                               termsOfServiceStore: termsStore)
        sut.omniDelegate = mock
        return sut
    }

    private func expandDuckAIPanel(of sut: DefaultOmniBarViewController) throws -> DefaultOmniBarView {
        sut.loadViewIfNeeded()
        sut.setSelectedTextEntryMode(TextEntryMode.aiChat)
        let omniBarView = try XCTUnwrap(sut.barView as? DefaultOmniBarView)
        omniBarView.frame = CGRect(x: 0, y: 0, width: 1024, height: DefaultOmniBarView.expectedHeight)
        omniBarView.setSearchAreaExpanded(true, animated: false)
        return omniBarView
    }

    private func assertQuerySubmission(query: String, expected: String) {
        sut.barView.textField.text = query
        sut.onQuerySubmitted()

        XCTAssertEqual(mock.query, expected)
        XCTAssertFalse(mock.wasOnOmniSuggestionSelectedCalled)
    }
}

@MainActor
final class NewTabPageAppOpenFocusTests {

    @available(iOS 16, macOS 13, *)
    @Test("Legacy input focus includes the iPad Duck.ai text view", .timeLimit(.minutes(1)))
    func legacyInputFocusIncludesIPadDuckAI() throws {
        let sut = DefaultOmniBarViewController(dependencies: MockOmnibarDependency(),
                                               isFloatingUIEnabled: false)
        let removeWindow = hostInKeyWindow(sut, size: CGSize(width: 1024, height: 768))
        defer {
            sut.endEditing()
            removeWindow()
        }
        let omnibar: any OmniBar = sut
        #expect(!omnibar.isInputFirstResponder)

        sut.beginEditing(animated: false)
        #expect(sut.barView.textField.isFirstResponder)
        #expect(omnibar.isTextFieldEditing)
        #expect(omnibar.isInputFirstResponder)

        let expandable = try #require(sut.expandableBarView)
        expandable.setSearchAreaExpanded(true, animated: false)
        #expect(expandable.aiChatTextView.isFirstResponder)
        #expect(!omnibar.isTextFieldEditing)
        #expect(omnibar.isInputFirstResponder)

        var ordinaryDidFocus: Bool?
        sut.beginEditingAutomatically { ordinaryDidFocus = $0 }
        #expect(ordinaryDidFocus == true)

        var didFocus: Bool?
        sut.beginEditingOnNewTabPageAppOpen(isRequestValid: { true }) { didFocus = $0 }
        #expect(didFocus == true)
        #expect(omnibar.isInputFirstResponder)

        sut.endEditing()
        #expect(!omnibar.isInputFirstResponder)
    }

    @available(iOS 16, macOS 13, *)
    @Test("App-open New Tab focus goes through the unified input's app-open activation", .timeLimit(.minutes(1)))
    func appOpenFocusUsesUnifiedInputActivation() {
        let sut = DefaultOmniBarViewController(dependencies: MockOmnibarDependency(),
                                               isFloatingUIEnabled: false)
        let activation = MockNewTabPageInputActivation()
        sut.unifiedToggleInputOmnibarActivating = activation
        let removeWindow = hostInKeyWindow(sut, size: CGSize(width: 390, height: 844))
        defer { removeWindow() }
        var didFocus: Bool?

        sut.beginEditingOnNewTabPageAppOpen(isRequestValid: { true }) { didFocus = $0 }

        #expect(activation.usedAutomaticFocus)
        #expect(!activation.usedOrdinaryFocus)
        #expect(didFocus == true)
    }

    @available(iOS 16, macOS 13, *)
    @Test("App-open fallback focuses mounted legacy input only for a valid request", .timeLimit(.minutes(1)),
          arguments: [false, true])
    func appOpenFocusWithoutUnifiedInput(isRequestValid: Bool) {
        let sut = DefaultOmniBarViewController(dependencies: MockOmnibarDependency(),
                                               isFloatingUIEnabled: false)
        let removeWindow = hostInKeyWindow(sut, size: CGSize(width: 390, height: 844))
        defer {
            sut.barView.textField.resignFirstResponder()
            removeWindow()
        }
        #expect(sut.barView.textField.window != nil)
        var actualResult: Bool?

        sut.beginEditingOnNewTabPageAppOpen(isRequestValid: { isRequestValid }) { actualResult = $0 }

        #expect(sut.barView.textField.isFirstResponder == isRequestValid)
        #expect(actualResult == isRequestValid)
    }

    @available(iOS 16, macOS 13, *)
    @Test("Ordinary automatic focus waits for unified input to accept it", .timeLimit(.minutes(1)),
          arguments: [false, true])
    func ordinaryAutomaticFocusWaitsForAcceptance(didFocus: Bool) {
        let sut = DefaultOmniBarViewController(dependencies: MockOmnibarDependency(),
                                               isFloatingUIEnabled: false)
        let activation = MockNewTabPageInputActivation()
        sut.unifiedToggleInputOmnibarActivating = activation
        sut.loadViewIfNeeded()
        var isRequestValid = true
        var results: [Bool] = []

        sut.beginEditingAutomatically(isRequestValid: { isRequestValid }) { results.append($0) }

        #expect(activation.usedOrdinaryFocus)
        #expect(!activation.usedAutomaticFocus)
        #expect(results.isEmpty)
        #expect(activation.ordinaryFocusRequestIsValid?() == true)
        activation.ordinaryFocusCompletion?(didFocus)
        #expect(results == [didFocus])
        isRequestValid = false
        #expect(activation.ordinaryFocusRequestIsValid?() == false)
    }

    @available(iOS 16, macOS 13, *)
    @Test("Ordinary automatic legacy focus reports actual first responder", .timeLimit(.minutes(1)),
          arguments: [false, true])
    func ordinaryAutomaticLegacyFocus(mounted: Bool) {
        let sut = DefaultOmniBarViewController(dependencies: MockOmnibarDependency(),
                                               isFloatingUIEnabled: false)
        sut.loadViewIfNeeded()
        let removeWindow = mounted ? hostInKeyWindow(sut, size: CGSize(width: 390, height: 844)) : {}
        defer {
            sut.endEditing()
            removeWindow()
        }
        var result: Bool?

        sut.beginEditingAutomatically { result = $0 }

        #expect(result == mounted)
        #expect(sut.isInputFirstResponder == mounted)
    }

    /// Makes a window hosting `viewController` key and returns the closure that hides it and restores the previous key window.
    private func hostInKeyWindow(_ viewController: UIViewController, size: CGSize) -> () -> Void {
        let window = UIWindow(frame: CGRect(origin: .zero, size: size))
        let previousKeyWindow = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
            .flatMap(\.windows).first(where: \.isKeyWindow)
        window.rootViewController = viewController
        window.makeKeyAndVisible()
        window.layoutIfNeeded()
        return {
            window.isHidden = true
            window.rootViewController = nil
            previousKeyWindow?.makeKey()
        }
    }
}

@MainActor
private final class MockNewTabPageInputActivation: UnifiedToggleInputOmnibarActivating {
    var usedAutomaticFocus = false
    var usedOrdinaryFocus = false
    var ordinaryFocusCompletion: ((Bool) -> Void)?
    var ordinaryFocusRequestIsValid: (() -> Bool)?

    func activateFromOmnibarIfNeeded(currentText: String?, tapped: Bool,
                                     textEntryMode: TextEntryMode?, isRequestValid: @escaping () -> Bool,
                                     onFocus: ((Bool) -> Void)?) -> UnifiedToggleInputActivationDecision {
        usedOrdinaryFocus = true
        ordinaryFocusRequestIsValid = isRequestValid
        ordinaryFocusCompletion = onFocus
        return .intercept
    }

    func activateFromOmnibarOnAppOpenIfNeeded(currentText: String?, isRequestValid: @escaping () -> Bool,
                                              completion: @escaping (Bool) -> Void) -> UnifiedToggleInputActivationDecision {
        usedAutomaticFocus = true
        completion(isRequestValid())
        return .intercept
    }
}

final class MockOmniBarDelegate: OmniBarDelegate {
    var homePressedCount = 0

    func onHomePressed() {
        homePressedCount += 1
    }


    var query: String = ""
    var promptQuery: String = ""
    var promptTermsAccepted: Bool?
    var suggestion: Suggestion?
    var promptControlValues: IPadDuckAIControlValues?
    var onPromptSubmittedAction: (() -> Void)?
    var tabAttachmentSourceProvider: ((Tab) -> MultiTabAttachmentSource?)?
    var onTabMentionSuggestionsChangedAction: (([MultiTabMentionController.Suggestion]?) -> Void)?
    var wasOnOmniQuerySubmittedCalled = false
    var wasOnPromptSubmittedCalled = false
    var wasOnOmniSuggestionSelectedCalled = false

    func onOmniQuerySubmitted(_ query: String) {
        wasOnOmniQuerySubmittedCalled = true
        self.query = query
    }

    func onOmniSuggestionSelected(_ suggestion: Suggestion) {
        wasOnOmniSuggestionSelectedCalled = true
    }

    func clear() {
        query = ""
        promptQuery = ""
        promptTermsAccepted = nil
        suggestion = nil
        promptControlValues = nil
        onPromptSubmittedAction = nil
        wasOnOmniQuerySubmittedCalled = false
        wasOnPromptSubmittedCalled = false
        wasOnOmniSuggestionSelectedCalled = false
    }

    func selectedSuggestion() -> Suggestion? {
        return suggestion
    }

    func isSuggestionTrayVisible() -> Bool {
        false
    }

    func omnibarTabAttachmentSource(for tab: Tab) -> MultiTabAttachmentSource? {
        tabAttachmentSourceProvider?(tab)
    }

    func onTabMentionSuggestionsChanged(_ suggestions: [MultiTabMentionController.Suggestion]?) {
        onTabMentionSuggestionsChangedAction?(suggestions)
    }

    // MARK: - Unused methods
    func onSelectFavorite(_ favorite: BookmarkEntity) {

    }

    func didRequestCurrentURL() -> URL? {
        return nil
    }

    @MainActor
    func onPromptSubmitted(_ query: String, tools: [AIChatRAGTool]?, controlValues: IPadDuckAIControlValues, termsAccepted: Bool,
                           tabAttachmentRequest: MultiTabAttachmentRequest?) {
        tabAttachmentRequest?.cancel()
        wasOnPromptSubmittedCalled = true
        promptQuery = query
        promptControlValues = controlValues
        promptTermsAccepted = termsAccepted
        onPromptSubmittedAction?()
    }

    func onAbortPressed() {
    }

    func onEditingEnd() -> OmniBarEditingEndResult {
        return .dismissed
    }

    func onClearTextPressed() {
    }

    func onEnterPressed() {
    }

    func onVoiceSearchPressed() {
    }

    func onTextFieldWillBeginEditing(_ omniBar: DuckDuckGo.OmniBarView, tapped: Bool) {
    }

    func onTextFieldDidBeginEditing(_ omniBar: DuckDuckGo.OmniBarView) -> Bool {
        return false
    }
    
    func onBackPressed() {
    }

    func onForwardPressed() {
    }

    func onDidBeginEditing() { }

    func onDidEndEditing() { }

    func onCustomizableButtonPressed() { }

    func onEditFavorite(_ favorite: Bookmarks.BookmarkEntity) {}

    func isCurrentTabFireTab() -> Bool { false }

}
