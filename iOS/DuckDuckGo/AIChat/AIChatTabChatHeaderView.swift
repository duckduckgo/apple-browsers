//
//  AIChatTabChatHeaderView.swift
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
import DesignResourcesKitIcons
import FeatureFlags_iOS
import PrivacyConfig
import UIKit

protocol AIChatTabChatHeaderViewDelegate: AnyObject {
    func aiChatTabChatHeaderDidTapChatList()
    func aiChatTabChatHeaderDidTapUpgrade()
    func aiChatTabChatHeaderDidTapClose()
    func aiChatTabChatHeaderDidTapHome()
    func aiChatTabChatHeaderDidTapNewChat()
    func aiChatTabChatHeaderDidTapNewVoiceChat()
    func aiChatTabChatHeaderDidTapNewImage()
    func aiChatTabChatHeaderDidTapNewTab()
    func aiChatTabChatHeaderDidTapNewSearch()
    func aiChatTabChatHeaderDidTapNewFireTab()
    func aiChatTabChatHeaderDidTapTabSwitcher()
    func aiChatTabChatHeaderUpgradePlateDidBecomeVisible()
    /// The Plus menu opens over the page, so a keyboard there gets out of its way.
    func aiChatTabChatHeaderPlusMenuWillOpen()
    /// The Plus menu closed without opening a new tab.
    func aiChatTabChatHeaderPlusMenuWillCloseInPlace()
}

final class AIChatTabChatHeaderView: UIView {

    /// Tells the header when a new tab comes in over the page, which shared chrome has to look right for.
    weak var newTabOpening: NewTabOpeningObserving?
    static var preferredHeight: CGFloat { Constants.headerHeight }
    static var buttonSize: CGFloat { Constants.buttonSize }

    enum Layout {
        /// Close button, and a Plus menu that starts chats in this tab or opens new tabs.
        case standard
        /// No close button; every Plus menu row opens a new tab.
        case newTabActions
        /// `newTabActions` with a home button where the close button was. iPhone only.
        case newTabActionsWithHomeButton

        init(featureFlagger: FeatureFlagger, homeButton: AIChatTabHomeButtonFeature) {
            // When `aiChatTabHandoffImprovements` is retired, treat it as on: delete this guard and `.standard`, keep the home check.
            guard featureFlagger.isFeatureOn(.aiChatTabHandoffImprovements) else {
                self = .standard
                return
            }
            self = homeButton.isAvailable ? .newTabActionsWithHomeButton : .newTabActions
        }
    }

    private enum Constants {
        static let headerHeight: CGFloat = 60
        static let buttonSize: CGFloat = 44
        static let horizontalPadding: CGFloat = 16
        static let buttonSpacing: CGFloat = 12
        static let titleEdgeSpacing: CGFloat = 12
        static let titleHorizontalPadding: CGFloat = 12
        static let titleVerticalPadding: CGFloat = 2
        static let chevronSize: CGFloat = 12
        static let chevronSpacing: CGFloat = 4
        /// Gap between the two icons in the shared right pill: two `buttonSize` targets + this = the 104pt group.
        static let pillInnerIconSpacing: CGFloat = 16
        static let tabBadgeSize: CGFloat = 36
        static let titleMinimumScaleFactor: CGFloat = 0.7
    }

    weak var delegate: AIChatTabChatHeaderViewDelegate?

    private let isFireModeEnabled: Bool

    private let layout: Layout

    private let shouldShowImageGeneration: Bool

    private struct ViewState: Equatable {
        /// `nil` until the first subscription-state check resolves, so we can render a blank
        /// title slot rather than flashing "Free Plan" before flipping to "Duck.ai".
        var isSubscriptionActive: Bool?
        var allowsSubscriptionUpsell = true
        /// Non-nil while the voice surface is on screen; the value is the colour to paint the header.
        var voiceBackgroundColor: UIColor?
        /// Hides the free/upgrade title during the Duck.ai fire onboarding step.
        var isOnboardingLocked: Bool = false
        /// Visibility of the enclosing Duck.ai tab-header container.
        var isContainerVisible: Bool = false
    }

    private var state = ViewState() {
        didSet {
            guard state != oldValue else { return }
            applyState()
            notifyDelegateIfUpgradePlateBecameVisible()
        }
    }

    private var wasUpgradePlateVisible = false

    /// `nil` subscription state means unresolved, not free — hence the explicit `== false`.
    private var isTitleContainerVisible: Bool {
        !state.isOnboardingLocked && state.isSubscriptionActive == false && state.allowsSubscriptionUpsell
    }

    private var isTitleHolderVisible: Bool {
        state.voiceBackgroundColor == nil
    }

    private var isUpgradePlateVisible: Bool {
        state.isContainerVisible && isTitleHolderVisible && isTitleContainerVisible
    }

    private func notifyDelegateIfUpgradePlateBecameVisible() {
        let isVisible = isUpgradePlateVisible
        guard isVisible != wasUpgradePlateVisible else { return }
        wasUpgradePlateVisible = isVisible
        guard isVisible else { return }
        delegate?.aiChatTabChatHeaderUpgradePlateDidBecomeVisible()
    }

    static let chevronButtonAccessibilityIdentifier = "AIChat.Header.Button.Chevron"

    /// The left pill's first button: close, home, or none, by layout.
    private lazy var leadingButton: UIButton? = switch layout {
    case .standard:
        makeIconButton(image: DesignSystemImages.Glyphs.Size24.close,
                       accessibilityLabel: UserText.aiChatHeaderCloseTabAccessibilityLabel,
                       action: #selector(closeTapped),
                       accessibilityIdentifier: "AIChat.Header.Button.CloseTab")
    case .newTabActionsWithHomeButton:
        {
            let button = makeIconButton(image: DesignSystemImages.Glyphs.Size24.chevronLeft,
                                        accessibilityLabel: UserText.homeTabTitle,
                                        action: #selector(homeTapped))
            // Maestro selects on this, not the localized "Home" label.
            button.accessibilityIdentifier = Self.chevronButtonAccessibilityIdentifier
            return button
        }()
    case .newTabActions:
        nil
    }

    private lazy var chatListButton: UIButton = makeIconButton(
        image: DesignSystemImages.Glyphs.Size24.chats,
        accessibilityLabel: UserText.aiChatHeaderRecentChatsAccessibilityLabel,
        action: #selector(chatListTapped),
        accessibilityIdentifier: "AIChat.Header.Button.RecentChats"
    )

    lazy var leadingButtonPill = AIChatHeaderGlassPill(cornerRadius: Constants.buttonSize / 2, usesFloatingAIChrome: usesFloatingAIChrome)
    lazy var chatListButtonPill = AIChatHeaderGlassPill(cornerRadius: Constants.buttonSize / 2, usesFloatingAIChrome: usesFloatingAIChrome)
    private lazy var rightPairPill = Self.makeRightPairPill(holding: [newChatButton, tabSwitcherButton], usesFloatingAIChrome: usesFloatingAIChrome)

    private var glassPills: [AIChatHeaderGlassPill] { [leadingButtonPill, chatListButtonPill, rightPairPill] }

    private lazy var titleLeadingSpacingConstraint = titleHolder.leadingAnchor.constraint(greaterThanOrEqualTo: leftStack.trailingAnchor,
                                                                                            constant: Constants.titleEdgeSpacing)
    private lazy var titleTrailingSpacingConstraint = titleHolder.trailingAnchor.constraint(lessThanOrEqualTo: rightStack.leadingAnchor,
                                                                                              constant: -Constants.titleEdgeSpacing)

    // The side buttons keep to the safe area, so the title centres between them, not under iPhone Duo's vertical bar.
    private lazy var titleCenteringConstraints = [
        titleHolder.centerXAnchor.constraint(equalTo: usesFloatingAIChrome ? safeAreaLayoutGuide.centerXAnchor : centerXAnchor),
        titleLabel.centerXAnchor.constraint(equalTo: titleHolder.centerXAnchor),
    ]

    // The title's text lines up with the content edge; the upgrade plate's padding extends before it.
    private lazy var titleLeadingConstraints = [
        titleHolder.leadingAnchor.constraint(equalTo: usesFloatingAIChrome ? safeAreaLayoutGuide.leadingAnchor : leadingAnchor,
                                             constant: Constants.horizontalPadding - Constants.titleHorizontalPadding),
        titleLabel.leadingAnchor.constraint(equalTo: titleHolder.leadingAnchor, constant: Constants.titleHorizontalPadding),
    ]

    /// Reuses the toolbar's tab-switcher renderer so count formatting (incl. the ∞ overflow
    /// threshold), unread-dot, and fire-mode tint stay defined in a single place.
    lazy var tabSwitcherView: TabSwitcherStaticView = {
        let view = TabSwitcherStaticView()
        view.translatesAutoresizingMaskIntoConstraints = false
        view.isUserInteractionEnabled = false
        return view
    }()

    private lazy var tabSwitcherButton: UIButton = {
        let button = UIButton(type: .custom)
        button.translatesAutoresizingMaskIntoConstraints = false
        button.tintColor = UIColor(designSystemColor: .icons)
        button.accessibilityLabel = UserText.tabSwitcherAccessibilityLabel
        button.addTarget(self, action: #selector(tabSwitcherTapped), for: .touchUpInside)
        Self.placeTabBadge(tabSwitcherView, in: button)
        // Capsule-clip the button so the adjacent Plus menu dismissal can't flash a rectangle highlight.
        button.layer.cornerRadius = Constants.buttonSize / 2
        button.clipsToBounds = true
        button.accessibilityIdentifier = "AIChat.Header.Button.TabSwitcher"
        return button
    }()

    /// Pushes the tab-icon state from `refreshTabIcon` into the header's renderer in one call,
    /// keeping the count, unread-dot, and fire-mode tint in lock-step with the toolbar button.
    func setTabIconState(count: Int, hasUnread: Bool, isFireMode: Bool) {
        tabIconState = TabIconState(count: count, hasUnread: hasUnread, isFireMode: isFireMode)
        tabIconState.apply(to: tabSwitcherView)
        verticalBarTabSwitcherButton.tabCount = count
        verticalBarTabSwitcherButton.hasUnread = hasUnread
        verticalBarTabSwitcherButton.isFireMode = isFireMode
    }

    private struct TabIconState {
        var count = 0
        var hasUnread = false
        var isFireMode = false

        func apply(to view: TabSwitcherStaticView) {
            view.updateCount(count)
            view.hasUnread = hasUnread
            view.isFireMode = isFireMode
        }
    }

    private var tabIconState = TabIconState()

    private lazy var newChatButton: UIButton = {
        // Selector only satisfies `makeIconButton`'s non-optional `action:` — `showsMenuAsPrimaryAction = true` means the menu opens on tap and the selector never fires.
        let button = FadingMenuButton(type: .system)
        configureIconButton(button,
                            image: Self.plusIcon,
                            accessibilityLabel: UserText.aiChatHeaderPlusMenuAccessibilityLabel,
                            action: #selector(newChatTapped))
        // A new tab opening over the page means the Plus menu fades instead of morphing back.
        button.fadesMenuOnDismissal = { [weak self] in self?.newTabOpening?.isOpeningNewTab == true }
        button.menuWillFadeOut = { [weak self] in self?.coverRightPairWithStandIn() }
        button.menuDidFadeOut = { [weak self] in self?.takeMenuFadeOutFinished()?() }
        button.menuWillOpen = { [weak self] in self?.delegate?.aiChatTabChatHeaderPlusMenuWillOpen() }
        button.menuWillCloseInPlace = { [weak self] in self?.delegate?.aiChatTabChatHeaderPlusMenuWillCloseInPlace() }
        button.menu = makeNewChatPlusMenu()
        button.showsMenuAsPrimaryAction = true
        // Clip the button itself to the pill shape — without this, UIKit's transient
        // highlight on menu dismiss renders as a rectangle against the surrounding pill.
        button.layer.cornerRadius = Constants.buttonSize / 2
        button.clipsToBounds = true
        button.accessibilityIdentifier = "AIChat.Header.Button.New"
        return button
    }()

    var plusMenu: UIMenu? { newChatButton.menu }

    private func makeNewChatPlusMenu() -> UIMenu {
        switch layout {
        case .standard: makeStandardPlusMenu()
        case .newTabActions, .newTabActionsWithHomeButton: makeNewTabActionsPlusMenu()
        }
    }

    private func makeNewTabActionsPlusMenu() -> UIMenu {
        var chatActions: [UIAction] = [
            UIAction(title: UserText.aiChatHeaderNewTabChatTitle, image: DesignSystemImages.Glyphs.Size24.compose) { [weak self] _ in
                self?.delegate?.aiChatTabChatHeaderDidTapNewChat()
            },
            UIAction(title: UserText.aiChatHeaderNewTabVoiceChatTitle, image: DesignSystemImages.Glyphs.Size24.voice) { [weak self] _ in
                self?.delegate?.aiChatTabChatHeaderDidTapNewVoiceChat()
            },
        ]
        if shouldShowImageGeneration {
            chatActions.append(UIAction(title: UserText.aiChatHeaderNewTabImageTitle, image: DesignSystemImages.Glyphs.Size24.image) { [weak self] _ in
                self?.delegate?.aiChatTabChatHeaderDidTapNewImage()
            })
        }
        let search = UIAction(title: UserText.aiChatHeaderNewTabSearchTitle, image: DesignSystemImages.Glyphs.Size24.findSearchSmall) { [weak self] _ in
            self?.delegate?.aiChatTabChatHeaderDidTapNewSearch()
        }
        return UIMenu(children: [
            UIMenu(title: UserText.aiChatHeaderNewTabSectionTitle, options: .displayInline, children: chatActions),
            UIMenu(options: .displayInline, children: [search]),
        ])
    }

    private func makeStandardPlusMenu() -> UIMenu {
        let newChat = UIAction(
            title: UserText.actionNewAIChat,
            image: DesignSystemImages.Glyphs.Size24.compose
        ) { [weak self] _ in
            self?.delegate?.aiChatTabChatHeaderDidTapNewChat()
        }
        let newVoiceChat = UIAction(
            title: UserText.aiChatHeaderNewVoiceChatTitle,
            image: DesignSystemImages.Glyphs.Size24.voice
        ) { [weak self] _ in
            self?.delegate?.aiChatTabChatHeaderDidTapNewVoiceChat()
        }
        let newTab = UIAction(
            title: UserText.aiChatHeaderNewTabTitle,
            image: DesignSystemImages.Glyphs.Size24.tabNew
        ) { [weak self] _ in
            self?.delegate?.aiChatTabChatHeaderDidTapNewTab()
        }
        let newSearch = UIAction(
            title: UserText.aiChatHeaderNewSearchTitle,
            image: DesignSystemImages.Glyphs.Size24.findSearchSmall
        ) { [weak self] _ in
            self?.delegate?.aiChatTabChatHeaderDidTapNewSearch()
        }
        var inTabActions: [UIAction] = [newChat, newVoiceChat]
        if shouldShowImageGeneration {
            let newImage = UIAction(
                title: UserText.aiChatHeaderNewImageTitle,
                image: DesignSystemImages.Glyphs.Size24.image
            ) { [weak self] _ in
                self?.delegate?.aiChatTabChatHeaderDidTapNewImage()
            }
            inTabActions.append(newImage)
        }
        let inTabGroup = UIMenu(options: .displayInline, children: inTabActions)
        var newTabActions: [UIAction] = [newTab, newSearch]
        if isFireModeEnabled {
            let newFireTab = UIAction(
                title: UserText.aiChatHeaderNewFireTabTitle,
                image: DesignSystemImages.Glyphs.Size24.fireTabs
            ) { [weak self] _ in
                self?.delegate?.aiChatTabChatHeaderDidTapNewFireTab()
            }
            newTabActions.append(newFireTab)
        }
        let newTabGroup = UIMenu(options: .displayInline, children: newTabActions)
        return UIMenu(children: [inTabGroup, newTabGroup])
    }

    private lazy var titleContainer: HighlightableContainerView = {
        let container = HighlightableContainerView()
        container.translatesAutoresizingMaskIntoConstraints = false
        container.directionalLayoutMargins = NSDirectionalEdgeInsets(top: Constants.titleVerticalPadding,
                                                                     leading: Constants.titleHorizontalPadding,
                                                                     bottom: Constants.titleVerticalPadding,
                                                                     trailing: Constants.titleHorizontalPadding)
        container.addTarget(self, action: #selector(upgradeTapped), for: .touchUpInside)
        return container
    }()

    /// Wraps `titleContainer` (free upgrade plate) and `titleLabel` (paid or neutral title) so the slot can be hidden via one `isHidden` toggle (voice mode).
    lazy var titleHolder: UIView = {
        let view = UIView()
        view.translatesAutoresizingMaskIntoConstraints = false
        return view
    }()

    private lazy var freePlanLabel: UILabel = {
        let label = UILabel()
        label.translatesAutoresizingMaskIntoConstraints = false
        label.text = UserText.aiChatHeaderFreePlan
        label.font = AIChatTabChatHeaderView.makeTitlePrimaryFont()
        label.textColor = UIColor(designSystemColor: .textPrimary)
        label.textAlignment = .center
        label.adjustsFontForContentSizeCategory = true
        label.adjustsFontSizeToFitWidth = true
        label.minimumScaleFactor = Constants.titleMinimumScaleFactor
        return label
    }()

    private lazy var freeChevronView: UIImageView = {
        let imageView = UIImageView(image: DesignSystemImages.Glyphs.Size24.chevronDownSmall)
        imageView.translatesAutoresizingMaskIntoConstraints = false
        imageView.tintColor = UIColor(designSystemColor: .textPrimary)
        imageView.contentMode = .scaleAspectFit
        return imageView
    }()

    private lazy var upgradeLabel: UILabel = {
        let label = UILabel()
        label.translatesAutoresizingMaskIntoConstraints = false
        label.text = UserText.aiChatHeaderUpgrade
        label.font = .daxCaption1()
        label.textColor = UIColor(designSystemColor: .textSecondary)
        label.textAlignment = .center
        label.adjustsFontForContentSizeCategory = true
        label.adjustsFontSizeToFitWidth = true
        label.minimumScaleFactor = Constants.titleMinimumScaleFactor
        return label
    }()

    private lazy var titleLabel: UILabel = {
        let label = UILabel()
        label.translatesAutoresizingMaskIntoConstraints = false
        label.text = UserText.aiChatHeaderPaidTitle
        label.font = AIChatTabChatHeaderView.makeNavigationTitleFont()
        label.textColor = UIColor(designSystemColor: .textPrimary)
        label.textAlignment = .center
        label.adjustsFontForContentSizeCategory = true
        label.adjustsFontSizeToFitWidth = true
        label.minimumScaleFactor = Constants.titleMinimumScaleFactor
        return label
    }()

    private lazy var freePlanRow: UIStackView = {
        let stack = UIStackView(arrangedSubviews: [freePlanLabel, freeChevronView])
        stack.axis = .horizontal
        stack.alignment = .center
        stack.spacing = Constants.chevronSpacing
        stack.translatesAutoresizingMaskIntoConstraints = false
        return stack
    }()

    private lazy var freeTitleStack: UIStackView = {
        let stack = UIStackView(arrangedSubviews: [freePlanRow, upgradeLabel])
        stack.axis = .vertical
        stack.alignment = .center
        stack.spacing = 0
        stack.translatesAutoresizingMaskIntoConstraints = false
        stack.isUserInteractionEnabled = false
        return stack
    }()

    private static func makeTitlePrimaryFont() -> UIFont {
        let descriptor = UIFontDescriptor.preferredFontDescriptor(withTextStyle: .subheadline)
            .addingAttributes([.traits: [UIFontDescriptor.TraitKey.weight: UIFont.Weight.bold]])
        return UIFont(descriptor: descriptor, size: descriptor.pointSize)
    }

    private static func makeNavigationTitleFont() -> UIFont {
        let descriptor = UIFontDescriptor.preferredFontDescriptor(withTextStyle: .headline)
        return UIFont(descriptor: descriptor, size: descriptor.pointSize)
    }

    private lazy var leftStack: UIStackView = {
        let stack = UIStackView()
        stack.axis = .horizontal
        stack.spacing = Constants.buttonSpacing
        stack.alignment = .center
        stack.translatesAutoresizingMaskIntoConstraints = false
        return stack
    }()

    private lazy var rightStack: UIStackView = {
        let stack = UIStackView()
        stack.axis = .horizontal
        stack.spacing = Constants.buttonSpacing
        stack.alignment = .center
        stack.translatesAutoresizingMaskIntoConstraints = false
        return stack
    }()

    private let usesFloatingAIChrome: Bool
    private lazy var rightStackClearOfObstructionConstraint = rightStack.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor)

    /// The width from the trailing edge that the right buttons stay clear of, such as iPhone Duo's status items beside the header.
    var trailingObstructionWidth: CGFloat = 0 {
        didSet {
            guard trailingObstructionWidth != oldValue else { return }
            rightStackClearOfObstructionConstraint.constant = trailingObstructionWidth > 0 ? -(trailingObstructionWidth + Constants.buttonSpacing) : 0
        }
    }

    private let leadingSafeAreaFill = UIView()
    private let trailingSafeAreaFill = UIView()

    init(isFireModeEnabled: Bool, shouldShowImageGeneration: Bool, usesFloatingAIChrome: Bool = false, layout: Layout = .standard) {
        self.isFireModeEnabled = isFireModeEnabled
        self.shouldShowImageGeneration = shouldShowImageGeneration
        self.usesFloatingAIChrome = usesFloatingAIChrome
        self.layout = layout
        super.init(frame: .zero)
        setupUI()
    }

    override init(frame: CGRect) {
        self.isFireModeEnabled = false
        self.shouldShowImageGeneration = false
        self.usesFloatingAIChrome = false
        self.layout = .standard
        super.init(frame: frame)
        setupUI()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func traitCollectionDidChange(_ previousTraitCollection: UITraitCollection?) {
        super.traitCollectionDidChange(previousTraitCollection)
        if traitCollection.hasDifferentColorAppearance(comparedTo: previousTraitCollection) {
            glassPills.forEach { $0.refreshGlassForCurrentTraits() }
            updateButtonShadows()
        }
    }

    func configure(isSubscriptionActive: Bool, allowsSubscriptionUpsell: Bool = true) {
        var updatedState = state
        updatedState.isSubscriptionActive = isSubscriptionActive
        updatedState.allowsSubscriptionUpsell = allowsSubscriptionUpsell
        state = updatedState
    }

    func setAllowsSubscriptionUpsell(_ allowed: Bool) {
        state.allowsSubscriptionUpsell = allowed
    }

    func setContainerVisible(_ visible: Bool) {
        state.isContainerVisible = visible
    }

    /// Paints the header the voice colour and hides the title/pills during voice; `nil` colour → the token.
    func setVoiceSessionActive(_ active: Bool, backgroundColor: UIColor? = nil) {
        let wasActive = state.voiceBackgroundColor != nil
        state.voiceBackgroundColor = active ? (backgroundColor ?? UIColor(singleUseColor: .duckAIVoiceModeBackground)) : nil
        if hostsButtonsInVerticalBar, wasActive != active {
            verticalBarButtonsDidChange?()
        }
    }

    /// A chat started from an input whose Back sat in its card: Chats slides over from Back's slot as Back springs in
    /// beside it, as the focused top bar's Chats does.
    func revealLeadingButtonBesideChats() {
        guard leadingButton != nil, !UIAccessibility.isReduceMotionEnabled else { return }
        let distance = Constants.buttonSize + Constants.buttonSpacing
        let restingAlpha = leadingButtonPill.alpha
        chatListButtonPill.transform = CGAffineTransform(translationX: effectiveUserInterfaceLayoutDirection == .rightToLeft ? distance : -distance, y: 0)
        leadingButtonPill.alpha = 0
        leadingButtonPill.transform = CGAffineTransform(scaleX: Motion.revealedLeadingScale, y: Motion.revealedLeadingScale)
        let animations = {
            self.chatListButtonPill.transform = .identity
            self.leadingButtonPill.transform = .identity
            self.leadingButtonPill.alpha = restingAlpha
        }
        let options: UIView.AnimationOptions = [.beginFromCurrentState, .allowUserInteraction]
        if #available(iOS 17.0, *) {
            UIView.animate(springDuration: Motion.revealDuration, bounce: Motion.revealBounce, initialSpringVelocity: 0,
                           delay: 0, options: options, animations: animations)
        } else {
            UIView.animate(withDuration: Motion.revealDuration, delay: 0, usingSpringWithDamping: 1 - Motion.revealBounce,
                           initialSpringVelocity: 0, options: options, animations: animations)
        }
    }

    /// How Back grows in beside Chats.
    private enum Motion {
        static let revealDuration: TimeInterval = 0.35
        static let revealBounce: CGFloat = 0.3
        static let revealedLeadingScale: CGFloat = 0.6
    }

    /// Lock/unlock header controls during onboarding (close included — would otherwise let users escape via the NTP).
    /// Dimming is applied to the enclosing pills so the glass background and tab-count label fade uniformly with the icons.
    func setOnboardingLocked(_ locked: Bool) {
        leadingButton?.isEnabled = !locked
        newChatButton.isEnabled = !locked
        chatListButton.isEnabled = !locked
        tabSwitcherButton.isEnabled = !locked
        titleContainer.isUserInteractionEnabled = !locked
        for button in verticalBarButtonsAll {
            button.isEnabled = !locked
        }

        let dimmedAlpha: CGFloat = locked ? 0.5 : 1
        leadingButtonPill.alpha = dimmedAlpha
        chatListButtonPill.alpha = dimmedAlpha
        rightPairPill.alpha = dimmedAlpha
        titleContainer.alpha = dimmedAlpha
        state.isOnboardingLocked = locked
        updateButtonShadows()
    }

    private func applyState() {
        // During fire onboarding, hide the free/upgrade title to avoid distraction.
        titleContainer.isHidden = !isTitleContainerVisible
        let showsNeutralTitle = state.isSubscriptionActive == false && !state.allowsSubscriptionUpsell && !state.isOnboardingLocked
        titleLabel.isHidden = state.isSubscriptionActive != true && !showsNeutralTitle
        titleContainer.accessibilityElementsHidden = !isTitleContainerVisible
        let voiceActive = state.voiceBackgroundColor != nil
        applyVoiceSessionAppearance(state.voiceBackgroundColor)
        titleHolder.isHidden = !isTitleHolderVisible
        // Hide each pill (and its button inside it) together so the surrounding glass pill
        // background also disappears during voice sessions. Voice mode owns its own dismiss UI.
        chatListButtonPill.isHidden = voiceActive
        chatListButton.isHidden = voiceActive
        leadingButtonPill.isHidden = voiceActive
        leadingButton?.isHidden = voiceActive
        titleTrailingSpacingConstraint.isActive = !titleHolder.isHidden
        titleLeadingSpacingConstraint.isActive = !titleHolder.isHidden && !hostsButtonsInVerticalBar
        leftStack.isHidden = hostsButtonsInVerticalBar
        tabSwitcherButton.isHidden = hostsButtonsInVerticalBar
        applyTitleAlignment()
    }

    /// With the vertical bar hosting back and chats, nothing sits left of the title, so it leads instead of centring.
    private func applyTitleAlignment() {
        let leads = hostsButtonsInVerticalBar
        NSLayoutConstraint.deactivate(leads ? titleCenteringConstraints : titleLeadingConstraints)
        NSLayoutConstraint.activate(leads ? titleLeadingConstraints : titleCenteringConstraints)
        freeTitleStack.alignment = leads ? .leading : .center
        titleLabel.textAlignment = leads ? .natural : .center
    }

    /// During voice, repaint with the voice `backgroundColor` (light-on-dark controls, no separator) so the
    /// header reads as one surface with the voice background; restore standard canvas chrome when `nil`.
    private func applyVoiceSessionAppearance(_ backgroundColor: UIColor?) {
        let active = backgroundColor != nil
        if #available(iOS 26, *), usesFloatingAIChrome, !active {
            self.backgroundColor = .clear
        } else {
            self.backgroundColor = backgroundColor ?? UIColor(designSystemColor: .surfaceCanvas)
        }
        let safeAreaColor = backgroundColor ?? UIColor(singleUseColor: .duckAIWebViewBackground)
        leadingSafeAreaFill.backgroundColor = safeAreaColor
        trailingSafeAreaFill.backgroundColor = safeAreaColor
        overrideUserInterfaceStyle = active ? .dark : .unspecified
        if #available(iOS 26, *), usesFloatingAIChrome {
            bottomSeparator.isHidden = true
        } else {
            bottomSeparator.isHidden = active
        }
    }

    private lazy var bottomSeparator: UIView = {
        let view = UIView()
        view.translatesAutoresizingMaskIntoConstraints = false
        view.backgroundColor = UIColor(designSystemColor: .lines)
        return view
    }()

    private func setupUI() {
        if #available(iOS 26, *), usesFloatingAIChrome {
            for fill in [leadingSafeAreaFill, trailingSafeAreaFill] {
                fill.translatesAutoresizingMaskIntoConstraints = false
                addSubview(fill)
            }
            NSLayoutConstraint.activate([
                leadingSafeAreaFill.leadingAnchor.constraint(equalTo: leadingAnchor),
                leadingSafeAreaFill.trailingAnchor.constraint(equalTo: safeAreaLayoutGuide.leadingAnchor),
                leadingSafeAreaFill.topAnchor.constraint(equalTo: topAnchor),
                leadingSafeAreaFill.bottomAnchor.constraint(equalTo: bottomAnchor),
                trailingSafeAreaFill.leadingAnchor.constraint(equalTo: safeAreaLayoutGuide.trailingAnchor),
                trailingSafeAreaFill.trailingAnchor.constraint(equalTo: trailingAnchor),
                trailingSafeAreaFill.topAnchor.constraint(equalTo: topAnchor),
                trailingSafeAreaFill.bottomAnchor.constraint(equalTo: bottomAnchor),
            ])
        }
        addSubview(leftStack)
        addSubview(rightStack)
        addSubview(titleHolder)
        titleHolder.addSubview(titleLabel)
        titleHolder.addSubview(titleContainer)
        addSubview(bottomSeparator)

        if let leadingButton {
            leftStack.addArrangedSubview(leadingButtonPill)
            leadingButtonPill.contentView.addSubview(leadingButton)
        }
        leftStack.addArrangedSubview(chatListButtonPill)
        chatListButtonPill.contentView.addSubview(chatListButton)
        rightStack.addArrangedSubview(rightPairPill)

        // Only the shared right-pair pill can cross-fire between icons, so only those two are guarded.
        for control in [newChatButton, tabSwitcherButton] as [UIControl] {
            control.addGestureRecognizer(SiblingTouchGuard())
        }

        titleContainer.addSubview(freeTitleStack)

        NSLayoutConstraint.activate([
            heightAnchor.constraint(equalToConstant: Constants.headerHeight),

            leftStack.leadingAnchor.constraint(equalTo: usesFloatingAIChrome ? safeAreaLayoutGuide.leadingAnchor : leadingAnchor, constant: Constants.horizontalPadding),
            leftStack.centerYAnchor.constraint(equalTo: centerYAnchor),

            rightStack.trailingAnchor.constraint(equalTo: usesFloatingAIChrome ? safeAreaLayoutGuide.trailingAnchor : trailingAnchor, constant: -Constants.horizontalPadding)
                .withPriority(.defaultHigh),
            rightStackClearOfObstructionConstraint,
            rightStack.centerYAnchor.constraint(equalTo: centerYAnchor),

            titleHolder.centerYAnchor.constraint(equalTo: centerYAnchor),

            titleContainer.topAnchor.constraint(equalTo: titleHolder.topAnchor),
            titleContainer.leadingAnchor.constraint(equalTo: titleHolder.leadingAnchor),
            titleContainer.trailingAnchor.constraint(equalTo: titleHolder.trailingAnchor),
            titleContainer.bottomAnchor.constraint(equalTo: titleHolder.bottomAnchor),

            chatListButton.widthAnchor.constraint(equalToConstant: Constants.buttonSize),
            chatListButton.heightAnchor.constraint(equalToConstant: Constants.buttonSize),

            leadingButtonPill.widthAnchor.constraint(equalToConstant: Constants.buttonSize),
            leadingButtonPill.heightAnchor.constraint(equalToConstant: Constants.buttonSize),

            chatListButtonPill.widthAnchor.constraint(equalToConstant: Constants.buttonSize),
            chatListButtonPill.heightAnchor.constraint(equalToConstant: Constants.buttonSize),
            chatListButton.centerXAnchor.constraint(equalTo: chatListButtonPill.centerXAnchor),
            chatListButton.centerYAnchor.constraint(equalTo: chatListButtonPill.centerYAnchor),

            freeTitleStack.topAnchor.constraint(equalTo: titleContainer.layoutMarginsGuide.topAnchor),
            freeTitleStack.leadingAnchor.constraint(equalTo: titleContainer.layoutMarginsGuide.leadingAnchor),
            freeTitleStack.trailingAnchor.constraint(equalTo: titleContainer.layoutMarginsGuide.trailingAnchor),
            freeTitleStack.bottomAnchor.constraint(equalTo: titleContainer.layoutMarginsGuide.bottomAnchor),

            titleLabel.centerYAnchor.constraint(equalTo: titleHolder.centerYAnchor),
            titleLabel.leadingAnchor.constraint(greaterThanOrEqualTo: titleHolder.leadingAnchor),
            titleLabel.trailingAnchor.constraint(lessThanOrEqualTo: titleHolder.trailingAnchor),

            freeChevronView.widthAnchor.constraint(equalToConstant: Constants.chevronSize),
            freeChevronView.heightAnchor.constraint(equalToConstant: Constants.chevronSize),

            bottomSeparator.leadingAnchor.constraint(equalTo: leadingAnchor),
            bottomSeparator.trailingAnchor.constraint(equalTo: trailingAnchor),
            bottomSeparator.bottomAnchor.constraint(equalTo: bottomAnchor),
            bottomSeparator.heightAnchor.constraint(equalToConstant: 1.0 / UIScreen.main.scale),
        ])

        if let leadingButton {
            NSLayoutConstraint.activate([
                leadingButton.widthAnchor.constraint(equalToConstant: Constants.buttonSize),
                leadingButton.heightAnchor.constraint(equalToConstant: Constants.buttonSize),
                leadingButton.centerXAnchor.constraint(equalTo: leadingButtonPill.centerXAnchor),
                leadingButton.centerYAnchor.constraint(equalTo: leadingButtonPill.centerYAnchor),
            ])
        }

        upgradeLabel.accessibilityCustomActions = [
            UIAccessibilityCustomAction(name: UserText.aiChatHeaderUpgrade) { [weak self] _ in
                guard let self, self.isUpgradePlateVisible else { return false }
                self.upgradeTapped()
                return true
            }
        ]

        applyState()
        updateButtonShadows()

        if case .standard = layout {
            leadingButton?.accessibilityIdentifier = "AIChat.Header.Button.CloseTab"
        }
        freePlanLabel.accessibilityIdentifier = "AIChat.Header.Plan"
        upgradeLabel.accessibilityIdentifier = "AIChat.Header.Upgrade"
        chatListButton.accessibilityIdentifier = "AIChat.Header.Button.RecentChats"
        newChatButton.accessibilityIdentifier = "AIChat.Header.Button.New"
        tabSwitcherButton.accessibilityIdentifier = "AIChat.Header.Button.TabSwitcher"
    }

    private func makeIconButton(image: DesignSystemImage, accessibilityLabel: String, action: Selector,
                                accessibilityIdentifier: String? = nil) -> UIButton {
        let button = UIButton(type: .system)
        configureIconButton(button, image: image, accessibilityLabel: accessibilityLabel, action: action)
        button.accessibilityIdentifier = accessibilityIdentifier
        return button
    }

    private func configureIconButton(_ button: UIButton, image: DesignSystemImage, accessibilityLabel: String, action: Selector) {
        button.setImage(image.withRenderingMode(.alwaysTemplate), for: .normal)
        button.automaticallyUpdatesConfiguration = false
        button.configurationUpdateHandler = nil
        button.translatesAutoresizingMaskIntoConstraints = false
        button.tintColor = UIColor(designSystemColor: .icons)
        button.imageView?.contentMode = .scaleAspectFit
        button.accessibilityLabel = accessibilityLabel
        button.addTarget(self, action: action, for: .touchUpInside)
    }

    // MARK: - Right pair

    private static let plusIcon = DesignSystemImages.Glyphs.Size24.add

    /// The single recipe for the right pill, used by the real pill and its stand-in so the two can't drift apart.
    private static func makeRightPairPill(holding items: [UIView], usesFloatingAIChrome: Bool) -> AIChatHeaderGlassPill {
        let pill = AIChatHeaderGlassPill(cornerRadius: Constants.buttonSize / 2, usesFloatingAIChrome: usesFloatingAIChrome)
        let stack = UIStackView(arrangedSubviews: items)
        stack.axis = .horizontal
        stack.alignment = .center
        stack.spacing = Constants.pillInnerIconSpacing
        stack.translatesAutoresizingMaskIntoConstraints = false
        pill.contentView.addSubview(stack)
        NSLayoutConstraint.activate(items.flatMap { [
            // Below required, so the stack view can collapse a hidden item.
            $0.widthAnchor.constraint(equalToConstant: Constants.buttonSize).withPriority(.required - 1),
            $0.heightAnchor.constraint(equalToConstant: Constants.buttonSize),
        ] } + [
            pill.heightAnchor.constraint(equalToConstant: Constants.buttonSize),
            stack.leadingAnchor.constraint(equalTo: pill.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: pill.trailingAnchor),
            stack.topAnchor.constraint(equalTo: pill.topAnchor),
            stack.bottomAnchor.constraint(equalTo: pill.bottomAnchor),
        ])
        return pill
    }

    /// Centres the badge at its own size, so the bigger tap target doesn't stretch it.
    private static func placeTabBadge(_ badge: TabSwitcherStaticView, in container: UIView) {
        container.addSubview(badge)
        NSLayoutConstraint.activate([
            badge.centerXAnchor.constraint(equalTo: container.centerXAnchor),
            badge.centerYAnchor.constraint(equalTo: container.centerYAnchor),
            badge.widthAnchor.constraint(equalToConstant: Constants.tabBadgeSize),
            badge.heightAnchor.constraint(equalToConstant: Constants.tabBadgeSize),
        ])
    }

    // MARK: - Vertical bar

    /// iPhone Duo's vertical bar takes over back, chats and tabs, so the header keeps its title and New Chat.
    var hostsButtonsInVerticalBar = false {
        didSet {
            guard hostsButtonsInVerticalBar != oldValue else { return }
            applyState()
        }
    }

    /// Called while the vertical bar hosts the buttons and the ones it should show change, as voice chat hides some.
    var verticalBarButtonsDidChange: (() -> Void)?

    /// For the top of the vertical bar: back and chats, each on its own, where the browser puts its navigation.
    /// Voice chat leaves them out, as the header hides them.
    var verticalBarTopButtonGroups: [VerticalBarControlsView.ButtonGroup] {
        guard state.voiceBackgroundColor == nil else { return [] }
        return [verticalBarLeadingButton, verticalBarChatListButton].compactMap { $0 }.map {
            VerticalBarControlsView.ButtonGroup(buttons: [$0])
        }
    }

    /// For the vertical bar's bottom group, between Fire and the menu as when browsing.
    var verticalBarTabSwitcher: UIView { verticalBarTabSwitcherButton }

    private var verticalBarButtonsAll: [UIButton] {
        [verticalBarLeadingButton, verticalBarChatListButton, verticalBarTabSwitcherButton].compactMap { $0 }
    }

    private lazy var verticalBarLeadingButton: UIButton? = switch layout {
    case .standard:
        makeVerticalBarButton(image: DesignSystemImages.Glyphs.Size24.close,
                              accessibilityLabel: UserText.aiChatHeaderCloseTabAccessibilityLabel,
                              action: #selector(closeTapped))
    case .newTabActionsWithHomeButton:
        makeVerticalBarButton(image: DesignSystemImages.Glyphs.Size24.chevronLeft,
                              accessibilityLabel: UserText.homeTabTitle,
                              action: #selector(homeTapped))
    case .newTabActions:
        nil
    }

    private lazy var verticalBarChatListButton = makeVerticalBarButton(image: DesignSystemImages.Glyphs.Size24.chats,
                                                                       accessibilityLabel: UserText.aiChatHeaderRecentChatsAccessibilityLabel,
                                                                       action: #selector(chatListTapped))

    private lazy var verticalBarTabSwitcherButton: TabSwitcherStaticButton = {
        let button = TabSwitcherStaticButton(showMenuOnLongPress: false)
        button.addTarget(self, action: #selector(tabSwitcherTapped), for: .touchUpInside)
        button.tintColor = UIColor(designSystemColor: .icons)
        button.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            button.widthAnchor.constraint(equalToConstant: BrowserChromeButton.toolbarButtonSize),
            button.heightAnchor.constraint(equalToConstant: BrowserChromeButton.toolbarButtonSize),
        ])
        button.tabCount = tabIconState.count
        button.hasUnread = tabIconState.hasUnread
        button.isFireMode = tabIconState.isFireMode
        return button
    }()

    private func makeVerticalBarButton(image: UIImage, accessibilityLabel: String, action: Selector) -> UIButton {
        let button = BrowserChromeButton.createToolbarButton(title: accessibilityLabel, image: image)
        button.addTarget(self, action: action, for: .touchUpInside)
        return button
    }

    // MARK: - Right pair stand-in

    /// This header is shared by every tab, so it is part of the new tab growing in over the old one.
    /// When the Plus menu closes into a new tab, UIKit fades the button's glass back in (~0.5 s) and
    /// nothing in its API skips that, so the pill looks blurry on the growing tab. A fresh, menu-free copy
    /// covers the real pill until the new tab has opened. See `NewTabOpeningObserving`.
    /// Told by the Plus button once UIKit has shown its glass again after a fading menu.
    private var menuFadeOutFinished: (() -> Void)?

    private func takeMenuFadeOutFinished() -> (() -> Void)? {
        defer { menuFadeOutFinished = nil }
        return menuFadeOutFinished
    }

    private func coverRightPairWithStandIn() {
        let standIn = makeRightPairStandIn()
        let pillAlpha = rightPairPill.alpha
        UIView.performWithoutAnimation {
            addSubview(standIn)
            NSLayoutConstraint.activate([
                standIn.topAnchor.constraint(equalTo: rightPairPill.topAnchor),
                standIn.leadingAnchor.constraint(equalTo: rightPairPill.leadingAnchor),
                standIn.trailingAnchor.constraint(equalTo: rightPairPill.trailingAnchor),
                standIn.bottomAnchor.constraint(equalTo: rightPairPill.bottomAnchor),
            ])
            layoutIfNeeded()
            standIn.alpha = pillAlpha
            rightPairPill.alpha = 0
        }
        let restorePill = { [weak self, weak standIn] in
            standIn?.removeFromSuperview()
            self?.rightPairPill.alpha = pillAlpha
        }
        // UIKit hides the real button until its menu animation ends, which can be after the new tab is in,
        // so the stand-in stays until both have happened.
        var pendingEvents = newTabOpening == nil ? 1 : 2
        let eventHappened = {
            pendingEvents -= 1
            if pendingEvents == 0 { restorePill() }
        }
        menuFadeOutFinished = eventHappened
        newTabOpening?.afterNewTabOpens(eventHappened)
    }

    private func makeRightPairStandIn() -> AIChatHeaderGlassPill {
        let items = tabSwitcherButton.isHidden ? [makePlusIconStandIn()] : [makePlusIconStandIn(), makeTabSwitcherStandIn()]
        let pill = Self.makeRightPairPill(holding: items, usesFloatingAIChrome: usesFloatingAIChrome)
        pill.applyShadow(dimmed: state.isOnboardingLocked)
        pill.isUserInteractionEnabled = false
        return pill
    }

    private func makePlusIconStandIn() -> UIView {
        let icon = UIImageView(image: Self.plusIcon.withRenderingMode(.alwaysTemplate))
        icon.tintColor = newChatButton.tintColor
        icon.contentMode = .center
        icon.translatesAutoresizingMaskIntoConstraints = false
        return icon
    }

    private func makeTabSwitcherStandIn() -> UIView {
        let holder = UIView()
        holder.tintColor = tabSwitcherButton.tintColor
        holder.translatesAutoresizingMaskIntoConstraints = false
        let badge = TabSwitcherStaticView()
        badge.translatesAutoresizingMaskIntoConstraints = false
        tabIconState.apply(to: badge)
        Self.placeTabBadge(badge, in: holder)
        return holder
    }

    private func updateButtonShadows() {
        glassPills.forEach { $0.applyShadow(dimmed: state.isOnboardingLocked) }
    }

    @objc private func closeTapped() { delegate?.aiChatTabChatHeaderDidTapClose() }
    @objc private func homeTapped() { delegate?.aiChatTabChatHeaderDidTapHome() }
    @objc private func chatListTapped() { delegate?.aiChatTabChatHeaderDidTapChatList() }
    @objc private func newChatTapped() { delegate?.aiChatTabChatHeaderDidTapNewChat() }
    @objc private func tabSwitcherTapped() { delegate?.aiChatTabChatHeaderDidTapTabSwitcher() }
    @objc private func upgradeTapped() {
        if isUpgradePlateVisible {
            delegate?.aiChatTabChatHeaderDidTapUpgrade()
        }
    }
}

/// Plain container that fades alpha while highlighted to give buttons-without-chrome a tactile press state.
private final class HighlightableContainerView: UIControl {
    override var isHighlighted: Bool {
        didSet {
            UIView.animate(withDuration: 0.1) {
                self.alpha = self.isHighlighted ? 0.5 : 1.0
            }
        }
    }
}

/// Cancels the host control's tracking once the finger moves onto a sibling control, so a tap on one
/// icon in the shared pill can't fire when released over its neighbour. Observational only; with no
/// siblings it never cancels, leaving the control's taps, long-press, and menus normal.
private final class SiblingTouchGuard: UIGestureRecognizer {
    override init(target: Any?, action: Selector?) {
        super.init(target: target, action: action)
        delaysTouchesBegan = false
        delaysTouchesEnded = false
        cancelsTouchesInView = false
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent) {
        super.touchesMoved(touches, with: event)
        guard let control = view as? UIControl,
              let touch = touches.first,
              let container = control.superview else { return }
        let location = touch.location(in: container)
        for case let sibling as UIControl in container.subviews
        where sibling !== control && sibling.isUserInteractionEnabled && sibling.isEnabled && !sibling.isHidden && sibling.frame.contains(location) {
            control.cancelTracking(with: event)
            return
        }
    }

    // Must leave `.possible` when the touch ends; otherwise UIKit keeps the gesture graph blocked and the whole app stops responding.
    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent) {
        super.touchesEnded(touches, with: event)
        state = .failed
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent) {
        super.touchesCancelled(touches, with: event)
        state = .failed
    }
}
