//
//  DefaultOmniBarSearchView.swift
//  DuckDuckGo
//
//  Copyright © 2025 DuckDuckGo. All rights reserved.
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
import DesignResourcesKit
import DesignResourcesKitIcons

final class DefaultOmniBarSearchView: UIView {

    let privacyInfoContainer: PrivacyInfoContainerView! = {
        let container = PrivacyInfoContainerView()
        container.translatesAutoresizingMaskIntoConstraints = false
        return container
    }()
    let notificationContainer: OmniBarNotificationContainerView! = {
        let container = OmniBarNotificationContainerView()
        container.translatesAutoresizingMaskIntoConstraints = false
        container.isUserInteractionEnabled = false  // Start disabled, only enable when showing notification
        return container
    }()

    let loupeIconView = UIImageView()
    let customIconView = UIImageView()
    let dismissButtonView = BrowserChromeButton()

    let leftIconContainer = UIView()
    let textField = TextFieldWithInsets()

    private let leftIconContainerPlaceholder = UIView()
    private let trailingItemsContainer = UIStackView()

    let separatorView = URLSeparatorView()

    let reloadButton = BrowserChromeButton()
    // Reader Mode prototype: the Reader button sits in the shield's place; Aa takes Reload's place on iPhone and follows the Reader button on iPad.
    let readerButton = UIButton(configuration: .plain())
    let readerAaButton = BrowserChromeButton()
    let leadingReaderAaButton = BrowserChromeButton()
    let clearButton = BrowserChromeButton(.secondary)

    let customizableButton = BrowserChromeButton()
    let cancelButton = BrowserChromeButton(.secondary)
    let voiceSearchButton = BrowserChromeButton()
    let aiChatButton = BrowserChromeButton()
    let modeToggleView = PadOmnibarToggleView()
    private let modeToggleContainer = UIView()
    
    var isModeToggleHidden: Bool {
        get { modeToggleContainer.isHidden }
        set {
            modeToggleContainer.isHidden = newValue
            modeToggleView.isHidden = newValue
        }
    }

    private let mainStackView = UIStackView()
    private var mainStackLeadingConstraint: NSLayoutConstraint?

    init(centersContentVertically: Bool = false) {
        super.init(frame: .zero)

        setUpSubviews()
        setUpConstraints(centersContentVertically: centersContentVertically)
        setUpProperties()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func reduceClearButtonSpacing(_ isReduced: Bool) {
        trailingItemsContainer.setCustomSpacing(isReduced ? -8 : 0, after: clearButton)
    }

    func hideButtons() {
        leftIconContainerPlaceholder.alpha = 0
        trailingItemsContainer.alpha = 0

        textField.alpha = 0
    }

    func revealButtons() {
        leftIconContainerPlaceholder.alpha = 1
        trailingItemsContainer.alpha = 1

        textField.alpha = 1
    }

    /// Sets `alpha` on the search-area containers whose alpha cascades to every icon-bearing child.
    func setIconContainersAlpha(_ alpha: CGFloat) {
        leftIconContainerPlaceholder.alpha = alpha
        privacyInfoContainer.alpha = alpha
        trailingItemsContainer.alpha = alpha
    }
    
    func updateFireModeAppearance(fireMode: Bool) {
        textField.tintColor = fireMode
        ? UIColor(singleUseColor: .fireModeAccent)
        : UIColor(designSystemColor: .accentPrimary)
    }

    private func setUpSubviews() {
        addSubview(mainStackView)
        addSubview(notificationContainer)

        leftIconContainerPlaceholder.addSubview(leftIconContainer)

        mainStackView.addArrangedSubview(leftIconContainerPlaceholder)
        mainStackView.addArrangedSubview(textField)
        mainStackView.addArrangedSubview(trailingItemsContainer)

        mainStackView.addSubview(privacyInfoContainer)
        privacyInfoContainer.addSubview(readerButton)
        mainStackView.insertArrangedSubview(leadingReaderAaButton, at: 1)

        trailingItemsContainer.addArrangedSubview(clearButton)
        trailingItemsContainer.addArrangedSubview(voiceSearchButton)
        trailingItemsContainer.addArrangedSubview(reloadButton)
        trailingItemsContainer.addArrangedSubview(readerAaButton)
        trailingItemsContainer.addArrangedSubview(cancelButton)
        trailingItemsContainer.addArrangedSubview(customizableButton)
        trailingItemsContainer.addArrangedSubview(separatorView)
        trailingItemsContainer.addArrangedSubview(aiChatButton)
        trailingItemsContainer.addArrangedSubview(modeToggleContainer)
        modeToggleContainer.addSubview(modeToggleView)

        leftIconContainer.addSubview(loupeIconView)
        leftIconContainer.addSubview(dismissButtonView)
    }

    private func setUpConstraints(centersContentVertically: Bool) {
        mainStackView.translatesAutoresizingMaskIntoConstraints = false
        leftIconContainer.translatesAutoresizingMaskIntoConstraints = false
        modeToggleContainer.translatesAutoresizingMaskIntoConstraints = false
        modeToggleView.translatesAutoresizingMaskIntoConstraints = false

        let leadingConstraint = mainStackView.leadingAnchor.constraint(equalTo: leadingAnchor,
                                                                       constant: OmniBarMetrics.contentHorizontalInset)
        mainStackLeadingConstraint = leadingConstraint

        NSLayoutConstraint.activate([
            leadingConstraint,
            mainStackView.trailingAnchor.constraint(equalTo: trailingAnchor,
                                                     constant: -OmniBarMetrics.contentHorizontalInset),

            notificationContainer.leadingAnchor.constraint(equalTo: mainStackView.leadingAnchor,
                                                           constant: -OmniBarMetrics.contentHorizontalInset),
            notificationContainer.trailingAnchor.constraint(equalTo: textField.trailingAnchor),
            notificationContainer.centerYAnchor.constraint(equalTo: textField.centerYAnchor),
            notificationContainer.heightAnchor.constraint(equalTo: textField.heightAnchor),

            leftIconContainerPlaceholder.leadingAnchor.constraint(equalTo: leftIconContainer.leadingAnchor),
            leftIconContainerPlaceholder.trailingAnchor.constraint(equalTo: leftIconContainer.trailingAnchor),
            leftIconContainerPlaceholder.topAnchor.constraint(equalTo: leftIconContainer.topAnchor),
            leftIconContainerPlaceholder.bottomAnchor.constraint(equalTo: leftIconContainer.bottomAnchor),

            // Shares a centre with the loupe it swaps in and out of the slot with.
            privacyInfoContainer.centerXAnchor.constraint(equalTo: leftIconContainer.centerXAnchor),
            privacyInfoContainer.centerYAnchor.constraint(equalTo: leftIconContainer.centerYAnchor),
            privacyInfoContainer.widthAnchor.constraint(equalToConstant: 28),
            privacyInfoContainer.heightAnchor.constraint(equalToConstant: 28),
            readerButton.centerXAnchor.constraint(equalTo: privacyInfoContainer.centerXAnchor),
            readerButton.centerYAnchor.constraint(equalTo: privacyInfoContainer.centerYAnchor),
            readerButton.widthAnchor.constraint(equalToConstant: 44),
            readerButton.heightAnchor.constraint(equalToConstant: 44),

            modeToggleContainer.heightAnchor.constraint(equalToConstant: 44),
            modeToggleView.leadingAnchor.constraint(equalTo: modeToggleContainer.leadingAnchor, constant: 8),
            modeToggleView.trailingAnchor.constraint(equalTo: modeToggleContainer.trailingAnchor, constant: -6),
            modeToggleView.centerYAnchor.constraint(equalTo: modeToggleContainer.centerYAnchor)
        ])

        if centersContentVertically {
            NSLayoutConstraint.activate([
                mainStackView.centerYAnchor.constraint(equalTo: centerYAnchor),
                mainStackView.topAnchor.constraint(greaterThanOrEqualTo: topAnchor),
                mainStackView.bottomAnchor.constraint(lessThanOrEqualTo: bottomAnchor)
            ])
        } else {
            NSLayoutConstraint.activate([
                mainStackView.topAnchor.constraint(equalTo: topAnchor),
                mainStackView.bottomAnchor.constraint(equalTo: bottomAnchor)
            ])
        }

        DefaultOmniBarView.activateItemSizeConstraints(for: voiceSearchButton)
        DefaultOmniBarView.activateItemSizeConstraints(for: reloadButton)
        DefaultOmniBarView.activateItemSizeConstraints(for: clearButton)
        DefaultOmniBarView.activateItemSizeConstraints(for: customizableButton)
        DefaultOmniBarView.activateItemSizeConstraints(for: cancelButton)
        DefaultOmniBarView.activateItemSizeConstraints(for: aiChatButton)
        DefaultOmniBarView.activateItemSizeConstraints(for: leftIconContainer)

        loupeIconView.translatesAutoresizingMaskIntoConstraints = false
        dismissButtonView.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            loupeIconView.topAnchor.constraint(equalTo: leftIconContainer.topAnchor),
            loupeIconView.bottomAnchor.constraint(equalTo: leftIconContainer.bottomAnchor),
            loupeIconView.leadingAnchor.constraint(equalTo: leftIconContainer.leadingAnchor),
            loupeIconView.trailingAnchor.constraint(equalTo: leftIconContainer.trailingAnchor),
            dismissButtonView.topAnchor.constraint(equalTo: leftIconContainer.topAnchor),
            dismissButtonView.bottomAnchor.constraint(equalTo: leftIconContainer.bottomAnchor),
            dismissButtonView.leadingAnchor.constraint(equalTo: leftIconContainer.leadingAnchor),
            dismissButtonView.trailingAnchor.constraint(equalTo: leftIconContainer.trailingAnchor),
        ])
    }

    private func setUpProperties() {
        backgroundColor = .clear
        clipsToBounds = true
        tintColor = UIColor(designSystemColor: .icons)

        textField.textAlignment = .left
        textField.contentVerticalAlignment = .center
        textField.font = UIFont.daxBodyRegular()
        textField.textColor = UIColor(designSystemColor: .textPrimary)
        textField.tintColor = UIColor(designSystemColor: .accentPrimary)
        textField.autocapitalizationType = .none
        textField.autocorrectionType = .no
        textField.spellCheckingType = .no
        textField.keyboardType = .webSearch

        aiChatButton.setImage(DesignSystemImages.Glyphs.Size24.aiChat)
        DefaultOmniBarView.setUpCommonProperties(for: aiChatButton)

        isModeToggleHidden = true

        if UnifiedToggleInputFeature().isAvailable {
            separatorView.lineColor = UIColor(designSystemColor: .decorationPrimary)
        }

        reloadButton.setImage(DesignSystemImages.Glyphs.Size24.reload)
        DefaultOmniBarView.setUpCommonProperties(for: reloadButton)

        readerButton.translatesAutoresizingMaskIntoConstraints = false
        readerButton.isHidden = true
        readerButton.accessibilityIdentifier = "ReaderMode.button"
        for button in [readerAaButton, leadingReaderAaButton] {
            button.setImage(ReaderModeGlyph.aa)
            DefaultOmniBarView.setUpCommonProperties(for: button)
            button.isHidden = true
            button.accessibilityLabel = ReaderModeText.textSize
        }
        readerAaButton.accessibilityIdentifier = "ReaderMode.aa"
        leadingReaderAaButton.accessibilityIdentifier = "ReaderMode.aa"

        clearButton.setImage(DesignSystemImages.Glyphs.Size24.closeCircleSmall)
        DefaultOmniBarView.setUpCommonProperties(for: clearButton)

        customizableButton.setImage(DesignSystemImages.Glyphs.Size24.shareApple)
        DefaultOmniBarView.setUpCommonProperties(for: customizableButton)

        cancelButton.setImage(DesignSystemImages.Glyphs.Size24.close)
        DefaultOmniBarView.setUpCommonProperties(for: cancelButton)

        voiceSearchButton.setImage(DesignSystemImages.Glyphs.Size24.microphone)
        DefaultOmniBarView.setUpCommonProperties(for: voiceSearchButton)

        dismissButtonView.setImage(DesignSystemImages.Glyphs.Size24.arrowLeft)
        DefaultOmniBarView.setUpCommonProperties(for: dismissButtonView)

        loupeIconView.image = DesignSystemImages.Glyphs.Size24.findSearchSmall
        loupeIconView.tintColor = tintColor
        loupeIconView.contentMode = .center

        customIconView.tintColor = tintColor
        customIconView.contentMode = .center
        customIconView.isHidden = true
        customIconView.image = nil
    }

    func setLeftIconAreaHidden(_ hidden: Bool) {
        leftIconContainerPlaceholder.isHidden = hidden
        mainStackLeadingConstraint?.constant = hidden ? Metrics.textOnlyLeadingInset : OmniBarMetrics.contentHorizontalInset
    }

    private enum Metrics {
        /// Text inset used when the leading icon slot is hidden.
        static let textOnlyLeadingInset: CGFloat = 16
    }
}
