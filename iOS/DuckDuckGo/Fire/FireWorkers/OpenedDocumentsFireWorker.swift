//
//  OpenedDocumentsFireWorker.swift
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

import Foundation

enum OpenedDocuments {
    static var directory: URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("OpenedDocuments", isDirectory: true)
    }
}

struct OpenedDocumentsFireWorker: FireExecutorWorker {

    private let tabManager: TabManaging
    private let fileManager: FileManager

    init(tabManager: TabManaging, fileManager: FileManager = .default) {
        self.tabManager = tabManager
        self.fileManager = fileManager
    }

    @MainActor
    func burnNormalModeData() async {
        removeCopiesNotShownInOpenTabs()
    }

    @MainActor
    func burnFireModeData() async {
        removeCopiesNotShownInOpenTabs()
    }

    /// Like site data, a burned tab's documents are deleted even when another tab shows them.
    @MainActor
    func burnTabData(tabViewModel: TabViewModel, domains: [String]) async {
        let openedDirectory = OpenedDocuments.directory.resolvingSymlinksInPath().path
        let copyDirectories = tabViewModel.tab.openedDocumentURLs
            .map { $0.deletingLastPathComponent().resolvingSymlinksInPath() }
            .filter { $0.deletingLastPathComponent().path == openedDirectory }
        for copyDirectory in Set(copyDirectories) {
            try? fileManager.removeItem(at: copyDirectory)
        }
    }

    /// Clearing data can keep tabs open, and deleting the copy a tab shows would break its reload.
    @MainActor
    private func removeCopiesNotShownInOpenTabs() {
        let directory = OpenedDocuments.directory.resolvingSymlinksInPath()
        guard let copyDirectories = try? fileManager.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil) else { return }
        let shownCopyDirectories = Set(tabManager.allTabsModel.tabs
            .compactMap { $0.link?.url }
            .filter(\.isFileURL)
            .map { $0.resolvingSymlinksInPath().deletingLastPathComponent().path })
        for copyDirectory in copyDirectories where !shownCopyDirectories.contains(copyDirectory.resolvingSymlinksInPath().path) {
            try? fileManager.removeItem(at: copyDirectory)
        }
    }
}
