//
//  AIChatService.swift
//  DuckDuckGo
//
//  Copyright © 2025 DuckDuckGo. All rights reserved.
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

import UIKit
import AIChat
import BrowserPrivacy

final class AIChatService: NSObject {

    private let aiChatSettings: AIChatSettingsProvider
    private let aiChatBonusService: AIChatBonusService
    private let termsOfServiceChatsObserver: DuckAiTermsOfServiceChatsObserver?
    private let sharedContentStores: AIChatSharedContentStoresProviding
    private let recentChatsWidgetWriter: DuckAIRecentChatsWidgetWriter?

    init(aiChatSettings: AIChatSettingsProvider,
         aiChatBonusService: AIChatBonusService,
         termsOfServiceChatsObserver: DuckAiTermsOfServiceChatsObserver? = nil,
         sharedContentStores: AIChatSharedContentStoresProviding = AIChatSharedContentStores(),
         recentChatsWidgetWriter: DuckAIRecentChatsWidgetWriter? = nil) {
        self.aiChatSettings = aiChatSettings
        self.aiChatBonusService = aiChatBonusService
        self.termsOfServiceChatsObserver = termsOfServiceChatsObserver
        self.sharedContentStores = sharedContentStores
        self.recentChatsWidgetWriter = recentChatsWidgetWriter
        super.init()
        termsOfServiceChatsObserver?.start()
        recentChatsWidgetWriter?.start()
        removeExpiredSharedContent()
    }

    private func removeExpiredSharedContent() {
        DispatchQueue.global(qos: .utility).async { [sharedContentStores] in
            sharedContentStores.stores.forEach { $0.removeExpired() }
        }
    }

    // MARK: - Resume

    @MainActor
    func resume() {
        try? aiChatBonusService.endBoostIfExpired()
        termsOfServiceChatsObserver?.refreshWebAcceptance()
    }

    // MARK: - Suspend

    func suspend() {
        recentChatsWidgetWriter?.refresh()
    }

    func shortcutItem() -> UIApplicationShortcutItem? {
        aiChatSettings.isAIChatEnabled ?
            UIApplicationShortcutItem(type: ShortcutKey.aiChat,
                                      localizedTitle: UserText.duckAiFeatureName,
                                      localizedSubtitle: nil,
                                      icon: UIApplicationShortcutIcon(templateImageName: "ApplicationShortcutItemAIChat"),
                                      userInfo: nil) : nil
    }

}
