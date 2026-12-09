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

import UIKit

/// Hosts browser controls in iPhone Duo's vertical status bar, the way Safari does: navigation at the top of the
/// column below the clock and camera, and the remaining controls at the bottom. Spans the whole window and only
/// takes touches on its buttons.
final class VerticalBarControlsView: UIView {

    private enum Metrics {
        static let spacing: CGFloat = 4
        static let capsulePadding: CGFloat = 4
        static let edgePadding: CGFloat = 12
    }

    private let topStack = VerticalBarControlsView.makeStack()
    private let bottomStack = VerticalBarControlsView.makeStack()
    /// Glass keeps the controls legible over the page, which runs under the column.
    private lazy var topCapsule = VerticalBarControlsView.makeCapsule(containing: topStack)
    private lazy var bottomCapsule = VerticalBarControlsView.makeCapsule(containing: bottomStack)

    override init(frame: CGRect) {
        super.init(frame: frame)
        addSubview(topCapsule)
        addSubview(bottomCapsule)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    /// Whether the window currently has a vertical bar to host controls in.
    static func hasVerticalBar(in view: UIView) -> Bool {
#if canImport(UIKit, _version: 9127.0.85)
        if #available(iOS 27.1, *) {
            return view.traitCollection.verticalBarEdge != .unspecified
        }
#endif
        return false
    }

    func setButtons(top: [UIView], bottom: [UIView]) {
        Self.replaceArrangedSubviews(of: topStack, with: top)
        Self.replaceArrangedSubviews(of: bottomStack, with: bottom)
        setNeedsLayout()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        guard let column = columnFrame() else {
            topCapsule.isHidden = true
            bottomCapsule.isHidden = true
            return
        }
        let topTop = columnContentTop(in: column)
        let bottomBottom = columnContentBottom(in: column)
        layout(topCapsule, around: topStack, centerX: column.midX) { _ in topTop }
        layout(bottomCapsule, around: bottomStack, centerX: column.midX) { height in bottomBottom - height }
    }

    private func layout(_ capsule: UIVisualEffectView, around stack: UIStackView, centerX: CGFloat, top: (CGFloat) -> CGFloat) {
        capsule.isHidden = stack.arrangedSubviews.isEmpty
        let stackSize = stack.systemLayoutSizeFitting(UIView.layoutFittingCompressedSize)
        let size = CGSize(width: stackSize.width + Metrics.capsulePadding * 2, height: stackSize.height + Metrics.capsulePadding * 2)
        capsule.frame = CGRect(x: centerX - size.width / 2, y: top(size.height), width: size.width, height: size.height)
        capsule.layer.cornerRadius = size.width / 2
        stack.frame = CGRect(origin: CGPoint(x: Metrics.capsulePadding, y: Metrics.capsulePadding), size: stackSize)
    }

    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        let result = super.hitTest(point, with: event)
        return result === self ? nil : result
    }

    /// The side safe area the vertical bar takes, on whichever physical side it is.
    private func columnFrame() -> CGRect? {
        guard Self.hasVerticalBar(in: self) else { return nil }
        let insets = safeAreaInsets
        let height = bounds.height - insets.bottom
        if insets.right >= insets.left, insets.right > 0 {
            return CGRect(x: bounds.maxX - insets.right, y: 0, width: insets.right, height: height)
        }
        if insets.left > 0 {
            return CGRect(x: bounds.minX, y: 0, width: insets.left, height: height)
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

    private static func makeCapsule(containing stack: UIStackView) -> UIVisualEffectView {
        let capsule: UIVisualEffectView
        if #available(iOS 26.0, *) {
            capsule = UIVisualEffectView(effect: UIGlassEffect(style: .regular))
        } else {
            capsule = UIVisualEffectView(effect: UIBlurEffect(style: .systemThinMaterial))
        }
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
