//
//  FeatureFlagLocalOverrides+Debug.swift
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

import Foundation

extension FeatureFlagLocalOverrides {

    public func enrollExperimentOverride<Flag: FeatureFlagDescribing>(for featureFlag: Flag) -> CohortID? {
        guard let cohort = experimentOverride(for: featureFlag) else { return nil }
        if let subfeature = remoteSubfeature(of: featureFlag) {
            experimentCohortsDebugger?.enrollForced(cohort, subfeatureID: subfeature.rawValue, parentID: subfeature.parent.rawValue)
        }
        return cohort
    }

    public func assignedExperimentOverride<Flag: FeatureFlagDescribing>(for featureFlag: Flag) -> CohortID? {
        guard let cohort = experimentOverride(for: featureFlag) else { return nil }
        guard let debugger = experimentCohortsDebugger, let subfeature = remoteSubfeature(of: featureFlag) else { return cohort }
        return debugger.experiments?[subfeature.rawValue] != nil ? cohort : nil
    }

    public var forcedExperimentSubfeatureIDs: Set<SubfeatureID> {
        experimentCohortsDebugger?.forcedSubfeatureIDs ?? []
    }

    /// Debug menu actions that make sense for the flag's current enrollment, in groups.
    public func experimentDebugActions<Flag: FeatureFlagDescribing>(for featureFlag: Flag) -> [[ExperimentDebugAction]] {
        let cohorts = featureFlag.cohortType?.cohorts.map { $0.rawValue } ?? []
        guard let enrolled = enrolledExperimentCohort(for: featureFlag) else {
            let removeForced: [ExperimentDebugAction] = experimentOverride(for: featureFlag) != nil ? [.removeForcedCohort] : []
            return [cohorts.map(ExperimentDebugAction.enrollOnNextTrigger), removeForced].filter { !$0.isEmpty }
        }
        return [
            cohorts.filter { $0 != enrolled }.map(ExperimentDebugAction.changeCohort),
            cohorts.map(ExperimentDebugAction.reenrollOnNextTrigger),
            ExperimentDebugAction.enrollmentDateOffsets.map(ExperimentDebugAction.moveEnrollmentDate),
            [.removeEnrollment]
        ].filter { !$0.isEmpty }
    }

    /// Changing cohort and moving the date keep the enrollment and fire no pixel; the rest remove it, so the next trigger enrolls again.
    public func performExperimentDebugAction<Flag: FeatureFlagDescribing>(_ action: ExperimentDebugAction, for featureFlag: Flag) {
        func enrollment(_ change: (ExperimentCohortsDebugging, SubfeatureID) -> Void) {
            guard let debugger = experimentCohortsDebugger, let subfeature = remoteSubfeature(of: featureFlag) else { return }
            change(debugger, subfeature.rawValue)
        }
        switch action {
        case .enrollOnNextTrigger(let cohort), .reenrollOnNextTrigger(let cohort):
            setExperimentCohortOverride(for: featureFlag, cohort: cohort)
            enrollment { $0.removeCohort(for: $1) }
        case .changeCohort(let cohort):
            setExperimentCohortOverride(for: featureFlag, cohort: cohort)
            enrollment { $0.switchCohort(cohort, for: $1) }
        case .moveEnrollmentDate(let daysAgo):
            enrollment { $0.setEnrollmentDate(Date().addingTimeInterval(-TimeInterval(daysAgo) * 24 * 60 * 60), for: $1) }
        case .removeForcedCohort, .removeEnrollment:
            clearOverride(for: featureFlag)
            enrollment { $0.removeCohort(for: $1) }
        }
    }

    /// The stored enrollment, whatever the override.
    public func enrolledExperimentCohort<Flag: FeatureFlagDescribing>(for featureFlag: Flag) -> CohortID? {
        remoteSubfeature(of: featureFlag).flatMap { experimentCohortsDebugger?.experiments?[$0.rawValue]?.cohortID }
    }

    func remoteSubfeature<Flag: FeatureFlagDescribing>(of featureFlag: Flag) -> (any PrivacySubfeature)? {
        guard case .remoteReleasable(let subfeature) = featureFlag.source else { return nil }
        return subfeature
    }
}

public enum ExperimentDebugAction: Hashable {
    case enrollOnNextTrigger(CohortID)
    case removeForcedCohort
    case changeCohort(CohortID)
    case reenrollOnNextTrigger(CohortID)
    case moveEnrollmentDate(daysAgo: Int)
    case removeEnrollment

    static let enrollmentDateOffsets = [1, 3, 5, 7]

    /// Leads to a new enrollment, so the experiment's fired-once pixel history should be cleared.
    public var startsNewEnrollment: Bool {
        switch self {
        case .enrollOnNextTrigger, .reenrollOnNextTrigger, .removeEnrollment: return true
        case .removeForcedCohort, .changeCohort, .moveEnrollmentDate: return false
        }
    }

    public var title: String {
        switch self {
        case .enrollOnNextTrigger(let cohort): return "Enroll on Next Trigger → \(cohort)"
        case .removeForcedCohort: return "Remove Forced Cohort"
        case .changeCohort(let cohort): return "Change Cohort → \(cohort)"
        case .reenrollOnNextTrigger(let cohort): return "Re-enroll on Next Trigger → \(cohort)"
        case .moveEnrollmentDate(let daysAgo): return "Move Enrollment Date → \(daysAgo) \(daysAgo == 1 ? "Day" : "Days") Ago"
        case .removeEnrollment: return "Remove Enrollment"
        }
    }
}
