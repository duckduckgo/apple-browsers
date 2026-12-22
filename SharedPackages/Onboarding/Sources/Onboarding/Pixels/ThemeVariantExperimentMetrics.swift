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
    public enum Metric: String, CaseIterable {
        case onboardingCompleted = "onboarding_completed"
        case nonDefaultTheme = "non_default_theme"
        case customizeStepShown = "customize_step_shown"
        case themeRowShown = "theme_row_shown"
        case themeRowSkipped = "theme_row_skipped"
        case themeSelected = "theme_selected"
        case themeSelectedActive = "theme_selected_active"
        case themeSelectedKept = "theme_selected_kept"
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

    private static let secondWeekWindow = 8...14
    public static let nonDefaultThemeWindows = [5...7, secondWeekWindow]
    public static let completionWindows = [0...1, 0...7]
    public static let interactionWindow = 0...14
    private static let occurrenceValue = "true"

    private enum SelectionState: Codable {
        case started(initialThemeVariant: String)
        case interacted(initialThemeVariant: String)
        case finalized(selected: Bool)
    }

    private enum Key: String, StorageKeyDescribing {
        case onboardingThemeVariantExperimentSelection
    }

    private struct Settings: StoringKeys {
        let selection = StorageKey<SelectionState>(Key.onboardingThemeVariantExperimentSelection)
    }

    // The early and fully installed scripts may own different policy instances sharing the same store.
    private static let selectionLock = NSLock()
    private let isSelectionTrackingEnabled: () -> Bool
    private let defaultThemeVariant: String
    private let settings: any ThrowingKeyedStoring<Settings>
    private let fireMetric: (Metric, ClosedRange<Int>, String) -> Void

    public init(
        isSelectionTrackingEnabled: @escaping () -> Bool,
        defaultThemeVariant: String,
        keyValueStore: ThrowingKeyValueStoring,
        fireMetric: @escaping (Metric, ClosedRange<Int>, String) -> Void
    ) {
        self.isSelectionTrackingEnabled = isSelectionTrackingEnabled
        self.defaultThemeVariant = defaultThemeVariant
        self.settings = keyValueStore.throwingKeyedStoring()
        self.fireMetric = fireMetric
    }

    public static func resetSelection(in store: ThrowingKeyValueStoring) throws {
        let settings: any ThrowingKeyedStoring<Settings> = store.throwingKeyedStoring()
        try selectionLock.withLock {
            try settings.removeValue(for: \.selection)
        }
    }

    public func record(_ event: Event) {
        switch event {
        case .onboardingCompleted(let variant):
            Self.completionWindows.forEach { fireMetric(.onboardingCompleted, $0, Self.occurrenceValue) }
            finalizeSelection(currentThemeVariant: variant)
        case .customizeStepShown:
            fireMetric(.customizeStepShown, Self.interactionWindow, Self.occurrenceValue)
        case .appBecameActive(let variant):
            recordThemeRetention(currentThemeVariant: variant)
        case .onboardingStarted(let initial):
            try? Self.selectionLock.withLock {
                guard try settings.selection == nil else { return }
                try settings.set(.started(initialThemeVariant: initial), for: \.selection)
            }
        case .themeVariantChanged:
            guard isSelectionTrackingEnabled() else { return }
            try? Self.selectionLock.withLock {
                guard case .started(let initial) = try settings.selection else { return }
                try settings.set(.interacted(initialThemeVariant: initial), for: \.selection)
            }
        case .themeRowCompleted(let variant), .customizeStepCompleted(let variant):
            finalizeSelection(currentThemeVariant: variant)
        case .themeRowShown:
            fireMetric(.themeRowShown, Self.interactionWindow, Self.occurrenceValue)
        case .themeRowSkipped(let themeVariantAtRowStart):
            fireMetric(.themeRowSkipped, Self.interactionWindow, Self.occurrenceValue)
            finalizeSelection(currentThemeVariant: themeVariantAtRowStart)
        }
    }

    private func recordThemeRetention(currentThemeVariant: String) {
        let hasNonDefaultTheme = currentThemeVariant != defaultThemeVariant
        if hasNonDefaultTheme {
            Self.nonDefaultThemeWindows.forEach { fireMetric(.nonDefaultTheme, $0, Self.occurrenceValue) }
        }

        let selection = try? Self.selectionLock.withLock { try settings.selection }
        guard case .finalized(selected: true) = selection else { return }
        fireMetric(.themeSelectedActive, Self.secondWeekWindow, Self.occurrenceValue)
        if hasNonDefaultTheme {
            fireMetric(.themeSelectedKept, Self.secondWeekWindow, Self.occurrenceValue)
        }
    }

    private func finalizeSelection(currentThemeVariant: String?) {
        guard let currentThemeVariant, isSelectionTrackingEnabled() else { return }
        // The first pass is final, even when the user skipped or returned to the starting colour.
        let shouldReport = try? Self.selectionLock.withLock {
            let selected: Bool
            switch try settings.selection {
            case .interacted(let initial):
                selected = currentThemeVariant != defaultThemeVariant && currentThemeVariant != initial
            case .started:
                selected = false
            case .finalized, nil:
                return false
            }
            try settings.set(.finalized(selected: selected), for: \.selection)
            return selected
        }
        if shouldReport == true { fireMetric(.themeSelected, Self.interactionWindow, currentThemeVariant) }
    }
}
