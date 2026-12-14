//
//  MainViewController+SyncPairingURL.swift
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

import DDGSync

extension MainViewController {

    private func syncPairingURL(for query: String) -> SyncPairingURL? {
        guard suggestionTrayController?.hasKeyboardSelectedSuggestion != true else { return nil }
        return SyncPairingURL(addressBarQuery: query, syncService: syncService, featureFlagger: featureFlagger,
                              useUnifiedLogic: isUnifiedURLPredictionEnabled)
    }

    func openSyncPairingIfNeeded(for query: String) -> Bool {
        guard let destination = syncPairingURL(for: query) else { return false }
        let source: String
        switch destination {
        case .duckCom: source = SyncSettingsViewController.SourceConstants.pairingFromDuckCom
        case .duckAI: source = SyncSettingsViewController.SourceConstants.pairingFromDuckAI
        }
        recordNewTabPageSessionDeparture()
        dismissOmniBar(animated: false)
        segueToSettingsSync(with: source)
        return true
    }
}
