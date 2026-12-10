//
//  AuthenticationServiceTests.swift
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

import Foundation
import UIKit
import Testing
import XCTest
@testable import DuckDuckGo

final class MockPrivacyStore: PrivacyStore {

    var authenticationEnabled: Bool = true

}

final class MockAuthenticator: Authenticating {

    var authenticateCalled = false
    var authenticateCallCount = 0
    var isAuthenticationAvailable = true
    var authenticationSucceeds = true
    var onAuthenticate: (@MainActor () -> Void)?

    func canAuthenticate() -> Bool {
        isAuthenticationAvailable
    }
    
    func authenticate(reason: String) async -> Bool {
        authenticateCalled = true
        authenticateCallCount += 1
        await onAuthenticate?()
        return authenticationSucceeds
    }

}

@MainActor
final class AuthenticationServiceTests {

    var authenticationService: AuthenticationService!
    var mockAuthenticator: MockAuthenticator!
    var mockOverlayWindowManager: MockOverlayWindowManager!
    var mockPrivacyStore: MockPrivacyStore!

    init() {
        mockAuthenticator = MockAuthenticator()
        mockOverlayWindowManager = MockOverlayWindowManager()
        mockPrivacyStore = MockPrivacyStore()
        authenticationService = AuthenticationService(authenticator: mockAuthenticator,
                                                      overlayWindowManager: mockOverlayWindowManager,
                                                      privacyStore: mockPrivacyStore)
    }

    @available(iOS 16, macOS 13, *)
    @Test("App Lock keeps the same cover from backgrounding through failed authentication", .timeLimit(.minutes(1)))
    func retainsCoverUntilUnlock() async throws {
        authenticationService.suspend()
        let cover = try #require(mockOverlayWindowManager.authenticationCover)
        #expect(mockOverlayWindowManager.authenticationCoverMode == .locked)
        #expect(!cover.isShowingUnlockInstructions)

        mockAuthenticator.authenticationSucceeds = false
        await authenticationService.authenticate()

        #expect(mockAuthenticator.authenticateCalled)
        #expect(mockOverlayWindowManager.authenticationCover === cover)
        #expect(mockOverlayWindowManager.authenticationCoverMode == .interactive)
        #expect(cover.isShowingUnlockInstructions)

        authenticationService.suspend()
        #expect(mockOverlayWindowManager.authenticationCover === cover)
        #expect(!cover.isShowingUnlockInstructions)

        mockAuthenticator.authenticationSucceeds = true
        await authenticationService.authenticate()
        #expect(mockOverlayWindowManager.authenticationCover == nil)
    }

    @available(iOS 16, macOS 13, *)
    @Test("Disabling App Lock releases the authentication cover", .timeLimit(.minutes(1)))
    func authenticateWithAuthenticationDisabled() async {
        // Given
        authenticationService.suspend()
        mockPrivacyStore.authenticationEnabled = false

        // When
        await authenticationService.authenticate()

        // Then
        #expect(mockOverlayWindowManager.removeAuthenticationCoverCalled)
        #expect(mockOverlayWindowManager.authenticationCover == nil)
        #expect(!mockOverlayWindowManager.removeBlankSnapshotWindowCalled)
        #expect(!mockAuthenticator.authenticateCalled)
    }

    @available(iOS 16, macOS 13, *)
    @Test("Unavailable authentication releases the authentication cover", .timeLimit(.minutes(1)))
    func authenticateWithAuthenticationNotAvailable() async {
        // Given
        authenticationService.suspend()
        mockAuthenticator.isAuthenticationAvailable = false

        // When
        await authenticationService.authenticate()

        // Then
        #expect(mockOverlayWindowManager.removeAuthenticationCoverCalled)
        #expect(mockOverlayWindowManager.authenticationCover == nil)
        #expect(!mockOverlayWindowManager.removeBlankSnapshotWindowCalled)
        #expect(!mockAuthenticator.authenticateCalled)
    }

    @available(iOS 16, macOS 13, *)
    @Test("Only a successful or unneeded unlock completes authentication", .timeLimit(.minutes(1)),
          arguments: [(true, true, true), (true, false, false), (false, false, true)])
    func completesAuthentication(authenticationEnabled: Bool, authenticationSucceeds: Bool, expectedCompletion: Bool) async {
        mockPrivacyStore.authenticationEnabled = authenticationEnabled
        mockAuthenticator.authenticationSucceeds = authenticationSucceeds
        #expect(!authenticationService.hasCompletedAuthentication)

        await authenticationService.authenticate()

        #expect(authenticationService.hasCompletedAuthentication == expectedCompletion)
    }

    @available(iOS 16, macOS 13, *)
    @Test("Locking clears isUnlocked until the next unlock, while hasCompletedAuthentication stays set", .timeLimit(.minutes(1)))
    func lockingClearsIsUnlocked() async {
        mockPrivacyStore.authenticationEnabled = true
        await authenticationService.authenticate()
        #expect(authenticationService.isUnlocked)

        authenticationService.suspend()
        mockAuthenticator.authenticationSucceeds = false
        await authenticationService.authenticate()
        #expect(!authenticationService.isUnlocked)
        #expect(authenticationService.hasCompletedAuthentication)

        mockAuthenticator.authenticationSucceeds = true
        await authenticationService.authenticate()
        #expect(authenticationService.isUnlocked)
    }

    @available(iOS 16, macOS 13, *)
    @Test("Without App Lock, suspending keeps the app unlocked", .timeLimit(.minutes(1)))
    func suspendWithoutAppLockKeepsUnlocked() async {
        mockPrivacyStore.authenticationEnabled = false
        await authenticationService.authenticate()

        authenticationService.suspend()

        #expect(authenticationService.isUnlocked)
    }

    @MainActor
    @available(iOS 16, macOS 13, *)
    @Test("Authentication can retry after an unsuccessful attempt", .timeLimit(.minutes(1)))
    func authenticationCanRetryAfterUnsuccessfulAttempt() async {
        mockAuthenticator.authenticationSucceeds = false

        await authenticationService.authenticate()

        #expect(!authenticationService.hasCompletedAuthentication)
        #expect(mockAuthenticator.authenticateCallCount == 1)
        #expect(mockOverlayWindowManager.removeAuthenticationCoverCallCount == 0)
        guard let authenticationViewController = mockOverlayWindowManager.authenticationCover else {
            Issue.record("Authentication screen was not displayed after an unsuccessful attempt.")
            return
        }

        let overlayRemoved = XCTestExpectation(description: "Authentication overlay removed after retry")
        mockOverlayWindowManager.onRemoveAuthenticationCover = { overlayRemoved.fulfill() }
        mockAuthenticator.authenticationSucceeds = true

        authenticationService.authenticationViewControllerDidRequestUnlock(authenticationViewController)

        let result = await XCTWaiter.fulfillment(of: [overlayRemoved], timeout: 5)
        #expect(result == .completed)
        #expect(mockAuthenticator.authenticateCallCount == 2)
        #expect(authenticationService.hasCompletedAuthentication)
        #expect(mockOverlayWindowManager.removeAuthenticationCoverCallCount == 1)
    }

    @available(iOS 16, macOS 13, *)
    @Test("A successful result from before backgrounding cannot unlock the app", .timeLimit(.minutes(1)))
    func ignoresAuthenticationResultAfterBackgrounding() async throws {
        authenticationService.suspend()
        let cover = try #require(mockOverlayWindowManager.authenticationCover)
        mockAuthenticator.onAuthenticate = { [authenticationService] in
            authenticationService?.suspend()
        }

        await authenticationService.authenticate()

        #expect(mockAuthenticator.authenticateCalled)
        #expect(!authenticationService.isUnlocked)
        #expect(mockOverlayWindowManager.authenticationCover === cover)
        #expect(!cover.isShowingUnlockInstructions)
    }

    @available(iOS 16, macOS 13, *)
    @Test("The app switcher cover becomes the lock cover only after backgrounding", .timeLimit(.minutes(1)), arguments: [false, true])
    func appSwitcherCover(didEnterBackground: Bool) async throws {
        await authenticationService.authenticate()
        mockAuthenticator.authenticateCalled = false

        authenticationService.showCoverBeforeBackgrounding(isSystemPromptInProgress: false)
        let cover = try #require(mockOverlayWindowManager.authenticationCover)
        #expect(authenticationService.isUnlocked)
        #expect(mockOverlayWindowManager.authenticationCoverMode == .interruption)

        if didEnterBackground {
            authenticationService.suspend()
        }
        authenticationService.removeCoverAfterInterruption()

        #expect(authenticationService.isUnlocked == !didEnterBackground)
        #expect(!mockAuthenticator.authenticateCalled)
        if didEnterBackground {
            #expect(mockOverlayWindowManager.authenticationCover === cover)
            #expect(mockOverlayWindowManager.authenticationCoverMode == .locked)
        } else {
            #expect(mockOverlayWindowManager.authenticationCover == nil)
        }
    }

    @available(iOS 16, macOS 13, *)
    @Test("An in-app system prompt skips the early cover and still locks on backgrounding", .timeLimit(.minutes(1)))
    func systemPromptDoesNotShowCoverUntilBackgrounding() async {
        await authenticationService.authenticate()

        authenticationService.showCoverBeforeBackgrounding(isSystemPromptInProgress: true)

        #expect(authenticationService.isUnlocked)
        #expect(mockOverlayWindowManager.authenticationCover == nil)

        authenticationService.suspend()

        #expect(!authenticationService.isUnlocked)
        #expect(mockOverlayWindowManager.authenticationCover != nil)
    }

    @available(iOS 16, macOS 13, *)
    @Test("Without App Lock, backgrounding leaves the authentication cover hidden", .timeLimit(.minutes(1)))
    func suspendWithAuthenticationDisabled() {
        // Given
        mockPrivacyStore.authenticationEnabled = false

        // When
        authenticationService.suspend()

        // Then
        #expect(mockOverlayWindowManager.authenticationCover == nil)
    }

}
