//
//  AIChatOmnibarUsageCardLayoutTests.swift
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

import AIChat
import AppKit
import Combine
import FeatureFlags_macOS
@_spi(Testing) import Persistence
import PrivacyConfig
import PrivacyConfigTestsUtils
@_spi(Testing) @testable import Subscription
import XCTest
@testable import DuckDuckGo_Privacy_Browser

/// The band the host reserves for the card and the card itself must agree from the first open: the
/// Terms of Service disclaimer is required before anything else ever resolves the card.
@MainActor
final class AIChatOmnibarUsageCardLayoutTests: XCTestCase {

    private let bandHeight = AIChatUsageWarningCardView.Constants.contentHeight

    func testWhenTheDisclaimerIsRequiredFromLoadThenTheReservedBandShowsTheCard() {
        let container = loadContainer(requiresTermsOfService: true)

        XCTAssertEqual(container.usageWarningBandHeight, bandHeight)
        XCTAssertEqual(usageWarningCard(in: container.view)?.isHidden, false)
        XCTAssertEqual(exposedBand(in: container), bandHeight, accuracy: 0.5,
                       "The panel still covers the band it reserved for the card")
    }

    func testWhenNothingRequiresTheCardThenNoBandIsReserved() {
        let container = loadContainer(requiresTermsOfService: false)

        XCTAssertEqual(container.usageWarningBandHeight, 0)
        XCTAssertEqual(usageWarningCard(in: container.view)?.isHidden, true)
        XCTAssertEqual(exposedBand(in: container), 0, accuracy: 0.5)
    }

    // MARK: - Send button

    func testWhenTheDisclaimerShowsOnAnEmptyInputThenSendIsADisabledAskUntilTyping() throws {
        let container = loadContainer(requiresTermsOfService: true)
        let sendButton = try XCTUnwrap(submitButton(in: container.view))

        XCTAssertEqual(sendButton.title, UserText.aiChatAskButtonTitle, "Ask stands in for the voice button")
        XCTAssertFalse(sendButton.isEnabled)

        container.omnibarController.updateText("best places to visit in japan")
        drainMainQueue()

        XCTAssertEqual(sendButton.title, UserText.aiChatAskButtonTitle)
        XCTAssertTrue(sendButton.isEnabled)
    }

    func testWhenNoDisclaimerShowsOnAnEmptyInputThenSendIsTheVoiceButton() throws {
        let container = loadContainer(requiresTermsOfService: false)
        let sendButton = try XCTUnwrap(submitButton(in: container.view))

        XCTAssertEqual(sendButton.title, "")
        XCTAssertNotNil(sendButton.image)
        XCTAssertTrue(sendButton.isEnabled)
    }

    // MARK: - Prompt limit

    func testWhenPastedTextTurnsOffWithATypedPromptOverTheLimitThenTheErrorGoesAndSendIsEnabled() throws {
        let featureFlagger = MockFeatureFlagger()
        featureFlagger.featuresStub[FeatureFlag.aiChatPasteText.rawValue] = true
        let container = loadContainer(requiresTermsOfService: false, featureFlagger: featureFlagger)
        let sendButton = try XCTUnwrap(submitButton(in: container.view))
        let card = try XCTUnwrap(usageWarningCard(in: container.view))
        container.omnibarController.updateText(String(repeating: "b", count: 16_001))
        drainMainQueue()
        XCTAssertFalse(sendButton.isEnabled)
        XCTAssertFalse(card.isHidden)

        featureFlagger.featuresStub[FeatureFlag.aiChatPasteText.rawValue] = false
        featureFlagger.triggerUpdate()
        drainMainQueue()

        XCTAssertTrue(sendButton.isEnabled)
        XCTAssertTrue(card.isHidden)
    }

    func testWhenThePanelIsTornDownOverTheLimitThenTheClearedTextDoesNotShowTheLauncherPromoAgain() throws {
        var shownCount = 0
        let featureFlagger = MockFeatureFlagger(featuresStub: [FeatureFlag.aiChatLauncherPromo.rawValue: true,
                                                               FeatureFlag.aiChatPasteText.rawValue: true])
        let aiChatConfig = MockAIChatConfig()
        aiChatConfig.shouldDisplayAnyAIChatFeature = true
        let promo = DuckAiLauncherPromo(
            featureFlagger: featureFlagger,
            preferences: PromptBarPreferences(persistor: PromptBarPreferencesUserDefaultsPersistor(keyValueStore: MockKeyValueFileStore()),
                                              aiChatMenuConfiguration: aiChatConfig),
            chatCountPublisher: Just(5).eraseToAnyPublisher(),
            keyValueStore: MockKeyValueFileStore(),
            firePixel: { if case .promoShown = $0 { shownCount += 1 } })
        drainMainQueue()
        let container = loadContainer(requiresTermsOfService: false, featureFlagger: featureFlagger, launcherPromo: promo)
        container.omnibarController.updateText(String(repeating: "b", count: 16_001))
        drainMainQueue()
        let shownBeforeTeardown = shownCount

        container.cleanup()
        drainMainQueue()

        XCTAssertEqual(shownCount, shownBeforeTeardown)
    }

    // MARK: - Attachment errors

    func testWhenPasteTextIsOnThenARejectionShowsInTheNoticeAreaNotTheLabelAndClearsAfterItsLifetime() throws {
        let container = loadContainer(requiresTermsOfService: false, featureFlagger: pasteTextFlagger())
        container.temporaryAttachmentErrorLifetime = 1
        let card = try XCTUnwrap(usageWarningCard(in: container.view))

        container.omnibarController.onAttachmentValidationFailed?("Too big")
        drainMainQueue()

        XCTAssertEqual(visibleTexts(in: card), ["Too big"])
        XCTAssertFalse(card.isHidden)
        XCTAssertTrue(attachmentsErrorLabel(in: container.view)?.isHidden ?? true)

        let expired = expectation(description: "lifetime elapsed")
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) { expired.fulfill() }
        wait(for: [expired], timeout: 5)

        XCTAssertTrue(card.isHidden)
    }

    func testWhenPasteTextIsOnThenARejectionNeverReplacesTheTermsOfService() throws {
        let container = loadContainer(requiresTermsOfService: true, featureFlagger: pasteTextFlagger())
        let card = try XCTUnwrap(usageWarningCard(in: container.view))

        container.omnibarController.onAttachmentValidationFailed?("Too big")
        drainMainQueue()

        XCTAssertTrue(card.isShowingTermsOfService)
    }

    func testWhenPasteTextIsOnThenAnOverCapCountReplacesTheTermsOfServiceUntilFixed() throws {
        let container = loadContainer(requiresTermsOfService: true, featureFlagger: pasteTextFlagger())
        let card = try XCTUnwrap(usageWarningCard(in: container.view))
        let tabs = (0...AIChatOmnibarController.maxTabAttachments).map { _ in AIChatTabAttachment(id: UUID().uuidString, title: "Tab", url: URL(string: "https://example.com")!, favicon: nil) }
        container.omnibarController.persistTabAttachmentsToActiveTab(tabs)
        drainMainQueue()

        XCTAssertFalse(card.isShowingTermsOfService)
        XCTAssertEqual(visibleTexts(in: card), [UserText.aiChatAttachmentTabCountLimit(maxTabs: AIChatOmnibarController.maxTabAttachments)])
        XCTAssertTrue(attachmentsErrorLabel(in: container.view)?.isHidden ?? true)

        container.omnibarController.persistTabAttachmentsToActiveTab(Array(tabs.dropLast()))
        drainMainQueue()

        XCTAssertTrue(card.isShowingTermsOfService)
    }

    func testWhenAPickedPageIsTooLargeThenTheFileTooLargeErrorShowsUntilItsLifetimeEndsAndSendStaysEnabled() throws {
        let container = loadContainer(requiresTermsOfService: false, featureFlagger: pasteTextFlagger())
        container.temporaryAttachmentErrorLifetime = 1
        let card = try XCTUnwrap(usageWarningCard(in: container.view))
        let sendButton = try XCTUnwrap(submitButton(in: container.view))
        container.omnibarController.updateText("summarize")

        container.omnibarController.onTabReadFinished?(.tooLarge)
        drainMainQueue()

        XCTAssertEqual(visibleTexts(in: card), ["This file is too large. The maximum file size is 30MB."])
        XCTAssertFalse(card.isHidden)
        XCTAssertTrue(sendButton.isEnabled)

        let pastTemporaryLifetime = expectation(description: "temporary error lifetime elapsed")
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) { pastTemporaryLifetime.fulfill() }
        wait(for: [pastTemporaryLifetime], timeout: 5)

        XCTAssertTrue(card.isHidden)
    }

    func testWhenAPickedPageIsTooLargeThenALaterPickThatReadsFineClearsTheError() throws {
        let container = loadContainer(requiresTermsOfService: false, featureFlagger: pasteTextFlagger())
        let card = try XCTUnwrap(usageWarningCard(in: container.view))

        container.omnibarController.onTabReadFinished?(.tooLarge)
        drainMainQueue()
        XCTAssertFalse(card.isHidden)

        container.omnibarController.onTabReadFinished?(nil)
        drainMainQueue()

        XCTAssertTrue(card.isHidden)
    }

    func testWhenAPickedPageIsTooLargeThenAnOverCapCountStillShows() throws {
        let container = loadContainer(requiresTermsOfService: false, featureFlagger: pasteTextFlagger())
        let card = try XCTUnwrap(usageWarningCard(in: container.view))
        let tabs = (0...AIChatOmnibarController.maxTabAttachments).map { _ in AIChatTabAttachment(id: UUID().uuidString, title: "Tab", url: URL(string: "https://example.com")!, favicon: nil) }
        container.omnibarController.persistTabAttachmentsToActiveTab(tabs)

        container.omnibarController.onTabReadFinished?(.tooLarge)
        drainMainQueue()

        XCTAssertEqual(visibleTexts(in: card), [UserText.aiChatAttachmentTabCountLimit(maxTabs: AIChatOmnibarController.maxTabAttachments)])
    }

    func testWhenTheTermsOfServiceAreRequiredThenTheFileTooLargeErrorDoesNotReplaceThem() throws {
        let container = loadContainer(requiresTermsOfService: true, featureFlagger: pasteTextFlagger())
        let card = try XCTUnwrap(usageWarningCard(in: container.view))

        container.omnibarController.onTabReadFinished?(.tooLarge)
        drainMainQueue()

        XCTAssertTrue(card.isShowingTermsOfService)
    }

    func testWhenTheTermsOfServiceAreRequiredThenTheFileTooLargeErrorShowsUnderThemAndExpires() throws {
        let featureFlagger = pasteTextFlagger()
        featureFlagger.featuresStub[FeatureFlag.aiChatPageContextErrors.rawValue] = true
        let container = loadContainer(requiresTermsOfService: true, featureFlagger: featureFlagger)
        container.temporaryAttachmentErrorLifetime = 1
        let card = try XCTUnwrap(usageWarningCard(in: container.view))

        container.omnibarController.onTabReadFinished?(.tooLarge)
        drainMainQueue()

        XCTAssertTrue(card.isShowingTermsOfService)
        XCTAssertTrue(stackedText(in: card).contains("This file is too large. The maximum file size is 30MB."))

        let expired = expectation(description: "lifetime elapsed")
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) { expired.fulfill() }
        wait(for: [expired], timeout: 5)

        XCTAssertFalse(stackedText(in: card).contains("This file is too large. The maximum file size is 30MB."))
    }

    func testWhenPageContextErrorsTurnOffThenTheFileTooLargeErrorClears() throws {
        let featureFlagger = pasteTextFlagger()
        featureFlagger.featuresStub[FeatureFlag.aiChatPageContextErrors.rawValue] = true
        let container = loadContainer(requiresTermsOfService: false, featureFlagger: featureFlagger)
        let card = try XCTUnwrap(usageWarningCard(in: container.view))
        container.omnibarController.onTabReadFinished?(.tooLarge)
        drainMainQueue()
        XCTAssertFalse(card.isHidden)

        featureFlagger.featuresStub[FeatureFlag.aiChatPageContextErrors.rawValue] = false
        featureFlagger.triggerUpdate()
        drainMainQueue()

        XCTAssertTrue(card.isHidden)
    }

    func testWhenAPickedPageCannotBeReadThenTheUnreadableErrorShows() throws {
        let container = loadContainer(requiresTermsOfService: false, featureFlagger: pasteTextFlagger())
        let card = try XCTUnwrap(usageWarningCard(in: container.view))

        container.omnibarController.onTabReadFinished?(.unreadable(.timeout))
        drainMainQueue()

        XCTAssertEqual(visibleTexts(in: card), ["This page can't be read. Try adding it again."])
    }

    func testWhenPasteTextIsOffThenARejectionKeepsShowingInTheLabelAboveTheChips() throws {
        let container = loadContainer(requiresTermsOfService: false)
        let card = try XCTUnwrap(usageWarningCard(in: container.view))

        container.omnibarController.onAttachmentValidationFailed?("Too big")
        drainMainQueue()

        XCTAssertEqual(attachmentsErrorLabel(in: container.view)?.isHidden, false)
        XCTAssertEqual(attachmentsErrorLabel(in: container.view)?.stringValue, "Too big")
        XCTAssertTrue(card.isHidden)
    }

    func testWhenPasteTextTurnsOnWithARejectionShownThenItMovesFromTheLabelToTheNoticeArea() throws {
        let featureFlagger = MockFeatureFlagger()
        let container = loadContainer(requiresTermsOfService: false, featureFlagger: featureFlagger)
        let card = try XCTUnwrap(usageWarningCard(in: container.view))
        container.omnibarController.onAttachmentValidationFailed?("Too big")
        drainMainQueue()
        XCTAssertEqual(attachmentsErrorLabel(in: container.view)?.isHidden, false)

        featureFlagger.featuresStub[FeatureFlag.aiChatPasteText.rawValue] = true
        featureFlagger.triggerUpdate()
        drainMainQueue()

        XCTAssertTrue(attachmentsErrorLabel(in: container.view)?.isHidden ?? true)
        XCTAssertEqual(visibleTexts(in: card), ["Too big"])
    }

    func testWhenPasteTextTurnsOnWithThePageTooLargeErrorShownThenTheErrorStillExpires() throws {
        let featureFlagger = MockFeatureFlagger(featuresStub: [FeatureFlag.aiChatPageContextErrors.rawValue: true])
        let container = loadContainer(requiresTermsOfService: false, featureFlagger: featureFlagger)
        container.temporaryAttachmentErrorLifetime = 1
        let card = try XCTUnwrap(usageWarningCard(in: container.view))
        container.omnibarController.onTabReadFinished?(.tooLarge)
        drainMainQueue()

        featureFlagger.featuresStub[FeatureFlag.aiChatPasteText.rawValue] = true
        featureFlagger.triggerUpdate()
        drainMainQueue()
        XCTAssertFalse(card.isHidden)

        let pastTemporaryLifetime = expectation(description: "temporary error lifetime elapsed")
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) { pastTemporaryLifetime.fulfill() }
        wait(for: [pastTemporaryLifetime], timeout: 5)

        XCTAssertTrue(card.isHidden)
    }

    func testWhenAnUnrelatedFlagUpdatesWhileThePageTooLargeErrorShowsThenItsDeadlineIsKept() throws {
        let featureFlagger = pasteTextFlagger()
        featureFlagger.featuresStub[FeatureFlag.aiChatPageContextErrors.rawValue] = true
        let container = loadContainer(requiresTermsOfService: false, featureFlagger: featureFlagger)
        container.temporaryAttachmentErrorLifetime = 2
        let card = try XCTUnwrap(usageWarningCard(in: container.view))
        container.omnibarController.onTabReadFinished?(.tooLarge)
        drainMainQueue()

        let midLifetime = expectation(description: "half the lifetime elapsed")
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { midLifetime.fulfill() }
        wait(for: [midLifetime], timeout: 5)
        featureFlagger.triggerUpdate()
        drainMainQueue()
        XCTAssertFalse(card.isHidden)

        let pastOriginalDeadline = expectation(description: "original deadline passed")
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.3) { pastOriginalDeadline.fulfill() }
        wait(for: [pastOriginalDeadline], timeout: 5)

        XCTAssertTrue(card.isHidden)
    }

    func testWhenThePromptIsOverTheLimitThenARejectionCoversItUntilItExpiresAndNeverCoversTheTermsOfService() throws {
        let container = loadContainer(requiresTermsOfService: false, featureFlagger: pasteTextFlagger())
        container.temporaryAttachmentErrorLifetime = 1
        let card = try XCTUnwrap(usageWarningCard(in: container.view))
        container.omnibarController.updateText(String(repeating: "b", count: 16_001))
        drainMainQueue()
        let overLimitTexts = visibleTexts(in: card)
        XCTAssertFalse(overLimitTexts.isEmpty)

        container.omnibarController.onAttachmentValidationFailed?("Too big")
        drainMainQueue()
        XCTAssertEqual(visibleTexts(in: card), ["Too big"])

        let expired = expectation(description: "lifetime elapsed")
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) { expired.fulfill() }
        wait(for: [expired], timeout: 5)
        XCTAssertEqual(visibleTexts(in: card), overLimitTexts)

        let tosContainer = loadContainer(requiresTermsOfService: true, featureFlagger: pasteTextFlagger())
        let tosCard = try XCTUnwrap(usageWarningCard(in: tosContainer.view))
        tosContainer.omnibarController.updateText(String(repeating: "b", count: 16_001))
        tosContainer.omnibarController.onAttachmentValidationFailed?("Too big")
        drainMainQueue()
        XCTAssertNotEqual(visibleTexts(in: tosCard), ["Too big"])
    }

    private func pasteTextFlagger() -> MockFeatureFlagger {
        let featureFlagger = MockFeatureFlagger()
        featureFlagger.featuresStub[FeatureFlag.aiChatPasteText.rawValue] = true
        return featureFlagger
    }

    private func stackedText(in card: AIChatUsageWarningCardView) -> String {
        card.subviews.filter { !$0.isHidden }.compactMap { ($0 as? NSTextView)?.string }.joined(separator: "\n")
    }

    private func visibleTexts(in card: AIChatUsageWarningCardView) -> [String] {
        card.subviews.filter { !$0.isHidden }.compactMap { ($0 as? NSTextField)?.stringValue }
    }

    /// The label above the chips: the only text field outside the card showing the message.
    private func attachmentsErrorLabel(in view: NSView) -> NSTextField? {
        var found: NSTextField?
        func walk(_ v: NSView) {
            if v is AIChatUsageWarningCardView { return }
            if let field = v as? NSTextField, field.textColor == .systemRed { found = field }
            v.subviews.forEach(walk)
        }
        walk(view)
        return found
    }

    // MARK: - Assembly

    // MARK: - Page error pixel

    func testWhenAPageErrorIsVisibleThenItIsReportedOnceWithTheFailedTabCounted() {
        let pixels = RecordingPromptPixelHandler()
        let container = loadContainer(requiresTermsOfService: false, featureFlagger: pasteTextFlagger(), pixelHandler: pixels)
        container.omnibarController.persistTabAttachmentsToActiveTab([Self.attachedTab])

        container.omnibarController.onTabReadFinished?(.unreadable(.timeout))
        drainMainQueue()
        container.omnibarController.onPendingTabPicksChanged?()
        drainMainQueue()

        XCTAssertEqual(pixels.events, [.pageContextErrorShown(error: .cantReadPage, reason: "timeout", tabCount: 2)])
    }

    func testWhenAPageErrorRepeatsWhileItsLineIsUpThenEachFailureIsReported() {
        let pixels = RecordingPromptPixelHandler()
        let container = loadContainer(requiresTermsOfService: false, featureFlagger: pasteTextFlagger(), pixelHandler: pixels)

        container.omnibarController.onTabReadFinished?(.unreadable(.emptyContent))
        container.omnibarController.onTabReadFinished?(.unreadable(.emptyContent))

        XCTAssertEqual(pixels.events.count, 2)
    }

    func testWhenFilesBecomeHiddenThenEachNewOneIsReportedOnce() {
        let pixels = RecordingPromptPixelHandler()
        let container = loadContainer(requiresTermsOfService: false, featureFlagger: pasteTextFlagger(), pixelHandler: pixels)
        let tab = AIChatPanelAttachment.tab(Self.attachedTab)
        let file = AIChatPanelAttachment.file(AIChatFileAttachment(data: Data(), fileName: "a.pdf", mimeType: "application/pdf"))
        let image = AIChatPanelAttachment.image(AIChatImageAttachment(image: NSImage(), fileName: "i.png"))

        container.reportNewlyHiddenFiles([tab, file, image], previouslyHidden: [], tabCount: 1)
        container.reportNewlyHiddenFiles([tab, file], previouslyHidden: [tab.attachmentId, file.attachmentId], tabCount: 1)

        XCTAssertEqual(pixels.events, [.pageContextErrorShown(error: .unsupportedType, reason: nil, tabCount: 1), .fileValidationFailed(reason: "unsupported_type")])
    }

    func testWhenARejectedPdfErrorIsVisibleThenNoPageErrorIsReported() {
        let pixels = RecordingPromptPixelHandler()
        let container = loadContainer(requiresTermsOfService: false, featureFlagger: pasteTextFlagger(), pixelHandler: pixels)

        container.omnibarController.onTabReadFinished?(.invalidFile(.init(reason: .encrypted, message: "Encrypted")))
        drainMainQueue()

        XCTAssertEqual(pixels.events, [])
    }

    func testWhenAPdfIsTooLargeThenTheFileTooLargeErrorIsReported() {
        let pixels = RecordingPromptPixelHandler()
        let container = loadContainer(requiresTermsOfService: false, featureFlagger: pasteTextFlagger(), pixelHandler: pixels)

        container.omnibarController.onTabReadFinished?(.tooLarge)

        XCTAssertEqual(pixels.events, [.pageContextErrorShown(error: .fileTooLarge, reason: "document_too_large", tabCount: 1)])
    }

    func testWhenAPersistentAndATemporaryPageErrorAreStagedThenBothAreReported() {
        let pixels = RecordingPromptPixelHandler()
        let container = loadContainer(requiresTermsOfService: false, featureFlagger: pasteTextFlagger(), pixelHandler: pixels)

        container.omnibarController.onTabReadFinished?(.tooLarge)
        container.omnibarController.onTabReadFinished?(.unreadable(.timeout))

        XCTAssertEqual(pixels.events, [.pageContextErrorShown(error: .fileTooLarge, reason: "document_too_large", tabCount: 1),
                                       .pageContextErrorShown(error: .cantReadPage, reason: "timeout", tabCount: 1)])
    }

    func testWhenPasteTextIsOffThenAPageErrorShownInTheLabelIsReported() throws {
        let pixels = RecordingPromptPixelHandler()
        let featureFlagger = pasteTextFlagger()
        featureFlagger.featuresStub[FeatureFlag.aiChatPasteText.rawValue] = false
        let container = loadContainer(requiresTermsOfService: false, featureFlagger: featureFlagger, pixelHandler: pixels)

        container.omnibarController.onTabReadFinished?(.unreadable(.emptyContent))

        XCTAssertEqual(attachmentsErrorLabel(in: container.view)?.isHidden, false)
        XCTAssertEqual(pixels.events, [.pageContextErrorShown(error: .cantReadPage, reason: "empty_content", tabCount: 1)])
    }

    func testWhenTheTermsOfServiceCoverTheCardThenNoPageErrorIsReported() {
        let pixels = RecordingPromptPixelHandler()
        let container = loadContainer(requiresTermsOfService: true, featureFlagger: pasteTextFlagger(), pixelHandler: pixels)

        container.omnibarController.onTabReadFinished?(.unreadable(.timeout))
        drainMainQueue()

        XCTAssertEqual(pixels.events, [])
    }

    func testWhenTheReadSucceedsAfterAHiddenErrorThenNothingIsReported() {
        let pixels = RecordingPromptPixelHandler()
        let container = loadContainer(requiresTermsOfService: true, featureFlagger: pasteTextFlagger(), pixelHandler: pixels)
        container.omnibarController.onTabReadFinished?(.tooLarge)

        container.omnibarController.onTabReadFinished?(nil)
        container.omnibarController.onPendingTabPicksChanged?()
        drainMainQueue()

        XCTAssertEqual(pixels.events, [])
    }

    func testWhenThePageErrorShowsInTheLauncherPopupThenNothingIsReported() {
        let pixels = RecordingPromptPixelHandler()
        let container = loadContainer(requiresTermsOfService: false, featureFlagger: pasteTextFlagger(), surface: .promptBar, pixelHandler: pixels)

        container.omnibarController.onTabReadFinished?(.unreadable(.timeout))
        drainMainQueue()

        XCTAssertEqual(pixels.events, [])
    }

    private static let attachedTab = AIChatTabAttachment(id: "tab-1", title: "One", url: URL(string: "https://one.example")!, favicon: nil)

    private func loadContainer(requiresTermsOfService: Bool,
                               featureFlagger: MockFeatureFlagger = MockFeatureFlagger(),
                               launcherPromo: DuckAiLauncherPromo? = nil,
                               surface: DuckAIPromptSurface = .addressBar,
                               pixelHandler: DuckAIPromptPixelFiring = AddressBarPromptPixelHandler()) -> AIChatOmnibarContainerViewController {
        featureFlagger.featuresStub[FeatureFlag.aiChatNativeTermsOfService.rawValue] = requiresTermsOfService
        let appearancePreferences = AppearancePreferences(
            persistor: AppearancePreferencesPersistorMock(),
            privacyConfigurationManager: MockPrivacyConfigurationManager(),
            featureFlagger: featureFlagger,
            aiChatMenuConfig: MockAIChatConfig()
        )
        let themeManager = ThemeManager(appearancePreferences: appearancePreferences)
        let omnibarController = AIChatOmnibarController(
            aiChatTabOpener: MockAIChatTabOpener(),
            surface: surface,
            draftSource: StaticPromptDraftSource(store: EphemeralPromptDraftStore()),
            origin: nil,
            pixelHandler: pixelHandler,
            featureFlagger: featureFlagger,
            modelsService: StubAIChatModelsService(),
            subscriptionManager: SubscriptionManagerMock(),
            subscriptionUpsellPresenter: StubSubscriptionUpsellPresenter(),
            termsOfServiceStore: DuckAiTermsOfServiceStore(keyValueStore: MockKeyValueStore())
        )
        let container = AIChatOmnibarContainerViewController(themeManager: themeManager,
                                                             omnibarController: omnibarController,
                                                             duckAiNativeStorageHandler: nil,
                                                             burnerMode: .regular,
                                                             launcherPromo: launcherPromo)
        container.view.frame = NSRect(x: 0, y: 0, width: 600, height: 200)

        // The panel subscribes on the main queue, so its first resolve lands after `viewDidLoad`.
        drainMainQueue()

        container.view.layoutSubtreeIfNeeded()
        return container
    }

    private func drainMainQueue() {
        let settled = expectation(description: "main queue drained")
        DispatchQueue.main.async { settled.fulfill() }
        wait(for: [settled], timeout: 5)
    }

    private func submitButton(in view: NSView) -> AIChatSubmitButton? {
        if let button = view as? AIChatSubmitButton { return button }
        return view.subviews.lazy.compactMap { self.submitButton(in: $0) }.first
    }

    private func usageWarningCard(in view: NSView) -> AIChatUsageWarningCardView? {
        view.subviews.compactMap { $0 as? AIChatUsageWarningCardView }.first
    }

    /// How far the panel's chrome stops short of the bottom, which is where the card shows.
    private func exposedBand(in container: AIChatOmnibarContainerViewController) -> CGFloat {
        guard let panel = container.view.subviews.compactMap({ $0 as? MouseBlockingBackgroundView }).first else {
            XCTFail("No panel background")
            return -1
        }
        return container.view.bounds.height - panel.frame.height
    }
}

// MARK: - Stubs

private struct StubAIChatModelsService: AIChatModelsProviding {
    func fetchModels() async throws -> AIChatModelsResponse {
        AIChatModelsResponse(models: [])
    }
}

@MainActor
private struct StubSubscriptionUpsellPresenter: AIChatOmnibarSubscriptionUpselling {
    func routeGatedSelection(requiredTier: AIChatModelPublicAccessTier,
                             userTier: AIChatUserTier,
                             origin: SubscriptionFunnelOrigin) -> Bool { false }
    func presentSubscriptionActivation() {}
}

private final class RecordingPromptPixelHandler: DuckAIPromptPixelFiring {
    private(set) var events: [DuckAIPromptPixelEvent] = []

    func fire(_ event: DuckAIPromptPixelEvent) {
        events.append(event)
    }
}
