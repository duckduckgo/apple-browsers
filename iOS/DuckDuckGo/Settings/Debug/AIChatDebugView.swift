//
//  AIChatDebugView.swift
//  DuckDuckGo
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

import SwiftUI
import Combine
import Common
import AIChat
import AIChatDebugServer
import os.log
import DebugServer
import PrivacyConfig

struct AIChatDebugView: View {
    @StateObject private var viewModel = AIChatDebugViewModel()
    private let duckAiNativeStorageHandler: DuckAiNativeStorageHandling?
    private let aiChatBonusMessageLog: AIChatBonusMessageLog?
    private let featureFlagger: FeatureFlagger?
    private let tabManager: TabManager?
    private let aiChatLocalModel: AIChatLocalModelDependencies?
    @State private var localModelEngine = LocalModelEngineOverridePersistor().current

    init(duckAiNativeStorageHandler: DuckAiNativeStorageHandling? = nil,
         aiChatBonusMessageLog: AIChatBonusMessageLog? = nil,
         featureFlagger: FeatureFlagger? = nil,
         tabManager: TabManager? = nil,
         aiChatLocalModel: AIChatLocalModelDependencies? = nil) {
        self.duckAiNativeStorageHandler = duckAiNativeStorageHandler
        self.aiChatBonusMessageLog = aiChatBonusMessageLog
        self.featureFlagger = featureFlagger
        self.tabManager = tabManager
        self.aiChatLocalModel = aiChatLocalModel
    }

    var body: some View {
        List {
            AIChatStorageServerSection(duckAiNativeStorageHandler: duckAiNativeStorageHandler)

#if DEBUG || ALPHA
            Section(header: Text(verbatim: "Footer Messages")) {
                NavigationLink(destination: AIChatInputFooterDebugView(duckAiNativeStorageHandler: duckAiNativeStorageHandler)) {
                    Text(verbatim: "Native Input Footer Messages")
                }
                NavigationLink(destination: AIChatUsageWarningsDebugView(duckAiNativeStorageHandler: duckAiNativeStorageHandler)) {
                    Text(verbatim: "Duck.ai Usage Warnings")
                }
                .accessibilityIdentifier("Debug.AIChat.UsageWarnings")
            }

            Section(header: Text(verbatim: "Boost Offer")) {
                NavigationLink(destination: AIChatBoostOfferDebugView(featureFlagger: featureFlagger, messageLog: aiChatBonusMessageLog)) {
                    Text(verbatim: "Duck.ai Boost Offer")
                }
            }
            if let tabManager {
                Section(header: Text(verbatim: "Browser Tools")) {
                    NavigationLink(destination: BrowserToolsDebugView(tabManager: tabManager)) {
                        Text(verbatim: "Browser Tools")
                    }
                }
            }
#endif

            if let aiChatLocalModel {
                // Shows the prompt without needing a Duck.ai page that asks for access.
                Section(header: Text(verbatim: "Local Model")) {
                    // Back to a device that never set up local summaries. With the automatic opt-in flag on, the settings change
                    // runs it again straight away; with it off, the pop-up shows again whichever engine is active.
                    Button {
                        aiChatLocalModel.service.resetLocalSummaries()
                    } label: {
                        Text(verbatim: "Reset Local Summaries Opt-In")
                    }
                    // The active engine's pop-up, Turn On or Install, and nothing once that engine is set up.
                    Button {
                        showLocalModelAccessPrompt(aiChatLocalModel)
                    } label: {
                        Text(verbatim: "Show Local Model Access Pop-Up")
                    }
                    // The downloaded model stays when switching away, so switching back is instant.
                    Picker(selection: localModelEngineBinding) {
                        ForEach(LocalModelEngineOverride.allCases, id: \.self) { engine in
                            Text(verbatim: engine.title).tag(engine)
                        }
                    } label: {
                        Text(verbatim: "On-Device Model Engine")
                    }
                    Button(role: .destructive) {
                        aiChatLocalModel.service.uninstallDownloadableModel()
                    } label: {
                        Text(verbatim: "Delete Downloaded Model")
                    }
                }
            }

            Section(header: Text(verbatim: "Message Policy Hostname"),
                    footer: Text(verbatim: "Stored Hostname: \(viewModel.enteredHostname)")) {
                NavigationLink(destination: AIChatDebugHostnameEntryView(viewModel: viewModel)) {
                    Text("Message policy hostname")
                }
            }
            
            Section(header: Text(verbatim: "Custom URLs"),
                    footer: Text("Custom URL: \(viewModel.customURL.isEmpty ? "Default" : viewModel.customURL)")) {
                NavigationLink(destination: AIChatDebugURLEntryView(viewModel: viewModel)) {
                    Text("Set Custom AI Chat URL")
                }
                Button("Reset Custom URL") {
                    viewModel.resetCustomURL()
                }
                .foregroundColor(.red)
            }

            Section(header: Text("Contextual Session Timer"),
                    footer: Text(viewModel.sessionTimerDescription)) {
                ForEach(viewModel.sessionTimerPresets, id: \.seconds) { preset in
                    Button {
                        viewModel.setSessionTimer(seconds: preset.seconds)
                    } label: {
                        HStack {
                            Text(preset.label)
                            Spacer()
                            if viewModel.contextualSessionTimerSeconds == preset.seconds {
                                Image(systemName: "checkmark")
                            }
                        }
                    }
                    .foregroundColor(.primary)
                }

                NavigationLink(destination: AIChatDebugSessionTimerEntryView(viewModel: viewModel)) {
                    HStack {
                        Text("Custom Duration")
                        Spacer()
                        if let seconds = viewModel.contextualSessionTimerSeconds,
                           !viewModel.sessionTimerPresets.contains(where: { $0.seconds == seconds }) {
                            Text("\(seconds)s")
                                .foregroundColor(.secondary)
                        }
                    }
                }

                Button("Reset to Default") {
                    viewModel.resetSessionTimer()
                }
                .foregroundColor(.red)
            }
        }
        .navigationTitle("AI Chat")
    }

    private var localModelEngineBinding: Binding<LocalModelEngineOverride> {
        Binding(get: { localModelEngine },
                set: { engine in
                    localModelEngine = engine
                    LocalModelEngineOverridePersistor().current = engine
                })
    }

    private func showLocalModelAccessPrompt(_ localModel: AIChatLocalModelDependencies) {
        Task { @MainActor in
            let window = UIApplication.shared.firstKeyWindow
            _ = try? await localModel.service.requestAccess { request in
                await localModel.accessPrompt.ask(in: window, request: request)
            }
        }
    }
}

private final class AIChatDebugViewModel: ObservableObject {
    private var debugSettings = AIChatDebugSettings()

    struct SessionTimerPreset {
        let label: String
        let seconds: Int
    }

    let sessionTimerPresets = [
        SessionTimerPreset(label: "30 seconds", seconds: 30),
        SessionTimerPreset(label: "1 minute", seconds: 60),
        SessionTimerPreset(label: "5 minutes", seconds: 300),
        SessionTimerPreset(label: "10 minutes", seconds: 600)
    ]

    @Published var enteredHostname: String {
        didSet {
            debugSettings.messagePolicyHostname = enteredHostname
        }
    }

    @Published var customURL: String {
        didSet {
            debugSettings.customURL = customURL.isEmpty ? nil : customURL
            if customURL.isEmpty {
                enteredHostname = ""
            } else if let url = URL(string: customURL), let host = url.host {
                enteredHostname = host
            }
        }
    }

    @Published var contextualSessionTimerSeconds: Int? {
        didSet {
            debugSettings.contextualSessionTimerSeconds = contextualSessionTimerSeconds
        }
    }

    var sessionTimerDescription: String {
        if let seconds = contextualSessionTimerSeconds {
            return "Current: \(seconds) seconds (\(formatDuration(seconds)))"
        } else {
            return "Current: Default (from privacy config)"
        }
    }

    init() {
        self.enteredHostname = debugSettings.messagePolicyHostname ?? ""
        self.customURL = debugSettings.customURL ?? ""
        self.contextualSessionTimerSeconds = debugSettings.contextualSessionTimerSeconds
    }

    private func formatDuration(_ seconds: Int) -> String {
        if seconds < 60 {
            return "\(seconds)s"
        } else if seconds < 3600 {
            let minutes = seconds / 60
            return "\(minutes)m"
        } else {
            let hours = seconds / 3600
            let minutes = (seconds % 3600) / 60
            return minutes > 0 ? "\(hours)h \(minutes)m" : "\(hours)h"
        }
    }

    func resetHostname() {
        enteredHostname = ""
    }

    func resetCustomURL() {
        customURL = ""
    }

    func resetAll() {
        debugSettings.reset()
        enteredHostname = ""
        customURL = ""
    }

    func setSessionTimer(seconds: Int) {
        contextualSessionTimerSeconds = seconds
    }

    func resetSessionTimer() {
        contextualSessionTimerSeconds = nil
    }
}

private struct AIChatDebugHostnameEntryView: View {
    @ObservedObject var viewModel: AIChatDebugViewModel
    @State private var policyHostname: String = ""
    @Environment(\.presentationMode) var presentationMode

    var body: some View {
        Form {
            Section {
                TextField("Hostname", text: $policyHostname)
                    .autocorrectionDisabled(true)
                    .textInputAutocapitalization(.never)
            }
            Button {
                viewModel.enteredHostname = policyHostname
                presentationMode.wrappedValue.dismiss()
            } label: {
                Text("Confirm")
            }

            Button {
                viewModel.resetHostname()
                policyHostname = ""
                presentationMode.wrappedValue.dismiss()
            } label: {
                Text("Reset")
            }
        }
        .navigationTitle("Edit Hostname")
        .onAppear {
            policyHostname = viewModel.enteredHostname
        }
    }
}

private struct AIChatDebugURLEntryView: View {
    @ObservedObject var viewModel: AIChatDebugViewModel
    @State private var customURLText: String = ""
    @Environment(\.presentationMode) var presentationMode

    var body: some View {
        Form {
            Section(header: Text(verbatim: "Custom AI Chat URL")) {
                TextField("https://duck.ai", text: $customURLText)
                    .autocorrectionDisabled(true)
                    .textInputAutocapitalization(.never)
                    .keyboardType(.URL)
            }

            Section {
                Button {
                    if isValidURL(customURLText) {
                        viewModel.customURL = customURLText
                        presentationMode.wrappedValue.dismiss()
                    }
                } label: {
                    Text(verbatim: "Save")
                }
                .disabled(!isValidURL(customURLText))

                Button {
                    viewModel.resetCustomURL()
                    customURLText = ""
                    presentationMode.wrappedValue.dismiss()
                } label: {
                    Text(verbatim: "Reset to Default")
                }
                .foregroundColor(.red)
            }
        }
        .navigationTitle("Custom AI Chat URL")
        .onAppear {
            customURLText = viewModel.customURL
        }
    }

    private func isValidURL(_ string: String) -> Bool {
        if string.isEmpty { return true }
        return URL(string: string) != nil && (string.hasPrefix("http://") || string.hasPrefix("https://"))
    }
}

private struct AIChatDebugSessionTimerEntryView: View {
    @ObservedObject var viewModel: AIChatDebugViewModel
    @State private var secondsText: String = ""
    @Environment(\.presentationMode) var presentationMode

    var body: some View {
        Form {
            Section(header: Text("Custom Session Timer Duration"),
                    footer: Text("Enter duration in seconds. Examples: 30, 60, 300")) {
                TextField("Seconds", text: $secondsText)
                    .keyboardType(.numberPad)
            }

            Section {
                Button {
                    if let seconds = Int(secondsText), seconds > 0 {
                        viewModel.setSessionTimer(seconds: seconds)
                        presentationMode.wrappedValue.dismiss()
                    }
                } label: {
                    Text("Save")
                }
                .disabled(Int(secondsText) == nil || Int(secondsText)! <= 0)

                Button {
                    viewModel.resetSessionTimer()
                    secondsText = ""
                    presentationMode.wrappedValue.dismiss()
                } label: {
                    Text("Reset to Default")
                }
                .foregroundColor(.red)
            }
        }
        .navigationTitle("Custom Timer Duration")
        .onAppear {
            if let seconds = viewModel.contextualSessionTimerSeconds {
                secondsText = "\(seconds)"
            }
        }
    }
}

#if DEBUG || ALPHA
private struct AIChatInputFooterDebugView: View {
    let duckAiNativeStorageHandler: DuckAiNativeStorageHandling?

    var body: some View {
        List {
            AIChatAttachmentPrivacySection(duckAiNativeStorageHandler: duckAiNativeStorageHandler)
            AIChatMultiTabPromotionSection()
            AIChatNewChatHintsSection()
            AIChatTermsOfServiceSection(duckAiNativeStorageHandler: duckAiNativeStorageHandler)
        }
        .navigationTitle(Text(verbatim: "Native Input Footer Messages"))
    }
}

private struct AIChatUsageWarningsDebugView: View {
    let duckAiNativeStorageHandler: DuckAiNativeStorageHandling?

    var body: some View {
        List {
            AIChatUsageWarningsSection(duckAiNativeStorageHandler: duckAiNativeStorageHandler)
        }
        .navigationTitle(Text(verbatim: "Duck.ai Usage Warnings"))
    }
}

private struct AIChatTermsOfServiceSection: View {

    let duckAiNativeStorageHandler: DuckAiNativeStorageHandling?

    @State private var status: String?

    private var defaultFooter: String {
        "Resetting native acceptance brings the native input's disclaimer back. The web app keeps its own "
        + "acceptance in \(DuckAiNativeStorageConsent.termsOfServiceEntryKey): clear it to see the web card again. "
        + "With duckAITermsOfServiceRecordRestore on, the app writes it back at load: reset native acceptance first. "
        + "While any chat exists, both come back on the next launch: delete all chats first. "
        + "Needs the duckAINativeTermsOfService flag on."
    }

    var body: some View {
        Section(header: Text(verbatim: "Duck.ai Terms of Service"),
                footer: Text(verbatim: status ?? defaultFooter)) {
            Button {
                let store = DuckAiTermsOfServiceStore()
                store.resetForDebugging()
                status = "Native acceptance cleared (accepted: \(store.hasAccepted))."
            } label: {
                Text(verbatim: "Reset native acceptance")
            }
            .foregroundColor(.red)

            Button {
                clearWebAcceptance()
            } label: {
                Text(verbatim: "Clear web acceptance (\(DuckAiNativeStorageConsent.termsOfServiceEntryKey))")
            }
            .foregroundColor(.red)
        }
    }

    private func clearWebAcceptance() {
        let key = DuckAiNativeStorageConsent.termsOfServiceEntryKey
        guard let duckAiNativeStorageHandler else {
            status = "Native storage is unavailable, so the web app keeps \(key) in its own storage."
            return
        }
        do {
            try duckAiNativeStorageHandler.deleteEntry(key: key)
            status = "Removed \(key) from Duck.ai native storage. Reload duck.ai: it reads the value once, at load."
            Logger.aiChat.debug("[TermsOfService] Debug removed \(key, privacy: .public) from native storage")
        } catch {
            status = "Failed to remove \(key): \(error)"
        }
    }
}

// Matches the `debugOverride` gate in DuckAiUsageLimitsStore — Release must not carry the override.
private struct AIChatUsageWarningsSection: View {

    let duckAiNativeStorageHandler: DuckAiNativeStorageHandling?

    @State private var status: String?
    @State private var lastSeededCase: DuckAiUsageSnapshotSeed?

    private var defaultFooter: String {
        "Writes a synthetic snapshot to the reserved `usageLimits` entry — the same one the web app "
        + "writes — so the real read path drives the footer. Needs the utiDuckAIWarnings flag on. "
        + "\"Try for free\" vs \"Subscribe\" is not seeded: it follows the account's trial eligibility."
    }

    var body: some View {
        Section(header: Text(verbatim: "Duck.ai Usage Warnings — Free"),
                footer: Text(verbatim: status ?? defaultFooter)
                    .accessibilityIdentifier("Debug.DuckAI.UsageWarnings.Status")) {
            seedButtons(DuckAiUsageSnapshotSeed.freeSeeds)
        }

        Section(header: Text(verbatim: "Duck.ai Usage Warnings — Paid")) {
            seedButtons(DuckAiUsageSnapshotSeed.paidSeeds)
        }

        Section {
            Button {
                guard let lastSeededCase else {
                    status = "Pick a case first."
                    return
                }
                seed(lastSeededCase)
            } label: {
                Text(verbatim: "Re-seed the last case (simulates a republish)")
            }
            .foregroundColor(.primary)

            Button {
                clearDismissals()
            } label: {
                Text(verbatim: "Reset footer messages")
            }
            .foregroundColor(.primary)

            Button {
                clear()
            } label: {
                Text(verbatim: "Clear snapshot")
            }
            .foregroundColor(.red)
        }
    }

    private func seedButtons(_ seeds: [DuckAiUsageSnapshotSeed]) -> some View {
        ForEach(seeds, id: \.rawValue) { seed in
            Button {
                self.seed(seed)
            } label: {
                VStack(alignment: .leading, spacing: 2) {
                    Text(verbatim: seed.displayName)
                    Text(verbatim: seed.expectation)
                        .font(.footnote)
                        .foregroundColor(.secondary)
                }
            }
            .foregroundColor(.primary)
            .accessibilityIdentifier("Debug.DuckAI.UsageWarnings.Seed.\(seed.rawValue)")
        }
    }

    /// Model ids come from the live list so the switch CTAs offer something selectable.
    private func seed(_ seed: DuckAiUsageSnapshotSeed) {
        lastSeededCase = seed
        status = "Seeding \(seed.displayName)…"

        Task { @MainActor in
            let selectedModelId = AIChatPreferencesPersistor().selectedModelId
            let switchTargets = await accessibleModelIds().filter { $0 != selectedModelId }
            let json = seed.entryValue(switchTargets: switchTargets, selectedModelId: selectedModelId)

            DuckAiUsageLimitsStore.debugOverride = DuckAiUsageSnapshot.make(entryValue: json, now: Date())

            guard let duckAiNativeStorageHandler else {
                status = "Override set; native storage unavailable so nothing was written to it."
                return
            }
            do {
                try duckAiNativeStorageHandler.putEntry(key: DuckAiNativeStorageReservedEntryKeys.usageLimits.rawValue,
                                                        value: json)
                status = "Seeded \(seed.displayName). Expect: \(seed.expectation)"
                    + (switchTargets.isEmpty ? " (no model list, so any switch button is hidden)" : "")
                Logger.duckAIUsageWarnings.debug("[UsageWarnings] debug seeded usageLimits=\(json, privacy: .public)")
            } catch {
                status = "Failed to seed: \(error)"
                Logger.duckAIUsageWarnings.error("[UsageWarnings] debug seed failed: \(error.localizedDescription, privacy: .public)")
            }
        }
    }

    /// Resolved against the free tier: every account can select those, so a seed is never refused.
    private func accessibleModelIds() async -> [String] {
        do {
            let response = try await AIChatModelsService().fetchModels()
            return response.models
                .map { AIChatModel(remoteModel: $0, userTier: .free) }
                .filter(\.entityHasAccess)
                .map(\.id)
        } catch {
            Logger.duckAIUsageWarnings.error("[UsageWarnings] debug seed models fetch failed: \(error.localizedDescription, privacy: .public)")
            return []
        }
    }

    /// Resets usage dismissals and the attachment disclosure shown flag.
    private func clearDismissals() {
        let store = DuckAiUsageWarningDismissalStore()
        DuckAiUsageWindow.allCases.forEach { store.setDismissal(nil, for: $0) }
        store.setActedSnapshot(nil)
        DuckAiHighUsageNoticeDismissalStore().clearDismissals()
        if DevicePlatform.isIphone {
            UTIAttachmentPrivacyNoticeDisplayStore().reset()
        } else {
            AttachmentPrivacyDisclosure(webKeySource: duckAiNativeStorageHandler, isEnabled: { true }).reset()
        }
        status = "Dismissals and attachment disclosure reset."
    }

    private func clear() {
        DuckAiUsageLimitsStore.debugOverride = nil
        lastSeededCase = nil
        do {
            try duckAiNativeStorageHandler?.deleteEntry(key: DuckAiNativeStorageReservedEntryKeys.usageLimits.rawValue)
            status = "Snapshot cleared."
            Logger.duckAIUsageWarnings.debug("[UsageWarnings] debug cleared usageLimits")
        } catch {
            status = "Failed to clear: \(error)"
        }
    }
}
#endif

private struct AIChatStorageServerSection: View {
    let duckAiNativeStorageHandler: DuckAiNativeStorageHandling?
    @ObservedObject private var serverState = StorageServerState.shared

    var body: some View {
        Section(header: Text(verbatim: "Native Storage Server")) {
            if serverState.isRunning {
                VStack(alignment: .leading, spacing: 8) {
                    Text(verbatim: "Server running")
                        .foregroundColor(.green)
                    if let ip = serverState.localIPAddress {
                        Text(verbatim: "http://\(ip):8473")
                            .font(.system(.body, design: .monospaced))
                            .textSelection(.enabled)
                    }
                }
                Button {
                    serverState.stop()
                } label: {
                    Text(verbatim: "Stop Server")
                }
                .foregroundColor(.red)
            } else {
                if let error = serverState.errorMessage {
                    Text(error).foregroundColor(.red).font(.caption)
                }
                Button {
                    serverState.start(handler: duckAiNativeStorageHandler)
                } label: {
                    Text(verbatim: "Start Server")
                }
            }
        }
    }
}

/// Owns the native-storage debug server for the app session.
@MainActor
private final class StorageServerState: ObservableObject {
    /// Deliberate singleton: keeps the server alive across the debug view's lifecycle.
    /// A DI-based owner would mean threading this through production code, which isn't
    /// warranted for debug-only tooling.
    static let shared = StorageServerState()

    @Published var errorMessage: String?
    @Published var localIPAddress: String?

    var isRunning: Bool { server != nil }

    @Published private var server: DuckAiStorageDebugServer?

    private init() {}

    func start(handler: DuckAiNativeStorageHandling?) {
        guard let handler else {
            errorMessage = "Native storage is not available (feature flag may be disabled)"
            return
        }

        do {
            let server = DuckAiStorageDebugServer(storageHandler: handler)
            server.stateDidChange = { [weak self] state in
                DispatchQueue.main.async {
                    self?.handleStateChange(state)
                }
            }
            try server.start()
            self.server = server
            self.errorMessage = nil
            self.localIPAddress = DebugServerNetworkInterface.wiFiAddress()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func handleStateChange(_ state: ServerState) {
        switch state {
        case .failed(let message):
            errorMessage = message
            server = nil
            localIPAddress = nil
        default:
            break
        }
    }

    func stop() {
        server?.stop()
        server = nil
        localIPAddress = nil
    }
}

#Preview {
    AIChatDebugView()
}

#if DEBUG || ALPHA
private struct AIChatMultiTabPromotionSection: View {
    @State private var status = ""
    @State private var displayCount = 0
    private let displayStore = UTIMultiTabPromotionDisplayStore()

    var body: some View {
        Section {
            Button {
                AIChatContextualAttachMoreTabsFeature.resetDrawerPromoForDebugging()
                displayCount = displayStore.displayCount
                status = "Promotion reset. Open a new input in Duck.ai mode to see it again."
            } label: {
                Text(verbatim: "Reset promotion")
            }
            Text(verbatim: "Current display count: \(displayCount)")
                .onAppear {
                    displayCount = displayStore.displayCount
                }
            if !status.isEmpty { Text(verbatim: status) }
        } header: {
            Text(verbatim: "Chat across multiple tabs")
        } footer: {
            Text(verbatim: "Clears the display count, dismissal, and feature usage. The feature flag and promotion dates still apply.")
        }
    }
}

private struct AIChatNewChatHintsSection: View {
    @State private var ignoredChats = 0
    private let capStore = NewChatHintsCapStore()

    var body: some View {
        Section {
            Button {
                capStore.reset()
                ignoredChats = capStore.ignoredChats
            } label: {
                Text(verbatim: "Reset hints cap")
            }
            Text(verbatim: "Ignored new chats: \(ignoredChats) of \(NewChatHintsCapStore.hideAfterIgnoredChats)")
                .onAppear {
                    ignoredChats = capStore.ignoredChats
                }
        } header: {
            Text(verbatim: "New chat hints")
        } footer: {
            Text(verbatim: "Hints stop after this many new chats where a prompt was sent without tapping one. Resetting brings them back.")
        }
    }
}

private struct AIChatAttachmentPrivacySection: View {
    let duckAiNativeStorageHandler: DuckAiNativeStorageHandling?
    @State private var status = ""

    var body: some View {
        Section {
            Button {
                if DevicePlatform.isIphone {
                    UTIAttachmentPrivacyNoticeDisplayStore().reset()
                } else {
                    AttachmentPrivacyDisclosure(webKeySource: duckAiNativeStorageHandler, isEnabled: { true }).reset()
                }
                status = "Attachment disclosure reset. It shows on the next image or file attachment."
            } label: {
                Text(verbatim: "Reset attachment disclosure")
            }
            if !status.isEmpty { Text(verbatim: status) }
        } header: {
            Text(verbatim: DevicePlatform.isIphone ? "Attachment disclosure" : "iPad attachment disclosure")
        } footer: {
            Text(verbatim: "Resets the attachment disclosure so it shows once more, in any tab.")
        }
    }
}
#endif
