//
//  TabViewControllerMenuBuilderExtension.swift
//  DuckDuckGo
//
//  Copyright © 2018 DuckDuckGo. All rights reserved.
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

import UIKit
import Core
import BrowserServicesKit
import Bookmarks
import simd
import WidgetKit
import Common
import FoundationExtensions
import PrivacyDashboard
import PixelExperimentKit
import DesignResourcesKit
import DesignResourcesKitIcons
import DuckPlayer
import UIComponents
import FeatureFlags_iOS
import PixelKit
import Subscription
import AIChat
import WebPageTranslation

extension TabViewController {

    private enum ShortcutEntriesState {
        case newTab
        case pageLoaded
    }

    private var shouldShowAIChatInMenu: Bool {
        let settings = AIChatSettings(privacyConfigurationManager: ContentBlocking.shared.privacyConfigurationManager)
        return settings.isAIChatBrowsingMenuUserSettingsEnabled
    }


    func buildBrowsingMenuHeaderContent() -> [BrowsingMenuEntry] {
        var entries = [BrowsingMenuEntry]()

        let newTabEntry = buildNewTabEntry()
        let shareEntry = buildShareEntry()
        let copyEntry = buildCopyEntry()

        if shouldShowAIChatInMenu {
            
            let chatEntry = devicePlatform.isIphone ? buildNewAIChatEntry() : buildChatEntry(withSmallIcon: false)

            entries.append(newTabEntry)
            entries.append(chatEntry)
            entries.append(copyEntry)
            entries.append(shareEntry)
        } else {
            let printEntry = buildPrintEntry(withSmallIcon: false)
            entries.append(newTabEntry)
            entries.append(printEntry)
            entries.append(copyEntry)
            entries.append(shareEntry)
        }
        
        return entries
    }

    func buildShortcutsMenu(clearTabsAndData: @escaping () -> Void) -> [BrowsingMenuEntry] {
        buildShortcutsEntries(state: .newTab) + [.separator, buildClearDataEntry(clearTabsAndData: clearTabsAndData)]
    }

    func buildSheetBrowsingMenu(context: BrowsingMenuContext,
                                with bookmarksInterface: MenuBookmarksInteracting,
                                browsingMenuSheetCapability: BrowsingMenuSheetCapable,
                                clearTabsAndData: @escaping () -> Void) -> BrowsingMenuModel? {
        
        let options = BrowsingMenuBuilder.Options(capability: browsingMenuSheetCapability)
        let builder = BrowsingMenuBuilder(entryBuilder: self, options: options)
        
        return builder.buildMenu(
            context: context,
            bookmarksInterface: bookmarksInterface,
            clearTabsAndData: clearTabsAndData
        )
    }

    func buildBrowsingMenu(with bookmarksInterface: MenuBookmarksInteracting,
                           clearTabsAndData: @escaping () -> Void) -> [BrowsingMenuEntry] {
        
        var entries = [BrowsingMenuEntry]()

        if let translateEntry = buildTranslateEntry(useSmallIcon: true) {
            entries.append(translateEntry)
            entries.append(.separator)
        }

        let linkEntries = buildLinkEntries(with: bookmarksInterface)
        entries.append(contentsOf: linkEntries)

        if shouldShowAIChatInMenu {
            let printEntry = buildPrintEntry(withSmallIcon: true)
            entries.append(printEntry)
        }

        if let domain = Self.privacyProtectionToggleDomain(for: privacyInfo) {
            entries.append(self.buildToggleProtectionEntry(forDomain: domain))
        }

        if shouldShowReportBrokenSite {
            entries.append(buildReportBrokenSiteEntry())
        }

        if let hideToolbarEntry = buildHideToolbarEntry(useSmallIcon: true) {
            entries.append(hideToolbarEntry)
        }

        if link != nil {
            entries.append(.separator)
            entries.append(buildClearDataEntry(clearTabsAndData: clearTabsAndData))
        }

        // Do not add separator if there are no entries so far
        if entries.count > 0 {
            entries.append(.separator)
        }

        let shortcutsEntries = buildShortcutsEntries(state: .pageLoaded)
        entries.append(contentsOf: shortcutsEntries)

        return entries
    }
    
    func buildAITabMenuHeaderContent() -> [BrowsingMenuEntry] {
        if unifiedToggleInputFeature.isAvailable {
            return [
                buildNewTabEntry(),
                buildSettingsEntry(useSmallIcon: false),
            ]
        }
        return [
            buildNewTabEntry(),
            buildNewAIChatEntry(),
        ]
    }

    func buildAITabMenu(useSmallIcon: Bool = true,
                        includeSettings: Bool = true,
                        separateUtilityItems: Bool = false,
                        useDetailTextForZoom: Bool = false) -> [BrowsingMenuEntry] {
        var entries = [BrowsingMenuEntry]()

        if unifiedToggleInputFeature.isAvailable {
            // Duck.ai-first layout: a Duck.ai cluster leads, then the standard shortcut cluster.
            // Settings lives in the header tiles; Zoom/Find/Print and site-utility items are omitted.
            entries.append(buildNewAIChatEntry(withSmallIcon: useSmallIcon))
            entries.append(buildAINewVoiceChatEntry(useSmallIcon: useSmallIcon))
            // Native sheet on iPhone when the flag is on; Duck.ai web sidebar otherwise.
            if isNativeChatHistoryAvailable {
                entries.append(buildDuckAiChatsEntry(withSmallIcon: useSmallIcon))
            } else {
                entries.append(buildAIChatsEntry(useSmallIcon: useSmallIcon))
            }
            entries.append(buildAIChatSettingsEntry(useSmallIcon: useSmallIcon, useAIGlyph: true))

            entries.append(.separator)

            entries.append(buildOpenBookmarksEntry(useSmallIcon: useSmallIcon))

            if featureFlagger.isFeatureOn(.autofillAccessCredentialManagement) {
                entries.append(buildAutoFillEntry(useSmallIcon: useSmallIcon))
            }

            entries.append(buildDownloadsEntry(useSmallIcon: useSmallIcon))

            if let vpnEntry = makeVPNEntry(useSmallIcon: useSmallIcon, origin: .aiChatMenu) {
                entries.append(.separator)
                entries.append(vpnEntry)
            }

            return entries
        }

        // Legacy layout (unifiedToggleInput OFF): preserves the Duck.ai Chats list row and
        // the bottom Duck.ai Settings row that the F9 rework promotes to header tiles.
        entries.append(contentsOf: buildAITabLinkEntries(useSmallIcon: useSmallIcon, addPrint: !separateUtilityItems, useDetailTextForZoom: useDetailTextForZoom))

        entries.append(.separator)

        entries.append(buildOpenBookmarksEntry(useSmallIcon: useSmallIcon))

        if featureFlagger.isFeatureOn(.autofillAccessCredentialManagement) {
            entries.append(buildAutoFillEntry(useSmallIcon: useSmallIcon))
        }

        entries.append(buildDownloadsEntry(useSmallIcon: useSmallIcon))

        entries.append(buildAIChatSidebarEntry(useSmallIcon: useSmallIcon))

        if separateUtilityItems {
            entries.append(.separator)
            entries.append(buildPrintEntry(withSmallIcon: useSmallIcon))
        }

        if let vpnEntry = makeVPNEntry(useSmallIcon: useSmallIcon, origin: .aiChatMenu) {
            entries.append(.separator)
            entries.append(vpnEntry)
        }

        entries.append(.separator)

        entries.append(buildAIChatSettingsEntry(useSmallIcon: useSmallIcon))

        if includeSettings {
            entries.append(buildSettingsEntry(useSmallIcon: useSmallIcon))
        }

        return entries
    }

    private func buildPrintEntry(withSmallIcon smallIcon: Bool) -> BrowsingMenuEntry {
        .regular(name: UserText.actionPrintSite,
                 accessibilityLabel: UserText.actionPrintSite,
                 image: smallIcon ? DesignSystemImages.Glyphs.Size16.print : DesignSystemImages.Glyphs.Size24.print,
                 action: { [weak self] in
            PixelKit.fire(smallIcon ? Pixel.Event.browsingMenuListPrint : .browsingMenuPrint)
            self?.print()
        })
    }
    
    private func buildNewTabEntry() -> BrowsingMenuEntry {
        return tabModel.fireTab ? buildNewFireTabEntry() : buildNewNormalTabEntry()
    }
    
    private func buildNewNormalTabEntry() -> BrowsingMenuEntry {
        return .regular(name: UserText.actionNewTab,
                        accessibilityLabel: UserText.keyCommandNewTab,
                        image: DesignSystemImages.Glyphs.Size24.add,
                        tag: .newTab,
                        action: { [weak self] in
            self?.onNewTabAction()
        })
    }
    
    private func buildNewFireTabEntry() -> BrowsingMenuEntry {
        return .regular(name: UserText.actionNewFireTab,
                        accessibilityLabel: UserText.actionNewFireTab,
                        image: DesignSystemImages.Glyphs.Size24.add,
                        tag: .newTab,
                        action: { [weak self] in
            self?.onNewFireTabAction()
        })
    }

    private func buildDownloadsEntry(useSmallIcon: Bool = true) -> BrowsingMenuEntry {
        let downloadManager = AppDependencyProvider.shared.downloadManager
        let unseenDownloadsCount = featureFlagger.isFeatureOn(.downloadsCountBadge) ? downloadManager.unseenDownloadsCount : 0

        return .regular(name: UserText.actionDownloads,
                        image: useSmallIcon ? DesignSystemImages.Glyphs.Size16.downloads : DesignSystemImages.Glyphs.Size24.downloads,
                        showNotificationDot: downloadManager.hasDownloadsNeedingAttention,
                        detailCount: unseenDownloadsCount > 0 ? unseenDownloadsCount : nil,
                        accessibilityIdentifier: "Browser.Menu.Downloads",
                        action: { [weak self] in
            self?.onOpenDownloadsAction()
        })
    }
    
    private func buildAutoFillEntry(useSmallIcon: Bool = true) -> BrowsingMenuEntry {
        .regular(name: UserText.actionAutofillLogins,
                 image: useSmallIcon ? DesignSystemImages.Glyphs.Size16.keyLogin : DesignSystemImages.Glyphs.Size24.key,
                 action: { [weak self] in
            self?.onOpenAutofillLoginsAction()
        })
    }

    private func buildChatEntry(withSmallIcon smallIcon: Bool) -> BrowsingMenuEntry {
        .regular(name: UserText.actionOpenAIChat,
                 image: smallIcon ? DesignSystemImages.Glyphs.Size16.aiChat : DesignSystemImages.Glyphs.Size24.aiChat,
                 action: { [weak self] in
            self?.openAIChat()
            PixelKit.fire(Pixel.Event.browsingMenuAIChat)
        })
    }
    
    private func buildSettingsEntry(useSmallIcon: Bool = true) -> BrowsingMenuEntry {
        .regular(name: UserText.actionSettings,
                 image: useSmallIcon ? DesignSystemImages.Glyphs.Size16.settings : DesignSystemImages.Glyphs.Size24.settings,
                 action: { [weak self] in
            self?.onBrowsingSettingsAction()
        })
    }

    private func buildShortcutsEntries(state: ShortcutEntriesState) -> [BrowsingMenuEntry] {
        var entries = [BrowsingMenuEntry]()

        if state == .newTab {
            entries.append(BrowsingMenuEntry.regular(name: UserText.actionTabNew,
                                                     image: DesignSystemImages.Glyphs.Size16.add,
                                                     tag: .newTab,
                                                     action: { [weak self] in
                self?.onNewTabAction()
            }))

            if shouldShowAIChatInMenu {
                let chatEntry = devicePlatform.isIphone ? buildNewAIChatEntry(withSmallIcon: true) : buildChatEntry(withSmallIcon: true)
                entries.append(chatEntry)
            }

            entries.append(.separator)
        }

        if isNativeChatHistoryAvailable {
            entries.append(buildDuckAiChatsEntry())
        }

        entries.append(buildOpenBookmarksEntry())

        if featureFlagger.isFeatureOn(.autofillAccessCredentialManagement) {
            entries.append(buildAutoFillEntry())
        }

        entries.append(buildDownloadsEntry())

        if state == .newTab, let vpnEntry = makeVPNEntry(useSmallIcon: true) {
            entries.append(vpnEntry)
        }

        entries.append(buildSettingsEntry())

        return entries
    }

    private func buildLinkEntries(with bookmarksInterface: MenuBookmarksInteracting) -> [BrowsingMenuEntry] {
        guard let link = link, !isError else { return [] }

        var entries = [BrowsingMenuEntry]()

        if let sitePermissionsEntry = buildSitePermissionsEntry() {
            entries.append(sitePermissionsEntry)
            entries.append(.separator)
        }

        let bookmarkEntries = buildBookmarkEntries(for: link, with: bookmarksInterface)
        entries.append(bookmarkEntries.bookmark)
        entries.append(bookmarkEntries.favorite)

        entries.append(.separator)

        if let entry = self.buildKeepSignInEntry(forLink: link) {
            entries.append(entry)
        }

        if let entry = self.buildUseNewDuckAddressEntry() {
            entries.append(entry)
        }

        if appSettings.currentRefreshButtonPosition.isEnabledForBrowsingMenu {
            entries.append(buildReloadEntry())
        }

        if let entry = textZoomCoordinator.makeBrowsingMenuEntry(forLink: link, inController: self, forWebView: self.webView, useSmallIcon: true, percentageInDetail: false) {
            entries.append(entry)
        }

        entries.append(buildDesktopSiteEntry(forLink: link))

        if let entry = buildReaderModeEntry() {
            entries.append(entry)
        }

        entries.append(buildFindInPageEntry(forLink: link))
                
        return entries
    }

    private func buildSitePermissionsEntry(useSmallIcon: Bool = true) -> BrowsingMenuEntry? {
        guard isSitePermissionsManagementAvailable else { return nil }

        return .regular(
            name: UserText.sitePermissions,
            image: useSmallIcon ? DesignSystemImages.Glyphs.Size16.options : DesignSystemImages.Glyphs.Size24.options,
            tag: .sitePermissions,
            action: { [weak self] in
                self?.presentSitePermissionsManagement()
            }
        )
    }
    
    private func buildAITabLinkEntries(useSmallIcon: Bool = true, addPrint: Bool = true, useDetailTextForZoom: Bool) -> [BrowsingMenuEntry] {
        guard let link = link, !isError else { return [] }

        var entries = [BrowsingMenuEntry]()

        if let entry = textZoomCoordinator.makeBrowsingMenuEntry(forLink: link, inController: self, forWebView: self.webView, useSmallIcon: useSmallIcon, percentageInDetail: useDetailTextForZoom) {
            entries.append(entry)
        }

        entries.append(self.buildFindInPageEntry(forLink: link, useSmallIcon: useSmallIcon))

        if addPrint {
            entries.append(buildPrintEntry(withSmallIcon: useSmallIcon))
        }

        return entries
    }

    private func buildKeepSignInEntry(forLink link: Link, useSmallIcon: Bool = true) -> BrowsingMenuEntry? {
        guard let domain = link.url.host, !link.url.isDuckDuckGo else { return nil }
        guard !tabModel.fireTab else { return nil }
        let isFireproofed = fireproofing.isAllowed(cookieDomain: domain)
        
        if isFireproofed {
            return BrowsingMenuEntry.regular(name: UserText.disablePreservingLogins,
                                             image: useSmallIcon ? DesignSystemImages.Glyphs.Size16.fireSolid : DesignSystemImages.Glyphs.Size24.fireproofSolid,
                                             action: { [weak self] in
                                                self?.disableFireproofingForDomain(domain)
                                             })
        }

        return BrowsingMenuEntry.regular(name: UserText.enablePreservingLogins,
                                         image: useSmallIcon ? DesignSystemImages.Glyphs.Size16.fireproofSolid : DesignSystemImages.Glyphs.Size24.fireproof,
                                         action: { [weak self] in
                                            self?.enableFireproofingForDomain(domain)
                                         })
    }

    private func buildShareEntry(useSmallIcon: Bool = false) -> BrowsingMenuEntry {
        return BrowsingMenuEntry.regular(name: UserText.actionShare,
                                         image: useSmallIcon ? DesignSystemImages.Glyphs.Size16.shareApple :  DesignSystemImages.Glyphs.Size24.shareApple,
                                         action: { [weak self] in
            guard let self = self else { return }
            guard let menu = self.chromeDelegate?.omniBar.barView.menuButton else { return }
            PixelKit.fire(Pixel.Event.browsingMenuShare)
            self.onShareAction(forLink: self.link!, fromView: menu)
        })
    }

    private func buildCopyEntry() -> BrowsingMenuEntry {
        let image = DesignSystemImages.Glyphs.Size24.copy
        return BrowsingMenuEntry.regular(name: UserText.actionCopy, image: image, action: { [weak self] in
            guard let strongSelf = self else { return }
            if !strongSelf.isError, let url = strongSelf.webView.url {
                strongSelf.onCopyAction(forUrl: url)
            } else if let text = self?.chromeDelegate?.omniBar.text {
                strongSelf.onCopyAction(for: text)
            }

            PixelKit.fire(Pixel.Event.browsingMenuCopy)
            let addressBarBottom = strongSelf.appSettings.currentAddressBarPosition.isBottom
            ActionMessageView.present(message: UserText.actionCopyMessage,
                                      presentationLocation: .withBottomBar(andAddressBarBottom: addressBarBottom))
        })
    }

    private func buildCopyLinkEntry(for url: URL) -> BrowsingMenuEntry {
        let title = UserText.copyLinkTitle(for: url, isPrivacyProtectionEnabled: privacyConfigurationManager.privacyConfig.isProtected(domain: url.host))
        return BrowsingMenuEntry.regular(name: title,
                                         image: DesignSystemImages.Glyphs.Size24.link,
                                         action: { [weak self] in
            guard let self else { return }
            self.onCopyAction(forUrl: url)
            PixelKit.fire(Pixel.Event.browsingMenuCopy)
        })
    }

    private func onNewTabAction() {
        PixelKit.fire(Pixel.Event.browsingMenuNewTab, options: .parameters([
            PixelParameters.browsingMode: BrowsingMode.normal.pixelParamValue
        ]))
        delegate?.tabDidRequestNewTab(self)
    }

    private func onNewFireTabAction() {
        PixelKit.fire(Pixel.Event.browsingMenuNewTab, options: .parameters([
            PixelParameters.browsingMode: BrowsingMode.fire.pixelParamValue
        ]))
        delegate?.tabDidRequestNewTab(self)
    }

    private func buildReaderModeEntry(useSmallIcon: Bool = true) -> BrowsingMenuEntry? {
        guard featureFlagger.isFeatureOn(.readerMode) else { return nil }
        let active = readerModeController.state.isActive
        let availability = readerModeController.availability
        let image = (useSmallIcon ? DesignSystemImages.Glyphs.Size16.news : DesignSystemImages.Glyphs.Size24.news).withRenderingMode(.alwaysTemplate)
        let openTitle = availability == .pending ? UserText.readerModePending : UserText.readerModeOpen
        return BrowsingMenuEntry.regular(name: active ? UserText.readerModeClose : openTitle,
                                         image: image,
                                         isEnabled: availability == .available,
                                         action: { [weak self] in
            self?.readerModeController.setActive(!active)
        })
    }

    private func buildFindInPageEntry(forLink link: Link, useSmallIcon: Bool = true) -> BrowsingMenuEntry {
        let image = useSmallIcon ? DesignSystemImages.Glyphs.Size16.findInPage : DesignSystemImages.Glyphs.Size24.findInPage
        return BrowsingMenuEntry.regular(name: UserText.findInPage, image: image, action: { [weak self] in
            PixelKit.fire(Pixel.Event.browsingMenuFindInPage)
            self?.requestFindInPage()
        })
    }
    
    private func buildDesktopSiteEntry(forLink link: Link, useSmallIcon: Bool = true) -> BrowsingMenuEntry {
        let title = self.tabModel.isDesktop ? UserText.actionRequestMobileSite : UserText.actionRequestDesktopSite
        let image: UIImage
        if useSmallIcon {
            image = self.tabModel.isDesktop ? DesignSystemImages.Glyphs.Size16.deviceMobile : DesignSystemImages.Glyphs.Size16.deviceDesktop
        } else {
            image = self.tabModel.isDesktop ? DesignSystemImages.Glyphs.Size24.deviceMobile : DesignSystemImages.Glyphs.Size24.deviceDesktop
        }
        return BrowsingMenuEntry.regular(name: title, image: image, action: { [weak self] in
            self?.onToggleDesktopSiteAction(forUrl: link.url)
        })
    }
    
    private func buildZoomEntry(forLink link: Link, useSmallIcon: Bool = true, useDetailText: Bool = false) -> BrowsingMenuEntry? {
        return textZoomCoordinator.makeBrowsingMenuEntry(forLink: link, inController: self, forWebView: self.webView, useSmallIcon: useSmallIcon, percentageInDetail: useDetailText)
    }
    
    private func buildReloadEntry(useSmallIcon: Bool = true) -> BrowsingMenuEntry {
        return BrowsingMenuEntry.regular(name: UserText.actionRefreshPage,
                                         image: useSmallIcon ? DesignSystemImages.Glyphs.Size16.reload : DesignSystemImages.Glyphs.Size24.reload,
                                         action: { [weak self] in
            guard let self = self else { return }
            PixelKit.fire(Pixel.Event.browsingMenuRefreshPage)
            self.userDidRequestNavigation()
            self.reload()
        })
    }
    
    private var shouldShowReportBrokenSite: Bool {
        guard let link else { return false }
        return isError || (!link.url.isDuckDuckGo && !link.url.isDuckAIURL)
    }

    private func buildReportBrokenSiteEntry(useSmallIcon: Bool = true) -> BrowsingMenuEntry {
        return BrowsingMenuEntry.regular(name: UserText.actionReportBrokenSite,
                                         image: useSmallIcon ? DesignSystemImages.Glyphs.Size16.feedbackBlank : DesignSystemImages.Glyphs.Size24.support,
                                         action: { [weak self] in
            self?.onReportBrokenSiteAction()
        })
    }

    private func buildHideToolbarEntry(useSmallIcon: Bool) -> BrowsingMenuEntry? {
        guard canRequestHideToolbar else { return nil }
        return .regular(name: UserText.actionHideToolbar,
                        image: useSmallIcon ? DesignSystemImages.Glyphs.Size16.expand : DesignSystemImages.Glyphs.Size24.expand,
                        accessibilityIdentifier: "BrowsingMenu.HideToolbar") { [weak self] in
            self?.requestHideToolbar()
        }
    }
    
    private func buildClearDataEntry(clearTabsAndData: @escaping () -> Void, useSmallIcon: Bool = true) -> BrowsingMenuEntry {
        let title = UserText.settingsDeleteTabsAndData
        return BrowsingMenuEntry.regular(name: title,
                                         accessibilityLabel: title,
                                         image: useSmallIcon ? DesignSystemImages.Glyphs.Size16.fireSolid : DesignSystemImages.Glyphs.Size24.fireSolid,
                                         tag: .fire,
                                         action: clearTabsAndData)
    }
    
    private func buildBookmarkEntries(for link: Link,
                                      with bookmarksInterface: MenuBookmarksInteracting,
                                      useSmallIcon: Bool = true) -> (bookmark: BrowsingMenuEntry,
                                                                     favorite: BrowsingMenuEntry) {
        let existingFavorite = bookmarksInterface.favorite(for: link.url)
        let existingBookmark = existingFavorite ?? bookmarksInterface.bookmark(for: link.url)
        
        return (bookmark: buildBookmarkEntry(for: link,
                                             bookmark: existingBookmark,
                                             with: bookmarksInterface,
                                             useSmallIcon: useSmallIcon),
                favorite: buildFavoriteEntry(for: link,
                                             bookmark: existingFavorite,
                                             with: bookmarksInterface,
                                             useSmallIcon: useSmallIcon))
    }

    private func buildBookmarkEntry(for link: Link,
                                    bookmark: BookmarkEntity?,
                                    with bookmarksInterface: MenuBookmarksInteracting,
                                    useSmallIcon: Bool = true) -> BrowsingMenuEntry {
        
        if bookmark != nil {
            return BrowsingMenuEntry.regular(name: UserText.actionEditBookmark,
                                             image: useSmallIcon ? DesignSystemImages.Glyphs.Size16.bookmarkSolid : DesignSystemImages.Glyphs.Size24.bookmarkSolid,
                                             action: { [weak self] in
                                                self?.performEditBookmarkAction(for: link)
                                             })
        }

        return BrowsingMenuEntry.regular(name: UserText.actionSaveBookmark,
                                         image: useSmallIcon ? DesignSystemImages.Glyphs.Size16.bookmark : DesignSystemImages.Glyphs.Size24.bookmark,
                                         accessibilityIdentifier: "Browser.Menu.AddBookmark",
                                         action: { [weak self] in
                                           self?.performSaveBookmarkAction(for: link,
                                                                           with: bookmarksInterface)
                                         })
    }

    private func buildOpenBookmarksEntry(useSmallIcon: Bool = true) -> BrowsingMenuEntry {
        BrowsingMenuEntry.regular(name: UserText.actionOpenBookmarks,
                                  image: useSmallIcon ? DesignSystemImages.Glyphs.Size16.bookmarks : DesignSystemImages.Glyphs.Size24.bookmarks,
                                  accessibilityIdentifier: "Browser.Menu.Bookmarks",
                                  action: { [weak self] in
            self?.onOpenBookmarksAction()
        })
    }
    
    private func buildNewAIChatEntry(withSmallIcon smallIcon: Bool = false) -> BrowsingMenuEntry {
        .regular(name: UserText.actionNewAIChat,
                 accessibilityLabel: UserText.actionNewAIChat,
                 image: smallIcon ? DesignSystemImages.Glyphs.Size16.aiChatAdd : DesignSystemImages.Glyphs.Size24.aiChatAdd,
                 action: { [weak self] in
            PixelKit.fire(Pixel.Event.aiChatSettingsMenuNewChatTabTapped, frequency: .dailyAndCount)
            PixelKit.fire(Pixel.Event.browsingMenuAIChat)
            self?.requestNewAIChatTabFromMenu()
        })
    }

    /// Duck.ai header tile shown on website/NTP menus when Unified Toggle Input is on:
    /// the monochrome Duck.ai mark branded "Duck.ai", opening a new chat (same action as New Chat).
    private func buildDuckAIHeaderTile() -> BrowsingMenuEntry {
        .regular(name: UserText.duckAiFeatureName,
                 accessibilityLabel: UserText.duckAiFeatureName,
                 image: DesignSystemImages.Glyphs.Size24.duckAi,
                 action: { [weak self] in
            PixelKit.fire(Pixel.Event.aiChatSettingsMenuNewChatTabTapped, frequency: .dailyAndCount)
            PixelKit.fire(Pixel.Event.browsingMenuAIChat)
            self?.requestNewAIChatTabFromMenu()
        })
    }

    /// The delegate reports the entry, because `TabURLInterceptor` may cancel this navigation
    /// and re-enter `openAIChat`, which would otherwise report the same entry a second time.
    private func requestNewAIChatTabFromMenu() {
        delegate?.tabDidRequestNewAIChatTab(tab: self)
    }

    private func buildDuckAiChatsEntry(withSmallIcon smallIcon: Bool = true) -> BrowsingMenuEntry {
        let image = smallIcon
            ? DesignSystemImages.Glyphs.Size16.aiChatHistory
            : DesignSystemImages.Glyphs.Size24.chats.withRenderingMode(.alwaysTemplate)
        return .regular(name: UserText.actionChats,
                        accessibilityLabel: UserText.actionChats,
                        image: image,
                        action: { [weak self] in
            self?.openAIChatHistory()
        })
    }

    /// Mirrors the Plus-menu "New Voice Chat": starts a Duck.ai voice session.
    private func buildAINewVoiceChatEntry(useSmallIcon: Bool = true) -> BrowsingMenuEntry {
        .regular(name: UserText.aiChatHeaderNewVoiceChatTitle,
                 accessibilityLabel: UserText.aiChatHeaderNewVoiceChatTitle,
                 image: useSmallIcon ? DesignSystemImages.Glyphs.Size16.voice : DesignSystemImages.Glyphs.Size24.voice,
                 action: { [weak self] in
            guard let self else { return }
            let source: AIChatEntryPointSource = self.tabModel.isAITab ? .browsingMenuDuckAI
                : self.tabModel.link == nil ? .browsingMenuNTP : .browsingMenuWebpage
            self.delegate?.tabDidRequestNewVoiceChat(self, source: source)
        })
    }

    /// Opens the recent-chats sidebar. Size24 `chats` forced to `.alwaysTemplate` for dark mode;
    /// Size16 falls back to `aiChatHistory` (no `chats` at 16px).
    private func buildAIChatsEntry(useSmallIcon: Bool = true) -> BrowsingMenuEntry {
        let image = useSmallIcon
            ? DesignSystemImages.Glyphs.Size16.aiChatHistory
            : DesignSystemImages.Glyphs.Size24.chats.withRenderingMode(.alwaysTemplate)
        return .regular(name: UserText.aiChatAppMenuChats,
                        accessibilityLabel: UserText.aiChatAppMenuChats,
                        image: image,
                        action: { [weak self] in
            PixelKit.fire(Pixel.Event.aiChatSettingsMenuSidebarTapped, frequency: .dailyAndCount)
            self?.submitToggleSidebarAction()
        })
    }

    /// Website app-menu "Chats": opens Duck.ai in a new tab with the chats sidebar showing.
    /// Used off a Duck.ai tab, where the in-page sidebar toggle isn't available.
    private func buildOpenChatListEntry(useSmallIcon: Bool = true) -> BrowsingMenuEntry {
        let image = useSmallIcon
            ? DesignSystemImages.Glyphs.Size16.aiChatHistory
            : DesignSystemImages.Glyphs.Size24.chats.withRenderingMode(.alwaysTemplate)
        return .regular(name: UserText.aiChatAppMenuChats,
                        accessibilityLabel: UserText.aiChatAppMenuChats,
                        image: image,
                        action: { [weak self] in
            PixelKit.fire(Pixel.Event.aiChatSettingsMenuSidebarTapped, frequency: .dailyAndCount)
            self?.openChatListInNewTab()
        })
    }

    private func buildAIChatSidebarEntry(useSmallIcon: Bool = true) -> BrowsingMenuEntry {
        .regular(name: UserText.actionAIChatHistory,
                 accessibilityLabel: UserText.actionAIChatHistory,
                 image: useSmallIcon ? DesignSystemImages.Glyphs.Size16.aiChatHistory : DesignSystemImages.Glyphs.Size24.aiChatHistory,
                 action: { [weak self] in
            PixelKit.fire(Pixel.Event.aiChatSettingsMenuSidebarTapped, frequency: .dailyAndCount)
            self?.submitToggleSidebarAction()
        })
    }

    private func buildAIChatSettingsEntry(useSmallIcon: Bool = true, useAIGlyph: Bool = false) -> BrowsingMenuEntry {
        let largeIcon = useAIGlyph ? DesignSystemImages.Glyphs.Size24.aiChatSettings : DesignSystemImages.Glyphs.Size24.settings
        return .regular(name: UserText.actionAIChatSettings,
                 accessibilityLabel: UserText.actionAIChatSettings,
                 image: useSmallIcon ? DesignSystemImages.Glyphs.Size16.aiChatSettings : largeIcon,
                 action: { [weak self] in
            PixelKit.fire(Pixel.Event.aiChatSettingsMenuAIChatSettingsTapped, frequency: .dailyAndCount)
            self?.submitOpenSettingsAction()
        })
    }

    /// Website app-menu "Duck.ai Settings": opens Duck.ai in a new tab on its settings view.
    /// Used off a Duck.ai tab, where the in-page `submitOpenSettingsAction` isn't available.
    private func buildOpenSettingsEntry(useSmallIcon: Bool = true) -> BrowsingMenuEntry {
        let image = useSmallIcon
            ? DesignSystemImages.Glyphs.Size16.aiChatSettings
            : DesignSystemImages.Glyphs.Size24.aiChatSettings
        return .regular(name: UserText.actionAIChatSettings,
                        accessibilityLabel: UserText.actionAIChatSettings,
                        image: image,
                        action: { [weak self] in
            PixelKit.fire(Pixel.Event.aiChatSettingsMenuAIChatSettingsTapped, frequency: .dailyAndCount)
            self?.openSettingsInNewTab()
        })
    }

    private func performSaveBookmarkAction(for link: Link,
                                           with bookmarksInterface: MenuBookmarksInteracting) {
        PixelKit.fire(Pixel.Event.browsingMenuAddToBookmarks)
        PixelKit.fire(Pixel.Event.addBookmarkDaily, frequency: .legacyDailyNoSuffix)
        saveAsBookmark(favorite: false, viewModel: bookmarksInterface)
    }

    private func performEditBookmarkAction(for link: Link) {
        PixelKit.fire(Pixel.Event.browsingMenuEditBookmark)

        delegate?.tabDidRequestEditBookmark(tab: self)
    }

    private func buildFavoriteEntry(for link: Link,
                                    bookmark: BookmarkEntity?,
                                    with bookmarksInterface: MenuBookmarksInteracting,
                                    useSmallIcon: Bool = true) -> BrowsingMenuEntry {
        if bookmark?.isFavorite(on: .mobile) ?? false {
            let action: () -> Void = { [weak self] in
                PixelKit.fire(Pixel.Event.browsingMenuRemoveFromFavorites)
                self?.performRemoveFavoriteAction(for: link, with: bookmarksInterface)
            }

            let entry = BrowsingMenuEntry.regular(name: UserText.actionRemoveFavorite,
                                                  image: useSmallIcon ? DesignSystemImages.Glyphs.Size16.favoriteSolid : DesignSystemImages.Glyphs.Size24.favoriteSolid,
                                                  accessibilityIdentifier: "Browser.Menu.RemoveFavorite",
                                                  action: action)
            return entry

        }

        // Capture flow state here as will be reset after menu is shown
        let addToFavoriteFlow = daxDialogsManager.isAddFavoriteFlow

        let entry = BrowsingMenuEntry.regular(name: UserText.actionSaveFavorite,
                                              image: useSmallIcon ? DesignSystemImages.Glyphs.Size16.favorite : DesignSystemImages.Glyphs.Size24.favorite,
                                              tag: .favorite,
                                              accessibilityIdentifier: "Browser.Menu.AddFavorite",
                                              action: { [weak self] in
            PixelKit.fire(addToFavoriteFlow ? Pixel.Event.browsingMenuAddToFavoritesAddFavoriteFlow : .browsingMenuAddToFavorites)
            PixelKit.fire(Pixel.Event.addFavoriteDaily, frequency: .legacyDailyNoSuffix)
            self?.performAddFavoriteAction(for: link, with: bookmarksInterface)
        })
        return entry
    }
    
    private func performAddFavoriteAction(for link: Link,
                                          with bookmarksInterface: MenuBookmarksInteracting) {
        bookmarksInterface.createOrToggleFavorite(title: link.title ?? "", url: link.url)
        favicons.loadFavicon(forDomain: link.url.host, intoCache: .fireproof, fromCache: .tabs)
        WidgetCenter.shared.reloadAllTimelines()
        syncService.scheduler.notifyDataChanged()

        ActionMessageView.present(message: UserText.webSaveFavoriteDone,
                                  actionTitle: UserText.actionGenericUndo,
                                  presentationLocation: .withBottomBar(andAddressBarBottom: appSettings.currentAddressBarPosition.isBottom),
                                  onAction: {
            self.performRemoveFavoriteAction(for: link, with: bookmarksInterface)
        })
    }
    
    private func performRemoveFavoriteAction(for link: Link,
                                             with bookmarksInterface: MenuBookmarksInteracting) {
        bookmarksInterface.createOrToggleFavorite(title: link.title ?? "", url: link.url)
        WidgetCenter.shared.reloadAllTimelines()
        syncService.scheduler.notifyDataChanged()

        ActionMessageView.present(message: UserText.webFavoriteRemoved,
                                  actionTitle: UserText.actionGenericUndo,
                                  presentationLocation: .withBottomBar(andAddressBarBottom: appSettings.currentAddressBarPosition.isBottom),
                                  onAction: {
            self.performAddFavoriteAction(for: link, with: bookmarksInterface)
        })
    }

    private func buildUseNewDuckAddressEntry(useSmallIcon: Bool = true) -> BrowsingMenuEntry? {
        guard delegate?.isEmailProtectionSignedIn == true else { return nil }

        let title = UserText.emailBrowsingMenuUseNewDuckAddress
        let image = useSmallIcon ? DesignSystemImages.Glyphs.Size16.email : DesignSystemImages.Glyphs.Size24.emailProtection

        return BrowsingMenuEntry.regular(name: title, image: image) { [weak self] in
            guard let self, let delegate = self.delegate else { return }

            delegate.tabDidRequestNewPrivateEmailAddress(tab: self)
            PixelKit.fire(Pixel.Event.browsingMenuNewDuckAddress)
        }
    }

    func onShareAction(forLink link: Link, fromView view: UIView) {
        shareLinkWithTemporaryDownload(temporaryDownloadForPreviewedFile, originalLink: link) { [weak self] link in
            guard let self = self else { return }
            var items: [Any] = [link, self.webView.viewPrintFormatter()]

            if let webView = self.webView {
                items.append(webView)
            }

            self.presentShareSheet(withItems: items, fromView: view) { [weak self] activityType, result, _, error in
                if result {
                    PixelKit.fire(Pixel.Event.shareSheetResultSuccess)
                } else {
                    PixelKit.fire(Pixel.Event.shareSheetResultFail.withError(error))
                }

                if let activityType {
                    self?.firePixelForActivityType(activityType)
                }
            }
        }
    }
    
    private func firePixelForActivityType(_ activityType: UIActivity.ActivityType) {
        let addToHomeScreen: UIActivity.ActivityType? = if #available(iOS 16.4, *) { .addToHomeScreen } else { nil }

        switch activityType {
        case .copyToPasteboard:
            PixelKit.fire(Pixel.Event.shareSheetActivityCopy)
        case .saveBookmarkInDuckDuckGo:
            PixelKit.fire(Pixel.Event.shareSheetActivityAddBookmark)
        case .saveFavoriteInDuckDuckGo:
            PixelKit.fire(Pixel.Event.shareSheetActivityAddFavorite)
        case .findInPage:
            PixelKit.fire(Pixel.Event.shareSheetActivityFindInPage)
        case .print:
            PixelKit.fire(Pixel.Event.shareSheetActivityPrint)
        case .addToReadingList:
            PixelKit.fire(Pixel.Event.shareSheetActivityAddToReadingList)
        case addToHomeScreen:
            PixelKit.fire(Pixel.Event.shareSheetActivityAddToHomeScreen)
        default:
            PixelKit.fire(Pixel.Event.shareSheetActivityOther)
        }
    }

    private func shareLinkWithTemporaryDownload(_ temporaryDownload: Download?,
                                                originalLink: Link,
                                                completion: @escaping (Link) -> Void) {
        guard let download = temporaryDownload else {
            completion(originalLink)
            return
        }
        
        if let downloadLink = download.link {
            completion(downloadLink)
            return
        }
        
        AppDependencyProvider.shared.downloadManager.startDownload(download) { error in
            DispatchQueue.main.async {
                if error == nil, let downloadLink = download.link {
                    let fileSize = downloadLink.localFileURL?.fileSize ?? 0
                    let isFileSizeGreaterThan10MB = (fileSize > 10 * 1000 * 1000)
                    PixelKit.fire(Pixel.Event.downloadsSharingPredownloadedLocalFile,
                                  options: .parameters([PixelParameters.fileSizeGreaterThan10MB: isFileSizeGreaterThan10MB ? "1" : "0"]))
                    completion(downloadLink)
                } else {
                    completion(originalLink)
                }
            }
        }
    }
    
    private func onToggleDesktopSiteAction(forUrl url: URL) {
        PixelKit.fire(Pixel.Event.browsingMenuToggleBrowsingMode)
        tabModel.toggleDesktopMode()
        updateContentMode()
        
        if tabModel.isDesktop {
            load(url: url.toDesktopUrl())
        } else {
            reload()
        }
    }
    
    private func onReportBrokenSiteAction() {
        PixelKit.fire(Pixel.Event.browsingMenuReportBrokenSite)
        delegate?.tabDidRequestReportBrokenSite(tab: self, entryPoint: .report)
    }
    
    private func onOpenDownloadsAction() {
        PixelKit.fire(Pixel.Event.downloadsListOpened,
                      options: .parameters([PixelParameters.originatedFromMenu: "1"]))
        delegate?.tabDidRequestDownloads(tab: self)
    }
    
    private func onOpenAutofillLoginsAction() {
        PixelKit.fire(Pixel.Event.browsingMenuAutofill)
        delegate?.tab(self, didRequestAutofillLogins: nil, source: .overflow, extensionPromotionManager: extensionPromotionManager)
    }
    
    private func onBrowsingSettingsAction() {
        PixelKit.fire(Pixel.Event.settingsPresentedFromMenu)
        delegate?.tabDidRequestSettings(tab: self)
    }

    private func onOpenBookmarksAction() {
        delegate?.tabDidRequestBookmarks(tab: self)
    }

    private func openAIChat() {
        delegate?.tabDidRequestAIChat(tab: self)
    }

    private func openAIChatHistory() {
        delegate?.tabDidRequestAIChatHistory(tab: self, source: .browserMenu)
    }

    /// The domain the "Disable/Enable Privacy Protection" browsing-menu toggle applies to,
    /// or `nil` when the toggle should not be offered.
    ///
    /// The toggle is suppressed on the DuckDuckGo SERP to match the Privacy Dashboard, which is
    /// also unavailable there (see `MainViewController.onPrivacyIconPressed` and
    /// `PrivacyIconLogic.privacyIcon(for:)`, which shows the Dax logo instead of a shield on the
    /// SERP). Offering a way to disable protection with no dashboard to re-enable it from is
    /// confusing, and DuckDuckGo Search does not track the user regardless.
    static func privacyProtectionToggleDomain(for privacyInfo: PrivacyInfo?) -> String? {
        guard let privacyInfo, !privacyInfo.url.isDuckDuckGoSearch else { return nil }
        return privacyInfo.domain
    }

    private func buildToggleProtectionEntry(forDomain domain: String, useSmallIcon: Bool = true) -> BrowsingMenuEntry {
        let config = ContentBlocking.shared.privacyConfigurationManager.privacyConfig
        let isProtected = !config.isUserUnprotected(domain: domain)
        let title = isProtected ? UserText.actionDisableProtection : UserText.actionEnableProtection
        let image: UIImage
        if useSmallIcon {
            image = isProtected ? DesignSystemImages.Glyphs.Size16.shieldBlocked : DesignSystemImages.Glyphs.Size16.shield
        } else {
            image = isProtected ? DesignSystemImages.Glyphs.Size24.shieldBlocked : DesignSystemImages.Glyphs.Size24.shield
        }

        return BrowsingMenuEntry.regular(name: title, image: image, action: { [weak self] in
            self?.onToggleProtectionAction(forDomain: domain, isProtected: isProtected)
        })
    }

    private func onToggleProtectionAction(forDomain domain: String, isProtected: Bool) {
        let toggleReportingConfig = ToggleReportingConfiguration(privacyConfigurationManager: ContentBlocking.shared.privacyConfigurationManager)
        let toggleReportingFeature = ToggleReportingFeature(toggleReportingConfiguration: toggleReportingConfig)
        let toggleReportingManager = ToggleReportingManager(feature: toggleReportingFeature)
        if isProtected && toggleReportingManager.shouldShowToggleReport {
            delegate?.tab(self, didRequestToggleReportWithCompletionHandler: { [weak self] didSendReport in
                self?.togglePrivacyProtection(domain: domain, didSendReport: didSendReport)
            })
        } else {
            togglePrivacyProtection(domain: domain)
        }
        PixelKit.fire(isProtected ? Pixel.Event.browsingMenuDisableProtection : .browsingMenuEnableProtection)
        let tdsEtag = AppDependencyProvider.shared.configurationStore.loadEtag(for: .trackerDataSet) ?? ""
        SiteBreakageExperimentMetrics.fireTDSExperimentMetric(metricType: .privacyToggleUsed, etag: tdsEtag) { parameters in
            PixelKit.fire(Pixel.Event.debugBreakageExperiment, frequency: .uniqueByName, options: .parameters(parameters))
        }
    }

    private func togglePrivacyProtection(domain: String, didSendReport: Bool = false) {
        let config = ContentBlocking.shared.privacyConfigurationManager.privacyConfig
        let isProtected = !config.isUserUnprotected(domain: domain)
        if isProtected {
            config.userDisabledProtection(forDomain: domain)
        } else {
            config.userEnabledProtection(forDomain: domain)
        }
        
        let message: String
        if isProtected {
            if didSendReport {
                message = UserText.messageProtectionDisabledAndToggleReportSent.format(arguments: domain)
            } else {
                message = UserText.messageProtectionDisabled.format(arguments: domain)
            }
        } else {
            message = UserText.messageProtectionEnabled.format(arguments: domain)
        }
        
        ContentBlocking.shared.contentBlockingManager.scheduleCompilation()
        
        ActionMessageView.present(message: message, actionTitle: UserText.actionGenericUndo,
                                  presentationLocation: .withBottomBar(andAddressBarBottom: appSettings.currentAddressBarPosition.isBottom),
                                  onAction: { [weak self] in
            self?.togglePrivacyProtection(domain: domain)
        })
    }

    /// Only the sheet menu can render badges; the legacy popover cell falls back to the notification dot.
    private func buildVPNEntry(useSmallIcon: Bool = true,
                               showStatusStringInDetail: Bool = false,
                               showPromoBadge: Bool,
                               origin: SubscriptionFunnelOrigin) -> BrowsingMenuEntry {
        let vpnPromoHelper = VPNSubscriptionPromotionHelper(origin: origin)
        let promoStatus = vpnPromoHelper.subscriptionPromoStatus
        var image: UIImage = useSmallIcon ? DesignSystemImages.Glyphs.Size16.vpnOff : DesignSystemImages.Glyphs.Size24.vpnUnlocked
        var showNotificationDot: Bool = true
        var customDotColor: UIColor?
        var accessibilityLabel: String?
        var detailText: String?
        var detailBadge: String?

        switch promoStatus {
        case .promo:
            vpnPromoHelper.subscriptionPromoWasShown()
            if showPromoBadge {
                showNotificationDot = false
                detailBadge = UserText.actionVPNFreeTrialBadge
                accessibilityLabel = "\(UserText.actionVPN), \(UserText.actionVPNFreeTrialBadge)"
            }
            pixelFiring?.fire(Pixel.Event.subscriptionEntryAppMenuImpression,
                              options: .parameters([AttributionParameter.origin: origin.rawValue]))
        case .noPromo:
            showNotificationDot = false
            pixelFiring?.fire(Pixel.Event.subscriptionEntryAppMenuImpression,
                              options: .parameters([AttributionParameter.origin: origin.rawValue]))
        case .subscribed:
            if case .connected = AppDependencyProvider.shared.connectionObserver.recentValue {
                image = useSmallIcon ? DesignSystemImages.Glyphs.Size16.vpnOn : DesignSystemImages.Glyphs.Size24.vpn
                accessibilityLabel = "\(UserText.actionVPN), \(UserText.settingsOn)"
                customDotColor = UIColor(designSystemColor: .alertGreen)
                detailText = UserText.settingsOn
            } else {
                accessibilityLabel = "\(UserText.actionVPN), \(UserText.settingsOff)"
                customDotColor = UIColor(designSystemColor: .textSecondary).withAlphaComponent(0.33)
                detailText = UserText.settingsOff
            }
        }

        return BrowsingMenuEntry.regular(name: UserText.actionVPN,
                                         accessibilityLabel: accessibilityLabel,
                                         image: image,
                                         showNotificationDot: showNotificationDot,
                                         customDotColor: customDotColor,
                                         detailText: showStatusStringInDetail ? detailText : nil,
                                         detailBadge: detailBadge) { [weak self, pixelFiring] in
            self?.onOpenVPNAction(with: vpnPromoHelper)
            PixelKit.fire(Pixel.Event.browsingMenuVPN)
            switch promoStatus {
            case .promo, .noPromo:
                pixelFiring?.fire(Pixel.Event.subscriptionEntryAppMenuSubscriptionClick,
                                  options: .parameters([AttributionParameter.origin: origin.rawValue]))
            case .subscribed:
                break
            }
        }
    }

    private func onOpenVPNAction(with vpnPromoHelper: VPNSubscriptionPromotionHelper) {
        switch vpnPromoHelper.subscriptionPromoStatus {
        case .promo, .noPromo:
            let urlComponents = vpnPromoHelper.subscriptionURLComponents()
            NotificationCenter.default.post(
                name: .settingsDeepLinkNotification,
                object: SettingsViewModel.SettingsDeepLinkSection.subscriptionFlow(redirectURLComponents: urlComponents),
                userInfo: nil
            )
            return
        case .subscribed:
            delegate?.tabDidRequestSettingsToVPN(self)
        }
    }

}

// MARK: - BrowsingMenuEntryBuilding

extension TabViewController: BrowsingMenuEntryBuilding {
    
    /// Returns the current link if valid and not in error state
    private var validLink: Link? {
        guard let link = link, !isError else { return nil }
        return link
    }
    
    func makeAITabMenu() -> [BrowsingMenuEntry] {
        buildAITabMenu(useSmallIcon: false,
                       includeSettings: unifiedToggleInputFeature.isAvailable,
                       separateUtilityItems: true,
                       useDetailTextForZoom: true)
    }

    func makeAITabMenuHeaderContent() -> [BrowsingMenuEntry] {
        if unifiedToggleInputFeature.isAvailable {
            return buildAITabMenuHeaderContent()
        }
        // Legacy: the list omits Settings (`includeSettings: false` above) and the sheet header
        // appends Settings as a third tile alongside [New Tab | New Chat].
        return buildAITabMenuHeaderContent() + [makeSettingsEntry()]
    }
    
    func makeBrowsingMenu(with bookmarksInterface: MenuBookmarksInteracting,
                          clearTabsAndData: @escaping () -> Void) -> [BrowsingMenuEntry] {
        buildBrowsingMenu(with: bookmarksInterface,
                         clearTabsAndData: clearTabsAndData)
    }
    
    func makeBrowsingMenuHeaderContent() -> [BrowsingMenuEntry] {
        buildBrowsingMenuHeaderContent()
    }
    
    
    func makeNewTabEntry() -> BrowsingMenuEntry {
        buildNewTabEntry()
    }

    func makeChatEntry() -> BrowsingMenuEntry? {
        let settings = AIChatSettings(privacyConfigurationManager: ContentBlocking.shared.privacyConfigurationManager)
        guard settings.isAIChatBrowsingMenuUserSettingsEnabled else { return nil }

        if unifiedToggleInputFeature.isAvailable {
            return buildDuckAIHeaderTile()
        }

        if devicePlatform.isIphone {
            return buildNewAIChatEntry(withSmallIcon: false)
        } else {
            return buildChatEntry(withSmallIcon: false)
        }
    }

    /// The native AI chat history sheet is an iPhone-only experience; iPad keeps the existing Duck.ai web entrypoints.
    private var isNativeChatHistoryAvailable: Bool {
        UIDevice.current.userInterfaceIdiom != .pad && featureFlagger.isFeatureOn(.aiChatNativeChatHistory)
    }

    func makeDuckAiChatsEntry() -> BrowsingMenuEntry? {
        guard shouldShowAIChatInMenu, isNativeChatHistoryAvailable else { return nil }
        return buildDuckAiChatsEntry(withSmallIcon: false)
    }

    /// The Duck.ai cluster shown in the website app menu when Unified Toggle Input is on.
    /// Returns no entries when the user has disabled AI Chat (same gate as the header chat tile),
    /// which lets the builder skip the whole section.
    func makeDuckAIMenuItems() -> [BrowsingMenuEntry] {
        guard unifiedToggleInputFeature.isAvailable, shouldShowAIChatInMenu else { return [] }

        // Native sheet on iPhone when the flag is on; Duck.ai web sidebar on iPad or when the flag is off.
        let chatsEntry: BrowsingMenuEntry = isNativeChatHistoryAvailable
            ? buildDuckAiChatsEntry(withSmallIcon: false)
            : buildOpenChatListEntry(useSmallIcon: false)
        return [
            buildNewAIChatEntry(withSmallIcon: false),
            buildAINewVoiceChatEntry(useSmallIcon: false),
            chatsEntry,
            buildOpenSettingsEntry(useSmallIcon: false)
        ]
    }

    func makeSettingsEntry() -> BrowsingMenuEntry {
        buildSettingsEntry(useSmallIcon: false)
    }
    
    func makeShareEntry() -> BrowsingMenuEntry {
        buildShareEntry(useSmallIcon: false)
    }

    func makeCopyLinkEntry() -> BrowsingMenuEntry? {
        guard let link = validLink else { return nil }
        return buildCopyLinkEntry(for: link.url)
    }
    
    func makePrintEntry() -> BrowsingMenuEntry {
        buildPrintEntry(withSmallIcon: false)
    }
    
    func makeDownloadsEntry() -> BrowsingMenuEntry {
        buildDownloadsEntry(useSmallIcon: false)
    }
    
    func makeOpenBookmarksEntry() -> BrowsingMenuEntry {
        buildOpenBookmarksEntry(useSmallIcon: false)
    }

    func makeClearDataEntry(clearTabsAndData: @escaping () -> Void) -> BrowsingMenuEntry {
        buildClearDataEntry(clearTabsAndData: clearTabsAndData, useSmallIcon: false)
    }
    
    
    func makeAutoFillEntry() -> BrowsingMenuEntry? {
        guard featureFlagger.isFeatureOn(.autofillAccessCredentialManagement) else { return nil }
        return buildAutoFillEntry(useSmallIcon: false)
    }
    
    func makeVPNEntry() -> BrowsingMenuEntry? {
        makeVPNEntry(useSmallIcon: false)
    }

    private func makeVPNEntry(useSmallIcon: Bool, origin: SubscriptionFunnelOrigin = .newTabMenu) -> BrowsingMenuEntry? {
        guard featureFlagger.isFeatureOn(.vpnMenuItem),
              AppDependencyProvider.shared.subscriptionManager.hasAppStoreProductsAvailable else {
            return nil
        }
        return buildVPNEntry(useSmallIcon: useSmallIcon,
                             showStatusStringInDetail: !useSmallIcon,
                             showPromoBadge: !useSmallIcon,
                             origin: origin)
    }
    
    func makeBookmarkEntries(with bookmarksInterface: MenuBookmarksInteracting) -> (bookmark: BrowsingMenuEntry, favorite: BrowsingMenuEntry)? {
        guard let link = validLink else { return nil }
        return buildBookmarkEntries(for: link, with: bookmarksInterface, useSmallIcon: false)
    }

    func makeSitePermissionsEntry() -> BrowsingMenuEntry? {
        buildSitePermissionsEntry(useSmallIcon: false)
    }
    
    func makeReaderModeEntry() -> BrowsingMenuEntry? {
        buildReaderModeEntry(useSmallIcon: false)
    }

    func makeFindInPageEntry() -> BrowsingMenuEntry? {
        guard let link = validLink else { return nil }
        return buildFindInPageEntry(forLink: link, useSmallIcon: false)
    }
    
    func makeDesktopSiteEntry() -> BrowsingMenuEntry? {
        guard let link = validLink else { return nil }
        return buildDesktopSiteEntry(forLink: link, useSmallIcon: false)
    }
    
    func makeZoomEntry() -> BrowsingMenuEntry? {
        guard let link = validLink else { return nil }
        return buildZoomEntry(forLink: link, useSmallIcon: false, useDetailText: true)
    }
    
    func makeReloadEntry() -> BrowsingMenuEntry? {
        guard appSettings.currentRefreshButtonPosition.isEnabledForBrowsingMenu else { return nil }
        return buildReloadEntry(useSmallIcon: false)
    }
    
    func makeToggleProtectionEntry() -> BrowsingMenuEntry? {
        guard let domain = Self.privacyProtectionToggleDomain(for: privacyInfo) else { return nil }
        return buildToggleProtectionEntry(forDomain: domain, useSmallIcon: false)
    }
    
    func makeReportBrokenSiteEntry() -> BrowsingMenuEntry? {
        guard shouldShowReportBrokenSite else { return nil }
        return buildReportBrokenSiteEntry(useSmallIcon: false)
    }

    func makeHideToolbarEntry() -> BrowsingMenuEntry? {
        buildHideToolbarEntry(useSmallIcon: false)
    }
    
    func makeUseNewDuckAddressEntry() -> BrowsingMenuEntry? {
        return buildUseNewDuckAddressEntry(useSmallIcon: false)
    }
    
    func makeKeepSignInEntry() -> BrowsingMenuEntry? {
        guard let link = validLink else { return nil }
        return buildKeepSignInEntry(forLink: link, useSmallIcon: false)
    }

    func makeTranslateEntry() -> BrowsingMenuEntry? {
        buildTranslateEntry(useSmallIcon: false)
    }

    private func buildTranslateEntry(useSmallIcon: Bool) -> BrowsingMenuEntry? {
        guard pageTranslationOfferProvider?.isEnabled == true, let offer = pageTranslationOffer?.offer else { return nil }
        let state = pageTranslationState
        // The small-icon entry is for the popup menu, which shows no detail text.
        let content = TranslateMenuRow.content(for: offer, state: state, locale: .current, languageInDetail: !useSmallIcon)
        return BrowsingMenuEntry.regular(name: content.name,
                                         accessibilityLabel: content.accessibilityLabel,
                                         image: useSmallIcon ? DesignSystemImages.Glyphs.Size16.translate : DesignSystemImages.Glyphs.Size24.translate,
                                         showNotificationDot: showsTranslationMenuDot,
                                         detailText: content.detail,
                                         isEnabled: content.isEnabled) { [weak self] in
            // The open menu can show an older page or state than the tab's; act on the tab's.
            guard let self, let offer = pageTranslationOffer?.offer else { return }
            switch pageTranslationState {
            case .idle:
                translatePageFromMenu(offer)
            case .translating:
                break
            case .partiallyTranslated, .fullyTranslated:
                showOriginalPage()
            }
        }
    }

    func makeYouTubeAdBlockToggleEntry() -> BrowsingMenuEntry? {
        guard validLink?.url.isPlayableYoutubeVideoContent == true,
              adBlockingAvailability.isFeatureSupported,
              !adBlockingAvailability.isRemotelyDisabled
        else { return nil }

        let isEnabled = adBlockingAvailability.isEnabledByUser && !adBlockingAvailability.isDisabledUntilRelaunch
        let title = isEnabled ? UserText.youTubeAdBlockingMenuToggle : UserText.youTubeAdBlockingMenuEnable

        return .regular(name: title,
                        image: DesignSystemImages.Glyphs.Size24.videoAdBlocked,
                        action: { [weak self] in
            guard let self else { return }
            if isEnabled {
                PixelKit.fire(Pixel.Event.webExtensionAdBlockingMenuDisableTapped,
                              frequency: .dailyAndStandard)
                self.delegate?.tabDidRequestYouTubeAdBlockPicker(tab: self)
            } else {
                PixelKit.fire(Pixel.Event.webExtensionAdBlockingMenuEnableTapped,
                              frequency: .dailyAndStandard)
                self.delegate?.tabDidRequestSetYouTubeAdBlockingEnabled(true, tab: self)
            }
        })
    }

    func makeSendInternalFeedbackEntry() -> BrowsingMenuEntry? {
        guard featureFlagger.internalUserDecider.isInternalUser else { return nil }

        return .regular(name: UserText.actionSendInternalFeedback,
                        image: DesignSystemImages.Glyphs.Size24.feedback) { [weak self] in
            guard let self else { return }
            AppDependencyProvider.shared.internalFeedbackAttachmentsProvider.setScreenshotPNGData(captureVisibleBrowser()?.pngData())
            delegate?.tab(self,
                          didRequestNewTabForUrl: .internalFeedbackForm,
                          openedByPage: false,
                          inheritingAttribution: nil)
        }
    }

    private func captureVisibleBrowser() -> UIImage? {
        guard let window = view.window, !window.bounds.isEmpty else { return nil }
        return UIGraphicsImageRenderer(bounds: window.bounds).image { _ in
            window.drawHierarchy(in: window.bounds, afterScreenUpdates: true)
        }
    }
}

extension URL {

    var urlForCopyLinkAction: URL {
        guard isDuckPlayer, let (videoID, timestamp) = youtubeVideoParams else {
            return self
        }
        return .youtube(videoID, timestamp: timestamp)
    }
}
