//
//  SegmentSkipPreferences.swift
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
import Foundation
import Persistence

/// The user's choice, shown in Settings and the address bar popover.
public enum SegmentSkipSetting: String, CaseIterable, Sendable {
    case always
    case askToSkip
    case off
}

extension SegmentSkipSetting {
    /// The `segment_skip_status` pixel parameter value.
    public var pixelValue: String {
        switch self {
        case .always: return "skip"
        case .askToSkip: return "ask"
        case .off: return "off"
        }
    }
}

public struct SegmentSkipSettings: StoringKeys {
    public let setting = StorageKey<SegmentSkipSetting>(SegmentSkipStorageKey.setting)
    public let analyticsEnabled = StorageKey<Bool>(SegmentSkipStorageKey.analyticsEnabled)
    public let shouldHideDisclosure = StorageKey<Bool>(SegmentSkipStorageKey.shouldHideDisclosure)

    public init() {}
}

enum SegmentSkipStorageKey: String, StorageKeyDescribing {
    case setting = "segmentSkipSetting"
    case analyticsEnabled = "segmentSkipAnalyticsEnabled"
    case shouldHideDisclosure = "segmentSkipShouldHideDisclosure"
}

/// User settings for sponsor skipping, shared by both apps. An unset value falls back to `defaultSetting`.
///
/// Changes are posted on `didChangeNotification`, so observers re-read the store (the file-backed iOS store has no publisher).
public final class SegmentSkipPreferences {

    public static let didChangeNotification = Notification.Name("segmentSkipPreferencesDidChange")

    public static let defaultSetting: SegmentSkipSetting = .off

    private let settings: any ThrowingKeyedStoring<SegmentSkipSettings>
    private let notificationCenter: NotificationCenter

    public init(store: ThrowingKeyValueStoring, notificationCenter: NotificationCenter = .default) {
        self.settings = store.throwingKeyedStoring()
        self.notificationCenter = notificationCenter
    }

    public var setting: SegmentSkipSetting {
        get { (try? settings.setting) ?? Self.defaultSetting }
        set { write(newValue, for: \.setting) }
    }

    /// The stored analytics consent; `nil` = never set. Written directly only by debug menus.
    public var analyticsEnabled: Bool? {
        get { try? settings.analyticsEnabled }
        set { write(newValue, for: \.analyticsEnabled) }
    }

    /// `nil` = not pinned yet; see `pinDisclosure()`. Written directly only by debug menus.
    public var shouldHideDisclosure: Bool? {
        get { try? settings.shouldHideDisclosure }
        set { write(newValue, for: \.shouldHideDisclosure) }
    }

    /// Whether the analytics disclaimer is shown. Turning the feature on while it is shown grants consent.
    public var isDisclaimerVisible: Bool {
        shouldHideDisclosure != true
    }

    /// Consent the telemetry gate and the daily pixel read. Unset values count as withheld.
    public var isAnalyticsGranted: Bool {
        setting != .off && analyticsEnabled == true
    }

    /// Call before showing the disclaimer. A stored mode pins it once: users who turned the feature on
    /// before the disclaimer existed never see it and give no consent. With no stored mode it follows the default.
    public func pinDisclosure() {
        if let stored = try? settings.setting {
            if shouldHideDisclosure == nil {
                shouldHideDisclosure = stored != .off
            }
        } else {
            shouldHideDisclosure = Self.defaultSetting != .off
        }
    }

    /// Stores a mode the user picked. Turning the feature on while the disclaimer is shown grants
    /// analytics consent and turning it off withdraws it.
    /// - Returns: whether it differs from the stored mode, which is when the settings pixel fires.
    @discardableResult
    public func select(_ setting: SegmentSkipSetting) -> Bool {
        let previous = self.setting
        let disclaimerVisible = isDisclaimerVisible
        self.setting = setting
        if setting == .off {
            analyticsEnabled = false
        } else if previous == .off, disclaimerVisible {
            analyticsEnabled = true
        }
        return setting != previous
    }

    /// The `segment_skip_status` pixel value of the mode in effect: `off` while the feature flag is off.
    public func pixelStatus(isFeatureOn: Bool) -> String {
        (isFeatureOn ? setting : .off).pixelValue
    }

    /// The `segment_skip_analytics_enabled` pixel value: `false` while the feature flag is off.
    public func pixelAnalyticsEnabled(isFeatureOn: Bool) -> Bool {
        isFeatureOn && isAnalyticsGranted
    }

    /// Emits after every write through this or any other instance backed by the same store.
    public var updates: AnyPublisher<Void, Never> {
        notificationCenter.publisher(for: Self.didChangeNotification).map { _ in () }.eraseToAnyPublisher()
    }

    /// `isAnalyticsGranted` read when each subscriber subscribes and again after each change, as EventHub's consent gate requires.
    public var isAnalyticsGrantedPublisher: AnyPublisher<Bool, Never> {
        updates
            .prepend(())
            .map { [self] in isAnalyticsGranted }
            .removeDuplicates()
            .eraseToAnyPublisher()
    }

    private func write<Value>(_ value: Value?, for keyPath: KeyPath<SegmentSkipSettings, StorageKey<Value>>) {
        if let value {
            try? settings.set(value, for: keyPath)
        } else {
            try? settings.removeValue(for: keyPath)
        }
        notificationCenter.post(name: Self.didChangeNotification, object: nil)
    }
}
