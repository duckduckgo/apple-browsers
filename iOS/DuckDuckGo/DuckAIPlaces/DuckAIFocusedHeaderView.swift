//
//  DuckAIFocusedHeaderView.swift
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

/// Floats above the focused address bar: ✕ to leave, and the place switch spelled out.
final class DuckAIFocusedHeaderView: UIView {

    var onClose: (() -> Void)?
    /// After the switch has shrunk back, so a resting switch can take its place without a double.
    var onHidden: (() -> Void)?
    var onPlaceSelected: ((DuckAIPlace) -> Void)? {
        get { placeToggle.onPlaceSelected }
        set { placeToggle.onPlaceSelected = newValue }
    }

    private let closeButton = UIButton(type: .system)
    private let closePill = AIChatHeaderGlassPill(cornerRadius: 22, shadowStyle: .restingOnChrome)
    private let placeToggle = DuckAIPlaceToggleView(place: .web)

    override init(frame: CGRect) {
        super.init(frame: frame)
        translatesAutoresizingMaskIntoConstraints = false
        closePill.translatesAutoresizingMaskIntoConstraints = false
        closePill.isUserInteractionEnabled = false
        closeButton.setImage(DesignSystemImages.Glyphs.Size24.close.withRenderingMode(.alwaysTemplate), for: .normal)
        closeButton.tintColor = UIColor(designSystemColor: .icons)
        closeButton.accessibilityLabel = "Close"
        closeButton.translatesAutoresizingMaskIntoConstraints = false
        closeButton.addAction(UIAction { [weak self] _ in self?.onClose?() }, for: .touchUpInside)
        closePill.alpha = 0
        closeButton.alpha = 0

        addSubview(closePill)
        addSubview(closeButton)
        addSubview(placeToggle)
        NSLayoutConstraint.activate([
            heightAnchor.constraint(equalToConstant: 44),
            closePill.leadingAnchor.constraint(equalTo: leadingAnchor),
            closePill.centerYAnchor.constraint(equalTo: centerYAnchor),
            closePill.widthAnchor.constraint(equalToConstant: 44),
            closePill.heightAnchor.constraint(equalToConstant: 44),
            closeButton.topAnchor.constraint(equalTo: closePill.topAnchor),
            closeButton.bottomAnchor.constraint(equalTo: closePill.bottomAnchor),
            closeButton.leadingAnchor.constraint(equalTo: closePill.leadingAnchor),
            closeButton.trailingAnchor.constraint(equalTo: closePill.trailingAnchor),
            placeToggle.trailingAnchor.constraint(equalTo: trailingAnchor),
            placeToggle.centerYAnchor.constraint(equalTo: centerYAnchor),
        ])
    }

    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        let hit = super.hitTest(point, with: event)
        DuckAIPlacesPrototype.logger.debug("[HeaderDbg] header hitTest \(String(describing: point), privacy: .public) -> \(String(describing: hit.map { type(of: $0) }), privacy: .public)")
        return hit
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    /// The resting icon-only toggle grows into the spelled-out one in place, and shrinks back; only ✕ fades.
    private var targetShown = false

    func setShown(_ shown: Bool, animated: Bool) {
        guard shown != targetShown || isHidden == shown else { return }
        targetShown = shown
        if shown {
            placeToggle.setPlace(.web, animated: false)
            if isHidden { placeToggle.setLabeled(false, animated: false) }
            isHidden = false
            alpha = 1
            layoutIfNeeded()
        }
        let closeChanges = {
            self.closePill.alpha = shown ? 1 : 0
            self.closeButton.alpha = shown ? 1 : 0
            self.closePill.transform = shown ? .identity : CGAffineTransform(scaleX: 0.6, y: 0.6)
            self.closeButton.transform = self.closePill.transform
        }
        guard animated, !UIAccessibility.isReduceMotionEnabled else {
            closeChanges()
            placeToggle.setLabeled(shown, animated: false)
            isHidden = !shown
            if !shown { onHidden?() }
            return
        }
        placeToggle.setLabeled(shown, animated: true)
        UIView.animate(withDuration: 0.5, delay: 0, usingSpringWithDamping: 0.86, initialSpringVelocity: 0,
                       options: [.beginFromCurrentState, .allowUserInteraction], animations: closeChanges) { _ in
            guard !self.targetShown else { return }
            self.isHidden = true
            self.onHidden?()
        }
    }
}
