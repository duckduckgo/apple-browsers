//
//  BrowserToolbarView.swift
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

import Persistence
import UIKit

final class FloatingMaterialRefreshScheduler: NSObject {
    private let notificationCenter: NotificationCenter
    private let canRefresh: () -> Bool
    private var pendingRefresh: (() -> Void)?
    private var isScheduled = false

    init(notificationCenter: NotificationCenter = .default, canRefresh: @escaping () -> Bool) {
        self.notificationCenter = notificationCenter
        self.canRefresh = canRefresh
        super.init()
        notificationCenter.addObserver(self, selector: #selector(schedulePendingRefresh), name: UIScene.didActivateNotification, object: nil)
        notificationCenter.addObserver(self, selector: #selector(schedulePendingRefresh), name: UIApplication.didBecomeActiveNotification, object: nil)
    }

    convenience init(view: UIView) {
        self.init { [weak view] in
            guard let view else { return false }
            if let scene = view.window?.windowScene {
                return scene.activationState == .foregroundActive
            }
            return UIApplication.shared.applicationState != .background
        }
    }

    deinit {
        notificationCenter.removeObserver(self)
    }

    func schedule(_ refresh: @escaping () -> Void) {
        pendingRefresh = refresh
        schedulePendingRefresh()
    }

    @objc private func schedulePendingRefresh() {
        guard pendingRefresh != nil, canRefresh(), !isScheduled else { return }
        isScheduled = true
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            isScheduled = false
            guard canRefresh() else { return }
            let refresh = pendingRefresh
            pendingRefresh = nil
            refresh?()
        }
    }

    func deferIfNeeded(_ refresh: @escaping () -> Void) -> Bool {
        guard !canRefresh() else { return false }
        schedule(refresh)
        return true
    }
}

enum FloatingOmnibarSwipeDirection: Equatable {
    case left
    case right
}

enum FloatingOmnibarSwipeGeometry {

    static let fieldSpacing: CGFloat = 32

    static func visibleRects(bounds: CGRect,
                             progress: CGFloat,
                             direction: FloatingOmnibarSwipeDirection) -> (outgoing: CGRect, incoming: CGRect) {
        let progress = max(0, min(progress, 1))
        let spacingRampIn = max(0, min((progress - 0.2) / 0.1, 1))
        let spacingRampOut = 1 - max(0, min((progress - 0.9) / 0.1, 1))
        let spacing = fieldSpacing * min(spacingRampIn, spacingRampOut)
        let outgoingWidth = max(bounds.width * (1 - progress) - spacing / 2, 0)
        let incomingWidth = max(bounds.width * progress - spacing / 2, 0)

        switch direction {
        case .left:
            return (
                CGRect(x: 0, y: 0, width: outgoingWidth, height: bounds.height),
                CGRect(x: bounds.width - incomingWidth, y: 0, width: incomingWidth, height: bounds.height)
            )
        case .right:
            return (
                CGRect(x: bounds.width - outgoingWidth, y: 0, width: outgoingWidth, height: bounds.height),
                CGRect(x: 0, y: 0, width: incomingWidth, height: bounds.height)
            )
        }
    }

    static func trailingTranslationX(bounds: CGRect, visibleRect: CGRect) -> CGFloat {
        visibleRect.maxX - bounds.maxX
    }

    static func leadingTranslationX(bounds: CGRect, visibleRect: CGRect) -> CGFloat {
        visibleRect.minX - bounds.minX
    }
}

struct FloatingOmnibarSwipeMorph {

    let incomingBarAlpha: CGFloat
    let outgoingTextAlpha: CGFloat
    let incomingTextAlpha: CGFloat

    static func values(progress: CGFloat) -> FloatingOmnibarSwipeMorph {
        let progress = max(0, min(progress, 1))
        let incomingBarAlpha = normalized(progress, from: 0.2, to: 0.32)
        let outgoingTextAlpha = 1 - normalized(progress, from: 0.2, to: 0.5)
        let incomingTextAlpha = normalized(progress, from: 0.35, to: 0.55)

        return FloatingOmnibarSwipeMorph(
            incomingBarAlpha: incomingBarAlpha,
            outgoingTextAlpha: outgoingTextAlpha,
            incomingTextAlpha: incomingTextAlpha
        )
    }

    private static func normalized(_ value: CGFloat, from start: CGFloat, to end: CGFloat) -> CGFloat {
        max(0, min((value - start) / (end - start), 1))
    }
}

/// Custom bottom toolbar container (replaces `UIToolbar`) with widened touch targets matching legacy `HitTestingToolbar` behavior.
final class BrowserToolbarView: UIView {

    static let extendedHitWidth: CGFloat = 45
    static let floatingButtonsHeight: CGFloat = 62
    /// Button row height when the address field is hosted in the bottom floating chrome.
    static let floatingEmbeddedButtonsHeight: CGFloat = 44

    /// Non-floating (legacy) buttons-only bar height, matching the original `UIToolbar` on `main`.
    /// The floating style uses the taller `buttonsHeight`.
    static let legacyButtonsHeight: CGFloat = 49

    static let omnibarHorizontalInset: CGFloat = -8
    private static let horizontalEdgePadding: CGFloat = 8
    /// Extra horizontal inset for the button row in the non-floating (legacy) style so the outer
    /// buttons sit where the production `UIToolbar` placed them. Tuned to match production's
    /// end-button centres; the floating style keeps the tighter `horizontalEdgePadding`.
    private static let legacyButtonRowHorizontalPadding: CGFloat = 20
    /// Mirrors `DefaultOmniBarView`'s text-area padding.
    private static let embeddedAddressBarTextAreaPadding: CGFloat = 16

    /// Killswitch for the compact bottom chrome spacing (`FeatureFlag.compactBottomAddressBarSpacing`).
    /// Set once at launch so the layout can't change mid-session.
    static var usesCompactBottomSpacing = true

    /// Distance from the glass edge to the centre of the outermost icon in either row of the
    /// combined bottom chrome: the address field's padding plus its leading icon's centre.
    static var floatingEmbeddedAddressBarIconInset: CGFloat {
        guard usesCompactBottomSpacing else { return floatingStandaloneButtonIconInset }
        return embeddedAddressBarTextAreaPadding + OmniBarMetrics.leadingItemCenterFromFieldEdge
    }

    /// Inset for the combined (bottom) floating button row, so its outer buttons' centres line up
    /// with the address field's outer icons. Fire stays centred: the row is symmetric and its
    /// buttons are spaced by their centres.
    static var floatingEmbeddedButtonRowHorizontalPadding: CGFloat {
        floatingEmbeddedAddressBarIconInset - horizontalEdgePadding - BrowserChromeButton.toolbarButtonSize / 2
    }

    /// Distance from the glass edge to the centre of the outer buttons of the buttons-only pill.
    static let floatingStandaloneButtonIconInset =
        embeddedAddressBarTextAreaPadding + BrowserChromeButton.toolbarButtonSize / 2

    /// Inset for the buttons-only pill's row on iOS 26+, putting its outer buttons on
    /// `floatingStandaloneButtonIconInset`.
    static let floatingStandaloneConcentricButtonRowHorizontalPadding =
        floatingStandaloneButtonIconInset - horizontalEdgePadding - BrowserChromeButton.toolbarButtonSize / 2
    /// Inner side inset of the standalone (top address bar) floating toolbar.
    static let floatingStandaloneButtonRowHorizontalPadding: CGFloat = 16
    // This is only used in floating UI
    static let floatingUICornerRadius: CGFloat = 40
    /// Layer shadow under the floating glass. None on iOS 26+: Liquid Glass draws its own, and
    /// compositing another dynamic shadow on top of it doubles it up.
    static var floatingShadowOpacity: CGFloat {
        if #available(iOS 26.0, *) { return 0 }
        return 0.12
    }
    static let floatingShadowRadius: CGFloat = 10
    static let floatingShadowOffset = CGSize(width: 0, height: 4)

    static let floatingEmbeddedHorizontalInset: CGFloat = 16
    /// Outer inset of the combined bottom chrome on displays with square corners (home-button
    /// devices). There is no rounded display corner to stay concentric with, so the glass can sit
    /// closer to the edges and give the page more room.
    static let floatingEmbeddedSquareCornerInset: CGFloat = 8
    /// Fallback inset before the concentric safe-area guide resolves.
    static let floatingEmbeddedConcentricInset: CGFloat = 20
    /// Extra inset on top of the concentric guide, so the pill isn't flush with the display corner.
    static let floatingConcentricTuck: CGFloat = 4
    /// Outer side inset of the standalone top-address-bar toolbar.
    static let floatingStandaloneHorizontalInset: CGFloat = 24
    /// Legacy inset kept for pre-iOS-26 callers; superseded by `floatingEmbeddedConcentricInset`.
    static let floatingConcentricGlassInset: CGFloat = 20
    private static let floatingStandaloneBarOuterInsets = UIEdgeInsets(top: 0, left: floatingStandaloneHorizontalInset, bottom: 0, right: floatingStandaloneHorizontalInset)
    private static let legacyBarOuterInsets = UIEdgeInsets.zero

    /// In the floating style the toolbar is laid out against the safe-area bottom (so the chrome
    /// hide/show math stays valid), but the capsule should float this close to the physical device
    /// bottom. The glass is shifted down into the home-indicator region by the difference. Matches
    /// `floatingEmbeddedHorizontalInset` so the capsule keeps an even inset on every edge.
    static let floatingEmbeddedBottomMargin: CGFloat = floatingEmbeddedHorizontalInset
    static let floatingStandaloneBottomMargin: CGFloat = 21

    static func floatingOuterHorizontalInset(for addressBarPosition: AddressBarPosition) -> CGFloat {
        if #available(iOS 26.0, *) {
            return addressBarPosition.isBottom ? floatingEmbeddedHorizontalInset : floatingEmbeddedConcentricInset
        }
        return addressBarPosition.isBottom ? floatingEmbeddedHorizontalInset : floatingStandaloneHorizontalInset
    }

    /// Physical edge inset: the guide's own inset plus a tuck, or the fallback if unresolved.
    static func floatingPhysicalInset(guideInsets: (left: CGFloat, right: CGFloat)) -> CGFloat {
        let resolved = min(max(0, guideInsets.left), max(0, guideInsets.right))
        return max(resolved + floatingConcentricTuck, floatingEmbeddedConcentricInset)
    }

    /// Physical inset of a buttons-only floating toolbar from each edge of `host`.
    @available(iOS 26.0, *)
    static func floatingPhysicalInset(in host: UIView) -> CGFloat {
        floatingPhysicalInset(guideInsets: horizontalGuideInsets(in: host))
    }

    /// Extra inset needed inside the guide to reach `physicalInset`; zero once the guide covers it.
    static func embeddedRestStateInnerInset(guideInset: CGFloat, physicalInset: CGFloat = floatingEmbeddedConcentricInset) -> CGFloat {
        max(0, physicalInset - max(0, guideInset))
    }

    static func floatingBottomMargin(for addressBarPosition: AddressBarPosition) -> CGFloat {
        if #available(iOS 26.0, *) {
            return addressBarPosition.isBottom ? floatingEmbeddedBottomMargin : floatingEmbeddedConcentricInset
        }
        return addressBarPosition.isBottom ? floatingEmbeddedBottomMargin : floatingStandaloneBottomMargin
    }

    /// Inner padding of the combined bottom floating chrome (address field + buttons). The standalone
    /// floating toolbar used in top-address-bar mode keeps the original 2pt padding.
    static let floatingEmbeddedTopContentPadding: CGFloat = 14
    static var floatingEmbeddedBottomContentPadding: CGFloat { usesCompactBottomSpacing ? 12 : 16 }
    private static var floatingEmbeddedOmnibarToButtonsSpacing: CGFloat { usesCompactBottomSpacing ? 6 : 12 }
    private static let defaultVerticalContentPadding: CGFloat = 2
    private static let defaultOmnibarToButtonsSpacing: CGFloat = 2
    private static let expandedContentToOmnibarSpacing: CGFloat = 8
    private static let expandedButtonsBottomPadding: CGFloat = 10
    private static let expandedContentTopPadding: CGFloat = 8
    private static let expandedContentBottomPadding: CGFloat = 4
    private static let expandAnimationDuration: TimeInterval = 0.36
    private static let collapseAnimationDuration: TimeInterval = 0.24
    private static let contentFadeDuration: TimeInterval = 0.18

    private let materialBackgroundView: UIVisualEffectView = {
        if #available(iOS 26.0, *) {
            let effect = UIGlassEffect(style: .regular)
            let view = UIVisualEffectView(effect: effect)
            view.translatesAutoresizingMaskIntoConstraints = false
            return view
        } else {
            let effect = UIBlurEffect(style: .systemThinMaterial)
            let view = UIVisualEffectView(effect: effect)
            view.translatesAutoresizingMaskIntoConstraints = false
            return view
        }
    }()
    private var materialInterfaceStyle: UIUserInterfaceStyle?
    private var appliedMaterialInterfaceStyle: UIUserInterfaceStyle?
    private lazy var materialRefreshScheduler = FloatingMaterialRefreshScheduler(view: self)

    private let buttonStack: UIStackView = {
        let stack = UIStackView()
        stack.axis = .horizontal
        stack.alignment = .center
        stack.distribution = .equalCentering
        stack.isLayoutMarginsRelativeArrangement = true
        stack.layoutMargins = UIEdgeInsets(top: 0, left: BrowserToolbarView.horizontalEdgePadding, bottom: 0, right: BrowserToolbarView.horizontalEdgePadding)
        stack.clipsToBounds = true
        stack.setContentCompressionResistancePriority(.defaultLow, for: .vertical)
        stack.translatesAutoresizingMaskIntoConstraints = false
        return stack
    }()

    private let contentStack: UIStackView = {
        let stack = UIStackView()
        stack.axis = .vertical
        stack.alignment = .fill
        stack.distribution = .fill
        stack.spacing = defaultOmnibarToButtonsSpacing
        stack.translatesAutoresizingMaskIntoConstraints = false
        return stack
    }()

    private let omnibarContainer: UIView = {
        let view = UIView()
        view.translatesAutoresizingMaskIntoConstraints = false
        return view
    }()

    private let expandedContentContainer: UIView = {
        let view = UIView()
        view.translatesAutoresizingMaskIntoConstraints = false
        return view
    }()
    
    private lazy var omnibarHeightConstraint: NSLayoutConstraint = {
        let constraint = omnibarContainer.heightAnchor.constraint(equalToConstant: 0)
        omnibarContainer.setContentCompressionResistancePriority(.required, for: .vertical)
        omnibarContainer.setContentHuggingPriority(.required, for: .vertical)
        return constraint
    }()
    /// Hosts the glass so the home-indicator shift can be applied to a plain view. Transforming
    /// `UIVisualEffectView` itself makes Liquid Glass interpolate independently of `contentView`.
    private let chromeContainer: UIView = {
        let view = UIView()
        view.translatesAutoresizingMaskIntoConstraints = false
        view.backgroundColor = .clear
        return view
    }()
    private let chromeContentHost: UIView = {
        let view = UIView()
        view.translatesAutoresizingMaskIntoConstraints = false
        view.backgroundColor = .clear
        view.clipsToBounds = true
        view.layer.cornerCurve = .continuous
        return view
    }()
    private lazy var buttonsHeightConstraint = chromeContainer.heightAnchor.constraint(equalToConstant: Self.legacyButtonsHeight)
    private lazy var buttonRowHeightConstraint: NSLayoutConstraint = {
        let constraint = buttonStack.heightAnchor.constraint(equalToConstant: 0)
        constraint.isActive = false
        return constraint
    }()
    private lazy var expandedContentHeightConstraint = expandedContentContainer.heightAnchor.constraint(equalToConstant: 0)
    private lazy var materialBackgroundTopConstraint = chromeContainer.topAnchor.constraint(equalTo: topAnchor)
    private lazy var contentStackTopConstraint = contentStack.topAnchor.constraint(equalTo: chromeContentHost.topAnchor, constant: Self.defaultVerticalContentPadding)
    private lazy var contentStackBottomConstraint = contentStack.bottomAnchor.constraint(equalTo: chromeContentHost.bottomAnchor, constant: -Self.defaultVerticalContentPadding)
    private var materialBackgroundLeadingConstraint: NSLayoutConstraint!
    private var materialBackgroundTrailingConstraint: NSLayoutConstraint!
    private var materialBackgroundBottomConstraint: NSLayoutConstraint!
    private var contentStackLeadingConstraint: NSLayoutConstraint!
    private var contentStackTrailingConstraint: NSLayoutConstraint!
    private weak var hostedOmnibarView: UIView?
    private weak var swipeIncomingOmnibarView: UIView?
    private var swipeIncomingOmnibarConstraints: [NSLayoutConstraint] = []
    private var isOmnibarMorphing = false
    private let outgoingSwipeMask = CAShapeLayer()
    private let incomingSwipeMask = CAShapeLayer()
    private weak var hostedExpandedContentView: UIView?
    private var isFloatingStyleEnabled = false
    /// How far the glass capsule is shifted down from its safe-area-anchored layout position so it
    /// floats near the device bottom (see `floatingBottomMargin`). Kept in sync with the host's
    /// safe-area inset in `layoutSubviews`; also widens the hit-test region.
    private var floatingBottomOffset: CGFloat = 0
    var onFloatingBottomOffsetChange: (() -> Void)?
    /// Extra translation applied while the split (top address bar) pill hides. The layout slot stays
    /// put so we can slide a plain container instead of moving `UIVisualEffectView` via Auto Layout.
    private var standaloneHideProgress: CGFloat = 0
    /// Maps the resting panel onto the domain pill's pose while the two hand over.
    private var morphTransform: CGAffineTransform = .identity
    /// True while the domain pill draws the glass and this bar only contributes its content.
    private var isGlassHandedOff = false
    private enum CornerStyle {
        case square, concentric, capsule
    }
    private var appliedCornerStyle: CornerStyle?
    /// The tab switcher reuses this bar purely for button-position parity with the browser, but
    /// paints its own backdrop — so in the non-floating style its own background must stay clear.
    private var isLegacyBackgroundTransparent = false
    private var toolbarButtonViews: [UIView] = []
    private var horizontalOuterInsetsOverride: (left: CGFloat, right: CGFloat)?
    private(set) var usesCompactStandaloneHeight = false
    /// Resolves the safe area and corner guides from this view instead of the superview, for copies laid out away from where they'll show.
    weak var layoutReferenceView: UIView? {
        didSet { setNeedsLayout() }
    }
    private var layoutHost: UIView? { layoutReferenceView ?? superview }

    private var hasEmbeddedOmnibar: Bool {
        omnibarHeightConstraint.constant > 0
    }

    private var hasExpandedContent: Bool {
        expandedContentHeightConstraint.constant > 0
    }

    private var usesStandaloneFloatingChrome: Bool {
        isFloatingStyleEnabled && !hasEmbeddedOmnibar
    }

    private var currentBarOuterInsets: UIEdgeInsets {
        guard isFloatingStyleEnabled else { return Self.legacyBarOuterInsets }
        if #available(iOS 26.0, *) {
            return floatingRestStateOuterInsets
        }
        guard usesEmbeddedBottomChromeMetrics else { return Self.floatingStandaloneBarOuterInsets }
        return UIEdgeInsets(top: 0, left: embeddedOuterInset, bottom: 0, right: embeddedOuterInset)
    }

    /// Adds only the inset not already provided by the guide.
    @available(iOS 26.0, *)
    private var floatingRestStateOuterInsets: UIEdgeInsets {
        if usesEmbeddedBottomChromeMetrics {
            let barInsets = Self.verticalBarInsets(in: layoutHost)
            return UIEdgeInsets(top: 0,
                                left: barInsets.left + embeddedOuterInset,
                                bottom: 0,
                                right: barInsets.right + embeddedOuterInset)
        }
        guard let host = layoutHost, host.bounds.width > 0 else {
            return UIEdgeInsets(
                top: 0,
                left: Self.floatingEmbeddedConcentricInset,
                bottom: 0,
                right: Self.floatingEmbeddedConcentricInset)
        }
        return Self.floatingStandaloneOuterInsets(in: host)
    }

    /// Resting outer insets of a buttons-only floating toolbar laid out in `host`.
    @available(iOS 26.0, *)
    static func floatingStandaloneOuterInsets(in host: UIView) -> UIEdgeInsets {
        let guideInsets = horizontalGuideInsets(in: host)
        let physicalInset = floatingPhysicalInset(guideInsets: guideInsets)
        return UIEdgeInsets(
            top: 0,
            left: max(guideInsets.left, physicalInset),
            bottom: 0,
            right: max(guideInsets.right, physicalInset))
    }

    /// Distance from the physical bottom edge to the corner-adapted safe area guide.
    @available(iOS 26.0, *)
    static func verticalGuideBottomInset(in view: UIView) -> CGFloat {
        let layoutFrame = view.layoutGuide(for: .safeArea(cornerAdaptation: .vertical)).layoutFrame
        guard !layoutFrame.isEmpty else { return 0 }
        return max(0, view.bounds.maxY - layoutFrame.maxY)
    }

    /// Floating offset of a buttons-only toolbar in `host`, whatever this toolbar currently hosts.
    @available(iOS 26.0, *)
    static func standaloneFloatingBottomOffset(in host: UIView) -> CGFloat {
        embeddedRestStateBottomOffset(guideBottomGap: verticalGuideBottomInset(in: host),
                                      physicalInset: floatingPhysicalInset(in: host))
    }

    /// Shift that puts the bottom `physicalInset` from the physical edge, matching the sides.
    static func embeddedRestStateBottomOffset(guideBottomGap: CGFloat, physicalInset: CGFloat = floatingEmbeddedConcentricInset) -> CGFloat {
        guideBottomGap - physicalInset
    }

    /// Physical horizontal inset for the current chrome layout.
    @available(iOS 26.0, *)
    private var floatingHorizontalInset: CGFloat {
        if usesEmbeddedBottomChromeMetrics {
            return embeddedOuterInset
        }
        guard let host = layoutHost, host.bounds.width > 0 else { return Self.floatingEmbeddedConcentricInset }
        return Self.floatingPhysicalInset(in: host)
    }

    /// Outer inset (sides and bottom) of the combined bottom chrome in `host`.
    /// Reads the window's safe area, which reserves the home indicator only on displays with rounded
    /// corners. A host laid out off-window uses its own safe area or the key window's, whichever is
    /// larger, so copies match the live bar.
    static func floatingEmbeddedOuterInset(in host: UIView?) -> CGFloat {
        if let window = host?.window {
            return floatingEmbeddedOuterInset(windowSafeAreaBottom: window.safeAreaInsets.bottom)
        }
        let keyWindowBottom = UIApplication.shared.connectedScenes
            .compactMap { ($0 as? UIWindowScene)?.keyWindow }
            .first?.safeAreaInsets.bottom
        let hostBottom = host?.safeAreaInsets.bottom ?? 0
        guard keyWindowBottom != nil || hostBottom > 0 else {
            return floatingEmbeddedOuterInset(windowSafeAreaBottom: nil)
        }
        return floatingEmbeddedOuterInset(windowSafeAreaBottom: max(hostBottom, keyWindowBottom ?? 0))
    }

    /// Square corners leave no home-indicator inset; nil (no window yet) assumes rounded corners.
    static func floatingEmbeddedOuterInset(windowSafeAreaBottom: CGFloat?) -> CGFloat {
        guard usesCompactBottomSpacing, let windowSafeAreaBottom, windowSafeAreaBottom <= 0 else { return floatingEmbeddedHorizontalInset }
        return floatingEmbeddedSquareCornerInset
    }

    private var embeddedOuterInset: CGFloat {
        Self.floatingEmbeddedOuterInset(in: layoutHost)
    }

    /// Side safe area taken by iPhone Duo's vertical status bar, which the combined bottom chrome must stay beside.
    /// Zero elsewhere, so the bar keeps running under a landscape sensor housing on other iPhones.
    static func verticalBarInsets(in view: UIView?) -> (left: CGFloat, right: CGFloat) {
#if canImport(UIKit, _version: 9127.0.85)
        if #available(iOS 27.1, *), let view, VerticalBarControlsView.hasVerticalBar(in: view) {
            return (view.safeAreaInsets.left, view.safeAreaInsets.right)
        }
#endif
        return (0, 0)
    }

    private static let largePhoneScreenMinimumSide: CGFloat = 600
    private static let bottomBarRegionExtent: CGFloat = 60

    /// iPhone Duo's inner screen; no other iPhone screen is this wide in portrait.
    static func isOnLargePhoneScreen(_ view: UIView) -> Bool {
        guard view.traitCollection.userInterfaceIdiom == .phone, let screen = view.window?.windowScene?.screen else { return false }
        return min(screen.bounds.width, screen.bounds.height) >= largePhoneScreenMinimumSide
    }

    /// Wherever iPhone Duo's inner screen has no vertical bar, its status items run along the top and a top bar of `extent` sits beside them.
    static func topBarRegionBesideStatusItems(in view: UIView,
                                              extent: CGFloat,
                                              duoSupportSettings: any KeyedStoring<DuoSupportDebugKeys>) -> UIEdgeInsets? {
#if canImport(UIKit, _version: 9127.0.85)
        if #available(iOS 27.1, *), isOnLargePhoneScreen(view),
           !VerticalBarControlsView.hasVerticalBar(in: view, duoSupportSettings: duoSupportSettings) {
            return view.edgeInsets(for: .bar(onEdge: UIRectEdge.top, extent: extent))
        }
#endif
        return nil
    }

    /// Distance from each physical edge to the corner-adapted safe area guide; zero if unresolved.
    @available(iOS 26.0, *)
    static func horizontalGuideInsets(in view: UIView) -> (left: CGFloat, right: CGFloat) {
#if canImport(UIKit, _version: 9127.0.85)
        // The inner screen's top bar can sit beside the status items, which the guide would then avoid at every height.
        if #available(iOS 27.1, *), isOnLargePhoneScreen(view) {
            let insets = view.edgeInsets(for: .bar(onEdge: UIRectEdge.bottom, extent: bottomBarRegionExtent))
            return (max(0, insets.left), max(0, insets.right))
        }
#endif
        let layoutFrame = view.layoutGuide(for: .safeArea(cornerAdaptation: .horizontal)).layoutFrame
        guard !layoutFrame.isEmpty else { return (0, 0) }
        return (max(0, layoutFrame.minX),
                max(0, view.bounds.maxX - layoutFrame.maxX))
    }

    private var currentButtonRowHorizontalPadding: CGFloat {
        guard isFloatingStyleEnabled else { return Self.legacyButtonRowHorizontalPadding }
        if #available(iOS 26.0, *) {
            return usesEmbeddedBottomChromeMetrics
                ? Self.floatingEmbeddedButtonRowHorizontalPadding
                : Self.floatingStandaloneConcentricButtonRowHorizontalPadding
        }
        return usesEmbeddedBottomChromeMetrics
            ? Self.floatingEmbeddedButtonRowHorizontalPadding
            : Self.floatingStandaloneButtonRowHorizontalPadding
    }

    private var currentContentStackHorizontalInset: CGFloat {
        if #available(iOS 26.0, *) {
            return Self.horizontalEdgePadding
        }
        return usesStandaloneFloatingChrome ? 0 : Self.horizontalEdgePadding
    }

    /// Buttons-only bar height for the current style. Floating standalone (top address bar) keeps the
    /// original 62pt row; the non-floating style matches the original `UIToolbar` height.
    private var buttonsOnlyHeight: CGFloat {
        Self.buttonsOnlyHeight(isFloating: isFloatingStyleEnabled, isCompact: usesCompactStandaloneHeight)
    }

    private var usesEmbeddedBottomChromeMetrics: Bool {
        isFloatingStyleEnabled && (hasEmbeddedOmnibar || isOmnibarMorphing)
    }

    private var currentTopContentPadding: CGFloat {
        usesEmbeddedBottomChromeMetrics ? Self.floatingEmbeddedTopContentPadding : standaloneVerticalContentPadding
    }

    private var currentBottomContentPadding: CGFloat {
        usesEmbeddedBottomChromeMetrics ? Self.floatingEmbeddedBottomContentPadding : standaloneVerticalContentPadding
    }

    private var standaloneVerticalContentPadding: CGFloat {
        usesCompactStandaloneHeight && isFloatingStyleEnabled ? 0 : Self.defaultVerticalContentPadding
    }

    private static func buttonsOnlyHeight(isFloating: Bool, isCompact: Bool) -> CGFloat {
        guard isFloating else { return legacyButtonsHeight }
        return isCompact ? floatingEmbeddedButtonsHeight : floatingButtonsHeight
    }

    private var currentOmnibarToButtonsSpacing: CGFloat {
        usesEmbeddedBottomChromeMetrics ? Self.floatingEmbeddedOmnibarToButtonsSpacing : Self.defaultOmnibarToButtonsSpacing
    }

    /// - Parameter isCompact: Whether a buttons-only floating bar uses the one-button-tall row.
    static func totalHeight(withOmnibarHeight omnibarHeight: CGFloat, isFloating: Bool, isCompact: Bool = false) -> CGFloat {
        guard omnibarHeight > 0 else {
            return buttonsOnlyHeight(isFloating: isFloating, isCompact: isCompact)
        }
        if isFloating {
            return floatingEmbeddedTopContentPadding
                + floatingEmbeddedBottomContentPadding
                + floatingEmbeddedButtonsHeight
                + omnibarHeight
                + floatingEmbeddedOmnibarToButtonsSpacing
        }
        return (defaultVerticalContentPadding * 2) + legacyButtonsHeight + omnibarHeight + defaultOmnibarToButtonsSpacing
    }

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear

        addSubview(chromeContainer)
        chromeContainer.addSubview(materialBackgroundView)
        materialBackgroundView.contentView.addSubview(chromeContentHost)
        chromeContentHost.addSubview(contentStack)
        contentStack.addArrangedSubview(expandedContentContainer)
        contentStack.addArrangedSubview(omnibarContainer)
        contentStack.addArrangedSubview(buttonStack)

        chromeContainer.clipsToBounds = false
        materialBackgroundView.clipsToBounds = false
        expandedContentContainer.isHidden = true

        materialBackgroundView.contentView.layer.cornerCurve = .continuous

        materialBackgroundView.contentView.clipsToBounds = true
        materialBackgroundView.layer.shadowColor = UIColor.black.cgColor
        materialBackgroundView.layer.shadowOpacity = Float(Self.floatingShadowOpacity)
        materialBackgroundView.layer.shadowRadius = Self.floatingShadowRadius
        materialBackgroundView.layer.shadowOffset = Self.floatingShadowOffset

        materialBackgroundLeadingConstraint = chromeContainer.leadingAnchor.constraint(equalTo: leadingAnchor, constant: Self.legacyBarOuterInsets.left)
        materialBackgroundTrailingConstraint = chromeContainer.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -Self.legacyBarOuterInsets.right)
        materialBackgroundBottomConstraint = chromeContainer.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -Self.legacyBarOuterInsets.bottom)
        contentStackLeadingConstraint = contentStack.leadingAnchor.constraint(equalTo: chromeContentHost.leadingAnchor, constant: Self.horizontalEdgePadding)
        contentStackTrailingConstraint = contentStack.trailingAnchor.constraint(equalTo: chromeContentHost.trailingAnchor, constant: -Self.horizontalEdgePadding)

        NSLayoutConstraint.activate([
            materialBackgroundView.topAnchor.constraint(equalTo: chromeContainer.topAnchor),
            materialBackgroundView.leadingAnchor.constraint(equalTo: chromeContainer.leadingAnchor),
            materialBackgroundView.trailingAnchor.constraint(equalTo: chromeContainer.trailingAnchor),
            materialBackgroundView.bottomAnchor.constraint(equalTo: chromeContainer.bottomAnchor),
            chromeContentHost.topAnchor.constraint(equalTo: materialBackgroundView.contentView.topAnchor),
            chromeContentHost.leadingAnchor.constraint(equalTo: materialBackgroundView.contentView.leadingAnchor),
            chromeContentHost.trailingAnchor.constraint(equalTo: materialBackgroundView.contentView.trailingAnchor),
            chromeContentHost.bottomAnchor.constraint(equalTo: materialBackgroundView.contentView.bottomAnchor),
            materialBackgroundLeadingConstraint,
            materialBackgroundTrailingConstraint,
            materialBackgroundTopConstraint,
            materialBackgroundBottomConstraint,
            buttonsHeightConstraint,
            contentStackLeadingConstraint,
            contentStackTrailingConstraint,
            contentStackTopConstraint,
            contentStackBottomConstraint,
            expandedContentHeightConstraint,
            omnibarHeightConstraint,
        ])
        
        applyCurrentStyle(animated: false)
        updateCornerStyle()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    var arrangedToolbarButtonViews: [UIView] {
        toolbarButtonViews
    }

    func setFloatingStyleEnabled(_ enabled: Bool, animated: Bool = false) {
        guard isFloatingStyleEnabled != enabled else { return }
        isFloatingStyleEnabled = enabled
        applyCurrentStyle(animated: animated)
    }

    /// Keeps the bar's own background clear in the non-floating style (used by the tab switcher,
    /// which provides its own backdrop). No-op for the floating style, which is always clear.
    func setLegacyBackgroundTransparent(_ transparent: Bool) {
        guard isLegacyBackgroundTransparent != transparent else { return }
        isLegacyBackgroundTransparent = transparent
        applyCurrentStyle(animated: false)
    }

    func setToolbarButtons(_ views: [UIView]) {
        toolbarButtonViews = views
        guard !buttonStack.arrangedSubviews.elementsEqual(views, by: { $0 === $1 })
                || views.contains(where: { $0.superview !== buttonStack }) else { return }
        rebuildButtonRow()
    }

    private func rebuildButtonRow() {
        buttonStack.arrangedSubviews.forEach {
            buttonStack.removeArrangedSubview($0)
            $0.removeFromSuperview()
        }
        toolbarButtonViews.forEach { view in
            view.setContentCompressionResistancePriority(.defaultLow, for: .vertical)
            buttonStack.addArrangedSubview(view)
            (view as? BrowserChromeButton)?.menuPreviewContainer = { [weak self, weak view] in
                guard let self, let view, isFloatingStyleEnabled, view.isDescendant(of: self) else { return nil }
                return self
            }
        }
    }

    private func applyContentStackMetrics() {
        contentStackTopConstraint.constant = currentTopContentPadding
        if !hasExpandedContent {
            contentStackBottomConstraint.constant = -currentBottomContentPadding
        }
        let spacing = currentOmnibarToButtonsSpacing
        if contentStack.spacing != spacing {
            contentStack.spacing = spacing
        }
        if usesEmbeddedBottomChromeMetrics {
            buttonRowHeightConstraint.constant = Self.floatingEmbeddedButtonsHeight
            buttonRowHeightConstraint.isActive = true
        } else {
            buttonRowHeightConstraint.isActive = false
        }
        applyHorizontalChromeMetrics()
    }

    private func applyHorizontalChromeMetrics() {
        var insets = currentBarOuterInsets
        if let horizontalOuterInsetsOverride {
            insets.left = horizontalOuterInsetsOverride.left
            insets.right = horizontalOuterInsetsOverride.right
        }
        // `insets` are physical (left/right); these constraints are directional, so mirror in RTL.
        let isRightToLeft = effectiveUserInterfaceLayoutDirection == .rightToLeft
        materialBackgroundLeadingConstraint.constant = isRightToLeft ? insets.right : insets.left
        materialBackgroundTrailingConstraint.constant = isRightToLeft ? -insets.left : -insets.right
        if !hasExpandedContent {
            materialBackgroundTopConstraint.constant = insets.top
        }
        materialBackgroundBottomConstraint.constant = -insets.bottom
        contentStackLeadingConstraint.constant = currentContentStackHorizontalInset
        contentStackTrailingConstraint.constant = -currentContentStackHorizontalInset
        let buttonRowPadding = currentButtonRowHorizontalPadding
        let margins = UIEdgeInsets(top: 0, left: buttonRowPadding, bottom: 0, right: buttonRowPadding)
        if buttonStack.layoutMargins != margins {
            buttonStack.layoutMargins = margins
        }
    }

    /// Hosts `view` in the omnibar container, or detaches the hosted omnibar when `view` is nil.
    /// - Returns: Whether `view` is hosted in the container afterwards.
    @discardableResult
    func setOmnibarView(_ view: UIView?, height: CGFloat) -> Bool {
        endOmnibarSwipe()
        isOmnibarMorphing = false

        guard let view else {
            hostedOmnibarView?.removeFromSuperview()
            hostedOmnibarView = nil
            applyOmnibarDetachmentPose()
            return false
        }
        
        omnibarHeightConstraint.constant = height
        buttonsHeightConstraint.constant = Self.totalHeight(withOmnibarHeight: height, isFloating: isFloatingStyleEnabled)
        applyContentStackMetrics()
        view.translatesAutoresizingMaskIntoConstraints = false
        view.isUserInteractionEnabled = true
        (view as? DefaultOmniBarView)?.safeAreaManagedByContainer = false
        if !isHostingOmnibarView(view) {
            hostedOmnibarView?.removeFromSuperview()
            omnibarContainer.addSubview(view)
            // Activating the attachment constraints throws if the view is no longer in the container,
            // e.g. when a hierarchy callback triggered by `addSubview` re-hosted it elsewhere.
            guard view.superview === omnibarContainer else {
                hostedOmnibarView = nil
                applyOmnibarDetachmentPose()
                return false
            }
            hostedOmnibarView = view

            NSLayoutConstraint.activate([
                view.leadingAnchor.constraint(equalTo: omnibarContainer.leadingAnchor, constant: Self.omnibarHorizontalInset),
                view.trailingAnchor.constraint(equalTo: omnibarContainer.trailingAnchor, constant: -Self.omnibarHorizontalInset),
                view.topAnchor.constraint(equalTo: omnibarContainer.topAnchor),
                view.bottomAnchor.constraint(equalTo: omnibarContainer.bottomAnchor),
            ])
        }
        
        updateCornerStyle()
        scheduleHostedOmnibarMaterialRefresh()
        return true
    }

    func prepareForOmnibarDetachment() {
        endOmnibarSwipe()
        hostedOmnibarView?.removeFromSuperview()
        hostedOmnibarView = nil
        isOmnibarMorphing = true
        updateCornerStyle()
    }

    func applyOmnibarDetachmentPose() {
        omnibarHeightConstraint.constant = 0
        buttonsHeightConstraint.constant = buttonsOnlyHeight
        // Settled into the buttons-only pose now, so drop the embedded (bottom omnibar) metrics.
        isOmnibarMorphing = false
        applyContentStackMetrics()
        updateCornerStyle()
    }

    func prepareForOmnibarAttachment(height: CGFloat) {
        guard isFloatingStyleEnabled, hostedOmnibarView == nil else { return }
        isOmnibarMorphing = true
        omnibarHeightConstraint.constant = height
        buttonsHeightConstraint.constant = Self.totalHeight(withOmnibarHeight: height, isFloating: true)
        applyContentStackMetrics()
        updateCornerStyle()
    }

    var omnibarAttachmentWindowFrame: CGRect {
        omnibarContainer.convert(omnibarContainer.bounds.insetBy(dx: Self.omnibarHorizontalInset, dy: 0), to: nil)
    }

    func refreshMaterialAppearance(interfaceStyle: UIUserInterfaceStyle) {
        guard isFloatingStyleEnabled else { return }
        materialInterfaceStyle = interfaceStyle
        guard !materialRefreshScheduler.deferIfNeeded({ [weak self] in self?.refreshPendingMaterialAppearance() }) else { return }
        applyMaterialAppearanceIfNeeded()
        scheduleHostedOmnibarMaterialRefresh()
    }

    private func applyMaterialAppearanceIfNeeded() {
        guard let interfaceStyle = materialInterfaceStyle, appliedMaterialInterfaceStyle != interfaceStyle else { return }
        appliedMaterialInterfaceStyle = interfaceStyle
        UIView.performWithoutAnimation {
            if #available(iOS 26.0, *) {
                materialBackgroundView.overrideUserInterfaceStyle = .unspecified
                chromeContentHost.overrideUserInterfaceStyle = .unspecified
            } else {
                materialBackgroundView.overrideUserInterfaceStyle = interfaceStyle
                chromeContentHost.overrideUserInterfaceStyle = interfaceStyle
            }
            materialBackgroundView.effect = nil
            materialBackgroundView.effect = visibleMaterialEffect
            materialBackgroundView.setNeedsLayout()
        }
    }

    private func scheduleHostedOmnibarMaterialRefresh() {
        guard isFloatingStyleEnabled else { return }
        materialRefreshScheduler.schedule { [weak self] in
            self?.refreshPendingMaterialAppearance()
        }
    }

    private func refreshPendingMaterialAppearance() {
        guard isFloatingStyleEnabled else { return }
        applyMaterialAppearanceIfNeeded()
        (hostedOmnibarView as? DefaultOmniBarView)?.refreshMaterialAppearance(interfaceStyle: materialInterfaceStyle)
    }

    func isHostingOmnibarView(_ view: UIView) -> Bool {
        hostedOmnibarView === view && view.superview === omnibarContainer
    }

    func beginOmnibarSwipe(with incomingView: UIView) {
        endOmnibarSwipe()
        guard hostedOmnibarView != nil else { return }

        incomingView.translatesAutoresizingMaskIntoConstraints = false
        incomingView.isUserInteractionEnabled = false
        (incomingView as? DefaultOmniBarView)?.safeAreaManagedByContainer = false
        omnibarContainer.addSubview(incomingView)
        swipeIncomingOmnibarView = incomingView
        swipeIncomingOmnibarConstraints = [
            incomingView.leadingAnchor.constraint(equalTo: omnibarContainer.leadingAnchor, constant: Self.omnibarHorizontalInset),
            incomingView.trailingAnchor.constraint(equalTo: omnibarContainer.trailingAnchor, constant: -Self.omnibarHorizontalInset),
            incomingView.topAnchor.constraint(equalTo: omnibarContainer.topAnchor),
            incomingView.bottomAnchor.constraint(equalTo: omnibarContainer.bottomAnchor),
        ]
        NSLayoutConstraint.activate(swipeIncomingOmnibarConstraints)
        layoutIfNeeded()
        updateOmnibarSwipe(progress: 0, direction: .left)
    }

    func updateOmnibarSwipe(progress: CGFloat, direction: FloatingOmnibarSwipeDirection) {
        guard let outgoingView = hostedOmnibarView, let incomingView = swipeIncomingOmnibarView else { return }

        let outgoingMaskTarget = swipeMaskTarget(for: outgoingView)
        let incomingMaskTarget = swipeMaskTarget(for: incomingView)
        let outgoingRect = FloatingOmnibarSwipeGeometry.visibleRects(
            bounds: outgoingMaskTarget.bounds,
            progress: progress,
            direction: direction
        ).outgoing
        let incomingRect = FloatingOmnibarSwipeGeometry.visibleRects(
            bounds: incomingMaskTarget.bounds,
            progress: progress,
            direction: direction
        ).incoming

        let outgoingCorners: UIRectCorner
        let incomingCorners: UIRectCorner
        switch direction {
        case .left:
            outgoingCorners = [.topRight, .bottomRight]
            incomingCorners = [.topLeft, .bottomLeft]
        case .right:
            outgoingCorners = [.topLeft, .bottomLeft]
            incomingCorners = [.topRight, .bottomRight]
        }

        applySwipeMask(
            outgoingSwipeMask,
            to: outgoingMaskTarget,
            visibleRect: outgoingRect,
            roundedCorners: outgoingCorners
        )
        applySwipeMask(
            incomingSwipeMask,
            to: incomingMaskTarget,
            visibleRect: incomingRect,
            roundedCorners: incomingCorners
        )

        let morph = FloatingOmnibarSwipeMorph.values(progress: progress)
        incomingView.alpha = morph.incomingBarAlpha
        if let outgoingTextField = (outgoingView as? DefaultOmniBarView)?.textField {
            outgoingTextField.alpha = morph.outgoingTextAlpha
            let translationX: CGFloat
            if direction == .left {
                translationX = FloatingOmnibarSwipeGeometry.trailingTranslationX(
                    bounds: outgoingMaskTarget.bounds,
                    visibleRect: outgoingRect
                )
            } else {
                translationX = FloatingOmnibarSwipeGeometry.leadingTranslationX(
                    bounds: outgoingMaskTarget.bounds,
                    visibleRect: outgoingRect
                )
            }
            outgoingTextField.transform = CGAffineTransform(
                translationX: translationX,
                y: 0
            )
        }
        if let incomingTextField = (incomingView as? DefaultOmniBarView)?.textField {
            incomingTextField.alpha = morph.incomingTextAlpha
            let translationX: CGFloat
            if direction == .left {
                translationX = FloatingOmnibarSwipeGeometry.leadingTranslationX(
                    bounds: incomingMaskTarget.bounds,
                    visibleRect: incomingRect
                )
            } else {
                translationX = FloatingOmnibarSwipeGeometry.trailingTranslationX(
                    bounds: incomingMaskTarget.bounds,
                    visibleRect: incomingRect
                )
            }
            incomingTextField.transform = CGAffineTransform(
                translationX: translationX,
                y: 0
            )
        }
    }

    func endOmnibarSwipe() {
        if let outgoingTextField = (hostedOmnibarView as? DefaultOmniBarView)?.textField {
            outgoingTextField.alpha = 1
            outgoingTextField.transform = .identity
        }
        if let incomingTextField = (swipeIncomingOmnibarView as? DefaultOmniBarView)?.textField {
            incomingTextField.alpha = 1
            incomingTextField.transform = .identity
        }
        swipeIncomingOmnibarView?.alpha = 1
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        if let hostedOmnibarView {
            swipeMaskTarget(for: hostedOmnibarView).layer.mask = nil
        }
        if let swipeIncomingOmnibarView {
            swipeMaskTarget(for: swipeIncomingOmnibarView).layer.mask = nil
        }
        CATransaction.commit()
        NSLayoutConstraint.deactivate(swipeIncomingOmnibarConstraints)
        swipeIncomingOmnibarConstraints = []
        swipeIncomingOmnibarView?.removeFromSuperview()
        swipeIncomingOmnibarView = nil
    }

    private func applySwipeMask(_ mask: CAShapeLayer,
                                to view: UIView,
                                visibleRect: CGRect,
                                roundedCorners: UIRectCorner) {
        let cornerRadius = min(visibleRect.width, visibleRect.height) / 2
        let path = UIBezierPath(
            roundedRect: visibleRect,
            byRoundingCorners: roundedCorners,
            cornerRadii: CGSize(width: cornerRadius, height: cornerRadius)
        ).cgPath

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        mask.frame = view.bounds
        mask.path = path
        if view.layer.mask !== mask {
            view.layer.mask = mask
        }
        CATransaction.commit()
    }

    private func swipeMaskTarget(for view: UIView) -> UIView {
        (view as? DefaultOmniBarView)?.searchContainer ?? view
    }

    func setExpandedContentView(_ view: UIView?, height: CGFloat, animated: Bool) {
        guard let view else {
            let existingExpandedView = hostedExpandedContentView
            let collapseLayout = {
                self.expandedContentHeightConstraint.constant = 0
                self.contentStack.setCustomSpacing(0, after: self.expandedContentContainer)
                self.contentStackBottomConstraint.constant = -self.currentBottomContentPadding
                self.materialBackgroundTopConstraint.constant = self.currentBarOuterInsets.top
                self.layoutIfNeeded()
            }
            if animated {
                UIView.animate(withDuration: Self.contentFadeDuration, delay: 0, options: [.curveEaseInOut], animations: {
                    existingExpandedView?.alpha = 0
                    existingExpandedView?.transform = CGAffineTransform(translationX: 0, y: 8)
                }, completion: { _ in
                    UIView.animate(withDuration: Self.collapseAnimationDuration, delay: 0, options: [.curveEaseInOut], animations: collapseLayout, completion: { _ in
                        existingExpandedView?.removeFromSuperview()
                        self.hostedExpandedContentView = nil
                        self.expandedContentContainer.isHidden = true
                    })
                })
            } else {
                collapseLayout()
                existingExpandedView?.removeFromSuperview()
                hostedExpandedContentView = nil
                expandedContentContainer.isHidden = true
            }
            updateCornerStyle()
            return
        }

        hostedExpandedContentView?.removeFromSuperview()
        hostedExpandedContentView = nil

        let expandedContainerHeight = height + Self.expandedContentTopPadding + Self.expandedContentBottomPadding
        expandedContentHeightConstraint.constant = expandedContainerHeight
        expandedContentContainer.isHidden = false
        contentStack.setCustomSpacing(Self.expandedContentToOmnibarSpacing, after: expandedContentContainer)
        contentStackBottomConstraint.constant = -(currentBottomContentPadding + Self.expandedButtonsBottomPadding)
        materialBackgroundTopConstraint.constant = currentBarOuterInsets.top - expandedContainerHeight - Self.expandedContentToOmnibarSpacing

        view.translatesAutoresizingMaskIntoConstraints = false
        expandedContentContainer.addSubview(view)
        hostedExpandedContentView = view

        NSLayoutConstraint.activate([
            view.leadingAnchor.constraint(equalTo: expandedContentContainer.leadingAnchor),
            view.trailingAnchor.constraint(equalTo: expandedContentContainer.trailingAnchor),
            view.topAnchor.constraint(equalTo: expandedContentContainer.topAnchor, constant: Self.expandedContentTopPadding),
            view.bottomAnchor.constraint(equalTo: expandedContentContainer.bottomAnchor, constant: -Self.expandedContentBottomPadding)
        ])

        let expandLayout = { self.layoutIfNeeded() }
        if animated {
            view.alpha = 0
            view.transform = CGAffineTransform(translationX: 0, y: 6)
            UIView.animate(withDuration: Self.expandAnimationDuration, delay: 0, usingSpringWithDamping: 0.9, initialSpringVelocity: 0.2, options: [.curveEaseInOut], animations: {
                expandLayout()
            }, completion: { _ in
                UIView.animate(withDuration: Self.contentFadeDuration, delay: 0, options: [.curveEaseOut], animations: {
                    view.alpha = 1
                    view.transform = .identity
                })
            })
        } else {
            expandLayout()
        }

        updateCornerStyle()
    }
    
    override func layoutSubviews() {
        applyHorizontalChromeMetrics()
        super.layoutSubviews()
        updateFloatingBottomOffset()
        updateCornerStyle()
    }

    var usesRedesignedNewTabPageLayout = false {
        didSet {
            guard oldValue != usesRedesignedNewTabPageLayout else { return }
            setNeedsLayout()
        }
    }

    var floatingBottomMargin: CGFloat {
        if usesCompactStandaloneHeight, isFloatingStyleEnabled, let host = layoutHost {
            return host.safeAreaInsets.bottom + DefaultOmniBarView.bottomPositionFieldBottomPadding
        }
        if usesRedesignedNewTabPageLayout, let host = layoutHost, host.bounds.width > host.bounds.height {
            // The cutout widens the horizontal guide in landscape; it should not lift the toolbar.
            // Only the combined chrome uses the tighter square-corner inset.
            return usesEmbeddedBottomChromeMetrics ? embeddedOuterInset : Self.floatingEmbeddedBottomMargin
        }
        if #available(iOS 26.0, *) {
            return usesEmbeddedBottomChromeMetrics ? embeddedOuterInset : floatingHorizontalInset
        }
        return hasEmbeddedOmnibar ? embeddedOuterInset : Self.floatingStandaloneBottomMargin
    }

    /// The floating glass, the embedded address bar included. The chrome morph transforms it.
    var capsuleView: UIView { chromeContainer }

    var visibleCapsuleRect: CGRect {
        guard isFloatingStyleEnabled else { return bounds }
        let shadowSpill = materialBackgroundView.layer.shadowRadius + materialBackgroundView.layer.shadowOffset.height
        return bounds.union(chromeContainer.frame.insetBy(dx: -shadowSpill, dy: -shadowSpill))
    }

    /// Floating style only; returns `.zero` otherwise.
    func restingCapsuleFrame(in view: UIView) -> CGRect {
        guard isFloatingStyleEnabled else { return .zero }
        let bounds = view.bounds
        let height = hasEmbeddedOmnibar ? panelHeight : buttonsHeightConstraint.constant

        let left: CGFloat
        let right: CGFloat
        let bottom: CGFloat
        if #available(iOS 26.0, *) {
            if usesEmbeddedBottomChromeMetrics {
                let inset = Self.floatingEmbeddedOuterInset(in: view)
                let barInsets = Self.verticalBarInsets(in: view)
                left = barInsets.left + inset
                right = barInsets.right + inset
                bottom = bounds.maxY - inset
            } else {
                let guideInsets = Self.horizontalGuideInsets(in: view)
                let horizontalInset = Self.floatingPhysicalInset(guideInsets: guideInsets)
                left = guideInsets.left + Self.embeddedRestStateInnerInset(guideInset: guideInsets.left, physicalInset: horizontalInset)
                right = guideInsets.right + Self.embeddedRestStateInnerInset(guideInset: guideInsets.right, physicalInset: horizontalInset)
                bottom = bounds.maxY - floatingBottomMargin
            }
        } else {
            let insets = currentBarOuterInsets
            left = insets.left
            right = insets.right
            let safeBottom = view.safeAreaInsets.bottom
            // The combined bottom chrome mirrors `updateFloatingBottomOffset`, which lifts the glass
            // above a zero safe area.
            let offset = usesEmbeddedBottomChromeMetrics
                ? safeBottom - floatingBottomMargin
                : max(0, safeBottom - floatingBottomMargin)
            bottom = bounds.maxY - safeBottom + offset
        }

        let width = max(0, bounds.width - left - right)
        return CGRect(x: bounds.minX + left, y: bottom - height, width: width, height: height)
    }

    /// The glass panel's height at rest.
    var panelHeight: CGFloat {
        Self.totalHeight(withOmnibarHeight: omnibarHeightConstraint.constant,
                         isFloating: isFloatingStyleEnabled,
                         isCompact: usesCompactStandaloneHeight)
    }

    /// Scales and moves the panel, content included, without touching its layout.
    func setMorphTransform(_ transform: CGAffineTransform) {
        guard morphTransform != transform else { return }
        morphTransform = transform
        applyMaterialBackgroundTransform()
    }

    /// Shrinks the buttons-only floating bar to a single button row, the height of the minimal chrome bar.
    /// Has no effect on the bar while it hosts an omnibar.
    func setCompactStandaloneHeight(_ enabled: Bool) {
        guard usesCompactStandaloneHeight != enabled else { return }
        usesCompactStandaloneHeight = enabled
        setNeedsLayout()
        guard isFloatingStyleEnabled, !hasEmbeddedOmnibar else { return }
        buttonsHeightConstraint.constant = buttonsOnlyHeight
        applyContentStackMetrics()
        updateCornerStyle()
    }

    func setStandaloneCollapseProgress(_ progress: CGFloat, reduceMotion: Bool) {
        standaloneHideProgress = reduceMotion ? 0 : progress.clamped(to: 0...1)
        applyMaterialBackgroundTransform()
    }

    private var standaloneHideTranslation: CGFloat {
        let slideDistance = bounds.height + (layoutHost?.safeAreaInsets.bottom ?? 0)
        return slideDistance * standaloneHideProgress
    }

    private func applyMaterialBackgroundTransform() {
        chromeContainer.transform = morphTransform
            .concatenating(CGAffineTransform(translationX: 0, y: floatingBottomOffset + standaloneHideTranslation))
    }

    /// Shifts the glass so it keeps the same physical inset as the sides (iOS 26), or leaves
    /// `floatingBottomMargin` above the safe area (pre-iOS 26).
    private func updateFloatingBottomOffset() {
        let target: CGFloat
        if #available(iOS 26.0, *), isFloatingStyleEnabled {
            if let host = layoutHost, host.bounds.height > 0 {
                let guideBottomGap = Self.verticalGuideBottomInset(in: host)
                target = Self.embeddedRestStateBottomOffset(guideBottomGap: guideBottomGap, physicalInset: floatingBottomMargin)
            } else {
                target = 0
            }
        } else {
            let hostBottomInset = layoutHost?.safeAreaInsets.bottom ?? 0
            target = isFloatingStyleEnabled ? hostBottomInset - floatingBottomMargin : 0
        }
        guard target != floatingBottomOffset else { return }
        floatingBottomOffset = target
        applyMaterialBackgroundTransform()
        onFloatingBottomOffsetChange?()
    }

    private func updateCornerStyle() {
        let usesRestStateCorners = isOmnibarMorphing || hasEmbeddedOmnibar || hasExpandedContent
        if #available(iOS 26, *) {
            let style: CornerStyle = !isFloatingStyleEnabled ? .square : (usesRestStateCorners ? .concentric : .capsule)
            // Corner configurations track size changes themselves. Reassigning them during
            // every layout pass needlessly rebuilds the glass's corner treatment.
            guard style != appliedCornerStyle else { return }
            appliedCornerStyle = style
            let configuration: UICornerConfiguration
            switch style {
            case .square:
                configuration = .corners(radius: .fixed(0))
            case .concentric:
                configuration = .corners(radius: .containerConcentric(minimum: Self.floatingUICornerRadius))
            case .capsule:
                configuration = .capsule()
            }
            materialBackgroundView.cornerConfiguration = configuration
            chromeContentHost.cornerConfiguration = configuration
            return
        }

        guard isFloatingStyleEnabled else {
            materialBackgroundView.contentView.layer.cornerRadius = 0
            chromeContentHost.layer.cornerRadius = 0
            return
        }

        let radius = usesRestStateCorners
            ? Self.floatingUICornerRadius
            : max(chromeContentHost.bounds.height, materialBackgroundView.bounds.height) / 2
        chromeContentHost.layer.cornerRadius = radius
        materialBackgroundView.contentView.layer.cornerRadius = radius
    }

    private func applyCurrentStyle(animated: Bool) {
        appliedMaterialInterfaceStyle = nil
        let legacyBackgroundColor: UIColor = isLegacyBackgroundTransparent ? .clear : ThemeManager.shared.currentTheme.barBackgroundColor
        let updates = {
            self.materialBackgroundView.layer.shadowOpacity = self.visibleShadowOpacity
            self.materialBackgroundView.effect = self.visibleMaterialEffect
            self.materialBackgroundView.backgroundColor = self.isFloatingStyleEnabled ? .clear : legacyBackgroundColor
            self.materialBackgroundView.contentView.backgroundColor = self.isFloatingStyleEnabled ? .clear : legacyBackgroundColor
            self.applyContentStackMetrics()
            // Keep the buttons-only height in sync with the style (49 legacy / 62 floating standalone).
            // The embedded-omnibar height is floating-only and owned by `setOmnibarView`, so leave it.
            if !self.hasEmbeddedOmnibar {
                self.buttonsHeightConstraint.constant = self.buttonsOnlyHeight
            }
            self.updateCornerStyle()
            self.layoutIfNeeded()
        }

        if animated {
            UIView.animate(withDuration: 0.2, animations: updates)
        } else {
            updates()
        }
    }

    /// Rebuilds the glass so it re-resolves against whatever is now behind the capsule. Swapping the
    /// surface under the bar (web page <-> new tab page) doesn't invalidate the effect on its own, so
    /// a light page's material survives into a dark NTP and the capsule reads lighter than its backdrop.
    func refreshMaterialBackdrop() {
        guard isFloatingStyleEnabled else { return }
        UIView.performWithoutAnimation {
            materialBackgroundView.effect = nil
            materialBackgroundView.effect = visibleMaterialEffect
            materialBackgroundView.layoutIfNeeded()
        }
    }

    private var visibleMaterialEffect: UIVisualEffect? {
        isFloatingStyleEnabled && !isGlassHandedOff ? materialEffect() : nil
    }

    private var visibleShadowOpacity: Float {
        isFloatingStyleEnabled && !isGlassHandedOff ? Float(Self.floatingShadowOpacity) : 0
    }

    /// Hands the glass and its shadow to the domain pill (or takes them back), leaving the content.
    func setGlassHandedOff(_ handedOff: Bool) {
        guard isGlassHandedOff != handedOff else { return }
        isGlassHandedOff = handedOff
        UIView.performWithoutAnimation {
            materialBackgroundView.effect = visibleMaterialEffect
            materialBackgroundView.layer.shadowOpacity = visibleShadowOpacity
        }
    }

    private func materialEffect() -> UIVisualEffect {
        if #available(iOS 26.0, *) {
            return UIGlassEffect(style: .regular)
        } else {
            return UIBlurEffect(style: .systemThinMaterial)
        }
    }

    override func point(inside point: CGPoint, with event: UIEvent?) -> Bool {
        guard !isHidden, alpha >= 0.01, isUserInteractionEnabled else { return false }

        // The glass is shifted down by `floatingBottomOffset`, so the interactive region is the
        // bounds offset by the same amount (this also lets the now-empty strip above the capsule
        // pass touches through to the content behind it).
        let interactiveRect = bounds.offsetBy(dx: 0, dy: floatingBottomOffset + standaloneHideTranslation)
        if interactiveRect.contains(point) {
            return true
        }

        guard hasExpandedContent else { return false }
        let expandedRect = interactiveRect.insetBy(dx: 0, dy: -expandedContentHeightConstraint.constant)
        return expandedRect.contains(point)
    }

    override func traitCollectionDidChange(_ previousTraitCollection: UITraitCollection?) {
        super.traitCollectionDidChange(previousTraitCollection)
        if traitCollection.hasDifferentColorAppearance(comparedTo: previousTraitCollection) {
            scheduleHostedOmnibarMaterialRefresh()
        }
    }

    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        // Mirror UIKit's standard hit-test preconditions so hidden/disabled toolbar states
        // (e.g. minimal chrome) don't leak taps to child controls.
        guard !isHidden, alpha >= 0.01, isUserInteractionEnabled else { return nil }

        if let omnibarView = hostedOmnibarView {
            let location = convert(point, to: omnibarView)
            if let hit = omnibarView.hitTest(location, with: event) {
                return hit
            }
        }

        if hasExpandedContent, let expandedContentView = hostedExpandedContentView {
            let location = convert(point, to: expandedContentView)
            if let hit = expandedContentView.hitTest(location, with: event) {
                return hit
            }
        }

        for subview in toolbarButtonViews {
            let location = convert(point, to: subview)
            if let hit = subview.hitTest(location, with: event) {
                return hit
            }
            let extra = max(0, Self.extendedHitWidth - subview.bounds.width)
            if location.x >= -extra && location.x <= Self.extendedHitWidth
                && location.y > 0 && location.y <= subview.bounds.height {
                return subview
            }
        }
        return super.hitTest(point, with: event)
    }
}

// MARK: - Swipe copies

/// Adjustments for frame-positioned toolbar copies drawn while swiping between tabs.
extension BrowserToolbarView {

    /// Distance between the glass and the toolbar's side edges in its own resting layout.
    var restingHorizontalOuterInset: CGFloat {
        currentBarOuterInsets.left
    }

    /// Overrides the glass's physical left and right insets. Pass nil to return to the resting layout.
    func setHorizontalOuterInsetsOverride(_ insets: (left: CGFloat, right: CGFloat)?) {
        horizontalOuterInsetsOverride = insets
        applyHorizontalChromeMetrics()
        layoutIfNeeded()
    }

    /// Shortens a frame-positioned copy of the toolbar from the top, so the embedded omnibar row slides
    /// down behind the button row. 1 shows the omnibar fully, 0 hides it. No-op without an embedded omnibar.
    func setEmbeddedOmnibarExpansion(_ expansion: CGFloat) {
        guard hasEmbeddedOmnibar else { return }
        let expansion = expansion.clamped(to: 0...1)
        let fullHeight = Self.totalHeight(withOmnibarHeight: omnibarHeightConstraint.constant, isFloating: isFloatingStyleEnabled)
        let height = buttonsOnlyHeight + (fullHeight - buttonsOnlyHeight) * expansion
        let collapsedDistance = fullHeight - height
        let centeredBottomPadding = (buttonsOnlyHeight - Self.floatingEmbeddedButtonsHeight) / 2
        let bottomPadding = centeredBottomPadding + (Self.floatingEmbeddedBottomContentPadding - centeredBottomPadding) * expansion

        let isOmnibarFullyShown = expansion >= 1
        contentStackTopConstraint.isActive = isOmnibarFullyShown
        contentStackBottomConstraint.constant = -bottomPadding
        buttonsHeightConstraint.constant = height
        frame = CGRect(x: frame.minX, y: frame.maxY - height, width: frame.width, height: height)
        omnibarContainer.transform = CGAffineTransform(translationX: 0, y: collapsedDistance)
        omnibarContainer.alpha = expansion
        layoutIfNeeded()
    }
}
