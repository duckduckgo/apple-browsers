//
//  AssistedOptOutStepsPanel.swift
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

import DataBrokerProtectionCore
import DesignResourcesKit
import DesignResourcesKitIcons
import SwiftUI
import SwiftUIExtensions

enum AssistedOptOutStepState: Equatable {
    case done
    case running
    /// A step only the user can do on the page, such as a CAPTCHA.
    case userTurn
    /// The step where the run stopped on an error.
    case failed
    case upcoming

    var accessibilityLabel: String {
        switch self {
        case .done: return AssistedOptOutText.completedStep
        case .running: return AssistedOptOutText.runningStep
        case .userTurn: return AssistedOptOutText.yourTurn
        case .failed: return AssistedOptOutText.failedStep
        case .upcoming: return AssistedOptOutText.upcomingStep
        }
    }
}

@MainActor
extension AssistedOptOutSession {
    var stepStates: [AssistedOptOutStepState] {
        steps.titles.indices.map { index in
            if phase == .submitted || index < currentStepIndex { return .done }
            if index > currentStepIndex || phase == .queued || phase == .ready { return .upcoming }
            switch phase {
            case .userTurn: return .userTurn
            case .failed: return .failed
            default: return .running
            }
        }
    }
}

/// The side panel of the attempt window. It lists the broker's steps with their progress and holds the Stop and close buttons.
@MainActor
struct AssistedOptOutStepsPanel: View {
    @Environment(\.designSystemPalette) private var palette
    @ObservedObject var session: AssistedOptOutSession
    let close: () -> Void
    let loadFavicon: @MainActor (AssistedOptOut.DataBroker) async -> Data?
    @State private var stepsHeight: CGFloat?
    @State private var enteredIllustrations: Set<AssistedOptOutIllustration> = []

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            header
            if session.phase == .submitted {
                whatHappensNext
            } else {
                steps
            }
            if let illustration = AssistedOptOutIllustration(phase: session.phase) {
                AssistedOptOutIllustrationView(illustration: illustration, hasEntered: hasEntered(illustration))
                    .id(illustration)
            } else {
                Spacer(minLength: 0)
            }
            footer
        }
        .padding(16)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background(Color(designSystemColor: .surfaceTertiary, palette: palette))
    }

    private func hasEntered(_ illustration: AssistedOptOutIllustration) -> Binding<Bool> {
        Binding {
            enteredIllustrations.contains(illustration)
        } set: { hasEntered in
            if hasEntered { enteredIllustrations.insert(illustration) }
        }
    }

    private var header: some View {
        HStack(spacing: 12) {
            AssistedOptOutBrokerLogo(broker: session.broker, size: 32, loadFavicon: loadFavicon)
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundColor(Color(designSystemColor: .textPrimary, palette: palette))
                Text(subtitle)
                    .font(.system(size: 13))
                    .foregroundColor(Color(designSystemColor: .textSecondary, palette: palette))
            }
            .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var title: String {
        switch session.phase {
        case .submitted: return AssistedOptOutText.submittedTo(session.broker.name)
        case .failed: return AssistedOptOutText.somethingWentWrong
        case .ready, .queued, .agentInControl, .userTurn: return AssistedOptOutText.removingFrom(session.broker.name)
        }
    }

    private var subtitle: String {
        switch session.phase {
        case .ready: return AssistedOptOutText.readySubtitle(session.broker.name)
        case .submitted: return AssistedOptOutText.submittedSubtitle
        case .userTurn: return AssistedOptOutText.userSubtitle(session.broker.name)
        case .queued: return AssistedOptOutText.openingBroker(session.broker.name)
        case .agentInControl: return session.currentStepTitle ?? AssistedOptOutText.fillingDetails
        case .failed: return AssistedOptOutText.failedSubtitle(session.broker.name)
        }
    }

    private var steps: some View {
        let states = session.stepStates
        return ScrollView {
            VStack(alignment: .leading, spacing: AssistedOptOutStepRow.spacing) {
                ForEach(Array(session.steps.titles.enumerated()), id: \.offset) { index, title in
                    AssistedOptOutStepRow(title: title, state: states[index], isLast: index == states.count - 1,
                                         userInstruction: session.currentStepTitle.map(AssistedOptOutText.userInstruction) ?? AssistedOptOutText.userInstructionFallback)
                }
                if session.phase == .userTurn, session.currentStepTitle == nil {
                    AssistedOptOutYourTurnCard(message: AssistedOptOutText.userInstructionFallback)
                }
                if session.phase == .failed {
                    AssistedOptOutCalloutCard(title: AssistedOptOutText.pleaseTryAgain, message: AssistedOptOutText.failedInstruction, isError: true)
                }
            }
            .padding(.horizontal, 12)
            .readFrame(coordinateSpace: .local) { stepsHeight = $0.height }
        }
        // Sized to the steps so the free space below them goes to the illustration.
        .frame(maxHeight: stepsHeight ?? .infinity)
        .layoutPriority(1)
    }

    private var whatHappensNext: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(AssistedOptOutText.whatHappensNext)
                .font(.system(size: 14, weight: .medium))
                .foregroundColor(Color(designSystemColor: .textPrimary, palette: palette))
            HStack(alignment: .top, spacing: 12) {
                Image(nsImage: DesignSystemImages.Glyphs.Size16.check)
                    .renderingMode(.template)
                    .foregroundColor(Color(designSystemColor: .iconsPrimary, palette: palette))
                Text(AssistedOptOutText.followUp)
                    .font(.system(size: 14))
                    .foregroundColor(Color(designSystemColor: .textPrimary, palette: palette))
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.horizontal, 12)
    }

    private var feedbackNote: some View {
        var note = AttributedString(AssistedOptOutText.experimentalNote + " ")
        var link = AttributedString(AssistedOptOutText.sendFeedback)
        link.link = DataBrokerProtectionNotificationCommand.showFeedbackForm.url
        note.append(link)
        return Text(note)
            .font(.system(size: 13))
            .foregroundColor(Color(designSystemColor: .textSecondary, palette: palette))
            .tint(Color(designSystemColor: .textLink, palette: palette))
            .fixedSize(horizontal: false, vertical: true)
    }

    @ViewBuilder
    private var footer: some View {
        switch session.phase {
        case .ready:
            footerRow {
                Button(AssistedOptOutText.cancel, action: close)
                    .buttonStyle(DismissActionButtonStyle(topPadding: 12, bottomPadding: 12,
                                                         stateColors: .assistedOptOutDismiss(palette: palette)))
            }
        case .submitted:
            footerRow {
                Button(AssistedOptOutText.backToDashboard, action: close)
                    .buttonStyle(DefaultActionButtonStyle(enabled: true, topPadding: 12, bottomPadding: 12,
                                                          stateColors: .assistedOptOutAction(palette: palette)))
            }
        case .failed:
            footerRow {
                Button(AssistedOptOutText.close, action: close)
                    .buttonStyle(DismissActionButtonStyle(topPadding: 12, bottomPadding: 12,
                                                         stateColors: .assistedOptOutDismiss(palette: palette)))
                Button(AssistedOptOutText.tryAgain, action: session.begin)
                    .buttonStyle(DefaultActionButtonStyle(enabled: true, topPadding: 12, bottomPadding: 12,
                                                          stateColors: .assistedOptOutAction(palette: palette)))
            }
        case .queued, .agentInControl, .userTurn:
            VStack(alignment: .leading, spacing: 12) {
                feedbackNote
                Text(AssistedOptOutText.closingStops)
                    .font(.system(size: 13))
                    .foregroundColor(Color(designSystemColor: .textTertiary, palette: palette))
                    .fixedSize(horizontal: false, vertical: true)
                Button(action: session.requestCancel) {
                    HStack(spacing: 8) {
                        Image(nsImage: DesignSystemImages.Glyphs.Size16.stopSquare)
                            .renderingMode(.template)
                            .accessibilityHidden(true)
                        Text(AssistedOptOutText.stop)
                    }
                }
                .buttonStyle(DismissActionButtonStyle(topPadding: 12, bottomPadding: 12,
                                                     stateColors: .assistedOptOutDismiss(palette: palette)))
            }
        }
    }

    private func footerRow<Buttons: View>(@ViewBuilder buttons: () -> Buttons) -> some View {
        HStack(spacing: 12) {
            feedbackNote
                .frame(maxWidth: .infinity, alignment: .leading)
            HStack(spacing: 12, content: buttons)
                .fixedSize()
        }
    }
}

/// The picture the side panel shows in its free space for each phase of the attempt.
private enum AssistedOptOutIllustration: Hashable {
    case start
    case working
    case submitted

    init?(phase: AssistedAttemptPhase) {
        switch phase {
        case .ready: self = .start
        case .queued, .agentInControl, .userTurn: self = .working
        case .submitted: self = .submitted
        case .failed: return nil
        }
    }

    var imageName: String {
        switch self {
        case .start: return "AssistedOptOutStart"
        case .working: return "AssistedOptOutWorking"
        case .submitted: return "AssistedOptOutSubmitted"
        }
    }

    var maxWidth: CGFloat {
        switch self {
        case .start: return 180
        case .working: return 120
        case .submitted: return 151
        }
    }

    /// Width over height of the artwork.
    var aspectRatio: CGFloat {
        switch self {
        case .start: return 245 / 225
        case .working: return 1
        case .submitted: return 220 / 205
        }
    }

    var minAreaHeight: CGFloat {
        self == .submitted ? 118 : 0
    }

    var alignment: Alignment {
        self == .start ? .bottom : .center
    }

    var entrance: AssistedOptOutEntrance {
        switch self {
        case .start:
            return .init(offsetY: 14, scale: 0.85, animation: .overshoot(duration: 0.8, delay: 0.2))
        case .working:
            return .init(offsetY: 12, scale: 0.85, animation: .overshoot(duration: 0.6, delay: 0.1))
        case .submitted:
            return .init(offsetY: 18, scale: 0.6, rotation: -6, blur: 6, anchor: UnitPoint(x: 0.5, y: 0.9),
                         animation: .overshoot(duration: 0.95, delay: 0.35))
        }
    }
}

@MainActor
private struct AssistedOptOutIllustrationView: View {
    private static let minVisibleHeight: CGFloat = 70
    private static let fitMargin: CGFloat = 8
    private static let glowDiameter: CGFloat = 160

    @Environment(\.designSystemPalette) private var palette
    let illustration: AssistedOptOutIllustration
    @Binding var hasEntered: Bool

    var body: some View {
        GeometryReader { proxy in
            if proxy.size.height >= Self.minVisibleHeight {
                ZStack {
                    if illustration == .submitted {
                        glow
                            .assistedOptOutEntrance(.init(scale: 0.5, animation: .easeOut(duration: 1.2)), hasEntered: $hasEntered)
                            .position(x: proxy.size.width / 2, y: proxy.size.height * 0.52)
                    }
                    let width = min(illustration.maxWidth, (proxy.size.height - Self.fitMargin) * illustration.aspectRatio)
                    Image(illustration.imageName, bundle: .module)
                        .resizable()
                        .frame(width: width, height: width / illustration.aspectRatio)
                        .assistedOptOutEntrance(illustration.entrance, hasEntered: $hasEntered)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: illustration.alignment)
                }
            }
        }
        .frame(minHeight: illustration.minAreaHeight)
        .accessibilityHidden(true)
    }

    private var glow: some View {
        let green = Color(designSystemColor: .statusGreen, palette: palette)
        return Circle()
            .fill(RadialGradient(colors: [green.opacity(0.22), green.opacity(0)], center: .center,
                                 startRadius: 0, endRadius: Self.glowDiameter / 2 * 0.68))
            .frame(width: Self.glowDiameter, height: Self.glowDiameter)
    }
}

@MainActor
struct AssistedOptOutBrokerLogo: View {
    @Environment(\.designSystemPalette) private var palette
    let broker: AssistedOptOut.DataBroker
    let size: CGFloat
    let loadFavicon: @MainActor (AssistedOptOut.DataBroker) async -> Data?
    @State private var favicon: NSImage?

    var body: some View {
        ZStack {
            Circle()
                .fill(Color(designSystemColor: .controlsFillPrimary, palette: palette))
            if let favicon {
                let fillsCircle = favicon.size.width >= size
                Image(nsImage: favicon)
                    .resizable()
                    .interpolation(.high)
                    .aspectRatio(contentMode: .fit)
                    .frame(width: fillsCircle ? size : size * 0.55, height: fillsCircle ? size : size * 0.55)
            } else {
                Text(broker.name.first.map(String.init) ?? "")
                    .font(.system(size: size * 0.45, weight: .medium))
                    .foregroundColor(Color(designSystemColor: .textPrimary, palette: palette))
            }
        }
        .frame(width: size, height: size)
        .clipShape(Circle())
        .accessibilityHidden(true)
        .task(id: broker.url) {
            favicon = nil
            guard let data = await loadFavicon(broker), !Task.isCancelled else { return }
            favicon = NSImage(data: data)
        }
    }

    static func faviconData(for broker: AssistedOptOut.DataBroker) async -> Data? {
        guard let host = broker.homeURL?.host,
              let url = URL(string: "https://icons.duckduckgo.com/ip3/\(host).ico"),
              let (data, response) = try? await URLSession.shared.data(from: url),
              (response as? HTTPURLResponse)?.statusCode == 200 else { return nil }
        return data
    }
}

@MainActor
private struct AssistedOptOutStepRow: View {
    @Environment(\.designSystemPalette) private var palette
    static let spacing: CGFloat = 14
    private static let markerSize: CGFloat = 18

    let title: String
    let state: AssistedOptOutStepState
    let isLast: Bool
    let userInstruction: String

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            VStack(spacing: 0) {
                AssistedOptOutStepMarker(state: state)
                    .frame(width: Self.markerSize, height: Self.markerSize)
                    .accessibilityLabel(state.accessibilityLabel)
                if !isLast {
                    RoundedRectangle(cornerRadius: 1)
                        .fill(Color(designSystemColor: state == .done ? .statusGreen : .containerBorderPrimary, palette: palette))
                        .frame(width: 2)
                        .frame(maxHeight: .infinity)
                        .padding(.top, 4)
                }
            }
            .padding(.bottom, isLast ? 0 : -Self.spacing)
            .frame(maxHeight: .infinity, alignment: .top)
            VStack(alignment: .leading, spacing: 8) {
                Text(title)
                    .font(.system(size: 14, weight: state == .upcoming || state == .done ? .regular : .medium))
                    .foregroundColor(Color(designSystemColor: state == .upcoming ? .textSecondary : .textPrimary, palette: palette))
                    .frame(minHeight: Self.markerSize)
                if state == .userTurn {
                    AssistedOptOutYourTurnCard(message: userInstruction)
                }
            }
        }
        .fixedSize(horizontal: false, vertical: true)
    }
}

@MainActor
private struct AssistedOptOutYourTurnCard: View {
    let message: String
    @State private var hasEntered = false

    var body: some View {
        AssistedOptOutCalloutCard(title: AssistedOptOutText.yourTurn, message: message)
            .assistedOptOutEntrance(.init(offsetY: 6, animation: .easeOut(duration: 0.4)), hasEntered: $hasEntered)
    }
}

@MainActor
private struct AssistedOptOutCalloutCard: View {
    @Environment(\.designSystemPalette) private var palette
    let title: String
    let message: String
    var isError = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title)
                .font(.system(size: 16))
                .foregroundColor(Color(designSystemColor: .textPrimary, palette: palette))
            Text(message)
                .font(.system(size: 13))
                .lineSpacing(2)
                .foregroundColor(Color(designSystemColor: .textSecondary, palette: palette))
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .modifier(CalloutStyle(isError: isError, palette: palette))
    }

    private struct CalloutStyle: ViewModifier {
        let isError: Bool
        let palette: ColorPalette

        func body(content: Content) -> some View {
            if isError {
                let red = Color(designSystemColor: .statusRed, palette: palette)
                content
                    .background(RoundedRectangle(cornerRadius: 14).fill(red.opacity(0.08)))
                    .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(red.opacity(0.35), lineWidth: 1.5))
            } else {
                content
                    .background(RoundedRectangle(cornerRadius: 14).fill(Color(designSystemColor: .statusWarningFillPrimary, palette: palette)))
                    .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(Color(designSystemColor: .statusYellowPrimary, palette: palette), lineWidth: 1.5))
            }
        }
    }
}

@MainActor
private struct AssistedOptOutStepMarker: View {
    @Environment(\.designSystemPalette) private var palette
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let state: AssistedOptOutStepState
    @State private var isSpinning = false
    @State private var isPulsing = false

    var body: some View {
        switch state {
        case .done:
            Circle()
                .fill(Color(designSystemColor: .statusGreen, palette: palette))
                .overlay(
                    Image(nsImage: DesignSystemImages.Glyphs.Size12.check)
                        .renderingMode(.template)
                        .foregroundColor(Color(designSystemColor: .accentContentPrimary, palette: palette))
                )
        case .running:
            let accent = Color(designSystemColor: .accentPrimary, palette: palette)
            let dotIsFull = isPulsing || reduceMotion
            ring(.containerBorderSecondary)
                .overlay(
                    Circle()
                        .trim(from: 0, to: 0.25)
                        .stroke(accent, style: StrokeStyle(lineWidth: 2, lineCap: .round))
                        .padding(1)
                        .rotationEffect(.degrees(isSpinning ? 360 : 0))
                )
                .overlay(
                    Circle()
                        .fill(accent.opacity(0.9))
                        .frame(width: 5, height: 5)
                        .scaleEffect(dotIsFull ? 1 : 0.6)
                        .opacity(dotIsFull ? 1 : 0.45)
                )
                .onAppear {
                    if !reduceMotion {
                        withAnimation(.timingCurve(0.55, 0.15, 0.45, 0.85, duration: 1).repeatForever(autoreverses: false)) { isSpinning = true }
                        withAnimation(.easeInOut(duration: 1.2).repeatForever(autoreverses: true)) { isPulsing = true }
                    }
                }
        case .upcoming:
            ring(.containerBorderSecondary)
        case .userTurn:
            ring(.statusYellowPrimary)
                .overlay(Circle().fill(Color(designSystemColor: .statusYellowPrimary, palette: palette)).frame(width: 8, height: 8))
        case .failed:
            Circle()
                .fill(Color(designSystemColor: .statusRed, palette: palette))
                .overlay(
                    Image(nsImage: DesignSystemImages.Glyphs.Size12.closeSmall)
                        .renderingMode(.template)
                        .foregroundColor(Color(designSystemColor: .accentContentPrimary, palette: palette))
                )
        }
    }

    private func ring(_ color: DesignSystemColor) -> some View {
        Circle()
            .fill(Color(designSystemColor: .surfaceTertiary, palette: palette))
            .overlay(Circle().strokeBorder(Color(designSystemColor: color, palette: palette), lineWidth: 2))
    }
}

/// Where a view starts before it settles into place the first time it appears.
private struct AssistedOptOutEntrance {
    var offsetY: CGFloat = 0
    var scale: CGFloat = 1
    var rotation: Double = 0
    var blur: CGFloat = 0
    var anchor: UnitPoint = .center
    let animation: Animation
}

private extension Animation {
    static func overshoot(duration: TimeInterval, delay: TimeInterval) -> Animation {
        .timingCurve(0.34, 1.56, 0.64, 1, duration: duration).delay(delay)
    }
}

private struct AssistedOptOutEntranceModifier: ViewModifier {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let entrance: AssistedOptOutEntrance
    @Binding var hasEntered: Bool

    func body(content: Content) -> some View {
        let isAtStart = !hasEntered && !reduceMotion
        content
            .opacity(isAtStart ? 0 : 1)
            .blur(radius: isAtStart ? entrance.blur : 0)
            .scaleEffect(isAtStart ? entrance.scale : 1, anchor: entrance.anchor)
            .rotationEffect(.degrees(isAtStart ? entrance.rotation : 0), anchor: entrance.anchor)
            .offset(y: isAtStart ? entrance.offsetY : 0)
            .animation(reduceMotion ? nil : entrance.animation, value: hasEntered)
            .onAppear { hasEntered = true }
    }
}

private extension View {
    func assistedOptOutEntrance(_ entrance: AssistedOptOutEntrance, hasEntered: Binding<Bool>) -> some View {
        modifier(AssistedOptOutEntranceModifier(entrance: entrance, hasEntered: hasEntered))
    }
}
