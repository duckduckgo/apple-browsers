//
//  AtRiskSegmentsDebugView.swift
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
import Core
import FeatureFlags_iOS
import Persistence
import SwiftUI

final class AtRiskSegmentsDebugViewModel: ObservableObject {

    enum DefaultBrowserChoice: String, CaseIterable, Identifiable {
        case actual, notDefault, isDefault
        var id: String { rawValue }
        var title: String {
            switch self {
            case .actual: "Actual"
            case .notDefault: "Not default"
            case .isDefault: "Default"
            }
        }
    }

    @Published private(set) var diagnostics: AtRiskSegmentDiagnostics
    @Published private(set) var lastEvaluationDate: Date?
    @Published var earlierSearchesPerDay: Int
    @Published var recentSearchesPerDay: Int

    private let support: AtRiskSegmentDebugSupport
    private let overrides: any KeyedStoring<AtRiskSegmentDebugOverridesKeys>
    private let dateProvider: () -> Date

    init(support: AtRiskSegmentDebugSupport,
         overrides: any KeyedStoring<AtRiskSegmentDebugOverridesKeys> = UserDefaults.app.keyedStoring(),
         dateProvider: @escaping () -> Date = Date.init) {
        self.support = support
        self.overrides = overrides
        self.dateProvider = dateProvider
        let diagnostics = support.diagnostics()
        self.diagnostics = diagnostics
        lastEvaluationDate = support.lastEvaluationDate()
        earlierSearchesPerDay = diagnostics.thresholds.value(for: .highVolumeEarlierMinSearchesPerDay)
        recentSearchesPerDay = diagnostics.thresholds.value(for: .highVolumeRecentMaxSearchesPerDay)
    }

    func refresh() {
        diagnostics = support.diagnostics()
        lastEvaluationDate = support.lastEvaluationDate()
    }

    func evaluateOnNextLaunch() {
        support.clearLastEvaluationDate()
        refresh()
    }

    // MARK: Overrides

    var hasOverrides: Bool {
        overrideInstallAgeDays != nil || defaultBrowserChoice != .actual || overrideActiveDayOffsets != nil
    }

    func resetAllOverrides() {
        overrides.installAgeDays = nil
        overrides.isDefaultBrowser = nil
        overrides.activeDayOffsets = nil
        refresh()
    }

    /// What the evaluator uses: the override, else the real value.
    var usedInstallAgeDays: Int? {
        overrides.installAgeDays ?? diagnostics.actualInstallAgeDays
    }

    var usedIsDefaultBrowser: Bool? {
        overrides.isDefaultBrowser ?? diagnostics.actualIsDefaultBrowser
    }

    var overrideInstallAgeDays: Int? {
        overrides.installAgeDays
    }

    func setOverrideInstallAgeDays(_ days: Int?) {
        overrides.installAgeDays = days.map { max($0, 0) }
        refresh()
    }

    var defaultBrowserChoice: DefaultBrowserChoice {
        switch overrides.isDefaultBrowser {
        case .none: .actual
        case .some(false): .notDefault
        case .some(true): .isDefault
        }
    }

    func setDefaultBrowserChoice(_ choice: DefaultBrowserChoice) {
        switch choice {
        case .actual: overrides.isDefaultBrowser = nil
        case .notDefault: overrides.isDefaultBrowser = false
        case .isDefault: overrides.isDefaultBrowser = true
        }
        refresh()
    }

    var overrideActiveDayOffsets: Set<Int>? {
        overrides.activeDayOffsets.map { Set($0).union([0]) }
    }

    func overrideActiveDays() {
        setOverrideActiveDayOffsets((diagnostics.actualActiveDayOffsets ?? []).union([0]))
    }

    func useActualActiveDays() {
        overrides.activeDayOffsets = nil
        refresh()
    }

    func toggleActiveDay(_ offset: Int) {
        guard offset != 0, var days = overrideActiveDayOffsets else { return }
        if days.contains(offset) {
            days.remove(offset)
        } else {
            days.insert(offset)
        }
        setOverrideActiveDayOffsets(days)
    }

    func setAllActiveDays(_ isActive: Bool) {
        setOverrideActiveDayOffsets(isActive ? Set(AtRiskSegmentWindow.all) : [0])
    }

    private func setOverrideActiveDayOffsets(_ days: Set<Int>) {
        overrides.activeDayOffsets = days.union([0]).sorted()
        refresh()
    }

    // MARK: Search counts

    var isSegmentsFlagOn: Bool {
        support.featureFlagger.isFeatureOn(.atRiskSegments)
    }

    var canWriteSearchCounts: Bool {
        support.featureFlagger.isFeatureOn(.atRiskSearchCount)
    }

    func applySearchCounts() {
        guard canWriteSearchCounts else { return }
        let counts = (0..<SearchCountStore.numberOfDays).map { index -> Int in
            let offset = SearchCountStore.numberOfDays - 1 - index
            if AtRiskSegmentWindow.recent.contains(offset) { return recentSearchesPerDay }
            if AtRiskSegmentWindow.earlier.contains(offset) { return earlierSearchesPerDay }
            return 0
        }
        support.searchCounts.replaceCounts(counts, endingOn: dateProvider())
        refresh()
    }

    func clearSearchCounts() {
        support.searchCounts.deleteAll()
        refresh()
    }
}

struct AtRiskSegmentsDebugView: View {

    @StateObject private var model: AtRiskSegmentsDebugViewModel

    init(support: AtRiskSegmentDebugSupport) {
        _model = StateObject(wrappedValue: AtRiskSegmentsDebugViewModel(support: support))
    }

    private var thresholds: AtRiskSegmentThresholds { model.diagnostics.thresholds }

    var body: some View {
        List {
            segmentsSection
            launchEvaluationSection
            gatesSection
            installAgeSection
            defaultBrowserSection
            activeDaysSection
            searchCountsSection
            thresholdsSection
            featureUsageSection
        }
        .navigationTitle(Text(verbatim: "At-Risk Segments"))
        .toolbar {
            Button {
                model.refresh()
            } label: {
                Image(systemName: "arrow.clockwise")
            }
        }
        .onAppear { model.refresh() }
    }

    // MARK: Sections

    private var segmentsSection: some View {
        Section(header: Text(verbatim: "Segments"), footer: Text(verbatim: "Compare the settings below with the documented rules. ? means the inputs aren't known yet.")) {
            ForEach(AtRiskSegment.allCases, id: \.self) { segment in
                HStack {
                    Text(verbatim: Self.title(for: segment))
                    Spacer()
                    if let segments = model.diagnostics.segments {
                        Text(verbatim: segments.contains(segment) ? "✓" : "✗")
                            .foregroundColor(segments.contains(segment) ? .green : .secondary)
                    } else {
                        Text(verbatim: "?")
                            .foregroundColor(.secondary)
                    }
                }
            }
            if model.hasOverrides {
                Button(role: .destructive) {
                    model.resetAllOverrides()
                } label: {
                    Text(verbatim: "Reset all overrides")
                }
            }
        }
    }

    private var launchEvaluationSection: some View {
        Section(header: Text(verbatim: "Launch evaluation"),
                footer: Text(verbatim: "The app evaluates the segments once a day when it comes to the foreground, using the overrides below, and logs the result in Debug builds. Clear the date to evaluate again the next time the app opens.")) {
            row("Last evaluation", model.lastEvaluationDate.map { $0.formatted(date: .abbreviated, time: .shortened) } ?? "never")
            Button {
                model.evaluateOnNextLaunch()
            } label: {
                Text(verbatim: "Evaluate on next launch")
            }
            .disabled(model.lastEvaluationDate == nil)
        }
    }

    private var gatesSection: some View {
        Section(header: Text(verbatim: "Checks before the rules"),
                footer: Text(verbatim: "Shows the values in use, including overrides. A segment needs the flag on, an install of \(AtRiskSegmentEvaluator.minDaysSinceInstall)+ days, and a matching rule. Then DuckDuckGo must not be the default browser; an unknown status also excludes.")) {
            row("atRiskSegments flag", model.isSegmentsFlagOn ? "on" : "off")
            row("Install age", Self.days(model.usedInstallAgeDays) + (model.overrideInstallAgeDays == nil ? "" : " (override)"))
            row("Default browser", Self.defaultBrowserText(model.usedIsDefaultBrowser) + (model.defaultBrowserChoice == .actual ? "" : " (override)"))
        }
    }

    private var installAgeSection: some View {
        Section(header: Text(verbatim: "Install age"),
                footer: Text(verbatim: "Actual: \(Self.days(model.diagnostics.actualInstallAgeDays)). Minimum: \(AtRiskSegmentEvaluator.minDaysSinceInstall) days.")) {
            if let days = model.overrideInstallAgeDays {
                Stepper(value: Binding(get: { days }, set: { model.setOverrideInstallAgeDays($0) }), in: 0...365) {
                    Text(verbatim: "\(days) days (override)")
                }
                Button {
                    model.setOverrideInstallAgeDays(nil)
                } label: {
                    Text(verbatim: "Use actual")
                }
            } else {
                Text(verbatim: "\(Self.days(model.diagnostics.actualInstallAgeDays)) (actual)")
                Button {
                    model.setOverrideInstallAgeDays(AtRiskSegmentEvaluator.minDaysSinceInstall)
                } label: {
                    Text(verbatim: "Override install age")
                }
            }
        }
    }

    private var defaultBrowserSection: some View {
        Section(header: Text(verbatim: "Default browser"),
                footer: Text(verbatim: "Last saved check: \(Self.defaultBrowserText(model.diagnostics.actualIsDefaultBrowser)).")) {
            Picker(selection: Binding(get: { model.defaultBrowserChoice },
                                      set: { model.setDefaultBrowserChoice($0) })) {
                ForEach(AtRiskSegmentsDebugViewModel.DefaultBrowserChoice.allCases) { choice in
                    Text(verbatim: choice.title).tag(choice)
                }
            } label: {
                Text(verbatim: "Default browser")
            }
            .pickerStyle(.segmented)
        }
    }

    private var activeDaysSection: some View {
        let overridden = model.overrideActiveDayOffsets
        return Section(header: Text(verbatim: overridden == nil ? "Active days" : "Active days (override)"),
                       footer: Text(verbatim: activeDaysFooter)) {
            if let days = overridden {
                ActiveDaysGrid(activeDays: days, onToggle: model.toggleActiveDay)
                HStack(spacing: 24) {
                    Button { model.setAllActiveDays(true) } label: { Text(verbatim: "All") }
                    Button { model.setAllActiveDays(false) } label: { Text(verbatim: "None") }
                    Spacer()
                    Button { model.useActualActiveDays() } label: { Text(verbatim: "Use actual") }
                }
                .buttonStyle(.borderless)
            } else if let actual = model.diagnostics.actualActiveDayOffsets {
                ActiveDaysGrid(activeDays: actual, onToggle: nil)
                Button { model.overrideActiveDays() } label: { Text(verbatim: "Override active days") }
            } else {
                Text(verbatim: "Actual history unknown")
                Button { model.overrideActiveDays() } label: { Text(verbatim: "Override active days") }
            }
        }
    }

    private var searchCountsSection: some View {
        Section(header: Text(verbatim: "Search counts (per day)"), footer: Text(verbatim: searchCountsFooter)) {
            DailySearchCountsGrid(counts: model.diagnostics.dailySearchCounts)
            Stepper(value: $model.earlierSearchesPerDay, in: 0...100) {
                Text(verbatim: "Earlier (days 14–27): \(model.earlierSearchesPerDay)")
            }
            Stepper(value: $model.recentSearchesPerDay, in: 0...100) {
                Text(verbatim: "Recent (days 0–13): \(model.recentSearchesPerDay)")
            }
            Button {
                model.applySearchCounts()
            } label: {
                Text(verbatim: "Apply")
            }
            .disabled(!model.canWriteSearchCounts)
            Button(role: .destructive) {
                model.clearSearchCounts()
            } label: {
                Text(verbatim: "Clear search counts")
            }
        }
    }

    private var thresholdsSection: some View {
        Section(header: Text(verbatim: "Thresholds"),
                footer: Text(verbatim: "Values that differ from the default come from the remote configuration.")) {
            ForEach(Self.thresholdSettings, id: \.rawValue) { setting in
                let value = thresholds.value(for: setting)
                row(setting.rawValue, value == setting.defaultValue ? "\(value)" : "\(value) (default \(setting.defaultValue))")
            }
        }
    }

    private var featureUsageSection: some View {
        Section(header: Text(verbatim: "Feature use"),
                footer: Text(verbatim: "Single use needs none of these used. An unknown answer keeps a user out of it.")) {
            ForEach(model.diagnostics.featureUsage, id: \.title) { feature in
                row(feature.title, feature.isUsed.map { $0 ? "used" : "not used" } ?? "unknown")
            }
        }
    }

    private func row(_ title: String, _ value: String) -> some View {
        HStack {
            Text(verbatim: title)
            Spacer()
            Text(verbatim: value).foregroundColor(.secondary)
        }
    }

    private static let thresholdSettings: [AtRiskSegmentThresholds.Setting] = [
        .dailyEarlierMinActiveDays, .dailyRecentMinInactiveGap,
        .weeklyEarlierMinActiveDaysPerPeriod, .weeklyRecentMaxActiveDaysPerPeriod,
        .highVolumeEarlierMinSearchesPerDay, .highVolumeRecentMaxSearchesPerDay
    ]

    // MARK: Text

    private var activeDaysFooter: String {
        let actual: String
        if let offsets = model.diagnostics.actualActiveDayOffsets {
            let recent = offsets.filter(AtRiskSegmentWindow.recent.contains).count
            let earlier = offsets.filter(AtRiskSegmentWindow.earlier.contains).count
            actual = "Actual: \(recent) recent / \(earlier) earlier active days."
        } else {
            actual = "Actual: unknown."
        }
        return "Day 0 is today and is always active. Days 0–13 are the recent window, 14–27 the earlier one. \(actual)"
    }

    private var searchCountsFooter: String {
        let counts = model.diagnostics.dailySearchCounts
        let summary = "Day 0 is today, in US Eastern time. Today: \(counts.first ?? 0) · last 30 days: \(counts.reduce(0, +))."
        return model.canWriteSearchCounts ? summary : summary + " atRiskSearchCount is off, so searches aren't being recorded."
    }

    private static func title(for segment: AtRiskSegment) -> String {
        switch segment {
        case .daily: "Daily"
        case .weekly: "Weekly"
        case .highVolume: "High volume"
        case .singleUse: "Single use"
        }
    }

    private static func days(_ days: Int?) -> String {
        days.map { "\($0) days" } ?? "unknown"
    }

    private static func defaultBrowserText(_ isDefault: Bool?) -> String {
        switch isDefault {
        case .none: "unknown"
        case .some(true): "DuckDuckGo"
        case .some(false): "not DuckDuckGo"
        }
    }
}

private struct ActiveDaysGrid: View {

    let activeDays: Set<Int>
    /// `nil` makes the grid read-only.
    let onToggle: ((Int) -> Void)?

    private static let weeks = [0...6, 7...13, 14...20, 21...27]

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ForEach(Self.weeks, id: \.lowerBound) { week in
                HStack(spacing: 6) {
                    Text(verbatim: "\(week.lowerBound)–\(week.upperBound)")
                        .font(.caption.monospacedDigit())
                        .foregroundColor(.secondary)
                        .frame(width: 44, alignment: .leading)
                    ForEach(Array(week), id: \.self) { day in
                        Button {
                            onToggle?(day)
                        } label: {
                            RoundedRectangle(cornerRadius: 4)
                                .fill(activeDays.contains(day) ? Color.accentColor : Color.secondary.opacity(0.2))
                                .frame(width: 26, height: 26)
                                .overlay(Text(verbatim: "\(day)")
                                    .font(.caption2.monospacedDigit())
                                    .foregroundColor(activeDays.contains(day) ? .white : .secondary))
                        }
                        .buttonStyle(.borderless)
                        .disabled(onToggle == nil || day == 0)
                    }
                    Spacer(minLength: 4)
                    Text(verbatim: "\(week.filter(activeDays.contains).count)")
                        .font(.caption.monospacedDigit())
                        .foregroundColor(.secondary)
                }
                if week.upperBound == AtRiskSegmentWindow.recent.upperBound {
                    Divider()
                }
            }
        }
        .padding(.vertical, 4)
    }
}

private struct DailySearchCountsGrid: View {

    let counts: [Int]

    private static let rows = [0...6, 7...13, 14...20, 21...27, 28...29]

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            ForEach(Self.rows, id: \.lowerBound) { days in
                HStack(spacing: 6) {
                    Text(verbatim: "\(days.lowerBound)–\(days.upperBound)")
                        .foregroundColor(.secondary)
                        .frame(width: 44, alignment: .leading)
                    ForEach(Array(days), id: \.self) { day in
                        Text(verbatim: "\(count(daysBeforeToday: day))")
                            .frame(width: 26)
                    }
                }
                .font(.caption.monospacedDigit())
            }
        }
        .padding(.vertical, 4)
    }

    private func count(daysBeforeToday day: Int) -> Int {
        counts.indices.contains(day) ? counts[day] : 0
    }
}
