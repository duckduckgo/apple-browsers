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

/// Points a user who keeps picking a model other than the default to the default model setting in
/// Duck.ai Settings. Due after the second such pick on this device, and shown once: it counts as
/// shown after a second on screen, or as soon as the user closes it or follows its link.
@MainActor
final class AIChatDefaultModelNudge {

    /// What a pick is weighed against.
    enum Baseline: Equatable {
        /// The user chose their own default in Duck.ai Settings, so there is nothing to point them to.
        case userDefault
        /// New chats start on `modelId` when nothing is picked; `nil` until models load.
        case newChatDefault(modelId: String?)
    }

    /// How long the nudge has to stay on screen to count as read. A send clears the card's other
    /// messages a moment before the prompt is counted, which can flash the nudge into the slot.
    nonisolated static let seenAfter: TimeInterval = 1

    private let store: DuckAiDefaultModelNudgeStore
    private let featureFlagger: FeatureFlagger
    private let isBurner: Bool
    private let baseline: () -> Baseline
    private let selectedModelId: () -> String?
    private let surface: DuckAiUsageWarningPixelSurface
    private let tabOpener: AIChatTabOpening
    private let pixelFiring: PixelFiring?
    private let seenAfter: TimeInterval

    /// Keeps the nudge up for the rest of the prompt once read, after the store stops calling it due.
    private var isSeenThisPrompt = false
    private var seenTask: Task<Void, Never>?

    init(store: DuckAiDefaultModelNudgeStore,
         featureFlagger: FeatureFlagger,
         isBurner: Bool,
         baseline: @escaping () -> Baseline,
         selectedModelId: @escaping () -> String?,
         surface: DuckAiUsageWarningPixelSurface,
         tabOpener: AIChatTabOpening,
         pixelFiring: PixelFiring? = PixelKit.shared,
         seenAfter: TimeInterval = AIChatDefaultModelNudge.seenAfter) {
        self.store = store
        self.featureFlagger = featureFlagger
        self.isBurner = isBurner
        self.baseline = baseline
        self.selectedModelId = selectedModelId
        self.surface = surface
        self.tabOpener = tabOpener
        self.pixelFiring = pixelFiring
        self.seenAfter = seenAfter
    }

    /// Fire Windows keep their own Duck.ai session, so a setting changed there would not stick.
    private var isEnabled: Bool {
        !isBurner && featureFlagger.isFeatureOn(.aiChatDefaultModelNudge)
    }

    /// The model new chats start on, unless the user set their own default.
    private var defaultModelId: String? {
        guard isEnabled, case let .newChatDefault(modelId) = baseline() else { return nil }
        return modelId
    }

    /// Call before the pick is applied, while the selected model is still the one being left.
    func recordPick(of modelId: String) {
        guard let defaultModelId, modelId != defaultModelId, modelId != selectedModelId() else { return }
        store.recordNonDefaultPick()
    }

    /// Only while a model other than the default is selected: switching back is what it asks for.
    var shouldShow: Bool {
        guard let defaultModelId, let selectedModelId = selectedModelId(), selectedModelId != defaultModelId else { return false }
        return isSeenThisPrompt || store.state.isDue
    }

    /// Reports whether the card is on screen showing the nudge.
    func displayChanged(isDisplayed: Bool) {
        guard isDisplayed else {
            seenTask?.cancel()
            seenTask = nil
            return
        }
        guard seenTask == nil, !isSeenThisPrompt else { return }
        seenTask = Task { [weak self, seenAfter] in
            try? await Task.sleep(nanoseconds: UInt64(seenAfter * 1_000_000_000))
            guard !Task.isCancelled else { return }
            self?.markSeen()
        }
    }

    /// The close button.
    func dismiss() {
        seenTask?.cancel()
        seenTask = nil
        isSeenThisPrompt = false
        store.markShown()
    }

    /// The Settings link: Duck.ai Settings open in a new Duck.ai tab, at the default model picker.
    func openSettings() {
        pixelFiring?.fire(AIChatDefaultModelNudgePixel(surface: surface), frequency: .dailyAndCount)
        dismiss()
        tabOpener.openAIChatTab(with: .openSettings(at: .defaultModelPicker), behavior: .newTab(selected: true))
    }

    /// Once shown, the nudge goes with the prompt it was shown for, whether that prompt was sent or
    /// the input closed without sending it.
    func promptEnded() {
        seenTask?.cancel()
        seenTask = nil
        isSeenThisPrompt = false
    }

    private func markSeen() {
        seenTask = nil
        isSeenThisPrompt = true
        store.markShown()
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
