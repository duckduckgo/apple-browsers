//
//  MainMenuActions.swift
//
//  Copyright © 2020 DuckDuckGo. All rights reserved.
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

import AIChat
import AppUpdaterShared
import BrowserServicesKit
import Cocoa
import Common
import FoundationExtensions
import Configuration
import Networking
import Crashes
import FeatureFlags_macOS
import History
import HistoryView
import Onboarding
import os.log
import Persistence
import PixelKit
import PrivacyConfig
import PrivacyDashboard
import SegmentSkipPrefixList
import SERPSettings
import Subscription
import SwiftUI
import Utilities
import WebKit

// Actions are sent to objects of responder chain

// MARK: - Main Menu Actions

extension AppDelegate {

    // MARK: - DuckDuckGo

    @MainActor
    @objc func checkForUpdates(_ sender: Any?) {
        PixelKit.fire(UpdateFlowPixels.checkForUpdatesFromMainMenu, frequency: .dailyAndCount)
        if StandardApplicationBuildType().isAppStoreBuild {
            NSWorkspace.shared.open(.appStore)
        } else if StandardApplicationBuildType().isSparkleBuild {
            if SupportedOSChecker().showsSupportWarning {
                BigSurEndOfSupportNoticePresenter(keyValueStore: keyValueStore).show()
            }
            showAbout(sender)
        }
    }

    // MARK: - File

    @objc func newWindow(_ sender: Any?) {
        DispatchQueue.main.async {
            WindowsManager.openNewWindow(burnerMode: .regular)
        }
    }

    @objc func newBurnerWindow(_ sender: Any?) {
        // Distinguish between "user pressed ⌘N and Open Fire Window by default is enabled" vs
        // "user explicitly chose to open a Fire Window".
        //
        // If the user opens a Fire Window by pressing ⌘N while they have "Open Fire Window by default"
        // enabled, we record that path as an automatic Fire Window open.
        //
        // Every other invocation — mouse clicks on the menu item, the Dock menu, the Fire popover button,
        // and ⇧⌘N when the preference is off — is an explicit user choice and is recorded as a manual
        // Fire Window open.
        let isKeyShortcut = NSApp.currentEvent?.type == .keyDown
        let isFireWindowOpenedDueToDefaultPreferenceEnabled: Bool = isKeyShortcut
            && visualizeFireSettingsDecider.isOpenFireWindowByDefaultEnabled
        DispatchQueue.main.async {
            WindowsManager.openNewWindow(burnerMode: BurnerMode(isBurner: true),
                                         isOpenedAutomatically: isFireWindowOpenedDueToDefaultPreferenceEnabled)
        }
    }

    @objc func newTab(_ sender: Any?) {
        DispatchQueue.main.async {
            WindowsManager.openNewWindow()
        }
    }

    @objc func openLocation(_ sender: Any?) {
        DispatchQueue.main.async {
            WindowsManager.openNewWindow()
        }
    }

    @objc func openFile(_ sender: Any?) {
        DispatchQueue.main.async {
            var window: NSWindow?

            // If no window is opened, we open one when the user taps to open a file.
            if self.windowControllersManager.lastKeyMainWindowController?.window == nil {
                window = self.windowControllersManager.openNewWindow()
            } else {
                window = self.windowControllersManager.lastKeyMainWindowController?.window
            }

            guard let window = window else {
                Logger.general.error("No key window available for file picker")
                return
            }

            let openPanel = NSOpenPanel.openFilePanel()
            openPanel.beginSheetModal(for: window) { [weak self] response in
                guard response == .OK, let selectedURL = openPanel.url else { return }

                self?.windowControllersManager.show(url: selectedURL, source: .ui, newTab: true)
            }
        }
    }

    /// Opens `debug://failure` in the **current tab** (or fills a lone New Tab), or creates a window if none.
    /// Uses `show(url:newTab:false)` so **Debug → Open demo** does not always append a tab (e.g. pinned-tab UI tests).
    /// Menu targets `AppDelegate` when there is no key window (all closed).
    @objc func openFailureURLSchemeDemoDebugPage(_ sender: Any?) {
        guard featureFlagger.isFeatureOn(.debugURLScheme) else { return }
        DispatchQueue.main.async {
            self.windowControllersManager.show(url: URL.debugURL(.failure), source: .ui, newTab: false)
        }
    }

    @objc func openFailureURLSchemeAlternatingFailuresDebugPage(_ sender: Any?) {
        guard featureFlagger.isFeatureOn(.debugURLScheme) else { return }
        DispatchQueue.main.async {
            let url = URL.debugURL(.failure, parameters: [.alternatingFailures: URL.DebugURLQueryParameter.enabledValue])
            self.windowControllersManager.show(url: url, source: .ui, newTab: false)
        }
    }

    @objc func openFailureURLSchemeNotConnectedQueryDebugPage(_ sender: Any?) {
        guard featureFlagger.isFeatureOn(.debugURLScheme) else { return }
        DispatchQueue.main.async {
            let url = URL.debugURL(.failure, parameters: [.simulatedError: URL.DebugURLSimulatedError.notConnected.rawValue])
            self.windowControllersManager.show(url: url, source: .ui, newTab: false)
        }
    }

    @objc func openFailureURLSchemeHostNotFoundQueryDebugPage(_ sender: Any?) {
        guard featureFlagger.isFeatureOn(.debugURLScheme) else { return }
        DispatchQueue.main.async {
            let url = URL.debugURL(.failure, parameters: [.simulatedError: URL.DebugURLSimulatedError.hostNotFound.rawValue])
            self.windowControllersManager.show(url: url, source: .ui, newTab: false)
        }
    }

    @objc func closeAllWindows(_ sender: Any?) {
        DispatchQueue.main.async {
            WindowsManager.closeWindows()
        }
    }

    // MARK: - History

    @objc func reopenLastClosedTab(_ sender: Any?) {
        DispatchQueue.main.async {
            self.recentlyClosedCoordinator.reopenItem()
        }
    }

    @objc func recentlyClosedAction(_ sender: Any?) {
        guard let menuItem = sender as? NSMenuItem,
              let cacheItem = menuItem.representedObject as? RecentlyClosedCacheItem else {
            assertionFailure("Wrong represented object for recentlyClosedAction()")
            return
        }
        DispatchQueue.main.async {
            self.recentlyClosedCoordinator.reopenItem(cacheItem)
        }
    }

    @objc func openHistoryEntryVisit(_ sender: NSMenuItem) {
        guard let visit = sender.representedObject as? Visit,
              let historyEntry = visit.historyEntry else {
            assertionFailure("Wrong represented object")
            return
        }
        DispatchQueue.main.async { [event=NSApp.currentEvent] in
            self.windowControllersManager.open(historyEntry, with: event)
        }
    }

    @objc func clearAllHistory(_ sender: NSMenuItem) {
        Task { @MainActor in
            let window: NSWindow? = windowControllersManager.lastKeyMainWindowController(where: { !$0.mainViewController.isBurner })?.window
                ?? WindowsManager.openNewWindow(with: Tab(content: .newtab))

            guard let window else {
                assertionFailure("No reference to main window controller")
                return
            }

            let historyViewDataProvider = self.fireCoordinator.historyProvider
            await historyViewDataProvider.refreshData()
            let visits = await historyViewDataProvider.visits(matching: .rangeFilter(.all))

            let presenter = DefaultHistoryViewDialogPresenter()
            switch await presenter.showDeleteDialog(for: .rangeFilter(.all), visits: visits, in: window, fromMainMenu: true) {
            case .burn, .delete:
                // FireCoordinator handles burning for Fire Dialog View
                reloadHistoryTabs()
            case .noAction:
                break
            }
        }
    }

    @MainActor
    private func reloadHistoryTabs() {
        // History View doesn't currently support having new data pushed to it
        // so we need to instruct all open history tabs to reload themselves.
        let historyTabs = self.windowControllersManager.mainWindowControllers
            .flatMap(\.mainViewController.tabCollectionViewModel.tabCollection.tabs)
            .filter { $0.content.isHistory }
        historyTabs.forEach { $0.reload() }
    }

    // MARK: - Window

    @objc func reopenAllWindowsFromLastSession(_ sender: Any?) {
        DispatchQueue.main.async {
            self.stateRestorationManager.restoreLastSessionState(interactive: true, includeRegularTabs: true)
        }
    }

    // MARK: - Help

    @MainActor
    @objc func showAbout(_ sender: Any?) {
        Application.appDelegate.windowControllersManager.showTab(with: .settings(pane: .about))
    }

    @MainActor
    @objc func addToDock(_ sender: Any?) {
        AddToDockMenuAction(dockCustomization: dockCustomization, featureFlagger: featureFlagger, videoPresenter: addToDockVideoPresenter)
            .perform(from: .mainMenu)
    }

    @MainActor
    @objc func setAsDefault(_ sender: Any?) {
        PixelKit.fire(GeneralPixel.defaultRequestedFromMainMenu)
        defaultBrowserPreferences.becomeDefault()
    }

    @MainActor
    @objc func showReleaseNotes(_ sender: Any?) {
        Application.appDelegate.windowControllersManager.showTab(with: .releaseNotes)
    }

    @MainActor
    @objc func showWhatIsNew(_ sender: Any?) {
        Application.appDelegate.windowControllersManager.showTab(with: .url(.updates, source: .ui))
    }

    @objc func openFeedback(_ sender: Any?) {
        DispatchQueue.main.async {
            if self.internalUserDecider.isInternalUser {
                self.quickFeedbackService.openFeedbackPopup(from: NSApp.mainWindow)
            } else {
                Application.appDelegate.openRequestANewFeature(nil)
            }
        }
    }

    @objc func openReportBrokenSite(_ sender: Any?) {
        openReportBrokenSite(entryPoint: .report)
    }

    func openReportBrokenSite(entryPoint: PrivacyDashboardEntryPoint, in sourceWindow: NSWindow? = nil) {
        let privacyDashboardViewController = PrivacyDashboardViewController(
            privacyInfo: nil,
            entryPoint: entryPoint,
            contentBlocking: privacyFeatures.contentBlocking,
            permissionManager: permissionManager,
            webTrackingProtectionPreferences: webTrackingProtectionPreferences
        )
        privacyDashboardViewController.sizeDelegate = self

        let window = NSWindow(contentViewController: privacyDashboardViewController)
        window.styleMask.remove(.resizable)
        window.setFrame(NSRect(x: 0, y: 0, width: PrivacyDashboardViewController.Constants.initialContentWidth,
                               height: PrivacyDashboardViewController.Constants.reportBrokenSiteInitialContentHeight),
                        display: true)
        privacyDashboardWindow = window

        DispatchQueue.main.async {
            let windowControllersManager = Application.appDelegate.windowControllersManager
            guard let parentWindowController = windowControllersManager.mainWindowController(for: sourceWindow)
                    ?? windowControllersManager.lastKeyMainWindowController,
                  let tabModel = parentWindowController.mainViewController.tabCollectionViewModel.selectedTabViewModel else {
                assertionFailure("AppDelegate: Failed to present PrivacyDashboard")
                return
            }
            privacyDashboardViewController.updateTabViewModel(tabModel)
            parentWindowController.window?.beginSheet(window) { _ in }
        }
    }

    @MainActor
    @objc func openReportABrowserProblem(_ sender: Any?) {
        guard !self.internalUserDecider.isInternalUser else {
            quickFeedbackService.openFeedbackPopup(from: NSApp.mainWindow)
            return
        }

        Self.openReportABrowserProblem(sender, category: nil, subcategory: nil)
    }

    @MainActor
    static func openReportABrowserProblem(_ sender: Any?, category: ProblemCategory? = nil, subcategory: SubCategory? = nil) {
        var window: NSWindow?

        let canReportBrokenSite = Application.appDelegate.windowControllersManager.selectedTab?.canReportBrokenSite ?? false

        let formView = ReportProblemFormFlowView(
            canReportBrokenSite: canReportBrokenSite,
            onReportBrokenSite: {
                // Close the problem report form and show broken site dashboard
                window?.close()
                DispatchQueue.main.async {
                    NSApp.delegateTyped.openReportBrokenSite(sender)
                }
            },
            preselectedCategory: category,
            preselectedSubCategory: subcategory,
            onClose: {
                window?.close()
            },
            onSeeWhatsNew: {
                Application.appDelegate.windowControllersManager.showTab(with: .url(.updates, source: .ui))
                window?.close()
            },
            onResize: { width, height in
                guard let window = window else { return }
                // For sheets, use origin: .zero - macOS handles sheet positioning automatically
                let newFrame = NSRect(origin: .zero, size: NSSize(width: width, height: height))
                window.setFrame(newFrame, display: true, animate: false)
            }
        )

        let controller = ReportProblemFormViewController(rootView: formView)
        window = NSWindow(contentViewController: controller)
            .withAccessibilityIdentifier(AccessibilityIdentifiers.Feedback.reportAProblem)

        guard let window = window else { return }

        window.styleMask.remove(.resizable)
        let windowRect = NSRect(x: 0,
                                y: 0,
                                width: ReportProblemFormViewController.Constants.width,
                                height: ReportProblemFormViewController.Constants.height)
        window.setFrame(windowRect, display: true)

        DispatchQueue.main.async {
            guard let parentWindowController = Application.appDelegate.windowControllersManager.lastKeyMainWindowController else {
                assertionFailure("AppDelegate: Failed to present PrivacyDashboard")
                return
            }

            parentWindowController.window?.beginSheet(window) { _ in }
        }
    }

    @MainActor
    @objc func openRequestANewFeature(_ sender: Any?) {
        guard !self.internalUserDecider.isInternalUser else {
            quickFeedbackService.openFeedbackPopup(from: NSApp.mainWindow)
            return
        }

        var window: NSWindow?

        let formView = RequestNewFeatureFormFlowView(
            onClose: {
                window?.close()
            },
            onSeeWhatsNew: {
                Application.appDelegate.windowControllersManager.showTab(with: .url(.updates, source: .ui))
                window?.close()
            },
            onResize: { width, height in
                guard let window = window else { return }
                // For sheets, use origin: .zero - macOS handles sheet positioning automatically
                let newFrame = NSRect(origin: .zero, size: NSSize(width: width, height: height))
                window.setFrame(newFrame, display: true, animate: false)
            }
        )

        let controller = RequestNewFeatureFormViewController(rootView: formView)
        window = NSWindow(contentViewController: controller)

        guard let window = window else { return }

        window.styleMask.remove(.resizable)
        let windowRect = NSRect(x: 0,
                                y: 0,
                                width: RequestNewFeatureFormViewController.Constants.width,
                                height: RequestNewFeatureFormViewController.Constants.height)
        window.setFrame(windowRect, display: true)

        DispatchQueue.main.async {
            guard let parentWindowController = Application.appDelegate.windowControllersManager.lastKeyMainWindowController else {
                assertionFailure("AppDelegate: Failed to present PrivacyDashboard")
                return
            }

            parentWindowController.window?.beginSheet(window) { _ in }
        }
    }

    @MainActor
    @objc func openPProFeedback(_ sender: Any?) {
        Application.appDelegate.windowControllersManager.showShareFeedbackModal(source: .settings)
    }

    @MainActor
    @objc func copyVersion(_ sender: Any?) {
        NSPasteboard.general.copy(AppVersionModel().versionLabelShort)
    }

    @objc func openBookmark(_ sender: Any?) {
        guard let menuItem = sender as? NSMenuItem else {
            Logger.general.error("AppDelegate: Casting to menu item failed")
            return
        }
        guard let bookmark = menuItem.representedObject as? Bookmark else {
            assertionFailure("Unexpected type of menuItem.representedObject: \(type(of: menuItem.representedObject))")
            return
        }

        DispatchQueue.main.async { [event=NSApp.currentEvent] in
            PixelKit.fire(NavigationEngagementPixel.navigateToBookmark(source: .menu, isFavorite: bookmark.isFavorite))
            self.windowControllersManager.open(bookmark, with: event)
        }
    }

    @objc func showManageBookmarks(_ sender: Any?) {
        DispatchQueue.main.async {
            let tabCollection = TabCollection(tabs: [Tab(content: .bookmarks)])
            let tabCollectionViewModel = TabCollectionViewModel(tabCollection: tabCollection)

            WindowsManager.openNewWindow(with: tabCollectionViewModel)
        }
    }

    @objc func openPreferences(_ sender: Any?) {
        DispatchQueue.main.async {
            let tabCollection = TabCollection(tabs: [Tab(content: .anySettingsPane)])
            let tabCollectionViewModel = TabCollectionViewModel(tabCollection: tabCollection)
            WindowsManager.openNewWindow(with: tabCollectionViewModel)
        }
    }

    @objc func openImportBookmarksWindow(_ sender: Any?) {
        DispatchQueue.main.async {
            DataImportFlowLauncher(pinningManager: self.pinningManager).launchDataImport()
        }
    }

    @objc func openImportPasswordsWindow(_ sender: Any?) {
        DispatchQueue.main.async {
            DataImportFlowLauncher(pinningManager: self.pinningManager).launchDataImport()
        }
    }

    @objc func openImportBrowserDataWindow(_ sender: Any?) {
        DispatchQueue.main.async {
            DataImportFlowLauncher(pinningManager: self.pinningManager).launchDataImport()
        }
    }

    @MainActor
    @objc func openExportLogins(_ sender: Any?) {
        guard let windowController = Application.appDelegate.windowControllersManager.lastKeyMainWindowController,
              let window = windowController.window else { return }

        DeviceAuthenticator.shared.authenticateUser(reason: .exportLogins) { authenticationResult in
            guard authenticationResult.authenticated else {

                return
            }

            let savePanel = NSSavePanel()
            savePanel.nameFieldStringValue = "DuckDuckGo \(UserText.exportLoginsFileNameSuffix)"

            let accessory = NSTextField.label(titled: UserText.exportLoginsWarning)
            accessory.textColor = .red
            accessory.alignment = .center
            accessory.sizeToFit()

            let accessoryContainer = accessory.wrappedInContainer(padding: 10)
            accessoryContainer.frame.size = accessoryContainer.fittingSize

            savePanel.accessoryView = accessoryContainer
            savePanel.allowedContentTypes = [.commaSeparatedText]

            savePanel.beginSheetModal(for: window) { response in
                guard response == .OK, let selectedURL = savePanel.url else { return }

                let vault = try? AutofillSecureVaultFactory.makeVault(reporter: SecureVaultReporter.shared)
                let exporter = CSVLoginExporter(secureVault: vault!)
                do {
                    try exporter.exportVaultLogins(to: selectedURL)
                } catch {
                    NSAlert.exportLoginsFailed()
                        .beginSheetModal(for: window, completionHandler: nil)
                }
            }
        }
    }

    @MainActor
    @objc func openExportBookmarks(_ sender: Any?) {
        guard let windowController = Application.appDelegate.windowControllersManager.lastKeyMainWindowController,
              let window = windowController.window,
              let list = bookmarkManager.list else { return }

        let savePanel = NSSavePanel()
        savePanel.nameFieldStringValue = "DuckDuckGo \(UserText.exportBookmarksFileNameSuffix)"
        savePanel.allowedContentTypes = [.html]

        savePanel.beginSheetModal(for: window) { response in
            guard response == .OK, let selectedURL = savePanel.url else { return }

            let exporter = BookmarksExporter(list: list)
            do {
                try exporter.exportBookmarksTo(url: selectedURL)
            } catch {
                NSAlert.exportBookmarksFailed()
                    .beginSheetModal(for: window, completionHandler: nil)
            }
        }
    }

    @objc func navigateToPrivateEmail(_ sender: Any?) {
        DispatchQueue.main.async {
            Application.appDelegate.windowControllersManager.show(url: .duckDuckGoEmailLogin, source: .ui, newTab: true)
        }
    }

    // MARK: - Debug

    @objc func debugClearWebViewCache(_ sender: Any?) {
        WKWebsiteDataStore.default().removeData(
            ofTypes: [WKWebsiteDataTypeDiskCache,
                      WKWebsiteDataTypeMemoryCache,
                      WKWebsiteDataTypeOfflineWebApplicationCache],
            modifiedSince: .distantPast) { }
    }

    @MainActor
    @objc func debugClearFaviconsCache(_ sender: Any?) {
        faviconManager.clearInMemoryFaviconCache()
    }

    @MainActor
    @objc func skipOnboarding(_ sender: Any?) {
        UserDefaults.standard.set(true, forKey: UserDefaultsWrapper<Bool>.Key.onboardingFinished.rawValue)
        Application.appDelegate.onboardingContextualDialogsManager.state = .onboardingCompleted
        OnboardingActionsManager.isOnboardingFinished = true
        OnboardingActionsManager.applyAdBlockingRolloutDuckPlayerDefaultIfNeeded(featureFlagger: Application.appDelegate.featureFlagger)
        Application.appDelegate.windowControllersManager.updatePreventUserInteraction(prevent: false)
        Application.appDelegate.windowControllersManager.replaceTabWith(Tab(content: .newtab))
    }

    @MainActor
    @objc func exportMemoryAllocationStats(_ sender: Any?) {
        do {
            let exporter = MemoryAllocationStatsExporter()
            try exporter.exportSnapshotToTemporaryURL()
        } catch {
            Logger.general.error("Failed to export Memory Allocation Stats: \(error.localizedDescription, privacy: .public)")
        }
    }

    @MainActor
    @objc func exportStartupStats(_ sender: Any?) {
        do {
            let windowContext = WindowContext(windowControllersManager: windowControllersManager)
            let exporter = StartupMetricsExporter(profiler: startupProfiler, previousSessionRestored: startupPreferences.restorePreviousSession, windowContext: windowContext)
            try exporter.exportMetricsToTemporaryURL()
        } catch {
            Logger.general.error("Failed to export Startup Metrics: \(error.localizedDescription, privacy: .public)")
        }
    }

    @objc func resetRemoteMessages(_ sender: Any?) {
        Task {
            await remoteMessagingClient.store?.resetRemoteMessages()
        }
    }

    @objc func resetNewTabPageCustomization(_ sender: Any?) {
        newTabPageCustomizationModel.resetAllCustomizations()
    }

    @objc func debugResetContinueSetup(_ sender: Any?) {
        homePageSetUpDependencies.clearAll()

        NewTabPageNextStepsCardsDebugPersistor().debugVisibleCards = []

        NotificationCenter.default.post(name: .nextStepsCardsDebugDidReset, object: nil)

        let persistor = AppearancePreferencesUserDefaultsPersistor(keyValueStore: keyValueStore)
        persistor.continueSetUpCardsLastDemonstrated = nil
        persistor.continueSetUpCardsNumberOfDaysDemonstrated = 0
        appearancePreferences.isContinueSetUpCardsViewOutdated = false
        appearancePreferences.continueSetUpCardsClosed = false
        appearancePreferences.isContinueSetUpVisible = true
        appearancePreferences.didChangeAnyNewTabPageCustomizationSetting = false
        duckPlayer.preferences.youtubeOverlayAnyButtonPressed = false
        duckPlayer.preferences.duckPlayerMode = .alwaysAsk
        UserDefaultsWrapper<Bool>(key: .homePageContinueSetUpImport, defaultValue: false).clear()

        NotificationCenter.default.post(name: .newTabPageWebViewDidAppear, object: nil)
    }

    @objc func debugResetSuggestedPrompts(_ sender: Any?) {
        NewTabPageOmnibarConfigProvider.resetSuggestedPrompts(in: keyValueStore)
    }

    @objc func debugIncrementAutoconsentStats(_ sender: Any?) {
        Task {
            await autoconsentStats.recordAutoconsentAction(clicksMade: 1, timeSpent: 1.0)
            print("DEBUG: Autoconsent stats incremented")
        }
    }

    @MainActor
    @objc func debugClearBlockedCookiesPopoverSeenFlag(_ sender: Any?) {
        try? keyValueStore.removeObject(forKey: CookiePopupsBlockedPromoDelegate.StorageKey.blockedCookiesPopoverSeen)
        print("DEBUG: Cleared blockedCookiesPopoverSeen flag")
    }

    @MainActor
    @objc func debugResetWidgetNewLabelFirstShownDateKey(_ sender: Any?) {
        do {
            try keyValueStore.removeObject(forKey: "new-tab-page.protection-report.widget.new-label.first-shown-date")
            print("DEBUG: Cleared WidgetNewLabelFirstShownDateKey flag")
        } catch {
            Logger.general.error("Failed to remove widget new label first shown date key: \(error.localizedDescription, privacy: .public)")
        }
    }

    @MainActor
    @objc func debugSetWidgetNewLabelFirstShownDateTo10DaysAgo(_ sender: Any?) {
        do {
            let tenDaysAgo = Date().addingTimeInterval(-TimeInterval.days(10))
            try keyValueStore.set(tenDaysAgo, forKey: "new-tab-page.protection-report.widget.new-label.first-shown-date")
            print("DEBUG: Set WidgetNewLabelFirstShownDateKey to 10 days ago")
        } catch {
            Logger.general.error("Failed to set widget new label first shown date key: \(error.localizedDescription, privacy: .public)")
        }
    }

    @objc func resetDefaultGrammarChecks(_ sender: Any?) {
        UserDefaultsWrapper.clear(.spellingCheckEnabledOnce)
        UserDefaultsWrapper.clear(.grammarCheckEnabledOnce)
    }

    @objc func triggerFatalError(_ sender: Any?) {
        fatalError("Fatal error triggered from the Debug menu")
    }

    @objc func crashOnCxxException(_ sender: Any?) {
        throwTestCppException()
    }

    @objc func crashOnCoreDataException(_ sender: Any?) {
        DispatchQueue.main.async {
            NSException(name: NSExceptionName("_NSCoreDataException"),
                        reason: "Simulated _NSCoreDataException from Debug menu",
                        userInfo: nil).raise()
        }
    }

    @MainActor @objc func simulateMemoryPressureCritical(_ sender: Any?) {
        memoryPressureReporter?.simulateMemoryPressureEvent(level: .critical)
    }

    @objc func simulateMemoryUsageReport(_ sender: Any?) {
        let alert = NSAlert()
        alert.messageText = "Simulate Memory Usage Report"
        alert.informativeText = "Enter memory usage in MB to simulate (e.g., 1024 for 1GB).\n\nThis sends a simulated report through the monitor and also triggers a threshold check."
        alert.alertStyle = .informational

        let textField = NSTextField(frame: NSRect(x: 0, y: 0, width: 200, height: 24))
        textField.placeholderString = "Memory in MB (e.g., 1024)"
        textField.stringValue = "1024"
        alert.accessoryView = textField

        alert.addButton(withTitle: "Fire Report")
        alert.addButton(withTitle: "Cancel")

        let response = alert.runModal()

        if response == .alertFirstButtonReturn {
            guard let memoryMB = Double(textField.stringValue), memoryMB >= 0, memoryMB <= 100000 else {
                let errorAlert = NSAlert()
                errorAlert.messageText = "Invalid Input"
                errorAlert.informativeText = "Please enter a valid number between 0 and 100000 MB."
                errorAlert.alertStyle = .warning
                errorAlert.runModal()
                return
            }

            // Send through monitor publisher (updates debug UI if enabled)
            memoryUsageMonitor.simulateMemoryReport(physFootprintMB: memoryMB)
            // Clear deduplication set and trigger threshold check
            memoryUsageThresholdReporter.resetFiredPixels()
            memoryUsageThresholdReporter.checkThresholdNow()
            Logger.memory.info("Simulated memory report: \(memoryMB) MB")
        }
    }

    @objc func clearSimulatedMemory(_ sender: Any?) {
        memoryUsageMonitor.clearSimulatedMemoryReport()
        Logger.memory.info("Cleared simulated memory report, reverting to real system memory")

        let alert = NSAlert()
        alert.messageText = "Simulation Cleared"
        alert.informativeText = "Memory readings are now using real system values."
        alert.alertStyle = .informational
        alert.runModal()
    }

    @objc func startMemoryReporterImmediately(_ sender: Any?) {
        memoryUsageThresholdReporter.startMonitoringImmediately()
        Logger.memory.info("Memory usage threshold reporter started immediately (skipped 5-minute delay)")

        let alert = NSAlert()
        alert.messageText = "Reporter Started"
        alert.informativeText = "Memory usage threshold reporter is now monitoring (5-minute delay skipped)."
        alert.alertStyle = .informational
        alert.runModal()
    }

    @objc func fireIntervalPixelNow(_ sender: Any?) {
        let alert = NSAlert()
        alert.messageText = "Fire Interval Pixel"
        alert.informativeText = "Select a trigger to fire. The reporter will collect current context and fire the m_mac_memory_usage_interval pixel."
        alert.alertStyle = .informational

        let popup = NSPopUpButton(frame: NSRect(x: 0, y: 0, width: 200, height: 24), pullsDown: false)
        for trigger in MemoryUsageIntervalPixel.Trigger.allCases {
            popup.addItem(withTitle: trigger.rawValue)
        }
        alert.accessoryView = popup

        alert.addButton(withTitle: "Fire")
        alert.addButton(withTitle: "Cancel")

        let response = alert.runModal()
        guard response == .alertFirstButtonReturn else { return }

        let selectedIndex = popup.indexOfSelectedItem
        let trigger = MemoryUsageIntervalPixel.Trigger.allCases[selectedIndex]

        Task {
            await memoryUsageIntervalReporter?.fireTriggerNow(trigger)
            Logger.memory.info("Interval pixel fired for trigger: \(trigger.rawValue, privacy: .public)")
        }
    }

    @objc func resetSecureVaultData(_ sender: Any?) {
        let vault = try? AutofillSecureVaultFactory.makeVault(reporter: SecureVaultReporter.shared)

        let accounts = (try? vault?.accounts()) ?? []
        for accountID in accounts.compactMap(\.id) {
            if let accountID = Int64(accountID) {
                try? vault?.deleteWebsiteCredentialsFor(accountId: accountID)
            }
        }

        let cards = (try? vault?.creditCards()) ?? []
        for cardID in cards.compactMap(\.id) {
            try? vault?.deleteCreditCardFor(cardId: cardID)
        }

        let identities = (try? vault?.identities()) ?? []
        for identityID in identities.compactMap(\.id) {
            try? vault?.deleteIdentityFor(identityId: identityID)
        }

        let notes = (try? vault?.notes()) ?? []
        for noteID in notes.compactMap(\.id) {
            try? vault?.deleteNoteFor(noteId: noteID)
        }
        UserDefaults.standard.set(false, forKey: UserDefaultsWrapper<Bool>.Key.homePageContinueSetUpImport.rawValue)

        let autofillPixelReporter = AutofillPixelReporter(usageStore: AutofillUsageStore(standardUserDefaults: .standard, appGroupUserDefaults: nil),
                                                          autofillEnabled: AutofillPreferences().askToSaveUsernamesAndPasswords,
                                                          eventMapping: EventMapping<AutofillPixelEvent> { _, _, _, _ in },
                                                          installDate: nil)
        autofillPixelReporter.resetStoreDefaults()
        let loginImportState = AutofillLoginImportState()
        loginImportState.hasImportedLogins = false
        loginImportState.isCredentialsImportPromoInBrowserPermanentlyDismissed = false
    }

    @objc func resetBookmarks(_ sender: Any?) {
        bookmarkManager.resetBookmarks {
            self.bookmarkManager.sortMode = .manual
            UserDefaultsWrapper<Bool>(key: .homePageContinueSetUpImport, defaultValue: false).clear()
            UserDefaultsWrapper<Bool>(key: .showBookmarksBar, defaultValue: false).clear()
            UserDefaultsWrapper<Bool>(key: .bookmarksBarPromptShown, defaultValue: false).clear()
            UserDefaultsWrapper<Bool>(key: .centerAlignedBookmarksBar, defaultValue: false).clear()
            UserDefaultsWrapper<Bool>(key: .showTabsAndBookmarksBarOnFullScreen, defaultValue: false).clear()

            self.appearancePreferences.reload()
        }
    }

    @MainActor
    @objc func resetPinnedTabs(_ sender: Any?) {
        for pinnedTabsManager in pinnedTabsManagerProvider.currentPinnedTabManagers {
            pinnedTabsManager.tabCollection.removeAll()
        }
    }

    /// Deletes the favorited bookmarks, so picking the same sites again creates new favorites.
    @MainActor
    @objc func resetFavorites(_ sender: Any?) {
        let favoriteIDs = bookmarkManager.list?.favoriteBookmarks.map(\.id) ?? []
        bookmarkManager.remove(objectsWithUUIDs: favoriteIDs, undoManager: nil)
    }

    /// Checks now, even with the feature off.
    @objc func forceRefreshSegmentSkipPrefixList(_ sender: Any?) {
        Task { [segmentSkipPrefixList] in await segmentSkipPrefixList.forceRefresh() }
    }

    @objc func clearSegmentSkipPrefixList(_ sender: Any?) {
        Task { [segmentSkipPrefixList] in await segmentSkipPrefixList.clearStoredList() }
    }

    @objc func resetDuckPlayerOverlayInteractions(_ sender: Any?) {
        duckPlayer.preferences.youtubeOverlayAnyButtonPressed = false
        duckPlayer.preferences.youtubeOverlayInteracted = false
    }

    @objc func resetOnboarding(_ sender: Any?) {
        UserDefaults.standard.set(false, forKey: UserDefaultsWrapper<Bool>.Key.onboardingFinished.rawValue)
        Application.appDelegate.onboardingContextualDialogsManager.state = .notStarted
        // Clears the AI Chat step's choice, the address bar toggle tip and the pixels' search or chat choice, as on a first run.
        ["aichat.showSearchAndDuckAIToggle",
         "aichat.showAIChatShortcutOnNewTabPage",
         "aichat.userDidSeeToggleOnboarding",
         "aichat.hasInteractedWithSearchDuckAIToggle",
         UserDefaultsKeys.onboardingSearchExperienceVariant.rawValue,
         UserDefaultsKeys.onboardingDownloadReason.rawValue,
         UserDefaultsKeys.onboardingResumeStep.rawValue,
         UserDefaultsKeys.onboardingAIModel.rawValue,
         // The segmented onboarding's settings fall back to their defaults: Duck.ai, YouTube ad blocking, cookie pop-ups.
         "aichat.enabled",
         UserDefaultsKeys.youTubeAdBlockingEnabled.rawValue,
         UserDefaultsWrapper<Any>.Key.autoconsentEnabled.rawValue,
         UserDefaultsWrapper<Any>.Key.cookiePopupPreference.rawValue,
         UserDefaultsWrapper<Any>.Key.didMigrateCookiePopupPreference.rawValue,
         UserDefaultsKeys.youTubeAnalyticsEnabled.rawValue,
         HomepageSearchModeSeedUserDefaultsPersistor.Key.pendingShowSearchModeToggle.rawValue,
         // The classic steps' settings, the Duck Player default applied on finish and the contextual onboarding's flags.
         UserDefaultsWrapper<Any>.Key.showBookmarksBar.rawValue,
         UserDefaultsWrapper<Any>.Key.restorePreviousSession.rawValue,
         UserDefaultsWrapper<Any>.Key.homeButtonPosition.rawValue,
         UserDefaultsWrapper<Any>.Key.themeName.rawValue,
         UserDefaultsWrapper<Any>.Key.syncAppIconWithTheme.rawValue,
         UserDefaultsWrapper<Any>.Key.duckPlayerMode.rawValue,
         UserDefaultsKeys.contextualOnboardingBlockedTrackers.rawValue,
         "onboarding.website-visited"].forEach(UserDefaults.standard.removeObject(forKey:))
        pinningManager.unpin(.homeButton)
        let serpSettings = SERPSettingsProvider(keyValueStore: keyValueStore)
        serpSettings.setSERPSetting(nil, forKey: SERPSettingsConstants.searchAssistKey)
        serpSettings.setSERPSetting(nil, forKey: SERPSettingsConstants.hideAIGeneratedImagesKey)
        try? keyValueStore.removeObject(forKey: NewTabPageOmnibarModeStore.key)
        try? ThemeVariantExperimentMetrics.resetSelection(in: keyValueStore)
        // Turning Duck.ai off hides its New Tab Page shortcut, which counts as a customization and hides the Next Steps card.
        try? keyValueStore.removeObject(forKey: AppearancePreferencesUserDefaultsPersistor.Key.newTabPageDidChangeAnyCustomizationSetting.rawValue)
        // Quits so live settings objects can't write their old values back; onboarding shows on the next launch.
        // Not from a main queue block: quitting waits for main actor tasks, which that block would hold up.
        RunLoop.main.perform { NSApp.terminate(nil) }
    }

    @objc func resetHomePageSettingsOnboarding(_ sender: Any?) {
        UserDefaults.standard.set(false, forKey: UserDefaultsWrapper<Any>.Key.homePageDidShowSettingsOnboarding.rawValue)
    }

    @objc func resetContextualOnboarding(_ sender: Any?) {
        Application.appDelegate.onboardingContextualDialogsManager.state = .notStarted
    }

    @objc func resetDuckPlayerPreferences(_ sender: Any?) {
        duckPlayer.preferences.reset()
    }

    @MainActor
    @objc func resetSyncPromoPrompts(_ sender: Any?) {
        let legacyStorage = KeyedStorage<SyncPromoLegacySettings>(storage: UserDefaults.standard)
        legacyStorage.bookmarksDismissedDate = nil
        legacyStorage.passwordsDismissedDate = nil
        promoService?.undismiss(promoId: PromoServiceFactory.syncSetupBookmarksPromoID, clearHistory: true)
        promoService?.undismiss(promoId: PromoServiceFactory.syncSetupAutofillPromoID, clearHistory: true)
        DismissableSyncDeviceButtonModel.resetAllState(from: UserDefaults.standard)
    }

    @objc func resetAddToDockFeatureNotification(_ sender: Any?) {
        dockCustomization.resetData()
    }

    @objc func resetLaunchDateToToday(_ sender: Any?) {
        UserDefaults.standard.set(Date(), forKey: UserDefaultsWrapper<Any>.Key.firstLaunchDate.rawValue)
    }

    @objc func setLaunchDayAWeekInThePast(_ sender: Any?) {
        UserDefaults.standard.set(Date.weekAgo, forKey: UserDefaultsWrapper<Any>.Key.firstLaunchDate.rawValue)
    }

    @objc func setLaunchDay10DaysInThePast(_ sender: Any?) {
        UserDefaults.standard.set(Date.daysAgo(10), forKey: UserDefaultsWrapper<Any>.Key.firstLaunchDate.rawValue)
    }

    @objc func setLaunchDayAMonthInThePast(_ sender: Any?) {
        UserDefaults.standard.set(Date.monthAgo, forKey: UserDefaultsWrapper<Any>.Key.firstLaunchDate.rawValue)
    }

    @objc func resetQuitSurveyWasShown(_ sender: Any?) {
        let persistor = QuitSurveyUserDefaultsPersistor(keyValueStore: NSApp.delegateTyped.keyValueStore)
        persistor.hasQuitAppBefore = false
        promoService?.undismiss(promoId: PromoServiceFactory.quitSurveyPromoID, clearHistory: true)
    }

    @objc func resetTipKit(_ sender: Any?) {
        TipKitDebugOptionsUIActionHandler().resetTipKitTapped()
    }

    @objc func internalUserState(_ sender: Any?) {
        guard let internalUserDecider = NSApp.delegateTyped.internalUserDecider as? DefaultInternalUserDecider else { return }
        let state = internalUserDecider.isInternalUser
        internalUserDecider.debugSetInternalUserState(!state)
    }

    @objc func resetDailyPixels(_ sender: Any?) {
        PixelKit.shared?.clearFrequencyHistoryForAllPixels()
    }

    @objc func changePixelExperimentInstalledDateToLessMoreThan5DayAgo(_ sender: Any?) {
        let moreThanFiveDaysAgo = Calendar.current.date(byAdding: .day, value: -6, to: Date())
        UserDefaults.standard.set(moreThanFiveDaysAgo, forKey: UserDefaultsWrapper<Date>.Key.pixelExperimentEnrollmentDate.rawValue)
    }

    @objc func changeInstallDateToToday(_ sender: Any?) {
        UserDefaults.standard.set(Date(), forKey: UserDefaultsWrapper<Date>.Key.firstLaunchDate.rawValue)
    }

    @objc func changeInstallDateToLessThan5DayAgo(_ sender: Any?) {
        let lessThanFiveDaysAgo = Calendar.current.date(byAdding: .day, value: -4, to: Date())
        UserDefaults.standard.set(lessThanFiveDaysAgo, forKey: UserDefaultsWrapper<Date>.Key.firstLaunchDate.rawValue)
    }

    @objc func changeInstallDateToMoreThan5DayAgoButLessThan9(_ sender: Any?) {
        let between5And9DaysAgo = Calendar.current.date(byAdding: .day, value: -5, to: Date())
        UserDefaults.standard.set(between5And9DaysAgo, forKey: UserDefaultsWrapper<Date>.Key.firstLaunchDate.rawValue)
    }

    @objc func changeInstallDateToMoreThan9DaysAgo(_ sender: Any?) {
        let nineDaysAgo = Calendar.current.date(byAdding: .day, value: -9, to: Date())
        UserDefaults.standard.set(nineDaysAgo, forKey: UserDefaultsWrapper<Date>.Key.firstLaunchDate.rawValue)
    }

    @objc func resetEmailProtectionInContextPrompt(_ sender: Any?) {
        EmailManager().resetEmailProtectionInContextPrompt()
    }

    @objc func resetFireproofSites(_ sender: Any?) {
        Application.appDelegate.fireproofDomains.clearAll()
    }

    @objc func reloadConfigurationNow(_ sender: Any?) {
        Application.appDelegate.configurationManager.forceRefresh(isDebug: true)
    }

    private func setPrivacyConfigurationUrl(_ configurationUrl: URL?) async throws {
        let configManager = Application.appDelegate.configurationManager
        let hadOverride = configurationURLProvider.isURLOverridden(for: .privacyConfiguration)
        let previousCustomURL: URL? = hadOverride ? configurationURLProvider.url(for: .privacyConfiguration) : nil
        try configurationURLProvider.setCustomURL(configurationUrl, for: .privacyConfiguration)
        do {
            try await configManager.fetchPrivacyConfiguration(isDebug: true)
        } catch {
            try? configurationURLProvider.setCustomURL(previousCustomURL, for: .privacyConfiguration)
            throw error
        }
        if let configurationUrl {
            Logger.config.debug("New configuration URL set to \(configurationUrl.shortDescription)")
        } else {
            Logger.config.log("New configuration URL reset to default")
        }
        Task {
            await configManager.refreshNow(isDebug: true)
        }
    }

    private func readableErrorMessage(for error: Swift.Error) -> String {
        if case APIRequest.Error.urlSession(let urlError) = error {
            return urlError.localizedDescription
        }
        if case ConfigurationFetcher.Error.apiRequest(let apiError) = error,
           case APIRequest.Error.urlSession(let urlError) = apiError {
            return urlError.localizedDescription
        }
        if case ConfigurationFetcher.Error.invalidPayload = error {
            return "The server returned data that is not a valid privacy configuration."
        }
        return error.localizedDescription
    }

    private func showConfigurationFetchErrorAlert(url: URL, error: Swift.Error) {
        let alert = NSAlert()
        alert.messageText = "Configuration Fetch Failed"
        alert.informativeText = "Failed to fetch privacy configuration from:\n\(url.absoluteString)\n\nError: \(readableErrorMessage(for: error))"
        alert.alertStyle = .critical
        alert.runModal()
    }

    private func showConfigurationUpdateCompleteAlert(configurationUrl: URL?) {
        let alert = NSAlert()
        alert.messageText = "Configuration Update Complete"
        if let configurationUrl {
            alert.informativeText = "Privacy configuration has been successfully fetched and applied from:\n\(configurationUrl.absoluteString)"
        } else {
            alert.informativeText = "Privacy configuration has been reset to the default URL and successfully refreshed."
        }
        alert.alertStyle = .informational
        alert.runModal()
    }

    @objc func setCustomPrivacyConfigurationURL(_ sender: Any?) {
        let privacyConfigURL = configurationURLProvider.url(for: .privacyConfiguration).absoluteString
        let alert = NSAlert.customConfigurationAlert(configurationUrl: privacyConfigURL)
        if alert.runModal() != .cancel {
            guard let textField = alert.accessoryView as? NSTextField,
                  let newConfigurationUrl = URL(string: textField.stringValue) else {
                Logger.config.error("Failed to set custom configuration URL")
                return
            }

            Task { @MainActor in
                do {
                    try await setPrivacyConfigurationUrl(newConfigurationUrl)
                    showConfigurationUpdateCompleteAlert(configurationUrl: newConfigurationUrl)
                } catch {
                    showConfigurationFetchErrorAlert(url: newConfigurationUrl, error: error)
                }
            }
        }
    }

    @objc func resetPrivacyConfigurationToDefault(_ sender: Any?) {
        Task { @MainActor in
            do {
                try await setPrivacyConfigurationUrl(nil)
                showConfigurationUpdateCompleteAlert(configurationUrl: nil)
            } catch {
                let defaultURL = configurationURLProvider.url(for: .privacyConfiguration)
                showConfigurationFetchErrorAlert(url: defaultURL, error: error)
            }
        }
    }

    @objc func resetInstallStatistics() {
        // A private store, so that only the database changes. `LocalPixelDataStore.shared` keeps the values until the
        // app quits. If it lost them now, `StatisticsLoader` would request install statistics again at the next page
        // load, and the next launch would not be a first launch.
        let pixelDataStore = LocalPixelDataStore(database: Application.appDelegate.database.db)
        pixelDataStore.removeValue(forKey: "stats.atb.key")
        pixelDataStore.removeValue(forKey: "stats.installdate.key")
        pixelDataStore.removeValue(forKey: "stats.retentionatb.key")
        pixelDataStore.removeValue(forKey: "stats.appretentionatb.key")
        pixelDataStore.removeValue(forKey: "stats.appretentionatb.last.request.key")
        pixelDataStore.removeValue(forKey: "stats.variant.key")
    }

    @objc func resetVPNUpsell() {
        // Clear VPN upsell state
        vpnUpsellUserDefaultsPersistor.legacyPopoverViewed = false
        vpnUpsellUserDefaultsPersistor.legacyUpsellDismissed = false
        vpnUpsellUserDefaultsPersistor.legacyFirstPinnedDate = nil
        // Store a user defaults flag so that AppDelegate initializes VPNUpsellVisibilityManager with a 10 second timer instead of 10 minutes
        vpnUpsellUserDefaultsPersistor.expectedUpsellTimeInterval = 10
        promoService?.undismiss(promoId: PromoServiceFactory.vpnUpsellToolbarButtonPromoID, clearHistory: true)
        promoService?.undismiss(promoId: PromoServiceFactory.vpnUpsellDotBadgePromoID, clearHistory: true)
    }
}

extension MainViewController {

    private var isWindowClosingAndBurning: Bool {
        (view.window?.windowController as? MainWindowController)?.isClosingAndBurning == true
    }

    /// Finds currently active Tab even if it's playing a Full Screen video
    private func getActiveTabAndIndex() -> (tab: Tab, index: TabIndex)? {
        // A Fire Window can remain key during its closing animation after its last tab is removed.
        guard !isWindowClosingAndBurning else {
            return nil
        }

        var tab: Tab? {
            // popup windows don‘t get to lastKeyMainWindowController so try getting their WindowController directly from a key window
            if let window = self.view.window,
               let mainWindowController = window.nextResponder as? MainWindowController,
               let tab = mainWindowController.activeTab {
                return tab
            }
            return Application.appDelegate.windowControllersManager.lastKeyMainWindowController?.activeTab
        }
        guard let tab else {
            assertionFailure("Could not get currently active Tab")
            return nil
        }
        guard let index = tabCollectionViewModel.indexInAllTabs(of: tab) else {
            assertionFailure("Could not get Tab index")
            return nil
        }
        return (tab, index)
    }

    var activeTabViewModel: TabViewModel? {
        getActiveTabAndIndex().flatMap { tabCollectionViewModel.tabViewModel(at: $0.index) }
    }

    func makeKeyIfNeeded() {
        if view.window?.isKeyWindow != true {
            view.window?.makeKeyAndOrderFront(nil)
        }
    }

    // MARK: - Main Menu

    @objc func openPreferences(_ sender: Any?) {
        makeKeyIfNeeded()
        browserTabViewController.openNewTab(with: .anySettingsPane)
    }

    // MARK: - File

    @objc func newTab(_ sender: Any?) {
        makeKeyIfNeeded()
        tabBarViewController.tabCollectionViewModel.insertOrAppendNewTab()
    }

    @objc func openLocation(_ sender: Any?) {
        makeKeyIfNeeded()
        guard let addressBarTextField = navigationBarViewController.addressBarViewController?.addressBarTextField else {
            Logger.general.error("MainViewController: Cannot reference address bar text field")
            return
        }

        // If the address bar is already the first responder it means that the user is editing the URL and wants to select the whole url.
        if addressBarTextField.isFirstResponder {
            addressBarTextField.selectText(nil)
        } else {
            addressBarTextField.makeMeFirstResponder()
        }
    }

    @objc func closeTab(_ sender: Any?) {
        guard let (tab, index) = getActiveTabAndIndex() else { return }
        makeKeyIfNeeded()
        let currentEvent = NSApp.currentEvent

        if sender is NSMenuItem,
           let currentEvent,
           currentEvent.keyEquivalent == [.command, "w"] {
            if featureFlagger.isFeatureOn(.warnBeforeQuit),
               aiChatCoordinator.isChatFloating(for: tab.uuid) {
                showFloatingAIChatShortcutCloseConfirmation(at: index, currentEvent: currentEvent) { [weak self] in
                    guard let self else { return }
                    self.aiChatCoordinator.closeFloatingWindow(for: tab.uuid)
                    self.tabCollectionViewModel.close(at: index)
                }
                return
            }

            if case .pinned(let pinnedIndex) = index {
                if featureFlagger.isFeatureOn(.warnBeforeQuit) {
                    if tabsPreferences.warnBeforeClosingPinnedTabs {
                        showPinnedTabCloseConfirmation(atPinnedIndex: pinnedIndex, currentEvent: currentEvent) { [weak self] in
                            guard let self else { return }
                            self.aiChatCoordinator.closeFloatingWindow(for: tab.uuid)
                            self.tabCollectionViewModel.close(at: .pinned(pinnedIndex))
                        }
                        return
                    }

                    aiChatCoordinator.closeFloatingWindow(for: tab.uuid)
                    tabCollectionViewModel.close(at: index)
                    return
                }

                if tabCollectionViewModel.tabCollection.tabs.isEmpty {
                    view.window?.performClose(sender)
                } else {
                    tab.stopAllMediaAndLoading()
                    tabCollectionViewModel.select(at: .unpinned(0))
                }
                return
            }
        }

        // Reuse tab-bar warn-before flow for keyboard/menu close paths.
        if tabBarViewController.tryPresentWarnBeforeCloseForFloatingAIChatIfNeeded(for: index) {
            return
        }

        aiChatCoordinator.closeFloatingWindow(for: tab.uuid)
        tabCollectionViewModel.close(at: index)
    }

    @MainActor
    private func showFloatingAIChatShortcutCloseConfirmation(
        at index: TabIndex,
        currentEvent: NSEvent,
        onProceed: @escaping () -> Void
    ) {
        let shouldShowDontShowAgainForPinnedTab: Bool
        switch index {
        case .pinned:
            shouldShowDontShowAgainForPinnedTab = tabsPreferences.warnBeforeClosingPinnedTabs
        case .unpinned:
            shouldShowDontShowAgainForPinnedTab = false
        }

        let isWarningEnabled: () -> Bool = shouldShowDontShowAgainForPinnedTab
            ? { [tabsPreferences] in tabsPreferences.warnBeforeClosingPinnedTabs }
            : { true }

        guard let manager = WarnBeforeQuitManager(
            currentEvent: currentEvent,
            action: .closeTabWithFloatingAIChat,
            isWarningEnabled: isWarningEnabled,
            isPhysicalKeyPress: WarnBeforeQuitManager.makePhysicalKeyPressCheck(for: currentEvent)
        ) else {
            return
        }

        let buttonHandlers: [WarnBeforeButtonRole: () -> Void]
        if shouldShowDontShowAgainForPinnedTab {
            buttonHandlers = [.dontShowAgain: { [tabsPreferences] in
                tabsPreferences.warnBeforeClosingPinnedTabs = false
            }]
        } else {
            buttonHandlers = [:]
        }

        let presenter = WarnBeforeQuitOverlayPresenter(
            action: .closeTabWithFloatingAIChat,
            buttonHandlers: buttonHandlers,
            onHoverChange: { [weak manager] isHovering in
                manager?.setMouseHovering(isHovering)
            },
            anchorViewProvider: { [weak self] in
                guard let self else { return nil }
                switch index {
                case .pinned(let pinnedIndex):
                    return self.tabBarViewController.cell(forPinnedTabAt: pinnedIndex)
                case .unpinned(let unpinnedIndex):
                    return self.tabBarViewController.cell(forTabAt: unpinnedIndex)
                }
            }
        )
        runKeyboardWarnBeforeConfirmationFlow(manager: manager, presenter: presenter, onProceed: onProceed)
    }

    /// Shows the pinned tab close confirmation overlay
    /// - Parameters:
    ///   - pinnedIndex: The index of the pinned tab
    ///   - currentEvent: The current keyboard event
    ///   - onProceed: Callback invoked only when user confirmation resolves to proceed.
    @MainActor
    private func showPinnedTabCloseConfirmation(
        atPinnedIndex pinnedIndex: Int,
        currentEvent: NSEvent,
        onProceed: @escaping () -> Void
    ) {
        guard let manager = WarnBeforeQuitManager(
            currentEvent: currentEvent,
            action: .closePinnedTab,
            isWarningEnabled: { [tabsPreferences] in tabsPreferences.warnBeforeClosingPinnedTabs },
            isPhysicalKeyPress: WarnBeforeQuitManager.makePhysicalKeyPressCheck(for: currentEvent)
        ) else {
            return
        }

        let presenter = WarnBeforeQuitOverlayPresenter(
            action: .closePinnedTab,
            buttonHandlers: [.dontShowAgain: { [tabsPreferences] in
                tabsPreferences.warnBeforeClosingPinnedTabs = false
            }],
            onHoverChange: { [weak manager] isHovering in
                manager?.setMouseHovering(isHovering)
            },
            anchorViewProvider: { [weak self] in
                self?.tabBarViewController.cell(forPinnedTabAt: pinnedIndex)
            }
        )
        runKeyboardWarnBeforeConfirmationFlow(manager: manager, presenter: presenter, onProceed: onProceed)
    }

    /// Executes the keyboard-initiated WarnBefore flow using the legacy ordering
    /// (subscribe -> shouldTerminate -> onProceed -> deciderSequenceCompleted),
    /// which keeps Cmd+W key-repeat handling behavior stable.
    private func runKeyboardWarnBeforeConfirmationFlow(
        manager: WarnBeforeQuitManager,
        presenter: WarnBeforeQuitOverlayPresenter,
        onProceed: @escaping @MainActor () -> Void
    ) {
        presenter.subscribe(to: manager.stateStream)
        switch manager.shouldTerminate(isAsync: false) {
        case .sync(let decision):
            let shouldProceed = decision == .next
            if shouldProceed {
                onProceed()
            }
            manager.deciderSequenceCompleted(shouldProceed: shouldProceed)
        case .async(let task):
            Task { @MainActor in
                let decision = await task.value
                let shouldProceed = decision == .next
                if shouldProceed {
                    onProceed()
                }
                await Task.yield()
                manager.deciderSequenceCompleted(shouldProceed: shouldProceed)
            }
        }
    }

    // MARK: - View

    @objc func reloadPage(_ sender: Any) {
        makeKeyIfNeeded()
        activeTabViewModel?.reload()
    }

    @objc func stopLoadingPage(_ sender: Any) {
        getActiveTabAndIndex()?.tab.stopLoading()
    }

    @objc func zoomIn(_ sender: Any) {
        performZoomIn(entryPoint: .forMainMenuBarZoomAction)
    }

    func performZoomIn(entryPoint: WebViewZoomEntryPoint) {
        activeTabViewModel?.zoomIn(entryPoint: entryPoint)
        navigationBarViewController.addressBarViewController?.addressBarButtonsViewController?.openZoomPopover(source: .menu)
    }

    @objc func zoomOut(_ sender: Any) {
        performZoomOut(entryPoint: .forMainMenuBarZoomAction)
    }

    func performZoomOut(entryPoint: WebViewZoomEntryPoint) {
        activeTabViewModel?.zoomOut(entryPoint: entryPoint)
        navigationBarViewController.addressBarViewController?.addressBarButtonsViewController?.openZoomPopover(source: .menu)
    }

    @objc func actualSize(_ sender: Any) {
        performActualSize(entryPoint: .actualSize)
    }

    func performActualSize(entryPoint: WebViewZoomEntryPoint) {
        activeTabViewModel?.resetZoom(entryPoint: entryPoint)
    }

    @objc func summarize(_ sender: Any) {
        Task {
            guard let selection = await selectedTextInActiveTab(), isActiveTab(selection.tab) else { return }
            let request = AIChatTextSummarizationRequest(
                text: selection.text,
                websiteURL: selection.tab.webView.url,
                websiteTitle: selection.tab.webView.title,
                source: .keyboardShortcut
            )
            aiChatSummarizer.summarize(request)
        }
    }

    @objc func askAboutSelection(_ sender: Any) {
        Task {
            guard let selection = await selectedTextInActiveTab(), isActiveTab(selection.tab) else { return }
            aiChatSelectionContextAttacher.attach(text: selection.text, url: selection.tab.webView.url, source: .keyboardShortcut)
        }
    }

    @objc func translateSelection(_ sender: Any) {
        Task {
            guard let selection = await selectedTextInActiveTab() else { return }
            let request = await AIChatTextTranslationRequest.make(text: selection.text, in: selection.tab.webView, tld: Application.appDelegate.tld, source: .keyboardShortcut)
            guard isActiveTab(selection.tab) else { return }
            aiChatTranslator.translate(request)
        }
    }

    private func selectedTextInActiveTab() async -> (text: String, tab: Tab)? {
        guard let tab = getActiveTabAndIndex()?.tab else { return nil }
        do {
            let selectedText: String? = try await tab.webView.evaluateJavaScript("window.getSelection().toString()")
            guard let selectedText, !selectedText.isEmpty else {
                return nil
            }
            return (selectedText, tab)
        } catch {
            Logger.aiChat.error("Failed to get selected text from the webView")
            return nil
        }
    }

    /// The selection actions act on the current tab's chat, so a tab switch during an `await` must cancel them.
    private func isActiveTab(_ tab: Tab) -> Bool {
        getActiveTabAndIndex()?.tab === tab
    }

    @objc func toggleDownloads(_ sender: Any) {
        var navigationBarViewController = self.navigationBarViewController
        if isInPopUpWindow {
            if let vc = Application.appDelegate.windowControllersManager.lastKeyMainWindowController?.mainViewController.navigationBarViewController {
                navigationBarViewController = vc
            } else {
                WindowsManager.openNewWindow(with: Tab(content: .newtab))
                guard let wc = Application.appDelegate.windowControllersManager.mainWindowControllers.first(where: { $0.window?.isPopUpWindow == false }) else {
                    return
                }
                navigationBarViewController = wc.mainViewController.navigationBarViewController
            }
            navigationBarViewController.view.window?.makeKeyAndOrderFront(nil)
        }
        navigationBarViewController.toggleDownloadsPopover(keepButtonVisible: sender is NSMenuItem /* keep button visible for some time on Cmd+J */)
    }

    @objc func toggleBookmarksBarFromMenu(_ sender: Any) {
        // Leaving this keyboard shortcut in place.  When toggled on it will use the previously set appearence which defaults to "always".
        //  If the user sets it to "new tabs only" somewhere (e.g. preferences), then it'll be that.
        guard let mainVC = Application.appDelegate.windowControllersManager.lastKeyMainWindowController?.mainViewController else { return }

        let prefs = NSApp.delegateTyped.appearancePreferences
        if prefs.showBookmarksBar && prefs.bookmarksBarAppearance == .newTabOnly {
            // show bookmarks bar but don't change the setting
            mainVC.toggleBookmarksBarVisibility()
        } else {
            prefs.showBookmarksBar.toggle()
        }
    }

    @objc func toggleDuckAIChromeButtonVisibility(_ sender: Any?) {
        guard featureFlagger.isFeatureOn(.aiChatChromeSidebar) else { return }
        duckAIChromeButtonsVisibilityManager.toggleVisibility(for: .duckAI)
    }

    @objc func toggleDuckAIChromeSidebarButtonVisibility(_ sender: Any?) {
        guard featureFlagger.isFeatureOn(.aiChatChromeSidebar) else { return }
        duckAIChromeButtonsVisibilityManager.toggleVisibility(for: .sidebar)
    }

    @objc func toggleDuckAISidebar(_ sender: Any?) {
        guard featureFlagger.isFeatureOn(.aiChatChromeSidebar),
              aiChatMenuConfig.shouldDisplayAnyAIChatFeature else { return }
        // Always a plain open/close, no page attach — even in menu-button layout. Only the tab-bar
        // "Ask About Page" item attaches the current page.
        if !tabBarViewController.isDuckAIChatPresented {
            NSApp.delegateTyped.aiChatConversationSourceHandler.setData(.mainMenuSidebar)
        }
        aiChatCoordinator.toggleSidebar()
    }

    @objc func toggleShowTabsVerticallyFromMenu(_ sender: Any?) {
        let appearancePreferences = NSApp.delegateTyped.appearancePreferences
        appearancePreferences.setShowTabsInSidebar(!appearancePreferences.showTabsInSidebar, source: .mainMenu)
    }

    /// The View menu and ⌘B unfurl the sidebar as the toolbar button does.
    @objc func toggleTabSidebar(_ sender: Any?) {
        tabSidebarViewController?.handle(.toggle, source: .mainMenu, animated: true)
    }

    /// Duck.ai → Ask About Page / Close Sidebar (⌥⌘L in menu-button layout): toggles the Duck.ai chat —
    /// closes it if presented (sidebar or floating), otherwise opens the sidebar with the current page
    /// attached. Routed through the responder chain so it targets the key window reliably.
    @objc func askAboutPage(_ sender: Any?) {
        guard featureFlagger.isFeatureOn(.aiChatChromeSidebar),
              featureFlagger.isFeatureOn(.aiChatChromeMenuButton),
              aiChatMenuConfig.shouldDisplayAnyAIChatFeature else { return }
        if tabBarViewController.isDuckAIChatPresented {
            tabBarViewController.closeDuckAIChat()
        } else {
            tabBarViewController.openDuckAISidebarWithPageAttachment(conversationSource: .mainMenuAskAboutPage,
                                                                     sidebarOpenSource: .mainMenuAskAboutPage)
        }
    }

    @objc func toggleAutofillShortcut(_ sender: Any) {
        pinningManager.togglePinning(for: .autofill)
    }

    @objc func toggleBookmarksShortcut(_ sender: Any) {
        pinningManager.togglePinning(for: .bookmarks)
    }

    @objc func toggleDownloadsShortcut(_ sender: Any) {
        pinningManager.togglePinning(for: .downloads)
    }

    @objc func toggleShareShortcut(_ sender: Any) {
        pinningManager.togglePinning(for: .share)
    }

    @objc func toggleNetworkProtectionShortcut(_ sender: Any) {
        pinningManager.togglePinning(for: .networkProtection)
    }

    // MARK: - History

    @objc func back(_ sender: Any?) {
        makeKeyIfNeeded()
        getActiveTabAndIndex()?.tab.goBack()
    }

    @objc func forward(_ sender: Any?) {
        makeKeyIfNeeded()
        getActiveTabAndIndex()?.tab.goForward()
    }

    @objc func home(_ sender: Any?) {
        guard !isInPopUpWindow,
              let (tab, _) = getActiveTabAndIndex(), tab === tabCollectionViewModel.selectedTab else {

            browserTabViewController.openNewTab(with: .newtab)
            return
        }
        makeKeyIfNeeded()
        tab.openHomePage()
    }

    @objc func openHistoryEntryVisit(_ sender: NSMenuItem) {
        guard let visit = sender.representedObject as? Visit,
              let historyEntry = visit.historyEntry else {
            assertionFailure("Wrong represented object")
            return
        }

        makeKeyIfNeeded()

        Application.appDelegate.windowControllersManager.open(historyEntry, target: view.window, with: NSApp.currentEvent)
    }

    @objc func fireButtonAction(_ sender: NSButton) {
        DispatchQueue.main.async {
            self.fireCoordinator.fireButtonAction()
            let pixelReporter = OnboardingPixelReporter()
            pixelReporter.measureFireButtonPressed()
        }
    }

    // MARK: - Bookmarks

    @objc func bookmarkThisPage(_ sender: Any) {
        guard let tabIndex = getActiveTabAndIndex()?.index else { return }
        if tabCollectionViewModel.selectedTabIndex != tabIndex {
            tabCollectionViewModel.select(at: tabIndex)
        }
        makeKeyIfNeeded()

        navigationBarViewController
            .addressBarViewController?
            .addressBarButtonsViewController?
            .openBookmarkPopover(setFavorite: false, accessPoint: .init(sender: sender, default: .moreMenu))
    }

    @objc func bookmarkAllOpenTabs(_ sender: Any) {
        let websitesInfo = tabCollectionViewModel.tabCollection.tabs.compactMap(WebsiteInfo.init)
        BookmarksDialogViewFactory.makeBookmarkAllOpenTabsView(websitesInfo: websitesInfo, bookmarkManager: bookmarkManager).show()
    }

    @objc func favoriteThisPage(_ sender: Any) {
        guard let tabIndex = getActiveTabAndIndex()?.index else { return }
        if tabCollectionViewModel.selectedTabIndex != tabIndex {
            tabCollectionViewModel.select(at: tabIndex)
        }
        makeKeyIfNeeded()

        navigationBarViewController
            .addressBarViewController?
            .addressBarButtonsViewController?
            .openBookmarkPopover(setFavorite: true, accessPoint: .init(sender: sender, default: .moreMenu))
    }

    @objc func openBookmark(_ sender: Any?) {
        guard let menuItem = sender as? NSMenuItem else {
            Logger.general.error("MainViewController: Casting to menu item failed")
            return
        }
        guard let bookmark = menuItem.representedObject as? Bookmark else {
            assertionFailure("Unexpected type of menuItem.representedObject: \(type(of: menuItem.representedObject))")
            return
        }

        PixelKit.fire(NavigationEngagementPixel.navigateToBookmark(source: .menu, isFavorite: bookmark.isFavorite))

        makeKeyIfNeeded()

        Application.appDelegate.windowControllersManager.open(bookmark, target: view.window, with: NSApp.currentEvent)
    }

    @objc func openAllInTabs(_ sender: Any?) {
        guard let menuItem = sender as? NSMenuItem else {
            Logger.general.error("MainViewController: Casting to menu item failed")
            return
        }

        guard let models = menuItem.representedObject as? [BookmarkViewModel] else {
            return
        }

        let tabs = models.compactMap { model -> Tab? in
            guard let bookmark = model.entity as? Bookmark,
                  let url = bookmark.urlObject else {
                return nil
            }

            return Tab(content: .url(url, source: .bookmark(isFavorite: bookmark.isFavorite)),
                       shouldLoadInBackground: true,
                       burnerMode: tabCollectionViewModel.burnerMode)
        }
        tabCollectionViewModel.append(tabs: tabs, andSelect: true)
    }

    @objc func showManageBookmarks(_ sender: Any?) {
        makeKeyIfNeeded()
        browserTabViewController.openNewTab(with: .bookmarks)
    }

    @objc func inspectFavicons(_ sender: Any?) {
        makeKeyIfNeeded()
        browserTabViewController.openNewTab(with: .url(.favicons, source: .ui))
    }

    @objc func inspectPermissions(_ sender: Any?) {
        makeKeyIfNeeded()
        browserTabViewController.openNewTab(with: .url(.permissions, source: .ui))
    }

    @objc func debugShowPageSignals(_ sender: Any?) {
        let signals = tabCollectionViewModel.selectedTabViewModel?.tab.pageSignals?.pageSignals
        let alert = PageSignalsAlert(signals: signals)
        alert.runModal()
    }

    @objc func debugVerifyDNSBlocking(_ sender: Any?) {
        let host = tabCollectionViewModel.selectedTabViewModel?.tab.content.urlForWebView?.host

        Task { @MainActor in
            let alert = NSAlert()
            alert.messageText = "DNS Blocking"

            if let host {
                let resolution = await DNSBlockDetector().resolution(for: host)
                alert.informativeText = "\(host): \(resolution.rawValue)"
            } else {
                alert.informativeText = "The current tab has no site loaded."
            }

            await alert.runModal()
        }
    }

    @objc func debugShowCookiePopupProtectionOptInDialog(_ sender: Any?) {
        browserTabViewController.showCookiePopupProtectionOptInDialog()
    }

    @objc func debugResetCookiePopupProtectionOptInLaunchFlag(_ sender: Any?) {
        NSApp.delegateTyped.promoService?.undismiss(promoId: PromoServiceFactory.cookiePopupProtectionOptInPromoID, clearHistory: true)
        CookiePopupProtectionOptInPromptStore(keyValueStore: Application.appDelegate.keyValueStore).reset()
    }

    @objc func showHistory(_ sender: Any?) {
        makeKeyIfNeeded()
        browserTabViewController.openNewTab(with: .anyHistoryPane)
        if let menuItem = sender as? NSMenuItem {
            if menuItem.representedObject as? HistoryMenu.Location == .moreOptionsMenu {
                PixelKit.fire(HistoryViewPixel.historyPageShown(.sideMenu), frequency: .dailyAndStandard)
            } else {
                PixelKit.fire(HistoryViewPixel.historyPageShown(.topMenu), frequency: .dailyAndStandard)
            }
        }
    }

    // MARK: - Window

    @objc func showPreviousTab(_ sender: Any?) {
        makeKeyIfNeeded()
        guard let (tab, index) = getActiveTabAndIndex() else { return }
        if tabCollectionViewModel.selectedTab !== tab {
            tabCollectionViewModel.select(at: index)
        }
        tabCollectionViewModel.selectPrevious()
    }

    @objc func showNextTab(_ sender: Any?) {
        guard let (tab, index) = getActiveTabAndIndex() else { return }
        makeKeyIfNeeded()

        if tabCollectionViewModel.selectedTab !== tab {
            tabCollectionViewModel.select(at: index)
        }
        tabCollectionViewModel.selectNext()
    }

    @objc func showTab(_ sender: Any?) {
        makeKeyIfNeeded()
        guard let sender = sender as? NSMenuItem else {
            Logger.general.error("MainViewController: Casting to NSMenuItem failed")
            return
        }
        guard let keyEquivalent = Int(sender.keyEquivalent), keyEquivalent >= 0 && keyEquivalent <= 9 else {
            Logger.general.error("MainViewController: Key equivalent is not correct for tab selection")
            return
        }
        let index = keyEquivalent - 1
        if keyEquivalent == 9 {
            tabCollectionViewModel.select(at: .last(in: tabCollectionViewModel))
        } else if index < tabCollectionViewModel.allTabsCount {
            tabCollectionViewModel.select(at: .at(index, in: tabCollectionViewModel))
        }
    }

    @objc func moveTabToNewWindow(_ sender: Any?) {
        guard let (tab, index) = getActiveTabAndIndex() else { return }

        guard let oldWebExtensionIndex = tabCollectionViewModel.webExtensionIndex(for: index) else { return }
        var destinationWindow: NSWindow?

        // The tab moves to a new window; it isn't closed and reopened.
        TabCollectionViewModel.withWebExtensionTabLifecycleEventsSuppressed {
            tabCollectionViewModel.remove(at: index)
            destinationWindow = WindowsManager.openNewWindow(with: tab)
        }
        guard let destinationWindow else {
            assertionFailure("Failed to open new window")
            return
        }
        tabCollectionViewModel.notifyWebExtensionTabMoved(tab, from: oldWebExtensionIndex)
    }

    @objc func newTabNextToActive(_ sender: Any?) {
        guard let (tab, _) = getActiveTabAndIndex() else { return }

        tabCollectionViewModel.insertNewTab(after: tab, with: .newtab, selected: true)
    }

    @objc func duplicateTab(_ sender: Any?) {
        guard let (_, index) = getActiveTabAndIndex() else { return }

        tabCollectionViewModel.duplicateTab(at: index)
    }

    @objc func pinOrUnpinTab(_ sender: Any?) {
        guard let (_, selectedTabIndex) = getActiveTabAndIndex() else { return }

        switch selectedTabIndex {
        case .pinned(let index):
            tabCollectionViewModel.unpinTab(at: index)
        case .unpinned(let index):
            tabCollectionViewModel.pinTab(at: index)

            tabBarViewController.presentPinnedTabsDiscoveryPopoverIfNecessary()
        }
    }

    @objc func mergeAllWindows(_ sender: Any?) {
        guard let mainWindowController = Application.appDelegate.windowControllersManager.lastKeyMainWindowController else { return }
        assert(!self.isBurner)

        let otherWindowControllers = Application.appDelegate.windowControllersManager.mainWindowControllers.filter {
            $0 !== mainWindowController && $0.mainViewController.isBurner == false
        }
        let excludedWindowControllers = Application.appDelegate.windowControllersManager.mainWindowControllers.filter {
            $0 === mainWindowController || $0.mainViewController.isBurner == true
        }

        let otherMainViewControllers = otherWindowControllers.compactMap { $0.mainViewController }
        let otherTabCollectionViewModels = otherMainViewControllers.map { $0.tabCollectionViewModel }
        let otherTabs = otherTabCollectionViewModels.flatMap { $0.tabCollection.tabs }
        let otherLocalHistoryOfRemovedTabs = Set(otherTabCollectionViewModels.flatMap { $0.tabCollection.localHistoryOfRemovedTabs })
        let movedWebExtensionTabs = otherWindowControllers.flatMap { windowController in
            let viewModel = windowController.mainViewController.tabCollectionViewModel
            return viewModel.tabCollection.tabs.enumerated().compactMap { index, tab -> (Tab, Int, TabCollectionViewModel)? in
                guard case .loaded(let tab) = tab,
                      let oldIndex = viewModel.webExtensionIndex(for: .unpinned(index)) else { return nil }
                return (tab, oldIndex, viewModel)
            }
        }

        // The merged tabs stay alive under the same identity; they aren't newly opened.
        TabCollectionViewModel.withWebExtensionTabLifecycleEventsSuppressed {
            tabCollectionViewModel.append(tabs: otherTabs, andSelect: false)
        }
        tabCollectionViewModel.tabCollection.localHistoryOfRemovedTabs += otherLocalHistoryOfRemovedTabs

        // Tabs from `otherTabCollectionViewModels` were moved to `tabCollectionViewModel`
        // clear the collection models so they are empty at `deinit` and no deinit checks assert.
        otherTabCollectionViewModels.forEach { $0.clearAfterMerge() }

        for (tab, oldIndex, sourceViewModel) in movedWebExtensionTabs {
            sourceViewModel.notifyWebExtensionTabMoved(tab, from: oldIndex)
        }

        // Close the now-empty source windows last. Closing them while they still held the tabs would
        // let WebKit tear the (still-registered) moved tabs down together with their old window.
        WindowsManager.closeWindows(except: excludedWindowControllers.compactMap(\.window))
    }

    // MARK: - Printing

    @objc func printWebView(_ sender: Any?) {
        let pdfHUD = (sender as? NSMenuItem)?.pdfHudRepresentedObject // if printing a PDF (may be from a frame context menu)
        getActiveTabAndIndex()?.tab.print(pdfHUD: pdfHUD)
    }

    // MARK: - Saving

    @objc func saveAs(_ sender: Any) {
        let pdfHUD = (sender as? NSMenuItem)?.pdfHudRepresentedObject // if saving a PDF (may be from a frame context menu)
        getActiveTabAndIndex()?.tab.saveWebContent(pdfHUD: pdfHUD, location: .prompt)
    }

    // MARK: - Debug

    private static let debugTabURLs: [URL] = [
        .duckDuckGo,
        URL(string: "https://www.apple.com")!,
        URL(string: "https://www.microsoft.com")!,
        URL(string: "https://www.google.com")!,
        URL(string: "https://www.nasa.gov")!,
        URL(string: "https://github.com/")!,
    ]

    @objc func addDebugTabs(_ sender: AnyObject) {
        let numberOfTabs = sender.representedObject as? Int ?? 1
        let urls = Self.debugTabURLs
        (0..<numberOfTabs).forEach { i in
            let url = urls[i % urls.count]
            let unloaded = UnloadedTab(content: .url(url, credential: nil, source: .ui),
                                         title: url.host ?? url.absoluteString,
                                         burnerMode: tabCollectionViewModel.burnerMode)
            tabCollectionViewModel.tabCollection.append(tab: .unloaded(unloaded))
        }
        // Notify the delegate so the collection view reloads before we select
        tabCollectionViewModel.delegate?.tabCollectionViewModelDidMultipleChanges(tabCollectionViewModel)
        let lastIndex = tabCollectionViewModel.tabs.count - 1
        tabCollectionViewModel.select(at: .unpinned(lastIndex))

        // Trigger background materialization of unloaded tabs
        tabCollectionViewModel.setUpLazyLoadingIfNeeded(force: true)
    }

    @objc func debugShiftCardImpression(_ sender: Any?) {
        let persistor = NewTabPageNextStepsCardsPersistor(keyValueStore: NSApp.delegateTyped.keyValueStore)
        let debugPersistor = NewTabPageNextStepsCardsDebugPersistor()
        guard let card = debugPersistor.debugVisibleCards.first else { return }
        persistor.setTimesShown(NewTabPageNextStepsSingleCardProvider.Constants.maxTimesCardShown, for: card)
        NotificationCenter.default.post(name: .newTabPageWebViewDidAppear, object: nil)
    }

    @objc func debugShiftNewTabOpeningDate(_ sender: Any?) {
        let persistor = AppearancePreferencesUserDefaultsPersistor(keyValueStore: NSApp.delegateTyped.keyValueStore)
        persistor.continueSetUpCardsLastDemonstrated = (persistor.continueSetUpCardsLastDemonstrated ?? Date()).addingTimeInterval(-.day)
        NSApp.delegateTyped.appearancePreferences.continueSetUpCardsViewDidAppear()
        NotificationCenter.default.post(name: .newTabPageWebViewDidAppear, object: nil)
    }

    @objc func debugShiftNewTabOpeningDateNtimes(_ sender: Any?) {
        for _ in 0..<NSApp.delegateTyped.appearancePreferences.maxNextStepsCardsDemonstrationDays {
            debugShiftNewTabOpeningDate(sender)
        }
    }

    @objc func crashOnException(_ sender: Any?) {
        DispatchQueue.main.async {
            self.navigationBarViewController.addressBarViewController?.addressBarTextField.suggestionViewController.tableView.view(atColumn: 1, row: .max, makeIfNecessary: false)
        }
    }

    @objc func toggleWatchdog(_ sender: Any?) {
        if NSApp.delegateTyped.watchdog.isRunning {
            NSApp.delegateTyped.watchdog.stop()
        } else {
            NSApp.delegateTyped.watchdog.start()
        }
    }

    @objc func simulateUIHang(_ sender: NSMenuItem) {
        guard let duration = sender.representedObject as? TimeInterval else {
            print("Error: No duration specified for simulateUIHang")
            return
        }

        DispatchQueue.main.async {
            print("Simulating main thread hang for \(duration) seconds...")
            sleep(UInt32(duration))
            print("Main thread is unblocked")
        }
    }

    @MainActor
    @objc func crashAllTabs() {
        let windowControllersManager = Application.appDelegate.windowControllersManager
        for tabCollectionViewModel in windowControllersManager.allTabCollectionViewModels {
            for case let tabViewModel as TabViewModel in tabCollectionViewModel.tabViewModels.values {
                let tab = tabViewModel.tab
                if tab.canKillWebContentProcess {
                    tab.killWebContentProcess()
                }
            }
        }
    }

    @objc func resetPinnedTabs(_ sender: Any?) {
        if tabCollectionViewModel.selectedTabIndex?.isPinnedTab == true, tabCollectionViewModel.tabCollection.tabs.count > 0 {
            tabCollectionViewModel.select(at: .unpinned(0))
        }
        Application.appDelegate.resetPinnedTabs(sender)
    }

    /// The feedback form is otherwise only reachable through a remote message action,
    /// and only for non-internal users, so there is no way to open it by hand.
    @objc func showFeedbackForm(_ sender: Any?) {
        FeedbackPresenter.presentFeedbackForm()
    }

    @objc func showSaveCredentialsPopover(_ sender: Any?) {
#if DEBUG
        NotificationCenter.default.post(name: .ShowSaveCredentialsPopover, object: nil)
#endif
    }

    @objc func showCredentialsSavedPopover(_ sender: Any?) {
#if DEBUG
        NotificationCenter.default.post(name: .ShowCredentialsSavedPopover, object: nil)
#endif
    }

    /// debug menu popup window test
    @objc func showPopUpWindow(_ sender: Any?) {
        let tab = Tab(content: .url(.duckDuckGo, source: .ui),
                      webViewConfiguration: WKWebViewConfiguration(),
                      parentTab: nil,
                      canBeClosedWithBack: false,
                      webViewSize: .zero)

        WindowsManager.openPopUpWindow(with: tab, origin: nil, contentSize: nil)
    }

    @objc func alwaysShowFirstTimeQuitSurvey(_ sender: Any?) {
        let persistor = QuitSurveyUserDefaultsPersistor(keyValueStore: NSApp.delegateTyped.keyValueStore)
        persistor.alwaysShowQuitSurvey = !persistor.alwaysShowQuitSurvey
    }

    @objc func removeUserScripts(_ sender: Any?) {
        tabCollectionViewModel.selectedTab?.userContentController?.cleanUpBeforeClosing()
        tabCollectionViewModel.selectedTab?.reload()
        Logger.general.info("User scripts removed from the current tab")
    }

    @available(macOS 13.5, *)
    @objc func showAllCredentials(_ sender: Any?) {
        let hostingView = NSHostingView(rootView: AutofillCredentialsDebugView())
        hostingView.translatesAutoresizingMaskIntoConstraints = false
        hostingView.frame.size = hostingView.intrinsicContentSize

        let window = NSWindow(
                contentRect: NSRect(x: 0, y: 0, width: 1400, height: 700),
                styleMask: [.titled, .closable, .resizable],
                backing: .buffered, defer: false)

        window.center()
        window.title = "Credentials"
        window.contentView = hostingView
        window.isReleasedWhenClosed = false
        window.makeKeyAndOrderFront(nil)
    }

    // MARK: - Developer Tools

    @objc func toggleDeveloperTools(_ sender: Any?) {
        guard let webView = browserTabViewController.webView else {
            return
        }

        if webView.isInspectorShown == true {
            webView.closeDeveloperTools()
        } else {
            webView.openDeveloperTools()
        }
    }

    @objc func openJavaScriptConsole(_ sender: Any?) {
        browserTabViewController.webView?.openJavaScriptConsole()
    }

    @objc func showPageSource(_ sender: Any?) {
        browserTabViewController.webView?.showPageSource()
    }

    @objc func showPageResources(_ sender: Any?) {
        browserTabViewController.webView?.showPageSource()
    }
}

extension MainViewController: NSMenuItemValidation {

    private static let menuActionsAllowedWhileLocked: Set<Selector?> = [
        #selector(findInPage), #selector(findInPageNext), #selector(findInPagePrevious), #selector(findInPageDone),
        #selector(zoomIn(_:)), #selector(zoomOut(_:)), #selector(actualSize(_:))
    ]

    func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
        guard !isWindowClosingAndBurning else {
            return false
        }

        guard fireViewController.fireViewModel.fire.burningData == nil else {
            return true
        }
        // While onboarding locks the window, only Find and Zoom stay available. Fire's actions are handled by AppDelegate.
        guard allowsUserInteraction || Self.menuActionsAllowedWhileLocked.contains(menuItem.action) else {
            return false
        }
        switch menuItem.action {
        case #selector(MainViewController.toggleShowTabsVerticallyFromMenu(_:)):
            menuItem.state = NSApp.delegateTyped.appearancePreferences.showTabsInSidebar ? .on : .off
            return true

        case #selector(MainViewController.toggleTabSidebar(_:)):
            guard let tabSidebarViewController else { return false }
            menuItem.title = tabSidebarViewController.presentation == .expanded ? UserText.collapseTabSidebar : UserText.expandTabSidebar
            return true

        // Back/Forward
        case #selector(MainViewController.back(_:)):
            return activeTabViewModel?.canGoBack == true
        case #selector(MainViewController.forward(_:)):
            return activeTabViewModel?.canGoForward == true

        case #selector(MainViewController.stopLoadingPage(_:)):
            return activeTabViewModel?.isLoading == true

        case #selector(MainViewController.reloadPage(_:)):
            return activeTabViewModel?.canReload == true

        // Find In Page
        case #selector(findInPage),
             #selector(findInPageNext),
             #selector(findInPagePrevious):
            return activeTabViewModel?.canFindInPage == true // must have content loaded
                && view.window?.isKeyWindow == true // disable in video full screen

        case #selector(findInPageDone):
            return getActiveTabAndIndex()?.tab.findInPage?.isActive == true

        // Location
        case #selector(MainViewController.openLocation(_:)):
            return allowsUserInteraction

        // Zoom
        case #selector(MainViewController.zoomIn(_:)):
            return getActiveTabAndIndex()?.tab.webView.canZoomIn == true
        case #selector(MainViewController.zoomOut(_:)):
            return getActiveTabAndIndex()?.tab.webView.canZoomOut == true
        case #selector(MainViewController.actualSize(_:)):
            return getActiveTabAndIndex()?.tab.webView.canZoomToActualSize == true ||
            getActiveTabAndIndex()?.tab.webView.canResetMagnification == true

        // Bookmarks
        case #selector(MainViewController.bookmarkThisPage(_:)),
             #selector(MainViewController.favoriteThisPage(_:)):
            return activeTabViewModel?.canBeBookmarked == true
        case #selector(MainViewController.bookmarkAllOpenTabs(_:)):
            return tabCollectionViewModel.canBookmarkAllOpenTabs()
        case #selector(MainViewController.openBookmark(_:)),
             #selector(MainViewController.showManageBookmarks(_:)),
            #selector(MainViewController.toggleBookmarksBarFromMenu(_:)):
            return allowsUserInteraction

        // New Tabs
        case #selector(MainViewController.newTab(_:)):
            return allowsUserInteraction

        // Duplicate Tab
        case #selector(MainViewController.duplicateTab(_:)):
            return getActiveTabAndIndex()?.tab.content.canBeDuplicated == true

        // Pin Tab
        case #selector(MainViewController.pinOrUnpinTab(_:)):
            guard getActiveTabAndIndex()?.tab.content.canBePinned == true,
                  tabCollectionViewModel.pinnedTabsManager != nil,
                  !isBurner
            else {
                return false
            }
            if tabCollectionViewModel.selectionIndex?.isUnpinnedTab == true {
                menuItem.title = UserText.pinTab
                return true
            }
            if tabCollectionViewModel.selectionIndex?.isPinnedTab == true {
                menuItem.title = UserText.unpinTab
                return true
            }
            return false

        // Save Content
        case #selector(MainViewController.saveAs(_:)):
            return activeTabViewModel?.canSaveContent == true

        // Preferences:
        case #selector(MainViewController.openPreferences(_:)):
            return allowsUserInteraction

        // Printing
        case #selector(MainViewController.printWebView(_:)):
            return activeTabViewModel?.canPrint == true

        // Merge all windows
        case #selector(MainViewController.mergeAllWindows(_:)):
            return Application.appDelegate.windowControllersManager.mainWindowControllers.filter({ !$0.mainViewController.isBurner }).count > 1 && !self.isBurner

        // Move Tab to New Window, Select Next/Prev Tab
        case #selector(MainViewController.moveTabToNewWindow(_:)):
            return tabCollectionViewModel.canMoveSelectedTabToNewWindow()

        case #selector(MainViewController.showNextTab(_:)),
             #selector(MainViewController.showPreviousTab(_:)):
            return tabCollectionViewModel.allTabsCount > 1

        // Developer Tools
        case #selector(MainViewController.toggleDeveloperTools(_:)):
            let isInspectorShown = getActiveTabAndIndex()?.tab.webView.isInspectorShown ?? false
            menuItem.title = isInspectorShown ? UserText.closeDeveloperTools : UserText.openDeveloperTools
            fallthrough
        case #selector(MainViewController.openJavaScriptConsole(_:)),
             #selector(MainViewController.showPageSource(_:)),
             #selector(MainViewController.showPageResources(_:)):
            let canReload = activeTabViewModel?.canReload == true
            let isHTMLNewTabPage = activeTabViewModel?.tab.content == .newtab && !isBurner
            let isHistoryView = activeTabViewModel?.tab.content.isHistory == true
            return canReload || isHTMLNewTabPage || isHistoryView

        case #selector(MainViewController.toggleDownloads(_:)):
            let isDownloadsPopoverShown = self.navigationBarViewController.isDownloadsPopoverShown
            menuItem.title = isDownloadsPopoverShown ? UserText.closeDownloads : UserText.openDownloads

            return allowsUserInteraction

        case #selector(MainViewController.summarize(_:)):
            return aiChatMenuConfig.shouldDisplaySummarizationMenuItem

        case #selector(MainViewController.askAboutSelection(_:)):
            return aiChatMenuConfig.shouldDisplaySelectionContextMenuItem

        case #selector(MainViewController.translateSelection(_:)):
            return aiChatMenuConfig.shouldDisplayTranslationMenuItem

        case #selector(MainViewController.toggleDuckAISidebar(_:)):
            let isOpen = aiChatCoordinator.isSidebarOpenForCurrentTab()
            menuItem.title = isOpen ? UserText.aiChatHideSidebar : UserText.aiChatShowSidebar
            return true

        default:
            return true
        }
    }
}

extension AppDelegate: NSMenuItemValidation {

    func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
        switch menuItem.action {
        case #selector(AppDelegate.closeAllWindows(_:)):
            return isDisplayingOneOrMoreWindows

        case #selector(AppDelegate.newWindow(_:)):
            return isUserInteractionAllowed || !isDisplayingOneOrMoreWindows

        case #selector(AppDelegate.openFailureURLSchemeDemoDebugPage(_:)),
            #selector(AppDelegate.openFailureURLSchemeAlternatingFailuresDebugPage(_:)),
            #selector(AppDelegate.openFailureURLSchemeNotConnectedQueryDebugPage(_:)),
            #selector(AppDelegate.openFailureURLSchemeHostNotFoundQueryDebugPage(_:)):
            guard featureFlagger.isFeatureOn(.debugURLScheme) else { return false }
            return isUserInteractionAllowed || !isDisplayingOneOrMoreWindows

        case #selector(AppDelegate.newBurnerWindow(_:)),
            #selector(AppDelegate.openFile(_:)),
            #selector(AppDelegate.openLocation(_:)),
            #selector(AppDelegate.openPreferences),
            #selector(AppDelegate.showManageBookmarks(_:)),
            #selector(AppDelegate.openImportBrowserDataWindow(_:)),
            #selector(AppDelegate.openImportBookmarksWindow(_:)),
            #selector(AppDelegate.openImportPasswordsWindow(_:)),
            #selector(AppDelegate.recentlyClosedAction(_:)),
            #selector(AppDelegate.openHistoryEntryVisit(_:)),
            #selector(AppDelegate.showReleaseNotes(_:)),
            #selector(AppDelegate.showWhatIsNew(_:)):
            return isUserInteractionAllowed

        // Reopen Last Removed Tab
        case #selector(AppDelegate.reopenLastClosedTab(_:)):
            return isUserInteractionAllowed && recentlyClosedCoordinator.canReopenRecentlyClosedTab

        // Reopen All Windows and Tabs From Last Session
        case #selector(AppDelegate.reopenAllWindowsFromLastSession(_:)):
            return isUserInteractionAllowed && stateRestorationManager.canRestoreLastSessionState

        // Enables and disables export bookmarks items
        case #selector(AppDelegate.openExportBookmarks(_:)):
            return bookmarkManager.list?.totalBookmarks != 0

        // Enables and disables export passwords items
        case #selector(AppDelegate.openExportLogins(_:)):
            return areTherePasswords

        case #selector(AppDelegate.openReportBrokenSite(_:)):
            return Application.appDelegate.windowControllersManager.selectedTab?.canReportBrokenSite ?? false

        default:
            return true
        }
    }

    @MainActor
    private var isDisplayingOneOrMoreWindows: Bool {
        Application.appDelegate.windowControllersManager.mainWindowControllers.count > 0
    }

    @MainActor
    private var isUserInteractionAllowed: Bool {
        !windowControllersManager.userInteractionLock.isLocked
    }

    private var areTherePasswords: Bool {
        let vault = try? AutofillSecureVaultFactory.makeVault(reporter: SecureVaultReporter.shared)
        guard let vault else {
            return false
        }
        let accounts = (try? vault.accounts()) ?? []
        if !accounts.isEmpty {
            return true
        }
        let cards = (try? vault.creditCards()) ?? []
        if !cards.isEmpty {
            return true
        }
        let notes = (try? vault.notes()) ?? []
        if !notes.isEmpty {
            return true
        }
        let identities = (try? vault.identities()) ?? []
        if !identities.isEmpty {
            return true
        }
        return false
    }

}

extension MainViewController: FindInPageDelegate {

    @objc func findInPage(_ sender: Any) {
        activeTabViewModel?.showFindInPage()
    }

    @objc func findInPageNext(_ sender: Any) {
        activeTabViewModel?.findInPageNext()
    }

    @objc func findInPagePrevious(_ sender: Any) {
        activeTabViewModel?.findInPagePrevious()
    }

    @objc func findInPageDone(_ sender: Any) {
        activeTabViewModel?.closeFindInPage()
    }

}

extension AppDelegate: PrivacyDashboardViewControllerSizeDelegate {

    func privacyDashboardViewControllerDidChange(size: NSSize) {
        privacyDashboardWindow?.setFrame(NSRect(origin: .zero, size: size), display: true, animate: false)
    }
}

extension NSMenuItem {

    var pdfHudRepresentedObject: WKPDFHUDViewWrapper? {
        guard let representedObject = representedObject else { return nil }

        return representedObject as? WKPDFHUDViewWrapper ?? {
            assertionFailure("Unexpected SaveAs/Print menu item represented object: \(representedObject)")
            return nil
        }()
    }

}
