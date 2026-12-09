//
//  DuckAIRecentChatsWidgetData.swift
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

/// What the app and the Recent Chats widget share. The app writes it; the widget only reads it.
public enum DuckAIRecentChatsWidget {

    public static let kind = "DuckAIRecentChatsWidget"

    /// Rows in the largest widget family. The snapshot never holds more.
    public static let maxChats = 6
}

/// The chats the widget shows, in display order: pinned first, then most recently edited.
public struct DuckAIRecentChatsSnapshot: Codable, Equatable {

    public struct Chat: Codable, Equatable, Identifiable {
        public let id: String
        public let title: String
        public let lastEdit: Date
        public let isPinned: Bool

        public init(id: String, title: String, lastEdit: Date, isPinned: Bool) {
            self.id = id
            self.title = title
            self.lastEdit = lastEdit
            self.isPinned = isPinned
        }

        public func title(orFallback fallback: String) -> String {
            title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? fallback : title
        }
    }

    public let chats: [Chat]

    public init(chats: [Chat]) {
        self.chats = Array(chats.prefix(DuckAIRecentChatsWidget.maxChats))
    }
}

public enum DuckAIRecentChatsWidgetState: Equatable {
    /// The user turned Duck.ai off.
    case disabled
    case empty
    case chats([DuckAIRecentChatsSnapshot.Chat])

    public init(snapshot: DuckAIRecentChatsSnapshot?, isAIChatEnabled: Bool) {
        guard isAIChatEnabled else {
            self = .disabled
            return
        }
        guard let chats = snapshot?.chats, !chats.isEmpty else {
            self = .empty
            return
        }
        self = .chats(chats)
    }
}

/// Where the Duck.ai widgets' files live in the App Group container shared with the widget extension.
public struct DuckAIWidgetsLocation {

    public static let directoryName = "DuckAIWidgets"

    public let directoryURL: URL

    public init(directoryURL: URL) {
        self.directoryURL = directoryURL
    }

    public static func appGroup(fileManager: FileManager = .default) -> DuckAIWidgetsLocation? {
        fileManager.containerURL(forSecurityApplicationGroupIdentifier: Global.appConfigurationGroupName)
            .map { DuckAIWidgetsLocation(directoryURL: $0.appendingPathComponent(directoryName, isDirectory: true)) }
    }

    public var recentChatsFileURL: URL {
        directoryURL.appendingPathComponent("recent-chats.json")
    }

    /// `nil` when the app hasn't written one, or it can't be read.
    public func readRecentChats() -> DuckAIRecentChatsSnapshot? {
        guard let data = try? Data(contentsOf: recentChatsFileURL) else { return nil }
        return try? JSONDecoder().decode(DuckAIRecentChatsSnapshot.self, from: data)
    }
}

/// How long ago a chat was edited, bucketed for a narrow widget row.
public enum DuckAIRecentChatAge: Equatable {
    case now
    case minutes(Int)
    case hours(Int)
    case yesterday
    case thisWeek(Date)
    case older(Date)

    public init(lastEdit: Date, now: Date, calendar: Calendar = .current) {
        let elapsed = now.timeIntervalSince(lastEdit)
        switch elapsed {
        case ..<60:
            self = .now
        case ..<3600:
            self = .minutes(Int(elapsed / 60))
        case ..<86400:
            self = .hours(Int(elapsed / 3600))
        default:
            let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: lastEdit), to: calendar.startOfDay(for: now)).day ?? 0
            switch days {
            case ...1: self = .yesterday
            case ...6: self = .thisWeek(lastEdit)
            default: self = .older(lastEdit)
            }
        }
    }
}
