//
//  AutofillPreferencesModel.swift
//
//  Copyright © 2022 DuckDuckGo. All rights reserved.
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

import AppKit
import BWManagementShared
import BrowserServicesKit
import Combine
import ConcurrencyExtensions
import Foundation
import PixelKit
import WebExtensions

final class AutofillPreferencesModel: ObservableObject {

    @Published var askToSaveUsernamesAndPasswords: Bool {
        didSet {
            persistor.askToSaveUsernamesAndPasswords = askToSaveUsernamesAndPasswords
            NotificationCenter.default.post(name: .autofillUserSettingsDidChange, object: nil)
            PixelKit.fire(askToSaveUsernamesAndPasswords ? GeneralPixel.autofillLoginsSettingsEnabled : GeneralPixel.autofillLoginsSettingsDisabled)
        }
    }

    @Published var askToSaveAddresses: Bool {
        didSet {
            persistor.askToSaveAddresses = askToSaveAddresses
        }
    }

    @Published var askToSavePaymentMethods: Bool {
        didSet {
            persistor.askToSavePaymentMethods = askToSavePaymentMethods
            NotificationCenter.default.post(name: .autofillUserSettingsDidChange, object: nil)
        }
    }

    @Published private(set) var isAutoLockEnabled: Bool {
        didSet {
            persistor.isAutoLockEnabled = isAutoLockEnabled
        }
    }

    var previousAutoLockThreshold: AutofillAutoLockThreshold
    @Published private(set) var autoLockThreshold: AutofillAutoLockThreshold {
        didSet {
            persistor.autoLockThreshold = autoLockThreshold
        }
    }

    @Published var autolockLocksFormFilling: Bool {
        didSet {
            persistor.autolockLocksFormFilling = autolockLocksFormFilling
        }
    }

    @Published var showInMenuBar: Bool {
        didSet {
            persistor.showInMenuBar = showInMenuBar
            PixelKit.fire(showInMenuBar ? GeneralPixel.autofillPasswordsStatusBarSettingEnabled : GeneralPixel.autofillPasswordsStatusBarSettingDisabled)
        }
    }

    @MainActor
    @Published private(set) var passwordManager: PasswordManager {
        didSet {
            guard oldValue != passwordManager else { return }

            persistor.passwordManager = passwordManager

            // Original logic (preserved ad-verbatim)
            let enabled = passwordManager == .bitwarden
            Application.appDelegate.passwordManagerCoordinator.setEnabled(enabled)
            if enabled {
                presentBitwardenSetupFlow()
            }
            setShouldShowSyncPromo()
        }
    }

    @Published private(set) var isBitwardenSetupFlowPresented = false

    @Published private(set) var hasNeverPromptWebsites: Bool = false

    @Published private(set) var showSyncPromo: Bool = false

    /// The password manager extension offer to show at the top of the pane, if any.
    @Published private(set) var extensionsPromoOffer: PasswordManagerPromoOffer?

    /// Whether a password manager extension has taken autofill over from DuckDuckGo. Read-only here.
    @Published private(set) var isManagedByExtension: Bool = false

    func authorizeAutoLockSettingsChange(
        isEnabled isAutoLockEnabledNewValue: Bool? = nil,
        threshold autoLockThresholdNewValue: AutofillAutoLockThreshold? = nil
    ) {
        guard isAutoLockEnabledNewValue != nil || autoLockThresholdNewValue != nil else {
            return
        }

        previousAutoLockThreshold = self.autoLockThreshold
        let isAutoLockEnabled = isAutoLockEnabledNewValue ?? self.isAutoLockEnabled
        let autoLockThreshold = autoLockThresholdNewValue ?? self.autoLockThreshold

        userAuthenticator.authenticateUser(reason: .changeLoginsSettings) { [weak self] authenticationResult in
            guard let self = self else {
                return
            }

            if authenticationResult.authenticated {
                if isAutoLockEnabled != self.isAutoLockEnabled {
                    self.isAutoLockEnabled = isAutoLockEnabled
                }

                if autoLockThreshold != self.autoLockThreshold {
                    self.autoLockThreshold = autoLockThreshold
                } else {
                    self.autoLockThreshold = previousAutoLockThreshold
                }
            }
        }
    }

    /// Where web extensions are supported, only users who still have the native Bitwarden integration get a choice.
    @MainActor
    var isPasswordManagerChoiceVisible: Bool {
        !isSandboxed && (passwordManager == .bitwarden || !areWebExtensionsSupported)
    }

    @MainActor
    func passwordManagerSettingsChange(passwordManager requested: PasswordManager) {
        passwordManager = passwordManager.transitioned(to: requested, webExtensionsSupported: areWebExtensionsSupported)
    }

    func openImportPasswordsWindow() {
        NSApp.sendAction(#selector(AppDelegate.openImportPasswordsWindow(_:)), to: nil, from: nil)
    }

    func openExportLogins() {
        NSApp.sendAction(#selector(AppDelegate.openExportLogins(_:)), to: nil, from: nil)
    }

    @MainActor
    func showAutofillPopover(_ selectedCategory: SecureVaultSorting.Category = .allItems, source: PasswordManagementSource) {
        guard let parentWindowController = Application.appDelegate.windowControllersManager.lastKeyMainWindowController else { return }
        let navigationViewController = parentWindowController.mainViewController.navigationBarViewController
        navigationViewController.showPasswordManagerPopover(selectedCategory: selectedCategory, source: source)
    }

    func resetNeverPromptWebsites() {
        _ = neverPromptWebsitesManager.deleteAllNeverPromptWebsites()
        hasNeverPromptWebsites = !neverPromptWebsitesManager.neverPromptWebsites.isEmpty
    }

    @MainActor
    init(
        persistor: AutofillPreferencesPersistor = AutofillPreferences(),
        userAuthenticator: UserAuthenticating = DeviceAuthenticator.shared,
        bitwardenManager: BWManagement? = Application.appDelegate.bitwardenManager,
        neverPromptWebsitesManager: AutofillNeverPromptWebsitesManager = AutofillNeverPromptWebsitesManager.shared,
        syncPromoManager: SyncPromoManaging = Application.appDelegate.syncSetupAutofillPromoManager,
        extensionsPromo: ExtensionsPromoDelegate? = nil,
        windowControllersManager: WindowControllersManagerProtocol = Application.appDelegate.windowControllersManager,
        notificationCenter: NotificationCenter = .default,
        areWebExtensionsSupported: Bool = PasswordManager.areWebExtensionsSupported,
        isSandboxed: Bool = NSApp.isSandboxed
    ) {
        self.persistor = persistor
        self.areWebExtensionsSupported = areWebExtensionsSupported
        self.isSandboxed = isSandboxed
        self.userAuthenticator = userAuthenticator
        self.bitwardenManager = bitwardenManager
        self.neverPromptWebsitesManager = neverPromptWebsitesManager
        self.syncPromoManager = syncPromoManager
        self.extensionsPromo = extensionsPromo ?? Application.appDelegate.extensionsPasswordSettingsPromoDelegate
        self.windowControllersManager = windowControllersManager

        isAutoLockEnabled = persistor.isAutoLockEnabled
        autoLockThreshold = persistor.autoLockThreshold
        previousAutoLockThreshold = persistor.autoLockThreshold
        askToSaveUsernamesAndPasswords = persistor.askToSaveUsernamesAndPasswords
        askToSaveAddresses = persistor.askToSaveAddresses
        askToSavePaymentMethods = persistor.askToSavePaymentMethods
        autolockLocksFormFilling = persistor.autolockLocksFormFilling
        showInMenuBar = persistor.showInMenuBar
        passwordManager = persistor.passwordManager
        hasNeverPromptWebsites = !neverPromptWebsitesManager.neverPromptWebsites.isEmpty
        isManagedByExtension = persistor.isManagedByExtension
        syncPromoCancellable = syncPromoManager.isPromoActivePublisher
            .sink { [weak self] _ in
                MainActor.assumeMainThread {
                    self?.setShouldShowSyncPromo()
                }
            }

        self.extensionsPromo.visibleOfferPublisher
            .assign(to: &$extensionsPromoOffer)

        userSettingsCancellable = notificationCenter.publisher(for: .autofillUserSettingsDidChange)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                MainActor.assumeMainThread {
                    self?.refreshFromPersistor()
                }
            }

        PixelKit.fire(AutofillPixelKitEvent.autofillSettingsOpened)
    }

    private var persistor: AutofillPreferencesPersistor
    private var userAuthenticator: UserAuthenticating
    private let bitwardenManager: BWManagement?
    private let neverPromptWebsitesManager: AutofillNeverPromptWebsitesManager
    private let syncPromoManager: SyncPromoManaging
    private var syncPromoCancellable: AnyCancellable?
    private let extensionsPromo: ExtensionsPromoDelegate
    private let windowControllersManager: WindowControllersManagerProtocol
    private var userSettingsCancellable: AnyCancellable?
    let areWebExtensionsSupported: Bool
    private let isSandboxed: Bool
    lazy var syncPromoViewModel: SyncPromoViewModel = SyncPromoViewModel(touchpointType: .autofill,
                                                                         primaryButtonAction: { [weak self] in
        self?.syncPromoManager.goToSyncSettings(for: .autofillSettings)
    },
                                                                         dismissButtonAction: { [weak self] in
        self?.syncPromoManager.promoDismissed()
    })

    @MainActor
    func viewDidAppear() {
        // Before the trigger, so the promo queue sees the current offer.
        extensionsPromo.refreshOffer()
        NotificationCenter.default.post(name: .autofillSettingsOpened, object: nil)
    }

    // MARK: - Extensions Promo

    @MainActor
    func addPromotedExtension(_ listing: ChromeWebStoreListing) {
        windowControllersManager.show(url: listing.storeURL, source: .ui, newTab: true, selected: true)
    }

    @MainActor
    func dismissExtensionsPromo() {
        extensionsPromo.dismiss()
    }

    @MainActor
    func reportExtensionsPromoShown() {
        extensionsPromo.reportShown()
    }

    @MainActor
    func reportExtensionsPromoClicked() {
        extensionsPromo.reportClicked()
    }

    // MARK: - Password Manager

    @MainActor
    func presentBitwardenSetupFlow() {
        let connectBitwardenViewController = ConnectBitwardenViewController(nibName: nil, bundle: nil)
        let connectBitwardenWindowController = connectBitwardenViewController.wrappedInWindowController()

        connectBitwardenViewController.setupFlowCancellationHandler = { [weak self] in
            // Where the integration can't be turned back on, cancelling setup must not take it away.
            guard let self, !areWebExtensionsSupported else { return }
            passwordManager = .duckduckgo
        }

        guard let connectBitwardenWindow = connectBitwardenWindowController.window,
              let parentWindowController = Application.appDelegate.windowControllersManager.lastKeyMainWindowController
        else {
            assertionFailure("Privacy Preferences: Failed to present ConnectBitwardenViewController")
            return
        }

        isBitwardenSetupFlowPresented = true
        parentWindowController.window?.beginSheet(connectBitwardenWindow) { [weak self] _ in
            self?.isBitwardenSetupFlowPresented = false
        }
    }

    func openBitwarden() {
        bitwardenManager?.installationService.openBitwarden()
    }

    func openSettings() {
        NSWorkspace.shared.open(.fullDiskAccess)
    }

    @MainActor
    private func refreshFromPersistor() {
        let isManagedByExtension = persistor.isManagedByExtension
        if isManagedByExtension != self.isManagedByExtension {
            self.isManagedByExtension = isManagedByExtension
        }
        passwordManager = persistor.passwordManager
    }

    @MainActor
    private func setShouldShowSyncPromo() {
        showSyncPromo = syncPromoManager.isPromoActive && passwordManager == .duckduckgo
    }
}
