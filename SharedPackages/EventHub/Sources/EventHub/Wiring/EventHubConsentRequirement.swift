//
//  EventHubConsentRequirement.swift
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

import Combine

/// Declares that a set of EventHub telemetry configs are gated behind a user-consent decision. Owning
/// features (which know both their config names and their consent state) implement one of these;
/// EventHub itself stays consent-agnostic and only removes the named configs while consent is withheld.
public protocol EventHubConsentRequirement {
    /// Stable identifier for the consent group (e.g. `"adBlockV2Telemetry"`).
    var consentID: String { get }

    /// The EventHub telemetry config names this consent gates (the `telemetry` map keys).
    var configNames: Set<String> { get }

    /// Live consent state. Re-emits whenever the grant changes so EventHub re-filters its config.
    /// Implementations MUST emit an initial value on subscribe (e.g. back it with a
    /// `CurrentValueSubject`): EventHub combines every requirement with `combineLatest`, so a
    /// requirement that never seeds a value would stall telemetry filtering for every feature.
    var isGrantedPublisher: AnyPublisher<Bool, Never> { get }
}

/// The config-name sets behind each consent group, shared by every platform that gates them.
///
/// These live here rather than in the platform apps on purpose: every name must byte-match a
/// server-side `telemetry` key, and a mismatch fails *open* — the entry is never stripped, so its
/// telemetry would be collected without consent. One list can be reviewed against the server config
/// once; a per-platform copy each would double the chance of a silent drift.
public enum EventHubGatedConfigNames {

    /// The `telemetry` config names gated behind the YouTube analytics opt-in.
    public static let youTubeAdBlockingTelemetry: Set<String> = [
        "webTelemetry_youtube_adBlocker_day",
        "webTelemetry_youtube_playabilityError_day",
        "webTelemetry_youtube_videoAd_day",
        "webTelemetry_youtube_staticAd_day",
        "webTelemetry_youtube_buffering_day"
    ]

    /// The `telemetry` config names gated behind the Segment Skip consent.
    public static let segmentSkipTelemetry: Set<String> = [
        "webTelemetry_segmentSkip_errors_hour",
        "webTelemetry_segmentSkip_errors_day"
    ]
}

/// Gates the Segment Skip web telemetry configs behind the user's Segment Skip analytics consent,
/// which both apps read from `SegmentSkipPreferences.isAnalyticsGrantedPublisher`.
public struct SegmentSkipTelemetryConsentRequirement: EventHubConsentRequirement {

    public let consentID = "segmentSkipTelemetry"
    public let configNames = EventHubGatedConfigNames.segmentSkipTelemetry
    public let isGrantedPublisher: AnyPublisher<Bool, Never>

    public init(isGrantedPublisher: AnyPublisher<Bool, Never>) {
        self.isGrantedPublisher = isGrantedPublisher
    }
}
