//
//  AddressBarTextField.swift
//
//  Copyright © 2020 DuckDuckGo. All rights reserved.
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

import AddressBarPerformance
import AIChat
import AppKit
import BrowserServicesKit
import Carbon.HIToolbox
import Combine
import Common
import DesignResourcesKit
import FoundationExtensions
import os.log
import PixelKit
import Subscription
import Suggestions
import UIComponents
import WebExtensions

protocol AddressBarTextFieldFocusDelegate: AnyObject {
    func addressBarDidFocus(_ addressBarTextField: AddressBarTextField)
    func addressBarDidLoseFocus(_ addressBarTextField: AddressBarTextField)
}

final class AddressBarTextField: NSTextField {

    override class var cellClass: AnyClass? {
        get {
            AddressBarTextFieldCell.self
        }
        set {
            // NO-OP
        }
    }

    weak var tabCollectionViewModel: TabCollectionViewModel? {
        didSet {
            subscribeToSelectedTabViewModel()
        }
    }

    var suggestionContainerViewModel: SuggestionContainerViewModel? {
        didSet {
            guard suggestionContainerViewModel != nil else { return }
            initSuggestionWindow()
            subscribeToSuggestionResult()
            subscribeToSelectedSuggestionViewModel()
        }
    }

    private var isHomePage: Bool {
        tabCollectionViewModel?.selectedTabViewModel?.tab.content == .newtab
    }

    private var isBurner: Bool {
        tabCollectionViewModel?.isBurner ?? false
    }

    private var themeManager: ThemeManaging = NSApp.delegateTyped.themeManager

    private var suggestionResultCancellable: AnyCancellable?
    private var selectedSuggestionViewModelCancellable: AnyCancellable?
    private var selectedTabViewModelCancellable: AnyCancellable?
    private var addressBarStringCancellable: AnyCancellable?
    private var contentTypeCancellable: AnyCancellable?
    private var windowFrameCancellable: AnyCancellable?
    private var sharedTextStateCancellable: AnyCancellable?

    private var performanceCoordinator: AddressBarPerformanceCoordinator?
    private var perfTerminatorCancellables: Set<AnyCancellable> = []
    private var perfAIModeTerminatorCancellable: AnyCancellable?

    weak var onboardingDelegate: OnboardingAddressBarReporting?
    weak var focusDelegate: AddressBarTextFieldFocusDelegate?
    weak var searchPreferences: SearchPreferences?
    weak var tabsPreferences: TabsPreferences?

    weak var sharedTextState: AddressBarSharedTextState? {
        didSet {
            subscribeToSharedTextState()
        }
    }
    weak var customToggleControl: NSControl?

    /// Flag to prevent loops when updating value from shared state
    private var isUpdatingFromSharedState = false

    private enum TextDidChangeEventType {
        case none
        case userAppendingTextToTheEnd
        case userModifiedText
    }
    // flag when updating the Value from `handleTextDidChange()`
    private var currentTextDidChangeEvent: TextDidChangeEventType = .none

    // MARK: - Lifecycle

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)

        setUpEditingAndDragging()
    }

    required init?(coder: NSCoder) {
        fatalError("\(Self.self): Bad initializer")
    }

    override func awakeFromNib() {
        super.awakeFromNib()

        setUpEditingAndDragging()
    }

    private func setUpEditingAndDragging() {
        allowsEditingTextAttributes = true
        super.delegate = self

        // Without a content type, AppKit's AutoFill guesses the field may want a one-time code and flashes an empty panel on focus.
        if #available(macOS 14.0, *) {
            contentType = .URL
        }

        registerForDraggedTypes([.string, .URL, .fileURL])
    }

    deinit {
#if DEBUG
        // Check that suggestion window deallocates
        if let suggestionWindow = suggestionWindowController?.window {
            suggestionWindow.ensureObjectDeallocated(after: 1.0, do: .interrupt)
        }

        // Check that suggestion view controller deallocates
        if isLazyVar(named: "suggestionViewController", initializedIn: self) {
            suggestionViewController.ensureObjectDeallocated(after: 1.0, do: .interrupt)
        }
#endif
    }

    override func mouseDown(with event: NSEvent) {
        super.mouseDown(with: event)
        currentEditor()?.selectAll(self)
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        perfTerminatorCancellables.removeAll()
        if let window {
            performanceCoordinator?.attach(to: window)
            /// `object: nil` + filter inside the sink — passing `object: window` makes the subscription
            /// strong-retain it, forming a cycle through `perfTerminatorCancellables` that keeps the
            /// whole view tree alive (the window can't dealloc, so `viewDidMoveToWindow(nil)` never runs
            /// to clear the cancellables).
            NotificationCenter.default.publisher(for: NSWindow.didResignKeyNotification)
                .sink { [weak self] notification in
                    guard let self, (notification.object as? NSWindow) === self.window else { return }
                    self.performanceCoordinator?.terminateInteraction()
                }
                .store(in: &perfTerminatorCancellables)
            NotificationCenter.default.publisher(for: NSApplication.didResignActiveNotification)
                .sink { [weak self] _ in self?.performanceCoordinator?.terminateInteraction() }
                .store(in: &perfTerminatorCancellables)
        } else {
            performanceCoordinator?.detach()
        }
    }

    // MARK: Observation

    private func subscribeToSuggestionResult() {
        suggestionResultCancellable = suggestionContainerViewModel?.suggestionContainer.$result
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                guard let self,
                      let viewModel = self.suggestionContainerViewModel,
                      viewModel.numberOfRows > 0 else { return }
                self.performanceCoordinator?.markSuggestionsUpdated()
                self.showSuggestionWindow()
            }
    }

    private func subscribeToSelectedSuggestionViewModel() {
        selectedSuggestionViewModelCancellable = suggestionContainerViewModel?.$selectedSuggestionViewModel
            .sink { [weak self] selectedSuggestionViewModel in
                self?.displaySelectedSuggestionViewModel(selectedSuggestionViewModel)
            }
    }

    private func subscribeToSelectedTabViewModel() {
        selectedTabViewModelCancellable = tabCollectionViewModel?.$selectedTabViewModel
            .compactMap { $0 }
            .sink { [weak self] selectedTabViewModel in
                guard let self else { return }
                performanceCoordinator?.terminateInteraction()
                hideSuggestionWindow()
                /// Point sharedTextState at the incoming tab before `restoreValueIfPossible` runs. Otherwise
                /// `updateValue`'s `sharedTextState?.reset()` would clear the OUTGOING tab's state (including the
                /// per-tab duck.ai flag), wiping the persistent duck.ai mode from the tab we just left.
                sharedTextState = selectedTabViewModel.addressBarSharedTextState
                subscribeToAddressBarString(selectedTabViewModel: selectedTabViewModel)
                subscribeToContentType(selectedTabViewModel: selectedTabViewModel)
            }
    }

    private func subscribeToContentType(selectedTabViewModel: TabViewModel) {
        contentTypeCancellable = selectedTabViewModel.tab.$content
            .sink { [weak self] contentType in
                guard let self else { return }

                let barStyleProvider = themeManager.theme.addressBarStyleProvider
                let newTabFontSize = barStyleProvider.newTabOrHomePageAddressBarFontSize
                let defaultFontSize = barStyleProvider.defaultAddressBarFontSize
                self.font = .systemFont(ofSize: contentType == .newtab ? newTabFontSize : defaultFontSize)
            }
    }

    /// Pins `value` to `.text(sharedTextState.text, userTyped: true)` for the unfocused duck.ai state so the
    /// bar renders the preserved prompt (or an empty string that triggers the "Ask anything privately"
    /// placeholder) even when the underlying tab has a URL loaded — without this, entering unfocused duck.ai
    /// on a browsing tab would leave `value = .url(...)` and the bar would render the URL + privacy indicators.
    /// Call at transitions that enter `.inactiveWithAIChat` — NOT from `updateView`, because assigning `value`
    /// fires the `$value` sink which re-enters `updateView` and would recurse forever.
    func applyDuckAIUnfocusedValue() {
        /// `textForSingleLineDisplay` collapses any newline (LF / CR / CRLF / Unicode line
        /// separators) to a space — the address bar is single-line and a multi-line prompt would
        /// otherwise render with broken vertical alignment.
        let text = sharedTextState?.textForSingleLineDisplay ?? ""
        let target: Value = .text(text, userTyped: true)
        guard value != target else { return }
        isUpdatingFromSharedState = true
        self.value = target
        isUpdatingFromSharedState = false
    }

    /// Subscribes to shared text state changes to keep address bar in sync with Duck.ai panel
    private func subscribeToSharedTextState() {
        sharedTextStateCancellable?.cancel()
        sharedTextStateCancellable = nil
        perfAIModeTerminatorCancellable?.cancel()
        perfAIModeTerminatorCancellable = nil

        guard let sharedTextState else { return }

        perfAIModeTerminatorCancellable = sharedTextState.$isInDuckAIMode
            .dropFirst()
            .sink { [weak self] _ in self?.performanceCoordinator?.terminateInteraction() }

        sharedTextStateCancellable = sharedTextState.$text
            .receive(on: DispatchQueue.main)
            .sink { [weak self, weak sharedTextState] _ in
                guard let self, let sharedTextState,
                      !self.isUpdatingFromSharedState,
                      !self.isFirstResponder else { return }
                let textForAddressBar = sharedTextState.textForSingleLineDisplay
                /// Only update if the text actually changed and user interacted with shared state
                guard sharedTextState.hasUserInteractedWithText,
                      self.stringValueWithoutSuffix != textForAddressBar else { return }

                self.isUpdatingFromSharedState = true
                self.value = Value(stringValue: textForAddressBar, userTyped: true)
                self.isUpdatingFromSharedState = false
            }
    }

    private func subscribeToAddressBarString(selectedTabViewModel: TabViewModel) {
        addressBarStringCancellable = selectedTabViewModel.$addressBarString
            .dropFirst()
            .sink { [weak self, weak selectedTabViewModel] addressBarString in
                guard let self, let selectedTabViewModel else { return }
                updateValueIfNeeded(selectedTabViewModel: selectedTabViewModel, addressBarString: addressBarString)
            }
        restoreValueIfPossible(newSelectedTabViewModel: selectedTabViewModel)
    }

    // MARK: - Value

    @Published private(set) var value: Value = .text("", userTyped: false) {
        didSet {
            guard value != oldValue else { return }

            saveUndoValue(oldValue: oldValue)
            updateAttributedStringValue()

            if let editor, case .suggestion(let suggestion) = value {
                let originalStringValue = suggestion.userStringValue
                if value.string.lowercased().hasPrefix(originalStringValue.lowercased()) {

                    editor.selectToTheEnd(from: originalStringValue.count)
                } else {
                    // if suggestion doesn't start with the user input select whole string
                    editor.selectAll(nil)
                }

            } else if let editor, editor.undoManager?.isRedoing == true {
                // also select to the end when redo action appends a suggestion as a .text Value after current selection
                let string = stringValueWithoutSuffix
                if let selectedRange = Range(editor.selectedRange(), in: string),
                   selectedRange.isEmpty,
                   selectedRange.upperBound < string.endIndex {

                    editor.selectToTheEnd(from: string.distance(from: string.startIndex, to: selectedRange.lowerBound))
                }
            }
        }
    }

    private var suffix: Suffix? {
        value.suffix
    }

    var stringValueWithoutSuffix: String {
        let stringValue = currentEditor()?.string ?? stringValue
        guard let suffix else { return stringValue }
        return stringValue.dropping(suffix: suffix.string)
    }

    var stringValueWithoutSuffixRange: Range<String.Index> {
        let string = editor?.string ?? stringValue
        guard let suffix = suffix?.string,
              string.hasSuffix(suffix) else { return string.startIndex..<string.endIndex }
        return string.startIndex..<string.index(string.endIndex, offsetBy: -suffix.count)
    }

    private func updateAttributedStringValue() {
        withUndoDisabled {
            let barStyleProvider = themeManager.theme.addressBarStyleProvider
            let newTabFontSize = barStyleProvider.newTabOrHomePageAddressBarFontSize
            let defaultFontSize = barStyleProvider.defaultAddressBarFontSize
            let hideSuffix = !isFirstResponder

            if let attributedString = value.toAttributedString(size: isHomePage ? newTabFontSize : defaultFontSize, isBurner: isBurner, hideSuffix: hideSuffix) {
                self.attributedStringValue = attributedString
            } else {
                self.stringValue = value.string
            }
        }
    }

    private func saveUndoValue(oldValue: Value) {
        guard let undoManager else { return }
        // disable recording undo Value when iterating through suggestions
        if oldValue.isSuggestion && value.isSuggestion { return }
        // disable recording undo Value when updating value from `controlTextDidChange`
        // `isUndoDisabled` is set when the TextField undo record creation is disabled for current `controlTextDidChange` action
        guard currentTextDidChangeEvent == .none || isUndoDisabled else { return }

        undoManager.registerUndo(withTarget: self) { this in
            this.value = oldValue
            if let suggestion = oldValue.suggestion {
                this.suggestionContainerViewModel?.setUserStringValue(suggestion.userStringValue, userAppendedStringToTheEnd: false /* disable autocompletion */)
            }
        }
    }

    private func restoreValueIfPossible(newSelectedTabViewModel: TabViewModel) {
        // Tab-switch restore must not wipe the incoming tab's duck.ai mode / tool mode / attachments — the controller
        // sink that fires earlier in this same emission chain just restored those from the tab's shared state, and the
        // `updateValue` path below (via `sharedTextState?.reset()`) would otherwise clear them again right afterwards
        // whenever the incoming tab had no user-typed address-bar value to restore.
        //
        // The snapshot of the OUTGOING tab's bar value into its `lastAddressBarTextFieldValue` is owned by
        // `AddressBarViewController.subscribeToOutgoingTabSnapshot`, which is registered first and fires
        // before this subscriber. Saving here would race with `applyDuckAIUnfocusedValue` (which the
        // controller's main sink runs LAST) and could record the incoming tab's prompt onto the outgoing
        // tab, re-introducing the cross-tab leak.
        if let oldSelectedTabViewModel = tabCollectionViewModel?.selectedTabViewModel,
           oldSelectedTabViewModel === newSelectedTabViewModel {
            updateValue(selectedTabViewModel: newSelectedTabViewModel, addressBarString: nil, clearingDuckAIState: false)
            return
        }
        let lastAddressBarTextFieldValue = newSelectedTabViewModel.lastAddressBarTextFieldValue

        /// When the incoming tab is in duck.ai mode, the controller's main `$selectedTabViewModel` sink
        /// (which fires right after this one) calls `applyDuckAIUnfocusedValue` to set `self.value` from
        /// the preserved `sharedTextState.text`. Calling `updateValue` here in the empty/url fallback
        /// branches would set the value to the tab's `addressBarString` (typically `""` for an NTP) one
        /// runloop tick before the controller sink corrects it — visible as a brief "Ask anything
        /// privately" placeholder flicker before the prompt appears. Skipping `updateValue` for duck.ai
        /// tabs lets `applyDuckAIUnfocusedValue` be the single, correct value-setter.
        let incomingIsInDuckAIMode = newSelectedTabViewModel.addressBarSharedTextState.isInDuckAIMode

        switch lastAddressBarTextFieldValue {
        case .text(let text, userTyped: let userTyped):
            if !text.isEmpty {
                restoreValue(.text(text, userTyped: userTyped))
            } else if !incomingIsInDuckAIMode {
                updateValue(selectedTabViewModel: newSelectedTabViewModel, addressBarString: nil, clearingDuckAIState: false)
            }
        case .suggestion(let suggestionViewModel):
            let suggestion = suggestionViewModel.suggestion
            switch suggestion {
            case .website, .bookmark, .historyEntry, .internalPage, .openTab:
                restoreValue(Value(stringValue: suggestionViewModel.autocompletionString, userTyped: true))
            case .phrase(phrase: let phase):
                restoreValue(Value.text(phase, userTyped: false))
            case .unknown, .askAIChat:
                if !incomingIsInDuckAIMode {
                    updateValue(selectedTabViewModel: newSelectedTabViewModel, addressBarString: nil, clearingDuckAIState: false)
                }
            }
        case .url(urlString: let urlString, url: _, userTyped: true):
            restoreValue(Value(stringValue: urlString, userTyped: true))
        case .url, .none:
            if !incomingIsInDuckAIMode {
                updateValue(selectedTabViewModel: newSelectedTabViewModel, addressBarString: nil, clearingDuckAIState: false)
            }
        }
    }

    private func restoreValue(_ value: AddressBarTextField.Value) {
        self.value = value
        currentEditor()?.selectAll(self)
        clearUndoManager()
    }

    // don‘t update Value when the address bar is being edited
    private func updateValueIfNeeded(selectedTabViewModel: TabViewModel?, addressBarString: String) {
        var shouldUpdateValue: Bool {
            switch self.value {
            case .suggestion(let suggestionViewModel):
                switch suggestionViewModel.suggestion {
                case .phrase, .website, .bookmark, .historyEntry, .internalPage, .openTab: return false
                case .unknown, .askAIChat: return true
                }
            case .text(_, userTyped: true), .url(_, _, userTyped: true): return false
            case .text, .url: return true
            }
        }
        if !self.isFirstResponder || shouldUpdateValue {
            /// The tab's `addressBarString` just changed — this fires from navigation (submit, link
            /// click, JS) on the currently-selected tab. Whatever pending draft the user had in
            /// `lastAddressBarTextFieldValue` (live-saved per-keystroke from `handleTextDidChange`) has
            /// been consumed by the navigation, so clear it. Otherwise switching away and back to this
            /// tab would restore the stale draft over the freshly-loaded URL (e.g. typing "wiki",
            /// picking the wikipedia.org suggestion, switching tabs, returning — the bar would show
            /// "wiki" instead of the centered passive `wikipedia.org`).
            selectedTabViewModel?.lastAddressBarTextFieldValue = nil
            updateValue(selectedTabViewModel: selectedTabViewModel, addressBarString: addressBarString)
        }
    }

    private func updateValue(selectedTabViewModel: TabViewModel?, addressBarString: String?, clearingDuckAIState: Bool = true) {
        guard let selectedTabViewModel = selectedTabViewModel ?? tabCollectionViewModel?.selectedTabViewModel else { return }

        let addressBarString = addressBarString ?? selectedTabViewModel.addressBarString
        let isSearch = selectedTabViewModel.tab.content.userEditableUrl?.isDuckDuckGoSearch ?? false
        self.value = Value(stringValue: addressBarString, userTyped: false, isSearch: isSearch)
        clearUndoManager()

        /// Reset shared state when navigating to a website (not user-typed)
        /// This prevents old typed text from appearing when toggling modes while on a website
        sharedTextState?.reset(clearingDuckAIState: clearingDuckAIState)
    }

    func clearValue() {
        self.value = .text("", userTyped: false)
        suggestionContainerViewModel?.clearSelection()
        suggestionContainerViewModel?.clearUserStringValue()
        hideSuggestionWindow()
        clearUndoManager()
    }

    func addressBarEnterPressed() {
        let selectedRowContent = suggestionContainerViewModel?.selectedRowContent
        let selectedSuggestion = suggestionContainerViewModel?.selectedSuggestionViewModel?.suggestion
        let isSuggestionSelected = selectedSuggestion != nil && suggestionContainerViewModel?.isSelectionAutocompleted != true
        guard !openSyncPairingIfNeeded(for: stringValueWithoutSuffix, isSuggestionSelected: isSuggestionSelected) else { return }
        let selectedSuggestionCategory = selectedSuggestion.flatMap { SuggestionPixelCategory(from: $0) }
        suggestionContainerViewModel?.clearUserStringValue()

        if case .aiChatCell = selectedRowContent {
            openAIChatWithPrompt(inputMethod: .keyboard)
            hideSuggestionWindow()
            return
        }

        if case .passwordManagerPromo(let listing, _) = selectedRowContent {
            openPasswordManagerPromo(listing)
            return
        }

        fireSuggestionSubmittedPixel(inputMethod: .keyboard, selectedSuggestionCategory: selectedSuggestionCategory)
        navigate(suggestion: selectedSuggestion)

        hideSuggestionWindow()
    }

    private func openSyncPairingIfNeeded(for query: String, isSuggestionSelected: Bool) -> Bool {
        DeviceSyncCoordinator.openPairingFromAddressBarIfNeeded(for: query, isSuggestionSelected: isSuggestionSelected) {
            suggestionContainerViewModel?.clearUserStringValue()
            suggestionContainerViewModel?.clearSelection()
            hideSuggestionWindow()
            tabCollectionViewModel?.selectedTabViewModel?.lastAddressBarTextFieldValue = nil
            updateValue(selectedTabViewModel: nil, addressBarString: nil)
            window?.makeFirstResponder(nil)
        }
    }

    /// Called from MainViewController when user presses Shift/Control + Enter (keyboard shortcut)
    func openAIChatWithPrompt() {
        openAIChatWithPrompt(inputMethod: .keyboard)
    }

    func openAIChatWithPrompt(inputMethod: SuggestionInputMethod) {
        let prompt = stringValueWithoutSuffix

        let behavior = LinkOpenBehavior(
            modifierFlags: NSEvent.modifierFlags,
            switchToNewTabWhenOpenedPreference: shouldSwitchToNewTabWhenOpened,
            canOpenLinkInCurrentTab: true
        )

        let pixel: AIChatPixel
        switch inputMethod {
        case .keyboard:
            pixel = .aiChatSuggestionAIChatSubmittedKeyboard
        case .mouse:
            pixel = .aiChatSuggestionAIChatSubmittedMouse
        }
        PixelKit.fire(pixel, frequency: .dailyAndCount, includeAppVersionParameter: true)
        NSApp.delegateTyped.aiChatConversationSourceHandler.setData(.addressBarSuggestion)
        NSApp.delegateTyped.aiChatTabOpener.openAIChatTab(with: .query(prompt, shouldAutoSubmit: true), behavior: behavior)
        currentEditor()?.selectAll(self)
    }

    private func fireSuggestionSubmittedPixel(inputMethod: SuggestionInputMethod, selectedSuggestionCategory: SuggestionPixelCategory?) {
        let pixel: GeneralPixel
        switch inputMethod {
        case .keyboard:
            pixel = .suggestionSubmittedKeyboard(suggestionCategory: selectedSuggestionCategory)
        case .mouse:
            pixel = .suggestionSubmittedMouse(suggestionCategory: selectedSuggestionCategory)
        }
        PixelKit.fire(pixel, frequency: .dailyAndCount, includeAppVersionParameter: true)
    }

    /// The suggestions that open a URL rather than search, as `navigate(suggestion:)` counts them.
    private static func isURLSuggestion(_ suggestion: Suggestion?) -> Bool {
        switch suggestion {
        case .bookmark, .historyEntry, .website: true
        default: false
        }
    }

    private func navigate(suggestion: Suggestion?) {
        switch suggestion {
        case .bookmark,
                .historyEntry,
                .website:
            PixelKit.fire(NavigationEngagementPixel.navigateToURL(source: .suggestion))
        case .none:
            // Fire engagement pixel for direct URL entry (not search phrases)
            if URL.makeURL(from: stringValueWithoutSuffix) != nil {
                PixelKit.fire(NavigationEngagementPixel.navigateToURL(source: .addressBar))
            }
        default:
            break
        }

        if let autocompletePixel = suggestion?.autocompletePixel(from: .addressBar) {
            PixelKit.fire(autocompletePixel)
        }

        if case .internalPage(title: let title, url: let url, _) = suggestion,
           url == .bookmarks || url.isSettingsURL {
            // when choosing an internal page suggestion prefer already open tab
            switchTo(OpenTab(tabId: nil, title: title, url: url))
        } else if case .openTab(let title, url: let url, tabId: let tabId, _) = suggestion {
            switchTo(OpenTab(tabId: tabId, title: title, url: url))
        } else {
            // Use LinkOpenBehavior to determine how to open the suggestion
            let behavior = LinkOpenBehavior(
                modifierFlags: NSEvent.modifierFlags,
                switchToNewTabWhenOpenedPreference: shouldSwitchToNewTabWhenOpened,
                canOpenLinkInCurrentTab: true
            )

            switch behavior {
            case .currentTab:
                // Open in current tab
                hideSuggestionWindow()
                // Check for option key for download (legacy behavior maintained)
                let downloadRequested = NSApp.isOptionPressed && !NSApp.isShiftPressed
                updateTabUrl(suggestion: suggestion, downloadRequested: downloadRequested)

            case .newTab(let selected):
                // Open in new tab
                openNew(.tab, selected: selected, suggestion: suggestion)

            case .newWindow(let selected):
                // Open in new window
                openNew(.window, selected: selected, suggestion: suggestion)
            }
        }

        currentEditor()?.selectAll(self)
    }

    private var shouldSwitchToNewTabWhenOpened: Bool {
        guard let tabsPreferences else {
            assertionFailure("tabsPreferences must be set")
            return false
        }
        return tabsPreferences.switchToNewTabWhenOpened
    }

    func escapeKeyDown() {
        if isSuggestionWindowVisible {
            hideSuggestionWindow()
            return
        }

        // reset to actual value
        clearValue()
        updateValue(selectedTabViewModel: nil, addressBarString: nil)

        self.window?.makeFirstResponder(nil)
    }

    override func becomeFirstResponder() -> Bool {
        let result = super.becomeFirstResponder()
        if result {
            suggestionContainerViewModel?.prewarmRemoteSuggestionsConnection()
            reconcilePerformanceCoordinator()
            performanceCoordinator?.resetForNewInteraction()
            focusDelegate?.addressBarDidFocus(self)
        }
        return result
    }

    /// Creates the coordinator on demand when the FF is on (attaching to the current window),
    /// or releases it when the FF is off. Called from focus-gained so flag flips take effect
    /// without an app restart. Re-enabling mid-session works too: the next focus event will
    /// create a fresh coordinator.
    private func reconcilePerformanceCoordinator() {
        guard Application.appDelegate.featureFlagger.isFeatureOn(.addressBarPerformanceInstrumentation) else {
            performanceCoordinator = nil
            return
        }
        guard performanceCoordinator == nil, let window else { return }
        let coordinator = AddressBarPerformanceCoordinator()
        coordinator.attach(to: window)
        performanceCoordinator = coordinator
    }

    private func updateTabUrlWithUrl(_ providedUrl: URL, userEnteredValue: String, downloadRequested: Bool, suggestion: Suggestion?) {
        guard let selectedTabViewModel = tabCollectionViewModel?.selectedTabViewModel else {
            Logger.general.error("AddressBarTextField: Selected tab view model is nil")
            return
        }

        if providedUrl.isFileURL,
           NSApp.isSandboxed && !providedUrl.isWritableLocation(), // is sandbox extension available for the file?
           let window = self.window {

            NSAlert.cannotOpenFileAlert().beginSheetModal(for: window) { response in
                switch response {
                case .alertSecondButtonReturn:
                    Application.appDelegate.windowControllersManager.show(url: URL.ddgLearnMore, source: .ui, newTab: false)
                    return
                default:
                    window.makeFirstResponder(self)
                    return
                }
            }
            return
        }

        // Prevent typing in subscription URLs directly in the address bar
        let baseURL = Application.appDelegate.subscriptionManager.url(for: .baseURL)
        let identityTheftRestorationURL = Application.appDelegate.subscriptionManager.url(for: .identityTheftRestoration)
        if providedUrl.isChild(of: baseURL) || providedUrl.isChild(of: identityTheftRestorationURL) {
            self.updateValue(selectedTabViewModel: nil, addressBarString: nil) // reset
            self.window?.makeFirstResponder(nil)
            return
        }

        self.window?.makeFirstResponder(nil)
        if Self.isURLSuggestion(suggestion) {
            selectedTabViewModel.tab.aiChat?.noteAddressBarSuggestionNavigation(to: providedUrl)
        }
        selectedTabViewModel.tab.setUrl(providedUrl, source: .userEntered(userEnteredValue, downloadRequested: downloadRequested))
        if downloadRequested {
            updateValue(selectedTabViewModel: nil, addressBarString: nil)
        }
    }

    private func updateTabUrl(suggestion: Suggestion?, downloadRequested: Bool) {
        URL.makeUrl(suggestion: suggestion,
                    stringValueWithoutSuffix: stringValueWithoutSuffix,
                    completion: { [weak self] url, userEnteredValue, isUpgraded in
            guard let url else { return }

            if isUpgraded {
                self?.updateTab(self?.tabCollectionViewModel?.selectedTabViewModel?.tab, upgradedTo: url)
            }
            self?.updateTabUrlWithUrl(url, userEnteredValue: userEnteredValue, downloadRequested: downloadRequested, suggestion: suggestion)
        })
    }

    private func updateTab(_ tab: Tab?, upgradedTo url: URL?) {
        guard let tab, let url else { return }
        tab.setMainFrameConnectionUpgradedTo(url)
    }

    enum TabOrWindow { case tab, window }
    private func openNew(_ tabOrWindow: TabOrWindow, selected: Bool, suggestion: Suggestion?) {
        URL.makeUrl(suggestion: suggestion,
                    stringValueWithoutSuffix: stringValueWithoutSuffix) { [weak self] url, userEnteredValue, isUpgraded in
            guard let self, let tabCollectionViewModel, let url else {
                Logger.general.error("AddressBarTextField: Making url from address bar string failed")
                return
            }
            let tab = Tab(content: .url(url, source: .userEntered(userEnteredValue)),
                          shouldLoadInBackground: true,
                          burnerMode: tabCollectionViewModel.burnerMode)
            if Self.isURLSuggestion(suggestion) {
                tab.aiChat?.noteAddressBarSuggestionNavigation(to: url)
            }

            if isUpgraded {
                updateTab(tab, upgradedTo: url)
            }

            if selected {
                // reset address bar value
                updateValue(selectedTabViewModel: nil, addressBarString: nil)
                window?.makeFirstResponder(nil)
            }
            switch tabOrWindow {
            case .tab:
                tabCollectionViewModel.append(tab: tab, selected: selected)
            case .window:
                WindowsManager.openNewWindow(with: tab, showWindow: selected, popUp: false)
            }
        }
    }

    private func switchTo(_ tab: OpenTab) {
        // reset value so it‘s not restored next time we come back to the tab
        value = .text("", userTyped: false)
        Application.appDelegate.windowControllersManager.show(url: tab.url, tabId: tab.tabId, source: .switchToOpenTab, newTab: true /* in case not found */)
    }

    // MARK: - Undo Manager

    func undoManager(for view: NSTextView) -> UndoManager? {
        undoManager
    }

    func clearUndoManager() {
        undoManager?.removeAllActions()
    }

    /// flag is set when the TextField undo record creation is disabled for current `controlTextDidChange` action
    /// AddressBarTextEditor checks the flag and disables UndoManager while it‘s set to prevent doubling Undo action for both text change and direct Value setting
    private(set) var isUndoDisabled = false

    func withUndoDisabled<R>(do job: () -> R) -> R {
        isUndoDisabled = true
        defer {
            isUndoDisabled = false
        }
        return job()
    }

    // MARK: - Suggestion window

    private func displaySelectedSuggestionViewModel(_ selectedSuggestionViewModel: SuggestionViewModel?) {
        guard let suggestionWindow = suggestionWindowController?.window else {
            Logger.general.error("AddressBarTextField: Window not available")
            return
        }

        if !suggestionWindow.isVisible && selectedSuggestionViewModel == nil { return }

        guard let selectedSuggestionViewModel else {
            if let originalStringValue = suggestionContainerViewModel?.userStringValue {
                self.value = Value(stringValue: originalStringValue, userTyped: true)
            } else {
                clearValue()
            }

            return
        }

        self.value = Value.suggestion(selectedSuggestionViewModel)
    }

    enum SuggestionWindowSizes {

        private enum Metrics {
            static let shadowOffset: CGFloat = -2
            static let windowOffset = CGPoint(x: -20, y: -3)
        }

        static var shadowOffset: CGFloat {
            Metrics.shadowOffset
        }

        static var windowOffset: CGPoint {
            Metrics.windowOffset
        }
    }

    @objc dynamic private var suggestionWindowController: NSWindowController?
    private(set) lazy var suggestionViewController: SuggestionViewController = {
        let suggestionViewController = SuggestionViewController(suggestionContainerViewModel: self.suggestionContainerViewModel!,
                                                                themeManager: self.themeManager,
                                                                featureFlagger: Application.appDelegate.featureFlagger)
        suggestionViewController.delegate = self
        return suggestionViewController
    }()

    var isSuggestionWindowVisiblePublisher: AnyPublisher<Bool, Never> {
        self.publisher(for: \.suggestionWindowController?.window?.isVisible)
            .map { $0 ?? false }
            .eraseToAnyPublisher()
    }

    var isSuggestionWindowVisible: Bool {
        suggestionWindowController?.window?.isVisible == true
    }

    private func initSuggestionWindow() {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 480, height: 218),
                              styleMask: [.fullSizeContentView],
                              backing: .buffered,
                              defer: true)
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.autorecalculatesKeyViewLoop = false
        window.isRestorable = false
        window.hasShadow = false

        let windowController = NSWindowController(window: window)
        windowController.contentViewController = suggestionViewController
        self.suggestionWindowController = windowController
    }

    private func suggestionsContainLocalItems() -> SuggestionListChacteristics {
        var characteristics = SuggestionListChacteristics(hasBookmark: false, hasFavorite: false, hasHistoryEntry: false)
        for suggestion in self.suggestionContainerViewModel?.suggestionContainer.result?.all ?? [] {
            if case .bookmark(title: _, url: _, isFavorite: let isFavorite, _) = suggestion {
                if isFavorite {
                    characteristics.hasFavorite = true
                } else {
                    characteristics.hasBookmark = true
                }
            } else if case .historyEntry = suggestion {
                characteristics.hasHistoryEntry = true
            } else {
                continue
            }

            if characteristics.hasFavorite && characteristics.hasBookmark && characteristics.hasHistoryEntry {
                break
            }
        }
        return characteristics
    }

    private func showSuggestionWindow() {
        guard let window = window, let suggestionWindow = suggestionWindowController?.window else {
            Logger.general.error("AddressBarTextField: Window not available")
            return
        }

        guard !suggestionWindow.isVisible, isFirstResponder else { return }

        window.addChildWindow(suggestionWindow, ordered: .above)
        NotificationCenter.default.post(name: .suggestionWindowDidShow, object: self)

        windowFrameCancellable = window.publisher(for: \.frame)
            .sink { [weak self] _ in
                self?.layoutSuggestionWindow()
            }

        layoutSuggestionWindow()
    }

    func hideSuggestionWindow() {
        guard let suggestionWindow = suggestionWindowController?.window, suggestionWindow.isVisible,
              let parent = suggestionWindow.parent else { return }

        parent.removeChildWindow(suggestionWindow)
        suggestionWindow.orderOut(nil)
        windowFrameCancellable?.cancel()
        windowFrameCancellable = nil
    }

    private func layoutSuggestionWindow() {
        guard let window = window, let suggestionWindow = suggestionWindowController?.window else {
            return
        }
        guard let superview = superview else {
            Logger.general.error("AddressBarTextField: Superview not available")
            return
        }

        /// Shift the panel so its top edge clears the AI Chat omnibar toggle / aligns with the focused bar.
        let padding = SuggestionWindowSizes.windowOffset

        suggestionWindow.setFrame(NSRect(x: 0, y: 0, width: superview.frame.width - 2 * padding.x, height: 0), display: true)

        var point = superview.bounds.origin
        point.x += padding.x
        point.y += padding.y

        let converted = superview.convert(point, to: nil)
        let rounded = CGPoint(x: Int(converted.x), y: Int(converted.y))

        let screen = window.convertPoint(toScreen: rounded)
        suggestionWindow.setFrameTopLeftPoint(screen)

        // pixel-perfect window adjustment for fractional points
        suggestionViewController.pixelPerfectConstraint.constant = converted.x - rounded.x
    }

    // MARK: - Menu Actions

    @objc func pasteAndGo(_ menuItem: NSMenuItem) {
        guard let pasteboardString = NSPasteboard.general.string(forType: .string)?.trimmingWhitespace(),
              let url = URL(trimmedAddressBarString: pasteboardString, useUnifiedLogic: Application.appDelegate.featureFlagger.isFeatureOn(.unifiedURLPredictor)) else {
            assertionFailure("Pasteboard doesn't contain URL")
            return
        }

        guard !openSyncPairingIfNeeded(for: pasteboardString, isSuggestionSelected: false) else { return }
        tabCollectionViewModel?.selectedTabViewModel?.tab.setUrl(url, source: .userEntered(pasteboardString))
    }

    @objc func pasteAndSearch(_ menuItem: NSMenuItem) {
        guard let pasteboardString = NSPasteboard.general.string(forType: .string)?.trimmingWhitespace(),
              let searchURL = URL.makeSearchUrl(from: pasteboardString) else {
            assertionFailure("Can't create search URL from pasteboard string")
            return
        }

        tabCollectionViewModel?.selectedTabViewModel?.tab.setUrl(searchURL, source: .userEntered(pasteboardString))
    }

    @objc func toggleAutocomplete(_ menuItem: NSMenuItem) {
        guard let searchPreferences else {
            assertionFailure("searchPreferences must be set")
            return
        }
        searchPreferences.showAutocompleteSuggestions.toggle()

        let shouldShowAutocomplete = searchPreferences.showAutocompleteSuggestions

        menuItem.state = shouldShowAutocomplete ? .on : .off

        if shouldShowAutocomplete {
            handleTextDidChange()
        } else {
            hideSuggestionWindow()
        }
    }

    @objc func toggleShowFullWebsiteAddress(_ menuItem: NSMenuItem) {
        NSApp.delegateTyped.appearancePreferences.showFullURL.toggle()

        let shouldShowFullURL = NSApp.delegateTyped.appearancePreferences.showFullURL
        menuItem.state = shouldShowFullURL ? .on : .off
    }

    @objc func toggleAIChatAddress(_ menuItem: NSMenuItem) {
        let preferences = AIChatPreferences()
        preferences.showShortcutInAddressBar.toggle()

        let shouldShowFullURL = preferences.showShortcutInAddressBar
        menuItem.state = shouldShowFullURL ? .on : .off
    }

    @objc func toggleAIChatToggle(_ menuItem: NSMenuItem) {
        let preferences = AIChatPreferences()
        preferences.showSearchAndDuckAIToggle.toggle()

        let shouldShowToggle = preferences.showSearchAndDuckAIToggle
        menuItem.state = shouldShowToggle ? .on : .off
    }

}

// MARK: - NSDraggingDestination
extension AddressBarTextField {

    override func draggingEntered(_ draggingInfo: NSDraggingInfo) -> NSDragOperation {
        return .copy
    }

    override func draggingUpdated(_ draggingInfo: NSDraggingInfo) -> NSDragOperation {
        return .copy
    }

    override func performDragOperation(_ draggingInfo: NSDraggingInfo) -> Bool {
        guard isFirstResponder else {
            // drop to inactive address bar requested (by MainViewController)
            if let stringValue = draggingInfo.draggingPasteboard.string(forType: .string) {
                // replace the value and activate
                self.value = .init(stringValue: stringValue, userTyped: false)
                clearUndoManager()

                window?.makeKeyAndOrderFront(self)
                self.makeMeFirstResponder()
                NSApp.activate(ignoringOtherApps: true)

                return true
            }
            return false
        }

        // navigate to the dropped url when the home page is open
        // if we‘re in url editing mode (non-empty), perform standard system text drag-drop
        guard let url = draggingInfo.draggingPasteboard.url, self.stringValue.trimmingWhitespace().isEmpty else {
            // activate our window when dropping text to the address bar
            NSApp.activate(ignoringOtherApps: true)
            window?.makeKeyAndOrderFront(self)

            return false
        }
        tabCollectionViewModel?.selectedTabViewModel?.tab.setUrl(url, source: .userEntered(draggingInfo.draggingPasteboard.string(forType: .string) ?? url.absoluteString))

        return true
    }

}

extension AddressBarTextField {

    enum Value: Equatable {
        case text(_ text: String, userTyped: Bool)
        case url(urlString: String, url: URL, userTyped: Bool)
        case suggestion(_ suggestionViewModel: SuggestionViewModel)

        init(stringValue: String, userTyped: Bool, isSearch: Bool = false) {

            let url: URL? = {
                let shouldUseUnifiedLogic = Application.appDelegate.featureFlagger.isFeatureOn(.unifiedURLPredictor)
                guard shouldUseUnifiedLogic else {
                    let url = URL(trimmedAddressBarString: stringValue)
                    return url?.isValid == true ? url : nil
                }
                /// unified logic does not require additional `isValid` check
                return URL(trimmedAddressBarString: stringValue, useUnifiedLogic: true)
            }()

            if let url {
                var stringValue = stringValue
                // display punycoded url in readable form when editing
                if !userTyped,
                   let punycodeDecoded = url.punycodeDecodedString {
                    stringValue = punycodeDecoded
                }
                self = .url(urlString: stringValue, url: url, userTyped: userTyped)
            } else {
                self = .text(stringValue, userTyped: userTyped)
            }
        }

        var string: String {
            switch self {
            case .text(let text, _):
                return text
            case .url(urlString: let urlString, url: _, userTyped: _):
                return urlString
            case .suggestion(let suggestionViewModel):
                let autocompletionString = suggestionViewModel.autocompletionString
                if autocompletionString.lowercased()
                    .hasPrefix(suggestionViewModel.userStringValue.lowercased()) {
                    // keep user input capitalization
                    let suffixLength = autocompletionString.count - suggestionViewModel.userStringValue.count
                    return suggestionViewModel.userStringValue + autocompletionString.suffix(suffixLength)
                }
                return autocompletionString
            }
        }

        var suffix: Suffix? {
            Suffix(value: self)
        }

        var isEmpty: Bool {
            switch self {
            case .text(let text, _):
                return text.isEmpty
            case .url(urlString: let urlString, url: _, userTyped: _):
                return urlString.isEmpty
            case .suggestion(let suggestion):
                return suggestion.string.isEmpty
            }
        }

        var isText: Bool {
            if case .text = self {
                return true
            }
            return false
        }

        var isUserTyped: Bool {
            switch self {
            case .text(_, let userTyped):
                return userTyped
            case .url(urlString: _, url: _, userTyped: let userTyped):
                return userTyped
            case .suggestion:
                return false
            }
        }

        var suggestion: SuggestionViewModel? {
            if case .suggestion(let suggestion) = self {
                return suggestion
            }
            return nil
        }

        var isSuggestion: Bool {
            self.suggestion != nil
        }

        func toAttributedString(size: CGFloat, isBurner: Bool, hideSuffix: Bool = false) -> NSAttributedString? {
            var attributes: [NSAttributedString.Key: Any] {
                return [
                    .font: NSFont.systemFont(ofSize: size, weight: .regular),
                    .foregroundColor: NSColor.textColor
                ]
            }

            guard let suffix, !hideSuffix else { return nil }

            let attributedString = NSMutableAttributedString(string: self.string, attributes: attributes)
            attributedString.append(suffix.toAttributedString(size: size, isBurner: isBurner))

            return attributedString
        }

    }

    enum Suffix {
        init?(value: Value) {
            if case .text("", _) = value {
                return nil
            }

            switch value {
            case .text: self = Suffix.search
            case .url(urlString: _, url: let url, userTyped: let userTyped):
                guard userTyped,
                      let host = url.root?.toString(decodePunycode: true, dropScheme: true, dropTrailingSlash: true)
                else { return nil }
                self = Suffix.visit(host: host)
            case .suggestion(let suggestionViewModel):
                self.init(suggestionViewModel: suggestionViewModel)
            }
        }

        init?(suggestionViewModel: SuggestionViewModel) {
            switch suggestionViewModel.suggestion {
            case .phrase:
                self = Suffix.search
            case .website(url: let url):
                guard let host = url.root?.toString(decodePunycode: true, dropScheme: true, dropTrailingSlash: true) else {
                    return nil
                }
                self = Suffix.visit(host: host)

            case .bookmark(title: _, url: let url, isFavorite: _, _),
                    .historyEntry(title: _, url: let url, _),
                    .internalPage(title: _, url: let url, _):
                if let title = suggestionViewModel.title,
                   !title.isEmpty,
                   suggestionViewModel.autocompletionString != title {
                    self = .title(title)
                } else if let host = url.root?.toString(decodePunycode: true, dropScheme: true, dropTrailingSlash: true) {
                    self = .visit(host: host)
                } else {
                    self = .url(url)
                }
            case .openTab(title: _, url: let url, _, _):
                self = .openTab(url)
            case .askAIChat:
                self = Suffix.aiChat
            case .unknown:
                self = Suffix.search
            }
        }

        case search
        case aiChat
        case visit(host: String)
        case url(URL)
        case title(String)
        case openTab(URL)

        func toAttributedString(size: CGFloat, isBurner: Bool) -> NSAttributedString {
            let suffixColor: DesignSystemColor = isBurner ? .accentFireTextPrimary : .accentTextPrimary
            let attrs: [NSAttributedString.Key: Any] = [
                .font: NSFont.systemFont(ofSize: size, weight: .light),
                .foregroundColor: NSColor(designSystemColor: suffixColor)
            ]

            return NSAttributedString(string: string, attributes: attrs)
        }

        static let searchSuffix = " – \(UserText.searchDuckDuckGoSuffix)"
        static let aiChatSuffix = " – \(UserText.aiChatAddressBarTrustedIndicator)"
        static let searchOpenTabSuffix = " – \(UserText.duckDuckGoSearchSuffix)"
        static let internalPageOpenTabSuffix = " – \(UserText.duckDuckGo)"
        static let visitSuffix = " – \(UserText.addressBarVisitSuffix)"

        var string: String {
            switch self {
            case .search:
                return Self.searchSuffix
            case .aiChat:
                return Self.aiChatSuffix
            case .visit(host: let host):
                return "\(Self.visitSuffix) \(host)"
            case .openTab(let url) where url.isDuckDuckGoSearch:
                return Self.searchOpenTabSuffix
            case .openTab(let url) where url.isDuckURLScheme:
                return Self.internalPageOpenTabSuffix
            case .url(let url) where url.isDuckDuckGoSearch:
                return Self.searchSuffix
            case .url(let url), .openTab(let url):
                return " – " + url.toString(decodePunycode: false,
                                            dropScheme: true,
                                            dropTrailingSlash: false)
            case .title(let title):
                return " – " + title
            }
        }
    }

}
extension AddressBarTextField.Value? {
    var isEmpty: Bool {
        self?.isEmpty ?? true
    }
}

// MARK: - NSTextFieldDelegate
extension AddressBarTextField: NSTextFieldDelegate {

    func controlTextDidEndEditing(_ obj: Notification) {
        suggestionContainerViewModel?.clearUserStringValue()
        hideSuggestionWindow()
        performanceCoordinator?.terminateInteraction()
        focusDelegate?.addressBarDidLoseFocus(self)
    }

    func controlTextDidChange(_ obj: Notification) {
        performanceCoordinator?.armCharRenderIfPending()
        handleTextDidChange()
        onboardingDelegate?.measureAddressBarTypedIn()
    }

    private func handleTextDidChange() {
        let stringValueWithoutSuffix = self.stringValueWithoutSuffix
        self.currentTextDidChangeEvent = (currentTextDidChangeEvent != .none) ? currentTextDidChangeEvent : .userModifiedText
        defer {
            self.currentTextDidChangeEvent = .none
        }

        if stringValue.isEmpty {
            suggestionContainerViewModel?.clearUserStringValue()
            hideSuggestionWindow()
        } else {
            suggestionContainerViewModel?.setUserStringValue(stringValueWithoutSuffix, userAppendedStringToTheEnd: currentTextDidChangeEvent == .userAppendingTextToTheEnd)
        }

        // if user continues typing letters from displayed Suggestion
        // don't blink and keep the Suggestion displayed
        if case .userAppendingTextToTheEnd = currentTextDidChangeEvent,
           let suggestion = autocompleteSuggestionBeingTypedOverByUser(with: stringValueWithoutSuffix) {
            self.value = .suggestion(SuggestionViewModel(isHomePage: isHomePage, suggestion: suggestion.suggestion, userStringValue: stringValueWithoutSuffix, themeManager: themeManager, featureFlagger: Application.appDelegate.featureFlagger))

        } else {
            suggestionContainerViewModel?.clearSelection()
            self.value = Value(stringValue: stringValueWithoutSuffix, userTyped: true)
        }

        if !isUpdatingFromSharedState {
            sharedTextState?.updateText(stringValueWithoutSuffix, markInteraction: true)
            /// Keep the caret in sync with the search-mode field editor so toggling to duck.ai mid-type places
            /// the prompt cursor where the user left it instead of at position 0. Without this the duck.ai
            /// panel's `focusTextViewRestoringCursorPosition` only ever sees the default `(0, 0)` selection.
            if let editor = currentEditor() {
                sharedTextState?.updateSelection(editor.selectedRange)
            }
        }

        /// Live-save the user's typed text into the current tab's `lastAddressBarTextFieldValue` so the
        /// snapshot is always up-to-date by the time a tab switch fires — no Combine ordering can race
        /// with this. We always store the canonical typed `.text(stringValueWithoutSuffix, userTyped: true)`
        /// shape (not whatever speculative `.suggestion` the engine surfaced over the typed text), so the
        /// restore path on switch-back doesn't have to disambiguate suggestion shapes — the user's intent
        /// is the typed text itself.
        if let currentTab = tabCollectionViewModel?.selectedTabViewModel {
            currentTab.lastAddressBarTextFieldValue = .text(stringValueWithoutSuffix, userTyped: true)
        }
    }

    private func autocompleteSuggestionBeingTypedOverByUser(with newUserEnteredValue: String) -> SuggestionViewModel? {
        if case .userAppendingTextToTheEnd = currentTextDidChangeEvent, // only when typing over
           case .suggestion(let suggestion) = self.value, // current value should be an autocompletion suggestion
           !newUserEnteredValue.contains(" "), // disable autocompletion when user entered Space
           newUserEnteredValue.hasPrefix(suggestion.userStringValue), // newly typed value should start with a previous value
           suggestion.autocompletionString.hasPrefix(newUserEnteredValue) { // new typed value should still match the selected suggestion

            return suggestion
        }
        return nil
    }

    /// Refreshes suggestions based on current text content and shows the suggestion window if results exist
    func refreshSuggestions() {
        let text = stringValueWithoutSuffix
        guard !text.isEmpty else { return }

        suggestionContainerViewModel?.setUserStringValue(text, userAppendedStringToTheEnd: false)
        if suggestionContainerViewModel?.suggestionContainer.result?.count ?? 0 > 0 {
            showSuggestionWindow()
        }
    }

    func refreshStyle() {
        updateAttributedStringValue()
    }

    func moveCursorToEnd() {
        guard let editor = currentEditor() as? NSTextView else { return }
        let textLength = editor.string.count
        editor.selectedRange = NSRange(location: textLength, length: 0)
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
        if commandSelector == #selector(insertNewline)
            || commandSelector == #selector(insertNewlineIgnoringFieldEditor)
            || commandSelector == Selector(("noop:")) && NSApp.isReturnOrEnterPressed {
            // The window-level key monitor should catch the common IME flow first; keep this guard for any input path that
            // reaches the delegate with marked text.
            if textView.hasMarkedText() {
                return false
            }
            self.addressBarEnterPressed()
            return true
        } else if commandSelector == #selector(NSResponder.insertTab(_:)) {
            if let customToggleControl = customToggleControl,
               !customToggleControl.isHidden,
               customToggleControl.isEnabled {
                window?.makeFirstResponder(customToggleControl)
                return true
            }
            window?.makeFirstResponder(nextKeyView)
            return false

        } else if commandSelector == Selector(("noop:")),
                  let event = NSApp.currentEvent,
                  case .keyDown = event.type,
                  event.keyCode == kVK_ForwardDelete,
                  event.modifierFlags.contains(.command) {
            // Cmd + Forward Delete
            if isSuggestionWindowVisible {
                suggestionContainerViewModel?.clearSelection()
            }

            textView.deleteToEndOfLine(control)
            return true
        }

        if isSuggestionWindowVisible {
            switch commandSelector {
            case #selector(NSResponder.moveDown(_:)):
                suggestionContainerViewModel?.selectNextIfPossible()
                return true

            case #selector(NSResponder.moveUp(_:)):
                suggestionContainerViewModel?.selectPreviousIfPossible()
                return true

            default:
                return false
            }
        }

        return false
    }

}

// MARK: - NSTextViewDelegate
extension AddressBarTextField: NSTextViewDelegate {

    func textView(_ textView: NSTextView, userTypedString typedString: String, at insertionNsRange: NSRange, callback: () -> Void) {
        performanceCoordinator?.markKeystroke()

        let oldValue = stringValueWithoutSuffix
        let insertionRange = Range(insertionNsRange, in: oldValue) ?? oldValue.startIndex..<oldValue.endIndex

        let selectionStart = min(oldValue.index(oldValue.startIndex,
                                                // selected area starts from the user-typed value end and goes to the end of the autocomplete suggestion
                                                offsetBy: min(suggestionContainerViewModel?.userStringValue?.count ?? 0, oldValue.count)),
                                 oldValue.endIndex)
        let selectionEnd = oldValue.endIndex

        // this range should match editor selection range when user is overtyping currently displayed suggestion
        let selectedSuggestionRange = selectionStart..<selectionEnd

        // if user types over selected autocomplete suggestion or appends to the end of string or replaces the whole string
        if insertionRange.upperBound >= oldValue.endIndex {
            // we'll select the first suggested item or update userEnteredText in currently selected suggestion
            currentTextDidChangeEvent = .userAppendingTextToTheEnd
        } else {
            currentTextDidChangeEvent = .userModifiedText
        }

        // when typing over the autocomplete suggestion
        if insertionRange == selectedSuggestionRange,
           autocompleteSuggestionBeingTypedOverByUser(with: oldValue.replacingCharacters(in: selectedSuggestionRange, with: typedString)) != nil {
            // disable TextEditor‘s built-in undo, we‘ll save the Suggestion Value to the Undo Manager instead
            isUndoDisabled = true
        }

        // call `AddressBarTextEditor:super.insertText(typedString, replacementRange: insertionRange)`
        // which will call `controlTextDidChange:` with `isHandlingUserAppendingText`/`isUndoDisabled` flags set if suited
        callback()

        currentTextDidChangeEvent = .none
        isUndoDisabled = false
    }

    func textView(_ textView: NSTextView, willChangeSelectionFromCharacterRange _: NSRange, toCharacterRange range: NSRange) -> NSRange {
        DispatchQueue.main.async {
            // artifacts can appear when the selection changes, especially if the size of the field has changed, this clears them
            textView.needsDisplay = true
        }
        guard let range = Range(range, in: textView.string) else { return range }
        return NSRange(range.clamped(to: stringValueWithoutSuffixRange), in: textView.string)
    }

    func textView(_ view: NSTextView, menu: NSMenu, for event: NSEvent, at charIndex: Int) -> NSMenu? {
        guard let searchPreferences else {
            assertionFailure("searchPreferences must be set")
            return nil
        }
        removeUnwantedMenuItems(from: menu)

        if let pasteAndGoMenuItem = NSMenuItem.makePasteAndGoMenuItem() {
            let pasteMenuItemIndex = menu.indexOfItem(withTarget: nil, andAction: #selector(NSText.paste)) // ?? -1
            menu.insertItem(pasteAndGoMenuItem, at: pasteMenuItemIndex + 1)
        }

        if let sharingMenuItem = menu.item(with: Self.shareMenuItemAction) {
            sharingMenuItem.title = UserText.shareMenuItem
            sharingMenuItem.submenu = SharingMenu(title: UserText.shareMenuItem, location: .addressBarTextField, delegate: self)
        }

        let featureFlagger = Application.appDelegate.featureFlagger
        let isChromeSidebarEnabled = featureFlagger.isFeatureOn(.aiChatChromeSidebar)
        let isGlobalAIEnabled = AIChatPreferences().isAIFeaturesEnabled

        var additionalMenuItems: [NSMenuItem] = [
            .toggleAutocompleteSuggestionsMenuItem(searchPreferences),
            .toggleFullWebsiteAddressMenuItem
        ]

        if isGlobalAIEnabled && !isChromeSidebarEnabled {
            additionalMenuItems.append(.toggleAIChatAddressMenuItem())
        }

        if isGlobalAIEnabled {
            additionalMenuItems.append(.toggleAIChatToggleMenuItem)
        }

        additionalMenuItems.append(.separator())
        let insertionPoint = menuItemInsertionPoint(within: menu)
        for (idx, item) in additionalMenuItems.enumerated() {
            menu.insertItem(item, at: insertionPoint + idx)
        }

        return menu
    }

    /// Returns the menu item after which new items should be added.
    /// This will be the first separator that comes after a predefined list of items: Cut, Copy, or Paste.
    ///
    /// - Returns: The preferred menu item. If none are found, nil is returned.
    private func menuItemInsertionPoint(within menu: NSMenu) -> Int {
        let cutItemIndex = max(0, menu.indexOfItem(withTarget: nil, andAction: #selector(NSText.cut)) /* ?? -1 */)
        let separatorIndex = menu.items[cutItemIndex...].firstIndex(where: { $0.isSeparatorItem })

        if let separatorIndex {
            return separatorIndex + 1
        }
        return menu.numberOfItems
    }

    static var selectorsToRemove = Set([
        Selector(("_openLinkFromMenu:")),
        NSSelectorFromString("invoke"),
        Selector(("_openPreview")),
        Selector(("runActionForDictionary:")),
        Selector(("_makeLinkFromMenu:")),
        Selector(("_searchWithGoogleFromMenu:")),
        #selector(NSFontManager.orderFrontFontPanel(_:)),
        #selector(NSText.showGuessPanel(_:)),
        Selector(("replaceQuotesInSelection:")),
        #selector(NSStandardKeyBindingResponding.uppercaseWord(_:)),
        #selector(NSTextView.startSpeaking(_:)),
        #selector(NSTextView.changeLayoutOrientation(_:)),
        #selector(NSTextView.orderFrontSubstitutionsPanel(_:)),
        { if #available(macOS 15.2, *) { #selector(showWritingTools(_:)) } else { Selector(("noop")) } }(),
    ])
    private static let shareMenuItemAction = Selector(("_performStandardShareMenuItem:"))

    private func removeUnwantedMenuItems(from menu: NSMenu) {
        // filter out menu items with action from `selectorsToRemove` or containing submenu items with action from the list
        menu.items = menu.items.filter { menuItem in
            menuItem.action.map { action in Self.selectorsToRemove.contains(action) } != true
            && Self.selectorsToRemove.isDisjoint(with: menuItem.submenu?.items.compactMap(\.action) ?? [])
        }
    }

}

private extension NSMenuItem {

    static func toggleAutocompleteSuggestionsMenuItem(_ searchPreferences: SearchPreferences) -> NSMenuItem {
        let menuItem = NSMenuItem(
            title: UserText.showAutocompleteSuggestions.localizedCapitalized,
            action: #selector(AddressBarTextField.toggleAutocomplete(_:)),
            keyEquivalent: ""
        )
        menuItem.state = searchPreferences.showAutocompleteSuggestions ? .on : .off

        return menuItem
    }

    static var toggleFullWebsiteAddressMenuItem: NSMenuItem {
        let menuItem = NSMenuItem(
            title: UserText.showFullWebsiteAddress.localizedCapitalized,
            action: #selector(AddressBarTextField.toggleShowFullWebsiteAddress(_:)),
            keyEquivalent: ""
        )
        menuItem.state = NSApp.delegateTyped.appearancePreferences.showFullURL ? .on : .off

        return menuItem
    }

    static func toggleAIChatAddressMenuItem() -> NSMenuItem {
        let title = UserText.showAIChatShortcutInAddress
        let menuItem = NSMenuItem(
            title: title,
            action: #selector(AddressBarTextField.toggleAIChatAddress(_:)),
            keyEquivalent: ""
        )

        menuItem.state = AIChatPreferences().showShortcutInAddressBar ? .on : .off

        return menuItem
    }

    static var toggleAIChatToggleMenuItem: NSMenuItem {
        let menuItem = NSMenuItem(
            title: UserText.showAIChatToggleInAddress,
            action: #selector(AddressBarTextField.toggleAIChatToggle(_:)),
            keyEquivalent: ""
        )

        menuItem.state = AIChatPreferences().showSearchAndDuckAIToggle ? .on : .off

        return menuItem
    }

    private static var pasteAndGoMenuItem: NSMenuItem {
        NSMenuItem(
            title: UserText.pasteAndGo,
            action: #selector(AddressBarTextField.pasteAndGo(_:)),
            keyEquivalent: ""
        )
    }

    private static var pasteAndSearchMenuItem: NSMenuItem {
        NSMenuItem(
            title: UserText.pasteAndSearch,
            action: #selector(AddressBarTextField.pasteAndSearch(_:)),
            keyEquivalent: ""
        )
    }

    static func makePasteAndGoMenuItem() -> NSMenuItem? {
        if let trimmedPasteboardString = NSPasteboard.general.string(forType: .string)?.trimmingWhitespace(),
           trimmedPasteboardString.count > 0 {
            if URL(trimmedAddressBarString: trimmedPasteboardString, useUnifiedLogic: Application.appDelegate.featureFlagger.isFeatureOn(.unifiedURLPredictor)) != nil {
                return Self.pasteAndGoMenuItem
            } else {
                return Self.pasteAndSearchMenuItem
            }
        }

        return nil
    }
}

// MARK: - SuggestionViewControllerDelegate
extension AddressBarTextField: SuggestionViewControllerDelegate {

    func suggestionViewControllerDidConfirmSelection(_ suggestionViewController: SuggestionViewController) {
        let selectedRowContent = suggestionContainerViewModel?.selectedRowContent
        let selectedSuggestion = suggestionContainerViewModel?.selectedSuggestionViewModel?.suggestion
        let selectedSuggestionCategory = selectedSuggestion.flatMap { SuggestionPixelCategory(from: $0) }
        suggestionContainerViewModel?.clearUserStringValue()

        if case .aiChatCell = selectedRowContent {
            openAIChatWithPrompt(inputMethod: .mouse)
            hideSuggestionWindow()
            return
        }

        if case .passwordManagerPromo(let listing, _) = selectedRowContent {
            openPasswordManagerPromo(listing)
            return
        }

        fireSuggestionSubmittedPixel(inputMethod: .mouse, selectedSuggestionCategory: selectedSuggestionCategory)
        navigate(suggestion: selectedSuggestion)
    }

    private func openPasswordManagerPromo(_ listing: ChromeWebStoreListing) {
        // Hides the suggestions and puts the page's address back.
        clearValue()
        tabCollectionViewModel?.selectedTabViewModel?.lastAddressBarTextFieldValue = nil
        updateValue(selectedTabViewModel: nil, addressBarString: nil)
        Application.appDelegate.windowControllersManager.show(url: listing.storeURL, source: .ui, newTab: true, selected: true)
    }

}

// MARK: - Suggestion Input Method

enum SuggestionInputMethod {
    case keyboard
    case mouse
}

// MARK: - URL+makeUrl, upgradeToHttps
extension URL {

    static func makeUrl(suggestion: Suggestion?, stringValueWithoutSuffix: String, completion: @escaping (URL?, String, Bool) -> Void) {
        let finalUrl: URL?
        let userEnteredValue: String
        switch suggestion {
        case .bookmark(title: _, url: let url, isFavorite: _, _),
                .historyEntry(title: _, url: let url, _),
                .website(url: let url),
                .internalPage(title: _, url: let url, _),
                .openTab(title: _, url: let url, _, _):
            finalUrl = url
            userEnteredValue = url.absoluteString
        case .phrase(phrase: let phrase),
                .unknown(value: let phrase),
                .askAIChat(value: let phrase):
            finalUrl = URL.makeSearchUrl(from: phrase)
            userEnteredValue = phrase
        case .none:
            finalUrl = URL.makeURL(from: stringValueWithoutSuffix)
            userEnteredValue = stringValueWithoutSuffix
        }

        guard let url = finalUrl else {
            completion(finalUrl, userEnteredValue, false)
            return
        }

        upgradeToHttps(url: url, userEnteredValue: userEnteredValue, completion: completion)
    }

    static private func upgradeToHttps(url: URL, userEnteredValue: String, completion: @escaping (URL?, String, Bool) -> Void) {
        Task {
            let result = await NSApp.delegateTyped.privacyFeatures.httpsUpgrade.upgrade(url: url)
            switch result {
            case let .success(upgradedUrl):
                DispatchQueue.main.async {
                    completion(upgradedUrl, userEnteredValue, true)
                }
            case .failure:
                DispatchQueue.main.async {
                    completion(url, userEnteredValue, false)
                }
            }
        }
    }
}

// MARK: - SharingMenuDelegate
extension AddressBarTextField: SharingMenuDelegate {
    func sharingMenuRequestsSharingData() -> SharingMenu.SharingData? {
        guard let selectedTabViewModel = tabCollectionViewModel?.selectedTabViewModel,
              selectedTabViewModel.canReload,
              !selectedTabViewModel.isShowingErrorPage,
              let url = selectedTabViewModel.tab.content.userEditableUrl else { return nil }

        return (selectedTabViewModel.title, [url])
    }
}

extension Notification.Name {
    static let suggestionWindowDidShow = Notification.Name("suggestionWindowDidShow")
}
