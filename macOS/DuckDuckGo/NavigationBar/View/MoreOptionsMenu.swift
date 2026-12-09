//
//  MoreOptionsMenu.swift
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
import Combine
import Common
import FoundationExtensions
import DataBrokerProtection_macOS
import DataBrokerProtectionCore
import DesignResourcesKitIcons
import Freemium
import History
import os.log
import PixelKit
import PrivacyConfig
import Subscription
import SwiftUI
import VPN
import WebExtensions

protocol OptionsButtonMenuDelegate: AnyObject {

    func optionsButtonMenuRequestedBookmarkThisPage(_ sender: NSMenuItem)
    func optionsButtonMenuRequestedBookmarkAllOpenTabs(_ sender: NSMenuItem)
    func optionsButtonMenuRequestedBookmarkPopover(_ menu: NSMenu)
    func optionsButtonMenuRequestedBookmarkManagementInterface(_ menu: NSMenu)
    func optionsButtonMenuRequestedBookmarkImportInterface(_ menu: NSMenu)
    func optionsButtonMenuRequestedBookmarkExportInterface(_ menu: NSMenu)
    func optionsButtonMenuRequestedLoginsPopover(_ menu: NSMenu, selectedCategory: SecureVaultSorting.Category)
    func optionsButtonMenuRequestedStartSync(_ menu: NSMenu)
    func optionsButtonMenuRequestedOpenExternalPasswordManager(_ menu: NSMenu)
    func optionsButtonMenuRequestedNetworkProtectionPopover(_ menu: NSMenu)
    func optionsButtonMenuRequestedDownloadsPopover(_ menu: NSMenu)
    func optionsButtonMenuRequestedPrint(_ menu: NSMenu)
    func optionsButtonMenuRequestedPreferences(_ menu: NSMenu)
    func optionsButtonMenuRequestedAppearancePreferences(_ menu: NSMenu)
    func optionsButtonMenuRequestedAccessibilityPreferences(_ menu: NSMenu)
    func optionsButtonMenuRequestedExtensionsPreferences(_ menu: NSMenu)
    func optionsButtonMenuRequestedPasswordManagerExtensionInstall(_ menu: NSMenu, listing: ChromeWebStoreListing)
    func optionsButtonMenuRequestedDataBrokerProtection(_ menu: NSMenu)
    func optionsButtonMenuRequestedSubscriptionPurchasePage(_ menu: NSMenu)
    func optionsButtonMenuRequestedWinBackOfferPurchasePage(_ menu: NSMenu)
    func optionsButtonMenuRequestedSubscriptionPreferences(_ menu: NSMenu)
    func optionsButtonMenuRequestedIdentityTheftRestoration(_ menu: NSMenu)
    func optionsButtonMenuRequestedPaidAIChat(_ menu: NSMenu)
}

final class MoreOptionsMenu: NSMenu, NSMenuDelegate {

    private let submenuBuildingCompleteSubject = CurrentValueSubject<Bool, Never>(false)
    /// Publisher that fires when subscription submenu building is complete
    /// Used for testing to wait for async submenu completion
    var submenuBuildingComplete: AnyPublisher<Bool, Never> {
        submenuBuildingCompleteSubject.eraseToAnyPublisher()
    }

    weak var actionDelegate: OptionsButtonMenuDelegate?

    private let tabCollectionViewModel: TabCollectionViewModel
    private let bookmarkManager: BookmarkManager
    private let historyCoordinator: HistoryGroupingDataSource
    private let recentlyClosedCoordinator: RecentlyClosedCoordinating
    private let emailManager: EmailManager
    private let fireproofDomains: FireproofDomains
    private let passwordManagerCoordinator: PasswordManagerCoordinating
    private let webExtensionAvailability: WebExtensionAvailabilityProviding
    private let passwordManagerPromoOfferDecider: PasswordManagerPromoOfferDecider
    private let themeManager: ThemeManager
    private var passwordManagerPromoItems: [NSMenuItem] = []
    private let internalUserDecider: InternalUserDecider
    @MainActor
    private lazy var sharingMenu: NSMenu = SharingMenu(title: UserText.shareMenuItem, location: .moreOptionsMenu, delegate: self)
    private let subscriptionManager: any SubscriptionManager
    private let freemiumDBPUserStateManager: FreemiumDBPUserStateManager
    private let freemiumDBPFeature: FreemiumDBPFeature
    private let freemiumDBPPresenter: FreemiumDBPPresenter
    private let appearancePreferences: AppearancePreferences
    private let dockCustomizer: DockCustomization
    private let addToDockMenuAction: AddToDockMenuAction
    private let defaultBrowserPreferences: DefaultBrowserPreferences
    private let featureFlagger: FeatureFlagger
    private let freeTrialBadgePersistor: FreeTrialBadgePersisting
    private let winBackOfferVisibilityManager: WinBackOfferVisibilityManaging

    private let notificationCenter: NotificationCenter

    private let vpnFeatureGatekeeper: VPNFeatureGatekeeper
    private let subscriptionFeatureAvailability: SubscriptionFeatureAvailability
    private let aiChatMenuConfiguration: AIChatMenuVisibilityConfigurable
    private let aiChatSuggestionsReader: AIChatSuggestionsReading
    private let moreOptionsMenuIconsProvider: MoreOptionsMenuIconsProviding
    private let isFireWindowDefault: Bool

    /// The `DataBrokerProtectionFreemiumPixelHandler` instance used to fire pixels
    private let dataBrokerProtectionFreemiumPixelHandler: EventMapping<DataBrokerProtectionFreemiumPixels>

    private let syncDeviceButtonModel: SyncDeviceButtonModel

    private weak var updateMenuItem: NSMenuItem?

    private var subscriptionAppMenuStatus: SubscriptionAppMenuEntryStatus?

    required init(coder: NSCoder) {
        fatalError("MoreOptionsMenu: Bad initializer")
    }

    @MainActor
    init(tabCollectionViewModel: TabCollectionViewModel,
         bookmarkManager: BookmarkManager,
         historyCoordinator: HistoryGroupingDataSource,
         recentlyClosedCoordinator: RecentlyClosedCoordinating,
         emailManager: EmailManager = EmailManager(),
         fireproofDomains: FireproofDomains,
         passwordManagerCoordinator: PasswordManagerCoordinating,
         vpnFeatureGatekeeper: VPNFeatureGatekeeper,
         subscriptionFeatureAvailability: SubscriptionFeatureAvailability = DefaultSubscriptionFeatureAvailability(),
         sharingMenu: NSMenu? = nil,
         internalUserDecider: InternalUserDecider,
         subscriptionManager: any SubscriptionManager,
         freemiumDBPUserStateManager: FreemiumDBPUserStateManager = DefaultFreemiumDBPUserStateManager(userDefaults: .dbp),
         freemiumDBPFeature: FreemiumDBPFeature,
         freemiumDBPPresenter: FreemiumDBPPresenter = DefaultFreemiumDBPPresenter(),
         appearancePreferences: AppearancePreferences = NSApp.delegateTyped.appearancePreferences,
         dockCustomizer: DockCustomization,
         defaultBrowserPreferences: DefaultBrowserPreferences,
         notificationCenter: NotificationCenter = .default,
         featureFlagger: FeatureFlagger = NSApp.delegateTyped.featureFlagger,
         dataBrokerProtectionFreemiumPixelHandler: EventMapping<DataBrokerProtectionFreemiumPixels> = DataBrokerProtectionFreemiumPixelHandler(),
         aiChatMenuConfiguration: AIChatMenuVisibilityConfigurable = NSApp.delegateTyped.aiChatMenuConfiguration,
         aiChatSuggestionsReader: AIChatSuggestionsReading = NSApp.delegateTyped.aiChatSuggestionsReader,
         themeManager: ThemeManager = NSApp.delegateTyped.themeManager,
         isFireWindowDefault: Bool = NSApp.delegateTyped.visualizeFireSettingsDecider.isOpenFireWindowByDefaultEnabled,
         syncDeviceButtonModel: SyncDeviceButtonModel = SyncDeviceButtonModel(),
         freeTrialBadgePersistor: FreeTrialBadgePersisting = FreeTrialBadgePersistor(keyValueStore: UserDefaults.standard),
         winBackOfferVisibilityManager: WinBackOfferVisibilityManaging = NSApp.delegateTyped.winBackOfferVisibilityManager,
         webExtensionAvailability: WebExtensionAvailabilityProviding = NSApp.delegateTyped.webExtensionAvailability,
         passwordManagerPromoOfferDecider: PasswordManagerPromoOfferDecider,
         addToDockMenuAction: AddToDockMenuAction) {

        self.addToDockMenuAction = addToDockMenuAction

        self.tabCollectionViewModel = tabCollectionViewModel
        self.bookmarkManager = bookmarkManager
        self.historyCoordinator = historyCoordinator
        self.recentlyClosedCoordinator = recentlyClosedCoordinator
        self.emailManager = emailManager
        self.fireproofDomains = fireproofDomains
        self.passwordManagerCoordinator = passwordManagerCoordinator
        self.vpnFeatureGatekeeper = vpnFeatureGatekeeper
        self.subscriptionFeatureAvailability = subscriptionFeatureAvailability
        self.internalUserDecider = internalUserDecider
        self.subscriptionManager = subscriptionManager
        self.freemiumDBPUserStateManager = freemiumDBPUserStateManager
        self.freemiumDBPFeature = freemiumDBPFeature
        self.freemiumDBPPresenter = freemiumDBPPresenter
        self.appearancePreferences = appearancePreferences
        self.dockCustomizer = dockCustomizer
        self.defaultBrowserPreferences = defaultBrowserPreferences
        self.notificationCenter = notificationCenter
        self.dataBrokerProtectionFreemiumPixelHandler = dataBrokerProtectionFreemiumPixelHandler
        self.aiChatMenuConfiguration = aiChatMenuConfiguration
        self.aiChatSuggestionsReader = aiChatSuggestionsReader
        self.featureFlagger = featureFlagger
        self.freeTrialBadgePersistor = freeTrialBadgePersistor
        self.moreOptionsMenuIconsProvider = themeManager.theme.iconsProvider.moreOptionsMenuIconsProvider
        self.isFireWindowDefault = isFireWindowDefault
        self.syncDeviceButtonModel = syncDeviceButtonModel
        self.winBackOfferVisibilityManager = winBackOfferVisibilityManager
        self.webExtensionAvailability = webExtensionAvailability
        self.passwordManagerPromoOfferDecider = passwordManagerPromoOfferDecider
        self.themeManager = themeManager

        super.init(title: "")

        if let sharingMenu {
            self.sharingMenu = sharingMenu
        }
        self.emailManager.requestDelegate = self

        delegate = self

        setupMenuItems()
    }

    let zoomMenuItem = NSMenuItem(title: UserText.zoom, action: nil, keyEquivalent: "").withImage(DesignSystemImages.Glyphs.Size12.zoomIn, visibleOnMacOS27: true)

    @MainActor
    private func setupMenuItems() {
        if !addUpdatePromptItem() {
            addUpdateItem()
        }

        let feedbackString: String = {
            guard internalUserDecider.isInternalUser else {
                return UserText.sendFeedback
            }
            return "\(UserText.sendFeedback) (version: \(AppVersionModel().versionLabelShort))"
        }()
        let feedbackMenuItem = NSMenuItem(title: feedbackString, action: nil, keyEquivalent: "")
            .withImage(moreOptionsMenuIconsProvider.sendFeedbackIcon, visibleOnMacOS27: true)

        feedbackMenuItem.submenu = FeedbackSubMenu(targetting: self,
                                                   authenticationStateProvider: subscriptionManager,
                                                   internalUserDecider: internalUserDecider,
                                                   moreOptionsMenuIconsProvider: moreOptionsMenuIconsProvider,
                                                   featureFlagger: featureFlagger)
        addItem(feedbackMenuItem)

        if addToDockMenuAction.canShowMenuItem {

            if dockCustomizer.shouldShowNotification {
                let addToDockMenuItem = NSMenuItem(action: #selector(addToDock(_:)))
                    .targetting(self)
                addToDockMenuItem.view = createMenuItemWithFeatureIndicator(
                    title: UserText.addDuckDuckGoToDock,
                    image: moreOptionsMenuIconsProvider.addToDockIcon) {
                        if let target = addToDockMenuItem.target {
                            _ = target.perform(addToDockMenuItem.action, with: addToDockMenuItem)
                        }
                        self.cancelTracking()
                    }
                addItem(addToDockMenuItem)
            } else {
                let addToDockMenuItem = NSMenuItem(title: UserText.addDuckDuckGoToDock, action: #selector(addToDock(_:)))
                    .targetting(self)
                    .withImage(moreOptionsMenuIconsProvider.addToDockIcon, visibleOnMacOS27: true)
                addItem(addToDockMenuItem)
            }
        }
        if !defaultBrowserPreferences.isDefault {
            let setAsDefaultMenuItem = NSMenuItem(title: UserText.setAsDefaultBrowser, action: #selector(setAsDefault(_:)))
                .targetting(self)
                .withImage(moreOptionsMenuIconsProvider.setAsDefaultBrowserIcon, visibleOnMacOS27: true)
            addItem(setAsDefaultMenuItem)
        }

        addItem(NSMenuItem.separator())

        addWindowItems()

        zoomMenuItem.submenu = ZoomSubMenu(targetting: self,
                                           tabCollectionViewModel: tabCollectionViewModel,
                                           moreOptionsMenuIconsProvider: moreOptionsMenuIconsProvider,
                                           featureFlagger: featureFlagger)
        addItem(zoomMenuItem)

        addItem(NSMenuItem.separator())

        addUtilityItems()

        addItem(withTitle: UserText.emailOptionsMenuItem, action: nil, keyEquivalent: "")
            .withImage(moreOptionsMenuIconsProvider.emailProtectionIcon, visibleOnMacOS27: true)
            .withSubmenu(EmailOptionsButtonSubMenu(tabCollectionViewModel: tabCollectionViewModel,
                                                   emailManager: emailManager,
                                                   subscriptionManager: subscriptionManager,
                                                   moreOptionsMenuIconsProvider: moreOptionsMenuIconsProvider))

        addItem(NSMenuItem.separator())

        addSubscriptionAndFreemiumDBPItems()

        addPageItems()

        let helpItem = NSMenuItem(title: UserText.mainMenuHelp, action: nil, keyEquivalent: "")
            .withImage(moreOptionsMenuIconsProvider.helpIcon, visibleOnMacOS27: true)
        helpItem.submenu = HelpSubMenu(targetting: self, featureFlagger: featureFlagger)
        addItem(helpItem)

        let preferencesItem = NSMenuItem(title: UserText.settings, action: #selector(openPreferences(_:)), keyEquivalent: "")
            .targetting(self)
            .withImage(moreOptionsMenuIconsProvider.settingsIcon, visibleOnMacOS27: true)
        addItem(preferencesItem)
    }

    private func createMenuItemWithFeatureIndicator(title: String, image: NSImage, onTap: @escaping () -> Void) -> NSView {
        let menuItem = MenuItemWithNotificationDot(leftImage: image, title: title, onTapMenuItem: onTap)

        let hostingView = NSHostingView(rootView: menuItem)
        hostingView.frame = NSRect(x: 0, y: 0, width: size.width, height: AppVersion.isLiquidGlassSupported ? 24 : 22)
        hostingView.autoresizingMask = [.width, .height]

        return hostingView
    }

    @objc func openDataBrokerProtection(_ sender: NSMenuItem) {
        actionDelegate?.optionsButtonMenuRequestedDataBrokerProtection(self)
    }

    @objc func showNetworkProtectionStatus(_ sender: NSMenuItem) {
        actionDelegate?.optionsButtonMenuRequestedNetworkProtectionPopover(self)
    }

    @MainActor
    @objc func addToDock(_ sender: NSMenuItem) {
        addToDockMenuAction.perform(from: .moreOptionsMenu)
    }

    @MainActor
    @objc func setAsDefault(_ sender: NSMenuItem) {
        PixelKit.fire(GeneralPixel.defaultRequestedFromMoreOptionsMenu, frequency: .dailyAndStandard)
        defaultBrowserPreferences.becomeDefault()
    }

    @MainActor
    @objc func newTab(_ sender: NSMenuItem) {
        PixelKit.fire(MoreOptionsMenuPixel.newTabActionClicked, frequency: .daily)
        tabCollectionViewModel.insertOrAppendNewTab()
    }

    @MainActor
    @objc func newWindow(_ sender: NSMenuItem) {
        PixelKit.fire(MoreOptionsMenuPixel.newWindowActionClicked, frequency: .daily)
        WindowsManager.openNewWindow(burnerMode: .regular)
    }

    @MainActor
    @objc func newBurnerWindow(_ sender: NSMenuItem) {
        PixelKit.fire(MoreOptionsMenuPixel.newBurnerWindowActionClicked, frequency: .daily)
        WindowsManager.openNewWindow(burnerMode: BurnerMode(isBurner: true))
    }

    @MainActor
    @objc func newAiChat(_ sender: NSMenuItem) {
        NSApp.delegateTyped.aiChatConversationSourceHandler.setData(.moreOptionsMenuNewDuckAIChat)
        NSApp.delegateTyped.aiChatTabOpener.openNewAIChat(in: .newTab(selected: true))
        PixelKit.fire(AIChatPixel.aichatApplicationMenuAppClicked, frequency: .dailyAndCount, includeAppVersionParameter: true)
    }

    @MainActor
    @objc func toggleFireproofing(_ sender: NSMenuItem) {
        guard let selectedTabViewModel = tabCollectionViewModel.selectedTabViewModel else {
            Logger.general.error("MainViewController: No tab view model selected")
            return
        }

        PixelKit.fire(MoreOptionsMenuPixel.fireproofSiteActionClicked, frequency: .daily)
        selectedTabViewModel.tab.requestFireproofToggle()
    }

    @objc func bookmarkPage(_ sender: NSMenuItem) {
        actionDelegate?.optionsButtonMenuRequestedBookmarkThisPage(sender)
    }

    @objc func bookmarkAllOpenTabs(_ sender: NSMenuItem) {
        actionDelegate?.optionsButtonMenuRequestedBookmarkAllOpenTabs(sender)
    }

    @objc func openBookmarks(_ sender: NSMenuItem) {
        PixelKit.fire(MoreOptionsMenuPixel.bookmarksActionClicked, frequency: .daily)
        actionDelegate?.optionsButtonMenuRequestedBookmarkPopover(self)
    }

    @objc func openBookmarksManagementInterface(_ sender: NSMenuItem) {
        PixelKit.fire(MoreOptionsMenuPixel.bookmarksActionClicked, frequency: .daily)
        actionDelegate?.optionsButtonMenuRequestedBookmarkManagementInterface(self)
    }

    @objc func openBookmarkImportInterface(_ sender: NSMenuItem) {
        actionDelegate?.optionsButtonMenuRequestedBookmarkImportInterface(self)
    }

    @objc func openBookmarkExportInterface(_ sender: NSMenuItem) {
        actionDelegate?.optionsButtonMenuRequestedBookmarkExportInterface(self)
    }

    @objc func openDownloads(_ sender: NSMenuItem) {
        PixelKit.fire(MoreOptionsMenuPixel.downloadsActionClicked, frequency: .daily)
        actionDelegate?.optionsButtonMenuRequestedDownloadsPopover(self)
    }

    @MainActor
    @objc func startSync(_ sender: NSMenuItem) {
        actionDelegate?.optionsButtonMenuRequestedStartSync(self)
    }

    @objc func openAutofillWithAllItems(_ sender: NSMenuItem) {
        PixelKit.fire(MoreOptionsMenuPixel.passwordsActionClicked, frequency: .daily)
        actionDelegate?.optionsButtonMenuRequestedLoginsPopover(self, selectedCategory: .allItems)
    }

    @objc func openAutofillWithLogins(_ sender: NSMenuItem) {
        PixelKit.fire(MoreOptionsMenuPixel.passwordsActionClicked, frequency: .daily)
        actionDelegate?.optionsButtonMenuRequestedLoginsPopover(self, selectedCategory: .logins)
    }

    @objc func openExternalPasswordManager(_ sender: NSMenuItem) {
        actionDelegate?.optionsButtonMenuRequestedOpenExternalPasswordManager(self)
    }

    @objc func openAutofillWithIdentities(_ sender: NSMenuItem) {
        PixelKit.fire(MoreOptionsMenuPixel.passwordsActionClicked, frequency: .daily)
        actionDelegate?.optionsButtonMenuRequestedLoginsPopover(self, selectedCategory: .identities)
    }

    @objc func openAutofillWithCreditCards(_ sender: NSMenuItem) {
        PixelKit.fire(MoreOptionsMenuPixel.passwordsActionClicked, frequency: .daily)
        actionDelegate?.optionsButtonMenuRequestedLoginsPopover(self, selectedCategory: .cards)
    }

    @MainActor
    @objc func deleteBrowsingData(_ sender: NSMenuItem) {
        PixelKit.fire(MoreOptionsMenuPixel.deleteBrowsingDataActionClicked, frequency: .daily)
        Application.appDelegate.fireCoordinator.fireButtonAction()
    }

    @objc func openPreferences(_ sender: NSMenuItem) {
        PixelKit.fire(MoreOptionsMenuPixel.settingsActionClicked, frequency: .daily)
        actionDelegate?.optionsButtonMenuRequestedPreferences(self)
    }

    @objc func openAppearancePreferences(_ sender: NSMenuItem) {
        actionDelegate?.optionsButtonMenuRequestedAppearancePreferences(self)
    }

    @objc func openAccessibilityPreferences(_ sender: NSMenuItem) {
        actionDelegate?.optionsButtonMenuRequestedAccessibilityPreferences(self)
    }

    @objc func openExtensionsPreferences(_ sender: NSMenuItem) {
        actionDelegate?.optionsButtonMenuRequestedExtensionsPreferences(self)
    }

    @MainActor
    func installPasswordManagerExtension(_ listing: ChromeWebStoreListing) {
        cancelTracking()
        actionDelegate?.optionsButtonMenuRequestedPasswordManagerExtensionInstall(self, listing: listing)
    }

    @MainActor
    /// Removes the promo from the open menu, which stays open.
    func declinePasswordManagerExtensionInstall() {
        passwordManagerPromoOfferDecider.declineInstall()
        passwordManagerPromoItems.forEach(removeItem)
        passwordManagerPromoItems = []
    }

    @objc func openSubscriptionPurchasePage(_ sender: NSMenuItem) {
        PixelKit.fire(MoreOptionsMenuPixel.subscriptionActionClicked, frequency: .daily)
        if let status = subscriptionAppMenuStatus {
            PixelKit.fire(SubscriptionPixel.subscriptionEntryAppMenuSubscriptionClick(status: status))
        }
        actionDelegate?.optionsButtonMenuRequestedSubscriptionPurchasePage(self)
    }

    @objc func openWinBackOfferPurchasePage(_ sender: NSMenuItem) {
        PixelKit.fire(SubscriptionPixel.subscriptionWinBackOfferMainMenuClicked)
        if let status = subscriptionAppMenuStatus {
            PixelKit.fire(SubscriptionPixel.subscriptionEntryAppMenuSubscriptionClick(status: status))
        }
        actionDelegate?.optionsButtonMenuRequestedWinBackOfferPurchasePage(self)
    }

    @objc func openSubscriptionSettings(_ sender: NSMenuItem) {
        actionDelegate?.optionsButtonMenuRequestedSubscriptionPreferences(self)
    }

    @objc func openPaidAIChat(_ sender: NSMenuItem) {
        actionDelegate?.optionsButtonMenuRequestedPaidAIChat(self)
    }

    @objc func openIdentityTheftRestoration(_ sender: NSMenuItem) {
        actionDelegate?.optionsButtonMenuRequestedIdentityTheftRestoration(self)
    }

    @MainActor
    @objc func openFreemiumDBP(_ sender: NSMenuItem) {
        PixelKit.fire(MoreOptionsMenuPixel.dataBrokerProtectionActionClicked, frequency: .dailyAndStandard)

        let entryPoint: FreemiumDBPEntryPoint
        if freemiumDBPUserStateManager.didPostFirstProfileSavedNotification {
            entryPoint = .appMenuPostScan
            dataBrokerProtectionFreemiumPixelHandler.fire(DataBrokerProtectionFreemiumPixels.overFlowResultsCount)
            dataBrokerProtectionFreemiumPixelHandler.fire(DataBrokerProtectionFreemiumPixels.overFlowResults)
        } else {
            entryPoint = .appMenuPreScan
            dataBrokerProtectionFreemiumPixelHandler.fire(DataBrokerProtectionFreemiumPixels.overFlowScanCount)
            dataBrokerProtectionFreemiumPixelHandler.fire(DataBrokerProtectionFreemiumPixels.overFlowScan)
        }

        freemiumDBPPresenter.showFreemiumDBPAndSetActivated(entryPoint: entryPoint,
                                                            windowControllersManager: Application.appDelegate.windowControllersManager)
        notificationCenter.post(name: .freemiumDBPEntryPointActivated, object: nil)
    }

    @MainActor
    @objc func findInPage(_ sender: NSMenuItem) {
        PixelKit.fire(MoreOptionsMenuPixel.findInPageActionClicked, frequency: .daily)
        tabCollectionViewModel.selectedTabViewModel?.showFindInPage()
    }

    @objc func doPrint(_ sender: NSMenuItem) {
        PixelKit.fire(MoreOptionsMenuPixel.printActionClicked, frequency: .daily)
        actionDelegate?.optionsButtonMenuRequestedPrint(self)
    }

    private func addUpdateItem() {
        guard AppVersion.runType != .uiTests,
              let updateController = Application.appDelegate.updateController,
              let update = updateController.latestUpdate else {
            return
        }

        // Log edge cases where menu item appears but doesn't function
        // To be removed in a future version
        if let sparkleUpdateController = updateController as? any SparkleUpdateControlling,
           !update.isInstalled, updateController.updateProgress.isDone {
            sparkleUpdateController.log()
        }

        guard updateController.hasPendingUpdate && updateController.mustShowUpdateIndicators else {
            return
        }

        let menuItem: NSMenuItem = {
            if let sparkleUpdateController = updateController as? any SparkleUpdateControlling {
                return SparkleUpdateMenuItemFactory.menuItem(for: sparkleUpdateController)
            } else {
                return AppStoreUpdateMenuItemFactory.menuItem(for: update)
            }
        }()

        updateMenuItem = menuItem
        addItem(menuItem)

        addReleaseNotesItemIfNeeded()
        addItem(NSMenuItem.separator())
    }

    private func addReleaseNotesItemIfNeeded() {
        guard StandardApplicationBuildType().isSparkleBuild,
              let releaseNotes = NSApp.mainMenuTyped.releaseNotesMenuItem.copy() as? NSMenuItem else {
            return
        }
        releaseNotes.withImage(DesignSystemImages.Glyphs.Size12.note, visibleOnMacOS27: true)
        addItem(releaseNotes)
    }

    /// Adds the prominent update row or card in place of the regular update item at the stages that call for it.
    /// - Returns: Whether a prompt was added.
    @MainActor
    private func addUpdatePromptItem() -> Bool {
        guard AppVersion.runType != .uiTests,
              let updateController = Application.appDelegate.updateController,
              let update = updateController.latestUpdate,
              let menuPrompt = updateController.pendingUpdatePromptStage.prominentMenuPrompt else {
            return false
        }

        let style: UpdateBannerView.Style
        let surface: UpdatePromptSurface
        switch menuPrompt {
        case .row:
            style = .row(title: updateController.updateBannerRowTitle)
            surface = .menuRow
        case .card:
            style = .card
            surface = .menuCard
        }

        let banner = UpdateBannerView(style: style,
                                      version: update.version,
                                      buttonTitle: updateController.updateBannerButtonTitle) { [weak self] in
            self?.cancelTracking()
            UpdateClickReporter().reportClick(on: surface)
            updateController.runUpdateFromPrompt()
        }

        let item = NSMenuItem()
        item.view = banner.embeddedInMenuItemView()
        addItem(item)

        addReleaseNotesItemIfNeeded()
        addItem(NSMenuItem.separator())
        return true
    }

    private func addWindowItems() {
        // New Tab
        addItem(withTitle: UserText.plusButtonNewTabMenuItem, action: #selector(newTab(_:)), keyEquivalent: "t")
            .targetting(self)
            .withImage(moreOptionsMenuIconsProvider.newTabIcon, visibleOnMacOS27: true)

        let newWindowItem = NSMenuItem(title: UserText.newWindowMenuItem, action: #selector(newWindow(_:)), keyEquivalent: "")
            .targetting(self)
            .withImage(moreOptionsMenuIconsProvider.newWindowIcon, visibleOnMacOS27: true)

        let burnerWindowItem = NSMenuItem(title: UserText.newBurnerWindowMenuItem, action: #selector(newBurnerWindow(_:)), keyEquivalent: "")
            .targetting(self)
            .withImage(moreOptionsMenuIconsProvider.newFireWindowIcon, visibleOnMacOS27: true)

        if isFireWindowDefault {
            newWindowItem.keyEquivalent = "n"
            newWindowItem.keyEquivalentModifierMask = [.command, .shift]
            burnerWindowItem.keyEquivalent = "n"
            burnerWindowItem.keyEquivalentModifierMask = [.command]

            addItem(burnerWindowItem)
            addItem(newWindowItem)
        } else {
            burnerWindowItem.keyEquivalent = "n"
            burnerWindowItem.keyEquivalentModifierMask = [.command, .shift]
            newWindowItem.keyEquivalent = "n"
            newWindowItem.keyEquivalentModifierMask = [.command]

            addItem(newWindowItem)
            addItem(burnerWindowItem)
        }

        // New Duck.ai Chat — shown only when the full Duck.ai submenu (more options FF) is off
        if aiChatMenuConfiguration.shouldDisplayAnyAIChatFeature &&
            !aiChatMenuConfiguration.shouldDisplayMoreOptionsMenuShortcut {
            let aiChatItem = NSMenuItem(title: UserText.newAIChatMenuItem,
                                        action: #selector(newAiChat(_:)),
                                        target: self)
            aiChatItem.keyEquivalent = "n"
            aiChatItem.keyEquivalentModifierMask = [.command, .option]
            aiChatItem.withImage(moreOptionsMenuIconsProvider.newAIChatIcon, visibleOnMacOS27: true)
            addItem(aiChatItem)
        }

        addItem(NSMenuItem.separator())
    }

    @MainActor
    private func makeAIChatMenu() -> AIChatMenu {
        let actions = AIChatMenu.Actions.makeDefault(
            conversationSources: .moreOptionsMenu,
            remoteSettings: AIChatRemoteSettings(),
            tabOpener: NSApp.delegateTyped.aiChatTabOpener,
            historyCleaner: NSApp.delegateTyped.aiChatHistoryCleaner,
            windowControllersManager: Application.appDelegate.windowControllersManager,
            aiChatSyncCleaner: { Application.appDelegate.aiChatSyncCleaner }
        )
        return AIChatMenu(suggestionsReader: aiChatSuggestionsReader, actions: actions, maxChatItems: 8, origin: .moreOptionsMenu)
    }

    @MainActor
    private func addUtilityItems() {
        if aiChatMenuConfiguration.shouldDisplayMoreOptionsMenuShortcut {
            let aiChatItem = NSMenuItem(title: "Duck.ai", action: #selector(newAiChat), keyEquivalent: "n")
            aiChatItem.keyEquivalentModifierMask = [.command, .option]
            aiChatItem.withImage(DesignSystemImages.Glyphs.Size12.duckAi, visibleOnMacOS27: true)
            aiChatItem.target = self
            aiChatItem.submenu = makeAIChatMenu()
            addItem(aiChatItem)
        }

        let bookmarksSubMenu = BookmarksSubMenu(targetting: self,
                                                tabCollectionViewModel: tabCollectionViewModel,
                                                bookmarkManager: bookmarkManager,
                                                moreOptionsMenuIconsProvider: moreOptionsMenuIconsProvider,
                                                featureFlagger: featureFlagger)

        addItem(withTitle: UserText.bookmarks, action: #selector(openBookmarks), keyEquivalent: "")
            .targetting(self)
            .withImage(moreOptionsMenuIconsProvider.bookmarksIcon, visibleOnMacOS27: true)
            .withSubmenu(bookmarksSubMenu)
            .withAccessibilityIdentifier("MoreOptionsMenu.openBookmarks")
        addItem(withTitle: UserText.downloads, action: #selector(openDownloads), keyEquivalent: "j")
            .targetting(self)
            .withImage(moreOptionsMenuIconsProvider.downloadsIcon, visibleOnMacOS27: true)

        addItem(withTitle: UserText.mainMenuHistory, action: nil, keyEquivalent: "")
            .withImage(moreOptionsMenuIconsProvider.historyIcon, visibleOnMacOS27: true)
            .withSubmenu(
                HistoryMenu(
                    location: .moreOptionsMenu,
                    historyGroupingDataSource: historyCoordinator,
                    recentlyClosedCoordinator: recentlyClosedCoordinator,
                    featureFlagger: featureFlagger
                )
            )

        let loginsSubMenu = LoginsSubMenu(targetting: self,
                                          passwordManagerCoordinator: passwordManagerCoordinator,
                                          moreOptionsMenuIconsProvider: moreOptionsMenuIconsProvider,
                                          featureFlagger: featureFlagger)

        addItem(withTitle: UserText.passwordManagementTitle, action: #selector(openAutofillWithAllItems), keyEquivalent: "")
            .targetting(self)
            .withImage(moreOptionsMenuIconsProvider.passwordsIcon, visibleOnMacOS27: true)
            .withSubmenu(loginsSubMenu)
            .withAccessibilityIdentifier("MoreOptionsMenu.autofill")

        if webExtensionAvailability.isExtensionManagementAvailable {
            addItem(withTitle: UserText.extensionsSettingsTitle, action: #selector(openExtensionsPreferences), keyEquivalent: "")
                .targetting(self)
                .withImage(moreOptionsMenuIconsProvider.passwordManagerExtensionsIcon, visibleOnMacOS27: true)
                .withAccessibilityIdentifier("MoreOptionsMenu.extensions")

            if case .install(let listing, let source) = passwordManagerPromoOfferDecider.decideOffer(for: .elsewhere) {
                addPasswordManagerInstallPromo(for: listing, detectedIn: source)
            }
        }

        if syncDeviceButtonModel.shouldShowSyncButton {
            addItem(withTitle: UserText.sync, action: #selector(startSync), keyEquivalent: "")
                .targetting(self)
                .withImage(moreOptionsMenuIconsProvider.syncIcon, visibleOnMacOS27: true)
        }

        addItem(NSMenuItem.separator())
    }

    @MainActor
    private func addPasswordManagerInstallPromo(for listing: ChromeWebStoreListing, detectedIn source: DataImport.Source) {
        let promoView = PasswordManagerPromoMenuItemView(listing: listing,
                                                         browserName: source.importSourceName,
                                                         onClick: { [weak self] in self?.installPasswordManagerExtension(listing) },
                                                         onDismiss: { [weak self] in self?.declinePasswordManagerExtensionInstall() })
        let promoItem = NSMenuItem()
            .withAccessibilityIdentifier("MoreOptionsMenu.passwordManagerInstallPromo")
        promoItem.view = promoView.embeddedInMenuItemView(themeManager: themeManager)
        passwordManagerPromoItems = [promoItem]

        // The group's closing separator already follows when Sync is hidden.
        if syncDeviceButtonModel.shouldShowSyncButton {
            passwordManagerPromoItems.append(.separator())
        }
        passwordManagerPromoItems.forEach(addItem)
    }

    @MainActor
    private func addSubscriptionAndFreemiumDBPItems() {
        addSubscriptionItems()
        addFreemiumDBPItem()
        addItem(NSMenuItem.separator())
    }

    @MainActor
    private func addSubscriptionItems() {
        func shouldHideDueToNoProduct() -> Bool {
            let platform = subscriptionManager.currentEnvironment.purchasePlatform
            return platform == .appStore && subscriptionManager.hasAppStoreProductsAvailable == false
        }

        // Check if user is eligible for Win-back Offer
        if winBackOfferVisibilityManager.isOfferAvailable {
            addItem(makeWinBackOfferMenuItem())
            subscriptionAppMenuStatus = .churned
            PixelKit.fire(SubscriptionPixel.subscriptionWinBackOfferMainMenuShown)
            if let status = subscriptionAppMenuStatus {
                PixelKit.fire(SubscriptionPixel.subscriptionEntryAppMenuImpression(status: status))
            }
            return
        }

        if !subscriptionManager.isUserAuthenticated {

            var subscriptionItem = NSMenuItem(title: UserText.subscriptionOptionsMenuItem)
                .withImage(moreOptionsMenuIconsProvider.subscriptionIcon, visibleOnMacOS27: true)

            if subscriptionManager.isUserEligibleForFreeTrial() &&
               !freeTrialBadgePersistor.hasReachedViewLimit {
                subscriptionItem = NSMenuItem.createMenuItemWithBadge(
                    title: UserText.subscriptionOptionsMenuItem,
                    badgeText: UserText.subscriptionOptionsMenuItemFreeTrialBadge,
                    action: #selector(openSubscriptionPurchasePage(_:)),
                    target: self,
                    image: moreOptionsMenuIconsProvider.subscriptionIcon,
                    menu: self
                )
                subscriptionAppMenuStatus = .freeEligible
            } else {
                subscriptionItem.target = self
                subscriptionItem.action = #selector(openSubscriptionPurchasePage(_:))
                subscriptionAppMenuStatus = .freeIneligible
            }

            // Do not add for App Store when purchase not available in the region
            if !shouldHideDueToNoProduct() {
                addItem(subscriptionItem)
                if let status = subscriptionAppMenuStatus {
                    PixelKit.fire(SubscriptionPixel.subscriptionEntryAppMenuImpression(status: status))
                }
            }
        } else {
            let subscriptionItem = NSMenuItem(title: UserText.subscriptionOptionsMenuItem)
                .withImage(moreOptionsMenuIconsProvider.subscriptionIcon, visibleOnMacOS27: true)

            subscriptionItem.submenu = SubscriptionSubMenu(targeting: self,
                                                         subscriptionFeatureAvailability: DefaultSubscriptionFeatureAvailability(),
                                                         subscriptionManager: subscriptionManager,
                                                         moreOptionsMenuIconsProvider: moreOptionsMenuIconsProvider,
                                                         featureFlagger: featureFlagger,
                                                         onComplete: { [weak self] in
                                                             self?.submenuBuildingCompleteSubject.send(true)
                                                         })
            addItem(subscriptionItem)
        }
    }

    private func makeWinBackOfferMenuItem() -> NSMenuItem {
        return NSMenuItem.createMenuItemWithBadge(
            title: UserText.subscriptionOptionsMenuItem,
            badgeText: UserText.winBackCampaignMenuBadgeText,
            action: #selector(openWinBackOfferPurchasePage(_:)),
            target: self,
            image: moreOptionsMenuIconsProvider.subscriptionIcon,
            menu: self
        )
    }

    @MainActor
    private func addFreemiumDBPItem() {
        guard freemiumDBPFeature.isAvailable else { return }

        let freemiumDBPItem = NSMenuItem(title: UserText.freemiumDBPOptionsMenuItem)
            .withImage(moreOptionsMenuIconsProvider.personalInformationRemovalIcon, visibleOnMacOS27: true)

        freemiumDBPItem.target = self
        freemiumDBPItem.action = #selector(openFreemiumDBP(_:))

        if freemiumDBPUserStateManager.didPostFirstProfileSavedNotification {
            dataBrokerProtectionFreemiumPixelHandler.fire(DataBrokerProtectionFreemiumPixels.overFlowResultsImpressionCount)
            dataBrokerProtectionFreemiumPixelHandler.fire(DataBrokerProtectionFreemiumPixels.overFlowResultsImpression)
        } else {
            dataBrokerProtectionFreemiumPixelHandler.fire(DataBrokerProtectionFreemiumPixels.overFlowScanImpressionCount)
            dataBrokerProtectionFreemiumPixelHandler.fire(DataBrokerProtectionFreemiumPixels.overFlowScanImpression)
        }

        addItem(freemiumDBPItem)
    }

    @MainActor
    private func addPageItems() {
        guard let tabViewModel = tabCollectionViewModel.selectedTabViewModel,
              let url = tabViewModel.tab.content.userEditableUrl else { return }
        let oldItemsCount = items.count

        if url.canFireproof, let host = url.host {
            let isFireproof = fireproofDomains.isFireproof(fireproofDomain: host)
            let title = isFireproof ? UserText.removeFireproofing : UserText.fireproofSite
            let image: NSImage = isFireproof ? moreOptionsMenuIconsProvider.removeFireproofIcon : moreOptionsMenuIconsProvider.fireproofSiteIcon

            addItem(withTitle: title, action: #selector(toggleFireproofing(_:)), keyEquivalent: "")
                .targetting(self)
                .withImage(image, visibleOnMacOS27: true)
        } else {
            addItem(withTitle: UserText.fireproofSite, action: nil, keyEquivalent: "")
                .withImage(moreOptionsMenuIconsProvider.fireproofSiteIcon, visibleOnMacOS27: true)
        }

        addItem(withTitle: UserText.deleteBrowsingDataMenuItem, action: #selector(deleteBrowsingData(_:)), keyEquivalent: "")
            .targetting(self)
            .withImage(moreOptionsMenuIconsProvider.deleteBrowsingDataIcon, visibleOnMacOS27: true)

        addItem(NSMenuItem.separator())

        addItem(withTitle: UserText.findInPageMenuItem, action: tabViewModel.canFindInPage ? #selector(findInPage(_:)) : nil, keyEquivalent: "f")
            .targetting(self)
            .withImage(moreOptionsMenuIconsProvider.findInPageIcon, visibleOnMacOS27: true)
            .withAccessibilityIdentifier("MoreOptionsMenu.findInPage")

        let shareItem = addItem(withTitle: UserText.shareMenuItem, action: nil, keyEquivalent: "")
            .targetting(self)
            .withImage(moreOptionsMenuIconsProvider.shareIcon, visibleOnMacOS27: true)
            .withSubmenu(sharingMenu)
        shareItem.isEnabled = tabViewModel.canShare

        addItem(withTitle: UserText.printMenuItem, action: tabViewModel.canPrint ? #selector(doPrint(_:)) : nil, keyEquivalent: "")
            .targetting(self)
            .withImage(moreOptionsMenuIconsProvider.printIcon, visibleOnMacOS27: true)

        if items.count > oldItemsCount {
            addItem(NSMenuItem.separator())
        }
    }

    private func makeNetworkProtectionItem() -> NSMenuItem {
        let networkProtectionItem = NSMenuItem(title: "", action: #selector(showNetworkProtectionStatus(_:)), keyEquivalent: "")
            .targetting(self)
            .withImage(.image(for: .vpnIcon), visibleOnMacOS27: true)

        networkProtectionItem.title = UserText.networkProtection

        return networkProtectionItem
    }

    func menuWillOpen(_ menu: NSMenu) {
        guard let updateController = Application.appDelegate.updateController else { return }

        if updateController.clearsNotificationDotOnMenuOpen,
           updateController.hasPendingUpdate,
           updateController.needsNotificationDot {
            updateController.needsNotificationDot = false
        }

        // Increment free trial badge view count if the user is eligible and badge is shown
        if !subscriptionManager.isUserAuthenticated &&
           subscriptionManager.isUserEligibleForFreeTrial() &&
           !freeTrialBadgePersistor.hasReachedViewLimit {
            freeTrialBadgePersistor.incrementViewCount()
        }
    }

    func menuDidClose(_ menu: NSMenu) {
        dockCustomizer.didCloseMoreOptionsMenu()
    }

    override func performActionForItem(at index: Int) {
        if let item = item(at: index), item == updateMenuItem {
            UpdateClickReporter().reportClick(on: .menuItem)
        }
        super.performActionForItem(at: index)
    }
}

final class EmailOptionsButtonSubMenu: NSMenu {

    private let tabCollectionViewModel: TabCollectionViewModel
    private let emailManager: EmailManager
    private let subscriptionManager: any SubscriptionManager
    private var emailProtectionDidChangeCancellable: AnyCancellable?

    init(tabCollectionViewModel: TabCollectionViewModel,
         emailManager: EmailManager,
         subscriptionManager: any SubscriptionManager,
         moreOptionsMenuIconsProvider: MoreOptionsMenuIconsProviding) {
        self.tabCollectionViewModel = tabCollectionViewModel
        self.emailManager = emailManager
        self.subscriptionManager = subscriptionManager
        super.init(title: UserText.emailOptionsMenuItem)

        updateMenuItems(moreOptionsMenuIconsProvider: moreOptionsMenuIconsProvider)

        emailProtectionDidChangeCancellable = Publishers
            .Merge(
                NotificationCenter.default.publisher(for: .emailDidSignIn),
                NotificationCenter.default.publisher(for: .emailDidSignOut)
            )
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                self?.updateMenuItems(moreOptionsMenuIconsProvider: moreOptionsMenuIconsProvider)
            }
    }

    required init(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    private func updateMenuItems(moreOptionsMenuIconsProvider: MoreOptionsMenuIconsProviding) {
        removeAllItems()
        if emailManager.isSignedIn {
            addItem(withTitle: UserText.emailOptionsMenuCreateAddressSubItem, action: #selector(createAddressAction(_:)), keyEquivalent: "")
                .targetting(self)
                .withImage(moreOptionsMenuIconsProvider.emailGenerateAddressIcon, visibleOnMacOS27: true)

            addItem(withTitle: UserText.emailOptionsMenuManageAccountSubItem, action: #selector(manageAccountAction(_:)), keyEquivalent: "")
                .targetting(self)
                .withImage(moreOptionsMenuIconsProvider.emailManageAccount, visibleOnMacOS27: true)

            addItem(.separator())

            addItem(withTitle: UserText.emailOptionsMenuTurnOffSubItem, action: #selector(turnOffEmailAction(_:)), keyEquivalent: "")
                .targetting(self)
                .withImage(moreOptionsMenuIconsProvider.emailProtectionTurnOffIcon, visibleOnMacOS27: true)

        } else {
            addItem(withTitle: UserText.emailOptionsMenuTurnOnSubItem, action: #selector(turnOnEmailAction(_:)), keyEquivalent: "")
                .targetting(self)
                .withImage(moreOptionsMenuIconsProvider.emailProtectionTurnOnIcon, visibleOnMacOS27: true)
        }
    }

    override func performActionForItem(at index: Int) {
        PixelKit.fire(
            MoreOptionsMenuPixel.emailProtectionActionClicked,
            frequency: .dailyAndStandard,
            withAdditionalParameters: ["subscribed": String(subscriptionManager.isUserAuthenticated)]
        )
        super.performActionForItem(at: index)
    }

    @MainActor
    @objc func manageAccountAction(_ sender: NSMenuItem) {
        let tab = Tab(content: .url(EmailUrls().emailProtectionAccountLink, source: .ui), shouldLoadInBackground: true, burnerMode: tabCollectionViewModel.burnerMode)
        tabCollectionViewModel.append(tab: tab)
    }

    @objc func createAddressAction(_ sender: NSMenuItem) {
        assert(emailManager.requestDelegate != nil, "No requestDelegate on emailManager")

        emailManager.getAliasIfNeededAndConsume { [weak self] alias, error in
            guard let self = self, let alias = alias else {
                assertionFailure(error?.localizedDescription ?? "Unexpected email error")
                return
            }

            let address = self.emailManager.emailAddressFor(alias)
            let pixelParameters = self.emailManager.emailPixelParameters
            self.emailManager.updateLastUseDate()

            PixelKit.fire(NonStandardPixel.emailUserCreatedAlias,
                          withAdditionalParameters: pixelParameters)

            NSPasteboard.general.copy(address)
            NotificationCenter.default.post(name: NSNotification.Name.privateEmailCopiedToClipboard, object: nil)
        }
    }

    @objc func turnOffEmailAction(_ sender: NSMenuItem) {
        let alert = NSAlert.disableEmailProtection()
        let response = alert.runModal()
        if response == .alertFirstButtonReturn {
            try? emailManager.signOut()
        }
    }

    @MainActor
    @objc func turnOnEmailAction(_ sender: NSMenuItem) {
        let tab = Tab(content: .url(EmailUrls().emailProtectionLink, source: .ui), shouldLoadInBackground: true, burnerMode: tabCollectionViewModel.burnerMode)
        tabCollectionViewModel.append(tab: tab)
    }
}

final class FeedbackSubMenu: NSMenu, NSMenuDelegate {
    private let authenticationStateProvider: any SubscriptionAuthenticationStateProvider
    private let internalUserDecider: InternalUserDecider
    private let featureFlagger: FeatureFlagger
    private weak var target: AnyObject?
    private let moreOptionsMenuIconsProvider: MoreOptionsMenuIconsProviding
    private var isPopulated = false

    init(targetting target: AnyObject,
         authenticationStateProvider: any SubscriptionAuthenticationStateProvider,
         internalUserDecider: InternalUserDecider,
         moreOptionsMenuIconsProvider: MoreOptionsMenuIconsProviding,
         featureFlagger: FeatureFlagger) {
        self.authenticationStateProvider = authenticationStateProvider
        self.internalUserDecider = internalUserDecider
        self.featureFlagger = featureFlagger
        self.target = target
        self.moreOptionsMenuIconsProvider = moreOptionsMenuIconsProvider
        super.init(title: UserText.sendFeedback)

        if featureFlagger.isFeatureOn(.lazyMenuRebuild) {
            addItem(NSMenuItem())
            delegate = self
        } else {
            updateMenuItems(targetting: target,
                            featureFlagger: featureFlagger,
                            moreOptionsMenuIconsProvider: moreOptionsMenuIconsProvider)
        }
    }

    required init(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        guard !isPopulated else { return }
        isPopulated = true
        removeAllItems()
        guard let target else { return }
        updateMenuItems(targetting: target,
                        featureFlagger: featureFlagger,
                        moreOptionsMenuIconsProvider: moreOptionsMenuIconsProvider)
    }

    private func updateMenuItems(targetting target: AnyObject,
                                 featureFlagger: FeatureFlagger,
                                 moreOptionsMenuIconsProvider: MoreOptionsMenuIconsProviding) {
        removeAllItems()
        feedbackFlow(moreOptionsMenuIconsProvider: moreOptionsMenuIconsProvider)

        if authenticationStateProvider.isUserAuthenticated {
            addItem(.separator())

            let sendPProFeedbackItem = NSMenuItem(title: UserText.sendSubscriptionFeedback,
                                                  action: #selector(sendSubscriptionFeedback(_:)),
                                                  keyEquivalent: "")
                .targetting(self)
                .withImage(moreOptionsMenuIconsProvider.sendSubscriptionFeedbackIcon, visibleOnMacOS27: true)
            addItem(sendPProFeedbackItem)
        }

        if internalUserDecider.isInternalUser {
            addItem(.separator())
            addItem(withTitle: "Copy Version", action: #selector(AppDelegate.copyVersion(_:)), keyEquivalent: "")
        }
    }

    private func feedbackFlow(moreOptionsMenuIconsProvider: MoreOptionsMenuIconsProviding) {
        let reportBrokenSiteItem = NSMenuItem(title: UserText.reportBrokenSite,
                                              action: #selector(AppDelegate.openReportBrokenSite(_:)),
                                              keyEquivalent: "")
            .withImage(moreOptionsMenuIconsProvider.reportBrokenSiteIcon, visibleOnMacOS27: true)
        addItem(reportBrokenSiteItem)

        addItem(.separator())

        let reportABrowserProblemItem = NSMenuItem(title: UserText.reportBrowserProblem,
                                                   action: #selector(AppDelegate.openReportABrowserProblem(_:)),
                                                   keyEquivalent: "")
            .withImage(DesignSystemImages.Glyphs.Size12.feedbackAlert, visibleOnMacOS27: true)
        addItem(reportABrowserProblemItem)

        let requestANewFeatureItem = NSMenuItem(title: UserText.requestNewFeature,
                                                action: #selector(AppDelegate.openRequestANewFeature(_:)),
                                                keyEquivalent: "")
            .withImage(DesignSystemImages.Glyphs.Size12.windowNew, visibleOnMacOS27: true)
        addItem(requestANewFeatureItem)
    }

    @MainActor
    @objc private func sendFeedback(_ sender: Any?) {
        PixelKit.fire(MoreOptionsMenuPixel.feedbackActionClicked, frequency: .daily)
        Application.appDelegate.openFeedback(sender)
    }

    @MainActor
    @objc private func sendSubscriptionFeedback(_ sender: Any?) {
        PixelKit.fire(MoreOptionsMenuPixel.feedbackActionClicked, frequency: .daily)
        Application.appDelegate.openPProFeedback(sender)
    }
}

final class ZoomSubMenu: NSMenu, NSMenuDelegate {

    private weak var target: AnyObject?
    private weak var tabCollectionViewModel: TabCollectionViewModel?
    private let moreOptionsMenuIconsProvider: MoreOptionsMenuIconsProviding
    private let featureFlagger: FeatureFlagger
    private var isPopulated = false

    @MainActor
    init(targetting target: AnyObject,
         tabCollectionViewModel: TabCollectionViewModel,
         moreOptionsMenuIconsProvider: MoreOptionsMenuIconsProviding,
         featureFlagger: FeatureFlagger) {
        self.target = target
        self.tabCollectionViewModel = tabCollectionViewModel
        self.moreOptionsMenuIconsProvider = moreOptionsMenuIconsProvider
        self.featureFlagger = featureFlagger
        super.init(title: UserText.zoom)

        if featureFlagger.isFeatureOn(.lazyMenuRebuild) {
            addItem(NSMenuItem())
            delegate = self
        } else {
            updateMenuItems(with: tabCollectionViewModel,
                            targetting: target,
                            moreOptionsMenuIconsProvider: moreOptionsMenuIconsProvider)
        }
    }

    required init(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    @MainActor
    func menuNeedsUpdate(_ menu: NSMenu) {
        guard !isPopulated else { return }
        isPopulated = true
        removeAllItems()
        guard let target, let tabCollectionViewModel else { return }
        updateMenuItems(with: tabCollectionViewModel,
                        targetting: target,
                        moreOptionsMenuIconsProvider: moreOptionsMenuIconsProvider)
    }

    @MainActor
    private func updateMenuItems(with tabCollectionViewModel: TabCollectionViewModel, targetting target: AnyObject, moreOptionsMenuIconsProvider: MoreOptionsMenuIconsProviding) {
        removeAllItems()
        zoomItems.removeAll()

        let fullScreenItem = (NSApp.mainMenuTyped.toggleFullscreenMenuItem.copy() as? NSMenuItem)!
            .withImage(moreOptionsMenuIconsProvider.enterFullscreenIcon, visibleOnMacOS27: true)
        addItem(fullScreenItem)

        addItem(.separator())

        let zoomInItem = (NSApp.mainMenuTyped.zoomInMenuItem.copy() as? NSMenuItem)!
            .withImage(moreOptionsMenuIconsProvider.zoomInIcon, visibleOnMacOS27: true)
        addItem(zoomInItem)

        let zoomOutItem = (NSApp.mainMenuTyped.zoomOutMenuItem.copy() as? NSMenuItem)!
            .withImage(moreOptionsMenuIconsProvider.zoomOutIcon, visibleOnMacOS27: true)
        addItem(zoomOutItem)

        let actualSizeItem = (NSApp.mainMenuTyped.actualSizeMenuItem.copy() as? NSMenuItem)!
            .withImage(NSImage(), visibleOnMacOS27: true) // add left padding for the Actual Size item
        addItem(actualSizeItem)

        addItem(.separator())

        let globalZoomSettingItem = NSMenuItem(title: UserText.defaultZoomPageMoreOptionsItem,
                                               action: #selector(MoreOptionsMenu.openAccessibilityPreferences(_:)),
                                               target: target)
            .withImage(moreOptionsMenuIconsProvider.changeDefaultZoomIcon, visibleOnMacOS27: true)
        addItem(globalZoomSettingItem)

        zoomItems = [zoomInItem, zoomOutItem, actualSizeItem]
    }

    private var zoomItems: [NSMenuItem] = []
}

final class BookmarksSubMenu: NSMenu, NSMenuDelegate {

    private weak var target: AnyObject?
    private weak var tabCollectionViewModel: TabCollectionViewModel?
    private let bookmarkManager: BookmarkManager
    private let moreOptionsMenuIconsProvider: MoreOptionsMenuIconsProviding
    private let featureFlagger: FeatureFlagger
    private var isPopulated = false

    @MainActor
    init(targetting target: AnyObject,
         tabCollectionViewModel: TabCollectionViewModel,
         bookmarkManager: BookmarkManager,
         moreOptionsMenuIconsProvider: MoreOptionsMenuIconsProviding,
         featureFlagger: FeatureFlagger
    ) {
        self.target = target
        self.tabCollectionViewModel = tabCollectionViewModel
        self.bookmarkManager = bookmarkManager
        self.moreOptionsMenuIconsProvider = moreOptionsMenuIconsProvider
        self.featureFlagger = featureFlagger
        super.init(title: UserText.passwordManagementTitle)
        self.autoenablesItems = false

        if featureFlagger.isFeatureOn(.lazyMenuRebuild) {
            addItem(NSMenuItem())
            delegate = self
        } else {
            addMenuItems(with: tabCollectionViewModel,
                         target: target,
                         bookmarkManager: bookmarkManager,
                         moreOptionsMenuIconsProvider: moreOptionsMenuIconsProvider)
        }
    }

    required init(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    @MainActor
    func menuNeedsUpdate(_ menu: NSMenu) {
        guard !isPopulated else { return }
        isPopulated = true
        removeAllItems()
        guard let target, let tabCollectionViewModel else { return }
        addMenuItems(with: tabCollectionViewModel,
                     target: target,
                     bookmarkManager: bookmarkManager,
                     moreOptionsMenuIconsProvider: moreOptionsMenuIconsProvider)
    }

    @MainActor
    private func addMenuItems(with tabCollectionViewModel: TabCollectionViewModel,
                              target: AnyObject,
                              bookmarkManager: BookmarkManager,
                              moreOptionsMenuIconsProvider: MoreOptionsMenuIconsProviding) {
        let bookmarkPageItem = addItem(withTitle: UserText.bookmarkThisPage, action: #selector(MoreOptionsMenu.bookmarkPage(_:)), keyEquivalent: "d")
            .withModifierMask([.command])
            .targetting(target)
            .withAccessibilityIdentifier("MoreOptionsMenu.bookmarkPage")
            .withImage(DesignSystemImages.Glyphs.Size12.bookmarkAdd, visibleOnMacOS27: true)

        bookmarkPageItem.isEnabled = tabCollectionViewModel.selectedTabViewModel?.canBeBookmarked == true

        let bookmarkAllTabsItem = addItem(withTitle: UserText.bookmarkAllTabs, action: #selector(MoreOptionsMenu.bookmarkAllOpenTabs(_:)), keyEquivalent: "d")
            .withModifierMask([.command, .shift])
            .targetting(target)

        bookmarkAllTabsItem.isEnabled = tabCollectionViewModel.canBookmarkAllOpenTabs()

        addItem(NSMenuItem.separator())

        addItem(withTitle: UserText.bookmarksShowToolbarPanel, action: #selector(MoreOptionsMenu.openBookmarks(_:)), keyEquivalent: "")
            .targetting(target)

        BookmarksBarMenuFactory.addToMenu(self, prefs: NSApp.delegateTyped.appearancePreferences)

        addItem(withTitle: UserText.bookmarksManageBookmarks, action: #selector(MoreOptionsMenu.openBookmarksManagementInterface), keyEquivalent: "b")
            .withModifierMask([.command, .option])
            .targetting(target)
            .withImage(DesignSystemImages.Glyphs.Size12.bookmarks, visibleOnMacOS27: true)

        addItem(NSMenuItem.separator())

        if let favorites = bookmarkManager.list?.favoriteBookmarks {
            let favoriteViewModels = favorites.compactMap(BookmarkViewModel.init(entity:))
            let potentialItems = bookmarkMenuItems(from: favoriteViewModels)

            let favoritesItem = addItem(withTitle: UserText.favorites, action: nil, keyEquivalent: "")
            favoritesItem.submenu = NSMenu().buildItems {
                NSMenuItem(title: UserText.mainMenuHistoryFavoriteThisPage, action: #selector(MainViewController.favoriteThisPage), keyEquivalent: "")
                    .withImage(moreOptionsMenuIconsProvider.favoritesIcon, visibleOnMacOS27: true)
                NSMenuItem.separator()
                potentialItems
            }
            favoritesItem.withImage(moreOptionsMenuIconsProvider.favoritesIcon, visibleOnMacOS27: true)

            addItem(NSMenuItem.separator())
        }

        guard let entities = bookmarkManager.list?.topLevelEntities else {
            return
        }

        let bookmarkViewModels = entities.compactMap(BookmarkViewModel.init(entity:))
        let menuItems = bookmarkMenuItems(from: bookmarkViewModels, topLevel: true)

        self.items.append(contentsOf: menuItems)

        addItem(NSMenuItem.separator())

        addItem(withTitle: UserText.importBookmarks, action: #selector(MoreOptionsMenu.openBookmarkImportInterface(_:)), keyEquivalent: "")
            .targetting(target)
            .withImage(DesignSystemImages.Glyphs.Size12.import, visibleOnMacOS27: true)

        let exportBookmarItem = NSMenuItem(title: UserText.exportBookmarks, action: #selector(MoreOptionsMenu.openBookmarkExportInterface(_:)), keyEquivalent: "").targetting(target)
            .withImage(DesignSystemImages.Glyphs.Size12.export, visibleOnMacOS27: true)
        exportBookmarItem.isEnabled = bookmarkManager.list?.totalBookmarks != 0
        addItem(exportBookmarItem)

        alignItemTextWithIcons()
    }

    @MainActor
    private func bookmarkMenuItems(from bookmarkViewModels: [BookmarkViewModel], topLevel: Bool = true) -> [NSMenuItem] {
        var menuItems = [NSMenuItem]()

        if !topLevel {
            let showOpenInTabsItem = bookmarkViewModels.compactMap { $0.entity as? Bookmark }.count > 1
            if showOpenInTabsItem {
                menuItems.append(NSMenuItem(bookmarkViewModels: bookmarkViewModels))
                menuItems.append(.separator())
            }
        }

        for viewModel in bookmarkViewModels {
            let menuItem = NSMenuItem(bookmarkViewModel: viewModel)

            if let folder = viewModel.entity as? BookmarkFolder {
                let subMenu = NSMenu(title: folder.title)
                let childViewModels = folder.children.map(BookmarkViewModel.init)
                let childMenuItems = bookmarkMenuItems(from: childViewModels, topLevel: false)
                subMenu.items = childMenuItems

                if !subMenu.items.isEmpty {
                    menuItem.submenu = subMenu
                }
            }

            menuItems.append(menuItem)
        }

        return menuItems
    }

    override func performActionForItem(at index: Int) {
        PixelKit.fire(MoreOptionsMenuPixel.bookmarksActionClicked, frequency: .daily)
        super.performActionForItem(at: index)
    }
}

final class LoginsSubMenu: NSMenu, NSMenuDelegate {
    let passwordManagerCoordinator: PasswordManagerCoordinating
    private weak var target: AnyObject?
    private let moreOptionsMenuIconsProvider: MoreOptionsMenuIconsProviding
    private let featureFlagger: FeatureFlagger
    private var isPopulated = false

    init(targetting target: AnyObject,
         passwordManagerCoordinator: PasswordManagerCoordinating,
         moreOptionsMenuIconsProvider: MoreOptionsMenuIconsProviding,
         featureFlagger: FeatureFlagger) {
        self.passwordManagerCoordinator = passwordManagerCoordinator
        self.target = target
        self.moreOptionsMenuIconsProvider = moreOptionsMenuIconsProvider
        self.featureFlagger = featureFlagger
        super.init(title: UserText.passwordManagementTitle)

        if featureFlagger.isFeatureOn(.lazyMenuRebuild) {
            addItem(NSMenuItem())
            delegate = self
        } else {
            updateMenuItems(with: target, moreOptionsMenuIconsProvider: moreOptionsMenuIconsProvider)
        }
    }

    required init(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        guard !isPopulated else { return }
        isPopulated = true
        removeAllItems()
        guard let target else { return }
        updateMenuItems(with: target, moreOptionsMenuIconsProvider: moreOptionsMenuIconsProvider)
    }

    private func updateMenuItems(with target: AnyObject,
                                 moreOptionsMenuIconsProvider: MoreOptionsMenuIconsProviding) {
        addItem(withTitle: UserText.passwordManagementAllItems, action: #selector(MoreOptionsMenu.openAutofillWithAllItems), keyEquivalent: "")
            .targetting(target)
            .withAccessibilityIdentifier("LoginsSubMenu.allItems")

        addItem(NSMenuItem.separator())

        let autofillSelector: Selector
        let autofillTitle: String

        if passwordManagerCoordinator.isEnabled {
            autofillSelector = #selector(MoreOptionsMenu.openExternalPasswordManager)
            autofillTitle = "\(UserText.passwordManagementLogins) (\(UserText.openIn(value: passwordManagerCoordinator.displayName)))"
        } else {
            autofillSelector = #selector(MoreOptionsMenu.openAutofillWithLogins)
            autofillTitle = UserText.passwordManagementLogins
        }

        addItem(withTitle: autofillTitle, action: autofillSelector, keyEquivalent: "")
            .targetting(target)
            .withImage(moreOptionsMenuIconsProvider.passwordsSubMenuIcon, visibleOnMacOS27: true)
            .withAccessibilityIdentifier("LoginsSubMenu.passwords")

        addItem(withTitle: UserText.passwordManagementIdentities, action: #selector(MoreOptionsMenu.openAutofillWithIdentities), keyEquivalent: "")
            .targetting(target)
            .withImage(moreOptionsMenuIconsProvider.identitiesIcon, visibleOnMacOS27: true)
            .withAccessibilityIdentifier("LoginsSubMenu.identities")

        addItem(withTitle: UserText.passwordManagementCreditCards, action: #selector(MoreOptionsMenu.openAutofillWithCreditCards), keyEquivalent: "")
            .targetting(target)
            .withImage(moreOptionsMenuIconsProvider.creditCardsIcon, visibleOnMacOS27: true)
            .withAccessibilityIdentifier("LoginsSubMenu.creditCards")
    }

}

final class HelpSubMenu: NSMenu, NSMenuDelegate {

    private weak var target: AnyObject?
    private let featureFlagger: FeatureFlagger
    private var isPopulated = false

    @MainActor
    init(targetting target: AnyObject, featureFlagger: FeatureFlagger) {
        self.target = target
        self.featureFlagger = featureFlagger
        super.init(title: UserText.mainMenuHelp)

        if featureFlagger.isFeatureOn(.lazyMenuRebuild) {
            addItem(NSMenuItem())
            delegate = self
        } else {
            updateMenuItems(targetting: target)
        }
    }

    required init(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    @MainActor
    func menuNeedsUpdate(_ menu: NSMenu) {
        guard !isPopulated else { return }
        isPopulated = true
        removeAllItems()
        guard let target else { return }
        updateMenuItems(targetting: target)
    }

    @MainActor
    private func updateMenuItems(targetting target: AnyObject) {
        removeAllItems()

        let about = (NSApp.mainMenuTyped.aboutMenuItem.copy() as? NSMenuItem)!
            .withImage(DesignSystemImages.Glyphs.Size12.info, visibleOnMacOS27: true)
        addItem(about)

        if StandardApplicationBuildType().isSparkleBuild,
           let releaseNotes = NSApp.mainMenuTyped.releaseNotesMenuItem.copy() as? NSMenuItem,
           let whatIsNew = (NSApp.mainMenuTyped.whatIsNewMenuItem.copy() as? NSMenuItem) {
            releaseNotes.withImage(DesignSystemImages.Glyphs.Size12.note, visibleOnMacOS27: true)
            whatIsNew.withImage(DesignSystemImages.Glyphs.Size12.news, visibleOnMacOS27: true)
            addItem(releaseNotes)
            addItem(whatIsNew)
        }

        let feedback = (NSApp.mainMenuTyped.sendFeedbackMenuItem.copy() as? NSMenuItem)!
            .withImage(DesignSystemImages.Glyphs.Size12.feedback, visibleOnMacOS27: true)
        addItem(feedback)
    }

    override func performActionForItem(at index: Int) {
        PixelKit.fire(MoreOptionsMenuPixel.helpActionClicked, frequency: .daily)
        super.performActionForItem(at: index)
    }
}

final class SubscriptionSubMenu: NSMenu, NSMenuDelegate {

    var subscriptionFeatureAvailability: SubscriptionFeatureAvailability
    var subscriptionManager: any SubscriptionManager

    var networkProtectionItem: NSMenuItem!
    var dataBrokerProtectionItem: NSMenuItem!
    var paidAIChatItem: NSMenuItem!
    var identityTheftRestorationItem: NSMenuItem!
    var subscriptionSettingsItem: NSMenuItem!

    private let moreOptionsMenuIconsProvider: MoreOptionsMenuIconsProviding
    private let featureFlagger: FeatureFlagger

    init(targeting target: AnyObject,
         subscriptionFeatureAvailability: SubscriptionFeatureAvailability,
         subscriptionManager: any SubscriptionManager,
         moreOptionsMenuIconsProvider: MoreOptionsMenuIconsProviding,
         featureFlagger: FeatureFlagger,
         onComplete: @escaping () -> Void = {}) {

        self.subscriptionFeatureAvailability = subscriptionFeatureAvailability
        self.subscriptionManager = subscriptionManager
        self.moreOptionsMenuIconsProvider = moreOptionsMenuIconsProvider
        self.featureFlagger = featureFlagger

        super.init(title: "")

        self.networkProtectionItem = makeNetworkProtectionItem(target: target)
        self.dataBrokerProtectionItem = makeDataBrokerProtectionItem(target: target)
        self.paidAIChatItem = makePaidAIChatItem(target: target)
        self.identityTheftRestorationItem = makeIdentityTheftRestorationItem(target: target)
        self.subscriptionSettingsItem = makeSubscriptionSettingsItem(target: target)

        delegate = self

        Task {
            await addMenuItems()
            onComplete()
        }
    }

    required init(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    @MainActor
    private func addMenuItems() async {
        // This requires follow-up work:
        // https://app.asana.com/1/137249556945/task/1210799126744217
        let features = (try? await subscriptionManager.currentSubscriptionFeatures(forceRefresh: false)) ?? []

        if features.contains(.networkProtection) {
            addItem(networkProtectionItem)
        }
        if features.contains(.dataBrokerProtection) {
            addItem(dataBrokerProtectionItem)
        }
        if features.contains(.paidAIChat) {
            addItem(paidAIChatItem)
        }
        if features.contains(.identityTheftRestoration) || features.contains(.identityTheftRestorationGlobal) {
            addItem(identityTheftRestorationItem)
        }
        addItem(NSMenuItem.separator())
        addItem(subscriptionSettingsItem)
    }

    private func makeNetworkProtectionItem(target: AnyObject) -> NSMenuItem {
        return NSMenuItem(title: UserText.networkProtection,
                   action: #selector(MoreOptionsMenu.showNetworkProtectionStatus(_:)),
                   keyEquivalent: "")
        .targetting(target)
        .withImage(moreOptionsMenuIconsProvider.vpnIcon, visibleOnMacOS27: true)
    }

    private func makeDataBrokerProtectionItem(target: AnyObject) -> NSMenuItem {
        return NSMenuItem(title: UserText.dataBrokerProtectionOptionsMenuItem,
                   action: #selector(MoreOptionsMenu.openDataBrokerProtection),
                   keyEquivalent: "")
        .targetting(target)
        .withImage(moreOptionsMenuIconsProvider.personalInformationRemovalIcon, visibleOnMacOS27: true)
    }

    private func makePaidAIChatItem(target: AnyObject) -> NSMenuItem {
        return NSMenuItem(title: UserText.paidAIChat,
                          action: #selector(MoreOptionsMenu.openPaidAIChat),
                          keyEquivalent: "")
        .targetting(target)
        .withImage(moreOptionsMenuIconsProvider.paidAIChat, visibleOnMacOS27: true)
    }

    private func makeIdentityTheftRestorationItem(target: AnyObject) -> NSMenuItem {
        return NSMenuItem(title: UserText.identityTheftRestorationOptionsMenuItem,
                   action: #selector(MoreOptionsMenu.openIdentityTheftRestoration),
                   keyEquivalent: "")
        .targetting(target)
        .withImage(moreOptionsMenuIconsProvider.identityTheftRestorationIcon, visibleOnMacOS27: true)
    }

    private func makeSubscriptionSettingsItem(target: AnyObject) -> NSMenuItem {
        return NSMenuItem(title: UserText.subscriptionSettingsOptionsMenuItem,
                   action: #selector(MoreOptionsMenu.openSubscriptionSettings),
                   keyEquivalent: "")
        .targetting(target)
    }

    private func refreshAvailabilityBasedOnEntitlements() {
        guard subscriptionManager.isUserAuthenticated else { return }

        Task.detached(priority: .background) { [weak self] in
            guard let self else { return }

            let status = await subscriptionManager.getAllEntitlementStatus()
            let isIdentityTheftRestorationItemEnabled = status.identityTheftRestoration || status.identityTheftRestorationGlobal

            Task { @MainActor in
                self.networkProtectionItem.isEnabled = status.networkProtection
                self.dataBrokerProtectionItem.isEnabled = status.dataBrokerProtection
                self.identityTheftRestorationItem.isEnabled = isIdentityTheftRestorationItemEnabled
                self.paidAIChatItem.isEnabled = status.paidAIChat
            }
        }
    }

    public func menuWillOpen(_ menu: NSMenu) {
        refreshAvailabilityBasedOnEntitlements()
    }

}

// MARK: - SharingMenuDelegate
extension MoreOptionsMenu: SharingMenuDelegate {
    @MainActor
    func sharingMenuRequestsSharingData() -> SharingMenu.SharingData? {
        guard let selectedTabViewModel = tabCollectionViewModel.selectedTabViewModel,
              selectedTabViewModel.canReload,
              !selectedTabViewModel.isShowingErrorPage,
              let url = selectedTabViewModel.tab.content.userEditableUrl else { return nil }

        return (selectedTabViewModel.title, [url])
    }
}

extension MoreOptionsMenu: EmailManagerRequestDelegate {}
