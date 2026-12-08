//
//  MockNewTabPageOmnibarConfigProvider.swift
//
//  Copyright © 2025 DuckDuckGo. All rights reserved.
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

import Combine
import NewTabPage
import WebKit

final class MockNewTabPageOmnibarConfigProvider: NewTabPageOmnibarConfigProviding {

    @MainActor
    var mode: NewTabPageDataModel.OmnibarMode = .search {
        didSet { modeSubject.send(mode) }
    }

    private let modeSubject = PassthroughSubject<NewTabPageDataModel.OmnibarMode, Never>()
    var modePublisher: AnyPublisher<NewTabPageDataModel.OmnibarMode, Never> {
        modeSubject.eraseToAnyPublisher()
    }

    @Published var isAIChatShortcutEnabled: Bool = true

    var isAIChatShortcutEnabledPublisher: AnyPublisher<Bool, Never> {
        $isAIChatShortcutEnabled.dropFirst().eraseToAnyPublisher()
    }

    @Published var isAIChatSettingVisible: Bool = true

    var isAIChatSettingVisiblePublisher: AnyPublisher<Bool, Never> {
        $isAIChatSettingVisible.dropFirst().eraseToAnyPublisher()
    }

    @Published  var showCustomizePopover: Bool = false

    var isAIChatRecentChatsEnabled: Bool = false

    var showViewAllAiChats: Bool = false
    var showViewAllAiChatsPublisher: AnyPublisher<Bool, Never> { Just(false).eraseToAnyPublisher() }

    var isAIChatToolsEnabled: Bool = false

    var isImageGenerationEnabled: Bool = false

    var isUpdatedCreateImageEnabled: Bool = false

    var imageGenerationModelId: String?

    var activateImageGenerationResult: NewTabPageDataModel.OmnibarCreateImageModelSwitch?
    private(set) var activateImageGenerationFromModelIds: [String?] = []

    @MainActor
    func activateImageGeneration(fromModelId: String?) -> NewTabPageDataModel.OmnibarCreateImageModelSwitch? {
        activateImageGenerationFromModelIds.append(fromModelId)
        return activateImageGenerationResult
    }

    var isModelPickPerTab: Bool = false
    let userDefaultModelChangesSubject = PassthroughSubject<Void, Never>()
    var userDefaultModelChangesPublisher: AnyPublisher<Void, Never> {
        userDefaultModelChangesSubject.eraseToAnyPublisher()
    }

    @MainActor
    var preferredImageGenerationModelId: String?

    struct ModelPick: Equatable {
        let modelId: String
        let previousModelId: String?
    }
    private(set) var pickedModels: [ModelPick] = []

    func modelPicked(modelId: String, previousModelId: String?) {
        pickedModels.append(ModelPick(modelId: modelId, previousModelId: previousModelId))
    }

    private(set) var pickedReasoningEfforts: [String] = []

    func reasoningEffortPicked(_ reasoningEffort: String) {
        pickedReasoningEfforts.append(reasoningEffort)
    }

    var isWebSearchEnabled: Bool = false

    var isCustomizeResponsesEnabled: Bool = false

    var customizeResponsesStateResult = NewTabPageDataModel.OmnibarCustomizeResponsesState.none
    @MainActor
    func customizeResponsesState(requestingWebView: WKWebView?) -> NewTabPageDataModel.OmnibarCustomizeResponsesState {
        customizeResponsesStateResult
    }

    let customizeResponsesStateSubject = PassthroughSubject<Void, Never>()
    var customizeResponsesStatePublisher: AnyPublisher<Void, Never> {
        customizeResponsesStateSubject.eraseToAnyPublisher()
    }

    var refreshUsageLimitsCallCount = 0
    @MainActor
    func refreshUsageLimits(requestingWebView: WKWebView?) {
        refreshUsageLimitsCallCount += 1
    }

    var defaultModelNudgeInputShownCallCount = 0
    @MainActor
    func defaultModelNudgeInputShown(requestingWebView: WKWebView?) {
        defaultModelNudgeInputShownCallCount += 1
    }

    var defaultModelNudgeInputLeftCallCount = 0
    @MainActor
    func defaultModelNudgeInputLeft() {
        defaultModelNudgeInputLeftCallCount += 1
    }

    var defaultModelNudgeSubmittedModelIds: [String?] = []
    @MainActor
    func defaultModelNudgeChatSubmitted(modelId: String?) {
        defaultModelNudgeSubmittedModelIds.append(modelId)
    }

    var usageLimitsResult: NewTabPageDataModel.OmnibarUsageLimits?
    @MainActor
    func usageLimits() -> NewTabPageDataModel.OmnibarUsageLimits? {
        usageLimitsResult
    }

    private(set) var dismissUsageLimitsCallCount = 0
    @MainActor
    func dismissUsageLimits() {
        dismissUsageLimitsCallCount += 1
    }

    var selectUsageLimitsCtaOutcome = NewTabPageDataModel.OmnibarUsageLimitsCtaOutcome.handled
    private(set) var selectUsageLimitsCtaModelIds: [String?] = []
    @MainActor
    func selectUsageLimitsCta(modelId: String?) -> NewTabPageDataModel.OmnibarUsageLimitsCtaOutcome {
        selectUsageLimitsCtaModelIds.append(modelId)
        return selectUsageLimitsCtaOutcome
    }

    let usageLimitsSubject = PassthroughSubject<Void, Never>()
    var usageLimitsPublisher: AnyPublisher<Void, Never> {
        usageLimitsSubject.eraseToAnyPublisher()
    }

    @MainActor
    var showAttachmentPrivacyDisclaimer = false

    private(set) var attachmentPrivacyDisclaimerShownKinds: [NewTabPageDataModel.OmnibarAttachmentPrivacyKind] = []
    @MainActor
    func attachmentPrivacyDisclaimerShown(kind: NewTabPageDataModel.OmnibarAttachmentPrivacyKind) {
        attachmentPrivacyDisclaimerShownKinds.append(kind)
    }

    let attachmentPrivacySubject = PassthroughSubject<Void, Never>()
    var attachmentPrivacyDisclaimerPublisher: AnyPublisher<Void, Never> {
        attachmentPrivacySubject.eraseToAnyPublisher()
    }

    var launcherPromoResult: NewTabPageDataModel.OmnibarLauncherPromo?
    @MainActor
    func launcherPromo() -> NewTabPageDataModel.OmnibarLauncherPromo? {
        launcherPromoResult
    }

    private(set) var promptSuggestionsShownSets: [NewTabPageDataModel.OmnibarPromptSuggestionSet] = []
    private(set) var promptSuggestionClickedRefs: [NewTabPageDataModel.OmnibarPromptSuggestionRef] = []
    private(set) var promptSuggestionSentRefs: [NewTabPageDataModel.OmnibarPromptSuggestionRef] = []

    @MainActor
    func promptSuggestionsShown(set: NewTabPageDataModel.OmnibarPromptSuggestionSet) {
        promptSuggestionsShownSets.append(set)
    }

    @MainActor
    func promptSuggestionClicked(set: NewTabPageDataModel.OmnibarPromptSuggestionSet, id: String) {
        promptSuggestionClickedRefs.append(.init(set: set.rawValue, id: id))
    }

    @MainActor
    func promptSuggestionSent(set: NewTabPageDataModel.OmnibarPromptSuggestionSet, id: String) {
        promptSuggestionSentRefs.append(.init(set: set.rawValue, id: id))
    }

    private(set) var launcherPromoShownCallCount = 0
    @MainActor
    func launcherPromoShown() {
        launcherPromoShownCallCount += 1
    }

    private(set) var selectLauncherPromoCtaCallCount = 0
    @MainActor
    func selectLauncherPromoCta() {
        selectLauncherPromoCtaCallCount += 1
    }

    private(set) var dismissLauncherPromoCallCount = 0
    @MainActor
    func dismissLauncherPromo() {
        dismissLauncherPromoCallCount += 1
    }

    private(set) var launcherPromoIgnoredCallCount = 0
    @MainActor
    func launcherPromoIgnored() {
        launcherPromoIgnoredCallCount += 1
    }

    let launcherPromoSubject = PassthroughSubject<Void, Never>()
    var launcherPromoPublisher: AnyPublisher<Void, Never> {
        launcherPromoSubject.eraseToAnyPublisher()
    }

    @Published var isAttachTabsEnabled: Bool = false

    var isAttachTabsEnabledPublisher: AnyPublisher<Bool, Never> {
        $isAttachTabsEnabled.removeDuplicates().eraseToAnyPublisher()
    }

    @Published var isVoiceChatAccessEnabled: Bool = false

    /// Mirrors the real `NewTabPageOmnibarConfigProvider.isVoiceChatAccessEnabledPublisher`
    /// shape — emits the current value on subscribe (so `NewTabPageOmnibarClient.notifyConfigUpdated`
    /// fires on init) and then de-duplicates subsequent flag flips.
    var isVoiceChatAccessEnabledPublisher: AnyPublisher<Bool, Never> {
        $isVoiceChatAccessEnabled.removeDuplicates().eraseToAnyPublisher()
    }

    @Published var showAskAiSuggestion: Bool = true

    var showAskAiSuggestionPublisher: AnyPublisher<Bool, Never> {
        $showAskAiSuggestion.dropFirst().eraseToAnyPublisher()
    }

    @Published var selectedModelId: String?

    var selectedModelIdPublisher: AnyPublisher<String?, Never> {
        $selectedModelId.dropFirst().eraseToAnyPublisher()
    }

    var selectedModelShortName: String?

    var isReasoningEffortEnabled: Bool = false

    @Published var selectedReasoningEffort: String?

    var selectedReasoningEffortPublisher: AnyPublisher<String?, Never> {
        $selectedReasoningEffort.dropFirst().eraseToAnyPublisher()
    }

    @Published var isAIChatDeletionEnabled: Bool = false

    var isAIChatDeletionEnabledPublisher: AnyPublisher<Bool, Never> {
        $isAIChatDeletionEnabled.removeDuplicates().eraseToAnyPublisher()
    }

    @Published var isSearchSuggestionDeletionEnabled: Bool = false

    var isSearchSuggestionDeletionEnabledPublisher: AnyPublisher<Bool, Never> {
        $isSearchSuggestionDeletionEnabled.removeDuplicates().eraseToAnyPublisher()
    }

    @Published var requiresAiTermsAcceptance: Bool = false

    var requiresAiTermsAcceptancePublisher: AnyPublisher<Bool, Never> {
        $requiresAiTermsAcceptance.dropFirst().removeDuplicates().eraseToAnyPublisher()
    }

    var showSuggestedPrompts: Bool = false
    var suggestedPromptsPromptCount: Int = 0

    var promptSuggestions: NewTabPageDataModel.OmnibarPromptSuggestions?
    let promptSuggestionsSubject = PassthroughSubject<Void, Never>()
    var promptSuggestionsPublisher: AnyPublisher<Void, Never> {
        promptSuggestionsSubject.eraseToAnyPublisher()
    }

    let suggestedPromptsSubject = PassthroughSubject<Void, Never>()
    var suggestedPromptsPublisher: AnyPublisher<Void, Never> {
        suggestedPromptsSubject.eraseToAnyPublisher()
    }

    @Published var isPastedTextEnabled: Bool = false
    @Published var pastedTextLimits: NewTabPageDataModel.OmnibarPastedTextLimits?

    var pastedTextConfigPublisher: AnyPublisher<Void, Never> {
        $isPastedTextEnabled.dropFirst().map { _ in () }
            .merge(with: $pastedTextLimits.dropFirst().map { _ in () })
            .eraseToAnyPublisher()
    }
}
