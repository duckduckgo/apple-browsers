//
//  ActionViewController.swift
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

import Core
import UIKit
import UniformTypeIdentifiers
import os.log

/// "Ask Duck.ai" in the share sheet. Has no UI: copies the shared images and PDFs into the app-configuration
/// group container, keeps any text or link, then opens the app on a new Duck.ai chat with them waiting, unsent.
final class ActionViewController: UIViewController {

    private enum Constants {
        static let openURLSelector = "openURL:"
    }

    private var hasStarted = false

    /// The containing app's: this extension's bundle identifier without its last component.
    private static var appBundleIdentifier: String {
        let identifier = Bundle.main.bundleIdentifier ?? ""
        return identifier.components(separatedBy: ".").dropLast().joined(separator: ".")
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        guard !hasStarted else { return }
        hasStarted = true

        let providers = (extensionContext?.inputItems as? [NSExtensionItem] ?? []).flatMap { $0.attachments ?? [] }
        guard let store = DuckAISharedContentStore.appConfigurationGroup() else {
            Logger.lifecycle.error("Ask Duck.ai: app group container unavailable")
            done()
            return
        }
        SharedContentCollector(store: store).collect(from: providers) { [weak self] contentID in
            guard let self else { return }
            if let contentID {
                self.openApp(DuckAIShareDeepLink.url(contentID: contentID, appBundleIdentifier: Self.appBundleIdentifier))
            }
            self.done()
        }
    }

    /// Same responder-chain route as the Share extension: extensions can't call `UIApplication.shared`.
    private func openApp(_ url: URL) {
        let selector = sel_registerName(Constants.openURLSelector)
        var responder = self as UIResponder?
        while let current = responder {
            if #available(iOS 18.0, *) {
                if let application = current as? UIApplication {
                    application.open(url, options: [:], completionHandler: nil)
                    break
                }
            } else if current.responds(to: selector) {
                _ = current.perform(selector, with: url, with: {})
                break
            }
            responder = current.next
        }
    }

    private func done() {
        extensionContext?.completeRequest(returningItems: [], completionHandler: nil)
    }
}

/// Reads every shared item into one `DuckAISharedContent`, in the order shared. Files go straight from the provider's
/// temporary copy into the store, never into memory, which keeps the extension under its memory limit.
private final class SharedContentCollector {

    private static let maximumFileCount = 10

    private let store: DuckAISharedContentStore
    private let contentID = UUID()
    private let lock = NSLock()
    private var files: [Int: DuckAISharedContent.File] = [:]
    private var texts: [Int: String] = [:]
    /// Written only on the main queue, before the loads start.
    private var omittedFileCount = 0
    /// Items that gave nothing Duck.ai can take. Guarded by `lock`.
    private var unsupportedItemCount = 0

    init(store: DuckAISharedContentStore) {
        self.store = store
    }

    /// Calls `completion` on the main queue with the share's id, or nil when nothing was shared at all. A share with
    /// nothing usable still gets an id, so the app opens and says the files couldn't be attached.
    func collect(from providers: [NSItemProvider], completion: @escaping (UUID?) -> Void) {
        let group = DispatchGroup()
        var fileCount = 0
        for (index, provider) in providers.enumerated() {
            Logger.lifecycle.debug("Ask Duck.ai: item \(index) types: \(provider.registeredTypeIdentifiers, privacy: .public)")
            switch DuckAIShareItem.classify(typeIdentifiers: provider.registeredTypeIdentifiers) {
            case .file(let typeIdentifier):
                guard fileCount < Self.maximumFileCount else {
                    omittedFileCount += 1
                    continue
                }
                fileCount += 1
                group.enter()
                provider.loadFileRepresentation(forTypeIdentifier: typeIdentifier) { [self] url, error in
                    guard let url else {
                        Logger.lifecycle.error("Ask Duck.ai: file unavailable: \(error?.localizedDescription ?? "", privacy: .private)")
                        guard provider.canLoadObject(ofClass: UIImage.self) else {
                            markUnsupported()
                            group.leave()
                            return
                        }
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
                    // A file link is a file of a type Duck.ai doesn't take, such as a document shared from Files.
                    guard let url = item as? URL, !url.isFileURL else {
                        markUnsupported()
                        return
                    }
                    record(text: url.absoluteString, index: index)
                }
            case .text:
                group.enter()
                provider.loadItem(forTypeIdentifier: UTType.plainText.identifier, options: nil) { [self] item, _ in
                    defer { group.leave() }
                    guard let text = item as? String else { return }
                    record(text: text, index: index)
                }
            case .textAndURL:
                group.enter()
                provider.loadItem(forTypeIdentifier: UTType.plainText.identifier, options: nil) { [self] text, _ in
                    provider.loadItem(forTypeIdentifier: UTType.url.identifier, options: nil) { [self] url, _ in
                        defer { group.leave() }
                        guard let prompt = DuckAIShareItem.prompt(text: text as? String, url: url as? URL) else { return }
                        record(text: prompt, index: index)
                    }
                }
            case nil:
                guard provider.canLoadObject(ofClass: UIImage.self) else {
                    markUnsupported()
                    continue
                }
                guard fileCount < Self.maximumFileCount else {
                    omittedFileCount += 1
                    continue
                }
                fileCount += 1
                group.enter()
                importImageObject(from: provider, index: index) { group.leave() }
            }
        }
        group.notify(queue: .main) { [self] in
            completion(finish())
        }
    }

    /// The provider deletes its temporary file once this returns, so the copy happens here. One copy at a time keeps
    /// unique names unique.
    private func importFile(at url: URL, typeIdentifier: String, preferredName: String?, index: Int) {
        lock.lock()
        defer { lock.unlock() }
        do {
            files[index] = try store.importFile(at: url, typeIdentifier: typeIdentifier, preferredName: preferredName, contentID: contentID)
        } catch {
            Logger.lifecycle.error("Ask Duck.ai: file copy failed: \(error.localizedDescription, privacy: .private)")
            unsupportedItemCount += 1
        }
    }

    /// Some sources, such as the screenshot preview, hand over an image object rather than a file. It is already in
    /// memory, so it is encoded as PNG and written to the store.
    private func importImageObject(from provider: NSItemProvider, index: Int, completion: @escaping () -> Void) {
        guard provider.canLoadObject(ofClass: UIImage.self) else {
            completion()
            return
        }
        provider.loadObject(ofClass: UIImage.self) { [self] object, error in
            defer { completion() }
            guard let data = (object as? UIImage)?.pngData() else {
                Logger.lifecycle.error("Ask Duck.ai: image unavailable: \(error?.localizedDescription ?? "", privacy: .private)")
                markUnsupported()
                return
            }
            lock.lock()
            defer { lock.unlock() }
            do {
                files[index] = try store.importData(data, typeIdentifier: UTType.png.identifier,
                                                    preferredName: provider.suggestedName, contentID: contentID)
            } catch {
                Logger.lifecycle.error("Ask Duck.ai: image write failed: \(error.localizedDescription, privacy: .private)")
                unsupportedItemCount += 1
            }
        }
    }

    private func markUnsupported() {
        lock.lock()
        defer { lock.unlock() }
        unsupportedItemCount += 1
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
        guard !orderedFiles.isEmpty || text != nil || omittedFileCount + unsupportedItemCount > 0 else {
            store.remove(contentID: contentID)
            return nil
        }
        do {
            try store.write(DuckAISharedContent(id: contentID, createdAt: Date(), files: orderedFiles, text: text,
                                                omittedFileCount: omittedFileCount, unsupportedItemCount: unsupportedItemCount))
            return contentID
        } catch {
            Logger.lifecycle.error("Ask Duck.ai: manifest write failed: \(error.localizedDescription, privacy: .private)")
            store.remove(contentID: contentID)
            return nil
        }
    }
}
