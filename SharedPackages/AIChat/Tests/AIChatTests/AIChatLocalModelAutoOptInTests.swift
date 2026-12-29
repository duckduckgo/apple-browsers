//
//  AIChatLocalModelAutoOptInTests.swift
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

#if os(macOS)
import AppKit
#else
import UIKit
#endif
import Combine
import Foundation
import Testing
@testable import AIChat

/// The one-time automatic opt-in: who gets a local model turned on, and who never does.
@MainActor
@Suite("Local model automatic opt-in")
final class AIChatLocalModelAutoOptInTests {

    private let apple = AvailabilityEngine(model: AIChatLocalModelInfo(id: "apple-foundation-models", name: "Apple Intelligence"))
    private let llama = AvailabilityEngine(model: AIChatLocalModelInfo(id: "gemma-4-e2b", name: "Gemma 4 E2B"))
    private let installer = RecordingInstaller()
    private let storage = SavedModelStore()
    private let flagUpdates = PassthroughSubject<Void, Never>()
    private let notificationCenter = NotificationCenter()
    private let pixels = SelectedPixelRecorder()
    private let suiteName = "AIChatLocalModelAutoOptInTests.\(UUID().uuidString)"
    private lazy var defaults: UserDefaults? = UserDefaults(suiteName: suiteName)
    private var isLocalModelsFlagOn = true
    private var isAutoOptInFlagOn = true
    private var isAIFeaturesOn = true
    private let aiFeaturesUpdates = PassthroughSubject<Void, Never>()
    private let unmeteredNetwork = CurrentValueSubject<Bool, Never>(true)

    private lazy var service = AIChatLocalModelService(isFeatureFlagOn: { [unowned self] in self.isLocalModelsFlagOn },
                                                       featureFlagUpdates: flagUpdates.eraseToAnyPublisher(),
                                                       storage: storage,
                                                       engine: apple,
                                                       downloadableModel: AIChatDownloadableLocalModel(engine: llama, installer: installer),
                                                       notificationCenter: notificationCenter,
                                                       instrumentation: pixels,
                                                       isAutoOptInFlagOn: { [unowned self] in self.isAutoOptInFlagOn },
                                                       autoOptInDefaults: defaults,
                                                       isAIFeaturesOn: { [unowned self] in self.isAIFeaturesOn },
                                                       aiFeaturesUpdates: aiFeaturesUpdates.eraseToAnyPublisher(),
                                                       unmeteredNetwork: unmeteredNetwork.eraseToAnyPublisher())

    deinit {
        UserDefaults().removePersistentDomain(forName: suiteName)
    }

    private func comeBackToTheApp() {
#if os(macOS)
        notificationCenter.post(name: NSApplication.didBecomeActiveNotification, object: nil)
#else
        notificationCenter.post(name: UIApplication.didBecomeActiveNotification, object: nil)
#endif
    }

    private var outcome: AIChatLocalModelAutoOptIn.Outcome? {
        defaults?.localModelAutoOptInOutcome
    }

    // MARK: - Opts in

    @available(iOS 16, macOS 13, *)
    @Test("Someone who never chose gets Apple Intelligence where it can run", .timeLimit(.minutes(1)))
    func turnsOnAppleIntelligence() {
        _ = service

        #expect(storage.pageSummariesModel == .appleIntelligence)
        #expect(service.currentState == .ready)
        #expect(installer.userCalls.isEmpty)
        #expect(pixels.selected == [.selected(.local(.appleIntelligence), source: .auto)])
        #expect(outcome == .optedIn)
    }

    @available(iOS 16, macOS 13, *)
    @Test("Someone who never chose gets the downloadable model where Apple Intelligence can't run", .timeLimit(.minutes(1)))
    func installsTheDownloadableModel() async {
        apple.availability = .deviceNotEligible

        _ = service
        await waitUntil { !self.installer.userCalls.isEmpty }

        #expect(installer.userCalls == [.install])
        #expect(service.currentState == .downloading)
        #expect(storage.hasSavedPageSummariesModel == false)
        #expect(pixels.selected == [.selected(.local(.llama), source: .auto)])
        #expect(outcome == .optedIn)
    }

    @available(iOS 16, macOS 13, *)
    @Test("Waits while neither engine can run, and opts in once one can", .timeLimit(.minutes(1)))
    func waitsForAnEngine() {
        apple.availability = .modelNotReady
        llama.availability = .deviceNotEligible

        _ = service
        #expect(pixels.selected.isEmpty)
        #expect(outcome == nil)

        apple.availability = .available
        comeBackToTheApp()

        #expect(storage.pageSummariesModel == .appleIntelligence)
        #expect(pixels.selected == [.selected(.local(.appleIntelligence), source: .auto)])
    }

    @available(iOS 16, macOS 13, *)
    @Test("A flag that turns on mid-session opts in", .timeLimit(.minutes(1)))
    func flagTurnsOnMidSession() async {
        isAutoOptInFlagOn = false
        _ = service
        #expect(pixels.selected.isEmpty)
        #expect(outcome == nil)

        isAutoOptInFlagOn = true
        flagUpdates.send()
        await waitUntil { !self.pixels.selected.isEmpty }

        #expect(pixels.selected == [.selected(.local(.appleIntelligence), source: .auto)])
    }

    @available(iOS 16, macOS 13, *)
    @Test("Waits while Duck.ai is off in Settings, and opts in once it's turned on", .timeLimit(.minutes(1)))
    func waitsForDuckAIToBeTurnedOn() async {
        isAIFeaturesOn = false
        _ = service
        comeBackToTheApp()
        #expect(storage.pageSummariesModel == .duckAI)
        #expect(outcome == nil)

        isAIFeaturesOn = true
        aiFeaturesUpdates.send()
        await waitUntil { !self.pixels.selected.isEmpty }

        #expect(storage.pageSummariesModel == .appleIntelligence)
        #expect(pixels.selected == [.selected(.local(.appleIntelligence), source: .auto)])
        #expect(outcome == .optedIn)
    }

    @available(iOS 16, macOS 13, *)
    @Test("Holds the download on a metered network, and starts it once the network isn't", .timeLimit(.minutes(1)))
    func waitsForAnUnmeteredNetwork() async {
        apple.availability = .deviceNotEligible
        unmeteredNetwork.send(false)

        _ = service
        await letTheMainQueueRun()
        comeBackToTheApp()
        #expect(installer.userCalls.isEmpty)
        #expect(pixels.selected.isEmpty)
        #expect(outcome == nil)

        unmeteredNetwork.send(true)
        await waitUntil { !self.installer.userCalls.isEmpty }

        #expect(installer.userCalls == [.install])
        #expect(pixels.selected == [.selected(.local(.llama), source: .auto)])
        #expect(outcome == .optedIn)
    }

    @available(iOS 16, macOS 13, *)
    @Test("Apple Intelligence doesn't wait for the network, since nothing downloads", .timeLimit(.minutes(1)))
    func appleIntelligenceIgnoresTheNetwork() {
        unmeteredNetwork.send(false)

        _ = service

        #expect(storage.pageSummariesModel == .appleIntelligence)
        #expect(outcome == .optedIn)
    }

    // MARK: - Never overrides a choice

    @available(iOS 16, macOS 13, *)
    @Test("No Thanks on Duck.ai's prompt keeps the user on the cloud", .timeLimit(.minutes(1)),
          arguments: [AIChatLocalModelAvailability.available, .deviceNotEligible])
    func declinedPromptStays(appleAvailability: AIChatLocalModelAvailability) async throws {
        apple.availability = appleAvailability
        isAutoOptInFlagOn = false
        _ = service

        let result = try await service.requestAccess { _ in .declined }
        isAutoOptInFlagOn = true
        comeBackToTheApp()
        await letTheMainQueueRun()

        #expect(result == .declined)
        #expect(storage.pageSummariesModel == .duckAI)
        #expect(installer.userCalls.isEmpty)
        #expect(pixels.selected.isEmpty)
        #expect(outcome == .userChose)
    }

    @available(iOS 16, macOS 13, *)
    @Test("A prompt that couldn't show isn't a choice", .timeLimit(.minutes(1)))
    func promptNotShownIsNoChoice() async throws {
        isAutoOptInFlagOn = false
        _ = service

        let result = try await service.requestAccess { _ in nil }
        #expect(result == .declined)
        #expect(outcome == nil)

        isAutoOptInFlagOn = true
        comeBackToTheApp()

        #expect(storage.pageSummariesModel == .appleIntelligence)
        #expect(outcome == .optedIn)
    }

    @available(iOS 16, macOS 13, *)
    @Test("Waits while Duck.ai's prompt is up, so No Thanks keeps the model off", .timeLimit(.minutes(1)))
    func waitsForThePromptAnswer() async throws {
        apple.availability = .deviceNotEligible
        unmeteredNetwork.send(false)
        _ = service
        let prompt = PendingPrompt()

        let request = Task { try await service.requestAccess { _ in await prompt.wait() } }
        await waitUntil { prompt.isShowing }
        unmeteredNetwork.send(true)
        comeBackToTheApp()
        await letTheMainQueueRun()

        #expect(installer.userCalls.isEmpty)
        #expect(outcome == nil)

        prompt.answer(.declined)
        let result = try await request.value
        comeBackToTheApp()
        await letTheMainQueueRun()

        #expect(result == .declined)
        #expect(installer.userCalls.isEmpty)
        #expect(pixels.selected.isEmpty)
        #expect(outcome == .userChose)
    }

    @available(iOS 16, macOS 13, *)
    @Test("Opts in once a prompt that couldn't show is over", .timeLimit(.minutes(1)))
    func optsInAfterAPromptThatCouldNotShow() async throws {
        apple.availability = .deviceNotEligible
        unmeteredNetwork.send(false)
        _ = service
        let prompt = PendingPrompt()

        let request = Task { try await service.requestAccess { _ in await prompt.wait() } }
        await waitUntil { prompt.isShowing }
        unmeteredNetwork.send(true)
        await letTheMainQueueRun()
        #expect(installer.userCalls.isEmpty)

        prompt.answer(nil)
        let result = try await request.value

        #expect(result == .declined)
        #expect(installer.userCalls == [.install])
        #expect(pixels.selected == [.selected(.local(.llama), source: .auto)])
        #expect(outcome == .optedIn)
    }

    @available(iOS 16, macOS 13, *)
    @Test("Someone who went back to the cloud stays there", .timeLimit(.minutes(1)))
    func cloudChoiceStays() {
        storage.pageSummariesModel = .duckAI

        _ = service
        comeBackToTheApp()

        #expect(storage.pageSummariesModel == .duckAI)
        #expect(pixels.selected.isEmpty)
        #expect(outcome == .userChose)
    }

    @available(iOS 16, macOS 13, *)
    @Test("Someone who set up the downloadable model and uninstalls it later isn't opted in again",
          .timeLimit(.minutes(1)),
          arguments: [AIChatLocalModelInstallState.installed(URL(fileURLWithPath: "/m.gguf")),
                      .downloading(receivedBytes: 10, totalBytes: 100),
                      .failed(.network)])
    func downloadableModelChoiceStays(installState: AIChatLocalModelInstallState) {
        apple.availability = .deviceNotEligible
        installer.state = installState

        _ = service
        #expect(outcome == .userChose)

        service.uninstallDownloadableModel()
        comeBackToTheApp()

        #expect(installer.userCalls == [.uninstall])
        #expect(pixels.selected.isEmpty)
    }

    @available(iOS 16, macOS 13, *)
    @Test("A choice made while the opt-in is off counts", .timeLimit(.minutes(1)))
    func choiceWhileOffCounts() {
        apple.availability = .deviceNotEligible
        isAutoOptInFlagOn = false
        _ = service

        service.installDownloadableModel(source: .settings)
        service.cancelDownloadableModelInstall(source: .settings)
        isAutoOptInFlagOn = true
        comeBackToTheApp()

        #expect(installer.userCalls == [.install, .cancel])
        #expect(pixels.selected == [.selected(.local(.llama), source: .settings), .selected(.cloud, source: .settings)])
        #expect(outcome == .userChose)
    }

    @available(iOS 16, macOS 13, *)
    @Test("Runs once: turning it off afterwards keeps it off", .timeLimit(.minutes(1)))
    func runsOnce() {
        _ = service
        service.select(.duckAI, source: .settings)

        comeBackToTheApp()

        #expect(storage.pageSummariesModel == .duckAI)
        #expect(pixels.selected == [.selected(.local(.appleIntelligence), source: .auto), .selected(.cloud, source: .settings)])
        #expect(outcome == .optedIn)
    }

    @available(iOS 16, macOS 13, *)
    @Test("Runs once per device, across launches", .timeLimit(.minutes(1)))
    func runsOncePerDevice() {
        defaults?.localModelAutoOptInOutcome = .optedIn

        _ = service

        #expect(storage.pageSummariesModel == .duckAI)
        #expect(pixels.selected.isEmpty)
    }

    @available(iOS 16, macOS 13, *)
    @Test("The debug reset brings back a device that never chose, so the opt-in runs again", .timeLimit(.minutes(1)))
    func debugResetRunsItAgain() {
        _ = service
        service.select(.duckAI, source: .settings)

        service.resetLocalSummaries()
        comeBackToTheApp()

        #expect(storage.pageSummariesModel == .appleIntelligence)
        #expect(outcome == .optedIn)
        #expect(pixels.selected.last == .selected(.local(.appleIntelligence), source: .auto))
    }

    // MARK: - Off

    @available(iOS 16, macOS 13, *)
    @Test("Does nothing while either flag is off", .timeLimit(.minutes(1)), arguments: [(false, true), (true, false)])
    func flagsOff(localModels: Bool, autoOptIn: Bool) {
        isLocalModelsFlagOn = localModels
        isAutoOptInFlagOn = autoOptIn

        _ = service
        comeBackToTheApp()

        #expect(storage.pageSummariesModel == .duckAI)
        #expect(installer.userCalls.isEmpty)
        #expect(pixels.selected.isEmpty)
        #expect(outcome == nil)
    }

    @available(iOS 16, macOS 13, *)
    @Test("Without a place to remember that it ran, it never runs", .timeLimit(.minutes(1)))
    func neverRunsWithoutDefaults() {
        defaults = nil

        _ = service

        #expect(storage.pageSummariesModel == .duckAI)
        #expect(pixels.selected.isEmpty)
    }

    /// Lets main-queue deliveries land, before checking that something didn't happen.
    private func letTheMainQueueRun() async {
        try? await Task.sleep(nanoseconds: 50_000_000)
    }

    private func waitUntil(_ condition: () -> Bool) async {
        for _ in 0..<500 {
            if condition() { return }
            try? await Task.sleep(nanoseconds: 2_000_000)
        }
    }
}

// MARK: - Test doubles

private final class AvailabilityEngine: AIChatLocalModelEngine, AIChatLocalModelUnloading {
    let model: AIChatLocalModelInfo
    var availability: AIChatLocalModelAvailability = .available

    init(model: AIChatLocalModelInfo) {
        self.model = model
    }

    func run(_ request: AIChatLocalRunRequest) -> AsyncThrowingStream<AIChatLocalModelEngineEvent, Error> {
        AsyncThrowingStream { $0.finish() }
    }

    func unloadModel() {}
    func shutDown() async {}
}

@MainActor
private final class RecordingInstaller: AIChatLocalModelInstalling {
    enum Call: Equatable {
        case install, cancel, uninstall, pause, resumeIfNeeded
    }

    let spec = AIChatLocalModelSpec.gemma4E2B
    let isActive = false
    private let subject = CurrentValueSubject<AIChatLocalModelInstallState, Never>(.notInstalled)
    private var calls: [Call] = []

    /// Without the pauses and resumes the service makes on every refresh.
    var userCalls: [Call] {
        calls.filter { $0 != .pause && $0 != .resumeIfNeeded }
    }

    var state: AIChatLocalModelInstallState {
        get { subject.value }
        set { subject.send(newValue) }
    }

    var statePublisher: AnyPublisher<AIChatLocalModelInstallState, Never> {
        subject.eraseToAnyPublisher()
    }

    func install() {
        calls.append(.install)
        state = .downloading(receivedBytes: 0, totalBytes: spec.bytes)
    }

    func cancel() {
        calls.append(.cancel)
        state = .notInstalled
    }

    func uninstall() {
        calls.append(.uninstall)
        state = .notInstalled
    }

    func pause() {
        calls.append(.pause)
    }

    func resumeIfNeeded() {
        calls.append(.resumeIfNeeded)
    }
}

/// Duck.ai's prompt, on screen until the test answers it.
@MainActor
private final class PendingPrompt {
    private var continuation: CheckedContinuation<AIChatLocalModelAccessReply.Result?, Never>?

    var isShowing: Bool { continuation != nil }

    func wait() async -> AIChatLocalModelAccessReply.Result? {
        await withCheckedContinuation { continuation = $0 }
    }

    func answer(_ result: AIChatLocalModelAccessReply.Result?) {
        continuation?.resume(returning: result)
        continuation = nil
    }
}

/// Like the apps' stores: the setting counts as saved from its first write, whatever the value.
private final class SavedModelStore: AIChatPageSummariesModelStoring {
    private let subject = CurrentValueSubject<AIChatPageSummariesModel, Never>(.duckAI)
    private(set) var hasSavedPageSummariesModel = false

    var pageSummariesModel: AIChatPageSummariesModel {
        get { subject.value }
        set {
            hasSavedPageSummariesModel = true
            subject.send(newValue)
        }
    }

    var pageSummariesModelPublisher: AnyPublisher<AIChatPageSummariesModel, Never> {
        subject.eraseToAnyPublisher()
    }

    func removeSavedPageSummariesModel() {
        hasSavedPageSummariesModel = false
        subject.send(.duckAI)
    }
}

private final class SelectedPixelRecorder: AIChatLocalModelInstrumentation {
    private(set) var selected: [AIChatLocalModelPixel] = []

    func fire(_ pixel: AIChatLocalModelPixel) {
        if case .selected = pixel {
            selected.append(pixel)
        }
    }
}
