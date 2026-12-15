//
//  PromptBarPixelHandler.swift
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

/// Reports the shared prompt events under the Prompt Bar's own names, so its numbers stay separable
/// from the address bar's rather than folding into them.
struct PromptBarPixelHandler: DuckAIPromptPixelFiring {

    func fire(_ event: DuckAIPromptPixelEvent) {
        guard let pixel = Self.promptBarPixel(for: event) else { return }
        PixelKit.fire(pixel, frequency: Self.frequency(for: event), includeAppVersionParameter: true)
    }

    static func frequency(for event: DuckAIPromptPixelEvent) -> PixelKit.Frequency {
        switch event {
        case .voiceChatOpened:
            return .dailyAndStandard
        case .createImageUnavailable:
            return .daily
        default:
            return .dailyAndCount
        }
    }

    /// `nil` for events this surface can't produce, per `DuckAIPromptSurface`: page context (tab and
    /// `@`-mention attachments), Customize Responses and the subscription upsell are all off on the
    /// Prompt Bar, so counting them would define a pixel that never fires. Gated picker rows aren't
    /// interactive here either, so gated-row clicks aren't reported.
    static func promptBarPixel(for event: DuckAIPromptPixelEvent) -> PromptBarPixel? {
        switch event {
        case .promptSubmitted(let newChatModel): .submitPrompt(newChatModel: newChatModel)
        case .urlSubmitted: .submitURL
        case .imageGenerationSubmitted: .imageGenerationSubmitted
        case .webSearchSubmitted: .webSearchSubmitted
        case .submittedWithImages(let count): .submitWithImage(imageCount: count)
        case .submittedWithFiles(let count): .submitWithFiles(fileCount: count)
        case .imageGenerationActivated: .imageGenerationActivated
        case .imageGenerationDeactivated: .imageGenerationDeactivated
        case .webSearchActivated: .webSearchActivated
        case .webSearchDeactivated: .webSearchDeactivated
        case .imageAttached(let source): .imageAttached(source: source)
        case .imageRemoved(let source): .imageRemoved(source: source)
        case .screenshotTaken(let kind): .screenshotTaken(kind: kind)
        case .screenshotRemoved: .screenshotRemoved
        case .screenshotFailed(let reason): .screenshotFailed(reason: reason)
        case .fileAttached: .fileAttached
        case .fileRemoved: .fileRemoved
        case .pastedTextAttached: .pastedTextAttached
        case .pastedTextRemoved: .pastedTextRemoved
        case .pastedTextEdited: .pastedTextEdited
        case .pastedTextDialogOpened: .pastedTextDialogOpened
        case .submittedWithPastedText(let count): .submitWithPastedText(pastedTextCount: count)
        case .fileValidationFailed(let reason): .fileValidationFailed(reason: reason)
        case .modelSelected: .modelSelected
        case .reasoningEffortSelected: .reasoningEffortSelected
        case .modelPickerShown: .modelPickerShown(origin: SubscriptionFunnelOrigin.promptBarModelPicker.rawValue)
        case .reasoningPickerShown: .reasoningPickerShown(origin: SubscriptionFunnelOrigin.promptBarReasoningDropdown.rawValue)
        case .voiceChatOpened: .newVoiceChat
        case .createImageModelSwitched(let fromModelId, let toModelId, let fromModelPrivacyPreserving):
            .createImageModelSwitched(fromModelId: fromModelId,
                                      toModelId: toModelId,
                                      fromModelPrivacyPreserving: fromModelPrivacyPreserving)
        case .createImageModelSwitchNoticeDismissed: .createImageModelSwitchNoticeDismissed
        case .createImageUnavailable: .createImageUnavailable
        case .createImageSubmittedWithUnsupportedModel: .createImageSubmittedWithUnsupportedModel
        case .submittedWithTabs,
                .tabAttachmentRemoved,
                .tabPickerShown,
                .tabChosen,
                .tabPickerCanceled,
                .tabReadFailed,
                .pageContextErrorShown,
                .tabFileHiddenByModel,
                .customizeResponsesOpened,
                .subscriptionUpsellShown,
                .gatedRowClick,
                .subscriptionUpsellTriggered:
            nil
        }
    }
}
