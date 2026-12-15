//
//  DuckAIPromptPixelFiring.swift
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
import AIChat
import PixelKit

/// Raw values match the `source` pixel parameter.
enum AIChatImageAttachmentSource: String {
    case file
    case drop
    case paste
    case screenshot
}

/// How many pasted texts a submitted prompt carried; the raw value is the `pasted_text_count` parameter.
enum AIChatPastedTextCountBucket: String {
    case one = "1"
    case twoToThree = "2-3"
    case fourOrMore = "4+"

    init(count: Int) {
        switch count {
        case ...1: self = .one
        case 2...3: self = .twoToThree
        default: self = .fourOrMore
        }
    }
}

/// Named after the action rather than the pixel, so each surface can report it under its own name.
enum DuckAIPromptPixelEvent: Equatable {
    case promptSubmitted(newChatModel: DuckAINewChatModelPixelParameters?)
    case urlSubmitted
    case imageGenerationSubmitted
    case webSearchSubmitted
    case submittedWithImages(count: Int)
    case submittedWithFiles(count: Int)
    case submittedWithTabs(count: Int)
    case imageGenerationActivated
    case imageGenerationDeactivated
    case webSearchActivated
    case webSearchDeactivated
    case customizeResponsesOpened
    case imageAttached(source: AIChatImageAttachmentSource)
    case imageRemoved(source: AIChatImageAttachmentSource)
    case screenshotTaken(kind: AIChatScreenshotKind)
    case screenshotRemoved
    case screenshotFailed(reason: AIChatScreenshotFailureReason)
    case fileAttached
    case fileRemoved
    case fileValidationFailed(reason: String)
    case pastedTextAttached
    case pastedTextRemoved
    case pastedTextEdited
    case pastedTextDialogOpened
    case submittedWithPastedText(count: Int)
    case tabAttachmentRemoved
    case tabPickerShown
    case tabChosen
    case tabPickerCanceled
    case modelSelected
    case reasoningEffortSelected
    /// A picker opened showing at least one gated row — the funnel impression. Each surface attaches
    /// its own origin, so the event itself carries none.
    case modelPickerShown
    case reasoningPickerShown
    case createImageModelSwitched(fromModelId: String, toModelId: String, fromModelPrivacyPreserving: Bool)
    case createImageModelSwitchNoticeDismissed
    case createImageUnavailable
    case createImageSubmittedWithUnsupportedModel
    /// The native upsell dialog was shown after a gated pick. Carries the origin because it varies
    /// per picker within a surface.
    case subscriptionUpsellShown(origin: String)
    /// A gated picker row was clicked. Carries the origin because it varies per picker within a surface.
    case gatedRowClick(origin: String)
    case subscriptionUpsellTriggered(currentTier: String, requiredTier: String, flowType: String, origin: String)
    case voiceChatOpened
    /// An attach-time tab read failed; `reason` is what the read reported.
    case tabReadFailed(reason: PageContextExtractionOutcome.FailureReason, isDocument: Bool)
    /// The page error for a failed attach-time read is visible. `tabCount` includes the failed tab.
    case pageContextErrorShown(AIChatTabReadFailure, tabCount: Int)
    /// A PDF from an attached tab became hidden because the selected model can't take it. `tabCount` includes that tab.
    case tabFileHiddenByModel(tabCount: Int)
}

protocol DuckAIPromptPixelFiring {
    func fire(_ event: DuckAIPromptPixelEvent)
}

struct AddressBarPromptPixelHandler: DuckAIPromptPixelFiring {

    func fire(_ event: DuckAIPromptPixelEvent) {
        switch event {
        case .voiceChatOpened:
            PixelKit.fire(AIChatPixel.aiChatNewVoiceChatOmnibarNative,
                          frequency: Self.frequency(for: event),
                          includeAppVersionParameter: true)
        default:
            guard let pixel = Self.addressBarPixel(for: event) else { return }
            PixelKit.fire(pixel, frequency: Self.frequency(for: event), includeAppVersionParameter: true)
        }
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

    static func addressBarPixel(for event: DuckAIPromptPixelEvent) -> AIChatPixel? {
        switch event {
        case .promptSubmitted(let newChatModel): .aiChatAddressBarAIChatSubmitPrompt(newChatModel: newChatModel)
        case .urlSubmitted: .aiChatAddressBarAIChatSubmitURL
        case .imageGenerationSubmitted: .aiChatAddressBarImageGenerationSubmitted
        case .webSearchSubmitted: .aiChatAddressBarWebSearchSubmitted
        case .submittedWithImages(let count): .aiChatAddressBarSubmitWithImage(imageCount: count)
        case .submittedWithFiles(let count): .aiChatAddressBarSubmitWithFiles(fileCount: count)
        case .submittedWithTabs(let count): .aiChatAddressBarSubmitWithTabs(tabCount: count)
        case .imageGenerationActivated: .aiChatAddressBarImageGenerationActivated
        case .imageGenerationDeactivated: .aiChatAddressBarImageGenerationDeactivated
        case .webSearchActivated: .aiChatAddressBarWebSearchActivated
        case .webSearchDeactivated: .aiChatAddressBarWebSearchDeactivated
        case .customizeResponsesOpened: .aiChatAddressBarCustomizeResponsesOpened
        case .imageAttached(let source): .aiChatAddressBarImageAttached(source: source)
        case .imageRemoved(let source): .aiChatAddressBarImageRemoved(source: source)
        case .screenshotTaken(let kind): .aiChatAddressBarScreenshotTaken(kind: kind)
        case .screenshotRemoved: .aiChatAddressBarScreenshotRemoved
        case .screenshotFailed(let reason): .aiChatAddressBarScreenshotFailed(reason: reason)
        case .fileAttached: .aiChatAddressBarFileAttached
        case .fileRemoved: .aiChatAddressBarFileRemoved
        case .pastedTextAttached: .aiChatAddressBarPastedTextAttached
        case .pastedTextRemoved: .aiChatAddressBarPastedTextRemoved
        case .pastedTextEdited: .aiChatAddressBarPastedTextEdited
        case .pastedTextDialogOpened: .aiChatAddressBarPastedTextDialogOpened
        case .submittedWithPastedText(let count): .aiChatAddressBarSubmitWithPastedText(pastedTextCount: count)
        case .fileValidationFailed(let reason): .aiChatAddressBarFileValidationFailed(reason: reason)
        case .tabAttachmentRemoved: .aiChatAddressBarAttachTabRemoved
        case .tabPickerShown: .aiChatAddressBarAttachTabsPickerShown
        case .tabChosen: .aiChatAddressBarAttachTabChosen
        case .tabPickerCanceled: .aiChatAddressBarAttachPickerCanceled
        case .modelSelected: .aiChatAddressBarModelSelected
        case .reasoningEffortSelected: .aiChatAddressBarReasoningEffortSelected
        case .modelPickerShown:
            .aiChatAddressBarModelPickerShown(origin: SubscriptionFunnelOrigin.addressBarModelPicker.rawValue)
        case .reasoningPickerShown:
            .aiChatAddressBarReasoningPickerShown(origin: SubscriptionFunnelOrigin.addressBarReasoningDropdown.rawValue)
        case .createImageModelSwitched(let fromModelId, let toModelId, let fromModelPrivacyPreserving):
            .aiChatAddressBarCreateImageModelSwitched(fromModelId: fromModelId,
                                                      toModelId: toModelId,
                                                      fromModelPrivacyPreserving: fromModelPrivacyPreserving)
        case .createImageModelSwitchNoticeDismissed:
            .aiChatAddressBarCreateImageModelSwitchNoticeDismissed
        case .createImageUnavailable:
            .aiChatAddressBarCreateImageUnavailable
        case .createImageSubmittedWithUnsupportedModel:
            .aiChatAddressBarCreateImageSubmittedWithUnsupportedModel
        case .tabReadFailed(let reason, let isDocument):
            .aiChatPageContextExtractionFailed(reason: reason.rawValue,
                                               trigger: PageContextExtractionTrigger.tabContent.rawValue,
                                               latency: nil,
                                               contextType: (isDocument ? PageContextType.pdf : PageContextType.markdown).rawValue)
        case .pageContextErrorShown(let failure, let tabCount):
            if let error = failure.pixelError, let reason = failure.pixelReason {
                .aiChatAddressBarPageContextErrorShown(error: error, reason: reason, tabCount: tabCount)
            } else {
                nil
            }
        case .tabFileHiddenByModel(let tabCount):
            .aiChatAddressBarPageContextErrorShown(error: "unsupported_type", reason: nil, tabCount: tabCount)
        case .subscriptionUpsellShown(let origin):
            .aiChatAddressBarSubscriptionUpsellShown(origin: origin)
        case .gatedRowClick(let origin):
            .aiChatAddressBarGatedRowClick(origin: origin)
        case .subscriptionUpsellTriggered(let currentTier, let requiredTier, let flowType, let origin):
            .aiChatAddressBarSubscriptionUpsellTriggered(currentTier: currentTier,
                                                        requiredTier: requiredTier,
                                                        flowType: flowType,
                                                        origin: origin)
        case .voiceChatOpened: nil
        }
    }
}
