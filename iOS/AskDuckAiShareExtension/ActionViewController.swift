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

import AIChatShare
import AppEnvironment
import UIKit
import UniformTypeIdentifiers
import os.log

/// "Ask Duck.ai" in the share sheet: stores the shared content and opens it in a new Duck.ai chat.
final class ActionViewController: UIViewController {

    private enum Constants {
        static let openURLSelector = "openURL:"
    }

    private var hasStarted = false

    private static var appBundleIdentifier: String {
        let identifier = Bundle.main.bundleIdentifier ?? ""
        return identifier.components(separatedBy: ".").dropLast().joined(separator: ".")
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        guard !hasStarted else { return }
        hasStarted = true

        let providers = (extensionContext?.inputItems as? [NSExtensionItem] ?? []).flatMap { $0.attachments ?? [] }
        guard let store = AIChatSharedContentStore.appGroup(Global.appConfigurationGroupName) else {
            Logger.lifecycle.error("Ask Duck.ai: app group container unavailable")
            done()
            return
        }
        AIChatSharedContentCollector(store: store).collect(from: providers) { [weak self] contentID in
            guard let self else { return }
            guard let contentID else {
                self.done()
                return
            }
            self.openApp(AIChatShareDeepLink.url(contentID: contentID, appBundleIdentifier: Self.appBundleIdentifier)) { opened in
                if !opened {
                    store.remove(contentID: contentID)
                }
                self.done()
            }
        }
    }

    /// Extensions can't call `UIApplication.shared`, so this goes through the responder chain, as the Share extension does.
    private func openApp(_ url: URL, completion: @escaping (Bool) -> Void) {
        let selector = sel_registerName(Constants.openURLSelector)
        var responder = self as UIResponder?
        while let current = responder {
            if #available(iOS 18.0, *) {
                if let application = current as? UIApplication {
                    application.open(url, options: [:]) { opened in
                        DispatchQueue.main.async { completion(opened) }
                    }
                    return
                }
            } else if current.responds(to: selector) {
                _ = current.perform(selector, with: url, with: {})
                completion(true)
                return
            }
            responder = current.next
        }
        completion(false)
    }

    private func done() {
        extensionContext?.completeRequest(returningItems: [], completionHandler: nil)
    }
}
