//
//  NewTabPageRedesignFeatureTests.swift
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

import FeatureFlags_iOS
@_spi(Testing) import Persistence
import Testing
@testable import DuckDuckGo

struct NewTabPageRedesignFeatureTests {

    private enum IphonePlatform: DevicePlatformProviding {
        static let isIphone = true
    }

    private enum IPadPlatform: DevicePlatformProviding {
        static let isIphone = false
    }

    private func makeFeature(enabledFlags: [FeatureFlag], isIphone: Bool = true, isNewUser: Bool = false) -> NewTabPageRedesignFeature {
        let store = MockKeyValueFileStore()
        let storage: any ThrowingKeyedStoring<NewTabPageRedesignStorageKeys> = store.throwingKeyedStoring()
        try? storage.set(isNewUser, for: \NewTabPageRedesignStorageKeys.isNewUser)
        return NewTabPageRedesignFeature(featureFlagger: MockFeatureFlagger(enabledFeatureFlags: enabledFlags),
                                         keyValueStore: store,
                                         devicePlatform: isIphone ? IphonePlatform.self : IPadPlatform.self)
    }

    @available(iOS 16, macOS 13, *)
    @Test("Existing user follows the existing flag", .timeLimit(.minutes(1)))
    func existingUserFollowsExistingFlag() {
        #expect(makeFeature(enabledFlags: [.newTabPageRedesign]).isAvailable)
        #expect(!makeFeature(enabledFlags: [.newTabPageRedesignNewUsers]).isAvailable)
        #expect(!makeFeature(enabledFlags: []).isAvailable)
    }

    @available(iOS 16, macOS 13, *)
    @Test("New user follows the new-user flag", .timeLimit(.minutes(1)))
    func newUserFollowsNewUserFlag() {
        #expect(makeFeature(enabledFlags: [.newTabPageRedesignNewUsers], isNewUser: true).isAvailable)
        #expect(!makeFeature(enabledFlags: [.newTabPageRedesign], isNewUser: true).isAvailable)
        #expect(!makeFeature(enabledFlags: [], isNewUser: true).isAvailable)
    }

    @available(iOS 16, macOS 13, *)
    @Test("Unassigned marker reads as an existing user", .timeLimit(.minutes(1)))
    func unassignedMarkerIsExistingUser() {
        let feature = NewTabPageRedesignFeature(featureFlagger: MockFeatureFlagger(enabledFeatureFlags: [.newTabPageRedesign]),
                                                keyValueStore: MockKeyValueFileStore(),
                                                devicePlatform: IphonePlatform.self)
        #expect(feature.isAvailable)
    }

    @available(iOS 16, macOS 13, *)
    @Test("Unavailable on iPad for either user group", .timeLimit(.minutes(1)))
    func unavailableOnIPad() {
        #expect(!makeFeature(enabledFlags: [.newTabPageRedesign], isIphone: false).isAvailable)
        #expect(!makeFeature(enabledFlags: [.newTabPageRedesignNewUsers], isIphone: false, isNewUser: true).isAvailable)
    }

    @available(iOS 16, macOS 13, *)
    @Test("Marker is set once from install statistics and never cleared", .timeLimit(.minutes(1)))
    func markerAssignedOnce() {
        let storage: any ThrowingKeyedStoring<NewTabPageRedesignStorageKeys> = MockKeyValueFileStore().throwingKeyedStoring()
        let statisticsStore = MockStatisticsStore()

        NewTabPageRedesignNewUserCohort.assignIfNeeded(storage: storage, statisticsStore: statisticsStore)
        #expect(NewTabPageRedesignNewUserCohort.isNewUser(in: storage))

        statisticsStore.atb = "v456-7"
        NewTabPageRedesignNewUserCohort.assignIfNeeded(storage: storage, statisticsStore: statisticsStore)
        #expect(NewTabPageRedesignNewUserCohort.isNewUser(in: storage))
    }

    @available(iOS 16, macOS 13, *)
    @Test("Install with statistics at first assignment is an existing user", .timeLimit(.minutes(1)))
    func existingInstallMarkedExisting() {
        let storage: any ThrowingKeyedStoring<NewTabPageRedesignStorageKeys> = MockKeyValueFileStore().throwingKeyedStoring()
        let statisticsStore = MockStatisticsStore()
        statisticsStore.atb = "v456-7"

        NewTabPageRedesignNewUserCohort.assignIfNeeded(storage: storage, statisticsStore: statisticsStore)

        #expect(!NewTabPageRedesignNewUserCohort.isNewUser(in: storage))
    }
}
