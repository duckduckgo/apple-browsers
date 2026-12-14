//
//  AutofillDebugViewController.swift
//  DuckDuckGo
//
//  Copyright © 2023 DuckDuckGo. All rights reserved.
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

import UIKit
import SwiftUI
import BrowserServicesKit
import Core
import Common
import FoundationExtensions
import PrivacyDashboard
import os.log
import Persistence

class AutofillDebugViewController: UITableViewController {

    private enum Row: String {
        case toggleAutofillDebugScript = "Autofill Debug Script"
        case deleteAllCredentials = "Delete All Credentials"
        case deleteAllCreditCards = "Delete All Credit Cards"
        case addAutofillCredentials = "Add Test Credentials"
        case addAutofillCreditCards = "Add Test Credit Cards"
        case resetAutofillSettings = "Reset Autofill Settings"
        case resetAutofillBrokenReports = "Reset Autofill Broken Reports"
        case resetAutofillSurveys = "Reset Autofill Surveys"
        case resetAutofillImportPromos = "Reset Autofill Import Promos"
        case resetAutofillExtensionPromos = "Reset Autofill Extension Promos"
        case viewAllCredentials = "View All Credentials"
        case resetEmailProtectionInContextSignUp = "Reset Email Protection InContext Signup Prompt"
        case clearEmailProtectionSignInState = "Clear Email Protection Sign-in State"
        case resetDaysSinceInstalledTo0 = "Reset Days Since Installed to 0"
        case resetDaysSinceInstalledTo7 = "Reset Days Since Installed to 7"
        case viewSaveLoginPrompts = "Save Login Prompts Preview"
    }

    private static let sections: [(header: String, rows: [Row])] = [
        (header: "Autofill", rows: [
            .toggleAutofillDebugScript,
            .deleteAllCredentials,
            .deleteAllCreditCards,
            .addAutofillCredentials,
            .addAutofillCreditCards,
            .resetAutofillSettings,
            .resetAutofillBrokenReports,
            .resetAutofillSurveys,
            .resetAutofillImportPromos,
            .resetAutofillExtensionPromos,
            .viewAllCredentials
        ]),
        (header: "Email Protection", rows: [
            .resetEmailProtectionInContextSignUp,
            .clearEmailProtectionSignInState,
            .resetDaysSinceInstalledTo0,
            .resetDaysSinceInstalledTo7
        ]),
        (header: "UI Preview", rows: [
            .viewSaveLoginPrompts
        ])
    ]

    private static let cellIdentifier = "AutofillDebugCell"
    private let defaults = AppUserDefaults()
    private let keyValueStore: ThrowingKeyValueStoring

    init(keyValueStore: ThrowingKeyValueStoring) {
        self.keyValueStore = keyValueStore
        super.init(style: .insetGrouped)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        tableView.alwaysBounceVertical = true
        tableView.rowHeight = UITableView.automaticDimension
        tableView.estimatedRowHeight = UITableView.automaticDimension
        tableView.register(UITableViewCell.self, forCellReuseIdentifier: Self.cellIdentifier)
    }

    override func numberOfSections(in tableView: UITableView) -> Int {
        Self.sections.count
    }

    override func tableView(_ tableView: UITableView, titleForHeaderInSection section: Int) -> String? {
        Self.sections[section].header
    }

    override func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        Self.sections[section].rows.count
    }

    override func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        let row = Self.sections[indexPath.section].rows[indexPath.row]
        let cell = tableView.dequeueReusableCell(withIdentifier: Self.cellIdentifier, for: indexPath)
        var content = cell.defaultContentConfiguration()
        content.text = row.rawValue
        cell.contentConfiguration = content
        cell.accessibilityIdentifier = nil
        cell.accessoryType = .none

        switch row {
        case .toggleAutofillDebugScript:
            cell.accessoryType = defaults.autofillDebugScriptEnabled ? .checkmark : .none
        case .viewSaveLoginPrompts:
            cell.accessoryType = .disclosureIndicator
        case .clearEmailProtectionSignInState:
            cell.accessibilityIdentifier = "Debug.Autofill.ClearEmailProtectionSignInState"
        case .deleteAllCredentials:
            cell.accessibilityIdentifier = "Debug.Autofill.DeleteAllCredentials"
        default:
            break
        }

        return cell
    }

    @UserDefaultsWrapper(key: .autofillSaveModalRejectionCount, defaultValue: 0)
    private var autofillSaveModalRejectionCount: Int

    @UserDefaultsWrapper(key: .autofillSaveModalDisablePromptShown, defaultValue: false)
    private var autofillSaveModalDisablePromptShown: Bool

    @UserDefaultsWrapper(key: .autofillFirstTimeUser, defaultValue: true)
    private var autofillFirstTimeUser: Bool
    
    @UserDefaultsWrapper(key: .autofillCreditCardsSaveModalRejectionCount, defaultValue: 0)
    private var autofillCreditCardsSaveModalRejectionCount: Int
    
    @UserDefaultsWrapper(key: .autofillCreditCardsSaveModalDisablePromptShown, defaultValue: false)
    private var autofillCreditCardsSaveModalDisablePromptShown: Bool

    @UserDefaultsWrapper(key: .autofillCreditCardsFirstTimeUser, defaultValue: true)
    private var autofillCreditCardsFirstTimeUser: Bool

    override func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        tableView.deselectRow(at: indexPath, animated: true)

        switch Self.sections[indexPath.section].rows[indexPath.row] {
        case .toggleAutofillDebugScript:
            defaults.autofillDebugScriptEnabled.toggle()
            tableView.cellForRow(at: indexPath)?.accessoryType = defaults.autofillDebugScriptEnabled ? .checkmark : .none
            NotificationCenter.default.post(Notification(name: AppUserDefaults.Notifications.autofillDebugScriptToggled))
        case .deleteAllCredentials:
            do {
                let secureVault = try AutofillSecureVaultFactory.makeVault(reporter: SecureVaultReporter())
                try secureVault.deleteAllWebsiteCredentials()
                AppDependencyProvider.shared.autofillLoginSession.endSession()
                ActionMessageView.present(message: "All credentials deleted")
            } catch {
                Logger.autofill.error("Failed to delete all credentials")
                ActionMessageView.present(message: "Failed to delete all credentials")
            }
        case .deleteAllCreditCards:
            let secureVault = try? AutofillSecureVaultFactory.makeVault(reporter: SecureVaultReporter())
            // delete all credit card related data
            let creditCards = try? secureVault?.creditCards()
            for card in creditCards ?? [] {
                guard let id = card.id else { continue }
                try? secureVault?.deleteCreditCardFor(cardId: id)
            }
            ActionMessageView.present(message: "All credit cards deleted")
        case .addAutofillCredentials:
            promptForNumberOfLoginsToAdd()
        case .addAutofillCreditCards:
            let amexCC = SecureVaultModels.CreditCard(cardNumber: "378282246310005", cardholderName: "Dax Smith", cardSecurityCode: "123", expirationMonth: 12, expirationYear: 2025)
            let visaCC = SecureVaultModels.CreditCard(cardNumber: "4222222222222", cardholderName: "Daxie Duck", cardSecurityCode: "123", expirationMonth: 1, expirationYear: 2026)
            let mastercardCC = SecureVaultModels.CreditCard(cardNumber: "5555555555554444", cardholderName: "Dax Duckling", cardSecurityCode: "123", expirationMonth: nil, expirationYear: nil)

            for creditCard in [amexCC, visaCC, mastercardCC] {
                do {
                    let secureVault = try? AutofillSecureVaultFactory.makeVault(reporter: SecureVaultReporter())
                    _ = try secureVault?.storeCreditCard(creditCard)
                } catch let error {
                    Logger.general.error("Error inserting credit card: \(error.localizedDescription, privacy: .public)")
                }
            }
            ActionMessageView.present(message: "Credit Cards added")
        case .resetAutofillSettings:
            let autofillPixelReporter = AutofillPixelReporter(
                usageStore: AutofillUsageStore(),
                autofillEnabled: AppUserDefaults().autofillCredentialsEnabled,
                eventMapping: EventMapping<AutofillPixelEvent> { _, _, _, _ in })
            autofillPixelReporter.resetStoreDefaults()

            autofillSaveModalRejectionCount = 0
            autofillSaveModalDisablePromptShown = false
            autofillFirstTimeUser = true
            _ = AppDependencyProvider.shared.autofillNeverPromptWebsitesManager.deleteAllNeverPromptWebsites()

            autofillCreditCardsSaveModalRejectionCount = 0
            autofillCreditCardsSaveModalDisablePromptShown = false
            autofillCreditCardsFirstTimeUser = true
            ActionMessageView.present(message: "Autofill Settings reset")
        case .resetEmailProtectionInContextSignUp:
            EmailManager().resetEmailProtectionInContextPrompt()
            ActionMessageView.present(message: "Email Protection InContext Sign Up reset")
        case .clearEmailProtectionSignInState:
            do {
                try EmailManager().signOut()
                ActionMessageView.present(message: "Email Protection sign-in state cleared")
            } catch {
                ActionMessageView.present(message: "Failed to clear Email Protection sign-in state")
            }
        case .resetDaysSinceInstalledTo0:
            StatisticsUserDefaults().installDate = Date()
        case .resetDaysSinceInstalledTo7:
            StatisticsUserDefaults().installDate = Calendar.current.date(byAdding: .day, value: -7, to: Date()) ?? Date()
        case .resetAutofillBrokenReports:
            let reporter = BrokenSiteReporter(pixelHandler: { _ in }, keyValueStoring: UserDefaults.standard, storageConfiguration: .autofillConfig)
            let expiryDate = Calendar.current.date(byAdding: .day, value: 60, to: Date())!
            _ = reporter.persistencyManager.removeExpiredItems(currentDate: expiryDate)
            ActionMessageView.present(message: "Autofill Broken Reports reset")
        case .resetAutofillSurveys:
            let autofillSurveyManager = AutofillSurveyManager()
            autofillSurveyManager.resetSurveys()
            ActionMessageView.present(message: "Autofill Surveys reset")
        case .resetAutofillImportPromos:
            let importState = AutofillLoginImportState(keyValueStore: keyValueStore)
            importState.hasImportedLogins = false
            importState.isCredentialsImportPromoInBrowserPermanentlyDismissed = false
            importState.isCredentialsImportPromoInPasswordsScreenPermanentlyDismissed = false
            importState.credentialsImportPromptPresentationCount = 0
            try? keyValueStore.set(nil, forKey: SettingsViewModel.Constants.didDismissImportPasswordsKey)
            ActionMessageView.present(message: "Import Prompts reset")
        case .resetAutofillExtensionPromos:
            let extensionPromotionManager = AutofillExtensionPromotionManager(keyValueStore: keyValueStore)
            ExtensionPromotionPlacement.allCases.forEach { placement in
                extensionPromotionManager.resetPromotionDismissal(for: placement)
            }
            ActionMessageView.present(message: "Extension Promos reset")
        case .viewSaveLoginPrompts:
            let saveLoginDebugView = SaveLoginDebugView()
            let hostingController = UIHostingController(rootView: saveLoginDebugView)
            hostingController.title = "Save Login Prompts"
            navigationController?.pushViewController(hostingController, animated: true)
        case .viewAllCredentials:
            show(AutofillCredentialsDebugViewController(), sender: self)
        }
    }

    private func promptForNumberOfLoginsToAdd() {
        let alertController = UIAlertController(title: "Enter number of Logins to add for autofill.me", message: nil, preferredStyle: .alert)

        alertController.addTextField { textField in
            textField.placeholder = "Number"
            textField.keyboardType = .numberPad
        }

        let submitAction = UIAlertAction(title: "Add", style: .default) { [unowned alertController] _ in
            let textField = alertController.textFields![0]
            if let numberString = textField.text, let number = Int(numberString) {
                self.addLogins(number)
            }
        }
        alertController.addAction(submitAction)
        alertController.addAction(UIAlertAction(title: "Cancel", style: .cancel))
        present(alertController, animated: true)
    }

    private func addLogins(_ count: Int) {
        let secureVault = try? AutofillSecureVaultFactory.makeVault(reporter: SecureVaultReporter())

        for i in 1...count {
            let account = SecureVaultModels.WebsiteAccount(title: "", username: "Dax \(i)", domain: "autofill.me", notes: "")
            let credentials = SecureVaultModels.WebsiteCredentials(account: account, password: "password".data(using: .utf8))
            do {
                _ = try secureVault?.storeWebsiteCredentials(credentials)
            } catch let error {
                Logger.general.error("Error inserting credential \(error.localizedDescription, privacy: .public)")
            }
        }

        ActionMessageView.present(message: "Autofill Data added")
    }

}
