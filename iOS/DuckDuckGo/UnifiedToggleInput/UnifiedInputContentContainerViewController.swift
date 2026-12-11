//
//  UnifiedInputContentContainerViewController.swift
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

import UIKit
import SwiftUI
import DesignResourcesKit
import Combine
import BrowserServicesKit
import PrivacyConfig
import Bookmarks
import Persistence
import History
import Core
import DDGSync
import Suggestions
import AIChat
import RemoteMessaging
import FeatureFlags_iOS
import PixelKit

protocol UnifiedInputContentContainerViewControllerDelegate: AnyObject {
    func unifiedInputEditingStateDidSubmitQuery(_ query: String)
    func unifiedInputEditingStateDidSelectSearchDuckDuckGo(query: String)
    func unifiedInputEditingStateDidSubmitPrompt(_ query: String, tools: [AIChatRAGTool]?)
    func unifiedInputEditingStateDidSelectFavorite(_ favorite: BookmarkEntity)
    func unifiedInputEditingStateDidEditFavorite(_ favorite: BookmarkEntity)
    func unifiedInputEditingStateDidSelectSuggestion(_ suggestion: Suggestion)
    func unifiedInputEditingStateDidRequestTextUpdate(_ text: String)
    func unifiedInputEditingStateDidSelectChatHistory(url: URL)
    func unifiedInputEditingStateDidSelectViewAllChats()
    func unifiedInputEditingStateDidRequestSwitchTab(_ tab: Tab)
    func unifiedInputEditingStateDidRequestTabSwitcher()
    func unifiedInputEditingStateDidChangeMode(_ mode: TextEntryMode)
    func unifiedInputEditingStateDidRequestSyncSetup()
}

final class UnifiedInputContentContainerViewController: UIViewController {


    // MARK: - Properties

    var suggestionTrayDependencies: SuggestionTrayDependencies?
    weak var delegate: UnifiedInputContentContainerViewControllerDelegate?
    var onDismissRequested: (() -> Void)?
    var onSwipeDownRequested: (() -> Void)?

    private let switchBarHandler: SwitchBarHandling
    private var cancellables = Set<AnyCancellable>()

    private lazy var contentContainerView = UIView()

    private var isLandscapeOrientation: Bool = false {
        didSet {
            isUsingTopBarPosition = !forceBottomBarLayout && (appSettings.currentAddressBarPosition == .top || isLandscapeOrientation)
        }
    }
    var forceBottomBarLayout: Bool = false {
        didSet {
            isUsingTopBarPosition = !forceBottomBarLayout && (appSettings.currentAddressBarPosition == .top || isLandscapeOrientation)
        }
    }
    private var isUsingTopBarPosition: Bool {
        didSet {
            updateSingleHostTopOffset()
            unifiedSuggestionsHost?.setIsAddressBarAtBottom(!isUsingTopBarPosition)
        }
    }
    private var isAdjustedForTopBar: Bool
    private(set) var inputPlacement: FocusedInputPlacement = .bottom

    func setInputPlacement(_ placement: FocusedInputPlacement) {
        guard inputPlacement != placement else { return }
        inputPlacement = placement
        unifiedSuggestionsHost?.setPlacesEscapeHatchAboveInput(placement.duckAIEmptyState == .welcome)
        duckAIPlacementChanged.send()
    }

    private weak var contentContainerViewLeadingConstraint: NSLayoutConstraint?
    private weak var contentContainerViewTrailingConstraint: NSLayoutConstraint?

    let appSettings: AppSettings
    private let featureFlagger: FeatureFlagger
    let usesScrollableEscapeHatch: Bool
    private let isFloatingUIEnabled: Bool
    private let floatingUIManager: FloatingUIManaging
    private let privacyConfigurationManager: PrivacyConfigurationManaging
    private let aiChatSettings: AIChatSettingsProvider
    private let aiChatSyncCleaner: AIChatSyncCleaning?
    private let duckAiNativeStorageHandler: DuckAiNativeStorageHandling?
    private let syncService: DDGSyncing?
    private let syncPromoManager: SyncPromoManaging?
    private let recentModalPromptStatusProvider: RecentModalPromptStatusProviding?
    private let featureDiscovery: FeatureDiscovery
    private let autocompletePixels = AutocompleteSuggestionsPixels()
    /// Set by the owning coordinator so a tapped search suggestion can be matched against a recent prompt.
    var resubmitDelayOfSearch: ((String) -> CrossModeResubmitDetector.DelayBucket?)?

    // MARK: - Manager Components

    /// The one resolver-driven host that serves both surfaces; its container pinned directly in
    /// `contentContainerView`.
    var redesignedFocusedSurface: RedesignedFocusedSurface? {
        didSet {
            guard oldValue != redesignedFocusedSurface else { return }
            unifiedSuggestionsHost?.setRedesignedFocusedSurface(redesignedFocusedSurface)
            if (oldValue == .newTabPage) != usesRedesignedNewTabPageLayout, isViewLoaded {
                applyBackgroundColor()
                view.setNeedsLayout()
                applyRequestedContentInset()
            }
        }
    }

    var usesRedesignedNewTabPageLayout: Bool { redesignedFocusedSurface == .newTabPage }

    private var bottomCardFloor: CGFloat?

    var onRedesignedSearchModulesVisibilityChange: ((Bool) -> Void)? {
        didSet { unifiedSuggestionsHost?.onSearchModulesVisibilityChange = onRedesignedSearchModulesVisibilityChange }
    }

    var isShowingRedesignedSearchModules: Bool { unifiedSuggestionsHost?.isShowingRedesignedSearchModules ?? false }

    private var unifiedSuggestionsHost: UnifiedSuggestionsHost?
    private var unifiedSuggestionsContainerView: UIView?
    private var unifiedSuggestionsTopConstraint: NSLayoutConstraint?
    /// The lazily-attached duck.ai surface (source + fetchers + state feed); nil while detached.
    private var duckAISurface: DuckAISuggestionsSurfaceProvider?
    /// Stable merge input for the inputs publisher; the surface's state is relayed into it while
    /// attached, and it reverts to nil on detach (the merger treats nil as no recents / nothing pending).
    private let duckAIStateRelay = CurrentValueSubject<UnifiedSuggestionsInputsMerger.DuckAIState?, Never>(nil)
    /// Re-resolves Duck.ai's empty state when the session moves its card.
    private let duckAIPlacementChanged = PassthroughSubject<Void, Never>()
    /// Bridges `duckAISurface.statePublisher → duckAIStateRelay`; cleared on detach.
    private var duckAIRelayCancellables = Set<AnyCancellable>()
    /// In-flight search history-delete task; cancelled on deinit so its post-delete refetch can't
    /// run against a torn-down loader (parity with the duck.ai surface's `deleteTask`).
    private var searchDeleteTask: Task<Void, Never>?
    /// The Search surface's loader; held so a Duck.ai-side URL delete can refresh it too.
    private var searchLoader: SearchSuggestionsLoader?
    private var contentResolvedObservation: AnyCancellable?
    /// The Search surface's data source; held so its bookmark cache can be refreshed each session.
    private var searchDataSource: AutocompleteSuggestionsDataSource?
    /// Duck.ai sync-promo presenter; nil when there's no sync service.
    private lazy var aiChatSyncPromoViewModel: AIChatSyncPromoViewModel? =
        syncPromoManager.map { AIChatSyncPromoViewModel(syncPromoManager: $0,
                                                        recentModalPromptStatusProvider: recentModalPromptStatusProvider) }
    private var syncPromoView: AnyView {
        AnyView(AIChatSyncPromoView(
            onCTATap: { [weak self] in self?.handleSyncPromoCTATap() },
            onCloseTap: { [weak self] in self?.handleSyncPromoClose() },
            usesNewTabPageCardBackground: usesRedesignedNewTabPageLayout))
    }
    private var isContentActive = false
    /// Fires on each focus to force a fresh content resolve before the host is shown, so the prior
    /// session's stale content (a suggestion list, a logo at the wrong mark) is never flashed.
    private let activationResolveTrigger = PassthroughSubject<Void, Never>()
    private var needsVisibleRefresh = true
    private var requestedContentInset: (top: CGFloat, bottom: CGFloat) = (0, 0)
    private var dismissalContentInset: (top: CGFloat, bottom: CGFloat)?

    private var effectiveContentInset: (top: CGFloat, bottom: CGFloat) {
        dismissalContentInset ?? requestedContentInset
    }
    private var escapeHatchModel: EscapeHatchModel?
    private var chromeHostingController: UIHostingController<FocusedChromeView>?
    private var chromeTopConstraint: NSLayoutConstraint?
    private var chromeHeightConstraint: NSLayoutConstraint?
    private var chromeMeasuredHeight: CGFloat = 0
    private var isSyncPromoCardVisible = false
    private var syncPromoLayoutSize: CGSize?

    private var notificationCancellable: AnyCancellable?

    private weak var contentAnimator: UIViewPropertyAnimator?

    // MARK: - Initialization

    init(switchBarHandler: SwitchBarHandling,
         appSettings: AppSettings = AppDependencyProvider.shared.appSettings,
         featureFlagger: FeatureFlagger = AppDependencyProvider.shared.featureFlagger,
         privacyConfigurationManager: PrivacyConfigurationManaging = ContentBlocking.shared.privacyConfigurationManager,
         aiChatSettings: AIChatSettingsProvider = AIChatSettings(),
         duckAiNativeStorageHandler: DuckAiNativeStorageHandling? = nil,
         syncService: DDGSyncing? = nil,
         aiChatSyncCleaner: AIChatSyncCleaning? = nil,
         recentModalPromptStatusProvider: RecentModalPromptStatusProviding? = nil,
         featureDiscovery: FeatureDiscovery = DefaultFeatureDiscovery(),
         floatingUIManager: FloatingUIManaging? = nil) {
        let floatingUIManager = floatingUIManager ?? FloatingUIManager(
            isFloatingUIFeatureEnabled: featureFlagger.isFloatingUIFeatureEnabled()
        )
        self.switchBarHandler = switchBarHandler
        self.appSettings = appSettings
        self.featureFlagger = featureFlagger
        // 16.4 brings the scroll bounce control.
        if #available(iOS 16.4, *) {
            self.usesScrollableEscapeHatch = true
        } else {
            self.usesScrollableEscapeHatch = false
        }
        self.floatingUIManager = floatingUIManager
        self.isFloatingUIEnabled = floatingUIManager.isFloatingUIEnabled
        self.privacyConfigurationManager = privacyConfigurationManager
        self.aiChatSettings = aiChatSettings
        self.aiChatSyncCleaner = aiChatSyncCleaner
        self.duckAiNativeStorageHandler = duckAiNativeStorageHandler
        self.syncService = syncService
        self.syncPromoManager = syncService.map { SyncPromoManager(syncService: $0,
                                                                  featureFlagger: featureFlagger,
                                                                  privacyConfigurationManager: privacyConfigurationManager) }
        self.recentModalPromptStatusProvider = recentModalPromptStatusProvider
        self.featureDiscovery = featureDiscovery
        self.isUsingTopBarPosition = appSettings.currentAddressBarPosition == .top
        self.isAdjustedForTopBar = self.isUsingTopBarPosition

        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    deinit {
        searchDeleteTask?.cancel()
    }

    // MARK: - Lifecycle

    override func viewDidLoad() {
        super.viewDidLoad()

        setupView()
        installComponents()
        setupSubscriptions()
        observeRemoteMessagesChanges()
        observeAddressBarPositionChanges()

        refreshSyncPromoIfActive()
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)

        attachDuckAISurfaceIfNeeded()
    }

    /// Rebuilds the search suggestions' session-scoped caches (currently the bookmark snapshot) so a
    /// long-lived data source reflects add/remove since the last editing session. Called on each
    /// omnibar-editing show — legacy got this for free by building a fresh data source per session.
    func refreshSuggestionsCaches() {
        // Drop the persistent Search loader's stale results so they don't flash for the new query
        // (e.g. after burning all tabs). The Duck.ai surface is rebuilt per session, so it needs none.
        searchLoader?.reset()
        searchDataSource?.refreshCaches()
        duckAISurface?.refreshCaches()
    }

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        detachDuckAISurfaceFromSingleHost()
    }

    // MARK: - Public Methods

    @objc func dismissAnimated(_ completion: (() -> Void)? = nil) {
        if self.presentingViewController != nil {
            self.dismiss(animated: true, completion: completion)
        }
    }

    func refreshFireMode(fireMode: Bool) {
        // The fire empty state is a SwiftUI host content state now — just flip the flag; no manager rebuild.
        unifiedSuggestionsHost?.setIsFireTab(fireMode)
        rebuildDuckAISuggestionsCoordinator()

        guard isContentActive,
              let homePageMessagesConfiguration = suggestionTrayDependencies?.newTabPageDependencies.homePageMessagesConfiguration,
              homePageMessagesConfiguration.mode == .coordinated else {
            return
        }

        guard !fireMode else { return }
        homePageMessagesConfiguration.prepareForNTP(openedAfterIdle: escapeHatchModel != nil)
    }

    func setInputMode(_ mode: TextEntryMode, animated: Bool = true) {
        guard isContentActive else {
            markNeedsVisibleRefresh()
            return
        }
        let didModeChange = switchBarHandler.currentToggleState != mode
        if didModeChange {
            switchBarHandler.setToggleState(mode)
        }
        refreshVisibleContent(animateContentUpdates: false)
    }

    func setActive(_ active: Bool) {
        if active {
            cancelContentInsetDismissal()
        }
        guard active != isContentActive else { return }
        isContentActive = active
        markNeedsVisibleRefresh()
        if active {
            if let homePageMessagesConfiguration = suggestionTrayDependencies?.newTabPageDependencies.homePageMessagesConfiguration,
               homePageMessagesConfiguration.mode == .coordinated,
               !switchBarHandler.isFireTab {
                homePageMessagesConfiguration.prepareForNTP(openedAfterIdle: escapeHatchModel != nil)
            }
            unifiedSuggestionsHost?.setIsFireTab(switchBarHandler.isFireTab)
            unifiedSuggestionsHost?.setLandscape(isLandscapeOrientation)
            unifiedSuggestionsHost?.prepareForActivation(
                favoritesExpansionState: suggestionTrayDependencies?.tabsModelProvider().currentTab?.favoritesExpansionState)
            // Re-resolve now (synchronously, before the host is shown) so the prior session's stale
            // content isn't flashed. Runs after `prepareForActivation` clears the dismiss freeze.
            activationResolveTrigger.send(())
            syncDuckAISurfaceWithSettings()
            duckAISurface?.refreshRecents()
        } else {
            fireSearchSuggestionsDisplayPixels()
        }
    }

    /// Fires the local-suggestion display pixels over the results shown this session. The `setActive`
    /// guard dedups the repeated dismiss calls, so a normal editing session fires these once.
    private func fireSearchSuggestionsDisplayPixels() {
        autocompletePixels.fireDisplayPixels(for: searchLoader?.result.all ?? [])
    }

    /// Re-checks the Chat Suggestions gate on every focus: this VC is built once per browser session
    /// (`viewWillAppear` only fires once), so without this, toggling the setting wouldn't take effect
    /// until the app restarts.
    private func syncDuckAISurfaceWithSettings() {
        guard shouldAttachDuckAISurface else {
            detachDuckAISurfaceFromSingleHost()
            return
        }
        // Rebuild a stale surface so each sub-source's gate re-evaluates and content from a
        // now-disabled sub-source is cleared; otherwise attach on first focus.
        if let duckAISurface, !duckAISurface.reflectsCurrentSettings {
            rebuildDuckAISuggestionsCoordinator()
        } else {
            attachDuckAISurfaceIfNeeded()
        }
    }

    /// The surface hosts both Duck.ai sub-sources (chat recents + URL/search hits), so it attaches
    /// when *either* toggle is on; each sub-source then gates itself independently.
    private var shouldAttachDuckAISurface: Bool {
        featureFlagger.isFeatureOn(.aiChatSuggestions)
            && (aiChatSettings.isChatSuggestionsEnabled || appSettings.autocomplete)
    }

    /// The host's current content state, so the dismiss path can pick the right NTP handoff.
    var isShowingLogoContent: Bool { unifiedSuggestionsHost?.isShowingLogo ?? false }
    var isShowingFavoritesContent: Bool { unifiedSuggestionsHost?.isShowingFavorites ?? false }
    var isShowingEscapeHatchContent: Bool { chromePlacement.escapeHatch != .hidden }

    /// Inset changes made in `changes` move the content with Core Animation, in step with the bar.
    func slideContentWithCoreAnimation(_ changes: () -> Void) {
        guard let unifiedSuggestionsHost else {
            changes()
            return
        }
        unifiedSuggestionsHost.slideContentWithCoreAnimation(changes)
    }

    /// Takes the escape hatch out of the content's look; `rideWithCard` brings it back with the card.
    func holdEscapeHatch() {
        unifiedSuggestionsHost?.holdEscapeHatch()
    }

    /// Content resting on the card, the escape hatch included, glides in with it.
    func rideWithCard(_ glide: FocusedCardGlide) {
        unifiedSuggestionsHost?.rideWithCard(glide)
    }

    /// Calls `perform` once the content shows `mode`'s answer to the current text, or after a short timeout.
    /// A newer call replaces a pending one.
    func whenContentResolves(for mode: TextEntryMode, perform: @escaping () -> Void) {
        contentResolvedObservation = contentResolvedPublisher(for: mode)
            .merge(with: Just(true).delay(for: .seconds(Self.contentResolveTimeout), scheduler: DispatchQueue.main))
            .first { $0 }
            .sink { _ in perform() }
    }

    private func contentResolvedPublisher(for mode: TextEntryMode) -> AnyPublisher<Bool, Never> {
        // Only the typing lists answer the text, as the merger rules; every other state shows at once.
        let showsTypingList = UnifiedSuggestionsInputsMerger.isTyping(text: switchBarHandler.currentText,
                                                                     hasUserInteractedWithText: switchBarHandler.hasUserInteractedWithText)
        guard showsTypingList else { return Just(true).eraseToAnyPublisher() }
        switch mode {
        case .search:
            // The loader fetches an empty query when autocomplete is off.
            let query = appSettings.autocomplete ? switchBarHandler.currentText : ""
            guard let searchLoader, !query.isEmpty else { return Just(true).eraseToAnyPublisher() }
            // Any result published after the switch is the loader's newest answer, even to text typed since.
            return searchLoader.$result.dropFirst().map { _ in true }
                .prepend(searchLoader.lastCompletedFetchQuery == query)
                .eraseToAnyPublisher()
        case .aiChat:
            return duckAIStateRelay.map { $0?.settled ?? true }.eraseToAnyPublisher()
        }
    }

    /// Content that never reports an answer still shows, so a mode switch can't leave it hidden.
    private static let contentResolveTimeout: TimeInterval = 0.5

    func placeContentWithoutAnimation<Result>(_ changes: () -> Result) -> Result {
        guard let unifiedSuggestionsHost else { return changes() }
        return unifiedSuggestionsHost.placeContentWithoutAnimation(changes)
    }

    func performInputModeChange(to mode: TextEntryMode, onResizeStarted: (() -> Void)? = nil, _ changes: @escaping () -> Void) {
        guard let unifiedSuggestionsHost else {
            changes()
            onResizeStarted?()
            return
        }
        var layers: [CALayer] = []
        if let chromeLayer = chromeHostingController?.viewIfLoaded?.layer { layers.append(chromeLayer) }
        unifiedSuggestionsHost.performInputModeChange(to: mode, contentLayers: layers, onResizeStarted: onResizeStarted, changes)
    }

    /// The focused logo takes over from the NTP logo in place, so it shows from the start.
    func showLogoForHandoff() {
        unifiedSuggestionsHost?.showLogoForHandoff()
    }

    /// Fades the focused content (logo / suggestion list) out as the UTI collapses, so the NTP
    /// content takes over cleanly.
    func beginDismissFade() {
        unifiedSuggestionsHost?.beginDismissFade()
    }

    func scrollLegacyContentToTop(duration: TimeInterval) {
        guard usesScrollableEscapeHatch else { return }
        unifiedSuggestionsHost?.scrollLegacyContentToTop(duration: duration)
    }

    /// Logo→logo collapse: morph the focused logo to the Dax mark and keep it visible, so it hands
    /// off to the (identical) NTP logo without crossfading two different logos. Sped up to finish
    /// within the bar's `collapseDuration`.
    func morphLogoHomeForDismiss(matching collapseDuration: TimeInterval) {
        unifiedSuggestionsHost?.morphLogoHomeForDismiss(matching: collapseDuration)
    }

    func refreshVisibleContentIfNeeded() {
        guard isContentActive else { return }
        guard needsVisibleRefresh else { return }

        refreshVisibleContent(animateContentUpdates: false)
    }

    private var sessionOpenedAfterIdle: Bool {
        suggestionTrayDependencies?.tabsModelProvider().currentTab?.openedAfterIdle ?? false
    }

    func setEscapeHatch(_ model: EscapeHatchModel?) {
        let hatchPresenceChanged = (escapeHatchModel != nil) != (model != nil)
        escapeHatchModel = model
        unifiedSuggestionsHost?.setEscapeHatch(model)
        unifiedSuggestionsHost?.updateOpenedAfterIdle(sessionOpenedAfterIdle)
        updateFocusedContent()
        updateSingleHostTopOffset()
        // The sync-promo sits below the hatch, so its layout changes when the hatch is added/removed.
        if hatchPresenceChanged {
            refreshSyncPromoIfActive()
        }
        if isContentActive {
            applyRequestedContentInset()
        }
    }

    private func updateFocusedContent() {
        let placement = chromePlacement
        unifiedSuggestionsHost?.setFocusedContent(
            mode: switchBarHandler.currentToggleState,
            escapeHatchPlacement: placement.escapeHatch,
            escapeHatch: placement.escapeHatch == .embedded ? escapeHatchModel : nil,
            syncPromo: placement.syncPromo == .embedded ? syncPromoView : nil)
        updatePinnedChrome()
    }

    private func updatePinnedChrome() {
        let hatchModel = chromePlacement.escapeHatch == .pinned ? escapeHatchModel : nil
        let promo: AnyView? = chromePlacement.syncPromo == .pinned ? syncPromoView : nil
        guard hatchModel != nil || promo != nil || chromeHostingController != nil else { return }

        let rootView = FocusedChromeView(
            hatchModel: hatchModel,
            syncPromo: promo,
            usesRaisedEscapeHatch: usesRedesignedNewTabPageLayout,
            topInset: chromeTopInsetForPosition,
            onHeightChange: { [weak self] height in
                guard let self, self.chromeMeasuredHeight != height else { return }
                self.chromeMeasuredHeight = height
                guard self.chromePlacement.syncPromo == .pinned else { return }
                self.chromeHeightConstraint?.constant = self.currentChromeReservedHeight
                self.applyHostContentInsets()
            })

        if let hostingController = chromeHostingController {
            hostingController.rootView = rootView
        } else {
            installPinnedChrome(rootView: rootView)
        }
    }

    private func installPinnedChrome(rootView: FocusedChromeView) {
        let hostingController = UIHostingController(rootView: rootView)
        hostingController.view.backgroundColor = .clear
        hostingController.view.translatesAutoresizingMaskIntoConstraints = false
        addChild(hostingController)
        contentContainerView.addSubview(hostingController.view)
        let chromeTopAnchor = isFloatingUIEnabled ? contentContainerView.safeAreaLayoutGuide.topAnchor : contentContainerView.topAnchor
        let top = hostingController.view.topAnchor.constraint(equalTo: chromeTopAnchor, constant: pinnedChromeTopConstant)
        chromeTopConstraint = top
        let height = hostingController.view.heightAnchor.constraint(equalToConstant: currentChromeReservedHeight)
        chromeHeightConstraint = height
        NSLayoutConstraint.activate([
            top,
            height,
            hostingController.view.leadingAnchor.constraint(equalTo: contentContainerView.leadingAnchor),
            hostingController.view.trailingAnchor.constraint(equalTo: contentContainerView.trailingAnchor)
        ])
        hostingController.didMove(toParent: self)
        contentContainerView.bringSubviewToFront(hostingController.view)
        chromeHostingController = hostingController
    }

    private var chromeTopInsetForPosition: CGFloat {
        isUsingTopBarPosition ? Metrics.hatchTopInsetTopBar : Metrics.hatchTopInsetBottomBar
    }

    private var pinnedChromeTopConstant: CGFloat {
        topBarContentGap + effectiveContentInset.top
    }

    private var shouldShowPinnedHatch: Bool {
        chromePlacement.escapeHatch == .pinned
    }

    private var currentChromeReservedHeight: CGFloat {
        if chromePlacement.syncPromo == .pinned {
            return chromeMeasuredHeight
        } else if shouldShowPinnedHatch {
            let cardPadding = usesRedesignedNewTabPageLayout ? EscapeHatchView.materialPadding * 2 : 0
            return chromeTopInsetForPosition + TabSwitcherPill.compactSize + cardPadding + FocusedChromeView.Metrics.bottomInset
        } else {
            return 0
        }
    }

    /// The redesigned page drops the hatch entirely once the user turns the return shortcut off.
    private var hasPresentableEscapeHatch: Bool {
        guard let escapeHatchModel else { return false }
        return !usesRedesignedNewTabPageLayout || escapeHatchModel.isLastTabShortcutEnabled
    }

    private var chromePlacement: (escapeHatch: FocusedContentPlacement, syncPromo: FocusedContentPlacement) {
        UnifiedSuggestionsContentResolver.resolveChromePlacement(
            usesScrollableEscapeHatch: usesScrollableEscapeHatch,
            usesRedesignedNewTabPageLayout: usesRedesignedNewTabPageLayout,
            showsRedesignedSearchModules: unifiedSuggestionsHost?.isShowingRedesignedSearchModules ?? false,
            mode: switchBarHandler.currentToggleState,
            isTyping: UnifiedSuggestionsInputsMerger.isTyping(text: switchBarHandler.currentText,
                                                              hasUserInteractedWithText: switchBarHandler.hasUserInteractedWithText),
            duckAIEmptyState: inputPlacement.duckAIEmptyState,
            isFireTab: switchBarHandler.isFireTab,
            hasEscapeHatch: hasPresentableEscapeHatch,
            showsSyncPromo: isSyncPromoCardVisible)
    }

    private func applyHostContentInsets() {
        let floatingTopClearance = isFloatingUIEnabled ? topBarContentGap : 0
        unifiedSuggestionsHost?.setContentInsets(UIEdgeInsets(top: effectiveContentInset.top + currentChromeReservedHeight + floatingTopClearance,
                                                              left: 0,
                                                              bottom: effectiveContentInset.bottom,
                                                              right: 0))
    }

    func setText(_ text: String) {
        switchBarHandler.updateCurrentText(text)
        if !isContentActive {
            markNeedsVisibleRefresh()
        }
    }

    override func viewWillLayoutSubviews() {
        super.viewWillLayoutSubviews()
        adjustLayoutForViewSize(view.bounds.size)
    }

    override func viewWillTransition(to size: CGSize, with coordinator: UIViewControllerTransitionCoordinator) {
        super.viewWillTransition(to: size, with: coordinator)

        coordinator.animate { _ in
            self.adjustLayoutForViewSize(size)
            // Orientation changes the bar position, hatch suppression and chrome insets, but only a
            // bar push or mode toggle re-runs the inset pipeline — so rotation left the host's
            // safe-area insets stale. Re-apply it here for the new orientation.
            if self.isContentActive {
                self.applyRequestedContentInset()
            }
            self.view.layoutIfNeeded()
        }
    }

    // MARK: - Private Methods

    private func requiresHorizontallyCompactLayout(for size: CGSize) -> Bool {
        guard UIDevice.current.userInterfaceIdiom == .phone else { return false }

        if let orientation = view.window?.windowScene?.interfaceOrientation {
            return orientation.isLandscape
        }

        if let sceneOrientation = UIApplication.shared.connectedScenes
            .compactMap({ ($0 as? UIWindowScene)?.interfaceOrientation })
            .first {
            return sceneOrientation.isLandscape
        }

        return false
    }

    private func adjustLayoutForViewSize(_ size: CGSize) {
        let isHorizontallyCompactLayoutEnabled = requiresHorizontallyCompactLayout(for: size)
        self.isLandscapeOrientation = isHorizontallyCompactLayoutEnabled
        unifiedSuggestionsHost?.setLandscape(isHorizontallyCompactLayoutEnabled)

        // The redesigned modules align with the NTP's safe area. The landscape
        // inset would squeeze their favorites grid and message cards into a narrow strip.
        let usesLandscapeInset = isHorizontallyCompactLayoutEnabled && !usesRedesignedNewTabPageLayout
        let horizontalMargin: CGFloat = usesLandscapeInset ? Metrics.horizontalMarginForCompactLayout : 0
        self.contentContainerViewLeadingConstraint?.constant = horizontalMargin
        self.contentContainerViewTrailingConstraint?.constant = -horizontalMargin
        guard isContentActive else {
            markNeedsVisibleRefresh()
            return
        }
        // Layout runs on every pass, including system snapshots, and the refresh rebuilds the SwiftUI host.
        // Other promo inputs refresh it themselves, so layout only needs to on a size change.
        if syncPromoLayoutSize != size {
            syncPromoLayoutSize = size
            self.refreshSyncPromoIfActive()
        }
        self.updateLayoutForCurrentOrientation()
    }

    private func applyBackgroundColor() {
        view.backgroundColor = usesRedesignedNewTabPageLayout ? .clear : Metrics.backgroundColor
    }

    private func setupView() {
        applyBackgroundColor()
        setUpContentContainer()
        setUpSwipeDownGesture()
        modeSwitchSwipeController.install(on: view)
    }

    private func setUpContentContainer() {
        view.addSubview(contentContainerView)
        contentContainerView.translatesAutoresizingMaskIntoConstraints = false
        let topAnchor: NSLayoutYAxisAnchor = isFloatingUIEnabled
            ? view.topAnchor
            : view.safeAreaLayoutGuide.topAnchor

        contentContainerViewLeadingConstraint = contentContainerView.leadingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.leadingAnchor)
        contentContainerViewLeadingConstraint?.isActive = true
        contentContainerViewTrailingConstraint = contentContainerView.trailingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.trailingAnchor)
        contentContainerViewTrailingConstraint?.isActive = true
        contentContainerView.topAnchor.constraint(equalTo: topAnchor).isActive = true

        NSLayoutConstraint.activate([
            contentContainerView.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor)
        ])
    }

    private func setUpSwipeDownGesture() {
        let swipeDownGesture = UISwipeGestureRecognizer(target: self, action: #selector(handleSwipeDown))
        swipeDownGesture.direction = .down
        swipeDownGesture.cancelsTouchesInView = false
        view.addGestureRecognizer(swipeDownGesture)
    }

    /// Routes the swipe through the coordinator (like a toggle tap) so the toggle UI, content, and
    /// the Dax morph all update — a raw `setToggleState` doesn't propagate the switch at all.
    private lazy var modeSwitchSwipeController = ModeSwitchSwipeGestureController { [weak self] targetMode in
        self?.switchMode(to: targetMode)
    }

    func switchMode(to targetMode: TextEntryMode) {
        guard switchBarHandler.currentToggleState != targetMode else { return }
        delegate?.unifiedInputEditingStateDidChangeMode(targetMode)
    }

    /// Suppresses the content mode-switch swipe (e.g. while the toggle pill is being dragged).
    var isSwipeEnabled: Bool {
        get { modeSwitchSwipeController.isEnabled }
        set { modeSwitchSwipeController.isEnabled = newValue }
    }

    private func installComponents() {
        installUnifiedSuggestionsHost()
    }

    // MARK: - Single suggestions host

    /// Builds ONE resolver-driven host serving both surfaces. The search source is permanent; the
    /// duck.ai source is attached lazily (mirroring the legacy lifecycle). Both keep their OWN
    /// `AutocompleteRequestRunner`/loaders so the Part 2b mutual DDG-request cancellation fix holds.
    private func installUnifiedSuggestionsHost() {
        guard let dependencies = suggestionTrayDependencies else { return }

        let requestRunner = AutocompleteRequestRunner()
        let dataSource = AutocompleteSuggestionsDataSource(
            historyManager: dependencies.historyManager,
            bookmarksDatabase: dependencies.bookmarksDatabase,
            featureFlagger: dependencies.featureFlagger,
            tabsModel: dependencies.tabsModelProvider()
        ) { request, completion in
            requestRunner.run(request, completion: completion)
        }
        let loader = SearchSuggestionsLoader(dataSource: dataSource,
                                             useUnifiedURLPrediction: featureFlagger.isFeatureOn(.unifiedURLPredictor),
                                             featureFlagger: featureFlagger)
        searchLoader = loader
        searchDataSource = dataSource

        let source = SearchSuggestionsSource(
            loader: loader,
            // Empty when "Search Suggestions" is off, else `effectiveTopHits` falls back to a phrase row.
            query: { [weak self] in self?.appSettings.autocomplete == true ? (self?.switchBarHandler.currentText ?? "") : "" },
            aiChatSettings: aiChatSettings
        )

        let customizationStore = NewTabPageCustomizationStore()
        let hasFavorites: () -> Bool = { [weak self] in
            let usesRedesignedFavorites = self?.redesignedFocusedSurface != nil
            let isVisible = !usesRedesignedFavorites || customizationStore.isFavoritesSectionVisible
            return isVisible && !dependencies.favoritesViewModel.favorites.isEmpty
        }
        let hasMessages: () -> Bool = {
            !dependencies.newTabPageDependencies.homePageMessagesConfiguration.homeMessages.isEmpty
        }

        var searchStateChanged = dependencies.favoritesViewModel.localUpdates
            .merge(with: dependencies.favoritesViewModel.externalUpdates)
            // Favorites changes fire on the Core Data context queue; marshal here so the merged
            // inputs (and the view model's `@Published content` mutation) stay on main.
            .receive(on: DispatchQueue.main)
            // The activation trigger is already on main (fired from `setActive`) — kept after the hop
            // so the re-resolve it drives stays synchronous, landing before the host becomes visible.
            .merge(with: activationResolveTrigger)
            .merge(with: customizationStore.favoritesVisibilityPublisher.dropFirst().map { _ in () }.receive(on: DispatchQueue.main))
            .eraseToAnyPublisher()
        let homePageMessagesConfiguration = dependencies.newTabPageDependencies.homePageMessagesConfiguration
        if homePageMessagesConfiguration.mode == .coordinated {
            searchStateChanged = searchStateChanged
                .merge(with: homePageMessagesConfiguration.contentDidChangePublisher)
                .eraseToAnyPublisher()
        }
        let inputsPublisher = makeMergedInputsPublisher(hasFavorites: hasFavorites,
                                                        hasMessages: hasMessages,
                                                        searchStateChanged: searchStateChanged)

        let config = UnifiedSuggestionsHostConfig(
            source: source,
            inputsPublisher: inputsPublisher,
            isAddressBarAtBottom: !isUsingTopBarPosition,
            favoritesProvider: { [weak self] in self?.makeSearchFavoritesController() },
            onSelectRow: { [weak self] id in
                guard let self, let suggestion = source.suggestion(forRowID: id) else { return }
                self.fireSearchSuggestionClickPixel(for: suggestion)
                self.delegate?.unifiedInputEditingStateDidSelectSuggestion(suggestion)
            },
            onDeleteRow: { [weak self, weak loader] id in
                guard let self,
                      let suggestion = source.suggestion(forRowID: id),
                      case .historyEntry(_, let url, _) = suggestion else { return }
                self.searchDeleteTask = Task { [weak self] in
                    await SuggestionHistoryDeletion.delete(url, using: dependencies.historyManager)
                    guard let self, !Task.isCancelled else { return }
                    loader?.fetch(query: self.switchBarHandler.currentText)
                    self.duckAISurface?.refreshURLSuggestions()
                }
            },
            onTapAheadRow: { [weak self] id in
                guard let suggestion = source.suggestion(forRowID: id) else { return }
                switch suggestion {
                case .phrase(let phrase): self?.delegate?.unifiedInputEditingStateDidRequestTextUpdate(phrase)
                case .website(let url): self?.delegate?.unifiedInputEditingStateDidRequestTextUpdate(url.absoluteString)
                default: break
                }
            },
            favoritesSectionVisibilityPublisher: customizationStore.favoritesVisibilityPublisher
        )

        let host = UnifiedSuggestionsHost(config: config, usesScrollableEscapeHatch: usesScrollableEscapeHatch)
        host.setEscapeHatch(escapeHatchModel)
        host.setRedesignedFocusedSurface(redesignedFocusedSurface)
        host.onSearchModulesVisibilityChange = onRedesignedSearchModulesVisibilityChange
        host.setBottomCardFloor(bottomCardFloor)
        host.onContentChanged = { [weak self] in
            guard let self else { return }
            // Each update rebuilds the host and forces a layout. Off screen, defer it to the next activation's refresh.
            guard isContentActive else {
                markNeedsVisibleRefresh()
                return
            }
            updateFocusedContent()
            refreshVisibleContent(animateContentUpdates: true)
        }

        let containerView = UIView()
        containerView.translatesAutoresizingMaskIntoConstraints = false
        contentContainerView.addSubview(containerView)
        let topConstraint = containerView.topAnchor.constraint(equalTo: contentContainerView.topAnchor)
        unifiedSuggestionsTopConstraint = topConstraint
        NSLayoutConstraint.activate([
            topConstraint,
            containerView.leadingAnchor.constraint(equalTo: contentContainerView.leadingAnchor),
            containerView.trailingAnchor.constraint(equalTo: contentContainerView.trailingAnchor),
            containerView.bottomAnchor.constraint(equalTo: contentContainerView.bottomAnchor)
        ])
        unifiedSuggestionsContainerView = containerView

        // Search only fetches in `.search` mode — in Duck.ai the typed prompt must not hit the search
        // autocomplete endpoint (legacy parity; Duck.ai runs its own URL loader). Filter (pause) rather
        // than mapping to "": dropping off-mode emissions preserves the last results, and toggling back
        // with unchanged text is deduped — so no clear-and-refetch flicker on every toggle.
        let searchTextPublisher = Publishers.CombineLatest(
            switchBarHandler.toggleStatePublisher,
            switchBarHandler.currentTextPublisher)
            .filter { mode, _ in mode == .search }
            .map { [weak self] _, text in self?.appSettings.autocomplete == true ? text : "" }
            .removeDuplicates()
            .eraseToAnyPublisher()

        host.start(in: containerView,
                   parentViewController: self,
                   isFloatingUIEnabled: isFloatingUIEnabled,
                   textPublisher: searchTextPublisher)
        host.setAdditionalTopInset(0)
        host.setIsFireTab(switchBarHandler.isFireTab)
        host.setLandscape(isLandscapeOrientation)
        host.setPlacesEscapeHatchAboveInput(inputPlacement.duckAIEmptyState == .welcome)
        updateSingleHostTopOffset()
        unifiedSuggestionsHost = host
        updateFocusedContent()
    }

    private func updateSingleHostTopOffset() {
        unifiedSuggestionsTopConstraint?.constant = isFloatingUIEnabled ? 0 : topBarContentGap
    }

    /// With a top address bar the input sits above the content, so the content needs a small gap
    /// beneath it. With a bottom bar the content is anchored to the top of the screen (the input is
    /// below it), so no gap applies — and adding one there pushes the favorites below the NTP.
    private var topBarContentGap: CGFloat {
        isUsingTopBarPosition && dismissalContentInset == nil ? Metrics.topBarContentClearance : 0
    }

    /// One merged inputs stream feeding the single host: mode + text + search facts (always) +
    /// duck.ai facts (nil while detached). Combines via the pure `UnifiedSuggestionsInputsMerger`.
    private func makeMergedInputsPublisher(hasFavorites: @escaping () -> Bool,
                                           hasMessages: @escaping () -> Bool,
                                           searchStateChanged: AnyPublisher<Void, Never>) -> AnyPublisher<UnifiedSuggestionsInputs, Never> {
        // `searchStateChanged` re-resolves when favorites/messages change without a text/toggle change
        // (e.g. a just-added favorite that loads a beat after a new tab opens, or deleting the last
        // one). The model notifies after refreshing its array, so the reads below are fresh.
        Publishers.CombineLatest4(
            switchBarHandler.toggleStatePublisher,
            Publishers.CombineLatest(switchBarHandler.currentTextPublisher,
                                     switchBarHandler.hasUserInteractedWithTextPublisher),
            duckAIStateRelay,
            searchStateChanged.prepend(()).merge(with: duckAIPlacementChanged)
        )
        .map { [weak self] mode, textState, duckAIState, _ -> UnifiedSuggestionsInputs in
            let (text, hasUserInteractedWithText) = textState
            return UnifiedSuggestionsInputsMerger.merge(
                mode: mode,
                text: text,
                hasUserInteractedWithText: hasUserInteractedWithText,
                search: .init(hasFavorites: hasFavorites(), hasMessages: hasMessages()),
                duckAI: duckAIState,
                duckAIEmptyState: self?.inputPlacement.duckAIEmptyState ?? .recentsOrLogo)
        }
        .eraseToAnyPublisher()
    }

    /// Lazily builds `DuckAISuggestionsSurfaceProvider`, relays its state into the merge input, and attaches
    /// it to the single host. No-op if already attached or duck.ai suggestions are disabled.
    private func attachDuckAISurfaceIfNeeded() {
        guard duckAISurface == nil,
              let host = unifiedSuggestionsHost,
              shouldAttachDuckAISurface,
              let dependencies = suggestionTrayDependencies else { return }

        let surface = DuckAISuggestionsSurfaceProvider(
            switchBarHandler: switchBarHandler,
            dependencies: dependencies,
            aiChatSettings: aiChatSettings,
            aiChatSyncCleaner: aiChatSyncCleaner,
            featureFlagger: featureFlagger,
            privacyConfigurationManager: privacyConfigurationManager,
            duckAiNativeStorageHandler: duckAiNativeStorageHandler
        )
        surface.delegate = self
        surface.statePublisher
            .sink { [weak self] in self?.duckAIStateRelay.send($0) }
            .store(in: &duckAIRelayCancellables)
        surface.attach(to: host, textPublisher: switchBarHandler.currentTextPublisher.eraseToAnyPublisher())
        duckAISurface = surface
    }

    /// Detaches the duck.ai surface and reverts the merge input to nil (no recents / nothing pending).
    private func detachDuckAISurfaceFromSingleHost() {
        guard let surface = duckAISurface else { return }
        if let host = unifiedSuggestionsHost { surface.detach(from: host) }
        duckAIRelayCancellables.removeAll()
        duckAIStateRelay.send(nil)
        duckAISurface = nil
    }

    private func makeSearchFavoritesController() -> NewTabPageViewController? {
        guard let dependencies = suggestionTrayDependencies else { return nil }
        let ntpDeps = dependencies.newTabPageDependencies
        let controller = NewTabPageViewController(
            isFocussedState: true,
            openedAfterIdle: sessionOpenedAfterIdle,
            tab: Tab(fireTab: dependencies.tabsModelProvider().shouldCreateFireTabs),
            interactionModel: ntpDeps.favoritesModel,
            homePageMessagesConfiguration: ntpDeps.homePageMessagesConfiguration,
            subscriptionDataReporting: ntpDeps.subscriptionDataReporting,
            newTabDialogFactory: ntpDeps.newTabDialogFactory,
            daxDialogsManager: ntpDeps.newTabDaxDialogManager,
            onboardingFlowProvider: ntpDeps.onboardingFlowProvider,
            faviconLoader: ntpDeps.faviconLoader,
            remoteMessagingActionHandler: ntpDeps.remoteMessagingActionHandler,
            remoteMessagingImageLoader: ntpDeps.remoteMessagingImageLoader,
            remoteMessagingPixelReporter: ntpDeps.remoteMessagingPixelReporter,
            appSettings: ntpDeps.appSettings,
            faviconsCache: ntpDeps.faviconsCache,
            subscriptionManager: ntpDeps.subscriptionManager,
            internalUserCommands: ntpDeps.internalUserCommands,
            floatingUIManager: floatingUIManager
        )
        if let tab = dependencies.tabsModelProvider().currentTab {
            controller.favoritesModel.expansionState = tab.favoritesExpansionState
        }
        controller.hideBorderView()
        // Route favorite taps / edits / tab actions to the host's delegate so they open like the
        // standalone NTP (the embedded controller has no owner to set this otherwise).
        controller.delegate = self
        // The host owns the mode-switching logo; legacy hatch and recents are fed into this NTP.
        controller.setLogoHidden(true)
        return controller
    }

    private func rebuildDuckAISuggestionsCoordinator() {
        guard duckAISurface != nil else { return }
        detachDuckAISurfaceFromSingleHost()
        attachDuckAISurfaceIfNeeded()
    }

    private func setupSubscriptions() {
        setupSwitchBarSubscriptions()
        setupFavoritesSubscriptions()
    }

    private func setupSwitchBarSubscriptions() {
        switchBarHandler.currentTextPublisher
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                guard let self else { return }
                self.refreshVisibleContent(animateContentUpdates: true)
            }
            .store(in: &cancellables)

    }

    private func updateLayoutForCurrentOrientation() {
        guard isUsingTopBarPosition != isAdjustedForTopBar else { return }
        isAdjustedForTopBar = isUsingTopBarPosition
        updateSingleHostTopOffset()
    }

    private func observeAddressBarPositionChanges() {
        NotificationCenter.default
            .publisher(for: AppUserDefaults.Notifications.addressBarPositionChanged)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.onAddressBarPositionChanged() }
            .store(in: &cancellables)
    }

    private func onAddressBarPositionChanged() {
        isUsingTopBarPosition = !forceBottomBarLayout && (appSettings.currentAddressBarPosition == .top || isLandscapeOrientation)
        updateLayoutForCurrentOrientation()
    }

    private func observeRemoteMessagesChanges() {
        guard let configuration = suggestionTrayDependencies?.newTabPageDependencies.homePageMessagesConfiguration,
              configuration.mode == .legacy else { return }

        notificationCancellable = NotificationCenter.default.publisher(for: RemoteMessagingStore.Notifications.remoteMessagesDidChange)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                guard let self else { return }
                self.refreshVisibleContent(animateContentUpdates: false)
            }
    }

    private func markNeedsVisibleRefresh() {
        needsVisibleRefresh = true
    }

    private func scheduleAnimation(_ animation: @escaping () -> Void, completion: ((UIViewAnimatingPosition) -> Void)? = nil) {
        if contentAnimator?.state == .stopped {
            contentAnimator = nil
        }

        let animator = self.contentAnimator ?? UIViewPropertyAnimator(duration: 0.4, dampingRatio: 0.73)
        contentAnimator = animator

        animator.addAnimations(animation)
        if let completion {
            animator.addCompletion(completion)
        }

        animator.startAnimation()
    }

    // MARK: - Action Handlers

    @objc private func handleSwipeDown() {
        onSwipeDownRequested?()
    }

    func setContentInset(top: CGFloat, bottom: CGFloat) {
        guard requestedContentInset.top != top || requestedContentInset.bottom != bottom else { return }
        requestedContentInset = (top, bottom)
        guard isContentActive else {
            markNeedsVisibleRefresh()
            return
        }
        applyRequestedContentInset()
    }

    func setBottomCardFloor(_ floor: CGFloat?) {
        guard bottomCardFloor != floor else { return }
        bottomCardFloor = floor
        unifiedSuggestionsHost?.setBottomCardFloor(floor)
    }

    func setContentInsetForDismiss(height: CGFloat) {
        dismissalContentInset = isUsingTopBarPosition ? (height, 0) : (0, height)
        applyRequestedContentInset()
    }

    func cancelContentInsetDismissal() {
        guard let dismissalContentInset else { return }
        // Hold the collapsed inset until the expanding bar pushes its own, so the content does not jump to a stale one first.
        requestedContentInset = dismissalContentInset
        self.dismissalContentInset = nil
        applyRequestedContentInset()
    }

    private func applyRequestedContentInset() {
        updateSingleHostTopOffset()

        chromeTopConstraint?.constant = pinnedChromeTopConstant
        updateFocusedContent()
        chromeHeightConstraint?.constant = currentChromeReservedHeight
        applyHostContentInsets()
        contentContainerView.layoutIfNeeded()
    }

    /// Refreshes derived bar chrome (the Duck.ai sync-promo) after a content/visibility change. The
    /// focused empty state itself now renders in the SwiftUI host, so there's no logo to update here.
    private func refreshSyncPromoIfActive() {
        guard isContentActive else {
            markNeedsVisibleRefresh()
            return
        }
        updateSyncPromo()
    }

    /// Shows the Duck.ai sync-promo card below the escape hatch in the not-typing state, mirroring
    /// the legacy Duck.ai suggestions header. Gated by the sync-promo manager + recents count.
    private func updateSyncPromo() {
        guard let promoViewModel = aiChatSyncPromoViewModel else { return }

        let isTyping = UnifiedSuggestionsInputsMerger.isTyping(text: switchBarHandler.currentText,
                                                              hasUserInteractedWithText: switchBarHandler.hasUserInteractedWithText)
        let shouldShow = switchBarHandler.currentToggleState == .aiChat
            && !switchBarHandler.isFireTab
            && (duckAISurface?.isAttached ?? false)
            && promoViewModel.shouldShowPromo(isQueryActive: isTyping, chatCount: duckAISurface?.recentsCount ?? 0)

        let wasVisible = isSyncPromoCardVisible
        isSyncPromoCardVisible = shouldShow
        updateFocusedContent()
        if wasVisible && !shouldShow {
            chromeHeightConstraint?.constant = currentChromeReservedHeight
            applyHostContentInsets()
            contentContainerView.layoutIfNeeded()
        }
        promoViewModel.recordImpressionIfNeeded(isVisibleContent: isContentActive, isPromoVisible: shouldShow)
    }

    private func handleSyncPromoCTATap() {
        if aiChatSyncPromoViewModel?.handleCTATap() == .requestSyncSetup {
            duckAISuggestionsDidRequestSyncSetup()
        }
        updateSyncPromo()
    }

    private func handleSyncPromoClose() {
        aiChatSyncPromoViewModel?.handleCloseTap()
        updateSyncPromo()
    }

    private enum Metrics {
        static let horizontalMarginForCompactLayout: CGFloat = 108
        static let backgroundColor = UIColor(designSystemColor: .panel)
        /// Brings the card's 8pt bottom margin up to the design's 12pt UTI bottom margin on the top bar
        /// (content then adds its own 6pt top → 18pt UTI→content, per Figma).
        static let topBarContentClearance: CGFloat = 4
        static let hatchTopInsetTopBar: CGFloat = 6
        static let hatchTopInsetBottomBar: CGFloat = 10
    }
}

private extension UnifiedInputContentContainerViewController {

    func setupFavoritesSubscriptions() {
        guard let favoritesViewModel = suggestionTrayDependencies?.favoritesViewModel else { return }

        favoritesViewModel.localUpdates
            .merge(with: favoritesViewModel.externalUpdates)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] in
                guard let self else { return }
                self.refreshVisibleContent(animateContentUpdates: false)
            }
            .store(in: &cancellables)
    }


    private func refreshVisibleContent(animateContentUpdates: Bool) {
        guard isContentActive else {
            markNeedsVisibleRefresh()
            return
        }

        needsVisibleRefresh = false

        let applyContentUpdates = {
            self.refreshSyncPromoIfActive()
            self.updateSingleHostTopOffset()
            self.applyRequestedContentInset()
            self.view.layoutIfNeeded()
        }

        let usesSpring = animateContentUpdates && !usesScrollableEscapeHatch
        if usesSpring {
            scheduleAnimation(applyContentUpdates)
        } else {
            applyContentUpdates()
        }
    }
}

// MARK: - DuckAISuggestionsSurfaceProviderDelegate

extension UnifiedInputContentContainerViewController: DuckAISuggestionsSurfaceProviderDelegate {

    func duckAISurfaceDidSelect(_ selection: DuckAISuggestionsSelection) {
        switch selection {
        case .chat(let chat): duckAISuggestionsDidSelectChat(chat)
        case .url(let suggestion): duckAISuggestionsDidSelectURL(suggestion)
        case .searchDuckDuckGo(let query): duckAISuggestionsDidSelectSearchDuckDuckGo(query: query)
        case .viewAllChats: delegate?.unifiedInputEditingStateDidSelectViewAllChats()
        }
    }

    func duckAISurfaceStateDidChange() {
        refreshSyncPromoIfActive()
    }

    func duckAISurfaceDidDeleteURLSuggestion() {
        // The deleted URL was removed from the shared history store; refresh Search so it doesn't
        // linger there (the gated search loader won't re-fetch on a plain mode toggle).
        searchLoader?.fetch(query: switchBarHandler.currentText)
    }

    func duckAISurfaceRequestsChatDeletionConfirmation(for chat: AIChatSuggestion,
                                                       onConfirm: @escaping () -> Void,
                                                       onCancel: @escaping () -> Void) {
        guard let source = unifiedSuggestionsContainerView ?? view else { return }
        FireConfirmationPresenter.presentFireConfirmation(suggestion: chat,
                                                          presenter: self,
                                                          source: source,
                                                          onCancel: onCancel,
                                                          onConfirm: onConfirm)
    }
}

// MARK: - Duck.ai suggestion selection handling

extension UnifiedInputContentContainerViewController {

    func duckAISuggestionsDidSelectChat(_ chat: AIChatSuggestion) {
        let pixel: Pixel.Event = chat.isPinned ? .aiChatRecentChatSelectedPinned : .aiChatRecentChatSelected
        PixelKit.fire(pixel, frequency: .dailyAndCount)
        PixelKit.fire(Pixel.Event.autocompleteDuckAIClickChatHistory)

        let url = aiChatSettings.aiChatURL.withChatID(chat.chatId)
        delegate?.unifiedInputEditingStateDidSelectChatHistory(url: url)
    }

    func duckAISuggestionsDidSelectURL(_ suggestion: Suggestion) {
        autocompletePixels.fireDuckAIClickPixel(for: suggestion)
        delegate?.unifiedInputEditingStateDidSelectSuggestion(suggestion)
    }

    func duckAISuggestionsDidSelectSearchDuckDuckGo(query: String) {
        delegate?.unifiedInputEditingStateDidSelectSearchDuckDuckGo(query: query)
        // Symmetric with Search-side "Ask privately" (which calls openAIChat with autoSend:true):
        // flip toggle to Search and submit the query in one step.
        switchBarHandler.setToggleState(.search)
        delegate?.unifiedInputEditingStateDidSubmitQuery(query)
    }

    func duckAISuggestionsDidRequestSyncSetup() {
        delegate?.unifiedInputEditingStateDidRequestSyncSetup()
    }

    /// Fires the click pixels for a tapped Search-surface suggestion. Shared with the iPad popover
    /// (`SuggestionTrayViewController`) so both surfaces report the same set.
    private func fireSearchSuggestionClickPixel(for suggestion: Suggestion) {
        autocompletePixels.fireClickPixels(
            for: suggestion,
            isExperimentalAIChatExperience: aiChatSettings.isAIChatSearchInputUserSettingsEnabled,
            aiChatDiscoveryParameters: featureDiscovery.addToParams([:], forFeature: .aiChat),
            resubmitOfPrompt: suggestion.searchQueryText.flatMap { resubmitDelayOfSearch?($0) })
    }
}

// MARK: - NewTabPageControllerDelegate

/// Forwards the embedded favorites NTP's actions to the host's delegate so favorites open / edit /
/// switch-tab exactly like the standalone NTP.
extension UnifiedInputContentContainerViewController: NewTabPageControllerDelegate {

    func newTabPageDidSelectFavorite(_ controller: any NewTabPage, favorite: BookmarkEntity) {
        delegate?.unifiedInputEditingStateDidSelectFavorite(favorite)
    }

    func newTabPageDidEditFavorite(_ controller: any NewTabPage, favorite: BookmarkEntity) {
        delegate?.unifiedInputEditingStateDidEditFavorite(favorite)
    }

    func newTabPageDidRequestSwitchToTab(_ controller: any NewTabPage, tab: Tab) {
        delegate?.unifiedInputEditingStateDidRequestSwitchTab(tab)
    }

    func newTabPageDidRequestTabSwitcher(_ controller: any NewTabPage) {
        delegate?.unifiedInputEditingStateDidRequestTabSwitcher()
    }

    func newTabPageDidRequestFaviconsFetcherOnboarding(_ controller: any NewTabPage) {}

    func newTabPageDidDismissDuckAIExperimentCompletion(_ controller: NewTabPageViewController) {}
}
