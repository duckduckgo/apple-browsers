//
//  DuckAIParkedPagesTab.swift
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

/// Pages opened from a chat wait here as one tab; tapping it or swiping it up shows them again.
final class DuckAIParkedPagesTab: UIControl {

    private enum Metrics {
        static let faviconSize: CGFloat = 20
        static let faviconOverlap: CGFloat = 6
        static let horizontalPadding: CGFloat = 16
        static let spacing: CGFloat = 8
        static let swipeUpThreshold: CGFloat = 24
        static let maxFavicons = 3
    }

    var onOpen: (() -> Void)?

    private let background = DuckAIBottomTabBackground()
    private let favicons = UIStackView()
    private let titleLabel = UILabel()
    private let countLabel = UILabel()

    override init(frame: CGRect) {
        super.init(frame: frame)
        translatesAutoresizingMaskIntoConstraints = false
        isAccessibilityElement = true
        accessibilityTraits = .button
        accessibilityHint = "Shows the pages you opened from this chat"
        setUpViews()
        addAction(UIAction { [weak self] _ in self?.onOpen?() }, for: .touchUpInside)
        addGestureRecognizer(UIPanGestureRecognizer(target: self, action: #selector(handlePan(_:))))
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    /// Shows the first page's title with up to three favicons, and how many more pages wait behind it.
    func setPages(_ pages: [DuckAIParkedPage]) {
        guard let first = pages.first else { return }
        titleLabel.text = first.title
        countLabel.text = pages.count > 1 ? "+\(pages.count - 1)" : nil
        countLabel.isHidden = pages.count < 2
        favicons.arrangedSubviews.forEach { $0.removeFromSuperview() }
        pages.prefix(Metrics.maxFavicons).forEach { favicons.addArrangedSubview(makeFavicon(for: $0.url)) }
        accessibilityLabel = pages.count > 1 ? "\(first.title) and \(pages.count - 1) more pages" : first.title
    }

    /// Rises out from under the input, or tucks back down.
    func setShown(_ shown: Bool, animated: Bool) {
        guard shown == isHidden || (shown && alpha < 1) else { return }
        if shown { isHidden = false }
        let changes = {
            self.alpha = shown ? 1 : 0
            self.transform = shown ? .identity : CGAffineTransform(translationX: 0, y: DuckAIBottomTabBackground.height)
        }
        guard animated, !UIAccessibility.isReduceMotionEnabled else {
            changes()
            isHidden = !shown
            return
        }
        UIView.animate(withDuration: 0.42, delay: 0, usingSpringWithDamping: 0.84, initialSpringVelocity: 0,
                       options: [.beginFromCurrentState, .allowUserInteraction], animations: changes) { _ in
            if !shown, self.alpha == 0 { self.isHidden = true }
        }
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
            onOpen?()
        default:
            UIView.animate(withDuration: 0.3, delay: 0, usingSpringWithDamping: 0.8, initialSpringVelocity: 0) { self.transform = .identity }
        }
    }

    private func setUpViews() {
        addSubview(background)

        favicons.axis = .horizontal
        favicons.spacing = -Metrics.faviconOverlap
        titleLabel.font = .daxSubheadRegular()
        titleLabel.textColor = UIColor(designSystemColor: .textPrimary)
        titleLabel.lineBreakMode = .byTruncatingTail
        countLabel.font = .daxFootnoteRegular()
        countLabel.textColor = UIColor(designSystemColor: .textSecondary)
        countLabel.setContentCompressionResistancePriority(.required, for: .horizontal)
        titleLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        let row = UIStackView(arrangedSubviews: [favicons, titleLabel, countLabel])
        row.spacing = Metrics.spacing
        row.alignment = UIStackView.Alignment.center
        row.isUserInteractionEnabled = false
        row.translatesAutoresizingMaskIntoConstraints = false
        addSubview(row)

        NSLayoutConstraint.activate([
            heightAnchor.constraint(equalToConstant: DuckAIBottomTabBackground.height),
            background.topAnchor.constraint(equalTo: topAnchor),
            background.bottomAnchor.constraint(equalTo: bottomAnchor),
            background.leadingAnchor.constraint(equalTo: leadingAnchor),
            background.trailingAnchor.constraint(equalTo: trailingAnchor),
            row.centerXAnchor.constraint(equalTo: centerXAnchor),
            row.leadingAnchor.constraint(greaterThanOrEqualTo: leadingAnchor, constant: Metrics.horizontalPadding),
            row.centerYAnchor.constraint(equalTo: centerYAnchor),
        ])
    }

    private func makeFavicon(for url: URL) -> UIView {
        let image = FaviconsHelper.loadFaviconSync(forDomain: url.host, usingCache: .tabs, useFakeFavicon: true).image
        let view = UIImageView(image: image)
        view.contentMode = .scaleAspectFill
        view.clipsToBounds = true
        view.layer.cornerRadius = 5
        view.layer.cornerCurve = .continuous
        view.layer.borderWidth = 1.5
        view.layer.borderColor = UIColor(designSystemColor: .surface).cgColor
        view.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            view.widthAnchor.constraint(equalToConstant: Metrics.faviconSize),
            view.heightAnchor.constraint(equalToConstant: Metrics.faviconSize),
        ])
        return view
    }
}
