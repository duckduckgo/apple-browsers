//
//  UnifiedSuggestionsView.swift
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
import UIComponents
import UIKit

/// The single unified suggestions surface for both Search and Duck.ai. Switches on the
/// resolver's content state: list rows / favorites / logo. One view, model decides the rest.
struct UnifiedSuggestionsView: View {

    @ObservedObject var viewModel: UnifiedSuggestionsViewModel
    let isAddressBarAtBottom: Bool
    var placesEscapeHatchAboveInput = false
    let favoritesPresentation: FocusedFavoritesPresentation
    var usesScrollableEscapeHatch = true
    var usesRedesignedNewTabPageLayout = false
    var showsRedesignedSearchModules = false
    var embedsRedesignedModules = false
    var mode: TextEntryMode = .search
    var escapeHatch: EscapeHatchModel?
    var syncPromo: AnyView?

    var body: some View {
        ZStack(alignment: .bottom) {
            if usesScrollableEscapeHatch {
                logoLayer
            }
            contentArea
            if !usesScrollableEscapeHatch {
                logoLayer
            }
            fireLayer
        }
        // UIKit already bounds this host with its keyboard layout guide. Keep container
        // safe areas and the input-bar inset, without a second SwiftUI keyboard adjustment.
        .ignoresSafeArea(.keyboard, edges: .bottom)
    }

    /// On a fire tab every non-typing state is the full fire screen — favorites/recents/logo never show
    /// there (matching the legacy behaviour, where the opaque fire screen covered them). Only the typing
    /// suggestion list shows; otherwise this opaque layer covers the content beneath. Always shown on a
    /// fire tab (incl. landscape) — suppressing it would expose the favorites/recents the resolver still
    /// produces underneath.
    @ViewBuilder
    private var fireLayer: some View {
        if viewModel.isFireTab {
            let showsFire = !isTypingList
            FireModeEmptyStateView(type: .tab, contentTopInset: viewModel.contentTopInset)
                // Like the other focused content, dragging the Fire screen dismisses the keyboard.
                .scrollDismissesKeyboardIfAvailable()
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(Color(designSystemColor: .background))
                .opacity(showsFire ? 1 : 0)
                .allowsHitTesting(showsFire)
        }
    }

    /// The page draws its own escape hatch while it shows the search modules.
    private var showsFocusedLayerEscapeHatch: Bool { !showsRedesignedSearchModules || embedsRedesignedModules }

    private var embeddedModules: RedesignedFocusedSearchModulesView.EmbeddedModules? {
        guard embedsRedesignedModules else { return nil }
        return .init(favoritesModel: favoritesPresentation.viewController?.favoritesModel,
                     messagesModel: favoritesPresentation.viewController?.messagesModel,
                     isVisible: showsRedesignedSearchModules)
    }

    /// The welcome stands in for the page, so it carries the page's messages; favorites give way to it.
    private var welcomeMessages: NewTabPageMessagesModel? {
        viewModel.content.isDuckAIWelcome ? favoritesPresentation.viewController?.messagesModel : nil
    }

    private var showsRecentChatsList: Bool {
        usesScrollableEscapeHatch && mode == .aiChat && !viewModel.content.isDuckAIWelcome
    }

    /// The active typing states (the search / duck.ai suggestion lists); recents and empty states aren't.
    private var isTypingList: Bool {
        if case .list(let kind) = viewModel.content { return kind == .search || kind == .duckAI }
        return false
    }

    private var contentArea: some View {
        // The list stays mounted in every state so SwiftUI never recreates it (a fresh `List`
        // flashes its default background before `.scrollContentBackground(.hidden)` applies).
        // Favorites renders on top; the list is hidden + non-interactive beneath it.
        ZStack {
            listLayer
            if usesRedesignedNewTabPageLayout {
                RedesignedFocusedSearchModulesView(embeddedModules: embeddedModules,
                                                   recentChats: showsRecentChatsList ? viewModel.listViewModel(for: .recents) : nil,
                                                   showsDuckAIWelcome: viewModel.content.isDuckAIWelcome,
                                                   welcomeMessages: welcomeMessages,
                                                   escapeHatch: escapeHatch,
                                                   showsEscapeHatch: showsFocusedLayerEscapeHatch,
                                                   syncPromo: syncPromo,
                                                   isAddressBarAtBottom: isAddressBarAtBottom,
                                                   placesEscapeHatchAboveInput: placesEscapeHatchAboveInput,
                                                   isEscapeHatchHeld: viewModel.isEscapeHatchHeld,
                                                   inputBottomClearance: viewModel.inputBottomClearance,
                                                   topBarBottomInWindow: viewModel.topBarBottomInWindow,
                                                   cardRide: viewModel.cardRide,
                                                   contentTopInset: viewModel.contentTopInset,
                                                   usesScrollableEscapeHatch: usesScrollableEscapeHatch,
                                                   // The hidden hatch has no logo to place, so it reports no geometry.
                                                   onEscapeHatchGeometryChange: { [showsFocusedLayerEscapeHatch] geometry in
                                                       viewModel.setEmbeddedEscapeHatchGeometry(showsFocusedLayerEscapeHatch ? geometry : nil)
                                                   })
                    .background(usesScrollableEscapeHatch || usesRedesignedNewTabPageLayout ? Color.clear : Color(designSystemColor: .background))
                    // Keep expansion and scroll state while typing or switching modes. Only one
                    // favorites hierarchy is mounted for the selected layout.
                    .opacity(showsEmbeddedContent ? 1 : 0)
                    .animation(favoritesAnimation, value: showsEmbeddedContent)
                    .allowsHitTesting(showsEmbeddedContent)
                    .accessibilityHidden(!showsEmbeddedContent)
                    .transition(.identity)
                    .modifier(FocusedContentDismissFade(isFadingOut: viewModel.isFadingOut))
            } else {
                SuggestionsFavoritesView(presentation: favoritesPresentation,
                                         isVisible: showsEmbeddedContent && (usesScrollableEscapeHatch || !isWaitingForLeavingLogo),
                                         visibilityAnimation: favoritesAnimation)
                    .if(usesScrollableEscapeHatch) {
                        $0.ignoresSafeArea(.container, edges: .bottom)
                    }
                    .transition(.identity)
                    .modifier(FocusedContentDismissFade(isFadingOut: usesScrollableEscapeHatch && viewModel.isFadingOut))
                legacyLayoutWelcome
            }
        }
    }

    /// The legacy page lays its sections from the top, so over it the welcome stacks them above the card itself.
    private var legacyLayoutWelcome: some View {
        let isVisible = viewModel.content.isDuckAIWelcome && !viewModel.isFireTab
        return DuckAIWelcomeStackView(syncPromo: syncPromo,
                                      messagesModel: welcomeMessages,
                                      escapeHatch: placesEscapeHatchAboveInput ? escapeHatch : nil,
                                      isEscapeHatchHeld: viewModel.isEscapeHatchHeld,
                                      inputBottomClearance: viewModel.inputBottomClearance,
                                      topBarBottomInWindow: viewModel.topBarBottomInWindow,
                                      cardRide: viewModel.cardRide)
            .opacity(isVisible ? 1 : 0)
            .allowsHitTesting(isVisible)
            .accessibilityHidden(!isVisible)
            .transition(.identity)
            .modifier(FocusedContentDismissFade(isFadingOut: viewModel.isFadingOut))
    }

    /// Favorites wait for a logo leaving on a mode switch to fade out; otherwise they show and hide at once,
    /// so they never linger over an incoming Duck.ai list.
    private var favoritesAnimation: Animation? {
        showsEmbeddedContent && fadesOutLeavingLogo ? FocusedContentFade.afterLogoFadeOut : nil
    }

    /// The New Tab Page swaps the logo and the incoming content at once.
    private var fadesOutLeavingLogo: Bool {
        viewModel.waitsForLogoFadeOut && !viewModel.isOverRedesignedNewTabPage
    }

    private var isWaitingForLeavingLogo: Bool {
        !viewModel.isOverRedesignedNewTabPage && viewModel.logoModeChange?.source != nil
            && (viewModel.isPreparingLogoModeChange || fadesOutLeavingLogo)
    }

    private var isShowingList: Bool {
        guard !showsEmbeddedContent, !isWaitingForLeavingLogo else { return false }
        if case .list = viewModel.content { return true }
        return false
    }

    /// The kind the mounted list is currently bound to; defaults to `.search` when idle so the
    /// list holds a stable (empty) view-model rather than being torn down.
    private var activeListKind: SuggestionsListSourceKind {
        if case .list(let kind) = viewModel.content { return kind }
        return .search
    }

    private var listLayer: some View {
        FocusedSuggestionsView(viewModel: viewModel.listViewModel(for: activeListKind),
                               isAddressBarAtBottom: isAddressBarAtBottom,
                               isVisible: isShowingList,
                               isFadingOut: viewModel.isFadingOut,
                               animatesAppearance: !usesScrollableEscapeHatch || usesRedesignedNewTabPageLayout,
                               usesCardSurface: usesRedesignedNewTabPageLayout)
            .if(usesScrollableEscapeHatch) {
                $0.safeAreaInset(edge: .top, spacing: 0) {
                    Color.clear.frame(height: viewModel.contentTopInset)
                }
            }
    }

    private var showsEmbeddedContent: Bool {
        UnifiedSuggestionsContentResolver.showsEmbeddedContent(
            usesScrollableEscapeHatch: usesScrollableEscapeHatch,
            usesRedesignedNewTabPageLayout: usesRedesignedNewTabPageLayout,
            showsRedesignedSearchModules: showsRedesignedSearchModules,
            isFireTab: viewModel.isFireTab,
            content: viewModel.content)
    }

    private var isShowingLogo: Bool {
        viewModel.isShowingLogo && !viewModel.isLogoRevealDeferred
    }

    /// The Dax↔Duck.ai empty-state logo, morphing via bound `logoProgress`. Pinned to the exact
    /// screen-relative anchor `NewTabPageDaxLogoView` uses, so the focused and NTP logos share one
    /// resting position+size — focus/defocus is a pixel-identical crossfade (no slide), and it's stable
    /// across Search↔Duck.ai toggles and the keyboard (screen-relative, not bar/keyboard-relative).
    private var logoLayer: some View {
        GeometryReader { proxy in
            let frame = proxy.frame(in: .global)
            let nativeViewport = viewModel.logoViewportFrame ?? viewModel.logoHostFrame
            let viewport = nativeViewport ?? frame
            let geometry = viewModel.logoLayout(in: viewport)
            let destinationShowsLogo = viewModel.isShowingLogo && (geometry.hatchLayout == nil || geometry.hatchLayout?.visibleFrame != nil)
            let source = viewModel.logoModeChange?.source
            let isPreparingLogo = !viewModel.isOverRedesignedNewTabPage && viewModel.isPreparingLogoModeChange && source != nil
            let isFadingLogo = viewModel.logoModeChange?.isFadingOut == true
            let retainedSource = !viewModel.isOverRedesignedNewTabPage && (isPreparingLogo || isFadingLogo || !destinationShowsLogo) ? source : nil
            let showsLogo = (isPreparingLogo || (viewModel.isShowingLogo && !isFadingLogo)) && !viewModel.isFireTab && !viewModel.isLandscape
                && !viewModel.isOverRedesignedNewTabPage
            let targetCenterY = retainedSource?.frame.midY ?? geometry.centerY
            let offsetY = targetCenterY - frame.midY
            let animation: Animation? = UIApplication.shared.applicationState == .active ? .easeInOut(duration: 0.2) : nil
            let hatchLayout = geometry.hatchLayout.map { layout in
                var layout = layout
                layout.retainedFrame = retainedSource?.frame
                layout.animatesVisibility = !viewModel.isOverRedesignedNewTabPage && retainedSource == nil
                return layout
            }
            let logo = FocusedDaxLogoView(progress: retainedSource?.progress ?? viewModel.logoModel.progress,
                                         morph: viewModel.logoModel.morphs,
                                         animationSpeed: viewModel.logoModel.morphSpeed,
                                         freezes: !isPreparingLogo && (retainedSource != nil || (hatchLayout != nil && hatchLayout?.visibleFrame == nil)))
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            let isLogoDisplayed = isShowingLogo && !viewModel.isFireTab && !viewModel.isLandscape && !viewModel.isFadingOut
            let backdropLogoFrame = retainedSource?.frame ?? (isLogoDisplayed ? hatchLayout?.visibleFrame : nil)
            Group {
                if let hatchLayout {
                    // A hidden logo moves straight to its target, so it appears at rest instead of sliding in.
                    logo.modifier(hatchLayout)
                        .animation(retainedSource != nil || viewModel.backdropLogoFrame == nil ? nil : animation, value: targetCenterY)
                        .offset(y: -frame.midY)
                        .animation(nil, value: frame.midY)
                } else if nativeViewport != nil {
                    // Animate real clearance changes; compensate transient host movement immediately.
                    logo.offset(y: targetCenterY)
                        .animation(retainedSource == nil ? animation : nil, value: targetCenterY)
                        .offset(y: -frame.midY)
                        .animation(nil, value: frame.midY)
                } else {
                    logo.offset(y: offsetY)
                        .animation(retainedSource == nil ? animation : nil, value: targetCenterY)
                }
            }
                // Showing is instant; logo→logo keeps it shown, so this never cuts a morph.
                // Suppressed on fire tabs (fire screen takes the slot) and in landscape (no room — matches
                // the unfocused NTP / legacy gate).
                .opacity(showsLogo ? 1 : 0)
                // A mode switch fades a logo that was on screen out before the incoming content appears.
                .animation(!showsLogo && fadesOutLeavingLogo ? FocusedContentFade.fadeOut : nil, value: showsLogo)
                // A logo held back for the keyboard fades in once it settles.
                .opacity(viewModel.isLogoRevealDeferred ? 0 : 1)
                .animation(viewModel.isOverRedesignedNewTabPage || viewModel.isLogoRevealDeferred || animation == nil ? nil : FocusedContentFade.fadeIn,
                           value: viewModel.isLogoRevealDeferred)
                // On dismiss it fades out (the NTP content takes over) — a separate opacity so the
                // toggle's instant show/hide above is unaffected.
                .modifier(FocusedContentDismissFade(isFadingOut: viewModel.isFadingOut, duration: FocusedContentFade.duration))
                .allowsHitTesting(false)
                .onAppear {
                    viewModel.backdropLogoFrame = backdropLogoFrame
                    viewModel.startLogoFadeOut()
                }
                .onChange(of: backdropLogoFrame) {
                    viewModel.backdropLogoFrame = $0
                }
                .onChange(of: viewModel.logoModeChange) { _ in
                    viewModel.startLogoFadeOut()
                }
        }
        .ignoresSafeArea(.container, edges: .top)
    }
}
