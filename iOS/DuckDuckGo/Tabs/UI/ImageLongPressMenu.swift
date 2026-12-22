//
//  ImageLongPressMenu.swift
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
import Common
import DesignResourcesKitIcons
import ImageIO
import os.log
import Photos
import PixelKit
import UIKit
import UniformTypeIdentifiers
import WebKit

private enum LongPressAskDuckAIPixel: PixelKit.Event {
    case shown(LongPressAskDuckAIMenuMeasurement.Target)
    case clicked(LongPressAskDuckAIMenuMeasurement.Target)

    var name: String {
        switch self {
        case .shown: "long_press_ask_duck_ai_shown"
        case .clicked: "long_press_ask_duck_ai_clicked"
        }
    }

    var parameters: [String: String]? {
        switch self {
        case .shown(let target), .clicked(let target): ["target": target.rawValue]
        }
    }

    var standardParameters: [PixelKitStandardParameter]? { nil }
}

@MainActor
final class LongPressAskDuckAIMenuMeasurement {
    enum Target: String {
        case image
        case imageLink = "image_link"
    }

    let target: Target
    private let pixelFiring: PixelFiring?
    private var didShow = false

    init(target: Target, pixelFiring: PixelFiring?) {
        self.target = target
        self.pixelFiring = pixelFiring
    }

    func rowShown() {
        guard !didShow else { return }
        didShow = true
        pixelFiring?.fire(LongPressAskDuckAIPixel.shown(target))
    }

    func rowSelected() {
        pixelFiring?.fire(LongPressAskDuckAIPixel.clicked(target))
    }
}

@MainActor
final class ImageLongPressMenu: NSObject, WKScriptMessageHandler, UIContextMenuInteractionDelegate {

    private struct ImageHit {
        let imageURL: URL
        let pageURL: URL
        let rect: CGRect
        let point: CGPoint
    }

    private enum ImageFileAction {
        case copy
        case share
    }

    private static let world = WKContentWorld.world(name: "DuckDuckGo.ImageLongPress")
    private static let handlerName = "standaloneImageHit"
    private static let defaultDownloadMaxBytes = 5 * 1_048_576

    private let pixelFiring: PixelFiring?
    private weak var tab: TabViewController?
    private weak var webView: WKWebView?
    private lazy var interaction = UIContextMenuInteraction(delegate: self)
    private var pendingHit: (image: ImageHit, receivedAt: TimeInterval)?
    private var documentID = UUID()
    private let linkedMenuMeasurements = NSMapTable<UIAction, LongPressAskDuckAIMenuMeasurement>.weakToStrongObjects()
    private var photoSaveTasks: [UUID: Task<Void, Never>] = [:]

    init(tab: TabViewController, webView: WKWebView, pixelFiring: PixelFiring? = PixelKit.shared) {
        self.pixelFiring = pixelFiring
        self.tab = tab
        self.webView = webView
        super.init()
        webView.configuration.userContentController.add(self, contentWorld: Self.world, name: Self.handlerName)
        webView.addInteraction(interaction)
    }

    func detach() {
        cancelPhotoSaves()
        pendingHit = nil
        guard let webView else { return }
        webView.removeInteraction(interaction)
        webView.configuration.userContentController.removeScriptMessageHandler(forName: Self.handlerName, contentWorld: Self.world)
        webView.evaluateJavaScript("globalThis.stopImageLongPress?.()", in: nil, in: Self.world, completionHandler: nil)
    }

    func documentDidCommit() {
        cancelPhotoSaves()
        documentID = UUID()
        pendingHit = nil
        webView?.evaluateJavaScript(Self.hitScript, in: nil, in: Self.world, completionHandler: nil)
    }

    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        guard message.frameInfo.isMainFrame, let webView, message.webView === webView else { return }
        pendingHit = nil
        guard let values = message.body as? [String: Any],
              let imageURL = Self.validImageURL(from: values["image"] as? String),
              let pageURL = webView.url, values["page"] as? String == pageURL.absoluteString,
              let rect = values["rect"] as? [Double], rect.count == 4, rect.allSatisfy(\.isFinite),
              rect[2] > 0, rect[3] > 0,
              let point = values["point"] as? [Double], point.count == 2, point.allSatisfy(\.isFinite) else { return }
        let hit = ImageHit(imageURL: imageURL, pageURL: pageURL,
                           rect: CGRect(x: rect[0], y: rect[1], width: rect[2], height: rect[3]),
                           point: CGPoint(x: point[0], y: point[1]))
        pendingHit = (hit, ProcessInfo.processInfo.systemUptime)
    }

    func contextMenuInteraction(_ interaction: UIContextMenuInteraction,
                                configurationForMenuAtLocation location: CGPoint) -> UIContextMenuConfiguration? {
        defer { pendingHit = nil }
        let documentID = documentID
        guard let pendingHit, ProcessInfo.processInfo.systemUptime - pendingHit.receivedAt < 2.5,
              isCurrentDocument(pendingHit.image.pageURL, id: documentID) else { return nil }
        let hit = pendingHit.image
        let measurement = LongPressAskDuckAIMenuMeasurement(target: .image, pixelFiring: pixelFiring)
        return UIContextMenuConfiguration(identifier: nil, previewProvider: { [weak self] in
            guard let self, self.isCurrentDocument(hit.pageURL, id: documentID) else { return nil }
            return self.makePreview(for: hit, at: location)
        }, actionProvider: { [weak self] _ in
            guard let self, self.isCurrentDocument(hit.pageURL, id: documentID) else { return nil }
            let askAction = self.makeAskAction(imageURL: hit.imageURL, pageURL: hit.pageURL,
                                               documentID: documentID, measurement: measurement)
            let menu = self.makeMenu(for: hit, at: location, documentID: documentID, askAction: askAction)
            measurement.rowShown()
            return menu
        })
    }

    func linkedImageAction(for linkURL: URL, pageURL: URL) async -> UIAction? {
        let documentID = documentID
        guard let webView, isCurrentDocument(pageURL, id: documentID) else { return nil }
        let result = try? await webView.evaluateJavaScript("globalThis.takeLinkedImageHit?.() ?? null",
                                                           in: nil, contentWorld: Self.world)
        guard isCurrentDocument(pageURL, id: documentID), let hit = result as? [String: String],
              hit["page"] == pageURL.absoluteString,
              let imageURL = Self.linkedImageURL(from: hit["image"], link: hit["link"], matching: linkURL) else { return nil }
        let measurement = LongPressAskDuckAIMenuMeasurement(target: .imageLink, pixelFiring: pixelFiring)
        let action = makeAskAction(imageURL: imageURL, pageURL: pageURL, documentID: documentID, measurement: measurement)
        linkedMenuMeasurements.setObject(measurement, forKey: action)
        return action
    }

    func reportLinkedImageMenuShown(for action: UIAction) {
        guard tab?.isLongPressAskDuckAIAvailable == true else { return }
        linkedMenuMeasurements.object(forKey: action)?.rowShown()
    }

    static func linkedImageURL(from image: String?, link: String?, matching linkURL: URL) -> URL? {
        guard let link, URL(string: link) == linkURL else { return nil }
        return validImageURL(from: image)
    }

    private static func validImageURL(from image: String?) -> URL? {
        guard let image, image.hasPrefix("data:") || image.utf8.count <= defaultDownloadMaxBytes * 2,
              let url = URL(string: image),
              let scheme = url.scheme, ["http", "https", "data", "blob"].contains(scheme) else { return nil }
        return url
    }

    private func isCurrentDocument(_ pageURL: URL, id: UUID) -> Bool {
        guard let tab, let webView else { return false }
        return documentID == id && tab.imageLongPressMenu === self && tab.webView === webView
            && webView.url == pageURL && tab.isLongPressAskDuckAIAvailable
    }

    private func makeAskAction(imageURL: URL, pageURL: URL, documentID: UUID,
                               measurement: LongPressAskDuckAIMenuMeasurement) -> UIAction {
        TabViewController.makeLongPressAskDuckAIAction { [weak self] in
            guard let self, self.isCurrentDocument(pageURL, id: documentID) else { return }
            measurement.rowSelected()
            guard let tab = self.tab, let webView = self.webView, let main = tab.parent as? MainViewController else { return }
            let isImageDocument = measurement.target == .image && imageURL == pageURL && tab.isTopLevelImageDocument(at: pageURL)
            let isCurrentDocument: @MainActor () -> Bool = { [weak self] in
                self?.isCurrentDocument(pageURL, id: documentID) == true
            }
            main.openChatWithLongPressImage(from: tab, isImageDocument: isImageDocument, isCurrentDocument: isCurrentDocument) { [weak webView] fileLimits in
                guard let webView, isCurrentDocument() else { return nil }
                let image = await Self.downloadImage(imageURL, from: webView, pageURL: pageURL, fileLimits: fileLimits)
                return isCurrentDocument() ? image : nil
            }
        }
    }

    private func makePreview(for hit: ImageHit, at location: CGPoint) -> UIViewController? {
        guard let webView else { return nil }
        let scale = webView.scrollView.zoomScale
        let rect = CGRect(x: location.x + (hit.rect.minX - hit.point.x) * scale,
                          y: location.y + (hit.rect.minY - hit.point.y) * scale,
                          width: hit.rect.width * scale, height: hit.rect.height * scale).intersection(webView.bounds)
        guard !rect.isNull, !rect.isEmpty else { return nil }

        let imageView = UIImageView()
        imageView.contentMode = .scaleAspectFit
        imageView.backgroundColor = .secondarySystemBackground
        let preview = UIViewController()
        preview.view = imageView
        let fit = min(1, 360 / max(rect.width, rect.height))
        preview.preferredContentSize = CGSize(width: rect.width * fit, height: rect.height * fit)
        let configuration = WKSnapshotConfiguration()
        configuration.rect = rect
        configuration.afterScreenUpdates = false
        webView.takeSnapshot(with: configuration) { [weak imageView] image, _ in
            imageView?.image = image
        }
        return preview
    }

    private func makeMenu(for hit: ImageHit, at location: CGPoint, documentID: UUID, askAction: UIAction) -> UIMenu {
        let canOpenInNewTab = hit.imageURL.scheme.map { ["http", "https"].contains($0) } ?? false
        return UIMenu(children: [
            UIAction(title: UserText.actionSaveImageToPhotos, image: DesignSystemImages.Glyphs.Size16.downloads) { [weak self] _ in
                self?.saveToPhotos(hit, documentID: documentID)
            },
            UIAction(title: UserText.actionCopy, image: DesignSystemImages.Glyphs.Size16.copy) { [weak self] _ in
                self?.performFileAction(.copy, for: hit, at: location, documentID: documentID)
            },
            askAction,
            UIAction(title: UserText.actionShare, image: DesignSystemImages.Glyphs.Size16.shareApple) { [weak self] _ in
                self?.performFileAction(.share, for: hit, at: location, documentID: documentID)
            },
            UIAction(title: UserText.actionOpenImageInNewTab, image: DesignSystemImages.Glyphs.Size16.image,
                     attributes: canOpenInNewTab ? [] : .disabled) { [weak self] _ in
                guard canOpenInNewTab, let self, self.isCurrentDocument(hit.pageURL, id: documentID),
                      let tab = self.tab, tab.isTabCurrentlyPresented() else { return }
                tab.onNewTabAction(url: hit.imageURL)
            }
        ])
    }

    private func performFileAction(_ action: ImageFileAction, for hit: ImageHit, at location: CGPoint, documentID: UUID) {
        guard isCurrentDocument(hit.pageURL, id: documentID), let webView else { return }
        Task { [weak self, weak webView] in
            guard let webView else { return }
            let data = await Self.downloadData(hit.imageURL, from: webView, pageURL: hit.pageURL, maxBytes: Self.defaultDownloadMaxBytes)
            guard let self, self.isCurrentDocument(hit.pageURL, id: documentID),
                  let tab = self.tab, tab.isTabCurrentlyPresented() else { return }
            guard let data, let source = Self.validatedImageSource(data), let type = CGImageSourceGetType(source) else {
                self.showFileActionFailure(UserText.imageMenuLoadFailed, in: tab)
                return
            }

            switch action {
            case .copy:
                UIPasteboard.general.setData(data, forPasteboardType: type as String)
            case .share:
                let provider = NSItemProvider()
                provider.registerDataRepresentation(forTypeIdentifier: type as String, visibility: .all) { completion in
                    completion(data, nil)
                    return nil
                }
                let items = UIActivityItemsConfiguration(itemProviders: [provider])
                let sheet = UIActivityViewController(activityItemsConfiguration: items)
                tab.present(controller: sheet, fromView: webView, atPoint: location)
            }
        }
    }

    private func saveToPhotos(_ hit: ImageHit, documentID: UUID) {
        guard isCurrentDocument(hit.pageURL, id: documentID), let webView else { return }
        let operationID = UUID()
        photoSaveTasks[operationID] = Task { [weak self, weak webView] in
            defer { self?.photoSaveTasks.removeValue(forKey: operationID) }
            guard let webView, !Task.isCancelled else { return }

            let canSave: @MainActor () -> Bool = { [weak self] in
                !Task.isCancelled && self?.isCurrentDocument(hit.pageURL, id: documentID) == true
                    && self?.tab?.isTabCurrentlyPresented() == true
            }
            let showFailure: @MainActor (String) -> Void = { [weak self] message in
                guard canSave(), let self, let tab = self.tab else { return }
                self.showFileActionFailure(message, in: tab)
            }

            let status = await PHPhotoLibrary.requestAuthorization(for: .addOnly)
            guard canSave() else { return }
            guard status == .authorized || status == .limited else {
                Logger.general.error("Save to Photos authorization failed with status \(status.rawValue, privacy: .public)")
                showFailure(UserText.imageMenuSaveFailed)
                return
            }

            guard let fileURL = Self.makeTemporaryImageFileURL() else {
                showFailure(UserText.imageMenuLoadFailed)
                return
            }
            defer { try? FileManager.default.removeItem(at: fileURL.deletingLastPathComponent()) }

            let downloaded = await Self.downloadPhotoFile(hit, in: webView, to: fileURL)
            guard canSave() else { return }
            guard downloaded, let type = Self.photoType(at: fileURL) else {
                showFailure(UserText.imageMenuLoadFailed)
                return
            }

            do {
                try await Self.importPhoto(at: fileURL, type: type)
            } catch {
                let error = error as NSError
                Logger.general.error("Save to Photos failed: \(error.domain, privacy: .public) code \(error.code, privacy: .public)")
                showFailure(UserText.imageMenuSaveFailed)
            }
        }
    }

    private static func importPhoto(at fileURL: URL, type: UTType) async throws {
        let importURL: URL
        if let filenameExtension = type.preferredFilenameExtension {
            importURL = fileURL.appendingPathExtension(filenameExtension)
            try FileManager.default.moveItem(at: fileURL, to: importURL)
        } else {
            importURL = fileURL
        }
        try await PHPhotoLibrary.shared().performChanges {
            let options = PHAssetResourceCreationOptions()
            if #available(iOS 26.0, *) {
                options.contentType = type
            } else {
                options.uniformTypeIdentifier = type.identifier
            }
            PHAssetCreationRequest.forAsset().addResource(with: .photo, fileURL: importURL, options: options)
        }
    }

    func cancelPhotoSaves() {
        photoSaveTasks.values.forEach { $0.cancel() }
        photoSaveTasks.removeAll()
    }

    private func showFileActionFailure(_ message: String, in tab: TabViewController) {
        ActionMessageView.present(message: message,
                                  presentationLocation: .withBottomBar(andAddressBarBottom: tab.appSettings.currentAddressBarPosition.isBottom))
    }
}

extension ImageLongPressMenu {

    private static func downloadImage(_ url: URL, from webView: WKWebView, pageURL: URL, fileLimits: AIChatAttachmentFileLimits?) async -> UIImage? {
        guard let maxBytes = imageDownloadByteLimit(maxFileSizeMB: fileLimits?.maxFileSizeMB),
              let data = await downloadData(url, from: webView, pageURL: pageURL, maxBytes: maxBytes) else { return nil }
        return decode(data)
    }

    static func imageDownloadByteLimit(maxFileSizeMB: Int?) -> Int? {
        guard let maxFileSizeMB else { return defaultDownloadMaxBytes }
        guard maxFileSizeMB != 0 else { return nil }
        let (bytes, overflow) = maxFileSizeMB.multipliedReportingOverflow(by: 1_048_576)
        return overflow || bytes < 0 ? defaultDownloadMaxBytes : bytes
    }

    private static func downloadData(_ url: URL, from webView: WKWebView, pageURL: URL, maxBytes: Int) async -> Data? {
        guard webView.url == pageURL else { return nil }
        switch url.scheme {
        case "http", "https":
            guard let fileURL = makeTemporaryImageFileURL() else { return nil }
            defer { try? FileManager.default.removeItem(at: fileURL.deletingLastPathComponent()) }
            let downloaded = await ImageDownload(destination: fileURL, maxBytes: maxBytes).download(from: url, in: webView)
            guard downloaded, webView.url == pageURL else { return nil }
            return readDownloadedData(from: fileURL, maxBytes: maxBytes)
        case "data", "blob":
            break
        default:
            return nil
        }

        let value = try? await webView.callAsyncJavaScript(fetchScript, arguments: ["url": url.absoluteString, "maxBytes": maxBytes],
                                                          in: nil, contentWorld: world)
        guard webView.url == pageURL, let encoded = value as? String,
              encoded.utf8.count / 2 <= maxBytes, let data = Data(base64Encoded: encoded),
              data.count <= maxBytes else { return nil }
        return data
    }

    private static func readDownloadedData(from destination: URL, maxBytes: Int) -> Data? {
        guard let size = try? destination.resourceValues(forKeys: [.fileSizeKey]).fileSize,
              size > 0, size <= maxBytes,
              let file = try? FileHandle(forReadingFrom: destination) else { return nil }
        defer { try? file.close() }
        guard let data = try? file.read(upToCount: size + 1), data.count == size else { return nil }
        return data
    }

    private static func makeTemporaryImageFileURL() -> URL? {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
            return directory.appendingPathComponent("image")
        } catch {
            return nil
        }
    }

    private static func downloadPhotoFile(_ hit: ImageHit, in webView: WKWebView, to destination: URL) async -> Bool {
        guard webView.url == hit.pageURL else { return false }
        switch hit.imageURL.scheme {
        case "http", "https":
            return await ImageDownload(destination: destination, maxBytes: nil).download(from: hit.imageURL, in: webView)
        case "data", "blob":
            return await writeWebKitImageFile(hit, in: webView, to: destination)
        default:
            return false
        }
    }

    private static func writeWebKitImageFile(_ hit: ImageHit, in webView: WKWebView, to destination: URL) async -> Bool {
        guard FileManager.default.createFile(atPath: destination.path, contents: nil),
              let file = try? FileHandle(forWritingTo: destination) else { return false }
        defer { try? file.close() }

        let id = UUID().uuidString
        return await withTaskCancellationHandler {
            defer { stopWebKitImageRead(id, in: webView) }
            guard !Task.isCancelled, webView.url == hit.pageURL else { return false }
            let started = try? await webView.callAsyncJavaScript(
                startImageFileReadScript, arguments: ["id": id, "url": hit.imageURL.absoluteString], in: nil, contentWorld: world
            )
            guard started as? Bool == true else { return false }

            var wroteBytes = false
            while !Task.isCancelled, webView.url == hit.pageURL {
                let value = try? await webView.callAsyncJavaScript(
                    readImageFileChunkScript, arguments: ["id": id], in: nil, contentWorld: world
                )
                guard !Task.isCancelled, webView.url == hit.pageURL, let encoded = value as? String else { return false }
                if encoded.isEmpty { return wroteBytes }
                guard let chunk = Data(base64Encoded: encoded), !chunk.isEmpty else { return false }
                do {
                    try file.write(contentsOf: chunk)
                    wroteBytes = true
                } catch {
                    return false
                }
            }
            return false
        } onCancel: {
            Task { @MainActor [weak webView] in
                if let webView { Self.stopWebKitImageRead(id, in: webView) }
            }
        }
    }

    private static func stopWebKitImageRead(_ id: String, in webView: WKWebView) {
        webView.evaluateJavaScript("globalThis.imageFileReads?.get('\(id)')?.stop()", in: nil, in: world, completionHandler: nil)
    }

    private static func photoType(at fileURL: URL) -> UTType? {
        guard let source = CGImageSourceCreateWithURL(fileURL as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary) else { return nil }
        return validatedImageType(in: source, maxPixels: nil)
    }

    static func decode(_ data: Data) -> UIImage? {
        guard let source = validatedImageSource(data),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: 512
              ] as CFDictionary) else { return nil }
        return UIImage(cgImage: image)
    }

    private static func validatedImageSource(_ data: Data) -> CGImageSource? {
        guard let source = CGImageSourceCreateWithData(data as CFData, [kCGImageSourceShouldCache: false] as CFDictionary),
              validatedImageType(in: source, maxPixels: 50_000_000) != nil else { return nil }
        return source
    }

    private static func validatedImageType(in source: CGImageSource, maxPixels: Int?) -> UTType? {
        guard let identifier = CGImageSourceGetType(source),
              let type = UTType(identifier as String), type.conforms(to: .image), !type.conforms(to: .svg),
              let attributes = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = attributes[kCGImagePropertyPixelWidth] as? Int, width > 0,
              let height = attributes[kCGImagePropertyPixelHeight] as? Int, height > 0,
              maxPixels.map({ width <= $0 / height }) ?? true else { return nil }
        return type
    }

    // Leave WebKit's link callout on linked images and use the app interaction for standalone images.
    private static let hitScript = """
        if (!globalThis.stopImageLongPress) {
            const style = document.createElement("style");
            style.textContent = "img:not(a[href] img) { -webkit-touch-callout: none !important; }";
            (document.head ?? document.documentElement).append(style);

            let linkedHit;
            const onPointerDown = event => {
                if (!event.isTrusted || !event.isPrimary) return;
                const path = event.composedPath();
                const image = path.find(node => node instanceof HTMLImageElement && node.currentSrc);
                const link = path.find(node => node instanceof HTMLAnchorElement && node.hasAttribute("href"));
                linkedHit = image && link ? {
                    image: image.currentSrc, link: link.href, page: location.href, startedAt: performance.now()
                } : undefined;
                const handler = globalThis.webkit.messageHandlers.standaloneImageHit;
                if (!image || link) {
                    handler.postMessage({});
                    return;
                }
                // Read the site's callout style without our standalone image rule.
                const wasDisabled = style.disabled;
                style.disabled = true;
                let siteDisablesCallout;
                try {
                    siteDisablesCallout = getComputedStyle(image).getPropertyValue("-webkit-touch-callout") === "none";
                } finally {
                    style.disabled = wasDisabled;
                }
                if (siteDisablesCallout) {
                    handler.postMessage({});
                    return;
                }
                const rect = image.getBoundingClientRect();
                handler.postMessage({
                    image: image.currentSrc,
                    page: location.href,
                    point: [event.clientX, event.clientY],
                    rect: [rect.left, rect.top, rect.width, rect.height]
                });
            };
            document.addEventListener("pointerdown", onPointerDown, { capture: true, passive: true });

            globalThis.takeLinkedImageHit = () => {
                const candidate = linkedHit;
                linkedHit = undefined;
                if (!candidate || performance.now() - candidate.startedAt > 2500) return null;
                return { image: candidate.image, link: candidate.link, page: candidate.page };
            };
            globalThis.stopImageLongPress = () => {
                document.removeEventListener("pointerdown", onPointerDown, true);
                style.remove();
                delete globalThis.takeLinkedImageHit;
                delete globalThis.stopImageLongPress;
            };
        }
        """

    private static let startImageFileReadScript = """
        const reads = globalThis.imageFileReads ??= new Map();
        const controller = new AbortController();
        const entry = {
            reader: null, chunk: null, offset: 0,
            stop() {
                reads.delete(id);
                controller.abort();
            }
        };
        reads.set(id, entry);
        try {
            const response = await fetch(url, {
                cache: "no-store",
                credentials: "same-origin",
                redirect: "error",
                signal: controller.signal
            });
            if (!response.ok || !response.body) {
                entry.stop();
                return false;
            }
            entry.reader = response.body.getReader();
            return true;
        } catch {
            entry.stop();
            return false;
        }
        """

    private static let readImageFileChunkScript = """
        const entry = globalThis.imageFileReads?.get(id);
        if (!entry?.reader) return null;
        while (!entry.chunk || entry.offset === entry.chunk.byteLength) {
            const { done, value } = await entry.reader.read();
            if (done) return "";
            entry.chunk = value;
            entry.offset = 0;
        }
        const end = Math.min(entry.offset + 256 * 1024, entry.chunk.byteLength);
        const chunk = entry.chunk.subarray(entry.offset, end);
        entry.offset = end;
        return await new Promise(resolve => {
            const reader = new FileReader();
            reader.onload = () => resolve(reader.result.split(",", 2)[1]);
            reader.onerror = () => resolve(null);
            reader.readAsDataURL(new Blob([chunk]));
        });
        """

    private static let fetchScript = """
        const controller = new AbortController();
        const timer = setTimeout(() => controller.abort(), 15000);
        try {
            const response = await fetch(url, {
                cache: "no-store",
                credentials: "same-origin",
                redirect: "error",
                signal: controller.signal
            });
            if (!response.ok || !response.body || Number(response.headers.get("Content-Length")) > maxBytes) return null;
            const reader = response.body.getReader();
            const chunks = [];
            let length = 0;
            while (true) {
                const { done, value } = await reader.read();
                if (done) break;
                length += value.byteLength;
                if (length > maxBytes) {
                    controller.abort();
                    return null;
                }
                chunks.push(value);
            }
            return await new Promise(resolve => {
                const reader = new FileReader();
                reader.onload = () => resolve(reader.result.split(",", 2)[1]);
                reader.onerror = () => resolve(null);
                reader.readAsDataURL(new Blob(chunks));
            });
        } finally {
            clearTimeout(timer);
        }
        """
}

@MainActor
private final class ImageDownload: NSObject, WKDownloadDelegate {

    private let maxBytes: Int?
    private let deadline: DispatchTime?
    private let destination: URL

    private var continuation: CheckedContinuation<Bool, Never>?
    private var watchdog: Task<Void, Never>?
    private var activeDownload: WKDownload?
    private var progressObservation: NSKeyValueObservation?

    init(destination: URL, maxBytes: Int?) {
        self.destination = destination
        self.maxBytes = maxBytes
        deadline = maxBytes.map { _ in DispatchTime.now() + DispatchTimeInterval.seconds(15) }
    }

    private var canContinue: Bool {
        continuation != nil && (deadline.map { DispatchTime.now() < $0 } ?? true)
    }

    func download(from url: URL, in webView: WKWebView) async -> Bool {
        // WebKit holds the download delegate weakly.
        defer { withExtendedLifetime(self) {} }
        let downloaded = await withTaskCancellationHandler {
            await withCheckedContinuation { (continuation: CheckedContinuation<Bool, Never>) in
                guard !Task.isCancelled else {
                    continuation.resume(returning: false)
                    return
                }
                self.continuation = continuation
                if let deadline {
                    watchdog = Task { [weak self] in
                        let now = DispatchTime.now()
                        if now < deadline {
                            do {
                                try await Task.sleep(nanoseconds: deadline.uptimeNanoseconds - now.uptimeNanoseconds)
                            } catch {
                                return
                            }
                        }
                        self?.cancel()
                    }
                }
                let request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData)
                webView.startDownload(using: request) { [weak self] download in
                    guard let self, self.canContinue else {
                        download.cancel(nil)
                        return
                    }
                    self.activeDownload = download
                    download.delegate = self
                    if let maxBytes = self.maxBytes {
                        self.progressObservation = download.progress.observe(\.completedUnitCount, options: .new) { @Sendable [weak self] _, change in
                            guard let receivedBytes = change.newValue, receivedBytes > Int64(maxBytes) else { return }
                            Task { @MainActor in self?.cancel() }
                        }
                    }
                }
            }
        } onCancel: {
            Task { @MainActor [weak self] in self?.cancel() }
        }
        return downloaded && !Task.isCancelled
    }

    func download(_ download: WKDownload,
                  decidedPolicyForHTTPRedirection response: HTTPURLResponse,
                  newRequest: URLRequest) async -> WKDownload.RedirectPolicy {
        let sourceScheme = response.url?.scheme?.lowercased()
        let destinationScheme = newRequest.url?.scheme?.lowercased()
        guard canContinue,
              sourceScheme == "http" || sourceScheme == "https",
              destinationScheme == "http" || destinationScheme == "https",
              !(sourceScheme == "https" && destinationScheme == "http") else {
            finish(false)
            return .cancel
        }
        return .allow
    }

    func download(_ download: WKDownload, decideDestinationUsing response: URLResponse, suggestedFilename: String) async -> URL? {
        guard canContinue, let response = response as? HTTPURLResponse,
              (200..<300).contains(response.statusCode),
              maxBytes.map({ response.expectedContentLength <= Int64($0) }) ?? true else {
            finish(false)
            return nil
        }
        return destination
    }

    func downloadDidFinish(_ download: WKDownload) {
        finish(canContinue)
    }

    func download(_ download: WKDownload, didFailWithError error: Error, resumeData: Data?) {
        finish(false)
    }

    private func cancel() {
        guard continuation != nil else { return }
        let download = activeDownload
        let directory = destination.deletingLastPathComponent()
        finish(false)
        download?.cancel { _ in
            try? FileManager.default.removeItem(at: directory)
        }
    }

    private func finish(_ downloaded: Bool) {
        guard let continuation else { return }
        self.continuation = nil
        watchdog?.cancel()
        watchdog = nil
        progressObservation = nil
        activeDownload = nil
        continuation.resume(returning: downloaded)
    }
}

extension TabViewController {

    var isLongPressAskDuckAIAvailable: Bool {
        !isAITab && !isLinkPreview && aiChatSettings.isAIChatEnabled
            && AIChatTabSwitcherMenusFeature(featureFlagger: featureFlagger).isAvailable
            && unifiedToggleInputFeature.isFullTabChatInputAvailable
    }

    func updateImageLongPressMenu(documentChanged: Bool = false) {
        guard isLongPressAskDuckAIAvailable, let webView, webView.url != nil else {
            imageLongPressMenu?.detach()
            imageLongPressMenu = nil
            return
        }
        if let imageLongPressMenu {
            if documentChanged { imageLongPressMenu.documentDidCommit() }
        } else {
            let menu = ImageLongPressMenu(tab: self, webView: webView)
            imageLongPressMenu = menu
            menu.documentDidCommit()
        }
    }
}
