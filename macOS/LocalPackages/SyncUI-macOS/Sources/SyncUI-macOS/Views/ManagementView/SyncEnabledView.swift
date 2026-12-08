//
//  SyncEnabledView.swift
//
//  Copyright © 2026 DuckDuckGo. All rights reserved.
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
import SwiftUI
import SwiftUIExtensions
import DesignResourcesKit
import DesignResourcesKitIcons
import PreferencesUI_macOS

#if DEBUG
import PreviewSnapshots
import UIComponents
#endif

struct SyncEnabledView<ViewModel>: View where ViewModel: ManagementViewModel {
    @EnvironmentObject var model: ViewModel
    @ObservedObject var notificationSettings: SyncNotificationSettingsViewModel
    let openDeviceActivity: (Set<String>) -> Void

    var body: some View {
        content
            .task { await notificationSettings.refresh() }
    }

    @ViewBuilder
    private var content: some View {
        let pendingActivity = model.pendingDeviceActivity
        let pendingActivityIDs = Set(pendingActivity.map(\.id))

        // Errors
        VStack(alignment: .leading, spacing: 16) {
            syncUnavailableView()
            if model.isSyncPaused {
                syncPaused()
            }
            if model.isSyncBookmarksPaused {
                syncPaused(for: .bookmarks)
            }
            if model.isSyncCredentialsPaused {
                syncPaused(for: .credentials)
            }
            if model.isSyncCreditCardsPaused {
                syncPaused(for: .creditCards)
            }
            if model.isSyncIdentitiesPaused {
                syncPaused(for: .identities)
            }
            if !model.invalidBookmarksTitles.isEmpty {
                syncHasInvalidItems(for: .bookmarks)
            }
            if !model.invalidCredentialsTitles.isEmpty {
                syncHasInvalidItems(for: .credentials)
            }
            if !model.invalidCreditCardsTitles.isEmpty {
                syncHasInvalidItems(for: .creditCards)
            }
            if !model.invalidIdentitiesTitles.isEmpty {
                syncHasInvalidItems(for: .identities)
            }
        }

        // Intro text
        SyncUIViews.LeadingSecondaryBody(text: model.isAIChatSyncEnabled ? UserText.syncEnabledFooter : UserText.syncEnabledFooterWithoutAIChat)

        if let accountID = model.deviceActivityAccountID, !pendingActivity.isEmpty {
            newDeviceCard(pendingActivity) {
                openDeviceActivity(pendingActivityIDs)
            } onDismiss: {
                model.dismissPendingDeviceActivity(withIDs: pendingActivityIDs, for: accountID)
            }
        } else if notificationSettings.isAvailable, notificationSettings.showsPermissionCard {
            syncNoticeCard(title: UserText.syncNotificationCardTitle,
                           message: UserText.syncNotificationDescription,
                           dismissLabel: UserText.dismissSyncNotificationCard,
                           dismissIdentifier: "SyncSettings.dismissNotificationPermissionCard",
                           onDismiss: notificationSettings.dismissPermissionCard) {
                Button {
                    Task { await notificationSettings.setEnabled(true) }
                } label: {
                    Label {
                        Text(UserText.syncNotificationEnableButton)
                    } icon: {
                        Image(nsImage: DesignSystemImages.Glyphs.Size16.bellNotification)
                    }
                }
                .disabled(notificationSettings.isRequestingPermission)
                .accessibilityIdentifier("SyncSettings.enableNotifications")
            }
        }

        // My Devices
        PreferencePaneSection(UserText.myDevices) {
            SyncedDevicesView<ViewModel>()
                .environmentObject(model)

            SyncUIViews.LeadingSecondaryBody(text: UserText.myDevicesFooter)

            if notificationSettings.isAvailable {
                VStack(alignment: .leading, spacing: 4) {
                    Toggle(UserText.syncNotificationToggle, isOn: Binding(
                        get: { notificationSettings.isToggleOn },
                        set: { enabled in Task { await notificationSettings.setEnabled(enabled) } }
                    ))
                    .toggleStyle(.checkbox)
                    .rebrandedControlTint()
                    .disabled(!notificationSettings.canChangeToggle)
                    .accessibilityIdentifier("SyncSettings.notifyOnNewConnections")

                    if notificationSettings.isPermissionDenied {
                        SyncUIViews.Caption(text: notificationDeniedDescription)
                            .environment(\.openURL, OpenURLAction { url in
                                guard url.absoluteString == "about:notification-settings" else { return .discarded }
                                notificationSettings.openNotificationSettings()
                                return .handled
                            })
                    } else {
                        SyncUIViews.Caption(text: UserText.syncNotificationDescription)
                    }
                }
                .padding(.top, 16)
                .padding(.bottom, 8)
            }

            if model.deviceActivityAccountID != nil {
                Button(UserText.deviceActivityButtonTitle) {
                    openDeviceActivity(pendingActivityIDs)
                }
                .accessibilityIdentifier("SyncSettings.deviceActivity")
            }
        }

        // Bookmarks
        PreferencePaneSection(UserText.bookmarksSectionTitle) {
            bookmarkOption(title: UserText.shareFavoritesOptionTitle,
                           caption: UserText.shareFavoritesOptionCaption,
                           isOn: $model.isUnifiedFavoritesEnabled)

            bookmarkOption(title: UserText.fetchFaviconsOptionTitle,
                           caption: UserText.fetchFaviconsOptionCaption,
                           isOn: $model.isFaviconsFetchingEnabled)
        }

        // Recovery Code
        PreferencePaneSection(UserText.recoveryCodeSectionTitle) {
            recoverySection()
        }

        // Turn Off and Delete Data
        PreferencePaneSection {
            Button {
                Task {
                    await model.presentDeleteAccount()
                }
            } label: {
                Text(model.isImprovedPairingFlowEnabled ? UserText.turnOffSyncButtonImproved : UserText.turnOffAndDeleteServerData)
                    .foregroundColor(Color(designSystemColor: .destructivePrimary))
            }
        }
    }

    private var notificationDeniedDescription: String {
        if #available(macOS 13, *) {
            UserText.syncNotificationDeniedDescription
        } else {
            UserText.syncNotificationDeniedDescriptionMonterey
        }
    }

    private func newDeviceCard(
        _ events: [PendingDeviceActivity],
        onReview: @escaping () -> Void,
        onDismiss: @escaping () -> Void
    ) -> some View {
        let cardText = NewSyncedDeviceCardText(events: events)

        return syncNoticeCard(title: cardText.title,
                              message: cardText.message,
                              dismissLabel: UserText.dismissNewSyncedDevices,
                              dismissIdentifier: "SyncSettings.dismissNewSyncedDevices",
                              onDismiss: onDismiss) {
            Button(UserText.deviceActivityReviewButton, action: onReview)
                .accessibilityIdentifier("SyncSettings.reviewDeviceActivity")
        }
    }

    private func syncNoticeCard<Action: View>(
        title: String,
        message: String,
        dismissLabel: String,
        dismissIdentifier: String,
        onDismiss: @escaping () -> Void,
        @ViewBuilder action: () -> Action
    ) -> some View {
        HStack(alignment: .top, spacing: 12) {
            VStack(alignment: .leading, spacing: 18) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).fontWeight(.semibold)
                    Text(message)
                        .foregroundStyle(.secondary)
                        .fixMultilineScrollableText()
                }
                action()
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.top, 8)

            CloseButton(icon: DesignSystemImages.Glyphs.Size12.close, size: 32, action: onDismiss)
                .overlay {
                    Circle()
                        .strokeBorder(Color(designSystemColor: .surfaceDecorationPrimary))
                        .allowsHitTesting(false)
                }
                .contentShape(Circle())
                .accessibilityLabel(Text(dismissLabel))
                .accessibilityIdentifier(dismissIdentifier)
        }
        .padding(.top, 12)
        .padding(.trailing, 12)
        .padding(.bottom, 20)
        .padding(.leading, 20)
        .syncRoundedBorder(cornerRadius: 16)
    }

    private func bookmarkOption(title: String, caption: String, isOn: Binding<Bool>) -> some View {
        Toggle(isOn: isOn) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                SyncUIViews.Caption(text: caption)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
        }
        .toggleStyle(.checkbox)
        .rebrandedControlTint()
        .accessibilityLabel(Text(title))
    }

    private func recoverySection() -> some View {
        VStack(alignment: .leading, spacing: 8) {
            recoveryInstructionsRow()
            recoveryInstructionsFooter()
        }
    }

    private func recoveryInstructionsRow() -> some View {
        HStack(alignment: .top, spacing: 12) {
            Text(UserText.recoveryInstructions)
                .fixMultilineScrollableText()
            Spacer()
            Button(UserText.downloadRecoveryCodeButton, action: model.saveRecoveryPDF)
        }
    }

    private func recoveryInstructionsFooter() -> some View {
        SyncUIViews.LeadingSecondaryBody(text: UserText.recoveryInstructionsFooter)
    }

    @ViewBuilder
    func syncPaused() -> some View {
        if let title = model.syncPausedTitle,
           let message = model.syncPausedMessage,
           let buttonTitle = model.syncPausedButtonTitle {
            if let action = model.syncPausedButtonAction {
                SyncWarningMessage(title: title, message: message, buttonTitle: buttonTitle) {
                    action()
                }
            } else {
                SyncWarningMessage(title: title, message: message, buttonTitle: buttonTitle)
            }
        }
    }

    @ViewBuilder
    func syncPaused(for itemType: LimitedItemType) -> some View {
        var title: String? {
            switch itemType {
            case .bookmarks:
                return model.syncBookmarksPausedTitle
            case .credentials:
                return model.syncCredentialsPausedTitle
            case .creditCards:
                return model.syncCreditCardsPausedTitle
            case .identities:
                return model.syncIdentitiesPausedTitle
            }
        }
        var message: String? {
            switch itemType {
            case .bookmarks:
                return model.syncBookmarksPausedMessage
            case .credentials:
                return model.syncCredentialsPausedMessage
            case .creditCards:
                return model.syncCreditCardsPausedMessage
            case .identities:
                return model.syncIdentitiesPausedMessage
            }
        }
        var buttonTitle: String? {
            switch itemType {
            case .bookmarks:
                return model.syncBookmarksPausedButtonTitle
            case .credentials:
                return model.syncCredentialsPausedButtonTitle
            case .creditCards:
                return model.syncCreditCardsPausedButtonTitle
            case .identities:
                return model.syncIdentitiesPausedButtonTitle
            }
        }

        if let title,
           let message,
           let buttonTitle {
            if let action = model.syncPausedButtonAction {
                SyncWarningMessage(title: title, message: message, buttonTitle: buttonTitle) {
                    action()
                }
            } else {
                SyncWarningMessage(title: title, message: message, buttonTitle: buttonTitle)
            }
        }
    }

    @ViewBuilder
    func syncHasInvalidItems(for itemType: LimitedItemType) -> some View {
        var title: String {
            switch itemType {
            case .bookmarks:
                return UserText.invalidBookmarksPresentTitle
            case .credentials:
                return UserText.invalidCredentialsPresentTitle
            case .creditCards:
                return UserText.invalidCreditCardsPresentTitle
            case .identities:
                return UserText.invalidIdentitiesPresentTitle
            }
        }
        var description: String {
            switch itemType {
            case .bookmarks:
                assert(!model.invalidBookmarksTitles.isEmpty)
                let firstInvalidBookmarkTitle = model.invalidBookmarksTitles.first ?? ""
                return UserText.invalidBookmarksPresentDescription(firstInvalidBookmarkTitle, numberOfInvalidItems: model.invalidBookmarksTitles.count)

            case .credentials:
                assert(!model.invalidCredentialsTitles.isEmpty)
                let firstInvalidCredentialTitle = model.invalidCredentialsTitles.first ?? ""
                return UserText.invalidCredentialsPresentDescription(firstInvalidCredentialTitle, numberOfInvalidItems: model.invalidCredentialsTitles.count)

            case .creditCards:
                assert(!model.invalidCreditCardsTitles.isEmpty)
                let firstInvalidCreditCardTitle = model.invalidCreditCardsTitles.first ?? ""
                return UserText.invalidCreditCardsPresentDescription(firstInvalidCreditCardTitle, numberOfInvalidItems: model.invalidCreditCardsTitles.count)

            case .identities:
                assert(!model.invalidIdentitiesTitles.isEmpty)
                let firstInvalidIdentityTitle = model.invalidIdentitiesTitles.first ?? ""
                return UserText.invalidIdentitiesPresentDescription(firstInvalidIdentityTitle, numberOfInvalidItems: model.invalidIdentitiesTitles.count)
            }
        }
        var actionTitle: String {
            switch itemType {
            case .bookmarks:
                return UserText.bookmarksLimitExceededAction
            case .credentials:
                return UserText.credentialsLimitExceededAction
            case .creditCards:
                return UserText.creditCardsLimitExceededAction
            case .identities:
                return UserText.identitiesLimitExceededAction
            }
        }
        SyncWarningMessage(title: title, message: description, buttonTitle: actionTitle) {
            switch itemType {
            case .bookmarks:
                model.manageBookmarks()
            case .credentials:
                model.manageLogins()
            case .creditCards:
                model.manageCreditCards()
            case .identities:
                model.manageIdentities()
            }
        }
    }

    @ViewBuilder
    fileprivate func syncUnavailableView() -> some View {
        if model.isDataSyncingAvailable {
            EmptyView()
        } else {
            if model.isAppVersionNotSupported {
                SyncWarningMessage(title: UserText.syncPausedTitle, message: UserText.syncUnavailableMessageUpgradeRequired)
            } else {
                SyncWarningMessage(title: UserText.syncPausedTitle, message: UserText.syncUnavailableMessage)
            }
        }
    }

    enum LimitedItemType {
        case bookmarks
        case credentials
        case creditCards
        case identities
    }
}

#if DEBUG
struct SyncEnabledView_Previews: PreviewProvider {
    typealias State = PreviewManagementViewModel

    static var previews: some View {
        snapshots.previews
    }

    static let snapshots = PreviewSnapshots<State>(
        configurations: [
            .init(name: "Enabled", state: .enabled),
            .init(name: "Loading devices", state: .enabledLoadingDevices),
            .init(name: "Sync paused", state: .syncPaused)
        ],
        configure: { model in
            ScrollView {
                PreferencePane {
                    StatusIndicatorView(status: .on, isLarge: true)
                    SyncEnabledView<PreviewManagementViewModel>(notificationSettings: model.notificationSettings, openDeviceActivity: { _ in })
                        .environmentObject(model)
                }
                .padding()
            }
            .frame(width: 600, height: 900)
            .background(Color(nsColor: .windowBackgroundColor))
        }
    )
}
#endif
