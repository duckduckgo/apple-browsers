//
//  TabDelegate.swift
//  DuckDuckGo
//
//  Copyright © 2017 DuckDuckGo. All rights reserved.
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

import WebKit
import Core
import BrowserServicesKit
import PrivacyDashboard
import SitePermissions

enum TabClosingBehavior {
    case createEmptyTabAtSamePosition
    case createOrReuseEmptyTab
    case onlyClose
    case createNewChat
}

protocol TabDelegate: AnyObject {

    func tabWillRequestNewTab(_ tab: TabViewController) -> UIKeyModifierFlags?

    func tabDidRequestNewTab(_ tab: TabViewController)

    func tabDidRequestNewVoiceChat(_ tab: TabViewController, source: AIChatEntryPointSource)

    func newTab(reuseExisting: Bool)

    func tabDidRequestActivate(_ tab: TabViewController)

    func tab(_ tab: TabViewController,
             didRequestNewWebViewWithConfiguration configuration: WKWebViewConfiguration,
             for navigationAction: WKNavigationAction,
             inheritingAttribution: AdClickAttributionLogic.State?) -> WKWebView?

    func tabDidRequestClose(_ tab: Tab,
                            behavior: TabClosingBehavior,
                            clearTabHistory: Bool)

    /// Back on a tab opened from another one closes it and returns to the opener.
    func tabDidRequestCloseOnBack(_ tab: TabViewController)

    /// The user chose to open a link from this page in a new tab.
    func tab(_ tab: TabViewController,
             didRequestNewTabForFollowedLink url: URL,
             inheritingAttribution: AdClickAttributionLogic.State?)

    func tab(_ tab: TabViewController,
             didRequestNewTabForUrl url: URL,
             openedByPage: Bool,
             inheritingAttribution: AdClickAttributionLogic.State?)

    /// A screen this tab presented is still up; the new tab closes it as it opens.
    /// Returns false when the new tab can't, so the caller closes the screen as usual.
    func tab(_ tab: TabViewController, didRequestNewTabClosingPresentedScreenForUrl url: URL) -> Bool

    /// Prompts in the new tab are attributed to `entrySource`; nil leaves them unattributed.
    func tab(_ tab: TabViewController,
             didRequestNewDuckAITabForUrl url: URL,
             entrySource: AIChatEntryPointSource?,
             newChatInputRequest: DuckAINewChatInputRequest?)

    /// An entry into Duck.ai that the tab itself detected, reported like every other entry point.
    func tab(_ tab: TabViewController, didReportDuckAIEntry source: AIChatEntryPointSource, opensNewTab: Bool, hasPrompt: Bool)

    /// A navigation the page started into Duck.ai from a page native attributes, today the DuckDuckGo homepage.
    /// Opens a page-owned tab when `opensNewTab`; either way the tab hosting the chat is stamped with `entrySource`.
    func tab(_ tab: TabViewController,
             didStartDuckAINavigationTo url: URL,
             entrySource: AIChatEntryPointSource,
             opensNewTab: Bool,
             inheritingAttribution: AdClickAttributionLogic.State?)

    /// Called on navigate forward on a tab that had just closed a link-opened tab via back.
    /// Re-open that tab at `url` as a child of `tab` again.
    func tab(_ tab: TabViewController, didRequestReopenClosedTabAt url: URL)

    func tab(_ tab: TabViewController,
             didRequestNewBackgroundTabForUrl url: URL,
             inheritingAttribution: AdClickAttributionLogic.State?)

    func tab(_ tab: TabViewController,
             didRequestNewFireTabForUrl url: URL,
             inheritingAttribution: AdClickAttributionLogic.State?)

    func tabLoadingStateDidChange(tab: TabViewController)
    func tabDidChangeBrowserUiLock(_ tab: TabViewController)
    func tabDidPresentToolbarMenuTip(_ tab: TabViewController)
    func tabDidInvalidateToolbarMenuTip(_ tab: TabViewController, hadDot: Bool)

    /// Called once per settled navigation: WKNavigationDelegate didFinish or didFail.
    /// Fired regardless of whether the tab is current. Use this to persist tab state
    /// after a navigation resolves, not on every loading-state tick.
    func tabDidFinishNavigation(_ tab: TabViewController)

    func tab(_ tab: TabViewController, didUpdatePreview preview: UIImage)

    func tab(_ tab: TabViewController, didChangePrivacyInfo privacyInfo: PrivacyInfo?)
    
    /// Called when a tab extracts a Dax Easter Egg logo URL from the current page.
    /// This occurs when the DaxEasterEggHandler finds a dynamic logo on search result pages.
    ///
    /// - Parameters:
    ///   - tab: The tab that extracted the logo URL
    ///   - logoURL: The extracted logo URL, or nil if no logo was found or the page reset to default
    func tab(_ tab: TabViewController, didExtractDaxEasterEggLogoURL logoURL: String?)

    func tabDidRequestReportBrokenSite(tab: TabViewController, entryPoint: PrivacyDashboardEntryPoint)
    func tabDidRequestHideToolbar(_ tab: TabViewController) -> Bool

    func tab(_ tab: TabViewController, didRequestToggleReportWithCompletionHandler completionHandler: @escaping (Bool) -> Void)

    func tabDidRequestBookmarks(tab: TabViewController)
    
    func tabDidRequestEditBookmark(tab: TabViewController)
    
    func tabDidRequestDownloads(tab: TabViewController)

    func tabDidRequestAIChat(tab: TabViewController)

    /// Called for the browsing menu's new-chat entries, which load a duck.ai URL in a new tab.
    /// Routed through the delegate so the entry pixel is reported alongside the interceptor state.
    func tabDidRequestNewAIChatTab(tab: TabViewController)

    /// What the chrome knows that pulling up past the bottom of a Duck.ai chat gates on; nil when `tab` isn't the current tab.
    func duckAISwipeNewChatChromeState(for tab: TabViewController) -> DuckAISwipeNewChatChromeState?

    /// The user pulled up past the bottom of the Duck.ai chat in `tab` to open a new chat in a new tab.
    func tabDidRequestNewChatBySwipe(_ tab: TabViewController)

    /// Called when the user picks Ask Duck.ai from the web view's text-selection edit menu.
    func tab(_ tab: TabViewController, didRequestAIChatForSelectedText text: String)

    /// Called when the user picks Search with DuckDuckGo from the web view's text-selection edit menu.
    func tab(_ tab: TabViewController, didRequestSearchForSelectedText text: String)

    func tabDidRequestAIChatHistory(tab: TabViewController, source: AIChatHistorySource)

    func tab(_ tab: TabViewController,
             didRequestAutofillLogins account: SecureVaultModels.WebsiteAccount?,
             source: AutofillSettingsSource,
             extensionPromotionManager: AutofillExtensionPromotionManaging?)

    func tab(_ tab: TabViewController,
             didRequestDataImport source: DataImportViewModel.ImportScreen,
             onFinished: @escaping () -> Void,
             onCancelled: @escaping () -> Void)

    func tabDidRequestSettings(tab: TabViewController)

    func tab(_ tab: TabViewController,
             didRequestSettingsToLogins account: SecureVaultModels.WebsiteAccount,
             source: AutofillSettingsSource)

    func tab(_ tab: TabViewController,
             didRequestSettingsToCreditCards card: SecureVaultModels.CreditCard,
             source: AutofillSettingsSource)

    func tabDidRequestSettingsToCreditCardManagement(_ tab: TabViewController,
                                                     source: AutofillSettingsSource)

    func tabDidRequestSettingsToVPN(_ tab: TabViewController, origin: SubscriptionFunnelOrigin)

    func tabDidRequestSettingsToAIChat(_ tab: TabViewController)

    /// Returns false when the caller should fall back to AI Features settings.
    @MainActor
    func tabDidRequestSettingsToBrowserAccess(from ownerTabID: String) -> Bool

    func tabDidRequestSettingsToSync(_ tab: TabViewController)

    func tabDidRequestSettingsToDataClearing(_ tab: TabViewController)

    func tabDidRequestFindInPage(tab: TabViewController)
    func closeFindInPage(tab: TabViewController)

    func tabContentProcessDidTerminate(tab: TabViewController)

    /// User activated an in-page link in this tab.
    func tabDidEngageWithPage(_ tab: TabViewController)

    /// A page started loading. Advances the App Store rating prompt's usage-day counter, which is
    /// what makes the prompt become due. Call for every page, not only searches.
    func tabDidLoadPageForAppRatingPrompt(_ tab: TabViewController)

    /// Whether to request the App Store rating dialog now. Only ask on a search page, the prompt's
    /// trigger. Follow a `true` with `tabDidRequestAppRatingPrompt(_:)`.
    func tabShouldRequestAppRatingPrompt(_ tab: TabViewController) -> Bool

    /// The rating dialog was requested, consuming one of the two per-install chances.
    func tabDidRequestAppRatingPrompt(_ tab: TabViewController)

    func tab(_ tab: TabViewController, didShowPrompt id: PromptExposureID)
    
    func tabDidRequestFireButtonPulse(tab: TabViewController)

    func tabDidRequestDeleteContextualChat(tab: TabViewController, chatID: String)

    func tabDidRequestPrivacyDashboardButtonPulse(tab: TabViewController, animated: Bool)

    func tabDidRequestSearchBarRect(tab: TabViewController) -> CGRect

    func tab(_ tab: TabViewController,
             didRequestPresentingTrackerAnimation privacyInfo: PrivacyInfo,
             isCollapsing: Bool)

    func tabDidRequestPresentingYouTubeAdBlockAnimation(tab: TabViewController)

    func tab(_ tab: TabViewController, didGrantSitePermissions permissionTypes: Set<SitePermissionType>)

    func tabDidCancelSitePermissionAnimation(_ tab: TabViewController)

    func tabDidRequestShowingMenuHighlighter(tab: TabViewController)
    
    func tab(_ tab: TabViewController, didRequestPresentingAlert alert: UIAlertController)

    func tabCheckIfItsBeingCurrentlyPresented(_ tab: TabViewController) -> Bool
    
    func showBars()

    func tab(_ tab: TabViewController, didRequestLoadURL url: URL)
    func tab(_ tab: TabViewController, didRequestLoadQuery query: String)

    func tabDidRequestRefresh(tab: TabViewController)
    func tabDidRequestNavigationToDifferentSite(tab: TabViewController)
    
    var isAIChatEnabled: Bool { get }

    var isEmailProtectionSignedIn: Bool { get }
    func tabDidRequestNewPrivateEmailAddress(tab: TabViewController)

    func tab(_ tab: TabViewController, didFailDuckAINavigationFor url: URL, error: Error)

    func tabDidRequestYouTubeAdBlockPicker(tab: TabViewController)

    func tabDidRequestSetYouTubeAdBlockingEnabled(_ enabled: Bool, tab: TabViewController)

    func tabDidRequestYouTubeAdBlockUnavailableDialog(tab: TabViewController)

    func tab(_ tab: TabViewController, didSubmitDuckAIPromptWithOrigin origin: AIChatEntryPointSource?)

    /// The tab's contextual sheet or floating input left the screen; `chatDeleted` when its chat was deleted.
    func tabDidCloseContextualDuckAI(_ tab: TabViewController, chatDeleted: Bool)

    func tab(_ tab: TabViewController, didCommitDuckAINavigationChangingChat didChangeChat: Bool)

    /// Whether a prompt such as a notification banner, find in page, the Duck Player pill or a Dax dialog is already on screen,
    /// so the tab skips its own.
    func tabIsShowingOtherPrompt(_ tab: TabViewController) -> Bool

    /// The page became translated, or stopped being translated.
    func tabDidChangePageTranslationState(_ tab: TabViewController)
    func tabDidChangeTranslationBannerVisibility(_ tab: TabViewController)
}

extension TabDelegate {

    func tabDidChangeBrowserUiLock(_ tab: TabViewController) {}
    func tabDidPresentToolbarMenuTip(_ tab: TabViewController) {}
    func tabDidInvalidateToolbarMenuTip(_ tab: TabViewController, hadDot: Bool) {}

    func tab(_ tab: TabViewController, didGrantSitePermissions permissionTypes: Set<SitePermissionType>) {}

    func tabDidCancelSitePermissionAnimation(_ tab: TabViewController) {}

    func tabDidRequestClose(_ tab: TabViewController) {
        tabDidRequestClose(tab.tabModel, behavior: .onlyClose, clearTabHistory: true)
    }

    func tabDidRequestCloseOnBack(_ tab: TabViewController) {
        tabDidRequestClose(tab)
    }

    func tab(_ tab: TabViewController,
             didRequestNewTabForFollowedLink url: URL,
             inheritingAttribution attribution: AdClickAttributionLogic.State?) {
        self.tab(tab, didRequestNewTabForUrl: url, openedByPage: false, inheritingAttribution: attribution)
    }

    func tabDidFinishNavigation(_ tab: TabViewController) {}

    func tabDidRequestNewVoiceChat(_ tab: TabViewController, source: AIChatEntryPointSource) {}

    func tab(_ tab: TabViewController, didFailDuckAINavigationFor url: URL, error: Error) {}

    func tab(_ tab: TabViewController, didSubmitDuckAIPromptWithOrigin origin: AIChatEntryPointSource?) {}

    func tabDidCloseContextualDuckAI(_ tab: TabViewController, chatDeleted: Bool) {}

    func tab(_ tab: TabViewController, didCommitDuckAINavigationChangingChat didChangeChat: Bool) {}

    func tabIsShowingOtherPrompt(_ tab: TabViewController) -> Bool { false }

    func tabDidChangePageTranslationState(_ tab: TabViewController) {}
    func tabDidChangeTranslationBannerVisibility(_ tab: TabViewController) {}

}
