//
//  IPadOmnibarAttachmentControllerTests.swift
//  DuckDuckGo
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
import AppStatistics
import Combine
import DesignResourcesKit
import FeatureFlags_iOS
@_spi(Testing) import PixelKit
@_spi(Testing) import Subscription
import UIKit
import XCTest
@testable import DuckDuckGo

@MainActor
final class IPadOmnibarAttachmentControllerTests: XCTestCase {

    private var sut: IPadOmnibarAttachmentController!
    private var store: UTIModelStore!
    private var strip: UnifiedToggleInputAttachmentsStripView!
    private var preferences: StubAttachmentPreferences!
    private var tabDraft: IPadOmnibarDraft!

    override func setUp() {
        super.setUp()
        preferences = StubAttachmentPreferences()
        store = UTIModelStore(
            modelsService: StubAttachmentModelsService(),
            preferences: preferences,
            subscriptionManager: SubscriptionManagerMock(),
            isUpdatedModelPickerEnabled: false
        )
        // In production the models fetch also returns attachment limits; without them the validator
        // treats the per-turn image allowance as 0, so `canAttachImages` (and the attach menu) is
        // suppressed. Seed limits so availability tests mirror a real, limit-bearing response.
        store.attachmentLimits = makeLimits()
        strip = UnifiedToggleInputAttachmentsStripView()
        sut = IPadOmnibarAttachmentController(store: store)
        sut.attachmentsStripView = strip
    }

    override func tearDown() {
        sut = nil
        store = nil
        strip = nil
        preferences = nil
        tabDraft = nil
        super.tearDown()
    }

    // MARK: - Availability

    func testWhenModelSupportsImageUploadThenAvailableWithMenu() {
        store.models = [makeModel(id: "gpt-5.2", supportsImageUpload: true)]

        XCTAssertTrue(sut.isAttachButtonAvailable)
        XCTAssertTrue(sut.isAttachButtonVisible)
        XCTAssertNotNil(sut.makeMenu())
    }

    func testAttachMenuPixelsFireForTheAddressBar() throws {
        guard #available(iOS 16, *) else { throw XCTSkip("UIAction.performWithSender requires iOS 16") }
        let pixels = PixelKitMock()
        let sut = IPadOmnibarAttachmentController(store: store, pixelFiring: pixels)
        store.models = [makeModel(id: "gpt-5.2", supportsImageUpload: true)]
        let menu = try XCTUnwrap(sut.makeMenu())
        let attachPhoto = try XCTUnwrap(menu.children.compactMap { $0 as? UIAction }
            .first { $0.title == UserText.aiChatAttachmentOptionAttachPhoto })

        // The menu holds the controller weakly; keep it alive through the action.
        withExtendedLifetime(sut) {
            sut.reportMenuShown()
            attachPhoto.performWithSender(nil, target: nil)
        }

        XCTAssertEqual(pixels.actualFireCalls.map(\.pixel.name), ["m_aichat_unified_input_attach_menu_shown",
                                                                   "m_aichat_unified_input_attach_menu_item_selected"])
        // iPad keeps today's prompt box, so the simplified prompt box is always off here.
        XCTAssertEqual(pixels.actualFireCalls.map(\.pixel.parameters), [
            ["surface": "address_bar", "simplified_prompt_box": "off"],
            ["surface": "address_bar", "item": "photo_library", "simplified_prompt_box": "off"]
        ])
        XCTAssertEqual(pixels.actualFireCalls.map(\.frequency), [.dailyAndCount, .dailyAndCount])
    }

    func testWhenModelSupportsFileUploadThenAvailable() {
        store.models = [makeModel(id: "gpt-5.2", supportsImageUpload: false, supportedFileTypes: ["application/pdf"])]

        XCTAssertTrue(sut.isAttachButtonAvailable)
    }

    func testWhenModelSupportsNoAttachmentsThenNotAvailableAndMenuNil() {
        store.models = [makeModel(id: "gpt-oss", supportsImageUpload: false)]

        XCTAssertFalse(sut.isAttachButtonAvailable)
        XCTAssertNil(sut.makeMenu())
    }

    func testWhenUnavailableButtonShouldRemainVisibleAndSelectedModelSupportsNoAttachmentsThenVisibleWithoutMenu() {
        store.models = [makeModel(id: "gpt-oss", supportsImageUpload: false)]
        sut = IPadOmnibarAttachmentController(store: store, keepsUnavailableAttachmentButtonVisible: true)

        XCTAssertTrue(sut.isAttachButtonVisible)
        XCTAssertNil(sut.makeMenu())
    }

    func testWhenUnavailableButtonShouldNotRemainVisibleAndSelectedModelSupportsNoAttachmentsThenHidden() {
        store.models = [makeModel(id: "gpt-oss", supportsImageUpload: false)]

        XCTAssertFalse(sut.isAttachButtonVisible)
    }

    func testWhenUnavailableButtonShouldRemainVisibleAndModelIsUnknownThenHidden() {
        sut = IPadOmnibarAttachmentController(store: store, keepsUnavailableAttachmentButtonVisible: true)

        XCTAssertFalse(sut.isAttachButtonVisible)
        XCTAssertNil(sut.makeMenu())
    }

    func testWhenNoModelsThenNotAvailableAndMenuNil() {
        XCTAssertFalse(sut.isAttachButtonAvailable)
        XCTAssertNil(sut.makeMenu())
    }

    // MARK: - Submission payloads

    func testWhenNoAttachmentsThenEncodedPayloadsNil() {
        XCTAssertFalse(sut.hasAttachments)
        XCTAssertNil(sut.encodedAttachments.images)
        XCTAssertNil(sut.encodedAttachments.files)
    }

    func testWhenImageAttachedThenEncodedImagesReturnedAndFilesNil() {
        strip.addAttachment(.image(AIChatImageAttachment(image: makeImage(), fileName: "photo.jpg")))

        XCTAssertTrue(sut.hasAttachments)
        XCTAssertEqual(sut.encodedAttachments.images?.count, 1)
        XCTAssertNil(sut.encodedAttachments.files)
    }

    func testWhenFileAttachedThenEncodedFilesReturnedAndImagesNil() {
        strip.addAttachment(.file(makeFileAttachment()))

        XCTAssertTrue(sut.hasAttachments)
        XCTAssertEqual(sut.encodedAttachments.files?.count, 1)
        XCTAssertNil(sut.encodedAttachments.images)
    }

    func testWhenInvalidFileAttachedThenNotEncoded() {
        strip.addAttachment(.invalidFile(
            UnifiedToggleInputInvalidFileAttachment(
                fileName: "bad.pdf",
                mimeType: "application/pdf",
                fileSizeBytes: 10,
                validationMessage: "nope"
            )
        ))

        XCTAssertTrue(sut.hasAttachments)
        XCTAssertNil(sut.encodedAttachments.files)
        XCTAssertNil(sut.encodedAttachments.images)
    }

    // MARK: - Reset

    func testWhenResetSelectionThenStripCleared() {
        strip.addAttachment(.image(AIChatImageAttachment(image: makeImage(), fileName: "photo.jpg")))
        strip.addAttachment(.file(makeFileAttachment()))

        sut.resetSelection()

        XCTAssertFalse(sut.hasAttachments)
        XCTAssertTrue(strip.attachments.isEmpty)
    }

    // MARK: - Model change removes unsupported attachments

    func testWhenModelChangesToOneWithoutImageSupportThenImageRemoved() {
        store.models = [makeModel(id: "vision", supportsImageUpload: true)]
        strip.addAttachment(.image(AIChatImageAttachment(image: makeImage(), fileName: "photo.jpg")))
        XCTAssertTrue(sut.hasAttachments)

        store.models = [makeModel(id: "text-only", supportsImageUpload: false)]
        sut.handleModelChanged()

        XCTAssertFalse(sut.hasAttachments)
    }

    func testWhenModelStillSupportsImageThenAttachmentKept() {
        store.models = [makeModel(id: "vision", supportsImageUpload: true)]
        strip.addAttachment(.image(AIChatImageAttachment(image: makeImage(), fileName: "photo.jpg")))

        store.models = [makeModel(id: "vision-2", supportsImageUpload: true)]
        sut.handleModelChanged()

        XCTAssertTrue(sut.hasAttachments)
    }

    // MARK: - Footer errors

    func testWhenFooterErrorsAreOnAndModelDropsImageSupportThenImageIsHiddenButKeptInTheDraft() {
        let sut = makeFooterErrorsController()
        let draft = IPadOmnibarDraft()
        sut.bindDraft(draft)
        store.models = [makeModel(id: "vision", supportsImageUpload: true)]
        strip.addAttachment(.image(AIChatImageAttachment(image: makeImage(), fileName: "photo.jpg")))
        sut.handleAttachmentsChanged()

        store.models = [makeModel(id: "text-only", supportsImageUpload: false)]
        sut.handleModelChanged()

        XCTAssertTrue(strip.attachments.isEmpty)
        XCTAssertFalse(sut.hasAttachments)
        XCTAssertEqual(sut.encodedAttachments, .none)
        XCTAssertEqual(draft.hiddenAttachments.map(\.fileName), ["photo.jpg"])
        XCTAssertEqual(sut.attachmentErrors.message, UserText.aiChatAttachmentUnsupportedForSelectedModel)
    }

    func testWhenFooterErrorsAreOnAndModelRegainsImageSupportThenHiddenImageReturnsAndErrorClears() {
        let sut = makeFooterErrorsController()
        sut.bindDraft(IPadOmnibarDraft())
        store.models = [makeModel(id: "vision", supportsImageUpload: true)]
        strip.addAttachment(.image(AIChatImageAttachment(image: makeImage(), fileName: "photo.jpg")))
        sut.handleAttachmentsChanged()
        store.models = [makeModel(id: "text-only", supportsImageUpload: false)]
        sut.handleModelChanged()

        store.models = [makeModel(id: "vision", supportsImageUpload: true)]
        sut.handleModelChanged()

        XCTAssertEqual(strip.attachments.map(\.fileName), ["photo.jpg"])
        XCTAssertTrue(sut.hasValidAttachment)
        XCTAssertNil(sut.attachmentErrors.message)
    }

    func testWhenFooterErrorsAreOnAndPickedFileIsInvalidThenFooterShowsItsMessage() {
        let sut = makeFooterErrorsController()
        sut.bindDraft(IPadOmnibarDraft())
        store.models = [makeModel(id: "files", supportsImageUpload: false, supportedFileTypes: ["application/pdf"])]
        let metadata = UnifiedToggleInputAttachmentPresenter.FileMetadata(fileName: "big.pdf", mimeType: "application/pdf",
                                                                          fileSizeBytes: 10_000_000, url: URL(fileURLWithPath: "/tmp/big.pdf"))

        sut.makePickerCallbacks().onFileValidationFailed?("Too big", metadata)

        XCTAssertTrue(sut.hasInvalidAttachment)
        XCTAssertEqual(sut.attachmentErrors.persistentMessage, "Too big")
    }

    func testWhenFooterErrorsAreOnAndLimitsAreNotLoadedThenPickAddsNoChipAndShowsTemporaryError() {
        let sut = makeFooterErrorsController()
        sut.bindDraft(IPadOmnibarDraft())
        store.models = [makeModel(id: "files", supportsImageUpload: false, supportedFileTypes: ["application/pdf"])]
        store.attachmentLimits = nil

        sut.makePickerCallbacks().onFilePicked?(makeFileAttachment(), .init(fileName: "doc.pdf", mimeType: "application/pdf",
                                                                            fileSizeBytes: 4, url: URL(fileURLWithPath: "/tmp/doc.pdf")))

        XCTAssertTrue(strip.attachments.isEmpty)
        XCTAssertEqual(sut.attachmentErrors.temporaryMessage, UserText.aiChatAttachmentUnavailable)
    }

    func testWhenAnImageIsOnTheBarThenOnlyModelsWithoutImageUploadGetTheNoticeAndOnlyWithFooterErrorsOn() {
        let sut = makeFooterErrorsController()
        sut.bindDraft(IPadOmnibarDraft())
        store.models = [makeModel(id: "vision", supportsImageUpload: true)]
        strip.addAttachment(.image(AIChatImageAttachment(image: makeImage(), fileName: "photo.jpg")))
        sut.handleAttachmentsChanged()
        let textOnly = makeModel(id: "text-only", supportsImageUpload: false)

        XCTAssertEqual(sut.unsupportedAttachmentsNotice(for: textOnly), UserText.aiChatModelImagesNotSupported)
        XCTAssertNil(sut.unsupportedAttachmentsNotice(for: makeModel(id: "vision", supportsImageUpload: true)))

        let flagOff = IPadOmnibarAttachmentController(store: store)
        flagOff.attachmentsStripView = strip
        flagOff.bindDraft(IPadOmnibarDraft())
        strip.addAttachment(.image(AIChatImageAttachment(image: makeImage(), fileName: "photo.jpg")))
        flagOff.handleAttachmentsChanged()
        XCTAssertNil(flagOff.unsupportedAttachmentsNotice(for: textOnly))
    }

    func testWhenFooterErrorsAreOffAndModelDropsImageSupportThenImageIsRemovedAndNoErrorIsSet() {
        let draft = IPadOmnibarDraft()
        sut.bindDraft(draft)
        store.models = [makeModel(id: "vision", supportsImageUpload: true)]
        strip.addAttachment(.image(AIChatImageAttachment(image: makeImage(), fileName: "photo.jpg")))
        sut.handleAttachmentsChanged()

        store.models = [makeModel(id: "text-only", supportsImageUpload: false)]
        sut.handleModelChanged()

        XCTAssertTrue(draft.attachments.isEmpty)
        XCTAssertTrue(draft.hiddenAttachments.isEmpty)
        XCTAssertNil(sut.attachmentErrors.message)
    }

    func testPickerCompletionUpdatesOriginDraftWithoutChangingActiveDraft() {
        store.models = [makeModel(id: "vision", supportsImageUpload: true)]
        let origin = IPadOmnibarDraft()
        let destination = IPadOmnibarDraft()
        sut.bindDraft(origin)
        let callbacks = sut.makePickerCallbacks()
        sut.bindDraft(destination)
        strip.addAttachment(.file(makeFileAttachment()))
        sut.handleAttachmentsChanged()
        var expansionCount = 0
        sut.onExpandRequested = { expansionCount += 1 }

        callbacks.onImagePicked?(makeImage(), "origin.jpg")
        callbacks.onExpandIfNeeded?()

        XCTAssertEqual(origin.attachments.map(\.fileName), ["origin.jpg"])
        XCTAssertEqual(destination.attachments.map(\.fileName), ["doc.pdf"])
        XCTAssertEqual(strip.attachments.map(\.fileName), ["doc.pdf"])
        XCTAssertEqual(expansionCount, 0)
        sut.bindDraft(origin)
        XCTAssertEqual(strip.attachments.map(\.fileName), ["origin.jpg"])
    }

    func testPickerRejectsImageWhenActiveModelStopsSupportingImages() {
        store.models = [makeModel(id: "vision", supportsImageUpload: true)]
        let draft = IPadOmnibarDraft()
        sut.bindDraft(draft)
        let callbacks = sut.makePickerCallbacks()
        store.models = [makeModel(id: "text-only", supportsImageUpload: false)]
        sut.handleModelChanged()

        callbacks.onImagePicked?(makeImage(), "late.jpg")

        XCTAssertTrue(draft.attachments.isEmpty)
        XCTAssertTrue(strip.attachments.isEmpty)
    }

    func testRestoringInactiveDraftRemovesImagesUnsupportedByCurrentModel() {
        store.models = [makeModel(id: "vision", supportsImageUpload: true)]
        let origin = IPadOmnibarDraft()
        sut.bindDraft(origin)
        strip.addAttachment(.image(AIChatImageAttachment(image: makeImage(), fileName: "photo.jpg")))
        sut.handleAttachmentsChanged()
        sut.bindDraft(IPadOmnibarDraft())
        store.models = [makeModel(id: "text-only", supportsImageUpload: false)]
        sut.handleModelChanged()

        sut.bindDraft(origin)

        XCTAssertTrue(origin.attachments.isEmpty)
        XCTAssertTrue(strip.attachments.isEmpty)
    }

    func testClearedOrClosedDraftRejectsLatePickerCompletion() {
        store.models = [makeModel(id: "vision", supportsImageUpload: true)]
        for closesTab in [false, true] {
            let origin = IPadOmnibarDraft()
            sut.bindDraft(origin)
            let callbacks = sut.makePickerCallbacks()
            if closesTab {
                origin.invalidate()
            } else {
                origin.clear()
            }

            callbacks.onImagePicked?(makeImage(), "late.jpg")

            XCTAssertTrue(origin.attachments.isEmpty)
            XCTAssertTrue(strip.attachments.isEmpty)
        }
    }

    // MARK: - Recent Tabs

    func testMenuListsRecentTabsFirstAndKeepsAddTabs() throws {
        let sut = makeTabController(tabs: [makeTab(id: "one"), makeTab(id: "two")])

        let menu = try XCTUnwrap(sut.makeMenu())

        XCTAssertEqual((menu.children.first as? UIMenu)?.title, UserText.aiChatAttachmentRecentTabsSectionTitle)
        XCTAssertEqual(try recentTabActions(in: sut).map(\.title), ["one", "two"])
        XCTAssertTrue(menu.children.contains { ($0 as? UIAction)?.title == UserText.aiChatAttachmentOptionAddTabs })
    }

    func testChoosingARecentTabAddsItsChipHonorsTheLimitAndRemovesItAgain() throws {
        guard #available(iOS 16, *) else { throw XCTSkip("UIAction.performWithSender requires iOS 16") }
        let sut = makeTabController(tabs: [makeTab(id: "one"), makeTab(id: "two")], limit: 1)

        try recentTabActions(in: sut)[0].performWithSender(nil, target: nil)

        XCTAssertEqual(strip.attachments.compactMap(\.tabAttachment?.tabId), ["one"])
        var actions = try recentTabActions(in: sut)
        XCTAssertEqual(actions.map(\.state), [.on, .off])
        XCTAssertFalse(actions[0].attributes.contains(.disabled))
        XCTAssertTrue(actions[1].attributes.contains(.disabled))

        actions[0].performWithSender(nil, target: nil)

        XCTAssertTrue(strip.attachments.isEmpty)
        actions = try recentTabActions(in: sut)
        XCTAssertEqual(actions.map(\.state), [.off, .off])
        XCTAssertFalse(actions[1].attributes.contains(.disabled))
    }

    func testSendingIncludesATabChosenFromRecentTabs() throws {
        guard #available(iOS 16, *) else { throw XCTSkip("UIAction.performWithSender requires iOS 16") }
        let sut = makeTabController(tabs: [makeTab(id: "one")])
        XCTAssertNil(sut.takeTabAttachmentRequest())

        try recentTabActions(in: sut)[0].performWithSender(nil, target: nil)

        XCTAssertNotNil(sut.takeTabAttachmentRequest())
    }

    func testRecentTabsReportsOnlySuccessfulAttachmentsFromTheAddressBar() throws {
        guard #available(iOS 16, *) else { throw XCTSkip("UIAction.performWithSender requires iOS 16") }
        let pixels = PixelKitMock()
        let sut = makeTabController(tabs: [makeTab(id: "one"), makeTab(id: "two")], limit: 1, pixelFiring: pixels)
        sut.pageTypeProvider = { .website }
        let actions = try recentTabActions(in: sut)
        let first = try XCTUnwrap(actions.first { $0.title == "one" })
        let second = try XCTUnwrap(actions.first { $0.title == "two" })

        first.performWithSender(nil, target: nil)
        first.performWithSender(nil, target: nil)
        second.performWithSender(nil, target: nil)

        let attachedCalls = pixels.actualFireCalls.filter { $0.pixel.name == "aichat_unified_input_tab_attached" }
        XCTAssertEqual(attachedCalls.map(\.pixel.parameters), [["surface": "address_bar", "page_type": "website", "source": "recent_tabs"]])
        XCTAssertEqual(attachedCalls.map(\.frequency), [.dailyAndCount])
    }

    func testRemovingARecentTabReportsThePageBehindTheAddressBar() throws {
        guard #available(iOS 16, *) else { throw XCTSkip("UIAction.performWithSender requires iOS 16") }
        let pixels = PixelKitMock()
        let sut = makeTabController(tabs: [makeTab(id: "one")], pixelFiring: pixels)
        sut.pageTypeProvider = { .ntp }

        try recentTabActions(in: sut)[0].performWithSender(nil, target: nil)
        try recentTabActions(in: sut)[0].performWithSender(nil, target: nil)

        let removedCalls = pixels.actualFireCalls.filter { $0.pixel.name == "aichat_unified_input_tab_removed" }
        XCTAssertEqual(removedCalls.map(\.pixel.parameters), [["surface": "address_bar", "page_type": "ntp", "source": "recent_tabs"]])
        XCTAssertEqual(removedCalls.map(\.frequency), [.dailyAndCount])
    }

    func testOnlyASuccessfulTabAttachmentIsRecordedForThePromotion() throws {
        guard #available(iOS 16, *) else { throw XCTSkip("UIAction.performWithSender requires iOS 16") }
        var recordedAttachments = 0
        let sut = makeTabController(tabs: [makeTab(id: "one"), makeTab(id: "two")], limit: 1,
                                    onTabAttachmentRecorded: { recordedAttachments += 1 })
        let actions = try recentTabActions(in: sut)
        let first = try XCTUnwrap(actions.first { $0.title == "one" })
        let second = try XCTUnwrap(actions.first { $0.title == "two" })
        XCTAssertEqual(recordedAttachments, 0)

        first.performWithSender(nil, target: nil)
        second.performWithSender(nil, target: nil)

        XCTAssertEqual(recordedAttachments, 1)
    }

    func testRecentTabsPrioritizeTheCurrentPageAndSendItWithOtherSelectedTabs() async throws {
        guard #available(iOS 16, *) else { throw XCTSkip("UIAction.performWithSender requires iOS 16") }
        let current = makeTab(id: "current", lastViewed: Date(timeIntervalSince1970: 1))
        let older = makeTab(id: "older", lastViewed: Date(timeIntervalSince1970: 2))
        let recent = makeTab(id: "recent", lastViewed: Date(timeIntervalSince1970: 3))
        let navigation = UUID()
        let sut = makeTabController(tabs: [older, current, recent], currentTabID: current.uid) { tab in
            guard let link = tab.link else { return nil }
            let identity = MultiTabAttachmentPage.Identity(webView: ObjectIdentifier(tab), navigation: navigation)
            return MultiTabAttachmentPage(state: {
                .init(identity: identity, url: link.url, isLoading: false, isLoaded: true, isAttachable: true)
            }, changes: Empty().eraseToAnyPublisher(), collect: { url, _ in
                let content = "Page content"
                return .collected(AIChatPageContextData(title: link.displayTitle, favicon: [], url: url.absoluteString,
                                                       content: content, truncated: false, fullContentLength: content.count))
            })
        }

        let actions = try recentTabActions(in: sut)
        XCTAssertEqual(actions.map(\.title), ["current", "recent", "older"])
        try XCTUnwrap(actions.first { $0.title == "current" }).performWithSender(nil, target: nil)
        try XCTUnwrap(actions.first { $0.title == "recent" }).performWithSender(nil, target: nil)

        XCTAssertEqual(strip.attachments.compactMap(\.tabAttachment?.tabId), ["current", "recent"])
        let request = try XCTUnwrap(sut.takeTabAttachmentRequest())
        defer { request.didConsume() }
        let contexts = await request.contexts()
        XCTAssertEqual(contexts.map(\.title), ["current", "recent"])
        XCTAssertEqual(contexts.map(\.tabId), [nil, "recent"])
    }

    func testWhenEveryTabIsDeliveredThenOnlyTabsSentIsReported() async throws {
        let pixels = PixelKitMock()

        try await submitTabs(["one", "two"], unreadable: [], pageType: .website, pixels: pixels)

        XCTAssertEqual(submissionPixels(pixels), [
            .init(name: "aichat_unified_input_tabs_sent",
                  parameters: ["surface": "address_bar", "page_type": "website", "payload_tab_count": "some"])
        ])
    }

    func testWhenSomeTabsAreMissingThenTheDeliveredCountAndAPartialSubmissionAreReported() async throws {
        let pixels = PixelKitMock()

        try await submitTabs(["one", "two"], unreadable: ["two"], pageType: .ntp, pixels: pixels)

        XCTAssertEqual(submissionPixels(pixels), [
            .init(name: "aichat_unified_input_tabs_sent",
                  parameters: ["surface": "address_bar", "page_type": "ntp", "payload_tab_count": "one"]),
            .init(name: "aichat_unified_input_tabs_submission_incomplete",
                  parameters: ["surface": "address_bar", "page_type": "ntp", "outcome": "partial"])
        ])
    }

    func testWhenEveryTabIsMissingThenOnlyAnIncompleteSubmissionIsReported() async throws {
        let pixels = PixelKitMock()

        try await submitTabs(["one", "two"], unreadable: ["one", "two"], pageType: .website, pixels: pixels)

        XCTAssertEqual(submissionPixels(pixels), [
            .init(name: "aichat_unified_input_tabs_submission_incomplete",
                  parameters: ["surface": "address_bar", "page_type": "website", "outcome": "all"])
        ])
    }

    func testWhenThePromptHasNoTabsThenNoTabSubmissionIsReported() {
        let pixels = PixelKitMock()
        let sut = makeTabController(tabs: [makeTab(id: "one")], pixelFiring: pixels)

        XCTAssertNil(sut.takeTabAttachmentRequest())
        XCTAssertTrue(submissionPixels(pixels).isEmpty)
    }

    func testWhenTheAddressBarClosesBeforeDeliveryThenTheOriginalPageIsReported() async throws {
        let pixels = PixelKitMock()
        var pageType = UnifiedToggleInputPromptPageType.website
        weak var closedController: IPadOmnibarAttachmentController?

        let request = try {
            let controller = try makeControllerWithAttachedTabs(["one"], unreadable: [], pixels: pixels)
            controller.pageTypeProvider = { pageType }
            closedController = controller
            return try XCTUnwrap(controller.takeTabAttachmentRequest())
        }()
        pageType = .duckAI
        sut = nil
        XCTAssertNil(closedController)
        XCTAssertTrue(submissionPixels(pixels).isEmpty)
        try await deliver(request)

        XCTAssertEqual(submissionPixels(pixels), [
            .init(name: "aichat_unified_input_tabs_sent",
                  parameters: ["surface": "address_bar", "page_type": "website", "payload_tab_count": "one"])
        ])
    }

    func testRecentTabsStayInTheBrowsingModeOfTheNewTab() throws {
        let tabs = [makeTab(id: "normal"), makeTab(id: "fire", fire: true)]

        XCTAssertEqual(try recentTabActions(in: makeTabController(tabs: tabs, mode: .normal)).map(\.title), ["normal"])
        XCTAssertEqual(try recentTabActions(in: makeTabController(tabs: tabs, mode: .fire)).map(\.title), ["fire"])
    }

    func testMenuHasNoTabActionsWhenTabAttachmentsAreUnavailable() throws {
        store.models = [makeModel(id: "gpt-5.2", supportsImageUpload: true)]
        let sut = makeTabController(tabs: [makeTab(id: "one")], limit: nil)

        let menu = try XCTUnwrap(sut.makeMenu())

        XCTAssertFalse(menu.children.contains { $0 is UIMenu })
        XCTAssertFalse(menu.children.contains { ($0 as? UIAction)?.title == UserText.aiChatAttachmentOptionAddTabs })
    }

    func testMenuHasNoTabActionsWhenTabSelectionIsNotAllowed() throws {
        store.models = [makeModel(id: "gpt-5.2", supportsImageUpload: true)]
        let sut = makeTabController(tabs: [makeTab(id: "one")])
        sut.isTabSelectionAllowed = { false }

        let menu = try XCTUnwrap(sut.makeMenu())

        XCTAssertFalse(menu.children.contains { $0 is UIMenu })
        XCTAssertFalse(menu.children.contains { ($0 as? UIAction)?.title == UserText.aiChatAttachmentOptionAddTabs })
    }

    // MARK: - Helpers

    private func makeTabController(tabs: [Tab], mode: BrowsingMode = .normal, limit: Int? = 3, currentTabID: TabUID = "new-tab",
                                   pixelFiring: PixelFiring? = nil,
                                   onTabAttachmentRecorded: @escaping () -> Void = {},
                                   pageProvider: @escaping (Tab) -> MultiTabAttachmentPage? = { _ in nil }) -> IPadOmnibarAttachmentController {
        let feature = StubTabAttachmentFeature(limit: limit, onTabAttachmentRecorded: onTabAttachmentRecorded)
        let controller = IPadOmnibarAttachmentController(store: store, pixelFiring: pixelFiring, tabAttachmentFeature: feature)
        controller.attachmentsStripView = strip
        controller.isTabSelectionAllowed = { true }
        tabDraft = IPadOmnibarDraft()
        controller.bindDraft(tabDraft, tabAttachmentSource: .init(currentTabID: currentTabID, mode: mode,
                                                                  tabsProvider: { tabs }, pageProvider: pageProvider))
        sut = controller
        return controller
    }

    private struct SubmissionPixel: Equatable {
        let name: String
        let parameters: [String: String]?
    }

    private func submissionPixels(_ pixels: PixelKitMock) -> [SubmissionPixel] {
        pixels.actualFireCalls
            .filter { $0.pixel.name.hasPrefix("aichat_unified_input_tabs_") && $0.frequency == .dailyAndCount }
            .map { SubmissionPixel(name: $0.pixel.name, parameters: $0.pixel.parameters) }
    }

    private func submitTabs(_ ids: [TabUID], unreadable: Set<TabUID>, pageType: UnifiedToggleInputPromptPageType,
                            pixels: PixelKitMock) async throws {
        let controller = try makeControllerWithAttachedTabs(ids, unreadable: unreadable, pixels: pixels)
        controller.pageTypeProvider = { pageType }
        try await deliver(try XCTUnwrap(controller.takeTabAttachmentRequest()))
    }

    private func makeControllerWithAttachedTabs(_ ids: [TabUID], unreadable: Set<TabUID>,
                                                pixels: PixelKitMock) throws -> IPadOmnibarAttachmentController {
        guard #available(iOS 16, *) else { throw XCTSkip("UIAction.performWithSender requires iOS 16") }
        let navigation = UUID()
        let controller = makeTabController(tabs: ids.map { makeTab(id: $0) }, pixelFiring: pixels) { tab in
            guard let link = tab.link else { return nil }
            let identity = MultiTabAttachmentPage.Identity(webView: ObjectIdentifier(tab), navigation: navigation)
            return MultiTabAttachmentPage(state: {
                .init(identity: identity, url: link.url, isLoading: false, isLoaded: true, isAttachable: true)
            }, changes: Empty().eraseToAnyPublisher(), collect: { url, _ in
                guard !unreadable.contains(tab.uid) else { return .empty }
                return .collected(AIChatPageContextData(title: link.displayTitle, favicon: [], url: url.absoluteString,
                                                       content: "Page content", truncated: false, fullContentLength: 12))
            })
        }
        for id in ids {
            try XCTUnwrap(recentTabActions(in: controller).first { $0.title == id }).performWithSender(nil, target: nil)
        }
        return controller
    }

    /// Collects the tabs, then hands the prompt to the chat page, as a submission from the address bar does.
    private func deliver(_ request: MultiTabAttachmentRequest) async throws {
        var preparation: AIChatInitialPromptPreparation?
        let delivery = await withCheckedContinuation { continuation in
            preparation = AIChatInitialPromptPreparation(prompt: .queryPrompt("Compare", autoSubmit: true), request: request) {
                continuation.resume(returning: $0)
            }
        }
        withExtendedLifetime(preparation) {}
        XCTAssertNotNil(try XCTUnwrap(delivery).consume())
    }

    private func makeTab(id: TabUID, fire: Bool = false, lastViewed: Date? = nil) -> Tab {
        Tab(uid: id, link: Link(title: id, url: URL(string: "https://example.com/\(id)")!), lastViewedDate: lastViewed, fireTab: fire)
    }

    private func recentTabActions(in controller: IPadOmnibarAttachmentController) throws -> [UIAction] {
        let section = try XCTUnwrap(controller.makeMenu()?.children.first as? UIMenu)
        return section.children.compactMap { $0 as? UIAction }
    }

    private func makeFooterErrorsController() -> IPadOmnibarAttachmentController {
        let controller = IPadOmnibarAttachmentController(store: store, attachmentErrors: UTIAttachmentErrorSlot(schedule: { _, _ in }),
                                                         isErrorFooterEnabled: { true })
        controller.attachmentsStripView = strip
        return controller
    }

    private func makeLimits() -> AIChatAttachmentTierLimits {
        AIChatAttachmentTierLimits(
            files: AIChatAttachmentFileLimits(maxPerConversation: 3, maxFileSizeMB: 5, maxTotalFileSizeBytes: 5_242_880, maxPagesPerFile: 8),
            images: AIChatAttachmentImageLimits(maxPerTurn: 3, maxPerConversation: 5, maxInputCharsWithAttachments: 4500)
        )
    }

    private func makeModel(id: String, supportsImageUpload: Bool, supportedFileTypes: [String] = []) -> AIChatModel {
        AIChatModel(
            id: id,
            name: id,
            shortName: id,
            provider: .openAI,
            supportsImageUpload: supportsImageUpload,
            supportedFileTypes: supportedFileTypes,
            supportedTools: [],
            entityHasAccess: true
        )
    }

    private func makeImage() -> UIImage {
        let renderer = UIGraphicsImageRenderer(size: CGSize(width: 2, height: 2))
        return renderer.image { context in
            UIColor.red.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 2, height: 2))
        }
    }

    private func makeFileAttachment() -> AIChatFileAttachment {
        AIChatFileAttachment(
            data: Data([0x25, 0x50, 0x44, 0x46]),
            fileName: "doc.pdf",
            mimeType: "application/pdf"
        )
    }
}

@MainActor
final class IPadOmnibarAttachmentButtonPresentationTests: XCTestCase {

    func testAttachmentPickerReturnSelectsAIChatRegardlessOfPreviousMode() throws {
        for previousMode in [TextEntryMode.search, .aiChat] {
            let controller = DefaultOmniBarViewController(dependencies: MockOmnibarDependency(), isFloatingUIEnabled: false)
            controller.loadViewIfNeeded()
            let view = try XCTUnwrap(controller.view as? DefaultOmniBarView)
            view.setLayoutMode(.expandedPad)
            controller.setSelectedTextEntryMode(previousMode)
            view.setSearchAreaExpanded(false, animated: false)

            controller.expandAIChatAfterAttachmentPicker()

            XCTAssertEqual(controller.selectedTextEntryMode, .aiChat)
            XCTAssertEqual(view.selectedModeToggleState, .aiChat)
            XCTAssertTrue(view.isSearchAreaExpanded)
        }
    }

    func testIPadControllerUsesItsFlagAndClaimsVisibleDisclosureWithAddressBarPixel() throws {
        let flags = MockFeatureFlagger()
        flags.enabledFeatureFlags = [.unifiedToggleInputAttachmentPrivacy, .duckAINativeTermsOfService]
        let suiteName = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let displayStore = AttachmentPrivacyDisclosureStore(keyValueStore: defaults)
        let pixels = PixelKitMock()
        let disclosure = AttachmentPrivacyDisclosure(store: displayStore, webKeySource: nil, isEnabled: { true })
        let controller = DefaultOmniBarViewController(
            dependencies: MockOmnibarDependency(featureFlagger: flags),
            isFloatingUIEnabled: false,
            termsOfServiceStore: DuckAiTermsOfServiceStore(keyValueStore: defaults),
            attachmentPrivacyDisclosure: disclosure,
            attachmentPrivacyPixelFiring: pixels
        )
        controller.loadViewIfNeeded()
        controller.selectedTextEntryMode = .aiChat
        let sut = try XCTUnwrap(controller.view as? DefaultOmniBarView)
        sut.setLayoutMode(.expandedPad)
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 1024, height: 768))
        window.rootViewController = controller
        window.makeKeyAndVisible()
        defer { window.isHidden = true }
        sut.attachmentsStripView.addAttachment(.file(AIChatFileAttachment(data: Data([1]), fileName: "file.pdf", mimeType: "application/pdf")))
        sut.setSearchAreaExpanded(true, animated: false)
        sut.onSearchAreaExpandedStateChanged?(true)
        XCTAssertFalse(displayStore.hasShown)
        XCTAssertFalse(sut.visibleFooterMessages.contains { $0.id == .attachmentPrivacy })

        flags.enabledFeatureFlags.append(.aiChatAttachmentPrivacyIPad)
        UIView.performWithoutAnimation {
            sut.onSearchAreaExpandedStateChanged?(true)
            sut.layoutIfNeeded()
        }

        XCTAssertEqual(sut.visibleFooterMessages.map(\.id), [.termsConsent, .attachmentPrivacy])
        XCTAssertTrue(displayStore.hasShown)
        XCTAssertEqual(pixels.actualFireCalls.count, 1)
        XCTAssertEqual(pixels.actualFireCalls.first?.pixel.name, AttachmentPrivacyPixel(action: .shown, kind: .file, surface: .addressBar).name)
        XCTAssertEqual(pixels.actualFireCalls.first?.frequency, .dailyAndCount)
        XCTAssertEqual(pixels.actualFireCalls.first?.pixel.parameters, ["surface": UnifiedToggleInputPixelSurface.addressBar.rawValue])

        let displayedCards = footerCards(in: sut)
        sut.onFooterVisibilityChanged?([.attachmentPrivacy])
        XCTAssertEqual(footerCards(in: sut).count, displayedCards.count)
        XCTAssertTrue(zip(displayedCards, footerCards(in: sut)).allSatisfy { $0 === $1 })
        XCTAssertEqual(pixels.actualFireCalls.count, 1)

        sut.aiChatTextView.text = "Draft with attachment"
        let url = try XCTUnwrap(UTIFooterMessageMapper().attachmentPrivacyMessage().link?.url)
        sut.onFooterLinkTapped?(.attachmentPrivacy, url)
        controller.endEditing()
        controller.cancel()
        XCTAssertEqual(sut.attachmentsStripView.attachments.count, 1)
        sut.setSearchAreaExpanded(false, animated: false)
        sut.textField.text = ""
        sut.setSearchAreaExpanded(true, animated: false)
        XCTAssertEqual(sut.aiChatTextView.text, "Draft with attachment")
        XCTAssertEqual(sut.textField.alpha, 0)
        XCTAssertEqual(sut.attachmentsStripView.attachments.count, 1)
        XCTAssertEqual(pixels.actualFireCalls.last?.pixel.name, AttachmentPrivacyPixel(action: .learnMoreTapped, kind: .file, surface: .addressBar).name)

        sut.attachmentsStripView.removeAllAttachments()
        XCTAssertFalse(sut.visibleFooterMessages.contains { $0.id == .attachmentPrivacy })
        sut.attachmentsStripView.addAttachment(.file(AIChatFileAttachment(data: Data([1]), fileName: "second.pdf", mimeType: "application/pdf")))
        XCTAssertFalse(sut.visibleFooterMessages.contains { $0.id == .attachmentPrivacy })
        XCTAssertTrue(displayStore.hasShown)
        XCTAssertEqual(pixels.actualFireCalls.count, 2)
    }

    func testRemovingAttachmentEndsDisclosureWithoutShowingAgain() throws {
        let suiteName = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let store = AttachmentPrivacyDisclosureStore(keyValueStore: defaults)
        let disclosure = AttachmentPrivacyDisclosure(store: store, webKeySource: nil, isEnabled: { true })
        var kind: UTIAttachmentPrivacyKind? = .file
        let notice = IPadAttachmentPrivacyNotice(attachmentKind: { kind }, isEnabled: { true }, disclosure: disclosure)
        notice.refresh()
        XCTAssertTrue(notice.recordDisplay())
        XCTAssertTrue(notice.isPresented)

        kind = nil
        notice.refresh()
        XCTAssertFalse(notice.isPresented)

        kind = .file
        notice.refresh()
        XCTAssertFalse(notice.isPresented)
        XCTAssertFalse(notice.recordDisplay())
        XCTAssertTrue(store.hasShown)
    }

    func testPrivacyAndTermsCardsStackAndReportVisibilityOnlyInWindow() {
        let sut = DefaultOmniBarView.create(isFloatingUIEnabled: false)
        sut.frame = CGRect(x: 0, y: 0, width: 1024, height: DefaultOmniBarView.expectedHeight)
        sut.setLayoutMode(.expandedPad)
        sut.setSearchAreaExpanded(true, animated: false)
        let messages = [
            UTIFooterItem(id: .termsConsent, message: UTIFooterMessageMapper().termsOfServiceMessage()),
            UTIFooterItem(id: .attachmentPrivacy, message: UTIFooterMessageMapper().attachmentPrivacyMessage())
        ]
        var visibility: [[UTIFooterItem.ID]] = []
        sut.onFooterVisibilityChanged = { visibility.append($0) }

        sut.setFooterMessages(messages, animated: false)
        XCTAssertTrue(visibility.isEmpty)

        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 1024, height: 768))
        window.addSubview(sut)
        XCTAssertTrue(visibility.isEmpty)
        window.makeKeyAndVisible()
        sut.setNeedsLayout()
        sut.layoutIfNeeded()
        defer { window.isHidden = true }
        XCTAssertEqual(visibility, [[.termsConsent, .attachmentPrivacy]])
        XCTAssertEqual(sut.visibleFooterMessages, messages)
        let cards = footerCards(in: sut)
        XCTAssertEqual(cards.count, 2)
        XCTAssertEqual(cards.map(\.isBelowAnotherCard), [false, true])

        sut.setFooterMessages([], animated: false)
        XCTAssertEqual(visibility.last, [])
        XCTAssertTrue(sut.visibleFooterMessages.isEmpty)
    }

    func testPrivacyFooterLinkKeepsItsIdentityAlongsideTerms() throws {
        let sut = DefaultOmniBarView.create(isFloatingUIEnabled: false)
        sut.setLayoutMode(.expandedPad)
        sut.setSearchAreaExpanded(true, animated: false)
        let mapper = UTIFooterMessageMapper()
        sut.setFooterMessages([
            .init(id: .termsConsent, message: mapper.termsOfServiceMessage()),
            .init(id: .attachmentPrivacy, message: UTIFooterMessageMapper().attachmentPrivacyMessage())
        ], animated: false)
        var tappedID: UTIFooterItem.ID?
        var tappedURL: URL?
        sut.onFooterLinkTapped = { tappedID = $0; tappedURL = $1 }
        let card = try XCTUnwrap(footerCards(in: sut).last)
        let url = try XCTUnwrap(UTIFooterMessageMapper().attachmentPrivacyMessage().link?.url)

        card.onLinkTap?(url)

        XCTAssertEqual(tappedID, .attachmentPrivacy)
        XCTAssertEqual(tappedURL, url)
    }

    func testWhenFooterAppearsAnimatedThenCardFadesInPlaceInsteadOfGrowingFromZero() throws {
        let (sut, window) = makeExpandedOmnibarInWindow()
        defer { window.isHidden = true }

        sut.setFooterMessages([termsItem()], animated: true)

        let card = try XCTUnwrap(footerCards(in: sut).first)
        XCTAssertNotEqual(card.frame.size, .zero)
        XCTAssertEqual(geometryAnimationKeys(in: card), [])
    }

    func testWhenFooterReappearsWithSameMessagesThenCardIsKeptAndNotAnimated() throws {
        let (sut, window) = makeExpandedOmnibarInWindow()
        defer { window.isHidden = true }
        sut.setFooterMessages([termsItem()], animated: false)
        let card = try XCTUnwrap(footerCards(in: sut).first)

        sut.setFooterMessages([termsItem()], animated: true)
        XCTAssertTrue(try XCTUnwrap(footerCards(in: sut).first) === card)
        XCTAssertEqual(geometryAnimationKeys(in: card), [])

        sut.setFooterMessages([], animated: false)
        sut.setFooterMessages([termsItem()], animated: true)
        XCTAssertTrue(try XCTUnwrap(footerCards(in: sut).first) === card)
        XCTAssertEqual(geometryAnimationKeys(in: card), [])
    }

    func testWhenFooterMessageChangesThenExistingCardIsReconfigured() throws {
        let (sut, window) = makeExpandedOmnibarInWindow()
        defer { window.isHidden = true }
        sut.setFooterMessages([termsItem()], animated: false)
        let card = try XCTUnwrap(footerCards(in: sut).first)

        let createItem = termsItem(sendButton: .create)
        sut.setFooterMessages([createItem], animated: true)

        XCTAssertTrue(try XCTUnwrap(footerCards(in: sut).first) === card)
        XCTAssertEqual(sut.visibleFooterMessages, [createItem])
        XCTAssertTrue(allLabelText(in: card).contains("Create"))
    }

    func testWhenSearchAreaExpandsAnimatedThenFooterFadesInWithTheExpansion() throws {
        let (sut, window) = makeCollapsedOmnibarInWindow()
        defer { window.isHidden = true }
        sut.onSearchAreaWillExpand = { sut.setFooterMessages([self.termsItem()], animated: false) }

        sut.setSearchAreaExpanded(true, animated: true)

        let card = try XCTUnwrap(footerCards(in: sut).first)
        let footer = try XCTUnwrap(card.superview?.superview)
        XCTAssertEqual(sut.visibleFooterMessages, [termsItem()])
        XCTAssertEqual(footer.alpha, 1)
        XCTAssertNotNil(footer.layer.animation(forKey: "opacity"))
        XCTAssertNotEqual(card.frame.size, .zero)
        XCTAssertEqual(geometryAnimationKeys(in: card), [])
    }

    func testWhenSearchAreaExpandsWithoutAnimationThenFooterIsAlreadyVisible() throws {
        let (sut, window) = makeCollapsedOmnibarInWindow()
        defer { window.isHidden = true }
        sut.onSearchAreaWillExpand = { sut.setFooterMessages([self.termsItem()], animated: false) }

        sut.setSearchAreaExpanded(true, animated: false)

        let footer = try XCTUnwrap(footerCards(in: sut).first?.superview?.superview)
        XCTAssertEqual(footer.alpha, 1)
        XCTAssertNil(footer.layer.animation(forKey: "opacity"))
    }

    func testAttachMenuFadesOnlyWhenThePickMovesTheButtonRow() {
        let sut = DefaultOmniBarView.create(isFloatingUIEnabled: false)
        let first = makeFile()
        let second = makeFile()
        func fades(after pick: () -> Void) -> Bool {
            sut.attachButton.menuWillOpen()
            pick()
            return sut.attachButton.fadesMenuOnDismissal()
        }

        XCTAssertFalse(fades {}, "No pick, or a pick that opens a picker")
        XCTAssertTrue(fades { sut.attachmentsStripView.addAttachment(first) }, "The first chip adds the strip")
        XCTAssertFalse(fades { sut.attachmentsStripView.addAttachment(second) }, "The strip is already there")
        XCTAssertFalse(fades { sut.attachmentsStripView.removeAttachment(id: second.id) }, "One chip is left")
        XCTAssertTrue(fades { sut.attachmentsStripView.removeAttachment(id: first.id) }, "The strip goes away")
    }

    private func makeFile() -> UnifiedToggleInputAttachment {
        .file(AIChatFileAttachment(data: Data([1]), fileName: "file.pdf", mimeType: "application/pdf"))
    }

    func testAttachmentLandingDuringExpansionAnimationStaysVisibleWhenItFinishes() throws {
        let (sut, window) = makeCollapsedOmnibarInWindow()
        defer { window.isHidden = true }
        sut.setSearchAreaExpanded(true, animated: true)

        sut.attachmentsStripView.addAttachment(.file(AIChatFileAttachment(data: Data([1]), fileName: "late.pdf", mimeType: "application/pdf")))
        sut.updateAttachmentsLayout(animated: true)
        let expansionFinished = expectation(description: "expansion animation finished")
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { expansionFinished.fulfill() }
        wait(for: [expansionFinished], timeout: 2)

        XCTAssertTrue(sut.isSearchAreaExpanded)
        XCTAssertFalse(sut.attachmentsStripView.isHidden)
        XCTAssertEqual(sut.attachmentsStripView.alpha, 1)
    }

    private func makeCollapsedOmnibarInWindow() -> (DefaultOmniBarView, UIWindow) {
        let sut = DefaultOmniBarView.create(isFloatingUIEnabled: false)
        sut.frame = CGRect(x: 0, y: 0, width: 1024, height: DefaultOmniBarView.expectedHeight)
        sut.setLayoutMode(.expandedPad)
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 1024, height: 768))
        window.addSubview(sut)
        window.makeKeyAndVisible()
        sut.layoutIfNeeded()
        return (sut, window)
    }

    private func termsItem(sendButton: DuckAiTermsOfServiceSendButton = .ask) -> UTIFooterItem {
        UTIFooterItem(id: .termsConsent, message: UTIFooterMessageMapper().termsOfServiceMessage(sendButton: sendButton))
    }

    private func makeExpandedOmnibarInWindow() -> (DefaultOmniBarView, UIWindow) {
        let (sut, window) = makeCollapsedOmnibarInWindow()
        sut.setSearchAreaExpanded(true, animated: false)
        sut.layoutIfNeeded()
        return (sut, window)
    }

    private func geometryAnimationKeys(in view: UIView) -> [String] {
        let keys = (view.layer.animationKeys() ?? []).filter { $0.hasPrefix("position") || $0.hasPrefix("bounds") }
        return keys + view.subviews.flatMap { geometryAnimationKeys(in: $0) }
    }

    private func allLabelText(in view: UIView) -> String {
        let own = (view as? UILabel)?.text ?? (view as? UITextView)?.text ?? ""
        return ([own] + view.subviews.map { allLabelText(in: $0) }).joined(separator: " ")
    }

    private func footerCards(in view: UIView) -> [UTIFooterCardView] {
        let children = (view as? UIStackView)?.arrangedSubviews ?? view.subviews
        return children.flatMap { child -> [UTIFooterCardView] in
            if let card = child as? UTIFooterCardView { return [card] }
            return footerCards(in: child)
        }
    }

    func testOmnibarForwardsAttachmentLayoutToItsStrip() throws {
        for usesCompactLayout in [false, true] {
            let sut = DefaultOmniBarView.create(isFloatingUIEnabled: false, usesCompactAttachmentLayout: usesCompactLayout)
            let scrollView = try XCTUnwrap(sut.attachmentsStripView.subviews.compactMap { $0 as? UIScrollView }.first)
            let stack = try XCTUnwrap(scrollView.subviews.compactMap { $0 as? UIStackView }.first)
            XCTAssertEqual(stack.spacing, usesCompactLayout ? 4 : 10)
            XCTAssertEqual(scrollView.alwaysBounceHorizontal, !usesCompactLayout)
        }
    }

    func testWhenVisibleAttachmentButtonHasNoMenuThenItIsShownDisabled() {
        let sut = DefaultOmniBarView.create(isFloatingUIEnabled: false)
        sut.frame = CGRect(x: 0, y: 0, width: 1024, height: DefaultOmniBarView.expectedHeight)
        sut.setLayoutMode(.expandedPad)
        sut.isAttachButtonEnabled = true
        sut.isAIChatAttachmentButtonVisible = true
        sut.aiChatAttachmentMenu = nil

        sut.setSearchAreaExpanded(true, animated: false)

        XCTAssertFalse(sut.attachButton.isHidden)
        XCTAssertFalse(sut.attachButton.isEnabled)
        XCTAssertNil(sut.attachButton.menu)
    }

    func testWhenVisibleAttachmentButtonHasMenuThenItIsShownEnabled() {
        let sut = DefaultOmniBarView.create(isFloatingUIEnabled: false)
        sut.frame = CGRect(x: 0, y: 0, width: 1024, height: DefaultOmniBarView.expectedHeight)
        sut.setLayoutMode(.expandedPad)
        sut.isAttachButtonEnabled = true
        sut.isAIChatAttachmentButtonVisible = true
        sut.aiChatAttachmentMenu = UIMenu(children: [])

        sut.setSearchAreaExpanded(true, animated: false)

        XCTAssertFalse(sut.attachButton.isHidden)
        XCTAssertTrue(sut.attachButton.isEnabled)
        XCTAssertNotNil(sut.attachButton.menu)
    }
}

@MainActor
final class IPadOmnibarDraftTests: XCTestCase {

    func testSwitchingTabsRestoresEachDraftTextAndAttachments() throws {
        let (controller, view, window) = try makeController()
        defer { window.isHidden = true }
        let first = Tab()
        let second = Tab()
        controller.bindIPadDraft(to: first)
        expand(controller, view)
        enter("First draft", in: controller, view)
        let image = UIGraphicsImageRenderer(size: CGSize(width: 2, height: 2)).image { $0.fill(CGRect(x: 0, y: 0, width: 2, height: 2)) }
        view.attachmentsStripView.addAttachment(.image(AIChatImageAttachment(image: image, fileName: "first.jpg")))

        controller.endEditing()
        controller.cancel()
        expand(controller, view)
        XCTAssertEqual(view.aiChatTextView.text, "First draft")
        XCTAssertEqual(view.attachmentsStripView.attachments.map(\.fileName), ["first.jpg"])
        let url = try XCTUnwrap(UTIFooterMessageMapper().attachmentPrivacyMessage().link?.url)
        view.onFooterLinkTapped?(.attachmentPrivacy, url)
        controller.endEditing()
        controller.cancel()

        controller.bindIPadDraft(to: second)
        expand(controller, view)
        XCTAssertEqual(view.aiChatTextView.text, "")
        XCTAssertTrue(view.attachmentsStripView.attachments.isEmpty)
        enter("Second draft", in: controller, view)
        view.attachmentsStripView.addAttachment(file(named: "second.pdf"))

        controller.bindIPadDraft(to: first)
        expand(controller, view)
        XCTAssertEqual(view.aiChatTextView.text, "First draft")
        XCTAssertEqual(view.attachmentsStripView.attachments.map(\.fileName), ["first.jpg"])
        XCTAssertEqual(view.textField.alpha, 0)
        controller.bindIPadDraft(to: second)
        expand(controller, view)
        XCTAssertEqual(view.aiChatTextView.text, "Second draft")
        XCTAssertEqual(view.attachmentsStripView.attachments.map(\.fileName), ["second.pdf"])
    }

    func testClearThenReopenDoesNotRestoreOldText() throws {
        for mode in [TextEntryMode.search, .aiChat] {
            let (controller, view, window) = try makeController()
            defer { window.isHidden = true }
            controller.bindIPadDraft(to: Tab())
            expand(controller, view)
            enter("Clear me", in: controller, view)
            if mode == .search {
                controller.endEditing()
                controller.setSelectedTextEntryMode(mode)
            }

            view.onClearButtonPressed?()
            controller.endEditing()
            controller.cancel()
            expand(controller, view)

            XCTAssertEqual(view.aiChatTextView.text, "", "Mode: \(mode)")
            XCTAssertEqual(view.textField.alpha, 1, "Mode: \(mode)")
        }
    }

    func testNewSearchTextTransfersToAIInsteadOfRestoringOldDraft() throws {
        let (controller, view, window) = try makeController()
        defer { window.isHidden = true }
        controller.bindIPadDraft(to: Tab())
        expand(controller, view)
        enter("Old AI draft", in: controller, view)
        controller.setSelectedTextEntryMode(.search)
        expectation(for: NSPredicate { _, _ in
            view.textField.isFirstResponder && view.onCollapseAnimationCompleted == nil
        }, evaluatedWith: nil)
        waitForExpectations(timeout: 2)
        XCTAssertEqual(controller.selectedTextEntryMode, .search)
        _ = controller.textField(view.textField, shouldChangeCharactersIn: NSRange(location: 0, length: 0), replacementString: "New search text")
        controller.updateQuery("New search text")
        XCTAssertEqual(view.textField.text, "New search text")

        controller.setSelectedTextEntryMode(.aiChat)
        expectation(for: NSPredicate { _, _ in
            view.aiChatTextView.isFirstResponder && view.isSearchAreaExpanded
        }, evaluatedWith: nil)
        waitForExpectations(timeout: 2)

        XCTAssertEqual(view.aiChatTextView.text, "New search text")
    }

    func testTabSwitchCancelsPendingSearchModeTransfer() throws {
        let (controller, view, window) = try makeController()
        defer { window.isHidden = true }
        let origin = Tab()
        controller.bindIPadDraft(to: origin)
        expand(controller, view)
        enter("Origin draft", in: controller, view)
        controller.setSelectedTextEntryMode(.search)
        XCTAssertNotNil(view.onCollapseAnimationCompleted)

        controller.bindIPadDraft(to: Tab())
        controller.updateQuery("Destination search")
        view.onCollapseAnimationCompleted?()

        XCTAssertEqual(view.textField.text, "Destination search")
        XCTAssertFalse(view.textField.isFirstResponder)
        controller.bindIPadDraft(to: origin)
        expand(controller, view)
        XCTAssertEqual(view.aiChatTextView.text, "Origin draft")
    }

    func testSendWithAStaleTabChipSubmitsThePromptOnce() throws {
        for prompt in ["Summarize this page", "https://example.com/path"] {
            let (controller, view, window) = try makeController()
            defer { window.isHidden = true }
            let delegate = MockOmniBarDelegate()
            var submissionCount = 0
            delegate.onPromptSubmittedAction = { submissionCount += 1 }
            controller.omniDelegate = delegate
            expand(controller, view)
            let staleTab = UnifiedToggleInputTabAttachment(tabId: "closed-tab",
                                                           title: "Closed tab",
                                                           url: try XCTUnwrap(URL(string: "https://example.com/closed")),
                                                           source: .tabPicker)
            view.attachmentsStripView.addAttachment(.tab(staleTab))
            enter(prompt, in: controller, view)
            XCTAssertTrue(view.aiChatSendButton.isEnabled)

            view.aiChatSendButton.sendActions(for: .primaryActionTriggered)

            XCTAssertEqual(submissionCount, 1)
            XCTAssertEqual(delegate.promptQuery, prompt)
            XCTAssertFalse(delegate.wasOnOmniQuerySubmittedCalled)
            XCTAssertTrue(view.attachmentsStripView.attachments.isEmpty)
        }
    }

    func testSynchronousTabSwitchDuringSubmissionPreservesDestinationAndSubmittedPayload() throws {
        for usesLegacyTextField in [false, true] {
            let (controller, view, window) = try makeController()
            defer { window.isHidden = true }
            let origin = Tab()
            let destination = Tab()
            let delegate = MockOmniBarDelegate()
            controller.omniDelegate = delegate
            controller.bindIPadDraft(to: destination)
            expand(controller, view)
            enter("Destination draft", in: controller, view)
            view.attachmentsStripView.addAttachment(file(named: "destination.pdf"))
            controller.bindIPadDraft(to: origin)
            expand(controller, view)
            enter("Submitted prompt", in: controller, view)
            view.attachmentsStripView.addAttachment(file(named: "origin.pdf"))
            delegate.onPromptSubmittedAction = {
                controller.bindIPadDraft(to: destination)
                self.expand(controller, view)
            }

            if usesLegacyTextField {
                controller.endEditing()
                view.setSearchAreaExpanded(false, animated: false)
                view.textField.text = "Submitted prompt"
                controller.onQuerySubmitted()
            } else {
                view.aiChatSendButton.sendActions(for: .primaryActionTriggered)
            }

            XCTAssertEqual(delegate.promptQuery, "Submitted prompt", "Legacy: \(usesLegacyTextField)")
            XCTAssertEqual(delegate.promptControlValues?.selectedAttachments.files?.map(\.fileName), ["origin.pdf"], "Legacy: \(usesLegacyTextField)")
            XCTAssertEqual(view.aiChatTextView.text, "Destination draft", "Legacy: \(usesLegacyTextField)")
            XCTAssertEqual(view.attachmentsStripView.attachments.map(\.fileName), ["destination.pdf"], "Legacy: \(usesLegacyTextField)")
            controller.bindIPadDraft(to: origin)
            expand(controller, view)
            XCTAssertEqual(view.aiChatTextView.text, "", "Legacy: \(usesLegacyTextField)")
            XCTAssertTrue(view.attachmentsStripView.attachments.isEmpty, "Legacy: \(usesLegacyTextField)")
        }
    }

    private func makeController() throws -> (DefaultOmniBarViewController, DefaultOmniBarView, UIWindow) {
        let controller = DefaultOmniBarViewController(
            dependencies: MockOmnibarDependency(
                aiChatSettings: MockAIChatSettingsProvider(isAIChatSearchInputUserSettingsEnabled: true),
                userInterfaceIdiomProvider: DraftIPadIdiomProvider()
            ),
            isFloatingUIEnabled: false
        )
        controller.loadViewIfNeeded()
        controller.enterPadState()
        let view = try XCTUnwrap(controller.view as? DefaultOmniBarView)
        view.setLayoutMode(.expandedPad)
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 1024, height: 768))
        window.rootViewController = controller
        window.makeKeyAndVisible()
        return (controller, view, window)
    }

    private func expand(_ controller: DefaultOmniBarViewController, _ view: DefaultOmniBarView) {
        controller.setSelectedTextEntryMode(.aiChat)
        view.setSearchAreaExpanded(true, animated: false)
    }

    private func enter(_ text: String, in controller: DefaultOmniBarViewController, _ view: DefaultOmniBarView) {
        view.aiChatTextView.text = text
        controller.textViewDidChange(view.aiChatTextView)
    }

    private func file(named name: String) -> UnifiedToggleInputAttachment {
        .file(AIChatFileAttachment(data: Data([1]), fileName: name, mimeType: "application/pdf"))
    }
}

@MainActor
final class IPadOmnibarPastedTextTests: XCTestCase {

    private var window: UIWindow?
    private let pixels = PixelKitMock()
    private let termsSuiteName = "IPadOmnibarPastedTextTests.terms"

    override func setUp() {
        super.setUp()
        UserDefaults(suiteName: termsSuiteName)?.removePersistentDomain(forName: termsSuiteName)
    }

    override func tearDown() {
        window?.isHidden = true
        window = nil
        UserDefaults(suiteName: termsSuiteName)?.removePersistentDomain(forName: termsSuiteName)
        super.tearDown()
    }

    // MARK: - Interception

    func testPasteBelowThresholdStaysInline() throws {
        let (controller, view) = try makeController()
        expand(controller, view)

        XCTAssertTrue(paste(text(length: 3_999), into: controller, view))
        XCTAssertTrue(view.attachmentsStripView.attachments.isEmpty)
    }

    func testPasteAtThresholdBecomesChipAndIsNotInserted() throws {
        let (controller, view) = try makeController()
        expand(controller, view)
        let pasted = text(length: 4_000)

        XCTAssertFalse(paste(pasted, into: controller, view))
        XCTAssertEqual(view.attachmentsStripView.attachments.compactMap(\.pastedText).map(\.content), [pasted])
        XCTAssertEqual(view.aiChatTextView.text, "")
    }

    func testPasteInSearchModeStaysInline() throws {
        let (controller, view) = try makeController()
        expand(controller, view)
        controller.setSelectedTextEntryMode(.search)

        XCTAssertTrue(paste(text(length: 4_100), into: controller, view))
        XCTAssertTrue(view.attachmentsStripView.attachments.isEmpty)
    }

    // MARK: - Over the limit

    func testOverLimitShowsErrorAloneOverTermsBlocksSendAndKeepsReturnAsNewLine() throws {
        let (controller, view) = try makeController(flags: [.duckAINativeTermsOfService])
        let delegate = MockOmniBarDelegate()
        controller.omniDelegate = delegate
        expand(controller, view)
        XCTAssertEqual(view.visibleFooterMessages.map(\.id), [.termsConsent])

        XCTAssertFalse(paste(text(length: 16_100), into: controller, view))
        let chipID = try XCTUnwrap(view.attachmentsStripView.attachments.first?.id)
        let chip = try XCTUnwrap(pastedTextChip(in: view))

        XCTAssertEqual(view.visibleFooterMessages.map(\.id), [.promptTooLong])
        XCTAssertEqual(view.visibleFooterMessages.first?.message.title, "Please try a shorter message. 16100/16000")
        XCTAssertFalse(view.aiChatSendButton.isEnabled)
        XCTAssertEqual(chip.subviews[0].layer.borderColor, UIColor(designSystemColor: .lines).cgColor, "The pasted-text chip stays grey while the prompt is too long")
        XCTAssertEqual(view.aiChatSendButton.title(for: .normal), UserText.duckAIAskButtonTitle, "Ask stays while the error hides the disclaimer")
        XCTAssertEqual(view.aiChatTextView.keyboardType, .default, "Return keeps adding a new line while the error hides the disclaimer")
        XCTAssertTrue(pressReturn(controller, view))
        view.aiChatSendButton.sendActions(for: .primaryActionTriggered)
        XCTAssertFalse(delegate.wasOnPromptSubmittedCalled)

        view.attachmentsStripView.removeAttachment(id: chipID, isUserInitiated: true)

        XCTAssertEqual(view.visibleFooterMessages.map(\.id), [.termsConsent])
        XCTAssertEqual(view.aiChatSendButton.title(for: .normal), UserText.duckAIAskButtonTitle)
    }

    func testTooLongErrorReadsTheSameWhetherTheExcessIsPastedOrTyped() throws {
        let (pastedController, pastedView) = try makeController()
        expand(pastedController, pastedView)
        XCTAssertFalse(paste(text(length: 16_100), into: pastedController, pastedView))
        XCTAssertEqual(pastedView.attachmentsStripView.attachments.count, 1)

        let (typedController, typedView) = try makeController()
        expand(typedController, typedView)
        enter(text(length: 16_100), in: typedController, typedView)
        XCTAssertTrue(typedView.attachmentsStripView.attachments.isEmpty)

        let pasted = try XCTUnwrap(pastedView.visibleFooterMessages.first)
        let typed = try XCTUnwrap(typedView.visibleFooterMessages.first)
        XCTAssertEqual(pasted.id, .promptTooLong)
        XCTAssertEqual(pasted.message, typed.message)
        XCTAssertEqual(typed.message.title, "Please try a shorter message. 16100/16000")
        XCTAssertNil(typed.message.subtitle)
        XCTAssertNil(typed.message.primaryAction, "No Edit action, pasted or not")
    }

    func testOverLimitWithTermsAcceptedBlocksReturnAndSend() throws {
        let (controller, view) = try makeController()
        let delegate = MockOmniBarDelegate()
        controller.omniDelegate = delegate
        expand(controller, view)
        XCTAssertFalse(paste(text(length: 16_100), into: controller, view))

        XCTAssertFalse(pressReturn(controller, view), "Return is consumed, not inserted")
        view.aiChatSendButton.sendActions(for: .primaryActionTriggered)

        XCTAssertFalse(delegate.wasOnPromptSubmittedCalled)
        XCTAssertFalse(delegate.wasOnOmniQuerySubmittedCalled)
        XCTAssertEqual(view.visibleFooterMessages.map(\.id), [.promptTooLong])
        XCTAssertEqual(view.attachmentsStripView.attachments.count, 1, "The draft stays for the user to fix")
    }

    func testTypingOverTheLimitAfterAChipShowsTheErrorAndTypingBackClearsIt() throws {
        let (controller, view) = try makeController()
        expand(controller, view)
        XCTAssertFalse(paste(text(length: 15_900), into: controller, view))
        XCTAssertTrue(view.visibleFooterMessages.isEmpty)

        enter(String(repeating: "a", count: 101), in: controller, view)
        XCTAssertEqual(view.visibleFooterMessages.first?.message.title, "Please try a shorter message. 16001/16000")
        XCTAssertFalse(view.aiChatSendButton.isEnabled)

        enter(String(repeating: "a", count: 100), in: controller, view)
        XCTAssertTrue(view.visibleFooterMessages.isEmpty)
        XCTAssertTrue(view.aiChatSendButton.isEnabled)
    }

    // MARK: - Submission

    func testSubmitMeasuresTheSentTextNotTheLastTypedDraft() throws {
        let (controller, view) = try makeController()
        let delegate = MockOmniBarDelegate()
        controller.omniDelegate = delegate
        expand(controller, view)

        controller.submitAIChatQuery(text(length: 16_001))
        XCTAssertFalse(delegate.wasOnPromptSubmittedCalled, "Set without typing, so only the submit measures it")

        controller.submitAIChatQuery(text(length: 100))
        XCTAssertTrue(delegate.wasOnPromptSubmittedCalled)
    }

    func testURLShapedPromptWithoutAttachmentsNavigates() throws {
        let (controller, view) = try makeController()
        let delegate = MockOmniBarDelegate()
        controller.omniDelegate = delegate
        expand(controller, view)
        enter("https://example.com/path", in: controller, view)

        XCTAssertFalse(pressReturn(controller, view))

        XCTAssertTrue(delegate.wasOnOmniQuerySubmittedCalled)
        XCTAssertFalse(delegate.wasOnPromptSubmittedCalled)
    }

    func testURLShapedPromptNavigatesAgainAfterLastChipRemoved() throws {
        let (controller, view) = try makeController()
        let delegate = MockOmniBarDelegate()
        controller.omniDelegate = delegate
        expand(controller, view)
        XCTAssertFalse(paste(text(length: 4_100), into: controller, view))
        let chipID = try XCTUnwrap(view.attachmentsStripView.attachments.first?.id)
        view.attachmentsStripView.removeAttachment(id: chipID, isUserInitiated: true)
        enter("https://example.com/path", in: controller, view)

        XCTAssertFalse(pressReturn(controller, view))

        XCTAssertTrue(delegate.wasOnOmniQuerySubmittedCalled)
        XCTAssertFalse(delegate.wasOnPromptSubmittedCalled)
    }

    func testURLShapedPromptWithChipSubmitsToDuckAIWithPastedText() throws {
        let (controller, view) = try makeController()
        let delegate = MockOmniBarDelegate()
        controller.omniDelegate = delegate
        expand(controller, view)
        let pasted = text(length: 4_100)
        XCTAssertFalse(paste(pasted, into: controller, view))
        enter("https://example.com/path", in: controller, view)

        XCTAssertFalse(pressReturn(controller, view))

        XCTAssertTrue(delegate.wasOnPromptSubmittedCalled)
        XCTAssertFalse(delegate.wasOnOmniQuerySubmittedCalled)
        XCTAssertEqual(delegate.promptQuery, "https://example.com/path")
        XCTAssertEqual(delegate.promptControlValues?.selectedAttachments.textPasted?.map(\.content), [pasted])
        let controlValues = try XCTUnwrap(delegate.promptControlValues)
        XCTAssertFalse(DuckAIPromptFlowStart(controlValues: controlValues, tools: nil).attachmentsSelected, "A paste is prompt text")
    }

    func testURLShapedPromptWithImageSubmitsToDuckAIWithImage() throws {
        let (controller, view) = try makeController(flags: [])
        let delegate = MockOmniBarDelegate()
        controller.omniDelegate = delegate
        expand(controller, view)
        let image = UIGraphicsImageRenderer(size: CGSize(width: 2, height: 2)).image { $0.fill(CGRect(x: 0, y: 0, width: 2, height: 2)) }
        view.attachmentsStripView.addAttachment(.image(AIChatImageAttachment(image: image, fileName: "photo.jpg")))
        enter("https://example.com/path", in: controller, view)

        XCTAssertFalse(pressReturn(controller, view))

        XCTAssertTrue(delegate.wasOnPromptSubmittedCalled)
        XCTAssertFalse(delegate.wasOnOmniQuerySubmittedCalled)
        XCTAssertEqual(delegate.promptControlValues?.selectedAttachments.images?.count, 1)
        let controlValues = try XCTUnwrap(delegate.promptControlValues)
        XCTAssertTrue(DuckAIPromptFlowStart(controlValues: controlValues, tools: nil).attachmentsSelected)
    }

    // MARK: - Sheet

    func testSavingInTheSheetReplacesTheChipAndRestoresTheInput() throws {
        let (controller, view) = try makeController()
        expand(controller, view)
        XCTAssertFalse(paste(text(length: 4_100), into: controller, view))
        let chipID = try XCTUnwrap(view.attachmentsStripView.attachments.first?.id)

        view.attachmentsStripView.onAttachmentTapped?(chipID)
        let sheet = try XCTUnwrap(controller.presentedViewController as? PastedTextSheetHostingController)
        controller.setSelectedTextEntryMode(.search)
        view.setSearchAreaExpanded(false, animated: false)
        let edited = text(length: 4_200)
        sheet.finish(.saved(AIChatPastedText(content: edited)))

        XCTAssertEqual(view.attachmentsStripView.attachments.compactMap(\.pastedText).map(\.content), [edited])
        XCTAssertNotEqual(view.attachmentsStripView.attachments.first?.id, chipID, "A saved edit is a new value")
        XCTAssertEqual(controller.selectedTextEntryMode, .aiChat)
        XCTAssertTrue(view.isSearchAreaExpanded)
    }

    func testCancellingTheSheetKeepsTheChipAndRestoresTheInput() throws {
        let (controller, view) = try makeController()
        expand(controller, view)
        let pasted = text(length: 4_100)
        XCTAssertFalse(paste(pasted, into: controller, view))
        let chipID = try XCTUnwrap(view.attachmentsStripView.attachments.first?.id)

        view.attachmentsStripView.onAttachmentTapped?(chipID)
        let sheet = try XCTUnwrap(controller.presentedViewController as? PastedTextSheetHostingController)
        controller.setSelectedTextEntryMode(.search)
        view.setSearchAreaExpanded(false, animated: false)
        sheet.finish(.unchanged)

        XCTAssertEqual(view.attachmentsStripView.attachments.map(\.id), [chipID])
        XCTAssertEqual(view.attachmentsStripView.attachments.first?.pastedText?.content, pasted)
        XCTAssertEqual(controller.selectedTextEntryMode, .aiChat)
        XCTAssertTrue(view.isSearchAreaExpanded)
    }

    func testReviewingAChipInTheSheetKeepsTheInputOutcomeOpen() throws {
        let (controller, view) = try makeController()
        controller.omniDelegate = MockOmniBarDelegate()
        expand(controller, view)
        XCTAssertFalse(paste(text(length: 4_100), into: controller, view))
        let chipID = try XCTUnwrap(view.attachmentsStripView.attachments.first?.id)

        view.attachmentsStripView.onAttachmentTapped?(chipID)
        let sheet = try XCTUnwrap(controller.presentedViewController as? PastedTextSheetHostingController)
        controller.setSelectedTextEntryMode(.search)
        view.setSearchAreaExpanded(false, animated: false)
        sheet.finish(.unchanged)
        XCTAssertTrue(inputOutcomes.isEmpty, "Reviewing a chip is not an abandon")

        enter("summarize", in: controller, view)
        XCTAssertFalse(pressReturn(controller, view))

        XCTAssertEqual(inputOutcomes.map { $0["outcome"] }, ["prompt_submitted"])
    }

    // MARK: - Helpers

    private var inputOutcomes: [[String: String]] {
        pixels.actualFireCalls.filter { $0.pixel.name == DuckAiInputOutcomeEvent.pixelName }.compactMap(\.pixel.parameters)
    }

    private func pastedTextChip(in view: UIView) -> UnifiedToggleInputAttachmentThumbnailView? {
        for subview in view.subviews {
            if let chip = subview as? UnifiedToggleInputAttachmentThumbnailView { return chip }
            if let chip = pastedTextChip(in: subview) { return chip }
        }
        return nil
    }

    private func makeController(flags: [FeatureFlag] = []) throws -> (DefaultOmniBarViewController, DefaultOmniBarView) {
        let featureFlagger = MockFeatureFlagger()
        featureFlagger.enabledFeatureFlags = flags
        let controller = DefaultOmniBarViewController(
            dependencies: MockOmnibarDependency(
                featureFlagger: featureFlagger,
                aiChatSettings: MockAIChatSettingsProvider(isAIChatSearchInputUserSettingsEnabled: true),
                userInterfaceIdiomProvider: DraftIPadIdiomProvider()
            ),
            isFloatingUIEnabled: false,
            termsOfServiceStore: DuckAiTermsOfServiceStore(keyValueStore: try XCTUnwrap(UserDefaults(suiteName: termsSuiteName))),
            inputOutcomePixelFiring: UTIPixelFiring(pixelKit: { [pixels] in pixels })
        )
        controller.loadViewIfNeeded()
        controller.enterPadState()
        let view = try XCTUnwrap(controller.view as? DefaultOmniBarView)
        view.setLayoutMode(.expandedPad)
        // The sheet is presented from the key window of the bar's scene, so the window needs one.
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        window.frame = CGRect(x: 0, y: 0, width: 1024, height: 768)
        window.rootViewController = controller
        window.makeKeyAndVisible()
        self.window = window
        return (controller, view)
    }

    private func expand(_ controller: DefaultOmniBarViewController, _ view: DefaultOmniBarView) {
        controller.setSelectedTextEntryMode(.aiChat)
        view.setSearchAreaExpanded(true, animated: false)
    }

    private func enter(_ text: String, in controller: DefaultOmniBarViewController, _ view: DefaultOmniBarView) {
        view.aiChatTextView.text = text
        controller.textViewDidChange(view.aiChatTextView)
    }

    /// What UIKit asks before inserting a paste; `true` means the text goes in as typed text.
    private func paste(_ text: String, into controller: DefaultOmniBarViewController, _ view: DefaultOmniBarView) -> Bool {
        let end = (view.aiChatTextView.text as NSString).length
        return controller.textView(view.aiChatTextView, shouldChangeTextIn: NSRange(location: end, length: 0), replacementText: text)
    }

    private func pressReturn(_ controller: DefaultOmniBarViewController, _ view: DefaultOmniBarView) -> Bool {
        let end = (view.aiChatTextView.text as NSString).length
        return controller.textView(view.aiChatTextView, shouldChangeTextIn: NSRange(location: end, length: 0), replacementText: "\n")
    }

    private func text(length: Int) -> String {
        String(repeating: "x", count: length)
    }
}

@MainActor
final class IPadOmnibarAttachmentControllerPastedTextTests: XCTestCase {

    private var sut: IPadOmnibarAttachmentController!
    private var strip: UnifiedToggleInputAttachmentsStripView!
    private var pixels: PixelKitMock!
    private var window: UIWindow!

    override func setUp() {
        super.setUp()
        let store = UTIModelStore(
            modelsService: StubAttachmentModelsService(),
            preferences: StubAttachmentPreferences(),
            subscriptionManager: SubscriptionManagerMock(),
            isUpdatedModelPickerEnabled: false
        )
        strip = UnifiedToggleInputAttachmentsStripView()
        pixels = PixelKitMock()
        sut = IPadOmnibarAttachmentController(store: store, pixelFiring: pixels)
        sut.attachmentsStripView = strip
        window = UIWindow(frame: CGRect(x: 0, y: 0, width: 1024, height: 768))
        window.rootViewController = UIViewController()
        window.makeKeyAndVisible()
        sut.presenterProvider = { [window] in window?.rootViewController }
    }

    override func tearDown() {
        window.isHidden = true
        window = nil
        sut = nil
        strip = nil
        pixels = nil
        super.tearDown()
    }

    func testAddingPastedTextFiresAttachedPixelForTheAddressBar() {
        var expandRequests = 0
        sut.onExpandRequested = { expandRequests += 1 }

        sut.addPastedText("pasted")

        XCTAssertEqual(strip.attachments.compactMap(\.pastedText).map(\.content), ["pasted"])
        XCTAssertEqual(sut.encodedAttachments.textPasted?.map(\.content), ["pasted"])
        XCTAssertEqual(expandRequests, 1)
        XCTAssertEqual(firedPixels.map(\.name), ["aichat_unified_input_pasted_text_attached"])
        XCTAssertEqual(firedPixels.map(\.surface), ["address_bar"])
    }

    func testRemovingAChipByTheUserFiresRemovedPixelOnlyForTheAddressBar() throws {
        sut.addPastedText("pasted")
        let id = try XCTUnwrap(strip.attachments.first?.id)

        strip.removeAttachment(id: id)
        XCTAssertEqual(firedPixels.count, 1, "A programmatic removal is not reported")

        sut.addPastedText("again")
        let secondID = try XCTUnwrap(strip.attachments.first?.id)
        strip.removeAttachment(id: secondID, isUserInitiated: true)

        XCTAssertEqual(firedPixels.last?.name, "aichat_unified_input_pasted_text_removed")
        XCTAssertEqual(firedPixels.last?.surface, "address_bar")
    }

    func testOpeningAndSavingTheSheetReportsOpenedThenEditedAndCallsDismissed() throws {
        sut.addPastedText("pasted")
        let id = try XCTUnwrap(strip.attachments.first?.id)
        var limitRequests: [String] = []
        sut.pastedTextSheetMode = { limitRequests.append($0.content); return .editable(limit: 12) }
        var dismissals = 0
        sut.onPastedTextSheetDismissed = { dismissals += 1 }

        sut.presentPastedTextSheet(id: id)
        let sheet = try XCTUnwrap(window.rootViewController?.presentedViewController as? PastedTextSheetHostingController)
        XCTAssertEqual(limitRequests, ["pasted"])
        sheet.finish(.saved(AIChatPastedText(content: "edited")))

        XCTAssertEqual(strip.attachments.compactMap(\.pastedText).map(\.content), ["edited"])
        XCTAssertEqual(sut.encodedAttachments.textPasted?.map(\.content), ["edited"])
        XCTAssertEqual(firedPixels.map(\.name), [
            "aichat_unified_input_pasted_text_attached",
            "aichat_unified_input_pasted_text_sheet_opened",
            "aichat_unified_input_pasted_text_edited"
        ])
        XCTAssertEqual(dismissals, 1)
    }

    func testClosingTheSheetUnchangedKeepsTheChipAndReportsNoEdit() throws {
        sut.addPastedText("pasted")
        let id = try XCTUnwrap(strip.attachments.first?.id)
        var dismissals = 0
        sut.onPastedTextSheetDismissed = { dismissals += 1 }

        sut.presentPastedTextSheet(id: id)
        let sheet = try XCTUnwrap(window.rootViewController?.presentedViewController as? PastedTextSheetHostingController)
        sheet.finish(.unchanged)

        XCTAssertEqual(strip.attachments.map(\.id), [id])
        XCTAssertEqual(firedPixels.map(\.name), ["aichat_unified_input_pasted_text_attached", "aichat_unified_input_pasted_text_sheet_opened"])
        XCTAssertEqual(dismissals, 1)
    }

    func testSavingAfterTheChipIsGoneReportsNoEdit() throws {
        sut.addPastedText("pasted")
        let id = try XCTUnwrap(strip.attachments.first?.id)
        var dismissals = 0
        sut.onPastedTextSheetDismissed = { dismissals += 1 }

        sut.presentPastedTextSheet(id: id)
        let sheet = try XCTUnwrap(window.rootViewController?.presentedViewController as? PastedTextSheetHostingController)
        sut.resetSelection()
        sheet.finish(.saved(AIChatPastedText(content: "edited")))

        XCTAssertTrue(strip.attachments.isEmpty)
        XCTAssertEqual(firedPixels.map(\.name), ["aichat_unified_input_pasted_text_attached", "aichat_unified_input_pasted_text_sheet_opened"])
        XCTAssertEqual(dismissals, 1)
    }

    func testTappingANonPastedChipOpensNothing() {
        strip.addAttachment(.file(AIChatFileAttachment(data: Data([1]), fileName: "doc.pdf", mimeType: "application/pdf")))

        strip.onAttachmentTapped?(strip.attachments[0].id)

        XCTAssertNil(window.rootViewController?.presentedViewController)
        XCTAssertTrue(firedPixels.isEmpty)
    }

    private var firedPixels: [(name: String, surface: String?)] {
        pixels.actualFireCalls.map { ($0.pixel.name, $0.pixel.parameters?["surface"]) }
    }
}

private struct DraftIPadIdiomProvider: UserInterfaceIdiomProviding {
    let userInterfaceIdiom: UIUserInterfaceIdiom = .pad
}

private struct StubTabAttachmentFeature: AIChatContextualAttachMoreTabsFeatureProviding {
    let limit: Int?
    let onTabAttachmentRecorded: () -> Void
    var state: AIChatContextualAttachMoreTabsState { limit.map { .available(maximumTabAttachmentCount: $0) } ?? .unavailable }
    func isDrawerPromoAvailable(isCurrentDisplay: Bool) -> Bool { false }
    func recordDrawerPromoDisplay() {}
    func dismissDrawerPromo() {}
    func recordTabAttachment() { onTabAttachmentRecorded() }
}

private final class StubAttachmentPreferences: AIChatPreferencesPersisting {
    var selectedReasoningEffort: String?
    var selectedModelId: String?
    var selectedModelShortName: String?
    var selectedReasoningMode: AIChatReasoningMode?
    var selectedTool: AIChatRAGTool?
    var selectedModelIdPublisher: AnyPublisher<String?, Never> { Empty().eraseToAnyPublisher() }
    var selectedReasoningEffortPublisher: AnyPublisher<String?, Never> { Empty().eraseToAnyPublisher() }
}

private final class StubAttachmentModelsService: AIChatModelsProviding {
    var result: Result<AIChatModelsResponse, Error> = .success(AIChatModelsResponse(models: []))

    func fetchModels() async throws -> AIChatModelsResponse { try result.get() }
}
