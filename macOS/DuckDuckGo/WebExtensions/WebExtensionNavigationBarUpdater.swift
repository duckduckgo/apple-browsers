//
//  WebExtensionNavigationBarUpdater.swift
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
import AppKitExtensions
import Combine
import DesignResourcesKit
import os.log
import PixelKit
import WebExtensions
import WebKit

/// Keeps one navigation bar toolbar button per loaded web extension.
///
/// The button is also the anchor the extension popup needs:
/// `WebExtensionWindowTabProvider.presentPopup(_:for:)` finds it by the extension's
/// unique identifier, so an extension without a button shows no popup at all.
///
/// Each browser window owns its own updater, because each window has its own navigation bar.
@available(macOS 15.4, *)
@MainActor
final class WebExtensionNavigationBarUpdater: NSObject, ThemeUpdateListening {

    private enum Constants {
        static let buttonSize: CGFloat = 28
        static let iconSize = CGSize(width: 16, height: 16)
        static let updateDisabledIconOpacity: CGFloat = 0.4
        static let updateDisabledBadgeText = "!"
        static let checkForUpdatesMenuTitle = "Check for Updates…"
    }

    var themeManager: ThemeManaging { appThemeManager }
    var themeUpdateCancellable: AnyCancellable?

    private let appThemeManager: ThemeManager
    private let container: NSStackView
    private let webExtensionManagerProvider: () -> WebExtensionManaging?
    private let isPrivateWindow: Bool
    private let selectedTabProvider: () -> WKWebExtensionTab?
    private let pixelFiring: (any PixelKitFiring)?
    private let nativeMessagingAlertPresenter: NativeMessagingAlertPresenterProtocol?
    private let updatePermissionsPromptPresenter: WebExtensionUpdatePermissionsPromptPresenting?
    private var buttons = Set<ExtensionButton>()
    private var updateCancellable: AnyCancellable?
    private var actionCancellable: AnyCancellable?

    /// Whether the toolbar buttons are shown. The navigation bar sets it from the selected tab's
    /// content, because an extension popup makes no sense on a tab without a web page.
    var buttonsAreVisible = true {
        didSet {
            guard buttonsAreVisible != oldValue else { return }
            for button in buttons {
                button.isHidden = !buttonsAreVisible
            }
            if buttonsAreVisible {
                // A window that opened on a page without buttons could not show the prompt until now.
                showPendingUpdatePermissionsPrompt()
            } else {
                updatePermissionsPromptPresenter?.dismiss()
            }
        }
    }

    init(webExtensionManagerProvider: @escaping () -> WebExtensionManaging?,
         themeManager: ThemeManager,
         container: NSStackView,
         isPrivateWindow: Bool = false,
         selectedTabProvider: @escaping () -> WKWebExtensionTab? = { nil },
         pixelFiring: (any PixelKitFiring)? = PixelKit.shared,
         nativeMessagingAlertPresenter: NativeMessagingAlertPresenterProtocol? = nil,
         updatePermissionsPromptPresenter: WebExtensionUpdatePermissionsPromptPresenting? = nil) {
         self.webExtensionManagerProvider = webExtensionManagerProvider
        self.updatePermissionsPromptPresenter = updatePermissionsPromptPresenter
        self.nativeMessagingAlertPresenter = nativeMessagingAlertPresenter
        self.selectedTabProvider = selectedTabProvider
        self.pixelFiring = pixelFiring
        self.appThemeManager = themeManager
        self.container = container
        self.isPrivateWindow = isPrivateWindow

        super.init()

        subscribeToThemeChanges()
    }

    /// Adds the buttons for the extensions loaded so far, then keeps them in sync.
    func startUpdating() {
        updateLoadedExtensions()

        updateCancellable = NotificationCenter.default
            .publisher(for: .webExtensionsDidChangeLoadedExtensions)
            .merge(with: NotificationCenter.default.publisher(for: .webExtensionPrivateAccessDidChange))
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                self?.updateLoadedExtensions()
            }

        actionCancellable = NotificationCenter.default
            .publisher(for: .webExtensionActionDidChange)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] notification in
                guard let self, let context = notification.object as? WKWebExtensionContext else { return }
                for button in self.buttons where button.identifier?.rawValue == context.uniqueIdentifier {
                    self.applyAction(of: context, to: button)
                }
            }
    }

    /// Shows each extension's action for the selected tab, since an extension can set a different
    /// icon on every tab.
    func refreshActions() {
        let manager = webExtensionManagerProvider()
        let updateDisabled = manager?.updateDisabledExtensions ?? [:]
        for button in buttons {
            guard let identifier = button.identifier?.rawValue else {
                continue
            }

            if let context = manager?.context(for: identifier) {
                applyAction(of: context, to: button)
                continue
            }

            if let webExtension = updateDisabled[identifier] {
                applyUpdateDisabledAppearance(of: webExtension, to: button)
            }
        }
    }

    func applyThemeStyle(theme: ThemeStyleProviding) {
        for button in buttons {
            applyThemeStyle(theme: theme, to: button)
        }

        // Badges without colors of their own use the theme's.
        refreshActions()
    }

    // MARK: - Buttons

    private func updateLoadedExtensions() {
        // Only extensions that declare a toolbar action get a button. Our own embedded
        // extensions (even though most of them declare none) are forced out of the
        // navigation bar by the logic in `declaresToolbarAction`.
        //
        // An extension an update turned off is unloaded, but keeps its button until the user turns it back on.
        //
        // Sort the identifiers to keep the button order the same between updates and between app launches.
        let manager = webExtensionManagerProvider()
        let extensions = manager?.loadedAndUpdateDisabledExtensions ?? [:]
        let identifiers = extensions
            .filter { $0.value.declaresToolbarAction }
            .filter { !isPrivateWindow || manager?.hasAccessToPrivateData(for: $0.key) == true }
            .keys
            .sorted()

        logExtensions(extensions, withButtons: identifiers)

        removeButtons(forExtensionsRemovedFrom: identifiers)
        addButtons(forExtensionsAddedTo: identifiers)

        // A button outlives its context when the extension is reloaded, turned off by an update or turned back on.
        refreshActions()

        // Its extension may no longer be turned off.
        if let identifier = updatePermissionsPromptPresenter?.presentedIdentifier, manager?.updateDisabledExtensions[identifier] == nil {
            updatePermissionsPromptPresenter?.dismiss()
        }

        showPendingUpdatePermissionsPrompt()

        container.needsDisplay = true
    }

    /// Records which loaded or update-disabled extensions get a toolbar button, and which do not.
    ///
    /// An extension without a button also gets no popup, because
    /// `WebExtensionWindowTabProvider.presentPopup(_:for:)` anchors the popup to the button.
    /// This log separates "no button" from "button, but the popup fails".
    private func logExtensions(_ extensions: [String: WKWebExtension], withButtons identifiers: [String]) {
        guard !extensions.isEmpty else {
            Logger.webExtensions.debug("🧩 Navigation bar: no loaded extensions")
            return
        }

        for (identifier, webExtension) in extensions.sorted(by: { $0.key < $1.key }) {
            Logger.webExtensions.debug("""
            🧩 Navigation bar: \(webExtension.displayName ?? "unnamed", privacy: .public) \
            \(identifier, privacy: .public) \
            manifestVersion=\(webExtension.manifestVersion, privacy: .public) \
            declaresToolbarAction=\(webExtension.declaresToolbarAction, privacy: .public) \
            button=\(identifiers.contains(identifier), privacy: .public)
            """)
        }
    }

    private func removeButtons(forExtensionsRemovedFrom identifiers: [String]) {
        for button in buttons {
            guard let identifier = button.identifier?.rawValue,
                  !identifiers.contains(identifier) else {

                continue
            }

            buttons.remove(button)
            button.removeFromSuperview()
        }
    }

    private func addButtons(forExtensionsAddedTo identifiers: [String]) {
        let buttonIdentifiers = buttons.compactMap {
            $0.identifier?.rawValue
        }

        for (index, identifier) in identifiers.enumerated() where !buttonIdentifiers.contains(identifier) {

            let newButton = toolbarButton(forIdentifier: identifier)
            container.insertArrangedSubview(newButton, at: min(index, container.arrangedSubviews.count))

            buttons.insert(newButton)
        }
    }

    /// The extension's action for the selected tab, or its default action when no tab is selected.
    private func currentAction(of context: WKWebExtensionContext) -> WKWebExtension.Action? {
        selectedTabProvider().flatMap { context.action(for: $0) } ?? context.action(for: nil)
    }

    /// Shows the extension's current action for the selected tab, which its JavaScript can change,
    /// falling back to its manifest.
    /// The extension supplies its own artwork, so the button keeps no tint color.
    private func applyAction(of context: WKWebExtensionContext, to button: ExtensionButton) {
        let action = currentAction(of: context)
        button.image = action?.icon(for: Constants.iconSize)
            ?? context.webExtension.actionIcon(for: Constants.iconSize)
            ?? context.webExtension.icon(for: Constants.iconSize)

        let label = action?.label ?? ""
        button.toolTip = !label.isEmpty ? label : (context.webExtension.displayActionLabel ?? context.webExtension.displayName)
        button.isEnabled = action?.isEnabled ?? true
        button.badgeText = action?.badgeText ?? ""

        let badgeColorStore = webExtensionManagerProvider()?.badgeColors
        let badgeColors = WebExtensionBadgeColors(context: context, store: badgeColorStore, palette: theme.palette)
        button.applyBadgeColors(background: badgeColors.background, text: badgeColors.text)
    }

    /// Dims the icon and marks it with a warning badge. The extension has no action while it is unloaded.
    private func applyUpdateDisabledAppearance(of webExtension: WKWebExtension, to button: ExtensionButton) {
        let icon = webExtension.actionIcon(for: Constants.iconSize) ?? webExtension.icon(for: Constants.iconSize)
        button.image = icon?.withAlpha(Constants.updateDisabledIconOpacity)
        button.toolTip = webExtension.displayActionLabel ?? webExtension.displayName
        button.isEnabled = true
        button.badgeText = Constants.updateDisabledBadgeText
        button.applyBadgeColors(background: NSColor(designSystemColor: .statusYellowTertiary, palette: theme.name.designColorPalette), text: .black)
    }

    private func toolbarButton(forIdentifier identifier: String) -> ExtensionButton {
        let button = ExtensionButton(frame: NSRect(x: 0, y: 0, width: Constants.buttonSize, height: Constants.buttonSize))

        // `presentPopup(_:for:)` looks the button up by this identifier.
        button.identifier = NSUserInterfaceItemIdentifier(identifier)
        button.translatesAutoresizingMaskIntoConstraints = false
        button.bezelStyle = .shadowlessSquare
        button.isBordered = false
        button.imagePosition = .imageOnly
        button.imageScaling = .scaleProportionallyDown
        button.isHidden = !buttonsAreVisible
        button.target = self
        button.action = #selector(toolbarButtonClicked)
        button.menuProvider = { [weak self] in
            self?.contextMenu(forIdentifier: identifier)
        }

        applyThemeStyle(theme: theme, to: button)

        NSLayoutConstraint.activate([
            button.widthAnchor.constraint(equalToConstant: Constants.buttonSize),
            button.heightAnchor.constraint(equalToConstant: Constants.buttonSize),
        ])

        return button
    }

    private func applyThemeStyle(theme: ThemeStyleProviding, to button: ExtensionButton) {
        button.mouseOverColor = theme.colorsProvider.buttonMouseOverColor
        button.cornerRadius = theme.toolbarButtonsCornerRadius
    }

    // MARK: - Added Popover

    func showAddedPopover(forChromeWebStoreID id: String, parent: NSViewController) {
        let storeIdentity = WebExtensionStoreIdentity(store: .chromeWebStore, id: id)
        guard let manager = webExtensionManagerProvider(),
              let identifier = manager.webExtensionIdentifiers.first(where: { manager.installedExtension(identifier: $0)?.storeIdentity == storeIdentity }) else { return }
        showAddedPopover(forExtensionWithIdentifier: identifier, parent: parent)
    }

    private func showAddedPopover(forExtensionWithIdentifier identifier: String, parent: NSViewController) {
        // The button update for this install may still be queued on the main queue.
        updateLoadedExtensions()

        guard let button = buttons.first(where: { $0.identifier?.rawValue == identifier }), !button.isHidden,
              let context = webExtensionManagerProvider()?.context(for: identifier) else { return }

        let popover = WebExtensionAddedPopoverViewController(extensionName: Self.displayName(of: context.webExtension),
                                                             iconProvider: context.webExtension.icon(for:),
                                                             themeManager: themeManager)
        popover.show(onParent: parent, relativeTo: button)
    }

    // MARK: - Actions

    @objc private func toolbarButtonClicked(sender: NSButton) {
        guard let identifier = sender.identifier?.rawValue else {
            assertionFailure("Web Extension toolbar button has no identifier")
            return
        }

        if let webExtension = webExtensionManagerProvider()?.updateDisabledExtensions[identifier] {
            toggleUpdatePermissionsPopover(for: webExtension, identifier: identifier, relativeTo: sender)
            return
        }

        let context = webExtensionManagerProvider()?.context(for: identifier)

        guard let context, !isPrivateWindow || context.hasAccessToPrivateData else {
            assertionFailure("Navigation bar button for extension has no matching extension context")
            return
        }

        let selectedTab = selectedTabProvider()
        let action = currentAction(of: context)

        // A second click on the button of the open popup closes it.
        if let action, action.popupPopover?.isShown == true {
            Logger.webExtensions.debug("🧩 Click closes the open popup of \(identifier, privacy: .public)")
            action.closePopup()
            return
        }

        Logger.webExtensions.debug("""
        🧩 Click on \(identifier, privacy: .public): \
        action=\(action == nil ? "nil" : "present", privacy: .public) \
        presentsPopup=\(action?.presentsPopup ?? false, privacy: .public) \
        webView=\(action?.popupWebView == nil ? "nil" : "non-nil", privacy: .public)
        """)

        if action?.isEnabled != false {
            fireToolbarClickedPixel(identifier: identifier)
            webExtensionManagerProvider()?.recordUserGesture(for: context)
        }

        // WebKit only presents the popup for an action performed during the click, so the explanation follows it.
        context.performAction(for: selectedTab)
        if let nativeMessagingAlertPresenter {
            Task { @MainActor in
                await nativeMessagingAlertPresenter.explainOnActionClick(context)
            }
        }
    }

    private func fireToolbarClickedPixel(identifier: String) {
        let manager = webExtensionManagerProvider()
        let pixelExtension: WebExtensionPixelExtension
        if let storeIdentity = manager?.installedExtension(identifier: identifier)?.storeIdentity,
           let entry = manager?.chromeWebStore?.catalogEntry(of: storeIdentity.id) {
            pixelExtension = .catalog(entry)
        } else {
            pixelExtension = .other
        }
        pixelFiring?.fire(WebExtensionPixel.toolbarClicked(extension: pixelExtension), frequency: .dailyAndCount)
    }

    @objc private func showUpdateVersions(sender: NSMenuItem) {
        guard NSApp.delegateTyped.internalUserDecider.isInternalUser,
              let context = sender.representedObject as? WKWebExtensionContext,
              let manager = webExtensionManagerProvider(),
              let identity = manager.installedExtension(identifier: context.uniqueIdentifier)?.storeIdentity,
              identity.store == .chromeWebStore,
              manager.chromeWebStore?.catalogExtensionIDs.contains(identity.id) == true else { return }
        WebExtensionUpdateVersionsWindowPresenter.show(manager: manager)
    }

    @objc private func showAPICompatibilityLog(sender: NSMenuItem) {
        guard let context = sender.representedObject as? WKWebExtensionContext else { return }
        WebExtensionAPICompatibilityLogWindowPresenter.show(
            extensionName: WebExtensionAPICompatibilityLog.sanitizedField(context.webExtension.displayName),
            version: WebExtensionAPICompatibilityLog.sanitizedField(context.webExtension.version)
        )
    }

    /// Opens unasked, in the first window that can, the prompt of an extension an update turned off during launch.
    func showPendingUpdatePermissionsPrompt() {
        guard let presenter = updatePermissionsPromptPresenter, presenter.presentedIdentifier == nil, buttonsAreVisible,
              let manager = webExtensionManagerProvider() else { return }

        for (identifier, webExtension) in manager.updateDisabledExtensions {
            guard let button = buttons.first(where: { $0.identifier?.rawValue == identifier }),
                  presenter.canPresent(relativeTo: button),
                  manager.claimUpdatePermissionsPrompt(for: identifier) else { continue }

            return showUpdatePermissionsPopover(for: webExtension, identifier: identifier, relativeTo: button, source: .automatic)
        }
    }

    /// A second click on the button closes the popover, like the extension's own popup.
    private func toggleUpdatePermissionsPopover(for webExtension: WKWebExtension, identifier: String, relativeTo button: NSButton) {
        if let presentedIdentifier = updatePermissionsPromptPresenter?.presentedIdentifier {
            updatePermissionsPromptPresenter?.dismiss()
            // A click on another extension's button moves the prompt to it.
            guard presentedIdentifier != identifier else { return }
        }

        showUpdatePermissionsPopover(for: webExtension, identifier: identifier, relativeTo: button, source: .toolbarClick)
    }

    private func showUpdatePermissionsPopover(for webExtension: WKWebExtension,
                                              identifier: String,
                                              relativeTo button: NSButton,
                                              source: WebExtensionUpdatePermissionsPromptSource) {
        guard let presenter = updatePermissionsPromptPresenter,
              let manager = webExtensionManagerProvider(),
              let request = manager.updatePermissionRequest(for: identifier) else {
            return
        }
        let pixelExtension = manager.pixelExtension(identifier: identifier)

        presenter.present(
            extensionName: Self.displayName(of: webExtension),
            permissions: WebExtensionPermissionFormatter.messages(for: request),
            identifier: identifier,
            relativeTo: button,
            onRemove: { [weak self] in
                self?.pixelFiring?.fire(WebExtensionPixel.updatePermissionsRemoveClicked(extension: pixelExtension), frequency: .dailyAndCount)
                self?.updatePermissionsPromptPresenter?.dismiss()
                self?.confirmRemoval(ofExtensionWithIdentifier: identifier)
            },
            onAccept: { [weak self] in
                self?.updatePermissionsPromptPresenter?.dismiss()
                self?.acceptUpdatePermissions(request, identifier: identifier, pixelExtension: pixelExtension)
            })
        pixelFiring?.fire(WebExtensionPixel.updatePermissionsPromptShown(extension: pixelExtension, source: source), frequency: .dailyAndCount)
    }

    /// Approves only `request`, the access the popover listed. If the extension needs different access by now, asks again.
    /// Turning the extension back on restores its normal button through the manager's change notification.
    private func acceptUpdatePermissions(_ request: WebExtensionPermissionRequest, identifier: String, pixelExtension: WebExtensionPixelExtension) {
        Task { @MainActor [weak self] in
            do {
                try await self?.webExtensionManagerProvider()?.acceptUpdatePermissions(request, identifier: identifier)
                self?.pixelFiring?.fire(WebExtensionPixel.updatePermissionsAccepted(extension: pixelExtension), frequency: .dailyAndCount)
            } catch WebExtensionError.updatePermissionsChanged {
                Logger.webExtensions.debug("🧩 Update permissions of \(identifier, privacy: .public) changed since they were shown, asking again")
                guard let self, let webExtension = self.webExtensionManagerProvider()?.updateDisabledExtensions[identifier],
                      let button = self.buttons.first(where: { $0.identifier?.rawValue == identifier }), !button.isHidden else { return }
                self.showUpdatePermissionsPopover(for: webExtension, identifier: identifier, relativeTo: button, source: .permissionsChanged)
            } catch {
                Logger.webExtensions.error("❌ Failed to accept update permissions for \(identifier, privacy: .public): \(error.localizedDescription)")
                self?.pixelFiring?.fire(WebExtensionPixel.updatePermissionsAcceptFailed(extension: pixelExtension, error: error), frequency: .dailyAndCount)
            }
        }
    }

    @objc private func removeExtension(sender: NSMenuItem) {
        guard let identifier = sender.representedObject as? String else { return }
        confirmRemoval(ofExtensionWithIdentifier: identifier)
    }

    /// Asks the user to confirm, then uninstalls the extension. Removing its button follows from
    /// the manager's change notification.
    private func confirmRemoval(ofExtensionWithIdentifier identifier: String) {
        guard let manager = webExtensionManagerProvider(),
              let webExtension = manager.loadedAndUpdateDisabledExtensions[identifier],
              let window = buttons.first(where: { $0.identifier?.rawValue == identifier })?.window else { return }
        let configuration = WebExtensionAlert.Configuration.removal(of: webExtension, name: Self.displayName(of: webExtension))

        Task { @MainActor [weak self, appThemeManager] in
            let response = await WebExtensionAlert.present(configuration, themeManager: appThemeManager, in: window)
            guard case .confirmed = response, let manager = self?.webExtensionManagerProvider() else { return }

            do {
                try manager.uninstallExtension(identifier: identifier)
            } catch {
                Logger.webExtensions.error("❌ Failed to remove extension \(identifier, privacy: .public): \(error.localizedDescription)")
                let errorAlert = NSAlert()
                errorAlert.messageText = UserText.chromeWebStoreErrorTitle
                errorAlert.informativeText = UserText.webExtensionRemoveErrorMessage
                errorAlert.addButton(withTitle: UserText.ok)
                _ = await Self.present(errorAlert, in: window)
            }
        }
    }

    private static func present(_ alert: NSAlert, in window: NSWindow?) async -> NSApplication.ModalResponse {
        if let window, window.attachedSheet == nil {
            return await alert.beginSheetModal(for: window)
        }
        return await alert.runModal()
    }

    private static func displayName(of webExtension: WKWebExtension) -> String {
        webExtension.displayName ?? webExtension.displayShortName ?? UserText.webExtensionUnnamedExtension
    }

    // MARK: - Context Menu

    /// The right-click menu of an extension button: a header with the extension's name, the items the
    /// extension adds with `contextMenus.create({ contexts: ["action"] })`, the item that removes the extension,
    /// plus, for internal users, update checks and the extension's API compatibility log.
    /// WebKit can change the extension's items at any time, so the menu is built on demand.
    /// An extension an update turned off has no context, so its menu only removes it.
    private func contextMenu(forIdentifier identifier: String) -> NSMenu? {
        let manager = webExtensionManagerProvider()
        let context = manager?.context(for: identifier)
        guard let webExtension = context?.webExtension ?? manager?.updateDisabledExtensions[identifier] else {
            return nil
        }

        let menu = NSMenu()
        menu.addItem(.sectionHeader(title: Self.displayName(of: webExtension)))
        (context.flatMap { currentAction(of: $0) }?.menuItems ?? []).forEach(menu.addItem)

        menu.addItem(.separator())
        let removeItem = NSMenuItem(title: UserText.webExtensionRemoveMenuItem, action: #selector(removeExtension))
        removeItem.target = self
        removeItem.representedObject = identifier
        menu.addItem(removeItem)

        if let context, NSApp.delegateTyped.internalUserDecider.isInternalUser {
            menu.addItem(.separator())
            if let manager,
               let identity = manager.installedExtension(identifier: identifier)?.storeIdentity,
               identity.store == .chromeWebStore,
               let store = manager.chromeWebStore,
               store.catalogExtensionIDs.contains(identity.id) {
                let checkItem = NSMenuItem(title: Constants.checkForUpdatesMenuTitle, action: #selector(showUpdateVersions))
                checkItem.target = self
                checkItem.representedObject = context
                menu.addItem(checkItem)
            }
            let item = NSMenuItem(title: "Extension Compatibility Log…", action: #selector(showAPICompatibilityLog))
            item.target = self
            item.representedObject = context
            menu.addItem(item)
        }

        return menu
    }
}

/// The toolbar button of one web extension, with the extension's badge and context menu.
@available(macOS 15.4, *)
private final class ExtensionButton: MouseOverButton {

    private enum Constants {
        static let badgeDiameter: CGFloat = 16
        static let badgeHorizontalPadding: CGFloat = 3
        static let badgeMaxLabelWidth: CGFloat = 22
        static let badgeOverhang: CGFloat = 4
        static let badgeFont = NSFont.systemFont(ofSize: 10, weight: .bold)
    }

    /// Builds the right-click menu when the user opens it. `nil` shows no menu.
    var menuProvider: (() -> NSMenu?)?

    /// The text the extension sets with `action.setBadgeText`, or the mark of an extension an update turned off.
    /// An empty string hides the badge.
    var badgeText: String = "" {
        didSet {
            guard badgeText != oldValue else { return }
            badgeLabel.stringValue = badgeText
            badgeView.isHidden = badgeText.isEmpty
        }
    }

    private let badgeView = ColorView(frame: .zero, cornerRadius: Constants.badgeDiameter / 2)
    private let badgeLabel = NSTextField(labelWithString: "")

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        // The badge hangs past the button's bottom-right corner.
        clipsToBounds = false
        setUpBadge()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func applyBadgeColors(background: NSColor, text: NSColor) {
        badgeView.backgroundColor = background
        badgeLabel.textColor = text
    }

    /// Only the extension's menu applies to its button, not the toolbar's.
    override func menu(for event: NSEvent) -> NSMenu? {
        menuProvider?()
    }

    override func rightMouseDown(with event: NSEvent) {
        // Without a menu, `super` passes the event on to the toolbar, which shows its own menu.
        guard let menu = menu(for: event) else { return }
        NSMenu.popUpContextMenu(menu, with: event, for: self)
    }

    private func setUpBadge() {
        badgeLabel.font = Constants.badgeFont
        badgeLabel.alignment = .center
        badgeLabel.lineBreakMode = .byTruncatingTail
        badgeLabel.translatesAutoresizingMaskIntoConstraints = false

        badgeView.isHidden = true
        // The hover background is a sublayer added on first hover, so lift the badge above it.
        badgeView.layer?.zPosition = 1
        badgeView.addSubview(badgeLabel)
        addSubview(badgeView)

        NSLayoutConstraint.activate([
            badgeLabel.leadingAnchor.constraint(equalTo: badgeView.leadingAnchor, constant: Constants.badgeHorizontalPadding),
            badgeLabel.trailingAnchor.constraint(equalTo: badgeView.trailingAnchor, constant: -Constants.badgeHorizontalPadding),
            badgeLabel.centerYAnchor.constraint(equalTo: badgeView.centerYAnchor),
            badgeLabel.widthAnchor.constraint(lessThanOrEqualToConstant: Constants.badgeMaxLabelWidth),

            badgeView.widthAnchor.constraint(greaterThanOrEqualToConstant: Constants.badgeDiameter),
            badgeView.heightAnchor.constraint(equalToConstant: Constants.badgeDiameter),
            badgeView.trailingAnchor.constraint(equalTo: trailingAnchor, constant: Constants.badgeOverhang),
            badgeView.bottomAnchor.constraint(equalTo: bottomAnchor, constant: Constants.badgeOverhang),
        ])
    }
}

/// A badge's colors: the extension's own, from `WebExtensionBadgeColorStore`, else the theme's, as on Windows.
@available(macOS 15.4, *)
private struct WebExtensionBadgeColors {
    let background: NSColor
    let text: NSColor

    @MainActor
    init(context: WKWebExtensionContext, store: WebExtensionBadgeColorStore?, palette: ThemeColors) {
        let customBackground = store?.backgroundColor(for: context).flatMap(NSColor.init(hex:))
        let customText = store?.textColor(for: context).flatMap(NSColor.init(hex:))

        background = Self.background(custom: customBackground, palette: palette)
        text = Self.text(custom: customText, onCustomBackground: customBackground, palette: palette)
    }

    /// The extension's color, else the theme's.
    private static func background(custom: NSColor?, palette: ThemeColors) -> NSColor {
        custom ?? palette.accentAltPrimary
    }

    /// The extension's color, else black or white to contrast a custom background, else the theme's.
    private static func text(custom: NSColor?, onCustomBackground customBackground: NSColor?, palette: ThemeColors) -> NSColor {
        if let custom {
            return custom
        }

        if let customBackground {
            return customBackground.brightness > 0.5 ? .black : .white
        }

        return palette.accentAltContentPrimary
    }
}
