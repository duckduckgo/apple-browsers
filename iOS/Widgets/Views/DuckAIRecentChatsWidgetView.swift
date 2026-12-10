//
//  DuckAIRecentChatsWidgetView.swift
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

import Core
import DesignResourcesKit
import DesignResourcesKitIcons
import SwiftUI
import WidgetKit

/// A field like the Search widget's on top, then the chats as a plain list like the Notes widget.
struct DuckAIRecentChatsWidgetView: View {

    @Environment(\.widgetFamily) private var family

    let entry: DuckAIRecentChatsEntry

    var body: some View {
        DesignSystemWidgetContainerView {
            switch entry.state {
            case .chats(let chats):
                if family == .systemSmall, let newest = chats.first {
                    DuckAIRecentChatsSmallView(chat: newest, now: entry.date)
                } else {
                    DuckAIRecentChatsListView(chats: chats, layout: DuckAIRecentChatsLayout(family: family), now: entry.date)
                }
            case .empty:
                DuckAIRecentChatsEmptyView(isSmall: family == .systemSmall)
            case .disabled:
                DuckAIRecentChatsDisabledView()
            }
        }
        .dynamicTypeSize(...DynamicTypeSize.xLarge)
        .widgetURL(backgroundURL)
    }

    /// A tap outside the field and rows opens the small widget's chat, or starts a new one; with Duck.ai off it only opens the app.
    private var backgroundURL: URL? {
        switch entry.state {
        case .chats(let chats) where family == .systemSmall:
            return chats.first.map(DuckAIRecentChatsLinks.chat) ?? DuckAIRecentChatsLinks.newChat
        case .chats, .empty:
            return DuckAIRecentChatsLinks.newChat
        case .disabled:
            return nil
        }
    }
}

enum DuckAIRecentChatsLinks {

    static let newChat = DuckAIRecentChatsDeepLink.newChatURL(source: WidgetSourceType.recentChats.rawValue)

    static func chat(_ chat: DuckAIRecentChatsSnapshot.Chat) -> URL {
        DuckAIRecentChatsDeepLink.chatURL(chatID: chat.id, source: WidgetSourceType.recentChats.rawValue)
    }
}

struct DuckAIRecentChatsLayout {

    /// Rows top to bottom; extra large puts two such columns side by side.
    let rowsPerColumn: Int
    let columns: Int
    /// The time and start of the last reply under the title, and the chat's picture.
    let showsDetail: Bool

    init(family: WidgetFamily) {
        switch family {
        case .systemExtraLarge:
            rowsPerColumn = 4
            columns = 2
            showsDetail = true
        case .systemLarge:
            rowsPerColumn = 5
            columns = 1
            showsDetail = true
        default:
            rowsPerColumn = 2
            columns = 1
            showsDetail = false
        }
    }
}

// MARK: - Field

/// Opens a new chat, as the Search widget's field starts a search.
private struct DuckAIRecentChatsField: View {

    let placeholder: String

    var body: some View {
        Link(destination: DuckAIRecentChatsLinks.newChat) {
            HStack(spacing: 8) {
                Image(uiImage: DesignSystemImages.Color.Size24.aiChat)
                    .resizable()
                    .scaledToFit()
                    .frame(width: 24, height: 24)
                    .accessibilityHidden(true)
                    .makeAccentable()

                Text(placeholder)
                    .daxBodyRegular()
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                    .foregroundStyle(Color(designSystemColor: .textSecondary))
                    .makeAccentable()

                Spacer(minLength: 0)
            }
            .padding(.horizontal, 12)
            .frame(height: 46)
            .background(
                RoundedRectangle(cornerRadius: 16)
                    .renderAwareBackgroundFill()
                    .shadow(color: Color(designSystemColor: .shadowSecondary), radius: 12, x: 0, y: 8)
                    .makeAccentable()
            )
            .contentShape(Rectangle())
        }
    }
}

// MARK: - Chats

private struct DuckAIRecentChatsSmallView: View {

    let chat: DuckAIRecentChatsSnapshot.Chat
    let now: Date

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            DuckAIRecentChatsField(placeholder: UserText.recentChatsTitle)

            Spacer(minLength: 8)

            DuckAIRecentChatTitle(chat: chat, lineLimit: 2)

            Spacer(minLength: 4)

            Text(DuckAIRecentChatAge(lastEdit: chat.lastEdit, now: now).text)
                .daxFootnoteRegular()
                .foregroundStyle(Color(designSystemColor: .textSecondary))
                .lineLimit(1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct DuckAIRecentChatsListView: View {

    let chats: [DuckAIRecentChatsSnapshot.Chat]
    let layout: DuckAIRecentChatsLayout
    let now: Date

    var body: some View {
        VStack(spacing: 6) {
            DuckAIRecentChatsField(placeholder: UserText.recentChatsAskPlaceholder)

            HStack(alignment: .top, spacing: 24) {
                ForEach(0..<layout.columns, id: \.self) { column in
                    DuckAIRecentChatsColumn(chats: chatsInColumn(column), rows: layout.rowsPerColumn, showsDetail: layout.showsDetail, now: now)
                }
            }
            .frame(maxHeight: .infinity, alignment: .top)
        }
    }

    private func chatsInColumn(_ column: Int) -> [DuckAIRecentChatsSnapshot.Chat] {
        Array(chats.dropFirst(column * layout.rowsPerColumn).prefix(layout.rowsPerColumn))
    }
}

/// Rows share the column's height evenly, so a column with fewer chats keeps their spacing and leaves the rest empty.
private struct DuckAIRecentChatsColumn: View {

    let chats: [DuckAIRecentChatsSnapshot.Chat]
    let rows: Int
    let showsDetail: Bool
    let now: Date

    var body: some View {
        GeometryReader { proxy in
            VStack(spacing: 0) {
                ForEach(Array(chats.enumerated()), id: \.element.id) { index, chat in
                    if index > 0 {
                        Rectangle()
                            .fill(Color(designSystemColor: .lines))
                            .frame(height: 1 / 3)
                    }
                    Link(destination: DuckAIRecentChatsLinks.chat(chat)) {
                        DuckAIRecentChatRow(chat: chat, showsDetail: showsDetail, now: now)
                            .frame(height: proxy.size.height / CGFloat(rows))
                    }
                }
            }
        }
        .frame(maxWidth: .infinity)
    }
}

private struct DuckAIRecentChatRow: View {

    let chat: DuckAIRecentChatsSnapshot.Chat
    let showsDetail: Bool
    let now: Date

    var body: some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                DuckAIRecentChatTitle(chat: chat, lineLimit: 1)

                if showsDetail {
                    HStack(spacing: 6) {
                        Text(DuckAIRecentChatAge(lastEdit: chat.lastEdit, now: now).text)
                            .fixedSize()
                        if let preview = chat.preview {
                            Text(preview)
                                .lineLimit(1)
                                .privacySensitive()
                        }
                    }
                    .daxSubheadRegular()
                    .foregroundStyle(Color(designSystemColor: .textSecondary))
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            if showsDetail, let thumbnail {
                Image(uiImage: thumbnail)
                    .resizable()
                    .scaledToFill()
                    .frame(width: 40, height: 40)
                    .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                    .accessibilityHidden(true)
                    .privacySensitive()
            }
        }
        .contentShape(Rectangle())
    }

    private var thumbnail: UIImage? {
        guard let fileName = chat.thumbnailFileName,
              let url = DuckAIWidgetsLocation.appGroup()?.thumbnailURL(fileName: fileName) else { return nil }
        return UIImage(contentsOfFile: url.path)
    }
}

/// The title, then the pin of a pinned chat.
private struct DuckAIRecentChatTitle: View {

    let chat: DuckAIRecentChatsSnapshot.Chat
    let lineLimit: Int

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 4) {
            Text(chat.title(orFallback: UserText.recentChatsUntitledChat))
                .daxHeadline()
                .foregroundStyle(Color(designSystemColor: .textPrimary))
                .lineLimit(lineLimit)
                .truncationMode(.tail)
                .privacySensitive()

            if chat.isPinned {
                Image(uiImage: DesignSystemImages.Glyphs.Size16.pin)
                    .renderingMode(.template)
                    .foregroundStyle(Color(designSystemColor: .iconsSecondary))
                    .accessibilityLabel(UserText.recentChatsPinned)
                    .makeAccentable()
            }
        }
    }
}

private extension DuckAIRecentChatAge {

    var text: String {
        switch self {
        case .now:
            return UserText.recentChatsEditedNow
        case .minutes(let minutes):
            return Self.abbreviated(DateComponents(minute: minutes))
        case .hours(let hours):
            return Self.abbreviated(DateComponents(hour: hours))
        case .days(let days):
            return Self.abbreviated(DateComponents(day: days))
        case .weeks(let weeks):
            return Self.abbreviated(DateComponents(weekOfMonth: weeks))
        case .older(let date):
            return date.formatted(.dateTime.month(.abbreviated).day())
        }
    }

    private static func abbreviated(_ components: DateComponents) -> String {
        let formatter = DateComponentsFormatter()
        formatter.unitsStyle = .abbreviated
        formatter.maximumUnitCount = 1
        return formatter.string(from: components) ?? ""
    }
}

// MARK: - Empty and disabled

private struct DuckAIRecentChatsEmptyView: View {

    let isSmall: Bool

    var body: some View {
        VStack(spacing: 0) {
            DuckAIRecentChatsField(placeholder: isSmall ? UserText.recentChatsTitle : UserText.recentChatsAskPlaceholder)

            Text(UserText.recentChatsEmptyMessage)
                .daxBodyRegular()
                .foregroundStyle(Color(designSystemColor: .textSecondary))
                .multilineTextAlignment(.center)
                .lineLimit(3)
                .minimumScaleFactor(0.8)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .padding(.top, 4)
        }
    }
}

private struct DuckAIRecentChatsDisabledView: View {

    var body: some View {
        VStack(spacing: 6) {
            Image(uiImage: DesignSystemImages.Color.Size24.aiChat)
                .resizable()
                .scaledToFit()
                .frame(width: 28, height: 28)
                .accessibilityHidden(true)
                .makeAccentable()

            VStack(spacing: 2) {
                Text(UserText.recentChatsDisabledTitle)
                    .daxSubheadSemibold()
                    .foregroundStyle(Color(designSystemColor: .textPrimary))
                Text(UserText.recentChatsDisabledMessage)
                    .daxFootnoteRegular()
                    .foregroundStyle(Color(designSystemColor: .textSecondary))
            }
            .multilineTextAlignment(.center)
            .lineLimit(3)
            .minimumScaleFactor(0.9)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

#if DEBUG
private extension DuckAIRecentChatsEntry {

    static var previews: [DuckAIRecentChatsEntry] {
        let now = Date()
        let longTitle = DuckAIRecentChatsSnapshot.Chat(id: "long", title: "Compare the best hiking routes around Lake Bled for a family with small kids",
                                                       lastEdit: now.addingTimeInterval(-60 * 40), isPinned: false,
                                                       preview: "Lake Bled has three family-friendly routes, each under two hours.")
        let untitled = DuckAIRecentChatsSnapshot.Chat(id: "untitled", title: " ", lastEdit: now.addingTimeInterval(-20), isPinned: false)
        guard case .chats(let samples) = DuckAIRecentChatsEntry.sample(at: now).state else { return [] }
        return [
            DuckAIRecentChatsEntry(date: now, state: .chats([samples[0], longTitle] + samples.dropFirst())),
            DuckAIRecentChatsEntry(date: now, state: .chats([untitled, samples[1]])),
            DuckAIRecentChatsEntry(date: now, state: .empty),
            DuckAIRecentChatsEntry(date: now, state: .disabled)
        ]
    }
}

@available(iOS 17.0, *)
#Preview("Small", as: .systemSmall) {
    DuckAIRecentChatsHomeScreenWidget()
} timeline: {
    DuckAIRecentChatsEntry.previews[0]
    DuckAIRecentChatsEntry.previews[1]
    DuckAIRecentChatsEntry.previews[2]
    DuckAIRecentChatsEntry.previews[3]
}

@available(iOS 17.0, *)
#Preview("Medium", as: .systemMedium) {
    DuckAIRecentChatsHomeScreenWidget()
} timeline: {
    DuckAIRecentChatsEntry.previews[0]
    DuckAIRecentChatsEntry.previews[1]
    DuckAIRecentChatsEntry.previews[2]
    DuckAIRecentChatsEntry.previews[3]
}

@available(iOS 17.0, *)
#Preview("Large", as: .systemLarge) {
    DuckAIRecentChatsHomeScreenWidget()
} timeline: {
    DuckAIRecentChatsEntry.previews[0]
    DuckAIRecentChatsEntry.previews[1]
    DuckAIRecentChatsEntry.previews[2]
    DuckAIRecentChatsEntry.previews[3]
}
#endif
