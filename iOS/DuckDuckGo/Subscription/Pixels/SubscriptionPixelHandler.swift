//
//  SubscriptionPixelHandler.swift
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
import Subscription
import Core
import PixelKit

public struct SubscriptionPixelHandler: SubscriptionPixelHandling {

    public enum Source: String {
        case mainApp = "MainApp"
        case systemExtension = "SysExt"
    }

    let source: Source
    let pixelKit: PixelKit?

    public func handle(pixel: Subscription.SubscriptionPixelType) {

        guard pixelKit != nil else {
            assertionFailure("PixelKit not initialised!")
            return
        }

        switch pixel {
        case .invalidRefreshToken:
            pixelKit?.fire(SubscriptionPixel.subscriptionInvalidRefreshTokenDetected(source), frequency: .dailyAndCount)
        case .subscriptionIsActive:
            pixelKit?.fire(SubscriptionPixel.subscriptionActive, frequency: .legacyDaily)
        case .osDistributionActiveSubscription:
            pixelKit?.fireOSDistributionPixel(metric: .activeSubscriptions)
        case .getTokensError(let policy, let error):
            pixelKit?.fire(SubscriptionPixel.subscriptionAuthV2GetTokensError(policy, source, error), frequency: .dailyAndCount)
        case .automaticSignOut(let data, let error):
            pixelKit?.fire(SubscriptionAutomaticSignOutPixel.automaticSignOut(data, source, error), frequency: .dailyAndCount)
        case .invalidRefreshTokenSignedOut:
            pixelKit?.fire(SubscriptionPixel.subscriptionInvalidRefreshTokenSignedOut, frequency: .dailyAndCount)
        case .invalidRefreshTokenRecovered(let method):
            pixelKit?.fire(SubscriptionPixel.subscriptionInvalidRefreshTokenRecovered(method), frequency: .dailyAndCount)
        case .purchaseSuccessAfterPendingTransaction:
            pixelKit?.fire(SubscriptionPixel.subscriptionPurchaseSuccessAfterPendingTransaction(source), frequency: .dailyAndCount)
        case .pendingTransactionApproved:
            pixelKit?.fire(SubscriptionPixel.subscriptionPendingTransactionApproved(source), frequency: .dailyAndCount)
        case .backupRestored(let trigger):
            pixelKit?.fire(SubscriptionBackupTokenPixel.restored(trigger), frequency: .dailyAndCount)
        case .backupRestoreFailed(let trigger, let reason, let error):
            pixelKit?.fire(SubscriptionBackupTokenPixel.restoreFailed(trigger, reason, error), frequency: .dailyAndCount)
        case .backupRenewed:
            pixelKit?.fire(SubscriptionBackupTokenPixel.renewed, frequency: .standard)
        case .backupRenewalFailed(let error):
            pixelKit?.fire(SubscriptionBackupTokenPixel.renewalFailed(error), frequency: .dailyAndCount)
        case .backupKeychainError(let action, let operation, let error):
            pixelKit?.fire(SubscriptionBackupTokenPixel.keychainError(action, operation, error), frequency: .dailyAndCount)
        case .keychainAccessError(let accessType, let error, let keychainErrorSource):
            let parameters = [PixelParameters.subscriptionKeychainAccessType: accessType.rawValue,
                              PixelParameters.subscriptionKeychainError: error.localizedDescription,
                              PixelParameters.source: keychainErrorSource.rawValue,
                              PixelParameters.authVersion: SubscriptionAuthVersion.current]
            pixelKit?.fire(Pixel.Event.subscriptionKeychainAccessError,
                           frequency: .legacyDailyAndCount,
                           options: .parameters(parameters))
        }
    }

    public func handle(pixel: Subscription.KeychainManager.Pixel) {

        guard pixelKit != nil else {
            assertionFailure("PixelKit not initialised!")
            return
        }

        switch pixel {
        case .deallocatedWithBacklog:
            pixelKit?.fire(SubscriptionPixel.subscriptionKeychainManagerDeallocatedWithBacklog(source, tokenType: pixel.tokenType), frequency: .dailyAndCount)
        case .dataAddedToTheBacklog:
            pixelKit?.fire(SubscriptionPixel.subscriptionKeychainManagerDataAddedToTheBacklog(source, tokenType: pixel.tokenType), frequency: .dailyAndCount)
        case .dataWroteFromBacklog:
            pixelKit?.fire(SubscriptionPixel.subscriptionKeychainManagerDataWroteFromBacklog(source, tokenType: pixel.tokenType), frequency: .dailyAndCount)
        case .failedToWriteDataFromBacklog:
            pixelKit?.fire(SubscriptionPixel.subscriptionKeychainManagerFailedToWriteDataFromBacklog(source, tokenType: pixel.tokenType), frequency: .dailyAndCount)
        }
    }
}
