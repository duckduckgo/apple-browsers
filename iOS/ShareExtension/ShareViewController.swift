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

    private var hasStarted = false

    override func configurationItems() -> [Any]! {
        guard !hasStarted else { return [] }
        hasStarted = true
        guard Bundle.main.object(forInfoDictionaryKey: Self.sharesFilesToDuckAIKey) as? Bool == true else {
            openLinkOrSearch()
            return []
        }
        let providers = (extensionContext?.inputItems as? [NSExtensionItem] ?? []).flatMap { $0.attachments ?? [] }
        // Any image or PDF goes to Duck.ai, which says what it couldn't attach, such as a mix or too many: the
        // browser can't open a file, and activation can't limit a share made of several items as a whole.
        Self.fileTypes(of: providers) { [weak self] types in
            guard let self else { return }
            if !types.isEmpty {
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

    /// The type of each image or PDF shared, including one shared only as its file's URL. Calls back on the main queue.
    private static func fileTypes(of providers: [NSItemProvider], completion: @escaping ([UTType]) -> Void) {
        let group = DispatchGroup()
        let lock = NSLock()
        var types: [UTType] = []
        // File URLs report on their own queues while this loop still runs, so every append takes the lock.
        func record(_ type: UTType) {
            lock.lock()
            types.append(type)
            lock.unlock()
        }
        for provider in providers {
            if case .file(let identifier) = DuckAIShareItem.classify(typeIdentifiers: provider.registeredTypeIdentifiers),
               let type = UTType(identifier) {
                record(type)
            } else if provider.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) {
                group.enter()
                provider.loadItem(forTypeIdentifier: UTType.url.identifier, options: nil) { item, _ in
                    defer { group.leave() }
                    guard let url = item as? URL, let identifier = DuckAIShareItem.fileTypeIdentifier(of: url),
                          let type = UTType(identifier) else { return }
                    record(type)
                }
            }
        }
        group.notify(queue: .main) {
            lock.lock()
            defer { lock.unlock() }
            completion(types)
        }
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
                guard let contentID else {
                    self.cancel()
                    return
                }
                self.openDeepLink(DuckAIShareDeepLink.url(contentID: contentID, appBundleIdentifier: appBundleIdentifier)) { opened in
                    // Nothing will read a share the app never opened for.
                    if !opened {
                        store.remove(contentID: contentID)
                    }
                    self.cancel()
                }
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
            // A file's URL is a local path, not a page the browser can open or a query to search for.
            if let url = item as? URL, !url.isFileURL {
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

    /// `completion` gets whether the app opened, on the main queue. Before iOS 18 the route can't tell, so it reports true.
    private func openDeepLink(_ deepLink: URL, completion: ((Bool) -> Void)? = nil) {
        let selector = sel_registerName(Constants.openURLSelector)
        var responder = self as UIResponder?
        while let current = responder {
            if #available(iOS 18.0, *) {
                if let application = current as? UIApplication {
                    application.open(deepLink, options: [:]) { opened in
                        DispatchQueue.main.async { completion?(opened) }
                    }
                    return
                }
            } else if current.responds(to: selector) {
                _ = current.perform(selector, with: deepLink, with: {})
                completion?(true)
                return
            }
            responder = current.next
        }
        completion?(false)
    }
}
