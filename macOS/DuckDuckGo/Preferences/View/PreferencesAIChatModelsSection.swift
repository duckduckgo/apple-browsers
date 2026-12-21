//
//  PreferencesAIChatModelsSection.swift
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

import DesignResourcesKit
import DesignResourcesKitIcons
import PreferencesUI_macOS
import SwiftUI
import SwiftUIExtensions

struct AIChatModelsSection: View {
    @ObservedObject var model: AIChatPreferences
    @ObservedObject var settings: DuckAiSettingsModel
    @StateObject private var cloudModel = DuckAiDefaultCloudModel()

    var body: some View {
        PreferencePaneSection(UserText.aiChatModelsSectionTitle) {
            if settings.isAvailable {
                ApproximateLocationRow(isOn: Binding(get: { settings.isApproximateLocationOn },
                                                     set: settings.setApproximateLocationOn),
                                       learnMore: model.openApproximateLocationLearnMore)
                if let menu = cloudModel.menu, let selectedModelId = cloudModel.selectedModelId {
                    DefaultCloudModelRow(menu: menu,
                                         selection: Binding(get: { selectedModelId }, set: cloudModel.select))
                }
            }
            if model.shouldShowLocalModelAccess {
                if let installState = model.downloadableModelState {
                    DownloadableLocalModelRow(model: model, state: installState)
                } else {
                    SystemAIBox(isOn: model.isLocalModelOn,
                                connect: { await model.turnOnLocalModel() },
                                disconnect: model.turnOffLocalModel,
                                learnMore: model.openLocalModelLearnMore)
                }
            }
        }
        .task {
            await cloudModel.refresh()
        }
    }
}

private struct DefaultCloudModelRow: View {

    let menu: DuckAiCloudModelMenu
    let selection: Binding<String>

    var body: some View {
        HStack(alignment: .top) {
            VStack(alignment: .leading, spacing: 2) {
                Text(UserText.aiChatDefaultCloudModel)
                    .fontWeight(.semibold)
                TextMenuItemCaption(UserText.aiChatDefaultCloudModelCaption)
            }
            Spacer()
            // SwiftUI's menu Picker ignores disabled items on macOS; NSPopUpButton honors them.
            NSPopUpButtonView(selection: selection) {
                let button = NSPopUpButton()
                button.autoenablesItems = false
                for (index, group) in menu.groups.enumerated() {
                    if index > 0 {
                        button.menu?.addItem(.separator())
                    }
                    for item in group {
                        let menuItem = NSMenuItem(title: item.name, action: nil, keyEquivalent: "")
                        menuItem.representedObject = item.id
                        menuItem.isEnabled = item.isEnabled
                        button.menu?.addItem(menuItem)
                    }
                }
                return button
            }
            .id(menu)
            .fixedSize()
            .accessibilityIdentifier("Preferences.AIChat.defaultCloudModelPicker")
        }
    }
}

private struct ApproximateLocationRow: View {

    @ObservedObject private var themeManager: ThemeManager = NSApp.delegateTyped.themeManager
    let isOn: Binding<Bool>
    let learnMore: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ToggleMenuItem(UserText.aiChatApproximateLocation, isOn: isOn)
                .accessibilityIdentifier("Preferences.AIChat.approximateLocationToggle")
            caption
                .padding(.leading, 20)
        }
    }

    private var caption: some View {
        var link = AttributedString(UserText.learnMore)
        link.link = URL.aiChatApproximateLocationLearnMore
        return Text(AttributedString(UserText.aiChatApproximateLocationCaption + " ") + link)
            .foregroundColor(Color(.greyText))
            .tint(Color.rebrandableLink(palette: themeManager.designColorPalette))
            .fixedSize(horizontal: false, vertical: true)
            .environment(\.openURL, OpenURLAction { _ in
                learnMore()
                return .handled
            })
            .accessibilityIdentifier("Preferences.AIChat.approximateLocationLearnMore")
    }
}

private struct SystemAIBox: View {

    private enum ConnectionState {
        case idle
        case connecting
        case connected
    }

    @ObservedObject private var themeManager: ThemeManager = NSApp.delegateTyped.themeManager
    let isOn: Bool
    let connect: () async -> Void
    let disconnect: () -> Void
    let learnMore: () -> Void

    // Connecting waits on a confirmation alert, so it lasts only as long as that call.
    @State private var isConnecting = false

    private var state: ConnectionState {
        if isOn { return .connected }
        return isConnecting ? .connecting : .idle
    }

    var body: some View {
        HStack(spacing: 12) {
            icon
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(UserText.localModelSettingsSystemAITitle)
                        .font(.system(size: 13))
                        .foregroundColor(color(.textPrimary))
                    stateMark
                }
                caption
            }
            Spacer(minLength: 16)
            button
        }
        .localModelCard(palette: themeManager.designColorPalette)
    }

    @ViewBuilder
    private var icon: some View {
        if state == .connecting {
            Image(nsImage: DesignSystemImages.Glyphs.Size16.platformMacOS)
                .foregroundColor(color(.textSecondary))
        } else {
            Image(nsImage: DesignSystemImages.Color.Size24.platformMacOS)
                .resizable()
                .frame(width: 16, height: 16)
        }
    }

    @ViewBuilder
    private var stateMark: some View {
        switch state {
        case .idle:
            EmptyView()
        case .connecting:
            Image(nsImage: DesignSystemImages.Glyphs.Size16.checkCircle)
                .foregroundColor(color(.textSecondary))
        case .connected:
            Image(nsImage: DesignSystemImages.Glyphs.Size16.checkSolid)
                .foregroundColor(color(.statusGreen))
        }
    }

    private var caption: some View {
        var link = AttributedString(UserText.learnMore)
        link.link = URL.aiChatHelpPages
        return Text(AttributedString(UserText.localModelSettingsSystemAICaption + " ") + link)
            .font(.system(size: 11))
            .foregroundColor(color(.textSecondary))
            .tint(Color.rebrandableLink(palette: themeManager.designColorPalette))
            .fixedSize(horizontal: false, vertical: true)
            .environment(\.openURL, OpenURLAction { _ in
                learnMore()
                return .handled
            })
            .accessibilityIdentifier("Preferences.AIChat.systemAILearnMore")
    }

    @ViewBuilder
    private var button: some View {
        switch state {
        case .idle, .connecting:
            Button(UserText.localModelConnect) {
                isConnecting = true
                Task {
                    await connect()
                    isConnecting = false
                }
            }
            .disabled(state == .connecting)
            .accessibilityIdentifier("Preferences.AIChat.localModelAccessButton")
        case .connected:
            Button(UserText.localModelDisconnect, action: disconnect)
                .accessibilityIdentifier("Preferences.AIChat.localModelAccessButton")
        }
    }

    private func color(_ color: DesignSystemColor) -> Color {
        Color(designSystemColor: color, palette: themeManager.designColorPalette)
    }
}
