//
//  AIChatOmnibarTabReadTests.swift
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
import CoreGraphics
import FeatureFlags_macOS
import Foundation
import PrivacyConfig
@_spi(Testing) import Subscription
import Testing
@testable import DuckDuckGo_Privacy_Browser

// Serialized: every test sends through the shared `AIChatPromptHandler`.
@MainActor
@Suite(.serialized)
struct AIChatOmnibarTabReadTests {

    private let featureFlagger = MockFeatureFlagger()
    private let tabOpener = MockAIChatTabOpener()
    private let reader = ControlledTabReader()
    private let reports = ReportedReads()
    private let pixels = RecordingTabReadPixels()
    private let modelsService = StubAIChatModelsService()
    private let preferences = StubAIChatPreferences()
    private let tabCollectionViewModel = TabCollectionViewModel(isPopup: false)
    private let controller: AIChatOmnibarController

    private let tabA = AIChatTabAttachment(id: "tab-A", title: "A", url: URL(string: "https://a.example")!, favicon: nil)
    private let tabB = AIChatTabAttachment(id: "tab-B", title: "B", url: URL(string: "https://b.example")!, favicon: nil)

    init() {
        _ = AIChatPromptHandler.shared.consumeData()
        featureFlagger.enabledFeatureFlags = [.aiChatPageContextErrors]
        let reader = reader
        controller = AIChatOmnibarController(
            aiChatTabOpener: tabOpener,
            surface: .addressBar,
            draftSource: TabPromptDraftSource(tabCollectionViewModel: tabCollectionViewModel),
            origin: WindowPromptOrigin(tabCollectionViewModel: tabCollectionViewModel),
            pixelHandler: pixels,
            featureFlagger: featureFlagger,
            searchPreferencesPersistor: StubSearchPreferencesPersistor(),
            preferences: preferences,
            modelsService: modelsService,
            subscriptionManager: SubscriptionManagerMock(),
            subscriptionUpsellPresenter: StubSubscriptionUpsellPresenter(),
            tabPageReader: { await reader.read($0) }
        )
        let reports = reports
        controller.onTabReadFinished = { reports.values.append($0) }
        controller.onActiveTabPanelAttachmentsChanged = { attachments in
            for case .tab(let tab) in attachments { reports.shownChipIds.insert(tab.id) }
        }
    }

    private var chipIds: [String] { controller.activeTabAttachments.map(\.id) }

    private static func context(_ content: String = "page text") -> AIChatPageContextData {
        AIChatPageContextData(title: "Page", favicon: [], url: "https://a.example", content: content,
                              truncated: false, fullContentLength: content.count)
    }

    // MARK: - Attach

    @available(iOS 16, macOS 13, *)
    @Test("A picked tab gets its chip once its read succeeds, and Send ships that read without reading again", .timeLimit(.minutes(1)))
    func readSuccessIsReusedBySend() async {
        controller.attachPickedTab(tabA)
        await settle()
        #expect(chipIds.isEmpty)

        await reader.finish("tab-A", with: .read(Self.context()))
        await waitUntil { reports.values.count == 1 }
        #expect(reports.values == [nil])
        #expect(chipIds == ["tab-A"])
        await waitUntil { !reports.shownChipIds.isEmpty }
        #expect(reports.shownChipIds == ["tab-A"])

        controller.updateText("summarize")
        controller.submit()
        await waitUntil { tabOpener.openAIChatTabCalled }

        #expect(AIChatPromptHandler.shared.consumeData()?.pageContext == .multiple([Self.context().withTabId("tab-A")]))
        #expect(reader.readTabIds == ["tab-A"])
    }

    @available(iOS 16, macOS 13, *)
    @Test("A failed read never shows a chip and reports the page as unreadable",
          .timeLimit(.minutes(1)),
          arguments: ["timeout", "script_error", "deserialize_failed", "no_webview", "tab_evicted", "document_unavailable"])
    func readFailureAddsNoChip(reasonName: String) async throws {
        let reason = try #require(PageContextExtractionOutcome.FailureReason(rawValue: reasonName))
        controller.attachPickedTab(tabA)

        await reader.finish("tab-A", with: .failed(reason))
        await waitUntil { !reports.values.isEmpty }

        #expect(chipIds.isEmpty)
        #expect(reports.shownChipIds.isEmpty)
        #expect(reports.values == [.unreadable(reason)])
    }

    @available(iOS 16, macOS 13, *)
    @Test("A failed attach-time read fires the extraction failure with the tab_content trigger, and a good read does not", .timeLimit(.minutes(1)))
    func failedReadFiresTheExtractionFailure() async {
        controller.attachPickedTab(tabA)
        controller.attachPickedTab(tabB)

        await reader.finish("tab-B", with: .read(Self.context()))
        await reader.finish("tab-A", with: .failed(.timeout))
        await waitUntil { reports.values.count == 2 }

        await waitUntil { !pixels.events.isEmpty }
        #expect(pixels.events == [.tabReadFailed(reason: .timeout, isDocument: false)])
    }

    @available(iOS 16, macOS 13, *)
    @Test("A local file tab's empty read is not an extraction failure", .timeLimit(.minutes(1)))
    func localFileReadFiresNoExtractionFailure() async {
        let fileTab = AIChatTabAttachment(id: "tab-file", title: "F", url: URL(string: "file:///tmp/a.html")!, favicon: nil)
        controller.attachPickedTab(fileTab)

        await reader.finish("tab-file", with: .failed(.emptyContent))
        await waitUntil { !reports.values.isEmpty }
        await settle()

        #expect(pixels.events.isEmpty)
    }

    @available(iOS 16, macOS 13, *)
    @Test("A PDF that is too large is not an extraction failure", .timeLimit(.minutes(1)))
    func tooLargeReadFiresNoExtractionFailure() async {
        controller.attachPickedTab(tabA)

        await reader.finish("tab-A", with: .tooLarge(Self.context("")))
        await waitUntil { !reports.values.isEmpty }

        #expect(pixels.events.isEmpty)
    }

    @available(iOS 16, macOS 13, *)
    @Test("With the flag off a failed read fires nothing", .timeLimit(.minutes(1)))
    func flagOffFiresNoExtractionFailure() async {
        featureFlagger.enabledFeatureFlags = []
        controller.attachPickedTab(tabA)

        await reader.finish("tab-A", with: .failed(.timeout))
        await settle()

        #expect(pixels.events.isEmpty)
    }

    @available(iOS 16, macOS 13, *)
    @Test("A page with no content is reported as empty and not attached", .timeLimit(.minutes(1)))
    func emptyContentAddsNoChip() async {
        controller.attachPickedTab(tabA)

        await reader.finish("tab-A", with: .read(Self.context("")))
        await waitUntil { !reports.values.isEmpty }

        #expect(chipIds.isEmpty)
        #expect(reports.shownChipIds.isEmpty)
        #expect(reports.values == [.unreadable(.emptyContent)])
    }

    @available(iOS 16, macOS 13, *)
    @Test("A PDF over the size limit never shows a chip and reports it as too large", .timeLimit(.minutes(1)))
    func tooLargeDocumentAddsNoChip() async {
        controller.attachPickedTab(tabA)

        await reader.finish("tab-A", with: .tooLarge(Self.context("")))
        await waitUntil { !reports.values.isEmpty }

        #expect(chipIds.isEmpty)
        #expect(reports.shownChipIds.isEmpty)
        #expect(reports.values == [.tooLarge])
    }

    @available(iOS 16, macOS 13, *)
    @Test("A tab put in the draft without a pick starts no read and reports nothing", .timeLimit(.minutes(1)))
    func attachmentWithoutPickIsNotRead() async {
        controller.persistTabAttachmentsToActiveTab([tabA])
        await settle()

        #expect(reader.readTabIds.isEmpty)
        #expect(reports.values.isEmpty)
        #expect(chipIds == ["tab-A"])
    }

    @available(iOS 16, macOS 13, *)
    @Test("Picking an attached tab again removes it without an error", .timeLimit(.minutes(1)))
    func repickRemovesWithoutError() async {
        controller.attachPickedTab(tabA)
        await reader.finish("tab-A", with: .read(Self.context()))
        await waitUntil { chipIds == ["tab-A"] }

        #expect(controller.togglePickedTabAttachment(tabA))
        await settle()

        #expect(chipIds.isEmpty)
        #expect(reports.values == [nil])
    }

    @available(iOS 16, macOS 13, *)
    @Test("Picking a tab again while its read runs cancels it: no chip and no report when the read finishes",
          .timeLimit(.minutes(1)))
    func repickWhileReadingCancelsQuietly() async {
        controller.attachPickedTab(tabA)
        #expect(controller.togglePickedTabAttachment(tabA))

        await reader.finish("tab-A", with: .read(Self.context()))
        await settle()

        #expect(chipIds.isEmpty)
        #expect(reports.shownChipIds.isEmpty)
        #expect(reports.values.isEmpty)
    }

    @available(iOS 16, macOS 13, *)
    @Test("With the flag off a pick attaches without reading", .timeLimit(.minutes(1)))
    func flagOffDoesNotRead() async {
        featureFlagger.enabledFeatureFlags = []

        controller.attachPickedTab(tabA)
        await settle()

        #expect(chipIds == ["tab-A"])
        #expect(reader.readTabIds.isEmpty)
        #expect(reports.values.isEmpty)
    }

    @available(iOS 16, macOS 13, *)
    @Test("Picks still being read count against the cap, and a pick beyond it is refused", .timeLimit(.minutes(1)))
    func pendingPicksCountAgainstCap() async {
        let picks = (1...controller.tabAttachmentsDisplayCap).map {
            AIChatTabAttachment(id: "tab-\($0)", title: "\($0)", url: URL(string: "https://\($0).example")!, favicon: nil)
        }
        for pick in picks {
            #expect(controller.attachPickedTab(pick))
        }

        #expect(!controller.attachPickedTab(tabA))
        #expect(controller.pickedTabAttachments.map(\.id) == picks.map(\.id))
        #expect(chipIds.isEmpty)
    }

    @available(iOS 16, macOS 13, *)
    @Test("Removing a tab whose read runs cancels it: no chip and no report", .timeLimit(.minutes(1)))
    func removingPendingPickCancelsIt() async {
        controller.attachPickedTab(tabA)
        controller.removeTabAttachmentFromActiveTab(id: "tab-A")
        #expect(controller.pickedTabAttachments.isEmpty)

        await reader.finish("tab-A", with: .read(Self.context()))
        await settle()

        #expect(chipIds.isEmpty)
        #expect(reports.values.isEmpty)
    }

    @available(iOS 16, macOS 13, *)
    @Test("A read that finishes after the input was torn down adds no chip to the cleared draft", .timeLimit(.minutes(1)))
    func readFinishedAfterCleanupAddsNoChip() async {
        controller.attachPickedTab(tabA)
        controller.cleanup()
        controller.persistTabAttachmentsToActiveTab([])

        await reader.finish("tab-A", with: .read(Self.context()))
        await settle()

        #expect(chipIds.isEmpty)
        #expect(reports.values.isEmpty)
    }

    @available(iOS 16, macOS 13, *)
    @Test("A read that finishes after the draft was reset adds no chip", .timeLimit(.minutes(1)))
    func readFinishedAfterDraftResetAddsNoChip() async {
        controller.attachPickedTab(tabA)
        tabCollectionViewModel.selectedTabViewModel?.addressBarSharedTextState.reset()

        await reader.finish("tab-A", with: .read(Self.context()))
        await settle()

        #expect(chipIds.isEmpty)
        #expect(reports.values.isEmpty)
    }

    @available(iOS 16, macOS 13, *)
    @Test("A picked tab still being read makes the draft sendable until the pick is cancelled", .timeLimit(.minutes(1)))
    func pendingPickMakesDraftSendable() async {
        var sendable: [Bool] = []
        controller.onPendingTabPicksChanged = { [weak controller] in sendable.append(controller?.hasSendableAttachments == true) }
        #expect(!controller.hasSendableAttachments)

        controller.attachPickedTab(tabA)
        #expect(controller.hasSendableAttachments)

        controller.togglePickedTabAttachment(tabA)
        #expect(!controller.hasSendableAttachments)
        #expect(sendable == [true, false])
    }

    @available(iOS 16, macOS 13, *)
    @Test("Picks that finish out of order keep the order they were picked in", .timeLimit(.minutes(1)))
    func picksKeepPickOrder() async {
        controller.attachPickedTab(tabA)
        controller.attachPickedTab(tabB)

        await reader.finish("tab-B", with: .read(Self.context()))
        await waitUntil { chipIds == ["tab-B"] }
        await reader.finish("tab-A", with: .read(Self.context()))
        await waitUntil { chipIds.count == 2 }

        #expect(chipIds == ["tab-A", "tab-B"])
    }

    @available(iOS 16, macOS 13, *)
    @Test("With the flag turned off during a read, the pick attaches whatever the read gave and nothing is reported",
          .timeLimit(.minutes(1)))
    func flagOffMidReadAttachesWithoutReport() async {
        controller.attachPickedTab(tabA)
        featureFlagger.enabledFeatureFlags = []

        await reader.finish("tab-A", with: .failed(.timeout))
        await waitUntil { !chipIds.isEmpty }
        await settle()

        #expect(chipIds == ["tab-A"])
        #expect(reports.values.isEmpty)
    }

    @available(iOS 16, macOS 13, *)
    @Test("With the flag turned off during a Send-time read, the chip stays, nothing is reported and Send goes ahead",
          .timeLimit(.minutes(1)))
    func flagOffMidSendReadSends() async {
        controller.persistTabAttachmentsToActiveTab([tabA])
        controller.updateText("summarize")
        controller.submit()
        featureFlagger.enabledFeatureFlags = []

        await reader.finish("tab-A", with: .failed(.noWebView))
        await waitUntil { tabOpener.openAIChatTabCalled }

        #expect(tabOpener.openAIChatTabCalled)
        #expect(reports.values.isEmpty)
        _ = AIChatPromptHandler.shared.consumeData()
    }

    @available(iOS 16, macOS 13, *)
    @Test("A read that finishes while the input is hidden reports nothing", .timeLimit(.minutes(1)))
    func readFinishedWhileHiddenReportsNothing() async {
        controller.attachPickedTab(tabA)
        controller.inputHidden()

        await reader.finish("tab-A", with: .tooLarge(Self.context("")))
        await settle()

        #expect(chipIds.isEmpty)
        #expect(reports.values.isEmpty)
    }

    // MARK: - Send

    @available(iOS 16, macOS 13, *)
    @Test("A Send waiting for a read is dropped once the input hides; the draft keeps the chip", .timeLimit(.minutes(1)))
    func hidingInputDropsWaitingSend() async {
        controller.attachPickedTab(tabA)
        controller.updateText("summarize")
        controller.submit()
        controller.inputHidden()

        await reader.finish("tab-A", with: .read(Self.context()))
        await waitUntil { chipIds == ["tab-A"] }
        await settle()

        #expect(!tabOpener.openAIChatTabCalled)
        #expect(chipIds == ["tab-A"])
    }

    @available(iOS 16, macOS 13, *)
    @Test("Send with no text and only a picked tab still being read waits, then sends", .timeLimit(.minutes(1)))
    func sendWithOnlyPendingPickWaits() async {
        controller.attachPickedTab(tabA)

        controller.submit()
        await settle()
        #expect(!tabOpener.openAIChatTabCalled)

        await reader.finish("tab-A", with: .read(Self.context()))
        await waitUntil { tabOpener.openAIChatTabCalled }

        #expect(AIChatPromptHandler.shared.consumeData()?.pageContext == .multiple([Self.context().withTabId("tab-A")]))
    }

    @available(iOS 16, macOS 13, *)
    @Test("Send while a read runs waits, then sends once it succeeds", .timeLimit(.minutes(1)))
    func sendWaitsForRunningRead() async {
        controller.attachPickedTab(tabA)
        controller.updateText("summarize")

        controller.submit()
        await settle()
        #expect(!tabOpener.openAIChatTabCalled)
        #expect(controller.currentText == "summarize")
        #expect(chipIds.isEmpty)

        await reader.finish("tab-A", with: .read(Self.context()))
        await waitUntil { tabOpener.openAIChatTabCalled }

        #expect(AIChatPromptHandler.shared.consumeData()?.pageContext == .multiple([Self.context().withTabId("tab-A")]))
        #expect(reader.readTabIds == ["tab-A"])
    }

    @available(iOS 16, macOS 13, *)
    @Test("Send while a read runs holds the prompt when that read fails", .timeLimit(.minutes(1)))
    func sendHoldsPromptWhenReadFails() async {
        controller.attachPickedTab(tabA)
        controller.attachPickedTab(tabB)
        await reader.finish("tab-B", with: .read(Self.context()))
        await waitUntil { reports.values.count == 1 }
        controller.updateText("compare")

        controller.submit()
        await reader.finish("tab-A", with: .failed(.timeout))
        await waitUntil { reports.values.count == 2 }
        await settle()

        #expect(!tabOpener.openAIChatTabCalled)
        #expect(controller.currentText == "compare")
        #expect(chipIds == ["tab-B"])
        #expect(!reports.shownChipIds.contains("tab-A"))
        #expect(reports.values.last == .unreadable(.timeout))
    }

    @available(iOS 16, macOS 13, *)
    @Test("A pick removed while Send waits no longer holds it: its failure is ignored and the rest is sent", .timeLimit(.minutes(1)))
    func removedPickDoesNotHoldWaitingSend() async {
        controller.attachPickedTab(tabA)
        controller.attachPickedTab(tabB)
        await reader.finish("tab-B", with: .read(Self.context()))
        await waitUntil { chipIds == ["tab-B"] }
        controller.updateText("summarize")

        controller.submit()
        await settle()
        controller.removeTabAttachmentFromActiveTab(id: "tab-A")
        await reader.finish("tab-A", with: .failed(.timeout))
        await waitUntil { tabOpener.openAIChatTabCalled }

        #expect(AIChatPromptHandler.shared.consumeData()?.pageContext == .multiple([Self.context().withTabId("tab-B")]))
        #expect(reports.values == [nil])
    }

    @available(iOS 16, macOS 13, *)
    @Test("Send reads a tab that was attached without a pick before sending", .timeLimit(.minutes(1)))
    func sendReadsUnreadAttachment() async {
        controller.persistTabAttachmentsToActiveTab([tabA])
        controller.updateText("summarize")

        controller.submit()
        await reader.finish("tab-A", with: .read(Self.context()))
        await waitUntil { tabOpener.openAIChatTabCalled }

        #expect(AIChatPromptHandler.shared.consumeData()?.pageContext == .multiple([Self.context().withTabId("tab-A")]))
    }

    @available(iOS 16, macOS 13, *)
    @Test("Send holds the prompt and removes the chip when a tab attached without a pick can't be read", .timeLimit(.minutes(1)))
    func sendRemovesUnreadableUnpickedAttachment() async {
        controller.persistTabAttachmentsToActiveTab([tabA, tabB])
        controller.updateText("compare")

        controller.submit()
        await reader.finish("tab-B", with: .read(Self.context()))
        await reader.finish("tab-A", with: .failed(.noWebView))
        await waitUntil { reports.values.contains(.unreadable(.noWebView)) }
        await settle()

        #expect(!tabOpener.openAIChatTabCalled)
        #expect(controller.currentText == "compare")
        #expect(chipIds == ["tab-B"])
    }

    // MARK: - Tab PDFs as files

    @available(iOS 16, macOS 13, *)
    @Test("A tab PDF over the file count attaches as the one-over cue, and Send stays blocked", .timeLimit(.minutes(1)))
    func tabPDFOverFileCountIsOneOverCue() async throws {
        await loadPDFModel(maxFiles: 2)
        addFiles(2)

        try await pickTabPDF(Self.pdf(pages: 1))
        controller.updateText("summarize")
        controller.submit()
        await settle()

        #expect(reports.values == [nil])
        #expect(chipIds == ["tab-A"])
        #expect(!tabOpener.openAIChatTabCalled)
    }

    @available(iOS 16, macOS 13, *)
    @Test("A tab PDF picked with files already one over the count is refused with the count error", .timeLimit(.minutes(1)))
    func tabPDFAtFileDisplayCapIsRefused() async throws {
        await loadPDFModel(maxFiles: 2)
        addFiles(3)

        try await pickTabPDF(Self.pdf(pages: 1))

        #expect(chipIds.isEmpty)
        #expect(reports.values == [.invalidFile(.init(reason: .countExceeded,
                                                      message: UserText.aiChatAttachmentFileCountLimit(maxFilesPerConversation: 2)))])
    }

    @available(iOS 16, macOS 13, *)
    @Test("A valid tab PDF counts as a file, so a picked file after it takes Send over the limit", .timeLimit(.minutes(1)))
    func tabPDFCountsTowardFileLimit() async throws {
        await loadPDFModel(maxFiles: 1)
        try await pickTabPDF(Self.pdf(pages: 1))
        #expect(chipIds == ["tab-A"])

        addFiles(1)
        controller.updateText("summarize")
        controller.submit()
        await settle()

        #expect(!tabOpener.openAIChatTabCalled)
    }

    @available(iOS 16, macOS 13, *)
    @Test("A tab PDF over the remaining total size is refused with the total-size error", .timeLimit(.minutes(1)))
    func tabPDFOverTotalSizeIsRefused() async throws {
        await loadPDFModel(maxTotalFileSizeBytes: 1_500_000)
        controller.addFileAttachmentToActiveTab(Self.file(byteCount: 1_499_990))

        try await pickTabPDF(Self.pdf(pages: 1))

        #expect(chipIds.isEmpty)
        // The copy rounds the byte budget up to whole MB.
        #expect(reports.values == [.invalidFile(.init(reason: .sizeExceeded,
                                                      message: UserText.aiChatAttachmentFilesExceedTotalSizeLimit(maxTotalFileSizeMB: 2)))])
    }

    @available(iOS 16, macOS 13, *)
    @Test("A tab PDF over the file size limit is refused with the file-too-large error", .timeLimit(.minutes(1)))
    func tabPDFOverFileSizeIsRefused() async throws {
        await loadPDFModel(maxFileSizeMB: 1)

        try await pickTabPDF(Self.pdf(pages: 1) + Data(count: 1_100_000))

        #expect(chipIds.isEmpty)
        #expect(reports.values == [.invalidFile(.init(reason: .sizeExceeded,
                                                      message: UserText.aiChatAttachmentFileTooLarge(maxFileSizeMB: 1)))])
    }

    @available(iOS 16, macOS 13, *)
    @Test("A tab PDF over the page limit is refused with the too-many-pages error", .timeLimit(.minutes(1)))
    func tabPDFOverPageLimitIsRefused() async throws {
        await loadPDFModel(maxPages: 3)

        try await pickTabPDF(Self.pdf(pages: 4))

        #expect(chipIds.isEmpty)
        #expect(reports.values == [.invalidFile(.init(reason: .countExceeded,
                                                      message: UserText.aiChatAttachmentFileTooManyPages(maxPagesPerFile: 3)))])
    }

    @available(iOS 16, macOS 13, *)
    @Test("An encrypted tab PDF is refused with the encrypted error", .timeLimit(.minutes(1)))
    func encryptedTabPDFIsRefused() async throws {
        await loadPDFModel()

        try await pickTabPDF(Self.pdf(pages: 1, password: "secret"))

        #expect(chipIds.isEmpty)
        #expect(reports.values == [.invalidFile(.init(reason: .encrypted, message: UserText.aiChatAttachmentFileEncrypted))])
        #expect(pixels.fileValidationFailures == ["encrypted"])
    }

    @available(iOS 16, macOS 13, *)
    @Test("Removing a tab PDF while it is read reports nothing and fires no file pixel, even if it would fail", .timeLimit(.minutes(1)))
    func removingInvalidTabPDFMidReadFiresNoPixel() async throws {
        await loadPDFModel()
        controller.attachPickedTab(tabA)
        let read = try #require(controller.pickedTabAttachments.first?.pageRead)
        controller.removeTabAttachmentFromActiveTab(id: "tab-A")

        await reader.finish("tab-A", with: .read(Self.pdfContext(try Self.pdf(pages: 1, password: "secret"))))
        _ = await read.value

        #expect(chipIds.isEmpty)
        #expect(reports.values.isEmpty)
        #expect(pixels.fileValidationFailures.isEmpty)
    }

    @available(iOS 16, macOS 13, *)
    @Test("A tab PDF whose bytes don't parse is refused with the unreadable error", .timeLimit(.minutes(1)))
    func unreadableTabPDFIsRefused() async {
        await loadPDFModel()

        await pickTabPDF(Data("%PDF-1.4 not really".utf8))

        #expect(chipIds.isEmpty)
        #expect(reports.values == [.invalidFile(.init(reason: .unreadable, message: UserText.aiChatAttachmentFileUnreadable))])
    }

    @available(iOS 16, macOS 13, *)
    @Test("A Send waiting for a tab PDF that fails a file check doesn't send", .timeLimit(.minutes(1)))
    func waitingSendHeldByInvalidTabPDF() async throws {
        await loadPDFModel(maxPages: 3)
        controller.attachPickedTab(tabA)
        controller.updateText("summarize")
        controller.submit()

        await reader.finish("tab-A", with: .read(Self.pdfContext(try Self.pdf(pages: 4))))
        await waitUntil { !reports.values.isEmpty }
        await settle()

        #expect(!tabOpener.openAIChatTabCalled)
        #expect(chipIds.isEmpty)
    }

    @available(iOS 16, macOS 13, *)
    @Test("With the flag off a tab PDF doesn't count as a file, and Send goes ahead", .timeLimit(.minutes(1)))
    func flagOffTabPDFDoesNotCountAsFile() async {
        featureFlagger.enabledFeatureFlags = []
        await loadPDFModel(maxFiles: 2)
        addFiles(2)

        controller.attachPickedTab(tabA)
        controller.updateText("summarize")
        controller.submit()
        await waitUntil { tabOpener.openAIChatTabCalled }

        #expect(tabOpener.openAIChatTabCalled)
        _ = AIChatPromptHandler.shared.consumeData()
    }

    @available(iOS 16, macOS 13, *)
    @Test("A tab PDF read while the flag was briefly off still counts as a file once it is back on", .timeLimit(.minutes(1)))
    func tabPDFReadDuringFlagFlipStillCounts() async throws {
        await loadPDFModel(maxFiles: 1)
        addFiles(1)
        controller.attachPickedTab(tabA)
        featureFlagger.enabledFeatureFlags = []

        await reader.finish("tab-A", with: .read(Self.pdfContext(try Self.pdf(pages: 1))))
        await waitUntil { chipIds == ["tab-A"] }
        featureFlagger.enabledFeatureFlags = [.aiChatPageContextErrors]

        controller.updateText("summarize")
        controller.submit()
        await settle()

        #expect(!tabOpener.openAIChatTabCalled)
    }

    @available(iOS 16, macOS 13, *)
    @Test("A tab PDF whose read finishes after switching to another tab is still refused in its own draft", .timeLimit(.minutes(1)))
    func invalidTabPDFFinishingInBackgroundDraftIsRefused() async throws {
        await loadPDFModel()
        tabCollectionViewModel.appendNewTab()
        tabCollectionViewModel.select(at: .unpinned(0))
        controller.attachPickedTab(tabA)
        let read = try #require(controller.pickedTabAttachments.first?.pageRead)
        tabCollectionViewModel.select(at: .unpinned(1))

        await reader.finish("tab-A", with: .read(Self.pdfContext(try Self.pdf(pages: 1, password: "secret"))))
        _ = await read.value
        tabCollectionViewModel.select(at: .unpinned(0))

        #expect(chipIds.isEmpty)
        #expect(pixels.fileValidationFailures == ["encrypted"])
    }

    // MARK: - PDFs the selected model can't take

    @available(iOS 16, macOS 13, *)
    @Test("A picked PDF hides with an error when the model can't take files, is not sent, and comes back with a model that can",
          .timeLimit(.minutes(1)))
    func pickedPDFHiddenByModel() async {
        await loadPDFModel()
        addFiles(1)

        controller.updateSelectedModel(Self.textModelId)
        #expect(visibleFileCount == 0)
        #expect(controller.hiddenFileError == UserText.aiChatAttachmentFileTypeNotSupportedByModel)

        controller.updateSelectedModel(Self.pdfModelId)
        #expect(visibleFileCount == 1)
        #expect(controller.hiddenFileError == nil)

        controller.updateSelectedModel(Self.textModelId)
        controller.updateText("summarize")
        controller.submit()
        await waitUntil { tabOpener.openAIChatTabCalled }
        #expect(sentFiles == nil)
    }

    @available(iOS 16, macOS 13, *)
    @Test("A tab PDF hides with an error when the model can't take files, is not sent, and comes back with a model that can",
          .timeLimit(.minutes(1)))
    func tabPDFHiddenByModel() async throws {
        await loadPDFModel()
        try await pickTabPDF(Self.pdf(pages: 1))
        #expect(visibleTabIds == ["tab-A"])

        controller.updateSelectedModel(Self.textModelId)
        #expect(visibleTabIds.isEmpty)
        #expect(controller.hiddenFileError == UserText.aiChatAttachmentFileTypeNotSupportedByModel)

        controller.updateSelectedModel(Self.pdfModelId)
        #expect(visibleTabIds == ["tab-A"])
        #expect(controller.hiddenFileError == nil)

        controller.updateSelectedModel(Self.textModelId)
        controller.updateText("summarize")
        controller.submit()
        await waitUntil { tabOpener.openAIChatTabCalled }
        #expect(AIChatPromptHandler.shared.consumeData()?.pageContext == nil)
    }

    @available(iOS 16, macOS 13, *)
    @Test("A tab PDF picked while the model can't take files attaches hidden with the error, and shows once a model can",
          .timeLimit(.minutes(1)))
    func tabPDFPickedUnderModelWithoutFiles() async throws {
        await loadPDFModel()
        controller.updateSelectedModel(Self.textModelId)

        try await pickTabPDF(Self.pdf(pages: 1))

        #expect(reports.values == [nil])
        #expect(visibleTabIds.isEmpty)
        #expect(controller.hiddenFileError == UserText.aiChatAttachmentFileTypeNotSupportedByModel)
        #expect(pixels.fileValidationFailures.isEmpty)

        controller.updateSelectedModel(Self.pdfModelId)
        #expect(visibleTabIds == ["tab-A"])
        #expect(controller.hiddenFileError == nil)
    }

    @available(iOS 16, macOS 13, *)
    @Test("Send with no text and only a hidden tab PDF sends nothing", .timeLimit(.minutes(1)))
    func onlyHiddenTabPDFIsNotSendable() async throws {
        await loadPDFModel()
        controller.updateSelectedModel(Self.textModelId)
        try await pickTabPDF(Self.pdf(pages: 1))

        #expect(!controller.hasSendableAttachments)
        controller.submit()
        await settle()

        #expect(!tabOpener.openAIChatTabCalled)
    }

    @available(iOS 16, macOS 13, *)
    @Test("A plain page stays shown and is sent whatever the model takes", .timeLimit(.minutes(1)))
    func pageNotHiddenByModel() async {
        await loadPDFModel()
        controller.updateSelectedModel(Self.textModelId)
        controller.attachPickedTab(tabA)
        await reader.finish("tab-A", with: .read(Self.context()))
        await waitUntil { !reports.values.isEmpty }

        #expect(visibleTabIds == ["tab-A"])
        #expect(controller.hiddenFileError == nil)
        controller.updateText("summarize")
        controller.submit()
        await waitUntil { tabOpener.openAIChatTabCalled }
        #expect(AIChatPromptHandler.shared.consumeData()?.pageContext == .multiple([Self.context().withTabId("tab-A")]))
    }

    @available(iOS 16, macOS 13, *)
    @Test("With the flag off a hidden picked PDF shows no error and is dropped at Send, and a tab PDF stays shown", .timeLimit(.minutes(1)))
    func flagOffKeepsTodayModelBehavior() async throws {
        await loadPDFModel()
        addFiles(1)
        try await pickTabPDF(Self.pdf(pages: 1))
        featureFlagger.enabledFeatureFlags = []

        controller.updateSelectedModel(Self.textModelId)
        #expect(visibleFileCount == 0)
        #expect(visibleTabIds == ["tab-A"])
        #expect(controller.hiddenFileError == nil)

        controller.updateText("summarize")
        controller.submit()
        await waitUntil { tabOpener.openAIChatTabCalled }
        let sent = try #require(AIChatPromptHandler.shared.consumeData())
        #expect(Self.files(in: sent) == nil)
    }

    @available(iOS 16, macOS 13, *)
    @Test("A tab PDF picked under a model that takes other files but not PDFs attaches hidden, and doesn't block Send",
          .timeLimit(.minutes(1)))
    func tabPDFUnderModelWithoutPDFs() async throws {
        await loadPDFModel()
        controller.updateSelectedModel(Self.textFileModelId)
        var hiddenAttaches = 0
        controller.onTabAttachedHidden = { hiddenAttaches += 1 }

        try await pickTabPDF(Self.pdf(pages: 1))

        #expect(reports.values == [nil])
        #expect(hiddenAttaches == 1)
        #expect(visibleTabIds.isEmpty)
        #expect(controller.hiddenFileError == UserText.aiChatAttachmentFileTypeNotSupportedByModel)

        controller.updateText("summarize")
        controller.submit()
        await waitUntil { tabOpener.openAIChatTabCalled }
        #expect(AIChatPromptHandler.shared.consumeData()?.pageContext == nil)
    }

    @available(iOS 16, macOS 13, *)
    @Test("A shown tab PDF reports no hidden attach", .timeLimit(.minutes(1)))
    func shownTabPDFIsNotReportedHidden() async throws {
        await loadPDFModel()
        var hiddenAttaches = 0
        controller.onTabAttachedHidden = { hiddenAttaches += 1 }

        try await pickTabPDF(Self.pdf(pages: 1))

        #expect(visibleTabIds == ["tab-A"])
        #expect(hiddenAttaches == 0)
    }

    @available(iOS 16, macOS 13, *)
    @Test("A hidden tab PDF doesn't count toward the tab limit", .timeLimit(.minutes(1)))
    func hiddenTabPDFDoesNotCountTowardTabLimit() async throws {
        await loadPDFModel()
        controller.updateSelectedModel(Self.textModelId)
        try await pickTabPDF(Self.pdf(pages: 1))
        for id in ["tab-B", "tab-C", "tab-D"] {
            controller.attachPickedTab(AIChatTabAttachment(id: id, title: id, url: URL(string: "https://\(id).example")!, favicon: nil))
            await reader.finish(id, with: .read(Self.context()))
        }
        await waitUntil { chipIds.count == 4 }

        #expect(visibleTabIds == ["tab-B", "tab-C", "tab-D"])
        #expect(!controller.hasExcessTabAttachments)
    }

    @available(iOS 16, macOS 13, *)
    @Test("In the Prompt Bar a picked PDF keeps the old rule: shown under a model that takes other files, with no error",
          .timeLimit(.minutes(1)))
    func promptBarKeepsOldFileRule() async {
        await loadPDFModel()
        let tabs = TabCollectionViewModel(isPopup: false)
        let promptBar = AIChatOmnibarController(
            aiChatTabOpener: tabOpener,
            surface: .promptBar,
            draftSource: TabPromptDraftSource(tabCollectionViewModel: tabs),
            origin: WindowPromptOrigin(tabCollectionViewModel: tabs),
            pixelHandler: pixels,
            featureFlagger: featureFlagger,
            searchPreferencesPersistor: StubSearchPreferencesPersistor(),
            preferences: preferences,
            modelsService: modelsService,
            subscriptionManager: SubscriptionManagerMock(),
            subscriptionUpsellPresenter: StubSubscriptionUpsellPresenter()
        )
        promptBar.onOmnibarActivated()
        await waitUntil { promptBar.selectedModelSupportsFileUpload }
        promptBar.addFileAttachmentToActiveTab(Self.file(byteCount: 1_000))

        promptBar.updateSelectedModel(Self.textFileModelId)

        #expect(promptBar.activePanelAttachments.filter { !promptBar.isHiddenByModel($0) }.count == 1)
        #expect(promptBar.hiddenFileError == nil)
    }

    // MARK: - Model picker notice

    @available(iOS 16, macOS 13, *)
    @Test("A staged PDF warns on a model that can't take PDFs, and not on one that can", .timeLimit(.minutes(1)))
    func pdfWarnsOnModelWithoutPDFs() async throws {
        await loadPDFModel()
        addFiles(1)

        #expect(controller.unsupportedAttachmentsNotice(for: try model(Self.textModelId)) == UserText.aiChatPDFsNotSupportedByModel)
        #expect(controller.unsupportedAttachmentsNotice(for: try model(Self.textFileModelId)) == UserText.aiChatPDFsNotSupportedByModel)
        #expect(controller.unsupportedAttachmentsNotice(for: try model(Self.pdfModelId)) == nil)
    }

    @available(iOS 16, macOS 13, *)
    @Test("A tab PDF warns on a model that can't take PDFs, and not on one that can", .timeLimit(.minutes(1)))
    func tabPDFWarnsOnModelWithoutPDFs() async throws {
        await loadPDFModel()
        try await pickTabPDF(Self.pdf(pages: 1))

        #expect(controller.unsupportedAttachmentsNotice(for: try model(Self.textModelId)) == UserText.aiChatPDFsNotSupportedByModel)
        #expect(controller.unsupportedAttachmentsNotice(for: try model(Self.pdfModelId)) == nil)
    }

    @available(iOS 16, macOS 13, *)
    @Test("A staged image warns on a model without image upload", .timeLimit(.minutes(1)))
    func imageWarnsOnModelWithoutImageUpload() async throws {
        await loadPDFModel()
        controller.updateSelectedModel(Self.pdfImageModelId)
        #expect(controller.addImageAttachmentToActiveTab(Self.image()))

        #expect(controller.unsupportedAttachmentsNotice(for: try model(Self.pdfModelId)) == UserText.aiChatImagesNotSupportedByModel)
    }

    @available(iOS 16, macOS 13, *)
    @Test("A staged file that isn't a PDF names files on a model that can't take it", .timeLimit(.minutes(1)))
    func otherFileNamesFiles() async throws {
        await loadPDFModel()
        controller.updateSelectedModel(Self.textFileModelId)
        controller.addFileAttachmentToActiveTab(AIChatFileAttachment(data: Data("notes".utf8), fileName: "notes.txt", mimeType: "text/plain",
                                                                     fileSizeBytes: 5, pageCount: nil))

        #expect(controller.unsupportedAttachmentsNotice(for: try model(Self.pdfModelId)) == UserText.aiChatFilesNotSupportedByModel)
        #expect(controller.unsupportedAttachmentsNotice(for: try model(Self.textModelId)) == UserText.aiChatFilesNotSupportedByModel)
    }

    @available(iOS 16, macOS 13, *)
    @Test("A staged PDF and image on a model that takes neither get the generic notice", .timeLimit(.minutes(1)))
    func severalKindsGetGenericNotice() async throws {
        await loadPDFModel()
        controller.updateSelectedModel(Self.pdfImageModelId)
        addFiles(1)
        #expect(controller.addImageAttachmentToActiveTab(Self.image()))

        #expect(controller.unsupportedAttachmentsNotice(for: try model(Self.textModelId)) == UserText.aiChatAttachmentsNotSupportedByModel)
        #expect(controller.unsupportedAttachmentsNotice(for: try model(Self.pdfModelId)) == UserText.aiChatImagesNotSupportedByModel)
    }

    @available(iOS 16, macOS 13, *)
    @Test("A PDF the selected model already hides disables no other model", .timeLimit(.minutes(1)))
    func hiddenPDFDisablesNoModel() async throws {
        await loadPDFModel()
        addFiles(1)
        controller.updateSelectedModel(Self.textModelId)
        #expect(visibleAttachments.isEmpty)

        #expect(controller.unsupportedAttachmentsNotice(for: try model(Self.textFileModelId)) == nil)
        #expect(controller.unsupportedAttachmentsNotice(for: try model(Self.pdfModelId)) == nil)
    }

    @available(iOS 16, macOS 13, *)
    @Test("An image the selected model already hides disables no other model", .timeLimit(.minutes(1)))
    func hiddenImageDisablesNoModel() async throws {
        await loadPDFModel()
        #expect(controller.addImageAttachmentToActiveTab(Self.image()))

        #expect(controller.unsupportedAttachmentsNotice(for: try model(Self.textModelId)) == nil)
    }

    @available(iOS 16, macOS 13, *)
    @Test("Pasted text alone never warns", .timeLimit(.minutes(1)))
    func pastedTextNeverWarns() async throws {
        featureFlagger.enabledFeatureFlags = [.aiChatPageContextErrors, .aiChatOmnibarTools, .aiChatPasteText]
        await loadPDFModel()
        #expect(controller.attachPastedTextIfLong(String(repeating: "a", count: 4_000)))

        #expect(controller.unsupportedAttachmentsNotice(for: try model(Self.textModelId)) == nil)
    }

    @available(iOS 16, macOS 13, *)
    @Test("With nothing staged no model warns", .timeLimit(.minutes(1)))
    func nothingStagedNeverWarns() async {
        await loadPDFModel()

        #expect(controller.models.allSatisfy { controller.unsupportedAttachmentsNotice(for: $0) == nil })
    }

    @available(iOS 16, macOS 13, *)
    @Test("With the flag off a staged PDF and image don't warn", .timeLimit(.minutes(1)))
    func flagOffNeverWarns() async throws {
        await loadPDFModel()
        addFiles(1)
        #expect(controller.addImageAttachmentToActiveTab(Self.image()))
        featureFlagger.enabledFeatureFlags = []

        #expect(controller.unsupportedAttachmentsNotice(for: try model(Self.textModelId)) == nil)
    }

    @available(iOS 16, macOS 13, *)
    @Test("In the Prompt Bar a staged PDF doesn't warn", .timeLimit(.minutes(1)))
    func promptBarNeverWarns() async throws {
        await loadPDFModel()
        let tabs = TabCollectionViewModel(isPopup: false)
        let promptBar = AIChatOmnibarController(
            aiChatTabOpener: tabOpener,
            surface: .promptBar,
            draftSource: TabPromptDraftSource(tabCollectionViewModel: tabs),
            origin: WindowPromptOrigin(tabCollectionViewModel: tabs),
            pixelHandler: pixels,
            featureFlagger: featureFlagger,
            searchPreferencesPersistor: StubSearchPreferencesPersistor(),
            preferences: preferences,
            modelsService: modelsService,
            subscriptionManager: SubscriptionManagerMock(),
            subscriptionUpsellPresenter: StubSubscriptionUpsellPresenter()
        )
        promptBar.onOmnibarActivated()
        await waitUntil { promptBar.selectedModelSupportsFileUpload }
        promptBar.addFileAttachmentToActiveTab(Self.file(byteCount: 1_000))

        let textModel = try #require(promptBar.models.first { $0.id == Self.textModelId })
        #expect(promptBar.unsupportedAttachmentsNotice(for: textModel) == nil)
    }

    // MARK: - Helpers

    private static let pdfModelId = "pdf-model"
    private static let textModelId = "text-model"
    private static let textFileModelId = "text-file-model"
    private static let pdfImageModelId = "pdf-image-model"

    /// What the carousel shows: everything the selected model doesn't hide.
    private var visibleAttachments: [AIChatPanelAttachment] {
        controller.activePanelAttachments.filter { !controller.isHiddenByModel($0) }
    }

    private var visibleTabIds: [String] {
        visibleAttachments.compactMap { if case .tab(let tab) = $0 { tab.id } else { nil } }
    }

    private var visibleFileCount: Int {
        visibleAttachments.filter { if case .file = $0 { true } else { false } }.count
    }

    private var sentFiles: [AIChatNativePrompt.NativePromptFile]? {
        Self.files(in: AIChatPromptHandler.shared.consumeData())
    }

    private static func files(in prompt: AIChatNativePrompt?) -> [AIChatNativePrompt.NativePromptFile]? {
        guard case .query(let query) = prompt?.tool else { return nil }
        return query.files
    }

    /// Loads one PDF-capable model with these limits, as a real models fetch would.
    private func loadPDFModel(maxFiles: Int = 5, maxFileSizeMB: Int = 5, maxTotalFileSizeBytes: Int = 20_000_000, maxPages: Int = 15) async {
        let tier = AIChatAttachmentTierLimits(
            files: AIChatAttachmentFileLimits(maxPerConversation: maxFiles, maxFileSizeMB: maxFileSizeMB,
                                              maxTotalFileSizeBytes: maxTotalFileSizeBytes, maxPagesPerFile: maxPages),
            images: AIChatAttachmentImageLimits(maxPerTurn: 3, maxPerConversation: 3, maxInputCharsWithAttachments: 10_000)
        )
        modelsService.response = AIChatModelsResponse(
            models: [AIChatRemoteModel(id: Self.pdfModelId, name: Self.pdfModelId, provider: "openai", entityHasAccess: true,
                                       supportsImageUpload: false, supportedFileTypes: [AIChatPageContextData.pdfMIMEType],
                                       supportedTools: [], accessTier: ["free"]),
                     AIChatRemoteModel(id: Self.textModelId, name: Self.textModelId, provider: "openai", entityHasAccess: true,
                                       supportsImageUpload: false, supportedFileTypes: [],
                                       supportedTools: [], accessTier: ["free"]),
                     AIChatRemoteModel(id: Self.textFileModelId, name: Self.textFileModelId, provider: "openai", entityHasAccess: true,
                                       supportsImageUpload: false, supportedFileTypes: ["text/plain"],
                                       supportedTools: [], accessTier: ["free"]),
                     AIChatRemoteModel(id: Self.pdfImageModelId, name: Self.pdfImageModelId, provider: "openai", entityHasAccess: true,
                                       supportsImageUpload: true, supportedFileTypes: [AIChatPageContextData.pdfMIMEType],
                                       supportedTools: [], accessTier: ["free"])],
            attachmentLimits: AIChatAttachmentLimits(free: tier, plus: tier, pro: tier)
        )
        preferences.selectedModelId = Self.pdfModelId
        controller.onOmnibarActivated()
        await waitUntil { controller.attachmentLimits != nil && controller.selectedModelSupportsFileUpload }
    }

    private func model(_ id: String) throws -> AIChatModel {
        try #require(controller.models.first { $0.id == id })
    }

    private static func image() -> AIChatImageAttachment {
        AIChatImageAttachment(id: UUID(), image: NSImage(), fileName: "pasted.png", fileURL: nil, skipResize: true)
    }

    private func addFiles(_ count: Int) {
        for _ in 0..<count { controller.addFileAttachmentToActiveTab(Self.file(byteCount: 1_000)) }
    }

    private static func file(byteCount: Int) -> AIChatFileAttachment {
        AIChatFileAttachment(data: Data("%PDF-1.4".utf8), fileName: "spec.pdf", mimeType: AIChatPageContextData.pdfMIMEType,
                             fileSizeBytes: byteCount, pageCount: 1)
    }

    private func pickTabPDF(_ data: Data) async {
        controller.attachPickedTab(tabA)
        await reader.finish("tab-A", with: .read(Self.pdfContext(data)))
        await waitUntil { !reports.values.isEmpty }
    }

    private static func pdfContext(_ data: Data) -> AIChatPageContextData {
        .document(title: "Spec", url: "https://a.example/spec.pdf", mimeType: AIChatPageContextData.pdfMIMEType,
                  data: data.base64EncodedString())
    }

    private static func pdf(pages: Int, password: String? = nil) throws -> Data {
        let data = NSMutableData()
        var mediaBox = CGRect(x: 0, y: 0, width: 200, height: 200)
        let consumer = try #require(CGDataConsumer(data: data as CFMutableData))
        let info = password.map { [kCGPDFContextUserPassword: $0, kCGPDFContextOwnerPassword: $0] as CFDictionary }
        let context = try #require(CGContext(consumer: consumer, mediaBox: &mediaBox, info))
        for _ in 0..<pages {
            context.beginPDFPage(nil)
            context.endPDFPage()
        }
        context.closePDF()
        return data as Data
    }

    private func waitUntil(_ condition: () -> Bool) async {
        let deadline = Date().addingTimeInterval(20)
        while !condition(), Date() < deadline, !Task.isCancelled {
            try? await Task.sleep(nanoseconds: 10_000_000)
        }
    }

    /// Gives pending tasks time to run before asserting that nothing happened.
    private func settle() async {
        try? await Task.sleep(nanoseconds: 100_000_000)
    }
}

private final class ReportedReads {
    var values: [AIChatTabReadFailure?] = []
    /// Every tab id that ever had a chip in the panel.
    var shownChipIds: Set<String> = []
}

/// A tab reader whose reads finish only when the test says so.
@MainActor
private final class ControlledTabReader {
    private(set) var readTabIds: [String] = []
    private var pending: [String: CheckedContinuation<AIChatPageContextRead, Never>] = [:]

    func read(_ attachment: AIChatTabAttachment) async -> AIChatPageContextRead {
        readTabIds.append(attachment.id)
        return await withCheckedContinuation { pending[attachment.id] = $0 }
    }

    func finish(_ tabId: String, with read: AIChatPageContextRead) async {
        let deadline = Date().addingTimeInterval(5)
        while pending[tabId] == nil, Date() < deadline {
            try? await Task.sleep(nanoseconds: 10_000_000)
        }
        pending.removeValue(forKey: tabId)?.resume(returning: read)
    }
}

private final class StubSearchPreferencesPersistor: SearchPreferencesPersistor {
    var showAutocompleteSuggestions = true
}

private final class StubAIChatPreferences: AIChatPreferencesPersisting {
    var selectedModelId: String?
    var selectedModelShortName: String?
    var selectedReasoningEffort: String?
    var selectedReasoningMode: AIChatReasoningMode?
    var selectedTool: AIChatRAGTool?
    var selectedModelIdPublisher: AnyPublisher<String?, Never> { Empty().eraseToAnyPublisher() }
    var selectedReasoningEffortPublisher: AnyPublisher<String?, Never> { Empty().eraseToAnyPublisher() }
}

@MainActor
private final class StubAIChatModelsService: AIChatModelsProviding {
    var response = AIChatModelsResponse(models: [])

    func fetchModels() async throws -> AIChatModelsResponse {
        response
    }
}

@MainActor
private struct StubSubscriptionUpsellPresenter: AIChatOmnibarSubscriptionUpselling {
    func routeGatedSelection(requiredTier: AIChatModelPublicAccessTier,
                             userTier: AIChatUserTier,
                             origin: SubscriptionFunnelOrigin) -> Bool { false }
    func presentSubscriptionActivation() {}
}

@MainActor
private final class RecordingTabReadPixels: DuckAIPromptPixelFiring {
    private(set) var events: [DuckAIPromptPixelEvent] = []

    var fileValidationFailures: [String] {
        events.compactMap { if case .fileValidationFailed(let reason) = $0 { reason } else { nil } }
    }

    nonisolated func fire(_ event: DuckAIPromptPixelEvent) {
        MainActor.assumeIsolated { events.append(event) }
    }
}
