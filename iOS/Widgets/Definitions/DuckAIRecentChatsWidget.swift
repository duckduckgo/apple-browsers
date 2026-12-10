//
//  DuckAIRecentChatsWidget.swift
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
import SwiftUI
import WidgetKit

struct DuckAIRecentChatsEntry: TimelineEntry {
    let date: Date
    let state: DuckAIRecentChatsWidgetState

    static func sample(at date: Date = Date()) -> DuckAIRecentChatsEntry {
        let titles = [UserText.recentChatsSample1, UserText.recentChatsSample2, UserText.recentChatsSample3,
                      UserText.recentChatsSample4, UserText.recentChatsSample5, UserText.recentChatsSample6]
        let ages: [TimeInterval] = [60 * 60 * 26, 60 * 12, 60 * 60 * 3, 60 * 60 * 27, 60 * 60 * 24 * 3, 60 * 60 * 24 * 9]
        let chats = zip(titles, ages).enumerated().map { index, sample in
            DuckAIRecentChatsSnapshot.Chat(id: "sample-\(index)", title: sample.0, lastEdit: date.addingTimeInterval(-sample.1), isPinned: index == 0)
        }
        return DuckAIRecentChatsEntry(date: date, state: .chats(chats))
    }
}

private extension DuckAIRecentChatsWidgetState {
    var chats: [DuckAIRecentChatsSnapshot.Chat] {
        guard case .chats(let chats) = self else { return [] }
        return chats
    }
}

struct DuckAIRecentChatsProvider: TimelineProvider {

    func placeholder(in context: Context) -> DuckAIRecentChatsEntry {
        .sample()
    }

    func getSnapshot(in context: Context, completion: @escaping (DuckAIRecentChatsEntry) -> Void) {
        let entry = DuckAIRecentChatsEntry(date: Date(), state: currentState())
        // The gallery shows what the widget does even before the user has chats.
        if context.isPreview, entry.state.chats.isEmpty {
            completion(.sample())
        } else {
            completion(entry)
        }
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<DuckAIRecentChatsEntry>) -> Void) {
        let now = Date()
        let state = currentState()
        guard !state.chats.isEmpty else {
            // The app reloads the timeline when chats or the Duck.ai setting change; this is a backstop.
            completion(Timeline(entries: [DuckAIRecentChatsEntry(date: now, state: state)], policy: .after(now.addingTimeInterval(4 * 60 * 60))))
            return
        }
        // Later entries only advance the "2h"-style times beside each chat.
        let entries = (0...16).map { DuckAIRecentChatsEntry(date: now.addingTimeInterval(TimeInterval($0) * 15 * 60), state: state) }
        completion(Timeline(entries: entries, policy: .atEnd))
    }

    private func currentState() -> DuckAIRecentChatsWidgetState {
        DuckAIRecentChatsWidgetState(snapshot: DuckAIWidgetsLocation.appGroup()?.readRecentChats(), isAIChatEnabled: AIChatSetting.isEnabled)
    }
}

@available(iOSApplicationExtension 17.0, *)
struct DuckAIRecentChatsHomeScreenWidget: Widget {

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: DuckAIRecentChatsWidget.kind, provider: DuckAIRecentChatsProvider()) { entry in
            DuckAIRecentChatsWidgetView(entry: entry)
        }
        .configurationDisplayName(UserText.recentChatsGalleryDisplayName)
        .description(UserText.recentChatsGalleryDescription)
        .supportedFamilies([.systemSmall, .systemMedium, .systemLarge, .systemExtraLarge])
        .contentMarginsDisabled()
    }
}
