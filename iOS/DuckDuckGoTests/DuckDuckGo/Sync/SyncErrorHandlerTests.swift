//
//  SyncErrorHandlerTests.swift
//  DuckDuckGo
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

import XCTest
import CoreData
import DDGSync
import Combine
import Networking
import PixelKit
@testable import DuckDuckGo
@testable import AppEnvironment

final class SyncErrorHandlerTests: XCTestCase {

    var cancellables: Set<AnyCancellable>!
    var handler: SyncErrorHandler!
    var alertPresenter: CapturingAlertPresenter!
    let userDefaults = UserDefaults.app

    override func setUp() {
        super.setUp()
        UserDefaultsWrapper<Any>.clearAll()
        userDefaults.synchronize()
        cancellables = []
        alertPresenter = CapturingAlertPresenter()
        handler = SyncErrorHandler()
        handler.alertPresenter = alertPresenter
    }

    override func tearDown() {
        UserDefaultsWrapper<Any>.clearAll()
        cancellables = nil
        alertPresenter = nil
        handler = nil
        super.tearDown()
    }

    func testInitialization_DefaultsNotSet() {
        let handler = SyncErrorHandler()
        XCTAssertFalse(handler.isSyncBookmarksPaused)
        XCTAssertFalse(handler.isSyncCredentialsPaused)
        XCTAssertFalse(handler.isSyncCreditCardsPaused)
        XCTAssertFalse(handler.isSyncPaused)
    }

    func test_WhenIsSyncBookmarksPaused_ThenSyncPausedChangedPublisherIsTriggered() async {
        let expectation = XCTestExpectation(description: "syncPausedChangedPublisher")
        handler.syncPausedChangedPublisher
            .sink { _ in
                expectation.fulfill()
            }
            .store(in: &cancellables)

        handler.handleBookmarkError(SyncError.unexpectedStatusCode(409))

        await self.fulfillment(of: [expectation], timeout: 4.0)
        XCTAssertTrue(handler.isSyncBookmarksPaused)
    }

    func test_WhenIsSyncCredentialsPaused_ThenSyncPausedChangedPublisherIsTriggered() async {
        let expectation = XCTestExpectation(description: "syncPausedChangedPublisher")
        handler.syncPausedChangedPublisher
            .sink { _ in
                expectation.fulfill()
            }
            .store(in: &cancellables)

        handler.handleCredentialError(SyncError.unexpectedStatusCode(409))

        await self.fulfillment(of: [expectation], timeout: 4.0)
        XCTAssertTrue(handler.isSyncCredentialsPaused)
    }

    func test_WhenIsSyncCreditCardsPaused_ThenSyncPausedChangedPublisherIsTriggered() async {
        let expectation = XCTestExpectation(description: "syncPausedChangedPublisher")
        handler.syncPausedChangedPublisher
            .sink { _ in
                expectation.fulfill()
            }
            .store(in: &cancellables)

        handler.handleCreditCardsError(SyncError.unexpectedStatusCode(409))

        await self.fulfillment(of: [expectation], timeout: 4.0)
        XCTAssertTrue(handler.isSyncCreditCardsPaused)
    }

    func test_WhenIsSyncPaused_ThenSyncPausedChangedPublisherIsTriggered() async {
        let expectation = XCTestExpectation(description: "syncPausedChangedPublisher")

        handler.syncPausedChangedPublisher
            .sink { _ in
                expectation.fulfill()
            }
            .store(in: &cancellables)

        handler.handleBookmarkError(SyncError.unexpectedStatusCode(401))

        await self.fulfillment(of: [expectation], timeout: 4.0)
        XCTAssertTrue(handler.isSyncPaused)
    }

    func test_WhenHandleBookmarksError409_ThenIsSyncBookmarksPausedIsUpdatedToTrue() async {
        let error = SyncError.unexpectedStatusCode(409)

        handler.handleBookmarkError(error)

        XCTAssertTrue(handler.isSyncBookmarksPaused)
        XCTAssertFalse(handler.isSyncCredentialsPaused)
        XCTAssertFalse(handler.isSyncCreditCardsPaused)
        XCTAssertFalse(handler.isSyncPaused)
    }

    func test_WhenHandleCredentialsError409_ThenIsSyncCredentialsPausedIsUpdatedToTrue() async {
        let error = SyncError.unexpectedStatusCode(409)

        handler.handleCredentialError(error)

        XCTAssertFalse(handler.isSyncBookmarksPaused)
        XCTAssertTrue(handler.isSyncCredentialsPaused)
        XCTAssertFalse(handler.isSyncCreditCardsPaused)
        XCTAssertFalse(handler.isSyncPaused)
    }

    func test_WhenHandleCreditCardsError409_ThenIsSyncCreditCardsPausedIsUpdatedToTrue() async {
        let error = SyncError.unexpectedStatusCode(409)

        handler.handleCreditCardsError(error)

        XCTAssertFalse(handler.isSyncBookmarksPaused)
        XCTAssertFalse(handler.isSyncCredentialsPaused)
        XCTAssertTrue(handler.isSyncCreditCardsPaused)
        XCTAssertFalse(handler.isSyncPaused)
    }

    func test_WhenHandleBookmarksError413_ThenIsSyncBookmarksPausedIsUpdatedToTrue() async {
        let error = SyncError.unexpectedStatusCode(413)

        handler.handleBookmarkError(error)

        XCTAssertTrue(handler.isSyncBookmarksPaused)
        XCTAssertFalse(handler.isSyncCredentialsPaused)
        XCTAssertFalse(handler.isSyncCreditCardsPaused)
        XCTAssertFalse(handler.isSyncPaused)
    }

    func test_WhenHandleCredentialsError413_ThenIsSyncCredentialsPausedIsUpdatedToTrue() async {
        let error = SyncError.unexpectedStatusCode(413)

        handler.handleCredentialError(error)

        XCTAssertFalse(handler.isSyncBookmarksPaused)
        XCTAssertTrue(handler.isSyncCredentialsPaused)
        XCTAssertFalse(handler.isSyncCreditCardsPaused)
        XCTAssertFalse(handler.isSyncPaused)
    }

    func test_WhenHandleCreditCardsError413_ThenIsSyncCreditCardsPausedIsUpdatedToTrue() async {
        let error = SyncError.unexpectedStatusCode(413)

        handler.handleCreditCardsError(error)

        XCTAssertFalse(handler.isSyncBookmarksPaused)
        XCTAssertFalse(handler.isSyncCredentialsPaused)
        XCTAssertTrue(handler.isSyncCreditCardsPaused)
        XCTAssertFalse(handler.isSyncPaused)
    }

    func test_WhenHandleBookmarksError401_ThenIsSyncPausedIsUpdatedToTrue() async {
        let error = SyncError.unexpectedStatusCode(401)

        handler.handleBookmarkError(error)

        XCTAssertFalse(handler.isSyncBookmarksPaused)
        XCTAssertFalse(handler.isSyncCredentialsPaused)
        XCTAssertFalse(handler.isSyncCreditCardsPaused)
        XCTAssertTrue(handler.isSyncPaused)
    }

    func test_WhenHandleCredentialsError401_ThenIsSyncIsPausedIsUpdatedToTrue() async {
        let error = SyncError.unexpectedStatusCode(401)

        handler.handleCredentialError(error)

        XCTAssertFalse(handler.isSyncBookmarksPaused)
        XCTAssertFalse(handler.isSyncCredentialsPaused)
        XCTAssertFalse(handler.isSyncCreditCardsPaused)
        XCTAssertTrue(handler.isSyncPaused)
    }

    func test_WhenHandleCreditCardsError401_ThenIsSyncIsPausedIsUpdatedToTrue() async {
        let error = SyncError.unexpectedStatusCode(401)

        handler.handleCreditCardsError(error)

        XCTAssertFalse(handler.isSyncBookmarksPaused)
        XCTAssertFalse(handler.isSyncCredentialsPaused)
        XCTAssertFalse(handler.isSyncCreditCardsPaused)
        XCTAssertTrue(handler.isSyncPaused)
    }

    func test_WhenHandleBookmarksError418_ThenIsSyncPausedIsUpdatedToTrue() async {
        let error = SyncError.unexpectedStatusCode(418)

        handler.handleBookmarkError(error)

        XCTAssertFalse(handler.isSyncBookmarksPaused)
        XCTAssertFalse(handler.isSyncCredentialsPaused)
        XCTAssertFalse(handler.isSyncCreditCardsPaused)
        XCTAssertTrue(handler.isSyncPaused)
    }

    func test_WhenHandleCredentialsError418_ThenIsSyncIsPausedIsUpdatedToTrue() async {
        let error = SyncError.unexpectedStatusCode(418)

        handler.handleCredentialError(error)

        XCTAssertFalse(handler.isSyncBookmarksPaused)
        XCTAssertFalse(handler.isSyncCredentialsPaused)
        XCTAssertFalse(handler.isSyncCreditCardsPaused)
        XCTAssertTrue(handler.isSyncPaused)
    }

    func test_WhenHandleCreditCardsError418_ThenIsSyncIsPausedIsUpdatedToTrue() async {
        let error = SyncError.unexpectedStatusCode(418)

        handler.handleCreditCardsError(error)

        XCTAssertFalse(handler.isSyncBookmarksPaused)
        XCTAssertFalse(handler.isSyncCredentialsPaused)
        XCTAssertFalse(handler.isSyncCreditCardsPaused)
        XCTAssertTrue(handler.isSyncPaused)
    }

    func test_WhenHandleBookmarksError429_ThenIsSyncPausedIsUpdatedToTrue() async {
        let error = SyncError.unexpectedStatusCode(429)

        handler.handleBookmarkError(error)

        XCTAssertFalse(handler.isSyncBookmarksPaused)
        XCTAssertFalse(handler.isSyncCredentialsPaused)
        XCTAssertFalse(handler.isSyncCreditCardsPaused)
        XCTAssertTrue(handler.isSyncPaused)
    }

    func test_WhenHandleCredentialsError429_ThenIsSyncIsPausedIsUpdatedToTrue() async {
        let error = SyncError.unexpectedStatusCode(429)

        handler.handleCredentialError(error)

        XCTAssertFalse(handler.isSyncBookmarksPaused)
        XCTAssertFalse(handler.isSyncCredentialsPaused)
        XCTAssertFalse(handler.isSyncCreditCardsPaused)
        XCTAssertTrue(handler.isSyncPaused)
    }

    func test_WhenHandleCreditCardsError429_ThenIsSyncIsPausedIsUpdatedToTrue() async {
        let error = SyncError.unexpectedStatusCode(429)

        handler.handleCreditCardsError(error)

        XCTAssertFalse(handler.isSyncBookmarksPaused)
        XCTAssertFalse(handler.isSyncCredentialsPaused)
        XCTAssertFalse(handler.isSyncCreditCardsPaused)
        XCTAssertTrue(handler.isSyncPaused)
    }

    func test_WhenHandleBookmarksError400_ThenIsSyncPausedIsUpdatedToTrue() async {
        let error = SyncError.unexpectedStatusCode(400)

        handler.handleBookmarkError(error)

        XCTAssertTrue(handler.isSyncBookmarksPaused)
        XCTAssertFalse(handler.isSyncCredentialsPaused)
        XCTAssertFalse(handler.isSyncCreditCardsPaused)
        XCTAssertFalse(handler.isSyncPaused)
    }

    func test_WhenHandleCredentialsError400_ThenIsSyncIsPausedIsUpdatedToTrue() async {
        let error = SyncError.unexpectedStatusCode(400)

        handler.handleCredentialError(error)

        XCTAssertFalse(handler.isSyncBookmarksPaused)
        XCTAssertTrue(handler.isSyncCredentialsPaused)
        XCTAssertFalse(handler.isSyncCreditCardsPaused)
        XCTAssertFalse(handler.isSyncPaused)
    }

    func test_WhenHandleCreditCardsError400_ThenIsSyncIsPausedIsUpdatedToTrue() async {
        let error = SyncError.unexpectedStatusCode(400)

        handler.handleCreditCardsError(error)

        XCTAssertFalse(handler.isSyncBookmarksPaused)
        XCTAssertFalse(handler.isSyncCredentialsPaused)
        XCTAssertTrue(handler.isSyncCreditCardsPaused)
        XCTAssertFalse(handler.isSyncPaused)
    }

    func test_WhenHandleBookmarksError409_AndHandlerIsReinitialised_ThenErrorIsStillPresent() async {
        let error = SyncError.unexpectedStatusCode(409)

        handler.handleBookmarkError(error)

        handler = SyncErrorHandler()

        XCTAssertTrue(handler.isSyncBookmarksPaused)
        XCTAssertFalse(handler.isSyncCredentialsPaused)
        XCTAssertFalse(handler.isSyncCreditCardsPaused)
        XCTAssertFalse(handler.isSyncPaused)
    }

    func test_WhenHandleCredentialError409_AndHandlerIsReinitialised_ThenErrorIsStillPresent() async {
        let error = SyncError.unexpectedStatusCode(409)

        handler.handleCredentialError(error)

        handler = SyncErrorHandler()

        XCTAssertFalse(handler.isSyncBookmarksPaused)
        XCTAssertTrue(handler.isSyncCredentialsPaused)
        XCTAssertFalse(handler.isSyncCreditCardsPaused)
        XCTAssertFalse(handler.isSyncPaused)
    }

    func test_WhenHandleCreditCardsError409_AndHandlerIsReinitialised_ThenErrorIsStillPresent() async {
        let error = SyncError.unexpectedStatusCode(409)

        handler.handleCreditCardsError(error)

        handler = SyncErrorHandler()

        XCTAssertFalse(handler.isSyncBookmarksPaused)
        XCTAssertFalse(handler.isSyncCredentialsPaused)
        XCTAssertTrue(handler.isSyncCreditCardsPaused)
        XCTAssertFalse(handler.isSyncPaused)
    }

    func test_WhenHandleCredentialError429_AndHandlerIsReinitialised_ThenErrorIsStillPresent() async {
        let error = SyncError.unexpectedStatusCode(429)

        handler.handleCredentialError(error)

        handler = SyncErrorHandler()

        XCTAssertFalse(handler.isSyncBookmarksPaused)
        XCTAssertFalse(handler.isSyncCredentialsPaused)
        XCTAssertFalse(handler.isSyncCreditCardsPaused)
        XCTAssertTrue(handler.isSyncPaused)
    }

    func test_WhenHandleCreditCardsError429_AndHandlerIsReinitialised_ThenErrorIsStillPresent() async {
        let error = SyncError.unexpectedStatusCode(429)

        handler.handleCreditCardsError(error)

        handler = SyncErrorHandler()

        XCTAssertFalse(handler.isSyncBookmarksPaused)
        XCTAssertFalse(handler.isSyncCredentialsPaused)
        XCTAssertFalse(handler.isSyncCreditCardsPaused)
        XCTAssertTrue(handler.isSyncPaused)
    }

    func test_whenSyncBookmarksSucced_ThenDateSaved() async {
        handler.syncBookmarksSucceded()
        let actualTime =  handler.lastSyncSuccessTime
        let currentTime = Date()
        let timeDifference = currentTime.timeIntervalSince(actualTime ?? Date(timeIntervalSince1970: 0))

        XCTAssertNotNil(actualTime)
        XCTAssertTrue(abs(timeDifference) <= 10)
    }

    func test_whenCredentialsSucced_ThenDateSaved() async {
        handler.syncCredentialsSucceded()
        let actualTime =  handler.lastSyncSuccessTime
        let currentTime = Date()
        let timeDifference = currentTime.timeIntervalSince(actualTime ?? Date(timeIntervalSince1970: 0))

        XCTAssertNotNil(actualTime)
        XCTAssertTrue(abs(timeDifference) <= 10)
    }

    func test_whenCreditCardsSucced_ThenDateSaved() async {
        handler.syncCreditCardsSucceded()
        let actualTime =  handler.lastSyncSuccessTime
        let currentTime = Date()
        let timeDifference = currentTime.timeIntervalSince(actualTime ?? Date(timeIntervalSince1970: 0))

        XCTAssertNotNil(actualTime)
        XCTAssertTrue(abs(timeDifference) <= 10)
    }

    func test_whenSyncTurnedOff_errorsAreReset() async {
        handler.handleCredentialError(_:)(SyncError.unexpectedStatusCode(409))
        handler.handleCreditCardsError(_:)(SyncError.unexpectedStatusCode(409))
        handler.handleBookmarkError(_:)(SyncError.unexpectedStatusCode(409))
        handler.handleBookmarkError(_:)(SyncError.unexpectedStatusCode(401))

        handler.syncDidTurnOff()

        XCTAssertFalse(handler.isSyncBookmarksPaused)
        XCTAssertFalse(handler.isSyncCredentialsPaused)
        XCTAssertFalse(handler.isSyncCreditCardsPaused)
        XCTAssertFalse(handler.isSyncPaused)

        XCTAssertNil(handler.lastSyncSuccessTime)
        XCTAssertFalse(handler.didShowBookmarksSyncPausedError)
        XCTAssertFalse(handler.didShowCredentialsSyncPausedError)
        XCTAssertFalse(handler.didShowCreditCardsSyncPausedError)
        XCTAssertFalse(handler.didShowInvalidLoginSyncPausedError)
        XCTAssertNil(handler.lastErrorNotificationTime)
        XCTAssertEqual(handler.nonActionableErrorCount, 0)
    }

    func test_whenURLSessionErrorHandled_thenFailedPixelReportsUnderlyingErrorChain() {
        let cfNetworkError = NSError(domain: "kCFErrorDomainCFNetwork", code: -72000)
        let urlError = NSError(domain: NSURLErrorDomain, code: NSURLErrorNetworkConnectionLost, userInfo: [NSUnderlyingErrorKey: cfNetworkError])

        let parameters = errorParameters(ofPixelNamed: "m_d_sync_bookmarks_failed") {
            handler.handleBookmarkError(APIRequest.Error.urlSession(urlError))
        }

        XCTAssertEqual(parameters, ["e": "0",
                                    "d": "Networking.APIRequest.Error",
                                    "ue": "-1005",
                                    "ud": "NSURLErrorDomain",
                                    "ue2": "-72000",
                                    "ud2": "kCFErrorDomainCFNetwork"])
    }

    func test_whenCoreDataErrorHandled_thenFailedPixelReportsCoreDataParameters() {
        let parameters = errorParameters(ofPixelNamed: "m_d_sync_bookmarks_failed") {
            handler.handleBookmarkError(NSError(domain: NSCocoaErrorDomain, code: NSPersistentStoreSaveError))
        }

        XCTAssertEqual(parameters, ["e": "134030",
                                    "d": "NSCocoaErrorDomain",
                                    "errorCount": "1",
                                    "coreDataCode": "134030",
                                    "coreDataDomain": "NSCocoaErrorDomain",
                                    "coreDataEntity": "empty",
                                    "coreDataAttribute": "empty"])
    }

    func test_whenServerErrorHandled_thenFailedPixelReportsStatusCode() {
        let parameters = errorParameters(ofPixelNamed: "m_d_sync_credentials_failed") {
            handler.handleCredentialError(SyncError.unexpectedStatusCode(503))
        }

        XCTAssertEqual(parameters, ["e": "1",
                                    "d": "DDGSync.SyncError",
                                    "ue": "503",
                                    "ud": "HTTPStatus"])
    }

    /// The handler fires through the static `PixelKit.fire`, so the pixel is captured where `PixelKit.shared` sends it.
    private func errorParameters(ofPixelNamed name: String, firedBy action: () -> Void) -> [String: String]? {
        var firedPixels: [String: [String: String]] = [:]
        PixelKit.setUp(dryRun: false,
                       appVersion: "1.0.0",
                       session: "test",
                       defaultHeaders: [:],
                       defaults: UserDefaults(suiteName: "test_\(UUID().uuidString)")!) { firedName, _, parameters, _, _, completion in
            firedPixels[firedName] = parameters
            completion(true, nil)
        }
        defer { PixelKit.tearDown() }

        action()

        let errorKeys: Set = ["e", "d", "ue", "ud", "ue2", "ud2", "c", "errorCount",
                              "coreDataCode", "coreDataDomain", "coreDataEntity", "coreDataAttribute"]
        return firedPixels[name]?.filter { errorKeys.contains($0.key) }
    }
}
