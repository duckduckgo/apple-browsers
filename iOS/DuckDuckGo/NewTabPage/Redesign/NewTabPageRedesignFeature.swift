//
//  NewTabPageRedesignFeature.swift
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

import Common
import BrowserServicesKit
import FeatureFlags_iOS
import Persistence
import PrivacyConfig

protocol NewTabPageRedesignFeatureProviding {

    /// Whether the redesigned New Tab Page can be shown on this device.
    var isAvailable: Bool { get }
}

struct NewTabPageRedesignFeature: NewTabPageRedesignFeatureProviding {

    private let featureFlagger: FeatureFlagger
    private let devicePlatform: DevicePlatformProviding.Type
    private let storage: any ThrowingKeyedStoring<NewTabPageRedesignStorageKeys>

    init(featureFlagger: FeatureFlagger,
         keyValueStore: ThrowingKeyValueStoring,
         devicePlatform: DevicePlatformProviding.Type = DevicePlatform.self) {
        self.featureFlagger = featureFlagger
        self.storage = keyValueStore.throwingKeyedStoring()
        self.devicePlatform = devicePlatform
    }

    var isAvailable: Bool {
        // The device check comes first, and must stay first: reading the flag on a device that can
        // never show the redesign would enrol it in the experiment cohort and dilute the results.
        guard devicePlatform.isIphone else { return false }

        return featureFlagger.isFeatureOn(followsNewUserFlag ? .newTabPageRedesignNewUsers : .newTabPageRedesign)
    }

    /// UI tests, launch profiles and the Debug menu all pick the New Tab Page with a `newTabPageRedesign`
    /// override, so it applies to new installs too.
    private var followsNewUserFlag: Bool {
        guard featureFlagger.localOverrides?.override(for: FeatureFlag.newTabPageRedesign) == nil else { return false }
        return NewTabPageRedesignNewUserCohort.isNewUser(in: storage)
    }
}

enum NewTabPageRedesignStorageKeysNamespace: String, StorageKeyDescribing {
    case isNewUser = "ntp-redesign-is-new-user"
}

struct NewTabPageRedesignStorageKeys: StoringKeys {
    let isNewUser = StorageKey<Bool>(NewTabPageRedesignStorageKeysNamespace.isNewUser)
}

/// Install-lifetime cohort telling brand-new installs apart from installs that predate it.
enum NewTabPageRedesignNewUserCohort {

    /// Must run before StatisticsLoader stores install statistics, otherwise a genuinely new install
    /// would read as existing. Written once and never cleared, so a new install stays new.
    static func assignIfNeeded(storage: any ThrowingKeyedStoring<NewTabPageRedesignStorageKeys>,
                               statisticsStore: StatisticsStore) {
        guard (try? storage.isNewUser) == nil else { return }
        try? storage.set(!statisticsStore.hasInstallStatistics, for: \NewTabPageRedesignStorageKeys.isNewUser)
    }

    /// An unassigned cohort reads as an existing user.
    static func isNewUser(in storage: any ThrowingKeyedStoring<NewTabPageRedesignStorageKeys>) -> Bool {
        (try? storage.isNewUser) ?? false
    }
}
