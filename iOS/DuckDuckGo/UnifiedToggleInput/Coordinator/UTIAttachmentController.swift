//
//  UTIAttachmentController.swift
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
import UIKit
import UniformTypeIdentifiers

/// Owns the omnibar UTI's attachment surface: the add / remove / clear write path, the invalid-file
/// recovery lifecycle (`invalidAttachmentRecoveryTasks`), the validation-banner state, the attach
/// button presentation + menu, submit-time validation, and the paste-to-attach flow. Owns the
/// `UnifiedToggleInputAttachmentPresenter` (pickers) and `UnifiedToggleInputPasteHandler` (paste
/// orchestration); rebuilds the shared `UTIAttachmentPolicy` and reads model capabilities live off
/// the coordinator (never captured), reaching it only through `Environment`, the view mutations in
/// `ViewSurface`, and the `Callbacks`. The attachment array itself stays on the view controller and
/// per-tab persistence stays coordinator-side (via `onDraftChanged`).
@MainActor
final class UTIAttachmentController {

    /// The attachment-bar reads + mutations the controller drives on the input view.
    struct ViewSurface {
        let currentAttachments: () -> [UnifiedToggleInputAttachment]
        let isGenerating: () -> Bool
        let addAttachment: (UnifiedToggleInputAttachment) -> Void
        let removeAttachment: (UUID) -> Void
        let removeAllAttachments: () -> Void
        let replaceAttachment: (UUID, UnifiedToggleInputAttachment) -> Void
        let showValidationError: (String) -> Void
        let clearValidationError: () -> Void
        let setImageButtonHidden: (Bool) -> Void
        let setImageButtonEnabled: (Bool) -> Void
        let setAttachmentMenu: (UIMenu?) -> Void
    }

    /// Coordinator / model state read live at call time (never captured). `policy` is rebuilt per read
    /// so it always reflects the current model + pending attachments.
    struct Environment {
        let policy: () -> UTIAttachmentPolicy
        let inputMode: () -> TextEntryMode
        let pixelSurface: () -> UnifiedToggleInputPixelSurface
        let isContextualChatState: () -> Bool
        let supportsImageUpload: () -> Bool
        let supportedFileTypes: () -> [String]
        let hasSelectedModel: () -> Bool
        let keepsUnavailableAttachmentButtonVisible: () -> Bool
        let attachmentLimits: () -> AIChatAttachmentTierLimits?
        let currentTabUID: () -> TabUID?
        let isPageContextAttachable: () -> Bool?
        let pageContextAttachHandler: () -> (() -> Void)?
        let presenterViewController: () -> UIViewController?
        var tabAttachmentSource: () -> MultiTabAttachmentSource? = { nil }
        var tabAttachmentFeatureState: () -> AIChatContextualAttachMoreTabsState = { .unavailable }
        var pageContextRemoveHandler: () -> (() -> Void)? = { nil }
        var isFireTab: () -> Bool = { false }
        var isAttachmentPasteEnabled: () -> Bool = { true }
        var isEditing: () -> Bool = { false }
        var isVoiceSessionActive: () -> Bool = { false }
        var pastedTextSheetMode: (AIChatPastedText) -> PastedTextSheetMode = { _ in .editable(limit: 0) }
        var usesSimplifiedAttachMenu: () -> Bool = { false }
        var attachMenuTools: () -> UTIAttachMenuTools? = { nil }
        /// The footer's error slot, or nil while errors still use the floating banner.
        var attachmentErrors: () -> UTIAttachmentErrorSlot? = { nil }
    }

    /// Coordinator-owned effects an attachment mutation triggers.
    struct Callbacks {
        let onDraftChanged: () -> Void
        let onExpandIfNeeded: () -> Void
        let updateFloatingReturnKey: () -> Void
        var onTabAttached: () -> Void = {}
        var onPastedTextSheetDismissed: () -> Void = {}
    }

    let pasteHandler = UnifiedToggleInputPasteHandler()

    private let pixelReporter: UTIPixelReporter
    private let view: ViewSurface
    private let environment: Environment
    private let callbacks: Callbacks
    private let presenter = UnifiedToggleInputAttachmentPresenter()

    private var invalidAttachmentRecoveryTasks: [UUID: Task<Void, Never>] = [:]
    /// A limit/rejection banner not tied to a specific attachment (image-over-limit, paste rejection). Held so an async attachment/model re-sync can't clear it — `syncValidationError` falls back to this.
    private var transientValidationMessage: String?
    /// Bumped on New Chat so an in-flight paste from the previous conversation is dropped even within the same tab.
    private var pasteConversationToken = UUID()
    /// With footer errors, the Send-time message stays until the draft changes, as the banner did.
    private var submissionErrorMessage: String?
    /// Kept in the draft but off the bar while the selected model can't take them; never sent or counted.
    private(set) var hiddenAttachments: [UnifiedToggleInputAttachment] = []
    /// A document over the page-read cap, shown until the next successful page attach.
    private var isPageTooLargeErrorShown = false

    /// Everything the tab's draft holds, hidden attachments included.
    var draftAttachments: [UnifiedToggleInputAttachment] {
        view.currentAttachments() + hiddenAttachments
    }

    private var errorSlot: UTIAttachmentErrorSlot? { environment.attachmentErrors() }

    init(pixelReporter: UTIPixelReporter,
         view: ViewSurface,
         environment: Environment,
         callbacks: Callbacks) {
        self.pixelReporter = pixelReporter
        self.view = view
        self.environment = environment
        self.callbacks = callbacks
        wirePresenter()
        pasteHandler.delegate = self
    }

    private func wirePresenter() {
        presenter.isFireTabProvider = { [weak self] in
            self?.environment.isFireTab() ?? false
        }
        presenter.tabPickerPixelAttributionProvider = { [weak self] in
            guard let self, canUseTabAttachments else { return nil }
            return pixelReporter.currentTabPixelAttribution()
        }
        presenter.onTabPickerEvent = { [weak self] action, attribution in
            guard let self, case .available = environment.tabAttachmentFeatureState() else { return }
            pixelReporter.reportTabAttachment(action, source: .tabPicker, attribution: attribution)
        }
        presenter.pixelSurfaceProvider = { [weak self] in
            self?.environment.pixelSurface() ?? .addressBar
        }
        presenter.simplifiedPromptBoxProvider = { [weak self] in
            self?.environment.usesSimplifiedAttachMenu() ?? false
        }
        presenter.onExpandIfNeeded = { [weak self] in
            self?.callbacks.onExpandIfNeeded()
        }
        presenter.onImagePicked = { [weak self] image, fileName in
            self?.addImageAttachment(image: image, fileName: fileName)
        }
        presenter.onFilePicked = { [weak self] attachment, metadata in
            self?.addFileAttachment(attachment, sourceURL: metadata.url, entryPoint: .attachmentMenu)
        }
        presenter.onFileValidationFailed = { [weak self] message, metadata in
            self?.handleFileValidationFailed(message: message, metadata: metadata, entryPoint: .attachmentMenu)
        }
        presenter.fileMetadataValidationMessage = { [weak self] metadata in
            self?.environment.policy().fileMetadataValidationError(mimeType: metadata.mimeType, fileSizeBytes: metadata.fileSizeBytes)?.message
        }
    }

    private func handleFileValidationFailed(message: String,
                                            metadata: UnifiedToggleInputAttachmentPresenter.FileMetadata,
                                            entryPoint: FilePickerEntryPoint) {
        let reason: UTIAttachmentPolicy.FileValidationFailureReason
        if let metadataError = environment.policy()
            .fileMetadataValidationError(mimeType: metadata.mimeType, fileSizeBytes: metadata.fileSizeBytes) {
            reason = metadataError.reason
        } else if message == UserText.aiChatAttachmentFileUnreadable {
            reason = .unreadable
        } else {
            reason = .other
        }
        pixelReporter.reportFileValidationFailed(reason: reason, source: "file_picker", entryPoint: entryPoint.rawValue)
        if let errorSlot, message == UserText.aiChatAttachmentUnavailable {
            errorSlot.showTemporary(message)
            return
        }
        addInvalidFileAttachment(metadata: metadata, validationMessage: message)
    }

    // MARK: - Image / file limits

    var allowedFileUTTypes: [UTType] {
        environment.supportedFileTypes().compactMap(Self.contentType(for:))
    }

    private var canPresentFilePicker: Bool {
        environment.policy().canAttachFiles && !allowedFileUTTypes.isEmpty
    }

    // MARK: - Write model

    func addImageAttachment(image: UIImage, fileName: String) {
        guard environment.policy().canAttachImages else { return }
        let attachment = UnifiedToggleInputAttachment.image(AIChatImageAttachment(image: image, fileName: fileName))
        view.addAttachment(attachment)
        callbacks.onDraftChanged()
        clearValidationErrorIfPossible()
        updateAttachButtonPresentation()
    }

    /// `entryPoint` is the route that opened the file picker; nil for files that didn't come through it (paste).
    func addFileAttachment(_ fileAttachment: AIChatFileAttachment, sourceURL: URL? = nil, source: String = "file_picker",
                           entryPoint: FilePickerEntryPoint? = nil) {
        if let validationError = environment.policy().fileValidationError(for: fileAttachment) {
            pixelReporter.reportFileValidationFailed(reason: validationError.reason, source: source, entryPoint: entryPoint?.rawValue)
            if let errorSlot, validationError.message == UserText.aiChatAttachmentUnavailable {
                errorSlot.showTemporary(validationError.message)
                return
            }
            view.addAttachment(.invalidFile(
                UnifiedToggleInputInvalidFileAttachment(
                    id: fileAttachment.id,
                    fileName: fileAttachment.fileName,
                    mimeType: fileAttachment.mimeType,
                    fileSizeBytes: fileAttachment.fileSizeBytes,
                    validationMessage: validationError.message,
                    sourceURL: sourceURL
                )
            ))
            presentChipValidationError(validationError.message)
            callbacks.onDraftChanged()
            updateAttachButtonPresentation()
            return
        }

        pixelReporter.reportFileAttached(source: source, entryPoint: entryPoint?.rawValue)
        view.addAttachment(.file(fileAttachment))
        callbacks.onDraftChanged()
        clearValidationErrorIfPossible()
        updateAttachButtonPresentation()
    }

    func removeAttachment(id: UUID) {
        invalidAttachmentRecoveryTasks[id]?.cancel()
        invalidAttachmentRecoveryTasks[id] = nil
        view.removeAttachment(id)
        transientValidationMessage = nil
        errorSlot?.clearTemporary()
        submissionErrorMessage = nil
        callbacks.onDraftChanged()
        syncValidationErrorForCurrentMode()
        updateAttachButtonPresentation()
    }

    func clearAttachments() {
        transientValidationMessage = nil
        isPageTooLargeErrorShown = false
        let hadHiddenAttachments = !hiddenAttachments.isEmpty
        hiddenAttachments = []
        guard !view.currentAttachments().isEmpty else {
            clearAllValidationErrors()
            if hadHiddenAttachments { callbacks.onDraftChanged() }
            updateAttachButtonPresentation()
            return
        }
        cancelRecoveryTasks()
        view.removeAllAttachments()
        clearAllValidationErrors()
        callbacks.onDraftChanged()
        updateAttachButtonPresentation()
    }

    /// Repopulates the bar from a tab's persisted attachments (tab activation). Drops any in-flight
    /// recovery + the transient banner (which belonged to the previous tab's live paste).
    func replaceAllAttachments(with attachments: [UnifiedToggleInputAttachment]) {
        cancelRecoveryTasks()
        view.removeAllAttachments()
        let policy = environment.policy()
        let hidesUnsupported = errorSlot != nil && environment.hasSelectedModel()
        hiddenAttachments = hidesUnsupported ? attachments.filter { !policy.isAttachmentSupported($0) } : []
        let hiddenIDs = Set(hiddenAttachments.map(\.id))
        attachments.filter { !hiddenIDs.contains($0.id) }.forEach(view.addAttachment)
        transientValidationMessage = nil
        submissionErrorMessage = nil
        isPageTooLargeErrorShown = false
        errorSlot?.clearTemporary()
        syncValidationErrorForCurrentMode()
    }

    func resetPasteConversation() {
        pasteConversationToken = UUID()
    }

    private func addInvalidFileAttachment(
        metadata: UnifiedToggleInputAttachmentPresenter.FileMetadata,
        validationMessage: String
    ) {
        view.addAttachment(.invalidFile(
            UnifiedToggleInputInvalidFileAttachment(
                fileName: metadata.fileName,
                mimeType: metadata.mimeType,
                fileSizeBytes: metadata.fileSizeBytes ?? 0,
                validationMessage: validationMessage,
                sourceURL: metadata.url
            )
        ))
        callbacks.onDraftChanged()
        updateAttachButtonPresentation()
        presentChipValidationError(validationMessage)
    }

    // MARK: - Invalid-attachment recovery

    func revalidateInvalidAttachmentsForSelectedModel() {
        var didChange = false

        for attachment in view.currentAttachments() {
            guard case .invalidFile(let invalidAttachment) = attachment else { continue }
            didChange = revalidateInvalidAttachment(invalidAttachment) || didChange
        }

        guard didChange else { return }
        finishRevalidation()
    }

    @discardableResult
    private func revalidateInvalidAttachment(_ attachment: UnifiedToggleInputInvalidFileAttachment) -> Bool {
        if let validationMessage = metadataValidationMessage(for: attachment) {
            invalidAttachmentRecoveryTasks[attachment.id]?.cancel()
            invalidAttachmentRecoveryTasks[attachment.id] = nil
            return replaceInvalidAttachment(attachment, validationMessage: validationMessage)
        }

        guard attachment.sourceURL != nil else {
            return false
        }

        recoverInvalidAttachmentFromSourceURL(attachment)
        return false
    }

    private func recoverInvalidAttachmentFromSourceURL(_ attachment: UnifiedToggleInputInvalidFileAttachment) {
        guard invalidAttachmentRecoveryTasks[attachment.id] == nil,
              let metadata = fileMetadata(for: attachment) else { return }

        let attachmentID = attachment.id
        invalidAttachmentRecoveryTasks[attachmentID] = Task.detached(priority: .userInitiated) { [weak self] in
            let fileAttachment = UnifiedToggleInputAttachmentPresenter.recoverFileAttachment(from: metadata, id: attachmentID)
            guard !Task.isCancelled else { return }
            await self?.completeInvalidAttachmentRecovery(id: attachmentID, fileAttachment: fileAttachment)
        }
    }

    private func completeInvalidAttachmentRecovery(id: UUID, fileAttachment: AIChatFileAttachment?) {
        invalidAttachmentRecoveryTasks[id] = nil
        guard let attachment = view.currentAttachments().first(where: { $0.id == id }),
              case .invalidFile(let invalidAttachment) = attachment else { return }

        let didChange: Bool
        if let validationMessage = metadataValidationMessage(for: invalidAttachment) {
            didChange = replaceInvalidAttachment(invalidAttachment, validationMessage: validationMessage)
        } else if let fileAttachment {
            didChange = applyRecoveredFileAttachment(fileAttachment, for: invalidAttachment)
        } else {
            didChange = replaceInvalidAttachment(invalidAttachment, validationMessage: UserText.aiChatAttachmentFileUnreadable)
        }

        guard didChange else { return }
        finishRevalidation()
    }

    @discardableResult
    private func applyRecoveredFileAttachment(
        _ fileAttachment: AIChatFileAttachment,
        for attachment: UnifiedToggleInputInvalidFileAttachment
    ) -> Bool {
        if let validationMessage = environment.policy().fileValidationMessage(for: fileAttachment) {
            return replaceInvalidAttachment(attachment, validationMessage: validationMessage)
        }

        view.replaceAttachment(attachment.id, .file(fileAttachment))
        return true
    }

    @discardableResult
    private func replaceInvalidAttachment(
        _ attachment: UnifiedToggleInputInvalidFileAttachment,
        validationMessage: String
    ) -> Bool {
        guard validationMessage != attachment.validationMessage else { return false }
        view.replaceAttachment(
            attachment.id,
            invalidFileAttachment(from: attachment, validationMessage: validationMessage)
        )
        return true
    }

    private func finishRevalidation() {
        callbacks.onDraftChanged()
        updateAttachButtonPresentation()
        callbacks.updateFloatingReturnKey()
        syncValidationErrorForCurrentMode()
    }

    private func invalidFileAttachment(
        from attachment: UnifiedToggleInputInvalidFileAttachment,
        validationMessage: String
    ) -> UnifiedToggleInputAttachment {
        .invalidFile(
            UnifiedToggleInputInvalidFileAttachment(
                id: attachment.id,
                fileName: attachment.fileName,
                mimeType: attachment.mimeType,
                fileSizeBytes: attachment.fileSizeBytes,
                validationMessage: validationMessage,
                sourceURL: attachment.sourceURL
            )
        )
    }

    private func metadataValidationMessage(for attachment: UnifiedToggleInputInvalidFileAttachment) -> String? {
        environment.policy().fileMetadataValidationError(
            mimeType: attachment.mimeType,
            fileSizeBytes: attachment.fileSizeBytes > 0 ? attachment.fileSizeBytes : nil
        )?.message
    }

    private func fileMetadata(for attachment: UnifiedToggleInputInvalidFileAttachment) -> UnifiedToggleInputAttachmentPresenter.FileMetadata? {
        guard let sourceURL = attachment.sourceURL else { return nil }
        return UnifiedToggleInputAttachmentPresenter.FileMetadata(
            fileName: attachment.fileName,
            mimeType: attachment.mimeType,
            fileSizeBytes: attachment.fileSizeBytes > 0 ? attachment.fileSizeBytes : nil,
            url: sourceURL
        )
    }

    func cancelRecoveryTasks() {
        invalidAttachmentRecoveryTasks.values.forEach { $0.cancel() }
        invalidAttachmentRecoveryTasks.removeAll()
    }

    func removeUnsupportedAttachmentsForSelectedModel() {
        guard environment.hasSelectedModel() else { return }
        if errorSlot != nil {
            hideUnsupportedAttachmentsForSelectedModel()
            return
        }
        restoreHiddenAttachments()
        let policy = environment.policy()
        let unsupportedAttachments = view.currentAttachments().filter { attachment in
            policy.isAttachmentSupported(attachment) == false
        }
        unsupportedAttachments.forEach { attachment in
            invalidAttachmentRecoveryTasks[attachment.id]?.cancel()
            invalidAttachmentRecoveryTasks[attachment.id] = nil
            view.removeAttachment(attachment.id)
        }
        revalidateInvalidAttachmentsForSelectedModel()
        syncValidationErrorForCurrentMode()
    }

    /// Puts attachments hidden by the selected model back on the bar.
    func restoreHiddenAttachments() {
        guard !hiddenAttachments.isEmpty else { return }
        let wereHidden = hiddenAttachments
        hiddenAttachments = []
        wereHidden.forEach(view.addAttachment)
        updateAttachButtonPresentation()
    }

    /// Unsupported attachments leave the bar but stay in the draft; switching back to a capable model restores them.
    private func hideUnsupportedAttachmentsForSelectedModel() {
        let policy = environment.policy()
        let restored = hiddenAttachments.filter { policy.isAttachmentSupported($0) }
        let newlyHidden = view.currentAttachments().filter { !policy.isAttachmentSupported($0) }
        if !restored.isEmpty || !newlyHidden.isEmpty {
            let restoredIDs = Set(restored.map(\.id))
            hiddenAttachments.removeAll { restoredIDs.contains($0.id) }
            newlyHidden.forEach { attachment in
                invalidAttachmentRecoveryTasks[attachment.id]?.cancel()
                invalidAttachmentRecoveryTasks[attachment.id] = nil
                view.removeAttachment(attachment.id)
            }
            hiddenAttachments += newlyHidden
            restored.forEach(view.addAttachment)
            callbacks.onDraftChanged()
            updateAttachButtonPresentation()
        }
        revalidateInvalidAttachmentsForSelectedModel()
        syncValidationErrorForCurrentMode()
    }

    // MARK: - Attach button + menu

    func makeAttachmentMenu() -> UIMenu? {
        // Disable "Ask about page" for non-attachable pages (blocklisted media / special page).
        let canAttachPageContext = environment.isContextualChatState() && (environment.isPageContextAttachable() ?? true)
        let policy = environment.policy()
        let tabSelectionContextIdentity = pasteContextIdentity
        var pageContextActionHandler = canAttachPageContext ? environment.pageContextAttachHandler() : nil

        if canUseTabAttachments {
            let currentPageID = environment.tabAttachmentSource()?.currentTabID
            let hasPageCapacity = currentPageID.map {
                policy.selectedTabIDs.contains($0) || policy.canAttachTab(withID: $0)
            } == true
            if hasPageCapacity, pageContextActionHandler != nil {
                pageContextActionHandler = { [weak self] in
                    self?.attachCurrentPage()
                }
            } else {
                pageContextActionHandler = nil
            }
        }

        return presenter.makeAttachmentMenu(
            presenterProvider: { [weak self] in
                self?.environment.presenterViewController()
            },
            onItemSelected: { [weak self] in self?.pixelReporter.reportAttachMenuItemSelected($0) },
            photoSelectionLimit: policy.canAttachImages ? policy.remainingImagesForPicker : 0,
            canAttachFile: canPresentFilePicker,
            allowedFileTypes: allowedFileUTTypes,
            showsPageContextAction: environment.isContextualChatState(),
            pageContextActionHandler: pageContextActionHandler,
            attachableTabs: tabAttachmentCandidates,
            attachedTabIds: policy.selectedTabIDs,
            tabAttachmentLimit: policy.maximumTabAttachmentCount ?? 0,
            isTabSelectionAvailable: { [weak self] in
                guard let self else { return false }
                return self.pasteContextIdentity == tabSelectionContextIdentity
                    && self.canUseTabAttachments && !self.view.isGenerating()
            },
            tabActionHandler: { [weak self] candidate, isAttached, source in
                guard let self, self.pasteContextIdentity == tabSelectionContextIdentity else { return .rejected }
                return self.setTabAttachment(candidate, isAttached: isAttached, attachmentSource: source)
            },
            isSimplified: environment.usesSimplifiedAttachMenu(),
            tools: simplifiedAttachMenuTools
        )
    }

    private var simplifiedAttachMenuTools: UTIAttachMenuTools? {
        environment.usesSimplifiedAttachMenu() ? environment.attachMenuTools() : nil
    }

    var canUseTabAttachments: Bool {
        guard environment.inputMode() == .aiChat,
              !environment.isEditing(), !environment.isVoiceSessionActive(),
              environment.tabAttachmentSource() != nil,
              case .available = environment.tabAttachmentFeatureState() else { return false }
        return true
    }

    var tabAttachmentCandidates: [MultiTabAttachmentCandidate] {
        guard canUseTabAttachments, let source = environment.tabAttachmentSource() else { return [] }
        return source.candidates().filter {
            !environment.isContextualChatState() || $0.tabId != source.currentTabID || environment.isPageContextAttachable() != false
        }
    }

    private func attachCurrentPage() {
        guard !view.isGenerating(), environment.isPageContextAttachable() != false else { return }
        if canUseTabAttachments, let id = environment.tabAttachmentSource()?.currentTabID {
            let policy = environment.policy()
            guard policy.selectedTabIDs.contains(id) || policy.canAttachTab(withID: id) else { return }
        }
        environment.pageContextAttachHandler()?()
        updateAttachButtonPresentation()
    }

    @discardableResult
    func toggleTabAttachment(_ candidate: MultiTabAttachmentCandidate, attachmentSource: TabAttachmentOrigin) -> Bool {
        setTabAttachment(candidate, isAttached: !environment.policy().selectedTabIDs.contains(candidate.tabId), attachmentSource: attachmentSource).isSuccessful
    }

    /// Explicit desired state makes staged picker confirmation safe if the draft changed while it was open.
    @discardableResult
    func setTabAttachment(_ candidate: MultiTabAttachmentCandidate, isAttached: Bool,
                          attachmentSource: TabAttachmentOrigin) -> TabAttachmentSelectionResult {
        guard canUseTabAttachments, !view.isGenerating(),
              let source = environment.tabAttachmentSource() else { return .rejected }
        let policy = environment.policy()
        let wasAttached = policy.selectedTabIDs.contains(candidate.tabId)
        guard wasAttached != isAttached else { return .unchanged }

        if isAttached {
            guard policy.canAttachTab(withID: candidate.tabId),
                  let currentCandidate = tabAttachmentCandidates.first(where: { $0.tabId == candidate.tabId }) else { return .rejected }
            if environment.isContextualChatState(), candidate.tabId == source.currentTabID {
                guard let attach = environment.pageContextAttachHandler() else { return .rejected }
                attach()
            } else {
                let favicon = FaviconsHelper.loadFaviconSync(forDomain: currentCandidate.url.host,
                                                             usingCache: .tabs,
                                                             useFakeFavicon: false).image
                view.addAttachment(.tab(UnifiedToggleInputTabAttachment(tabId: currentCandidate.tabId,
                                                                        title: currentCandidate.title,
                                                                        url: currentCandidate.url,
                                                                        favicon: favicon,
                                                                        source: attachmentSource)))
                pixelReporter.reportTabAttachment(.attached, source: attachmentSource)
                callbacks.onTabAttached()
            }
        } else if environment.isContextualChatState(), candidate.tabId == source.currentTabID {
            guard let remove = environment.pageContextRemoveHandler() else { return .rejected }
            remove()
        } else {
            for attachment in view.currentAttachments() where attachment.tabAttachment?.tabId == candidate.tabId {
                view.removeAttachment(attachment.id)
                pixelReporter.reportAttachmentRemoved(attachment)
            }
        }
        callbacks.onDraftChanged()
        callbacks.onExpandIfNeeded()
        updateAttachButtonPresentation()
        return .changed
    }

    /// The `entry_point` the file attachment pixels report for a file chosen in the system file picker: the route that
    /// opened it. Matches Android's values.
    enum FilePickerEntryPoint: String {
        case attachmentMenu = "attachment_menu"
        case newChatHint = "new_chat_hint"
    }

    /// Opens the system file picker directly, for the page's file picker request and the new chat hint. No-ops when
    /// files can't be attached to the active chat. `entryPoint` and `onCancelled` apply to this picker only, so a
    /// later pick from the attachment menu reports `attachment_menu` again.
    func presentFilePicker(entryPoint: FilePickerEntryPoint = .attachmentMenu, onCancelled: (() -> Void)? = nil) {
        guard canPresentFilePicker, !allowedFileUTTypes.isEmpty, !view.isGenerating(),
              let presenterVC = environment.presenterViewController() else { return }
        let pickerCallbacks = UnifiedToggleInputAttachmentPresenter.PickerCallbacks(
            onExpandIfNeeded: { [weak self] in self?.callbacks.onExpandIfNeeded() },
            onFilePicked: { [weak self] attachment, metadata in
                self?.addFileAttachment(attachment, sourceURL: metadata.url, entryPoint: entryPoint)
            },
            onFileValidationFailed: { [weak self] message, metadata in
                self?.handleFileValidationFailed(message: message, metadata: metadata, entryPoint: entryPoint)
            },
            fileMetadataValidationMessage: { [weak self] metadata in
                self?.environment.policy().fileMetadataValidationError(mimeType: metadata.mimeType,
                                                                       fileSizeBytes: metadata.fileSizeBytes)?.message
            },
            onCancelled: onCancelled
        )
        presenter.presentFilePicker(from: presenterVC, allowedFileTypes: allowedFileUTTypes, callbacks: pickerCallbacks)
    }

    /// Opens the photo library directly, for the new chat hint. No-ops when the active chat can't take another image.
    func presentPhotoPicker() {
        let policy = environment.policy()
        guard policy.canAttachImages, policy.remainingImagesForPicker > 0, !view.isGenerating(),
              let presenterVC = environment.presenterViewController() else { return }
        presenter.presentPhotoLibrary(from: presenterVC, selectionLimit: policy.remainingImagesForPicker)
    }

    func updateAttachButtonPresentation() {
        let policy = environment.policy()
        let supportsPageContextAttachment = environment.isContextualChatState() && environment.pageContextAttachHandler() != nil && (environment.isPageContextAttachable() ?? true)
        let supportsTabAttachment = !tabAttachmentCandidates.isEmpty
        let supportsAttachments = environment.supportsImageUpload() || !allowedFileUTTypes.isEmpty || supportsPageContextAttachment || supportsTabAttachment
        let hasAvailableAttachmentAction = policy.canAttachImages || canPresentFilePicker || supportsPageContextAttachment || supportsTabAttachment
        let canAttachMore = hasAvailableAttachmentAction && !view.isGenerating()
        let showsUnavailableAttachmentButton = environment.hasSelectedModel() && environment.keepsUnavailableAttachmentButtonVisible()
        let hasEnabledTool = simplifiedAttachMenuTools?.menu.hasEnabledItem ?? false
        let canUseTool = hasEnabledTool && !view.isGenerating()
        view.setImageButtonHidden(!supportsAttachments && !hasEnabledTool && !showsUnavailableAttachmentButton)
        view.setImageButtonEnabled(canAttachMore || canUseTool)
        view.setAttachmentMenu((supportsAttachments && canAttachMore) || canUseTool ? makeAttachmentMenu() : nil)
    }

    // MARK: - Validation banner

    /// The Send-time check's message.
    func presentValidationError(_ message: String) {
        guard errorSlot != nil else { return view.showValidationError(message) }
        submissionErrorMessage = message
        syncValidationError()
    }

    private func presentChipValidationError(_ message: String) {
        guard errorSlot != nil else { return view.showValidationError(message) }
        syncValidationError()
    }

    /// Footer errors only: an attach that failed to read, which leaves no chip behind.
    func presentTemporaryAttachmentError(_ message: String) {
        errorSlot?.showTemporary(message)
    }

    /// Footer errors only: a page or tab document over the read cap. It doesn't block Send.
    func setPageTooLargeErrorShown(_ shown: Bool) {
        guard errorSlot != nil, isPageTooLargeErrorShown != shown else { return }
        isPageTooLargeErrorShown = shown
        syncValidationErrorForCurrentMode()
    }

    /// First match wins: an invalid chip, the Send-time message, hidden attachments, then a page too large to read.
    var currentPersistentAttachmentError: String? {
        view.currentAttachments().compactMap(\.validationMessage).first
            ?? submissionErrorMessage
            ?? (hiddenAttachments.isEmpty ? nil : UserText.aiChatAttachmentUnsupportedForSelectedModel)
            ?? (isPageTooLargeErrorShown ? Self.pageTooLargeMessage : nil)
    }

    static var pageTooLargeMessage: String {
        UserText.aiChatAttachmentFileTooLarge(maxFileSizeMB: DocumentPageContextProvider.maxDocumentBytes / 1024 / 1024)
    }

    private func clearAllValidationErrors() {
        guard let errorSlot else { return view.clearValidationError() }
        submissionErrorMessage = nil
        errorSlot.clearTemporary()
        errorSlot.setPersistent(currentPersistentAttachmentError)
    }

    /// Rejected files are excluded: they are never sent, so counting them would hide the contextual
    /// sheet's suggestions over something the user cannot submit.
    var attachmentCount: Int {
        view.currentAttachments().filter {
            switch $0 {
            case .image, .file, .tab, .pastedText: return true
            case .invalidFile: return false
            }
        }.count
    }

    /// For something the input refused that isn't an attachment.
    func presentRejectionBanner(_ message: String) {
        presentTransientValidationError(message)
    }

    /// Needed because `presentRejectionBanner` deliberately survives re-syncs, so nothing else clears
    /// it. Falls back to any attachment-derived message rather than blanking the banner outright.
    func clearRejectionBanner() {
        if let errorSlot { return errorSlot.clearTemporary() }
        guard transientValidationMessage != nil else { return }
        transientValidationMessage = nil
        syncValidationErrorForCurrentMode()
    }

    /// Shows a limit/rejection banner that survives async re-syncs, unlike an attachment-derived one which `syncValidationError` recomputes from the current attachments.
    private func presentTransientValidationError(_ message: String) {
        if let errorSlot { return errorSlot.showTemporary(message) }
        transientValidationMessage = message
        view.showValidationError(message)
    }

    func submissionValidationMessage(mode: TextEntryMode) -> String? {
        guard mode == .aiChat else { return nil }

        let policy = environment.policy()
        if let validationMessage = policy.imageSubmissionValidationMessage() {
            return validationMessage
        }

        return policy.fileSubmissionValidationMessage()
    }

    private func syncValidationError() {
        if let errorSlot { return errorSlot.setPersistent(currentPersistentAttachmentError) }
        if let validationMessage = view.currentAttachments().compactMap(\.validationMessage).first ?? transientValidationMessage {
            view.showValidationError(validationMessage)
        } else {
            view.clearValidationError()
        }
    }

    func syncValidationErrorForCurrentMode() {
        guard environment.inputMode() == .aiChat else {
            transientValidationMessage = nil
            if let errorSlot {
                errorSlot.clearTemporary()
                errorSlot.setPersistent(nil)
            } else {
                view.clearValidationError()
            }
            return
        }

        syncValidationError()
    }

    func clearValidationErrorIfPossible() {
        if errorSlot != nil {
            submissionErrorMessage = nil
            return syncValidationError()
        }
        guard view.currentAttachments().contains(where: \.isInvalid) == false else { return }
        transientValidationMessage = nil
        view.clearValidationError()
    }

    private static func contentType(for mimeType: String) -> UTType? {
        UTType(mimeType: mimeType)
    }
}

// MARK: - Paste-to-Attach

extension UTIAttachmentController: UnifiedToggleInputPasteDelegate {

    /// Keys off model capability (not remaining room) so an over-limit paste is consumed and reported here rather than falling through to UIKit's inline-image insert. Text types are excluded so a copied string always pastes as text (text files remain picker-only); files are only offered when the model's attachment limits are known, so the loader can preflight sizes.
    var pasteAttachmentSupport: UnifiedToggleInputPasteSupport {
        let policy = environment.policy()
        let limits = environment.attachmentLimits()
        let acceptsImages = environment.isAttachmentPasteEnabled() && environment.supportsImageUpload()
        let fileTypes = limits == nil || !environment.isAttachmentPasteEnabled() ? [] : allowedFileUTTypes.filter { !$0.conforms(to: .text) }
        return UnifiedToggleInputPasteSupport(
            isEnabled: environment.inputMode() == .aiChat && !view.isGenerating(),
            acceptsImages: acceptsImages,
            fileTypes: fileTypes,
            acceptsPastedText: !environment.isEditing(),
            maxImageCount: acceptsImages ? policy.remainingImagesForPicker : nil,
            maxFileSizeBytes: limits.map { $0.files.maxFileSizeMB * 1_048_576 },
            remainingFileCount: fileTypes.isEmpty ? nil : policy.remainingFilesInConversation,
            remainingTotalFileBytes: fileTypes.isEmpty ? nil : policy.remainingFileSizeBytes
        )
    }

    /// Identifies the tab AND the conversation, so a paste in flight is dropped if the user starts a New Chat in the same tab (not just on a tab switch).
    var pasteContextIdentity: String? {
        "\(environment.currentTabUID() ?? "-"):\(pasteConversationToken.uuidString)"
    }

    func imageCapacityMessage() -> String? {
        environment.policy().imageCapacityValidationMessage()
    }

    func pasteWillBeginExpandingIfNeeded() {
        callbacks.onExpandIfNeeded()
    }

    @discardableResult
    func addPastedImage(_ image: UIImage, fileName: String) -> Bool {
        guard environment.policy().canAttachImages else { return false }
        addImageAttachment(image: image, fileName: fileName)
        pixelReporter.reportImageAttached(source: "paste")
        return true
    }

    func addPastedFile(_ file: AIChatFileAttachment) {
        addFileAttachment(file, source: "paste")
    }

    /// Reports a load-time-rejected paste as an error banner (no chip, no revalidation) using the reason the loader recorded, so the message and pixel reflect why it was actually rejected.
    func reportRejectedPastedFiles(reason: PasteFileRejectionReason) {
        let files = environment.attachmentLimits()?.files
        let message: String
        let pixelReason: String
        switch reason {
        case .fileTooLarge:
            message = UserText.aiChatAttachmentFileTooLarge(maxFileSizeMB: files?.maxFileSizeMB ?? 0)
            pixelReason = "size_exceeded"
        case .filesExceedTotalSize:
            let maxTotalMB = files.map { Int(ceil(Double($0.maxTotalFileSizeBytes) / 1_048_576)) } ?? 0
            message = UserText.aiChatAttachmentFilesExceedTotalSizeLimit(maxTotalFileSizeMB: maxTotalMB)
            pixelReason = "size_exceeded"
        case .fileCountLimit:
            message = UserText.aiChatAttachmentFileCountLimit(maxFilesPerConversation: files?.maxPerConversation ?? 0)
            pixelReason = "count_exceeded"
        }
        pixelReporter.reportFileValidationFailed(reason: pixelReason, source: "paste")
        presentTransientValidationError(message)
    }

    /// Recorded even when there is no capacity message to show, so a silently dropped paste is still visible in metrics.
    func reportRejectedPastedImages(reason: PasteImageRejectionReason) {
        let pixelReason: String
        switch reason {
        case .capacityReached:
            pixelReason = "count_exceeded"
        case .allowanceTruncated:
            pixelReason = "paste_truncated"
        }
        pixelReporter.reportImageValidationFailed(reason: pixelReason, source: "paste")
    }

    func presentPasteError(_ message: String) {
        presentTransientValidationError(message)
    }

    func addPastedText(_ text: String) {
        callbacks.onExpandIfNeeded()
        view.addAttachment(.pastedText(AIChatPastedText(content: text)))
        pixelReporter.reportPastedText(.attached)
        callbacks.onDraftChanged()
        clearValidationErrorIfPossible()
        updateAttachButtonPresentation()
        callbacks.updateFloatingReturnKey()
    }
}

extension UTIAttachmentController {

    func presentPastedTextSheet(id: UUID) {
        guard let pastedText = view.currentAttachments().first(where: { $0.id == id })?.pastedText,
              let host = environment.presenterViewController() else { return }
        let mode: PastedTextSheetMode = environment.isEditing() ? .viewOnly : environment.pastedTextSheetMode(pastedText)
        pixelReporter.reportPastedText(.sheetOpened)
        PastedTextSheetPresenter.present(pastedText, mode: mode, from: host) { [weak self] outcome in
            guard let self else { return }
            if case .saved(let edited) = outcome {
                replacePastedText(id: id, with: edited)
            }
            callbacks.onPastedTextSheetDismissed()
        }
    }

    private func replacePastedText(id: UUID, with pastedText: AIChatPastedText) {
        guard view.currentAttachments().contains(where: { $0.id == id }) else { return }
        view.replaceAttachment(id, .pastedText(pastedText))
        pixelReporter.reportPastedText(.edited)
        callbacks.onDraftChanged()
    }
}
