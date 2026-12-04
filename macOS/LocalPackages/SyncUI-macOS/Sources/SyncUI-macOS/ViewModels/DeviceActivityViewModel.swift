//
//  DeviceActivityViewModel.swift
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

import Combine
import Foundation

public struct DeviceActivityEntry: Identifiable {
    public enum Action {
        case synced
        case removed
    }

    public let id: String
    let device: SyncDevice
    let date: Date
    let action: Action

    public init(id: String, device: SyncDevice, date: Date, action: Action) {
        self.id = id
        self.device = device
        self.date = date
        self.action = action
    }
}

public struct DeviceActivityPage {
    public typealias Fetch = @MainActor () async throws -> DeviceActivityPage

    let entries: [DeviceActivityEntry]
    let hasMore: Bool

    public init(entries: [DeviceActivityEntry], hasMore: Bool) {
        self.entries = entries
        self.hasMore = hasMore
    }
}

@MainActor
final class DeviceActivityViewModel: ObservableObject, Identifiable {
    enum Phase {
        case initial, loading, moreAvailable, finished, failed, accountChanged
    }

    private static let emptyPageDelayNanoseconds: UInt64 = 2_000_000_000

    @Published private(set) var entries: [DeviceActivityEntry] = []
    @Published private(set) var phase: Phase = .initial

    private let fetchPage: DeviceActivityPage.Fetch
    private let sleep: (UInt64) async throws -> Void

    init(fetchPage: @escaping DeviceActivityPage.Fetch, sleep: @escaping (UInt64) async throws -> Void = Task.sleep(nanoseconds:)) {
        self.fetchPage = fetchPage
        self.sleep = sleep
    }

    convenience init(makePageFetcher: () throws -> DeviceActivityPage.Fetch) {
        do {
            self.init(fetchPage: try makePageFetcher())
        } catch {
            self.init(fetchPage: { throw error })
        }
    }

    func loadNextPage() async {
        guard !Task.isCancelled, phase == .initial || phase == .moreAvailable else { return }
        let previousPhase = phase
        phase = .loading
        do {
            while true {
                try Task.checkCancellation()
                let page = try await fetchPage()
                try Task.checkCancellation()
                if !page.entries.isEmpty || !page.hasMore {
                    entries.append(contentsOf: page.entries)
                    phase = page.hasMore ? .moreAvailable : .finished
                    return
                }
                try await sleep(Self.emptyPageDelayNanoseconds)
            }
        } catch {
            if Task.isCancelled {
                phase = previousPhase
            } else {
                phase = error is CancellationError ? .accountChanged : .failed
            }
        }
    }
}
