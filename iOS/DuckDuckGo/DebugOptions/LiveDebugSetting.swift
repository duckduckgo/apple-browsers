//
//  LiveDebugSetting.swift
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

#if DEBUG

import Foundation
import LaunchProfile
import os.log

/// A reversible setting. The launch definition owns its key, validation and write operation.
@MainActor
struct LiveDebugSetting {
    typealias Value = LaunchProfileValue
    nonisolated static let didChange = Notification.Name("LiveDebugSetting.didChange")

    enum Timing: String {
        case immediately
        case nextLaunch
        case nextIdleEvaluation
        case nextFlagEvaluation
        case nextCohortEvaluation
        case nextConfigurationFetch
    }

    private let setting: LaunchSetting
    private let input: Value
    private let takesEffect: Timing
    private let effective: () -> Value
    private let defaultValue: (() -> Value)?
    private let reset: () throws -> Void
    let readOverride: () -> Value

    var key: String { setting.key }

    init<T>(_ setting: LaunchSetting,
            input: DebugSettingInput<T>,
            takesEffect: Timing,
            readOverride: @escaping () -> T?,
            effective: @escaping () -> T?,
            defaultValue: (() -> T?)? = nil,
            reset: @escaping () throws -> Void) {
        self.setting = setting
        self.input = input.descriptor
        self.takesEffect = takesEffect
        self.readOverride = { input.encode(readOverride()) }
        self.effective = { input.encode(effective()) }
        self.defaultValue = defaultValue.map { read in { input.encode(read()) } }
        self.reset = reset
    }

    func isAvailable(isInternalUser: Bool) -> Bool {
        setting.requirements.isEmpty || (isInternalUser && setting.requirements == IOSLaunchSettings.requiresInternalUser)
    }

    func descriptor(isInternalUser: Bool) -> Value {
        .object([
            "key": .string(key), "summary": .string(setting.summary), "input": input,
            "takesEffect": .string(takesEffect.rawValue), "lifetime": .string("saved"),
            "requires": .object(setting.requirements), "available": .bool(isAvailable(isInternalUser: isInternalUser)),
            "operations": .array([.string("get"), .string("set"), .string("reset")])
        ])
    }

    var snapshot: Value {
        .object(["key": .string(key), "state": state, "takesEffect": .string(takesEffect.rawValue)])
    }

    private var state: Value {
        var fields = ["override": readOverride(), "effective": effective()]
        if let defaultValue { fields["default"] = defaultValue() }
        return .object(fields)
    }

    enum Failure: String, Error {
        case invalidValue
        case conflict
        case notRestorable
        case writeFailed
    }

    /// Check and write in one main-actor turn. A restore must not overwrite a newer edit.
    func modify(value: Value?, expected: Value?, requireRestorable: Bool) throws -> Value {
        let write: () throws -> Void
        if let value {
            do {
                write = try setting.prepare(value)
            } catch {
                throw Failure.invalidValue
            }
        } else {
            write = reset
        }

        let current = readOverride()
        if let expected, expected != current { throw Failure.conflict }
        // Preparing validates the saved value without applying it. An absent override restores via reset.
        if requireRestorable, current != .null {
            do {
                _ = try setting.prepare(current)
            } catch {
                throw Failure.notRestorable
            }
        }
        let before = state
        let changed = current != (value ?? .null)
        if changed {
            try write()
            guard readOverride() == (value ?? .null) else { throw Failure.writeFailed }
            NotificationCenter.default.post(name: Self.didChange, object: nil)
        }
        logChange(value: value, changed: changed)
        return .object(["key": .string(key), "changed": .bool(changed),
                        "before": before, "after": state, "takesEffect": .string(takesEffect.rawValue)])
    }

    private func logChange(value: Value?, changed: Bool) {
        // URLs and free-form values may contain sensitive data.
        let action: String
        switch value {
        case nil: action = "Reset \(key)"
        case .bool(let flag): action = "Set \(key) to \(flag)"
        case .number(let number): action = "Set \(key) to \(number)"
        default: action = "Set \(key)"
        }
        let outcome = changed ? "changed" : "unchanged"
        Logger.agentDebugging.log("\(action, privacy: .public) (\(outcome, privacy: .public))")
    }
}

#endif
