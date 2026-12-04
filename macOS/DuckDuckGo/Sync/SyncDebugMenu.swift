//
//  SyncDebugMenu.swift
//
//  Copyright © 2023 DuckDuckGo. All rights reserved.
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

import AppKitExtensions

import AppKit
import DDGSync
import Persistence
import Bookmarks

final class SyncDebugMenu: NSMenu {

    private let environmentMenu = NSMenu()

    init() {
        super.init(title: "")

        buildItems {
            NSMenuItem(title: "Environment")
                .submenu(environmentMenu)
                .withAccessibilityIdentifier("SyncDebugMenu.environment")

            NSMenuItem(title: "Turn off Sync", action: #selector(turnOffSync), target: self)
                .withAccessibilityIdentifier("SyncDebugMenu.turnOffSync")

            NSMenuItem.separator()
            NSMenuItem(title: "Ensure account_info key", action: #selector(ensureAccountInfoKey), target: self)
                .withAccessibilityIdentifier("SyncDebugMenu.ensureAccountInfoKey")
            NSMenuItem(title: "Validate account_info key", action: #selector(validateAccountInfoKey), target: self)
                .withAccessibilityIdentifier("SyncDebugMenu.validateAccountInfoKey")
            NSMenuItem(title: "Fetch decoded audit log", action: #selector(fetchAuditLogDump), target: self)
                .withAccessibilityIdentifier("SyncDebugMenu.fetchAuditLog")
            NSMenuItem(title: "Schedule background audit poll") {
                let action = #selector(scheduleBackgroundAuditLogPoll(_:))
                NSMenuItem(title: "10 seconds", action: action, target: self, representedObject: 10.0)
                NSMenuItem(title: "30 seconds", action: action, target: self, representedObject: 30.0)
                NSMenuItem(title: "1 minute", action: action, target: self, representedObject: 60.0)
                NSMenuItem(title: "5 minutes", action: action, target: self, representedObject: 300.0)
                NSMenuItem(title: "Custom delay…", action: action, target: self)
            }.withAccessibilityIdentifier("SyncDebugMenu.scheduleBackgroundAuditLogPoll")
            NSMenuItem.separator()

            NSMenuItem(title: "Reset Favicons Fetcher Onboarding Dialog", action: #selector(resetFaviconsFetcherOnboardingDialog), target: self)
            NSMenuItem(title: "Populate Stub objects", action: #selector(createStubsForDebug), target: self)
            NSMenuItem(title: "Show Sync With Another Device (Chat Sync)", action: #selector(showSyncWithAnotherDevicePromo), target: self)
        }
    }

    required init(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func update() {
        populateEnvironmentMenu()
    }

    private func populateEnvironmentMenu() {
        environmentMenu.removeAllItems()

        guard let syncService = NSApp.delegateTyped.syncService else {
            return
        }

        let currentEnvironment = syncService.serverEnvironment
        let anotherEnvironment: ServerEnvironment = syncService.serverEnvironment == .development ? .production : .development

        let statusMenuItem = NSMenuItem(title: "Current: \(currentEnvironment.description)", action: nil, keyEquivalent: "")
        statusMenuItem.isEnabled = false
        environmentMenu.addItem(statusMenuItem.withAccessibilityIdentifier("SyncDebugMenu.currentEnvironment"))

        let toggleMenuItem = NSMenuItem(
            title: "Switch to \(anotherEnvironment.description)",
            action: #selector(switchSyncEnvironment),
            target: self,
            representedObject: anotherEnvironment)
        environmentMenu.addItem(toggleMenuItem.withAccessibilityIdentifier("SyncDebugMenu.switchEnvironment"))
    }

    @objc func switchSyncEnvironment(_ sender: NSMenuItem) {
        let buildType = StandardApplicationBuildType()
        guard buildType.isDebugBuild || buildType.isReviewBuild,
              let syncService = NSApp.delegateTyped.syncService,
              let environment = sender.representedObject as? ServerEnvironment
        else {
            return
        }

        syncService.updateServerEnvironment(environment)
        UserDefaults.standard.set(environment.description, forKey: UserDefaultsWrapper<String>.Key.syncEnvironment.rawValue)
    }

    @objc func createStubsForDebug() {
        let buildType = StandardApplicationBuildType()
        guard buildType.isDebugBuild || buildType.isReviewBuild else { return }
        let db = NSApp.delegateTyped.bookmarkDatabase

        let context = db.db.makeContext(concurrencyType: .privateQueueConcurrencyType)

        context.performAndWait {
            let root = BookmarkUtils.fetchRootFolder(context)!
            let favorites = BookmarkUtils.fetchFavoritesFolders(for: .displayNative(.desktop), in: context)

            let nonStub1 = BookmarkEntity.makeBookmark(title: "Non stub", url: "url", parent: root, context: context)
            nonStub1.addToFavorites(folders: favorites)

            let stub1 = BookmarkEntity.makeBookmark(title: "Stub", url: "", parent: root, context: context)
            stub1.isStub = true
            stub1.addToFavorites(folders: favorites)

            let emptyStub = BookmarkEntity.makeBookmark(title: "", url: "", parent: root, context: context)
            emptyStub.isStub = true
            emptyStub.title = nil
            emptyStub.url = nil
            emptyStub.addToFavorites(folders: favorites)

            let nonStub2 = BookmarkEntity.makeBookmark(title: "Non stub 2", url: "url", parent: root, context: context)
            nonStub2.addToFavorites(folders: favorites)

            let stub2 = BookmarkEntity.makeBookmark(title: "Stub", url: "", parent: root, context: context)
            stub2.isStub = true
            stub2.addToFavorites(folders: favorites)

            let stub3 = BookmarkEntity.makeBookmark(title: "Stub", url: "", parent: root, context: context)
            stub3.isStub = true
            stub3.addToFavorites(folders: favorites)

            let nonStub3 = BookmarkEntity.makeBookmark(title: "Non stub 3", url: "url", parent: root, context: context)
            nonStub3.addToFavorites(folders: favorites)

            try? context.save()
        }
    }

    @MainActor
    @objc func turnOffSync(_ sender: NSMenuItem) {
        if let syncService = NSApp.delegateTyped.syncService, let syncDataProviders = NSApp.delegateTyped.syncDataProviders {
            let syncPreferences = SyncDialogController(
                syncService: syncService,
                syncPausedStateManager: syncDataProviders.syncErrorHandler
            )
            syncPreferences.turnOffSync()
        }
    }

    @MainActor
    @objc func showSyncWithAnotherDevicePromo(_ sender: NSMenuItem) {
        DeviceSyncCoordinator()?.startDeviceSyncFlow(source: .aiChat, completion: nil)
    }

    @objc private func ensureAccountInfoKey() {
        Task { @MainActor [weak self] in
            guard let self, let syncService = NSApp.delegateTyped.syncService else { return }

            do {
                let wrapperCount = try await syncService.ensureAccountInfoKeyForDebug()
                let message: String
                if wrapperCount == 0 {
                    message = "No wrappers were returned."
                } else if wrapperCount == 1 {
                    message = "Ensured 1 wrapper."
                } else {
                    message = "Ensured \(wrapperCount) wrappers."
                }
                await showAlert(title: "Account Info Key Ensured", message: message)
            } catch {
                await showAlert(title: "Unable to Ensure Account Info Key", message: String(reflecting: error))
            }
        }
    }

    @objc private func validateAccountInfoKey() {
        Task { @MainActor [weak self] in
            guard let self, let syncService = NSApp.delegateTyped.syncService else { return }

            do {
                let result = try await syncService.validateAccountInfoKeyForDebug()
                guard result.refreshedKeyID == result.reloadedKeyID else {
                    let message = """
                    Refreshed key ID: \(result.refreshedKeyID)
                    Reloaded key ID: \(result.reloadedKeyID)
                    """
                    await showAlert(title: "Account Info Key Reload Mismatch", message: message)
                    return
                }

                let message = """
                Key ID: \(result.reloadedKeyID)
                Key size: \(result.keySizeInBits) bits
                Cache-first reload: succeeded
                """
                await showAlert(title: "Account Info Key Validated", message: message)
            } catch {
                await showAlert(title: "Unable to Validate Account Info Key", message: String(reflecting: error))
            }
        }
    }

    @objc private func fetchAuditLogDump() {
        Task { @MainActor [weak self] in
            guard let self, let syncService = NSApp.delegateTyped.syncService else { return }
            do {
                let report = try await syncService.auditLogDumpForDebug()
                await showAuditLog(report)
            } catch {
                await showAlert(title: "Unable to Fetch Decoded Audit Log", message: String(reflecting: error))
            }
        }
    }

    @MainActor
    @objc private func scheduleBackgroundAuditLogPoll(_ sender: NSMenuItem) {
        guard let scheduler = NSApp.delegateTyped.auditLogBackgroundScheduler,
              let delay = sender.representedObject as? TimeInterval ?? customBackgroundPollDelay() else { return }
        scheduler.scheduleDebugPoll(after: delay)
        Task {
            await showAlert(title: "Background poll request queued",
                            message: "Earliest start: \(delay) seconds from now. Keep DuckDuckGo running. macOS decides when the poll runs. Normal eligibility rules still apply.")
        }
    }

    @MainActor
    private func customBackgroundPollDelay() -> TimeInterval? {
        let alert = NSAlert()
        alert.messageText = "Background poll delay"
        alert.informativeText = "Enter minutes and seconds."
        alert.addButton(withTitle: "Schedule")
        alert.addButton(withTitle: "Cancel")
        let minutes = NSTextField()
        minutes.placeholderString = "Minutes"
        let seconds = NSTextField()
        seconds.placeholderString = "Seconds"
        let fields = NSStackView(views: [minutes, seconds])
        fields.distribution = .fillEqually
        fields.frame = NSRect(x: 0, y: 0, width: 240, height: 24)
        alert.accessoryView = fields
        alert.window.initialFirstResponder = minutes

        while alert.runModal() == .alertFirstButtonReturn {
            if let minutes = Double(minutes.stringValue.isEmpty ? "0" : minutes.stringValue),
               let seconds = Double(seconds.stringValue.isEmpty ? "0" : seconds.stringValue),
               minutes >= 0, seconds >= 0 {
                let delay = minutes * 60 + seconds
                if delay.isFinite, delay > 0 { return delay }
            }
            alert.informativeText = "Enter a positive delay in minutes or seconds."
        }
        return nil
    }

    @MainActor
    private func showAlert(title: String, message: String) async {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = message
        alert.addButton(withTitle: "OK")
        await alert.runModal()
    }

    @MainActor
    private func showAuditLog(_ report: String) async {
        let scrollView = NSScrollView(frame: NSRect(x: 0, y: 0, width: 560, height: 360))
        scrollView.hasVerticalScroller = true
        scrollView.borderType = .bezelBorder

        let textView = NSTextView(frame: scrollView.contentView.bounds)
        textView.isEditable = false
        textView.isSelectable = true
        textView.isVerticallyResizable = true
        textView.isHorizontallyResizable = false
        textView.font = .monospacedSystemFont(ofSize: 11, weight: .regular)
        textView.string = report
        textView.autoresizingMask = [.width]
        textView.textContainer?.containerSize = NSSize(width: scrollView.contentView.bounds.width, height: .greatestFiniteMagnitude)
        textView.textContainer?.widthTracksTextView = true
        scrollView.documentView = textView

        let alert = NSAlert()
        alert.messageText = "Decoded Audit Log Entries"
        alert.accessoryView = scrollView
        alert.addButton(withTitle: "OK")
        await alert.runModal()
    }

    @objc func resetFaviconsFetcherOnboardingDialog(_ sender: NSMenuItem) {
        KeyedStorage<SyncFaviconsPromoSettings>(storage: UserDefaults.standard).didPresentLegacyDialog = nil
    }

}
