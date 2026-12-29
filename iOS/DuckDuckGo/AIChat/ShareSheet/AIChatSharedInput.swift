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
import AIChatShare
import BrowserPrivacy
import Foundation
import ImageIO
import UIKit

/// A share loaded from the store for the Duck.ai input.
struct AIChatSharedInput: Sendable {

    struct File: Sendable {

        enum Content: Sendable {
            case image(UIImage)
            case file(AIChatFileAttachment)
        }

        let kind: AIChatSharedContent.File.Kind
        let fileName: String
        let mimeType: String
        let content: Content
    }

    static let maximumImagePixelSize = 512

    let files: [File]
    let text: String?
    let unreadableFileCount: Int

    /// Blocks on disk; call it off the main thread.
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
            guard let data = try? Data(contentsOf: url, options: .mappedIfSafe), !data.isEmpty else { return nil }
            content = .file(UnifiedToggleInputAttachmentPresenter.makeFileAttachment(data: data, fileName: listed.fileName,
                                                                                    mimeType: mimeType))
        }
        return File(kind: kind, fileName: listed.fileName, mimeType: mimeType, content: content)
    }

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

    /// The selected model if it takes every file, else the first that does, keeping Zero Provider Visibility if possible.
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

protocol AIChatSharedContentClearing {
    func recordLeftForeground(at date: Date)
    func clear(for trigger: FireRequest.Trigger)
}

/// The Fire button removes every share; auto-clear keeps shares made since the app last left the foreground.
struct AIChatSharedContentClearer: AIChatSharedContentClearing {

    static let leftForegroundKey = "aichat.share-sheet.app-left-foreground-at"

    private let stores: AIChatSharedContentStoresProviding
    private let defaults: UserDefaults

    init(stores: AIChatSharedContentStoresProviding = AIChatSharedContentStores(), defaults: UserDefaults = .standard) {
        self.stores = stores
        self.defaults = defaults
    }

    func recordLeftForeground(at date: Date) {
        defaults.set(date, forKey: Self.leftForegroundKey)
    }

    func clear(for trigger: FireRequest.Trigger) {
        switch trigger {
        case .autoClearOnLaunch, .autoClearOnForeground:
            guard let leftForeground = defaults.object(forKey: Self.leftForegroundKey) as? Date else { return }
            stores.stores.forEach { $0.removeAll(createdBefore: leftForeground) }
        case .manualFire, .fireModeAutoClear:
            stores.stores.forEach { $0.removeAll() }
        }
    }
}
