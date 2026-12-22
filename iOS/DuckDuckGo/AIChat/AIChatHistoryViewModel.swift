//
//  AIChatHistoryViewModel.swift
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

import Combine
import Foundation
import UIKit
import AIChat
import BrowserPrivacy
import PrivacyConfig
import DesignResourcesKitIcons
import os.log
import FeatureFlags_iOS

@MainActor
final class AIChatHistoryViewModel: ObservableObject {

    enum Section: Int, CaseIterable {
        case pinned
        case recent
    }

    @Published private(set) var pinned: [DuckAiChat] = []
    @Published private(set) var recent: [DuckAiChat] = []
    @Published private(set) var hasLoaded: Bool = false

    /// Distinct from `isEmpty` so the UI can show an error state rather than "no chats yet".
    @Published private(set) var loadFailed: Bool = false

    @Published private(set) var query: String = ""

    /// Lags `query` by the debounce interval. Read this (not `query`) for UI checks that
    /// must stay consistent with the rows on screen.
    @Published private(set) var effectiveQuery: String = ""

    var isEmpty: Bool { pinned.isEmpty && recent.isEmpty }

    var isFilterApplied: Bool { !effectiveQuery.isEmpty }

    /// Number of chats currently visible (respects the active filter).
    var visibleChatCount: Int { pinned.count + recent.count }

    /// Count of ALL chats in the current store, independent of the active search filter. `burnAllChats`
    /// clears every chat, so the confirmation must reflect the full scope — not just the matches
    /// currently shown in `pinned`/`recent`.
    private(set) var totalChatCount: Int = 0

    /// Every stored chat, unfiltered by search; nil until the first read and after a failed one, when nothing is known.
    @Published private(set) var storedChatIds: Set<String>?

    private let reader: ChatHistoryReading
    private let fireExecutor: FireExecuting?
    private let downloader: ChatHistoryDownloading?
    /// Read when an export starts, not when the list is built: a long-lived list would otherwise keep an empty catalog.
    private let modelDisplays: () -> [String: ModelDisplay]
    private let pinner: ChatPinning?
    private let mutationQueue: DispatchQueue
    private let instrumentation: AIChatHistoryInstrumentation
    private let source: AIChatHistorySource
    private let featureFlagger: FeatureFlagger
    private let isFireMode: Bool
    /// Read when New Chat is tapped in the empty state, so it reflects the tab under the sheet at that moment.
    private let isOnBlankDuckAIChat: () -> Bool
    private let isOnDuckAITab: () -> Bool
    private var cancellables: Set<AnyCancellable> = []

    /// Gates the redesigned Chats UI (overflow menu + multi-select); off keeps the original layout.
    var isRedesignEnabled: Bool {
        featureFlagger.isFeatureOn(.aiChatHistoryMultiselect)
    }

    weak var delegate: AIChatHistoryViewModelDelegate?

    init(
        reader: ChatHistoryReading,
        featureFlagger: FeatureFlagger = AppDependencyProvider.shared.featureFlagger,
        fireExecutor: FireExecuting? = nil,
        downloader: ChatHistoryDownloading? = nil,
        modelDisplays: @escaping () -> [String: ModelDisplay] = { [:] },
        pinner: ChatPinning? = nil,
        source: AIChatHistorySource = .browserMenu,
        isFireMode: Bool = false,
        isOnBlankDuckAIChat: @escaping () -> Bool = { false },
        isOnDuckAITab: @escaping () -> Bool = { false },
        mutationQueue: DispatchQueue = DispatchQueue(label: "chat-history.mutation", qos: .userInitiated),
        instrumentation: AIChatHistoryInstrumentation = DefaultAIChatHistoryInstrumentation()
    ) {
        self.reader = reader
        self.featureFlagger = featureFlagger
        self.fireExecutor = fireExecutor
        self.downloader = downloader
        self.modelDisplays = modelDisplays
        self.pinner = pinner
        self.source = source
        self.isFireMode = isFireMode
        self.isOnBlankDuckAIChat = isOnBlankDuckAIChat
        self.isOnDuckAITab = isOnDuckAITab
        self.mutationQueue = mutationQueue
        self.instrumentation = instrumentation

        // `.failure` as a sentinel keeps the combined publisher alive for `loadFailed`.
        let chats: AnyPublisher<Result<[DuckAiChat], Error>, Never> = reader.chatsPublisher()
            .map(Result.success)
            .catch { Just(.failure($0)) }
            .eraseToAnyPublisher()

        // `prepend("")` seeds the initial empty query so chats can render immediately on
        // warm re-open; `dropFirst().debounce(...)` then handles typed values.
        let queryStream = $query
            .dropFirst()
            .debounce(for: .milliseconds(150), scheduler: DispatchQueue.main)
            .prepend("")

        Publishers.CombineLatest(chats, queryStream)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] result, query in
                self?.apply(result: result, query: query)
            }
            .store(in: &cancellables)
    }

    private func apply(result: Result<[DuckAiChat], Error>, query: String) {
        let trimmed = query.trimmingCharacters(in: .whitespaces)
        switch result {
        case .success(let allChats):
            let filtered = trimmed.isEmpty
                ? allChats
                : allChats.filter { $0.title.localizedCaseInsensitiveContains(trimmed) }
            loadFailed = false
            totalChatCount = allChats.count
            storedChatIds = Set(allChats.map(\.chatId))
            pinned = filtered.filter(\.pinned)
            recent = filtered.filter { !$0.pinned }
        case .failure(let error):
            if !loadFailed {
                instrumentation.loadFailed(error: error)
            }
            loadFailed = true
            totalChatCount = 0
            storedChatIds = nil
            pinned = []
            recent = []
        }
        // Trimmed so whitespace-only doesn't read as "user is searching" downstream.
        effectiveQuery = trimmed
        hasLoaded = true
    }

    // MARK: - Table data source

    var numberOfSections: Int { Section.allCases.count }

    func title(forSection section: Int) -> String? {
        guard let section = Section(rawValue: section) else { return nil }
        switch section {
        case .pinned: return pinned.isEmpty ? nil : UserText.aiChatHistoryPinnedSectionTitle
        case .recent: return recent.isEmpty ? nil : UserText.aiChatHistoryRecentSectionTitle
        }
    }

    func numberOfRows(in section: Int) -> Int {
        chats(in: section)?.count ?? 0
    }

    func title(forRowAt indexPath: IndexPath) -> String? {
        chat(at: indexPath)?.title
    }

    func icon(forRowAt indexPath: IndexPath) -> UIImage? {
        guard let chat = chat(at: indexPath),
              chat.pinned || !featureFlagger.isFeatureOn(.aiChatVoiceInExistingChat) else { return nil }
        return Self.icon(for: chat)
    }

    // MARK: - Row identity

    /// Resolve the stable chat id at gesture-start, then pass it to the intent. Don't
    /// re-resolve from the index path later — `pinned`/`recent` can shift between gesture
    /// start and commit, so the index path may point at a different chat.
    func chatId(forRowAt indexPath: IndexPath) -> String? {
        chat(at: indexPath)?.chatId
    }

    // MARK: - Intents

    /// Call once when the screen is first presented. Fires the screen-shown impression.
    func screenDidLoad() {
        instrumentation.screenShown(source: source)
    }

    func searchActivated() {
        instrumentation.searchActivated()
    }

    func editModeEntered() {
        instrumentation.editModeEntered()
    }

    func fireAllTapped() {
        instrumentation.fireAllTapped()
    }

    func screenWillClose() {
        delegate?.viewModelWillClose()
    }

    func newChatTapped() {
        instrumentation.newChatTapped()
        delegate?.viewModelDidRequestOpenNewChat()
    }

    /// The original layout's Open Duck.ai button; the redesign shows New Chat in the toolbar instead.
    func emptyStateCTATapped() {
        instrumentation.emptyCTATapped()
        delegate?.viewModelDidRequestOpenNewChat()
    }

    /// Over a blank Duck.ai chat there is nothing newer to open, so New Chat returns to it, the way X does.
    func emptyStateNewChatTapped() {
        instrumentation.newChatTapped()
        if isOnBlankDuckAIChat() {
            delegate?.viewModelDidRequestReturnToCurrentChat()
        } else {
            delegate?.viewModelDidRequestOpenNewChat()
        }
    }

    func openDuckAISettings() {
        delegate?.viewModelDidRequestDuckAISettings()
    }

    func openChat(chatId: String) {
        instrumentation.chatOpened()
        delegate?.viewModelDidRequestOpenChat(chatId: chatId)
    }

    func openChatProtection() {
        instrumentation.chatProtectionTapped()
        delegate?.viewModelDidRequestChatProtection()
    }

    func openDataClearingSettings() {
        delegate?.viewModelDidRequestDataClearingSettings()
    }

    /// `onFinished` runs on the main actor once the burn ends, whether it succeeded or not.
    func deleteChat(chatId: String, onFinished: (@MainActor () -> Void)? = nil) {
        guard let fireExecutor else {
            onFinished?()
            return
        }
        instrumentation.chatDeleted()
        Task { @MainActor in
            let result = await fireExecutor.burnChat(chatID: chatId, isFireMode: isFireMode)
            onFinished?()
            guard case .success = result else { return }
            if isOnDuckAITab() {
                delegate?.viewModelDidDeleteSelectedChatsOverDuckAI(chatIds: [chatId])
            }
            guard !isFireMode else { return }
            // Flush the deletion to sync now so the FE doesn't re-pull the chat.
            fireExecutor.scheduleSync()
        }
    }

    /// Optimistically removes the chat and returns its index path so the row can be animated out.
    @discardableResult
    func removeChatFromList(chatId: String) -> IndexPath? {
        if let row = pinned.firstIndex(where: { $0.chatId == chatId }) {
            pinned.remove(at: row)
            return IndexPath(row: row, section: Section.pinned.rawValue)
        }
        if let row = recent.firstIndex(where: { $0.chatId == chatId }) {
            recent.remove(at: row)
            return IndexPath(row: row, section: Section.recent.rawValue)
        }
        return nil
    }

    func burnAllChats() async {
        guard let fireExecutor else { return }
        // Reached only after the user confirms the delete-all action.
        instrumentation.fireAllConfirmed()
        let result = await fireExecutor.burnAllChats(isFireMode: isFireMode)
        guard case .success = result else { return }
        if isOnDuckAITab() {
            delegate?.viewModelDidDeleteAllChatsOverDuckAI()
        }
        guard !isFireMode else { return }
        // Flush the clear to sync now so the FE doesn't re-pull the chats.
        fireExecutor.scheduleSync()
    }

    /// One batch burn. Persistent deletes flush sync once; Fire-mode deletes stay local.
    func burnSelectedChats(chatIds: [String]) async {
        guard let fireExecutor, !chatIds.isEmpty else { return }
        let selectedChatIds = Set(chatIds)
        let selectedAllChats = storedChatIds == selectedChatIds
        // Reached only after the user confirms the multi-select delete action.
        instrumentation.selectionDeleteConfirmed()
        let result = await fireExecutor.burnChats(chatIDs: chatIds, isFireMode: isFireMode)
        guard case .success = result else { return }
        if isOnDuckAITab() {
            if selectedAllChats, storedChatIds?.isSubset(of: selectedChatIds) == true {
                delegate?.viewModelDidDeleteAllChatsOverDuckAI()
            } else {
                delegate?.viewModelDidDeleteSelectedChatsOverDuckAI(chatIds: selectedChatIds)
            }
        }
        guard !isFireMode else { return }
        fireExecutor.scheduleSync()
    }

    func downloadChat(chatId: String) {
        guard downloader != nil else { return }
        instrumentation.downloadStarted()
        exportChats([chatId]) { [weak self] urls in
            guard let filename = urls.first?.lastPathComponent else { return }
            self?.delegate?.viewModelDidExportChat(filename: filename)
        }
    }

    func downloadSelectedChats(chatIds: [String]) {
        guard downloader != nil, !chatIds.isEmpty else { return }
        instrumentation.selectionDownloadStarted()
        exportChats(chatIds) { [weak self] urls in
            self?.delegate?.viewModelDidExportChats(count: urls.count)
        }
    }

    private func exportChats(_ chatIds: [String], onExported: @escaping ([URL]) -> Void) {
        guard let downloader, !chatIds.isEmpty else { return }
        let instrumentation = instrumentation
        // The catalog lives on the main actor, so it's read here before the export moves off it.
        let modelDisplays = modelDisplays()
        mutationQueue.async {
            var urls: [URL] = []
            for chatId in chatIds {
                do {
                    urls.append(try downloader.downloadChat(chatId: chatId, modelDisplays: modelDisplays))
                } catch {
                    Logger.aiChat.debug("Chat export failed: \(error.localizedDescription)")
                    instrumentation.downloadFailed(error: error)
                }
            }
            DispatchQueue.main.async { [weak self] in
                // Chats were attempted (input was non-empty); an empty result means every one failed.
                if urls.isEmpty {
                    self?.delegate?.viewModelDidFailExport()
                } else {
                    instrumentation.downloadSucceeded()
                    onExported(urls)
                }
            }
        }
    }

    func isPinned(chatId: String) -> Bool {
        pinned.contains(where: { $0.chatId == chatId })
    }

    /// Optimistically moves the chat between sections and dispatches the storage write.
    /// Returns the source + destination index paths for the table animation, or `nil` when
    /// no move is possible (chat absent or pinner not wired).
    @discardableResult
    func togglePin(chatId: String) -> (source: IndexPath, destination: IndexPath)? {
        guard let pinner, let move = applyOptimisticPinToggle(chatId: chatId) else { return nil }
        let newPinned = move.destination.section == Section.pinned.rawValue
        if newPinned {
            instrumentation.pinAdded()
        } else {
            instrumentation.pinRemoved()
        }
        let instrumentation = instrumentation
        mutationQueue.async {
            do {
                try pinner.setPinned(chatId: chatId, pinned: newPinned)
            } catch {
                Logger.aiChat.debug("Pin toggle failed: \(error.localizedDescription)")
                instrumentation.pinToggleFailed(error: error)
            }
        }
        return move
    }

    private func applyOptimisticPinToggle(chatId: String) -> (source: IndexPath, destination: IndexPath)? {
        if let row = pinned.firstIndex(where: { $0.chatId == chatId }) {
            let chat = pinned.remove(at: row)
            let toggled = chat.withPinned(false)
            let insertIndex = recent.firstIndex(where: { $0.lastEdit < toggled.lastEdit }) ?? recent.count
            recent.insert(toggled, at: insertIndex)
            return (IndexPath(row: row, section: Section.pinned.rawValue),
                    IndexPath(row: insertIndex, section: Section.recent.rawValue))
        }
        if let row = recent.firstIndex(where: { $0.chatId == chatId }) {
            let chat = recent.remove(at: row)
            let toggled = chat.withPinned(true)
            let insertIndex = pinned.firstIndex(where: { $0.lastEdit < toggled.lastEdit }) ?? pinned.count
            pinned.insert(toggled, at: insertIndex)
            return (IndexPath(row: row, section: Section.recent.rawValue),
                    IndexPath(row: insertIndex, section: Section.pinned.rawValue))
        }
        return nil
    }

    func updateQuery(_ newValue: String) {
        query = newValue
    }

    // MARK: - Helpers

    private func chats(in section: Int) -> [DuckAiChat]? {
        switch Section(rawValue: section) {
        case .pinned: return pinned
        case .recent: return recent
        case .none: return nil
        }
    }

    private func chat(at indexPath: IndexPath) -> DuckAiChat? {
        guard let pool = chats(in: indexPath.section),
              pool.indices.contains(indexPath.row) else { return nil }
        return pool[indexPath.row]
    }

    private static func icon(for chat: DuckAiChat) -> UIImage {
        let image: UIImage
        // Pinned rows show the standard pin regardless of chat type; non-pinned rows use their
        // type glyph. Switch on `chat.chatType` rather than `AIChatSuggestion.kind(forModel:)` so
        // chats that produced images via a tool call (without the image-mode model id) still get
        // the image glyph — same precedence the exporter uses.
        if chat.pinned {
            image = DesignSystemImages.Glyphs.Size24.pin
        } else {
            switch chat.chatType {
            case .discussion:
                image = DesignSystemImages.Glyphs.Size24.chat
            case .voice:
                image = DesignSystemImages.Glyphs.Size24.voice
            case .imageGeneration:
                image = DesignSystemImages.Glyphs.Size24.images
            }
        }
        // The chat-family glyph assets aren't marked `template-rendering-intent` in their
        // Contents.json, so without forcing template mode they render in their own
        // light-mode-tuned colors and become unreadable in dark mode. Force template so
        // the cell's `.icons` tint (which adapts to appearance) takes effect.
        return image.withRenderingMode(.alwaysTemplate)
    }
}

@MainActor
protocol AIChatHistoryViewModelDelegate: AnyObject {
    /// Dismiss the sheet and open Duck.ai on a fresh chat.
    func viewModelDidRequestOpenNewChat()

    /// Dismiss the sheet and stay on the blank Duck.ai chat it was opened over.
    func viewModelDidRequestReturnToCurrentChat()

    /// Dismiss the sheet and open Duck.ai settings.
    func viewModelDidRequestDuckAISettings()

    /// Every chat was deleted while the sheet was open over Duck.ai. Dismiss the sheet,
    /// restart Duck.ai on a blank chat in the same tab and confirm the deletion.
    func viewModelDidDeleteAllChatsOverDuckAI()

    func viewModelDidDeleteSelectedChatsOverDuckAI(chatIds: Set<String>)

    /// Dismiss the sheet and open `chatId` in Duck.ai.
    func viewModelDidRequestOpenChat(chatId: String)

    /// Dismiss the sheet and open the Duck.ai chat protection page.
    func viewModelDidRequestChatProtection()

    /// Dismiss the sheet and open Settings → Data Clearing.
    func viewModelDidRequestDataClearingSettings()

    /// A chat export finished writing to disk. Present the "Download complete" toast for
    /// `filename` with a "Show" action that dismisses the sheet and opens the in-app
    /// Downloads list.
    func viewModelDidExportChat(filename: String)

    /// A multi-select export finished. `count` chats were each written to disk as their own
    /// file; present one aggregate "N chats downloaded" toast with a "Show" action that
    /// dismisses the sheet and opens the in-app Downloads list.
    func viewModelDidExportChats(count: Int)

    /// An export produced no files — a single download failed, or every selected chat failed.
    /// Present a "download failed" error toast. (Not called when nothing was selected.)
    func viewModelDidFailExport()

    /// The sheet is closing, whether or not it opened anything.
    func viewModelWillClose()
}

extension AIChatHistoryViewModelDelegate {
    func viewModelDidDeleteSelectedChatsOverDuckAI(chatIds: Set<String>) {}
}
