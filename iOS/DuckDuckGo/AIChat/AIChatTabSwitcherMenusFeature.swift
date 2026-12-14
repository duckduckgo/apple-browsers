//
//  AIChatTabSwitcherMenusFeature.swift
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
import FeatureFlags_iOS
import PrivacyConfig

protocol AIChatTabSwitcherMenusFeatureProviding {
    var isAvailable: Bool { get }
}

struct AIChatTabSwitcherMenusFeature: AIChatTabSwitcherMenusFeatureProviding {

    private static let maximumMultiSelectionCount = 3

    private let featureFlagger: any FeatureFlagger

    init(featureFlagger: any FeatureFlagger) {
        self.featureFlagger = featureFlagger
    }

    var isAvailable: Bool {
        featureFlagger.isFeatureOn(.aiChatTabSwitcherMenus)
    }

    func eligibleMultiSelection(in selectedTabs: [Tab], contextTabs: [Tab] = [], isPhone: Bool, configuredLimit: Int) -> [Tab] {
        guard isPhone else { return [] }

        let candidateTabs: [Tab]
        if selectedTabs.isEmpty {
            guard contextTabs.count == 1 else { return [] }
            candidateTabs = contextTabs
        } else {
            guard Set(contextTabs.map(\.uid)).isSubset(of: selectedTabs.map(\.uid)) else { return [] }
            candidateTabs = selectedTabs
        }

        let eligible = eligibleTabs(in: candidateTabs)
        let limit = min(configuredLimit, Self.maximumMultiSelectionCount)
        return eligible.count <= limit ? eligible : []
    }

    func eligibleTabs(in tabs: [Tab]) -> [Tab] {
        guard isAvailable else { return [] }
        return tabs.filter { tab in
            guard !tab.isAITab, let url = tab.link?.url else { return false }
            return !AIChatTabMetadata.shouldExcludeFromTabPicker(url)
        }
    }
}
