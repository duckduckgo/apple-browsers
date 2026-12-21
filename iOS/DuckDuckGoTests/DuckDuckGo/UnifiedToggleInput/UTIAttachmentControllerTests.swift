//
//  UTIAttachmentControllerTests.swift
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
import AppTelemetry
import UIKit
import XCTest
@testable import DuckDuckGo
@_spi(Testing) import PixelKit

/// Isolated unit tests for `UTIAttachmentController` — exercises the controller directly through
/// stub `ViewSurface` / `Environment` / `Callbacks`, without a live coordinator. Coordinator-level
/// wiring + policy construction stay covered by `UnifiedToggleInputCoordinatorAttachmentLimitsTests`.
@MainActor
final class UTIAttachmentControllerTests: XCTestCase {

    private var view: FakeAttachmentView!
    private var config: FakeEnvironmentConfig!
    private var callbackSpy: CallbackSpy!
    private var pixelKitMock: PixelKitMock!
    private var presentingWindow: UIWindow?
    private var recordingHost: RecordingPickerHost?
    private var filePickerSUT: UTIAttachmentController?
    private var temporaryDirectories: [URL] = []

    override func setUp() {
        super.setUp()
        pixelKitMock = PixelKitMock()
        view = FakeAttachmentView()
        config = FakeEnvironmentConfig()
        callbackSpy = CallbackSpy()
    }

    override func tearDown() {
        presentingWindow?.isHidden = true
        presentingWindow = nil
        recordingHost = nil
        filePickerSUT = nil
        temporaryDirectories.forEach { try? FileManager.default.removeItem(at: $0) }
        temporaryDirectories = []
        pixelKitMock = nil
        view = nil
        config = nil
        callbackSpy = nil
        super.tearDown()
    }

    // MARK: - Footer errors

    func testWhenFooterErrorsAreOnAndAnInvalidFileIsAddedThenFooterShowsItsMessageAndBannerStaysHidden() {
        let errors = enableFooterErrors()
        config.model = makeModel(supportsImageUpload: false, supportedFileTypes: ["application/pdf"])
        config.limits = makeLimits()
        let sut = makeController()

        sut.addFileAttachment(makeFileAttachment(pageCount: 9))

        XCTAssertTrue(view.attachments.first?.isInvalid == true)
        XCTAssertEqual(errors.persistentMessage, UserText.aiChatAttachmentFileTooManyPages(maxPagesPerFile: 8))
        XCTAssertNil(errors.temporaryMessage)
        XCTAssertNil(view.validationMessage)
    }

    func testWhenFooterErrorsAreOnAndLimitsAreNotLoadedThenPickAddsNoChipAndShowsTemporaryUnavailableError() {
        let errors = enableFooterErrors()
        config.model = makeModel(supportsImageUpload: false, supportedFileTypes: ["application/pdf"])
        config.limits = nil
        let sut = makeController()

        sut.addFileAttachment(makeFileAttachment())

        XCTAssertTrue(view.attachments.isEmpty)
        XCTAssertEqual(errors.temporaryMessage, UserText.aiChatAttachmentUnavailable)
        XCTAssertNil(errors.persistentMessage)
        XCTAssertNil(view.validationMessage)
    }

    func testWhenFooterErrorsAreOffAndLimitsAreNotLoadedThenPickAddsInvalidChipWithBanner() {
        config.model = makeModel(supportsImageUpload: false, supportedFileTypes: ["application/pdf"])
        config.limits = nil
        let sut = makeController()

        sut.addFileAttachment(makeFileAttachment())

        XCTAssertTrue(view.attachments.first?.isInvalid == true)
        XCTAssertEqual(view.validationMessage, UserText.aiChatAttachmentUnavailable)
    }

    func testWhenFooterErrorsAreOnAndAPasteIsRejectedThenItShowsAsTemporaryError() {
        let errors = enableFooterErrors()
        config.limits = makeLimits()
        let sut = makeController()

        sut.reportRejectedPastedFiles(reason: .fileCountLimit)

        XCTAssertEqual(errors.temporaryMessage, UserText.aiChatAttachmentFileCountLimit(maxFilesPerConversation: 3))
        XCTAssertNil(view.validationMessage)
    }

    func testWhenFooterErrorsAreOnThenSendTimeMessageStaysUntilTheDraftChanges() {
        let errors = enableFooterErrors()
        config.model = makeModel(supportsImageUpload: true)
        config.limits = makeLimits()
        let sut = makeController()

        sut.presentValidationError("Too many images")
        XCTAssertEqual(errors.persistentMessage, "Too many images")

        sut.addImageAttachment(image: UIImage(), fileName: "a.jpg")
        XCTAssertNil(errors.persistentMessage)
    }

    func testWhenFooterErrorsAreOnAndInputLeavesDuckAIThenErrorsClear() {
        let errors = enableFooterErrors()
        let sut = makeController()
        sut.presentValidationError("Too many images")
        sut.presentRejectionBanner("Rejected")

        config.inputMode = .search
        sut.syncValidationErrorForCurrentMode()

        XCTAssertNil(errors.message)
    }

    func testWhenFooterErrorsAreOnAndAnotherTabsDraftIsRestoredThenThePageTooLargeErrorClears() {
        let errors = enableFooterErrors()
        let sut = makeController()
        sut.setPageTooLargeErrorShown(true)
        XCTAssertEqual(errors.persistentMessage, UTIAttachmentController.pageTooLargeMessage)

        sut.replaceAllAttachments(with: [])

        XCTAssertNil(errors.message)
    }

    // MARK: - Hidden by model

    func testWhenFooterErrorsAreOnAndModelDropsFileSupportThenFileIsHiddenButKeptInTheDraft() {
        let errors = enableFooterErrors()
        config.model = makeModel(supportsImageUpload: false, supportedFileTypes: ["application/pdf"])
        config.limits = makeLimits()
        let sut = makeController()
        sut.addFileAttachment(makeFileAttachment())

        config.model = makeModel(supportsImageUpload: true)
        sut.removeUnsupportedAttachmentsForSelectedModel()

        XCTAssertTrue(view.attachments.isEmpty)
        XCTAssertEqual(sut.attachmentCount, 0)
        XCTAssertEqual(sut.draftAttachments.map(\.fileName), ["test.pdf"])
        XCTAssertEqual(errors.persistentMessage, UserText.aiChatAttachmentUnsupportedForSelectedModel)
    }

    func testWhenFooterErrorsAreOnAndModelRegainsFileSupportThenFileReturnsAndErrorClears() {
        let errors = enableFooterErrors()
        config.model = makeModel(supportsImageUpload: false, supportedFileTypes: ["application/pdf"])
        config.limits = makeLimits()
        let sut = makeController()
        sut.addFileAttachment(makeFileAttachment())
        config.model = makeModel(supportsImageUpload: true)
        sut.removeUnsupportedAttachmentsForSelectedModel()

        config.model = makeModel(supportsImageUpload: false, supportedFileTypes: ["application/pdf"])
        sut.removeUnsupportedAttachmentsForSelectedModel()

        XCTAssertEqual(view.attachments.map(\.fileName), ["test.pdf"])
        XCTAssertEqual(sut.attachmentCount, 1)
        XCTAssertNil(errors.message)
    }

    func testWhenFooterErrorsAreOnAndADraftIsRestoredUnderAModelThatCantTakeItsFileThenTheFileIsHidden() {
        let errors = enableFooterErrors()
        config.model = makeModel(supportsImageUpload: true)
        config.limits = makeLimits()
        let sut = makeController()

        sut.replaceAllAttachments(with: [.file(makeFileAttachment())])

        XCTAssertTrue(view.attachments.isEmpty)
        XCTAssertEqual(sut.draftAttachments.count, 1)
        XCTAssertEqual(errors.persistentMessage, UserText.aiChatAttachmentUnsupportedForSelectedModel)
    }

    func testWhenFooterErrorsAreOffAndModelDropsFileSupportThenFileIsRemoved() {
        config.model = makeModel(supportsImageUpload: false, supportedFileTypes: ["application/pdf"])
        config.limits = makeLimits()
        let sut = makeController()
        sut.addFileAttachment(makeFileAttachment())

        config.model = makeModel(supportsImageUpload: true)
        sut.removeUnsupportedAttachmentsForSelectedModel()

        XCTAssertTrue(view.attachments.isEmpty)
        XCTAssertTrue(sut.draftAttachments.isEmpty)
    }

    // MARK: - Images

    func testAddImageAttachment_whenModelSupportsImages_addsImageAndPersists() {
        config.model = makeModel(supportsImageUpload: true)
        config.limits = makeLimits()
        let sut = makeController()

        sut.addImageAttachment(image: UIImage(), fileName: "a.jpg")

        XCTAssertEqual(view.attachments.count, 1)
        XCTAssertTrue(view.attachments.first?.isImage == true)
        XCTAssertEqual(callbackSpy.onDraftChangedCount, 1)
    }

    func testAddImageAttachment_whenModelDoesNotSupportImages_isNoOp() {
        config.model = makeModel(supportsImageUpload: false)
        config.limits = makeLimits()
        let sut = makeController()

        sut.addImageAttachment(image: UIImage(), fileName: "a.jpg")

        XCTAssertTrue(view.attachments.isEmpty)
        XCTAssertEqual(callbackSpy.onDraftChangedCount, 0)
    }

    // MARK: - Files

    func testAddValidFileAttachment_addsFileAndFiresAttachedPixel() {
        config.model = makeModel(supportsImageUpload: false, supportedFileTypes: ["application/pdf"])
        config.limits = makeLimits()
        let sut = makeController()

        sut.addFileAttachment(makeFileAttachment())

        XCTAssertEqual(view.attachments.count, 1)
        XCTAssertFalse(view.attachments.first?.isInvalid == true)
        XCTAssertEqual(pixelKitMock.actualFireCalls.last?.pixel.name, Pixel.Event.unifiedToggleInputFileAttached.name)
        XCTAssertEqual(pixelKitMock.actualFireCalls.last?.additionalParameters?["source"], "file_picker")
    }

    func testAddInvalidFileAttachment_addsInvalidChipShowsErrorAndFiresValidationPixel() {
        config.model = makeModel(supportsImageUpload: false, supportedFileTypes: ["application/pdf"])
        config.limits = makeLimits()
        let sut = makeController()

        sut.addFileAttachment(makeFileAttachment(pageCount: 9)) // exceeds maxPagesPerFile (8)

        XCTAssertEqual(view.attachments.count, 1)
        XCTAssertTrue(view.attachments.first?.isInvalid == true)
        XCTAssertNotNil(view.validationMessage)
        XCTAssertEqual(pixelKitMock.actualFireCalls.last?.pixel.name, Pixel.Event.unifiedToggleInputFileValidationFailed.name)
        XCTAssertEqual(pixelKitMock.actualFireCalls.last?.additionalParameters?["source"], "file_picker")
    }

    func testAddPastedText_addsChipFiresAttachedPixelAndPersists() {
        config.limits = makeLimits()
        let sut = makeController()

        sut.addPastedText("a long paste")

        XCTAssertEqual(view.attachments.compactMap(\.pastedText).map(\.content), ["a long paste"])
        XCTAssertEqual(pixelKitMock.actualFireCalls.map(\.pixel.name), ["aichat_unified_input_pasted_text_attached"])
        XCTAssertEqual(pixelKitMock.actualFireCalls.last?.pixel.parameters, ["surface": "address_bar"])
        XCTAssertEqual(callbackSpy.onDraftChangedCount, 1)
        XCTAssertEqual(callbackSpy.onExpandIfNeededCount, 1)
    }

    func testPresentingTheSheetFiresSheetOpenedAndClosingUnchangedFiresNothingMore() throws {
        let host = makePresentingHost()
        config.presenter = host
        let sut = makeController()
        sut.addPastedText("original")
        let id = try XCTUnwrap(view.attachments.first?.id)
        let firedBefore = pixelKitMock.actualFireCalls.count

        sut.presentPastedTextSheet(id: id)
        let sheet = try XCTUnwrap(host.presentedViewController as? PastedTextSheetHostingController)
        XCTAssertEqual(pixelKitMock.actualFireCalls.dropFirst(firedBefore).map(\.pixel.name), ["aichat_unified_input_pasted_text_sheet_opened"])

        sheet.finish(.unchanged)

        XCTAssertEqual(pixelKitMock.actualFireCalls.count, firedBefore + 1)
        XCTAssertEqual(view.attachments.first?.pastedText?.content, "original")
        XCTAssertEqual(callbackSpy.onPastedTextSheetDismissedCount, 1)
    }

    func testSavingInTheSheetReplacesThePasteFiresEditedAndRestoresFocus() throws {
        let host = makePresentingHost()
        config.presenter = host
        let sut = makeController()
        sut.addPastedText("original")
        let id = try XCTUnwrap(view.attachments.first?.id)
        sut.presentPastedTextSheet(id: id)
        let sheet = try XCTUnwrap(host.presentedViewController as? PastedTextSheetHostingController)
        let draftChangesBefore = callbackSpy.onDraftChangedCount

        sheet.finish(.saved(AIChatPastedText(content: "edited")))

        XCTAssertEqual(pixelKitMock.actualFireCalls.last?.pixel.name, "aichat_unified_input_pasted_text_edited")
        XCTAssertEqual(view.attachments.first?.pastedText?.content, "edited")
        XCTAssertEqual(view.attachments.first?.id == id, false, "A saved edit is a new value with a new id")
        XCTAssertEqual(callbackSpy.onDraftChangedCount, draftChangesBefore + 1)
        XCTAssertEqual(callbackSpy.onPastedTextSheetDismissedCount, 1)
    }

    // MARK: - File picker source

    func testFilePickerFromNewChatHint_validPick_reportsNewChatHintEntryPoint() async throws {
        let picker = try presentFilePicker(entryPoint: .newChatHint)

        picker.delegate?.documentPicker?(picker, didPickDocumentsAt: [try makePDFFile()])

        let call = try await firstFireCall(named: Pixel.Event.unifiedToggleInputFileAttached.name)
        XCTAssertEqual(call.additionalParameters?["source"], "file_picker")
        XCTAssertEqual(call.additionalParameters?["entry_point"], "new_chat_hint")
    }

    func testFilePickerFromNewChatHint_tooLargePick_reportsNewChatHintEntryPoint() async throws {
        let picker = try presentFilePicker(entryPoint: .newChatHint)

        picker.delegate?.documentPicker?(picker, didPickDocumentsAt: [try makeOversizedFile()])

        let call = try await firstFireCall(named: Pixel.Event.unifiedToggleInputFileValidationFailed.name)
        XCTAssertEqual(call.additionalParameters?["source"], "file_picker")
        XCTAssertEqual(call.additionalParameters?["entry_point"], "new_chat_hint")
        XCTAssertEqual(call.additionalParameters?["reason"], "size_exceeded")
    }

    func testFilePickerAfterNewChatHintPickerCloses_reportsAttachmentMenuEntryPoint() async throws {
        let hintPicker = try presentFilePicker(entryPoint: .newChatHint)
        hintPicker.delegate?.documentPickerWasCancelled?(hintPicker)

        let picker = try presentFilePicker()
        picker.delegate?.documentPicker?(picker, didPickDocumentsAt: [try makeOversizedFile()])

        let call = try await firstFireCall(named: Pixel.Event.unifiedToggleInputFileValidationFailed.name)
        XCTAssertEqual(call.additionalParameters?["source"], "file_picker")
        XCTAssertEqual(call.additionalParameters?["entry_point"], "attachment_menu")
    }

    func testFilePickerCancel_callsOnCancelledOnlyForThatPicker() throws {
        var cancelCount = 0
        let hintPicker = try presentFilePicker(entryPoint: .newChatHint, onCancelled: { cancelCount += 1 })
        hintPicker.delegate?.documentPickerWasCancelled?(hintPicker)
        XCTAssertEqual(cancelCount, 1)
        XCTAssertEqual(callbackSpy.onExpandIfNeededCount, 1)

        let picker = try presentFilePicker()
        picker.delegate?.documentPickerWasCancelled?(picker)
        XCTAssertEqual(cancelCount, 1)
    }

    private func presentFilePicker(entryPoint: UTIAttachmentController.FilePickerEntryPoint = .attachmentMenu,
                                   onCancelled: (() -> Void)? = nil) throws -> UIDocumentPickerViewController {
        config.model = makeModel(supportsImageUpload: false, supportedFileTypes: ["application/pdf"])
        config.limits = makeLimits()
        let host = recordingHost ?? RecordingPickerHost()
        recordingHost = host
        config.presenter = host
        if filePickerSUT == nil { filePickerSUT = makeController() }
        filePickerSUT?.presentFilePicker(entryPoint: entryPoint, onCancelled: onCancelled)
        return try XCTUnwrap(host.presented as? UIDocumentPickerViewController)
    }

    /// The picked file is read off the main actor, so the pixel lands a moment after the pick.
    private func firstFireCall(named name: String) async throws -> ExpectedFireCall {
        for _ in 0..<100 {
            if let call = pixelKitMock.actualFireCalls.first(where: { $0.pixel.name == name }) { return call }
            try await Task.sleep(nanoseconds: 20_000_000)
        }
        return try XCTUnwrap(pixelKitMock.actualFireCalls.first(where: { $0.pixel.name == name }))
    }

    private func makePDFFile() throws -> URL {
        let url = temporaryFileURL(named: "hint.pdf")
        let data = UIGraphicsPDFRenderer(bounds: CGRect(x: 0, y: 0, width: 100, height: 100)).pdfData { context in
            context.beginPage()
        }
        try data.write(to: url)
        return url
    }

    /// Over the 5 MB limit in `makeLimits()`.
    private func makeOversizedFile() throws -> URL {
        let url = temporaryFileURL(named: "large.pdf")
        try Data(repeating: 0, count: 6 * 1_048_576).write(to: url)
        return url
    }

    private func temporaryFileURL(named name: String) -> URL {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        temporaryDirectories.append(directory)
        return directory.appendingPathComponent(name)
    }

    private func makePresentingHost() -> UIViewController {
        let host = UIViewController()
        let window = UIWindow(frame: UIScreen.main.bounds)
        window.rootViewController = host
        window.makeKeyAndVisible()
        presentingWindow = window
        return host
    }

    // MARK: - Remove / clear

    func testRemoveAttachment_removesFromViewAndPersists() {
        config.model = makeModel(supportsImageUpload: true)
        config.limits = makeLimits()
        let sut = makeController()
        sut.addImageAttachment(image: UIImage(), fileName: "a.jpg")
        let id = view.attachments.first!.id
        callbackSpy.onDraftChangedCount = 0

        sut.removeAttachment(id: id)

        XCTAssertTrue(view.attachments.isEmpty)
        XCTAssertEqual(callbackSpy.onDraftChangedCount, 1)
    }

    func testClearAttachments_removesAllAndClearsValidation() {
        config.model = makeModel(supportsImageUpload: true)
        config.limits = makeLimits()
        let sut = makeController()
        sut.addImageAttachment(image: UIImage(), fileName: "a.jpg")
        sut.addImageAttachment(image: UIImage(), fileName: "b.jpg")
        view.validationMessage = "stale error"

        sut.clearAttachments()

        XCTAssertTrue(view.attachments.isEmpty)
        XCTAssertNil(view.validationMessage)
    }

    // MARK: - Paste rejection banner

    func testReportRejectedPaste_showsTransientBannerAndFiresValidationPixelWithPasteSource() {
        config.model = makeModel(supportsImageUpload: false, supportedFileTypes: ["application/pdf"])
        config.limits = makeLimits()
        let sut = makeController()

        sut.reportRejectedPastedFiles(reason: .fileTooLarge)

        XCTAssertEqual(view.validationMessage, UserText.aiChatAttachmentFileTooLarge(maxFileSizeMB: 5))
        XCTAssertEqual(pixelKitMock.actualFireCalls.last?.pixel.name, Pixel.Event.unifiedToggleInputFileValidationFailed.name)
        XCTAssertEqual(pixelKitMock.actualFireCalls.last?.additionalParameters?["reason"], "size_exceeded")
        XCTAssertEqual(pixelKitMock.actualFireCalls.last?.additionalParameters?["source"], "paste")
        XCTAssertNil(pixelKitMock.actualFireCalls.last?.additionalParameters?["entry_point"])
    }

    func testTransientBanner_survivesValidationResyncWithNoInvalidAttachments() {
        config.model = makeModel(supportsImageUpload: false, supportedFileTypes: ["application/pdf"])
        config.limits = makeLimits()
        config.inputMode = .aiChat
        let sut = makeController()

        sut.reportRejectedPastedFiles(reason: .fileTooLarge)
        XCTAssertNotNil(view.validationMessage)

        // A re-sync with no attachment-derived error must fall back to the transient banner, not clear it.
        sut.syncValidationErrorForCurrentMode()

        XCTAssertNotNil(view.validationMessage)
    }

    // MARK: - Attach button presentation

    func testUpdateAttachButtonPresentation_hidesButtonWhenNoAttachmentSupport() {
        config.model = makeModel(supportsImageUpload: false, supportedFileTypes: [])
        config.limits = makeLimits()
        let sut = makeController()

        sut.updateAttachButtonPresentation()

        XCTAssertTrue(view.imageButtonHidden)
    }

    func testUpdateAttachButtonPresentation_whenUnavailableButtonShouldRemainVisible_showsDisabledButtonWithoutMenu() {
        config.model = makeModel(supportsImageUpload: false, supportedFileTypes: [])
        config.limits = makeLimits()
        config.keepsUnavailableAttachmentButtonVisible = true
        let sut = makeController()

        sut.updateAttachButtonPresentation()

        XCTAssertFalse(view.imageButtonHidden)
        XCTAssertFalse(view.imageButtonEnabled)
        XCTAssertNil(view.attachmentMenu)
    }

    func testUpdateAttachButtonPresentation_whenModelIsUnknown_hidesUnavailableButton() {
        config.model = nil
        config.limits = makeLimits()
        config.keepsUnavailableAttachmentButtonVisible = true
        let sut = makeController()

        sut.updateAttachButtonPresentation()

        XCTAssertTrue(view.imageButtonHidden)
        XCTAssertFalse(view.imageButtonEnabled)
        XCTAssertNil(view.attachmentMenu)
    }

    func testUpdateAttachButtonPresentation_disablesButtonWhileGenerating() {
        config.model = makeModel(supportsImageUpload: true)
        config.limits = makeLimits()
        view.isGenerating = true
        let sut = makeController()

        sut.updateAttachButtonPresentation()

        XCTAssertFalse(view.imageButtonHidden)
        XCTAssertFalse(view.imageButtonEnabled)
    }

    // MARK: - Simplified attach menu

    func testSimplifiedMenu_listsAttachmentsThenAddTabsThenTheToolsWithoutRecentTabs() throws {
        config.model = makeModel(supportsImageUpload: true, supportedFileTypes: ["application/pdf"])
        config.limits = makeLimits()
        enableTabAttachments()
        config.usesSimplifiedAttachMenu = true
        config.attachMenuTools = makeTools()
        let sut = makeController()

        sut.updateAttachButtonPresentation()

        let children = try XCTUnwrap(view.attachmentMenu?.children)
        let topLevelTitles = children.compactMap { ($0 as? UIAction)?.title }
        XCTAssertEqual(Array(topLevelTitles.suffix(1)), [UserText.aiChatAttachmentOptionAddTabs])
        XCTAssertFalse(children.contains { ($0 as? UIMenu)?.title == UserText.aiChatAttachmentRecentTabsSectionTitle })
        XCTAssertEqual(Array(topLevelTitles.prefix(3)), [UserText.aiChatAttachmentOptionTakePhoto,
                                                        UserText.aiChatAttachmentOptionAddImages,
                                                        UserText.aiChatAttachmentOptionAddFiles])
        let toolsSection = try XCTUnwrap(children.last as? UIMenu)
        XCTAssertTrue(toolsSection.options.contains(.displayInline))
        let toolActions = toolsSection.children.compactMap { $0 as? UIAction }
        XCTAssertEqual(toolActions.map(\.title),
                       [UserText.aiChatToolbarImageGenerationToolTitle, UserText.aiChatToolbarWebSearchToolTitle])
        if #available(iOS 16, *) {
            XCTAssertTrue(toolActions.allSatisfy { $0.subtitle == nil }, "Tool rows look like the attachment rows: title and icon only")
        }
    }

    func testSimplifiedMenuOff_keepsRecentTabsAndHasNoTools() throws {
        config.model = makeModel(supportsImageUpload: true)
        config.limits = makeLimits()
        enableTabAttachments()
        config.attachMenuTools = makeTools()
        let sut = makeController()

        sut.updateAttachButtonPresentation()

        let children = try XCTUnwrap(view.attachmentMenu?.children)
        XCTAssertTrue(children.contains { ($0 as? UIMenu)?.title == UserText.aiChatAttachmentRecentTabsSectionTitle })
        let topLevelTitles = children.compactMap { ($0 as? UIAction)?.title }
        XCTAssertTrue(topLevelTitles.contains(UserText.aiChatAttachmentOptionAttachPhoto))
        XCTAssertFalse(topLevelTitles.contains(UserText.aiChatToolbarWebSearchToolTitle))
        XCTAssertFalse(children.contains { ($0 as? UIMenu)?.children.contains { ($0 as? UIAction)?.title == UserText.aiChatToolbarWebSearchToolTitle } == true })
    }

    func testSimplifiedMenu_aToolKeepsTheButtonUsableForAModelWithoutAttachments() throws {
        config.model = makeModel(supportsImageUpload: false, supportedFileTypes: [])
        config.limits = makeLimits()
        config.usesSimplifiedAttachMenu = true
        config.attachMenuTools = makeTools(webSearchEnabled: true, createImageEnabled: false)
        let sut = makeController()

        sut.updateAttachButtonPresentation()

        XCTAssertFalse(view.imageButtonHidden)
        XCTAssertTrue(view.imageButtonEnabled)
        let children = try XCTUnwrap(view.attachmentMenu?.children)
        let attachmentRows = children.compactMap { $0 as? UIAction }
        XCTAssertTrue(attachmentRows.allSatisfy { $0.attributes.contains(.disabled) })
    }

    func testSimplifiedMenu_noEnabledToolAndNoAttachmentsHidesTheButton() {
        config.model = makeModel(supportsImageUpload: false, supportedFileTypes: [])
        config.limits = makeLimits()
        config.usesSimplifiedAttachMenu = true
        config.attachMenuTools = makeTools(webSearchEnabled: false, createImageEnabled: false)
        let sut = makeController()

        sut.updateAttachButtonPresentation()

        XCTAssertTrue(view.imageButtonHidden)
        XCTAssertNil(view.attachmentMenu)
    }

    func testSimplifiedMenu_disablesTheButtonWhileGeneratingEvenWithATool() {
        config.model = makeModel(supportsImageUpload: false, supportedFileTypes: [])
        config.limits = makeLimits()
        config.usesSimplifiedAttachMenu = true
        config.attachMenuTools = makeTools()
        view.isGenerating = true
        let sut = makeController()

        sut.updateAttachButtonPresentation()

        XCTAssertFalse(view.imageButtonHidden)
        XCTAssertFalse(view.imageButtonEnabled)
        XCTAssertNil(view.attachmentMenu)
    }

    func testSimplifiedMenu_selectingAToolRowForwardsItsIdentifier() throws {
        guard #available(iOS 16, *) else { throw XCTSkip("Performing a menu action needs iOS 16") }
        config.model = makeModel(supportsImageUpload: true)
        config.limits = makeLimits()
        config.usesSimplifiedAttachMenu = true
        var selected: [UTIToolsMenu.Item.Identifier] = []
        config.attachMenuTools = makeTools(onSelect: { selected.append($0) })
        let sut = makeController()
        sut.updateAttachButtonPresentation()

        let toolsSection = try XCTUnwrap(view.attachmentMenu?.children.last as? UIMenu)
        let webSearch = try XCTUnwrap(toolsSection.children.compactMap { $0 as? UIAction }
            .first { $0.title == UserText.aiChatToolbarWebSearchToolTitle })
        webSearch.performWithSender(nil, target: nil)

        XCTAssertEqual(selected, [.webSearch])
    }

    // MARK: - Unsupported-attachment pruning

    func testRemoveUnsupportedAttachmentsForSelectedModel_removesImageWhenModelLosesImageSupport() {
        config.model = makeModel(supportsImageUpload: true)
        config.limits = makeLimits()
        let sut = makeController()
        sut.addImageAttachment(image: UIImage(), fileName: "a.jpg")
        XCTAssertEqual(view.attachments.count, 1)

        config.model = makeModel(supportsImageUpload: false)
        sut.removeUnsupportedAttachmentsForSelectedModel()

        XCTAssertTrue(view.attachments.isEmpty)
    }

    // MARK: - Submission validation

    func testSubmissionValidationMessage_inSearchMode_returnsNil() {
        config.model = makeModel(supportsImageUpload: true)
        config.limits = makeLimits()
        let sut = makeController()

        XCTAssertNil(sut.submissionValidationMessage(mode: .search))
    }

    // MARK: - Tab attachments

    func testWhenDraftChangesWhilePickerIsOpenThenUnchangedConfirmationReportsCancellationOnce() {
        enableTabAttachments()
        let controller = makeController()
        let first = candidate(id: "first")

        for isAttached in [true, false] {
            let initialTabIds: Set<TabUID> = isAttached ? [] : [first.tabId]
            let selectedTabIds: Set<TabUID> = isAttached ? [first.tabId] : []
            let session = makePickerPixelSession()
            session.show()

            XCTAssertEqual(controller.setTabAttachment(first, isAttached: isAttached, attachmentSource: .mention), .changed)
            let fireCount = pixelKitMock.actualFireCalls.count
            let draftChangeCount = callbackSpy.onDraftChangedCount

            UnifiedToggleInputAttachmentPresenter.confirmTabSelection(
                selectedTabIds, initialTabIds: initialTabIds, candidates: [first], pixelSession: session,
                tabActionHandler: controller.setTabAttachment)
            session.finish()

            let calls = Array(pixelKitMock.actualFireCalls.dropFirst(fireCount))
            XCTAssertEqual(calls.map(\.pixel.name), ["aichat_unified_input_tab_picker_canceled"])
            XCTAssertEqual(calls.first?.pixel.parameters,
                           ["surface": "contextual_chat", "page_type": "unknown", "source": "tab_picker"])
            XCTAssertEqual(calls.first?.frequency, .dailyAndCount)
            XCTAssertEqual(Set(view.attachments.compactMap { $0.tabAttachment?.tabId }), selectedTabIds)
            XCTAssertEqual(callbackSpy.onDraftChangedCount, draftChangeCount)
        }
    }

    func testWhenPickerAddsOrRemovesTabThenReportsMutationWithoutCancellation() {
        enableTabAttachments()
        let controller = makeController()
        let first = candidate(id: "first")

        for isAttached in [true, false] {
            let initialTabIds: Set<TabUID> = isAttached ? [] : [first.tabId]
            let selectedTabIds: Set<TabUID> = isAttached ? [first.tabId] : []
            let session = makePickerPixelSession()
            session.show()
            let fireCount = pixelKitMock.actualFireCalls.count

            UnifiedToggleInputAttachmentPresenter.confirmTabSelection(
                selectedTabIds, initialTabIds: initialTabIds, candidates: [first], pixelSession: session,
                tabActionHandler: controller.setTabAttachment)
            session.finish()

            let calls = Array(pixelKitMock.actualFireCalls.dropFirst(fireCount))
            XCTAssertEqual(calls.map(\.pixel.name), [isAttached ? "aichat_unified_input_tab_attached" : "aichat_unified_input_tab_removed"])
            XCTAssertEqual(calls.first?.pixel.parameters?["source"], "tab_picker")
            XCTAssertEqual(Set(view.attachments.compactMap { $0.tabAttachment?.tabId }), selectedTabIds)
        }
    }

    func testWhenPickerConfirmsOriginalSelectionThenReportsCancellationOnce() {
        enableTabAttachments()
        let controller = makeController()
        let session = makePickerPixelSession()
        session.show()
        let fireCount = pixelKitMock.actualFireCalls.count

        UnifiedToggleInputAttachmentPresenter.confirmTabSelection(
            [], initialTabIds: [], candidates: [candidate(id: "first")], pixelSession: session,
            tabActionHandler: controller.setTabAttachment)
        session.finish()

        XCTAssertEqual(pixelKitMock.actualFireCalls.dropFirst(fireCount).map(\.pixel.name), ["aichat_unified_input_tab_picker_canceled"])
        XCTAssertTrue(view.attachments.isEmpty)
        XCTAssertEqual(callbackSpy.onDraftChangedCount, 0)
    }

    func testWhenPickerSelectionIsRejectedThenReportsCancellationOnce() {
        enableTabAttachments(limit: 1)
        let controller = makeController()
        let first = candidate(id: "first")
        let second = candidate(id: "second")
        let session = makePickerPixelSession()
        session.show()
        XCTAssertEqual(controller.setTabAttachment(first, isAttached: true, attachmentSource: .mention), .changed)
        let fireCount = pixelKitMock.actualFireCalls.count

        UnifiedToggleInputAttachmentPresenter.confirmTabSelection(
            [second.tabId], initialTabIds: [], candidates: [first, second], pixelSession: session,
            tabActionHandler: controller.setTabAttachment)
        session.finish()

        XCTAssertEqual(pixelKitMock.actualFireCalls.dropFirst(fireCount).map(\.pixel.name), ["aichat_unified_input_tab_picker_canceled"])
        XCTAssertEqual(view.attachments.compactMap { $0.tabAttachment?.tabId }, [first.tabId])
        XCTAssertEqual(callbackSpy.onDraftChangedCount, 1)
    }

    func testWhenPickerConfirmationHasMixedResultsThenActualChangePreventsCancellation() {
        enableTabAttachments(limit: 2)
        let controller = makeController()
        let first = candidate(id: "first")
        let second = candidate(id: "second")
        let third = candidate(id: "third")
        XCTAssertEqual(controller.setTabAttachment(first, isAttached: true, attachmentSource: .recentTabs), .changed)
        let session = makePickerPixelSession()
        session.show()
        XCTAssertEqual(controller.setTabAttachment(first, isAttached: false, attachmentSource: .recentTabs), .changed)
        config.tabFeatureState = .available(maximumTabAttachmentCount: 1)
        let fireCount = pixelKitMock.actualFireCalls.count

        UnifiedToggleInputAttachmentPresenter.confirmTabSelection(
            [second.tabId, third.tabId], initialTabIds: [first.tabId], candidates: [first, second, third], pixelSession: session,
            tabActionHandler: controller.setTabAttachment)
        session.finish()

        XCTAssertEqual(pixelKitMock.actualFireCalls.dropFirst(fireCount).map(\.pixel.name), ["aichat_unified_input_tab_attached"])
        XCTAssertEqual(view.attachments.compactMap { $0.tabAttachment?.tabId }, [second.tabId])
        XCTAssertEqual(callbackSpy.onDraftChangedCount, 3)
    }

    func testWhenTabSelectionChangesThenReportsOnceAndPreservesOriginalSourceOnRemoval() {
        enableTabAttachments(limit: 1)
        let controller = makeController()
        let first = candidate(id: "first")

        XCTAssertEqual(controller.setTabAttachment(first, isAttached: true, attachmentSource: .mention), .changed)
        XCTAssertEqual(controller.setTabAttachment(first, isAttached: true, attachmentSource: .tabPicker), .unchanged)
        XCTAssertEqual(controller.setTabAttachment(candidate(id: "second"), isAttached: true, attachmentSource: .recentTabs), .rejected)
        XCTAssertEqual(controller.setTabAttachment(first, isAttached: false, attachmentSource: .tabPicker), .changed)
        XCTAssertEqual(controller.setTabAttachment(first, isAttached: false, attachmentSource: .recentTabs), .unchanged)

        XCTAssertEqual(pixelKitMock.actualFireCalls.map(\.pixel.name), [
            "aichat_unified_input_tab_attached", "aichat_unified_input_tab_removed"
        ])
        for call in pixelKitMock.actualFireCalls {
            XCTAssertEqual(call.pixel.parameters?["source"], "mention")
            XCTAssertEqual(call.frequency, .dailyAndCount)
        }
    }

    func testWhenCurrentPageOrDisabledFeatureIsSelectedThenNoAdditionalTabPixel() {
        enableTabAttachments()
        config.pageContextAttachHandler = { }
        let controller = makeController()
        XCTAssertEqual(controller.setTabAttachment(candidate(id: "current"), isAttached: true, attachmentSource: .recentTabs), .changed)
        config.tabFeatureState = .unavailable
        XCTAssertEqual(controller.setTabAttachment(candidate(id: "first"), isAttached: true, attachmentSource: .recentTabs), .rejected)
        XCTAssertTrue(pixelKitMock.actualFireCalls.isEmpty)
    }

    func testFirstUseCallbackRequiresSuccessfulAdditionalTabAttachment() {
        enableTabAttachments(limit: 1)
        let controller = makeController()
        let first = candidate(id: "first")
        XCTAssertEqual(controller.setTabAttachment(first, isAttached: true, attachmentSource: .recentTabs), .changed)
        XCTAssertEqual(callbackSpy.onTabAttachedCount, 1)
        XCTAssertEqual(controller.setTabAttachment(first, isAttached: true, attachmentSource: .recentTabs), .unchanged)
        XCTAssertEqual(controller.setTabAttachment(candidate(id: "second"), isAttached: true, attachmentSource: .recentTabs), .rejected)
        XCTAssertEqual(controller.setTabAttachment(first, isAttached: false, attachmentSource: .recentTabs), .changed)
        XCTAssertEqual(callbackSpy.onTabAttachedCount, 1)
        XCTAssertTrue(controller.toggleTabAttachment(candidate(id: "second"), attachmentSource: .recentTabs))
        XCTAssertEqual(callbackSpy.onTabAttachedCount, 2)
    }

    func testCurrentPageAndOpeningMenuDoNotReportAdditionalTabUse() {
        enableTabAttachments()
        let config = self.config!
        config.pageContextAttachHandler = { config.isCurrentPageAttached = true }
        let controller = makeController()
        controller.updateAttachButtonPresentation()
        XCTAssertEqual(callbackSpy.onTabAttachedCount, 0)
        XCTAssertEqual(controller.setTabAttachment(candidate(id: "current"), isAttached: true, attachmentSource: .recentTabs), .changed)
        XCTAssertEqual(callbackSpy.onTabAttachedCount, 0)
    }

    func test_tabSelection_togglesByIdentityAndKeepsSameAddressTabsDistinct() {
        enableTabAttachments()
        let controller = makeController()
        let first = candidate(id: "first")
        let second = candidate(id: "second")

        XCTAssertTrue(controller.toggleTabAttachment(first, attachmentSource: .recentTabs))
        XCTAssertTrue(controller.toggleTabAttachment(second, attachmentSource: .recentTabs))
        XCTAssertEqual(view.attachments.compactMap { $0.tabAttachment?.tabId }, ["first", "second"])
        XCTAssertTrue(controller.toggleTabAttachment(first, attachmentSource: .recentTabs))
        XCTAssertEqual(view.attachments.compactMap { $0.tabAttachment?.tabId }, ["second"])
    }

    func test_tabSelection_currentPageReservesOneSlotAndCanBeRemovedAtCapacity() {
        enableTabAttachments()
        config.isCurrentPageAttached = true
        let config = self.config!
        config.pageContextRemoveHandler = { [unowned config] in config.isCurrentPageAttached = false }
        let controller = makeController()

        XCTAssertTrue(controller.toggleTabAttachment(candidate(id: "first"), attachmentSource: .recentTabs))
        XCTAssertTrue(controller.toggleTabAttachment(candidate(id: "second"), attachmentSource: .recentTabs))
        XCTAssertFalse(controller.toggleTabAttachment(candidate(id: "third"), attachmentSource: .recentTabs))
        XCTAssertTrue(controller.toggleTabAttachment(candidate(id: "current"), attachmentSource: .recentTabs))
        XCTAssertFalse(config.isCurrentPageAttached)
        XCTAssertTrue(controller.toggleTabAttachment(candidate(id: "third"), attachmentSource: .recentTabs))
        XCTAssertEqual(view.attachments.count, 3)
    }

    func test_tabSelection_currentPageUsesExistingHandlerWithoutCreatingTabChip() {
        enableTabAttachments(limit: 1)
        var attachCount = 0
        let config = self.config!
        config.pageContextAttachHandler = { [unowned config] in
            attachCount += 1
            config.isCurrentPageAttached = true
        }
        let controller = makeController()

        XCTAssertTrue(controller.toggleTabAttachment(candidate(id: "current"), attachmentSource: .recentTabs))
        XCTAssertEqual(attachCount, 1)
        XCTAssertTrue(view.attachments.isEmpty)
        XCTAssertFalse(controller.toggleTabAttachment(candidate(id: "first"), attachmentSource: .recentTabs))
        XCTAssertEqual(controller.setTabAttachment(candidate(id: "current"), isAttached: true, attachmentSource: .recentTabs), .unchanged)
        XCTAssertEqual(attachCount, 1)
    }

    func test_tabSelection_disabledFeatureDoesNotReadCandidatesOrMutateDraft() {
        enableTabAttachments()
        config.tabFeatureState = .unavailable
        let controller = makeController()

        _ = controller.makeAttachmentMenu()
        XCTAssertFalse(controller.toggleTabAttachment(candidate(id: "first"), attachmentSource: .recentTabs))
        XCTAssertEqual(config.candidateReadCount, 0)
        XCTAssertTrue(view.attachments.isEmpty)
        XCTAssertEqual(callbackSpy.onDraftChangedCount, 0)
    }

    func test_tabSelection_disabledAfterMenuCreationRejectsSelection() {
        enableTabAttachments()
        let controller = makeController()
        _ = controller.makeAttachmentMenu()
        config.tabFeatureState = .unavailable

        XCTAssertFalse(controller.toggleTabAttachment(candidate(id: "first"), attachmentSource: .recentTabs))
        XCTAssertTrue(view.attachments.isEmpty)
    }

    func test_tabSelection_allowsNonContextualDuckAISurfaces() {
        enableTabAttachments()
        config.isContextualChatState = false
        let controller = makeController()

        XCTAssertTrue(controller.toggleTabAttachment(candidate(id: "first"), attachmentSource: .recentTabs))
        XCTAssertEqual(view.attachments.compactMap { $0.tabAttachment?.tabId }, ["first"])
        XCTAssertEqual(callbackSpy.onDraftChangedCount, 1)
    }

    func test_tabSelection_rejectsSearchGeneratingEditingAndVoiceStates() {
        for isContextual in [false, true] {
            for blockedState in ["search", "generating", "editing", "voice"] {
                enableTabAttachments()
                config.isContextualChatState = isContextual
                config.inputMode = blockedState == "search" ? .search : .aiChat
                view.isGenerating = blockedState == "generating"
                config.isEditing = blockedState == "editing"
                config.isVoiceSessionActive = blockedState == "voice"
                config.candidateReadCount = 0
                let controller = makeController()
                let scenario = "\(blockedState), contextual: \(isContextual)"

                XCTAssertFalse(controller.toggleTabAttachment(candidate(id: "first"), attachmentSource: .recentTabs), scenario)
                XCTAssertTrue(view.attachments.isEmpty, scenario)
                XCTAssertEqual(config.candidateReadCount, 0, scenario)
                XCTAssertEqual(callbackSpy.onDraftChangedCount, 0, scenario)
            }
        }
    }

    func test_tabSelection_rejectsOtherModeAndClosedCandidates() {
        enableTabAttachments()
        config.tabs.append(Tab(uid: "fire", link: Link(title: "Fire", url: candidate(id: "fire").url), fireTab: true))
        let controller = makeController()
        _ = controller.makeAttachmentMenu()
        config.tabs.removeAll { $0.uid == "first" }

        XCTAssertFalse(controller.toggleTabAttachment(candidate(id: "fire"), attachmentSource: .recentTabs))
        XCTAssertFalse(controller.toggleTabAttachment(candidate(id: "first"), attachmentSource: .recentTabs))
        XCTAssertTrue(view.attachments.isEmpty)
    }

    func test_tabSelection_fireSourceRejectsStandardTab() {
        enableTabAttachments(mode: .fire)
        config.tabs.append(Tab(uid: "standard", link: Link(title: "Standard", url: candidate(id: "standard").url), fireTab: false))
        let controller = makeController()

        XCTAssertFalse(controller.toggleTabAttachment(candidate(id: "standard"), attachmentSource: .recentTabs))
        XCTAssertTrue(controller.toggleTabAttachment(candidate(id: "first"), attachmentSource: .recentTabs))
    }

    func test_tabSelection_usesFreshMetadataWhenCandidateNavigated() {
        enableTabAttachments()
        let controller = makeController()
        let oldCandidate = candidate(id: "first")
        let newURL = URL(string: "https://example.org/new")!
        config.tabs.first { $0.uid == "first" }?.link = Link(title: "New page", url: newURL)

        XCTAssertTrue(controller.toggleTabAttachment(oldCandidate, attachmentSource: .recentTabs))
        XCTAssertEqual(view.attachments.first?.tabAttachment?.url, newURL)
        XCTAssertEqual(view.attachments.first?.tabAttachment?.title, "New page")
    }

    func test_tabSelection_rejectsIneligibleCurrentPage() {
        enableTabAttachments()
        config.isCurrentPageAttachable = false
        var didRequestPage = false
        config.pageContextAttachHandler = { didRequestPage = true }
        let controller = makeController()

        XCTAssertFalse(controller.toggleTabAttachment(candidate(id: "current"), attachmentSource: .recentTabs))
        XCTAssertFalse(didRequestPage)
    }

    func test_tabSelection_explicitStateDoesNotInvertExistingAttachment() {
        enableTabAttachments()
        let controller = makeController()
        XCTAssertEqual(controller.setTabAttachment(candidate(id: "first"), isAttached: true, attachmentSource: .recentTabs), .changed)
        XCTAssertEqual(controller.setTabAttachment(candidate(id: "first"), isAttached: true, attachmentSource: .recentTabs), .unchanged)
        XCTAssertEqual(view.attachments.count, 1)
        XCTAssertEqual(callbackSpy.onDraftChangedCount, 1)
        XCTAssertEqual(controller.setTabAttachment(candidate(id: "first"), isAttached: false, attachmentSource: .recentTabs), .changed)
        XCTAssertEqual(controller.setTabAttachment(candidate(id: "first"), isAttached: false, attachmentSource: .recentTabs), .unchanged)
        XCTAssertTrue(view.attachments.isEmpty)
    }

    func test_tabChipRemovalReleasesCapacity() throws {
        enableTabAttachments(limit: 1)
        let controller = makeController()
        XCTAssertTrue(controller.toggleTabAttachment(candidate(id: "first"), attachmentSource: .recentTabs))
        controller.removeAttachment(id: try XCTUnwrap(view.attachments.first?.id))

        XCTAssertTrue(controller.toggleTabAttachment(candidate(id: "second"), attachmentSource: .recentTabs))
        XCTAssertEqual(view.attachments.compactMap { $0.tabAttachment?.tabId }, ["second"])
    }

    func test_tabMenuReflectsSharedLimitAndKeepsSelectedRowsEnabled() throws {
        enableTabAttachments(limit: 2)
        config.isCurrentPageAttached = true
        config.pageContextAttachHandler = {}
        let controller = makeController()
        XCTAssertTrue(controller.toggleTabAttachment(candidate(id: "first"), attachmentSource: .recentTabs))
        let menu = try XCTUnwrap(controller.makeAttachmentMenu())
        let recent = try XCTUnwrap(menu.children.first as? UIMenu)
        let actions = recent.children.compactMap { $0 as? UIAction }

        XCTAssertEqual(actions.count, 3)
        XCTAssertEqual(actions.map(\.state), [.on, .on, .off])
        XCTAssertFalse(actions[0].attributes.contains(.disabled))
        XCTAssertFalse(actions[1].attributes.contains(.disabled))
        XCTAssertTrue(actions[2].attributes.contains(.disabled))
        let askPage = try XCTUnwrap(menu.children.compactMap { $0 as? UIAction }
            .first { $0.title == UserText.aiChatAttachmentOptionAskAboutPage })
        XCTAssertFalse(askPage.attributes.contains(.disabled))
    }

    // MARK: - Attach menu pixels

    func test_attachMenuItem_firesItemSelectedPixelWithReporterSurface() throws {
        guard #available(iOS 16, *) else { throw XCTSkip("UIAction.performWithSender requires iOS 16") }
        config.model = makeModel(supportsImageUpload: true)
        config.limits = makeLimits()
        let controller = makeController()
        let menu = try XCTUnwrap(controller.makeAttachmentMenu())
        let attachPhoto = try XCTUnwrap(menu.children.compactMap { $0 as? UIAction }
            .first { $0.title == UserText.aiChatAttachmentOptionAttachPhoto })

        // The menu holds the controller weakly; keep it alive through the action.
        withExtendedLifetime(controller) { attachPhoto.performWithSender(nil, target: nil) }

        let call = try XCTUnwrap(pixelKitMock.actualFireCalls.last)
        XCTAssertEqual(call.pixel.name, "m_aichat_unified_input_attach_menu_item_selected")
        XCTAssertEqual(call.pixel.parameters, ["surface": "address_bar", "item": "photo_library", "simplified_prompt_box": "off"])
        XCTAssertEqual(call.frequency, .dailyAndCount)
    }

    // MARK: - Helpers

    private func makePickerPixelSession() -> MultiTabPickerPixelSession {
        let reporter = UTIPixelReporter(
            firing: UTIPixelFiring(pixelKit: { [unowned self] in pixelKitMock }),
            context: { UTIPixelContext(surface: .contextualChat, isDuckAISurfaceForAttribution: true,
                                      inputMode: .aiChat, isToggleVisible: false, pageType: .unknown, duckAIEntrySource: nil) })
        return MultiTabPickerPixelSession(attributionProvider: { reporter.currentTabPixelAttribution() }) {
            reporter.reportTabAttachment($0, source: .tabPicker, attribution: $1)
        }
    }

    private func enableTabAttachments(limit: Int = 3, mode: BrowsingMode = .normal) {
        let config = self.config!
        config.isContextualChatState = true
        config.tabFeatureState = .available(maximumTabAttachmentCount: limit)
        config.tabs = ["current", "first", "second", "third"].map { id in
            Tab(uid: id, link: Link(title: id, url: candidate(id: id).url), fireTab: mode == .fire)
        }
        config.tabSource = MultiTabAttachmentSource(currentTabID: "current", mode: mode, tabsProvider: { [weak config] in
            config?.candidateReadCount += 1
            return config?.tabs ?? []
        })
    }

    private func candidate(id: String) -> MultiTabAttachmentCandidate {
        MultiTabAttachmentCandidate(tabId: id, title: id, url: URL(string: "https://example.com/page")!)
    }

    private func makeController() -> UTIAttachmentController {
        let view = self.view!
        let config = self.config!
        return UTIAttachmentController(
            pixelReporter: UTIPixelReporter(
                firing: UTIPixelFiring(pixelKit: { [unowned self] in pixelKitMock }),
                context: { UTIPixelContext(surface: .addressBar, isDuckAISurfaceForAttribution: false, inputMode: .aiChat, isToggleVisible: false, pageType: .unknown, duckAIEntrySource: nil) }
            ),
            view: view.surface,
            environment: .init(
                policy: {
                    UTIAttachmentPolicy(
                        attachmentLimits: config.limits,
                        attachmentUsage: config.usage,
                        pendingAttachments: view.attachments,
                        model: config.model,
                        maximumTabAttachmentCount: config.maximumTabAttachmentCount,
                        currentPageTabID: config.tabSource?.currentTabID,
                        isCurrentPageAttached: config.isCurrentPageAttached
                    )
                },
                inputMode: { config.inputMode },
                pixelSurface: { .addressBar },
                isContextualChatState: { config.isContextualChatState },
                supportsImageUpload: { config.model?.supportsImageUpload ?? false },
                supportedFileTypes: { config.model?.supportedFileTypes ?? [] },
                hasSelectedModel: { config.model != nil },
                keepsUnavailableAttachmentButtonVisible: { config.keepsUnavailableAttachmentButtonVisible },
                attachmentLimits: { config.limits },
                currentTabUID: { "tab-1" },
                isPageContextAttachable: { config.isCurrentPageAttachable },
                pageContextAttachHandler: { config.pageContextAttachHandler },
                presenterViewController: { config.presenter },
                tabAttachmentSource: { config.tabSource },
                tabAttachmentFeatureState: { config.tabFeatureState },
                pageContextRemoveHandler: { config.pageContextRemoveHandler },
                isEditing: { config.isEditing },
                isVoiceSessionActive: { config.isVoiceSessionActive },
                usesSimplifiedAttachMenu: { config.usesSimplifiedAttachMenu },
                attachMenuTools: { config.attachMenuTools },
                attachmentErrors: { config.attachmentErrors }
            ),
            callbacks: callbackSpy.callbacks
        )
    }

    private func enableFooterErrors() -> UTIAttachmentErrorSlot {
        let errors = UTIAttachmentErrorSlot(schedule: { _, _ in })
        config.attachmentErrors = errors
        return errors
    }

    private func makeModel(supportsImageUpload: Bool, supportedFileTypes: [String] = []) -> AIChatModel {
        AIChatModel(id: "m", name: "m", provider: .unknown, supportsImageUpload: supportsImageUpload, supportedFileTypes: supportedFileTypes, entityHasAccess: true)
    }

    private func makeTools(webSearchEnabled: Bool = true,
                           createImageEnabled: Bool = true,
                           onSelect: @escaping (UTIToolsMenu.Item.Identifier) -> Void = { _ in }) -> UTIAttachMenuTools {
        UTIAttachMenuTools(menu: UTIToolsMenu(items: [
            .imageGeneration(isSelected: false, isEnabled: createImageEnabled, subtitle: ""),
            .webSearch(isSelected: true, isEnabled: webSearchEnabled)
        ]), onSelect: onSelect)
    }

    private func makeLimits() -> AIChatAttachmentTierLimits {
        AIChatAttachmentTierLimits(
            files: AIChatAttachmentFileLimits(maxPerConversation: 3, maxFileSizeMB: 5, maxTotalFileSizeBytes: 5_242_880, maxPagesPerFile: 8),
            images: AIChatAttachmentImageLimits(maxPerTurn: 3, maxPerConversation: 5, maxInputCharsWithAttachments: 4500)
        )
    }

    private func makeFileAttachment(fileName: String = "test.pdf", pageCount: Int? = 1) -> AIChatFileAttachment {
        let data = Data(repeating: 0, count: 1_000)
        return AIChatFileAttachment(data: data, fileName: fileName, mimeType: "application/pdf", fileSizeBytes: data.count, pageCount: pageCount)
    }
}

/// Records the picker the controller puts up without presenting it.
private final class RecordingPickerHost: UIViewController {
    private(set) var presented: UIViewController?

    override func present(_ viewControllerToPresent: UIViewController, animated flag: Bool, completion: (() -> Void)? = nil) {
        presented = viewControllerToPresent
    }
}

@MainActor
private final class FakeAttachmentView {
    var attachments: [UnifiedToggleInputAttachment] = []
    var isGenerating = false
    var validationMessage: String?
    var imageButtonHidden = false
    var imageButtonEnabled = true
    var attachmentMenu: UIMenu?

    var surface: UTIAttachmentController.ViewSurface {
        .init(
            currentAttachments: { self.attachments },
            isGenerating: { self.isGenerating },
            addAttachment: { self.attachments.append($0) },
            removeAttachment: { id in self.attachments.removeAll { $0.id == id } },
            removeAllAttachments: { self.attachments.removeAll() },
            replaceAttachment: { id, attachment in
                guard let index = self.attachments.firstIndex(where: { $0.id == id }) else { return }
                self.attachments[index] = attachment
            },
            showValidationError: { self.validationMessage = $0 },
            clearValidationError: { self.validationMessage = nil },
            setImageButtonHidden: { self.imageButtonHidden = $0 },
            setImageButtonEnabled: { self.imageButtonEnabled = $0 },
            setAttachmentMenu: { self.attachmentMenu = $0 }
        )
    }
}

@MainActor
private final class FakeEnvironmentConfig {
    var model: AIChatModel?
    var limits: AIChatAttachmentTierLimits?
    var usage: AIChatAttachmentUsage?
    var inputMode: TextEntryMode = .aiChat
    var isContextualChatState = false
    var isEditing = false
    var isVoiceSessionActive = false
    var keepsUnavailableAttachmentButtonVisible = false
    var tabSource: MultiTabAttachmentSource?
    var tabs: [Tab] = []
    var candidateReadCount = 0
    var tabFeatureState: AIChatContextualAttachMoreTabsState = .unavailable
    var isCurrentPageAttached = false
    var isCurrentPageAttachable: Bool?
    var pageContextAttachHandler: (() -> Void)?
    var pageContextRemoveHandler: (() -> Void)?
    var presenter: UIViewController?
    var usesSimplifiedAttachMenu = false
    var attachMenuTools: UTIAttachMenuTools?
    var attachmentErrors: UTIAttachmentErrorSlot?

    var maximumTabAttachmentCount: Int? {
        guard case .available(let count) = tabFeatureState else { return nil }
        return count
    }
}

@MainActor
private final class CallbackSpy {
    var onDraftChangedCount = 0
    var onExpandIfNeededCount = 0
    var updateFloatingReturnKeyCount = 0
    var onTabAttachedCount = 0
    var onPastedTextSheetDismissedCount = 0

    var callbacks: UTIAttachmentController.Callbacks {
        .init(
            onDraftChanged: { self.onDraftChangedCount += 1 },
            onExpandIfNeeded: { self.onExpandIfNeededCount += 1 },
            updateFloatingReturnKey: { self.updateFloatingReturnKeyCount += 1 },
            onTabAttached: { self.onTabAttachedCount += 1 },
            onPastedTextSheetDismissed: { self.onPastedTextSheetDismissedCount += 1 }
        )
    }
}
