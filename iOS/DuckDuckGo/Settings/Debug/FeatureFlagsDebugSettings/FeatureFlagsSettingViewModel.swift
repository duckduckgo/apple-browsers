//
//  FeatureFlagsSettingViewModel.swift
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
import Combine
import PrivacyConfig
import Core
import ContentScopeScripts
import FeatureFlags_iOS

class FeatureFlagsSettingViewModel: ObservableObject {

    enum StateFilter: String, CaseIterable {
        case all = "All"
        case enabled = "Enabled"
        case disabled = "Disabled"
    }

    private let featureFlagger: FeatureFlagger = AppDependencyProvider.shared.featureFlagger
#if DEBUG
    private var liveSettingUpdates: AnyCancellable?
#endif

    @Published var featureFlags: [FeatureFlag] = []
    @Published var experiments: [FeatureFlag] = []
    @Published var searchText: String = ""
    @Published var stateFilter: StateFilter = .all

    var filteredFeatureFlags: [FeatureFlag] {
        var flags = featureFlags
        if !searchText.isEmpty {
            flags = flags.filter { $0.rawValue.localizedCaseInsensitiveContains(searchText) }
        }
        switch stateFilter {
        case .all:
            return flags
        case .enabled:
            return flags.filter { isFeatureEnabled($0) }
        case .disabled:
            return flags.filter { !isFeatureEnabled($0) }
        }
    }

    init() {
        self.isInternalUser = featureFlagger.internalUserDecider.isInternalUser
        let flags = FeatureFlag.locallyOverridable.sorted { $0.rawValue < $1.rawValue }
        self.featureFlags = flags.filter { $0.cohortType == nil }
        self.experiments = flags.filter { $0.cohortType != nil }
#if DEBUG
        liveSettingUpdates = NotificationCenter.default.publisher(for: LiveDebugSetting.didChange)
            .sink { [weak self] _ in
                guard let self else { return }
                isInternalUser = featureFlagger.internalUserDecider.isInternalUser
            }
#endif
    }

    @Published var isInternalUser: Bool {
        didSet {
            guard featureFlagger.internalUserDecider.isInternalUser != isInternalUser else { return }
            (featureFlagger.internalUserDecider as? DefaultInternalUserDecider)?
                .debugSetInternalUserState(isInternalUser)
        }
    }

    func isFeatureEnabled(_ flag: FeatureFlag) -> Bool {
        return featureFlagger.isFeatureOn(for: flag)
    }

    func toggleFeatureFlag(_ flag: FeatureFlag, enabled: Bool) {
        featureFlagger.localOverrides?.toggleOverride(for: flag)
        objectWillChange.send()
    }

    func getCohorts(for experiment: any FeatureFlagDescribing) -> [String] {
        return experiment.cohortType?.cohorts.map { $0.rawValue } ?? []
    }

    func setExperimentCohort(for experiment: any FeatureFlagDescribing, cohort: String) {
        featureFlagger.localOverrides?.setExperimentCohortOverride(for: experiment, cohort: cohort)
        objectWillChange.send()
    }

    func getCurrentCohort(for experiment: any FeatureFlagDescribing) -> String? {
        return featureFlagger.localOverrides?.experimentOverride(for: experiment) ?? defaultExperimentCohort(for: experiment)
    }

    func resetOverride(for flag: any FeatureFlagDescribing) {
        featureFlagger.localOverrides?.clearOverride(for: flag)
        objectWillChange.send()
    }

    func resetAllOverrides() {
        featureFlagger.localOverrides?.clearAllOverrides(for: FeatureFlag.self)
        objectWillChange.send()
    }

    func defaultValue(for flag: any FeatureFlagDescribing) -> Bool {
        return featureFlagger.isFeatureOn(for: flag, allowOverride: false)
    }

    func defaultExperimentCohort(for flag: any FeatureFlagDescribing) -> CohortID? {
        return featureFlagger.localOverrides?.currentExperimentCohort(for: flag)?.rawValue
    }
}
