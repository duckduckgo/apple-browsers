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

struct DuckAIRecentChatsWidgetView: View {

    @Environment(\.widgetFamily) private var family

    let entry: DuckAIRecentChatsEntry

    var body: some View {
        DesignSystemWidgetContainerView {
            switch entry.state {
            case .chats(let chats):
                VStack(alignment: .leading, spacing: 0) {
                    DuckAIRecentChatsHeader(showsNewChatButton: true)
                    DuckAIRecentChatsList(chats: Array(chats.prefix(layout.rows)), layout: layout, now: entry.date)
                        .padding(.top, layout.listTopPadding)
                    Spacer(minLength: 0)
                }
            case .empty:
                DuckAIRecentChatsEmptyView(isSmall: family == .systemSmall)
            case .disabled:
                DuckAIRecentChatsDisabledView(isSmall: family == .systemSmall)
            }
        }
        .dynamicTypeSize(...DynamicTypeSize.xLarge)
        .widgetURL(backgroundURL)
    }

    private var layout: DuckAIRecentChatsLayout {
        DuckAIRecentChatsLayout(family: family)
    }

    /// A tap outside a row or button starts a new chat; with Duck.ai off it only opens the app.
    private var backgroundURL: URL? {
        entry.state == .disabled ? nil : DuckAIRecentChatsLinks.newChat
    }
}

enum DuckAIRecentChatsLinks {

    static let newChat = DuckAIRecentChatsDeepLink.newChatURL(source: WidgetSourceType.recentChats.rawValue)

    static func chat(_ chat: DuckAIRecentChatsSnapshot.Chat) -> URL {
        DuckAIRecentChatsDeepLink.chatURL(chatID: chat.id, source: WidgetSourceType.recentChats.rawValue)
    }
}

struct DuckAIRecentChatsLayout {

    let rows: Int
    let rowHeight: CGFloat
    let showsAge: Bool
    let listTopPadding: CGFloat

    init(family: WidgetFamily) {
        switch family {
        case .systemLarge:
            rows = 6
            rowHeight = 50
            showsAge = true
            listTopPadding = 8
        case .systemMedium:
            rows = 3
            rowHeight = 32
            showsAge = true
            listTopPadding = 6
        default:
            rows = 3
            rowHeight = 32
            showsAge = false
            listTopPadding = 6
        }
    }
}

// MARK: - Header

private struct DuckAIRecentChatsHeader: View {

    let showsNewChatButton: Bool

    var body: some View {
        HStack(spacing: 6) {
            Image(uiImage: DesignSystemImages.Color.Size24.aiChat)
                .resizable()
                .scaledToFit()
                .frame(width: 22, height: 22)
                .accessibilityHidden(true)
                .makeAccentable()

            Text(UserText.recentChatsTitle)
                .daxSubheadSemibold()
                .foregroundStyle(Color(designSystemColor: .textPrimary))
                .lineLimit(1)

            Spacer(minLength: 4)

            if showsNewChatButton {
                Link(destination: DuckAIRecentChatsLinks.newChat) {
                    Image(uiImage: DesignSystemImages.Glyphs.Size16.aiChatAdd)
                        .renderingMode(.template)
                        .foregroundStyle(Color(designSystemColor: .icons))
                        .frame(width: 28, height: 28)
                        .background(Circle().fill(Color(designSystemColor: .controlsFillPrimary)))
                        .makeAccentable()
                }
                .accessibilityLabel(UserText.recentChatsNewChat)
            }
        }
        .frame(height: 28)
    }
}

// MARK: - Chats

private struct DuckAIRecentChatsList: View {

    let chats: [DuckAIRecentChatsSnapshot.Chat]
    let layout: DuckAIRecentChatsLayout
    let now: Date

    var body: some View {
        VStack(spacing: 0) {
            ForEach(Array(chats.enumerated()), id: \.element.id) { index, chat in
                if index > 0 {
                    Rectangle()
                        .fill(Color(designSystemColor: .lines))
                        .frame(height: 1 / 3)
                }
                Link(destination: DuckAIRecentChatsLinks.chat(chat)) {
                    DuckAIRecentChatRow(chat: chat, showsAge: layout.showsAge, now: now)
                        .frame(minHeight: layout.rowHeight)
                }
            }
        }
    }
}

private struct DuckAIRecentChatRow: View {

    let chat: DuckAIRecentChatsSnapshot.Chat
    let showsAge: Bool
    let now: Date

    var body: some View {
        HStack(spacing: 6) {
            Text(chat.title(orFallback: UserText.recentChatsUntitledChat))
                .daxSubheadRegular()
                .foregroundStyle(Color(designSystemColor: .textPrimary))
                .lineLimit(1)
                .truncationMode(.tail)
                .privacySensitive()
                .frame(maxWidth: .infinity, alignment: .leading)

            if chat.isPinned {
                Image(uiImage: DesignSystemImages.Glyphs.Size12.pin)
                    .renderingMode(.template)
                    .foregroundStyle(Color(designSystemColor: .iconsSecondary))
                    .accessibilityLabel(UserText.recentChatsPinned)
                    .makeAccentable()
            }

            if showsAge {
                Text(DuckAIRecentChatAge(lastEdit: chat.lastEdit, now: now).text)
                    .daxFootnoteRegular()
                    .foregroundStyle(Color(designSystemColor: .textSecondary))
                    .lineLimit(1)
                    .fixedSize()
            }
        }
        .contentShape(Rectangle())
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
        case .yesterday:
            return UserText.recentChatsEditedYesterday
        case .thisWeek(let date):
            return date.formatted(.dateTime.weekday(.abbreviated))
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
        VStack(alignment: .leading, spacing: 0) {
            DuckAIRecentChatsHeader(showsNewChatButton: false)

            Spacer(minLength: 4)

            VStack(spacing: isSmall ? 8 : 10) {
                if !isSmall {
                    Image(uiImage: DesignSystemImages.Glyphs.Size24.chat)
                        .renderingMode(.template)
                        .foregroundStyle(Color(designSystemColor: .iconsSecondary))
                        .accessibilityHidden(true)
                        .makeAccentable()
                }

                Text(UserText.recentChatsEmptyMessage)
                    .daxFootnoteRegular()
                    .foregroundStyle(Color(designSystemColor: .textSecondary))
                    .multilineTextAlignment(.center)
                    .lineLimit(2)
                    .minimumScaleFactor(0.9)

                Link(destination: DuckAIRecentChatsLinks.newChat) {
                    HStack(spacing: 4) {
                        Image(uiImage: DesignSystemImages.Glyphs.Size16.aiChatAdd)
                            .renderingMode(.template)
                        Text(UserText.recentChatsNewChat)
                            .daxFootnoteSemibold()
                            .lineLimit(1)
                    }
                    .foregroundStyle(Color(designSystemColor: .accentContentPrimary))
                    .padding(.horizontal, 12)
                    .frame(height: 30)
                    .background(Capsule().fill(Color(designSystemColor: .accentPrimary)))
                    .makeAccentable()
                }
            }
            .frame(maxWidth: .infinity)

            Spacer(minLength: 0)
        }
    }
}

private struct DuckAIRecentChatsDisabledView: View {

    let isSmall: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            DuckAIRecentChatsHeader(showsNewChatButton: false)

            Spacer(minLength: 4)

            VStack(spacing: 2) {
                Text(UserText.recentChatsDisabledTitle)
                    .daxSubheadSemibold()
                    .foregroundStyle(Color(designSystemColor: .textPrimary))
                Text(UserText.recentChatsDisabledMessage)
                    .daxFootnoteRegular()
                    .foregroundStyle(Color(designSystemColor: .textSecondary))
            }
            .multilineTextAlignment(.center)
            .lineLimit(isSmall ? 3 : 2)
            .minimumScaleFactor(0.9)
            .frame(maxWidth: .infinity)

            Spacer(minLength: 0)
        }
    }
}

#if DEBUG
private extension DuckAIRecentChatsEntry {

    static var previews: [DuckAIRecentChatsEntry] {
        let now = Date()
        let longTitle = DuckAIRecentChatsSnapshot.Chat(id: "long", title: "Compare the best hiking routes around Lake Bled for a family with small kids",
                                                       lastEdit: now.addingTimeInterval(-60 * 40), isPinned: false)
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
