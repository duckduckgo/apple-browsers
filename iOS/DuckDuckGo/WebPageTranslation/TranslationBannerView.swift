//
//  TranslationBannerView.swift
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
import DuckUI
import SwiftUI
import WebPageTranslation

/// What the banner shows: the offer, then the translation's progress.
enum TranslationBannerState: Equatable {
    case offer
    /// The language pack's download, from 0 to 1.
    case downloading(Double)
    /// The share of the page translated, from 0 to 1.
    case translating(Double)
    case translated
}

/// The "Translate this page?" card offered when a page is in a language the user probably can't read; once the
/// user accepts, it shows the translation's progress.
struct TranslationBannerView: View {

    private enum Constants {
        static let indicatorSize: CGFloat = 24
        static let trailingSlot = CGSize(width: 44, height: 40)
    }

    private let state: TranslationBannerState
    private let title: String
    private let subtitle: String
    private let showsContent: Bool
    private let onTranslate: () -> Void

    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var colorScheme

    /// - Parameter showsContent: false shows only the empty card, as it comes out of or goes back into the address bar.
    init(offer: TranslationOffer,
         state: TranslationBannerState = .offer,
         locale: Locale = .current,
         showsContent: Bool = true,
         onTranslate: @escaping () -> Void) {
        (self.title, self.subtitle) = Self.text(for: state, offer: offer, locale: locale)
        self.state = state
        self.showsContent = showsContent
        self.onTranslate = onTranslate
    }

    static func text(for state: TranslationBannerState, offer: TranslationOffer, locale: Locale) -> (title: String, subtitle: String) {
        let languages = locale.translationPairName(source: offer.source, target: offer.target)
        switch state {
        case .offer:
            return (UserText.translationBannerTitle, languages)
        case .downloading:
            let size = ByteCountFormatter.string(fromByteCount: offer.downloadBytes, countStyle: .file)
            return (UserText.translationBannerDownloadingTitle, UserText.translationBannerDownloadingSubtitle(languages: languages, size: size))
        case .translating:
            return (UserText.translationBannerTranslatingTitle, languages)
        case .translated:
            return (UserText.translationBannerTranslatedTitle, languages)
        }
    }

    var body: some View {
        HStack(spacing: 8) {
            Image(uiImage: DesignSystemImages.Color.Size56.translate)
                .resizable()
                .frame(width: 32, height: 32)
                .padding(.vertical, 4)
                .frame(maxHeight: .infinity, alignment: .top)
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 0) {
                Text(title)
                    .daxSubheadSemibold()
                    .foregroundColor(Color(designSystemColor: .textPrimary))
                    .lineLimit(1)
                Text(subtitle)
                    .daxFootnoteRegular()
                    .foregroundColor(Color(designSystemColor: .textSecondary))
                    .lineLimit(2)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityElement(children: .combine)
            // The ring's progress, read with the title: "Translating page…, 40%".
            .accessibilityValue(progressText ?? "")

            // In a container, so the ring and the check animate in and out rather than swap at once.
            ZStack { trailing }
                .animation(reduceMotion ? .easeInOut(duration: 0.15) : .spring(response: 0.4, dampingFraction: 0.5),
                           value: state == .translated)
        }
        .fixedSize(horizontal: false, vertical: true)
        // Before the background, so only the content fades.
        .opacity(showsContent ? 1 : 0)
        .padding(.leading, 12)
        .padding(.trailing, 8)
        .padding(.vertical, 8)
        .background { background }
    }

    private var progressText: String? {
        switch state {
        case .downloading(let fraction), .translating(let fraction):
            return fraction.formatted(.percent.precision(.fractionLength(0)))
        case .offer, .translated:
            return nil
        }
    }

    @ViewBuilder private var trailing: some View {
        switch state {
        case .offer:
            Button(UserText.translationBannerTranslateButton, action: onTranslate)
                .buttonStyle(PrimaryButtonStyle(compact: true, fullWidth: false))
                .fixedSize()
        case .downloading(let fraction), .translating(let fraction):
            ProgressCircle(progress: Float(fraction), lineCap: .round)
                .frame(width: Constants.indicatorSize, height: Constants.indicatorSize)
                .frame(width: Constants.trailingSlot.width, height: Constants.trailingSlot.height)
                // A new ring for each phase, so it starts empty instead of sweeping back from the download's 100%.
                .id(state == .downloading(fraction))
                .accessibilityHidden(true)
                .transition(.opacity)
        case .translated:
            // Pops in: the under-damped spring above grows it past full size before it settles.
            Image(uiImage: DesignSystemImages.Color.Size24.check)
                .frame(width: Constants.trailingSlot.width, height: Constants.trailingSlot.height)
                .accessibilityHidden(true)
                .transition(reduceMotion ? .opacity : .scale(scale: 0.3).combined(with: .opacity))
        }
    }

    @ViewBuilder private var background: some View {
        let shape = RoundedRectangle(cornerRadius: 26, style: .continuous)
        // Solid like the Figma card, so the page behind never shows through the text. Resolved for the app's light or
        // dark mode here: Liquid Glass picks light or dark for what it holds from the page behind it, so over a light
        // page in dark mode the fill would turn light while the text, outside the glass, stays light on top of it.
        let style: UIUserInterfaceStyle = colorScheme == .dark ? .dark : .light
        let fill = UIColor(designSystemColor: .surfaceTertiary).resolvedColor(with: UITraitCollection(userInterfaceStyle: style))
        let card = shape.fill(Color(uiColor: fill))
        if #available(iOS 26.0, *), !reduceTransparency {
            card.glassEffect(.regular, in: shape)
        } else {
            card
                .overlay { shape.strokeBorder(Color(designSystemColor: .shadowPrimary), lineWidth: 0.5) }
                .shadow(color: Color(designSystemColor: .shadowSecondary), radius: 8, y: 4)
        }
    }
}

#Preview {
    let offer = TranslationOffer(source: "es", target: "en", pairID: "es-en", downloadBytes: 23_000_000)
    VStack(spacing: 16) {
        TranslationBannerView(offer: offer, onTranslate: {})
        TranslationBannerView(offer: offer, state: .downloading(0.4), onTranslate: {})
        TranslationBannerView(offer: offer, state: .translating(0.7), onTranslate: {})
        TranslationBannerView(offer: offer, state: .translated, onTranslate: {})
        TranslationBannerView(offer: TranslationOffer(source: "pt", target: "en", pairID: "pt-en", downloadBytes: 23_000_000),
                              state: .translating(0.3), onTranslate: {})
            .dynamicTypeSize(.accessibility3)
    }
    .padding(.horizontal, 24)
}
