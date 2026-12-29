//
//  AIChatPixel.swift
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
import Foundation
import PixelKit

/// This enum keeps pixels related to AI Chat (duck.ai)
/// > Related links:
/// [Original Pixel Triage](https://app.asana.com/0/69071770703008/1208619053222285/f)
/// [Omnibar and Settings Pixel Triage](https://app.asana.com/0/1204167627774280/1209885580000745)
/// [Sidebar Pixel Triage](https://app.asana.com/1/137249556945/project/1209671977594486/task/1210676151750614)
/// [Summarization Pixel Triage](https://app.asana.com/1/137249556945/project/69071770703008/task/1210636012460969?focus=true)

enum AIChatPixel: PixelKit.Event {

    /// Event Trigger: AI Chat is opened via the ... Menu -> New Duck.ai Chat
    case aichatApplicationMenuAppClicked

    /// Event Trigger: Can't find privacy config settings for AI Chat
    /// Anomaly Investigation:
    /// - Check if this is not a widespread issue. Sometimes users can change config data manually on macOS which could cause this
    case aichatNoRemoteSettingsFound(AIChatRemoteSettings.SettingsValue)

    /// Event Trigger: Global toggle for all AI Chat features is turned on
    case aiChatSettingsGlobalToggleTurnedOn

    /// Event Trigger: Global toggle for all AI Chat features is turned off
    case aiChatSettingsGlobalToggleTurnedOff

    /// Event Trigger: New Tab Page shortcut for AI Chat is turned on
    case aiChatSettingsNewTabPageShortcutTurnedOn

    /// Event Trigger: New Tab Page shortcut for AI Chat is turned off
    case aiChatSettingsNewTabPageShortcutTurnedOff

    /// Event Trigger: Address bar shortcut for AI Chat is turned on
    case aiChatSettingsAddressBarShortcutTurnedOn

    /// Event Trigger: Address bar shortcut for AI Chat is turned off
    case aiChatSettingsAddressBarShortcutTurnedOff

    /// Event Trigger: Address bar typing shortcut for AI Chat is turned on
    case aiChatSettingsAddressBarTypingShortcutTurnedOn

    /// Event Trigger: Address bar typing shortcut for AI Chat is turned off
    case aiChatSettingsAddressBarTypingShortcutTurnedOff

    /// Event Trigger: Application menu shortcut for AI Chat is turned off
    case aiChatSettingsApplicationMenuShortcutTurnedOff

    /// Event Trigger: Application menu shortcut for AI Chat is turned on
    case aiChatSettingsApplicationMenuShortcutTurnedOn

    /// Event Trigger: Duck.ai settings panel is displayed
    ///
    /// - Note:
    /// This pixel is used in place of `SettingsPixel.settingsPaneOpened(.aiChat)`.
    /// Before removing it, verify that it's not needed for measuring settings interaction.
    case aiChatSettingsDisplayed

    /// Event Trigger: Data Clearing setting to auto-clear Duck.ai chat history is toggled.
    case aiChatAutoClearHistorySettingToggled(enabled: Bool)

    /// Event Trigger: User clicks in the Omnibar duck.ai button
    case aiChatAddressBarButtonClicked(action: AIChatAddressBarAction)

    // MARK: - Direct navigation

    /// Event Trigger: A tab reaches Duck.ai by navigating to it directly rather than from a Duck.ai surface.
    case aiChatDuckAIDirectNavigation(via: AIChatDirectNavigationVia, duckAIEnabled: Bool, toggleEnabled: Bool)

    // MARK: - Sidebar

    /// Event Trigger: A surface opens Duck.ai in a tab, a window or the sidebar.
    /// `source` names the surface; `target` is where Duck.ai opened.
    case aiChatEntryPoint(source: AIChatConversationSource, target: AIChatEntryPointTarget)

    /// Event Trigger: User opens a tab sidebar
    case aiChatSidebarOpened(source: AIChatSidebarOpenSource, shouldAutomaticallySendPageContext: Bool?, minutesSinceSidebarHidden: Int?)

    /// Event Trigger: User closes a tab sidebar
    case aiChatSidebarClosed(source: AIChatSidebarCloseSource)

    /// Event Trigger: User expands the sidebar to a full-size tab
    case aiChatSidebarExpanded

    /// Event Trigger: User changes sidebar setting in AI Features settings
    /// This is a unique pixel (sent once per app installation)
    case aiChatSidebarSettingChanged

    /// Event Trigger: User finishes dragging the sidebar resize grip (after 500 ms debounce)
    case aiChatSidebarResized(width: Int)

    /// Event Trigger: User detaches the sidebar into a floating window.
    case aiChatSidebarDetached

    /// Event Trigger: User re-docks a floating window using the attach button.
    case aiChatSidebarAttached

    /// Event Trigger: User closes a floating window via its close button.
    case aiChatSidebarFloatingClosed

    /// Event Trigger: User clicks the floating title to activate associated tab.
    case aiChatSidebarFloatingTabActivated

    /// Event Trigger: User clicks the Duck.ai button in the tab bar to open a new chat tab.
    case aiChatTabbarButtonClicked

    /// Event Trigger: User picks "New Chat" from the tab-bar Duck.ai menu button.
    case aiChatNewChatTitleBarMenu

    /// Event Trigger: User picks "Chats" from the tab-bar Duck.ai menu button.
    case aiChatChatsTitleBarMenu

    /// Event Trigger: User clicks the tab-bar Duck.ai menu button and its menu opens.
    /// `sidebarEntry` is the sidebar item the menu offers.
    case aiChatTitleBarMenuShown(sidebarEntry: AIChatMenuButtonSidebarEntry)

    /// Event Trigger: The tab-bar Duck.ai menu closes, once per open, with what the user picked (`none` if nothing),
    /// the page type and the tab's chat state when the menu opened.
    case aiChatTitleBarMenuOutcome(choice: AIChatMenuButtonChoice, context: AIChatMenuButtonContext)

    /// Event Trigger: User middle-clicks or ⌘-clicks the tab-bar Duck.ai menu button, which opens a new chat
    /// tab without showing the menu.
    case aiChatTitleBarMiddleClickNewChat

    // MARK: - Summarization

    /// Event Trigger: User triggers summarize action (either via keyboard shortcut or a context menu action)
    case aiChatSummarizeText(source: AIChatSelectionActionSource)

    /// Event Trigger: User clicks the website link on a summarize prompt in Duck.ai tab or sidebar
    case aiChatSummarizeSourceLinkClicked

    /// Event Trigger: User triggers translate action (keyboard shortcut or context menu on a selection, or a page translation offer)
    case aiChatTranslateText(source: AIChatTranslateTextSource)

    /// Event Trigger: User clicks the website link on a translation prompt in Duck.ai tab or sidebar
    case aiChatTranslationSourceLinkClicked

    /// Event Trigger: User clicks the website link on a page context prompt in Duck.ai tab or sidebar
    case aiChatPageContextSourceLinkClicked

    /// Event Trigger: User adds page context to the prompt using a button in the input field
    case aiChatPageContextAdded(automaticEnabled: Bool)

    /// Event Trigger: User removes page context from the prompt using a button in the input field
    case aiChatPageContextRemoved(automaticEnabled: Bool)

    /// Event Trigger: User attaches selected text as page context (either via keyboard shortcut or a context menu action)
    case aiChatAttachSelection(source: AIChatSelectionActionSource)

    // MARK: - Page Context Extraction

    /// Event Trigger: Page-context extraction produced usable content.
    case aiChatPageContextExtractionSuccess(contextType: String)

    /// Event Trigger: Page-context extraction was attempted but produced no usable content.
    case aiChatPageContextExtractionFailed(reason: String, trigger: String, latency: String?, contextType: String)

    /// Event Trigger: Page-context extraction was skipped because the page is not attachable (blocklisted media type or special page).
    case aiChatPageContextExtractionPrevented(category: String, trigger: String)

    /// Event Trigger: User picks "Ask about page" for a link, in its context menu or in a DuckDuckGo search result's menu,
    /// to ask Duck.ai about the linked page.
    case aiChatLinkAskAboutPage(linkType: AIChatLinkAskAboutPageType, source: AIChatLinkAskAboutPageSource)

    // MARK: - Deleting chat history

    /// Event Trigger: User requests to delete Duck.ai chat history from the fire button or history delete dialog
    case aiChatDeleteHistoryRequested

    /// Event Trigger: Duck.ai chat history is deleted successfully
    case aiChatDeleteHistorySuccessful

    /// Event Trigger: Duck.ai chat history fails to be deleted
    case aiChatDeleteHistoryFailed

    // MARK: - Address bar toggle pixels

    /// Event Trigger: User activates the address bar while Duck.ai is enabled and the Search & Duck.ai toggle setting is on.
    /// Reports the setting, not the toggle's current mode.
    case aiChatAddressBarActivatedToggleOn

    /// Event Trigger: User activates the address bar while Duck.ai is enabled and the Search & Duck.ai toggle setting is off
    case aiChatAddressBarActivatedToggleOff

    /// Event Trigger: User changes toggle to duck.ai
    case aiChatAddressBarToggleChangedAIChat

    /// Event Trigger: User changes toggle to search
    case aiChatAddressBarToggleChangedSearch

    /// Event Trigger: User submits prompt from duck.ai panel. `newChatModel` is set only while new chats start on the default.
    case aiChatAddressBarAIChatSubmitPrompt(newChatModel: DuckAINewChatModelPixelParameters?)

    /// Event Trigger: User submits URL from duck.ai panel
    case aiChatAddressBarAIChatSubmitURL

    /// Event Trigger: User submits a prompt from the suggestion for duck.ai by clicking with the mouse
    case aiChatSuggestionAIChatSubmittedMouse

    /// Event Trigger: User submits a prompt from the suggestion for duck.ai by pressing enter
    case aiChatSuggestionAIChatSubmittedKeyboard

    /// Event Trigger: User selects a pinned recent chat by clicking with the mouse
    case aiChatRecentChatSelectedPinnedMouse

    /// Event Trigger: User selects a pinned recent chat by pressing enter
    case aiChatRecentChatSelectedPinnedKeyboard

    /// Event Trigger: User selects a non-pinned recent chat by clicking with the mouse
    case aiChatRecentChatSelectedMouse

    /// Event Trigger: User selects a non-pinned recent chat by pressing enter
    case aiChatRecentChatSelectedKeyboard

    // MARK: - Recent chat deletion

    /// Event Trigger: User clicks the delete button on a recent chat suggestion in the address bar
    case aiChatRecentChatDeleteButtonClicked

    /// Event Trigger: User confirms deletion of a recent chat suggestion in the address bar
    case aiChatRecentChatDeleteConfirmed

    /// Event Trigger: User cancels deletion of a recent chat suggestion in the address bar
    case aiChatRecentChatDeleteCancelled

    /// Event Trigger: A single chat deletion (address bar or NTP) succeeds — native delete and JS clear both OK.
    case aiChatSingleDeleteSuccessful

    /// Event Trigger: A single chat deletion (address bar or NTP) fails — native delete or JS clear errored.
    case aiChatSingleDeleteFailed

    case aiChatSyncScopedSyncTokenError(reason: String)
    case aiChatSyncEncryptionError(reason: String)
    case aiChatSyncDecryptionError(reason: String)
    case aiChatSyncHistoryEnabledError(reason: String)

    case aiChatTermsAcceptedDuplicateSyncOff
    case aiChatTermsAcceptedDuplicateSyncOn
    case aiChatReportMetricDecodeError(NSError?, failureReason: AIChatUserScriptErrorFailureReason)

    // MARK: - Image Attachments

    /// Event Trigger: An image chip is added to the duck.ai omnibar: picked, dropped, or captured with Add Screenshot
    case aiChatAddressBarImageAttached(source: AIChatImageAttachmentSource)

    /// Event Trigger: User removes an attached image in the duck.ai omnibar with its ×
    case aiChatAddressBarImageRemoved(source: AIChatImageAttachmentSource)

    // MARK: - Screenshot Attachments

    /// Event Trigger: A screenshot from the attach menu's Add Screenshot is added to the duck.ai omnibar
    case aiChatAddressBarScreenshotTaken(kind: AIChatScreenshotKind)

    /// Event Trigger: User removes a screenshot chip from the duck.ai omnibar with its ×
    case aiChatAddressBarScreenshotRemoved

    /// Event Trigger: An Add Screenshot capture in the duck.ai omnibar failed. Never on cancel or a missing Screen Recording permission
    case aiChatAddressBarScreenshotFailed(reason: AIChatScreenshotFailureReason)

    /// Event Trigger: User submits a prompt that includes one or more image attachments
    case aiChatAddressBarSubmitWithImage(imageCount: Int)

    /// Event Trigger: User submits a prompt that includes one or more page-content tab
    /// attachments via the omnibar's Attach Page Content menu.
    case aiChatAddressBarSubmitWithTabs(tabCount: Int)

    /// Event Trigger: User attaches a file (PDF etc.) via the file picker in the duck.ai omnibar.
    case aiChatAddressBarFileAttached

    /// Event Trigger: User removes an attached file (PDF etc.) in the duck.ai omnibar by clicking
    /// the × on the carousel card.
    case aiChatAddressBarFileRemoved

    /// Event Trigger: A file the user picked for the duck.ai omnibar failed validation and was
    /// rejected (too large, too many pages, unsupported type, encrypted, or unreadable). `reason`
    /// mirrors the iOS `m_aichat_unified_input_file_validation_failed` reason values.
    case aiChatAddressBarFileValidationFailed(reason: String)

    /// Event Trigger: User submits a prompt that includes one or more file attachments.
    case aiChatAddressBarSubmitWithFiles(fileCount: Int)

    /// Event Trigger: A long text paste is attached as a pasted-text chip in the duck.ai omnibar.
    case aiChatAddressBarPastedTextAttached

    /// Event Trigger: User removes a pasted-text chip in the duck.ai omnibar with its ×. Not fired when submitting clears it.
    case aiChatAddressBarPastedTextRemoved

    /// Event Trigger: User saves changed text in the duck.ai omnibar's Pasted Text dialog.
    case aiChatAddressBarPastedTextEdited

    /// Event Trigger: User opens the Pasted Text dialog from a chip in the duck.ai omnibar.
    case aiChatAddressBarPastedTextDialogOpened

    /// Event Trigger: User submits a prompt from the duck.ai omnibar that includes one or more pasted-text chips.
    case aiChatAddressBarSubmitWithPastedText(pastedTextCount: Int)

    // MARK: - Tab Attachments

    /// Event Trigger: User opens the duck.ai omnibar attach menu's "Add Page Content" submenu.
    case aiChatAddressBarAttachTabsPickerShown

    /// Event Trigger: User toggles a tab ON inside the "Add Page Content" submenu, adding
    /// that tab's page content as an attachment.
    case aiChatAddressBarAttachTabChosen

    /// Event Trigger: User toggles a tab OFF inside the "Add Page Content" submenu, removing
    /// that tab's page content attachment.
    case aiChatAddressBarAttachTabRemoved

    /// Event Trigger: The page error for a tab the user attached in the address bar is visible. `tabCount` includes the failed tab.
    case aiChatAddressBarPageContextErrorShown(error: AIChatPageErrorPixelValue, reason: String?, tabCount: Int)

    /// Event Trigger: User dismisses the "Add Page Content" submenu without toggling any tab
    /// during that open session (no chosen / removed events fired between open and close).
    case aiChatAddressBarAttachPickerCanceled

    /// Event Trigger: The duck.ai omnibar's `@`-mention tab picker appears — user typed `@`
    /// and the picker transitioned from hidden to visible.
    case aiChatAddressBarMentionPickerShown

    /// Event Trigger: User picks a previously-unattached tab in the `@`-mention picker.
    case aiChatAddressBarMentionTabChosen

    /// Event Trigger: User picks an already-attached tab in the `@`-mention picker, removing
    /// that tab's page-content attachment.
    case aiChatAddressBarMentionTabRemoved

    /// Event Trigger: User dismisses the `@`-mention picker without accepting any row
    /// (Esc, click outside, caret leaves the `@`-token, etc.).
    case aiChatAddressBarMentionPickerCanceled

    // MARK: - Model Picker

    /// Event Trigger: User selects a model from the model picker menu
    case aiChatAddressBarModelSelected

    /// Event Trigger: User selects a reasoning effort from the native omnibar picker
    case aiChatAddressBarReasoningEffortSelected

    /// Event Trigger: User taps a gated model or reasoning effort in the native omnibar picker,
    /// routing them to the subscription purchase/upgrade flow.
    case aiChatAddressBarSubscriptionUpsellTriggered(currentTier: String, requiredTier: String, flowType: String, origin: String)

    /// Event Trigger: The native subscription upsell dialog was shown after a gated pick in the
    /// address bar. Pairs with `aiChatAddressBarSubscriptionUpsellTriggered` for a view-to-click rate.
    case aiChatAddressBarSubscriptionUpsellShown(origin: String)

    /// Event Trigger: The native subscription upsell dialog was shown after a gated pick in the
    /// New Tab Page omnibar.
    case aiChatNtpSubscriptionUpsellShown(origin: String)

    /// Event Trigger: The New Tab Page omnibar reported a picker impression over `telemetryEvent`.
    /// The `tryForFree`/`upgrade` variants mean the gated section carried that CTA.
    case aiChatNtpModelPickerShown(origin: String)
    case aiChatNtpModelPickerTryForFreeShown(origin: String)
    case aiChatNtpModelPickerUpgradeShown(origin: String)
    case aiChatNtpReasoningPickerShown(origin: String)
    case aiChatNtpReasoningPickerTryForFreeShown(origin: String)
    case aiChatNtpReasoningPickerUpgradeShown(origin: String)

    /// Event Trigger: The address bar's model picker opened showing at least one gated model.
    case aiChatAddressBarModelPickerShown(origin: String)

    /// Event Trigger: The address bar's reasoning picker opened showing at least one gated effort.
    case aiChatAddressBarReasoningPickerShown(origin: String)

    /// Event Trigger: User taps a gated model or reasoning effort in the address bar picker.
    case aiChatAddressBarGatedRowClick(origin: String)

    /// Event Trigger: User taps a gated model or reasoning effort in the New Tab Page picker.
    case aiChatNtpGatedRowClick(origin: String)

    // MARK: - Duck.ai Subscription Funnel (frontend-reported)

    /// Event Trigger: A Duck.ai subscription-funnel entry point is shown in the web frontend, reported over the `reportMetric` bridge. `origin` is the entry point.
    case aiChatSubscriptionFunnelImpression(origin: String)

    /// Event Trigger: The CTA on a Duck.ai subscription-funnel entry point is clicked, reported over the `reportMetric` bridge.
    case aiChatSubscriptionFunnelClick(origin: String)

    /// Event Trigger: The Duck.ai subscribe modal is shown. `origin` is the entry point it was opened from.
    case aiChatSubscriptionFunnelSubscribeModalImpression(origin: String)

    /// Event Trigger: The subscribe CTA in the Duck.ai subscribe modal is clicked.
    case aiChatSubscriptionFunnelSubscribeModalSubscribeClick(origin: String)

    /// Event Trigger: The "I have a subscription" CTA in the Duck.ai subscribe modal is clicked.
    case aiChatSubscriptionFunnelSubscribeModalActivateClick(origin: String)

    /// Event Trigger: The Duck.ai upgrade-to-Pro modal is shown. `origin` is the entry point it was opened from.
    case aiChatSubscriptionFunnelUpgradeToProModalImpression(origin: String)

    /// Event Trigger: The upgrade CTA in the Duck.ai upgrade-to-Pro modal is clicked.
    case aiChatSubscriptionFunnelUpgradeToProModalUpgradeClick(origin: String)

    /// Event Trigger: User opens a new voice Duck.ai chat from the native omnibar
    case aiChatNewVoiceChatOmnibarNative

    // MARK: - Image Generation Mode

    /// Event Trigger: User activates image generation mode via the Tools menu
    case aiChatAddressBarImageGenerationActivated

    /// Event Trigger: User dismisses the image generation chip (× button)
    case aiChatAddressBarImageGenerationDeactivated

    /// Event Trigger: User submits a prompt while image generation mode is active
    case aiChatAddressBarImageGenerationSubmitted

    /// Event Trigger: Selecting Create Image switches an unsupported model to an image-capable model.
    case aiChatAddressBarCreateImageModelSwitched(fromModelId: String, toModelId: String, fromModelPrivacyPreserving: Bool)

    /// Event Trigger: User dismisses the model-switch notice shown after selecting Create Image.
    case aiChatAddressBarCreateImageModelSwitchNoticeDismissed

    /// Event Trigger: Create Image cannot find an accessible image-capable model.
    case aiChatAddressBarCreateImageUnavailable

    /// Error monitor: a Create Image prompt is submitted while the selected model is known not to support image generation.
    case aiChatAddressBarCreateImageSubmittedWithUnsupportedModel

    // MARK: - Web Search Mode

    /// Event Trigger: User activates web search mode via the Tools menu
    case aiChatAddressBarWebSearchActivated

    /// Event Trigger: User dismisses the web search chip (× button)
    case aiChatAddressBarWebSearchDeactivated

    /// Event Trigger: User submits a prompt while web search mode is active
    case aiChatAddressBarWebSearchSubmitted

    /// Event Trigger: User submits a prompt with images from the New Tab Page omnibar
    case aiChatNtpSubmitWithImage(imageCount: Int)

    /// Event Trigger: The New Tab Page omnibar added a screenshot from Add Screenshot as an image chip (reported by the page)
    case aiChatNtpScreenshotTaken(kind: AIChatScreenshotKind)

    /// Event Trigger: User removes a screenshot chip in the New Tab Page omnibar (reported by the page)
    case aiChatNtpScreenshotRemoved

    /// Event Trigger: An Add Screenshot capture for the New Tab Page omnibar failed, natively or when the page couldn't process the image. Never on cancel or a missing Screen Recording permission
    case aiChatNtpScreenshotFailed(reason: AIChatScreenshotFailureReason)

    /// Event Trigger: Duck.ai's `captureScreenshot` request returned a screenshot
    case aiChatDuckAiScreenshotTaken(kind: AIChatScreenshotKind, source: AIChatScreenshotRequestSource)

    /// Event Trigger: Duck.ai's `captureScreenshot` request failed. Never on cancel or a missing Screen Recording permission
    case aiChatDuckAiScreenshotFailed(reason: AIChatScreenshotFailureReason, source: AIChatScreenshotRequestSource)

    /// Event Trigger: An image chip is added to the New Tab Page omnibar (reported by the page)
    case aiChatNtpImageAttached(source: AIChatImageAttachmentSource)

    // MARK: - Screenshot Permission Funnel

    /// Event Trigger: First Add Screenshot attempt without Screen Recording, on any surface. Once per install
    case aiChatScreenshotPermissionNeeded

    /// Event Trigger: First Continue or Open System Settings click in the Screen Recording alert. Once per install
    case aiChatScreenshotPermissionAlertAccepted

    /// Event Trigger: First app activation that finds Screen Recording on, on an install that once had no Screen Recording. Once per install
    case aiChatScreenshotPermissionGranted

    /// Event Trigger: First successful capture on an install that once had no Screen Recording. Once per install
    case aiChatScreenshotPermissionConverted

    /// Event Trigger: User removes an image chip in the New Tab Page omnibar (reported by the page)
    case aiChatNtpImageRemoved(source: AIChatImageAttachmentSource)

    /// Event Trigger: A long text paste is attached as a pasted-text chip in the New Tab Page omnibar (reported by the page)
    case aiChatNtpPastedTextAttached

    /// Event Trigger: User removes a pasted-text chip in the New Tab Page omnibar (reported by the page). Not fired when submitting clears it
    case aiChatNtpPastedTextRemoved

    /// Event Trigger: User saves changed text in the New Tab Page omnibar's Pasted Text dialog (reported by the page)
    case aiChatNtpPastedTextEdited

    /// Event Trigger: User opens the Pasted Text dialog from a chip in the New Tab Page omnibar (reported by the page)
    case aiChatNtpPastedTextDialogOpened

    /// Event Trigger: An attachment error becomes visible in the New Tab Page omnibar drawer (reported by the page; values outside the allowlists are sent as `other`)
    case aiChatNtpAttachmentErrorShown(error: String, reason: String)

    /// Event Trigger: User selects a model from the New Tab Page model picker
    case aiChatNtpModelSelected

    /// Event Trigger: User selects a reasoning effort from the New Tab Page omnibar picker
    case aiChatNtpReasoningEffortSelected

    /// Event Trigger: User taps a gated model or reasoning effort in the New Tab Page omnibar,
    /// routing them to the subscription purchase/upgrade flow.
    case aiChatNtpSubscriptionUpsellTriggered(flowType: String, source: String, origin: String)

    /// Event Trigger: User taps "View all chats" from the New Tab Page omnibar
    case aiChatNtpViewAllChatsClicked

    /// Event Trigger: User opens a new voice Duck.ai chat from the New Tab Page omnibar
    case aiChatNewVoiceChatOmnibarNtp

    // MARK: - NTP Image Generation Mode

    /// Event Trigger: User submits a prompt while image generation mode is active on the New Tab Page
    case aiChatNtpImageGenerationSubmitted

    // MARK: - NTP Web Search Mode

    /// Event Trigger: User submits a prompt while web search mode is active on the New Tab Page
    case aiChatNtpWebSearchSubmitted

    // MARK: - NTP Suggested Prompts

    /// Event Trigger: User sends a prompt by picking a suggested-prompt chip on the New Tab Page.
    /// `promptId` is the FE's fixed catalog key.
    case aiChatNtpSuggestedPromptSubmitted(promptId: String)

    // MARK: - Customize Responses

    /// Event Trigger: User opens Customize Responses from the native address bar Tools menu
    case aiChatAddressBarCustomizeResponsesOpened

    /// Event Trigger: User opens Customize Responses from the New Tab Page omnibar Tools menu
    case aiChatNtpCustomizeResponsesOpened

    /// Event Trigger: User taps "View all chats" from the native address bar omnibar
    case aiChatViewAllChatsClicked

    /// Event Trigger: Models API fetch fails (endpoint unreachable or returns error)
    case aiChatModelsFetchFailed

    // MARK: - Prompt Metrics

    /// Event Trigger: User submits their first prompt in a new Duck.ai conversation.
    case aiChatMetricStartNewConversation(source: AIChatConversationSource,
                                          hasPageContext: Bool,
                                          surface: AIChatPromptSurface,
                                          firstPromptNewInstall: Bool)

    /// Event Trigger: User submits a prompt in an ongoing Duck.ai conversation.
    /// `source` is how that conversation was opened; `surface` is where this prompt was submitted.
    case aiChatMetricSentPromptOngoingChat(source: AIChatConversationSource,
                                           hasPageContext: Bool,
                                           surface: AIChatPromptSurface,
                                           firstPromptNewInstall: Bool)

    /// Event Trigger: User taps a sidebar page-suggestion chip (a tailored prompt or "Ask about this page").
    /// `suggestionId` is a known catalog key or bundled skill name, else `custom` (see `suggestionPixelID`);
    /// `pageType` is the FE's coarse page classification.
    case aiChatSuggestionSelected(suggestionId: String, pageType: String)

    /// Event Trigger: The Duck.ai sidebar presents page-suggestion chips to the user.
    /// `isSmart` indicates whether the suggestions were smart (page-tailored); `pageType` is the FE's coarse page classification.
    case aiChatSuggestionsViewed(isSmart: Bool, pageType: String)

    // MARK: - Onboarding

    /// Event Trigger: User enables the Duck.ai toggle during onboarding
    case aiChatOnboardingTogglePreferenceOn

    /// Event Trigger: User disables the Duck.ai toggle during onboarding
    case aiChatOnboardingTogglePreferenceOff

    /// Event Trigger: User completes onboarding with the Duck.ai toggle enabled
    case aiChatOnboardingFinishedToggleOn

    /// Event Trigger: User completes onboarding with the Duck.ai toggle disabled
    case aiChatOnboardingFinishedToggleOff

    // MARK: - Main menu

    /// Event Trigger: User taps Open Duck.ai from the main menu
    case aiChatOpenDuckAiMainMenu

    /// Event Trigger: User opens a new Duck.ai chat from the main menu
    case aiChatNewChatMainMenu

    /// Event Trigger: User opens a new Duck.ai voice chat from the main menu
    case aiChatNewVoiceChatMainMenu

    /// Event Trigger: User opens a new Duck.ai image chat from the main menu
    case aiChatNewImageChatMainMenu

    /// Event Trigger: User selects a recent chat from the main menu
    case aiChatRecentChatSelectedMainMenu

    /// Event Trigger: User confirms Delete All Chats from the main menu
    case aiChatDeleteAllChatsMainMenu

    // MARK: - More options menu

    /// Event Trigger: User taps Open Duck.ai from the more options menu
    case aiChatOpenDuckAiMoreOptionsMenu

    /// Event Trigger: User opens a new Duck.ai chat from the more options menu
    case aiChatNewChatMoreOptionsMenu

    /// Event Trigger: User opens a new Duck.ai voice chat from the more options menu
    case aiChatNewVoiceChatMoreOptionsMenu

    /// Event Trigger: User opens a new Duck.ai image chat from the more options menu
    case aiChatNewImageChatMoreOptionsMenu

    /// Event Trigger: User selects a recent chat from the more options menu
    case aiChatRecentChatSelectedMoreOptionsMenu

    /// Event Trigger: User confirms Delete All Chats from the more options menu
    case aiChatDeleteAllChatsMoreOptionsMenu

    /// Event Trigger: User taps "View All Chats..." from the main menu
    case aiChatViewAllChatsMainMenu

    /// Event Trigger: User taps "View All Chats..." from the more options menu
    case aiChatViewAllChatsMoreOptionsMenu

    /// Event Trigger: Duck.ai tab WebKit process terminates
    case aiChatTabDidTerminate(error: Error)

    /// Event Trigger: Duck.ai tab enters a WebKit content-process crash loop (repeated terminations within the crash-loop window)
    case aiChatTabTerminationLoop(error: Error)

    // MARK: - Daily

    /// Event Trigger: Fires daily when the app becomes active, reporting whether AI Chat features are enabled or disabled
    case aiChatIsEnabled(isEnabled: Bool)

    /// Event Trigger: Fires daily when the app becomes active, reporting the Duck.ai settings.
    /// The settings' own pixels only cover users who change them; this sizes each setting's base.
    case aiChatSettingsState(duckAIEnabled: Bool,
                             addressBarToggle: Bool,
                             tabBarButton: Bool,
                             globalShortcut: Bool,
                             menuBarIcon: Bool,
                             newTabPage: AIChatNewTabPageSettingsState?)

    /// Event Trigger: The Duck.ai FE reported that `getUserMedia()` rejected while attempting
    /// to start a voice chat. `reason` distinguishes the case we acted on (`mic_os_denied`)
    /// from anything else (`other`) — useful for measuring how often the FE hook fires for
    /// unrelated WebKit failures and for sizing the OS-deny remediation funnel.
    case aiChatVoiceChatStartFailed(reason: AIChatVoiceChatStartFailedReason)

    // MARK: - AI Features telemetry

    // These deliberately omit the `m_mac_` prefix (fired with `doNotEnforcePrefix: true`) so the
    // name body + params match the other platforms exactly.
    case aiFeaturesState(duckAI: Bool, searchAssist: String, hideAIImages: Bool, noAI: Bool)
    case aiFeaturesDisabled
    case aiFeaturesSearchAssistNever
    case aiFeaturesSearchAssistOnDemand
    case aiFeaturesSearchAssistSometimes
    case aiFeaturesSearchAssistOften
    case aiFeaturesHideImagesOn
    case aiFeaturesHideImagesOff
    case serpSettingsUnrecognizedValue

    // MARK: -

    var name: String {
        switch self {
        case .aichatApplicationMenuAppClicked:
            return "aichat_application-menu-app-clicked"
        case .aichatNoRemoteSettingsFound(let settings):
            return "aichat_no_remote_settings_found-\(settings.rawValue.lowercased())"
        case .aiChatSettingsGlobalToggleTurnedOn:
            return "aichat_settings_global-toggle_on"
        case .aiChatSettingsGlobalToggleTurnedOff:
            return "aichat_settings_global-toggle_off"
        case .aiChatSettingsNewTabPageShortcutTurnedOn:
            return "aichat_settings_new-tab-page_on"
        case .aiChatSettingsNewTabPageShortcutTurnedOff:
            return "aichat_settings_new-tab-page_off"
        case .aiChatSettingsAddressBarShortcutTurnedOn:
            return "aichat_settings_addressbar_on"
        case .aiChatSettingsAddressBarShortcutTurnedOff:
            return "aichat_settings_addressbar_off"
        case .aiChatSettingsAddressBarTypingShortcutTurnedOn:
            return "aichat_settings_addressbar_typing_on"
        case .aiChatSettingsAddressBarTypingShortcutTurnedOff:
            return "aichat_settings_addressbar_typing_off"
        case .aiChatSettingsApplicationMenuShortcutTurnedOff:
            return "aichat_settings_application_menu_off"
        case .aiChatSettingsApplicationMenuShortcutTurnedOn:
            return "aichat_settings_application_menu_on"
        case .aiChatSettingsDisplayed:
            return "aichat_settings_displayed"
        case .aiChatAddressBarButtonClicked:
            return "aichat_addressbar_button_clicked"
        case .aiChatDuckAIDirectNavigation:
            return "aichat_duck_ai_direct_navigation_macos"
        case .aiChatEntryPoint:
            return "aichat_entry_point_macos"
        case .aiChatSidebarOpened:
            return "aichat_sidebar_opened"
        case .aiChatSidebarClosed:
            return "aichat_sidebar_closed"
        case .aiChatSidebarExpanded:
            return "aichat_sidebar_expanded"
        case .aiChatSidebarSettingChanged:
            return "aichat_sidebar_setting_changed_u"
        case .aiChatSidebarResized:
            return "aichat_sidebar_resized"
        case .aiChatSidebarDetached:
            return "aichat_sidebar_detached"
        case .aiChatSidebarAttached:
            return "aichat_sidebar_attached"
        case .aiChatSidebarFloatingClosed:
            return "aichat_sidebar_floating_closed"
        case .aiChatSidebarFloatingTabActivated:
            return "aichat_sidebar_floating_tab_activated"
        case .aiChatTabbarButtonClicked:
            return "aichat_tabbar_button_clicked"
        case .aiChatNewChatTitleBarMenu:
            return "aichat_new_chat_title_bar_menu"
        case .aiChatChatsTitleBarMenu:
            return "aichat_chats_title_bar_menu"
        case .aiChatTitleBarMenuShown:
            return "aichat_title_bar_menu_shown_macos"
        case .aiChatTitleBarMenuOutcome:
            return "aichat_title_bar_menu_outcome_macos"
        case .aiChatTitleBarMiddleClickNewChat:
            return "aichat_title_bar_middle_click_new_chat_macos"
        case .aiChatSummarizeText:
            return "aichat_summarize_text"
        case .aiChatSummarizeSourceLinkClicked:
            return "aichat_summarize_source_link_clicked"
        case .aiChatTranslateText:
            return "aichat_translate_text"
        case .aiChatTranslationSourceLinkClicked:
            return "aichat_translation_source_link_clicked"
        case .aiChatPageContextSourceLinkClicked:
            return "aichat_page_context_source_link_clicked"
        case .aiChatPageContextAdded:
            return "aichat_page_context_added"
        case .aiChatPageContextRemoved:
            return "aichat_page_context_removed"
        case .aiChatAttachSelection:
            return "aichat_attach_selection"
        case .aiChatPageContextExtractionSuccess:
            return "aichat_page_context_extraction_success"
        case .aiChatPageContextExtractionFailed:
            return "aichat_page_context_extraction_failed"
        case .aiChatPageContextExtractionPrevented:
            return "aichat_page_context_extraction_prevented"
        case .aiChatLinkAskAboutPage:
            return "aichat_link_ask_about_page_macos"
        case let .aiChatAutoClearHistorySettingToggled(enabled):
            if enabled {
                return "m_mac_aichat_history_autoclear_enabled"
            } else {
                return "m_mac_aichat_history_autoclear_disabled"
            }
        case .aiChatDeleteHistoryRequested:
            return "m_mac_aichat_history_delete_requested"
        case .aiChatDeleteHistorySuccessful:
            return "m_mac_aichat_history_delete_successful"
        case .aiChatDeleteHistoryFailed:
            return "m_mac_aichat_history_delete_failed"
        case .aiChatAddressBarActivatedToggleOn:
            return "aichat_addressbar_activated_toggle_on"
        case .aiChatAddressBarActivatedToggleOff:
            return "aichat_addressbar_activated_toggle_off"
        case .aiChatAddressBarToggleChangedAIChat:
            return "aichat_addressbar_toggle_changed_aichat"
        case .aiChatAddressBarToggleChangedSearch:
            return "aichat_addressbar_toggle_changed_search"
        case .aiChatAddressBarAIChatSubmitPrompt:
            return "aichat_addressbar_aichat_submit_prompt"
        case .aiChatAddressBarAIChatSubmitURL:
            return "aichat_addressbar_aichat_submit_url"
        case .aiChatSuggestionAIChatSubmittedMouse:
            return "aichat_suggestion_aichat_submitted_mouse"
        case .aiChatSuggestionAIChatSubmittedKeyboard:
            return "aichat_suggestion_aichat_submitted_keyboard"
        case .aiChatRecentChatSelectedPinnedMouse:
            return "aichat_recent_chat_selected_pinned_mouse"
        case .aiChatRecentChatSelectedPinnedKeyboard:
            return "aichat_recent_chat_selected_pinned_keyboard"
        case .aiChatRecentChatSelectedMouse:
            return "aichat_recent_chat_selected_mouse"
        case .aiChatRecentChatSelectedKeyboard:
            return "aichat_recent_chat_selected_keyboard"
        case .aiChatRecentChatDeleteButtonClicked:
            return "aichat_recent_chat_delete_button_clicked"
        case .aiChatRecentChatDeleteConfirmed:
            return "aichat_recent_chat_delete_confirmed"
        case .aiChatRecentChatDeleteCancelled:
            return "aichat_recent_chat_delete_cancelled"
        case .aiChatSingleDeleteSuccessful:
            return "aichat_single_delete_successful"
        case .aiChatSingleDeleteFailed:
            return "aichat_single_delete_failed"

        case .aiChatSyncScopedSyncTokenError:
            return "aichat_sync_internal_scoped-sync-token-error"
        case .aiChatSyncEncryptionError:
            return "aichat_sync_internal_encryption-error"
        case .aiChatSyncDecryptionError:
            return "aichat_sync_internal_decryption-error"
        case .aiChatSyncHistoryEnabledError:
            return "aichat_sync_internal_history_enabled-error"
        case .aiChatTermsAcceptedDuplicateSyncOff:
            return "aichat_terms_accepted_duplicate_sync_off"
        case .aiChatTermsAcceptedDuplicateSyncOn:
            return "aichat_terms_accepted_duplicate_sync_on"
        case .aiChatReportMetricDecodeError:
            return "aichat_report_metric_decode_error"
        case .aiChatOnboardingTogglePreferenceOn:
            return "aichat_onboarding_toggle_preference_on"
        case .aiChatOnboardingTogglePreferenceOff:
            return "aichat_onboarding_toggle_preference_off"
        case .aiChatOnboardingFinishedToggleOn:
            return "aichat_onboarding_finished_toggle_on"
        case .aiChatOnboardingFinishedToggleOff:
            return "aichat_onboarding_finished_toggle_off"
        case .aiChatAddressBarImageAttached:
            return "aichat_addressbar_image_attached"
        case .aiChatAddressBarImageRemoved:
            return "aichat_addressbar_image_removed"
        case .aiChatAddressBarScreenshotTaken:
            return "aichat_addressbar_screenshot_taken"
        case .aiChatAddressBarScreenshotRemoved:
            return "aichat_addressbar_screenshot_removed"
        case .aiChatAddressBarScreenshotFailed:
            return "aichat_addressbar_screenshot_failed"
        case .aiChatAddressBarSubmitWithImage:
            return "aichat_addressbar_submit_with_image"
        case .aiChatAddressBarSubmitWithTabs:
            return "aichat_addressbar_submit_with_tabs"
        case .aiChatAddressBarFileAttached:
            return "aichat_addressbar_file_attached"
        case .aiChatAddressBarFileRemoved:
            return "aichat_addressbar_file_removed"
        case .aiChatAddressBarFileValidationFailed:
            return "aichat_addressbar_file_validation_failed"
        case .aiChatAddressBarSubmitWithFiles:
            return "aichat_addressbar_submit_with_files"
        case .aiChatAddressBarPastedTextAttached:
            return "aichat_addressbar_pasted_text_attached"
        case .aiChatAddressBarPastedTextRemoved:
            return "aichat_addressbar_pasted_text_removed"
        case .aiChatAddressBarPastedTextEdited:
            return "aichat_addressbar_pasted_text_edited"
        case .aiChatAddressBarPastedTextDialogOpened:
            return "aichat_addressbar_pasted_text_dialog_opened"
        case .aiChatAddressBarSubmitWithPastedText:
            return "aichat_addressbar_submit_with_pasted_text"
        case .aiChatAddressBarAttachTabsPickerShown:
            return "aichat_addressbar_attach_tabs_picker_shown"
        case .aiChatAddressBarAttachTabChosen:
            return "aichat_addressbar_attach_tab_chosen"
        case .aiChatAddressBarAttachTabRemoved:
            return "aichat_addressbar_attach_tab_removed"
        case .aiChatAddressBarPageContextErrorShown:
            return "aichat_addressbar_page_context_error_shown"
        case .aiChatAddressBarAttachPickerCanceled:
            return "aichat_addressbar_attach_picker_canceled"
        case .aiChatAddressBarMentionPickerShown:
            return "aichat_addressbar_mention_picker_shown"
        case .aiChatAddressBarMentionTabChosen:
            return "aichat_addressbar_mention_tab_chosen"
        case .aiChatAddressBarMentionTabRemoved:
            return "aichat_addressbar_mention_tab_removed"
        case .aiChatAddressBarMentionPickerCanceled:
            return "aichat_addressbar_mention_picker_canceled"
        case .aiChatAddressBarModelSelected:
            return "aichat_addressbar_model_selected"
        case .aiChatAddressBarReasoningEffortSelected:
            return "aichat_addressbar_reasoning_effort_selected"
        case .aiChatAddressBarSubscriptionUpsellTriggered:
            return "aichat_addressbar_subscription_upsell_triggered"
        case .aiChatAddressBarSubscriptionUpsellShown:
            return "aichat_addressbar_subscription_upsell_shown"
        case .aiChatNtpSubscriptionUpsellShown:
            return "aichat_ntp_subscription_upsell_shown"
        case .aiChatNtpModelPickerShown:
            return "aichat_ntp_model_picker_shown"
        case .aiChatNtpModelPickerTryForFreeShown:
            return "aichat_ntp_model_picker_tryforfree_shown"
        case .aiChatNtpModelPickerUpgradeShown:
            return "aichat_ntp_model_picker_upgrade_shown"
        case .aiChatNtpReasoningPickerShown:
            return "aichat_ntp_reasoning_picker_shown"
        case .aiChatNtpReasoningPickerTryForFreeShown:
            return "aichat_ntp_reasoning_picker_tryforfree_shown"
        case .aiChatNtpReasoningPickerUpgradeShown:
            return "aichat_ntp_reasoning_picker_upgrade_shown"
        case .aiChatAddressBarModelPickerShown:
            return "aichat_addressbar_model_picker_shown"
        case .aiChatAddressBarReasoningPickerShown:
            return "aichat_addressbar_reasoning_picker_shown"
        case .aiChatAddressBarGatedRowClick:
            return "aichat_addressbar_gated_row_click"
        case .aiChatNtpGatedRowClick:
            return "aichat_ntp_gated_row_click"
        case .aiChatSubscriptionFunnelImpression:
            return "aichat_subscription-funnel_impression"
        case .aiChatSubscriptionFunnelClick:
            return "aichat_subscription-funnel_click"
        case .aiChatSubscriptionFunnelSubscribeModalImpression:
            return "aichat_subscription-funnel_subscribe-modal_impression"
        case .aiChatSubscriptionFunnelSubscribeModalSubscribeClick:
            return "aichat_subscription-funnel_subscribe-modal_subscribe_click"
        case .aiChatSubscriptionFunnelSubscribeModalActivateClick:
            return "aichat_subscription-funnel_subscribe-modal_activate_click"
        case .aiChatSubscriptionFunnelUpgradeToProModalImpression:
            return "aichat_subscription-funnel_upgrade-to-pro-modal_impression"
        case .aiChatSubscriptionFunnelUpgradeToProModalUpgradeClick:
            return "aichat_subscription-funnel_upgrade-to-pro-modal_upgrade_click"
        case .aiChatNewVoiceChatOmnibarNative:
            return "aichat_new_voice_chat_omnibar_native"
        case .aiChatAddressBarImageGenerationActivated:
            return "aichat_addressbar_image_generation_activated"
        case .aiChatAddressBarImageGenerationDeactivated:
            return "aichat_addressbar_image_generation_deactivated"
        case .aiChatAddressBarImageGenerationSubmitted:
            return "aichat_addressbar_image_generation_submitted"
        case .aiChatAddressBarCreateImageModelSwitched:
            return "aichat_addressbar_create_image_model_switched"
        case .aiChatAddressBarCreateImageModelSwitchNoticeDismissed:
            return "aichat_addressbar_create_image_model_switch_notice_dismissed"
        case .aiChatAddressBarCreateImageUnavailable:
            return "aichat_addressbar_create_image_unavailable"
        case .aiChatAddressBarCreateImageSubmittedWithUnsupportedModel:
            return "aichat_addressbar_create_image_submitted_with_unsupported_model"
        case .aiChatAddressBarWebSearchActivated:
            return "aichat_addressbar_web_search_activated"
        case .aiChatAddressBarWebSearchDeactivated:
            return "aichat_addressbar_web_search_deactivated"
        case .aiChatAddressBarWebSearchSubmitted:
            return "aichat_addressbar_web_search_submitted"
        case .aiChatNtpSubmitWithImage:
            return "aichat_ntp_submit_with_image"
        case .aiChatNtpScreenshotTaken:
            return "aichat_ntp_screenshot_taken"
        case .aiChatNtpScreenshotRemoved:
            return "aichat_ntp_screenshot_removed"
        case .aiChatNtpScreenshotFailed:
            return "aichat_ntp_screenshot_failed"
        case .aiChatDuckAiScreenshotTaken:
            return "aichat_duckai_screenshot_taken"
        case .aiChatDuckAiScreenshotFailed:
            return "aichat_duckai_screenshot_failed"
        case .aiChatNtpImageAttached:
            return "aichat_ntp_image_attached"
        case .aiChatScreenshotPermissionNeeded:
            return "aichat_screenshot_permission_needed_macos_u"
        case .aiChatScreenshotPermissionAlertAccepted:
            return "aichat_screenshot_permission_alert_accepted_macos_u"
        case .aiChatScreenshotPermissionGranted:
            return "aichat_screenshot_permission_granted_macos_u"
        case .aiChatScreenshotPermissionConverted:
            return "aichat_screenshot_permission_converted_macos_u"
        case .aiChatNtpImageRemoved:
            return "aichat_ntp_image_removed"
        case .aiChatNtpPastedTextAttached:
            return "aichat_ntp_pasted_text_attached"
        case .aiChatNtpPastedTextRemoved:
            return "aichat_ntp_pasted_text_removed"
        case .aiChatNtpPastedTextEdited:
            return "aichat_ntp_pasted_text_edited"
        case .aiChatNtpPastedTextDialogOpened:
            return "aichat_ntp_pasted_text_dialog_opened"
        case .aiChatNtpAttachmentErrorShown:
            return "aichat_ntp_attachment_error_shown"
        case .aiChatNtpModelSelected:
            return "aichat_ntp_model_selected"
        case .aiChatNtpReasoningEffortSelected:
            return "aichat_ntp_reasoning_effort_selected"
        case .aiChatNtpSubscriptionUpsellTriggered:
            return "aichat_ntp_subscription_upsell_triggered"
        case .aiChatNtpViewAllChatsClicked:
            return "aichat_ntp_view_all_chats_clicked"
        case .aiChatNewVoiceChatOmnibarNtp:
            return "aichat_new_voice_chat_omnibar_ntp"
        case .aiChatNtpImageGenerationSubmitted:
            return "aichat_ntp_image_generation_submitted"
        case .aiChatNtpWebSearchSubmitted:
            return "aichat_ntp_web_search_submitted"
        case .aiChatNtpSuggestedPromptSubmitted:
            return "aichat_ntp_suggested_prompt_submitted"
        case .aiChatAddressBarCustomizeResponsesOpened:
            return "aichat_addressbar_customize_responses_opened"
        case .aiChatNtpCustomizeResponsesOpened:
            return "aichat_ntp_customize_responses_opened"
        case .aiChatViewAllChatsClicked:
            return "aichat_view_all_chats_clicked"
        case .aiChatModelsFetchFailed:
            return "aichat_models_fetch_failed"
        case .aiChatMetricStartNewConversation:
            return "aichat_start_new_conversation"
        case .aiChatMetricSentPromptOngoingChat:
            return "aichat_sent_prompt_ongoing_chat"
        case .aiChatSuggestionSelected:
            return "aichat_suggestion_selected"
        case .aiChatSuggestionsViewed:
            return "aichat_suggestions_viewed"
        case .aiChatOpenDuckAiMainMenu:
            return "aichat_open_duck_ai_main_menu"
        case .aiChatNewChatMainMenu:
            return "aichat_new_chat_main_menu"
        case .aiChatNewVoiceChatMainMenu:
            return "aichat_new_voice_chat_main_menu"
        case .aiChatNewImageChatMainMenu:
            return "aichat_new_image_chat_main_menu"
        case .aiChatRecentChatSelectedMainMenu:
            return "aichat_recent_chat_selected_main_menu"
        case .aiChatDeleteAllChatsMainMenu:
            return "aichat_delete_all_chats_main_menu"
        case .aiChatOpenDuckAiMoreOptionsMenu:
            return "aichat_open_duck_ai_more_options_menu"
        case .aiChatNewChatMoreOptionsMenu:
            return "aichat_new_chat_more_options_menu"
        case .aiChatNewVoiceChatMoreOptionsMenu:
            return "aichat_new_voice_chat_more_options_menu"
        case .aiChatNewImageChatMoreOptionsMenu:
            return "aichat_new_image_chat_more_options_menu"
        case .aiChatRecentChatSelectedMoreOptionsMenu:
            return "aichat_recent_chat_selected_more_options_menu"
        case .aiChatDeleteAllChatsMoreOptionsMenu:
            return "aichat_delete_all_chats_more_options_menu"
        case .aiChatViewAllChatsMainMenu:
            return "aichat_view_all_chats_main_menu"
        case .aiChatViewAllChatsMoreOptionsMenu:
            return "aichat_view_all_chats_more_options_menu"
        case .aiChatTabDidTerminate:
            return "aichat_tab_did_terminate"
        case .aiChatTabTerminationLoop:
            return "aichat_tab_termination_loop"
        case .aiChatIsEnabled:
            return "aichat_is_enabled"
        case .aiChatSettingsState:
            return "aichat_settings_state_macos"
        case .aiChatVoiceChatStartFailed:
            return "aichat_voice_chat_start_failed"
        case .aiFeaturesState:
            return "ai_features_state"
        case .aiFeaturesDisabled:
            return "ai_features_disabled"
        case .aiFeaturesSearchAssistNever:
            return "ai_features_search_assist_never"
        case .aiFeaturesSearchAssistOnDemand:
            return "ai_features_search_assist_on_demand"
        case .aiFeaturesSearchAssistSometimes:
            return "ai_features_search_assist_sometimes"
        case .aiFeaturesSearchAssistOften:
            return "ai_features_search_assist_often"
        case .aiFeaturesHideImagesOn:
            return "ai_features_hide_images_on"
        case .aiFeaturesHideImagesOff:
            return "ai_features_hide_images_off"
        case .serpSettingsUnrecognizedValue:
            return "serp_settings_unrecognized_value"
        }
    }

    var parameters: [String: String]? {
        switch self {
        case .aichatApplicationMenuAppClicked,
                .aichatNoRemoteSettingsFound,
                .aiChatSettingsGlobalToggleTurnedOn,
                .aiChatSettingsGlobalToggleTurnedOff,
                .aiChatSettingsNewTabPageShortcutTurnedOn,
                .aiChatSettingsNewTabPageShortcutTurnedOff,
                .aiChatSettingsAddressBarShortcutTurnedOn,
                .aiChatSettingsAddressBarShortcutTurnedOff,
                .aiChatSettingsAddressBarTypingShortcutTurnedOn,
                .aiChatSettingsAddressBarTypingShortcutTurnedOff,
                .aiChatSettingsApplicationMenuShortcutTurnedOff,
                .aiChatSettingsApplicationMenuShortcutTurnedOn,
                .aiChatSettingsDisplayed,
                .aiChatSidebarExpanded,
                .aiChatSidebarSettingChanged,
                .aiChatSidebarDetached,
                .aiChatSidebarAttached,
                .aiChatSidebarFloatingClosed,
                .aiChatSidebarFloatingTabActivated,
                .aiChatTabbarButtonClicked,
                .aiChatNewChatTitleBarMenu,
                .aiChatChatsTitleBarMenu,
                .aiChatTitleBarMiddleClickNewChat,
                .aiChatSummarizeSourceLinkClicked,
                .aiChatTranslationSourceLinkClicked,
                .aiChatPageContextSourceLinkClicked,
                .aiChatAutoClearHistorySettingToggled,
                .aiChatDeleteHistoryRequested,
                .aiChatDeleteHistorySuccessful,
                .aiChatDeleteHistoryFailed,
                .aiChatAddressBarActivatedToggleOn,
                .aiChatAddressBarActivatedToggleOff,
                .aiChatAddressBarToggleChangedAIChat,
                .aiChatAddressBarToggleChangedSearch,
                .aiChatAddressBarAIChatSubmitURL,
                .aiChatSuggestionAIChatSubmittedMouse,
                .aiChatSuggestionAIChatSubmittedKeyboard,
                .aiChatRecentChatSelectedPinnedMouse,
                .aiChatRecentChatSelectedPinnedKeyboard,
                .aiChatRecentChatSelectedMouse,
                .aiChatRecentChatSelectedKeyboard,
                .aiChatRecentChatDeleteButtonClicked,
                .aiChatRecentChatDeleteConfirmed,
                .aiChatRecentChatDeleteCancelled,
                .aiChatSingleDeleteSuccessful,
                .aiChatSingleDeleteFailed,
                .aiChatOnboardingTogglePreferenceOn,
                .aiChatOnboardingTogglePreferenceOff,
                .aiChatOnboardingFinishedToggleOn,
                .aiChatOnboardingFinishedToggleOff,
                .aiChatAddressBarScreenshotRemoved,
                .aiChatNtpScreenshotRemoved,
                .aiChatNtpPastedTextAttached,
                .aiChatNtpPastedTextRemoved,
                .aiChatNtpPastedTextEdited,
                .aiChatNtpPastedTextDialogOpened,
                .aiChatAddressBarPastedTextAttached,
                .aiChatAddressBarPastedTextRemoved,
                .aiChatAddressBarPastedTextEdited,
                .aiChatAddressBarPastedTextDialogOpened,
                .aiChatScreenshotPermissionNeeded,
                .aiChatScreenshotPermissionAlertAccepted,
                .aiChatScreenshotPermissionGranted,
                .aiChatScreenshotPermissionConverted,
                .aiChatAddressBarFileAttached,
                .aiChatAddressBarFileRemoved,
                .aiChatAddressBarAttachTabsPickerShown,
                .aiChatAddressBarAttachTabChosen,
                .aiChatAddressBarAttachTabRemoved,
                .aiChatAddressBarAttachPickerCanceled,
                .aiChatAddressBarMentionPickerShown,
                .aiChatAddressBarMentionTabChosen,
                .aiChatAddressBarMentionTabRemoved,
                .aiChatAddressBarMentionPickerCanceled,
                .aiChatAddressBarModelSelected,
                .aiChatAddressBarReasoningEffortSelected,
                .aiChatAddressBarImageGenerationActivated,
                .aiChatAddressBarImageGenerationDeactivated,
                .aiChatAddressBarImageGenerationSubmitted,
                .aiChatAddressBarCreateImageModelSwitchNoticeDismissed,
                .aiChatAddressBarCreateImageUnavailable,
                .aiChatAddressBarCreateImageSubmittedWithUnsupportedModel,
                .aiChatAddressBarWebSearchActivated,
                .aiChatAddressBarWebSearchDeactivated,
                .aiChatAddressBarWebSearchSubmitted,
                .aiChatNtpModelSelected,
                .aiChatNtpReasoningEffortSelected,
                .aiChatNtpViewAllChatsClicked,
                .aiChatNewVoiceChatOmnibarNtp,
                .aiChatNtpImageGenerationSubmitted,
                .aiChatNtpWebSearchSubmitted,
                .aiChatViewAllChatsClicked,
                .aiChatModelsFetchFailed,
                .aiChatTermsAcceptedDuplicateSyncOff,
                .aiChatTermsAcceptedDuplicateSyncOn,
                .aiChatOpenDuckAiMainMenu,
                .aiChatNewChatMainMenu,
                .aiChatNewVoiceChatMainMenu,
                .aiChatNewVoiceChatOmnibarNative,
                .aiChatNewImageChatMainMenu,
                .aiChatRecentChatSelectedMainMenu,
                .aiChatDeleteAllChatsMainMenu,
                .aiChatOpenDuckAiMoreOptionsMenu,
                .aiChatNewChatMoreOptionsMenu,
                .aiChatNewVoiceChatMoreOptionsMenu,
                .aiChatNewImageChatMoreOptionsMenu,
                .aiChatRecentChatSelectedMoreOptionsMenu,
                .aiChatDeleteAllChatsMoreOptionsMenu,
                .aiChatViewAllChatsMainMenu,
                .aiChatViewAllChatsMoreOptionsMenu,
                .aiChatTabDidTerminate,
                .aiChatTabTerminationLoop,
                .aiFeaturesDisabled,
                .aiFeaturesSearchAssistNever,
                .aiFeaturesSearchAssistOnDemand,
                .aiFeaturesSearchAssistSometimes,
                .aiFeaturesSearchAssistOften,
                .aiFeaturesHideImagesOn,
                .aiFeaturesHideImagesOff,
                .aiChatAddressBarCustomizeResponsesOpened,
                .aiChatNtpCustomizeResponsesOpened,
                .serpSettingsUnrecognizedValue:
            return nil
        case .aiChatMetricStartNewConversation(let source, let hasPageContext, let surface, let firstPromptNewInstall),
                .aiChatMetricSentPromptOngoingChat(let source, let hasPageContext, let surface, let firstPromptNewInstall):
            var params = [
                "source": source.rawValue,
                // Derived from `source`; kept for continuity with dashboards that predate it.
                "isOpenedFromAskDuckAiButton": source.isAskDuckAiButton ? "true" : "false",
                "hasPageContext": hasPageContext ? "true" : "false",
                "surface": surface.rawValue
            ]
            if firstPromptNewInstall {
                params["first_prompt_new_install"] = "true"
            }
            return params
        case .aiChatAddressBarAIChatSubmitPrompt(let newChatModel):
            return newChatModel?.parameters
        case .aiChatAddressBarSubscriptionUpsellTriggered(let currentTier, let requiredTier, let flowType, let origin):
            return ["current_tier": currentTier, "required_tier": requiredTier, "flow_type": flowType, "origin": origin]
        case .aiChatAddressBarCreateImageModelSwitched(let fromModelId, let toModelId, let fromModelPrivacyPreserving):
            return [
                "from_model_id": fromModelId,
                "to_model_id": toModelId,
                "from_model_privacy_preserving": String(fromModelPrivacyPreserving),
                "entry_point": "tools_menu"
            ]
        case .aiChatAddressBarSubscriptionUpsellShown(let origin),
                .aiChatNtpSubscriptionUpsellShown(let origin):
            return ["origin": origin]
        case .aiChatAddressBarModelPickerShown(let origin),
                .aiChatAddressBarReasoningPickerShown(let origin),
                .aiChatAddressBarGatedRowClick(let origin),
                .aiChatNtpGatedRowClick(let origin),
                .aiChatNtpModelPickerShown(let origin),
                .aiChatNtpModelPickerTryForFreeShown(let origin),
                .aiChatNtpModelPickerUpgradeShown(let origin),
                .aiChatNtpReasoningPickerShown(let origin),
                .aiChatNtpReasoningPickerTryForFreeShown(let origin),
                .aiChatNtpReasoningPickerUpgradeShown(let origin):
            return ["origin": origin]
        case .aiChatSubscriptionFunnelImpression(let origin),
                .aiChatSubscriptionFunnelClick(let origin),
                .aiChatSubscriptionFunnelSubscribeModalImpression(let origin),
                .aiChatSubscriptionFunnelSubscribeModalSubscribeClick(let origin),
                .aiChatSubscriptionFunnelSubscribeModalActivateClick(let origin),
                .aiChatSubscriptionFunnelUpgradeToProModalImpression(let origin),
                .aiChatSubscriptionFunnelUpgradeToProModalUpgradeClick(let origin):
            return ["origin": origin]
        case .aiChatNtpSubscriptionUpsellTriggered(let flowType, let source, let origin):
            return ["flow_type": flowType, "source": source, "origin": origin]
        case .aiChatIsEnabled(let isEnabled):
            return ["is_enabled": isEnabled ? "1" : "0"]
        case .aiChatSettingsState(let duckAIEnabled, let addressBarToggle, let tabBarButton, let globalShortcut, let menuBarIcon, let newTabPage):
            var params = [
                "duckai_enabled": String(duckAIEnabled),
                "addressbar_toggle": String(addressBarToggle),
                "tabbar_button": String(tabBarButton),
                "global_shortcut": String(globalShortcut),
                "menubar_icon": String(menuBarIcon)
            ]
            if let newTabPage {
                params["ntp_search_box"] = String(newTabPage.isSearchBoxVisible)
                params["ntp_duckai"] = String(newTabPage.isDuckAIShortcutEnabled)
                params["ntp_mode"] = newTabPage.isDuckAIModeSelected ? "ai" : "search"
            }
            return params
        case .aiFeaturesState(let duckAI, let searchAssist, let hideAIImages, let noAI):
            return [
                "duck_ai": duckAI ? "true" : "false",
                "search_assist": searchAssist,
                "hide_ai_images": hideAIImages ? "on" : "off",
                "no_ai": noAI ? "true" : "false"
            ]
        case .aiChatAddressBarImageAttached(let source),
             .aiChatAddressBarImageRemoved(let source),
             .aiChatNtpImageAttached(let source),
             .aiChatNtpImageRemoved(let source):
            return ["source": source.rawValue]
        case .aiChatAddressBarScreenshotTaken(let kind),
             .aiChatNtpScreenshotTaken(let kind):
            return ["kind": kind.rawValue]
        case .aiChatAddressBarScreenshotFailed(let reason),
             .aiChatNtpScreenshotFailed(let reason):
            return ["reason": reason.rawValue]
        case .aiChatNtpAttachmentErrorShown(let error, let reason):
            return ["error": Self.ntpAttachmentErrors.contains(error) ? error : "other",
                    "reason": Self.ntpAttachmentReasons.contains(reason) ? reason : "other"]
        case .aiChatDuckAiScreenshotTaken(let kind, let source):
            return ["kind": kind.rawValue, "source": source.rawValue]
        case .aiChatDuckAiScreenshotFailed(let reason, let source):
            return ["reason": reason.rawValue, "source": source.rawValue]
        case .aiChatAddressBarSubmitWithImage(let imageCount),
             .aiChatNtpSubmitWithImage(let imageCount):
            return ["imageCount": String(imageCount)]
        case .aiChatAddressBarSubmitWithTabs(let tabCount):
            return ["tabCount": String(tabCount)]
        case .aiChatAddressBarPageContextErrorShown(let error, let reason, let tabCount):
            var parameters = ["error": error.rawValue, "tab_count": Self.tabCountBucket(tabCount)]
            parameters["reason"] = reason
            return parameters
        case .aiChatAddressBarSubmitWithFiles(let fileCount):
            return ["fileCount": String(fileCount)]
        case .aiChatAddressBarSubmitWithPastedText(let pastedTextCount):
            return ["pasted_text_count": AIChatPastedTextCountBucket(count: pastedTextCount).rawValue]
        case .aiChatAddressBarFileValidationFailed(let reason):
            return ["reason": reason]
        case .aiChatPageContextExtractionSuccess(let contextType):
            return ["context_type": contextType]
        case .aiChatPageContextExtractionFailed(let reason, let trigger, let latency, let contextType):
            var params = ["reason": reason, "trigger": trigger, "context_type": contextType]
            if let latency {
                params["latency"] = latency
            }
            return params
        case .aiChatPageContextExtractionPrevented(let category, let trigger):
            return ["category": category, "reason": "non_attachable", "trigger": trigger]
        case .aiChatLinkAskAboutPage(let linkType, let source):
            return ["link_type": linkType.rawValue, "source": source.rawValue]
        case .aiChatAddressBarButtonClicked(let action):
            return ["action": action.rawValue]
        case .aiChatDuckAIDirectNavigation(let via, let duckAIEnabled, let toggleEnabled):
            return ["via": via.rawValue, "duckai_enabled": String(duckAIEnabled), "toggle_enabled": String(toggleEnabled)]
        case .aiChatEntryPoint(let source, let target):
            return ["source": source.rawValue, "target": target.rawValue]
        case .aiChatSidebarOpened(let source, let shouldAutomaticallySendPageContext, let minutesSinceSidebarHidden):
            var params = ["source": source.rawValue]
            if let shouldAutomaticallySendPageContext {
                params["automaticPageContext"] = String(shouldAutomaticallySendPageContext)
            }
            if let minutesSinceSidebarHidden {
                params["minutesSinceSidebarHidden"] = String(minutesSinceSidebarHidden)
            }
            return params
        case .aiChatSidebarClosed(let source):
            return ["source": source.rawValue]
        case .aiChatTitleBarMenuShown(let sidebarEntry):
            return ["sidebarEntry": sidebarEntry.rawValue]
        case .aiChatTitleBarMenuOutcome(let choice, let context):
            return ["choice": choice.rawValue, "pageType": context.pageType.rawValue, "chatState": context.chatState.rawValue]
        case .aiChatSidebarResized(let width):
            return ["width": String(width)]
        case .aiChatSummarizeText(let source),
                .aiChatAttachSelection(let source):
            return ["source": source.rawValue]
        case .aiChatTranslateText(let source):
            return ["source": source.rawValue]
        case .aiChatPageContextAdded(let automaticEnabled), .aiChatPageContextRemoved(let automaticEnabled):
            return ["automaticEnabled": String(automaticEnabled)]
        case .aiChatSyncScopedSyncTokenError(let reason),
                .aiChatSyncEncryptionError(let reason),
                .aiChatSyncDecryptionError(let reason),
                .aiChatSyncHistoryEnabledError(let reason):
            return ["reason": reason]
        case .aiChatReportMetricDecodeError(_, let failureReason):
            return ["failureReason": failureReason.rawValue]
        case .aiChatVoiceChatStartFailed(let reason):
            return ["reason": reason.rawValue]
        case .aiChatSuggestionSelected(let suggestionId, let pageType):
            return ["suggestionId": suggestionId, "pageType": pageType]
        case .aiChatNtpSuggestedPromptSubmitted(let promptId):
            return ["promptId": promptId]
        case .aiChatSuggestionsViewed(let isSmart, let pageType):
            return ["isSmart": String(isSmart), "pageType": pageType]
        }
    }

    var standardParameters: [PixelKitStandardParameter]? {
        switch self {
        case .aichatApplicationMenuAppClicked,
                .aichatNoRemoteSettingsFound,
                .aiChatSettingsGlobalToggleTurnedOn,
                .aiChatSettingsGlobalToggleTurnedOff,
                .aiChatSettingsNewTabPageShortcutTurnedOn,
                .aiChatSettingsNewTabPageShortcutTurnedOff,
                .aiChatSettingsAddressBarShortcutTurnedOn,
                .aiChatSettingsAddressBarShortcutTurnedOff,
                .aiChatSettingsAddressBarTypingShortcutTurnedOn,
                .aiChatSettingsAddressBarTypingShortcutTurnedOff,
                .aiChatSettingsApplicationMenuShortcutTurnedOff,
                .aiChatSettingsApplicationMenuShortcutTurnedOn,
                .aiChatSettingsDisplayed,
                .aiChatAutoClearHistorySettingToggled,
                .aiChatAddressBarButtonClicked,
                .aiChatDuckAIDirectNavigation,
                .aiChatEntryPoint,
                .aiChatSidebarOpened,
                .aiChatSidebarClosed,
                .aiChatSidebarExpanded,
                .aiChatSidebarSettingChanged,
                .aiChatSidebarResized,
                .aiChatSidebarDetached,
                .aiChatSidebarAttached,
                .aiChatSidebarFloatingClosed,
                .aiChatSidebarFloatingTabActivated,
                .aiChatTabbarButtonClicked,
                .aiChatNewChatTitleBarMenu,
                .aiChatChatsTitleBarMenu,
                .aiChatTitleBarMenuShown,
                .aiChatTitleBarMenuOutcome,
                .aiChatLinkAskAboutPage,
                .aiChatTitleBarMiddleClickNewChat,
                .aiChatSummarizeText,
                .aiChatSummarizeSourceLinkClicked,
                .aiChatTranslateText,
                .aiChatTranslationSourceLinkClicked,
                .aiChatPageContextSourceLinkClicked,
                .aiChatPageContextAdded,
                .aiChatPageContextRemoved,
                .aiChatAttachSelection,
                .aiChatPageContextExtractionSuccess,
                .aiChatPageContextExtractionFailed,
                .aiChatPageContextExtractionPrevented,
                .aiChatDeleteHistoryRequested,
                .aiChatDeleteHistorySuccessful,
                .aiChatDeleteHistoryFailed,
                .aiChatAddressBarActivatedToggleOn,
                .aiChatAddressBarActivatedToggleOff,
                .aiChatAddressBarToggleChangedAIChat,
                .aiChatAddressBarToggleChangedSearch,
                .aiChatAddressBarAIChatSubmitPrompt,
                .aiChatAddressBarAIChatSubmitURL,
                .aiChatSuggestionAIChatSubmittedMouse,
                .aiChatSuggestionAIChatSubmittedKeyboard,
                .aiChatRecentChatSelectedPinnedMouse,
                .aiChatRecentChatSelectedPinnedKeyboard,
                .aiChatRecentChatSelectedMouse,
                .aiChatRecentChatSelectedKeyboard,
                .aiChatRecentChatDeleteButtonClicked,
                .aiChatRecentChatDeleteConfirmed,
                .aiChatRecentChatDeleteCancelled,
                .aiChatSingleDeleteSuccessful,
                .aiChatSingleDeleteFailed,
                .aiChatSyncScopedSyncTokenError,
                .aiChatSyncEncryptionError,
                .aiChatSyncDecryptionError,
                .aiChatSyncHistoryEnabledError,
                .aiChatOnboardingTogglePreferenceOn,
                .aiChatOnboardingTogglePreferenceOff,
                .aiChatOnboardingFinishedToggleOn,
                .aiChatOnboardingFinishedToggleOff,
                .aiChatAddressBarImageAttached,
                .aiChatAddressBarImageRemoved,
                .aiChatAddressBarScreenshotTaken,
                .aiChatAddressBarScreenshotRemoved,
                .aiChatAddressBarScreenshotFailed,
                .aiChatAddressBarSubmitWithImage,
                .aiChatAddressBarSubmitWithTabs,
                .aiChatAddressBarFileAttached,
                .aiChatAddressBarFileRemoved,
                .aiChatAddressBarFileValidationFailed,
                .aiChatAddressBarSubmitWithFiles,
                .aiChatAddressBarSubmitWithPastedText,
                .aiChatAddressBarPastedTextAttached,
                .aiChatAddressBarPastedTextRemoved,
                .aiChatAddressBarPastedTextEdited,
                .aiChatAddressBarPastedTextDialogOpened,
                .aiChatAddressBarAttachTabsPickerShown,
                .aiChatAddressBarAttachTabChosen,
                .aiChatAddressBarAttachTabRemoved,
                .aiChatAddressBarPageContextErrorShown,
                .aiChatAddressBarAttachPickerCanceled,
                .aiChatAddressBarMentionPickerShown,
                .aiChatAddressBarMentionTabChosen,
                .aiChatAddressBarMentionTabRemoved,
                .aiChatAddressBarMentionPickerCanceled,
                .aiChatAddressBarModelSelected,
                .aiChatAddressBarReasoningEffortSelected,
                .aiChatAddressBarSubscriptionUpsellTriggered,
                .aiChatAddressBarSubscriptionUpsellShown,
                .aiChatNtpSubscriptionUpsellShown,
                .aiChatAddressBarModelPickerShown,
                .aiChatAddressBarReasoningPickerShown,
                .aiChatAddressBarGatedRowClick,
                .aiChatNtpGatedRowClick,
                .aiChatNtpModelPickerShown,
                .aiChatNtpModelPickerTryForFreeShown,
                .aiChatNtpModelPickerUpgradeShown,
                .aiChatNtpReasoningPickerShown,
                .aiChatNtpReasoningPickerTryForFreeShown,
                .aiChatNtpReasoningPickerUpgradeShown,
                .aiChatSubscriptionFunnelImpression,
                .aiChatSubscriptionFunnelClick,
                .aiChatSubscriptionFunnelSubscribeModalImpression,
                .aiChatSubscriptionFunnelSubscribeModalSubscribeClick,
                .aiChatSubscriptionFunnelSubscribeModalActivateClick,
                .aiChatSubscriptionFunnelUpgradeToProModalImpression,
                .aiChatSubscriptionFunnelUpgradeToProModalUpgradeClick,
                .aiChatNtpSubmitWithImage,
                .aiChatNtpScreenshotTaken,
                .aiChatNtpScreenshotRemoved,
                .aiChatScreenshotPermissionNeeded,
                .aiChatScreenshotPermissionAlertAccepted,
                .aiChatScreenshotPermissionGranted,
                .aiChatScreenshotPermissionConverted,
                .aiChatNtpScreenshotFailed,
                .aiChatNtpAttachmentErrorShown,
                .aiChatDuckAiScreenshotTaken,
                .aiChatDuckAiScreenshotFailed,
                .aiChatNtpImageAttached,
                .aiChatNtpImageRemoved,
                .aiChatNtpPastedTextAttached,
                .aiChatNtpPastedTextRemoved,
                .aiChatNtpPastedTextEdited,
                .aiChatNtpPastedTextDialogOpened,
                .aiChatNtpModelSelected,
                .aiChatNtpReasoningEffortSelected,
                .aiChatNtpSubscriptionUpsellTriggered,
                .aiChatNtpViewAllChatsClicked,
                .aiChatNewVoiceChatOmnibarNtp,
                .aiChatNtpImageGenerationSubmitted,
                .aiChatNtpWebSearchSubmitted,
                .aiChatNtpSuggestedPromptSubmitted,
                .aiChatViewAllChatsClicked,
                .aiChatModelsFetchFailed,
                .aiChatMetricStartNewConversation,
                .aiChatMetricSentPromptOngoingChat,
                .aiChatSuggestionSelected,
                .aiChatSuggestionsViewed,
                .aiChatTermsAcceptedDuplicateSyncOff,
                .aiChatTermsAcceptedDuplicateSyncOn,
                .aiChatReportMetricDecodeError,
                .aiChatOpenDuckAiMainMenu,
                .aiChatNewChatMainMenu,
                .aiChatNewVoiceChatMainMenu,
                .aiChatNewVoiceChatOmnibarNative,
                .aiChatNewImageChatMainMenu,
                .aiChatRecentChatSelectedMainMenu,
                .aiChatDeleteAllChatsMainMenu,
                .aiChatOpenDuckAiMoreOptionsMenu,
                .aiChatNewChatMoreOptionsMenu,
                .aiChatNewVoiceChatMoreOptionsMenu,
                .aiChatNewImageChatMoreOptionsMenu,
                .aiChatRecentChatSelectedMoreOptionsMenu,
                .aiChatDeleteAllChatsMoreOptionsMenu,
                .aiChatViewAllChatsMainMenu,
                .aiChatViewAllChatsMoreOptionsMenu,
                .aiChatAddressBarImageGenerationActivated,
                .aiChatAddressBarImageGenerationDeactivated,
                .aiChatAddressBarImageGenerationSubmitted,
                .aiChatAddressBarCreateImageModelSwitched,
                .aiChatAddressBarCreateImageModelSwitchNoticeDismissed,
                .aiChatAddressBarCreateImageUnavailable,
                .aiChatAddressBarCreateImageSubmittedWithUnsupportedModel,
                .aiChatAddressBarWebSearchActivated,
                .aiChatAddressBarWebSearchDeactivated,
                .aiChatAddressBarWebSearchSubmitted,
                .aiChatIsEnabled,
                .aiChatSettingsState,
                .aiChatVoiceChatStartFailed,
                .aiChatTabDidTerminate,
                .aiChatTabTerminationLoop,
                .aiFeaturesState,
                .aiFeaturesDisabled,
                .aiFeaturesSearchAssistNever,
                .aiFeaturesSearchAssistOnDemand,
                .aiFeaturesSearchAssistSometimes,
                .aiFeaturesSearchAssistOften,
                .aiFeaturesHideImagesOn,
                .aiFeaturesHideImagesOff,
                .aiChatAddressBarCustomizeResponsesOpened,
                .aiChatNtpCustomizeResponsesOpened,
                .serpSettingsUnrecognizedValue:
            return [.pixelSource]
        }
    }

    private static let ntpAttachmentErrors: Set<String> = [
        "attachmentsUnavailable", "characterLimit", "fileLimit", "fileTooLarge", "fileTooManyPages", "fileUnreadable",
        "fileUnsupported", "imageLimit", "imageRead", "messageTooLong", "pageRead", "promptLength", "screenshot", "tabLimit"
    ]
    private static let ntpAttachmentReasons: Set<String> = [
        "capture_failed", "count_exceeded", "length_exceeded", "size_exceeded", "unavailable", "unreadable", "unsupported_type"
    ]

    /// Same buckets as the Windows pixel's `tab_count`.
    static func tabCountBucket(_ count: Int) -> String {
        switch count {
        case ...1: "one"
        case 2...3: "some"
        default: "many"
        }
    }

    // Native gated-row pixels and new `_macos` pixels omit the legacy platform prefix used by existing AI Chat pixels.
    var namePrefix: PixelKitNamePrefix {
        switch self {
        case .aiChatAddressBarGatedRowClick,
                .aiChatNtpGatedRowClick,
                .aiChatDuckAIDirectNavigation,
                .aiChatEntryPoint,
                .aiChatSettingsState,
                .aiChatTitleBarMenuShown,
                .aiChatTitleBarMenuOutcome,
                .aiChatLinkAskAboutPage,
                .aiChatTitleBarMiddleClickNewChat,
                .aiChatScreenshotPermissionNeeded,
                .aiChatScreenshotPermissionAlertAccepted,
                .aiChatScreenshotPermissionGranted,
                .aiChatScreenshotPermissionConverted:
            return .none
        default:
            return .platformDefault
        }
    }

}

/// Where a Duck.ai prompt was submitted, as the prompt pixels report it.
enum AIChatPromptSurface: String, CaseIterable {
    case addressBar = "address_bar"
    case newTabPage = "new_tab_page"
    case promptBar = "prompt_bar"
    case duckAI = "duck_ai"
    case sidebar
    case floating
}

/// The New Tab Page search box settings, reported only where that search box exists.
struct AIChatNewTabPageSettingsState {
    let isSearchBoxVisible: Bool
    let isDuckAIShortcutEnabled: Bool
    let isDuckAIModeSelected: Bool
}

/// Action performed when address bar button is clicked
enum AIChatAddressBarAction: String, CaseIterable {
    case sidebar = "sidebar"
    case tab = "tab"
    case tabWithPrompt = "tab-with-prompt"
}

/// The `error` of `aichat_addressbar_page_context_error_shown`: which page error the user sees.
enum AIChatPageErrorPixelValue: String {
    case cantReadPage = "cant_read_page"
    case fileTooLarge = "file_too_large"
    case unsupportedType = "unsupported_type"
}

/// How a tab reached Duck.ai directly, as `aiChatDuckAIDirectNavigation` reports it.
enum AIChatDirectNavigationVia: String, CaseIterable {
    case typed, suggestion, bookmark, favorite, history, external, link
    case newTabPage = "new_tab_page"

    /// The chat's source when no Duck.ai surface stamped it.
    var conversationSource: AIChatConversationSource {
        switch self {
        case .typed: .directTyped
        case .suggestion: .directSuggestion
        case .bookmark: .directBookmark
        case .favorite: .directFavorite
        case .history: .directHistory
        case .external: .directExternal
        case .link: .directLink
        case .newTabPage: .directNewTabPage
        }
    }
}

/// How the user triggered a Duck.ai action on selected text
enum AIChatSelectionActionSource: String, CaseIterable {
    case contextMenu = "context-menu"
    case keyboardShortcut = "keyboard-shortcut"
    case selectionToolbar = "selection-toolbar"
}

/// How the user triggered a Duck.ai translation
enum AIChatTranslateTextSource: String, CaseIterable {
    case contextMenu = "context-menu"
    case keyboardShortcut = "keyboard-shortcut"
    case translateOffer = "translate-offer"
    case selectionToolbar = "selection-toolbar"

    init(_ source: AIChatSelectionActionSource) {
        switch source {
        case .contextMenu: self = .contextMenu
        case .keyboardShortcut: self = .keyboardShortcut
        case .selectionToolbar: self = .selectionToolbar
        }
    }
}

/// Source of AI Chat sidebar open action
enum AIChatSidebarOpenSource: String, CaseIterable {
    case addressBarButton = "address-bar-button"
    case summarization = "summarization"
    case serp = "serp"
    case contextMenu = "context-menu"
    case translation = "translation"
    case translateOffer = "translate-offer"
    case attachSelection = "attach-selection"
    case tabbarButton = "tabbar-button"
    case askAboutPage = "ask-about-page"
    /// The tab-bar menu's sidebar item on a page that can't be attached, where it reads "Open Sidebar".
    case openSidebar = "open-sidebar"
    case mainMenuAskAboutPage = "main-menu-ask-about-page"
    case askAboutLink = "ask-about-link"
    /// A Duck.ai action on selected text other than Summarize, Translate and Ask, such as Explain or Tone.
    case selectionSkill = "selection-skill"
}

/// Where the link the user asked Duck.ai about sits: on DuckDuckGo search results, or on any other page.
enum AIChatLinkAskAboutPageType: String, CaseIterable {
    case serp
    case other
}

enum AIChatLinkAskAboutPageSource: String, CaseIterable {
    case contextMenu = "context_menu"
    case serpMenu = "serp_menu"
}

/// The sidebar item the tab-bar Duck.ai menu offers. Resolved once per menu, so the item's title, its
/// action and `aiChatTitleBarMenuShown` can't disagree.
enum AIChatMenuButtonSidebarEntry: String, CaseIterable {
    case askAboutPage = "ask-about-page"
    case openSidebar = "open-sidebar"
    case closeSidebar = "close-sidebar"

    enum Action: Equatable {
        case open(AIChatSidebarOpenSource)
        case close
    }

    /// A presented chat, docked or floating, can only be closed. Otherwise "Ask About Page" needs a
    /// page to attach; without one the same item just opens the sidebar.
    init(isChatPresented: Bool, isPageAttachable: Bool) {
        if isChatPresented {
            self = .closeSidebar
        } else {
            self = isPageAttachable ? .askAboutPage : .openSidebar
        }
    }

    var action: Action {
        switch self {
        case .askAboutPage: .open(.askAboutPage)
        case .openSidebar: .open(.openSidebar)
        case .closeSidebar: .close
        }
    }
}

/// What the user picked from the tab-bar Duck.ai menu, as `aiChatTitleBarMenuOutcome` reports it.
enum AIChatMenuButtonChoice: String, CaseIterable {
    case newChat = "new-chat"
    case askAboutPage = "ask-about-page"
    case openSidebar = "open-sidebar"
    case closeSidebar = "close-sidebar"
    case chats = "chats"
    case none = "none"

    init(_ sidebarEntry: AIChatMenuButtonSidebarEntry) {
        switch sidebarEntry {
        case .askAboutPage: self = .askAboutPage
        case .openSidebar: self = .openSidebar
        case .closeSidebar: self = .closeSidebar
        }
    }
}

/// The selected tab when the tab-bar Duck.ai menu opened.
struct AIChatMenuButtonContext: Equatable {

    enum PageType: String, CaseIterable {
        case serp
        case ntp
        case duckai
        case web
        case other

        init(_ content: Tab.Content) {
            switch content {
            case .newtab:
                self = .ntp
            case .aiChat:
                self = .duckai
            case .url(let url, _, _):
                if url.isDuckAIURL {
                    self = .duckai
                } else if url.isDuckDuckGoSearch {
                    self = .serp
                } else {
                    self = url.isHttpOrHttps ? .web : .other
                }
            default:
                self = .other
            }
        }
    }

    enum ChatState: String, CaseIterable {
        case sidebarOpen = "sidebar-open"
        case floating
        /// The tab has a chat that is hidden and not yet expired, so reopening it resumes the conversation.
        case hidden
        case none
    }

    let pageType: PageType
    let chatState: ChatState
}

/// Where an entry point opened Duck.ai, as `aiChatEntryPoint` reports it.
enum AIChatEntryPointTarget: String, CaseIterable {
    case currentTab = "current_tab"
    case newTab = "new_tab"
    case newWindow = "new_window"
    case sidebar
}

/// Source of AI Chat sidebar close action
enum AIChatSidebarCloseSource: String, CaseIterable {
    case addressBarButton = "address-bar-button"
    case sidebarCloseButton = "sidebar-close-button"
    case contextMenu = "context-menu"
    case tabbarButton = "tabbar-button"
}

/// Reason associated with a Duck.ai voice-chat start failure reported by the FE
enum AIChatVoiceChatStartFailedReason: String, CaseIterable {
    /// FE reported `NotAllowedError` and the OS has denied microphone access to the app —
    /// the remediation surface was shown.
    case micOsDenied = "mic_os_denied"
    /// Any other reason (transient WebKit error, hardware unavailable, etc.) — no action taken.
    case other
}

extension AIChatPixel {

    /// Fails closed: a chip can carry a user skill's name, and Duck.ai can still show it after the skill is renamed or
    /// deleted or the flag turns off. So only IDs we ship or Duck.ai ships are sent; anything else is `custom`.
    static func suggestionPixelID(_ suggestionId: String) -> String {
        let id = suggestionId.lowercased()
        guard !id.isEmpty else { return id }
        return knownSuggestionIDs.contains(id) ? id : "custom"
    }

    /// Duck.ai's own page-suggestion catalog keys, plus its "Ask about this page" chip. A key missing here is
    /// reported as `custom`, so a new one only loses detail until it is added.
    private static let duckAISuggestionIDs: Set<String> = [
        "ask-about-page",
        "cast-crew", "counterarguments", "course-learn", "course-worth", "cover-letter", "event-details",
        "explain-answer", "explain-paper", "explain-repo", "explain-simply", "faq-answer", "faq-summary",
        "find-alternatives", "howto-materials", "howto-steps", "interview-prep", "key-takeaways", "menu-highlights",
        "paper-contributions", "person-background", "place-hours", "place-reviews", "product-pros-cons",
        "recipe-nutrition", "related-articles", "review-summary", "review-verdict", "scale-recipe", "shopping-list",
        "similar-books", "similar-titles", "summarize-book", "summarize-page", "summarize-thread", "summarize-video",
        "tailor-resume", "translate-page", "video-key-points", "who-is-this", "worth-watching"
    ]

    private static let knownSuggestionIDs = duckAISuggestionIDs.union(AIChatBundledSkills.all.map { $0.name.lowercased() })
}
