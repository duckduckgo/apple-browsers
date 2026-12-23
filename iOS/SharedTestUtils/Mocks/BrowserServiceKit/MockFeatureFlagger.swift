//
//  MockFeatureFlagger.swift
//  DuckDuckGo
//
//  Copyright © 2024 DuckDuckGo. All rights reserved.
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

import PrivacyConfig
import Combine
import FeatureFlags_iOS

final class MockFeatureFlagger: FeatureFlagger {

    var internalUserDecider: InternalUserDecider
    var localOverrides: FeatureFlagLocalOverriding?

    var enabledFeatureFlags: [FeatureFlag] = []

    /// The cohort `resolveCohort(for:allowOverride:)` enrolls the device in, by flag. Enrolling moves it to `assignedCohorts`.
    var resolvedCohorts: [FeatureFlag: any FeatureFlagCohortDescribing] = [:]

    private let updatesSubject = PassthroughSubject<Void, Never>()

    /// The number of subscriptions established on `updatesPublisher`.
    ///
    /// Driven by Combine when a subscriber actually attaches, not by reads of `updatesPublisher`,
    /// so storing the publisher and subscribing twice counts twice, while composing a chain that
    /// reads the property once and subscribes once counts once.
    private(set) var updatesPublisherSubscriptionCount = 0

    var updatesPublisher: AnyPublisher<Void, Never> {
        updatesSubject
            .handleEvents(receiveSubscription: { [weak self] _ in
                self?.updatesPublisherSubscriptionCount += 1
            })
            .eraseToAnyPublisher()
    }

    /// Call this method in tests to trigger the updates publisher
    func triggerUpdate() {
        updatesSubject.send()
    }

    public init(internalUserDecider: InternalUserDecider = DefaultInternalUserDecider(store: MockInternalUserStoring()),
                enabledFeatureFlags: [FeatureFlag] = []) {
        self.internalUserDecider = internalUserDecider
        self.enabledFeatureFlags = enabledFeatureFlags
    }

    func isFeatureOn<Flag: FeatureFlagDescribing>(for featureFlag: Flag, allowOverride: Bool) -> Bool {
        guard let flag = featureFlag as? FeatureFlag else {
            return false
        }
        guard enabledFeatureFlags.contains(flag) else {
            return false
        }
        return true
    }

    func getCohortIfEnabled(_ subfeature: any PrivacySubfeature) -> CohortID? {
        return nil
    }

    private(set) var didCallResolveCohort: Bool = false


    func resolveCohort<Flag>(for featureFlag: Flag, allowOverride: Bool) -> (any FeatureFlagCohortDescribing)? where Flag: FeatureFlagDescribing {
        didCallResolveCohort = true
        guard let flag = featureFlag as? FeatureFlag else { return nil }
        if let assigned = assignedCohorts[flag] { return assigned }
        guard let cohort = resolvedCohorts[flag] else { return nil }
        assignedCohorts[flag] = cohort
        return cohort
    }

    /// Cohorts `assignedCohort(for:allowOverride:)` returns, by flag.
    var assignedCohorts: [FeatureFlag: any FeatureFlagCohortDescribing] = [:]

    func assignedCohort<Flag: FeatureFlagDescribing>(for featureFlag: Flag, allowOverride: Bool) -> (any FeatureFlagCohortDescribing)? {
        guard let flag = featureFlag as? FeatureFlag else { return nil }
        return assignedCohorts[flag]
    }

    var allActiveExperiments: Experiments { [:] }

}
