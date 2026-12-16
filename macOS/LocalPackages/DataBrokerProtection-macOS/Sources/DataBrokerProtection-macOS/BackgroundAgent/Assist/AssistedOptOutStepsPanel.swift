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

private enum PanelMetrics {
    static let padding: CGFloat = 16
    static let sectionSpacing: CGFloat = 16
    static let borderWidth: CGFloat = 1

    enum Card {
        static let padding: CGFloat = 16
        static let cornerRadius: CGFloat = 16
    }

    enum Header {
        static let iconSpacing: CGFloat = 8
        static let iconSize: CGFloat = 44
        static let textSpacing: CGFloat = 6
        static let failedTextSpacing: CGFloat = 8
    }

    enum PrivateEmailNote {
        static let iconSpacing: CGFloat = 8
        static let horizontalInset: CGFloat = 4
    }

    enum Feedback {
        static let spacing: CGFloat = 12
    }

    enum Buttons {
        static let spacing: CGFloat = 8
        static let verticalPadding: CGFloat = 8
        static let horizontalPadding: CGFloat = 4.5
    }

    enum Record {
        static let markerSpacing: CGFloat = 10
        static let markerSize: CGFloat = 24
        static let markerRingWidth: CGFloat = 2
        static let textSpacing: CGFloat = 4
        static let stepLineTopPadding: CGFloat = 6
        static let progressTopPadding: CGFloat = 8
    }

    enum YourTurnNote {
        static let topPadding: CGFloat = 8
        static let verticalPadding: CGFloat = 8
        static let horizontalPadding: CGFloat = 10
        static let cornerRadius: CGFloat = 8
        static let entranceOffset: CGFloat = 6
    }

    enum Progress {
        static let segmentSpacing: CGFloat = 4
        static let segmentHeight: CGFloat = 3
        static let segmentCornerRadius: CGFloat = 2
    }

    enum ErrorCard {
        static let horizontalPadding: CGFloat = 20
        static let verticalPadding: CGFloat = 16
    }

    enum BrokerLogo {
        static let smallFaviconScale: CGFloat = 0.55
        static let initialScale: CGFloat = 0.45
    }
}

private enum PanelMotion {
    static let textRiseOffset = CGSize(width: 0, height: 4)
    static let entrance = Animation.easeOut(duration: 0.4)

    enum PaperPlane {
        static let animation = Animation.timingCurve(0.2, 0.9, 0.3, 1.2, duration: 0.7).delay(0.05)
        static let offset = CGSize(width: -22, height: 18)
        static let rotation = Angle.degrees(-14)
        static let scale: CGFloat = 0.7
    }

    enum Sent {
        static let header = Animation.easeOut(duration: 0.5).delay(0.25)
        static let card = Animation.easeOut(duration: 0.45).delay(0.1)
        static let cardOffset = CGSize(width: 0, height: 10)
        static let cardScale: CGFloat = 0.98
        static let marker = Animation.spring(response: 0.38, dampingFraction: 0.55).delay(0.3)
        static let requestSent = Animation.easeOut(duration: 0.35).delay(0.4)
        static let requestSentOffset = CGSize(width: -4, height: 0)
        static let whatHappensNext = Animation.easeOut(duration: 0.4).delay(0.6)
        static let footer = Animation.easeOut(duration: 0.4).delay(0.9)
    }

    enum Marker {
        static let revealScale: CGFloat = 0.4
        static let spinner = Animation.timingCurve(0.55, 0.15, 0.45, 0.85, duration: 1).repeatForever(autoreverses: false)
    }

    enum ProgressSegment {
        static let pulse = Animation.easeInOut(duration: 0.8).repeatForever(autoreverses: true)
        static let dimmedOpacity = 0.45
    }
}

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
    @Environment(\.openURL) private var openURL
    @ObservedObject var session: AssistedOptOutSession
    let close: () -> Void
    let stop: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: PanelMetrics.sectionSpacing) {
            AssistedOptOutStatus(session: session)
            header
            if session.phase == .submitted {
                AssistedOptOutSentCard(record: session.record, brokerName: session.broker.name)
                    .assistedOptOutReveal(PanelMotion.Sent.card, offset: PanelMotion.Sent.cardOffset, scale: PanelMotion.Sent.cardScale)
                whatHappensNext
                    .assistedOptOutReveal(PanelMotion.Sent.whatHappensNext, offset: PanelMotion.textRiseOffset)
            } else {
                AssistedOptOutRecordCard(session: session)
                if session.isOnPrivateEmailStep, session.phase == .agentInControl || session.phase == .userTurn {
                    privateEmailNote
                }
                if session.phase == .failed {
                    AssistedOptOutErrorCard(title: AssistedOptOutText.tryAgainPrompt, message: AssistedOptOutText.failedInstruction)
                }
            }
            Spacer(minLength: 0)
            footer
        }
        .padding(PanelMetrics.padding)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background(Color(designSystemColor: .surfacePrimary, palette: palette))
    }

    private var header: some View {
        HStack(alignment: session.phase == .submitted ? .center : .top, spacing: PanelMetrics.Header.iconSpacing) {
            if session.phase == .submitted {
                Image("AssistedOptOutPaperPlane", bundle: .module)
                    .resizable()
                    .frame(width: PanelMetrics.Header.iconSize, height: PanelMetrics.Header.iconSize)
                    .accessibilityHidden(true)
                    .assistedOptOutReveal(PanelMotion.PaperPlane.animation, offset: PanelMotion.PaperPlane.offset,
                                          rotation: PanelMotion.PaperPlane.rotation, scale: PanelMotion.PaperPlane.scale)
            }
            VStack(alignment: .leading, spacing: session.phase == .failed ? PanelMetrics.Header.failedTextSpacing : PanelMetrics.Header.textSpacing) {
                Text(title)
                    .font(.title3.weight(.semibold))
                    .foregroundColor(Color(designSystemColor: .textPrimary, palette: palette))
                Text(subtitle)
                    .font(.callout)
                    .foregroundColor(Color(designSystemColor: .textSecondary, palette: palette))
            }
            .fixedSize(horizontal: false, vertical: true)
            .assistedOptOutReveal(session.phase == .submitted ? PanelMotion.Sent.header : nil, offset: PanelMotion.textRiseOffset)
            // The header stays on screen across phases; a new identity on submission lets it reveal again.
            .id(session.phase == .submitted)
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
        HStack(alignment: .top, spacing: PanelMetrics.PrivateEmailNote.iconSpacing) {
            Image(nsImage: DesignSystemImages.Glyphs.Size16.emailLocked)
                .renderingMode(.template)
                .foregroundColor(Color(designSystemColor: .iconsSecondary, palette: palette))
                .accessibilityHidden(true)
            Text(AssistedOptOutText.privateEmailNote(session.broker.name))
                .font(.callout)
                .foregroundColor(Color(designSystemColor: .textSecondary, palette: palette))
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.horizontal, PanelMetrics.PrivateEmailNote.horizontalInset)
    }

    private var whatHappensNext: some View {
        VStack(alignment: .leading, spacing: PanelMetrics.Header.textSpacing) {
            Text(AssistedOptOutText.whatHappensNext)
                .font(.title3.weight(.semibold))
                .foregroundColor(Color(designSystemColor: .textPrimary, palette: palette))
            Text(AssistedOptOutText.followUp(session.broker.name))
                .font(.callout)
                .foregroundColor(Color(designSystemColor: .textSecondary, palette: palette))
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var feedbackBox: some View {
        VStack(spacing: PanelMetrics.Feedback.spacing) {
            HStack(spacing: PanelMetrics.Feedback.spacing) {
                Image(nsImage: DesignSystemImages.Color.Size24.feedback)
                    .accessibilityHidden(true)
                Text(AssistedOptOutText.experimentalNote)
                    .font(.callout)
                    .foregroundColor(Color(designSystemColor: .textSecondary, palette: palette))
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            Button {
                openURL(DataBrokerProtectionNotificationCommand.showFeedbackForm.url)
            } label: {
                Text(AssistedOptOutText.sendFeedback)
                    .font(.body)
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(DismissActionButtonStyle(topPadding: PanelMetrics.Buttons.verticalPadding, bottomPadding: PanelMetrics.Buttons.verticalPadding, pillShape: true,
                                                 stateColors: .assistedOptOutDismiss(palette: palette)))
        }
        .padding(PanelMetrics.Card.padding)
        .background(RoundedRectangle(cornerRadius: PanelMetrics.Card.cornerRadius).fill(Color(designSystemColor: .surfaceTertiary, palette: palette)))
    }

    @ViewBuilder
    private var footer: some View {
        switch session.phase {
        case .ready:
            EmptyView()
        case .submitted:
            VStack(alignment: .leading, spacing: PanelMetrics.sectionSpacing) {
                feedbackBox
                footerRow {
                    Button(action: close) { pillLabel(AssistedOptOutText.backToDashboard) }
                        .buttonStyle(DefaultActionButtonStyle(enabled: true, topPadding: PanelMetrics.Buttons.verticalPadding, bottomPadding: PanelMetrics.Buttons.verticalPadding,
                                                              stateColors: .assistedOptOutAction(palette: palette), pillShape: true))
                }
            }
            .assistedOptOutReveal(PanelMotion.Sent.footer, offset: PanelMotion.textRiseOffset)
        case .failed:
            VStack(alignment: .leading, spacing: PanelMetrics.sectionSpacing) {
                feedbackBox
                footerRow {
                    Button(action: close) { pillLabel(AssistedOptOutText.close) }
                        .buttonStyle(DismissActionButtonStyle(topPadding: PanelMetrics.Buttons.verticalPadding, bottomPadding: PanelMetrics.Buttons.verticalPadding, pillShape: true,
                                                             stateColors: .assistedOptOutDismiss(palette: palette)))
                    Button(action: session.begin) { pillLabel(AssistedOptOutText.tryAgain) }
                        .buttonStyle(DefaultActionButtonStyle(enabled: true, topPadding: PanelMetrics.Buttons.verticalPadding, bottomPadding: PanelMetrics.Buttons.verticalPadding,
                                                              stateColors: .assistedOptOutAction(palette: palette), pillShape: true))
                }
            }
        case .queued, .agentInControl, .userTurn:
            footerRow {
                Button(action: stop) { pillLabel(AssistedOptOutText.stop) }
                    .buttonStyle(DismissActionButtonStyle(topPadding: PanelMetrics.Buttons.verticalPadding, bottomPadding: PanelMetrics.Buttons.verticalPadding, pillShape: true,
                                                         stateColors: .assistedOptOutDismiss(palette: palette)))
            }
        }
    }

    private func footerRow<Buttons: View>(@ViewBuilder buttons: () -> Buttons) -> some View {
        HStack(spacing: PanelMetrics.Buttons.spacing) {
            Spacer(minLength: 0)
            HStack(spacing: PanelMetrics.Buttons.spacing, content: buttons)
                .fixedSize()
        }
    }

    private func pillLabel(_ title: String) -> some View {
        Text(title)
            .font(.body)
            .padding(.horizontal, PanelMetrics.Buttons.horizontalPadding)
    }
}

/// The record being removed while the run is going: its name and details, the current step and a progress bar.
@MainActor
private struct AssistedOptOutRecordCard: View {
    @Environment(\.designSystemPalette) private var palette
    @Environment(\.colorScheme) private var colorScheme
    @ObservedObject var session: AssistedOptOutSession
    @State private var turnHasEntered = false

    private var state: AssistedOptOutRecordState { AssistedOptOutRecordState(phase: session.phase) }

    var body: some View {
        AssistedOptOutRecordRow(record: session.record, brokerName: session.broker.name, state: state) {
            if let stepTitle = session.currentStepTitle {
                Text(stepLine(stepTitle))
                    .font(.callout)
                    .foregroundColor(Color(designSystemColor: stepLineColor, palette: palette))
                    .padding(.top, PanelMetrics.Record.stepLineTopPadding)
            }
            if state != .failed {
                AssistedOptOutProgressBar(count: session.steps.titles.count, current: session.currentStepIndex, state: state,
                                          isWaitingOnBroker: session.isOnLastStep)
                    .padding(.top, PanelMetrics.Record.progressTopPadding)
            }
            if state == .userTurn {
                Text(AssistedOptOutText.userInstruction)
                    .font(.callout)
                    .foregroundColor(Color(designSystemColor: colorScheme == .dark ? .textSecondary : .statusWarningContentPrimary, palette: palette))
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.vertical, PanelMetrics.YourTurnNote.verticalPadding)
                    .padding(.horizontal, PanelMetrics.YourTurnNote.horizontalPadding)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(RoundedRectangle(cornerRadius: PanelMetrics.YourTurnNote.cornerRadius).fill(Color(designSystemColor: .statusWarningFillPrimary, palette: palette)))
                    .overlay(RoundedRectangle(cornerRadius: PanelMetrics.YourTurnNote.cornerRadius).strokeBorder(Color(designSystemColor: colorScheme == .dark ? .statusWarningFillPrimary : .statusYellowTertiary, palette: palette), lineWidth: PanelMetrics.borderWidth))
                    .assistedOptOutEntrance(offsetY: PanelMetrics.YourTurnNote.entranceOffset, hasEntered: $turnHasEntered)
                    .padding(.top, PanelMetrics.YourTurnNote.topPadding)
            }
        }
        .padding(PanelMetrics.Card.padding)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: PanelMetrics.Card.cornerRadius).fill(Color(designSystemColor: .surfaceTertiary, palette: palette)))
        .overlay(RoundedRectangle(cornerRadius: PanelMetrics.Card.cornerRadius).strokeBorder(Color(designSystemColor: .containerBorderTertiary, palette: palette),
                                                                                             lineWidth: PanelMetrics.borderWidth))
    }

    private var stepLineColor: DesignSystemColor {
        state == .failed ? .statusRed : .textPrimary
    }

    private func stepLine(_ stepTitle: String) -> String {
        switch state {
        case .userTurn: return AssistedOptOutText.yourTurnOn(stepTitle)
        case .failed: return AssistedOptOutText.stoppedAt(stepTitle)
        case .running, .done: return stepTitle
        }
    }
}

enum AssistedOptOutColor {
    static let waiting = RebrandingColor.Pollen.pollen60

    static func done(_ colorScheme: ColorScheme) -> Color {
        colorScheme == .dark ? RebrandingColor.Green.green40 : RebrandingColor.Green.green50
    }
}

/// The record once its removal request is sent.
@MainActor
private struct AssistedOptOutSentCard: View {
    @Environment(\.designSystemPalette) private var palette
    @Environment(\.colorScheme) private var colorScheme
    let record: AssistedOptOut.Record?
    let brokerName: String

    var body: some View {
        AssistedOptOutRecordRow(record: record, brokerName: brokerName, state: .done, showsDetails: false,
                                markerReveal: PanelMotion.Sent.marker) {
            Text(AssistedOptOutText.requestSent)
                .font(.callout)
                .foregroundColor(Color(designSystemColor: .textSecondary, palette: palette))
                .assistedOptOutReveal(PanelMotion.Sent.requestSent, offset: PanelMotion.Sent.requestSentOffset)
        }
        .padding(PanelMetrics.Card.padding)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: PanelMetrics.Card.cornerRadius).fill(colorScheme == .dark ? Color(designSystemColor: .surfaceTertiary, palette: palette)
                                                                                  : RebrandingColor.Lilypad.lilypad0))
        .overlay(RoundedRectangle(cornerRadius: PanelMetrics.Card.cornerRadius)
            .strokeBorder(colorScheme == .dark ? RebrandingColor.Lilypad.lilypad70 : RebrandingColor.Lilypad.lilypad20, lineWidth: PanelMetrics.borderWidth))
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
    var markerReveal: Animation?
    @ViewBuilder let status: () -> Status

    var body: some View {
        HStack(alignment: .top, spacing: PanelMetrics.Record.markerSpacing) {
            AssistedOptOutRecordMarker(state: state)
                .frame(width: PanelMetrics.Record.markerSize, height: PanelMetrics.Record.markerSize)
                .assistedOptOutReveal(markerReveal, scale: PanelMotion.Marker.revealScale)
                .accessibilityLabel(state.accessibilityLabel)
            VStack(alignment: .leading, spacing: PanelMetrics.Record.textSpacing) {
                Text(record?.name ?? brokerName)
                    .font(.title3.weight(.semibold))
                    .foregroundColor(Color(designSystemColor: .textPrimary, palette: palette))
                if showsDetails, let details = AssistedOptOutText.recordDetails(location: record?.location, age: record?.age) {
                    Text(details)
                        .font(.callout)
                        .foregroundColor(Color(designSystemColor: .textSecondary, palette: palette))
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
    @Environment(\.colorScheme) private var colorScheme
    let count: Int
    let current: Int
    let state: AssistedOptOutRecordState
    let isWaitingOnBroker: Bool

    var body: some View {
        HStack(spacing: PanelMetrics.Progress.segmentSpacing) {
            ForEach(0..<max(count, 1), id: \.self) { index in
                if index == current && state == .running {
                    AssistedOptOutPulsingSegment(color: color(at: index))
                } else {
                    RoundedRectangle(cornerRadius: PanelMetrics.Progress.segmentCornerRadius)
                        .fill(color(at: index))
                        .frame(height: PanelMetrics.Progress.segmentHeight)
                }
            }
        }
        .accessibilityHidden(true)
    }

    private func color(at index: Int) -> Color {
        if index < current { return AssistedOptOutColor.done(colorScheme) }
        guard index == current else { return Color(designSystemColor: .surfaceDecorationTertiary, palette: palette) }
        switch state {
        case .userTurn: return AssistedOptOutColor.waiting
        case .running where isWaitingOnBroker: return Color(designSystemColor: .accentAltSecondary, palette: palette)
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
                    .frame(width: fillsCircle ? size : size * PanelMetrics.BrokerLogo.smallFaviconScale, height: fillsCircle ? size : size * PanelMetrics.BrokerLogo.smallFaviconScale)
            } else {
                Text(broker.name.first.map(String.init) ?? "")
                    .font(.system(size: size * PanelMetrics.BrokerLogo.initialScale, weight: .medium))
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
        VStack(alignment: .leading, spacing: 0) {
            Text(title)
                .font(.headline)
                .foregroundColor(Color(designSystemColor: .textPrimary, palette: palette))
            Text(message)
                .font(.callout)
                .foregroundColor(Color(designSystemColor: .textPrimary, palette: palette))
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.horizontal, PanelMetrics.ErrorCard.horizontalPadding)
        .padding(.vertical, PanelMetrics.ErrorCard.verticalPadding)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: PanelMetrics.Card.cornerRadius).fill(Color(designSystemColor: .destructiveGlowSecondary, palette: palette)))
    }
}

@MainActor
private struct AssistedOptOutRecordMarker: View {
    @Environment(\.designSystemPalette) private var palette
    @Environment(\.colorScheme) private var colorScheme
    let state: AssistedOptOutRecordState

    var body: some View {
        switch state {
        case .done:
            Image(nsImage: doneIcon)
                .resizable()
        case .running:
            ring(.containerBorderSecondary)
                .overlay(AssistedOptOutRunningIndicator())
        case .userTurn:
            Image(nsImage: DesignSystemImages.Color.Size24.history)
                .resizable()
        case .failed:
            Image("AssistedOptOutStopped", bundle: .module)
                .resizable()
        }
    }

    private var doneIcon: NSImage {
        let check = DesignSystemImages.Recolorable.Size24.check
        let colors = NSImage.SymbolConfiguration(paletteColors: [
            NSColor(Color(designSystemColor: .accentContentPrimary, palette: palette)),
            .clear,
            NSColor(AssistedOptOutColor.done(colorScheme)),
        ])
        return check.withSymbolConfiguration(colors) ?? check
    }

    private func ring(_ color: DesignSystemColor) -> some View {
        Circle()
            .fill(Color(designSystemColor: .surfaceTertiary, palette: palette))
            .overlay(Circle().strokeBorder(Color(designSystemColor: color, palette: palette), lineWidth: PanelMetrics.Record.markerRingWidth))
    }
}

/// A separate view so its animation starts again each time the run goes back to running.
@MainActor
private struct AssistedOptOutRunningIndicator: View {
    @Environment(\.designSystemPalette) private var palette
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isSpinning = false

    var body: some View {
        Circle()
            .trim(from: 0, to: 0.25)
            .stroke(Color(designSystemColor: .accentPrimary, palette: palette), style: StrokeStyle(lineWidth: PanelMetrics.Record.markerRingWidth, lineCap: .round))
            .padding(PanelMetrics.Record.markerRingWidth / 2)
            .rotationEffect(.degrees(isSpinning ? 360 : 0))
            .onAppear {
                guard !reduceMotion else { return }
                withAnimation(PanelMotion.Marker.spinner) { isSpinning = true }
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
        RoundedRectangle(cornerRadius: PanelMetrics.Progress.segmentCornerRadius)
            .fill(color)
            .opacity(isDimmed ? PanelMotion.ProgressSegment.dimmedOpacity : 1)
            .frame(height: PanelMetrics.Progress.segmentHeight)
            .onAppear {
                guard !reduceMotion else { return }
                withAnimation(PanelMotion.ProgressSegment.pulse) { isDimmed = true }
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
            .animation(reduceMotion ? nil : PanelMotion.entrance, value: hasEntered)
            .onAppear { hasEntered = true }
    }
}

private extension View {
    /// Fades the view in as it rises into place the first time it appears.
    func assistedOptOutEntrance(offsetY: CGFloat, hasEntered: Binding<Bool>) -> some View {
        modifier(AssistedOptOutEntranceModifier(offsetY: offsetY, hasEntered: hasEntered))
    }
}

private struct AssistedOptOutRevealModifier: ViewModifier {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let animation: Animation?
    let offset: CGSize
    let rotation: Angle
    let scale: CGFloat
    @State private var isRevealed = false

    func body(content: Content) -> some View {
        let isHidden = animation != nil && !reduceMotion && !isRevealed
        content
            .scaleEffect(isHidden ? scale : 1)
            .rotationEffect(isHidden ? rotation : .zero)
            .offset(isHidden ? offset : .zero)
            .opacity(isHidden ? 0 : 1)
            .onAppear {
                guard let animation, !reduceMotion else {
                    isRevealed = true
                    return
                }
                // Wait a runloop so the hidden frame commits before the animation starts.
                DispatchQueue.main.async {
                    withAnimation(animation) { isRevealed = true }
                }
            }
    }
}

private extension View {
    func assistedOptOutReveal(_ animation: Animation?, offset: CGSize = .zero, rotation: Angle = .zero, scale: CGFloat = 1) -> some View {
        modifier(AssistedOptOutRevealModifier(animation: animation, offset: offset, rotation: rotation, scale: scale))
    }
}
