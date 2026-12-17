//
//  DuckAIPlaceToggleView.swift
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
import Combine
import UIKit

enum DuckAIPlace {
    case web
    case duckAI
}

/// The app-wide switch between the browser and Duck.ai: icons at rest, spelled out while the user is choosing.
final class DuckAIPlaceToggleView: UIView {

    private enum Metrics {
        static let height: CGFloat = 44
        static let inset: CGFloat = 3
        static let iconSegmentWidth: CGFloat = 40
        static let labelSpacing: CGFloat = 6
        static let labelPadding: CGFloat = 12
    }

    var onPlaceSelected: ((DuckAIPlace) -> Void)?

    private(set) var place: DuckAIPlace
    private(set) var isLabeled = false
    /// The app is on a blank start: a New Tab or a new chat.
    private(set) var isAtFreshStart = false
    /// Runs inside the toggle's own animation, so neighbours can make room in step.
    var onLabeledChanged: ((Bool) -> Void)?

    private let pill = AIChatHeaderGlassPill(cornerRadius: Metrics.height / 2, shadowStyle: .restingOnChrome, usesFloatingAIChrome: true)
    private let indicator = UIView()
    /// A faint well behind the segments, so the raised indicator reads against a white page.
    private let track = UIView()
    private lazy var webSegment = makeSegment(icon: DesignSystemImages.Glyphs.Size24.globe, title: "Web", place: .web)
    private lazy var duckAISegment = makeSegment(icon: DesignSystemImages.Glyphs.Size24.aiChat, title: "Duck.ai", place: .duckAI)
    private lazy var stack = UIStackView(arrangedSubviews: [webSegment.button, duckAISegment.button])
    private var indicatorLeading: [DuckAIPlace: NSLayoutConstraint] = [:]
    private var indicatorWidth: [DuckAIPlace: NSLayoutConstraint] = [:]
    private var placeSubscription: AnyCancellable?
    private var markSubscription: AnyCancellable?
    private let webMark = UIView()

    init(place: DuckAIPlace) {
        self.place = place
        super.init(frame: .zero)
        setUpViews()
        apply(place: place)
    }

    /// Keeps the toggle on the place the app is showing, so a toggle that was tapped resets once it is out of sight.
    @MainActor
    func followAppPlace(spellsOutAtFreshStart: Bool = true) {
        let state = DuckAIPlacesState.shared
        placeSubscription = state.$place.removeDuplicates()
            .combineLatest(state.$spellsOutToggle.removeDuplicates(), state.$isAtFreshStart.removeDuplicates())
            .sink { [weak self] place, spellsOut, fresh in
                self?.isAtFreshStart = fresh
                self?.setPlace(place, animated: false)
                self?.setLabeled(spellsOut && spellsOutAtFreshStart, animated: self?.window != nil)
            }
        markSubscription = state.$marksWeb.removeDuplicates()
            .sink { [weak self] marks in self?.setWebMarked(marks) }
    }

    /// A dot on the globe: the chat on screen came from a page that is still open.
    func setWebMarked(_ marked: Bool) {
        UIView.animate(withDuration: 0.2) {
            self.webMark.alpha = marked ? 1 : 0
            self.webMark.transform = marked ? .identity : CGAffineTransform(scaleX: 0.2, y: 0.2)
        }
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func setPlace(_ place: DuckAIPlace, animated: Bool) {
        guard place != self.place else { return }
        self.place = place
        animateIfNeeded(animated) { self.apply(place: place) }
    }

    func setLabeled(_ labeled: Bool, animated: Bool) {
        DuckAIPlacesPrototype.logger.debug("[ToggleDbg] setLabeled \(labeled, privacy: .public) animated=\(animated, privacy: .public) was=\(self.isLabeled, privacy: .public) webLabel hidden=\(self.webSegment.label.isHidden, privacy: .public) alpha=\(self.webSegment.label.alpha, privacy: .public) w=\(self.webSegment.label.frame.width, privacy: .public) self=\(ObjectIdentifier(self).hashValue, privacy: .public)")
        guard labeled != isLabeled else { return }
        isLabeled = labeled
        let labels = [webSegment.label, duckAISegment.label]
        guard animated, !UIAccessibility.isReduceMotionEnabled else {
            labels.forEach { $0.isHidden = !labeled; $0.alpha = labeled ? 1 : 0 }
            onLabeledChanged?(labeled)
            return
        }
        UIView.animate(withDuration: 0.5, delay: 0, usingSpringWithDamping: 0.86, initialSpringVelocity: 0,
                       options: [.beginFromCurrentState, .allowUserInteraction]) {
            labels.forEach { $0.isHidden = !labeled }
            self.onLabeledChanged?(labeled)
            self.superview?.layoutIfNeeded()
        }
        UIView.animate(withDuration: labeled ? 0.3 : 0.15, delay: labeled ? 0.12 : 0, options: [.beginFromCurrentState, .curveEaseOut]) {
            labels.forEach { $0.alpha = labeled ? 1 : 0 }
        }
        if labeled { playSpellOutFlourish() }
    }

    /// As the labels appear, the globe tips and the Duck.ai icon pops.
    private func playSpellOutFlourish() {
        let globe = webSegment.icon
        let duck = duckAISegment.icon
        UIView.animateKeyframes(withDuration: 0.55, delay: 0.05, options: [.calculationModeCubic, .allowUserInteraction]) {
            UIView.addKeyframe(withRelativeStartTime: 0, relativeDuration: 0.4) {
                globe.transform = CGAffineTransform(rotationAngle: -.pi / 9)
                duck.transform = CGAffineTransform(scaleX: 1.25, y: 1.25)
            }
            UIView.addKeyframe(withRelativeStartTime: 0.4, relativeDuration: 0.6) {
                globe.transform = .identity
                duck.transform = .identity
            }
        }
    }

    // MARK: - Layout

    private func setUpViews() {
        translatesAutoresizingMaskIntoConstraints = false
        addSubview(pill)
        defer { setUpWebMark() }

        track.translatesAutoresizingMaskIntoConstraints = false
        track.backgroundColor = UIColor { $0.userInterfaceStyle == .dark ? UIColor(white: 1, alpha: 0.06) : UIColor(white: 0, alpha: 0.06) }
        track.layer.cornerRadius = Metrics.height / 2 - Metrics.inset
        track.isUserInteractionEnabled = false
        pill.contentView.addSubview(track)

        indicator.translatesAutoresizingMaskIntoConstraints = false
        indicator.backgroundColor = UIColor(designSystemColor: .controlsRaisedFillPrimary)
        indicator.layer.cornerRadius = Metrics.height / 2 - Metrics.inset
        indicator.layer.shadowColor = UIColor(designSystemColor: .shadowSecondary).cgColor
        indicator.layer.shadowOpacity = 1
        indicator.layer.shadowOffset = CGSize(width: 0, height: 2)
        indicator.layer.shadowRadius = 4
        indicator.layer.borderWidth = 0.5
        indicator.layer.borderColor = UIColor(white: 0, alpha: 0.08).cgColor
        pill.contentView.addSubview(indicator)

        stack.axis = .horizontal
        stack.spacing = 0
        stack.translatesAutoresizingMaskIntoConstraints = false
        pill.contentView.addSubview(stack)

        for (place, segment) in [(DuckAIPlace.web, webSegment), (.duckAI, duckAISegment)] {
            indicatorLeading[place] = indicator.leadingAnchor.constraint(equalTo: segment.button.leadingAnchor)
            indicatorWidth[place] = indicator.widthAnchor.constraint(equalTo: segment.button.widthAnchor)
        }

        NSLayoutConstraint.activate([
            pill.topAnchor.constraint(equalTo: topAnchor),
            pill.bottomAnchor.constraint(equalTo: bottomAnchor),
            pill.leadingAnchor.constraint(equalTo: leadingAnchor),
            pill.trailingAnchor.constraint(equalTo: trailingAnchor),
            heightAnchor.constraint(equalToConstant: Metrics.height),

            stack.leadingAnchor.constraint(equalTo: pill.leadingAnchor, constant: Metrics.inset),
            stack.trailingAnchor.constraint(equalTo: pill.trailingAnchor, constant: -Metrics.inset),
            stack.topAnchor.constraint(equalTo: pill.topAnchor, constant: Metrics.inset),
            stack.bottomAnchor.constraint(equalTo: pill.bottomAnchor, constant: -Metrics.inset),

            track.topAnchor.constraint(equalTo: stack.topAnchor),
            track.bottomAnchor.constraint(equalTo: stack.bottomAnchor),
            track.leadingAnchor.constraint(equalTo: stack.leadingAnchor),
            track.trailingAnchor.constraint(equalTo: stack.trailingAnchor),

            indicator.topAnchor.constraint(equalTo: stack.topAnchor),
            indicator.bottomAnchor.constraint(equalTo: stack.bottomAnchor),
        ])
    }

    private func apply(place: DuckAIPlace) {
        indicatorLeading.values.forEach { $0.isActive = false }
        indicatorWidth.values.forEach { $0.isActive = false }
        indicatorLeading[place]?.isActive = true
        indicatorWidth[place]?.isActive = true
        webSegment.setSelected(place == .web)
        duckAISegment.setSelected(place == .duckAI)
        layoutIfNeeded()
    }

    private func animateIfNeeded(_ animated: Bool, _ changes: @escaping () -> Void) {
        guard animated, !UIAccessibility.isReduceMotionEnabled else { return changes() }
        UIView.animate(withDuration: 0.36, delay: 0, usingSpringWithDamping: 0.82, initialSpringVelocity: 0,
                       options: [.beginFromCurrentState, .allowUserInteraction], animations: changes)
    }

    private func setUpWebMark() {
        webMark.backgroundColor = UIColor(designSystemColor: .accentPrimary)
        webMark.layer.cornerRadius = 4
        webMark.layer.borderWidth = 1.5
        webMark.layer.borderColor = UIColor(designSystemColor: .surface).cgColor
        webMark.alpha = 0
        webMark.isUserInteractionEnabled = false
        webMark.translatesAutoresizingMaskIntoConstraints = false
        webSegment.button.addSubview(webMark)
        NSLayoutConstraint.activate([
            webMark.widthAnchor.constraint(equalToConstant: 8),
            webMark.heightAnchor.constraint(equalToConstant: 8),
            webMark.centerXAnchor.constraint(equalTo: webSegment.icon.trailingAnchor, constant: -2),
            webMark.centerYAnchor.constraint(equalTo: webSegment.icon.topAnchor, constant: 2),
        ])
    }

    // MARK: - Segments

    private final class Segment {
        let button = UIButton(type: .custom)
        let icon = UIImageView()
        let label = UILabel()

        func setSelected(_ selected: Bool) {
            let color = UIColor(designSystemColor: selected ? .textPrimary : .textSecondary)
            icon.tintColor = color
            label.textColor = color
            button.accessibilityTraits = selected ? [.button, .selected] : .button
        }
    }

    private func makeSegment(icon: DesignSystemImage, title: String, place: DuckAIPlace) -> Segment {
        let segment = Segment()
        segment.icon.image = icon.withRenderingMode(.alwaysTemplate)
        segment.icon.contentMode = .center
        segment.label.text = title
        segment.label.font = .daxSubheadSemibold()
        segment.label.setContentCompressionResistancePriority(.required, for: .horizontal)
        segment.label.isHidden = true
        segment.label.alpha = 0

        let content = UIStackView(arrangedSubviews: [segment.icon, segment.label])
        content.axis = .horizontal
        content.spacing = Metrics.labelSpacing
        content.alignment = .center
        content.isUserInteractionEnabled = false
        content.translatesAutoresizingMaskIntoConstraints = false

        segment.button.translatesAutoresizingMaskIntoConstraints = false
        segment.button.accessibilityLabel = title
        segment.button.addSubview(content)
        segment.button.addAction(UIAction { [weak self] _ in self?.select(place) }, for: .touchUpInside)

        let minimumWidth = segment.button.widthAnchor.constraint(greaterThanOrEqualToConstant: Metrics.iconSegmentWidth)
        NSLayoutConstraint.activate([
            minimumWidth,
            segment.icon.widthAnchor.constraint(equalToConstant: 24),
            content.centerXAnchor.constraint(equalTo: segment.button.centerXAnchor),
            content.centerYAnchor.constraint(equalTo: segment.button.centerYAnchor),
            content.leadingAnchor.constraint(greaterThanOrEqualTo: segment.button.leadingAnchor, constant: 8),
            {
                let hug = segment.button.widthAnchor.constraint(equalTo: content.widthAnchor, constant: 2 * Metrics.labelPadding)
                // Neighbours must not squeeze the segments: the toggle keeps one size everywhere.
                hug.priority = .required - 1
                return hug
            }(),
        ])
        return segment
    }

    private func select(_ place: DuckAIPlace) {
        guard place != self.place else { return }
        UISelectionFeedbackGenerator().selectionChanged()
        setPlace(place, animated: true)
        onPlaceSelected?(place)
    }
}
