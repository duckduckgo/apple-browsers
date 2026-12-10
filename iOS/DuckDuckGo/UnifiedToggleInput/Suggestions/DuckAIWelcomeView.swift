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

/// Duck.ai's empty state while its input card sits at the bottom: centred between `bandTopInWindow` and the view's
/// bottom edge, and shown only where it fits whole.
struct DuckAIWelcomeView: View {

    /// Taken in window coordinates, because the view's own top can sit above the screen when its parent overflows.
    var bandTopInWindow: CGFloat = 0

    @State private var welcomeHeight: CGFloat?

    var body: some View {
        // A reader never outgrows the space it is offered, so a welcome that doesn't fit can't push the view around.
        GeometryReader { space in
            let band = band(in: space.frame(in: .global))
            welcome
                .fixedSize(horizontal: false, vertical: true)
                .background(GeometryReader { Color.clear.preference(key: WelcomeHeightKey.self, value: $0.size.height) })
                .onPreferenceChange(WelcomeHeightKey.self) { welcomeHeight = $0 }
                .opacity(fits(in: band.height) ? 1 : 0)
                .position(x: band.midX, y: band.midY)
        }
    }

    /// The part of the view below the band's top, in the view's own coordinates.
    private func band(in frame: CGRect) -> CGRect {
        let top = min(max(bandTopInWindow - frame.minY, 0), frame.height)
        return CGRect(x: 0, y: top, width: frame.width, height: frame.height - top)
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
                .font(Self.messageFont)
                .foregroundColor(Color(designSystemColor: .textPrimary))
                .multilineTextAlignment(.center)
        }
        .padding(.horizontal, Metrics.horizontalMargin + Metrics.messageHorizontalPadding)
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .combine)
    }

    private static var messageFont: Font {
        let font = UIFont(name: "DuckSansProduct-Bold", size: Metrics.messageFontSize) ?? .daxTitle2()
        return Font(UIFontMetrics(forTextStyle: .title2).scaledFont(for: font))
    }

    private static var message: AttributedString {
        let word = UserText.aiChatFocusedWelcomePrivate
        var message = AttributedString(String(format: UserText.aiChatFocusedWelcomeMessage, word))
        if let range = message.range(of: word) {
            message[range].underlineStyle = .single
        }
        return message
    }

    private enum Metrics {
        static let logoSize: CGFloat = 64
        static let messageFontSize: CGFloat = 22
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

/// Duck.ai's backdrop above a bottom input card: the page's sections stacked up from the card, and the welcome
/// centred in the space left above them.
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
    /// Where the focused top bar ends, in window coordinates.
    var topBarBottomInWindow: CGFloat = 0
    var cardRide = FocusedCardRide()

    @State private var sectionsHeight: CGFloat = 0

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
        let sectionsReach = layout.sectionsBottomUp.isEmpty ? 0 : sectionsHeight + Metrics.gapAboveInput
        return ZStack {
            // The clearance places the card where the keyboard ends up, so the welcome never moves with it.
            DuckAIWelcomeView(bandTopInWindow: topBarBottomInWindow)
                .padding(.bottom, inputBottomClearance + sectionsReach)
            if !layout.sectionsBottomUp.isEmpty {
                sections(layout.sectionsBottomUp)
                    .modifier(RidesWithFocusedCard(ride: cardRide))
            }
        }
        .ignoresSafeArea(.container, edges: .bottom)
    }

    /// Scrolls once the sections outgrow the space between the top bar and the card; otherwise they rest on the card.
    private func sections(_ sectionsBottomUp: [DuckAIWelcomeSection]) -> some View {
        GeometryReader { geometry in
            ScrollView {
                VStack(spacing: Metrics.sectionSpacing) {
                    ForEach(sectionsBottomUp.reversed(), id: \.self, content: section)
                }
                .background(GeometryReader { Color.clear.preference(key: SectionsHeightKey.self, value: $0.size.height) })
                .onPreferenceChange(SectionsHeightKey.self) { sectionsHeight = $0 }
                .padding(.bottom, inputBottomClearance + Metrics.gapAboveInput)
                .frame(maxWidth: .infinity, minHeight: geometry.size.height, alignment: .bottom)
            }
            .defaultScrollAnchorBottomIfAvailable()
            .scrollDismissesKeyboardIfAvailable()
            .clipped()
        }
        // Starting below the top bar clips scrolled sections there instead of passing them under its buttons.
        .padding(.top, Metrics.topBarClearance)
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
        /// Keeps every section clear of the focused top bar.
        static let topBarClearance: CGFloat = 70
        static let horizontalMargin: CGFloat = 16
        static let sectionSpacing: CGFloat = 16
        static let gapAboveInput: CGFloat = 8
    }
}

private struct SectionsHeightKey: PreferenceKey {
    static var defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = nextValue() }
}

/// The latest glide of the focused card, for content resting on it.
struct FocusedCardRide: Equatable {
    var count = 0
    var travel: CGFloat = 0
}

/// Starts the content at the card's old place and brings it in with the card, fading in on the way.
private struct RidesWithFocusedCard: ViewModifier, Animatable {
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
