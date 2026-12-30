//
//  StartupEncryptionKeyLoaderTests.swift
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

import CryptoKit
import Foundation
import Security
import Testing
import Utilities

@testable import DuckDuckGo_Privacy_Browser

@MainActor
@Suite("Startup Encryption Key Loader")
struct StartupEncryptionKeyLoaderTests {

    private final class ScriptedKeyStore: EncryptionKeyStoring {
        var results: [Result<SymmetricKey, Error>] = []
        private(set) var readCount = 0
        private(set) var writeCount = 0

        func readKey() throws -> SymmetricKey {
            readCount += 1
            return try (results.count > 1 ? results.removeFirst() : results[0]).get()
        }

        func store(key: SymmetricKey) throws { writeCount += 1 }
        func deleteKey() throws { writeCount += 1 }
    }

    private final class Harness {
        let store = ScriptedKeyStore()
        var time = Date(timeIntervalSince1970: 0)
        var secondsPassedPerWait: TimeInterval?
        var waits: [TimeInterval] = []
        var reportedStatuses: [OSStatus?] = []
        var tryAgainAnswers: [Bool] = []
        var askCount = 0
        var alertError: Int32?

        @MainActor
        func load() -> StartupEncryptionKeyLoader.Outcome {
            StartupEncryptionKeyLoader(
                keyStore: store,
                now: { self.time },
                wait: {
                    self.waits.append($0)
                    self.time += self.secondsPassedPerWait ?? $0
                },
                reportFailure: { self.reportedStatuses.append(($0 as? EncryptionKeyStoreError)?.status) },
                askUser: { _ in
                    self.askCount += 1
                    if let alertError = self.alertError { return .notAsked(alertError: alertError) }
                    let triesAgain = self.tryAgainAnswers.isEmpty ? false : self.tryAgainAnswers.removeFirst()
                    return triesAgain ? .tryAgain : .quit
                }
            ).load()
        }
    }

    private let key = SymmetricKey(size: .bits256)
    private let harness = Harness()

    private func failure(_ status: OSStatus) -> Result<SymmetricKey, Error> {
        .failure(EncryptionKeyStoreError.readFailed(status))
    }

    private func expectLoaded(_ outcome: StartupEncryptionKeyLoader.Outcome, firstFailureStatus: OSStatus?,
                              sourceLocation: SourceLocation = #_sourceLocation) {
        guard case .loaded(let loadedKey, let status) = outcome else {
            Issue.record("Expected a key, got \(outcome)", sourceLocation: sourceLocation)
            return
        }
        #expect(loadedKey == key, sourceLocation: sourceLocation)
        #expect(status == firstFailureStatus, sourceLocation: sourceLocation)
    }

    @available(iOS 16, macOS 13, *)
    @Test("A readable key loads with no wait, report or question", .timeLimit(.minutes(1)))
    func readableKey() {
        harness.store.results = [.success(key)]

        expectLoaded(harness.load(), firstFailureStatus: nil)
        #expect(harness.store.readCount == 1)
        #expect(harness.waits.isEmpty)
        #expect(harness.reportedStatuses.isEmpty)
        #expect(harness.askCount == 0)
    }

    @available(iOS 16, macOS 13, *)
    @Test("A Keychain that becomes available within the window is waited for", .timeLimit(.minutes(1)))
    func transientFailure() {
        harness.store.results = [failure(errAuthorizationInternal), failure(errSecInteractionNotAllowed), .success(key)]

        expectLoaded(harness.load(), firstFailureStatus: errAuthorizationInternal)
        #expect(harness.waits.count == 2)
        #expect(harness.askCount == 0)
    }

    @available(iOS 16, macOS 13, *)
    @Test("A Keychain that stays unavailable is reported once the window ends", .timeLimit(.minutes(1)))
    func transientFailureOutlastsWindow() {
        harness.store.results = [failure(errSecInteractionNotAllowed)]

        guard case .gaveUp = harness.load() else {
            Issue.record("Expected to give up")
            return
        }
        #expect(harness.waits.reduce(0, +) == StartupEncryptionKeyLoader.retryWindow)
        #expect(harness.reportedStatuses == [errSecInteractionNotAllowed])
        #expect(harness.askCount == 1)
    }

    @available(iOS 16, macOS 13, *)
    @Test("Dark wake is waited out even when the Mac sleeps past the window", .timeLimit(.minutes(1)))
    func darkWake() {
        harness.secondsPassedPerWait = 3600
        harness.store.results = [failure(errSecInDarkWake), failure(errSecInDarkWake), failure(errSecInDarkWake), .success(key)]

        expectLoaded(harness.load(), firstFailureStatus: errSecInDarkWake)
        #expect(harness.reportedStatuses.isEmpty)
        #expect(harness.askCount == 0)
    }

    @available(iOS 16, macOS 13, *)
    @Test("A failure that waiting can't fix goes straight to the user", .timeLimit(.minutes(1)),
          arguments: StartupEncryptionKeyLoader.statusesNotWorthWaitingOut)
    func persistentFailure(status: OSStatus) {
        harness.store.results = [failure(status)]

        guard case .gaveUp = harness.load() else {
            Issue.record("Expected to give up")
            return
        }
        #expect(harness.store.readCount == 1)
        #expect(harness.waits.isEmpty)
        #expect(harness.reportedStatuses == [status])
        #expect(harness.askCount == 1)
    }

    @available(iOS 16, macOS 13, *)
    @Test("Trying again loads the key and reports the failure only once", .timeLimit(.minutes(1)))
    func tryAgain() {
        harness.store.results = [failure(errSecAuthFailed), failure(errSecAuthFailed), .success(key)]
        harness.tryAgainAnswers = [true, true]

        expectLoaded(harness.load(), firstFailureStatus: errSecAuthFailed)
        #expect(harness.askCount == 2)
        #expect(harness.reportedStatuses == [errSecAuthFailed])
    }

    @available(iOS 16, macOS 13, *)
    @Test("Trying again answers at once instead of waiting out the window again", .timeLimit(.minutes(1)))
    func tryAgainDoesNotWait() {
        harness.store.results = [failure(errSecInteractionNotAllowed)]
        harness.tryAgainAnswers = [true]

        guard case .gaveUp = harness.load() else {
            Issue.record("Expected to give up")
            return
        }
        #expect(harness.waits.reduce(0, +) == StartupEncryptionKeyLoader.retryWindow)
        #expect(harness.askCount == 2)
        #expect(harness.reportedStatuses == [errSecInteractionNotAllowed])
    }

    @available(iOS 16, macOS 13, *)
    @Test("An alert that can't be shown is not mistaken for the user quitting", .timeLimit(.minutes(1)))
    func alertCannotBeShown() {
        harness.store.results = [failure(errSecAuthFailed)]
        harness.alertError = -1

        guard case .failedSilently(let error, let alertError) = harness.load() else {
            Issue.record("Expected a silent failure")
            return
        }
        #expect((error as? EncryptionKeyStoreError)?.status == errSecAuthFailed)
        #expect(alertError == -1)
        #expect(harness.reportedStatuses == [errSecAuthFailed])
    }

    @available(iOS 16, macOS 13, *)
    @Test("Alert results map to the button clicked, or to no answer", .timeLimit(.minutes(1)))
    func alertAnswers() {
        #expect(EncryptionKeyUnavailableAlert.answer(result: 0, response: kCFUserNotificationDefaultResponse) == .tryAgain)
        #expect(EncryptionKeyUnavailableAlert.answer(result: 0, response: kCFUserNotificationAlternateResponse) == .quit)
        #expect(EncryptionKeyUnavailableAlert.answer(result: 0, response: kCFUserNotificationCancelResponse) == .quit)
        #expect(EncryptionKeyUnavailableAlert.answer(result: -1, response: 0) == .notAsked(alertError: -1))
    }

    @available(iOS 16, macOS 13, *)
    @Test("Dismissing the Keychain prompt is neither retried nor reported", .timeLimit(.minutes(1)))
    func cancelledPrompt() {
        harness.store.results = [failure(errSecUserCanceled)]

        guard case .cancelled = harness.load() else {
            Issue.record("Expected cancellation")
            return
        }
        #expect(harness.store.readCount == 1)
        #expect(harness.reportedStatuses.isEmpty)
        #expect(harness.askCount == 0)
    }

    @available(iOS 16, macOS 13, *)
    @Test("The stored key is never replaced or removed while it can't be read", .timeLimit(.minutes(1)))
    func failureNeverWritesKey() {
        harness.store.results = [failure(errSecInteractionNotAllowed)]
        harness.tryAgainAnswers = [true]

        _ = harness.load()
        #expect(harness.store.writeCount == 0)
    }

    @available(iOS 16, macOS 13, *)
    @Test("The alert shows the Keychain error code only when there is one", .timeLimit(.minutes(1)))
    func alertMessage() {
        let withCode = EncryptionKeyUnavailableAlert.message(for: EncryptionKeyStoreError.readFailed(errSecAuthFailed))
        let withoutCode = EncryptionKeyUnavailableAlert.message(for: EncryptionKeyStoreError.cannotTransformDataToString(errSecSuccess))

        #expect(withCode.hasSuffix("(\(errSecAuthFailed))"))
        #expect(withoutCode == UserText.encryptionKeyUnavailableMessage)
    }
}
