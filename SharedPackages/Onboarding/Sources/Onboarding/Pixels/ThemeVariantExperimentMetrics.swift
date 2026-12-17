//
//  ThemeVariantExperimentMetrics.swift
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
import Persistence

/// Metric policy shared independently of the app's settings, scripts, and experiment enrollment.
/// Only macOS currently wires this policy to the experiment framework.
public final class ThemeVariantExperimentMetrics {
    public enum Cohort: String, CaseIterable {
        case control
        case treatment
    }

    public enum Metric: String, CaseIterable {
        case onboardingCompleted = "onboarding_completed"
        case nonDefaultTheme = "non_default_theme"
        case customizeStepShown = "customize_step_shown"
        case themeRowShown = "theme_row_shown"
        case themeRowSkipped = "theme_row_skipped"
        case themeSelected = "theme_selected"
    }

    public enum Event: Equatable {
        case onboardingStarted(initialThemeVariant: String)
        case customizeStepShown
        case themeRowShown
        case themeRowCompleted(currentThemeVariant: String)
        case themeRowSkipped(themeVariantAtRowStart: String?)
        case themeVariantChanged
        case customizeStepCompleted(currentThemeVariant: String)
        case onboardingCompleted(currentThemeVariant: String)
        case appBecameActive(currentThemeVariant: String)
    }

    public static let nonDefaultThemeWindows = [5...7, 8...14]
    public static let completionWindows = [0...1, 0...7]
    public static let interactionWindow = 0...14
    private static let occurrenceValue = "true"

    private enum SelectionState: Codable {
        case started(initialThemeVariant: String)
        case interacted(initialThemeVariant: String)
        case finalized
    }

    private enum Key: String, StorageKeyDescribing {
        case onboardingThemeVariantExperimentSelection
    }

    private struct Settings: StoringKeys {
        let selection = StorageKey<SelectionState>(Key.onboardingThemeVariantExperimentSelection)
    }

    // The early and fully installed scripts may own different policy instances sharing the same store.
    private static let selectionLock = NSLock()
    private let cohort: () -> Cohort?
    private let defaultThemeVariant: String
    private let settings: any ThrowingKeyedStoring<Settings>
    private let fireMetric: (Metric, ClosedRange<Int>, String) -> Void

    public init(
        cohort: @escaping () -> Cohort?,
        defaultThemeVariant: String,
        keyValueStore: ThrowingKeyValueStoring,
        fireMetric: @escaping (Metric, ClosedRange<Int>, String) -> Void
    ) {
        self.cohort = cohort
        self.defaultThemeVariant = defaultThemeVariant
        self.settings = keyValueStore.throwingKeyedStoring()
        self.fireMetric = fireMetric
    }

    public func record(_ event: Event) {
        guard let cohort = cohort() else { return }
        switch event {
        case .onboardingCompleted(let variant):
            Self.completionWindows.forEach { fireMetric(.onboardingCompleted, $0, Self.occurrenceValue) }
            finalizeSelection(for: cohort, currentThemeVariant: variant)
        case .customizeStepShown:
            fireMetric(.customizeStepShown, Self.interactionWindow, Self.occurrenceValue)
        case .appBecameActive(let variant):
            guard variant != defaultThemeVariant else { return }
            Self.nonDefaultThemeWindows.forEach { fireMetric(.nonDefaultTheme, $0, Self.occurrenceValue) }
        case .onboardingStarted(let initial):
            guard cohort == .treatment else { return }
            try? Self.selectionLock.withLock {
                guard try settings.selection == nil else { return }
                try settings.set(.started(initialThemeVariant: initial), for: \.selection)
            }
        case .themeVariantChanged:
            guard cohort == .treatment else { return }
            try? Self.selectionLock.withLock {
                guard case .started(let initial) = try settings.selection else { return }
                try settings.set(.interacted(initialThemeVariant: initial), for: \.selection)
            }
        case .themeRowCompleted(let variant), .customizeStepCompleted(let variant):
            finalizeSelection(for: cohort, currentThemeVariant: variant)
        case .themeRowShown:
            guard cohort == .treatment else { return }
            fireMetric(.themeRowShown, Self.interactionWindow, Self.occurrenceValue)
        case .themeRowSkipped(let themeVariantAtRowStart):
            guard cohort == .treatment else { return }
            fireMetric(.themeRowSkipped, Self.interactionWindow, Self.occurrenceValue)
            finalizeSelection(for: cohort, currentThemeVariant: themeVariantAtRowStart)
        }
    }

    private func finalizeSelection(for cohort: Cohort, currentThemeVariant: String?) {
        guard cohort == .treatment, let currentThemeVariant else { return }
        // The first pass is final, even when the user skipped or returned to the starting colour.
        let shouldReport = try? Self.selectionLock.withLock {
            guard let selection = try settings.selection else { return false }
            if case .finalized = selection { return false }
            try settings.set(.finalized, for: \.selection)
            guard case .interacted(let initial) = selection else { return false }
            return currentThemeVariant != defaultThemeVariant && currentThemeVariant != initial
        }
        if shouldReport == true { fireMetric(.themeSelected, Self.interactionWindow, currentThemeVariant) }
    }
}
