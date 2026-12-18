//
//  AIChatDefaultModelNudge.swift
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
import FeatureFlags_macOS
import Foundation
import PixelKit
import PrivacyConfig

/// Points a user who keeps starting new chats on the same model other than the default to the default
/// model setting in Duck.ai Settings, on the streak rule web and Android use: the store says when it is
/// due, and this type keeps it for the prompt it appears in. Every prompt from this input starts a new
/// chat, in the current tab or a new one.
@MainActor
final class AIChatDefaultModelNudge {

    /// What a selection is weighed against.
    enum Baseline: Equatable {
        /// The user chose their own default in Duck.ai Settings, so there is nothing to point them to.
        case userDefault
        /// New chats start on `modelId` when nothing is picked; `nil` until models load.
        case newChatDefault(modelId: String?)
    }

    /// The nudge in the prompt being written. Showing the input starts a prompt `open`.
    private enum Prompt {
        /// The input is not on screen, so the card can't be either: nothing shows or counts until it is.
        case inputHidden
        /// Nothing yet: a send counts toward the streak, and a due nudge can show.
        case open
        /// The nudge reached the screen in this prompt, and stays up until closed or the input leaves.
        case showingNudge
        /// Closed, followed or sent: nothing shows or counts until the input leaves.
        case finished
    }

    private let store: DuckAiDefaultModelNudgeStore
    private let featureFlagger: FeatureFlagger
    private let isBurner: Bool
    private let baseline: () -> Baseline
    private let selectedModelId: () -> String?
    private let surface: DuckAiUsageWarningPixelSurface
    private let tabOpener: AIChatTabOpening
    private let pixelFiring: PixelFiring?

    private var prompt = Prompt.inputHidden

    init(store: DuckAiDefaultModelNudgeStore,
         featureFlagger: FeatureFlagger,
         isBurner: Bool,
         baseline: @escaping () -> Baseline,
         selectedModelId: @escaping () -> String?,
         surface: DuckAiUsageWarningPixelSurface,
         tabOpener: AIChatTabOpening,
         pixelFiring: PixelFiring? = PixelKit.shared) {
        self.store = store
        self.featureFlagger = featureFlagger
        self.isBurner = isBurner
        self.baseline = baseline
        self.selectedModelId = selectedModelId
        self.surface = surface
        self.tabOpener = tabOpener
        self.pixelFiring = pixelFiring
    }

    /// Fire Windows keep their own Duck.ai session, so a setting changed there would not stick. Without a
    /// new-chat default there is no default for the nudge to point to.
    private var isEnabled: Bool {
        !isBurner
            && featureFlagger.isFeatureOn(.aiChatDefaultModelNudge)
            && featureFlagger.isFeatureOn(.aiChatNewChatDefaultModel)
    }

    /// The model new chats start on, unless the user set their own default.
    private var defaultModelId: String? {
        guard isEnabled, case let .newChatDefault(modelId) = baseline() else { return nil }
        return modelId
    }

    var shouldShow: Bool {
        guard let defaultModelId else { return false }
        switch prompt {
        case .showingNudge:
            return true
        case .inputHidden, .finished:
            return false
        case .open:
            guard let selectedModelId = selectedModelId(), selectedModelId != defaultModelId else { return false }
            return store.state.isDue(for: selectedModelId)
        }
    }

    /// Reports whether the card is on screen showing the nudge. Counted when it gets there, so a message
    /// holding the slot keeps the streak intact.
    func displayChanged(isDisplayed: Bool) {
        guard isDisplayed, prompt == .open else { return }
        prompt = .showingNudge
        store.recordNudgeShown()
    }

    /// The close button.
    func dismiss() {
        prompt = .finished
        store.recordDismissal()
    }

    /// The Settings link: Duck.ai Settings open at the default model picker. `leaveCard` runs once the
    /// nudge is off, before the tab opens, as opening it can close the input.
    func openSettings(leavingCard leaveCard: () -> Void) {
        pixelFiring?.fire(AIChatDefaultModelNudgePixel(surface: surface), frequency: .dailyAndCount)
        prompt = .finished
        store.recordSettingsOpened()
        leaveCard()
        tabOpener.openAIChatTab(with: .defaultModelSettings, behavior: .newTab(selected: true))
    }

    /// A prompt was sent, which starts a new chat. Counted toward the streak unless the nudge appeared in it.
    func promptSubmitted() {
        defer { prompt = .finished }
        guard prompt == .open, let defaultModelId, let selectedModelId = selectedModelId(), !selectedModelId.isEmpty else { return }
        store.recordSentChat(nonDefaultModelId: selectedModelId == defaultModelId ? nil : selectedModelId)
    }

    /// The input appeared, which starts a prompt.
    func inputShown() {
        guard prompt == .inputHidden else { return }
        prompt = .open
    }

    /// The input closed, lost focus or moved to another tab. Its panel can still re-resolve the card while
    /// hidden, so nothing shows or counts until it is shown again. A nudge shown in it does not come back: the
    /// store started the streak over when it showed.
    func inputLeft() {
        prompt = .inputHidden
    }
}

/// The one pixel the nudge sends: its Settings link was followed.
struct AIChatDefaultModelNudgePixel: PixelKit.Event {

    let surface: DuckAiUsageWarningPixelSurface

    var name: String { "aichat_default_model_nudge_settings_tapped_macos" }
    var namePrefix: PixelKitNamePrefix { .none }
    var parameters: [String: String]? { ["surface": surface.rawValue] }
    var standardParameters: [PixelKitStandardParameter]? { nil }
}
