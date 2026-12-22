//
//  AutofillUserScriptTests.swift
//
//  Copyright © 2021 DuckDuckGo. All rights reserved.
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
import XCTest
import CryptoKit
import BrowserServicesKitTestsUtils
@testable import BrowserServicesKit
import Common
import WebKit

class AutofillUserScriptTests: XCTestCase {

    func testSourceInjectsSecretMessageNamesAndTopFrame() {
        let provider = MockAutofillUserScriptSourceProvider()
        provider.source = """
        let secret = "PLACEHOLDER_SECRET"; // ✅
        // INJECT webkitMessageHandlerNames HERE
        // INJECT isTopFrame HERE
        """
        let script = AutofillUserScript(scriptSourceProvider: provider)
        script.isTopAutofillContext = true

        XCTAssertEqual(script.source, """
        let secret = "\(script.generatedSecret)"; // ✅
        webkitMessageHandlerNames = \(script.messageNamesJson);
        isTopFrame = true;
        """)
    }

    func testWhenUsernameIsEmpty_ThenAvailableInputTypesUsernameIsFalse() {
        let account = SecureVaultModels.WebsiteAccount(id: "id", username: "", domain: "domain.com", created: Date(), lastUpdated: Date())
        let credentials = SecureVaultModels.WebsiteCredentials(account: account, password: "password".data(using: .utf8)!)
        let credentialsProvider = SecureVaultModels.CredentialsProvider(name: SecureVaultModels.CredentialsProvider.Name.duckduckgo, locked: false)
        let responseFromCredentials = AutofillUserScript.RequestAvailableInputTypesResponse(credentials: [credentials],
                                                                                            identities: [],
                                                                                            cards: [],
                                                                                            email: false,
                                                                                            credentialsProvider: credentialsProvider,
                                                                                            credentialsImport: false,
                                                                                            passwordManagerPromo: nil)
        XCTAssertEqual(responseFromCredentials.success.credentials.username, false)

        let responseFromAccounts = AutofillUserScript.RequestAvailableInputTypesResponse(accounts: [account],
                                                                                         identities: [],
                                                                                         cards: [],
                                                                                         email: false,
                                                                                         credentialsProvider: credentialsProvider,
                                                                                         credentialsImport: false,
                                                                                         passwordManagerPromo: nil)
        XCTAssertEqual(responseFromAccounts.success.credentials.username, false)
    }

    func testWhenUsernameIsNotEmpty_ThenAvailableInputTypesUsernameIsTrue() {
        let account = SecureVaultModels.WebsiteAccount(id: "id", username: "username", domain: "domain.com", created: Date(), lastUpdated: Date())
        let credentials = SecureVaultModels.WebsiteCredentials(account: account, password: "password".data(using: .utf8)!)
        let credentialsProvider = SecureVaultModels.CredentialsProvider(name: SecureVaultModels.CredentialsProvider.Name.duckduckgo, locked: false)
        let responseFromCredentials = AutofillUserScript.RequestAvailableInputTypesResponse(credentials: [credentials],
                                                                                            identities: [],
                                                                                            cards: [],
                                                                                            email: false,
                                                                                            credentialsProvider: credentialsProvider,
                                                                                            credentialsImport: false,
                                                                                            passwordManagerPromo: nil)
        XCTAssertEqual(responseFromCredentials.success.credentials.username, true)

        let responseFromAccounts = AutofillUserScript.RequestAvailableInputTypesResponse(accounts: [account],
                                                                                         identities: [],
                                                                                         cards: [],
                                                                                         email: false,
                                                                                         credentialsProvider: credentialsProvider,
                                                                                         credentialsImport: false,
                                                                                         passwordManagerPromo: nil)
        XCTAssertEqual(responseFromAccounts.success.credentials.username, true)
    }

    func testWhenPasswordsAreNil_ThenAvailableInputTypesPasswordIsFalse() {
        let credentialsList = createListOfCredentials(withPassword: nil)
        let credentialsProvider = SecureVaultModels.CredentialsProvider(name: SecureVaultModels.CredentialsProvider.Name.duckduckgo, locked: false)
        let responseFromCredentials = AutofillUserScript.RequestAvailableInputTypesResponse(credentials: credentialsList,
                                                                                            identities: [],
                                                                                            cards: [],
                                                                                            email: false,
                                                                                            credentialsProvider: credentialsProvider,
                                                                                            credentialsImport: false,
                                                                                            passwordManagerPromo: nil)
        XCTAssertEqual(responseFromCredentials.success.credentials.password, false)
    }

    func testWhenAllPasswordsAreEmpty_ThenAvailableInputTypesPasswordIsFalse() {
        let credentialsList = createListOfCredentials(withPassword: "".data(using: .utf8)!)
        let credentialsProvider = SecureVaultModels.CredentialsProvider(name: SecureVaultModels.CredentialsProvider.Name.duckduckgo, locked: false)
        let responseFromCredentials = AutofillUserScript.RequestAvailableInputTypesResponse(credentials: credentialsList,
                                                                                            identities: [],
                                                                                            cards: [],
                                                                                            email: false,
                                                                                            credentialsProvider: credentialsProvider,
                                                                                            credentialsImport: false,
                                                                                            passwordManagerPromo: nil)
        XCTAssertEqual(responseFromCredentials.success.credentials.password, false)
    }

    func testWhenAtLeastOnePasswordIsNonNilOrEmpty_ThenAvailableInputTypesPasswordIsTrue() {
        var credentialsList = createListOfCredentials(withPassword: nil)
        let account = credentialsList.first?.account
        let credentialsWithPassword = SecureVaultModels.WebsiteCredentials(account: account!, password: "password".data(using: .utf8)!)
        credentialsList.append(credentialsWithPassword)
        let credentialsProvider = SecureVaultModels.CredentialsProvider(name: SecureVaultModels.CredentialsProvider.Name.duckduckgo, locked: false)
        let responseFromCredentials = AutofillUserScript.RequestAvailableInputTypesResponse(credentials: credentialsList,
                                                                                            identities: [],
                                                                                            cards: [],
                                                                                            email: false,
                                                                                            credentialsProvider: credentialsProvider,
                                                                                            credentialsImport: false,
                                                                                            passwordManagerPromo: nil)
        XCTAssertEqual(responseFromCredentials.success.credentials.password, true)
    }

    func testWhenPasswordImportDelegateReturnsFalse_ThenAvailableInputTypesCredentialsImportIsFalse() {
        let userScript = AutofillUserScript(scriptSourceProvider: MockAutofillUserScriptSourceProvider())
        let passwordImportDelegate = MockAutofillPasswordImportDelegate()
        userScript.passwordImportDelegate = passwordImportDelegate
        passwordImportDelegate.stubAutofillUserScriptShouldShowPasswordImportDialog = false

        guard let response = getAvailableInputTypesResponse(userScript: userScript) else {
            XCTFail("No getAvailableInputTypes response")
            return
        }

        XCTAssertFalse(response.success.credentialsImport)
    }

    func testWhenPasswordImportDelegateReturnsTrue_ThenAvailableInputTypesCredentialsImportIsTrue() {
        let userScript = AutofillUserScript(scriptSourceProvider: MockAutofillUserScriptSourceProvider())
        let passwordImportDelegate = MockAutofillPasswordImportDelegate()
        userScript.passwordImportDelegate = passwordImportDelegate
        passwordImportDelegate.stubAutofillUserScriptShouldShowPasswordImportDialog = true

        guard let response = getAvailableInputTypesResponse(userScript: userScript) else {
            XCTFail("No getAvailableInputTypes response")
            return
        }

        XCTAssertTrue(response.success.credentialsImport)
    }

    func testStartCredentialsImportFlow_passesDomainFromLastGetAvailableInputsCall() {
        let getAvailableInputsHost = "example.com"
        let hostProvider = MockHostProvider(host: getAvailableInputsHost)
        let userScript = AutofillUserScript(scriptSourceProvider: MockAutofillUserScriptSourceProvider(), hostProvider: hostProvider)
        let vaultDelegate = MockSecureVaultDelegate()
        let passwordImportDelegate = MockAutofillPasswordImportDelegate()

        runGetAvailableInputsAndCredentialsImportFlow(userScript: userScript, vaultDelegate: vaultDelegate, passwordImportDelegate: passwordImportDelegate)

        passwordImportDelegate.autofillUserScriptDidRequestPasswordImportFlowCompletion?()

        XCTAssertEqual(getAvailableInputsHost, vaultDelegate.lastDomain)
    }

    func testStartCredentialsImportFlow_onPasswordImportFlowCompletion_firesDidCloseImportDialogNotification() {
        let userScript = AutofillUserScript(scriptSourceProvider: MockAutofillUserScriptSourceProvider())
        let passwordImportDelegate = MockAutofillPasswordImportDelegate()
        userScript.passwordImportDelegate = passwordImportDelegate

        userScript.startCredentialsImportFlow(WKScriptMessage.mock()) { _ in }
        let notificationExpectation = expectation(forNotification: .passwordImportDidCloseImportDialog, object: nil)
        passwordImportDelegate.autofillUserScriptDidRequestPasswordImportFlowCompletion?()

        wait(for: [notificationExpectation], timeout: 5)
    }

    func testStartCredentialsImportFlow_accountsForDomainIsNOTEmpty_callsDidFinishImport() {
        let userScript = AutofillUserScript(scriptSourceProvider: MockAutofillUserScriptSourceProvider())
        let vaultDelegate = MockSecureVaultDelegate()
        let passwordImportDelegate = MockAutofillPasswordImportDelegate()

        runGetAvailableInputsAndCredentialsImportFlow(userScript: userScript, vaultDelegate: vaultDelegate, passwordImportDelegate: passwordImportDelegate)
        let accounts = createListOfCredentials(withPassword: nil).map(\.account)
        vaultDelegate.didRequestAccountsForDomainCompletionHandler?(accounts, .init(name: .duckduckgo, locked: false))

        XCTAssertTrue(passwordImportDelegate.didCallDidFinishImport)
    }

    func testStartCredentialsImportFlow_credentialsForDomainIsEmpty_doesNOTCallDidFinishImport() {
        let userScript = AutofillUserScript(scriptSourceProvider: MockAutofillUserScriptSourceProvider())
        let vaultDelegate = MockSecureVaultDelegate()
        let passwordImportDelegate = MockAutofillPasswordImportDelegate()

        runGetAvailableInputsAndCredentialsImportFlow(userScript: userScript, vaultDelegate: vaultDelegate, passwordImportDelegate: passwordImportDelegate)
        passwordImportDelegate.autofillUserScriptDidRequestPasswordImportFlowCompletion?()
        vaultDelegate.didRequestAccountsForDomainCompletionHandler?([], .init(name: .duckduckgo, locked: false))

        XCTAssertFalse(passwordImportDelegate.didCallDidFinishImport)
    }

    // MARK: Password manager promo

    func testWhenPromoEndsBeforeFirstPoll_ThenPageRefreshesOnce() throws {
        let userScript = WebsiteAutofillUserScript(scriptSourceProvider: MockAutofillUserScriptSourceProvider())
        let promoDelegate = MockAutofillPasswordManagerPromoDelegate()
        promoDelegate.promo = .init(kind: .discover, extensionName: "1Password")
        userScript.passwordManagerPromoDelegate = promoDelegate
        let credentials = createListOfCredentials(withPassword: nil)
        let initial = try XCTUnwrap(getAvailableInputTypesResponse(userScript: userScript, credentialsList: credentials))
        XCTAssertEqual(initial.success.passwordManagerPromo, promoDelegate.promo)

        promoDelegate.promo = nil
        XCTAssertEqual(selectedCredentialsResponseType(userScript), "state")

        let refreshed = try XCTUnwrap(getAvailableInputTypesResponse(userScript: userScript, credentialsList: credentials))
        XCTAssertNil(refreshed.success.passwordManagerPromo)
        XCTAssertEqual(selectedCredentialsResponseType(userScript), "none")
    }

    func testWhenPromoIsUnchanged_ThenOnlyDismissalTriggersRefresh() throws {
        let userScript = WebsiteAutofillUserScript(scriptSourceProvider: MockAutofillUserScriptSourceProvider())
        let promoDelegate = MockAutofillPasswordManagerPromoDelegate()
        promoDelegate.promo = .init(kind: .discover, extensionName: "1Password")
        userScript.passwordManagerPromoDelegate = promoDelegate
        let credentials = createListOfCredentials(withPassword: nil)
        _ = try XCTUnwrap(getAvailableInputTypesResponse(userScript: userScript, credentialsList: credentials))

        XCTAssertEqual(selectedCredentialsResponseType(userScript), "none")
        promoDelegate.promo = nil
        XCTAssertEqual(selectedCredentialsResponseType(userScript), "state")
    }

    func testWhenSiteHasSavedCredentials_ThenAvailableInputTypesContainsThePasswordManagerPromo() {
        let userScript = AutofillUserScript(scriptSourceProvider: MockAutofillUserScriptSourceProvider())
        let promoDelegate = MockAutofillPasswordManagerPromoDelegate()
        promoDelegate.promo = .init(kind: .install, extensionName: "1Password", iconUri: "https://example.com/icon.png")
        userScript.passwordManagerPromoDelegate = promoDelegate

        let success = getAvailableInputTypesSuccessJSON(userScript: userScript, credentialsList: createListOfCredentials(withPassword: nil))

        XCTAssertEqual(success?["passwordManagerPromo"] as? [String: String],
                       ["kind": "install", "extensionName": "1Password", "iconUri": "https://example.com/icon.png"])
    }

    func testWhenCredentialsImportIsTrue_ThenAvailableInputTypesContainsThePasswordManagerPromoWithoutAnIcon() {
        let userScript = AutofillUserScript(scriptSourceProvider: MockAutofillUserScriptSourceProvider())
        let passwordImportDelegate = MockAutofillPasswordImportDelegate()
        passwordImportDelegate.stubAutofillUserScriptShouldShowPasswordImportDialog = true
        userScript.passwordImportDelegate = passwordImportDelegate
        let promoDelegate = MockAutofillPasswordManagerPromoDelegate()
        promoDelegate.promo = .init(kind: .discover, extensionName: "1Password")
        userScript.passwordManagerPromoDelegate = promoDelegate

        let success = getAvailableInputTypesSuccessJSON(userScript: userScript)

        XCTAssertEqual(success?["passwordManagerPromo"] as? [String: String], ["kind": "discover", "extensionName": "1Password"])
    }

    func testWhenPasswordManagerPromoDelegateHasNoOffer_ThenAvailableInputTypesPasswordManagerPromoIsNull() {
        let userScript = AutofillUserScript(scriptSourceProvider: MockAutofillUserScriptSourceProvider())
        let promoDelegate = MockAutofillPasswordManagerPromoDelegate()
        userScript.passwordManagerPromoDelegate = promoDelegate

        let success = getAvailableInputTypesSuccessJSON(userScript: userScript, credentialsList: createListOfCredentials(withPassword: nil))

        XCTAssertTrue(success?["passwordManagerPromo"] is NSNull)
    }

    func testWhenThereIsNoPasswordManagerPromoDelegate_ThenAvailableInputTypesPasswordManagerPromoIsNull() {
        let success = getAvailableInputTypesSuccessJSON(credentialsList: createListOfCredentials(withPassword: nil))

        XCTAssertTrue(success?["passwordManagerPromo"] is NSNull)
    }

    func testWhenThereAreNoSavedCredentialsAndNoCredentialsImport_ThenAvailableInputTypesPasswordManagerPromoIsNull() {
        let userScript = WebsiteAutofillUserScript(scriptSourceProvider: MockAutofillUserScriptSourceProvider())
        let promoDelegate = MockAutofillPasswordManagerPromoDelegate()
        promoDelegate.promo = .init(kind: .discover, extensionName: "1Password")
        userScript.passwordManagerPromoDelegate = promoDelegate

        let success = getAvailableInputTypesSuccessJSON(userScript: userScript)

        XCTAssertTrue(success?["passwordManagerPromo"] is NSNull)
        XCTAssertEqual(selectedCredentialsResponseType(userScript), "none")
    }

    func testWhenOpenPasswordManagerPromoIsReceived_ThenDelegateIsCalledAndReplyIsNil() {
        let userScript = AutofillUserScript(scriptSourceProvider: MockAutofillUserScriptSourceProvider())
        let promoDelegate = MockAutofillPasswordManagerPromoDelegate()
        userScript.passwordManagerPromoDelegate = promoDelegate
        var replies: [String?] = []

        userScript.messageHandlerFor("openPasswordManagerPromo")?(WKScriptMessage.mock()) { replies.append($0) }

        XCTAssertEqual(promoDelegate.calls, [.open])
        XCTAssertEqual(replies, [nil])
    }

    func testWhenPasswordManagerPromoDismissedIsReceived_ThenDelegateIsCalledAndReplyIsNil() {
        let userScript = AutofillUserScript(scriptSourceProvider: MockAutofillUserScriptSourceProvider())
        let promoDelegate = MockAutofillPasswordManagerPromoDelegate()
        userScript.passwordManagerPromoDelegate = promoDelegate
        var replies: [String?] = []

        userScript.messageHandlerFor("passwordManagerPromoDismissed")?(WKScriptMessage.mock()) { replies.append($0) }

        XCTAssertEqual(promoDelegate.calls, [.dismiss])
        XCTAssertEqual(replies, [nil])
    }

    // MARK: Private

    private func selectedCredentialsResponseType(_ userScript: WebsiteAutofillUserScript) -> String? {
        let message = WKScriptMessage.mock()
        userScript.lastOpenHost = userScript.hostForMessage(message)
        var type: String?
        userScript.getSelectedCredentials(message) { response in
            guard let response else { return }
            type = try? JSONDecoder().decode([String: String].self, from: Data(response.utf8))["type"]
        }
        return type
    }

    /// The `success` object of the reply, as the JS receives it.
    private func getAvailableInputTypesSuccessJSON(userScript: AutofillUserScript = AutofillUserScript(scriptSourceProvider: MockAutofillUserScriptSourceProvider()),
                                                   credentialsList: [SecureVaultModels.WebsiteCredentials] = [],
                                                   file: StaticString = #filePath,
                                                   line: UInt = #line) -> [String: Any]? {
        let vaultDelegate = MockSecureVaultDelegate()
        userScript.vaultDelegate = vaultDelegate

        var success: [String: Any]?

        userScript.getAvailableInputTypes(WKScriptMessage.mock(name: "getAvailableInputTypes", body: "")) { response in
            let json = response?.data(using: .utf8).flatMap { try? JSONSerialization.jsonObject(with: $0) } as? [String: Any]
            success = json?["success"] as? [String: Any]
        }

        vaultDelegate.didRequestAutoFillInitDataForDomainCompletionHandler?(credentialsList, [], [], .init(name: .duckduckgo, locked: false), credentialsList.count)

        XCTAssertNotNil(success, "No getAvailableInputTypes response", file: file, line: line)
        return success
    }

    private func getAvailableInputTypesResponse(userScript: AutofillUserScript = AutofillUserScript(scriptSourceProvider: MockAutofillUserScriptSourceProvider()),
                                                credentialsList: [SecureVaultModels.WebsiteCredentials] = [],
                                                credentialsProvider: SecureVaultModels.CredentialsProvider = .init(name: .duckduckgo, locked: false),
                                                totalCredentialsCount: Int = 0,
                                                file: StaticString = #filePath,
                                                line: UInt = #line) -> AutofillUserScript.RequestAvailableInputTypesResponse? {
        let userScriptMessage = WKScriptMessage.mock(name: "getAvailableInputTypes", body: "")
        let vaultDelegate = MockSecureVaultDelegate()
        userScript.vaultDelegate = vaultDelegate

        var decodedResponse: AutofillUserScript.RequestAvailableInputTypesResponse?

        userScript.getAvailableInputTypes(userScriptMessage) { response in
            guard let responseData = response?.data(using: .utf8) else {
                XCTFail("Failed to encode JSON data", file: file, line: line)
                return
            }
            guard let decoded = try? JSONDecoder().decode(AutofillUserScript.RequestAvailableInputTypesResponse.self, from: responseData) else {
                XCTFail("Failed to decode JSON from data", file: file, line: line)
                return
            }
            decodedResponse = decoded
        }

        vaultDelegate.didRequestAutoFillInitDataForDomainCompletionHandler?(credentialsList, [], [], credentialsProvider, totalCredentialsCount)

        return decodedResponse
    }

    private func runGetAvailableInputsAndCredentialsImportFlow(userScript: AutofillUserScript, vaultDelegate: MockSecureVaultDelegate, passwordImportDelegate: MockAutofillPasswordImportDelegate) {
        let userScriptMessage = WKScriptMessage.mock(name: "getAvailableInputTypes", body: "")
        userScript.vaultDelegate = vaultDelegate
        userScript.passwordImportDelegate = passwordImportDelegate

        userScript.getAvailableInputTypes(userScriptMessage) { _ in }
        userScript.startCredentialsImportFlow(WKScriptMessage.mock()) { _ in }
        passwordImportDelegate.autofillUserScriptDidRequestPasswordImportFlowCompletion?()
    }

    private func createListOfCredentials(withPassword password: Data?) -> [SecureVaultModels.WebsiteCredentials] {
        var credentialsList = [SecureVaultModels.WebsiteCredentials]()
        for i in 0...10 {
            let account = SecureVaultModels.WebsiteAccount(id: "id\(i)", username: "username\(i)", domain: "domain.com", created: Date(), lastUpdated: Date())
            let credentials = SecureVaultModels.WebsiteCredentials(account: account, password: password)
            credentialsList.append(credentials)
        }
        return credentialsList
    }
}

class MockAutofillUserScriptSourceProvider: AutofillUserScriptSourceProvider {
    var source: String = ""
}

class MockAutofillPasswordImportDelegate: AutofillPasswordImportDelegate {

    var stubAutofillUserScriptShouldShowPasswordImportDialog = false
    func autofillUserScriptShouldShowPasswordImportDialog(domain: String, credentials: [BrowserServicesKit.SecureVaultModels.WebsiteCredentials], credentialsProvider: BrowserServicesKit.SecureVaultModels.CredentialsProvider, totalCredentialsCount: Int) -> Bool {
        return stubAutofillUserScriptShouldShowPasswordImportDialog
    }

    func autofillUserScriptShouldDisplayOverlay(_ serializedInputContext: String, for domain: String) -> Bool {
        return false
    }

    func autofillUserScriptDidRequestPermanentCredentialsImportPromptDismissal() {
    }

    var serializedInputContext: String?
    func autofillUserScriptWillDisplayOverlay(_ serializedInputContext: String) {
        self.serializedInputContext = serializedInputContext
    }

    var autofillUserScriptDidRequestPasswordImportFlowCompletion: (() -> Void)?
    func autofillUserScriptDidRequestPasswordImportFlow(_ completion: @escaping () -> Void) {
        autofillUserScriptDidRequestPasswordImportFlowCompletion = completion
    }

    var didCallDidFinishImport: Bool = false
    func autofillUserScriptDidFinishImportWithImportedCredentialForCurrentDomain() {
        didCallDidFinishImport = true
    }
}

class MockAutofillPasswordManagerPromoDelegate: AutofillPasswordManagerPromoDelegate {

    enum Call: Equatable {
        case open
        case dismiss
    }

    var promo: AutofillUserScript.PasswordManagerPromo?
    private(set) var calls: [Call] = []

    func autofillUserScriptPasswordManagerPromo(_: AutofillUserScript) -> AutofillUserScript.PasswordManagerPromo? {
        promo
    }

    func autofillUserScriptDidOpenPasswordManagerPromo(_: AutofillUserScript) {
        calls.append(.open)
    }

    func autofillUserScriptDidDismissPasswordManagerPromo(_: AutofillUserScript) {
        calls.append(.dismiss)
    }
}
