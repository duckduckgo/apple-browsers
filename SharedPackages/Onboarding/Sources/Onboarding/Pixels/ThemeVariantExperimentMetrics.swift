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
        case themeRowSkipped
        case themeVariantChanged(String)
        case customizeStepCompleted(currentThemeVariant: String)
        case onboardingClosed
        case onboardingCompleted
        case appBecameActive(currentThemeVariant: String)
    }

    // Data Science may revise these observation windows independently of the native hooks.
    public static let nonDefaultThemeWindows = [5...7, 8...14]
    public static let completionWindows = [0...1, 0...7]
    public static let interactionWindow = 0...14

    private struct SelectionState: Codable {
        let initialThemeVariant: String
        var lastThemeVariant: String?
        var finalized = false
    }

    // The early and fully installed scripts may own different policy instances sharing the same store.
    private static let selectionLock = NSLock()
    private let cohort: () -> Cohort?
    private let readSelection: () throws -> Data?
    private let writeSelection: (Data) throws -> Void
    private let fireMetric: (Metric, ClosedRange<Int>, String) -> Void

    public init(
        cohort: @escaping () -> Cohort?,
        readSelection: @escaping () throws -> Data?,
        writeSelection: @escaping (Data) throws -> Void,
        fireMetric: @escaping (Metric, ClosedRange<Int>, String) -> Void
    ) {
        self.cohort = cohort
        self.readSelection = readSelection
        self.writeSelection = writeSelection
        self.fireMetric = fireMetric
    }

    public func record(_ event: Event) {
        guard let cohort = cohort() else { return }
        switch event {
        case .onboardingCompleted:
            Self.completionWindows.forEach { fireMetric(.onboardingCompleted, $0, "1") }
        case .customizeStepShown:
            fireMetric(.customizeStepShown, Self.interactionWindow, "1")
        case .appBecameActive(let variant):
            guard variant != "default" else { return }
            Self.nonDefaultThemeWindows.forEach { fireMetric(.nonDefaultTheme, $0, "1") }
        default:
            guard cohort == .treatment else { return }
            recordTreatmentEvent(event)
        }
    }

    private func recordTreatmentEvent(_ event: Event) {
        switch event {
        case .onboardingStarted(let initial):
            updateSelection { state in
                if state == nil { state = SelectionState(initialThemeVariant: initial) }
                return nil
            }
        case .themeRowShown:
            fireMetric(.themeRowShown, Self.interactionWindow, "1")
        case .themeRowSkipped:
            updateSelection { state in
                state?.finalized = true
                return nil
            }
            fireMetric(.themeRowSkipped, Self.interactionWindow, "1")
        case .themeVariantChanged(let variant):
            updateSelection { state in
                guard state?.finalized == false else { return nil }
                state?.lastThemeVariant = variant
                return nil
            }
        case .customizeStepCompleted(let variant):
            finalizeSelection(currentThemeVariant: variant, requiresPick: false)
        case .onboardingClosed:
            // Closing without a picker interaction must not finalize a future resumed flow.
            finalizeSelection(currentThemeVariant: nil, requiresPick: true)
        default:
            break
        }
    }

    private func finalizeSelection(currentThemeVariant: String?, requiresPick: Bool) {
        let selected = updateSelection { state in
            guard var selection = state, !selection.finalized,
                  !requiresPick || selection.lastThemeVariant != nil else { return nil }
            selection.finalized = true
            state = selection
            guard selection.lastThemeVariant != nil,
                  let variant = currentThemeVariant ?? selection.lastThemeVariant,
                  variant != selection.initialThemeVariant else { return nil }
            return variant
        }
        if let selected { fireMetric(.themeSelected, Self.interactionWindow, selected) }
    }

    @discardableResult
    private func updateSelection(_ update: (inout SelectionState?) -> String?) -> String? {
        Self.selectionLock.lock()
        defer { Self.selectionLock.unlock() }
        do {
            let previous = try readSelection()
            var state = try previous.map { try JSONDecoder().decode(SelectionState.self, from: $0) }
            let value = update(&state)
            if let state {
                let encoder = JSONEncoder()
                encoder.outputFormatting = .sortedKeys
                let data = try encoder.encode(state)
                if data != previous { try writeSelection(data) }
            }
            return value
        } catch {
            // An unreadable or unwritable state cannot safely claim one final colour per user.
            return nil
        }
    }
}
