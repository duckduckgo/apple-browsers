//
//  DuckAIBackToPageChip.swift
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

/// Under the Duck.ai header: takes a chat that came from a page back to it.
final class DuckAIBackToPageChip: UIControl {

    private let pill = AIChatHeaderGlassPill(cornerRadius: 16, shadowStyle: .restingOnChrome)
    private let titleLabel = UILabel()
    private let hostLabel = UILabel()

    var host: String = "" {
        didSet {
            hostLabel.text = host
            hostLabel.isHidden = host.isEmpty
            accessibilityLabel = host.isEmpty ? "Back to Page" : "Back to Page, \(host)"
        }
    }

    override init(frame: CGRect) {
        super.init(frame: frame)
        translatesAutoresizingMaskIntoConstraints = false
        isAccessibilityElement = true
        accessibilityTraits = .button
        pill.isUserInteractionEnabled = false
        addSubview(pill)

        let arrow = UIImageView(image: DesignSystemImages.Glyphs.Size16.arrowLeft.withRenderingMode(.alwaysTemplate))
        arrow.tintColor = UIColor(designSystemColor: .textPrimary)
        titleLabel.text = "Back to Page"
        titleLabel.font = .daxFootnoteSemibold()
        titleLabel.textColor = UIColor(designSystemColor: .textPrimary)
        hostLabel.font = .daxFootnoteRegular()
        hostLabel.textColor = UIColor(designSystemColor: .textSecondary)
        hostLabel.lineBreakMode = .byTruncatingMiddle

        let row = UIStackView(arrangedSubviews: [arrow, titleLabel, hostLabel])
        row.spacing = 6
        row.alignment = .center
        row.isUserInteractionEnabled = false
        row.translatesAutoresizingMaskIntoConstraints = false
        pill.contentView.addSubview(row)

        NSLayoutConstraint.activate([
            heightAnchor.constraint(equalToConstant: 32),
            widthAnchor.constraint(lessThanOrEqualToConstant: 300),
            pill.topAnchor.constraint(equalTo: topAnchor),
            pill.bottomAnchor.constraint(equalTo: bottomAnchor),
            pill.leadingAnchor.constraint(equalTo: leadingAnchor),
            pill.trailingAnchor.constraint(equalTo: trailingAnchor),
            row.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 12),
            row.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -14),
            row.centerYAnchor.constraint(equalTo: centerYAnchor),
        ])
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override var isHighlighted: Bool {
        didSet { alpha = isHighlighted ? 0.6 : 1 }
    }
}
