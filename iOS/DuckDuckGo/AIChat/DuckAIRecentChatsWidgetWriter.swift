//
//  DuckAIRecentChatsWidgetWriter.swift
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

import AIChat
import Combine
import Core
import DuckAiDataStore
import FeatureFlags_iOS
import Foundation
import os.log
import PrivacyConfig
import WidgetKit

/// Whether the app may put chat titles on the home screen.
struct DuckAIRecentChatsWidgetAvailability {

    let featureFlagger: FeatureFlagger
    let aiChatSettings: AIChatSettingsProvider

    var isAvailable: Bool {
        featureFlagger.isFeatureOn(.aiChatRecentChatsWidget)
            && featureFlagger.isFeatureOn(.aiChatNativeStorage)
            && aiChatSettings.isAIChatEnabled
    }
}

/// Keeps the widget's copy of the recent chats in the App Group container in step with native chat storage.
/// Removes the copy whenever the widget may not show chats, so no title outlives the user turning Duck.ai off.
final class DuckAIRecentChatsWidgetWriter {

    typealias Debounce = (AnyPublisher<[DuckAiChatRecord], Error>, DispatchQueue) -> AnyPublisher<[DuckAiChatRecord], Error>

    private let chatsObserver: DuckAiNativeChatsObserving?
    private let isAvailable: () -> Bool
    private let fileURL: URL
    private let notificationCenter: NotificationCenter
    private let queue: DispatchQueue
    private let debounce: Debounce
    private let reloadTimelines: () -> Void

    private var written: DuckAIRecentChatsSnapshot?
    private var chatsCancellable: AnyCancellable?
    private var settingsObserver: NSObjectProtocol?

    /// - Parameter chatsObserver: the normal (non-Fire) chat storage, or `nil` when native storage is off.
    init(chatsObserver: DuckAiNativeChatsObserving?,
         isAvailable: @escaping () -> Bool,
         fileURL: URL,
         notificationCenter: NotificationCenter = .default,
         queue: DispatchQueue = DispatchQueue(label: "com.duckduckgo.duckai.recent-chats-widget", qos: .utility),
         debounce: @escaping Debounce = { $0.debounce(for: .seconds(1), scheduler: $1).eraseToAnyPublisher() },
         reloadTimelines: @escaping () -> Void = { WidgetCenter.shared.reloadTimelines(ofKind: DuckAIRecentChatsWidget.kind) }) {
        self.chatsObserver = chatsObserver
        self.isAvailable = isAvailable
        self.fileURL = fileURL
        self.notificationCenter = notificationCenter
        self.queue = queue
        self.debounce = debounce
        self.reloadTimelines = reloadTimelines
    }

    deinit {
        settingsObserver.map(notificationCenter.removeObserver)
    }

    func start() {
        settingsObserver = notificationCenter.addObserver(forName: .aiChatSettingsChanged, object: nil, queue: nil) { [weak self] _ in
            self?.refresh()
        }
        queue.async { [weak self] in
            guard let self else { return }
            self.written = self.readSnapshot()
            self.reconcile()
        }
    }

    /// Re-checks whether the widget may show chats, for changes nothing announces, such as remote config.
    func refresh() {
        queue.async { [weak self] in
            self?.reconcile()
        }
    }

    private func reconcile() {
        guard isAvailable(), let chatsObserver else {
            chatsCancellable = nil
            removeSnapshot()
            return
        }
        guard chatsCancellable == nil else { return }
        let debounced = DebouncedChatsObserver(upstream: chatsObserver, queue: queue, debounce: debounce)
        chatsCancellable = ChatHistoryReader(observer: debounced).chatsPublisher()
            .sink(receiveCompletion: { [weak self] completion in
                guard case .failure(let error) = completion else { return }
                Logger.aiChat.error("[RecentChatsWidget] Couldn't observe chats: \(error.localizedDescription, privacy: .public)")
                // Lets the next refresh subscribe again instead of keeping stale titles until relaunch.
                self?.queue.async { self?.chatsCancellable = nil }
            }, receiveValue: { [weak self] chats in
                self?.queue.async { self?.write(DuckAIRecentChatsSnapshot(mapping: chats)) }
            })
    }

    private func write(_ snapshot: DuckAIRecentChatsSnapshot) {
        guard isAvailable() else {
            removeSnapshot()
            return
        }
        guard snapshot != written else { return }
        do {
            try FileManager.default.createDirectory(at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            try JSONEncoder().encode(snapshot).write(to: fileURL, options: .atomic)
            written = snapshot
            reloadTimelines()
        } catch {
            Logger.aiChat.error("[RecentChatsWidget] Couldn't write chats: \(error.localizedDescription, privacy: .public)")
        }
    }

    private func removeSnapshot() {
        guard FileManager.default.fileExists(atPath: fileURL.path) else { return }
        do {
            try FileManager.default.removeItem(at: fileURL)
            written = nil
            reloadTimelines()
        } catch {
            Logger.aiChat.error("[RecentChatsWidget] Couldn't remove chats: \(error.localizedDescription, privacy: .public)")
        }
    }

    private func readSnapshot() -> DuckAIRecentChatsSnapshot? {
        guard let data = try? Data(contentsOf: fileURL) else { return nil }
        return try? JSONDecoder().decode(DuckAIRecentChatsSnapshot.self, from: data)
    }
}

extension DuckAIRecentChatsSnapshot {

    /// Keeps the reader's order and drops chats whose edit date can't be read, since the widget sorts and dates by it.
    init(mapping chats: [DuckAiChat]) {
        self.init(chats: chats.lazy.compactMap { chat in
            DuckAIRecentChatsSnapshot.date(fromISO8601: chat.lastEdit).map {
                Chat(id: chat.chatId, title: chat.title, lastEdit: $0, isPinned: chat.pinned)
            }
        }.prefix(DuckAIRecentChatsWidget.maxChats).map { $0 })
    }

    private static func date(fromISO8601 string: String) -> Date? {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let date = formatter.date(from: string) { return date }
        formatter.formatOptions = [.withInternetDateTime]
        return formatter.date(from: string)
    }
}

/// Debounces before `ChatHistoryReader` decodes, so a streamed reply costs one decode, off the main thread.
private struct DebouncedChatsObserver: DuckAiNativeChatsObserving {

    let upstream: DuckAiNativeChatsObserving
    let queue: DispatchQueue
    let debounce: DuckAIRecentChatsWidgetWriter.Debounce

    func chatsPublisher() -> AnyPublisher<[DuckAiChatRecord], Error> {
        debounce(upstream.chatsPublisher(), queue)
    }
}
