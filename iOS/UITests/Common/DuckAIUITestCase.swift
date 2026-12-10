//
//  DuckAIUITestCase.swift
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

import XCTest

class DuckAIUITestCase: UITestCase {

    override var additionalLaunchProfile: [String: Any] {
        [
            "settings.keyboard.onNewTab": false,
            "duckAI.enabled": true,
            "duckAI.addressBar": true,
            "duckAI.searchInput": false,
            "duckAI.browsingMenu": true,
            "duckAI.tabSwitcher": true,
            "featureFlags.aiChatTabHandoffImprovements": true,
            "featureFlags.aiChatAddressBarRecentChats": true,
            "featureFlags.aiChatNativeChatHistory": true,
            "featureFlags.aiChatChromeShortcutIPad": false,
            "featureFlags.aiChatChromeMenuButtonIPad": false,
        ]
    }
}
