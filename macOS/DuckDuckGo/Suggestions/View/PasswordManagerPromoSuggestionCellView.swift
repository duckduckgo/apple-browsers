//
//  PasswordManagerPromoSuggestionCellView.swift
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

import BrowserServicesKit
import Cocoa
import DesignResourcesKitIcons
import RemoteMessaging
import WebExtensions

/// Row above the address bar suggestions that offers to add a password manager extension.
final class PasswordManagerPromoSuggestionCellView: NSTableCellView {

    static let identifier = NSUserInterfaceItemIdentifier("PasswordManagerPromoSuggestionCellView")
    static let rowHeight = Constants.cardHeight + Constants.bottomPadding

    private enum Constants {
        static let cardHeight: CGFloat = 57
        static let bottomPadding: CGFloat = 7
        static let padding: CGFloat = 12
        static let titleTopPadding: CGFloat = 10
        static let spacing: CGFloat = 8
        static let textSpacing: CGFloat = 5
        static let iconSize: CGFloat = 16
    }

    private let cardView = ColorView(frame: .zero)
    private let iconImageView = NSImageView()
    private let titleTextField = NSTextField(labelWithString: "")
    private let subtitleTextField = NSTextField(labelWithString: "")
    private let openButton = NSButton(frame: .zero)
    private let closeButton = MouseOverButton(frame: .zero)
    private var cardLeadingConstraint: NSLayoutConstraint!
    private var cardTrailingConstraint: NSLayoutConstraint!

    private let imageLoader: RemoteMessagingImageLoading = RemoteMessagingImageLoader(dataProvider: RemoteMessagingImageLoader.defaultDataProvider,
                                                                                     cache: RemoteMessagingImageLoader.defaultCache)
    private var iconLoadingTask: Task<Void, Never>?

    var theme: ThemeStyleProviding?

    var isSelected = false {
        didSet {
            updateCardBackground()
        }
    }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)

        identifier = Self.identifier
        setupSubviews()
        setupLayout()
    }

    required init?(coder: NSCoder) {
        fatalError("\(PasswordManagerPromoSuggestionCellView.self): Bad initializer")
    }

    /// Wires the row-click and dismiss actions to the owning controller.
    func setActionTarget(_ target: AnyObject?, openAction: Selector, dismissAction: Selector) {
        openButton.target = target
        openButton.action = openAction
        closeButton.target = target
        closeButton.action = dismissAction
    }

    func display(_ listing: ChromeWebStoreListing, detectedIn browser: DataImport.Source?) {
        titleTextField.stringValue = UserText.extensionsPromoAddressBarTitle(extensionName: listing.shortName)
        if let browser {
            subtitleTextField.stringValue = UserText.extensionsPromoInstallTitle(extensionName: listing.shortName, browserName: browser.importSourceName)
        } else {
            subtitleTextField.stringValue = UserText.extensionsPromoAddressBarSubtitle
        }

        displayIcon(from: listing.iconURL)
        applyTheme()
    }
}

private extension PasswordManagerPromoSuggestionCellView {

    func setupSubviews() {
        iconImageView.translatesAutoresizingMaskIntoConstraints = false
        iconImageView.imageScaling = .scaleProportionallyUpOrDown

        titleTextField.translatesAutoresizingMaskIntoConstraints = false
        titleTextField.lineBreakMode = .byTruncatingTail
        titleTextField.font = .systemFont(ofSize: 13, weight: .medium)
        titleTextField.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        subtitleTextField.translatesAutoresizingMaskIntoConstraints = false
        subtitleTextField.lineBreakMode = .byTruncatingTail
        subtitleTextField.font = .systemFont(ofSize: 12)
        subtitleTextField.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        // Full-size invisible button that makes the whole row clickable.
        openButton.translatesAutoresizingMaskIntoConstraints = false
        openButton.setButtonType(.momentaryPushIn)
        openButton.isBordered = false
        openButton.bezelStyle = .shadowlessSquare
        openButton.title = ""
        openButton.setAccessibilityIdentifier("PasswordManagerPromoSuggestionCellView.openButton")

        closeButton.translatesAutoresizingMaskIntoConstraints = false
        closeButton.setButtonType(.momentaryPushIn)
        closeButton.isBordered = false
        closeButton.bezelStyle = .shadowlessSquare
        closeButton.image = DesignSystemImages.Glyphs.Size16.closeSmall
        closeButton.imagePosition = .imageOnly
        closeButton.title = ""
        closeButton.setAccessibilityIdentifier("PasswordManagerPromoSuggestionCellView.closeButton")

        addSubview(cardView)
        cardView.addSubview(iconImageView)
        cardView.addSubview(titleTextField)
        cardView.addSubview(subtitleTextField)
        addSubview(openButton)
        addSubview(closeButton)
        textField = titleTextField
        imageView = iconImageView
    }

    func setupLayout() {
        cardLeadingConstraint = cardView.leadingAnchor.constraint(equalTo: leadingAnchor)
        cardTrailingConstraint = trailingAnchor.constraint(equalTo: cardView.trailingAnchor)

        NSLayoutConstraint.activate([
            cardLeadingConstraint,
            cardTrailingConstraint,
            cardView.topAnchor.constraint(equalTo: topAnchor),
            cardView.heightAnchor.constraint(equalToConstant: Constants.cardHeight),

            iconImageView.widthAnchor.constraint(equalToConstant: Constants.iconSize),
            iconImageView.heightAnchor.constraint(equalToConstant: Constants.iconSize),
            iconImageView.leadingAnchor.constraint(equalTo: cardView.leadingAnchor, constant: Constants.padding),
            iconImageView.topAnchor.constraint(equalTo: cardView.topAnchor, constant: Constants.padding),

            titleTextField.topAnchor.constraint(equalTo: cardView.topAnchor, constant: Constants.titleTopPadding),
            titleTextField.leadingAnchor.constraint(equalTo: iconImageView.trailingAnchor, constant: Constants.spacing),
            closeButton.leadingAnchor.constraint(greaterThanOrEqualTo: titleTextField.trailingAnchor, constant: Constants.spacing),

            subtitleTextField.topAnchor.constraint(equalTo: titleTextField.bottomAnchor, constant: Constants.textSpacing),
            subtitleTextField.leadingAnchor.constraint(equalTo: titleTextField.leadingAnchor),
            closeButton.leadingAnchor.constraint(greaterThanOrEqualTo: subtitleTextField.trailingAnchor, constant: Constants.spacing),

            openButton.leadingAnchor.constraint(equalTo: leadingAnchor),
            trailingAnchor.constraint(equalTo: openButton.trailingAnchor),
            openButton.topAnchor.constraint(equalTo: topAnchor),
            bottomAnchor.constraint(equalTo: openButton.bottomAnchor),

            closeButton.widthAnchor.constraint(equalToConstant: Constants.iconSize),
            closeButton.heightAnchor.constraint(equalToConstant: Constants.iconSize),
            closeButton.centerYAnchor.constraint(equalTo: cardView.centerYAnchor),
            cardView.trailingAnchor.constraint(equalTo: closeButton.trailingAnchor, constant: Constants.padding),
        ])
    }

    func displayIcon(from iconURL: URL?) {
        iconLoadingTask?.cancel()
        let cachedIcon = iconURL.flatMap(imageLoader.cachedImage(for:))
        iconImageView.image = cachedIcon ?? DesignSystemImages.Glyphs.Size16.extensions

        guard let iconURL, cachedIcon == nil else { return }
        iconLoadingTask = Task { @MainActor [weak self, imageLoader] in
            guard let icon = try? await imageLoader.loadImage(from: iconURL), !Task.isCancelled else { return }
            self?.iconImageView.image = icon
        }
    }

    func applyTheme() {
        guard let theme else {
            assertionFailure()
            return
        }

        let styleProvider = theme.addressBarStyleProvider
        let colorsProvider = theme.colorsProvider

        cardView.cornerRadius = styleProvider.suggestionHighlightCornerRadius
        cardLeadingConstraint.constant = styleProvider.suggestionHighlightHorizontalPadding
        cardTrailingConstraint.constant = styleProvider.suggestionHighlightHorizontalPadding

        titleTextField.textColor = colorsProvider.textPrimaryColor
        subtitleTextField.textColor = colorsProvider.textSecondaryColor
        iconImageView.contentTintColor = colorsProvider.iconsColor
        closeButton.normalTintColor = colorsProvider.iconsColor
        updateCardBackground()
    }

    func updateCardBackground() {
        guard let colorsProvider = theme?.colorsProvider else { return }
        cardView.backgroundColor = isSelected ? colorsProvider.suggestionsHighlightBackgroundColor : colorsProvider.fillButtonBackgroundColor
    }
}
