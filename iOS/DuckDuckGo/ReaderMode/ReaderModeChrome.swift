//
//  ReaderModeChrome.swift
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
import SwiftUI
import TipKit
import DesignResourcesKit

/// What the address bar shows for Reader. Built by MainViewController from the current tab.
struct ReaderModeOmniBarDisplay: Equatable {

    enum Button: Equatable {
        case hidden
        case available(showsDot: Bool)
        case reading
    }

    var button: Button = .hidden
    var isDimmed = false
    var showsAa: Bool { button == .reading }

    /// iPhone shows the button only while reading; iPad shows it on every readable page.
    init(state: ReaderPageState = .unavailable, isTranslating: Bool = false, isPad: Bool = false, showsDiscoveryMark: Bool = false) {
        switch state {
        case .unavailable: button = .hidden
        case .readable: button = isPad ? .available(showsDot: showsDiscoveryMark) : .hidden
        case .reading: button = .reading
        }
        isDimmed = isTranslating
    }
}

extension OmniBarViewController {

    func applyReaderModeDisplay() {
        guard let bar = barView as? DefaultOmniBarView else { return }
        let (reader, aa, leadingAa) = bar.readerModeButtons
        reader.addAction(UIAction(identifier: .init("readerMode.toggle")) { [weak self] _ in
            self?.omniDelegate?.onReaderModeButtonPressed()
        }, for: .touchUpInside)
        for button in [aa, leadingAa] {
            button.addAction(UIAction(identifier: .init("readerMode.aa")) { [weak self, weak button] _ in
                guard let button else { return }
                self?.omniDelegate?.onReaderModeAaPressed(sourceView: button)
            }, for: .touchUpInside)
        }

        let display = readerModeDisplay
        let showsReader = state.showPrivacyIcon && display.button != .hidden
        reader.isHidden = !showsReader
        bar.privacyInfoContainer.privacyIcon.alpha = showsReader ? 0 : 1
        bar.customIconView.alpha = showsReader ? 0 : 1
        // Reading: a white glyph on a 36pt accent circle; otherwise the plain glyph.
        let isReading = display.button == .reading
        var configuration = UIButton.Configuration.plain()
        configuration.contentInsets = .zero
        configuration.image = isReading ? ReaderModeGlyph.reader(size: 22) : ReaderModeGlyph.reader
        configuration.baseForegroundColor = isReading ? .white : UIColor(designSystemColor: .icons)
        configuration.background.backgroundColor = isReading ? UIColor(designSystemColor: .accentPrimary) : .clear
        configuration.background.backgroundInsets = NSDirectionalEdgeInsets(top: 4, leading: 4, bottom: 4, trailing: 4)
        configuration.background.cornerRadius = 18
        reader.configuration = configuration
        reader.isEnabled = !display.isDimmed
        reader.alpha = display.isDimmed ? 0.4 : 1
        reader.accessibilityLabel = ReaderModeText.readerMode
        reader.accessibilityTraits = display.button == .reading ? [.button, .selected] : .button
        if case .available(let showsDot) = display.button {
            reader.setReaderDotVisible(showsDot)
        } else {
            reader.setReaderDotVisible(false)
        }

        let showsAa = showsReader && display.showsAa
        leadingAa.isHidden = !(showsAa && state.hasLargeWidth)
        aa.isHidden = !(showsAa && !state.hasLargeWidth)
        if showsAa && !state.hasLargeWidth {
            barView.isRefreshButtonHidden = true
        }
    }
}

// MARK: - ☰ badge and iPad dot

extension UIButton {

    private static let readerBadgeTag = 0x5EAD1
    private static let readerDotTag = 0x5EAD2

    /// The Reader badge on ☰: a serif T in the site-permission badge's slot, with the lower bars shortened to 11.
    func setReaderBadgeVisible(_ isVisible: Bool) {
        let existing = viewWithTag(Self.readerBadgeTag)
        guard isVisible != (existing != nil) else { return }
        guard isVisible, let menuImageView = imageView else {
            existing?.removeFromSuperview()
            imageView?.layer.mask = nil
            accessibilityHint = nil
            return
        }
        layoutIfNeeded()
        let badge = UILabel()
        badge.tag = Self.readerBadgeTag
        badge.isUserInteractionEnabled = false
        badge.accessibilityElementsHidden = true
        let font = UIFont.systemFont(ofSize: 14, weight: .medium)
        let serif = font.fontDescriptor.withDesign(.serif).map { UIFont(descriptor: $0, size: 14) } ?? font
        badge.attributedText = NSAttributedString(string: "T", attributes: [
            .font: serif,
            .foregroundColor: UIColor(designSystemColor: .accentPrimary),
            .strokeColor: UIColor(designSystemColor: .accentPrimary),
            .strokeWidth: -2
        ])
        badge.translatesAutoresizingMaskIntoConstraints = false
        addSubview(badge)
        NSLayoutConstraint.activate([
            badge.centerXAnchor.constraint(equalTo: menuImageView.centerXAnchor, constant: 6.5),
            badge.centerYAnchor.constraint(equalTo: menuImageView.centerYAnchor, constant: 4)
        ])

        let mask = CAShapeLayer()
        mask.frame = menuImageView.bounds
        let path = UIBezierPath(rect: CGRect(x: 0, y: 0, width: 24, height: 8))
        for y: CGFloat in [11, 17.5] {
            path.append(UIBezierPath(rect: CGRect(x: 0, y: y - 1, width: 11 - 0.75, height: 3.5)))
            path.append(UIBezierPath(ovalIn: CGRect(x: 11 - 1.5, y: y, width: 1.5, height: 1.5)))
        }
        mask.path = path.cgPath
        menuImageView.layer.mask = mask
        accessibilityHint = ReaderModeText.menuHint
    }

    /// The iPad blue dot at the Reader glyph's top right.
    func setReaderDotVisible(_ isVisible: Bool) {
        let existing = viewWithTag(Self.readerDotTag)
        guard isVisible != (existing != nil) else { return }
        guard isVisible else {
            existing?.removeFromSuperview()
            return
        }
        let dot = UIView()
        dot.tag = Self.readerDotTag
        dot.isUserInteractionEnabled = false
        dot.backgroundColor = UIColor(designSystemColor: .accentPrimary)
        dot.layer.cornerRadius = 4
        dot.translatesAutoresizingMaskIntoConstraints = false
        addSubview(dot)
        NSLayoutConstraint.activate([
            dot.widthAnchor.constraint(equalToConstant: 8),
            dot.heightAnchor.constraint(equalToConstant: 8),
            dot.centerXAnchor.constraint(equalTo: centerXAnchor, constant: 10),
            dot.centerYAnchor.constraint(equalTo: centerYAnchor, constant: -8)
        ])
    }
}

// MARK: - Offer banner

struct ReaderModeOfferView: View {

    let onShow: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            Image(uiImage: ReaderModeGlyph.pictogram)
                .resizable()
                .frame(width: 32, height: 32)
            VStack(alignment: .leading, spacing: 2) {
                Text(ReaderModeText.offerTitle)
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundColor(Color(designSystemColor: .textPrimary))
                Text(ReaderModeText.offerSubtitle)
                    .font(.system(size: 13))
                    .foregroundColor(Color(designSystemColor: .textSecondary))
            }
            Spacer(minLength: 8)
            Button(action: onShow) {
                Text(ReaderModeText.offerButton)
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundColor(Color(designSystemColor: .accentPrimary))
                    .padding(.horizontal, 14)
                    .frame(height: 36)
                    .background(Capsule().fill(Color(designSystemColor: .accentPrimary).opacity(0.12)))
            }
            .accessibilityIdentifier("ReaderMode.offer.show")
        }
        .padding(.leading, 10)
        .padding(.trailing, 8)
        .padding(.vertical, 8)
        .background(Capsule().fill(Color(designSystemColor: .surface)).shadow(color: .black.opacity(0.15), radius: 12, y: 4))
        .padding(.horizontal, 16)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("ReaderMode.offer")
    }
}

// MARK: - Tip on ☰

@available(iOS 17.0, *)
struct ReaderModeMenuTip: Tip {
    var id: String { "com.duckduckgo.readerMode.menuTip" }
    var title: Text { Text(ReaderModeText.tip) }
    var image: Image? { Image(uiImage: ReaderModeGlyph.pictogram).renderingMode(.original) }
}
