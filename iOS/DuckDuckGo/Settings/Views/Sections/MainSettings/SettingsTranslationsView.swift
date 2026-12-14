//
//  SettingsTranslationsView.swift
//  DuckDuckGo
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

import SwiftUI
import DesignResourcesKit
import DesignResourcesKitIcons

struct SettingsTranslationsView: View {

    @EnvironmentObject var settingsViewModel: SettingsViewModel
    @ObservedObject var viewModel: TranslationSettingsViewModel

    var body: some View {
        List {
            if !viewModel.isEditing {
                let description = SettingsDescription(image: DesignSystemImages.Color.Size96.translate,
                                                      title: UserText.settingsTranslations,
                                                      status: nil,
                                                      explanation: UserText.settingsTranslationsDescription)
                SettingsDescriptionView(content: description)

                Section {
                    SettingsCellView(label: UserText.settingsTranslationsAskToTranslate,
                                     accessory: .toggle(isOn: $viewModel.askToTranslatePages))
                } footer: {
                    Text(UserText.settingsTranslationsAskToTranslateFooter)
                }
            }

            Section {
                if viewModel.packs.isEmpty {
                    Text(UserText.settingsTranslationsNoLanguagePacks)
                        .daxBodyRegular()
                        .foregroundColor(Color(designSystemColor: .textSecondary))
                        .multilineTextAlignment(.center)
                        .frame(maxWidth: .infinity)
                } else {
                    ForEach(viewModel.packs) { pack in
                        SettingsCellView(label: pack.name, accessory: .rightDetail(pack.size))
                            // Icon only, like the Bookmarks list; replaces the labelled swipe action .onDelete adds.
                            .swipeActions(edge: .trailing, allowsFullSwipe: true) {
                                Button(role: .destructive) {
                                    viewModel.delete(pack)
                                } label: {
                                    Image(uiImage: DesignSystemImages.Glyphs.Size24.trash)
                                }
                                .accessibilityLabel(UserText.actionDelete)
                            }
                    }
                    // The red delete controls in Edit mode.
                    .onDelete { offsets in
                        offsets.map { viewModel.packs[$0] }.forEach(viewModel.delete)
                    }
                }
            } header: {
                Text(UserText.settingsTranslationsLanguagePacks)
            }
        }
        .applySettingsListModifiers(title: UserText.settingsTranslations,
                                    displayMode: .inline,
                                    viewModel: settingsViewModel)
        .background(Color(designSystemColor: .background))
        .environment(\.editMode, .constant(viewModel.isEditing ? .active : .inactive))
        .toolbar {
            ToolbarItem(placement: .navigationBarTrailing) {
                if !viewModel.packs.isEmpty {
                    Button(viewModel.isEditing ? UserText.navigationTitleDone : UserText.navigationTitleEdit) {
                        viewModel.isEditing.toggle()
                    }
                }
            }
        }
        .onAppear {
            viewModel.reload()
        }
        .onDisappear {
            viewModel.isEditing = false
        }
    }
}
