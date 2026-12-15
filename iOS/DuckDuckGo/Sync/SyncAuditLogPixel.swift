//
//  SyncAuditLogPixel.swift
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

import Common
import DDGSync
import Foundation
import PixelKit

final class SyncAuditLogPixelHandler: EventMapping<SyncAuditLogReadEvent> {
    init(pixelFiring: (any PixelKitFiring)? = PixelKit.shared) {
        super.init { event, _, _, onComplete in
            pixelFiring?.fire(SyncAuditLogPixel.diagnostic(event), frequency: .daily)
            onComplete(nil)
        }
    }

    override init(mapping: @escaping EventMapping<SyncAuditLogReadEvent>.Mapping) {
        fatalError("Use init(pixelFiring:)")
    }
}

enum SyncAuditLogPixel: PixelKit.Event {
    case screenShown
    case diagnostic(SyncAuditLogReadEvent)
    case notificationShown(DelayBucket)
    case notificationDisabled
    case notificationTapped
    case notificationPermission(PermissionState)

    enum DelayBucket: String {
        case underOneMinute = "0-1m"
        case underFiveMinutes = "1-5m"
        case underThirtyMinutes = "5-30m"
        case underTwoHours = "30m-2h"
        case underOneDay = "2-24h"
        case oneDayOrMore = "24h+"
        case invalid

        init(delay: TimeInterval) {
            switch delay {
            case 0..<60: self = .underOneMinute
            case 60..<300: self = .underFiveMinutes
            case 300..<1_800: self = .underThirtyMinutes
            case 1_800..<7_200: self = .underTwoHours
            case 7_200..<86_400: self = .underOneDay
            case 86_400...: self = .oneDayOrMore
            default: self = .invalid
            }
        }
    }

    enum PermissionState: String {
        case enabled
        case disabled
        case provisional
        case notDetermined = "not_determined"
    }

    var name: String {
        switch self {
        case .screenShown: "sync_device_activity_screen_shown"
        case .diagnostic(.fetchError): "sync_audit_log_fetch_error"
        case .diagnostic(.unknownVersion): "sync_audit_log_unknown_version"
        case .diagnostic(.undecryptable): "sync_audit_log_undecryptable"
        case .notificationShown: "sync_device_login_notification_shown"
        case .notificationDisabled: "sync_device_login_notification_disabled"
        case .notificationTapped: "sync_device_login_notification_tapped"
        case .notificationPermission: "sync_device_login_notification_permission"
        }
    }

    var namePrefix: PixelKitNamePrefix { .none }

    var standardParameters: [PixelKitStandardParameter]? { nil }

    var parameters: [String: String]? {
        switch self {
        case .diagnostic(.fetchError(let statusCode)): statusCode.map { ["status_code": String($0)] }
        case .diagnostic(.undecryptable(let reason)): ["reason": reason.rawValue]
        case .notificationShown(let delay): ["delay_bucket": delay.rawValue]
        case .notificationPermission(let state): ["state": state.rawValue]
        default: nil
        }
    }
}
