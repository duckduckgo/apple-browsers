//
//  SettingsAIFeaturesView.swift
//  DuckDuckGo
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

import SwiftUI
import DesignResourcesKit
import AppStatistics
import AppTelemetry
import DesignResourcesKitIcons
import BrowserServicesKit
import Common
import FoundationExtensions
import Networking
import AIChat
import SERPSettings
import PixelKit

struct SettingsAIFeaturesView: View {
    @EnvironmentObject var viewModel: SettingsViewModel

    var body: some View {
        List {
            header

            SettingsAINativeFeaturesView()
        }
        .safeAreaInset(edge: .bottom) {
            if UIDevice.current.userInterfaceIdiom == .pad {
                Color.clear.frame(height: 8)
            }
        }
        .applySettingsListModifiers(title: UserText.settingsAiFeatures,
                                    displayMode: .inline,
                                    viewModel: viewModel)
        .navigationBarBackButtonHidden(viewModel.openedFromSERPSettingsButton)
        .navigationBarItems(trailing: viewModel.openedFromSERPSettingsButton ?
            AnyView(Button(UserText.navigationTitleDone) {
                viewModel.onRequestDismissSettings?()
            }.foregroundColor(Color(designSystemColor: .textPrimary))) : AnyView(EmptyView()))
        .onAppear {
            viewModel.localModelAccessSettingsViewModel?.refresh()
            PixelKit.fire(Pixel.Event.aiChatSettingsDisplayed,
                          frequency: .dailyAndCount,
                          options: .parameters(viewModel.featureDiscovery.addToParams([:], forFeature: .aiChat)))
        }
        .accessibilityIdentifier("Settings.AIFeatures.List")
    }

    private var header: some View {
        VStack(alignment: .center) {
            Image(.settingAIFeaturesHero)
                .padding(.top, -20)

            Text(UserText.settingsAiFeatures)
                .daxTitle3()

            VStack(spacing: 0) {
                Text(.init(UserText.aiFeaturesDescription))
                    .daxBodyRegular()
                    .multilineTextAlignment(.center)
                    .foregroundColor(Color(designSystemColor: .textSecondary))
                Button {
                    viewModel.launchAIFeaturesLearnMore()
                } label: {
                    Text(UserText.aiFeaturesLearnMore)
                        .daxBodyRegular()
                        .foregroundColor(Color(designSystemColor: .accentTextPrimary))
                }
                .buttonStyle(.plain)
            }
            .padding(.top, 12)
        }
        .frame(maxWidth: .infinity)
        .listRowBackground(Color.clear)
    }
}

// MARK: - Native controls layout

private struct SettingsAINativeFeaturesView: AIFeaturesSettingsRowProviding {
    @EnvironmentObject var viewModel: SettingsViewModel

    var body: some View {
        // The 3 main AI settings grouped at the top.
        Section {
            duckAIEnableToggleRow

            SettingsPickerCellView(
                label: UserText.settingsAiFeaturesSearchAssistTitle,
                subtitle: UserText.settingsAiFeaturesSearchAssistSubtitle,
                image: Image(uiImage: DesignSystemImages.Glyphs.Size24.assist),
                options: SearchAssistFrequency.allCases.map { Optional($0) },
                selectedOption: viewModel.searchAssistFrequencyBinding
            )
            .accessibilityIdentifier("Settings.AIFeatures.SearchAssistPicker")

            SettingsPickerCellView(
                label: UserText.settingsAiFeaturesHideAIGeneratedImages,
                subtitle: UserText.settingsAiFeaturesHideAIGeneratedImagesSubtitle,
                renderSubtitleAsMarkdown: true,
                image: Image(uiImage: DesignSystemImages.Glyphs.Size24.imageAIHide),
                options: HideAIImagesOption.allCases.map { Optional($0) },
                selectedOption: viewModel.hideAIImagesBinding
            )
            .accessibilityIdentifier("Settings.AIFeatures.HideAIGeneratedImagesPicker")
        }

        // Grouped "Duck.ai" section with the Duck.ai-specific settings.
        if viewModel.isAiChatEnabledBinding.wrappedValue {
            Section {
                duckAISearchInputRows
                autoSendContentRow
                keyboardAnimationRow
                manageShortcutsRow
                if let service = viewModel.browserToolsService, !service.catalog.enabledTools.isEmpty {
                    NavigationLink(destination: SettingsBrowserAccessView(service: service, aiChatSettings: viewModel.aiChatSettings)) {
                        SettingsCellView(label: UserText.settingsBrowserAccessTitle)
                    }
                    .accessibilityIdentifier("Settings.AIFeatures.BrowserAccess")
                }
                duckAISettingsRow
            } header: {
                Text(UserText.settingsDuckAiSectionHeader)
            }
            .listRowBackground(Color(designSystemColor: .surfaceTertiary))

            if let localModelAccess = viewModel.localModelAccessSettingsViewModel {
                LocalModelAccessSettingsSection(model: localModelAccess,
                                                isPad: UIDevice.current.userInterfaceIdiom == .pad)
            }
        }

        // Always shown: the button disables all AI while any is on, then greys out
        // once everything is disabled, with the footer reinforcing the no-AI state.
        Section {
            Button {
                viewModel.disableAllAI()
            } label: {
                Text(UserText.settingsAiFeaturesDisableAIFeatures)
                    .daxBodyRegular()
                    .foregroundColor(Color(designSystemColor: .accentPrimary))
                    .opacity(viewModel.isAllAIDisabled ? 0.4 : 1)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .buttonStyle(.plain)
            .disabled(viewModel.isAllAIDisabled)
            .accessibilityIdentifier("Settings.AIFeatures.DisableAllAIOptions")
        } footer: {
            Text(viewModel.isAllAIDisabled ? UserText.settingsAiFeaturesDisableAllFooterDisabled : UserText.settingsAiFeaturesDisableAllFooter)
        }
        .listRowBackground(Color(designSystemColor: .surfaceTertiary))
    }
}

// MARK: - Shared rows

/// Rows shared between the native-controls and legacy AI Features layouts.
private protocol AIFeaturesSettingsRowProviding: View {
    var viewModel: SettingsViewModel { get }
}

private extension AIFeaturesSettingsRowProviding {

    @ViewBuilder
    var duckAIEnableToggleRow: some View {
        SettingsCellView(label: UserText.settingsEnableAiChat,
                         subtitle: UserText.settingsEnableAiChatSubtitle,
                         image: Image(uiImage: DesignSystemImages.Glyphs.Size24.aiChat),
                         accessory: .toggle(isOn: viewModel.isAiChatEnabledBinding),
                         accessoryAccessibilityIdentifier: "Settings.AIFeatures.EnableToggle")
    }

    @ViewBuilder
    var duckAISearchInputRows: some View {
        let pickerRow = HStack {
            SettingsAIExperimentalPickerView(isDuckAISelected: viewModel.aiChatSearchInputEnabledBinding)
                .padding(.vertical, 8)
        }
        .frame(maxWidth: .infinity, alignment: .center)

        // Custom row: keep its separator full-width like the standard cells above/below (iOS 16+).
        if #available(iOS 16.0, *) {
            pickerRow.alignmentGuide(.listRowSeparatorLeading) { _ in 0 }
        } else {
            pickerRow
        }

        if viewModel.aiChatSearchInputEnabledBinding.wrappedValue,
           viewModel.isDefaultOmnibarModeEnabled {
            SettingsPickerCellView(
                label: UserText.settingsDefaultOmnibarModeHeader,
                subtitle: UserText.settingsDefaultOmnibarModeFooter,
                options: DefaultOmnibarMode.allCases.map { Optional($0) },
                selectedOption: viewModel.defaultOmnibarModeBinding
            )
            .transition(.opacity.combined(with: .move(edge: .top)))
            .accessibilityIdentifier("Settings.AIFeatures.TogglePosition")
        }
    }

    @ViewBuilder
    var autoSendContentRow: some View {
        if viewModel.experimentalAIChatManager.isContextualDuckAIModeEnabled {
            SettingsCellView(label: UserText.settingsAutomaticPageContextTitle,
                             subtitle: UserText.settingsAutomaticPageContextSubtitle,
                             accessory: .toggle(isOn: viewModel.isAutomaticContextAttachmentEnabled),
                             accessoryAccessibilityIdentifier: "Settings.AIFeatures.AutomaticPageContextToggle")
        }
    }

    @ViewBuilder
    var keyboardAnimationRow: some View {
        if viewModel.isKeyboardAnimationSettingVisible {
            SettingsCellView(label: UserText.settingsKeyboardAnimationTitle,
                             subtitle: UserText.settingsKeyboardAnimationSubtitle,
                             accessory: .toggle(isOn: viewModel.isKeyboardAnimationEnabledBinding),
                             accessoryAccessibilityIdentifier: "Settings.AIFeatures.KeyboardAnimationToggle")
        }
    }

    @ViewBuilder
    var manageShortcutsRow: some View {
        NavigationLink(destination: SettingsAIChatShortcutsView().environmentObject(viewModel)) {
            SettingsCellView(label: UserText.settingsManageAIChatShortcuts)
        }
        .accessibilityIdentifier("Settings.AIFeatures.ManageShortcuts")
    }

    @ViewBuilder
    var duckAISettingsRow: some View {
        SettingsCellView(label: UserText.settingsDuckAISettings,
                         image: Image(uiImage: DesignSystemImages.Glyphs.Size24.settingsAiChat),
                         action: { viewModel.openDuckAIChat() },
                         accessory: .custom(AnyView(
                            Image(uiImage: DesignSystemImages.Glyphs.Size24.openInSmall)
                                .foregroundColor(Color(designSystemColor: .iconsSecondary))
                         )),
                         isButton: true)
        .accessibilityIdentifier("Settings.AIFeatures.DuckAISettings")
    }
}

extension DefaultOmnibarMode: @retroactive CustomStringConvertible {
    public var description: String {
        switch self {
        case .search: return UserText.settingsDefaultOmnibarModeSearch
        case .duckAI: return UserText.settingsDefaultOmnibarModeDuckAI
        case .lastUsed: return UserText.settingsDefaultOmnibarModeLastUsed
        }
    }
}

extension SearchAssistFrequency: @retroactive CustomStringConvertible {
    public var description: String {
        switch self {
        case .never: return UserText.settingsAiFeaturesSearchAssistNever
        case .onDemand: return UserText.settingsAiFeaturesSearchAssistOnDemand
        case .sometimes: return UserText.settingsAiFeaturesSearchAssistSometimes
        case .often: return UserText.settingsAiFeaturesSearchAssistOften
        }
    }
}

/// On/Off picker option for the Hide AI-Generated Images setting, mapping to the
/// `hideAIGeneratedImages` Bool accessor (`on` = hidden).
enum HideAIImagesOption: String, CaseIterable, Hashable, CustomStringConvertible {
    case on
    case off

    init(hidden: Bool) {
        self = hidden ? .on : .off
    }

    var hidden: Bool {
        self == .on
    }

    var description: String {
        switch self {
        case .on: return UserText.settingsAiFeaturesHideAIGeneratedImagesOn
        case .off: return UserText.settingsAiFeaturesHideAIGeneratedImagesOff
        }
    }
}
