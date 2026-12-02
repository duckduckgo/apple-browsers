//
//  ExperimentEnrollmentDebugMenu.swift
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

import AppKit
import FeatureFlags_macOS
import PrivacyConfig

/// Enrolls the user in an experiment cohort the same way a real enrollment does, mirroring the
/// Windows "A/B/N Experiments" debug menu.
///
/// A cohort override in Feature Flag Overrides changes what the app shows but never enrolls the user,
/// so experiment pixels are dropped. Enrolling here stores the enrollment and fires
/// `experiment_enroll_…`, so metric pixels fire too. Only cohorts the privacy config offers are listed,
/// because experiment pixels only fire for experiments the config enables.
final class ExperimentEnrollmentDebugMenu: NSMenu, NSMenuDelegate {
    private struct EnrollmentRequest {
        let subfeature: any PrivacySubfeature
        let cohortID: CohortID
        let daysAgo: Int
    }

    private let enrollmentOffsets: [(title: String, daysAgo: Int)] = [
        ("now", 0),
        ("yesterday", 1),
        ("5 days ago", 5),
        ("10 days ago", 10)
    ]

    private let experiments: [any PrivacySubfeature]
    private let knownCohorts: [SubfeatureID: [CohortID]]
    private let cohortsManager: ExperimentCohortsDebugging
    private let privacyConfigurationManager: PrivacyConfigurationManaging
    private let dateFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateStyle = .short
        formatter.timeStyle = .short
        return formatter
    }()

    init(
        cohortsManager: ExperimentCohortsDebugging,
        privacyConfigurationManager: PrivacyConfigurationManaging,
        experimentFlags: [FeatureFlag] = FeatureFlag.allCases.filter { $0.cohortType != nil }
    ) {
        self.cohortsManager = cohortsManager
        self.privacyConfigurationManager = privacyConfigurationManager
        var experiments: [any PrivacySubfeature] = []
        var knownCohorts: [SubfeatureID: [CohortID]] = [:]
        for flag in experimentFlags {
            guard case .remoteReleasable(let subfeature) = flag.source else { continue }
            let cohorts: [any FeatureFlagCohortDescribing] = flag.cohortType?.cohorts ?? []
            experiments.append(subfeature)
            knownCohorts[subfeature.rawValue] = cohorts.map { $0.rawValue }
        }
        self.experiments = experiments
        self.knownCohorts = knownCohorts
        super.init(title: "")
        delegate = self
        // Built when opened, not at launch: reading an experiment's state can store its rollout decision.
        // The placeholder keeps the submenu non-empty so AppKit doesn't disable its parent item.
        let placeholder = NSMenuItem(title: "Loading…")
        placeholder.isEnabled = false
        items = [placeholder]
    }

    required init(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        rebuildItems()
    }

    private func rebuildItems() {
        let enrollments = cohortsManager.experiments ?? [:]
        items = experiments.map { experiment in
            let offeredCohorts = offeredCohorts(for: experiment)
            let item = NSMenuItem(title: experiment.rawValue)
            if let enrollment = enrollments[experiment.rawValue] {
                item.title = enrolledTitle(for: experiment, enrollment: enrollment, offeredCohorts: offeredCohorts)
                item.submenu = NSMenu(title: "") {
                    NSMenuItem(title: "Reset Enrollment", action: #selector(resetEnrollment(_:)), target: self, representedObject: experiment.rawValue)
                }
            } else {
                item.title = "\(experiment.rawValue) – Enroll"
                item.submenu = enrollSubmenu(for: experiment, offeredCohorts: offeredCohorts)
            }
            return item
        }
    }

    /// Matches what `allActiveExperiments` accepts, so an enrollment made from the menu gets metric pixels,
    /// limited to cohorts this build declares, so the app can act on the chosen cohort.
    private func offeredCohorts(for experiment: any PrivacySubfeature) -> [CohortID] {
        let config = privacyConfigurationManager.privacyConfig
        let state = config.stateFor(subfeatureID: experiment.rawValue, parentFeatureID: experiment.parent.rawValue)
        guard state == .enabled || state == .disabled(.targetDoesNotMatch) else { return [] }
        let declared = knownCohorts[experiment.rawValue] ?? []
        return (config.cohorts(for: experiment)?.map(\.name) ?? []).filter(declared.contains)
    }

    private func enrolledTitle(for experiment: any PrivacySubfeature, enrollment: ExperimentData, offeredCohorts: [CohortID]) -> String {
        let missingFromConfig = offeredCohorts.contains(enrollment.cohortID) ? "" : ", not enabled in privacy config"
        return "\(experiment.rawValue) (\(enrollment.cohortID), \(dateFormatter.string(from: enrollment.enrollmentDate))\(missingFromConfig))"
    }

    private func enrollSubmenu(for experiment: any PrivacySubfeature, offeredCohorts: [CohortID]) -> NSMenu {
        let menu = NSMenu(title: "")
        guard !offeredCohorts.isEmpty else {
            let item = NSMenuItem(title: "Not enabled in privacy config")
            item.isEnabled = false
            menu.addItem(item)
            return menu
        }
        for cohortID in offeredCohorts {
            for offset in enrollmentOffsets {
                let request = EnrollmentRequest(subfeature: experiment, cohortID: cohortID, daysAgo: offset.daysAgo)
                menu.addItem(NSMenuItem(title: "\(cohortID) – \(offset.title)", action: #selector(enroll(_:)), target: self, representedObject: request))
            }
        }
        return menu
    }

    @objc private func enroll(_ sender: NSMenuItem) {
        guard let request = sender.representedObject as? EnrollmentRequest,
              offeredCohorts(for: request.subfeature).contains(request.cohortID),
              let enrollmentDate = Calendar.current.date(byAdding: .day, value: -request.daysAgo, to: Date()) else { return }
        let enrollment = ExperimentData(parentID: request.subfeature.parent.rawValue, cohortID: request.cohortID, enrollmentDate: enrollmentDate)
        cohortsManager.enroll(in: request.subfeature.rawValue, experiment: enrollment)
    }

    @objc private func resetEnrollment(_ sender: NSMenuItem) {
        guard let subfeatureID = sender.representedObject as? SubfeatureID else { return }
        cohortsManager.removeEnrollment(from: subfeatureID)
    }
}
