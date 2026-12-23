//
//  PreferencesAIChat.swift
//
//  Copyright © 2024 DuckDuckGo. All rights reserved.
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

import AIChat
import DesignResourcesKit
import PreferencesUI_macOS
import SwiftUI
import SwiftUIExtensions
import PixelKit
import DesignResourcesKitIcons
import SERPSettings
import Subscription

extension Preferences {

    struct AIChatView: View {
        @ObservedObject var model: AIChatPreferences
        @StateObject private var usageModel: AIChatUsageModel
        @StateObject private var cloudModel: DuckAiDefaultCloudModel

        init(model: AIChatPreferences, subscriptionManager: any SubscriptionManager) {
            self.model = model
            _usageModel = StateObject(wrappedValue: AIChatUsageModel(subscriptionManager: subscriptionManager))
            _cloudModel = StateObject(wrappedValue: DuckAiDefaultCloudModel(store: model.duckAiSettingsStore,
                                                                            subscriptionManager: subscriptionManager))
        }

        private var isLocalModelAccessShown: Bool {
            model.shouldShowAIFeatures && model.shouldShowLocalModelAccess
        }

        var body: some View {
            Group {
                if model.isNativeSettingsLayout {
                    nativeSettingsBody
                } else {
                    legacyBody
                }
            }
            .onAppear {
                model.observeLocalModelAvailability()
                if model.isNativeSettingsLayout {
                    model.duckAiSettings.reload()
                }
            }
        }

        private var nativeSettingsBody: some View {
            PreferencePane {
                AIFeaturesIntro(model: model)

                Divider()
                    .padding(.vertical, 8)

                DuckAIRow(model: model, showsSettingsLink: false)
                SearchAssistRow(model: model)
                HideAIImagesRow(model: model)

                Group {
                    AIChatChatsSection(settings: model.duckAiSettings,
                                       openDuckAiSettings: model.openDuckAiSettings,
                                       openDuckAiSharedLinks: model.openDuckAiSharedLinks,
                                       openSharedChatsLearnMore: model.openSharedChatsLearnMore)
                    AIChatModelsSection(model: model, settings: model.duckAiSettings, cloudModel: cloudModel)
                    if let usage = usageModel.usage {
                        AIChatUsageSection(usage: usage)
                    }
                    PreferencePaneSection(UserText.aiChatShortcutsSectionShortTitle, spacing: 6) {
                        TextMenuItemCaption(UserText.aiChatShortcutsSectionCaption)
                        AIChatShortcutToggles(model: model, labels: .short)
                    }
                    BrowserAccessSection()
                }
                .visibility(model.shouldShowAIFeatures ? .visible : .gone)

                DisableAllAISection(model: model)
            }
            .task(id: model.shouldShowAIFeatures) {
                guard model.shouldShowAIFeatures else { return }
                await usageModel.refresh()
            }
        }

        private var legacyBody: some View {
            PreferencePane {
                AIFeaturesIntro(model: model)

                Divider()
                    .padding(.vertical, 8)

                DuckAIRow(model: model, showsSettingsLink: true)
                SearchAssistRow(model: model)
                HideAIImagesRow(model: model)

                PreferencePaneSection(UserText.aiChatShortcutsSectionTitle,
                                      spacing: 6) {
                    AIChatShortcutToggles(model: model, labels: .legacy)
                }
                                      .visibility(model.shouldShowAIFeatures ? .visible : .gone)

                PreferencesBrowserToolPermissionsView()
                    .visibility(model.shouldShowAIFeatures ? .visible : .gone)

                if isLocalModelAccessShown {
                    PreferencePaneSection(UserText.localModelSettingsSectionTitle, spacing: 8) {
                        VStack(alignment: .leading, spacing: 0) {
                            TextMenuItemCaption(UserText.localModelSettingsSectionCaption)
                            TextButton(UserText.learnMore) {
                                model.openLocalModelLearnMore()
                            }
                            .accessibilityIdentifier("Preferences.AIChat.localModelAccessLearnMore")
                        }
                        if let installState = model.downloadableModelState {
                            DownloadableLocalModelRow(model: model, state: installState)
                        } else {
                            LocalModelAccessRow(modelName: model.localModelName,
                                                isOn: model.isLocalModelOn,
                                                turnOn: { Task { await model.turnOnLocalModel() } },
                                                turnOff: { model.turnOffLocalModel() })
                        }
                    }
                }

                // Always shown: the button disables all AI while any is on, then greys out
                // once everything is disabled, with the caption reinforcing the no-AI state.
                // The local model design has no divider between its section and the button.
                if !isLocalModelAccessShown {
                    Divider()
                        .padding(.bottom, 8)
                }

                DisableAllAISection(model: model)
            }
        }
    }
}

private struct AIFeaturesIntro: View {
    @ObservedObject var model: AIChatPreferences

    var body: some View {
        TextMenuTitle(UserText.aiFeatures)
        PreferencePaneSubSection {
            VStack(alignment: .leading, spacing: 1) {
                TextMenuItemCaption(UserText.aiChatPreferencesCaption)
                TextButton(UserText.aiChatPreferencesLearnMoreButton) {
                    model.openLearnMoreLink()
                }
            }
        }
    }
}

private struct DuckAIRow: View {
    @ObservedObject var model: AIChatPreferences
    let showsSettingsLink: Bool

    var body: some View {
        PreferencePaneSection {
            HStack {
                VStack(alignment: .leading) {
                    TextAndImageMenuItemHeader(UserText.aiChatTitle,
                                               image: Image(nsImage: DesignSystemImages.Color.Size16.duckAI),
                                               bottomPadding: 2)
                    TextMenuItemCaption(UserText.aiChatDescription)

                    if showsSettingsLink {
                        Button {
                            model.openDuckAiSettings()
                        } label: {
                            HStack {
                                Text(UserText.duckAiSettingsLink)
                                Image(.externalAppScheme)
                            }
                            .rebrandableLinkForeground()
                            .cursor(.pointingHand)
                        }
                        .buttonStyle(.plain)
                        .padding(.top, 6)
                        .accessibilityIdentifier("Preferences.AIChat.duckAiSettingsLink")
                        .visibility(model.shouldShowAIFeatures ? .visible : .gone)
                    }
                }

                // Redesign: Duck.ai is an On/Off dropdown grouped with the pickers below.
                Spacer()
                Picker("" as String, selection: model.duckAIEnabledBinding) {
                    Text(UserText.aiChatEnabledOn).tag(true)
                    Text(UserText.aiChatEnabledOff).tag(false)
                }
                .pickerStyle(.menu)
                .fixedSize()
                .accessibilityIdentifier("Preferences.AIChat.aiFeaturesToggle")
            }
        }
    }
}

// Native Search Assist / Hide AI Images controls, grouped with Duck.ai at the top.
private struct SearchAssistRow: View {
    @ObservedObject var model: AIChatPreferences

    var body: some View {
        PreferencePaneSection {
            HStack {
                VStack(alignment: .leading) {
                    TextAndImageMenuItemHeader(UserText.searchAssistSettings,
                                               image: Image(nsImage: DesignSystemImages.Color.Size16.assist),
                                               bottomPadding: 2)
                    TextMenuItemCaption(UserText.searchAssistSettingsDescription)
                }
                Spacer()
                Picker("" as String, selection: model.searchAssistFrequencyBinding) {
                    ForEach(SearchAssistFrequency.allCases, id: \.self) { frequency in
                        Text(frequency.displayName).tag(frequency)
                    }
                }
                .pickerStyle(.menu)
                .fixedSize()
                .accessibilityIdentifier("Preferences.AIChat.searchAssistPicker")
            }
        }
    }
}

private struct HideAIImagesRow: View {
    @ObservedObject var model: AIChatPreferences

    var body: some View {
        PreferencePaneSection {
            HStack {
                VStack(alignment: .leading) {
                    TextAndImageMenuItemHeader(UserText.hideAIGeneratedImagesSettings,
                                               image: Image(nsImage: DesignSystemImages.Color.Size16.hideAIGeneratedImages),
                                               bottomPadding: 2)
                    TextMenuItemCaption(UserText.hideAIGeneratedImagesSettingsDescription)
                    TextButton(UserText.learnMore) {
                        model.openHideAIGeneratedImagesLearnMore()
                    }
                }
                Spacer()
                Picker("" as String, selection: model.hideAIImagesBinding) {
                    ForEach(HideAIImagesOption.allCases, id: \.self) { option in
                        Text(option.displayName).tag(option)
                    }
                }
                .pickerStyle(.menu)
                .fixedSize()
                .accessibilityIdentifier("Preferences.AIChat.hideAIGeneratedImagesPicker")
            }
        }
    }
}

private struct DisableAllAISection: View {
    @ObservedObject var model: AIChatPreferences

    var body: some View {
        PreferencePaneSection {
            VStack(alignment: .leading) {
                Button(UserText.aiFeaturesDisableAllButton) {
                    model.disableAllAI()
                }
                .disabled(model.isAllAIDisabled)
                .accessibilityIdentifier("Preferences.AIChat.disableAllAIButton")
                TextMenuItemCaption(model.isAllAIDisabled ? UserText.aiFeaturesDisableAllFooterDisabled : UserText.aiFeaturesDisableAllFooter)
            }
        }
    }
}

private struct AIChatShortcutLabels {
    let newTabPageSearchBox: String
    let searchAndDuckAIToggle: String
    let duckAIButtonInTabBar: String
    let askDuckAIButtonInTabBar: String
    let sidebarButtonInTabBar: String
    let shortcutInAddressBar: String
    let selectionTools: String
    let selectionToolsExpanded: String
    let promptBarMenuBarIcon: String
    let promptBarKeyboardShortcut: String

    static let legacy = AIChatShortcutLabels(newTabPageSearchBox: UserText.aiChatShowOnNewTabPageSearchBoxToggle,
                                             searchAndDuckAIToggle: UserText.aiChatShowSearchAndDuckAIToggleLabel,
                                             duckAIButtonInTabBar: UserText.aiChatShowDuckAIButtonInTabBarLabel,
                                             askDuckAIButtonInTabBar: UserText.aiChatShowAskDuckAIButtonInTabBarLabel,
                                             sidebarButtonInTabBar: UserText.aiChatShowSidebarButtonInTabBarLabel,
                                             shortcutInAddressBar: UserText.aiChatShowShortcutInAddressBarLabel,
                                             selectionTools: UserText.aiChatShowSelectionToolsToggle,
                                             selectionToolsExpanded: UserText.aiChatShowSelectionToolsExpandedToggle,
                                             promptBarMenuBarIcon: UserText.promptBarMenuBarIconToggle,
                                             promptBarKeyboardShortcut: UserText.promptBarKeyboardShortcutToggle)

    static let short = AIChatShortcutLabels(newTabPageSearchBox: UserText.aiChatShortcutNewTabPageSearchBox,
                                            searchAndDuckAIToggle: UserText.aiChatShortcutAddressBarToggle,
                                            duckAIButtonInTabBar: UserText.aiChatShortcutDuckAIButtonInTabBar,
                                            askDuckAIButtonInTabBar: UserText.aiChatShortcutAskDuckAIButtonInTabBar,
                                            sidebarButtonInTabBar: UserText.aiChatShortcutSidebarButtonInTabBar,
                                            shortcutInAddressBar: UserText.aiChatShortcutInAddressBar,
                                            selectionTools: UserText.aiChatShortcutSelectionTools,
                                            selectionToolsExpanded: UserText.aiChatShortcutSelectionToolsExpanded,
                                            promptBarMenuBarIcon: UserText.aiChatShortcutMenuBar,
                                            promptBarKeyboardShortcut: UserText.aiChatShortcutFloatingWindowKeyboardShortcut)
}

private struct AIChatShortcutToggles: View {
    @ObservedObject var model: AIChatPreferences
    let labels: AIChatShortcutLabels

    var body: some View {
        ToggleMenuItem(labels.newTabPageSearchBox,
                       isOn: $model.showShortcutOnNewTabPage)
        .accessibilityIdentifier("Preferences.AIChat.showOnNewTabPageToggle")
        .onChange(of: model.showShortcutOnNewTabPage) { newValue in
            if newValue {
                PixelKit.fire(AIChatPixel.aiChatSettingsNewTabPageShortcutTurnedOn,
                              frequency: .dailyAndCount,
                              includeAppVersionParameter: true)
            } else {
                PixelKit.fire(AIChatPixel.aiChatSettingsNewTabPageShortcutTurnedOff,
                              frequency: .dailyAndCount,
                              includeAppVersionParameter: true)
            }
        }
        .visibility(model.shouldShowNewTabPageToggle ? .visible : .gone)

        ToggleMenuItem(labels.searchAndDuckAIToggle,
                       isOn: $model.showSearchAndDuckAIToggle)
        .accessibilityIdentifier("Preferences.AIChat.showSearchAndDuckAIToggleToggle")

        if model.shouldShowTabBarButtonVisibilityOptions {
            ToggleMenuItem(model.isMenuButtonLayout ? labels.askDuckAIButtonInTabBar : labels.duckAIButtonInTabBar,
                           isOn: $model.showDuckAIButtonInTabBar)
            .accessibilityIdentifier("Preferences.AIChat.showDuckAIButtonInTabBarToggle")

            if model.shouldShowSidebarButtonVisibilityOption {
                ToggleMenuItem(labels.sidebarButtonInTabBar,
                               isOn: $model.showSidebarButtonInTabBar)
                .accessibilityIdentifier("Preferences.AIChat.showSidebarButtonInTabBarToggle")
            }
        } else {
            ToggleMenuItem(labels.shortcutInAddressBar,
                           isOn: $model.showShortcutInAddressBar)
            .accessibilityIdentifier("Preferences.AIChat.showInAddressBarToggle")
            .onChange(of: model.showShortcutInAddressBar) { newValue in
                if newValue {
                    PixelKit.fire(AIChatPixel.aiChatSettingsAddressBarShortcutTurnedOn,
                                  frequency: .dailyAndCount,
                                  includeAppVersionParameter: true)
                } else {
                    PixelKit.fire(AIChatPixel.aiChatSettingsAddressBarShortcutTurnedOff,
                                  frequency: .dailyAndCount,
                                  includeAppVersionParameter: true)
                }
            }

            ToggleMenuItem(UserText.aiChatOpenSidebarWhenViewingWebsitesToggle,
                           isOn: $model.openAIChatInSidebar)
            .accessibilityIdentifier("Preferences.AIChat.openInSidebarToggle")
            .onChange(of: model.openAIChatInSidebar) { _ in
                PixelKit.fire(AIChatPixel.aiChatSidebarSettingChanged,
                              frequency: .uniqueByName,
                              includeAppVersionParameter: true)
            }
            .disabled(!model.showShortcutInAddressBar)
            .padding(.leading, 19)
        }

        if model.shouldShowPageContextToggle {
            ToggleMenuItem(model.automaticallySendPageContentLabel,
                           isOn: $model.shouldAutomaticallySendPageContext)
            .accessibilityIdentifier("Preferences.AIChat.shouldAutomaticallySendPageContextToggle")
            .disabled(model.isPageContextToggleDisabled)
            .padding(.leading, 19)
        }

        if model.shouldShowSelectionToolsToggles {
            ToggleMenuItem(labels.selectionTools,
                           isOn: model.showSelectionToolsBinding)
            .accessibilityIdentifier("Preferences.AIChat.showSelectionToolsToggle")

            ToggleMenuItem(labels.selectionToolsExpanded,
                           isOn: model.showSelectionToolsExpandedBinding)
            .accessibilityIdentifier("Preferences.AIChat.showSelectionToolsExpandedToggle")
            .disabled(!model.showSelectionTools)
            .padding(.leading, 19)
        }

        PromptBarPreferencesView(preferences: model.promptBarPreferences,
                                 menuBarIconLabel: labels.promptBarMenuBarIcon,
                                 keyboardShortcutLabel: labels.promptBarKeyboardShortcut)
    }
}

private struct LocalModelAccessRow: View {

    @ObservedObject private var themeManager: ThemeManager = NSApp.delegateTyped.themeManager
    let modelName: String
    let isOn: Bool
    let turnOn: () -> Void
    let turnOff: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            icon
                .frame(width: 20, height: 20)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(UserText.localModelSettingsSystemAITitle)
                        .font(.system(size: 13))
                        .foregroundColor(color(.textPrimary))
                    Text(isOn ? UserText.localModelSettingsActive : UserText.localModelSettingsAvailable)
                        .font(.system(size: 13))
                        .foregroundColor(color(.textSecondary))
                }
                Text(String(format: UserText.localModelSettingsModelCaption, modelName))
                    .font(.system(size: 11))
                    .foregroundColor(color(.textSecondary))
            }
            Spacer()
            Button(isOn ? UserText.localModelDisconnect : UserText.localModelConnect) {
                isOn ? turnOff() : turnOn()
            }
            .accessibilityIdentifier("Preferences.AIChat.localModelAccessButton")
        }
        .localModelCard(palette: themeManager.designColorPalette)
    }

    @ViewBuilder
    private var icon: some View {
        if isOn {
            Image(nsImage: DesignSystemImages.Glyphs.Size20.checkSolid)
                .foregroundColor(color(.statusGreen))
        } else {
            AppleIntelligenceGlyph(size: 20)
        }
    }

    private func color(_ color: DesignSystemColor) -> Color {
        Color(designSystemColor: color, palette: themeManager.designColorPalette)
    }
}

/// The model for Macs without Apple Intelligence: Install, then progress with a stop button, then Uninstall.
struct DownloadableLocalModelRow: View {

    @ObservedObject private var themeManager: ThemeManager = NSApp.delegateTyped.themeManager
    let modelName: String
    let totalBytes: Int64
    let state: AIChatLocalModelInstallState
    let install: () -> Void
    let cancel: () -> Void
    let uninstall: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            icon
                .frame(width: 20, height: 20)
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    Text(UserText.localModelSettingsLocalAITitle)
                        .font(.system(size: 13))
                        .foregroundColor(color(.textPrimary))
                    Text(sizeLabel)
                        .font(.system(size: 13))
                        .foregroundColor(color(.textSecondary))
                }
                detail
            }
            Spacer(minLength: 16)
            action
        }
        .localModelCard(palette: themeManager.designColorPalette)
    }

    @ViewBuilder
    private var icon: some View {
        if state.isInstalled {
            Image(nsImage: DesignSystemImages.Glyphs.Size20.checkSolid)
                .foregroundColor(color(.statusGreen))
        } else {
            Image(nsImage: DesignSystemImages.Glyphs.Size16.downloads)
                .foregroundColor(color(.iconsPrimary))
        }
    }

    private var sizeLabel: String {
        if case .downloading(let received, let total) = state {
            return String(format: UserText.localModelSettingsProgressFormat, Self.formatted(received), Self.formatted(total))
        }
        return String(format: UserText.localModelSettingsSizeFormat, Self.formatted(totalBytes))
    }

    @ViewBuilder
    private var detail: some View {
        switch state {
        case .downloading(let received, let total):
            ProgressView(value: Double(received), total: Double(max(total, 1)))
                .progressViewStyle(.linear)
                .tint(color(.accentPrimary))
                .frame(maxWidth: 280)
        case .failed(let error):
            Text(error == .diskFull ? UserText.localModelSettingsDiskFull : UserText.localModelSettingsDownloadFailed)
                .font(.system(size: 11))
                .foregroundColor(color(.textSecondary))
                .fixedSize(horizontal: false, vertical: true)
        case .notInstalled, .installed:
            Text(String(format: UserText.localModelSettingsModelCaption, modelName))
                .font(.system(size: 11))
                .foregroundColor(color(.textSecondary))
        }
    }

    @ViewBuilder
    private var action: some View {
        switch state {
        case .notInstalled:
            Button(UserText.localModelSettingsInstall, action: install)
                .accessibilityIdentifier("Preferences.AIChat.downloadableModel.install")
        case .downloading:
            Button(action: cancel) {
                Image(nsImage: DesignSystemImages.Glyphs.Size20.closeSolid)
                    .foregroundColor(color(.iconsTertiary))
            }
            .buttonStyle(.plain)
            .accessibilityLabel(UserText.localModelSettingsCancelDownload)
            .accessibilityIdentifier("Preferences.AIChat.downloadableModel.cancel")
        case .installed:
            Button(UserText.localModelSettingsUninstall, action: uninstall)
                .accessibilityIdentifier("Preferences.AIChat.downloadableModel.uninstall")
        case .failed:
            Button(UserText.localModelSettingsTryAgain, action: install)
                .accessibilityIdentifier("Preferences.AIChat.downloadableModel.tryAgain")
        }
    }

    private static func formatted(_ bytes: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
    }

    private func color(_ color: DesignSystemColor) -> Color {
        Color(designSystemColor: color, palette: themeManager.designColorPalette)
    }
}

extension DownloadableLocalModelRow {
    init(model: AIChatPreferences, state: AIChatLocalModelInstallState) {
        self.init(modelName: model.localModelName,
                  totalBytes: model.downloadableModelBytes,
                  state: state,
                  install: model.installDownloadableModel,
                  cancel: model.cancelDownloadableModelInstall,
                  uninstall: model.uninstallDownloadableModel)
    }
}

extension View {
    func localModelCard(palette: ColorPalette) -> some View {
        self
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
            .background(RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(Color(designSystemColor: .surfaceSecondary, palette: palette)))
            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous)
                .stroke(Color(designSystemColor: .containerBorderPrimary, palette: palette), lineWidth: 1))
    }
}

extension SearchAssistFrequency {
    var displayName: String {
        switch self {
        case .never: return UserText.searchAssistNever
        case .onDemand: return UserText.searchAssistOnDemand
        case .sometimes: return UserText.searchAssistSometimes
        case .often: return UserText.searchAssistOften
        }
    }
}

// On/Off picker option for Hide AI-Generated Images (`on` = hidden).
enum HideAIImagesOption: String, CaseIterable, Hashable {
    case on
    case off

    init(hidden: Bool) {
        self = hidden ? .on : .off
    }

    var hidden: Bool {
        self == .on
    }

    var displayName: String {
        switch self {
        case .on: return UserText.hideAIGeneratedImagesOn
        case .off: return UserText.hideAIGeneratedImagesOff
        }
    }
}
