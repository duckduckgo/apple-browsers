//
//  DownloadMetadataFireWorker.swift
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

import Common
import os.log

struct DownloadMetadataFireWorker: FireExecutorWorker {
    let store: DownloadMetadataStore?

    func burnNormalModeData() async {
        await clear(.all)
    }

    func burnFireModeData() async {}

    func burnTabData(tabViewModel: TabViewModel, domains: [String]) async {
        guard !tabViewModel.tab.fireTab, !domains.isEmpty else { return }
        await clear(.sites(Set(domains)))
    }

    func burnTabData(tabViewModel: TabViewModel, domainResult: Result<[String], Error>) async {
        switch domainResult {
        case .success(let domains):
            await burnTabData(tabViewModel: tabViewModel, domains: domains)
        case .failure:
            guard !tabViewModel.tab.fireTab else { return }
            await clear(.all)
        }
    }

    private func clear(_ scope: DownloadMetadataStore.ClearingScope) async {
        do {
            try await store?.clear(scope)
        } catch {
            Logger.general.error("Failed to clear download metadata")
        }
    }
}
