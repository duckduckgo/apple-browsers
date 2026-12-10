//
//  SyncNotificationSettingsViewModel.swift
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

import Combine
import Foundation
import UserNotifications

@MainActor
public protocol SyncNotificationSettingsProviding: AnyObject {
    var isAvailable: Bool { get }
    var isEnabled: Bool { get set }
    var isPermissionCardDismissed: Bool { get set }
    var settingsUpdates: AnyPublisher<Void, Never> { get }
    var authorizationUpdates: AnyPublisher<UNAuthorizationStatus, Never> { get }
    func authorizationStatus() async -> UNAuthorizationStatus
    func requestAuthorization() async
    func openNotificationSettings()
}

@MainActor
public final class SyncNotificationSettingsViewModel: ObservableObject {
    @Published private var authorization: UNAuthorizationStatus?
    @Published private var isEnabled: Bool
    @Published private var isPermissionCardDismissed: Bool
    @Published private(set) var isAvailable: Bool
    @Published private(set) var isRequestingPermission = false

    private let provider: SyncNotificationSettingsProviding
    private var cancellables = Set<AnyCancellable>()
    private var authorizationRevision = 0

    public init(provider: SyncNotificationSettingsProviding) {
        self.provider = provider
        isAvailable = provider.isAvailable
        isEnabled = provider.isEnabled
        isPermissionCardDismissed = provider.isPermissionCardDismissed

        provider.settingsUpdates
            .receive(on: DispatchQueue.main)
            .sink { [weak self] in self?.refreshPreferences() }
            .store(in: &cancellables)

        // The initial cached status can be a placeholder. refresh() reads the live status.
        provider.authorizationUpdates.dropFirst()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] status in
                guard let self else { return }
                authorizationRevision += 1
                authorization = status
            }
            .store(in: &cancellables)
    }

    var isToggleOn: Bool { authorization == .authorized && isEnabled }
    var isPermissionDenied: Bool { authorization == .denied }
    var canChangeToggle: Bool { authorization != nil && !isRequestingPermission }

    var showsPermissionCard: Bool {
        guard let authorization else { return false }
        return isEnabled && authorization != .authorized && !isPermissionCardDismissed
    }

    func refresh() async {
        refreshPreferences()
        await refreshAuthorization()
    }

    func setEnabled(_ enabled: Bool) async {
        guard provider.isAvailable, !isRequestingPermission else { return }
        guard enabled else {
            provider.isEnabled = false
            refreshPreferences()
            return
        }

        isRequestingPermission = true
        defer { isRequestingPermission = false }

        await refreshAuthorization()
        guard let status = authorization, provider.isAvailable, !Task.isCancelled else { return }
        switch status {
        case .notDetermined, .provisional:
            await provider.requestAuthorization()
            await refreshAuthorization()
        case .denied:
            provider.isEnabled = true
            openNotificationSettings()
        default:
            break
        }
        if authorization == .authorized && provider.isAvailable && !Task.isCancelled {
            provider.isEnabled = true
        }
        refreshPreferences()
    }

    func openNotificationSettings() {
        provider.openNotificationSettings()
    }

    func dismissPermissionCard() {
        provider.isPermissionCardDismissed = true
        refreshPreferences()
    }

    private func refreshAuthorization() async {
        authorizationRevision += 1
        let revision = authorizationRevision
        let status = await provider.authorizationStatus()
        guard revision == authorizationRevision, !Task.isCancelled else { return }
        authorization = status
    }

    private func refreshPreferences() {
        if isEnabled != provider.isEnabled { isEnabled = provider.isEnabled }
        if isPermissionCardDismissed != provider.isPermissionCardDismissed {
            isPermissionCardDismissed = provider.isPermissionCardDismissed
        }
        if isAvailable != provider.isAvailable { isAvailable = provider.isAvailable }
    }
}
