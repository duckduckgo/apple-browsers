//
//  WebsiteDataFireWorker.swift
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
import BrowserServicesKit
import WKAbstractions
import WebKit
import OfflineGames

struct WebsiteDataFireWorker: FireExecutorWorker {
    private let websiteDataManager: WebsiteDataManaging
    private let dataStore: (any DDGWebsiteDataStore)?
    private let idManager: DataStoreIDManaging
    private let offlineGamesSavedData: OfflineGamesSavedData
    private let dataClearingWideEventService: DataClearingWideEventService?
    
    init(websiteDataManager: WebsiteDataManaging,
         dataStore: (any DDGWebsiteDataStore)?,
         idManager: DataStoreIDManaging = DataStoreIDManager.shared,
         offlineGamesSavedData: OfflineGamesSavedData = OfflineGamesSavedData(),
         dataClearingWideEventService: DataClearingWideEventService?) {
        self.websiteDataManager = websiteDataManager
        self.dataStore = dataStore
        self.idManager = idManager
        self.offlineGamesSavedData = offlineGamesSavedData
        self.dataClearingWideEventService = dataClearingWideEventService
    }

    @MainActor
    func burnNormalModeData() async {
        // If the user is on a version that uses containers, then we'll clear the current container, then migrate it. Otherwise
        //  this is the same as `WKWebsiteDataStore.default()`
        let storeToUse = dataStore ?? DDGWebsiteDataStoreProvider.current(fireMode: false)
        
        let websiteDataResult = await websiteDataManager.clear(dataStore: storeToUse)
        updateWideEventWithWebsiteDataResults(websiteDataResult)
    }
    
    @MainActor
    func burnFireModeData() async {
        dataClearingWideEventService?.start(.clearWebsiteDataFireMode)
        let result = await clearFireModeDataStoreAndInvalidate()
        dataClearingWideEventService?.update(.clearWebsiteDataFireMode, result: result)
    }
    
    @MainActor
    private func clearFireModeDataStoreAndInvalidate() async -> Result<Void, Error> {
        guard #available(iOS 17.0, *) else {
            return .success(())
        }
        // A running cleanup keeps the old store in use, and WebKit can't remove a store that's in use.
        await websiteDataManager.cancelMemoryCacheCleanup(isFireMode: true)
        idManager.invalidateCurrentFireModeID()
        // What the games saved lives outside the WebKit store, so removing the store would leave it.
        idManager.pendingRemovalFireModeIDs.forEach(offlineGamesSavedData.erase(dataStoreIdentifier:))
        return await removeAllPendingFireModeDataStores()
    }

    @available(iOS 17.0, *)
    @MainActor
    private func removeAllPendingFireModeDataStores() async -> Result<Void, Error> {
        var lastError: Error?
        for id in idManager.pendingRemovalFireModeIDs {
            do {
                try await WKWebsiteDataStore.remove(forIdentifier: id)
                idManager.removePendingRemovalFireModeID(id)
            } catch {
                lastError = error
            }
        }
        if let lastError {
            return .failure(lastError)
        }
        return .success(())
    }
    
    @MainActor
    func burnTabData(tabViewModel: TabViewModel, domains: [String]) async {
        // If the user is on a version that uses containers, then we'll clear the current container, then migrate it. Otherwise
        //  this is the same as `WKWebsiteDataStore.default()`
        let storeToUse = dataStore ?? DDGWebsiteDataStoreProvider.current(fireMode: tabViewModel.tab.fireTab)

        // Async tasks
        let websiteDataResult = await websiteDataManager.clear(dataStore: storeToUse,
                                                               forDomains: domains,
                                                               isFireMode: tabViewModel.tab.fireTab)
        updateWideEventWithWebsiteDataResults(websiteDataResult)

    }
    
    private func updateWideEventWithWebsiteDataResults(_ result: WebsiteDataClearingResult) {
        dataClearingWideEventService?.update(.clearSafelyRemovableWebsiteData, actionResult: result.safelyRemovableData)
        dataClearingWideEventService?.update(.clearFireproofableDataForNonFireproofDomains, actionResult: result.fireproofableData)
        dataClearingWideEventService?.update(.clearCookiesForNonFireproofedDomains, actionResult: result.cookies)
        dataClearingWideEventService?.update(.removeObservationsData, actionResult: result.observationsData)
        if let removeContainersResult = result.removeAllContainersAfterDelay {
            dataClearingWideEventService?.update(.removeAllContainersAfterDelay, actionResult: removeContainersResult)
        }
    }
}
