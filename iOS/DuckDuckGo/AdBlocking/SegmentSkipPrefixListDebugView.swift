//
//  SegmentSkipPrefixListDebugView.swift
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

import SegmentSkipPrefixList
import SwiftUI

struct SegmentSkipPrefixListDebugView: View {

    let manager: SegmentSkipPrefixListManager

    @State private var revision: UInt32?
    @State private var lastCheckAttempt: Date?
    @State private var lastSuccessfulCheck: Date?
    @State private var isRefreshing = false

    var body: some View {
        List {
            Section {
                row("Revision", revision.map(String.init) ?? "No list stored")
                row("Last check attempt", format(lastCheckAttempt))
                row("Last successful check", format(lastSuccessfulCheck))
            } header: {
                Text(verbatim: "Prefix List Status")
            }
            Section {
                Button {
                    Task {
                        isRefreshing = true
                        await manager.forceRefresh()
                        isRefreshing = false
                        await refresh()
                    }
                } label: {
                    Text(verbatim: isRefreshing ? "Refreshing…" : "Force refresh prefix list")
                }
                .disabled(isRefreshing)
                Button(role: .destructive) {
                    Task {
                        await manager.clearStoredList()
                        await refresh()
                    }
                } label: {
                    Text(verbatim: "Clear stored prefix list")
                }
            } footer: {
                Text(verbatim: "Force refresh checks now, even with the feature off. Without a stored list no segment lookup is made.")
            }
        }
        .navigationTitle(Text(verbatim: "Segment Skip"))
        .task { await refresh() }
    }

    private func row(_ title: String, _ value: String) -> some View {
        HStack {
            Text(verbatim: title)
            Spacer()
            Text(verbatim: value).foregroundColor(.secondary)
        }
    }

    private func format(_ date: Date?) -> String {
        date?.formatted(date: .abbreviated, time: .standard) ?? "Never"
    }

    private func refresh() async {
        revision = manager.revision
        lastCheckAttempt = await manager.lastCheckAttemptDate
        lastSuccessfulCheck = await manager.lastSuccessfulCheckDate
    }
}
