//
//  AutofillCredentialsImportManager.swift
//
//  Copyright © 2024 DuckDuckGo. All rights reserved.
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

import Foundation
import PixelKit
import BrowserServicesKit
import Combine
import PrivacyConfig
import WebExtensions

public protocol AutofillCredentialsImportPresentationDelegate: AnyObject {
    func autofillDidRequestCredentialsImportFlow(onFinished: @escaping () -> Void, onCancelled: @escaping () -> Void)
    func autofillDidPermanentlyDismissCredentialsImportPrompt()
    func autofillDidOpenPasswordManagerPromo()
}

public protocol AutofillLoginImportStateProvider {
    var isEligibleDDGUser: Bool { get }
    var hasImportedLogins: Bool { get }
    /// Whether DuckDuckGo autofills passwords: the user wants it, and no extension manages autofill.
    var isAutofillEnabled: Bool { get }
    /// Whether a password manager extension has taken autofill over from DuckDuckGo.
    var isAutofillManagedByExtension: Bool { get }
    var isCredentialsImportPromoInBrowserPermanentlyDismissed: Bool { get }
    func hasNeverPromptWebsitesFor(_ domain: String) -> Bool
}

final public class AutofillCredentialsImportManager {
    private var loginImportStateProvider: AutofillLoginImportStateProvider & AutofillLoginImportStateStoring
    private let isBurnerWindow: Bool
    private let extensionsPromo: ExtensionsPromoDelegate?
    private let webExtensionManager: @MainActor () -> WebExtensionManaging?
    private var passwordManagerPromo: AutofillUserScript.PasswordManagerPromo?
    private var extensionsPromoCancellable: AnyCancellable?

    weak var presentationDelegate: AutofillCredentialsImportPresentationDelegate?

    init(loginImportStateProvider: AutofillLoginImportStateProvider & AutofillLoginImportStateStoring = AutofillLoginImportState(),
         isBurnerWindow: Bool,
         extensionsPromo: ExtensionsPromoDelegate?,
         webExtensionManager: @escaping @MainActor () -> WebExtensionManaging?) {
        self.loginImportStateProvider = loginImportStateProvider
        self.isBurnerWindow = isBurnerWindow
        self.extensionsPromo = extensionsPromo
        self.webExtensionManager = webExtensionManager

        extensionsPromoCancellable = extensionsPromo?.visibleOfferPublisher
            .sink { [weak self] offer in
                MainActor.assumeMainThread {
                    self?.passwordManagerPromo = self?.makePasswordManagerPromo(for: offer)
                }
            }
    }
}

extension AutofillCredentialsImportManager: AutofillPasswordImportDelegate {
    private struct CredentialsImportInputContext: Decodable {
        var inputType: String
        var credentialsImport: Bool
    }

    /// The dropdown draws the password manager promo row when its context carries one.
    private struct PasswordManagerPromoInputContext: Decodable {
        struct Promo: Decodable {}
        var passwordManagerPromo: Promo?
    }

    public func autofillUserScriptDidRequestPasswordImportFlow(_ completion: @escaping () -> Void) {
        PixelKit.fire(AutofillPixelKitEvent.importCredentialsFlowStarted)
        presentationDelegate?.autofillDidRequestCredentialsImportFlow(
            onFinished: {
                PixelKit.fire(AutofillPixelKitEvent.importCredentialsFlowEnded)
                completion()
            },
            onCancelled: {
                PixelKit.fire(AutofillPixelKitEvent.importCredentialsFlowCancelled)
                completion()
            }
        )
    }

    public func autofillUserScriptDidFinishImportWithImportedCredentialForCurrentDomain() {
        PixelKit.fire(AutofillPixelKitEvent.importCredentialsFlowHadCredentials)
    }

    public func autofillUserScriptDidRequestPermanentCredentialsImportPromptDismissal() {
        loginImportStateProvider.isCredentialsImportPromoInBrowserPermanentlyDismissed = true
        PixelKit.fire(AutofillPixelKitEvent.importCredentialsPromptNeverAgainClicked)
        presentationDelegate?.autofillDidPermanentlyDismissCredentialsImportPrompt()
    }

    public func autofillUserScriptShouldDisplayOverlay(_ serializedInputContext: String, for domain: String) -> Bool {
        let shouldDisplay = shouldDisplayOverlay(serializedInputContext)
        if shouldDisplay, serializedInputContext.data(using: .utf8).flatMap({
            try? JSONDecoder().decode(PasswordManagerPromoInputContext.self, from: $0)
        })?.passwordManagerPromo != nil {
            MainActor.assumeMainThread {
                extensionsPromo?.reportShown()
            }
        }
        return shouldDisplay
    }

    private func shouldDisplayOverlay(_ serializedInputContext: String) -> Bool {
        let decoded = serializedInputContext.data(using: .utf8).flatMap {
            try? JSONDecoder().decode(CredentialsImportInputContext.self, from: $0)
        }
        // While an extension manages autofill, DuckDuckGo's menu only opens on email fields, for Email
        // Protection's Duck Address. A page that loaded before the extension took over still asks for it.
        if loginImportStateProvider.isAutofillManagedByExtension {
            return decoded?.inputType.hasSuffix(".emailAddress") == true
        }
        if let decoded, decoded.credentialsImport {
            return !loginImportStateProvider.isCredentialsImportPromoInBrowserPermanentlyDismissed
        }
        return true
    }

    public func autofillUserScriptShouldShowPasswordImportDialog(domain: String, credentials: [SecureVaultModels.WebsiteCredentials], credentialsProvider: SecureVaultModels.CredentialsProvider, totalCredentialsCount: Int) -> Bool {
        guard credentialsProvider.name != .bitwarden else {
            return false
        }
        guard !isBurnerWindow else {
            return false
        }
        guard credentials.isEmpty else {
            return false
        }
        guard totalCredentialsCount < 50 else {
            return false
        }
        guard loginImportStateProvider.shouldShowPasswordImportDialog(for: domain) else {
            return false
        }
        return true
    }
}

extension AutofillCredentialsImportManager: AutofillPasswordManagerPromoDelegate {
    public func autofillUserScriptPasswordManagerPromo(_: AutofillUserScript) -> AutofillUserScript.PasswordManagerPromo? {
        isBurnerWindow ? nil : passwordManagerPromo
    }

    public func autofillUserScriptDidOpenPasswordManagerPromo(_: AutofillUserScript) {
        MainActor.assumeMainThread {
            extensionsPromo?.reportClicked()
        }
        presentationDelegate?.autofillDidOpenPasswordManagerPromo()
    }

    public func autofillUserScriptDidDismissPasswordManagerPromo(_: AutofillUserScript) {
        MainActor.assumeMainThread {
            extensionsPromo?.dismiss()
        }
    }
}

private extension AutofillCredentialsImportManager {
    @MainActor
    func makePasswordManagerPromo(for offer: PasswordManagerPromoOffer?) -> AutofillUserScript.PasswordManagerPromo? {
        switch offer {
        case .install(let listing, detectedIn: _):
            let iconUri = ExtensionIcon(entry: listing.entry)?.url.absoluteString
            return .init(kind: iconUri == nil ? .discover : .install, extensionName: listing.shortName, iconUri: iconUri)
        case .discover:
            // Names 1Password as the example, as the other extensions promos do.
            guard #available(macOS 15.4, *) else { return nil }
            return webExtensionManager()?.chromeWebStore?.listing(of: .onePassword).map { .init(kind: .discover, extensionName: $0.shortName) }
        case nil:
            return nil
        }
    }
}

private extension AutofillLoginImportStateProvider {
    func shouldShowPasswordImportDialog(for domain: String) -> Bool {
        guard isAutofillEnabled else {
            return false
        }
        guard !hasImportedLogins else {
            return false
        }
        guard isEligibleDDGUser else {
            return false
        }
        guard !hasNeverPromptWebsitesFor(domain) else {
            return false
        }
        guard !isCredentialsImportPromoInBrowserPermanentlyDismissed else {
            return false
        }
        return true
    }
}
