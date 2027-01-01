//
//  AIChatUserScriptMessages.swift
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

// swiftlint:disable inclusive_language
public enum AIChatUserScriptMessages: String, CaseIterable {
    case openAIChatSettings
    case getAIChatNativeConfigValues
    case closeAIChat
    case getAIChatNativePrompt
    case openAIChat
    case getAIChatNativeHandoffData
    case submitAIChatNativePrompt
    case responseState
    case showChatInput
    case hideChatInput
    case reportMetric
    case recordChat
    case restoreChat
    case removeChat
    case openSummarizationSourceLink
    case openTranslationSourceLink
    case openAIChatLink
    case responseReceived

    /// FE→native, once per prompt composition, before the file-upload disclosure would show.
    /// Native spends a display if any remain and answers whether to show it.
    case attachmentPrivacyShouldDisplay

    /// FE→native: capture a screenshot for the prompt. Replies once the user finishes, so it has no timeout.
    case captureScreenshot

    case getAIChatPageContext
    case submitAIChatPageContext
    /// Pushed (native→FE) to append one user text selection to the duck.ai selection-context list.
    /// Independent of the single page-context slot; the FE owns the resulting list of selections.
    case submitAIChatSelectionContext
    /// Pulled (FE→native) on chat init to fetch selections attached before the FE was ready to
    /// receive pushes — mirrors `getAIChatPageContext`. Returns the current selection list.
    case getAIChatSelectionContext
    case togglePageContextTelemetry
    case getAIChatOpenTabs
    case getAIChatTabContent
    case openKeyboard
    case storeMigrationData
    case getMigrationDataByIndex
    case getMigrationInfo
    case clearMigrationData

    /// Requested by the duckduckgo.com homepage for the chats it lists under its chat box.
    case getAIChats

    case askAboutPage

    case voiceSessionStarted
    case voiceSessionEnded

    /// Posted by the FE when the voice-mode background is shown / removed. Unlike
    /// `voiceSessionStarted`/`Ended` (mic lifecycle), these bracket the visible surface so native
    /// chrome can sync to it. `voiceModeOpened` includes `{ backgroundColor: "#RRGGBB" }`.
    case voiceModeOpened
    case voiceModeClosed

    /// Posted by the FE with `{ isAvailable, reason?, message? }` once native says `supportsVoiceInChat`:
    /// on chat load or switch, on any change, and when the page becomes visible again.
    case voiceInChatAvailability

    /// Pushed (native→FE) with `{ inCurrentChat: true }` to continue the open chat by voice.
    case startVoiceSession

    /// Posted by the FE when the user creates a new chat — e.g. taps "Start new chat" in the
    /// duck.ai sidebar, or any other FE entry point. Native uses this as the single source of
    /// truth to reset host UI state (unified input, attachments) for the new chat.
    case newChatStarted
    /// Posted by the FE when `getUserMedia` rejects while attempting to start a Duck.ai
    /// voice session. Native uses this to decide whether to surface a system-permission
    /// remediation prompt (e.g. when the OS has denied microphone access to the app).
    case voiceChatStartFailed

    /// Posted by the FE when `getUserMedia` rejects while attempting to start Duck.ai
    /// dictation. Mirrors `voiceChatStartFailed` but drives dictation-specific remediation
    /// copy on the system-permission prompt.
    case dictationStartFailed

    /// Posted by the FE when a new chat is created in image-generation mode (e.g. the user
    /// tapped the sidebar's "New Image" entry). Native uses this to mirror the FE's active
    /// tool state in the Unified Input toolbar.
    case newImageGenerationChatStarted

    /// Posted by the FE when the user taps "Switch Model" on the subscription recovery card
    /// shown for an unsupported model. Native surfaces its model picker for the active chat
    /// (expands the input, reveals the model chip).
    case showModelPicker

    case showReasoningPicker

    case openFilePicker

    /// Posted by the FE while the subscription recovery card is showing for the active chat.
    case disableChatInput

    /// Posted by the FE when the subscription recovery card is dismissed for the active chat.
    case enableChatInput

    /// Posted by the FE to request focus on the native address bar (UTI).
    /// Native honors this only when the Unified Toggle Input feature is enabled.
    case focusChatInput

    case editPrompt
    case cancelEdit

    // Sync
    case getSyncStatus
    case getScopedSyncAuthToken
    case encryptWithSyncMasterKey
    case decryptWithSyncMasterKey
    case sendToSyncSettings
    case sendToSetupSync
    case setAIChatHistoryEnabled
    case submitSyncStatusChanged

    /// Pushed to the duck.ai page to open the Duck.ai Settings modal.
    case submitOpenSettingsAction

    /// Pushed to the duck.ai page when the user opts to spend their weekly allowance after the
    /// daily one is gone. Web owns what that means; native only reports the choice.
    case submitStartUsingWeeklyLimitAction

    /// Posted by the Customize Responses card placement when the user dismisses it.
    case customizeResponsesModalClosed

    /// Posted (FE→native) with `{ visible: Bool }` once the page's promo pool settles and again on every change:
    /// whether a promo card or the bonus offer modal is on screen. Never sent twice with the same value.
    case aiChatPromoVisibility

    // MARK: - Open chat

    /// Pushed (native→FE) with `{ chatId }` to open that chat in place, as a click in the page's own chat list does.
    case submitOpenChatAction

    /// Posted (FE→native) exactly once per `submitOpenChatAction` with `{ chatId, status }`: `opened`, `notFound` or `failed`.
    case openChatActionHandled

    // MARK: - Browser tools

    /// Pushed (native→FE) when the chat's owner tab navigates, so the FE can refresh its view of the page.
    case aiChatTabChanged

    // MARK: - Client tools

    /// FE→native: runs one advertised `clientTools` capability. The reply carries the tool result.
    case executeClientTool

    /// Pushed (native→FE) when feature flags change the advertised client-tool capabilities.
    case clientToolsChanged

    // MARK: - Skills

    /// Requested (FE→native) for the metadata of every skill Duck.ai may show. Native replies with `AIChatSkillsListResponse`.
    case skillsList = "skills/list"

    /// Requested (FE→native) for the user's own skills the model may load. Native replies with `AIChatUserSkillsListResponse`.
    case userSkillsList = "userSkills/list"

    /// Pushed (native→FE) when the skills change. Duck.ai requests both lists again.
    case skillsListChanged = "notifications/skills/list_changed"

    // MARK: - Scheduled tasks

    /// Requested (FE→native) for the user's scheduled jobs. Native replies with `{ tasks: [ScheduledTask] }`.
    case scheduledTasksList = "scheduledTasks/list"

    /// Requested (FE→native) with `{ taskId, action }`, action one of pause, resume, runNow, delete. Native replies with `{ tasks }`.
    case scheduledTasksUpdate = "scheduledTasks/update"

    /// Requested (FE→native) with `{ title, prompt, intervalMinutes }`. Native creates an active prompt job and replies with `{ tasks }`.
    case scheduledTasksCreate = "scheduledTasks/create"

    /// Requested (FE→native) with `{ taskId, chatId }` once the page ran a prompt job in a chat. Native replies with `{ tasks }`.
    case scheduledTasksRecordRun = "scheduledTasks/recordRun"

    /// Pushed (native→FE) with `{ tasks }` when a job is added, changed or run.
    case scheduledTasksChanged = "scheduledTasksChanged"

    // MARK: - Bonus offer

    /// Requested (FE→native) when Duck.ai loads. Native replies with the stored bonus record (if any stored) and the install facts.
    case getAIChatBonusRecord

    /// Requested (FE→native) when the user taps Claim. Native mints a Bonus ID for `campaignName`, stores it and replies with the record.
    case getAIChatNewBonusRecord

    /// Posted (FE→native) with the result of a `/redeem` call. Native applies it only if its Bonus ID matches the stored one, and ignores it otherwise.
    case aiChatBonusRedeemOutcome

    /// Posted (FE→native) when the activation modal is closed without claiming.
    case aiChatBonusDismiss

    /// Posted (FE→native) when the boost expired, was opted out of or was replaced by a subscription.
    case aiChatBonusEnd

    /// Pushed (native→FE) to every Duck.ai tab after the bonus record changes.
    case submitAIChatBonusRecord

    // MARK: - Local models

    /// Requested (FE→native) to run a task such as `summarize` on the local model. Native replies with the
    /// model right away and streams the text with `submitAIChatLocalRunChunk`.
    case startAIChatLocalRun

    /// Pushed (native→FE) with the next part of a local run. The last chunk has `done`, `status` and `metrics`.
    case submitAIChatLocalRunChunk

    /// Posted (FE→native) to stop a local run.
    case cancelAIChatLocalRun

    /// Requested (FE→native) when the user asks for a summary before turning on the local model.
    /// Native asks the user and replies with their answer.
    case requestAIChatLocalModelAccess

    /// Pushed (native→FE) to every Duck.ai page when the local model's state changes.
    case submitAIChatLocalModelState
}
// swiftlint:enable inclusive_language
