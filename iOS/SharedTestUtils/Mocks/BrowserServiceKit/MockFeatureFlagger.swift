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
import Core
import Combine
import FeatureFlags_iOS

final class MockFeatureFlagger: FeatureFlagger {

    var internalUserDecider: InternalUserDecider
    var localOverrides: FeatureFlagLocalOverriding?

    var enabledFeatureFlags: [FeatureFlag] = []

    /// The cohort `resolveCohort` and `assignedCohort` return for each experiment flag.
    var cohorts: [FeatureFlag: any FeatureFlagCohortDescribing] = [:]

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
        return cohort(for: featureFlag)
    }

    func assignedCohort<Flag: FeatureFlagDescribing>(for featureFlag: Flag, allowOverride: Bool) -> (any FeatureFlagCohortDescribing)? {
        return cohort(for: featureFlag)
    }

    private func cohort<Flag: FeatureFlagDescribing>(for featureFlag: Flag) -> (any FeatureFlagCohortDescribing)? {
        (featureFlag as? FeatureFlag).flatMap { cohorts[$0] }
    }

    var allActiveExperiments: Experiments { [:] }

}
