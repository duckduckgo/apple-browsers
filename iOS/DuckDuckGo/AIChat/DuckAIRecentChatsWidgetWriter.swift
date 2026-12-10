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
import UIKit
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

/// Keeps the widget's copy of the recent chats, and small pictures of the images they made, in the App Group
/// container in step with native chat storage.
/// Removes the copy whenever the widget may not show chats, so no title outlives the user turning Duck.ai off.
final class DuckAIRecentChatsWidgetWriter {

    typealias Debounce = (AnyPublisher<[DuckAiChatRecord], Error>, DispatchQueue) -> AnyPublisher<[DuckAiChatRecord], Error>

    /// The thumbnail is about 40 points square; 3× with room for an aspect-fill crop.
    static let thumbnailMaxPixelSize = 180

    private let chatsObserver: DuckAiNativeChatsObserving?
    private let readFile: (String) -> Data?
    private let isAvailable: () -> Bool
    private let location: DuckAIWidgetsLocation
    private let notificationCenter: NotificationCenter
    private let queue: DispatchQueue
    private let debounce: Debounce
    private let reloadTimelines: () -> Void

    private var written: DuckAIRecentChatsSnapshot?
    private var chatsCancellable: AnyCancellable?
    private var settingsObserver: NSObjectProtocol?

    /// - Parameters:
    ///   - chatsObserver: the normal (non-Fire) chat storage, or `nil` when native storage is off.
    ///   - readFile: the bytes of a file in that storage, by its UUID.
    init(chatsObserver: DuckAiNativeChatsObserving?,
         readFile: @escaping (String) -> Data?,
         isAvailable: @escaping () -> Bool,
         location: DuckAIWidgetsLocation,
         notificationCenter: NotificationCenter = .default,
         queue: DispatchQueue = DispatchQueue(label: "com.duckduckgo.duckai.recent-chats-widget", qos: .utility),
         debounce: @escaping Debounce = { $0.debounce(for: .seconds(1), scheduler: $1).eraseToAnyPublisher() },
         reloadTimelines: @escaping () -> Void = { WidgetCenter.shared.reloadTimelines(ofKind: DuckAIRecentChatsWidget.kind) }) {
        self.chatsObserver = chatsObserver
        self.readFile = readFile
        self.isAvailable = isAvailable
        self.location = location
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
            self.written = self.location.readRecentChats()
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
        let records = chatsObserver.chatsPublisher().receive(on: queue).share()
        // Debounced before decoding, so a streamed reply costs one decode, off the main thread. A chat the widget
        // shows that was deleted or burned leaves at once, before the app can be suspended.
        let removals = records.filter { [weak self] in self?.removesShownChat($0) ?? false }
        chatsCancellable = removals.merge(with: debounce(records.eraseToAnyPublisher(), queue))
            .sink(receiveCompletion: { [weak self] completion in
                guard case .failure(let error) = completion else { return }
                Logger.aiChat.error("[RecentChatsWidget] Couldn't observe chats: \(error.localizedDescription, privacy: .public)")
                // Lets the next refresh subscribe again instead of keeping stale titles until relaunch.
                self?.queue.async { self?.chatsCancellable = nil }
            }, receiveValue: { [weak self] records in
                self?.write(records)
            })
    }

    private func removesShownChat(_ records: [DuckAiChatRecord]) -> Bool {
        guard let written else { return false }
        let ids = Set(records.map(\.chatId))
        return written.chats.contains { !ids.contains($0.id) }
    }

    private func write(_ records: [DuckAiChatRecord]) {
        guard isAvailable() else {
            removeSnapshot()
            return
        }
        let decoded = records.compactMap { try? DuckAiChat.decode(from: $0.data) }
        let snapshot = DuckAIRecentChatsSnapshot(mapping: decoded.map { ($0.chat, $0.lastMessageContent) })
            .keepingThumbnails(where: makeThumbnailIfNeeded)
        guard snapshot != written else { return }
        do {
            try FileManager.default.createDirectory(at: location.directoryURL, withIntermediateDirectories: true)
            try JSONEncoder().encode(snapshot).write(to: location.recentChatsFileURL, options: .atomic)
            written = snapshot
            removeThumbnails(except: Set(snapshot.chats.compactMap(\.thumbnailFileName)))
            reloadTimelines()
        } catch {
            Logger.aiChat.error("[RecentChatsWidget] Couldn't write chats: \(error.localizedDescription, privacy: .public)")
        }
    }

    /// Makes the thumbnail once; a chat's picture doesn't change under the same file.
    private func makeThumbnailIfNeeded(fileName: String) -> Bool {
        let url = location.thumbnailURL(fileName: fileName)
        if FileManager.default.fileExists(atPath: url.path) { return true }
        let fileRef = (fileName as NSString).deletingPathExtension
        guard let data = readFile(fileRef),
              let image = DuckAIStoredImage.thumbnail(from: data, maxPixelSize: Self.thumbnailMaxPixelSize),
              let jpeg = image.jpegData(compressionQuality: 0.8) else { return false }
        do {
            try FileManager.default.createDirectory(at: location.thumbnailsDirectoryURL, withIntermediateDirectories: true)
            try jpeg.write(to: url, options: .atomic)
            return true
        } catch {
            Logger.aiChat.error("[RecentChatsWidget] Couldn't write a thumbnail: \(error.localizedDescription, privacy: .public)")
            return false
        }
    }

    private func removeThumbnails(except kept: Set<String>) {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: location.thumbnailsDirectoryURL.path)) ?? []
        for name in names where !kept.contains(name) {
            try? FileManager.default.removeItem(at: location.thumbnailURL(fileName: name))
        }
    }

    private func removeSnapshot() {
        try? FileManager.default.removeItem(at: location.thumbnailsDirectoryURL)
        guard FileManager.default.fileExists(atPath: location.recentChatsFileURL.path) else { return }
        do {
            try FileManager.default.removeItem(at: location.recentChatsFileURL)
            written = nil
            reloadTimelines()
        } catch {
            Logger.aiChat.error("[RecentChatsWidget] Couldn't remove chats: \(error.localizedDescription, privacy: .public)")
        }
    }
}

extension DuckAIRecentChatsSnapshot {

    /// The most recently edited first; a pinned chat keeps its place in time and only shows its pin. Drops chats whose
    /// edit date can't be read, since the widget sorts and dates by it.
    init(mapping chats: [(chat: DuckAiChat, lastMessageContent: String?)]) {
        let dated = chats.compactMap { entry in
            Self.date(fromISO8601: entry.chat.lastEdit).map { (entry.chat, entry.lastMessageContent, $0) }
        }
        let sorted = dated.sorted { $0.2 > $1.2 }
        self.init(chats: sorted.prefix(DuckAIRecentChatsWidget.maxChats).map { chat, lastMessageContent, lastEdit in
            Chat(id: chat.chatId,
                 title: chat.title,
                 lastEdit: lastEdit,
                 isPinned: chat.pinned,
                 preview: Self.preview(from: lastMessageContent),
                 thumbnailFileName: Self.thumbnailFileName(for: chat))
        })
    }

    /// Drops the thumbnail of any chat whose picture couldn't be made.
    func keepingThumbnails(where isAvailable: (String) -> Bool) -> DuckAIRecentChatsSnapshot {
        DuckAIRecentChatsSnapshot(chats: chats.map { chat in
            guard let fileName = chat.thumbnailFileName, !isAvailable(fileName) else { return chat }
            return Chat(id: chat.id, title: chat.title, lastEdit: chat.lastEdit, isPinned: chat.isPinned, preview: chat.preview)
        })
    }

    /// The first words of a reply as one plain line: Markdown markers and line breaks would read as noise in a row.
    static func preview(from content: String?) -> String? {
        guard let content else { return nil }
        let head = String(content.prefix(600))
        let lines = head.components(separatedBy: .newlines)
            .filter { !$0.trimmingCharacters(in: .whitespaces).hasPrefix("```") }
            .map { $0.replacingOccurrences(of: #"^\s*(#{1,6}|>|[-*+]|\d+[.)])\s+"#, with: "", options: .regularExpression) }
        let markdown = lines.joined(separator: " ")
        let plain = (try? AttributedString(markdown: markdown, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace)))
            .map { String($0.characters) } ?? markdown
        let text = plain.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        return text.isEmpty ? nil : String(text.prefix(200))
    }

    /// Named after the chat's last file, so an unchanged picture keeps its thumbnail across writes.
    private static func thumbnailFileName(for chat: DuckAiChat) -> String? {
        guard chat.chatType == .imageGeneration, let fileRef = chat.fileRefs.last, !fileRef.isEmpty,
              fileRef.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-" || $0 == "_") }) else { return nil }
        return fileRef + ".jpg"
    }

    private static func date(fromISO8601 string: String) -> Date? {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let date = formatter.date(from: string) { return date }
        formatter.formatOptions = [.withInternetDateTime]
        return formatter.date(from: string)
    }
}
