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

/// How far the record has got, shown by the marker beside it in the side panel.
enum AssistedOptOutRecordState: Equatable {
    case done
    case running
    /// The page has a step only the user can do, such as a CAPTCHA.
    case userTurn
    /// The run stopped on an error.
    case failed

    init(phase: AssistedAttemptPhase) {
        switch phase {
        case .submitted: self = .done
        case .userTurn: self = .userTurn
        case .failed: self = .failed
        case .ready, .queued, .agentInControl: self = .running
        }
    }

    var accessibilityLabel: String {
        switch self {
        case .done: return AssistedOptOutText.completedStep
        case .running: return AssistedOptOutText.runningStep
        case .userTurn: return AssistedOptOutText.yourTurn
        case .failed: return AssistedOptOutText.failedStep
        }
    }
}

/// The side panel of the attempt window. It shows the record being removed with its progress, and holds the Stop and close buttons.
@MainActor
struct AssistedOptOutStepsPanel: View {
    @Environment(\.designSystemPalette) private var palette
    @ObservedObject var session: AssistedOptOutSession
    let close: () -> Void
    let stop: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            AssistedOptOutStatus(session: session)
                .padding(.bottom, 14)
            header
                .padding(.bottom, 18)
            if session.phase == .submitted {
                AssistedOptOutSentCard(record: session.record, brokerName: session.broker.name)
                whatHappensNext
                    .padding(.top, 14)
            } else {
                AssistedOptOutRecordCard(session: session)
                if session.isOnPrivateEmailStep, session.phase == .agentInControl || session.phase == .userTurn {
                    privateEmailNote
                        .padding(.top, 10)
                }
                if session.phase == .failed {
                    AssistedOptOutErrorCard(title: AssistedOptOutText.tryAgainPrompt, message: AssistedOptOutText.failedInstruction)
                        .padding(.top, 14)
                }
            }
            Spacer(minLength: 14)
            footer
        }
        .padding(.top, 18)
        .padding(.horizontal, 16)
        .padding(.bottom, 14)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background(Color(designSystemColor: .surfacePrimary, palette: palette))
    }

    private var header: some View {
        HStack(alignment: .top, spacing: 10) {
            if session.phase == .submitted {
                AssistedOptOutRecordMarker(state: .done)
                    .frame(width: 32, height: 32)
                    .accessibilityHidden(true)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.system(size: 14, weight: .bold))
                    .foregroundColor(Color(designSystemColor: .textPrimary, palette: palette))
                Text(subtitle)
                    .font(.system(size: 12))
                    .lineSpacing(2)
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
        case .agentInControl where session.isOnLastStep: return AssistedOptOutText.confirmingSubtitle(session.broker.name)
        case .ready, .queued, .agentInControl: return AssistedOptOutText.pauseSubtitle
        case .userTurn: return AssistedOptOutText.userSubtitle
        case .submitted: return AssistedOptOutText.submittedSubtitle
        case .failed:
            switch session.failure {
            case .timedOut: return AssistedOptOutText.timedOutSubtitle
            case .unconfirmed: return AssistedOptOutText.unconfirmedSubtitle(session.broker.name)
            case .stopped, nil: return AssistedOptOutText.failedSubtitle
            }
        }
    }

    private var privateEmailNote: some View {
        HStack(alignment: .top, spacing: 8) {
            Image(nsImage: DesignSystemImages.Glyphs.Size16.emailLocked)
                .renderingMode(.template)
                .foregroundColor(Color(designSystemColor: .iconsSecondary, palette: palette))
                .accessibilityHidden(true)
            Text(AssistedOptOutText.privateEmailNote(session.broker.name))
                .font(.system(size: 12))
                .lineSpacing(2)
                .foregroundColor(Color(designSystemColor: .textSecondary, palette: palette))
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.horizontal, 4)
    }

    private var whatHappensNext: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(AssistedOptOutText.whatHappensNext)
                .font(.system(size: 13, weight: .bold))
                .foregroundColor(Color(designSystemColor: .textPrimary, palette: palette))
            HStack(alignment: .top, spacing: 8) {
                AssistedOptOutRecordMarker(state: .done)
                    .frame(width: 16, height: 16)
                    .accessibilityHidden(true)
                Text(AssistedOptOutText.followUp(session.broker.name))
                    .font(.system(size: 12.5))
                    .lineSpacing(2)
                    .foregroundColor(Color(designSystemColor: .textPrimary, palette: palette))
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var feedbackBox: some View {
        var note = AttributedString(AssistedOptOutText.experimentalNote + " ")
        var link = AttributedString(AssistedOptOutText.sendFeedback)
        link.link = DataBrokerProtectionNotificationCommand.showFeedbackForm.url
        link.font = .system(size: 12, weight: .medium)
        note.append(link)
        return HStack(alignment: .top, spacing: 10) {
            Image(nsImage: DesignSystemImages.Glyphs.Size16.feedback)
                .renderingMode(.template)
                .foregroundColor(Color(designSystemColor: .accentPrimary, palette: palette))
                .accessibilityHidden(true)
            Text(note)
                .font(.system(size: 12))
                .lineSpacing(2)
                .foregroundColor(Color(designSystemColor: .textSecondary, palette: palette))
                .tint(Color(designSystemColor: .textLink, palette: palette))
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.vertical, 10)
        .padding(.horizontal, 12)
        .background(RoundedRectangle(cornerRadius: 10).fill(Color(designSystemColor: .surfaceTertiary, palette: palette)))
        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(Color(designSystemColor: .containerBorderPrimary, palette: palette), lineWidth: 1))
    }

    @ViewBuilder
    private var footer: some View {
        switch session.phase {
        case .ready:
            EmptyView()
        case .submitted:
            VStack(alignment: .leading, spacing: 16) {
                feedbackBox
                footerRow {
                    Button(action: close) { pillLabel(AssistedOptOutText.backToDashboard) }
                        .buttonStyle(DefaultActionButtonStyle(enabled: true, topPadding: 7, bottomPadding: 7,
                                                              stateColors: .assistedOptOutAction(palette: palette), pillShape: true))
                }
            }
        case .failed:
            VStack(alignment: .leading, spacing: 16) {
                feedbackBox
                footerRow {
                    Button(action: close) { pillLabel(AssistedOptOutText.close) }
                        .buttonStyle(DismissActionButtonStyle(topPadding: 7, bottomPadding: 7, pillShape: true,
                                                             stateColors: .assistedOptOutDismiss(palette: palette)))
                    Button(action: session.begin) { pillLabel(AssistedOptOutText.tryAgain) }
                        .buttonStyle(DefaultActionButtonStyle(enabled: true, topPadding: 7, bottomPadding: 7,
                                                              stateColors: .assistedOptOutAction(palette: palette), pillShape: true))
                }
            }
        case .queued, .agentInControl, .userTurn:
            footerRow {
                Button(action: stop) { pillLabel(AssistedOptOutText.stop) }
                    .buttonStyle(DismissActionButtonStyle(topPadding: 7, bottomPadding: 7, pillShape: true,
                                                         stateColors: .assistedOptOutDismiss(palette: palette)))
            }
        }
    }

    private func footerRow<Buttons: View>(@ViewBuilder buttons: () -> Buttons) -> some View {
        HStack(spacing: 8) {
            Spacer(minLength: 0)
            HStack(spacing: 8, content: buttons)
                .fixedSize()
        }
    }

    private func pillLabel(_ title: String) -> some View {
        Text(title)
            .fontWeight(.bold)
            .padding(.horizontal, 4.5)
    }
}

/// The record being removed while the run is going: its name and details, the current step and a progress bar.
@MainActor
private struct AssistedOptOutRecordCard: View {
    @Environment(\.designSystemPalette) private var palette
    @ObservedObject var session: AssistedOptOutSession
    @State private var turnHasEntered = false

    private var state: AssistedOptOutRecordState { AssistedOptOutRecordState(phase: session.phase) }

    var body: some View {
        AssistedOptOutRecordRow(record: session.record, brokerName: session.broker.name, state: state) {
            if let stepTitle = session.currentStepTitle {
                Text(stepLine(stepTitle))
                    .font(.system(size: 12.5))
                    .foregroundColor(Color(designSystemColor: state == .failed ? .statusRed : .textPrimary, palette: palette))
                    .padding(.top, 6)
            }
            if state != .failed {
                AssistedOptOutProgressBar(count: session.steps.titles.count, current: session.currentStepIndex, state: state)
                    .padding(.top, 6)
            }
            if state == .userTurn {
                Text(AssistedOptOutText.userInstruction)
                    .font(.system(size: 12))
                    .lineSpacing(2)
                    .foregroundColor(Color(designSystemColor: .textPrimary, palette: palette))
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.vertical, 8)
                    .padding(.horizontal, 10)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(RoundedRectangle(cornerRadius: 8).fill(Color(designSystemColor: .statusWarningFillPrimary, palette: palette)))
                    .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Color(designSystemColor: .statusYellowPrimary, palette: palette), lineWidth: 1))
                    .assistedOptOutEntrance(offsetY: 6, hasEntered: $turnHasEntered)
                    .padding(.top, 8)
            }
        }
        .padding(.vertical, 10)
        .padding(.leading, 8)
        .padding(.trailing, 10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 10).fill(Color(designSystemColor: .surfaceTertiary, palette: palette)))
        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(Color(designSystemColor: .containerBorderPrimary, palette: palette), lineWidth: 1))
    }

    private func stepLine(_ stepTitle: String) -> String {
        switch state {
        case .userTurn: return AssistedOptOutText.yourTurnOn(stepTitle)
        case .failed: return AssistedOptOutText.stoppedAt(stepTitle)
        case .running, .done: return stepTitle
        }
    }
}

/// The record once its removal request is sent.
@MainActor
private struct AssistedOptOutSentCard: View {
    @Environment(\.designSystemPalette) private var palette
    let record: AssistedOptOut.Record?
    let brokerName: String

    var body: some View {
        let green = Color(designSystemColor: .statusGreen, palette: palette)
        AssistedOptOutRecordRow(record: record, brokerName: brokerName, state: .done, showsDetails: false) {
            Text(AssistedOptOutText.requestSent)
                .font(.system(size: 12))
                .foregroundColor(Color(designSystemColor: .textTertiary, palette: palette))
        }
        .padding(.vertical, 10)
        .padding(.leading, 8)
        .padding(.trailing, 10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(6)
        .background(RoundedRectangle(cornerRadius: 14).fill(green.opacity(0.08)))
        .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(green.opacity(0.25), lineWidth: 1))
    }
}

/// A marker, the record's name and details, then whatever the caller shows below them.
@MainActor
private struct AssistedOptOutRecordRow<Status: View>: View {
    @Environment(\.designSystemPalette) private var palette
    let record: AssistedOptOut.Record?
    let brokerName: String
    let state: AssistedOptOutRecordState
    var showsDetails = true
    @ViewBuilder let status: () -> Status

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            AssistedOptOutRecordMarker(state: state)
                .frame(width: 20, height: 20)
                .padding(.top, 1)
                .padding(.leading, 1)
                .accessibilityLabel(state.accessibilityLabel)
            VStack(alignment: .leading, spacing: 2) {
                Text(record?.name ?? brokerName)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundColor(Color(designSystemColor: .textPrimary, palette: palette))
                if showsDetails, let details = AssistedOptOutText.recordDetails(location: record?.location, age: record?.age) {
                    Text(details)
                        .font(.system(size: 12))
                        .foregroundColor(Color(designSystemColor: .textTertiary, palette: palette))
                }
                status()
            }
        }
    }
}

/// One segment per step: green once done, accent while running, yellow while it's the user's turn.
@MainActor
private struct AssistedOptOutProgressBar: View {
    @Environment(\.designSystemPalette) private var palette
    let count: Int
    let current: Int
    let state: AssistedOptOutRecordState

    var body: some View {
        HStack(spacing: 3) {
            ForEach(0..<max(count, 1), id: \.self) { index in
                if index == current && state == .running {
                    AssistedOptOutPulsingSegment(color: color(at: index))
                } else {
                    RoundedRectangle(cornerRadius: 2)
                        .fill(color(at: index))
                        .frame(height: 4)
                }
            }
        }
        .accessibilityHidden(true)
    }

    private func color(at index: Int) -> Color {
        if index < current { return Color(designSystemColor: .statusGreen, palette: palette) }
        guard index == current else { return Color(designSystemColor: .controlsFillSecondary, palette: palette) }
        switch state {
        case .userTurn: return Color(designSystemColor: .statusYellowPrimary, palette: palette)
        case .running, .done, .failed: return Color(designSystemColor: .accentPrimary, palette: palette)
        }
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
private struct AssistedOptOutErrorCard: View {
    @Environment(\.designSystemPalette) private var palette
    let title: String
    let message: String

    var body: some View {
        let red = Color(designSystemColor: .statusRed, palette: palette)
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
                .font(.system(size: 13, weight: .bold))
                .foregroundColor(Color(designSystemColor: .textPrimary, palette: palette))
            Text(message)
                .font(.system(size: 12))
                .lineSpacing(2)
                .foregroundColor(Color(designSystemColor: .textSecondary, palette: palette))
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 10).fill(red.opacity(0.08)))
        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(red.opacity(0.35), lineWidth: 1))
    }
}

@MainActor
private struct AssistedOptOutRecordMarker: View {
    @Environment(\.designSystemPalette) private var palette
    let state: AssistedOptOutRecordState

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
            ring(.containerBorderSecondary)
                .overlay(AssistedOptOutRunningIndicator())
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

/// A separate view so its animation starts again each time the run goes back to running.
@MainActor
private struct AssistedOptOutRunningIndicator: View {
    @Environment(\.designSystemPalette) private var palette
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isSpinning = false
    @State private var isPulsing = false

    var body: some View {
        let accent = Color(designSystemColor: .accentPrimary, palette: palette)
        let dotIsFull = isPulsing || reduceMotion
        ZStack {
            Circle()
                .trim(from: 0, to: 0.25)
                .stroke(accent, style: StrokeStyle(lineWidth: 2, lineCap: .round))
                .padding(1)
                .rotationEffect(.degrees(isSpinning ? 360 : 0))
            Circle()
                .fill(accent.opacity(0.9))
                .frame(width: 5, height: 5)
                .scaleEffect(dotIsFull ? 1 : 0.6)
                .opacity(dotIsFull ? 1 : 0.45)
        }
        .onAppear {
            guard !reduceMotion else { return }
            withAnimation(.timingCurve(0.55, 0.15, 0.45, 0.85, duration: 1).repeatForever(autoreverses: false)) { isSpinning = true }
            withAnimation(.easeInOut(duration: 1.2).repeatForever(autoreverses: true)) { isPulsing = true }
        }
    }
}

/// A separate view so the pulse starts again on each new step.
@MainActor
private struct AssistedOptOutPulsingSegment: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let color: Color
    @State private var isDimmed = false

    var body: some View {
        RoundedRectangle(cornerRadius: 2)
            .fill(color)
            .opacity(isDimmed ? 0.45 : 1)
            .frame(height: 4)
            .onAppear {
                guard !reduceMotion else { return }
                withAnimation(.easeInOut(duration: 0.8).repeatForever(autoreverses: true)) { isDimmed = true }
            }
    }
}

private struct AssistedOptOutEntranceModifier: ViewModifier {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let offsetY: CGFloat
    @Binding var hasEntered: Bool

    func body(content: Content) -> some View {
        let isAtStart = !hasEntered && !reduceMotion
        content
            .opacity(isAtStart ? 0 : 1)
            .offset(y: isAtStart ? offsetY : 0)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.4), value: hasEntered)
            .onAppear { hasEntered = true }
    }
}

private extension View {
    /// Fades the view in as it rises into place the first time it appears.
    func assistedOptOutEntrance(offsetY: CGFloat, hasEntered: Binding<Bool>) -> some View {
        modifier(AssistedOptOutEntranceModifier(offsetY: offsetY, hasEntered: hasEntered))
    }
}
