//
//  PreferencesAIChatChatsSection.swift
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

import PreferencesUI_macOS
import SwiftUI
import SwiftUIExtensions

struct AIChatChatsSection: View {
    @ObservedObject var settings: DuckAiSettingsModel
    /// Duck.ai has no URL parameters for Import yet, so it opens Duck.ai's settings.
    let openDuckAiSettings: () -> Void
    let openDuckAiSharedLinks: () -> Void
    let openSharedChatsLearnMore: () -> Void

    var body: some View {
        if settings.isAvailable {
            PreferencePaneSection(UserText.aiChatChatsSectionTitle, spacing: 6) {
                if settings.voiceModeConsent != nil {
                    VStack(alignment: .leading, spacing: 6) {
                        ToggleMenuItem(UserText.aiChatVoiceMode,
                                       isOn: Binding(get: { settings.voiceModeConsent == true },
                                                     set: { settings.setVoiceModeOn($0) }))
                        .accessibilityIdentifier("Preferences.AIChat.voiceModeToggle")
                        if settings.voiceModeConsent == true {
                            HStack {
                                Text(UserText.aiChatVoice)
                                AIChatVoicePopUpButton(selection: settings.voice, onSelect: settings.setVoice)
                                    .fixedSize()
                                    .accessibilityIdentifier("Preferences.AIChat.voicePopUp")
                            }
                            .padding(.leading, 20)
                        }
                    }
                }

                if settings.dictationConsent != nil {
                    ToggleMenuItem(UserText.aiChatDictation,
                                   isOn: Binding(get: { settings.dictationConsent == true },
                                                 set: { settings.setDictationOn($0) }))
                    .accessibilityIdentifier("Preferences.AIChat.dictationToggle")
                }

                VStack(alignment: .leading, spacing: 0) {
                    ToggleMenuItem(UserText.aiChatFollowUpSuggestions,
                                   isOn: Binding(get: { settings.isFollowUpSuggestionsOn },
                                                 set: settings.setFollowUpSuggestionsOn))
                    .accessibilityIdentifier("Preferences.AIChat.followUpSuggestionsToggle")
                    TextMenuItemCaption(UserText.aiChatFollowUpSuggestionsCaption)
                        .padding(.leading, 20)
                }

                ToggleMenuItem(UserText.aiChatChatHistory,
                               isOn: Binding(get: { settings.isChatHistoryOn },
                                             set: { isOn in Task { await settings.setChatHistoryOn(isOn) } }))
                .accessibilityIdentifier("Preferences.AIChat.chatHistoryToggle")

                if settings.showsImportChats {
                    ChatsActionRow(title: UserText.aiChatImportChats,
                                   caption: UserText.aiChatImportChatsCaption,
                                   buttonTitle: UserText.aiChatImportChatsButton,
                                   action: openDuckAiSettings)
                    .accessibilityIdentifier("Preferences.AIChat.importChatsRow")
                }

                ChatsActionRow(title: UserText.aiChatSharedChatLinks,
                               learnMore: (UserText.aiChatSharedChatLinksLearnMore, openSharedChatsLearnMore),
                               buttonTitle: UserText.aiChatSharedChatLinksButton,
                               action: openDuckAiSharedLinks)
                .accessibilityIdentifier("Preferences.AIChat.sharedChatLinksRow")
            }
        }
    }
}

private struct ChatsActionRow: View {
    let title: String
    var caption: String?
    var learnMore: (title: String, action: () -> Void)?
    let buttonTitle: String
    let action: () -> Void

    var body: some View {
        HStack(alignment: .top) {
            VStack(alignment: .leading, spacing: 2) {
                TextMenuItemHeader(title)
                if let caption {
                    TextMenuItemCaption(caption)
                }
                if let learnMore {
                    TextButton(learnMore.title, action: learnMore.action)
                }
            }
            Spacer()
            Button(buttonTitle, action: action)
        }
        .padding(.top, 6)
    }
}
