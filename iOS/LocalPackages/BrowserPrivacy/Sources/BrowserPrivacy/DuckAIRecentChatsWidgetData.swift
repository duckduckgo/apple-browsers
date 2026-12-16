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

import AppEnvironment
import Foundation

/// What the app and the Recent Chats widget share. The app writes it; the widget only reads it.
public enum DuckAIRecentChatsWidget {

    public static let kind = "DuckAIRecentChatsWidget"

    /// Rows in the largest widget family. The snapshot never holds more.
    public static let maxChats = 5
}

/// The chats the widget shows, most recently edited first.
public struct DuckAIRecentChatsSnapshot: Codable, Equatable {

    public struct Chat: Codable, Equatable, Identifiable {
        public let id: String
        public let title: String
        public let lastEdit: Date
        public let isPinned: Bool
        /// The start of the chat's last message, as plain text on one line.
        public let preview: String?
        /// A picture the chat made, in `DuckAIWidgetsLocation.thumbnailsDirectoryURL`.
        public let thumbnailFileName: String?

        public init(id: String, title: String, lastEdit: Date, isPinned: Bool, preview: String? = nil, thumbnailFileName: String? = nil) {
            self.id = id
            self.title = title
            self.lastEdit = lastEdit
            self.isPinned = isPinned
            self.preview = preview
            self.thumbnailFileName = thumbnailFileName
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

    public var thumbnailsDirectoryURL: URL {
        directoryURL.appendingPathComponent("recent-chats-thumbnails", isDirectory: true)
    }

    public func thumbnailURL(fileName: String) -> URL {
        thumbnailsDirectoryURL.appendingPathComponent(fileName)
    }

    /// `nil` when the app hasn't written one, or it can't be read.
    public func readRecentChats() -> DuckAIRecentChatsSnapshot? {
        guard let data = try? Data(contentsOf: recentChatsFileURL) else { return nil }
        return try? JSONDecoder().decode(DuckAIRecentChatsSnapshot.self, from: data)
    }
}

/// How long ago a chat was edited, as the short "12m", "2d" or "3w" a widget row has room for.
public enum DuckAIRecentChatAge: Equatable {
    case now
    case minutes(Int)
    case hours(Int)
    case days(Int)
    case weeks(Int)
    case older(Date)

    public init(lastEdit: Date, now: Date) {
        let elapsed = now.timeIntervalSince(lastEdit)
        let day: TimeInterval = 86400
        switch elapsed {
        case ..<60: self = .now
        case ..<3600: self = .minutes(Int(elapsed / 60))
        case ..<day: self = .hours(Int(elapsed / 3600))
        case ..<(7 * day): self = .days(Int(elapsed / day))
        case ..<(35 * day): self = .weeks(Int(elapsed / (7 * day)))
        default: self = .older(lastEdit)
        }
    }
}
