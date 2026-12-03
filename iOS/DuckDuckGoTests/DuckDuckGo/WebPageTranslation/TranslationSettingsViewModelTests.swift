//
//  TranslationSettingsViewModelTests.swift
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
import Testing
@testable import DuckDuckGo

@MainActor
final class TranslationSettingsViewModelTests {

    private let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)

    deinit {
        try? FileManager.default.removeItem(at: root)
    }

    @available(iOS 16, macOS 13, *)
    @Test(.timeLimit(.minutes(1)))
    func listsInstalledPacksWithNamesAndSizes() throws {
        let store = FakePacksStore(packs: [try pack("es-en", fileSizes: [20_000_000, 3_000_000])])

        let packs = makeViewModel(store).packs

        #expect(packs == [TranslationPack(id: "es-en",
                                          name: "Spanish → English",
                                          size: ByteCountFormatter.string(fromByteCount: 23_000_000, countStyle: .file))])
    }

    @available(iOS 16, macOS 13, *)
    @Test(.timeLimit(.minutes(1)))
    func roundsSizeToWholeMegabytes() throws {
        let store = FakePacksStore(packs: [try pack("es-en", fileSizes: [37_200_000]), try pack("fr-en", fileSizes: [37_600_000])])

        #expect(makeViewModel(store).packs.map(\.size) == ["38 MB", "37 MB"])
    }

    @available(iOS 16, macOS 13, *)
    @Test(.timeLimit(.minutes(1)))
    func sortsPacksByName() throws {
        // Store and id order (el, fr) differ from name order (French, Greek).
        let store = FakePacksStore(packs: [try pack("el-en", fileSizes: [1]), try pack("fr-en", fileSizes: [1])])

        #expect(makeViewModel(store).packs.map(\.name) == ["French → English", "Greek → English"])
    }

    @available(iOS 16, macOS 13, *)
    @Test(.timeLimit(.minutes(1)))
    func noPacksIsEmpty() {
        #expect(makeViewModel(FakePacksStore(packs: [])).packs.isEmpty)
    }

    @available(iOS 16, macOS 13, *)
    @Test(.timeLimit(.minutes(1)))
    func pairIDWithAScriptTagUsesItsOverride() throws {
        let store = FakePacksStore(packs: [try pack("zh-Hant-en", fileSizes: [1])])

        #expect(makeViewModel(store).packs.map(\.name) == ["Chinese, Traditional → English"])
    }

    @available(iOS 16, macOS 13, *)
    @Test(.timeLimit(.minutes(1)))
    func oddPairIDFallsBackToTheID() throws {
        let store = FakePacksStore(packs: [try pack("xx", fileSizes: [1])])

        #expect(makeViewModel(store).packs.map(\.name) == ["xx"])
    }

    @available(iOS 16, macOS 13, *)
    @Test(.timeLimit(.minutes(1)))
    func toggleReadsAndWritesTheSetting() {
        let appSettings = AppSettingsMock()
        appSettings.askToTranslatePages = false
        let viewModel = makeViewModel(FakePacksStore(packs: []), appSettings: appSettings)

        #expect(!viewModel.askToTranslatePages)
        viewModel.askToTranslatePages = true
        #expect(appSettings.askToTranslatePages)
    }

    @available(iOS 16, macOS 13, *)
    @Test(.timeLimit(.minutes(1)))
    func translationsRowFollowsTheState() {
        var state = SettingsState.defaults
        let builder = SettingsMainSettingsView.SettingsViewBuilder()

        state.translationsEnabled = false
        #expect(!builder.shouldShowTranslations(state: state))
        state.translationsEnabled = true
        #expect(builder.shouldShowTranslations(state: state))
    }

    private func makeViewModel(_ store: FakePacksStore, appSettings: AppSettings = AppSettingsMock()) -> TranslationSettingsViewModel {
        let viewModel = TranslationSettingsViewModel(store: store, appSettings: appSettings, locale: Locale(identifier: "en"))
        viewModel.reload()
        return viewModel
    }

    private func pack(_ id: String, fileSizes: [Int]) throws -> (id: String, folder: URL) {
        let folder = root.appendingPathComponent(id)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        // Sparse files report their full size without taking the disk space.
        for (index, size) in fileSizes.enumerated() {
            let file = folder.appendingPathComponent("file\(index)")
            FileManager.default.createFile(atPath: file.path, contents: nil)
            let handle = try FileHandle(forWritingTo: file)
            try handle.truncate(atOffset: UInt64(size))
            try handle.close()
        }
        return (id, folder)
    }
}

private final class FakePacksStore: TranslationPacksStoring {
    var packs: [(id: String, folder: URL)]

    init(packs: [(id: String, folder: URL)]) {
        self.packs = packs
    }

    func installedPacks() -> [(id: String, folder: URL)] {
        packs
    }

    func delete(_ pairID: String) throws {
        packs.removeAll { $0.id == pairID }
    }
}
