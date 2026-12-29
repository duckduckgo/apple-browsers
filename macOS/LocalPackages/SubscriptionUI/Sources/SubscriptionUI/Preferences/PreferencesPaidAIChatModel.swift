//
//  PreferencesPaidAIChatModel.swift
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

import AppKit
import PreferencesUI_macOS
import Subscription
import Combine
import CombineExtensions

public final class PreferencesPaidAIChatModel: ObservableObject {

    public enum UserEvent {
        case openAIC,
             openURL(SubscriptionURL),
             didOpenAICPreferencePane,
             openAIFeaturesSettings
    }

    @Published public var status: StatusIndicator = .off
    @Published public var isAIFeaturesEnabled: Bool = false
    @Published private(set) var showsAIFeaturesSettingsButton: Bool = false

    private let isNativeSettingsEnabled: () -> Bool
    private let userEventHandler: (PreferencesPaidAIChatModel.UserEvent) -> Void
    private var cancellables = Set<AnyCancellable>()

    public init(userEventHandler: @escaping (PreferencesPaidAIChatModel.UserEvent) -> Void,
                statusUpdates: AnyPublisher<StatusIndicator, Never>,
                aiFeaturesEnabledUpdates: AnyPublisher<Bool, Never>,
                isNativeSettingsEnabled: @escaping () -> Bool = { false }) {
        self.userEventHandler = userEventHandler
        self.isNativeSettingsEnabled = isNativeSettingsEnabled

        statusUpdates
            .assign(to: \.status, onWeaklyHeld: self)
            .store(in: &cancellables)

        aiFeaturesEnabledUpdates
            .assign(to: \.isAIFeaturesEnabled, onWeaklyHeld: self)
            .store(in: &cancellables)
    }

    @MainActor
    func didAppear() {
        showsAIFeaturesSettingsButton = isNativeSettingsEnabled()
        userEventHandler(.didOpenAICPreferencePane)
    }

    @MainActor
    func openPaidAIChat() {
        userEventHandler(.openAIC)
    }

    @MainActor
    func openFAQ() {
        userEventHandler(.openURL(.faq))
    }

    @MainActor
    func openAIFeaturesSettings() {
        userEventHandler(.openAIFeaturesSettings)
    }

}
