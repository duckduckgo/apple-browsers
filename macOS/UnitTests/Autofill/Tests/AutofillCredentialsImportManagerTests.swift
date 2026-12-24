//
//  AutofillCredentialsImportManagerTests.swift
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

import Combine
@_spi(Testing) import PixelKit
import PrivacyConfig
import PrivacyConfigTestsUtils
import WebExtensions
import XCTest
@testable import DuckDuckGo_Privacy_Browser
@testable import BrowserServicesKit

final class AutofillCredentialsImportManagerTests: XCTestCase {

    private var manager: AutofillCredentialsImportManager!
    private var importState: MockAutofillLoginImportState!
    private var presentationDelegate: MockAutofillCredentialsImportPresentationDelegate!

    override func setUp() {
        super.setUp()
        importState = MockAutofillLoginImportState()
        presentationDelegate = MockAutofillCredentialsImportPresentationDelegate()
        manager = AutofillCredentialsImportManager(loginImportStateProvider: importState, isBurnerWindow: false, extensionsPromo: nil, webExtensionManager: { nil })
        manager.presentationDelegate = presentationDelegate
    }

    override func tearDown() {
        importState = nil
        presentationDelegate = nil
        manager = nil
        super.tearDown()
    }

    func testWhenProviderNameIsBitwarden_ThenAutofillUserScriptShouldShowPasswordImportDialogIsFalse() {
        let result = autofillUserScriptShouldShowPasswordImportDialogResult(credentialsProvider: .init(name: .bitwarden, locked: false))

        XCTAssertFalse(result)
    }

    func testWhenCredentialsForDomainAreNotEmpty_ThenAutofillUserScriptShouldShowPasswordImportDialogIsFalse() {
        let result = autofillUserScriptShouldShowPasswordImportDialogResult(credentials: createListOfCredentials())

        XCTAssertFalse(result)
    }

    func testWhenTotalCredentialsCountIsFiftyOrMore_ThenAutofillUserScriptShouldShowPasswordImportDialogIsFalse() {
        let result = autofillUserScriptShouldShowPasswordImportDialogResult(totalCredentialsCount: 50)

        XCTAssertFalse(result)
    }

    func testWhenUserHasImportedLogins_ThenAutofillUserScriptShouldShowPasswordImportDialogIsFalse() {
        let result = autofillUserScriptShouldShowPasswordImportDialogResult(hasUserImportedLogins: true)

        XCTAssertFalse(result)
    }

    func testWhenUserIsEligibleDDGUser_ThenAutofillUserScriptShouldShowPasswordImportDialogIsFalse() {
        let result = autofillUserScriptShouldShowPasswordImportDialogResult(isEligibleDDGUser: false)

        XCTAssertFalse(result)
    }

    func testWhenAutofillIsDisabled_ThenAutofillUserScriptShouldShowPasswordImportDialogIsFalse() {
        let result = autofillUserScriptShouldShowPasswordImportDialogResult(isAutofillEnabled: false)

        XCTAssertFalse(result)
    }

    func testWhenHasNeverPromptWebsitesIsTrue_ThenAutofillUserScriptShouldShowPasswordImportDialogIsFalse() {
        let result = autofillUserScriptShouldShowPasswordImportDialogResult(hasNeverPromptWebsites: true)

        XCTAssertFalse(result)
    }

    func testWhenCredentialsImportPresentationCountIs5_ThenAutofillUserScriptShouldShowPasswordImportDialogIsFalse() {
        let result = autofillUserScriptShouldShowPasswordImportDialogResult(isCredentialsImportPromoInBrowserPermanentlyDismissed: true)

        XCTAssertFalse(result)
    }

    func testWhenAllOtherCredentialsImportConditionsAreMet_ThenAutofillUserScriptShouldShowPasswordImportDialogIsTrue() {
        let result = autofillUserScriptShouldShowPasswordImportDialogResult()

        XCTAssertTrue(result)
    }

    func testWhenPermanentCredentialsImportPromptDismissalIsRequested_ThenStateFlagIsSetToTrue() {
        manager.autofillUserScriptDidRequestPermanentCredentialsImportPromptDismissal()

        XCTAssertTrue(importState.isCredentialsImportPromoInBrowserPermanentlyDismissed)
    }

    func testWhenPermanentCredentialsImportPromptDismissalIsRequested_ThenPresentationDelegateIsNotifiedOnce() {
        manager.autofillUserScriptDidRequestPermanentCredentialsImportPromptDismissal()

        XCTAssertEqual(presentationDelegate.calls, [.permanentDismissal])
    }

    func testOnAutofillUserScriptShouldDisplayOverlay_NonParsableSerializedInputContext_returnsTrue() {
        let result = manager.autofillUserScriptShouldDisplayOverlay("", for: "fill.dev")

        XCTAssertTrue(result)
    }

    func testOnAutofillUserScriptShouldDisplayOverlay_SerializedInputContextWithCredentialsImportFalse_returnsTrue() {
        let result = manager.autofillUserScriptShouldDisplayOverlay("", for: "fill.dev")

        XCTAssertTrue(result)
    }

    func testOnAutofillUserScriptShouldDisplayOverlay_SerializedInputContextWithCredentialsImportTrue_PromptHasNOTBeenPermanantlyDismissed_returnsTrue() {
        importState.isCredentialsImportPromoInBrowserPermanentlyDismissed = false
        let result = manager.autofillUserScriptShouldDisplayOverlay("", for: "fill.dev")

        XCTAssertTrue(result)
    }

    func testOnAutofillUserScriptShouldDisplayOverlay_SerializedInputContextWithCredentialsImportTrue_PromptHasBeenPermanantlyDismissed_returnsFalse() {
        let serializedInputContext = "{\"inputType\":\"credentials.username\",\"credentialsImport\":true}"
        importState.isCredentialsImportPromoInBrowserPermanentlyDismissed = true
        let result = manager.autofillUserScriptShouldDisplayOverlay(serializedInputContext, for: "fill.dev")

        XCTAssertFalse(result)
    }

    func testWhenAnExtensionManagesAutofill_ThenTheMenuOpensOnlyOnEmailFieldsForDuckAddress() {
        importState.isAutofillManagedByExtension = true

        XCTAssertTrue(manager.autofillUserScriptShouldDisplayOverlay("{\"inputType\":\"identities.emailAddress\",\"credentialsImport\":false}", for: "fill.dev"))
        XCTAssertFalse(manager.autofillUserScriptShouldDisplayOverlay("{\"inputType\":\"credentials.username\",\"credentialsImport\":false}", for: "fill.dev"))
        XCTAssertFalse(manager.autofillUserScriptShouldDisplayOverlay("{\"inputType\":\"identities.addressStreet\",\"credentialsImport\":false}", for: "fill.dev"))
        XCTAssertFalse(manager.autofillUserScriptShouldDisplayOverlay("{\"inputType\":\"creditCards.cardNumber\",\"credentialsImport\":false}", for: "fill.dev"))
        XCTAssertFalse(manager.autofillUserScriptShouldDisplayOverlay("", for: "fill.dev"))
    }

    func testWhenAnExtensionManagesAutofill_ThenAutofillCountsAsDisabledForTheImportPromo() {
        let preferences = AutofillPreferencesPersistorMock()
        let state = AutofillLoginImportState(userDefaults: UserDefaults(suiteName: #function)!,
                                             featureFlagger: MockFeatureFlagger(),
                                             autofillPreferences: preferences)
        XCTAssertTrue(state.isAutofillEnabled)
        XCTAssertFalse(state.isAutofillManagedByExtension)

        preferences.isManagedByExtension = true

        XCTAssertFalse(state.isAutofillEnabled)
        XCTAssertTrue(state.isAutofillManagedByExtension)
    }

    // MARK: - Password manager promo

    @MainActor
    func testWhenAnInstallOfferHasARemoteIcon_ThenThePromoUsesTheBundledIcon() async throws {
        let listing = try listing(shortName: "1Password", iconUri: "https://example.com/icon.png")
        let promo = await passwordManagerPromo(showing: .install(listing, detectedIn: .chrome))

        XCTAssertEqual(promo, .init(kind: .install, extensionName: "1Password", iconUri: "duck://extension-icon/1password.png"))
    }

    @MainActor
    func testWhenAnInstallOfferHasNoRemoteIcon_ThenThePromoStillUsesTheBundledIcon() async throws {
        let listing = try listing(entry: .bitwarden, shortName: "Bitwarden", iconUri: nil)
        let promo = await passwordManagerPromo(showing: .install(listing, detectedIn: .chrome))

        XCTAssertEqual(promo, .init(kind: .install, extensionName: "Bitwarden", iconUri: "duck://extension-icon/bitwarden.png"))
    }

    @MainActor
    func testWhenAnInstallOfferHasNoBundledIcon_ThenThePromoUsesTheGenericIcon() async throws {
        let listing = try listing(entry: .darkReader, shortName: "Dark Reader", iconUri: "https://example.com/icon.png")
        let promo = await passwordManagerPromo(showing: .install(listing, detectedIn: .chrome))

        XCTAssertEqual(promo, .init(kind: .discover, extensionName: "Dark Reader"))
    }

    @available(macOS 15.4, *)
    @MainActor
    func testWhenADiscoverOfferIsShowing_ThenThePromoIsDiscoverNamingTheCatalogs1Password() async throws {
        let catalog = MockPasswordManagerCatalog()
        try catalog.add(.onePassword, name: "1Password")
        let promo = await passwordManagerPromo(showing: .discover, webExtensionManager: catalog)

        XCTAssertEqual(promo, .init(kind: .discover, extensionName: "1Password"))
    }

    @MainActor
    func testWhenADiscoverOfferIsShowingAndTheCatalogHasNo1Password_ThenThereIsNoPromo() async {
        let promo = await passwordManagerPromo(showing: .discover)

        XCTAssertNil(promo)
    }

    @MainActor
    func testWhenNoOfferIsShowing_ThenThereIsNoPromo() {
        let extensionsPromo = ExtensionsPromoDelegate(decider: MockPasswordManagerPromoOfferDecider(offer: nil), offerChanges: Empty().eraseToAnyPublisher(), source: .autofillDropdown)
        manager = AutofillCredentialsImportManager(loginImportStateProvider: importState, isBurnerWindow: false, extensionsPromo: extensionsPromo, webExtensionManager: { nil })

        XCTAssertNil(manager.autofillUserScriptPasswordManagerPromo(autofillUserScript))
    }

    @MainActor
    func testWhenInABurnerWindow_ThenThereIsNoPromo() async throws {
        let listing = try listing(shortName: "1Password", iconUri: nil)
        let promo = await passwordManagerPromo(showing: .install(listing, detectedIn: .chrome), isBurnerWindow: true)

        XCTAssertNil(promo)
    }

    @MainActor
    func testWhenThePromoIsDismissed_ThenTheExtensionsPromoIsIgnoredAndNoLongerOffered() async throws {
        let offer = PasswordManagerPromoOffer.install(try listing(shortName: "1Password", iconUri: nil), detectedIn: .chrome)
        let extensionsPromo = ExtensionsPromoDelegate(decider: MockPasswordManagerPromoOfferDecider(offer: offer), offerChanges: Empty().eraseToAnyPublisher(), source: .autofillDropdown)
        manager = AutofillCredentialsImportManager(loginImportStateProvider: importState, isBurnerWindow: false, extensionsPromo: extensionsPromo, webExtensionManager: { nil })
        let showing = await startShowing(extensionsPromo)
        XCTAssertNotNil(manager.autofillUserScriptPasswordManagerPromo(autofillUserScript))

        manager.autofillUserScriptDidDismissPasswordManagerPromo(autofillUserScript)

        let result = await showing.value
        XCTAssertEqual(result, .ignored())
        XCTAssertNil(manager.autofillUserScriptPasswordManagerPromo(autofillUserScript))
    }

    @MainActor
    func testWhenTheDropdownOpensWithThePromoAndItIsFollowed_ThenShownAndClickedAreReported() async throws {
        let pixelKit = PixelKitMock()
        let offer = PasswordManagerPromoOffer.install(try listing(shortName: "1Password", iconUri: nil), detectedIn: .chrome)
        let extensionsPromo = ExtensionsPromoDelegate(decider: MockPasswordManagerPromoOfferDecider(offer: offer),
                                                      offerChanges: Empty().eraseToAnyPublisher(),
                                                      source: .autofillDropdown,
                                                      pixelFiring: pixelKit)
        manager = AutofillCredentialsImportManager(loginImportStateProvider: importState, isBurnerWindow: false, extensionsPromo: extensionsPromo, webExtensionManager: { nil })
        let showing = await startShowing(extensionsPromo)

        _ = manager.autofillUserScriptShouldDisplayOverlay(#"{"inputType":"credentials.username","credentialsImport":false,"passwordManagerPromo":null}"#, for: "fill.dev")
        _ = manager.autofillUserScriptShouldDisplayOverlay(#"{"inputType":"credentials.username","credentialsImport":false,"passwordManagerPromo":{"kind":"discover","extensionName":"1Password"}}"#, for: "fill.dev")
        manager.autofillUserScriptDidOpenPasswordManagerPromo(autofillUserScript)

        XCTAssertEqual(pixelKit.actualFireCalls.map(\.pixel.name), ["web_extension_promo_shown_macos", "web_extension_promo_clicked_macos"])
        XCTAssertEqual(pixelKit.actualFireCalls.first?.pixel.parameters?["source"], "autofill_dropdown")
        extensionsPromo.hide()
        _ = await showing.value
    }

    func testWhenThePromoIsOpened_ThenPresentationDelegateIsNotifiedOnce() {
        manager.autofillUserScriptDidOpenPasswordManagerPromo(autofillUserScript)

        XCTAssertEqual(presentationDelegate.calls, [.passwordManagerPromoOpened])
    }

    private var autofillUserScript: AutofillUserScript {
        AutofillUserScript(scriptSourceProvider: StubAutofillUserScriptSourceProvider())
    }

    /// What the manager offers the autofill script while the promo queue is showing `offer`.
    @MainActor
    private func passwordManagerPromo(showing offer: PasswordManagerPromoOffer,
                                      isBurnerWindow: Bool = false,
                                      webExtensionManager: WebExtensionManaging? = nil) async -> AutofillUserScript.PasswordManagerPromo? {
        let extensionsPromo = ExtensionsPromoDelegate(decider: MockPasswordManagerPromoOfferDecider(offer: offer), offerChanges: Empty().eraseToAnyPublisher(), source: .autofillDropdown)
        manager = AutofillCredentialsImportManager(loginImportStateProvider: importState,
                                                   isBurnerWindow: isBurnerWindow,
                                                   extensionsPromo: extensionsPromo,
                                                   webExtensionManager: { webExtensionManager })
        let showing = await startShowing(extensionsPromo)

        let promo = manager.autofillUserScriptPasswordManagerPromo(autofillUserScript)

        extensionsPromo.hide()
        _ = await showing.value
        return promo
    }

    /// Returns once the promo is showing.
    @MainActor
    private func startShowing(_ extensionsPromo: ExtensionsPromoDelegate) async -> Task<PromoResult, Never> {
        let visibleExpectation = expectation(description: "an offer is visible")
        let cancellable = extensionsPromo.visibleOfferPublisher
            .first(where: { $0 != nil })
            .sink { _ in visibleExpectation.fulfill() }
        let task = Task { await extensionsPromo.show(history: PromoHistoryRecord(id: PromoServiceFactory.extensionsAutofillDropdownPromoID), force: false) }
        await fulfillment(of: [visibleExpectation], timeout: 1)
        cancellable.cancel()
        return task
    }

    @MainActor
    private func listing(entry: ExtensionsCatalogSubfeature = .onePassword, shortName: String, iconUri: String?) throws -> ChromeWebStoreListing {
        var settings = ["id": "id", "name": "\(shortName): Password Manager", "shortName": shortName, "cwsUri": "https://chromewebstore.google.com/detail/id"]
        settings["iconUri"] = iconUri
        let configuration = MockPrivacyConfiguration()
        configuration.subfeatureSettings = String(data: try JSONEncoder().encode(settings), encoding: .utf8)
        let catalog = ChromeWebStoreCatalog(configurationManager: MockPrivacyConfigurationManager(privacyConfig: configuration),
                                            isExtensionsEnabled: { true })
        return try XCTUnwrap(catalog.listing(of: entry))
    }

    // Default values here are those that will result in a `true` value for credentialsImport. Override to test `false` case.
    private func autofillUserScriptShouldShowPasswordImportDialogResult(credentials: [SecureVaultModels.WebsiteCredentials] = [],
                                                                        credentialsProvider: SecureVaultModels.CredentialsProvider = SecureVaultModels.CredentialsProvider(name: .duckduckgo, locked: false),
                                                                        totalCredentialsCount: Int = 49,
                                                                        hasUserImportedLogins: Bool = false,
                                                                        isEligibleDDGUser: Bool = true,
                                                                        hasNeverPromptWebsites: Bool = false,
                                                                        isAutofillEnabled: Bool = true,
                                                                        isCredentialsImportPromoInBrowserPermanentlyDismissed: Bool = false,
                                                                        file: StaticString = #filePath,
                                                                        line: UInt = #line) -> Bool {
        importState.stubHasNeverPromptWebsitesForDomain = hasNeverPromptWebsites
        importState.hasImportedLogins = hasUserImportedLogins
        importState.isCredentialsImportPromoInBrowserPermanentlyDismissed = isCredentialsImportPromoInBrowserPermanentlyDismissed
        importState.isAutofillEnabled = isAutofillEnabled
        importState.isEligibleDDGUser = isEligibleDDGUser
        return manager.autofillUserScriptShouldShowPasswordImportDialog(domain: "", credentials: credentials, credentialsProvider: credentialsProvider, totalCredentialsCount: totalCredentialsCount)
    }

    private func createListOfCredentials(withPassword password: Data? = nil) -> [SecureVaultModels.WebsiteCredentials] {
        var credentialsList = [SecureVaultModels.WebsiteCredentials]()
        for i in 0...10 {
            let account = SecureVaultModels.WebsiteAccount(id: "id\(i)", username: "username\(i)", domain: "domain.com", created: Date(), lastUpdated: Date())
            let credentials = SecureVaultModels.WebsiteCredentials(account: account, password: password)
            credentialsList.append(credentials)
        }
        return credentialsList
    }
}

final class MockAutofillLoginImportState: AutofillLoginImportStateStoring, AutofillLoginImportStateProvider {
    var isCredentialsImportPromoInBrowserPermanentlyDismissed: Bool = false

    var isCredentialsImportPromoInPasswordsScreenPermanentlyDismissed: Bool = false

    var credentialsImportPromptPresentationCount: Int = 0

    var isEligibleDDGUser = false

    var hasImportedLogins = false

    var isAutofillEnabled = false

    var isAutofillManagedByExtension = false

    var stubHasNeverPromptWebsitesForDomain = false
    func hasNeverPromptWebsitesFor(_ domain: String) -> Bool {
        stubHasNeverPromptWebsitesForDomain
    }
}

private final class MockAutofillCredentialsImportPresentationDelegate: AutofillCredentialsImportPresentationDelegate {
    enum Call: Equatable {
        case importFlowRequest
        case permanentDismissal
        case passwordManagerPromoOpened
    }

    private(set) var calls: [Call] = []

    func autofillDidRequestCredentialsImportFlow(onFinished: @escaping () -> Void, onCancelled: @escaping () -> Void) {
        calls.append(.importFlowRequest)
    }

    func autofillDidPermanentlyDismissCredentialsImportPrompt() {
        calls.append(.permanentDismissal)
    }

    func autofillDidOpenPasswordManagerPromo() {
        calls.append(.passwordManagerPromoOpened)
    }
}

private final class StubAutofillUserScriptSourceProvider: AutofillUserScriptSourceProvider {
    let source = ""
}
