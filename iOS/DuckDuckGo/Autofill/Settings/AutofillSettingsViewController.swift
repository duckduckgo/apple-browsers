//
//  AutofillSettingsViewController.swift
//  DuckDuckGo
//
//  Copyright © 2025 DuckDuckGo. All rights reserved.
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

import AppExtensionTelemetry
import UIKit
import AppStatistics
import AppTelemetry
import BrowserServicesKit
import Common
import FoundationExtensions
import DDGSync
import SwiftUI
import Persistence
import Bookmarks
import PixelKit

enum AutofillSettingsSource: String {
    case settings
    case overflow = "overflow_menu"
    case menuBar = "menu_bar"
    case sync
    case appIconShortcut = "app_icon_shortcut"
    case homeScreenWidget = "home_screen_widget"
    case lockScreenWidget = "lock_screen_widget"
    case newTabPageShortcut = "new_tab_page_shortcut"
    case saveLoginDisablePrompt = "save_login_disable_prompt"
    case saveCreditCardDisablePrompt = "save_credit_card_disable_prompt"
    case viewSavedLoginPrompt = "view_saved_login_prompt"
    case newTabPageToolbar = "new_tab_page_toolbar"
    case viewSavedCreditCardPrompt = "view_saved_credit_card_prompt"
    case creditCardKeyboardShortcut = "credit_card_keyboard_shortcut"
    case customizedToolbarButton = "customized_toolbar_button"
    case customizedAddressBarButton = "customized_address_bar_button"
    case extensionEnablePrompt = "extension_enable_prompt"
}

enum AutofillSettingsDestination: String {
    case autofillSettings
    case autofillPasswordSettings
    case autofillCreditCardSettings
    case extensionManagement
}

@MainActor
protocol AutofillSettingsViewControllerDelegate: AnyObject {
    func autofillSettingsViewControllerDidFinish(_ controller: AutofillSettingsViewController)
}

final class AutofillSettingsViewController: UIViewController {
    
    weak var delegate: AutofillSettingsViewControllerDelegate?
    
    private var viewModel: AutofillSettingsViewModel
    private let appSettings: AppSettings
    private let syncService: DDGSyncing
    private let syncDataProviders: SyncDataProviders
    private let selectedAccount: SecureVaultModels.WebsiteAccount?
    private let selectedCard: SecureVaultModels.CreditCard?
    private let showPasswordManagement: Bool
    private let showCardManagement: Bool
    private let showSettingsScreen: AutofillSettingsDestination?
    private let source: AutofillSettingsSource
    private let bookmarksDatabase: CoreDataDatabase
    private let favoritesDisplayMode: FavoritesDisplayMode
    private let keyValueStore: ThrowingKeyValueStoring
    private let productSurfaceTelemetry: ProductSurfaceTelemetry

    init(appSettings: AppSettings,
         syncService: DDGSyncing,
         syncDataProviders: SyncDataProviders,
         selectedAccount: SecureVaultModels.WebsiteAccount?,
         selectedCard: SecureVaultModels.CreditCard?,
         showPasswordManagement: Bool,
         showCardManagement: Bool = false,
         showSettingsScreen: AutofillSettingsDestination?,
         source: AutofillSettingsSource,
         bookmarksDatabase: CoreDataDatabase,
         favoritesDisplayMode: FavoritesDisplayMode,
         keyValueStore: ThrowingKeyValueStoring,
         productSurfaceTelemetry: ProductSurfaceTelemetry
    ) {
        self.appSettings = appSettings
        self.syncService = syncService
        self.syncDataProviders = syncDataProviders
        self.selectedAccount = selectedAccount
        self.selectedCard = selectedCard
        self.showPasswordManagement = showPasswordManagement
        self.showCardManagement = showCardManagement
        self.showSettingsScreen = showSettingsScreen
        self.source = source
        self.bookmarksDatabase = bookmarksDatabase
        self.favoritesDisplayMode = favoritesDisplayMode
        self.keyValueStore = keyValueStore
        self.productSurfaceTelemetry = productSurfaceTelemetry
        self.viewModel = AutofillSettingsViewModel(appSettings: appSettings, source: source, syncService: syncService, syncDataProviders: syncDataProviders)
        
        super.init(nibName: nil, bundle: nil)
    }
    
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
    
    override func viewDidLoad() {
        super.viewDidLoad()
        
        setupView()
        
        title = UserText.settingsLogins
        
        if selectedAccount != nil || showPasswordManagement {
            segueToPasswords()
        } else if selectedCard != nil || showCardManagement {
            segueToCreditCards()
        } else if let screen = showSettingsScreen {
            if case .extensionManagement = screen {
                segueToExtensionManagement()
            }
        }

        PixelKit.fire(Pixel.Event.autofillSettingsOpened)
    }

    private func setupView() {
        viewModel.delegate = self
        
        let controller = UIHostingController(rootView: AutofillSettingsView(viewModel: viewModel))
        controller.view.backgroundColor = .clear
        installChildViewController(controller)
    }
    
    private func segueToPasswords() {
        let autofillLoginListViewController = AutofillLoginListViewController(
            appSettings: appSettings,
            currentTabUrl: nil,
            currentTabUid: nil,
            syncService: syncService,
            syncDataProviders: syncDataProviders,
            selectedAccount: selectedAccount,
            openSearch: false,
            source: source,
            bookmarksDatabase: bookmarksDatabase,
            favoritesDisplayMode: favoritesDisplayMode,
            keyValueStore: keyValueStore,
            productSurfaceTelemetry: productSurfaceTelemetry
        )
        navigationController?.pushViewController(autofillLoginListViewController, animated: true)
    }
    
    private func segueToCreditCards() {
        let autofillCreditCardsViewController = AutofillCreditCardListViewController(
            secureVault: viewModel.secureVault,
            syncService: syncService,
            syncDataProviders: syncDataProviders,
            selectedCard: selectedCard,
            source: source)
        navigationController?.pushViewController(autofillCreditCardsViewController, animated: true)
    }

    private func makeDataImportViewController(importScreen: DataImportViewModel.ImportScreen) -> DataImportViewController {
        let dataImportManager = DataImportManager(vault: viewModel.secureVault,
                                                  reporter: SecureVaultReporter(),
                                                  bookmarksDatabase: bookmarksDatabase,
                                                  favoritesDisplayMode: favoritesDisplayMode,
                                                  tld: AppDependencyProvider.shared.storageCache.tld)
        let dataImportViewController = DataImportViewController(importManager: dataImportManager,
                                                                importScreen: importScreen,
                                                                syncService: syncService,
                                                                keyValueStore: keyValueStore)
        dataImportViewController.delegate = self
        return dataImportViewController
    }

    private func segueToFileImport() {
        let entryPoint: DataImportViewModel.ImportScreen = .settings
        let destinationViewController: UIViewController
        switch DataImportEntryPointHandler().destination(for: entryPoint) {
        case .legacy(let importScreen):
            destinationViewController = makeDataImportViewController(importScreen: importScreen)
            PixelKit.fire(Pixel.Event.autofillImportPasswordsImportButtonTapped, options: .parameters([PixelParameters.source: "settings"]))
        case .hub:
            destinationViewController = DataImportHubViewController(syncService: syncService,
                                                                    keyValueStore: keyValueStore,
                                                                    bookmarksDatabase: bookmarksDatabase,
                                                                    favoritesDisplayMode: favoritesDisplayMode,
                                                                    entryPoint: entryPoint,
                                                                    onFinished: { [weak self] in
                                                                        self?.handleDataImportCompletion()
                                                                    })
            PixelKit.fire(Pixel.Event.importHubEntryTapped, options: .parameters(entryPoint.importHubEntryPointParameters))
        }
        navigationController?.pushViewController(destinationViewController, animated: true)
    }
    
    private func segueToImportViaSync() {
        let importController = ImportPasswordsViaSyncViewController(syncService: syncService)
        importController.delegate = self
        navigationController?.pushViewController(importController, animated: true)
        PixelKit.fire(Pixel.Event.autofillLoginsImportNoPasswords, options: .parameters([PixelParameters.source: "settings"]))
    }
    
    private func segueToSync(source: String? = nil) {
        if let settingsVC = self.navigationController?.children.first as? SettingsHostingController {
            navigationController?.popToRootViewController(animated: true)
            if let source = source {
                settingsVC.viewModel.shouldPresentSyncViewWithSource(source)
            } else {
                settingsVC.viewModel.presentLegacyView(.sync(nil))
            }
        } else if let mainVC = self.presentingViewController as? MainViewController {
            dismiss(animated: true) {
                mainVC.segueToSettingsSync(with: source)
            }
        }
    }

    private func handleDataImportCompletion() {
        AppDependencyProvider.shared.autofillLoginSession.startSession()
        segueToPasswords()
    }

    private func segueToExtensionManagement() {
        if #available(iOS 18, *) {
            let extensionSource: AutofillExtensionSettingsViewController.Source = source == .extensionEnablePrompt ? .inlinePromotion : .autofillSettings
            let autofillExtensionSettingsViewController = AutofillExtensionSettingsViewController(source: extensionSource)
            navigationController?.pushViewController(autofillExtensionSettingsViewController, animated: true)
        }
    }
}

// MARK: AutofillSettingsViewModelDelegate

extension AutofillSettingsViewController: AutofillSettingsViewModelDelegate {
    
    func navigateToFileImport(viewModel: AutofillSettingsViewModel) {
        segueToFileImport()
    }
    
    func navigateToImportViaSync(viewModel: AutofillSettingsViewModel) {
        segueToImportViaSync()
    }
    
    func navigateToPasswords(viewModel: AutofillSettingsViewModel) {
        segueToPasswords()
    }
    
    func navigateToCreditCards(viewModel: AutofillSettingsViewModel) {
        segueToCreditCards()
    }

    func navigateToExtensionManagement(viewModel: AutofillSettingsViewModel) {
        segueToExtensionManagement()
    }

}

// MARK: DataImportViewControllerDelegate

extension AutofillSettingsViewController: DataImportViewControllerDelegate {
    
    func dataImportViewControllerDidFinish(_ controller: DataImportViewController) {
        handleDataImportCompletion()
    }
    
}

// MARK: ImportPasswordsViaSyncViewController

extension AutofillSettingsViewController: ImportPasswordsViaSyncViewControllerDelegate {
    
    func importPasswordsViaSyncViewControllerDidRequestOpenSync(_ viewController: ImportPasswordsViaSyncViewController) {
        segueToSync(source: SyncSettingsViewController.SourceConstants.passwordsImportPromotionAutofillSettings)
    }
    
}
