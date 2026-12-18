//
//  DuckAIPromptPixelFiringTests.swift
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

import PixelKit
import XCTest
@testable import DuckDuckGo_Privacy_Browser

final class DuckAIPromptPixelFiringTests: XCTestCase {

    private static let sampleNewChatModel = DuckAINewChatModelPixelParameters(sentModelId: "terra", sentReasoningEffort: "none", isModelPicked: true, pickedReasoningEffort: nil, newChatDefault: nil)

    /// Add a row whenever a case is added: associated values rule out `CaseIterable`, so nothing
    /// makes a gap here fail to compile.
    private static let addressBarMapping: [(event: DuckAIPromptPixelEvent, pixel: AIChatPixel?)] = [
        (.promptSubmitted(newChatModel: nil), .aiChatAddressBarAIChatSubmitPrompt(newChatModel: nil)),
        (.promptSubmitted(newChatModel: sampleNewChatModel), .aiChatAddressBarAIChatSubmitPrompt(newChatModel: sampleNewChatModel)),
        (.urlSubmitted, .aiChatAddressBarAIChatSubmitURL),
        (.imageGenerationSubmitted, .aiChatAddressBarImageGenerationSubmitted),
        (.webSearchSubmitted, .aiChatAddressBarWebSearchSubmitted),
        (.submittedWithImages(count: 2), .aiChatAddressBarSubmitWithImage(imageCount: 2)),
        (.submittedWithFiles(count: 3), .aiChatAddressBarSubmitWithFiles(fileCount: 3)),
        (.submittedWithTabs(count: 4), .aiChatAddressBarSubmitWithTabs(tabCount: 4)),
        (.imageGenerationActivated, .aiChatAddressBarImageGenerationActivated),
        (.imageGenerationDeactivated, .aiChatAddressBarImageGenerationDeactivated),
        (.webSearchActivated, .aiChatAddressBarWebSearchActivated),
        (.webSearchDeactivated, .aiChatAddressBarWebSearchDeactivated),
        (.customizeResponsesOpened, .aiChatAddressBarCustomizeResponsesOpened),
        (.imageAttached(source: .file), .aiChatAddressBarImageAttached(source: .file)),
        (.imageAttached(source: .screenshot), .aiChatAddressBarImageAttached(source: .screenshot)),
        (.imageRemoved(source: .drop), .aiChatAddressBarImageRemoved(source: .drop)),
        (.screenshotTaken(kind: .window), .aiChatAddressBarScreenshotTaken(kind: .window)),
        (.screenshotRemoved, .aiChatAddressBarScreenshotRemoved),
        (.screenshotFailed(reason: .unavailable), .aiChatAddressBarScreenshotFailed(reason: .unavailable)),
        (.fileAttached, .aiChatAddressBarFileAttached),
        (.fileRemoved, .aiChatAddressBarFileRemoved),
        (.pastedTextAttached, .aiChatAddressBarPastedTextAttached),
        (.pastedTextRemoved, .aiChatAddressBarPastedTextRemoved),
        (.pastedTextEdited, .aiChatAddressBarPastedTextEdited),
        (.pastedTextDialogOpened, .aiChatAddressBarPastedTextDialogOpened),
        (.submittedWithPastedText(count: 2), .aiChatAddressBarSubmitWithPastedText(pastedTextCount: 2)),
        (.fileValidationFailed(reason: "tooLarge"), .aiChatAddressBarFileValidationFailed(reason: "tooLarge")),
        (.tabAttachmentRemoved, .aiChatAddressBarAttachTabRemoved),
        (.tabPickerShown, .aiChatAddressBarAttachTabsPickerShown),
        (.tabChosen, .aiChatAddressBarAttachTabChosen),
        (.tabPickerCanceled, .aiChatAddressBarAttachPickerCanceled),
        (.modelSelected, .aiChatAddressBarModelSelected),
        (.reasoningEffortSelected, .aiChatAddressBarReasoningEffortSelected),
        (.modelPickerShown, .aiChatAddressBarModelPickerShown(origin: "funnel_addressbar_macos__modelpicker")),
        (.reasoningPickerShown, .aiChatAddressBarReasoningPickerShown(origin: "funnel_addressbar_macos__reasoningdropdown")),
        (.gatedRowClick(origin: "funnel_addressbar_macos__modelpicker"),
         .aiChatAddressBarGatedRowClick(origin: "funnel_addressbar_macos__modelpicker")),
        (.gatedRowClick(origin: "funnel_addressbar_macos__reasoningdropdown"),
         .aiChatAddressBarGatedRowClick(origin: "funnel_addressbar_macos__reasoningdropdown")),
        (.createImageModelSwitched(fromModelId: "gpt-oss-120b",
                                   toModelId: "gpt-5.4",
                                   fromModelPrivacyPreserving: true),
         .aiChatAddressBarCreateImageModelSwitched(fromModelId: "gpt-oss-120b",
                                                   toModelId: "gpt-5.4",
                                                   fromModelPrivacyPreserving: true)),
        (.createImageModelSwitchNoticeDismissed, .aiChatAddressBarCreateImageModelSwitchNoticeDismissed),
        (.createImageUnavailable, .aiChatAddressBarCreateImageUnavailable),
        (.createImageSubmittedWithUnsupportedModel, .aiChatAddressBarCreateImageSubmittedWithUnsupportedModel),
        (.subscriptionUpsellShown(origin: "funnel_addressbar_macos__modelpicker"),
         .aiChatAddressBarSubscriptionUpsellShown(origin: "funnel_addressbar_macos__modelpicker")),
        (.subscriptionUpsellTriggered(currentTier: "free", requiredTier: "plus", flowType: "modal", origin: "funnel_addressbar_macos__modelpicker"),
         .aiChatAddressBarSubscriptionUpsellTriggered(currentTier: "free", requiredTier: "plus", flowType: "modal",
                                                      origin: "funnel_addressbar_macos__modelpicker")),
        (.voiceChatOpened, nil),
        (.tabReadFailed(reason: .timeout, isDocument: false),
         .aiChatPageContextExtractionFailed(reason: "timeout", trigger: "tab_content", latency: nil, contextType: "markdown")),
        (.tabReadFailed(reason: .documentUnavailable, isDocument: true),
         .aiChatPageContextExtractionFailed(reason: "document_unavailable", trigger: "tab_content", latency: nil, contextType: "pdf")),
        (.pageContextErrorShown(error: .cantReadPage, reason: "timeout", tabCount: 1),
         .aiChatAddressBarPageContextErrorShown(error: .cantReadPage, reason: "timeout", tabCount: 1))
    ]

    /// `nil` where `DuckAIPromptSurface` turns the feature off for the Prompt Bar — page context,
    /// Customize Responses and the subscription upsell. Same rule as above: add a row per case.
    private static let promptBarMapping: [(event: DuckAIPromptPixelEvent, pixel: PromptBarPixel?)] = [
        (.promptSubmitted(newChatModel: nil), .submitPrompt(newChatModel: nil)),
        (.promptSubmitted(newChatModel: sampleNewChatModel), .submitPrompt(newChatModel: sampleNewChatModel)),
        (.urlSubmitted, .submitURL),
        (.imageGenerationSubmitted, .imageGenerationSubmitted),
        (.webSearchSubmitted, .webSearchSubmitted),
        (.submittedWithImages(count: 2), .submitWithImage(imageCount: 2)),
        (.submittedWithFiles(count: 3), .submitWithFiles(fileCount: 3)),
        (.submittedWithTabs(count: 4), nil),
        (.imageGenerationActivated, .imageGenerationActivated),
        (.imageGenerationDeactivated, .imageGenerationDeactivated),
        (.webSearchActivated, .webSearchActivated),
        (.webSearchDeactivated, .webSearchDeactivated),
        (.customizeResponsesOpened, nil),
        (.imageAttached(source: .file), .imageAttached(source: .file)),
        (.imageAttached(source: .screenshot), .imageAttached(source: .screenshot)),
        (.imageRemoved(source: .drop), .imageRemoved(source: .drop)),
        (.screenshotTaken(kind: .selection), .screenshotTaken(kind: .selection)),
        (.screenshotRemoved, .screenshotRemoved),
        (.screenshotFailed(reason: .failed), .screenshotFailed(reason: .failed)),
        (.fileAttached, .fileAttached),
        (.fileRemoved, .fileRemoved),
        (.pastedTextAttached, .pastedTextAttached),
        (.pastedTextRemoved, .pastedTextRemoved),
        (.pastedTextEdited, .pastedTextEdited),
        (.pastedTextDialogOpened, .pastedTextDialogOpened),
        (.submittedWithPastedText(count: 2), .submitWithPastedText(pastedTextCount: 2)),
        (.fileValidationFailed(reason: "tooLarge"), .fileValidationFailed(reason: "tooLarge")),
        (.tabAttachmentRemoved, nil),
        (.tabPickerShown, nil),
        (.tabChosen, nil),
        (.tabPickerCanceled, nil),
        (.modelSelected, .modelSelected),
        (.reasoningEffortSelected, .reasoningEffortSelected),
        (.modelPickerShown, .modelPickerShown(origin: "funnel_promptbar_macos__modelpicker")),
        (.reasoningPickerShown, .reasoningPickerShown(origin: "funnel_promptbar_macos__reasoningdropdown")),
        (.gatedRowClick(origin: "x"), nil),
        (.createImageModelSwitched(fromModelId: "gpt-oss-120b",
                                   toModelId: "gpt-5.4",
                                   fromModelPrivacyPreserving: true),
         .createImageModelSwitched(fromModelId: "gpt-oss-120b",
                                   toModelId: "gpt-5.4",
                                   fromModelPrivacyPreserving: true)),
        (.createImageModelSwitchNoticeDismissed, .createImageModelSwitchNoticeDismissed),
        (.createImageUnavailable, .createImageUnavailable),
        (.createImageSubmittedWithUnsupportedModel, .createImageSubmittedWithUnsupportedModel),
        (.subscriptionUpsellShown(origin: "x"), nil),
        (.subscriptionUpsellTriggered(currentTier: "free", requiredTier: "plus", flowType: "modal", origin: "x"), nil),
        (.voiceChatOpened, .newVoiceChat),
        (.tabReadFailed(reason: .timeout, isDocument: false), nil),
        (.pageContextErrorShown(error: .fileTooLarge, reason: "document_too_large", tabCount: 1), nil)
    ]

    /// Names are asserted as literals because the mapping tables build expected and actual from the
    /// same enum; they have to stay in step with the keys in the pixel definition files.
    private static let pickerImpressionNames: [(AIChatPixel, String)] = [
        (.aiChatAddressBarModelPickerShown(origin: "x"), "aichat_addressbar_model_picker_shown"),
        (.aiChatAddressBarReasoningPickerShown(origin: "x"), "aichat_addressbar_reasoning_picker_shown")
    ]

    private static let gatedRowClickNames: [(AIChatPixel, String)] = [
        (.aiChatAddressBarGatedRowClick(origin: "x"), "aichat_addressbar_gated_row_click"),
        (.aiChatNtpGatedRowClick(origin: "x"), "aichat_ntp_gated_row_click")
    ]

    func testScreenshotPixelNamesAndParameters() {
        let addressBar: [(AIChatPixel, String, [String: String]?)] = [
            (.aiChatAddressBarImageAttached(source: .screenshot), "aichat_addressbar_image_attached", ["source": "screenshot"]),
            (.aiChatAddressBarImageRemoved(source: .drop), "aichat_addressbar_image_removed", ["source": "drop"]),
            (.aiChatAddressBarScreenshotTaken(kind: .screen), "aichat_addressbar_screenshot_taken", ["kind": "screen"]),
            (.aiChatAddressBarScreenshotRemoved, "aichat_addressbar_screenshot_removed", nil),
            (.aiChatAddressBarScreenshotFailed(reason: .unavailable), "aichat_addressbar_screenshot_failed", ["reason": "unavailable"])
        ]
        for (pixel, name, parameters) in addressBar {
            XCTAssertEqual(pixel.name, name)
            XCTAssertEqual(pixel.parameters, parameters, name)
        }

        let promptBar: [(PromptBarPixel, String, [String: String]?)] = [
            (.imageAttached(source: .file), "aichat_promptbar_image_attached", ["source": "file"]),
            (.imageRemoved(source: .screenshot), "aichat_promptbar_image_removed", ["source": "screenshot"]),
            (.screenshotTaken(kind: .window), "aichat_promptbar_screenshot_taken", ["kind": "window"]),
            (.screenshotRemoved, "aichat_promptbar_screenshot_removed", nil),
            (.screenshotFailed(reason: .unavailable), "aichat_promptbar_screenshot_failed", ["reason": "unavailable"])
        ]
        for (pixel, name, parameters) in promptBar {
            XCTAssertEqual(pixel.name, name)
            XCTAssertEqual(pixel.parameters, parameters, name)
        }
    }

    func testPastedTextPixelNamesAndParameters() {
        let addressBar: [(AIChatPixel, String, [String: String]?)] = [
            (.aiChatAddressBarPastedTextAttached, "aichat_addressbar_pasted_text_attached", nil),
            (.aiChatAddressBarPastedTextRemoved, "aichat_addressbar_pasted_text_removed", nil),
            (.aiChatAddressBarPastedTextEdited, "aichat_addressbar_pasted_text_edited", nil),
            (.aiChatAddressBarPastedTextDialogOpened, "aichat_addressbar_pasted_text_dialog_opened", nil),
            (.aiChatAddressBarSubmitWithPastedText(pastedTextCount: 1), "aichat_addressbar_submit_with_pasted_text", ["pasted_text_count": "1"])
        ]
        for (pixel, name, parameters) in addressBar {
            XCTAssertEqual(pixel.name, name)
            XCTAssertEqual(pixel.parameters, parameters, name)
        }

        let promptBar: [(PromptBarPixel, String, [String: String]?)] = [
            (.pastedTextAttached, "aichat_promptbar_pasted_text_attached", nil),
            (.pastedTextRemoved, "aichat_promptbar_pasted_text_removed", nil),
            (.pastedTextEdited, "aichat_promptbar_pasted_text_edited", nil),
            (.pastedTextDialogOpened, "aichat_promptbar_pasted_text_dialog_opened", nil),
            (.submitWithPastedText(pastedTextCount: 1), "aichat_promptbar_submit_with_pasted_text", ["pasted_text_count": "1"])
        ]
        for (pixel, name, parameters) in promptBar {
            XCTAssertEqual(pixel.name, name)
            XCTAssertEqual(pixel.parameters, parameters, name)
        }
    }

    func testPageContextErrorPixelNameAndParameters() {
        let pixel = AIChatPixel.aiChatAddressBarPageContextErrorShown(error: .fileTooLarge, reason: "document_too_large", tabCount: 2)

        XCTAssertEqual(pixel.name, "aichat_addressbar_page_context_error_shown")
        XCTAssertEqual(pixel.parameters, ["error": "file_too_large", "reason": "document_too_large", "tab_count": "some"])
        XCTAssertEqual(AddressBarPromptPixelHandler.frequency(for: .pageContextErrorShown(error: .fileTooLarge, reason: "document_too_large", tabCount: 2)), .dailyAndCount)
    }

    func testNotSupportedInModelPixelHasNoReason() {
        let pixel = AddressBarPromptPixelHandler.addressBarPixel(for: .pageContextErrorShown(error: .unsupportedType, reason: nil, tabCount: 2))

        XCTAssertEqual(pixel?.name, "aichat_addressbar_page_context_error_shown")
        XCTAssertEqual(pixel?.parameters, ["error": "unsupported_type", "tab_count": "some"])
        XCTAssertNil(pixel?.parameters?["reason"])
        XCTAssertEqual(AddressBarPromptPixelHandler.frequency(for: .pageContextErrorShown(error: .unsupportedType, reason: nil, tabCount: 2)), .dailyAndCount)
    }

    func testPageContextErrorTabCountIsBucketed() {
        let buckets = [0: "one", 1: "one", 2: "some", 3: "some", 4: "many", 9: "many"]
        for (count, bucket) in buckets {
            XCTAssertEqual(AIChatPixel.aiChatAddressBarPageContextErrorShown(error: .cantReadPage, reason: "r", tabCount: count).parameters, ["error": "cant_read_page", "reason": "r", "tab_count": bucket], "\(count)")
        }
    }

    func testReadFailuresMapToTheWindowsErrorAndReasonValues() {
        let expected: [(AIChatTabReadFailure, String, String)] = [
            (.unreadable(.timeout), "cant_read_page", "timeout"),
            (.unreadable(.emptyContent), "cant_read_page", "empty_content"),
            (.unreadable(.deserializeFailed), "cant_read_page", "deserialize_failed"),
            (.unreadable(.scriptError), "cant_read_page", "deserialize_failed"),
            (.unreadable(.noWebView), "cant_read_page", "no_webview"),
            (.unreadable(.tabEvicted), "cant_read_page", "tab_evicted"),
            (.unreadable(.documentUnavailable), "cant_read_page", "document_unavailable"),
            (.unreadable(.navigationFailed), "cant_read_page", "navigation_failed"),
            (.tooLarge, "file_too_large", "document_too_large")
        ]
        for (failure, error, reason) in expected {
            XCTAssertEqual(failure.pageErrorPixel?.error.rawValue, error, "\(failure)")
            XCTAssertEqual(failure.pageErrorPixel?.reason, reason, "\(failure)")
        }
    }

    func testInvalidTabPDFHasNoPageErrorPixelValues() {
        let failure = AIChatTabReadFailure.invalidFile(.init(reason: .encrypted, message: ""))
        XCTAssertNil(failure.pageErrorPixel)
    }

    func testPastedTextCountIsBucketed() {
        let buckets = [0: "1", 1: "1", 2: "2-3", 3: "2-3", 4: "4+", 9: "4+"]
        for (count, bucket) in buckets {
            XCTAssertEqual(AIChatPastedTextCountBucket(count: count).rawValue, bucket, "\(count)")
            XCTAssertEqual(AIChatPixel.aiChatAddressBarSubmitWithPastedText(pastedTextCount: count).parameters, ["pasted_text_count": bucket])
            XCTAssertEqual(PromptBarPixel.submitWithPastedText(pastedTextCount: count).parameters, ["pasted_text_count": bucket])
        }
    }

    func testWhenPromptIsSubmittedWithoutNewChatModel_ThenNoModelParametersAreSent() {
        XCTAssertNil(AIChatPixel.aiChatAddressBarAIChatSubmitPrompt(newChatModel: nil).parameters)
        XCTAssertNil(PromptBarPixel.submitPrompt(newChatModel: nil).parameters)
        XCTAssertEqual(NewTabPagePixel.promptSubmitted(hasPastedText: false, newChatModel: nil).parameters, ["has_pasted_text": "false"])
    }

    func testWhenPromptIsSubmittedWithNewChatModel_ThenEverySurfaceSendsTheModelParameters() throws {
        let newChatModel = try XCTUnwrap(DuckAINewChatModelPixelParameters(sentModelId: "luna",
                                                                           sentReasoningEffort: "high",
                                                                           isModelPicked: true,
                                                                           pickedReasoningEffort: "high",
                                                                           newChatDefault: nil))
        let expected = ["model_source": "picked", "model_id": "luna", "reasoning_effort": "high"]

        XCTAssertEqual(AIChatPixel.aiChatAddressBarAIChatSubmitPrompt(newChatModel: newChatModel).parameters, expected)
        XCTAssertEqual(PromptBarPixel.submitPrompt(newChatModel: newChatModel).parameters, expected)
        XCTAssertEqual(NewTabPagePixel.promptSubmitted(hasPastedText: true, newChatModel: newChatModel).parameters,
                       expected.merging(["has_pasted_text": "true"]) { current, _ in current })
    }

    func testPickerImpressionPixelNames() {
        for (pixel, expectedName) in Self.pickerImpressionNames {
            XCTAssertEqual(pixel.name, expectedName)
        }
        XCTAssertEqual(PromptBarPixel.modelPickerShown(origin: "x").name, "aichat_promptbar_model_picker_shown")
        XCTAssertEqual(PromptBarPixel.reasoningPickerShown(origin: "x").name, "aichat_promptbar_reasoning_picker_shown")
        XCTAssertEqual(PromptBarPixel.modelPickerShown(origin: "x").parameters, ["origin": "x"])
    }

    func testGatedRowClickPixelNames() {
        for (pixel, expectedName) in Self.gatedRowClickNames {
            XCTAssertEqual(pixel.name, expectedName)
            XCTAssertEqual(pixel.parameters, ["origin": "x"])
            XCTAssertEqual(pixel.namePrefix, .none)
        }
    }

    func testWhenCreateImagePixelsAreMappedThenNamesAndParametersMatchDefinitions() {
        let modelSwitched = AIChatPixel.aiChatAddressBarCreateImageModelSwitched(
            fromModelId: "gpt-oss-120b",
            toModelId: "gpt-5.4",
            fromModelPrivacyPreserving: true
        )

        XCTAssertEqual(modelSwitched.name, "aichat_addressbar_create_image_model_switched")
        XCTAssertEqual(modelSwitched.parameters, [
            "from_model_id": "gpt-oss-120b",
            "to_model_id": "gpt-5.4",
            "from_model_privacy_preserving": "true",
            "entry_point": "tools_menu"
        ])
        XCTAssertEqual(AIChatPixel.aiChatAddressBarCreateImageModelSwitchNoticeDismissed.name,
                       "aichat_addressbar_create_image_model_switch_notice_dismissed")
        XCTAssertNil(AIChatPixel.aiChatAddressBarCreateImageModelSwitchNoticeDismissed.parameters)
        XCTAssertEqual(AIChatPixel.aiChatAddressBarCreateImageUnavailable.name,
                       "aichat_addressbar_create_image_unavailable")
        XCTAssertNil(AIChatPixel.aiChatAddressBarCreateImageUnavailable.parameters)
        XCTAssertEqual(AIChatPixel.aiChatAddressBarCreateImageSubmittedWithUnsupportedModel.name,
                       "aichat_addressbar_create_image_submitted_with_unsupported_model")
        XCTAssertNil(AIChatPixel.aiChatAddressBarCreateImageSubmittedWithUnsupportedModel.parameters)
    }

    func testWhenCreateImagePixelsAreFiredThenFrequenciesMirrorIOS() {
        XCTAssertEqual(AddressBarPromptPixelHandler.frequency(for: .createImageModelSwitched(
            fromModelId: "from",
            toModelId: "to",
            fromModelPrivacyPreserving: false
        )), .dailyAndCount)
        XCTAssertEqual(AddressBarPromptPixelHandler.frequency(for: .createImageModelSwitchNoticeDismissed), .dailyAndCount)
        XCTAssertEqual(AddressBarPromptPixelHandler.frequency(for: .createImageUnavailable), .daily)
        XCTAssertEqual(AddressBarPromptPixelHandler.frequency(for: .createImageSubmittedWithUnsupportedModel), .dailyAndCount)
        XCTAssertEqual(PromptBarPixelHandler.frequency(for: .createImageModelSwitched(
            fromModelId: "from",
            toModelId: "to",
            fromModelPrivacyPreserving: false
        )), .dailyAndCount)
        XCTAssertEqual(PromptBarPixelHandler.frequency(for: .createImageModelSwitchNoticeDismissed), .dailyAndCount)
        XCTAssertEqual(PromptBarPixelHandler.frequency(for: .createImageUnavailable), .daily)
        XCTAssertEqual(PromptBarPixelHandler.frequency(for: .createImageSubmittedWithUnsupportedModel), .dailyAndCount)
    }

    func testWhenPromptBarCreateImagePixelsAreMappedThenNamesAndParametersMatchDefinitions() {
        let modelSwitched = PromptBarPixel.createImageModelSwitched(
            fromModelId: "gpt-oss-120b",
            toModelId: "gpt-5.4",
            fromModelPrivacyPreserving: true
        )

        XCTAssertEqual(modelSwitched.name, "aichat_promptbar_create_image_model_switched")
        XCTAssertEqual(modelSwitched.parameters, [
            "from_model_id": "gpt-oss-120b",
            "to_model_id": "gpt-5.4",
            "from_model_privacy_preserving": "true",
            "entry_point": "tools_menu"
        ])
        XCTAssertEqual(PromptBarPixel.createImageModelSwitchNoticeDismissed.name,
                       "aichat_promptbar_create_image_model_switch_notice_dismissed")
        XCTAssertNil(PromptBarPixel.createImageModelSwitchNoticeDismissed.parameters)
        XCTAssertEqual(PromptBarPixel.createImageUnavailable.name,
                       "aichat_promptbar_create_image_unavailable")
        XCTAssertNil(PromptBarPixel.createImageUnavailable.parameters)
        XCTAssertEqual(PromptBarPixel.createImageSubmittedWithUnsupportedModel.name,
                       "aichat_promptbar_create_image_submitted_with_unsupported_model")
        XCTAssertNil(PromptBarPixel.createImageSubmittedWithUnsupportedModel.parameters)
    }

    func testWhenAddressBarHandlerMapsAnEvent_ThenItKeepsThePixelItFiredBefore() {
        for (event, expected) in Self.addressBarMapping {
            let mapped = AddressBarPromptPixelHandler.addressBarPixel(for: event)

            XCTAssertEqual(mapped?.name, expected?.name, "Wrong pixel name for \(event)")
            XCTAssertEqual(mapped?.parameters, expected?.parameters, "Wrong pixel parameters for \(event)")
        }
    }

    func testWhenPromptBarHandlerMapsAnEvent_ThenItReportsUnderItsOwnName() {
        for (event, expected) in Self.promptBarMapping {
            let mapped = PromptBarPixelHandler.promptBarPixel(for: event)

            XCTAssertEqual(mapped?.name, expected?.name, "Wrong pixel name for \(event)")
            XCTAssertEqual(mapped?.parameters, expected?.parameters, "Wrong pixel parameters for \(event)")
        }
    }

    /// The two surfaces must never share a name, or the Prompt Bar's numbers fold into the address
    /// bar's and the comparison the prefix exists for becomes impossible.
    func testWhenBothHandlersMapTheSameEvent_ThenTheNamesDiffer() {
        for (event, promptBarPixel) in Self.promptBarMapping {
            guard let promptBarPixel,
                  let addressBarPixel = AddressBarPromptPixelHandler.addressBarPixel(for: event) else { continue }

            XCTAssertNotEqual(promptBarPixel.name, addressBarPixel.name, "Shared pixel name for \(event)")
            XCTAssertTrue(promptBarPixel.name.hasPrefix("aichat_promptbar_"),
                          "\(promptBarPixel.name) is not under the Prompt Bar prefix")
        }
    }

    func testWhenPromptBarHandlerFiresAnUnsupportedEvent_ThenNothingReachesPixelKit() {
        var firedNames: [String] = []
        PixelKit.setUp(dryRun: false,
                       appVersion: "1.0.0",
                       session: "test",
                       defaultHeaders: [:],
                       defaults: UserDefaults()) { name, _, _, _, _, onComplete in
            firedNames.append(name)
            onComplete(true, nil)
        }
        defer { PixelKit.tearDown() }

        let handler = PromptBarPixelHandler()
        for (event, pixel) in Self.promptBarMapping where pixel == nil {
            handler.fire(event)
        }

        XCTAssertTrue(firedNames.isEmpty,
                      "Events the Prompt Bar can't produce must stay silent, but fired: \(firedNames)")
    }
}
