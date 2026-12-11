//
//  AutofillLoginListViewModel.swift
//  DuckDuckGo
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

import Foundation
import BrowserServicesKit
import Common
import FoundationExtensions
import UIKit
import Combine
import AppTelemetry
import BrowserPrivacy
import EmbeddedPrivacyConfiguration
import DDGSync
import PrivacyDashboard
import Persistence
import PrivacyConfig
import os.log
import FeatureFlags_iOS
import PixelKit

class AutofillLoginListViewModel: ObservableObject {
    
    enum ViewState {
        case authLocked
        case noAuthAvailable
        case empty
        case showItems
        case searching
        case searchingNoResults
    }

    struct UserInfoKeys {
        static let tabUid = "com.duckduckgo.autofill.tab-uid"
    }

    let authenticator = AutofillLoginListAuthenticator(reason: UserText.autofillLoginListAuthenticationReason,
                                                       cancelTitle: UserText.autofillLoginListAuthenticationCancelButton)
    var isSearching: Bool = false
    var isEditing: Bool = false {
        didSet {
            sections = makeSections(with: accounts)
        }
    }
    var authenticationNotRequired = false
    var isCancelingSearch = false
    var isAuthenticating = false

    @Published private var accounts = [SecureVaultModels.WebsiteAccount]()
    private var _accountsToSuggest = [SecureVaultModels.WebsiteAccount]()
    private var accountsToSuggest: [SecureVaultModels.WebsiteAccount] {
        get { _accountsToSuggest }
        set { _accountsToSuggest = sortedAccountsForSuggestions(newValue) }
    }
    private var cancellables: Set<AnyCancellable> = []
    private var appSettings: AppSettings
    private let tld: TLD
    private var currentTabUrl: URL?
    private var currentTabUid: String?
    private let secureVault: (any AutofillSecureVault)?
    private let privacyConfig: PrivacyConfiguration
    private var cachedDeletedCredentials: SecureVaultModels.WebsiteCredentials?
    private let autofillDomainNameUrlMatcher = AutofillDomainNameUrlMatcher()
    private let autofillDomainNameUrlSort = AutofillDomainNameUrlSort()
    private let syncService: DDGSyncing
    private let keyValueStore: ThrowingKeyValueStoring
    private let locale: Locale
    private var showBreakageReporter: Bool = false
    private let extensionPromotionManager: AutofillExtensionPromotionManaging
    private let featureFlagger: FeatureFlagger
    private var authenticationAvailable: Bool?

    private lazy var reporterDateFormatter = {
        let dateFormatter = DateFormatter()
        dateFormatter.dateFormat = "yyyy-MM-dd"
        return dateFormatter
    }()

    private lazy var breakageReportIntervalDays = {
        let settings = privacyConfig.settings(for: .autofillBreakageReporter)
        return settings["monitorIntervalDays"] as? Int ?? 42
    }()

    private lazy var credentialIdentityStoreManager: AutofillCredentialIdentityStoreManaging = AutofillCredentialIdentityStoreManager(vault: secureVault,
                                                                                                                                      reporter: SecureVaultReporter(),
                                                                                                                                      tld: tld)

    private let syncPromoManager: SyncPromoManaging

    private lazy var autofillCredentialsImportManager: AutofillCredentialsImportPresentationManager = AutofillCredentialsImportPresentationManager(loginImportStateProvider: AutofillLoginImportState(keyValueStore: keyValueStore))

    private lazy var autofillSurveyManager: AutofillSurveyManaging = AutofillSurveyManager()

    internal lazy var breakageReporter = createBreakageReporter()

    @Published private(set) var viewState: AutofillLoginListViewModel.ViewState = .authLocked
    @Published private(set) var sections = [AutofillLoginListSectionType]() {
        didSet {
            updateViewState()
        }
    }

    var hasAccountsSaved: Bool {
        return !accounts.isEmpty
    }

    var accountsCount: Int {
        accounts.count
    }

    var accountsCountPublisher: AnyPublisher<Int, Never> {
        $accounts
            .map { $0.count }
            .eraseToAnyPublisher()
    }

    init(appSettings: AppSettings,
         tld: TLD,
         secureVault: (any AutofillSecureVault)?,
         currentTabUrl: URL? = nil,
         currentTabUid: String? = nil,
         privacyConfig: PrivacyConfiguration = ContentBlocking.shared.privacyConfigurationManager.privacyConfig,
         syncService: DDGSyncing,
         keyValueStore: ThrowingKeyValueStoring,
         locale: Locale = Locale.current,
         extensionPromotionManager: AutofillExtensionPromotionManaging? = nil,
         featureFlagger: FeatureFlagger = AppDependencyProvider.shared.featureFlagger,
         syncPromoManager: SyncPromoManaging? = nil) {
        self.appSettings = appSettings
        self.tld = tld
        self.secureVault = secureVault
        self.currentTabUrl = currentTabUrl
        self.currentTabUid = currentTabUid
        self.privacyConfig = privacyConfig
        self.syncService = syncService
        self.keyValueStore = keyValueStore
        self.locale = locale
        self.extensionPromotionManager = extensionPromotionManager ?? AutofillExtensionPromotionManager(keyValueStore: keyValueStore)
        self.featureFlagger = featureFlagger
        self.syncPromoManager = syncPromoManager ?? SyncPromoManager(syncService: syncService)

        if let count = getAccountsCount() {
            authenticationNotRequired = count == 0 || AppDependencyProvider.shared.autofillLoginSession.isSessionValid
        }
        updateData()
        setupCancellables()

        if showBreakageReporter {
            PixelKit.fire(Pixel.Event.autofillLoginsReportAvailable)
        }
    }
    
 // MARK: Public Methods

    func delete(at indexPath: IndexPath) -> Bool {
        let section = sections[indexPath.section]
        switch section {
        case .credentials(_, let items), .suggestions(_, let items):
            let item = items[indexPath.row]
            let success = delete(item.account)
            updateData()
            return success
        }
    }
    
    func deleteAllCredentials() -> Bool {
        return deleteAll()
    }

    func undoLastDelete() {
        guard let cachedDeletedCredentials = cachedDeletedCredentials else {
            return
        }
        undelete(cachedDeletedCredentials)
    }
    
    func clearUndoCache() {
        cachedDeletedCredentials = nil
    }

    func clearAllAccounts() {
        accounts = []
        accountsToSuggest = []
        sections = makeSections(with: accounts)
    }

    func undoClearAllAccounts() {
        updateData()
    }

    func lockUI() {
        authenticationNotRequired = !hasAccountsSaved
        authenticator.logOut()
    }
    
    func authenticate(completion: @escaping (AutofillLoginListAuthenticator.AuthError?) -> Void) {
        guard !isAuthenticating else {
            return
        }

        isAuthenticating = true

        let authenticationAvailable = authenticator.canAuthenticate()
        self.authenticationAvailable = authenticationAvailable

        if !authenticationAvailable {
            viewState = .noAuthAvailable
            completion(nil)
            return
        }

        updateViewState()

        if viewState != .authLocked {
            completion(nil)
            return
        }
        
        authenticator.authenticate(completion: completion)
    }

    func authenticateInvalidateContext() {
        isAuthenticating = false
        authenticator.invalidateContext()
    }

    func rowsInSection(_ section: Int) -> Int {
        switch self.sections[section] {
        case .suggestions(_, let items):
            if isEditing || !showBreakageReporter {
                return items.count
            } else {
                return items.count + 1
            }
        case .credentials(_, let items):
            return items.count
        }
    }
    
    func updateData() {
        self.accounts = fetchAccounts()

        if !isSearching {
            self.accountsToSuggest = fetchSuggestedAccounts()
        }

        self.sections = makeSections(with: accounts)
        self.showBreakageReporter = shouldShowBreakageReporter()
    }
    
    func filterData(with query: String? = nil) {
        var filteredAccounts = self.accounts
        accountsToSuggest = []
        
        if let query = query?.lowercased(), query.count > 0 {
            filteredAccounts = filteredAccounts.filter { account in
                account.name(tld: tld, autofillDomainNameUrlMatcher: autofillDomainNameUrlMatcher).lowercased().contains(query) ||
                (account.domain ?? "").lowercased().contains(query) ||
                (account.username ?? "").lowercased().contains(query)
            }
            
            // Prioritize domain matches into their own section if feature flag is enabled
            if featureFlagger.isFeatureOn(.autofillPasswordSearchPrioritizeDomain) {
                accountsToSuggest = filteredAccounts.filter { account in
                    domainMatchesQuery(account.domain, query: query)
                }
            }
        } else if !isSearching {
            // When search is cleared and not searching, restore suggestions based on `currentTabUrl`
            accountsToSuggest = fetchSuggestedAccounts()
        }
        self.sections = makeSections(with: filteredAccounts)
        self.showBreakageReporter = shouldShowBreakageReporter()
    }

    /// - returns: True if the query is present within the domain, false otherwise.
    private func domainMatchesQuery(_ domain: String?, query: String) -> Bool {
        guard let domain = domain, !domain.isEmpty, !query.isEmpty else { return false }
        return domain.lowercased().contains(query.lowercased())
    }

    func resetNeverPromptWebsites() {
        _ = AppDependencyProvider.shared.autofillNeverPromptWebsitesManager.deleteAllNeverPromptWebsites()
    }

    func createBreakageReporter() -> BrokenSiteReporter {
        BrokenSiteReporter(pixelHandler: { [weak self] _ in
            if let currentTabUid = self?.currentTabUid {
                NotificationCenter.default.post(name: .autofillFailureReport, object: self, userInfo: [UserInfoKeys.tabUid: currentTabUid])
            }
            self?.updateData()
            self?.showBreakageReporter = false
        }, keyValueStoring: UserDefaults.standard, storageConfiguration: .autofillConfig)
    }

    func createBreakageReporterAlert() -> UIAlertController? {
        guard let currentTabUrl = currentTabUrl else {
            return nil
        }

        let urlName = tld.eTLDplus1(forStringURL: currentTabUrl.absoluteString) ??
        autofillDomainNameUrlMatcher.normalizeUrlForWeb(currentTabUrl.absoluteString)

        let alert = UIAlertController(title: UserText.autofillSettingsReportNotWorkingConfirmationPromptTitle(for: urlName),
                                      message: UserText.autofillSettingsReportNotWorkingConfirmationPromptMessage,
                                      preferredStyle: .alert)

        let sendReportAction = UIAlertAction(title: UserText.autofillSettingsReportNotWorkingConfirmationPromptButton,
                                             style: .default) {[weak self] _ in
            self?.saveReport(for: currentTabUrl)
            PixelKit.fire(Pixel.Event.autofillLoginsReportConfirmationPromptConfirmed)
        }

        alert.addAction(sendReportAction)
        alert.addAction(UIAlertAction(title: UserText.actionCancel, style: .cancel, handler: { _ in
            PixelKit.fire(Pixel.Event.autofillLoginsReportConfirmationPromptDismissed)
        }))
        alert.preferredAction = sendReportAction

        return alert
    }

    func shouldShowSyncPromo() -> Bool {
        return viewState == .showItems
               && !isEditing
               && syncPromoManager.shouldPresentPromoFor(.passwords, count: accountsCount)
    }

    func syncPromoDesign() -> SyncPromoManager.Design {
        syncPromoManager.designFor(.passwords)
    }

    func dismissSyncPromo() {
        syncPromoManager.dismissPromoFor(.passwords, reason: .userTapped)
    }

    func recordSyncPromoConfirmed() {
        syncPromoManager.recordPromoConfirmedFor(.passwords)
    }

    func shouldShowSyncAnotherDevicePromo() -> Bool {
        return viewState == .showItems
               && !isEditing
               && syncPromoManager.shouldPresentPromoFor(.passwordsAnotherDevice, count: accountsCount)
    }

    func dismissSyncAnotherDevicePromo() {
        syncPromoManager.dismissPromoFor(.passwordsAnotherDevice, reason: .userTapped)
    }

    func recordSyncAnotherDevicePromoConfirmed() {
        syncPromoManager.recordPromoConfirmedFor(.passwordsAnotherDevice)
    }

    func getSurveyToPresent() -> AutofillSurveyManager.AutofillSurvey? {
        guard locale.isEnglishLanguage,
              viewState == .showItems || viewState == .empty,
              !isEditing,
              privacyConfig.isEnabled(featureKey: .autofillSurveys) else {
            return nil
        }
        return autofillSurveyManager.surveyToPresent(settings: privacyConfig.settings(for: .autofillSurveys))
    }

    func surveyUrl(survey: String) -> URL? {
        return autofillSurveyManager.buildSurveyUrl(survey, accountsCount: accountsCount)
    }

    func dismissSurvey(id: String) {
        autofillSurveyManager.markSurveyAsCompleted(id: id)
    }

    func shouldShowImportPasswordsPromo() -> Bool {
        return viewState == .showItems
               && !isEditing
               && autofillCredentialsImportManager.passwordsScreenShouldShowPasswordImportPromotion(totalCredentialsCount: accountsCount)
    }

    func dismissImportPromo() {
        autofillCredentialsImportManager.passwordsScreenDidRequestPermanentCredentialsImportPromptDismissal()
    }

    @MainActor
    func shouldShowExtensionPromo(completion: @escaping (Bool) -> Void) {
        guard viewState == .showItems, !isEditing else {
            completion(false)
            return
        }

        if let currentTabUrl {
            let currentTabDomain = tld.eTLDplus1(forStringURL: currentTabUrl.absoluteString) ??
            autofillDomainNameUrlMatcher.normalizeUrlForWeb(currentTabUrl.absoluteString)
            guard extensionPromotionManager.domainExtensionPromptLastShownOn != currentTabDomain else {
                completion(false)
                return
            }
        }

        extensionPromotionManager.shouldShowPromotion(for: .passwords, totalCredentialsCount: accountsCount) { shouldShow in
            completion(shouldShow)
        }
    }

    @MainActor
    func dismissExtensionPromo() {
        extensionPromotionManager.markPromotionDismissed(for: .passwords)
    }

    // MARK: Private Methods

    private func saveReport(for currentTabUrl: URL) {
        let report = BrokenSiteReport(siteUrl: currentTabUrl,
                                      category: "",
                                      description: "",
                                      osVersion: "",
                                      manufacturer: "",
                                      upgradedHttps: false,
                                      tdsETag: nil,
                                      configVersion: nil,
                                      blockedTrackerDomains: nil,
                                      installedSurrogates: nil,
                                      isGPCEnabled: true,
                                      ampURL: "",
                                      urlParametersRemoved: true,
                                      protectionsState: true,
                                      reportFlow: .appMenu,
                                      siteType: .mobile,
                                      model: "",
                                      errors: nil,
                                      httpStatusCodes: nil,
                                      openerContext: nil,
                                      vpnOn: false,
                                      jsPerformance: nil,
                                      userRefreshCount: 0,
                                      variant: "",
                                      cookieConsentInfo: nil,
                                      debugFlags: "",
                                      privacyExperiments: "",
                                      isPirEnabled: nil,
                                      isForceDarkModeEnabled: nil)

        try? breakageReporter.report(report, reportMode: .regular, daysToExpiry: breakageReportIntervalDays)
    }

    private func getAccountsCount() -> Int? {
        guard let secureVault = secureVault else {
            return nil
        }
        do {
            return try secureVault.accountsCount()
        } catch {
            return nil
        }
    }

    private func fetchAccounts() -> [SecureVaultModels.WebsiteAccount] {
        guard let secureVault = secureVault else {
            return []
        }

        do {
            let accounts = try secureVault.accounts()

            Task {
                await credentialIdentityStoreManager.replaceCredentialStore(with: accounts)
            }

            return accounts
        } catch {
            Logger.autofill.error("Failed to fetch accounts \(error.localizedDescription, privacy: .public)")
            return []
        }
    }

    private func fetchSuggestedAccounts() -> [SecureVaultModels.WebsiteAccount] {
        guard let currentUrl = currentTabUrl else {
            return []
        }

        let suggestedAccounts = accounts.filter { account in
            return autofillDomainNameUrlMatcher.isMatchingForAutofill(
                currentSite: currentUrl.absoluteString,
                savedSite: account.domain ?? "",
                tld: tld
            )
        }

        return suggestedAccounts
    }
    
    private func sortedAccountsForSuggestions(_ accounts: [SecureVaultModels.WebsiteAccount]) -> [SecureVaultModels.WebsiteAccount] {
        return accounts.sorted(by: {
            autofillDomainNameUrlSort.compareAccountsForSortingAutofill(lhs: $0, rhs: $1, tld: tld) == .orderedAscending
        })
    }

    private func hasSuggestedAccountMatchingCurrentTab(url: URL) -> Bool {
        accountsToSuggest.contains { account in
            autofillDomainNameUrlMatcher.isMatchingForAutofill(
                currentSite: url.absoluteString,
                savedSite: account.domain ?? "",
                tld: tld
            )
        }
    }

    private func makeSections(with accounts: [SecureVaultModels.WebsiteAccount]) -> [AutofillLoginListSectionType] {
        var newSections = [AutofillLoginListSectionType]()

        if !accountsToSuggest.isEmpty {
            let accountItems = accountsToSuggest.map { AutofillLoginItem(account: $0,
                                                                         tld: tld,
                                                                         autofillDomainNameUrlMatcher: autofillDomainNameUrlMatcher,
                                                                         autofillDomainNameUrlSort: autofillDomainNameUrlSort)
            }
            newSections.append(.suggestions(title: UserText.autofillLoginListSuggested, items: accountItems))
        }

        let viewModelsGroupedByFirstLetter = accounts.groupedByFirstLetter(
                tld: tld,
                autofillDomainNameUrlMatcher: autofillDomainNameUrlMatcher,
                autofillDomainNameUrlSort: autofillDomainNameUrlSort)
        let accountSections = viewModelsGroupedByFirstLetter.sortedIntoSections(autofillDomainNameUrlSort,
                                                                                tld: tld)

        newSections.append(contentsOf: accountSections)
        return newSections
    }
    
    private func setupCancellables() {
        authenticator.$state
            .receive(on: DispatchQueue.main)
            .sink { [weak self] state in
                guard let self else { return }

                switch state {
                case .loggedIn:
                    authenticationAvailable = true
                case .notAvailable:
                    authenticationAvailable = false
                case .loggedOut:
                    break
                }

                updateViewState()
            }
            .store(in: &cancellables)
    }
    
    private func updateViewState() {
        var newViewState: AutofillLoginListViewModel.ViewState
        
        if authenticationAvailable == false {
            newViewState = .noAuthAvailable
        } else if authenticator.state != .loggedIn && !authenticationNotRequired {
            newViewState = .authLocked
        } else if isSearching {
            if sections.count == 0 {
                newViewState = .searchingNoResults
            } else {
                newViewState = .searching
            }
        } else {
            newViewState = sections.count > 0 ? .showItems : .empty
        }
        
        // Avoid unnecessary updates
        if newViewState != viewState {
            viewState = newViewState
        }
    }

    func tableContentsToDelete(accountId: String?) -> (sectionsToDelete: [Int], rowsToDelete: [IndexPath]) {
        var sectionsToDelete: [Int] = []
        var rowsToDelete: [IndexPath] = []

        for (index, section) in sections.enumerated() {
            switch section {
            case .credentials(_, let items), .suggestions(_, let items):
                if let itemIndex = items.firstIndex(where: { $0.account.id == accountId }) {
                    if items.count == 1 {
                        sectionsToDelete.append(index)
                    } else {
                        rowsToDelete.append(IndexPath(row: itemIndex, section: index))
                    }
                }
            }
        }

        return (sectionsToDelete: sectionsToDelete, rowsToDelete: rowsToDelete)
    }

    @discardableResult
    func delete(_ account: SecureVaultModels.WebsiteAccount) -> Bool {
        guard let secureVault = secureVault,
              let accountID = account.id,
              let accountIdInt = Int64(accountID) else { return false }
        
        do {
            cachedDeletedCredentials = try secureVault.websiteCredentialsFor(accountId: accountIdInt)
            try secureVault.deleteWebsiteCredentialsFor(accountId: accountIdInt)
            return true
        } catch {
            PixelKit.fire(Pixel.Event.secureVaultError.withError(error))
            return false
        }
    }
    
    private func undelete(_ account: SecureVaultModels.WebsiteCredentials) {
        guard let secureVault = secureVault,
              var cachedDeletedCredentials = cachedDeletedCredentials else {
            return
        }
        do {
            // We need to make a new account object. If we try to use the old one, secure vault will try to process it as an update, which will fail
            let oldAccount = cachedDeletedCredentials.account
            let newAccount = SecureVaultModels.WebsiteAccount(title: oldAccount.title,
                                                             username: oldAccount.username,
                                                             domain: oldAccount.domain,
                                                             notes: oldAccount.notes,
                                                             lastUsed: oldAccount.lastUsed)
            cachedDeletedCredentials.account = newAccount
            try secureVault.storeWebsiteCredentials(cachedDeletedCredentials)
            clearUndoCache()
            updateData()
        } catch {
            PixelKit.fire(Pixel.Event.secureVaultError.withError(error))
        }
    }
    
    @discardableResult
    private func deleteAll() -> Bool {
        guard let secureVault = secureVault else { return false }

        do {
            try secureVault.deleteAllWebsiteCredentials()
            return true
        } catch {
            PixelKit.fire(Pixel.Event.secureVaultError.withError(error))
            return false
        }
    }

    func shouldShowBreakageReporter() -> Bool {
        guard let currentTabUrl = currentTabUrl,
              hasSuggestedAccountMatchingCurrentTab(url: currentTabUrl),
              privacyConfig.isEnabled(featureKey: .autofillBreakageReporter),
              let identifier = currentTabUrl.privacySafeDomainIdentifier,
              !privacyConfig.isInExceptionList(domain: currentTabUrl.host, forFeature: .autofillBreakageReporter) else {
            return false
        }

        if let entry = breakageReporter.persistencyManager.entry(forKey: identifier),
           let lastReportedDateStr = entry.value as? String,
           let lastReportedDate = reporterDateFormatter.date(from: lastReportedDateStr) {

            if Date.daysAgo(breakageReportIntervalDays) > lastReportedDate {
                _ = breakageReporter.persistencyManager.removeExpiredItems(currentDate: Date())
                return true
            } else {
                return false
            }
        }

        return true
    }
}
