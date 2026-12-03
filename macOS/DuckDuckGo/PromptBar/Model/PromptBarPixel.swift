//
//  PromptBarPixel.swift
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

import Foundation
import PixelKit

/// Pixels for the Prompt Bar surface.
///
/// Every name is prefixed `aichat_promptbar_`, so the whole surface is one
/// `LIKE 'm_mac_aichat_promptbar%'`. The mirrored cases keep the tail of their `aichat_addressbar_*`
/// counterpart, so the two surfaces compare token for token — see `PromptBarPixelHandler` for the
/// mapping and the events the Prompt Bar deliberately can't produce.
enum PromptBarPixel: PixelKit.Event {

    // MARK: - Mirrored from the address bar

    /// Event Trigger: User submits a prompt from the Prompt Bar. `newChatModel` is set only while new chats start on the default.
    case submitPrompt(newChatModel: DuckAINewChatModelPixelParameters?)

    /// Event Trigger: User submits a URL from the Prompt Bar
    case submitURL

    /// Event Trigger: User submits a prompt that includes one or more image attachments
    case submitWithImage(imageCount: Int)

    /// Event Trigger: User submits a prompt that includes one or more file attachments
    case submitWithFiles(fileCount: Int)

    /// Event Trigger: An image chip is added: picked, dropped, or captured with Add Screenshot
    case imageAttached(source: AIChatImageAttachmentSource)

    /// Event Trigger: User removes an attached image with its ×
    case imageRemoved(source: AIChatImageAttachmentSource)

    /// Event Trigger: A screenshot from Add Screenshot is added to the Prompt Bar
    case screenshotTaken(kind: AIChatScreenshotKind)

    /// Event Trigger: User removes a screenshot chip with its ×
    case screenshotRemoved

    /// Event Trigger: An Add Screenshot capture failed. Never on cancel or a missing Screen Recording permission
    case screenshotFailed(reason: AIChatScreenshotFailureReason)

    /// Event Trigger: User submits a prompt that includes one or more pasted-text chips
    case submitWithPastedText(pastedTextCount: Int)

    /// Event Trigger: A long text paste is attached as a pasted-text chip
    case pastedTextAttached

    /// Event Trigger: User removes a pasted-text chip with its ×. Not fired when submitting clears it
    case pastedTextRemoved

    /// Event Trigger: User saves changed text in the Pasted Text dialog
    case pastedTextEdited

    /// Event Trigger: User opens the Pasted Text dialog from a chip
    case pastedTextDialogOpened

    /// Event Trigger: User attaches a file (PDF etc.) via the file picker
    case fileAttached

    /// Event Trigger: User removes an attached file (PDF etc.) by clicking the × on the carousel card
    case fileRemoved

    /// Event Trigger: A file the user picked failed validation and was rejected
    case fileValidationFailed(reason: String)

    /// Event Trigger: User activates image generation mode via the Tools menu
    case imageGenerationActivated

    /// Event Trigger: User dismisses the image generation chip (× button)
    case imageGenerationDeactivated

    /// Event Trigger: User submits a prompt while image generation mode is active
    case imageGenerationSubmitted

    /// Event Trigger: Selecting Create Image switches an unsupported model to an image-capable model.
    case createImageModelSwitched(fromModelId: String, toModelId: String, fromModelPrivacyPreserving: Bool)

    /// Event Trigger: User dismisses the model-switch notice shown after selecting Create Image.
    case createImageModelSwitchNoticeDismissed

    /// Event Trigger: Create Image cannot find an accessible image-capable model.
    case createImageUnavailable

    /// Error monitor: a Create Image prompt is submitted while the selected model is known not to support image generation.
    case createImageSubmittedWithUnsupportedModel

    /// Event Trigger: User activates web search mode via the Tools menu
    case webSearchActivated

    /// Event Trigger: User dismisses the web search chip (× button)
    case webSearchDeactivated

    /// Event Trigger: User submits a prompt while web search mode is active
    case webSearchSubmitted

    /// Event Trigger: User selects a model from the model picker menu
    case modelSelected

    /// Event Trigger: User selects a reasoning effort from the picker
    case reasoningEffortSelected

    /// Event Trigger: The model picker opened showing at least one gated model
    case modelPickerShown(origin: String)

    /// Event Trigger: The reasoning picker opened showing at least one gated effort
    case reasoningPickerShown(origin: String)

    /// Event Trigger: User opens a new voice Duck.ai chat from the Prompt Bar
    case newVoiceChat

    // MARK: - Prompt Bar only

    /// Event Trigger: The Prompt Bar is presented by the global keyboard shortcut
    case shownFromShortcut

    /// Event Trigger: The Prompt Bar is presented by clicking the menu bar icon
    case shownFromMenuBarIcon

    /// Event Trigger: The Prompt Bar closes without a prompt, URL or voice session being handed off.
    /// `hadText` tells an abandoned prompt from an exploratory open.
    case dismissedWithoutSubmission(reason: PromptBarCancellationReason, hadText: Bool)

    /// Event Trigger: The Prompt Bar keyboard shortcut setting is turned on
    case settingsShortcutTurnedOn

    /// Event Trigger: The Prompt Bar keyboard shortcut setting is turned off
    case settingsShortcutTurnedOff

    /// Event Trigger: The Prompt Bar menu bar icon setting is turned on
    case settingsMenuBarIconTurnedOn

    /// Event Trigger: The Prompt Bar menu bar icon setting is turned off
    case settingsMenuBarIconTurnedOff

    /// Event Trigger: The recorded key combination changes, including a reset to the default.
    /// Never carries the combination itself.
    case settingsShortcutChanged

    /// Event Trigger: Fires daily when the app becomes active, reporting both Prompt Bar settings.
    /// The on/off pixels only cover users who touch a setting; this one sizes the enabled base.
    case state(shortcutEnabled: Bool, menuBarIconEnabled: Bool)

    /// Event Trigger: The Prompt Bar is presented for the first time on this install.
    /// `promoOutcome` attributes the activation to the launcher promo.
    case firstUse(source: PromptBarPresentationSource, promoOutcome: DuckAiLauncherPromoOutcome?)

    // MARK: - Launcher promo

    /// Event Trigger: The launcher promo is revealed: once per New Tab Page load, once per address bar opening.
    case promoShown(surface: DuckAiLauncherPromoSurface)

    /// Event Trigger: User clicks Try Now on the launcher promo
    case promoTryNow(surface: DuckAiLauncherPromoSurface)

    /// Event Trigger: User closes the launcher promo (×)
    case promoClosed(surface: DuckAiLauncherPromoSurface)

    /// Event Trigger: User sends a prompt while the launcher promo is on screen
    case promoIgnored(surface: DuckAiLauncherPromoSurface)

    // MARK: -

    var name: String {
        switch self {
        case .submitPrompt:
            return "aichat_promptbar_submit_prompt"
        case .submitURL:
            return "aichat_promptbar_submit_url"
        case .submitWithImage:
            return "aichat_promptbar_submit_with_image"
        case .submitWithFiles:
            return "aichat_promptbar_submit_with_files"
        case .submitWithPastedText:
            return "aichat_promptbar_submit_with_pasted_text"
        case .pastedTextAttached:
            return "aichat_promptbar_pasted_text_attached"
        case .pastedTextRemoved:
            return "aichat_promptbar_pasted_text_removed"
        case .pastedTextEdited:
            return "aichat_promptbar_pasted_text_edited"
        case .pastedTextDialogOpened:
            return "aichat_promptbar_pasted_text_dialog_opened"
        case .imageAttached:
            return "aichat_promptbar_image_attached"
        case .imageRemoved:
            return "aichat_promptbar_image_removed"
        case .screenshotTaken:
            return "aichat_promptbar_screenshot_taken"
        case .screenshotRemoved:
            return "aichat_promptbar_screenshot_removed"
        case .screenshotFailed:
            return "aichat_promptbar_screenshot_failed"
        case .fileAttached:
            return "aichat_promptbar_file_attached"
        case .fileRemoved:
            return "aichat_promptbar_file_removed"
        case .fileValidationFailed:
            return "aichat_promptbar_file_validation_failed"
        case .imageGenerationActivated:
            return "aichat_promptbar_image_generation_activated"
        case .imageGenerationDeactivated:
            return "aichat_promptbar_image_generation_deactivated"
        case .imageGenerationSubmitted:
            return "aichat_promptbar_image_generation_submitted"
        case .createImageModelSwitched:
            return "aichat_promptbar_create_image_model_switched"
        case .createImageModelSwitchNoticeDismissed:
            return "aichat_promptbar_create_image_model_switch_notice_dismissed"
        case .createImageUnavailable:
            return "aichat_promptbar_create_image_unavailable"
        case .createImageSubmittedWithUnsupportedModel:
            return "aichat_promptbar_create_image_submitted_with_unsupported_model"
        case .webSearchActivated:
            return "aichat_promptbar_web_search_activated"
        case .webSearchDeactivated:
            return "aichat_promptbar_web_search_deactivated"
        case .webSearchSubmitted:
            return "aichat_promptbar_web_search_submitted"
        case .modelSelected:
            return "aichat_promptbar_model_selected"
        case .reasoningEffortSelected:
            return "aichat_promptbar_reasoning_effort_selected"
        case .modelPickerShown:
            return "aichat_promptbar_model_picker_shown"
        case .reasoningPickerShown:
            return "aichat_promptbar_reasoning_picker_shown"
        case .newVoiceChat:
            return "aichat_promptbar_new_voice_chat"
        case .shownFromShortcut:
            return "aichat_promptbar_shown_shortcut"
        case .shownFromMenuBarIcon:
            return "aichat_promptbar_shown_menu_bar_icon"
        case .dismissedWithoutSubmission:
            return "aichat_promptbar_dismissed_without_submission"
        case .settingsShortcutTurnedOn:
            return "aichat_promptbar_settings_shortcut_on"
        case .settingsShortcutTurnedOff:
            return "aichat_promptbar_settings_shortcut_off"
        case .settingsMenuBarIconTurnedOn:
            return "aichat_promptbar_settings_menu_bar_icon_on"
        case .settingsMenuBarIconTurnedOff:
            return "aichat_promptbar_settings_menu_bar_icon_off"
        case .settingsShortcutChanged:
            return "aichat_promptbar_settings_shortcut_changed"
        case .state:
            return "aichat_promptbar_state"
        case .firstUse:
            return "aichat_promptbar_first_use_u"
        case .promoShown:
            return "aichat_promptbar_promo_shown"
        case .promoTryNow:
            return "aichat_promptbar_promo_try_now"
        case .promoClosed:
            return "aichat_promptbar_promo_closed"
        case .promoIgnored:
            return "aichat_promptbar_promo_ignored"
        }
    }

    var parameters: [String: String]? {
        switch self {
        case .submitURL,
                .screenshotRemoved,
                .fileAttached,
                .fileRemoved,
                .pastedTextAttached,
                .pastedTextRemoved,
                .pastedTextEdited,
                .pastedTextDialogOpened,
                .imageGenerationActivated,
                .imageGenerationDeactivated,
                .imageGenerationSubmitted,
                .createImageModelSwitchNoticeDismissed,
                .createImageUnavailable,
                .createImageSubmittedWithUnsupportedModel,
                .webSearchActivated,
                .webSearchDeactivated,
                .webSearchSubmitted,
                .modelSelected,
                .reasoningEffortSelected,
                .newVoiceChat,
                .shownFromShortcut,
                .shownFromMenuBarIcon,
                .settingsShortcutTurnedOn,
                .settingsShortcutTurnedOff,
                .settingsMenuBarIconTurnedOn,
                .settingsMenuBarIconTurnedOff,
                .settingsShortcutChanged:
            return nil
        case .submitPrompt(let newChatModel):
            return newChatModel?.parameters
        case .imageAttached(let source), .imageRemoved(let source):
            return ["source": source.rawValue]
        case .screenshotTaken(let kind):
            return ["kind": kind.rawValue]
        case .screenshotFailed(let reason):
            return ["reason": reason.rawValue]
        case .submitWithImage(let imageCount):
            return ["imageCount": String(imageCount)]
        case .submitWithFiles(let fileCount):
            return ["fileCount": String(fileCount)]
        case .submitWithPastedText(let pastedTextCount):
            return ["pasted_text_count": AIChatPastedTextCountBucket(count: pastedTextCount).rawValue]
        case .fileValidationFailed(let reason):
            return ["reason": reason]
        case .createImageModelSwitched(let fromModelId, let toModelId, let fromModelPrivacyPreserving):
            return [
                "from_model_id": fromModelId,
                "to_model_id": toModelId,
                "from_model_privacy_preserving": String(fromModelPrivacyPreserving),
                "entry_point": "tools_menu"
            ]
        case .dismissedWithoutSubmission(let reason, let hadText):
            return ["reason": reason.rawValue, "had_text": String(hadText)]
        case .state(let shortcutEnabled, let menuBarIconEnabled):
            return ["shortcut_enabled": String(shortcutEnabled),
                    "menu_bar_icon_enabled": String(menuBarIconEnabled)]
        case .modelPickerShown(let origin), .reasoningPickerShown(let origin):
            return ["origin": origin]
        case .firstUse(let source, let promoOutcome):
            return ["source": source.pixelValue, "promo_outcome": promoOutcome?.rawValue ?? "none"]
        case .promoShown(let surface), .promoTryNow(let surface), .promoClosed(let surface), .promoIgnored(let surface):
            return ["surface": surface.rawValue]
        }
    }

    /// Matches the address bar pixels, so a surface breakdown stays comparable.
    var standardParameters: [PixelKitStandardParameter]? {
        [.pixelSource]
    }
}

/// The `reason` parameter on `aichat_promptbar_dismissed_without_submission`.
enum PromptBarCancellationReason: String, Equatable, CaseIterable {
    case escape
    case clickOutside = "click_outside"
    case shortcutToggle = "shortcut_toggle"
    case menuBarIcon = "menu_bar_icon"
}
