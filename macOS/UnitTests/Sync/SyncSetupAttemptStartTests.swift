//
//  SyncSetupAttemptStartTests.swift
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

import Foundation
@_spi(Testing) import Persistence
@_spi(Testing) import PixelKit
import Testing
@_spi(Testing) import WideEvent
@testable import DDGSync
@testable import DuckDuckGo_Privacy_Browser
@testable import SyncUI_macOS
import FeatureFlags_macOS

@MainActor
@Suite("Sync setup attempt start")
final class SyncSetupAttemptStartTests {

    private let wideEvent = WideEventMock()
    private let featureFlagger = MockSyncFeatureFlagger()
    private let authenticator = StubUserAuthenticator()
    private let syncService = MockDDGSyncing(authState: .inactive, scheduler: CapturingScheduler(), isSyncInProgress: false)
    private var isWideEventEnabled = true
    private lazy var tracker = SyncSetupAttemptTracker(wideEvent: wideEvent, isEnabled: { [unowned self] in isWideEventEnabled })
    private lazy var controller = SyncDialogController(
        syncService: syncService,
        userAuthenticator: authenticator,
        syncPausedStateManager: MockSyncPausedStateManaging(),
        connectionControllerFactory: { _, _ in MockSyncConnectionControlling() },
        featureFlagger: featureFlagger,
        pixelFiring: PixelKitMock(),
        keyValueStore: MockKeyValueStore(),
        deviceNameProvider: { "Test Mac" },
        syncSetupAttemptTracker: tracker
    )

    private var startedAttempts: [SyncSetupWideEventData] {
        wideEvent.started.compactMap { $0 as? SyncSetupWideEventData }
    }

    private var startedContextNames: [String?] {
        startedAttempts.map(\.contextData.name)
    }

    private nonisolated static let touchpointEntryPoints: [(SyncDeviceButtonTouchpoint, String)] = [
        (.moreMenu, "more_menu"),
        (.bookmarkAdded, "bookmark_new"),
        (.bookmarksListEmpty, "bookmark_popup_empty"),
        (.bookmarksManagementEmpty, "bookmark_manager_empty"),
        (.passwordsEmpty, "password_manager_empty_all_items"),
        (.dataImportStart, "import_start"),
        (.dataImportFinish, "import_end"),
        (.aiChat, "ai_chat"),
        (.nextStepsCard, "next_steps"),
        (.typedURLDuckCom, "typed_url_duck_com"),
        (.typedURLDuckAI, "typed_url_duck_ai")
    ]

    @available(macOS 13, *)
    @Test("Each touchpoint starts a multi-device attempt with its context.name", .timeLimit(.minutes(1)),
          arguments: touchpointEntryPoints)
    func touchpointStartsAttempt(touchpoint: SyncDeviceButtonTouchpoint, contextName: String) async throws {
        await controller.syncWithAnotherDevicePressed(source: touchpoint)

        let attempt = try #require(startedAttempts.only)
        #expect(attempt.contextData.name == contextName)
        #expect(attempt.setupMode == .multiDevice)
        #expect(attempt.existingAccount == false)
        #expect(attempt.uiVersion == .v2)
        #expect(attempt.flowVersion == .v1)
    }

    @available(macOS 13, *)
    @Test("Each password manager empty state has its own context.name", .timeLimit(.minutes(1)),
          arguments: [
            (SecureVaultSorting.Category.allItems, "password_manager_empty_all_items"),
            (.logins, "password_manager_empty_passwords"),
            (.cards, "password_manager_empty_credit_cards"),
            (.identities, "password_manager_empty_identities")
          ])
    func passwordManagerEmptyStateStartsAttempt(category: SecureVaultSorting.Category, contextName: String) async {
        await controller.syncWithAnotherDevicePressed(source: .passwordsEmpty,
                                                      entryPoint: SyncSetupEntryPoint(passwordManagerEmptyState: category))

        #expect(startedContextNames == [contextName])
    }

    @available(macOS 13, *)
    @Test("Setup actions in Settings start attempts with settings_page and their mode", .timeLimit(.minutes(1)))
    func settingsActionsStartAttempts() async {
        await controller.syncWithAnotherDevicePressed(source: nil)
        await controller.syncWithServerPressed()
        await controller.recoverDataPressed()

        #expect(startedContextNames == ["settings_page", "settings_page", "settings_page"])
        #expect(startedAttempts.map(\.setupMode) == [.multiDevice, .singleDevice, .recovery])
        #expect(startedAttempts.map(\.initialSetupMode) == [.multiDevice, .singleDevice, .recovery])
    }

    @available(macOS 13, *)
    @Test("A promo that opened Settings gives the next attempts its context.name", .timeLimit(.minutes(1)),
          arguments: [
            (SyncPromoManager.Touchpoint.bookmarks, "bookmarks"),
            (.passwords, "passwords"),
            (.autofill, "autofill"),
            (.autofillSettings, "autofill_settings"),
            (.creditCards, "credit_cards"),
            (.identities, "identities")
          ])
    func promoSourceCarriesIntoSettingsAttempts(touchpoint: SyncPromoManager.Touchpoint, contextName: String) async {
        controller.launchedFromSyncPromo(promoNotification(touchpoint))

        await controller.syncWithServerPressed()
        await controller.syncWithAnotherDevicePressed(source: nil)

        #expect(startedContextNames == [contextName, contextName])
    }

    @available(macOS 13, *)
    @Test("The autofill settings promo keeps the promotion_autofill source on classic pixels", .timeLimit(.minutes(1)))
    func autofillSettingsPromoKeepsClassicSource() {
        let userInfo = SyncPromoManager.didGoToSyncUserInfo(for: .autofillSettings)

        #expect(userInfo[SyncPromoManager.Constants.syncPromoSourceKey] as? String == "promotion_autofill")
    }

    @available(macOS 13, *)
    @Test("The bookmarks bar sends whether the bar had bookmarks", .timeLimit(.minutes(1)),
          arguments: [(SyncSetupEntryPoint.bookmarksBarEmpty, "bookmarks_bar_empty"), (.bookmarksBarNonEmpty, "bookmarks_bar_non_empty")])
    func bookmarksBarStartsAttempt(entryPoint: SyncSetupEntryPoint, contextName: String) async {
        await controller.syncWithAnotherDevicePressed(source: .bookmarksBar, entryPoint: entryPoint)

        #expect(startedContextNames == [contextName])
    }

    @available(macOS 13, *)
    @Test("A promo notification doesn't replace a typed pair link's context.name", .timeLimit(.minutes(1)))
    func promoDoesNotReplaceTypedURL() async {
        await controller.syncWithAnotherDevicePressed(source: .typedURLDuckAI)
        controller.launchedFromSyncPromo(promoNotification(.bookmarks))
        await controller.recoverDataPressed()

        #expect(startedContextNames == ["typed_url_duck_ai", "typed_url_duck_ai"])
    }

    @available(macOS 13, *)
    @Test("A cancelled device auth still leaves a started attempt", .timeLimit(.minutes(1)))
    func deviceAuthRunsInsideAttempt() async {
        authenticator.result = .failure

        await controller.syncWithAnotherDevicePressed(source: .moreMenu)

        #expect(startedContextNames == ["more_menu"])
        #expect(authenticator.authenticateCallCount == 1)
    }

    @available(macOS 13, *)
    @Test("A new attempt ends the open one as UNKNOWN duplicated", .timeLimit(.minutes(1)))
    func secondStartEndsFirstAsDuplicated() async throws {
        await controller.syncWithServerPressed()
        await controller.recoverDataPressed()

        let completion = try #require(wideEvent.completions.only)
        #expect((completion.0 as? SyncSetupWideEventData)?.setupMode == .singleDevice)
        guard case .unknown(let reason) = completion.1 else {
            Issue.record("Expected UNKNOWN, got \(completion.1)")
            return
        }
        #expect(reason == "duplicated")
    }

    @available(macOS 13, *)
    @Test("existing_account, flow_version and ui_version follow the device", .timeLimit(.minutes(1)))
    func attemptRecordsDeviceState() async throws {
        syncService.account = SyncAccount(deviceId: "id", deviceName: "name", deviceType: "desktop", userId: "user",
                                          primaryKey: Data(), secretKey: Data(), token: nil, state: .active)
        featureFlagger.isFeatureOn[FeatureFlag.syncCanUseV2ConnectFlow.rawValue] = true
        featureFlagger.isFeatureOn[FeatureFlag.syncCanUseExchangeV2Point1.rawValue] = true

        await controller.syncWithAnotherDevicePressed(source: nil)

        let attempt = try #require(startedAttempts.only)
        #expect(attempt.existingAccount == true)
        #expect(attempt.flowVersion == .v21)
        #expect(attempt.uiVersion == .v2)
    }

    @available(macOS 13, *)
    @Test("With the flag off, no attempt starts", .timeLimit(.minutes(1)))
    func flagOffStartsNothing() async {
        isWideEventEnabled = false

        await controller.syncWithAnotherDevicePressed(source: .moreMenu)
        await controller.syncWithServerPressed()
        await controller.recoverDataPressed()

        #expect(wideEvent.started.isEmpty)
        #expect(wideEvent.completions.isEmpty)
    }

    @available(macOS 13, *)
    @Test("Every context.name and ui_version the code sends is in the definition", .timeLimit(.minutes(1)))
    func valuesAreInDefinition() throws {
        let schemaURL = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .appendingPathComponent("../../PixelDefinitions/wide_events/generated_schemas")
            .appendingPathComponent("macos-sync-setup-\(SyncSetupWideEventData.metadata.version).json")
        let schema = try #require(try JSONSerialization.jsonObject(with: Data(contentsOf: schemaURL)) as? [String: Any])

        let contextNames = try Self.enumValues(in: schema, at: ["context", "name"])
        #expect(Set(SyncSetupEntryPoint.allCases.map(\.rawValue)) == contextNames)
        let uiVersions = try Self.enumValues(in: schema, at: ["feature", "data", "ext", "ui_version"])
        #expect(Set(SyncSetupWideEventData.UIVersion.allCases.map(\.rawValue)).isSubset(of: uiVersions))
    }

    private static func enumValues(in schema: [String: Any], at path: [String]) throws -> Set<String> {
        var node = schema
        for key in path {
            let properties = try #require(node["properties"] as? [String: Any])
            node = try #require(properties[key] as? [String: Any])
        }
        return Set(try #require(node["enum"] as? [String]))
    }

    private func promoNotification(_ touchpoint: SyncPromoManager.Touchpoint) -> Notification {
        Notification(name: SyncPromoManager.SyncPromoManagerNotifications.didGoToSync,
                     userInfo: SyncPromoManager.didGoToSyncUserInfo(for: touchpoint))
    }
}

private final class StubUserAuthenticator: UserAuthenticating {
    var result = DeviceAuthenticationResult.success
    private(set) var authenticateCallCount = 0

    func authenticateUser(reason: DeviceAuthenticator.AuthenticationReason) async -> DeviceAuthenticationResult {
        authenticateCallCount += 1
        return result
    }

    func authenticateUser(reason: DeviceAuthenticator.AuthenticationReason, result: @escaping (DeviceAuthenticationResult) -> Void) {
        authenticateCallCount += 1
        result(self.result)
    }

    func isAuthenticationPromptNeeded(reason: DeviceAuthenticator.AuthenticationReason) -> Bool {
        true
    }

    func canAuthenticate() -> Bool {
        true
    }
}

private extension Array {
    var only: Element? {
        count == 1 ? first : nil
    }
}
