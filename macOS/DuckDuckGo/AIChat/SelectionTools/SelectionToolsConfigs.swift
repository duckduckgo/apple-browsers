//
//  SelectionToolsConfigs.swift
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
import BrowserServicesKit
import Combine
import Foundation
import PrivacyConfig

/// How the selection tools run on a page.
struct SelectionToolsConfig: Equatable {
    let availability: SelectionToolsAvailability
    /// Ask has its own setting, as the separate context menu item had.
    let askAvailable: Bool
    /// The toolbar first shows as the Duck.ai chip, which expands on hover.
    let startCollapsed: Bool
    /// How many buttons the toolbar shows, Ask included, before the rest go in its overflow menu.
    let maxVisibleActions: Int

    static let unavailable = SelectionToolsConfig(availability: .unavailable,
                                                  askAvailable: false,
                                                  startCollapsed: false,
                                                  maxVisibleActions: SelectionToolsConfigs.defaultMaxVisibleActions)
}

/// What the selection tools run with: the flag, Duck.ai, the user's two settings and the remote settings.
final class SelectionToolsConfigs {

    static let defaultMaxVisibleActions = 5
    private static let maxVisibleActionsRange = 1...10

    /// The availability now, then each change on the main queue. A change rebuilds the user scripts, so pages loaded
    /// later get it in their injected config. Open pages hear of it through a push, which can hide or show the
    /// toolbar or turn the feature off, but not on: a page that loaded with the feature off needs a reload.
    let availabilityPublisher: AnyPublisher<SelectionToolsAvailability, Never>

    private let featureFlagger: FeatureFlagger
    private let aiChatMenuConfiguration: AIChatMenuVisibilityConfigurable
    private let preferences: AIChatPreferencesStorage
    private let privacyConfigurationManager: PrivacyConfigurationManaging
    private let skillActions: SelectionSkillActions
    private var cancellable: AnyCancellable?

    init(featureFlagger: FeatureFlagger,
         aiChatMenuConfiguration: AIChatMenuVisibilityConfigurable,
         preferences: AIChatPreferencesStorage,
         privacyConfigurationManager: PrivacyConfigurationManaging,
         skillActions: SelectionSkillActions) {
        self.featureFlagger = featureFlagger
        self.aiChatMenuConfiguration = aiChatMenuConfiguration
        self.preferences = preferences
        self.privacyConfigurationManager = privacyConfigurationManager
        self.skillActions = skillActions

        let availabilitySubject = CurrentValueSubject<SelectionToolsAvailability, Never>(.unavailable)
        availabilityPublisher = availabilitySubject.removeDuplicates().eraseToAnyPublisher()
        availabilitySubject.send(availability)
        // Flag updates include remote config updates, which can also turn Duck.ai off. They arrive off the main
        // queue while setting changes arrive on it, so each value is read on main: a late, stale read would
        // otherwise follow the user's next toggle and be the last value sent.
        cancellable = Publishers.Merge3(
            featureFlagger.updatesPublisher,
            aiChatMenuConfiguration.valuesChangedPublisher,
            preferences.showSelectionToolsPublisher.map { _ in () }
        )
        .receive(on: DispatchQueue.main)
        .sink { [weak self] in
            guard let self else { return }
            availabilitySubject.send(availability)
        }
    }

    var availability: SelectionToolsAvailability {
        guard featureFlagger.isFeatureOn(.aiChatSelectionTools), aiChatMenuConfiguration.shouldDisplayAnyAIChatFeature else {
            return .unavailable
        }
        return preferences.showSelectionTools ? .toolbar : .contextMenuOnly
    }

    func availability(for pageURL: URL?) -> SelectionToolsAvailability {
        SelectionToolsOwnSites.contains(pageURL) ? .unavailable : availability
    }

    func config(for pageURL: URL?) -> SelectionToolsConfig {
        let availability = availability(for: pageURL)
        guard availability != .unavailable else { return .unavailable }
        return SelectionToolsConfig(
            availability: availability,
            askAvailable: skillActions.isAvailable(SelectionAction.askID),
            startCollapsed: !preferences.showSelectionToolsExpanded,
            maxVisibleActions: Self.maxVisibleActions(in: privacyConfigurationManager.privacyConfig.settings(for: .selectionTools))
        )
    }

    /// The page reads its own settings from the same entry. Anything but a whole number keeps the default.
    static func maxVisibleActions(in settings: PrivacyConfigurationData.PrivacyFeature.FeatureSettings) -> Int {
        guard let number = settings["maxVisibleActions"] as? NSNumber,
              CFGetTypeID(number) != CFBooleanGetTypeID(),
              let count = settings["maxVisibleActions"] as? Int else {
            return defaultMaxVisibleActions
        }
        return min(max(count, maxVisibleActionsRange.lowerBound), maxVisibleActionsRange.upperBound)
    }
}
