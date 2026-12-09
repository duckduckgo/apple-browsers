//
//  NewTabPageOmnibarConfigProvider.swift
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

import AIChat
import AppKit
import WebKit
import Combine
import FeatureFlags_macOS
import NewTabPage
import PrivacyConfig
import os.log
import Persistence
import PixelKit
import Common
import FoundationExtensions

protocol NewTabPageAIChatShortcutSettingProviding: AnyObject {
    var isAIChatShortcutEnabled: Bool { get set }
    var isAIChatShortcutEnabledPublisher: AnyPublisher<Bool, Never> { get }
    var isAIChatSettingVisible: Bool { get }
    var isAIChatSettingVisiblePublisher: AnyPublisher<Bool, Never> { get }
}

final class NewTabPageAIChatShortcutSettingProvider: NewTabPageAIChatShortcutSettingProviding {
    private let aiChatMenuConfiguration: AIChatMenuVisibilityConfigurable
    private var aiChatPreferencesStorage: AIChatPreferencesStorage

    init(
        aiChatMenuConfiguration: AIChatMenuVisibilityConfigurable,
        aiChatPreferencesStorage: AIChatPreferencesStorage = DefaultAIChatPreferencesStorage()
    ) {
        self.aiChatMenuConfiguration = aiChatMenuConfiguration
        self.aiChatPreferencesStorage = aiChatPreferencesStorage
    }

    var isAIChatShortcutEnabled: Bool {
        get {
            aiChatMenuConfiguration.shouldDisplayNewTabPageShortcut
        }
        set {
            aiChatPreferencesStorage.showShortcutOnNewTabPage = newValue
        }
    }

    var isAIChatShortcutEnabledPublisher: AnyPublisher<Bool, Never> {
        aiChatMenuConfiguration.valuesChangedPublisher
            .compactMap { [weak self] in
                self?.aiChatMenuConfiguration
            }
            .map(\.shouldDisplayNewTabPageShortcut)
            .removeDuplicates()
            .eraseToAnyPublisher()
    }

    var isAIChatSettingVisible: Bool {
        aiChatPreferencesStorage.isAIFeaturesEnabled
    }

    var isAIChatSettingVisiblePublisher: AnyPublisher<Bool, Never> {
        aiChatPreferencesStorage.isAIFeaturesEnabledPublisher.eraseToAnyPublisher()
    }
}

final class NewTabPageOmnibarConfigProvider: NewTabPageOmnibarConfigProviding {
    private enum Key: String {
        case newTabPageOmnibarMode
        case newTabPageSuggestedPromptsPromptCount
        case newTabPageSuggestedPromptsHidden
    }

    private enum LegacyKey: String {
        /// Previously-used per-NTP key. Migrated into `AIChatPreferencesPersisting.selectedModelId`
        /// (shared with the native omnibar) on first init after the unification, then removed.
        case newTabPageSelectedModelId
    }

    private enum Constants: Int {
        case maxNumberOfPopoverPresentations = 5
    }

    private let keyValueStore: ThrowingKeyValueStoring
    private let aiChatShortcutSettingProvider: NewTabPageAIChatShortcutSettingProviding
    private let featureFlagger: FeatureFlagger
    private let remoteSettings: AIChatRemoteSettings
    private let privacyConfigurationManager: PrivacyConfigurationManaging
    private let firePixel: (PixelKit.Event) -> Void
    /// The persisted global pick; with new chats on the default, none, as each New Tab Page tab keeps its own.
    private let modelPick: DuckAIPublishingModelPickStoring
    let isModelPickPerTab: Bool
    let userDefaultModelChangesPublisher: AnyPublisher<Void, Never>
    /// Set while new chats start on the default.
    private let newChatDefaults: AIChatNewChatDefaultSource?
    private let searchPreferences: SearchPreferences
    private let windowControllersManager: WindowControllersManagerProtocol?
    private let duckAiStorageHandlerProvider: (BurnerMode) -> DuckAiNativeStorageHandling?
    private let termsOfServiceDisclaimer: DuckAiTermsOfServiceDisclaimer
    private let notificationCenter: NotificationCenter
    private let attachmentPrivacyDisclosureStore: AttachmentPrivacyDisclosureStoring?
    private let duckAiLauncherPromo: DuckAiLauncherPromo?
    private let userTierProvider: () -> AIChatUserTier
    private let availableModelsProvider: () -> [AIChatModel]
    private let isTrialEligibleProvider: () -> Bool
    private let allowsSubscriptionUpsellProvider: () -> Bool
    private let defaultModelNudgeStore: DuckAiDefaultModelNudgeStore
    /// `nil` falls back to the app's opener, read on the main actor when the nudge is built.
    private let aiChatTabOpener: AIChatTabOpening?
    /// Read on its own so that a missing store keeps the nudge away: the default is then only in the page.
    private let userDefaultModel: AIChatUserDefaultModelProviding?
    private let showCustomizePopoverSubject = PassthroughSubject<Bool, Never>()
    private let modeSubject = PassthroughSubject<NewTabPageDataModel.OmnibarMode, Never>()
    private let customizeResponsesChangedSubject = PassthroughSubject<Void, Never>()
    private let usageLimitsChangedSubject = PassthroughSubject<Void, Never>()
    private let attachmentPrivacyChangedSubject = PassthroughSubject<Void, Never>()
    private let suggestedPromptsChangedSubject = PassthroughSubject<Void, Never>()
    @Published private var hasExcessChats = false
    private var aiChatsProviderCancellable: AnyCancellable?
    private var chatCountCancellable: AnyCancellable?
    private let promptSuggestionsProvider: AIChatPromptSuggestionsProvider
    private var customizeResponsesChangeObserver: NSObjectProtocol?
    private var attachmentPrivacyChangeObserver: NSObjectProtocol?

    @MainActor
    init(keyValueStore: ThrowingKeyValueStoring,
         aiChatShortcutSettingProvider: NewTabPageAIChatShortcutSettingProviding,
         featureFlagger: FeatureFlagger,
         remoteSettings: AIChatRemoteSettings = AIChatRemoteSettings(),
         privacyConfigurationManager: PrivacyConfigurationManaging = Application.appDelegate.privacyFeatures.contentBlocking.privacyConfigurationManager,
         aiChatPreferencesPersistor: AIChatPreferencesPersisting = AIChatPreferencesPersistor(),
         searchPreferences: SearchPreferences,
         windowControllersManager: WindowControllersManagerProtocol? = nil,
         duckAiStorageHandlerProvider: @escaping (BurnerMode) -> DuckAiNativeStorageHandling? = { _ in nil },
         termsOfServiceStore: DuckAiTermsOfServiceStore = DuckAiTermsOfServiceStore(),
         notificationCenter: NotificationCenter = .default,
         attachmentPrivacyDisclosureStore: AttachmentPrivacyDisclosureStoring? = nil,
         duckAiLauncherPromo: DuckAiLauncherPromo? = nil,
         userTierProvider: @escaping () -> AIChatUserTier = { .free },
         availableModelsProvider: @escaping () -> [AIChatModel] = { [] },
         newChatDefaults: AIChatNewChatDefaultSource = AIChatNewChatDefaultSource(),
         isTrialEligibleProvider: @escaping () -> Bool = { false },
         allowsSubscriptionUpsellProvider: @escaping () -> Bool = { true },
         defaultModelNudgeStore: DuckAiDefaultModelNudgeStore = DuckAiDefaultModelNudgeStore(),
         aiChatTabOpener: AIChatTabOpening? = nil,
         promptSuggestionsProvider: AIChatPromptSuggestionsProvider? = nil,
         firePixel: @escaping (PixelKit.Event) -> Void = { PixelKit.fire($0, frequency: .dailyAndStandard) }) {
        self.keyValueStore = keyValueStore
        self.promptSuggestionsProvider = promptSuggestionsProvider ?? AIChatPromptSuggestionsProvider(
            keyValueStore: keyValueStore,
            featureFlagger: featureFlagger,
            chatsObserver: duckAiStorageHandlerProvider(.regular) as? DuckAiNativeChatsObserving
        )
        self.aiChatShortcutSettingProvider = aiChatShortcutSettingProvider
        self.featureFlagger = featureFlagger
        self.remoteSettings = remoteSettings
        self.privacyConfigurationManager = privacyConfigurationManager
        var aiChatPreferencesPersistor = aiChatPreferencesPersistor
        Self.migrateLegacySelectedModelIdIfNeeded(from: keyValueStore, into: &aiChatPreferencesPersistor)
        let startsNewChatsOnDefault = featureFlagger.isFeatureOn(.aiChatNewChatDefaultModel)
        self.isModelPickPerTab = startsNewChatsOnDefault
        self.modelPick = startsNewChatsOnDefault ? WebKeptModelPickStore() : PersistedModelPickStore(preferences: aiChatPreferencesPersistor)
        self.newChatDefaults = startsNewChatsOnDefault ? newChatDefaults : nil
        // One provider serves every page, so a Fire Window's page never re-points it.
        let userDefaultModel = startsNewChatsOnDefault ? duckAiStorageHandlerProvider(.regular).map(DuckAiUserDefaultModelStore.init(storage:)) : nil
        self.userDefaultModel = userDefaultModel
        self.userDefaultModelChangesPublisher = userDefaultModel?.changes.receive(on: DispatchQueue.main).eraseToAnyPublisher()
            ?? Empty().eraseToAnyPublisher()
        self.searchPreferences = searchPreferences
        self.windowControllersManager = windowControllersManager
        self.duckAiStorageHandlerProvider = duckAiStorageHandlerProvider
        self.termsOfServiceDisclaimer = DuckAiTermsOfServiceDisclaimer(featureFlagger: featureFlagger, store: termsOfServiceStore)
        self.notificationCenter = notificationCenter
        self.attachmentPrivacyDisclosureStore = attachmentPrivacyDisclosureStore
        self.duckAiLauncherPromo = duckAiLauncherPromo
        self.userTierProvider = userTierProvider
        self.availableModelsProvider = availableModelsProvider
        self.isTrialEligibleProvider = isTrialEligibleProvider
        self.allowsSubscriptionUpsellProvider = allowsSubscriptionUpsellProvider
        self.defaultModelNudgeStore = defaultModelNudgeStore
        self.aiChatTabOpener = aiChatTabOpener
        self.firePixel = firePixel

        defaultChangesCancellable = self.newChatDefaults?.defaultChanges
            .sink { [weak self] in self?.usageLimitsChangedSubject.send(()) }
        self.newChatDefaults?.observeUserDefaultModel(userDefaultModel, receivingUpdatesOn: DispatchQueue.main)

        // Address-bar Customize Responses changes (modal or toggle) post this; re-push config so open
        // NTPs update without waiting for their own toggle. The NTP's own paths notify directly.
        customizeResponsesChangeObserver = NotificationCenter.default.addObserver(
            forName: .aiChatCustomizeResponsesDidChange,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            self?.notifyCustomizeResponsesChanged()
        }

        // Any surface spending the display moves shared state, so an open NTP has to re-read it.
        attachmentPrivacyChangeObserver = NotificationCenter.default.addObserver(
            forName: .attachmentPrivacyDisclosureDidChange,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            self?.attachmentPrivacyChangedSubject.send(())
        }

        // Observed only while the chips can show, since the chats table is written to on every streamed response chunk.
        let chatsObserver = duckAiStorageHandlerProvider(.regular) as? DuckAiNativeChatsObserving
        chatCountCancellable = featureFlagger.updatesPublisher
            .map { [featureFlagger] in featureFlagger.isFeatureOn(.aiChatNtpSuggestedPrompts) }
            .prepend(featureFlagger.isFeatureOn(.aiChatNtpSuggestedPrompts))
            .removeDuplicates()
            .map { isOn -> AnyPublisher<Int, Never> in
                guard isOn, let chatsObserver else { return Empty().eraseToAnyPublisher() }
                return chatsObserver.chatCountPublisher().replaceError(with: 0).eraseToAnyPublisher()
            }
            .switchToLatest()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] chatCount in
                guard let self, self.hideSuggestedPrompts(ifReached: chatCount) else { return }
                self.suggestedPromptsChangedSubject.send(())
            }
    }

    deinit {
        if let customizeResponsesChangeObserver {
            NotificationCenter.default.removeObserver(customizeResponsesChangeObserver)
        }
        if let attachmentPrivacyChangeObserver {
            NotificationCenter.default.removeObserver(attachmentPrivacyChangeObserver)
        }
    }

    @MainActor
    var mode: NewTabPageDataModel.OmnibarMode {
        get {
            guard isAIChatShortcutEnabled && isAIChatSettingVisible else {
                return .search
            }
            return Self.storedMode(in: keyValueStore)
        }
        set {
            firePixel(NewTabPagePixel.omnibarModeChanged(mode: newValue == .search ? .search : .duckAI))
            do {
                try keyValueStore.set(newValue.rawValue, forKey: Key.newTabPageOmnibarMode.rawValue)
            } catch {
                Logger.newTabPageOmnibar.error("Failed to set omnibar mode in keyValueStore: \(error.localizedDescription)")
            }
            modeSubject.send(newValue)
        }
    }

    /// The mode last picked on the New Tab Page, whether or not Duck.ai is currently offered there.
    /// Static so it can be read without building a provider.
    static func storedMode(in keyValueStore: ThrowingKeyValueStoring) -> NewTabPageDataModel.OmnibarMode {
        do {
            if let rawValue = try keyValueStore.object(forKey: Key.newTabPageOmnibarMode.rawValue) as? String,
               let mode = NewTabPageDataModel.OmnibarMode(rawValue: rawValue) {
                return mode
            }
        } catch {
            Logger.newTabPageOmnibar.error("Failed to retrieve omnibar mode from keyValueStore: \(error.localizedDescription)")
        }
        return .search
    }

    var isAIChatShortcutEnabled: Bool {
        get {
            aiChatShortcutSettingProvider.isAIChatShortcutEnabled
        }
        set {
            aiChatShortcutSettingProvider.isAIChatShortcutEnabled = newValue
        }
    }

    var isAIChatShortcutEnabledPublisher: AnyPublisher<Bool, Never> {
        aiChatShortcutSettingProvider.isAIChatShortcutEnabledPublisher
    }

    var isAIChatSettingVisible: Bool {
        aiChatShortcutSettingProvider.isAIChatSettingVisible
    }

    var isAIChatSettingVisiblePublisher: AnyPublisher<Bool, Never> {
        aiChatShortcutSettingProvider.isAIChatSettingVisiblePublisher
    }

    var modePublisher: AnyPublisher<NewTabPageDataModel.OmnibarMode, Never> {
        modeSubject.eraseToAnyPublisher()
    }

    var isAIChatRecentChatsEnabled: Bool {
        featureFlagger.isFeatureOn(.aiChatNtpRecentChats)
    }

    var isAIChatToolsEnabled: Bool {
        featureFlagger.isFeatureOn(.aiChatNtpChatTools)
    }

    /// The shared pick, else the new-chat default; with per-tab picks, always the default. Web echoes it back.
    var selectedModelId: String? {
        get {
            modelPick.modelId ?? newChatDefaultSelection?.modelId
        }
        set {
            guard newValue != selectedModelId else { return }
            // Before the write: settling the usage message needs the model we were on.
            if let newValue {
                modelPicked(modelId: newValue, previousModelId: selectedModelId)
            }
            modelPick.modelId = newValue
        }
    }

    var selectedModelIdPublisher: AnyPublisher<String?, Never> {
        modelPick.modelIdPublisher
    }

    var selectedModelShortName: String? {
        get {
            modelPick.modelShortName ?? newChatDefaultModel?.shortName
        }
        set {
            modelPick.modelShortName = newValue
        }
    }

    /// Sent only while new chats start on the default. Every New Tab Page prompt opens a new chat, and its tab
    /// kept the pick, so anything sent other than the default counts as picked.
    func newChatModelPixelParameters(sentModelId: String?,
                                     sentReasoningEffort: String?,
                                     isImageGeneration: Bool = false) -> DuckAINewChatModelPixelParameters? {
        guard newChatDefaults != nil else { return nil }
        return DuckAINewChatModelPixelParameters(sentModelId: sentModelId,
                                                 sentReasoningEffort: sentReasoningEffort,
                                                 isModelPicked: sentModelId != newChatDefaultSelection?.modelId,
                                                 pickedReasoningEffort: sentReasoningEffort,
                                                 newChatDefault: newChatDefaultSelection,
                                                 isImageGeneration: isImageGeneration)
    }

    /// The drawer's CTA by another route, so it settles the message too.
    func modelPicked(modelId: String, previousModelId: String?) {
        usageWarningViewModel?.userSwitchedModel(from: previousModelId, to: modelId)
        defaultModelNudgeModelPicked(modelId)
        PixelKit.fire(AIChatPixel.aiChatNtpModelSelected, frequency: .dailyAndCount, includeAppVersionParameter: true)
    }

    func reasoningEffortPicked(_ reasoningEffort: String) {
        guard isReasoningEffortEnabled else { return }
        PixelKit.fire(AIChatPixel.aiChatNtpReasoningEffortSelected, frequency: .dailyAndCount, includeAppVersionParameter: true)
    }

    /// The model and effort a new chat starts on when nothing was picked; `nil` while new chats start on the last pick.
    private var newChatDefaultSelection: AIChatNewChatSelection? {
        newChatDefaults?.selectionOrLocalDefaultBeforeModelsLoad
    }

    private var newChatDefaultModel: AIChatModel? {
        guard let modelId = newChatDefaultSelection?.modelId else { return nil }
        return availableModelsProvider().first { $0.id == modelId }
    }

    private var newChatDefaultReasoningEffort: String? {
        newChatDefaultSelection?.reasoningEffort(onModelId: selectedModelId)?.rawValue
    }

    var isReasoningEffortEnabled: Bool {
        // Reasoning effort depends on the model picker being available — if tools aren't
        // enabled, there's no model picker and reasoning has nothing to attach to.
        isAIChatToolsEnabled && featureFlagger.isFeatureOn(.aiChatOmnibarReasoningEffort)
    }

    var selectedReasoningEffort: String? {
        get {
            guard isReasoningEffortEnabled else { return nil }
            return modelPick.reasoningEffort ?? newChatDefaultReasoningEffort
        }
        set {
            guard isReasoningEffortEnabled else { return }
            guard newValue != selectedReasoningEffort else { return }
            modelPick.reasoningEffort = newValue
            if let newValue {
                reasoningEffortPicked(newValue)
            }
        }
    }

    var selectedReasoningEffortPublisher: AnyPublisher<String?, Never> {
        modelPick.reasoningEffortPublisher
    }

    var isImageGenerationEnabled: Bool {
        featureFlagger.isFeatureOn(.aiChatNtpImageGeneration)
    }

    var isUpdatedCreateImageEnabled: Bool {
        isImageGenerationEnabled && featureFlagger.isFeatureOn(.updatedCreateImage)
    }

    @MainActor
    var imageGenerationModelId: String? {
        guard isUpdatedCreateImageEnabled else { return nil }
        let models = availableModelsProvider()
        return imageGenerationModel(replacing: models.first(where: { $0.id == selectedModelId }), in: models)?.id
    }

    @MainActor
    var preferredImageGenerationModelId: String? {
        AIChatModel.preferredImageGenerationModel(in: availableModelsProvider())?.id
    }

    /// With per-tab picks the store keeps nothing, so only the notice comes out of this; web switches the tab.
    @MainActor
    func activateImageGeneration(fromModelId: String?) -> NewTabPageDataModel.OmnibarCreateImageModelSwitch? {
        guard isUpdatedCreateImageEnabled else { return nil }

        let models = availableModelsProvider()
        let previousModel = models.first(where: { $0.id == (fromModelId ?? selectedModelId) })
        guard let imageModel = imageGenerationModel(replacing: previousModel, in: models),
              previousModel?.id != imageModel.id else {
            return nil
        }

        modelPick.modelId = imageModel.id
        modelPick.modelShortName = imageModel.shortName
        clearReasoningEffortIfUnsupported(by: imageModel)

        guard let previousModel else { return nil }
        let notice = AIChatCreateImageModelSwitchNotice(previousModel: previousModel, newModel: imageModel)
        return NewTabPageDataModel.OmnibarCreateImageModelSwitch(
            message: notice.localizedTitle,
            secondaryText: notice.localizedSubtitle
        )
    }

    private func imageGenerationModel(replacing currentModel: AIChatModel?, in models: [AIChatModel]) -> AIChatModel? {
        if let currentModel, currentModel.entityHasAccess, currentModel.supportsTool(.imageGeneration) {
            return currentModel
        }
        return AIChatModel.preferredImageGenerationModel(in: models)
    }

    private func clearReasoningEffortIfUnsupported(by model: AIChatModel) {
        guard let rawValue = modelPick.reasoningEffort else { return }
        guard let effort = AIChatReasoningEffort(rawValue: rawValue) else {
            modelPick.reasoningEffort = nil
            return
        }
        guard !model.supportedReasoningEffort.contains(effort) else { return }
        modelPick.reasoningEffort = nil
    }

    var isWebSearchEnabled: Bool {
        featureFlagger.isFeatureOn(.aiChatNtpWebSearch)
    }

    var isCustomizeResponsesEnabled: Bool {
        // Gated by the dedicated Customize Responses flag, matching the native omnibar entry point.
        featureFlagger.isFeatureOn(.aiChatCustomizeResponses)
    }

    @MainActor
    func customizeResponsesState(requestingWebView: WKWebView?) -> NewTabPageDataModel.OmnibarCustomizeResponsesState {
        guard let windowControllersManager else { return .none }
        let burnerMode = AIChatTabPickerSource.originTabCollectionViewModel(for: requestingWebView, in: windowControllersManager)?.burnerMode ?? .regular
        let state = CustomizeResponsesStore(storageHandler: duckAiStorageHandlerProvider(burnerMode)).currentState()
        return NewTabPageDataModel.OmnibarCustomizeResponsesState(subLabel: state.subLabel, hasCustomization: state.hasCustomization, active: state.isActive)
    }

    var customizeResponsesStatePublisher: AnyPublisher<Void, Never> {
        customizeResponsesChangedSubject.eraseToAnyPublisher()
    }

    /// Rebuilt per refresh because the burner mode depends on the requesting webview.
    private(set) var usageWarningViewModel: DuckAiUsageWarningViewModel?
    private var highUsageNoticeSource: AIChatHighUsageNoticeSource?
    private var usageLimitsCancellables = Set<AnyCancellable>()
    private var defaultChangesCancellable: AnyCancellable?

    var usageLimitsPublisher: AnyPublisher<Void, Never> {
        usageLimitsChangedSubject.eraseToAnyPublisher()
    }

    @MainActor
    func refreshUsageLimits(requestingWebView: WKWebView?) {
        guard let windowControllersManager else { return }
        let burnerMode = AIChatTabPickerSource.originTabCollectionViewModel(for: requestingWebView, in: windowControllersManager)?.burnerMode ?? .regular
        let store = DuckAiUsageLimitsStore(storageHandler: duckAiStorageHandlerProvider(burnerMode),
                                           featureFlagger: featureFlagger)
        usageLimitsCancellables.removeAll()
        let selectedModelIdProvider: () -> String? = { [weak self] in self?.selectedModelId }
        usageWarningViewModel = store.makeWarningViewModel(
            modelSuggester: DuckAiModelSuggester(
                modelsProvider: availableModelsProvider,
                currentModelIdProvider: selectedModelIdProvider
            ),
            selectedModelId: selectedModelIdProvider,
            isTrialEligible: isTrialEligibleProvider,
            allowsSubscriptionUpsell: allowsSubscriptionUpsellProvider,
            isFireMode: { burnerMode.isBurner }
        )
        highUsageNoticeSource = store.makeHighUsageNoticeSource(modelProvider: { [weak self] in
            (self?.selectedModelId, self?.selectedModelShortName)
        })
        usageWarningViewModel?.onAction = { [weak self, store] action in
            switch action {
            case .switchToModel(let suggestion), .switchToFreeModel(let suggestion):
                self?.applyModelSwitch(toModelId: suggestion.modelId, shortName: suggestion.modelShortName)
            case .startUsingWeeklyLimit(let entries):
                // The captured store carries this refresh's burner-aware handler.
                store.write(entries)
            case .tryForFree:
                // The client raises this off `selectUsageLimitsCta`'s outcome instead.
                break
            }
        }
        usageWarningViewModel?.refresh()

        store.snapshotUpdates?
            .sink { [weak self] in self?.usageWarningViewModel?.refresh() }
            .store(in: &usageLimitsCancellables)
        observeOverLimitNewChatDefault(in: store)
        // After the first resolve, so entering Duck.ai mode doesn't push an update on top of the
        // `getConfig` response that triggered it.
        usageWarningViewModel?.$warning
            .dropFirst()
            .removeDuplicates()
            .sink { [weak self] _ in self?.usageLimitsChangedSubject.send(()) }
            .store(in: &usageLimitsCancellables)
    }

    // MARK: - Default model nudge

    /// One provider serves every page, so the nudge is rebuilt only when a page from the other kind of window asks.
    private var defaultModelNudge: AIChatDefaultModelNudge?
    private var defaultModelNudgeIsBurner: Bool?
    /// Web keeps the pick per tab, so this is the model the page last reported.
    private var defaultModelNudgePickedModelId: String?
    private var isShowingDefaultModelNudge = false

    /// A page showed its Duck.ai input. A Fire Window's page gets a nudge that never shows.
    @MainActor
    func defaultModelNudgeInputShown(requestingWebView: WKWebView?) {
        let isBurner = isBurner(requestingWebView)
        if defaultModelNudge == nil || defaultModelNudgeIsBurner != isBurner {
            defaultModelNudge = makeDefaultModelNudge(isBurner: isBurner)
            defaultModelNudgeIsBurner = isBurner
        }
        defaultModelNudge?.inputShown()
    }

    /// A page loaded or left Duck.ai mode, which ends the prompt it was writing.
    @MainActor
    func defaultModelNudgeInputLeft() {
        defaultModelNudgePickedModelId = nil
        isShowingDefaultModelNudge = false
        defaultModelNudge?.inputLeft()
    }

    /// The pick can make the nudge due, so the page gets a fresh config.
    private func defaultModelNudgeModelPicked(_ modelId: String) {
        defaultModelNudgePickedModelId = modelId
        guard defaultModelNudge != nil, featureFlagger.isFeatureOn(.aiChatDefaultModelNudge) else { return }
        usageLimitsChangedSubject.send(())
    }

    @MainActor
    func defaultModelNudgeChatSubmitted(modelId: String?) {
        if let modelId {
            defaultModelNudgePickedModelId = modelId
        }
        defaultModelNudge?.promptSubmitted()
    }

    @MainActor
    private func makeDefaultModelNudge(isBurner: Bool) -> AIChatDefaultModelNudge {
        AIChatDefaultModelNudge(store: defaultModelNudgeStore,
                                featureFlagger: featureFlagger,
                                isBurner: isBurner,
                                baseline: { [weak self] in self?.defaultModelNudgeBaseline ?? .userDefault },
                                selectedModelId: { [weak self] in self?.defaultModelNudgePickedModelId ?? self?.selectedModelId },
                                surface: .newTabPage,
                                tabOpener: aiChatTabOpener ?? Application.appDelegate.aiChatTabOpener)
    }

    private var defaultModelNudgeBaseline: AIChatDefaultModelNudge.Baseline {
        guard let userDefaultModel, userDefaultModel.modelId == nil else { return .userDefault }
        return .newChatDefault(modelId: newChatDefaultSelection?.modelId)
    }

    @MainActor
    private func isBurner(_ webView: WKWebView?) -> Bool {
        guard let windowControllersManager else { return false }
        return AIChatTabPickerSource.originTabCollectionViewModel(for: webView, in: windowControllersManager)?.burnerMode.isBurner ?? false
    }

    /// Over the usage limit, new chats start on the default web sends in the usage-limits snapshot.
    private func observeOverLimitNewChatDefault(in store: DuckAiUsageLimitsStore) {
        newChatDefaults?.observeOverLimitDefaults(store.overLimitNewChatDefaultPublisher(receivingUpdatesOn: ImmediateScheduler.shared))
    }

    @MainActor
    func usageLimits() -> NewTabPageDataModel.OmnibarUsageLimits? {
        let usageLimits = usageLimitsMessage()
        isShowingDefaultModelNudge = usageLimits == nil && defaultModelNudge?.shouldShow == true
        defaultModelNudge?.displayChanged(isDisplayed: isShowingDefaultModelNudge)
        return isShowingDefaultModelNudge ? .defaultModelNudge : usageLimits
    }

    @MainActor
    private func usageLimitsMessage() -> NewTabPageDataModel.OmnibarUsageLimits? {
        if let warning = usageWarningViewModel?.warning {
            return NewTabPageDataModel.OmnibarUsageLimits(warning: warning,
                                                          alternatives: modelPickerAlternatives(for: warning))
        }
        highUsageNoticeSource?.refresh()
        guard let notice = highUsageNoticeSource?.notice else { return nil }
        return NewTabPageDataModel.OmnibarUsageLimits(notice: notice)
    }

    @MainActor
    func dismissUsageLimits() {
        if isShowingDefaultModelNudge {
            isShowingDefaultModelNudge = false
            defaultModelNudge?.dismiss()
            return
        }
        if usageWarningViewModel?.warning != nil {
            usageWarningViewModel?.dismiss()
            return
        }
        // Re-resolved first: dismissing a notice that hasn't been read since the model changed
        // records nothing and lets it come back.
        highUsageNoticeSource?.refresh()
        highUsageNoticeSource?.dismissCurrent()
    }

    @MainActor
    func selectUsageLimitsCta(modelId: String?) -> NewTabPageDataModel.OmnibarUsageLimitsCtaOutcome {
        if isShowingDefaultModelNudge, let defaultModelNudge {
            defaultModelNudge.openSettings(leavingCard: { isShowingDefaultModelNudge = false })
            return .handled
        }
        guard let viewModel = usageWarningViewModel, let action = viewModel.warning?.action else { return .handled }

        guard let modelId, modelId != action.suggestedModelId else {
            viewModel.performAction()
            if case .tryForFree = action { return .requiresSubscriptionUpsell }
            return .handled
        }

        // The chevron menu is the message's own affordance, so any pick from it settles it.
        guard let model = availableModelsProvider().first(where: { $0.id == modelId && $0.entityHasAccess }) else {
            return .handled
        }
        applyModelSwitch(toModelId: model.id, shortName: model.shortName)
        viewModel.modelSwitchedFromMessage()
        return .handled
    }

    /// Mirrors `modelPickerItems` rather than offering the step-down models web named, because web
    /// can't see this surface's picker. Gated rows and the selection go because web can't render them.
    private func modelPickerAlternatives(for warning: DuckAiUsageWarning) -> [AIChatModel] {
        guard warning.actionSwapsModel else { return [] }

        let models = warning.modelPickerOffersFreeModelsOnly
            ? availableModelsProvider().filter { !$0.isAdvanced }
            : availableModelsProvider()
        let accessible = AIChatModelSectionBuilder.groupByAccess(models: models).accessible
            .filter { $0.id != selectedModelId }
        let byLabel = AIChatModelSectionBuilder.groupByRecommendationLabel(models: accessible)
        return byLabel.withLabel + byLabel.withoutLabel
    }

    private func applyModelSwitch(toModelId modelId: String, shortName: String?) {
        // Both, or the picker label keeps showing the model we just switched away from.
        modelPick.modelId = modelId
        modelPick.modelShortName = shortName
        guard let model = availableModelsProvider().first(where: { $0.id == modelId }) else { return }
        clearReasoningEffortIfUnsupported(by: model)
    }

    func notifyCustomizeResponsesChanged() {
        customizeResponsesChangedSubject.send(())
    }

    /// The kill switch needs its own leg: every other config publisher dedupes on its own flag,
    /// so a flip of this one alone would never reach an open NTP.
    var attachmentPrivacyDisclaimerPublisher: AnyPublisher<Void, Never> {
        Publishers.Merge(
            attachmentPrivacyChangedSubject,
            featureFlagger.updatesPublisher
                .compactMap { [weak self] in self?.isAttachmentPrivacyDisclosureEnabled }
                .prepend(isAttachmentPrivacyDisclosureEnabled)
                .removeDuplicates()
                .dropFirst()
                .map { _ in () }
        ).eraseToAnyPublisher()
    }

    private var isAttachmentPrivacyDisclosureEnabled: Bool {
        featureFlagger.isFeatureOn(.aiChatAttachmentPrivacyDisclosure)
    }

    @MainActor
    func launcherPromo() -> NewTabPageDataModel.OmnibarLauncherPromo? {
        duckAiLauncherPromo?.presentation()
    }

    @MainActor
    func promptSuggestionsShown(set: NewTabPageDataModel.OmnibarPromptSuggestionSet) {
        promptSuggestionsProvider.reportShown(set: set, surface: .newTabPage)
    }

    @MainActor
    func promptSuggestionClicked(set: NewTabPageDataModel.OmnibarPromptSuggestionSet, id: String) {
        promptSuggestionsProvider.reportClicked(set: set, id: id, surface: .newTabPage)
    }

    @MainActor
    func promptSuggestionSent(set: NewTabPageDataModel.OmnibarPromptSuggestionSet, id: String) {
        promptSuggestionsProvider.reportPromptSent(set: set, id: id, surface: .newTabPage)
    }

    @MainActor
    func launcherPromoShown() {
        duckAiLauncherPromo?.shown(on: .newTab)
    }

    @MainActor
    func selectLauncherPromoCta() {
        duckAiLauncherPromo?.tryNow(on: .newTab)
    }

    @MainActor
    func dismissLauncherPromo() {
        duckAiLauncherPromo?.dismiss(on: .newTab)
    }

    @MainActor
    func launcherPromoIgnored() {
        duckAiLauncherPromo?.ignore(on: .newTab)
    }

    var launcherPromoPublisher: AnyPublisher<Void, Never> {
        duckAiLauncherPromo?.changesPublisher ?? Empty().eraseToAnyPublisher()
    }

    @MainActor
    var showAttachmentPrivacyDisclaimer: Bool {
        attachmentPrivacyDisclosure?.canShow ?? false
    }

    @MainActor
    func attachmentPrivacyDisclaimerShown(kind: NewTabPageDataModel.OmnibarAttachmentPrivacyKind) {
        attachmentPrivacyDisclosure?.claim()
        // Reported whatever the claim answers: the page has already rendered it, so it is an
        // impression either way.
        AttachmentPrivacyDisclosurePixelFirer(surface: .newTabPage).fireShown(kind: .init(kind))
    }

    @MainActor
    private var attachmentPrivacyDisclosure: AttachmentPrivacyDisclosure? {
        guard let attachmentPrivacyDisclosureStore else { return nil }

        return AttachmentPrivacyDisclosure(store: attachmentPrivacyDisclosureStore,
                                           webKeySource: duckAiStorageHandlerProvider(.regular),
                                           featureFlagger: featureFlagger)
    }

    var isAttachTabsEnabled: Bool {
        featureFlagger.isFeatureOn(.aiChatNtpAttachMoreTabs)
    }

    /// Re-emits the current `isAttachTabsEnabled` value whenever the feature-flagger reports any
    /// change. The client uses this to push `omnibar_onConfigUpdate` so an open NTP shows or hides
    /// the attach-tabs affordance without a reload when the flag flips.
    var isAttachTabsEnabledPublisher: AnyPublisher<Bool, Never> {
        featureFlagger.updatesPublisher
            .compactMap { [weak self] in self?.isAttachTabsEnabled }
            .prepend(isAttachTabsEnabled)
            .removeDuplicates()
            .eraseToAnyPublisher()
    }

    var isPastedTextEnabled: Bool {
        featureFlagger.isFeatureOn(.aiChatNtpPastedText)
    }

    var pastedTextLimits: NewTabPageDataModel.OmnibarPastedTextLimits? {
        guard isPastedTextEnabled else { return nil }
        let limits = AIChatPromptLimits(privacyConfig: privacyConfigurationManager.privacyConfig, subfeature: AIChatSubfeature.ntpPastedText)
        return .init(pasteConversionThreshold: limits.pasteConversionThreshold, maxCharacters: limits.maxCharacters)
    }

    /// The feature flagger also reports privacy config updates, so new limits reach an open NTP
    /// even when the flag doesn't change.
    var pastedTextConfigPublisher: AnyPublisher<Void, Never> {
        featureFlagger.updatesPublisher
            .compactMap { [weak self] in self.map { ($0.isPastedTextEnabled, $0.pastedTextLimits) } }
            .prepend((isPastedTextEnabled, pastedTextLimits))
            .removeDuplicates { $0 == $1 }
            .dropFirst()
            .map { _ in () }
            .eraseToAnyPublisher()
    }

    var isVoiceChatAccessEnabled: Bool {
        featureFlagger.isFeatureOn(.aiChatOmnibarVoiceChatAccess)
    }

    /// Re-emits the current `isVoiceChatAccessEnabled` value whenever the feature-flagger reports
    /// any change. The client uses this to push `omnibar_onConfigUpdate` so an open NTP swaps in
    /// or out of voice-chat mode without a reload.
    var isVoiceChatAccessEnabledPublisher: AnyPublisher<Bool, Never> {
        featureFlagger.updatesPublisher
            .compactMap { [weak self] in self?.isVoiceChatAccessEnabled }
            .prepend(isVoiceChatAccessEnabled)
            .removeDuplicates()
            .eraseToAnyPublisher()
    }

    var showAskAiSuggestion: Bool {
        searchPreferences.showAutocompleteSuggestions
    }

    /// Drops the initial value so subscriber attachment during init doesn't push a redundant
    /// `omnibar_onConfigUpdate` — matches the other `*Publisher` shapes in this provider.
    var showAskAiSuggestionPublisher: AnyPublisher<Bool, Never> {
        searchPreferences.$showAutocompleteSuggestions
            .dropFirst()
            .removeDuplicates()
            .eraseToAnyPublisher()
    }

    var isAIChatDeletionEnabled: Bool {
        featureFlagger.isFeatureOn(.aiChatNtpSuggestionsDeletion)
    }

    /// Re-emits on feature-flag change so the client can push `omnibar_onConfigUpdate` (no reload needed).
    var isAIChatDeletionEnabledPublisher: AnyPublisher<Bool, Never> {
        featureFlagger.updatesPublisher
            .compactMap { [weak self] in self?.isAIChatDeletionEnabled }
            .prepend(isAIChatDeletionEnabled)
            .removeDuplicates()
            .eraseToAnyPublisher()
    }

    var isSearchSuggestionDeletionEnabled: Bool {
        featureFlagger.isFeatureOn(.ntpSearchSuggestionsDeletion)
    }

    /// Re-emits on feature-flag change so the client can push `omnibar_onConfigUpdate` (no reload needed).
    var isSearchSuggestionDeletionEnabledPublisher: AnyPublisher<Bool, Never> {
        featureFlagger.updatesPublisher
            .compactMap { [weak self] in self?.isSearchSuggestionDeletionEnabled }
            .prepend(isSearchSuggestionDeletionEnabled)
            .removeDuplicates()
            .eraseToAnyPublisher()
    }

    var requiresAiTermsAcceptance: Bool {
        termsOfServiceDisclaimer.isRequired
    }

    /// The store posts on every acceptance, so open NTPs drop the disclaimer wherever the user accepted.
    /// The chats observer records acceptance off the main thread, hence the hop.
    var requiresAiTermsAcceptancePublisher: AnyPublisher<Bool, Never> {
        featureFlagger.updatesPublisher
            .merge(with: notificationCenter.publisher(for: .duckAiTermsOfServiceDidChange)
                .receive(on: DispatchQueue.main)
                .map { _ in () })
            .compactMap { [weak self] in self?.requiresAiTermsAcceptance }
            .prepend(requiresAiTermsAcceptance)
            .removeDuplicates()
            .eraseToAnyPublisher()
    }

    var showSuggestedPrompts: Bool {
        featureFlagger.isFeatureOn(.aiChatNtpSuggestedPrompts)
            && !suggestedPromptsHidden
            && suggestedPromptsPromptCount < suggestedPromptsPromptLimit
    }

    /// Set once the prompts sent or the saved chats reach the limit, so deleting chats doesn't bring the chips back.
    /// Each count is checked on its own rather than added up: every NTP prompt also starts a chat.
    private var suggestedPromptsHidden: Bool {
        (try? keyValueStore.object(forKey: Key.newTabPageSuggestedPromptsHidden.rawValue) as? Bool) ?? false
    }

    /// Only while the feature is on, so the chips aren't used up before the user could see them.
    /// - Returns: Whether this call hid the chips.
    @discardableResult
    private func hideSuggestedPrompts(ifReached count: Int) -> Bool {
        guard featureFlagger.isFeatureOn(.aiChatNtpSuggestedPrompts),
              !suggestedPromptsHidden,
              count >= suggestedPromptsPromptLimit else { return false }
        do {
            try keyValueStore.set(true, forKey: Key.newTabPageSuggestedPromptsHidden.rawValue)
        } catch {
            Logger.newTabPageOmnibar.error("Failed to hide suggested prompts in keyValueStore: \(error.localizedDescription)")
        }
        return true
    }

    var suggestedPromptsPromptLimit: Int {
        remoteSettings.suggestedPromptsPromptLimit
    }

    var suggestedPromptsPromptCount: Int {
        get {
            (try? keyValueStore.object(forKey: Key.newTabPageSuggestedPromptsPromptCount.rawValue) as? Int) ?? 0
        }
        set {
            do {
                try keyValueStore.set(newValue, forKey: Key.newTabPageSuggestedPromptsPromptCount.rawValue)
            } catch {
                Logger.newTabPageOmnibar.error("Failed to set suggested prompts submit count in keyValueStore: \(error.localizedDescription)")
            }
            hideSuggestedPrompts(ifReached: newValue)
            suggestedPromptsChangedSubject.send(())
        }
    }

    var promptSuggestions: NewTabPageDataModel.OmnibarPromptSuggestions? {
        promptSuggestionsProvider.promptSuggestions
    }

    var promptSuggestionsPublisher: AnyPublisher<Void, Never> {
        promptSuggestionsProvider.changesPublisher
    }

    var suggestedPromptsPublisher: AnyPublisher<Void, Never> {
        featureFlagger.updatesPublisher
            .map { _ in () }
            .merge(with: suggestedPromptsChangedSubject,
                   notificationCenter.publisher(for: .newTabPageSuggestedPromptsDidReset).map { _ in () })
            .eraseToAnyPublisher()
    }

    /// Debug menu: brings the suggested-prompt chips back by clearing the submit count and the hidden state.
    /// With the limit's worth of saved chats, they hide again the next time the chat count changes while still
    /// at the limit, or on the next launch.
    /// Static so it can run without a provider; open NTPs pick it up through the notification.
    static func resetSuggestedPrompts(in keyValueStore: ThrowingKeyValueStoring, notificationCenter: NotificationCenter = .default) {
        do {
            try keyValueStore.removeObject(forKey: Key.newTabPageSuggestedPromptsPromptCount.rawValue)
            try keyValueStore.removeObject(forKey: Key.newTabPageSuggestedPromptsHidden.rawValue)
        } catch {
            Logger.newTabPageOmnibar.error("Failed to reset suggested prompts in keyValueStore: \(error.localizedDescription)")
        }
        notificationCenter.post(name: .newTabPageSuggestedPromptsDidReset, object: nil)
    }

    var showCustomizePopover: Bool {
        get {
            // We no longer present the tooltip
            return false
        }
        set {
        }
    }

    var showViewAllAiChats: Bool {
        featureFlagger.isFeatureOn(.aiChatNtpRecentChats)
            && featureFlagger.isFeatureOn(.aiChatNtpViewAllChats)
            && searchPreferences.showAutocompleteSuggestions
            && hasExcessChats
    }

    /// Re-evaluates `showViewAllAiChats` whenever either `hasExcessChats` or the autocomplete
    /// preference flips. Without the second input, disabling Autocomplete suggestions would leave
    /// a stale `true` in `hasExcessChats` (set on a prior `aiChats(query:)` call that fetched
    /// suggestions), and the web could be told to show a "View All" button while the chats
    /// response is empty.
    ///
    /// The closure reads the values straight off `CombineLatest` rather than calling
    /// `self.showViewAllAiChats`. `@Published` fires in `willSet`, so the stored property is
    /// still the old value when the publisher emits — reading the getter at that point would
    /// race against the assignment.
    var showViewAllAiChatsPublisher: AnyPublisher<Bool, Never> {
        Publishers.CombineLatest(
            $hasExcessChats,
            searchPreferences.$showAutocompleteSuggestions
        )
        .map { [weak self] hasExcess, showAutocomplete in
            guard let self else { return false }
            return self.featureFlagger.isFeatureOn(.aiChatNtpRecentChats)
                && self.featureFlagger.isFeatureOn(.aiChatNtpViewAllChats)
                && showAutocomplete
                && hasExcess
        }
        .removeDuplicates()
        .eraseToAnyPublisher()
    }

    func configure(aiChatsProvider: NewTabPageOmnibarAiChatsProviding) {
        aiChatsProviderCancellable = aiChatsProvider.hasExcessChatsPublisher
            .sink { [weak self] hasExcess in
                guard let self else { return }
                self.hasExcessChats = hasExcess
            }
    }

    /// One-time migration: copy the old NTP-only model id into the shared `AIChatPreferencesPersisting`
    /// store when the shared value is absent, then drop the legacy key so subsequent launches skip the work.
    ///
    /// The legacy NTP store never cached a short name, so on the upgrade path we seed it with the
    /// model id as a placeholder. This keeps the native omnibar's model picker visible on first
    /// launch post-upgrade (the picker is hidden when both `models` and `selectedModelShortName`
    /// are empty). The real short name replaces the placeholder once the models fetch completes.
    private static func migrateLegacySelectedModelIdIfNeeded(
        from keyValueStore: ThrowingKeyValueStoring,
        into persistor: inout AIChatPreferencesPersisting
    ) {
        let legacyKey = LegacyKey.newTabPageSelectedModelId.rawValue
        guard let legacyValue = try? keyValueStore.object(forKey: legacyKey) as? String else {
            return
        }
        if persistor.selectedModelId == nil {
            persistor.selectedModelId = legacyValue
            if persistor.selectedModelShortName == nil {
                persistor.selectedModelShortName = legacyValue
            }
        }
        try? keyValueStore.removeObject(forKey: legacyKey)
    }

}

extension Notification.Name {
    static let newTabPageSuggestedPromptsDidReset = Notification.Name("newTabPageSuggestedPromptsDidReset")
}
