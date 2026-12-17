//
//  DownloadsViewControllerTests.swift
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

import AppKit
import XCTest

@testable import DuckDuckGo_Privacy_Browser

@MainActor
final class DownloadsViewControllerTests: XCTestCase {

    func testShowInFinderResolvesToControllerWithoutAKeyWindow() throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try Data([1]).write(to: file)
        defer { try? FileManager.default.removeItem(at: file) }

        let item = DownloadListItem(identifier: UUID(), added: Date(), modified: Date(), downloadURL: .duckDuckGo,
                                    websiteURL: nil, fileName: file.lastPathComponent, progress: nil, fireWindowSession: nil,
                                    destinationURL: file, destinationFileBookmarkData: nil, tempURL: nil, tempFileBookmarkData: nil, error: nil)
        let store = DownloadListStoreMock()
        store.fetchBlock = { completion in completion(.success([item])) }
        let coordinator = DownloadListCoordinator(store: store,
                                                  downloadManager: FileDownloadManagerMock(),
                                                  windowControllersManager: WindowControllersManagerMock())
        let controller = DownloadsViewController(viewModel: DownloadListViewModel(fireWindowSession: nil, coordinator: coordinator),
                                                 preferences: DownloadsPreferences(persistor: DownloadsPreferencesPersistorMock()))

        let cell = try XCTUnwrap(controller.tableView(NSTableView(), viewFor: nil, row: 0) as? DownloadsCellView)
        let action = #selector(DownloadsViewController.revealDownloadAction(_:))
        let button = try XCTUnwrap(cell.subviews.compactMap { $0 as? NSButton }.first { $0.action == action })

        let target = NSApp.target(forAction: action, to: button.target, from: button)
        XCTAssertTrue(target as? DownloadsViewController === controller)
    }
}
