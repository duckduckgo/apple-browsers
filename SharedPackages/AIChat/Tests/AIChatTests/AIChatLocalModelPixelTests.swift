//
//  AIChatLocalModelPixelTests.swift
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
import Testing
@testable import AIChat

/// The names and values must match the pixel definitions on both platforms.
@Suite("Local model pixels")
struct AIChatLocalModelPixelTests {

    private static let gemma = AIChatLocalModelInfo(id: "gemma-4-e2b", name: "Gemma 4 E2B")
    private static let unknownModel = AIChatLocalModelInfo(id: "granite-4.0-1b", name: "Granite 4.0 1B")
    private static let gibibyte: Double = 1_073_741_824

    // One size above what the downloaded model needs: it runs on every 8 GB Mac, and on iPhones from 6 GB.
    #if os(macOS)
    private static let memoryKey = "memory_16gb"
    private static let memoryCases: [(Double, String)] = [(4, "false"), (8, "false"), (15.2, "true"), (16, "true"), (128, "true")]
    #else
    private static let memoryKey = "memory_8gb"
    private static let memoryCases: [(Double, String)] = [(3.7, "false"), (5.6, "false"), (7.5, "true"), (12, "true"), (16, "true")]
    #endif

    @available(iOS 16, macOS 13, *)
    @Test("The state pixel sends the choice, the state and why Apple Intelligence is missing", .timeLimit(.minutes(1)))
    func state() {
        let pixel = AIChatLocalModelPixel.state(selected: .local(.appleIntelligence), state: .unsupported, availability: .appleIntelligenceNotEnabled)

        #expect(pixel.name == "aichat_local_model_state")
        #expect(pixel.parameters == ["selected": "system", "state": "unsupported", "system_model": "not_enabled"])
        #expect(pixel.frequency == .daily)
    }

    @available(iOS 16, macOS 13, *)
    @Test("The state pixel counts someone downloading the model as its user", .timeLimit(.minutes(1)))
    func stateWhileDownloading() {
        let pixel = AIChatLocalModelPixel.state(selected: .local(.llama), state: .downloading, availability: .deviceNotEligible)

        #expect(pixel.parameters == ["selected": "downloaded", "state": "downloading", "system_model": "not_eligible"])
    }

    @available(iOS 16, macOS 13, *)
    @Test("Every availability has its own system_model value",
          .timeLimit(.minutes(1)),
          arguments: [(AIChatLocalModelAvailability.available, "available"),
                      (.appleIntelligenceNotEnabled, "not_enabled"),
                      (.modelNotReady, "not_ready"),
                      (.deviceNotEligible, "not_eligible"),
                      (.unsupportedOS, "unsupported_os")])
    func systemModel(availability: AIChatLocalModelAvailability, value: String) {
        let pixel = AIChatLocalModelPixel.state(selected: .cloud, state: .notSetUp, availability: availability)

        #expect(pixel.parameters["system_model"] == value)
        #expect(pixel.parameters["selected"] == "cloud")
        #expect(pixel.parameters["state"] == "not_set_up")
    }

    @available(iOS 16, macOS 13, *)
    @Test("Availability sends the engine the device can run, or none", .timeLimit(.minutes(1)))
    func availability() {
        let memory = UInt64(16 * Self.gibibyte)
        let system = AIChatLocalModelPixel.availability(engine: .appleIntelligence, systemModel: .available, physicalMemory: memory)
        let downloaded = AIChatLocalModelPixel.availability(engine: .llama, systemModel: .deviceNotEligible, physicalMemory: memory)
        let none = AIChatLocalModelPixel.availability(engine: nil, systemModel: .unsupportedOS, physicalMemory: memory)

        #expect(system.name == "aichat_local_model_availability")
        #expect(system.parameters == ["engine": "system", "system_model": "available", Self.memoryKey: "true"])
        #expect(downloaded.parameters == ["engine": "downloaded", "system_model": "not_eligible", Self.memoryKey: "true"])
        #expect(none.parameters == ["engine": "none", "system_model": "unsupported_os", Self.memoryKey: "true"])
        #expect(system.frequency == .daily)
    }

    @available(iOS 16, macOS 13, *)
    @Test("Memory is only whether the device reaches one size up, after rounding up to whole GiB",
          .timeLimit(.minutes(1)),
          arguments: memoryCases)
    func memory(gibibytes: Double, value: String) {
        let pixel = AIChatLocalModelPixel.availability(engine: nil, systemModel: .available, physicalMemory: UInt64(gibibytes * Self.gibibyte))

        #expect(pixel.parameters[Self.memoryKey] == value)
        #expect(pixel.parameters.count == 3)
    }

    @available(iOS 16, macOS 13, *)
    @Test("The prompt pixels name Duck.ai's prompt as the surface and the engine it offers", .timeLimit(.minutes(1)))
    func prompt() {
        let shown = AIChatLocalModelPixel.promoShown(engine: .appleIntelligence)
        let closed = AIChatLocalModelPixel.promoClosed(engine: .llama)

        #expect(shown.name == "aichat_local_model_promo_shown")
        #expect(closed.name == "aichat_local_model_promo_closed")
        #expect(shown.parameters == ["surface": "duckai", "engine": "system"])
        #expect(closed.parameters == ["surface": "duckai", "engine": "downloaded"])
        #expect(shown.frequency == .dailyAndCount)
        #expect(closed.frequency == .dailyAndCount)
    }

    @available(iOS 16, macOS 13, *)
    @Test("A prompt that couldn't be shown sends the engine and why", .timeLimit(.minutes(1)))
    func promptNotShown() {
        let notShown = AIChatLocalModelPixel.promoNotShown(engine: .llama, reason: .refused)

        #expect(notShown.name == "aichat_local_model_promo_not_shown")
        #expect(notShown.parameters == ["surface": "duckai", "engine": "downloaded", "reason": "refused"])
        #expect(notShown.frequency == .dailyAndCount)
        #expect(AIChatLocalModelPixel.PromoNotShownReason.noWindow.rawValue == "no_window")
        #expect(AIChatLocalModelPixel.PromoNotShownReason.hiddenWindow.rawValue == "hidden_window")
    }

    @available(iOS 16, macOS 13, *)
    @Test("Selecting a model sends the engine and where it was chosen, auto for the automatic opt-in", .timeLimit(.minutes(1)))
    func selected() {
        let turnedOn = AIChatLocalModelPixel.selected(.local(.appleIntelligence), source: .duckAIPromo)
        let installed = AIChatLocalModelPixel.selected(.local(.llama), source: .settings)
        let turnedOff = AIChatLocalModelPixel.selected(.cloud, source: .settings)
        let automatic = AIChatLocalModelPixel.selected(.local(.llama), source: .auto)

        #expect(turnedOn.name == "aichat_local_model_selected")
        #expect(turnedOn.parameters == ["engine": "system", "source": "duckai_promo"])
        #expect(installed.parameters == ["engine": "downloaded", "source": "settings"])
        #expect(turnedOff.parameters == ["engine": "cloud", "source": "settings"])
        #expect(automatic.parameters == ["engine": "downloaded", "source": "auto"])
        #expect(turnedOn.frequency == .standard)
    }

    @available(iOS 16, macOS 13, *)
    @Test("A run sends the engine, the model and the task", .timeLimit(.minutes(1)))
    func runStarted() {
        let system = AIChatLocalModelPixel.runStarted(engine: .appleIntelligence,
                                                      model: AIChatLocalModelInfo(id: "apple-foundation-models", name: "Apple Intelligence"),
                                                      task: .title)
        let downloaded = AIChatLocalModelPixel.runStarted(engine: .llama, model: Self.gemma, task: .summarize)

        #expect(system.name == "aichat_local_model_run_started")
        #expect(system.parameters == ["engine": "system", "model": "apple-foundation-models", "task": "title"])
        #expect(downloaded.parameters == ["engine": "downloaded", "model": "gemma-4-e2b", "task": "summarize"])
        #expect(system.frequency == .daily)
    }

    @available(iOS 16, macOS 13, *)
    @Test("A model the definitions don't list for its engine is sent as other", .timeLimit(.minutes(1)))
    func unknownModel() {
        let runs = [AIChatLocalModelPixel.runStarted(engine: .llama, model: Self.unknownModel, task: .summarize),
                    .runStarted(engine: .llama, model: AppleFoundationModelEngine.modelInfo, task: .summarize),
                    .runStarted(engine: .appleIntelligence, model: Self.gemma, task: .title)]
        let downloadedModelPixels = [AIChatLocalModelPixel.setupStarted(model: Self.unknownModel),
                                     .setupFinished(model: Self.unknownModel, duration: 95),
                                     .setupFailed(model: Self.unknownModel, error: .network),
                                     .removed(model: Self.unknownModel),
                                     .setupStarted(model: AppleFoundationModelEngine.modelInfo)]

        for pixel in runs + downloadedModelPixels {
            #expect(pixel.parameters["model"] == "other", "\(pixel)")
        }
    }

    @available(iOS 16, macOS 13, *)
    @Test("The models the apps ship with are sent by their IDs", .timeLimit(.minutes(1)))
    func shippedModels() {
        let apple = AIChatLocalModelPixel.runStarted(engine: .appleIntelligence, model: AppleFoundationModelEngine.modelInfo, task: .title)
        let downloaded = AIChatLocalModelPixel.setupStarted(model: AIChatLocalModelSpec.gemma4E2B.info)

        #expect(apple.parameters["model"] == "apple-foundation-models")
        #expect(downloaded.parameters["model"] == "gemma-4-e2b")
    }

    @available(iOS 16, macOS 13, *)
    @Test("Setup and removal name the downloaded model", .timeLimit(.minutes(1)))
    func setupAndRemoval() {
        let started = AIChatLocalModelPixel.setupStarted(model: Self.gemma)
        let finished = AIChatLocalModelPixel.setupFinished(model: Self.gemma, duration: 95)
        let failed = AIChatLocalModelPixel.setupFailed(model: Self.gemma, error: .diskFull)
        let removed = AIChatLocalModelPixel.removed(model: Self.gemma)

        #expect(started.name == "aichat_local_model_setup_started")
        #expect(started.parameters == ["engine": "downloaded", "model": "gemma-4-e2b"])
        #expect(started.frequency == .standard)

        #expect(finished.name == "aichat_local_model_setup_finished")
        #expect(finished.parameters == ["engine": "downloaded", "model": "gemma-4-e2b", "duration": "60"])
        #expect(finished.frequency == .standard)

        #expect(failed.name == "aichat_local_model_setup_failed")
        #expect(failed.parameters == ["engine": "downloaded", "model": "gemma-4-e2b", "error_code": "disk_full"])
        #expect(failed.frequency == .dailyAndCount)

        #expect(removed.name == "aichat_local_model_removed")
        #expect(removed.parameters == ["engine": "downloaded", "model": "gemma-4-e2b"])
        #expect(removed.frequency == .standard)
    }

    @available(iOS 16, macOS 13, *)
    @Test("Every setup error has its own error_code",
          .timeLimit(.minutes(1)),
          arguments: [(AIChatLocalModelSetupError.network, "network"), (.diskFull, "disk_full"), (.unknown, "unknown")])
    func setupErrorCodes(error: AIChatLocalModelSetupError, code: String) {
        #expect(AIChatLocalModelPixel.setupFailed(model: Self.gemma, error: error).parameters["error_code"] == code)
    }

    @available(iOS 16, macOS 13, *)
    @Test("Setup duration falls to the bucket at or below it, and a clock moved back counts as 0",
          .timeLimit(.minutes(1)),
          arguments: [(-30.0, "0"), (0, "0"), (14.9, "0"), (15, "15"), (1_199, "600"), (1_200, "1200"), (5_000, "1200")])
    func durationBuckets(seconds: TimeInterval, bucket: String) {
        #expect(AIChatLocalModelPixel.setupFinished(model: Self.gemma, duration: seconds).parameters["duration"] == bucket)
    }
}
