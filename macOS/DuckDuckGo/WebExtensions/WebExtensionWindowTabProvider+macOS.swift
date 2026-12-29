//
//  WebExtensionWindowTabProvider+macOS.swift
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

import AppKit
import Combine
import Common
import os.log
import WebExtensions
import WebKit

@available(macOS 15.4, *)
@MainActor
final class WebExtensionWindowTabProvider: WebExtensionWindowTabProviding {

    /// Keeps the open popover on the app's theme while it changes.
    private var popupAppearanceObservation: NSKeyValueObservation?
    /// Closes the open popover when its window switches tabs, since the popup is tied to the selected tab,
    /// or when another browser window becomes active, as Chrome does.
    private var popupDismissalCancellable: AnyCancellable?
    private let presentedPopupIdentifiers = NSMapTable<NSPopover, NSString>.weakToStrongObjects()
    private let updateActivity = PassthroughSubject<Void, Never>()
    private var popupCloseCancellable: AnyCancellable?
    private let popupArrowColorMatcher: WebExtensionPopupArrowColorMatcherProtocol

    var updateActivityPublisher: AnyPublisher<Void, Never> { updateActivity.eraseToAnyPublisher() }

    init(popupArrowColorMatcher: WebExtensionPopupArrowColorMatcherProtocol = WebExtensionPopupArrowColorMatcher()) {
        self.popupArrowColorMatcher = popupArrowColorMatcher
        popupCloseCancellable = NotificationCenter.default.publisher(for: NSPopover.didCloseNotification).sink { [weak self] notification in
            MainActor.assumeMainThread {
                guard let self, let popup = notification.object as? NSPopover,
                      self.presentedPopupIdentifiers.object(forKey: popup) != nil else { return }
                self.popupArrowColorMatcher.stop()
                self.presentedPopupIdentifiers.removeObject(forKey: popup)
                self.updateActivity.send(())
            }
        }
    }

    /// Read actual presented popovers; querying a WebKit action's popup can preload its web view.
    func willPresentPopup(_ popup: NSPopover, for context: WKWebExtensionContext) {
        presentedPopupIdentifiers.setObject(context.uniqueIdentifier as NSString, forKey: popup)
        updateActivity.send(())
    }

    func hasOpenUpdateUI(for context: WKWebExtensionContext, tabs: [AnyTab]) -> Bool {
        if presentedPopupIdentifiers.objectEnumerator()?.allObjects.contains(where: { ($0 as? String) == context.uniqueIdentifier }) == true { return true }
        return tabs.contains { tab in
            var urls = [tab.url]
            if case .loaded(let loaded) = tab {
                urls += [loaded.webExtensionPageWebView?.url, loaded.webView.url]
            }
            return urls.contains { $0?.equals(context.baseURL, by: [.scheme, .host, .port]) == true }
        }
    }

    func hasOpenUpdateUI(for context: WKWebExtensionContext) -> Bool {
        let tabs = windowControllersManager.mainWindowControllers.flatMap { controller in
            let viewModel = controller.mainViewController.tabCollectionViewModel
            return viewModel.tabs + (viewModel.pinnedTabsCollection?.tabs ?? [])
        }
        return hasOpenUpdateUI(for: context, tabs: tabs)
    }

    private var windowControllersManager: WindowControllersManager {
        Application.appDelegate.windowControllersManager
    }

    // MARK: - WebExtensionWindowTabProviding

    func openWindows(for context: WKWebExtensionContext) -> [any WKWebExtensionWindow] {
        var windows = windowControllersManager.mainWindowControllers
        if let focusedWindow = windowControllersManager.lastKeyMainWindowController {
            windows.removeAll { $0 === focusedWindow }
            windows.insert(focusedWindow, at: 0)
        }
        return windows
    }

    var lastActiveWindowForDownload: NSWindow? {
        windowControllersManager.mainWindowControllers
            .max { $0.lastWindowDidBecomeKeyTimestamp < $1.lastWindowDidBecomeKeyTimestamp }?.window
    }

    func focusedWindow(for context: WKWebExtensionContext) -> (any WKWebExtensionWindow)? {
        windowControllersManager.lastKeyMainWindowController
    }

    func openNewWindow(
        using configuration: WKWebExtension.WindowConfiguration,
        for context: WKWebExtensionContext
    ) async throws -> (any WKWebExtensionWindow)? {
        // Like Chrome, a popup window holds one page: further pages open as tabs in the last active regular window.
        let isPopup = configuration.windowType == .popup
        let burnerMode = BurnerMode(isBurner: configuration.shouldBePrivate)
        // Only the extension's own pages load with its web view configuration; websites get a tab of the
        // window's kind, so a private window's websites use its own data store.
        let tabs = configuration.tabURLs.map { url in
            let isExtensionPage = url.scheme == context.baseURL.scheme
            return Tab(content: .contentFromURL(url, source: .ui),
                       webViewConfiguration: isExtensionPage ? context.webViewConfiguration : nil,
                       burnerMode: isExtensionPage ? .regular : burnerMode)
        }
        // Looked up before the popup opens, since the popup becomes the last active window.
        let regularWindowTabs = windowControllersManager.lastKeyMainWindowController?.mainViewController.tabCollectionViewModel
        let tabCollectionViewModel = TabCollectionViewModel(
            tabCollection: TabCollection(tabs: isPopup ? Array(tabs.prefix(1)) : tabs, isPopup: isPopup),
            burnerMode: burnerMode,
            windowControllersManager: windowControllersManager
        )

        // WebKit reports a position or size the extension didn't specify as NaN, which means "use the default".
        let frame = configuration.frame
        let mainWindow = windowControllersManager.openNewWindow(
            with: tabCollectionViewModel,
            burnerMode: burnerMode,
            droppingPoint: frame.origin.x.isNaN || frame.origin.y.isNaN ? nil : frame.origin,
            contentSize: frame.size.width.isNaN || frame.size.height.isNaN ? nil : frame.size,
            showWindow: configuration.shouldBeFocused,
            popUp: isPopup,
            isMiniaturized: configuration.windowState == .minimized,
            isMaximized: configuration.windowState == .maximized,
            isFullscreen: configuration.windowState == .fullscreen
        )

        if isPopup, tabs.count > 1 {
            let extraTabs = Array(tabs.dropFirst())
            // Each private window has its own data store, so a private popup's extra pages get a new window sharing its store.
            if !burnerMode.isBurner, let regularWindowTabs, !regularWindowTabs.isPopup, !regularWindowTabs.burnerMode.isBurner {
                extraTabs.forEach { regularWindowTabs.append(tab: $0) }
            } else {
                windowControllersManager.openNewWindow(with: TabCollectionViewModel(tabCollection: TabCollection(tabs: extraTabs),
                                                                                    burnerMode: burnerMode),
                                                       burnerMode: burnerMode,
                                                       showWindow: true)
            }
        }

        // Like Chrome, an existing tab only moves into a regular window or an empty popup.
        if !isPopup || tabs.isEmpty {
            try? moveExistingTabs(configuration.tabs, to: tabCollectionViewModel)
        }

        return mainWindow?.windowController as? MainWindowController
    }

    func openNewTab(
        using configuration: WKWebExtension.TabConfiguration,
        for context: WKWebExtensionContext
    ) async throws -> (any WKWebExtensionTab)? {
        if let tabCollectionViewModel = windowControllersManager.lastKeyMainWindowController?.mainViewController.tabCollectionViewModel,
           let url = configuration.url {

            let content = TabContent.contentFromURL(url, source: .ui)
            let tab = Tab(content: content, burnerMode: tabCollectionViewModel.burnerMode)
            tabCollectionViewModel.append(tab: tab)
            return tab
        }

        return nil
    }

    func openChromePage(_ url: URL, for context: WKWebExtensionContext) -> Bool {
        switch url.host {
        case "password-manager":
            windowControllersManager.showPreferencesTab(withSelectedPane: .autofill)
            return true
        case "extensions" where Application.appDelegate.internalUserDecider.isInternalUser:
            windowControllersManager.show(url: .webExtensions, source: .ui, newTab: true)
            return true
        default:
            return false
        }
    }

    func presentPopup(
        _ action: WKWebExtension.Action,
        for context: WKWebExtensionContext
    ) async throws {
        guard let (windowController, button) = anchor(for: action, of: context) else {
            Logger.webExtensions.error("❌ No navigation bar button for \(context.uniqueIdentifier), popup not shown")
            return
        }

        guard action.presentsPopup else {
            // The extension declares an action without a popup, so the click is its own event.
            Logger.webExtensions.debug("🧩 Action of \(context.uniqueIdentifier) presents no popup")
            return
        }

        guard let popupPopover = action.popupPopover,
              let popupWebView = action.popupWebView
        else {
            Logger.webExtensions.error("❌ Action of \(context.uniqueIdentifier) has no popup popover or web view")
            return
        }

        popupWebView.configuration.preferences.setValue(true, forKey: "developerExtrasEnabled")
        // WebKit turns this on for popups, so a dark popup without `color-scheme` gets white text and dark controls.
        // Off, the popup only sees the theme through `prefers-color-scheme`, as in Chrome.
        popupWebView.useSystemAppearance = false
        // WebKit's popover doesn't follow the app's theme on its own, so it takes the app's, also when it changes.
        popupAppearanceObservation = NSApp.observe(\.effectiveAppearance, options: [.initial, .new]) { [weak popupPopover, weak popupWebView] app, _ in
            MainActor.assumeMainThread {
                popupPopover?.appearance = app.effectiveAppearance
                popupWebView?.appearance = app.effectiveAppearance
            }
        }
        // WebKit sizes the popover only when the popup's size settles after its page loads. A page that takes
        // its final size before then, like Bitwarden's, gets the 50x50 minimum, so the popover takes the size here.
        popupPopover.contentViewController?.preferredContentSize = popupWebView.intrinsicContentSize
        willPresentPopup(popupPopover, for: context)
        popupPopover.show(relativeTo: button.bounds, of: button, preferredEdge: .maxY)
        popupArrowColorMatcher.start(popover: popupPopover, webView: popupWebView, anchor: button)

        let selectedTabChange = windowController.mainViewController.tabCollectionViewModel
            .$selectedTabViewModel
            .map { $0?.tab }
            .removeDuplicates(by: ===)
            .dropFirst()
            .map { _ in () }
        // Only browser windows count, so the Web Inspector can open on the popup without closing it.
        let otherBrowserWindowActivation = NotificationCenter.default.publisher(for: NSWindow.didBecomeKeyNotification)
            .compactMap { $0.object as? NSWindow }
            .filter { [weak buttonWindow = button.window] window in
                (window is MainWindow || window is PopUpWindow) && window !== buttonWindow
            }
            .map { _ in () }
        popupDismissalCancellable = selectedTabChange.merge(with: otherBrowserWindowActivation)
            .first()
            .sink { _ in
                action.closePopup()
            }
    }

    // MARK: - Private Helpers

    private func moveExistingTabs(_ existingTabs: [any WKWebExtensionTab], to targetViewModel: TabCollectionViewModel) throws {
        guard !existingTabs.isEmpty else { return }

        for existingTab in existingTabs {
            guard
                let tab = existingTab as? Tab,
                let sourceViewModel = windowControllersManager.windowController(for: tab)?
                    .mainViewController.tabCollectionViewModel,
                let currentIndex = sourceViewModel.tabCollection.firstIndex(of: tab)
            else {
                continue
            }

            sourceViewModel.moveTab(at: currentIndex, to: targetViewModel, at: targetViewModel.tabCollection.tabs.count)
        }
    }

    /// The extension's button the popup is shown from, and the window it is in.
    ///
    /// The button of the window that shows the action's tab comes first, so a popup asked for from a page
    /// in a window that isn't the last active one shows there. A pop-up window has no visible navigation
    /// bar, and the default action has no tab; both use the last active browser window.
    private func anchor(for action: WKWebExtension.Action,
                        of context: WKWebExtensionContext) -> (MainWindowController, NSButton)? {
        if let tab = action.associatedTab as? Tab {
            // A pinned tab is selected in every window that shows it, so the key one wins.
            let showingTab = windowControllersManager.mainWindowControllers
                .filter { $0.mainViewController.tabCollectionViewModel.selectedTab === tab }
                .sorted { first, _ in first.window?.isKeyWindow == true }
            for windowController in showingTab {
                if let button = buttonForContext(context, in: windowController),
                   button.window != nil, !button.isHiddenOrHasHiddenAncestor {
                    return (windowController, button)
                }
            }
        }
        guard let windowController = windowControllersManager.lastKeyMainWindowController,
              let button = buttonForContext(context, in: windowController) else {
            return nil
        }
        return (windowController, button)
    }

    private func buttonForContext(_ context: WKWebExtensionContext, in mainWindowController: MainWindowController) -> NSButton? {
        let targetIdentifier = NSUserInterfaceItemIdentifier(context.uniqueIdentifier)
        let button = mainWindowController.mainViewController.navigationBarViewController.menuButtons.arrangedSubviews
            .compactMap { $0 as? NSButton }
            .first { $0.identifier == targetIdentifier }

        return button
    }
}
