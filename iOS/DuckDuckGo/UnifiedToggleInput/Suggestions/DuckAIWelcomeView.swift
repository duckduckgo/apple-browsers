//
//  DuckAIWelcomeView.swift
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
import SwiftUI
import UIKit

/// Where the welcome centres, in window coordinates: from under the top bar down to the card's top.
/// UIKit supplies it, so the welcome stays put while the host resizes under it, as it does when the keyboard leaves.
struct DuckAIWelcomeBand: Equatable {
    var top: CGFloat = 0
    var bottom: CGFloat = 0
}

/// Duck.ai's empty state while its input card sits at the bottom: centred in `band`, and shown only where it fits whole.
struct DuckAIWelcomeView: View {

    var band = DuckAIWelcomeBand()

    @State private var welcomeHeight: CGFloat?

    var body: some View {
        // A reader never outgrows the space it is offered, so a welcome that doesn't fit can't push the view around.
        GeometryReader { space in
            let band = band(in: space.frame(in: .global))
            welcome
                .fixedSize(horizontal: false, vertical: true)
                // Moves the logo and the message as one while the band animates with the keyboard.
                .geometryGroupIfAvailable()
                .background(GeometryReader { Color.clear.preference(key: WelcomeHeightKey.self, value: $0.size.height) })
                .onPreferenceChange(WelcomeHeightKey.self) { welcomeHeight = $0 }
                .opacity(fits(in: band.height) ? 1 : 0)
                .position(x: band.midX, y: band.midY)
        }
    }

    /// The band in the view's own coordinates.
    private func band(in frame: CGRect) -> CGRect {
        CGRect(x: 0, y: band.top - frame.minY, width: frame.width, height: max(band.bottom - band.top, 0))
    }

    private func fits(in height: CGFloat) -> Bool {
        guard let welcomeHeight else { return false }
        return welcomeHeight + 2 * Metrics.minimumGap <= height
    }

    private var welcome: some View {
        VStack(spacing: Metrics.logoToMessageSpacing) {
            Image("DuckAI")
                .resizable()
                .frame(width: Metrics.logoSize, height: Metrics.logoSize)
            Text(Self.message)
                .font(Font(Self.messageFont))
                .lineSpacing(Self.messageLineSpacing)
                .foregroundColor(Color(designSystemColor: .textPrimary))
                .multilineTextAlignment(.center)
        }
        .padding(.horizontal, Metrics.horizontalMargin + Metrics.messageHorizontalPadding)
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .combine)
    }

    /// Duck.ai's own new chat heading: DuckSans Display, regular.
    private static var messageFont: UIFont {
        let font = UIFont(name: "DuckSansDisplay-Regular", size: Metrics.messageFontSize) ?? .daxTitle2()
        return UIFontMetrics(forTextStyle: .title2).scaledFont(for: font)
    }

    private static var messageLineSpacing: CGFloat {
        let lineHeight = UIFontMetrics(forTextStyle: .title2).scaledValue(for: Metrics.messageLineHeight)
        return max(lineHeight - messageFont.lineHeight, 0)
    }

    /// Underlines only the inserted word, even where the translation repeats it.
    private static var message: AttributedString {
        var word = AttributedString(UserText.aiChatFocusedWelcomePrivate)
        word.underlineStyle = .single
        let parts = UserText.aiChatFocusedWelcomeMessage.components(separatedBy: "%@")
        guard parts.count == 2 else { return AttributedString(String(format: UserText.aiChatFocusedWelcomeMessage, UserText.aiChatFocusedWelcomePrivate)) }
        return AttributedString(parts[0]) + word + AttributedString(parts[1])
    }

    private enum Metrics {
        static let logoSize: CGFloat = 64
        static let messageFontSize: CGFloat = 24
        static let messageLineHeight: CGFloat = 32
        static let logoToMessageSpacing: CGFloat = 16
        static let horizontalMargin: CGFloat = 16
        static let messageHorizontalPadding: CGFloat = 10
        static let minimumGap: CGFloat = 8
    }
}

private struct WelcomeHeightKey: PreferenceKey {
    static var defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = nextValue() }
}

/// Duck.ai's backdrop above a bottom input card: the page's sections stacked up from the card, or the welcome when there are none.
struct DuckAIWelcomeStackView: View {

    var syncPromo: AnyView?
    var messagesModel: NewTabPageMessagesModel?
    var escapeHatch: EscapeHatchModel?
    var showsEscapeHatch = true
    var isEscapeHatchHeld = false
    /// Draws the hatch the way the page draws it in Search: the redesigned module, or the legacy card and pill.
    var usesRedesignedEscapeHatch = false
    /// The card's height above the host's bottom edge.
    var inputBottomClearance: CGFloat = 0
    var welcomeBand = DuckAIWelcomeBand()
    var cardRide = FocusedCardRide()

    @State private var sectionHeights: [DuckAIWelcomeSection: CGFloat] = [:]

    var body: some View {
        if let messagesModel {
            MessagesPresence(model: messagesModel) { stack(hasMessages: $0) }
        } else {
            stack(hasMessages: false)
        }
    }

    private func stack(hasMessages: Bool) -> some View {
        let layout = UnifiedSuggestionsContentResolver.welcomeLayout(hasEscapeHatch: escapeHatch != nil,
                                                                     hasSyncPromo: syncPromo != nil,
                                                                     hasMessages: hasMessages)
        return Group {
            if layout.showsLogo {
                DuckAIWelcomeView(band: welcomeBand)
            } else {
                sections(layout.sectionsBottomUp)
            }
        }
        .ignoresSafeArea(.container, edges: .bottom)
    }

    /// Shows only the sections that fit whole between the top bar and the card, counted up from the card.
    /// Starting below the band's top keeps them clear of the top bar's buttons; the logo takes over when none fit.
    private func sections(_ sectionsBottomUp: [DuckAIWelcomeSection]) -> some View {
        GeometryReader { space in
            let topBarClearance = max(welcomeBand.top - space.frame(in: .global).minY, 0) + Metrics.gapBelowTopBar
            let bottomClearance = inputBottomClearance + Metrics.gapAboveInput
            let shown = sectionsThatFit(sectionsBottomUp, in: space.size.height - topBarClearance - bottomClearance)
            ScrollView {
                VStack(spacing: 0) {
                    ForEach(sectionsBottomUp.reversed(), id: \.self) { section in
                        measuredSection(section, isShown: shown.contains(section), isNearestCard: section == sectionsBottomUp.first)
                    }
                }
                .padding(.bottom, bottomClearance)
                .frame(maxWidth: .infinity, minHeight: space.size.height - topBarClearance, alignment: .bottom)
            }
            .defaultScrollAnchorBottomIfAvailable()
            .scrollDismissesKeyboardIfAvailable()
            .clipped()
            .modifier(RidesWithFocusedCard(ride: cardRide))
            .padding(.top, topBarClearance)
            .background(logoWhenNoSectionFits(isShown: shown.isEmpty && sectionHeights.count == sectionsBottomUp.count))
            .onPreferenceChange(WelcomeSectionHeightsKey.self) { sectionHeights = $0 }
        }
    }

    /// The longest run of sections, from the card up, whose measured heights fit in `height`.
    private func sectionsThatFit(_ sectionsBottomUp: [DuckAIWelcomeSection], in height: CGFloat) -> Set<DuckAIWelcomeSection> {
        var shown = Set<DuckAIWelcomeSection>()
        var used: CGFloat = 0
        for section in sectionsBottomUp {
            guard let sectionHeight = sectionHeights[section] else { break }
            used += sectionHeight + (shown.isEmpty ? 0 : Metrics.sectionSpacing)
            guard used <= height else { break }
            shown.insert(section)
        }
        return shown
    }

    /// Lays a section out at its full height even while it is left out, so its height stays known.
    private func measuredSection(_ section: DuckAIWelcomeSection, isShown: Bool, isNearestCard: Bool) -> some View {
        self.section(section)
            .fixedSize(horizontal: false, vertical: true)
            .background(GeometryReader {
                Color.clear.preference(key: WelcomeSectionHeightsKey.self, value: [section: $0.size.height])
            })
            .padding(.bottom, isShown && !isNearestCard ? Metrics.sectionSpacing : 0)
            .frame(height: isShown ? nil : 0, alignment: .top)
            .opacity(isShown ? 1 : 0)
            .allowsHitTesting(isShown)
            .accessibilityHidden(!isShown)
    }

    @ViewBuilder
    private func logoWhenNoSectionFits(isShown: Bool) -> some View {
        if isShown {
            DuckAIWelcomeView(band: welcomeBand)
        }
    }

    @ViewBuilder
    private func section(_ section: DuckAIWelcomeSection) -> some View {
        switch section {
        case .escapeHatch:
            if let escapeHatch {
                escapeHatchView(escapeHatch)
                    .padding(.horizontal, Metrics.horizontalMargin)
                    .opacity(showsEscapeHatch && !isEscapeHatchHeld ? 1 : 0)
                    .allowsHitTesting(showsEscapeHatch)
                    .accessibilityHidden(!showsEscapeHatch)
                    .transition(.identity)
            }
        case .syncPromo:
            syncPromo
                .padding(.horizontal, Metrics.horizontalMargin)
        case .messages:
            if let messagesModel {
                RedesignedNewTabPageMessagesView(messagesModel: messagesModel)
            }
        }
    }

    @ViewBuilder
    private func escapeHatchView(_ escapeHatch: EscapeHatchModel) -> some View {
        if usesRedesignedEscapeHatch {
            RedesignedEscapeHatchView(model: escapeHatch)
                .frame(maxWidth: .infinity)
                .modifier(RedesignedEscapeHatchVisibility(model: escapeHatch))
        } else {
            EscapeHatchView(model: escapeHatch)
        }
    }

    private enum Metrics {
        static let horizontalMargin: CGFloat = 16
        static let sectionSpacing: CGFloat = 16
        static let gapBelowTopBar: CGFloat = 10
        static let gapAboveInput: CGFloat = 8
    }
}

private struct WelcomeSectionHeightsKey: PreferenceKey {
    static let defaultValue: [DuckAIWelcomeSection: CGFloat] = [:]

    static func reduce(value: inout [DuckAIWelcomeSection: CGFloat], nextValue: () -> [DuckAIWelcomeSection: CGFloat]) {
        value.merge(nextValue()) { $1 }
    }
}

/// The latest glide of the focused card, for content resting on it.
struct FocusedCardRide: Equatable {
    var count = 0
    var travel: CGFloat = 0
}

/// Starts the content at the card's old place and brings it in with the card, fading in on the way.
struct RidesWithFocusedCard: ViewModifier, Animatable {
    /// Animates towards `ride.count`; the distance left to it is the share of the travel still to go.
    var progress: Double
    let ride: FocusedCardRide

    init(ride: FocusedCardRide) {
        self.ride = ride
        progress = Double(ride.count)
    }

    var animatableData: Double {
        get { progress }
        set { progress = newValue }
    }

    func body(content: Content) -> some View {
        let remaining = min(max(Double(ride.count) - progress, -1), 1)
        content
            .offset(y: ride.travel * remaining)
            .opacity(min(max((1 - remaining) / Self.fadeInShareOfTravel, 0), 1))
    }

    private static let fadeInShareOfTravel = 0.6
}

/// Reads whether the page has messages, so the stack updates as they come and go.
private struct MessagesPresence<Content: View>: View {
    @ObservedObject var model: NewTabPageMessagesModel
    let content: (Bool) -> Content

    var body: some View {
        content(!model.homeMessageViewModels.isEmpty)
    }
}

private extension View {
    @ViewBuilder
    func geometryGroupIfAvailable() -> some View {
        if #available(iOS 17, *) {
            geometryGroup()
        } else {
            self
        }
    }

    /// Keeps the sections nearest the card in view when they overflow.
    @ViewBuilder
    func defaultScrollAnchorBottomIfAvailable() -> some View {
        if #available(iOS 17, *) {
            defaultScrollAnchor(.bottom)
        } else {
            self
        }
    }
}
