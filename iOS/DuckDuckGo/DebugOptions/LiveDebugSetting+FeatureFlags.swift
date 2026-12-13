//
//  LiveDebugSetting+FeatureFlags.swift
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

#if DEBUG

import Core
import FeatureFlags_iOS
import Foundation
import PrivacyConfig

extension LiveDebugSetting {

    static func featureFlags(_ featureFlagger: FeatureFlagger) -> [LiveDebugSetting] {
        var settings: [LiveDebugSetting] = []
        if let decider = featureFlagger.internalUserDecider as? DefaultInternalUserDecider {
            settings.append(internalUser(decider))
        }

        guard let overrides = featureFlagger.localOverrides as? FeatureFlagLocalOverrides else { return settings }
        let requirements = IOSLaunchSettings.flagOverridesNeedInternalUser ? IOSLaunchSettings.requiresInternalUser : [:]
        for flag in FeatureFlag.locallyOverridable {
            let setting = IOSLaunchSettings.featureFlag(flag, requires: requirements) { overrides.setOverride($0, for: flag) }
            settings.append(LiveDebugSetting(
                setting,
                input: .boolean,
                takesEffect: flagTiming(flag),
                readOverride: { overrides.override(for: flag) },
                effective: { featureFlagger.isFeatureOn(for: flag) },
                defaultValue: { featureFlagger.isFeatureOn(for: flag, allowOverride: false) },
                reset: { overrides.clearFeatureFlagOverride(for: flag) }
            ))

            guard let cohortType = flag.cohortType, let flagger = featureFlagger as? DefaultFeatureFlagger else { continue }
            let cohortIDs = IOSLaunchSettings.cohortIDs(of: cohortType)
            let experiment = IOSLaunchSettings.experiment(flag, cohortIDs: cohortIDs, requires: requirements) {
                overrides.setExperimentCohortOverride(for: flag, cohort: $0)
            }
            // Reading the assignment must never enroll a user in an experiment.
            settings.append(LiveDebugSetting(
                experiment,
                input: .choice(cohortIDs),
                takesEffect: flag == .blankFrameOptimizations ? .nextLaunch : .nextCohortEvaluation,
                readOverride: { overrides.experimentOverride(for: flag) },
                effective: { flagger.debugAssignedCohort(for: flag, allowOverride: true)?.rawValue },
                defaultValue: { flagger.debugAssignedCohort(for: flag, allowOverride: false)?.rawValue },
                reset: { overrides.clearExperimentOverride(for: flag) }
            ))
        }
        return settings
    }

    private static func flagTiming(_ flag: FeatureFlag) -> Timing {
        switch flag {
        case .duckAIAndInputLiquidGlass, .launchBackgroundTask, .idleReturnNewTabPageAtLaunch, .deferInitialViewUntilForeground:
            return .nextLaunch
        default:
            return .nextFlagEvaluation
        }
    }

    private static func internalUser(_ decider: DefaultInternalUserDecider) -> LiveDebugSetting {
        let key = UserDefaultsWrapper<Bool>.Key.featureFlaggingDidVerifyInternalUser.rawValue
        return LiveDebugSetting(
            IOSLaunchSettings.internalUser(write: decider.debugSetInternalUserState),
            input: .boolean,
            takesEffect: .immediately,
            readOverride: { UserDefaults.app.object(forKey: key) as? Bool },
            effective: { decider.isInternalUser },
            reset: {
                UserDefaults.app.removeObject(forKey: key)
                decider.debugReloadInternalUserState()
            }
        )
    }
}

#endif
