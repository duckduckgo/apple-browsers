//
//  ShareViewController.swift
//  ShareExtension
//
//  Copyright © 2017 DuckDuckGo. All rights reserved.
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

import AppRouting
import DuckAIShare
import InstallStatistics
import Social
import UIKit
import UniformTypeIdentifiers

class ShareViewController: SLComposeServiceViewController {

    struct Identifier {
        static let url = "public.url"
        static let text = "public.plain-text"
    }

    struct Constants {
        static let openURLSelector = "openURL:"
    }

    /// Set in the Info.plist of the builds that send images and PDFs to Duck.ai; Release leaves it out.
    private static let sharesFilesToDuckAIKey = "DuckAIShareFiles"
    private static let maximumDuckAIFileCount = 10

    private var hasStarted = false

    override func configurationItems() -> [Any]! {
        guard !hasStarted else { return [] }
        hasStarted = true
        guard Bundle.main.object(forInfoDictionaryKey: Self.sharesFilesToDuckAIKey) as? Bool == true else {
            openLinkOrSearch()
            return []
        }
        let providers = (extensionContext?.inputItems as? [NSExtensionItem] ?? []).flatMap { $0.attachments ?? [] }
        Self.fileTypes(of: providers) { [weak self] types in
            guard let self else { return }
            if Self.duckAITakes(types) {
                self.shareToDuckAI(providers)
            } else {
                self.openLinkOrSearch()
            }
        }
        return []
    }

    private func openLinkOrSearch() {
        if let urlProvider = getItemProvider(identifier: Identifier.url) {
            loadUrl(fromUrlProvider: urlProvider)
        } else if let textProvider = getItemProvider(identifier: Identifier.text) {
            loadText(fromTextProvider: textProvider)
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) {
            self.cancel()
        }
    }

    /// Images or PDFs, never both, up to the share sheet limit, as Ask Duck.ai takes them.
    private static func duckAITakes(_ fileTypes: [UTType]) -> Bool {
        guard !fileTypes.isEmpty, fileTypes.count <= maximumDuckAIFileCount else { return false }
        return fileTypes.allSatisfy { $0.conforms(to: .pdf) } || fileTypes.allSatisfy { !$0.conforms(to: .pdf) }
    }

    /// The type of each image or PDF shared, including one shared only as its file's URL. Calls back on the main queue.
    private static func fileTypes(of providers: [NSItemProvider], completion: @escaping ([UTType]) -> Void) {
        let group = DispatchGroup()
        let lock = NSLock()
        var types: [UTType] = []
        for provider in providers {
            if case .file(let identifier) = DuckAIShareItem.classify(typeIdentifiers: provider.registeredTypeIdentifiers),
               let type = UTType(identifier) {
                types.append(type)
            } else if provider.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) {
                group.enter()
                provider.loadItem(forTypeIdentifier: UTType.url.identifier, options: nil) { item, _ in
                    defer { group.leave() }
                    guard let url = item as? URL, let identifier = DuckAIShareItem.fileTypeIdentifier(of: url),
                          let type = UTType(identifier) else { return }
                    lock.lock()
                    types.append(type)
                    lock.unlock()
                }
            }
        }
        group.notify(queue: .main) { completion(types) }
    }

    /// Same handoff as Ask Duck.ai, through the statistics group, the only one this extension has.
    private func shareToDuckAI(_ providers: [NSItemProvider]) {
        guard let group = Bundle.main.object(forInfoDictionaryKey: "STATISTICS_APP_GROUP") as? String,
              let store = DuckAISharedContentStore.appGroup(group) else {
            cancel()
            return
        }
        let appBundleIdentifier = (Bundle.main.bundleIdentifier ?? "").components(separatedBy: ".").dropLast().joined(separator: ".")
        DuckAISharedContentCollector(store: store).collect(from: providers) { [weak self] contentID in
            DispatchQueue.main.async {
                guard let self else { return }
                if let contentID {
                    self.openDeepLink(DuckAIShareDeepLink.url(contentID: contentID, appBundleIdentifier: appBundleIdentifier))
                }
                self.cancel()
            }
        }
    }

    private func getItemProvider(identifier: String) -> NSItemProvider? {

        guard let item = extensionContext?.inputItems.first as? NSExtensionItem else {
            return nil
        }

        guard let attachments = item.attachments else { return nil }

        for attachment in attachments where attachment.hasItemConformingToTypeIdentifier(identifier) {
            return attachment
        }
        return nil
    }

    private func loadUrl(fromUrlProvider urlProvider: NSItemProvider) {
        urlProvider.loadItem(forTypeIdentifier: Identifier.url, options: nil) { [weak self] (item, _) in
            if let url = item as? URL {
                self?.open(url: url)
            }
        }
    }

    private func loadText(fromTextProvider textProvider: NSItemProvider) {
        let isPad = UIDevice.current.userInterfaceIdiom == .pad
        textProvider.loadItem(forTypeIdentifier: Identifier.text, options: nil) { [weak self] (item, _) in
            guard let query = item as? String else { return }
            let searchURLBuilder = SearchURLBuilder(isPad: isPad) {
                StatisticsUserDefaults().atbWithVariant
            }
            self?.open(url: searchURLBuilder.makeSearchURL(query: query))
        }
    }

    private func open(url: URL) {
        openDeepLink(URL(string: AppDeepLinkSchemes.quickLink.appending(url.absoluteString))!)
    }

    private func openDeepLink(_ deepLink: URL) {
        let selector = sel_registerName(Constants.openURLSelector)
        var responder = self as UIResponder?
        while responder != nil {
            if #available(iOS 18.0, *) {
                if let application = responder as? UIApplication {
                    application.open(deepLink, options: [:], completionHandler: nil)
                    break
                }
            } else {
                if responder!.responds(to: selector) {
                    _ = responder?.perform(selector, with: deepLink, with: {})
                    break
                }
            }
            responder = responder!.next
        }
    }
}
