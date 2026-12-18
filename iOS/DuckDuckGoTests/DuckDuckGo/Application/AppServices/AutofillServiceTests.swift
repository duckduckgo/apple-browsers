//
//  AutofillServiceTests.swift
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
import Testing
@_spi(Testing) import Persistence
@testable import DuckDuckGo

final class AutofillServiceTests {

    private static let migrationKey = "com.duckduckgo.autofill.keystore.accessibility.migrated.v4"

    private var mockKeyValueStore: ThrowingKeyValueStoring!
    private var mockFeatureFlagger: MockFeatureFlagger!
    private let migrationQueue = DispatchQueue(label: "AutofillServiceTests.migration")
    private var migrationCallCount = 0

    init() throws {
        let store = MockKeyValueFileStore()
        mockKeyValueStore = store
        mockFeatureFlagger = MockFeatureFlagger()
    }

    private func makeService(migrationResult: Bool) -> AutofillService {
        AutofillService(keyValueStore: mockKeyValueStore,
                        featureFlagger: mockFeatureFlagger,
                        migrationQueue: migrationQueue,
                        migrateKeychainAccessibility: { [weak self] in
                            self?.migrationCallCount += 1
                            return migrationResult
                        })
    }

    private func migrationFlag() -> Bool? {
        try? mockKeyValueStore.object(forKey: Self.migrationKey) as? Bool
    }

    @available(iOS 16, macOS 13, *)
    @Test("init() when feature enabled and migration not completed should migrate and set flag on success",
          .timeLimit(.minutes(1)))
    func initMigratesAccessibilityWhenFeatureEnabled() {
        mockFeatureFlagger.enabledFeatureFlags = [.migrateKeychainAccessibility]

        _ = makeService(migrationResult: true)
        migrationQueue.sync {}

        #expect(migrationCallCount == 1)
        #expect(migrationFlag() == true)
    }

    @available(iOS 16, macOS 13, *)
    @Test("init() when feature disabled should not attempt migration", .timeLimit(.minutes(1)))
    func initSkipsMigrationWhenFeatureDisabled() {
        mockFeatureFlagger.enabledFeatureFlags = []

        _ = makeService(migrationResult: true)
        migrationQueue.sync {}

        #expect(migrationCallCount == 0)
        #expect(migrationFlag() == nil)
    }

    @available(iOS 16, macOS 13, *)
    @Test("init() when migration already completed should not migrate again", .timeLimit(.minutes(1)))
    func initSkipsMigrationWhenAlreadyCompleted() throws {
        mockFeatureFlagger.enabledFeatureFlags = [.migrateKeychainAccessibility]
        try mockKeyValueStore.set(true, forKey: Self.migrationKey)

        _ = makeService(migrationResult: true)
        migrationQueue.sync {}

        #expect(migrationCallCount == 0)
        #expect(migrationFlag() == true)
    }

    @available(iOS 16, macOS 13, *)
    @Test("init() when migration fails should not set flag, so the next launch retries", .timeLimit(.minutes(1)))
    func initDoesNotSetFlagWhenMigrationFails() {
        mockFeatureFlagger.enabledFeatureFlags = [.migrateKeychainAccessibility]

        _ = makeService(migrationResult: false)
        migrationQueue.sync {}
        #expect(migrationCallCount == 1)
        #expect(migrationFlag() == nil)

        _ = makeService(migrationResult: true)
        migrationQueue.sync {}
        #expect(migrationCallCount == 2)
        #expect(migrationFlag() == true)
    }

    @available(iOS 16, macOS 13, *)
    @Test("init() returns before the keychain migration runs and runs it on the migration queue", .timeLimit(.minutes(1)))
    func initDoesNotRunMigrationSynchronously() {
        mockFeatureFlagger.enabledFeatureFlags = [.migrateKeychainAccessibility]
        let queue = DispatchQueue(label: "AutofillServiceTests.inactive", attributes: .initiallyInactive)
        var ranOnMigrationQueue = false

        _ = AutofillService(keyValueStore: mockKeyValueStore,
                            featureFlagger: mockFeatureFlagger,
                            migrationQueue: queue,
                            migrateKeychainAccessibility: {
                                dispatchPrecondition(condition: .onQueue(queue))
                                ranOnMigrationQueue = true
                                return true
                            })

        #expect(ranOnMigrationQueue == false)
        #expect(migrationFlag() == nil)

        queue.activate()
        queue.sync {}

        #expect(ranOnMigrationQueue == true)
        #expect(migrationFlag() == true)
    }

}
