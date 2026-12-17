//
//  DuckAITuckedChatPill.swift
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
import UIKit

/// A chat about a page that was swiped down: it waits at the bottom of its tab until tapped or swiped up.
final class DuckAITuckedChatPill: UIControl {

    private enum Metrics {
        static let iconSpacing: CGFloat = 8
        static let swipeUpThreshold: CGFloat = 24
    }

    private let background = DuckAIBottomTabBackground()
    private let iconView = UIImageView(image: DesignSystemImages.Glyphs.Size16.aiChat.withRenderingMode(.alwaysTemplate))
    private let label = UILabel()

    var icon: UIImage? {
        get { iconView.image }
        set { iconView.image = newValue?.withRenderingMode(.alwaysTemplate) }
    }

    var title: String? {
        get { label.text }
        set {
            label.text = newValue
            accessibilityLabel = newValue.map { "Show Duck.ai chat: \($0)" }
        }
    }

    override init(frame: CGRect) {
        super.init(frame: frame)
        translatesAutoresizingMaskIntoConstraints = false
        isAccessibilityElement = true
        accessibilityTraits = .button

        addSubview(background)
        iconView.tintColor = UIColor(designSystemColor: .icons)
        label.font = .daxSubheadRegular()
        label.textColor = UIColor(designSystemColor: .textPrimary)
        label.lineBreakMode = .byTruncatingTail
        let row = UIStackView(arrangedSubviews: [iconView, label])
        row.spacing = Metrics.iconSpacing
        row.alignment = .center
        row.isUserInteractionEnabled = false
        row.translatesAutoresizingMaskIntoConstraints = false
        addSubview(row)

        NSLayoutConstraint.activate([
            background.topAnchor.constraint(equalTo: topAnchor),
            background.bottomAnchor.constraint(equalTo: bottomAnchor),
            background.leadingAnchor.constraint(equalTo: leadingAnchor),
            background.trailingAnchor.constraint(equalTo: trailingAnchor),
            row.centerXAnchor.constraint(equalTo: centerXAnchor),
            row.leadingAnchor.constraint(greaterThanOrEqualTo: leadingAnchor, constant: 24),
            row.centerYAnchor.constraint(equalTo: topAnchor, constant: DuckAIBottomTabBackground.contentHeight / 2),
        ])
        addGestureRecognizer(UIPanGestureRecognizer(target: self, action: #selector(handlePan(_:))))
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override var isHighlighted: Bool {
        didSet {
            UIView.animate(withDuration: 0.15) {
                self.transform = self.isHighlighted ? CGAffineTransform(scaleX: 0.97, y: 0.97) : .identity
            }
        }
    }

    @objc private func handlePan(_ pan: UIPanGestureRecognizer) {
        let lift = min(0, pan.translation(in: self).y)
        switch pan.state {
        case .changed:
            transform = CGAffineTransform(translationX: 0, y: lift * 0.5)
        case .ended where -lift > Metrics.swipeUpThreshold || pan.velocity(in: self).y < -400:
            UIView.animate(withDuration: 0.2) { self.transform = .identity }
            sendActions(for: .touchUpInside)
        default:
            UIView.animate(withDuration: 0.3, delay: 0, usingSpringWithDamping: 0.8, initialSpringVelocity: 0) { self.transform = .identity }
        }
    }

    /// Rises into place from the bottom edge, or settles back down out of sight.
    func setShown(_ shown: Bool, animated: Bool) {
        guard shown == isHidden || (shown && alpha < 1) else { return }
        let changes = {
            self.alpha = shown ? 1 : 0
            self.transform = shown ? .identity : CGAffineTransform(translationX: 0, y: DuckAIBottomTabBackground.hiddenOffset)
        }
        if shown { isHidden = false }
        guard animated, !UIAccessibility.isReduceMotionEnabled else {
            changes()
            isHidden = !shown
            return
        }
        UIView.animate(withDuration: 0.42, delay: 0, usingSpringWithDamping: 0.86, initialSpringVelocity: 0,
                       options: [.beginFromCurrentState, .allowUserInteraction], animations: changes) { _ in
            if !shown, self.alpha == 0 { self.isHidden = true }
        }
    }
}

/// The surface of a tab waiting at the bottom of the screen: full width, its top rounded like the display's corners.
final class DuckAIBottomTabBackground: UIView {

    /// The tappable row; the tab also covers the home indicator below it.
    static let contentHeight: CGFloat = 48
    /// Black between the page's rounded end and the tab.
    static let gap: CGFloat = 6
    static let cornerRadius: CGFloat = 44
    /// Far enough down to clear the tab on any device, before it has been laid out.
    static let hiddenOffset: CGFloat = 140

    static func height(bottomInset: CGFloat) -> CGFloat { contentHeight + bottomInset }

    override init(frame: CGRect) {
        super.init(frame: frame)
        translatesAutoresizingMaskIntoConstraints = false
        isUserInteractionEnabled = false
        backgroundColor = UIColor(designSystemColor: .surfaceTertiary)
        layer.cornerCurve = .continuous
        layer.cornerRadius = Self.cornerRadius
        layer.maskedCorners = [.layerMinXMinYCorner, .layerMaxXMinYCorner]
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
}

/// The black backplane below the page while a tab waits at the bottom, so the page ends above it with rounded corners.
final class DuckAIPageEndView: UIView {

    private let shape = CAShapeLayer()

    override init(frame: CGRect) {
        super.init(frame: frame)
        translatesAutoresizingMaskIntoConstraints = false
        isUserInteractionEnabled = false
        clipsToBounds = true
        shape.fillColor = UIColor.black.cgColor
        shape.fillRule = .evenOdd
        layer.addSublayer(shape)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let radius = DuckAIBottomTabBackground.cornerRadius
        let path = UIBezierPath(rect: bounds)
        let pageEnd = CGRect(x: 0, y: -radius, width: bounds.width, height: 2 * radius)
        path.append(UIBezierPath(roundedRect: pageEnd, byRoundingCorners: [.bottomLeft, .bottomRight],
                                 cornerRadii: CGSize(width: radius, height: radius)))
        shape.frame = bounds
        shape.path = path.cgPath
    }
}
