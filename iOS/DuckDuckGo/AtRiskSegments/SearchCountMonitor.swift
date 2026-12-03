//
//  SearchCountMonitor.swift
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

import AttributedMetric
import Combine
import ConcurrencyExtensions
import FeatureFlags_iOS
import Foundation
import PrivacyConfig

/// Counts DuckDuckGo searches per day for the at-risk user segments.
///
/// Listens for `userDidPerformDDGSearch` and records each search in the store while the
/// `atRiskSearchCount` flag is on. When the flag is off, or turns off while the app runs,
/// it deletes the stored counts so no search history is kept.
/// The stored counts are read back to decide whether the user is in the high-volume at-risk segment.
final class SearchCountMonitor {

    private let store: SearchCountStoring
    private let featureFlagger: FeatureFlagger
    private let dateProvider: () -> Date
    private var cancellables = Set<AnyCancellable>()

    private var isEnabled: Bool {
        featureFlagger.isFeatureOn(.atRiskSearchCount)
    }

    init(store: SearchCountStoring,
         featureFlagger: FeatureFlagger,
         notificationCenter: NotificationCenter = .default,
         dateProvider: @escaping () -> Date = Date.init) {
        self.store = store
        self.featureFlagger = featureFlagger
        self.dateProvider = dateProvider

        deleteIfDisabled()

        notificationCenter.publisher(for: .userDidPerformDDGSearch)
            .sink { [weak self] _ in DispatchQueue.main.asyncOrNow { self?.handleSearch() } }
            .store(in: &cancellables)

        featureFlagger.updatesPublisher
            .sink { [weak self] in DispatchQueue.main.asyncOrNow { self?.deleteIfDisabled() } }
            .store(in: &cancellables)
    }

    private func handleSearch() {
        guard isEnabled else {
            store.deleteAll()
            return
        }
        store.recordSearch(at: dateProvider())
    }

    private func deleteIfDisabled() {
        if !isEnabled {
            store.deleteAll()
        }
    }
}
