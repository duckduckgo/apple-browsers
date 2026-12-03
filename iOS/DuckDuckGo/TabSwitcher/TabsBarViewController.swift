//
//  TabsBarViewController.swift
//  DuckDuckGo
//
//  Copyright © 2020 DuckDuckGo. All rights reserved.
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
import Combine
import Core
import FoundationExtensions
import DesignResourcesKit
import DesignResourcesKitIcons
import BrowserServicesKit
import AIChat
import Persistence
import PrivacyConfig
import FeatureFlags_iOS
import PixelKit

protocol TabsBarDelegate: NSObjectProtocol {
    
    func tabsBar(_ controller: TabsBarViewController, didSelectTabAtIndex index: Int)
    func tabsBar(_ controller: TabsBarViewController, didRemoveTabAtIndex index: Int)
    func tabsBar(_ controller: TabsBarViewController, didRequestCloseOtherTabsForTabAtIndex index: Int)
    func tabsBarDidRequestNewTab(_ controller: TabsBarViewController)
    func tabsBarDidRequestForgetAll(_ controller: TabsBarViewController, fireRequest: FireRequest)
    func tabsBarDidRequestFireEducationDialog(_ controller: TabsBarViewController)
    func tabsBarDidRequestTabSwitcher(_ controller: TabsBarViewController)
    func tabsBarDidRequestNewFireTab(_ controller: TabsBarViewController)
    func tabsBarDidRequestNewNormalTab(_ controller: TabsBarViewController)
    func tabsBarDidRequestNewChat(_ controller: TabsBarViewController)
    func tabsBarDidRequestAIChat(_ controller: TabsBarViewController)
    func tabsBarDidRequestToggleAIChatContextualSheet(_ controller: TabsBarViewController)
    func tabsBarDidPressAIChatMenuButton(_ controller: TabsBarViewController)
    func tabsBarDidRequestOpenAISettings(_ controller: TabsBarViewController)
    func tabsBarDidRequestOpenDataClearingSettings(_ controller: TabsBarViewController)
    /// False while a flow owns the Fire sheet (Duck.ai Fire onboarding), so it can't be left via Settings.
    func tabsBarOffersDataClearingSettings(_ controller: TabsBarViewController) -> Bool
    func tabsBarDidRequestDismissContextualSheet(_ controller: TabsBarViewController, completion: @escaping () -> Void)

}

class TabsBarViewController: UIViewController {

    public static let viewDidLayoutNotification = Notification.Name("com.duckduckgo.app.TabsBarViewControllerViewDidLayout")
    
    struct Constants {

        static let buttonWidth: CGFloat = 44
        static let buttonHeight: CGFloat = 40
        static let stackSpacing: CGFloat = 12
        static let addTabButtonGap: CGFloat = 6
        static let minItemWidth: CGFloat = 120
        static let maxItemWidthFraction: CGFloat = 0.33
        static let narrowMaxItemWidthFraction: CGFloat = 0.5
        static let leadingInset: CGFloat = 16
        /// Wider than `leadingInset` so the active tab's flare clears the rounded address bar corner below.
        static let firstTabLeadingMargin: CGFloat = 24
        /// Active-tab bottom fillet size (Figma spec).
        static let tabRampSize = CGSize(width: 10, height: 10)
        static let windowControlsTabGap: CGFloat = 16
        static let aiChatMenuButtonCornerRadius: CGFloat = 9
        static let aiChatMenuButtonImagePadding: CGFloat = 6
        static let aiChatMenuButtonContentInsets = NSDirectionalEdgeInsets(top: 6, leading: 10, bottom: 6, trailing: 10)
    }
    
    enum NewTabType {
        case normal
        case fire
        case currentMode
    }
    
    private let tabsBarView = TabsBarView()

    var collectionView: UICollectionView { tabsBarView.collectionView }
    var buttonsStack: UIStackView { tabsBarView.buttonsStack }
    var buttonsBackground: UIView { tabsBarView.buttonsBackground }

    private var addTabButtonLeadingConstraint: NSLayoutConstraint?
    private var currentLayout: TabsBarLayout?
    private var draggedTabOriginalFrame: CGRect?
    private var draggedTabGrabOffset: CGFloat = 0
    private weak var draggedTabCell: TabsBarCell?
    private weak var reorderDropSession: UIDropSession?
    private weak var tabAwaitingSelection: Tab?
    private var animatesSelectionReveal = false

    // Opaque backdrop so tabs scrolling under the sticky button don't show through it.
    private let addTabButtonBackground = UIView()

    // Draws the active tab's flared background; the callbacks below forward to it.
    private lazy var flareBackground = TabFlareBackgroundController(
        collectionView: collectionView,
        topCornerRadius: TabsBarCell.cornerRadius,
        rampSize: Constants.tabRampSize,
        currentIndex: { [weak self] in self?.currentIndex },
        fillColor: { ThemeManager.shared.currentTheme.omniBarBackgroundColor }
    )

    func setCurrentTabSelectionAlpha(_ alpha: CGFloat) {
        flareBackground.hideAlpha = alpha.clamped(to: 0...1)
    }

    lazy var fireButton: UIButton = {
        let button = createButton(image: DesignSystemImages.Glyphs.Size24.fireSolid)
        button.accessibilityIdentifier = "Browser.Toolbar.Button.Fire"
        return button
    }()

    /// The Duck.ai and Fire buttons, in their order here. They move to the address bar row while the tabs sidebar
    /// stands in for this bar, and keep their actions, menus and state.
    var lendableButtons: [UIView] { duckAIButtons + [fireButton] }
    private var duckAIButtons: [UIView] { [aiChatChip, aiChatMenuButton] }

    /// The Duck.ai button this bar shows now (the chip or the menu button); nil when Duck.ai is off.
    var visibleDuckAIButton: UIView? {
        duckAIButtons.first { !$0.isHidden }
    }

    /// What tapping the visible Duck.ai button does, for a menu that stands in for it.
    func performDuckAIButtonAction() {
        if !aiChatChip.isHidden {
            aiChatChip.textButton.sendActions(for: .touchUpInside)
        } else if !aiChatMenuButton.isHidden {
            aiChatMenuButton.sendActions(for: .touchUpInside)
        }
    }
    private var isAIChatMenuButtonIconOnly = false
    private var aiChatMenuButtonHasContextualSession = false
    private var aiChatMenuButtonIconOnlyWidth: NSLayoutConstraint?

    /// Puts the Fire button and the Duck.ai buttons, each when asked, at the start of `stack`; the rest stay here.
    /// - Parameter iconOnlyDuckAI: For a row too narrow for the "Duck.ai" pill: the menu button shows just its icon,
    ///   styled like its neighbours, rather than wrapping or clipping its title.
    func lendButtons(to stack: UIStackView, includingFire: Bool = true, includingDuckAI: Bool, iconOnlyDuckAI: Bool) {
        setAIChatMenuButtonIconOnly(iconOnlyDuckAI)
        let lent = (includingDuckAI ? duckAIButtons : []) + (includingFire ? [fireButton] : [])
        guard lendableButtons.map({ $0.superview === stack }) != lendableButtons.map({ button in lent.contains { $0 === button } }) else { return }
        reclaimLentButtons()
        setAIChatMenuButtonIconOnly(iconOnlyDuckAI)
        // The address field gives way to the Duck.ai labels, so they keep their natural width and never wrap or clip.
        aiChatChip.textButton.setContentCompressionResistancePriority(.required, for: .horizontal)
        aiChatMenuButton.setContentCompressionResistancePriority(.required, for: .horizontal)
        lent.reversed().forEach { stack.insertArrangedSubview($0, at: 0) }
    }

    func reclaimLentButtons() {
        guard isViewLoaded else { return }
        setAIChatMenuButtonIconOnly(false)
        lendableButtons.enumerated().forEach { index, button in
            guard button.superview !== buttonsStack else { return }
            buttonsStack.insertArrangedSubview(button, at: min(index, buttonsStack.arrangedSubviews.count))
        }
    }

    lazy var addTabButton: UIButton = {
        createButton(image: DesignSystemImages.Glyphs.Size24.add)
    }()

    lazy var aiChatChip: DuckAIChromeChipView = {
        let chip = DuckAIChromeChipView()
        // Hidden until updateAIChatButtonVisibility() runs (viewWillAppear / settings change).
        // Prevents a brief visible-then-hidden flicker if the flag or per-shortcut preference is off.
        chip.isHidden = true
        return chip
    }()

    lazy var aiChatMenuButton: UIButton = {
        var config = UIButton.Configuration.plain()
        config.title = UserText.actionOpenAIChat
        config.image = Self.aiChatMenuButtonGlyph(hasContextualSession: false)
        config.imagePadding = Constants.aiChatMenuButtonImagePadding
        config.contentInsets = Constants.aiChatMenuButtonContentInsets
        config.baseForegroundColor = UIColor(designSystemColor: .textPrimary)
        config.background.backgroundColor = UIColor(designSystemColor: .controlsFillPrimary)
        config.background.cornerRadius = Constants.aiChatMenuButtonCornerRadius
        config.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { incoming in
            var outgoing = incoming
            outgoing.font = UIFont.preferredFont(forTextStyle: .body,
                                                 compatibleWith: UITraitCollection(preferredContentSizeCategory: .large))
            return outgoing
        }
        let button = UIButton(configuration: config)
        button.isPointerInteractionEnabled = true
        button.isHidden = true
        button.accessibilityLabel = UserText.accessibilityLabelOpenAIChat
        button.accessibilityIdentifier = "Browser.TabsBar.AIChatMenuButton"
        return button
    }()

    weak var delegate: TabsBarDelegate?
    var tabManager: TabManaging?
    var historyManager: HistoryManaging?
    var fireproofing: Fireproofing?
    var aiChatSettings: AIChatSettingsProvider?
    var featureFlagger: FeatureFlagger? {
        didSet {
            registerForFeatureFlagChanges()
        }
    }
    var keyValueStore: ThrowingKeyValueStoring?
    var daxDialogsManager: DaxDialogsManaging?
    var fireModeCapability: FireModeCapable? {
        didSet {
            configureTabSwitcherLongPressMenu()
            configureAddTabButtonLongPressMenu()
        }
    }
    private weak var tabsModel: TabsModelManaging?

    private lazy var tabSwitcherButton: TabSwitcherStaticButton = TabSwitcherStaticButton(showMenuOnLongPress: false)

    private var cancellables = Set<AnyCancellable>()

    var tabsCount: Int {
        return tabsModel?.count ?? 0
    }
    
    var hasUnread: Bool {
        return tabsModel?.hasUnread ?? false
    }
    
    var currentIndex: Int? {
        return tabsModel?.currentIndex
    }

    init() {
        super.init(nibName: nil, bundle: nil)
    }

    static func create() -> TabsBarViewController {
        TabsBarViewController()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func loadView() {
        view = tabsBarView
    }
    
    override func viewDidLoad() {
        super.viewDidLoad()

        setUpSubviews()
        decorate()
        enableInteractionsWithPointer()
        registerForAIChatSettingsChanges()
        NotificationCenter.default.publisher(for: UIApplication.didBecomeActiveNotification)
            .sink { [weak self] _ in self?.refreshVisibleCellStyles() }
            .store(in: &cancellables)
    }

    private func setUpSubviews() {

        collectionView.clipsToBounds = true
        collectionView.delegate = self
        collectionView.dataSource = self
        (collectionView.collectionViewLayout as? TabsBarCollectionViewLayout)?.currentIndex = { [weak self] in self?.currentIndex }
        collectionView.dragDelegate = self
        collectionView.dropDelegate = self
        collectionView.dragInteractionEnabled = true
        let tabClick = UITapGestureRecognizer(target: self, action: #selector(selectTabWithPointer))
        tabClick.delegate = self
        collectionView.addGestureRecognizer(tabClick)
        // Prefetching can drop a still-visible cell during a fast scroll and not re-display it
        // (a gap). Prefetching gains are marginal here and on top of that we're not handling it properly (no willDisplay).
        collectionView.isPrefetchingEnabled = false
        collectionView.register(TabsBarCell.self, forCellWithReuseIdentifier: TabsBarCell.reuseIdentifier)

        // Insert the flare overlay and reserve room for the leftmost tab's fillet (collection leading
        // is pulled in to match).
        flareBackground.update()
        collectionView.contentInset.left = Constants.tabRampSize.width

        addTabButton.setImage(DesignSystemImages.Glyphs.Size24.add, for: .normal)
        fireButton.setImage(DesignSystemImages.Glyphs.Size24.fireSolid, for: .normal)

        buttonsStack.spacing = Constants.stackSpacing
        buttonsStack.alignment = .center

        buttonsStack.addArrangedSubview(aiChatChip)
        buttonsStack.addArrangedSubview(aiChatMenuButton)
        buttonsStack.addArrangedSubview(fireButton)
        buttonsStack.addArrangedSubview(tabSwitcherButton)

        // Not in buttonsStack: its position is computed per tab count, see recomputeItemSize()/TabsBarLayout.
        addTabButtonBackground.translatesAutoresizingMaskIntoConstraints = false
        addTabButton.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(addTabButtonBackground)
        view.addSubview(addTabButton)
        let leadingConstraint = addTabButton.leadingAnchor.constraint(equalTo: collectionView.leadingAnchor)
        addTabButtonLeadingConstraint = leadingConstraint
        NSLayoutConstraint.activate([
            leadingConstraint,
            addTabButton.centerYAnchor.constraint(equalTo: view.centerYAnchor),

            addTabButtonBackground.leadingAnchor.constraint(equalTo: addTabButton.leadingAnchor),
            addTabButtonBackground.trailingAnchor.constraint(equalTo: addTabButton.trailingAnchor),
            addTabButtonBackground.topAnchor.constraint(equalTo: view.topAnchor),
            addTabButtonBackground.bottomAnchor.constraint(equalTo: view.bottomAnchor)
        ])

        addTabButton.addTarget(self, action: #selector(onNewTabPressed), for: .touchUpInside)
        aiChatChip.textButton.addTarget(self, action: #selector(onAIChatPressed), for: .touchUpInside)
        aiChatChip.iconButton.addTarget(self, action: #selector(onAIChatContextualSheetIconPressed), for: .touchUpInside)
        aiChatMenuButton.addTarget(self, action: #selector(onAIChatMenuButtonPressed), for: .touchUpInside)
        configureAIChatChipMenu()
        fireButton.addTarget(self, action: #selector(onFireButtonPressed), for: .touchUpInside)
        tabSwitcherButton.delegate = self

        // Set width and height for all icon buttons
        // Width is set to 44 to properly align with OmniBar buttons that are displayed below
        [addTabButton, fireButton, tabSwitcherButton].forEach { button in
            button.heightAnchor.constraint(equalToConstant: Constants.buttonHeight).isActive = true
            button.widthAnchor.constraint(equalToConstant: Constants.buttonWidth).isActive = true
        }
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        tabSwitcherButton.layoutSubviews()
        reloadData()
        updateAIChatButtonVisibility()
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        tabAwaitingSelection = nil
    }

    private func registerForAIChatSettingsChanges() {
        NotificationCenter.default.publisher(for: .aiChatSettingsChanged)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                self?.updateAIChatButtonVisibility()
            }
            .store(in: &cancellables)
    }

    private func registerForFeatureFlagChanges() {
        // The chrome shortcut flag is .internalOnly, so flipping internal-user state at runtime
        // (debug menu) changes visibility — react to it without requiring an app restart.
        featureFlagger?.internalUserDecider.isInternalUserPublisher
            .dropFirst()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                self?.updateAIChatButtonVisibility()
            }
            .store(in: &cancellables)

        guard let overridesHandler = featureFlagger?.localOverrides?.actionHandler as? FeatureFlagOverridesPublishingHandler<FeatureFlag> else {
            return
        }
        overridesHandler.flagDidChangePublisher
            .filter { $0.0 == .aiChatChromeShortcutIPad || $0.0 == .aiChatChromeMenuButtonIPad }
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                self?.updateAIChatButtonVisibility()
            }
            .store(in: &cancellables)
    }

    private func updateAIChatButtonVisibility() {
        guard let featureFlagger, let aiChatSettings else {
            aiChatChip.isHidden = true
            aiChatMenuButton.isHidden = true
            return
        }
        let shortcutEnabled = aiChatSettings.isAIChatTabBarUserSettingsEnabled
        let showsMenuButton = DuckAIChromeShortcutVisibility.isChromeMenuButtonVisible(
            featureFlagger: featureFlagger,
            isTabBarShortcutEnabled: shortcutEnabled
        )
        aiChatMenuButton.isHidden = !showsMenuButton

        let showDuckAIButton = aiChatSettings.isAIChatTabBarDuckAIButtonVisible
        let showContextualSheetButton = aiChatSettings.isAIChatTabBarContextualSheetButtonVisible
        aiChatChip.isHidden = showsMenuButton || !DuckAIChromeShortcutVisibility.isChromeButtonVisible(
            featureFlagger: featureFlagger,
            isTabBarShortcutEnabled: shortcutEnabled,
            isDuckAIButtonVisible: showDuckAIButton,
            isContextualSheetButtonVisible: showContextualSheetButton
        )
        aiChatChip.setTextVisible(showDuckAIButton)
        aiChatChip.setIconVisible(showContextualSheetButton)
    }

    /// Pushes per-tab state into the chip. Called by `MainViewController` when the
    /// current tab changes or its contextual sheet is presented/dismissed.
    func updateAIChatChipState(isContextualSheetPresented: Bool) {
        aiChatChip.setSheetState(isContextualSheetPresented ? .open : .closed)
    }

    /// Mirrors the iPhone address-bar glyph so the pill and that button never disagree.
    func updateAIChatMenuButtonForContextualChat(hasContextualSession: Bool) {
        aiChatMenuButtonHasContextualSession = hasContextualSession
        aiChatMenuButton.configuration?.image = Self.aiChatMenuButtonGlyph(hasContextualSession: hasContextualSession,
                                                                          iconOnly: isAIChatMenuButtonIconOnly)
    }

    private static func aiChatMenuButtonGlyph(hasContextualSession: Bool, iconOnly: Bool = false) -> UIImage {
        let glyph = switch (hasContextualSession, iconOnly) {
        case (true, true): DesignSystemImages.Glyphs.Size24.aiChatDown
        case (false, true): DesignSystemImages.Glyphs.Size24.aiChat
        case (true, false): DesignSystemImages.Glyphs.Size16.aiChatDown
        case (false, false): DesignSystemImages.Glyphs.Size16.aiChat
        }
        return glyph.withRenderingMode(.alwaysTemplate)
    }

    /// The pill's title, fill and insets go, and it takes its neighbours' 44pt width and 24pt glyph.
    private func setAIChatMenuButtonIconOnly(_ iconOnly: Bool) {
        guard iconOnly != isAIChatMenuButtonIconOnly, var config = aiChatMenuButton.configuration else { return }
        isAIChatMenuButtonIconOnly = iconOnly
        config.title = iconOnly ? nil : UserText.actionOpenAIChat
        config.image = Self.aiChatMenuButtonGlyph(hasContextualSession: aiChatMenuButtonHasContextualSession, iconOnly: iconOnly)
        config.imagePadding = iconOnly ? 0 : Constants.aiChatMenuButtonImagePadding
        config.contentInsets = iconOnly ? .zero : Constants.aiChatMenuButtonContentInsets
        config.background.backgroundColor = iconOnly ? .clear : UIColor(designSystemColor: .controlsFillPrimary)
        aiChatMenuButton.configuration = config
        if aiChatMenuButtonIconOnlyWidth == nil {
            aiChatMenuButtonIconOnlyWidth = aiChatMenuButton.widthAnchor.constraint(equalToConstant: Constants.buttonWidth)
        }
        aiChatMenuButtonIconOnlyWidth?.isActive = iconOnly
    }

    @objc private func onFireButtonPressed() {
        
        func showClearDataAlert() {
            guard let tabManager, let daxDialogsManager else {
                assertionFailure("TabsBarViewController is not configured properly. Check MainViewController.loadTabsBarIfNeeded()")
                return
            }
            let presenter = FireConfirmationPresenter()
            presenter.presentFireConfirmation(
                on: self,
                attachPopoverTo: fireButton,
                tabViewModel: tabManager.viewModelForCurrentTab(),
                pixelSource: .browsing,
                fireContext: .default(daxDialogsManager: daxDialogsManager),
                isSingleTab: tabManager.currentTabsModel.count == 1,
                browsingMode: tabManager.currentBrowsingMode,
                onConfirm: { [weak self] fireRequest in
                    guard let self = self else { return }
                    self.delegate?.tabsBarDidRequestForgetAll(self, fireRequest: fireRequest)
                },
                onCancel: { },
                onOpenSettings: delegate?.tabsBarOffersDataClearingSettings(self) == true ? { [weak self] in
                    guard let self else { return }
                    self.delegate?.tabsBarDidRequestOpenDataClearingSettings(self)
                } : nil
            )
        }

        delegate?.tabsBarDidRequestFireEducationDialog(self)
        delegate?.tabsBarDidRequestDismissContextualSheet(self) {
            showClearDataAlert()
        }
    }

    @objc private func onNewTabPressed() {
        PixelKit.fire(Pixel.Event.tabBarNewTab, frequency: .dailyAndCount)
        requestNewTab(type: .currentMode)
    }

    @objc private func onAIChatPressed() {
        PixelKit.fire(Pixel.Event.openAIChatFromNavigationBarShortcut, frequency: .dailyAndCount)
        delegate?.tabsBarDidRequestAIChat(self)
    }

    @objc private func onAIChatContextualSheetIconPressed() {
        if aiChatChip.sheetState == .closed {
            PixelKit.fire(Pixel.Event.aiChatNavigationBarContextualSheetOpened, frequency: .dailyAndCount)
        }
        delegate?.tabsBarDidRequestToggleAIChatContextualSheet(self)
    }

    @objc private func onAIChatMenuButtonPressed() {
        delegate?.tabsBarDidPressAIChatMenuButton(self)
    }

    func refresh(tabsModel: TabsModelManaging?, scrollToSelected: Bool = false) {
        self.tabsModel = tabsModel
        recomputeItemSize()
        reloadData()
        fireUsageDailyPixels()
        if scrollToSelected { scrollToSelectedTab() }
    }

    /// Restyles visible cells in place instead of reloading (a reload recycles cells hosting the pointer
    /// effect and flashes the hover highlight on the wrong tab). Falls back to `refresh` on add/remove.
    func refreshStyleInPlace(tabsModel: TabsModelManaging?, scrollToSelected: Bool = false) {
        guard let tabsModel, tabsModel.count == collectionView.numberOfItems(inSection: 0) else {
            refresh(tabsModel: tabsModel, scrollToSelected: scrollToSelected)
            return
        }
        self.tabsModel = tabsModel
        if animatesSelectionReveal, let currentIndex {
            // The page has already switched; animate only the strip's new selection and reveal.
            UIView.animate(withDuration: UIAccessibility.isReduceMotionEnabled ? 0 : 0.18,
                           delay: 0, options: [.curveEaseOut, .beginFromCurrentState, .allowUserInteraction]) {
                self.refreshVisibleCellStyles()
                if scrollToSelected { self.scrollToTab(at: IndexPath(item: currentIndex, section: 0), animated: false) }
                self.collectionView.layoutIfNeeded()
            }
        } else {
            refreshVisibleCellStyles()
            if scrollToSelected { scrollToSelectedTab() }
        }
        refreshTabSwitcherButton()
    }

    /// Deletes one cell instead of reloading, so surviving cells keep their pointer state. Must run
    /// before `updateCurrentTab()` on the close path so the follow-up restyle stays in place.
    func removeTab(at index: Int, tabsModel: TabsModelManaging?) {
        let displayedCount = collectionView.numberOfItems(inSection: 0)
        guard let tabsModel, index < displayedCount, tabsModel.count == displayedCount - 1 else {
            refresh(tabsModel: tabsModel, scrollToSelected: true)
            return
        }
        self.tabsModel = tabsModel
        // deleteItems animates by default; suppress it to match reloadData()'s instant update.
        UIView.performWithoutAnimation {
            collectionView.deleteItems(at: [IndexPath(item: index, section: 0)])
        }
        recomputeItemSize()
        refreshVisibleCellStyles()
        refreshTabSwitcherButton()
    }

    private func refreshTabSwitcherButton() {
        tabSwitcherButton.isAccessibilityElement = true
        tabSwitcherButton.accessibilityLabel = UserText.tabSwitcherAccessibilityLabel
        tabSwitcherButton.accessibilityHint = UserText.numberOfTabs(tabsCount)
        tabSwitcherButton.tabCount = tabsCount
        tabSwitcherButton.isFireMode = (tabManager?.currentBrowsingMode ?? .normal) == .fire
        tabSwitcherButton.hasUnread = hasUnread
    }

    private func scrollToSelectedTab() {
        DispatchQueue.main.async {
            guard let currentIndex = self.currentIndex else { return }
            self.scrollToTab(at: IndexPath(row: currentIndex, section: 0))
        }
    }

    private func scrollToTab(at indexPath: IndexPath, animated: Bool = true) {
        // Reveal the tab's original position with a glimpse of any neighbors beyond it.
        guard let layout = collectionView.collectionViewLayout as? TabsBarCollectionViewLayout,
              let frame = layout.frameForRevealingItem(at: indexPath) else { return }
        collectionView.scrollRectToVisible(frame, animated: animated)
    }

    /// After a resize/rotation reflows the strip, nudge the current tab fully into view, but only if
    /// it ended up partially clipped. If it's already fully visible there's nothing to do; if the
    /// user had scrolled it entirely out of view, their scroll position is left untouched.
    func scrollCurrentTabIntoView() {
        DispatchQueue.main.async {
            guard let currentIndex = self.currentIndex else { return }
            let indexPath = IndexPath(row: currentIndex, section: 0)
            guard self.isPartiallyClipped(at: indexPath) else { return }
            self.scrollToTab(at: indexPath)
        }
    }

    /// Excludes the sticky button's reserved contentInset, else a tab under it reads as "visible".
    private func isPartiallyClipped(at indexPath: IndexPath) -> Bool {
        guard let attributes = collectionView.layoutAttributesForItem(at: indexPath) else { return false }
        if indexPath.item != currentIndex,
           let layout = collectionView.collectionViewLayout as? TabsBarCollectionViewLayout,
           layout.unpinnedFrameForItem(at: indexPath) != attributes.frame {
            return true
        }
        let visibleSize = CGSize(
            width: collectionView.bounds.width - collectionView.contentInset.right,
            height: collectionView.bounds.height
        )
        let visibleRect = CGRect(origin: collectionView.contentOffset, size: visibleSize)
        return visibleRect.intersects(attributes.frame) && !visibleRect.contains(attributes.frame)
    }

    private func recomputeItemSize() {
        let stripWidth = collectionView.frame.size.width
        guard stripWidth > 0 else { return }
        let leadingContentInset = collectionView.contentInset.left
        let availableStripWidth = max(0, stripWidth - leadingContentInset)

        let layout = TabsBarLayout(
            stripWidth: availableStripWidth,
            tabsCount: tabsCount,
            minItemWidth: Constants.minItemWidth,
            maxItemWidth: maxItemWidth(forStripWidth: availableStripWidth),
            buttonWidth: Constants.buttonWidth,
            buttonGap: Constants.addTabButtonGap
        )
        currentLayout = layout

        if let flowLayout = collectionView.collectionViewLayout as? UICollectionViewFlowLayout, tabsCount > 0 {
            flowLayout.itemSize = CGSize(width: layout.itemWidth, height: view.frame.size.height)
        }
        // Room before the add button so the last tab's trailing fillet clears its opaque backdrop.
        let rampWidth = Constants.tabRampSize.width
        let trailingFilletRoom = layout.isFloored ? 0 : max(0, rampWidth - Constants.addTabButtonGap)
        addTabButtonLeadingConstraint?.constant = layout.addTabButtonLeadingOffset + leadingContentInset + trailingFilletRoom
        collectionView.contentInset.right = layout.addTabButtonContentInsetRight + (layout.isFloored ? rampWidth : 0)
    }

    /// Half the strip, but in landscape also capped at a third of the full-screen strip so a resize
    /// to full width eases to a third instead of snapping.
    private func maxItemWidth(forStripWidth availableWidth: CGFloat) -> CGFloat {
        let half = availableWidth * Constants.narrowMaxItemWidthFraction
        guard let window = view.window, let windowScene = window.windowScene,
              windowScene.interfaceOrientation.isLandscape else {
            return half
        }
        let chrome = window.bounds.width - availableWidth
        let screenBounds = windowScene.screen.bounds
        let landscapeFullStripWidth = max(screenBounds.width, screenBounds.height) - chrome
        return min(half, landscapeFullStripWidth * Constants.maxItemWidthFraction)
    }

    /// Once-per-day baseline snapshots: open-tab count (bucketed) and whether the strip overflows
    /// (scroll required). DailyPixel dedupes per day, so these capture the first qualifying state of the day.
    private func fireUsageDailyPixels() {
        guard tabsCount > 0 else { return }

        if let tabCountBucket = TabSwitcherOpenDailyPixel.tabCountBucket(forCount: tabsCount) {
            PixelKit.fire(Pixel.Event.tabBarOpenTabCountDaily, frequency: .legacyDailyNoSuffix, options: .parameters(["tab_count": tabCountBucket]))
        }

        if isStripOverflowing {
            PixelKit.fire(Pixel.Event.tabBarOverflowDaily, frequency: .legacyDailyNoSuffix)
        }
    }

    /// True when tabs are floored at min width so the strip scrolls. Inactive tabs then hide the close
    /// button (kept on the active tab, revealed on pointer hover); touch closes the rest via long press.
    private var isStripOverflowing: Bool {
        currentLayout?.isFloored ?? false
    }

    private func reloadData() {
        tabAwaitingSelection = nil
        collectionView.reloadData()
        refreshTabSwitcherButton()
        collectionView.layoutIfNeeded()
        flareBackground.update()
    }

    func backgroundTabAdded() {
        recomputeItemSize()
        reloadData()
        tabSwitcherButton.animateUpdate {
            self.tabSwitcherButton.tabCount = self.tabsCount
        }
    }

    func reloadCell(for tab: Tab) {
        guard let index = tabsModel?.indexOf(tab: tab) else { return }
        let indexPath = IndexPath(item: index, section: 0)
        guard collectionView.indexPathsForVisibleItems.contains(indexPath) else { return }
        collectionView.reloadItems(at: [indexPath])
    }

    private func enableInteractionsWithPointer() {
        fireButton.isPointerInteractionEnabled = true
        addTabButton.isPointerInteractionEnabled = true
        tabSwitcherButton.pointer?.frame.size.width = 34
    }
    
    private func requestNewTab(type: NewTabType) {
        switch type {
        case .normal:
            delegate?.tabsBarDidRequestNewNormalTab(self)
        case .fire:
            delegate?.tabsBarDidRequestNewFireTab(self)
        case .currentMode:
            delegate?.tabsBarDidRequestNewTab(self)
        }
        scrollToSelectedTab()
    }

    private func requestNewChat() {
        delegate?.tabsBarDidRequestNewChat(self)
    }

    private func configureTabSwitcherLongPressMenu() {
        tabSwitcherButton.showMenuOnLongPress = fireModeCapability?.isFireModeEnabled ?? false
    }

    private func configureAddTabButtonLongPressMenu() {
        guard fireModeCapability?.isFireModeEnabled ?? false else {
            addTabButton.menu = nil
            return
        }

        addTabButton.menu = NewTabLongPressMenu.make(source: .tabsBar, actions: .init(
            onNewFireTab: { [weak self] in self?.requestNewTab(type: .fire) },
            onNewTab: { [weak self] in self?.requestNewTab(type: .normal) },
            onNewChat: { [weak self] in self?.requestNewChat() },
            isNewChatAvailable: { [weak self] in self?.isNewChatAvailable ?? false }
        ))
        addTabButton.showsMenuAsPrimaryAction = false
    }

    private func configureAIChatChipMenu() {
        let menu = makeAIChatChipMenu()
        aiChatChip.textButton.menu = menu
        aiChatChip.textButton.showsMenuAsPrimaryAction = false
        aiChatChip.iconButton.menu = menu
        aiChatChip.iconButton.showsMenuAsPrimaryAction = false
        aiChatChip.addInteraction(UIContextMenuInteraction(delegate: self))
    }

    private func makeAIChatChipMenu() -> UIMenu {
        UIMenu(children: [
            UIDeferredMenuElement.uncached { [weak self] completion in
                PixelKit.fire(Pixel.Event.aiChatNavigationBarShortcutMenuOpened, frequency: .dailyAndCount)
                let duckAIVisible = self?.aiChatSettings?.isAIChatTabBarDuckAIButtonVisible ?? true
                let sheetVisible = self?.aiChatSettings?.isAIChatTabBarContextualSheetButtonVisible ?? true
                completion([
                    UIAction(title: duckAIVisible ? UserText.actionHideAIChatDuckAIButton : UserText.actionShowAIChatDuckAIButton) { [weak self] _ in
                        if duckAIVisible {
                            PixelKit.fire(Pixel.Event.aiChatNavigationBarShortcutMenuHideTapped, frequency: .dailyAndCount)
                        }
                        self?.aiChatSettings?.setAIChatTabBarDuckAIButtonVisible(!duckAIVisible)
                    },
                    UIAction(title: sheetVisible ? UserText.actionHideAIChatContextualSheetButton : UserText.actionShowAIChatContextualSheetButton) { [weak self] _ in
                        if sheetVisible {
                            PixelKit.fire(Pixel.Event.aiChatNavigationBarShortcutMenuHideTapped, frequency: .dailyAndCount)
                        }
                        self?.aiChatSettings?.setAIChatTabBarContextualSheetButtonVisible(!sheetVisible)
                    },
                    UIAction(title: UserText.actionOpenAISettings) { [weak self] _ in
                        guard let self else { return }
                        PixelKit.fire(Pixel.Event.aiChatNavigationBarShortcutMenuOpenSettingsTapped, frequency: .dailyAndCount)
                        self.delegate?.tabsBarDidRequestOpenAISettings(self)
                    }
                ])
            }
        ])
    }

    private func createButton(image: UIImage) -> UIButton {
        let button = BrowserChromeButton()
        button.setImage(image)
        return button
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        updateWindowControlsInsetIfNeeded()
        // Catches layout passes (e.g. the first one) that land before refresh()/backgroundTabAdded().
        recomputeItemSize()
        flareBackground.update()
        NotificationCenter.default.post(name: TabsBarViewController.viewDidLayoutNotification, object: self)
    }

    // Recalculate after resizing because reserved window control width changes.
    private func updateWindowControlsInsetIfNeeded() {
        let margin: CGFloat
        if WindowControlsRowLayout.sharesRow(in: view, isEnabled: WindowControlsRowLayout.isEnabled()) {
            let clearsWindowControls = WindowControlsRowLayout.leadingInset(in: view) + Constants.windowControlsTabGap
            margin = max(Constants.firstTabLeadingMargin, clearsWindowControls)
        } else {
            // Horizontal adaptation reserves display corner space in full screen.
            margin = Constants.firstTabLeadingMargin
        }
        guard tabsBarView.firstTabLeadingMargin != margin else { return }

        tabsBarView.firstTabLeadingMargin = margin
        view.layoutIfNeeded()
    }
}

extension TabsBarViewController: UIContextMenuInteractionDelegate {

    // Duck.ai chip only; the tab menu uses the collection view's contextMenuConfigurationForItemAt.
    func contextMenuInteraction(_ interaction: UIContextMenuInteraction,
                                configurationForMenuAtLocation location: CGPoint) -> UIContextMenuConfiguration? {
        return UIContextMenuConfiguration(identifier: nil, previewProvider: nil) { [weak self] _ in
            self?.makeAIChatChipMenu()
        }
    }

}

extension TabsBarViewController: TabSwitcherButtonDelegate {
    
    func showTabSwitcher(_ button: TabSwitcherButton) {
        delegate?.tabsBarDidRequestTabSwitcher(self)
    }
    
    func launchNewTabWithCurrentMode(_ button: any TabSwitcherButton) {
        requestNewTab(type: .currentMode)
    }
    
    func launchNewNormalTab(_ button: TabSwitcherButton) {
        requestNewTab(type: .normal)
    }

    func launchNewFireTab(_ button: TabSwitcherButton) {
        requestNewTab(type: .fire)
    }

    func launchNewChat(_ button: TabSwitcherButton) {
        requestNewChat()
    }

    var isNewChatAvailable: Bool {
        aiChatSettings?.isAIChatEnabled ?? false
    }
}

extension TabsBarViewController: UIGestureRecognizerDelegate {

    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive event: UIEvent) -> Bool {
        // Use the click itself, so a finger tap still reveals first while a pointer is hovering.
        event.buttonMask == .primary
    }

    func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        guard let cell = tabCell(at: gestureRecognizer.location(in: collectionView)),
              collectionView.indexPath(for: cell)?.item != currentIndex else { return false }
        return cell.visiblePointerRect(in: cell).width <= cell.bounds.width / 2 + 0.001
    }

    @objc func selectTabWithPointer(_ recognizer: UITapGestureRecognizer) {
        guard recognizer.state == .ended,
              let cell = tabCell(at: recognizer.location(in: collectionView)),
              let indexPath = collectionView.indexPath(for: cell) else { return }
        collectionView.selectItem(at: indexPath, animated: false, scrollPosition: [])
        collectionView(collectionView, didSelectItemAt: indexPath)
    }

    private func tabCell(at point: CGPoint) -> TabsBarCell? {
        collectionView.visibleCells.compactMap { $0 as? TabsBarCell }.first {
            $0.visiblePointerRect(in: collectionView).contains(point)
        }
    }
}

extension TabsBarViewController: UICollectionViewDelegate {

    func scrollViewWillBeginDragging(_ scrollView: UIScrollView) {
        tabAwaitingSelection = nil
        let pan = scrollView.panGestureRecognizer
        let location = pan.location(in: view)
        let translation = pan.translation(in: view)
        let start = CGPoint(x: location.x - translation.x, y: location.y - translation.y)
        flareBackground.beginScrolling(at: pan.numberOfTouches > 0 ? collectionView.convert(start, from: view) : nil)
    }

    func scrollViewDidEndDragging(_ scrollView: UIScrollView, willDecelerate decelerate: Bool) {
        flareBackground.endScrolling()
    }

    func scrollViewDidScroll(_ scrollView: UIScrollView) {
        // Apply the pinned cell frames before positioning the selection background.
        collectionView.layoutIfNeeded()
        flareBackground.update()
    }

    func collectionView(_ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath) {
        tabAwaitingSelection = nil
        if indexPath.item != currentIndex, let cell = collectionView.cellForItem(at: indexPath) as? TabsBarCell {
            let exposedWidth = cell.visiblePointerRect(in: cell).width
            animatesSelectionReveal = exposedWidth < cell.bounds.width - 0.001
        }
        defer { animatesSelectionReveal = false }
        PixelKit.fire(Pixel.Event.tabBarTabSelected, frequency: .dailyAndCount)
        delegate?.tabsBar(self, didSelectTabAtIndex: indexPath.row)
    }

    func collectionView(_ collectionView: UICollectionView, shouldSelectItemAt indexPath: IndexPath) -> Bool {
        guard let tab = tabsModel?.get(tabAt: indexPath.item) else { return false }
        let wasRevealed = tab == tabAwaitingSelection
        tabAwaitingSelection = nil
        guard tab != tabsModel?.currentTab, !wasRevealed,
              let cell = collectionView.cellForItem(at: indexPath) as? TabsBarCell,
              cell.bounds.width > 0,
              cell.visiblePointerRect(in: cell).width <= cell.bounds.width / 2 + 0.001 else { return true }

        // A second tap can select even when a narrow window cannot expose the entire tab.
        tabAwaitingSelection = tab
        scrollToTab(at: indexPath)
        return false
    }

    func collectionView(_ collectionView: UICollectionView,
                        contextMenuConfigurationForItemAt indexPath: IndexPath,
                        point: CGPoint) -> UIContextMenuConfiguration? {
        tabAwaitingSelection = nil
        guard tabsModel?.get(tabAt: indexPath.row) != nil else { return nil }

        return UIContextMenuConfiguration(identifier: NSNumber(value: indexPath.row), previewProvider: nil) { [weak self] _ in
            self?.makeTabContextMenu(forTabAt: indexPath.row)
        }
    }

    func collectionView(_ collectionView: UICollectionView,
                        previewForHighlightingContextMenuWithConfiguration configuration: UIContextMenuConfiguration) -> UITargetedPreview? {
        return tabMenuPreview(for: configuration)
    }

    func collectionView(_ collectionView: UICollectionView,
                        previewForDismissingContextMenuWithConfiguration configuration: UIContextMenuConfiguration) -> UITargetedPreview? {
        // Fires on every preview dismissal; `willEndContextMenu` may not (e.g. when the lift converts
        // into a drag), so restore from here.
        flareBackground.endPreview()
        return tabMenuPreview(for: configuration)
    }

    func collectionView(_ collectionView: UICollectionView,
                        willDisplayContextMenu configuration: UIContextMenuConfiguration,
                        animator: UIContextMenuInteractionAnimating?) {
        flareBackground.beginPreview(forRow: (configuration.identifier as? NSNumber)?.intValue, animator: animator)
    }

    func collectionView(_ collectionView: UICollectionView,
                        willEndContextMenu configuration: UIContextMenuConfiguration,
                        animator: UIContextMenuInteractionAnimating?) {
        // Fallback; `previewForDismissing` handles the rest.
        flareBackground.endPreview()
    }

    func collectionView(_ collectionView: UICollectionView,
                        willPerformPreviewActionForMenuWith configuration: UIContextMenuConfiguration,
                        animator: UIContextMenuInteractionCommitAnimating) {
        // Committing the preview also ends the menu without `willEndContextMenu`.
        flareBackground.endPreview()
    }

    private func tabMenuPreview(for configuration: UIContextMenuConfiguration) -> UITargetedPreview? {
        guard let row = (configuration.identifier as? NSNumber)?.intValue,
              let cell = collectionView.cellForItem(at: IndexPath(item: row, section: 0)) else {
            return nil
        }
        let parameters = UIPreviewParameters()
        applyTabLiftStyle(to: parameters, cell: cell, backgroundColor: tabLiftBackgroundColor)
        return UITargetedPreview(view: cell, parameters: parameters)
    }

    /// Gives the lifted tab a card background.
    private var tabLiftBackgroundColor: UIColor {
        ThemeManager.shared.currentTheme.omniBarBackgroundColor.withAlphaComponent(0.9)
    }

    private func applyTabLiftStyle(to parameters: UIPreviewParameters, cell: UICollectionViewCell, backgroundColor: UIColor) {
        parameters.backgroundColor = backgroundColor
        parameters.visiblePath = UIBezierPath(roundedRect: cell.bounds, cornerRadius: TabsBarCell.cornerRadius)
        parameters.shadowPath = UIBezierPath()
    }

}

extension TabsBarViewController: UICollectionViewDragDelegate {

    func collectionView(_ collectionView: UICollectionView, itemsForBeginning session: UIDragSession, at indexPath: IndexPath) -> [UIDragItem] {
        tabAwaitingSelection = nil
        guard tabsModel?.get(tabAt: indexPath.row) != nil,
              let cell = collectionView.cellForItem(at: indexPath) as? TabsBarCell else { return [] }
        // Don't start a reorder drag from the close button.
        if cell.removeButton.bounds.contains(session.location(in: cell.removeButton)) {
            return []
        }
        // Capture before UIKit moves the source cell to make room for an insertion slot.
        draggedTabOriginalFrame = (collectionView.collectionViewLayout as? TabsBarCollectionViewLayout)?.unpinnedFrameForItem(at: indexPath)
        draggedTabCell = cell
        draggedTabGrabOffset = session.location(in: cell).x
        let item = UIDragItem(itemProvider: NSItemProvider())
        item.localObject = indexPath
        return [item]
    }

    func collectionView(_ collectionView: UICollectionView, dragPreviewParametersForItemAt indexPath: IndexPath) -> UIDragPreviewParameters? {
        return tabDragPreviewParameters(at: indexPath, backgroundColor: tabLiftBackgroundColor)
    }

    func collectionView(_ collectionView: UICollectionView, dragSessionWillBegin session: UIDragSession) {
        collectionView.collectionViewLayout.invalidateLayout()
        flareBackground.beginReorder { [weak self] elapsedTime in
            self?.scrollDuringReorder(elapsedTime: elapsedTime)
        }
        let isInsideStrip = collectionView.bounds.contains(session.location(in: collectionView))
        draggedTabCell?.setDragPlaceholderHidden(isInsideStrip, animated: false)
        // A context-menu lift can become a drag after the finger has already left the strip.
        if !isInsideStrip, let frame = draggedTabOriginalFrame {
            collectionView.scrollRectToVisible(frame, animated: !UIAccessibility.isReduceMotionEnabled)
        }
    }

    func collectionView(_ collectionView: UICollectionView, dragSessionDidEnd session: UIDragSession) {
        reorderDropSession = nil
        draggedTabCell?.setDragPlaceholderHidden(false, animated: false)
        draggedTabCell = nil
        draggedTabOriginalFrame = nil
        collectionView.collectionViewLayout.invalidateLayout()
        flareBackground.endReorder()
    }

    private func tabDragPreviewParameters(at indexPath: IndexPath, backgroundColor: UIColor) -> UIDragPreviewParameters? {
        guard let cell = collectionView.cellForItem(at: indexPath) else { return nil }
        let parameters = UIDragPreviewParameters()
        applyTabLiftStyle(to: parameters, cell: cell, backgroundColor: backgroundColor)
        return parameters
    }

}

extension TabsBarViewController: UICollectionViewDropDelegate {

    func collectionView(_ collectionView: UICollectionView, canHandle session: UIDropSession) -> Bool {
        return session.localDragSession != nil
    }

    func collectionView(_ collectionView: UICollectionView, dropPreviewParametersForItemAt indexPath: IndexPath) -> UIDragPreviewParameters? {
        return tabDragPreviewParameters(at: indexPath, backgroundColor: .clear)
    }

    func collectionView(_ collectionView: UICollectionView, dropSessionDidEnter session: UIDropSession) {
        guard session.localDragSession != nil, draggedTabOriginalFrame != nil else { return }
        reorderDropSession = session
        draggedTabCell?.setDragPlaceholderHidden(true, animated: true)
    }

    func collectionView(_ collectionView: UICollectionView,
                        dropSessionDidUpdate session: UIDropSession,
                        withDestinationIndexPath destinationIndexPath: IndexPath?) -> UICollectionViewDropProposal {
        if session.localDragSession != nil, draggedTabOriginalFrame != nil {
            reorderDropSession = session
        }
        return UICollectionViewDropProposal(operation: .move, intent: .insertAtDestinationIndexPath)
    }

    func collectionView(_ collectionView: UICollectionView, dropSessionDidExit session: UIDropSession) {
        reorderDropSession = nil
        guard session.localDragSession != nil, let frame = draggedTabOriginalFrame else { return }
        draggedTabCell?.setDragPlaceholderHidden(false, animated: true)
        collectionView.scrollRectToVisible(frame, animated: !UIAccessibility.isReduceMotionEnabled)
    }

    func collectionView(_ collectionView: UICollectionView, performDropWith coordinator: UICollectionViewDropCoordinator) {
        reorderDropSession = nil
        guard let item = coordinator.items.first,
              let sourceIndexPath = item.sourceIndexPath,
              let proposedDestination = coordinator.destinationIndexPath,
              let tabsModel,
              let tab = tabsModel.get(tabAt: sourceIndexPath.row) else { return }

        draggedTabCell?.setDragPlaceholderHidden(false, animated: false)
        draggedTabOriginalFrame = nil
        let destinationIndexPath = IndexPath(item: min(proposedDestination.item, tabsModel.count - 1), section: 0)
        collectionView.performBatchUpdates({
            tabsModel.move(tab: tab, to: destinationIndexPath.row)
            collectionView.moveItem(at: sourceIndexPath, to: destinationIndexPath)
        }, completion: { [weak self] _ in
            self?.refreshVisibleCellStyles()
        })
        coordinator.drop(item.dragItem, toItemAt: destinationIndexPath).addCompletion { [weak self] position in
            guard position == .end else { return }
            DispatchQueue.main.async {
                guard let self, let index = self.tabsModel?.indexOf(tab: tab) else { return }
                self.scrollToTab(at: IndexPath(item: index, section: 0))
            }
        }
    }

    func scrollDuringReorder(elapsedTime: TimeInterval) {
        guard let session = reorderDropSession,
              let layout = collectionView.collectionViewLayout as? TabsBarCollectionViewLayout else { return }
        let location = session.location(in: collectionView)
        guard collectionView.bounds.contains(location) else { return }
        let visibleBounds = collectionView.bounds.inset(by: collectionView.adjustedContentInset)
        let tabWidth = layout.itemSize.width
        guard tabWidth > 0, visibleBounds.width > 0 else { return }
        let draggedMinX = location.x - draggedTabGrabOffset
        let draggedMaxX = draggedMinX + tabWidth
        // Look ahead from the dragged tab's edge by one full tab and a third of its neighbor.
        let lookahead = min(tabWidth * 4 / 3, max(0, (visibleBounds.width - tabWidth) / 2))
        let leading = max(0, visibleBounds.minX + lookahead - draggedMinX)
        let trailing = max(0, draggedMaxX + lookahead - visibleBounds.maxX)
        let distance = (trailing - leading) * elapsedTime / 0.25
        guard distance != 0 else { return }
        let minimum = -collectionView.adjustedContentInset.left
        let maximum = max(minimum, collectionView.contentSize.width - collectionView.bounds.width + collectionView.adjustedContentInset.right)
        collectionView.contentOffset.x = (collectionView.contentOffset.x + distance).clamped(to: minimum...maximum)
    }

    private func refreshVisibleCellStyles() {
        tabAwaitingSelection = nil
        collectionView.collectionViewLayout.invalidateLayout()
        let theme = ThemeManager.shared.currentTheme
        let current = currentIndex
        let hidesInactiveCloseButton = isStripOverflowing
        for indexPath in collectionView.indexPathsForVisibleItems {
            guard let cell = collectionView.cellForItem(at: indexPath) as? TabsBarCell else { continue }
            cell.applyCurrentStyle(isCurrent: indexPath.row == current,
                                   isNextCurrent: indexPath.row + 1 == current,
                                   hidesInactiveCloseButton: hidesInactiveCloseButton,
                                   withTheme: theme)
        }
        // Selection unfolds the tab; apply its new frame before moving the flare.
        collectionView.layoutIfNeeded()
        flareBackground.update()
    }

}

extension TabsBarViewController {

    private func makeTabContextMenu(forTabAt index: Int) -> UIMenu? {
        guard let tab = tabsModel?.get(tabAt: index) else { return nil }

        let closeTab = UIAction(title: UserText.closeTabs(withCount: 1),
                                image: DesignSystemImages.Glyphs.Size16.closeOutline,
                                attributes: .destructive) { [weak self] _ in
            self?.closeTabFromContextMenu(tab)
        }

        guard tabsCount > 1 else {
            return UIMenu(children: [closeTab])
        }

        let closeOtherTabs = UIAction(title: UserText.tabSwitcherCloseOtherTabs(withCount: 2),
                                      image: DesignSystemImages.Glyphs.Size16.tabCloseAlt,
                                      attributes: .destructive) { [weak self] _ in
            self?.closeOtherTabsFromContextMenu(keeping: tab)
        }

        return UIMenu(children: [closeTab, closeOtherTabs])
    }

    private func closeTabFromContextMenu(_ tab: Tab) {
        guard let index = tabsModel?.indexOf(tab: tab) else { return }
        closeTab(at: index)
    }

    private func closeTab(at index: Int) {
        let tabState = index == currentIndex ? "active" : "inactive"
        PixelKit.fire(Pixel.Event.tabBarTabClosed, frequency: .dailyAndCount, options: .parameters([PixelParameters.tabState: tabState]))
        delegate?.tabsBar(self, didRemoveTabAtIndex: index)
    }

    private func closeOtherTabsFromContextMenu(keeping tab: Tab) {
        guard let index = tabsModel?.indexOf(tab: tab) else { return }
        delegate?.tabsBar(self, didRequestCloseOtherTabsForTabAtIndex: index)
    }

}

extension TabsBarViewController: UICollectionViewDataSource {
    
    func collectionView(_ collectionView: UICollectionView, numberOfItemsInSection section: Int) -> Int {
        return tabsCount
    }

    func collectionView(_ collectionView: UICollectionView, cellForItemAt indexPath: IndexPath) -> UICollectionViewCell {
        guard let cell = collectionView.dequeueReusableCell(withReuseIdentifier: TabsBarCell.reuseIdentifier, for: indexPath) as? TabsBarCell else {
            fatalError("Unable to create TabBarCell")
        }
        
        guard let model = tabsModel?.get(tabAt: indexPath.row) else {
            assertionFailure("TabsBarViewController: failed to load tab at \(indexPath.row) of \(tabsCount)")
            PixelKit.fire(Pixel.Event.debugTabsBarCellIndexOutOfRange, frequency: .dailyAndCount)
            cell.configurePlaceholder(withTheme: ThemeManager.shared.currentTheme)
            return cell
        }
        let isCurrent = indexPath.row == currentIndex
        let isNextCurrent = indexPath.row + 1 == currentIndex
        let isFireModeEnabled = fireModeCapability?.isFireModeEnabled ?? false
        cell.update(model: model, isCurrent: isCurrent, isNextCurrent: isNextCurrent, hidesInactiveCloseButton: isStripOverflowing, isFireModeEnabled: isFireModeEnabled, withTheme: ThemeManager.shared.currentTheme)
        cell.onRemove = { [weak self, weak model] in
            guard let self = self, let model = model,
                let tabIndex = self.tabsModel?.indexOf(tab: model)
                else { return }
            let indexPath = IndexPath(row: tabIndex, section: 0)
            // Reveal a not-fully-visible tab instead of closing it, guards against accidental taps.
            guard !self.isPartiallyClipped(at: indexPath) else {
                self.scrollToTab(at: indexPath)
                return
            }
            self.closeTab(at: tabIndex)
        }
        return cell
    }

}

extension TabsBarViewController {

    private func decorate() {
        let theme = ThemeManager.shared.currentTheme
        view.backgroundColor = theme.tabsBarBackgroundColor
        view.tintColor = theme.barTintColor
        // Clear so the flare behind the cells shows through.
        collectionView.backgroundColor = .clear
        buttonsBackground.backgroundColor = theme.tabsBarBackgroundColor
        addTabButtonBackground.backgroundColor = theme.tabsBarBackgroundColor

        collectionView.reloadData()
        collectionView.layoutIfNeeded()
        flareBackground.update()
    }

}

extension MainViewController: TabsBarDelegate {
  
    func tabsBar(_ controller: TabsBarViewController, didSelectTabAtIndex index: Int) {
        guard let tab = tabManager.currentTabsModel.get(tabAt: index) else {
            return
        }
        selectTabFromTabStrip(tab)
    }

    /// A tab picked from the tabs bar or the tabs sidebar.
    func selectTabFromTabStrip(_ tab: Tab) {
        // Tabs bar is iPad only and this is to work around on a problem iOS 26 which will be fixed later with Xcode 26.
        let switchesTab = tab !== tabManager.currentTabsModel.currentTab
        if switchesTab {
            // The sidebar leaves the tabs bar usable, and tapping the tab it belongs to keeps it open.
            currentTabWillLeaveScreen(.tabSwitched)
            chromeManager.preventNextScrollToTop()
        }
        dismissOmniBar()
        
        selectTab(tab)
        if switchesTab {
            recordDirectTabSelection(of: tab)
            showKeyboardOnNewTabPageIfAllowed()
        }
    }
    
    func tabsBar(_ controller: TabsBarViewController, didRemoveTabAtIndex index: Int) {
        if let tab = tabManager.currentTabsModel.get(tabAt: index) {
            closeTabOnUserRequest(tab, refreshInPlace: true)
        }
    }

    func tabsBar(_ controller: TabsBarViewController, didRequestCloseOtherTabsForTabAtIndex index: Int) {
        guard let keptTab = tabManager.currentTabsModel.get(tabAt: index) else { return }
        confirmCloseOtherTabs(keeping: keptTab)
    }

    /// Asks before closing every tab but `keptTab`, from the tabs bar's or the tabs sidebar's menu.
    func confirmCloseOtherTabs(keeping keptTab: Tab) {
        let model = tabManager.currentTabsModel
        let otherTabsCount = model.tabs.count - 1
        guard otherTabsCount > 0 else { return }

        let alert = UIAlertController(
            title: UserText.alertTitleCloseOtherTabs(withCount: otherTabsCount),
            message: UserText.alertMessageCloseOtherTabs(withCount: otherTabsCount),
            preferredStyle: .alert)
        alert.addAction(title: UserText.actionCancel, style: .cancel)
        alert.addAction(title: UserText.closeTabs(withCount: otherTabsCount), style: .destructive) { [weak self, weak alert] in
            guard let self else { return }
            // Recompute live: the tab set can change while the alert is up.
            let currentModel = self.tabManager.currentTabsModel
            guard currentModel.tabs.contains(where: { $0 === keptTab }) else { return }
            let tabsToClose = currentModel.tabs.filter { $0 !== keptTab }
            guard !tabsToClose.isEmpty else { return }
            let shouldFocusKeyboard = keptTab !== currentModel.currentTab && keptTab.isHomeTab
            PixelKit.fire(Pixel.Event.tabBarCloseOtherTabs, frequency: .dailyAndCount)
            if shouldFocusKeyboard {
                self.dismissOmniBar(animated: false)
            }
            self.tabManager.select(keptTab, dismissCurrent: false)
            self.notifyTabsWillClose(tabsToClose)
            self.tabManager.bulkRemoveTabs(tabsToClose)
            self.tabsBarController?.refresh(tabsModel: self.tabManager.currentTabsModel, scrollToSelected: true)
            self.updateCurrentTab()
            if shouldFocusKeyboard {
                let requestID = self.appOpenKeyboardRequestID
                alert?.dismiss(animated: true) { [weak self] in
                    guard let self,
                          self.appOpenKeyboardRequestID == requestID,
                          self.tabManager.currentTabsModel.currentTab === keptTab else { return }
                    self.showKeyboardOnNewTabPageIfAllowed()
                }
            }
        }
        present(alert, animated: true)
    }

    func tabsBarDidRequestNewTab(_ controller: TabsBarViewController) {
        recordUserOpenedTab()
        newTab()
    }
    
    func tabsBarDidRequestForgetAll(_ controller: TabsBarViewController, fireRequest: FireRequest) {
        forgetAllWithAnimation(request: fireRequest)
    }
    
    func tabsBarDidRequestFireEducationDialog(_ controller: TabsBarViewController) {
        currentTab?.dismissContextualDaxFireDialog()
        ViewHighlighter.hideAll()
    }
    
    func tabsBarDidRequestTabSwitcher(_ controller: TabsBarViewController) {
        dismissContextualSheetIfNeeded {
            self.showTabSwitcher()
        }
    }

    func tabsBarDidRequestNewFireTab(_ controller: TabsBarViewController) {
        recordDuckAISessionPendingExit(.fireTabOpened)
        recordUserOpenedTab()
        tabManager.setBrowsingMode(.fire, source: .longPressTabsIcon)
        newTab()
    }

    func tabsBarDidRequestNewNormalTab(_ controller: TabsBarViewController) {
        recordDuckAISessionPendingExit(.newTabOpened)
        recordUserOpenedTab()
        tabManager.setBrowsingMode(.normal, source: .longPressTabsIcon)
        newTab()
    }

    func tabsBarDidRequestNewChat(_ controller: TabsBarViewController) {
        recordUserOpenedTab()
        openNewChatTabFromLongPressMenu()
    }

    func tabsBarDidRequestAIChat(_ controller: TabsBarViewController) {
        // Chrome button always opens Duck.ai in a new tab unless current tab is blank — matches macOS.
        if let currentTab, currentTab.tabModel.link != nil {
            // Bypasses `openAIChat`, so fire the entry pixel directly.
            fireAIChatEntryPointPixel(source: .tabsBarButton, opensNewTab: true, hasPrompt: false)
            currentTab.openNewChatInNewTab(source: .tabsBarButton)
        } else {
            openAIChat(source: .tabsBarButton)
        }
    }

    func tabsBarDidRequestToggleAIChatContextualSheet(_ controller: TabsBarViewController) {
        // Materialize the focused tab's view controller if it hasn't been instantiated yet
        // (multi-tab restoration / cache eviction can leave currentTab nil even with a focused tab).
        guard let currentTab = tabManager.current(createIfNeeded: true) else { return }
        // Subscribe to the coordinator now that the VC exists — bind may have skipped earlier
        // when currentTab was still nil (createIfNeeded: false at that time).
        bindAIChatChromeChipToCurrentTab()
        let coordinator = currentTab.aiChatContextualSheetCoordinator
        if coordinator.isSheetPresented {
            coordinator.dismissSheet()
        } else {
            // Route through TabViewController so the cold-restore `contextualChatURL`
            // is honored — presenting the coordinator directly would skip it and open a blank chat.
            // The sheet bypasses `openAIChat`, so fire the entry pixel directly.
            fireAIChatEntryPointPixel(source: .contextualChat, opensNewTab: false, hasPrompt: false)
            currentTab.presentContextualAIChatSheet(from: self)
        }
    }

    func tabsBarDidPressAIChatMenuButton(_ controller: TabsBarViewController) {
        _ = tabManager.current(createIfNeeded: true)
        bindAIChatChromeChipToCurrentTab()
        onAIChatPressed(prefilledText: nil, source: .tabsBarButton)
    }

    func tabsBarDidRequestOpenAISettings(_ controller: TabsBarViewController) {
        segueToSettingsAIChat()
    }

    func tabsBarDidRequestOpenDataClearingSettings(_ controller: TabsBarViewController) {
        segueToSettingsDataClearing()
    }

    func tabsBarOffersDataClearingSettings(_ controller: TabsBarViewController) -> Bool {
        !duckAIFireOnboardingFlow.isRunning
    }

    func tabsBarDidRequestDismissContextualSheet(_ controller: TabsBarViewController, completion: @escaping () -> Void) {
        dismissContextualSheetIfNeeded(completion: completion)
    }

}
