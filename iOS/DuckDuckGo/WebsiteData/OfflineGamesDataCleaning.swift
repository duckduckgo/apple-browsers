//
//  OfflineGamesDataCleaning.swift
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

import OfflineGames
import WKAbstractions

public protocol OfflineGamesDataCleaning {

    @MainActor
    func clearSavedData(in dataStore: any DDGWebsiteDataStore) async

}

/// WebKit lists no data record for the games' custom-scheme origin, so removing data records never reaches it.
public struct DefaultOfflineGamesDataCleaner: OfflineGamesDataCleaning {

    public init() { }

    @MainActor
    public func clearSavedData(in dataStore: any DDGWebsiteDataStore) async {
        guard let dataStore = dataStore as? WebsiteDataStoreWrapper else { return }
        await OfflineGame.clearSavedData(in: dataStore.wrapped)
    }

}
