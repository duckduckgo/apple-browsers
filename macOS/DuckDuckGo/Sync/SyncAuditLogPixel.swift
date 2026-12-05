//
//  SyncAuditLogPixel.swift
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
import PixelKit

private struct SyncAuditLogPixel: PixelKit.Event {
    let event: SyncAuditLogReadEvent

    var name: String {
        switch event {
        case .fetchError: "sync_audit_log_fetch_error_mac"
        case .unknownVersion: "sync_audit_log_unknown_version_mac"
        case .undecryptable: "sync_audit_log_undecryptable_mac"
        }
    }

    var namePrefix: PixelKitNamePrefix { .none }

    var standardParameters: [PixelKitStandardParameter]? { nil }

    var parameters: [String: String]? {
        switch event {
        case .fetchError(let statusCode): statusCode.map { ["status_code": String($0)] }
        case .undecryptable(let reason): ["reason": reason.rawValue]
        case .unknownVersion: nil
        }
    }
}

final class SyncAuditLogPixelHandler: EventMapping<SyncAuditLogReadEvent> {
    init(pixelFiring: (any PixelKitFiring)? = PixelKit.shared) {
        super.init { event, _, _, onComplete in
            pixelFiring?.fire(SyncAuditLogPixel(event: event), frequency: .daily)
            onComplete(nil)
        }
    }

    override init(mapping: @escaping EventMapping<SyncAuditLogReadEvent>.Mapping) {
        fatalError("Use init(pixelFiring:)")
    }
}
