//
//  AIChatSharedInput.swift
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
import Core
import AIChatShare
import Foundation
import ImageIO
import UIKit

/// A share read back from the store into memory, ready for the Duck.ai input.
struct AIChatSharedInput: Sendable {

    struct File: Sendable {

        enum Content: Sendable {
            /// Already scaled down to what an attachment sends.
            case image(UIImage)
            /// Built off the main thread, as opening a PDF to count its pages can take a while.
            case file(AIChatFileAttachment)
        }

        let kind: AIChatSharedContent.File.Kind
        let fileName: String
        let mimeType: String
        let content: Content
    }

    /// The longest side an image attachment keeps (`AIChatImageAttachment` scales to it).
    static let maximumImagePixelSize = 512

    let files: [File]
    let text: String?
    /// Files the manifest lists that couldn't be read.
    let unreadableFileCount: Int

    /// Reads every listed file. Blocks on disk, so call it off the main thread. Images are decoded straight to their
    /// attachment size, so a full-size photo is never held in memory.
    static func load(_ content: AIChatSharedContent, from store: AIChatSharedContentStore) -> AIChatSharedInput {
        var files: [File] = []
        var unreadableFileCount = 0
        for listed in content.files {
            guard let url = try? store.fileURL(for: listed, contentID: content.id),
                  let file = loadFile(listed, at: url) else {
                unreadableFileCount += 1
                continue
            }
            files.append(file)
        }
        // Files the extension couldn't copy count as unreadable too, so the app says they weren't attached.
        return AIChatSharedInput(files: files, text: content.text, unreadableFileCount: unreadableFileCount + content.failedFileCount)
    }

    private static func loadFile(_ listed: AIChatSharedContent.File, at url: URL) -> File? {
        guard let kind = listed.kind, let mimeType = listed.mimeType else { return nil }
        let content: File.Content
        switch kind {
        case .image:
            guard let image = downsampledImage(at: url) else { return nil }
            content = .image(image)
        case .pdf:
            // Mapped, not read: a PDF over the size limit is rejected from its byte count without its pages ever
            // entering memory, and one under it is read only as it's used. The store unlinks the copy but never
            // rewrites it, so the mapping stays valid.
            guard let data = try? Data(contentsOf: url, options: .mappedIfSafe), !data.isEmpty else { return nil }
            content = .file(UnifiedToggleInputAttachmentPresenter.makeFileAttachment(data: data, fileName: listed.fileName,
                                                                                    mimeType: mimeType))
        }
        return File(kind: kind, fileName: listed.fileName, mimeType: mimeType, content: content)
    }

    /// Decodes only as many pixels as the attachment keeps, applying the photo's orientation.
    static func downsampledImage(at url: URL, maximumPixelSize: Int = maximumImagePixelSize) -> UIImage? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary) else {
            return nil
        }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: maximumPixelSize
        ]
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return nil }
        return UIImage(cgImage: image)
    }

    /// The selected model when it takes every shared file, otherwise the first model the user can pick that does,
    /// keeping Zero Provider Visibility when the selected model has it and another such model takes the files. Nil
    /// when no model takes them all. Uses the attachment policy's test: images need image upload, other files need
    /// their MIME type listed.
    func capableModel(in models: [AIChatModel], selectedModelID: String?) -> AIChatModel? {
        let capable = models.filter { model in
            model.entityHasAccess && files.allSatisfy { file in
                switch file.kind {
                case .image: return model.supportsImageUpload
                case .pdf: return model.supportedFileTypes.contains(file.mimeType)
                }
            }
        }
        if let selected = capable.first(where: { $0.id == selectedModelID }) {
            return selected
        }
        let selectedHasExtraPrivacyProtections = models.first { $0.id == selectedModelID }?.provider == .oss
        if selectedHasExtraPrivacyProtections, let privateModel = capable.first(where: { $0.provider == .oss }) {
            return privateModel
        }
        return capable.first
    }
}

/// Which shares a Fire burn removes. A share made after the app last left the foreground was made while the user was
/// away: it's the one the app is being opened with, so auto-clear, which runs as the app opens, keeps it. The Fire
/// button removes every share.
enum AIChatSharedContentClearing {

    static let leftForegroundKey = "aichat.share-sheet.app-left-foreground-at"

    static func recordLeftForeground(at date: Date, defaults: UserDefaults = .standard) {
        defaults.set(date, forKey: leftForegroundKey)
    }

    static func clear(for trigger: FireRequest.Trigger, store: AIChatSharedContentStore?, defaults: UserDefaults = .standard) {
        guard let store else { return }
        switch trigger {
        case .autoClearOnLaunch, .autoClearOnForeground:
            // With no record of leaving, any share may be the one being opened; the 24-hour expiry still removes it.
            guard let leftForeground = defaults.object(forKey: leftForegroundKey) as? Date else { return }
            store.removeAll(createdBefore: leftForeground)
        case .manualFire, .fireModeAutoClear:
            store.removeAll()
        }
    }
}
