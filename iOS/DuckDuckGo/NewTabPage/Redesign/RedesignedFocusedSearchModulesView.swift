//
//  RedesignedFocusedSearchModulesView.swift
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

import DesignResourcesKit
import SwiftUI
import UIComponents

struct RedesignedFocusedSearchModulesView: View {
    /// Set when no live page sits behind the editor (a loaded web page), so this view draws the modules itself.
    var embeddedModules: EmbeddedModules?
    var recentChats: SuggestionsListViewModel?
    /// Duck.ai's welcome, shown above a bottom input card.
    var duckAIWelcome: DuckAIWelcome?
    var escapeHatch: EscapeHatchModel?
    /// Whether the escape hatch shows here. It stays laid out while hidden, so a mode switch never animates it in.
    var showsEscapeHatch = true
    var syncPromo: AnyView?
    var isAddressBarAtBottom = false
    /// The input card sits at the bottom, so the hatch sits right above it instead of leading the content.
    var placesEscapeHatchAboveInput = false
    /// Hidden while the input card glides across the hatch's place.
    var isEscapeHatchHeld = false
    var inputBottomClearance: CGFloat = 0
    var contentTopInset: CGFloat = 0
    var usesScrollableEscapeHatch = true
    var onEscapeHatchGeometryChange: ((EmbeddedEscapeHatchGeometry?) -> Void)?

    var body: some View {
        GeometryReader { geometry in
            ScrollView {
                VStack(spacing: 0) {
                    if let escapeHatch, !placesEscapeHatchAboveInput {
                        escapeHatchView(escapeHatch)
                            .padding(.top, RedesignedNewTabPageModulesView.Metrics.moduleGap)
                            .transition(.identity)
                    }
                    if let embeddedModules {
                        RedesignedNewTabPageModulesView(favoritesModel: embeddedModules.favoritesModel)
                            .fixedSize(horizontal: false, vertical: true)
                            .frame(height: embeddedModules.isVisible ? nil : 0)
                            .opacity(embeddedModules.isVisible ? 1 : 0)
                            .allowsHitTesting(embeddedModules.isVisible)
                            .accessibilityHidden(!embeddedModules.isVisible)
                    }
                    if let recentChats {
                        VStack(spacing: FocusedChromeView.Metrics.bottomInset) {
                            if let syncPromo {
                                syncPromo
                            }
                            LegacyRecentChatsView(viewModel: recentChats, isAddressBarAtBottom: isAddressBarAtBottom, usesCardSurface: true)
                        }
                        .padding(.horizontal, 16)
                        .padding(.top, FocusedChromeView.Metrics.bottomInset)
                    }
                    if let embeddedModules, let messagesModel = embeddedModules.messagesModel {
                        RedesignedNewTabPageMessagesView(messagesModel: messagesModel)
                            .frame(height: embeddedModules.isVisible ? nil : 0)
                            .opacity(embeddedModules.isVisible ? 1 : 0)
                            .allowsHitTesting(embeddedModules.isVisible)
                            .accessibilityHidden(!embeddedModules.isVisible)
                    }
                }
                .padding(.bottom, RedesignedNewTabPageModulesView.Metrics.moduleGap)
                .animation(nil, value: embeddedModules?.isVisible)
                .animation(nil, value: showsEscapeHatch)
                .animation(nil, value: recentChats != nil)
                .animation(nil, value: placesEscapeHatchAboveInput)
                .modifier(FocusedContentGeometryGroup(isEnabled: usesScrollableEscapeHatch))
                .modifier(FocusedContentTopInset(topInset: contentTopInset,
                                                 fixedTopInset: fixedContentTopInset,
                                                 onEscapeHatchGeometryChange: onEscapeHatchGeometryChange))
                .padding(.leading, geometry.safeAreaInsets.leading)
                .padding(.trailing, geometry.safeAreaInsets.trailing)
            }
            .coordinateSpace(name: EmbeddedEscapeHatchGeometryReader.scrollSpace)
            // Clip at the page edges, not the landscape safe-area edges. The content keeps
            // its safe-area alignment while the message shadows can extend into the margins.
            .ignoresSafeArea(.container, edges: .horizontal)
            .modifier(FocusedContentVerticalBounce(isEnabled: usesScrollableEscapeHatch))
            .scrollDismissesKeyboardIfAvailable()
        }
        // The reader spans the whole area above the input; the scroll view only spans its content.
        .overlay(alignment: .bottom) {
            if let duckAIWelcome {
                welcomeAboveInput(duckAIWelcome)
            } else if let escapeHatch, placesEscapeHatchAboveInput {
                escapeHatchAboveInput(escapeHatch)
            }
        }
    }

    /// Placed from the host's bottom edge, so it lands with the card instead of riding the safe area's animation.
    private func escapeHatchAboveInput(_ escapeHatch: EscapeHatchModel) -> some View {
        escapeHatchView(escapeHatch)
            .padding(.bottom, inputBottomClearance + Metrics.escapeHatchGapAboveInput)
            .frame(maxHeight: .infinity, alignment: .bottom)
            .ignoresSafeArea(.container, edges: .bottom)
            .transition(.identity)
    }

    /// The welcome's top clearance lives inside its scroll content, so a tight space above the hatch scrolls the welcome
    /// instead of overflowing the stack and pushing it up.
    private func welcomeAboveInput(_ duckAIWelcome: DuckAIWelcome) -> some View {
        VStack(spacing: 0) {
            DuckAIWelcomeView(recentChats: duckAIWelcome.recentChats,
                              isAddressBarAtBottom: isAddressBarAtBottom,
                              topInset: Metrics.welcomeTopClearance)
            if let escapeHatch, placesEscapeHatchAboveInput {
                escapeHatchView(escapeHatch)
                    .transition(.identity)
            }
        }
        .padding(.bottom, inputBottomClearance + Metrics.escapeHatchGapAboveInput)
        .ignoresSafeArea(.container, edges: .bottom)
    }

    private func escapeHatchView(_ escapeHatch: EscapeHatchModel) -> some View {
        RedesignedEscapeHatchView(model: escapeHatch)
            // Only the hatch leading the content reports its place, so the logo keeps clear of it.
            .if(!placesEscapeHatchAboveInput) { $0.modifier(EmbeddedEscapeHatchGeometryReader()) }
            .frame(maxWidth: .infinity)
            .padding(.horizontal, 16)
            .opacity(showsEscapeHatch && !isEscapeHatchHeld ? 1 : 0)
            .allowsHitTesting(showsEscapeHatch)
            .accessibilityHidden(!showsEscapeHatch)
            .modifier(RedesignedEscapeHatchVisibility(model: escapeHatch))
    }

    /// Lines the first module up with where the page draws it in Search mode.
    private var fixedContentTopInset: CGFloat {
        // With the address bar at the bottom, content anchors to the top of the screen, below the page's own margin.
        // With it at the top, the first module's gap absorbs the space the container already leaves below the input.
        isAddressBarAtBottom ? NewTabPageFocusedPose.bottomInputModulesTopMargin : -Metrics.topBarInputBottomMargin
    }

    private enum Metrics {
        /// The UTI card's 8pt bottom margin plus the container's 4pt top bar clearance.
        static let topBarInputBottomMargin: CGFloat = 12
        static let escapeHatchGapAboveInput: CGFloat = 8
        /// Puts the welcome where the design places it below the status bar.
        static let welcomeTopClearance: CGFloat = 70
    }
}

extension RedesignedFocusedSearchModulesView {

    struct DuckAIWelcome {
        let recentChats: SuggestionsListViewModel?
    }

    /// The favorites and messages drawn inside the focused layer.
    struct EmbeddedModules {
        let favoritesModel: FavoritesViewModel?
        let messagesModel: NewTabPageMessagesModel?
        let isVisible: Bool
    }
}
