//
//  AIChatDebugMenu.swift
//
//  Copyright © 2024 DuckDuckGo. All rights reserved.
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
import AIChatDebugServer
import DebugServer
import AppKit
import AppKitExtensions
import ConcurrencyExtensions
import DataBrokerProtection_macOS
import os.log
import Persistence

final class AIChatDebugMenu: NSMenu {
    private var storage = DefaultAIChatPreferencesStorage()
    private let customURLLabelMenuItem = NSMenuItem(title: "")
    private let debugStorage: any KeyedStoring<AIChatDebugURLSettings>

    private var storageDebugServer: DuckAiStorageDebugServer?
    @MainActor
    private var attachmentPrivacyDisclosure: AttachmentPrivacyDisclosure {
        AttachmentPrivacyDisclosure(
            store: NSApp.delegateTyped.attachmentPrivacyDisclosureStore,
            webKeySource: NSApp.delegateTyped.duckAiNativeStorageHandler
        )
    }

    private lazy var attachmentPrivacyMenuItem = NSMenuItem(
        title: "",
        action: #selector(resetAttachmentPrivacyDisclosure),
        target: self
    )

    /// Stands in for the web app until the front end writes this itself.
    private lazy var attachmentPrivacyWebFlagMenuItem = NSMenuItem(
        title: "Set Duck.ai's Attachment Privacy Flag",
        action: #selector(setAttachmentPrivacyWebFlag),
        target: self
    )

    private lazy var storageServerMenuItem = NSMenuItem(
        title: "Start Storage Server",
        action: #selector(toggleStorageServer),
        target: self
    )

    init(debugStorage: (any KeyedStoring<AIChatDebugURLSettings>)? = nil) {
        self.debugStorage = if let debugStorage { debugStorage } else { UserDefaults.standard.keyedStoring() }
        super.init(title: "")

        buildItems {
            NSMenuItem(title: "Web Communication") {
                NSMenuItem(title: "Set Custom URL", action: #selector(setCustomURL))
                    .targetting(self)
                NSMenuItem(title: "Reset Custom URL", action: #selector(resetCustomURL))
                    .targetting(self)
                customURLLabelMenuItem
            }

            NSMenuItem.separator()

            NSMenuItem(title: "Reset Toggle Animation", action: #selector(resetToggleAnimation))
                .targetting(self)

            NSMenuItem.separator()

            usageWarningsMenuItem

            NSMenuItem.separator()

            attachmentPrivacyMenuItem

            attachmentPrivacyWebFlagMenuItem

            NSMenuItem.separator()

            NSMenuItem(title: "Terms of Service") {
                NSMenuItem(title: "Reset Native Acceptance", action: #selector(resetNativeTermsOfServiceAcceptance))
                    .targetting(self)
                NSMenuItem(title: "Clear Web Acceptance (reload Duck.ai)", action: #selector(clearWebTermsOfServiceAcceptance))
                    .targetting(self)
            }

            NSMenuItem.separator()

            NSMenuItem(title: "Reset Launcher Promo", action: #selector(resetLauncherPromo))
                .targetting(self)

            NSMenuItem(title: "Reset Prompt Suggestions Chat Limit", action: #selector(resetPromptSuggestionsChatLimit))
                .targetting(self)

            NSMenuItem(title: "Reset Local Summaries Opt-In", action: #selector(resetLocalSummaries))
                .targetting(self)

            NSMenuItem(title: "Show Local Model Access Pop-Up", action: #selector(showLocalModelAccessPrompt))
                .targetting(self)

            NSMenuItem(title: "On-Device Model Engine")
                .submenu(LocalModelEngineDebugMenu())

            NSMenuItem(title: "Delete Downloaded Model", action: #selector(deleteDownloadedModel))
                .targetting(self)

            NSMenuItem.separator()

            NSMenuItem(title: "Open Skills Folder", action: #selector(openSkillsFolder))
                .targetting(self)

            NSMenuItem.separator()

            NSMenuItem(title: "Boost Offer")
                .submenu(AIChatBoostOfferDebugMenu())

            NSMenuItem.separator()

            storageServerMenuItem

#if DEBUG || REVIEW
            NSMenuItem.separator()

            NSMenuItem(title: "Browser Tools Panel", action: #selector(showBrowserToolsPanel))
                .targetting(self)

            NSMenuItem(title: "Scheduled Tasks")
                .submenu(NSMenu(items: [
                    NSMenuItem(title: "Add Sample Price Watch", action: #selector(addSampleScheduledTask)).targetting(self),
                    NSMenuItem(title: "Add Sample Prompt Job", action: #selector(addSamplePromptJob)).targetting(self),
                    NSMenuItem(title: "Run Due Jobs Now", action: #selector(runDueScheduledTasks)).targetting(self),
                    NSMenuItem(title: "Print Run Log", action: #selector(printScheduledTasksRunLog)).targetting(self)
                ]))
#endif
        }
    }

#if DEBUG || REVIEW

    // MARK: - Browser Tools

    /// Opens the sidebar on the current tab with the browser tools panel in place of the chat.
    /// Closing the sidebar brings the chat back next time; there is no persisted mode.
    @MainActor
    @objc private func showBrowserToolsPanel() {
        let coordinator = NSApp.delegateTyped.windowControllersManager
            .lastKeyMainWindowController?.mainViewController.aiChatCoordinator as? AIChatCoordinator
        coordinator?.showBrowserToolsDebugPanel()
    }

    // MARK: - Scheduled tasks

    @MainActor
    @objc private func addSampleScheduledTask() {
        let service = NSApp.delegateTyped.aiChatBrowserToolsService.scheduledTasks
        let sample = NewScheduledTask(kind: .priceWatch, title: "Sample price watch", url: "https://example.com", targetPrice: 100, intervalMinutes: 15)
        Task { @MainActor in
            switch await service.add(sample) {
            case .success(let task): self.showScheduledTasksAlert("Added \(task.id)")
            case .failure(let error): self.showScheduledTasksAlert("Could not add the job: \(error)")
            }
        }
    }

    @MainActor
    @objc private func addSamplePromptJob() {
        let service = NSApp.delegateTyped.aiChatBrowserToolsService.scheduledTasks
        let sample = NewScheduledTask(kind: .prompt, title: "Sample prompt job", prompt: "Give me a one-line fun fact.", intervalMinutes: 15)
        Task { @MainActor in
            switch await service.add(sample) {
            case .success(let task): self.showScheduledTasksAlert("Added \(task.id)")
            case .failure(let error): self.showScheduledTasksAlert("Could not add the job: \(error)")
            }
        }
    }

    @MainActor
    @objc private func runDueScheduledTasks() {
        let service = NSApp.delegateTyped.aiChatBrowserToolsService.scheduledTasks
        Task { @MainActor in
            let tasks = await service.send(debug: .runDue)?.tasks ?? []
            self.showScheduledTasksAlert("Ran due jobs. \(tasks.count) job(s) in the store.")
        }
    }

    @MainActor
    @objc private func printScheduledTasksRunLog() {
        let service = NSApp.delegateTyped.aiChatBrowserToolsService.scheduledTasks
        Task { @MainActor in
            let log = await service.send(debug: .runLog)?.runLog ?? []
            let formatter = ISO8601DateFormatter()
            let text = log.suffix(20).map { entry in
                "\(formatter.string(from: entry.actualAt)) [\(entry.reason)] planned \(entry.plannedAt.map(formatter.string(from:)) ?? "-") \(entry.outcome.rawValue): \(entry.summary)"
            }.joined(separator: "\n")
            Logger.aiChat.info("Scheduled tasks run log:\n\(text, privacy: .public)")
            self.showScheduledTasksAlert(text.isEmpty ? "Run log is empty." : text)
        }
    }

    @MainActor
    private func showScheduledTasksAlert(_ text: String) {
        let alert = NSAlert()
        alert.messageText = "Scheduled Tasks"
        alert.informativeText = text
        alert.runModal()
    }

#endif

    // MARK: - Duck.ai Usage Warnings

    /// Seeds the same entry the web app writes, so the real read path drives the message.
    private var usageWarningsMenuItem: NSMenuItem {
        let item = NSMenuItem(title: "Duck.ai Usage Warnings")
        let submenu = NSMenu()

        submenu.addItem(sectionHeader("Free"))
        addSeeds(DuckAiUsageSnapshotSeed.freeSeeds, to: submenu)
        submenu.addItem(.separator())
        submenu.addItem(sectionHeader("Paid"))
        addSeeds(DuckAiUsageSnapshotSeed.paidSeeds, to: submenu)
        submenu.addItem(.separator())

        submenu.addItem(menuItem(title: "Clear usage snapshot", action: #selector(clearUsageSnapshot)))
        submenu.addItem(menuItem(title: "Clear dismissals", action: #selector(clearUsageDismissals)))

        item.submenu = submenu
        return item
    }

    private func addSeeds(_ seeds: [DuckAiUsageSnapshotSeed], to menu: NSMenu) {
        for seed in seeds {
            let item = menuItem(title: seed.displayName, action: #selector(seedUsageSnapshot(_:)))
            item.representedObject = seed.rawValue
            item.toolTip = seed.expectation
            menu.addItem(item)
        }
    }

    @objc private func resetLauncherPromo() {
        DuckAiLauncherPromo.resetOutcome(in: NSApp.delegateTyped.keyValueStore)
    }

    @MainActor
    @objc private func resetPromptSuggestionsChatLimit() {
        NSApp.delegateTyped.aiChatPromptSuggestionsProvider.resetLatch()
    }

    /// Back to a Mac that never set up local summaries, so the pop-up shows again whichever engine is active.
    @MainActor
    @objc private func resetLocalSummaries() {
        let service = NSApp.delegateTyped.localModelService
        service.optOut()
        service.uninstallDownloadableModel()
    }

    /// Runs `requestAIChatLocalModelAccess` the way Duck.ai would, until Duck.ai sends it. It shows the
    /// active engine's pop-up, Connect or Install, and nothing once that engine is set up.
    @MainActor
    @objc private func showLocalModelAccessPrompt() {
        let service = NSApp.delegateTyped.localModelService
        let prompt = NSApp.delegateTyped.localModelAccessPrompt
        let webView = NSApp.delegateTyped.windowControllersManager.lastKeyMainWindowController?
            .mainViewController.tabCollectionViewModel.selectedTabViewModel?.tab.webView
        Task { @MainActor in
            _ = try? await service.requestAccess { request in
                await prompt.ask(from: webView, request: request)
            }
        }
    }

    @MainActor
    @objc private func deleteDownloadedModel() {
        NSApp.delegateTyped.localModelService.uninstallDownloadableModel()
    }

    // MARK: - Skills

    /// The user's skills are read only while `aiChatSidebarSkills` is on, but the folder opens either way.
    @MainActor
    @objc private func openSkillsFolder() {
        let folder = NSApp.delegateTyped.aiChatSkillStore.userFolder
        do {
            try folder.createIfNeeded()
        } catch {
            Logger.aiChat.error("Can't create the skills folder: \(error.localizedDescription, privacy: .public)")
            return
        }
        NSWorkspace.shared.activateFileViewerSelecting([folder.root])
    }

    // MARK: - Terms of Service

    /// While any chat exists, both acceptances come back on the next launch: delete all chats first.
    @objc private func resetNativeTermsOfServiceAcceptance() {
        DuckAiTermsOfServiceStore().resetForDebugging()
    }

    @MainActor
    @objc private func clearWebTermsOfServiceAcceptance() {
        try? NSApp.delegateTyped.duckAiNativeStorageHandler?.deleteEntry(key: DuckAiNativeStorageConsent.termsOfServiceEntryKey)
    }

    // MARK: - Attachment privacy disclosure

    @MainActor
    @objc private func resetAttachmentPrivacyDisclosure() {
        attachmentPrivacyDisclosure.reset()
        updateAttachmentPrivacyMenuItemTitle()
    }

    @MainActor
    @objc private func setAttachmentPrivacyWebFlag() {
        try? NSApp.delegateTyped.duckAiNativeStorageHandler?.putEntry(key: AttachmentPrivacyDisclosure.webEntryKey,
                                                                      value: true)
    }

    @MainActor
    private func updateAttachmentPrivacyMenuItemTitle() {
        attachmentPrivacyMenuItem.title = "Reset Attachment Privacy Disclosure "
            + (attachmentPrivacyDisclosure.hasShown ? "(shown)" : "(not shown)")
    }

    private func sectionHeader(_ title: String) -> NSMenuItem {
        let item = NSMenuItem(title: title)
        item.isEnabled = false
        return item
    }

    private func menuItem(title: String, action: Selector) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
        item.target = self
        return item
    }

    @objc private func seedUsageSnapshot(_ sender: NSMenuItem) {
        guard let rawValue = sender.representedObject as? String,
              let seed = DuckAiUsageSnapshotSeed(rawValue: rawValue) else { return }

        writeUsageSnapshot(seed)
    }

    @objc private func clearUsageSnapshot() {
        guard let handler = storageHandlerOrAlert() else { return }
        try? handler.deleteEntry(key: DuckAiNativeStorageReservedEntryKeys.usageLimits.rawValue)
    }

    /// Brings back a message dismissed with its close button, and one whose CTA has been run.
    @objc private func clearUsageDismissals() {
        let store = DuckAiUsageWarningDismissalStore()
        DuckAiUsageWindow.allCases.forEach { store.setDismissal(nil, for: $0) }
        store.setActedSnapshot(nil)
    }

    private func writeUsageSnapshot(_ seed: DuckAiUsageSnapshotSeed) {
        guard let handler = storageHandlerOrAlert() else { return }

        guard NSApp.delegateTyped.featureFlagger.isFeatureOn(.aiChatUsageWarnings) else {
            showAlert("The usage-warnings flag is off",
                      "Turn on aiChatUsageWarnings in Debug → Feature Flags. The snapshot was not written.")
            return
        }

        // From the live model list, so the switch CTAs offer something the picker can select.
        Task { @MainActor in
            let models = await accessibleModelIds()
            let selectedModelId = NSApp.delegateTyped.aiChatPreferencesPersistor.selectedModelId
            let targets = models.filter { $0 != selectedModelId }

            do {
                try handler.putEntry(key: DuckAiNativeStorageReservedEntryKeys.usageLimits.rawValue,
                                     value: seed.entryValue(switchTargets: targets, selectedModelId: selectedModelId))
            } catch {
                showAlert("Failed to seed the usage snapshot", error.localizedDescription)
                return
            }

            if targets.isEmpty {
                showAlert("Seeded without model targets",
                          "The models list could not be fetched, so any switch button will be hidden — "
                          + "which is the \"already on the cheapest model\" case. Everything else in the "
                          + "message renders normally.")
            }
        }
    }

    /// Resolved against the free tier: every account can select those, so a seeded switch never
    /// offers a model the picker would refuse.
    private func accessibleModelIds() async -> [String] {
        do {
            let service = AIChatModelsService(accessTokenProvider: NSApp.delegateTyped.subscriptionManager)
            let response = try await service.fetchModels()
            return response.models
                .map { AIChatModel(remoteModel: $0, userTier: .free) }
                .filter(\.entityHasAccess)
                .map(\.id)
        } catch {
            Logger.aiChat.error("Usage-warning seed: models fetch failed: \(error.localizedDescription, privacy: .public)")
            return []
        }
    }

    /// Same alert as the storage server, the other item needing the bridge.
    private func storageHandlerOrAlert() -> DuckAiNativeStorageHandling? {
        guard let handler = NSApp.delegateTyped.duckAiNativeStorageHandler else {
            showAlert("Native storage is not available",
                      "The duckAiNativeStorage feature flag may be disabled.")
            return nil
        }
        return handler
    }

    private func showAlert(_ messageText: String, _ informativeText: String) {
        let alert = NSAlert()
        alert.messageText = messageText
        alert.informativeText = informativeText
        alert.addButton(withTitle: "OK")
        alert.runModal()
    }

    required init(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    // MARK: - Menu State Update

    override func update() {
        updateWebUIMenuItemsState()
        // Main thread only, and the title must be right before the menu draws, so not a Task.
        MainActor.assumeMainThread {
            updateAttachmentPrivacyMenuItemTitle()
        }
    }

    @objc func setCustomURL() {
        showCustomURLAlert { [weak self] value in

            guard let value = value, let url = URL(string: value), url.isValid else { return false }

            self?.debugStorage.customURL = value
            return true
        }
    }

    @objc func resetCustomURL() {
        debugStorage.resetCustomURL()
        updateWebUIMenuItemsState()
    }

    @objc func resetToggleAnimation() {
        UserDefaults.standard.hasInteractedWithSearchDuckAIToggle = false
    }

    @objc func toggleStorageServer() {
        if let server = storageDebugServer {
            server.stop()
            storageDebugServer = nil
            storageServerMenuItem.title = "Start Storage Server"
        } else {
            guard let handler = NSApp.delegateTyped.duckAiNativeStorageHandler else {
                let alert = NSAlert()
                alert.messageText = "Native storage is not available"
                alert.informativeText = "The duckAiNativeStorage feature flag may be disabled."
                alert.addButton(withTitle: "OK")
                alert.runModal()
                return
            }

            do {
                let server = DuckAiStorageDebugServer(storageHandler: handler)
                server.stateDidChange = { [weak self] state in
                    Task { @MainActor in
                        self?.handleStorageServerStateChange(state)
                    }
                }
                try server.start()
                storageDebugServer = server
                storageServerMenuItem.title = "Starting Storage Server…"
            } catch {
                let alert = NSAlert()
                alert.messageText = "Failed to start storage server"
                alert.informativeText = error.localizedDescription
                alert.addButton(withTitle: "OK")
                alert.runModal()
            }
        }
    }

    @MainActor
    private func handleStorageServerStateChange(_ state: ServerState) {
        switch state {
        case .running(let port):
            storageServerMenuItem.title = "Stop Storage Server (localhost:\(port))"
            if let url = URL(string: "http://localhost:\(port)") {
                Application.appDelegate.windowControllersManager.showTab(with: .url(url, source: .ui))
            }
        case .failed(let message):
            storageDebugServer = nil
            storageServerMenuItem.title = "Start Storage Server"
            let alert = NSAlert()
            alert.messageText = "Storage server failed"
            alert.informativeText = message
            alert.addButton(withTitle: "OK")
            alert.runModal()
        default:
            break
        }
    }

    private func updateWebUIMenuItemsState() {
        customURLLabelMenuItem.title = "Custom URL: [\(debugStorage.customURL ?? "")]"
    }

    private func showCustomURLAlert(callback: @escaping (String?) -> Bool) {
        let alert = NSAlert()
        alert.messageText = "Enter URL"
        alert.addButton(withTitle: "Accept")
        alert.addButton(withTitle: "Cancel")

        let inputTextField = NSTextField(frame: NSRect(x: 0, y: 0, width: 200, height: 24))
        alert.accessoryView = inputTextField

        let response = alert.runModal()
        if response == .alertFirstButtonReturn {
            if !callback(inputTextField.stringValue) {
                let invalidAlert = NSAlert()
                invalidAlert.messageText = "Invalid URL"
                invalidAlert.informativeText = "Please enter a valid URL."
                invalidAlert.addButton(withTitle: "OK")
                invalidAlert.runModal()
            }
        } else {
            _ = callback(nil)
        }
    }
}

/// Picks the engine for local summaries on any Mac. The downloaded model stays when switching away.
private final class LocalModelEngineDebugMenu: NSMenu {

    private let persistor = LocalModelEngineOverridePersistor()

    init() {
        super.init(title: "")
        for engineOverride in LocalModelEngineOverride.allCases {
            let item = NSMenuItem(title: engineOverride.title, action: #selector(select(_:)), target: self)
            item.representedObject = engineOverride
            item.withAccessibilityIdentifier("AIChatDebugMenu.localModelEngine.\(engineOverride.rawValue)")
            addItem(item)
        }
    }

    required init(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func update() {
        let current = persistor.current
        for item in items {
            guard let engineOverride = item.representedObject as? LocalModelEngineOverride else { continue }
            item.state = engineOverride == current ? .on : .off
        }
    }

    @objc private func select(_ sender: NSMenuItem) {
        guard let engineOverride = sender.representedObject as? LocalModelEngineOverride else { return }
        persistor.current = engineOverride
        update()
    }
}
