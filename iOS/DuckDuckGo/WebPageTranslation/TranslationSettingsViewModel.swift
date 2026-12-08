//
//  TranslationSettingsViewModel.swift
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
import os.log
import WebPageTranslation

/// The installed language packs, as the Translations settings page reads and deletes them.
protocol TranslationPacksStoring {
    func installedPacks() -> [(id: String, folder: URL)]
    func delete(_ pairID: String) throws
}

extension TranslationModels: TranslationPacksStoring {
    func installedPacks() -> [(id: String, folder: URL)] {
        installed().map { ($0.id, $0.folder) }
    }
}

struct TranslationPack: Identifiable, Equatable {
    /// The pair id, e.g. "es-en".
    let id: String
    let name: String
    let size: String
}

typealias PackDeletedToastPresenter = @MainActor (_ undo: @escaping () -> Void, _ didDismiss: @escaping () -> Void) -> Void

@MainActor
final class TranslationSettingsViewModel: ObservableObject {

    @Published private(set) var packs: [TranslationPack] = [] {
        // With nothing left to edit, the Done button disappears, so Edit mode has to end here.
        didSet {
            if packs.isEmpty {
                isEditing = false
            }
        }
    }
    @Published var isEditing = false
    @Published var askToTranslatePages: Bool {
        didSet {
            appSettings.askToTranslatePages = askToTranslatePages
            instrumentation.fire(.askToggled(enabled: askToTranslatePages))
        }
    }

    private let store: TranslationPacksStoring
    private let appSettings: AppSettings
    private let locale: Locale
    private let presentToast: PackDeletedToastPresenter
    private let presentDeleteFailedToast: @MainActor () -> Void
    private let instrumentation: WebPageTranslationInstrumenting
    /// Packs hidden from the list while their Undo toast is on screen.
    private var pendingDeletes: Set<String> = []

    init(store: TranslationPacksStoring,
         appSettings: AppSettings,
         locale: Locale = .current,
         presentToast: @escaping PackDeletedToastPresenter = TranslationSettingsViewModel.presentToastDefault,
         presentDeleteFailedToast: @escaping @MainActor () -> Void = TranslationSettingsViewModel.presentDeleteFailedToastDefault,
         instrumentation: WebPageTranslationInstrumenting = WebPageTranslationInstrumentation()) {
        self.store = store
        self.appSettings = appSettings
        self.locale = locale
        self.presentToast = presentToast
        self.presentDeleteFailedToast = presentDeleteFailedToast
        self.instrumentation = instrumentation
        self.askToTranslatePages = appSettings.askToTranslatePages
    }

    /// Reads the installed packs from disk; the page calls it each time it appears.
    func reload() {
        let installed = store.installedPacks().filter { !pendingDeletes.contains($0.id) }.map { pack in
            TranslationPack(id: pack.id,
                            name: name(forPairID: pack.id),
                            size: Self.size(of: pack.folder))
        }
        packs = installed.sorted { first, second in
            first.name.localizedCaseInsensitiveCompare(second.name) == .orderedAscending
        }
    }

    /// Hides the pack at once and deletes its files when the toast closes without Undo.
    /// The toast's closures hold the store, so leaving the page doesn't cancel the delete.
    func delete(_ pack: TranslationPack) {
        let pairID = pack.id
        let store = store
        let presentDeleteFailedToast = presentDeleteFailedToast
        let instrumentation = instrumentation
        let undo = UndoState()
        pendingDeletes.insert(pairID)
        packs.removeAll { $0.id == pairID }

        presentToast({ [weak self] in
            undo.isUndone = true
            instrumentation.fire(.packDeleteUndone(pair: pairID))
            self?.pendingDeletes.remove(pairID)
            self?.reload()
        }, { [weak self] in
            guard !undo.isUndone else { return }
            self?.pendingDeletes.remove(pairID)
            do {
                try store.delete(pairID)
                instrumentation.fire(.packDeleted(pair: pairID))
            } catch {
                instrumentation.fire(.modelDeleteFailed(source: .settings, pair: pairID, error: error))
                Logger.webPageTranslation.error("Deleting \(pairID, privacy: .public) failed: \(error.localizedDescription, privacy: .public)")
                self?.reload()
                presentDeleteFailedToast()
            }
        })
    }

    private final class UndoState {
        var isUndone = false
    }

    private static func presentToastDefault(undo: @escaping () -> Void,
                                            didDismiss: @escaping () -> Void) {
        ActionMessageView.presentTracked(message: UserText.settingsTranslationsPackDeleted,
                                         actionTitle: UserText.actionGenericUndo,
                                         presentationLocation: .withoutBottomBar,
                                         onAction: undo,
                                         onDidDismiss: didDismiss)
    }

    private static func presentDeleteFailedToastDefault() {
        ActionMessageView.present(message: UserText.settingsTranslationsPackDeleteFailed,
                                  presentationLocation: .withoutBottomBar)
    }

    /// Pair ids whose language codes contain "-", so splitting on "-" can't find the two languages.
    private static let languagesOverrides: [String: [String]] = [
        "zh-Hant-en": ["zh-Hant", "en"],
        "en-zh-Hant": ["en", "zh-Hant"]
    ]

    /// "Spanish → English" for "es-en"; the id itself when it isn't a source-target pair.
    private func name(forPairID pairID: String) -> String {
        let languages = Self.languagesOverrides[pairID] ?? pairID.split(separator: "-").map(String.init)
        guard languages.count == 2 else { return pairID }
        return locale.translationPairName(source: languages[0], target: languages[1])
    }

    private static func size(of folder: URL) -> String {
        let files = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: [.fileSizeKey])
        let bytes = (files?.allObjects as? [URL] ?? []).reduce(0) { total, file in
            total + ((try? file.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
        }
        let wholeMegabytes = (Double(bytes) / 1_000_000).rounded() * 1_000_000
        return Self.megabytesFormatter.string(fromByteCount: Int64(wholeMegabytes))
    }

    private static let megabytesFormatter: ByteCountFormatter = {
        let formatter = ByteCountFormatter()
        formatter.countStyle = .file
        formatter.allowedUnits = .useMB
        return formatter
    }()
}
