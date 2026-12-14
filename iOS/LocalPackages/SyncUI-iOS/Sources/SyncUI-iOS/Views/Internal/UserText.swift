//
//  UserText.swift
//  DuckDuckGo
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

import Foundation

public struct UserText {

    // Sync Title
    public static let syncTitle = NSLocalizedString("sync.title", bundle: Bundle.module, value: "Sync & Backup", comment: "Sync & Backup Title")

    // Sync Passcode Required Alert
    static let syncPasscodeRequiredAlertTitle = NSLocalizedString("sync.passcode.required.alert.title", bundle: Bundle.module, value: "Secure Your Device to Use Sync & Backup", comment: "Sync passcode required alert - title")
    static let syncPasscodeRequiredAlertMessage = NSLocalizedString("sync.passcode.required.alert.message", bundle: Bundle.module, value: "A device password is required to use Sync & Backup.", comment: "Sync passcode required alert - message")
    static let syncPasscodeRequiredAlertGoToSettingsButton = NSLocalizedString("sync.passcode.required.alert.go.to.settings.button", bundle: Bundle.module, value: "Go to Settings", comment: "Sync passcode required alert - button")

    // Sync Filtered Items Errors
    static let invalidBookmarksPresentTitle = NSLocalizedString("bookmarks.invalid.objects.present.title", bundle: Bundle.module, value: "Some bookmarks are not syncing due to excessively long content in certain fields.", comment: "Alert title for invalid bookmarks being filtered out of synced data")
    static let invalidCredentialsPresentTitle = NSLocalizedString("credentials.invalid.objects.present.title", bundle: Bundle.module, value: "Some passwords are not syncing due to excessively long content in certain fields.", comment: "Alert title for invalid logins being filtered out of synced data")
    static let invalidCreditCardsPresentTitle = NSLocalizedString("creditCards.invalid.objects.present.title", bundle: Bundle.module, value: "Some credit cards are not syncing due to excessively long content in certain fields.", comment: "Alert title for invalid credit cards being filtered out of synced data")
    static let bookmarksLimitExceededAction = NSLocalizedString("prefrences.sync.bookmarks-limit-exceeded-action", value: "Manage Bookmarks", comment: "Button title for sync bookmarks limits exceeded warning to go to manage bookmarks")
    static let credentialsLimitExceededAction = NSLocalizedString("prefrences.sync.credentials-limit-exceeded-action", value: "Manage passwords…", comment: "Button title for sync credentials limits exceeded warning to go to manage passwords")
    static let creditCardsLimitExceededAction = NSLocalizedString("prefrences.sync.credit-cards-limit-exceeded-action", value: "Manage Credit Cards…", comment: "Button title for sync credit cards limits exceeded warning to go to manage credit cards")
    static func invalidBookmarksPresentDescription(_ invalidItemTitle: String, numberOfOtherInvalidItems: Int) -> String {
        let message = NSLocalizedString("bookmarks.invalid.objects.present.description", bundle: Bundle.module, comment: "Do not translate - stringsdict entry")
        return String(format: message, numberOfOtherInvalidItems, invalidItemTitle)
    }

    static func invalidCredentialsPresentDescription(_ invalidItemTitle: String, numberOfOtherInvalidItems: Int) -> String {
        let message = NSLocalizedString("credentials.invalid.objects.present.description", bundle: Bundle.module, comment: "Do not translate - stringsdict entry")
        return String(format: message, numberOfOtherInvalidItems, invalidItemTitle)
    }

    static func invalidCreditCardsPresentDescription(_ invalidItemTitle: String, numberOfOtherInvalidItems: Int) -> String {
        let message = NSLocalizedString("creditcards.invalid.objects.present.description", bundle: Bundle.module, comment: "Do not translate - stringsdict entry")
        return String(format: message, numberOfOtherInvalidItems, invalidItemTitle)
    }

    // Synced Devices
    static let syncedDevicesThisDeviceLabel = NSLocalizedString("synced.devices.this.device.label", bundle: Bundle.module, value: "This Device", comment: "Synced Devices - This Device Label")

    // New devices card
    static let newDevicesCardTitle = NSLocalizedString("sync.new-devices-card.title", bundle: Bundle.module, value: "New synced device", comment: "Title of the Sync settings card for one new device")
    static let newDevicesCardPluralTitle = NSLocalizedString("sync.new-devices-card.plural-title", bundle: Bundle.module, value: "New synced devices", comment: "Title of the Sync settings card for multiple new devices")
    static let newDevicesCardMessage = NSLocalizedString("sync.new-devices-card.message", bundle: Bundle.module, value: "%@ has been added to Sync & Backup.", comment: "Card message; placeholder is the new device's name")
    static let newDevicesCardPluralMessage = NSLocalizedString("sync.new-devices-card.plural-message", bundle: Bundle.module, value: "%@ have been added to Sync & Backup.", comment: "Card message; placeholder is a formatted list of new device names")
    static let newDevicesCardReview = NSLocalizedString("sync.new-devices-card.review", bundle: Bundle.module, value: "Review Activity", comment: "Button to open Device Activity from the new-device card")

    static let newDevicesCardMore = NSLocalizedString("sync.new-devices-card.more", bundle: Bundle.module, value: "%d more", comment: "Last item in the device names list; placeholder is the number of additional devices")

    // Recovery Section
    static let recoverySectionHeader = NSLocalizedString("sync.settings.recovery.section.header", bundle: Bundle.module, value: "Recovery", comment: "Sync Settings - Recovery section header")

    // Sync notification settings
    static let syncNotificationsTitle = NSLocalizedString("sync.notifications.title", bundle: Bundle.module, value: "Notify on New Connections", comment: "Sync notification permission card title")
    static let syncNotificationsSettingLabel = NSLocalizedString("sync.notifications.setting.label", bundle: Bundle.module, value: "Notify on New Connections", comment: "Sync notification setting label")
    static let syncNotificationsDescription = NSLocalizedString("sync.notifications.description", bundle: Bundle.module, value: "Get notified whenever a new device is added to Sync & Backup.", comment: "Explains Sync notifications")
    static let syncNotificationsEnable = NSLocalizedString("sync.notifications.enable", bundle: Bundle.module, value: "Enable Notifications", comment: "Button requesting notification permission")
    static let syncNotificationsSettingsTitle = NSLocalizedString("sync.notifications.settings.title", bundle: Bundle.module, value: "Requires notification permission for DuckDuckGo", comment: "Title shown when notification permission was denied")
    static let syncNotificationsSettingsMessage = NSLocalizedString("sync.notifications.settings.message", bundle: Bundle.module, value: "Enable notifications for DuckDuckGo in system Settings to turn on New Device Notifications.", comment: "Explains how to enable Sync notifications after permission was denied")
    static let syncNotificationsOpenSettings = NSLocalizedString("sync.notifications.settings.open", bundle: Bundle.module, value: "Go to Settings…", comment: "Opens app notification settings")

    // Device Activity
    static let deviceActivityNotYetReviewed = NSLocalizedString("sync.device.activity.not.yet.reviewed", bundle: Bundle.module, value: "Not yet reviewed", comment: "Accessibility value for an unreviewed device activity row")
    static let deviceActivityTitle = NSLocalizedString("sync.device.activity.title", bundle: Bundle.module, value: "Device Activity", comment: "Sync device activity screen and settings row title")
    static let deviceActivityIntro = NSLocalizedString("sync.device.activity.intro", bundle: Bundle.module, value: "Recently synced or removed devices:", comment: "Description shown above device activity history")
    static let deviceActivityOnlyThisDevice = NSLocalizedString("sync.device.activity.only.this.device", bundle: Bundle.module, value: "Only this device is synced", comment: "Empty activity state when only the current device is synced")
    static let deviceActivityEmpty = NSLocalizedString("sync.device.activity.empty", bundle: Bundle.module, value: "You have no recent activity", comment: "Empty state shown when there is no device activity")
    static let deviceActivityJustNow = NSLocalizedString("sync.device.activity.just.now", bundle: Bundle.module, value: "Just now", comment: "Activity timestamp for events less than a minute old")
    static let deviceActivitySynced = NSLocalizedString("sync.device.activity.synced", bundle: Bundle.module, value: "Synced", comment: "Activity label for a device that synced")
    static let deviceActivityRemoved = NSLocalizedString("sync.device.activity.removed", bundle: Bundle.module, value: "Removed", comment: "Activity label for a removed device")
    static func deviceActivityRowTitle(action: String, deviceName: String) -> String {
        let format = NSLocalizedString("sync.device.activity.row.title", bundle: Bundle.module,
                                       value: "%1$@ - %2$@", comment: "Device Activity row title. First placeholder is the action and second is the device name.")
        return String.localizedStringWithFormat(format, action, deviceName)
    }
    static let deviceActivityLoadError = NSLocalizedString("sync.device.activity.load.error", bundle: Bundle.module, value: "Device activity is temporarily unavailable", comment: "Error shown when device activity could not be loaded")

    // Auto-Restore
    static let autoRestoreSettingsRowLabel = NSLocalizedString("auto.restore.settings.row.label", bundle: Bundle.module, value: "Restore on App Reinstall", comment: "Auto-Restore Settings Row - Label")
    static let autoRestoreStatusOn = NSLocalizedString("auto.restore.settings.row.on", bundle: Bundle.module, value: "On", comment: "Auto-Restore Settings Row - On")
    static let autoRestoreStatusOff = NSLocalizedString("auto.restore.settings.row.off", bundle: Bundle.module, value: "Off", comment: "Auto-Restore Settings Row - Off")
    static let autoRestoreScreenTitle = NSLocalizedString("auto.restore.screen.title", bundle: Bundle.module, value: "Restore on App Reinstall", comment: "Auto-Restore Screen - Title")
    static let autoRestoreScreenDescription = NSLocalizedString("auto.restore.screen.description", bundle: Bundle.module, value: "If you reinstall the DuckDuckGo app, we'll ask if you want to restore your data on this device.", comment: "Auto-Restore Screen - Description")

    // Recover Synced Data Sheet
    static let recoverSyncedDataTitle = NSLocalizedString("recover.synced.data.sheet.title", bundle: Bundle.module, value: "Recover your synced data", comment: "Recover Synced Data Sheet - Title")
    static let recoverSyncedDataDescription = NSLocalizedString("recover.synced.data.sheet.description", bundle: Bundle.module, value: "You’ll need the Recovery Code you got when you set up Sync & Backup. You may have saved it as a PDF on the device you used.", comment: "Recover Synced Data Sheet - Description")
    static let recoverSyncedDataButton = NSLocalizedString("recover.synced.data.sheet.button", bundle: Bundle.module, value: "Recover Synced Data", comment: "Recover Synced Data Sheet - Button")
    static let autoRestoreReadyTitle = NSLocalizedString("auto.restore.ready.title", bundle: Bundle.module, value: "Your previous Sync & Backup session is ready.", comment: "Auto-Restore Ready Sheet - Title")
    static let autoRestoreReadyDescription = NSLocalizedString("auto.restore.ready.description", bundle: Bundle.module, value: "Resume your Sync & Backup session to restore your bookmarks, passwords, and more, or continue with a new setup.", comment: "Auto-Restore Ready Sheet - Description")
    static let autoRestoreReadyRestoreButton = NSLocalizedString("auto.restore.ready.restore.button", bundle: Bundle.module, value: "Resume Sync & Backup", comment: "Auto-Restore Ready Sheet - Restore Button")
    static let autoRestoreReadyScanCodeLink = NSLocalizedString("auto.restore.ready.scan.code.link", bundle: Bundle.module, value: "Continue Setup", comment: "Auto-Restore Ready Sheet - Scan Code Link")
    static let recoveringDataTitle = NSLocalizedString("recovering.data.title", bundle: Bundle.module, value: "Recovering Data", comment: "Recovering Data Sheet - Title")
    static let recoveringDataDescription = NSLocalizedString("recovering.data.description", bundle: Bundle.module, value: "Reconnecting to sync your bookmarks, saved logins, and other devices.", comment: "Recovering Data Sheet - Description")
    static let recoveringDataStatus = NSLocalizedString("recovering.data.status", bundle: Bundle.module, value: "Connecting...", comment: "Recovering Data Sheet - Status")

    // Camera View
    static let cameraPermissionRequired = NSLocalizedString("camera.permission.required", bundle: Bundle.module, value: "Camera Permission is Required", comment: "Camera View - Permission Required")
    static let cameraPermissionInstructions = NSLocalizedString("camera.permission.instructions", bundle: Bundle.module, value: "Please go to your device's settings and grant permission for this app to access your camera.", comment: "Camera View - Permission Instructions")
    static let cameraIsUnavailableTitle = NSLocalizedString("camera.is.unavailable.title", bundle: Bundle.module, value: "Camera is Unavailable", comment: "Camera View - Unavailable Title")
    static let cameraGoToSettingsButton = NSLocalizedString("camera.go.to.settings.button", bundle: Bundle.module, value: "Go to Settings", comment: "Camera View - Go to Settings Button")

    // Remove Device View
    static let removeDeviceTitle = NSLocalizedString("remove.device.title", bundle: Bundle.module, value: "Remove Device?", comment: "Remove Device View - Title")
    static let removeDeviceButton = NSLocalizedString("remove.device.button", bundle: Bundle.module, value: "Remove Device", comment: "Remove Device View - Button")
    static func removeDeviceMessage(_ name: String) -> String {
        let localized = NSLocalizedString("remove.device.message", bundle: Bundle.module, value: "\"%@\" will no longer be able to access your synced data.", comment: "Remove Device View - Message")
        return String(format: localized, name)
    }

    // Standard Buttons
    static let cancelButton = NSLocalizedString("cancel.button", bundle: Bundle.module, value: "Cancel", comment: "Standard Buttons - Cancel Button")
    static let doneButton = NSLocalizedString("done.button", bundle: Bundle.module, value: "Done", comment: "Standard Buttons - Done Button")
    static let backButton = NSLocalizedString("back.button", bundle: Bundle.module, value: "Back", comment: "Standard Buttons - Back Button")
    static let notNowButton = NSLocalizedString("not.now.button", bundle: Bundle.module, value: "Not Now", comment: "Standard Buttons - Not Now Button")
    static let copyButton = NSLocalizedString("copy.button", bundle: Bundle.module, value: "Copy", comment: "Standard Buttons - Copy Button")

    // Fetch favicons
    static let fetchFaviconsOnboardingTitle = NSLocalizedString("fetch.favicons.onboarding.title", bundle: Bundle.module, value: "Download Missing Icons?", comment: "Fetch Favicons Onboarding - Title")
    static let fetchFaviconsOnboardingMessage = NSLocalizedString("fetch.favicons.onboarding.message", bundle: Bundle.module, value: "Do you want this device to automatically download icons for any new bookmarks synced from your other devices? This will expose the download to your network any time a bookmark is synced.", comment: "Fetch Favicons Onboarding - Message")
    static let fetchFaviconsOnboardingButtonTitle = NSLocalizedString("fetch.favicons.onboarding.button.title", bundle: Bundle.module, value: "Keep Bookmarks Icons Updated", comment: "Fetch Favicons Onboarding - Button Title")

    // Sync Feature Flags
    static let syncUnavailableTitle = NSLocalizedString("sync.warning.sync.unavailable", bundle: Bundle.module, value: "Sync & Backup is Unavailable", comment: "Title of the warning message")
    static let syncUnavailableMessage = NSLocalizedString("sync.warning.data.syncing.disabled", bundle: Bundle.module, value: "Sorry, but Sync & Backup is currently unavailable. Please try again later.", comment: "Data syncing unavailable warning message")
    static let syncUnavailableMessageUpgradeRequired = NSLocalizedString("sync.warning.data.syncing.disabled.upgrade.required", bundle: Bundle.module, value: "Sorry, but Sync & Backup is no longer available in this app version. Please update DuckDuckGo to the latest version to continue.", comment: "Data syncing unavailable warning message")

    // Simplified Sync Settings
    static let simplifiedSyncToggleTitle = NSLocalizedString("sync.simplified.toggle.title.this.device", bundle: Bundle.module, value: "Sync This Device", comment: "Sync & Backup enabled / disabled toggle title, referring to the current device")
    static let simplifiedSyncHeaderMessage = NSLocalizedString("sync.simplified.header.message.v2", bundle: Bundle.module, value: "Sync and back up your autofill data, bookmarks, and Duck.ai chats, end-to-end encrypted across your DuckDuckGo apps.", comment: "Description of the Sync & Backup feature (when AI chat sync is available)")
    static let simplifiedSyncHeaderMessageBasic = NSLocalizedString("sync.simplified.header.message.basic.v2", bundle: Bundle.module, value: "Sync your autofill data and bookmarks, end-to-end encrypted across your DuckDuckGo apps.", comment: "Description of the Sync & Backup feature")
    static let simplifiedSyncHeaderTitle = NSLocalizedString("sync.simplified.header.title", bundle: Bundle.module, value: "Keep DuckDuckGo in sync", comment: "Sync & Backup screen title")
    static let simplifiedSyncEnabledHeaderTitle = NSLocalizedString("sync.simplified.enabled.header.title", bundle: Bundle.module, value: "DuckDuckGo is in sync", comment: "Sync & Backup screen title shown when Sync is enabled")
    static let simplifiedSyncEnabledHeaderMessage = NSLocalizedString("sync.simplified.enabled.header.message", bundle: Bundle.module, value: "Your bookmarks, autofill data, and Duck.ai chats are being synced and backed up with end-to-end encryption.", comment: "Description shown when Sync & Backup is enabled (when AI chat sync is available)")
    static let simplifiedSyncEnabledHeaderMessageBasic = NSLocalizedString("sync.simplified.enabled.header.message.basic", bundle: Bundle.module, value: "Your bookmarks and autofill data are being synced with end-to-end encryption.", comment: "Description shown when Sync & Backup is enabled")
    static let simplifiedMyDevicesSectionHeader = NSLocalizedString("sync.simplified.my.devices.section.header", bundle: Bundle.module, value: "My Devices", comment: "My Devices section header shown when Sync & Backup is enabled")
    static let simplifiedSyncStatusOn = NSLocalizedString("sync.simplified.status.on", bundle: Bundle.module, value: "On", comment: "Status label shown next to the title when Sync & Backup is enabled")
    static let simplifiedSyncStatusOff = NSLocalizedString("sync.simplified.status.off", bundle: Bundle.module, value: "Off", comment: "Status label shown next to the title when Sync & Backup is disabled")
    static let simplifiedManageDeviceStatusSynced = NSLocalizedString("sync.simplified.manage.device.status.synced", bundle: Bundle.module, value: "Synced", comment: "Status label shown under a device name on the manage device screen when the device is synced")
    static let simplifiedManageDeviceRemoveFooter = NSLocalizedString("sync.simplified.manage.device.remove.footer", bundle: Bundle.module, value: "This device will no longer be able to access your synced data if you remove it.", comment: "Footer caption shown under the Remove Device button on the manage device screen")
    static let simplifiedManageDeviceTurnOffFooter = NSLocalizedString("sync.simplified.manage.device.turn.off.footer", bundle: Bundle.module, value: "This device will no longer be able to access your synced data if this is turned off.", comment: "Footer caption shown under the Sync & Backup This Device toggle on the manage this device screen")
    static func simplifiedManageDeviceRemoveFooter(_ name: String) -> String {
        let localized = NSLocalizedString("sync.simplified.manage.device.remove.footer.named", bundle: Bundle.module, value: "\"%@\" will no longer be able to access your synced data on other devices.", comment: "Footer caption shown under the Remove Device button on the manage device screen. Parameter is the device name")
        return String(format: localized, name)
    }
    static func simplifiedManageDeviceTurnOffFooter(_ name: String) -> String {
        let localized = NSLocalizedString("sync.simplified.manage.device.turn.off.footer.named", bundle: Bundle.module, value: "\"%@\" will no longer be able to access your synced data on other devices if this is turned off.", comment: "Footer caption shown under the Sync This Device toggle on the manage this device screen. Parameter is the device name")
        return String(format: localized, name)
    }
    static func simplifiedRemoveDeviceConfirmTitle(_ name: String) -> String {
        let localized = NSLocalizedString("sync.simplified.remove.device.confirm.title", bundle: Bundle.module, value: "Remove %@ from Sync & Backup?", comment: "Confirmation alert title when removing a device from Sync & Backup. Parameter is the device name")
        return String(format: localized, name)
    }
    static func simplifiedRemoveDeviceConfirmMessage(_ name: String) -> String {
        let localized = NSLocalizedString("sync.simplified.remove.device.confirm.message", bundle: Bundle.module, value: "\"%@\" will no longer be able to access your synced data. Bookmarks, Autofill data and Duck.ai chats will remain on your devices.", comment: "Confirmation alert message when removing a device from Sync & Backup. Parameter is the device name")
        return String(format: localized, name)
    }
    static let simplifiedRemoveDeviceConfirmAction = NSLocalizedString("sync.simplified.remove.device.confirm.action", bundle: Bundle.module, value: "Remove", comment: "Confirmation alert button to remove a device from Sync & Backup")
    static let simplifiedTurnOffSyncButton = NSLocalizedString("sync.simplified.turn.off.sync.button", bundle: Bundle.module, value: "Turn Off Sync & Backup", comment: "Sync settings action button title that opens the options to turn off Sync & Backup")
    static let simplifiedTurnOffSyncSheetTitle = NSLocalizedString("sync.simplified.turn.off.sheet.title", bundle: Bundle.module, value: "Turn Off Sync & Backup?", comment: "Title of the turn off Sync & Backup sheet when deleting server data is selected")
    static let simplifiedTurnOffSyncSheetDeleteMessage = NSLocalizedString("sync.simplified.turn.off.sheet.delete.message", bundle: Bundle.module, value: "All devices using Sync & Backup will be disconnected and your synced data will be deleted from the server.", comment: "Message of the turn off Sync & Backup sheet when deleting server data is selected")
    static let simplifiedTurnOffSyncSheetDeleteToggle = NSLocalizedString("sync.simplified.turn.off.sheet.delete.toggle", bundle: Bundle.module, value: "Also delete server data?", comment: "Toggle label on the turn off Sync & Backup sheet to also delete the synced data from the server")
    static let simplifiedTurnOffSyncSheetDeleteToggleOffFooter = NSLocalizedString("sync.simplified.turn.off.sheet.delete.toggle.off.footer", bundle: Bundle.module, value: "Turn off Sync & Backup and delete all synced data from the server and deactivate your recovery code.", comment: "Caption under the delete server data toggle on the turn off Sync & Backup sheet while the toggle is off")
    static let simplifiedTurnOffSyncSheetDeleteToggleOnFooter = NSLocalizedString("sync.simplified.turn.off.sheet.delete.toggle.on.footer", bundle: Bundle.module, value: "Turns off Sync & Backup and deletes your synced data from the server.", comment: "Caption under the delete server data toggle on the turn off Sync & Backup sheet while the toggle is on")
    static let simplifiedTurnOffSyncSheetDeleteButton = NSLocalizedString("sync.simplified.turn.off.sheet.delete.button", bundle: Bundle.module, value: "Turn Off and Delete Server Data", comment: "Button on the turn off Sync & Backup sheet that turns off sync and deletes the server data")
    static let simplifiedDeleteServerDataConfirmTitle = NSLocalizedString("sync.simplified.delete.server.data.confirm.title", bundle: Bundle.module, value: "You Can’t Undo This Action.", comment: "Title of the alert confirming turning off Sync & Backup and deleting the server data")
    static let simplifiedDeleteServerDataConfirmAction = NSLocalizedString("sync.simplified.delete.server.data.confirm.action", bundle: Bundle.module, value: "Permanently Delete", comment: "Alert button that confirms turning off Sync & Backup and deleting the server data")
    static let simplifiedSyncWithAnotherDeviceButton = NSLocalizedString("sync.simplified.with.another.device.button", bundle: Bundle.module, value: "Sync With Another Device", comment: "Sync With Another Device sync setup button label")
    static let simplifiedRecoverSyncedDataSectionHeader = NSLocalizedString("sync.simplified.recover.synced.data.section.header", bundle: Bundle.module, value: "Recover Synced Data", comment: "Section header above the recovery-code option in sync setup")
    static let simplifiedHaveRecoveryCodeButton = NSLocalizedString("sync.simplified.have.recovery.code.button", bundle: Bundle.module, value: "I Have a Recovery Code", comment: "Sync setup row label to recover synced data using an existing recovery code")
    static let simplifiedDownloadSectionHeader = NSLocalizedString("sync.simplified.download.section.header", bundle: Bundle.module, value: "Download", comment: "Section header above the get-desktop-browser option in sync setup")
    static let simplifiedGetOurDesktopBrowserTitle = NSLocalizedString("sync.simplified.get.our.desktop.browser.title", bundle: Bundle.module, value: "Get Our Desktop Browser", comment: "Row label to get the DuckDuckGo desktop browser")
    static let simplifiedBookmarksSectionHeader = NSLocalizedString("sync.simplified.bookmarks.section.header", bundle: Bundle.module, value: "Bookmarks", comment: "Bookmarks section header in sync settings")
    static let simplifiedBookmarksUnifiedFavoritesTitle = NSLocalizedString("sync.simplified.bookmarks.section.unified-favorites.title", bundle: Bundle.module, value: "Share Favorites Across Devices", comment: "Title of the toggle in the sync settings bookmarks section that shares favorites across devices")
    static let simplifiedBookmarksFetchFaviconsTitle = NSLocalizedString("sync.simplified.bookmarks.section.fetch-favicons.title", bundle: Bundle.module, value: "Load Bookmark Icons", comment: "Title of the toggle in the sync settings bookmarks section that loads icons for synced bookmarks")
    static let simplifiedBookmarksUnifiedFavoritesCaption = NSLocalizedString("sync.simplified.bookmarks.section.unified-favorites.caption", bundle: Bundle.module, value: "Use the same favorite bookmarks on mobile and desktop.", comment: "Caption displayed on 'unify favorites' toggle.")
    static let simplifiedBookmarksFetchFaviconsCaption = NSLocalizedString("sync.simplified.bookmarks.section.fetch-favicons.caption", bundle: Bundle.module, value: "Loads icons from websites you've bookmarked. Icon downloads are exposed to your network.", comment: "Caption displayed on 'auto-download bookmarks icons' toggle.")
    static let simplifiedDownloadRecoveryCodeButton = NSLocalizedString("sync.simplified.download.recovery.code.button", bundle: Bundle.module, value: "Download Recovery Code", comment: "Sync settings 'Download Recovery Code' button")
    static let simplifiedCopyRecoveryCodeButton = NSLocalizedString("sync.simplified.copy.recovery.code.button", bundle: Bundle.module, value: "Copy Recovery Code", comment: "Sync settings 'Copy Recovery Code' button")
    static let simplifiedRecoverySectionFooterFormat = NSLocalizedString("sync.simplified.recovery.section.footer", bundle: Bundle.module, value: "Use this code to restore your data if you lose access to this device. Sync & Backup data can’t be recovered after 18 months of inactivity. [Learn More](%@)", comment: "Sync settings data recovery section footer. %@ is replaced with the URL.")
    static let simplifiedDeleteSyncDataButton = NSLocalizedString("sync.simplified.delete.sync.data.button", bundle: Bundle.module, value: "Turn Off Sync and Delete Server Data", comment: "Sync settings action button title to turn off sync and delete server data")

    // Simplified Sync Another Device Prompt
    static let simplifiedSyncThisDeviceOnly = NSLocalizedString("sync.simplified.this.device.only", bundle: Bundle.module, value: "Sync This Device Only", comment: "Button on the sync-setup prompt to enable Sync & Backup on the current device only, without pairing another device")
    static let simplifiedSyncAnotherDeviceTitle = NSLocalizedString("sync.simplified.another.device.v2.title", bundle: Bundle.module, value: "Sync this device with a nearby computer.", comment: "Title on the sync-setup prompt asking whether to sync with another device or just this device")
    static let simplifiedSyncAnotherDeviceBody = NSLocalizedString("sync.simplified.another.device.v2.body", bundle: Bundle.module, value: "We’ll help you sync your devices.", comment: "Body on the sync-setup prompt explaining the sync-another-device option")
    static let simplifiedSyncAnotherDeviceImprovedTitle = NSLocalizedString("sync.simplified.another.device.v3.title", bundle: Bundle.module, value: "Do you have another device nearby? Sync your devices.", comment: "Title on the sync-setup prompt asking whether to sync with another device or just this device")
    static let simplifiedSyncAnotherDeviceImprovedBody = NSLocalizedString("sync.simplified.another.device.v3.body", bundle: Bundle.module, value: "Don’t have another device right now? Sync this device only and sync with another one later.", comment: "Body on the sync-setup prompt explaining that the user can sync this device only and pair another device later")
    static let simplifiedRecoveryCodeLabel = NSLocalizedString("sync.simplified.recovery.code.label", bundle: Bundle.module, value: "Recovery Code", comment: "Label above the recovery code on the recover-your-data screen")
    static let simplifiedDownloadYourRecoveryCodeButton = NSLocalizedString("sync.simplified.download.your.recovery.code.button", bundle: Bundle.module, value: "Download Your Recovery Code", comment: "Button to download the recovery code on the recover-your-data screen")

    // Simplified Device Added
    static let simplifiedDeviceAddedFallbackDeviceName = NSLocalizedString("sync.simplified.device.added.v2.fallback.device.name", bundle: Bundle.module, value: "This device", comment: "Fallback subject used in the device-added success title when the current device's name is unavailable. Substituted as %@ in simplifiedDeviceAddedTitle.")
    static func simplifiedDeviceAddedTitle(_ deviceName: String) -> String {
        let format = NSLocalizedString("sync.simplified.device.added.v2.title", bundle: Bundle.module, value: "%@ has been added to Sync & Backup.", comment: "Title on the success screen shown after a device joins Sync & Backup. %@ is the name of the current device that was just added.")
        return String(format: format, deviceName)
    }
    static let simplifiedDeviceAddedDescription = NSLocalizedString("sync.simplified.device.added.v2.description", bundle: Bundle.module, value: "Use this code to restore your data if you lose access to your devices. Keep it safe.", comment: "Description on the device-added success screen explaining what the recovery code is for")

    // Simplified Recovery
    static let simplifiedRecoveringDataTitle = NSLocalizedString("sync.simplified.recovering.data.v2.title", bundle: Bundle.module, value: "Recovering data", comment: "Title shown on the connecting screen while a device's synced data is being recovered")
    static let simplifiedRecoveryCompleteTitle = NSLocalizedString("sync.simplified.recovery.complete.v2.title", bundle: Bundle.module, value: "Sync & Backup enabled", comment: "Title on the success screen shown after synced data has been recovered on this device")
    static let simplifiedRecoveryCompleteDescription = NSLocalizedString("sync.simplified.recovery.complete.v2.description", bundle: Bundle.module, value: "End-to-end encrypted on all your devices.", comment: "Description on the success screen shown after synced data has been recovered on this device")

    // Simplified QR Scanning
    static let simplifiedScanCloseButton = NSLocalizedString("sync.simplified.scan.v2.close.button", bundle: Bundle.module, value: "Close", comment: "Close button in the scan screen navigation bar")
    static let simplifiedScanTabScanQR = NSLocalizedString("sync.simplified.scan.v2.tab.scan.qr", bundle: Bundle.module, value: "Scan QR", comment: "Segmented control tab title for scanning a QR code")
    static let simplifiedScanTabEnterCode = NSLocalizedString("sync.simplified.scan.v2.tab.enter.code", bundle: Bundle.module, value: "Enter Code", comment: "Segmented control tab title for entering a code")
    static let simplifiedScanQRHeading = NSLocalizedString("sync.simplified.scan.v2.qr.heading", bundle: Bundle.module, value: "Scan QR code to sync.", comment: "Heading overlaid on the camera on the scan-QR tab")
    static let simplifiedScanQROpenInstruction = NSLocalizedString("sync.simplified.scan.v2.qr.open.app", bundle: Bundle.module, value: "Open %@", comment: "First part of the scan-QR instructions. %@ is replaced by the DuckDuckGo desktop app name (e.g. “DuckDuckGo for Desktop”), shown with the DuckDuckGo icon before it.")
    static let simplifiedScanQRAppName = NSLocalizedString("sync.simplified.scan.v2.qr.app.name", bundle: Bundle.module, value: "DuckDuckGo for Desktop", comment: "Name of the DuckDuckGo desktop app, inserted into the first scan-QR instruction (Open %@)")
    static let pairingURLScanInstruction = NSLocalizedString("sync.pairing-url.scan.instruction", bundle: Bundle.module, value: "go to %@ to get the QR Code.", comment: "Scanner instruction. %@ is duck.com/pair, shown in a rounded pill. Preserve the placeholder.")
    static let pairingURLEnterCodeInstruction = NSLocalizedString("sync.pairing-url.enter-code.instruction", bundle: Bundle.module, value: "go to %@ and Copy Text Code.", comment: "Manual pairing instruction. %@ is duck.com/pair, shown in a rounded pill. Preserve the placeholder.")
    static let pairingURLShowCodeInstruction = NSLocalizedString("sync.pairing-url.show-code.instruction", bundle: Bundle.module, value: "go to %@ and scan this code:", comment: "QR code sharing instruction. %@ is duck.com/pair, shown in a rounded pill. Preserve the placeholder.")
    static let pairingURLScanHeading = NSLocalizedString("sync.pairing-url.scan.heading", bundle: Bundle.module, value: "Scan QR Code to Sync", comment: "Heading on the scan-QR tab and intro when pairing URL instructions are enabled")
    static let pairingURLScanOpenInstruction = NSLocalizedString("sync.pairing-url.scan.open-app", bundle: Bundle.module, value: "Open %@,", comment: "First pairing URL scanner instruction. %@ is the desktop app name, preceded by its icon. Preserve the placeholder and trailing comma.")
    static let pairingURLEnterCodeTitle = NSLocalizedString("sync.pairing-url.enter-code.title", bundle: Bundle.module, value: "Enter the Sync code", comment: "Heading on the enter-code tab when pairing URL instructions are enabled")
    static let pairingURLOpenAnotherAppInstruction = NSLocalizedString("sync.pairing-url.open-another-app", bundle: Bundle.module, value: "Open another %@", comment: "First pairing URL code-entry and QR-sharing instruction. %@ is the app name, preceded by its icon. Preserve the placeholder.")
    static let pairingURLShowCodeTitle = NSLocalizedString("sync.pairing-url.show-code.title", bundle: Bundle.module, value: "QR code", comment: "Navigation title of the QR-sharing sheet when pairing URL instructions are enabled")
    static let pairingURLShowCodeHeading = NSLocalizedString("sync.pairing-url.show-code.heading", bundle: Bundle.module, value: "Scan from another device", comment: "Heading above this device's QR code when pairing URL instructions are enabled")
    static let pairingURLShowCodeAppName = NSLocalizedString("sync.pairing-url.show-code.app-name", bundle: Bundle.module, value: "DuckDuckGo", comment: "App name in the pairing URL QR-sharing instruction Open another %@, preceded by its icon")

    static let simplifiedScanQRStepsInstruction = NSLocalizedString("sync.simplified.scan.v2.qr.steps", bundle: Bundle.module, value: "and go to **Sync & Backup** › **Sync With Another Device**", comment: "Second part of the scan-QR instructions. **...** marks the parts shown in the primary text color.")
    static let simplifiedScanQRReadyButton = NSLocalizedString("sync.simplified.scan.v2.qr.ready.button", bundle: Bundle.module, value: "I’m Ready to Scan", comment: "Button on the scan-QR intro animation that dismisses the animation and reveals the camera")
    static let simplifiedScanQRInstruction = NSLocalizedString("sync.simplified.scan.v2.qr.instruction", bundle: Bundle.module, value: "On %@,\ngo to **Sync & Backup** › **Sync With Another Device**", comment: "Scan-QR instructions. %@ is replaced by the DuckDuckGo desktop app name (e.g. “DuckDuckGo for Desktop”), shown with the DuckDuckGo icon before it. **...** marks the parts shown in the primary text color. \\n is a line break.")
    static let simplifiedScanQRGotItButton = NSLocalizedString("sync.simplified.scan.v2.qr.got.it.button", bundle: Bundle.module, value: "Got It", comment: "Button on the scan-QR intro animation card that dismisses the card and reveals the camera scanner")
    static let simplifiedCameraDeniedTitle = NSLocalizedString("sync.simplified.scan.v2.camera.denied.title", bundle: Bundle.module, value: "DuckDuckGo needs to access your camera.", comment: "Title on the scan-QR tab when camera access is denied")
    static let simplifiedCameraDeniedMessage = NSLocalizedString("sync.simplified.scan.v2.camera.denied.message", bundle: Bundle.module, value: "Camera permissions are needed if you want to sync scanning the QR code.", comment: "Message on the scan-QR tab when camera access is denied")
    static let simplifiedCameraDeniedButton = NSLocalizedString("sync.simplified.scan.v2.camera.denied.button", bundle: Bundle.module, value: "Change Permissions", comment: "Button on the scan-QR tab that opens the app's iOS Settings so the user can allow camera access")
    static let simplifiedSyncCodeSheetTitle = NSLocalizedString("sync.simplified.sync.code.sheet.title", bundle: Bundle.module, value: "Scan or Copy Code", comment: "Navigation title of the sheet that shows this device's sync QR code")
    static let simplifiedSyncCodeSheetOpenInstruction = NSLocalizedString("sync.simplified.sync.code.sheet.open.app", bundle: Bundle.module, value: "On another device, open %@", comment: "First part of the sync-code sheet instructions. %@ is replaced by the DuckDuckGo app name (e.g. “DuckDuckGo App”), shown with the DuckDuckGo icon before it.")
    static let simplifiedSyncCodeSheetScanInstruction = NSLocalizedString("sync.simplified.sync.code.sheet.scan", bundle: Bundle.module, value: "Go to **Sync & Backup** › **Sync With Another Device** and scan this code:", comment: "Second part of the sync-code sheet instructions. **...** marks the parts shown in the primary text color.")
    static let simplifiedSyncCodeCopyButton = NSLocalizedString("sync.simplified.sync.code.copy.button", bundle: Bundle.module, value: "Copy Text Code", comment: "Button to copy the text sync code on the sync-code sheet")
    static let simplifiedEnterCodeTitle = NSLocalizedString("sync.simplified.enter.code.title", bundle: Bundle.module, value: "Enter the Sync code.", comment: "Title on the enter-code tab of the scan screen")
    static let simplifiedEnterCodeOpenInstruction = NSLocalizedString("sync.simplified.enter.code.open.app", bundle: Bundle.module, value: "Open your other %@", comment: "First part of the enter-code instructions. %@ is replaced by the DuckDuckGo app name (e.g. “DuckDuckGo App”), shown with the DuckDuckGo icon before it.")
    static let simplifiedEnterCodeStepsInstruction = NSLocalizedString("sync.simplified.enter.code.steps", bundle: Bundle.module, value: "Go to **Sync & Backup** › **Sync With Another Device** › **Copy Text Code**.", comment: "Second part of the enter-code instructions. **...** marks the parts shown in the primary text color.")
    static let simplifiedEnterCodeExampleLabel = NSLocalizedString("sync.simplified.enter.code.example.label", bundle: Bundle.module, value: "Example Code:", comment: "Label above the example sync code placeholder on the enter-code tab")
    static let simplifiedEnterCodePasteButton = NSLocalizedString("sync.simplified.enter.code.paste.button", bundle: Bundle.module, value: "Paste Sync Code", comment: "Button to paste the sync code on the enter-code tab")
    static let simplifiedViewCodeAppName = NSLocalizedString("sync.simplified.scan-or-view-code.app.name", bundle: Bundle.module, value: "DuckDuckGo App", comment: "Name of the DuckDuckGo app, inserted into the first enter-code and sync-code sheet instructions")
    static let simplifiedViewCodeShareButton = NSLocalizedString("sync.simplified.scan-or-view-code.share", bundle: Bundle.module, value: "Share Code", comment: "Title of button to share a sync code")
    static let simplifiedViewCodeCopyConfirmationTitle = NSLocalizedString("sync.simplified.scan-or-view-code.copy-confirmation.title", bundle: Bundle.module, value: "Paste the code on your other device", comment: "Title of the reminder shown after the user copies the sync code.")
    static let simplifiedViewCodeCopyConfirmationMessage = NSLocalizedString("sync.simplified.scan-or-view-code.copy-confirmation.message", bundle: Bundle.module, value: "Come back to this device after pasting the code.", comment: "Message of the reminder shown after the user copies the sync code.")
    static let simplifiedConnectingStatus = NSLocalizedString("sync.simplified.scan-or-view-code.connecting.status", bundle: Bundle.module, value: "Connecting…", comment: "Status text when connecting devices to sync")
    static let simplifiedConnectingTitle = NSLocalizedString("sync.simplified.connecting.v2.title", bundle: Bundle.module, value: "Sync & Backup is end-to-end encrypted on all your devices.", comment: "Title shown on the connecting screen while Sync & Backup is being set up on this device")
    static let simplifiedCheckOtherDeviceTitle = NSLocalizedString("sync.simplified.connecting.v2.check-other-device.title", bundle: Bundle.module, value: "Check your other device.", comment: "Title shown when Sync setup is still waiting for the other device to finish")
    static let simplifiedPasteCodeVerifying = NSLocalizedString("sync.simplified.scan-or-view-code.paste.code.verifying", bundle: Bundle.module, value: "Verifying code", comment: "Status text while verifying a pasted sync code")

    // Sync Get Other Devices
    static let syncGetOtherDevicesScreenTitle = NSLocalizedString("sync.get.other.devices.screen.title", bundle: Bundle.module, value: "Get DuckDuckGo", comment: "Title of screen with share links for users to download DuckDuckGo on other devices")
    static let syncGetOtherDevicesTitle = NSLocalizedString("sync.get.other.devices.card.title", bundle: Bundle.module, value: "Get DuckDuckGo on other devices to sync with this one", comment: "Title of card with share links for users to download DuckDuckGo on other devices")
    static let syncGetOtherDevicesMessage = NSLocalizedString("sync.get.other.devices.card.message", bundle: Bundle.module, value: "To download DuckDuckGo on desktop or another mobile device, visit:", comment: "Message before share link for downloading DuckDuckGo on other devices")
    static let syncGetOtherDevicesButtonTitle = NSLocalizedString("sync.get.other.devices.card.button.title", bundle: Bundle.module, value: "Share Download Link", comment: "Button title to share link for downloading DuckDuckGo on other devices")
    static let syncGetOtherDeviceShareLinkMessage = NSLocalizedString("sync.get.other.devices.share.link.message", bundle: Bundle.module, value: "Install the DuckDuckGo browser on your devices to start securely syncing your bookmarks and autofill data:", comment: "Message included when sharing a url via the system share sheet")

}

// Use this instead of NSLocalizedString for strings that are not supposed to be translated
// swiftlint:disable:next identifier_name
public func NotLocalizedString(_ key: String, tableName: String? = nil, bundle: Bundle = Bundle.main, value: String = "", comment: String) -> String {
    return value
}
