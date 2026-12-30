//
//  AIChatLocalModelPixel.swift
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

/// A local-model pixel before the app adds its platform suffix. Defined here so iOS and macOS send
/// the same names and values. Run results aren't here: Duck.ai counts them itself.
public enum AIChatLocalModelPixel: Equatable, Sendable {

    /// What this device could run, sent only while the feature flag is on. `engine` is nil when it can run neither.
    case availability(engine: AIChatLocalModelEngineKind?, systemModel: AIChatLocalModelAvailability, physicalMemory: UInt64)
    /// Sent only while the feature flag is on.
    case state(selected: Selection, state: AIChatLocalModelState, availability: AIChatLocalModelAvailability)
    /// The prompt Duck.ai asks for is showing.
    case promoShown(engine: AIChatLocalModelEngineKind)
    /// The prompt closed without Turn On or Install. Those send `selected` from the service instead.
    case promoClosed(engine: AIChatLocalModelEngineKind)
    /// Duck.ai asked for the prompt but the app couldn't show it, so the page was told No Thanks.
    case promoNotShown(engine: AIChatLocalModelEngineKind, reason: PromoNotShownReason)
    /// The user, or the one-time automatic opt-in, changed the model that writes page summaries.
    case selected(Selection, source: SelectionSource)
    case runStarted(engine: AIChatLocalModelEngineKind, model: AIChatLocalModelInfo, task: AIChatLocalModelTask)
    /// The downloaded model's setup pixels. Only llama.cpp downloads a model.
    case setupStarted(model: AIChatLocalModelInfo)
    case setupFinished(model: AIChatLocalModelInfo, duration: TimeInterval)
    case setupFailed(model: AIChatLocalModelInfo, error: AIChatLocalModelSetupError)
    case removed(model: AIChatLocalModelInfo)

    /// Who writes page summaries: Duck.ai's cloud models, or an engine on the device.
    public enum Selection: Equatable, Sendable {
        case cloud
        case local(AIChatLocalModelEngineKind)
    }

    public enum SelectionSource: String, Sendable {
        case duckAIPromo = "duckai_promo"
        case settings
        /// The app turned it on once for someone who never chose. See `AIChatLocalModelAutoOptIn`.
        case auto
    }

    /// Why the prompt Duck.ai asked for couldn't be shown.
    public enum PromoNotShownReason: String, Sendable {
        /// The page isn't in a window.
        case noWindow = "no_window"
        /// The window is hidden or minimized. macOS only.
        case hiddenWindow = "hidden_window"
        /// UIKit or AppKit didn't present it, for example while another screen was opening or closing.
        case refused
    }

    public enum Frequency: Sendable {
        case standard
        case daily
        case dailyAndCount
    }

    public var name: String {
        switch self {
        case .availability: return "aichat_local_model_availability"
        case .state: return "aichat_local_model_state"
        case .promoShown: return "aichat_local_model_promo_shown"
        case .promoClosed: return "aichat_local_model_promo_closed"
        case .promoNotShown: return "aichat_local_model_promo_not_shown"
        case .selected: return "aichat_local_model_selected"
        case .runStarted: return "aichat_local_model_run_started"
        case .setupStarted: return "aichat_local_model_setup_started"
        case .setupFinished: return "aichat_local_model_setup_finished"
        case .setupFailed: return "aichat_local_model_setup_failed"
        case .removed: return "aichat_local_model_removed"
        }
    }

    public var parameters: [String: String] {
        switch self {
        case .availability(let engine, let systemModel, let physicalMemory):
            return ["engine": engine?.pixelValue ?? "none",
                    "system_model": systemModel.pixelValue,
                    Self.largeMemory.key: String(Self.hasLargeMemory(physicalMemory))]
        case .state(let selected, let state, let availability):
            return ["selected": selected.pixelValue, "state": state.rawValue, "system_model": availability.pixelValue]
        case .promoShown(let engine), .promoClosed(let engine):
            return ["surface": "duckai", "engine": engine.pixelValue]
        case .promoNotShown(let engine, let reason):
            return ["surface": "duckai", "engine": engine.pixelValue, "reason": reason.rawValue]
        case .selected(let selection, let source):
            return ["engine": selection.pixelValue, "source": source.rawValue]
        case .runStarted(let engine, let model, let task):
            return ["engine": engine.pixelValue, "model": engine.pixelModel(model), "task": task.rawValue]
        case .setupStarted(let model), .removed(let model):
            return Self.downloadedModelParameters(model)
        case .setupFinished(let model, let duration):
            return Self.downloadedModelParameters(model).merging(["duration": Self.durationBucket(duration)]) { $1 }
        case .setupFailed(let model, let error):
            return Self.downloadedModelParameters(model).merging(["error_code": error.rawValue]) { $1 }
        }
    }

    public var frequency: Frequency {
        switch self {
        case .availability, .state, .runStarted: return .daily
        case .promoShown, .promoClosed, .promoNotShown, .setupFailed: return .dailyAndCount
        case .selected, .setupStarted, .setupFinished, .removed: return .standard
        }
    }

    private static func downloadedModelParameters(_ model: AIChatLocalModelInfo) -> [String: String] {
        let engine = AIChatLocalModelEngineKind.llama
        return ["engine": engine.pixelValue, "model": engine.pixelModel(model)]
    }

    /// Seconds. A clock moved back gives a negative duration, which counts as 0.
    private static func durationBucket(_ duration: TimeInterval) -> String {
        let buckets: [TimeInterval] = [0, 15, 30, 60, 120, 300, 600, 1_200]
        return String(Int(buckets.last { $0 <= duration } ?? 0))
    }

    /// One memory size above what today's downloaded model needs, so it says whether a bigger model
    /// would fit. A yes or no splits devices into two large groups, so the value can't single out a
    /// device with unusual memory.
    #if os(macOS)
    private static let largeMemory = (key: "memory_16gb", gibibytes: UInt64(16))
    #else
    private static let largeMemory = (key: "memory_8gb", gibibytes: UInt64(8))
    #endif

    /// Devices report a little under what's installed, so it rounds up to whole GiB first: an 8 GB
    /// iPhone counts as 8, not 7.
    private static func hasLargeMemory(_ bytes: UInt64) -> Bool {
        let gibibyte: UInt64 = 1_073_741_824
        let gibibytes = bytes / gibibyte + (bytes % gibibyte == 0 ? 0 : 1)
        return gibibytes >= largeMemory.gibibytes
    }
}

/// Sends local-model pixels. Each app implements it with PixelKit, which this package doesn't use.
/// Not tied to the main actor, so the apps can build one in a default argument.
public protocol AIChatLocalModelInstrumentation {
    func fire(_ pixel: AIChatLocalModelPixel)
}

private extension AIChatLocalModelEngineKind {

    /// The kind of engine, not the model, so a different model on the same engine sends the same value.
    var pixelValue: String {
        switch self {
        case .appleIntelligence: return "system"
        case .llama: return "downloaded"
        }
    }

    /// The model's ID when the pixel definitions list it for this engine, or `other`. Remote config
    /// can name any downloaded model, and its ID must never reach a pixel.
    func pixelModel(_ model: AIChatLocalModelInfo) -> String {
        let known: String
        switch self {
        case .appleIntelligence: known = "apple-foundation-models"
        case .llama: known = "gemma-4-e2b"
        }
        return model.id == known ? known : "other"
    }
}

private extension AIChatLocalModelPixel.Selection {

    var pixelValue: String {
        switch self {
        case .cloud: return "cloud"
        case .local(let engine): return engine.pixelValue
        }
    }
}

private extension AIChatLocalModelAvailability {

    var pixelValue: String {
        switch self {
        case .available: return "available"
        case .appleIntelligenceNotEnabled: return "not_enabled"
        case .modelNotReady: return "not_ready"
        case .deviceNotEligible: return "not_eligible"
        case .unsupportedOS: return "unsupported_os"
        }
    }
}
