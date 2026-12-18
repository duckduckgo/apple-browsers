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
    func namesStartWithACapitalInEveryLanguage() throws {
        let store = FakePacksStore(packs: [try pack("de-es", fileSizes: [1])])

        #expect(makeViewModel(store, locale: Locale(identifier: "es")).packs.map(\.name) == ["Alemán → Español"])
    }

    @available(iOS 16, macOS 13, *)
    @Test(.timeLimit(.minutes(1)))
    func oddPairIDFallsBackToTheID() throws {
        let store = FakePacksStore(packs: [try pack("xx", fileSizes: [1])])

        #expect(makeViewModel(store).packs.map(\.name) == ["xx"])
    }

    @available(iOS 16, macOS 13, *)
    @Test(.timeLimit(.minutes(1)))
    func deleteReportsWhenItCompletes() throws {
        let instrumentation = WebPageTranslationInstrumentationSpy()
        let viewModel = makeViewModel(FakePacksStore(packs: [try pack("es-en", fileSizes: [1])]), instrumentation: instrumentation)

        viewModel.delete(try #require(viewModel.packs.first))
        #expect(instrumentation.names.isEmpty)
        toasts.dismiss()

        #expect(instrumentation.names == ["page-translation_settings_pack-deleted"])
        #expect(instrumentation.pixels.first?.parameters == ["pair": "es-en"])
    }

    @available(iOS 16, macOS 13, *)
    @Test(.timeLimit(.minutes(1)))
    func undoReportsTheUndoNotTheDelete() throws {
        let instrumentation = WebPageTranslationInstrumentationSpy()
        let viewModel = makeViewModel(FakePacksStore(packs: [try pack("es-en", fileSizes: [1])]), instrumentation: instrumentation)

        viewModel.delete(try #require(viewModel.packs.first))
        toasts.undo()
        toasts.dismiss()

        #expect(instrumentation.names == ["page-translation_settings_pack-delete-undone"])
    }

    @available(iOS 16, macOS 13, *)
    @Test(.timeLimit(.minutes(1)))
    func failedDeleteReportsItsSource() throws {
        let instrumentation = WebPageTranslationInstrumentationSpy()
        let store = FakePacksStore(packs: [try pack("es-en", fileSizes: [1])])
        store.failsToDelete = true
        let viewModel = makeViewModel(store, instrumentation: instrumentation)

        viewModel.delete(try #require(viewModel.packs.first))
        toasts.dismiss()

        #expect(instrumentation.names == ["page-translation_model-delete_failed"])
        #expect(instrumentation.pixels.first?.parameters == ["source": "settings", "pair": "es-en"])
    }

    @available(iOS 16, macOS 13, *)
    @Test(.timeLimit(.minutes(1)))
    func toggleReportsItsNewValue() {
        let instrumentation = WebPageTranslationInstrumentationSpy()
        let viewModel = makeViewModel(FakePacksStore(packs: []), instrumentation: instrumentation)
        #expect(instrumentation.names.isEmpty)

        viewModel.askToTranslatePages = false
        #expect(instrumentation.pixels.map(\.parameters) == [["enabled": "false"]])
        #expect(instrumentation.names == ["page-translation_settings_ask-toggled"])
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

    @available(iOS 16, macOS 13, *)
    @Test(.timeLimit(.minutes(1)))
    func deleteHidesTheRowAndShowsTheToast() throws {
        let store = FakePacksStore(packs: [try pack("es-en", fileSizes: [1])])
        let viewModel = makeViewModel(store)

        viewModel.delete(viewModel.packs[0])

        #expect(viewModel.packs.isEmpty)
        #expect(toasts.presentedCount == 1)
        #expect(store.deleted.isEmpty)
    }

    @available(iOS 16, macOS 13, *)
    @Test(.timeLimit(.minutes(1)))
    func closingTheToastDeletesThePack() throws {
        let store = FakePacksStore(packs: [try pack("es-en", fileSizes: [1])])
        let viewModel = makeViewModel(store)

        viewModel.delete(viewModel.packs[0])
        toasts.dismiss()

        #expect(store.deleted == ["es-en"])
    }

    @available(iOS 16, macOS 13, *)
    @Test(.timeLimit(.minutes(1)))
    func undoRestoresTheRowWithoutDeleting() throws {
        let store = FakePacksStore(packs: [try pack("es-en", fileSizes: [1])])
        let viewModel = makeViewModel(store)

        viewModel.delete(viewModel.packs[0])
        toasts.undo()
        toasts.dismiss()

        #expect(viewModel.packs.map(\.id) == ["es-en"])
        #expect(store.deleted.isEmpty)
    }

    @available(iOS 16, macOS 13, *)
    @Test(.timeLimit(.minutes(1)))
    func secondDeleteDeletesTheFirstPack() throws {
        let store = FakePacksStore(packs: [try pack("es-en", fileSizes: [1]), try pack("fr-en", fileSizes: [1])])
        let viewModel = makeViewModel(store)

        viewModel.delete(viewModel.packs.first { $0.id == "es-en" }!)
        viewModel.delete(viewModel.packs.first { $0.id == "fr-en" }!)

        #expect(store.deleted == ["es-en"])
        #expect(viewModel.packs.isEmpty)
    }

    @available(iOS 16, macOS 13, *)
    @Test(.timeLimit(.minutes(1)))
    func failedDeleteBringsTheRowBack() throws {
        let store = FakePacksStore(packs: [try pack("es-en", fileSizes: [1])])
        store.failsToDelete = true
        let viewModel = makeViewModel(store)

        viewModel.delete(viewModel.packs[0])
        toasts.dismiss()

        #expect(viewModel.packs.map(\.id) == ["es-en"])
        #expect(toasts.deleteFailedCount == 1)
    }

    @available(iOS 16, macOS 13, *)
    @Test(.timeLimit(.minutes(1)))
    func failedDeleteShowsTheToastAfterLeavingThePage() throws {
        let store = FakePacksStore(packs: [try pack("es-en", fileSizes: [1])])
        store.failsToDelete = true
        var viewModel: TranslationSettingsViewModel? = makeViewModel(store)

        viewModel?.delete(viewModel!.packs[0])
        viewModel = nil
        toasts.dismiss()

        #expect(toasts.deleteFailedCount == 1)
    }

    @available(iOS 16, macOS 13, *)
    @Test(.timeLimit(.minutes(1)))
    func successfulDeleteShowsNoFailureToast() throws {
        let store = FakePacksStore(packs: [try pack("es-en", fileSizes: [1])])
        let viewModel = makeViewModel(store)

        viewModel.delete(viewModel.packs[0])
        toasts.dismiss()

        #expect(toasts.deleteFailedCount == 0)
    }

    @available(iOS 16, macOS 13, *)
    @Test(.timeLimit(.minutes(1)))
    func deleteStillHappensAfterTheViewModelIsReleased() throws {
        let store = FakePacksStore(packs: [try pack("es-en", fileSizes: [1])])
        var viewModel: TranslationSettingsViewModel? = makeViewModel(store)
        weak let released = viewModel

        viewModel?.delete(viewModel!.packs[0])
        viewModel = nil
        #expect(released == nil)
        toasts.dismiss()

        #expect(store.deleted == ["es-en"])
    }

    @available(iOS 16, macOS 13, *)
    @Test(.timeLimit(.minutes(1)))
    func deletingTheLastPackLeavesEditMode() throws {
        let store = FakePacksStore(packs: [try pack("es-en", fileSizes: [1])])
        let viewModel = makeViewModel(store)
        viewModel.isEditing = true

        viewModel.delete(viewModel.packs[0])

        #expect(!viewModel.isEditing)
    }

    @available(iOS 16, macOS 13, *)
    @Test(.timeLimit(.minutes(1)))
    func editModeStaysWhilePacksRemain() throws {
        let store = FakePacksStore(packs: [try pack("es-en", fileSizes: [1]), try pack("fr-en", fileSizes: [1])])
        let viewModel = makeViewModel(store)
        viewModel.isEditing = true

        viewModel.delete(viewModel.packs[0])
        #expect(viewModel.isEditing)

        viewModel.delete(viewModel.packs[0])
        #expect(!viewModel.isEditing)
    }

    private let toasts = FakeToasts()

    private func makeViewModel(_ store: FakePacksStore,
                               appSettings: AppSettings = AppSettingsMock(),
                               locale: Locale = Locale(identifier: "en"),
                               instrumentation: WebPageTranslationInstrumenting = WebPageTranslationInstrumentationSpy()) -> TranslationSettingsViewModel {
        let toasts = toasts
        let viewModel = TranslationSettingsViewModel(store: store,
                                                     appSettings: appSettings,
                                                     locale: locale,
                                                     presentToast: { toasts.present(undo: $0, didDismiss: $1) },
                                                     presentDeleteFailedToast: { toasts.presentDeleteFailed() },
                                                     instrumentation: instrumentation)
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

/// Like `ActionMessageView`, presenting a toast first dismisses the one on screen.
private final class FakeToasts {
    private(set) var presentedCount = 0
    private(set) var deleteFailedCount = 0
    private var current: (undo: () -> Void, didDismiss: () -> Void)?

    func presentDeleteFailed() {
        deleteFailedCount += 1
    }

    func present(undo: @escaping () -> Void, didDismiss: @escaping () -> Void) {
        dismiss()
        presentedCount += 1
        current = (undo, didDismiss)
    }

    func undo() {
        current?.undo()
    }

    func dismiss() {
        let didDismiss = current?.didDismiss
        current = nil
        didDismiss?()
    }
}

private struct DeleteFailed: Error {}

private final class FakePacksStore: TranslationPacksStoring {
    var packs: [(id: String, folder: URL)]
    var failsToDelete = false
    private(set) var deleted: [String] = []

    init(packs: [(id: String, folder: URL)]) {
        self.packs = packs
    }

    func installedPacks() -> [(id: String, folder: URL)] {
        packs
    }

    func delete(_ pairID: String) throws {
        if failsToDelete { throw DeleteFailed() }
        deleted.append(pairID)
        packs.removeAll { $0.id == pairID }
    }
}
