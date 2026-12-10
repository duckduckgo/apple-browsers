//
//  AIChatSharedContentCollector.swift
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

@preconcurrency import Foundation
@preconcurrency import UIKit
import UniformTypeIdentifiers
import os.log

/// Reads every shared item into one `AIChatSharedContent`, in the order shared. Files go straight from the provider's
/// temporary copy into the store, never into memory, which keeps the extension under its memory limit. The activation
/// rules let through only images or only PDFs, up to 10, with any link or text.
public final class AIChatSharedContentCollector: @unchecked Sendable {

    private static let logger = Logger(subsystem: "com.duckduckgo.mobile.ios", category: "Duck.ai share")

    private let store: AIChatSharedContentStore
    private let contentID = UUID()
    private let lock = NSLock()
    private var files: [Int: AIChatSharedContent.File] = [:]
    private var texts: [Int: String] = [:]
    private var failedFileCount = 0

    public init(store: AIChatSharedContentStore) {
        self.store = store
    }

    /// Calls `completion` on the main queue with the share's id, or nil when nothing could be read.
    public func collect(from providers: [NSItemProvider], completion: @escaping @Sendable (UUID?) -> Void) {
        let group = DispatchGroup()
        for (index, provider) in providers.enumerated() {
            // Each provider is read by its own callbacks only, one after another.
            nonisolated(unsafe) let provider = provider
            Self.logger.debug("Duck.ai share: item \(index) types: \(provider.registeredTypeIdentifiers, privacy: .public)")
            switch AIChatShareItem.classify(typeIdentifiers: provider.registeredTypeIdentifiers) {
            case .file(let typeIdentifier):
                group.enter()
                provider.loadFileRepresentation(forTypeIdentifier: typeIdentifier) { [self] url, error in
                    guard let url else {
                        // Some sources, such as the screenshot preview, hand over an image object rather than a file.
                        Self.logger.error("Duck.ai share: file unavailable: \(error?.localizedDescription ?? "", privacy: .private)")
                        importImageObject(from: provider, index: index) { group.leave() }
                        return
                    }
                    importFile(at: url, typeIdentifier: typeIdentifier, preferredName: provider.suggestedName, index: index)
                    group.leave()
                }
            case .url:
                group.enter()
                provider.loadItem(forTypeIdentifier: UTType.url.identifier, options: nil) { [self] item, _ in
                    defer { group.leave() }
                    guard let url = item as? URL else { return }
                    guard url.isFileURL else {
                        record(text: url.absoluteString, index: index)
                        return
                    }
                    importFile(atFileURL: url, preferredName: provider.suggestedName, index: index)
                }
            case .text:
                group.enter()
                provider.loadItem(forTypeIdentifier: UTType.plainText.identifier, options: nil) { [self] item, _ in
                    defer { group.leave() }
                    if let text = item as? String {
                        record(text: text, index: index)
                    } else if let data = item as? Data, let text = String(data: data, encoding: .utf8) {
                        record(text: text, index: index)
                    } else {
                        // A text file, such as a .txt from Files: say it couldn't be attached rather than open nothing.
                        recordFailedFile()
                    }
                }
            case .textAndURL:
                group.enter()
                provider.loadItem(forTypeIdentifier: UTType.plainText.identifier, options: nil) { [self] text, _ in
                    provider.loadItem(forTypeIdentifier: UTType.url.identifier, options: nil) { [self] url, _ in
                        defer { group.leave() }
                        let url = url as? URL
                        // A photo or PDF shared as its file's URL, with text beside it: the file, as the share extension
                        // routed it, plus the text unless it only names the file.
                        if let url, url.isFileURL, AIChatShareItem.fileTypeIdentifier(of: url) != nil {
                            importFile(atFileURL: url, preferredName: provider.suggestedName, index: index)
                            if let text = text as? String, !AIChatShareItem.names(url, text: text) {
                                record(text: text, index: index)
                            }
                            return
                        }
                        guard let prompt = AIChatShareItem.prompt(text: text as? String, url: url) else { return }
                        record(text: prompt, index: index)
                    }
                }
            case nil:
                continue
            }
        }
        group.notify(queue: .main) { [self] in
            completion(finish())
        }
    }

    /// Some apps share a photo or PDF only as its file's URL. Any other file is left out.
    private func importFile(atFileURL url: URL, preferredName: String?, index: Int) {
        guard let typeIdentifier = AIChatShareItem.fileTypeIdentifier(of: url) else { return }
        let isScoped = url.startAccessingSecurityScopedResource()
        defer { if isScoped { url.stopAccessingSecurityScopedResource() } }
        importFile(at: url, typeIdentifier: typeIdentifier, preferredName: preferredName, index: index)
    }

    /// The provider deletes its temporary file once this returns, so the copy happens here. One copy at a time keeps
    /// unique names unique.
    private func importFile(at url: URL, typeIdentifier: String, preferredName: String?, index: Int) {
        lock.lock()
        defer { lock.unlock() }
        do {
            files[index] = try store.importFile(at: url, typeIdentifier: typeIdentifier, preferredName: preferredName, contentID: contentID)
        } catch {
            Self.logger.error("Duck.ai share: file copy failed: \(error.localizedDescription, privacy: .private)")
            failedFileCount += 1
        }
    }

    /// The image is already in memory, so it is encoded as PNG and written to the store.
    private func importImageObject(from provider: NSItemProvider, index: Int, completion: @escaping @Sendable () -> Void) {
        guard provider.canLoadObject(ofClass: UIImage.self) else {
            recordFailedFile()
            completion()
            return
        }
        nonisolated(unsafe) let provider = provider
        provider.loadObject(ofClass: UIImage.self) { [self] object, error in
            defer { completion() }
            guard let data = (object as? UIImage)?.pngData() else {
                Self.logger.error("Duck.ai share: image unavailable: \(error?.localizedDescription ?? "", privacy: .private)")
                recordFailedFile()
                return
            }
            lock.lock()
            defer { lock.unlock() }
            do {
                files[index] = try store.importData(data, typeIdentifier: UTType.png.identifier,
                                                    preferredName: provider.suggestedName, contentID: contentID)
            } catch {
                Self.logger.error("Duck.ai share: image write failed: \(error.localizedDescription, privacy: .private)")
                failedFileCount += 1
            }
        }
    }

    private func recordFailedFile() {
        lock.lock()
        defer { lock.unlock() }
        failedFileCount += 1
    }

    private func record(text: String, index: Int) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        lock.lock()
        defer { lock.unlock() }
        texts[index] = trimmed
    }

    private func finish() -> UUID? {
        lock.lock()
        defer { lock.unlock() }
        let orderedFiles = files.sorted { $0.key < $1.key }.map(\.value)
        var seenTexts = Set<String>()
        let orderedTexts = texts.sorted { $0.key < $1.key }.map(\.value).filter { seenTexts.insert($0).inserted }
        let text = orderedTexts.isEmpty ? nil : orderedTexts.joined(separator: "\n")
        // A share whose files all failed still opens the app, which says they weren't attached.
        guard !orderedFiles.isEmpty || text != nil || failedFileCount > 0 else {
            store.remove(contentID: contentID)
            return nil
        }
        do {
            try store.write(AIChatSharedContent(id: contentID, createdAt: Date(), files: orderedFiles, text: text,
                                                failedFileCount: failedFileCount))
            return contentID
        } catch {
            Self.logger.error("Duck.ai share: manifest write failed: \(error.localizedDescription, privacy: .private)")
            store.remove(contentID: contentID)
            return nil
        }
    }
}
