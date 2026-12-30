//
//  UserText.swift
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

import Common
import FoundationExtensions
import Foundation
import DDGNavigation
import BrowserServicesKit

struct UserText {

    static let duckDuckGo = NSLocalizedString("about.app_name", value: "DuckDuckGo", comment: "Application name to be displayed in the About dialog")
    static let duckDuckGoForMacAppStore = NSLocalizedString("about.app_name_app_store", value: "DuckDuckGo for Mac App Store", comment: "Application name to be displayed in the About dialog in App Store app")

    // MARK: - Generic
    static let ok = NSLocalizedString("ok", value: "OK", comment: "OK button")
    static let cancel = NSLocalizedString("cancel", value: "Cancel", comment: "Cancel button")
    static let none = NSLocalizedString("none", value: "None", comment: "Generic 'None' label")
    static let searchBarSearch = NSLocalizedString("searchBar.search", value: "Search", comment: "Generic placeholder for search fields")

    // MARK: - Web Extensions
    static let chromeWebStoreRemoveTitle = NSLocalizedString("webExtensions.store.remove.title", value: "Remove “%@”?", comment: "Remove extension title; placeholder is the name")
    static let chromeWebStoreErrorTitle = NSLocalizedString("webExtensions.store.error.title", value: "Couldn’t Complete Extension Request", comment: "Extension operation error title")
    static let chromeWebStoreErrorMessage = NSLocalizedString("webExtensions.store.error.message", value: "Please check your connection and try again.", comment: "Extension operation error message")
    static let chromeWebStoreUnsupportedMessage = NSLocalizedString("webExtensions.store.error.unsupported", value: "This extension requires features that DuckDuckGo does not support.", comment: "Unsupported extension explanation")
    static let chromeWebStoreInvalidPackageMessage = NSLocalizedString("webExtensions.store.error.invalid", value: "The extension’s identity or downloaded package could not be verified.", comment: "Extension verification failure explanation")
    static let betaBadge = NSLocalizedString("webExtensions.settings.beta-badge", value: "Beta", comment: "Copy of badge used to indicate the Extensions settings are in beta")
    static let autofillManagedByExtensionTitle = NSLocalizedString("webExtensions.autofill.managed-by-extension.title", value: "Extensions are managing your passwords", comment: "Title of the notice shown in Passwords & Autofill settings when a password manager extension has taken over autofill")
    static let autofillManagedByExtensionMessage = NSLocalizedString("webExtensions.autofill.managed-by-extension.message", value: "DuckDuckGo's built-in autofill is turned off when password manager extensions are in use.", comment: "Body of the notice shown in Passwords & Autofill settings when a password manager extension has taken over autofill")
    static let autofillManagedByExtensionManageButton = NSLocalizedString("webExtensions.autofill.managed-by-extension.manage-button", value: "Manage Extensions", comment: "Button in Passwords & Autofill settings that opens the Extensions settings pane")
    static let extensionsPromoPasswordSettingsTitle = NSLocalizedString("webExtensions.promo.passwordSettings.title", value: "Add a password manager", comment: "Title of the password manager extension promo in Passwords & Autofill settings")
    static let extensionsPromoPasswordSettingsButton = NSLocalizedString("webExtensions.promo.passwordSettings.button", value: "View Extensions", comment: "Primary button in the password manager extension promo in Passwords & Autofill settings")
    static let extensionsPromoPasswordSettingsDismissButton = NSLocalizedString("webExtensions.promo.passwordSettings.dismissButton", value: "No thanks", comment: "Button that dismisses the password manager extension promo in Passwords & Autofill settings")
    static let extensionsPromoPasswordSettingsDiscoverMessage = NSLocalizedString("webExtensions.promo.passwordSettings.discover.message", value: "Extensions like 1Password now work in DuckDuckGo", comment: "Body of the discovery promo in Passwords & Autofill settings. 1Password is a product name")
    static func extensionsPromoPasswordSettingsInstallMessage(extensionName: String) -> String {
        let format = NSLocalizedString("webExtensions.promo.passwordSettings.install.message", value: "Extensions like %@ now work in DuckDuckGo", comment: "Body of the promo in Passwords & Autofill settings. %@ is the name of a password manager, e.g. 1Password")
        return String.localizedStringWithFormat(format, extensionName)
    }
    static func extensionsPromoImportSummaryTitle(extensionName: String) -> String {
        let format = NSLocalizedString("webExtensions.promo.importSummary.title", value: "Keep using %@ in DuckDuckGo?", comment: "Title of the Import Summary promo. %@ is the password manager detected in the imported browser, e.g. 1Password")
        return String.localizedStringWithFormat(format, extensionName)
    }
    static let extensionsPromoImportSummaryMessage = NSLocalizedString("webExtensions.promo.importSummary.message", value: "DuckDuckGo now supports password manager extensions.", comment: "Body of the Import Summary promo that links to the detected password manager’s install page")
    static let extensionsPromoDiscoverMessage = NSLocalizedString("webExtensions.promo.discover.message", value: "Extensions like 1Password now work in DuckDuckGo.", comment: "Body of the promo that points to the password manager extensions DuckDuckGo supports. 1Password is a product name")
    static let extensionsPromoEmptyStateButton = NSLocalizedString("webExtensions.promo.emptyState.button", value: "Add a Password Manager", comment: "Button under the Passwords panel empty state for adding a password manager extension")
    static func extensionsPromoEmptyStateInstallCaption(extensionName: String) -> String {
        let format = NSLocalizedString("webExtensions.promo.emptyState.install.caption", value: "Extensions like %@ now work in DuckDuckGo.", comment: "Caption under the Passwords panel empty state. %@ is the name of the detected password manager, e.g. 1Password")
        return String.localizedStringWithFormat(format, extensionName)
    }
    static func extensionsPromoAddressBarTitle(extensionName: String) -> String {
        let format = NSLocalizedString("webExtensions.promo.addressBar.title", value: "Add the %@ Extension", comment: "Title of the promo row above the address bar suggestions that opens the Chrome Web Store page of a password manager extension. %@ is the extension name, e.g. 1Password")
        return String.localizedStringWithFormat(format, extensionName)
    }
    static let extensionsPromoAddressBarSubtitle = NSLocalizedString("webExtensions.promo.addressBar.subtitle", value: "DuckDuckGo now supports password manager extensions", comment: "Subtitle of the promo row above the address bar suggestions that offers to add a password manager extension")
    static let extensionsSettingsTitle = NSLocalizedString("webExtensions.settings.title", value: "Password Manager Extensions", comment: "Title of the option to show the Extensions settings")
    static let extensionsSettingsDescription = NSLocalizedString("webExtensions.settings.description", value: "Customize your browsing experience with supported third-party extensions. %@", comment: "Description of the Extensions settings; the placeholder is a Learn more link")
    static let extensionsSettingsLearnMore = NSLocalizedString("webExtensions.settings.learn-more", value: "Learn more", comment: "Link in the Extensions settings description")
    static let extensionsSettingsRemotelyDisabledNotice = NSLocalizedString("webExtensions.settings.remotely-disabled", value: "DuckDuckGo has disabled this extension remotely.", comment: "Notice shown under an installed extension in the Extensions settings when DuckDuckGo has disabled it remotely")
    static let extensionsSettingsAddedHeader = NSLocalizedString("webExtensions.settings.added", value: "Added", comment: "Header of the installed extensions section in the Extensions settings")
    static let extensionsSettingsAvailableHeader = NSLocalizedString("webExtensions.settings.available", value: "Available", comment: "Header of the section listing extensions available to install in the Extensions settings")
    static let extensionsSettingsDetailsMenuItem = NSLocalizedString("webExtensions.settings.details", value: "Details", comment: "Menu item that shows the details of an installed extension in the Extensions settings")
    static let extensionsSettingsMoreOptions = NSLocalizedString("webExtensions.settings.more-options", value: "More Options", comment: "Accessibility label of the button that shows more options for an installed extension in the Extensions settings")
    static let extensionsSettingsBack = NSLocalizedString("webExtensions.settings.back", value: "Back", comment: "Accessibility label of the button that returns from an extension's details to the Extensions settings")
    static let extensionsSettingsVersion = NSLocalizedString("webExtensions.settings.version", value: "Version", comment: "Title of the row showing an installed extension's version in its details")
    static let extensionsSettingsSource = NSLocalizedString("webExtensions.settings.source", value: "Source", comment: "Title of the row showing where an installed extension came from in its details")
    static let extensionsSettingsChromeWebStore = NSLocalizedString("webExtensions.settings.chrome-web-store", value: "Chrome Web Store", comment: "Source of an extension installed from the Chrome Web Store")
    static let extensionsSettingsPermissions = NSLocalizedString("webExtensions.settings.permissions", value: "Permissions", comment: "Title of the row listing an installed extension's permissions in its details")
    static let extensionsSettingsPermissionAccessibilityFeaturesModify = NSLocalizedString("webExtensions.settings.permission.accessibility-features-modify", value: "change accessibility settings", comment: "Item in the list of an extension's permissions: changing accessibility settings")
    static let extensionsSettingsPermissionAccessibilityFeaturesRead = NSLocalizedString("webExtensions.settings.permission.accessibility-features-read", value: "accessibility settings", comment: "Item in the list of an extension's permissions: reading accessibility settings")
    static let extensionsSettingsPermissionBookmarks = NSLocalizedString("webExtensions.settings.permission.bookmarks", value: "bookmarks", comment: "Item in the list of an extension's permissions: reading and changing bookmarks")
    static let extensionsSettingsPermissionClipboardRead = NSLocalizedString("webExtensions.settings.permission.clipboard-read", value: "reading copied data", comment: "Item in the list of an extension's permissions: reading data you copy and paste")
    static let extensionsSettingsPermissionClipboardWrite = NSLocalizedString("webExtensions.settings.permission.clipboard-write", value: "changing copied data", comment: "Item in the list of an extension's permissions: changing data you copy and paste")
    static let extensionsSettingsPermissionContentSettings = NSLocalizedString("webExtensions.settings.permission.content-settings", value: "site settings", comment: "Item in the list of an extension's permissions: changing settings that control websites' access to features")
    static let extensionsSettingsPermissionDebugger = NSLocalizedString("webExtensions.settings.permission.debugger", value: "page debugger", comment: "Item in the list of an extension's permissions: accessing the page debugger")
    static let extensionsSettingsPermissionDeclarativeNetRequest = NSLocalizedString("webExtensions.settings.permission.declarative-net-request", value: "content blocking", comment: "Item in the list of an extension's permissions: blocking content on any page")
    static let extensionsSettingsPermissionDeclarativeNetRequestFeedback = NSLocalizedString("webExtensions.settings.permission.declarative-net-request-feedback", value: "browsing history", comment: "Item in the list of an extension's permissions: reading browsing history")
    static let extensionsSettingsPermissionDesktopCapture = NSLocalizedString("webExtensions.settings.permission.desktop-capture", value: "screen capture", comment: "Item in the list of an extension's permissions: capturing the content of the screen")
    static let extensionsSettingsPermissionDownloads = NSLocalizedString("webExtensions.settings.permission.downloads", value: "downloads", comment: "Item in the list of an extension's permissions: managing downloads")
    static let extensionsSettingsPermissionDownloadsOpen = NSLocalizedString("webExtensions.settings.permission.downloads-open", value: "opening downloads", comment: "Item in the list of an extension's permissions: opening downloaded files")
    static let extensionsSettingsPermissionDownloadsUI = NSLocalizedString("webExtensions.settings.permission.downloads-ui", value: "downloads bar", comment: "Item in the list of an extension's permissions: changing the downloads interface")
    static let extensionsSettingsPermissionFavicon = NSLocalizedString("webExtensions.settings.permission.favicon", value: "website icons", comment: "Item in the list of an extension's permissions: reading the icons of visited websites")
    static let extensionsSettingsPermissionGeolocation = NSLocalizedString("webExtensions.settings.permission.geolocation", value: "location", comment: "Item in the list of an extension's permissions: detecting physical location")
    static let extensionsSettingsPermissionHistory = NSLocalizedString("webExtensions.settings.permission.history", value: "history", comment: "Item in the list of an extension's permissions: reading and changing browsing history")
    static let extensionsSettingsPermissionIdentityEmail = NSLocalizedString("webExtensions.settings.permission.identity-email", value: "email address", comment: "Item in the list of an extension's permissions: knowing the user's email address")
    static let extensionsSettingsPermissionManagement = NSLocalizedString("webExtensions.settings.permission.management", value: "apps and extensions", comment: "Item in the list of an extension's permissions: managing apps, extensions, and themes")
    static let extensionsSettingsPermissionNativeMessaging = NSLocalizedString("webExtensions.settings.permission.native-messaging", value: "native apps", comment: "Item in the list of an extension's permissions: communicating with cooperating native applications")
    static let extensionsSettingsPermissionNotifications = NSLocalizedString("webExtensions.settings.permission.notifications", value: "notifications", comment: "Item in the list of an extension's permissions: showing notifications")
    static let extensionsSettingsPermissionPageCapture = NSLocalizedString("webExtensions.settings.permission.page-capture", value: "page capture", comment: "Item in the list of an extension's permissions: saving pages, which can read all data on websites")
    static let extensionsSettingsPermissionPrivacy = NSLocalizedString("webExtensions.settings.permission.privacy", value: "privacy settings", comment: "Item in the list of an extension's permissions: changing privacy settings")
    static let extensionsSettingsPermissionProxy = NSLocalizedString("webExtensions.settings.permission.proxy", value: "proxy settings", comment: "Item in the list of an extension's permissions: changing proxy settings, which can read all data on websites")
    static let extensionsSettingsPermissionReadingList = NSLocalizedString("webExtensions.settings.permission.reading-list", value: "reading list", comment: "Item in the list of an extension's permissions: reading and changing the reading list")
    static let extensionsSettingsPermissionSessions = NSLocalizedString("webExtensions.settings.permission.sessions", value: "recently closed tabs", comment: "Item in the list of an extension's permissions: reading recently closed tabs and windows")
    static let extensionsSettingsPermissionSystemStorage = NSLocalizedString("webExtensions.settings.permission.system-storage", value: "storage devices", comment: "Item in the list of an extension's permissions: identifying and ejecting storage devices")
    static let extensionsSettingsPermissionTabCapture = NSLocalizedString("webExtensions.settings.permission.tab-capture", value: "tab capture", comment: "Item in the list of an extension's permissions: capturing the content of tabs")
    static let extensionsSettingsPermissionTabGroups = NSLocalizedString("webExtensions.settings.permission.tab-groups", value: "tab groups", comment: "Item in the list of an extension's permissions: viewing and managing tab groups")
    static let extensionsSettingsPermissionTabs = NSLocalizedString("webExtensions.settings.permission.tabs", value: "tabs", comment: "Item in the list of an extension's permissions: reading open tabs, including their addresses")
    static let extensionsSettingsPermissionTopSites = NSLocalizedString("webExtensions.settings.permission.top-sites", value: "most visited sites", comment: "Item in the list of an extension's permissions: reading the most visited websites")
    static let extensionsSettingsPermissionTtsEngine = NSLocalizedString("webExtensions.settings.permission.tts-engine", value: "spoken text", comment: "Item in the list of an extension's permissions: reading all text spoken using synthesized speech")
    static let extensionsSettingsPermissionWebAuthenticationProxy = NSLocalizedString("webExtensions.settings.permission.web-authentication-proxy", value: "web authentication", comment: "Item in the list of an extension's permissions: handling web authentication requests")
    static let extensionsSettingsPermissionWebNavigation = NSLocalizedString("webExtensions.settings.permission.web-navigation", value: "navigation", comment: "Item in the list of an extension's permissions: reading browsing history through navigation events")
    static let extensionsSettingsRemoveButton = NSLocalizedString("webExtensions.settings.remove", value: "Remove Extension", comment: "Button that removes an installed extension from its details in the Extensions settings")
    static let extensionsSettingsGetButton = NSLocalizedString("webExtensions.settings.get", value: "Get", comment: "Button that installs an extension from the Extensions settings")
    static let extensionsSettingsDisclaimer = NSLocalizedString("webExtensions.settings.disclaimer", value: "The extensions on this list are provided by a third party. We provide links to select third-party password managers for your convenience only. Inclusion on this list does not constitute an endorsement, certification, or representation regarding a password manager’s security, privacy practices, or suitability for your needs. DuckDuckGo does not develop, monitor, or control these products and is not responsible for their performance, security, or content. Before installing or using any extension, you should review the provider’s terms, privacy policy, security practices, and other relevant information to determine whether it meets your needs.", comment: "Disclaimer at the bottom of the Extensions settings")
    static let webExtensionRemoveMenuItem = NSLocalizedString("webExtensions.remove.menu-item", value: "Remove from DuckDuckGo", comment: "Context menu item of an extension's toolbar button that removes the extension")
    static let webExtensionRemoveButton = NSLocalizedString("webExtensions.remove.button", value: "Remove", comment: "Confirm removing an extension from its toolbar button")
    static let webExtensionRemoveErrorMessage = NSLocalizedString("webExtensions.remove.error.message", value: "The extension couldn’t be removed. Please try again.", comment: "Error message when removing an extension fails")
    static let webExtensionInstallTitle = NSLocalizedString("webExtensions.install.title", value: "Add “%@”?", comment: "Extension installation title; placeholder is the extension name")
    static let webExtensionPermissionTitle = NSLocalizedString("webExtensions.permissions.title", value: "Allow “%@” additional access?", comment: "Extension permissions title; placeholder is the extension name")
    static let webExtensionUnnamedExtension = NSLocalizedString("webExtensions.unnamed", value: "Extension", comment: "Fallback for an unnamed web extension")
    static let webExtensionAddedTitle = NSLocalizedString("webExtensions.added.title", value: "“%@” added!", comment: "Popover title shown by a newly installed extension's toolbar button; placeholder is the extension name")
    static let webExtensionAddedMessage = NSLocalizedString("webExtensions.added.message", value: "You can access this extension from here. We've also turned off DuckDuckGo's built-in autofill.", comment: "Popover message shown by a newly installed extension's toolbar button")
    static let webExtensionUpdatePermissionsTitle = NSLocalizedString("webExtensions.updatePermissions.title", value: "%@ needs new permissions", comment: "Popover title shown by the toolbar button of an extension an update turned off; placeholder is the extension name")
    static let webExtensionUpdatePermissionsMessage = NSLocalizedString("webExtensions.updatePermissions.message", value: "An update turned %@ off. To turn it back on, accept its new permissions:", comment: "Popover message shown by the toolbar button of an extension an update turned off, followed by a list of permissions; placeholder is the extension name")
    static let webExtensionUpdatePermissionsAccept = NSLocalizedString("webExtensions.updatePermissions.accept", value: "Accept Permissions", comment: "Button that grants an updated extension its new permissions and turns it back on")
    static let webExtensionPermissionExplanation = NSLocalizedString("webExtensions.permissions.explanation", value: "It can:", comment: "Introduction to extension permission list")
    static let webExtensionNoPermissions = NSLocalizedString("webExtensions.permissions.none", value: "No additional permissions requested.", comment: "Extension requests no permissions")
    static let webExtensionInstall = NSLocalizedString("webExtensions.install.button", value: "Add Extension", comment: "Approve extension installation")
    static let webExtensionAllow = NSLocalizedString("webExtensions.permissions.allow", value: "Allow", comment: "Approve additional extension permissions")
    static let webExtensionAllowFireWindows = NSLocalizedString("webExtensions.permissions.fireWindows", value: "Allow in Fire Windows", comment: "Opt in to extension access to private browsing")
    static let webExtensionPrivateAccessExplanation = NSLocalizedString("webExtensions.permissions.fireWindowsExplanation", value: "The extension may save your browsing activity, including activity in Fire Windows.", comment: "Warning shown beside private browsing access option")
    static let webExtensionWebsiteAccess = NSLocalizedString("webExtensions.permissions.website", value: "Read and change your data on %@", comment: "Extension website permission; placeholder is a list of one to three hosts")
    static let webExtensionAllWebsitesAccess = NSLocalizedString("webExtensions.permissions.allWebsites", value: "Read and change all your data on all websites", comment: "Extension permission to access every website")
    static let webExtensionManyWebsitesAccess = NSLocalizedString("webExtensions.permissions.manyWebsites", value: "Read and change your data on a number of websites", comment: "Extension permission to access more than three specific websites")
    static let webExtensionBookmarksPermission = NSLocalizedString("webExtensions.permissions.bookmarks", value: "Read and change your bookmarks", comment: "Extension bookmarks permission")
    static let webExtensionClipboardPermission = NSLocalizedString("webExtensions.permissions.clipboard", value: "Modify data you copy and paste", comment: "Extension clipboardWrite permission")
    static let webExtensionClipboardReadPermission = NSLocalizedString("webExtensions.permissions.clipboardRead", value: "Read data you copy and paste", comment: "Extension clipboardRead permission")
    static let webExtensionClipboardReadWritePermission = NSLocalizedString("webExtensions.permissions.clipboardReadWrite", value: "Read and modify data you copy and paste", comment: "Extension clipboardRead and clipboardWrite permissions")
    static let webExtensionContentSettingsPermission = NSLocalizedString("webExtensions.permissions.contentSettings", value: "Change and grant access to features such as geolocation, microphone, camera, cookies, etc., for all your websites and extensions, including this extension.", comment: "Extension contentSettings permission")
    static let webExtensionDebuggerPermission = NSLocalizedString("webExtensions.permissions.debugger", value: "Access the page debugger backend", comment: "Extension debugger permission")
    static let webExtensionDeclarativeNetRequestPermission = NSLocalizedString("webExtensions.permissions.declarativeNetRequest", value: "Block content on any page", comment: "Extension declarativeNetRequest permission")
    static let webExtensionDesktopCapturePermission = NSLocalizedString("webExtensions.permissions.desktopCapture", value: "Capture content of your screen", comment: "Extension desktopCapture permission")
    static let webExtensionDownloadsPermission = NSLocalizedString("webExtensions.permissions.downloads", value: "Manage your downloads", comment: "Extension downloads permission")
    static let webExtensionDownloadsOpenPermission = NSLocalizedString("webExtensions.permissions.downloadsOpen", value: "Open downloaded files", comment: "Extension downloads.open permission")
    static let webExtensionFaviconPermission = NSLocalizedString("webExtensions.permissions.favicon", value: "Read the icons of the websites you visit", comment: "Extension favicon permission")
    static let webExtensionGeolocationPermission = NSLocalizedString("webExtensions.permissions.geolocation", value: "Detect your physical location", comment: "Extension geolocation permission")
    static let webExtensionHistoryPermission = NSLocalizedString("webExtensions.permissions.history", value: "Access your browsing history", comment: "Extension tabs, webNavigation or declarativeNetRequestFeedback permission")
    static let webExtensionHistoryWritePermission = NSLocalizedString("webExtensions.permissions.historyWrite", value: "Read and change your browsing history on all your signed-in devices", comment: "Extension history permission")
    static let webExtensionManagementPermission = NSLocalizedString("webExtensions.permissions.management", value: "Manage your apps, extensions, and themes", comment: "Extension management permission")
    static let extensionsSettingsNativeMessagingTitle = NSLocalizedString("webExtensions.settings.nativeMessaging.title", value: "Can’t connect to other apps on your Mac", comment: "Title of a row in an extension's details in Settings > Extensions, and the accessibility label of the warning badge on its icon, after the extension tried to communicate with a desktop app, which the App Store version of the browser can't allow")
    static let webExtensionNativeMessagingUnavailableMessage = NSLocalizedString("webExtensions.settings.nativeMessaging.message", value: "Extensions in the App Store version of DuckDuckGo can't connect to other apps, so features that rely on this won't work.", comment: "Explanation in an extension's details in Settings > Extensions after the extension tried to communicate with a desktop app, which the App Store version of the browser can't allow. A Learn More link follows it.")
    static let webExtensionNativeMessagingUnavailableMessageDownload = NSLocalizedString("webExtensions.settings.nativeMessaging.message.download", value: "To use all of this extension's features, download DuckDuckGo directly from duckduckgo.com/mac.", comment: "Text at the bottom of the native mesasging limitation alert.")
    static func webExtensionNativeMessagingUnavailableTitle(_ extensionName: String) -> String {
        let format = NSLocalizedString("webExtensions.nativeMessagingUnavailable.title", value: "%@ can’t connect to other apps on your Mac", comment: "Title of the alert shown when an extension asks to communicate with a desktop app, which the App Store version of the browser can't allow. %@ is the extension name")
        return String.localizedStringWithFormat(format, extensionName)
    }
    static func webExtensionNativeMessagingUnavailableDontShowAgain(_ extensionName: String) -> String {
        let format = NSLocalizedString("webExtensions.nativeMessagingUnavailable.dontShowAgain", value: "Don’t show again for %@", comment: "Checkbox in the alert shown when an extension tries to communicate with a desktop app in the App Store version of the browser. When ticked, the alert isn't shown again for that extension. %@ is the extension name")
        return String.localizedStringWithFormat(format, extensionName)
    }
    static let webExtensionNativeMessagingUnavailablePermission = NSLocalizedString("webExtensions.permissions.nativeMessagingUnavailable", value: "Communicating with other apps on your Mac isn’t available in the App Store version of DuckDuckGo.", comment: "Note below the permission list when an extension also asks to communicate with a desktop app, which the App Store version of the browser can't allow")
    static let webExtensionNativeMessagingPermission = NSLocalizedString("webExtensions.permissions.nativeMessaging", value: "Communicate with native applications", comment: "Extension nativeMessaging permission")
    static let webExtensionNotificationsPermission = NSLocalizedString("webExtensions.permissions.notifications", value: "Display notifications", comment: "Extension notifications permission")
    static let webExtensionReadingListPermission = NSLocalizedString("webExtensions.permissions.readingList", value: "Read and change entries in the reading list", comment: "Extension readingList permission")
    static let webExtensionTabGroupsPermission = NSLocalizedString("webExtensions.permissions.tabGroups", value: "View and manage your tab groups", comment: "Extension tabGroups permission")
    static let webExtensionTopSitesPermission = NSLocalizedString("webExtensions.permissions.topSites", value: "Read a list of your most frequently visited websites", comment: "Extension topSites permission")
    static let webExtensionPrivacyPermission = NSLocalizedString("webExtensions.permissions.privacy", value: "Change privacy settings, including replacing DuckDuckGo’s password manager", comment: "Extension privacy permission")

    // Fire Dialog
    static let fireDialogFireproofSitesManage = NSLocalizedString("fire.dialog.manage", value: "Manage", comment: "Button title to manage Fireproof Sites or related settings")
    static let fireDialogTabsAndWindows = NSLocalizedString("fire.dialog.tabs.and.windows", value: "Tabs and windows", comment: "Section title. Refers to the scope option that affects open tabs and/or browser windows; keep short and title-cased.")
    static let fireDialogHistoryTitle = NSLocalizedString("fire.dialog.history.title", value: "History", comment: "Section title. Toggle that controls whether browsing history entries are deleted.")
    static let cookiesAndSiteDataTitle = NSLocalizedString("fire.dialog.cookies.title", value: "Cookies and site data", comment: "Section title. Toggle that controls whether website cookies and storage (site data) are deleted.")
    static let fireDialogCookiesAndOtherData = NSLocalizedString("fire.dialog.cookies.and.other.data.title", value: "Cookies & other data", comment: "Section title. Toggle that controls whether website cookies and storage (site data) are deleted.")
    static let fireDialogIncludeCookiesAndOtherData = NSLocalizedString("fire.dialog.include.cookies.and.other.data.title", value: "Include cookies & other data", comment: "Section title. Toggle that controls whether website cookies and storage (site data) are deleted.")
    static let fireDialogCloseThisTab = NSLocalizedString("fire.dialog.close.this.tab", value: "Close this tab.", comment: "Subtitle shown under the Tabs and windows row when scope is ‘Tab’. Means: the currently active tab will be closed.")
    static let fireDialogCloseThisWindow = NSLocalizedString("fire.dialog.close.this.window", value: "Close this window.", comment: "Subtitle shown under the Tabs and windows row when scope is ‘Window’. Means: the current browser window (all tabs inside it) will be closed.")
    static let fireDialogCloseAllTabsWindows = NSLocalizedString("fire.dialog.close.all.tabs.windows", value: "Close all tabs and windows.", comment: "Subtitle shown under the Tabs and windows row when scope is ‘Everything’. Means: all browser tabs and windows will be closed.")
    static let fireDialogCloseThisTabAfterDeleting = NSLocalizedString("fire.dialog.close.this.tab.after.deleting", value: "Close this tab after deleting, except if it's pinned.", comment: "Checkbox caption for when the data clearing scope is ‘Tab’. Means: the currently active tab will be closed, unless it's pinned.")
    static let fireDialogCloseAllTabsWindowsAfterDeleting = NSLocalizedString("fire.dialog.close.all.windows.after.deleting", value: "Close all windows after deleting, except pinned tabs.", comment: "Checkbox caption for when the data clearing scope is ‘Everything’. Means: all browser tabs and windows will be closed, unless they contain pinned tabs in which case all regular tabs from a window will be closed and pinned tabs reloaeded.")

    static func fireDialogHistoryItemsTitle(_ count: Int) -> String {
        let template = NSLocalizedString(
            "fire.dialog.history.items.title",
            value: "Delete %#@historyItems@?",
            comment: "Dialog title. Shows the exact number of browsing history entries that will be deleted in this operation, using plural substitutions for the count and noun (%#@historyItems@)."
        )
        return String.localizedStringWithFormat(template, count)
    }

    static func fireDialogHistoryItemsSubtitle(_ count: Int) -> String {
        let template = NSLocalizedString(
            "fire.dialog.history.count",
            value: "Delete %#@items@.",
            comment: "Subtitle. Shows the exact number of browsing history items that will be deleted in this operation, using plural substitutions for the count and noun (%#@items@)."
        )
        return String.localizedStringWithFormat(template, count)
    }
    static func fireDialogHistoryItemsSubtitleTab(_ count: Int) -> String {
        let template = NSLocalizedString(
            "fire.dialog.history.count.tab",
            value: "Delete %#@items@ from this tab.",
            comment: "Subtitle for Tab scope. Number of history items to be deleted from current tab, using plural substitutions for the count and noun (%#@items@)."
        )
        return String.localizedStringWithFormat(template, count)
    }
    static func fireDialogHistoryItemsSubtitleWindow(_ count: Int) -> String {
        let template = NSLocalizedString(
            "fire.dialog.history.count.window",
            value: "Delete %#@items@ from this window.",
            comment: "Subtitle for Window scope. Number of history items to be deleted from current window, using plural substitutions for the count and noun (%#@items@)."
        )
        return String.localizedStringWithFormat(template, count)
    }

    static func fireDialogCookiesCountSubtitle(_ count: Int) -> String {
        let template = NSLocalizedString(
            "fire.dialog.cookies.count",
            value: "Delete from %#@sites@. May sign you out of accounts.",
            comment: "Subtitle. Shows the number of sites whose cookies/site data will be deleted. Uses plural substitutions for the count and noun (%#@sites@)."
        )
        return String.localizedStringWithFormat(template, count)
    }

    static func fireDialogHistoryItemsDetail(_ count: Int) -> String {
        let template = NSLocalizedString(
            "fire.dialog.history.detail",
            value: "%d items",
            comment: "Detail label next to the History toggle showing the number of history items that will be deleted."
        )
        return String.localizedStringWithFormat(template, count)
    }
    static func fireDialogCookiesSitesDetail(_ count: Int) -> String {
        let template = NSLocalizedString(
            "fire.dialog.cookies.detail",
            value: "%d sites",
            comment: "Detail label next to the Cookies toggle showing the number of sites whose cookies/site data will be deleted."
        )
        return String.localizedStringWithFormat(template, count)
    }
    static let fireDialogCookiesSignOutWarning = NSLocalizedString("fire.dialog.cookies.sign.out.warning", value: "May sign you out of accounts.", comment: "Subtitle shown under the Cookies row warning that deleting may sign the user out of accounts.")
    static func fireDialogChatsCountDetail(_ count: Int) -> String {
        let template = NSLocalizedString(
            "fire.dialog.chats.detail",
            value: "%d chats",
            comment: "Detail label next to the Duck.ai chats toggle showing the number of chats that will be deleted."
        )
        return String.localizedStringWithFormat(template, count)
    }

    static let fireDialogChatHistoryTitle = NSLocalizedString("fire.dialog.chats.title", value: "Duck.ai chats", comment: "Section title. Toggle that controls whether Duck.ai chat history is deleted.")
    static let fireDialogChatHistorySubtitle = NSLocalizedString("fire.dialog.chats.subtitle", value: "Delete all chats.", comment: "Subtitle shown under the Duck.ai chats row to explain that chat history will be deleted.")

    static let notNow = NSLocalizedString("notnow", value: "Not Now", comment: "Not Now button")
    static let remove = NSLocalizedString("generic.remove.button", value: "Remove", comment: "Label of a button that allows the user to remove an item")
    static let delete = NSLocalizedString("generic.delete.button", value: "Delete", comment: "Label of a button that allows the user to delete an item")
    static let discard = NSLocalizedString("generic.discard.button", value: "Discard", comment: "Label of a button that allows the user discard an action/change")
    static let neverForThisSite = NSLocalizedString("never.for.this.site", value: "Never Ask for This Site", comment: "Never ask to save login credentials for this site button")
    static let open = NSLocalizedString("open", value: "Open", comment: "Open button")
    static let close = NSLocalizedString("close", value: "Close", comment: "Close button")
    static let dontClose = NSLocalizedString("dont.close", value: "Don’t Close", comment: "Don’t Close the window button title")
    static let save = NSLocalizedString("save", value: "Save", comment: "Save button")
    static let dontSave = NSLocalizedString("dont.save", value: "Don't Save", comment: "Don't Save button")
    static let update = NSLocalizedString("update", value: "Update", comment: "Update button")
    static let dontUpdate = NSLocalizedString("dont.update", value: "Don't Update", comment: "Don't Update button")
    static let copy = NSLocalizedString("copy", value: "Copy", comment: "Copy button")
    static let copyLink = NSLocalizedString("copy.link", value: "Copy Link", comment: "Copy Link button")
    static let details = NSLocalizedString("details", value: "Details", comment: "details button")
    static let submit = NSLocalizedString("submit", value: "Submit", comment: "Submit button")
    static let submitReport = NSLocalizedString("submit.report", value: "Submit Report", comment: "Submit Report button")
    static let pasteFromClipboard = NSLocalizedString("paste-from-clipboard", value: "Paste from Clipboard", comment: "Paste button")
    static let edit = NSLocalizedString("edit", value: "Edit", comment: "Edit button")
    static let gotIt = NSLocalizedString("got.it", value: "Got It!", comment: "Got it button")
    static let copySelection = NSLocalizedString("copy-selection", value: "Copy", comment: "Copy selection menu item")
    static let deleteBookmark = NSLocalizedString("delete-bookmark", value: "Delete Bookmark", comment: "Delete Bookmark button")
    static let removeFavorite = NSLocalizedString("remove-favorite", value: "Remove Favorite", comment: "Remove Favorite button")
    static let quit = NSLocalizedString("quit", value: "Quit", comment: "Quit button")
    static let uninstall = NSLocalizedString("uninstall", value: "Uninstall", comment: "Uninstall button")
    static let dontQuit = NSLocalizedString("dont.quit", value: "Don’t Quit", comment: "Don’t Quit button")

    // Encryption key unavailable at launch
    static let encryptionKeyUnavailableTitle = NSLocalizedString("encryption-key-unavailable.title", value: "DuckDuckGo Can’t Open Your Data", comment: "Title of the alert shown at launch when the app can't read its encryption key from the macOS keychain")
    static let encryptionKeyUnavailableMessage = NSLocalizedString("encryption-key-unavailable.message", value: "Your data is encrypted with a key stored in your Mac’s keychain, and DuckDuckGo couldn’t read that key. Your data hasn’t been changed.\n\nClick Try Again, and if macOS asks for your password, enter it and click Always Allow. If that doesn’t work, restart your Mac.", comment: "Message of the alert shown at launch when the app can't read its encryption key from the macOS keychain. 'Always Allow' is a button in a macOS system prompt.")
    static let encryptionKeyUnavailableTryAgain = NSLocalizedString("encryption-key-unavailable.try-again", value: "Try Again", comment: "Button that tries to read the encryption key again, in the alert shown at launch when the app can't read it")

    // Warn Before Quit/Close
    static let confirmQuitAction = NSLocalizedString("confirm.quit.action", value: "Hold or press again to quit", comment: "Action text shown in the quit confirmation overlay")
    static let confirmQuitSubtitle = NSLocalizedString("confirm.quit.subtitle", value: "Tabs will be saved for next time.", comment: "Subtitle shown in the quit confirmation overlay explaining that tabs will be restored")
    
    static let confirmCloseAction = NSLocalizedString("confirm.close.action", value: "Hold or press again to close", comment: "Action text shown in the close confirmation overlay")
    
    static let confirmDontShowAgain = NSLocalizedString("confirm.dont.show.again", value: "Don‘t Show Again", comment: "Button to disable confirmation dialogs")
    
    // Settings
    static let settingsOnQuitSection = NSLocalizedString("settings.on.quit.section", value: "On Quit", comment: "Settings section header for quit-related preferences")
    static let settingsConfirmQuitCheckbox = NSLocalizedString("settings.confirm.quit.checkbox", value: "Show confirmation before quitting with ⌘Q", comment: "Checkbox label in Settings to enable quit confirmation")
    static let settingsConfirmCloseCheckbox = NSLocalizedString("settings.confirm.close.checkbox", value: "Show confirmation before closing pinned tabs with ⌘W", comment: "Checkbox label in Settings to enable close confirmation for pinned tabs")

    static let next = NSLocalizedString("next", value: "Next", comment: "Next button")
    static let pasteAndGo = NSLocalizedString("paste.and.go", value: "Paste & Go", comment: "Paste & Go button")
    static let pasteAndSearch = NSLocalizedString("paste.and.search", value: "Paste & Search", comment: "Paste & Search button")
    static let clear = NSLocalizedString("clear", value: "Clear", comment: "Clear button")
    static let clearAndQuit = NSLocalizedString("clear.and.quit", value: "Clear and Quit", comment: "Button to clear data and quit the application")
    static let quitWithoutClearing = NSLocalizedString("quit.without.clearing", value: "Quit Without Clearing", comment: "Button to quit the application without clearing data")
    static let `continue` = NSLocalizedString("`continue`", value: "Continue", comment: "Continue button")
    static let bookmarkDialogAdd = NSLocalizedString("bookmark.dialog.add", value: "Add", comment: "Button to confim a bookmark creation")
    static let newFolderDialogAdd = NSLocalizedString("folder.dialog.add", value: "Add", comment: "Button to confim a bookmark folder creation")
    static let doneDialog = NSLocalizedString("done", value: "Done", comment: "Done button")
    static let newBadge = NSLocalizedString("badge.new", value: "New", comment: "Copy of badge used to indicate a new item")

    static func openIn(value: String) -> String {
        let localized = NSLocalizedString("open.in",
                                          value: "Open in %@",
                                          comment: "Opening an entity in other application")
        return String(format: localized, value)
    }

    // MARK: - Main Menu -> DuckDuckGo
    static let mainMenuAppPreferences = NSLocalizedString("main-menu.app.preferences", value: "Preferences…", comment: "Main Menu DuckDuckGo item")
    static let mainMenuAppServices = NSLocalizedString("main-menu.app.services", value: "Services", comment: "Main Menu DuckDuckGo item")
    static let mainMenuAppCheckforUpdates = NSLocalizedString("main-menu.app.check-for-updates", value: "Check for Updates…", comment: "Main Menu DuckDuckGo item")
    static let mainMenuAppHideDuckDuckGo = NSLocalizedString("main-menu.app.hide-duck-duck-go", value: "Hide DuckDuckGo", comment: "Main Menu DuckDuckGo item")
    static let mainMenuAppHideOthers = NSLocalizedString("main-menu.app.hide-others", value: "Hide Others", comment: "Main Menu DuckDuckGo item")
    static let mainMenuAppShowAll = NSLocalizedString("main-menu.app.show-all", value: "Show All", comment: "Main Menu DuckDuckGo item")
    static let mainMenuAppQuitDuckDuckGo = NSLocalizedString("main-menu.app.quit-duck-duck-go", value: "Quit DuckDuckGo", comment: "Main Menu DuckDuckGo item")

    // MARK: - Main Menu -> -File
    static let mainMenuFile = NSLocalizedString("main-menu.file", value: "File", comment: "Main Menu File")
    static let mainMenuFileNewTab = NSLocalizedString("main-menu.file.new-tab", value: "New Tab", comment: "Main Menu File item")
    static let mainMenuFileOpenLocation = NSLocalizedString("main-menu.file.open-location", value: "Open Location…", comment: "Main Menu File item- Menu option that allows the user to connect to an address (type an address) on click the address bar of the browser is selected and the user can type.")
    static let mainMenuFileOpenFile = NSLocalizedString("main-menu.file.open-file", value: "Open File…", comment: "Main Menu File item")
    static let mainMenuFileCloseWindow = NSLocalizedString("main-menu.file.close-window", value: "Close Window", comment: "Main Menu File item")
    static let mainMenuFileCloseAllWindows = NSLocalizedString("main-menu.file.close-all-windows", value: "Close All Windows", comment: "Main Menu File item")
    static let mainMenuFileSaveAs = NSLocalizedString("main-menu.file.save-as", value: "Save As…", comment: "Main Menu File item")
    static let mainMenuFileImportBookmarksandPasswords = NSLocalizedString("main-menu.file.import-bookmarks-and-passwords", value: "Import Bookmarks and Passwords…", comment: "Main Menu File item")
    static let mainMenuFileExport = NSLocalizedString("main-menu.file.export", value: "Export", comment: "Main Menu File item")
    static let mainMenuFileExportPasswords = NSLocalizedString("main-menu.file.export-passwords", value: "Passwords…", comment: "Main Menu File-Export item")
    static let mainMenuFileExportBookmarks = NSLocalizedString("main-menu.file.export-bookmarks", value: "Bookmarks…", comment: "Main Menu File-Export item")

    // MARK: - Main Menu -> Edit
    static let mainMenuEdit = NSLocalizedString("main-menu.edit", value: "Edit", comment: "Main Menu Edit")
    static let mainMenuEditUndo = NSLocalizedString("main-menu.edit.undo", value: "Undo", comment: "Main Menu Edit item")
    static let mainMenuEditRedo = NSLocalizedString("main-menu.edit.redo", value: "Redo", comment: "Main Menu Edit item")
    static let mainMenuEditCut = NSLocalizedString("main-menu.edit.cut", value: "Cut", comment: "Main Menu Edit item")
    static let mainMenuEditCopy = NSLocalizedString("main-menu.edit.copy", value: "Copy", comment: "Main Menu Edit item")
    static let mainMenuEditPaste = NSLocalizedString("main-menu.edit.paste", value: "Paste", comment: "Main Menu Edit item")
    static let mainMenuEditPasteAndMatchStyle = NSLocalizedString("main-menu.edit.paste-and-match-style", value: "Paste and Match Style", comment: "Main Menu Edit item - Action that allows the user to paste copy into a target document and the target document's style will be retained (instead of the source style)")
    static let mainMenuEditDelete = NSLocalizedString("main-menu.edit.delete", value: "Delete", comment: "Main Menu Edit item")
    static let mainMenuEditSelectAll = NSLocalizedString("main-menu.edit.select-all", value: "Select All", comment: "Main Menu Edit item")

    static let mainMenuEditFind = NSLocalizedString("main-menu.edit.find", value: "Find", comment: "Main Menu Edit item")

    // MARK: Main Menu -> Edit -> Find
    static let mainMenuEditFindFindNext = NSLocalizedString("main-menu.edit.find.find-next", value: "Find Next", comment: "Main Menu Edit-Find item")
    static let mainMenuEditFindFindPrevious = NSLocalizedString("main-menu.edit.find.find-previous", value: "Find Previous", comment: "Main Menu Edit-Find item")
    static let mainMenuEditFindHideFind = NSLocalizedString("main-menu.edit.find.hide-find", value: "Hide Find", comment: "Main Menu Edit-Find item")

    static let mainMenuEditSpellingandGrammar = NSLocalizedString("main-menu.edit.edit-spelling-and-grammar", value: "Spelling and Grammar", comment: "Main Menu Edit item")

    // MARK: Main Menu -> Edit -> Spellingand
    static let mainMenuEditSpellingandShowSpellingandGrammar = NSLocalizedString("main-menu.edit.spelling-and.show-spelling-and-grammar", value: "Show Spelling and Grammar", comment: "Main Menu Edit-Spellingand item")
    static let mainMenuEditSpellingandCheckDocumentNow = NSLocalizedString("main-menu.edit.spelling-and.check-document-now", value: "Check Document Now", comment: "Main Menu Edit-Spellingand item")
    static let mainMenuEditSpellingandCheckSpellingWhileTyping = NSLocalizedString("main-menu.edit.spelling-and.check-spelling-while-typing", value: "Check Spelling While Typing", comment: "Main Menu Edit-Spellingand item")
    static let mainMenuEditSpellingandCheckGrammarWithSpelling = NSLocalizedString("main-menu.edit.spelling-and.check-grammar-with-spelling", value: "Check Grammar With Spelling", comment: "Main Menu Edit-Spellingand item")
    static let mainMenuEditSpellingandCorrectSpellingAutomatically = NSLocalizedString("main-menu.edit.spelling-and.correct-spelling-automatically", value: "Correct Spelling Automatically", comment: "Main Menu Edit-Spellingand item")

    static let mainMenuEditSubstitutions = NSLocalizedString("main-menu.edit.subsitutions", value: "Substitutions", comment: "Main Menu Edit item")

    // MARK: Main Menu -> Edit -> Substitutions
    static let mainMenuEditSubstitutionsShowSubstitutions = NSLocalizedString("Show Substitutions", comment: "Main Menu Edit-Substitutions item")
    static let mainMenuEditSubstitutionsSmartCopyPaste = NSLocalizedString("Smart Copy/Paste", comment: "Main Menu Edit-Substitutions item")
    static let mainMenuEditSubstitutionsSmartQuotes = NSLocalizedString("Smart Quotes", comment: "Main Menu Edit-Substitutions item")
    static let mainMenuEditSubstitutionsSmartDashes = NSLocalizedString("Smart Dashes", comment: "Main Menu Edit-Substitutions item")
    static let mainMenuEditSubstitutionsSmartLinks = NSLocalizedString("Smart Links", comment: "Main Menu Edit-Substitutions item")
    static let mainMenuEditSubstitutionsDataDetectors = NSLocalizedString("Data Detectors", comment: "Main Menu Edit-Substitutions item")
    static let mainMenuEditSubstitutionsTextReplacement = NSLocalizedString("Text Replacement", comment: "Main Menu Edit-Substitutions item")

    static let mainMenuEditTransformations = NSLocalizedString("Transformations", comment: "Main Menu Edit item")

    // MARK: Main Menu -> Edit -> Transformations
    static let mainMenuEditTransformationsMakeUpperCase = NSLocalizedString("Make Upper Case", comment: "Main Menu Edit-Transformations item")
    static let mainMenuEditTransformationsMakeLowerCase = NSLocalizedString("Make Lower Case", comment: "Main Menu Edit-Transformations item")
    static let mainMenuEditTransformationsCapitalize = NSLocalizedString("Capitalize", comment: "Main Menu Edit-Transformations item")

    static let mainMenuEditSpeech = NSLocalizedString("Speech", comment: "Main Menu Edit item")

    // MARK: Main Menu -> Edit -> Speech
    static let mainMenuEditSpeechStartSpeaking = NSLocalizedString("Start Speaking", comment: "Main Menu Edit-Speech item")
    static let mainMenuEditSpeechStopSpeaking = NSLocalizedString("Stop Speaking", comment: "Main Menu Edit-Speech item")

    // MARK: - Main Menu -> View
    static let mainMenuView = NSLocalizedString("View", comment: "Main Menu View")
    static let mainMenuViewStop = NSLocalizedString("Stop", comment: "Main Menu View item")
    static let mainMenuViewReloadPage = NSLocalizedString("Reload Page", comment: "Main Menu View item")
    static let mainMenuViewHome = NSLocalizedString("Home", comment: "Main Menu View item")
    static let mainMenuHomeButton = NSLocalizedString("Home Button", comment: "Main Menu > View > Home Button item")

    static func mainMenuHomeButtonMode(for position: HomeButtonPosition) -> String {
        switch position {
        case .hidden:
            return NSLocalizedString("main.menu.home.button.mode.hide", value: "Hide", comment: "Main Menu > View > Home Button > None item")
        case .left:
            return NSLocalizedString("main.menu.home.button.mode.left", value: "Show Left of the Back Button", comment: "Main Menu > View > Home Button > left position item")
        case .right:
            return NSLocalizedString("main.menu.home.button.mode.right", value: "Show Right of the Reload Button", comment: "Main Menu > View > Home Button > right position item")
        }
    }

    static let mainMenuViewShowAutofillShortcut = NSLocalizedString("Show Autofill Shortcut", comment: "Main Menu View item")
    static let mainMenuViewShowBookmarksShortcut = NSLocalizedString("Show Bookmarks Shortcut", comment: "Main Menu View item")
    static let mainMenuViewShowDownloadsShortcut = NSLocalizedString("Show Downloads Shortcut", comment: "Main Menu View item")
    static let mainMenuViewEnterFullScreen = NSLocalizedString("Enter Full Screen", comment: "Main Menu View item")
    static let mainMenuViewActualSize = NSLocalizedString("Actual Size", comment: "Main Menu View item")
    static let mainMenuViewZoomIn = NSLocalizedString("Zoom In", comment: "Main Menu View item")
    static let mainMenuViewZoomOut = NSLocalizedString("Zoom Out", comment: "Main Menu View item")
    static let mainMenuViewShowToolbarsOnFullScreen = NSLocalizedString("Show Tabs and Bookmarks Bar in Full Screen", comment: "Main Menu View item")

    static let mainMenuDeveloper = NSLocalizedString("Developer", comment: "Main Menu ")

    // MARK: Main Menu -> View -> Developer
    static let mainMenuViewDeveloperJavaScriptConsole = NSLocalizedString("JavaScript Console", comment: "Main Menu View-Developer item")
    static let mainMenuViewDeveloperShowPageSource = NSLocalizedString("Show Page Source", comment: "Main Menu View-Developer item")
    static let mainMenuViewDeveloperShowResources = NSLocalizedString("Show Resources", comment: "Main Menu View-Developer item")

    // MARK: - Main Menu -> History
    static let mainMenuHistory = NSLocalizedString("History", comment: "Main Menu ")
    static let mainMenuHistoryRecentlyClosed = NSLocalizedString("Recently Closed", comment: "Main Menu History item")
    static let mainMenuHistoryShowAllHistory = NSLocalizedString("Show All History…", comment: "Main Menu History item")
    static let mainMenuHistoryDeleteAllHistory = NSLocalizedString("Delete All History…", comment: "Main Menu History item")
    static let mainMenuHistoryImportHistory = NSLocalizedString("main-menu.history.import-history", value: "Import History…", comment: "Main Menu History item that opens the Import Browser Data dialog")
    static let mainMenuHistoryManageBookmarks = NSLocalizedString("Manage Bookmarks", comment: "Main Menu History item")
    static let mainMenuHistoryFavoriteThisPage = NSLocalizedString("Favorite This Page…", comment: "Main Menu History item")
    static let mainMenuHistoryReopenAllWindowsFromLastSession = NSLocalizedString("Reopen All Windows and Tabs From Last Session", comment: "Main Menu History item")

    // MARK: - Main Menu -> Bookmarks -> Bookmarks Bar
    static let mainMenuBookmarksShowBookmarksBarAlways = NSLocalizedString("Always Show", comment: "Preference for always showing the bookmarks bar")
    static let mainMenuBookmarksShowBookmarksBarNewTabOnly = NSLocalizedString("Only Show on New Tab", comment: "Preference for only showing the bookmarks bar on new tab")
    static let mainMenuBookmarksShowBookmarksBarNever = NSLocalizedString("Never Show", comment: "Preference for never showing the bookmarks bar on new tab")
    static let mainMenuBookmarksLeftAlignBookmarksBar = NSLocalizedString("Align Bookmarks to Left", comment: "Preference for left aligning the bookmarks bar")
    static let mainMenuBookmarksCenterAlignBookmarksBar = NSLocalizedString("Align Bookmarks to Center", comment: "Preference for center aligning the bookmarks bar")
    static let preferencesBookmarksCenterAlignBookmarksBarTitle = NSLocalizedString("Align Bookmarks", comment: "Preference title aligning the bookmarks bar")
    static let preferencesBookmarksCenterAlignBookmarksBar = NSLocalizedString("Center", comment: "Preference title aligning the bookmarks bar")
    static let preferencesBookmarksLeftAlignBookmarksBare = NSLocalizedString("Left", comment: "Preference title aligning the bookmarks bar")

    // MARK: - Main Menu -> Window
    static let mainMenuWindow = NSLocalizedString("Window", comment: "Main Menu ")
    static let mainMenuWindowMinimize = NSLocalizedString("Minimize", comment: "Main Menu Window item")
    static let mainMenuWindowMergeAllWindows = NSLocalizedString("Merge All Windows", comment: "Main Menu Window item")
    static let mainMenuWindowShowPreviousTab = NSLocalizedString("Show Previous Tab", comment: "Main Menu Window item")
    static let mainMenuWindowShowNextTab = NSLocalizedString("Show Next Tab", comment: "Main Menu Window item")
    static let mainMenuWindowBringAllToFront = NSLocalizedString("Bring All to Front", comment: "Main Menu Window item")

    // MARK: - Main Menu -> Help
    static let mainMenuHelp = NSLocalizedString("Help", comment: "Main Menu Help")
    static let mainMenuHelpDuckDuckGoHelp = NSLocalizedString("DuckDuckGo Help", comment: "Main Menu Help item")

    // MARK: - History
    static let historyViewOnboardingTitle = NSLocalizedString("history.view.onboarding.title", value: "Easier History Management", comment: "Title for the history view onboarding popover")

    static func historyViewOnboardingMessage(shortcut: String) -> String {
        let localized = NSLocalizedString("history.view.onboarding.message",
                                          value: "We added a new History page for easier history searching and management. Access it at any time from the ••• or History menu, or by pressing %@.",
                                          comment: "Message for the history view onboarding popover. Please make sure to keep ••• intact. %@ will be replaced with a keyboard shortcut for accessing history (e.g. '⌘Y').")
        return String(format: localized, shortcut)
    }
    static let historyViewOnboardingLocalStorageExplanation = NSLocalizedString("history.view.onboarding.local.storage.explanation", value: "History is only stored on your device and can be deleted at any time using the Fire Button.", comment: "Message for the history view onboarding popover explaining that history is kept locally.")
    static let historyViewOnboardingAccept = NSLocalizedString("history.view.onboarding.accept", value: "View History", comment: "Accept button label on the history view onboarding popover")

    static let today = NSLocalizedString("today", value: "today", comment: "Date section in history view indicating current day")
    static let yesterday = NSLocalizedString("yesterday", value: "yesterday", comment: "Date section in history view indicating previous day")
    static let historySitesLabel = NSLocalizedString("history.sites.label", value: "Sites", comment: "Label for the Sites section in history view showing unique domains visited")

    static let deleteHistory = NSLocalizedString("history.delete.dialog.title1", value: "Delete history?", comment: "Title of a dialog asking the user to confirm deleting history")
    static let deleteAllHistory = NSLocalizedString("history.delete.all.dialog.title", value: "Delete all history?", comment: "Title of a dialog asking the user to confirm deleting all history")
    static let deleteAllHistoryFromToday = NSLocalizedString("history.delete.today.dialog.title", value: "Delete all history from today?", comment: "Title of a dialog asking the user to confirm deleting history from today")
    static let deleteAllHistoryFromYesterday = NSLocalizedString("history.delete.yesterday.dialog.title", value: "Delete all history from yesterday?", comment: "Title of a dialog asking the user to confirm deleting history from yesterday")
    static let deleteOlderHistory = NSLocalizedString("history.delete.older.dialog.title", value: "Delete older history?", comment: "Title of a dialog asking the user to confirm deleting older history (more than a week old)")
    static func deleteHistory(for date: String) -> String {
        let localized = NSLocalizedString("history.delete.date.dialog.title",
                                          value: "Delete all history from\n%@?",
                                          comment: "Title of a dialog asking the user to confirm deleting history for a given date. %@ represents the date")
        return String(format: localized, date)
    }
    static let delete1HistoryItemMessage = NSLocalizedString("history.item.delete.dialog.message.markdown",
                          value: "**1** item will be deleted.",
                          comment: "Message in a dialog asking the user to confirm deleting a single history item. Please make sure to keep **%@** intact.")
    static func deleteHistoryMessage(items: String) -> String {
        let localized = {
            NSLocalizedString("history.delete.dialog.message.markdown",
                              value: "**%@** items will be deleted.",
                              comment: "Message in a dialog asking the user to confirm deleting history items. Please make sure to keep **%@** intact. NOTE: This term is only for English. For other languages, please translate the following term: 'History items (**%@**) will be deleted.'")
        }()
        return String(format: localized, items)
    }
    static let deleteCookiesAndSiteData = NSLocalizedString("history.delete.dialog.burn.checkbox.caption", value: "Also delete cookies and site data", comment: "Caption for a checkbox to optionally delete cookies and website data alongside removing browser history entries")
    static let deleteCookiesAndSiteDataExplanation = NSLocalizedString("history.delete.dialog.burn.checkbox.explanation.message", value: "This will log you out of these sites, reset site preferences, and remove saved sessions. Fireproof site cookies and data won’t be deleted.", comment: "Explanation of what deleting site data means.")
    static let deleteCookiesAndSiteDataExplanationWithClosingTabs = NSLocalizedString("history.delete.dialog.burn.checkbox.explanation.with.closing.tabs", value: "This will close all tabs, log you out of these sites, reset site preferences, and remove saved sessions. Fireproof site cookies and data won’t be deleted.", comment: "Explanation of what deleting site data means.")
    static let deleteChatHistory = NSLocalizedString("history.delete.dialog.chats.checkbox.caption", value: "Also delete Duck.ai chats", comment: "Caption for a checkbox to optionally delete Duck.ai chats alongside removing browser history entries")
    static let deleteChatHistoryExplanation = NSLocalizedString("history.delete.dialog.chats.checkbox.explanation", value: "This will delete all chats in Duck.ai chat history.", comment: "Explanation of what deleting Duck.ai chats means.")

    static func openMultipleTabsAlertTitle(count: Int) -> String {
        let localized = NSLocalizedString("open.multiple.tabs.alert.title",
                                          value: "Open %d items in new tabs?",
                                          comment: "Title of a dialog warning the user before opening multiple tabs with history items. NOTE: This term is only for English. For other languages, please translate the following term: 'Open multiple items (%d) in new tabs?'")
        return String(format: localized, count)
    }
    static let openMultipleTabsAlertMessage = NSLocalizedString("open.multiple.tabs.alert.message", value: "Opening a lot of tabs at once may cause the browser to slow down.", comment: "Message of a dialog warning the user before opening multiple tabs with history items")

    // MARK: -

    static let newTabToTheRight = NSLocalizedString("new-tab-on-right.tab", value: "New Tab on Right", comment: "Menu item. Adds a New Tab to the Right of the Active one")
    static let duplicateTab = NSLocalizedString("duplicate.tab", value: "Duplicate Tab", comment: "Menu item. Duplicate as a verb")
    static let pinTab = NSLocalizedString("pin.tab", value: "Pin Tab", comment: "Menu item. Pin as a verb")
    static let unpinTab = NSLocalizedString("unpin.tab", value: "Unpin Tab", comment: "Menu item. Unpin as a verb")
    static let closeTab = NSLocalizedString("close.tab", value: "Close Tab", comment: "Menu item")
    static let muteTab = NSLocalizedString("mute.tab", value: "Mute Tab", comment: "Menu item. Mute tab")
    static let unmuteTab = NSLocalizedString("unmute.tab", value: "Unmute Tab", comment: "Menu item. Unmute tab")
    static let closeOtherTabs = NSLocalizedString("close.other.tabs", value: "Close Other Tabs", comment: "Menu item")
    static let closeAllOtherTabs = NSLocalizedString("close.all.other.tabs", value: "Close All Other Tabs", comment: "Menu item")
    static let closeTabsToTheLeft = NSLocalizedString("close.tabs.to.the.left", value: "Close Tabs to the Left", comment: "Menu item")
    static let closeTabsAbove = NSLocalizedString("tab.sidebar.close.tabs.above", value: "Close Tabs Above", comment: "Context menu item for a tab in the vertical tab sidebar. Closes every tab listed above it")
    static let closeTabsBelow = NSLocalizedString("tab.sidebar.close.tabs.below", value: "Close Tabs Below", comment: "Context menu item for a tab in the vertical tab sidebar. Closes every tab listed below it")
    static let newTabBelow = NSLocalizedString("tab.sidebar.new.tab.below", value: "New Tab Below", comment: "Context menu item for a tab in the vertical tab sidebar. Opens a new tab listed just below it")
    static let collapseTabSidebar = NSLocalizedString("tab.sidebar.collapse", value: "Collapse Tab Sidebar", comment: "View menu item and button label that narrows the vertical list of tabs at the side of the window to an icon rail")
    static let expandTabSidebar = NSLocalizedString("tab.sidebar.expand", value: "Expand Tab Sidebar", comment: "View menu item and button label that widens the icon rail at the side of the window to the full vertical list of tabs")
    static let tabSidebarOptions = NSLocalizedString("tab.sidebar.options", value: "Sidebar Options", comment: "Label and tooltip of the ⋯ button at the top of the vertical tab sidebar, which opens a menu of sidebar options")
    static let showTabsHorizontally = NSLocalizedString("tab.sidebar.show.tabs.horizontally", value: "Show Tabs Horizontally", comment: "Menu item in the vertical tab sidebar's options that switches back to the horizontal tab bar")
    static let tabSidebarExpandWhileHovering = NSLocalizedString("tab.sidebar.expand.while.hovering", value: "Expand While Hovering", comment: "Menu item that, when checked, opens the collapsed vertical tab sidebar over the page while the pointer rests on it")
    static let showTabsVertically = NSLocalizedString("tab.context.menu.show.tabs.vertically", value: "Show Tabs Vertically", comment: "Tab context menu item that, when checked, shows tabs in a vertical list at the side of the window instead of the horizontal tab bar")
    static let tabSidebarAccessibilityLabel = NSLocalizedString("tab.sidebar.accessibility.label", value: "Tabs", comment: "Accessibility label read by VoiceOver for the vertical list of tabs at the side of the window")
    static let tabSidebarPinnedTabs = NSLocalizedString("tab.sidebar.pinned.tabs", value: "Pinned Tabs", comment: "Accessibility label read by VoiceOver for the grid of pinned tabs at the top of the vertical tab sidebar")
    static let tabSidebarMoveTabUp = NSLocalizedString("tab.sidebar.move.tab.up", value: "Move Up", comment: "VoiceOver action that moves a tab one place up in the vertical tab sidebar")
    static let tabSidebarMoveTabDown = NSLocalizedString("tab.sidebar.move.tab.down", value: "Move Down", comment: "VoiceOver action that moves a tab one place down in the vertical tab sidebar")
    static let closeTabsToTheRight = NSLocalizedString("close.tabs.to.the.right", value: "Close Tabs to the Right", comment: "Menu item")
    static let openInNewTab = NSLocalizedString("open.in.new.tab", value: "Open in New Tab", comment: "Menu item that opens the link in a new tab")
    static let openInNewWindow = NSLocalizedString("open.in.new.window", value: "Open in New Window", comment: "Menu item that opens the link in a new window")
    static let openInNewFireWindow = NSLocalizedString("open.in.new.fire.window", value: "Open in New Fire Window", comment: "Menu item that opens the link in a new Fire Window")
    static let openAllInNewTabs = NSLocalizedString("open.all.in.current.window", value: "Open All in Current Window", comment: "Menu item that opens all the bookmarks in a folder in new tabs in the current window")
    static let openAllTabsInNewWindow = NSLocalizedString("open.all.tabs.in.new.window", value: "Open All in New Window", comment: "Menu item that opens all the bookmarks in a folder in a new window")
    static let openAllInNewFireWindow = NSLocalizedString("open.all.in.fire.window", value: "Open All in New Fire Window", comment: "Menu item that opens all URLs in a new Fire Window")
    static let showFolderContents = NSLocalizedString("show.folder.contents", value: "Show Folder Contents", comment: "Menu item that shows the content of a folder ")
    static let editBookmark = NSLocalizedString("menu.bookmarks.edit", value: "Edit…", comment: "Menu item to edit a bookmark or a folder")
    static let addFolder = NSLocalizedString("menu.add.folder", value: "Add Folder…", comment: "Menu item to add a folder")
    static let showInFolder = NSLocalizedString("menu.show.in.folder", value: "Show in Folder", comment: "Menu item to show where a bookmark is located")

    static let showAllHistoryFromThisSite = NSLocalizedString("show.all.history.from.this.site", value: "Show All History From This Site", comment: "Context menu item for showing history for a single URL domain")
    static let addToBookmarks = NSLocalizedString("add.to.bookmarks", value: "Add to Bookmarks", comment: "Context menu item for adding a URL to bookmarks")
    static let addAllToBookmarks = NSLocalizedString("add.all.to.bookmarks", value: "Add All to Bookmarks", comment: "Context menu item for adding all selected URLs to bookmarks")

    static let tabHomeTitle = NSLocalizedString("tab.home.title", value: "New Tab", comment: "Tab home title")
    static let tabUntitledTitle = NSLocalizedString("tab.empty.title", value: "Untitled", comment: "Title for an empty tab without a title")
    static let tabPreferencesTitle = NSLocalizedString("tab.preferences.title", value: "Settings", comment: "Tab preferences title")
    static let tabBookmarksTitle = NSLocalizedString("tab.bookmarks.title", value: "Bookmarks", comment: "Tab bookmarks title")
    static let tabOnboardingTitle = NSLocalizedString("tab.onboarding.title", value: "Welcome", comment: "Tab onboarding title")
    static let releaseNotesTitle = NSLocalizedString("tab.releaseNotes.title", value: "Release Notes", comment: "Title of deticated tab for Release Notes")

    // MARK: Error Pages
    static let tabErrorTitle = NSLocalizedString("tab.error.title", value: "Failed to open page", comment: "Tab error title")
    static let errorPageHeader = NSLocalizedString("page.error.header", value: "DuckDuckGo can’t load this page.", comment: "Error page heading text")
    static let offlineGamesTitle = NSLocalizedString("offline-games.title", value: "Games", comment: "Address bar title of the page with games that work offline, shown as DuckDuckGo > Games")
    static let offlineGamesCardPlay = NSLocalizedString("offline-games.card.play", value: "Play a game?", comment: "Link on the no-connection error page that opens games that work offline")
    static let webProcessCrashPageHeader = NSLocalizedString("page.crash.header", value: "This webpage has crashed.", comment: "Error page heading text shown when a Web Page process had crashed")
    static let webProcessCrashPageMessage = NSLocalizedString("page.crash.message", value: "Try reloading the page or come back later.", comment: "Error page message text shown when a Web Page process had crashed")
    static let sslErrorPageTabTitle = NSLocalizedString("ssl.error.page.tab.title", value: "Warning: Site May Be Insecure", comment: "Title shown in an error page tab that warn users of security risks on a website due to SSL issues")
    static let maliciousSiteErrorPageTabTitle = NSLocalizedString("malicious.site.error.page.tab.title", value: "Warning: Security Risk", comment: "Title shown in an error page tab that warn users of security risks on a website that has been flagged as Malicious.")

    static let tabCrashPopoverTitle = NSLocalizedString("tab.crash.popover.title", value: "This tab has crashed", comment: "The title of an info popover informing the user about a tab crash")
    static let tabCrashPopoverMessage = NSLocalizedString("tab.crash.popover.message", value: "This page was reloaded automatically. Tab history and any info entered in a form have been lost.", comment: "The message in an info popover informing the user about a tab crash")

    static let openSystemPreferences = NSLocalizedString("open.preferences", value: "Open System Preferences", comment: "Open System Preferences (to re-enable permission for the App) (up to and including macOS 12")
    static let openSystemSettings = NSLocalizedString("open.settings", value: "Open System Settings…", comment: "This string represents a prompt or button label prompting the user to open system settings")
    static let checkForUpdate = NSLocalizedString("check.for.update", value: "Check for Update", comment: "Button users can use to check for a new update")

    static let unknownErrorTryAgainMessage = NSLocalizedString("error.unknown.try.again", value: "An unknown error has occurred", comment: "Generic error message on a dialog for when the cause is not known.")

    static let moveTabToNewWindow = NSLocalizedString("options.menu.move.tab.to.new.window",
                                                      value: "Move Tab to New Window",
                                                      comment: "Context menu item")

    static let searchDuckDuckGoSuffix = NSLocalizedString("address.bar.search.suffix",
                                                          value: "Search DuckDuckGo",
                                                          comment: "Suffix of searched terms in address bar. Example: best watching machine . Search DuckDuckGo")
    static let duckDuckGoSearchSuffix = NSLocalizedString("address.bar.search.open.tab.suffix",
                                                          value: "DuckDuckGo Search",
                                                          comment: "Suffix of DuckDuckGo Search open tab suggestion. Example: cats – DuckDuckGo Search")
    static let addressBarVisitSuffix = NSLocalizedString("address.bar.visit.suffix",
                                                         value: "Visit",
                                                         comment: "Address bar suffix of possibly visited website. Example: spreadprivacy.com . Visit spreadprivacy.com")
    static let addressBarPlaceholder = NSLocalizedString("address.bar.placeholder",
                                                         value: "Search or enter address",
                                                         comment: "Empty Address Bar placeholder text displayed on the new tab page.")

    static let navigateBack = NSLocalizedString("navigate.back", value: "Back", comment: "Context menu item")
    static let closeAndReturnToParentFormat = NSLocalizedString("close.tab.on.back.format",
                                                                value: "Close and Return to “%@”",
                                                                comment: "Close Child Tab on Back Button press and return Back to the Parent Tab titled “%@”")
    static let closeAndReturnToParent = NSLocalizedString("close.tab.on.back",
                                                          value: "Close and Return to Previous Tab",
                                                          comment: "Close Child Tab on Back Button press and return Back to the Parent Tab without title")

    static let navigateForward = NSLocalizedString("navigate.forward", value: "Forward", comment: "Context menu item")
    static let reloadPage = NSLocalizedString("reload.page", value: "Reload Page", comment: "Context menu item")

    static let openLinkInNewTab = NSLocalizedString("open.link.in.new.tab", value: "Open Link in New Tab", comment: "Context menu item")
    static let openLinkInNewBurnerTab = NSLocalizedString("open.link.in.new.burner.tab", value: "Open Link in New Fire Tab", comment: "Context menu item")
    static let openLinkInNewBurnerWindow = NSLocalizedString("open.link.in.new.burner.window", value: "Open Link in New Fire Window", comment: "Context menu item")
    static let openImageInNewTab = NSLocalizedString("open.image.in.new.tab", value: "Open Image in New Tab", comment: "Context menu item")
    static let openImageInNewBurnerTab = NSLocalizedString("open.image.in.new.burner.tab", value: "Open Image in New Fire Tab", comment: "Context menu item")
    static let copyImageAddress = NSLocalizedString("copy.image.address", value: "Copy Image Address", comment: "Context menu item")
    static let saveImageAs = NSLocalizedString("save.image.as", value: "Save Image As…", comment: "Context menu item")
    static let copyEmailAddress = NSLocalizedString("copy.email.address", value: "Copy Email Address", comment: "Context menu item")
    static let copyEmailAddresses = NSLocalizedString("copy.email.addresses", value: "Copy Email Addresses", comment: "Context menu item")
    static let downloadLinkedFileAs = NSLocalizedString("download.linked.file.at", value: "Download Linked File As…", comment: "Context menu item")
    static let addLinkToBookmarks = NSLocalizedString("add.link.to.bookmarks", value: "Add Link to Bookmarks", comment: "Context menu item")
    static let bookmarkPage = NSLocalizedString("bookmark.page", value: "Bookmark Page", comment: "Context menu item")
    static let searchWithDuckDuckGo = NSLocalizedString("search.with.DuckDuckGo", value: "Search with DuckDuckGo", comment: "Context menu item")

    static let plusButtonNewTabMenuItem = NSLocalizedString("menu.item.new.tab", value: "New Tab", comment: "Context menu item")

    static let findInPage = NSLocalizedString("find.in.page", value: "%1$d of %2$d", comment: "Find in page status (e.g. 1 of 99)")

    static let moreMenuItem = NSLocalizedString("sharing.more", value: "More…", comment: "Sharing Menu -> More…")
    static let findInPageMenuItem = NSLocalizedString("find.in.page.menu.item", value: "Find in Page…", comment: "Menu item title")
    static let shareMenuItem = NSLocalizedString("share.menu.item", value: "Share", comment: "Menu item title")
    static let shareViaQRCodeMenuItem = NSLocalizedString("share.menu.item.qr.code", value: "Create QR Code", comment: "Menu item title")
    static let printMenuItem = NSLocalizedString("print.menu.item", value: "Print…", comment: "Menu item title")
    static let newWindowMenuItem = NSLocalizedString("new.window.menu.item", value: "New Window", comment: "Menu item title")
    static let newBurnerWindowMenuItem = NSLocalizedString("new.burner.window.menu.item", value: "New Fire Window", comment: "Menu item title")
    static let deleteBrowsingDataMenuItem = NSLocalizedString("delete.browsing.data.menu.item", value: "Delete Browsing Data…", comment: "Menu item title")
    static let deleteHistoryAndBrowsingDataMenuItem = NSLocalizedString("delete.history.and.browsing.data.menu.item", value: "Delete History and Browsing Data…", comment: "Menu item title")

    static let fireDialogFireproofSites = NSLocalizedString("fire.dialog.fireproof.sites", value: "Fireproof sites won't be cleared", comment: "Category of domains in fire button dialog")
    static let fireDialogClearSites = NSLocalizedString("fire.dialog.clear.sites", value: "Selected sites will be cleared", comment: "Category of domains in fire button dialog")
    static let fireDialogDeletingData = NSLocalizedString("fire.dialog.deliting.data", value: "Deleting browsing data…", comment: "Text shown in dialog while removing browsing data")
    static let fireDialogDeletingDataFromThisTab = NSLocalizedString("fire.dialog.deleting.data.from.this.tab", value: "Deleting browsing data from this tab…", comment: "Text shown in dialog while removing browsing data of the current tab")
    static let fireDialogDeletingAllData = NSLocalizedString("fire.dialog.deleting.all.data", value: "Deleting all browsing data…", comment: "Text shown in dialog while removing all browsing data")
    static let fireInfoDialogTitle = NSLocalizedString("fire.info.dialog.title", value: "Leave No Trace", comment: "Title of the dialog that explains the Fire feature.")
    static let fireInfoDialogDescription = NSLocalizedString("fire.info.dialog.description", value: "Data, browsing history, and cookies can build up in your browser over time. Use the Fire Button to clear it all away.", comment: "Description in the dialog that explains the Fire feature.")
    static let fireDialogFireWindowTitle = NSLocalizedString("fire.dialog.fire-window.title", value: "Open New Fire Window", comment: "Title of the part of the dialog where the user can open a fire window.")
    static let fireDialogFireWindowDescription = NSLocalizedString("fire.dialog.fire-window.description", value: "An isolated window that doesn’t save any data", comment: "Explanation of what a fire window is.")
    public static func fireDialogCloseTabs(includeChats: Bool) -> String {
        if includeChats {
            return NSLocalizedString("fire.dialog.fire-window.close-tabs-chats", value: "Close Tabs and Clear Data and Chats", comment: "Title of the dialog where the user can close browser tabs and clear data and Duck.ai chat history.")
        } else {
            return NSLocalizedString("fire.dialog.fire-window.close-tabs", value: "Close Tabs and Clear Data", comment: "Title of the dialog where the user can close browser tabs and clear data.")
        }
    }
    static let fireDialogBurnWindowButton = NSLocalizedString("fire.dialog.close-burner-window", value: "Close and Burn This Window", comment: "Button that allows the user to close and burn the browser burner window")
    static let allData = NSLocalizedString("fire.all-sites", value: "All sites", comment: "Configuration option for fire button")
    static let currentTab = NSLocalizedString("fire.currentTab", value: "All sites visited in current tab", comment: "Configuration option for fire button")
    static let currentWindow = NSLocalizedString("fire.currentWindow", value: "All sites visited in current window", comment: "Configuration option for fire button")
    static let allDataDescription = NSLocalizedString("fire.all-data.description", value: "Clear all tabs and related site data", comment: "Description of the 'All Data' configuration option for the fire button")
    static let currentWindowDescription = NSLocalizedString("fire.current-window.description", value: "Clear current window and related site data", comment: "Description of the 'Current Window' configuration option for the fire button")
    static let selectSiteToClear = NSLocalizedString("fire.select-site-to-clear", value: "Select a site to clear its data.", comment: "Info label in the fire button popover")
    static func activeTabsInfo(tabs: Int, sites: Int, includeChats: Bool) -> String {
        let localized: String
        if includeChats {
            localized = NSLocalizedString("fire.active-tabs-and-chats-info",
                                          value: "Close active tabs (%d) and clear all browsing history and cookies (sites: %d), and clear Duck.ai chat history.",
                                          comment: "Info in the Fire Button popover")
        } else {
            localized = NSLocalizedString("fire.active-tabs-info",
                                          value: "Close active tabs (%d) and clear all browsing history and cookies (sites: %d).",
                                          comment: "Info in the Fire Button popover")
        }
        return String(format: localized, tabs, sites)
    }
    static func oneTabInfo(sites: Int) -> String {
        let localized = NSLocalizedString("fire.one-tab-info",
                                          value: "Close this tab and clear its browsing history and cookies (sites: %d).",
                                          comment: "Info in the Fire Button popover")
        return String(format: localized, sites)
    }
    static let fireDialogDetails = NSLocalizedString("fire.dialog.details", value: "Details", comment: "Button to show more details")
    static let fireDialogWindowWillClose = NSLocalizedString("fire.dialog.window-will-close", value: "Current window will close.", comment: "Warning label shown in an expanded view of the fire popover")
    static let fireDialogTabWillClose = NSLocalizedString("fire.dialog.tab-will-close", value: "Current tab will close.", comment: "Warning label shown in an expanded view of the fire popover")
    static let fireDialogPinnedTabWillReload = NSLocalizedString("fire.dialog.tab-will-reload", value: "Pinned tab will reload.", comment: "Warning label shown when a single pinned tab will reload after burning")
    static let fireDialogPinnedTabsWillReload = NSLocalizedString("fire.dialog.tabs-will-reload", value: "Pinned tabs will reload.", comment: "Warning label shown when multiple pinned tabs will reload after burning")
    static let fireDialogAllWindowsWillClose = NSLocalizedString("fire.dialog.all-windows-will-close", value: "All windows will close.", comment: "Warning label shown in an expanded view of the fire popover")

    // Fire Dialog – new concise segment labels and link row
    static let fireDialogTitle = NSLocalizedString("fire.dialog.title", value: "Delete Browsing Data", comment: "Title of the Fire dialog")
    static let fireDialogDuckAIOnboardingTitle = NSLocalizedString("fire.dialog.duck-ai-onboarding.title", value: "Delete Chat Data", comment: "Title of the dialog that deletes browsing data, opened from the browser's Fire Button. New users see this version after their first chat in Duck.ai, DuckDuckGo's private AI chat, and it offers to delete only their Duck.ai chats. \"Duck.ai\" is not part of this text.")
    static let fireDialogSegmentTab = NSLocalizedString("fire.dialog.segment.tab", value: "Tab", comment: "Segment label for Tab scope")
    static let fireDialogSegmentWindow = NSLocalizedString("fire.dialog.segment.window", value: "Window", comment: "Segment label for Window scope")
    static let fireDialogSegmentEverything = NSLocalizedString("fire.dialog.segment.everything", value: "Everything", comment: "Segment label for Everything scope")
    static let fireDialogManageIndividualSitesLink = NSLocalizedString("fire.dialog.manage.individual.sites", value: "Delete individual sites and history.", comment: "Link row text to manage per-site deletions")
    static let fireDialogMoreOptions = NSLocalizedString("fire.dialog.more.options", value: "More Options", comment: "Accessibility label for the toolbar button that reveals more Fire dialog options")
    static let fireDialogDeleteAndClose = NSLocalizedString("fire.dialog.delete.and.close", value: "Delete & Close", comment: "Caption for the Fire dialog action button for deleting data and closing tabs and windows")
    static let fireDialogMenuDeleteIndividualSites = NSLocalizedString("fire.dialog.menu.delete.individual.sites", value: "Delete Individual Sites", comment: "More Options menu item in the Fire dialog that opens the per-site data deletion view")
    static let fireDialogMenuDataDeletionSettings = NSLocalizedString("fire.dialog.menu.data.deletion.settings", value: "Data Deletion Settings…", comment: "More Options menu item in the Fire dialog that opens the Data Clearing settings pane")

    // MARK: - Simplified Fire Dialog
    static let fireDialogModeFromThisTab = NSLocalizedString("fire.dialog.mode.tab", value: "From this tab", comment: "Fire dialog mode for clearing data from current tab")
    static let fireDialogModeAllData = NSLocalizedString("fire.dialog.mode.all.data", value: "All data", comment: "Fire dialog mode for clearing all browsing data")
    static let fireDialogChooseWhatToDelete = NSLocalizedString("fire.dialog.choose.what.to.delete", value: "Choose what to delete", comment: "Fire dialog disclosure label that expands/collapses the data type toggles")
    static let fireDialogFireproofExplanation = NSLocalizedString("fire.dialog.fireproof.explanation", value: "Fireproof site data won’t be deleted", comment: "Footnote below the Fire dialog data type toggles, explaining that data belonging to Fireproof sites is kept")
    static let fireDialogAccessibilityDetailsExpanded = NSLocalizedString("fire.dialog.accessibility.details.expanded", value: "expanded", comment: "Accessiblity value - The fire dialog details are expanded")
    static let fireDialogAccessibilityDetailsCollapsed = NSLocalizedString("fire.dialog.accessibility.details.collapsed", value: "collapsed", comment: "Accessiblity value - The fire dialog details are collapsed")
    static let fireDialogAccessibilitySelected = NSLocalizedString("fire.dialog.accessibility.selected", value: "selected", comment: "Accessiblity value - The selected fire dialog mode")

    // MARK: - Fire dialog sites list sheet
    static let fireDialogSitesOverlayTitle = NSLocalizedString("fire.dialog.sites.overlay.title",
                                                               value: "Site Details",
                                                               comment: "Header of in-dialog overlay listing domains affected by deletion")
    static let fireDialogSitesOverlaySubtitle = NSLocalizedString("fire.dialog.sites.overlay.subtitle",
                                                                  value: "These sites will be deleted.",
                                                                  comment: "Subtitle above the list of domains in in-dialog overlay")

    // MARK: - Simplified Fire dialog sites list sheet
    static func fireDialogSitesOverlayTitle(_ count: Int) -> String {
        let template = NSLocalizedString(
            "fire.dialog.sites.overlay.title2",
            value: "**Cookies & other data from %#@sites@** will be deleted",
            comment: "Simplified Fire dialog's sites overlay title, stating the number of sites affected."
        )
        return String.localizedStringWithFormat(template, count)
    }

    // MARK: - Simplified Fire dialog chats list sheet
    static func fireDialogChatsOverlayTitle(_ count: Int) -> String {
        let template = NSLocalizedString(
            "fire.dialog.chats.overlay.title2",
            value: "**%#@chats@** will be deleted",
            comment: "Simplified Fire dialog's chats overlay title, stating the number of chats affected."
        )
        return String.localizedStringWithFormat(template, count)
    }

    // MARK: - Simplified Fire dialog history list sheet
    static func fireDialogHistoryOverlayTitle(_ count: Int) -> String {
        let template = NSLocalizedString(
            "fire.dialog.history.overlay.title",
            value: "**%#@items@** will be deleted",
            comment: "Simplified Fire dialog's history overlay title, stating the number of history items affected."
        )
        return String.localizedStringWithFormat(template, count)
    }
    static let fireDialogShowAllHistory = NSLocalizedString("fire.dialog.history.overlay.show.all.history",
                                                            value: "Show all history",
                                                            comment: "Link button shown below the (capped) history overlay list, opens the full History View.")

    // MARK: - Fire dialog single-entry contextual titles
    /// Title used when reusing the Fire dialog as a single entry point (from History, menu, etc.) with full-time range
    static let deleteBrowsingDataAll = NSLocalizedString("fire.dialog.single.title.all",
                                                         value: "Delete browsing data?",
                                                         comment: "Title asking user to confirm deleting browsing data (all time)")

    /// Title used for 'today' scope
    static let deleteBrowsingDataFromToday = NSLocalizedString("fire.dialog.single.title.today",
                                                               value: "Delete browsing data from today?",
                                                               comment: "Title asking user to confirm deleting browsing data from today")

    /// Title used for 'yesterday' scope
    static let deleteBrowsingDataFromYesterday = NSLocalizedString("fire.dialog.single.title.yesterday",
                                                                   value: "Delete browsing data from yesterday?",
                                                                   comment: "Title asking user to confirm deleting browsing data from yesterday")

    /// Title used for a specific date or formatted day string
    static func deleteBrowsingData(for formattedDateOrLabel: String) -> String {
        let localized = NSLocalizedString("fire.dialog.single.title.date",
                                          value: "Delete browsing data from %@?",
                                          comment: "Title asking user to confirm deleting browsing data from a specific date label (e.g., Monday, April 1)")
        return String(format: localized, formattedDateOrLabel)
    }

    /// Title used when deleting for a specific site/domain
    static func deleteBrowsingDataFromSite(_ domain: String) -> String {
        let localized = NSLocalizedString("fire.dialog.single.title.site",
                                          value: "Delete browsing data from %@?",
                                          comment: "Title asking user to confirm deleting browsing data from a specific site/domain")
        return String(format: localized, domain)
    }
    static let fireproofCookiesAndSiteDataExplanation = NSLocalizedString("burn.fireproofing.explanation.message", value: "Fireproof site cookies and data won’t be deleted.", comment: "Explanation of what Fireproofing site cookies and data means.")
    static let fireproofSite = NSLocalizedString("options.menu.fireproof-site", value: "Fireproof This Site", comment: "Context menu item")
    static let removeFireproofing = NSLocalizedString("options.menu.remove-fireproofing", value: "Remove Fireproofing", comment: "Context menu item")
    static let fireproof = NSLocalizedString("fireproof", value: "Fireproof", comment: "Fireproof button")

    static func domainIsFireproof(domain: String) -> String {
        let localized = NSLocalizedString("domain-is-fireproof", value: "%@ is now Fireproof", comment: "Domain fireproof status")
        return String(format: localized, domain)
    }

    static func fireproofConfirmationTitle(domain: String) -> String {
        let localized = NSLocalizedString("fireproof.confirmation.title",
                                          value: "Would you like to Fireproof %@?",
                                          comment: "Fireproof confirmation title")
        return String(format: localized, domain)
    }

    static let fireproofConfirmationMessage = NSLocalizedString("fireproof.confirmation.message",
                                                                value: "Fireproofing this site will keep you signed in after using the Fire Button.",
                                                                comment: "Fireproof confirmation message")
    static let webTrackingProtectionSettingsTitle = NSLocalizedString("web.tracking.protection.title", value: "Web Tracking Protection", comment: "Web tracking protection settings section title")
    public static let webTrackingProtectionSubtitle = NSLocalizedString("settings.web.tracking.protection.subtitle", value: "How We Protect You", comment: "The subtitle of the web tracking protection grid section")
    static let webTrackingProtectionExplenation = NSLocalizedString("web.tracking.protection.subtitle", value: "DuckDuckGo automatically blocks hidden trackers as you browse the web.", comment: "Privacy feature explanation in the browser settings")
    static let autoManageCookiePopupsTitle = NSLocalizedString("settings.cookie.auto-manage.title", value: "Reject optional cookies", comment: "Title for the auto-manage cookie pop-ups toggle in settings")
    static let autoManageCookiePopupsExplanation = NSLocalizedString("settings.cookie.auto-manage.explanation", value: "We’ll aim to reject as many cookies as possible for you, then close the pop-ups.", comment: "Explanation below the auto-manage cookie pop-ups toggle in settings")
    static let popUpsWithoutOptOutsTitle = NSLocalizedString("settings.cookie.popups-without-opt-outs.title", value: "Accept cookies that can’t be rejected", comment: "Title for the pop-ups without opt-outs toggle in settings")
    static let popUpsWithoutOptOutsExplanation = NSLocalizedString("settings.cookie.popups-without-opt-outs.explanation", value: "If there’s no reject option, we’ll save you a click, accept these cookies for you, and close the pop-ups.", comment: "Explanation below the pop-ups without opt-outs toggle in settings")
    static let autoconsentExplanation = NSLocalizedString("autoconsent.explanation", value: "DuckDuckGo can auto-manage cookie pop-ups to maximize privacy and minimize cookies before you even see them.", comment: "Autoconsent feature explanation in settings")
    static let privateSearchExplanation = NSLocalizedString("private.search.explenation", value: "DuckDuckGo Private Search is your default search engine, so you can search the web without being tracked.", comment: "feature explanation in settings")
    static let webTrackingProtectionExplanation = NSLocalizedString("web.tracking.protection.explanation", value: "DuckDuckGo automatically blocks hidden trackers as you browse the web.", comment: "feature explanation in settings")
    static let webTrackingProtectionUpdatedDescription = NSLocalizedString("web.tracking.protection.updated.description", value: "The DuckDuckGo browser provides tracking protections, which are always active.", comment: "Updated feature description in settings")
    static let webTrackingProtectionAlwaysOn = NSLocalizedString("Always On", comment: "Web tracking protection Always on title")

    // Tracking Protection Features
    static let trackingProtectionThirdPartyTrackersTitle = NSLocalizedString("tracking.protection.third.party.trackers.title", value: "Blocks 3rd-party trackers", comment: "Feature box title")
    static let trackingProtectionThirdPartyTrackersDescription = NSLocalizedString("tracking.protection.third.party.trackers.description", value: "Helps block 3rd-party cookies that track you from site to site by preventing 3rd-party trackers from loading in the first place.", comment: "Feature description")

    static let trackingProtectionTargetedAdsTitle = NSLocalizedString("tracking.protection.targeted.ads.title", value: "Blocks targeted ads", comment: "Feature box title")
    static let trackingProtectionTargetedAdsDescription = NSLocalizedString("tracking.protection.targeted.ads.description", value: "Blocks invasive trackers before they load, effectively eliminating ads that rely on tracking.", comment: "Feature description")

    static let trackingProtectionLinkTrackingTitle = NSLocalizedString("tracking.protection.link.tracking.title", value: "Blocks link tracking", comment: "Feature box title")
    static let trackingProtectionLinkTrackingDescription = NSLocalizedString("tracking.protection.link.tracking.description", value: "Removes tracking parameters in links to prevent 3rd parties from tracking your behavior across sites.", comment: "Feature box description")

    static let trackingProtectionFingerprintingTitle = NSLocalizedString("tracking.protection.fingerprinting.title", value: "Prevents fingerprint tracking", comment: "Feature box title")
    static let trackingProtectionFingerprintingDescription = NSLocalizedString("tracking.protection.fingerprinting.description", value: "Helps stop tracking companies from obtaining unique identifiers about your browser and device, which they use to follow you around the web.", comment: "Feature box description")

    static let trackingProtectionReferrerTitle = NSLocalizedString("tracking.protection.referrer.title", value: "Protects against referrer tracking", comment: "Feature box title")
    static let trackingProtectionReferrerDescription = NSLocalizedString("tracking.protection.referrer.description", value: "Helps block companies from identifying the last website you visited.", comment: "Feature box description")

    static let trackingProtectionFirstPartyCookiesTitle = NSLocalizedString("tracking.protection.first.party.cookies.title", value: "Expires 1st-party cookies", comment: "Feature box title")
    static let trackingProtectionFirstPartyCookiesDescription = NSLocalizedString("tracking.protection.first.party.cookies.description", value: "Automatically expires 1st-party cookies after 30 days, ensuring sites can't track you indefinitely when you're logged out.", comment: "Feature box description")

    static let trackingProtectionCNAMECloakingTitle = NSLocalizedString("tracking.protection.cname.cloaking.title", value: "Protects against DNS CNAME cloaking", comment: "Feature box title")
    static let trackingProtectionCNAMECloakingDescription = NSLocalizedString("tracking.protection.cname.cloaking.description", value: "Helps block 3rd-party trackers that try to disguise themselves within a website using DNS.", comment: "Feature box description")

    static let trackingProtectionGoogleAMPTitle = NSLocalizedString("tracking.protection.google.amp.title", value: "Blocks Google's AMP Tracking", comment: "Feature box title")
    static let trackingProtectionGoogleAMPDescription = NSLocalizedString("tracking.protection.google.amp.description", value: "Replaces Google AMP links with the original publisher's site.", comment: "Feature box description")

    static let trackingProtectionGoogleSignInTitle = NSLocalizedString("tracking.protection.google.sign.in.title", value: "Blocks Google's sign-in pop-ups", comment: "Feature box title")
    static let trackingProtectionGoogleSignInDescription = NSLocalizedString("tracking.protection.google.sign.in.description", value: "Blocks Google sign-in pop-ups on sites Google doesn't own.", comment: "Feature box description")

    static let trackingProtectionFacebookTitle = NSLocalizedString("tracking.protection.facebook.title", value: "Facebook tracking protection", comment: "Feature box title")
    static let trackingProtectionFacebookDescription = NSLocalizedString("tracking.protection.facebook.description", value: "Disables tracking for Facebook content like Facebook comment widgets on non-Facebook sites.", comment: "Feature box description")

    static let emailProtectionExplanation = NSLocalizedString("email.protection.explanation", value: "Block email trackers and hide your address without switching your email provider.", comment: "Email protection feature explanation in settings. The feature blocks email trackers and hides original email address.")

    // Misc
    static let aiChatShowInSearchBoxOnNewTabPageBarToggle = NSLocalizedString("duckai.show-in-search-box-on-new-tab-page.toggle", value: "Show in search box on New Tab Page", comment: "A checkbox to control AI Chat shortcut visibility in a search box on the New Tab Page")
    static let aiChatShowOnNewTabPageSearchBoxToggle = NSLocalizedString("duckai.show-on-new-tab-page-search-box.toggle", value: "Show Duck.ai option on New Tab Page search box", comment: "A checkbox to control AI Chat shortcut visibility on the New Tab Page search box")
    static let aiChatShowInAddressBarToggle = NSLocalizedString("duckai.show-in-address-bar.toggle", value: "Show Duck.ai shortcut in the address bar", comment: "Show AI Chat in the address bar")
    static let aiChatShowInApplicationMenuToggle = NSLocalizedString("duckai.show-in-application-menu.toggle-setting", value: "Show Duck.ai shortcuts in menus", comment: "Show Duck.ai in application menus")
    static let aiChatOpenInSidebarToggle = NSLocalizedString("duckai.open-in-sidebar.toggle-setting", value: "Open Duck.ai in the sidebar", comment: "Settings option to open Duck.ai in the sidebar")
    static let aiChatOpenSidebarWhenViewingWebsitesToggle = NSLocalizedString("duckai.open-sidebar-when-viewing-websites.toggle-setting", value: "Toggle Duck.ai in sidebar when viewing websites", comment: "Settings option to toggle Duck.ai in sidebar when viewing websites")
    static let aiChatAutomaticallySendPageContentToggle = NSLocalizedString("duckai.automatically-send-page-content.toggle-setting", value: "Automatically send page content to the sidebar", comment: "Settings option to automatically send page content to the sidebar")
    static let aiChatAutomaticallySendPageContentWhenNavigatingToggle = NSLocalizedString("duckai.automatically-send-page-content-when-navigating.toggle-setting", value: "Automatically send page content to the sidebar when navigating", comment: "Settings option to automatically send page content to the sidebar when navigating (shown when the Ask Duck.ai menu button is enabled, to distinguish from the explicit Ask About Page action)")
    static let aiChatPreferencesCaption = NSLocalizedString("ai-features.preferences.caption", value: "DuckDuckGo AI features are private and optional. Your data is not used to train AI.", comment: "Ai Chat preferences explanation")
    static let aiChatPreferencesLearnMoreButton = NSLocalizedString("ai-chat.preferences.learn-more", value: "Learn More", comment: "AI Chat preferences button to learn more about it")

    // Prompt Bar (Settings → AI Features)
    static let promptBarKeyboardShortcutToggle = NSLocalizedString("duckai.prompt-bar.keyboard-shortcut.toggle", value: "Open Duck.ai floating window with a keyboard shortcut", comment: "Checkbox in Settings → AI Features that enables the system-wide Duck.ai keyboard shortcut")
    static let promptBarMenuBarIconToggle = NSLocalizedString("duckai.prompt-bar.menu-bar-icon.toggle", value: "Show Duck.ai shortcut in menu bar", comment: "Checkbox in Settings → AI Features that shows the Duck.ai icon in the macOS menu bar")
    static let promptBarShortcutRecordingPlaceholder = NSLocalizedString("duckai.prompt-bar.shortcut.recording-placeholder", value: "Type shortcut", comment: "Placeholder shown in the shortcut recorder control while it waits for a key combination")
    static let promptBarShortcutRecordingCancelHint = NSLocalizedString("duckai.prompt-bar.shortcut.recording-cancel-hint", value: "Press **Esc** to cancel", comment: "Hint under the shortcut recorder while recording. 'Esc' is the Escape key; the surrounding asterisks render it bold and must be kept")
    static let promptBarShortcutResetToDefault = NSLocalizedString("duckai.prompt-bar.shortcut.reset-to-default", value: "Reset to default", comment: "Button that reverts the Duck.ai keyboard shortcut to the default combination")
    static func promptBarShortcutReservedError(shortcut: String, ownerName: String) -> String {
        let localized = NSLocalizedString("duckai.prompt-bar.shortcut.reserved-error",
                                          value: "“%1$@” is already used by %2$@. Try a different combination.",
                                          comment: "Error shown when a recorded keyboard shortcut is reserved by the system. %1$@ is the shortcut (e.g. ⌘Space), %2$@ is the feature using it (e.g. Spotlight)")
        return String(format: localized, shortcut, ownerName)
    }
    static let promptBarShortcutSpaceKey = NSLocalizedString("duckai.prompt-bar.shortcut.space-key", value: "Space", comment: "Display name of the Space bar key shown in the keyboard shortcut recorder")
    static let duckAiLauncherPromoMessage = NSLocalizedString("duckai.launcher-promo.message", value: "Chat privately from anywhere", comment: "Emphasized title of the Duck.ai launcher promo (New Tab Page and address bar) inviting the user to turn on the Duck.ai launcher")
    static let duckAiLauncherPromoAddToMenuBar = NSLocalizedString("duckai.launcher-promo.add-to-menu-bar", value: "Show Duck.ai in the menu bar", comment: "Text after the title of the Duck.ai launcher promo (New Tab Page and address bar), shown while the Duck.ai menu bar icon is off")
    static let duckAiLauncherPromoAddKeyboardShortcut = NSLocalizedString("duckai.launcher-promo.add-keyboard-shortcut", value: "Add Duck.ai keyboard shortcut", comment: "Text after the title of the Duck.ai launcher promo (New Tab Page and address bar), shown while the Duck.ai menu bar icon is on but its keyboard shortcut is off")
    static let duckAiLauncherIntroductionFormat = NSLocalizedString("duckai.launcher-promo.introduction", value: "Now you can access Duck.ai by pressing %1$@. You can change the shortcut in %2$@.", comment: "Message in the Duck.ai floating prompt bar right after the launcher promo's Try Now opened it. %1$@ is the keyboard shortcut, e.g. ⌥Space; %2$@ is a link reading Settings")
    static let duckAiLauncherIntroductionSettings = NSLocalizedString("duckai.launcher-promo.introduction.settings", value: "Settings", comment: "Link in the Duck.ai prompt bar launcher message that opens Duck.ai Settings")
    static let aiChatDefaultModelNudgeFormat = NSLocalizedString("aichat.default-model-nudge.format", value: "You can change your default model for all new chats in %@.", comment: "Message under the Duck.ai input after the user picked a model other than the default twice. %@ is a link reading Settings that opens Duck.ai Settings at the default model picker; keep the placeholder and position it naturally in the sentence.")
    static let aiChatDefaultModelNudgeSettingsLink = NSLocalizedString("aichat.default-model-nudge.settings", value: "Settings", comment: "Link inserted into the %@ placeholder in aichat.default-model-nudge.format. Opens Duck.ai Settings at the default model picker.")
    static let duckAiLauncherPromoTryNow = NSLocalizedString("duckai.launcher-promo.try-now", value: "Try Now", comment: "Button in the Duck.ai launcher promo (New Tab Page and address bar) that turns the launcher on")

    // Local page summaries: the pop-up Duck.ai shows before using an on-device AI
    static let localModelPromptTitle = NSLocalizedString("duckai.local-model.prompt.title", value: "Duck.ai wants to use %@ for added privacy.", comment: "Title of the pop-up that asks whether Duck.ai may use an on-device AI for page summaries. %@ is a badge reading On-Device AI")
    static let localModelPromptChip = NSLocalizedString("duckai.local-model.prompt.chip", value: "On-Device AI", comment: "Badge in the title of the pop-up that asks whether Duck.ai may use an on-device AI for page summaries")
    static let localModelPromptMessage = NSLocalizedString("duckai.local-model.prompt.message", value: "Uses %@ for certain tasks like page summaries. Chat is stored on your device and reduces Duck.ai plan usage.", comment: "Explanation in the pop-up that asks whether Duck.ai may use an on-device AI. %@ is the AI's name, such as Apple Intelligence or Granite 4.0 1B. 'Duck.ai plan usage' is the user's Duck.ai usage allowance")
    static let localModelInstallPromptFutureUse = NSLocalizedString("duckai.local-model-install.prompt.future-use", value: "Once installed, the on-device AI will be used for future page summaries.", comment: "Second paragraph of the pop-up that offers to download an on-device AI for Duck.ai page summaries")
    static let localModelAccessNoThanks = NSLocalizedString("duckai.local-model-access.no-thanks", value: "No Thanks", comment: "Button in the local model pop-up that declines, so Duck.ai summarizes the page with a cloud model")
    static let localModelConnect = NSLocalizedString("duckai.local-model-access.connect", value: "Connect", comment: "Button that lets Duck.ai use Apple Intelligence on the device for page summaries")
    static let localModelInstallButton = NSLocalizedString("duckai.local-model-install.install", value: "Install %@", comment: "Button that downloads the on-device model for Duck.ai page summaries. %@ is the download size, such as 975 MB")

    // Local page summaries: Settings > AI Features
    static let localModelDisconnect = NSLocalizedString("duckai.local-model-access.disconnect", value: "Disconnect", comment: "Button in Settings > AI Features that stops Duck.ai from using Apple Intelligence")
    static let localModelConnectConfirmationTitle = NSLocalizedString("duckai.settings.local-model-access.connect-confirmation.title", value: "Connect Apple Intelligence?", comment: "Title of the alert shown when the user connects Apple Intelligence to Duck.ai in Settings")
    static let localModelConnectConfirmationMessage = NSLocalizedString("duckai.settings.local-model-access.turn-on-confirmation.message", value: "Duck.ai will use Apple Intelligence on this Mac for page summaries. Pages are processed on your Mac, nothing is sent to a cloud model, and it uses less of your Duck.ai plan.", comment: "Message of the alert shown when the user turns on Apple Intelligence for Duck.ai in Settings")
    static let localModelSettingsSectionTitle = NSLocalizedString("duckai.settings.local-model.section.title", value: "On-Device AIs", comment: "Title of the section in Settings > AI Features for on-device AIs that Duck.ai uses for page summaries")
    static let localModelSettingsSectionCaption = NSLocalizedString("duckai.settings.local-model.section.caption", value: "On-device AIs help analyze page content privately and reduce Duck.ai plan usage.", comment: "Explanation under the On-Device AIs title in Settings > AI Features. 'Duck.ai plan usage' is the user's Duck.ai usage allowance")
    static let localModelSettingsSystemAITitle = NSLocalizedString("duckai.settings.local-model.system-ai.title", value: "System AI", comment: "Name of the row for Apple Intelligence in the On-Device AIs section of Settings > AI Features")
    static let localModelSettingsLocalAITitle = NSLocalizedString("duckai.settings.local-model.local-ai.title", value: "Local AI", comment: "Name of the row for the downloadable on-device AI in the On-Device AIs section of Settings > AI Features, on Macs without Apple Intelligence")
    static let localModelSettingsAvailable = NSLocalizedString("duckai.settings.local-model.available", value: "(Available)", comment: "Next to System AI in Settings > AI Features: Apple Intelligence can be used but Duck.ai isn't using it yet")
    static let localModelSettingsActive = NSLocalizedString("duckai.settings.local-model.active", value: "(Active)", comment: "Next to System AI in Settings > AI Features: Duck.ai uses Apple Intelligence for page summaries")
    static let localModelSettingsModelCaption = NSLocalizedString("duckai.settings.local-model.model.caption", value: "Uses %@ for tasks like page summaries.", comment: "Caption under an on-device AI in Settings > AI Features. %@ is the AI's name, such as Apple Intelligence or Granite 4.0 1B")
    static let localModelSettingsSizeFormat = NSLocalizedString("duckai.settings.local-model.size", value: "(%@)", comment: "The on-device model's download size next to its name in Settings > AI Features, such as (975 MB)")
    static let localModelSettingsProgressFormat = NSLocalizedString("duckai.settings.local-model.progress", value: "(%1$@/%2$@)", comment: "Download progress next to the on-device model's name in Settings > AI Features. %1$@ is how much has downloaded and %2$@ the total, such as (400 MB/975 MB)")
    static let localModelSettingsInstall = NSLocalizedString("duckai.settings.local-model.install", value: "Install", comment: "Button in Settings > AI Features that downloads the on-device model for Duck.ai page summaries")
    static let localModelSettingsUninstall = NSLocalizedString("duckai.settings.local-model.uninstall", value: "Uninstall", comment: "Button in Settings > AI Features that deletes the downloaded on-device model")
    static let localModelSettingsCancelDownload = NSLocalizedString("duckai.settings.local-model.cancel-download", value: "Cancel Download", comment: "Accessibility label of the button in Settings > AI Features that stops downloading the on-device model")
    static let localModelSettingsDownloadFailed = NSLocalizedString("duckai.settings.local-model.download-failed", value: "Couldn't download the model. Check your connection and try again.", comment: "Shown in Settings > AI Features when downloading the on-device model failed")
    static let localModelSettingsDiskFull = NSLocalizedString("duckai.settings.local-model.disk-full", value: "There isn't enough space on your Mac for the model.", comment: "Shown in Settings > AI Features when there isn't enough disk space to download the on-device model")
    static let localModelSettingsTryAgain = NSLocalizedString("duckai.settings.local-model.try-again", value: "Try Again", comment: "Button in Settings > AI Features that retries downloading the on-device model")

    // Duck.ai main menu
    static let aiChatMenuOpenDuckAI = NSLocalizedString("duckai.menu.open-duck-ai", value: "Open Duck.ai", comment: "Duck.ai menu item to open Duck.ai")
    static let aiChatMenuNewChat = NSLocalizedString("duckai.menu.new-chat", value: "New Chat", comment: "Duck.ai menu item to start a new chat")
    static let aiChatMenuAskAboutPage = NSLocalizedString("duckai.menu.ask-about-page", value: "Ask About Page", comment: "Duck.ai menu item to open the sidebar and attach the current page's content")
    static let aiChatMenuTranslateAndSummarize = NSLocalizedString("duckai.menu.translate-and-summarize", value: "Translate", comment: "Duck.ai menu item shown on a page in another language. It opens the sidebar with the page attached and asks Duck.ai to translate and summarize it")
    static let aiChatMenuOpenSidebar = NSLocalizedString("duckai.menu.open-sidebar", value: "Open Sidebar", comment: "Duck.ai menu item to open the sidebar when the current page's content can't be attached (e.g. the new tab page)")
    static let aiChatMenuCloseSidebar = NSLocalizedString("duckai.menu.close-sidebar", value: "Close Sidebar", comment: "Duck.ai menu item to close the sidebar (or detached window) when a chat is already open")
    static let aiChatMenuNewVoiceChat = NSLocalizedString("duckai.menu.new-voice-chat", value: "New Voice Chat", comment: "Duck.ai main menu item to start a new voice chat")
    static let aiChatMenuNewImageChat = NSLocalizedString("duckai.menu.new-image-chat", value: "New Image Chat", comment: "Duck.ai main menu item to start a new image chat")
    static let aiChatMenuRecentChats = NSLocalizedString("duckai.menu.recent-chats", value: "Recent Chats", comment: "Duck.ai main menu section label for recent chat history")
    static let aiChatMenuViewAllChats = NSLocalizedString("duckai.menu.view-all-chats", value: "View All Chats...", comment: "Duck.ai menu item shown when there are more chats than displayed, opens Duck.ai to view all chats")
    static let aiChatMenuImportChats = NSLocalizedString("duckai.menu.import-chats", value: "Import Chats…", comment: "Duck.ai menu item that opens Duck.ai's import of chats from other AI assistants")
    static let aiChatMenuDeleteAllChats = NSLocalizedString("duckai.menu.delete-all-chats", value: "Delete All Chats...", comment: "Duck.ai main menu item to delete all chat history")
    static let aiChatMenuDeleteAllChatsDialogTitle = NSLocalizedString("duckai.menu.delete-all-chats.dialog-title", value: "Delete Chats", comment: "Title of the custom delete dialog when there are 2 or fewer chats to delete")
    static let aiChatMenuDeleteAllChatsAlertMessage = NSLocalizedString("duckai.menu.delete-all-chats.alert-message", value: "This will permanently delete all your Duck.ai chats.", comment: "Message body of the confirmation dialog before deleting all Duck.ai chats")
    static let aiChatMenuDeleteAllChatsConfirmButton = NSLocalizedString("duckai.menu.delete-all-chats.confirm-button", value: "Delete Chats", comment: "Confirm button in the Delete All Duck.ai Chats alert")

    static let actionChats = NSLocalizedString("action.title.chats", value: "Chats", comment: "Open Duck.ai chat history from the tab-bar menu")
    static let aiChatAddressBarTrustedIndicator = NSLocalizedString("aichat.address-bar.trusted-indicator", value: "Duck.ai", comment: "Label for the AI Chat displayed in the address bar")

    static let aiChatSummarize = NSLocalizedString("duckai.summarize.context-menu-action", value: "Summarize with Duck.ai", comment: "Context menu option that triggers Duck.ai-assisted summarization of selected text")
    static let aiChatTranslate = NSLocalizedString("duckai.translate.context-menu-action", value: "Translate with Duck.ai", comment: "Context menu option that triggers Duck.ai-assisted translation of selected text")
    static let aiChatAttachSelection = NSLocalizedString("duckai.attach-selection.context-menu-action", value: "Ask Duck.ai About Selected Content", comment: "Context menu option that attaches the selected text to Duck.ai as page context")
    static let aiChatTextSelection = NSLocalizedString("duckai.text-selection.context-title", value: "Text selection", comment: "Generic title shown on the Duck.ai sidebar attachment chip when the attached content is a user text selection rather than a full web page")

    static let aiChatOpenNewTabButton = NSLocalizedString("aichat.address-bar.open-new-tab-button", value: "Open new Duck.ai tab", comment: "Button to open Duck.ai in a new tab")
    static let aiChatToggleSidebarButton = NSLocalizedString("aichat.address-bar.toggle-sidebar-button", value: "Toggle Duck.ai Sidebar", comment: "Button to toggle Duck.ai sidebar")
    static let aiChatOpenSidebarButton = NSLocalizedString("aichat.address-bar.open-sidebar-button", value: "Open Duck.ai sidebar", comment: "Button to open Duck.ai sidebar")
    static let aiChatCloseSidebarButton = NSLocalizedString("aichat.address-bar.close-sidebar-button", value: "Close Duck.ai sidebar", comment: "Button to close Duck.ai sidebar")
    static let aiChatShowButton = NSLocalizedString("aichat.address-bar.show-button", value: "Show Duck.ai", comment: "Button to bring detached Duck.ai window to front")
    static let aiChatChromeHideDuckAIButton = NSLocalizedString("aichat.chrome.hide-duckai-button", value: "Hide Duck.ai Shortcut", comment: "Context menu item to hide the Duck.ai title button in the tab bar")
    static let aiChatChromeShowDuckAIButton = NSLocalizedString("aichat.chrome.show-duckai-button", value: "Show Duck.ai Shortcut", comment: "Context menu item to show the Duck.ai title button in the tab bar")
    static let aiChatChromeHideAskDuckAIButton = NSLocalizedString("aichat.chrome.hide-ask-duckai-button", value: "Hide Ask Duck.ai Button", comment: "Context menu item to hide the Ask Duck.ai menu button in the tab bar")
    static let aiChatChromeShowAskDuckAIButton = NSLocalizedString("aichat.chrome.show-ask-duckai-button", value: "Show Ask Duck.ai Button", comment: "Context menu item to show the Ask Duck.ai menu button in the tab bar")
    static let aiChatChromeHideSidebarButton = NSLocalizedString("aichat.chrome.hide-sidebar-button", value: "Hide Sidebar Button", comment: "Context menu item to hide the Duck.ai sidebar toggle button in the tab bar")
    static let aiChatChromeShowSidebarButton = NSLocalizedString("aichat.chrome.show-sidebar-button", value: "Show Sidebar Button", comment: "Context menu item to show the Duck.ai sidebar toggle button in the tab bar")
    static let aiChatShowSidebar = NSLocalizedString("aichat.view.show-sidebar", value: "Show Duck.ai Sidebar", comment: "View menu item to open the Duck.ai sidebar")
    static let aiChatHideSidebar = NSLocalizedString("aichat.view.hide-sidebar", value: "Hide Duck.ai Sidebar", comment: "View menu item to close the Duck.ai sidebar")
    static let aiChatChromeOpenAISettings = NSLocalizedString("aichat.chrome.open-ai-settings", value: "AI Settings", comment: "Context menu item to open AI Features settings pane")

    // Duck.ai selection toolbar
    static let selectionToolbarLabel = NSLocalizedString("aichat.selection-toolbar.label", value: "Duck.ai actions", comment: "Accessible name of the toolbar that appears above text the user selects on a web page")
    static let selectionToolbarAsk = NSLocalizedString("aichat.selection-toolbar.ask", value: "Ask Duck.ai…", comment: "Button on the Duck.ai toolbar over text the user selected on a web page: opens Duck.ai in the sidebar with the selected text attached, so the user can type a question about it")
    static let selectionToolbarMore = NSLocalizedString("aichat.selection-toolbar.more", value: "More Duck.ai actions", comment: "Tooltip and accessible name of the Duck.ai toolbar's '…' button on selected text, which opens a menu of further actions and options")
    static let selectionToolbarSent = NSLocalizedString("aichat.selection-toolbar.sent", value: "Sent to Duck.ai", comment: "Brief confirmation shown in the Duck.ai toolbar on selected text after an action has been sent to the Duck.ai sidebar")
    static let selectionToolbarHideTools = NSLocalizedString("aichat.selection-toolbar.hide-tools", value: "Hide selection tools", comment: "Menu item in the Duck.ai toolbar on selected text. Turns the toolbar off on every page until it is turned back on in AI Settings")
    static let selectionToolbarOpenAISettings = NSLocalizedString("aichat.selection-toolbar.open-ai-settings", value: "Open AI Settings", comment: "Menu item in the Duck.ai toolbar on selected text, which opens the AI Features settings pane")
    static let aiChatAddressBarHideButton = NSLocalizedString("aichat.address-bar.hide-button", value: "Hide Duck.ai Shortcut", comment: "Button to hide duck.ai shortcut in address bar")
    static let aiChatAddressBarHideToggle = NSLocalizedString("aichat.address-bar.hide-toggle", value: "Hide Duck.ai Toggle", comment: "Button to hide duck.ai toggle in address bar")
    static let aiChatOpenSettingsButton = NSLocalizedString("aichat.address-bar.open-settings-button", value: "AI Settings", comment: "Button to open AI settings")
    static let askAIChatButtonTitle = NSLocalizedString("aichat.address-bar.ask-button.title", value: "Ask Duck.ai", comment: "Title for button to ask Duck.ai")

    static let searchAssistSettings = NSLocalizedString("duckai.search-assist-settings", value: "Search Assist Settings", comment: "The section name in preferences for Search Assist Settings")
    static let searchAssistSettingsDescription = NSLocalizedString("duckai.search-assist-settings.description", value: "Choose how often you want AI-Assisted answers to appear in your searches", comment: "Description of the section in Settings")
    static let hideAIGeneratedImagesSettings = NSLocalizedString("duckai.hide-ai-generated-images-settings", value: "Hide AI-Generated Images", comment: "The section name in preferences for Hide AI-Generated Images Settings")
    static let hideAIGeneratedImagesSettingsDescription = NSLocalizedString("duckai.hide-ai-generated-images-settings.description", value: "Filters out known AI spam sites from image search results.", comment: "Footnote for the Hide AI-Generated Images setting; a separate Learn More button links to the help page")
    static let searchAssistNever = NSLocalizedString("duckai.search-assist.never", value: "Never", comment: "Search Assist frequency option: never show AI-assisted answers")
    static let searchAssistOnDemand = NSLocalizedString("duckai.search-assist.on-demand", value: "On demand", comment: "Search Assist frequency option: show AI-assisted answers on demand")
    static let searchAssistSometimes = NSLocalizedString("duckai.search-assist.sometimes", value: "Sometimes", comment: "Search Assist frequency option: sometimes show AI-assisted answers")
    static let searchAssistOften = NSLocalizedString("duckai.search-assist.often", value: "Often", comment: "Search Assist frequency option: often show AI-assisted answers")
    static let hideAIGeneratedImagesOn = NSLocalizedString("duckai.hide-ai-generated-images.on", value: "On", comment: "Hide AI-Generated Images option: on (images hidden)")
    static let hideAIGeneratedImagesOff = NSLocalizedString("duckai.hide-ai-generated-images.off", value: "Off", comment: "Hide AI-Generated Images option: off (images shown)")
    static let aiChatEnabledOn = NSLocalizedString("duckai.enabled.on", value: "On", comment: "Duck.ai dropdown option: on (Duck.ai enabled)")
    static let aiChatEnabledOff = NSLocalizedString("duckai.enabled.off", value: "Off", comment: "Duck.ai dropdown option: off (Duck.ai disabled)")
    static let aiFeaturesDisableAllButton = NSLocalizedString("duckai.ai-features.disable-all.button", value: "Use DuckDuckGo Without AI", comment: "Button that turns off all AI features")
    static let aiFeaturesDisableAllFooter = NSLocalizedString("duckai.ai-features.disable-all.footer", value: "Disables Duck.ai, hides AI-assisted answers in search, and filters known AI spam sites in image search results.", comment: "Footer text below the Disable AI Features button")
    static let aiFeaturesDisableAllFooterDisabled = NSLocalizedString("duckai.ai-features.disable-all.footer.disabled", value: "AI is currently disabled in the Browser so you’ll no longer see AI-assisted answers and see fewer AI-generated images in image search results.", comment: "Footer text shown once all AI features are already disabled")
    static let duckAiSettingsLink = NSLocalizedString("duckai.duckai-settings.link", value: "Open Duck.ai Settings", comment: "Button to open the Duck.ai Settings in a new tab from Settings → AI Features")
    static let aiChatSidebarTitle = NSLocalizedString("aichat.sidebar.title", value: "Duck.ai", comment: "Title for the Duck.ai sidebar")
    static let aiChatSidebarExpandButtonTooltip = NSLocalizedString("aichat.sidebar.expand-button.tooltip", value: "Expand", comment: "Tooltip for button to open duck.ai chat from sidebar in a full tab")
    static let aiChatSidebarDetachButtonTooltip = NSLocalizedString("aichat.sidebar.detach-button.tooltip", value: "Move to separate window", comment: "Tooltip for button to detach the duck.ai sidebar into a floating window")
    static let aiChatSidebarAttachButtonTooltip = NSLocalizedString("aichat.sidebar.attach-button.tooltip", value: "Move to sidebar", comment: "Tooltip for button to dock the floating duck.ai window back into the sidebar")
    static let aiChatSidebarCloseButtonTooltip = NSLocalizedString("aichat.sidebar.close-button.tooltip", value: "Close", comment: "Tooltip for button to close the sidebar with the duck.ai chat")
    static let aiChatSidebarTitleButtonTooltip = NSLocalizedString("aichat.sidebar.title-button.tooltip", value: "Show tab", comment: "Tooltip for the title button in the floating duck.ai window that brings the associated tab to front")
    static let aiChatFloatingCloseWarningTitle = NSLocalizedString("aichat.floating.close-warning.title", value: "Close tab and Duck.ai chat", comment: "Title shown in popover warning when closing a tab that has detached Duck.ai window.")
    static let aiChatFloatingCloseWarningSubtitle = NSLocalizedString("aichat.floating.close-warning.subtitle", value: "This will also close the detached sidebar.", comment: "Subtitle shown in popover warning when closing a tab that has detached Duck.ai window.")
    static let aiChatFloatingCloseConfirmationAction = NSLocalizedString("aichat.floating.close-confirmation.action", value: "Hold or press again to close tab and Duck.ai chat", comment: "Action text shown in Cmd+W confirmation overlay when closing a tab that has detached Duck.ai window.")
    static let aiChatSearchTheWebTooltip = NSLocalizedString("aichat.search-privately.tooltip", value: "Search Privately", comment: "Tooltip for the search the web segment in the toggle control")
    static let aiChatChatWithAITooltip = NSLocalizedString("aichat.ask-privately.tooltip", value: "Ask privately", comment: "Tooltip for the chat with AI segment in the toggle control")
    static let aiChatToggleSearchLabel = NSLocalizedString("aichat.toggle.search.label", value: "Search", comment: "Label for the search segment in the address bar toggle control")
    static let aiChatToggleAskLabel = NSLocalizedString("aichat.toggle.ask.label", value: "Duck.ai", comment: "Label for the ask AI segment in the address bar toggle control")


    static let aiChatSendButtonTooltip = NSLocalizedString("aichat.send-button.tooltip", value: "Send", comment: "Tooltip for the send button in AI chat omnibar")
    static let aiChatVoiceChatButtonTooltip = NSLocalizedString("aichat.voice-chat-button.tooltip", value: "Start a voice chat", comment: "Tooltip for the voice chat button shown in the AI chat omnibar when the input is empty")
    static let aiChatSearchToggleButtonTooltip = NSLocalizedString("aichat.search-toggle-button.tooltip", value: "Search the web", comment: "Tooltip for the search toggle button in AI chat omnibar")
    static let aiChatImageUploadButtonTooltip = NSLocalizedString("aichat.image-upload-button.tooltip", value: "Add image", comment: "Tooltip for the image upload button in AI chat omnibar")
    static let aiChatAttachMenuImageOrFile = NSLocalizedString("aichat.attach-menu.image-or-file", value: "Add Images or PDFs", comment: "Top-level item in the AI chat omnibar add-attachment menu that opens the image and file picker. PDF is the only file format the menu currently accepts on the file side, so the copy names it explicitly rather than the more abstract 'file'.")
    static let aiChatAttachMenuTabsHeader = NSLocalizedString("aichat.attach-menu.tabs-header", value: "Tabs", comment: "Section header inside the AI chat omnibar add-attachment menu listing the user's currently open browser tabs")
    static let aiChatAttachMenuRecentTabsHeader = NSLocalizedString("aichat.attach-menu.recent-tabs-header", value: "Recent Tabs", comment: "Section header inside the AI chat omnibar add-attachment menu listing the user's currently open browser tabs")
    static let aiChatAttachMenuNoOpenTabs = NSLocalizedString("aichat.attach-menu.no-open-tabs", value: "No page content available", comment: "Placeholder shown inside the AI chat add-tabs modal when none of the user's open tabs can be attached (e.g. all are filtered out as NTP / duck.ai / DDG homepage). Phrased as 'no page content' rather than 'no open tabs' because tabs may be open but their content isn't attachable.")
    static let aiChatAttachMenuAttachTabs = NSLocalizedString("aichat.attach-menu.attach-tabs", value: "Add Tabs", comment: "Item in the AI chat omnibar add-attachment menu that opens a modal for selecting multiple open tabs to attach")
    // Duck.ai screenshots
    static let aiChatAddScreenshot = NSLocalizedString("aichat.attach-menu.add-screenshot", value: "Add Screenshot", comment: "Submenu in the Duck.ai omnibar add-attachment menu that captures a screenshot and attaches it")
    static let aiChatScreenshotDragToSelect = NSLocalizedString("aichat.attach-menu.screenshot.drag-to-select", value: "Drag to Select", comment: "Add Screenshot submenu item: drag a rectangle on the screen to capture it")
    static let aiChatScreenshotSelectWindowOrDisplay = NSLocalizedString("aichat.attach-menu.screenshot.select-window-or-display", value: "Select Window or Display", comment: "Add Screenshot submenu item: pick a window or a display to capture")
    static let aiChatScreenshotAttachmentName = NSLocalizedString("aichat.attachments.screenshot-name", value: "Screenshot", comment: "Name of an image attachment captured with Add Screenshot")
    static let aiChatPastedImageAttachmentName = NSLocalizedString("aichat.attachments.pasted-image-name", value: "Pasted Image", comment: "Name of an image attachment pasted into the Duck.ai prompt")
    static let aiChatScreenshotCaptureFailed = NSLocalizedString("aichat.attachments.screenshot-failed", value: "Couldn't capture screenshot", comment: "Error shown under the Duck.ai prompt when a screenshot capture fails")
    static let aiChatScreenshotPickerSelectWindow = NSLocalizedString("aichat.screenshot.picker.select-window", value: "Select Window", comment: "Title of the Duck.ai screenshot picker while it shows open windows")
    static let aiChatScreenshotPickerSelectDisplay = NSLocalizedString("aichat.screenshot.picker.select-display", value: "Select Display", comment: "Title of the Duck.ai screenshot picker while it shows displays")
    static let aiChatScreenshotPickerWindowsTab = NSLocalizedString("aichat.screenshot.picker.windows-tab", value: "Windows", comment: "Tab in the Duck.ai screenshot picker showing open windows")
    static let aiChatScreenshotPickerDisplaysTab = NSLocalizedString("aichat.screenshot.picker.displays-tab", value: "Displays", comment: "Tab in the Duck.ai screenshot picker showing displays")
    static let aiChatScreenshotPickerNoWindows = NSLocalizedString("aichat.screenshot.picker.no-windows", value: "No windows to capture", comment: "Shown in the Duck.ai screenshot picker when no window can be captured")
    static let aiChatScreenshotPickerCapture = NSLocalizedString("aichat.screenshot.picker.capture", value: "Capture", comment: "Button in the Duck.ai screenshot picker that captures the selected window or display")
    static let screenRecordingPermissionTitle = NSLocalizedString("aichat.screenshot.permission.title", value: "Allow screenshots in Duck.ai?", comment: "Title of the alert shown when a Duck.ai screenshot needs the macOS Screen Recording permission")
    static let screenRecordingPermissionMessage = NSLocalizedString("aichat.screenshot.permission.message", value: "macOS will ask for Screen Recording access. We only capture the image you choose to take, never video or audio.", comment: "Body of the alert shown when a Duck.ai screenshot needs the macOS Screen Recording permission, before macOS asks for it")
    static let screenRecordingPermissionSettingsMessage = NSLocalizedString("aichat.screenshot.permission.settings-message", value: "Turn on Screen & System Audio Recording for DuckDuckGo in System Settings. We only capture the image you choose to take, never video or audio.", comment: "Body of the alert shown when a Duck.ai screenshot needs the macOS Screen Recording permission and macOS has already asked for it once. 'Screen & System Audio Recording' is the name of the macOS setting")
    static let screenRecordingPermissionOpenSettings = NSLocalizedString("aichat.screenshot.permission.open-settings", value: "Open System Settings", comment: "Button in the Duck.ai screenshot permission alert that opens the Screen Recording pane of System Settings")
    static let aiChatAttachTabsModalSearchPlaceholder = NSLocalizedString("aichat.attach-tabs-modal.search-placeholder", value: "Search", comment: "Placeholder in the search field of the AI chat add-tabs modal, filters the list of open tabs")
    static let aiChatAttachTabsModalAttachButton = NSLocalizedString("aichat.attach-tabs-modal.attach", value: "Add", comment: "Confirm button in the AI chat add-tabs modal, adds the selected tabs")
    static let aiChatAttachTabsModalUpdateButton = NSLocalizedString("aichat.attach-tabs-modal.update", value: "Update", comment: "Confirm button in the AI chat add-tabs modal when it opened with tabs already attached, since confirming can remove them as well as add")
    static let aiChatAttachTabsStaleSelection = NSLocalizedString("aichat.attach-tabs.stale-selection", value: "That tab changed since the list was shown.", comment: "Error shown when a tab picked from the attach menu, the add-tabs modal or the @-mention picker can't be attached because it has closed or moved to another page since the list was built")
    static let aiChatAttachTabPageUnreadable = NSLocalizedString("aichat.attach-tabs.page-unreadable", value: "This page can't be read. Try adding it again.", comment: "Error shown when a tab the user attached to the Duck.ai prompt can't be read (it timed out, has no content or failed to load), so it wasn't attached")
    static func aiChatAttachTabsModalCount(selected: Int, maximum: Int) -> String {
        let message = NSLocalizedString("aichat.attach-tabs-modal.count", value: "%1$d of %2$d", comment: "Counter in the header of the AI chat add-tabs modal, reading e.g. '2 of 3'. First parameter is how many tabs are selected, second is the maximum allowed.")
        return String(format: message, selected, maximum)
    }
    static let aiChatTabPickerCurrentTabSuffix = NSLocalizedString("aichat.tab-picker.current-tab-suffix", value: "(Current Tab)", comment: "Trailing badge in AI chat tab pickers (omnibar attach menu and the @-mention picker) next to the user's currently active browser tab")
    static let aiChatMentionPickerNoMatches = NSLocalizedString("aichat.mention-picker.no-matches", value: "No matching tabs", comment: "Placeholder shown inside the @-mention tab picker when the typed filter doesn't match any open browser tab")
    static let aiChatToolsButtonLabel = NSLocalizedString("aichat.tools-button.label", value: "Tools", comment: "Label for the tools dropdown button in AI chat omnibar")
    static let aiChatImageGenButtonLabel = NSLocalizedString("aichat.image-gen-button.label", value: "Create Image", comment: "Label for the image generation toggle button in AI chat omnibar")
    static let aiChatImageGenToolSubtitle = NSLocalizedString("aichat.image-gen-tool.subtitle", value: "Turn text into images", comment: "Subtitle for Create Image tool in the tools dropdown menu")
    static let aiChatWebSearchButtonLabel = NSLocalizedString("aichat.web-search-button.label", value: "Web Search", comment: "Label for the web search tool button in AI chat omnibar")
    static let aiChatWebSearchToolSubtitle = NSLocalizedString("aichat.web-search-tool.subtitle", value: "Source answers from the web", comment: "Subtitle for Web Search tool in the tools dropdown menu")
    static let aiChatCustomizeResponsesButtonLabel = NSLocalizedString("aichat.customize-responses-button.label", value: "Customize Responses", comment: "Label for the Customize Responses tool in the AI chat omnibar tools menu")
    static let aiChatCustomizeResponsesToolSubtitle = NSLocalizedString("aichat.customize-responses-tool.subtitle", value: "Control tone, length, and more", comment: "Subtitle for the Customize Responses tool in the tools dropdown menu, shown when responses haven't been customized")
    static let aiChatCustomizeResponsesClarifies = NSLocalizedString("aichat.customize-responses.clarifies", value: "Clarifies", comment: "Sub-label fragment shown in the Customize Responses row when clarifying questions are enabled")

    // Localized labels for the enum-valued Customize Responses fields (tone, length, AI role, your role).
    // The frontend persists a stable English id (matching each `value:` below) in the customization
    // payload; native maps that id to these strings so the omnibar/NTP sub-label shows the user's language.
    // Tone
    static let aiChatCustomizeResponsesToneCasual = NSLocalizedString("aichat.customize-responses.tone.casual", value: "Casual", comment: "Customize Responses tone option: casual")
    static let aiChatCustomizeResponsesToneProfessional = NSLocalizedString("aichat.customize-responses.tone.professional", value: "Professional", comment: "Customize Responses tone option: professional")
    static let aiChatCustomizeResponsesToneFriendly = NSLocalizedString("aichat.customize-responses.tone.friendly", value: "Friendly", comment: "Customize Responses tone option: friendly")
    static let aiChatCustomizeResponsesTonePlayful = NSLocalizedString("aichat.customize-responses.tone.playful", value: "Playful", comment: "Customize Responses tone option: playful")
    static let aiChatCustomizeResponsesToneEmpathetic = NSLocalizedString("aichat.customize-responses.tone.empathetic", value: "Empathetic", comment: "Customize Responses tone option: empathetic")
    static let aiChatCustomizeResponsesToneDucky = NSLocalizedString("aichat.customize-responses.tone.ducky", value: "Ducky", comment: "Customize Responses tone option: ducky (DuckDuckGo mascot personality)")
    // Length
    static let aiChatCustomizeResponsesLengthShort = NSLocalizedString("aichat.customize-responses.length.short", value: "Short", comment: "Customize Responses length option: short")
    static let aiChatCustomizeResponsesLengthShortest = NSLocalizedString("aichat.customize-responses.length.shortest", value: "Shortest", comment: "Customize Responses length option: shortest")
    // AI role (assistant role)
    static let aiChatCustomizeResponsesAiRoleBrainstormPartner = NSLocalizedString("aichat.customize-responses.ai-role.brainstorm-partner", value: "Brainstorm partner", comment: "Customize Responses AI role option: brainstorm partner")
    static let aiChatCustomizeResponsesAiRoleCareerCoach = NSLocalizedString("aichat.customize-responses.ai-role.career-coach", value: "Career coach", comment: "Customize Responses AI role option: career coach")
    static let aiChatCustomizeResponsesAiRoleChef = NSLocalizedString("aichat.customize-responses.ai-role.chef", value: "Chef", comment: "Customize Responses AI role option: chef")
    static let aiChatCustomizeResponsesAiRoleCodingCoach = NSLocalizedString("aichat.customize-responses.ai-role.coding-coach", value: "Coding coach", comment: "Customize Responses AI role option: coding coach")
    static let aiChatCustomizeResponsesAiRoleEditor = NSLocalizedString("aichat.customize-responses.ai-role.editor", value: "Editor", comment: "Customize Responses AI role option: editor")
    static let aiChatCustomizeResponsesAiRoleEntertainmentGuide = NSLocalizedString("aichat.customize-responses.ai-role.entertainment-guide", value: "Entertainment guide", comment: "Customize Responses AI role option: entertainment guide")
    static let aiChatCustomizeResponsesAiRoleFitnessTrainer = NSLocalizedString("aichat.customize-responses.ai-role.fitness-trainer", value: "Fitness trainer", comment: "Customize Responses AI role option: fitness trainer")
    static let aiChatCustomizeResponsesAiRoleGardener = NSLocalizedString("aichat.customize-responses.ai-role.gardener", value: "Gardener", comment: "Customize Responses AI role option: gardener")
    static let aiChatCustomizeResponsesAiRoleHomeworkHelper = NSLocalizedString("aichat.customize-responses.ai-role.homework-helper", value: "Homework helper", comment: "Customize Responses AI role option: homework helper")
    static let aiChatCustomizeResponsesAiRoleLanguageTutor = NSLocalizedString("aichat.customize-responses.ai-role.language-tutor", value: "Language tutor", comment: "Customize Responses AI role option: language tutor")
    static let aiChatCustomizeResponsesAiRoleLifeCoach = NSLocalizedString("aichat.customize-responses.ai-role.life-coach", value: "Life coach", comment: "Customize Responses AI role option: life coach")
    static let aiChatCustomizeResponsesAiRoleMarketer = NSLocalizedString("aichat.customize-responses.ai-role.marketer", value: "Marketer", comment: "Customize Responses AI role option: marketer")
    static let aiChatCustomizeResponsesAiRoleProductManager = NSLocalizedString("aichat.customize-responses.ai-role.product-manager", value: "Product manager", comment: "Customize Responses AI role option: product manager")
    static let aiChatCustomizeResponsesAiRolePublicSpeakingCoach = NSLocalizedString("aichat.customize-responses.ai-role.public-speaking-coach", value: "Public speaking coach", comment: "Customize Responses AI role option: public speaking coach")
    static let aiChatCustomizeResponsesAiRoleSocialMediaCopywriter = NSLocalizedString("aichat.customize-responses.ai-role.social-media-copywriter", value: "Social media copywriter", comment: "Customize Responses AI role option: social media copywriter")
    static let aiChatCustomizeResponsesAiRoleStoryteller = NSLocalizedString("aichat.customize-responses.ai-role.storyteller", value: "Storyteller", comment: "Customize Responses AI role option: storyteller")
    static let aiChatCustomizeResponsesAiRoleSummarizer = NSLocalizedString("aichat.customize-responses.ai-role.summarizer", value: "Summarizer", comment: "Customize Responses AI role option: summarizer")
    static let aiChatCustomizeResponsesAiRoleTechSupportSpecialist = NSLocalizedString("aichat.customize-responses.ai-role.tech-support-specialist", value: "Tech support specialist", comment: "Customize Responses AI role option: tech support specialist")
    static let aiChatCustomizeResponsesAiRoleTeacher = NSLocalizedString("aichat.customize-responses.ai-role.teacher", value: "Teacher", comment: "Customize Responses AI role option: teacher")
    static let aiChatCustomizeResponsesAiRoleTranslator = NSLocalizedString("aichat.customize-responses.ai-role.translator", value: "Translator", comment: "Customize Responses AI role option: translator")
    static let aiChatCustomizeResponsesAiRoleTravelGuide = NSLocalizedString("aichat.customize-responses.ai-role.travel-guide", value: "Travel guide", comment: "Customize Responses AI role option: travel guide")
    static let aiChatCustomizeResponsesAiRoleTriviaExpert = NSLocalizedString("aichat.customize-responses.ai-role.trivia-expert", value: "Trivia expert", comment: "Customize Responses AI role option: trivia expert")
    static let aiChatCustomizeResponsesAiRoleWriter = NSLocalizedString("aichat.customize-responses.ai-role.writer", value: "Writer", comment: "Customize Responses AI role option: writer")
    // Your role (user role)
    static let aiChatCustomizeResponsesYourRoleParent = NSLocalizedString("aichat.customize-responses.your-role.parent", value: "Parent", comment: "Customize Responses your-role option: parent")
    static let aiChatCustomizeResponsesYourRoleProfessional = NSLocalizedString("aichat.customize-responses.your-role.professional", value: "Professional", comment: "Customize Responses your-role option: professional")
    static let aiChatCustomizeResponsesYourRoleProgrammer = NSLocalizedString("aichat.customize-responses.your-role.programmer", value: "Programmer", comment: "Customize Responses your-role option: programmer")
    static let aiChatCustomizeResponsesYourRoleStudent = NSLocalizedString("aichat.customize-responses.your-role.student", value: "Student", comment: "Customize Responses your-role option: student")
    static let aiChatCustomizeResponsesYourRoleWriter = NSLocalizedString("aichat.customize-responses.your-role.writer", value: "Writer", comment: "Customize Responses your-role option: writer")
    static let aiChatWebSearchDeactivateTooltip = NSLocalizedString("aichat.web-search-button.deactivate-tooltip", value: "Deactivate web search", comment: "Tooltip for the web search button when web search mode is active")
    static let aiChatImageGenPlaceholder = NSLocalizedString("aichat.omnibar.image-gen-placeholder", value: "Describe the image you want to create", comment: "Placeholder text in AI chat input when image generation mode is active")
    static let aiChatImageGenWithAttachmentPlaceholder = NSLocalizedString("aichat.omnibar.image-gen-with-attachment-placeholder", value: "Describe changes based on the image", comment: "Placeholder text in AI chat input when image generation mode is active and an image is attached")
    static let aiChatImageGenDeactivateTooltip = NSLocalizedString("aichat.image-gen-button.deactivate-tooltip", value: "Deactivate image generation", comment: "Tooltip for the image generation button when image generation mode is active")
    static let aiChatAttachmentsLimitError = NSLocalizedString("aichat.attachments.limit-error", value: "You can only add 3 images at a time.", comment: "Error message shown when the user tries to add more than 3 images in AI chat")

    // Adaptive attach-menu labels — chosen by what the selected model supports.
    static let aiChatAttachMenuImages = NSLocalizedString("aichat.attach-menu.images", value: "Add Images", comment: "Item in the AI chat omnibar add-attachment menu shown when the selected model supports image upload but not file upload")
    static let aiChatAttachMenuFiles = NSLocalizedString("aichat.attach-menu.files", value: "Add PDFs", comment: "Item in the AI chat omnibar add-attachment menu shown when the selected model supports file upload but not image upload. PDF is the only file format currently accepted, so the copy names it explicitly.")
    static func aiChatAttachMenuImagesOrFilesTyped(_ fileTypes: String) -> String {
        let message = NSLocalizedString("aichat.attach-menu.images-or-files-typed", value: "Add Images or %@", comment: "Item in the AI chat omnibar add-attachment menu when the selected model supports both image upload and a non-PDF file type. Parameter is the accepted file-type name(s), e.g. 'Add Images or DOCX'.")
        return String(format: message, fileTypes)
    }
    static func aiChatAttachMenuFilesTyped(_ fileTypes: String) -> String {
        let message = NSLocalizedString("aichat.attach-menu.files-typed", value: "Add %@", comment: "Item in the AI chat omnibar add-attachment menu when the selected model supports a non-PDF file type but not image upload. Parameter is the accepted file-type name(s), e.g. 'Add DOCX'.")
        return String(format: message, fileTypes)
    }

    // Attachment validation errors — mirror the iOS copy; surfaced in the omnibar error label.
    static func aiChatAttachmentFileTooLarge(maxFileSizeMB: Int) -> String {
        let message = NSLocalizedString("aichat.attachment.file.too.large", value: "This file is too large. The maximum file size is %dMB.", comment: "Error message displayed when the user tries to attach a file that exceeds the maximum allowed size. Parameter is the backend-provided size limit in megabytes.")
        return String(format: message, maxFileSizeMB)
    }
    static func aiChatAttachmentFilesExceedTotalSizeLimit(maxTotalFileSizeMB: Int) -> String {
        let message = NSLocalizedString("aichat.attachment.file.exceeds.conversation.limit", value: "The added files exceed the total size limit of %dMB.", comment: "Error message displayed when the total size of all attached files in a conversation exceeds the allowed limit. Parameter is the backend-provided combined size limit in megabytes.")
        return String(format: message, maxTotalFileSizeMB)
    }
    static func aiChatAttachmentFileTooManyPages(maxPagesPerFile: Int) -> String {
        let message = NSLocalizedString("aichat.attachment.file.too.many.pages", value: "One of the files added has more pages than we support. Please add files with %d pages or fewer.", comment: "Error message displayed when one attached file has more pages than supported. Parameter is the backend-provided maximum supported page count.")
        return String(format: message, maxPagesPerFile)
    }
    static let aiChatAttachmentFileEncrypted = NSLocalizedString("aichat.attachment.file.encrypted", value: "We can't read the files added because at least one of them is encrypted.", comment: "Error message displayed when one or more attached files are encrypted and cannot be read")
    static let aiChatAttachmentFileUnreadable = NSLocalizedString("aichat.attachment.file.unreadable", value: "We can't read one of the files attached. Please check that it isn't corrupted and try again.", comment: "Error message displayed when one or more attached files cannot be read")
    static let aiChatAttachmentUnavailable = NSLocalizedString("aichat.attachment.unavailable", value: "This feature is temporarily unavailable. Please try again later.", comment: "Generic fallback error message displayed when attachments cannot be validated because the backend-provided attachment limits are unavailable")
    static let aiChatAttachmentFileTypeNotSupportedByModel = NSLocalizedString("aichat.attachment.unsupported.file.type.model", value: "This file type is not supported for the selected model.", comment: "Error shown when a file added to the Duck.ai prompt is hidden because the selected model does not accept its type")
    static let aiChatPDFsNotSupportedByModel = NSLocalizedString("aichat.attachment.unsupported.model.pdfs", value: "PDFs not supported", comment: "Subtitle under a model in the Duck.ai model picker, which is disabled because it can't read the PDFs added to the prompt")
    static let aiChatImagesNotSupportedByModel = NSLocalizedString("aichat.attachment.unsupported.model.images", value: "Images not supported", comment: "Subtitle under a model in the Duck.ai model picker, which is disabled because it can't read the images added to the prompt")
    static let aiChatFilesNotSupportedByModel = NSLocalizedString("aichat.attachment.unsupported.model.files", value: "Files not supported", comment: "Subtitle under a model in the Duck.ai model picker, which is disabled because it can't read the files added to the prompt")
    static let aiChatAttachmentsNotSupportedByModel = NSLocalizedString("aichat.attachment.unsupported.model.attachments", value: "Attachments not supported", comment: "Subtitle under a model in the Duck.ai model picker, which is disabled because it can't read several kinds of attachments added to the prompt, e.g. PDFs and images")
    static let aiChatAttachmentUnsupportedFileType = NSLocalizedString("aichat.attachment.unsupported.file.type", value: "This file type is not supported.", comment: "Generic error message displayed when the user tries to upload an unsupported file type and we cannot determine the accepted types")
    static func aiChatAttachmentUnsupportedFileType(acceptedFileType: String) -> String {
        let message = NSLocalizedString("aichat.attachment.unsupported.file.type.single", value: "The file type is not supported. Please add a %@.", comment: "Error message displayed when the user tries to upload an unsupported file type and we know which type is accepted. Parameter is a single accepted type. E.g. This file type is not supported, please attach a PDF.")
        return String(format: message, acceptedFileType)
    }
    static func aiChatAttachmentUnsupportedFileType(acceptedFileTypes: [String]) -> String {
        guard let lastAcceptedFileType = acceptedFileTypes.last else {
            return aiChatAttachmentUnsupportedFileType
        }
        guard acceptedFileTypes.count > 1 else {
            return aiChatAttachmentUnsupportedFileType(acceptedFileType: lastAcceptedFileType)
        }
        let leadingAcceptedFileTypes = acceptedFileTypes.dropLast().joined(separator: ", ")
        let message = NSLocalizedString("aichat.attachment.unsupported.file.type.multiple", value: "The file type is not supported. Please add a %@ or %@.", comment: "Error message for unsupported file type when multiple types are accepted. First parameter is a comma-separated list of all accepted types except the last. Second parameter is the last accepted type.")
        return String(format: message, leadingAcceptedFileTypes, lastAcceptedFileType)
    }
    static func aiChatAttachmentImageCountLimit(maxImagesPerConversation: Int) -> String {
        let message = NSLocalizedString("aichat.attachment.image.count.limit", value: "You can only add %d images per conversation.", comment: "Error message displayed when the user has attached more images than are allowed in a conversation. Parameter is the backend-provided maximum number of images.")
        return String(format: message, maxImagesPerConversation)
    }
    static func aiChatAttachmentImageTurnLimit(maxImagesPerTurn: Int) -> String {
        let message = NSLocalizedString("aichat.attachment.image.turn.limit", value: "You can only add %d images at a time.", comment: "Error message displayed when the user has attached more images than are allowed in one message. Parameter is the backend-provided maximum number of images per message.")
        return String(format: message, maxImagesPerTurn)
    }
    static func aiChatAttachmentFileCountLimit(maxFilesPerConversation: Int) -> String {
        let message = NSLocalizedString("aichat.attachment.file.count.limit", value: "You can only add %d files per conversation.", comment: "Error message displayed when the user has attached more files than are allowed in a conversation. Parameter is the backend-provided maximum number of files.")
        return String(format: message, maxFilesPerConversation)
    }
    static func aiChatAttachmentTabCountLimit(maxTabs: Int) -> String {
        let message = NSLocalizedString("aichat.attachment.tab.count.limit", value: "You can only add %d tabs at a time.", comment: "Error message displayed when the user has added more open tabs than are allowed. Parameter is the maximum number of tabs.")
        return String(format: message, maxTabs)
    }
    static let aiChatAttachmentPromptTooLong = NSLocalizedString("aichat.attachment.prompt.too.long", value: "That message is too long to send with attachments.", comment: "Error message shown when an AI chat message exceeds the allowed length while attachments are included")

    static let aiChatReasoningEffortFastTitle = NSLocalizedString("aichat.reasoning-effort.fast.title", value: "Fast", comment: "Title of the 'Fast' option in the reasoning effort picker menu in AI chat omnibar")
    static let aiChatReasoningEffortFastSubtitle = NSLocalizedString("aichat.reasoning-effort.fast.subtitle", value: "Answers quickly", comment: "Subtitle of the 'Fast' option in the reasoning effort picker menu in AI chat omnibar")
    static let aiChatReasoningEffortLowTitle = NSLocalizedString("aichat.reasoning-effort.low.title", value: "Reasoning", comment: "Title of the 'Reasoning' option in the reasoning effort picker menu in AI chat omnibar")
    static let aiChatReasoningEffortLowSubtitle = NSLocalizedString("aichat.reasoning-effort.low.subtitle", value: "For complex tasks", comment: "Subtitle of the 'Reasoning' option in the reasoning effort picker menu in AI chat omnibar")
    static let aiChatReasoningEffortMediumTitle = NSLocalizedString("aichat.reasoning-effort.medium.title", value: "Extended Reasoning", comment: "Title of the 'Extended Reasoning' option in the reasoning effort picker menu in AI chat omnibar")
    static let aiChatReasoningEffortMediumSubtitle = NSLocalizedString("aichat.reasoning-effort.medium.subtitle", value: "For analytical tasks", comment: "Subtitle of the 'Extended Reasoning' option in the reasoning effort picker menu in AI chat omnibar")
    static let aiChatReasoningEffortPickerButtonTooltip = NSLocalizedString("aichat.reasoning-effort-picker-button.tooltip", value: "Choose reasoning effort", comment: "Tooltip and accessibility label for the reasoning effort picker button in AI chat omnibar")

    static let aiChatModelPickerButtonTooltip = NSLocalizedString("aichat.model-picker-button.tooltip", value: "Choose model", comment: "Tooltip for the model picker button in AI chat omnibar")
    static let aiChatModelPickerAdvancedModelsSectionHeader = NSLocalizedString("aichat.model-picker.advanced-models-section-header", value: "Advanced Models", comment: "Section header in the model picker menu for advanced models when user has an active subscription")
    static let aiChatModelPickerLabelEverydayUse = NSLocalizedString("aichat.model-picker.label.everyday-use", value: "Best for everyday use", comment: "Subtitle beneath a recommended model in the model picker")
    static let aiChatModelPickerLabelUsesLimitsFaster = NSLocalizedString("aichat.model-picker.label.uses-limits-faster", value: "Solid but hits limits sooner", comment: "Subtitle beneath a recommended model in the model picker that consumes usage limits faster")
    static let aiChatModelPickerTryFreeSectionHeader = NSLocalizedString("aichat.model-picker.section.try-free", value: "Try for Free", comment: "Section header above gated models in the model picker, shown when a free trial is available")
    static let aiChatModelPickerAvailableWithProSectionHeader = NSLocalizedString("aichat.model-picker.section.available-with-pro", value: "Pro Plan Exclusive", comment: "Section header above Pro-only models in the model picker, shown to a Plus subscriber")
    static let aiChatModelPickerAvailableWithPaidPlansSectionHeader = NSLocalizedString("aichat.model-picker.section.available-with-paid-plans", value: "Subscriber Exclusive", comment: "Section header above gated models in the model picker, shown to a non-subscriber who is no longer eligible for the free trial — the models below span both paid plans")

    static let aiChatSubscriptionUpsellDialogTitle = NSLocalizedString("aichat.subscription-upsell-dialog.title", value: "Upgrade Duck.ai with a DuckDuckGo subscription", comment: "Title of the dialog shown when the user taps a gated reasoning effort")
    static let aiChatSubscriptionUpsellDialogMessage = NSLocalizedString("aichat.subscription-upsell-dialog.message", value: "Get access to advanced AI models in Duck.ai, our VPN, and other premium protections by subscribing to DuckDuckGo.", comment: "Body text of the dialog shown when the user taps a gated reasoning effort")
    static let aiChatSubscriptionUpsellDialogProTitle = NSLocalizedString("aichat.subscription-upsell-dialog.pro-title", value: "Upgrade to Pro", comment: "Title of the subscription upsell dialog, shown to an existing Plus subscriber")
    static let aiChatSubscriptionUpsellDialogProMessage = NSLocalizedString("aichat.subscription-upsell-dialog.pro-message", value: "Unlock more models, higher AI reasoning, and higher usage limits than the Plus plan by upgrading to Pro.", comment: "Body text of the subscription upsell dialog, shown to an existing Plus subscriber")
    static let aiChatSubscriptionUpsellDialogTryForFreeButton = NSLocalizedString("aichat.subscription-upsell-dialog.try-for-free-button", value: "Try for Free", comment: "Primary button in the subscription upsell dialog, shown when the user is still eligible for an introductory free trial — matches the badge/tag text")
    static let aiChatSubscriptionUpsellDialogUpgradeButton = NSLocalizedString("aichat.subscription-upsell-dialog.upgrade-button", value: "Upgrade", comment: "Primary button in the subscription upsell dialog, shown when the user already has a subscription or has already used their free trial")
    static let aiChatSubscriptionUpsellDialogHaveSubscriptionButton = NSLocalizedString("aichat.subscription-upsell-dialog.have-subscription-button", value: "I Have a Subscription", comment: "Button in the subscription upsell dialog for a user who already has a subscription and wants to sign in rather than purchase again")
    static let aiChatSubscriptionUpsellDialogNotNowButton = NSLocalizedString("aichat.subscription-upsell-dialog.not-now-button", value: "Not Now", comment: "Button in the subscription upsell dialog that dismisses it without taking any action")
    static let aiChatRemoveAttachmentButtonAccessibility = NSLocalizedString("aichat.remove-attachment-button.accessibility", value: "Remove", comment: "Accessibility label for the remove button on added items (images, files, tabs) in AI chat")
    static let aiChatFileAttachmentAccessibilityFormat = NSLocalizedString("aichat.file-attachment.accessibility-format", value: "Added file %@", comment: "Accessibility label for a file added to the AI chat omnibar — %@ is replaced with the filename")
    static let aiChatRemoveAttachmentButtonTooltip = NSLocalizedString("aichat.remove-attachment-button.tooltip", value: "Remove", comment: "Tooltip for the remove button on added items (images, files, tabs) in AI chat")
    static let aiChatPastedTextAttachmentTitle = NSLocalizedString("aichat.pasted-text-attachment.title", value: "Pasted text", comment: "Title of the card shown in the AI chat omnibar when a long paste is added as an attachment instead of inline text")
    static let aiChatPastedTextAttachmentTooltip = NSLocalizedString("aichat.pasted-text-attachment.tooltip", value: "View/edit pasted text", comment: "Tooltip for the card shown in the AI chat omnibar for a long paste added as an attachment")
    static let aiChatPastedTextAttachmentAccessibilityFormat = NSLocalizedString("aichat.pasted-text-attachment.accessibility-format", value: "Edit pasted text, %@", comment: "Accessibility label for a long paste added as an attachment in the AI chat omnibar — %@ is replaced with the first line of the pasted text")
    static func aiChatCharacterCount(_ count: Int) -> String {
        let template = NSLocalizedString(
            "aichat.character-count",
            value: "%#@characters@",
            comment: "Number of characters in a piece of AI chat prompt text, such as a long paste added as an attachment, using plural substitutions for the count and noun (%#@characters@)"
        )
        let display = count >= 10_000
            ? count.formatted(.number.notation(.compactName).precision(.fractionLength(0...1)))
            : count.formatted(.number)
        return String.localizedStringWithFormat(template, count, display)
    }
    static func aiChatPromptOverLimitError(_ excess: Int) -> String {
        let template = NSLocalizedString(
            "aichat.prompt.over-limit-error",
            value: "%#@characters@ over the limit, including pasted text and files.",
            comment: "Error shown under the AI chat prompt input when the prompt is too long to send. Shows how many characters must be removed, using plural substitutions for the count and noun (%#@characters@)"
        )
        return String.localizedStringWithFormat(template, excess)
    }
    static let aiChatPastedTextEditorSubtitle = NSLocalizedString("aichat.pasted-text-editor.subtitle", value: "Formatting may be inconsistent from source.", comment: "Subtitle of the dialog for editing a long paste added as an attachment in the AI chat omnibar")
    static let aiChatPastedTextEditorSave = NSLocalizedString("aichat.pasted-text-editor.save", value: "Save Changes", comment: "Button that saves the edited text in the dialog for a long paste added as an attachment in the AI chat omnibar")
    static func aiChatPastedTextEditorOverLimit(count: Int, excess: Int) -> String {
        let format = NSLocalizedString("aichat.pasted-text-editor.over-limit", value: "%1$@ — %2$@ over the limit", comment: "Footer of the dialog for editing a long paste when the prompt is too long to send. %1$@ is the paste's character count such as '17,000 characters'; %2$@ is how many characters the whole prompt is over the limit")
        return String(format: format, aiChatCharacterCount(count), NumberFormatter.localizedString(from: excess as NSNumber, number: .decimal))
    }
    static let aiChatRemovePastedTextButton = NSLocalizedString("aichat.pasted-text-attachment.remove", value: "Remove pasted text", comment: "Tooltip and accessibility label for the remove button on a long paste added as an attachment in the AI chat omnibar")
    static let aiChatViewAllChats = NSLocalizedString(
        "aichat.suggestions.view-all-chats",
        value: "View all chats",
        comment: "Footer row in the duck.ai address bar suggestions list, opens full chat history"
    )
    static let aiChatOpenDuckAI = NSLocalizedString(
        "aichat.suggestions.open-duck-ai",
        value: "Open Duck.ai",
        comment: "Label on the 'View all chats' footer row indicating it opens duck.ai"
    )
    static let aiChatOmnibarPlaceholder = NSLocalizedString("aichat.omnibar.placeholder", value: "Ask anything privately", comment: "Placeholder text shown in the Duck.ai chat input field")

    // Duck.ai usage-limit messages.
    static func aiChatUsageWarningsDailyUsage(percent: Int) -> String {
        let message = NSLocalizedString("aichat.usageWarnings.daily-usage", value: "%d%% of daily limit", comment: "Headline on the Duck.ai usage card as the user approaches their daily limit. Parameter is the percentage of the daily allowance already used.")
        return String(format: message, percent)
    }
    static func aiChatUsageWarningsWeeklyUsage(percent: Int) -> String {
        let message = NSLocalizedString("aichat.usageWarnings.weekly-usage", value: "%d%% of weekly limit", comment: "Headline on the Duck.ai usage card as the user approaches their weekly limit. Parameter is the percentage of the weekly allowance already used.")
        return String(format: message, percent)
    }
    static let aiChatUsageWarningsDailyLimitReached = NSLocalizedString("aichat.usageWarnings.daily-limit-reached", value: "Daily limit reached", comment: "Headline on the Duck.ai usage card when the user's daily allowance is fully spent")
    static let aiChatUsageWarningsWeeklyLimitReached = NSLocalizedString("aichat.usageWarnings.weekly-limit-reached", value: "Weekly usage limit reached", comment: "Headline on the Duck.ai usage card when the user's weekly allowance is fully spent")
    static let aiChatUsageWarningsAdvancedModelsLimitReached = NSLocalizedString("aichat.usageWarnings.advanced-models-limit-reached", value: "Advanced AI models limit reached", comment: "Headline on the Duck.ai usage card when the allowance for advanced AI models specifically is spent, while free models remain available")
    static func aiChatUsageWarningsHighUsageModel(_ modelShortName: String) -> String {
        let message = NSLocalizedString("aichat.usageWarnings.high-usage-model", value: "%@ reaches usage limits 2-5x sooner than basic models.", comment: "Duck.ai usage card notice shown while a model that spends the allowance quickly is selected. Parameter is the model's short name, e.g. \"Opus 4.8\".")
        return String(format: message, modelShortName)
    }
    // Copy, keys and translations shared with iOS, which shipped this disclosure first.
    static let aiChatAttachmentPrivacyDisclosureFormat = NSLocalizedString("aichat.attachment.privacy.notice.format", value: "Files are automatically scanned for illegal content. Flagged chats have limited data retention. %@", comment: "Attachment privacy disclosure. %@ is the localized Learn more link; keep the placeholder and position it naturally in the sentence.")
    static let aiChatAttachmentPrivacyLearnMore = NSLocalizedString("aichat.attachment.privacy.notice.learnMore", value: "Learn more", comment: "Link label inserted into the %@ placeholder in aichat.attachment.privacy.notice.format.")
    static let aiChatTermsOfServiceDisclaimer = NSLocalizedString("aichat.termsOfService.disclaimer", value: "DuckDuckGo anonymizes your chats. By clicking 'Ask' you agree to our %@.", comment: "Disclaimer below the Duck.ai input for users who haven't accepted the terms yet; clicking the input's 'Ask' button accepts them. %@ is a link reading 'Privacy Policy and Terms of Service'")
    static let aiChatTermsOfServiceCreateDisclaimer = NSLocalizedString("aichat.termsOfService.disclaimer.create", value: "DuckDuckGo anonymizes your chats. By clicking 'Create' you agree to our %@.", comment: "Disclaimer below the Duck.ai input while Create Image is selected, for users who haven't accepted the terms yet; clicking the input's 'Create' button accepts them. %@ is a link reading 'Privacy Policy and Terms of Service'")
    static let aiChatTermsOfServiceDisclaimerLink = NSLocalizedString("aichat.termsOfService.disclaimer.link", value: "Privacy Policy and Terms of Service", comment: "Link inside the Duck.ai Terms of Service disclaimer that opens the Duck.ai Privacy Policy and Terms of Service page")
    static let aiChatAskButtonTitle = NSLocalizedString("aichat.termsOfService.ask.button", value: "Ask", comment: "Title of the Duck.ai input's send button while the Terms of Service disclaimer is shown; clicking it sends the prompt and accepts the terms")
    static let aiChatCreateButtonTitle = NSLocalizedString("aichat.termsOfService.create.button", value: "Create", comment: "Title of the Duck.ai input's send button while Create Image is selected and the Terms of Service disclaimer is shown; clicking it sends the prompt and accepts the terms")
    static func aiChatUsageWarningsResetsIn(_ interval: String) -> String {
        let message = NSLocalizedString("aichat.usageWarnings.resets-in", value: "Resets in %@", comment: "Trailing detail on the Duck.ai usage card saying when the limit resets. Parameter is a short interval such as \"7d\" or \"12h\".")
        return String(format: message, interval)
    }
    static func aiChatUsageWarningsSwitchToModel(_ modelShortName: String) -> String {
        let message = NSLocalizedString("aichat.usageWarnings.switch-to-model", value: "Switch to %@", comment: "Button on the Duck.ai usage card offering a model that uses the allowance more slowly. Parameter is the model's short name, e.g. \"5.4 mini\".")
        return String(format: message, modelShortName)
    }
    static let aiChatUsageWarningsSwitchModel = NSLocalizedString("aichat.usageWarnings.switch-model", value: "Switch Model", comment: "Button on the Duck.ai usage card offering a model that uses the allowance more slowly, used when the suggested model has no short name to show")
    static let aiChatUsageWarningsSwitchToFreeModel = NSLocalizedString("aichat.usageWarnings.switch-to-free-model", value: "Switch to a Free Model", comment: "Button on the Duck.ai usage card offering a free-tier model, shown once the advanced-model allowance is spent")
    static let aiChatUsageWarningsStartUsingWeeklyLimit = NSLocalizedString("aichat.usageWarnings.start-using-weekly-limit", value: "Start Using Weekly Limit", comment: "Button on the Duck.ai usage card letting a paid user keep chatting on their weekly allowance after the daily one is spent")
    static let aiChatUsageWarningsTryForFree = NSLocalizedString("aichat.usageWarnings.try-for-free", value: "Try Subscription for Free", comment: "Button on the Duck.ai usage card taking a user who is still eligible for a free trial to the subscription flow")
    static let aiChatUsageWarningsSubscribe = NSLocalizedString("aichat.usageWarnings.subscribe", value: "Subscribe", comment: "Button on the Duck.ai usage card taking a user who has already used their free trial to the subscription flow")
    static let aiChatUsageWarningsDismissAccessibilityLabel = NSLocalizedString("aichat.usageWarnings.dismiss.accessibility", value: "Dismiss", comment: "Accessibility label for the close button on the Duck.ai usage card")
    static let aiChatUsageWarningsModelPickerAccessibilityLabel = NSLocalizedString("aichat.usageWarnings.model-picker.accessibility", value: "Choose a model", comment: "Accessibility label for the chevron on the Duck.ai usage card, which opens the model picker")
    static func aiChatCreateImageModelSwitchTitle(_ modelShortName: String) -> String {
        let message = NSLocalizedString(
            "aichat.createImage.modelSwitch.title",
            value: "Now using %@",
            comment: "Title of the Duck.ai input card shown after switching to an image-capable model. Parameter is the new model's short name."
        )
        return String(format: message, modelShortName)
    }
    static func aiChatCreateImageModelSwitchSubtitle(_ modelShortName: String) -> String {
        let message = NSLocalizedString(
            "aichat.createImage.modelSwitch.subtitle",
            value: "%@ doesn't support image creation.",
            comment: "Subtitle explaining why Duck.ai switched models. Parameter is the previous model's short name."
        )
        return String(format: message, modelShortName)
    }
    static func aiChatCreateImageModelSwitchPrivacySubtitle(_ modelShortName: String) -> String {
        let message = NSLocalizedString(
            "aichat.createImage.modelSwitch.privacy.subtitle",
            value: "%@ can't create images. Zero Provider Visibility won't apply until you switch back.",
            comment: "Subtitle shown after switching away from a Zero Provider Visibility model for image creation. Parameter is the previous model's short name."
        )
        return String(format: message, modelShortName)
    }
    // MARK: - Duck.ai prompt suggestions

    static let promptSuggestionsImageRemoveBackground = NSLocalizedString("aichat.promptSuggestions.image.remove-background", value: "Remove the background", comment: "Label of a suggestion chip under the Duck.ai input while an image is attached")
    static let promptSuggestionsImageCleanUp = NSLocalizedString("aichat.promptSuggestions.image.clean-up", value: "Clean up image", comment: "Label of a suggestion chip under the Duck.ai input while an image is attached")
    static let promptSuggestionsImageDescribe = NSLocalizedString("aichat.promptSuggestions.image.describe", value: "Describe this image", comment: "Label of a suggestion chip under the Duck.ai input while an image is attached")
    static let promptSuggestionsImageSketch = NSLocalizedString("aichat.promptSuggestions.image.sketch", value: "Turn into a sketch", comment: "Label of a suggestion chip under the Duck.ai input while an image is attached")
    static let promptSuggestionsFileSummarize = NSLocalizedString("aichat.promptSuggestions.file.summarize", value: "Summarize this file", comment: "Label of a suggestion chip under the Duck.ai input while a file is attached")
    static let promptSuggestionsFileKeyPoints = NSLocalizedString("aichat.promptSuggestions.file.key-points", value: "List the key points", comment: "Label of a suggestion chip under the Duck.ai input while a file is attached")
    static let promptSuggestionsFileTranslate = NSLocalizedString("aichat.promptSuggestions.file.translate", value: "Translate this file", comment: "Label of a suggestion chip under the Duck.ai input while a file is attached")
    static let promptSuggestionsFileActionItems = NSLocalizedString("aichat.promptSuggestions.file.action-items", value: "Find action items", comment: "Label of a suggestion chip under the Duck.ai input while a file is attached")
    static let promptSuggestionsCreateBirthdayCard = NSLocalizedString("aichat.promptSuggestions.create.birthday-card", value: "Make a birthday card", comment: "Label of a suggestion chip under the Duck.ai input while Create Image is on")
    static let promptSuggestionsCreateSticker = NSLocalizedString("aichat.promptSuggestions.create.sticker", value: "Design a sticker", comment: "Label of a suggestion chip under the Duck.ai input while Create Image is on")
    static let promptSuggestionsCreateComic = NSLocalizedString("aichat.promptSuggestions.create.comic", value: "Create a comic", comment: "Label of a suggestion chip under the Duck.ai input while Create Image is on")
    static let promptSuggestionsCreateSpace = NSLocalizedString("aichat.promptSuggestions.create.space", value: "Design your space", comment: "Label of a suggestion chip under the Duck.ai input while Create Image is on")
    static let promptSuggestionsCreateTextBirthdayCard = NSLocalizedString("aichat.promptSuggestions.create.birthday-card.text", value: "Make a birthday card for a [30th] birthday", comment: "Text a Create Image suggestion chip puts in the Duck.ai input. The part in [square brackets] is selected so typing replaces it; the brackets are not inserted. Keep one bracketed part.")
    static let promptSuggestionsCreateTextSticker = NSLocalizedString("aichat.promptSuggestions.create.sticker.text", value: "Draw a sticker of [a duck wearing sunglasses]", comment: "Text a Create Image suggestion chip puts in the Duck.ai input. The part in [square brackets] is selected so typing replaces it; the brackets are not inserted. Keep one bracketed part.")
    static let promptSuggestionsCreateTextComic = NSLocalizedString("aichat.promptSuggestions.create.comic.text", value: "Create a comic strip of [a duck learning to surf]", comment: "Text a Create Image suggestion chip puts in the Duck.ai input. The part in [square brackets] is selected so typing replaces it; the brackets are not inserted. Keep one bracketed part.")
    static let promptSuggestionsCreateTextSpace = NSLocalizedString("aichat.promptSuggestions.create.space.text", value: "Redesign my living room in [a cozy, minimal style]", comment: "Text a Create Image suggestion chip puts in the Duck.ai input. The part in [square brackets] is selected so typing replaces it; the brackets are not inserted. Keep one bracketed part.")
    static let moreSearchSettings = NSLocalizedString("settings.more-search-settings", value: "More Search Settings", comment: "The button name in preferences for More Search Settings")
    static let moreSearchSettingsDescription = NSLocalizedString("settings.more-search-settings.description", value: "Customize your language, region, and more.", comment: "Subtitle of the 'More Search Settings' button")
    static let moreSearchSettingsLink = NSLocalizedString("settings.more-search-settings.link", value: "Open DuckDuckGo Search Settings", comment: "Button to open Search Settings on duckduckgo.com")

    // Duck.ai Settings
    static let aiChatTitle = NSLocalizedString("duckai.title", value: "Duck.ai", comment: "Title for Duck.ai feature")
    static let aiChatDescription = NSLocalizedString("duckai.description", value: "Chat privately with popular 3rd-party AI models", comment: "Description of Duck.ai feature in settings")
    static let aiChatShortcutsSectionTitle = NSLocalizedString("duckai.shortcuts.section.title", value: "Duck.ai Shortcuts", comment: "Section title for Duck.ai shortcuts settings")
    static let aiChatShowInBrowserMenusToggle = NSLocalizedString("duckai.show-in-browser-menus.toggle", value: "Show in browser menus", comment: "Toggle for showing Duck.ai in browser menus")
    static let aiChatShowInAddressBarLabel = NSLocalizedString("duckai.show-in-address-bar.label", value: "Show in address bar", comment: "Label for showing Duck.ai in address bar")
    static let aiChatShowShortcutInAddressBarLabel = NSLocalizedString("duckai.show-shortcut-in-address-bar.label", value: "Show Duck.ai shortcut in the address bar", comment: "Label for showing Duck.ai shortcut in address bar")
    static let aiChatShowDuckAIButtonInTabBarLabel = NSLocalizedString("duckai.show-duckai-button-in-tab-bar.label", value: "Show Duck.ai shortcut in the tab bar", comment: "Label for showing Duck.ai shortcut in tab bar")
    static let aiChatShowAskDuckAIButtonInTabBarLabel = NSLocalizedString("duckai.show-ask-duckai-button-in-tab-bar.label", value: "Show Ask Duck.ai shortcut in the tab bar", comment: "Label for showing the Ask Duck.ai menu button shortcut in the tab bar (shown when the Ask Duck.ai menu button is enabled)")
    static let aiChatShowSidebarButtonInTabBarLabel = NSLocalizedString("duckai.show-sidebar-button-in-tab-bar.label", value: "Show sidebar button in the tab bar", comment: "Label for showing Duck.ai sidebar button in tab bar")
    static let aiChatShowInAddressBarWhenTypingLabel = NSLocalizedString("duckai.show-in-address-bar-when-typing.label", value: "Show \"Ask Duck.ai\" option when typing in the address bar", comment: "Label for showing 'Ask Duck.ai' option when typing in address bar")
    static let aiChatShowSearchAndDuckAIToggleLabel = NSLocalizedString("duckai.show-search-and-duckai-toggle.label", value: "Show Search and Duck.ai toggle when the address bar is focused", comment: "Label for showing Search/Duck.ai toggle when address bar is focused")
    static let aiChatShowSelectionToolsToggle = NSLocalizedString("duckai.show-selection-tools.toggle", value: "Show text selection tools", comment: "Settings toggle for the Duck.ai toolbar that appears next to text the user selects on a web page")
    static let aiChatShowSelectionToolsExpandedToggle = NSLocalizedString("duckai.show-selection-tools-expanded.toggle", value: "Show text selection tools expanded", comment: "Settings toggle, nested under \"Show text selection tools\": when on, the Duck.ai toolbar on selected text opens with all its actions; when off, it opens as a small Duck.ai icon that expands on hover")
    static let aiChatChatsSectionTitle = NSLocalizedString("duckai.settings.chats.section.title", value: "Chats", comment: "Title of the Chats section in Settings > AI Features")
    static let aiChatModelsSectionTitle = NSLocalizedString("duckai.settings.models.section.title", value: "Models", comment: "Title of the Models section in Settings > AI Features")
    static let aiChatFollowUpSuggestions = NSLocalizedString("duckai.settings.chats.follow-up-suggestions", value: "Follow-Up Suggestions", comment: "Checkbox in the Chats section of Settings > AI Features that turns Duck.ai's suggested follow-up prompts on or off")
    static let aiChatFollowUpSuggestionsCaption = NSLocalizedString("duckai.settings.chats.follow-up-suggestions.caption", value: "Get suggestions to help guide your chats. Not supported by some models.", comment: "Caption under the Follow-Up Suggestions checkbox in Settings > AI Features")
    static let aiChatChatHistory = NSLocalizedString("duckai.settings.chats.chat-history", value: "Chat History", comment: "Checkbox in the Chats section of Settings > AI Features that keeps Duck.ai chats saved on this device")
    static let aiChatImportChats = NSLocalizedString("duckai.settings.chats.import", value: "Import Chats", comment: "Title of the row in Settings > AI Features that opens Duck.ai to import chats from other AI assistants")
    static let aiChatImportChatsCaption = NSLocalizedString("duckai.settings.chats.import.caption", value: "Bring your chats from ChatGPT, Gemini, and others.", comment: "Caption under the Import Chats row in Settings > AI Features")
    static let aiChatImportChatsButton = NSLocalizedString("duckai.settings.chats.import.button", value: "Import…", comment: "Button in the Import Chats row in Settings > AI Features that opens Duck.ai")
    static let aiChatSharedChatLinks = NSLocalizedString("duckai.settings.chats.shared-links", value: "Shared Chat Links", comment: "Title of the row in Settings > AI Features that opens Duck.ai to manage shared chat links")
    static let aiChatSharedChatLinksLearnMore = NSLocalizedString("duckai.settings.chats.shared-links.learn-more", value: "Learn how shared chats work", comment: "Link under the Shared Chat Links row in Settings > AI Features")
    static let aiChatSharedChatLinksButton = NSLocalizedString("duckai.settings.chats.shared-links.button", value: "Manage…", comment: "Button in the Shared Chat Links row in Settings > AI Features that opens Duck.ai")
    static let aiChatDisableChatHistoryConfirmationTitle = NSLocalizedString("duckai.settings.chats.disable-chat-history.title", value: "Disable chat history?", comment: "Title of the alert shown when the user unchecks Chat History in Settings > AI Features")
    static let aiChatDisableChatHistoryConfirmationMessage = NSLocalizedString("duckai.settings.chats.disable-chat-history.message", value: "Are you sure you want to disable history? This will delete all chats, including pinned chats.", comment: "Message of the alert shown when the user unchecks Chat History in Settings > AI Features")
    static let aiChatDisableChatHistoryConfirmationButton = NSLocalizedString("duckai.settings.chats.disable-chat-history.button", value: "Disable Chat History", comment: "Destructive button in the Disable chat history alert: turns Chat History off and deletes all Duck.ai chats")
    static let aiChatVoiceMode = NSLocalizedString("duckai.settings.chats.voice-mode", value: "Speak with Duck.ai using your voice", comment: "Checkbox in the Chats section of Settings > AI Features that turns Duck.ai voice chat on or off")
    static let aiChatVoice = NSLocalizedString("duckai.settings.chats.voice", value: "AI Voice", comment: "Label of the pop-up in Settings > AI Features that picks the voice Duck.ai speaks with in voice chat")
    static let aiChatVoice1 = NSLocalizedString("duckai.settings.chats.voice.voice-1", value: "Open and upbeat", comment: "Name of a Duck.ai voice, describing how it sounds, in the AI Voice pop-up in Settings > AI Features")
    static let aiChatVoice2 = NSLocalizedString("duckai.settings.chats.voice.voice-2", value: "Animated and earnest", comment: "Name of a Duck.ai voice, describing how it sounds, in the AI Voice pop-up in Settings > AI Features")
    static let aiChatVoice3 = NSLocalizedString("duckai.settings.chats.voice.voice-3", value: "Confident and optimistic", comment: "Name of a Duck.ai voice, describing how it sounds, in the AI Voice pop-up in Settings > AI Features")
    static let aiChatVoice4 = NSLocalizedString("duckai.settings.chats.voice.voice-4", value: "Cheerful and candid", comment: "Name of a Duck.ai voice, describing how it sounds, in the AI Voice pop-up in Settings > AI Features")
    static let aiChatDictation = NSLocalizedString("duckai.settings.chats.dictation", value: "Dictation", comment: "Checkbox in the Chats section of Settings > AI Features that turns Duck.ai dictation on or off")
    static let aiChatApproximateLocation = NSLocalizedString("duckai.settings.models.approximate-location", value: "Use Approximate Location", comment: "Checkbox in the Models section of Settings > AI Features that lets Duck.ai share a city-level location with AI models")
    static let aiChatApproximateLocationCaption = NSLocalizedString("duckai.settings.models.approximate-location.caption", value: "Share a city-level location with AI models to improve relevancy.", comment: "Caption under the Use Approximate Location checkbox in Settings > AI Features, followed by a Learn more link")
    static let aiChatDefaultCloudModel = NSLocalizedString("duckai.settings.models.default-cloud-model", value: "Default Cloud Model", comment: "Title of the row in the Models section of Settings > AI Features with a pop-up to choose the Duck.ai model new chats start with")
    static let aiChatDefaultCloudModelCaption = NSLocalizedString("duckai.settings.models.default-cloud-model.caption", value: "Used when you start a new chat.", comment: "Caption under the Default Cloud Model title in Settings > AI Features")
    static let aiChatUsageSectionTitle = NSLocalizedString("duckai.settings.usage.section.title", value: "Usage", comment: "Title of the section in Settings > AI Features that shows how much of their Duck.ai limits a subscriber has used")
    static let aiChatUsageSectionCaption = NSLocalizedString("duckai.settings.usage.section.caption", value: "How much of your daily and weekly limits you've used so far.", comment: "Caption under the Usage title in Settings > AI Features. The limits are the subscriber's Duck.ai usage limits")
    static let aiChatUsageDailyLimit = NSLocalizedString("duckai.settings.usage.daily-limit", value: "Daily limit", comment: "Label of the meter in the Usage section of Settings > AI Features that shows how much of today's Duck.ai limit was used")
    static let aiChatUsageWeeklyLimit = NSLocalizedString("duckai.settings.usage.weekly-limit", value: "Weekly limit", comment: "Label of the meter in the Usage section of Settings > AI Features that shows how much of this week's Duck.ai limit was used")
    static let aiChatUsagePercentUsed = NSLocalizedString("duckai.settings.usage.percent-used", value: "%@ used", comment: "How much of a Duck.ai limit was used, in the Usage section of Settings > AI Features. %@ is a percentage, such as 6%")
    static let aiChatUsageResetsIn = NSLocalizedString("duckai.settings.usage.resets-in", value: "Resets in %@", comment: "When a Duck.ai limit resets, in the Usage section of Settings > AI Features. %@ is a short duration, such as 15h or 3d")
    static let aiChatShortcutsSectionShortTitle = NSLocalizedString("duckai.settings.shortcuts.section.title", value: "Shortcuts", comment: "Title of the section in Settings > AI Features that controls where Duck.ai shortcuts appear in the browser")
    static let aiChatShortcutsSectionCaption = NSLocalizedString("duckai.settings.shortcuts.section.caption", value: "Choose where Duck.ai shows up in the browser and how to open it.", comment: "Caption under the Shortcuts title in Settings > AI Features")
    static let aiChatShortcutNewTabPageSearchBox = NSLocalizedString("duckai.settings.shortcuts.new-tab-page-search-box", value: "New Tab Page search box", comment: "Checkbox in the Shortcuts section of Settings > AI Features that shows the Duck.ai option in the New Tab Page search box")
    static let aiChatShortcutAddressBarToggle = NSLocalizedString("duckai.settings.shortcuts.address-bar-toggle", value: "Address Bar Toggle", comment: "Checkbox in the Shortcuts section of Settings > AI Features that shows the Search and Duck.ai toggle when the address bar is focused")
    static let aiChatShortcutDuckAIButtonInTabBar = NSLocalizedString("duckai.settings.shortcuts.duckai-button-in-tab-bar", value: "Duck.ai shortcut in the tab bar", comment: "Checkbox in the Shortcuts section of Settings > AI Features that shows the Duck.ai shortcut in the tab bar")
    static let aiChatShortcutAskDuckAIButtonInTabBar = NSLocalizedString("duckai.settings.shortcuts.ask-duckai-button-in-tab-bar", value: "Ask Duck.ai shortcut in the tab bar", comment: "Checkbox in the Shortcuts section of Settings > AI Features that shows the Ask Duck.ai menu button in the tab bar")
    static let aiChatShortcutSidebarButtonInTabBar = NSLocalizedString("duckai.settings.shortcuts.sidebar-button-in-tab-bar", value: "Sidebar button in the tab bar", comment: "Checkbox in the Shortcuts section of Settings > AI Features that shows the Duck.ai sidebar button in the tab bar")
    static let aiChatShortcutInAddressBar = NSLocalizedString("duckai.settings.shortcuts.address-bar-shortcut", value: "Duck.ai shortcut in the address bar", comment: "Checkbox in the Shortcuts section of Settings > AI Features that shows the Duck.ai shortcut in the address bar")
    static let aiChatShortcutSelectionTools = NSLocalizedString("duckai.settings.shortcuts.selection-tools", value: "Text selection tools", comment: "Checkbox in the Shortcuts section of Settings > AI Features for the Duck.ai toolbar that appears next to text the user selects on a web page")
    static let aiChatShortcutSelectionToolsExpanded = NSLocalizedString("duckai.settings.shortcuts.selection-tools-expanded", value: "Expanded text selection tools", comment: "Checkbox in the Shortcuts section of Settings > AI Features, nested under Text selection tools: when on, the Duck.ai toolbar on selected text opens with all its actions")
    static let aiChatShortcutMenuBar = NSLocalizedString("duckai.settings.shortcuts.menu-bar", value: "Menu bar", comment: "Checkbox in the Shortcuts section of Settings > AI Features that shows the Duck.ai icon in the macOS menu bar")
    static let aiChatShortcutFloatingWindowKeyboardShortcut = NSLocalizedString("duckai.settings.shortcuts.floating-window-keyboard-shortcut", value: "Keyboard shortcut to open a floating window", comment: "Checkbox in the Shortcuts section of Settings > AI Features that enables the system-wide keyboard shortcut for the Duck.ai floating window")
    static let localModelSettingsSystemAICaption = NSLocalizedString("duckai.settings.local-model.system-ai.caption", value: "Uses Apple Intelligence to analyze page content privately on your Mac and reduce Duck.ai plan usage.", comment: "Caption under System AI in the Models section of Settings > AI Features, followed by a Learn More link. 'Duck.ai plan usage' is the user's Duck.ai usage allowance")
    static let aiChatOpenNewChatsSectionTitle = NSLocalizedString("duckai.open-new-chats.section.title", value: "Open New Chats", comment: "Section title for Duck.ai new chat location settings")
    static let aiChatOpenInSidebarOption = NSLocalizedString("duckai.open-in-sidebar.option", value: "Sidebar", comment: "Option to open Duck.ai chats in sidebar")
    static let aiChatOpenInFullPageOption = NSLocalizedString("duckai.open-in-full-page.option", value: "Full page", comment: "Option to open Duck.ai chats in full page")

    // Duck Player Preferences
    static let duckPlayerSettingsTitle = NSLocalizedString("duck-player.title", value: "Duck Player", comment: "Private YouTube Player settings title")
    static let duckPlayerEnableToggle = NSLocalizedString("duck-player.enable-toggle", value: "Enable Duck Player", comment: "Duck Player enable toggle in settings")
    static let duckPlayerAlwaysOpenToggle = NSLocalizedString("duck-player.always-open-toggle", value: "Always open YouTube videos in Duck Player", comment: "Duck Player always open toggle in settings")
    static let duckPlayerAutoplayToggle = NSLocalizedString("duck-player.autoplay-toggle", value: "Autoplay videos in Duck Player", comment: "Duck Player autoplay toggle in YouTube ad blocking settings")
    static let duckPlayerNewTabToggle = NSLocalizedString("duck-player.newtab-toggle", value: "Open Duck Player in a new tab when possible", comment: "Duck Player new tab toggle in YouTube ad blocking settings")
    static let duckPlayerAlwaysOpenInPlayer = NSLocalizedString("duck-player.always-open-in-player", value: "Always open YouTube videos in Duck Player", comment: "Private YouTube Player option")
    static let duckPlayerShowPlayerButtons = NSLocalizedString("duck-player.show-buttons", value: "Show option to use Duck Player over YouTube previews on hover", comment: "Private YouTube Player option")
    static let duckPlayerOff = NSLocalizedString("duck-player.off", value: "Never use Duck Player", comment: "Private YouTube Player option")
    static let duckPlayerExplanation = NSLocalizedString("duck-player.explanation", value: "Duck Player provides a clean viewing experience without personalized ads and prevents viewing activity from influencing your YouTube recommendations.", comment: "Private YouTube Player explanation in settings")
    static let duckPlayerYouTubeAdBlockingExplanation = NSLocalizedString("duck-player.youtube-ad-blocking.explanation", value: "Opens videos in theater mode that prevents what you watch from influencing your YouTube feed.", comment: "Duck Player explanation shown in YouTube Ad Blocking settings")
    static let duckPlayerAutoplayPreference = NSLocalizedString("duck-player.video-autoplay-preference", value: "Autoplay videos when opened in Duck Player", comment: "Autoplay preference in settings")
    static let duckPlayerNewTabPreference = NSLocalizedString("duck-player.newtab-preference", value: "Open Duck Player in a new tab whenever possible", comment: "New tab preference in settings")
    static let duckPlayerNewTabPreferenceExtraInfo = NSLocalizedString("duck-player.newtab.info-preference", value: "When browsing YouTube on the web", comment: "New tab preference extra info in settings")
    static let duckPlayerVideoPreferencesTitle = NSLocalizedString("duck-player.video-preferences-title", value: "Video Preferences", comment: "Video Preferences title in settings")

    static let duckPlayerContingencyMessageTitle = NSLocalizedString("duck-player.contingency-title", value: "Duck Player Unavailable", comment: "Title for message explaining to the user that Duck Player is not available")
    static let duckPlayerContingencyMessageBody = NSLocalizedString("duck-player.video-contingency-message", value: "Duck Player's functionality has been affected by recent changes to YouTube. We’re working to fix these issues and appreciate your understanding.", comment: "Message explaining to the user that Duck Player is not available")
    static let duckPlayerContingencyMessageCTA = NSLocalizedString("duck-player.video-contingency-cta", value: "Learn More", comment: "Button for the message explaining to the user that Duck Player is not available so the user can learn more")

    static let gpcCheckboxTitle = NSLocalizedString("gpc.checkbox.title", value: "Enable Global Privacy Control", comment: "GPC settings checkbox title")
    static let gpcExplanation = NSLocalizedString("gpc.explanation", value: "Tells participating websites not to sell or share your data.", comment: "GPC explanation in settings")
    static let learnMore = NSLocalizedString("learnmore.link", value: "Learn More", comment: "Learn More link")

    static let autofillOnboardingPopoverCTAReject = NSLocalizedString("autofill.onboarding.popover.reject", value: "No Thanks", comment: "Autofill onboarding CTA for rejection")
    static let autofillOnboardingPopoverCTAAccept = NSLocalizedString("autofill.onboarding.popover.accept", value: "Add Shortcut", comment: "Autofill onboarding CTA for approval")
    static let autofillOnboardingPopoverTitle = NSLocalizedString("autofill.onboarding.popover.title", value: "Add passwords shortcut?", comment: "Autofill onboarding popover title")
    static let autofillOnboardingPopoverMessage = NSLocalizedString("autofill.onboarding.popover.message1", value: "You can manage your toolbar shortcuts at any time by right-clicking on the toolbar.", comment: "Autofill onboarding popover message")

    static let autofillPasswordManager = NSLocalizedString("autofill.password-manager", value: "Password Manager", comment: "Autofill settings section title")
    static let autofillPasswordManagerDuckDuckGo = NSLocalizedString("autofill.password-manager.duckduckgo", value: "DuckDuckGo built-in password manager", comment: "Autofill password manager row title")
    static let autofillPasswordManagerBitwarden = NSLocalizedString("autofill.password-manager.bitwarden", value: "Bitwarden", comment: "Autofill password manager row title")
    static let autofillPasswordManagerBitwardenExtension = NSLocalizedString("autofill.password-manager.bitwarden.extension", value: "Bitwarden Extension", comment: "Autofill password manager row title")
    static let autofillPasswordManagerBitwardenDisclaimer = NSLocalizedString("autofill.password-manager.bitwarden.disclaimer", value: "Setup requires installing the Bitwarden app.", comment: "Autofill password manager Bitwarden disclaimer")
    static let autofillPasswordManagerBitwardenRetirement = NSLocalizedString("autofill.password-manager.bitwarden.retirement", value: "The Bitwarden app integration is being retired, but we've added support for the [Bitwarden browser extension](duck://settings/extensions). Please install the extension to continue using Bitwarden.", comment: "Autofill settings caption under the password manager choice: the integration with the Bitwarden app is going away and the Bitwarden browser extension replaces it. The text in square brackets is a link to the Extensions settings: translate it, keep the brackets, and keep the URL in parentheses unchanged")
    static let restartBitwarden = NSLocalizedString("restart.bitwarden", value: "Restart Bitwarden", comment: "Button to restart Bitwarden application")
    static let restartBitwardenInfo = NSLocalizedString("restart.bitwarden.info", value: "Bitwarden is not responding. Please restart it to initiate the communication again", comment: "This string represents a message informing the user that Bitwarden is not responding and prompts them to restart the application to initiate communication again.")

    static let autofillViewContentButtonPasswords = NSLocalizedString("autofill.view-autofill-content.passwords", value: "View Passwords…", comment: "View Password Content Button title in the autofill Settings")
    static let autofillViewContentButtonCreditCards = NSLocalizedString("autofill.view-autofill-content.credit-cards", value: "View Credit Cards…", comment: "View Credit Cards Content Button title in the autofill Settings")
    static let autofillViewContentButtonIdentities = NSLocalizedString("autofill.view-autofill-content.identities", value: "View Identities…", comment: "View Identities Content Button title in the autofill Settings")
    static let autofillSettingsSubtitle = NSLocalizedString("autofill.settings.subtitle", value: "Passwords, identities, and credit cards are stored securely on your device.", comment: "Subtitle below the Passwords & Autofill title in Settings")
    static let autofillSettingsPasswordsSection = NSLocalizedString("autofill.settings.section.passwords", value: "Passwords", comment: "Passwords section title in the Autofill Settings")
    static let autofillSettingsIdentitiesAndCardsSection = NSLocalizedString("autofill.settings.section.identities-and-credit-cards", value: "Identities and Credit Cards", comment: "Identities and Credit Cards section title in the Autofill Settings")
    static let autofillAskToSave = NSLocalizedString("autofill.ask-to-save", value: "Ask to Save and Autofill", comment: "Autofill settings section title")
    static let autofillAskToSaveExplanation = NSLocalizedString("autofill.ask-to-save.explanation", value: "Receive prompts to save new information and autofill online forms.", comment: "Description of Autofill autosaving feature - used in settings")
    static let autofillPasswords = NSLocalizedString("autofill.passwords", value: "Passwords", comment: "Autofill autosaved data type")
    static let autofillAddresses = NSLocalizedString("autofill.addresses", value: "Addresses", comment: "Autofill autosaved data type")
    static let autofillCreditCards = NSLocalizedString("autofill.credit-cards", value: "Credit cards", comment: "Autofill autosaved data type")
    static let autofillExcludedSites = NSLocalizedString("autofill.excluded-sites", value: "Excluded Sites", comment: "Autofill settings section title")
    static let autofillExcludedSitesExplanation = NSLocalizedString("autofill.excluded-sites.explanation", value: "Websites you selected to never ask to save your password.", comment: "Subtitle providing additional information about the excluded sites section")
    static let autofillExcludedSitesReset = NSLocalizedString("autofill.excluded-sites.reset", value: "Reset", comment: "Button title allowing users to reset their list of excluded sites")
    static let autofillExcludedSitesResetActionTitle = NSLocalizedString("autofill.excluded-sites.reset.action.title", value: "Reset Excluded Sites?", comment: "Alert title")
    static let autofillExcludedSitesResetActionMessage = NSLocalizedString("autofill.excluded-sites.reset.action.message", value: "If you reset excluded sites, you will be prompted to save your password next time you sign in to any of these sites.", comment: "Alert title")
    static let autofillAutoLock = NSLocalizedString("autofill.auto-lock", value: "Auto-lock", comment: "Autofill settings section title")
    static let autofillLockWhenIdle = NSLocalizedString("autofill.lock-when-idle", value: "Lock autofill after computer is idle for", comment: "Autofill auto-lock setting")
    static let autofillNeverLock = NSLocalizedString("autofill.never-lock", value: "Never lock autofill", comment: "Autofill auto-lock setting")
    static let autofillNeverLockWarning = NSLocalizedString("autofill.never-lock-warning", value: "If not locked, anyone with access to your device will be able to use and modify your autofill data. For security purposes, credit card form fill always requires authentication.", comment: "Autofill disabled auto-lock warning")
    static let autolockLocksFormFill = NSLocalizedString("autofill.autolock-locks-form-filling", value: "Also lock password form fill", comment: "Lock form filling when auto-lock is active text")

    static let downloadsLocation = NSLocalizedString("downloads.location", value: "Location", comment: "Downloads directory location")
    static let downloadsAlwaysAsk = NSLocalizedString("downloads.always-ask", value: "Always ask where to save files", comment: "Downloads preferences checkbox")
    static let downloadsChangeDirectory = NSLocalizedString("downloads.change", value: "Change…", comment: "Change downloads directory button")

    static let downloadsOpenPopupOnCompletion = NSLocalizedString("downloads.open.on.completion", value: "Automatically open the Downloads panel when downloads complete", comment: "Checkbox to open a Download Manager popover when downloads are completed")

    static let maliciousSiteDetectionHeader = NSLocalizedString("phishing-detection.enabled.header", value: "Site Safety Warnings", comment: "Header for phishing site protection section in the settings page")
    static let maliciousSiteDetectionIsEnabledDeprecated = NSLocalizedString("phishing-detection.deprecated.enabled.checkbox", value: "Warn me on sites flagged for phishing or malware.", comment: "Checkbox that enables or disables the phishing and malware detection feature in the browser")
    static let maliciousSiteDetectionIsEnabled = NSLocalizedString("phishing-detection.enabled.checkbox", value: "Warn me on sites flagged for scams, phishing, or malware.", comment: "Checkbox that enables or disables the phishing and malware detection feature in the browser")
    static let maliciousDetectionEnabledWarning = NSLocalizedString("phishing-detection.enabled.warning", value: "Disabling this feature can put your personal information at risk.", comment: "A description box to warn users away from disabling the phishing and malware protection feature")

    // MARK: Password Manager
    static let passwordManagementAllItems = NSLocalizedString("passsword.management.all-items", value: "All Items", comment: "Used as title for the Autofill All Items option")
    static let passwordManagementLogins = NSLocalizedString("passsword.management.logins", value: "Passwords", comment: "Used as title for the Autofill Logins option")
    static let passwordManagementIdentities = NSLocalizedString("passsword.management.identities", value: "Identities", comment: "Used as title for the Autofill Identities option")
    static let passwordManagementCreditCards = NSLocalizedString("passsword.management.credit-cards", value: "Credit Cards", comment: "Used as title for the Autofill Credit Cards option")
    static let passwordManagementCreditCardsUnknownCard = NSLocalizedString("autofill.management.credit-cards.unknown.card", value: "Card", comment: "Used as placeholder when user iserts a credit card of unknown type (e.g. not Visa, Mastercard)")
    static let passwordManagementNotes = NSLocalizedString("passsword.management.notes", value: "Notes", comment: "Used as title for the Autofill Notes option")
    static let passwordManagementLock = NSLocalizedString("passsword.management.lock", value: "Lock", comment: "Lock Logins Vault menu")
    static let passwordManagementUnlock = NSLocalizedString("passsword.management.unlock", value: "Unlock", comment: "Unlock Logins Vault menu")
    static let passwordManagementSaveCard = NSLocalizedString("password.management.save.card", value: "Save Card?", comment: "Title of dialog that allows the user to save a credit card")
    static let passwordManagementSaveAddress = NSLocalizedString("passsword.management.save.address", value: "Save Address?", comment: "Title of dialog that allows the user to save an address method")
    static let passwordManagementSaveCredentialsPasswordManagerTitle = NSLocalizedString("passsword.management.save.credentials.password.manager.title", value: "Save password to Bitwarden?", comment: "Title of the passwored manager section of dialog that allows the user to save credentials")
    static let passwordManagementSaveCredentialsUnlockPasswordManager = NSLocalizedString("passsword.management.save.credentials.unlock.password.manager", value: "Unlock Bitwarden to Save", comment: "In the password manager dialog, alerts the user that they need to unlock Bitworden before being able to save the credential")
    static let passwordManagementSaveCredentialsFireproofCheckboxTitle = NSLocalizedString("passsword.management.save.credentials.fireproof.checkbox.title", value: "Fireproof this website", comment: "In the password manager dialog, title of the section that allows the user to fireproof a website via a checkbox")
    static let passwordManagementSaveCredentialsFireproofCheckboxDescription = NSLocalizedString("passsword.management.save.credentials.fireproof.checkbox.description", value: "Keeps you signed in after using the Fire Button", comment: "In the password manager dialog, description of the section that allows the user to fireproof a website via a checkbox")
    static func passwordManagementSaveCredentialsAccountLabel(activeVault: String) -> String {
        let localized = NSLocalizedString("passsword.management.save.credentials.account.label", value: "Connected to %@", comment: "In the password manager dialog, label that specifies the password manager vault we are connected with")
        return String(format: localized, activeVault)
    }
    static let passwordManagementTitle = NSLocalizedString("password.management.title", value: "Passwords & Autofill", comment: "Used as the title for menu item and related Settings page")
    static let settingsSuspended = NSLocalizedString("Settings…", comment: "Menu item")
    static let passwordManagerUnlockAutofill = NSLocalizedString("passsword.manager.unlock.autofill", value: "Unlock your Autofill info", comment: "In the password manager text of button to unlock autofill info")
    static let passwordManagerEmptyStateTitle = NSLocalizedString("passsword.manager.empty.state.title", value: "No logins or credit card info yet", comment: "In the password manager title when there are no items")
    static let passwordManagerEmptyStateMessage = NSLocalizedString("passsword.manager.empty.state.message", value: "If your logins are saved in another browser, you can import them into DuckDuckGo.", comment: "In the password manager message when there are no items")
    static let passwordManagerAlertRemovePasswordConfirmation = NSLocalizedString("passsword.manager.alert.remove-password.confirmation", value: "Are you sure you want to delete this saved password", comment: "Text of the alert that asks the user to confirm they want to delete a password")
    static let passwordManagerAlertSaveChanges = NSLocalizedString("passsword.manager.alert.save-changes", value: "Save the changes you made?", comment: "Text of the alert that asks the user if the want to save the changes made")
    static let thisActionCannotBeUndone = NSLocalizedString("action-cannot-be-undone", value: "This action cannot be undone.", comment: "Text used in alerts to warn user that a given action cannot be undone")
    static let passwordManagerAlertDeleteButton = NSLocalizedString("passsword.manager.alert.delete", value: "Delete", comment: "Button of the alert that asks the user to confirm they want to delete an password, login or credential to actually delete")
    static let passwordManagerAlertRemoveCardConfirmation = NSLocalizedString("passsword.manager.alert.remove-card.confirmation", value: "Are you sure you want to delete this saved credit card?", comment: "Text of the alert that asks the user to confirm they want to delete a credit card")
    static let passwordManagerAlertRemoveIdentityConfirmation = NSLocalizedString("passsword.manager.alert.remove-identity.confirmation", value: "Are you sure you want to delete this saved autofill info?", comment: "Text of the alert that asks the user to confirm they want to delete an identity")
    static let passwordManagerAlertRemoveNoteConfirmation = NSLocalizedString("passsword.manager.alert.remove-note.confirmation", value: "Are you sure you want to delete this note?", comment: "Text of the alert that asks the user to confirm they want to delete a note")

    static let importBookmarks = NSLocalizedString("import.browser.data.bookmarks", value: "Import Bookmarks", comment: "Opens Import Browser Data dialog")
    static let importPasswords = NSLocalizedString("import.browser.data.passwords", value: "Import Passwords…", comment: "Opens Import Browser Data dialog")

    static let importDataSummaryTitle = NSLocalizedString("import.browser.data.summary.title", value:"Import Summary", comment: "Title for screen shown after importing data (passwords / bookmarks)")
    static let importDataImportTypeTitleSelected = NSLocalizedString("import.browser.data.import-type.title.collapsed", value: "Import selected data", comment: "Import Browser Data dialog title for option to choose what to import in collapsed state")
    static let importDataCompleteSyncButtonTitle = NSLocalizedString("import.browser.data.complete.set.up.sync.button.title", value: "Set Up Sync", comment: "Import Browser Data dialog button title to set up data sync at completion stage")

    static let exportLogins = NSLocalizedString("export.logins.data", value: "Export Passwords…", comment: "Opens Export Logins Data dialog")
    static let exportBookmarks = NSLocalizedString("export.bookmarks.menu.item", value: "Export Bookmarks…", comment: "Export bookmarks menu item")
    static let bookmarks = NSLocalizedString("bookmarks", value: "Bookmarks", comment: "Button for bookmarks")
    static let favorites = NSLocalizedString("favorites", value: "Favorites", comment: "Title text for the Favorites menu item")
    static let newBookmark = NSLocalizedString("bookmarks.add.dialog.title", value: "New Bookmark", comment: "Bookmark creation dialog title")
    static let bookmarksOpenInNewTabs = NSLocalizedString("bookmarks.open.in.new.tabs", value: "Open in New Tabs", comment: "Open all bookmarks in folder in new tabs")
    static let addToFavorites = NSLocalizedString("add.to.favorites", value: "Add to Favorites", comment: "Button for adding bookmarks to favorites")
    static let editFavorite = NSLocalizedString("edit.favorite", value: "Edit Favorite", comment: "Header of the view that edits a favorite bookmark")
    static let removeFromFavorites = NSLocalizedString("remove.from.favorites", value: "Remove from Favorites", comment: "Button for removing bookmarks from favorites")
    static let bookmarkThisPage = NSLocalizedString("bookmark.this.page", value: "Bookmark This Page…", comment: "Menu item for bookmarking current page")
    static let bookmarkAllTabs = NSLocalizedString("bookmark.all.tabs", value: "Bookmark All Tabs…", comment: "Menu item for bookmarking all the open tabs")
    static let bookmarksShowToolbarPanel = NSLocalizedString("bookmarks.show-toolbar-panel", value: "Open Bookmarks Panel", comment: "Menu item for opening the bookmarks panel")
    static let bookmarksManageBookmarks = NSLocalizedString("bookmarks.manage-bookmarks", value: "Manage Bookmarks", comment: "Menu item for opening the bookmarks management interface")
    static let bookmarkImportedFromFolder = NSLocalizedString("bookmarks.imported.from.folder", value: "Imported from", comment: "Name of the folder the imported bookmarks are saved into")

    // MARK: Feedback
    static let sendSubscriptionFeedback = NSLocalizedString("send.subscription.feedback", value: "Send Subscription Feedback", comment: "Menu with feedback commands")
    static let reportBrokenSite = NSLocalizedString("report.broken.site", value: "Report Broken Site", comment: "Menu with feedback commands")
    static let reportBrowserProblem = NSLocalizedString("report.browser.problem", value: "Report a Browser Problem", comment: "Menu with feedback commands")
    static let requestNewFeature = NSLocalizedString("request.new.feature", value: "Request a New Feature", comment: "Menu with feedback commands")
    static let browserFeedback = NSLocalizedString("send.browser.feedback", value: "Send Browser Feedback", comment: "Menu with feedback commands")
    static let browserFeedbackTitle = NSLocalizedString("send.browser.feedback.title", value: "Help Improve the DuckDuckGo Browser", comment: "Title of the interface to send feedback on the browser")
    static let browserFeedbackReportProblem = NSLocalizedString("send.browser.feedback.report-problem", value: "Report a problem", comment: "Name of the option the user can chose to give browser feedback about a problem they enountered")
    static let browserFeedbackRequestFeature = NSLocalizedString("send.browser.feedback.request-feature", value: "Request a feature", comment: "Name of the option the user can chose to give browser feedback about a feature they would like")
    static let browserFeedbackGeneralFeedback = NSLocalizedString("send.browser.feedback.general-feedback", value: "General feedback", comment: "Name of the option the user can chose to give general browser feedback")
    static let browserFeedbackSelectCategory = NSLocalizedString("send.browser.feedback.select-category", value: "Select a category", comment: "Title of the picker where the user can chose the category of the feedback they want ot send.")
    static let browserFeedbackThankYou = NSLocalizedString("send.browser.feedback.thankyou", value: "Thank you!", comment: "Thanks the user for sending feedback")
    static let browserFeedbackFeedbackHelps = NSLocalizedString("send.browser.feedback.feedback-helps", value: "Your feedback will help us improve the DuckDuckGo browser.", comment: "Text shown to the user when they provide feedback.")

    // MARK: - Report Problem Form
    static let reportProblemFormTitle = NSLocalizedString("feedback.report-problem.title", value: "Report a Problem", comment: "Title for the report problem feedback form")
    static let reportProblemFormSubtitle = NSLocalizedString("feedback.report-problem.subtitle", value: "Select the issue you want to report", comment: "Subtitle for the report problem feedback form")
    static let reportProblemFormSelectAllThatApply = NSLocalizedString("feedback.report-problem.select-all", value: "Select all that apply", comment: "Instruction text for problem detail form")
    static let reportProblemFormTellUsMore = NSLocalizedString("feedback.report-problem.tell-us-more", value: "Tell us more (optional)", comment: "Optional text input section title")
    static let reportProblemFormPlaceholder = NSLocalizedString("feedback.report-problem.placeholder", value: "The more details you share, the better!", comment: "Placeholder text for additional feedback input")

    // Problem categories
    static let problemCategoryBrowserTooSlow = NSLocalizedString("feedback.problem-category.browser-too-slow", value: "Computer or browser is too slow", comment: "Problem category for performance issues")
    static let problemCategoryBrowserDoesntWork = NSLocalizedString("feedback.problem-category.browser-doesnt-work", value: "Browser doesn't work as expected", comment: "Problem category for functionality issues")
    static let problemCategoryInstallUpdates = NSLocalizedString("feedback.problem-category.install-updates", value: "Browser install & updates", comment: "Problem category for installation and update issues")
    static let problemCategoryBrokenWebsite = NSLocalizedString("feedback.problem-category.broken-website", value: "Report broken website", comment: "Problem category for broken website reports")
    static let problemCategoryAdsIssues = NSLocalizedString("feedback.problem-category.ads-issues", value: "Ads causing issues", comment: "Problem category for advertising-related problems")
    static let problemCategoryPasswordIssues = NSLocalizedString("feedback.problem-category.password-issues", value: "Password issues", comment: "Problem category for password-related problems")
    static let problemCategoryOtherFeedback = NSLocalizedString("feedback.problem-category.other-feedback", value: "Other feedback", comment: "Problem category for other issues")

    // Problem subcategories - Performance
    static let problemSubcategoryBrowserStartsSlowly = NSLocalizedString("feedback.problem-subcategory.browser-starts-slowly", value: "Browser starts slowly", comment: "Problem subcategory for slow browser startup")
    static let problemSubcategoryBrowserUsesTooMuchMemory = NSLocalizedString("feedback.problem-subcategory.browser-uses-too-much-memory", value: "Browser uses too much memory", comment: "Problem subcategory for memory usage issues")
    static let problemSubcategoryChangingTabsTakesTooLong = NSLocalizedString("feedback.problem-subcategory.changing-tabs-takes-too-long", value: "Changing tabs takes too long", comment: "Problem subcategory for slow tab switching")
    static let problemSubcategoryNewTabsOpenSlowly = NSLocalizedString("feedback.problem-subcategory.new-tabs-open-slowly", value: "New tabs open slowly", comment: "Problem subcategory for slow new tab creation")
    static let problemSubcategoryWebsitesLoadSlowly = NSLocalizedString("feedback.problem-subcategory.websites-load-slowly", value: "Websites load slowly", comment: "Problem subcategory for slow website loading")

    // Problem subcategories - Functionality
    static let problemSubcategoryCameraAudioPermissions = NSLocalizedString("feedback.problem-subcategory.camera-audio-permissions", value: "Camera/audio permissions", comment: "Problem subcategory for media permissions issues")
    static let problemSubcategoryCantRestartFailedDownloads = NSLocalizedString("feedback.problem-subcategory.cant-restart-failed-downloads", value: "Can't restart failed downloads", comment: "Problem subcategory for download restart issues")
    static let problemSubcategoryConfusingOrMissingSettings = NSLocalizedString("feedback.problem-subcategory.confusing-or-missing-settings", value: "Confusing or missing settings", comment: "Problem subcategory for settings issues")
    static let problemSubcategoryLoggedOutUnexpectedly = NSLocalizedString("feedback.problem-subcategory.logged-out-unexpectedly", value: "Logged out unexpectedly", comment: "Problem subcategory for unexpected logout issues")
    static let problemSubcategoryLostTabsOrHistory = NSLocalizedString("feedback.problem-subcategory.lost-tabs-or-history", value: "Lost tabs or history", comment: "Problem subcategory for data loss issues")
    static let problemSubcategoryNoDownloadHistory = NSLocalizedString("feedback.problem-subcategory.no-download-history", value: "No download history", comment: "Problem subcategory for missing download history")
    static let problemSubcategoryTooManyCaptchas = NSLocalizedString("feedback.problem-subcategory.too-many-captchas", value: "Too many CAPTCHAs", comment: "Problem subcategory for excessive CAPTCHA prompts")
    static let problemSubcategoryVideoAudioPlaysAutomatically = NSLocalizedString("feedback.problem-subcategory.video-audio-plays-automatically", value: "Video/audio plays automatically", comment: "Problem subcategory for unwanted autoplay")
    static let problemSubcategoryVideoDoesntPlay = NSLocalizedString("feedback.problem-subcategory.video-doesnt-play", value: "Video doesn't play", comment: "Problem subcategory for video playback issues")
    static let problemSubcategoryPopupWindowsNotOpening = NSLocalizedString("feedback.problem-subcategory.popup-windows-not-opening", value: "Pop-ups don't open", comment: "Problem subcategory for popup windows being blocked")

    // Problem subcategories - Install & Updates
    static let problemSubcategoryBrowserVersionIssues = NSLocalizedString("feedback.problem-subcategory.browser-version-issues", value: "Browser version issues", comment: "Problem subcategory for version-related problems")
    static let problemSubcategoryCantControlUpdates = NSLocalizedString("feedback.problem-subcategory.cant-control-updates", value: "Can't control updates", comment: "Problem subcategory for update control issues")
    static let problemSubcategoryInstalling = NSLocalizedString("feedback.problem-subcategory.installing", value: "Installing", comment: "Problem subcategory for installation issues")
    static let problemSubcategoryUninstalling = NSLocalizedString("feedback.problem-subcategory.uninstalling", value: "Uninstalling", comment: "Problem subcategory for uninstallation issues")
    static let problemSubcategoryTooManyUpdates = NSLocalizedString("feedback.problem-subcategory.too-many-updates", value: "Too many updates", comment: "Problem subcategory for excessive updates")

    // Problem subcategories - Broken Websites
    static let problemSubcategorySiteWontLoad = NSLocalizedString("feedback.problem-subcategory.site-wont-load", value: "Site won't load", comment: "Problem subcategory for website loading failures")
    static let problemSubcategorySiteLooksBroken = NSLocalizedString("feedback.problem-subcategory.site-looks-broken", value: "Site looks broken", comment: "Problem subcategory for website display issues")
    static let problemSubcategoryFeaturesDontWork = NSLocalizedString("feedback.problem-subcategory.features-dont-work", value: "Features don't work", comment: "Problem subcategory for website functionality issues")
    static let problemSubcategorySomethingElse = NSLocalizedString("feedback.problem-subcategory.something-else", value: "Something else", comment: "Problem subcategory for other website issues")

    // Problem subcategories - Ads Issues
    static let problemSubcategoryBannerAdsBlockingContent = NSLocalizedString("feedback.problem-subcategory.banner-ads-blocking-content", value: "Banner ads blocking content", comment: "Problem subcategory for intrusive banner ads")
    static let problemSubcategoryDistractingAnimationsOnAds = NSLocalizedString("feedback.problem-subcategory.distracting-animations-on-ads", value: "Distracting animations on ads", comment: "Problem subcategory for animated advertising")
    static let problemSubcategoryInterruptingPopups = NSLocalizedString("feedback.problem-subcategory.interrupting-popups", value: "Interrupting pop-ups", comment: "Problem subcategory for disruptive popup ads")
    static let problemSubcategoryLargeBannerAds = NSLocalizedString("feedback.problem-subcategory.large-banner-ads", value: "Large banner ads", comment: "Problem subcategory for oversized banner advertisements")
    static let problemSubcategorySiteAsksToTurnOffAdBlocker = NSLocalizedString("feedback.problem-subcategory.site-asks-to-turn-off-ad-blocker", value: "Site asks to turn off ad blocker", comment: "Problem subcategory for ad blocker detection messages")

    // Problem subcategories - Password Issues
    static let problemSubcategoryCantSyncPasswords = NSLocalizedString("feedback.problem-subcategory.cant-sync-passwords", value: "Can't sync passwords", comment: "Problem subcategory for password synchronization issues")
    static let problemSubcategoryExportingPasswords = NSLocalizedString("feedback.problem-subcategory.exporting-passwords", value: "Exporting passwords", comment: "Problem subcategory for password export issues")
    static let problemSubcategoryImportingPasswords = NSLocalizedString("feedback.problem-subcategory.importing-passwords", value: "Importing passwords", comment: "Problem subcategory for password import issues")
    static let problemSubcategoryPasswordsManagement = NSLocalizedString("feedback.problem-subcategory.passwords-management", value: "Passwords management", comment: "Problem subcategory for general password management issues")

    // Problem subcategories - Something Else
    static let problemSubcategoryCantCompleteAPurchase = NSLocalizedString("feedback.problem-subcategory.cant-complete-a-purchase", value: "Can't complete a purchase", comment: "Problem subcategory for e-commerce transaction issues")
    static let problemSubcategoryNoDownloadsHistory = NSLocalizedString("feedback.problem-subcategory.no-downloads-history", value: "No downloads history", comment: "Problem subcategory for missing downloads history")
    static let problemSubcategoryPromotionalMessages = NSLocalizedString("feedback.problem-subcategory.promotional-messages", value: "Promotional messages", comment: "Problem subcategory for feedback related to promotional messages")

    // MARK: - Request New Feature Form
    static let requestNewFeatureFormTitle = NSLocalizedString("feedback.request-feature.title", value: "Request a New Feature", comment: "Title for the request new feature feedback form")
    static let requestNewFeatureFormSelectAllThatApply = NSLocalizedString("feedback.request-feature.select-all", value: "Select all that apply", comment: "Instruction text for feature request form")
    static let requestNewFeatureFormCustomIdea = NSLocalizedString("feedback.request-feature.custom-idea", value: "Or share your own feature idea", comment: "Text input section title for custom feature ideas")
    static let requestNewFeatureFormPlaceholder = NSLocalizedString("feedback.request-feature.placeholder", value: "The more details you share, the better!", comment: "Placeholder text for custom feature input")

    // Feature options
    static let featureAdvancedAdBlocking = NSLocalizedString("feedback.feature.advanced-ad-blocking", value: "Advanced ad blocking", comment: "Feature request option")
    static let featureAISupport = NSLocalizedString("feedback.feature.ai-support", value: "AI support", comment: "Feature request option")
    static let featureCastVideo = NSLocalizedString("feedback.feature.cast-video", value: "Cast video/audio", comment: "Feature request option")
    static let featureCustomizeTheme = NSLocalizedString("feedback.feature.customize-theme", value: "Customize browser theme", comment: "Feature request option")
    static let featureDarkModeAllSites = NSLocalizedString("feedback.feature.dark-mode-all-sites", value: "Dark mode on all sites", comment: "Feature request option")
    static let featureImportBookmarkFolders = NSLocalizedString("feedback.feature.import-bookmark-folders", value: "Import bookmarks folders", comment: "Feature request option")
    static let featureImportHistory = NSLocalizedString("feedback.feature.import-history", value: "Import history", comment: "Feature request option")
    static let featureIncognito = NSLocalizedString("feedback.feature.incognito", value: "Incognito", comment: "Feature request option")
    static let featureMoveBrowserButtons = NSLocalizedString("feedback.feature.move-browser-buttons", value: "Move browser buttons", comment: "Feature request option")
    static let featureNewTabPageWidgets = NSLocalizedString("feedback.feature.new-tab-widgets", value: "New tab page widgets", comment: "Feature request option")
    static let featurePasswordManagerExtensions = NSLocalizedString("feedback.feature.password-manager-extensions", value: "Password manager extensions", comment: "Feature request option")
    static let featurePictureInPicture = NSLocalizedString("feedback.feature.picture-in-picture", value: "Picture-in-picture", comment: "Feature request option")
    static let featureReaderMode = NSLocalizedString("feedback.feature.reader-mode", value: "Reader mode", comment: "Feature request option")
    static let featureTabGroups = NSLocalizedString("feedback.feature.tab-groups", value: "Tab groups", comment: "Feature request option")
    static let featureUserProfiles = NSLocalizedString("feedback.feature.user-profiles", value: "User profiles", comment: "Feature request option")
    static let featureVerticalTabs = NSLocalizedString("feedback.feature.vertical-tabs", value: "Vertical tabs", comment: "Feature request option")
    static let featureWebsiteTranslation = NSLocalizedString("feedback.feature.website-translation", value: "Website translation", comment: "Feature request option")

    // Incognito info box
    static let incognitoInfoBoxTitle = NSLocalizedString("feedback.incognito-info.title", value: "Have you tried our Fire Window?", comment: "Title for incognito feature information box")
    static let incognitoInfoBoxDescription = NSLocalizedString("feedback.incognito-info.description", value: "Open the browser menu and select New Fire Window to browse without saving local history, and automatically burn data when you close the window.", comment: "Description text for incognito feature information box")

    // MARK: - Thank You View
    static let thankYouTitle = NSLocalizedString("feedback.thank-you.title", value: "Thanks for your feedback!", comment: "Title for thank you screen after feedback submission")
    static let thankYouMessage = NSLocalizedString("feedback.thank-you.message", value: "Feedback like yours directly influences our product updates and improvements.", comment: "Message for thank you screen after feedback submission")
    static let thankYouSeeWhatsNew = NSLocalizedString("feedback.thank-you.see-whats-new", value: "See what's new in DuckDuckGo", comment: "Link text to see product updates")

    // MARK: - Common Elements
    static let feedbackFormClose = NSLocalizedString("feedback.form.close", value: "Close", comment: "Close button for feedback forms")
    static let feedbackSomethingElse = NSLocalizedString("feedback.something-else", value: "Something else", comment: "Generic option for other feedback items")

    // MARK: - Quit Survey
    static let quitSurveyInitialQuestion = NSLocalizedString("quit-survey.initial-question", value: "How was your experience with the DuckDuckGo browser?", comment: "Question shown in the quit survey dialog asking about user's experience")
    static let quitSurveyPositiveOption = NSLocalizedString("quit-survey.positive-option", value: "Great", comment: "Positive response option in quit survey")
    static let quitSurveyNegativeOption = NSLocalizedString("quit-survey.negative-option", value: "Needs improvement", comment: "Negative response option in quit survey")
    static let quitSurveyCloseAndQuit = NSLocalizedString("quit-survey.close-and-quit", value: "Close and Quit", comment: "Button to close survey and quit the browser")
    static let quitSurveyPositiveTitle = NSLocalizedString("quit-survey.positive-title", value: "Thanks for sharing your thoughts!", comment: "Title shown after positive response in quit survey")
    static func quitSurveyAutoQuitMessage(seconds: Int) -> String {
        let localized = NSLocalizedString("quit-survey.auto-quit-message", value: "The browser will automatically close in %d seconds...", comment: "Message indicating browser will auto-quit. %d is the number of seconds remaining")
        return String(format: localized, seconds)
    }
    static let quitSurveyQuitNow = NSLocalizedString("quit-survey.quit-now", value: "Close Now", comment: "Button to quit immediately")
    static let quitSurveyNegativeTitle = NSLocalizedString("quit-survey.negative-title", value: "Help us understand how we missed the mark", comment: "Title for negative feedback form in quit survey")
    static let quitSurveySelectAllThatApply = NSLocalizedString("quit-survey.select-all-that-apply", value: "Select all that apply", comment: "Instruction text for quit survey feedback options")
    static let quitSurveyTellUsMore = NSLocalizedString("quit-survey.tell-us-more", value: "Tell us more (optional)", comment: "Label for optional text input in quit survey")
    static let quitSurveyTellUsMoreHint = NSLocalizedString("quit-survey.tell-us-more-hint", value: "The more details you share, the better!", comment: "Hint text for optional feedback input")
    static let quitSurveyTextPlaceholder = NSLocalizedString("quit-survey.text-placeholder", value: "Please describe the issues you experienced…", comment: "Placeholder text for feedback text input")
    static let quitSurveyDisclaimer = NSLocalizedString("quit-survey.disclaimer", value: "Reports sent to DuckDuckGo are 100% anonymous and only include your selections above, your message, browser version, and macOS version. Please do not include any personal or identifying information in your feedback.", comment: "Privacy disclaimer in quit survey")
    static let quitSurveySubmitAndQuit = NSLocalizedString("quit-survey.submit-and-quit", value: "Submit and Quit", comment: "Button to submit feedback and quit")
    static let quitSurveySubmitting = NSLocalizedString("quit-survey.submitting", value: "Submitting...", comment: "Button text shown while feedback is being submitted")
    static let quitSurveyAffectedDomainsTitle = NSLocalizedString("quit-survey.affected-domains.title", value: "Which websites have issues? (optional)", comment: "Title for quit survey domain selection screen")
    static let quitSurveyAffectedDomainsFootnote = NSLocalizedString("quit-survey.affected-domains.footnote", value: "Select recent domains from your local browsing history", comment: "Footnote explaining domain list source in quit survey")
    static let quitSurveyAffectedDomainsOther = NSLocalizedString("quit-survey.affected-domains.other", value: "Other", comment: "Other option in quit survey domain list")
    static let quitSurveyAffectedDomainsOtherPlaceholder = NSLocalizedString("quit-survey.affected-domains.other-placeholder", value: "Enter a website address", comment: "Placeholder for the other domain text field in quit survey")

    // Quit survey feedback options
    static let quitSurveyOptionPagesFroze = NSLocalizedString("quit-survey.option.pages-froze", value: "Pages froze", comment: "Quit survey feedback option - site breakage")
    static let quitSurveyOptionPagesLoadedSlowly = NSLocalizedString("quit-survey.option.pages-loaded-slowly", value: "Pages loaded slowly", comment: "Quit survey feedback option - site breakage")
    static let quitSurveyOptionWebsitesDidntWork = NSLocalizedString("quit-survey.option.websites-didnt-work", value: "Websites didn't work", comment: "Quit survey feedback option - site breakage")
    static let quitSurveyOptionBrowserCrashed = NSLocalizedString("quit-survey.option.browser-crashed", value: "Browser crashed", comment: "Quit survey feedback option - performance")
    static let quitSurveyOptionTabsOpenedSlowly = NSLocalizedString("quit-survey.option.tabs-opened-slowly", value: "Tabs opened slowly", comment: "Quit survey feedback option - performance")
    static let quitSurveyOptionSlowedMyComputer = NSLocalizedString("quit-survey.option.slowed-my-computer", value: "Slowed my computer", comment: "Quit survey feedback option - performance")
    static let quitSurveyOptionSlowToOpen = NSLocalizedString("quit-survey.option.slow-to-open", value: "Slow to open", comment: "Quit survey feedback option - performance")
    static let quitSurveyOptionCouldntDisableAI = NSLocalizedString("quit-survey.option.couldnt-disable-ai", value: "Couldn't disable AI", comment: "Quit survey feedback option - AI")
    static let quitSurveyOptionHardToFindSettings = NSLocalizedString("quit-survey.option.hard-to-find-settings", value: "Hard to find settings", comment: "Quit survey feedback option - UI")
    static let quitSurveyOptionNoPasswordManagerExtensions = NSLocalizedString("quit-survey.option.no-password-manager-extensions", value: "No password manager extensions", comment: "Quit survey feedback option - features/extensions")
    static let quitSurveyOptionAdBlockerDidntWork = NSLocalizedString("quit-survey.option.ad-blocker-didnt-work", value: "Ad blocker didn't work", comment: "Quit survey feedback option - features/extensions")
    static let quitSurveyOptionOnboardingWasntHelpful = NSLocalizedString("quit-survey.option.onboarding-wasnt-helpful", value: "Onboarding wasn't helpful", comment: "Quit survey feedback option - onboarding")
    static let quitSurveyOptionBenefitsUnclear = NSLocalizedString("quit-survey.option.benefits-unclear", value: "Benefits unclear", comment: "Quit survey feedback option - value proposition")
    static let quitSurveyOptionPrivacyConcerns = NSLocalizedString("quit-survey.option.privacy-concerns", value: "Privacy concerns", comment: "Quit survey feedback option - value proposition")
    static let quitSurveyOptionJustTryingItOut = NSLocalizedString("quit-survey.option.just-trying-it-out", value: "Just trying it out", comment: "Quit survey feedback option - value proposition")
    static let quitSurveyOptionSignInHassles = NSLocalizedString("quit-survey.option.sign-in-hassles", value: "Sign in hassles", comment: "Quit survey feedback option - ecosystem")
    static let quitSurveyOptionNoWebsiteTranslations = NSLocalizedString("quit-survey.option.no-website-translations", value: "No website translations", comment: "Quit survey feedback option - features/extensions")
    static let quitSurveyOptionIssueImportingMyStuff = NSLocalizedString("quit-survey.option.issue-importing-my-stuff", value: "Issue importing my stuff", comment: "Quit survey feedback option - onboarding")
    static let quitSurveyOptionSomethingElse = NSLocalizedString("quit-survey.option.something-else", value: "Something else", comment: "Quit survey feedback option for other issues")

    static let otherBookmarksImportedFolderTitle = NSLocalizedString("bookmarks.imported.other.folder.title", value: "Other bookmarks", comment: "Name of the \"Other bookmarks\" folder imported from other browser")
    static let mobileBookmarksImportedFolderTitle = NSLocalizedString("bookmarks.imported.mobile.folder.title", value: "Mobile bookmarks", comment: "Name of the \"Mobile bookmarks\" folder imported from other browser")
    static let bookmarksImportedFolderTitle = NSLocalizedString("bookmarks.imported.folder.title", value: "Bookmarks", comment: "Name of the \"Bookmarks\" folder for bookmarks imported from other browser")
    static let bookmarksMenuImportedFolderTitle = NSLocalizedString("bookmarks.imported.menu.folder.title", value: "Bookmarks menu", comment: "Name of the \"Bookmarks menu\" folder imported from other browser")

    static let zoom = NSLocalizedString("zoom", value: "Zoom", comment: "Menu with Zooming commands")
    static let resetZoom = NSLocalizedString("reset-zoom", value: "Reset", comment: "Button that allows the user to reset the zoom level of the browser page")

    static let emailOptionsMenuItem = NSLocalizedString("email.optionsMenu", value: "Email Protection", comment: "Menu item email feature")
    static let emailOptionsMenuCreateAddressSubItem = NSLocalizedString("email.optionsMenu.createAddress", value: "Generate Private Duck Address", comment: "Create an email alias sub menu item")
    static let emailOptionsMenuTurnOffSubItem = NSLocalizedString("email.optionsMenu.turnOff", value: "Disable Email Protection Autofill", comment: "Disable email sub menu item")
    static let emailOptionsMenuTurnOnSubItem = NSLocalizedString("email.optionsMenu.turnOn", value: "Enable Email Protection", comment: "Sub menu item to enable Email Protection")
    static let privateEmailCopiedToClipboard = NSLocalizedString("email.copied", value: "New address copied to your clipboard", comment: "Notification that the Private email address was copied to clipboard after the user generated a new address")
    static let vpnWasUninstalled = NSLocalizedString("vpn.uninstalled", value: "DuckDuckGo VPN was uninstalled", comment: "Notification that the DuckDuckGo VPN was uninstalled")
    static let emailOptionsMenuManageAccountSubItem = NSLocalizedString("email.optionsMenu.manageAccount", value: "Manage Account", comment: "Manage private email account sub menu item")

    static let newFolder = NSLocalizedString("folder.optionsMenu.newFolder", value: "New Folder", comment: "Option for creating a new folder")
    static let renameFolder = NSLocalizedString("folder.optionsMenu.renameFolder", value: "Rename Folder", comment: "Option for renaming a folder")
    static let deleteFolder = NSLocalizedString("folder.optionsMenu.deleteFolder", value: "Delete Folder", comment: "Option for deleting a folder")
    static let newBookmarkDialogBookmarkNameTitle = NSLocalizedString("add.bookmark.name", value: "Name:", comment: "New bookmark folder dialog folder name field heading")

    static let updateBookmark = NSLocalizedString("bookmark.update", value: "Update Bookmark", comment: "Option for updating a bookmark")

    static let failedToOpenExternally = NSLocalizedString("open.externally.failed", value: "The app required to open that link can’t be found", comment: "’Link’ is link on a website, it couldn't be opened due to the required app not being found")

    // MARK: Permission
    static let locationPermissionAuthorizationFormat = NSLocalizedString("permission.authorization.location",
                                                                         value: "“%@“ website would like to use your current location.",
                                                                         comment: "Popover asking for domain %@ to use location")
    static let microphonePermissionAuthorizationFormat = NSLocalizedString("permission.authorization.microphone",
                                                                           value: "“%@“ website would like to use your microphone.",
                                                                           comment: "Popover asking for domain %@ to use the microphone")
    static let duckAiVoiceChatMicrophonePrompt = NSLocalizedString("permission.authorization.microphone.duckai-voice-chat",
                                                                   value: "Duck.ai voice chat requires microphone access.",
                                                                   comment: "Prompt shown in the OS-microphone-disabled popover when the user starts voice chat on Duck.ai")
    static let duckAiDictationMicrophonePrompt = NSLocalizedString("permission.authorization.microphone.duckai-dictation",
                                                                   value: "Duck.ai dictation requires microphone access.",
                                                                   comment: "Prompt shown in the OS-microphone-disabled popover when the user starts dictation on Duck.ai")
    static let devicePermissionAuthorizationFormat = NSLocalizedString("permission.authorization.format",
                                                                       value: "Allow “%@“ to use your %@ once?",
                                                                       comment: "Popover asking for domain %@ to use camera/mic (%@)")
    static let notificationPermissionAuthorizationFormat = NSLocalizedString("permission.authorization.notifications.format",
                                                                             value: "Allow “%@“ to send you notifications?",
                                                                             comment: "Popover asking for domain %@ to send notifications")
    static let permissionMenuHeaderDeviceFormat = NSLocalizedString("permission.menu-header.device.format",
                                                                    value: "Allow “%@” to use your %@?",
                                                                    comment: "Menu header for permission settings for domain %@ to use camera/mic/location (%@)")
    static let popupWindowsPermissionAuthorizationFormat = NSLocalizedString("permission.authorization.popups.format",
                                                                             value: "Allow “%@” to open a pop-up window?",
                                                                             comment: "Popover asking for domain %@ to open a pop-up window")
    static let permissionMenuHeaderPopupWindowsFormat = NSLocalizedString("permission.authorization.popups.menu-header",
                                                                          value: "Allow “%@” to open pop-up windows?",
                                                                          comment: "Popover asking for domain %@ to open pop-up windows")
    static let externalSchemePermissionAuthorizationFormat = NSLocalizedString("permission.authorization.externalScheme.format",
                                                                               value: "“%@” would like to open this link in %@",
                                                                               comment: "Popover asking for domain %@ to open link in External App (%@)")
    static let externalSchemePermissionAuthorizationNoDomainFormat = NSLocalizedString("permission.authorization.externalScheme.empty.format",
                                                                                       value: "Open this link in %@?",
                                                                                       comment: "Popover asking to open link in External App (%@)")

    static let permissionAlwaysAllowOnDomainCheckbox = NSLocalizedString("dashboard.permission.allow.on", value: "Always allow on", comment: "Permission Popover 'Always allow on' (for domainName) checkbox")

    static let permissionMicrophone = NSLocalizedString("permission.microphone", value: "Microphone", comment: "Microphone input media device name")
    static let permissionCamera = NSLocalizedString("permission.camera", value: "Camera", comment: "Camera input media device name")
    static let permissionCameraAndMicrophone = NSLocalizedString("permission.cameraAndmicrophone", value: "Camera and Microphone", comment: "camera and microphone input media devices name")
    static let permissionGeolocation = NSLocalizedString("permission.geolocation", value: "Location", comment: "User's Geolocation permission access name")
    static let permissionPopups = NSLocalizedString("permission.popups", value: "Pop-ups", comment: "Open pop-up windows permission access name")
    static let permissionNotification = NSLocalizedString("permission.notification", value: "Notifications", comment: "Web notifications permission access name")

    static let permissionReloadToEnable = NSLocalizedString("permission.reloadPage", value: "Reload to ask permission again", comment: "Reload webpage to ask for input media device access permission again")

    static let permissionAllowExternalSchemeFormat = NSLocalizedString("permission.allow.externalScheme.format", value: "Allow “%@“ to open %@", comment: "Allow to open External Link (%@ 2) to open on current domain (%@ 1)")
    static let permissionMenuHeaderExternalSchemeFormat = NSLocalizedString("permission.allow.externalScheme.menu-header", value: "Allow the %@ to open “%@” links", comment: "Allow the App Name(%@ 1) to open “URL Scheme”(%@ 2) links")

    static let permissionAppPermissionDisabledFormat = NSLocalizedString("permission.disabled.app", value: "%@ access is disabled for %@", comment: "The app (DuckDuckGo: %@ 2) has no access permission to (%@ 1) media device")
    static let permissionGeolocationServicesDisabled = NSLocalizedString("permission.disabled.system", value: "System location services are disabled", comment: "Geolocation Services are disabled in System Preferences")
    static let permissionOpenSystemSettings = NSLocalizedString("permission.open.settings", value: "Open System Settings", comment: "Open System Settings (to re-enable permission for the App) (macOS 13 and above)")

    static func permissionPopupTitle(count: Int) -> String {
        let format = NSLocalizedString("permission.popup.title", value: "Blocked %d pop-ups", comment: "Title showing number of blocked pop-ups")
        return String.localizedStringWithFormat(format, count)
    }
    static let permissionPopupOpenFormat = NSLocalizedString("permission.popup.open.format",
                                                             value: "Open “%@”",
                                                             comment: "Menu action to open the blocked pop-up at the specified URL")
    static let permissionPopupAllowPopupsForPage = NSLocalizedString("permission.popup.allow.popups.page",
                                                                     value: "Only allow pop-ups for this visit",
                                                                     comment: "Option to temporarily allow pop-ups for the current page during this visit until it reloads")

    static let permissionExternalSchemeOpenFormat = NSLocalizedString("permission.externalScheme.open.format", value: "Open %@", comment: "Open %@ App Name")
    static let permissionPopupBlockedPopover = NSLocalizedString("permission.popup.blocked.popover", value: "Pop-Up Blocked", comment: "Text of popover warning the user that a pop-up has been blocked")
    static let permissionPopupOpenButton = NSLocalizedString("permission.popup.open.button", value: "Open", comment: "Button to open a blocked pop-up")
    static let permissionPopupAllowPopupsButton = NSLocalizedString("permission.popup.allow.popups.button", value: "Allow Pop-ups", comment: "Button to allow pop-ups when blocked popup has no URL")
    static let permissionPopupLearnMoreLink = NSLocalizedString("permission.popup.learn-more.link", value: "Learn more about location services", comment: "Text of link that leads to web page with more informations about location services.")
    static let permissionPopupAllowButton = NSLocalizedString("permission.popup.allow.button", value: "Allow", comment: "Button that the user can use to authorise a web site to for, for example access location or camera and microphone etc.")

    static let permissionPopupDenyButton = NSLocalizedString("permission.popup.deny.button", value: "Deny", comment: "Button that denies permission for this request only")
    static let permissionPopupAlwaysDenyButton = NSLocalizedString("permission.popup.always.deny.button", value: "Never Allow", comment: "Button that denies permission and remembers the decision for future requests")
    static let permissionPopupAlwaysAllowButton = NSLocalizedString("permission.popup.always.allow.button", value: "Always Allow", comment: "Button that grants permission and remembers the decision for future requests")

    static let privacyDashboardPermissionAsk = NSLocalizedString("dashboard.permission.ask", value: "Ask every time", comment: "Privacy Dashboard: Website should always Ask for permission for input media device access")
    static let privacyDashboardPermissionAlwaysAllow = NSLocalizedString("dashboard.permission.allow", value: "Always allow", comment: "Privacy Dashboard: Website can always access input media device")
    static let privacyDashboardPermissionAlwaysDeny = NSLocalizedString("dashboard.permission.deny", value: "Always deny", comment: "Privacy Dashboard: Website can never access input media device")
    static let permissionPopoverDenyButton = NSLocalizedString("permission.popover.deny", value: "Deny", comment: "Permission Popover: Deny Website input media device access")

    // Two-step permission authorization (geolocation)
    static let permissionSystemLocationEnable = NSLocalizedString("permission.system.location.enable", value: "Enable System Location", comment: "Button to enable system location services")
    static let permissionSystemLocationWaiting = NSLocalizedString("permission.system.location.waiting", value: "Waiting for system permission…", comment: "Text shown while waiting for user to respond to system location permission dialog")
    static let permissionSystemLocationEnabled = NSLocalizedString("permission.system.location.enabled", value: "System location enabled!", comment: "Text shown after system location permission has been granted")
    static let permissionSystemLocationDisabled = NSLocalizedString("permission.system.location.disabled", value: "System location disabled. Turn it on in ", comment: "Text shown when system location was previously denied. Followed by a link to System Settings")
    static let permissionSystemSettingsLocation = NSLocalizedString("permission.system.settings.location", value: "System Settings → Privacy", comment: "Link text to open System Settings Privacy section for location")
    static let permissionSystemMicrophoneDisabled = NSLocalizedString("permission.system.microphone.disabled", value: "System microphone access disabled. Turn it on in ", comment: "Text shown when system microphone access was previously denied. Followed by a link to System Settings")
    static let permissionSystemSettingsMicrophone = NSLocalizedString("permission.system.settings.microphone", value: "System Settings → Privacy", comment: "Link text to open System Settings Privacy section for microphone")
    static let permissionSystemNotificationEnable = NSLocalizedString("permission.system.notification.enable", value: "Enable System Notifications", comment: "Button to enable system notifications")
    static let permissionSystemNotificationWaiting = NSLocalizedString("permission.system.notification.waiting", value: "Waiting for system permission…", comment: "Text shown while waiting for user to respond to system notification permission dialog")
    static let permissionSystemNotificationEnabled = NSLocalizedString("permission.system.notification.enabled", value: "System notifications enabled!", comment: "Text shown after system notification permission has been granted")
    static let permissionRestartApp = NSLocalizedString("permission.restart.app", value: "Restart the DuckDuckGo application", comment: "Text shown when app restart is required for permission changes to take effect")
    static let permissionGeolocationPromptFormat = NSLocalizedString("permission.geolocation.prompt.format", value: "Allow “%@“ to use your current location once?", comment: "Prompt asking if domain %@ can use location once")
    static let permissionPopupNeverAllowButton = NSLocalizedString("permission.popup.never.allow.button", value: "Never Allow", comment: "Button that denies permission and remembers the decision for future requests")

    // Permission Center
    static let permissionCenterTitle = NSLocalizedString("permission.center.title", value: "Permissions for “%@”", comment: "Title for permission center popover, %@ is the domain name")
    static let permissionCenterAlwaysAsk = NSLocalizedString("permission.center.always.ask", value: "Always ask", comment: "Permission center dropdown option to always ask for permission")
    static let permissionCenterAlwaysAllow = NSLocalizedString("permission.center.always.allow", value: "Always allow", comment: "Permission center dropdown option to always allow permission")
    static let permissionCenterNeverAllow = NSLocalizedString("permission.center.never.allow", value: "Never allow", comment: "Permission center dropdown option to never allow permission")
    static let permissionCenterExternalSchemeDescription = NSLocalizedString("permission.center.external.scheme.description", value: "%@ to open “%@” links", comment: "Description for external scheme permission, first %@ is domain, second %@ is scheme name")
    static let permissionCenterExternalApps = NSLocalizedString("permission.center.external.apps", value: "External apps", comment: "Permission center header for external app permissions")
    static let permissionCenterExternalSchemeFormat = NSLocalizedString("permission.center.external.scheme.format", value: "Open “%@” links", comment: "Format for external scheme row, %@ is scheme name like mailto or sms")
    static let permissionCenterSystemNotificationDisabled = NSLocalizedString("permission.center.system.notification.disabled", value: "To allow notifications, first enable them in", comment: "Warning shown when system notifications are disabled but user has allowed the site")
    static let permissionCenterSystemNotificationNotDetermined = NSLocalizedString("permission.center.system.notification.not.determined", value: "System notifications disabled.", comment: "Warning shown when system notification permission has not been requested yet")
    static let permissionCenterTurnOnNotifications = NSLocalizedString("permission.center.turn.on.notifications", value: "Turn them on", comment: "Link text to request system notification permission")
    static let permissionCenterSystemSettingsNotifications = NSLocalizedString("permission.center.system.settings.notifications", value: "System Settings → Notifications → DuckDuckGo", comment: "Link text to open System Settings Notifications panel")
    static let permissionPopoverSystemNotificationDisabled = NSLocalizedString("permission.popover.system.notification.disabled", value: "First, you need to turn on browser notifications in", comment: "Warning shown in permission popover when system notifications are disabled")
    static let permissionPopoverSystemNotificationDisabledStandalone = NSLocalizedString("permission.popover.system.notification.disabled.standalone", value: "System notifications disabled. Turn them on in", comment: "Warning shown in standalone system-disabled permission view")
    static let permissionCenterResetTooltip = NSLocalizedString("permission.center.reset.tooltip", value: "Remove permission", comment: "Tooltip for the remove permission button in permission center")
    static let permissionCenterReloadMessage = NSLocalizedString("permission.center.reload.message", value: "Reload for changes to take effect", comment: "Message shown in permission center when permissions have been changed and reload is needed")
    static let permissionCenterReloadButton = NSLocalizedString("permission.center.reload.button", value: "Reload", comment: "Button to reload the page to apply permission changes")
    static let permissionCenterAutoplayDisclaimerTitle = NSLocalizedString("permission.center.autoplay.disclaimer.title", value: "Video autoplay", comment: "Title of the informational card explaining autoplay blocking in the Permission Center")
    static let permissionCenterAutoplayDisclaimerMessage = NSLocalizedString("permission.center.autoplay.disclaimer.message", value: "DuckDuckGo stops videos with sound from autoplaying on most sites. You can change settings for this site here, and for all sites in", comment: "Explains the Autoplay behavior the Permission Center")
    static let permissionCenterAutoplayDisclaimerWebsitePermissionsLink = NSLocalizedString("permission.center.autoplay.disclaimer.website-permissions.link", value: "Settings → Website Permissions → Autoplay.", comment: "Clickable label in the autoplay disclaimer UI that opens the Website Permissions settings pane")

    static let permissionsSection = NSLocalizedString("preferences.permissions.section", value: "Permissions", comment: "Section header for the Permissions section in General preferences")
    static let autoplayMovedCaption = NSLocalizedString("preferences.autoplay.moved.caption", value: "Autoplay settings moved to %@.", comment: "Caption in General preferences telling the user where the autoplay setting now lives, %@ is the name of the Website Permissions settings pane and is a link to it")
    static let autoplayModeAllowAll = NSLocalizedString("preferences.autoplay.mode.allow-all", value: "Video and audio", comment: "Autoplay mode: allow all media to autoplay")
    static let autoplayModeBlockAudio = NSLocalizedString("preferences.autoplay.mode.block-audio", value: "Stop videos with sound", comment: "Autoplay mode: allow video but block audio autoplay (default)")
    static let autoplayModeBlockAll = NSLocalizedString("preferences.autoplay.mode.block-all", value: "Never", comment: "Autoplay mode: block all media autoplay")
    static let permissionAutoplay = NSLocalizedString("permission.autoplay", value: "Autoplay", comment: "Display name for the autoplay permission type in Permission Center")

    static let privacyDashboardPopupsAlwaysAsk = NSLocalizedString("dashboard.popups.ask", value: "Notify", comment: "Make pop-up windows always request permission for the current domain")

    static let settings = NSLocalizedString("settings", value: "Settings", comment: "Menu item for opening settings")

    static let general = NSLocalizedString("preferences.general", value: "General", comment: "Title of the option to show the General preferences")
    static let sync = NSLocalizedString("preferences.sync", value: "Sync & Backup", comment: "Title of the option to show the Sync preferences")
    static let syncAutoLockPrompt = NSLocalizedString("preferences.sync.auto-lock-prompt", value: "Unlock device to setup Sync & Backup", comment: "Reason for auth when setting up Sync")
    static let syncLoginNotificationTitle = NSLocalizedString("sync.login-notification.title", value: "Sync & Backup Activity", comment: "Title of the local notification for new Sync logins")
    static let syncLoginNotificationBody = NSLocalizedString("sync.login-notification.body", value: "A new device has been added to Sync & Backup.", comment: "Notification for one new Sync login")
    static let syncLoginNotificationPluralBody = NSLocalizedString("sync.login-notification.plural-body", value: "New devices have been added to Sync & Backup.", comment: "Notification for multiple new Sync logins in one poll")

    static let syncPairingV2ConfirmationTitle = NSLocalizedString("sync.pairing-v2.confirmation.title", value: "Sync new device?", comment: "Title of the dialog to confirm sync setup with another device")
    static let syncPairingV2ConfirmationAction = NSLocalizedString("sync.pairing-v2.confirmation.action", value: "Sync Now", comment: "Caption for a button to confirm sync setup with another device")
    static let syncPairingV2UnknownPeerName = NSLocalizedString("sync.pairing-v2.unknown-peer-name", value: "the other device", comment: "Fallback device name for confirmation dialogs")
    static func syncPairingV2ConfirmationMessage(_ peerName: String, isThirdPartyPeer: Bool) -> String {
        let message = isThirdPartyPeer ? NSLocalizedString(
            "sync.pairing-v2.confirmation.third-party.message",
            value: "\"%@\" will be able to access your synced Duck.ai chats.",
            comment: "Message for the dialog to confirm sync setup with a third-party device")
        : NSLocalizedString(
            "sync.pairing-v2.confirmation.ddg.message",
            value: "\"%@\" will be able to access your synced DuckDuckGo passwords, autofill data, and Duck.ai chats.",
            comment: "Message for the dialog to confirm sync setup with another DuckDuckGo device")
        return String(format: message, peerName)
    }

    // Confirmation shown when closing the Sync setup dialog while a device is still being connected.
    static let syncCloseSetupConfirmationMessage = NSLocalizedString("sync.close-setup-v2.confirmation.message", value: "Closing this window will stop connecting Sync & Backup.", comment: "Message of the confirmation shown when closing the Sync setup dialog before the devices finished connecting")
    static let syncCloseSetupConfirmationTitleImproved = NSLocalizedString("sync.close-setup-improved.confirmation.title", value: "Are you sure you want to cancel?", comment: "Title of the confirmation shown when closing the Sync setup dialog before the devices finished connecting")
    static let syncCloseSetupConfirmationConfirmActionImproved = NSLocalizedString("sync.close-setup-improved.confirmation.confirm-action", value: "Confirm", comment: "Button that confirms closing the Sync setup dialog before the devices finished connecting")
    static let syncCloseSetupConfirmationGoBackActionImproved = NSLocalizedString("sync.close-setup-improved.confirmation.go-back-action", value: "Go Back", comment: "Button that dismisses the confirmation and returns to the Sync setup dialog")
    static let syncBookmarkPausedAlertTitle = NSLocalizedString("alert.sync-bookmarks-paused-title", value: "Bookmark Sync is Paused", comment: "Title for alert shown when sync bookmarks paused for too many items")
    static let syncBookmarkPausedAlertDescription = NSLocalizedString("alert.sync-bookmarks-paused-description", value: "You've reached the maximum number of bookmarks. Please delete some bookmarks to resume sync.", comment: "Description for alert shown when sync bookmarks paused for too many items")
    static let syncCredentialsPausedAlertTitle = NSLocalizedString("alert.sync-credentials-paused-title", value: "Password Sync is Paused", comment: "Title for alert shown when sync credentials paused for too many items")
    static let syncCredentialsPausedAlertDescription = NSLocalizedString("alert.sync-credentials-paused-description", value: "You've reached the maximum number of passwords. Please delete some passwords to resume sync.", comment: "Description for alert shown when sync credentials paused for too many items")
    static let syncCreditCardsPausedAlertTitle = NSLocalizedString("alert.sync-credit-cards-paused-title", value: "Credit Cards Sync is Paused", comment: "Title for alert shown when sync credit cards paused for too many items")
    static let syncCreditCardsPausedAlertDescription = NSLocalizedString("alert.sync-credit-cards-paused-description", value: "You've reached the maximum number of credit cards. Please delete some to resume sync.", comment: "Description for alert shown when sync credit cards paused for too many items")
    static let syncIdentitiesPausedAlertTitle = NSLocalizedString("alert.sync-identities-paused-title", value: "Identities Sync is Paused", comment: "Title for alert shown when sync identities paused for too many items")
    static let syncIdentitiesPausedAlertDescription = NSLocalizedString("alert.sync-identities-paused-description", value: "You've reached the maximum number of identities. Please delete some to resume sync.", comment: "Description for alert shown when sync identities paused for too many items")
    static let syncPausedTitle = NSLocalizedString("alert.sync.warning.sync-paused", value: "Sync & Backup is Paused", comment: "Title of the warning message")
    static let syncUnavailableMessage = NSLocalizedString("alert.sync.warning.sync-unavailable-message", value: "Sorry, but Sync & Backup is currently unavailable. Please try again later.", comment: "Data syncing unavailable warning message")
    static let syncUnavailableMessageUpgradeRequired = NSLocalizedString("alert.sync.warning.data-syncing-disabled-upgrade-required", value: "Sorry, but Sync & Backup is no longer available in this app version. Please update DuckDuckGo to the latest version to continue.", comment: "Data syncing unavailable warning message")
    static let syncErrorAlertTitle = NSLocalizedString("alert.sync-error-title", value: "Sync Error", comment: "Title for alert shown when sync error occurs")
    static let syncPausedAlertTitle = NSLocalizedString("alert.sync-paused-title", value: "Sync is Paused", comment: "Title for alert shown when sync paused for an error")
    static let syncInvalidLoginAlertDescription = NSLocalizedString("alert.sync-invalid-login-error-description", value: "Sync has been paused. If you want to continue syncing this device, reconnect using another device or your recovery code.", comment: "Description for alert shown when sync error occurs because of invalid login credentials")
    static let syncTooManyRequestsAlertDescription = NSLocalizedString("alert.sync-too-many-requests-error-description", value: "Sync & Backup is temporarily unavailable.", comment: "Description for alert shown when sync error occurs because of too many requests")
    static let syncBookmarksBadRequestAlertDescription = NSLocalizedString("alert.sync-bookmarks-bad-data-error-description", value: "Some bookmarks are formatted incorrectly or too long and were not synced.", comment: "Description for alert shown when sync error occurs because of bad data")
    static let syncCredentialsBadRequestAlertDescription = NSLocalizedString("alert.sync-credentials-bad-data-error-description", value: "Some passwords are formatted incorrectly or too long and were not synced.", comment: "Description for alert shown when sync error occurs because of bad data")
    static let syncCreditCardsBadRequestAlertDescription = NSLocalizedString("alert.sync-credit-cards-bad-data-error-description", value: "Some credit cards are formatted incorrectly or too long and were not synced.", comment: "Description for alert shown when sync error occurs because of bad data")
    static let syncIdentitiesBadRequestAlertDescription = NSLocalizedString("alert.sync-identities-bad-data-error-description", value: "Some identities are formatted incorrectly or too long and were not synced.", comment: "Description for alert shown when sync error occurs because of bad data")
    static let syncErrorAlertAction  = NSLocalizedString("alert.sync-error-action", value: "Sync Settings", comment: "Sync error alert action button title, takes the user to the sync settings page.")

    // Sync Errors
    static let syncLimitExceededTitle = NSLocalizedString("prefrences.sync.limit-exceeded-title", value: "Sync Paused", comment: "Title for sync limits exceeded warning")
    static let syncErrorTitle = NSLocalizedString("alert.sync.warning.sync-error", value: "Sync Error", comment: "Title of the warning message that tells the user that there was an error with the sync feature.")
    static let bookmarksLimitExceededDescription = NSLocalizedString("prefrences.sync.bookmarks-limit-exceeded-description", value: "You've reached the maximum number of bookmarks. Please delete some to resume sync.", comment: "Description for sync bookmarks limits exceeded warning")
    static let credentialsLimitExceededDescription = NSLocalizedString("prefrences.sync.credentials-limit-exceeded-description", value: "You've reached the maximum number of passwords. Please delete some to resume sync.", comment: "Description for sync credentials limits exceeded warning")
    static let creditCardsLimitExceededDescription = NSLocalizedString("prefrences.sync.credit-cards-limit-exceeded-description", value: "You've reached the maximum number of credit cards. Please delete some to resume sync.", comment: "Description for sync credit cards limits exceeded warning")
    static let identitiesLimitExceededDescription = NSLocalizedString("prefrences.sync.identities-limit-exceeded-description", value: "You've reached the maximum number of identities. Please delete some to resume sync.", comment: "Description for sync identities limits exceeded warning")
    static let invalidLoginCredentialErrorDescription = NSLocalizedString("prefrences.sync.invalid-login-description", value: "Sync encountered an error. Try disabling sync on this device and then reconnect using another device or your recovery code.", comment: "Description invalid credentials error when syncing.")
    static let tooManyRequestsErrorDescription = NSLocalizedString("prefrences.sync.bookmarks.too-many-requests", value: "Sync & Backup is temporarily unavailable.", comment: "Description of too many requests error when syncing.")
    static let syncBookmarksBadRequestErrorDescription = NSLocalizedString("prefrences.sync.bad.request.description", value: "Some bookmarks are formatted incorrectly or too long and were not synced.", comment: "Description of incorrectly formatted data error when syncing.")
    static let syncCredentialsBadRequestErrorDescription = NSLocalizedString("prefrences.sync.credentials.bad.request.description", value: "Some passwords are formatted incorrectly or too long and were not synced.", comment: "Description of incorrectly formatted data error when syncing.")
    static let syncCreditCardsBadRequestErrorDescription = NSLocalizedString("prefrences.sync.credit-cards.bad.request.description", value: "Some credit cards are formatted incorrectly or too long and were not synced.", comment: "Description of incorrectly formatted data error when syncing.")
    static let syncIdentitiesBadRequestErrorDescription = NSLocalizedString("prefrences.sync.identities.bad.request.description", value: "Some identities are formatted incorrectly or too long and were not synced.", comment: "Description of incorrectly formatted data error when syncing.")

    static let privacyProtections = NSLocalizedString("preferences.privacy-protections", value: "Privacy Protections", comment: "The section header in Preferences representing browser features related to privacy protection")
    static let subscriptionSettingsHeader = NSLocalizedString("preferences.subscription.header", value: "DuckDuckGo Subscription", comment: "The section header in Preferences representing subscription features")
    static let mainSettings = NSLocalizedString("preferences.main-settings", value: "Main Settings", comment: "Section header in Preferences for main settings")
    static let duckduckgoOnOtherPlatforms = NSLocalizedString("preferences.duckduckgo-on-other-platforms", value: "DuckDuckGo on Other Platforms", comment: "Button presented to users to navigate them to our product page which presents all other products for other platforms")
    static let defaultBrowser = NSLocalizedString("preferences.default-browser", value: "Default Browser", comment: "Title of the option to show the Default Browser Preferences")
    static let privateSearch = NSLocalizedString("preferences.private-search", value: "Private Search", comment: "Title of the option to show the Private Search preferences")
    static let appearance = NSLocalizedString("preferences.appearance", value: "Appearance", comment: "Title of the option to show the Appearance preferences")
    static let dataClearing = NSLocalizedString("preferences.data-clearing", value: "Data Clearing", comment: "Title of the option to show the Data Clearing preferences")
    static let websitePermissions = NSLocalizedString("preferences.website-permissions", value: "Website Permissions", comment: "Title of the option to show Website Permissions")
    static let websitePermissionsRecentsSection = NSLocalizedString("preferences.website-permissions.recents", value: "Recents", comment: "Section header above the most recently changed website permissions")
    static let websitePermissionsExternalAppFormat = NSLocalizedString("preferences.website-permissions.external-app.format", value: "Open “%@”", comment: "Label for an external app permission row, %@ is the app name such as Mail")
    static let websitePermissionsRemovePermission = NSLocalizedString("preferences.website-permissions.remove", value: "Remove", comment: "Accessibility label for the button that removes a saved website permission")
    static let websitePermissionsBack = NSLocalizedString("preferences.website-permissions.back", value: "Back", comment: "Accessibility label for the button returning to Website Permissions")
    static let websitePermissionsWebsites = NSLocalizedString("preferences.website-permissions.websites", value: "Websites", comment: "Header above saved website permissions")
    static let websitePermissionsSearchPlaceholder = NSLocalizedString("preferences.website-permissions.search.placeholder", value: "Search…", comment: "Placeholder in the Website Permissions search field")
    static let websitePermissionsClearSearch = NSLocalizedString("preferences.website-permissions.search.clear", value: "Clear search", comment: "Accessibility label for the button that clears Website Permissions search")
    static let websitePermissionsLocalFile = NSLocalizedString("preferences.website-permissions.local-file", value: "Local file", comment: "Shown instead of a website name for permissions requested by local files")
    static let websitePermissionsEmpty = NSLocalizedString("preferences.website-permissions.empty", value: "No websites saved yet.", comment: "Empty state for a Website Permissions category")
    static let websitePermissionsNoResults = NSLocalizedString("preferences.website-permissions.no-results", value: "No matches. Try a different search term.", comment: "Search result when no website permission matches the search query")
    static let websitePermissionsDecisionAccessibilityLabel = NSLocalizedString("preferences.website-permissions.decision.accessibility", value: "Permission for %@", comment: "Accessibility label for a website permission decision menu, %@ is the domain")
    static let websitePermissionsRemovePermissionAccessibilityLabel = NSLocalizedString("preferences.website-permissions.remove.accessibility", value: "Remove permission for %@", comment: "Accessibility label for a button that removes a website permission, %@ is the domain")
    static let websitePermissionsDefaultSection = NSLocalizedString("preferences.website-permissions.default", value: "Default", comment: "Header above the radio group choosing the default behavior for a website permission")
    static let websitePermissionsAskEachTime = NSLocalizedString("preferences.website-permissions.decision.ask-each-time", value: "Ask each time", comment: "Website permission option that prompts on every request")
    static let websitePermissionsDefaultAccessibilityLabel = NSLocalizedString("preferences.website-permissions.default.accessibility", value: "Default behavior for %@", comment: "Accessibility label for the default behavior radio group, %@ is the permission name")
    // MARK: - Duck.ai browser tool permission prompt

    static let browserToolInUse = NSLocalizedString("browser-tool.in-use", value: "Duck.ai is using a browser tool", comment: "Tooltip on the tab bar icon shown while Duck.ai runs a browser tool")
    static let browserToolPermissionAllowOnce = NSLocalizedString("browser-tool.permission.allow-once", value: "Allow once", comment: "Duck.ai browser tool permission prompt button that lets one tool call run")
    static let browserToolPermissionTitleListOpenTabs = NSLocalizedString("browser-tool.permission.title.list-open-tabs", value: "Allow Duck.ai to see your open tabs?", comment: "Duck.ai browser tool permission prompt title")
    static let browserToolPermissionTitleSearchHistory = NSLocalizedString("browser-tool.permission.title.search-history", value: "Allow Duck.ai to search your browsing history?", comment: "Duck.ai browser tool permission prompt title")
    static let browserToolPermissionTitleReadTabContent = NSLocalizedString("browser-tool.permission.title.read-tab-content", value: "Allow Duck.ai to read the content of this tab?", comment: "Duck.ai browser tool permission prompt title")
    static let browserToolPermissionTitleReadOtherTabContent = NSLocalizedString("browser-tool.permission.title.read-other-tab-content", value: "Allow Duck.ai to read the content of another tab?", comment: "Duck.ai browser tool permission prompt title")
    static let browserToolPermissionTitleFindInPage = NSLocalizedString("browser-tool.permission.title.find-in-page", value: "Allow Duck.ai to use Find in Page on this tab?", comment: "Duck.ai browser tool permission prompt title")
    static let browserToolPermissionTitleFindInOtherTab = NSLocalizedString("browser-tool.permission.title.find-in-other-tab", value: "Allow Duck.ai to use Find in Page on another tab?", comment: "Duck.ai browser tool permission prompt title")
    static let browserToolPermissionTitleSearchDownloads = NSLocalizedString("browser-tool.permission.title.search-downloads", value: "Allow Duck.ai to search your downloads?", comment: "Duck.ai browser tool permission prompt title")
    static let browserToolPermissionTitleSearchBookmarks = NSLocalizedString("browser-tool.permission.title.search-bookmarks", value: "Allow Duck.ai to search your bookmarks?", comment: "Duck.ai browser tool permission prompt title")
    static let browserToolPermissionTitleCloseTabs = NSLocalizedString("browser-tool.permission.title.close-tabs", value: "Allow Duck.ai to close tabs?", comment: "Duck.ai browser tool permission prompt title")
    static let browserToolPermissionTitlePinTab = NSLocalizedString("browser-tool.permission.title.pin-tab", value: "Allow Duck.ai to pin a tab?", comment: "Title of the prompt asking to let Duck.ai pin a tab")
    static let browserToolPermissionTitleOpenTab = NSLocalizedString("browser-tool.permission.title.open-tab", value: "Allow Duck.ai to open a new tab?", comment: "Title of the prompt asking to let Duck.ai open a new tab")
    static let browserToolPermissionTitleBookmarkTab = NSLocalizedString("browser-tool.permission.title.bookmark-tab", value: "Allow Duck.ai to bookmark a tab?", comment: "Title of the prompt asking to let Duck.ai bookmark a tab")
    static let browserToolPermissionTitleSwitchToTab = NSLocalizedString("browser-tool.permission.title.switch-to-tab", value: "Allow Duck.ai to switch to another tab?", comment: "Title of the prompt asking to let Duck.ai switch tabs")
    static let browserToolPermissionTitleHighlightInPage = NSLocalizedString("browser-tool.permission.title.highlight-in-page", value: "Allow Duck.ai to highlight text on this page?", comment: "Title of the prompt asking to let Duck.ai highlight text on a page")
    static let browserToolAccessTitle = NSLocalizedString("browser-tool.access.title", value: "Allow Duck.ai to do the following:", comment: "Title of the prompt Duck.ai shows once for the browser tools it expects to use in a chat. The tools are listed under it.")
    static let browserToolAccessDetail = NSLocalizedString("browser-tool.access.detail", value: "Duck.ai can take these actions without asking again in this chat, until you close the browser.", comment: "Text under the title of the prompt Duck.ai shows once for the browser tools a chat will use")
    static let browserToolAccessAllow = NSLocalizedString("browser-tool.access.allow", value: "Allow in This Chat", comment: "Button in the Duck.ai browser tools prompt that allows the listed tools in the current chat until the browser quits")
    static let browserToolAccessDontAllow = NSLocalizedString("browser-tool.access.dont-allow", value: "Don't Allow", comment: "Button in the Duck.ai browser tools prompt that refuses the listed tools this time, without remembering the choice")
    static let browserToolAccessUndo = NSLocalizedString("browser-tool.access.undo", value: "Undo", comment: "Link in the Duck.ai browser tools prompt that puts back every tool the user took out of it")
    static func browserToolAccessRemoveTool(toolName: String) -> String {
        let localized = NSLocalizedString("browser-tool.access.remove-tool", value: "Don't allow %@", comment: "Tooltip and accessibility label of the X button beside one tool in the Duck.ai browser tools prompt. It takes that tool out of the ones being allowed. Parameter is the tool name, e.g. Read Tab Content")
        return String(format: localized, toolName)
    }
    static func browserToolAccessRemovedNote(toolNames: String) -> String {
        let localized = NSLocalizedString("browser-tool.access.removed-note", value: "Duck.ai won’t %@ this time.", comment: "Shown in the Duck.ai browser tools prompt after the user takes tools out of it. Parameter is the tools' names joined with or, e.g. Read Tab Content or List Open Tabs. Followed by an Undo link")
        return String(format: localized, toolNames)
    }
    static let browserToolPermissionTitleOther = NSLocalizedString("browser-tool.permission.title.other", value: "Allow Duck.ai to use a browser tool?", comment: "Duck.ai browser tool permission prompt title")
    static let browserToolPermissionDetailListOpenTabs = NSLocalizedString("browser-tool.permission.detail.list-open-tabs", value: "It will see the title and address of each tab in this window.", comment: "Duck.ai browser tool permission prompt: what the tool will see")
    static let browserToolPermissionDetailSearchHistory = NSLocalizedString("browser-tool.permission.detail.search-history", value: "It will see sites you've visited, including before this chat.", comment: "Duck.ai browser tool permission prompt: what the tool will see")
    static let browserToolPermissionDetailReadTabContent = NSLocalizedString("browser-tool.permission.detail.read-tab-content", value: "It will see the page's title, address, and text.", comment: "Duck.ai browser tool permission prompt: what the tool will see")
    static let browserToolPermissionDetailReadOtherTabContent = NSLocalizedString("browser-tool.permission.detail.read-other-tab-content", value: "It will see that tab's title, address and text.", comment: "Duck.ai browser tool permission prompt: what the tool will see")
    static let browserToolPermissionDetailFindInPage = NSLocalizedString("browser-tool.permission.detail.find-in-page", value: "It will see short snippets around each match.", comment: "Duck.ai browser tool permission prompt: what the tool will see")
    static let browserToolPermissionDetailFindInOtherTab = NSLocalizedString("browser-tool.permission.detail.find-in-other-tab", value: "It will see that tab's title, address and short snippets around each match.", comment: "Duck.ai browser tool permission prompt: what the tool will see")
    static let browserToolPermissionDetailSearchDownloads = NSLocalizedString("browser-tool.permission.detail.search-downloads", value: "It will see the names and source addresses of files you've downloaded.", comment: "Duck.ai browser tool permission prompt: what the tool will see")
    static let browserToolPermissionDetailSearchBookmarks = NSLocalizedString("browser-tool.permission.detail.search-bookmarks", value: "It will see the titles, addresses and folders of your bookmarks.", comment: "Duck.ai browser tool permission prompt: what the tool will see")
    static let browserToolPermissionDetailCloseTabs = NSLocalizedString("browser-tool.permission.detail.close-tabs", value: "It will close tabs in this window. Pinned tabs stay open.", comment: "Duck.ai browser tool permission prompt: what the tool will do")
    static let browserToolSettingsTitle = NSLocalizedString("browser-tool.settings.title", value: "Browser Access", comment: "Title of the settings section for what Duck.ai can do in the browser")
    static let browserToolSettingsCaption = NSLocalizedString("browser-tool.settings.caption", value: "Choose what actions Duck.ai can take in the browser, and whether it can act without asking for permission each time. These settings apply to every site and chat.", comment: "Caption of the settings section for what Duck.ai can do in the browser")
    static let browserToolSettingsManage = NSLocalizedString("browser-tool.settings.manage", value: "Manage…", comment: "Button in Settings > AI Features that opens the Browser Access window")
    static let browserToolSettingsRowCaption = NSLocalizedString("browser-tool.settings.row-caption", value: "Choose what actions Duck.ai can take in the browser.", comment: "Caption of the Browser Access row in Settings > AI Features")
    static let browserToolSettingsResetAll = NSLocalizedString("browser-tool.settings.reset-all", value: "Reset All", comment: "Button that resets every browser tool permission to its default")
    static let browserToolSettingsReset = NSLocalizedString("browser-tool.settings.reset", value: "Reset to default", comment: "Accessibility label of the button that resets one browser tool permission to its default")
    static func browserToolSettingsReset(toolName: String) -> String {
        let localized = NSLocalizedString("browser-tool.settings.reset-tool", value: "Reset %@ to default", comment: "Accessibility label of the button that resets one browser tool permission to its default. Parameter is the tool name, e.g. Search Downloads")
        return String(format: localized, toolName)
    }
    static let browserToolPanelScope = NSLocalizedString("browser-tool.panel.scope", value: "These apply to every site and chat.", comment: "Note at the bottom of the Browser Permissions panel opened from the Duck.ai button menu")
    static let browserToolPanelAllDefault = NSLocalizedString("browser-tool.panel.all-default", value: "All browser permissions are back to their defaults.", comment: "Note at the bottom of the Browser Permissions panel once every browser tool permission is back to its default")
    static let browserToolPanelManageInSettings = NSLocalizedString("browser-tool.panel.manage-in-settings", value: "Manage in Settings", comment: "Link in the Browser Permissions panel that opens the Browser Permissions section in Settings")
    static let browserToolPanelClose = NSLocalizedString("browser-tool.panel.close", value: "Close Browser Access", comment: "Tooltip of the tab bar button that closes the Browser Permissions panel")
    static let browserToolSettingsTitleReadTabContent = NSLocalizedString("browser-tool.settings.read-tab-content.title", value: "Read Tab Content", comment: "Name of a browser tool Duck.ai can use, in settings")
    static let browserToolSettingsDetailReadTabContent = NSLocalizedString("browser-tool.settings.read-tab-content.detail", value: "Read the title, address, and text of a tab.", comment: "What a browser tool lets Duck.ai do, in settings")
    static let browserToolSettingsTitleListOpenTabs = NSLocalizedString("browser-tool.settings.list-open-tabs.title", value: "List Open Tabs", comment: "Name of a browser tool Duck.ai can use, in settings")
    static let browserToolSettingsDetailListOpenTabs = NSLocalizedString("browser-tool.settings.list-open-tabs.detail", value: "See the title and address of each open tab.", comment: "What a browser tool lets Duck.ai do, in settings")
    static let browserToolSettingsTitleFindInPage = NSLocalizedString("browser-tool.settings.find-in-page.title", value: "Find in Page", comment: "Name of a browser tool Duck.ai can use, in settings")
    static let browserToolSettingsDetailFindInPage = NSLocalizedString("browser-tool.settings.find-in-page.detail", value: "Find text on a page and see short snippets around each match.", comment: "What a browser tool lets Duck.ai do, in settings")
    static let browserToolSettingsTitleSearchHistory = NSLocalizedString("browser-tool.settings.search-history.title", value: "Search Browsing History", comment: "Name of a browser tool Duck.ai can use, in settings")
    static let browserToolSettingsDetailSearchHistory = NSLocalizedString("browser-tool.settings.search-history.detail", value: "Search the sites you’ve visited, including before this chat.", comment: "What a browser tool lets Duck.ai do, in settings")
    static let browserToolSettingsTitleBookmarkTab = NSLocalizedString("browser-tool.settings.bookmark-tab.title", value: "Bookmark Page", comment: "Name of a browser tool Duck.ai can use, in settings")
    static let browserToolSettingsDetailBookmarkTab = NSLocalizedString("browser-tool.settings.bookmark-tab.detail", value: "Bookmark pages and add bookmark folders.", comment: "What a browser tool lets Duck.ai do, in settings")
    static let browserToolSettingsTitleCloseTabs = NSLocalizedString("browser-tool.settings.close-tabs.title", value: "Close Tabs", comment: "Name of a browser tool Duck.ai can use, in settings")
    static let browserToolSettingsDetailCloseTabs = NSLocalizedString("browser-tool.settings.close-tabs.detail", value: "Close tabs you ask it to. Pinned tabs stay open.", comment: "What a browser tool lets Duck.ai do, in settings")
    static let browserToolSettingsTitleHighlightInPage = NSLocalizedString("browser-tool.settings.highlight-in-page.title", value: "Highlight in Page", comment: "Name of a browser tool Duck.ai can use, in settings")
    static let browserToolSettingsDetailHighlightInPage = NSLocalizedString("browser-tool.settings.highlight-in-page.detail", value: "Highlight text on a page so it’s easy to spot.", comment: "What a browser tool lets Duck.ai do, in settings")
    static let browserToolSettingsTitleOpenTab = NSLocalizedString("browser-tool.settings.open-tab.title", value: "Open Tab", comment: "Name of a browser tool Duck.ai can use, in settings")
    static let browserToolSettingsDetailOpenTab = NSLocalizedString("browser-tool.settings.open-tab.detail", value: "Open a page in a new tab.", comment: "What a browser tool lets Duck.ai do, in settings")
    static let browserToolSettingsTitlePinTab = NSLocalizedString("browser-tool.settings.pin-tab.title", value: "Pin Tabs", comment: "Name of a browser tool Duck.ai can use, in settings")
    static let browserToolSettingsDetailPinTab = NSLocalizedString("browser-tool.settings.pin-tab.detail", value: "Pin tabs to the start of the tab bar.", comment: "What a browser tool lets Duck.ai do, in settings")
    static let browserToolSettingsTitleSearchBookmarks = NSLocalizedString("browser-tool.settings.search-bookmarks.title", value: "Search Bookmarks", comment: "Name of a browser tool Duck.ai can use, in settings")
    static let browserToolSettingsDetailSearchBookmarks = NSLocalizedString("browser-tool.settings.search-bookmarks.detail", value: "Search your bookmarks and their folders.", comment: "What a browser tool lets Duck.ai do, in settings")
    static let browserToolSettingsTitleSearchDownloads = NSLocalizedString("browser-tool.settings.search-downloads.title", value: "Search Downloads", comment: "Name of a browser tool Duck.ai can use, in settings")
    static let browserToolSettingsDetailSearchDownloads = NSLocalizedString("browser-tool.settings.search-downloads.detail", value: "Search the names and sources of files you’ve downloaded.", comment: "What a browser tool lets Duck.ai do, in settings")
    static let browserToolSettingsTitleSwitchToTab = NSLocalizedString("browser-tool.settings.switch-to-tab.title", value: "Switch to Tab", comment: "Name of a browser tool Duck.ai can use, in settings")
    static let browserToolSettingsDetailSwitchToTab = NSLocalizedString("browser-tool.settings.switch-to-tab.detail", value: "Bring one of your open tabs to the front.", comment: "What a browser tool lets Duck.ai do, in settings")

    static let websitePermissionsPromptAllowThisVisit = NSLocalizedString("permission.prompt.allow-this-visit", value: "Allow this visit", comment: "Permission prompt button that grants a website permission until the page is reloaded or closed")
    static let websitePermissionsPromptLocationFormat = NSLocalizedString("permission.prompt.location.format", value: "“%@” wants to know your location", comment: "Permission prompt title, %@ is the domain asking for the user's location")
    static let websitePermissionsPromptDeviceFormat = NSLocalizedString("permission.prompt.device.format", value: "“%1$@” wants to use your %2$@", comment: "Permission prompt title, %1$@ is the domain and %2$@ is camera, microphone, or camera and microphone")
    static let websitePermissionsPromptNotificationsFormat = NSLocalizedString("permission.prompt.notifications.format", value: "“%@” wants to send you notifications", comment: "Permission prompt title, %@ is the domain asking to send notifications")
    static let websitePermissionsPromptSystemCameraRequired = NSLocalizedString("permission.prompt.system.camera.required", value: "DuckDuckGo needs your system's permission to share your camera with sites.", comment: "Permission prompt message shown after allowing a site when macOS hasn't asked for camera access yet")
    static let websitePermissionsPromptSystemMicrophoneRequired = NSLocalizedString("permission.prompt.system.microphone.required", value: "DuckDuckGo needs your system's permission to share your microphone with sites.", comment: "Permission prompt message shown after allowing a site when macOS hasn't asked for microphone access yet")
    static let websitePermissionsPromptSystemCameraAndMicrophoneRequired = NSLocalizedString("permission.prompt.system.camera-and-microphone.required", value: "DuckDuckGo needs your system's permission to share your camera and microphone with sites.", comment: "Permission prompt message shown after allowing a site when macOS hasn't asked for camera or microphone access yet")
    static let websitePermissionsPromptSystemCameraOff = NSLocalizedString("permission.prompt.system.camera.off", value: "Camera is turned off for DuckDuckGo in System Settings.", comment: "Permission prompt message shown after allowing a site when camera access is off in macOS System Settings")
    static let websitePermissionsPromptSystemMicrophoneOff = NSLocalizedString("permission.prompt.system.microphone.off", value: "Microphone is turned off for DuckDuckGo in System Settings.", comment: "Permission prompt message shown after allowing a site when microphone access is off in macOS System Settings")
    static let websitePermissionsPromptSystemLocationRequired = NSLocalizedString("permission.prompt.system.location.required", value: "DuckDuckGo needs your system's permission to share your location with sites.", comment: "Permission prompt message shown after allowing a site when macOS hasn't asked for location access yet")
    static let websitePermissionsPromptSystemNotificationsRequired = NSLocalizedString("permission.prompt.system.notifications.required", value: "DuckDuckGo needs your system's permission to show notifications from sites.", comment: "Permission prompt message shown after allowing a site when macOS hasn't asked for notification access yet")
    static let websitePermissionsPromptSystemLocationOff = NSLocalizedString("permission.prompt.system.location.off", value: "Location is turned off for DuckDuckGo in System Settings.", comment: "Permission prompt message shown after allowing a site when location access is off in macOS System Settings")
    static let websitePermissionsPromptSystemNotificationsOff = NSLocalizedString("permission.prompt.system.notifications.off", value: "Notifications are turned off for DuckDuckGo in System Settings.", comment: "Permission prompt message shown after allowing a site when notifications are off in macOS System Settings")
    static let websitePermissionsPromptRequestSystemPermission = NSLocalizedString("permission.prompt.system.request", value: "Request Permission", comment: "Permission prompt button that shows the macOS permission prompt")
    static let websitePermissionsPromptWaitingForSystemPermission = NSLocalizedString("permission.prompt.system.waiting", value: "Waiting for request…", comment: "Disabled permission prompt button shown while the macOS permission prompt is open")
    static let websitePermissionsPromptOpenSystemSettings = NSLocalizedString("permission.prompt.system.open-settings", value: "Open Settings", comment: "Permission prompt button that opens macOS System Settings")
    static let webTrackingProtection = NSLocalizedString("preferences.web-tracking-protection", value: "Web Tracking Protection", comment: "Title of the option to show the Web Tracking Protection preferences")
    static let threatProtection = NSLocalizedString("preferences.threat-protection", value: "Threat Protection", comment: "Title of the option to show the Threat Protection preferences")
    static let threatProtectionCaption = NSLocalizedString("preferences.threat-protection.caption", value: "DuckDuckGo's enhanced protections stop common threats while keeping your connection secure.", comment: "Caption of the option to show the Threat Protection preferences")
    static let scamBlockerTitle = NSLocalizedString("preferences.scam-blocker.title", value: "Scam Blocker", comment: "Title of the section of a setting page that shows Scam Blocking preferences (weather warning in case of scam sites)")
    static let scamBlockerToggleLabel = NSLocalizedString("preferences.scam-blocker.toggle-label", value: "Warn on sites flagged for scams, phishing, or malware", comment: "Label for toggle that enables or disables scam, phishing, and malware site warnings")
    static let scamBlockerToggleCaption = NSLocalizedString("preferences.scam-blocker.toggle-caption", value: "Disabling this feature can put your personal information at risk.", comment: "Caption explaining the risk of disabling scam blocker protection")
    static let smarterEncryptionTitle = NSLocalizedString("preferences.smarter-encryption.title", value: "Smarter Encryption", comment: "Title of the section of a setting page that shows Smarter Encryption preferences")
    static let statusIndicatorAlwaysOn = NSLocalizedString("preferences.status-indicator.always-on", value: "Always On", comment: "Status indicator of a browser privacy protection feature.")
    static let smarterEncryptionDescription = NSLocalizedString("preferences.smarter-encryption.description", value: "Automatically upgrades links to HTTPS whenever possible.", comment: "Description explaining the Smarter Encryption feature")
    static let emailProtectionPreferences = NSLocalizedString("preferences.email-protection", value: "Email Protection", comment: "Title of the option to show the Email Protection preferences")
    static let autofillEnabledFor = NSLocalizedString("preferences.autofill-enabled-for", value: "Autofill enabled in this browser for:", comment: "Label presented before the email account in email protection preferences")

    static let vpn = NSLocalizedString("preferences.vpn", value: "VPN", comment: "Title of the option to show the VPN preferences")
    static let personalInformationRemoval = NSLocalizedString("preferences.personalInformationRemoval", value: "Personal Information Removal", comment: "Title of the option to show the Personal Information Removal preferences")
    static let paidAIChat = NSLocalizedString("preferences.paidAIChat", value: "Duck.ai", comment: "Title of the option to show the Duck.ai Pro preferences")
    static let identityTheftRestoration = NSLocalizedString("preferences.identityTheftRestoration", value: "Identity Theft Restoration", comment: "Title of the option to show the Identity Theft Restoration preferences")
    static let subscriptionSettings = NSLocalizedString("preferences.subscriptionSettings", value: "Subscription Settings", comment: "Title of the option to show the Subscription Settings preferences")
    static let subscriberOffers = NotLocalizedString("preferences.subscriberOffers", value: "Subscriber Offers", comment: "Title of a settings sidebar item in the DuckDuckGo Subscription section. Opens a web page listing exclusive offers from partner companies that are available to subscribers.")
    static let duckPlayer = NSLocalizedString("preferences.duck-player", value: "Duck Player", comment: "Title of the option to show the Duck Player browser preferences")
    static let youTubeAdBlocking = NSLocalizedString("preferences.youtube-ad-blocking", value: "Ad Blocking", comment: "Title of the option to show the Ad Blocking preferences")
    static let adBlockingDescription = NSLocalizedString("preferences.ad-blocking.header.description", value: "Blocks trackers before they load, effectively eliminating tracking ads. DuckDuckGo never sees the videos or sites you view.", comment: "Description of the Ad Blocking feature at the top of the Ad Blocking settings page, followed by a Learn More link")
    static let adBlockingYouTubeSectionHeader = NSLocalizedString("preferences.ad-blocking.youtube-section-title", value: "YouTube", comment: "Section header for YouTube-specific settings on the Ad Blocking settings page")
    static let youTubeAdBlockingExplanation = NSLocalizedString("preferences.youtube-ad-blocking.explanation", value: "DuckDuckGo blocks video ads on YouTube, so you can watch videos without interruption.", comment: "Explanation of the YouTube Ad Blocking feature")
    static let youTubeAdBlockingExplanationWithSegmentSkip = NSLocalizedString("preferences.youtube-ad-blocking.explanation.with-segment-skip", value: "DuckDuckGo blocks video ads on YouTube, so you can watch videos without interruption.", comment: "Explanation of the YouTube settings section when Skip Sponsored Content is available")
    static let youTubeAdBlockingToggle = NSLocalizedString("preferences.youtube-ad-blocking.toggle", value: "Block ads on YouTube", comment: "Toggle label for enabling YouTube ad blocking")
    static let youTubeAdBlockingDisabledUntilRelaunch = NSLocalizedString("preferences.youtube-ad-blocking.disabled-until-relaunch", value: "Disabled until relaunch.", comment: "Sub-line shown below the YouTube Ad Blocking toggle when the user has temporarily disabled ad blocking for the current app session")
    static let youTubeAdBlockUnavailableTitle = NSLocalizedString("preferences.youtube-ad-blocking.unavailable.title", value: "YouTube Ad Blocking Unavailable", comment: "Title of the message shown when YouTube Ad Blocking is currently unavailable due to remote changes")
    static let youTubeAdBlockUnavailableMessage = NSLocalizedString("preferences.youtube-ad-blocking.unavailable.message", value: "Ad Blocking has been affected by recent changes to YouTube. We're working to fix these issues and appreciate your understanding.", comment: "Body text of the message shown when YouTube Ad Blocking is currently unavailable due to remote changes")
    static let youTubeAdBlockingPopoverAlwaysOn = NSLocalizedString("preferences.youtube-ad-blocking.popover.always-on", value: "Always on", comment: "YouTube Ad Block popover dropdown option that keeps ad blocking always on")
    static let youTubeAdBlockingPopoverDisableUntilRelaunch = NSLocalizedString("preferences.youtube-ad-blocking.popover.disable-until-relaunch", value: "Disable until relaunch", comment: "YouTube Ad Block popover dropdown option that disables ad blocking for the current app session only")
    static let youTubeAdBlockingPopoverAlwaysOff = NSLocalizedString("preferences.youtube-ad-blocking.popover.always-off", value: "Always off", comment: "YouTube Ad Block popover dropdown option that keeps ad blocking always off")
    static let youTubeAdBlockingPopoverRowTitle = NSLocalizedString("preferences.youtube-ad-blocking.popover.row-title", value: "YouTube Ad Blocking", comment: "Title row in the YouTube Ad Blocking address bar popover, next to the on/off dropdown")
    static let youTubeAdBlockingPopoverRowDescription = NSLocalizedString("preferences.youtube-ad-blocking.popover.row-description", value: "If you encounter video playback issues, disabling Ad Blocking may fix the issue.", comment: "Description below the on/off dropdown in the YouTube Ad Blocking address bar popover")
    static let youTubeAdBlockingPopoverBreakageReportTitle = NSLocalizedString("preferences.youtube-ad-blocking.popover.breakage-report.title", value: "YouTube Ad Blocking not working?", comment: "Title of the breakage report card shown in the YouTube Ad Blocking popover after the user disables ad blocking")
    static let youTubeAdBlockingPopoverBreakageReportSendButton = NSLocalizedString("preferences.youtube-ad-blocking.popover.breakage-report.send-button", value: "Send Report", comment: "Button label that sends a breakage report from the YouTube Ad Blocking popover")
    static let youTubeAdBlockingPopoverBreakageReportDescription = NSLocalizedString("preferences.youtube-ad-blocking.popover.breakage-report.description", value: "Send an anonymous report to DuckDuckGo and help make ad blocking better for everyone!", comment: "Description below the breakage report send button in the YouTube Ad Blocking popover")
    static let youTubeAdBlockingToggleFooter = NSLocalizedString("preferences.youtube-ad-blocking.toggle.disclaimer", value: "When on, DuckDuckGo will anonymously detect YouTube errors to improve the experience for everyone.", comment: "Disclaimer shown below the YouTube ad blocking toggle")
    static let segmentSkipTitle = NSLocalizedString("preferences.segment-skip.title", value: "Skip sponsored content", comment: "Label of the setting that skips sponsored segments in YouTube videos, shown in Settings")
    static let segmentSkipPopoverTitle = NSLocalizedString("preferences.segment-skip.popover.title", value: "Skip Sponsored Content", comment: "Label of the setting that skips sponsored segments in YouTube videos, shown in the YouTube address bar popover")
    static let segmentSkipDescription = NSLocalizedString("preferences.segment-skip.description", value: "Skips paid promotions within YouTube videos.", comment: "Description below the Skip Sponsored Content setting in Settings and the YouTube address bar popover")
    static let segmentSkipDisclaimer = NSLocalizedString("preferences.segment-skip.disclaimer", value: "When on, DuckDuckGo will anonymously detect sponsor blocking interference or YouTube errors to improve the experience for everyone.", comment: "Disclaimer below the Skip Sponsored Content setting in Settings")
    static let segmentSkipPopoverDisclaimer = NSLocalizedString("preferences.segment-skip.popover.disclaimer", value: "When on, DuckDuckGo will anonymously detect sponsor blocking interference to improve the experience for everyone.", comment: "Disclaimer below the Skip Sponsored Content setting in the YouTube address bar popover")
    static let segmentSkipOptionAlways = NSLocalizedString("preferences.segment-skip.option.always", value: "Always", comment: "Skip Sponsored Content option: always skip sponsored segments automatically")
    static let segmentSkipOptionAskToSkip = NSLocalizedString("preferences.segment-skip.option.ask-to-skip", value: "Ask to skip", comment: "Skip Sponsored Content option: show a Skip button on sponsored segments")
    static let segmentSkipOptionNever = NSLocalizedString("preferences.segment-skip.option.never", value: "Never", comment: "Skip Sponsored Content option in the YouTube address bar popover: never skip sponsored segments")
    static let youTubeAdBlockingLearnMoreButton = NSLocalizedString("preferences.youtube-ad-blocking.learn-more", value: "Learn More", comment: "Learn more button shown below the YouTube ad blocking toggle description")
    static let youTubeAdBlockingTooltip = NSLocalizedString("tooltip.youtube-ad-blocking.show", value: "YouTube Ad Blocking", comment: "Tooltip for the YouTube Ad Blocking address bar button")
    static let about = NSLocalizedString("preferences.about", value: "About", comment: "Title of the option to show the About screen")
    static let aiFeatures = NSLocalizedString("preferences.aiFeatures", value: "AI Features", comment: "Title of the option to show AI features in preferences")
    static let duckAIShortcuts = NSLocalizedString("preferences.duck-ai-shortcuts", value: "Duck.ai Shortcuts", comment: "Title of a subsection in preferences containing shortcut preferences")
    static let accessibility = NSLocalizedString("preferences.accessibility", value: "Accessibility", comment: "Title of the option to show the Accessibility browser preferences")
    static let cookiePopUpProtection = NSLocalizedString("preferences.cookie-pop-up-protection", value: "Cookie Pop-Up Protection", comment: "Title of the option to show the Cookie Pop-Up Protection preferences")
    static let downloads = NSLocalizedString("preferences.downloads", value: "Downloads", comment: "Title of the downloads browser preferences")
    static let support = NSLocalizedString("preferences.support", value: "Support", comment: "Open support page")

    static let isDefaultBrowser = NSLocalizedString("preferences.default-browser.active", value: "DuckDuckGo is your default browser", comment: "Indicate that the browser is the default")
    static let isNotDefaultBrowser = NSLocalizedString("preferences.default-browser.inactive", value: "DuckDuckGo is not your default browser.", comment: "Indicate that the browser is not the default")
    static let makeDefaultBrowser = NSLocalizedString("preferences.default-browser.button.make-default", value: "Make DuckDuckGo Default…", comment: "represents a prompt message asking the user to make DuckDuckGo their default browser.")
    static let shortcuts = NSLocalizedString("preferences.shortcuts", value: "Shortcuts", comment: "Name of the preferences section related to shortcuts")
    static let isAddedToDock = NSLocalizedString("preferences.is-added-to-dock", value: "DuckDuckGo is added to the Dock.", comment: "Indicates that the browser is added to the macOS system Dock")
    static let isNotAddedToDock = NSLocalizedString("preferences.not-added-to-dock", value: "DuckDuckGo is not added to the Dock.", comment: "Indicate that the browser is not added to macOS system Dock")
    static let addToDock = NSLocalizedString("preferences.add-to-dock", value: "Add to Dock", comment: "Action button to add the app to the Dock")
    static let addDuckDuckGoToDock = NSLocalizedString("preferences.add-DuckDuckGo-to-dock", value: "Add DuckDuckGo To Dock", comment: "Action button to add the app to the Dock")
    static let addToDockInstructions = NSLocalizedString("preferences.add-to-dock.instructions", value: "Get quick access to protected browsing. Add DuckDuckGo to your Dock.", comment: "Instructions for adding the app to the Dock")
    static var addToDockInstructionsCaption: String {
        NSLocalizedString("preferences.add-to-dock.instructions-caption.markdown",
                          value: "Hold control and click the DuckDuckGo icon, then choose **Options > Keep in Dock**.",
                          comment: "Instructions for adding the app to the Dock. Contains markdown for bold text.")
    }
    static let addToDockShowMeHow = NSLocalizedString("preferences.add-to-dock.show-me-how", value: "Show Me How", comment: "Opens a short video demonstrating how to add the app to the Dock")

    static let onStartup = NSLocalizedString("preferences.on-startup", value: "On Startup", comment: "Name of the preferences section related to app startup")
    static let reopenAllWindowsFromLastSession = NSLocalizedString("preferences.reopen-windows", value: "Reopen all windows and tabs from last session", comment: "Option to control session restoration")
    static let showHomePage = NSLocalizedString("preferences.show-home", value: "Open a new window", comment: "Option to control session startup")
    static let openANew = NSLocalizedString("preferences.startup.open-a-new", value: "Open a new", comment: "Label for startup window type selection")
    static let window = NSLocalizedString("preferences.startup.window", value: "Window", comment: "Option for regular window type")
    static let fireWindow = NSLocalizedString("preferences.fire-window-section", value: "Fire Window", comment: "Section title for Fire Window preferences")
    static let openFireWindowByDefault = NSLocalizedString("preferences.open-fire-window-by-default", value: "Open Fire Window by default", comment: "Option to make all new windows Fire Windows")

    static func openFireWindowByDefaultExplanation(newFireWindowShortcut: String, newRegularWindowShortcut: String) -> String {
        let localized = NSLocalizedString("preferences.open-fire-window-by-default.explanation",
                                          value: "Open Fire Windows by default when opening new windows (%@). You can still open a regular browser window when this setting is on (%@).",
                                          comment: "Explanation for the option to make all new windows Fire Windows. The %@ will be replaced with a keyboard shortcut for opening new Fire Windows and regular Windows (e.g. '⌘N' and '⇧⌘N').")
        return String(format: localized, newFireWindowShortcut, newRegularWindowShortcut)
    }

    static let pinnedTabs = NSLocalizedString("preferences-pinned-tabs.title", value: "Pinned tabs are", comment: "Beginning of the setting for pinned tabs. It's either 'Pinned tabs are shared across all windows' or 'Pinned tabs are different in each window'")
    static let pinnedTabsWarningTitle = NSLocalizedString("preferences-pinned-tabs-warning-title", value: "Are you sure you want to share pinned tabs across all windows?", comment: "Title of warning before switching from per window pinned tabs to shared pinned tabs")
    static let pinnedTabsWarningMessage = NSLocalizedString("preferences-pinned-tabs-warning-message", value: "This can only be undone by switching back to \"Separate in each window\" and manually pinning the tabs in each window again.", comment: "Content of warning before switching from per window pinned tabs to shared pinned tabs")
    static let pinnedTabsDiscoveryPopoverTitle = NSLocalizedString("pinned-tabs.discovery.popover.title", value: "New Pinned Tab Settings", comment: "Title for pinned tabs discovery dialog")
    static let pinnedTabsDiscoveryPopoverMessage = NSLocalizedString("pinned-tabs.discovery.popover.message", value: "You can now choose to have shared or separate pinned tabs across multiple browser windows.", comment: "Info message to users about option to adjust behavior of pinned tabs")
    static let pinnedTabsDiscoveryPopoverMessage2 = NSLocalizedString("pinned-tabs.discovery.popover.message.2", value: "You can change this anytime in Settings.", comment: "Info message to users about option to adjust behavior of pinned tabs")
    static let pinnedTabsDiscoveryPopoverShared = NSLocalizedString("pinned-tabs.discovery.popover.shared", value: "Keep Shared Pinned Tabs", comment: "Button to close the popover")
    static let pinnedTabsDiscoveryPopoverSeparate = NSLocalizedString("pinned-tabs.discovery.popover.separate", value: "Use Separate Pinned Tabs", comment: "Button opening Settings")

    static let homePage = NSLocalizedString("preferences-homepage.title", value: "Homepage", comment: "Title for Homepage section in settings")
    static let homePageDescription = NSLocalizedString("preferences-homepage.description", value: "When navigating home or opening new windows.", comment: "Homepage behavior description")
    static let newTab = NSLocalizedString("preferences-homepage-newTab", value: "New Tab page", comment: "Option to open a new tab")
    static let specificPage = NSLocalizedString("preferences-homepage-customPage", value: "Specific page", comment: "Option to control Specific Home Page")
    static let setPage = NSLocalizedString("preferences-homepage-set-page", value: "Set Page…", comment: "Option to control the Specific Page")

    static let setHomePage = NSLocalizedString("preferences-homepage-set-homePage", value: "Set Homepage", comment: "Set Homepage dialog title")
    static let addressLabel = NSLocalizedString("preferences-homepage-address", value: "Address:", comment: "Homepage address field label")

    static let tabs = NSLocalizedString("preferences-tabs.title", value: "Tabs", comment: "Title for tabs section in settings")
    static let showTabsInSidebar = NSLocalizedString("preferences.appearance.show.tabs.vertically", value: "Show tabs vertically", comment: "Appearance setting that replaces the horizontal tab bar with a vertical list of tabs at the side of the window")
    static let preferNewTabsToWindows = NSLocalizedString("preferences-tabs.prefer.new.tabs.to.windows", value: "Open links in new tabs instead of new windows whenever possible", comment: "Option to prefer opening new tabs instead of windows when opening links")
    static let switchToNewTabWhenOpened = NSLocalizedString("preferences-tabs.switch.tab.when.opened", value: "When opening links, switch to the new tab or window immediately", comment: "Option to switch to a new tab/window when it is opened")
    static let newTabPositionTitle = NSLocalizedString("preferences-tabs.new.tab.position.title", value: "When creating a new tab", comment: "Title for new tab positioning")

    static func newTabPositionMode(for position: NewTabPosition) -> String {
        switch position {
        case .atEnd:
            return NSLocalizedString("context.menu.new.tab.mode.at.end", value: "Add to the right of other tabs", comment: "Preferences > Tabs > At end of list")
        case .nextToCurrent:
            return NSLocalizedString("context.menu.new.tab.mode.next.to.current", value: "Add to the right of the current tab", comment: "Preferences > Tabs > Next to current tab")
        }
    }

    static func pinnedTabsMode(for mode: PinnedTabsMode) -> String {
        switch mode {
        case .shared:
            return NSLocalizedString("pinned.tabs.mode.shared", value: "Shared across all windows", comment: "Preferences > Tabs > Pinned tabs are shared across all windows")
        case .separate:
            return NSLocalizedString("pinned.tabs.mode.separate", value: "Separate in each window", comment: "Preferences > Tabs > Pinned tabs are different in each window")
        }
    }

    static func homeButtonMode(for position: HomeButtonPosition) -> String {
        switch position {
        case .hidden:
            return NSLocalizedString("context.menu.home.button.mode.hide", value: "Hide", comment: "Preferences > Home Button > None item")
        case .left:
            return NSLocalizedString("context.menu.home.button.mode.left", value: "Show left of the back button", comment: "Preferences > Home Button > left position item")
        case .right:
            return NSLocalizedString("context.menu.home.button.mode.right", value: "Show right of the reload button", comment: "Preferences > Home Button > right position item")
        }
    }

    static let theme = NSLocalizedString("preferences.appearance.theme", value: "Theme", comment: "Theme preferences")
    static let themeLight = NSLocalizedString("preferences.appearance.theme.light", value: "Light", comment: "In the preferences for themes, the option to select for activating light mode in the app.")
    static let themeDark = NSLocalizedString("preferences.appearance.theme.dark", value: "Dark", comment: "In the preferences for themes, the option to select for activating dark mode in the app.")
    static let themeSystem = NSLocalizedString("preferences.appearance.theme.system", value: "System", comment: "In the preferences for themes, the option to select for use the change the mode based on the system preferences.")
    static let themeReset = NSLocalizedString("preferences.appearance.theme.reset", value: "Reset Theme", comment: "In the preferences for themes, the option to reset to the Default Theme Colors.")
    static let syncAppIconWithTheme = NSLocalizedString("preferences.appearance.sync-app-icon-with-theme", value: "Change app icon to match theme", comment: "Checkbox option to sync the app icon with the selected theme")
    static let addressBar = NSLocalizedString("preferences.appearance.address-bar", value: "Address Bar", comment: "Theme preferences")
    static let showAIChatInAddress = NSLocalizedString("preferences.appearance.show-aichat", value: "Duck.ai", comment: "Option to show AI Chat the address bar")
    static let showAIChatShortcutInAddress = NSLocalizedString("preferences.appearance.show-aichat-shortcut", value: "Duck.ai Shortcut", comment: "Option to show AI Chat shortcut in the address bar")
    static let showAIChatToggleInAddress = NSLocalizedString("preferences.appearance.show-aichat-toggle", value: "Duck.ai Toggle", comment: "Option to show AI Chat toggle in the address bar")

    static let showFullWebsiteAddress = NSLocalizedString("preferences.appearance.show-full-url", value: "Full website address", comment: "Option to show full URL in the address bar")
    static let showAutocompleteSuggestions = NSLocalizedString("preferences.appearance.show-autocomplete-suggestions", value: "Autocomplete suggestions", comment: "Option to show autocomplete suggestions in the address bar")
    static let customizeBackground = NSLocalizedString("preferences.appearance.customize-background", value: "Customize Background", comment: "Button to open home page background customization options")
    static let zoomPickerTitle = NSLocalizedString("preferences.appearance.zoom-picker", value: "Default page zoom", comment: "Default page zoom picker title")
    static let defaultZoomPageMoreOptionsItem = NSLocalizedString("more-options.zoom.default-zoom-page", value: "Change Default Page Zoom…", comment: "Default page zoom picker title")
    static let autofill = NSLocalizedString("preferences.autofill", value: "Passwords", comment: "Show Autofill preferences")

    static let aboutDuckDuckGo = NSLocalizedString("preferences.about.about-duckduckgo", value: "About DuckDuckGo", comment: "About screen")
    static let duckduckgoTagline = NSLocalizedString("preferences.about.duckduckgo-tagline-new", value: "Protection. Privacy. Peace of Mind.", comment: "About screen")
    static let setAsDefaultBrowser = NSLocalizedString("preferences.set-as-default", value: "Set DuckDuckGo As Default Browser", comment: "Menu option to set the browser as default")

    // MARK: - macOS Version is unsupported

    static let unsupportedDeviceInfoAlertHeader = NSLocalizedString("unsupported.device.info.alert.header", value: "Your version of macOS is no longer supported.", comment: "his string represents the header for an alert informing the user that their version of macOS is no longer supported")

    // MARK: - Big Sur end-of-support launch notice

    static let bigSurEndOfSupportNoticeTitle = NSLocalizedString("big-sur-end-of-support.title", value: "Big Sur support has ended", comment: "Title of the on-launch alert shown to users running macOS Big Sur after support has ended")
    static let bigSurEndOfSupportNoticeMessage = NSLocalizedString("big-sur-end-of-support.message", value: "Update macOS to Monterey or later to keep getting new DuckDuckGo features, fixes, and security improvements.", comment: "Body of the on-launch alert shown to users running macOS Big Sur after support has ended")
    static let bigSurEndOfSupportNoticeDontShowAgain = NSLocalizedString("big-sur-end-of-support.dont-show-again", value: "Don’t Show Again", comment: "Button that permanently dismisses the Big Sur end-of-support alert")
    static let bigSurEndOfSupportNoticeUpdateMacOS = NSLocalizedString("big-sur-end-of-support.update-macos", value: "Update macOS", comment: "Primary button on the Big Sur end-of-support alert; matches the RMF message’s primaryActionText")
    static let bigSurEndOfSupportNoticeMessageIncapable = NSLocalizedString("big-sur-end-of-support.message-incapable", value: "DuckDuckGo updates have ended for macOS Big Sur. Your browser will keep working as it does today.", comment: "Body of the on-launch alert shown to users whose Mac cannot upgrade past Big Sur — does not prompt the user to update.")

    static func moreAt(url: String) -> String {
        let localized = NSLocalizedString("preferences.about.more-at", value: "More at %@", comment: "Link to the about page")
        return String(format: localized, url)
    }

    static let aboutUpdateInfoSparkle = NSLocalizedString("preferences.about.update-info.sparkle", value: "Your app will update automatically when you quit to ensure you always have the latest fixes and improvements.", comment: "Informational message shown on the About screen for Sparkle (non-App Store) builds explaining that the app updates automatically")
    static let aboutUpdateInfoAppStore = NSLocalizedString("preferences.about.update-info.appstore", value: "Keep DuckDuckGo up to date by enabling automatic updates in %1$@ > %2$@ > %3$@.", comment: "Informational message shown on the About screen for App Store builds. %1$@ is replaced by 'App Store', %2$@ is replaced by 'App Store menu', %3$@ is replaced by 'Settings'.")
    static let aboutUpdateInfoAppStoreLink = NSLocalizedString("preferences.about.update-info.appstore.link", value: "App Store", comment: "The clickable 'App Store' text that appears within the App Store update info message")
    static let aboutUpdateInfoAppStoreMenu = NSLocalizedString("preferences.about.update-info.appstore.menu", value: "App Store menu", comment: "The 'App Store menu' text that appears bold within the App Store update info message")
    static let aboutUpdateInfoAppStoreSettings = NSLocalizedString("preferences.about.update-info.appstore.settings", value: "Settings", comment: "The 'Settings' text that appears bold within the App Store update info message")
    static let aboutAppStoreUpdatesTitle = NSLocalizedString("preferences.about.appstore-updates.title", value: "Turn on automatic updates", comment: "Title of the card on the About screen for App Store builds that explains how to turn on automatic updates")
    static let aboutAppStoreUpdatesMessage = NSLocalizedString("preferences.about.appstore-updates.message", value: "Get the latest fixes and improvements as soon as they're ready. In the App Store, choose App Store › Settings in the menu bar, then turn on Automatic Updates.", comment: "Message on the About screen for App Store builds explaining how to turn on automatic updates in the App Store app")
    static let aboutAppStoreUpdatesButton = NSLocalizedString("preferences.about.appstore-updates.button", value: "Open App Store", comment: "Button on the About screen for App Store builds that opens DuckDuckGo in the Mac App Store")

    static let sendFeedback = NSLocalizedString("preferences.about.send-feedback", value: "Send Feedback", comment: "Feedback button in the about preferences page")

    static let feedbackDisclaimer = NSLocalizedString("feedback.disclaimer", value: "Reports sent to DuckDuckGo are 100% anonymous and only include your message, the DuckDuckGo browser version, and your macOS version.", comment: "Disclaimer in breakage form - a form that users can submit to say that a website is not working properly in DuckDuckGo")

    static let feedbackBugDescription = NSLocalizedString("feedback.bug.description", value: "Please describe the problem in as much detail as possible:", comment: "Label in the feedback form that users can submit to say that a website is not working properly in DuckDuckGo")
    static let feedbackFeatureRequestDescription = NSLocalizedString("feedback.feature.request.description", value: "What feature would you like to see?", comment: "Label in the feedback form for feature requests.")
    static let feedbackOtherDescription = NSLocalizedString("feedback.other.description", value: "Please give us your feedback:", comment: "Label in the feedback form")

    static func versionLabel(version: String, build: String) -> String {
        let localized = NSLocalizedString("version",
                                          value: "Version %@ (%@)",
                                          comment: "Displays the version and build numbers")
        return String(format: localized, version, build)
    }

    static let privacyPolicy = NSLocalizedString("preferences.about.privacy-policy", value: "Privacy Policy", comment: "Link to privacy policy page")
    static let clickToCopyVersion = NSLocalizedString("click.to.copy.version", value: "Click to copy version", comment: "Description of a button which copies version to clipboard when clicked")
    static let termsOfService = NSLocalizedString("preferences.about.terms-of-service", value: "Terms of Service", comment: "Link to Terms of Service page")

    // MARK: - Login Import & Export

    static func importBrowserDataAccessPanelMessage(for source: DataImport.Source) -> String {
        let localized = NSLocalizedString("import.access-panel.message",
                                          value: "Grant access to the %1$@ data folder to allow DuckDuckGo to import your data",
                                          comment: "Access Panel that grants permissions to import data from another browser")
        return String(format: localized, source.importSourceName)
    }

    static let importBrowserDataAccessPanelPrompt = NSLocalizedString("import.access-panel.prompt", value: "Grant Access", comment: "Confirmation button in the folder picker used to grant DuckDuckGo access to another browser's data folder")

    static func importBrowserDataRequestAccessTitle(for source: DataImport.Source) -> String {
        let localized = NSLocalizedString("import.request-access.title",
                                          value: "DuckDuckGo needs access to your %1$@ data to finish importing.",
                                          comment: "Title of the screen asking the user to grant DuckDuckGo access to another browser's data folder (%1$@ is the browser name)")
        return String(format: localized, source.importSourceName)
    }

    static func importBrowserDataRequestAccessDescription(for source: DataImport.Source) -> String {
        let localized = NSLocalizedString("import.request-access.description",
                                          value: "Click **Select %1$@ Data** and then select **Grant Access** when the file picker appears.",
                                          comment: "Instructions on the screen asking the user to grant DuckDuckGo access to another browser's data folder (%1$@ is the browser name). Markdown bold marks the two buttons to click.")
        return String(format: localized, source.importSourceName)
    }

    static func importBrowserDataRequestAccessButton(for source: DataImport.Source) -> String {
        let localized = NSLocalizedString("import.request-access.button",
                                          value: "Select %1$@ Data",
                                          comment: "Button opening the folder picker used to grant DuckDuckGo access to another browser's data folder (%1$@ is the browser name)")
        return String(format: localized, source.importSourceName)
    }

    static func importBrowserDataRequestAccessDeniedTitle(for source: DataImport.Source) -> String {
        let localized = NSLocalizedString("import.request-access-denied.title",
                                          value: "Want to try again? DuckDuckGo needs access to your %1$@ data to finish importing.",
                                          comment: "Title of the screen shown after the user declined to grant DuckDuckGo access to another browser's data folder, asking them to try again (%1$@ is the browser name)")
        return String(format: localized, source.importSourceName)
    }

    static let importBrowserDataRequestAccessDeniedCancelTitle = NSLocalizedString("import.request-access-denied.cancel.title", value: "Cancel", comment: "Button that aborts the data import flow and closes the import dialog")

    static func importBrowserDataRequestAccessErrorTitle(for source: DataImport.Source) -> String {
        let localized = NSLocalizedString("import.request-access-error.title",
                                          value: "Something went wrong. DuckDuckGo can’t access your %1$@ Data folder.",
                                          comment: "Title of the screen shown when DuckDuckGo still can't read the browser data folder after the user picked one, asking them to try again (%1$@ is the browser name)")
        return String(format: localized, source.importSourceName)
    }

    static func importBrowserDataRequestAccessErrorStepSelectData(for source: DataImport.Source) -> String {
        let localized = NSLocalizedString("import.request-access-error.step.select-data",
                                          value: "Click **Select %1$@ Data**",
                                          comment: "First step of the instructions shown when DuckDuckGo still can't read the browser data folder after the user picked one (%1$@ is the browser name). Markdown bold marks the button to click.")
        return String(format: localized, source.importSourceName)
    }

    static let importBrowserDataRequestAccessErrorStepDoNotNavigate = NSLocalizedString("import.request-access-error.step.do-not-navigate", value: "Don’t navigate to another folder", comment: "Second step of the instructions shown when DuckDuckGo still can't read the browser data folder after the user picked one")

    static let importBrowserDataRequestAccessErrorStepGrantAccess = NSLocalizedString("import.request-access-error.step.grant-access", value: "Select **Grant Access** in the file picker", comment: "Third step of the instructions shown when DuckDuckGo still can't read the browser data folder after the user picked one. Markdown bold marks the button to click.")

    static let importChooseSourceTitle = NSLocalizedString("import.choose-source.title", value: "Choose where to import from", comment: "Title text for the import dialog, before the user selects a source")
    static let importChooseSourceShowMoreButtonTitle = NSLocalizedString("import.choose-source.more-button.title", value: "More", comment: "Button text for showing more import options in the data import view")
    static let importChooseSourceSyncButtonTitle = NSLocalizedString("import.choose-source.sync-button.title", value: "Using DuckDuckGo on another device?", comment: "Button text for syncing from the data import view")
    static let importChooseSourceSyncButtonAction = NSLocalizedString("import.choose-source.sync-button.action", value: "Sync", comment: "Action text for syncing data with another device from the data import view")

    static let importNowButtonTitle = NSLocalizedString("import.now.button.title", value: "Import Now", comment: "Button text for starting the import process")

    static let importSelectedDataTitle = NSLocalizedString("import.selected-data.title", value: "Import Selected Data", comment: "Title text for the dialog to confirm which data to import (e.g passwords, bookmarks)")

    static let importSelectProfileTitle = NSLocalizedString("import.select-profile.title", value: "Select profile to import", comment: "Title text for the dialog to select which browser profile to import")
    static let importSelectProfilesTitle = NSLocalizedString("import.select-profiles.title", value: "Select profiles to import", comment: "Title text for the dialog to select which browser profiles to import")

    static func importFromFileTitle(from source: DataImport.Source) -> String {
        String(format: NSLocalizedString("import.from.file.title", value: "Import from %@", comment: "Title text for the file import screen, after the user selects a source"), source.importSourceName)
    }

    static let importTypeSelectionTitleAll = NSLocalizedString("import.type-selection.title.all", value: "Import Bookmarks & Passwords", comment: "Title text for the button to select the type of data to import (e.g passwords, bookmarks)")
    static let importTypeSelectionTitleBookmarks = NSLocalizedString("import.type-selection.title.bookmarks", value: "Import Bookmarks", comment: "Title text for the button to select the type of data to import when bookmarks selected")
    static let importTypeSelectionTitlePasswords = NSLocalizedString("import.type-selection.title.passwords", value: "Import Passwords", comment: "Title text for the button to select the type of data to import when passwords selected")
    static let importTypeSelectionTitleAllWithHistory = NSLocalizedString("import.type-selection.title.all-with-history", value: "Import Bookmarks, Passwords, and History", comment: "Title text for the button to select the type of data to import when bookmarks, passwords and history are selected")
    static let importTypeSelectionTitleBookmarksAndHistory = NSLocalizedString("import.type-selection.title.bookmarks-and-history", value: "Import Bookmarks and History", comment: "Title text for the button to select the type of data to import when bookmarks and history are selected")
    static let importTypeSelectionTitlePasswordsAndHistory = NSLocalizedString("import.type-selection.title.passwords-and-history", value: "Import Passwords and History", comment: "Title text for the button to select the type of data to import when passwords and history are selected")
    static let importTypeSelectionTitleHistory = NSLocalizedString("import.type-selection.title.history", value: "Import History", comment: "Title text for the button to select the type of data to import when history selected")

    static let importChromeAllowKeychainIntructions = NSLocalizedString("import.chrome.allow-keychain.instructions", value: "Enter your device password and click **Allow** to complete the import. DuckDuckGo won't see your password.", comment: "Instructions shown to the user when Chrome needs to access their Keychain. Contains markdown for bold text.")
    static let importChromeAllowButtonTitle = NSLocalizedString("import.chrome.allow-keychain.allow.button.title", value: "Allow", comment: "Button title of example dialog demonstrating to the user what to click when the system needs to access their Keychain.")

    static let importLoginsCSV = NSLocalizedString("import.logins.csv.title", value: "CSV Passwords File (for other browsers)", comment: "Title text for the CSV importer")
    static let importLoginsCSVShort = NSLocalizedString("import.logins.csv.short.title", value: "CSV Passwords", comment: "Short title text for the CSV importer")
    static let importBookmarksHTML = NSLocalizedString("import.bookmarks.html.title", value: "HTML Bookmarks File (for other browsers)", comment: "Title text for the HTML Bookmarks importer")
    static let importBookmarksHTMLShort = NSLocalizedString("import.bookmarks.html.short.title", value: "HTML Bookmarks", comment: "Short title text for the HTML Bookmarks importer")
    static let importDataSelectFileButtonTitle = NSLocalizedString("import.data.select-file.button.title", value: "Select File…", comment: "Button text for selecting a file")
    static let importDragAndDropFile = NSLocalizedString("import.drag-and-drop-file", value: "Drop your file here", comment: "Drag-and-drop instruction for importing a file")

    static let importLoginsPasswords = NSLocalizedString("import.logins.passwords", value: "Passwords", comment: "Title text for the Passwords import option")
    static let importLoginsPasswordsExplainer = NSLocalizedString("import.logins.passwords.explainer2", value: "Passwords are encrypted. Nobody but you can see your passwords, not even us. Find Passwords in DuckDuckGo Settings > Passwords & Autofill.", comment: "Explanatory text for the Passwords import option to alleviate security concerns and explain usage.")
    static let importLoginsPasswordsExplainerAutolockOff = NSLocalizedString("import.logins.passwords.explainer.autolock.off", value: "Passwords are encrypted. We recommend setting up Auto-lock to keep your passwords even more secure. Set it up in DuckDuckGo Settings > Passwords & Autofill.", comment: "Explanatory text for the Passwords import option to alleviate security concerns and explain usage when autolock is disabled")
    static let importLoginsPasswordsExplainerEncrypted = NSLocalizedString("import.logins.passwords.explainer.encrypted", value: "Encrypted", comment: "Explanatory label stating that the passwords are encrypted")

    static let importCreditCards = NSLocalizedString("import.credit-cards", value: "Credit Cards", comment: "Title text for the Credit Card import option")
    static let importHistory = NSLocalizedString("import.history", value: "History", comment: "Title text for the browsing History import option")
    static let importHistoryTimeRange = NSLocalizedString("import.history.time-range", value: "Last 30 days", comment: "Label next to the History import option explaining that only the last 30 days of browsing history are imported")

    static let importBookmarksButtonTitle = NSLocalizedString("bookmarks.import.button.title", value: "Import", comment: "Button text to open bookmark import dialog")
    static let skipBookmarksImport = NSLocalizedString("import.data.skip.bookmarks", value: "Skip bookmarks", comment: "Button text to skip bookmarks manual import")
    static let skipPasswordsImport = NSLocalizedString("import.data.skip.passwords", value: "Skip passwords", comment: "Button text to skip bookmarks manual import")
    static let skip = NSLocalizedString("import.data.skip", value: "Skip", comment: "Button text to skip an import step")
    static let done = NSLocalizedString("import.data.done", value: "Done", comment: "Button text for finishing the data import")
    static let manualImport = NSLocalizedString("import.data.manual", value: "Manual import…", comment: "Button text for initiating manual data import using a HTML or CSV file when automatic import has failed")

    static let dataImportAlertImport = NSLocalizedString("import.data.alert.import", value: "Import", comment: "Import button for data import alerts")
    static let dataImportAlertCancel = NSLocalizedString("import.data.alert.cancel", value: "Cancel", comment: "Cancel button for data import alerts")

    static func dataImportRequiresPasswordTitle(_ source: DataImport.Source) -> String {
        let localized = NSLocalizedString("import.data.requires-password.title",
                                          value: "Enter Primary Password for %@",
                                          comment: "Alert title text when the data import needs a password")
        return String(format: localized, source.importSourceName)
    }

    static func dataImportRequiresPasswordBody(_ source: DataImport.Source) -> String {
        let localized = NSLocalizedString("import.data.requires-password.body",
                                          value: "DuckDuckGo won't save or share your %1$@ Primary Password, but DuckDuckGo needs it to access and import passwords from %1$@.",
                                          comment: "Alert body text when the data import needs a password")
        return String(format: localized, source.importSourceName)
    }


    static let passwordEntryHelpTitle = NSLocalizedString("import.password.entry.help.title", value: "Want to try again? macOS needs your permission to finish importing.", comment: "Title for the password entry help screen")
    static let passwordEntryHelpInstructions = NSLocalizedString("import.password.entry.help.instructions", value: "Click **Show macOS Message** and select **Allow** when the macOS message appears.", comment: "Instructions for password entry help")
    static let passwordEntryHelpShowMacOSMessageButton = NSLocalizedString("import.password.entry.help.show.macos.message.button", value: "Show macOS Message", comment: "Button text to trigger the macOS keychain prompt")
    static let passwordEntryHelpDialogExampleText = NSLocalizedString("import.password.entry.help.dialog.example.text", value: "DuckDuckGo wants to use your confidential information stored in your keychain.", comment: "Explanatory text shown on an example of a system prompt that asks for the user's password.")

    static let bookmarkImportSafariRequestPermissionButtonTitle = NSLocalizedString("import.bookmarks.safari.permission-button.title", value: "Select Safari Folder…", comment: "Text for the Safari data import permission button")

    static let bookmarkImportBookmarks = NSLocalizedString("import.bookmarks.bookmarks", value: "Bookmarks", comment: "Title text for the Bookmarks import option")

    static let importShortcutsBookmarksTitle = NSLocalizedString("import.shortcuts.bookmarks.title", value: "Show Bookmarks Bar", comment: "Title for the setting to enable the bookmarks bar")
    static let importShortcutsPasswordsTitle = NSLocalizedString("import.shortcuts.passwords.title", value: "Show Passwords Shortcut", comment: "Title for the setting to enable the passwords shortcut")

    static func importSummaryHistoryImported(_ count: Int) -> String {
        let template = NSLocalizedString("import.summary.history.visits", value: "History: %d visits", comment: "Summary text showing number of browsing history visits imported, followed by importSummaryHistoryTimeRange")
        return String.localizedStringWithFormat(template, count)
    }
    static let importSummaryHistoryTimeRange = NSLocalizedString("import.summary.history.time-range", value: "(last 30 days)", comment: "Shown after the number of imported browsing history visits")
    static func importSummaryBookmarks(_ count: Int) -> String {
        let localized = NSLocalizedString("import.summary.bookmarks", value: "Bookmarks: %d", comment: "Summary text showing number of bookmarks successfully imported")
        return String(format: localized, count)
    }
    static func importSummaryBookmarksPartial(_ successful: Int, _ total: Int) -> String {
        let localized = NSLocalizedString("import.summary.bookmarks.partial", value: "Bookmarks: %d / %d", comment: "Summary text showing number of bookmarks successfully imported out of total attempted")
        return String(format: localized, successful, total)
    }
    static func importSummaryPasswords(_ count: Int) -> String {
        let localized = NSLocalizedString("import.summary.passwords", value: "Passwords: %d", comment: "Summary text showing number of passwords successfully imported")
        return String(format: localized, count)
    }
    static func importSummaryPasswordsPartial(_ successful: Int, _ total: Int) -> String {
        let localized = NSLocalizedString("import.summary.passwords.partial", value: "Passwords: %d / %d", comment: "Summary text showing number of passwords successfully imported out of total attempted")
        return String(format: localized, successful, total)
    }
    static func importSummaryCreditCards(_ count: Int) -> String {
        let localized = NSLocalizedString("import.summary.credit.cards", value: "Credit Cards: %d", comment: "Summary text showing number of credit cards successfully imported")
        return String(format: localized, count)
    }
    static func importSummaryCreditCardsPartial(_ successful: Int, _ total: Int) -> String {
        let localized = NSLocalizedString("import.summary.credit.cards.partial", value: "Credit Cards: %d / %d", comment: "Summary text showing number of credit cards successfully imported out of total attempted")
        return String(format: localized, successful, total)
    }
    static func importSummaryDuplicatesSkipped(_ count: Int) -> String {
        let localized = NSLocalizedString("import.summary.duplicates.skipped", value: "Duplicates Skipped: %d", comment: "Summary text showing number of duplicate items that were skipped during import")
        return String(format: localized, count)
    }
    static func importSummaryFailedToImport(_ count: Int) -> String {
        let localized = NSLocalizedString("import.summary.failed.to.import", value: "Failed to Import: %d", comment: "Summary text showing number of items that failed to import")
        return String(format: localized, count)
    }

    static var importSummarySendFeedbackTitle = NSLocalizedString("import.summary.send.feedback.title", value: "Report an issue", comment: "Title for feedback dialog")
    static var importSummarySendFeedbackFieldPlaceholderText = NSLocalizedString("import.summary.send.feedback.field.placeholder.text", value: "Provide details that you think may help us fix the problem", comment: "Placeholder text for feedback dialog text field")
    static var importSummarySendFeedbackAnonymousReports = NSLocalizedString("import.summary.send.feedback.anonymous.reports", value: "Anonymous reports help DuckDuckGo fix issues.", comment: "Label for section of feedback dialog that explains anonymous reports")

    static var importSummarySendFeedbackShowsDetailButtonTitle = NSLocalizedString("import.summary.send.feedback.shows.detail.button.title", value: "Show details", comment: "Button title to show more details about what anonymous data will be sent for diagnostics")

    static func importBookmarksFromSourceAutomaticError(source: DataImport.Source) -> String {
        let localized = NSLocalizedString("import.bookmarks.from.source.automatic.error", value: "Couldn't automatically import Bookmarks from %@", comment: "Error text saying that bookmarks could not be automatically imported from a particular source (e.g Chrome, Firefox)")
        return String(format: localized, source.importSourceName)
    }

    static func importPasswordsFromSourceAutomaticError(source: DataImport.Source) -> String {
        let localized = NSLocalizedString("import.passwords.from.source.automatic.error", value: "Couldn't automatically import Passwords from %@", comment: "Error text saying that passwords could not be automatically imported from a particular source (e.g Chrome, Firefox)")
        return String(format: localized, source.importSourceName)
    }

    static func importCreditCardsFromSourceAutomaticError(source: DataImport.Source) -> String {
        let localized = NSLocalizedString("import.credit-cards.from.source.automatic.error", value: "Couldn't automatically import Credit Cards from %@", comment: "Error text saying that credit cards could not be automatically imported from a particular source (e.g Chrome, Firefox)")
        return String(format: localized, source.importSourceName)
    }

    static let importSummaryViewDetails = NSLocalizedString("import.summary.view.details", value: "Details...", comment: "View more detailed information about a recent data import.")
    static let importSummaryDetailsPasswordsTitle = NSLocalizedString("import.summary.details.passwords.title", value: "Password Import Details", comment: "Title for the passwords import summary details screen")
    static let importSummaryDetailsTotalPasswordsImported = NSLocalizedString("import.summary.details.total.passwords.imported", value: "Total Passwords Imported:", comment: "Title for the total number of passwords imported")

    static let importSummaryDetailsFailedItemTitle = NSLocalizedString("import.summary.details.failed.item.title", value: "Title:", comment: "Label for Title of a failed item in the import summary details screen")
    static let importSummaryDetailsFailedItemHost = NSLocalizedString("import.summary.details.failed.item.host", value: "Host:", comment: "Label for Host of a failed item in the import summary details screen")
    static let importSummaryDetailsFailedItemUser = NSLocalizedString("import.summary.details.failed.item.user", value: "User:", comment: "Label for User of a failed item in the import summary details screen")
    static let importSummaryDetailsFailedItemError = NSLocalizedString("import.summary.details.failed.item.error", value: "Error:", comment: "Label of Error of a failed item in the import summary details screen")

    static let importPasswordsManuallyTitle = NSLocalizedString("import.passwords.manually.title", value: "Import your passwords manually", comment: "Title for the option to manually import passwords")
    static let importBookmarksManuallyTitle = NSLocalizedString("import.bookmarks.manually.title", value: "Import your bookmarks manually", comment: "Title for the option to manually import bookmarks")

    static let importCouldNotImportPasswords = NSLocalizedString("import.could.not.import.passwords", value: "Couldn't import Passwords", comment: "Error message when passwords could not be imported")
    static let importCouldNotImportBookmarks = NSLocalizedString("import.could.not.import.bookmarks", value: "Couldn't import Bookmarks", comment: "Error message when bookmarks could not be imported")
    static let importCouldNotImportCreditCards = NSLocalizedString("import.could.not.import.credit-cards", value: "Couldn't import Credit Cards", comment: "Error message when credit cards could not be imported")
    static let importCouldNotImportHistory = NSLocalizedString("import.could.not.import.history", value: "Couldn't import History", comment: "Error message when browsing history could not be imported")
    static let importCouldNotImportFile = NSLocalizedString("import.could.not.import.file", value: "Incorrect file or format, please use a different file.", comment: "Error title when a file could not be imported")

    static let openDeveloperTools = NSLocalizedString("main.menu.show.inspector", value: "Open Developer Tools", comment: "Show Web Inspector/Open Developer Tools")
    static let closeDeveloperTools = NSLocalizedString("main.menu.close.inspector", value: "Close Developer Tools", comment: "Hide Web Inspector/Close Developer Tools")

    static let authAlertTitle = NSLocalizedString("auth.alert.title", value: "Authentication Required", comment: "Authentication Alert Title")
    static let authAlertEncryptedConnectionMessageFormat = NSLocalizedString("auth.alert.message.encrypted", value: "Sign in to %@. Your login information will be sent securely.", comment: "Authentication Alert - populated with a domain name")
    static let authAlertPlainConnectionMessageFormat = NSLocalizedString("auth.alert.message.plain", value: "Log in to %@. Your password will be sent insecurely because the connection is unencrypted.", comment: "Authentication Alert - populated with a domain name")
    static let authAlertUsernamePlaceholder = NSLocalizedString("auth.alert.username.placeholder", value: "Username", comment: "Authentication User name field placeholder")
    static let authAlertPasswordPlaceholder = NSLocalizedString("auth.alert.password.placeholder", value: "Password", comment: "Authentication Password field placeholder")
    static let authAlertLogInButtonTitle = NSLocalizedString("auth.alert.login.button", value: "Sign In", comment: "Authentication Alert Sign In Button")

    static let openDownloads = NSLocalizedString("main.menu.show.downloads", value: "Show Downloads", comment: "Show Downloads Popover")
    static let closeDownloads = NSLocalizedString("main.menu.close.downloads", value: "Hide Downloads", comment: "Hide Downloads Popover")

    static let downloadedFileRemoved = NSLocalizedString("downloads.error.removed", value: "Removed", comment: "Short error description when downloaded file removed from Downloads folder")
    static let downloadStarting = NSLocalizedString("download.starting", value: "Starting download…", comment: "Download being initiated information text")
    static let downloadFinishing = NSLocalizedString("download.finishing", value: "Finishing download…", comment: "Download being finished information text")
    static let downloadCanceled = NSLocalizedString("downloads.error.canceled", value: "Canceled", comment: "Short error description when downloaded file download was canceled")
    static let downloadFailedToMoveFileToDownloads = NSLocalizedString("downloads.error.move.failed", value: "Could not move file to Downloads", comment: "Short error description when could not move downloaded file to the Downloads folder")
    static let downloadFailed = NSLocalizedString("downloads.error.other", value: "Error", comment: "Short error description when Download failed")
    static let downloadBytesLoadedFormat = NSLocalizedString("downloads.bytes.format", value: "%@ of %@", comment: "Number of bytes out of total bytes downloaded (1Mb of 2Mb)")
    static let downloadSpeedFormat = NSLocalizedString("downloads.speed.format", value: "%@/s", comment: "Download speed format (1Mb/sec)")
    static let downloadsErrorMessage = NSLocalizedString("downloads.error.message.for.specific.os", value: "The download failed because of a known issue on macOS 14.7.1 and 15.0.1. Update to macOS 15.1 and try downloading again.", comment: "This error message will appear in an error banner when users cannot download files on macOS 14.7.1 or 15.0.1")
    static let downloadsErrorSandboxCallToAction = NSLocalizedString("downloads.error.cta.sandbox", value: "How To Update", comment: "Call to action for the OS specific downloads issue")
    static let downloadsErrorNonSandboxCallToAction = NSLocalizedString("downloads.error.cta.non-sandbox", value: "Open Settings", comment: "Call to action for the OS specific downloads issue")

    static let cancelDownloadToolTip = NSLocalizedString("downloads.tooltip.cancel", value: "Cancel Download", comment: "Mouse-over tooltip for Cancel Download button")
    static let restartDownloadToolTip = NSLocalizedString("downloads.tooltip.restart", value: "Restart Download", comment: "Mouse-over tooltip for Restart Download button")
    static let redownloadToolTip = NSLocalizedString("downloads.tooltip.redownload", value: "Download Again", comment: "Mouse-over tooltip for Download [deleted file] Again button")
    static let revealToolTip = NSLocalizedString("downloads.tooltip.reveal", value: "Show in Finder", comment: "Mouse-over tooltip for Show in Finder button")

    static let downloadsActiveAlertTitle = NSLocalizedString("downloads.active.alert.title", value: "A download is in progress.", comment: "Alert title when trying to quit application while files are being downloaded")
    static let downloadsActiveAlertMessageFormat = NSLocalizedString("downloads.active.alert.message.format", value: "Are you sure you want to quit?\n\nDuckDuckGo is currently downloading “%@”%@. If you quit now, DuckDuckGo won‘t finish downloading %@.", comment: "Alert text format when trying to quit application while file “filename (%@)”[, and others (%@)] are being downloaded; If you quit now, DuckDuckGo won‘t finish downloading [this file|these files](%@).")
    static let downloadsActiveAlertMessageAndOthers = NSLocalizedString("downloads.active.alert.message.and.others", value: ", and other files", comment: "Alert text format element for “, and other files”")
    static let downloadsActiveAlertMessageThisFile = NSLocalizedString("downloads.active.alert.message.this.file", value: "this file", comment: "Alert text format element for “DuckDuckGo won‘t finish downloading ->this file<-”")
    static let downloadsActiveAlertMessageTheseFiles = NSLocalizedString("downloads.active.alert.message.these.files", value: "these files", comment: "Alert text format element for “DuckDuckGo won‘t finish downloading ->these file<-”")

    static let downloadsActiveInFireWindowAlertMessageFormat = NSLocalizedString("fire-window.downloads.active.alert.message.format", value: "Are you sure you want to close the Fire Window?\n\nDuckDuckGo is currently downloading “%@”%@. If you close the Fire Window, DuckDuckGo will delete %@.", comment: "Alert text format when trying to close a Fire Window while file “filename (%@)”[, and others (%@)] are being downloaded in it. If you close the Fire Window, DuckDuckGo will delete [this file|these files](%@).")

    static let exportLoginsFailedMessage = NSLocalizedString("export.logins.failed.message", value: "Failed to Export Passwords", comment: "Alert title when exporting login data fails")
    static let exportLoginsFailedInformative = NSLocalizedString("export.logins.failed.informative", value: "Please check that no file exists at the location you selected.", comment: "Alert message when exporting login data fails")
    static let exportBookmarksFailedMessage = NSLocalizedString("export.bookmarks.failed.message", value: "Failed to Export Bookmarks…", comment: "Alert title when exporting login data fails")
    static let exportBookmarksFailedInformative = NSLocalizedString("export.bookmarks.failed.informative", value: "Please check that no file exists at the location you selected.", comment: "Alert message when exporting bookmarks fails")

    static let exportLoginsFileNameSuffix = NSLocalizedString("export.logins.file.name.suffix", value: "Passwords", comment: "The last part of the suggested file name for exporting logins")
    static let exportBookmarksFileNameSuffix = NSLocalizedString("export.bookmarks.file.name.suffix", value: "Bookmarks", comment: "The last part of the suggested file for exporting bookmarks")
    static let exportLoginsWarning = NSLocalizedString("export.logins.warning", value: "This file contains your passwords in plain text and should be saved in a secure location and deleted when you are done.\nAnyone with access to this file will be able to read your passwords.", comment: "Warning text presented when exporting logins.")

    static let onboardingWelcomeTitle = NSLocalizedString("onboarding.welcome.title", value: "Welcome to DuckDuckGo!", comment: "General welcome to the app title")
    static let onboardingWelcomeText = NSLocalizedString("onboarding.welcome.text", value: "Tired of being tracked online? You've come to the right place 👍\n\nI'll help you stay private️ as you search and browse the web. Trackers be gone!", comment: "Detailed welcome to the app text")
    static let onboardingImportDataText = NSLocalizedString("onboarding.importdata.text", value: "First, let me help you import your bookmarks 📖 and passwords 🔑 from those less private browsers.", comment: "Call to action to import data from other browsers")
    static let onboardingSetDefaultText = NSLocalizedString("onboarding.setdefault.text", value: "Next, try setting DuckDuckGo as your default️ browser, so you can open links with peace of mind, every time.", comment: "Call to action to set the browser as default")
    static let onboardingAddToDockText = NSLocalizedString("onboarding.addtodock.text", value: "One last thing. Want to keep DuckDuckGo in your Dock so the browser's always within reach?", comment: "Call to action to add the DuckDuckGo app icon to the macOS system dock")
    static let onboardingStartBrowsingText = NSLocalizedString("onboarding.startbrowsing.text", value: "You’re all set!\n\nWant to see how I protect you? Try visiting one of your favorite sites 👆\n\nKeep watching the address bar as you go. I’ll be blocking trackers and upgrading the security of your connection when possible\u{00A0}🔒", comment: "Call to action to start using the app as a browser")
    static let onboardingStartBrowsingAddedToDockText = NSLocalizedString("onboarding.startbrowsing.added-to-dock.text", value: "You’re all set! You can find me hanging out in the Dock anytime.\n\nWant to see how I protect you? Try visiting one of your favorite sites 👆\n\nKeep watching the address bar as you go. I’ll be blocking trackers and upgrading the security of your connection when possible\u{00A0}🔒", comment: "Call to action to start using the app as a browser")

    static let onboardingStartButton = NSLocalizedString("onboarding.welcome.button", value: "Get Started", comment: "Start the onboarding flow")
    static let onboardingImportDataButton = NSLocalizedString("onboarding.importdata.button", value: "Import", comment: "Launch the import data UI")
    static let onboardingSetDefaultButton = NSLocalizedString("onboarding.setdefault.button", value: "Let's Do It!", comment: "Launch the set default UI")
    static let onboardingAddToDockButton = NSLocalizedString("onboarding.addtodock.button", value: "Keep in Dock", comment: "Button label to add application to the macOS system dock")
    static let onboardingNotNowButton = NSLocalizedString("onboarding.notnow.button", value: "Maybe Later", comment: "Skip a step of the onboarding flow")

    static func importingBookmarks(_ numberOfBookmarks: Int?) -> String {
        if let numberOfBookmarks, numberOfBookmarks > 0 {
            let localized = NSLocalizedString("import.bookmarks.number.progress.text", value: "Importing bookmarks (%d)…", comment: "Operation progress info message about %d number of bookmarks being imported")
            return String(format: localized, numberOfBookmarks)
        } else {
            return NSLocalizedString("import.bookmarks.indefinite.progress.text", value: "Importing bookmarks…", comment: "Operation progress info message about indefinite number of bookmarks being imported")
        }
    }

    static func importingPasswords(_ numberOfPasswords: Int?) -> String {
        if let numberOfPasswords, numberOfPasswords > 0 {
            let localized = NSLocalizedString("import.passwords.number.progress.text", value: "Importing passwords (%d)…", comment: "Operation progress info message about %d number of passwords being imported")
            return String(format: localized, numberOfPasswords)
        } else {
            return NSLocalizedString("import.passwords.indefinite.progress.text", value: "Importing passwords…", comment: "Operation progress info message about indefinite number of passwords being imported")
        }
    }

    static func importingCreditCards(_ numberOfCreditCards: Int?) -> String {
        if let numberOfCreditCards, numberOfCreditCards > 0 {
            let localized = NSLocalizedString("import.credit-cards.number.progress.text", value: "Importing credit cards (%d)…", comment: "Operation progress info message about %d number of credit cards being imported")
            return String(format: localized, numberOfCreditCards)
        } else {
            return NSLocalizedString("import.credit-cards.indefinite.progress.text", value: "Importing credit cards…", comment: "Operation progress info message about indefinite number of passwords being imported")
        }
    }

    static func importingHistory(_ numberOfVisits: Int?) -> String {
        if let numberOfVisits, numberOfVisits > 0 {
            let localized = NSLocalizedString("import.history.number.progress.text", value: "Importing history (%d)…", comment: "Operation progress info message about %d number of history visits being imported")
            return String(format: localized, numberOfVisits)
        } else {
            return NSLocalizedString("import.history.indefinite.progress.text", value: "Importing history…", comment: "Operation progress info message about an indefinite number of history visits being imported")
        }
    }

    static let moreOrLessCollapse = NSLocalizedString("more.or.less.collapse", value: "Show Less", comment: "For collapsing views to show less.")
    static let moreOrLessExpand = NSLocalizedString("more.or.less.expand", value: "Show More", comment: "For expanding views to show more.")

    static let defaultBrowserPromptMessage = NSLocalizedString("default.browser.prompt.message", value: "Make DuckDuckGo your default browser", comment: "represents a prompt message asking the user to make DuckDuckGo their default browser.")
    static let defaultBrowserPromptButton = NSLocalizedString("default.browser.prompt.button", value: "Set Default…", comment: "represents a prompt message asking the user to make DuckDuckGo their default browser.")

    static let homePageProtectionSummaryInfo = NSLocalizedString("home.page.protection.summary.info", value: "No recent activity", comment: "This string represents a message in the protection summary on the home page, indicating that there is no recent activity")
    static func homePageProtectionSummaryMessage(numberOfTrackersBlocked: Int) -> String {
        let localized = NSLocalizedString("home.page.protection.summary.message",
                                          value: "%@ tracking attempts blocked",
                                          comment: "The number of tracking attempts blocked in the last 7 days, shown on a new tab, translate as: Tracking attempts blocked: %@")
        return String(format: localized, NumberFormatter.localizedString(from: NSNumber(value: numberOfTrackersBlocked), number: .decimal))
    }
    static let homePageProtectionDurationInfo = NSLocalizedString("home.page.protection.duration", value: "PAST 7 DAYS", comment: "Past 7 days in uppercase.")

    static let homePageEmptyStateItemTitle = NSLocalizedString("home.page.empty.state.item.title", value: "Recently visited sites appear here", comment: "This string represents the title for an empty state item on the home page, indicating that recently visited sites will appear here")
    static let homePageEmptyStateItemMessage = NSLocalizedString("home.page.empty.state.item.message", value: "Keep browsing to see how many trackers were blocked", comment: "This string represents the message for an empty state item on the home page, encouraging the user to keep browsing to see how many trackers were blocked")
    static let homePageNoTrackersFound = NSLocalizedString("home.page.no.trackers.found", value: "No trackers found", comment: "This string represents a message on the home page indicating that no trackers were found")
    static let homePageNoTrackersBlocked = NSLocalizedString("home.page.no.trackers.blocked", value: "No trackers blocked", comment: "This string represents a message on the home page indicating that no trackers were blocked")
    static let homePageBurnFireproofSiteAlert = NSLocalizedString("home.page.burn.fireproof.site.alert", value: "History will be cleared for this site, but related data will remain, because this site is Fireproof", comment: "Message for an alert displayed when trying to burn a fireproof website")
    static let homePageClearHistory = NSLocalizedString("home.page.clear.history", value: "Clear History", comment: "Button caption for the burn fireproof website alert")

    static let tooltipAddToFavorites = NSLocalizedString("tooltip.addToFavorites", value: "Add to Favorites", comment: "Tooltip for add to favorites button")

    static func tooltipClearHistoryAndData(domain: String) -> String {
        let localized = NSLocalizedString("tooltip.clearHistoryAndData",
                                          value: "Clear browsing history and data for %@",
                                          comment: "Tooltip for burn button where %@ is the domain")
        return String(format: localized, domain)
    }
    static func tooltipClearHistory(domain: String) -> String {
        let localized = NSLocalizedString("tooltip.clearHistory",
                                          value: "Clear browsing history for %@",
                                          comment: "Tooltip for burn button where %@ is the domain")
        return String(format: localized, domain)
    }

    static let recentlyClosedWindowMenuItem = NSLocalizedString("n.more.tabs", value: "Window with multiple tabs (%d)", comment: "String in Recently Closed menu item for recently closed browser window and number of tabs contained in the closed window")

    static let reopenLastClosedTab = NSLocalizedString("reopen.last.closed.tab", value: "Reopen Last Closed Tab", comment: "This string represents an action to reopen the last closed tab in the browser")
    static let reopenLastClosedWindow = NSLocalizedString("reopen.last.closed.window", value: "Reopen Last Closed Window", comment: "This string represents an action to reopen the last closed window in the browser")
    static let cookiePopupManagedNotification = NSLocalizedString("notification.badge.cookiesmanaged", value: "Cookies Managed", comment: "Notification that appears when browser automatically handle cookies")
    static let cookiePopupHiddenNotification = NSLocalizedString("notification.badge.popuphidden", value: "Pop-Up Hidden", comment: "Notification that appears when the browser cosmetically hides a cookie pop-up")

    static let autoconsentModalTitle = NSLocalizedString("autoconsent.modal.title", value: "Looks like this site has a cookie pop-up 👇", comment: "Title for modal asking the user to auto manage cookies")
    static let autoconsentFromSetUpModalTitle = NSLocalizedString("autoconsent.from.setup.modal.title", value: "Want DuckDuckGo to handle cookie pop-ups?", comment: "Title for modal asking the user to auto manage cookies")

    static let autoconsentModalBody = NSLocalizedString("autoconsent.modal.body", value: "Want me to handle these for you? I can try to minimize cookies, maximize privacy, and hide pop-ups like these.", comment: "Body for modal asking the user to auto manage cookies")
    static let autoconsentFromSetUpModalBody = NSLocalizedString("autoconsent.from.setup.modal.body", value: "When we detect cookie pop-ups on sites you visit, we can try to select the most private settings available and hide pop-ups like this.", comment: "Body for modal asking the user to auto manage cookies")

    static let autoconsentModalConfirmButton = NSLocalizedString("autoconsent.modal.cta.confirm", value: "Manage Cookie Pop-Ups", comment: "Confirm button for modal asking the user to auto manage cookies")
    static let autoconsentFromSetUpModalConfirmButton = NSLocalizedString("autoconsent.from.setup.modal.cta.confirm", value: "Handle Pop-Ups For Me", comment: "Confirm button for modal asking the user to auto manage cookies")
    static let autoconsentModalDenyButton = NSLocalizedString("autoconsent.modal.cta.deny", value: "No Thanks", comment: "Deny button for modal asking the user to auto manage cookies")

    // MARK: - Cookie Pop-up Protection Opt-In Dialog
    static let cookiePopupProtectionOptInBadge = NSLocalizedString("cookie-popup-protection.opt-in.badge", value: "New", comment: "Small 'NEW' badge shown in the titlebar of the Cookie Pop-up Protection opt-in dialog")
    static let cookiePopupProtectionOptInConfirm = NSLocalizedString("cookie-popup-protection.opt-in.confirm", value: "Confirm", comment: "Confirm button in the Cookie Pop-up Protection opt-in dialog")
    static let cookiePopupProtectionOptInFooter = NSLocalizedString("cookie-popup-protection.opt-in.footer", value: "You can always adjust later in\n**Settings** > **Cookie Pop-Up Protection**.", comment: "Footer text in the Cookie Pop-up Protection opt-in dialog, shown across two lines. The text between ** ** is rendered bold; \\n is an explicit line break.")
    static let cookiePopupProtectionOptInEnabledTitle = NSLocalizedString("cookie-popup-protection.opt-in.enabled.title", value: "Tired of cookie pop-ups\nthat don't let you opt out?", comment: "Title of the opt-in dialog when cookie pop-up protection is already enabled. \\n is an intentional line break for English; translations can omit it.")
    static let cookiePopupProtectionOptInEnabledBody = NSLocalizedString("cookie-popup-protection.opt-in.enabled.body", value: "We can save you a click and accept these\ncookies for you.", comment: "Body of the opt-in dialog when cookie pop-up protection is already enabled. \\n is an intentional line break for English; translations can omit it.")
    static let cookiePopupProtectionOptInEnabledPrimaryOption = NSLocalizedString("cookie-popup-protection.opt-in.enabled.primary-option", value: "Accept cookies that can't be rejected", comment: "Primary option when cookie pop-up protection is already enabled")
    static let cookiePopupProtectionOptInEnabledSecondaryOption = NSLocalizedString("cookie-popup-protection.opt-in.enabled.secondary-option", value: "I'll keep accepting them myself", comment: "Secondary option when cookie pop-up protection is already enabled")
    static let cookiePopupProtectionOptInDisabledTitle = NSLocalizedString("cookie-popup-protection.opt-in.disabled.title", value: "Tired of cookie pop-ups\nthat won't leave you alone?", comment: "Title of the opt-in dialog when cookie pop-up protection is off. \\n is an intentional line break for English; translations can omit it.")
    static let cookiePopupProtectionOptInDisabledBody = NSLocalizedString("cookie-popup-protection.opt-in.disabled.body", value: "We'll aim to reject as many cookies as possible. If there's no reject option, we'll save you a click and accept these cookies for you.", comment: "Body of the opt-in dialog when cookie pop-up protection is off")
    static let cookiePopupProtectionOptInDisabledPrimaryOption = NSLocalizedString("cookie-popup-protection.opt-in.disabled.primary-option", value: "Reject when possible or accept for me", comment: "Primary option when cookie pop-up protection is off")
    static let cookiePopupProtectionOptInDisabledSecondaryOption = NSLocalizedString("cookie-popup-protection.opt-in.disabled.secondary-option", value: "I'll keep handling them myself", comment: "Secondary option when cookie pop-up protection is off")

    static func autoconsentStatsPopoverTitle(count: Int) -> String {
        let localized = NSLocalizedString("autoconsent.stats.popover.title",
                                         value: "%d cookie pop-ups blocked",
                                         comment: "Title for autoconsent stats popover showing number of blocked cookie pop-ups")
        return String(format: localized, count)
    }

    static let autoconsentStatsPopoverMessage = NSLocalizedString("autoconsent.stats.popover.message", value: "Open a new tab to see your stats.", comment: "Message for autoconsent stats popover prompting user to open new tab")

    static let recentlyVisitedMenuSection = NSLocalizedString("history.menu.recently.visited", value: "Recently Visited", comment: "Section header of the history menu")

    static let showBookmarksBar = NSLocalizedString("bookmarks.bar.show", value: "Bookmarks Bar", comment: "Menu item for showing the bookmarks bar")
    static let showBookmarksBarPreference = NSLocalizedString("bookmarks.bar.preferences.show", value: "Show Bookmarks Bar", comment: "Preference item for showing the bookmarks bar")
    static let showBookmarksBarAlways = NSLocalizedString("bookmarks.bar.show.always", value: "Always show", comment: "Preference for always showing the bookmarks bar")
    static let showBookmarksBarNewTabOnly = NSLocalizedString("bookmarks.bar.show.new-tab-only", value: "Only show on New Tab", comment: "Preference for only showing the bookmarks bar on new tab")
    static let bookmarksBarFolderEmpty = NSLocalizedString("bookmarks.bar.folder.empty", value: "Empty", comment: "Empty state for a bookmarks bar folder")
    static let bookmarksBarContextMenuDelete = NSLocalizedString("bookmarks.bar.context-menu.delete", value: "Delete", comment: "Delete menu item for the bookmarks bar context menu")
    static let bookmarksBarContextMenuReorderByName = NSLocalizedString("bookmarks.bar.context-menu.reorder-by-name", value: "Sort by Name Permanently", comment: "Sort by Name Permanently menu item for bookmark folder context menus")
    static let bookmarksUndoActionReorderByName = NSLocalizedString("bookmarks.undo-action.reorder-by-name", value: "Sort by Name Permanently", comment: "Undo and redo action name for permanently sorting bookmarks by name")
    static let bookmarksBarContextMenuMoveToEnd = NSLocalizedString("bookmarks.bar.context-menu.move-to-end", value: "Move to End", comment: "Move to End menu item for the bookmarks bar context menu")

    static let inviteDialogGetStartedButton = NSLocalizedString("invite.dialog.get.started.button", value: "Get Started", comment: "Get Started button on an invite dialog")
    static let inviteDialogUnrecognizedCodeMessage = NSLocalizedString("invite.dialog.unrecognized.code.message", value: "We didn’t recognize this Invite Code.", comment: "Message to show after user enters an unrecognized invite code")

    // MARK: - Bitwarden

    static let passwordManager = NSLocalizedString("password.manager", value: "Password Manager", comment: "Section header")
    static let bitwardenPreferencesUnableToConnect = NSLocalizedString("bitwarden.preferences.unable-to-connect", value: "Unable to find or connect to Bitwarden", comment: "Dialog telling the user Bitwarden (a password manager) is not available")
    static let bitwardenPreferencesCompleteSetup = NSLocalizedString("bitwarden.preferences.complete-setup", value: "Complete Setup…", comment: "action option that prompts the user to complete the setup process in Bitwarden preferences")
    static let bitwardenPreferencesOpenBitwarden = NSLocalizedString("bitwarden.preferences.open-bitwarden", value: "Open Bitwarden", comment: "Button to open Bitwarden app")
    static let bitwardenPreferencesUnlock = NSLocalizedString("bitwarden.preferences.unlock", value: "Unlock Bitwarden", comment: "Asks the user to unlock the password manager Bitwarden")
    static let bitwardenPreferencesRun = NSLocalizedString("bitwarden.preferences.run", value: "Bitwarden app not running", comment: "Warns user that the password manager Bitwarden app is not running")
    static let bitwardenError = NSLocalizedString("bitwarden.error", value: "Unable to find or connect to Bitwarden", comment: "This message appears when the application is unable to find or connect to Bitwarden, indicating a connection issue.")
    static let bitwardenNotInstalled = NSLocalizedString("bitwarden.not.installed", value: "Bitwarden app is not installed", comment: "")
    static let bitwardenOldVersion = NSLocalizedString("bitwarden.old.version", value: "Please update Bitwarden to the latest version", comment: "Message that warns user they need to update their password manager Bitwarden app vesion")
    static let bitwardenIncompatible = NSLocalizedString("bitwarden.incompatible", value: "The following Bitwarden versions are incompatible with DuckDuckGo: v2025.5.0, v2025.5.1. Please downgrade to an older version by following these steps:", comment: "Message that warns user that specific Bitwarden app vesions are not compatible with this app")
    static let bitwardenIncompatibleStep1 = NSLocalizedString("bitwarden.incompatible.step.1", value: "Download v2025.4.2", comment: "First step to downgrade Bitwarden")
    static let bitwardenIncompatibleStep2 = NSLocalizedString("bitwarden.incompatible.step.2", value: "2. Open the downloaded DMG file and drag the Bitwarden application to\nthe /Applications folder.", comment: "Second step to downgrade Bitwarden")
    static let bitwardenIntegrationNotApproved = NSLocalizedString("bitwarden.integration.not.approved", value: "Integration with DuckDuckGo is not approved in Bitwarden app", comment: "While the user tries to connect the DuckDuckGo Browser to password manager Bitwarden This message indicates that the integration with DuckDuckGo has not been approved in the Bitwarden app.")
    static let bitwardenMissingHandshake = NSLocalizedString("bitwarden.missing.handshake", value: "Missing handshake", comment: "While the user tries to connect the DuckDuckGo Browser to password manager Bitwarden This message indicates a missing handshake (a way for two devices or systems to say hello to each other and agree to communicate or exchange information).")
    static let bitwardenWaitingForHandshake = NSLocalizedString("bitwarden.waiting.for.handshake", value: "Waiting for the handshake approval in Bitwarden app", comment: "While the user tries to connect the DuckDuckGo Browser to password manager Bitwarden This message indicates the system is waiting for the handshake (a way for two devices or systems to say hello to each other and agree to communicate or exchange information).")
    static let bitwardenCantAccessContainer = NSLocalizedString("bitwarden.cant.access.container", value: "DuckDuckGo needs permission to access Bitwarden. You can grant DuckDuckGo Full Disk Access in System Settings, or switch back to the built-in password manager.", comment: "Requests user Full Disk access in order to access password manager Birwarden")
    static let bitwardenHanshakeNotApproved = NSLocalizedString("bitwarden.handshake.not.approved", value: "Handshake not approved in Bitwarden app", comment: "It appears in a dialog when the users are connecting to Bitwardern and shows the status of the action. This message indicates that the handshake process was not approved in the Bitwarden app.")
    static let bitwardenConnecting = NSLocalizedString("bitwarden.connecting", value: "Connecting to Bitwarden", comment: "It appears in a dialog when the users are connecting to Bitwardern and shows the status of the action, in this case we are in the progress of connecting the browser to the Bitwarden password maanger.")
    static let bitwardenWaitingForStatusResponse = NSLocalizedString("bitwarden.waiting.for.status.response", value: "Waiting for the status response from Bitwarden", comment: "It appears in a dialog when the users are connecting to Bitwardern and shows the status of the action, in this case that the application is currently waiting for a response from the Bitwarden service.")

    static let connectToBitwarden = NSLocalizedString("bitwarden.connect.title", value: "Connect to Bitwarden", comment: "Title for the Bitwarden onboarding flow")

    static let connectToBitwardenDescription = NSLocalizedString("bitwarden.connect.description", value: "We’ll walk you through connecting to Bitwarden, so you can use it in DuckDuckGo.", comment: "Description for when the user wants to connect the browser to the password manager Bitwarned.")

    static let connectToBitwardenPrivacy = NSLocalizedString("bitwarden.connect.privacy", value: "Privacy", comment: "")
    static let installBitwarden = NSLocalizedString("bitwarden.install", value: "Install Bitwarden", comment: "Button to install Bitwarden app")
    static let installBitwardenInfo = NSLocalizedString("bitwarden.install.info", value: "To begin setup, first install Bitwarden from the App Store.", comment: "Setup of the integration with Bitwarden app")
    static let afterBitwardenInstallationInfo = NSLocalizedString("after.bitwarden.installation.info", value: "After installing, return to DuckDuckGo to complete the setup.", comment: "Setup of the integration with Bitwarden app")
    static let bitwardenAppFound = NSLocalizedString("bitwarden.app.found", value: "Bitwarden app found!", comment: "Setup of the integration with Bitwarden app")
    static let lookingForBitwarden = NSLocalizedString("looking.for.bitwarden", value: "Bitwarden not installed…", comment: "Setup of the integration with Bitwarden app")
    static let allowIntegration = NSLocalizedString("allow.integration", value: "Allow Integration with DuckDuckGo", comment: "Setup of the integration with Bitwarden app")
    static let openBitwardenAndLogInOrUnlock = NSLocalizedString("open.bitwarden.and.log.in.or.unlock", value: "Open Bitwarden and Log in or Unlock your vault.", comment: "Setup of the integration with Bitwarden app")
    static let selectBitwardenPreferences = NSLocalizedString("select.bitwarden.preferences", value: "Select Bitwarden → Preferences from the Mac menu bar.", comment: "Setup of the integration with Bitwarden app (up to and including macOS 12)")
    static let selectBitwardenSettings = NSLocalizedString("select.bitwarden.settings", value: "Select Bitwarden → Settings from the Mac menu bar.", comment: "Setup of the integration with Bitwarden app (macOS 13 and above)")
    static let scrollToFindAppSettings = NSLocalizedString("scroll.to.find.app.settings", value: "Scroll to find the App Settings (All Accounts) section.", comment: "Setup of the integration with Bitwarden app")
    static let checkAllowIntegration = NSLocalizedString("check.allow.integration", value: "Check Allow integration with DuckDuckGo.", comment: "Setup of the integration with Bitwarden app")
    static let openBitwarden = NSLocalizedString("open.bitwarden", value: "Open Bitwarden", comment: "Button to open Bitwarden app")
    static let bitwardenIsReadyToConnect = NSLocalizedString("bitwarden.is.ready.to.connect", value: "Bitwarden is ready to connect to DuckDuckGo!", comment: "Setup of the integration with Bitwarden app")
    static let bitwardenWaitingForPermissions = NSLocalizedString("bitwarden.waiting.for.permissions", value: "Waiting for permission to use Bitwarden in DuckDuckGo…", comment: "Setup of the integration with Bitwarden app")
    static let bitwardenIntegrationComplete = NSLocalizedString("bitwarden.integration.complete", value: "Bitwarden integration complete!", comment: "Setup of the integration with Bitwarden app")
    static let bitwardenIntegrationCompleteInfo = NSLocalizedString("bitwarden.integration.complete.info", value: "You are now using Bitwarden as your password manager.", comment: "Setup of the integration with Bitwarden app")

    static let bitwardenCommunicationInfo = NSLocalizedString("bitwarden.connect.communication-info", value: "All communication between Bitwarden and DuckDuckGo is encrypted and the data never leaves your device.", comment: "Warns users that all communication between the DuckDuckGo browser and the password manager Bitwarden is encrypted and doesn't leave the user device")
    static let bitwardenHistoryInfo = NSLocalizedString("bitwarden.connect.history-info", value: "Bitwarden will have access to your browsing history.", comment: "Warn users that the password Manager Bitwarden will have access to their browsing history")

    static let showAutofillShortcut = NSLocalizedString("pinning.show-autofill-shortcut", value: "Show Passwords Shortcut", comment: "Menu item for showing the passwords shortcut")
    static let hideAutofillShortcut = NSLocalizedString("pinning.hide-autofill-shortcut", value: "Hide Passwords Shortcut", comment: "Menu item for hiding the passwords shortcut")

    static let showBookmarksShortcut = NSLocalizedString("pinning.show-bookmarks-shortcut", value: "Show Bookmarks Shortcut", comment: "Menu item for showing the bookmarks shortcut")
    static let hideBookmarksShortcut = NSLocalizedString("pinning.hide-bookmarks-shortcut", value: "Hide Bookmarks Shortcut", comment: "Menu item for hiding the bookmarks shortcut")

    static let showDownloadsShortcut = NSLocalizedString("pinning.show-downloads-shortcut", value: "Show Downloads Shortcut", comment: "Menu item for showing the downloads shortcut")
    static let hideDownloadsShortcut = NSLocalizedString("pinning.hide-downloads-shortcut", value: "Hide Downloads Shortcut", comment: "Menu item for hiding the downloads shortcut")

    static let showShareShortcut = NSLocalizedString("pinning.show-share-shortcut", value: "Show Share Shortcut", comment: "Menu item for showing the share shortcut")
    static let hideShareShortcut = NSLocalizedString("pinning.hide-share-shortcut", value: "Hide Share Shortcut", comment: "Menu item for hiding the share shortcut")

    static let showNetworkProtectionShortcut = NSLocalizedString("pinning.show-netp-shortcut", value: "Show VPN Shortcut", comment: "Menu item for showing the NetP shortcut")
    static let hideNetworkProtectionShortcut = NSLocalizedString("pinning.hide-netp-shortcut", value: "Hide VPN Shortcut", comment: "Menu item for hiding the NetP shortcut")

    // Internal only — not localized
    static let showFeedbackShortcut = "Show Feedback Shortcut"
    static let hideFeedbackShortcut = "Hide Feedback Shortcut"


    // MARK: - Tooltips

    static let passwordsShortcutTooltip = NSLocalizedString("tooltip.passwords.shortcut", value: "Passwords", comment: "Tooltip for the passwords shortcut")

    static let homeButtonTooltip = NSLocalizedString("tooltip.home.button", value: "Home", comment: "Tooltip for the home button")

    static let bookmarksShortcutTooltip = NSLocalizedString("tooltip.bookmarks.shortcut", value: "Bookmarks", comment: "Tooltip for the bookmarks shortcut")
    static let downloadsShortcutTooltip = NSLocalizedString("tooltip.downloads.shortcut", value: "Downloads", comment: "Tooltip for the downloads shortcut")
    static let feedbackShortcutTooltip = "Send Internal Feedback" // Internal only — not localized

    static let addItemTooltip = NSLocalizedString("tooltip.autofill.add-item", value: "Add item", comment: "Tooltip for the Add Item button")
    static let moreOptionsTooltip = NSLocalizedString("tooltip.autofill.more-options", value: "More options", comment: "Tooltip for the More Options button")

    static let newBookmarkTooltip = NSLocalizedString("tooltip.bookmarks.new-bookmark", value: "New bookmark", comment: "Tooltip for the New Bookmark button")
    static let newFolderTooltip = NSLocalizedString("tooltip.bookmarks.new-folder", value: "New folder", comment: "Tooltip for the New Folder button")
    static let manageBookmarksTooltip = NSLocalizedString("tooltip.bookmarks.manage-bookmarks", value: "Manage bookmarks", comment: "Tooltip for the Manage Bookmarks button")
    static let bookmarksManage = NSLocalizedString("bookmarks.manage", value: "Manage", comment: "Button for opening the bookmarks management interface")
    static let bookmarksSearch = NSLocalizedString("tooltip.bookmarks.search", value: "Search bookmarks", comment: "Tooltip to activate the bookmark search")
    static let bookmarksSort = NSLocalizedString("tooltip.bookmarks.sort", value: "Sort", comment: "Tooltip to activate the bookmark sort")
    static let bookmarksSortByNameTitle = NSLocalizedString("tooltip.bookmarks.sort.name.title", value: "Sort by Name", comment: "Title when bookmark sort by name is enabled")
    static let bookmarksSortViewTitle = NSLocalizedString("tooltip.bookmarks.sort.view.title", value: "Sort View", comment: "Title for the bookmark sort view button")
    static let bookmarksSortViewByNameTitle = NSLocalizedString("tooltip.bookmarks.sort.view.name.title", value: "Sort View by Name", comment: "Title when bookmark sort by name is enabled")
    static let bookmarksSortViewTooltip = NSLocalizedString("tooltip.bookmarks.sort.view", value: "Sort bookmarks view", comment: "Tooltip to activate the bookmark sort view")
    static let bookmarksSortManual = NSLocalizedString("bookmarks.sort.manual", value: "Manual", comment: "Button to sort bookmarks by manual")
    static let bookmarksSortByName = NSLocalizedString("bookmarks.sort.name", value: "Name", comment: "Button to sort bookmarks by name ascending")
    static let bookmarksSortByNameAscending = NSLocalizedString("bookmarks.sort.name.asc", value: "Ascending", comment: "Button to sort bookmarks by name ascending")
    static let bookmarksSortByNameDescending = NSLocalizedString("bookmarks.sort.name.desc", value: "Descending", comment: "Button to sort bookmarks by name descending")

    static let bookmarksEmptyStateTitle = NSLocalizedString("bookmarks.empty.state.title", value: "No bookmarks yet", comment: "Title displayed in Bookmark Manager when there is no bookmarks yet")
    static let bookmarksEmptyStateMessage = NSLocalizedString("bookmarks.empty.state.message2", value: "Import bookmarks from another browser or sync them on DuckDuckGo across your devices.", comment: "Text displayed in Bookmark Manager when there is no bookmarks yet")
    static let bookmarksEmptyStateImportButtonTitle = NSLocalizedString("bookmarks.empty.state.importButton.title", value: "Import Bookmarks", comment: "")
    static let bookmarksEmptyStateSyncButtonTitle = NSLocalizedString("bookmarks.empty.state.syncButton.title", value: "Sync Bookmarks", comment: "")

    static let bookmarksEmptySearchResultStateTitle = NSLocalizedString("bookmarks.empty.search.resukt..state.title", value: "No bookmarks found", comment: "Title displayed in Bookmark Panel when there is no bookmarks that match the search query")
    static let bookmarksEmptySearchResultStateMessage = NSLocalizedString("bookmarks.empty.search.result.state.message", value: "Try different search terms.", comment: "Text displayed in Bookmark Panel when there is no bookmarks that match the search query")

    static let openDownloadsFolderTooltip = NSLocalizedString("tooltip.downloads.open-downloads-folder", value: "Open downloads folder", comment: "Tooltip for the Open Downloads Folder button")
    static let clearDownloadHistoryTooltip = NSLocalizedString("tooltip.downloads.clear-download-history", value: "Clear download history", comment: "Tooltip for the Clear Downloads button")

    static let newTabTooltip = NSLocalizedString("tooltip.tab.new-tab", value: "Open a new tab", comment: "Tooltip for the New Tab button")
    static let clearBrowsingHistoryTooltip = NSLocalizedString("tooltip.fire.clear-browsing-history", value: "Clear browsing history", comment: "Tooltip for the Fire button")
    static let navigateBackTooltipHeader = NSLocalizedString("tooltip.navigation.back.header", value: "Show the previous page", comment: "Tooltip for the Back button header")
    static let navigateBackTooltipFooter = NSLocalizedString("tooltip.navigation.back.footer", value: "Click and hold to show history", comment: "Tooltip for the Back button footer")

    static let navigateForwardTooltipHeader = NSLocalizedString("tooltip.navigation.forward.header", value: "Show the next page", comment: "Tooltip for the Forward button header")
    static let navigateForwardTooltipFooter = NSLocalizedString("tooltip.navigation.forward.footer", value: "Click and hold to show history", comment: "Tooltip for the Forward button footer")

    static let refreshPageTooltip = NSLocalizedString("tooltip.navigation.refresh", value: "Reload this page", comment: "Tooltip for the Refresh button")
    static let stopLoadingTooltip = NSLocalizedString("tooltip.navigation.stop", value: "Stop loading this page", comment: "Tooltip for the Stop Navigation button")
    static let applicationMenuTooltip = NSLocalizedString("tooltip.application-menu.show", value: "Open application menu", comment: "Tooltip for the Application Menu button")

    static let privacyDashboardButton = NSLocalizedString("title.privacy-dashboard.button", value: "Privacy Dashboard", comment: "Title for the Privacy Dashboard button")
    static let privacyDashboardTooltip = NSLocalizedString("tooltip.privacy-dashboard.show", value: "Show the Privacy Dashboard and manage site settings", comment: "Tooltip for the Privacy Dashboard button")
    static let addBookmarkTooltip = NSLocalizedString("tooltip.bookmark.add", value: "Bookmark this page", comment: "Tooltip for the Add Bookmark button")
    static let editBookmarkTooltip = NSLocalizedString("tooltip.bookmark.edit", value: "Edit bookmark", comment: "Tooltip for the Edit Bookmark button")

    static let findInPageCloseTooltip = NSLocalizedString("tooltip.find-in-page.close", value: "Close find bar", comment: "Tooltip for the Find In Page bar's Close button")
    static let findInPageNextTooltip = NSLocalizedString("tooltip.find-in-page.next", value: "Next result", comment: "Tooltip for the Find In Page bar's Next button")
    static let findInPagePreviousTooltip = NSLocalizedString("tooltip.find-in-page.previous", value: "Previous result", comment: "Tooltip for the Find In Page bar's Previous button")
    static let findInPageTextFieldPlaceholder = NSLocalizedString("find-in-page.text-field.placeholder", value: "Find in page", comment: "Placeholder text for the text field where the user inputs strings to searcg in the web page")

    static let copyUsernameTooltip = NSLocalizedString("autofill.copy-username", value: "Copy username", comment: "Tooltip for the Autofill panel's Copy Username button")
    static let copyPasswordTooltip = NSLocalizedString("autofill.copy-password", value: "Copy password", comment: "Tooltip for the Autofill panel's Copy Password button")
    static let showPasswordTooltip = NSLocalizedString("autofill.show-password", value: "Show password", comment: "Tooltip for the Autofill panel's Show Password button")
    static let hidePasswordTooltip = NSLocalizedString("autofill.hide-password", value: "Hide password", comment: "Tooltip for the Autofill panel's Hide Password button")

    static let autofillShowCardCvvTooltip = NSLocalizedString("autofill.show-card-cvv", value: "Show CVV", comment: "Tooltip for the Autofill panel's Show CVV button")
    static let autofillHideCardCvvTooltip = NSLocalizedString("autofill.hide-card-cvv", value: "Hide CVV", comment: "Tooltip for the Autofill panel's Hide CVV button")

    static let databaseFactoryFailedMessage = NSLocalizedString("database.factory.failed.message", value: "There was an error initializing the database", comment: "Alert title when we fail to init database")
    static let databaseFactoryFailedInformative = NSLocalizedString("database.factory.failed.information", value: "Restart your Mac and try again", comment: "Info to restart macOS after database init failure")

    static func passwordManagerPopoverTitle(managerName: String) -> String {
        let localized = NSLocalizedString("autofill.popover.password-manager-title", value: "You're using %@ to manage passwords", comment: "Explanation of what password manager is being used")
        return String(format: localized, managerName)
    }
    static let passwordManagerPopoverSettingsButton = NSLocalizedString("autofill.popover.settings-button", value: "Settings", comment: "Open Settings Button")
    static let passwordManagerPopoverChangeInSettingsLabel = NSLocalizedString("autofill.popover.change-in", value: "Change in", comment: "Suffix of the label - change in settings - ")

    static func passwordManagerPopoverConnectedToUser(user: String) -> String {
        let localized = NSLocalizedString("autofill.popover.password-manager-connected-to-user", value: "Connected to user %@", comment: "Label describing what user is connected to the password manager")
        return String(format: localized, user)
    }

    static func passwordManagerAutosavePopoverText(domain: String) -> String {
        let localized = NSLocalizedString("autofill.popover.autosave.text", value: "Password saved for %@", comment: "Text confirming a password has been saved for the %@ domain")
        return String(format: localized, domain)
    }

    static let passwordManagerAutosaveButtonText = NSLocalizedString("autofill.popover.autosave.button.text",
                                                                     value: "View",
                                                                     comment: "Button to view the recently autosaved password")

    static let passwordManagerAutoPinnedPopoverText = NSLocalizedString("autofill.popover.passwords.auto-pinned.text", value: "Shortcut Added!", comment: "Text confirming the password manager has been pinned to the toolbar")

    static let passwordManagerPinnedPromptPopoverText = NSLocalizedString("autofill.popover.passwords.pin-prompt.text",
                                                                          value: "Add passwords shortcut?",
                                                                          comment: "Text prompting user to pin the password manager shortcut to the toolbar")
    static let passwordManagerPinnedPromptPopoverButtonText = NSLocalizedString("autofill.popover.passwords.pin-prompt.button.text",
                                                                                value: "Add Shortcut",
                                                                                comment: "Button to pin the password manager shortcut to the toolbar")

    static func openPasswordManagerButton(managerName: String) -> String {
        let localized = NSLocalizedString("autofill.popover.open-password-manager", value: "Open %@", comment: "Open password manager button")
        return String(format: localized, managerName)
    }

    static let passwordManagerLockedStatus = NSLocalizedString("autofill.manager.status.locked", value: "Locked", comment: "Locked status for password manager")
    static let passwordManagerUnlockedStatus = NSLocalizedString("autofill.manager.status.unlocked", value: "Unlocked", comment: "Unlocked status for password manager")

    static func alertTitle(from domain: String) -> String {
        let localized = NSLocalizedString("alert.title", value: "A message from %@", comment: "Title formatted with presenting domain")
        return String(format: localized, domain)
    }

    static let noAccessToDownloadsFolderHeader = NSLocalizedString("no.access.to.downloads.folder.header", value: "DuckDuckGo needs permission to access your Downloads folder", comment: "Header of the alert dialog warning the user they need to give the browser permission to access the Downloads folder")

    private static let noAccessToDownloadsFolderLegacy = NSLocalizedString("no.access.to.downloads.folder.legacy", value: "Grant access in Security & Privacy preferences in System Settings.", comment: "Alert presented to user if the app doesn't have rights to access Downloads folder. This is used for macOS version 12 and below")
    private static let noAccessToDownloadsFolderModern = NSLocalizedString("no.access.to.downloads.folder.modern", value: "Grant access in Privacy & Security preferences in System Settings.", comment: "Alert presented to user if the app doesn't have rights to access Downloads folder. This is used for macOS version 13 and above")

    static var noAccessToDownloadsFolder: String {
        if #available(macOS 13.0, *) {
            return noAccessToDownloadsFolderModern
        } else {
            return noAccessToDownloadsFolderLegacy
        }
    }

    static let cannotOpenFileAlertHeader = NSLocalizedString("cannot.open.file.alert.header", value: "Cannot Open File", comment: "Header of the alert dialog informing user it is not possible to open the file")
    static let cannotOpenFileAlertInformative = NSLocalizedString("cannot.open.file.alert.informative", value: "The App Store version of DuckDuckGo can only access local files if you drag-and-drop them into a browser window.\n\n To navigate local files using the address bar, please download DuckDuckGo directly from https://duckduckgo.com/mac.", comment: "Informative of the alert dialog informing user it is not possible to open the file")

    // MARK: New Tab
    // Context Menu
    static let newTabBottomPopoverTitle = NSLocalizedString("newTab.bottom.popover.title", value: "New Tab Page", comment: "Title of the popover that appears when pressing the bottom right button")
    static let newTabMenuItemShowSearchBar = NSLocalizedString("newTab.menu.item.show.search.bar", value: "Show Search Box", comment: "Title of the menu item in the home page to show/hide search box (search field)")
    static let newTabMenuItemShowFavorite = NSLocalizedString("newTab.menu.item.show.favorite", value: "Show Favorites", comment: "Title of the menu item in the home page to show/hide favorite section")
    static let newTabMenuItemShowContinuteSetUp = NSLocalizedString("newTab.menu.item.show.continue.setup", value: "Show Next Steps", comment: "Title of the menu item in the home page to show/hide continue setup section")
    static let newTabMenuItemShowRecentActivity = NSLocalizedString("newTab.menu.item.show.recent.activity", value: "Show Recent Activity", comment: "Title of the menu item in the home page to show/hide recent activity section")

    static let newTabPageContextMenuSearch = NSLocalizedString("newtabpage.context.menu.search", value: "Search", comment: "Context menu item to manage Search section on the New Tab Page")
    static let newTabPageContextMenuFavorites = NSLocalizedString("newtabpage.context.menu.favorites", value: "Favorites", comment: "Context menu item to manage Favorites section on the New Tab Page")
    static let newTabPageContextMenuProtectionsReport = NSLocalizedString("newtabpage.context.menu.protections.report", value: "Protections Report", comment: "Context menu item to manage Protections Report section on the New Tab Page")
    static let newTabPageContextMenuShowDuckAI = NSLocalizedString("newtabpage.context.menu.show.duckai", value: "Show Duck.ai in Search Box", comment: "Context menu item to manage Duck.ai on the New Tab Page")
    static let newTabPageContextMenuOpenDuckAISettings = NSLocalizedString("newtabpage.context.menu.open.duckai.settings", value: "AI Settings", comment: "Context menu item to open AI Settings from the New Tab Page")

    // Favorites
    static let newTabFavoriteSectionTitle = NSLocalizedString("newTab.favorites.section.title", value: "Favorites", comment: "Title of the Favorites section in the home page")
    static let newTabOmnibarSectionTitle = NSLocalizedString("newTab.favorites.section.omnibar", value: "Search", comment: "Title of the Search section in the home page")
    static let newTabAIChatSectionTitle = NSLocalizedString("newTab.aichat.section.title", value: "Duck.ai", comment: "Title of the Duck.ai section in the home page")

    // Recent Activity
    static let newTabProtectionsReportSectionTitle = NSLocalizedString("newTab.protections.section.title", value: "Protections Report", comment: "Title of the Protections Report section in the home page")
    static let newTabRecentActivitySectionTitle = NSLocalizedString("newTab.recent.activity.section.title", value: "Recent Activity", comment: "Title of the RecentActivity section in the home page")
    static let newTabPrivacyStatsSectionTitle = NSLocalizedString("newTab.privacy.stats.section.title", value: "Protection Stats", comment: "Title of the Privacy Stats section in the home page")
    static let justNow = NSLocalizedString("newTab.recent.activity.just.now", value: "Just now", comment: "Relative timestamp for a URL that was last visited within recent 60 seconds")
    static let burnerWindowHeader = NSLocalizedString("burner.window.header", value: "Fire Window", comment: "Header shown on the hompage of the Fire Window")
    static let burnerTabHomeTitle = NSLocalizedString("burner.tab.home.title", value: "New Fire Tab", comment: "Tab title for Fire Tab")
    static let burnerHomepageDescription1 = NSLocalizedString("burner.homepage.description.1", value: "Browse without saving local history", comment: "Descriptions of features Fire page. Provides information about browsing functionalities such as browsing without saving local history, signing in to a site with a different account, and troubleshooting websites.")
    static let burnerHomepageDescription2 = NSLocalizedString("burner.homepage.description.2", value: "Sign in to a site with a different account", comment: "Descriptions of features Fire page. Provides information about browsing functionalities such as browsing without saving local history, signing in to a site with a different account, and troubleshooting websites.")
    static let burnerHomepageDescription3 = NSLocalizedString("burner.homepage.description.3", value: "Troubleshoot websites", comment: "Descriptions of features Fire page. Provides information about browsing functionalities such as browsing without saving local history, signing in to a site with a different account, and troubleshooting websites.")
    static let burnerHomepageDescription4 = NSLocalizedString("burner.homepage.description.4", value: "Fire windows are isolated from other browser data, and their data is burned when you close them. They have the same tracking protection as other windows.", comment: "This describes the functionality of one of out browser feature Fire Window, highlighting their isolation from other browser data and the automatic deletion of their data upon closure. Additionally, it emphasizes that fire windows offer the same level of tracking protection as other browsing windows.")

    // Subscription Promo on Fire Window (US locale only, no translation needed)
    static let subscriptionPromoTitle = "Boost protection beyond the Fire Window"
    static let subscriptionPromoSubtitle = "Protect even more with DuckDuckGo VPN."
    static let subscriptionPromoTryForFree = "Try for Free"
    static let subscriptionPromoLearnMore = "Learn More"

    // Email Protection Management
    static let disableEmailProtectionTitle = NSLocalizedString("disable.email.protection.title", value: "Disable Email Protection Autofill?", comment: "Title for alert shown when user disables email protection")
    static let disableEmailProtectionMessage = NSLocalizedString("disable.email.protection.mesage", value: "This will only disable Autofill for Duck Addresses in this browser. \n\n You can still manually enter Duck Addresses and continue to receive forwarded email.", comment: "Message for alert shown when user disables email protection")
    static let disable = NSLocalizedString("disable", value: "Disable", comment: "Email protection Disable button text")

    // "data-broker-protection.optionsMenu" - Menu item data broker protection feature
    static let dataBrokerProtectionOptionsMenuItem = "Personal Information Removal"
    // "tab.dbp.title" - Tab data broker protection title
    static let tabDataBrokerProtectionTitle = "Personal Information Removal"

    // Bookmarks bar prompt
    static let bookmarksBarPromptTitle = NSLocalizedString("bookmarks.bar.prompt.title", value: "Show Bookmarks Bar?", comment: "Title for bookmarks bar prompt")
    static let bookmarksBarPromptMessageMarkdown = NSLocalizedString("bookmarks.bar.prompt.message", value: "Show the Bookmarks Bar for quick access to your favorite bookmarks. You can adjust this later in **Settings** > **Appearance**.", comment: " message with markdown show for bookmarks bar prompt, make sure to keep the ** ** for the translated words Settings and Appearance")

    static let bookmarksBarPromptDismiss = NSLocalizedString("bookmarks.bar.prompt.dismiss", value: "Hide", comment: "Dismiss button label on bookmarks bar prompt")
    static let bookmarksBarPromptAccept = NSLocalizedString("bookmarks.bar.prompt.accept", value: "Show", comment: "Accept button label on bookmarks bar prompt")

    // MARK: Home Page Settings
    static let homePageSettingsOnboardingTitle = NSLocalizedString("home.page.settings.onboarding.title", value: "New search box, custom backgrounds & more!", comment: "Home Page Settings Onboarding message title")
    static let homePageSettingsOnboardingMessage = NSLocalizedString("home.page.settings.onboarding.message", value: "Add extra personality and pick what you want to see on your new tab page. Give it a try!", comment: "Home Page Settings Onboarding message")
    static let homePageSettingsTitle = NSLocalizedString("home.page.settings.header", value: "Customize", comment: "Home Page Settings title")
    static let goToSettings = NSLocalizedString("home.page.settings.go.to.settings", value: "Go to Settings", comment: "Settings button caption")
    static let solidColors = NSLocalizedString("home.page.settings.solid.colors", value: "Solid Colors", comment: "Button caption for presenting available solid-color Home Page backgrounds")
    static let gradients = NSLocalizedString("home.page.settings.gradients", value: "Gradients", comment: "Button caption for presenting available Home Page background gradients")
    static let myBackgrounds = NSLocalizedString("home.page.settings.my.backgrounds", value: "My Backgrounds", comment: "Button caption for presenting available user-provided Home Page background images")
    static let myBackgroundsDisclaimer = NSLocalizedString("home.page.settings.my.backgrounds.disclaimer", value: "Images are stored on your device so DuckDuckGo can't see or access them.", comment: "Disclaimer explaining privacy of user-provided custom Home Page background images")
    static let addBackground = NSLocalizedString("home.page.settings.add.background", value: "Add Background", comment: "Button caption for adding user-provided Home Page background image")
    static let defaultBackground = NSLocalizedString("home.page.settings.default.background", value: "Default", comment: "Default as in 'default background'")
    static let deleteBackground = NSLocalizedString("home.page.settings.delete.background", value: "Delete Background", comment: "Context menu option to delete custom home page background image")
    static let cannotReadImageAlertMessage = NSLocalizedString("cannot.read.image.alert.message", value: "There was an issue uploading this file", comment: "Header of the alert dialog informing user that the app failed to load the provided custom background image")

    // MARK: Fireproof
    static let fireproofRemoveAllButton = NSLocalizedString("fireproof.domains.remove.all", value: "Remove All", comment: "Label of a button that allows the user to remove all the websites from the fireproofed list")
    static let fireproofSites = NSLocalizedString("fireproof.sites", value: "Fireproof Sites", comment: "Fireproof sites list title")
    static let fireproofAddCurrentButton = NSLocalizedString("fireproof.domains.add.current", value: "Add Current", comment: "Button adds the current website to the fireproofed list")
    static let fireproofAddButton = NSLocalizedString("fireproof.domains.add", value: "Add", comment: "Button adds a new fireproofed website")
    static let fireproofAddTitle = NSLocalizedString("fireproof.domains.add.title", value: "Add Fireproof Site", comment: "Title for the alert to add a fireproof site")
    static let fireproofCheckboxTitle = NSLocalizedString("fireproof.checkbox.title", value: "Ask to Fireproof websites when signing in", comment: "Fireproof settings checkbox title")
    static let fireproofExplanation = NSLocalizedString("fireproof.explanation", value: "When you Fireproof a site, cookies won't be erased and you'll stay signed in, even after using the Fire Button.", comment: "Fireproofing mechanism explanation")
    static let manageFireproofSites = NSLocalizedString("fireproof.manage-sites", value: "Manage Fireproof Sites…", comment: "Fireproof settings button caption")

    static let autoClear = NSLocalizedString("auto.delete", value: "Automatically Delete Data", comment: "Header of a section in Settings. The setting configures deleting data automatically after quitting the app.")
    static let automaticallyClearData = NSLocalizedString("automatically.clear.data", value: "Automatically delete tabs and browsing data when DuckDuckGo quits", comment: "Label after the checkbox in Settings which configures clearing data automatically after quitting the app.")
    static let autoClearAIChatHistory = NSLocalizedString("automatically.clear.chats", value: "Delete Duck.ai chat history when DuckDuckGo quits", comment: "Label after the checkbox in Settings which configures clearing Duck.ai chat history automatically after quitting the app.")
    static func warnBeforeQuit(_ clearChats: Bool) -> String {
        if clearChats {
            return NSLocalizedString("warn.before.quit.clearChats", value: "Warn me that tabs, data, and chats will be deleted when quitting", comment: "Label after the checkbox in Settings which configures a warning before clearing data and chats on the application termination.")
        } else {
            return NSLocalizedString("warn.before.quit", value: "Warn me that tabs and data will be deleted when quitting", comment: "Label after the checkbox in Settings which configures a warning before clearing data on the application termination.")
        }
    }
    static func warnBeforeQuitDialogHeader(_ clearChats: Bool) -> String {
        if clearChats {
            return NSLocalizedString("warn.before.quit.clearChats.dialog.header", value: "Clear tabs, browsing data, and chats and quit DuckDuckGo?", comment: "A header of warning before clearing data and chats on the application termination.")
        } else {
            return NSLocalizedString("warn.before.quit.dialog.header", value: "Clear tabs and browsing data and quit DuckDuckGo?", comment: "A header of warning before clearing data on the application termination.")
        }
    }
    static let warnBeforeQuitDialogCheckboxMessage = NSLocalizedString("warn.before.quit.dialog.checkbox.message", value: "Warn me every time", comment: "A label after checkbox to configure the warning before clearing data on the application termination.")
    static let disableAutoDeleteToEnableSessionRestore = NSLocalizedString("disable.auto.delete.to.enable.session.restore",
                                                                           value: "Your session won't be restored if Automatically Delete Data is turned on. Fire Windows also won’t be restored.",
                                                                           comment: "Information label in Settings. It tells user that to enable session restoration setting they have to disable burn on quit. Automatically Delete Data should match the string with 'auto.delete' key")
    static let showDataClearingSettings = NSLocalizedString("show.data.clearing.settings",
                                                            value: "Go to Data Clearing Settings",
                                                            comment: "Button in Settings. It navigates user to Data Clearing Settings. The Data Clearing string should match the string with the preferences.data-clearing key")
    static let showStartupSettings = NSLocalizedString("show.startup.settings",
                                                       value: "Go to Startup Settings",
                                                       comment: "Button in Data Clearing Settings. It navigates user to Startup Settings.")
    static let fireWindowSessionRestoreWarning = NSLocalizedString("fire.window.session.restore.warning",
                                                                   value: "Fire Windows won’t be restored with your session.",
                                                                   comment: "Warning message explaining that session restoration is not available when using Fire Window")
    static let fireAnimationSectionHeader = NSLocalizedString("fire.animation.section.setting", value: "Animation", comment: "Section header in Data Clearing related to the Fire Animation.")
    static let showFireAnimationToggleText = NSLocalizedString("fire.animation.toggle.value", value: "Show inferno animation when deleting data", comment: "Checkbox to toggle the fire animation to be on or off")

    // MARK: Crash Report
    static let crashReportTitle = NSLocalizedString("crash-report.title", value: "DuckDuckGo Privacy Browser quit unexpectedly.", comment: "Title of the dialog where the user can send a crash report")
    static let crashReportDescription = NSLocalizedString("crash-report.description", value: "Click “Send to DuckDuckGo“ to submit report to DuckDuckGo. Crash reports help DuckDuckGo diagnose issues and improve our products. No personal information is sent with this report.", comment: "Description of the dialog where the user can send a crash report")
    static let crashReportTextFieldTitle = NSLocalizedString("crash-report.textfield.title", value: "Problem Details", comment: "Title of the text field where the problems that caused the crashed are detailed")
    static let crashReportSendButton = NSLocalizedString("crash-report.send-button", value: "Send to DuckDuckGo", comment: "Button the user can press to send the crash report to DuckDuckGo")
    static let crashReportDontSendButton = NSLocalizedString("crash-report.dont-send-button", value: "Don’t Send", comment: "Button the user can press to not send the crash report")

    // MARK: Post-Crash Session Restore Prompt
    static let sessionRestorePromptTitle = NSLocalizedString("session.restore.prompt.title", value: "The browser didn’t quit as expected", comment: "Title of the prompt where the user can choose to restore the previous browser session after a crash")
    static let sessionRestorePromptMessage = NSLocalizedString("session.restore.prompt.message", value: "Would you like to restore tabs from your previous session?", comment: "Message of the prompt where the user can choose to restore the previous browser session after a crash")
    static let sessionRestorePromptExplanation: String = {
        let localized = NSLocalizedString("session.restore.prompt.explanation.markdown",
                                          value: "You can also do this later from **%1$@** → **%2$@**.",
                                          comment: "Explanation of how the user can restore the previous browser session after a crash later. Parameters are strings for the menu items where the session can be restored: History → Reopen All Windows From Last Session. Please make sure to keep **%1$@** and **%2$@** intact.")
        return String(format: localized, mainMenuHistory, mainMenuHistoryReopenAllWindowsFromLastSession)
    }()
    static let sessionRestorePromptButtonAccept = NSLocalizedString("session.restore.prompt.button.accept", value: "Restore Session", comment: "Button the user can press to restore the previous browser session after a crash")
    static let sessionRestorePromptButtonReject = NSLocalizedString("session.restore.prompt.button.reject", value: "No Thanks", comment: "Button the user can press to not restore the previous browser session after a crash")

    // MARK: Downloads
    static let downloadsDialogTitle = NSLocalizedString("downloads.dialog.title", value: "Downloads", comment: "Title of the dialog that manages the Downloads in the browser")
    static let downloadsOpenItem = NSLocalizedString("downloads.open.item", value: "Open", comment: "Contextual menu item in downloads manager to open the downloaded file")
    static let downloadsShowInFinderItem = NSLocalizedString("downloads.show-in-finder.item", value: "Show in Finder", comment: "Contextual menu item in downloads manager to show the downloaded file in Finder")
    static let downloadsCopyLinkItem = NSLocalizedString("downloads.copy-link.item", value: "Copy Download Link", comment: "Contextual menu item in downloads manager to copy the downloaded link")
    static let downloadsOpenWebsiteItem = NSLocalizedString("downloads.open-website.item", value: "Open Originating Website", comment: "Contextual menu item in downloads manager to open the downloaded file originating website")
    static let downloadsRemoveFromListItem = NSLocalizedString("downloads.remove-from-list.item", value: "Remove from List", comment: "Contextual menu item in downloads manager to remove the given downloaded from the list of downloaded files")
    static let downloadsStopItem = NSLocalizedString("downloads.stop.item", value: "Stop", comment: "Contextual menu item in downloads manager to stop the download")
    static let downloadsRestartItem = restartDownloadToolTip
    static let downloadsClearAllItem = NSLocalizedString("downloads.clear-all.item", value: "Clear All", comment: "Contextual menu item in downloads manager to clear all downloaded items from the list")
    static let downloadsNoRecentDownload = NSLocalizedString("downloads.no-recent-downloads", value: "No recent downloads", comment: "Label in the downloads manager that shows that there are no recently downloaded items")
    static let downloadsOpenDownloadsFolder = NSLocalizedString("downloads.open-downloads-folder", value: "Open Downloads Folder", comment: "Button in the downloads manager that allows the user to open the downloads folder")

    // MARK: Updates
    static let updateNewVersionAvailableMenuItem = NSLocalizedString("update.new.version.available.menu.item", value: "New version available - Update DuckDuckGo", comment: "Title of the menu item that informs user that a new update is available. Clicking on the menu item installs the update")
    static let updateAvailableMenuItemAppStore = NSLocalizedString("update.available.menu.item.app.store", value: "Update Available - Update in the App Store", comment: "Title of the menu item that informs user that a new update is available in the App Store. Clicking on the menu item takes the user to the App Store")
    static let updateReadyMenuItem = NSLocalizedString("update.ready.menu.item", value: "Update Ready - Restart to Update", comment: "Title of the menu item that informs user that a new update has been downloaded and the user should restart the app to update. Clicking on the menu item restarts the app")
    static let updateBannerRowReadyTitle = NSLocalizedString("update.banner.row.title", value: "Update ready", comment: "Title of the compact banner at the top of the browser menu that tells the user an update is ready to install")
    static let updateBannerRowAvailableTitle = NSLocalizedString("update.banner.row.available.title", value: "Update available", comment: "Title of the compact banner at the top of the browser menu in App Store builds that tells the user a new version is available in the App Store")
    static let updateBannerCardTitle = NSLocalizedString("update.banner.card.title", value: "New version available", comment: "Title of the illustrated card at the top of the browser menu that tells the user a new version of the browser is available")
    static let updateBannerOpenAppStoreButton = NSLocalizedString("update.banner.open-app-store.button", value: "Open App Store", comment: "Button in the update banner at the top of the browser menu that opens DuckDuckGo in the App Store")
    static let updatePromptUpdateButton = NSLocalizedString("update.prompt.update.button", value: "Update Now", comment: "Button in the update prompts in the browser menu. It downloads and installs the update")
    static let updatePromptRestartButton = NSLocalizedString("update.prompt.restart.button", value: "Restart Now", comment: "Button in the update prompts in the browser menu. It restarts the browser to install an update that has already downloaded")
    static let updateToolbarAvailableButton = NSLocalizedString("update.toolbar.available.button", value: "Update Available", comment: "Button next to the browser menu button that tells the user an update is available. It opens the App Store, or downloads and installs the update")
    static let updateToolbarRestartButton = NSLocalizedString("update.toolbar.restart.button", value: "Restart To Update", comment: "Button next to the browser menu button. It restarts the browser to install an update that has already downloaded")
    static let releaseNotesMenuItem = NSLocalizedString("release.notes.menu.item", value: "Release Notes", comment: "Title of the dialog menu item that opens release notes")
    static let whatsNewMenuItem = NSLocalizedString("whats.new.menu.item", value: "What's New", comment: "Title of the dialog menu item that opens the 'What's New' page")
    static let browserUpdatesTitle = NSLocalizedString("settings.browser.updates.title", value: "Browser Updates", comment: "Title of the section in Settings where people set up automatic vs manual updates")
    static let automaticUpdates = NSLocalizedString("settings.automatic.updates", value: "Automatically install updates (recommended)", comment: "Title of the checkbox item to set up automatic updates of the browser")
    static let manualUpdates = NSLocalizedString("settings.manual.updates", value: "Check for updates but let you choose to install them", comment: "Title of the checkbox item to set up manual updates of the browser")
    static let checkingForUpdate = NSLocalizedString("settings.checking.for.update", value: "Checking for update", comment: "Label informing users the app is currently checking for new update")
    static let downloadingUpdate = NSLocalizedString("settings.downloading.update", value: "Downloading update %@", comment: "Label informing users the app is currently downloading the update. This will contain a percentage")
    static let preparingUpdate = NSLocalizedString("settings.preparing.update", value: "Preparing update", comment: "Label informing users the app is preparing to update.")
    static let updateFailed = NSLocalizedString("settings.update.failed", value: "Update failed", comment: "Label informing users the app is unable to update.")
    static let upToDate = NSLocalizedString("settings.up.to.date", value: "DuckDuckGo is up to date", comment: "Label informing users the app is currently up to date and no update is required.")
    static let newerVersionAvailable = NSLocalizedString("settings.newer.version.available", value: "Newer version available", comment: "Label informing users the newer version of the app is available to install.")
    static let newerCriticalUpdateAvailable = NSLocalizedString("settings.newer.critical.update.available", value: "Critical update needed", comment: "Label informing users the critical update of the app is available to install.")
    static let lastChecked = NSLocalizedString("settings.last.checked", value: "Last checked", comment: "Label informing users what is the last time the app checked for the update.")
    static let restartToUpdate = NSLocalizedString("settings.restart.to.update", value: "Restart To Update", comment: "Button label triggering restart and update of the application.")
    static let runUpdate = NSLocalizedString("settings.run.update", value: "Update DuckDuckGo", comment: "Button label triggering update of the application.")
    static let retryUpdate = NSLocalizedString("settings.retry.update", value: "Retry Update", comment: "Button label triggering a retry of the update.")
    static let browserUpdatedNotification = NSLocalizedString("notification.browser.updated", value: "Browser Updated", comment: "Notification informing user the app has been updated")
    static let browserDowngradedNotification = NSLocalizedString("notification.browser.downgraded", value: "Browser Downgraded", comment: "Notification informing user the app has been downgraded")
    static let criticalUpdateNotification = NSLocalizedString("notification.critical.update", value: "Critical update needed.", comment: "Notification informing user a critical update is available.")
    static let updateAvailableNotification = NSLocalizedString("notification.update.available", value: "New version available.", comment: "Notification informing user the a version of app is available.")
    static let autoUpdateAction = NSLocalizedString("notification.auto.update.action", value: "Restart to update.", comment: "Action to take when an automatic update is available.")
    static let manualUpdateAction = NSLocalizedString("notification.manual.update.action", value: "Click here to update.", comment: "Action to take when a manual update is available.")
    static let manualUpdateAppStoreAction = NSLocalizedString("notification.manual.update.action.app.store", value: "Click here to update in the App Store.", comment: "App Store users action to take when a manual update is available.")
    static let viewDetails = NSLocalizedString("view.details.button", value: "View Details", comment: "Button title to open more details about the update")

    enum Bookmarks {
        enum Dialog {
            enum Title {
                static let addBookmark = NSLocalizedString("bookmarks.dialog.title.add", value: "Add Bookmark", comment: "Bookmark creation dialog title")
                static let addedBookmark = NSLocalizedString("bookmarks.dialog.title.added", value: "Bookmark Added", comment: "Bookmark added popover title")
                static let editBookmark = NSLocalizedString("bookmarks.dialog.title.edit", value: "Edit Bookmark", comment: "Bookmark edit dialog title")
                static let addFolder = NSLocalizedString("bookmarks.dialog.folder.title.add", value: "Add Folder", comment: "Bookmark folder creation dialog title")
                static let editFolder = NSLocalizedString("bookmarks.dialog.folder.title.edit", value: "Edit Folder", comment: "Bookmark folder edit dialog title")
                static let bookmarkOpenTabs = NSLocalizedString("bookmarks.dialog.allTabs.title.add", value: "Bookmark Open Tabs (%d)", comment: "Title of dialog to bookmark all open tabs. E.g. 'Bookmark Open Tabs (42)'")
            }
            enum Message {
                static let bookmarkOpenTabsEducational = NSLocalizedString("bookmarks.dialog.allTabs.message.add", value: "These bookmarks will be saved in a new folder:", comment: "Bookmark creation for all open tabs dialog title")
            }
            enum Field {
                static let name = NSLocalizedString("bookmarks.dialog.field.name", value: "Name", comment: "Name field label for Bookmark or Folder")
                static let url = NSLocalizedString("bookmarks.dialog.field.url", value: "URL", comment: "URL field label for Bookmar")
                static let location = NSLocalizedString("bookmarks.dialog.field.location", value: "Location", comment: "Location field label for Bookmark folder")
                static let folderName = NSLocalizedString("bookmarks.dialog.field.folderName", value: "Folder Name", comment: "Folder name field label for Bookmarks folder")
            }
            enum Value {
                static let folderName = NSLocalizedString("bookmarks.dialog.field.folderName.value", value: "%@ - Tabs (%d)", comment: "The suggested name of the folder that will contain the bookmark tabs. Eg. 2024-02-12 - Tabs (42)")
            }
            enum Action {
                static let addBookmark = NSLocalizedString("bookmarks.dialog.action.addBookmark", value: "Add Bookmark", comment: "CTA title for adding a Bookmark")
                static let addFolder = NSLocalizedString("bookmarks.dialog.action.addFolder", value: "Add Folder", comment: "CTA title for adding a Folder")
                static let addAllBookmarks = NSLocalizedString("bookmarks.dialog.action.addAllBookmarks", value: "Save Bookmarks", comment: "CTA title for saving multiple Bookmarks at once")
                static let syncBookmarks = NSLocalizedString("bookmarks.dialog.action.syncBookmarks", value: "Sync Bookmarks Across Devices", comment: "CTA title for syncing bookmarks")
            }
        }
    }

    // MARK: - Onboarding
    enum ContextualOnboarding {
        static let onboardingTryASearchTitle = NSLocalizedString("contextual.onboarding.try-a-search.title", value: "Try a search!", comment: "Title of a popover on the browser that invites the user to try a search")
        static let onboardingTryASearchMessage = NSLocalizedString("contextual.onboarding.try-a-search.message", value: "Your DuckDuckGo searches are always private.", comment: "Message of a popover on the browser that invites the user to try a search explaining that their searches are anonymous")
        static let onboardingTryASiteTitle = NSLocalizedString("contextual.onboarding.try-a-site.title", value: "Next, try visiting a site!", comment: "Title of a popover on the browser that invites the user to try a visiting a website")
        static let onboardingTryASiteNTPTitle = NSLocalizedString("contextual.onboarding.ntp.try-a-site.title", value: "Try visiting a site!", comment: "Title of a popover on the new tab page browser that invites the user to try a visiting a website")
        static let onboardingTryASiteMessage = NSLocalizedString("contextual.onboarding.try-a-site.message", value: "I’ll block trackers so they can’t spy on you.", comment: "Message of a popover on the browser that invites the user to try visiting a website to explain that we block trackers")
        static let onboardingTryFireButtonTitle = NSLocalizedString("contextual.onboarding.try-fire-button.title", value: "Instantly clear your browsing activity with the *Fire Button*.\n\n%1$@", comment: "Message of a popover on the browser that invites the user to try visiting the browser Fire Button, the parameter is another string (do not remove * and \n\n%1$@")
        static let onboardingTryFireButtonMessage = NSLocalizedString("contextual.onboarding.try-fire-button.message", value: "Give it a try! 🔥", comment: "Message of a popover on the browser that invites the user to try visiting the browser Fire Button.")
        static let onboardingTryFireButtonButton = NSLocalizedString("contextual.onboarding.try-fire-button.button", value: "Try it", comment: "Button on the browser that invites the user to try the Fire Button.")
        static let onboardingTryFireButtonSkip = NSLocalizedString("contextual.onboarding.try-fire-button.skip", value: "Skip", comment: "Skip button on the Fire Button contextual onboarding dialog that dismisses without firing.")
        static let onboardingThatsDuckAITitle = NSLocalizedString("contextual.onboarding.thats-duck-ai.title", value: "That’s Duck.ai!", comment: "Title of a short tip shown to new users of the browser, right after they get their first answer in Duck.ai, DuckDuckGo's private AI chat. \"Duck.ai\" is a product name: keep it as is.")
        static let onboardingThatsDuckAIMessage = NSLocalizedString("contextual.onboarding.thats-duck-ai.message", value: "Private AI chats you can delete anytime with the *Fire Button*. Give it a try! 🔥", comment: "Message of a short tip shown to new users of the browser, right after they get their first answer in Duck.ai, DuckDuckGo's private AI chat. It invites them to delete that chat with the browser's Fire Button, which clears browsing data. Keep \"Fire Button\" as the app's name for it, and keep the * around it: they make it bold.")
        static let onboardingTryDuckAITitle = NSLocalizedString("contextual.onboarding.try-duck-ai.title", value: "Chat privately with popular AIs in Duck.ai", comment: "Title of the last tip new users of the browser see after trying a search, when they kept Duck.ai, DuckDuckGo's private AI chat, in the address bar. \"Duck.ai\" is a product name: keep it as is.")
        static let onboardingTryDuckAIMessage = NSLocalizedString("contextual.onboarding.try-duck-ai.message", value: "Chats are anonymized, no account required. And it’s free!", comment: "Message of the last tip new users of the browser see after trying a search. It describes Duck.ai, DuckDuckGo's private AI chat.")
        static let onboardingTryDuckAIButton = NSLocalizedString("contextual.onboarding.try-duck-ai.button", value: "Try Duck.ai", comment: "Button on the last tip new users of the browser see after trying a search; it opens Duck.ai, DuckDuckGo's private AI chat. \"Duck.ai\" is a product name: keep it as is.")
        static let onboardingGotItButton = NSLocalizedString("contextual.onboarding.got-it.button", value: "Got it", comment: "During onboarding steps this button is shown and takes either to the next steps or closes the onboarding.")
        static let onboardingFirstSearchDoneTitle = NSLocalizedString("contextual.onboarding.first-search-done.title", value: "That’s DuckDuckGo Search!", comment: "After the user performs their first search using the browser, this dialog explains the advantages of using DuckDuckGo")
        static let onboardingFirstSearchDoneMessage = NSLocalizedString("contextual.onboarding.first-search-done.message", value: "Private. Fast. Fewer ads.", comment: "After the user performs their first search using the browser, this dialog explains the advantages of using DuckDuckGo")
        static let onboardingFinalScreenTitle = NSLocalizedString("contextual.onboarding.final-screen.title", value: "You’ve got this!", comment: "Title of the last screen of the onboarding to the browser app")
        static let onboardingFinalScreenMessage = NSLocalizedString("contextual.onboarding.final-screen.message", value: "Remember: every time you browse with me a creepy ad loses its wings.", comment: "Message of the last screen of the onboarding to the browser app.")
        static let onboardingFinalScreenButton = NSLocalizedString("contextual.onboarding.final-screen.button", value: "High five!", comment: "Button on the last screen of the onboarding, it will dismiss the onboarding screen.")
        static let onboardingSubscriptionUpsellTitle = NSLocalizedString("contextual.onboarding.subscription-upsell.title", value: "Oh, before I forget...", comment: "Title of the onboarding screen promoting the optional paid subscription.")
        static let onboardingSubscriptionUpsellMessage = NSLocalizedString("contextual.onboarding.subscription-upsell.message", value: "DuckDuckGo also has an *optional paid subscription*, with a secure *VPN* and *advanced, private AI.*", comment: "Message of the onboarding screen promoting the optional paid subscription. Text between single asterisks is rendered in bold; keep the asterisks in the translation.")
        static let onboardingSubscriptionUpsellDuckAIMessage = NSLocalizedString("contextual.onboarding.subscription-upsell.duckai.message", value: "We also offer a paid subscription featuring advanced AI models with higher chat limits from GPT and Claude, a secure VPN, and more.", comment: "Message of the onboarding screen promoting the optional paid subscription, shown after the user tried Duck.ai. GPT and Claude are brand names and must not be translated.")
        static let onboardingSubscriptionUpsellAcceptButton = NSLocalizedString("contextual.onboarding.subscription-upsell.accept-button", value: "Try for free!", comment: "Primary button on the subscription upsell onboarding screen, it opens the subscription purchase page.")
        static let onboardingSubscriptionUpsellDeclineButton = NSLocalizedString("contextual.onboarding.subscription-upsell.decline-button", value: "No thanks", comment: "Secondary button on the subscription upsell onboarding screen, it dismisses the screen and completes onboarding.")
        static let tryASearchOption1English = NSLocalizedString("contextual.onboarding.try-search.option1-English", value: "how to say “duck” in spanish", comment: "Browser Search query for how to say duck in english")
        static let tryASearchOption1International = NSLocalizedString("contextual.onboarding.try-search.option1international", value: "how to say “duck” in english", comment: "Browser Search query for how to say duck in english")
        static let tryASearchOption2English = NSLocalizedString("contextual.onboarding.try-search.option2-english", value: "mighty ducks cast", comment: "Search query for the cast of Mighty Ducks")
        static let tryASearchOption2International = NSLocalizedString("contextual.onboarding.try-search.option2-international", value: "cast of avatar", comment: "Search query for the cast of Avatar")
        static let tryASearchOption3 = NSLocalizedString("contextual.onboarding.try-search.option3", value: "local weather", comment: "Browser Search query for local weather")
        static let tryASearchOptionSurpriseMeTitle = NSLocalizedString("contextual.onboarding.try-search.surprise-me-title", value: "Surprise me!", comment: "Title for a button that triggers an unknown search query for the user.")
        static let tryASearchOptionSurpriseMe = NSLocalizedString("contextual.onboarding.try-search.surprise-me", value: "baby ducklings", comment: "Browser Search query for baby ducklings")
        public static let daxDialogBrowsingSiteIsMajorTracker = NSLocalizedString("dax.onboarding.browsing.site.is.major.tracker", value: "Heads up! I can’t stop %1$@ from seeing your activity on %2$@.\n\nBut browse with me, and I can reduce what %1$@ knows about you overall by blocking their trackers on lots of other sites.", comment: "First parameter is a string - network name, 2nd parameter is a string - domain name")
        public static let daxDialogBrowsingSiteOwnedByMajorTracker = NSLocalizedString("dax.onboarding.browsing.site.owned.by.major.tracker", value: "Heads up! Since %2$@ owns %1$@, I can’t stop them from seeing your activity here.\n\nBut browse with me, and I can reduce what %2$@ knows about you overall by blocking their trackers on lots of other sites.", comment: "Parameters are domain names (strings)")
        static let daxDialogBrowsingWithOneTracker = NSLocalizedString("contextual.onboarding.browsing.one.tracker", value: "*%1$@* was trying to track you here. I blocked them!\n\n%2$@", comment: "Parameter is domain name (string) and a string do (do not remove \n\n%2$@)")
        static let daxDialogBrowsingWithTwoTrackers = NSLocalizedString("contextual.onboarding.browsing.two.trackers", value: "*%1$@ and %2$@* were trying to track you here. I blocked them!\n\n%3$@", comment: "Parameters are names of the tracker networks (strings) the last is a string (Do not remove \n\n%3$@")
        static let daxDialogBrowsingWithMultipleTrackers = NSLocalizedString("contextual.onboarding.browsing.multiple.trackers", value: "*%2$@, %3$@* and others (%d) were trying to track you here. I blocked them!\n\n%4$@", comment: "First parameter is a count of additional trackers, second and third are names of the tracker networks (strings) the last is a string (Do not remove \n\n%4$@)")
        public static let daxDialogBrowsingWithoutTrackers = NSLocalizedString("dax.onboarding.browsing.without.trackers", value: "As you tap and scroll, I’ll block pesky trackers.\n\nGo ahead - keep browsing!", comment: "")
        static let daxDialogTapTheShield = NSLocalizedString("contextual.onboarding.browsing.trackers.tap.shield", value: "☝️ Tap the shield for more info.", comment: "Suggests to tap to a shield shaped icon that is above the copy")
    }

    enum BrokenSitePrompt {
        static let title = NSLocalizedString("site.not.working.title", value: "Site not working?", comment: "Title that appears on a dialog asking users about possible breakage of a site")
        static let buttonTitle = NSLocalizedString("site.not.working.button.title", value: "Let Us Know", comment: "Button title that appears on a dialog asking users about possible breakage of a site")
    }

    // MARK: - Set as Default and Add To Dock Prompts

    /// Strings for ATT/ATD only
    static let addDuckDuckGoToDockPopoverTitle = NSLocalizedString("sad.att.add-to-dock.popover.title", value: "Add DuckDuckGo to Your Dock", comment: "Title of a popover that invites users to add DuckDuckGo to their Dock")
    static let addToDockPopoverPromptMessage = NSLocalizedString("sad.att.add-to-dock.popover.message", value: "Get quick access to protected browsing when you add DuckDuckGo to your Dock.", comment: "Body of the popover that invites users to add DuckDuckGo to their Dock")
    static let addToDockBannerPromptMessage = NSLocalizedString("sat.att.add-to-dock.banner.message", value: "Get quick access to protected browsing", comment: "Body of the banner view that invites users to add DuckDuckGo to their Dock")
    static let addToDockPopoverPrimaryAction = NSLocalizedString("sad.att.add-to-dock.popover.primary", value: "Add To Dock", comment: "Button primary action title that appears on a popover inviting users to add DuckDuckGo to their Dock")
    static let addToDockInactiveUserPromptMessage = NSLocalizedString("sad.att.add-to-dock.inactive-user.message", value: "Add DuckDuckGo to your Dock for quick access to protections other browsers don't provide.", comment: "Body of a modal view inviting inactive users to add DuckDuckGo to their Dock")
    static let addToDockInactiveUserPrimaryAction = NSLocalizedString("sad.att.add-to-dock.inactive-user.primary", value: "Add To Dock", comment: "Button primary action title that appears on a modal inviting inactive users to add DuckDuckGo to their Dock")

    /// Strings for SAD only
    static let setAsDefaultPopoverTitle = NSLocalizedString("sad.att.default.popover.title", value: "Make DuckDuckGo Your Default Browser", comment: "Title of the popover that invites users to set DuckDuckGo as their default browser")
    static let setAsDefaultPopoverPromptMessage = NSLocalizedString("sad.att.set-as-default.popover.message", value: "Open all site links in DuckDuckGo to protect more of what you do online.", comment: "Body of the popover that invites users to set DuckDuckGo as their default browser")
    static let setAsDefaultPrimaryAction = NSLocalizedString("sad.att.set-as-default.prompt.primaary", value: "Set As Default…", comment: "Button primary action title that appears on a prompt inviting users to set DuckDuckGo as their default browser")
    static let setAsDefaultBannerMessage = NSLocalizedString("sad.att.set-as-default.banner.message", value: "DuckDuckGo isn't your default browser. Get more protection", comment: "Body of the banner view that invites users to set DuckDuckGo as their default browser")
    static let setAsDefaultInactiveUserPromptMessage = NSLocalizedString("sad.att.set-as-default.inactive-user.message", value: "Make DuckDuckGo your default browser to protect more of what you do online.", comment: "Body of a modal view inviting inactive users to set DuckDuckGo as their default browser")
    static let setAsDefaultInactiveUserPrimaryAction = NSLocalizedString("sad.att.set-as-default.inactive-user.primary", value: "Set As Default", comment: "Button primary action title that appears on a modal inviting inactive users to set DuckDuckGo as their default browser")

    /// Strings for combined actions
    static let bothSetAsDefaultAndAddToDockPopoverTitle = NSLocalizedString("sad.att.both.popover.title", value: "Make DuckDuckGo Your Primary Browser", comment: "Title of the popover that invites users to set DuckDuckGo as their default browser and add to their Dock")
    static let bothSetAsDefaultAndAddToDockPopoverMessage = NSLocalizedString("sad.att.both.popover.message", value: "Add DuckDuckGo to your Dock and set as your default browser to protect more of what you do online.", comment: "Body of the popover that invites users to set DuckDuckGo as their default browser and add to their Dock")
    static let bothSetAsDefaultPopoverAndAddToDockPopoverPrimaryAction = NSLocalizedString("sad.att.both.popover.primary", value: "Set As Primary Browser", comment: "Button primary action title that appears on a popover inviting users to set DuckDuckGo as their default browser and add it to their Dock")
    static let bothSetAsDefaultAndAddToDockBannerMessage = NSLocalizedString("sad.att.add-to-dock.banner.message", value: "Make DuckDuckGo your default browser and add to Dock", comment: "Body of the banner view that invites users to set DuckDuckGo as their default browser and add to their Dock")
    static let bothSetAsDefaultAndAddToDockInactiveUserPromptMessage = NSLocalizedString("sad.att.both.inactive-user.message", value: "Add DuckDuckGo to your Dock and set it as your default browser to protect more of what you do online.", comment: "Body of a modal view inviting inactive users to set DuckDuckGo as their default browser and add to their Dock")
    static let bothSetAsDefaultAndAddToDockInactiveUserPrimaryAction = NSLocalizedString("sad.att.both.inactive-user.primary", value: "Add & Set As Default", comment: "Button primary action title that appears on a modal inviting inactive users to set DuckDuckGo as their default browser and add to their Dock")

    static let setAsDefaultAndAddToDockPermanentlyDismissAction = NSLocalizedString("sad.att.banner.button.permanently-dismiss", value: "Don’t Ask Again", comment: "Button action title that appears on a prompt that prevents the prompt from being shown again.")
    static let setAsDefaultAndAddToDockInactiveUserDismissAction = NSLocalizedString("sad.att.inactive-user.dismiss", value: "No Thanks", comment: "Button action title that appears on a prompt that dismisses the prompt.")

    /// Strings for system notification after inactive user declines the prompt
    static let setAsDefaultAndAddToDockInactiveUserNotificationTitle = NSLocalizedString("sad.att.inactive-user.notification.title", value: "Got time for quick feedback?", comment: "Title of system notification asking the user for quick feedback after declining a prompt by clicking 'No Thanks'.")
    static let setAsDefaultAndAddToDockInactiveUserNotificationBody: String = {
        let localized = NSLocalizedString("sad.att.inactive-user.notification.body",
                                          value: "We’re always looking to improve. Can you tell us why you chose \"%1$@\"?",
                                          comment: "Subtitle of system notification asking the user why they dismissed a prompt with the 'No Thanks' button. The parameter %1$@ is the localized 'No Thanks' string.")
        return String(format: localized, setAsDefaultAndAddToDockInactiveUserDismissAction)
    }()

    // MARK: - Privacy Pro

    // Key: "subscription.menu.item"
    // Comment: "Title for Subscription item in the options menu"
    static let subscriptionOptionsMenuItem = NSLocalizedString("subscription.options.menu.item", value: "DuckDuckGo Subscription", comment: "Title for Subscription item in the options menu")
    static let subscriptionOptionsMenuItemFreeTrialBadge = NSLocalizedString("subscription.free-trial.settings.menu.item", value: "TRY FOR FREE", comment: "Title for Subscription Free Trial promotion item in the options menu")

    static let identityTheftRestorationOptionsMenuItem = "Identity Theft Restoration"

    static let subscriptionSettingsOptionsMenuItem = NSLocalizedString("subscription.settings.menu.item", value: "Subscription Settings", comment: "Title for Subscription Settings item in the options menu")

    // Key: "preferences.subscription"
    // Comment: "Show subscription preferences"
    static let subscriptionName = NSLocalizedString("subscription.general.name", value: "DuckDuckGo Subscription", comment: "Title for Subscription item in the options menu")
    static let purchaseSubscriptionPaneTitle = NSLocalizedString("subscription.side.pane.subscription.inactive", value: "Subscribe to DuckDuckGo", comment: "Settings Side Pane item for the DuckDuckGo Subscription")
    static let purchasingSubscriptionTitle = NSLocalizedString("subscription.progress.view.purchasing.subscription", value: "Purchase in progress...", comment: "Progress view title when starting the purchase")
    static let restoringSubscriptionTitle = NSLocalizedString("subscription.progress.view.restoring.subscription", value: "Restoring subscription...", comment: "Progress view title when restoring past subscription purchase")
    static let withdrawingSubscriptionTitle = NSLocalizedString("subscription.progress.view.withdrawing.subscription", value: "Withdrawal in progress…", comment: "Progress view title while withdrawing from the subscription contract")
    static let completingPurchaseTitle = NSLocalizedString("subscription.progress.view.completing.purchase", value: "Completing purchase...", comment: "Progress view title when completing the purchase")
    static let planChangeInProgressTitle = NSLocalizedString("subscription.progress.view.plan.change.in.progress", value: "Plan change in progress…", comment: "Progress view title when starting a plan change (upgrade, downgrade, or cancel downgrade)")
    static let completePlanChangeTitle = NSLocalizedString("subscription.progress.view.completing.plan.change", value: "Completing plan change…", comment: "Progress view title when completing a plan change with the backend")

    // MARK: - VPN Upsell Popover
    static let vpnUpsellPopoverTitle = NSLocalizedString("subscription.upsell.popover.title", value: "A VPN to secure your\nWi-Fi & personal info", comment: "Title shown in VPN Upsell popover")
    static let vpnUpsellPopoverFreeTrialCTA = NSLocalizedString("subscription.upsell.popover.cta.free.trial", value: "Try For Free", comment: "Title for the main CTA button in VPN Upsell popover if user is eligible for free trial")
    static let vpnUpsellPopoverLearnMoreCTA = NSLocalizedString("subscription.upsell.popover.cta.learn.more", value: "Learn More", comment: "Title for the main CTA button in VPN Upsell popover if user is not eligible for free trial")
    static let vpnUpsellPopoverNoThanksButton = NSLocalizedString("subscription.upsell.popover.button.no.thanks", value: "No Thanks", comment: "Title for the no thanks button in VPN Upsell popover (will dismiss the popover)")
    static let vpnUpsellPopoverPlusFeaturesSubtitleCount = NSLocalizedString("subscription.upsell.popover.plus.features.subtitle.count", value: "+ %d more premium protections", comment: "Subtitle shown in VPN Upsell popover when there are multiple plus features listed")
    static let vpnUpsellPopoverPlusFeaturesSectionTitle = NSLocalizedString("subscription.upsell.popover.plus.features.section.title", value: "Plus", comment: "Section title for plus features listed in the VPN Upsell popover")
    static let hideIPAddressFeatureTitle = NSLocalizedString("subscription.upsell.popover.features.hide.ip.address.title", value: "Hide your IP address from sites", comment: "Title for the hide IP address feature listed in the VPN Upsell popover")
    static let shieldOnlineActivityFeatureTitle = NSLocalizedString("subscription.upsell.popover.features.shield.online.activity.title", value: "Shield your online activity from others", comment: "Title for the shield online activity feature listed in the VPN Upsell popover")
    static let blockHarmfulSitesFeatureTitle = NSLocalizedString("subscription.upsell.popover.features.block.harmful.sites.title", value: "Block harmful sites & online scams", comment: "Title for the block harmful sites feature listed in the VPN Upsell popover")
    static let aiChatFeatureTitle = NSLocalizedString("subscription.upsell.popover.features.ai.chat.title", value: "Chat privately with advanced AI models", comment: "Title for the AI chat feature listed in the VPN Upsell popover")
    static let identityTheftProtectionFeatureTitle = NSLocalizedString("subscription.upsell.popover.features.identity.theft.protection.title", value: "Restore your identity if it's stolen", comment: "Title for the identity theft protection feature listed in the VPN Upsell popover")
    static let pirFeatureTitle = NSLocalizedString("subscription.upsell.popover.plus.features.pir.title", value: "Remove info from sites that sell it", comment: "Title for the Private Information Removal feature listed in the VPN Upsell popover")

    // Mark: Sync Promo
    static let syncPromoBookmarksTitle = NSLocalizedString("sync.promo.bookmarks.title", value: "Sync & Back Up Your Bookmarks", comment: "Title for the Sync Promotion banner")
    static let syncPromoAutofillTitle = NSLocalizedString("sync.promo.autofill.title", value: "Sync & Back Up Your Autofill Data", comment: "Title for the Sync Promotion banner")
    static let syncPromoPasswordsTitle = NSLocalizedString("sync.promo.passwords.title", value: "Sync & Back Up Your Passwords", comment: "Title for the Sync Promotion banner")
    static let syncPromoCreditCardsTitle = NSLocalizedString("sync.promo.creditcards.title", value: "Sync & Back Up Your Credit Cards", comment: "Title for the Sync Promotion banner")
    static let syncPromoIdentitiesTitle = NSLocalizedString("sync.promo.identities.title", value: "Sync & Back Up Your Identities", comment: "Title for the Sync Promotion banner")
    static let syncPromoMessage = NSLocalizedString("sync.promo.message", value: "No account needed. End-to-end encrypted.", comment: "Message for the Sync Promotion banner when user has bookmarks that can be synced")
    static let syncPromoConfirmAction = NSLocalizedString("sync.promo.confirm.action", value: "Set Up Sync", comment: "Title for a button in the Sync Promotion banner to set up Sync")
    static let syncPromoDismissAction = NSLocalizedString("sync.promo.dismiss.action", value: "No Thanks", comment: "Title for a button in the Sync Promotion banner to dismiss Sync promotion banner")
    static let syncPromoSidePanelTitle = NSLocalizedString("sync.promo.passwords.side.panel.title", value: "Setup", comment: "Title for the Sync Promotion in passwords side panel")
    static let syncPromoSidePanelSubtitle = NSLocalizedString("sync.promo.passwords.side.panel.subtitle", value: "Sync & Backup", comment: "Subtitle for the Sync Promotion in passwords side panel")

    static let freemiumDBPOptionsMenuItem = NSLocalizedString("freemium.dbp.menu.item", value: "Free Personal Information Scan", comment: "Title for Freemium Personal Information Removal (Scan-Only) item in the options menu")

    static let homePagePromotionFreemiumDBPTitle = NSLocalizedString("home.page.promotion.freemium.dbp.title", value: "Personal Information Removal", comment: "Title for the Freemium DBP Home Page Promotion")

    static let homePagePromotionFreemiumDBPDescriptionMarkdown = NSLocalizedString("home.page.promotion.freemium.dbp.description.markdown", value: "Find out which sites are selling **your info.**", comment: "Markdown Description for the Freemium DBP Home Page Promotion. Please make sure to keep **STRING** intact.")

    static let homePagePromotionFreemiumDBPButtonTitle = NSLocalizedString("home.page.promotion.freemium.dbp.button.title", value: "Free Scan", comment: "Title for the Freemium DBP Home Page Promotion Button")

    static let homePagePromotionFreemiumDBPPostScanEngagementResultSingleMatchDescription = NSLocalizedString("home.page.promotion.freemium.dbp.post.scan.engagement.result.single.match.description", value: "Your free personal info scan found 1 record about you on 1 site.", comment: "Description for the Freemium DBP Home Page Post Scan Engagement Promotion When Only One Record is Found")

    static func homePagePromotionFreemiumDBPPostScanEngagementResultSingleBrokerDescription(resultCount: Int) -> String {
        let localized = NSLocalizedString("home.page.promotion.freemium.dbp.post.scan.engagement.result.single.broker.description", value: "Your free personal info scan found %d records about you on 1 site.", comment: "Description for the Freemium DBP Home Page Post Scan Engagement Promotion when records are found on a single broker site")
        return String(format: localized, resultCount)
    }

    static func homePagePromotionFreemiumDBPPostScanEngagementResultPluralDescription(resultCount: Int, brokerCount: Int) -> String {
        let localized = NSLocalizedString("home.page.promotion.freemium.dbp.post.scan.engagement.result.plural.description", value: "Your free personal info scan found %d records about you on %d different sites.", comment: "Description for the Freemium DBP Home Page Post Scan Engagement Promotion when records are found on multiple broker sites")
        return String(format: localized, resultCount, brokerCount)
    }

    static let homePagePromotionFreemiumDBPPostScanEngagementNoResultsDescription = NSLocalizedString("home.page.promotion.freemium.dbp.post.scan.engagement.no.results.description", value: "Good news, your free personal info scan didn't find any records about you. We'll keep checking periodically.", comment: "Description for the Freemium DBP Home Page Post Scan Engagement Promotion When There Are No Results")

    static let homePagePromotionFreemiumDBPPostScanEngagementButtonTitle = NSLocalizedString("home.page.promotion.freemium.dbp.post.scan.engagement.button.title", value: "View Results", comment: "Title for the Freemium DBP Home Page Post Scan Engagement Promotion Button")

    static let removeSuggestionTooltip = NSLocalizedString("remove.suggestion.tooltip", value: "Remove from browsing history", comment: "Tooltip for the button which removes the history entry from the history")
    static let removeRecentChatSuggestionTooltip = NSLocalizedString("remove.recent.chat.suggestion.tooltip", value: "Delete this chat", comment: "Tooltip for the button which removes a recent Duck.ai chat from the suggestions")
    static let removeRecentChatConfirmationTitle = NSLocalizedString("remove.recent.chat.confirmation.title", value: "Delete this chat?", comment: "Title for the confirmation alert when deleting a recent Duck.ai chat")
    static let removeRecentChatConfirmationMessage = NSLocalizedString("remove.recent.chat.confirmation.message", value: "\"%@\" will be permanently deleted everywhere.", comment: "Message for the confirmation alert when deleting a recent Duck.ai chat. %@ is the chat title.")
    static let removeRecentChatConfirmationButton = NSLocalizedString("remove.recent.chat.confirmation.button", value: "Delete", comment: "Button title to confirm deleting a recent Duck.ai chat")

    static let switchToTab = NSLocalizedString("switch.to.tab", value: "Switch to Tab", comment: "Suggestion to switch to an open tab button title")
    static let searchTheWeb = NSLocalizedString("suggestion.search.privately", value: "Search privately", comment: "Label shown on the search suggestion cell indicating the action will search the web")

    // MARK: - Storage Access

    static let storageAccessPromptAllow = NSLocalizedString("storage.access.prompt.allow", value: "Allow", comment: "Allow sharing data between sites")
    static let storageAccessPromptDontAllow = NSLocalizedString("storage.access.prompt.dont.allow", value: "Don't Allow", comment: "Don't allow sharing data between sites")
    static let storageAccessPromptHeader = NSLocalizedString("storage.access.prompt.header", value: "Share data like login info between two sites?", comment: "Header of an alert asking users whether to share data between websites")
    static let storageAccessPromptQuirkDomainsHeader = NSLocalizedString("storage.access.prompt.quirk.domains.header", value: "Share site data like login info between related sites?", comment: "Header of an alert asking users whether to share data between websites")

    static func storageAccessPromptLabel1(currentDomain: String, requestingDomain: String) -> String {
        let localized = NSLocalizedString("storage.access.prompt.label.1",
                                          value: "%@ wants to use cookies and data from %@.",
                                          comment: "Part 1 of an alert asking users whether to share cookies: [requestingdomain.com] wants to use cookies and data from [currentdomain.com].")
        return String(format: localized, requestingDomain, currentDomain)
    }
    static func storageAccessPromptQuirkDomainsLabel1(requestingDomain: String) -> String {
        let localized = NSLocalizedString("storage.access.prompt.quirk.domains.label.1",
                                          value: "%@ wants to use cookies and data across sites they own, including:",
                                          comment: "Part 1 of an alert for quirk domains asking users whether to share cookies: requestingDomain wants to use cookies and data across sites they own, including:")
        return String(format: localized, requestingDomain)
    }
    static func storageAccessPromptLabel2(entity: String) -> String {
        let localized = NSLocalizedString("storage.access.prompt.quirk.domains.label.2",
                                          value: "If you pick “Don’t Allow” some site features may not work as expected, but it will reduce tracking by %@.",
                                          comment: "Part 2 of an alert asking users whether to share cookies: If you pick “Don’t Allow” some site features may not work as expected, but it will reduce tracking by [requestingdomain].")
        return String(format: localized, entity)
    }
    static let storageAccessPromptLabel3 = NSLocalizedString("storage.access.prompt.label.3", value: "DuckDuckGo protections still apply either way.", comment: "Part 3 of an alert asking users whether to share cookies: DuckDuckGo protections still apply either way.")

    // MARK - Win-back Campaign
    static let winBackCampaignModalTitle = NSLocalizedString("win-back.campaign.modal.title", value: "We want you back! Get 25% off.", comment: "Title of the modal dialog promoting the win-back campaign")
    static let winBackCampaignModalMessage = NSLocalizedString("win-back.campaign.modal.message", value: "Stay protected with our VPN, private AI, and more.\nResubscribe today and save 25%. Limited time offer.", comment: "Message of the modal dialog promoting the win-back campaign")
    static let winBackCampaignModalCTA = NSLocalizedString("win-back.campaign.modal.cta", value: "See Offer", comment: "CTA of the modal dialog promoting the win-back campaign")
    static let winBackCampaignModalDismiss = NSLocalizedString("win-back.campaign.modal.dismiss", value: "Not Now", comment: "Dismiss of the modal dialog promoting the win-back campaign")

    static let winBackCampaignLastDayMessageTitle = NSLocalizedString("win-back.campaign.last-day.message.title", value: "Last chance to save 25%!", comment: "Title of message displayed on the last day of the win-back campaign")
    static let winBackCampaignLastDayMessageText = NSLocalizedString("win-back.campaign.last-day.message.text", value: "Stay protected with our VPN, private AI, and more.\nResubscribe today and save 25%. Limited time offer.", comment: "Message of the message displayed on the last day of the win-back campaign")
    static let winBackCampaignLastDayMessageCTA = NSLocalizedString("win-back.campaign.last-day.message.cta", value: "See Offer", comment: "CTA of the message displayed on the last day of the win-back campaign")

    static let winBackCampaignMenuBadgeText = NSLocalizedString("win-back.campaign.menu.badge.text", value: "SAVE 25%", comment: "Text for the badge displayed on the Subscription menu item during the win-back campaign")

    // MARK: - OmniBar Notifications
    static let omnibarNotificationCookiesManaged = NSLocalizedString("omnibar.notification.cookies.managed", value: "Cookies Managed", comment: "Text displayed when cookies are managed by DuckDuckGo")
    static let omnibarNotificationPopupHidden = NSLocalizedString("omnibar.notification.popup.hidden", value: "Pop-up Hidden", comment: "Text displayed when a pop-up is hidden by DuckDuckGo")
    static let omnibarNotificationYouTubeAdBlockOn = NSLocalizedString("omnibar.notification.youtube-ad-block-on", value: "Ad Blocking On", comment: "Text displayed on notification appearing in the address bar when YouTube ad blocking is active")

    static func omnibarNotificationTrackersBlocked(_ count: Int) -> String {
        let template = NSLocalizedString(
            "omnibar.notification.trackers.blocked",
            value: "%d Trackers Blocked",
            comment: "Text displayed when trackers are blocked. The %d is the number of trackers blocked."
        )
        return String.localizedStringWithFormat(template, count)
    }
}
