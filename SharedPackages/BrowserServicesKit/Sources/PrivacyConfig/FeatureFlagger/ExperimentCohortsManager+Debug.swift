//
//  ExperimentCohortsManager+Debug.swift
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

/// Enrolls cohorts forced from the debug menu for real. Apps inject it in debug builds only, where pixels are dry run.
public protocol ExperimentCohortsDebugging: AnyObject {
    var experiments: Experiments? { get }

    /// Subfeatures enrolled through a forced cohort. Kept active whatever the remote config says.
    var forcedSubfeatureIDs: Set<SubfeatureID> { get }

    /// Enrolls in `cohort`. A new enrollment fires the enrollment pixel; an existing one switches, keeping its date.
    func enrollForced(_ cohort: CohortID, subfeatureID: SubfeatureID, parentID: ParentFeatureID)

    /// Switches an existing enrollment to `cohort`, keeping its date. Does nothing if not enrolled.
    func switchCohort(_ cohort: CohortID, for subfeatureID: SubfeatureID)

    /// Removes the enrollment, so the next trigger enrolls again.
    func removeCohort(for subfeatureID: SubfeatureID)

    /// Rewrites the enrollment date, keeping the cohort. Does nothing if not enrolled.
    func setEnrollmentDate(_ date: Date, for subfeatureID: SubfeatureID)
}

extension ExperimentCohortsManager: ExperimentCohortsDebugging {

    public var forcedSubfeatureIDs: Set<SubfeatureID> {
        queue.sync { forcedStore?.forcedSubfeatureIDs ?? [] }
    }

    public func enrollForced(_ cohort: CohortID, subfeatureID: SubfeatureID, parentID: ParentFeatureID) {
        queue.sync {
            var experiments = store.experiments ?? Experiments()
            switch experiments[subfeatureID] {
            case .some(let current) where current.cohortID == cohort:
                break
            case .some(let current):
                experiments[subfeatureID] = ExperimentData(parentID: current.parentID, cohortID: cohort, enrollmentDate: current.enrollmentDate)
                store.experiments = experiments
            case .none:
                let enrollment = ExperimentData(parentID: parentID, cohortID: cohort, enrollmentDate: Date())
                experiments[subfeatureID] = enrollment
                store.experiments = experiments
                fireCohortAssigned(subfeatureID, enrollment)
            }
            markForced(subfeatureID)
        }
    }

    public func switchCohort(_ cohort: CohortID, for subfeatureID: SubfeatureID) {
        queue.sync {
            guard var experiments = store.experiments, let current = experiments[subfeatureID] else { return }
            experiments[subfeatureID] = ExperimentData(parentID: current.parentID, cohortID: cohort, enrollmentDate: current.enrollmentDate)
            store.experiments = experiments
            markForced(subfeatureID)
        }
    }

    public func removeCohort(for subfeatureID: SubfeatureID) {
        queue.sync {
            if var experiments = store.experiments {
                experiments.removeValue(forKey: subfeatureID)
                store.experiments = experiments
            }
            if let forcedStore {
                forcedStore.forcedSubfeatureIDs.remove(subfeatureID)
            }
        }
    }

    public func setEnrollmentDate(_ date: Date, for subfeatureID: SubfeatureID) {
        queue.sync {
            guard var experiments = store.experiments, let current = experiments[subfeatureID] else { return }
            experiments[subfeatureID] = ExperimentData(parentID: current.parentID, cohortID: current.cohortID, enrollmentDate: date)
            store.experiments = experiments
        }
    }

    private var forcedStore: ExperimentsDataStore? {
        store as? ExperimentsDataStore
    }

    private func markForced(_ subfeatureID: SubfeatureID) {
        if let forcedStore {
            forcedStore.forcedSubfeatureIDs.insert(subfeatureID)
        }
    }
}

extension ExperimentsDataStore {

    private static let forcedSubfeatureIDsKey = "ForcedExperimentSubfeatureIDs"

    var forcedSubfeatureIDs: Set<SubfeatureID> {
        get {
            guard let data = localDataStoring.data(forKey: Self.forcedSubfeatureIDsKey) else { return [] }
            return (try? JSONDecoder().decode(Set<SubfeatureID>.self, from: data)) ?? []
        }
        nonmutating set {
            localDataStoring.set(try? JSONEncoder().encode(newValue), forKey: Self.forcedSubfeatureIDsKey)
        }
    }
}

