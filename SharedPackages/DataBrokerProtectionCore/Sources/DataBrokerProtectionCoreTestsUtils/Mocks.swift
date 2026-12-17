//
//  Mocks.swift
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

import BrowserServicesKit
import PrivacyConfig
import Combine
import Common
import Foundation
import GRDB
import SecureStorage
import WideEvent
import TrackerRadarKit
import WebKit

@testable import DataBrokerProtectionCore

// swiftlint:disable force_try
// swiftlint:disable identifier_name
// swiftlint:disable large_tuple

public extension BrokerProfileQueryData {

    static func mock(with steps: [Step] = [Step](),
                     dataBrokerName: String = "test",
                     url: String = "test.com",
                     parentURL: String? = nil,
                     optOutUrl: String? = nil,
                     lastRunDate: Date? = nil,
                     preferredRunDate: Date? = nil,
                     extractedProfile: ExtractedProfile? = nil,
                     scanHistoryEvents: [HistoryEvent] = [HistoryEvent](),
                     mirrorSites: [MirrorSite] = [MirrorSite](),
                     deprecated: Bool = false,
                     optOutJobData: [OptOutJobData]? = nil,
                     dataBrokerRemovedAt: Date? = nil) -> BrokerProfileQueryData {
        let dataBroker = DataBroker(
            name: dataBrokerName,
            url: url,
            steps: steps,
            version: "1.0.0",
            schedulingConfig: DataBrokerScheduleConfig.mock,
            parent: parentURL,
            mirrorSites: mirrorSites,
            optOutUrl: optOutUrl ?? "",
            eTag: "",
            removedAt: dataBrokerRemovedAt
        )

        return BrokerProfileQueryData(
            dataBroker: dataBroker,
            profileQuery: ProfileQuery(firstName: "John", lastName: "Doe", city: "Miami", state: "FL", birthYear: 50, deprecated: deprecated),
            scanJobData: ScanJobData(brokerId: 1,
                                     profileQueryId: 1,
                                     preferredRunDate: preferredRunDate,
                                     historyEvents: scanHistoryEvents,
                                     lastRunDate: lastRunDate),
            optOutJobData: optOutJobData ?? (extractedProfile != nil ? [.mock(with: extractedProfile!)] : [OptOutJobData]())
        )
    }

    static var queryDataWithMultipleSuccessfulOptOutRequestsIn24Hours: [BrokerProfileQueryData] {
        let optOutJobDataParams: [(Int64, Int64, Int, Int, Int)] = [
            (1, 1, 24, 23, 25)
        ]
        return [createQueryData(brokerId: 1, optOutJobDataParams: optOutJobDataParams)]
    }

    static var queryDataTwoBrokers50PercentSuccessEach: [BrokerProfileQueryData] {
        let broker1OptOutJobDataParams: [(Int64, Int64, Int, Int, Int)] = [
            (1, 1, 24, 23, 25),
            (2, 2, 24, 0, 25)
        ]

        let broker2OptOutJobDataParams: [(Int64, Int64, Int, Int, Int)] = [
            (3, 3, 24, 23, 25),
            (4, 4, 24, 0, 25)
        ]

        let broker1Data = createQueryData(brokerId: 1, optOutJobDataParams: broker1OptOutJobDataParams)
        let broker2Data = createQueryData(brokerId: 2, optOutJobDataParams: broker2OptOutJobDataParams)

        return [broker1Data, broker2Data]
    }

    static var queryDataWithNoOptOutsInDateRange: [BrokerProfileQueryData] {
        let optOutJobDataParams: [(Int64, Int64, Int, Int, Int)] = [
            (1, 1, 48, 47, 49)
        ]
        return [createQueryData(brokerId: 1, optOutJobDataParams: optOutJobDataParams)]
    }

    static var queryDataMultipleBrokersVaryingSuccessRates: [BrokerProfileQueryData] {
        let broker1OptOutJobDataParams: [(Int64, Int64, Int, Int, Int)] = [
            (1, 1, 24, 23, 25),
            (2, 2, 24, 23, 25),
            (3, 3, 24, 23, 25),
            (4, 4, 24, 0, 25)
        ]

        let broker2OptOutJobDataParams: [(Int64, Int64, Int, Int, Int)] = [
            (5, 5, 24, 23, 25),
            (6, 6, 24, 0, 25)
        ]

        let broker3OptOutJobDataParams: [(Int64, Int64, Int, Int, Int)] = [
            (7, 7, 24, 23, 25)
        ]

        let broker1Data = createQueryData(brokerId: 1, optOutJobDataParams: broker1OptOutJobDataParams)
        let broker2Data = createQueryData(brokerId: 2, optOutJobDataParams: broker2OptOutJobDataParams)
        let broker3Data = createQueryData(brokerId: 3, optOutJobDataParams: broker3OptOutJobDataParams)

        return [broker1Data, broker2Data, broker3Data]
    }

    static func createOptOutJobData(extractedProfileId: Int64, brokerId: Int64, profileQueryId: Int64, preferredRunDate: Date?) -> OptOutJobData {

        let extractedProfile = ExtractedProfile(id: extractedProfileId)

        return OptOutJobData(brokerId: brokerId, profileQueryId: profileQueryId, createdDate: Date(), preferredRunDate: preferredRunDate, historyEvents: [], attemptCount: 0, extractedProfile: extractedProfile)
    }

    static func createOptOutJobData(extractedProfileId: Int64, brokerId: Int64, profileQueryId: Int64, startEventHoursAgo: Int, requestEventHoursAgo: Int, jobCreatedHoursAgo: Int) -> OptOutJobData {

        let extractedProfile = ExtractedProfile(id: extractedProfileId)

        let startedEvent = optOutEvent(extractedProfileId: extractedProfileId, brokerId: brokerId, profileQueryId: profileQueryId, type: .optOutStarted, date: .nowMinus(hours: startEventHoursAgo))

        if requestEventHoursAgo != 0 {
            let requestedEvent = optOutEvent(extractedProfileId: extractedProfileId, brokerId: brokerId, profileQueryId: profileQueryId, type: .optOutRequested, date: .nowMinus(hours: requestEventHoursAgo))

            return OptOutJobData(brokerId: brokerId, profileQueryId: profileQueryId, createdDate: .nowMinus(hours: jobCreatedHoursAgo), historyEvents: [startedEvent, requestedEvent], attemptCount: 0, extractedProfile: extractedProfile)
        } else {
            return OptOutJobData(brokerId: brokerId, profileQueryId: profileQueryId, createdDate: .nowMinus(hours: jobCreatedHoursAgo), historyEvents: [startedEvent], attemptCount: 0, extractedProfile: extractedProfile)
        }
    }

    static func createQueryData(brokerId: Int64, optOutJobDataParams: [(extractedProfileId: Int64, profileQueryId: Int64, startEventHoursAgo: Int, requestEventHoursAgo: Int, jobCreatedHoursAgo: Int)]) -> BrokerProfileQueryData {

        let optOutJobDataList = optOutJobDataParams.map { params in
            createOptOutJobData(extractedProfileId: params.extractedProfileId, brokerId: brokerId, profileQueryId: params.profileQueryId, startEventHoursAgo: params.startEventHoursAgo, requestEventHoursAgo: params.requestEventHoursAgo, jobCreatedHoursAgo: params.jobCreatedHoursAgo)
        }

        return BrokerProfileQueryData(dataBroker: .mock(withId: brokerId), profileQuery: .mock, scanJobData: .mock(withBrokerId: brokerId), optOutJobData: optOutJobDataList)
    }

    static func optOutEvent(extractedProfileId: Int64, brokerId: Int64, profileQueryId: Int64, type: HistoryEvent.EventType, date: Date) -> HistoryEvent {
        HistoryEvent(extractedProfileId: extractedProfileId, brokerId: brokerId, profileQueryId: profileQueryId, type: type, date: date)
    }
}

public extension HistoryEvent {
    static func mockScanEvent(with date: Date) -> HistoryEvent {
        HistoryEvent(brokerId: 1, profileQueryId: 1, type: .scanStarted, date: date)
    }

    static func mock(type: EventType, date: Date = Date()) -> HistoryEvent {
        HistoryEvent(brokerId: 1, profileQueryId: 1, type: type, date: date)
    }
}

public extension DataBrokerScheduleConfig {
    static var mock: DataBrokerScheduleConfig {
        DataBrokerScheduleConfig(retryError: 1, confirmOptOutScan: 2, maintenanceScan: 3, maxAttempts: -1)
    }
}

public final class InternalUserDeciderStoreMock: InternalUserStoring {
    public var isInternalUser: Bool = false
}

public extension PrivacyConfigurationManagingMock {
    static let builtInBundleSigningKeyIDs = (BrokerBundleSigningKeys.builtIn.production + BrokerBundleSigningKeys.builtIn.staging)
        .compactMap { BrokerBundleSigningKey(base64SPKI: $0)?.id }

    func setRevokedBundleSigningKeyIDs(_ keyIDs: [String]) {
        (privacyConfig as? PrivacyConfigurationMock)?.featureSettings[.dbp] = ["revokedBundleSigningKeys": keyIDs]
    }
}

public final class PrivacyConfigurationManagingMock: PrivacyConfigurationManaging {
    public var userUnprotectedDomainsPublisher: AnyPublisher<Void, Never> {
        Empty(completeImmediately: false).eraseToAnyPublisher()
    }

    public var currentConfig: Data = Data()

    public var updatesPublisher: AnyPublisher<Void, Never> = .init(Just(()))

    public var privacyConfig: PrivacyConfiguration = PrivacyConfigurationMock()

    public var internalUserDecider: InternalUserDecider = DefaultInternalUserDecider(store: InternalUserDeciderStoreMock())

    public init() {}

    public func reload(etag: String?, data: Data?) -> PrivacyConfigurationManager.ReloadResult {
        .downloaded
    }
}

public final class PrivacyConfigurationMock: PrivacyConfiguration {
    public init() {}

    public var subfeatureSettings: String?
    public var identifier: String = "mock"
    public var version: String? = "123456789"

    public var userUnprotectedDomains = [String]()

    public var tempUnprotectedDomains = [String]()

    public var trackerAllowlist = PrivacyConfigurationData.TrackerAllowlist(entries: [String: [PrivacyConfigurationData.TrackerAllowlist.Entry]](), state: "mock")

    public var isSubfeatureEnabledCheck: ((any PrivacySubfeature) -> Bool)?
    public var featureSettings: [PrivacyFeature: PrivacyConfigurationData.PrivacyFeature.FeatureSettings] = [:]

    public func isSubfeatureEnabled(_ subfeature: any PrivacySubfeature, versionProvider: AppVersionProvider, randomizer: (Range<Double>) -> Double, defaultValue: Bool) -> Bool {
        return isSubfeatureEnabledCheck?(subfeature) ?? false
    }

    public func isEnabled(featureKey: PrivacyFeature, versionProvider: AppVersionProvider, defaultValue: Bool) -> Bool {
        false
    }

    public func stateFor(featureKey: PrivacyFeature, versionProvider: AppVersionProvider) -> PrivacyConfigurationFeatureState {
        .disabled(.disabledInConfig)
    }

    public func stateFor(_ subfeature: any PrivacySubfeature, versionProvider: AppVersionProvider, randomizer: (Range<Double>) -> Double) -> PrivacyConfigurationFeatureState {
        .disabled(.disabledInConfig)
    }

    public func exceptionsList(forFeature featureKey: PrivacyFeature) -> [String] {
        [String]()
    }

    public func isFeature(_ feature: PrivacyFeature, enabledForDomain: String?) -> Bool {
        false
    }

    public func isProtected(domain: String?) -> Bool {
        false
    }

    public func isUserUnprotected(domain: String?) -> Bool {
        false
    }

    public func isTempUnprotected(domain: String?) -> Bool {
        false
    }

    public func isInExceptionList(domain: String?, forFeature featureKey: PrivacyFeature) -> Bool {
        false
    }

    public func settings(for feature: PrivacyFeature) -> PrivacyConfigurationData.PrivacyFeature.FeatureSettings {
        featureSettings[feature] ?? [:]
    }

    public func settings(for subfeature: any PrivacySubfeature) -> PrivacyConfigurationData.PrivacyFeature.SubfeatureSettings? {
        return subfeatureSettings
    }

    public func allSubfeatureSettings(for feature: PrivacyFeature) -> [SubfeatureID: PrivacyConfigurationData.PrivacyFeature.SubfeatureSettings] {
        [:]
    }

    public func userEnabledProtection(forDomain: String) {

    }

    public func userDisabledProtection(forDomain: String) {

    }

    public func stateFor(subfeatureID: SubfeatureID, parentFeatureID: ParentFeatureID, versionProvider: AppVersionProvider, randomizer: (Range<Double>) -> Double) -> PrivacyConfigurationFeatureState {
        return .disabled(.disabledInConfig)
    }

    public func cohorts(for subfeature: any PrivacySubfeature) -> [PrivacyConfigurationData.Cohort]? {
        return nil
    }

    public func cohorts(subfeatureID: SubfeatureID, parentFeatureID: ParentFeatureID) -> [PrivacyConfigurationData.Cohort]? {
        return nil
    }
}

public final class VPNBypassServiceProviderMock: VPNBypassServiceProvider {
    public var isSupported: Bool = false
    public var isEnabled: Bool = false
    public var bypassStatus: VPNBypassStatus = .off
    public var isOnboardingShown: Bool = false

    public init() {}

    public func applyVPNBypass(_ bypass: Bool) {
        // Mock implementation - no-op
    }
}

public extension ContentScopeProperties {
    static var mock: ContentScopeProperties {
        ContentScopeProperties(
            gpcEnabled: false,
            sessionKey: "sessionKey",
            messageSecret: "messageSecret",
            featureToggles: ContentScopeFeatureToggles.mock
        )
    }
}

public extension ContentScopeFeatureToggles {

    static var mock: ContentScopeFeatureToggles {
        ContentScopeFeatureToggles(
            emailProtection: false,
            emailProtectionIncontextSignup: false,
            credentialsAutofill: false,
            identitiesAutofill: false,
            creditCardsAutofill: false,
            credentialsSaving: false,
            passwordGeneration: false,
            inlineIconCredentials: false,
            thirdPartyCredentialsProvider: false,
            unknownUsernameCategorization: false,
            partialFormSaves: false,
            passwordVariantCategorization: false,
            inputFocusApi: false,
            autocompleteAttributeSupport: false
        )
    }
}

@MainActor
public final class WebViewHandlerMock: NSObject, WebViewHandler {
    public var wasInitializeWebViewCalled = false
    public var wasLoadCalledWithURL: URL?
    public var wasWaitForWebViewLoadCalled = false
    public var wasFinishCalled = false
    public var finishCallCount = 0
    public var finishHandler: (() -> Void)?
    public var executeCallCount = 0
    public var executeHandler: (() -> Void)?
    public var initializeWebViewHandler: (() async -> Void)?
    public var wasExecuteCalledForUserData = false
    public var wasExecuteCalledForSolveCaptcha = false
    public var wasExecuteJavascriptCalled = false
    public var wasSetCookiesCalled = false
    public var errorStatusCodeToThrow: Int?

    public func initializeWebView(showWebView: Bool) async {
        wasInitializeWebViewCalled = true
        await initializeWebViewHandler?()
    }

    public func load(url: URL) async throws {
        wasLoadCalledWithURL = url

        guard let statusCode = errorStatusCodeToThrow else { return }
        throw DataBrokerProtectionError.httpError(code: statusCode)
    }

    public func waitForWebViewLoad() async throws {
        wasWaitForWebViewLoadCalled = true
    }

    public func finish() async {
        wasFinishCalled = true
        finishCallCount += 1
        finishHandler?()
    }

    public func execute(action: Action, ofType stepType: StepType?, data: CCFRequestData) async {
        executeCallCount += 1
        executeHandler?()

        switch data {
        case .solveCaptcha:
            wasExecuteCalledForSolveCaptcha = true
            wasExecuteCalledForUserData = false
        case .userData:
            wasExecuteCalledForUserData = true
            wasExecuteCalledForSolveCaptcha = false
        }
    }

    public func evaluateJavaScript(_ javaScript: String) async throws {
        wasExecuteJavascriptCalled = true
    }

    public func takeSnaphost(path: String, fileName: String) async throws {

    }

    public func saveHTML(path: String, fileName: String) async throws {

    }

    public func setCookies(_ cookies: [HTTPCookie]) async {
        wasSetCookiesCalled = true
    }

    public func reset() {
        wasInitializeWebViewCalled = false
        wasLoadCalledWithURL = nil
        wasWaitForWebViewLoadCalled = false
        wasFinishCalled = false
        finishCallCount = 0
        finishHandler = nil
        executeCallCount = 0
        executeHandler = nil
        initializeWebViewHandler = nil
        wasExecuteCalledForSolveCaptcha = false
        wasExecuteJavascriptCalled = false
        wasExecuteCalledForUserData = false
        wasSetCookiesCalled = false
    }
}

public final class MockCookieHandler: CookieHandler {
    public var cookiesToReturn: [HTTPCookie]?

    public init() {}

    public func getAllCookiesFromDomain(_ url: URL) async -> [HTTPCookie]? {
        return cookiesToReturn
    }

    public func clear() {
        cookiesToReturn = nil
    }
}

public final class EmailServiceMock: EmailServiceProtocol {

    public var shouldThrow: Bool = false

    public init() {}

    public func getEmail(dataBrokerURL: String, attemptId: UUID) async throws -> EmailData {
        if shouldThrow {
            throw DataBrokerProtectionError.emailError(nil)
        }

        return EmailData(pattern: nil, emailAddress: "test@duck.com")
    }

    public func getConfirmationLink(from email: String, numberOfRetries: Int, pollingInterval: TimeInterval, attemptId: UUID, shouldRunNextStep: @escaping () -> Bool) async throws -> URL {
        if shouldThrow {
            throw DataBrokerProtectionError.emailError(nil)
        }

        return URL(string: "https://www.duckduckgo.com")!
    }

    public func reset() {
        shouldThrow = false
    }
}

public final class MockEmailConfirmationDataServiceProvider: EmailConfirmationDataServiceProvider {

    public var shouldThrow: Bool = false
    public private(set) var getEmailAndSaveCallCount: Int = 0
    public private(set) var getEmailCallCount: Int = 0
    public private(set) var lastExtractedProfileIdPassed: Int64?

    public var getEmailDataReturnValue: ExtractedEmailData = [:]
    /// Set to a non-nil `EmailError` to have `getEmailData` throw that specific error regardless
    /// of `shouldThrow`. Lets tests exercise timeout / backend-error branches independently.
    public var getEmailDataThrowError: EmailError?
    public private(set) var getEmailDataCallCount: Int = 0
    public private(set) var lastGetEmailDataEmail: String?
    public private(set) var lastGetEmailDataPollingInterval: TimeInterval?
    public private(set) var lastGetEmailDataTotalTimeout: TimeInterval?
    public private(set) var lastGetEmailDataExtract: [String]?

    public init() {}

    public func getEmailAndOptionallySaveToDatabase(dataBrokerId: Int64?,
                                                    dataBrokerURL: String,
                                                    profileQueryId: Int64?,
                                                    extractedProfileId: Int64?,
                                                    attemptId: UUID) async throws -> EmailData {
        getEmailAndSaveCallCount += 1
        lastExtractedProfileIdPassed = extractedProfileId
        if shouldThrow {
            throw DataBrokerProtectionError.emailError(nil)
        }
        return EmailData(pattern: nil, emailAddress: "test@duck.com")
    }

    public func getEmail(dataBrokerURL: String, attemptId: UUID) async throws -> EmailData {
        getEmailCallCount += 1
        if shouldThrow {
            throw DataBrokerProtectionError.emailError(nil)
        }
        return EmailData(pattern: nil, emailAddress: "test@duck.com")
    }

    public func getConfirmationLink(from email: String,
                                    numberOfRetries: Int,
                                    pollingInterval: TimeInterval,
                                    attemptId: UUID,
                                    shouldRunNextStep: @escaping () -> Bool) async throws -> URL {
        if shouldThrow {
            throw DataBrokerProtectionError.emailError(nil)
        }
        return URL(string: "https://www.duckduckgo.com")!
    }

    public func checkForEmailConfirmationData() async throws {
        if shouldThrow {
            throw DataBrokerProtectionError.emailError(nil)
        }
    }

    public func getEmailData(email: String,
                             attemptId: UUID,
                             pollingInterval: TimeInterval,
                             totalTimeout: TimeInterval,
                             extract: [String],
                             shouldRunNextStep: @escaping () -> Bool) async throws -> ExtractedEmailData {
        getEmailDataCallCount += 1
        lastGetEmailDataEmail = email
        lastGetEmailDataPollingInterval = pollingInterval
        lastGetEmailDataTotalTimeout = totalTimeout
        lastGetEmailDataExtract = extract

        if let error = getEmailDataThrowError {
            throw error
        }
        if shouldThrow {
            throw EmailError.cantFindEmail
        }
        return getEmailDataReturnValue
    }

    public func reset() {
        shouldThrow = false
        getEmailAndSaveCallCount = 0
        getEmailCallCount = 0
        lastExtractedProfileIdPassed = nil
        getEmailDataReturnValue = [:]
        getEmailDataThrowError = nil
        getEmailDataCallCount = 0
        lastGetEmailDataEmail = nil
        lastGetEmailDataPollingInterval = nil
        lastGetEmailDataTotalTimeout = nil
        lastGetEmailDataExtract = nil
    }
}

public final class CaptchaServiceMock: CaptchaServiceProtocol {

    public var wasSubmitCaptchaInformationCalled = false
    public var wasSubmitCaptchaToBeResolvedCalled = false
    public var shouldThrow = false

    public init() {}

    public func submitCaptchaInformation(_ captchaInfo: GetCaptchaInfoResponse,
                                         dataBrokerURL: String,
                                         dataBrokerVersion: String,
                                         retries: Int,
                                         pollingInterval: TimeInterval,
                                         attemptId: UUID,
                                         shouldRunNextStep: @escaping () -> Bool) async throws -> CaptchaTransactionId {
        if shouldThrow {
            throw CaptchaServiceError.errorWhenSubmittingCaptcha
        }

        wasSubmitCaptchaInformationCalled = true

        return "transactionID"
    }

    public func submitCaptchaToBeResolved(for transactionID: CaptchaTransactionId,
                                          dataBrokerURL: String,
                                          dataBrokerVersion: String,
                                          retries: Int,
                                          pollingInterval: TimeInterval,
                                          attemptId: UUID,
                                          shouldRunNextStep: @escaping () -> Bool) async throws -> CaptchaResolveData {
        if shouldThrow {
            throw CaptchaServiceError.errorWhenFetchingCaptchaResult
        }

        wasSubmitCaptchaToBeResolvedCalled = true

        return CaptchaResolveData()
    }

    public func reset() {
        wasSubmitCaptchaInformationCalled = false
        wasSubmitCaptchaToBeResolvedCalled = false
    }
}

public final class BrokerUpdaterRepositoryMock: BrokerUpdaterRepository {
    public var wasSaveLatestAppVersionCheckCalled = false
    public var lastCheckedVersion: String?

    public init() {}

    public func saveLatestAppVersionCheck(version: String) {
        wasSaveLatestAppVersionCheckCalled = true
    }

    public func getLastCheckedVersion() -> String? {
        return lastCheckedVersion
    }

    public func reset() {
        wasSaveLatestAppVersionCheckCalled = false
        lastCheckedVersion = nil
    }
}

public final class ResourcesRepositoryMock: ResourcesRepository {
    public var wasFetchBrokerFromResourcesFilesCalled = false
    public var brokerResourcesList: [BrokerResource]?
    public var shouldThrowOnFetch = false

    public init() {}

    public func fetchBrokerResourcesFromFiles() throws -> [BrokerResource]? {
        wasFetchBrokerFromResourcesFilesCalled = true
        if shouldThrowOnFetch {
            throw DataBrokerProtectionError.unknown("Mock fetch error")
        }
        return brokerResourcesList
    }

    public func reset() {
        wasFetchBrokerFromResourcesFilesCalled = false
        shouldThrowOnFetch = false
        brokerResourcesList?.removeAll()
        brokerResourcesList = nil
    }
}

public final class EmptySecureStorageKeyStoreProviderMock: SecureStorageKeyStoreProvider {
    public var generatedPasswordEntryName: String = ""

    public var l1KeyEntryName: String = ""

    public var l2KeyEntryName: String = ""

    public var keychainServiceName: String = ""

    public init() {}

    public func attributesForEntry(named: String, serviceName: String) -> [String: Any] {
        return [String: Any]()
    }
}

public final class EmptySecureStorageCryptoProviderMock: SecureStorageCryptoProvider {
    public var passwordSalt: Data = Data()

    public var keychainServiceName: String = ""

    public var keychainAccountName: String = ""

    public init() {}
}

public final class SecureStorageDatabaseProviderMock: SecureStorageDatabaseProvider {
    public let db: DatabaseWriter

    public init() throws {
        do {
            self.db = try DatabaseQueue()
        } catch {
            throw DataBrokerProtectionError.unknown("")
        }
    }
}

public final class DataBrokerProtectionSecureVaultMock: DataBrokerProtectionSecureVault {
    public var shouldReturnOldVersionBroker = false
    public var shouldReturnNewVersionBroker = false
    public var shouldThrowOnUpdate = false
    public var wasBrokerUpdateCalled = false
    public var wasBrokerSavedCalled = false
    public var wasUpdateProfileQueryCalled = false
    public var wasDeleteProfileQueryCalled = false
    public var wasSaveProfileQueryCalled = false
    public var profile: DataBrokerProtectionProfile?
    public var profileQueries = [ProfileQuery]()
    public var brokers = [DataBroker]()
    public var scanJobData = [ScanJobData]()
    public var optOutJobData = [OptOutJobData]()
    public var lastPreferredRunDateOnScan: Date?
    public var lastPreferredRunDateOnOptOut: Date?
    public var lastSavedBrokerResource: BrokerResource?
    public var lastUpdatedBrokerResource: BrokerResource?
    public var brokerFixturesBundle: Bundle?
    public var wasUpdatedPreferredRunDateCalled = false

    public var wasDeleteOptOutEmailConfirmationCalled = false
    public var lastDeletedEmailConfirmationProfileQueryId: Int64?
    public var lastDeletedEmailConfirmationBrokerId: Int64?
    public var lastDeletedEmailConfirmationExtractedProfileId: Int64?
    public var wasIncrementAttemptCountCalled = false
    public var incrementAttemptCountCallCount = 0
    public var incrementShouldThrow = false

    public typealias DatabaseProvider = SecureStorageDatabaseProviderMock

    required public init(providers: SecureStorageProviders<SecureStorageDatabaseProviderMock>) {
    }

    public func reset() {
        shouldReturnOldVersionBroker = false
        shouldReturnNewVersionBroker = false
        shouldThrowOnUpdate = false
        wasBrokerUpdateCalled = false
        wasBrokerSavedCalled = false
        wasUpdateProfileQueryCalled = false
        wasDeleteProfileQueryCalled = false
        wasSaveProfileQueryCalled = false
        profile = nil
        profileQueries.removeAll()
        brokers.removeAll()
        scanJobData.removeAll()
        optOutJobData.removeAll()
        lastPreferredRunDateOnScan = nil
        lastPreferredRunDateOnOptOut = nil
        lastSavedBrokerResource = nil
        lastUpdatedBrokerResource = nil
        brokerFixturesBundle = nil
        wasUpdatedPreferredRunDateCalled = false
    }

    public func save(profile: DataBrokerProtectionProfile) throws -> Int64 {
        return 1
    }

    public func fetchProfile(with id: Int64) throws -> DataBrokerProtectionProfile? {
        profile
    }

    public func deleteProfileData() throws {
        return
    }

    public func save(brokerResource: BrokerResource) throws -> Int64 {
        wasBrokerSavedCalled = true
        lastSavedBrokerResource = brokerResource
        return 1
    }

    public func update(_ brokerResource: BrokerResource, with id: Int64) throws {
        wasBrokerUpdateCalled = true
        lastUpdatedBrokerResource = brokerResource
        if shouldThrowOnUpdate {
            throw DataBrokerProtectionError.unknown("Mock update error")
        }
    }

    public func fetchBroker(with id: Int64) throws -> DataBroker? {
        return nil
    }

    public func fetchBroker(with name: String) throws -> DataBroker? {
        if shouldReturnOldVersionBroker {
            return .init(id: 1,
                         name: "Broker",
                         url: "broker.com",
                         steps: [Step](),
                         version: "1.0.0",
                         schedulingConfig: .mock,
                         optOutUrl: "", eTag: "",
                         removedAt: nil)
        } else if shouldReturnNewVersionBroker {
            return .init(id: 1,
                         name: "Broker",
                         url: "broker.com",
                         steps: [Step](),
                         version: "1.0.1",
                         schedulingConfig: .mock,
                         optOutUrl: "",
                         eTag: "",
                         removedAt: nil)
        }

        return brokers.first { $0.url == name }
    }

    public func fetchAllBrokers() throws -> [DataBroker] {
        return brokers
    }

    public func resetBrokerVersionsAndETags() throws {
        brokers = brokers.map {
            DataBroker(id: $0.id,
                       name: $0.name,
                       url: $0.url,
                       steps: $0.steps,
                       version: "0",
                       schedulingConfig: $0.schedulingConfig,
                       parent: $0.parent,
                       mirrorSites: $0.mirrorSites,
                       optOutUrl: $0.optOutUrl,
                       eTag: "",
                       removedAt: $0.removedAt)
        }
    }

    public func fetchAllBrokerResources() throws -> [BrokerResource] {
        let fileManager = MockFileManager(
            fixtureBundle: brokerFixturesBundle,
            fixtureFileNames: [
            "valid-broker",
            "valid-broker-1.0.1",
            "valid-broker-removed-1.0.1"
        ])
        fileManager.hasUnzippedContent = true
        let fileURLs = try fileManager.contentsOfDirectory(at: URL(string: "http://example.com")!, includingPropertiesForKeys: nil)

        return try fileURLs.map(DataBroker.initFromResource(_:))
    }

    public func fetchAllNonRemovedBrokers() throws -> [DataBroker] {
        return brokers.filter { !$0.isRemoved }
    }

    public func save(profileQuery: ProfileQuery, profileId: Int64) throws -> Int64 {
        wasSaveProfileQueryCalled = true
        return 1
    }

    public func fetchProfileQuery(with id: Int64) throws -> ProfileQuery? {
        return nil
    }

    public func fetchAllProfileQueries(for profileId: Int64) throws -> [ProfileQuery] {
        return profileQueries
    }

    public func save(brokerId: Int64, profileQueryId: Int64, lastRunDate: Date?, preferredRunDate: Date?) throws {
        lastPreferredRunDateOnScan = preferredRunDate
    }

    public func updatePreferredRunDate(_ date: Date?, brokerId: Int64, profileQueryId: Int64) throws {
    }

    public func updateLastRunDate(_ date: Date?, brokerId: Int64, profileQueryId: Int64) throws {
    }

    public func updateSubmittedSuccessfullyDate(_ date: Date?, forBrokerId brokerId: Int64, profileQueryId: Int64, extractedProfileId: Int64) throws {
    }

    public func updateSevenDaysConfirmationPixelFired(_ pixelFired: Bool, forBrokerId brokerId: Int64, profileQueryId: Int64, extractedProfileId: Int64) throws {
    }

    public func updateFourteenDaysConfirmationPixelFired(_ pixelFired: Bool, forBrokerId brokerId: Int64, profileQueryId: Int64, extractedProfileId: Int64) throws {
    }

    public func updateTwentyOneDaysConfirmationPixelFired(_ pixelFired: Bool, forBrokerId brokerId: Int64, profileQueryId: Int64, extractedProfileId: Int64) throws {

    }

    public func updateFortyTwoDaysConfirmationPixelFired(_ pixelFired: Bool, forBrokerId brokerId: Int64, profileQueryId: Int64, extractedProfileId: Int64) throws {

    }

    public func fetchScan(brokerId: Int64, profileQueryId: Int64) throws -> ScanJobData? {
        scanJobData.first
    }

    public func fetchAllScans() throws -> [ScanJobData] {
        return scanJobData
    }

    public func save(brokerId: Int64,
                     profileQueryId: Int64,
                     extractedProfile: ExtractedProfile,
                     createdDate: Date,
                     lastRunDate: Date?,
                     preferredRunDate: Date?,
                     attemptCount: Int64,
                     submittedSuccessfullyDate: Date?,
                     sevenDaysConfirmationPixelFired: Bool,
                     fourteenDaysConfirmationPixelFired: Bool,
                     twentyOneDaysConfirmationPixelFired: Bool,
                     fortyTwoDaysConfirmationPixelFired: Bool) throws {
    }

    public func updatePreferredRunDate(_ date: Date?, brokerId: Int64, profileQueryId: Int64, extractedProfileId: Int64) throws {
        lastPreferredRunDateOnOptOut = date
        wasUpdatedPreferredRunDateCalled = true
    }

    public func updateLastRunDate(_ date: Date?, brokerId: Int64, profileQueryId: Int64, extractedProfileId: Int64) throws {
    }

    public func updateAttemptCount(_ count: Int64, brokerId: Int64, profileQueryId: Int64, extractedProfileId: Int64) throws {
    }

    public func incrementAttemptCount(brokerId: Int64, profileQueryId: Int64, extractedProfileId: Int64) throws {
    }

    public func fetchOptOut(brokerId: Int64, profileQueryId: Int64, extractedProfileId: Int64) throws -> OptOutJobData? {
        optOutJobData.first
    }

    public func fetchOptOuts(brokerId: Int64, profileQueryId: Int64) throws -> [OptOutJobData] {
        return optOutJobData
    }

    public func fetchOptOuts(brokerId: Int64) throws -> [OptOutJobData] {
        return optOutJobData
    }

    public func fetchAllOptOuts() throws -> [OptOutJobData] {
        return optOutJobData
    }

    public func save(historyEvent: HistoryEvent, brokerId: Int64, profileQueryId: Int64) throws {
    }

    public func save(historyEvent: HistoryEvent, brokerId: Int64, profileQueryId: Int64, extractedProfileId: Int64) throws {
    }

    public func hasScanHistoryEvents() throws -> Bool {
        scanJobData.contains { !$0.historyEvents.isEmpty }
    }

    public func fetchEvents(brokerId: Int64, profileQueryId: Int64) throws -> [HistoryEvent] {
        return [HistoryEvent]()
    }

    public func save(extractedProfile: ExtractedProfile, brokerId: Int64, profileQueryId: Int64) throws -> Int64 {
        return 1
    }

    public func fetchExtractedProfile(with id: Int64) throws -> (brokerId: Int64, profileQueryId: Int64, profile: ExtractedProfile)? {
        return nil
    }

    public func fetchExtractedProfiles(for brokerId: Int64, with profileQueryId: Int64) throws -> [ExtractedProfile] {
        return [ExtractedProfile]()
    }

    public func fetchExtractedProfiles(for brokerId: Int64) throws -> [ExtractedProfile] {
        return [ExtractedProfile]()
    }

    public func updateRemovedDate(for extractedProfileId: Int64, with date: Date?) throws {
    }

    public func updateExtractedProfile(_ extractedProfile: ExtractedProfile, for extractedProfileId: Int64) throws {
    }

    public func hasMatches() throws -> Bool {
        false
    }

    public func fetchChildBrokers(for parentBroker: String) throws -> [DataBroker] {
        return [DataBroker]()
    }

    public func update(profile: DataBrokerProtectionProfile) throws -> Int64 {
        return 1
    }

    public func delete(profileQuery: ProfileQuery, profileId: Int64) throws {
        wasDeleteProfileQueryCalled = true
    }

    public func update(_ profileQuery: ProfileQuery, brokerIDs: [Int64], profileId: Int64) throws -> Int64 {
        wasUpdateProfileQueryCalled = true
        return 1
    }

    public func fetchAllAttempts() throws -> [AttemptInformation] {
        []
    }

    public func fetchAttemptInformation(for extractedProfileId: Int64) throws -> AttemptInformation? {
        return nil
    }

    public func save(extractedProfileId: Int64, attemptUUID: UUID, dataBroker: String, lastStageDate: Date, startTime: Date) throws {
    }

    public func fetchFirstEligibleJobDate(excludingScanBrokerIDs brokerIDs: [Int64], includesOptOuts: Bool) throws -> Date? {
        return nil
    }

    public func fetchOptOutEmailConfirmationsAwaitingLink() throws -> [OptOutEmailConfirmationJobData] {
        return []
    }

    public func fetchOptOutEmailConfirmationsWithLink() throws -> [OptOutEmailConfirmationJobData] {
        return []
    }

    public func fetchIdentifiersForActiveEmailConfirmations() throws -> Set<OptOutIdentifier> {
        return Set<OptOutIdentifier>()
    }

    public func updateOptOutEmailConfirmationLink(_ link: String?, emailConfirmationLinkObtainedOnBEDate: Date?, profileQueryId: Int64, brokerId: Int64, extractedProfileId: Int64) throws {
    }

    public func incrementOptOutEmailConfirmationAttemptCount(profileQueryId: Int64, brokerId: Int64, extractedProfileId: Int64) throws {
        wasIncrementAttemptCountCalled = true
        incrementAttemptCountCallCount += 1
    }

    public func save(backgroundTaskEvent: BackgroundTaskEvent) throws {
    }

    public func fetchBackgroundTaskEvents(since date: Date) throws -> [BackgroundTaskEvent] {
        return []
    }

    public func deleteBackgroundTaskEvents(olderThan date: Date) throws {
    }

    public func saveOptOutEmailConfirmation(profileQueryId: Int64,
                                            brokerId: Int64,
                                            extractedProfileId: Int64,
                                            generatedEmail: String,
                                            attemptID: String) throws {
    }

    public func deleteOptOutEmailConfirmation(profileQueryId: Int64,
                                              brokerId: Int64,
                                              extractedProfileId: Int64) throws {
        wasDeleteOptOutEmailConfirmationCalled = true
        lastDeletedEmailConfirmationProfileQueryId = profileQueryId
        lastDeletedEmailConfirmationBrokerId = brokerId
        lastDeletedEmailConfirmationExtractedProfileId = extractedProfileId
    }

    public func fetchAllOptOutEmailConfirmations() throws -> [OptOutEmailConfirmationJobData] {
        return []
    }
}

public class MockDataBrokerProtectionPixelsHandler: EventMapping<DataBrokerProtectionSharedPixels> {

    private static let queue = DispatchQueue(label: "MockDataBrokerProtectionPixelsHandler.queue")
    private static var _lastPixelsFired = [DataBrokerProtectionSharedPixels]()
    private var _firedEvents = [DataBrokerProtectionSharedPixels]()

    public static var lastPixelsFired: [DataBrokerProtectionSharedPixels] {
        get { queue.sync { _lastPixelsFired } }
        set { queue.sync { _lastPixelsFired = newValue } }
    }

    public var firedEvents: [DataBrokerProtectionSharedPixels] {
        Self.queue.sync { _firedEvents }
    }

    public var lastFiredEvent: DataBrokerProtectionSharedPixels?
    public var lastPassedParameters: [String: String]?

    public init() {
        var mockMapping: Mapping! = nil

        super.init { event, error, params, onComplete in
            mockMapping(event, error, params, onComplete)
        }

        mockMapping = { [weak self] event, _, params, _ in
            guard let self else { return }

            self.lastFiredEvent = event
            self.lastPassedParameters = params
            MockDataBrokerProtectionPixelsHandler.queue.sync {
                self._firedEvents.append(event)
                MockDataBrokerProtectionPixelsHandler._lastPixelsFired.append(event)
            }
        }
    }

    override init(mapping: @escaping EventMapping<DataBrokerProtectionSharedPixels>.Mapping) {
        fatalError("Use init()")
    }

    public func clear() {
        MockDataBrokerProtectionPixelsHandler.queue.sync {
            _firedEvents.removeAll()
            MockDataBrokerProtectionPixelsHandler._lastPixelsFired.removeAll()
        }
        lastFiredEvent = nil
        lastPassedParameters = nil
    }
}

public final class MockDatabase: DataBrokerProtectionRepository {
    public enum MockError: Error {
        case saveFailed
        case fetchFailed
    }

    public var wasSaveProfileCalled = false
    public var saveProfileCallCount = 0
    public var wasFetchProfileCalled = false
    public var wasDeleteProfileDataCalled = false
    public var wasSaveOptOutOperationCalled = false
    public var wasBrokerProfileQueryDataCalled = false
    public var wasFetchAllBrokerProfileQueryDataCalled = false
    public var wasFetchActiveBrokerProfileQueryDataCalled = false
    public var wasFetchEligibleBrokerProfileQueryDataCalled = false
    public var lastFetchEligibleIsAuthenticatedUser: Bool?
    public var wasFetchAllDataBrokersCalled = false
    public var wasUpdatedPreferredRunDateForScanCalled = false
    public var wasUpdatedPreferredRunDateForOptOutCalled = false
    public var wasUpdateLastRunDateForScanCalled = false
    public var wasUpdateLastRunDateForOptOutCalled = false
    public var wasUpdateSubmittedSuccessfullyDateForOptOutCalled = false
    public var wasUpdateSevenDaysConfirmationPixelFired = false
    public var wasUpdateFourteenDaysConfirmationPixelFired = false
    public var wasUpdateTwentyOneDaysConfirmationPixelFired = false
    public var wasUpdateFortyTwoDaysConfirmationPixelFired = false
    public var wasUpdateRemoveDateCalled = false
    public var wasAddHistoryEventCalled = false
    public var wasHasScanHistoryEventsCalled = false
    public var wasFetchLastHistoryEventCalled = false

    public var fetchAllBrokerProfileQueryDataError: Error?
    public var hasScanHistoryEventsResult: Result<Bool, Error>?
    public var lastHistoryEventToReturn: HistoryEvent?
    public var lastPreferredRunDateOnScan: Date?
    public var lastPreferredRunDateOnOptOut: Date?
    public var submittedSuccessfullyDate: Date?
    public var extractedProfileRemovedDate: Date?
    public var extractedProfilesFromBroker = [ExtractedProfile]()
    public var updatedExtractedProfiles = [(profile: ExtractedProfile, id: Int64)]()
    public var childBrokers = [DataBroker]()
    public var lastParentBrokerWhereChildSitesWhereFetched: String?
    public var lastProfileQueryIdOnScanUpdatePreferredRunDate: Int64?
    public var brokerProfileQueryDataToReturn = [BrokerProfileQueryData]()
    public var dataBrokersToReturn = [DataBroker]()
    public var profile: DataBrokerProtectionProfile?
    public var attemptInformation: AttemptInformation?
    public var attemptCount: Int64 = 0
    public var scanEvents = [HistoryEvent]()
    public var optOutEvents = [HistoryEvent]()
    public var fetchOptOutHistoryEventsError: Error?
    public var optOutToReturn: OptOutJobData?

    public var brokerToReturn: DataBroker?
    public var profileQueryToReturn: ProfileQuery?
    public var extractedProfileToReturn: ExtractedProfile?
    public var wasDeleteOptOutEmailConfirmationCalled = false
    public var lastDeletedEmailConfirmationProfileQueryId: Int64?
    public var lastDeletedEmailConfirmationBrokerId: Int64?
    public var lastDeletedEmailConfirmationExtractedProfileId: Int64?
    public var wasIncrementAttemptCountCalled = false
    public var incrementAttemptCountCallCount = 0
    public var incrementAttemptShouldThrow = false
    public var lastAddedHistoryEvent: HistoryEvent?

    public var saveResult: Result<Void, Error> = .success(())
    public var fetchProfileError: Error?
    public var addHistoryEventError: Error?
    public var updateLastRunDateError: Error?
    public var updatePreferredRunDateError: Error?
    public var updateSubmittedSuccessfullyDateError: Error?
    public var brokerProfileQueryDataError: Error?
    public var hasMatchesToReturn = false
    public var hasMatchesError: Error?

    public lazy var callsList: [Bool] = [
        wasSaveProfileCalled,
        wasFetchProfileCalled,
        wasDeleteProfileDataCalled,
        wasSaveOptOutOperationCalled,
        wasBrokerProfileQueryDataCalled,
        wasFetchAllDataBrokersCalled,
        wasFetchAllBrokerProfileQueryDataCalled,
        wasFetchActiveBrokerProfileQueryDataCalled,
        wasFetchEligibleBrokerProfileQueryDataCalled,
        wasUpdatedPreferredRunDateForScanCalled,
        wasUpdatedPreferredRunDateForOptOutCalled,
        wasUpdateSubmittedSuccessfullyDateForOptOutCalled,
        wasUpdateSevenDaysConfirmationPixelFired,
        wasUpdateFourteenDaysConfirmationPixelFired,
        wasUpdateTwentyOneDaysConfirmationPixelFired,
        wasUpdateFortyTwoDaysConfirmationPixelFired,
        wasUpdateLastRunDateForScanCalled,
        wasUpdateLastRunDateForOptOutCalled,
        wasUpdateRemoveDateCalled,
        wasAddHistoryEventCalled,
        wasHasScanHistoryEventsCalled,
        wasFetchLastHistoryEventCalled]

    public var wasDatabaseCalled: Bool {
        callsList.filter { $0 }.count > 0 // If one value is true. The database was called
    }

    public init() {}

    public func save(_ profile: DataBrokerProtectionProfile) throws {
        wasSaveProfileCalled = true
        saveProfileCallCount += 1
        switch saveResult {
        case .success:
            return
        case .failure(let error):
            throw error
        }
    }

    public func fetchProfile() throws -> DataBrokerProtectionProfile? {
        wasFetchProfileCalled = true
        if let fetchProfileError {
            throw fetchProfileError
        }
        return profile
    }

    public func setFetchedProfile(_ profile: DataBrokerProtectionProfile?) {
        self.profile = profile
    }

    public func deleteProfileData() {
        wasDeleteProfileDataCalled = true
    }

    public func saveOptOutJob(optOut: OptOutJobData, extractedProfile: ExtractedProfile) throws {
        wasSaveOptOutOperationCalled = true
    }

    public func brokerProfileQueryData(for brokerId: Int64, and profileQueryId: Int64) throws -> BrokerProfileQueryData? {
        wasBrokerProfileQueryDataCalled = true

        if let brokerProfileQueryDataError {
            throw brokerProfileQueryDataError
        }

        if !brokerProfileQueryDataToReturn.isEmpty {
            return brokerProfileQueryDataToReturn.first
        }

        if let lastHistoryEventToReturn = self.lastHistoryEventToReturn {
            let scanJobData = ScanJobData(brokerId: brokerId, profileQueryId: profileQueryId, historyEvents: [lastHistoryEventToReturn])

            return BrokerProfileQueryData(dataBroker: .mock, profileQuery: .mock, scanJobData: scanJobData)
        } else {
            return nil
        }
    }

    public func fetchAllBrokerProfileQueryData(reason: BrokerProfileQueryDataFetchReason) throws -> [BrokerProfileQueryData] {
        wasFetchAllBrokerProfileQueryDataCalled = true

        if let fetchAllBrokerProfileQueryDataError {
            throw fetchAllBrokerProfileQueryDataError
        }

        return brokerProfileQueryDataToReturn
    }

    public func fetchActiveBrokerProfileQueryData() throws -> [BrokerProfileQueryData] {
        wasFetchActiveBrokerProfileQueryDataCalled = true
        if let fetchAllBrokerProfileQueryDataError {
            throw fetchAllBrokerProfileQueryDataError
        }
        return brokerProfileQueryDataToReturn.excludingRemovedBrokers
    }

    public func fetchEligibleBrokerProfileQueryData(isAuthenticatedUser: Bool) throws -> [BrokerProfileQueryData] {
        wasFetchEligibleBrokerProfileQueryDataCalled = true
        lastFetchEligibleIsAuthenticatedUser = isAuthenticatedUser
        if let fetchAllBrokerProfileQueryDataError {
            throw fetchAllBrokerProfileQueryDataError
        }
        return brokerProfileQueryDataToReturn.excludingIneligibleBrokers(isAuthenticatedUser: isAuthenticatedUser)
    }

    public var scopedProfileFetchCount = 0
    public var scopedProfileFetchHandler: ((Int64) throws -> [BrokerProfileQueryData])?

    public func fetchBrokerProfileQueryData(forBrokerId brokerId: Int64) throws -> [BrokerProfileQueryData] {
        scopedProfileFetchCount += 1
        if let scopedProfileFetchHandler { return try scopedProfileFetchHandler(brokerId) }
        if let fetchAllBrokerProfileQueryDataError {
            throw fetchAllBrokerProfileQueryDataError
        }
        return brokerProfileQueryDataToReturn.filter { $0.dataBroker.id == brokerId }
    }

    public func fetchAllDataBrokers() throws -> [DataBrokerProtectionCore.DataBroker] {
        wasFetchAllDataBrokersCalled = true

        return dataBrokersToReturn
    }

    public func fetchBroker(with id: Int64) throws -> DataBroker? {
        brokerToReturn ?? dataBrokersToReturn.first { $0.id == id }
    }

    public func fetchBroker(withURL url: String) throws -> DataBroker? {
        dataBrokersToReturn.first { $0.url == url }
    }

    public func fetchProfileQuery(with id: Int64) throws -> ProfileQuery? {
        profileQueryToReturn ?? ProfileQuery.mock
    }

    public var recordsAwaitingLink: [OptOutEmailConfirmationJobData] = []
    public var activeConfirmationIdentifiers: Set<OptOutIdentifier> = []

    public func fetchOptOutEmailConfirmationsAwaitingLink() throws -> [OptOutEmailConfirmationJobData] {
        return recordsAwaitingLink
    }

    public func fetchOptOutEmailConfirmationsWithLink() throws -> [OptOutEmailConfirmationJobData] {
        return []
    }

    public func fetchIdentifiersForActiveEmailConfirmations() throws -> Set<OptOutIdentifier> {
        return activeConfirmationIdentifiers
    }

    public func updateOptOutEmailConfirmationLink(_ link: String?,
                                                  emailConfirmationLinkObtainedOnBEDate: Date?,
                                                  profileQueryId: Int64,
                                                  brokerId: Int64,
                                                  extractedProfileId: Int64) throws {
    }

    public func incrementOptOutEmailConfirmationAttemptCount(profileQueryId: Int64,
                                                             brokerId: Int64,
                                                             extractedProfileId: Int64) throws {
        wasIncrementAttemptCountCalled = true
        incrementAttemptCountCallCount += 1
    }

    public func updatePreferredRunDate(_ date: Date?, brokerId: Int64, profileQueryId: Int64) throws {
        lastPreferredRunDateOnScan = date
        lastProfileQueryIdOnScanUpdatePreferredRunDate = profileQueryId
        wasUpdatedPreferredRunDateForScanCalled = true
        if let updatePreferredRunDateError {
            throw updatePreferredRunDateError
        }
    }

    public func updatePreferredRunDate(_ date: Date?, brokerId: Int64, profileQueryId: Int64, extractedProfileId: Int64) throws {
        lastPreferredRunDateOnOptOut = date
        wasUpdatedPreferredRunDateForOptOutCalled = true
        if let updatePreferredRunDateError {
            throw updatePreferredRunDateError
        }
    }

    public func updateAttemptCount(_ count: Int64, brokerId: Int64, profileQueryId: Int64, extractedProfileId: Int64) throws {
        attemptCount = count
    }

    public func incrementAttemptCount(brokerId: Int64, profileQueryId: Int64, extractedProfileId: Int64) throws {
        if incrementAttemptShouldThrow {
            throw MockError.saveFailed
        }
        attemptCount += 1
    }

    public func updateSubmittedSuccessfullyDate(_ date: Date?, forBrokerId brokerId: Int64, profileQueryId: Int64, extractedProfileId: Int64) throws {
        submittedSuccessfullyDate = date
        wasUpdateSubmittedSuccessfullyDateForOptOutCalled = true
        if let updateSubmittedSuccessfullyDateError {
            throw updateSubmittedSuccessfullyDateError
        }
    }

    public func updateSevenDaysConfirmationPixelFired(_ pixelFired: Bool, forBrokerId brokerId: Int64, profileQueryId: Int64, extractedProfileId: Int64) throws {
        wasUpdateSevenDaysConfirmationPixelFired = true
    }

    public func updateFourteenDaysConfirmationPixelFired(_ pixelFired: Bool, forBrokerId brokerId: Int64, profileQueryId: Int64, extractedProfileId: Int64) throws {
        wasUpdateFourteenDaysConfirmationPixelFired = true
    }

    public func updateTwentyOneDaysConfirmationPixelFired(_ pixelFired: Bool, forBrokerId brokerId: Int64, profileQueryId: Int64, extractedProfileId: Int64) throws {
        wasUpdateTwentyOneDaysConfirmationPixelFired = true
    }

    public func updateFortyTwoDaysConfirmationPixelFired(_ pixelFired: Bool, forBrokerId brokerId: Int64, profileQueryId: Int64, extractedProfileId: Int64) throws {
        wasUpdateFortyTwoDaysConfirmationPixelFired = true
    }

    public func updateLastRunDate(_ date: Date?, brokerId: Int64, profileQueryId: Int64) throws {
        wasUpdateLastRunDateForScanCalled = true
        if let updateLastRunDateError {
            throw updateLastRunDateError
        }
    }

    public func updateLastRunDate(_ date: Date?, brokerId: Int64, profileQueryId: Int64, extractedProfileId: Int64) throws {
        wasUpdateLastRunDateForOptOutCalled = true
        if let updateLastRunDateError {
            throw updateLastRunDateError
        }
    }

    public func updateRemovedDate(_ date: Date?, on extractedProfileId: Int64) throws {
        extractedProfileRemovedDate = date
        wasUpdateRemoveDateCalled = true
    }

    public func updateExtractedProfile(_ extractedProfile: ExtractedProfile, on extractedProfileId: Int64) throws {
        updatedExtractedProfiles.append((profile: extractedProfile, id: extractedProfileId))
    }

    public func add(_ historyEvent: HistoryEvent) throws {
        wasAddHistoryEventCalled = true
        lastAddedHistoryEvent = historyEvent

        if let addHistoryEventError {
            throw addHistoryEventError
        }

        if historyEvent.extractedProfileId != nil {
            optOutEvents.append(historyEvent)
        } else {
            scanEvents.append(historyEvent)
        }
    }

    public func hasScanHistoryEvents() throws -> Bool {
        wasHasScanHistoryEventsCalled = true

        if let hasScanHistoryEventsResult {
            switch hasScanHistoryEventsResult {
            case .success(let hasScanHistoryEvents):
                return hasScanHistoryEvents
            case .failure(let error):
                throw error
            }
        }

        return !scanEvents.isEmpty
    }

    public func fetchLastEvent(brokerId: Int64, profileQueryId: Int64) throws -> HistoryEvent? {
        wasFetchLastHistoryEventCalled = true
        if let event = brokerProfileQueryDataToReturn.first?.events.last {
            return event
        }
        return lastHistoryEventToReturn
    }

    public func fetchScanHistoryEvents(brokerId: Int64, profileQueryId: Int64) throws -> [HistoryEvent] {
        return scanEvents
    }

    public func fetchOptOutHistoryEvents(brokerId: Int64, profileQueryId: Int64, extractedProfileId: Int64) throws -> [HistoryEvent] {
        if let fetchOptOutHistoryEventsError {
            throw fetchOptOutHistoryEventsError
        }
        return optOutEvents
    }

    public func fetchOptOut(brokerId: Int64, profileQueryId: Int64, extractedProfileId: Int64) throws -> OptOutJobData? {
        optOutToReturn
    }

    public func hasMatches() throws -> Bool {
        if let hasMatchesError {
            throw hasMatchesError
        }

        return hasMatchesToReturn
    }

    public func matchRemovedByUser(_ matchID: Int64) throws {

    }

    public func fetchExtractedProfiles(for brokerId: Int64) throws -> [ExtractedProfile] {
        return extractedProfilesFromBroker
    }

    public func fetchAllExtractedProfiles() throws -> [ExtractedProfile] {
        return brokerProfileQueryDataToReturn.flatMap { $0.extractedProfiles }
    }

    public func fetchAllAttempts() throws -> [AttemptInformation] {
        [attemptInformation].compactMap { $0 }
    }

    public func fetchAttemptInformation(for extractedProfileId: Int64) throws -> AttemptInformation? {
        return attemptInformation
    }

    public func addAttempt(extractedProfileId: Int64, attemptUUID: UUID, dataBroker: String, lastStageDate: Date, startTime: Date) throws {
    }

    public func fetchChildBrokers(for parentBroker: String) throws -> [DataBroker] {
        lastParentBrokerWhereChildSitesWhereFetched = parentBroker
        return childBrokers
    }

    public func fetchExtractedProfile(with id: Int64) throws -> (brokerId: Int64, profileQueryId: Int64, profile: ExtractedProfile)? {
        if let extractedProfileToReturn = extractedProfileToReturn {
            return (brokerId: 1, profileQueryId: 1, profile: extractedProfileToReturn)
        }
        return nil
    }

    public func fetchFirstEligibleJobDate(isAuthenticatedUser: Bool) throws -> Date? {
        return nil
    }

    public func saveProfileQuery(profileQuery: DataBrokerProtectionCore.ProfileQuery, profileId: Int64) throws -> Int64 {
        1
    }

    public func saveScanJob(brokerId: Int64, profileQueryId: Int64, lastRunDate: Date?, preferredRunDate: Date?) throws {
    }

    public func saveBroker(brokerResource _: BrokerResource) throws -> Int64 {
        1
    }

    public func clear() {
        wasSaveProfileCalled = false
        saveProfileCallCount = 0
        wasFetchProfileCalled = false
        wasSaveOptOutOperationCalled = false
        wasBrokerProfileQueryDataCalled = false
        wasFetchAllBrokerProfileQueryDataCalled = false
        wasFetchActiveBrokerProfileQueryDataCalled = false
        wasFetchEligibleBrokerProfileQueryDataCalled = false
        lastFetchEligibleIsAuthenticatedUser = nil
        wasFetchAllDataBrokersCalled = false
        wasUpdatedPreferredRunDateForScanCalled = false
        wasUpdatedPreferredRunDateForOptOutCalled = false
        wasUpdateLastRunDateForScanCalled = false
        wasUpdateLastRunDateForOptOutCalled = false
        wasUpdateRemoveDateCalled = false
        wasAddHistoryEventCalled = false
        wasHasScanHistoryEventsCalled = false
        wasFetchLastHistoryEventCalled = false
        fetchAllBrokerProfileQueryDataError = nil
        hasScanHistoryEventsResult = nil
        lastHistoryEventToReturn = nil
        lastPreferredRunDateOnScan = nil
        lastPreferredRunDateOnOptOut = nil
        extractedProfileRemovedDate = nil
        extractedProfilesFromBroker.removeAll()
        updatedExtractedProfiles.removeAll()
        childBrokers.removeAll()
        lastParentBrokerWhereChildSitesWhereFetched = nil
        lastProfileQueryIdOnScanUpdatePreferredRunDate = nil
        brokerProfileQueryDataToReturn.removeAll()
        dataBrokersToReturn.removeAll()
        profile = nil
        attemptInformation = nil
        scanEvents.removeAll()
        optOutEvents.removeAll()
        fetchOptOutHistoryEventsError = nil
        backgroundTaskEventsToReturn.removeAll()
        addHistoryEventError = nil
    }

    public var backgroundTaskEventsToReturn: [BackgroundTaskEvent] = []

    public func recordBackgroundTaskEvent(_ event: BackgroundTaskEvent) throws {
        backgroundTaskEventsToReturn.append(event)
    }

    public func fetchBackgroundTaskEvents(since date: Date) throws -> [BackgroundTaskEvent] {
        return backgroundTaskEventsToReturn.filter { $0.timestamp >= date }
    }

    public func deleteBackgroundTaskEvents(olderThan date: Date) throws {
        backgroundTaskEventsToReturn.removeAll { $0.timestamp < date }
    }

    public func saveOptOutEmailConfirmation(profileQueryId: Int64,
                                            brokerId: Int64,
                                            extractedProfileId: Int64,
                                            generatedEmail: String,
                                            attemptID: String) throws {
    }

    public func deleteOptOutEmailConfirmation(profileQueryId: Int64,
                                              brokerId: Int64,
                                              extractedProfileId: Int64) throws {
        wasDeleteOptOutEmailConfirmationCalled = true
        lastDeletedEmailConfirmationProfileQueryId = profileQueryId
        lastDeletedEmailConfirmationBrokerId = brokerId
        lastDeletedEmailConfirmationExtractedProfileId = extractedProfileId
    }

    public func fetchAllOptOutEmailConfirmations() throws -> [OptOutEmailConfirmationJobData] {
        return []
    }

    public func haveAllEligibleScansRunAtLeastOnce(isAuthenticatedUser: Bool) throws -> Bool {
        return true
    }
}

public final class MockAppVersion: AppVersionNumberProvider {

    public var versionNumber: String

    public init(versionNumber: String) {
        self.versionNumber = versionNumber
    }
}

public final class MockStageDurationCalculator: StageDurationCalculator {
    public var isImmediateOperation: Bool = false
    public var isFreeScan: Bool?
    public var attemptId: UUID = UUID()
    public var tries = 1
    public var stage: Stage?

    public var durationSinceLastStageCalled = false
    public var durationSinceStartTimeCalled = false
    public var awakeDurationSinceStartTimeCalled = false
    public var fireOptOutStartCalled = false
    public var fireOptOutEmailGenerateCalled = false
    public var fireOptOutCaptchaParseCalled = false
    public var fireOptOutCaptchaSendCalled = false
    public var fireOptOutCaptchaSolveCalled = false
    public var fireOptOutSubmitCalled = false
    public var fireOptOutEmailReceiveCalled = false
    public var fireOptOutEmailConfirmCalled = false
    public var fireOptOutEmailGetDataCalled = false
    public var fireOptOutValidateCalled = false
    public var fireOptOutSubmitSuccessCalled = false
    public var fireOptOutFillFormCalled = false
    public var fireOptOutFailureCalled = false
    public var fireOptOutConditionFoundCalled = false
    public var fireOptOutConditionNotFoundCalled = false
    public var fireScanStartedCalled = false
    public var fireScanSuccessCalled = false
    public var fireScanNoResultsCalled = false
    public var fireScanErrorCalled = false
    public var setStageCalled = false
    public var setEmailPatternCalled = false
    public var setLastActionCalled = false
    public var lastActionID: String?
    public var lastActionType: String?
    public var resetTriesCalled = false
    public var incrementTriesCalled = false

    public init() {}

    public func durationSinceLastStage() -> Double {
        durationSinceLastStageCalled = true
        return 0.0
    }

    public func durationSinceStartTime() -> Double {
        durationSinceStartTimeCalled = true
        return 0.0
    }

    public func awakeDurationSinceStartTime() -> Double {
        awakeDurationSinceStartTimeCalled = true
        return 0.0
    }

    public func fireOptOutStart() {
        fireOptOutStartCalled = true
    }

    public func fireOptOutEmailGenerate() {
        fireOptOutEmailGenerateCalled = true
    }

    public func fireOptOutCaptchaParse() {
        fireOptOutCaptchaParseCalled = true
    }

    public func fireOptOutCaptchaSend() {
        fireOptOutCaptchaSendCalled = true
    }

    public func fireOptOutCaptchaSolve() {
        fireOptOutCaptchaSolveCalled = true
    }

    public func fireOptOutSubmit() {
        fireOptOutSubmitCalled = true
    }

    public func fireOptOutEmailReceive() {
        fireOptOutEmailReceiveCalled = true
    }

    public func fireOptOutEmailConfirm() {
        fireOptOutEmailConfirmCalled = true
    }

    public func fireOptOutEmailGetData() {
        fireOptOutEmailGetDataCalled = true
    }

    public func fireOptOutValidate() {
        fireOptOutValidateCalled = true
    }

    public func fireOptOutSubmitSuccess(tries: Int) {
        fireOptOutSubmitSuccessCalled = true
    }

    public func fireOptOutFillForm() {
        fireOptOutFillFormCalled = true
    }

    public func fireOptOutFailure(tries: Int, error: Error) {
        fireOptOutFailureCalled = true
    }

    public func fireOptOutConditionFound() {
        fireOptOutConditionFoundCalled = true
    }

    public func fireOptOutConditionNotFound() {
        fireOptOutConditionNotFoundCalled = true
    }

    public func fireScanStarted() {
        fireScanStartedCalled = true
    }

    public func fireScanSuccess(matchesFound: Int) {
        fireScanSuccessCalled = true
    }

    public func fireScanNoResults() {
        fireScanNoResultsCalled = true
    }

    public func fireScanError(error: any Error) {
        fireScanErrorCalled = true
    }

    public func setStage(_ stage: Stage) {
        setStageCalled = true
        self.stage = stage
    }

    public func setEmailPattern(_ emailPattern: String?) {
        setEmailPatternCalled = true
    }

    public func setLastAction(_ action: Action) {
        setLastActionCalled = true
        lastActionID = action.id
        lastActionType = action.actionType.rawValue
    }

    public func resetTries() {
        resetTriesCalled = true
        self.tries = 1
    }

    public func incrementTries() {
        incrementTriesCalled = true
        self.tries += 1
    }

    public func clear() {
        self.stage = nil
        durationSinceLastStageCalled = false
        durationSinceStartTimeCalled = false
        awakeDurationSinceStartTimeCalled = false
        fireOptOutStartCalled = false
        fireOptOutEmailGenerateCalled = false
        fireOptOutCaptchaParseCalled = false
        fireOptOutCaptchaSendCalled = false
        fireOptOutCaptchaSolveCalled = false
        fireOptOutSubmitCalled = false
        fireOptOutEmailReceiveCalled = false
        fireOptOutEmailConfirmCalled = false
        fireOptOutEmailGetDataCalled = false
        fireOptOutValidateCalled = false
        fireOptOutSubmitSuccessCalled = false
        fireOptOutFillFormCalled = false
        fireOptOutFailureCalled = false
        fireOptOutConditionFoundCalled = false
        fireOptOutConditionNotFoundCalled = false
        fireScanStartedCalled = false
        fireScanSuccessCalled = false
        fireScanNoResultsCalled = false
        fireScanErrorCalled = false
        setStageCalled = false
        setEmailPatternCalled = false
        setLastActionCalled = false
        lastActionID = nil
        lastActionType = nil
        resetTriesCalled = false
        incrementTriesCalled = false
    }
}

public final class MockDataBrokerProtectionBackendServicePixels: DataBrokerProtectionBackendServicePixels {

    public init() { }

    public var fireEmptyAccessTokenWasCalled = false
    public var fireGenerateEmailHTTPErrorWasCalled = false
    public var statusCode: Int?

    public func fireGenerateEmailHTTPError(statusCode: Int) {
        fireGenerateEmailHTTPErrorWasCalled = true
        self.statusCode = statusCode
    }

    public func fireEmptyAccessToken(callSite: BackendServiceCallSite,
                                     dataBrokerURL: String?,
                                     dataBrokerVersion: String?) {
        fireEmptyAccessTokenWasCalled = true
    }

    public func reset() {
        fireEmptyAccessTokenWasCalled = false
        fireGenerateEmailHTTPErrorWasCalled = false
        statusCode = nil
    }
}

public final class MockPixelHandler: EventMapping<DataBrokerProtectionSharedPixels> {

    public var lastFiredEvent: DataBrokerProtectionSharedPixels?
    public var lastPassedParameters: [String: String]?

    public init() {
        var mockMapping: Mapping! = nil

        super.init(mapping: { event, error, params, onComplete in
            // Call the closure after initialization
            mockMapping(event, error, params, onComplete)
        })

        // Now, set the real closure that captures self and stores parameters.
        mockMapping = { [weak self] (event, _, params, _) in
            // Capture the inputs when fire is called
            self?.lastFiredEvent = event
            self?.lastPassedParameters = params
        }
    }

    public func resetCapturedData() {
        lastFiredEvent = nil
        lastPassedParameters = nil
    }
}

public extension ProfileQuery {

    static var mock: ProfileQuery {
        .init(id: 1, firstName: "First", lastName: "Last", city: "City", state: "State", birthYear: 1980)
    }

    static var mockWithoutId: ProfileQuery {
        .init(firstName: "First", lastName: "Last", city: "City", state: "State", birthYear: 1980)
    }
}

public extension ScanJobData {

    static var mock: ScanJobData {
        .init(
            brokerId: 1,
            profileQueryId: 1,
            historyEvents: [HistoryEvent]()
        )
    }

    static func mockWith(historyEvents: [HistoryEvent]) -> ScanJobData {
        ScanJobData(brokerId: 1, profileQueryId: 1, historyEvents: historyEvents)
    }

    static func mock(withBrokerId brokerId: Int64) -> ScanJobData {
        .init(
            brokerId: brokerId,
            profileQueryId: 1,
            historyEvents: [HistoryEvent]()
        )
    }

    static func mock(historyEvents: [HistoryEvent], preferredRunDate: Date?) -> ScanJobData {
        .init(
            brokerId: 1,
            profileQueryId: 1,
            preferredRunDate: preferredRunDate,
            historyEvents: historyEvents
        )
    }
}

public extension OptOutJobData {
    static func mock(with extractedProfile: ExtractedProfile,
                     brokerId: Int64 = 1,
                     profileQueryId: Int64 = 1,
                     createdDate: Date = Date(),
                     preferredRunDate: Date? = nil,
                     historyEvents: [HistoryEvent] = [HistoryEvent]()) -> OptOutJobData {
        .init(brokerId: brokerId, profileQueryId: profileQueryId, createdDate: createdDate, preferredRunDate: preferredRunDate, historyEvents: historyEvents, attemptCount: 0, extractedProfile: extractedProfile)
    }

    static func mock(with createdDate: Date) -> OptOutJobData {
        .init(brokerId: 1, profileQueryId: 1, createdDate: createdDate, historyEvents: [], attemptCount: 0, submittedSuccessfullyDate: nil, extractedProfile: .mockWithoutRemovedDate)
    }

    static func mock(with extractedProfile: ExtractedProfile,
                     historyEvents: [HistoryEvent] = [HistoryEvent](),
                     createdDate: Date,
                     submittedSuccessfullyDate: Date?) -> OptOutJobData {
        .init(brokerId: 1, profileQueryId: 1, createdDate: createdDate, historyEvents: historyEvents, attemptCount: 0, submittedSuccessfullyDate: submittedSuccessfullyDate, extractedProfile: extractedProfile)
    }

    static func mock(with type: HistoryEvent.EventType,
                     submittedDate: Date?,
                     sevenDaysConfirmationPixelFired: Bool,
                     fourteenDaysConfirmationPixelFired: Bool,
                     twentyOneDaysConfirmationPixelFired: Bool,
                     fortyTwoDaysConfirmationPixelFired: Bool = false) -> OptOutJobData {
        let extractedProfileId: Int64 = 1
        let brokerId: Int64 = 1
        let profileQueryId: Int64 = 11

        let historyEvent = HistoryEvent(extractedProfileId: extractedProfileId, brokerId: brokerId, profileQueryId: profileQueryId, type: .optOutRequested, date: submittedDate ?? Date())

        let extractedProfile = type == .optOutConfirmed ? ExtractedProfile.mockWithRemovedDate : ExtractedProfile.mockWithoutRemovedDate
        return OptOutJobData(brokerId: brokerId,
                             profileQueryId: profileQueryId,
                             createdDate: submittedDate ?? Date(),
                             historyEvents: [historyEvent],
                             attemptCount: 0,
                             submittedSuccessfullyDate: submittedDate,
                             extractedProfile: extractedProfile,
                             sevenDaysConfirmationPixelFired: sevenDaysConfirmationPixelFired,
                             fourteenDaysConfirmationPixelFired: fourteenDaysConfirmationPixelFired,
                             twentyOneDaysConfirmationPixelFired: twentyOneDaysConfirmationPixelFired,
                             fortyTwoDaysConfirmationPixelFired: fortyTwoDaysConfirmationPixelFired)
    }
}

public final class MockJobQueueManager: JobQueueManaging {
    public var delegate: JobQueueManagerDelegate?

    public var debugRunningStatusString: String { return "" }

    public private(set) var didCallStartImmediateScanOperationsIfPermitted = false
    public private(set) var didCallStartImmediateOptOutOperationsIfPermitted = false
    public private(set) var didCallStartScheduledAllOperationsIfPermitted = false
    public private(set) var didCallStartScheduledScanOperationsIfPermitted = false
    public private(set) var didCallStop = false

    public var startImmediateScanOperationsIfPermittedCompletionError: DataBrokerProtectionJobsErrorCollection?
    public var startImmediateOptOutOperationsIfPermittedCompletionError: DataBrokerProtectionJobsErrorCollection?
    public var startScheduledAllOperationsIfPermittedCompletionError: DataBrokerProtectionJobsErrorCollection?
    public var startScheduledScanOperationsIfPermittedCompletionError: DataBrokerProtectionJobsErrorCollection?

    public var startImmediateScanOperationsIfPermittedCalledCompletion: (() -> Void)?
    public var startImmediateOptOutOperationsIfPermittedCalledCompletion: (() -> Void)?
    public var startScheduledAllOperationsIfPermittedCalledCompletion: (() -> Void)?
    public var startScheduledScanOperationsIfPermittedCalledCompletion: (() -> Void)?
    public var lastStartImmediateScanIsAuthenticatedUser: Bool?
    public var lastStartImmediateOptOutIsAuthenticatedUser: Bool?
    public var lastStartScheduledAllIsAuthenticatedUser: Bool?
    public var lastStartScheduledScanIsAuthenticatedUser: Bool?

    public init(jobQueue: BrokerProfileJobQueue,
                jobProvider: BrokerProfileJobProviding,
                emailConfirmationJobProvider: EmailConfirmationJobProviding,
                mismatchCalculator: MismatchCalculator,
                pixelHandler: Common.EventMapping<DataBrokerProtectionSharedPixels>) {

    }

    public func startImmediateScanOperationsIfPermitted(showWebView: Bool,
                                                        isAuthenticatedUser: Bool,
                                                        jobDependencies: BrokerProfileJobDependencyProviding,
                                                        errorHandler: ((DataBrokerProtectionJobsErrorCollection?) -> Void)?,
                                                        completion: (() -> Void)?) {
        didCallStartImmediateScanOperationsIfPermitted = true
        lastStartImmediateScanIsAuthenticatedUser = isAuthenticatedUser
        errorHandler?(startImmediateScanOperationsIfPermittedCompletionError)
        completion?()
        startImmediateScanOperationsIfPermittedCalledCompletion?()
    }

    public func startImmediateOptOutOperationsIfPermitted(showWebView: Bool,
                                                          isAuthenticatedUser: Bool,
                                                          jobDependencies: BrokerProfileJobDependencyProviding,
                                                          errorHandler: ((DataBrokerProtectionJobsErrorCollection?) -> Void)?,
                                                          completion: (() -> Void)?) {
        didCallStartImmediateOptOutOperationsIfPermitted = true
        lastStartImmediateOptOutIsAuthenticatedUser = isAuthenticatedUser
        errorHandler?(startImmediateOptOutOperationsIfPermittedCompletionError)
        completion?()
        startImmediateOptOutOperationsIfPermittedCalledCompletion?()
    }

    public func startScheduledAllOperationsIfPermitted(showWebView: Bool,
                                                       isAuthenticatedUser: Bool,
                                                       jobDependencies: BrokerProfileJobDependencyProviding,
                                                       errorHandler: ((DataBrokerProtectionJobsErrorCollection?) -> Void)?,
                                                       completion: (() -> Void)?) {
        didCallStartScheduledAllOperationsIfPermitted = true
        lastStartScheduledAllIsAuthenticatedUser = isAuthenticatedUser
        errorHandler?(startScheduledAllOperationsIfPermittedCompletionError)
        completion?()
        startScheduledAllOperationsIfPermittedCalledCompletion?()
    }

    public func startScheduledScanOperationsIfPermitted(showWebView: Bool,
                                                        isAuthenticatedUser: Bool,
                                                        jobDependencies: BrokerProfileJobDependencyProviding,
                                                        errorHandler: ((DataBrokerProtectionJobsErrorCollection?) -> Void)?,
                                                        completion: (() -> Void)?) {
        didCallStartScheduledScanOperationsIfPermitted = true
        lastStartScheduledScanIsAuthenticatedUser = isAuthenticatedUser
        errorHandler?(startScheduledScanOperationsIfPermittedCompletionError)
        completion?()
        startScheduledScanOperationsIfPermittedCalledCompletion?()
    }

    public func stop() {
        didCallStop = true
    }

    public func stopScheduledOperationsOnly() {
    }

    public func addEmailConfirmationJobs(showWebView: Bool, jobDependencies: BrokerProfileJobDependencyProviding) {
    }

    public func reset() {
        didCallStartImmediateScanOperationsIfPermitted = false
        didCallStartImmediateOptOutOperationsIfPermitted = false
        didCallStartScheduledAllOperationsIfPermitted = false
        didCallStartScheduledScanOperationsIfPermitted = false
        didCallStop = false

        startImmediateScanOperationsIfPermittedCompletionError = nil
        startImmediateOptOutOperationsIfPermittedCompletionError = nil
        startScheduledAllOperationsIfPermittedCompletionError = nil
        startScheduledScanOperationsIfPermittedCompletionError = nil

        startImmediateScanOperationsIfPermittedCalledCompletion = nil
        startImmediateOptOutOperationsIfPermittedCalledCompletion = nil
        startScheduledAllOperationsIfPermittedCalledCompletion = nil
        startScheduledScanOperationsIfPermittedCalledCompletion = nil
        lastStartImmediateScanIsAuthenticatedUser = nil
        lastStartImmediateOptOutIsAuthenticatedUser = nil
        lastStartScheduledAllIsAuthenticatedUser = nil
        lastStartScheduledScanIsAuthenticatedUser = nil

        delegate = nil
    }
}

public final class MockEmailConfirmationJobProvider: EmailConfirmationJobProviding {
    public var shouldThrowError = false
    public var jobsToReturn: [EmailConfirmationJob] = []

    public init() {}

    public func createEmailConfirmationJobs(showWebView: Bool,
                                            errorDelegate: EmailConfirmationErrorDelegate,
                                            jobDependencies: EmailConfirmationJobDependencyProviding) throws -> [EmailConfirmationJob] {
        if shouldThrowError {
            throw NSError(domain: "test", code: 1, userInfo: nil)
        }
        return jobsToReturn
    }
}

public final class MockBrokerProfileJobQueue: BrokerProfileJobQueue {
    private enum QueueEntry {
        case operation(Operation)
        case barrier(@Sendable () -> Void)
    }

    public var maxConcurrentOperationCount = 1

    public var operations: [Operation] = []
    public var operationCount: Int {
        operations.count
    }

    public private(set) var didCallCancelCount = 0
    public private(set) var didCallAddCount = 0
    public private(set) var didCallAddBarrierBlockCount = 0

    private var entries: [QueueEntry] = []

    public init() { }

    public func cancelAllOperations() {
        didCallCancelCount += 1
        self.operations.forEach { $0.cancel() }
    }

    public func addOperation(_ op: Operation) {
        didCallAddCount += 1
        self.operations.append(op)
        entries.append(.operation(op))
    }

    public func addBarrierBlock1(_ barrier: @escaping @Sendable () -> Void) {
        didCallAddBarrierBlockCount += 1
        entries.append(.barrier(barrier))
    }

    public func completeAllOperations() {
        while !entries.isEmpty {
            switch entries.removeFirst() {
            case .operation(let operation):
                operation.start()
                operations.removeAll { $0 === operation }
            case .barrier(let barrier):
                barrier()
            }
        }
    }

    public func completeNextBarrierBlock() {
        guard case .barrier(let barrier)? = entries.first else { return }
        entries.removeFirst()
        barrier()
    }

    public func completeOperationsUpTo(index: Int) {
        guard index < operationCount else { return }

        let completedOperations = Array(operations.prefix(index))
        completedOperations.forEach { operation in
            operation.start()
            operations.removeAll { $0 === operation }
            entries.removeAll { entry in
                guard case .operation(let queuedOperation) = entry else { return false }
                return queuedOperation === operation
            }
        }
    }
}

public final class MockBrokerProfileJob: BrokerProfileJob, @unchecked Sendable {

    private var shouldError = false
    private var _isExecuting = false
    private var _isFinished = false
    private var _isCancelled = false

    public convenience init(id: Int64,
                            jobType: JobType,
                            statusReportingDelegate: BrokerProfileJobStatusReportingDelegate,
                            shouldError: Bool = false) {

        self.init(dataBrokerID: id,
                  jobType: jobType,
                  showWebView: false,
                  statusReportingDelegate: statusReportingDelegate,
                  jobDependencies: MockBrokerProfileJobDependencies())

        self.shouldError = shouldError
    }

    public override func main() {
        if shouldError {
            statusReportingDelegate?.dataBrokerOperationDidError(DataBrokerProtectionError.noActionFound,
                                                                 withBrokerURL: nil,
                                                                 version: nil,
                                                                 identifier: nil,
                                                                 dataBrokerParent: nil,
                                                                 isFreeScan: nil)
        }

        finish()
    }

    public override func cancel() {
        self._isCancelled = true
    }

    public override var isCancelled: Bool {
        _isCancelled
    }

    public override var isAsynchronous: Bool {
        return true
    }

    public override var isExecuting: Bool {
        return _isExecuting
    }

    public override var isFinished: Bool {
        return _isFinished
    }

    private func finish() {
        willChangeValue(forKey: #keyPath(isExecuting))
        willChangeValue(forKey: #keyPath(isFinished))

        _isExecuting = false
        _isFinished = true

        didChangeValue(forKey: #keyPath(isExecuting))
        didChangeValue(forKey: #keyPath(isFinished))
    }
}

public final class MockBrokerProfileJobStatusReportingDelegate: BrokerProfileJobStatusReportingDelegate {

    public var operationErrors: [Error] = []
    public var dataBrokerOperationDidErrorCalled = false

    public init() {}

    public func dataBrokerOperationDidError(_ error: any Error,
                                            withBrokerURL brokerURL: String?,
                                            version: String?,
                                            identifier: CompletedJobIdentifier?,
                                            dataBrokerParent: String?,
                                            isFreeScan: Bool?) {
        dataBrokerOperationDidErrorCalled = true
        operationErrors.append(error)
    }

    public func dataBrokerOperationDidCompleteSuccessfully(withBrokerURL brokerURL: String?,
                                                           version: String?,
                                                           dataBrokerParent: String?,
                                                           identifier: CompletedJobIdentifier) {

    }
}

public final class MockDBPFeatureFlagger: DBPFeatureFlagging, FreemiumPIRFeatureFlagging {
    public let isForegroundRunningOnAppActiveFeatureOn: Bool
    public let isContinuedProcessingFeatureOn: Bool
    public let isCustomWebViewUserAgentOn: Bool
    public let isOptOutRetryErrorFrequencyExperimentOn: Bool
    public let isFreemiumPIREnabled: Bool
    public let isExtractedProfileRefreshOn: Bool
    public var isUserAssistanceOn: Bool
    public let isChallengeSolverOn: Bool
    public var isEmailOptOutEnabled: Bool

    public init(isForegroundRunningOnAppActiveFeatureOn: Bool = true,
                isContinuedProcessingFeatureOn: Bool = true,
                isCustomWebViewUserAgentOn: Bool = false,
                isOptOutRetryErrorFrequencyExperimentOn: Bool = false,
                isFreemiumPIREnabled: Bool = false,
                isExtractedProfileRefreshOn: Bool = true,
                isChallengeSolverOn: Bool = false,
                isUserAssistanceOn: Bool = false,
                isEmailOptOutEnabled: Bool = false) {
        self.isForegroundRunningOnAppActiveFeatureOn = isForegroundRunningOnAppActiveFeatureOn
        self.isContinuedProcessingFeatureOn = isContinuedProcessingFeatureOn
        self.isCustomWebViewUserAgentOn = isCustomWebViewUserAgentOn
        self.isOptOutRetryErrorFrequencyExperimentOn = isOptOutRetryErrorFrequencyExperimentOn
        self.isFreemiumPIREnabled = isFreemiumPIREnabled
        self.isExtractedProfileRefreshOn = isExtractedProfileRefreshOn
        self.isChallengeSolverOn = isChallengeSolverOn
        self.isUserAssistanceOn = isUserAssistanceOn
        self.isEmailOptOutEnabled = isEmailOptOutEnabled
    }
}

public final class MockOperationEventsHandler: EventMapping<JobEvent> {

    public var profileSavedFired = false
    public var profileSavedFireCount = 0
    public var firstScanCompletedFired = false
    public var firstScanCompletedAndMatchesFoundFired = false
    public var firstProfileRemovedFired = false
    public var allProfilesRemovedFired = false

    public init() {
        super.init { _, _, _, _ in
        }

        // A workaround to be able to reference self in the eventMapper
        self.eventMapper = { event, _, _, _ in
            self.handle(event: event)
        }
    }

    private func handle(event: JobEvent) {
        switch event {
        case .profileSaved:
            profileSavedFired = true
            profileSavedFireCount += 1
        case .firstScanCompleted:
            firstScanCompletedFired = true
        case .firstScanCompletedAndMatchesFound:
            firstScanCompletedAndMatchesFoundFired = true
        case .firstProfileRemoved:
            firstProfileRemovedFired = true
        case .allProfilesRemoved:
            allProfilesRemovedFired = true
        }
    }

    public func reset() {
        profileSavedFired = false
        profileSavedFireCount = 0
        firstScanCompletedFired = false
        firstScanCompletedAndMatchesFoundFired = false
        firstProfileRemovedFired = false
        allProfilesRemovedFired = false
    }
}

public final class MockBrokerProfileJobDependencies: BrokerProfileJobDependencyProviding {
    public var database: any DataBrokerProtectionRepository
    public var contentScopeProperties: ContentScopeProperties
    public var privacyConfig: any PrivacyConfigurationManaging
    public var executionConfig: BrokerJobExecutionConfig
    public var notificationCenter: NotificationCenter
    public var pixelHandler: EventMapping<DataBrokerProtectionSharedPixels>
    public var eventsHandler: EventMapping<JobEvent>
    public var dataBrokerProtectionSettings: DataBrokerProtectionSettings
    public var emailConfirmationDataService: any EmailConfirmationDataServiceProvider
    public var captchaService: any CaptchaServiceProtocol
    public var vpnBypassService: (any VPNBypassFeatureProvider)?
    public var jobSortPredicate: BrokerJobDataComparators.Predicate = BrokerJobDataComparators.default
    public var featureFlagger: DBPFeatureFlagging
    public var wideEvent: WideEventManaging?
    public var contentBlocking: DBPWebViewContentBlocking?
    public var assistedRunnerObserver: OptOutAssistanceObserving?
    public var mockAssistedOptOutRunner = MockOptOutSubJobWebRunner()
    public var isAuthenticatedUserProvider: () async -> Bool = { true }

    public var mockScanRunner = MockScanSubJobWebRunner()
    public var mockOptOutRunner = MockOptOutSubJobWebRunner()

    public init() {
        self.database = MockDatabase()
        self.contentScopeProperties = ContentScopeProperties.mock
        self.privacyConfig = PrivacyConfigurationManagingMock()
        self.executionConfig = BrokerJobExecutionConfig(intervalBetweenSameBrokerJobs: 0)
        self.notificationCenter = .default
        self.pixelHandler = MockDataBrokerProtectionPixelsHandler()
        self.eventsHandler = MockOperationEventsHandler()
        self.dataBrokerProtectionSettings = DataBrokerProtectionSettings(defaults: .standard)
        self.emailConfirmationDataService = MockEmailConfirmationDataServiceProvider()
        self.captchaService = CaptchaServiceMock()
        self.featureFlagger = MockDBPFeatureFlagger()
    }

    @MainActor
    public func createScanRunner(profileQuery: SubJobContextProviding,
                                 stageDurationCalculator: any StageDurationCalculator,
                                 shouldRunNextStep: @escaping () -> Bool) -> any BrokerProfileScanSubJobWebRunning {
        return mockScanRunner
    }

    @MainActor
    public func createOptOutRunner(profileQuery: SubJobContextProviding,
                                   stageDurationCalculator: any StageDurationCalculator,
                                   shouldRunNextStep: @escaping () -> Bool) -> any BrokerProfileOptOutSubJobWebRunning {
        return mockOptOutRunner
    }

    @MainActor
    public func createAssistedOptOutRunner(profileQuery: SubJobContextProviding,
                                           stageDurationCalculator: StageDurationCalculator,
                                           observer: OptOutAssistanceObserving,
                                           shouldRunNextStep: @escaping () -> Bool) -> BrokerProfileOptOutSubJobWebRunning {
        assistedRunnerObserver = observer
        return mockAssistedOptOutRunner
    }

    public func isAuthenticatedUser() async -> Bool {
        await isAuthenticatedUserProvider()
    }
}

public final class MockDataBrokerOperationsCreator: BrokerProfileJobProviding {

    public var operationCollections: [BrokerProfileJob] = []
    public var shouldError = false
    public var priorityDate: Date?
    public var createdType: JobType = .manualScan
    public var isAuthenticatedUser: Bool?

    public init(operationCollections: [BrokerProfileJob] = []) {
        self.operationCollections = operationCollections
    }

    public func createJobs(with jobType: JobType,
                           withPriorityDate priorityDate: Date?,
                           showWebView: Bool,
                           statusReportingDelegate: BrokerProfileJobStatusReportingDelegate,
                           isAuthenticatedUser: Bool,
                           jobDependencies: BrokerProfileJobDependencyProviding) throws -> [BrokerProfileJob] {
        guard !shouldError else { throw DataBrokerProtectionError.unknown("")}
        self.createdType = jobType
        self.priorityDate = priorityDate
        self.isAuthenticatedUser = isAuthenticatedUser
        return operationCollections
    }
}

public final class MockMismatchCalculator: MismatchCalculator {

    private(set) var didCallCalculateMismatches = false

    public init(database: any DataBrokerProtectionRepository, pixelHandler: Common.EventMapping<DataBrokerProtectionSharedPixels>) { }

    public func calculateMismatches() {
        didCallCalculateMismatches = true
    }
}

public final class MockBrokerJSONService: BrokerJSONServiceProvider {
    public var vault: any DataBrokerProtectionCore.DataBrokerProtectionSecureVault
    public let optOutRetryErrorFeatureFlagger: OptOutRetryErrorFeatureFlagging = DisabledOptOutRetryErrorFeatureFlagger()

    public private(set) var didCallUpdateBrokers = false
    public private(set) var didCallCheckForUpdates = false

    public init() {
        self.vault = try! DataBrokerProtectionSecureVaultMock(providers:
                                                                SecureStorageProviders(
                                                                    crypto: EmptySecureStorageCryptoProviderMock(),
                                                                    database: SecureStorageDatabaseProviderMock(),
                                                                    keystore: EmptySecureStorageKeyStoreProviderMock()))
    }

    public func checkForUpdates(skipsLimiter: Bool) async throws {
        didCallCheckForUpdates = true
    }

    public func checkForUpdates() async throws {
        didCallCheckForUpdates = true
    }

    public func bundledBrokers() throws -> [BrokerResource]? {
        nil
    }

    public func updateBrokers(isFreeScan: Bool?) {
        didCallUpdateBrokers = true
    }
}

public struct MockLocalBrokerJSONService: LocalBrokerJSONServiceProvider {
    public init() {}

    public func bundledBrokers() throws -> [BrokerResource]? {
        []
    }

    public func checkForUpdates() async throws {
    }
}

public final class MockFileManager: FileManager, @unchecked Sendable {
    public var hasUnzippedContent = false

    public var fixtureBundle: Bundle?
    public var fixtureFileNames: [String]?
    private let fileNames = [
        "valid-child-broker",
        "valid-broker",
        "valid-broker-1.0.1",
        "valid-broker-removed-1.0.1",
        "invalid-broker-with-unsupported-step",
        "invalid-broker-with-unsupported-action",
    ]
    private var fileURLs: [URL] {
        return (fixtureFileNames ?? fileNames).compactMap {
            fixtureBundle?.url(forResource: $0, withExtension: "json", subdirectory: "BundleResources")
        }
    }

    public init(fixtureBundle: Bundle? = nil, fixtureFileNames: [String]? = nil) {
        self.fixtureBundle = fixtureBundle
        self.fixtureFileNames = fixtureFileNames
        super.init()
    }

    public override func fileExists(atPath path: String, isDirectory: UnsafeMutablePointer<ObjCBool>?) -> Bool {
        hasUnzippedContent
    }

    public override func contentsOfDirectory(at url: URL, includingPropertiesForKeys keys: [URLResourceKey]?, options mask: FileManager.DirectoryEnumerationOptions = []) throws -> [URL] {
        hasUnzippedContent ? fileURLs : []
    }

    public override func removeItem(at URL: URL) throws {
        hasUnzippedContent = false
    }

    public override func createDirectory(at url: URL, withIntermediateDirectories createIntermediates: Bool, attributes: [FileAttributeKey: Any]? = nil) throws {
    }

    public override func moveItem(at srcURL: URL, to dstURL: URL) throws {
    }

    public override func unzipArchive(at sourceURL: URL, to destinationURL: URL) throws {
        hasUnzippedContent = true
    }
}

public final class MockAuthenticationManager: DataBrokerProtectionAuthenticationManaging {

    public init() { }

    public var isUserAuthenticatedValue = false
    public var isUserEligibleForFreeTrialValue = false
    public var accessTokenValue: String? = "fake token"
    public var shouldAskForInviteCodeValue = false
    public var redeemCodeCalled = false
    public var authHeaderValue: String? = "fake auth header"
    public var hasValidEntitlementValue = false
    public var shouldThrowEntitlementError = false

    public var isUserAuthenticated: Bool { isUserAuthenticatedValue }

    public var isUserEligibleForFreeTrial: Bool { isUserEligibleForFreeTrialValue }

    public func accessToken() async -> String? { accessTokenValue }

    public func hasValidEntitlement() async throws -> Bool {
        if shouldThrowEntitlementError {
            throw NSError(domain: "duck.com", code: 0, userInfo: [NSLocalizedDescriptionKey: "Error"])
        }
        return hasValidEntitlementValue
    }

    func shouldAskForInviteCode() -> Bool { shouldAskForInviteCodeValue }

    func redeem(inviteCode: String) async throws {
        redeemCodeCalled = true
    }

    public func getAuthHeader() -> String? { authHeaderValue }

    public func reset() {
        isUserAuthenticatedValue = false
        accessTokenValue = "fake token"
        shouldAskForInviteCodeValue = false
        redeemCodeCalled = false
        authHeaderValue = "fake auth header"
        hasValidEntitlementValue = false
        shouldThrowEntitlementError = false
    }
}

public final class MockDBPKeychainService: KeychainService {

    public enum Mode {
        case nothingFound
        case migratedDataFound
        case legacyDataFound
        case readError
        case updateError

        public var statusCode: Int32? {
            switch self {
            case .readError:
                return -25295
            case .updateError:
                return -25299
            default:
                return nil
            }
        }
    }

    public var latestItemMatchingQuery: [String: Any] = [:]
    public var latestUpdateQuery: [String: Any] = [:]
    public var latestAddQuery: [String: Any] = [:]
    public var latestUpdateAttributes: [String: Any] = [:]
    public var addCallCount = 0
    public var itemMatchingCallCount = 0
    public var updateCallCount = 0

    public var mode: Mode = .nothingFound

    public init() {}

    public func itemMatching(_ query: [String: Any], _ result: UnsafeMutablePointer<CFTypeRef?>?) -> OSStatus {
        itemMatchingCallCount += 1
        latestItemMatchingQuery = query

        func setResult() {
            let originalString = "Mock Keychain data!"
            let data = originalString.data(using: .utf8)!
            let encodedString = data.base64EncodedString()
            let mockResult = encodedString.data(using: .utf8)! as CFData

            if let result = result {
                result.pointee = mockResult
            }
        }

        switch mode {
        case .nothingFound:
            return errSecItemNotFound
        case .migratedDataFound:
            setResult()
            return errSecSuccess
        case .legacyDataFound, .updateError:
            if itemMatchingCallCount == 2 {
                setResult()
                return errSecSuccess
            } else {
                return errSecItemNotFound
            }
        case .readError:
            return errSecInvalidKeychain
        }
    }

    public func add(_ query: [String: Any], _ result: UnsafeMutablePointer<CFTypeRef?>?) -> OSStatus {
        latestAddQuery = query
        addCallCount += 1
        return errSecSuccess
    }

    public func update(_ query: [String: Any], _ attributesToUpdate: [String: Any]) -> OSStatus {
        guard mode != .updateError else { return errSecDuplicateItem }
        updateCallCount += 1
        latestUpdateQuery = query
        latestUpdateAttributes = attributesToUpdate
        return errSecSuccess
    }
}

public struct MockGroupNameProvider: GroupNameProviding {
    public var appGroupName: String {
        return "mockGroup"
    }

    public init() {}
}

extension SecureStorageError: @retroactive Equatable {
    public static func == (lhs: SecureStorageError, rhs: SecureStorageError) -> Bool {
        switch (lhs, rhs) {
        case (.initFailed(let cause1), .initFailed(let cause2)):
            return cause1.localizedDescription == cause2.localizedDescription
        case (.authError(let cause1), .authError(let cause2)):
            return cause1.localizedDescription == cause2.localizedDescription
        case (.failedToOpenDatabase(let cause1), .failedToOpenDatabase(let cause2)):
            return cause1.localizedDescription == cause2.localizedDescription
        case (.databaseError(let cause1), .databaseError(let cause2)):
            return cause1.localizedDescription == cause2.localizedDescription
        case (.keystoreError(let status1), .keystoreError(let status2)):
            return status1 == status2
        case (.secError(let status1), .secError(let status2)):
            return status1 == status2
        case (.keystoreReadError(let lhsField, let lhsServiceName, let lhsStatus),
              .keystoreReadError(let rhsField, let rhsServiceName, let rhsStatus)):
            return lhsField == rhsField && lhsServiceName == rhsServiceName && lhsStatus == rhsStatus
        case (.keystoreUpdateError(let status1), .keystoreUpdateError(let status2)):
            return status1 == status2
        case (.authRequired, .authRequired), (.invalidPassword, .invalidPassword),
             (.noL1Key, .noL1Key), (.noL2Key, .noL2Key), (.duplicateRecord, .duplicateRecord),
             (.generalCryptoError, .generalCryptoError), (.encodingFailed, .encodingFailed):
            return true
        default:
            return false
        }
    }
}

public final class MockDataBrokerProtectionStatsPixelsRepository: DataBrokerProtectionStatsPixelsRepository {

    public var didSetCustomStatsPixelsLastSentTimestamp = false
    public var didGetCustomStatsPixelsLastSentTimestamp = false
    public var getCount = 0
    public var setCount = 0
    public var _customStatsPixelsLastSentTimestamp: Date?

    public var customStatsPixelsLastSentTimestamp: Date? {
        get {
            getCount += 1
            didGetCustomStatsPixelsLastSentTimestamp = true
            return _customStatsPixelsLastSentTimestamp
        } set {
            setCount += 1
            didSetCustomStatsPixelsLastSentTimestamp = true
            _customStatsPixelsLastSentTimestamp = newValue
        }
    }

    public init() {}

    func clear() {
        didSetCustomStatsPixelsLastSentTimestamp = false
        didGetCustomStatsPixelsLastSentTimestamp = false
        customStatsPixelsLastSentTimestamp = nil
        getCount = 0
        setCount = 0
    }
}

public final class MockDataBrokerProtectionEngagementPixelsRepository: DataBrokerProtectionEngagementPixelsRepository {
    public var wasDailyPixelSent = false
    public var wasWeeklyPixelSent = false
    public var wasMonthlyPixelSent = false
    public var wasGetLatestDailyPixelCalled = false
    public var wasGetLatestWeeklyPixelCalled = false
    public var wasGetLatestMonthlyPixelCalled = false
    public var setLatestDailyPixel: Date?
    public var setLatestWeeklyPixel: Date?
    public var setLatestMonthlyPixel: Date?

    public init() {}

    public func markDailyPixelSent() {
        wasDailyPixelSent = true
    }

    public func markWeeklyPixelSent() {
        wasWeeklyPixelSent = true
    }

    public func markMonthlyPixelSent() {
        wasMonthlyPixelSent = true
    }

    public func getLatestDailyPixel() -> Date? {
        wasGetLatestDailyPixelCalled = true
        return setLatestDailyPixel
    }

    public func getLatestWeeklyPixel() -> Date? {
        wasGetLatestWeeklyPixelCalled = true
        return setLatestWeeklyPixel
    }

    public func getLatestMonthlyPixel() -> Date? {
        wasGetLatestMonthlyPixelCalled = true
        return setLatestMonthlyPixel
    }

    public func clear() {
        wasDailyPixelSent = false
        wasWeeklyPixelSent = false
        wasMonthlyPixelSent = false
        wasGetLatestDailyPixelCalled = false
        wasGetLatestWeeklyPixelCalled = false
        wasGetLatestMonthlyPixelCalled = false
        setLatestDailyPixel = nil
        setLatestWeeklyPixel = nil
        setLatestMonthlyPixel = nil
    }
}

public final class MockDataBrokerProtectionEventPixelsRepository: DataBrokerProtectionEventPixelsRepository {

    public var wasMarkWeeklyPixelSentCalled = false
    public var customGetLatestWeeklyPixel: Date?

    public init() {}

    public func markWeeklyPixelSent() {
        wasMarkWeeklyPixelSentCalled = true
    }

    public func getLatestWeeklyPixel() -> Date? {
        return customGetLatestWeeklyPixel
    }

    public func markInitialScansTotalDurationPixelSent() {
    }

    public func markInitialScansStarted() {
    }

    public func hasInitialScansTotalDurationPixelBeenSent() -> Bool {
        return false
    }

    public var customInitialScansStartDate: Date?

    public func initialScansStartDate() -> Date? {
        return customInitialScansStartDate
    }

    public func clear() {
        wasMarkWeeklyPixelSentCalled = false
        customGetLatestWeeklyPixel = nil
        customInitialScansStartDate = nil
    }
}

public final class MockDataBrokerProtectionCustomOptOutStatsProvider: DataBrokerProtectionCustomOptOutStatsProvider {

    var customStatsWasCalled = false
    var customStatsToReturn = CustomOptOutStats(customIndividualDataBrokerStat: [], customAggregateBrokersStat: CustomAggregateBrokersStat(optoutSubmitSuccessRate: 0))
    public private(set) var requestedWindows: [(startDate: Date?, endDate: Date)] = []

    public init() {}

    public func customOptOutStats(startDate: Date?, endDate: Date, andQueryData queryData: [BrokerProfileQueryData]) -> CustomOptOutStats {
        customStatsWasCalled = true
        requestedWindows.append((startDate: startDate, endDate: endDate))
        return customStatsToReturn
    }
}

public final class MockActionsHandler: ActionsHandler {

    public var didCallNextAction = false

    public init(stepType: StepType = .scan) {
        let step = Step(type: stepType, actions: [])
        super.init(stepType: step.type, actions: step.actions)
    }

    public override func nextAction() -> (any Action)? {
        didCallNextAction = true
        return nil
    }
}

private extension String {
    static func random(length: Int) -> String {
        let characters = "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789"
        return String((0..<length).map { _ in characters.randomElement()! })
    }
}

private extension Int {
    static func randomBirthdate() -> Int {
        Int.random(in: 1960...2000)
    }
}

public extension Int64 {
    static func randomValues(ofLength length: Int = 20, start: Int64 = 1001, end: Int64 = 2000) -> [Int64] {
        [0..<length].map { _ in
            Int64.random(in: start..<end)
        }
    }
}

private extension Data {
    static func randomStringData(length: Int) -> Data {
        String.random(length: length).data(using: .utf8)!
    }

    static func randomBirthdateData() -> Data {
        String(Int.randomBirthdate()).data(using: .utf8)!
    }

    static func randomEventData(length: Int) -> Data {
        return .randomStringData(length: length)
    }
}

extension Date {
    static func random() -> Date {
        let currentTime = Date().timeIntervalSince1970
        let randomTimeInterval = TimeInterval.random(in: 0..<currentTime)
        return Date(timeIntervalSince1970: randomTimeInterval)
    }
}

public extension ProfileQueryDB {
    static func random(withProfileIds profileIds: [Int64]) -> [ProfileQueryDB] {
        profileIds.map {
            ProfileQueryDB(id: nil, profileId: $0,
                           first: .randomStringData(length: 4),
                           last: .randomStringData(length: 4),
                           middle: nil,
                           suffix: nil,
                           city: .randomStringData(length: 4),
                           state: .randomStringData(length: 4), street: .randomStringData(length: 4),
                           zipCode: nil,
                           phone: nil,
                           birthYear: Data.randomBirthdateData(),
                           deprecated: Bool.random())
        }
    }
}

public extension BrokerDB {
    static func random(count: Int) -> [BrokerDB] {
        [0..<count].map {
            BrokerDB(id: nil, name: .random(length: 4),
                     json: try! JSONSerialization.data(withJSONObject: [:], options: []),
                     version: "\($0).\($0).\($0)",
                     url: "www.testbroker.com",
                     eTag: "",
                     removedAt: nil
            )
        }
    }

    static func random(name: String? = nil, removedAt: Date? = nil) -> BrokerDB {
        BrokerDB(
            id: nil,
            name: name ?? .random(length: 6),
            json: try! JSONSerialization.data(withJSONObject: [:], options: []),
            version: "1.0.0",
            url: "www.\(name?.lowercased() ?? "test")broker.com",
            eTag: "test-etag",
            removedAt: removedAt
        )
    }
}

public extension ScanHistoryEventDB {
    static func random(withBrokerIds brokerIds: [Int64], profileQueryIds: [Int64]) -> [ScanHistoryEventDB] {
        brokerIds.flatMap { brokerId in
            profileQueryIds.map { profileQueryId in
                ScanHistoryEventDB(
                    brokerId: brokerId,
                    profileQueryId: profileQueryId,
                    event: .randomEventData(length: 8),
                    timestamp: .random()
                )
            }
        }
    }
}

public extension OptOutHistoryEventDB {
    static func random(withBrokerIds brokerIds: [Int64], profileQueryIds: [Int64], extractedProfileIds: [Int64]) -> [OptOutHistoryEventDB] {
        brokerIds.flatMap { brokerId in
            profileQueryIds.flatMap { profileQueryId in
                extractedProfileIds.map { extractedProfileId in
                    OptOutHistoryEventDB(
                        brokerId: brokerId,
                        profileQueryId: profileQueryId,
                        extractedProfileId: extractedProfileId,
                        event: .randomEventData(length: 8),
                        timestamp: .random()
                    )
                }
            }
        }
    }
}

public extension ExtractedProfileDB {
    static func random(withBrokerIds brokerIds: [Int64], profileQueryIds: [Int64]) -> [ExtractedProfileDB] {
        brokerIds.flatMap { brokerId in
            profileQueryIds.map { profileQueryId in
                ExtractedProfileDB(
                    id: nil,
                    brokerId: brokerId,
                    profileQueryId: profileQueryId,
                    profile: .randomEventData(length: 50),
                    removedDate: Bool.random() ? .random() : nil
                )
            }
        }
    }
}

public struct MockMigrationsProvider: DataBrokerProtectionDatabaseMigrationsProvider {
    public static var didCallV2Migrations = false
    public static var didCallV3Migrations = false
    public static var didCallV4Migrations = false
    public static var didCallV5Migrations = false
    public static var didCallV6Migrations = false
    public static var didCallV7Migrations = false
    public static var didCallV8Migrations = false
    public static var didCallV9Migrations = false
    public static var didCallV10Migrations = false

    public static var v2Migrations: (inout GRDB.DatabaseMigrator) throws -> Void {
        didCallV2Migrations = true
        return { _ in }
    }

    public static var v3Migrations: (inout GRDB.DatabaseMigrator) throws -> Void {
        didCallV3Migrations = true
        return { _ in }
    }

    public static var v4Migrations: (inout GRDB.DatabaseMigrator) throws -> Void {
        didCallV4Migrations = true
        return { _ in }
    }

    public static var v5Migrations: (inout GRDB.DatabaseMigrator) throws -> Void {
        didCallV5Migrations = true
        return { _ in }
    }

    public static var v6Migrations: (inout GRDB.DatabaseMigrator) throws -> Void {
        didCallV6Migrations = true
        return { _ in }
    }

    public static var v7Migrations: (inout GRDB.DatabaseMigrator) throws -> Void {
        didCallV7Migrations = true
        return { _ in }
    }

    public static var v8Migrations: (inout GRDB.DatabaseMigrator) throws -> Void {
        didCallV8Migrations = true
        return { _ in }
    }

    public static var v9Migrations: (inout GRDB.DatabaseMigrator) throws -> Void {
        didCallV9Migrations = true
        return { _ in }
    }

    public static var v10Migrations: (inout GRDB.DatabaseMigrator) throws -> Void {
        didCallV10Migrations = true
        return { _ in }
    }
}

public final class MockScanSubJobWebRunner: BrokerProfileScanSubJobWebRunning {
    public var shouldScanThrow = false
    public var scanResults = [ExtractedProfile]()
    public var wasScanCalled = false
    public var scanHandler: (() async throws -> [ExtractedProfile])?

    public init() { }

    public func scan(showWebView: Bool,
                     shouldRunNextStep: @escaping () -> Bool) async throws -> [ExtractedProfile] {
        wasScanCalled = true

        if let scanHandler {
            return try await scanHandler()
        } else if shouldScanThrow {
            throw DataBrokerProtectionError.unknown("Test error")
        } else {
            return scanResults
        }
    }

    public func clear() {
        shouldScanThrow = false
        scanResults.removeAll()
        wasScanCalled = false
        scanHandler = nil
    }
}

public final class MockOptOutSubJobWebRunner: BrokerProfileOptOutSubJobWebProtocol {
    public var shouldOptOutThrow: (Int) -> Bool = { _ in false }
    public var wasOptOutCalled = false
    public var attemptCount = 0
    public var optOutHandler: (() async throws -> Void)?

    public init() { }

    public func optOut(extractedProfile: ExtractedProfile,
                       showWebView: Bool,
                       shouldRunNextStep: @escaping () -> Bool) async throws {
        wasOptOutCalled = true
        attemptCount += 1

        if let optOutHandler {
            try await optOutHandler()
        } else if shouldOptOutThrow(attemptCount) {
            throw DataBrokerProtectionError.unknown("Test error")
        }
    }

    public func run(inputValue: ExtractedProfile,
                    webViewHandler: WebViewHandler?,
                    actionsHandler: ActionsHandler?,
                    showWebView: Bool) async throws {
        wasOptOutCalled = true
        attemptCount += 1

        if shouldOptOutThrow(attemptCount) {
            throw DataBrokerProtectionError.unknown("Test error")
        }
    }

    public func clear() {
        shouldOptOutThrow = { _ in false }
        wasOptOutCalled = false
        attemptCount = 0
        optOutHandler = nil
    }
}

public extension OptOutJobData {

    static func mock(with extractedProfile: ExtractedProfile) -> OptOutJobData {
        .init(brokerId: 1, profileQueryId: 1, createdDate: Date(), historyEvents: [HistoryEvent](), attemptCount: 0, extractedProfile: extractedProfile)
    }

    static func mock(attemptCount: Int64, preferredRunDate: Date? = nil) -> OptOutJobData {
        .init(
            brokerId: 1,
            profileQueryId: 1,
            createdDate: Date(),
            preferredRunDate: preferredRunDate,
            historyEvents: [],
            attemptCount: attemptCount,
            extractedProfile: .mockWithoutRemovedDate
        )
    }
}

public extension DataBroker {

    static var mock: DataBroker {
        DataBroker(
            id: 1,
            name: "Test broker",
            url: "testbroker.com",
            steps: [
                Step(type: .scan, actions: [Action]()),
                Step(type: .optOut, actions: [Action]())
            ],
            version: "1.0",
            schedulingConfig: DataBrokerScheduleConfig(
                retryError: 0,
                confirmOptOutScan: 0,
                maintenanceScan: 0,
                maxAttempts: -1
            ),
            optOutUrl: "",
            eTag: "",
            removedAt: nil
        )
    }

    static var mockWithEmailConfirmation: DataBroker {
        DataBroker(
            id: 1,
            name: "Test broker",
            url: "testbroker.com",
            steps: [
                Step(type: .scan, actions: []),
                Step(
                    type: .optOut,
                    actions: [
                        EmailConfirmationAction(
                            id: "emailConfirmation",
                            actionType: .emailConfirmation,
                            pollingTime: 30
                        )
                    ]
                )
            ],
            version: "1.0",
            schedulingConfig: DataBrokerScheduleConfig(
                retryError: 0,
                confirmOptOutScan: 0,
                maintenanceScan: 0,
                maxAttempts: -1
            ),
            optOutUrl: "",
            eTag: "",
            removedAt: nil
        )
    }

    static var removedMock: DataBroker {
        DataBroker(
            id: 2,
            name: "Removed Test broker",
            url: "removedtestbroker.com",
            steps: [
                Step(type: .scan, actions: [Action]()),
                Step(type: .optOut, actions: [Action]())
            ],
            version: "1.0",
            schedulingConfig: DataBrokerScheduleConfig(
                retryError: 0,
                confirmOptOutScan: 0,
                maintenanceScan: 0,
                maxAttempts: -1
            ),
            optOutUrl: "",
            eTag: "",
            removedAt: Date()
        )
    }

    static var mockWithParentOptOut: DataBroker {
        DataBroker(
            id: 1,
            name: "Test broker",
            url: "testbroker.com",
            steps: [
                Step(type: .scan, actions: [Action]()),
                Step(type: .optOut, actions: [Action](), optOutType: .parentSiteOptOut)
            ],
            version: "1.0",
            schedulingConfig: DataBrokerScheduleConfig(
                retryError: 0,
                confirmOptOutScan: 0,
                maintenanceScan: 0,
                maxAttempts: -1
            ),
            parent: "some",
            optOutUrl: "",
            eTag: "",
            removedAt: nil
        )
    }

    static var mockWithoutId: DataBroker {
        DataBroker(
            name: "Test broker",
            url: "testbroker.com",
            steps: [Step](),
            version: "1.0",
            schedulingConfig: DataBrokerScheduleConfig(
                retryError: 0,
                confirmOptOutScan: 0,
                maintenanceScan: 0,
                maxAttempts: -1
            ),
            optOutUrl: "",
            eTag: "",
            removedAt: nil
        )
    }

    static func mockWithDefaults(id: Int64? = 1,
                                 name: String = "TestBroker",
                                 url: String = "testbroker.com",
                                 steps: [Step] = [],
                                 version: String = "1.0",
                                 schedulingConfig: DataBrokerScheduleConfig = DataBrokerScheduleConfig(
                                    retryError: 0,
                                    confirmOptOutScan: 0,
                                    maintenanceScan: 0,
                                    maxAttempts: -1),
                                 parent: String? = nil,
                                 mirrorSites: [MirrorSite] = [MirrorSite](),
                                 optOutUrl: String = "testbroker.com/optout",
                                 eTag: String = "",
                                 removedAt: Date? = nil) -> DataBroker {
        return DataBroker(
            id: id,
            name: name,
            url: url,
            steps: steps,
            version: version,
            schedulingConfig: schedulingConfig,
            parent: parent,
            mirrorSites: mirrorSites,
            optOutUrl: optOutUrl,
            eTag: eTag,
            removedAt: removedAt)
    }

    static func mock(withId id: Int64) -> DataBroker {
        DataBroker(
            id: id,
            name: "Test broker",
            url: "testbroker.com",
            steps: [Step](),
            version: "1.0",
            schedulingConfig: DataBrokerScheduleConfig(
                retryError: 0,
                confirmOptOutScan: 0,
                maintenanceScan: 0,
                maxAttempts: -1
            ),
            optOutUrl: "",
            eTag: "",
            removedAt: nil
        )
    }

    static func mockWithURL(_ url: String) -> DataBroker {
        .init(name: "Test",
              url: url,
              steps: [Step](),
              version: "1.0",
              schedulingConfig: DataBrokerScheduleConfig(
                retryError: 0,
                confirmOptOutScan: 0,
                maintenanceScan: 0,
                maxAttempts: -1
              ),
              optOutUrl: "",
              eTag: "",
              removedAt: nil
        )
    }

    static func mockWith(mirroSites: [MirrorSite]) -> DataBroker {
        DataBroker(
            id: 1,
            name: "Test broker",
            url: "testbroker.com",
            steps: [
                Step(type: .scan, actions: [Action]()),
                Step(type: .optOut, actions: [Action]())
            ],
            version: "1.0",
            schedulingConfig: DataBrokerScheduleConfig(
                retryError: 0,
                confirmOptOutScan: 0,
                maintenanceScan: 0,
                maxAttempts: -1
            ),
            mirrorSites: mirroSites,
            optOutUrl: "",
            eTag: "",
            removedAt: nil
        )
    }

    static func mockWithId(_ id: Int64, url: String, removedAt: Date?) -> DataBroker {
        DataBroker(
            id: id,
            name: "Test broker \(id)",
            url: url,
            steps: [
                Step(type: .scan, actions: [Action]()),
                Step(type: .optOut, actions: [Action]())
            ],
            version: "1.0",
            schedulingConfig: DataBrokerScheduleConfig(
                retryError: 0,
                confirmOptOutScan: 0,
                maintenanceScan: 0,
                maxAttempts: -1
            ),
            mirrorSites: [],
            optOutUrl: "",
            eTag: "",
            removedAt: removedAt
        )
    }
}

public extension ScanJobData {
    static var mockWithRecentScan: ScanJobData {
        .init(
            brokerId: 1,
            profileQueryId: 1,
            preferredRunDate: nil,
            historyEvents: [HistoryEvent.mock(type: .scanStarted, date: Date())]
        )
    }

    static var mockWithOldScan: ScanJobData {
        .init(
            brokerId: 1,
            profileQueryId: 1,
            preferredRunDate: nil,
            historyEvents: [HistoryEvent.mock(type: .scanStarted, date: Calendar.current.date(byAdding: .day, value: -10, to: Date()) ?? Date())]
        )
    }
}

public extension OptOutJobData {
    static var mockWithSuccessfulOptOut: OptOutJobData {
        .init(
            brokerId: 1,
            profileQueryId: 1,
            createdDate: Date(),
            historyEvents: [HistoryEvent.mock(type: .optOutConfirmed, date: Date())],
            attemptCount: 1,
            submittedSuccessfullyDate: Date(),
            extractedProfile: .mockWithoutRemovedDate
        )
    }

    static var mockWithInProgressOptOut: OptOutJobData {
        .init(
            brokerId: 1,
            profileQueryId: 1,
            createdDate: Date(),
            historyEvents: [HistoryEvent.mock(type: .optOutRequested, date: Date())],
            attemptCount: 1,
            submittedSuccessfullyDate: Date(),
            extractedProfile: .mockWithoutRemovedDate
        )
    }
}

public extension ExtractedProfile {

    static var mockWithRemovedDate: ExtractedProfile {
        ExtractedProfile(id: 1, name: "Some name", profileUrl: "someURL", removedDate: Date(), identifier: "someURL")
    }

    static var mockWithoutRemovedDate: ExtractedProfile {
        ExtractedProfile(id: 1, name: "Some name", profileUrl: "someURL", identifier: "someURL")
    }

    static var mockWithoutId: ExtractedProfile {
        ExtractedProfile(name: "Some name", profileUrl: "someOtherURL", identifier: "someOtherURL")
    }

    static func mockWithRemoveDate(_ date: Date) -> ExtractedProfile {
        ExtractedProfile(id: 1, name: "Some name", profileUrl: "someURL", removedDate: date, identifier: "someURL")
    }

    static func mockWithName(_ name: String, alternativeNames: [String]? = nil, age: String, addresses: [AddressCityState], relatives: [String]? = nil) -> ExtractedProfile {
        ExtractedProfile(id: 1, name: name, alternativeNames: [], addressFull: nil, addresses: addresses, phoneNumbers: nil, relatives: nil, profileUrl: "someUrl", age: age, identifier: "someUrl")
    }
}

public extension AttemptInformation {

    static var mock: AttemptInformation {
        AttemptInformation(extractedProfileId: 1,
                           dataBroker: "broker",
                           attemptId: UUID().uuidString,
                           lastStageDate: Date(),
                           startDate: Date())
    }
}

public final class MockWebViewHandler: NSObject, WebViewHandler {
    public func initializeWebView(showWebView: Bool) async {
    }

    public func load(url: URL) async throws {
    }

    public func takeSnaphost(path: String, fileName: String) async throws {
    }

    public func saveHTML(path: String, fileName: String) async throws {
    }

    public func waitForWebViewLoad() async throws {
    }

    public func finish() async {
    }

    public func execute(action: Action, ofType stepType: StepType?, data: CCFRequestData) async {
    }

    public func evaluateJavaScript(_ javaScript: String) async throws {
    }

    public func setCookies(_ cookies: [HTTPCookie]) async {
    }
}

// MARK: - DBPWebViewContentBlockingMock

public final class DBPWebViewContentBlockingMock: DBPWebViewContentBlocking {
    public var contentRuleLists: [WKContentRuleList]
    public var surrogateTrackerData: TrackerData?

    public init(contentRuleLists: [WKContentRuleList] = [], surrogateTrackerData: TrackerData? = nil) {
        self.contentRuleLists = contentRuleLists
        self.surrogateTrackerData = surrogateTrackerData
    }
}

// swiftlint:enable force_try
// swiftlint:enable identifier_name
// swiftlint:enable large_tuple
