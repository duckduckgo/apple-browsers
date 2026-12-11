//
//  AuthenticationService.swift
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

protocol AuthenticationServiceProtocol {

    func authenticate() async

}

final class AuthenticationService {

    private let authenticator: Authenticating
    private let overlayWindowManager: OverlayWindowManaging
    private let privacyStore: PrivacyStore
    private var cover: AuthenticationViewController?
    private var authenticationAttempt: UUID?
    /// Whether the app has been unlocked, or needed no unlock, since launch.
    private(set) var hasCompletedAuthentication = false
    /// Whether the app is unlocked right now, or needs no unlock. Cleared each time the app locks.
    private(set) var isUnlocked = false

    init(authenticator: Authenticating = Authenticator(),
         overlayWindowManager: OverlayWindowManaging,
         privacyStore: PrivacyStore = PrivacyUserDefaults()) {
        self.authenticator = authenticator
        self.overlayWindowManager = overlayWindowManager
        self.privacyStore = privacyStore
    }

    // MARK: - Suspend

    @MainActor
    func showCoverBeforeBackgrounding(isSystemPromptInProgress: Bool) {
        guard isUnlocked, privacyStore.authenticationEnabled, !isSystemPromptInProgress else { return }
        showPassiveCover(mode: .interruption)
    }

    @MainActor
    func removeCoverAfterInterruption() {
        guard isUnlocked, cover != nil else { return }
        cover = nil
        overlayWindowManager.removeAuthenticationCover()
    }

    @MainActor
    func suspend() {
        authenticationAttempt = nil
        guard privacyStore.authenticationEnabled else { return }
        isUnlocked = false
        showPassiveCover(mode: .locked)
    }

    @MainActor
    private func showPassiveCover(mode: AuthenticationCoverMode) {
        let cover = authenticationCover()
        cover.hideUnlockInstructions()
        overlayWindowManager.showAuthenticationCover(cover, mode: mode)
    }

}

extension AuthenticationService: AuthenticationServiceProtocol {

    @MainActor
    func authenticate() async {
        guard shouldAuthenticate else {
            completeAuthentication()
            return
        }
        let cover = authenticationCover()
        overlayWindowManager.showAuthenticationCover(cover, mode: .interactive)
        await authenticate(with: cover)
    }

    private var shouldAuthenticate: Bool {
         privacyStore.authenticationEnabled && authenticator.canAuthenticate()
    }

    @MainActor
    private func authenticate(with cover: AuthenticationViewController) async {
        guard authenticationAttempt == nil else { return }
        let attempt = UUID()
        authenticationAttempt = attempt
        cover.hideUnlockInstructions()
        let didAuthenticate = await authenticator.authenticate(reason: UserText.appUnlock)
        guard authenticationAttempt == attempt else { return }
        authenticationAttempt = nil
        if didAuthenticate {
            completeAuthentication()
        } else {
            cover.showUnlockInstructions()
        }
    }

    @MainActor
    private func completeAuthentication() {
        authenticationAttempt = nil
        cover?.hideUnlockInstructions()
        cover = nil
        hasCompletedAuthentication = true
        isUnlocked = true
        overlayWindowManager.removeAuthenticationCover()
    }

    @MainActor
    private func authenticationCover() -> AuthenticationViewController {
        if let cover { return cover }
        let cover = AuthenticationViewController()
        cover.delegate = self
        self.cover = cover
        return cover
    }

}

extension AuthenticationService: AuthenticationViewControllerDelegate {

    @MainActor
    func authenticationViewControllerDidRequestUnlock(_ cover: AuthenticationViewController) {
        Task { @MainActor in
            guard cover === self.cover, cover.isShowingUnlockInstructions else { return }
            await authenticate(with: cover)
        }
    }

}
