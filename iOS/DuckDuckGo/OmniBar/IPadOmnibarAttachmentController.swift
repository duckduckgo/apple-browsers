//
//  IPadOmnibarAttachmentController.swift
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
import Combine
import UIKit
import UniformTypeIdentifiers
import PixelKit

@MainActor
final class IPadOmnibarDraft {
    var text = ""
    var attachments: [UnifiedToggleInputAttachment] = []
    /// Off the bar while the selected model can't take them; never sent or counted.
    var hiddenAttachments: [UnifiedToggleInputAttachment] = []
    /// The unsent model pick on this tab; `nil` means the new-chat default.
    var modelSelection = UTIModelSelection()
    private(set) var generation = UUID()
    private(set) var isValid = true

    func clear() {
        text = ""
        attachments = []
        hiddenAttachments = []
        modelSelection = UTIModelSelection()
        generation = UUID()
    }

    func invalidate() {
        clear()
        isValid = false
    }
}

@MainActor
final class IPadOmnibarAttachmentController {

    private let store: UTIModelStore
    private let keepsUnavailableAttachmentButtonVisible: Bool
    private let pixelFiring: PixelFiring?
    private let isErrorFooterEnabled: () -> Bool
    /// The footer's attachment error for this input.
    let attachmentErrors: UTIAttachmentErrorSlot
    private let presenter = UnifiedToggleInputAttachmentPresenter()
    private let fallbackDraft = IPadOmnibarDraft()
    private weak var boundDraft: IPadOmnibarDraft?
    private var isRenderingDraft = false
    private let tabAttachmentFeature: AIChatContextualAttachMoreTabsFeatureProviding?
    private var tabAttachmentSource: MultiTabAttachmentSource?
    private var tabCandidatesCancellable: AnyCancellable?
    private var tabAttachmentPreparations: [UUID: MultiTabAttachmentPreparation] = [:]

    var isTabSelectionAllowed: (() -> Bool)?
    /// The page behind the address bar, reported with the tab attachment pixels.
    var pageTypeProvider: (() -> UnifiedToggleInputPromptPageType?)?
    var onTabCandidatesChanged: (() -> Void)?

    private var currentDraft: IPadOmnibarDraft { boundDraft ?? fallbackDraft }

    weak var attachmentsStripView: UnifiedToggleInputAttachmentsStripView? {
        didSet {
            attachmentsStripView?.onAttachmentRemoved = { [weak self] _, attachment, isUserInitiated in
                guard isUserInitiated else { return }
                if attachment.pastedText != nil {
                    self?.firePastedTextPixel(.removed)
                } else if let tab = attachment.tabAttachment {
                    self?.fireTabAttachmentPixel(.removed, source: tab.source)
                } else {
                    UnifiedToggleInputCoordinatorPixelHelper.fireAttachmentRemovedPixel(for: attachment, surface: .addressBar)
                }
            }
            attachmentsStripView?.onAttachmentTapped = { [weak self] id in
                self?.presentPastedTextSheet(id: id)
            }
        }
    }

    /// Supplies the view controller used to present the photo / camera / document pickers.
    var presenterProvider: (() -> UIViewController?)?

    /// Requested after a picker completes, so the omnibar can ensure it stays expanded.
    var onExpandRequested: (() -> Void)?

    /// The prompt limit and the rest of the draft the sheet counts with the paste; the omnibar's length gate answers.
    var pastedTextSheetMode: ((AIChatPastedText) -> PastedTextSheetMode)?

    /// Runs once per sheet however it closed, so the omnibar can bring the input back.
    var onPastedTextSheetDismissed: (() -> Void)?

    private(set) var isPresentingPastedTextSheet = false

    init(store: UTIModelStore,
         keepsUnavailableAttachmentButtonVisible: Bool = false,
         pixelFiring: PixelFiring? = PixelKit.shared,
         attachmentErrors: UTIAttachmentErrorSlot? = nil,
         isErrorFooterEnabled: @escaping () -> Bool = { false },
         tabAttachmentFeature: AIChatContextualAttachMoreTabsFeatureProviding? = nil) {
        self.store = store
        self.tabAttachmentFeature = tabAttachmentFeature
        self.keepsUnavailableAttachmentButtonVisible = keepsUnavailableAttachmentButtonVisible
        self.pixelFiring = pixelFiring
        self.attachmentErrors = attachmentErrors ?? UTIAttachmentErrorSlot()
        self.isErrorFooterEnabled = isErrorFooterEnabled

        presenter.pickerCallbacksProvider = { [weak self] in
            self?.makePickerCallbacks() ?? .init()
        }
        presenter.isFireTabProvider = { [weak self] in self?.tabAttachmentSource?.mode == .fire }
    }

    func bindDraft(_ draft: IPadOmnibarDraft, tabAttachmentSource: MultiTabAttachmentSource? = nil) {
        cancelTabAttachmentPreparations()
        boundDraft = draft
        self.tabAttachmentSource = tabAttachmentSource
        tabCandidatesCancellable = tabAttachmentSource?.tabsPublisher?
            .receive(on: DispatchQueue.main)
            .sink { [weak self, weak draft] _ in
                guard let self, let draft, draft.isValid, self.boundDraft === draft else { return }
                self.pruneUnavailableTabs()
                self.onTabCandidatesChanged?()
            }
        if let tabAttachmentSource {
            let eligibleIDs = Set(tabAttachmentSource.candidates().map(\.tabId))
            draft.attachments.removeAll { $0.tabAttachment.map { !eligibleIDs.contains($0.tabId) } ?? false }
        }
        if store.selectedModel != nil {
            if isErrorFooterEnabled() {
                partitionHiddenAttachments(in: draft)
            } else {
                let policy = attachmentPolicy
                draft.attachments.removeAll { !policy.isAttachmentSupported($0) }
            }
        }
        renderDraft()
        for attachment in draft.attachments.compactMap(\.tabAttachment) {
            prepareTabAttachment(attachment, in: draft)
        }
        attachmentErrors.clearTemporary()
        refreshPersistentError()
    }

    func handleAttachmentsChanged() {
        guard !isRenderingDraft, currentDraft.isValid else { return }
        currentDraft.attachments = attachmentsStripView?.attachments ?? []
        let attachmentIDs = Set(currentDraft.attachments.map(\.id))
        for id in Array(tabAttachmentPreparations.keys) where !attachmentIDs.contains(id) {
            tabAttachmentPreparations.removeValue(forKey: id)?.cancel()
        }
        refreshPersistentError()
    }

    /// First match wins: an invalid chip, then attachments the selected model can't take.
    func refreshPersistentError() {
        guard isErrorFooterEnabled() else { return attachmentErrors.reset() }
        let hiddenMessage = currentDraft.hiddenAttachments.isEmpty ? nil : UserText.aiChatAttachmentUnsupportedForSelectedModel
        attachmentErrors.setPersistent(currentAttachments.compactMap(\.validationMessage).first ?? hiddenMessage)
    }

    /// Why the model picker disables `model`; nil while attachment errors are off.
    func unsupportedAttachmentsNotice(for model: AIChatModel) -> String? {
        guard isErrorFooterEnabled() else { return nil }
        return UTIAttachmentPolicy.unsupportedAttachmentsNotice(for: model, attachments: currentAttachments)
    }

    func makePickerCallbacks() -> UnifiedToggleInputAttachmentPresenter.PickerCallbacks {
        let draft = currentDraft
        let generation = draft.generation
        let model = store.selectedModel
        let limits = store.attachmentLimits
        let policy = { [weak self, weak draft] in
            if let self, let draft, self.currentDraft === draft {
                return self.attachmentPolicy
            }
            return UTIAttachmentPolicy(attachmentLimits: limits, attachmentUsage: nil,
                                       pendingAttachments: draft?.attachments ?? [], model: model)
        }
        return .init(
            onExpandIfNeeded: { [weak self, weak draft] in
                guard let self, let draft, draft.isValid, draft.generation == generation,
                      self.currentDraft === draft else { return }
                self.onExpandRequested?()
            },
            onImagePicked: { [weak self, weak draft] image, fileName in
                guard let draft, draft.isValid, draft.generation == generation,
                      policy().canAttachImages else { return }
                self?.addAttachment(.image(AIChatImageAttachment(image: image, fileName: fileName)), to: draft)
            },
            onFilePicked: { [weak self, weak draft] attachment, metadata in
                guard let draft, draft.isValid, draft.generation == generation else { return }
                self?.addFileAttachment(attachment, sourceURL: metadata.url, to: draft, policy: policy())
            },
            onFileValidationFailed: { [weak self, weak draft] message, metadata in
                guard let draft, draft.isValid, draft.generation == generation else { return }
                self?.addInvalidFileAttachment(metadata: metadata, validationMessage: message, to: draft, policy: policy())
            },
            fileMetadataValidationMessage: { metadata in
                policy().fileMetadataValidationError(mimeType: metadata.mimeType, fileSizeBytes: metadata.fileSizeBytes)?.message
            }
        )
    }

    private func renderDraft() {
        isRenderingDraft = true
        defer { isRenderingDraft = false }
        attachmentsStripView?.removeAllAttachments()
        currentDraft.attachments.forEach { attachmentsStripView?.addAttachment($0) }
    }

    private func addAttachment(_ attachment: UnifiedToggleInputAttachment, to draft: IPadOmnibarDraft) {
        draft.attachments.append(attachment)
        guard currentDraft === draft else { return }
        isRenderingDraft = true
        defer { isRenderingDraft = false }
        attachmentsStripView?.addAttachment(attachment)
        refreshPersistentError()
    }

    /// Limits not loaded yet: nothing to validate the file against, so it's not added and the footer says so briefly.
    private func showsUnavailableInsteadOfChip(_ message: String, for draft: IPadOmnibarDraft) -> Bool {
        guard isErrorFooterEnabled(), message == UserText.aiChatAttachmentUnavailable else { return false }
        if currentDraft === draft { attachmentErrors.showTemporary(message) }
        return true
    }

    // MARK: - Pasted text

    /// A long paste the text view declined becomes a chip in the current draft.
    func addPastedText(_ text: String) {
        addAttachment(.pastedText(AIChatPastedText(content: text)), to: currentDraft)
        firePastedTextPixel(.attached)
        onExpandRequested?()
    }

    /// Opens the shared sheet above whatever the omnibar's presenter already shows.
    func presentPastedTextSheet(id: UUID) {
        guard let pastedText = currentAttachments.first(where: { $0.id == id })?.pastedText,
              let host = presenterProvider?() else { return }
        let draft = currentDraft
        let mode = pastedTextSheetMode?(pastedText) ?? .editable(limit: 0)
        firePastedTextPixel(.sheetOpened)
        isPresentingPastedTextSheet = true
        PastedTextSheetPresenter.present(pastedText, mode: mode, from: host) { [weak self] outcome in
            guard let self else { return }
            isPresentingPastedTextSheet = false
            if case .saved(let edited) = outcome {
                replacePastedText(id: id, with: edited, in: draft)
            }
            onPastedTextSheetDismissed?()
        }
    }

    private func replacePastedText(id: UUID, with pastedText: AIChatPastedText, in draft: IPadOmnibarDraft) {
        guard draft.isValid, let index = draft.attachments.firstIndex(where: { $0.id == id }) else { return }
        let attachment = UnifiedToggleInputAttachment.pastedText(pastedText)
        draft.attachments[index] = attachment
        firePastedTextPixel(.edited)
        guard currentDraft === draft else { return }
        isRenderingDraft = true
        defer { isRenderingDraft = false }
        attachmentsStripView?.replaceAttachment(id: id, with: attachment)
    }

    func reportMenuShown() {
        pixelFiring?.fire(UnifiedToggleInputAttachMenuPixel.shown(surface: .addressBar, simplifiedPromptBox: false), frequency: .dailyAndCount)
    }

    private func firePastedTextPixel(_ action: UnifiedToggleInputPastedTextPixel.Action) {
        pixelFiring?.fire(UnifiedToggleInputPastedTextPixel(action: action, surface: .addressBar), frequency: .dailyAndCount)
    }

    // MARK: - Availability

    /// Whether the selected model accepts uploads or the draft can choose tabs.
    var isAttachButtonAvailable: Bool {
        store.selectedModelSupportsImageUpload || !allowedFileUTTypes.isEmpty || !tabAttachmentCandidates.isEmpty
    }

    var isAttachButtonVisible: Bool {
        isAttachButtonAvailable || (store.selectedModel != nil && keepsUnavailableAttachmentButtonVisible)
    }

    /// Whether the menu offers an upload or lets the user change the tab selection.
    var canAttachMore: Bool {
        attachmentPolicy.canAttachImages || canPresentFilePicker || !tabAttachmentCandidates.isEmpty
    }

    func makeMenu() -> UIMenu? {
        let draft = currentDraft
        let generation = draft.generation
        let isTabSelectionAvailable = { [weak self, weak draft] in
            guard let self, let draft else { return false }
            return draft.isValid && self.currentDraft === draft && draft.generation == generation
                && self.maximumTabAttachmentCount != nil
        }
        let candidates = tabAttachmentCandidates

        return presenter.makeAttachmentMenu(
            presenterProvider: { [weak self] in self?.presenterProvider?() },
            onItemSelected: { [weak self] in
                self?.pixelFiring?.fire(UnifiedToggleInputAttachMenuPixel.itemSelected($0, surface: .addressBar,
                                                                                         simplifiedPromptBox: false), frequency: .dailyAndCount)
            },
            photoSelectionLimit: attachmentPolicy.canAttachImages ? attachmentPolicy.remainingImagesForPicker : 0,
            canAttachFile: canPresentFilePicker,
            allowedFileTypes: allowedFileUTTypes,
            attachableTabs: candidates,
            attachedTabIds: attachmentPolicy.selectedTabIDs,
            tabAttachmentLimit: maximumTabAttachmentCount ?? 0,
            isTabSelectionAvailable: isTabSelectionAvailable,
            tabActionHandler: { [weak self] candidate, isAttached, origin in
                guard isTabSelectionAvailable(), let self else { return .rejected }
                return self.setTabAttachment(candidate, isAttached: isAttached, origin: origin)
            }
        )
    }

    // MARK: - Tab attachments

    var canUseTabAttachments: Bool { maximumTabAttachmentCount != nil }

    var attachedTabIDs: Set<TabUID> { attachmentPolicy.selectedTabIDs }

    func canAttachTab(withID id: TabUID) -> Bool { attachmentPolicy.canAttachTab(withID: id) }

    private var maximumTabAttachmentCount: Int? {
        guard tabAttachmentSource != nil, isTabSelectionAllowed?() == true,
              case .available(let count) = tabAttachmentFeature?.state else { return nil }
        return count
    }

    var tabAttachmentCandidates: [MultiTabAttachmentCandidate] {
        guard let maximumTabAttachmentCount, maximumTabAttachmentCount > 0 else { return [] }
        return tabAttachmentSource?.candidates() ?? []
    }

    private func pruneUnavailableTabs() {
        let eligibleIDs = Set(tabAttachmentSource?.candidates().map(\.tabId) ?? [])
        for attachment in currentAttachments.compactMap(\.tabAttachment) where !eligibleIDs.contains(attachment.tabId) {
            removeTabAttachment(attachment)
        }
    }

    private func removeTabAttachment(_ attachment: UnifiedToggleInputTabAttachment, isUserInitiated: Bool = false) {
        tabAttachmentPreparations.removeValue(forKey: attachment.id)?.cancel()
        currentDraft.attachments.removeAll { $0.id == attachment.id }
        attachmentsStripView?.removeAttachment(id: attachment.id, isUserInitiated: isUserInitiated)
    }

    func setTabAttachment(_ candidate: MultiTabAttachmentCandidate, isAttached: Bool,
                          origin: TabAttachmentOrigin) -> TabAttachmentSelectionResult {
        let existing = currentAttachments.compactMap(\.tabAttachment).first { $0.tabId == candidate.tabId }
        if !isAttached, let existing {
            removeTabAttachment(existing, isUserInitiated: true)
        } else if isAttached, existing == nil {
            guard attachmentPolicy.canAttachTab(withID: candidate.tabId),
                  let candidate = tabAttachmentCandidates.first(where: { $0.tabId == candidate.tabId }) else { return .rejected }
            let favicon = FaviconsHelper.loadFaviconSync(forDomain: candidate.url.host, usingCache: .tabs, useFakeFavicon: false).image
            let draft = currentDraft
            let attachment = UnifiedToggleInputTabAttachment(tabId: candidate.tabId, title: candidate.title, url: candidate.url,
                                                             favicon: favicon, source: origin)
            addAttachment(.tab(attachment), to: draft)
            prepareTabAttachment(attachment, in: draft)
            guard tabAttachmentPreparations[attachment.id] != nil else { return .rejected }
            fireTabAttachmentPixel(.attached, source: origin)
            tabAttachmentFeature?.recordTabAttachment()
        } else {
            return .unchanged
        }
        onExpandRequested?()
        return .changed
    }

    private func fireTabAttachmentPixel(_ action: MultiTabAttachmentPixel.Action, source: TabAttachmentOrigin) {
        let attribution = MultiTabPixelAttribution(surface: .addressBar, pageType: pageTypeProvider?() ?? .unknown)
        pixelFiring?.fire(MultiTabAttachmentPixel(action: action, source: source, attribution: attribution), frequency: .dailyAndCount)
    }

    private var tabAttachmentContext: MultiTabAttachmentContext? {
        guard let tabAttachmentFeature, let tabAttachmentSource else { return nil }
        return MultiTabAttachmentContext(source: tabAttachmentSource, feature: tabAttachmentFeature, includesCurrentTab: true)
    }

    private func prepareTabAttachment(_ attachment: UnifiedToggleInputTabAttachment, in draft: IPadOmnibarDraft) {
        let generation = draft.generation
        let preparation = tabAttachmentContext?.prepare(attachment) { [weak self, weak draft] updated in
            guard let self, let draft, self.currentDraft === draft, draft.isValid, draft.generation == generation,
                  let index = draft.attachments.firstIndex(where: { $0.id == attachment.id }) else { return }
            if let updated {
                draft.attachments[index] = .tab(updated)
                self.attachmentsStripView?.replaceAttachment(id: attachment.id, with: .tab(updated))
            } else {
                self.removeTabAttachment(attachment)
            }
        }
        guard let preparation else {
            removeTabAttachment(attachment)
            return
        }
        guard draft.attachments.contains(where: { $0.id == attachment.id }) else {
            preparation.cancel()
            return
        }
        tabAttachmentPreparations[attachment.id] = preparation
    }

    private func cancelTabAttachmentPreparations() {
        tabAttachmentPreparations.values.forEach { $0.cancel() }
        tabAttachmentPreparations.removeAll()
    }

    // MARK: - Model change

    /// Re-evaluates pending attachments after the selected model changes, dropping any the new model
    /// cannot accept. Any removals notify the omnibar via the strip's `onAttachmentsChanged`; the
    /// caller still refreshes the attach menu directly (limits/types can change with no removal).
    func handleModelChanged() {
        removeUnsupportedAttachmentsForSelectedModel()
    }

    // MARK: - Submission

    var hasAttachments: Bool {
        !currentAttachments.isEmpty
    }

    var pendingAttachments: [UnifiedToggleInputAttachment] {
        currentAttachments
    }

    /// Tab context needs a prompt or another valid attachment.
    var hasValidAttachment: Bool {
        currentAttachments.contains { !$0.isInvalid && !$0.isTab }
    }

    func takeTabAttachmentRequest() -> MultiTabAttachmentRequest? {
        let attachments = currentAttachments.compactMap(\.tabAttachment)
        guard !attachments.isEmpty else { return nil }
        guard maximumTabAttachmentCount != nil, let tabAttachmentContext else {
            attachments.forEach { removeTabAttachment($0) }
            return nil
        }

        let preparations = attachments.compactMap { attachment -> MultiTabAttachmentPreparation? in
            let preparation = tabAttachmentPreparations[attachment.id]
            preparation?.refresh()
            guard let preparation, preparation.canDeliverPreparedContext else {
                removeTabAttachment(attachment)
                return nil
            }
            return preparation
        }
        guard let request = tabAttachmentContext.makeRequest(
            preparations: preparations,
            didDispatch: makePixelReporter().makeTabSubmissionReporter(requestedTabCount: preparations.count)) else {
            return nil
        }
        tabAttachmentPreparations.removeAll()
        return request
    }

    /// iPhone's reporter, so both devices follow the same rules. Tab submissions read only the surface and the page type.
    private func makePixelReporter() -> UTIPixelReporter {
        UTIPixelReporter(firing: UTIPixelFiring(pixelKit: { [pixelFiring] in pixelFiring }), context: { [pageTypeProvider] in
            UTIPixelContext(surface: .addressBar,
                            isDuckAISurfaceForAttribution: false,
                            inputMode: .aiChat,
                            isToggleVisible: true,
                            pageType: pageTypeProvider?() ?? .unknown,
                            duckAIEntrySource: nil)
        })
    }

    /// Whether any pending attachment failed validation. The iPhone flow blocks submission while
    /// this is true; the iPad send path mirrors that.
    var hasInvalidAttachment: Bool {
        currentAttachments.contains(where: \.isInvalid)
    }

    var encodedAttachments: AIChatPromptAttachments {
        UnifiedToggleInputAttachmentEncoder.encode(currentAttachments, imagesSupported: true, filesSupported: true)
    }

    func resetSelection() {
        cancelTabAttachmentPreparations()
        currentDraft.clear()
        renderDraft()
        attachmentErrors.clearTemporary()
        refreshPersistentError()
    }

    // MARK: - Private

    private var currentAttachments: [UnifiedToggleInputAttachment] {
        if boundDraft == nil, !isRenderingDraft {
            fallbackDraft.attachments = attachmentsStripView?.attachments ?? []
        }
        return currentDraft.attachments
    }

    /// Built fresh each access so it reflects the latest model and pending attachments. Usage is nil:
    /// the omnibar composes a brand-new chat, so nothing has been consumed yet.
    private var attachmentPolicy: UTIAttachmentPolicy {
        UTIAttachmentPolicy(
            attachmentLimits: store.attachmentLimits,
            attachmentUsage: nil,
            pendingAttachments: currentAttachments,
            model: store.selectedModel,
            maximumTabAttachmentCount: maximumTabAttachmentCount
        )
    }

    private var allowedFileUTTypes: [UTType] {
        store.selectedModelSupportedFileTypes.compactMap { UTType(mimeType: $0) }
    }

    private var canPresentFilePicker: Bool {
        attachmentPolicy.canAttachFiles && !allowedFileUTTypes.isEmpty
    }

    private func addFileAttachment(_ fileAttachment: AIChatFileAttachment, sourceURL: URL?, to draft: IPadOmnibarDraft, policy: UTIAttachmentPolicy) {
        if let validationError = policy.fileValidationError(for: fileAttachment) {
            PixelKit.fire(Pixel.Event.unifiedToggleInputFileValidationFailed,
                          frequency: .dailyAndCount,
                          options: .parameters(["reason": validationError.reason.rawValue, "surface": UnifiedToggleInputPixelSurface.addressBar.rawValue, "source": "file_picker"]))
            if showsUnavailableInsteadOfChip(validationError.message, for: draft) { return }
            addAttachment(.invalidFile(
                UnifiedToggleInputInvalidFileAttachment(
                    id: fileAttachment.id,
                    fileName: fileAttachment.fileName,
                    mimeType: fileAttachment.mimeType,
                    fileSizeBytes: fileAttachment.fileSizeBytes,
                    validationMessage: validationError.message,
                    sourceURL: sourceURL
                )
            ), to: draft)
            return
        }

        PixelKit.fire(Pixel.Event.unifiedToggleInputFileAttached, frequency: .dailyAndCount, options: .parameters([
            "surface": UnifiedToggleInputPixelSurface.addressBar.rawValue,
            "source": "file_picker",
            UnifiedToggleInputCoordinatorPixelHelper.simplifiedPromptBoxKey: UnifiedToggleInputCoordinatorPixelHelper.simplifiedPromptBoxValue(false)
        ]))
        addAttachment(.file(fileAttachment), to: draft)
    }

    private func addInvalidFileAttachment(
        metadata: UnifiedToggleInputAttachmentPresenter.FileMetadata,
        validationMessage: String,
        to draft: IPadOmnibarDraft,
        policy: UTIAttachmentPolicy
    ) {
        let reason: UTIAttachmentPolicy.FileValidationFailureReason
        if let metadataError = policy.fileMetadataValidationError(
            mimeType: metadata.mimeType,
            fileSizeBytes: metadata.fileSizeBytes
        ) {
            reason = metadataError.reason
        } else if validationMessage == UserText.aiChatAttachmentFileUnreadable {
            reason = .unreadable
        } else {
            reason = .other
        }
        PixelKit.fire(Pixel.Event.unifiedToggleInputFileValidationFailed,
                      frequency: .dailyAndCount,
                      options: .parameters(["reason": reason.rawValue, "surface": UnifiedToggleInputPixelSurface.addressBar.rawValue, "source": "file_picker"]))
        if showsUnavailableInsteadOfChip(validationMessage, for: draft) { return }
        addAttachment(.invalidFile(
            UnifiedToggleInputInvalidFileAttachment(
                fileName: metadata.fileName,
                mimeType: metadata.mimeType,
                fileSizeBytes: metadata.fileSizeBytes ?? 0,
                validationMessage: validationMessage,
                sourceURL: metadata.url
            )
        ), to: draft)
    }

    private func removeUnsupportedAttachmentsForSelectedModel() {
        guard store.selectedModel != nil else { return }
        if isErrorFooterEnabled() {
            if partitionHiddenAttachments(in: currentDraft) { renderDraft() }
            refreshPersistentError()
            return
        }
        if !currentDraft.hiddenAttachments.isEmpty {
            currentDraft.attachments += currentDraft.hiddenAttachments
            currentDraft.hiddenAttachments = []
            renderDraft()
        }
        let policy = attachmentPolicy
        let unsupported = currentAttachments.filter { policy.isAttachmentSupported($0) == false }
        currentDraft.attachments.removeAll { attachment in unsupported.contains { $0.id == attachment.id } }
        isRenderingDraft = true
        defer { isRenderingDraft = false }
        unsupported.forEach { attachmentsStripView?.removeAttachment(id: $0.id) }
    }

    /// Keeps unsupported attachments in the draft but off the bar, and brings back the ones the model now takes.
    @discardableResult
    private func partitionHiddenAttachments(in draft: IPadOmnibarDraft) -> Bool {
        let policy = attachmentPolicy
        let all = draft.attachments + draft.hiddenAttachments
        let visible = all.filter { policy.isAttachmentSupported($0) }
        guard visible.map(\.id) != draft.attachments.map(\.id) else { return false }
        draft.attachments = visible
        draft.hiddenAttachments = all.filter { !policy.isAttachmentSupported($0) }
        return true
    }
}
