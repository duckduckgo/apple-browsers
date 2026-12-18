//
//  SyncOwnedAccountTestProof.swift
//  DuckDuckGo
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
import Common
import DDGSync

/// Private ownership evidence for an account created by this opted-in UI-test process.
/// Neither the nonce nor account ID is exposed through accessibility or logs.
enum SyncOwnedAccountTestProof {
    private static let defaultsKey = "sync.uiTest.ownedDevelopmentAccountProof"
    private static let nonceKey = "SYNC_TEST_OWNERSHIP_NONCE"
    private static let migrationOptInKey = "SYNC_TEST_ENABLE_MIGRATION_FLOWS"
    private static let flow06DeletionOptInKey = "SYNC_TEST_ENABLE_FLOW06_DELETION"
    private static let allowDeletionKey = "SYNC_TEST_ALLOW_OWNED_ACCOUNT_DELETION"
    private static let freshDeviceKey = "SYNC_TEST_FRESH_DEVICE_UDID"
    private static let testArgument = "isRunningUITests"

    static var isMigrationUITest: Bool {
        ProcessInfo.processInfo.arguments.contains(testArgument) &&
        ProcessInfo.processInfo.environment[migrationOptInKey] == "true"
    }

    static var requiresOwnedAccountProof: Bool {
        let processInfo = ProcessInfo.processInfo
        let environment = processInfo.environment
        let nativeMarkerKeys = [migrationOptInKey, flow06DeletionOptInKey, allowDeletionKey, nonceKey, freshDeviceKey]
        let hasExplicitNativeMarker = nativeMarkerKeys.contains { environment[$0]?.isEmpty == false }

        #if SYNC_MIGRATION_TESTS
        return processInfo.arguments.contains(testArgument) ||
            hasExplicitNativeMarker ||
            UserDefaults.standard.object(forKey: defaultsKey) != nil
        #else
        return hasExplicitNativeMarker
        #endif
    }

    static var isEnabled: Bool {
        isMigrationUITest &&
        ProcessInfo.processInfo.environment[allowDeletionKey] == "true" &&
        ProcessInfo.processInfo.environment[nonceKey]?.isEmpty == false
    }

    static func bindCreatedAccount(userId: String, environment: ServerEnvironment) {
        guard isEnabled, environment == .development, !userId.isEmpty,
              let nonce = ProcessInfo.processInfo.environment[nonceKey] else { return }
        let salt = UUID().uuidString
        let digest = SHA256.hash(data: Data("\(salt):\(nonce):\(userId)".utf8))
        UserDefaults.standard.set(["salt": salt, "digest": Data(digest)], forKey: defaultsKey)
    }

    static func matchesCreatedAccount(userId: String, environment: ServerEnvironment) -> Bool {
        guard isEnabled, environment == .development, !userId.isEmpty,
              let record = UserDefaults.standard.dictionary(forKey: defaultsKey),
              let salt = record["salt"] as? String,
              let expected = record["digest"] as? Data,
              let nonce = ProcessInfo.processInfo.environment[nonceKey] else { return false }
        let actual = Data(SHA256.hash(data: Data("\(salt):\(nonce):\(userId)".utf8)))
        return expected == actual
    }

    static var hasFreshSimulatorOptIn: Bool {
        guard isEnabled,
              let expected = ProcessInfo.processInfo.environment[freshDeviceKey],
              !expected.isEmpty,
              let actual = ProcessInfo.processInfo.environment["SIMULATOR_UDID"] else { return false }
        return expected.caseInsensitiveCompare(actual) == .orderedSame
    }

    static func clear() {
        UserDefaults.standard.removeObject(forKey: defaultsKey)
    }
}
