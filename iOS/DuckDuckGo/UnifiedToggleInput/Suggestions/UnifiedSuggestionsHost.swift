//
//  UnifiedSuggestionsHost.swift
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

import Combine
import SwiftUI
import UIKit

/// Hosts the SwiftUI `UnifiedSuggestionsView` for any UTI surface (Duck.ai, Search). Parameterized
/// by `UnifiedSuggestionsHostConfig` so the host is surface-agnostic. The empty-state logo and fire
/// screen render inside the view.
@MainActor
final class UnifiedSuggestionsHost {

    var onContentChanged: (() -> Void)?

    private let config: UnifiedSuggestionsHostConfig
    private let usesScrollableEscapeHatch: Bool
    private let listViewModel: SuggestionsListViewModel
    private let viewModel: UnifiedSuggestionsViewModel
    /// Tap-ahead arrow direction follows the UTI's live position, so it's mutable (not just the
    /// config's install-time value, which is stale once the bar position is finalized).
    private var isAddressBarAtBottom: Bool
    private var placesEscapeHatchAboveInput = false
    private var hostingController: UIHostingController<UnifiedSuggestionsView>?
    private var keyboardBottomConstraint: NSLayoutConstraint?
    private var fullHeightBottomConstraint: NSLayoutConstraint?
    private var usesFullHeightFavorites = false
    private var isFloatingUIEnabled = false
    private var escapeHatchTopInset: CGFloat = 0
    private var escapeHatch: EscapeHatchModel?
    private var focusedMode: TextEntryMode = .search
    private var syncPromo: AnyView?
    private var contentInsets: UIEdgeInsets = .zero
    private var cancellables = Set<AnyCancellable>()
    private let logoReveal: FocusedLogoRevealScheduler
    /// True while a mode switch or an expand runs, so its inset changes move the content with Core Animation.
    private var slidesContentWithCoreAnimation = false
    private var placesContentWithoutAnimation = false
    private var isChangingInputMode = false
    private var heldModeChangeLayers: [HeldLayerAnimation] = []
    private var modeChangeAnimator: UIViewPropertyAnimator?
    private var pendingModeChangeResizeStarted: (() -> Void)?
    let favoritesPresentation: FocusedFavoritesPresentation
    private var redesignedSearchPresentation: RedesignedFocusedSearchPresentation?
    private var redesignedFocusedSurface: RedesignedFocusedSurface?
    private var redesignedPresentationCancellable: AnyCancellable?
    private var showsRedesignedSearchModules = false

    /// Single-host path only: the duck.ai surface's source/VM, attached lazily and detached on
    /// disappear (mirrors the legacy per-host lifecycle). Nil on the old single-surface path.
    private var duckAISurface: UnifiedSuggestionsDuckAISurface?

    var isShowingRedesignedSearchModules: Bool { showsRedesignedSearchModules }

    var onSearchModulesVisibilityChange: ((Bool) -> Void)?

    /// The lowest the card's bottom rests in window space; the host's own bottom follows only the keyboard.
    private var bottomCardFloor: CGFloat?

    func setBottomCardFloor(_ floor: CGFloat?) {
        bottomCardFloor = floor
        updateWelcomeBandWithHostResize()
    }

    func setEscapeHatch(_ model: EscapeHatchModel?) {
        guard escapeHatch !== model else { return }
        escapeHatch = model
        rebuildRootView()
    }

    func setFocusedContent(mode: TextEntryMode, escapeHatchPlacement: FocusedContentPlacement, escapeHatch: EscapeHatchModel?, syncPromo: AnyView?) {
        focusedMode = mode
        viewModel.setEscapeHatchPlacement(escapeHatchPlacement)
        if usesScrollableEscapeHatch {
            self.escapeHatch = escapeHatch
        }
        self.syncPromo = syncPromo
        guard !isChangingInputMode else { return }
        updateFocusedContent()
    }

    private func updateFocusedContent() {
        if redesignedSearchPresentation == nil, usesScrollableEscapeHatch {
            // The welcome stacks Duck.ai's sections above the card itself, so the page doesn't carry them twice.
            let pageShowsDuckAISections = focusedMode == .aiChat && !viewModel.content.isDuckAIWelcome
            favoritesPresentation.viewController?.setFocusedContent(LegacyFocusedNewTabPageContent(
                recentChats: pageShowsDuckAISections ? viewModel.listViewModel(for: .recents) : nil,
                syncPromo: pageShowsDuckAISections ? syncPromo : nil,
                isAddressBarAtBottom: isAddressBarAtBottom,
                onEscapeHatchGeometryChange: { [weak viewModel] in viewModel?.setEmbeddedEscapeHatchGeometry($0) },
                waitsForLogoFadeOut: { [weak viewModel] in viewModel?.waitsForLogoFadeOut ?? false }), escapeHatch: escapeHatch)
        } else {
            if redesignedSearchPresentation == nil {
                favoritesPresentation.viewController?.setFocusedContent(nil)
            }
            rebuildRootView()
        }
        applyCombinedInsets()
    }

    func scrollLegacyContentToTop(duration: TimeInterval) {
        guard usesScrollableEscapeHatch, redesignedSearchPresentation == nil else { return }
        favoritesPresentation.viewController?.scrollToTop(duration: duration)
    }

    init(config: UnifiedSuggestionsHostConfig, usesScrollableEscapeHatch: Bool = true) {
        self.config = config
        self.usesScrollableEscapeHatch = usesScrollableEscapeHatch
        self.favoritesPresentation = FocusedFavoritesPresentation(makeViewController: config.favoritesProvider)
        self.isAddressBarAtBottom = config.isAddressBarAtBottom
        self.listViewModel = SuggestionsListViewModel(source: config.source)
        self.viewModel = UnifiedSuggestionsViewModel(
            inputsPublisher: config.inputsPublisher,
            listViewModel: listViewModel
        )
        self.logoReveal = FocusedLogoRevealScheduler(viewModel: viewModel)
        viewModel.onDuckAISuggestionsShown = { AutocompleteSuggestionsPixels().fireDuckAIShownPixel() }
        logoReveal.layoutHost = { [weak self] in
            self?.hostingController?.view.window?.layoutIfNeeded()
            self?.hostingController?.view.layoutIfNeeded()
        }
    }

    // MARK: - Container-facing surface

    func start<P: Publisher>(in containerView: UIView,
                             parentViewController: UIViewController,
                             isFloatingUIEnabled: Bool = false,
                             textPublisher: P) where P.Output == String, P.Failure == Never {
        guard hostingController == nil else { return }
        self.isFloatingUIEnabled = isFloatingUIEnabled

        config.source.start(textPublisher: textPublisher.eraseToAnyPublisher())

        listViewModel.onSelect = { [weak self] id in self?.config.onSelectRow(id) }
        listViewModel.onTapAhead = { [weak self] id in self?.config.onTapAheadRow(id) }
        listViewModel.onDelete = { [weak self] id in self?.config.onDeleteRow(id) }

        viewModel.$content
            .removeDuplicates()
            .handleEvents(receiveOutput: { [weak self] content in self?.updateFavoritesViewport(for: content) })
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.onContentChanged?() }
            .store(in: &cancellables)

        let hosting = UnifiedSuggestionsHostingController(rootView: makeRootView())
        hosting.isFloatingUIEnabled = isFloatingUIEnabled
        hosting.onKeyboardLowering = { [weak self] in self?.logoReveal.deferUntilKeyboardSettles() }
        hosting.onLayoutSubviews = { [weak self] in
            self?.updateWelcomeBandWithHostResize()
            self?.updateFavoritesContentInset()
        }
        if #available(iOS 16.4, *) {
            // Native bounds or favorites content padding handle the keyboard; avoid a second adjustment.
            hosting.safeAreaRegions = [.container]
        }
        hosting.view.backgroundColor = .clear
        hosting.view.translatesAutoresizingMaskIntoConstraints = false

        parentViewController.addChild(hosting)
        containerView.addSubview(hosting.view)
        // The SwiftUI List needs a definite height or it collapses; pin the bottom to the
        // keyboard guide (mirrors the legacy DuckAISuggestionsViewController table pinning).
        let keyboardBottom = hosting.view.bottomAnchor.constraint(equalTo: containerView.keyboardLayoutGuide.topAnchor)
        keyboardBottomConstraint = keyboardBottom
        fullHeightBottomConstraint = hosting.view.bottomAnchor.constraint(equalTo: containerView.bottomAnchor)
        NSLayoutConstraint.activate([
            hosting.view.leadingAnchor.constraint(equalTo: containerView.leadingAnchor),
            hosting.view.trailingAnchor.constraint(equalTo: containerView.trailingAnchor),
            hosting.view.topAnchor.constraint(equalTo: containerView.topAnchor),
            keyboardBottom
        ])
        hosting.didMove(toParent: parentViewController)
        hostingController = hosting
        updateFavoritesViewport(for: viewModel.content)
        applyCombinedInsets()
        // The legacy focused hatch lives in the NTP hierarchy and blurs only what it covers.
        viewModel.$backdropLogoFrame
            .removeDuplicates()
            .sink { [weak self] in self?.favoritesPresentation.viewController?.setFocusedLogoFrame($0) }
            .store(in: &cancellables)
        // Leaving the app ends a held mode switch, so its animations do not wait for a fade that never finishes.
        NotificationCenter.default.publisher(for: UIApplication.willResignActiveNotification)
            .sink { [weak self] _ in
                guard let self else { return }
                pendingModeChangeResizeStarted = nil
                resumeModeChangeAnimations()
                if usesScrollableEscapeHatch && hostingController?.view.window != nil {
                    logoReveal.holdForForegroundIfNeeded()
                }
            }
            .store(in: &cancellables)
        logoReveal.startObservingKeyboardAndApp()
    }

    /// - Parameter surface: The redesigned surface to mount, or nil for the legacy favorites.
    func setRedesignedFocusedSurface(_ surface: RedesignedFocusedSurface?) {
        guard surface != redesignedFocusedSurface else { return }
        redesignedFocusedSurface = surface
        let enabled = surface != nil
        stopModeChangeAnimator()
        viewModel.cancelLogoModeChange()
        viewModel.isOverRedesignedNewTabPage = surface?.swapsLogoOnModeChange == true
        viewModel.setEmbeddedEscapeHatchGeometry(nil)
        redesignedPresentationCancellable = nil
        if enabled {
            favoritesPresentation.viewController?.setFocusedContent(nil)
            let presentation = RedesignedFocusedSearchPresentation(
                inputsPublisher: config.inputsPublisher,
                dismissPublisher: viewModel.$dismissBehavior.eraseToAnyPublisher(),
                fireTabPublisher: viewModel.$isFireTab.eraseToAnyPublisher(),
                // Only the New Tab Page draws the empty Add Favorite row; a web page embeds saved favorites alone.
                favoritesSectionVisibilityPublisher: surface == .newTabPage
                    ? config.favoritesSectionVisibilityPublisher
                    : Just(false).eraseToAnyPublisher(),
                escapeHatchVisibilityPublisher: viewModel.$escapeHatchPlacement.map { $0 != .hidden }.removeDuplicates().eraseToAnyPublisher())
            redesignedSearchPresentation = presentation
            redesignedPresentationCancellable = presentation.$showsSearchModules
                .sink { [weak self] showsSearchModules in
                    // Use the emitted value: @Published sends before the stored value changes.
                    guard let self else { return }
                    self.showsRedesignedSearchModules = showsSearchModules
                    self.rebuildRootView()
                    self.onSearchModulesVisibilityChange?(showsSearchModules)
                    self.onContentChanged?()
                }
        } else {
            redesignedSearchPresentation = nil
            showsRedesignedSearchModules = false
            rebuildRootView()
        }
        updateFavoritesViewport(for: viewModel.content)
    }

    var isShowingLogo: Bool { viewModel.isShowingLogo }
    var isShowingFavorites: Bool { viewModel.isShowingFavorites }

    /// Inset changes made in `changes` move the content with Core Animation, in step with the bar.
    func slideContentWithCoreAnimation(_ changes: () -> Void) {
        let wasSliding = slidesContentWithCoreAnimation
        slidesContentWithCoreAnimation = true
        defer { slidesContentWithCoreAnimation = wasSliding }
        changes()
    }

    /// Content placed inside `changes` takes its final layout at once, whatever animation surrounds it.
    func placeContentWithoutAnimation<Result>(_ changes: () -> Result) -> Result {
        let wasPlacing = placesContentWithoutAnimation
        placesContentWithoutAnimation = true
        defer { placesContentWithoutAnimation = wasPlacing }
        return changes()
    }

    func performInputModeChange(to mode: TextEntryMode, contentLayers: [CALayer] = [], onResizeStarted: (() -> Void)? = nil, _ changes: @escaping () -> Void) {
        stopModeChangeAnimator()
        viewModel.prepareLogoModeChange(to: mode)
        pendingModeChangeResizeStarted = onResizeStarted
        if !viewModel.isOverRedesignedNewTabPage,
           viewModel.logoModeChange?.source != nil, viewModel.logoModeChange?.isFadingOut == false {
            var layers = contentLayers
            if let contentLayer = favoritesPresentation.viewController?.viewIfLoaded?.layer { layers.append(contentLayer) }
            var seen = Set<ObjectIdentifier>()
            layers = layers.filter { seen.insert(ObjectIdentifier($0)).inserted }
            heldModeChangeLayers = layers.filter { layer in
                var ancestor = layer.superlayer
                while let parent = ancestor {
                    if seen.contains(ObjectIdentifier(parent)) { return false }
                    ancestor = parent.superlayer
                }
                return true
            }.map(HeldLayerAnimation.init)
            viewModel.onLogoFadeOutCompleted = { [weak self] in self?.resumeModeChangeAnimations() }
        }
        let applyChanges = { [self] in
            isChangingInputMode = true
            slideContentWithCoreAnimation { logoReveal.deferDuringInputModeChange(changes) }
            isChangingInputMode = false
        }
        viewModel.performLogoModeChange(to: mode) {
            // Only a visible legacy logo can hold the resize for a fade.
            guard !viewModel.isOverRedesignedNewTabPage, viewModel.logoModeChange?.source != nil else {
                applyChanges()
                return
            }
            let animator = UIViewPropertyAnimator(duration: 0.2, curve: .easeInOut) {
                applyChanges()
            }
            modeChangeAnimator = animator
            animator.addCompletion { [weak self, weak animator] _ in
                if self?.modeChangeAnimator === animator { self?.modeChangeAnimator = nil }
            }
            animator.pauseAnimation()
        }
        updateFocusedContent()
        if viewModel.logoModeChange?.isFadingOut != true {
            viewModel.onLogoFadeOutCompleted = nil
            resumeModeChangeAnimations()
        }
    }

    private func resumeModeChangeAnimations() {
        let onResizeStarted = pendingModeChangeResizeStarted
        pendingModeChangeResizeStarted = nil
        let layers = heldModeChangeLayers
        heldModeChangeLayers.removeAll()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for layer in layers { layer.resume() }
        CATransaction.commit()
        if let animator = modeChangeAnimator, animator.state == .active, !animator.isRunning {
            animator.startAnimation()
        }
        onResizeStarted?()
    }

    private func stopModeChangeAnimator() {
        pendingModeChangeResizeStarted = nil
        if let animator = modeChangeAnimator, animator.state == .active { animator.stopAnimation(true) }
        modeChangeAnimator = nil
    }

    private struct HeldLayerAnimation {
        let layer: CALayer
        let speed: Float
        let timeOffset: CFTimeInterval
        let beginTime: CFTimeInterval
        let parentTime: CFTimeInterval

        init(_ layer: CALayer) {
            self.layer = layer
            speed = layer.speed
            timeOffset = layer.timeOffset
            beginTime = layer.beginTime
            let now = CACurrentMediaTime()
            parentTime = layer.superlayer?.convertTime(now, from: nil) ?? now
            let pausedTime = layer.convertTime(now, from: nil)
            layer.speed = 0
            layer.timeOffset = pausedTime
        }

        func resume() {
            let now = CACurrentMediaTime()
            let elapsed = (layer.superlayer?.convertTime(now, from: nil) ?? now) - parentTime
            layer.beginTime = beginTime + elapsed
            layer.timeOffset = timeOffset
            layer.speed = speed
        }
    }

    func setIsFireTab(_ value: Bool) {
        viewModel.setFireTab(value)
        // Fire covers the favorites grid without changing the resolved content.
        updateFavoritesViewport(for: viewModel.content)
    }

    /// Hides the escape hatch while the input card moves; returns whether a shown hatch went away.
    func holdEscapeHatch() -> Bool {
        viewModel.holdEscapeHatch()
    }

    func rideWithCard(_ glide: FocusedCardGlide) {
        viewModel.rideWithCard(glide)
    }

    /// iPhone landscape suppresses the empty state (no room) — matches the unfocused NTP.
    func setLandscape(_ value: Bool) {
        viewModel.setLandscape(value)
    }

    /// List/logo→favorites collapse: fade the focused content out as the NTP content takes over.
    /// A logo handed over from the NTP is already on screen, so it does not wait for the keyboard:
    /// the fit checks hide it if the keyboard leaves no room.
    func showLogoForHandoff() {
        logoReveal.revealForHandoff()
    }

    func beginDismissFade() {
        stopModeChangeAnimator()
        viewModel.beginDismissFade()
    }

    /// Logo→logo collapse: morph the focused logo to the Dax mark and keep it visible (no fade),
    /// sped up to finish within the bar's `collapseDuration`.
    func morphLogoHomeForDismiss(matching collapseDuration: TimeInterval) {
        stopModeChangeAnimator()
        viewModel.morphLogoHomeForDismiss(matching: collapseDuration)
    }

    /// Resets the dismiss/morph state on each focus.
    func prepareForActivation(favoritesExpansionState: FavoritesExpansionState? = nil) {
        stopModeChangeAnimator()
        logoReveal.prepareForActivation()
        scrollLegacyContentToTop(duration: 0)
        if let favoritesExpansionState,
           let model = favoritesPresentation.viewController?.favoritesModel,
           model.expansionState !== favoritesExpansionState {
            // This host survives tab changes. Bind to the selected tab without animating from the previous tab's state.
            var transaction = Transaction()
            transaction.disablesAnimations = true
            withTransaction(transaction) {
                model.expansionState = favoritesExpansionState
            }
        }
        viewModel.prepareForActivation()
    }

    func setAdditionalTopInset(_ inset: CGFloat) {
        escapeHatchTopInset = inset
        applyCombinedInsets()
    }


    /// Updates the tap-ahead arrow direction to match the UTI's current position.
    func setIsAddressBarAtBottom(_ value: Bool) {
        guard isAddressBarAtBottom != value else { return }
        isAddressBarAtBottom = value
        rebuildRootView()
    }

    func setPlacesEscapeHatchAboveInput(_ value: Bool) {
        guard placesEscapeHatchAboveInput != value else { return }
        placesEscapeHatchAboveInput = value
        rebuildRootView()
    }

    /// Single-host path: the content inset the container would otherwise set on the swipe-container
    /// parent VC. Combined with the escape-hatch inset since there's no intermediate container here.
    func setContentInsets(_ insets: UIEdgeInsets) {
        contentInsets = insets
        applyCombinedInsets()
    }

    /// Content fading out with a leaving card keeps its place instead of recentring in the space the card frees.
    private func updateWelcomeBand(animation: Animation?) {
        guard !viewModel.isFadingOut, let hostView = hostingController?.view, let window = hostView.window else { return }
        let hostBottom = hostView.convert(hostView.bounds, to: nil).maxY
        let cardTop = min(hostBottom, bottomCardFloor ?? hostBottom) - contentInsets.bottom
        if viewModel.inputBottomClearance != hostBottom - cardTop {
            viewModel.inputBottomClearance = hostBottom - cardTop
        }
        let band = DuckAIWelcomeBand(top: window.safeAreaInsets.top + FocusedInputTopBarView.height, bottom: cardTop)
        guard viewModel.welcomeBand != band else { return }
        withAnimation(animation) { viewModel.welcomeBand = band }
    }

    /// The host follows the keyboard, so the welcome moves on the keyboard's own curve, as the card resting on it does.
    private func updateWelcomeBandWithHostResize() {
        let isAnimating = UIView.inheritedAnimationDuration > 0 && !UIAccessibility.isReduceMotionEnabled
        updateWelcomeBand(animation: isAnimating ? .keyboard : nil)
    }

    private func applyCombinedInsets() {
        let top = escapeHatchTopInset + contentInsets.top
        let contentTopInset = usesScrollableEscapeHatch ? top : 0
        let duration = placesContentWithoutAnimation ? 0 : UIView.inheritedAnimationDuration
        let delta = contentTopInset - viewModel.contentTopInset
        let coreAnimatedContentView = coreAnimatedContentView(moving: delta, duration: duration)
        let suppressesUIKitAnimations = (slidesContentWithCoreAnimation && usesScrollableEscapeHatch) || placesContentWithoutAnimation
        let animation: Animation? = coreAnimatedContentView == nil && duration > 0 && !UIAccessibility.isReduceMotionEnabled
            ? .easeInOut(duration: duration) : nil
        let updateLayout = { [self] in
            // Each publish re-lays out the whole suggestions list, which can exceed the scene-snapshot watchdog.
            if viewModel.chromeInsetTop != top {
                viewModel.chromeInsetTop = top
            }
            updateWelcomeBand(animation: animation)
            withAnimation(animation) {
                if viewModel.contentTopInset != contentTopInset {
                    viewModel.contentTopInset = contentTopInset
                }
                if redesignedSearchPresentation == nil {
                    favoritesPresentation.viewController?.setFocusedContentTopInset(contentTopInset)
                }
            }
            // Nested SwiftUI hosts can apply a changing UIKit top inset twice. Keep the input clearance in their content.
            hostingController?.additionalSafeAreaInsets = UIEdgeInsets(
                top: usesScrollableEscapeHatch ? 0 : top,
                left: contentInsets.left,
                bottom: usesFullHeightFavorites ? 0 : contentInsets.bottom,
                right: contentInsets.right
            )
            hostingController?.view.layoutIfNeeded()
            updateFavoritesContentInset()
            if let coreAnimatedContentView {
                coreAnimatedContentView.layoutIfNeeded()
            }
        }
        if suppressesUIKitAnimations {
            // UIKit must not animate scroll content sizes or offsets while the bar changes the viewport.
            UIView.performWithoutAnimation(updateLayout)
        } else {
            updateLayout()
        }
        if let coreAnimatedContentView {
            Self.slide(coreAnimatedContentView.layer, from: -delta, duration: duration)
        }
    }

    /// SwiftUI animations advance on the main thread, which a mode switch or an expand keeps busy while it
    /// builds the bar and raises the keyboard, so the content would fall behind the bar and slip under it.
    /// The content takes its new inset at once and slides there with Core Animation instead, on the render
    /// server like the bar.
    private func coreAnimatedContentView(moving delta: CGFloat, duration: TimeInterval) -> UIView? {
        guard slidesContentWithCoreAnimation, usesScrollableEscapeHatch, delta != 0, duration > 0,
              !UIAccessibility.isReduceMotionEnabled else { return nil }
        // A Fire tab shows the Fire screen of this host and never the logo.
        if viewModel.isFireTab { return hostingController?.view }
        if redesignedSearchPresentation == nil {
            // The legacy content lives in its own view, apart from the logo.
            guard let view = favoritesPresentation.viewController?.viewIfLoaded, view.window != nil else { return nil }
            return view
        }
        // The logo shares this host and would slide too, so only while it is off screen.
        // The web page surface has no embedded hatch, but its favorites still have to follow the bar.
        let slidesWithBar = viewModel.escapeHatchPlacement == .embedded || redesignedFocusedSurface == .webPage
        guard slidesWithBar, viewModel.backdropLogoFrame == nil else { return nil }
        return hostingController?.view
    }

    /// Additive, so the several inset changes of one switch add up the way the bar's own animations do.
    private static func slide(_ layer: CALayer, from offset: CGFloat, duration: TimeInterval) {
        let animation = CABasicAnimation(keyPath: "transform.translation.y")
        animation.fromValue = offset
        animation.toValue = 0
        animation.isAdditive = true
        animation.duration = duration
        animation.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        layer.add(animation, forKey: nil)
    }

    private func updateFavoritesViewport(for content: UnifiedSuggestionsContentKind) {
        let fillsViewport = isFloatingUIEnabled && content == .favorites && !viewModel.isFireTab && redesignedSearchPresentation == nil
        guard let keyboardBottomConstraint, let fullHeightBottomConstraint else {
            usesFullHeightFavorites = fillsViewport
            return
        }
        guard usesFullHeightFavorites != fillsViewport || fullHeightBottomConstraint.isActive != fillsViewport else { return }
        usesFullHeightFavorites = fillsViewport
        keyboardBottomConstraint.isActive = false
        fullHeightBottomConstraint.isActive = fillsViewport
        keyboardBottomConstraint.isActive = !fillsViewport
        applyCombinedInsets()
    }

    private func updateFavoritesContentInset() {
        guard let hosting = hostingController, let container = hosting.view.superview else { return }
        // Keep the grid painted behind the moving keyboard; clearance changes scroll content, not its viewport.
        let keyboardOverlap = max(0, container.bounds.maxY - container.keyboardLayoutGuide.layoutFrame.minY)
        favoritesPresentation.viewController?.setScrollContentBottomInset(usesFullHeightFavorites ? keyboardOverlap + contentInsets.bottom : 0)
    }

    // MARK: - Duck.ai surface (single-host path)

    /// Attaches the duck.ai source + its own list VM so `.list(.duckAI|.recents)` rows render
    /// duck.ai data. Lazy: called when the duck.ai surface becomes available; safe to call once.
    func attachDuckAISurface(_ surface: UnifiedSuggestionsDuckAISurface,
                             textPublisher: AnyPublisher<String, Never>) {
        guard duckAISurface == nil else { return }
        duckAISurface = surface

        let listVM = SuggestionsListViewModel(source: surface.source)
        listVM.onSelect = { surface.onSelectRow($0) }
        listVM.onTapAhead = { surface.onTapAheadRow($0) }
        listVM.onDelete = { surface.onDeleteRow($0) }
        listVM.onFireDelete = { id, _ in surface.onFireDeleteRow(id) }
        viewModel.setDuckAIListViewModel(listVM)

        surface.source.start(textPublisher: textPublisher)
        rebuildRootView()
        if usesScrollableEscapeHatch {
            onContentChanged?()
        }
    }

    /// Releases the duck.ai source/VM only (search persists), mirroring today's lazy lifecycle.
    func detachDuckAISurface() {
        duckAISurface?.source.tearDown()
        duckAISurface = nil
        viewModel.setDuckAIListViewModel(nil)
        rebuildRootView()
    }

    func tearDown() {
        stopModeChangeAnimator()
        viewModel.cancelLogoModeChange()
        logoReveal.tearDown()
        redesignedPresentationCancellable = nil
        redesignedSearchPresentation = nil
        redesignedFocusedSurface = nil
        cancellables.removeAll()
        onContentChanged = nil
        config.source.tearDown()
        duckAISurface?.source.tearDown()
        duckAISurface = nil
        hostingController?.willMove(toParent: nil)
        hostingController?.view.removeFromSuperview()
        hostingController?.removeFromParent()
        hostingController = nil
        viewModel.logoViewportFrame = nil
        viewModel.logoHostFrame = nil
        viewModel.setEmbeddedEscapeHatchGeometry(nil)
    }

    // MARK: - Private

    private func rebuildRootView() {
        guard let hosting = hostingController else { return }
        hosting.rootView = makeRootView()
        NotificationCenter.default.post(name: RemoteMessageImpressionReporter.remoteMessageSurfaceDidChange, object: hosting)
    }

    private func makeRootView() -> UnifiedSuggestionsView {
        UnifiedSuggestionsView(
            viewModel: viewModel,
            isAddressBarAtBottom: isAddressBarAtBottom,
            placesEscapeHatchAboveInput: placesEscapeHatchAboveInput,
            favoritesPresentation: favoritesPresentation,
            usesScrollableEscapeHatch: usesScrollableEscapeHatch,
            usesRedesignedNewTabPageLayout: redesignedFocusedSurface != nil,
            showsRedesignedSearchModules: showsRedesignedSearchModules,
            embedsRedesignedModules: redesignedFocusedSurface == .webPage,
            mode: focusedMode,
            escapeHatch: escapeHatch,
            syncPromo: syncPromo)
    }
}

/// Over a web page the modules use the favorites controller's models without mounting that controller.
/// Report visibility from their actual host, so hierarchy and modal checks still apply.
private final class UnifiedSuggestionsHostingController: UIHostingController<UnifiedSuggestionsView>, RemoteMessagePresenting {

    var isFloatingUIEnabled = false
    /// Fires when the keyboard starts lowering, which can precede its notifications during an interactive dismiss.
    var onKeyboardLowering: (() -> Void)?
    var onLayoutSubviews: (() -> Void)?
    private var keyboardOverlap: CGFloat?
    private var isRotating = false

    override func viewWillTransition(to size: CGSize, with coordinator: UIViewControllerTransitionCoordinator) {
        super.viewWillTransition(to: size, with: coordinator)
        // A rotation resizes the keyboard guide without moving the keyboard or posting its notifications.
        isRotating = true
        coordinator.animate(alongsideTransition: nil) { [weak self] _ in
            self?.isRotating = false
            self?.keyboardOverlap = nil
        }
    }

    override func viewWillLayoutSubviews() {
        super.viewWillLayoutSubviews()
        // Checked before SwiftUI lays out the new size, so the wait starts before the logo counts as shown.
        if view.window != nil, !isRotating, let containerView = view.superview {
            // Measured above the safe area, so a rotation with the keyboard hidden is not a keyboard move.
            let overlap = max(0, containerView.keyboardLayoutGuide.layoutFrame.height - containerView.safeAreaInsets.bottom)
            if let keyboardOverlap, overlap < keyboardOverlap { onKeyboardLowering?() }
            keyboardOverlap = overlap
        }
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        onLayoutSubviews?()
        guard view.window != nil, let containerView = view.superview else { return }
        if !isFloatingUIEnabled {
            var viewport = view.convert(view.bounds, to: nil)
            viewport.size.height = max(0, viewport.height - view.safeAreaInsets.bottom)
            if rootView.viewModel.logoHostFrame != viewport { rootView.viewModel.logoHostFrame = viewport }
            return
        }
        // Measure chrome clearance from below the system safe area, retaining the keyboard and bottom input anchors.
        var viewport = containerView.convert(containerView.bounds, to: nil)
        viewport.origin.y += containerView.safeAreaInsets.top
        let keyboardTop = containerView.convert(containerView.keyboardLayoutGuide.layoutFrame, to: nil).minY
        viewport.size.height = max(0, keyboardTop - viewport.minY - view.safeAreaInsets.bottom)
        guard rootView.viewModel.logoViewportFrame != viewport else { return }
        rootView.viewModel.logoViewportFrame = viewport
    }

    func hasVisibleRemoteMessage(withID messageID: String) -> Bool {
        rootView.embedsRedesignedModules &&
        rootView.showsRedesignedSearchModules &&
        !rootView.viewModel.isFireTab &&
        !rootView.viewModel.isFadingOut &&
        rootView.favoritesPresentation.hasAppearedRemoteMessage(withID: messageID)
    }
}

/// Holds back a logo beside the escape hatch until the keyboard and the input settle, so it never
/// flashes in a spot the keyboard is about to cover or slides in with a lowering keyboard.
@MainActor
private final class FocusedLogoRevealScheduler {

    /// Lays out the host before a reveal, so the fit checks see the settled geometry.
    var layoutHost: (() -> Void)?

    private let viewModel: UnifiedSuggestionsViewModel
    private var revealCancellable: AnyCancellable?
    private var observers = Set<AnyCancellable>()
    private var keyboardSettleTime: CFTimeInterval = 0
    private var isHeldForForeground = false

    /// Longer than the keyboard takes to rise.
    private static let keyboardRiseFallback: TimeInterval = 0.6

    init(viewModel: UnifiedSuggestionsViewModel) {
        self.viewModel = viewModel
    }

    func startObservingKeyboardAndApp() {
        NotificationCenter.default.publisher(for: UIResponder.keyboardWillChangeFrameNotification)
            .filter { notification in
                let info = notification.userInfo
                guard let begin = (info?[UIResponder.keyboardFrameBeginUserInfoKey] as? NSValue)?.cgRectValue,
                      let end = (info?[UIResponder.keyboardFrameEndUserInfoKey] as? NSValue)?.cgRectValue else { return false }
                return end.minY > begin.minY
            }
            .sink { [weak self] in
                self?.deferUntilKeyboardSettles(duration: $0.userInfo?[UIResponder.keyboardAnimationDurationUserInfoKey] as? TimeInterval ?? 0)
            }
            .store(in: &observers)
        NotificationCenter.default.publisher(for: UIApplication.didBecomeActiveNotification)
            .filter { [weak self] _ in self?.isHeldForForeground == true }
            .sink { [weak self] _ in
                self?.isHeldForForeground = false
                self?.deferUntilKeyboardRises()
            }
            .store(in: &observers)
    }

    /// The keyboard lowers when leaving the app. Keep a hidden logo hidden until the keyboard rises on return.
    func holdForForegroundIfNeeded() {
        guard !viewModel.isLogoOnScreen, UIResponder.currentFirstResponder() != nil else { return }
        revealCancellable = nil
        viewModel.isLogoRevealDeferred = true
        isHeldForForeground = true
    }

    /// A hidden logo beside the hatch appears only once a lowering keyboard settles, never sliding in with it.
    /// A rising keyboard only takes room away, so it never reveals the logo and needs no wait.
    /// A logo that is already shown keeps the existing fit checks, which hide it when room runs out.
    /// The did-hide notifications can arrive while the keyboard is still animating, so the reveal also waits out its duration.
    func deferUntilKeyboardSettles(duration: TimeInterval = 0) {
        keyboardSettleTime = max(keyboardSettleTime, CACurrentMediaTime() + duration)
        guard viewModel.escapeHatchPlacement != .hidden, viewModel.backdropLogoFrame == nil, !viewModel.isLogoRevealDeferred else { return }
        viewModel.isLogoRevealDeferred = true
        revealCancellable = NotificationCenter.default.publisher(for: UIResponder.keyboardDidChangeFrameNotification)
            .merge(with: NotificationCenter.default.publisher(for: UIResponder.keyboardDidShowNotification),
                   NotificationCenter.default.publisher(for: UIResponder.keyboardDidHideNotification))
            .first()
            .flatMap { [weak self] _ in
                Just(()).delay(for: .seconds(max(0, (self?.keyboardSettleTime ?? 0) - CACurrentMediaTime())), scheduler: DispatchQueue.main)
            }
            .sink { [weak self] _ in self?.finishReveal() }
    }

    func deferDuringInputModeChange(_ changes: () -> Void) {
        // A logo on screen stays to morph; one hidden for lack of room stays hidden while the bar resizes.
        guard viewModel.escapeHatchPlacement != .hidden, !viewModel.isLogoOnScreen else {
            changes()
            return
        }
        // The input view forwards its text view's focus, so any first responder here is the input.
        let wasEditing = UIResponder.currentFirstResponder() != nil
        viewModel.isLogoRevealDeferred = true
        // Floating and split iPad keyboards report only frame changes, so those release the logo too.
        revealCancellable = NotificationCenter.default.publisher(for: UIResponder.keyboardDidShowNotification)
            .merge(with: NotificationCenter.default.publisher(for: UIResponder.keyboardDidChangeFrameNotification),
                   NotificationCenter.default.publisher(for: UIResponder.keyboardDidHideNotification)
                .filter { _ in UIResponder.currentFirstResponder() == nil })
            .first()
            .sink { [weak self] _ in self?.finishReveal() }
        changes()
        if #available(iOS 17.0, *), !wasEditing, UIResponder.currentFirstResponder() != nil {
            let inputContext: UITextInputContext? = .current()
            if let inputContext,
               !inputContext.isHardwareKeyboardInputExpected,
               !inputContext.isPencilInputExpected,
               !inputContext.isDictationInputExpected {
                return
            }
        }
        // The bar settles at the new mode's height after its 0.2s resize, so check the room once it has.
        revealCancellable = Just(()).delay(for: .seconds(0.25), scheduler: DispatchQueue.main)
            .sink { [weak self] _ in self?.finishReveal() }
    }

    /// A logo handed over from the NTP is already on screen, so it does not wait for the keyboard:
    /// the fit checks hide it if the keyboard leaves no room.
    func revealForHandoff() {
        revealCancellable = nil
        // The activation deferred it within the same update, so it shows as it was instead of fading in.
        var transaction = Transaction()
        transaction.disablesAnimations = true
        withTransaction(transaction) {
            viewModel.isLogoRevealDeferred = false
        }
    }

    func prepareForActivation() {
        cancel()
        isHeldForForeground = false
        deferUntilKeyboardRises()
    }

    func cancel() {
        revealCancellable = nil
        viewModel.isLogoRevealDeferred = false
    }

    func tearDown() {
        cancel()
        observers.removeAll()
    }

    /// A focus raises the keyboard after the content shows, so a logo that only has room without it would
    /// flash before the keyboard hides it. The keyboard guide already holds the keyboard's end frame here,
    /// so it cannot tell a rising keyboard from a risen one: without a keyboard on the way, the fallback reveals it.
    private func deferUntilKeyboardRises() {
        viewModel.isLogoRevealDeferred = true
        revealCancellable = NotificationCenter.default.publisher(for: UIResponder.keyboardDidShowNotification)
            .merge(with: NotificationCenter.default.publisher(for: UIResponder.keyboardDidChangeFrameNotification))
            .map { _ in () }
            .merge(with: Just(()).delay(for: .seconds(Self.keyboardRiseFallback), scheduler: DispatchQueue.main))
            .first()
            .sink { [weak self] _ in self?.finishReveal() }
    }

    private func finishReveal() {
        layoutHost?()
        viewModel.isLogoRevealDeferred = false
        revealCancellable = nil
    }
}

private extension Animation {
    /// The spring UIKit runs the keyboard on (curve 7), so SwiftUI content keeps pace with views pinned to the keyboard.
    static let keyboard = Animation.interpolatingSpring(mass: 3, stiffness: 1000, damping: 500)
}
