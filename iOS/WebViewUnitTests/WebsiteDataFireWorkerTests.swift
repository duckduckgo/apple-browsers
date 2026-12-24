//
//  WebsiteDataFireWorkerTests.swift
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

import XCTest
import WebKit
@_spi(Testing) import Persistence
@testable import DuckDuckGo
@testable import OfflineGames

@MainActor
final class WebsiteDataFireWorkerTests: XCTestCase {

    func test_WhenBurningFireModeData_ThenOnlyWhatTheGamesSavedInFireModeIsErased() async throws {
        guard #available(iOS 17, *) else { throw XCTSkip("Fire mode data stores need iOS 17") }
        let savedData = OfflineGamesSavedData(defaults: UserDefaults(suiteName: UUID().uuidString)!)
        let idManager = DataStoreIDManager(store: MockKeyValueStore())
        let fireModeStore = WKWebsiteDataStore(forIdentifier: idManager.currentFireModeID)
        saveMute(in: fireModeStore, savedData: savedData)
        saveMute(in: .default(), savedData: savedData)
        let worker = WebsiteDataFireWorker(websiteDataManager: MockWebsiteDataManager(),
                                           dataStore: nil,
                                           idManager: idManager,
                                           offlineGamesSavedData: savedData,
                                           dataClearingWideEventService: nil)

        await worker.burnFireModeData()

        XCTAssertEqual(savedData.values(for: fireModeStore), [:])
        XCTAssertEqual(savedData.values(for: .default()), ["muted": "true"])
    }

    private func saveMute(in dataStore: WKWebsiteDataStore, savedData: OfflineGamesSavedData) {
        var request = URLRequest(url: URL(string: "duck://games/storage")!)
        request.httpMethod = "POST"
        request.mainDocumentURL = OfflineGame.indexURL
        request.httpBody = Data(#"{"key":"muted","value":"true"}"#.utf8)
        XCTAssertTrue(savedData.save(request, dataStore: dataStore))
    }
}
