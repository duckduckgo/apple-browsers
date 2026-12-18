//
//  FloatingDomainCapsuleController.swift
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
import UIKit

final class FloatingDomainCapsuleController {

    /// Top bar only: the pill holds the bar's frame above this visibility and shrinks below it.
    static let handoffStart: CGFloat = 0.60

    /// Top bar only: the pill's domain text appears once the bar's own URL text has faded.
    static let domainLabelFadeInEnd: CGFloat = 0.45

    /// Gap between the pill and the adjacent screen edge at rest. Used by the bottom capsule, and
    /// by the top capsule only as a fallback before the expanded frame is known (see `restCenterY`).
    static let restEdgePadding: CGFloat = 8

    /// Extra downward shift of the collapsed bottom capsule, in points, relative to `restEdgePadding`
    /// above the home indicator. Clamped so the pill cannot leave the screen on devices with no
    /// home-indicator inset.
    static let restBottomInsetReduction: CGFloat = 12

    /// Extra clearance kept between a page-fixed footer and the top of the resting capsule so the two
    /// don't visually touch.
    static let fixedElementClearance: CGFloat = 4

    /// Distance from the physical bottom of the view to the bottom of the collapsed capsule.
    static func restPaddingFromPhysicalBottom(safeAreaBottom: CGFloat) -> CGFloat {
        max(0, safeAreaBottom + restEdgePadding - restBottomInsetReduction)
    }

    static func restCenterY(addressBarPosition: AddressBarPosition,
                            expandedFrame: CGRect,
                            boundsMaxY: CGFloat,
                            safeAreaInsets: UIEdgeInsets,
                            capsuleHeight: CGFloat) -> CGFloat {
        let halfHeight = capsuleHeight / 2
        switch addressBarPosition {
        case .top:
            // The pill keeps the expanded bar's top edge, so the chrome morphs up into it.
            guard !expandedFrame.isEmpty else {
                return safeAreaInsets.top + restEdgePadding + halfHeight
            }
            return expandedFrame.minY + halfHeight
        case .bottom:
            return boundsMaxY - restPaddingFromPhysicalBottom(safeAreaBottom: safeAreaInsets.bottom) - halfHeight
        }
    }

    /// The pill's resting height, hugging the domain label. Independent of the label text (driven by
    /// the font line height), so it is stable enough to size the web view's obscured bottom inset.
    var capsuleHeight: CGFloat {
        domainLabel.intrinsicContentSize.height + 12
    }

    /// Height obscured by the resting capsule, measured from the matching screen edge, so a
    /// page-fixed footer pins above the pill once the bars have hidden.
    func restObscuredHeightFromScreenEdge(for addressBarPosition: AddressBarPosition,
                                          safeAreaInsets: UIEdgeInsets,
                                          expandedFrame: CGRect = .zero) -> CGFloat {
        switch addressBarPosition {
        case .top:
            guard !expandedFrame.isEmpty else {
                return safeAreaInsets.top + Self.restEdgePadding + capsuleHeight
            }
            return expandedFrame.minY + capsuleHeight
        case .bottom:
            return Self.restPaddingFromPhysicalBottom(safeAreaBottom: safeAreaInsets.bottom) + capsuleHeight
        }
    }

    /// Height obscured by the pill in its *current* morph pose, measured from the top of the screen.
    /// The resting height is only correct once the pill has fully shrunk; using it mid-morph, while the
    /// pill is still near the expanded bar's size, lets page content slide underneath it.
    func obscuredHeightFromTop(barsVisibilityPercent: CGFloat,
                               safeAreaInsets: UIEdgeInsets,
                               expandedFrame: CGRect,
                               reduceMotion: Bool) -> CGFloat {
        let restHeight = restObscuredHeightFromScreenEdge(
            for: .top, safeAreaInsets: safeAreaInsets, expandedFrame: expandedFrame)
        guard !reduceMotion, !expandedFrame.isEmpty else { return restHeight }

        // Mirrors `applyMorphGeometry`, so the inset and the rendered pill can't disagree.
        let morphP = min(1, max(0, barsVisibilityPercent) / Self.handoffStart)
        let restCenterY = expandedFrame.minY + capsuleHeight / 2
        let height = capsuleHeight + (expandedFrame.height - capsuleHeight) * morphP
        let centerY = restCenterY + (expandedFrame.midY - restCenterY) * morphP
        return max(restHeight, centerY + height / 2)
    }

    private let onTap: () -> Void
    private let backgroundView = UIVisualEffectView(effect: nil)
    private let domainLabel: UILabel = {
        let label = UILabel()
        label.translatesAutoresizingMaskIntoConstraints = false
        label.font = UIFont.daxCaption1()
        label.textColor = UIColor(designSystemColor: .textPrimary)
        label.textAlignment = .center
        label.lineBreakMode = .byTruncatingMiddle
        label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        label.isAccessibilityElement = false
        return label
    }()
    private var hasAppliedGlassStyleAtValidSize = false
    private var hasAppliedCornerConfiguration = false
    private var appliedCornerRadius: CGFloat?

    lazy var button: UIButton = {
        let button = UIButton(type: .system)
        button.isHidden = true
        button.alpha = 0
        button.backgroundColor = .clear
        button.accessibilityIdentifier = "Browser.FloatingDomainCapsule"
        button.addTarget(self, action: #selector(onCapsuleTapped), for: .touchUpInside)
        return button
    }()

    init(onTap: @escaping () -> Void) {
        self.onTap = onTap
    }

    func install(in view: UIView, addressBarPosition: AddressBarPosition) {
        guard button.superview == nil else { return }

        backgroundView.translatesAutoresizingMaskIntoConstraints = false
        backgroundView.isUserInteractionEnabled = false
        backgroundView.layer.cornerCurve = .continuous
        backgroundView.layer.cornerRadius = 14
        backgroundView.clipsToBounds = true
        button.insertSubview(backgroundView, at: 0)

        NSLayoutConstraint.activate([
            backgroundView.leadingAnchor.constraint(equalTo: button.leadingAnchor),
            backgroundView.trailingAnchor.constraint(equalTo: button.trailingAnchor),
            backgroundView.topAnchor.constraint(equalTo: button.topAnchor),
            backgroundView.bottomAnchor.constraint(equalTo: button.bottomAnchor)
        ])
        backgroundView.contentView.addSubview(domainLabel)
        // Center the label with padding as soft limits so the explicit pill size never conflicts
        // with the label's intrinsic width; the label truncates when the pill is smaller.
        NSLayoutConstraint.activate([
            domainLabel.centerXAnchor.constraint(equalTo: backgroundView.contentView.centerXAnchor),
            domainLabel.centerYAnchor.constraint(equalTo: backgroundView.contentView.centerYAnchor),
            domainLabel.leadingAnchor.constraint(greaterThanOrEqualTo: backgroundView.contentView.leadingAnchor, constant: 12),
            domainLabel.trailingAnchor.constraint(lessThanOrEqualTo: backgroundView.contentView.trailingAnchor, constant: -12)
        ])

        applyGlassStyle()
        view.addSubview(button)
    }

    func update(addressBarPosition: AddressBarPosition,
                isFloatingUIEnabled: Bool,
                isUnifiedToggleInputActive: Bool,
                isAITab: Bool,
                isMinimalChromeLayout: Bool,
                domain: String?,
                barsVisibilityPercent: CGFloat,
                expandedFrame: CGRect,
                reduceMotion: Bool,
                bottomBar: UIView? = nil,
                in view: UIView) {
        let shouldShow = FloatingUILayoutPolicy.shouldShowFloatingDomainCapsule(
            isFloatingUIEnabled: isFloatingUIEnabled,
            isUnifiedToggleInputActive: isUnifiedToggleInputActive,
            isAITab: isAITab,
            isMinimalChromeLayout: isMinimalChromeLayout
        )
        guard shouldShow,
              let domain,
              !domain.isEmpty else {
            button.alpha = 0
            button.isHidden = true
            return
        }
        if domainLabel.text != domain {
            domainLabel.text = domain
        }
        if button.accessibilityLabel != domain {
            button.accessibilityLabel = domain
        }

        let p = max(0, min(1, barsVisibilityPercent))
        let bottomPose = bottomMorphPose(barsVisibilityPercent: barsVisibilityPercent,
                                         addressBarPosition: addressBarPosition,
                                         domain: domain,
                                         expandedFrame: expandedFrame,
                                         reduceMotion: reduceMotion,
                                         in: view)

        // Keep the pill geometry current even when it's about to be hidden, so it is never left
        // frozen at a stale size/position the next time it becomes visible.
        if let bottomPose {
            applyGeometry(frame: bottomPose.frame, cornerRadius: bottomPose.cornerRadius, addressBarPosition: addressBarPosition)
        } else {
            applyMorphGeometry(for: p, addressBarPosition: addressBarPosition, expandedFrame: expandedFrame, reduceMotion: reduceMotion, in: view)
        }
        applyShadow(amount: bottomPose?.shadowAmount ?? 0)

        let pillAlpha = bottomPose.map { $0.isGlassOnPill ? 1 : 0 }
            ?? pillAlpha(for: p, addressBarPosition: addressBarPosition, reduceMotion: reduceMotion)
        guard pillAlpha > 0.01 else {
            button.alpha = 0
            button.isHidden = true
            return
        }

        if let bottomPose {
            domainLabel.alpha = bottomPose.domainLabelAlpha
        } else {
            domainLabel.alpha = reduceMotion
                ? 1
                : 1 - FloatingUILayoutPolicy.rampedProgress(p, from: Self.domainLabelFadeInEnd, to: Self.handoffStart)
        }
        button.isHidden = false
        button.alpha = pillAlpha
        // While the bar's content is still fading it has to sit above the glass the pill now draws.
        if bottomPose != nil, let bottomBar, bottomBar.superview === view, bottomBar.alpha > 0.01 {
            if let barIndex = view.subviews.firstIndex(of: bottomBar),
               view.subviews.firstIndex(of: button) != barIndex - 1 {
                view.insertSubview(button, belowSubview: bottomBar)
            }
        } else if view.subviews.last !== button {
            view.bringSubviewToFront(button)
        }
    }

    private func pillAlpha(for p: CGFloat, addressBarPosition: AddressBarPosition, reduceMotion: Bool) -> CGFloat {
        if reduceMotion {
            return max(0, min(1, 1 - p))
        }
        return 1 - FloatingUILayoutPolicy.rampedProgress(p, from: Self.handoffStart, to: 1)
    }

    /// The shared bar/pill shape for the bottom bar, or nil when the pill doesn't morph out of it.
    func bottomMorphPose(barsVisibilityPercent: CGFloat,
                         addressBarPosition: AddressBarPosition,
                         domain: String?,
                         expandedFrame: CGRect,
                         reduceMotion: Bool,
                         in view: UIView) -> FloatingUILayoutPolicy.BottomMorphPose? {
        guard addressBarPosition == .bottom, !reduceMotion, !expandedFrame.isEmpty,
              let domain, !domain.isEmpty else { return nil }
        return FloatingUILayoutPolicy.bottomMorphPose(
            barsVisibilityPercent: barsVisibilityPercent,
            expandedFrame: expandedFrame,
            restFrame: restFrame(addressBarPosition: addressBarPosition, domain: domain, expandedFrame: expandedFrame, in: view),
            expandedCornerRadius: BrowserToolbarView.floatingUICornerRadius)
    }

    private func labelWidth(for domain: String?) -> CGFloat {
        guard let domain, domain != domainLabel.text else { return domainLabel.intrinsicContentSize.width }
        let attributes: [NSAttributedString.Key: Any] = [.font: domainLabel.font as Any]
        return ceil((domain as NSString).size(withAttributes: attributes).width)
    }

    private func restFrame(addressBarPosition: AddressBarPosition, domain: String? = nil, expandedFrame: CGRect, in view: UIView) -> CGRect {
        let capsuleHeight = self.capsuleHeight
        let capsuleWidth = min(labelWidth(for: domain) + 24, max(0, view.bounds.width - 32))
        let restCenterY = Self.restCenterY(
            addressBarPosition: addressBarPosition,
            expandedFrame: expandedFrame,
            boundsMaxY: view.bounds.maxY,
            safeAreaInsets: view.safeAreaInsets,
            capsuleHeight: capsuleHeight)
        return CGRect(x: Self.centerX(expandedFrame: expandedFrame, in: view) - capsuleWidth / 2,
                      y: restCenterY - capsuleHeight / 2,
                      width: capsuleWidth,
                      height: capsuleHeight)
    }

    /// The bar's centre, which is off the view's centre when the bar sits beside iPhone Duo's vertical bar.
    private static func centerX(expandedFrame: CGRect, in view: UIView) -> CGFloat {
        expandedFrame.isEmpty ? view.bounds.midX : expandedFrame.midX
    }

    /// Top bar and Reduce Motion: the pill holds the bar's `expandedFrame` through the cross-fade,
    /// then shrinks to its natural capsule size. Reduce Motion (or a missing bar frame) pins it there.
    private func applyMorphGeometry(for p: CGFloat,
                                    addressBarPosition: AddressBarPosition,
                                    expandedFrame: CGRect,
                                    reduceMotion: Bool,
                                    in view: UIView) {
        let rest = restFrame(addressBarPosition: addressBarPosition, expandedFrame: expandedFrame, in: view)
        let morphP = (reduceMotion || expandedFrame.isEmpty) ? 0 : min(1, p / Self.handoffStart)
        let width = rest.width + (expandedFrame.width - rest.width) * morphP
        let height = rest.height + (expandedFrame.height - rest.height) * morphP
        let centerY = rest.midY + (expandedFrame.midY - rest.midY) * morphP
        applyGeometry(frame: CGRect(x: Self.centerX(expandedFrame: expandedFrame, in: view) - width / 2,
                                    y: centerY - height / 2,
                                    width: width,
                                    height: height),
                      cornerRadius: nil,
                      addressBarPosition: addressBarPosition)
    }

    /// - Parameter cornerRadius: nil keeps the pill a capsule.
    private func applyGeometry(frame: CGRect, cornerRadius: CGFloat?, addressBarPosition: AddressBarPosition) {
        // This overlay does not participate in the browser's layout. Updating its frame avoids
        // invalidating the root constraint graph for every step of the morph.
        let autoresizingMask: UIView.AutoresizingMask = [.flexibleLeftMargin, .flexibleRightMargin,
                                                        addressBarPosition == .top ? .flexibleBottomMargin : .flexibleTopMargin]
        if button.autoresizingMask != autoresizingMask {
            button.autoresizingMask = autoresizingMask
        }
        if button.frame != frame {
            button.frame = frame
        }
        applyCornerRadius(cornerRadius, height: frame.height)

        if !hasAppliedGlassStyleAtValidSize, frame.width > 0, frame.height > 0 {
            hasAppliedGlassStyleAtValidSize = true
            applyGlassStyle()
        }
    }

    /// The pill carries the bar's shadow while it is the bar's shape, and loses it as it shrinks. Like
    /// the bar, it has none on iOS 26+, where the glass draws its own.
    private func applyShadow(amount: CGFloat) {
        let opacity = Float(BrowserToolbarView.floatingShadowOpacity * amount)
        guard button.layer.shadowOpacity != opacity || opacity > 0 else { return }
        button.layer.shadowOpacity = opacity
        guard opacity > 0 else { return }
        button.layer.shadowColor = UIColor.black.cgColor
        button.layer.shadowRadius = BrowserToolbarView.floatingShadowRadius
        button.layer.shadowOffset = BrowserToolbarView.floatingShadowOffset
        button.layer.shadowPath = UIBezierPath(roundedRect: button.bounds,
                                               cornerRadius: appliedCornerRadius ?? button.bounds.height / 2).cgPath
    }

    private func applyCornerRadius(_ cornerRadius: CGFloat?, height: CGFloat) {
        let radius = cornerRadius.map { ($0 * 2).rounded() / 2 }
        if #available(iOS 26, *) {
            guard radius != appliedCornerRadius || !hasAppliedCornerConfiguration else { return }
            hasAppliedCornerConfiguration = true
            appliedCornerRadius = radius
            // Concentric, like the resting bar's glass: at the hand-off the pill has the bar's frame,
            // so it resolves to the bar's exact corners even where the screen's are rounder than
            // `radius`. Moving inward, the concentric part falls away and `radius` takes over.
            backgroundView.cornerConfiguration = radius.map { .corners(radius: .containerConcentric(minimum: $0)) } ?? .capsule()
        } else {
            backgroundView.layer.cornerRadius = radius ?? height / 2
        }
    }

    private func applyGlassStyle() {
        if #available(iOS 26.0, *) {
            backgroundView.effect = UIGlassEffect(style: .regular)
        } else {
            backgroundView.effect = UIBlurEffect(style: .systemThinMaterial)
            backgroundView.contentView.backgroundColor = UIColor(designSystemColor: .surface).withAlphaComponent(0.2)
        }
    }

    @objc
    private func onCapsuleTapped() {
        onTap()
    }
}
