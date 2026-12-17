//
//  VerticalBarControlsView.swift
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

import Core
import DesignResourcesKitIcons
import Persistence
import UIKit

/// Hosts browser controls in iPhone Duo's vertical status bar, the way Safari does: navigation at the top of the
/// column below the clock and camera, and the remaining controls at the bottom. Spans the whole window and only
/// takes touches on its buttons.
final class VerticalBarControlsView: UIView {

    private enum Metrics {
        static let spacing: CGFloat = 4
        static let capsulePadding: CGFloat = 4
        static let edgePadding: CGFloat = 12
        /// The system lays out the status items as if the column stopped this far short of the screen edge.
        static let columnScreenEdgeInset: CGFloat = 12
    }

    /// Buttons that share one capsule. A single button is a circle.
    struct ButtonGroup {
        let buttons: [UIView]
        /// Moves into the More menu, with the bottom controls, when the keyboard leaves no room for the groups below it.
        var foldsIntoOverflow = false
    }

    struct Buttons {
        var top: [ButtonGroup]
        var bottom: [ButtonGroup]
    }

    private struct Capsule {
        let stack = VerticalBarControlsView.makeStack()
        /// Glass keeps the controls legible over the page, which runs under the column.
        let view: UIVisualEffectView

        init(tint: UIColor?) {
            view = VerticalBarControlsView.makeCapsule(containing: stack, tint: tint)
        }
    }

    private var buttons = Buttons(top: [], bottom: [])
    private var topCapsules: [Capsule] = []
    private var bottomCapsules: [Capsule] = []
    /// What the More button offers: the bottom controls, after any top groups folded into it.
    private var overflowViews: [UIView] = []

    /// Stands in for the bottom controls when the keyboard leaves no room for them.
    private lazy var overflowButton: UIButton = {
        let button = BrowserChromeButton.createToolbarButton(title: UserText.verticalBarMoreControls,
                                                             image: DesignSystemImages.Glyphs.Size24.menuDotsHorizontal)
        button.accessibilityIdentifier = "Browser.VerticalBar.Button.More"
        button.showsMenuAsPrimaryAction = true
        if #available(iOS 16.0, *) {
            button.preferredMenuElementOrder = .fixed
        }
        button.menu = UIMenu(children: [UIDeferredMenuElement.uncached { [weak self] completion in
            completion(self?.overflowActions() ?? [])
        }])
        return button
    }()
    private lazy var overflowStack: UIStackView = {
        let stack = VerticalBarControlsView.makeStack()
        stack.addArrangedSubview(overflowButton)
        return stack
    }()
    private lazy var overflowCapsule = VerticalBarControlsView.makeCapsule(containing: overflowStack)

    /// The menu item that does what a bottom control does, for the overflow menu.
    var overflowAction: ((UIView) -> UIMenuElement?)?

    /// Ties layout to the keyboard guide, so the bottom capsule is re-checked as the keyboard moves.
    private let keyboardTracker = UIView()

    override init(frame: CGRect) {
        super.init(frame: frame)
        addSubview(overflowCapsule)
        addSubview(keyboardTracker)
        keyboardTracker.isHidden = true
        keyboardTracker.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            keyboardTracker.bottomAnchor.constraint(equalTo: keyboardLayoutGuide.topAnchor),
            keyboardTracker.leadingAnchor.constraint(equalTo: leadingAnchor),
            keyboardTracker.widthAnchor.constraint(equalToConstant: 0),
            keyboardTracker.heightAnchor.constraint(equalToConstant: 0),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    /// Whether the window currently has a vertical bar to host controls in.
    static func hasVerticalBar(in view: UIView,
                               duoSupportSettings: any KeyedStoring<DuoSupportDebugKeys> = UserDefaults.app.keyedStoring()) -> Bool {
        hasVerticalBar(traits: view.traitCollection) && !isVerticalBarDisabled(in: view, duoSupportSettings: duoSupportSettings)
    }

    /// `verticalBarEdge` names the edge the system would use even after the app disables the bar.
    static func hasVerticalBar(traits: UITraitCollection) -> Bool {
#if canImport(UIKit, _version: 9127.0.85)
        if #available(iOS 27.1, *) {
            return traits.verticalBarEdge != .unspecified
        }
#endif
        return false
    }

    /// Like Safari, iPhone Duo's inner screen shows the status bar along the top unless the Debug menu keeps the vertical bar.
    /// The Debug menu can also show it along the top of the front screen, so web pages get its full width.
    static func isVerticalBarDisabled(in view: UIView, duoSupportSettings: any KeyedStoring<DuoSupportDebugKeys>) -> Bool {
        if BrowserToolbarView.isOnLargePhoneScreen(view) {
            return !duoSupportSettings.keepsVerticalBarOnInnerScreen
        }
        return duoSupportSettings.showsHorizontalStatusBarWhenBrowsing
    }

    /// Fills the top capsules with a colour, for a prominent action such as the tab switcher's Done.
    var topCapsuleTint: UIColor? {
        didSet {
            guard topCapsuleTint != oldValue else { return }
            topCapsules.forEach { $0.view.effect = Self.makeEffect(tint: topCapsuleTint) }
        }
    }

    /// One capsule at each end.
    func setButtons(top: [UIView], bottom: [UIView]) {
        setButtons(Buttons(top: [ButtonGroup(buttons: top)], bottom: [ButtonGroup(buttons: bottom)]))
    }

    func setButtons(_ buttons: Buttons) {
        let buttons = Buttons(top: buttons.top.filter { !$0.buttons.isEmpty }, bottom: buttons.bottom.filter { !$0.buttons.isEmpty })
        self.buttons = buttons
        syncCapsules(&topCapsules, with: buttons.top, tint: topCapsuleTint)
        syncCapsules(&bottomCapsules, with: buttons.bottom, tint: nil)
        setNeedsLayout()
    }

    private func syncCapsules(_ capsules: inout [Capsule], with groups: [ButtonGroup], tint: UIColor?) {
        while capsules.count > groups.count {
            capsules.removeLast().view.removeFromSuperview()
        }
        while capsules.count < groups.count {
            let capsule = Capsule(tint: tint)
            insertSubview(capsule.view, belowSubview: overflowCapsule)
            capsules.append(capsule)
        }
        for (capsule, group) in zip(capsules, groups) {
            Self.replaceArrangedSubviews(of: capsule.stack, with: group.buttons)
        }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        guard let column = columnFrame() else {
            (topCapsules + bottomCapsules).forEach { $0.view.isHidden = true }
            overflowCapsule.isHidden = true
            overflowViews = []
            return
        }
        let topTop = columnContentTop(in: column)
        // The bottom controls ride above the keyboard, collapsing into a single More button when they no longer fit.
        let bottomBottom = min(columnContentBottom(in: column), keyboardLayoutGuide.layoutFrame.minY - Metrics.edgePadding)
        let available = bottomBottom - topTop

        let topSizes = topCapsules.map(Self.capsuleSize)
        let bottomSizes = bottomCapsules.map(Self.capsuleSize)
        let overflowHeight = Self.capsuleSize(of: overflowStack).height
        let bottomViews = buttons.bottom.flatMap(\.buttons)
        let foldable = buttons.top.map(\.foldsIntoOverflow)

        func fits(topShown: [Bool], bottomHeight: CGFloat) -> Bool {
            let topHeight = Self.stackedHeight(zip(topSizes, topShown).filter(\.1).map(\.0.height))
            let gap = topHeight > 0 && bottomHeight > 0 ? Metrics.edgePadding : 0
            return topHeight + gap + bottomHeight <= available
        }

        let allTop = Array(repeating: true, count: topCapsules.count)
        var topShown = allTop
        let bottomFits = fits(topShown: allTop, bottomHeight: Self.stackedHeight(bottomSizes.map(\.height)))
        var overflowFits = true
        if bottomFits {
            overflowViews = []
        } else if !foldable.contains(true) || fits(topShown: allTop, bottomHeight: overflowHeight) {
            overflowViews = bottomViews
            overflowFits = fits(topShown: allTop, bottomHeight: overflowHeight)
        } else {
            topShown = foldable.map { !$0 }
            overflowViews = zip(buttons.top, foldable).filter(\.1).flatMap(\.0.buttons) + bottomViews
            overflowFits = fits(topShown: topShown, bottomHeight: overflowHeight)
        }

        var nextTop = topTop
        for (index, capsule) in topCapsules.enumerated() {
            place(capsule.view, around: capsule.stack, size: topSizes[index], centerX: column.midX, top: nextTop)
            capsule.view.alpha = topShown[index] ? 1 : 0
            if topShown[index] { nextTop += topSizes[index].height + Metrics.edgePadding }
        }

        var nextBottom = bottomBottom
        for (index, capsule) in bottomCapsules.enumerated().reversed() {
            place(capsule.view, around: capsule.stack, size: bottomSizes[index], centerX: column.midX, top: nextBottom - bottomSizes[index].height)
            capsule.view.alpha = bottomFits ? 1 : 0
            nextBottom -= bottomSizes[index].height + Metrics.edgePadding
        }

        let overflowSize = Self.capsuleSize(of: overflowStack)
        place(overflowCapsule, around: overflowStack, size: overflowSize, centerX: column.midX, top: bottomBottom - overflowSize.height)
        overflowCapsule.isHidden = overflowViews.isEmpty
        overflowCapsule.alpha = overflowFits ? 1 : 0
    }

    private func overflowActions() -> [UIMenuElement] {
        guard let overflowAction else { return [] }
        return overflowViews.compactMap(overflowAction)
    }

    private static func capsuleSize(_ capsule: Capsule) -> CGSize {
        capsuleSize(of: capsule.stack)
    }

    private static func capsuleSize(of stack: UIStackView) -> CGSize {
        let stackSize = stack.systemLayoutSizeFitting(UIView.layoutFittingCompressedSize)
        return CGSize(width: stackSize.width + Metrics.capsulePadding * 2, height: stackSize.height + Metrics.capsulePadding * 2)
    }

    private static func stackedHeight(_ heights: [CGFloat]) -> CGFloat {
        heights.isEmpty ? 0 : heights.reduce(0, +) + Metrics.edgePadding * CGFloat(heights.count - 1)
    }

    private func place(_ capsule: UIVisualEffectView, around stack: UIStackView, size: CGSize, centerX: CGFloat, top: CGFloat) {
        capsule.isHidden = stack.arrangedSubviews.isEmpty
        capsule.frame = CGRect(x: centerX - size.width / 2, y: top, width: size.width, height: size.height)
        capsule.layer.cornerRadius = size.width / 2
        stack.frame = CGRect(x: Metrics.capsulePadding,
                             y: Metrics.capsulePadding,
                             width: size.width - Metrics.capsulePadding * 2,
                             height: size.height - Metrics.capsulePadding * 2)
    }

    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        let result = super.hitTest(point, with: event)
        return result === self ? nil : result
    }

    /// The side safe area the vertical bar takes, on whichever physical side it is, lined up with the status items.
    private func columnFrame() -> CGRect? {
        guard Self.hasVerticalBar(in: self) else { return nil }
        let insets = safeAreaInsets
        let height = bounds.height - insets.bottom
        let edgeInset = Metrics.columnScreenEdgeInset
        if insets.right >= insets.left, insets.right > edgeInset {
            return CGRect(x: bounds.maxX - insets.right, y: 0, width: insets.right - edgeInset, height: height)
        }
        if insets.left > edgeInset {
            return CGRect(x: bounds.minX + edgeInset, y: 0, width: insets.left - edgeInset, height: height)
        }
        return nil
    }

    /// Below the clock, camera and any other reserved region in the top half of the column.
    private func columnContentTop(in column: CGRect) -> CGFloat {
        let regions = reservedRegionsInColumn(column).filter { $0.midY < column.midY }
        return max(safeAreaInsets.top, regions.map(\.maxY).max() ?? 0) + Metrics.edgePadding
    }

    /// Above the camera when the device is turned so it sits at the bottom of the column.
    private func columnContentBottom(in column: CGRect) -> CGFloat {
        let regions = reservedRegionsInColumn(column).filter { $0.midY >= column.midY }
        return min(column.maxY, regions.map(\.minY).min() ?? column.maxY) - Metrics.edgePadding
    }

    private func reservedRegionsInColumn(_ column: CGRect) -> [CGRect] {
#if canImport(UIKit, _version: 9127.0.85)
        if #available(iOS 27.1, *) {
            return reservedRegions(kind: .occlusion).map(\.frame).filter { $0.intersects(column) }
        }
#endif
        return []
    }

    private static func makeEffect(tint: UIColor? = nil) -> UIVisualEffect {
        guard #available(iOS 26.0, *) else { return UIBlurEffect(style: .systemThinMaterial) }
        let glass = UIGlassEffect(style: .regular)
        glass.tintColor = tint
        return glass
    }

    private static func makeCapsule(containing stack: UIStackView, tint: UIColor? = nil) -> UIVisualEffectView {
        let capsule = UIVisualEffectView(effect: makeEffect(tint: tint))
        capsule.clipsToBounds = true
        capsule.layer.cornerCurve = .continuous
        capsule.contentView.addSubview(stack)
        return capsule
    }

    private static func makeStack() -> UIStackView {
        let stack = UIStackView()
        stack.axis = .vertical
        stack.alignment = .center
        stack.spacing = Metrics.spacing
        return stack
    }

    private static func replaceArrangedSubviews(of stack: UIStackView, with views: [UIView]) {
        guard !stack.arrangedSubviews.elementsEqual(views, by: ===) else { return }
        stack.arrangedSubviews.forEach {
            stack.removeArrangedSubview($0)
            $0.removeFromSuperview()
        }
        views.forEach(stack.addArrangedSubview)
    }
}
