//
//  UnifiedToggleInputCoordinatorSharedInputTests.swift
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
import AppTelemetry
import BrowserPrivacy
import Combine
@_spi(Testing) import PixelKit
import UIKit
import XCTest
@testable import DuckDuckGo

@MainActor
final class UnifiedToggleInputCoordinatorSharedInputTests: XCTestCase {

    private let tab = "shared-tab"
    private let instrumentation = SpyShareInstrumentation()

    func testWhenSelectedModelTakesTheFilesThenTheyWaitInTheInputWithTheText() {
        let sut = makeCoordinator(selectedModelId: "vision")
        sut.modelStore.models = [makeModel(id: "vision", images: true, files: ["application/pdf"])]
        sut.activateForTab(tab)

        sut.attachSharedInput(makeInput([.image, .pdf], text: "What is this?"), toTab: tab, instrumentation: instrumentation)

        XCTAssertEqual(sut.viewController.currentAttachments.filter(\.isImage).count, 1)
        XCTAssertEqual(sut.viewController.currentAttachments.compactMap(\.fileAttachment).map(\.fileName), ["file-1.pdf"])
        XCTAssertEqual(sut.currentText, "What is this?")
        XCTAssertEqual(sut.modelStore.persistedModelId, "vision")
        XCTAssertEqual(instrumentation.failures, [])
    }

    func testWhenSharedImagesAttachThenEachIsReportedAsFromTheShareSheet() {
        let pixelKit = PixelKitMock()
        let sut = makeCoordinator(selectedModelId: "vision", pixelKit: pixelKit)
        sut.modelStore.models = [makeModel(id: "vision", images: true)]
        sut.activateForTab(tab)

        sut.attachSharedInput(makeInput([.image, .image], text: nil), toTab: tab, instrumentation: instrumentation)

        let sources = pixelKit.actualFireCalls
            .filter { $0.pixel.name == Pixel.Event.unifiedToggleInputImageAttached.name }
            .compactMap { $0.additionalParameters?["source"] }
        XCTAssertEqual(sources, ["share_sheet", "share_sheet"])
    }

    func testWhenSelectedModelCannotTakeImagesThenTheChatMovesToOneThatCan() {
        let sut = makeCoordinator(selectedModelId: "text")
        sut.modelStore.models = [makeModel(id: "text", images: false), makeModel(id: "vision", images: true)]
        sut.activateForTab(tab)

        sut.attachSharedInput(makeInput([.image], text: nil), toTab: tab, instrumentation: instrumentation)

        XCTAssertEqual(sut.modelStore.persistedModelId, "vision")
        XCTAssertEqual(sut.viewController.currentAttachments.filter(\.isImage).count, 1)
        XCTAssertEqual(instrumentation.failures, [])
        let notice = sut.footerItems.first { $0.id == .modelSwitch }?.message
        XCTAssertNotNil(notice, "Said in the footer's model switch card")
        XCTAssertNil(notice?.subtitle, "The Create Image reason doesn't apply to shared files")
    }

    func testWhenTheModelListLandsTheShareThenItsModelSwitchCardStays() {
        let sut = makeCoordinator(selectedModelId: "text")
        sut.activateForTab(tab)
        sut.attachSharedInput(makeInput([.image], text: nil), toTab: tab, instrumentation: instrumentation)

        sut.modelStore.models = [makeModel(id: "text", images: false), makeModel(id: "vision", images: true)]
        sut.modelStore.onModelsUpdated?()

        XCTAssertEqual(sut.modelStore.persistedModelId, "vision")
        XCTAssertNotNil(sut.footerItems.first { $0.id == .modelSwitch }, "Tool cleanup after the model update keeps it")
    }

    func testWhenModelsHaveNotLoadedThenTheShareWaitsForThem() {
        let sut = makeCoordinator(selectedModelId: "vision")
        sut.activateForTab(tab)

        sut.attachSharedInput(makeInput([.image], text: "Later"), toTab: tab, instrumentation: instrumentation)
        XCTAssertTrue(sut.viewController.currentAttachments.isEmpty)
        XCTAssertEqual(sut.currentText, "")

        sut.modelStore.models = [makeModel(id: "vision", images: true)]
        sut.modelStore.onModelsUpdated?()

        XCTAssertEqual(sut.viewController.currentAttachments.filter(\.isImage).count, 1)
        XCTAssertEqual(sut.currentText, "Later")
    }

    func testWhenAnotherTabIsActiveThenTheShareWaitsForItsTab() {
        let sut = makeCoordinator(selectedModelId: "vision")
        sut.modelStore.models = [makeModel(id: "vision", images: true)]
        sut.activateForTab("other-tab")

        sut.attachSharedInput(makeInput([.image], text: "Mine"), toTab: tab, instrumentation: instrumentation)
        XCTAssertTrue(sut.viewController.currentAttachments.isEmpty)

        sut.activateForTab(tab)
        sut.modelStore.onModelsUpdated?()

        XCTAssertEqual(sut.viewController.currentAttachments.filter(\.isImage).count, 1)
        XCTAssertEqual(sut.currentText, "Mine")
    }

    func testWhenNoModelTakesTheImagesThenTheTextStillLandsAndTheFailureIsReported() {
        let sut = makeCoordinator(selectedModelId: "text")
        sut.modelStore.models = [makeModel(id: "text", images: false)]
        sut.activateForTab(tab)

        sut.attachSharedInput(makeInput([.image], text: "Describe"), toTab: tab, instrumentation: instrumentation)

        XCTAssertTrue(sut.viewController.currentAttachments.isEmpty)
        XCTAssertEqual(sut.currentText, "Describe")
        XCTAssertEqual(sut.modelStore.persistedModelId, "text")
        XCTAssertEqual(instrumentation.failures, [.notAttached])
    }

    func testWhenTheShareIsTextOnlyThenOnlyTheTextLands() {
        let sut = makeCoordinator(selectedModelId: "text")
        sut.modelStore.models = [makeModel(id: "text", images: false), makeModel(id: "vision", images: true)]
        sut.activateForTab(tab)

        sut.attachSharedInput(makeInput([], text: "https://duckduckgo.com"), toTab: tab, instrumentation: instrumentation)

        XCTAssertTrue(sut.viewController.currentAttachments.isEmpty)
        XCTAssertEqual(sut.currentText, "https://duckduckgo.com")
        XCTAssertEqual(sut.modelStore.persistedModelId, "text")
    }

    func testWhenSharedTextReachesThePasteThresholdThenItLandsAsPastedText() {
        let sut = makeCoordinator(selectedModelId: "text")
        sut.modelStore.models = [makeModel(id: "text", images: false)]
        sut.activateForTab(tab)
        sut.updateInputMode(.aiChat, animated: false)
        let longText = String(repeating: "a", count: AIChatPromptLimits.current.pasteConversionThreshold)

        sut.attachSharedInput(makeInput([], text: longText), toTab: tab, instrumentation: instrumentation)

        XCTAssertEqual(sut.viewController.currentAttachments.compactMap(\.pastedText).map(\.content), [longText])
        XCTAssertEqual(sut.currentText, "")
    }

    func testWhenSharedTextIsUnderThePasteThresholdThenItLandsAsText() {
        let sut = makeCoordinator(selectedModelId: "text")
        sut.modelStore.models = [makeModel(id: "text", images: false)]
        sut.activateForTab(tab)
        sut.updateInputMode(.aiChat, animated: false)
        let text = String(repeating: "a", count: AIChatPromptLimits.current.pasteConversionThreshold - 1)

        sut.attachSharedInput(makeInput([], text: text), toTab: tab, instrumentation: instrumentation)

        XCTAssertTrue(sut.viewController.currentAttachments.isEmpty)
        XCTAssertEqual(sut.currentText, text)
    }

    func testWhenMoreImagesThanTheTurnLimitAreSharedThenTheLimitIsAttachedAndTheRestReported() {
        let sut = makeCoordinator(selectedModelId: "vision")
        sut.modelStore.models = [makeModel(id: "vision", images: true)]
        sut.activateForTab(tab)

        sut.attachSharedInput(makeInput(Array(repeating: .image, count: 5), text: nil), toTab: tab, instrumentation: instrumentation)

        XCTAssertEqual(sut.viewController.currentAttachments.filter(\.isImage).count, 3)
        XCTAssertEqual(instrumentation.failures, [.overLimit])
    }

    func testWhenASharedFileCouldNotBeReadThenTheFooterSaysSo() {
        let sut = makeCoordinator(selectedModelId: "vision")
        sut.modelStore.models = [makeModel(id: "vision", images: true)]
        sut.activateForTab(tab)

        let readable = makeInput([.image], text: nil)
        sut.attachSharedInput(AIChatSharedInput(files: readable.files, text: nil, unreadableFileCount: 1), toTab: tab,
                              instrumentation: instrumentation)

        XCTAssertEqual(sut.viewController.currentAttachments.filter(\.isImage).count, 1)
        XCTAssertEqual(sut.footerItems.first { $0.id == .sharedFilesNotAttached }?.message.title, "Couldn’t attach files",
                       "Said in the footer, not the banner")
    }

    func testWhenTheChatLeavesTheSharesModelThenItsCardGoes() {
        let sut = makeCoordinator(selectedModelId: "text")
        sut.modelStore.models = [makeModel(id: "text", images: false), makeModel(id: "vision", images: true)]
        sut.activateForTab(tab)
        sut.attachSharedInput(makeInput([.image], text: nil), toTab: tab, instrumentation: instrumentation)
        XCTAssertNotNil(sut.footerItems.first { $0.id == .modelSwitch })

        sut.modelStore.endChatOnlyModel()
        sut.modelStore.onModelsUpdated?()

        XCTAssertNil(sut.footerItems.first { $0.id == .modelSwitch }, "New Chat or a manual pick left the shared model")
    }

    func testWhenAnotherTabComesForwardThenTheSharesErrorStaysBehind() {
        let sut = makeCoordinator(selectedModelId: "vision")
        sut.modelStore.models = [makeModel(id: "vision", images: true)]
        sut.activateForTab(tab)
        sut.attachSharedInput(AIChatSharedInput(files: [], text: nil, unreadableFileCount: 1), toTab: tab,
                              instrumentation: instrumentation)
        XCTAssertNotNil(sut.footerItems.first { $0.id == .sharedFilesNotAttached })

        sut.activateForTab("other-tab")

        XCTAssertNil(sut.footerItems.first { $0.id == .sharedFilesNotAttached })
    }

    func testWhenFireRemovesTheShareWhileItWaitsThenNothingLandsAndItIsSettled() {
        let sut = makeCoordinator(selectedModelId: "vision")
        sut.activateForTab(tab)
        var isStillShared = true
        var settledCount = 0

        sut.attachSharedInput(makeInput([.image], text: "Private"), toTab: tab, instrumentation: instrumentation,
                              isStillShared: { isStillShared }, onSettled: { settledCount += 1 })
        isStillShared = false
        sut.modelStore.models = [makeModel(id: "vision", images: true)]
        sut.modelStore.onModelsUpdated?()

        XCTAssertTrue(sut.viewController.currentAttachments.isEmpty)
        XCTAssertEqual(sut.currentText, "")
        XCTAssertEqual(instrumentation.failures, [])
        XCTAssertEqual(settledCount, 1)
    }

    func testWhenTheShareLandsThenItIsSettledOnceSoItsFilesCanBeDeleted() {
        let sut = makeCoordinator(selectedModelId: "vision")
        sut.activateForTab(tab)
        var settled = 0

        sut.attachSharedInput(makeInput([.image], text: nil), toTab: tab, instrumentation: instrumentation) { settled += 1 }
        XCTAssertEqual(settled, 0, "Kept on disk while it waits for the model list")

        sut.modelStore.models = [makeModel(id: "vision", images: true)]
        sut.modelStore.onModelsUpdated?()
        sut.modelStore.onModelsUpdated?()

        XCTAssertEqual(settled, 1)
    }

    func testWhenTheModelListFailsToLoadThenTheTextLandsAndModelsUnavailableIsReported() {
        let sut = makeCoordinator(selectedModelId: "vision")
        sut.activateForTab(tab)
        var settled = 0

        sut.attachSharedInput(makeInput([.image], text: "Describe"), toTab: tab, instrumentation: instrumentation) { settled += 1 }
        sut.modelStore.onModelsUpdated?()
        XCTAssertEqual(settled, 0, "An update without models isn't a failure")
        sut.modelStore.onModelsFetchFailed?()

        XCTAssertEqual(sut.currentText, "Describe")
        XCTAssertTrue(sut.viewController.currentAttachments.isEmpty)
        XCTAssertEqual(instrumentation.failures, [.modelsUnavailable])
        XCTAssertEqual(settled, 1)
    }

    func testWhenTheModelListNeverLoadsThenTheShareGivesUpAfterTheTimeout() {
        let sut = makeCoordinator(selectedModelId: "vision")
        sut.sharedInputModelsTimeout = 0.05
        sut.activateForTab(tab)
        let settled = expectation(description: "settled")

        sut.attachSharedInput(makeInput([.pdf], text: "Summarize"), toTab: tab, instrumentation: instrumentation) { settled.fulfill() }
        wait(for: [settled], timeout: 5)

        XCTAssertEqual(sut.currentText, "Summarize")
        XCTAssertEqual(instrumentation.failures, [.modelsUnavailable])

        sut.modelStore.models = [makeModel(id: "vision", images: true, files: ["application/pdf"])]
        sut.modelStore.onModelsUpdated?()
        XCTAssertTrue(sut.viewController.currentAttachments.isEmpty, "A share given up on doesn't land later")
    }

    func testWhenATextOnlyShareTimesOutThenNothingIsReported() {
        let sut = makeCoordinator(selectedModelId: "vision")
        sut.sharedInputModelsTimeout = 0.05
        sut.activateForTab(tab)
        let settled = expectation(description: "settled")

        sut.attachSharedInput(makeInput([], text: "https://duckduckgo.com"), toTab: tab, instrumentation: instrumentation) { settled.fulfill() }
        wait(for: [settled], timeout: 5)

        XCTAssertEqual(sut.currentText, "https://duckduckgo.com")
        XCTAssertEqual(instrumentation.failures, [])
    }

    func testWhenTheShareLandsInABackgroundTabThenItWaitsPastTheTimeoutAndAttachesWhenTheTabComesBack() {
        let sut = makeCoordinator(selectedModelId: "vision")
        sut.sharedInputModelsTimeout = 0.05
        sut.modelStore.models = [makeModel(id: "vision", images: true)]
        sut.activateForTab("other-tab")
        var settled = 0

        sut.attachSharedInput(makeInput([.image], text: "What is this?"), toTab: tab, instrumentation: instrumentation) { settled += 1 }
        RunLoop.main.run(until: Date().addingTimeInterval(0.2))
        XCTAssertEqual(settled, 0, "Still waiting for its tab, past the timeout")

        sut.activateForTab(tab)

        XCTAssertEqual(sut.viewController.currentAttachments.filter(\.isImage).count, 1)
        XCTAssertEqual(sut.currentText, "What is this?")
        XCTAssertEqual(instrumentation.failures, [])
        XCTAssertEqual(settled, 1)
    }

    func testWhenTheModelListTimesOutWhileTheTabIsInTheBackgroundThenTheTextLandsWhenItComesBack() {
        let sut = makeCoordinator(selectedModelId: "vision")
        sut.sharedInputModelsTimeout = 0.05
        sut.activateForTab("other-tab")
        var settled = 0

        sut.attachSharedInput(makeInput([.image], text: "What is this?"), toTab: tab, instrumentation: instrumentation) { settled += 1 }
        RunLoop.main.run(until: Date().addingTimeInterval(0.2))
        XCTAssertEqual(settled, 0)

        sut.activateForTab(tab)

        XCTAssertEqual(sut.currentText, "What is this?")
        XCTAssertEqual(instrumentation.failures, [.modelsUnavailable])
        XCTAssertEqual(settled, 1)
    }

    // MARK: - Helpers

    private func makeCoordinator(selectedModelId: String, pixelKit: PixelKitMock = PixelKitMock()) -> UnifiedToggleInputCoordinator {
        let preferences = StubAIChatPreferences()
        preferences.selectedModelId = selectedModelId
        let coordinator = UnifiedToggleInputCoordinator(host: .omnibar, isToggleEnabled: true, preferences: preferences,
                                                        duckAIWideEventInstrumentation: nil,
                                                        pixelFiring: UTIPixelFiring(pixelKit: { pixelKit }))
        coordinator.modelStore.attachmentLimits = AIChatAttachmentTierLimits(
            files: AIChatAttachmentFileLimits(maxPerConversation: 3, maxFileSizeMB: 5, maxTotalFileSizeBytes: 5_242_880, maxPagesPerFile: 8),
            images: AIChatAttachmentImageLimits(maxPerTurn: 3, maxPerConversation: 5, maxInputCharsWithAttachments: 4500)
        )
        return coordinator
    }

    private func makeModel(id: String, images: Bool, files: [String] = []) -> AIChatModel {
        AIChatModel(id: id, name: id, provider: .unknown, supportsImageUpload: images, supportedFileTypes: files, entityHasAccess: true)
    }

    private func makeInput(_ kinds: [AIChatSharedContent.File.Kind], text: String?) -> AIChatSharedInput {
        let files = kinds.enumerated().map { index, kind -> AIChatSharedInput.File in
            switch kind {
            case .image:
                return .init(kind: .image, fileName: "image-\(index).png", mimeType: "image/png",
                             content: .image(UIImage(systemName: "photo")!))
            case .pdf:
                return .init(kind: .pdf, fileName: "file-\(index).pdf", mimeType: "application/pdf", content: .file(UnifiedToggleInputAttachmentPresenter.makeFileAttachment(data: makePDFData(), fileName: "file-\(index).pdf", mimeType: "application/pdf")))
            }
        }
        return AIChatSharedInput(files: files, text: text, unreadableFileCount: 0)
    }

    private func makePDFData() -> Data {
        UIGraphicsPDFRenderer(bounds: CGRect(x: 0, y: 0, width: 100, height: 100)).pdfData { context in
            context.beginPage()
            "test".draw(at: CGPoint(x: 20, y: 20), withAttributes: nil)
        }
    }
}

private final class SpyShareInstrumentation: AIChatShareInstrumentation {
    private(set) var failures: [AIChatSharePixel.AttachFailure] = []

    func shareReceived(_ content: AIChatSharedContent) {}
    func attachFailed(_ reason: AIChatSharePixel.AttachFailure) {
        failures.append(reason)
    }
}

private final class StubAIChatPreferences: AIChatPreferencesPersisting {
    var selectedReasoningEffort: String?
    var selectedModelId: String?
    var selectedModelShortName: String?
    var selectedReasoningMode: AIChatReasoningMode?
    var selectedTool: AIChatRAGTool?
    var selectedModelIdPublisher: AnyPublisher<String?, Never> { Empty().eraseToAnyPublisher() }
    var selectedReasoningEffortPublisher: AnyPublisher<String?, Never> { Empty().eraseToAnyPublisher() }
}
