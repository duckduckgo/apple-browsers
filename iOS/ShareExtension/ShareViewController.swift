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

import Common
import FoundationExtensions
import UIKit
import Social
import Core
import UniformTypeIdentifiers

class ShareViewController: SLComposeServiceViewController {

    struct Identifier {
        static let url = "public.url"
        static let text = "public.plain-text"
    }

    struct Constants {
        static let openURLSelector = "openURL:"
    }

    private var hasStartedHandoff = false

    override func configurationItems() -> [Any]! {
        guard !hasStartedHandoff else { return [] }
        hasStartedHandoff = true

        if let pdfProvider = getItemProvider(identifier: UTType.pdf.identifier) {
            loadPDF(from: pdfProvider)
        } else if let urlProvider = getItemProvider(identifier: Identifier.url) {
            loadUrl(fromUrlProvider: urlProvider)
        } else if let textProvider = getItemProvider(identifier: Identifier.text) {
            loadText(fromTextProvider: textProvider)
        } else {
            cancel()
        }
        return []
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

    private nonisolated func loadUrl(fromUrlProvider urlProvider: NSItemProvider) {
        urlProvider.loadItem(forTypeIdentifier: Identifier.url, options: nil) { [weak self] (item, _) in
            guard let url = item as? URL else {
                self?.finish(with: nil)
                return
            }
            if url.isFileURL {
                self?.stagePDF(at: url)
            } else {
                self?.finish(with: Self.quickLink(to: url))
            }
        }
    }

    private func loadPDF(from provider: NSItemProvider) {
        let suggestedName = provider.suggestedName
        provider.loadFileRepresentation(forTypeIdentifier: UTType.pdf.identifier) { [weak self] url, _ in
            if let url {
                self?.stagePDF(at: url, suggestedName: suggestedName, isPDFRepresentation: true)
            } else if provider.hasItemConformingToTypeIdentifier(Identifier.url) {
                self?.loadUrl(fromUrlProvider: provider)
            } else {
                self?.finish(with: nil, fileReadFailed: true)
            }
        }
    }

    private nonisolated func stagePDF(at url: URL, suggestedName: String? = nil, isPDFRepresentation: Bool = false) {
        do {
            let handoff = try SharedPDFHandoff.stage(from: url, suggestedName: suggestedName, isPDFRepresentation: isPDFRepresentation)
            finish(with: handoff?.launchURL ?? Self.quickLink(to: url))
        } catch {
            finish(with: nil, fileReadFailed: true)
        }
    }

    private func loadText(fromTextProvider textProvider: NSItemProvider) {
        textProvider.loadItem(forTypeIdentifier: Identifier.text, options: nil) { [weak self] (item, _) in
            guard let query = item as? String, let url = URL.makeSearchURL(query: query) else {
                self?.finish(with: nil)
                return
            }
            self?.finish(with: Self.quickLink(to: url))
        }
    }

    private nonisolated static func quickLink(to url: URL) -> URL? {
        URL(string: AppDeepLinkSchemes.quickLink.appending(url.absoluteString))
    }

    private nonisolated func finish(with launchURL: URL?, fileReadFailed: Bool = false) {
        Task { @MainActor [weak self] in
            guard let self else { return }
            if let launchURL {
                open(launchURL)
            } else if fileReadFailed {
                extensionContext?.cancelRequest(withError: CocoaError(.fileReadUnknown))
            } else {
                cancel()
            }
        }
    }

    private func open(_ deepLink: URL) {
        let selector = sel_registerName(Constants.openURLSelector)
        var responder = self as UIResponder?
        while let current = responder {
            if #available(iOS 18.0, *) {
                if let application = current as? UIApplication {
                    application.open(deepLink, options: [:]) { [weak self] _ in
                        self?.extensionContext?.completeRequest(returningItems: [])
                    }
                    return
                }
            } else {
                if current.responds(to: selector) {
                    _ = current.perform(selector, with: deepLink, with: {})
                    break
                }
            }
            responder = current.next
        }
        extensionContext?.completeRequest(returningItems: [])
    }
}
