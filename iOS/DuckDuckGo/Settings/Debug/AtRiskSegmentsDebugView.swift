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
import FeatureFlags_iOS
import PrivacyConfig
import SwiftUI

final class AtRiskSegmentsDebugViewModel: ObservableObject {

    static let flags: [(flag: FeatureFlag, summary: String)] = [
        (.atRiskSearchCount, "Records daily search counts. Off deletes them.")
    ]

    @Published private(set) var dailySearchCounts: [Int] = []

    private let support: AtRiskSegmentDebugSupport
    private let dateProvider: () -> Date

    init(support: AtRiskSegmentDebugSupport, dateProvider: @escaping () -> Date = Date.init) {
        self.support = support
        self.dateProvider = dateProvider
        refresh()
    }

    func refresh() {
        dailySearchCounts = support.searchCounts.dailySearchCounts(endingOn: dateProvider())
    }

    // MARK: Feature flags

    func isOn(_ flag: FeatureFlag) -> Bool {
        support.featureFlagger.isFeatureOn(flag)
    }

    func isOverridden(_ flag: FeatureFlag) -> Bool {
        support.featureFlagger.localOverrides?.override(for: flag) != nil
    }

    func setFlag(_ flag: FeatureFlag, on: Bool) {
        guard isOn(flag) != on else { return }
        support.featureFlagger.localOverrides?.toggleOverride(for: flag)
        refresh()
    }

    func resetFlag(_ flag: FeatureFlag) {
        support.featureFlagger.localOverrides?.clearOverride(for: flag)
        refresh()
    }

    // MARK: Search counts

    var canWriteSearchCounts: Bool {
        isOn(.atRiskSearchCount)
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

    var body: some View {
        List {
            flagsSection
            searchCountsSection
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

    private var flagsSection: some View {
        Section(header: Text(verbatim: "Feature flags")) {
            ForEach(AtRiskSegmentsDebugViewModel.flags, id: \.flag.rawValue) { item in
                VStack(alignment: .leading, spacing: 4) {
                    Toggle(isOn: Binding(get: { model.isOn(item.flag) },
                                         set: { model.setFlag(item.flag, on: $0) })) {
                        Text(verbatim: item.flag.rawValue)
                    }
                    HStack {
                        Text(verbatim: item.summary)
                        Spacer()
                        if model.isOverridden(item.flag) {
                            Button {
                                model.resetFlag(item.flag)
                            } label: {
                                Text(verbatim: "Overridden · reset")
                            }
                            .buttonStyle(.borderless)
                        }
                    }
                    .font(.caption)
                    .foregroundColor(.secondary)
                }
            }
        }
    }

    private var searchCountsSection: some View {
        Section(header: Text(verbatim: "Search counts (per day)"), footer: Text(verbatim: searchCountsFooter)) {
            DailySearchCountsGrid(counts: model.dailySearchCounts)
            Button(role: .destructive) {
                model.clearSearchCounts()
            } label: {
                Text(verbatim: "Clear search counts")
            }
            .disabled(!model.canWriteSearchCounts)
        }
    }

    // MARK: Text

    private var searchCountsFooter: String {
        let counts = model.dailySearchCounts
        return "Day 0 is today, in US Eastern time. Today: \(counts.last ?? 0) · last 30 days: \(counts.reduce(0, +))."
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
        let index = counts.count - 1 - day
        return counts.indices.contains(index) ? counts[index] : 0
    }
}
