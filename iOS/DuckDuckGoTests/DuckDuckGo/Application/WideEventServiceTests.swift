//
//  WideEventServiceTests.swift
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

import XCTest
import Common
import FoundationExtensions
@_spi(Testing) import WideEvent
@_spi(Testing) import PixelKit
@_spi(Testing) import Subscription
import BrowserServicesKit
import DDGSync
@testable import DuckDuckGo

final class WideEventServiceTests: XCTestCase {

    private var wideEventMock: WideEventMock!
    private var subscriptionManager: SubscriptionManagerMock!
    private var service: WideEventService!
    private var pixelKit: PixelKitMock!
    private var isSyncSetupWideEventEnabled = true

    override func setUp() {
        super.setUp()
        wideEventMock = WideEventMock()
        subscriptionManager = SubscriptionManagerMock()
        pixelKit = PixelKitMock()
        isSyncSetupWideEventEnabled = true
        service = WideEventService(wideEvent: wideEventMock,
                                   subscriptionManager: subscriptionManager,
                                   isSyncSetupWideEventEnabled: { [unowned self] in isSyncSetupWideEventEnabled },
                                   pixelFiring: pixelKit)
    }

    override func tearDown() {
        service = nil
        pixelKit = nil
        subscriptionManager = nil
        wideEventMock = nil
        super.tearDown()
    }

    func testRunCleanup_withoutPendingData_completesImmediately() async {
        await service.sendPendingEvents(trigger: .appLaunch)
        XCTAssertTrue(wideEventMock.completions.isEmpty)
    }

    func testPerformCleanup_withActivateAccountDuration_recentStart_doesNotSendPixel() async {
        let recentStart = Date().addingTimeInterval(-60)
        let interval = WideEvent.MeasuredInterval(start: recentStart, end: nil)
        let data = createMockWideEventData(activateAccountDuration: interval)
        wideEventMock.started = [data]

        await service.sendPendingEvents(trigger: .appLaunch)
        XCTAssertTrue(wideEventMock.completions.isEmpty)
    }

    func testPerformCleanup_withActivateAccountDuration_oldStart_noEntitlements_sendsUnknownPixel() async {
        subscriptionManager.resultFeatures = []

        let oldStart = Date().addingTimeInterval(-5 * 60 * 60)
        let interval = WideEvent.MeasuredInterval(start: oldStart, end: nil)
        let data = createMockWideEventData(activateAccountDuration: interval)
        wideEventMock.started = [data]

        await service.sendPendingEvents(trigger: .appLaunch)

        XCTAssertEqual(wideEventMock.completions.count, 1, "Expected one completion but got \(wideEventMock.completions.count)")
        let completion = wideEventMock.completions.first

        if case .unknown(let reason) = completion?.1 {
            XCTAssertEqual(reason, SubscriptionPurchaseWideEventData.StatusReason.missingEntitlements.rawValue)
        } else {
            XCTFail("Expected unknown status with partial data reason")
        }
    }

    func testPerformCleanup_withActivateAccountDuration_hasEntitlements_sendsSuccessPixel() async {
        subscriptionManager.resultFeatures = [.networkProtection]

        let oldStart = Date().addingTimeInterval(-3 * 60 * 60)
        let interval = WideEvent.MeasuredInterval(start: oldStart, end: nil)
        let data = createMockWideEventData(activateAccountDuration: interval)
        wideEventMock.started = [data]

        await service.sendPendingEvents(trigger: .appLaunch)

        XCTAssertEqual(wideEventMock.completions.count, 1)
        let completion = wideEventMock.completions.first

        if case .success(let reason) = completion?.1 {
            XCTAssertEqual(reason, SubscriptionPurchaseWideEventData.StatusReason.missingEntitlementsDelayedActivation.rawValue)
        } else {
            XCTFail("Expected success status with delayed activation reason")
        }
    }

    func testPerformCleanup_withActivateAccountDuration_userNotAuthenticated_sendsUnknownPixel() async {
        let oldStart = Date().addingTimeInterval(-5 * 60 * 60)
        let interval = WideEvent.MeasuredInterval(start: oldStart, end: nil)
        let data = createMockWideEventData(activateAccountDuration: interval)
        wideEventMock.started = [data]

        await service.sendPendingEvents(trigger: .appLaunch)

        XCTAssertEqual(wideEventMock.completions.count, 1)
        let completion = wideEventMock.completions.first

        if case .unknown(let reason) = completion?.1 {
            XCTAssertEqual(reason, SubscriptionPurchaseWideEventData.StatusReason.missingEntitlements.rawValue)
        } else {
            XCTFail("Expected unknown status with missing entitlements reason")
        }
    }

    func testPerformCleanup_withActivateAccountDuration_entitlementsError_sendsUnknownPixel() async {
        subscriptionManager.resultFeatures = []

        let oldStart = Date().addingTimeInterval(-5 * 60 * 60)
        let interval = WideEvent.MeasuredInterval(start: oldStart, end: nil)
        let data = createMockWideEventData(activateAccountDuration: interval)
        wideEventMock.started = [data]

        await service.sendPendingEvents(trigger: .appLaunch)

        XCTAssertEqual(wideEventMock.completions.count, 1)
        let completion = wideEventMock.completions.first

        if case .unknown(let reason) = completion?.1 {
            XCTAssertEqual(reason, SubscriptionPurchaseWideEventData.StatusReason.missingEntitlements.rawValue)
        } else {
            XCTFail("Expected unknown status with missing entitlements reason")
        }
    }

    func testPerformCleanup_withoutActivateAccountDuration_sendsPartialDataPixel() async {
        let data = createMockWideEventData()
        wideEventMock.started = [data]

        await service.sendPendingEvents(trigger: .appLaunch)

        XCTAssertEqual(wideEventMock.completions.count, 1)
        let completion = wideEventMock.completions.first

        if case .unknown(let reason) = completion?.1 {
            XCTAssertEqual(reason, SubscriptionPurchaseWideEventData.StatusReason.partialData.rawValue)
        } else {
            XCTFail("Expected unknown status with partial data reason")
        }
    }

    func testPerformCleanup_withMultipleData_processesAll() async {
        subscriptionManager.resultFeatures = [.networkProtection]

        let start = Date().addingTimeInterval(-1 * 60 * 60)
        let interval = WideEvent.MeasuredInterval(start: start, end: nil)
        let dataWithActivation = createMockWideEventData(activateAccountDuration: interval)
        let dataWithoutActivation = createMockWideEventData()

        wideEventMock.started = [dataWithActivation, dataWithoutActivation]

        await service.sendPendingEvents(trigger: .appLaunch)

        XCTAssertEqual(wideEventMock.completions.count, 2)

        for completion in wideEventMock.completions {
            if case .success(let reason) = completion.1 {
                XCTAssertEqual(reason, SubscriptionPurchaseWideEventData.StatusReason.missingEntitlementsDelayedActivation.rawValue)
            } else if case .unknown(let reason) = completion.1 {
                XCTAssertEqual(reason, SubscriptionPurchaseWideEventData.StatusReason.partialData.rawValue)
            } else {
                XCTFail("Unhandled status")
            }
        }
    }

    // MARK: - Launch-only events (AuthV2 token refresh)

    func testForegroundResume_skipsAuthV2RefreshFlow_butCompletesOtherEvents() async {
        let refreshFlow = AuthV2TokenRefreshWideEventData(failingStep: .recoverInvalidToken)
        refreshFlow.recoveryDuration = .startingNow()
        let purchaseFlow = createMockWideEventData()
        wideEventMock.started = [refreshFlow, purchaseFlow]

        await service.sendPendingEvents(trigger: .appLaunch, includingLaunchOnlyEvents: false)

        XCTAssertFalse(wideEventMock.completions.contains { $0.0 is AuthV2TokenRefreshWideEventData })
        XCTAssertTrue(wideEventMock.completions.contains { $0.0 is SubscriptionPurchaseWideEventData })
    }

    func testColdLaunch_recentAuthV2RefreshFlowStaysPending() async {
        let refreshFlow = AuthV2TokenRefreshWideEventData(failingStep: .recoverInvalidToken)
        refreshFlow.recoveryDuration = .startingNow()
        wideEventMock.started = [refreshFlow]

        await service.sendPendingEvents(trigger: .appLaunch)

        XCTAssertFalse(wideEventMock.completions.contains { $0.0 is AuthV2TokenRefreshWideEventData })
    }

    func testColdLaunch_completesAuthV2RefreshFlowAsUnknown() async {
        let staleStart = Date().addingTimeInterval(-AuthV2TokenRefreshWideEventData.launchCleanupTimeout - 1)
        let refreshFlow = AuthV2TokenRefreshWideEventData(failingStep: .recoverInvalidToken,
                                                          startedAt: staleStart)
        refreshFlow.recoveryDuration = .startingNow()
        wideEventMock.started = [refreshFlow]

        await service.sendPendingEvents(trigger: .appLaunch)

        let completion = wideEventMock.completions.first { $0.0 is AuthV2TokenRefreshWideEventData }
        XCTAssertNotNil(completion, "A stalled refresh must be reconciled on cold launch")
        guard case .unknown = completion?.1 else {
            return XCTFail("Expected the stalled refresh to complete as UNKNOWN")
        }
    }

    // MARK: - Sync setup

    func testForegroundResume_leavesSyncSetupAttemptOpen() async {
        wideEventMock.started = [makeSyncSetupData()]

        await service.sendPendingEvents(trigger: .appLaunch, includingLaunchOnlyEvents: false)

        XCTAssertFalse(wideEventMock.completions.contains { $0.0 is SyncSetupWideEventData })
    }

    func testColdLaunch_completesSyncSetupAttemptAsAppRestart() async {
        wideEventMock.started = [makeSyncSetupData()]

        await service.sendPendingEvents(trigger: .appLaunch)

        let completion = wideEventMock.completions.first { $0.0 is SyncSetupWideEventData }
        guard case .unknown(let reason) = completion?.1 else {
            return XCTFail("Expected the open sync setup attempt to complete as UNKNOWN")
        }
        XCTAssertEqual(reason, "app_restart")
    }

    func testColdLaunch_whileForegroundPassIsRunning_stillCompletesSyncSetupAttemptAsAppRestart() async {
        let oldStart = Date().addingTimeInterval(-5 * 60 * 60)
        let purchaseFlow = createMockWideEventData(activateAccountDuration: WideEvent.MeasuredInterval(start: oldStart, end: nil))
        wideEventMock.started = [purchaseFlow, makeSyncSetupData()]
        var syncSetupCompletedWhenColdLaunchCallReturned: Bool?
        subscriptionManager.onCurrentSubscriptionFeatures = { [unowned self] in
            guard syncSetupCompletedWhenColdLaunchCallReturned == nil else { return }
            await service.sendPendingEvents(trigger: .appLaunch)
            syncSetupCompletedWhenColdLaunchCallReturned = wideEventMock.completions.contains { $0.0 is SyncSetupWideEventData }
        }

        await service.sendPendingEvents(trigger: .appLaunch, includingLaunchOnlyEvents: false)

        XCTAssertEqual(syncSetupCompletedWhenColdLaunchCallReturned, true)
        let completion = wideEventMock.completions.first { $0.0 is SyncSetupWideEventData }
        guard case .unknown(let reason) = completion?.1 else {
            return XCTFail("Expected the cold launch pass to complete the open sync setup attempt")
        }
        XCTAssertEqual(reason, "app_restart")
    }

    func testColdLaunch_withSyncSetupFlagOff_discardsSyncSetupAttemptWithoutSending() async {
        isSyncSetupWideEventEnabled = false
        let data = makeSyncSetupData()
        wideEventMock.started = [data]

        await service.sendPendingEvents(trigger: .appLaunch)

        XCTAssertFalse(wideEventMock.completions.contains { $0.0 is SyncSetupWideEventData })
        XCTAssertTrue(wideEventMock.discarded.contains { $0.globalData.id == data.globalData.id })
    }

    // MARK: - Unpaid Stripe checkouts

    func testForegroundResume_leavesUnpaidStripeCheckoutPending() async {
        wideEventMock.started = [createMockWideEventData(purchasePlatform: .stripe)]

        await service.sendPendingEvents(trigger: .appLaunch, includingLaunchOnlyEvents: false)

        XCTAssertTrue(wideEventMock.completions.isEmpty)
    }

    func testForegroundResume_stillCompletesStripeCheckoutWithActivationStarted() async {
        subscriptionManager.resultFeatures = [.networkProtection]
        let interval = WideEvent.MeasuredInterval(start: Date().addingTimeInterval(-60 * 60), end: nil)
        wideEventMock.started = [createMockWideEventData(purchasePlatform: .stripe, activateAccountDuration: interval)]

        await service.sendPendingEvents(trigger: .appLaunch, includingLaunchOnlyEvents: false)

        guard case .success(let reason) = wideEventMock.completions.first?.1 else {
            return XCTFail("Expected the Stripe checkout with activation started to complete as a delayed activation")
        }
        XCTAssertEqual(reason, SubscriptionPurchaseWideEventData.StatusReason.missingEntitlementsDelayedActivation.rawValue)
    }

    func testColdLaunch_completesUnpaidStripeCheckoutAsPartialData() async {
        wideEventMock.started = [createMockWideEventData(purchasePlatform: .stripe)]

        await service.sendPendingEvents(trigger: .appLaunch)

        guard case .unknown(let reason) = wideEventMock.completions.first?.1 else {
            return XCTFail("Expected the cold launch pass to complete the unpaid Stripe checkout")
        }
        XCTAssertEqual(reason, SubscriptionPurchaseWideEventData.StatusReason.partialData.rawValue)
    }

    func testColdLaunch_whileForegroundPassIsRunning_stillCompletesUnpaidStripeCheckout() async {
        let oldStart = Date().addingTimeInterval(-5 * 60 * 60)
        let paidFlow = createMockWideEventData(activateAccountDuration: WideEvent.MeasuredInterval(start: oldStart, end: nil))
        let unpaidStripeFlow = createMockWideEventData(purchasePlatform: .stripe)
        wideEventMock.started = [paidFlow, unpaidStripeFlow]
        var unpaidStripeCompletedWhenColdLaunchCallReturned: Bool?
        subscriptionManager.onCurrentSubscriptionFeatures = { [unowned self] in
            guard unpaidStripeCompletedWhenColdLaunchCallReturned == nil else { return }
            await service.sendPendingEvents(trigger: .appLaunch)
            unpaidStripeCompletedWhenColdLaunchCallReturned = wideEventMock.completions.contains { $0.0.globalData.id == unpaidStripeFlow.globalData.id }
        }

        await service.sendPendingEvents(trigger: .appLaunch, includingLaunchOnlyEvents: false)

        XCTAssertEqual(unpaidStripeCompletedWhenColdLaunchCallReturned, true)
    }

    private func makeSyncSetupData() -> SyncSetupWideEventData {
        SyncSetupWideEventData(existingAccount: false, flowVersion: .v21, uiVersion: .v2,
                               launchID: "previous-launch", contextData: WideEventContextData())
    }

    private func createMockWideEventData(purchasePlatform: SubscriptionPurchaseWideEventData.PurchasePlatform = .appStore,
                                         activateAccountDuration: WideEvent.MeasuredInterval? = nil) -> SubscriptionPurchaseWideEventData {
        return SubscriptionPurchaseWideEventData(
            purchasePlatform: purchasePlatform,
            subscriptionIdentifier: "test",
            freeTrialEligible: false,
            entryPoint: .unknown,
            activateAccountDuration: activateAccountDuration,
            contextData: WideEventContextData(),
            appData: WideEventAppData(),
            globalData: WideEventGlobalData()
        )
    }

    // MARK: - Subscription undo cancellation

    func testUndoCancellation_whenTimedOutAndRenewing_firesSuccessAndCompletesAsSuccess() async {
        subscriptionManager.resultSubscription = .success(SubscriptionMockFactory.subscription(status: .autoRenewable))
        wideEventMock.started = [makeUndoCancellationData(isTrial: true, method: .store, startedAt: timedOutStart)]

        await service.sendPendingEvents(trigger: .appLaunch)

        XCTAssertEqual(wideEventMock.completions.map(\.1), [.success()])
        XCTAssertEqual(pixelKit.actualFireCalls, [ExpectedFireCall(pixel: SubscriptionPixel.subscriptionSettingsUndoCancellationSuccess(isTrial: true, method: .store),
                                                                   frequency: .dailyAndCount)])
    }

    func testUndoCancellation_whenTimedOutAndNotRenewing_completesAsTimeoutWithoutPixel() async {
        subscriptionManager.resultSubscription = .success(SubscriptionMockFactory.subscription(status: .notAutoRenewable))
        wideEventMock.started = [makeUndoCancellationData(startedAt: timedOutStart)]

        await service.sendPendingEvents(trigger: .appLaunch)

        XCTAssertEqual(wideEventMock.completions.map(\.1), [.unknown(reason: "timeout")])
        XCTAssertTrue(pixelKit.actualFireCalls.isEmpty)
    }

    func testUndoCancellation_beforeTimeout_staysOpenWithoutPixel() async {
        subscriptionManager.resultSubscription = .success(SubscriptionMockFactory.subscription(status: .autoRenewable))
        wideEventMock.started = [makeUndoCancellationData(startedAt: Date().addingTimeInterval(-60 * 60))]

        await service.sendPendingEvents(trigger: .appLaunch)

        XCTAssertTrue(wideEventMock.completions.isEmpty)
        XCTAssertTrue(pixelKit.actualFireCalls.isEmpty)
    }

    func testUndoCancellation_whenFlowCompletedElsewhereDuringCheck_firesNoSecondSuccess() async {
        subscriptionManager.resultSubscription = .success(SubscriptionMockFactory.subscription(status: .autoRenewable))
        let data = makeUndoCancellationData(startedAt: timedOutStart)
        wideEventMock.started = [data]
        subscriptionManager.onGetSubscription = { [wideEventMock] in
            wideEventMock?.completeFlow(data, status: .success(), onComplete: { _, _ in })
        }

        await service.sendPendingEvents(trigger: .appLaunch)

        XCTAssertEqual(wideEventMock.completions.map(\.1), [.success()])
        XCTAssertTrue(pixelKit.actualFireCalls.isEmpty)
    }

    private var timedOutStart: Date {
        Date().addingTimeInterval(-SubscriptionUndoCancellationWideEventData.timeout - 1)
    }

    private func makeUndoCancellationData(isTrial: Bool = false,
                                          method: SubscriptionUndoCancellationMethod = .inApp,
                                          startedAt startDate: Date) -> SubscriptionUndoCancellationWideEventData {
        let data = SubscriptionUndoCancellationWideEventData(plan: .plusMonthly,
                                                             isTrial: isTrial,
                                                             daysToExpiry: .d0,
                                                             startDate: startDate)
        data.method = method
        return data
    }
}
