//
//  NewTabPageOmnibarClient.swift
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
import Combine
import Common
import FoundationExtensions
import WebKit

public final class NewTabPageOmnibarClient: NewTabPageUserScriptClient {

    enum MessageName: String, CaseIterable {
        case getConfig = "omnibar_getConfig"
        case setConfig = "omnibar_setConfig"
        case getSuggestions = "omnibar_getSuggestions"
        case submitSearch = "omnibar_submitSearch"
        case onConfigUpdate = "omnibar_onConfigUpdate"
        case onUserDefaultModelChange = "omnibar_onUserDefaultModelChange"
        case openSuggestion = "omnibar_openSuggestion"
        case submitChat = "omnibar_submitChat"
        case getAiChats = "omnibar_getAiChats"
        case openAiChat = "omnibar_openAiChat"
        case viewAllAIChats = "omnibar_viewAllAIChats"
        case openCustomizeResponses = "omnibar_openCustomizeResponses"
        case openPrivacyTerms = "omnibar_openPrivacyTerms"
        case setCustomizeResponsesActive = "omnibar_setCustomizeResponsesActive"
        case getOpenTabs = "omnibar_getOpenTabs"
        case getTabContent = "omnibar_getTabContent"
        case inspectPdf = "omnibar_inspectPdf"
        case showSubscriptionUpsell = "omnibar_showSubscriptionUpsell"
        case showSubscriptionUpgrade = "omnibar_showSubscriptionUpgrade"
        case confirmDeleteAiChat = "omnibar_confirmDeleteAiChat"
        case removeSuggestion = "omnibar_removeSuggestion"
        case setImageGenerationActive = "omnibar_setImageGenerationActive"
        case dismissCreateImageModelSwitch = "omnibar_dismissCreateImageModelSwitch"
        case dismissUsageLimits = "omnibar_dismissUsageLimits"
        case attachmentPrivacyDisclaimerShown = "omnibar_attachmentPrivacyDisclaimerShown"
        case attachmentErrorShown = "omnibar_attachmentErrorShown"
        case openAttachmentPrivacyLearnMore = "omnibar_openAttachmentPrivacyLearnMore"
        case selectUsageLimitsCta = "omnibar_selectUsageLimitsCta"
        case selectModel = "omnibar_selectModel"
        case selectReasoningEffort = "omnibar_selectReasoningEffort"
        case launcherPromoShown = "omnibar_launcherPromoShown"
        case selectLauncherPromoCta = "omnibar_selectLauncherPromoCta"
        case dismissLauncherPromo = "omnibar_dismissLauncherPromo"
        case captureScreenshot = "omnibar_captureScreenshot"
        case promptSuggestionsShown = "omnibar_promptSuggestionsShown"
        case promptSuggestionClicked = "omnibar_promptSuggestionClicked"
    }

    private let configProvider: NewTabPageOmnibarConfigProviding
    private let suggestionsProvider: NewTabPageOmnibarSuggestionsProviding
    private let aiChatsProvider: NewTabPageOmnibarAiChatsProviding
    private let modelsProvider: NewTabPageOmnibarModelsProviding?
    private let actionHandler: NewTabPageOmnibarActionsHandling
    private let tabsProvider: NewTabPageOmnibarTabsProviding
    private let subscriptionDialogPresenter: NewTabPageOmnibarSubscriptionDialogPresenting?
    private let screenshotProvider: NewTabPageOmnibarScreenshotProviding?
    private var createImageModelSwitch: NewTabPageDataModel.OmnibarCreateImageModelSwitch?
    private var cancellables = Set<AnyCancellable>()

    @MainActor
    public init(configProvider: NewTabPageOmnibarConfigProviding,
                suggestionsProvider: NewTabPageOmnibarSuggestionsProviding,
                aiChatsProvider: NewTabPageOmnibarAiChatsProviding,
                modelsProvider: NewTabPageOmnibarModelsProviding? = nil,
                actionHandler: NewTabPageOmnibarActionsHandling,
                tabsProvider: NewTabPageOmnibarTabsProviding,
                subscriptionDialogPresenter: NewTabPageOmnibarSubscriptionDialogPresenting? = nil,
                screenshotProvider: NewTabPageOmnibarScreenshotProviding? = nil) {
        self.configProvider = configProvider
        self.suggestionsProvider = suggestionsProvider
        self.aiChatsProvider = aiChatsProvider
        self.modelsProvider = modelsProvider
        self.actionHandler = actionHandler
        self.tabsProvider = tabsProvider
        self.subscriptionDialogPresenter = subscriptionDialogPresenter
        self.screenshotProvider = screenshotProvider
        super.init()

        Publishers.MergeMany(
            configProvider.isAIChatShortcutEnabledPublisher.map { _ in () }.eraseToAnyPublisher(),
            configProvider.isAIChatSettingVisiblePublisher.map { _ in () }.eraseToAnyPublisher(),
            configProvider.modePublisher.map { _ in () }.eraseToAnyPublisher(),
            configProvider.showViewAllAiChatsPublisher.map { _ in () }.eraseToAnyPublisher(),
            configProvider.selectedModelIdPublisher.map { _ in () }.eraseToAnyPublisher(),
            configProvider.selectedReasoningEffortPublisher.map { _ in () }.eraseToAnyPublisher(),
            configProvider.showAskAiSuggestionPublisher.map { _ in () }.eraseToAnyPublisher(),
            configProvider.isAttachTabsEnabledPublisher.map { _ in () }.eraseToAnyPublisher(),
            configProvider.isAIChatDeletionEnabledPublisher.map { _ in () }.eraseToAnyPublisher(),
            configProvider.isSearchSuggestionDeletionEnabledPublisher.map { _ in () }.eraseToAnyPublisher(),
            configProvider.customizeResponsesStatePublisher.map { _ in () }.eraseToAnyPublisher(),
            configProvider.usageLimitsPublisher.map { _ in () }.eraseToAnyPublisher(),
            configProvider.requiresAiTermsAcceptancePublisher.map { _ in () }.eraseToAnyPublisher(),
            configProvider.attachmentPrivacyDisclaimerPublisher.eraseToAnyPublisher(),
            configProvider.launcherPromoPublisher.eraseToAnyPublisher(),
            configProvider.suggestedPromptsPublisher.eraseToAnyPublisher(),
            configProvider.promptSuggestionsPublisher,
            configProvider.pastedTextConfigPublisher,
            screenshotProvider?.configChangesPublisher ?? Empty<Void, Never>().eraseToAnyPublisher()
        )
        .sink { [weak self] _ in
            Task { @MainActor in
                self?.notifyConfigUpdated()
            }
        }
        .store(in: &cancellables)

        configProvider.modePublisher
            .filter { $0 == .ai }
            .sink { [weak self] _ in
                Task { @MainActor in
                    await self?.refreshModelsAndNotify()
                }
            }
            .store(in: &cancellables)

        configProvider.userDefaultModelChangesPublisher
            .sink { [weak self] in
                Task { @MainActor in
                    self?.pushMessage(named: MessageName.onUserDefaultModelChange.rawValue, params: nil)
                }
            }
            .store(in: &cancellables)

        modelsProvider?.modelsDidChangePublisher
            .sink { [weak self] _ in
                Task { @MainActor in
                    await self?.refreshModelsAndNotify()
                }
            }
            .store(in: &cancellables)
    }

    public override func registerMessageHandlers(for userScript: NewTabPageUserScript) {
        userScript.registerMessageHandlers([
            MessageName.getConfig.rawValue: { [weak self] in try await self?.getConfig(params: $0, original: $1) },
            MessageName.setConfig.rawValue: { [weak self] in try await self?.setConfig(params: $0, original: $1) },
            MessageName.getSuggestions.rawValue: { [weak self] in try await self?.getSuggestions(params: $0, original: $1) },
            MessageName.submitSearch.rawValue: { [weak self] in try await self?.submitSearch(params: $0, original: $1) },
            MessageName.openSuggestion.rawValue: { [weak self] in try await self?.openSuggestion(params: $0, original: $1) },
            MessageName.submitChat.rawValue: { [weak self] in try await self?.submitChat(params: $0, original: $1) },
            MessageName.getAiChats.rawValue: { [weak self] in try await self?.getAiChats(params: $0, original: $1) },
            MessageName.openAiChat.rawValue: { [weak self] in try await self?.openAiChat(params: $0, original: $1) },
            MessageName.viewAllAIChats.rawValue: { [weak self] in try await self?.viewAllAIChats(params: $0, original: $1) },
            MessageName.openCustomizeResponses.rawValue: { [weak self] in try await self?.openCustomizeResponses(params: $0, original: $1) },
            MessageName.openPrivacyTerms.rawValue: { [weak self] in try await self?.openPrivacyTerms(params: $0, original: $1) },
            MessageName.setCustomizeResponsesActive.rawValue: { [weak self] in try await self?.setCustomizeResponsesActive(params: $0, original: $1) },
            MessageName.getOpenTabs.rawValue: { [weak self] in try await self?.getOpenTabs(params: $0, original: $1) },
            MessageName.getTabContent.rawValue: { [weak self] in try await self?.getTabContent(params: $0, original: $1) },
            MessageName.inspectPdf.rawValue: { [weak self] in try await self?.inspectPdf(params: $0, original: $1) },
            MessageName.showSubscriptionUpsell.rawValue: { [weak self] in try await self?.showSubscriptionUpsell(params: $0, original: $1) },
            MessageName.showSubscriptionUpgrade.rawValue: { [weak self] in try await self?.showSubscriptionUpgrade(params: $0, original: $1) },
            MessageName.confirmDeleteAiChat.rawValue: { [weak self] in try await self?.confirmDeleteAiChat(params: $0, original: $1) },
            MessageName.removeSuggestion.rawValue: { [weak self] in try await self?.removeSuggestion(params: $0, original: $1) },
            MessageName.setImageGenerationActive.rawValue: { [weak self] in try await self?.setImageGenerationActive(params: $0, original: $1) },
            MessageName.dismissCreateImageModelSwitch.rawValue: { [weak self] in try await self?.dismissCreateImageModelSwitch(params: $0, original: $1) },
            MessageName.dismissUsageLimits.rawValue: { [weak self] in try await self?.dismissUsageLimits(params: $0, original: $1) },
            MessageName.attachmentPrivacyDisclaimerShown.rawValue: { [weak self] in try await self?.attachmentPrivacyDisclaimerShown(params: $0, original: $1) },
            MessageName.attachmentErrorShown.rawValue: { [weak self] in try await self?.attachmentErrorShown(params: $0, original: $1) },
            MessageName.openAttachmentPrivacyLearnMore.rawValue: { [weak self] in try await self?.openAttachmentPrivacyLearnMore(params: $0, original: $1) },
            MessageName.selectUsageLimitsCta.rawValue: { [weak self] in try await self?.selectUsageLimitsCta(params: $0, original: $1) },
            MessageName.selectModel.rawValue: { [weak self] in try await self?.selectModel(params: $0, original: $1) },
            MessageName.selectReasoningEffort.rawValue: { [weak self] in try await self?.selectReasoningEffort(params: $0, original: $1) },
            MessageName.launcherPromoShown.rawValue: { [weak self] in try await self?.launcherPromoShown(params: $0, original: $1) },
            MessageName.selectLauncherPromoCta.rawValue: { [weak self] in try await self?.selectLauncherPromoCta(params: $0, original: $1) },
            MessageName.dismissLauncherPromo.rawValue: { [weak self] in try await self?.dismissLauncherPromo(params: $0, original: $1) },
            MessageName.captureScreenshot.rawValue: { [weak self] in try await self?.captureScreenshot(params: $0, original: $1) },
            MessageName.promptSuggestionsShown.rawValue: { [weak self] in try await self?.promptSuggestionsShown(params: $0, original: $1) },
            MessageName.promptSuggestionClicked.rawValue: { [weak self] in try await self?.promptSuggestionClicked(params: $0, original: $1) }
        ])
    }

    @MainActor
    private func getConfig(params: Any, original: WKScriptMessage) async throws -> Encodable? {
        let aiModelSections = await modelsProvider?.fetchAIModelSections()
        let customize = configProvider.customizeResponsesState(requestingWebView: original.webView)
        // A loading page starts a new prompt.
        configProvider.defaultModelNudgeInputLeft()
        // An NTP that loads already in Duck.ai mode never sends `setConfig`, so it needs its own read.
        if configProvider.mode == .ai {
            configProvider.refreshUsageLimits(requestingWebView: original.webView)
            configProvider.defaultModelNudgeInputShown(requestingWebView: original.webView)
        }
        return NewTabPageDataModel.OmnibarConfig(
            mode: configProvider.mode,
            enableAi: configProvider.isAIChatShortcutEnabled,
            showAiSetting: configProvider.isAIChatSettingVisible,
            showCustomizePopover: configProvider.showCustomizePopover,
            enableRecentAiChats: configProvider.isAIChatRecentChatsEnabled,
            showViewAllAiChats: configProvider.showViewAllAiChats,
            enableAiChatTools: configProvider.isAIChatToolsEnabled,
            enableImageGeneration: configProvider.isImageGenerationEnabled,
            enableWebSearch: configProvider.isWebSearchEnabled,
            enableCustomizeResponses: configProvider.isCustomizeResponsesEnabled,
            customizeSubLabel: customize.hasCustomization ? customize.subLabel : nil,
            hasCustomization: customize.hasCustomization,
            customizationActive: customize.active,
            enableVoiceChatAccess: true,
            enableAskAiSuggestion: configProvider.showAskAiSuggestion,
            selectedModelId: configProvider.selectedModelId,
            aiModelSections: sectionsForWeb(aiModelSections),
            selectedReasoningEffort: configProvider.selectedReasoningEffort,
            enableAttachTabs: configProvider.isAttachTabsEnabled,
            attachmentLimits: modelsProvider?.attachmentLimits,
            isEligibleForFreeTrial: modelsProvider?.isEligibleForFreeTrial,
            enableAiChatDeletion: configProvider.isAIChatDeletionEnabled,
            enableSearchSuggestionDeletion: configProvider.isSearchSuggestionDeletionEnabled,
            showAttachmentPrivacyDisclaimer: configProvider.showAttachmentPrivacyDisclaimer,
            enableUpdatedCreateImage: configProvider.isUpdatedCreateImageEnabled,
            createImageModelSwitch: createImageModelSwitch,
            usageLimits: configProvider.usageLimits(),
            requiresAiTermsAcceptance: configProvider.requiresAiTermsAcceptance,
            launcherPromo: configProvider.launcherPromo(),
            showSuggestedPrompts: configProvider.showSuggestedPrompts,
            screenshotModes: screenshotProvider?.screenshotModes,
            enablePastedAttachments: screenshotProvider?.enablePastedAttachments,
            enablePastedText: configProvider.isPastedTextEnabled,
            pastedTextLimits: configProvider.pastedTextLimits,
            enablePerTabModelPick: configProvider.isModelPickPerTab,
            imageGenerationModelId: perTabImageGenerationModelId,
            promptSuggestions: configProvider.promptSuggestions,
            fileAttachmentsUnavailable: configProvider.isPdfInspectionEnabled ? modelsProvider.map { $0.attachmentLimits == nil } : nil,
            enablePdfInspection: configProvider.isPdfInspectionEnabled ? true : nil
        )
    }

    @MainActor
    private func setConfig(params: Any, original: WKScriptMessage) async throws -> Encodable? {
        guard let config: NewTabPageDataModel.OmnibarConfig = DecodableHelper.decode(from: params) else {
            return nil
        }
        configProvider.mode = config.mode
        if config.mode == .ai {
            configProvider.refreshUsageLimits(requestingWebView: original.webView)
            configProvider.defaultModelNudgeInputShown(requestingWebView: original.webView)
        } else {
            configProvider.defaultModelNudgeInputLeft()
        }
        configProvider.isAIChatShortcutEnabled = config.enableAi
        if let showCustomizePopover = config.showCustomizePopover {
            configProvider.showCustomizePopover = showCustomizePopover
        }
        // With per-tab picks the model fields only echo the default.
        if !configProvider.isModelPickPerTab {
            persistModelPick(from: config)
        }
        return nil
    }

    /// Web echoes the whole config, so a shared pick arrives here with every other setting.
    @MainActor
    private func persistModelPick(from config: NewTabPageDataModel.OmnibarConfig) {
        if let selectedModelId = config.selectedModelId {
            let item = matchedItem(forModelId: selectedModelId)
            // Reject a model we know is gated; an unmatched id (sections not fetched yet) passes through.
            if item?.isAvailable != false {
                // Only refresh the cached short name when the id changes, so echoing back the same
                // id doesn't null out a valid cache before `lastFetchedSections` is populated.
                let didChangeModelId = configProvider.selectedModelId != selectedModelId
                configProvider.selectedModelId = selectedModelId
                if didChangeModelId {
                    configProvider.selectedModelShortName = item?.shortName
                }
            }
        }
        persistReasoningEffort(from: config)
    }

    /// Only a page that keeps per-tab picks switches a tab's model for Create Image itself.
    @MainActor
    private var perTabImageGenerationModelId: String? {
        configProvider.isModelPickPerTab ? configProvider.preferredImageGenerationModelId : nil
    }

    @MainActor
    private func selectModel(params: Any, original: WKScriptMessage) async throws -> Encodable? {
        guard let action: NewTabPageDataModel.OmnibarSelectModelAction = DecodableHelper.decode(from: params) else {
            return nil
        }
        configProvider.modelPicked(modelId: action.modelId, previousModelId: action.previousModelId)
        return nil
    }

    @MainActor
    private func selectReasoningEffort(params: Any, original: WKScriptMessage) async throws -> Encodable? {
        guard let action: NewTabPageDataModel.OmnibarSelectReasoningEffortAction = DecodableHelper.decode(from: params) else {
            return nil
        }
        configProvider.reasoningEffortPicked(action.reasoningEffort)
        return nil
    }

    /// Only persists when the feature is on, the selected model isn't gated, and the value is
    /// supported by that model — guards against a stale value surviving a model/tier change.
    @MainActor
    private func persistReasoningEffort(from config: NewTabPageDataModel.OmnibarConfig) {
        guard configProvider.isReasoningEffortEnabled else { return }
        let incoming = config.selectedReasoningEffort
        guard let incoming else {
            configProvider.selectedReasoningEffort = nil
            return
        }
        let item = matchedItem(forModelId: configProvider.selectedModelId)
        guard item?.isAvailable != false,
              item?.reasoningEfforts.filter(\.isAvailable).map(\.id).contains(incoming) == true
        else { return }
        configProvider.selectedReasoningEffort = incoming
    }

    @MainActor
    private func refreshModelsAndNotify() async {
        _ = await modelsProvider?.fetchAIModelSections()
        notifyConfigUpdated()
    }

    @MainActor
    private func notifyConfigUpdated() {
        let customize = configProvider.customizeResponsesState(requestingWebView: nil)
        let config = NewTabPageDataModel.OmnibarConfig(
            mode: configProvider.mode,
            enableAi: configProvider.isAIChatShortcutEnabled,
            showAiSetting: configProvider.isAIChatSettingVisible,
            showCustomizePopover: configProvider.showCustomizePopover,
            enableRecentAiChats: configProvider.isAIChatRecentChatsEnabled,
            showViewAllAiChats: configProvider.showViewAllAiChats,
            enableAiChatTools: configProvider.isAIChatToolsEnabled,
            enableImageGeneration: configProvider.isImageGenerationEnabled,
            enableWebSearch: configProvider.isWebSearchEnabled,
            enableCustomizeResponses: configProvider.isCustomizeResponsesEnabled,
            customizeSubLabel: customize.hasCustomization ? customize.subLabel : nil,
            hasCustomization: customize.hasCustomization,
            customizationActive: customize.active,
            enableVoiceChatAccess: true,
            enableAskAiSuggestion: configProvider.showAskAiSuggestion,
            selectedModelId: configProvider.selectedModelId,
            aiModelSections: sectionsForWeb(modelsProvider?.lastFetchedSections),
            selectedReasoningEffort: configProvider.selectedReasoningEffort,
            enableAttachTabs: configProvider.isAttachTabsEnabled,
            attachmentLimits: modelsProvider?.attachmentLimits,
            isEligibleForFreeTrial: modelsProvider?.isEligibleForFreeTrial,
            enableAiChatDeletion: configProvider.isAIChatDeletionEnabled,
            enableSearchSuggestionDeletion: configProvider.isSearchSuggestionDeletionEnabled,
            showAttachmentPrivacyDisclaimer: configProvider.showAttachmentPrivacyDisclaimer,
            enableUpdatedCreateImage: configProvider.isUpdatedCreateImageEnabled,
            createImageModelSwitch: createImageModelSwitch,
            usageLimits: configProvider.usageLimits(),
            requiresAiTermsAcceptance: configProvider.requiresAiTermsAcceptance,
            launcherPromo: configProvider.launcherPromo(),
            showSuggestedPrompts: configProvider.showSuggestedPrompts,
            screenshotModes: screenshotProvider?.screenshotModes,
            enablePastedAttachments: screenshotProvider?.enablePastedAttachments,
            enablePastedText: configProvider.isPastedTextEnabled,
            pastedTextLimits: configProvider.pastedTextLimits,
            enablePerTabModelPick: configProvider.isModelPickPerTab,
            imageGenerationModelId: perTabImageGenerationModelId,
            promptSuggestions: configProvider.promptSuggestions,
            fileAttachmentsUnavailable: configProvider.isPdfInspectionEnabled ? modelsProvider.map { $0.attachmentLimits == nil } : nil,
            enablePdfInspection: configProvider.isPdfInspectionEnabled ? true : nil
        )
        pushMessage(named: MessageName.onConfigUpdate.rawValue, params: config)
    }

    /// Strips `reasoningEfforts` when the feature is off, so the web hides the picker with no
    /// flag check of its own.
    @MainActor
    private func sectionsForWeb(_ sections: [NewTabPageDataModel.AIModelSection]?) -> [NewTabPageDataModel.AIModelSection]? {
        guard let sections else { return nil }
        guard !configProvider.isReasoningEffortEnabled else { return sections }
        return sections.map { section in
            NewTabPageDataModel.AIModelSection(
                header: section.header,
                items: section.items.map { item in
                    var copy = item
                    copy.reasoningEfforts = []
                    return copy
                }
            )
        }
    }

    private func getSuggestions(params: Any, original: WKScriptMessage) async throws -> Encodable? {
        guard let request: NewTabPageDataModel.OmnibarGetSuggestionsRequest = DecodableHelper.decode(from: params) else {
            return nil
        }
        return NewTabPageDataModel.SuggestionsData(suggestions: await suggestionsProvider.suggestions(for: request.term))
    }

    private func submitSearch(params: Any, original: WKScriptMessage) async throws -> Encodable? {
        guard let action: NewTabPageDataModel.SubmitSearchAction = DecodableHelper.decode(from: params) else {
            return nil
        }
        await actionHandler.submitSearch(action.term, target: action.target)
        return nil
    }

    private func openSuggestion(params: Any, original: WKScriptMessage) async throws -> Encodable? {
        guard let action: NewTabPageDataModel.OpenSuggestionAction = DecodableHelper.decode(from: params) else {
            return nil
        }
        await actionHandler.openSuggestion(action.suggestion, target: action.target)
        return nil
    }

    @MainActor
    private func submitChat(params: Any, original: WKScriptMessage) async throws -> Encodable? {
        guard let action: NewTabPageDataModel.SubmitChatAction = DecodableHelper.decode(from: params) else {
            return nil
        }
        let isUpdatedImageGenerationSubmission = configProvider.isUpdatedCreateImageEnabled && action.mode == AIChatNativePrompt.imageGenerationMode
        let imageGenerationModelId = isUpdatedImageGenerationSubmission ? configProvider.imageGenerationModelId : nil
        let modelId = isUpdatedImageGenerationSubmission ? imageGenerationModelId : modelIdForSubmission(action: action)
        let toolChoice: [String]? = if isUpdatedImageGenerationSubmission {
            imageGenerationModelId == nil ? nil : [AIChatRAGTool.imageGeneration.rawValue]
        } else {
            action.toolChoice
        }
        if !isUpdatedImageGenerationSubmission {
            configProvider.defaultModelNudgeChatSubmitted(modelId: modelId)
        }
        await actionHandler.submitChat(
            action.chat,
            target: action.target,
            modelId: modelId,
            images: action.images,
            mode: imageGenerationModelId == nil ? action.mode : nil,
            toolChoice: toolChoice,
            reasoningEffort: isUpdatedImageGenerationSubmission ? nil : reasoningEffortForSubmission(action: action),
            pageContexts: action.pageContext,
            files: action.files,
            textPasted: configProvider.isPastedTextEnabled ? action.textPasted : nil,
            aiTermsAccepted: action.aiTermsAccepted == true
        )
        if let suggestedPromptId = action.suggestedPromptId {
            actionHandler.suggestedPromptSubmitted(promptId: suggestedPromptId)
        }
        // Chip and typed prompts both count toward hiding the chips; voice chats don't. Only counted
        // while the chips are on, so prompts sent with the feature off don't use them up.
        if configProvider.showSuggestedPrompts, action.mode != AIChatNativePrompt.voiceMode {
            configProvider.suggestedPromptsPromptCount += 1
        }
        if action.launcherPromoVisible == true {
            configProvider.launcherPromoIgnored()
        }
        if let promptSuggestion = action.promptSuggestion, let set = promptSuggestion.chipSet, let id = promptSuggestion.id {
            configProvider.promptSuggestionSent(set: set, id: id)
        }
        return nil
    }

    @MainActor
    private func promptSuggestionsShown(params: Any, original: WKScriptMessage) async throws -> Encodable? {
        guard let action: NewTabPageDataModel.OmnibarPromptSuggestionsShownAction = DecodableHelper.decode(from: params) else {
            return nil
        }
        configProvider.promptSuggestionsShown(set: action.set)
        return nil
    }

    @MainActor
    private func promptSuggestionClicked(params: Any, original: WKScriptMessage) async throws -> Encodable? {
        guard let ref: NewTabPageDataModel.OmnibarPromptSuggestionRef = DecodableHelper.decode(from: params),
              let set = ref.chipSet, let id = ref.id else {
            return nil
        }
        configProvider.promptSuggestionClicked(set: set, id: id)
        return nil
    }

    /// Single shared lookup for the gating checks below — avoids re-flattening
    /// `lastFetchedSections` at every call site.
    @MainActor
    private func matchedItem(forModelId modelId: String?) -> NewTabPageDataModel.AIModelItem? {
        modelsProvider?.lastFetchedSections?
            .flatMap(\.items)
            .first(where: { $0.id == modelId })
    }

    /// `nil` if the model is gated — guards a stale or forged `modelId` from reaching a model the
    /// user's tier doesn't grant.
    @MainActor
    private func modelIdForSubmission(action: NewTabPageDataModel.SubmitChatAction) -> String? {
        guard let modelId = action.modelId else { return nil }
        return matchedItem(forModelId: modelId)?.isAvailable == false ? nil : modelId
    }

    @MainActor
    private func setImageGenerationActive(params: Any, original: WKScriptMessage) async throws -> Encodable? {
        guard configProvider.isUpdatedCreateImageEnabled,
              let request: NewTabPageDataModel.OmnibarSetImageGenerationActive = DecodableHelper.decode(from: params) else {
            return nil
        }
        createImageModelSwitch = request.active ? configProvider.activateImageGeneration(fromModelId: request.modelId) : nil
        notifyConfigUpdated()
        return nil
    }

    @MainActor
    private func dismissCreateImageModelSwitch(params: Any, original: WKScriptMessage) async throws -> Encodable? {
        createImageModelSwitch = nil
        notifyConfigUpdated()
        return nil
    }

    @MainActor
    private func dismissUsageLimits(params: Any, original: WKScriptMessage) async throws -> Encodable? {
        configProvider.dismissUsageLimits()
        notifyConfigUpdated()
        return nil
    }

    /// The provider spends the display, which moves the count and re-pushes the config through
    /// `attachmentPrivacyDisclaimerPublisher`.
    @MainActor
    private func attachmentPrivacyDisclaimerShown(params: Any, original: WKScriptMessage) async throws -> Encodable? {
        guard let action: NewTabPageDataModel.OmnibarAttachmentPrivacyDisclaimerShown = DecodableHelper.decode(from: params) else {
            return nil
        }
        configProvider.attachmentPrivacyDisclaimerShown(kind: action.kind)
        return nil
    }

    @MainActor
    private func openAttachmentPrivacyLearnMore(params: Any, original: WKScriptMessage) async throws -> Encodable? {
        guard let action: NewTabPageDataModel.OmnibarOpenAttachmentPrivacyLearnMore = DecodableHelper.decode(from: params) else {
            return nil
        }
        actionHandler.openAttachmentPrivacyLearnMore(kind: action.kind)
        return nil
    }

    /// An absent `modelId` is valid — the upsell and the weekly hand-off send none — so a failed
    /// decode means no model rather than nothing to do.
    @MainActor
    private func selectUsageLimitsCta(params: Any, original: WKScriptMessage) async throws -> Encodable? {
        let action: NewTabPageDataModel.OmnibarSelectUsageLimitsCtaAction? = DecodableHelper.decode(from: params)
        let outcome = configProvider.selectUsageLimitsCta(modelId: action?.modelId)
        notifyConfigUpdated()
        if outcome == .requiresSubscriptionUpsell {
            await subscriptionDialogPresenter?.showSubscriptionUpsellDialog(source: .usageLimit)
        }
        return nil
    }

    @MainActor
    private func launcherPromoShown(params: Any, original: WKScriptMessage) async throws -> Encodable? {
        configProvider.launcherPromoShown()
        return nil
    }

    @MainActor
    private func selectLauncherPromoCta(params: Any, original: WKScriptMessage) async throws -> Encodable? {
        configProvider.selectLauncherPromoCta()
        return nil
    }

    @MainActor
    private func dismissLauncherPromo(params: Any, original: WKScriptMessage) async throws -> Encodable? {
        configProvider.dismissLauncherPromo()
        return nil
    }

    @MainActor
    private func getOpenTabs(params: Any, original: WKScriptMessage) async throws -> Encodable? {
        return NewTabPageDataModel.OmnibarGetOpenTabsResponse(tabs: await tabsProvider.openTabs(requestingWebView: original.webView))
    }

    @MainActor
    private func getTabContent(params: Any, original: WKScriptMessage) async throws -> Encodable? {
        guard let request: NewTabPageDataModel.OmnibarGetTabContentRequest = DecodableHelper.decode(from: params) else {
            return NewTabPageDataModel.OmnibarGetTabContentResponse(pageContext: nil)
        }
        return await tabsProvider.tabContent(tabId: request.tabId, requestingWebView: original.webView)
    }

    @MainActor
    private func inspectPdf(params: Any, original: WKScriptMessage) async throws -> Encodable? {
        guard let request: NewTabPageDataModel.OmnibarInspectPdfRequest = DecodableHelper.decode(from: params),
              let data = Data(base64Encoded: request.data) else {
            return NewTabPageDataModel.OmnibarInspectPdfResponse.unreadable
        }
        switch AIChatPDFInspector.inspect(data: data, mimeType: "application/pdf") {
        case .readable(let pageCount): return NewTabPageDataModel.OmnibarInspectPdfResponse.readable(pageCount: pageCount)
        case .encrypted: return NewTabPageDataModel.OmnibarInspectPdfResponse.encrypted
        case .unreadable, .notPDF: return NewTabPageDataModel.OmnibarInspectPdfResponse.unreadable
        }
    }

    @MainActor
    private func attachmentErrorShown(params: Any, original: WKScriptMessage) async throws -> Encodable? {
        guard let action: NewTabPageDataModel.OmnibarAttachmentErrorShown = DecodableHelper.decode(from: params) else {
            return nil
        }
        actionHandler.attachmentErrorShown(error: action.error, reason: action.reason)
        return nil
    }

    @MainActor
    private func captureScreenshot(params: Any, original: WKScriptMessage) async throws -> Encodable? {
        guard let screenshotProvider,
              let request: NewTabPageDataModel.OmnibarCaptureScreenshotRequest = DecodableHelper.decode(from: params) else {
            return NewTabPageDataModel.OmnibarCaptureScreenshotResponse.cancelled
        }
        return await screenshotProvider.captureScreenshot(mode: request.mode, requestingWebView: original.webView)
    }

    /// `nil` if the feature is off, no value was sent, the model is gated, or the value isn't
    /// supported by that model — catches stale web state from between a selection and a submission.
    @MainActor
    private func reasoningEffortForSubmission(action: NewTabPageDataModel.SubmitChatAction) -> String? {
        guard configProvider.isReasoningEffortEnabled else { return nil }
        guard let incoming = action.reasoningEffort else { return nil }
        let modelId = action.modelId ?? configProvider.selectedModelId
        let item = matchedItem(forModelId: modelId)
        guard item?.isAvailable != false else { return nil }
        let available = item?.reasoningEfforts.filter(\.isAvailable).map(\.id) ?? []
        return available.contains(incoming) ? incoming : nil
    }

    private func getAiChats(params: Any, original: WKScriptMessage) async throws -> Encodable? {
        guard let request: NewTabPageDataModel.OmnibarGetAiChatsRequest = DecodableHelper.decode(from: params) else {
            return nil
        }
        return await aiChatsProvider.aiChats(query: request.query)
    }

    private func openAiChat(params: Any, original: WKScriptMessage) async throws -> Encodable? {
        guard let action: NewTabPageDataModel.OpenAiChatAction = DecodableHelper.decode(from: params) else {
            return nil
        }
        await actionHandler.openAiChat(action.chatId, isPinned: action.isPinned ?? false, trigger: action.trigger ?? .mouse, target: action.target)
        return nil
    }

    private func viewAllAIChats(params: Any, original: WKScriptMessage) async throws -> Encodable? {
        guard let action: NewTabPageDataModel.ViewAllAiChatsAction = DecodableHelper.decode(from: params) else {
            return nil
        }
        await actionHandler.viewAllAiChats(target: action.target)
        return nil
    }

    @MainActor
    private func showSubscriptionUpsell(params: Any, original: WKScriptMessage) async throws -> Encodable? {
        let action: NewTabPageDataModel.ShowSubscriptionUpsellAction? = DecodableHelper.decode(from: params)
        await subscriptionDialogPresenter?.showSubscriptionUpsellDialog(source: action?.source ?? .model)
        return nil
    }

    @MainActor
    private func showSubscriptionUpgrade(params: Any, original: WKScriptMessage) async throws -> Encodable? {
        let action: NewTabPageDataModel.ShowSubscriptionUpgradeAction? = DecodableHelper.decode(from: params)
        subscriptionDialogPresenter?.showSubscriptionUpgradeDialog(source: action?.source ?? .model)
        return nil
    }

    @MainActor
    private func confirmDeleteAiChat(params: Any, original: WKScriptMessage) async throws -> Encodable? {
        guard configProvider.isAIChatDeletionEnabled,
              let action: NewTabPageDataModel.ConfirmDeleteAiChatAction = DecodableHelper.decode(from: params) else {
            return NewTabPageDataModel.ConfirmDeleteAiChatResponse(action: .none)
        }
        let confirmed = await actionHandler.confirmDeleteAiChat(chatId: action.chatId, title: action.title, sourceWindow: original.webView?.window)
        return NewTabPageDataModel.ConfirmDeleteAiChatResponse(action: confirmed ? .delete : .none)
    }

    @MainActor
    private func removeSuggestion(params: Any, original: WKScriptMessage) async throws -> Encodable? {
        guard configProvider.isSearchSuggestionDeletionEnabled,
              let action: NewTabPageDataModel.RemoveSuggestionAction = DecodableHelper.decode(from: params) else {
            return nil
        }
        actionHandler.removeSuggestion(action.url)
        return nil
    }

    @MainActor
    private func openCustomizeResponses(params: Any, original: WKScriptMessage) async throws -> Encodable? {
        actionHandler.openCustomizeResponses()
        return nil
    }

    @MainActor
    private func openPrivacyTerms(params: Any, original: WKScriptMessage) async throws -> Encodable? {
        actionHandler.openPrivacyTerms()
        return nil
    }

    @MainActor
    private func setCustomizeResponsesActive(params: Any, original: WKScriptMessage) async throws -> Encodable? {
        guard let action: NewTabPageDataModel.SetCustomizeResponsesActiveAction = DecodableHelper.decode(from: params) else {
            return nil
        }
        actionHandler.setCustomizeResponsesActive(action.active)
        return nil
    }

}
