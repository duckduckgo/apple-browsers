//
//  QuickSetupViewModel.swift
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

import Foundation

/// Where the intro's returning-user buttons ("I've been here before", "Skip", "Restore My Stuff") lead, read at the tap.
enum ReturningUserIntroRouting: Equatable {
    /// "I've been here before" and "Skip" open the skip screen; "Restore My Stuff" starts the restore, then the tutorial.
    case legacy
    /// All three open Quick Setup; "Restore My Stuff" starts the restore first.
    case quickSetup
}

enum QuickSetupItem: CaseIterable {
    case defaultBrowser
    case addToDock
    case addressBarPosition
    case addressBarMode
}

struct QuickSetupContext: Equatable {
    let isIPhone: Bool
    /// The Duck.ai tailored flow and Duck.ai CPP installs turn Search & AI on, so they don't offer the choice.
    let selectsSearchAndAI: Bool
    let isDuckAIAvailable: Bool

    var visibleItems: [QuickSetupItem] {
        QuickSetupItem.allCases.filter { item in
            switch item {
            case .defaultBrowser, .addToDock:
                return true
            case .addressBarPosition:
                return isIPhone
            case .addressBarMode:
                return !selectsSearchAndAI && isDuckAIAvailable
            }
        }
    }
}

enum QuickSetupRowStatus: Equatable {
    case off
}

struct QuickSetupRow: Equatable, Identifiable {
    let item: QuickSetupItem
    let value: String?
    var status: QuickSetupRowStatus?

    var id: QuickSetupItem { item }
}

@MainActor
final class QuickSetupViewModel: ObservableObject {

    @Published private(set) var rows: [QuickSetupRow] = []

    private let addressBarPositionProvider: () -> AddressBarPosition
    private let searchExperienceProvider: OnboardingSearchExperienceProvider

    init(
        context: QuickSetupContext,
        addressBarPositionProvider: @escaping () -> AddressBarPosition,
        searchExperienceProvider: OnboardingSearchExperienceProvider
    ) {
        self.addressBarPositionProvider = addressBarPositionProvider
        self.searchExperienceProvider = searchExperienceProvider
        rows = context.visibleItems.map { QuickSetupRow(item: $0, value: value(for: $0), status: $0 == .defaultBrowser ? .off : nil) }
    }

    private func value(for item: QuickSetupItem) -> String? {
        switch item {
        case .defaultBrowser:
            // A static "Off" until the row checks the default browser in a follow-up change.
            return UserText.settingsOff
        case .addToDock:
            return nil
        case .addressBarPosition:
            switch addressBarPositionProvider() {
            case .top: return UserText.Onboarding.AddressBarPosition.topTitle
            case .bottom: return UserText.Onboarding.AddressBarPosition.bottomTitle
            }
        case .addressBarMode:
            return searchExperienceProvider.didEnableAIChatSearchInputDuringOnboarding
                ? UserText.Onboarding.QuickSetup.addressBarModeSearchAndAI
                : UserText.Onboarding.QuickSetup.addressBarModeSearchOnly
        }
    }
}
