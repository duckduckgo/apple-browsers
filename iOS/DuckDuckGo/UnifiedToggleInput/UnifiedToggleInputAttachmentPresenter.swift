//
//  UnifiedToggleInputAttachmentPresenter.swift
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
import BrowserUtilities
import DesignResourcesKit
import DesignResourcesKitIcons
import FoundationExtensions
import PixelKit
import PhotosUI
import SwiftUI
import UIKit
import UniformTypeIdentifiers

@MainActor
final class UnifiedToggleInputAttachmentPresenter: NSObject {

    private static let recentTabsMenuItemLimit = 3
    private static let recentTabTitleCharacterLimit = 28
    private static let recentTabFaviconSize: CGFloat = 16
    private static let menuImageCanvasSize: CGFloat = 20

    struct FileMetadata: Sendable {
        let fileName: String
        let mimeType: String
        let fileSizeBytes: Int?
        let url: URL
    }

    struct PickerCallbacks {
        var onExpandIfNeeded: (() -> Void)?
        var onImagePicked: ((UIImage, String) -> Void)?
        var onFilePicked: ((AIChatFileAttachment, FileMetadata) -> Void)?
        var onFileValidationFailed: ((String, FileMetadata) -> Void)?
        var fileMetadataValidationMessage: ((FileMetadata) -> String?)?
        var onCancelled: (() -> Void)?
    }

    var pickerCallbacksProvider: (() -> PickerCallbacks)?
    private var pickerCallbacks: [ObjectIdentifier: PickerCallbacks] = [:]

    var tabPickerPixelAttributionProvider: (() -> MultiTabPixelAttribution?)?
    var onTabPickerEvent: ((MultiTabAttachmentPixel.Action, MultiTabPixelAttribution) -> Void)?

    var onExpandIfNeeded: (() -> Void)?
    var onImagePicked: ((UIImage, String) -> Void)?
    var onFilePicked: ((AIChatFileAttachment, FileMetadata) -> Void)?
    var onFileValidationFailed: ((String, FileMetadata) -> Void)?
    var fileMetadataValidationMessage: ((FileMetadata) -> String?)?
    /// Supplies the UTI surface for attachment pixels. Set by the coordinator; defaults to `.addressBar`.
    var pixelSurfaceProvider: (() -> UnifiedToggleInputPixelSurface)?
    /// Supplies the temporary `simplified_prompt_box` param for attachment pixels. Hosts without the simplified
    /// prompt box (the iPad address bar) keep the default, `off`.
    var simplifiedPromptBoxProvider: () -> Bool = { false }
    var isFireTabProvider: (() -> Bool)?

    nonisolated static func recoverFileAttachment(from metadata: FileMetadata, id: UUID = UUID()) -> AIChatFileAttachment? {
        fileAttachment(from: metadata, id: id)
    }

    /// Builds a file attachment from already-loaded bytes with PDF inspection; shared by the picker and paste flows.
    nonisolated static func makeFileAttachment(
        data: Data,
        fileName: String,
        mimeType: String,
        fileSizeBytes: Int? = nil,
        id: UUID = UUID()
    ) -> AIChatFileAttachment {
        let pdfInspection = AIChatPDFInspector.inspect(data: data, mimeType: mimeType)
        return AIChatFileAttachment(
            id: id,
            data: data,
            fileName: fileName,
            mimeType: mimeType,
            fileSizeBytes: fileSizeBytes ?? data.count,
            pageCount: pdfInspection.pageCount,
            isEncrypted: pdfInspection.isEncrypted
        )
    }

    func makeAttachmentMenu(
        presenterProvider: @escaping () -> UIViewController?,
        onItemSelected: @escaping (UnifiedToggleInputAttachMenuItem) -> Void,
        photoSelectionLimit: Int,
        canAttachFile: Bool,
        allowedFileTypes: [UTType],
        showsPageContextAction: Bool = false,
        pageContextActionHandler: (() -> Void)? = nil,
        attachableTabs: [MultiTabAttachmentCandidate] = [],
        attachedTabIds: Set<TabUID> = [],
        tabAttachmentLimit: Int = 0,
        isTabSelectionAvailable: @escaping () -> Bool = { false },
        tabActionHandler: ((MultiTabAttachmentCandidate, Bool, TabAttachmentOrigin) -> TabAttachmentSelectionResult)? = nil,
        isSimplified: Bool = false,
        tools: UTIAttachMenuTools? = nil,
        showsRecentTabs: Bool = true
    ) -> UIMenu? {
        let canAttachPhoto = photoSelectionLimit > 0
        let canTakePhoto = canAttachPhoto && UIImagePickerController.isSourceTypeAvailable(.camera)
        let canAttachAllowedFile = canAttachFile && !allowedFileTypes.isEmpty
        let canAttachPageContext = pageContextActionHandler != nil
        let showsTabAction = !attachableTabs.isEmpty && tabActionHandler != nil
        let hasEnabledTool = tools?.menu.hasEnabledItem ?? false
        guard canTakePhoto || canAttachPhoto || canAttachAllowedFile || showsPageContextAction || showsTabAction || hasEnabledTool else { return nil }

        let camera = UIAction(
            title: UserText.aiChatAttachmentOptionTakePhoto,
            image: DesignSystemImages.Glyphs.Size16.camera,
            attributes: canTakePhoto ? [] : .disabled
        ) { [weak self] _ in
            guard canTakePhoto else { return }
            onItemSelected(.camera)
            guard let presenter = presenterProvider() else { return }
            self?.presentCamera(from: presenter)
        }
        let photo = UIAction(
            title: isSimplified ? UserText.aiChatAttachmentOptionAddImages : UserText.aiChatAttachmentOptionAttachPhoto,
            image: DesignSystemImages.Glyphs.Size16.image,
            attributes: canAttachPhoto ? [] : .disabled
        ) { [weak self] _ in
            guard canAttachPhoto else { return }
            onItemSelected(.photoLibrary)
            guard let presenter = presenterProvider() else { return }
            self?.presentPhotoPicker(from: presenter, selectionLimit: photoSelectionLimit)
        }
        let file = UIAction(
            title: isSimplified ? UserText.aiChatAttachmentOptionAddFiles : UserText.aiChatAttachmentOptionAttachFile,
            image: DesignSystemImages.Glyphs.Size16.folder,
            attributes: canAttachAllowedFile ? [] : .disabled
        ) { [weak self] _ in
            guard canAttachAllowedFile else { return }
            onItemSelected(.filePicker)
            guard let presenter = presenterProvider() else { return }
            self?.presentDocumentPicker(from: presenter, allowedFileTypes: allowedFileTypes)
        }
        photo.accessibilityIdentifier = "AIChat.AttachMenu.Image"
        file.accessibilityIdentifier = "AIChat.AttachMenu.File"
        var actions: [UIMenuElement] = [camera, photo, file]

        if showsPageContextAction {
            let page = UIAction(
                title: UserText.aiChatAttachmentOptionAskAboutPage,
                image: DesignSystemImages.Glyphs.Size16.tabContent,
                attributes: canAttachPageContext ? [] : .disabled
            ) { _ in
                guard canAttachPageContext else { return }
                onItemSelected(.page)
                pageContextActionHandler?()
            }
            page.accessibilityIdentifier = "AIChat.AttachMenu.Page"
            actions.append(page)
        }

        if showsTabAction, let tabActionHandler {
            addTabActions(to: &actions,
                          presenterProvider: presenterProvider,
                          attachableTabs: attachableTabs,
                          attachedTabIds: attachedTabIds,
                          attachmentLimit: tabAttachmentLimit,
                          showsRecentTabs: showsRecentTabs && !isSimplified,
                          isAvailable: isTabSelectionAvailable,
                          onItemSelected: onItemSelected,
                          tabActionHandler: tabActionHandler)
        }

        actions.append(contentsOf: Self.makeToolsSection(tools, onItemSelected: onItemSelected))

        return UIMenu(children: actions)
    }

    private static func makeToolsSection(_ tools: UTIAttachMenuTools?,
                                         onItemSelected: @escaping (UnifiedToggleInputAttachMenuItem) -> Void) -> [UIMenuElement] {
        guard let tools, !tools.menu.items.isEmpty else { return [] }
        return [UTIToolsMenuFactory().makeAttachMenuSection(tools.menu) { identifier in
            if let item = UnifiedToggleInputAttachMenuItem(tool: identifier) {
                onItemSelected(item)
            }
            tools.onSelect(identifier)
        }]
    }

    private func addTabActions(to actions: inout [UIMenuElement],
                               presenterProvider: @escaping () -> UIViewController?,
                               attachableTabs: [MultiTabAttachmentCandidate],
                               attachedTabIds: Set<TabUID>,
                               attachmentLimit: Int,
                               showsRecentTabs: Bool,
                               isAvailable: @escaping () -> Bool,
                               onItemSelected: @escaping (UnifiedToggleInputAttachMenuItem) -> Void,
                               tabActionHandler: @escaping (MultiTabAttachmentCandidate, Bool, TabAttachmentOrigin) -> TabAttachmentSelectionResult) {
        if showsRecentTabs {
            actions.insert(Self.makeRecentTabsSection(attachableTabs: attachableTabs,
                                                      attachedTabIds: attachedTabIds,
                                                      attachmentLimit: attachmentLimit,
                                                      onItemSelected: onItemSelected,
                                                      tabActionHandler: tabActionHandler), at: 0)
        }
        actions.append(makeTabPickerAction(presenterProvider: presenterProvider,
                                          attachableTabs: attachableTabs,
                                          attachedTabIds: attachedTabIds,
                                          attachmentLimit: attachmentLimit,
                                          isAvailable: isAvailable,
                                          onItemSelected: onItemSelected,
                                          tabActionHandler: tabActionHandler))
    }

    private static func makeRecentTabsSection(attachableTabs: [MultiTabAttachmentCandidate],
                                              attachedTabIds: Set<TabUID>,
                                              attachmentLimit: Int,
                                              onItemSelected: @escaping (UnifiedToggleInputAttachMenuItem) -> Void,
                                              tabActionHandler: @escaping (MultiTabAttachmentCandidate, Bool, TabAttachmentOrigin) -> TabAttachmentSelectionResult) -> UIMenu {
        let reachedAttachmentLimit = attachedTabIds.count >= attachmentLimit
        let tabActions: [UIAction] = attachableTabs.prefix(recentTabsMenuItemLimit).map { candidate in
            let isAttached = attachedTabIds.contains(candidate.tabId)
            let title = candidate.title
                .replacingOccurrences(of: "\n", with: " ")
                .truncated(to: recentTabTitleCharacterLimit, position: .tail)
            let favicon = makeRecentTabMenuFavicon(for: candidate)
            let isEnabled = isAttached || !reachedAttachmentLimit
            return UIAction(title: title,
                            image: favicon,
                            attributes: isEnabled ? [] : .disabled,
                            state: isAttached ? .on : .off) { action in
                guard isEnabled else { return }
                onItemSelected(.recentTab)
                guard tabActionHandler(candidate, !isAttached, .recentTabs).isSuccessful else { return }
                action.state = action.state == .on ? .off : .on
            }
        }

        let menu = UIMenu(title: UserText.aiChatAttachmentRecentTabsSectionTitle,
                          options: .displayInline,
                          children: tabActions)
        if #available(iOS 16.0, *) {
            menu.preferredElementSize = .large
        }
        if #available(iOS 17.4, *) {
            let displayPreferences = UIMenuDisplayPreferences()
            displayPreferences.maximumNumberOfTitleLines = 1
            menu.displayPreferences = displayPreferences
        }
        return menu
    }

    private static func makeRecentTabMenuFavicon(for candidate: MultiTabAttachmentCandidate) -> UIImage? {
        guard let favicon = FaviconsHelper.loadFaviconSync(
            forDomain: candidate.url.host,
            usingCache: .tabs,
            useFakeFavicon: true).image else { return nil }

        let canvasSize = CGSize(width: menuImageCanvasSize, height: menuImageCanvasSize)
        let faviconOrigin = (menuImageCanvasSize - recentTabFaviconSize) / 2
        let faviconRect = CGRect(x: faviconOrigin,
                                 y: faviconOrigin,
                                 width: recentTabFaviconSize,
                                 height: recentTabFaviconSize)
        return UIGraphicsImageRenderer(size: canvasSize).image { _ in
            favicon.draw(in: faviconRect)
        }.withRenderingMode(.alwaysOriginal)
    }

    private func makeTabPickerAction(presenterProvider: @escaping () -> UIViewController?,
                                     attachableTabs: [MultiTabAttachmentCandidate],
                                     attachedTabIds: Set<TabUID>,
                                     attachmentLimit: Int,
                                     isAvailable: @escaping () -> Bool,
                                     onItemSelected: @escaping (UnifiedToggleInputAttachMenuItem) -> Void,
                                     tabActionHandler: @escaping (MultiTabAttachmentCandidate, Bool, TabAttachmentOrigin) -> TabAttachmentSelectionResult) -> UIAction {
        UIAction(title: UserText.aiChatAttachmentOptionAddTabs,
                 image: DesignSystemImages.Glyphs.Size16.tabContent) { [weak self] _ in
            guard isAvailable() else { return }
            onItemSelected(.tabPicker)
            guard let presenter = presenterProvider() else { return }
            self?.presentTabPicker(from: presenter,
                                   attachableTabs: attachableTabs,
                                   attachedTabIds: attachedTabIds,
                                   attachmentLimit: attachmentLimit,
                                   isAvailable: isAvailable,
                                   tabActionHandler: tabActionHandler)
        }
    }

    private func presentTabPicker(from presenter: UIViewController,
                                  attachableTabs: [MultiTabAttachmentCandidate],
                                  attachedTabIds: Set<TabUID>,
                                  attachmentLimit: Int,
                                  isAvailable: @escaping () -> Bool,
                                  tabActionHandler: @escaping (MultiTabAttachmentCandidate, Bool, TabAttachmentOrigin) -> TabAttachmentSelectionResult) {
        let pixelSession = MultiTabPickerPixelSession(
            attributionProvider: { [weak self] in self?.tabPickerPixelAttributionProvider?() },
            report: { [weak self] in self?.onTabPickerEvent?($0, $1) })
        let viewModel = MultiTabAttachmentPickerViewModel(
            candidates: attachableTabs,
            selectedTabIds: attachedTabIds,
            attachmentLimit: attachmentLimit)
        let picker = MultiTabAttachmentPickerView(viewModel: viewModel)
        let hostingController = MultiTabAttachmentPickerHostingController(rootView: picker)
        hostingController.onAppear = { pixelSession.show() }
        hostingController.onDismiss = { pixelSession.finish() }
        let navigationController = UINavigationController(rootViewController: hostingController)
        navigationController.overrideUserInterfaceStyle = isFireTabProvider?() == true ? .dark : .unspecified

        let closeAction = UIAction { [weak navigationController] _ in
            navigationController?.dismiss(animated: true)
        }
        let closeItem = UIBarButtonItem(title: nil,
                                        image: DesignSystemImages.Glyphs.Size24.close,
                                        primaryAction: closeAction,
                                        menu: nil)
        closeItem.tintColor = UIColor(designSystemColor: .textPrimary)
        closeItem.accessibilityLabel = UserText.aiChatChooseTabsCloseAccessibilityLabel
        hostingController.navigationItem.leftBarButtonItem = closeItem

        let confirmAction = UIAction { [weak navigationController] _ in
            guard isAvailable() else {
                navigationController?.dismiss(animated: true)
                return
            }
            Self.confirmTabSelection(viewModel.selectedTabIds,
                                     initialTabIds: attachedTabIds,
                                     candidates: attachableTabs,
                                     pixelSession: pixelSession,
                                     tabActionHandler: tabActionHandler)
            navigationController?.dismiss(animated: true)
        }
        let confirmItem = UIBarButtonItem(title: nil,
                                          image: DesignSystemImages.Glyphs.Size24.check,
                                          primaryAction: confirmAction,
                                          menu: nil)
        confirmItem.style = .done
        if #available(iOS 26.0, *) {
            confirmItem.style = .prominent
        }
        confirmItem.tintColor = UIColor(designSystemColor: .accentPrimary)
        confirmItem.accessibilityLabel = UserText.aiChatChooseTabsConfirmAccessibilityLabel
        hostingController.navigationItem.rightBarButtonItem = confirmItem

        navigationController.modalPresentationStyle = UIDevice.current.userInterfaceIdiom == .pad ? .formSheet : .pageSheet
        navigationController.preferredContentSize = CGSize(width: 540, height: 720)
        if let sheet = navigationController.sheetPresentationController {
            sheet.detents = [.large()]
            sheet.prefersGrabberVisible = false
        }
        presenter.present(navigationController, animated: true)
    }

    static func confirmTabSelection(_ selectedTabIds: Set<TabUID>,
                                    initialTabIds: Set<TabUID>,
                                    candidates: [MultiTabAttachmentCandidate],
                                    pixelSession: MultiTabPickerPixelSession,
                                    tabActionHandler: (MultiTabAttachmentCandidate, Bool, TabAttachmentOrigin) -> TabAttachmentSelectionResult) {
        let removedTabIds = initialTabIds.subtracting(selectedTabIds)
        let addedTabIds = selectedTabIds.subtracting(initialTabIds)

        var results: [TabAttachmentSelectionResult] = []
        for candidate in candidates where removedTabIds.contains(candidate.tabId) {
            results.append(tabActionHandler(candidate, false, .tabPicker))
        }
        for candidate in candidates where addedTabIds.contains(candidate.tabId) {
            results.append(tabActionHandler(candidate, true, .tabPicker))
        }
        pixelSession.finish(didChoose: results.contains(.changed))
    }

    /// Opens the system file picker directly (bypassing the attachment menu), for the promo "add file" CTA and the
    /// new chat hint. `callbacks`, when given, handle this picker alone in place of the shared ones.
    func presentFilePicker(from presenter: UIViewController, allowedFileTypes: [UTType], callbacks: PickerCallbacks? = nil) {
        presentDocumentPicker(from: presenter, allowedFileTypes: allowedFileTypes, callbacks: callbacks)
    }

    /// Opens the photo library directly (bypassing the attachment menu) for the new chat hint.
    func presentPhotoLibrary(from presenter: UIViewController, selectionLimit: Int) {
        presentPhotoPicker(from: presenter, selectionLimit: selectionLimit)
    }
}

/// Keeps picker navigation actions visible while SwiftUI search is active.
private final class MultiTabAttachmentPickerHostingController: UIHostingController<MultiTabAttachmentPickerView> {
    var onAppear: (() -> Void)?
    var onDismiss: (() -> Void)?

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        onAppear?()
    }

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        if isBeingDismissed || navigationController?.isBeingDismissed == true {
            onDismiss?()
        }
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        configureSearchPresentation()
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        configureSearchPresentation()
    }

    private func configureSearchPresentation() {
        navigationItem.searchController?.hidesNavigationBarDuringPresentation = false
    }
}

private extension UnifiedToggleInputAttachmentPresenter {

    func takeCallbacks(for picker: UIViewController) -> PickerCallbacks {
        pickerCallbacks.removeValue(forKey: ObjectIdentifier(picker)) ?? PickerCallbacks(
            onExpandIfNeeded: onExpandIfNeeded,
            onImagePicked: onImagePicked,
            onFilePicked: onFilePicked,
            onFileValidationFailed: onFileValidationFailed,
            fileMetadataValidationMessage: fileMetadataValidationMessage
        )
    }

    func presentCamera(from presenter: UIViewController) {
        let picker = UIImagePickerController()
        picker.sourceType = .camera
        picker.delegate = self
        pickerCallbacks[ObjectIdentifier(picker)] = pickerCallbacksProvider?()
        presenter.present(picker, animated: true)
    }

    func presentPhotoPicker(from presenter: UIViewController, selectionLimit: Int) {
        var config = PHPickerConfiguration()
        config.filter = .images
        config.selectionLimit = selectionLimit
        let picker = PHPickerViewController(configuration: config)
        picker.delegate = self
        pickerCallbacks[ObjectIdentifier(picker)] = pickerCallbacksProvider?()
        presenter.present(picker, animated: true)
    }

    func presentDocumentPicker(from presenter: UIViewController, allowedFileTypes: [UTType], callbacks: PickerCallbacks? = nil) {
        let picker = UIDocumentPickerViewController(forOpeningContentTypes: allowedFileTypes, asCopy: false)
        picker.allowsMultipleSelection = false
        picker.delegate = self
        pickerCallbacks[ObjectIdentifier(picker)] = callbacks ?? pickerCallbacksProvider?()
        presenter.present(picker, animated: true)
    }

    nonisolated static func fileMetadata(from url: URL) -> FileMetadata? {
        let hasScopedAccess = url.startAccessingSecurityScopedResource()
        defer {
            if hasScopedAccess {
                url.stopAccessingSecurityScopedResource()
            }
        }

        do {
            let values = try url.resourceValues(forKeys: [.contentTypeKey, .fileSizeKey, .nameKey])
            let fileName = values.name ?? url.lastPathComponent
            let mimeType = values.contentType?.preferredMIMEType ?? "application/octet-stream"
            return FileMetadata(fileName: fileName, mimeType: mimeType, fileSizeBytes: values.fileSize, url: url)
        } catch {
            return nil
        }
    }

    nonisolated static func fallbackFileMetadata(from url: URL) -> FileMetadata {
        let mimeType = UTType(filenameExtension: url.pathExtension)?.preferredMIMEType ?? "application/octet-stream"
        return FileMetadata(fileName: url.lastPathComponent, mimeType: mimeType, fileSizeBytes: nil, url: url)
    }

    nonisolated static func fileAttachment(from metadata: FileMetadata, id: UUID = UUID()) -> AIChatFileAttachment? {
        guard !Task.isCancelled else { return nil }

        let hasScopedAccess = metadata.url.startAccessingSecurityScopedResource()
        defer {
            if hasScopedAccess {
                metadata.url.stopAccessingSecurityScopedResource()
            }
        }

        do {
            let data = try Data(contentsOf: metadata.url)
            guard !Task.isCancelled else { return nil }

            return makeFileAttachment(
                data: data,
                fileName: metadata.fileName,
                mimeType: metadata.mimeType,
                fileSizeBytes: metadata.fileSizeBytes,
                id: id
            )
        } catch {
            return nil
        }
    }

}

extension UnifiedToggleInputAttachmentPresenter: PHPickerViewControllerDelegate {

    func picker(_ picker: PHPickerViewController, didFinishPicking results: [PHPickerResult]) {
        let callbacks = takeCallbacks(for: picker)
        picker.dismiss(animated: true)
        callbacks.onExpandIfNeeded?()
        // Read at pick time, so the pixel keeps its params even if the presenter is gone when the image loads.
        let pixelParameters = imageAttachedPixelParameters(source: "photo_library")

        for result in results {
            let provider = result.itemProvider
            guard provider.canLoadObject(ofClass: UIImage.self) else { continue }
            let suggestedName = provider.suggestedName ?? "image"

            provider.loadObject(ofClass: UIImage.self) { object, _ in
                guard let picked = object as? UIImage else { return }
                let image = AIChatImageAttachment.resizedForAttachment(picked)

                Task { @MainActor in
                    PixelKit.fire(Pixel.Event.unifiedToggleInputImageAttached,
                                  frequency: .dailyAndCount,
                                  options: .parameters(pixelParameters))
                    callbacks.onImagePicked?(image, suggestedName)
                }
            }
        }
    }
}

extension UnifiedToggleInputAttachmentPresenter: UIImagePickerControllerDelegate, UINavigationControllerDelegate {

    func imageAttachedPixelParameters(source: String) -> [String: String] {
        typealias Keys = UnifiedToggleInputCoordinatorPixelHelper
        var parameters = ["source": source, "surface": (pixelSurfaceProvider?() ?? .addressBar).rawValue]
        parameters[Keys.simplifiedPromptBoxKey] = Keys.simplifiedPromptBoxValue(simplifiedPromptBoxProvider())
        return parameters
    }

    func imagePickerController(_ picker: UIImagePickerController, didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]) {
        let callbacks = takeCallbacks(for: picker)
        picker.dismiss(animated: true)
        callbacks.onExpandIfNeeded?()
        guard let photo = info[.originalImage] as? UIImage else { return }
        PixelKit.fire(Pixel.Event.unifiedToggleInputImageAttached,
                      frequency: .dailyAndCount,
                      options: .parameters(imageAttachedPixelParameters(source: "camera")))
        Task {
            let image = await Task.detached { AIChatImageAttachment.resizedForAttachment(photo) }.value
            callbacks.onImagePicked?(image, "photo")
        }
    }

    func imagePickerControllerDidCancel(_ picker: UIImagePickerController) {
        let callbacks = takeCallbacks(for: picker)
        picker.dismiss(animated: true)
        callbacks.onExpandIfNeeded?()
    }
}

extension UnifiedToggleInputAttachmentPresenter: UIDocumentPickerDelegate {

    func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
        let callbacks = takeCallbacks(for: controller)
        controller.dismiss(animated: true)
        callbacks.onExpandIfNeeded?()
        guard let url = urls.first else { return }

        Task { [url] in
            let metadata = await Task.detached(priority: .userInitiated) {
                Self.fileMetadata(from: url)
            }.value
            guard let metadata else {
                callbacks.onFileValidationFailed?(UserText.aiChatAttachmentFileUnreadable, Self.fallbackFileMetadata(from: url))
                return
            }

            if let validationMessage = callbacks.fileMetadataValidationMessage?(metadata) {
                callbacks.onFileValidationFailed?(validationMessage, metadata)
                return
            }

            let fileAttachment = await Task.detached(priority: .userInitiated) {
                Self.fileAttachment(from: metadata)
            }.value
            guard let fileAttachment else {
                callbacks.onFileValidationFailed?(UserText.aiChatAttachmentFileUnreadable, metadata)
                return
            }

            callbacks.onFilePicked?(fileAttachment, metadata)
        }
    }

    func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) {
        let callbacks = takeCallbacks(for: controller)
        controller.dismiss(animated: true)
        callbacks.onExpandIfNeeded?()
        callbacks.onCancelled?()
    }
}
